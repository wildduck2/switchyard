---
id: scalar-and-row-subqueries
title: "Scalar and row subqueries"
summary: "The three shapes a query can take when it appears inside another one: a single value, a single row, and a table. The two rules a scalar subquery has to obey and the two errors it raises when it does not, the empty result that silently becomes null, row constructors and the field-by-field comparison they use, the derived table in FROM, and the difference in the plan between a subquery evaluated once and one evaluated per row."
minutes: 20
objectives:
  - Use a subquery as a scalar value in a select list, a predicate and an expression
  - Read the two errors a scalar subquery raises when it returns too many rows or columns
  - Explain why a scalar subquery over no rows is null rather than an error
  - Compare several columns at once with a row constructor, and say how the comparison treats nulls
  - Match a row against a row subquery, and against a set of rows with IN
  - Put a subquery in FROM as a derived table and reference its columns
  - Tell an InitPlan from a SubPlan in a plan, and say how many times each runs
sources:
  - title: "PostgreSQL subquery expressions"
    url: https://www.postgresql.org/docs/18/functions-subquery.html
  - title: "PostgreSQL row and array comparisons"
    url: https://www.postgresql.org/docs/18/functions-comparisons.html
resources:
  - title: "PostgreSQL scalar subqueries"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SQL-SYNTAX-SCALAR-SUBQUERIES
    kind: reference
  - title: "PostgreSQL row constructors"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SQL-SYNTAX-ROW-CONSTRUCTORS
    kind: reference
---

A `SELECT` is an expression that produces a table. Wherever SQL expects a value, a row or a table,
you can write a parenthesised `SELECT` instead and the server will run it and use what comes back.
That one idea covers every subquery in the language, and the only thing that changes between the
cases is how much of the result is allowed through.

- Where a **value** is expected, the subquery must return at most one row and exactly one column.
- Where a **row** is expected, it must return at most one row, and the column count has to match.
- Where a **table** is expected, in the `FROM` list, anything goes.

This lesson is the first two of those, plus the derived table, plus the one thing about subqueries
that shows up in plans rather than in results.

## The table

Five books by three authors, in the home directory.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS book CASCADE" \
  -c "CREATE TABLE book (id int PRIMARY KEY, title text, author text, year int, pages int)" \
  -c "INSERT INTO book VALUES (1,'quiet dawn','ida',1998,210),(2,'long road','ida',2004,340),(3,'blue hour','jon',2011,150),(4,'north wind','kit',1998,420),(5,'small fires','jon',2020,280)"
$ psql -q -c "ANALYZE book"
$ psql -c "select * from book order by id"
 id |    title    | author | year | pages 
----+-------------+--------+------+-------
  1 | quiet dawn  | ida    | 1998 |   210
  2 | long road   | ida    | 2004 |   340
  3 | blue hour   | jon    | 2011 |   150
  4 | north wind  | kit    | 1998 |   420
  5 | small fires | jon    | 2020 |   280
(5 rows)
```

## A subquery as a value

A subquery in parentheses, returning one row and one column, is a **scalar subquery**. It behaves
exactly like a constant of that type, and it can go anywhere a constant can — including the select
list, where it is evaluated once and repeated on every output row:

```console runnable
$ psql -c "select title, pages, (select max(pages) from book) as top from book order by id"
    title    | pages | top 
-------------+-------+-----
 quiet dawn  |   210 | 420
 long road   |   340 | 420
 blue hour   |   150 | 420
 north wind  |   420 | 420
 small fires |   280 | 420
(5 rows)
```

In a predicate, which is the most common place for one:

```console runnable
$ psql -tA -F '|' -c "select title, pages from book where pages = (select max(pages) from book)"
north wind|420
```

This is the standard way to ask for the row holding an extreme value, and it is worth noticing why
it needs a subquery at all — `where pages = max(pages)` is rejected, because an aggregate cannot
appear in `WHERE`, and the aggregate has to be computed by a separate query over the whole table
before this one can filter with it.

And in ordinary arithmetic, since a scalar subquery is just a value:

```console runnable
$ psql -tA -c "select (select min(pages) from book) + (select max(pages) from book)"
570
```

Its type is the type of its one output column, which you can confirm the same way you would for any
expression:

```console runnable
$ psql -tA -F '|' -c "select pg_typeof((select max(pages) from book)), pg_typeof((select b from book b where b.id = 1))"
integer|book
```

The second one is a whole-row reference, which is covered further down.

## The two rules, and the two errors

A scalar subquery must return **one column**. Asking for two is caught when the statement is
parsed, before anything runs:

```console runnable
$ psql -c "select (select title, pages from book where id = 1)"
ERROR:  subquery must return only one column
LINE 1: select (select title, pages from book where id = 1)
               ^
```

It must also return **at most one row**, and that one cannot be checked in advance. The query is
planned, it starts running, and it fails the moment a second row arrives:

```console runnable
$ psql -c "select title from book where pages > (select pages from book where year = 1998)"
ERROR:  more than one row returned by a subquery used as an expression
```

Two books were published in 1998, so the subquery returns two rows and there is no single value to
compare against. This is the error that appears in production and not in testing, because it depends
on the data rather than on the query text — the same statement works perfectly until the day a
second matching row is inserted.

The fixes are to make the subquery return one row on purpose, usually with an aggregate:

```console runnable
$ psql -tA -c "select (select title from book order by pages desc limit 1)"
north wind
```

or to stop treating the result as a scalar at all and compare against the set instead, with `IN` or
`= ANY`, which is the next lesson.

## No rows is null

A scalar subquery that matches nothing is not an error. It evaluates to null:

```console runnable
$ psql -tA -F '|' -c "select (select pages from book where year = 1900) is null, coalesce((select pages from book where year = 1900), -1)"
t|-1
```

This is the quiet half of the pair. Too many rows is loud and stops the statement; no rows at all
slides a null into an expression that may well go on to produce a null result without anybody
noticing. If the absence of a match is meaningful, wrap the subquery in `coalesce` and decide what
it should mean.

## A subquery as a row

A **row constructor** builds a value out of several others. The keyword `ROW` is optional when
there are at least two fields, so `(a, b)` and `row(a, b)` are the same thing.

Two row values of the same shape compare field by field, left to right, stopping at the first pair
that differs — the same rule a dictionary uses for words:

```console runnable
$ psql -tA -F '|' -c "select row(1,2) < row(2,1), row('ida',2004) < row('jon',1998), row(1,2) = row(1,2)"
t|t|t
```

The second is the interesting one. `ida` sorts before `jon`, so the comparison is decided by the
first field and the years never matter, even though 2004 is after 1998. That is exactly the
behaviour wanted for a sort key or for keyset pagination, and exactly not the behaviour of two
separate comparisons joined with `AND`.

The shapes have to match:

```console runnable
$ psql -c "select row(1,2,3) > row(1,2)"
ERROR:  unequal number of entries in row expressions
LINE 1: select row(1,2,3) > row(1,2)
                          ^
```

Nulls follow the field-by-field rule too, which produces one genuinely surprising result:

```console runnable
$ psql -tA -F '|' -c "select (row(1,null) = row(1,2)) is null, row(1,null) = row(2,2), row(1,null) is null, row(null,null) is null"
t|f|f|t
```

Reading across: comparing `(1, null)` with `(1, 2)` is unknown, because the first fields match and
the second comparison involves a null. Comparing it with `(2, 2)` is **false**, not unknown — the
first fields already differ, so the answer is decided before the null is reached. And `IS NULL` on a
row value is true only when *every* field is null, which is why `(1, null)` is not null while
`(null, null)` is.

## Comparing several columns at once

Put a row constructor on the left and a subquery returning the same number of columns on the right,
and you can match a combination in one predicate:

```console runnable
$ psql -tA -F '|' -c "select title, author, year from book where (author, year) = (select author, year from book where id = 1)"
quiet dawn|ida|1998
```

The subquery here still has to return at most one row; it is a row subquery rather than a scalar
one, and the same error waits if it returns two.

Against a *set* of rows, use `IN`, which has no such restriction:

```console runnable
$ psql -tA -F '|' -c "select id, title from book where (author, year) in (select author, min(year) from book group by author) order by id"
1|quiet dawn
3|blue hour
4|north wind
```

Each author's earliest book, in one predicate, with no join and no window function. The grouped
subquery produces one row per author and the row comparison matches a book against its author's
pair. This pattern is worth keeping — it is the shortest correct answer to a whole family of
greatest-per-group questions.

## A subquery as a table

In the `FROM` list a subquery is a **derived table**, and nothing restricts its shape. Give it a
name and its columns are available like any other table's:

```console runnable
$ psql -tA -F '|' -c "select a.author, a.n from (select author, count(*) as n from book group by author) a where a.n > 1 order by a.author"
ida|2
jon|2
```

The alias used to be mandatory. Since PostgreSQL 16 it is optional, and a derived table without one
simply has no name to qualify its columns with:

```console runnable
$ psql -c "select * from (select author, count(*) from book group by author) order by author"
 author | count 
--------+-------
 ida    |     2
 jon    |     2
 kit    |     1
(3 rows)
```

Older servers, and other engines, raise an error about a subquery in `FROM` needing an alias, so
writing one is still the portable habit. A `VALUES` list behaves the same way, and names its columns
for you when you do not:

```console runnable
$ psql -c "select * from (values (1,'a'),(2,'b'))"
 column1 | column2 
---------+---------
       1 | a
       2 | b
(2 rows)
```

## The whole row as a value

A table's name used as an expression means the entire row, as a single composite value. Select one
of those through a subquery and it prints as a parenthesised list:

```console runnable
$ psql -tA -c "select (select b from book b where b.id = 1)"
(1,"quiet dawn",ida,1998,210)
```

It is one value of the composite type `book`, quoted where a field needs it, and a field can be
pulled back out with a dot — the extra parentheses are required so that the dot applies to the
composite rather than to a table name:

```console runnable
$ psql -tA -c "select ((select b from book b where b.id = 1)).title"
quiet dawn
```

This is the mechanism behind `count((a, b))` from [[grouping-and-aggregates]] and behind the
row-typed arguments that functions take.

## Once, or once per row

Two subqueries that look alike can cost very different amounts, and the plan says which is which.

A subquery that does not mention the outer query is **uncorrelated**. It has the same answer for
every row, so the planner lifts it out and evaluates it once, as an `InitPlan`:

```console runnable
$ psql -tAq -c "explain (costs off) select title from book where pages > (select avg(pages) from book)"
Seq Scan on book
  Filter: ((pages)::numeric > (InitPlan 1).col1)
  InitPlan 1
    ->  Aggregate
          ->  Seq Scan on book book_1
```

A subquery that refers to a column of the outer query is **correlated**. Its answer depends on the
row, so it becomes a `SubPlan` attached to the node that feeds it:

```console runnable
$ psql -tAq -c "explain (costs off) select title, (select count(*) from book c where c.author = b.author) from book b"
Seq Scan on book b
  SubPlan 1
    ->  Aggregate
          ->  Seq Scan on book c
                Filter: (author = b.author)
```

`EXPLAIN ANALYZE` counts the executions. Turn the timings and buffer lines off and the only numbers
left are rows and loops:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select title from book where pages > (select avg(pages) from book)"
Seq Scan on book (actual rows=2.00 loops=1)
  Filter: ((pages)::numeric > (InitPlan 1).col1)
  Rows Removed by Filter: 3
  InitPlan 1
    ->  Aggregate (actual rows=1.00 loops=1)
          ->  Seq Scan on book book_1 (actual rows=5.00 loops=1)
```

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select title, (select count(*) from book c where c.author = b.author) from book b"
Seq Scan on book b (actual rows=5.00 loops=1)
  SubPlan 1
    ->  Aggregate (actual rows=1.00 loops=5)
          ->  Seq Scan on book c (actual rows=1.80 loops=5)
                Filter: (author = b.author)
                Rows Removed by Filter: 3
```

`loops=1` against `loops=5`. The correlated form scanned the table once for every row of the outer
table, and `actual rows=1.80` is the average rows per loop rather than a total. On five rows that is
free; on five million it is the difference between a query that returns and one that does not, and
the usual rewrite is a join to a grouped derived table, which computes every author's count once:

```console runnable
$ psql -tAq -c "explain (costs off) select b.title, g.n from book b join (select author, count(*) as n from book group by author) g on g.author = b.author"
Hash Join
  Hash Cond: (b.author = g.author)
  ->  Seq Scan on book b
  ->  Hash
        ->  Subquery Scan on g
              ->  HashAggregate
                    Group Key: book.author
                    ->  Seq Scan on book
```

Two scans and a hash, whatever the row count. Correlated subqueries are covered properly two
lessons from here, and reading these plan nodes is the subject of
[[explain-and-the-planner]].

## A row on the left of an assignment

`UPDATE` accepts the same row syntax, assigning several columns from one subquery:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS shelf CASCADE" -c "CREATE TABLE shelf (id int PRIMARY KEY, label text, top int)" -c "INSERT INTO shelf VALUES (1,'a',NULL),(2,'b',NULL)"
$ psql -tAq -F '|' -c "update shelf set (label, top) = (select author, pages from book where id = 3) where id = 2 returning id, label, top"
2|jon|150
```

One subquery, two columns assigned, one scan. Written as two separate scalar subqueries it would be
two scans of `book`, and the two could in principle disagree if the data changed between them.

```quiz
id: sq-two-rules
question: "What are the two restrictions on a subquery used where a single value is expected?"
options:
  - text: "At most one row, and exactly one column"
    correct: true
  - text: "Exactly one row, and at most one column"
  - text: "At most one row, with any number of columns"
  - text: "There are none; the server takes the first row and the first column"
explain: "Zero rows is allowed and yields null; two rows is an error. Two columns is an error too, and that one is caught at parse time rather than at run time."
```

```quiz
id: sq-two-row-error
question: "Why is the two-rows error dangerous in a way the two-columns error is not?"
options:
  - text: "It depends on the data, so the same statement can work for a year and then fail"
    correct: true
  - text: "It cannot be caught, because the server does not report it"
  - text: "It silently returns the first row instead of failing"
  - text: "It is raised by the client rather than the server"
explain: "The column count is fixed by the query text and is rejected when the statement is parsed. The row count is a property of the data, so the failure arrives with the insert that creates the second matching row."
```

```quiz
id: sq-no-rows
question: "A scalar subquery in a select list matches no rows. What does that column contain?"
options:
  - text: "null, with no error and no warning"
    correct: true
  - text: "Zero, since there was nothing to add up"
  - text: "An empty string"
  - text: "Nothing; the outer row is dropped"
explain: "An empty scalar subquery is null, which then flows into whatever expression contains it. Wrap it in coalesce when the absence of a match should mean something specific."
```

```quiz
id: sq-row-compare
question: "What does `row(1, null) = row(2, 2)` evaluate to?"
options:
  - text: "false, because the first fields already differ and the comparison stops there"
    correct: true
  - text: "null, because one of the fields is null"
  - text: "true, because nulls are ignored in a row comparison"
  - text: "An error, because a null may not appear in a row constructor"
explain: "The comparison runs field by field and stops at the first pair that decides it. The null is never reached, so the answer is a definite false. Comparing the same value with row(1, 2) would be unknown, because there the first fields match."
```

```quiz
id: sq-row-is-null
question: "When is `IS NULL` true for a row value?"
options:
  - text: "Only when every field of the row is null"
    correct: true
  - text: "When any field of the row is null"
  - text: "Never, since a constructed row always exists"
  - text: "When the row has no fields"
explain: "This is the rule behind count of a row constructor counting a row whose every column is null. The constructed value exists, so count sees something, while IS NULL on it answers true."
```

```quiz
id: sq-derived-table
question: "What is different about a subquery written in the FROM list?"
options:
  - text: "It may return any number of rows and columns, because a table is what FROM expects"
    correct: true
  - text: "It must still return one row, like a scalar subquery"
  - text: "It may not contain an aggregate"
  - text: "It is evaluated once for each row of the outer query"
explain: "FROM expects a table and a subquery produces one, so no restriction applies. The alias was mandatory before PostgreSQL 16 and is still the portable habit."
```

```quiz
id: sq-initplan-subplan
question: "In a plan, what distinguishes an InitPlan from a SubPlan?"
options:
  - text: "An InitPlan does not depend on the outer row, so it runs once; a SubPlan does, so it runs per row"
    correct: true
  - text: "An InitPlan runs before planning and a SubPlan runs after it"
  - text: "An InitPlan is a subquery in FROM and a SubPlan is one in WHERE"
  - text: "An InitPlan is always a sequential scan"
explain: "The distinction is correlation. EXPLAIN ANALYZE makes it concrete with the loops counter, which reads one for an InitPlan and the outer row count for a SubPlan."
```

```mistakes
- mistake: "Writing a scalar subquery that happens to return one row today"
  fix: "Decide what should happen when it returns two, and encode it — an aggregate, a LIMIT with an ORDER BY that breaks ties, or a switch to IN against the set. A subquery that is scalar only by luck fails on an insert, not on a deploy."
- mistake: "Reading a null result as nothing being wrong"
  fix: "A scalar subquery over no rows is null, and null spreads through arithmetic and comparisons without complaint. Use coalesce, or an explicit IS NULL test, wherever the empty case is meaningful."
- mistake: "Replacing a row comparison with two comparisons joined by AND"
  fix: "They are different. A row comparison is lexicographic, deciding on the first field that differs, which is what a sort key or a pagination cursor needs. Two ANDed comparisons require both to hold at once."
- mistake: "Expecting IS NULL on a row value to be true when one field is null"
  fix: "It is true only when every field is null. Test the individual field, or use IS NOT DISTINCT FROM when you want a null to compare equal to a null."
- mistake: "Leaving a correlated subquery in a select list over a large table"
  fix: "Read the plan. A SubPlan with loops equal to the outer row count is one execution per row; the usual rewrite is a join against a grouped derived table, which computes the whole answer once."
- mistake: "Assigning several columns in UPDATE with several scalar subqueries"
  fix: "Use the row form, with one parenthesised list of columns and one subquery. It is one scan instead of several, and the values cannot disagree with each other."
- mistake: "Relying on a derived table in FROM having no alias"
  fix: "PostgreSQL 16 and later allow it, earlier versions and several other engines do not. Writing the alias costs two characters and keeps the query portable."
```

## Practice

```task
id: sq-as-a-value
title: "A query standing in for a value"
goal: |
  In `/home/learner/lab/subqueries/value`, the setup has created `track (id, album, name, secs)`
  with five tracks across two albums.

  1. Write `top.txt`: one line per track, `name|secs|longest`, in id order, where the third field is
     the longest track length in the whole table repeated on every line.
  2. Write `pick.txt`: one line, `album|name|secs`, for the track whose length is that longest one.
  3. Write `none.txt`: one line, `a|b`, over an album that does not exist — whether a subquery
     asking for its track length is null, and that same subquery with minus one substituted.
  4. Write `two.txt`: run a query whose subquery returns both of the dawn album's track lengths
     where one value is expected, send both streams through a counter, and leave the count of lines
     complaining that more than one row was returned. The file should contain `1`.
folder: /home/learner/lab/subqueries/value
setup: |
  mkdir -p /home/learner/lab/subqueries/value
  rm -f /home/learner/lab/subqueries/value/*.txt
  psql -q -c "DROP TABLE IF EXISTS track CASCADE" \
    -c "CREATE TABLE track (id int PRIMARY KEY, album text, name text, secs int)" \
    -c "INSERT INTO track VALUES (1,'dawn','intro',95),(2,'dawn','drift',210),(3,'dusk','ember',150),(4,'dusk','ash',330),(5,'dusk','coda',120)"
  psql -q -c "ANALYZE track"
hints:
  - "A parenthesised SELECT returning one row and one column can appear anywhere a constant can."
  - "coalesce takes the subquery as its first argument and the substitute as its second."
  - "An error goes to the standard error stream, so redirect it with 2>&1 before the pipe that counts."
checks:
  - name: "One value, repeated on every row"
    run: cat /home/learner/lab/subqueries/value/top.txt
    expect: |
      intro|95|330
      drift|210|330
      ember|150|330
      ash|330|330
      coda|120|330
  - name: "The row holding the extreme"
    run: cat /home/learner/lab/subqueries/value/pick.txt
    expect: "dusk|ash|330"
  - name: "Nothing matched, so the value is null"
    run: cat /home/learner/lab/subqueries/value/none.txt
    expect: "t|-1"
  - name: "Two rows where one was expected"
    run: cat /home/learner/lab/subqueries/value/two.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/value
  psql -tA -F '|' -c "select name, secs, (select max(secs) from track) from track order by id" > top.txt
  psql -tA -F '|' -c "select album, name, secs from track where secs = (select max(secs) from track)" > pick.txt
  psql -tA -F '|' -c "select (select secs from track where album = 'noon') is null, coalesce((select secs from track where album = 'noon'), -1)" > none.txt
  psql -c "select name from track where secs > (select secs from track where album = 'dawn')" 2>&1 | grep -c 'more than one row returned by a subquery used as an expression' > two.txt
  cat top.txt pick.txt none.txt two.txt
```

```task
id: sq-as-a-row
title: "Several columns compared at once"
goal: |
  In `/home/learner/lab/subqueries/row`, the setup has created the same `track` table.

  1. Write `match.txt`: one line, `id|name`, for the track whose album and length together equal
     those of track 3, found with a single comparison rather than two.
  2. Write `lex.txt`: one line, `a|b|c`, three comparisons of row values — the pair one and two
     against the pair two and one, the pair of the text dawn with 330 against the pair of the text
     dusk with 95, and the pair one and two against itself.
  3. Write `nulls.txt`: one line, `a|b|c|d` — whether comparing the pair of one and null with the
     pair one and two is unknown, the result of comparing it with the pair two and two, whether the
     pair one and null is null, and whether the pair of two nulls is null.
  4. Write `pair.txt`: `id|name` for the shortest track of each album, in id order, matched with one
     row comparison against a grouped subquery.
folder: /home/learner/lab/subqueries/row
setup: |
  mkdir -p /home/learner/lab/subqueries/row
  rm -f /home/learner/lab/subqueries/row/*.txt
  psql -q -c "DROP TABLE IF EXISTS track CASCADE" \
    -c "CREATE TABLE track (id int PRIMARY KEY, album text, name text, secs int)" \
    -c "INSERT INTO track VALUES (1,'dawn','intro',95),(2,'dawn','drift',210),(3,'dusk','ember',150),(4,'dusk','ash',330),(5,'dusk','coda',120)"
  psql -q -c "ANALYZE track"
hints:
  - "The keyword ROW is optional once there are two or more fields, so a parenthesised list is a row value."
  - "A row comparison stops at the first pair of fields that decides it, which is why a null after that point never matters."
  - "IN accepts a subquery returning as many columns as the row on its left, and any number of rows."
checks:
  - name: "One comparison over two columns"
    run: cat /home/learner/lab/subqueries/row/match.txt
    expect: "3|ember"
  - name: "Field by field, left to right"
    run: cat /home/learner/lab/subqueries/row/lex.txt
    expect: "t|t|t"
  - name: "Where the null matters and where it does not"
    run: cat /home/learner/lab/subqueries/row/nulls.txt
    expect: "t|f|f|t"
  - name: "The shortest track of each album"
    run: cat /home/learner/lab/subqueries/row/pair.txt
    expect: |
      1|intro
      5|coda
solution: |
  cd /home/learner/lab/subqueries/row
  psql -tA -F '|' -c "select id, name from track where (album, secs) = (select album, secs from track where id = 3)" > match.txt
  psql -tA -F '|' -c "select row(1,2) < row(2,1), row('dawn',330) < row('dusk',95), row(1,2) = row(1,2)" > lex.txt
  psql -tA -F '|' -c "select (row(1,null) = row(1,2)) is null, row(1,null) = row(2,2), row(1,null) is null, row(null,null) is null" > nulls.txt
  psql -tA -F '|' -c "select id, name from track where (album, secs) in (select album, min(secs) from track group by album) order by id" > pair.txt
  cat match.txt lex.txt nulls.txt pair.txt
```

```task
id: sq-as-a-table
title: "A query standing in for a table, and what it costs"
goal: |
  In `/home/learner/lab/subqueries/table`, the setup has created the same `track` table.

  1. Write `grp.txt`: one line per track, `name|n`, in id order, where the second field is the number
     of tracks on that track's album, obtained by joining to a grouped subquery in the FROM list.
  2. Write `whole.txt`: one line, `a|b`, the whole of row 2 as a single composite value, and then
     just its name field pulled out of that same composite.
  3. Write `plans.txt`: one line, `a|b`, the number of plan lines that begin a node named InitPlan in
     the plan of a query comparing the length against the table's average, and the number that begin
     one named SubPlan in the plan of a query selecting a per-album count for each row. Use
     `explain (costs off)` and count lines that start with exactly two spaces and the name.
  4. Write `loops.txt`: the number of lines in the analysed plan of that second query reporting five
     loops. Run it with `explain (analyze, timing off, summary off, costs off, buffers off)`.
folder: /home/learner/lab/subqueries/table
setup: |
  mkdir -p /home/learner/lab/subqueries/table
  rm -f /home/learner/lab/subqueries/table/*.txt
  psql -q -c "DROP TABLE IF EXISTS track CASCADE" \
    -c "CREATE TABLE track (id int PRIMARY KEY, album text, name text, secs int)" \
    -c "INSERT INTO track VALUES (1,'dawn','intro',95),(2,'dawn','drift',210),(3,'dusk','ember',150),(4,'dusk','ash',330),(5,'dusk','coda',120)"
  psql -q -c "ANALYZE track"
hints:
  - "A subquery in FROM is a table, so give it an alias and join to it on the grouping column."
  - "A table name used as an expression is the whole row, and a field comes out of it with a dot once the composite is wrapped in its own parentheses."
  - "The node lines in a plan are indented; the two subquery node names sit two spaces in."
checks:
  - name: "Each track with its album's size"
    run: cat /home/learner/lab/subqueries/table/grp.txt
    expect: |
      intro|2
      drift|2
      ember|3
      ash|3
      coda|3
  - name: "A whole row, and one field of it"
    run: cat /home/learner/lab/subqueries/table/whole.txt
    expect: '(2,dawn,drift,210)|drift'
  - name: "One of each kind of subquery node"
    run: cat /home/learner/lab/subqueries/table/plans.txt
    expect: "1|1"
  - name: "The correlated one ran once per outer row"
    run: cat /home/learner/lab/subqueries/table/loops.txt
    expect: "2"
solution: |
  cd /home/learner/lab/subqueries/table
  psql -tA -F '|' -c "select t.name, g.n from track t join (select album, count(*) as n from track group by album) g on g.album = t.album order by t.id" > grp.txt
  psql -tA -F '|' -c "select (select t from track t where t.id = 2), ((select t from track t where t.id = 2)).name" > whole.txt
  a=$(psql -tAq -c "explain (costs off) select name from track where secs > (select avg(secs) from track)" | grep -c '^  InitPlan')
  b=$(psql -tAq -c "explain (costs off) select name, (select count(*) from track c where c.album = t.album) from track t" | grep -c '^  SubPlan')
  echo "$a|$b" > plans.txt
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select name, (select count(*) from track c where c.album = t.album) from track t" | grep -c 'loops=5' > loops.txt
  cat grp.txt whole.txt plans.txt loops.txt
```
