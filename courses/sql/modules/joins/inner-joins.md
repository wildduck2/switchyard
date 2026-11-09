---
id: inner-joins
title: "Inner joins"
summary: "The inner join as the product of two tables with a condition applied to it: the row arithmetic that explains every result you will ever get, the ON clause and why it is the same as WHERE for an inner join but not for any other, the null that matches nothing including itself, qualified names and the ambiguous-column error, three tables in a chain and the duplicate rows a one-to-many leg produces, joins on something other than equality, and the plan that shows the server choosing how to do it."
minutes: 25
objectives:
  - Write an inner join with JOIN and ON, and read its result as a filtered product
  - Predict the number of rows a join returns from the number of matches, not from the table sizes
  - Say why a row whose key is null never appears in an inner join
  - Use table aliases, and fix an ambiguous column reference
  - Explain why ON and WHERE are interchangeable for an inner join and nowhere else
  - Chain three tables, and recognise the duplicate rows a one-to-many leg produces
  - Join on a range or an inequality rather than on equality
  - Read a join plan and name the join node
sources:
  - title: "PostgreSQL joined tables"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-JOIN
  - title: "PostgreSQL SELECT, the FROM clause"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-FROM
resources:
  - title: "SQLite query planner, joins"
    url: https://www.sqlite.org/optoverview.html
    kind: reference
    note: "How a planner with only nested loops turns a join into an index lookup."
  - title: "MySQL JOIN clause"
    url: https://dev.mysql.com/doc/refman/8.4/en/join.html
    kind: reference
    note: "Where MySQL's grammar differs, including the JOIN with no ON that PostgreSQL rejects."
---

A join is one idea with a lot of syntax around it: take every pair of rows from two tables, keep the pairs that satisfy a condition. Everything else in this module is a variation on which pairs you keep and what happens to the rows that pair with nothing.

Two tables for the whole module, with one deliberate flaw in the data:

```console runnable
$ psql -c "create table authors (id int primary key, name text, country text); create table books (id int primary key, author_id int references authors(id), title text, year int); insert into authors values (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt'); insert into books values (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,null,'Anon',2018)"
CREATE TABLE
CREATE TABLE
INSERT 0 3
INSERT 0 4
$ psql -q -c "ANALYZE authors" -c "ANALYZE books"
```

Three authors, four books. Ana wrote two, Bo wrote one, Cy wrote none, and one book has no author at all.

## The filtered product

```console runnable
$ psql -c "select a.name, b.title, b.year from authors a join books b on b.author_id = a.id order by a.name, b.title"
 name | title | year
------+-------+------
 ana  | Reefs | 2021
 ana  | Tides | 2019
 bo   | Dunes | 2020
(3 rows)
```

Three rows out of three authors and four books. The arithmetic that explains it is worth doing once by hand:

```console runnable
$ psql -c "select count(*) as authors, (select count(*) from books) as books, (select count(*) from authors a cross join books b) as product, (select count(*) from authors a join books b on b.author_id = a.id) as joined from authors"
 authors | books | product | joined
---------+-------+---------+--------
       3 |     4 |      12 |      3
(1 row)
```

Twelve possible pairs, three of which satisfy the condition. That is the definition of an inner join, and it is also the only model you need to predict a result: **the row count is the number of matching pairs**, not the size of either table. A join of a 10-row table to a 1000-row table can return 0 rows or 10000; nothing about the inputs says which.

The server does not actually build the twelve pairs and throw nine away — it picks an algorithm that finds the matches directly — but the answer is defined as if it did, and reasoning that way is never wrong.

## ON, and the older comma form

```console runnable
$ psql -c "select a.name, b.title from authors a, books b where b.author_id = a.id order by a.name, b.title"
 name | title
------+-------
 ana  | Reefs
 ana  | Tides
 bo   | Dunes
(3 rows)
```

Identical. The comma in a `FROM` clause is a cross join, and the `WHERE` filters it, which is the same filtered product by another name. The comma form is pre-1992 SQL and still legal, and there are two good reasons not to write it: an inner join written that way looks exactly like an accidental product until you read the `WHERE`, and the form does not extend to outer joins at all.

For an inner join the condition can go in either clause and the answer is the same:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors a join books b on b.author_id = a.id and b.year > 2019), (select count(*) from authors a join books b on b.author_id = a.id where b.year > 2019)"
2|2
```

This equivalence is specific to inner joins. Moving a condition from `ON` to `WHERE` in a `LEFT JOIN` changes the answer, every time, and that is the single most common join bug, and the next lesson is where it bites. Writing the join condition in `ON` and the row filters in `WHERE` keeps the habit right for when it matters.

## The null that matches nothing

Anon has no author, and it is simply absent:

```console runnable
$ psql -c "select b.title, a.name from books b join authors a on a.id = b.author_id where b.title = 'Anon'"
 title | name
-------+------
(0 rows)
```

`a.id = b.author_id` with a null on the right is null, not true, so no pair survives. This is the three-valued logic of [[filtering-in-depth]] arriving in a new place, and the consequence is worth stating plainly: **an inner join silently drops rows whose key is null**. A report counting books by author will not mention Anon, and nothing in the output says a book is missing. Checking for them is one query, and the next lesson has it.

## Aliases, and the ambiguous column

Both tables have a column called `id`, so an unqualified reference has to be refused:

```console runnable
$ psql -c "select id from authors a join books b on b.author_id = a.id"
ERROR:  column reference "id" is ambiguous
LINE 1: select id from authors a join books b on b.author_id = a.id
               ^
```

The fix is a qualified name — `a.id` or `b.id`. The single-letter aliases above are the usual style for a join of two or three tables; past that, short meaningful names read better than `a`, `b`, `c`, `d`. An alias also replaces the table name entirely: once you write `authors a`, the name `authors` is no longer available in that query.

`select *` works but is rarely what you want, because it returns both tables whole, including the key twice:

```console runnable
$ psql -c "select * from authors a join books b on b.author_id = a.id order by b.id limit 1"
 id | name | country | id | author_id | title | year
----+------+---------+----+-----------+-------+------
  1 | ana  | pt      | 10 |         1 | Tides | 2019
(1 row)
```

Seven columns, two of them called `id`. A client library reading that result by column name gets whichever one it gets. Name the columns you want.

## Three tables, and the rows that multiply

A third table, of sales per book and region:

```console runnable
$ psql -c "create table sales (book_id int, qty int, region text); insert into sales values (10,3,'eu'),(10,2,'us'),(11,5,'eu'),(12,1,'us')"
CREATE TABLE
INSERT 0 4
```

Joins chain left to right, each `ON` referring to anything already joined:

```console runnable
$ psql -c "select a.name, b.title, s.region, s.qty from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id order by a.name, b.title, s.region"
 name | title | region | qty
------+-------+--------+-----
 ana  | Reefs | eu     |   5
 ana  | Tides | eu     |   3
 ana  | Tides | us     |   2
 bo   | Dunes | us     |   1
(4 rows)
```

Ana now appears three times rather than two, because Tides sold in two regions. That is not a defect — each row is a real author-book-sale triple — but it is the thing that breaks aggregates:

```console runnable
$ psql -c "select a.name, count(*) as rows, sum(s.qty) as qty from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id group by a.name order by a.name"
 name | rows | qty
------+------+-----
 ana  |    3 |  10
 bo   |    1 |   1
(2 rows)
```

`sum(s.qty)` is right: ten units really were sold. But `count(*)` is 3, and anybody reading it as "Ana's books" is wrong — she has two. The fix in this case is to count the thing you mean:

```console runnable
$ psql -c "select a.name, count(distinct b.id) as books from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id group by a.name order by a.name"
 name | books
------+-------
 ana  |     2
 bo   |     1
(2 rows)
```

`count(distinct …)` works here and stops working the moment you need to sum a column from the duplicated side — `sum(b.pages)` over those three rows would count Tides twice. The last lesson of this module is the whole story on this, and the general answer, which belongs with [[grouping-and-aggregates]], is to aggregate before joining rather than after.

## Joining on something other than equality

Nothing requires `=`. A join to a list of bands:

```console runnable
$ psql -c "select b.title, b.year, d.label from books b join (values (2018,'older'),(2019,'older'),(2020,'recent'),(2021,'recent')) as d(y, label) on d.y = b.year order by b.title"
 title | year | label
-------+------+--------
 Anon  | 2018 | older
 Dunes | 2020 | recent
 Reefs | 2021 | recent
 Tides | 2019 | older
(4 rows)
```

Note that Anon appears here: this join is to the `VALUES` list, not to `authors`, and its `year` is not null. A join only drops rows on the condition it was given.

A table joined to itself with an inequality finds pairs within one table:

```console runnable
$ psql -c "select b1.title, b2.title from books b1 join books b2 on b1.author_id = b2.author_id and b1.year < b2.year order by b1.title"
 title | title
-------+-------
 Tides | Reefs
(1 row)
```

One pair: Ana's earlier book and her later one. The `<` makes each pair appear once rather than twice, which an `<>` would not. A later lesson in this module takes self joins further.

Inequality joins are also how you join to a range table — a price list valid between two dates, a tier whose bounds are columns — and the condition is then `on v between t.lo and t.hi`.

## The plan

```console runnable
$ psql -c "explain (costs off) select a.name, b.title from authors a join books b on b.author_id = a.id"
            QUERY PLAN
-----------------------------------
 Hash Join
   Hash Cond: (b.author_id = a.id)
   ->  Seq Scan on books b
   ->  Hash
         ->  Seq Scan on authors a
(5 rows)
```

A hash join: build a hash table of the smaller side, scan the larger side, probe. The server has three algorithms — hash join, merge join and nested loop — and chooses between them from the row estimates, the available indexes and the condition. An inequality join cannot be a hash join, because hashing answers only "equal"; that is why a join on `between` is slower than one on `=`, and why the fix is usually an index rather than a rewrite. [[explain-and-the-planner]] is where reading these properly belongs.

The important point for now is that the join you write does not name an algorithm. `JOIN … ON` is a statement of what you want, and the plan is the server's answer to how.

## The other two engines

Inner joins are the most portable thing in SQL:

```console runnable
$ sqlite3 ":memory:" "create table a (id int, name text); create table b (id int, a_id int, title text); insert into a values (1,'ana'),(2,'bo'),(3,'cy'); insert into b values (10,1,'Tides'),(11,1,'Reefs'),(12,2,'Dunes'),(13,null,'Anon'); select a.name, b.title from a join b on b.a_id = a.id order by a.name, b.title;"
ana|Reefs
ana|Tides
bo|Dunes
```

```console runnable
$ mysql learner -N -B -e "select a.name, b.title from au a join bk b on b.author_id = a.id order by a.name, b.title"
ana	Reefs
ana	Tides
bo	Dunes
```

Same rows, same nulls dropped. One grammar difference is worth knowing, because it turns a typo into a product rather than an error. PostgreSQL requires a condition:

```console runnable
$ psql -c "select count(*) from authors join books"
ERROR:  syntax error at end of input
LINE 1: select count(*) from authors join books
                                               ^
```

MySQL does not:

```console runnable
$ mysql learner -N -B -e "select count(*) from au a join bk b"
12
```

In MySQL, `JOIN` with no `ON` is a cross join, and `CROSS JOIN`, `JOIN` and `INNER JOIN` are all synonyms. A forgotten `ON` there produces the full product quietly. SQLite behaves the same way. PostgreSQL's refusal is the better default, and `CROSS JOIN` written out is how you say you meant it, which is the lesson after next. [[other-engines]] collects the rest of these differences.

```quiz
id: inner-row-count
question: "A 10-row table is inner joined to a 1000-row table. How many rows can the result have?"
options:
  - text: "Anything from 0 to 10000 — the count is the number of matching pairs, which neither table size predicts"
    correct: true
  - text: "Between 10 and 1000, since each row of the smaller table matches at least once"
  - text: "Exactly 1000, since the larger table drives the join"
  - text: "At most 1000, since a join cannot produce more rows than its largest input"
explain: "An inner join is the product filtered by the condition. With no matches it returns nothing; with every row of one side matching every row of the other it returns the full product. Sizes constrain only the maximum."
```

```quiz
id: inner-null-key
question: "A books table has one row whose author_id is null. It does not appear in `books JOIN authors ON authors.id = books.author_id`. Why, and what warns you?"
options:
  - text: "The comparison with null is null rather than true, so no pair survives — and nothing warns; the row is silently absent"
    correct: true
  - text: "The foreign key constraint excludes it from joins"
  - text: "It appears but with null columns from the other side, which the client hides"
  - text: "The join raises a warning about a null key that psql suppresses"
explain: "An inner join keeps only pairs for which the condition is true, and a comparison with null is unknown. A report built this way quietly omits every row with a null key, which is why counting them separately, or using an outer join, is worth the extra query."
```

```quiz
id: inner-on-vs-where
question: "Moving `b.year > 2019` from ON to WHERE leaves an inner join's result unchanged. Why is it still worth putting the join condition in ON?"
options:
  - text: "Because the equivalence holds only for inner joins — in an outer join the two give different answers, and the habit is what keeps that right"
    correct: true
  - text: "Because the planner can only use an index on a condition written in ON"
  - text: "Because WHERE is evaluated before the join and ON after it"
  - text: "Because a condition in WHERE forces a nested loop"
explain: "For an inner join, ON and WHERE are interchangeable: both filter the same product. For a LEFT JOIN, a condition in ON decides which rows match while one in WHERE discards the unmatched rows the join just preserved. Keeping join conditions in ON and row filters in WHERE means the query still means what you think when the join type changes."
```

```quiz
id: inner-fan-out
question: "After joining authors to books to sales, `count(*)` grouped by author gives 3 for an author with 2 books. What happened, and which fix is sound?"
options:
  - text: "One book sold in two regions, so its row appears twice; count(distinct b.id) counts books, and aggregating sales before the join is the general fix"
    correct: true
  - text: "The join produced a cartesian product; adding DISTINCT to the select list fixes it"
  - text: "count(*) counted the null row; count(b.id) fixes it"
  - text: "GROUP BY needs the book id as well, which restores the count"
explain: "Each row is a real author-book-sale triple, so nothing is wrong with the data. count(distinct b.id) answers the question asked here, but it does not help when you need to sum a column from the duplicated side — then the sale rows must be aggregated per book before being joined."
```

```quiz
id: inner-ambiguous
question: "`select id from authors a join books b on b.author_id = a.id` raises an ambiguous column reference. What does that tell you about `select *` on the same join?"
options:
  - text: "It succeeds and returns two columns both named id, so a client reading by name gets an arbitrary one"
    correct: true
  - text: "It raises the same error, since the duplicate name is the problem"
  - text: "It returns one id column, the join key, merged by the server"
  - text: "It returns the columns of the left table only"
explain: "Only an unqualified reference is ambiguous; the star expands to every column of both tables, duplicates and all. USING merges the key into one column, which is one of the reasons to prefer it, and naming your columns is the other."
```

```quiz
id: inner-mysql-no-on
question: "A query reading `FROM a JOIN b` with no ON clause behaves differently in PostgreSQL and MySQL. What happens in each?"
options:
  - text: "PostgreSQL raises a syntax error; MySQL treats it as a cross join and returns the full product"
    correct: true
  - text: "Both raise a syntax error, since ON is required by the standard"
  - text: "PostgreSQL returns the full product; MySQL raises"
  - text: "Both return an empty result, since no pair can satisfy a missing condition"
explain: "In MySQL, JOIN, INNER JOIN and CROSS JOIN are synonyms and the condition is optional, so a forgotten ON silently produces the product. PostgreSQL requires ON or USING for an inner join and makes you write CROSS JOIN to mean the product."
```

```mistakes
- **Predicting a join's row count from the table sizes.** It is the number of matching pairs. A one-to-many leg multiplies rows, and a missing match removes them.
- **Forgetting that an inner join drops null keys.** Nothing warns. Count them separately, or use an outer join when they matter.
- **Putting a join condition in WHERE out of habit.** Harmless for an inner join, wrong the day it becomes a LEFT JOIN.
- **Using the comma form for an inner join.** It reads like an accidental product, and it does not extend to outer joins.
- **`select *` across a join.** You get both keys and every column, with duplicate names a client resolves arbitrarily.
- **Reading `count(*)` after a one-to-many join as a count of the left table.** It counts result rows. Count the thing you mean, or aggregate before joining.
- **Assuming a forgotten ON is an error everywhere.** In MySQL and SQLite it is a cross join.
- **Expecting an inequality join to use a hash join.** Hashing answers equality only; a range condition wants an index.
```

## Practice

```task
id: inner-the-filtered-product
title: "The product, and the part of it that survives"
goal: |
  In `/home/learner/lab/joins/product`, the setup has created `authors` with three rows and `books`
  with four, one of which has a null `author_id`.

  1. Write `counts.txt`: one line, `a|b|c|d`, the number of rows in `authors`, in `books`, in their
     cross join, and in their inner join on `books.author_id = authors.id`.
  2. Write `pairs.txt`: one line per joined row, `name|title`, ordered by name then title.
  3. Write `orphan.txt`: one line, `a|b`, the number of books whose `author_id` is null, and the
     number of rows the inner join returns for the book titled `Anon`.
  4. Write `ambiguous.txt`: the number of lines reporting an ambiguous column reference, from
     selecting an unqualified `id` across the join.
folder: /home/learner/lab/joins/product
setup: |
  mkdir -p /home/learner/lab/joins/product
  rm -f /home/learner/lab/joins/product/*.txt
  psql -q -c "DROP TABLE IF EXISTS sales CASCADE" \
    -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)"
hints:
  - "Four scalar subqueries in one select put the four counts on one line."
  - "A comma in FROM is a cross join, and so is CROSS JOIN written out."
  - "Redirect stderr with `2>&1` and count the error with `grep -c 'is ambiguous'`."
checks:
  - name: "Two tables, their product and the part that matched"
    run: cat /home/learner/lab/joins/product/counts.txt
    expect: "3|4|12|3"
  - name: "Three surviving pairs"
    run: cat /home/learner/lab/joins/product/pairs.txt
    expect: |
      ana|Reefs
      ana|Tides
      bo|Dunes
  - name: "One book with no author, and no row for it"
    run: cat /home/learner/lab/joins/product/orphan.txt
    expect: "1|0"
  - name: "One ambiguous reference"
    run: cat /home/learner/lab/joins/product/ambiguous.txt
    expect: "1"
solution: |
  cd /home/learner/lab/joins/product
  psql -tA -F '|' -c "select (select count(*) from authors), (select count(*) from books), (select count(*) from authors a cross join books b), (select count(*) from authors a join books b on b.author_id = a.id)" > counts.txt
  psql -tA -F '|' -c "select a.name, b.title from authors a join books b on b.author_id = a.id order by a.name, b.title" > pairs.txt
  psql -tA -F '|' -c "select (select count(*) from books where author_id is null), (select count(*) from authors a join books b on b.author_id = a.id where b.title = 'Anon')" > orphan.txt
  psql -c "select id from authors a join books b on b.author_id = a.id" 2>&1 | grep -c 'is ambiguous' > ambiguous.txt
```

```task
id: inner-three-tables
title: "A third table, and the rows it multiplies"
goal: |
  In `/home/learner/lab/joins/chain`, the setup has created the same `authors` and `books`, plus
  `sales (book_id, qty, region)` holding two sales for book 10 and one each for books 11 and 12.

  1. Write `chain.txt`: one line per row of the three-table join, `name|title|region|qty`, ordered
     by name, then title, then region.
  2. Write `fan.txt`: one line per author who appears, `name|rows|qty`, where `rows` is `count(*)`
     over that join and `qty` is the sum of the quantities, ordered by name.
  3. Write `books.txt`: one line per author who appears, `name|books`, counting each author's
     distinct books over the same join, ordered by name.
  4. Write `why.txt`: one line, `a|b`, holding whether the row count of the explicit join equals
     that of the comma-and-WHERE form, and whether putting `b.year > 2019` in `ON` gives the same
     count as putting it in `WHERE`.
folder: /home/learner/lab/joins/chain
setup: |
  mkdir -p /home/learner/lab/joins/chain
  rm -f /home/learner/lab/joins/chain/*.txt
  psql -q -c "DROP TABLE IF EXISTS sales CASCADE" \
    -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "CREATE TABLE sales (book_id int, qty int, region text)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)" \
    -c "INSERT INTO sales VALUES (10,3,'eu'),(10,2,'us'),(11,5,'eu'),(12,1,'us')"
hints:
  - "Joins chain left to right, and each ON may refer to anything already joined."
  - "The author with two books appears three times, because one of them sold in two regions."
  - "`count(distinct b.id)` counts books where `count(*)` counts result rows."
checks:
  - name: "Four author-book-sale rows"
    run: cat /home/learner/lab/joins/chain/chain.txt
    expect: |
      ana|Reefs|eu|5
      ana|Tides|eu|3
      ana|Tides|us|2
      bo|Dunes|us|1
  - name: "A row count that is not a book count"
    run: cat /home/learner/lab/joins/chain/fan.txt
    expect: |
      ana|3|10
      bo|1|1
  - name: "The books themselves"
    run: cat /home/learner/lab/joins/chain/books.txt
    expect: |
      ana|2
      bo|1
  - name: "Two equivalences that hold for an inner join"
    run: cat /home/learner/lab/joins/chain/why.txt
    expect: "t|t"
solution: |
  cd /home/learner/lab/joins/chain
  psql -tA -F '|' -c "select a.name, b.title, s.region, s.qty from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id order by a.name, b.title, s.region" > chain.txt
  psql -tA -F '|' -c "select a.name, count(*), sum(s.qty) from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id group by a.name order by a.name" > fan.txt
  psql -tA -F '|' -c "select a.name, count(distinct b.id) from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id group by a.name order by a.name" > books.txt
  psql -tA -F '|' -c "select (select count(*) from authors a join books b on b.author_id = a.id) = (select count(*) from authors a, books b where b.author_id = a.id), (select count(*) from authors a join books b on b.author_id = a.id and b.year > 2019) = (select count(*) from authors a join books b on b.author_id = a.id where b.year > 2019)" > why.txt
```

```task
id: inner-not-equality
title: "Joins that are not equality"
goal: |
  In `/home/learner/lab/joins/conditions`, the setup has created the same `authors` and `books`.

  1. Write `labels.txt`: one line per book, `title|label`, joining `books` to a `VALUES` list
     holding the pairs 2018 and `older`, 2019 and `older`, 2020 and `recent`, 2021 and `recent`,
     on the year, ordered by title.
  2. Write `pairs.txt`: one line per pair, `earlier|later`, joining `books` to itself to find each
     pair of books by the same author where one year is below the other, ordered by the earlier
     title.
  3. Write `nojoin.txt`: the number of lines reporting a syntax error, from a join written with no
     `ON` clause at all.
  4. Write `plan.txt`: the number of lines of `explain (costs off)` for the inner join of `authors`
     and `books` that name a sequential scan.
folder: /home/learner/lab/joins/conditions
setup: |
  mkdir -p /home/learner/lab/joins/conditions
  rm -f /home/learner/lab/joins/conditions/*.txt
  psql -q -c "DROP TABLE IF EXISTS sales CASCADE" \
    -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)"
hints:
  - "A VALUES list in FROM needs an alias naming the derived table and its columns."
  - "Joining a table to itself needs two aliases; a `<` keeps each pair once where a `<>` would give both orders."
  - "The book with a null author still appears in step 1, because that join is not on the author."
checks:
  - name: "Every book given a band"
    run: cat /home/learner/lab/joins/conditions/labels.txt
    expect: |
      Anon|older
      Dunes|recent
      Reefs|recent
      Tides|older
  - name: "One earlier-later pair by the same author"
    run: cat /home/learner/lab/joins/conditions/pairs.txt
    expect: "Tides|Reefs"
  - name: "A join with no condition is refused"
    run: cat /home/learner/lab/joins/conditions/nojoin.txt
    expect: "1"
  - name: "Both tables scanned"
    run: cat /home/learner/lab/joins/conditions/plan.txt
    expect: "2"
solution: |
  cd /home/learner/lab/joins/conditions
  psql -tA -F '|' -c "select b.title, d.label from books b join (values (2018,'older'),(2019,'older'),(2020,'recent'),(2021,'recent')) as d(y, label) on d.y = b.year order by b.title" > labels.txt
  psql -tA -F '|' -c "select b1.title, b2.title from books b1 join books b2 on b1.author_id = b2.author_id and b1.year < b2.year order by b1.title" > pairs.txt
  psql -c "select count(*) from authors join books" 2>&1 | grep -c 'syntax error' > nojoin.txt
  psql -c "explain (costs off) select a.name, b.title from authors a join books b on b.author_id = a.id" | grep -c 'Seq Scan' > plan.txt
```
