---
id: case-and-conditionals
title: CASE and conditionals
summary: "CASE is the only branch SQL has, and it comes in two shapes. What the simple form does to a missing value, why an unknown condition takes the ELSE, how all the branches are forced into one type, and the three places a CASE earns its keep -- a computed sort key, a band to group by, and rows turned into columns."
minutes: 30
objectives:
  - Write both forms of CASE and say which comparison the simple form uses
  - Predict which branch a condition that is unknown takes
  - Explain how the branches are unified into one result type
  - Sort and group by a computed band, and pivot rows into columns
  - Say why a CASE is not a reliable guard against an error
sources:
  - title: "PostgreSQL conditional expressions"
    url: https://www.postgresql.org/docs/18/functions-conditional.html
  - title: "PostgreSQL type conversion, UNION, CASE and related constructs"
    url: https://www.postgresql.org/docs/18/typeconv-union-case.html
  - title: "PostgreSQL aggregate expressions"
    url: https://www.postgresql.org/docs/18/sql-expressions.html
resources:
  - title: "PostgreSQL tablefunc, crosstab"
    url: https://www.postgresql.org/docs/18/tablefunc.html
    kind: reference
    note: "The supplied module that pivots without a CASE per column, for the cases where the columns are not known when the query is written."
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
    kind: docs
    note: "Where the FILTER clause is defined, which is the clearer spelling of most of the CASE expressions people put inside an aggregate."
---

## Six orders to classify

```console runnable
$ psql -c "CREATE TABLE orders (id int PRIMARY KEY, city text, month int, amount numeric(8,2), status text)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO orders VALUES (1,'Rabat',1,120.00,'paid'),(2,'Rabat',2,80.50,'open'),(3,'Fes',1,45.25,'paid'),(4,'Fes',2,NULL,'open'),(5,'Tanger',1,300.00,'refunded'),(6,'Tanger',2,15.00,NULL)"
INSERT 0 6
```

One order has no amount and one has no status, which is what makes the rest of this lesson worth reading.

## The searched form

```console runnable
$ psql -c "SELECT id, amount, CASE WHEN amount >= 100 THEN 'large' WHEN amount >= 50 THEN 'medium' ELSE 'small' END AS size FROM orders ORDER BY id"
 id | amount |  size  
----+--------+--------
  1 | 120.00 | large
  2 |  80.50 | medium
  3 |  45.25 | small
  4 |        | small
  5 | 300.00 | large
  6 |  15.00 | small
(6 rows)

```

The branches are tried in order and the first one whose condition is true wins, so the order of the WHEN clauses is part of the meaning. Writing the `>= 50` branch first would make every large order medium.

With no ELSE, a row that matches nothing gets a null:

```console runnable
$ psql -tAc "SELECT id, CASE WHEN amount >= 100 THEN 'large' END AS size FROM orders ORDER BY id"
1|large
2|
3|
4|
5|large
6|
```

## An unknown condition takes the ELSE

Look at row 4 in the first result again. Its amount is missing, so `amount >= 100` is unknown and `amount >= 50` is unknown, and the row came out as `small`. The two rows side by side:

```console runnable
$ psql -tAc "SELECT id, amount, CASE WHEN amount > 50 THEN 'over' ELSE 'under' END FROM orders WHERE id IN (4,6) ORDER BY id"
4||under
6|15.00|under
```

Row 4 has no amount and row 6 has fifteen, and the CASE put them in the same class. This is the rule that catches people: a branch is taken when its condition is **true**, and unknown is not true, so a missing value falls all the way through to the ELSE and joins the rows that are genuinely below the threshold. If the missing ones are a case of their own, say so, and say it first:

```console runnable
$ psql -tAc "SELECT id, CASE WHEN amount IS NULL THEN 'missing' WHEN amount > 50 THEN 'over' ELSE 'under' END FROM orders WHERE id IN (4,6) ORDER BY id"
4|missing
6|under
```

## The simple form, and what it cannot see

The simple form compares one expression against a list of values:

```console runnable
$ psql -tAc "SELECT id, status, CASE status WHEN 'paid' THEN 1 WHEN 'open' THEN 0 ELSE -1 END AS code FROM orders ORDER BY id"
1|paid|1
2|open|0
3|paid|1
4|open|0
5|refunded|-1
6||-1
```

It is shorthand for a searched CASE whose conditions are all equality tests against the same expression, and that is exactly its limitation. Equality against a missing value is unknown, so a `WHEN NULL` branch can never be taken:

```console runnable
$ psql -tAc "SELECT id, CASE status WHEN NULL THEN 'was null' ELSE 'else branch' END FROM orders WHERE id = 6"
6|else branch
```

Row 6 is the row whose status is missing, and the branch written for it did not fire. There is no way to test for a missing value in the simple form. Use the searched form with `IS NULL`, as above.

## One type for every branch

The branches do not stand alone. The server has to give the whole expression a single type, and it does that by resolving every branch against the others:

```console runnable
$ psql -tAc "SELECT pg_typeof(CASE WHEN true THEN 1 ELSE 2.5 END), pg_typeof(CASE WHEN true THEN 1 END)"
numeric|integer
```

An integer and a numeric unify as numeric, because every integer is a numeric and the reverse is not true. When no common type exists, the attempt to find one is where the error comes from:

```console runnable
$ psql -c "SELECT CASE WHEN true THEN 1 ELSE 'x' END"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: SELECT CASE WHEN true THEN 1 ELSE 'x' END
                                          ^
```

Read that message carefully, because it does not say what you might expect. The literal `'x'` arrived with no type of its own, the first branch had settled the matter as integer, and so the server tried to read `x` as an integer. Nothing in the error mentions CASE. [[type-conversion]] is where the resolution rules live, and the habit that avoids all of it is to cast every branch yourself when they are not obviously the same type.

## A CASE is not a guard

It is tempting to use a CASE to avoid an error, and most of the time it works:

```console runnable
$ psql -tAc "SELECT id, CASE WHEN amount IS NOT NULL AND amount <> 0 THEN round(300 / amount, 2) ELSE NULL END FROM orders ORDER BY id"
1|2.50
2|3.73
3|6.63
4|
5|1.00
6|20.00
```

Most of the time is not a promise. A branch that is a constant expression can be evaluated while the statement is being planned, before any row is looked at, and then the error arrives even though no row would ever have taken that branch:

```console runnable
$ psql -c "SELECT id, CASE WHEN amount > 1000 THEN 1/0 ELSE 0 END FROM orders ORDER BY id"
ERROR:  division by zero
```

No order is over a thousand, and the query failed anyway, because `1/0` was folded at planning time. The documented rule is that a CASE evaluates only the branch it needs **except** that subexpressions can be evaluated early, and the usual example is exactly this one. If an operation must not happen, keep it out of the query rather than behind a branch, or move the guard into the data with a WHERE clause.

## Three places a CASE pays for itself

A computed sort key, for an order that is neither alphabetical nor numeric:

```console runnable
$ psql -tAc "SELECT id, status FROM orders ORDER BY CASE status WHEN 'paid' THEN 1 WHEN 'open' THEN 2 WHEN 'refunded' THEN 3 ELSE 4 END, id"
1|paid
3|paid
2|open
4|open
5|refunded
6|
```

Paid, then open, then refunded, then the row with no status, with the id as a tiebreaker. The alternative is a lookup table with a sort column in it, which is the better answer once the list is long or changes.

A band to group by, where the CASE appears twice because GROUP BY cannot see an output name:

```console runnable
$ psql -c "SELECT CASE WHEN amount >= 100 THEN 'large' ELSE 'rest' END AS band, count(*), sum(amount) FROM orders GROUP BY 1 ORDER BY 1"
 band  | count |  sum   
-------+-------+--------
 large |     2 | 420.00
 rest  |     4 | 140.75
(2 rows)

```

`GROUP BY 1` is the position of the first output column, which saves repeating the expression. Note that the four rows in `rest` include the one with no amount, by the rule above, and that `sum` ignores it.

And a pivot, which is the classic use, one aggregate per output column:

```console runnable
$ psql -c "SELECT city, sum(CASE WHEN month = 1 THEN amount END) AS m1, sum(CASE WHEN month = 2 THEN amount END) AS m2 FROM orders GROUP BY city ORDER BY city"
  city  |   m1   |  m2   
--------+--------+-------
 Fes    |  45.25 |      
 Rabat  | 120.00 | 80.50
 Tanger | 300.00 | 15.00
(3 rows)

```

Each CASE returns the amount for its month and a null for every other row, and `sum` ignores the nulls. Fes has no second month, so its cell is empty rather than zero, which is a distinction worth keeping or destroying on purpose with a COALESCE.

Since PostgreSQL 9.4 the same thing has a clearer spelling:

```console runnable
$ psql -c "SELECT city, sum(amount) FILTER (WHERE month = 1) AS m1, sum(amount) FILTER (WHERE month = 2) AS m2 FROM orders GROUP BY city ORDER BY city"
  city  |   m1   |  m2   
--------+--------+-------
 Fes    |  45.25 |      
 Rabat  | 120.00 | 80.50
 Tanger | 300.00 | 15.00
(3 rows)

```

Same answer, and the condition is now attached to the aggregate rather than hidden inside its argument. Prefer it. [[grouping-and-aggregates]] uses FILTER throughout, and [[the-supplied-modules]] has the crosstab function for the case where the columns are not known in advance.

The one place a CASE inside an aggregate is not merely ugly but wrong:

```console runnable
$ psql -tAc "SELECT count(CASE WHEN status = 'paid' THEN 1 END) AS with_case, count(*) FILTER (WHERE status = 'paid') AS with_filter, count(CASE WHEN status = 'paid' THEN 1 ELSE 0 END) AS with_else FROM orders"
2|2|6
```

The first two count the paid orders. The third counts all six, because `count` of an expression counts the rows where that expression is not null, and the ELSE made it zero rather than null for every other row. An ELSE in a counted CASE is almost always a bug.

## CASE in the other clauses

It is an expression, so it goes anywhere an expression goes. In a WHERE clause, as a condition that differs by row:

```console runnable
$ psql -tAc "SELECT count(*) FROM orders WHERE CASE WHEN month = 1 THEN amount > 100 ELSE amount > 10 END"
4
```

In an UPDATE, which is how one statement applies several different changes:

```console runnable
$ psql -c "UPDATE orders SET status = CASE WHEN status IS NULL THEN 'unknown' ELSE status END WHERE id = 6"
UPDATE 1
```

```console runnable
$ psql -tAc "SELECT status FROM orders WHERE id = 6"
unknown
```

And nested inside another CASE, which is legal and is usually a sign that the branches belong in a lookup table:

```console runnable
$ psql -tAc "SELECT id, CASE WHEN month = 1 THEN CASE WHEN amount > 100 THEN 'jan big' ELSE 'jan small' END ELSE 'later' END FROM orders ORDER BY id LIMIT 3"
1|jan big
2|later
3|jan small
```

## The other two engines

Both have CASE in both forms, with the same rule about unknown conditions, and both add a short function for the two-branch case that Postgres does not have:

```console runnable
$ sqlite3 ":memory:" "SELECT CASE WHEN 1 THEN 'a' ELSE 'b' END, iif(0,'a','b'), CASE WHEN NULL THEN 'a' ELSE 'b' END;"
a|b|b
```

```console runnable
$ mysql learner -N -B -e "SELECT CASE WHEN 1 THEN 'a' ELSE 'b' END, IF(0,'a','b'), CASE WHEN NULL THEN 'a' ELSE 'b' END, CASE 1 WHEN 1 THEN 'one' END"
a	b	b	one
```

Note that both accept a number where SQL wants a condition, since neither has a real boolean type. In Postgres `CASE WHEN 1 THEN` is an error, which is the version of this that tells you something.

```quiz
id: case-unknown-else
question: "A column has no value in one row. Which branch of `CASE WHEN amount > 50 THEN 'over' ELSE 'under' END` does that row take?"
options:
  - text: The ELSE, because the condition is unknown and a branch is only taken when its condition is true
    correct: true
    why: The row joins the ones genuinely below the threshold, which is almost never what the author meant.
  - text: Neither, so the result is null for that row
    why: That happens only when there is no ELSE at all.
  - text: The THEN, since an unknown condition is treated as true
    why: Nothing in SQL treats unknown as true.
  - text: It raises an error about a null in a condition
    why: A condition is allowed to be unknown everywhere except in a check constraint, where unknown passes.
explain: Put the IS NULL branch first whenever a missing value is its own case, and the rest of the CASE then reads the way it looks.
```

```quiz
id: case-simple-null
question: Why can a simple CASE never take a `WHEN NULL` branch?
options:
  - text: The simple form compares with equality, and equality against a missing value is unknown rather than true
    correct: true
    why: It is shorthand for a searched CASE full of equality tests, so it inherits exactly that behaviour.
  - text: NULL is not a legal value in a WHEN clause
    why: It is accepted, parses and does nothing, which is what makes it dangerous.
  - text: The branch is taken, but the result is overwritten by the ELSE
    why: Only one branch is ever evaluated.
  - text: It works if the column is declared NOT NULL
    why: Then there is nothing to match in the first place.
explain: The searched form with IS NULL is the only way to branch on a missing value, in this and in every other conditional construct.
```

```quiz
id: case-count-else
question: "Why does `count(CASE WHEN status = 'paid' THEN 1 ELSE 0 END)` return every row rather than the paid ones?"
options:
  - text: count of an expression counts the rows where it is not null, and the ELSE gives a non-null zero for the rest
    correct: true
    why: Removing the ELSE leaves a null for the other rows, which count skips, and FILTER says the same thing without the trick.
  - text: count always counts every row regardless of its argument
    why: '`count(*)` does; `count(expr)` does not.'
  - text: Zero is counted because it is falsy
    why: Truthiness is not a concept here. The only question is whether the value is null.
  - text: The CASE is evaluated once for the whole group
    why: It is evaluated once per row, as the argument of an aggregate.
explain: Sum and count behave differently here, since summing zeros is harmless while counting them is not. FILTER avoids the whole question.
```

```mistakes
- **Letting a missing value fall into the ELSE.** It is below no threshold and above none. Test IS NULL first.
- **Writing `WHEN NULL` in a simple CASE.** It parses, it never fires, and nothing warns you.
- **Ordering the branches carelessly.** The first true branch wins, so a loose condition placed early swallows the ones after it.
- **Mixing types across the branches.** The error that comes back is about reading one branch's literal as another branch's type and does not mention CASE.
- **Using a CASE to avoid an error.** A constant subexpression can be folded at planning time and raise it anyway.
- **Putting an ELSE in a counted CASE.** It turns the nulls that count skips into values that count keeps.
- **Writing a CASE inside an aggregate where FILTER would do.** The condition belongs beside the aggregate, not inside its argument.
- **Reaching for a nested CASE.** Two levels usually means the branches belong in a table with a sort or label column.
```

## Practice

```task
id: case-band-and-sort
title: Band the rows, then sort by a rank of your own
goal: |
  The button below empties the working folder and recreates `orders (id, city, month, amount, status)` with six rows, one of which has no amount and one no status.

  Write three files, as bare lines with no headers:

  - `bands.txt`: for each row, `id|band`, in id order, where the band is `missing` when there is no amount, `large` from 100 up, `medium` from 50 up, and `small` below that.
  - `counts.txt`: the number of rows in each band, as `band|n`, ordered by the band name.
  - `ranked.txt`: the ids ordered so that paid rows come first, then open, then refunded, then any other status, with the id breaking ties, one per line.
folder: /home/learner/lab/filtering-in-depth/bands
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/bands
  rm -f /home/learner/lab/filtering-in-depth/bands/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int PRIMARY KEY, city text, month int, amount numeric(8,2), status text)" \
    -c "INSERT INTO orders VALUES (1,'Rabat',1,120.00,'paid'),(2,'Rabat',2,80.50,'open'),(3,'Fes',1,45.25,'paid'),(4,'Fes',2,NULL,'open'),(5,'Tanger',1,300.00,'refunded'),(6,'Tanger',2,15.00,NULL)"
hints:
  - 'The branch for the rows with no amount has to come first, because every comparison against a missing value is unknown.'
  - 'GROUP BY cannot see an output name, so either repeat the expression or group by its position.'
  - 'A CASE in an ORDER BY can return a number that exists nowhere in the table.'
checks:
  - name: The missing amount is a band of its own
    run: cd /home/learner/lab/filtering-in-depth/bands && test -s bands.txt && test "$(cat bands.txt)" = "$(psql -tAc "SELECT id, CASE WHEN amount IS NULL THEN 'missing' WHEN amount >= 100 THEN 'large' WHEN amount >= 50 THEN 'medium' ELSE 'small' END FROM orders ORDER BY id")" && cat bands.txt
    expect: |
      1|large
      2|medium
      3|small
      4|missing
      5|large
      6|small
  - name: The bands have the counts the table gives
    run: cd /home/learner/lab/filtering-in-depth/bands && test -s counts.txt && cat counts.txt
    expect: |
      large|2
      medium|1
      missing|1
      small|2
  - name: The rank put the statuses in the order asked for
    run: cd /home/learner/lab/filtering-in-depth/bands && test -s ranked.txt && test "$(cat ranked.txt)" = "$(psql -tAc "SELECT id FROM orders ORDER BY CASE status WHEN 'paid' THEN 1 WHEN 'open' THEN 2 WHEN 'refunded' THEN 3 ELSE 4 END, id")" && cat ranked.txt
    expect: |
      1
      3
      2
      4
      5
      6
solution: |
  cd ~/lab/filtering-in-depth/bands
  psql -tAc "SELECT id, CASE WHEN amount IS NULL THEN 'missing' WHEN amount >= 100 THEN 'large' WHEN amount >= 50 THEN 'medium' ELSE 'small' END FROM orders ORDER BY id" > bands.txt
  psql -tAc "SELECT CASE WHEN amount IS NULL THEN 'missing' WHEN amount >= 100 THEN 'large' WHEN amount >= 50 THEN 'medium' ELSE 'small' END AS band, count(*) FROM orders GROUP BY 1 ORDER BY 1" > counts.txt
  psql -tAc "SELECT id FROM orders ORDER BY CASE status WHEN 'paid' THEN 1 WHEN 'open' THEN 2 WHEN 'refunded' THEN 3 ELSE 4 END, id" > ranked.txt
  cat bands.txt counts.txt ranked.txt
```

```task
id: case-pivot-the-months
title: Turn two months into two columns, twice
goal: |
  The button below empties a second folder and recreates the same six-row `orders` table.

  Write three files, as bare lines with no headers:

  - `pivot-case.txt`: one row per city, as `city|m1|m2`, holding the total amount for month 1 and for month 2, built with a CASE inside each aggregate. A city with nothing in a month must leave that field empty rather than zero.
  - `pivot-filter.txt`: the same three rows, built with the clause that attaches a condition to an aggregate instead.
  - `paid.txt`: one line, as `with_case|with_filter|with_else`, being the number of paid orders counted three ways, with a CASE that has no ELSE, with the filter clause, and with a CASE whose ELSE is zero.
folder: /home/learner/lab/filtering-in-depth/pivot
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/pivot
  rm -f /home/learner/lab/filtering-in-depth/pivot/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int PRIMARY KEY, city text, month int, amount numeric(8,2), status text)" \
    -c "INSERT INTO orders VALUES (1,'Rabat',1,120.00,'paid'),(2,'Rabat',2,80.50,'open'),(3,'Fes',1,45.25,'paid'),(4,'Fes',2,NULL,'open'),(5,'Tanger',1,300.00,'refunded'),(6,'Tanger',2,15.00,NULL)"
hints:
  - 'A CASE with no ELSE returns null for the rows it does not match, and every aggregate but count(*) ignores nulls.'
  - 'The clause is FILTER (WHERE ...), written after the aggregate and before any alias.'
  - 'The third count is the one that proves why an ELSE belongs nowhere near a count.'
checks:
  - name: The pivot built with CASE leaves the empty cell empty
    run: cd /home/learner/lab/filtering-in-depth/pivot && test -s pivot-case.txt && test "$(cat pivot-case.txt)" = "$(psql -tAc "SELECT city, sum(CASE WHEN month = 1 THEN amount END), sum(CASE WHEN month = 2 THEN amount END) FROM orders GROUP BY city ORDER BY city")" && cat pivot-case.txt
    expect: |
      Fes|45.25|
      Rabat|120.00|80.50
      Tanger|300.00|15.00
  - name: The filter clause gives the same three rows
    run: cd /home/learner/lab/filtering-in-depth/pivot && test -s pivot-filter.txt && test "$(cat pivot-filter.txt)" = "$(cat pivot-case.txt)" && cat pivot-filter.txt
    expect: |
      Fes|45.25|
      Rabat|120.00|80.50
      Tanger|300.00|15.00
  - name: The three counts show which one is wrong
    run: cd /home/learner/lab/filtering-in-depth/pivot && test -s paid.txt && cat paid.txt
    expect: "2|2|6"
solution: |
  cd ~/lab/filtering-in-depth/pivot
  psql -tAc "SELECT city, sum(CASE WHEN month = 1 THEN amount END), sum(CASE WHEN month = 2 THEN amount END) FROM orders GROUP BY city ORDER BY city" > pivot-case.txt
  psql -tAc "SELECT city, sum(amount) FILTER (WHERE month = 1), sum(amount) FILTER (WHERE month = 2) FROM orders GROUP BY city ORDER BY city" > pivot-filter.txt
  psql -tAc "SELECT count(CASE WHEN status = 'paid' THEN 1 END) || '|' || count(*) FILTER (WHERE status = 'paid') || '|' || count(CASE WHEN status = 'paid' THEN 1 ELSE 0 END) FROM orders" > paid.txt
  cat pivot-case.txt pivot-filter.txt paid.txt
```

```task
id: case-the-guard-that-is-not
title: The guard that fails anyway
goal: |
  The button below empties a third folder and recreates the same six-row `orders` table.

  Two queries that look alike behave differently. Find out how, and record it:

  - `guarded.txt`: for each row, `id|ratio`, in id order, where the ratio is 300 divided by the amount, rounded to two decimal places, and empty for the row with no amount. Nothing may raise an error.
  - `folded.txt`: the first line of what the server says to `SELECT id, CASE WHEN amount > 1000 THEN 1/0 ELSE 0 END FROM orders`, which no row of the table satisfies.
  - `why.txt`: one line, the SQLSTATE of that error.
folder: /home/learner/lab/filtering-in-depth/guard
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/guard
  rm -f /home/learner/lab/filtering-in-depth/guard/*.txt
  psql -q -c "DROP TABLE IF EXISTS orders CASCADE" \
    -c "CREATE TABLE orders (id int PRIMARY KEY, city text, month int, amount numeric(8,2), status text)" \
    -c "INSERT INTO orders VALUES (1,'Rabat',1,120.00,'paid'),(2,'Rabat',2,80.50,'open'),(3,'Fes',1,45.25,'paid'),(4,'Fes',2,NULL,'open'),(5,'Tanger',1,300.00,'refunded'),(6,'Tanger',2,15.00,NULL)"
hints:
  - 'The guard needs two conditions, since a missing amount and a zero amount are different problems.'
  - 'round() on a numeric takes a second argument for the number of decimal places.'
  - 'The verbosity setting that prints the code alone was covered in the lesson on reading an error.'
checks:
  - name: The guarded division ran for every row
    run: cd /home/learner/lab/filtering-in-depth/guard && test -s guarded.txt && test "$(cat guarded.txt)" = "$(psql -tAc "SELECT id, CASE WHEN amount IS NOT NULL AND amount <> 0 THEN round(300 / amount, 2) END FROM orders ORDER BY id")" && cat guarded.txt
    expect: |
      1|2.50
      2|3.73
      3|6.63
      4|
      5|1.00
      6|20.00
  - name: The branch nothing takes raised an error anyway
    run: cd /home/learner/lab/filtering-in-depth/guard && test -s folded.txt && head -1 folded.txt
    expect: "ERROR:  division by zero"
  - name: The code is the one for bad arithmetic
    run: cd /home/learner/lab/filtering-in-depth/guard && test -s why.txt && cat why.txt
    expect: "22012"
solution: |
  cd ~/lab/filtering-in-depth/guard
  psql -tAc "SELECT id, CASE WHEN amount IS NOT NULL AND amount <> 0 THEN round(300 / amount, 2) END FROM orders ORDER BY id" > guarded.txt
  psql -c "SELECT id, CASE WHEN amount > 1000 THEN 1/0 ELSE 0 END FROM orders" > folded.txt 2>&1
  psql -v VERBOSITY=sqlstate -tAc "SELECT id, CASE WHEN amount > 1000 THEN 1/0 ELSE 0 END FROM orders" 2>&1 | sed -n 's/^ERROR:  //p' > why.txt
  cat guarded.txt folded.txt why.txt
```
