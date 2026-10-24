---
id: row-and-array-constructors
title: Row and array constructors
summary: "Two kinds of value that hold other values: an array, written with ARRAY or as a literal, subscripted from one and silently null past its end; and a row, written with ROW or as a bare list in parentheses, compared field by field, unpacked into columns, and used to compare several columns at once."
minutes: 35
objectives:
  - Build an array with a constructor and with a literal, and give an empty one a type
  - Subscript and slice an array, and say what happens past its end
  - Turn an array into rows and rows into an array
  - Build a row, compare two whole rows, and predict what a null in one does
  - Filter on several columns at once with a row comparison
  - Unpack a row into columns, including a whole table row
sources:
  - title: "PostgreSQL row and array constructors"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SQL-SYNTAX-ROW-CONSTRUCTORS
  - title: "PostgreSQL arrays"
    url: https://www.postgresql.org/docs/18/arrays.html
  - title: "PostgreSQL row-wise comparison"
    url: https://www.postgresql.org/docs/18/functions-comparisons.html#ROW-WISE-COMPARISON
  - title: "SQLite JSON functions"
    url: https://sqlite.org/json1.html
resources:
  - title: "PostgreSQL array functions and operators"
    url: https://www.postgresql.org/docs/18/functions-array.html
    kind: reference
    note: "Containment, overlap, concatenation, position and the aggregate forms, in one table. The operators are worth reading once so that you know what not to write a loop for."
  - title: "PostgreSQL composite types"
    url: https://www.postgresql.org/docs/18/rowtypes.html
    kind: reference
    note: "What a row value is when it has a named type, including the parenthesis rules for field selection that this lesson only touches."
  - title: "MySQL JSON functions"
    url: https://dev.mysql.com/doc/refman/8.4/en/json-functions.html
    kind: reference
    note: "MySQL's answer to not having arrays. Useful for comparison, and for the migration lesson later in the course."
---

## A table with an array in it

Both halves of this lesson need rows, and one of the columns is an array:

```console runnable
$ psql -c "CREATE TABLE stops (id int PRIMARY KEY, label text NOT NULL, tags text[], n int)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO stops VALUES (1, 'north', ARRAY['bus', 'tram'], 4), (2, 'south', ARRAY['bus'], 9), (3, 'east', '{}', NULL), (4, 'west', NULL, 16)"
INSERT 0 4
```

`text[]` is a column holding an array of text. Row 3's array is empty and row 4's is null, and those are two different things, which the lesson comes back to.

## An array, two ways to write one

The constructor takes a list of expressions in brackets. The literal is a string in braces, cast to an array type. They produce the same value:

```console runnable
$ psql -c "SELECT ARRAY[1, 2, 3] AS ctor, '{1,2,3}'::int[] AS literal, ARRAY[1,2,3] = '{1,2,3}'::int[] AS same"
  ctor   | literal | same 
---------+---------+------
 {1,2,3} | {1,2,3} | t
(1 row)
```

The constructor is the one to write by hand, because its elements are expressions and can be columns or function calls. The literal form is what the server **prints**, and what a driver sends when it passes an array as one parameter.

The element type is worked out from the elements:

```console runnable
$ psql -c "SELECT pg_typeof(ARRAY[1, 2]) AS a, pg_typeof(ARRAY['a', 'b']) AS b, ARRAY[]::int[] AS empty, cardinality(ARRAY[]::int[]) AS card"
     a     |   b    | empty | card 
-----------+--------+-------+------
 integer[] | text[] | {}    |    0
(1 row)
```

Which is why an empty one has to be told what it is. There are no elements to deduce from:

```console runnable
$ psql -c 'SELECT ARRAY[]'
ERROR:  cannot determine type of empty array
LINE 1: SELECT ARRAY[]
               ^
HINT:  Explicitly cast to the desired type, for example ARRAY[]::integer[].
```

## Subscripts, slices, and the element that is not there

Array subscripts in SQL start at **one**, not zero. And an element past the end is not an error, which is the most important sentence in this lesson:

```console runnable
$ psql -c "SELECT (ARRAY[10, 20, 30])[1] AS first, (ARRAY[10, 20, 30])[3] AS third, (ARRAY[10, 20, 30])[4] IS NULL AS past_the_end, (ARRAY[10, 20, 30])[0] IS NULL AS before_the_start"
 first | third | past_the_end | before_the_start 
-------+-------+--------------+------------------
    10 |    30 | t            | t
(1 row)
```

Both ends out of range gave null rather than raising anything. A program that reads `tags[3]` when there are two tags gets a null and carries on, which is convenient until the null arrives somewhere that cannot tell it apart from a missing value.

A slice takes a range and gives back an array, and there are two different functions for how big an array is:

```console runnable
$ psql -c "SELECT (ARRAY[10, 20, 30, 40])[2:3] AS slice, array_length(ARRAY[10, 20, 30], 1) AS len, cardinality(ARRAY[[1, 2], [3, 4]]) AS card2"
  slice  | len | card2 
---------+-----+-------
 {20,30} |   3 |     4
(1 row)
```

`array_length(a, 1)` is the length along the first dimension; `cardinality` is the total number of elements however many dimensions there are, which is why a two by two array answers 4.

Arrays can have more than one dimension, and PostgreSQL insists they be rectangular:

```console runnable
$ psql -c 'SELECT ARRAY[[1, 2], [3, 4]] AS two_d, array_dims(ARRAY[[1, 2], [3, 4]]) AS dims'
     two_d     |    dims    
---------------+------------
 {{1,2},{3,4}} | [1:2][1:2]
(1 row)
```

```console runnable
$ psql -c 'SELECT ARRAY[[1, 2], [3]]'
ERROR:  multidimensional arrays must have array expressions with matching dimensions
```

A two-dimensional array is one value with a shape, not an array of arrays, so there is no such thing as a ragged one. If the rows have different lengths, what you want is a table.

## Arrays and rows are convertible

`unnest` turns an array into a set of rows, which is how an array stops being an opaque value and becomes something to join or aggregate. `WITH ORDINALITY` adds the position, since rows have no order of their own:

```console runnable
$ psql -c "SELECT * FROM unnest(ARRAY['a', 'b', 'c']) WITH ORDINALITY AS u(tag, pos)"
 tag | pos 
-----+-----
 a   |   1
 b   |   2
 c   |   3
(3 rows)
```

`array_agg` goes the other way, and takes the `ORDER BY` inside the call that the last lesson met:

```console runnable
$ psql -c 'SELECT array_agg(label ORDER BY id) AS labels FROM stops'
         labels          
-------------------------
 {north,south,east,west}
(1 row)
```

With an array column, the operators are usually better than unnesting. `cardinality` counts, `@>` asks whether the left contains the right:

```console runnable
$ psql -c "SELECT id, tags, cardinality(tags) AS n_tags, tags @> ARRAY['bus'] AS has_bus FROM stops ORDER BY id"
 id |    tags    | n_tags | has_bus 
----+------------+--------+---------
  1 | {bus,tram} |      2 | t
  2 | {bus}      |      1 | t
  3 | {}         |      0 | f
  4 |            |        | 
(4 rows)
```

Row 3 and row 4 are the point of that output. An **empty** array has a cardinality of 0 and contains nothing; a **null** array has no cardinality, and asking whether it contains something answers null rather than false. Any filter on `has_bus` will exclude row 4 for the reason that nulls are not true, and `WHERE NOT has_bus` will exclude it as well.

An array is also what the right-hand side of `ANY` and `ALL` wants:

```console runnable
$ psql -c "SELECT 9 = ANY (ARRAY[4, 9, 16]) AS any_, 9 > ALL (ARRAY[1, 2]) AS all_, 'bus' = ANY (ARRAY['bus', 'tram']) AS text_any"
 any_ | all_ | text_any 
------+------+----------
 t    | t    | t
(1 row)
```

That is the form to reach for when a query takes a list from an application, because the whole list goes in as one parameter and the SQL text never changes shape.

## A row constructor

A row is a value with several fields. `ROW(...)` builds one, and a bare parenthesised list of two or more expressions means the same thing:

```console runnable
$ psql -c "SELECT ROW(1, 'north') AS r, pg_typeof(ROW(1, 'north')) AS t"
     r     |   t    
-----------+--------
 (1,north) | record
(1 row)
```

Its type is `record`, an anonymous row type: the fields have types but the row itself has no name, so there is nothing to declare. Printed, it is a parenthesised list, and fields that need quoting get quoted.

## Comparing whole rows

Two rows of the same shape can be compared, and the comparison is field by field, left to right, like the words in a dictionary:

```console runnable
$ psql -c "SELECT ROW(1, 2) < ROW(1, 3) AS lt, ROW(1, 2) = ROW(1, 2) AS eq, (1, 2) < (1, 3) AS short_form"
 lt | eq | short_form 
----+----+------------
 t  | t  | t
(1 row)
```

Nulls make this subtle, and all four of these results are worth reading twice:

```console runnable
$ psql -c 'SELECT ROW(1, NULL) = ROW(1, NULL) AS eq, ROW(1, NULL) IS NULL AS is_null, ROW(NULL, NULL) IS NULL AS all_null, ROW(1, NULL) IS DISTINCT FROM ROW(1, NULL) AS distinct_'
 eq | is_null | all_null | distinct_ 
----+---------+----------+-----------
    | f       | t        | f
(1 row)
```

- `=` between two identical rows containing a null is **null**, not true, because the field comparison is null and that is enough to make the whole thing unknown.
- `IS NULL` on a row is true only when **every** field is null, which is why the first is false and the second true. A row with one null in it is not a null row.
- `IS DISTINCT FROM` treats two nulls as the same, so it answers false: these rows are not distinct.

The practical payoff is filtering on several columns at once, which reads far better than a chain of `AND`s and is the natural way to express a composite key:

```console runnable
$ psql -c "SELECT id FROM stops WHERE (id, label) = (2, 'south')"
 id 
----
  2
(1 row)
```

```console runnable
$ psql -c "SELECT id FROM stops WHERE (id, label) IN ((1, 'north'), (4, 'west')) ORDER BY id"
 id 
----
  1
  4
(2 rows)
```

## Unpacking a row

A row with a **named** type is a composite type, and then its fields have names to select by. The parentheses around the value are required, because without them the parser reads `x.id` as a column of a table called `x`:

```console runnable
$ psql -c 'CREATE TYPE stop_key AS (id int, label text)'
CREATE TYPE
```

```console runnable
$ psql -c "SELECT (ROW(1, 'north')::stop_key).id AS id, (ROW(1, 'north')::stop_key).label AS label"
 id | label 
----+-------
  1 | north
(1 row)
```

A star unpacks every field at once, which is how one row value becomes several columns:

```console runnable
$ psql -c "SELECT (r).* FROM (SELECT ROW(2, 'south')::stop_key AS r) AS s"
 id | label 
----+-------
  2 | south
(1 row)
```

Every table has a composite type of its own name, so a table's name used as an expression is the whole row as one value:

```console runnable
$ psql -c 'SELECT stops FROM stops WHERE id = 1'
          stops           
--------------------------
 (1,north,"{bus,tram}",4)
(1 row)
```

```console runnable
$ psql -c 'SELECT (stops).label, (stops).n FROM stops WHERE id = 1'
 label | n 
-------+---
 north | 4
(1 row)
```

That is more than a curiosity. It is how a trigger refers to a whole row, how `to_jsonb(t)` turns a row into a document, and why `SELECT t FROM t` is sometimes exactly what you want to pass to a function.

One more place rows appear is `VALUES`, which is a list of row constructors and a statement in its own right, not a part of `INSERT`:

```console runnable
$ psql -c "SELECT * FROM (VALUES (1, 'a'), (2, 'b')) AS t(id, label)"
 id | label 
----+-------
  1 | a
  2 | b
(2 rows)
```

## The other two shells

Arrays are the biggest hole in the other two engines: neither has them. SQLite reads the word as a column name, MySQL as a syntax error:

```console runnable
$ sqlite3 ":memory:" "SELECT ARRAY[1, 2]"
Error: in prepare, no such column: ARRAY
  SELECT ARRAY[1, 2]
         ^--- error here
```

```console runnable
$ mysql learner -N -B -e "SELECT ARRAY[1, 2]"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '[1, 2]' at line 1
```

What both have instead is JSON, with arrays inside it, subscripted from **zero** through a path expression:

```console runnable
$ sqlite3 ":memory:" "SELECT json_array(1, 2), json_extract(json_array(10, 20), '\$[0]')"
[1,2]|10
```

```console runnable
$ mysql learner -N -B -e "SELECT JSON_ARRAY(1, 2), JSON_EXTRACT(JSON_ARRAY(10, 20), '\$[0]')"
[1, 2]	10
```

The dollar sign in those paths is the root of the document, and the backslash in front of it is the shell's, keeping zsh from reading it as a variable. PostgreSQL has the same JSON machinery, which the module on [[json-and-documents]] covers; the difference is that it has real arrays as well, with their own types, operators and indexes.

Row comparison, on the other hand, is portable. Both engines compare the short form field by field, exactly as PostgreSQL does:

```console runnable
$ sqlite3 ":memory:" "SELECT (1, 2) < (1, 3)"
1
```

```console runnable
$ mysql learner -N -B -e "SELECT (1, 2) < (1, 3)"
1
```

```quiz
id: rows-subscript-out-of-range
question: A column `tags text[]` holds two tags for a row. What does `tags[3]` return for that row?
options:
  - text: Null, with no error
    correct: true
    why: A subscript outside an array's bounds produces a null, so the query succeeds and the value looks like a missing field.
  - text: An error about the subscript being out of range
    why: Several languages do that; SQL does not.
  - text: An empty string
    why: Nothing is coerced; the result is a null of the element type.
  - text: The last element, as a negative index would give
    why: There are no negative-index semantics here, and `tags[0]` is null too.
explain: Out-of-range subscripts being null, and arrays starting at one, are the two array facts worth memorising. Together they turn an off-by-one into a quiet null rather than a loud failure.
```

```quiz
id: rows-null-array-vs-empty
question: Rows 3 and 4 have an empty array and a null array. Which pair of answers does `cardinality(tags)` give?
options:
  - text: 0 for the empty one and null for the null one
    correct: true
    why: An empty array is a value with no elements; a null array is no array at all, and every function of it is null.
  - text: 0 for both
    why: That would make a missing array indistinguishable from an array of nothing.
  - text: Null for both
    why: The empty array is not null; it has a cardinality, and it is zero.
  - text: An error for the null one
    why: Functions of null return null rather than failing.
explain: The distinction matters as soon as you filter. `WHERE tags @> ARRAY['bus']` and `WHERE NOT (tags @> ARRAY['bus'])` both exclude the null row, because neither condition is true for it.
```

```quiz
id: rows-equality-with-null
question: "`ROW(1, NULL) = ROW(1, NULL)` returns null. Which comparison of the same two rows returns false?"
options:
  - text: "`IS DISTINCT FROM`, which treats two nulls as the same and so says they are not distinct"
    correct: true
    why: It is the null-safe comparison, and it never returns null.
  - text: "`IS NULL`, which is true when any field is null"
    why: It is true only when every field is null, so for these rows it is false, but it is not a comparison of the two rows.
  - text: "`<>`, which is the negation of `=`"
    why: The negation of null is null.
  - text: "`=` with the rows written in the other order"
    why: Equality is symmetric here; the result is still null.
explain: Any expression built on `=` inherits the null. When a comparison must give a plain yes or no, `IS DISTINCT FROM` is the operator that does.
```

```mistakes
- **Subscripting from zero.** `tags[0]` is always null, and it is the first thing to check when an array lookup returns nothing.
- **Treating an empty array and a null array as the same.** `'{}'` has a length; `NULL` does not. A column that means "no tags" should be `NOT NULL DEFAULT '{}'`, and then half of this problem disappears.
- **Writing `ARRAY[]` without a cast.** There is nothing to deduce a type from, and the error says so. `ARRAY[]::text[]` is the fix.
- **Expecting `ROW(a, b) = ROW(a, b)` to be true when a field may be null.** It is null, and a `WHERE` built on it returns no rows. Use `IS DISTINCT FROM` or compare the fields that cannot be null.
- **Building an array per row and unnesting it to filter.** The array operators, `@>`, `&&` and `= ANY`, say it directly and can use an index; unnesting cannot.
```

## Practice

```task
id: array-tags-and-nulls
title: Four arrays, one of them missing
goal: |
  The button below creates the `stops` table from this lesson in your `learner` database, with four rows whose `tags` are two tags, one tag, an empty array and a null, and empties the working folder.

  Answer four questions, writing bare values with no headers:

  - `third.txt`: whether the third tag of the row labelled `north` is null, as `t` or `f`.
  - `counts.txt`: the id and the cardinality of `tags` for every row, as `id|n`, one per line, in id order. One of those lines will have nothing after the pipe, and that is correct.
  - `bus.txt`: the ids of the rows whose `tags` contain `bus`, one per line, in id order.
  - `slice.txt`: the first two tags of the `north` row, as the array literal the server prints.
folder: /home/learner/lab/sql-syntax/arrays
setup: |
  @include shared/stops-table.sh
hints:
  - 'Subscripts start at one, and a subscript past the end is null rather than an error.'
  - 'Containment is `@>`, and its right-hand side is an array, not a value.'
  - 'A slice is written with a colon between two subscripts, and gives back an array.'
checks:
  - name: The third tag of a row with two tags is null
    run: cd /home/learner/lab/sql-syntax/arrays && test -s third.txt && test "$(cat third.txt)" = "$(psql -tAc "SELECT tags[3] IS NULL FROM stops WHERE label = 'north'")" && cat third.txt
    expect: "t"
  - name: The cardinalities are the ones the table holds, null included
    run: cd /home/learner/lab/sql-syntax/arrays && test -s counts.txt && test "$(cat counts.txt)" = "$(psql -tAc 'SELECT id, cardinality(tags) FROM stops ORDER BY id')" && cat counts.txt
    expect: |
      1|2
      2|1
      3|0
      4|
  - name: Only the two rows that really contain bus are listed
    run: cd /home/learner/lab/sql-syntax/arrays && test -s bus.txt && test "$(cat bus.txt)" = "$(psql -tAc "SELECT id FROM stops WHERE tags @> ARRAY['bus'] ORDER BY id")" && cat bus.txt
    expect: |
      1
      2
  - name: The slice is an array, printed as one
    run: cd /home/learner/lab/sql-syntax/arrays && test -s slice.txt && test "$(cat slice.txt)" = "$(psql -tAc "SELECT tags[1:2] FROM stops WHERE label = 'north'")" && cat slice.txt
    expect: "{bus,tram}"
solution: |
  cd ~/lab/sql-syntax/arrays
  psql -tAc "SELECT tags[3] IS NULL FROM stops WHERE label = 'north'" > third.txt
  psql -tAc 'SELECT id, cardinality(tags) FROM stops ORDER BY id' > counts.txt
  psql -tAc "SELECT id FROM stops WHERE tags @> ARRAY['bus'] ORDER BY id" > bus.txt
  psql -tAc "SELECT tags[1:2] FROM stops WHERE label = 'north'" > slice.txt
  cat third.txt counts.txt bus.txt slice.txt
```

```task
id: row-comparison-and-nulls
title: Comparing rows, and what a null does to it
goal: |
  The button below creates the same `stops` table and empties a second folder.

  Answer two questions, writing bare values with no headers:

  - `found.txt`: the id of the row whose id and label together are 2 and `south`, found with a single row comparison rather than two conditions joined by `AND`.
  - `nulls.txt`: one line of four values separated by pipes, in this order: whether `ROW(1, NULL)` equals `ROW(1, NULL)`; whether `ROW(1, NULL)` is null; whether `ROW(NULL, NULL)` is null; and whether `ROW(1, NULL)` is distinct from `ROW(1, NULL)`. The first of the four prints as nothing at all, which is the answer.
folder: /home/learner/lab/sql-syntax/rows
setup: |
  @include shared/stops-rows.sh
hints:
  - 'A parenthesised list of two columns can be compared with a parenthesised list of two values.'
  - 'Four expressions in one select list give one line of four values with `-tA`.'
  - 'Three of the four answers are t or f; the fourth is neither, and that is the lesson.'
checks:
  - name: The row was found by comparing a pair with a pair
    run: cd /home/learner/lab/sql-syntax/rows && test -s found.txt && test "$(cat found.txt)" = "$(psql -tAc "SELECT id FROM stops WHERE (id, label) = (2, 'south')")" && cat found.txt
    expect: "2"
  - name: The four null answers are the ones the server gives
    run: cd /home/learner/lab/sql-syntax/rows && test -s nulls.txt && test "$(cat nulls.txt)" = "$(psql -tAc 'SELECT ROW(1, NULL) = ROW(1, NULL), ROW(1, NULL) IS NULL, ROW(NULL, NULL) IS NULL, ROW(1, NULL) IS DISTINCT FROM ROW(1, NULL)')" && cat nulls.txt
    expect: "|f|t|f"
solution: |
  cd ~/lab/sql-syntax/rows
  psql -tAc "SELECT id FROM stops WHERE (id, label) = (2, 'south')" > found.txt
  psql -tAc 'SELECT ROW(1, NULL) = ROW(1, NULL), ROW(1, NULL) IS NULL, ROW(NULL, NULL) IS NULL, ROW(1, NULL) IS DISTINCT FROM ROW(1, NULL)' > nulls.txt
  cat found.txt nulls.txt
```

```task
id: row-unpack-and-aggregate
title: A row with a name, and a column made of rows
goal: |
  The button below creates the `stops` table again and empties a third folder.

  Create a composite type called `stop_key` with two fields, `id` integer and `label` text. Then answer three questions, writing bare values with no headers:

  - `unpacked.txt`: the row `(3, 'east')`, built as a `stop_key` and unpacked into two columns, as `id|label`.
  - `whole.txt`: the whole row of the `stops` table whose id is 1, as one value, printed the way the server prints a row.
  - `labels.txt`: every label in the table gathered into one array, in id order, printed as an array literal.
folder: /home/learner/lab/sql-syntax/composite
setup: |
  @include shared/stops-composite.sh
hints:
  - '`CREATE TYPE name AS (field type, ...)` makes a composite type; it is not a table and holds no rows.'
  - 'A row value needs parentheses around it before a field or a star can be selected from it.'
  - 'A table name used where a value is expected is the whole row.'
checks:
  - name: The type exists, with the two fields in order
    run: psql -tAc "SELECT attname, format_type(atttypid, atttypmod) FROM pg_attribute WHERE attrelid = 'stop_key'::regclass AND attnum > 0 ORDER BY attnum"
    expect: |
      id|integer
      label|text
  - name: The unpacked row is two columns, not one value
    run: cd /home/learner/lab/sql-syntax/composite && test -s unpacked.txt && test "$(cat unpacked.txt)" = "$(psql -tAc "SELECT (ROW(3, 'east')::stop_key).id, (ROW(3, 'east')::stop_key).label")" && cat unpacked.txt
    expect: "3|east"
  - name: The whole row is the one the table holds now
    run: cd /home/learner/lab/sql-syntax/composite && test -s whole.txt && test "$(cat whole.txt)" = "$(psql -tAc 'SELECT stops FROM stops WHERE id = 1')" && cat whole.txt
    expect: '(1,north,"{bus,tram}",4)'
  - name: The labels are one array, in id order
    run: cd /home/learner/lab/sql-syntax/composite && test -s labels.txt && test "$(cat labels.txt)" = "$(psql -tAc 'SELECT array_agg(label ORDER BY id) FROM stops')" && cat labels.txt
    expect: "{north,south,east,west}"
solution: |
  cd ~/lab/sql-syntax/composite
  psql -c 'CREATE TYPE stop_key AS (id int, label text)'
  psql -tAc "SELECT (ROW(3, 'east')::stop_key).id, (ROW(3, 'east')::stop_key).label" > unpacked.txt
  psql -tAc 'SELECT stops FROM stops WHERE id = 1' > whole.txt
  psql -tAc 'SELECT array_agg(label ORDER BY id) FROM stops' > labels.txt
  cat unpacked.txt whole.txt labels.txt
```
