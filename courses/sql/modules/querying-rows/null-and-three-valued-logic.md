---
id: null-and-three-valued-logic
title: NULL and three-valued logic
summary: "Null is not a value, so no comparison with it is ever true, and a predicate has three possible answers rather than two. What that does to equality, to IN and NOT IN, to AND and OR, to the aggregates, and to the two halves of a filter that ought to add up to the whole table."
minutes: 35
objectives:
  - Predict the result of =, <>, IN and NOT IN against a null, and use IS NULL instead
  - Read the AND, OR and NOT truth tables with unknown as a third input
  - Explain why a filter and its complement can miss rows, and write the complement that does not
  - Say which aggregates skip nulls and which return one
  - Name two places a null is still allowed by a constraint that looks like it forbids it
sources:
  - title: "PostgreSQL comparison functions and operators"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
  - title: "PostgreSQL logical operators"
    url: https://www.postgresql.org/docs/18/functions-logical.html
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
  - title: "PostgreSQL unique constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
resources:
  - title: "PostgreSQL row and array comparisons"
    url: https://www.postgresql.org/docs/18/functions-subquery.html
    kind: reference
    note: "The paragraph on NOT IN and nulls, which says in one sentence what this lesson spends a section proving."
  - title: "Modern SQL: three-valued logic"
    url: https://modern-sql.com/concept/three-valued-logic
    kind: article
    note: "The same subject with the truth tables laid out side by side, and a tour of which engines deviate from the standard."
---

## A value that is not there

Null is not zero, not an empty string and not a value of any type. It is the mark the server puts in a column to say that there is nothing to put there. Everything else in this lesson follows from that one sentence, starting with the fact that two absences cannot be compared:

```console runnable
$ psql -c "SELECT NULL = NULL AS eq, NULL <> NULL AS ne, NULL IS NULL AS isnull, NULL IS NOT DISTINCT FROM NULL AS same"
 eq | ne | isnull | same 
----+----+--------+------
    |    | t      | t
(1 row)
```

The first two columns are empty because the answer is itself null. `=` asks whether two values are the same, and with nothing on at least one side there is no answer to give: not true, not false, unknown. `IS NULL` is a different operator, which asks a question about presence rather than about value, and it always answers true or false.

## The table, with a gap in it

```console runnable
$ psql -c "CREATE TABLE books (id int PRIMARY KEY, title text NOT NULL, author text, year int, pages int, price numeric(6,2))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO books VALUES (1,'Dune','Herbert',1965,412,14.99),(2,'Solaris','Lem',1961,204,9.50),(3,'The Left Hand of Darkness','Le Guin',1969,304,12.00),(4,'Anthology',NULL,1970,NULL,7.25),(5,'Roadside Picnic','Strugatsky',1972,224,11.75)"
INSERT 0 5
```

Book 4 is an anthology, so it has no single author, and nobody recorded its page count. Two nulls, in two columns, for two different reasons.

## The filter that finds nothing

A WHERE clause keeps the rows whose predicate is true. Unknown is not true, so a comparison with null keeps nothing, and it does so without an error or a warning:

```console runnable
$ psql -c "SELECT count(*) AS eq_null FROM books WHERE author = NULL"
 eq_null 
---------
       0
(1 row)
```

```console runnable
$ psql -c "SELECT count(*) AS ne_null FROM books WHERE author <> NULL"
 ne_null 
---------
       0
(1 row)
```

Zero both times, including for the row that really has no author. `IS NULL` is the only way to ask:

```console runnable
$ psql -c "SELECT id, title FROM books WHERE author IS NULL ORDER BY id"
 id |   title   
----+-----------
  4 | Anthology
(1 row)
```

```console runnable
$ psql -c "SELECT count(*) AS not_null FROM books WHERE author IS NOT NULL"
 not_null 
----------
        4
(1 row)
```

## The two halves that do not add up

This is the shape the bug takes in a report. Five books; two have more than 300 pages; two have 300 or fewer:

```console runnable
$ psql -c "SELECT count(*) AS total, count(*) FILTER (WHERE pages > 300) AS big, count(*) FILTER (WHERE pages <= 300) AS small FROM books"
 total | big | small 
-------+-----+-------
     5 |   2 |     2
(1 row)
```

Two and two is four. The fifth book is in neither half, because `NULL > 300` and `NULL <= 300` are both unknown. Negating the predicate does not rescue it either, since `NOT unknown` is unknown:

```console runnable
$ psql -c "SELECT id, pages FROM books WHERE NOT (pages > 300) ORDER BY id"
 id | pages 
----+-------
  2 |   204
  5 |   224
(2 rows)
```

The complement that does include it is `IS NOT TRUE`, which turns the three answers into two:

```console runnable
$ psql -c "SELECT id, pages FROM books WHERE (pages > 300) IS NOT TRUE ORDER BY id"
 id | pages 
----+-------
  2 |   204
  4 |      
  5 |   224
(3 rows)
```

Three and two is five. Whenever a count over a filter and a count over its opposite do not reach the total, a nullable column is the first place to look.

## The truth tables

AND and OR each have a short cut that survives an unknown operand. AND is false as soon as one side is false, whatever the other side is; OR is true as soon as one side is true. Only when the answer genuinely depends on the missing value is the result unknown:

```console runnable
$ psql -c "SELECT NULL AND true AS a, NULL AND false AS b, NULL OR true AS c, NULL OR false AS d, NOT NULL AS e"
 a | b | c | d | e 
---+---+---+---+---
   | f | t |   | 
(1 row)
```

So `NULL AND false` is false and `NULL OR true` is true, with no guessing involved: no value of the missing operand could change either answer. `NULL AND true`, `NULL OR false` and `NOT NULL` are unknown, because in each of those the answer is exactly the value nobody recorded.

## IN finds, NOT IN cannot

A null in an IN list is harmless. The list is a chain of equality tests joined by OR, and a true one wins:

```console runnable
$ psql -c "SELECT count(*) AS in_list FROM books WHERE id IN (1, NULL)"
 in_list 
---------
       1
(1 row)
```

`NOT IN` is the same list with the comparison and the quantifier flipped, so every element has to compare unequal. One of them never will:

```console runnable
$ psql -c "SELECT count(*) AS not_in_list FROM books WHERE id NOT IN (1, NULL)"
 not_in_list 
-------------
           0
(1 row)
```

Zero rows out of five, from a list that looks like it should exclude one. Take the null out and the same statement works:

```console runnable
$ psql -c "SELECT count(*) AS not_in_clean FROM books WHERE id NOT IN (1)"
 not_in_clean 
--------------
            4
(1 row)
```

A literal null in a hand-written list is rare. A null arriving from a column or a subquery is not, and this is the single most common way a correct-looking query returns an empty result. `NOT EXISTS`, in [[subqueries-ctes-and-sets]], is the form that is immune to it.

## IS DISTINCT FROM

`IS DISTINCT FROM` is `<>` with nulls treated as comparable: two nulls are not distinct from each other, and a null is distinct from every value. It is what you want whenever one side might be missing:

```console runnable
$ psql -c "SELECT id, author FROM books WHERE author IS DISTINCT FROM 'Lem' ORDER BY id"
 id |   author   
----+------------
  1 | Herbert
  3 | Le Guin
  4 | 
  5 | Strugatsky
(4 rows)
```

```console runnable
$ psql -c "SELECT id, author FROM books WHERE author <> 'Lem' ORDER BY id"
 id |   author   
----+------------
  1 | Herbert
  3 | Le Guin
  5 | Strugatsky
(3 rows)
```

Four rows against three. "Not by Lem" in English includes the book with no author at all, and only the first spelling agrees. `IS NOT DISTINCT FROM` is the matching equality, and with a null on the right it does what `= NULL` only looks like it does:

```console runnable
$ psql -c "SELECT id FROM books WHERE author IS NOT DISTINCT FROM NULL ORDER BY id"
 id 
----
  4
(1 row)
```

```console runnable
$ psql -c "SELECT id FROM books WHERE author IS DISTINCT FROM NULL ORDER BY id"
 id 
----
  1
  2
  3
  5
(4 rows)
```

## Null spreads through expressions

Any operator given a null returns a null, because a function of an unknown input has an unknown output. Arithmetic, concatenation and `length` all behave that way. `concat` is the exception that proves the rule, since it is documented to ignore null arguments:

```console runnable
$ psql -c "SELECT NULL + 1 AS plus, NULL || 'x' AS cat, concat(NULL, 'x') AS concat_, length(NULL) AS len"
 plus | cat | concat_ | len 
------+-----+---------+-----
      |     | x       |    
(1 row)
```

A bare `NULL` does not even have a type yet. It is the unknown-type literal from [[sql-syntax]], and a cast gives it one:

```console runnable
$ psql -c "SELECT pg_typeof(NULL) AS t, pg_typeof(NULL::int) AS t2"
    t    |   t2    
---------+---------
 unknown | integer
(1 row)
```

An empty string, on the other hand, is a perfectly good value of length zero. The two are not the same thing, and no amount of looking at them in a terminal will tell them apart, because psql prints both as nothing:

```console runnable
$ psql -c "SELECT '' IS NULL AS empty_is_null, length('') AS len, NULL IS NULL AS null_is_null"
 empty_is_null | len | null_is_null 
---------------+-----+--------------
 f             |   0 | t
(1 row)
```

Turning a null into a value you can print, and turning a value into a null on purpose, are `coalesce` and `nullif`, both in [[filtering-in-depth]]:

```console runnable
$ psql -c "SELECT nullif(0, 0) IS NULL AS zero_becomes_null, coalesce(NULL, NULL, 3) AS third"
 zero_becomes_null | third 
-------------------+-------
 t                 |     3
(1 row)
```

## What the aggregates do

Every aggregate except `count(*)` skips null inputs rather than returning a null for the group:

```console runnable
$ psql -c "SELECT min(pages) AS lo, max(pages) AS hi, avg(pages)::numeric(6,2) AS mean, sum(pages) AS total, count(pages) AS counted FROM books"
 lo  | hi  |  mean  | total | counted 
-----+-----+--------+-------+---------
 204 | 412 | 286.00 |  1144 |       4
(1 row)
```

`count(pages)` is 4 where `count(*)` is 5, and that difference is the quickest audit of a column's completeness. It also means `avg` divides by 4, not by 5, which is almost always what you want and is worth knowing either way:

```console runnable
$ psql -c "SELECT avg(pages)::numeric(6,2) AS real_mean, (sum(pages)::numeric / count(*))::numeric(6,2) AS over_five FROM books"
 real_mean | over_five 
-----------+-----------
    286.00 |    228.80
(1 row)
```

An aggregate with no rows left to look at returns a null rather than a zero, `count` excepted:

```console runnable
$ psql -c "SELECT sum(pages) AS none, count(pages) AS counted FROM books WHERE pages IS NULL"
 none | counted 
------+---------
      |       0
(1 row)
```

So `sum` over an empty set is null, and a report that adds it to something else gets a null for the total. [[grouping-and-aggregates]] has the rest of this, including what nulls do to GROUP BY.

## Two constraints that let a null through

A unique constraint compares values, and two nulls are not equal, so a unique column accepts any number of them:

```console runnable
$ psql -c "CREATE TABLE u (a int UNIQUE)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO u VALUES (NULL), (NULL), (1)"
INSERT 0 3
```

```console runnable
$ psql -c "SELECT count(*) AS rows_, count(a) AS values_ FROM u"
 rows_ | values_ 
-------+---------
     3 |       1
(1 row)
```

The one real value is still protected:

```console runnable
$ psql -c "INSERT INTO u VALUES (1)"
ERROR:  duplicate key value violates unique constraint "u_a_key"
DETAIL:  Key (a)=(1) already exists.
```

A check constraint passes a row unless the condition is false, and an unknown condition is not false:

```console runnable
$ psql -c "CREATE TABLE c1 (a int CHECK (a > 0))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO c1 VALUES (NULL)"
INSERT 0 1
```

```console runnable
$ psql -c "INSERT INTO c1 VALUES (-1)"
ERROR:  new row for relation "c1" violates check constraint "c1_a_check"
DETAIL:  Failing row contains (-1).
```

A null got past `a > 0`. If the column should have a value, that is what `NOT NULL` is for, and [[constraints]] covers both, including the `NULLS NOT DISTINCT` clause that makes a unique index treat nulls as equal after all.

## Where else a null is special

Nulls sort somewhere, and in Postgres the default is last for an ascending sort:

```console runnable
$ psql -c "SELECT pages FROM books ORDER BY pages"
 pages 
-------
   204
   224
   304
   412
      
(5 rows)
```

That is the ORDER BY lesson later in this module, together with `NULLS FIRST`. DISTINCT, on the other hand, treats two nulls as the same value and collapses them, which is the opposite of what `=` did at the top of this lesson:

```console runnable
$ psql -c "SELECT DISTINCT author IS NULL AS missing FROM books ORDER BY 1"
 missing 
---------
 f
 t
(2 rows)
```

Grouping, joining and indexing each have their own answer to the same question, and each is covered where it belongs: [[grouping-and-aggregates]], [[joins]] and [[indexes]].

## The other two engines

SQLite implements three-valued logic the same way, printing an unknown as an empty column, and names the type of a bare null:

```console runnable
$ sqlite3 ":memory:" "SELECT NULL AND 0, NULL AND 1, NULL OR 1, typeof(NULL);"
0||1|null
```

It also spells null-safe equality with the plain word `IS`, which in SQLite compares two values and never returns unknown:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a int); INSERT INTO t VALUES (1),(NULL); SELECT count(*) FROM t WHERE a IS NOT 1;"
1
```

MySQL agrees on the logic and spells null-safe equality `<=>`:

```console runnable
$ mysql learner -N -B -e "SELECT NULL AND 0, NULL AND 1, NULL OR 1, ISNULL(NULL)"
0	NULL	1	1
```

```console runnable
$ mysql learner -N -B -e "SELECT NULL <=> NULL, NULL = NULL IS NULL"
1	1
```

And it agrees on NOT IN, which fails there for the same reason:

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS b; CREATE TABLE b (id int); INSERT INTO b VALUES (1),(2),(3); SELECT count(*) FROM b WHERE id NOT IN (1, NULL)"
0
```

The one engine that really does differ is Oracle, which stores a zero-length string as a null and so cannot tell an empty value from a missing one. Code that has to run on both treats the two as interchangeable, which is a cost worth knowing about before you port anything; [[other-engines]] has the comparison in full.

```quiz
id: null-equals-null
question: "What does `SELECT count(*) FROM books WHERE author = NULL` return over a table whose fourth row has no author?"
options:
  - text: 0, because a comparison with null is unknown and unknown rows are dropped
    correct: true
    why: Equality asks about values. With nothing on one side there is no answer, and WHERE keeps only true.
  - text: 1, the row with no author
    why: That is what IS NULL returns. The equality never matches it.
  - text: 4, every row that has an author
    why: No row matches at all, whatever it holds.
  - text: An error, since NULL is not a value of type text
    why: It is a legal expression; it is only never true.
explain: Nothing in the statement is wrong enough to report, which is why this one survives code review.
```

```quiz
id: null-not-in-list
question: "`WHERE id NOT IN (1, NULL)` over five rows returns how many?"
options:
  - text: None, because NOT IN requires every element to compare unequal and one comparison is unknown
    correct: true
    why: NOT IN is <> ALL, so one unknown comparison makes the whole predicate unknown for every row.
  - text: Four, the rows whose id is not 1
    why: That is what the list without the null returns.
  - text: Five, because the null matches nothing and is ignored
    why: A null in the list is ignored by IN, not by NOT IN.
  - text: An error about a null in the list
    why: The list is legal, and no diagnostic is produced.
explain: The symmetry is the thing to remember. IN survives a null in the list; NOT IN does not.
```

```quiz
id: null-aggregates
question: Over a five-row table whose page count is missing in one row, which pair is correct?
options:
  - text: count(*) is 5 and count(pages) is 4
    correct: true
    why: count(*) counts rows; every other aggregate, count of a column included, skips nulls.
  - text: Both are 5, since count never skips anything
    why: Only count(*) counts rows regardless of content.
  - text: Both are 4, since the row with a null is not counted
    why: The row exists, so count(*) counts it.
  - text: count(*) is 5 and sum(pages) is null, because one input is null
    why: sum skips the null input and adds the other four.
explain: The difference between the two counts is the cheapest completeness check there is, one column at a time.
```

```mistakes
- **Writing `= NULL` or `<> NULL`.** Both are unknown for every row, so the filter returns nothing and says nothing. Use IS NULL and IS NOT NULL.
- **Trusting a filter and its negation to cover the table.** They cover it only when the column has no nulls. Compare the two counts against the total before believing either.
- **Using NOT IN against anything that might contain a null.** One null empties the result. NOT EXISTS, or a list you have filtered, is the fix.
- **Reading an empty column in psql as an empty string.** An empty string and a null print identically. Ask with IS NULL, or wrap the column in quote_nullable.
- **Expecting avg to divide by the row count.** It divides by the number of non-null inputs. If you need the other denominator, write the division.
- **Expecting sum to return zero for no rows.** It returns null. coalesce it where a report would add it to something.
- **Assuming a unique constraint stops duplicate nulls.** It does not, unless it was declared NULLS NOT DISTINCT. Nor does a check constraint reject a null, since its condition comes out unknown rather than false.
```

## Practice

```task
id: null-the-four-answers
title: Four expressions, and what they come back as
goal: |
  The button below creates the `books` table in your `learner` database and empties the working folder.

  Write `answers.txt` with one line per expression, as `name|value`, in this order, using the value exactly as psql prints it with `-tA`. An unknown answer prints as nothing at all, so its line ends at the pipe.

  - `eq`: `NULL = NULL`
  - `ne`: `NULL <> NULL`
  - `isnull`: `NULL IS NULL`
  - `distinct`: `NULL IS DISTINCT FROM NULL`
folder: /home/learner/lab/querying-rows/three-valued
setup: |
  d=/home/learner/lab/querying-rows/three-valued
  @include shared/books-table.sh
hints:
  - 'Run each expression on its own first. Two of the four print an empty line.'
  - 'psql -tAc strips the heading and the row count, which is what makes the empty answer visible as an empty line.'
  - 'Build each line with the label, a pipe and the value, not by hand.'
checks:
  - name: The four answers are the ones the server gives
    run: cd /home/learner/lab/querying-rows/three-valued && test -s answers.txt && test "$(cat answers.txt)" = "$(psql -tAc 'SELECT label || $$|$$ || CASE WHEN v IS NULL THEN $$$$ WHEN v THEN $$t$$ ELSE $$f$$ END FROM (VALUES (1, $$eq$$, (NULL = NULL)), (2, $$ne$$, (NULL <> NULL)), (3, $$isnull$$, (NULL IS NULL)), (4, $$distinct$$, (NULL IS DISTINCT FROM NULL))) AS t(ord, label, v) ORDER BY ord')" && cat answers.txt
    expect: |
      eq|
      ne|
      isnull|t
      distinct|f
solution: |
  cd ~/lab/querying-rows/three-valued
  : > answers.txt
  printf 'eq|%s\n' "$(psql -tAc 'SELECT NULL = NULL')" >> answers.txt
  printf 'ne|%s\n' "$(psql -tAc 'SELECT NULL <> NULL')" >> answers.txt
  printf 'isnull|%s\n' "$(psql -tAc 'SELECT NULL IS NULL')" >> answers.txt
  printf 'distinct|%s\n' "$(psql -tAc 'SELECT NULL IS DISTINCT FROM NULL')" >> answers.txt
  cat answers.txt
```

```task
id: null-the-missing-row
title: The row that is in neither half
goal: |
  The button below creates the same `books` table and empties a second folder.

  A report splits the books by length at 300 pages, and its two halves do not add up to five.

  Write three files, each holding ids one per line in id order:

  - `big.txt`: the ids with more than 300 pages.
  - `small.txt`: the ids with 300 pages or fewer.
  - `missing.txt`: the ids that neither of those two filters returned.

  Then write `counts.txt`, one line, as `big|small|missing|total`, with the four numbers separated by pipes.
folder: /home/learner/lab/querying-rows/halves
setup: |
  d=/home/learner/lab/querying-rows/halves
  @include shared/books-table.sh
hints:
  - 'Two and two is four, and the table has five rows. One row answers neither predicate.'
  - 'NOT (pages > 300) does not find it either, because negating an unknown leaves it unknown.'
  - 'IS NULL finds it directly, and so does (pages > 300) IS NOT TRUE combined with the other half.'
checks:
  - name: The two halves are the rows with a page count
    run: cd /home/learner/lab/querying-rows/halves && test -s big.txt && test -s small.txt && test "$(cat big.txt; echo --; cat small.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE pages > 300 ORDER BY id'; echo --; psql -tAc 'SELECT id FROM books WHERE pages <= 300 ORDER BY id')" && cat big.txt small.txt
    expect: |
      1
      3
      2
      5
  - name: The row in neither half is the one with no page count
    run: cd /home/learner/lab/querying-rows/halves && test -s missing.txt && test "$(cat missing.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE pages IS NULL ORDER BY id')" && cat missing.txt
    expect: "4"
  - name: The counts show where the fifth row went
    run: cd /home/learner/lab/querying-rows/halves && test -s counts.txt && cat counts.txt
    expect: "2|2|1|5"
solution: |
  cd ~/lab/querying-rows/halves
  psql -tAc 'SELECT id FROM books WHERE pages > 300 ORDER BY id' > big.txt
  psql -tAc 'SELECT id FROM books WHERE pages <= 300 ORDER BY id' > small.txt
  psql -tAc 'SELECT id FROM books WHERE pages IS NULL ORDER BY id' > missing.txt
  psql -tAc 'SELECT count(*) FILTER (WHERE pages > 300) || $$|$$ || count(*) FILTER (WHERE pages <= 300) || $$|$$ || count(*) FILTER (WHERE pages IS NULL) || $$|$$ || count(*) FROM books' > counts.txt
  cat big.txt small.txt missing.txt counts.txt
```

```task
id: null-fix-the-exclusion
title: An exclusion list with a hole in it
goal: |
  The button below creates the same `books` table and empties a third folder.

  Somebody excluded two books with `WHERE id NOT IN (1, 3, NULL)` and got an empty report.

  Write three files:

  - `trap.txt`: one line, the number of rows their predicate returns.
  - `fixed.txt`: the ids their predicate was meant to return, one per line in id order, from a list with the null taken out.
  - `authors.txt`: one line, as `plain|distinct`, holding the number of rows matched by `author <> 'Lem'` and the number matched by `author IS DISTINCT FROM 'Lem'`.
folder: /home/learner/lab/querying-rows/exclusion
setup: |
  d=/home/learner/lab/querying-rows/exclusion
  @include shared/books-table.sh
hints:
  - 'Run their predicate first and look at the count before deciding what is wrong with it.'
  - 'NOT IN is <> ALL, so every element of the list has to compare unequal for a row to survive.'
  - 'One of the two author counts includes the book with no author, and that is the one an English sentence means.'
checks:
  - name: Their exclusion list returned nothing at all
    run: cd /home/learner/lab/querying-rows/exclusion && test -s trap.txt && test "$(cat trap.txt)" = "$(psql -tAc 'SELECT count(*) FROM books WHERE id NOT IN (1, 3, NULL)')" && cat trap.txt
    expect: "0"
  - name: The list without the null returns the other three books
    run: cd /home/learner/lab/querying-rows/exclusion && test -s fixed.txt && test "$(cat fixed.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE id NOT IN (1, 3) ORDER BY id')" && cat fixed.txt
    expect: |
      2
      4
      5
  - name: IS DISTINCT FROM matches the row the inequality drops
    run: cd /home/learner/lab/querying-rows/exclusion && test -s authors.txt && cat authors.txt
    expect: "3|4"
solution: |
  cd ~/lab/querying-rows/exclusion
  psql -tAc 'SELECT count(*) FROM books WHERE id NOT IN (1, 3, NULL)' > trap.txt
  psql -tAc 'SELECT id FROM books WHERE id NOT IN (1, 3) ORDER BY id' > fixed.txt
  psql -tAc "SELECT count(*) FILTER (WHERE author <> 'Lem') || '|' || count(*) FILTER (WHERE author IS DISTINCT FROM 'Lem') FROM books" > authors.txt
  cat trap.txt fixed.txt authors.txt
```
