---
id: set-returning-functions
title: "Set-returning functions"
summary: "The set-returning functions of chapter 9.25: generate_series over integers, numerics and timestamps and the empty result a step in the wrong direction gives, unnest and generate_subscripts, the FROM clause where such a call belongs and the WHERE clause and aggregate argument where it is refused, the lock-step evaluation two of them get in a select list against the cross product the same two get in a FROM clause, ROWS FROM and WITH ORDINALITY, the LATERAL that is implicit for a function call and the LEFT JOIN LATERAL that keeps a row whose array was empty, and a function returning TABLE against one returning SETOF record."
minutes: 25
objectives:
  - Generate rows with generate_series over integers, numerics and timestamps
  - Say what a step in the wrong direction gives, and what a step of zero gives
  - Turn an array into rows with unnest, and get its real subscripts with generate_subscripts
  - Name the places a set-returning function may appear and the two where it is refused
  - Predict the row count of two set-returning functions in a select list against the same two in a FROM clause
  - Line two of them up with ROWS FROM, and number the rows with WITH ORDINALITY
  - Use LATERAL so a function call can see a column of the table beside it
  - Keep a row whose array was empty with LEFT JOIN LATERAL … ON TRUE
  - Say why a function returning SETOF record needs a column definition list
sources:
  - title: "PostgreSQL set returning functions"
    url: https://www.postgresql.org/docs/18/functions-srf.html
  - title: "PostgreSQL table expressions: function calls and LATERAL"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html
resources:
  - title: "SQLite recursive common table expressions"
    url: https://www.sqlite.org/lang_with.html
    kind: reference
    note: "How an engine with no generate_series produces a series of integers."
  - title: "MySQL JSON_TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/json-table-functions.html
    kind: reference
    note: "Turning a JSON array into rows, which is MySQL's nearest thing to unnest."
---

Most functions take values and return one value. A set-returning function takes values and returns *rows* — it behaves like a table, and so it belongs where tables go, which makes it a near relative of the joins in [[joins]] rather than of the scalar functions beside it. The chapter lists only a handful, but the rules about where they may appear and what happens when two of them meet are among the least obvious in SQL, and they changed in PostgreSQL 10, so half the advice you will find online is about the old behaviour.

## generate_series

```console runnable
$ psql -c "select * from generate_series(1,5) as g"
 g
---
 1
 2
 3
 4
 5
(5 rows)
```

Both ends are included. A third argument is the step, and a negative one counts down:

```console runnable
$ psql -tAc "select (select string_agg(g::text,',') from generate_series(1,10,3) g), (select string_agg(g::text,',') from generate_series(5,1,-2) g), (select count(*) from generate_series(5,1) g)"
1,4,7,10|5,3,1|0
```

The third column is the trap: `generate_series(5,1)` with the default step of 1 produces **no rows** rather than an error. A report whose bounds arrived the wrong way round comes back empty and looks like a data problem.

There is a `numeric` form, and the step's scale carries into the output:

```console runnable
$ psql -tAc "select string_agg(g::text,',') from generate_series(0::numeric, 1::numeric, 0.25) g"
0,0.25,0.50,0.75,1.00
```

The timestamp forms were the subject of the date and time lesson; the whole family, with the two array functions, is:

```console runnable
$ psql -tAc "select distinct proname from pg_proc where proretset and proname in ('string_to_table','regexp_split_to_table','regexp_matches','json_array_elements','jsonb_each','unnest','generate_series','generate_subscripts') order by proname"
generate_series
generate_subscripts
json_array_elements
jsonb_each
regexp_matches
regexp_split_to_table
string_to_table
unnest
```

`proretset` is the catalogue's flag for "this one returns a set", and it is how you find out whether something you have been handed is one.

Two text ones are worth knowing here because they save a round trip through an array:

```console runnable
$ psql -tAc "select (select string_agg(x,'-') from string_to_table('a,b,c', ',') as x), (select string_agg(x,'-') from regexp_split_to_table('a1b22c', '[0-9]+') as x)"
a-b-c|a-b-c
```

And `regexp_matches` returns a set only with the `g` flag, which catches people out — without it the call returns at most one row:

```console runnable
$ psql -tAc "select (select count(*) from regexp_matches('a1b22c', '[0-9]+', 'g')), (select count(*) from regexp_matches('a1b22c', '[0-9]+'))"
2|1
```

## Where one may appear

The `FROM` clause is the natural place. A set-returning function there is a table, and gets an alias like one. It may also appear in the select list, which is a PostgreSQL extension and the source of most of the surprises below. It may **not** appear in `WHERE`:

```console runnable
$ psql -tAc "select count(*) from generate_series(1,3) g where generate_series(1,2) = 1"
ERROR:  set-returning functions are not allowed in WHERE
LINE 1: select count(*) from generate_series(1,3) g where generate_s...
                                                          ^
```

nor as the argument of an aggregate:

```console runnable
$ psql -tAc "select sum(generate_series(1,3))"
ERROR:  aggregate function calls cannot contain set-returning function calls
LINE 1: select sum(generate_series(1,3))
                   ^
HINT:  You might be able to move the set-returning function into a LATERAL FROM item.
```

The hint is the right advice for both: put the call in the `FROM` clause, give it a name, and refer to that name.

## Two of them in a select list

This is the behaviour that changed in PostgreSQL 10, and it is worth seeing the two side by side. In the select list, several set-returning functions run in **lock step** — row 1 of each together, row 2 of each together — and the shorter ones are padded with nulls:

```console runnable
$ psql -c "select unnest(array[1,2,3]) as a, unnest(array['x','y']) as b"
 a | b
---+---
 1 | x
 2 | y
 3 |
(3 rows)
```

Three rows, not six. Put the same two in the `FROM` clause and you get what a `FROM` clause always gives — a cross product:

```console runnable
$ psql -c "select a, b from unnest(array[1,2,3]) as a, unnest(array['x','y']) as b order by a, b"
 a | b
---+---
 1 | x
 1 | y
 2 | x
 2 | y
 3 | x
 3 | y
(6 rows)
```

```console runnable
$ psql -tAc "select (select count(*) from (select unnest(array[1,2,3]) as a, unnest(array['x','y']) as b) s) as select_list, (select count(*) from unnest(array[1,2,3]) as a, unnest(array['x','y']) as b) as from_clause"
3|6
```

Before PostgreSQL 10 the select-list form produced rows up to the least common multiple of the lengths — six here, and for arrays of 2 and 3 elements that is six rows of repeated values that nobody ever wanted. The lock-step rule replaced it. Code written against the old behaviour gives different answers now, silently, which is a good reason to prefer the `FROM` clause where the semantics have never changed.

When a set-returning function sits beside ordinary columns in the select list, the ordinary columns are repeated for each row it produces:

```console runnable
$ psql -c "select n, unnest(array['a','b']) as letter from generate_series(1,2) n"
 n | letter
---+--------
 1 | a
 1 | b
 2 | a
 2 | b
(4 rows)
```

## ROWS FROM

If you want the lock-step pairing in the `FROM` clause — where it can have an alias and be joined to — `ROWS FROM` is the spelling:

```console runnable
$ psql -c "select * from rows from (generate_series(1,3), unnest(array['x','y'])) as t(a, b)"
 a | b
---+---
 1 | x
 2 | y
 3 |
(3 rows)
```

And `WITH ORDINALITY` numbers the rows, which is how you keep an order that the function produced but SQL does not otherwise promise to preserve:

```console runnable
$ psql -c "select * from rows from (unnest(array['a','b']), generate_series(10,11)) with ordinality as t(letter, n, ord)"
 letter | n  | ord
--------+----+-----
 a      | 10 |   1
 b      | 11 |   2
(2 rows)
```

The ordinality column comes last and is named in the alias after the function's own columns.

## LATERAL

A function in the `FROM` clause cannot normally see the other tables there — a `FROM` list is evaluated as a product, with no left-to-right dependency. `LATERAL` lifts that, and for a plain function call it is implicit, so both of these work and mean the same thing:

```console runnable
$ psql -c "create table baskets (id int, items text[]); insert into baskets values (1, array['apple','pear']), (2, array['fig']); select b.id, i.item from baskets b, lateral unnest(b.items) as i(item) order by b.id, i.item"
CREATE TABLE
INSERT 0 2
 id | item
----+-------
  1 | apple
  1 | pear
  2 | fig
(3 rows)
```

```console runnable
$ psql -c "select b.id, i.item from baskets b, unnest(b.items) as i(item) order by b.id, i.item"
 id | item
----+-------
  1 | apple
  1 | pear
  2 | fig
(3 rows)
```

Writing `LATERAL` anyway is good manners: it tells the reader that the right-hand side depends on the left, and it is required as soon as the right-hand side is a sub-select rather than a function call.

The important part is what happens to a row whose array is empty. A comma join drops it, because the function produced no rows to pair it with:

```console runnable
$ psql -tAc "select count(*) from baskets b, unnest(b.items) as i(item)"
3
```

Three rows, with a third basket in the table. `LEFT JOIN LATERAL … ON TRUE` keeps it, with nulls for the function's columns, which is almost always what a report wants:

```console runnable
$ psql -c "insert into baskets values (3, '{}'); select b.id, i.item from baskets b left join lateral unnest(b.items) as i(item) on true order by b.id, i.item"
INSERT 0 1
 id | item
----+-------
  1 | apple
  1 | pear
  2 | fig
  3 |
(4 rows)
```

The `ON TRUE` is not decoration: a `LEFT JOIN` needs a condition, and the correlation is already expressed by `LATERAL`, so there is nothing else to put there.

## The common use: a calendar

The reason `generate_series` is in every reporting query is that a table only has rows for the days something happened, and a report needs a row for every day:

```console runnable
$ psql -c "create table hits (day date, n int); insert into hits values ('2026-03-01', 4), ('2026-03-03', 9); select d::date as day, coalesce(h.n, 0) as n from generate_series(date '2026-03-01', date '2026-03-04', interval '1 day') d left join hits h on h.day = d::date order by 1"
CREATE TABLE
INSERT 0 2
    day     | n
------------+---
 2026-03-01 | 4
 2026-03-02 | 0
 2026-03-03 | 9
 2026-03-04 | 0
(4 rows)
```

Note the `d::date` on both sides. `generate_series` over dates returns `timestamptz`, as the date and time lesson measured, so the join condition needs the cast or it compares a timestamp against a date on every row.

## Functions that return a table

A function declared `RETURNS TABLE` is a set-returning function with named columns, and reads in the `FROM` clause exactly like one of the built-ins:

```console runnable
$ psql -c "create function pairs(n int) returns table (i int, sq int) language sql as \$\$ select g, g*g from generate_series(1, n) g \$\$; select * from pairs(3)"
CREATE FUNCTION
 i | sq
---+----
 1 |  1
 2 |  4
 3 |  9
(3 rows)
```

```console runnable
$ psql -c "select i, sq from pairs(3) where sq > 1"
 i | sq
---+----
 2 |  4
 3 |  9
(2 rows)
```

In the select list the same function gives one column of composite type rather than two columns:

```console runnable
$ psql -c "select pairs(2)"
 pairs
-------
 (1,1)
 (2,4)
(2 rows)
```

That is another reason to keep these calls in the `FROM` clause. A function declared `RETURNS SETOF record` has no column names or types to offer, so the caller has to supply them:

```console runnable
$ psql -q -c "create function anon() returns setof record language sql as \$\$ select 1, 'a'::text \$\$"
$ psql -c "select * from anon()"
ERROR:  a column definition list is required for functions returning "record"
LINE 1: select * from anon()
                      ^
```

```console runnable
$ psql -c "select * from anon() as t(a int, b text)"
 a | b
---+---
 1 | a
(1 row)
```

`RETURNS TABLE` is almost always the better declaration — the names travel with the function instead of being retyped at every call. [[functions-and-procedures]] is where writing them properly belongs.

## The other two engines

Neither has `generate_series`. Both have recursive common table expressions, which is how a series of integers is produced there:

```console runnable
$ sqlite3 ":memory:" "with recursive s(n) as (select 1 union all select n+1 from s where n < 5) select group_concat(n, ',') from s;"
1,2,3,4,5
```

```console runnable
$ mysql learner -N -B -e "with recursive s(n) as (select 1 union all select n+1 from s where n < 5) select group_concat(n order by n) from s"
1,2,3,4,5
```

That works in PostgreSQL too — [[subqueries-ctes-and-sets]] has the recursive form — and is the portable spelling when a query has to run on all three. For turning a collection into rows, SQLite has `json_each`, whose `key` is the zero-based index:

```console runnable
$ sqlite3 ":memory:" "select key, value from json_each('[10,20]');"
0|10
1|20
```

and MySQL has `JSON_TABLE`, which is the SQL standard's spelling and the most verbose of the three:

```console runnable
$ mysql learner -N -B -e "select v from json_table('[10,20]', '\$[*]' columns (v int path '\$')) as t"
10
20
```

```quiz
id: srf-reversed-bounds
question: "A monthly report calls generate_series(:to, :from, interval '1 day') with the parameters accidentally swapped. What does the report show?"
options:
  - text: "Nothing — a series whose step points away from its end produces zero rows, with no error"
    correct: true
  - text: "The series in reverse order, which the ORDER BY then corrects"
  - text: "An error: step size points away from the end"
  - text: "One row, the starting value"
explain: "generate_series produces rows only while the series is heading towards the end. With the default positive step and a start above the end, that is no rows at all. Only a step of exactly zero raises. An empty report therefore looks like missing data rather than a swapped argument."
```

```quiz
id: srf-select-list-lockstep
question: "select unnest(array[1,2,3]), unnest(array['x','y']) returns how many rows in PostgreSQL 18?"
options:
  - text: "Three — the functions run in lock step and the shorter one is padded with nulls"
    correct: true
  - text: "Six — the select list produces a cross product, like a FROM clause"
  - text: "Six — the row count is the least common multiple of the two lengths"
  - text: "Two — the result is truncated to the shorter of the two"
explain: "Since PostgreSQL 10, several set-returning functions in a select list are evaluated in lock step, with nulls padding the shorter. Before 10 it was the least common multiple, which is where the old advice comes from. The same two calls in the FROM clause still give a six-row cross product; ROWS FROM gives the lock-step pairing in the FROM clause."
```

```quiz
id: srf-where-refused
question: "Why does WHERE generate_series(1,2) = 1 fail, and what is the fix the error hints at?"
options:
  - text: "A set-returning function is not allowed in WHERE; move it into a LATERAL FROM item and refer to its column"
    correct: true
  - text: "generate_series cannot be compared with = because it returns bigint, not integer"
  - text: "It needs a subquery wrapper: WHERE 1 IN (SELECT generate_series(1,2))"
  - text: "Nothing is wrong with it; the error comes from the missing alias"
explain: "WHERE filters rows and cannot itself produce them, so a call that returns a set is rejected there, as it is in an aggregate's argument. The fix in both cases is the same: put the call in the FROM clause, where producing rows is what the clause is for, and then compare against its output column."
```

```quiz
id: srf-left-join-lateral
question: "A query is `FROM baskets b, unnest(b.items) AS i(item)`. A basket with an empty array disappears from the result. Why, and what keeps it?"
options:
  - text: "unnest produced no rows for it, so the join had nothing to pair; LEFT JOIN LATERAL unnest(b.items) AS i(item) ON TRUE keeps it with a null item"
    correct: true
  - text: "An empty array is null, so the comma join dropped the row on a null comparison"
  - text: "The implicit LATERAL only applies when the array is non-empty; writing LATERAL explicitly fixes it"
  - text: "Nothing keeps it; a row with no array elements cannot appear in the output"
explain: "A comma join is an inner join: zero rows on one side means zero rows out. LEFT JOIN LATERAL … ON TRUE makes it an outer join, so the basket survives with nulls in the function's columns. ON TRUE is required because a LEFT JOIN needs a condition and LATERAL already expresses the correlation."
```

```quiz
id: srf-returns-table
question: "A function is declared RETURNS SETOF record. What does select * from it() give?"
options:
  - text: "An error asking for a column definition list, because the function has no column names or types to offer"
    correct: true
  - text: "One column of composite type, which can be expanded with (it()).*"
  - text: "The rows, with columns named f1, f2 and so on"
  - text: "An error, because SETOF record is not a valid return type"
explain: "record carries no shape, so the caller supplies it: select * from it() as t(a int, b text). Declaring RETURNS TABLE (a int, b text) instead puts the names and types on the function, where every caller gets them for free — which is why it is the better declaration."
```

```mistakes
- **Trusting a `generate_series` whose bounds came from parameters.** Swapped bounds give no rows and no error. Check them, or build the series with `least` and `greatest`.
- **Putting two set-returning functions in a select list and expecting a cross product.** You get lock-step pairing with null padding. Put them in the `FROM` clause if you want the product, or use `ROWS FROM` if you want the pairing with a name.
- **Carrying pre-PostgreSQL-10 advice about select-list set-returning functions.** The least-common-multiple behaviour is gone; a query written for it now returns a different number of rows, quietly.
- **Calling a set-returning function in `WHERE` or inside an aggregate.** Both are refused. Move the call to the `FROM` clause and compare against its column.
- **Joining `generate_series` over dates to a `date` column without a cast.** The series is `timestamptz`, so every row is converted and no index on the date column can be used. `d::date` on both sides.
- **Using a comma join to `unnest` a column and losing the rows with empty arrays.** It is an inner join. `LEFT JOIN LATERAL … ON TRUE` keeps them.
- **Relying on the output order of a set-returning function.** `generate_series` and `unnest` happen to produce rows in order, but nothing in SQL promises that once there is a join or a parallel plan above them. Use `WITH ORDINALITY` and an explicit `ORDER BY`.
- **Expecting `regexp_matches` to return every match.** Without the `g` flag it returns at most one row.
- **Declaring a function `RETURNS SETOF record`.** Every caller then has to retype the column list. `RETURNS TABLE (…)` puts the names on the function.
```

## Practice

```task
id: srf-series-and-shape
title: "A series, its edges, and two of them meeting"
goal: |
  In `/home/learner/lab/functions-and-operators/series`, record what the series functions produce.

  1. Write `steps.txt`: one line, `a|b|c`, holding `generate_series(1,10,3)` joined with commas,
     `generate_series(5,1,-2)` joined with commas, and the row count of `generate_series(5,1)`.
  2. Write `fractions.txt`: one line, the values of `generate_series(0, 1, 0.25)` on `numeric`
     joined with commas, so the scale the step carries is visible.
  3. Write `counts.txt`: one line, `select_list|from_clause`, the row count of
     `unnest(array[1,2,3])` beside `unnest(array['x','y'])` in a select list, and the row count of
     the same two in a FROM clause.
  4. Write `refused.txt`: the count of lines, out of two attempts, reporting that a set-returning
     function is not allowed — one from using `generate_series` in a WHERE clause and one from
     using it as an aggregate's argument.
folder: /home/learner/lab/functions-and-operators/series
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/series
hints:
  - "`select … from generate_series(…) g` with `string_agg(g::text, ',')` collapses a series to one line."
  - "Wrap the select-list form in a subquery to count its rows: `select count(*) from (select …) s`."
  - "The two refusals have different wording; `grep -c -E 'not allowed in WHERE|cannot contain set-returning'` counts both."
checks:
  - name: "Three series, one of them empty"
    run: cat /home/learner/lab/functions-and-operators/series/steps.txt
    expect: "1,4,7,10|5,3,1|0"
  - name: "A fractional step"
    run: cat /home/learner/lab/functions-and-operators/series/fractions.txt
    expect: "0,0.25,0.50,0.75,1.00"
  - name: "Lock step against cross product"
    run: cat /home/learner/lab/functions-and-operators/series/counts.txt
    expect: "3|6"
  - name: "Two places that refuse one"
    run: cat /home/learner/lab/functions-and-operators/series/refused.txt
    expect: "2"
solution: |
  cd /home/learner/lab/functions-and-operators/series
  psql -tA -F '|' -c "select (select string_agg(g::text,',') from generate_series(1,10,3) g), (select string_agg(g::text,',') from generate_series(5,1,-2) g), (select count(*) from generate_series(5,1) g)" > steps.txt
  psql -tAc "select string_agg(g::text,',') from generate_series(0::numeric, 1::numeric, 0.25) g" > fractions.txt
  psql -tA -F '|' -c "select (select count(*) from (select unnest(array[1,2,3]) as a, unnest(array['x','y']) as b) s), (select count(*) from unnest(array[1,2,3]) as a, unnest(array['x','y']) as b)" > counts.txt
  psql -c "select count(*) from generate_series(1,3) g where generate_series(1,2) = 1" -c "select sum(generate_series(1,3))" 2>&1 | grep -c -E 'not allowed in WHERE|cannot contain set-returning' > refused.txt
```

```task
id: srf-lateral-baskets
title: "Unnesting a column, and keeping the empty one"
goal: |
  In `/home/learner/lab/functions-and-operators/lateral`, unnest an array column.

  1. Create a table `crates (id int, items text[])` holding `(1, {apple,pear})`, `(2, {fig})` and
     `(3, {})` in that order.
  2. Write `inner.txt`: one line per result of joining `crates` to `unnest(items)` with a comma
     join, as `id|item`, ordered by id then item.
  3. Write `outer.txt`: the same with `LEFT JOIN LATERAL … ON TRUE`, with the missing item printed
     as the word `none`.
  4. Write `ordinal.txt`: one line per item of crate 1 only, as `id|item|n`, where `n` is the
     position from `WITH ORDINALITY`.
folder: /home/learner/lab/functions-and-operators/lateral
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/lateral
hints:
  - "`'{}'::text[]` is an empty array, which is not the same as null."
  - "`coalesce(i.item, 'none')` fills the outer join's null."
  - "`unnest(c.items) with ordinality as i(item, n)` names both columns of the function."
checks:
  - name: "An inner join drops the empty crate"
    run: cat /home/learner/lab/functions-and-operators/lateral/inner.txt
    expect: |
      1|apple
      1|pear
      2|fig
  - name: "An outer one keeps it"
    run: cat /home/learner/lab/functions-and-operators/lateral/outer.txt
    expect: |
      1|apple
      1|pear
      2|fig
      3|none
  - name: "Positions inside one crate"
    run: cat /home/learner/lab/functions-and-operators/lateral/ordinal.txt
    expect: |
      1|apple|1
      1|pear|2
solution: |
  cd /home/learner/lab/functions-and-operators/lateral
  psql -q -c "drop table if exists crates" -c "create table crates (id int, items text[])" -c "insert into crates values (1, array['apple','pear']), (2, array['fig']), (3, '{}')"
  psql -tA -F '|' -c "select c.id, i.item from crates c, lateral unnest(c.items) as i(item) order by c.id, i.item" > inner.txt
  psql -tA -F '|' -c "select c.id, coalesce(i.item, 'none') from crates c left join lateral unnest(c.items) as i(item) on true order by c.id, 2" > outer.txt
  psql -tA -F '|' -c "select c.id, i.item, i.n from crates c, lateral unnest(c.items) with ordinality as i(item, n) where c.id = 1 order by i.n" > ordinal.txt
```

```task
id: srf-calendar
title: "A row for every day"
goal: |
  In `/home/learner/lab/functions-and-operators/calendar`, fill the gaps in a sparse report.

  1. Create a table `visits (day date, n int)` holding `('2026-03-01', 4)` and `('2026-03-03', 9)`.
  2. Write `sparse.txt`: the table's own rows as `day|n`, ordered by day.
  3. Write `filled.txt`: one line per day from 1 to 4 March, as `day|n`, with 0 where there is no
     row, produced by joining a `generate_series` to the table.
  4. Write `rowsfrom.txt`: the two rows of `rows from (generate_series(1,3), unnest(array['x','y']))`
     as `a|b`, with the missing value printed as the word `null`, and the third row included.
folder: /home/learner/lab/functions-and-operators/calendar
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/calendar
hints:
  - "The series over dates comes back as timestamptz, so cast it with `d::date` on both sides of the join."
  - "`left join` keeps the generated day and `coalesce(n, 0)` fills the count."
  - "`rows from (…) as t(a, b)` names the columns of the combined result."
checks:
  - name: "Two rows in the table"
    run: cat /home/learner/lab/functions-and-operators/calendar/sparse.txt
    expect: |
      2026-03-01|4
      2026-03-03|9
  - name: "Four rows in the report"
    run: cat /home/learner/lab/functions-and-operators/calendar/filled.txt
    expect: |
      2026-03-01|4
      2026-03-02|0
      2026-03-03|9
      2026-03-04|0
  - name: "Three rows, lock step, padded"
    run: cat /home/learner/lab/functions-and-operators/calendar/rowsfrom.txt
    expect: |
      1|x
      2|y
      3|null
solution: |
  cd /home/learner/lab/functions-and-operators/calendar
  psql -q -c "drop table if exists visits" -c "create table visits (day date, n int)" -c "insert into visits values ('2026-03-01', 4), ('2026-03-03', 9)"
  psql -tA -F '|' -c "select day, n from visits order by day" > sparse.txt
  psql -tA -F '|' -c "select d::date, coalesce(v.n, 0) from generate_series(date '2026-03-01', date '2026-03-04', interval '1 day') d left join visits v on v.day = d::date order by 1" > filled.txt
  psql -tA -F '|' -c "select a, coalesce(b, 'null') from rows from (generate_series(1,3), unnest(array['x','y'])) as t(a, b) order by a" > rowsfrom.txt
```
