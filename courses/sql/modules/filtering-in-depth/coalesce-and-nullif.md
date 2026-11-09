---
id: coalesce-and-nullif
title: COALESCE and NULLIF
summary: "COALESCE picks the first value that is there, NULLIF turns one value into a missing one, and GREATEST and LEAST ignore the missing ones in a way the standard does not ask for. Which of them stop evaluating early, what a planner does to the ones that do not, and what wrapping a column in a function costs an index."
minutes: 30
objectives:
  - Replace a missing value with COALESCE, and say how its result type is chosen
  - Create a missing value with NULLIF, and use it to make a division safe
  - Combine the two for the empty-string case that real data always has
  - Predict what GREATEST and LEAST do with a missing value, here and elsewhere
  - Explain what COALESCE on a column does to an index, and the index that fixes it
sources:
  - title: "PostgreSQL conditional expressions"
    url: https://www.postgresql.org/docs/18/functions-conditional.html
  - title: "PostgreSQL string functions and operators"
    url: https://www.postgresql.org/docs/18/functions-string.html
  - title: "PostgreSQL indexes on expressions"
    url: https://www.postgresql.org/docs/18/indexes-expressional.html
resources:
  - title: "PostgreSQL type conversion, UNION, CASE and related constructs"
    url: https://www.postgresql.org/docs/18/typeconv-union-case.html
    kind: reference
    note: "The rules that give COALESCE its single result type, which are the same ones CASE uses and the reason a stray quoted literal changes the error you get."
  - title: "MySQL comparison functions, IFNULL and COALESCE"
    url: https://dev.mysql.com/doc/refman/8.4/en/comparison-operators.html
    kind: docs
    note: "The two-argument IFNULL that other engines offer, and the GREATEST that returns null as soon as one argument is null, which is the difference at the end of this lesson."
---

## A table with every kind of hole in it

```console runnable
$ psql -c "CREATE TABLE people (id int PRIMARY KEY, nick text, name text, phone text, bonus numeric, target numeric)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO people VALUES (1,'ana','Ana Benali','0612',100,80),(2,NULL,'Ben Cherkaoui','',NULL,50),(3,'   ','Cid Dahbi',NULL,20,NULL),(4,NULL,NULL,'0613',NULL,NULL)"
INSERT 0 4
```

Four people. One has everything, one has an empty string where a phone should be, one has a nickname made of spaces, and one has almost nothing. Real data looks like this, and the three constructs in this lesson exist because of it.

## COALESCE returns the first value that is there

```console runnable
$ psql -tAc "SELECT id, coalesce(nick, name, 'unknown') FROM people ORDER BY id"
1|ana
2|Ben Cherkaoui
3|   
4|unknown
```

It takes any number of arguments and returns the first one that is not null, or null when they all are:

```console runnable
$ psql -tAc "SELECT coalesce(NULL, NULL, 3), pg_typeof(coalesce(NULL::int, 2.5)), coalesce(NULL, NULL)"
3|numeric|
```

Look at row 3 above, though. Its nickname is three spaces, which is a value, so COALESCE kept it. That is the whole difference between a missing value and a worthless one, and the second half of this lesson is about turning the second into the first.

The result type is resolved across every argument, exactly as in a CASE, so a literal with no type of its own is read as the type the others settled on:

```console runnable
$ psql -tAc "SELECT coalesce(1, '2')"
1
```

```console runnable
$ psql -c "SELECT coalesce(1, 'x')"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: SELECT coalesce(1, 'x')
                           ^
```

Nothing in that message mentions COALESCE either. When the arguments are not obviously the same type, cast them.

## It stops early, except when the planner gets there first

COALESCE evaluates only as many arguments as it needs. With a constant first argument, nothing after it is even looked at:

```console runnable
$ psql -tAc "SELECT coalesce(1, 1/0)"
1
```

Now put a column first, so the first argument is not a constant any more:

```console runnable
$ psql -c "SELECT id, coalesce(bonus, 1/0) FROM people WHERE bonus IS NOT NULL ORDER BY id"
ERROR:  division by zero
```

Every row in that query has a bonus, so the second argument would never have been needed. The error came from the planner, which simplified the constant `1/0` while it was preparing the statement. The rule that explains both results is that the planner folds the arguments from left to right and stops as soon as one of them is a constant that is not null. A column is not a constant, so it keeps going, and folding the division is what raises.

A subquery is never folded, so this is the shape that really does stay unevaluated:

```console runnable
$ psql -tAc "SELECT coalesce(1, (SELECT 1/0))"
1
```

The practical rule is the same as for CASE. Short-circuiting is a performance property, not a guarantee of safety, so an operation that must not happen belongs outside the expression.

## NULLIF makes a value missing

`nullif(a, b)` returns null when the two are equal and `a` otherwise:

```console runnable
$ psql -tAc "SELECT nullif('', ''), nullif('a', ''), nullif(0, 0), nullif(NULL, 1), nullif(1, NULL)"
|a|||1
```

Five results, of which three are empty. The last two are worth reading twice. `nullif(NULL, 1)` is null because the first argument already was, and `nullif(1, NULL)` is 1 because the comparison is unknown rather than true, so the value is returned unchanged. Like the simple CASE it is built on, NULLIF compares with equality and can never fire on a missing value.

Its best use is making a division safe without a branch:

```console runnable
$ psql -tAc "SELECT id, bonus, target, round(bonus / nullif(target, 0), 2) FROM people ORDER BY id"
1|100|80|1.25
2||50|
3|20||
4|||
```

Add a row whose target really is zero:

```console runnable
$ psql -c "INSERT INTO people VALUES (5,'eve','Eve',NULL,10,0)"
INSERT 0 1
```

```console runnable
$ psql -tAc "SELECT id, bonus / nullif(target, 0) FROM people WHERE id = 5"
5|
```

```console runnable
$ psql -c "SELECT bonus / target FROM people WHERE id = 5"
ERROR:  division by zero
```

A null result instead of an error, in one word, with no branch and no guard. This is the idiom to know: divide by `nullif(d, 0)` and decide separately, with a COALESCE, what the missing answer should look like.

## The two together, for the data you actually get

Row 2 has an empty string for a phone and row 3 has spaces for a nickname. Neither is null, so COALESCE alone does nothing for them. Trim, turn the empty result into a null, and only then fall back:

```console runnable
$ psql -tAc "SELECT id, coalesce(nullif(btrim(coalesce(nick, '')), ''), name, 'unknown') FROM people ORDER BY id"
1|ana
2|Ben Cherkaoui
3|Cid Dahbi
4|unknown
5|eve
```

Row 3 now falls through to the name. Read the expression from the inside out. The inner COALESCE turns a missing nickname into an empty string so that `btrim` has something to work on, `btrim` removes the spaces, `nullif` turns the empty result back into a missing value, and the outer COALESCE then does its job. It is a mouthful, and it is the standard answer to text that arrived from a form.

The real fix is upstream, in a check constraint that refuses an empty string, which [[constraints]] covers. Until then, this expression belongs in a view so that it is written once.

## GREATEST and LEAST skip the missing ones

```console runnable
$ psql -tAc "SELECT greatest(1, NULL, 3), least(1, NULL, 3), greatest(NULL::int, NULL), least('a','b')"
3|1||a
```

They take any number of arguments and compare across them, which makes them the row-wise counterparts of the `max` and `min` aggregates. A missing argument is ignored, and the result is null only when every argument is. That is convenient and it is **not** what the standard says, which is that a null anywhere makes the result null, and it is not what MySQL does either. Code that moves between engines should wrap each argument in a COALESCE and stop depending on the difference.

## Concatenation has its own version of this

```console runnable
$ psql -tAc "SELECT 'a' || NULL AS pipe, concat('a', NULL) AS concat_fn, concat_ws('-', 'a', NULL, 'b') AS ws, length(concat(NULL))"
|a|a-b|0
```

The operator propagates the missing value and swallows the whole string, which is how a report ends up with blank lines in it. The `concat` function ignores nulls, and `concat_ws` ignores them along with the separator they would have needed. Those two are not the same as `||` with a COALESCE around every argument, because they cannot tell an absent value from an empty one, but for building a label they are the shorter answer.

## COALESCE over an aggregate, and the empty group

```console runnable
$ psql -tAc "SELECT sum(bonus), coalesce(sum(bonus), 0) FROM people WHERE id > 100"
|0
```

`sum` over no rows is null, not zero, which surprises every reporting query that has ever been written. Wrapping the aggregate rather than the column is the fix, and wrapping the column instead would be wrong, since `sum(coalesce(bonus, 0))` over no rows is still null.

## What it costs an index

Five thousand rows, one in a hundred of them missing, with an ordinary index:

```console runnable
$ psql -c "CREATE TABLE nums (id serial PRIMARY KEY, v int)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO nums (v) SELECT CASE WHEN g % 100 = 0 THEN NULL ELSE g END FROM generate_series(1,5000) g"
INSERT 0 5000
```

```console runnable
$ psql -c "CREATE INDEX nums_v_idx ON nums (v)"
CREATE INDEX
```

```console runnable
$ psql -c "ANALYZE nums"
ANALYZE
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM nums WHERE v = 42"
             QUERY PLAN              
-------------------------------------
 Index Scan using nums_v_idx on nums
   Index Cond: (v = 42)
(2 rows)
```

Wrap the column and the index is unusable, because the index holds `v` and the query asks about something computed from it:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM nums WHERE coalesce(v, 0) = 42"
           QUERY PLAN            
---------------------------------
 Seq Scan on nums
   Filter: (COALESCE(v, 0) = 42)
(2 rows)
```

This is the most expensive habit in this lesson. `coalesce(col, 0) = 42` reads as the careful version of `col = 42`, and it turns an index scan into a scan of the whole table. When the comparison cannot be rewritten to leave the column alone, index the expression itself:

```console runnable
$ psql -c "CREATE INDEX nums_v_co ON nums (coalesce(v, 0))"
CREATE INDEX
```

```console runnable
$ psql -c "ANALYZE nums"
ANALYZE
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM nums WHERE coalesce(v, 0) = 42"
             QUERY PLAN              
-------------------------------------
 Index Scan using nums_v_co on nums
   Index Cond: (COALESCE(v, 0) = 42)
(2 rows)
```

The expression in the index has to match the one in the query, character for character as the parser sees it, or the index is ignored again. [[indexes]] has the rest of this story, including why an index on an expression needs its own statistics.

The same caution applies to sorting, where a COALESCE is the usual way to put the missing rows somewhere specific:

```console runnable
$ psql -tAc "SELECT id, coalesce(bonus, 0) FROM people ORDER BY coalesce(bonus, 0) DESC, id"
1|100
3|20
5|10
2|0
4|0
```

`ORDER BY bonus DESC NULLS LAST` says the same thing without computing anything, and an index can serve it.

## The other two engines

SQLite has `coalesce`, the two-argument `ifnull` and `nullif`, and its multi-argument `max` and `min` follow the standard rather than Postgres, returning null as soon as one argument is null:

```console runnable
$ sqlite3 ":memory:" "SELECT coalesce(NULL,2), ifnull(NULL,2), nullif(1,1), max(1,NULL,3), min(1,NULL,3);"
2|2|||
```

MySQL is the same on that point, and prints its nulls out loud:

```console runnable
$ mysql learner -N -B -e "SELECT coalesce(NULL,2), IFNULL(NULL,2), NULLIF(1,1), GREATEST(1,NULL,3), LEAST(1,NULL,3), CONCAT('a',NULL)"
2	2	NULL	NULL	NULL	NULL
```

So COALESCE and NULLIF are portable, `ifnull` is the two-argument shorthand two of the three have, and GREATEST and LEAST mean different things in Postgres than everywhere else.

```quiz
id: coalesce-empty-string
question: Why does `coalesce(nick, name, 'unknown')` return three spaces for a row whose nickname is three spaces?
options:
  - text: Three spaces is a value, and COALESCE only skips arguments that are null
    correct: true
    why: A missing value and a worthless value are different things, and only the first is what COALESCE looks for.
  - text: COALESCE trims its arguments before testing them
    why: It does nothing to the values it returns.
  - text: The nickname column must be declared NOT NULL
    why: The declaration has no bearing on which argument is chosen.
  - text: Spaces are stored as null by the server
    why: An empty or blank string is stored as itself. Only Oracle treats a zero-length string as null.
explain: Turning blank into missing is NULLIF's job, which is why the two functions are almost always written together on data that came from a form.
```

```quiz
id: nullif-divide
question: What does `bonus / nullif(target, 0)` do when the target is zero?
options:
  - text: Returns null, because NULLIF made the divisor missing and arithmetic with a missing value is missing
    correct: true
    why: One function call replaces a CASE, and the result is a null the caller can then replace deliberately.
  - text: Returns zero
    why: Nothing in the expression produces a zero result.
  - text: Raises the division-by-zero error, since NULLIF runs after the division
    why: Arguments are evaluated before the operator that uses them.
  - text: Returns the bonus unchanged
    why: That would need a COALESCE around the whole division with the bonus as the fallback.
explain: Divide by nullif, then decide separately what the missing answer should look like. That ordering keeps the two decisions apart.
```

```quiz
id: coalesce-index
question: "`WHERE coalesce(v, 0) = 42` turns an index scan into a full scan. What are the two ways out?"
options:
  - text: Rewrite the condition to leave the column bare, or build an index on exactly that expression
    correct: true
    why: An index holds the column, so a query about a value computed from it matches nothing in the index unless the index holds the computation too.
  - text: Add a NOT NULL constraint to the column
    why: It would make the COALESCE pointless, but the column may genuinely have missing values.
  - text: Put the COALESCE on the other side of the comparison
    why: The column is still wrapped, and that is what matters.
  - text: Nothing; a function in a WHERE clause always prevents an index scan
    why: An index on an expression exists exactly for this, and the planner matches the expression textually.
explain: The first way is better when it is available, since one index fewer is one index fewer to maintain, and NULLS LAST often removes the need for the COALESCE entirely.
```

```mistakes
- **Expecting COALESCE to catch an empty string.** It only skips nulls. Wrap the column in NULLIF first.
- **Trusting short-circuiting for safety.** A constant argument after a non-constant one is folded at planning time and can raise before any row is read.
- **Writing `nullif(col, NULL)`.** The comparison is unknown, so the value comes back unchanged. There is no missing value to test for with NULLIF.
- **Wrapping the column instead of the aggregate.** `sum(coalesce(x, 0))` over no rows is still null; `coalesce(sum(x), 0)` is zero.
- **Depending on GREATEST ignoring nulls.** Postgres skips them, the standard and MySQL do not, and the query moves.
- **Building a label with `||`.** One missing part empties the whole string. Use concat or concat_ws.
- **Putting COALESCE around an indexed column in a WHERE or ORDER BY.** It costs the index, and NULLS FIRST or NULLS LAST usually says what you meant anyway.
```

## Practice

```task
id: coalesce-fill-the-holes
title: Fill the holes, in the right order
goal: |
  The button below empties the working folder and recreates `people (id, nick, name, phone, bonus, target)` with five rows in it. One nickname is missing, one is three spaces, one phone is an empty string and one name is missing.

  Write three files, as bare lines with no headers:

  - `labels.txt`: for each row, `id|label`, in id order, where the label is the nickname if there is one worth having, otherwise the name, otherwise the word `unknown`. A nickname of spaces is not worth having.
  - `phones.txt`: for each row, `id|phone`, in id order, where an empty or missing phone becomes the word `none`.
  - `totals.txt`: one line, as `raw|filled`, being the sum of the bonuses of the rows whose id is above a hundred, printed as the server gives it and then with the empty result turned into a zero.
folder: /home/learner/lab/filtering-in-depth/holes
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/holes
  rm -f /home/learner/lab/filtering-in-depth/holes/*.txt
  psql -q -c "DROP TABLE IF EXISTS people CASCADE" \
    -c "CREATE TABLE people (id int PRIMARY KEY, nick text, name text, phone text, bonus numeric, target numeric)" \
    -c "INSERT INTO people VALUES (1,'ana','Ana Benali','0612',100,80),(2,NULL,'Ben Cherkaoui','',NULL,50),(3,'   ','Cid Dahbi',NULL,20,NULL),(4,NULL,NULL,'0613',NULL,NULL),(5,'eve','Eve',NULL,10,0)"
hints:
  - 'btrim removes the spaces at both ends, and NULLIF turns the empty result into a missing value the outer COALESCE can skip.'
  - 'btrim of a missing value is missing, so the innermost step is to give it an empty string to work on.'
  - 'The sum of no rows is null, so the COALESCE belongs around the aggregate and not around the column.'
checks:
  - name: A blank nickname falls through to the name
    run: cd /home/learner/lab/filtering-in-depth/holes && test -s labels.txt && test "$(cat labels.txt)" = "$(psql -tAc "SELECT id, coalesce(nullif(btrim(coalesce(nick, '')), ''), name, 'unknown') FROM people ORDER BY id")" && cat labels.txt
    expect: |
      1|ana
      2|Ben Cherkaoui
      3|Cid Dahbi
      4|unknown
      5|eve
  - name: An empty phone and a missing phone both read none
    run: cd /home/learner/lab/filtering-in-depth/holes && test -s phones.txt && test "$(cat phones.txt)" = "$(psql -tAc "SELECT id, coalesce(nullif(phone, ''), 'none') FROM people ORDER BY id")" && cat phones.txt
    expect: |
      1|0612
      2|none
      3|none
      4|0613
      5|none
  - name: The empty sum became a zero
    run: cd /home/learner/lab/filtering-in-depth/holes && test -s totals.txt && cat totals.txt
    expect: "|0"
solution: |
  cd ~/lab/filtering-in-depth/holes
  psql -tAc "SELECT id, coalesce(nullif(btrim(coalesce(nick, '')), ''), name, 'unknown') FROM people ORDER BY id" > labels.txt
  psql -tAc "SELECT id, coalesce(nullif(phone, ''), 'none') FROM people ORDER BY id" > phones.txt
  psql -tAc "SELECT coalesce(sum(bonus)::text, '') || '|' || coalesce(sum(bonus), 0) FROM people WHERE id > 100" > totals.txt
  cat labels.txt phones.txt totals.txt
```

```task
id: coalesce-the-safe-division
title: One division, three answers
goal: |
  The button below empties a second folder and recreates the same five-row `people` table. Row 5 has a bonus of ten and a target of zero.

  Write three files:

  - `raw.txt`: one line, the first line of what the server says to `SELECT bonus / target FROM people WHERE id = 5`.
  - `safe.txt`: for every row, `id|ratio`, in id order, the bonus divided by the target rounded to two decimal places, with no error and an empty field wherever the answer cannot be computed.
  - `shown.txt`: the same rows, as `id|ratio`, but with every answer that cannot be computed written as the word `n/a` instead of being left empty.
folder: /home/learner/lab/filtering-in-depth/divide
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/divide
  rm -f /home/learner/lab/filtering-in-depth/divide/*.txt
  psql -q -c "DROP TABLE IF EXISTS people CASCADE" \
    -c "CREATE TABLE people (id int PRIMARY KEY, nick text, name text, phone text, bonus numeric, target numeric)" \
    -c "INSERT INTO people VALUES (1,'ana','Ana Benali','0612',100,80),(2,NULL,'Ben Cherkaoui','',NULL,50),(3,'   ','Cid Dahbi',NULL,20,NULL),(4,NULL,NULL,'0613',NULL,NULL),(5,'eve','Eve',NULL,10,0)"
hints:
  - 'NULLIF turns the zero divisor into a missing value, and arithmetic with a missing value is missing rather than an error.'
  - 'The rounded ratio has to be turned into text before a COALESCE can replace it with a word.'
  - 'A missing bonus and a missing target both make the answer missing, so there is only one case to handle.'
checks:
  - name: The unguarded division fails
    run: cd /home/learner/lab/filtering-in-depth/divide && test -s raw.txt && head -1 raw.txt
    expect: "ERROR:  division by zero"
  - name: The guarded division runs for every row
    run: cd /home/learner/lab/filtering-in-depth/divide && test -s safe.txt && test "$(cat safe.txt)" = "$(psql -tAc "SELECT id, round(bonus / nullif(target, 0), 2) FROM people ORDER BY id")" && cat safe.txt
    expect: |
      1|1.25
      2|
      3|
      4|
      5|
  - name: The missing answers are spelled out
    run: cd /home/learner/lab/filtering-in-depth/divide && test -s shown.txt && cat shown.txt
    expect: |
      1|1.25
      2|n/a
      3|n/a
      4|n/a
      5|n/a
solution: |
  cd ~/lab/filtering-in-depth/divide
  psql -c "SELECT bonus / target FROM people WHERE id = 5" > raw.txt 2>&1
  psql -tAc "SELECT id, round(bonus / nullif(target, 0), 2) FROM people ORDER BY id" > safe.txt
  psql -tAc "SELECT id, coalesce(round(bonus / nullif(target, 0), 2)::text, 'n/a') FROM people ORDER BY id" > shown.txt
  cat raw.txt safe.txt shown.txt
```

```task
id: coalesce-pay-the-index
title: What the careful version costs
goal: |
  The button below empties a third folder and creates a table `nums (id, v)` with five thousand rows, one in a hundred of which has no value, an index on `v`, and the statistics gathered.

  Three plans, one file each, holding only the first line of the plan:

  - `bare.txt`: for `SELECT id FROM nums WHERE v = 42`.
  - `wrapped.txt`: for `SELECT id FROM nums WHERE coalesce(v, 0) = 42`, as the table stands.
  - `indexed.txt`: for that same wrapped query, after you have given it an index it can use. Call the index `nums_v_co`, and gather statistics again after creating it.
folder: /home/learner/lab/filtering-in-depth/cost
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/cost
  rm -f /home/learner/lab/filtering-in-depth/cost/*.txt
  psql -q -c "DROP TABLE IF EXISTS nums CASCADE" \
    -c "CREATE TABLE nums (id serial PRIMARY KEY, v int)" \
    -c "INSERT INTO nums (v) SELECT CASE WHEN g % 100 = 0 THEN NULL ELSE g END FROM generate_series(1,5000) g" \
    -c "CREATE INDEX nums_v_idx ON nums (v)" \
    -c "ANALYZE nums"
hints:
  - 'An index can be built on an expression rather than a column, by writing the expression in the parentheses.'
  - 'The expression in the index has to be the same one the query uses, or the planner will not match them.'
  - 'EXPLAIN (COSTS OFF) with -tA prints bare lines, so head -1 takes the top node of the plan.'
checks:
  - name: The bare column uses the plain index
    run: cd /home/learner/lab/filtering-in-depth/cost && test -s bare.txt && cat bare.txt
    expect: "Index Scan using nums_v_idx on nums"
  - name: Wrapping the column costs the index
    run: cd /home/learner/lab/filtering-in-depth/cost && test -s wrapped.txt && cat wrapped.txt
    expect: "Seq Scan on nums"
  - name: The expression index exists
    run: psql -tAc "SELECT indexdef FROM pg_indexes WHERE indexname = 'nums_v_co'"
    expect: "CREATE INDEX nums_v_co ON public.nums USING btree (COALESCE(v, 0))"
  - name: The wrapped query uses it
    run: cd /home/learner/lab/filtering-in-depth/cost && test -s indexed.txt && cat indexed.txt
    expect: "Index Scan using nums_v_co on nums"
solution: |
  cd ~/lab/filtering-in-depth/cost
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM nums WHERE v = 42" | head -1 > bare.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM nums WHERE coalesce(v, 0) = 42" | head -1 > wrapped.txt
  psql -c "CREATE INDEX nums_v_co ON nums (coalesce(v, 0))"
  psql -c "ANALYZE nums"
  psql -tAc "EXPLAIN (COSTS OFF) SELECT id FROM nums WHERE coalesce(v, 0) = 42" | head -1 > indexed.txt
  cat bare.txt wrapped.txt indexed.txt
```
