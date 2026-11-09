---
id: where-and-the-operators
title: WHERE and the operators
summary: "A WHERE clause is one boolean expression, and every row whose expression is not true is dropped. The comparison operators, the two shorthands BETWEEN and IN that the parser rewrites into them, the way AND binds tighter than OR, and the error you get for a predicate that is not a boolean at all."
minutes: 30
objectives:
  - Filter rows with the comparison operators, and read the row count psql prints as the answer
  - Say what BETWEEN and IN are rewritten into, and prove it from the plan
  - Group AND, OR and NOT so that the predicate means what you read it as
  - Explain why a quoted name, a wrong-typed literal and a non-boolean predicate each fail differently
  - Keep a row out of a filter on purpose with IS NOT TRUE
sources:
  - title: "PostgreSQL the WHERE clause"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html
  - title: "PostgreSQL comparison functions and operators"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
  - title: "PostgreSQL logical operators"
    url: https://www.postgresql.org/docs/18/functions-logical.html
  - title: "PostgreSQL row and array comparisons"
    url: https://www.postgresql.org/docs/18/functions-subquery.html
resources:
  - title: "PostgreSQL operator precedence"
    url: https://www.postgresql.org/docs/18/sql-syntax-lexical.html
    kind: reference
    note: "The precedence table, from the tightest binding to the loosest. AND over OR and NOT over both are the two lines worth memorizing."
  - title: "Use the index, Luke: the WHERE clause"
    url: https://use-the-index-luke.com/sql/where-clause
    kind: article
    note: "The same operators seen from the index's side: which predicates a B-tree can serve directly, and which ones force it to read every row anyway."
---

## The table the filters run against

The same five books as the lesson before this one, rebuilt here so the lesson stands on its own:

```console runnable
$ psql -c "CREATE TABLE books (id int PRIMARY KEY, title text NOT NULL, author text, year int, pages int, price numeric(6,2))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO books VALUES (1,'Dune','Herbert',1965,412,14.99),(2,'Solaris','Lem',1961,204,9.50),(3,'The Left Hand of Darkness','Le Guin',1969,304,12.00),(4,'Anthology',NULL,1970,NULL,7.25),(5,'Roadside Picnic','Strugatsky',1972,224,11.75)"
INSERT 0 5
```

## One predicate, and the count under it

A WHERE clause is a single boolean expression. The server evaluates it once per row that the FROM clause produced, and keeps the row only when the answer is true:

```console runnable
$ psql -c "SELECT id, title, year FROM books WHERE year > 1965 ORDER BY id"
 id |           title           | year 
----+---------------------------+------
  3 | The Left Hand of Darkness | 1969
  4 | Anthology                 | 1970
  5 | Roadside Picnic           | 1972
(3 rows)
```

The `(3 rows)` line is part of the answer, not decoration. Two rows were dropped, and a filter you cannot count is a filter you cannot check. When the count is all you want, ask for it directly and strip the formatting with `-tA`:

```console runnable
$ psql -tAc "SELECT count(*) FROM books WHERE year > 1965"
3
```

## The comparison operators

Six of them: `=`, `<>`, `<`, `>`, `<=`, `>=`. `!=` is accepted as a second spelling of `<>`. `FILTER` lets one statement count several predicates at once, which is the quickest way to see them side by side:

```console runnable
$ psql -c "SELECT count(*) FILTER (WHERE year = 1965) AS eq, count(*) FILTER (WHERE year <> 1965) AS ne, count(*) FILTER (WHERE year != 1965) AS ne2, count(*) FILTER (WHERE year < 1965) AS lt, count(*) FILTER (WHERE year >= 1969) AS ge FROM books"
 eq | ne | ne2 | lt | ge 
----+----+-----+----+----
  1 |  4 |   4 |  1 |  3
(1 row)
```

`ne` and `ne2` agree because they are the same operator. The parser converts `!=` to `<>` before anything else looks at the statement, and the plan says so:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books WHERE year != 1965"
        QUERY PLAN        
--------------------------
 Seq Scan on books
   Filter: (year <> 1965)
(2 rows)
```

Text compares too, by the database's collation, and the comparison is case sensitive:

```console runnable
$ psql -c "SELECT title FROM books WHERE title > 'S' ORDER BY title"
           title           
---------------------------
 Solaris
 The Left Hand of Darkness
(2 rows)
```

```console runnable
$ psql -c "SELECT count(*) FROM books WHERE author = 'herbert'"
 count 
-------
     0
(1 row)
```

Matching text without caring about case is a job for `lower`, `ILIKE` or a case-insensitive collation, all of them in [[filtering-in-depth]].

## A value in single quotes, a name in double

The quoting rules from [[sql-syntax]] do their damage here more often than anywhere else. Double quotes make an identifier, so a double-quoted value is read as a column that does not exist:

```console runnable
$ psql -c "SELECT id FROM books WHERE author = \"Lem\""
ERROR:  column "Lem" does not exist
LINE 1: SELECT id FROM books WHERE author = "Lem"
                                            ^
```

The caret under the offending word is the position marker, and it is pointing at exactly the right character.

## When the literal does not fit the column's type

A string literal next to an integer column is parsed as an integer, and a string that is not one fails in the type's own input function rather than in the parser:

```console runnable
$ psql -c "SELECT id FROM books WHERE year = 'nineteen'"
ERROR:  invalid input syntax for type integer: "nineteen"
LINE 1: SELECT id FROM books WHERE year = 'nineteen'
                                          ^
```

A string that is a number works, because the literal is untyped until the comparison gives it one:

```console runnable
$ psql -c "SELECT count(*) FROM books WHERE year = '1965'"
 count 
-------
     1
(1 row)
```

And a literal with a fraction is not an error at all. The integer column is promoted to numeric for the comparison, and no integer equals 1965.5:

```console runnable
$ psql -c "SELECT count(*) FROM books WHERE year = 1965.5"
 count 
-------
     0
(1 row)
```

## BETWEEN is two comparisons

`BETWEEN` includes both endpoints:

```console runnable
$ psql -c "SELECT id, year FROM books WHERE year BETWEEN 1965 AND 1970 ORDER BY id"
 id | year 
----+------
  1 | 1965
  3 | 1969
  4 | 1970
(3 rows)
```

The plan shows what it was rewritten into. There is no BETWEEN operator; there are two comparisons and an AND:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books WHERE year BETWEEN 1965 AND 1970"
                  QUERY PLAN                   
-----------------------------------------------
 Seq Scan on books
   Filter: ((year >= 1965) AND (year <= 1970))
(2 rows)
```

Which explains the one way it surprises people. Write the endpoints in the wrong order and the rewrite becomes `year >= 1970 AND year <= 1965`, which nothing satisfies:

```console runnable
$ psql -c "SELECT count(*) AS wrong_way FROM books WHERE year BETWEEN 1970 AND 1965"
 wrong_way 
-----------
         0
(1 row)
```

`BETWEEN SYMMETRIC` sorts the endpoints for you first:

```console runnable
$ psql -c "SELECT count(*) AS symmetric FROM books WHERE year BETWEEN SYMMETRIC 1970 AND 1965"
 symmetric 
-----------
         3
(1 row)
```

`NOT BETWEEN` is the complement, and over a column with no nulls in it the two halves do add up:

```console runnable
$ psql -c "SELECT id, year FROM books WHERE year NOT BETWEEN 1965 AND 1970 ORDER BY id"
 id | year 
----+------
  2 | 1961
  5 | 1972
(2 rows)
```

Over a column that has nulls they do not, which is the whole subject of the next lesson.

## IN is a list of equality tests

```console runnable
$ psql -c "SELECT id, year FROM books WHERE year IN (1965, 1969) ORDER BY id"
 id | year 
----+------
  1 | 1965
  3 | 1969
(2 rows)
```

A value in the list that no row has costs nothing and changes nothing: `IN (1965, 1969, 1800)` returns the same two rows. The plan shows the rewrite, into an array and the `= ANY` construct:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books WHERE year IN (1965, 1969)"
                    QUERY PLAN                     
---------------------------------------------------
 Seq Scan on books
   Filter: (year = ANY ('{1965,1969}'::integer[]))
(2 rows)
```

So the long form is available to write by hand, and takes an array rather than a parenthesized list:

```console runnable
$ psql -c "SELECT id, year FROM books WHERE year = ANY (ARRAY[1965, 1969]) ORDER BY id"
 id | year 
----+------
  1 | 1965
  3 | 1969
(2 rows)
```

`NOT IN` becomes `<> ALL`, which is the same shape with the comparison and the quantifier both flipped:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books WHERE year NOT IN (1965, 1969)"
                     QUERY PLAN                     
----------------------------------------------------
 Seq Scan on books
   Filter: (year <> ALL ('{1965,1969}'::integer[]))
(2 rows)
```

`ANY` means "true for at least one element", `ALL` means "true for every element", and either works with any comparison operator, not only equality:

```console runnable
$ psql -c "SELECT id, year FROM books WHERE year > ALL (ARRAY[1965, 1969]) ORDER BY id"
 id | year 
----+------
  4 | 1970
  5 | 1972
(2 rows)
```

Both also take a subquery in place of the array, which is where they earn their keep; that is in [[subqueries-ctes-and-sets]].

## AND binds tighter than OR

This is the predicate bug that ships. The two statements below differ by one pair of parentheses:

```console runnable
$ psql -c "SELECT id FROM books WHERE price < 13 OR year > 1969 AND pages > 300 ORDER BY id"
 id 
----
  2
  3
  4
  5
(4 rows)
```

```console runnable
$ psql -c "SELECT id FROM books WHERE (price < 13 OR year > 1969) AND pages > 300 ORDER BY id"
 id 
----
  3
(1 row)
```

Four rows against one. Without the parentheses the statement reads as `price < 13 OR (year > 1969 AND pages > 300)`, because AND binds tighter, so every cheap book qualifies on its own. Counting both in one statement puts the difference on one line:

```console runnable
$ psql -c "SELECT count(*) FILTER (WHERE price < 13 OR year > 1969 AND pages > 300) AS no_parens, count(*) FILTER (WHERE (price < 13 OR year > 1969) AND pages > 300) AS parens FROM books"
 no_parens | parens 
-----------+--------
         4 |      1
(1 row)
```

`NOT` binds tighter than both of them, and tighter than nothing else that matters here: it takes the comparison to its right, not the conjunction. `NOT price < 13 AND year > 1969` negates only the price test:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books WHERE NOT price < 13 AND year > 1969"
                       QUERY PLAN                       
--------------------------------------------------------
 Seq Scan on books
   Filter: ((price >= '13'::numeric) AND (year > 1969))
(2 rows)
```

The planner went one step further and turned `NOT price < 13` into `price >= 13`, which is the same thing for a column with no nulls in it. Two books cost 13 or more and none of them is newer than 1969, so the answer is empty:

```console runnable
$ psql -c "SELECT id FROM books WHERE NOT price < 13 AND year > 1969 ORDER BY id"
 id 
----
(0 rows)
```

Parenthesize anything with both AND and OR in it, even where the default grouping is the one you wanted. The parentheses cost nothing and they are the only form the next reader does not have to derive.

One more thing the manual is explicit about: the order in which the parts of an AND or an OR are evaluated is not promised. A test that guards a dangerous expression, `n <> 0 AND 100 / n > 1`, is not a guarantee that the division never runs. Branching with `CASE`, in [[filtering-in-depth]], is the form that is.

## WHERE takes a boolean, and nothing else

A column of another type is not a predicate, however obviously true or false its values look:

```console runnable
$ psql -c "SELECT id FROM books WHERE title"
ERROR:  argument of WHERE must be type boolean, not type text
LINE 1: SELECT id FROM books WHERE title
                                   ^
```

Nor is an integer, which is where people arriving from MySQL first trip:

```console runnable
$ psql -c "SELECT id FROM books WHERE 1"
ERROR:  argument of WHERE must be type boolean, not type integer
LINE 1: SELECT id FROM books WHERE 1
                                   ^
```

A constant boolean is allowed, and is how you check that a statement runs before you trust its filter:

```console runnable
$ psql -c "SELECT count(*) FROM books WHERE true"
 count 
-------
     5
(1 row)
```

```console runnable
$ psql -c "SELECT count(*) FROM books WHERE false"
 count 
-------
     0
(1 row)
```

A predicate has a third possible answer besides true and false, and a row whose predicate comes out unknown is dropped exactly like a false one:

```console runnable
$ psql -c "SELECT 1 AS one WHERE NULL::boolean"
 one 
-----
(0 rows)
```

`IS TRUE`, `IS NOT TRUE`, `IS FALSE`, `IS NOT FALSE` and `IS UNKNOWN` ask about that third answer directly. Each of them always returns true or false, never unknown:

```console runnable
$ psql -c "SELECT true IS TRUE AS a, false IS NOT TRUE AS b, (NULL::boolean) IS NOT TRUE AS c, (NULL::boolean) IS UNKNOWN AS d"
 a | b | c | d 
---+---+---+---
 t | t | t | t
(1 row)
```

Which gives you the complement that keeps the unknown rows. `pages > 300` is true for two books; `IS NOT TRUE` of it is true for the other three, including the one whose page count is missing:

```console runnable
$ psql -c "SELECT id, pages FROM books WHERE (pages > 300) IS NOT TRUE ORDER BY id"
 id | pages 
----+-------
  2 |   204
  4 |      
  5 |   224
(3 rows)
```

```console runnable
$ psql -c "SELECT id FROM books WHERE (pages > 300) IS TRUE ORDER BY id"
 id 
----
  1
  3
(2 rows)
```

Three plus two is five, which is more than `pages > 300` and `pages <= 300` manage between them. Why that is, and what to do about it, is the next lesson.

## The other two engines

SQLite and MySQL both accept an integer as a predicate, and both treat any non-zero value as true:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a int); INSERT INTO t VALUES (1),(2); SELECT count(*) FROM t WHERE 1;"
2
```

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS t; CREATE TABLE t (a int); INSERT INTO t VALUES (1),(2); SELECT count(*) FROM t WHERE 1"
2
```

They also disagree with each other, and with Postgres, about comparing a number with a word. MySQL coerces the string to a number, which for a word means zero, and warns:

```console runnable
$ mysql learner -e "SELECT 0 = 'x' AS zero_is_x; SHOW WARNINGS"
zero_is_x
1
Level	Code	Message
Warning	1292	Truncated incorrect DOUBLE value: 'x'
```

SQLite compares the storage classes first, and a number is never equal to text, so the same test is false there, as is `'1' = 1`:

```console runnable
$ sqlite3 ":memory:" "SELECT 0 = 'x', '1' = 1, typeof('1');"
0|0|text
```

Postgres would have refused both comparisons outright, the way it refused `year = 'nineteen'` above. Three answers to one expression is a good reason to cast on purpose rather than let the engine decide, which is [[type-conversion]].

```quiz
id: where-between-order
question: "What does `WHERE year BETWEEN 1970 AND 1965` return over this table?"
options:
  - text: No rows, because the rewrite asks for year >= 1970 AND year <= 1965
    correct: true
    why: BETWEEN is shorthand for two comparisons in the order written, and nothing satisfies both.
  - text: The same rows as BETWEEN 1965 AND 1970, because it sorts the endpoints
    why: That is BETWEEN SYMMETRIC, which has to be asked for by name.
  - text: A syntax error
    why: The statement is well formed; only its answer is empty.
  - text: Every row, because the range is inverted
    why: An inverted range is an empty range, not a universal one.
explain: The plan is the quickest way to confirm it. EXPLAIN shows the two comparisons, in the order you wrote the endpoints.
```

```quiz
id: where-and-or-precedence
question: "`WHERE a OR b AND c` is evaluated as which of these?"
options:
  - text: "`a OR (b AND c)`"
    correct: true
    why: AND binds tighter than OR, so the conjunction groups first.
  - text: "`(a OR b) AND c`"
    why: This is the grouping people usually mean, and the one they have to write out.
  - text: "Left to right, as `(a OR b) AND c`"
    why: Precedence decides the grouping before associativity has anything to say.
  - text: It depends on the planner
    why: The grouping is fixed by the grammar; only the evaluation order within a group is unspecified.
explain: Over this table the difference is four rows against one. Parenthesize both forms and the question never comes up.
```

```quiz
id: where-not-in-rewrite
question: "`WHERE id NOT IN (1, 3)` is rewritten into which construct?"
options:
  - text: "`id <> ALL (ARRAY[1, 3])`"
    correct: true
    why: NOT IN flips both the operator and the quantifier, so every element must differ.
  - text: "`id <> ANY (ARRAY[1, 3])`"
    why: That would be true for any row differing from at least one element, which is almost every row.
  - text: "`NOT (id = ANY (ARRAY[1, 3]))` left exactly as written"
    why: Logically the same, but the plan shows the ALL form, which is what the parser produces.
  - text: "A left join against the list"
    why: That is one way a planner might execute a NOT IN subquery, not what a list of constants becomes.
explain: The ALL form is also the reason NOT IN behaves so badly with a null in the list, since every element has to compare unequal and a comparison with null never does.
```

```mistakes
- **Reading a filter without reading the count.** `(3 rows)` is the evidence that the predicate did something. A filter with a typo in it often returns rows, just not the right ones.
- **Double-quoting a value.** `WHERE author = "Lem"` asks for a column named Lem. The error says so, and the caret points at it.
- **Writing BETWEEN endpoints in the wrong order.** It is two comparisons in the order given, so the result is empty rather than reversed. Use SYMMETRIC when the endpoints come from variables.
- **Mixing AND and OR without parentheses.** AND binds tighter. The grouping you get is rarely the one the sentence in the ticket described.
- **Expecting NOT to negate the whole predicate.** `NOT a AND b` negates a only.
- **Expecting a guard in an AND to protect the expression beside it.** The order of evaluation inside a boolean expression is not promised. Use CASE when the expression can fail.
- **Carrying MySQL's `WHERE 1` across.** Postgres wants a boolean and says which type it got instead.
```

## Practice

```task
id: where-count-each-predicate
title: Five predicates, five counts
goal: |
  The button below creates the `books` table in your `learner` database and empties the working folder.

  Count the rows that match each of these five predicates, and write one line per predicate to `counts.txt`, as `name|count`, in this order:

  - `after`: published after 1965
  - `window`: published in 1965 to 1970, both years included, written with BETWEEN
  - `listed`: id is one of 1, 3 or 9
  - `not_listed`: id is neither 1 nor 3
  - `long_and_dear`: more than 300 pages and priced above 13

  No heading, no row count, no spaces around the pipe.
folder: /home/learner/lab/querying-rows/predicates
setup: |
  d=/home/learner/lab/querying-rows/predicates
  @include shared/books-table.sh
hints:
  - 'psql -tAc gives you a bare value with no heading and no row count, which is what a file like this wants.'
  - 'An id of 9 is not in the table. A value in an IN list that matches nothing is not an error.'
  - 'You can build each line with a string and a count in one statement, or echo the label and append the number.'
checks:
  - name: The five counts are the table's own
    run: cd /home/learner/lab/querying-rows/predicates && test -s counts.txt && test "$(cat counts.txt)" = "$(psql -tAc 'SELECT label || $$|$$ || n FROM (VALUES (1, $$after$$, (SELECT count(*) FROM books WHERE year > 1965)), (2, $$window$$, (SELECT count(*) FROM books WHERE year BETWEEN 1965 AND 1970)), (3, $$listed$$, (SELECT count(*) FROM books WHERE id IN (1, 3, 9))), (4, $$not_listed$$, (SELECT count(*) FROM books WHERE id NOT IN (1, 3))), (5, $$long_and_dear$$, (SELECT count(*) FROM books WHERE pages > 300 AND price > 13))) AS t(ord, label, n) ORDER BY ord')" && cat counts.txt
    expect: |
      after|3
      window|3
      listed|2
      not_listed|3
      long_and_dear|1
solution: |
  cd ~/lab/querying-rows/predicates
  : > counts.txt
  printf 'after|%s\n' "$(psql -tAc 'SELECT count(*) FROM books WHERE year > 1965')" >> counts.txt
  printf 'window|%s\n' "$(psql -tAc 'SELECT count(*) FROM books WHERE year BETWEEN 1965 AND 1970')" >> counts.txt
  printf 'listed|%s\n' "$(psql -tAc 'SELECT count(*) FROM books WHERE id IN (1, 3, 9)')" >> counts.txt
  printf 'not_listed|%s\n' "$(psql -tAc 'SELECT count(*) FROM books WHERE id NOT IN (1, 3)')" >> counts.txt
  printf 'long_and_dear|%s\n' "$(psql -tAc 'SELECT count(*) FROM books WHERE pages > 300 AND price > 13')" >> counts.txt
  cat counts.txt
```

```task
id: where-the-precedence-pair
title: The parentheses that change the answer
goal: |
  The button below creates the same `books` table and empties a second folder.

  A report asks for books that are cheap, or that are both new and long. Somebody wrote the predicate as `price < 13 OR year > 1969 AND pages > 300`.

  Write three files:

  - `asis.txt`: the ids that predicate returns, as written, one per line, in id order.
  - `grouped.txt`: the ids it returns when the OR is parenthesized instead, same format.
  - `tighter.txt`: one line holding the name of the operator that binds tighter, in capitals.
folder: /home/learner/lab/querying-rows/precedence
setup: |
  d=/home/learner/lab/querying-rows/precedence
  @include shared/books-table.sh
hints:
  - 'Run both statements before writing anything. The counts alone tell you they are different queries.'
  - 'The parenthesized form is (price < 13 OR year > 1969) AND pages > 300.'
  - 'One of the three books the second form drops has no page count at all, which matters for the next lesson.'
checks:
  - name: The predicate as written keeps every cheap book
    run: cd /home/learner/lab/querying-rows/precedence && test -s asis.txt && test "$(cat asis.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE price < 13 OR year > 1969 AND pages > 300 ORDER BY id')" && cat asis.txt
    expect: |
      2
      3
      4
      5
  - name: Parenthesizing the OR leaves one row
    run: cd /home/learner/lab/querying-rows/precedence && test -s grouped.txt && test "$(cat grouped.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE (price < 13 OR year > 1969) AND pages > 300 ORDER BY id')" && cat grouped.txt
    expect: "3"
  - name: The operator that binds tighter is named
    run: cd /home/learner/lab/querying-rows/precedence && test -s tighter.txt && cat tighter.txt
    expect: "AND"
solution: |
  cd ~/lab/querying-rows/precedence
  psql -tAc 'SELECT id FROM books WHERE price < 13 OR year > 1969 AND pages > 300 ORDER BY id' > asis.txt
  psql -tAc 'SELECT id FROM books WHERE (price < 13 OR year > 1969) AND pages > 300 ORDER BY id' > grouped.txt
  echo AND > tighter.txt
  cat asis.txt grouped.txt tighter.txt
```

```task
id: where-write-the-predicate
title: A rule turned into a predicate
goal: |
  The button below creates the same `books` table and empties a third folder.

  A colleague describes what they want in words: every book that costs less than 13 and was published before 1970, and also every book longer than 300 pages whatever it costs.

  Write `query.sql` holding one statement that returns those books' ids, one column, ordered by id, and write its output to `ids.txt`, one id per line with no heading and no row count.

  Express the rule with the columns. Do not list the ids themselves in the statement.
folder: /home/learner/lab/querying-rows/rule
setup: |
  d=/home/learner/lab/querying-rows/rule
  @include shared/books-table.sh
hints:
  - 'There are two groups joined by "and also", which is an OR between them.'
  - 'Each group is its own conjunction. Parenthesize it even where AND would have grouped it for you.'
  - 'psql -tAf runs a statement from a file with the formatting stripped.'
checks:
  - name: The statement in the file returns the three books
    run: cd /home/learner/lab/querying-rows/rule && test -s query.sql && psql -tAf query.sql
    expect: |
      1
      2
      3
  - name: Its output was written to the file too
    run: cd /home/learner/lab/querying-rows/rule && test -s ids.txt && test "$(cat ids.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE (price < 13 AND year < 1970) OR pages > 300 ORDER BY id')" && cat ids.txt
    expect: |
      1
      2
      3
  - name: The rule is expressed, not the ids
    run: cd /home/learner/lab/querying-rows/rule && test -s query.sql && if grep -qiE 'id *(=|in)' query.sql; then echo hardcoded; else echo expressed; fi
    expect: "expressed"
solution: |
  cd ~/lab/querying-rows/rule
  cat > query.sql <<'SQL'
  SELECT id
  FROM books
  WHERE (price < 13 AND year < 1970)
     OR pages > 300
  ORDER BY id;
  SQL
  psql -tAf query.sql > ids.txt
  cat ids.txt
```
