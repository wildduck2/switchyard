---
id: implicit-and-explicit-casts
title: "Implicit and explicit casts"
summary: "Where a cast comes from when no function performs it, the minus sign that arrives after the cast, the three ways a cast is carried out, the conversions the catalog never lists, the cast from a type to itself that decides whether a long string is cut or refused, and the short list of casts the parser makes without being asked."
minutes: 30
objectives:
  - Explain why int4('42') and text(42) work although no such functions exist, and why integer('42') does not
  - Predict what -1::text does, and write the cast that was meant
  - Read a cast's function and method in pg_cast, and say what a binary coercible cast costs
  - Explain the casts every type gets through its text form and every array gets from its elements
  - Trace an explicit and an implicit length check to the same sizing function and its third argument
  - Say which casts PostgreSQL applies on its own, using the type categories and their preferred types
  - Compare how SQLite and MySQL convert a value that PostgreSQL refuses to convert by itself
sources:
  - title: "PostgreSQL type conversion overview"
    url: https://www.postgresql.org/docs/18/typeconv-overview.html
  - title: "PostgreSQL type casts"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SQL-SYNTAX-TYPE-CASTS
  - title: "PostgreSQL pg_cast"
    url: https://www.postgresql.org/docs/18/catalog-pg-cast.html
  - title: "PostgreSQL CREATE CAST"
    url: https://www.postgresql.org/docs/18/sql-createcast.html
resources:
  - title: "PostgreSQL pg_type and its type categories"
    url: https://www.postgresql.org/docs/18/catalog-pg-type.html
    kind: reference
    note: "The typcategory codes and the typispreferred flag that the resolution rules in this module lean on."
  - title: "MySQL type conversion in expression evaluation"
    url: https://dev.mysql.com/doc/refman/8.4/en/type-conversion.html
    kind: reference
    note: "How MySQL turns strings into numbers in arithmetic and comparisons, and when it only warns."
  - title: "Datatypes in SQLite"
    url: https://www.sqlite.org/datatype3.html
    kind: reference
    note: "Storage classes and column affinity: the conversions SQLite applies when a value is stored or compared."
---

[[filtering-in-depth]] wrote a cast four ways, read the context column of `pg_cast`, and watched numbers round and strings get cut. This lesson takes the machinery apart: where a cast comes from when no function performs it, the three ways one is carried out, the conversions the catalog never lists, and the short list of casts the parser may make without being asked. The next three lessons lean on every part of it.

## A function call that is really a cast

`int4(4.5)` looks like a call to a function named after a type, and here it is one:

```console runnable
$ psql -c "\df int4"
                            List of functions
   Schema   | Name | Result data type | Argument data types | Type 
------------+------+------------------+---------------------+------
 pg_catalog | int4 | integer          | "char"              | func
 pg_catalog | int4 | integer          | bigint              | func
 pg_catalog | int4 | integer          | bit                 | func
 pg_catalog | int4 | integer          | boolean             | func
 pg_catalog | int4 | integer          | bytea               | func
 pg_catalog | int4 | integer          | double precision    | func
 pg_catalog | int4 | integer          | jsonb               | func
 pg_catalog | int4 | integer          | numeric             | func
 pg_catalog | int4 | integer          | real                | func
 pg_catalog | int4 | integer          | smallint            | func
(10 rows)

```

Each of these is a cast function. By convention a cast function is named after the type it produces, which is what makes the call look like a cast: `int4(4.5)` calls `int4(numeric)`. None of them takes `text`, and still:

```console runnable
$ psql -tAc "SELECT int4('4' || '2'), text(42), pg_typeof(text(42))"
42|42|text
```

There is no `int4(text)` and no `text(integer)`. When a call has one argument, no function takes exactly that argument's type, and the name is the internal name of a type, the parser asks whether the value could be converted to that type without a cast function: because the two types share one representation, or because the conversion goes through text. If it could, the call is treated as a cast. The internal name is the one in `pg_type`, so it is `int4` and not `integer`:

```console runnable
$ psql -tAc "SELECT integer('42')"
ERROR:  syntax error at or near "("
LINE 1: SELECT integer('42')
                      ^

$ psql -tAc "SELECT \"integer\"('42')"
ERROR:  function integer(unknown) does not exist
LINE 1: SELECT "integer"('42')
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

`integer` is a keyword, and the only thing a type keyword can be followed by is a quoted constant, so the parser wanted a string where it found a parenthesis. Quoted, `"integer"` is an ordinary name, and no type and no function carries it.

## The minus sign that comes too late

The double colon binds tighter than any other operator, including the minus in front of a number:

```console runnable
$ psql -tAc "SELECT -1::text"
ERROR:  operator does not exist: - text
LINE 1: SELECT -1::text
               ^
HINT:  No operator matches the given name and argument type. You might need to add an explicit type cast.

$ psql -tAc "SELECT (-1)::text, pg_typeof((-1)::text)"
-1|text
```

The constant is `1`. The minus is an operator applied afterwards, and by then the cast has made the value text, which has no minus. Parentheses put the minus first. With a numeric target both orders give the same number, which is why the habit of leaving the parentheses out survives until the target is text. [[sql-syntax]] met the same order in `-2 ^ 2`, where it worked the other way round.

## Every cast is a row, carried out one of three ways

`pg_cast` holds the function behind each cast as well as its context:

```console runnable
$ psql -tAc "SELECT casttarget::regtype, castfunc::regprocedure, castcontext, castmethod FROM pg_cast WHERE castsource = 'integer'::regtype AND casttarget::regtype::text NOT LIKE 'reg%' ORDER BY casttarget::regtype::text"
"char"|"char"(integer)|e|f
bigint|int8(integer)|i|f
bit|"bit"(integer,integer)|e|f
boolean|bool(integer)|e|f
bytea|bytea(integer)|e|f
double precision|float8(integer)|i|f
money|money(integer)|a|f
numeric|"numeric"(integer)|i|f
oid|-|i|b
real|float4(integer)|i|f
smallint|int2(integer)|a|f
```

`castmethod` says how the conversion happens:

- `f`: a function does it, the one named in `castfunc`. A cast function takes the value, and may take two more arguments: the type modifier of the target, and a flag saying whether the cast was written. The cast to `bit` takes the modifier, because a bit string has a length.
- `b`: the two types are binary coercible. The value's bytes are already a valid value of the other type, so nothing runs; the parser relabels it. `castfunc` is empty, printed as `-`. An integer and an `oid` are both four bytes. The `reg` types left out of the query are binary casts to the oid aliases from [[more-data-types]].
- `i`: the value is written out by the source type's output function and read back by the target type's input function.

Binary coercion is what makes the string types cheap to mix:

```console runnable
$ psql -tAc "SELECT castsource::regtype, casttarget::regtype, castcontext FROM pg_cast WHERE castmethod = 'b' AND castsource IN ('text'::regtype, 'varchar'::regtype, 'cidr'::regtype) ORDER BY castsource::regtype::text, casttarget::regtype::text"
character varying|character|i
character varying|text|i
cidr|inet|i
text|character|i
text|character varying|i
```

A `varchar` handed to a function that takes `text` is not converted at all. The cast from `character` to `text` is not in that list, because it has work to do:

```console runnable
$ psql -tAc "SELECT castfunc::regprocedure, castmethod FROM pg_cast WHERE castsource = 'character'::regtype AND casttarget = 'text'::regtype"
text(character)|f

$ psql -tAc "SELECT '[' || 'ab  '::char(4)::text || ']', '[' || 'ab  '::varchar(4)::text || ']'"
[ab]|[ab  ]
```

The function drops the padding a `char` column adds. The `varchar` kept its two spaces, because its cast to `text` is a relabelling and does nothing to the bytes.

psql shows the same catalog with the context spelled out, and a type name matches either side of the cast:

```console runnable
$ psql -c "\dC real"
                         List of casts
   Source type    |   Target type    | Function |   Implicit?   
------------------+------------------+----------+---------------
 bigint           | real             | float4   | yes
 double precision | real             | float4   | in assignment
 integer          | real             | float4   | yes
 jsonb            | real             | float4   | no
 numeric          | real             | float4   | yes
 real             | bigint           | int8     | in assignment
 real             | double precision | float8   | yes
 real             | integer          | int4     | in assignment
 real             | numeric          | numeric  | in assignment
 real             | smallint         | int2     | in assignment
 smallint         | real             | float4   | yes
(11 rows)

```

Every conversion into `real` from an integer type or from `numeric` is implicit, though a `real` keeps only about six significant digits, so a `bigint` or a long `numeric` can lose some on the way. Implicit means the conversion runs up the line of number types, from the exact ones towards floating point, and not that nothing is lost. Going back down, to an integer or to `numeric`, happens on its own only on the way into a column, and so does the step down from `double precision`. The one from `jsonb` is explicit: a JSON number becomes a `real` only when the query asks.

## Casts the catalog does not list

`pg_cast` has no row for a date becoming text, and the conversion works anyway, in both directions:

```console runnable
$ psql -tAc "SELECT count(*) FROM pg_cast WHERE castsource = 'date'::regtype AND casttarget = 'text'::regtype"
0

$ psql -tAc "SELECT (date '2026-10-25')::text || ' 09:00', ('2026-10-25'::text)::date + 1, (point '(1,2)')::text, ('(1,2)'::text)::point"
2026-10-25 09:00|2026-10-26|(1,2)|(1,2)
```

Every type has an input function, which reads its text form, and an output function, which writes it. PostgreSQL builds a cast out of those, the `i` method, between any type and the string types, without a row in the catalog. The two directions have different contexts. To a string type it is an assignment cast, from a string type it is explicit only:

```console runnable
$ psql -q -c "CREATE TABLE kept (t text, d date, v varchar(3))"

$ psql -c "INSERT INTO kept (t) VALUES (date '2026-10-25')"
INSERT 0 1

$ psql -c "INSERT INTO kept (d) SELECT t FROM kept"
ERROR:  column "d" is of type date but expression is of type text
LINE 1: INSERT INTO kept (d) SELECT t FROM kept
                                    ^
HINT:  You will need to rewrite or cast the expression.
```

The date went into the text column with nobody asking, and the text will not go back into a date column unless the query writes `t::date`. An expression never produces or consumes text silently, a rule this lesson comes back to below.

Arrays have no rows in `pg_cast` either. An array converts when its element type does, one element at a time, using whatever cast the elements have:

```console runnable
$ psql -tAc "SELECT ARRAY[1.5, 2.5]::int[], ARRAY[1.5, 2.5]::float8[]::int[], ARRAY[1, 2]::text[], pg_typeof(ARRAY[1, 2]::text[])"
{2,3}|{2,2}|{1,2}|text[]
```

Each element rounded the way its own type rounds: a `numeric` half away from zero, a `double precision` half to even. The cast to `text[]` went through the text form of each integer.

## The cast from a type to itself

A few rows in `pg_cast` have the same type on both sides:

```console runnable
$ psql -tAc "SELECT castsource::regtype, castfunc::regprocedure FROM pg_cast WHERE castsource = casttarget ORDER BY castsource::regtype::text"
bit|"bit"(bit,integer,boolean)
bit varying|varbit(bit varying,integer,boolean)
character|bpchar(character,integer,boolean)
character varying|"varchar"(character varying,integer,boolean)
interval|"interval"(interval,integer)
numeric|"numeric"(numeric,integer)
time with time zone|timetz(time with time zone,integer)
time without time zone|"time"(time without time zone,integer)
timestamp with time zone|timestamptz(timestamp with time zone,integer)
timestamp without time zone|"timestamp"(timestamp without time zone,integer)
```

These are sizing casts. They do not change the type; they fit a value to a type modifier, the number in `varchar(3)` or `numeric(6,2)`. The modifier arrives as an integer, stored with each column:

```console runnable
$ psql -tAc "SELECT atttypmod FROM pg_attribute WHERE attrelid = 'kept'::regclass AND attname = 'v'"
7
```

For the string types it is the declared length plus four, the size of the header every variable-length value carries. The functions for the string and bit types take a third argument, and it is the whole difference between a cast that cuts and a column that refuses:

```console runnable
$ psql -tAc "SELECT \"varchar\"('abcdef'::varchar, 7, true)"
abc

$ psql -tAc "SELECT \"varchar\"('abcdef'::varchar, 7, false)"
ERROR:  value too long for type character varying(3)
```

The third argument says whether the cast was written in the query. `'abcdef'::varchar(3)` calls this function with `true`, and the value is cut to three characters, as the SQL standard requires of an explicit cast. Storing into a `varchar(3)` column calls it with `false`, and the value is refused. The behaviour [[filtering-in-depth]] observed from outside is one argument to one function.

## The casts that happen on their own

Which casts are implicit was decided type by type, but the decisions follow a plan. Every type belongs to a category, and a category can have preferred types:

```console runnable
$ psql -tAc "SELECT typcategory, typname FROM pg_type WHERE typispreferred ORDER BY 1, 2"
B|bool
D|timestamptz
I|inet
N|float8
N|oid
S|text
T|interval
V|varbit
```

`N` is numeric, `S` string, `D` date and time, `T` timespan, `B` boolean, `I` network and `V` bit string. Implicit casts almost always stay inside a category, and run towards its preferred type. Among the number types it is one direction only:

```console runnable
$ psql -tAc "SELECT s.typname, string_agg(t.typname::text, ' ' ORDER BY t.typname) FROM pg_cast c JOIN pg_type s ON s.oid = c.castsource JOIN pg_type t ON t.oid = c.casttarget WHERE c.castcontext = 'i' AND s.typname IN ('int2', 'int4', 'int8', 'numeric', 'float4', 'float8') AND t.typname IN ('int2', 'int4', 'int8', 'numeric', 'float4', 'float8') GROUP BY s.typname ORDER BY array_position('{int2,int4,int8,numeric,float4,float8}'::text[], s.typname::text)"
int2|float4 float8 int4 int8 numeric
int4|float4 float8 int8 numeric
int8|float4 float8 numeric
numeric|float4 float8
float4|float8
```

Each type converts implicitly to every type to its right in the list `int2 int4 int8 numeric float4 float8`, and to none to its left. `float8`, the preferred type, has no row: nothing is implicitly converted out of it. When an operator or a function needs a number of another type, these are the only conversions it can reach for, and the next lesson shows how it chooses among them.

Across categories the parser converts almost nothing. Conversion to text was implicit once, and it no longer is:

```console runnable
$ psql -tAc "SELECT length(12345)"
ERROR:  function length(integer) does not exist
LINE 1: SELECT length(12345)
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.

$ psql -tAc "SELECT length(12345::text), 12345 || ' km', pg_typeof(12345 || ' km')"
5|12345 km|text
```

Before PostgreSQL 8.3 every type converted to text on its own, and `length(12345)` was 5. It also meant that a comparison between a date and a number could quietly become a comparison between two strings, so the implicit casts to text were removed. Concatenation still accepts a number because `||` has a form that takes any value that is not an array on one side and converts it itself, which is a property of that operator and not a cast.

A quoted literal is the case that looks like an implicit cast and is not one:

```console runnable
$ psql -tAc "SELECT 1 = '1', pg_typeof('1')"
t|unknown

$ psql -tAc "SELECT 1 = '1'::text"
ERROR:  operator does not exist: integer = text
LINE 1: SELECT 1 = '1'::text
                 ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

The bare `'1'` is not text. It is `unknown`, a constant waiting for a type, and the comparison with an integer gives it one: the string is read by the integer input function, and two integers are compared. Once the constant is text, which is what a cast or a text column makes it, nothing converts it to an integer unless the query asks.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT '2' + 1, '2.5' + 1, '12abc' + 1, 'abc' + 1, length(12345), 12345 || ' km', 1 = '1';"
3|3.5|13|1|5|12345 km|0

$ sqlite3 ":memory:" "CREATE TABLE t (i INTEGER, s TEXT); INSERT INTO t VALUES (1, '1'); SELECT i = '1', s = 1, i = s, 1 = '1' FROM t;"
1|1|1|0
```

SQLite converts in arithmetic without ever failing: it reads the longest prefix of the string that looks like a number, so `'12abc'` is 12 and `'abc'` is 0. A number handed to a string function is used as its text. Comparisons depend on where the values come from. Two constants are compared as they are, and the integer 1 and the string `'1'` are simply different values. A column brings its declared type's affinity with it, so `i = '1'` reads the string as a number, `s = 1` reads the number as text, and all three comparisons that involve a column are true.

```console runnable
$ mysql learner -N -B -e "SELECT '2' + 1, '2.5' + 1, '12abc' + 1, 'abc' + 1, LENGTH(12345), CONCAT(12345, ' km'), 1 = '1', 'abc' = 0; SHOW WARNINGS"
3	3.5	13	1	5	12345 km	1	1
Warning	1292	Truncated incorrect DOUBLE value: '12abc'
Warning	1292	Truncated incorrect DOUBLE value: 'abc'
Warning	1292	Truncated incorrect DOUBLE value: 'abc'
```

MySQL converts a string to a number wherever a number is needed and a number to a string wherever a string is needed, in arithmetic, in function calls and in comparisons alike. It records a warning when a string is only partly a number instead of failing, and `'abc' = 0` is true, because `'abc'` became 0. The warnings reach only a client that asks for them with `SHOW WARNINGS`. PostgreSQL refused every one of these conversions except the arithmetic on `'2'`, which works there because the literal has no type.

```quiz
id: casts-function-style
question: int4('4' || '2') returns 42, but integer('4' || '2') is a syntax error. Why?
options:
  - text: A one-argument call named after a type's internal name becomes a cast when no function matches, and integer is a keyword rather than an internal name
    correct: true
  - There is a function int4(text), and none called integer
  - integer only accepts numbers, and the argument is text
  - The double colon is required when the argument is an expression
explain: No int4(text) exists. The parser treats the call as a cast because int4 is the name of the type in pg_type and text converts to it through the text form. integer is a keyword, so a quoted string is the only thing that may follow it.
```

```quiz
id: casts-minus-first
question: What does SELECT -1::text do?
options:
  - text: It fails, because the cast binds before the minus, and text has no minus operator
    correct: true
  - It returns the text -1
  - It returns the integer -1, because the minus makes the constant a number
  - It returns the text 1, because the minus is dropped
explain: The constant is 1 and the minus is an operator applied after the cast. (-1)::text gives the text -1.
```

```quiz
id: casts-binary
question: The cast from varchar to text has castmethod b. What does the server do when it applies it?
options:
  - text: Nothing at run time; the same bytes are read as the other type
    correct: true
  - It calls the function named in castfunc
  - It writes the value out as text and reads it back in
  - It copies the value and drops trailing spaces
explain: Binary coercible types share a representation, so the cast is a relabelling. The cast from character to text is a function instead, because it drops the padding.
```

```quiz
id: casts-sizing-flag
question: "'abcdef'::varchar(3) returns abc, but storing 'abcdef' into a varchar(3) column fails. What makes the difference?"
options:
  - text: Both call the sizing function varchar(varchar, integer, boolean), and its third argument is true only for a cast written in the query
    correct: true
  - The column has a constraint that the cast does not
  - The cast goes through text and the column does not
  - The column was declared with a length and the cast was not
explain: The sizing cast from a type to itself fits a value to the modifier. With the explicit flag it cuts, as the standard says an explicit cast must; without it, it refuses anything but spaces past the length.
```

```quiz
id: casts-implicit-direction
question: Which of these conversions can PostgreSQL apply on its own while resolving an expression?
options:
  - text: integer to numeric
    correct: true
  - double precision to numeric
  - integer to text
  - text to integer
explain: Among the number types, implicit casts run towards double precision and never back. Nothing converts implicitly to or from text, apart from the string types among themselves.
```

```mistakes
- **Writing -1::text.** The cast binds before the minus; write (-1)::text.
- **Calling integer(x) or double precision(x).** The function-style cast needs the internal name: int4(x), float8(x), or write CAST(x AS integer).
- **Expecting a number to become text by itself.** length(12345) finds no function; cast the number, or use an operator such as || that converts on its own.
- **Looking in pg_cast for the conversion to text.** The casts through the text form are built from each type's input and output functions and are not listed, and neither are the casts between array types.
- **Trusting an explicit cast to check a length.** The sizing function cuts when the cast is written; only storing into the column refuses.
- **Reading implicit as lossless.** bigint to real is implicit and can drop digits; implicit only means the conversion runs towards the preferred type.
- **Assuming MySQL refuses what PostgreSQL refuses.** It converts 'abc' to 0 in an expression and only warns.
```

## Practice

```task
id: casts-the-catalog
title: The rows behind the casts
goal: |
  The button below empties the working folder, drops the table if it is there, and creates `labels (code varchar(10), padded char(6))`.

  Write four files, as bare lines with no headers:

  - `funcs.txt`: for the casts from `integer` to `bigint`, `boolean`, `oid` and `smallint`, one line per target in that order, pipe separated, the target, its `castfunc` read as a `regprocedure`, and its `castmethod`.
  - `binary.txt`: one line, pipe separated, the `castmethod` of the cast from `varchar` to `text` and of the one from `character` to `text`.
  - `listed.txt`: one line, pipe separated, the number of rows in `pg_cast` from `date` to `text` and from `integer[]` to `text[]`.
  - `typmod.txt`: one line, pipe separated, the `atttypmod` of the columns `code` and `padded`.
folder: /home/learner/lab/type-conversion/casts-catalog
setup: |
  mkdir -p /home/learner/lab/type-conversion/casts-catalog
  rm -f /home/learner/lab/type-conversion/casts-catalog/*.txt
  psql -q -c "DROP TABLE IF EXISTS labels CASCADE" \
    -c "CREATE TABLE labels (code varchar(10), padded char(6))"
hints:
  - 'castsource and casttarget are type oids, so compare them with a regtype such as ''integer''::regtype, and read castfunc with ::regprocedure.'
  - 'Casts through the text form, and casts between array types, have no rows in pg_cast.'
  - 'pg_attribute has one row per column; attrelid is the table, which ''labels''::regclass names.'
checks:
  - name: A function, or a relabelling
    run: cd /home/learner/lab/type-conversion/casts-catalog && test -s funcs.txt && cat funcs.txt
    expect: |
      bigint|int8(integer)|f
      boolean|bool(integer)|f
      oid|-|b
      smallint|int2(integer)|f
  - name: The padding is the work
    run: cd /home/learner/lab/type-conversion/casts-catalog && test -s binary.txt && cat binary.txt
    expect: "b|f"
  - name: Not in the catalog
    run: cd /home/learner/lab/type-conversion/casts-catalog && test -s listed.txt && cat listed.txt
    expect: "0|0"
  - name: The length plus the header
    run: cd /home/learner/lab/type-conversion/casts-catalog && test -s typmod.txt && cat typmod.txt
    expect: "14|10"
solution: |
  cd ~/lab/type-conversion/casts-catalog
  psql -tAc "SELECT casttarget::regtype, castfunc::regprocedure, castmethod FROM pg_cast WHERE castsource = 'integer'::regtype AND casttarget IN ('bigint'::regtype, 'boolean'::regtype, 'oid'::regtype, 'smallint'::regtype) ORDER BY casttarget::regtype::text" > funcs.txt
  psql -tAc "SELECT (SELECT castmethod FROM pg_cast WHERE castsource = 'varchar'::regtype AND casttarget = 'text'::regtype), (SELECT castmethod FROM pg_cast WHERE castsource = 'character'::regtype AND casttarget = 'text'::regtype)" > binary.txt
  psql -tAc "SELECT (SELECT count(*) FROM pg_cast WHERE castsource = 'date'::regtype AND casttarget = 'text'::regtype), (SELECT count(*) FROM pg_cast WHERE castsource = 'integer[]'::regtype AND casttarget = 'text[]'::regtype)" > listed.txt
  psql -tAc "SELECT (SELECT atttypmod FROM pg_attribute WHERE attrelid = 'labels'::regclass AND attname = 'code'), (SELECT atttypmod FROM pg_attribute WHERE attrelid = 'labels'::regclass AND attname = 'padded')" > typmod.txt
  cat funcs.txt binary.txt listed.txt typmod.txt
```

```task
id: casts-calls-that-cast
title: Calls that are casts
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `calls.txt`: one line, pipe separated, `int4('7' || '0')`, `text(70)` and the type of `text(70)`.
  - `noname.txt`: one line, the count of lines saying a function called `integer` does not exist, from calling `"integer"('70')`.
  - `minus.txt`: one line, pipe separated, the count of lines saying an operator does not exist, from casting `-7` to text without parentheses, and the result of casting it with them.
  - `arrays.txt`: one line, pipe separated, the array `ARRAY[0.5, 1.5, 2.5]` cast to `int[]`, and the same array cast to `float8[]` first and then to `int[]`.
folder: /home/learner/lab/type-conversion/casts-calls
setup: |
  mkdir -p /home/learner/lab/type-conversion/casts-calls
  rm -f /home/learner/lab/type-conversion/casts-calls/*.txt
hints:
  - 'A one-argument call named after a type in pg_type is a cast when no function matches it.'
  - 'Send the standard error of psql into the pipeline with 2>&1 before counting what it printed. Inside double quotes, write the quoted name as \"integer\".'
  - 'An array is cast one element at a time, and each element rounds the way its own type does.'
checks:
  - name: Two calls that no function answers
    run: cd /home/learner/lab/type-conversion/casts-calls && test -s calls.txt && cat calls.txt
    expect: "70|70|text"
  - name: Not an internal name
    run: cd /home/learner/lab/type-conversion/casts-calls && test -s noname.txt && cat noname.txt
    expect: "1"
  - name: The cast came first
    run: cd /home/learner/lab/type-conversion/casts-calls && test -s minus.txt && cat minus.txt
    expect: "1|-7"
  - name: Half away from zero, then half to even
    run: cd /home/learner/lab/type-conversion/casts-calls && test -s arrays.txt && cat arrays.txt
    expect: "{1,2,3}|{0,2,2}"
solution: |
  cd ~/lab/type-conversion/casts-calls
  psql -tAc "SELECT int4('7' || '0'), text(70), pg_typeof(text(70))" > calls.txt
  psql -tAc "SELECT \"integer\"('70')" 2>&1 | grep -c 'function integer(unknown) does not exist' > noname.txt
  a=$(psql -tAc "SELECT -7::text" 2>&1 | grep -c 'operator does not exist')
  b=$(psql -tAc "SELECT (-7)::text")
  echo "$a|$b" > minus.txt
  psql -tAc "SELECT ARRAY[0.5, 1.5, 2.5]::int[], ARRAY[0.5, 1.5, 2.5]::float8[]::int[]" > arrays.txt
  cat calls.txt noname.txt minus.txt arrays.txt
```

```task
id: casts-on-their-own
title: On its own, or not at all
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `implicit.txt`: one line, the targets of the implicit casts from `smallint`, read as `regtype`, in alphabetical order and separated by commas, leaving out the targets whose name starts with `reg`.
  - `preferred.txt`: for the type categories `N`, `S` and `D`, one line per category in that order, pipe separated, the category and the names of its preferred types in alphabetical order separated by commas.
  - `nofunction.txt`: one line, the count of lines saying a function does not exist, from taking the `length` of the integer `2026`.
  - `nooperator.txt`: one line, the count of lines saying an operator does not exist, from comparing `5` with `'5'` cast to text.
folder: /home/learner/lab/type-conversion/casts-implicit
setup: |
  mkdir -p /home/learner/lab/type-conversion/casts-implicit
  rm -f /home/learner/lab/type-conversion/casts-implicit/*.txt
hints:
  - 'castcontext is i for an implicit cast, and casttarget::regtype::text gives the name to sort and filter on.'
  - 'pg_type has typcategory and typispreferred; string_agg with an ORDER BY inside it joins the names.'
  - 'A quoted constant has the type unknown until an expression gives it one; once it is text, nothing converts it to a number by itself.'
checks:
  - name: Upwards, towards double precision
    run: cd /home/learner/lab/type-conversion/casts-implicit && test -s implicit.txt && cat implicit.txt
    expect: "bigint,double precision,integer,numeric,oid,real"
  - name: The preferred types
    run: cd /home/learner/lab/type-conversion/casts-implicit && test -s preferred.txt && cat preferred.txt
    expect: |
      N|float8,oid
      S|text
      D|timestamptz
  - name: No length for an integer
    run: cd /home/learner/lab/type-conversion/casts-implicit && test -s nofunction.txt && cat nofunction.txt
    expect: "1"
  - name: Text does not become a number
    run: cd /home/learner/lab/type-conversion/casts-implicit && test -s nooperator.txt && cat nooperator.txt
    expect: "1"
solution: |
  cd ~/lab/type-conversion/casts-implicit
  psql -tAc "SELECT string_agg(casttarget::regtype::text, ',' ORDER BY casttarget::regtype::text) FROM pg_cast WHERE castsource = 'smallint'::regtype AND castcontext = 'i' AND casttarget::regtype::text NOT LIKE 'reg%'" > implicit.txt
  psql -tAc "SELECT c, (SELECT string_agg(typname::text, ',' ORDER BY typname) FROM pg_type WHERE typcategory::text = c AND typispreferred) FROM unnest(ARRAY['N', 'S', 'D']) WITH ORDINALITY AS u(c, n) ORDER BY n" > preferred.txt
  psql -tAc "SELECT length(2026)" 2>&1 | grep -c 'function length(integer) does not exist' > nofunction.txt
  psql -tAc "SELECT 5 = '5'::text" 2>&1 | grep -c 'operator does not exist' > nooperator.txt
  cat implicit.txt preferred.txt nofunction.txt nooperator.txt
```
