---
id: cross-joins-and-products
title: "Cross joins and products"
summary: "The join with no condition: every row of one table paired with every row of the other, the arithmetic that predicts the count, the three ways to write it and the one that hides what it is, the grid you build on purpose so a report has a line for every combination including the empty ones, the accidental product that comes from a missing condition and the three symptoms that give it away, the plan with a join node and no condition under it, and why a product of two large tables is the one join that can take the server down."
minutes: 22
objectives:
  - Write a deliberate product with CROSS JOIN and predict its row count
  - Build a grid of every combination and left join the facts onto it
  - Recognise an accidental product from a row count, a total, or a plan
  - Explain why a cross join plus WHERE is an inner join
  - Read a plan whose join node has no condition under it
  - Say what a product costs when the tables are not tiny
sources:
  - title: "PostgreSQL joined tables"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-JOIN
  - title: "PostgreSQL set returning functions"
    url: https://www.postgresql.org/docs/18/functions-srf.html
resources:
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
    kind: reference
    note: "The row estimates this lesson reads out of a plan to catch a product before it runs."
  - title: "MySQL JOIN clause"
    url: https://dev.mysql.com/doc/refman/8.4/en/join.html
    kind: reference
    note: "Where CROSS JOIN, JOIN and INNER JOIN are documented as synonyms, which is why a forgotten ON is silent there."
---

A cross join has no condition. Every row of the left table is paired with every row of the right, and the result is the product — in the arithmetic sense, which is where the other name, Cartesian product, comes from.

It is the only join that can be written by accident, and the only one that can turn a fast query into one that never finishes. It is also genuinely useful about once a week, which is the part people miss.

The same tables as the rest of the module:

```console runnable
$ psql -c "select a.name, b.title from authors a cross join books b order by a.name, b.title limit 5"
 name | title
------+-------
 ana  | Anon
 ana  | Dunes
 ana  | Reefs
 ana  | Tides
 bo   | Anon
(5 rows)
```

Ana is paired with every book, including the ones she did not write, because nothing was asked about authorship.

## The arithmetic

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors), (select count(*) from books), (select count(*) from authors cross join books), (select count(*) from authors cross join books cross join sales)"
3|4|12|48
```

Three times four is twelve, and twelve times four is forty-eight. A product's row count is the product of its inputs' row counts, exactly, with no estimate involved: two tables of ten thousand rows each make a hundred million rows, and three of them make a trillion.

One case breaks the pattern in a useful way:

```console runnable
$ psql -c "create table empty_t (x int)"
CREATE TABLE
```

```console runnable
$ psql -tA -c "select count(*) from authors cross join empty_t"
0
```

Anything times zero is zero. A report that suddenly returns nothing is sometimes a grid whose second side came up empty.

## Three ways to write it, and one to avoid

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors, books) = (select count(*) from authors cross join books), (select count(*) from authors a cross join books b where b.author_id = a.id) = (select count(*) from authors a join books b on b.author_id = a.id)"
t|t
```

Two facts in one line. The comma form `FROM authors, books` **is** a cross join — that is all a comma has ever meant — and a cross join with a `WHERE` **is** an inner join, which is the definition the last lesson started from.

So `CROSS JOIN` adds nothing a comma could not do. What it adds is intent: a reader who sees `CROSS JOIN` knows the product is deliberate, and a reader who sees a comma has to scan the `WHERE` clause to find out. Writing products as `CROSS JOIN` and joins as `JOIN … ON` is the whole convention, and it is what makes the accidental ones visible.

## The grid you build on purpose

Here is the job cross joins are actually for. A sales report by author and region:

```console runnable
$ psql -c "select a.name, s.region, sum(s.qty) as qty from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id group by a.name, s.region order by a.name, s.region"
 name | region | qty
------+--------+-----
 ana  | eu     |   8
 ana  | us     |   2
 bo   | us     |   1
(3 rows)
```

Three lines, and the reader cannot tell whether Bo sold nothing in the EU or whether the EU is missing from the report. Rows that do not exist cannot be grouped, so a group-by only ever produces lines for combinations that occurred.

The fix is to build every combination first, then attach the facts:

```console runnable
$ psql -c "select a.name, r.region, coalesce(sum(s.qty),0) as qty from authors a cross join (values ('eu'),('us')) as r(region) left join books b on b.author_id = a.id left join sales s on s.book_id = b.id and s.region = r.region group by a.name, r.region order by a.name, r.region"
 name | region | qty
------+--------+-----
 ana  | eu     |   8
 ana  | us     |   2
 bo   | eu     |   0
 bo   | us     |   1
 cy   | eu     |   0
 cy   | us     |   0
(6 rows)
```

Six lines for three authors and two regions, every one of them present whether or not anything was sold. Three pieces do the work, and each is from this module:

- the `CROSS JOIN` makes the grid — every author against every region;
- the `LEFT JOIN`s attach the facts without dropping a grid row that has none;
- `s.region = r.region` is in the `ON` clause, not the `WHERE`, because a region filter in `WHERE` would delete the empty rows, exactly as the last lesson showed.

`coalesce` turns the resulting null sum into a zero, which is a display choice: `sum` of no rows is null, not 0. [[grouping-and-aggregates]] has the rest of those rules.

The grid does not have to come from a table. A set-returning function makes one out of nothing:

```console runnable
$ psql -c "select d.day::date, r.region from generate_series(date '2024-01-01', date '2024-01-03', interval '1 day') as d(day) cross join (values ('eu'),('us')) as r(region) order by d.day, r.region"
    day     | region
------------+--------
 2024-01-01 | eu
 2024-01-01 | us
 2024-01-02 | eu
 2024-01-02 | us
 2024-01-03 | eu
 2024-01-03 | us
(6 rows)
```

Every day in a range against every region, ready for a left join to whatever happened. This is the shape of nearly every dashboard query that has to show a flat line for a quiet day rather than skipping it.

A product with a single-row side is a cheap way to attach a constant to every row:

```console runnable
$ psql -c "select a.name, p.pi from authors a cross join (select 3.14 as pi) p order by a.name"
 name |  pi
------+------
 ana  | 3.14
 bo   | 3.14
 cy   | 3.14
(3 rows)
```

Three rows in, three rows out: multiplying by one changes nothing, which is why this pattern is safe even when the main table is large.

## The product you did not mean

Now the other kind. A three-table query with one condition missing:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors a, books b, sales s where b.author_id = a.id), (select count(*) from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id)"
12|4
```

Twelve rows where four were meant. The `WHERE` joined `authors` to `books` and said nothing about `sales`, so each of the three matched pairs was paired with all four sales. Nothing errors, nothing warns, and the rows all look plausible.

What it does to a total:

```console runnable
$ psql -tA -F '|' -c "select (select sum(s.qty) from authors a, books b, sales s where b.author_id = a.id), (select sum(s.qty) from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id)"
33|11
```

Thirty-three against eleven: exactly three times too big, because every sale was counted once per matched author-book pair. A number that is a neat multiple of the right answer is the classic symptom, and it is the same arithmetic as the fan-out the last lesson showed, in its most extreme form.

Three ways to catch it:

**The row count is a product.** If the result has exactly as many rows as the product of two of the inputs, something was never joined:

```console runnable
$ psql -tA -c "select (select count(*) from authors a, books b, sales s where b.author_id = a.id) = (select count(*) from authors a join books b on b.author_id = a.id) * (select count(*) from sales)"
t
```

**The plan has a join node with no condition under it.**

```console runnable
$ psql -c "explain (costs off) select * from authors a cross join books b"
            QUERY PLAN
-----------------------------------
 Nested Loop
   ->  Seq Scan on books b
   ->  Materialize
         ->  Seq Scan on authors a
(4 rows)
```

No `Hash Cond`, no `Join Filter` — a bare `Nested Loop` over two scans is what a product looks like. An inner join has a condition line:

```console runnable
$ psql -c "explain (costs off) select * from authors a join books b on b.author_id = a.id"
            QUERY PLAN
-----------------------------------
 Hash Join
   Hash Cond: (b.author_id = a.id)
   ->  Seq Scan on books b
   ->  Hash
         ->  Seq Scan on authors a
(5 rows)
```

Counting the `Cond` lines in the two plans gives 0 and 1, which is the check this lesson's third task makes.

**The estimate is enormous.** With costs shown, the planner tells you what it expects before it runs:

```console runnable
$ psql -c "explain select * from authors a cross join books b"
                              QUERY PLAN
----------------------------------------------------------------------
 Nested Loop  (cost=0.00..2.23 rows=12 width=27)
   ->  Seq Scan on books b  (cost=0.00..1.04 rows=4 width=17)
   ->  Materialize  (cost=0.00..1.04 rows=3 width=10)
         ->  Seq Scan on authors a  (cost=0.00..1.03 rows=3 width=10)
(4 rows)
```

Twelve, because these tables have been analyzed and the planner knows their sizes. A table that has never been analyzed gets a default guess of about 2550 rows, whatever is in it:

```console runnable
$ psql -c "create table fresh_t (x int)" -c "insert into fresh_t select generate_series(1,5)"
CREATE TABLE
INSERT 0 5
```

```console runnable
$ psql -c "explain select * from fresh_t a cross join fresh_t b"
                               QUERY PLAN
-------------------------------------------------------------------------
 Nested Loop  (cost=0.00..81358.62 rows=6502500 width=8)
   ->  Seq Scan on fresh_t a  (cost=0.00..35.50 rows=2550 width=4)
   ->  Materialize  (cost=0.00..48.25 rows=2550 width=4)
         ->  Seq Scan on fresh_t b  (cost=0.00..35.50 rows=2550 width=4)
(4 rows)
```

Six and a half million rows estimated from a five-row table. Running `ANALYZE` brings it back to the truth:

```console runnable
$ psql -c "analyze fresh_t" -c "explain select * from fresh_t a cross join fresh_t b"
ANALYZE
                             QUERY PLAN
---------------------------------------------------------------------
 Nested Loop  (cost=0.00..2.42 rows=25 width=8)
   ->  Seq Scan on fresh_t a  (cost=0.00..1.05 rows=5 width=4)
   ->  Materialize  (cost=0.00..1.07 rows=5 width=4)
         ->  Seq Scan on fresh_t b  (cost=0.00..1.05 rows=5 width=4)
(4 rows)
```

The habit worth forming is to read the top line's `rows=` before running anything new against a large table. It costs nothing and it is the only warning you get. [[explain-and-the-planner]] goes through the rest of the plan, and [[query-tuning]] through what to do about a bad one.

## What it costs

A product of two thousand-row sources is a million rows, and the server will happily build it:

```console runnable
$ psql -tA -c "select count(*) from generate_series(1,1000) a cross join generate_series(1,1000) b"
1000000
```

That one is fast because the rows are narrow and nothing is stored. Two real tables of a million rows each would be a trillion rows — more than any disk — and the query does not fail, it simply runs, filling temporary space, until somebody cancels it. There is no safety limit; `LIMIT` does not help, because the rows are produced as they are consumed only in some plans and not others.

This is why a missing join condition is treated as an emergency rather than a bug: an inner join that is wrong returns wrong answers, and a product that is wrong takes the machine with it.

## The other two engines

Both treat a comma as a cross join, and MySQL treats `JOIN` with no `ON` as one too:

```console runnable
$ sqlite3 ":memory:" "create table a (id int); create table b (id int); insert into a values (1),(2),(3); insert into b values (1),(2),(3),(4); select count(*) from a cross join b; select count(*) from a, b;"
12
12
```

```console runnable
$ mysql learner -N -B -e "select count(*) from au cross join bk; select count(*) from au, bk; select count(*) from au join bk"
12
12
12
```

Three spellings, one meaning. PostgreSQL agrees about the first two and rejects the third, which is the difference the inner-join lesson measured. SQLite has one more quirk worth knowing: it treats `CROSS JOIN` as a hint not to reorder the tables, so writing it where you meant an inner join can make a query slower there and nowhere else. [[other-engines]] collects these.

```quiz
id: cross-row-count
question: "A query over three tables of 200, 50 and 10 rows returns 100000 rows. What does that number tell you?"
options:
  - text: "It is 200 × 50 × 10, so no condition joined any of them — the query is a full product"
    correct: true
  - text: "The tables have duplicate keys, which multiplied the matches"
  - text: "One join was an outer join, which added the unmatched rows"
  - text: "Nothing in particular; a join of three tables can return any number of rows"
explain: "A product's row count is exactly the product of the input counts, so a result that equals that product is the signature of a missing condition. A fan-out from duplicate keys gives a number larger than the inputs but not usually the full product."
```

```quiz
id: cross-grid-why
question: "A report grouped by author and region shows three lines, but there are three authors and two regions. Why, and what is the fix?"
options:
  - text: "A group-by can only produce lines for combinations that occur in the data; cross join the authors to the regions first, then left join the facts onto that grid"
    correct: true
  - text: "The group-by needs ROLLUP to emit the missing combinations"
  - text: "The missing rows were filtered out by the join condition; move it to WHERE"
  - text: "coalesce on the sum would restore them"
explain: "There is no row to group for a combination that never happened, so nothing can conjure one. Building the full grid with a cross join and attaching the data with left joins gives every combination a line, and coalesce turns the null sums into zeros."
```

```quiz
id: cross-on-vs-where-grid
question: "In the zero-filled grid query, why is `s.region = r.region` written in the LEFT JOIN's ON clause rather than in WHERE?"
options:
  - text: "In WHERE it would test the nulls of the grid rows that have no sales and discard them, undoing the grid"
    correct: true
  - text: "WHERE cannot reference a column from a VALUES list"
  - text: "In ON it is evaluated once per grid row instead of once per result row"
  - text: "It makes no difference; either place gives the same six rows"
explain: "This is the outer-join trap in its most common habitat. A condition on the nullable side belongs in ON, where it decides what matches; in WHERE it runs after the join and deletes the very rows the grid exists to produce."
```

```quiz
id: cross-plan-signature
question: "What does an accidental product look like in `explain (costs off)` output?"
options:
  - text: "A join node — usually a Nested Loop — with no Hash Cond, Join Filter or similar condition line under it"
    correct: true
  - text: "A node literally named Cartesian Product"
  - text: "A Materialize node, which only appears for products"
  - text: "A warning line at the end of the plan"
explain: "PostgreSQL has no special node for a product: it is a join node with nothing to match on. Materialize appears for other reasons too, and the absence of a condition line is the reliable signal. With costs shown, the top line's rows estimate is the second signal."
```

```quiz
id: cross-empty-side
question: "A grid query that normally returns 600 rows suddenly returns none. What should you check first?"
options:
  - text: "Whether one side of the cross join came back empty — anything times zero is zero"
    correct: true
  - text: "Whether the left joins became inner joins"
  - text: "Whether coalesce returned null"
  - text: "Whether the group-by lost its rows"
explain: "A product with an empty input is empty, and a grid built from a filtered table or a generate_series whose range collapsed is the usual culprit. The left joins would change the counts within the grid, not erase it."
```

```quiz
id: cross-comma
question: "What is the difference between `FROM a, b WHERE a.id = b.a_id` and `FROM a JOIN b ON a.id = b.a_id`?"
options:
  - text: "None in the result — the comma is a cross join and the WHERE filters it — but the second says what it means, so a missing condition is visible"
    correct: true
  - text: "The comma form is an outer join in some engines"
  - text: "The comma form cannot use an index on the join key"
  - text: "The comma form evaluates the WHERE before the join, so it is faster"
explain: "They are the same query and produce the same plan. The argument for the explicit form is readability: a product written as CROSS JOIN is clearly deliberate, and a table listed after a comma with no matching condition is hard to spot in a long WHERE clause."
```

```mistakes
- **Reading an inflated total as a data problem.** A sum that is a neat multiple of the expected one is usually a missing join condition, not duplicate data.
- **Listing tables with commas.** It hides a product among the conditions. Write `JOIN … ON` and reserve commas for nothing.
- **Putting the grid's filter in WHERE.** It deletes the empty combinations the grid was built to show.
- **Expecting `sum` of no rows to be 0.** It is null; `coalesce` supplies the zero.
- **Running something new against large tables without reading the estimate.** The top line of `explain` names the row count before anything executes.
- **Trusting an estimate from a table that was never analyzed.** The default guess is about 2550 rows, which can be wrong in either direction by orders of magnitude.
- **Thinking `LIMIT` makes a product safe.** Some plans still build the whole thing first.
- **Using `CROSS JOIN` in SQLite where an inner join was meant.** There it also means "do not reorder these tables", which can make the query slower.
```

## Practice

```task
id: cross-the-product
title: "Every pair, counted"
goal: |
  In `/home/learner/lab/joins/product2`, the setup has created `authors` (3 rows), `books`
  (4 rows), `sales` (4 rows) and an empty table called `empty_t`.

  1. Write `counts.txt`: one line, `a|b|c|d`, the row counts of `authors`, of `books`, of their
     cross join, and of the cross join of all three tables.
  2. Write `grid.txt`: one line per pair, `name|region`, of every author against the two regions
     `eu` and `us` written as a `VALUES` list, ordered by name then region.
  3. Write `same.txt`: one line, `a|b`, holding whether the comma form returns as many rows as
     `CROSS JOIN`, and whether a cross join with the key test in `WHERE` returns as many rows as
     the inner join.
  4. Write `empty.txt`: the number of rows in the cross join of `authors` and `empty_t`.
folder: /home/learner/lab/joins/product2
setup: |
  mkdir -p /home/learner/lab/joins/product2
  rm -f /home/learner/lab/joins/product2/*.txt
  psql -q -c "DROP TABLE IF EXISTS empty_t CASCADE" \
    -c "DROP TABLE IF EXISTS sales CASCADE" \
    -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "CREATE TABLE sales (book_id int, qty int, region text)" \
    -c "CREATE TABLE empty_t (x int)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)" \
    -c "INSERT INTO sales VALUES (10,3,'eu'),(10,2,'us'),(11,5,'eu'),(12,1,'us')"
hints:
  - "A cross join needs no ON clause, and chaining two of them is allowed."
  - "A VALUES list in FROM needs an alias naming the derived table and its column."
  - "Comparing two scalar subqueries with = yields t or f."
checks:
  - name: "Three, four, twelve, forty-eight"
    run: cat /home/learner/lab/joins/product2/counts.txt
    expect: "3|4|12|48"
  - name: "Every author against every region"
    run: cat /home/learner/lab/joins/product2/grid.txt
    expect: |
      ana|eu
      ana|us
      bo|eu
      bo|us
      cy|eu
      cy|us
  - name: "The comma is a cross join, and a filtered product is an inner join"
    run: cat /home/learner/lab/joins/product2/same.txt
    expect: "t|t"
  - name: "Anything times zero"
    run: cat /home/learner/lab/joins/product2/empty.txt
    expect: "0"
solution: |
  cd /home/learner/lab/joins/product2
  psql -tA -F '|' -c "select (select count(*) from authors), (select count(*) from books), (select count(*) from authors cross join books), (select count(*) from authors cross join books cross join sales)" > counts.txt
  psql -tA -F '|' -c "select a.name, r.region from authors a cross join (values ('eu'),('us')) as r(region) order by a.name, r.region" > grid.txt
  psql -tA -F '|' -c "select (select count(*) from authors, books) = (select count(*) from authors cross join books), (select count(*) from authors a cross join books b where b.author_id = a.id) = (select count(*) from authors a join books b on b.author_id = a.id)" > same.txt
  psql -tA -c "select count(*) from authors cross join empty_t" > empty.txt
```

```task
id: cross-the-grid
title: "A line for every combination"
goal: |
  In `/home/learner/lab/joins/grid`, the setup has created the same `authors`, `books` and
  `sales`. Sales exist in two regions, `eu` and `us`.

  1. Write `sparse.txt`: one line per group, `name|region|qty`, summing the quantities over the
     inner join of the three tables, grouped by name and region and ordered by both.
  2. Write `dense.txt`: the same report built on a grid — every author crossed with the two
     regions, with the books and sales attached by left joins and the sum zero-filled — one line
     per grid cell, `name|region|qty`, ordered by name then region.
  3. Write `gaps.txt`: the number of grid cells in that report whose quantity is zero.
  4. Write `days.txt`: one line per pair, `day|region`, of each day from 1 to 3 January 2024
     against the same two regions, ordered by day then region.
folder: /home/learner/lab/joins/grid
setup: |
  mkdir -p /home/learner/lab/joins/grid
  rm -f /home/learner/lab/joins/grid/*.txt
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
  - "The region test belongs in the sales LEFT JOIN's ON clause, beside the book id test."
  - "`coalesce(sum(s.qty), 0)` turns the sum of no rows into a zero."
  - "`generate_series(date '2024-01-01', date '2024-01-03', interval '1 day')` makes the days; cast each to date."
checks:
  - name: "Only the combinations that happened"
    run: cat /home/learner/lab/joins/grid/sparse.txt
    expect: |
      ana|eu|8
      ana|us|2
      bo|us|1
  - name: "Every combination, zeros included"
    run: cat /home/learner/lab/joins/grid/dense.txt
    expect: |
      ana|eu|8
      ana|us|2
      bo|eu|0
      bo|us|1
      cy|eu|0
      cy|us|0
  - name: "Three cells the first report never mentioned"
    run: cat /home/learner/lab/joins/grid/gaps.txt
    expect: "3"
  - name: "Three days against two regions"
    run: cat /home/learner/lab/joins/grid/days.txt
    expect: |
      2024-01-01|eu
      2024-01-01|us
      2024-01-02|eu
      2024-01-02|us
      2024-01-03|eu
      2024-01-03|us
solution: |
  cd /home/learner/lab/joins/grid
  psql -tA -F '|' -c "select a.name, s.region, sum(s.qty) from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id group by a.name, s.region order by a.name, s.region" > sparse.txt
  psql -tA -F '|' -c "select a.name, r.region, coalesce(sum(s.qty),0) from authors a cross join (values ('eu'),('us')) as r(region) left join books b on b.author_id = a.id left join sales s on s.book_id = b.id and s.region = r.region group by a.name, r.region order by a.name, r.region" > dense.txt
  psql -tA -c "select count(*) from (select a.name, r.region, coalesce(sum(s.qty),0) as qty from authors a cross join (values ('eu'),('us')) as r(region) left join books b on b.author_id = a.id left join sales s on s.book_id = b.id and s.region = r.region group by a.name, r.region) g where g.qty = 0" > gaps.txt
  psql -tA -F '|' -c "select d.day::date, r.region from generate_series(date '2024-01-01', date '2024-01-03', interval '1 day') as d(day) cross join (values ('eu'),('us')) as r(region) order by d.day, r.region" > days.txt
```

```task
id: cross-the-accident
title: "Catching the product you did not mean"
goal: |
  In `/home/learner/lab/joins/accident`, the setup has created the same three tables. A query
  written as `from authors a, books b, sales s where b.author_id = a.id` is missing the condition
  that ties `sales` to `books`.

  1. Write `rows.txt`: one line, `a|b`, the row count of that query and the row count of the
     correct three-table inner join.
  2. Write `sum.txt`: one line, `a|b`, the sum of `s.qty` over each of those two queries.
  3. Write `plan.txt`: one line, `a|b`, the number of lines mentioning a condition in
     `explain (costs off)` of the cross join of `authors` and `books`, and the number in the same
     plan for their inner join.
  4. Write `detect.txt`: one line holding whether the broken query's row count equals the matched
     author-book pairs multiplied by the number of sales rows.
folder: /home/learner/lab/joins/accident
setup: |
  mkdir -p /home/learner/lab/joins/accident
  rm -f /home/learner/lab/joins/accident/*.txt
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
  - "The inflated sum is a whole multiple of the right one; the multiplier is the count of the unjoined table."
  - "A product's plan has a join node and no condition line; `grep -c Cond` counts them."
  - "Multiplying two scalar subqueries and comparing with a third gives t or f."
checks:
  - name: "Twelve rows where four were meant"
    run: cat /home/learner/lab/joins/accident/rows.txt
    expect: "12|4"
  - name: "A total three times too big"
    run: cat /home/learner/lab/joins/accident/sum.txt
    expect: "33|11"
  - name: "No condition under the product's join node"
    run: cat /home/learner/lab/joins/accident/plan.txt
    expect: "0|1"
  - name: "The count is exactly a product"
    run: cat /home/learner/lab/joins/accident/detect.txt
    expect: "t"
solution: |
  cd /home/learner/lab/joins/accident
  psql -tA -F '|' -c "select (select count(*) from authors a, books b, sales s where b.author_id = a.id), (select count(*) from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id)" > rows.txt
  psql -tA -F '|' -c "select (select sum(s.qty) from authors a, books b, sales s where b.author_id = a.id), (select sum(s.qty) from authors a join books b on b.author_id = a.id join sales s on s.book_id = b.id)" > sum.txt
  A=$(psql -c "explain (costs off) select * from authors a cross join books b" | grep -c 'Cond')
  B=$(psql -c "explain (costs off) select * from authors a join books b on b.author_id = a.id" | grep -c 'Cond')
  echo "$A|$B" > plan.txt
  psql -tA -c "select (select count(*) from authors a, books b, sales s where b.author_id = a.id) = (select count(*) from authors a join books b on b.author_id = a.id) * (select count(*) from sales)" > detect.txt
```
