---
id: casts-and-conversions
title: Casts and conversions
summary: "The three spellings of a cast, the literal that has no type until something gives it one, what rounding a number loses and which direction it loses it in, the three contexts a cast can be allowed in, and the one cast in a WHERE clause that costs an index scan."
minutes: 35
objectives:
  - Write a cast three ways, and say which spelling is standard
  - Explain what type an untyped literal gets, and what resolves it
  - Predict the result of narrowing a number, in both directions and at the limits
  - Tell an explicit cast from an assignment cast and an implicit one, and read the catalog that records them
  - Validate text before converting it, instead of catching the error afterwards
  - Explain which casts in a predicate keep an index scan and which do not
sources:
  - title: "PostgreSQL type conversion"
    url: https://www.postgresql.org/docs/18/typeconv.html
  - title: "PostgreSQL CREATE CAST"
    url: https://www.postgresql.org/docs/18/sql-createcast.html
  - title: "PostgreSQL data type formatting functions"
    url: https://www.postgresql.org/docs/18/functions-formatting.html
resources:
  - title: "PostgreSQL system catalog pg_cast"
    url: https://www.postgresql.org/docs/18/catalog-pg-cast.html
    kind: reference
    note: "The table this lesson queries, one row per cast the server knows, with the context column that decides whether the cast can happen without being asked for."
  - title: "PostgreSQL information functions, including pg_input_is_valid"
    url: https://www.postgresql.org/docs/18/functions-info.html
    kind: reference
    note: "The pair of functions added in version 16 that answer whether a string would convert, and what the error would have been, without raising it."
---

## Three ways to say the same thing

```console runnable
$ psql -tAc "SELECT CAST('42' AS int), '42'::int, int4('42'), pg_typeof(int4 '42')"
42|42|42|integer
```

Four spellings, one result. `CAST(x AS type)` is the standard one and the only one that is portable. The double colon is Postgres's own and is what you will read everywhere in practice, including in this course. The function form works because every type has a function of its own name, and the fourth, a type name in front of a literal, is the standard's way of typing a constant.

Prefer `CAST` in anything you expect another engine to run, and `::` everywhere else. They compile to exactly the same thing.

## A literal has no type until something gives it one

```console runnable
$ psql -tAc "SELECT pg_typeof('42'), pg_typeof('42'::text), pg_typeof(42), pg_typeof(42.0), pg_typeof(42e0)"
unknown|text|integer|numeric|numeric
```

A quoted literal starts out as `unknown`, which is a real type in the catalog and means the parser has not decided yet. An unquoted whole number is `integer`, and anything with a decimal point or an exponent is `numeric`, not a floating point number. That last one surprises people who expect `42e0` to be a double.

What decides the unknown case is whatever the literal is used with:

```console runnable
$ psql -tAc "SELECT 1 = '1', 42::text = '42', pg_typeof('42'::int + 1), pg_typeof(1 + 1.0), pg_typeof(1::float8 + 1)"
t|t|integer|numeric|double precision
```

The first comparison resolves the literal to `integer` because the other side is one, the second resolves it to `text` for the same reason, and the arithmetic rules promote toward the wider type. When nothing in the statement gives a literal a type, Postgres falls back to `text`. A whole module later in the course, [[type-conversion]], does nothing but these rules.

That fallback is what makes this error read oddly:

```console runnable
$ psql -c "SELECT 1 UNION SELECT 'x'"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: SELECT 1 UNION SELECT 'x'
                              ^
```

Nothing asked for a cast. The UNION has to produce one type for the column, the first branch is an integer, so the literal in the second branch is read as one. [[data-types]] has the full resolution order.

## Narrowing a number loses something, in a specific direction

```console runnable
$ psql -tAc "SELECT 1.5::int, 2.5::int, 3.5::int, (-1.5)::int"
2|3|4|-2
```

A cast from `numeric` to `integer` rounds, and it rounds a half away from zero. Through a floating point type the rule is different:

```console runnable
$ psql -tAc "SELECT 2.5::float8::int, 3.5::float8::int"
2|4
```

That is round-half-to-even, which the IEEE arithmetic underneath prescribes and which is why 2.5 and 3.5 both land on 4's neighbour on the even side. Two casts that look equally innocent disagree on half of all the halves, so a sum computed one way will not match a sum computed the other, and a report that rounds its own totals will not match one that lets the database do it.

Truncation, if that is what you want, is a function and not a cast: `trunc(2.9)` is 2 and `floor(-2.1)` is -3.

Precision has limits as well as a direction:

```console runnable
$ psql -tAc "SELECT 1.005::numeric(4,2), 1.005::numeric(10,2)"
1.01|1.01
```

```console runnable
$ psql -c "SELECT 1000.5::numeric(4,2)"
ERROR:  numeric field overflow
DETAIL:  A field with precision 4, scale 2 must round to an absolute value less than 10^2.
```

The DETAIL line is the useful part: with scale 2 of a precision of 4, only two digits are left for the integer part. [[data-types]] covers which precision to ask for.

## Overflow is an error, never a wrap

```console runnable
$ psql -c "SELECT 32768::smallint"
ERROR:  smallint out of range
```

Notice there is no LINE or caret here. The failure happened while the statement was being prepared, as the planner simplified a constant, so there is no position in the query to point at. Arithmetic can reach the same limit, but only when both sides are the narrow type:

```console runnable
$ psql -tAc "SELECT pg_typeof(1::smallint + 1), pg_typeof(1::smallint + 1::smallint)"
integer|smallint
```

```console runnable
$ psql -c "SELECT 32767::smallint + 1::smallint"
ERROR:  smallint out of range
```

Adding an `integer` to a `smallint` picks the operator that returns an `integer`, so the sum has room. Adding two `smallint` values picks the one that returns a `smallint`, and 32768 does not fit in it. Nothing wraps around in either case, which is the right behaviour and not what C would have done.

## When the text is not a number

```console runnable
$ psql -c "SELECT 'abc'::int"
ERROR:  invalid input syntax for type integer: "abc"
LINE 1: SELECT 'abc'::int
               ^
```

```console runnable
$ psql -tAc "SELECT '  42  '::int, '1e3'::numeric"
42|1000
```

```console runnable
$ psql -c "SELECT '1e3'::int"
ERROR:  invalid input syntax for type integer: "1e3"
LINE 1: SELECT '1e3'::int
               ^
```

Surrounding whitespace is forgiven. An exponent is not, for an integer, though `numeric` reads it happily. The lesson is that every type has its own input function with its own idea of what it accepts, and there is no general rule across them.

The same cast over a column fails at a row, so there is no position to point at and no indication of which row it was:

```console runnable
$ psql -q -c "CREATE TABLE tx (s text)" -c "INSERT INTO tx VALUES ('42'),('oops')"
```

```console runnable
$ psql -c "SELECT s::int FROM tx ORDER BY s"
ERROR:  invalid input syntax for type integer: "oops"
```

Since version 16 there is a better way than trying it and catching the error:

```console runnable
$ psql -tAc "SELECT pg_input_is_valid('abc','integer'), pg_input_is_valid('42','integer'), pg_input_is_valid('2026-13-01','date')"
f|t|f
```

```console runnable
$ psql -c "SELECT message, sql_error_code FROM pg_input_error_info('abc','integer')"
                   message                    | sql_error_code 
----------------------------------------------+----------------
 invalid input syntax for type integer: "abc" | 22P02
(1 row)
```

So the whole column can be converted in one pass, with the rows that cannot be converted coming back empty instead of taking the statement down with them:

```console runnable
$ psql -tAc "SELECT s, CASE WHEN pg_input_is_valid(s,'integer') THEN s::int END FROM tx ORDER BY s"
42|42
oops|
```

That is the pattern for loading text nobody validated: convert what converts, keep what does not, and report it. The error text itself is available from `pg_input_error_info` if the report should quote the server rather than invent its own wording.

## Three contexts, and what each one allows

Every cast the server knows is a row in a catalog, and each row says in what context the cast may be used:

```console runnable
$ psql -tAc "SELECT castcontext, count(*) FROM pg_cast GROUP BY 1 ORDER BY 1"
a|83
e|41
i|119
```

`e` is explicit, meaning you have to ask. `a` is assignment, meaning the server will also apply it when storing a value into a column. `i` is implicit, meaning it can happen anywhere, including in the middle of resolving an operator. Here are the non-implicit ones out of `integer`:

```console runnable
$ psql -tAc "SELECT casttarget::regtype::text, castcontext FROM pg_cast WHERE castsource = 'integer'::regtype AND castcontext <> 'i' ORDER BY 1"
"char"|e
bit|e
boolean|e
bytea|e
money|a
smallint|a
```

Integer to `bigint` or `numeric` is implicit and does not appear, because widening loses nothing. Integer to `smallint` is assignment, because narrowing can fail and the server should only do it when you have told it the column is that narrow. Integer to `boolean` is explicit, because reading 1 as true is a choice and not an obvious one.

The contexts are the reason these two behave differently with the same value:

```console runnable
$ psql -tAc "SELECT 'abcdef'::char(3), length('abcdef'::char(3))"
abc|3
```

```console runnable
$ psql -q -c "CREATE TABLE ins (c varchar(3), n int)"
```

```console runnable
$ psql -c "INSERT INTO ins (c) VALUES ('abcdef')"
ERROR:  value too long for type character varying(3)
```

An explicit cast to a length-limited character type truncates without a word. Storing into a column of that type refuses. This is in the standard, and it is the single most surprising thing in this lesson: a cast you wrote yourself will throw characters away, and the column you were about to store them in would have stopped you.

The assignment context is also what rounds on the way in:

```console runnable
$ psql -c "INSERT INTO ins (c, n) VALUES ('ab', 42.7)"
INSERT 0 1
```

```console runnable
$ psql -tAc "SELECT c, n FROM ins"
ab|43
```

Nobody wrote a cast there. The column is an `integer`, the value is a `numeric`, the cast between them is allowed in assignment context, so it happened, and the value changed.

## Dates, and the functions that are not casts

```console runnable
$ psql -tAc "SELECT '2026-10-25'::date, '2026-10-25 14:30'::timestamp, '90 minutes'::interval"
2026-10-25|2026-10-25 14:30:00|01:30:00
```

```console runnable
$ psql -c "SELECT '2026-13-01'::date"
ERROR:  date/time field value out of range: "2026-13-01"
LINE 1: SELECT '2026-13-01'::date
               ^
HINT:  Perhaps you need a different "DateStyle" setting.
```

The HINT is there because `2026-13-01` would be legal under a setting that reads the middle field as a day. For text that is not in the server's format, the conversion is a function with an explicit pattern rather than a cast:

```console runnable
$ psql -tAc "SELECT to_timestamp('2026-10-25 14:30','YYYY-MM-DD HH24:MI'), to_number('1,234.50','9,999.99'), to_char(date '2026-10-25','DD/MM/YYYY')"
2026-10-25 14:30:00+00|1234.50|25/10/2026
```

Those take the pattern as a second argument and are the right tool for a fixed input format. They used to be notably more forgiving than a cast, and that has been tightened:

```console runnable
$ psql -c "SELECT to_date('2026-02-31','YYYY-MM-DD')"
ERROR:  date/time field value out of range: "2026-02-31"
```

An older server would have returned the third of March for that, silently. The timestamp one above came back with a `+00` on the end, because `to_timestamp` returns a value with a time zone, which the lesson on time zones in [[data-types]] takes apart.

## Arrays convert from text too

```console runnable
$ psql -tAc "SELECT '{1,2,3}'::int[], array_length('{1,2,3}'::int[],1), '{1,2}'::text[]"
{1,2,3}|3|{1,2}
```

```console runnable
$ psql -c "SELECT '{1,x}'::int[]"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: SELECT '{1,x}'::int[]
               ^
```

The error names the element type, not the array, because the array's input function hands each element to the element type's own.

## What a cast costs in a WHERE clause

Five thousand rows, a text column with an index on it:

```console runnable
$ psql -q -c "CREATE TABLE codes (id bigint PRIMARY KEY, sku text)" -c "INSERT INTO codes SELECT g, 'sku' || g FROM generate_series(1,5000) g" -c "CREATE INDEX codes_sku_idx ON codes (sku)" -c "ANALYZE codes"
```

Compare it to a number and nothing happens at all, because there is no implicit cast between text and integer in either direction:

```console runnable
$ psql -c "SELECT * FROM codes WHERE sku = 123"
ERROR:  operator does not exist: text = integer
LINE 1: SELECT * FROM codes WHERE sku = 123
                                      ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

That refusal is deliberate, and it is the reason the next three plans are the only shapes you need to recognise:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM codes WHERE sku = '123'"
               QUERY PLAN                
-----------------------------------------
 Index Scan using codes_sku_idx on codes
   Index Cond: (sku = '123'::text)
(2 rows)
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM codes WHERE sku::int = 123"
            QUERY PLAN            
----------------------------------
 Seq Scan on codes
   Filter: ((sku)::integer = 123)
(2 rows)
```

The first casts the literal, which costs nothing and happens once. The second casts the column, which has to happen for every row, so the index is useless and the whole table is read. The rule is the same one as in the previous lesson, and it is the most valuable rule in this module: **leave the column bare**.

It holds for a number column just as well:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT sku FROM codes WHERE id = 123"
              QUERY PLAN              
--------------------------------------
 Index Scan using codes_pkey on codes
   Index Cond: (id = 123)
(2 rows)
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT sku FROM codes WHERE id::text = '123'"
              QUERY PLAN              
--------------------------------------
 Seq Scan on codes
   Filter: ((id)::text = '123'::text)
(2 rows)
```

The column is a `bigint` and the literal an `integer`, and that pairing is fine: the implicit widening applies to the literal, the column is left alone, and the index is used. Turning the column into text to match a quoted parameter is the version of this that appears in real code, usually because the application had the value as a string.

Not every cast on a column is fatal, though:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM codes WHERE sku::varchar = '123'"
               QUERY PLAN                
-----------------------------------------
 Index Scan using codes_sku_idx on codes
   Index Cond: (sku = '123'::text)
(2 rows)
```

The cast is gone from the plan entirely. `text` and `varchar` have the same representation on disk, the catalog records the cast between them as requiring no work at all, and the planner removes it. So the thing that costs an index is a cast that computes something, not the word `::` in the predicate.

When the comparison genuinely needs a computed value, index the computation:

```console runnable
$ psql -c "CREATE INDEX codes_sku_int ON codes ((substr(sku,4)::int))"
CREATE INDEX
```

```console runnable
$ psql -q -c "ANALYZE codes"
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM codes WHERE substr(sku,4)::int = 123"
                   QUERY PLAN                    
-------------------------------------------------
 Index Scan using codes_sku_int on codes
   Index Cond: ((substr(sku, 4))::integer = 123)
(2 rows)
```

Two limits on that. The expression has to convert for every row in the table, or building the index fails on the first row that does not, and the expression has to be immutable:

```console runnable
$ psql -c "CREATE INDEX bad_idx ON codes ((sku::timestamptz))"
ERROR:  functions in index expression must be marked IMMUTABLE
```

Text to a timestamp with a time zone depends on the session's time zone, so the same row would belong in two different places in the index depending on who was looking. [[indexes]] has the rest.

## The other two engines

SQLite has no types on its columns, only preferences, and its CAST never fails:

```console runnable
$ sqlite3 ":memory:" "SELECT CAST('42abc' AS int), CAST('abc' AS int), typeof('1'), typeof(1), typeof(1.0), '42'+0, CAST(2.5 AS int);"
42|0|text|integer|real|42|2
```

It takes the longest numeric prefix it can find, gives up to zero when there is none, and truncates toward zero instead of rounding. Its columns convert on the way in when they can and keep the original when they cannot:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (n int); INSERT INTO t VALUES ('42'),('abc'); SELECT n, typeof(n) FROM t;"
42|integer
abc|text
```

MySQL converts like SQLite but tells you it did:

```console runnable
$ mysql learner -B -e "SELECT CAST('42abc' AS SIGNED); SHOW WARNINGS"
CAST('42abc' AS SIGNED)
42
Level	Code	Message
Warning	1292	Truncated incorrect INTEGER value: '42abc'
```

```console runnable
$ mysql learner -N -B -e "SELECT CAST('2026-13-01' AS DATE), CAST(2.5 AS SIGNED), CAST(3.5 AS SIGNED)"
NULL	3	4
```

A bad date is a null rather than an error, and its rounding is half away from zero like Postgres's numeric. On the way into a column, though, the modern default is strict:

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS t; CREATE TABLE t (n int); INSERT INTO t VALUES ('42abc')"
ERROR 1265 (01000) at line 1: Data truncated for column 'n' at row 1
```

So the three engines agree on the spelling of a cast and on almost nothing else. Code that has to run on more than one of them validates its input itself rather than asking what the cast will do with it.

```quiz
id: cast-rounding-directions
question: "`2.5::int` is 3 and `2.5::float8::int` is 2. Why?"
options:
  - text: The numeric cast rounds a half away from zero, and the floating point one rounds a half to even
    correct: true
    why: Two different rules, each correct for its type, disagreeing on exactly the values that fall halfway.
  - text: The second expression truncates
    why: Truncation would give 2 for 2.5 but also 3 for 3.5, and that one comes out 4.
  - text: float8 cannot represent 2.5 exactly
    why: It can; halves are exactly representable. The difference is the rounding rule, not the representation.
  - text: The casts are applied right to left in the second expression
    why: They apply left to right, numeric to float8 to integer.
explain: A total rounded by one path will not always equal the same total rounded by the other, which is why a money column belongs in numeric and its rounding belongs in one place.
```

```quiz
id: cast-contexts
question: Why does `'abcdef'::char(3)` return abc while inserting the same string into a varchar(3) column raises an error?
options:
  - text: An explicit cast to a length-limited character type truncates by definition, and an assignment to a column does not
    correct: true
    why: The standard specifies both behaviours, and Postgres implements them as written.
  - text: char and varchar differ on truncation
    why: Both truncate on an explicit cast and both refuse on assignment. The difference is the context.
  - text: The insert would succeed with an explicit cast written into it
    why: It would, and silently losing the three characters is why that is a bad habit.
  - text: The column has a check constraint on its length
    why: The length is part of the type, not a constraint.
explain: The third option is worth remembering as a mistake to avoid, since writing the cast makes the error go away by making the data wrong.
```

```quiz
id: cast-index-cost
question: Which of these predicates can still use a plain B-tree index on the text column `sku`?
options:
  - text: "`sku = '123'` and `sku::varchar = '123'`"
    correct: true
    why: The first casts only the literal; the second's cast is between two types with the same representation, so the planner removes it before planning the scan.
  - text: Only `sku = '123'`
    why: The varchar cast disappears from the plan, which the EXPLAIN output in this lesson shows.
  - text: All of them, since the planner rewrites casts automatically
    why: It removes a cast that costs nothing and keeps one that computes a value. `sku::int = 123` is a sequential scan.
  - text: "`sku::int = 123`, because the index stores the values in order anyway"
    why: The index stores the text, in text order. Nothing in it answers a question about an integer computed from the text.
explain: What costs the index is a cast that computes something per row. Recognising the free ones stops you rewriting a query that was already fine.
```

```mistakes
- **Casting the column to match the parameter.** `id::text = $1` reads as harmless and reads the whole table. Cast the parameter instead.
- **Writing an explicit cast to silence a length error.** `::varchar(3)` on the way into a varchar(3) column turns a refusal into silent data loss.
- **Expecting a cast to truncate.** It rounds. Use trunc or floor when truncation is what you mean.
- **Assuming one rounding rule.** numeric rounds a half away from zero, float8 rounds a half to even, and sums computed through the two will differ.
- **Relying on to_date being lenient.** The current server rejects an impossible day that older versions quietly moved.
- **Catching the error instead of asking first.** pg_input_is_valid answers whether a string will convert, per row, without raising.
- **Indexing an expression that is not immutable.** Anything that depends on the time zone or the locale cannot be indexed, and the error says so.
```

## Practice

```task
id: cast-the-two-roundings
title: Two rounding rules, one column of halves
goal: |
  The button below empties the working folder. Nothing else is needed; these are expressions, not tables.

  Write three files, as bare lines with no headers:

  - `numeric.txt`: one line, `1.5|2.5|3.5|-2.5` each cast straight to an integer, pipe separated in that order.
  - `float.txt`: one line, the same four values cast to a double precision number first and then to an integer.
  - `over.txt`: the first two lines of what the server says to `SELECT 1000.5::numeric(4,2)`, which is the error and the line after it.
folder: /home/learner/lab/filtering-in-depth/rounding
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/rounding
  rm -f /home/learner/lab/filtering-in-depth/rounding/*.txt
hints:
  - 'A negative literal needs parentheses before the double colon, since the cast binds tighter than the minus sign.'
  - 'Two casts in a row are written one after the other, left to right.'
  - 'The error and its DETAIL line both go to standard error, so the redirection has to take both streams.'
checks:
  - name: The numeric casts round a half away from zero
    run: cd /home/learner/lab/filtering-in-depth/rounding && test -s numeric.txt && test "$(cat numeric.txt)" = "$(psql -tAc "SELECT 1.5::int, 2.5::int, 3.5::int, (-2.5)::int")" && cat numeric.txt
    expect: "2|3|4|-3"
  - name: Through a float the halves round to even
    run: cd /home/learner/lab/filtering-in-depth/rounding && test -s float.txt && test "$(cat float.txt)" = "$(psql -tAc "SELECT 1.5::float8::int, 2.5::float8::int, 3.5::float8::int, (-2.5)::float8::int")" && cat float.txt
    expect: "2|2|4|-2"
  - name: The overflow names the precision and the scale
    run: cd /home/learner/lab/filtering-in-depth/rounding && test -s over.txt && head -2 over.txt
    expect: |
      ERROR:  numeric field overflow
      DETAIL:  A field with precision 4, scale 2 must round to an absolute value less than 10^2.
solution: |
  cd ~/lab/filtering-in-depth/rounding
  psql -tAc "SELECT 1.5::int, 2.5::int, 3.5::int, (-2.5)::int" > numeric.txt
  psql -tAc "SELECT 1.5::float8::int, 2.5::float8::int, 3.5::float8::int, (-2.5)::float8::int" > float.txt
  psql -c "SELECT 1000.5::numeric(4,2)" > over.txt 2>&1
  cat numeric.txt float.txt over.txt
```

```task
id: cast-ask-before-you-convert
title: Ask whether it converts, before it does not
goal: |
  The button below empties a second folder and creates a table `tx (s text)` with four strings in it, two of which are not integers.

  Write three files:

  - `naive.txt`: the first line of what the server says to `SELECT s::int FROM tx ORDER BY s`. Read which string it names: the cast runs while the rows are being read, so it fails on the first row stored rather than the first one in the sort.
  - `safe.txt`: for every row, `s|value`, in order of `s`, where the value is the string converted to an integer when it can be and left empty when it cannot. No error.
  - `why.txt`: one line, `message|sqlstate` for the string the server named in `naive.txt`, taken from the server rather than written by hand.
folder: /home/learner/lab/filtering-in-depth/validate
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/validate
  rm -f /home/learner/lab/filtering-in-depth/validate/*.txt
  psql -q -c "DROP TABLE IF EXISTS tx CASCADE" \
    -c "CREATE TABLE tx (s text)" \
    -c "INSERT INTO tx VALUES ('42'),('oops'),('-7'),('1e3')"
hints:
  - 'pg_input_is_valid takes the string and the name of a type, and answers true or false without raising.'
  - 'A CASE with no ELSE returns nothing for the rows that do not match, which is exactly an empty field.'
  - 'pg_input_error_info returns a row of columns, two of which are message and sql_error_code.'
  - 'The rows were stored in the order they were inserted, which is not the order the query asks for them in.'
checks:
  - name: The unguarded cast fails on the first bad row
    run: cd /home/learner/lab/filtering-in-depth/validate && test -s naive.txt && head -1 naive.txt
    expect: 'ERROR:  invalid input syntax for type integer: "oops"'
  - name: Every row comes back, and only the ones that convert have a value
    run: cd /home/learner/lab/filtering-in-depth/validate && test -s safe.txt && test "$(cat safe.txt)" = "$(psql -tAc "SELECT s, CASE WHEN pg_input_is_valid(s,'integer') THEN s::int END FROM tx ORDER BY s")" && cat safe.txt
    expect: |
      -7|-7
      1e3|
      42|42
      oops|
  - name: The reason came from the server
    run: cd /home/learner/lab/filtering-in-depth/validate && test -s why.txt && cat why.txt
    expect: 'invalid input syntax for type integer: "oops"|22P02'
solution: |
  cd ~/lab/filtering-in-depth/validate
  psql -c "SELECT s::int FROM tx ORDER BY s" > naive.txt 2>&1
  psql -tAc "SELECT s, CASE WHEN pg_input_is_valid(s,'integer') THEN s::int END FROM tx ORDER BY s" > safe.txt
  psql -tAc "SELECT message, sql_error_code FROM pg_input_error_info('oops','integer')" > why.txt
  cat naive.txt safe.txt why.txt
```

```task
id: cast-which-ones-cost
title: The three plans, and the free one
goal: |
  The button below empties a third folder and creates `codes (id bigint PRIMARY KEY, sku text)` with five thousand rows, an index on `sku`, and statistics gathered.

  Four files, each holding only the first line of a plan taken with `EXPLAIN (COSTS OFF)`, except the first:

  - `mismatch.txt`: the first line of what the server says to `SELECT * FROM codes WHERE sku = 123`.
  - `literal.txt`: the plan for `SELECT id FROM codes WHERE sku = '123'`.
  - `column.txt`: the plan for `SELECT id FROM codes WHERE sku::int = 123`.
  - `free.txt`: the plan for `SELECT id FROM codes WHERE sku::varchar = '123'`.
folder: /home/learner/lab/filtering-in-depth/plans
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/plans
  rm -f /home/learner/lab/filtering-in-depth/plans/*.txt
  psql -q -c "DROP TABLE IF EXISTS codes CASCADE" \
    -c "CREATE TABLE codes (id bigint PRIMARY KEY, sku text)" \
    -c "INSERT INTO codes SELECT g, 'sku' || g FROM generate_series(1,5000) g" \
    -c "CREATE INDEX codes_sku_idx ON codes (sku)" \
    -c "ANALYZE codes"
hints:
  - 'EXPLAIN with -tA prints bare lines, so head -1 takes the top node and nothing else.'
  - 'One of the four predicates has no operator at all, and its file holds an error rather than a plan.'
  - 'Two of the three plans are the same, and working out which two before you run them is the point of the task.'
checks:
  - name: Comparing text to a number has no operator
    run: cd /home/learner/lab/filtering-in-depth/plans && test -s mismatch.txt && head -1 mismatch.txt
    expect: "ERROR:  operator does not exist: text = integer"
  - name: Casting the literal keeps the index
    run: cd /home/learner/lab/filtering-in-depth/plans && test -s literal.txt && cat literal.txt
    expect: "Index Scan using codes_sku_idx on codes"
  - name: Casting the column loses it
    run: cd /home/learner/lab/filtering-in-depth/plans && test -s column.txt && cat column.txt
    expect: "Seq Scan on codes"
  - name: The cast between text and varchar is free
    run: cd /home/learner/lab/filtering-in-depth/plans && test -s free.txt && cat free.txt
    expect: "Index Scan using codes_sku_idx on codes"
solution: |
  cd ~/lab/filtering-in-depth/plans
  psql -c "SELECT * FROM codes WHERE sku = 123" > mismatch.txt 2>&1
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM codes WHERE sku = '123'" | head -1 > literal.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM codes WHERE sku::int = 123" | head -1 > column.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM codes WHERE sku::varchar = '123'" | head -1 > free.txt
  cat mismatch.txt literal.txt column.txt free.txt
```
