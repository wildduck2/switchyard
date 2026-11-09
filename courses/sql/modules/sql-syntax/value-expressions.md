---
id: value-expressions
title: Value expressions
summary: "Everything that can stand where a value is expected, and how the parser puts it together: the eight shapes an expression can take, the precedence rules that surprise people, why a comparison cannot be chained, what a null does to an expression around it, and how to find the one broken piece of a long expression in an error message."
minutes: 35
objectives:
  - Name the shapes a value expression can take, and write one of each
  - Predict the result of an expression with mixed operators, and parenthesise it to say what you meant
  - Say why chained comparisons are refused, and what to write instead
  - Keep a null from quietly emptying an expression
  - Use CASE for a calculation that must not be attempted on every row
  - Read the caret in an error message back to the piece of the expression that failed
sources:
  - title: "PostgreSQL value expressions"
    url: https://www.postgresql.org/docs/18/sql-expressions.html
  - title: "PostgreSQL operator precedence"
    url: https://www.postgresql.org/docs/18/sql-syntax-lexical.html#SQL-PRECEDENCE
  - title: "PostgreSQL conditional expressions"
    url: https://www.postgresql.org/docs/18/functions-conditional.html
  - title: "SQLite operators and expressions"
    url: https://sqlite.org/lang_expr.html
resources:
  - title: "PostgreSQL comparison functions and operators"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
    kind: reference
    note: "BETWEEN, IN, IS DISTINCT FROM and the row comparisons, in one page. The table of what is null-safe and what is not is the part to remember."
  - title: "MySQL operator precedence"
    url: https://dev.mysql.com/doc/refman/8.4/en/operator-precedence.html
    kind: reference
    note: "Worth a look next to PostgreSQL's, because the two differ, and because this is the page that explains why two pipe characters mean OR there."
---

## A table to point at

Expressions are easier to read against real rows, so make four. Everything in this lesson happens in your own `learner` database, which the sandbox gives you clean at the start of every lesson:

```console runnable
$ psql -c "CREATE TABLE readings (id int PRIMARY KEY, label text NOT NULL, n int, taken date NOT NULL)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO readings VALUES (1, 'north', 4, '2026-01-02'), (2, 'south', 9, '2026-01-05'), (3, 'east', NULL, '2026-02-11'), (4, 'west', 16, '2026-03-01')"
INSERT 0 4
```

The null in the third row is deliberate, and it is what the section on nulls below is pointed at.

## Where a value is expected, an expression is allowed

A value expression is anything that computes to one value. The select list is full of them, so is a `WHERE` clause, so is the right side of an assignment in an `UPDATE`, and so are the arguments of a function. The grammar does not have a separate idea of "a column" and "a calculation"; both are expressions, which is why a column can be replaced by a calculation anywhere without the statement changing shape.

There are eight shapes, and four of them fit in one statement:

```console runnable
$ psql -c "SELECT upper(label) AS fn, length(label) AS fn2, (ARRAY[10, 20, 30])[2] AS subscript, (ROW(1, 'x'::text)).f2 AS field FROM readings WHERE id = 1"
  fn   | fn2 | subscript | field 
-------+-----+-----------+-------
 NORTH |   5 |        20 | x
(1 row)
```

A **function call**, twice; a **subscript** on an array; and a **field selection** from a row, which needs the parentheses because `ROW(...).f2` would otherwise be read as a function called on something. The other four are a **constant**, which the last lesson covered, a **column reference**, an **operator invocation**, and a **scalar subquery**, which has a section of its own below. A cast is a ninth if you count it separately, and the forms it takes were in the last lesson too.

Everything in this lesson applies to all of them, because the parser builds them all the same way.

## Precedence, and the three places it surprises

Operators bind in a fixed order, the way they do in arithmetic. Multiplication before addition, parentheses over everything:

```console runnable
$ psql -c 'SELECT 2 + 3 * 4 AS a, (2 + 3) * 4 AS b, 2 ^ 3 ^ 2 AS c, -2 ^ 2 AS d'
 a  | b  | c  | d 
----+----+----+---
 14 | 20 | 64 | 4
(1 row)
```

The first two hold no surprises. The third and fourth are worth staring at.

`2 ^ 3 ^ 2` is 64, not 512. In mathematics exponentiation is right associative, so the convention would be `2 ^ (3 ^ 2)`; in PostgreSQL it is left associative, so it is `(2 ^ 3) ^ 2`.

`-2 ^ 2` is 4, not -4. The unary minus bound to the 2 before the exponentiation, so the expression is `(-2) ^ 2`.

Neither of these is a bug, and neither is worth memorising. The useful habit is the one they argue for: when an expression mixes operators of different kinds, write the parentheses. Division shows why in a case that comes up in real statements:

```console runnable
$ psql -c 'SELECT 100 / 10 / 2 AS left_assoc, 100 / (10 / 2) AS parenthesised'
 left_assoc | parenthesised 
------------+---------------
          5 |            20
(1 row)
```

Same characters, two answers that differ by a factor of four. The logical operators have a precedence of their own, and `AND` binds tighter than `OR` just as multiplication binds tighter than addition:

```console runnable
$ psql -c 'SELECT true OR false AND false AS a, (true OR false) AND false AS b, NOT false AND false AS c'
 a | b | c 
---+---+---
 t | f | f
(1 row)
```

The first is true because it means `true OR (false AND false)`. The second, parenthesised the other way, is false. This is the single most expensive precedence rule in SQL, because it appears in `WHERE` clauses: `WHERE active AND region = 'north' OR region = 'south'` is not what almost anybody who writes it means. Parenthesise every mixed `AND` and `OR`, without exception, and the question of what it means stops being a question.

## Comparisons do not chain

A comparison produces a boolean, so `1 < 2 < 3` ought to mean comparing `true` with `3`. PostgreSQL does not even get that far:

```console runnable
$ psql -c 'SELECT 1 < 2 < 3'
ERROR:  syntax error at or near "<"
LINE 1: SELECT 1 < 2 < 3
                     ^
```

The comparison operators are non-associative in the grammar, so two of them in a row is a syntax error, caught before any types are considered. That refusal is a kindness: there are three ways to say what the expression was reaching for, and all of them are clearer.

```console runnable
$ psql -c 'SELECT 4 BETWEEN 1 AND 9 AS between_, 4 IN (1, 4, 9) AS in_, 4 = ANY (ARRAY[1, 4, 9]) AS any_'
 between_ | in_ | any_ 
----------+-----+------
 t        | t   | t
(1 row)
```

`BETWEEN a AND b` is inclusive at both ends and is shorthand for two comparisons. `IN` is a list membership test. `= ANY (array)` is the same test written against an array, which is the form that takes a parameter from an application cleanly, and the module on [[filtering-in-depth]] is where all three are pulled apart.

Keep the refusal in mind when you move a query to another engine, because the other two do not refuse. SQLite and MySQL both evaluate the chain left to right, comparing a boolean with a number, and both answer 1:

```console runnable
$ sqlite3 ":memory:" "SELECT 1 < 2 < 3"
1
```

```console runnable
$ mysql -N -B -e "SELECT 1 < 2 < 3"
1
```

So an expression PostgreSQL rejects outright is accepted silently elsewhere, with an answer that is true for the wrong reason: `1 < 2` is 1, and `1 < 3` is 1. Change the numbers to `3 < 2 < 1` and those engines say 1 as well, because `3 < 2` is 0 and `0 < 1` is 1.

## What a null does to the expression around it

A null in an expression usually makes the whole expression null, including a comparison, which is why there is a dedicated test for it:

```console runnable
$ psql -c 'SELECT n, n IS NULL AS is_null, n = NULL AS equals_null FROM readings ORDER BY id'
 n  | is_null | equals_null 
----+---------+-------------
  4 | f       | 
  9 | f       | 
    | t       | 
 16 | f       | 
(4 rows)
```

`n = NULL` is null for every row, including the one where `n` is null, and psql prints a null as nothing at all. `IS NULL` is not a comparison but a test, so it answers true or false.

When you want a comparison that treats two nulls as equal, there is an operator for that too:

```console runnable
$ psql -c 'SELECT n, n IS DISTINCT FROM 9 AS distinct_from_9 FROM readings ORDER BY id'
 n  | distinct_from_9 
----+-----------------
  4 | t
  9 | f
    | t
 16 | t
(4 rows)
```

`IS DISTINCT FROM` answers true or false and never null, which makes it the operator to reach for when a column may be null and you need a plain yes or no.

Four pieces of syntax exist to handle nulls inside a calculation, and they look like functions but are part of the grammar:

```console runnable
$ psql -c 'SELECT coalesce(n, -1) AS c, nullif(n, 9) AS nn, greatest(n, 5) AS g, least(n, 5) AS l FROM readings ORDER BY id'
 c  | nn | g  | l 
----+----+----+---
  4 |  4 |  5 | 4
  9 |    |  9 | 5
 -1 |    |  5 | 5
 16 | 16 | 16 | 5
(4 rows)
```

`coalesce` returns its first argument that is not null. `nullif(a, b)` returns null when the two are equal, which is how the second row lost its 9. `greatest` and `least` pick the largest and smallest of their arguments, and, unlike almost everything else here, they **ignore** nulls rather than being poisoned by them: the third row, whose `n` is null, still has a greatest of 5.

## CASE, and what the engine is allowed to evaluate

`CASE` is the expression form of a conditional, and it is the only one whose evaluation order is guaranteed:

```console runnable
$ psql -c "SELECT id, n, CASE WHEN n IS NULL THEN 'missing' WHEN n > 10 THEN 'high' ELSE 'low' END AS band FROM readings ORDER BY id"
 id | n  |  band   
----+----+---------
  1 |  4 | low
  2 |  9 | low
  3 |    | missing
  4 | 16 | high
(4 rows)
```

The branches are tested in order and only the chosen one is evaluated, which is what makes this work:

```console runnable
$ psql -c 'SELECT CASE WHEN true THEN 1 ELSE 1 / 0 END AS guarded'
 guarded 
---------
       1
(1 row)
```

Outside a `CASE`, the order is not promised. This looks like short-circuit evaluation and happens to behave like it here:

```console runnable
$ psql -c 'SELECT true OR 1 / 0 = 1 AS or_result'
 or_result 
-----------
 t
(1 row)
```

But the manual is explicit that the order of evaluation of the parts of an expression is undefined, and the planner is allowed to reorder a `WHERE` clause however it likes. So a filter that protects a calculation only by standing to its left is a bet rather than a guarantee:

```console runnable
$ psql -c "SELECT id FROM readings WHERE n IS NOT NULL AND 100 / n > 5 ORDER BY id"
 id 
----
  1
  2
  4
(3 rows)
```

That returned rows rather than a division error, and it will keep doing so until a plan change or an index makes the server evaluate the division first. If a calculation would fail on some rows, guard it inside a `CASE` instead of relying on the order of a conjunction, and the question of what the planner does stops mattering.

## A subquery used as a value

A `SELECT` in parentheses is an expression if it returns one row and one column:

```console runnable
$ psql -c 'SELECT (SELECT max(n) FROM readings) AS biggest, (SELECT count(*) FROM readings) AS rows_'
 biggest | rows_ 
---------+-------
      16 |     4
(1 row)
```

Such a scalar subquery can go wherever a value can, including beside the columns of every row, where it is computed once and repeated:

```console runnable
$ psql -c "SELECT id, n, (SELECT round(avg(n), 2) FROM readings) AS mean FROM readings WHERE n IS NOT NULL ORDER BY id"
 id | n  | mean 
----+----+------
  1 |  4 | 9.67
  2 |  9 | 9.67
  4 | 16 | 9.67
(3 rows)
```

If it returns more than one row, the failure arrives while the statement is running rather than while it is being parsed, which is a distinction worth noticing: nothing about the text is wrong, so the error can wait until the data disagrees.

```console runnable
$ psql -c '\set VERBOSITY verbose' -c 'SELECT (SELECT n FROM readings)'
ERROR:  21000: more than one row returned by a subquery used as an expression
LOCATION:  ExecSetParamPlan, nodeSubplan.c:1164
```

Class 21 is `cardinality_violation`, and a subquery that returns one row today and two next week is exactly how this reaches production. The module on [[subqueries-ctes-and-sets]] covers the forms that accept many rows.

## Types travel through an expression

Every expression has a type, worked out from the bottom up, and `pg_typeof` will show it:

```console runnable
$ psql -c "SELECT pg_typeof(n * 2) AS a, pg_typeof(n / 2.0) AS b, pg_typeof(taken) AS c, pg_typeof(taken + 1) AS d, pg_typeof(now() - taken) AS e FROM readings WHERE id = 1"
    a    |    b    |  c   |  d   |    e     
---------+---------+------+------+----------
 integer | numeric | date | date | interval
(1 row)
```

An integer times an integer is an integer; divided by a decimal it is numeric. A date plus an integer is a date, a number of days later. A timestamp minus a date is an interval. Date arithmetic falls out of the types rather than from any special syntax:

```console runnable
$ psql -c "SELECT taken, taken + 30 AS plus_30, taken - date '2026-01-01' AS days_in FROM readings ORDER BY id"
   taken    |  plus_30   | days_in 
------------+------------+---------
 2026-01-02 | 2026-02-01 |       1
 2026-01-05 | 2026-02-04 |       4
 2026-02-11 | 2026-03-13 |      41
 2026-03-01 | 2026-03-31 |      59
(4 rows)
```

When there is no operator for the types you have brought together, the error says so and names both:

```console runnable
$ psql -c "SELECT 'abc'::text + 1"
ERROR:  operator does not exist: text + integer
LINE 1: SELECT 'abc'::text + 1
                           ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

The same expression without the cast fails differently, and the difference explains something about how literals work:

```console runnable
$ psql -c "SELECT 'abc' + 1"
ERROR:  invalid input syntax for type integer: "abc"
LINE 1: SELECT 'abc' + 1
               ^
```

An unadorned string constant has no type yet; the parser calls it `unknown` and lets the operator decide. Here the only `+` with an integer on the right takes an integer on the left, so the literal was asked to become an integer, and failed at that. Giving it a type with `::text` moved the failure one step earlier, to finding an operator at all. The module on [[type-conversion]] is built on this distinction.

## Finding the broken piece

A long expression that fails gets the same three lines as any other error, and the caret is the whole point of them:

```console runnable
$ psql -c "SELECT id, label, n * 2 + nosuch FROM readings"
ERROR:  column "nosuch" does not exist
LINE 1: SELECT id, label, n * 2 + nosuch FROM readings
                                  ^
```

The caret is on `nosuch`, not at the start of the select list and not on the `+`. For an error about meaning, the caret marks the offending token exactly; for a syntax error it marks where the parse stopped, which is usually one token past the mistake. That pair of rules is enough to find the problem in an expression of any length, and it is worth checking against the two errors earlier in this lesson, where the caret landed on the second `<` and on the `+`.

One more difference between the engines is worth knowing before you move an expression. In MySQL, two pipe characters are not concatenation but logical OR, unless the server has been told otherwise:

```console runnable
$ mysql -N -B -e "SELECT 'n is ' || 4"
1
```

```console runnable
$ psql -c "SELECT 'n is ' || 4 AS joined, pg_typeof('n is ' || 4) AS t"
 joined |  t   
--------+------
 n is 4 | text
(1 row)
```

PostgreSQL concatenated and gave back text. MySQL read the pipes as OR, coerced both sides to numbers, and answered 1 because the 4 is true. SQLite concatenates, like PostgreSQL. `CONCAT(a, b)` is the function all three agree on.

```quiz
id: expr-and-or-precedence
question: "`WHERE active AND region = 'north' OR region = 'south'` returns rows that are not active. Why?"
options:
  - text: "`AND` binds tighter than `OR`, so the condition means `(active AND north) OR south`"
    correct: true
    why: Any southern row satisfies the second half on its own, whatever its active flag says.
  - text: "`OR` is evaluated first because it is written last"
    why: Position on the line does not decide precedence; the operators' ranks do.
  - text: The two comparisons on `region` are combined before the `AND` is applied
    why: That would be the parenthesised form, which is not what was written.
  - text: A null in `active` makes the whole condition true
    why: A null would make that part unknown, and `WHERE` keeps only true, so it cannot add rows this way.
explain: This is the most expensive precedence rule in SQL, and the fix is mechanical. Parenthesise every clause that mixes `AND` with `OR`, every time, and never look it up again.
```

```quiz
id: expr-chained-comparison
question: A query written for SQLite contains `WHERE 1 < n < 10` and is moved to PostgreSQL. What happens?
options:
  - text: PostgreSQL refuses it as a syntax error, having been given two non-associative operators in a row
    correct: true
    why: The grammar does not allow a comparison to chain, so the problem is caught before types are considered.
  - text: It works the same way in both
    why: SQLite compares left to right and gets a boolean against a number; PostgreSQL will not parse it at all.
  - text: PostgreSQL returns the same rows but more slowly
    why: It returns no rows, because the statement does not run.
  - text: PostgreSQL treats it as `BETWEEN`
    why: Nothing rewrites it for you; `BETWEEN 2 AND 9` is what you would have to write.
explain: The engine that refuses is doing you a favour. In SQLite the chain parses and answers a different question from the one the author had in mind, and nothing reports it.
```

```quiz
id: expr-case-guard
question: Which expression is guaranteed not to attempt a division by zero?
options:
  - text: "`CASE WHEN n = 0 THEN NULL ELSE 100 / n END`"
    correct: true
    why: CASE evaluates its branches in order and only the chosen one, which is the single evaluation-order guarantee the manual makes.
  - text: "`WHERE n <> 0 AND 100 / n > 5`"
    why: It usually works, but the planner may evaluate the parts of a conjunction in any order, so it is a bet rather than a guarantee.
  - text: "`n <> 0 OR 100 / n > 5`"
    why: Same problem, and the wrong way round as well.
  - text: "`100 / nullif(n, 0) > 5`"
    why: This one genuinely avoids the error, but by making the result null rather than by controlling evaluation order; as a guard it works, as an answer to the question asked it is not the guaranteed-order form.
explain: Only CASE promises an order. Everywhere else, assume the server may compute any part of an expression it likes, in any order, including parts whose rows a filter would have removed.
```

```mistakes
- **Mixing `AND` and `OR` without parentheses.** The condition means something, and it is rarely what you meant. This single habit prevents more wrong result sets than any other in the language.
- **Writing `= NULL`.** It is null, not false, for every row including the null ones, so the filter returns nothing and reports no error. `IS NULL` is the test; `IS DISTINCT FROM` is the comparison that never answers null.
- **Trusting the order of a conjunction to protect a calculation.** `n <> 0 AND 100 / n > 1` works until the plan changes. Put the guard in a `CASE` or use `nullif`.
- **Assuming a scalar subquery will stay scalar.** One row today, two after somebody inserts, and the statement fails at run time with a cardinality violation. If more than one row is possible, say so with `LIMIT 1` and an `ORDER BY`, or use a form that accepts a set.
- **Porting an expression with two pipe characters into MySQL.** There they mean OR by default, so a concatenation becomes a boolean and no error is raised. `CONCAT` is the portable spelling.
```

## Practice

```task
id: expr-parenthesise-six
title: Say what you meant, in parentheses
goal: |
  The button below empties the working folder.

  Write a file called `rewrite.sql` in `/home/learner/lab/sql-syntax/expressions` holding one statement that returns six columns, in this order, each the **fully parenthesised** equivalent of one of these expressions, so that the parentheses say explicitly what the precedence rules say implicitly:

  1. `2 + 3 * 4`
  2. `2 ^ 3 ^ 2`
  3. `-2 ^ 2`
  4. `100 / 10 / 2`
  5. `true OR false AND false`
  6. `NOT false AND false`

  Your six columns must give the same six values the originals give. Then write those values to `values.txt`, as one line of six values separated by pipes, by running your file.
folder: /home/learner/lab/sql-syntax/expressions
setup: |
  mkdir -p /home/learner/lab/sql-syntax/expressions
  rm -f /home/learner/lab/sql-syntax/expressions/rewrite.sql /home/learner/lab/sql-syntax/expressions/values.txt
hints:
  - 'Run the originals first, so that you know the six answers before you start moving brackets.'
  - 'Two of the six are not what the mathematical conventions would predict; the lesson says which and why.'
  - '`psql -tAf rewrite.sql` prints the row as pipe-separated bare values, which is what `values.txt` should hold.'
checks:
  - name: The file is there and every expression in it is parenthesised
    run: cd /home/learner/lab/sql-syntax/expressions && test -s rewrite.sql && test "$(tr -cd '()' < rewrite.sql | wc -c | tr -d ' ')" -ge 12 && echo parenthesised
    expect: parenthesised
  - name: The six values are the six the originals give
    run: cd /home/learner/lab/sql-syntax/expressions && test "$(psql -tAf rewrite.sql)" = "$(psql -tAc 'SELECT 2 + 3 * 4, 2 ^ 3 ^ 2, -2 ^ 2, 100 / 10 / 2, true OR false AND false, NOT false AND false')" && psql -tAf rewrite.sql
    expect: "14|64|4|5|t|f"
  - name: The values file is the file's own output
    run: cd /home/learner/lab/sql-syntax/expressions && test "$(cat values.txt)" = "$(psql -tAf rewrite.sql)" && cat values.txt
    expect: "14|64|4|5|t|f"
solution: |
  mkdir -p ~/lab/sql-syntax/expressions
  cd ~/lab/sql-syntax/expressions
  psql -c 'SELECT 2 + 3 * 4, 2 ^ 3 ^ 2, -2 ^ 2, 100 / 10 / 2, true OR false AND false, NOT false AND false'
  printf 'SELECT (2 + (3 * 4)),\n       ((2 ^ 3) ^ 2),\n       ((-2) ^ 2),\n       ((100 / 10) / 2),\n       (true OR (false AND false)),\n       ((NOT false) AND false);\n' > rewrite.sql
  cat rewrite.sql
  psql -tAf rewrite.sql > values.txt
  cat values.txt
```

```task
id: expr-guarded-division
title: A calculation that must not be attempted on every row
goal: |
  The button below creates a table called `meters` in your `learner` database with four rows, one of whose `n` is null and one of whose `n` is zero, and empties the working folder.

  Write a file called `rate.sql` in `/home/learner/lab/sql-syntax/guarded` holding one statement that returns, for every row in id order, two columns: the `id`, and a text value that is

  - `missing` when `n` is null,
  - `zero` when `n` is zero,
  - and otherwise `100 / n` as text, using integer division.

  It must not raise an error on any row, and it must not simply filter the awkward rows out: all four ids have to appear.

  Then write to `banded.txt` the output of running the file, and to `distinct.txt` the number of rows whose `n` is distinct from zero.
folder: /home/learner/lab/sql-syntax/guarded
setup: |
  @include shared/meters-table.sh
hints:
  - 'Only `CASE` promises that an untaken branch is never evaluated, and its branches are tested in the order you write them.'
  - 'The null test has to come first, because `n = 0` is null rather than false when `n` is null.'
  - '`IS DISTINCT FROM` answers true or false even when one side is null, which is what the count needs.'
checks:
  - name: All four rows come back, with the bands the data calls for
    run: cd /home/learner/lab/sql-syntax/guarded && test "$(psql -tAf rate.sql)" = "$(psql -tAc "SELECT id, CASE WHEN n IS NULL THEN 'missing' WHEN n = 0 THEN 'zero' ELSE (100 / n)::text END FROM meters ORDER BY id")" && psql -tAf rate.sql
    expect: |
      1|25
      2|missing
      3|zero
      4|6
  - name: The statement is one statement, and guards with CASE rather than filtering
    run: cd /home/learner/lab/sql-syntax/guarded && test "$(grep -c ';' rate.sql)" -le 1 && grep -qi 'case' rate.sql && test "$(psql -tAf rate.sql | grep -c .)" = 4 && echo guarded
    expect: guarded
  - name: The banded file is the file's own output
    run: cd /home/learner/lab/sql-syntax/guarded && test -s banded.txt && test -s rate.sql && test "$(cat banded.txt)" = "$(psql -tAf rate.sql)" && echo same
    expect: same
  - name: The count of rows distinct from zero is the one the table reports now
    run: cd /home/learner/lab/sql-syntax/guarded && test "$(cat distinct.txt)" = "$(psql -tAc 'SELECT count(*) FROM meters WHERE n IS DISTINCT FROM 0')" && cat distinct.txt
    expect: "3"
solution: |
  cd ~/lab/sql-syntax/guarded
  printf "SELECT id,\n       CASE WHEN n IS NULL THEN 'missing'\n            WHEN n = 0 THEN 'zero'\n            ELSE (100 / n)::text\n       END\n  FROM meters\n ORDER BY id;\n" > rate.sql
  cat rate.sql
  psql -tAf rate.sql > banded.txt
  cat banded.txt
  psql -tAc 'SELECT count(*) FROM meters WHERE n IS DISTINCT FROM 0' > distinct.txt
  cat distinct.txt
```

```task
id: expr-chain-three-engines
title: One chained comparison, three verdicts
goal: |
  Work in `/home/learner/lab/sql-syntax/chain`. Ask each engine what it makes of `1 < 2 < 3`, and of a concatenation written with two pipe characters, and record the answers as bare values:

  - `pg-code.txt`: the five-character SQLSTATE PostgreSQL raises for the chained comparison.
  - `sqlite.txt`: what SQLite answers for it.
  - `mysql.txt`: what MySQL answers for it.
  - `pg-concat.txt`: what PostgreSQL answers for `'n is ' || 4`.
  - `mysql-concat.txt`: what MySQL answers for the same expression.
folder: /home/learner/lab/sql-syntax/chain
setup: |
  mkdir -p /home/learner/lab/sql-syntax/chain
  rm -f /home/learner/lab/sql-syntax/chain/*.txt
hints:
  - 'A syntax error has a SQLSTATE like any other error; `\set VERBOSITY verbose` puts it in front of the message.'
  - '`sqlite3 ":memory:"` and `mysql -N -B -e` both print one bare value and nothing else.'
  - 'Four of the five answers are a single character or digit; one of them is not, and it is the one PostgreSQL gets right.'
checks:
  - name: PostgreSQL's code is the one it raises now
    run: cd /home/learner/lab/sql-syntax/chain && test "$(cat pg-code.txt)" = "$(psql -c '\set VERBOSITY verbose' -c 'SELECT 1 < 2 < 3' 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p')" && cat pg-code.txt
    expect: "42601"
  - name: The other two engines answered the chain instead of refusing it
    run: cd /home/learner/lab/sql-syntax/chain && test "$(cat sqlite.txt)" = "$(sqlite3 ":memory:" 'SELECT 1 < 2 < 3')" && test "$(cat mysql.txt)" = "$(mysql -N -B -e 'SELECT 1 < 2 < 3')" && cat sqlite.txt mysql.txt
    expect: |
      1
      1
  - name: The two pipe characters mean different things in the two engines
    run: cd /home/learner/lab/sql-syntax/chain && test "$(cat pg-concat.txt)" = "$(psql -tAc "SELECT 'n is ' || 4")" && test "$(cat mysql-concat.txt)" = "$(mysql -N -B -e "SELECT 'n is ' || 4")" && cat pg-concat.txt mysql-concat.txt
    expect: |
      n is 4
      1
solution: |
  mkdir -p ~/lab/sql-syntax/chain
  cd ~/lab/sql-syntax/chain
  psql -c '\set VERBOSITY verbose' -c 'SELECT 1 < 2 < 3' 2>&1 | sed -n 's/^ERROR[^0-9]*\([0-9A-Z][0-9A-Z]*\):.*/\1/p' > pg-code.txt
  sqlite3 ":memory:" 'SELECT 1 < 2 < 3' > sqlite.txt
  mysql -N -B -e 'SELECT 1 < 2 < 3' > mysql.txt
  psql -tAc "SELECT 'n is ' || 4" > pg-concat.txt
  mysql -N -B -e "SELECT 'n is ' || 4" > mysql-concat.txt
  cat pg-code.txt sqlite.txt mysql.txt pg-concat.txt mysql-concat.txt
```
