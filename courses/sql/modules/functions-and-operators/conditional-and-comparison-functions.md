---
id: conditional-and-comparison-functions
title: "Conditional and comparison functions"
summary: "The conditional expressions of chapter 9.18 and the comparison predicates of 9.2: CASE in both its forms and the one branch it does not skip, COALESCE and NULLIF and the short circuit one of them promises, GREATEST and LEAST which ignore a null where every other engine returns one, num_nulls counting across a row, BETWEEN and its inclusive ends and SYMMETRIC form, IS DISTINCT FROM as the equality that has an answer for a null, IS NULL on a row where it and IS NOT NULL can both be false, and the NOT IN that returns nothing when the list has a null in it."
minutes: 25
objectives:
  - Write CASE in both the searched and the simple form, and say what it gives with no ELSE
  - Say which branch of a CASE is evaluated early, and why an aggregate in one is a trap
  - Choose between COALESCE and NULLIF, and use NULLIF to make a division safe
  - Use GREATEST and LEAST across columns, and say what they do with a null
  - Count the nulls in a row with num_nulls and num_nonnulls
  - Use BETWEEN knowing both ends are included, and SYMMETRIC when the bounds may be the wrong way round
  - Replace an equality that has to cope with nulls with IS DISTINCT FROM
  - Say why IS NULL and IS NOT NULL can both be false for the same row
  - Explain why NOT IN with a null in the list returns no rows
sources:
  - title: "PostgreSQL conditional expressions"
    url: https://www.postgresql.org/docs/18/functions-conditional.html
  - title: "PostgreSQL comparison functions and operators"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
resources:
  - title: "SQLite core functions"
    url: https://www.sqlite.org/lang_corefunc.html
    kind: reference
    note: "ifnull, iif, and the scalar max and min that return null when any argument is null."
  - title: "MySQL comparison operators"
    url: https://dev.mysql.com/doc/refman/8.4/en/comparison-operators.html
    kind: reference
    note: "The null-safe equality operator, and GREATEST and LEAST which propagate a null."
---

Almost everything in this lesson exists because of nulls. `CASE` is the general tool for choosing a value, and the rest — `COALESCE`, `NULLIF`, `GREATEST`, `IS DISTINCT FROM` — are short ways of writing the handful of choices people make over and over, nearly all of them about a value that might be missing. These are expressions in the grammar rather than functions in the catalogue, which is why `\df coalesce` finds nothing:

```console runnable
$ psql -tAc "select 'greatest is syntax, not a function' where not exists (select 1 from pg_proc where proname in ('greatest','least','coalesce','nullif'))"
greatest is syntax, not a function
```

```console runnable
$ psql -tAc "select proname from pg_proc where proname in ('num_nulls','num_nonnulls') order by proname"
num_nonnulls
num_nulls
```

Only those two are real functions. Three-valued logic itself is [[filtering-in-depth]]'s subject; this lesson is the tools that deal with it.

## CASE

The searched form tests a condition per branch:

```console runnable
$ psql -c "select v, case when v < 0 then 'negative' when v = 0 then 'zero' else 'positive' end as label from unnest(array[-1, 0, 1]) as v"
 v  |  label
----+----------
 -1 | negative
  0 | zero
  1 | positive
(3 rows)
```

The simple form compares one expression against each branch's value, which is shorter when every test is an equality against the same thing:

```console runnable
$ psql -c "select v, case v when 1 then 'one' when 2 then 'two' else 'many' end as label from unnest(array[1, 2, 3]) as v"
 v | label
---+-------
 1 | one
 2 | two
 3 | many
(3 rows)
```

The simple form compares with `=`, which means it cannot match a null — `case v when null then …` never fires, because `v = null` is unknown, not true. For a null, use the searched form and `v is null`.

With no `ELSE`, a `CASE` that matches nothing gives null rather than failing:

```console runnable
$ psql -tAc "select case when false then 'yes' end is null"
t
```

Every branch has to produce the same type, and the error you get when they do not is about the conversion rather than about the `CASE`:

```console runnable
$ psql -tAc "select case when true then 1 else 'a' end"
ERROR:  invalid input syntax for type integer: "a"
LINE 1: select case when true then 1 else 'a' end
                                          ^
```

The unadorned `'a'` was taken as an integer literal because the first branch set the type, and it is not one.

`CASE` evaluates only the branch it takes, so this is safe:

```console runnable
$ psql -tAc "select case when v > 0 then 1/v else 0 end from (values (0),(1)) as t(v)"
0
1
```

The row with zero in it took the `ELSE` branch and the division never happened. But the manual warns about one exception, and it is worth knowing because it looks like a contradiction when you hit it. An aggregate is computed before the `CASE` runs, because aggregation is a separate step of the query:

```console runnable
$ psql -tAc "select case when min(v) > 0 then min(1/v) else 0 end from (values (0),(1)) as t(v)"
ERROR:  division by zero
```

`min(1/v)` had to be computed over every row to have a value for the `CASE` to choose, and `1/0` is in there. Guard inside the aggregate — `min(1/nullif(v, 0))` — not outside it. The same applies to a window function. A sub-select in a branch, on the other hand, is not evaluated unless the branch is taken:

```console runnable
$ psql -tAc "select case when false then (select 1/0) else 2 end"
2
```

## COALESCE and NULLIF

`COALESCE` returns its first argument that is not null, and it does promise to stop there:

```console runnable
$ psql -tAc "select coalesce(null, null, 3, 1/0)"
3
```

That query would raise if the fourth argument were evaluated, and it does not. `NULLIF` is the inverse: it returns null when its two arguments are equal, and the first argument otherwise:

```console runnable
$ psql -tAc "select nullif(5, 5), nullif(5, 4), nullif('', 'x'), nullif('a', 'A')"
|5||a
```

The first and third columns are null — the third because `nullif('', 'x')` compares an empty string with `'x'`, which are not equal, so it returns the first argument, which is the empty string, printed as nothing in this format. (The unaligned output cannot tell an empty string from a null; `\pset null` or an `is null` test can.)

The use for `NULLIF` that comes up constantly is making a division safe:

```console runnable
$ psql -tAc "select 10 / nullif(0, 0), coalesce(10 / nullif(0, 0), -1)"
|-1
```

Anything divided by null is null, so the division no longer raises, and a `COALESCE` outside it supplies whatever you want instead. Both halves are visible in the query text, which is the point: a reader can see that a zero divisor was expected.

`COALESCE` resolves one common type across its arguments, the same way a `UNION` does:

```console runnable
$ psql -tAc "select pg_typeof(coalesce(1, 2.5))::text, pg_typeof(coalesce(null, 'a'))::text, pg_typeof(coalesce(null::int, null::bigint))::text"
numeric|text|bigint
```

```console runnable
$ psql -tAc "select coalesce(1, date '2026-03-07')"
ERROR:  COALESCE types integer and date cannot be matched
LINE 1: select coalesce(1, date '2026-03-07')
                                ^
```

## GREATEST and LEAST

These pick the largest and smallest of their arguments — across a row, not down a column:

```console runnable
$ psql -c "create table readings (station text, am int, pm int); insert into readings values ('north', 12, 19), ('south', 22, 17); select station, greatest(am, pm) as warmest_hour, (select max(am) from readings) as warmest_morning from readings order by station"
CREATE TABLE
INSERT 0 2
 station | warmest_hour | warmest_morning
---------+--------------+-----------------
 north   |           19 |              22
 south   |           22 |              22
(2 rows)
```

`greatest` compared two columns of one row; `max` collapsed many rows into one value and needed a subquery to sit beside them. Mixing the two up is the most common misreading of these names.

They resolve a common type over their arguments, and work on anything with an ordering:

```console runnable
$ psql -tAc "select pg_typeof(greatest(1, 2.5))::text, greatest('a', 'b'), greatest(date '2026-03-07', date '2026-01-01')::text"
numeric|b|2026-03-07
```

And now the part that is not portable. In PostgreSQL a null argument is **ignored**:

```console runnable
$ psql -tAc "select greatest(3, 7, null, 5), least(3, 7, null, 5), greatest(null::int, null), least(null::int, null)"
7|3||
```

Three and seven and five, with a null among them, give seven. Only when every argument is null is the answer null. The SQL standard says the opposite — a null anywhere makes the result null — and so do the other two engines, which this lesson shows at the end. A query moved either way across that line changes its answers silently, with no error to notice. If you want the standard behaviour here, say so: `case when num_nulls(a, b, c) > 0 then null else greatest(a, b, c) end`.

## Counting the nulls in a row

```console runnable
$ psql -tAc "select num_nulls(1, null, 3, null), num_nonnulls(1, null, 3, null), num_nulls(null::int)"
2|2|1
```

Both are variadic and take mixed types, which makes them the quick way to ask "how complete is this row":

```console runnable
$ psql -tAc "select num_nulls(VARIADIC array[1, null, 3]::int[])"
1
```

That is a completeness check in one expression — `num_nonnulls(name, email, phone) >= 2` as a check constraint says "at least two ways to reach this person" without three columns of `OR`.

## BETWEEN

`BETWEEN` includes both ends, and gets the bounds in the order you wrote them:

```console runnable
$ psql -tAc "select 5 between 1 and 5, 5 between 5 and 5, 5 between 5 and 1, 5 not between 1 and 4"
t|t|f|t
```

`5 between 5 and 1` is false: the expansion is `5 >= 5 and 5 <= 1`, and the second half fails. `SYMMETRIC` sorts the bounds first:

```console runnable
$ psql -tAc "select 5 between symmetric 10 and 1"
t
```

The inclusive upper end is the thing to watch with timestamps. `at between '2026-03-01' and '2026-03-31'` misses everything on the 31st after midnight, because a bare date is midnight. The half-open form — `at >= '2026-03-01' and at < '2026-04-01'` — is the one to write, and it is also the one an index can use without thinking about it.

A null bound makes the whole thing unknown, as the expansion implies:

```console runnable
$ psql -tAc "select 5 between 1 and null, 5 between null and 10, 5 not between 1 and null"
||
```

All three are null, including the `NOT` one — negating unknown gives unknown.

## IS DISTINCT FROM

`=` has no answer for a null, which is correct and almost never what a query wants:

```console runnable
$ psql -tAc "select null = null as eq, null is distinct from null as distinct_, 1 is distinct from null as one, 1 is not distinct from 1 as same"
|f|t|t
```

`IS DISTINCT FROM` is equality that treats a null as a value: two nulls are not distinct, a null and anything else are. Side by side:

```console runnable
$ psql -c "select a::text, b::text, (a = b)::text as eq, (a is distinct from b)::text as distinct_ from (values (1,1),(1,2),(1,null),(null,null)) as t(a,b)"
 a | b |  eq   | distinct_
---+---+-------+-----------
 1 | 1 | true  | false
 1 | 2 | false | true
 1 |   |       | true
   |   |       | false
(4 rows)
```

The `eq` column is blank — unknown — on both rows that have a null. The `distinct_` column has an answer for every row, which is what makes it usable in a `WHERE` clause. The difference shows up as missing rows:

```console runnable
$ psql -tAc "select count(*) from (values (1),(null),(3)) as t(v) where v <> 1"
1
```

```console runnable
$ psql -tAc "select count(*) from (values (1),(null),(3)) as t(v) where v is distinct from 1"
2
```

Three rows, one of them equal to 1. "Not 1" ought to be two rows, and `<>` gives one, because the null row's test was unknown and a `WHERE` keeps only rows that are true. This is the single most common cause of a count that does not add up, and `IS DISTINCT FROM` is the fix. It is also the comparison a change-detection query needs: `where new.col is distinct from old.col` fires when one side became null, and `<>` does not.

The companions test a boolean directly, which matters because a boolean can be unknown:

```console runnable
$ psql -tAc "select null::boolean is true, null::boolean is false, null::boolean is unknown, false is not true"
f|f|t|t
```

`x IS TRUE` is false for a null, where `x` alone would be unknown — a useful way to make a condition definite.

## IS NULL on a row

A row value is null only when every field is null, and that makes `IS NULL` and `IS NOT NULL` something other than opposites:

```console runnable
$ psql -tAc "select row(1, null) is null as row_is_null, row(null, null) is null as all_null, row(1, null) is not null as row_not_null"
f|t|f
```

`row(1, null)` is not null, and it is also not not-null. `IS NULL` asks "are all fields null" and `IS NOT NULL` asks "are all fields non-null", and a row that is partly filled answers no to both. Nothing else in SQL behaves like this, and it is why a composite-typed column needs care.

Comparing rows compares them field by field, and a null in a field makes the comparison unknown just as it would alone:

```console runnable
$ psql -tAc "select row(1, 2) = row(1, 2) as eq, row(1, null) = row(1, null) as with_null, row(1, null) is distinct from row(1, null) as distinct_"
t||f
```

```console runnable
$ psql -tAc "select row(1, 2) < row(1, 3) as a, row(2, 0) < row(1, 9) as b"
t|f
```

The ordering is lexicographic: compare the first field, and only move to the second when the first is equal. That is what makes a row comparison the right tool for keyset pagination.

## The null in a NOT IN list

```console runnable
$ psql -tAc "select 1 in (1, null) as present, 2 in (1, null) as absent, 2 not in (1, null) as not_in"
t||
```

`2 in (1, null)` is unknown rather than false: 2 is not 1, and whether 2 is the null is unanswerable, so the `OR` of false and unknown is unknown. `NOT IN` inherits it, and this is the bug that eats whole result sets — `where id not in (select parent_id from t)` returns *no rows* the moment one `parent_id` is null, because every row's test is unknown. The same holds for the operator forms:

```console runnable
$ psql -tAc "select 2 = any (array[1, null]) as any_, 2 <> all (array[1, null]) as all_"
|
```

`NOT EXISTS` has no such problem, because it asks about rows rather than about values, and that is the reason to prefer it — [[subqueries-ctes-and-sets]] goes into the rewrite.

## Counting a condition

Three spellings of "how many rows match", all giving the same answer, because a `CASE` with no `ELSE` gives null and `count` of an expression skips nulls:

```console runnable
$ psql -tAc "select count(*) filter (where v > 1) as filtered, sum(case when v > 1 then 1 else 0 end) as cased, count(case when v > 1 then 1 end) as counted from (values (1),(2),(3)) as t(v)"
2|2|2
```

`FILTER` is the modern one and the one to read for; the `sum(case …)` form is what you will find in older code. The difference appears when no rows match: `count` gives 0 and `sum` gives null.

A boolean also casts to an integer, which is occasionally the shortest thing to write:

```console runnable
$ psql -tAc "select true::int, false::int, (true::int + true::int) as counted"
1|0|2
```

And text casts to boolean generously:

```console runnable
$ psql -tAc "select 'yes'::boolean, 'off'::boolean, '1'::boolean, 't'::boolean"
t|f|t|t
```

## The other two engines

SQLite has `ifnull` for the two-argument `coalesce`, `iif` for a three-argument `CASE`, and scalar `max` and `min` which are the `GREATEST` and `LEAST` of this lesson under confusing names — the same words are also its aggregates, told apart by the number of arguments:

```console runnable
$ sqlite3 ":memory:" "select coalesce(null, 3), ifnull(null, 3), nullif(5,5) is null, iif(1 < 2, 'yes', 'no'), max(3, 7, 5), min(3, 7, 5);"
3|3|1|yes|7|3
```

And here is the portability line. A null argument makes the answer null:

```console runnable
$ sqlite3 ":memory:" "select max(3, null, 5) is null, min(3, null, 5) is null;"
1|1
```

SQLite spells `IS DISTINCT FROM` as `IS NOT`, and lets `IS` compare any two values null-safely:

```console runnable
$ sqlite3 ":memory:" "select null is null, null is not null, 1 is 1, 1 is not null;"
1|0|1|1
```

MySQL has the standard names and the standard null behaviour for them:

```console runnable
$ mysql learner -N -B -e "select coalesce(null, 3) as a, ifnull(null, 3) as b, nullif(5,5) is null as c, if(1 < 2, 'yes', 'no') as d, greatest(3, 7, 5) as e, least(3, 7, 5) as f"
3	3	1	yes	7	3
```

```console runnable
$ mysql learner -N -B -e "select greatest(3, null, 5) is null as a, least(3, null, 5) is null as b"
1	1
```

Its spelling of `IS NOT DISTINCT FROM` is the operator `<=>`:

```console runnable
$ mysql learner -N -B -e "select null <=> null as a, 1 <=> null as b, 1 <=> 1 as c"
1	0	1
```

So of the three engines, PostgreSQL is the odd one on `GREATEST` and `LEAST` and the only one with the standard `IS DISTINCT FROM` spelling. Write `greatest` in a query you expect to port and you have a silent difference; write `<=>` or `IS NOT` and you have a loud one. The loud kind is better.

```quiz
id: cond-case-aggregate
question: "Why does select case when min(v) > 0 then min(1/v) else 0 end raise a division by zero when v includes 0, even though the ELSE branch is the one that should be taken?"
options:
  - text: "Aggregates are computed in a separate step before the CASE chooses, so min(1/v) runs over every row regardless"
    correct: true
  - text: "CASE never short-circuits; every branch is always evaluated"
  - text: "min() of a negative result is undefined, so PostgreSQL evaluates both branches to compare them"
  - text: "The planner constant-folded the ELSE branch because 0 is a constant"
explain: "CASE does skip branches it does not take — for ordinary expressions and for sub-selects. Aggregates and window functions are different: they belong to an earlier stage of query execution and have to have a value before the CASE can test anything. Guard inside the aggregate: min(1/nullif(v, 0))."
```

```quiz
id: cond-greatest-null
question: "greatest(3, null, 5) returns 7 in one of these engines and null in the others. What does PostgreSQL return, and why does it matter?"
options:
  - text: "5 — PostgreSQL ignores null arguments, while the standard, MySQL and SQLite return null, so a ported query changes answers silently"
    correct: true
  - text: "null — PostgreSQL follows the standard here, and the other engines are the non-conforming ones"
  - text: "5 in both directions; all three engines ignore nulls in GREATEST"
  - text: "An error, because the arguments have no common type once a null is present"
explain: "greatest(3, null, 5) is 5 in PostgreSQL: nulls are skipped, and the result is null only when every argument is null. MySQL and SQLite's scalar max propagate the null, as the standard says. Nothing warns you when a query crosses that line. Writing case when num_nulls(a,b) > 0 then null else greatest(a,b) end makes the intent explicit."
```

```quiz
id: cond-distinct-from
question: "A table has three rows with v = 1, v = null and v = 3. Why does WHERE v <> 1 return one row rather than two?"
options:
  - text: "null <> 1 is unknown, and WHERE keeps only rows whose condition is true; v IS DISTINCT FROM 1 returns both"
    correct: true
  - text: "The null row is counted but excluded from the result by the planner"
  - text: "<> on an integer column treats null as 1, so the row matches and is then deduplicated"
  - text: "It returns two rows; the discrepancy must be in the data"
explain: "Three-valued logic: any comparison with null is unknown, and WHERE drops unknown along with false. IS DISTINCT FROM gives a definite true or false for every pair, treating null as a value, so it returns the two rows a reader expects."
```

```quiz
id: cond-row-is-null
question: "row(1, null) IS NULL is false, and row(1, null) IS NOT NULL is also false. How can both be false?"
options:
  - text: "For a row, IS NULL means every field is null and IS NOT NULL means every field is non-null; a partly filled row answers no to both"
    correct: true
  - text: "A row value is never null, so IS NULL is always false and IS NOT NULL is undefined"
  - text: "IS NOT NULL on a row is not valid SQL and silently returns false"
  - text: "The row has to be cast to a composite type before either predicate gives a meaningful answer"
explain: "This is the one place in SQL where IS NULL and IS NOT NULL are not negations. Both quantify over all the fields. To ask whether any field is null, use num_nulls(f1, f2) > 0, or test the fields individually."
```

```quiz
id: cond-not-in-null
question: "WHERE id NOT IN (SELECT parent_id FROM t) returns no rows at all, though the table clearly has unmatched ids. What happened?"
options:
  - text: "One parent_id is null, which makes every row's test unknown; NOT EXISTS is the rewrite"
    correct: true
  - text: "NOT IN requires the subquery to be sorted, and an unsorted one returns nothing"
  - text: "The subquery returned no rows, and NOT IN over an empty set is false"
  - text: "id and parent_id have different types, so every comparison failed"
explain: "x NOT IN (a, null) expands to x <> a AND x <> null. The second half is unknown, so the whole conjunction can only be false or unknown, never true. NOT EXISTS asks whether a matching row exists rather than comparing values, so a null in the column does not poison it. NOT IN over a genuinely empty set is true, not false."
```

```quiz
id: cond-between-timestamps
question: "at BETWEEN '2026-03-01' AND '2026-03-31' on a timestamp column misses rows. Which ones, and what is the fix?"
options:
  - text: "Everything on 31 March after midnight, because the bare date is midnight; write at >= '2026-03-01' AND at < '2026-04-01'"
    correct: true
  - text: "Everything on 1 March, because BETWEEN excludes its lower bound"
  - text: "Nothing is missed; BETWEEN on a date bound covers the whole day"
  - text: "Rows where at is null, which BETWEEN SYMMETRIC would include"
explain: "BETWEEN includes both ends, but the upper end is the instant 2026-03-31 00:00:00, so the rest of that day is above it. The half-open form states the intent exactly and lets an index range scan handle it. SYMMETRIC only reorders bounds that are the wrong way round; it does nothing about nulls, which make BETWEEN unknown either way."
```

```mistakes
- **Reaching for `greatest` when you meant `max`.** `greatest` goes across the columns of one row; `max` goes down the rows of one column. The names give no hint, and both compile.
- **Carrying `greatest` across engines.** PostgreSQL ignores nulls; the standard, MySQL and SQLite return null. There is no error either way — just different numbers.
- **Writing `<>` where a null is possible.** The row with the null is dropped, because unknown is not true. `IS DISTINCT FROM` gives an answer for every row, and is what change detection needs.
- **`NOT IN` over a subquery that can produce a null.** The whole result set disappears. Use `NOT EXISTS`, or add `WHERE col IS NOT NULL` to the subquery and mean it.
- **`BETWEEN` two dates on a timestamp column.** The upper bound is midnight, so the last day is almost entirely missing. Use `>= lower AND < upper`.
- **Guarding a division outside the aggregate.** `case when min(v) > 0 then min(1/v) else 0 end` still divides by zero: the aggregate is computed first. `min(1/nullif(v, 0))` guards in the right place.
- **`case v when null then …`.** The simple form compares with `=`, and nothing equals null. Use the searched form with `v is null`.
- **Expecting `IS NOT NULL` to be the negation of `IS NULL` on a row value.** Both are false for a partly filled row. `num_nulls(…) > 0` asks the question you meant.
- **Reading an empty cell in `-tA` output as a null.** It is equally an empty string. `\pset null '(null)'` or an explicit `is null` tells them apart.
- **Using `sum(case … else 0 end)` and expecting null when nothing matches.** It gives 0; `count(…) filter (where …)` gives 0 too, but a bare `sum` over no matching rows gives null. Decide which you want and write it.
```

## Practice

```task
id: cond-null-arithmetic
title: "What the three predicates answer"
goal: |
  In `/home/learner/lab/functions-and-operators/predicates`, record how comparisons behave around
  nulls.

  1. Create a table `pairs (a int, b int)` holding the rows `(1,1)`, `(1,2)`, `(1,null)` and
     `(null,null)` in that order.
  2. Write `three.txt`: one line per row, `a|b|eq|distinct`, where `a` and `b` are the values with a
     null printed as the word `null`, `eq` is `a = b` and `distinct` is `a is distinct from b`, both
     printed as the words `true`, `false` or `null`, ordered as inserted.
  3. Write `counts.txt`: one line, `ne|distinct`, the number of rows of
     `(values (1),(null),(3))` that pass `v <> 1` and the number that pass `v is distinct from 1`.
  4. Write `rows.txt`: one line, `a|b|c`, holding `row(1, null) is null`, `row(null, null) is null`
     and `row(1, null) is not null`.
folder: /home/learner/lab/functions-and-operators/predicates
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/predicates
hints:
  - "`coalesce(a::text, 'null')` prints a null as a word; so does `\\pset null`, but a cast keeps it in the query."
  - "A boolean casts to text as `true` or `false`, and a null boolean stays null, so the same coalesce works for the predicate columns."
  - "Add a serial or use `ctid` to keep insertion order, or simply order by `coalesce(a, 0), coalesce(b, 0)`."
checks:
  - name: "Four pairs, two predicates"
    run: cat /home/learner/lab/functions-and-operators/predicates/three.txt
    expect: |
      1|1|true|false
      1|2|false|true
      1|null|null|true
      null|null|null|false
  - name: "One comparison loses a row"
    run: cat /home/learner/lab/functions-and-operators/predicates/counts.txt
    expect: "1|2"
  - name: "A row that is neither null nor not null"
    run: cat /home/learner/lab/functions-and-operators/predicates/rows.txt
    expect: "f|t|f"
solution: |
  cd /home/learner/lab/functions-and-operators/predicates
  psql -q -c "drop table if exists pairs" -c "create table pairs (n serial, a int, b int)" -c "insert into pairs (a, b) values (1,1),(1,2),(1,null),(null,null)"
  psql -tA -F '|' -c "select coalesce(a::text,'null'), coalesce(b::text,'null'), coalesce((a = b)::text,'null'), coalesce((a is distinct from b)::text,'null') from pairs order by n" > three.txt
  psql -tA -F '|' -c "select (select count(*) from (values (1),(null),(3)) as t(v) where v <> 1), (select count(*) from (values (1),(null),(3)) as t(v) where v is distinct from 1)" > counts.txt
  psql -tA -F '|' -c "select row(1, null) is null, row(null, null) is null, row(1, null) is not null" > rows.txt
```

```task
id: cond-choose-a-value
title: "Choosing a value four ways"
goal: |
  In `/home/learner/lab/functions-and-operators/choose`, use the conditional expressions.

  1. Write `coalesce.txt`: one line, `a|b`, holding `coalesce(null, null, 3, 1/0)` and
     `coalesce(10 / nullif(0, 0), -1)` — both of which run without an error.
  2. Write `greatest.txt`: one line, `a|b|c|d`, holding `greatest(3, 7, null, 5)`,
     `least(3, 7, null, 5)`, the number of nulls in `(1, null, 3, null)` and the number of
     non-nulls in the same four values.
  3. Write `standard.txt`: one line, `a|b`, each either a number or the word `null`: first
     `greatest(3, null, 5)` as PostgreSQL gives it, then the same under the standard rule written
     out with `num_nulls`, which is null.
  4. Write `labels.txt`: one line per value in -1, 0, 1, as `value|label`, labelled `negative`,
     `zero` and `positive` by a searched `CASE`.
folder: /home/learner/lab/functions-and-operators/choose
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/choose
hints:
  - "`case when num_nulls(a, b) > 0 then null else greatest(a, b) end` is the standard rule spelled out."
  - "`coalesce(expr::text, 'null')` turns the null that rule produces into the word."
  - "`unnest(array[-1, 0, 1])` keeps the array's order."
checks:
  - name: "Two expressions that do not raise"
    run: cat /home/learner/lab/functions-and-operators/choose/coalesce.txt
    expect: "3|-1"
  - name: "Nulls skipped and nulls counted"
    run: cat /home/learner/lab/functions-and-operators/choose/greatest.txt
    expect: "7|3|2|2"
  - name: "Two rules, two answers"
    run: cat /home/learner/lab/functions-and-operators/choose/standard.txt
    expect: "5|null"
  - name: "Three labels"
    run: cat /home/learner/lab/functions-and-operators/choose/labels.txt
    expect: |
      -1|negative
      0|zero
      1|positive
solution: |
  cd /home/learner/lab/functions-and-operators/choose
  psql -tA -F '|' -c "select coalesce(null, null, 3, 1/0), coalesce(10 / nullif(0, 0), -1)" > coalesce.txt
  psql -tA -F '|' -c "select greatest(3, 7, null, 5), least(3, 7, null, 5), num_nulls(1, null, 3, null), num_nonnulls(1, null, 3, null)" > greatest.txt
  psql -tA -F '|' -c "select greatest(3, null, 5)::text, coalesce((case when num_nulls(3, null, 5) > 0 then null else greatest(3, null, 5) end)::text, 'null')" > standard.txt
  psql -tA -F '|' -c "select v, case when v < 0 then 'negative' when v = 0 then 'zero' else 'positive' end from unnest(array[-1, 0, 1]) as v" > labels.txt
```

```task
id: cond-between-and-in
title: "Inclusive ends and a poisoned list"
goal: |
  In `/home/learner/lab/functions-and-operators/ranges`, show what BETWEEN and NOT IN do at their
  edges.

  1. Write `between.txt`: one line, `a|b|c|d`, holding `5 between 1 and 5`, `5 between 5 and 1`,
     `5 between symmetric 10 and 1` and `coalesce((5 between 1 and null)::text, 'null')`.
  2. Create a table `events (id int, at timestamptz)` with rows `(1, '2026-03-01 00:00+00')`,
     `(2, '2026-03-31 00:00+00')` and `(3, '2026-03-31 18:00+00')`.
  3. Write `window.txt`: one line, `inclusive|halfopen`, the number of rows matched by
     `at between '2026-03-01' and '2026-03-31'` and by
     `at >= '2026-03-01' and at < '2026-04-01'`, with both bounds read as `timestamptz`.
  4. Write `notin.txt`: one line, `clean|poisoned`, the number of rows of `events` whose `id` is
     `not in (2)` and the number whose `id` is `not in (2, null)`.
folder: /home/learner/lab/functions-and-operators/ranges
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/ranges
hints:
  - "`not in (2, null)` needs a cast on the null in some contexts; `(2, null::int)` is unambiguous."
  - "Two scalar subqueries in one select put both counts on one line."
  - "A bare date compared against a timestamptz becomes midnight in the session's zone."
checks:
  - name: "Four BETWEEN answers"
    run: cat /home/learner/lab/functions-and-operators/ranges/between.txt
    expect: "t|f|t|null"
  - name: "The inclusive end loses a day"
    run: cat /home/learner/lab/functions-and-operators/ranges/window.txt
    expect: "2|3"
  - name: "A null in the list takes every row"
    run: cat /home/learner/lab/functions-and-operators/ranges/notin.txt
    expect: "2|0"
solution: |
  cd /home/learner/lab/functions-and-operators/ranges
  psql -tA -F '|' -c "select 5 between 1 and 5, 5 between 5 and 1, 5 between symmetric 10 and 1, coalesce((5 between 1 and null)::text, 'null')" > between.txt
  psql -q -c "drop table if exists events" -c "create table events (id int, at timestamptz)" -c "insert into events values (1, '2026-03-01 00:00+00'), (2, '2026-03-31 00:00+00'), (3, '2026-03-31 18:00+00')"
  psql -tA -F '|' -c "select (select count(*) from events where at between timestamptz '2026-03-01' and timestamptz '2026-03-31'), (select count(*) from events where at >= timestamptz '2026-03-01' and at < timestamptz '2026-04-01')" > window.txt
  psql -tA -F '|' -c "select (select count(*) from events where id not in (2)), (select count(*) from events where id not in (2, null::int))" > notin.txt
```
