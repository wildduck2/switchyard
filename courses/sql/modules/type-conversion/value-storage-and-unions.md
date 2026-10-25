---
id: value-storage-and-unions
title: "Storage, unions and CASE"
summary: "The three steps a value takes into a column, the untyped literal that a subquery turns into text on the way, the trailing spaces a varchar lets through, and the algorithm that gives a UNION, a CASE, an ARRAY or a GREATEST one type: the categories it insists on, the order that decides between char and text, the ELSE that counts first, the chain of unions that fails on its first pair, and the domain that survives only among its own."
minutes: 30
objectives:
  - Walk the three steps a value takes into a column, and name the step that refuses it
  - Predict whether an untyped literal reaches a column as a literal or as text, through a subquery or a VALUES list
  - Explain the trailing spaces a varchar column accepts and drops, and the padding a char column adds
  - Walk the steps that give a UNION, a CASE, an ARRAY, a COALESCE or a GREATEST one type
  - Predict when the order of the inputs decides the type, and what that does to duplicates and trailing spaces
  - Fix a chain of UNIONs that fails on its first pair, and say when a domain survives a CASE
  - Compare how SQLite and MySQL type a stored value and a union column
sources:
  - title: "PostgreSQL value storage"
    url: https://www.postgresql.org/docs/18/typeconv-query.html
  - title: "PostgreSQL UNION, CASE and related constructs"
    url: https://www.postgresql.org/docs/18/typeconv-union-case.html
  - title: "PostgreSQL SELECT output columns"
    url: https://www.postgresql.org/docs/18/typeconv-select.html
resources:
  - title: "PostgreSQL VALUES"
    url: https://www.postgresql.org/docs/18/sql-values.html
    kind: reference
    note: "How a VALUES list types its columns, and why the one in an INSERT takes the column types instead."
  - title: "SQLite STRICT tables"
    url: https://www.sqlite.org/stricttables.html
    kind: reference
    note: "The table option that makes SQLite refuse a value of the wrong type instead of storing it as it is."
  - title: "MySQL UNION"
    url: https://dev.mysql.com/doc/refman/8.4/en/union.html
    kind: reference
    note: "How MySQL takes the type and the length of a union column from all of its branches."
---

[[filtering-in-depth]] stored 42.7 in an integer column as 43 and refused a six-character string in a `varchar(3)`, and this module's first lesson stored a date in a text column. Those are outcomes of one procedure, the one every `INSERT` and `UPDATE` runs for each value it stores. The second half of this lesson is the other procedure that has nothing to do with operators or functions: the one that finds one type for several values, in a `UNION`, a `CASE` and their relatives.

## The way into a column

A value goes into a column in three steps:

1. If it already has the column's type, it is stored as it is.
2. Otherwise it is converted: by an implicit or assignment cast if `pg_cast` has one, or, for an untyped literal, by the column type's input function reading the text.
3. If the column's type has a sizing cast, the cast from the type to itself, it is applied with the size the column declares.

The third step is the one that pads and checks. A `char(10)` column shows it working on a value that arrived as text:

```console runnable
$ psql -q -c "CREATE TABLE padded (v char(10), w varchar(3))" -c "INSERT INTO padded (v) SELECT 'abc' || 'def'"

$ psql -tAc "SELECT v, octet_length(v), pg_typeof(v) FROM padded"
abcdef    |10|character
```

The two literals were concatenated as text, by the string bias from this module's operator lesson, so step 1 found a `text` value for a `char(10)` column. Step 2 converted it with the binary cast from `text` to `char`. Step 3 called the sizing function, `bpchar(character, integer, boolean)`, with the column's size, and it added the four spaces. The same function checks the length, and it has one exception to the rule that a longer value is refused:

```console runnable
$ psql -c "INSERT INTO padded (w) VALUES ('abc   ')" -c "INSERT INTO padded (w) VALUES ('abc  d')"
INSERT 0 1
ERROR:  value too long for type character varying(3)

$ psql -tAc "SELECT '[' || w || ']', octet_length(w) FROM padded WHERE w IS NOT NULL"
[abc]|3
```

Characters past the declared length are refused unless every one of them is a space, and then they are dropped without a word. Six characters went into a three-character column, and three of them are gone.

## Literals, and literals that have become text

Step 2 treats a literal with no type differently from a value of type `text`:

```console runnable
$ psql -q -c "CREATE TABLE stored (d date, b boolean)"

$ psql -c "INSERT INTO stored VALUES ('2026-10-25', 'yes')" -c "INSERT INTO stored (b) VALUES (1)" -c "INSERT INTO stored (b) VALUES ('yes'::text)"
INSERT 0 1
ERROR:  column "b" is of type boolean but expression is of type integer
LINE 1: INSERT INTO stored (b) VALUES (1)
                                       ^
HINT:  You will need to rewrite or cast the expression.
ERROR:  column "b" is of type boolean but expression is of type text
LINE 1: INSERT INTO stored (b) VALUES ('yes'::text)
                                       ^
HINT:  You will need to rewrite or cast the expression.
```

The untyped `'yes'` went to the boolean input function, which accepts it. The integer `1` needs a cast from `integer` to `boolean`, and that cast exists but is explicit only. `'yes'::text` is no longer a literal: it is a text value, and a conversion from text to another type through the input function is explicit only too. Both refusals happen at step 2, before any value is read.

A literal keeps its chance to be read by the input function only as long as it stays where the column can see it:

```console runnable
$ psql -c "INSERT INTO stored (d) SELECT '2026-10-26'" -c "INSERT INTO stored (d) SELECT x FROM (SELECT '2026-10-27' AS x) s"
INSERT 0 1
ERROR:  column "d" is of type date but expression is of type text
LINE 1: INSERT INTO stored (d) SELECT x FROM (SELECT '2026-10-27' AS...
                                      ^
HINT:  You will need to rewrite or cast the expression.

$ psql -tAc "SELECT pg_typeof(x) FROM (SELECT '2026-10-27' AS x) s"
text
```

In an `INSERT ... SELECT`, an untyped literal in the select list takes the type of the column it is going into. One level down, in the subquery, nothing tells the literal what it is, and an output column of a `SELECT` with no type is resolved as `text`. By the time it reaches the outer query it is a text value, and step 2 refuses it. A `VALUES` list behaves the same way: the one written directly in an `INSERT` is typed by the columns, and one used anywhere else is typed from its own rows, by the rules in the next section, which make a column of untyped literals `text`. The fix is to cast where the literal is written, as in `'2026-10-27'::date`.

## One type for many values

A `UNION` needs one type for each output column, a `CASE` one type for all its branches, and an `ARRAY[]`, a multi-row `VALUES`, `COALESCE`, `GREATEST` and `LEAST` one type for all their values. They all use the same steps:

1. If every input has the same type, and it is not `unknown`, that is the type.
2. Otherwise a domain counts as its base type.
3. If every input is `unknown`, the type is `text`. Otherwise the unknown inputs take no part in the steps that follow.
4. If the inputs left are not all in one category, fail.
5. Take the first input's type as the candidate and go through the others from left to right. When the candidate converts implicitly to the next type and the next type does not convert back, the next type becomes the candidate. A preferred type, once it is the candidate, stays.
6. Convert every input to the candidate, and fail if one has no implicit cast to it.

```console runnable
$ psql -tAc "SELECT pg_typeof(ARRAY[1, 2.5]), pg_typeof(GREATEST(1, 2.5::real)), pg_typeof(COALESCE(NULL, 'x')), GREATEST('10', '9'), GREATEST(10, '9')"
numeric[]|real|text|9|10
```

An integer converts to `numeric` and to `real` implicitly and neither converts back, so step 5 moves to them. Two untyped literals become `text` at step 3, which makes `GREATEST('10', '9')` a comparison between texts, with the same answer as `'10' > '9'` in the last lessons. With one integer among them, the literal is left out until step 6 and then read as an integer. The two ways to fail:

```console runnable
$ psql -c "SELECT ARRAY[1, true]"
ERROR:  ARRAY types integer and boolean cannot be matched
LINE 1: SELECT ARRAY[1, true]
                        ^

$ psql -c "SELECT date '2026-10-25' UNION SELECT time '09:00'"
ERROR:  UNION could not convert type time without time zone to date
LINE 1: SELECT date '2026-10-25' UNION SELECT time '09:00'
                                              ^
```

`cannot be matched` is step 4: a number and a boolean are in different categories. `could not convert` is step 6: a date and a time are both in the date and time category, but neither converts to the other implicitly, so `date` stayed the candidate and the time had no way to reach it.

## When the order decides

Step 5 moves the candidate only when the conversion goes one way. Between `char` and `text` it goes both ways, so the first input's type stays, unless the first input is `text`, which is preferred anyway. The difference is not only in the name of the type:

```console runnable
$ psql -tAc "SELECT pg_typeof(x), count(*) FROM (SELECT 'ab'::char(3) AS x UNION SELECT 'ab '::text) u GROUP BY 1"
character|1

$ psql -tAc "SELECT pg_typeof(x), count(*) FROM (SELECT 'ab '::text AS x UNION SELECT 'ab'::char(3)) u GROUP BY 1"
text|2
```

With `char` first the column is `char`, the text value is converted to it, and two `char` values that differ only in trailing spaces are equal, so `UNION` kept one. With `text` first the column is `text`, the `char` value loses its padding on the way, `'ab '` keeps its space, and the two rows are different. The same branches in the other order give a different number of rows.

A `CASE` has one more rule about order: its `ELSE` counts as the first input, before the `THEN` branches.

```console runnable
$ psql -tAc "SELECT '[' || CASE WHEN true THEN 'ab '::text ELSE 'ab'::char(3) END || ']', '[' || CASE WHEN false THEN 'ab'::char(3) ELSE 'ab '::text END || ']'"
[ab]|[ab ]
```

Both expressions return the text value `'ab '`. In the first, the `ELSE` is a `char`, so the whole `CASE` is typed `char`, the chosen value is converted to it, and the concatenation drops the trailing space when it converts the `char` back to text. In the second, the `ELSE` is text, and the space survives.

## A chain of unions

`UNION`, `INTERSECT` and `EXCEPT` are resolved in pairs, from the left. The other constructs take all their inputs at once:

```console runnable
$ psql -c "SELECT NULL UNION SELECT NULL UNION SELECT 1"
ERROR:  UNION types text and integer cannot be matched
LINE 1: SELECT NULL UNION SELECT NULL UNION SELECT 1
                                                   ^

$ psql -tAc "SELECT pg_typeof(x), count(*) FROM (SELECT NULL::integer AS x UNION SELECT NULL UNION SELECT 1) u GROUP BY 1"
integer|2
```

The first pair is two untyped nulls, which step 3 makes `text`. The second pair is then `text` and `integer`, in different categories. `SELECT NULL UNION SELECT 1` on its own works, because the unknown is left out and the integer decides; it is only a pair of unknowns that settles on text before the integer is seen. Giving the first null a type fixes the chain. The two rows are the null and the 1: `UNION` treats the two nulls as duplicates of each other.

## A domain keeps its name only among its own

Step 1 is the only step that can return a domain:

```console runnable
$ psql -c "CREATE DOMAIN caps AS text CHECK (VALUE = upper(VALUE))"
CREATE DOMAIN

$ psql -tAc "SELECT pg_typeof(CASE WHEN true THEN 'A'::caps ELSE 'B'::caps END), pg_typeof(CASE WHEN true THEN 'A'::caps ELSE 'b' END), CASE WHEN false THEN 'A'::caps ELSE 'b' END"
caps|text|b
```

When every branch is a `caps`, the `CASE` is one. When one branch is an untyped literal, step 1 does not apply, step 2 turns `caps` into `text`, and the literal becomes text too. The result is not a `caps`, so nothing checks it, and the lower-case `b` comes out. [[data-types]] made domains to guard values; a guard on the result of a `CASE` needs a cast on the `CASE` itself.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT count(*) FROM (SELECT 1 UNION SELECT '1'); SELECT typeof(x) FROM (SELECT 1 AS x UNION ALL SELECT 2.5 UNION ALL SELECT 'a'); CREATE TABLE s (n INTEGER) STRICT; INSERT INTO s VALUES ('42'); SELECT n, typeof(n) FROM s; INSERT INTO s VALUES ('abc');"
2
integer
real
text
42|integer
Error: stepping, cannot store TEXT value in INTEGER column s.n (19)
```

SQLite gives a union column no type at all. Every value keeps its own storage class, so the integer 1 and the text `'1'` are different values and `UNION` keeps both, where PostgreSQL resolves the column as `integer` and keeps one. Storing a value normally converts it only if the column's affinity can, and keeps it as it is otherwise. A `STRICT` table is the exception: it still converts `'42'` to an integer, and it refuses a value that cannot be converted, much as PostgreSQL's step 2 does.

```console runnable
$ mysql learner -N -B -e "SELECT COUNT(*) FROM (SELECT 1 UNION SELECT '1') u; DROP TABLE IF EXISTS uni; CREATE TABLE uni AS SELECT 1 AS a UNION SELECT 'abc'; SELECT COLUMN_TYPE FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = 'learner' AND TABLE_NAME = 'uni'"
1
varchar(3)
```

MySQL finds one type for a union column from all its branches at once, and when a number meets a string the column is a string, long enough for the longest value. The integer becomes `'1'`, equal to the other `'1'`, and one row is left.

```quiz
id: store-literal-or-text
question: Inserting 'yes' into a boolean column works, but inserting 'yes'::text fails. Why?
options:
  - text: An untyped literal goes to the column type's input function, while a text value needs a cast, and text to boolean is explicit only
    correct: true
  - The cast makes the string longer
  - Boolean columns accept only true and false
  - The input function rejects text with a type name
explain: Both are refused or accepted at step 2, before any value is read. A literal written directly for the column keeps its chance to be read by the input function.
```

```quiz
id: store-subquery-text
question: INSERT INTO t (d) SELECT x FROM (SELECT '2026-10-27' AS x) s fails for a date column, while INSERT INTO t (d) SELECT '2026-10-27' works. Why?
options:
  - text: In the subquery nothing gives the literal a type, so it becomes text, and text does not convert to date on assignment
    correct: true
  - Subqueries cannot be used in an INSERT
  - The column alias x hides the type
  - Dates must be written with the date keyword in a subquery
explain: Only the select list of the INSERT itself takes the column types. Cast the literal where it is written, or cast x in the outer query.
```

```quiz
id: union-order
question: SELECT 'ab'::char(3) UNION SELECT 'ab '::text returns one row; with the branches swapped it returns two. Why?
options:
  - text: char and text convert to each other implicitly, so the first type stays, and char compares without trailing spaces while text compares with them
    correct: true
  - UNION removes duplicates only from the first branch
  - The second query sorts the rows differently
  - char(3) cannot hold a trailing space
explain: Step 5 moves the candidate only when a conversion goes one way. text is preferred, so it stays once it is first; char stays when it is first.
```

```quiz
id: case-else-first
question: What type is CASE WHEN c THEN 'x'::text ELSE 'y'::char(1) END?
options:
  - text: character, because a CASE counts its ELSE as the first input and char and text convert both ways
    correct: true
  - text, because text is preferred
  - It depends on the value of c at run time
  - The CASE fails because the branches differ
explain: The type is settled before any row is read. A text branch chosen at run time is converted to char, and loses its trailing spaces when converted back.
```

```quiz
id: union-chain
question: SELECT NULL UNION SELECT NULL UNION SELECT 1 fails with UNION types text and integer cannot be matched. Why?
options:
  - text: UNIONs are resolved in pairs from the left, and the first pair has only unknowns, which become text
    correct: true
  - NULL cannot appear in a UNION
  - The integer is converted to text and fails
  - UNION needs the same number of NULLs in every branch
explain: Typing the first null, as NULL::integer, fixes the chain. A single NULL next to the 1 works, because the unknown is left out and the integer decides.
```

```mistakes
- **Typing a literal as text before storing it.** 'yes'::text no longer reaches a boolean column; leave it bare or cast it to the column's type.
- **Moving literals into a subquery or a VALUES list.** They come out as text; cast them where they are written.
- **Expecting varchar(n) to refuse every long value.** Excess characters that are all spaces are dropped without an error.
- **Mixing char and text in a UNION or a CASE.** The first input, or the ELSE, decides the type, and with it whether trailing spaces count.
- **Starting a chain of UNIONs with untyped nulls.** The first pair becomes text; give the first null a type.
- **Comparing quoted numbers with GREATEST.** GREATEST('10', '9') is 9; write the numbers bare.
- **Relying on a domain to survive a CASE.** One branch of another type and the result is the base type, unchecked.
```

## Practice

```task
id: store-into-a-column
title: Into a column
goal: |
  The button below empties the working folder and creates the table `shelf (d date, b boolean, w varchar(4), c char(6))`, dropping the old one if it is there.

  Write four files, as bare lines with no headers:

  - `stored.txt`: insert one row with the untyped literals `'2026-11-01'`, `'on'`, `'abcd   '` (four letters and three spaces) and `'xy'`, then write one line, pipe separated, `d`, `b`, the `length` of `w` and the `octet_length` of `c` from `shelf`.
  - `toolong.txt`: one line, the count of lines saying the value is too long for `character varying(4)`, from inserting `'abcd e'` into `w`.
  - `refused.txt`: one line, pipe separated, the count of lines saying the expression is of the wrong type, from inserting the integer `1` into `b`, and from `INSERT INTO shelf (d) SELECT x FROM (SELECT '2026-11-02' AS x) s`.
  - `fixed.txt`: one line, the `d` returned by the same subquery insert with the literal cast to `date` inside the subquery, using `RETURNING d`.
folder: /home/learner/lab/type-conversion/store-column
setup: |
  mkdir -p /home/learner/lab/type-conversion/store-column
  rm -f /home/learner/lab/type-conversion/store-column/*.txt
  psql -q -c "DROP TABLE IF EXISTS shelf" \
    -c "CREATE TABLE shelf (d date, b boolean, w varchar(4), c char(6))"
hints:
  - 'An untyped literal is read by the column type''s input function, so on is a boolean and the date needs no cast.'
  - 'The sizing function drops excess characters only when every one of them is a space.'
  - 'psql -q leaves out the INSERT 0 1 line, so psql -q -tAc "INSERT ... RETURNING d" prints only the date.'
checks:
  - name: Read by the input functions, sized by the column
    run: cd /home/learner/lab/type-conversion/store-column && test -s stored.txt && cat stored.txt
    expect: "2026-11-01|t|4|6"
  - name: A space and a letter are too long
    run: cd /home/learner/lab/type-conversion/store-column && test -s toolong.txt && cat toolong.txt
    expect: "1"
  - name: An explicit-only cast, and a literal turned text
    run: cd /home/learner/lab/type-conversion/store-column && test -s refused.txt && cat refused.txt
    expect: "1|1"
  - name: Cast where it is written
    run: cd /home/learner/lab/type-conversion/store-column && test -s fixed.txt && cat fixed.txt
    expect: "2026-11-02"
solution: |
  cd ~/lab/type-conversion/store-column
  psql -q -c "INSERT INTO shelf VALUES ('2026-11-01', 'on', 'abcd   ', 'xy')"
  psql -tAc "SELECT d, b, length(w), octet_length(c) FROM shelf" > stored.txt
  psql -c "INSERT INTO shelf (w) VALUES ('abcd e')" 2>&1 | grep -c 'value too long for type character varying(4)' > toolong.txt
  a=$(psql -c "INSERT INTO shelf (b) VALUES (1)" 2>&1 | grep -c 'but expression is of type')
  b=$(psql -c "INSERT INTO shelf (d) SELECT x FROM (SELECT '2026-11-02' AS x) s" 2>&1 | grep -c 'but expression is of type')
  echo "$a|$b" > refused.txt
  psql -q -tAc "INSERT INTO shelf (d) SELECT x FROM (SELECT '2026-11-02'::date AS x) s RETURNING d" > fixed.txt
  cat stored.txt toolong.txt refused.txt fixed.txt
```

```task
id: union-one-type
title: One type for a column
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `types.txt`: one line, pipe separated, the types of `ARRAY[1, 2.5]`, `GREATEST(1, 2.5::real)` and `COALESCE(NULL, 'x')`.
  - `order.txt`: one line, pipe separated, the types of `CASE WHEN true THEN 'a'::text ELSE 'b'::varchar END` and `CASE WHEN true THEN 'a'::varchar ELSE 'b'::text END`, then the number of rows of `SELECT 'ab'::char(3) UNION SELECT 'ab '::text` and of `SELECT 'ab '::text UNION SELECT 'ab'::char(3)`.
  - `greatest.txt`: one line, pipe separated, `GREATEST('10', '9')` and `GREATEST(10, '9')`.
  - `errors.txt`: one line, pipe separated, the count of lines saying the types cannot be matched, from `SELECT NULL UNION SELECT NULL UNION SELECT 1`, and the count of lines saying a type could not be converted, from `SELECT date '2026-10-25' UNION SELECT time '09:00'`.
folder: /home/learner/lab/type-conversion/union-type
setup: |
  mkdir -p /home/learner/lab/type-conversion/union-type
  rm -f /home/learner/lab/type-conversion/union-type/*.txt
hints:
  - 'A CASE counts its ELSE first, and text and varchar convert to each other both ways, so the first type stays unless it is text.'
  - 'Count the rows of a union with SELECT count(*) FROM (... UNION ...) u.'
  - 'cannot be matched is the category step; could not convert is the last step.'
checks:
  - name: Moved to the type the others reach
    run: cd /home/learner/lab/type-conversion/union-type && test -s types.txt && cat types.txt
    expect: "numeric[]|real|text"
  - name: The first type stays
    run: cd /home/learner/lab/type-conversion/union-type && test -s order.txt && cat order.txt
    expect: "character varying|text|1|2"
  - name: Text, then integers
    run: cd /home/learner/lab/type-conversion/union-type && test -s greatest.txt && cat greatest.txt
    expect: "9|10"
  - name: The two failures
    run: cd /home/learner/lab/type-conversion/union-type && test -s errors.txt && cat errors.txt
    expect: "1|1"
solution: |
  cd ~/lab/type-conversion/union-type
  psql -tAc "SELECT pg_typeof(ARRAY[1, 2.5]), pg_typeof(GREATEST(1, 2.5::real)), pg_typeof(COALESCE(NULL, 'x'))" > types.txt
  a=$(psql -tAc "SELECT pg_typeof(CASE WHEN true THEN 'a'::text ELSE 'b'::varchar END), pg_typeof(CASE WHEN true THEN 'a'::varchar ELSE 'b'::text END)")
  b=$(psql -tAc "SELECT count(*) FROM (SELECT 'ab'::char(3) UNION SELECT 'ab '::text) u")
  c=$(psql -tAc "SELECT count(*) FROM (SELECT 'ab '::text UNION SELECT 'ab'::char(3)) u")
  echo "$a|$b|$c" > order.txt
  psql -tAc "SELECT GREATEST('10', '9'), GREATEST(10, '9')" > greatest.txt
  d=$(psql -c "SELECT NULL UNION SELECT NULL UNION SELECT 1" 2>&1 | grep -c 'cannot be matched')
  e=$(psql -c "SELECT date '2026-10-25' UNION SELECT time '09:00'" 2>&1 | grep -c 'could not convert')
  echo "$d|$e" > errors.txt
  cat types.txt order.txt greatest.txt errors.txt
```

```task
id: union-literals-and-domains
title: Literals with nothing to go by
goal: |
  The button below empties the working folder, drops the table `dates` and the domain `caps` if they are there, and creates them again: `dates (d date)`, and `caps` as `text` with the check `VALUE = upper(VALUE)`.

  Write four files, as bare lines with no headers:

  - `fallback.txt`: one line, pipe separated, the types of `x` in `SELECT x FROM (SELECT 'abc' AS x) s` and of `v` in `SELECT v FROM (VALUES ('a'), ('b')) AS t (v)`.
  - `values.txt`: one line, pipe separated, the number of rows inserted by `INSERT INTO dates (d) VALUES ('2026-11-01'), ('2026-11-02')`, the count of lines saying the expression is of type text, from `INSERT INTO dates (d) SELECT v FROM (VALUES ('2026-11-03'), ('2026-11-04')) AS t (v)`, and the number of rows inserted by the same statement with only the first literal cast to `date`.
  - `domain.txt`: one line, pipe separated, the types of `CASE WHEN true THEN 'A'::caps ELSE 'B'::caps END` and `CASE WHEN true THEN 'A'::caps ELSE 'B' END`, and the value of `CASE WHEN false THEN 'A'::caps ELSE 'b' END`.
  - `nested.txt`: one line, pipe separated, the type of the column and the number of rows of `SELECT NULL::integer AS x UNION SELECT NULL UNION SELECT 1`.
folder: /home/learner/lab/type-conversion/union-literals
setup: |
  mkdir -p /home/learner/lab/type-conversion/union-literals
  rm -f /home/learner/lab/type-conversion/union-literals/*.txt
  psql -q -c "DROP TABLE IF EXISTS dates" -c "DROP DOMAIN IF EXISTS caps CASCADE" \
    -c "CREATE TABLE dates (d date)" \
    -c "CREATE DOMAIN caps AS text CHECK (VALUE = upper(VALUE))"
hints:
  - 'Count what an INSERT stored with WITH i AS (INSERT ... RETURNING 1) SELECT count(*) FROM i.'
  - 'A VALUES list outside an INSERT is typed like a UNION: one typed literal is enough for the whole column.'
  - 'Only a CASE whose branches are all of the domain keeps the domain; otherwise the base type is used.'
checks:
  - name: Nothing to go by, so text
    run: cd /home/learner/lab/type-conversion/union-literals && test -s fallback.txt && cat fallback.txt
    expect: "text|text"
  - name: The INSERT's own list, and one that is not
    run: cd /home/learner/lab/type-conversion/union-literals && test -s values.txt && cat values.txt
    expect: "2|1|2"
  - name: The domain survives only among its own
    run: cd /home/learner/lab/type-conversion/union-literals && test -s domain.txt && cat domain.txt
    expect: "caps|text|b"
  - name: A typed first null
    run: cd /home/learner/lab/type-conversion/union-literals && test -s nested.txt && cat nested.txt
    expect: "integer|2"
solution: |
  cd ~/lab/type-conversion/union-literals
  psql -tAc "SELECT (SELECT pg_typeof(x) FROM (SELECT 'abc' AS x) s), (SELECT pg_typeof(v) FROM (VALUES ('a'), ('b')) AS t (v) LIMIT 1)" > fallback.txt
  a=$(psql -tAc "WITH i AS (INSERT INTO dates (d) VALUES ('2026-11-01'), ('2026-11-02') RETURNING 1) SELECT count(*) FROM i")
  b=$(psql -c "INSERT INTO dates (d) SELECT v FROM (VALUES ('2026-11-03'), ('2026-11-04')) AS t (v)" 2>&1 | grep -c 'expression is of type text')
  c=$(psql -tAc "WITH i AS (INSERT INTO dates (d) SELECT v FROM (VALUES ('2026-11-03'::date), ('2026-11-04')) AS t (v) RETURNING 1) SELECT count(*) FROM i")
  echo "$a|$b|$c" > values.txt
  psql -tAc "SELECT pg_typeof(CASE WHEN true THEN 'A'::caps ELSE 'B'::caps END), pg_typeof(CASE WHEN true THEN 'A'::caps ELSE 'B' END), CASE WHEN false THEN 'A'::caps ELSE 'b' END" > domain.txt
  psql -tAc "SELECT pg_typeof(x), count(*) FROM (SELECT NULL::integer AS x UNION SELECT NULL UNION SELECT 1) u GROUP BY 1" > nested.txt
  cat fallback.txt values.txt domain.txt nested.txt
```
