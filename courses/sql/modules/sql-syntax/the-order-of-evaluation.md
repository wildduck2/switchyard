---
id: the-order-of-evaluation
title: The order of evaluation
summary: "The clauses of a SELECT are evaluated in an order that has nothing to do with the order they are written in. FROM first, then WHERE, GROUP BY, HAVING, the window functions, the select list, DISTINCT, ORDER BY and LIMIT last. Almost every confusing error in SQL is a clause reaching for something that does not exist yet."
minutes: 35
objectives:
  - Name the clauses of a SELECT in the order they are evaluated
  - Say why a column alias works in ORDER BY and GROUP BY but not in WHERE or HAVING
  - Choose between WHERE and HAVING, and say what each one changes
  - Filter on an aggregate or a window function by putting it where it is allowed
  - Read the three refusals the order produces, and the plan that is not the order
sources:
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
  - title: "PostgreSQL queries"
    url: https://www.postgresql.org/docs/18/queries.html
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
  - title: "SQLite SELECT"
    url: https://sqlite.org/lang_select.html
resources:
  - title: "PostgreSQL sorting rows"
    url: https://www.postgresql.org/docs/18/queries-order.html
    kind: reference
    note: "ORDER BY in full, including NULLS FIRST, the output-column rules, and why a sort inside a subquery is not a promise about the rows that come out of it."
  - title: "PostgreSQL combining queries"
    url: https://www.postgresql.org/docs/18/queries-union.html
    kind: reference
    note: "Where UNION, INTERSECT and EXCEPT sit in the same order, which is after everything in this lesson and before the outermost ORDER BY."
  - title: "MySQL problems with column aliases"
    url: https://dev.mysql.com/doc/refman/8.4/en/problems-with-alias.html
    kind: reference
    note: "The same subject written from the other side, by an engine that allows an alias in HAVING and refuses it in WHERE. Worth a glance before porting a query."
---

## A table to ask questions of

Six rides in three cities, one city with three of them, and one ride short enough that a filter can drop it:

```console runnable
$ psql -c "CREATE TABLE rides (id int PRIMARY KEY, city text NOT NULL, minutes int, fare numeric(6,2))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO rides VALUES (1,'Rabat',12,30.50),(2,'Rabat',40,95.00),(3,'Fes',8,18.25),(4,'Fes',55,120.00),(5,'Fes',22,52.75),(6,'Tanger',31,70.00)"
INSERT 0 6
```

```console runnable
$ psql -c 'SELECT * FROM rides ORDER BY id'
 id |  city  | minutes |  fare  
----+--------+---------+--------
  1 | Rabat  |      12 |  30.50
  2 | Rabat  |      40 |  95.00
  3 | Fes    |       8 |  18.25
  4 | Fes    |      55 | 120.00
  5 | Fes    |      22 |  52.75
  6 | Tanger |      31 |  70.00
(6 rows)
```

## The order the language promises

A `SELECT` is written in one order and evaluated in another. The evaluation order, which is what every rule in this lesson follows from:

1. **FROM**, with its joins. The tables are read and combined; this is where table aliases come into being.
2. **WHERE**. Rows are thrown away one at a time. Nothing has been grouped and nothing has been computed in the select list yet.
3. **GROUP BY**. The surviving rows are collected into groups.
4. **HAVING**. Whole groups are thrown away.
5. **The window functions**, which run over the rows that are left after the grouping.
6. **The select list**. The output expressions are computed, and this is where a column alias is created.
7. **DISTINCT**, which removes duplicate output rows.
8. **ORDER BY**, which sorts the output rows.
9. **LIMIT** and **OFFSET**, which take a slice of the sorted rows.

Here is a statement that uses seven of the nine, with its answer:

```console runnable
$ psql -c "SELECT city, count(*) AS n FROM rides WHERE minutes > 10 GROUP BY city HAVING count(*) > 1 ORDER BY n DESC, city LIMIT 1"
 city | n 
------+---
 Fes  | 2
(1 row)
```

Read it in the evaluation order and nothing about it is surprising. Read it top to bottom and the `n` in `ORDER BY` looks as though it should work in `HAVING` too, which it does not.

## FROM is first, which is why an alias replaces a name

A table alias exists for the rest of the statement because `FROM` has already been evaluated by the time anything else is read:

```console runnable
$ psql -c "SELECT count(*) FROM rides AS r WHERE r.minutes > 10"
 count 
-------
     5
(1 row)
```

The alias does not add a name, it **replaces** one. Once a table is called `r`, there is no `rides` to qualify a column with:

```console runnable
$ psql -c "SELECT count(*) FROM rides AS r WHERE rides.minutes > 10"
ERROR:  invalid reference to FROM-clause entry for table "rides"
LINE 1: SELECT count(*) FROM rides AS r WHERE rides.minutes > 10
                                              ^
HINT:  Perhaps you meant to reference the table alias "r".
```

## WHERE cannot see the select list

The select list is step 6 and `WHERE` is step 2, so a column alias does not exist yet when the filter runs:

```console runnable
$ psql -c "SELECT city, minutes * 2 AS doubled FROM rides WHERE doubled > 40"
ERROR:  column "doubled" does not exist
LINE 1: ...ECT city, minutes * 2 AS doubled FROM rides WHERE doubled > ...
                                                             ^
```

For the same reason one select-list item cannot use another's alias. They are all computed in the same step, as expressions over the input row, not one after another:

```console runnable
$ psql -c "SELECT minutes * 2 AS doubled, doubled + 1 AS more FROM rides"
ERROR:  column "doubled" does not exist
LINE 1: SELECT minutes * 2 AS doubled, doubled + 1 AS more FROM ride...
                                       ^
```

`ORDER BY` is step 8, after the select list, so there the alias is a real name:

```console runnable
$ psql -c "SELECT city, minutes * 2 AS doubled FROM rides ORDER BY doubled DESC LIMIT 3"
  city  | doubled 
--------+---------
 Fes    |     110
 Rabat  |      80
 Tanger |      62
(3 rows)
```

`GROUP BY` is step 3, which is **before** the select list, and yet this works:

```console runnable
$ psql -c "SELECT city AS town, count(*) FROM rides GROUP BY town ORDER BY town"
  town  | count 
--------+-------
 Fes    |     3
 Rabat  |     2
 Tanger |     1
(3 rows)
```

That one is an exception the standard grants and PostgreSQL implements: `GROUP BY` may name an output column, and so may `ORDER BY`. The exception stops there. `HAVING` gets no such favour:

```console runnable
$ psql -c "SELECT city, count(*) AS n FROM rides GROUP BY city HAVING n > 1"
ERROR:  column "n" does not exist
LINE 1: ...CT city, count(*) AS n FROM rides GROUP BY city HAVING n > 1
                                                                  ^
```

So the rule to carry around is this. An alias works in `GROUP BY` and `ORDER BY`, and nowhere else. In `WHERE` and `HAVING`, write the expression again, or wrap the query in a subquery and filter outside it.

The exception has a sharp edge: when an alias has the same name as a real column, `GROUP BY` resolves the name to the **input** column, not to the output one. This statement looks as though it groups by the doubled minutes, and does not:

```console runnable
$ psql -c "SELECT minutes AS city, count(*) FROM rides GROUP BY city ORDER BY 1"
ERROR:  column "rides.minutes" must appear in the GROUP BY clause or be used in an aggregate function
LINE 1: SELECT minutes AS city, count(*) FROM rides GROUP BY city OR...
               ^
```

The grouping is by `rides.city`, the real column, which leaves `minutes` in the select list ungrouped, and the error points at `minutes` rather than at the alias.

## WHERE and HAVING filter different things

`WHERE` runs before the grouping and throws away **rows**. `HAVING` runs after it and throws away **groups**. The same table, the same aggregates, two different answers:

```console runnable
$ psql -c "SELECT city, count(*) AS n, sum(minutes) AS total FROM rides WHERE minutes > 10 GROUP BY city ORDER BY city"
  city  | n | total 
--------+---+-------
 Fes    | 2 |    77
 Rabat  | 2 |    52
 Tanger | 1 |    31
(3 rows)
```

```console runnable
$ psql -c "SELECT city, count(*) AS n, sum(minutes) AS total FROM rides GROUP BY city HAVING sum(minutes) > 50 ORDER BY city"
 city  | n | total 
-------+---+-------
 Fes   | 3 |    85
 Rabat | 2 |    52
(2 rows)
```

The first dropped the eight-minute ride before counting, so Fes has two rides and 77 minutes. The second counted every ride and then dropped the city that did not reach 50 minutes, so Fes has three rides and 85 minutes, and Tanger is gone entirely. Neither is more correct; they answer different questions, and the clause you pick is the question you are asking.

`HAVING` works without a `GROUP BY` as well, because a statement with aggregates and no grouping has exactly one group, the whole table:

```console runnable
$ psql -c "SELECT count(*) AS rides, sum(minutes) AS total FROM rides HAVING sum(minutes) > 100"
 rides | total 
-------+-------
     6 |   168
(1 row)
```

```console runnable
$ psql -c "SELECT count(*) AS rides FROM rides HAVING sum(minutes) > 1000"
 rides 
-------
(0 rows)
```

The second one returned **no rows at all**, where the same statement without the `HAVING` would have returned one row holding 6. A `HAVING` that fails removes the single group, and an aggregate over no groups is nothing, not zero.

When what you want is a count of some rows and a count of all of them side by side, the answer is neither clause. It is `FILTER`, which attaches a condition to one aggregate:

```console runnable
$ psql -c "SELECT city, count(*) AS n, count(*) FILTER (WHERE minutes > 20) AS long_ones FROM rides GROUP BY city ORDER BY city"
  city  | n | long_ones 
--------+---+-----------
 Fes    | 3 |         2
 Rabat  | 2 |         1
 Tanger | 1 |         1
(3 rows)
```

[[grouping-and-aggregates]] spends a module on that clause and its relatives.

## An aggregate or a window has one place it is allowed

`WHERE` runs before the grouping, so an aggregate there has nothing to aggregate:

```console runnable
$ psql -c "SELECT city FROM rides WHERE count(*) > 1 GROUP BY city"
ERROR:  aggregate functions are not allowed in WHERE
LINE 1: SELECT city FROM rides WHERE count(*) > 1 GROUP BY city
                                     ^
```

Window functions are step 5, after `HAVING`, so they are refused in both of the clauses that run before them:

```console runnable
$ psql -c "SELECT city, rank() OVER (ORDER BY fare DESC) FROM rides WHERE rank() OVER (ORDER BY fare DESC) <= 2"
ERROR:  window functions are not allowed in WHERE
LINE 1: ...rank() OVER (ORDER BY fare DESC) FROM rides WHERE rank() OVE...
                                                             ^
```

```console runnable
$ psql -c "SELECT city, count(*) FROM rides GROUP BY city HAVING rank() OVER (ORDER BY count(*)) = 1"
ERROR:  window functions are not allowed in HAVING
LINE 1: ...CT city, count(*) FROM rides GROUP BY city HAVING rank() OVE...
                                                             ^
```

Running after `HAVING` is also what makes this work, which surprises people the first time. The window sees one row per group, so an aggregate can go inside the window's own `ORDER BY`:

```console runnable
$ psql -c "SELECT city, count(*) AS n, rank() OVER (ORDER BY count(*) DESC) AS place FROM rides GROUP BY city ORDER BY place, city"
  city  | n | place 
--------+---+-------
 Fes    | 3 |     1
 Rabat  | 2 |     2
 Tanger | 1 |     3
(3 rows)
```

To filter on a window function, compute it in one query and filter in another. A subquery in `FROM` is one way:

```console runnable
$ psql -c "SELECT city, fare FROM (SELECT city, fare, rank() OVER (ORDER BY fare DESC) AS r FROM rides) AS t WHERE r <= 2 ORDER BY fare DESC"
 city  |  fare  
-------+--------
 Fes   | 120.00
 Rabat |  95.00
(2 rows)
```

A `WITH` clause is the same thing with a name, and usually the one to write, because the two steps read in the order they happen:

```console runnable
$ psql -c "WITH ranked AS (SELECT city, fare, rank() OVER (ORDER BY fare DESC) AS r FROM rides) SELECT city, fare FROM ranked WHERE r <= 2 ORDER BY fare DESC"
 city  |  fare  
-------+--------
 Fes   | 120.00
 Rabat |  95.00
(2 rows)
```

The inner query is a full `SELECT` with its own nine steps, and the outer one starts over with its own. That is the general escape from every ordering problem in this lesson: a subquery or a `WITH` adds a whole second pass, and the second pass can see the first one's output columns. [[subqueries-ctes-and-sets]] and [[window-functions]] take both of those much further.

## DISTINCT sits between the select list and ORDER BY

Because `DISTINCT` has already collapsed duplicate output rows by the time the sort runs, there may be nothing left to sort by. A column that is not in the output cannot be used:

```console runnable
$ psql -c "SELECT DISTINCT city FROM rides ORDER BY minutes"
ERROR:  for SELECT DISTINCT, ORDER BY expressions must appear in select list
LINE 1: SELECT DISTINCT city FROM rides ORDER BY minutes
                                                 ^
```

Each city has several values of `minutes`, so after the duplicates are gone the question "in order of minutes" has no answer. Sorting by something that survived is fine:

```console runnable
$ psql -c "SELECT DISTINCT city FROM rides ORDER BY city"
  city  
--------
 Fes
 Rabat
 Tanger
(3 rows)
```

`DISTINCT ON` is a PostgreSQL extension that keeps the **first** row of each group of duplicates, and it needs the sort to agree with it, because first depends on the order:

```console runnable
$ psql -c "SELECT DISTINCT ON (city) city, id, fare FROM rides ORDER BY city, fare DESC"
  city  | id |  fare  
--------+----+--------
 Fes    |  4 | 120.00
 Rabat  |  2 |  95.00
 Tanger |  6 |  70.00
(3 rows)
```

```console runnable
$ psql -c "SELECT DISTINCT ON (city) city, id, fare FROM rides ORDER BY fare DESC"
ERROR:  SELECT DISTINCT ON expressions must match initial ORDER BY expressions
LINE 1: SELECT DISTINCT ON (city) city, id, fare FROM rides ORDER BY...
                            ^
```

The first statement is the shortest way in SQL to write "the most expensive ride in each city", and the leading `ORDER BY city` is not decoration: it is what makes the rows of a city adjacent so that one of them can be first.

## ORDER BY and LIMIT are last

Because they come after the select list, both can name an output column by its **number**, counting from one:

```console runnable
$ psql -c "SELECT city, count(*) FROM rides GROUP BY 1 ORDER BY 2 DESC, 1"
  city  | count 
--------+-------
 Fes    |     3
 Rabat  |     2
 Tanger |     1
(3 rows)
```

That is worth knowing and worth avoiding in anything that will be read again, because adding a column to the select list silently changes what the numbers mean. A number out of range is at least caught:

```console runnable
$ psql -c "SELECT city FROM rides ORDER BY 3"
ERROR:  ORDER BY position 3 is not in select list
LINE 1: SELECT city FROM rides ORDER BY 3
                                        ^
```

Without `DISTINCT`, sorting by something that is not in the output is allowed, since every input column is still available:

```console runnable
$ psql -c "SELECT city FROM rides ORDER BY fare DESC LIMIT 3"
  city  
--------
 Fes
 Rabat
 Tanger
(3 rows)
```

`LIMIT` is the last step of all, and it takes a slice of whatever order the sort produced. When the sort has ties, which rows are in the slice is **not defined**:

```console runnable
$ psql -c "SELECT id, city FROM rides ORDER BY city LIMIT 2"
 id | city 
----+------
  3 | Fes
  4 | Fes
(2 rows)
```

Three rides are in Fes, and the server returned two of them. It happened to return 3 and 4, and nothing in SQL promises that: a different plan, a different number of rows, a new index, and 5 could appear instead. Adding a unique column to the sort turns the answer into a promise:

```console runnable
$ psql -c "SELECT id, city FROM rides ORDER BY city, id LIMIT 2"
 id | city 
----+------
  3 | Fes
  4 | Fes
(2 rows)
```

The output is identical and its status is not. Any `LIMIT` whose `ORDER BY` can tie needs a tiebreak, and that goes double for paging with `OFFSET`, where two pages drawn from an unstable sort can show the same row twice and miss another:

```console runnable
$ psql -c "SELECT id, fare FROM rides ORDER BY fare DESC LIMIT 2 OFFSET 2"
 id | fare  
----+-------
  6 | 70.00
  5 | 52.75
(2 rows)
```

## The plan is not the order

Everything above is the order the language is **defined** in. It is not the order the server executes in. The executor is free to do anything that produces the same answer, and `EXPLAIN` shows what it chose, innermost first:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT city, count(*) FROM rides WHERE minutes > 10 GROUP BY city HAVING count(*) > 1 ORDER BY city"
              QUERY PLAN              
--------------------------------------
 Sort
   Sort Key: city
   ->  HashAggregate
         Group Key: city
         Filter: (count(*) > 1)
         ->  Seq Scan on rides
               Filter: (minutes > 10)
(7 rows)
```

Read from the bottom: the scan applies the `WHERE`, the aggregate groups and applies the `HAVING` as a filter of its own, and the sort is last. The logical order and this plan happen to line up, and they often do not: a join may be reordered, a filter may be pushed down into an index, a sort may vanish because an index already returned rows in order. [[explain-and-the-planner]] is a module about reading these.

One consequence of that freedom is worth knowing now. A select-list expression is **not** promised to be evaluated only for the rows that survive `WHERE`. The planner may fold a constant expression before reading a single row, which is exactly what happens here:

```console runnable
$ psql -c "SELECT 1 / 0 FROM rides WHERE false"
ERROR:  division by zero
```

The filter removes every row, so nothing should have been divided, and the statement failed anyway: `1 / 0` has no columns in it, so it was computed once, at planning time. With a column in it there is nothing to fold, and the same shape succeeds:

```console runnable
$ psql -c "SELECT minutes / 0 FROM rides WHERE false"
 ?column? 
----------
(0 rows)
```

Which is not a promise either. Both of these are reasons why a guard against division by zero belongs in a `CASE`, whose evaluation order **is** guaranteed, rather than in a `WHERE` that happens to run first.

## The other two shells

SQLite is the lenient one. An alias in `WHERE` works, which makes queries written there fail when they are moved to PostgreSQL or MySQL:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE rides (id int, city text, minutes int); INSERT INTO rides VALUES (1,'Rabat',12),(2,'Rabat',40),(3,'Fes',8),(4,'Fes',55),(5,'Fes',22),(6,'Tanger',31); SELECT city, minutes * 2 AS doubled FROM rides WHERE doubled > 60 ORDER BY doubled;"
Tanger|62
Rabat|80
Fes|110
```

It draws the same line at window functions, with a message of its own:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE r (c text, m int); INSERT INTO r VALUES ('a',2),('b',3); SELECT c FROM r WHERE rank() OVER (ORDER BY m) = 1;"
Error: in prepare, misuse of window function rank()
  SELECT c FROM r WHERE rank() OVER (ORDER BY m) = 1;
                        ^--- error here
```

MySQL refuses the alias in `WHERE`, as PostgreSQL does, and then allows it in `HAVING`, which PostgreSQL does not:

```console runnable
$ mysql learner -e "DROP TABLE IF EXISTS rides; CREATE TABLE rides (id int, city varchar(20), minutes int, fare decimal(6,2)); INSERT INTO rides VALUES (1,'Rabat',12,30.50),(2,'Rabat',40,95.00),(3,'Fes',8,18.25),(4,'Fes',55,120.00),(5,'Fes',22,52.75),(6,'Tanger',31,70.00)"
```

```console runnable
$ mysql learner --table -e "SELECT city, minutes * 2 AS doubled FROM rides WHERE doubled > 30"
ERROR 1054 (42S22) at line 1: Unknown column 'doubled' in 'where clause'
```

```console runnable
$ mysql learner --table -e "SELECT city, count(*) AS n FROM rides GROUP BY city HAVING n > 1 ORDER BY city"
+-------+---+
| city  | n |
+-------+---+
| Fes   | 3 |
| Rabat | 2 |
+-------+---+
```

Its refusal of an aggregate in `WHERE` is the same rule under a number instead of a sentence:

```console runnable
$ mysql learner --table -e "SELECT city FROM rides WHERE count(*) > 1 GROUP BY city"
ERROR 1111 (HY000) at line 1: Invalid use of group function
```

Three engines, one evaluation order, and three sets of exceptions to where a name may be used. Writing the expression out rather than leaning on an alias is the version that runs everywhere.

```quiz
id: order-alias-in-where
question: Why is a column alias defined in the select list refused in WHERE but accepted in ORDER BY?
options:
  - text: WHERE is evaluated before the select list and ORDER BY after it, so the alias does not exist yet in one and does in the other
    correct: true
    why: The evaluation order is the whole explanation, and it predicts the GROUP BY and HAVING cases too.
  - text: ORDER BY accepts any expression while WHERE accepts only columns
    why: WHERE accepts arbitrary expressions; what it cannot see is a name created later.
  - text: An alias is only a display label and neither clause can really use it
    why: ORDER BY genuinely resolves it, as does GROUP BY.
  - text: It depends on the engine, and PostgreSQL happens to allow it in both
    why: PostgreSQL refuses it in WHERE. SQLite allows it, which is the exception rather than the rule.
explain: Writing the clauses in evaluation order rather than written order makes almost every one of these errors predictable in advance.
```

```quiz
id: order-where-against-having
question: "The table holds three Fes rides of 8, 22 and 55 minutes. Filtering with WHERE minutes > 10 gives Fes a count of 2; filtering the same table with HAVING sum(minutes) > 50 gives Fes a count of 3. What accounts for the difference?"
options:
  - text: WHERE removes rows before the grouping, so one ride never reaches the count; HAVING removes whole groups after it, so every ride was counted
    correct: true
    why: That is the one-sentence difference between the two clauses.
  - text: HAVING cannot see individual rows, so it counts rows twice
    why: Nothing is counted twice; the two statements count different sets of rows.
  - text: The sum in HAVING changes what count returns
    why: Both aggregates are computed over the same group, independently of each other.
  - text: WHERE is applied twice, once before and once after the grouping
    why: It is applied once, before.
explain: Pick the clause by the question. "How many long rides per city" is a WHERE; "which cities total over 50 minutes" is a HAVING.
```

```quiz
id: order-window-filter
question: Where does a condition on the value of a window function have to go?
options:
  - text: In an outer query, around the query that computes it, such as a subquery in FROM or a WITH clause
    correct: true
    why: The outer query starts the nine steps over, and its WHERE can see the inner query's output columns.
  - text: In HAVING, which runs after the window functions
    why: HAVING runs before them, and refuses a window function with a message that says so.
  - text: In the window's own OVER clause
    why: OVER says which rows the function sees, not which results are kept.
  - text: In WHERE, as long as the same window appears in the select list
    why: Repeating it changes nothing; WHERE runs before any window function is computed.
explain: The two-pass shape is worth recognising on sight. Compute the ranking in one query, filter it in the next.
```

```mistakes
- **Filtering on an alias.** `WHERE doubled > 40` is refused however obvious the alias is. Repeat the expression, or wrap the query and filter outside it.
- **Reaching for an alias in HAVING.** GROUP BY and ORDER BY are the only two clauses that accept one. `HAVING count(*) > 1` is the form that works.
- **Using WHERE where HAVING was meant.** A condition on an aggregate in WHERE is refused outright, which is lucky. A condition on a column in HAVING is often accepted and quietly answers a different question.
- **A LIMIT over a sort that can tie.** Without a unique column in the ORDER BY, which rows come back is undefined, and paging with OFFSET over such a sort repeats and skips rows.
- **Trusting WHERE to protect a select-list expression.** The planner may compute a constant expression before any row is read, and may evaluate expressions for rows the filter removes. A CASE is the only guard the language promises.
```

## Practice

```task
id: order-filter-on-an-expression
title: The alias the filter cannot see
goal: |
  The button below creates the `rides` table from this lesson in your `learner` database and empties the working folder.

  A query that doubles each ride's minutes as `doubled` and then filters `WHERE doubled > 40` is refused. Answer three questions, writing bare values with no headers:

  - `broken.txt`: the first line of the error the refused statement prints.
  - `repeated.txt`: the rides whose doubled minutes exceed 40, as `city|doubled`, one per line, in id order, with the filter written as an expression rather than as the alias.
  - `wrapped.txt`: the same answer again, this time by filtering outside a subquery that computes the alias.
folder: /home/learner/lab/sql-syntax/order-alias
setup: |
  d=/home/learner/lab/sql-syntax/order-alias
  @include shared/rides-table.sh
hints:
  - 'psql prints an error on its standard error stream, so redirecting it into the file takes 2>&1 and a head.'
  - 'The filter and the select list may hold the same expression; only the name is unavailable.'
  - 'A subquery in FROM needs an alias of its own, and its output columns are real names to the query around it.'
checks:
  - name: The error is the one the server gives for a missing column
    run: cd /home/learner/lab/sql-syntax/order-alias && test -s broken.txt && cat broken.txt
    expect: 'ERROR:  column "doubled" does not exist'
  - name: The expression form answers with the four rides
    run: cd /home/learner/lab/sql-syntax/order-alias && test -s repeated.txt && test "$(cat repeated.txt)" = "$(psql -tAc 'SELECT city, minutes * 2 FROM rides WHERE minutes * 2 > 40 ORDER BY id')" && cat repeated.txt
    expect: |
      Rabat|80
      Fes|110
      Fes|44
      Tanger|62
  - name: The wrapped form gives the same four lines
    run: cd /home/learner/lab/sql-syntax/order-alias && test -s wrapped.txt && test "$(cat wrapped.txt)" = "$(cat repeated.txt)" && cat wrapped.txt
    expect: |
      Rabat|80
      Fes|110
      Fes|44
      Tanger|62
solution: |
  cd ~/lab/sql-syntax/order-alias
  psql -c "SELECT city, minutes * 2 AS doubled FROM rides WHERE doubled > 40" 2>&1 | head -1 > broken.txt
  psql -tAc 'SELECT city, minutes * 2 AS doubled FROM rides WHERE minutes * 2 > 40 ORDER BY id' > repeated.txt
  psql -tAc 'SELECT city, doubled FROM (SELECT id, city, minutes * 2 AS doubled FROM rides) AS t WHERE doubled > 40 ORDER BY id' > wrapped.txt
  cat broken.txt repeated.txt wrapped.txt
```

```task
id: order-before-and-after-grouping
title: Before the grouping, after it, and beside it
goal: |
  The button below creates the same `rides` table and empties a second folder.

  Answer three questions about the same six rides, writing bare values with no headers:

  - `before.txt`: for each city, the number of rides and the total minutes, counting only rides over 10 minutes, as `city|n|total`, one line per city, in city order.
  - `after.txt`: for each city, the number of rides and the total minutes over all rides, keeping only the cities whose total exceeds 50 minutes, in the same shape and order.
  - `beside.txt`: for each city, the number of all its rides and the number of rides over 20 minutes, as `city|n|long_ones`, in city order, from one statement with one grouping.
folder: /home/learner/lab/sql-syntax/order-grouping
setup: |
  d=/home/learner/lab/sql-syntax/order-grouping
  @include shared/rides-table.sh
hints:
  - 'One of the three filters belongs in WHERE and one in HAVING; the two answers differ for a reason.'
  - 'The third needs neither clause. An aggregate can carry a condition of its own.'
  - 'Three cities go into the first file and two into the second.'
checks:
  - name: The rows were filtered before the grouping
    run: cd /home/learner/lab/sql-syntax/order-grouping && test -s before.txt && test "$(cat before.txt)" = "$(psql -tAc 'SELECT city, count(*), sum(minutes) FROM rides WHERE minutes > 10 GROUP BY city ORDER BY city')" && cat before.txt
    expect: |
      Fes|2|77
      Rabat|2|52
      Tanger|1|31
  - name: The groups were filtered after the grouping
    run: cd /home/learner/lab/sql-syntax/order-grouping && test -s after.txt && test "$(cat after.txt)" = "$(psql -tAc 'SELECT city, count(*), sum(minutes) FROM rides GROUP BY city HAVING sum(minutes) > 50 ORDER BY city')" && cat after.txt
    expect: |
      Fes|3|85
      Rabat|2|52
  - name: Both counts came out of one grouping
    run: cd /home/learner/lab/sql-syntax/order-grouping && test -s beside.txt && test "$(cat beside.txt)" = "$(psql -tAc 'SELECT city, count(*), count(*) FILTER (WHERE minutes > 20) FROM rides GROUP BY city ORDER BY city')" && cat beside.txt
    expect: |
      Fes|3|2
      Rabat|2|1
      Tanger|1|1
solution: |
  cd ~/lab/sql-syntax/order-grouping
  psql -tAc 'SELECT city, count(*), sum(minutes) FROM rides WHERE minutes > 10 GROUP BY city ORDER BY city' > before.txt
  psql -tAc 'SELECT city, count(*), sum(minutes) FROM rides GROUP BY city HAVING sum(minutes) > 50 ORDER BY city' > after.txt
  psql -tAc 'SELECT city, count(*), count(*) FILTER (WHERE minutes > 20) FROM rides GROUP BY city ORDER BY city' > beside.txt
  cat before.txt after.txt beside.txt
```

```task
id: order-two-passes
title: Filtering a ranking
goal: |
  The button below creates the same `rides` table and empties a third folder.

  Answer three questions, writing bare values with no headers:

  - `refused.txt`: the first line of the error from putting a window function in a `WHERE` clause.
  - `top.txt`: the two most expensive rides, as `city|fare`, highest first, found by ranking the rides in one query and keeping the first two in another.
  - `places.txt`: each city with its number of rides and the place that count earns it, as `city|n|place`, ordered by place and then by city, from a single statement.
folder: /home/learner/lab/sql-syntax/order-window
setup: |
  d=/home/learner/lab/sql-syntax/order-window
  @include shared/rides-table.sh
hints:
  - 'A subquery in FROM or a WITH clause gives the second pass that can see the first pass output.'
  - 'A window function runs after HAVING, so an aggregate is allowed inside its OVER clause.'
  - 'rank() needs an ORDER BY inside OVER to rank by.'
checks:
  - name: The refusal is the one WHERE gives a window function
    run: cd /home/learner/lab/sql-syntax/order-window && test -s refused.txt && cat refused.txt
    expect: 'ERROR:  window functions are not allowed in WHERE'
  - name: The two most expensive rides came back, in order
    run: cd /home/learner/lab/sql-syntax/order-window && test -s top.txt && test "$(cat top.txt)" = "$(psql -tAc 'WITH r AS (SELECT city, fare, rank() OVER (ORDER BY fare DESC) AS p FROM rides) SELECT city, fare FROM r WHERE p <= 2 ORDER BY fare DESC')" && cat top.txt
    expect: |
      Fes|120.00
      Rabat|95.00
  - name: The places are ranked by the counts
    run: cd /home/learner/lab/sql-syntax/order-window && test -s places.txt && test "$(cat places.txt)" = "$(psql -tAc 'SELECT city, count(*), rank() OVER (ORDER BY count(*) DESC) FROM rides GROUP BY city ORDER BY 3, 1')" && cat places.txt
    expect: |
      Fes|3|1
      Rabat|2|2
      Tanger|1|3
solution: |
  cd ~/lab/sql-syntax/order-window
  psql -c "SELECT city FROM rides WHERE rank() OVER (ORDER BY fare DESC) <= 2" 2>&1 | head -1 > refused.txt
  psql -tAc 'WITH r AS (SELECT city, fare, rank() OVER (ORDER BY fare DESC) AS p FROM rides) SELECT city, fare FROM r WHERE p <= 2 ORDER BY fare DESC' > top.txt
  psql -tAc 'SELECT city, count(*), rank() OVER (ORDER BY count(*) DESC) AS place FROM rides GROUP BY city ORDER BY place, city' > places.txt
  cat refused.txt top.txt places.txt
```
