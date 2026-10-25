---
id: lateral-joins
title: "Lateral joins"
summary: "A subquery in the FROM clause cannot normally see the other tables beside it; LATERAL is the word that lets it. What that buys: the newest row per group with a LIMIT the planner respects, the top N per group written as the obvious query, an aggregate computed per row, a value computed once and used three times, and the ON TRUE that turns a lateral into a left join so the rows with nothing still appear. Plus the plan, which is a nested loop that re-runs the subquery per outer row, and the two other engines, one of which has it and one of which does not."
minutes: 22
objectives:
  - Explain why a FROM-clause subquery cannot see its siblings without LATERAL
  - Write CROSS JOIN LATERAL to take the top row per group
  - Use LEFT JOIN LATERAL … ON TRUE to keep the groups with no rows
  - Take the top N per group, and compare it with the window-function form
  - Compute a value once in a lateral and use it several times
  - Read the nested-loop plan a lateral produces
sources:
  - title: "PostgreSQL LATERAL subqueries"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-LATERAL
  - title: "PostgreSQL SELECT, the FROM clause"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-FROM
resources:
  - title: "MySQL lateral derived tables"
    url: https://dev.mysql.com/doc/refman/8.4/en/lateral-derived-tables.html
    kind: reference
    note: "The same feature in MySQL 8, with the restrictions that do not apply in PostgreSQL."
  - title: "PostgreSQL window functions tutorial"
    url: https://www.postgresql.org/docs/18/tutorial-window.html
    kind: guide
    note: "row_number, the other way to take the top N per group, and the one to compare against."
---

Every table in a `FROM` clause is evaluated independently. A subquery written there is a closed box: it does not know which row of its neighbour is being considered, because in the model there is no such row yet — the join happens afterwards.

```console runnable
$ psql -c "select a.name, t.title from authors a, (select title from books where author_id = a.id order by year desc limit 1) t"
ERROR:  invalid reference to FROM-clause entry for table "a"
LINE 1: ...ors a, (select title from books where author_id = a.id order...
                                                             ^
DETAIL:  There is an entry for table "a", but it cannot be referenced from this part of the query.
HINT:  To reference that table, you must mark this subquery with LATERAL.
```

`LATERAL` lifts that restriction for one item: a subquery marked lateral may refer to anything listed before it, and is evaluated once per row of what came before. It turns the `FROM` clause into something closer to a loop.

The module's two tables again, with a page count on the books and one more of them:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS books CASCADE" \
  -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int, pages int)" \
  -c "INSERT INTO books VALUES (10,1,'Tides',2019,210),(11,1,'Reefs',2021,180),(12,1,'Kelp',2023,300),(13,2,'Dunes',2020,150),(14,NULL,'Anon',2018,90)"
$ psql -q -c "ANALYZE books"
$ psql -c "select * from books order by id"
 id | author_id | title | year | pages
----+-----------+-------+------+-------
 10 |         1 | Tides | 2019 |   210
 11 |         1 | Reefs | 2021 |   180
 12 |         1 | Kelp  | 2023 |   300
 13 |         2 | Dunes | 2020 |   150
 14 |           | Anon  | 2018 |    90
(5 rows)
```

## The newest row per group

```console runnable
$ psql -c "select a.name, t.title, t.year from authors a cross join lateral (select title, year from books b where b.author_id = a.id order by b.year desc limit 1) t order by a.name"
 name | title | year
------+-------+------
 ana  | Kelp  | 2023
 bo   | Dunes | 2020
(2 rows)
```

The subquery runs once for each author, with `a.id` bound to that author, and returns at most one row. This is the query people try to write before they know about `LATERAL`, and every workaround for it — a correlated subquery per column, a join against a grouped maximum, a `DISTINCT ON` — is either longer, slower, or breaks when two books share a year.

Cy is missing, because the subquery returned no rows for Cy and a cross join of one row with none is none. The fix is the one from the outer-joins lesson, with the condition written as a constant because the correlation is already inside:

```console runnable
$ psql -c "select a.name, coalesce(t.title,'(none)') as title from authors a left join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t on true order by a.name"
 name | title
------+--------
 ana  | Kelp
 bo   | Dunes
 cy   | (none)
(3 rows)
```

`ON TRUE` looks strange the first time. It is there because the grammar requires a condition on a `LEFT JOIN`, and the lateral subquery has already done the matching inside itself. Read `LEFT JOIN LATERAL … ON TRUE` as a single idiom meaning "run this per row, and keep the row even if it produced nothing".

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors a cross join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t), (select count(*) from authors a left join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t on true), (select count(*) from authors a cross join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 2) t)"
2|3|3
```

## The top N per group

Change the `LIMIT` and nothing else:

```console runnable
$ psql -c "select a.name, t.title, t.year from authors a cross join lateral (select title, year from books b where b.author_id = a.id order by b.year desc limit 2) t order by a.name, t.year desc"
 name | title | year
------+-------+------
 ana  | Kelp  | 2023
 ana  | Reefs | 2021
 bo   | Dunes | 2020
(3 rows)
```

Three rows: Ana's two newest, and Bo's only one. The other way to write this is a window function:

```console runnable
$ psql -c "select name, title, year from (select a.name, b.title, b.year, row_number() over (partition by a.id order by b.year desc) as rn from authors a join books b on b.author_id = a.id) x where rn <= 2 order by name, year desc"
 name | title | year
------+-------+------
 ana  | Kelp  | 2023
 ana  | Reefs | 2021
 bo   | Dunes | 2020
(3 rows)
```

Identical. They differ in how they get there, and the difference decides which to use:

- The **window function** joins everything, numbers every row within its partition, then throws away the ones numbered above N. It reads all the books.
- The **lateral** runs a small query per author. With an index on `(author_id, year desc)` each of those is an index scan that stops after N rows, and the books beyond the top N are never read.

So the lateral wins when there are few groups and many rows per group, and the window function wins when there are many groups — because then "a small query per group" is a lot of small queries. For a hundred authors with ten thousand books each, the lateral is the right answer by a wide margin. [[window-functions]] is the module for the other form.

## An aggregate per row

A lateral subquery does not have to be a `LIMIT`. An aggregate works too, and it has a property worth noticing:

```console runnable
$ psql -c "select a.name, s.cnt, s.pages from authors a cross join lateral (select count(*) as cnt, coalesce(sum(b.pages),0) as pages from books b where b.author_id = a.id) s order by a.name"
 name | cnt | pages
------+-----+-------
 ana  |   3 |   690
 bo   |   1 |   150
 cy   |   0 |     0
(3 rows)
```

Cy is present with a `CROSS JOIN`, not a `LEFT JOIN`. An aggregate with no `GROUP BY` always returns exactly one row, even over no input rows, so the lateral can never come back empty and the outer join is unnecessary. This is also a neat way to attach several related totals to each row without grouping the outer query at all — the aggregates stay inside, where the fan-out of the next lesson cannot reach them.

## Computing a value once

The third use has nothing to do with groups. SQL has no way to name an expression in the select list and reuse it in the same select list; a lateral gives you one:

```console runnable
$ psql -c "select b.title, c.cost, c.cost * 2 as double from books b cross join lateral (select b.pages * 0.1 as cost) c order by b.title"
 title | cost | double
-------+------+--------
 Anon  |  9.0 |   18.0
 Dunes | 15.0 |   30.0
 Kelp  | 30.0 |   60.0
 Reefs | 18.0 |   36.0
 Tides | 21.0 |   42.0
(5 rows)
```

A lateral with no `FROM` clause of its own, producing one row, whose only job is to name `b.pages * 0.1` so the rest of the query can say `c.cost`. For a formula written once this is overkill; for one written five times in a select list, a `WHERE` and an `ORDER BY`, it is the difference between a query you can change and one you cannot.

Set-returning functions in `FROM` are laterals already, whether or not the word appears:

```console runnable
$ psql -c "select a.name, g.n from authors a cross join lateral generate_series(1, 2) as g(n) order by a.name, g.n"
 name | n
------+---
 ana  | 1
 ana  | 2
 bo   | 1
 bo   | 2
 cy   | 1
 cy   | 2
(6 rows)
```

A function call in `FROM` may reference earlier items without the keyword, which is why `cross join unnest(t.tags)` works and looks like it should not. Writing `LATERAL` there is legal and documents what is happening.

## The plan

```console runnable
$ psql -c "explain (costs off) select a.name, t.title from authors a cross join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t"
                   QUERY PLAN
------------------------------------------------
 Nested Loop
   ->  Seq Scan on authors a
   ->  Limit
         ->  Sort
               Sort Key: b.year DESC
               ->  Seq Scan on books b
                     Filter: (author_id = a.id)
(7 rows)
```

A nested loop, and it can only ever be a nested loop: the inner side depends on the outer row, so there is nothing to hash and nothing to merge. Everything under the loop runs once per outer row — here a scan of `books` and a sort, three times over.

That is the cost model in one picture. With an index on `(author_id, year desc)` the `Sort` and the `Seq Scan` collapse into an index scan that reads one row, and the lateral becomes very fast. Without one, it is a full scan per outer row, and a lateral over a large outer table is a good way to write an accidental quadratic. [[indexes]] is where the index comes from, and [[explain-and-the-planner]] reads the rest.

## The other two engines

MySQL 8 has `LATERAL`:

```console runnable
$ mysql learner -N -B -e "select 1 from (select 1) x cross join lateral (select 1) y"
1
```

SQLite does not:

```console runnable
$ sqlite3 ":memory:" "create table a (id int); insert into a values (1); select * from a cross join lateral (select 1);"
Error: in prepare, near "select": syntax error
  select * from a cross join lateral (select 1);
                        error here ---^
```

In SQLite the equivalent is a correlated scalar subquery per column in the select list, or a window function, and neither does the "stop after N" trick. [[other-engines]] keeps the list.

```quiz
id: lateral-why
question: "Why does a FROM-clause subquery referring to another table in the same FROM clause fail without LATERAL?"
options:
  - text: "Items in FROM are evaluated independently, so there is no current row of a sibling to refer to; LATERAL makes the subquery evaluate once per row of what precedes it"
    correct: true
  - text: "The subquery is evaluated after the WHERE clause, when the aliases are gone"
  - text: "Only correlated subqueries in WHERE may reference outer tables, by the standard"
  - text: "It fails only when the subquery has a LIMIT, which needs a fixed input"
explain: "Without LATERAL, every FROM item is computed on its own and then joined. The reference has nothing to bind to, which is what 'invalid reference to FROM-clause entry' means. LATERAL changes the evaluation order for that one item."
```

```quiz
id: lateral-on-true
question: "`CROSS JOIN LATERAL (… LIMIT 1)` drops the groups whose subquery returned nothing. What is the fix, and why is it written that way?"
options:
  - text: "LEFT JOIN LATERAL … ON TRUE — the grammar requires a condition on a LEFT JOIN, and the matching already happened inside the subquery"
    correct: true
  - text: "CROSS JOIN LATERAL … ON TRUE, since a cross join also accepts a condition"
  - text: "Add `OR TRUE` to the subquery's WHERE clause"
  - text: "Wrap the lateral in coalesce, which supplies the missing row"
explain: "A cross join with an empty right side produces nothing for that row, exactly as with any other product. LEFT JOIN preserves the outer row, and ON TRUE is the placeholder condition — the correlation that would normally go in ON is inside the subquery."
```

```quiz
id: lateral-vs-window
question: "Top-N-per-group can be written with LATERAL or with row_number(). When is the lateral clearly better?"
options:
  - text: "Few groups with many rows each, and an index on (group, sort key) — each subquery stops after N rows instead of reading everything"
    correct: true
  - text: "Always, because a window function cannot express top-N"
  - text: "When N is large, since LIMIT is cheaper than numbering"
  - text: "When the groups have no index, since a nested loop avoids the sort"
explain: "The window function numbers every row before discarding the ones above N, so it reads the whole table. The lateral runs one small query per group, which an index turns into an index scan of N rows. With many groups the per-group overhead takes over and the window function wins."
```

```quiz
id: lateral-aggregate
question: "A lateral whose subquery is an aggregate with no GROUP BY is cross joined, not left joined, and still shows the group with no rows. Why?"
options:
  - text: "An aggregate with no GROUP BY always returns exactly one row, even over an empty input, so the lateral can never be empty"
    correct: true
  - text: "CROSS JOIN LATERAL implicitly behaves as a LEFT JOIN when the subquery aggregates"
  - text: "coalesce inside the subquery creates the row"
  - text: "The planner rewrites it into a left join automatically"
explain: "count(*) over no rows is 0 and sum over no rows is null, but in both cases there is one result row. That is why the outer join is unnecessary here, and why coalesce inside the subquery is enough to turn the null sum into a zero."
```

```quiz
id: lateral-plan
question: "Why is a lateral join always a nested loop?"
options:
  - text: "The inner side depends on the outer row, so there is nothing fixed to hash or to sort and merge"
    correct: true
  - text: "Because LATERAL disables the other join methods by definition in the standard"
  - text: "Because the subquery has a LIMIT, which forces row-at-a-time execution"
  - text: "It is not; the planner uses a hash join when the subquery is uncorrelated"
explain: "Hash and merge joins both need to see one side independently of the other. A lateral's inner side is a different query for every outer row, so the only shape available is the loop. Everything under that loop runs once per outer row, which is why the index on the inner table matters so much."
```

```quiz
id: lateral-srf
question: "`select a.name, g.n from authors a cross join generate_series(1,2) as g(n)` works without the word LATERAL. Why?"
options:
  - text: "A function call in FROM may reference earlier FROM items implicitly — it is lateral whether or not you say so"
    correct: true
  - text: "generate_series is uncorrelated here, so no lateral reference is needed"
  - text: "The planner adds LATERAL when the function returns a set"
  - text: "It only works because the arguments are constants; a column reference would fail"
explain: "The implicit lateral for function calls is in the standard, which is why `cross join unnest(t.tags)` works. Writing LATERAL explicitly changes nothing and documents what is happening; leaving it out is the common style."
```

```mistakes
- **Referring to a sibling table from a plain FROM subquery.** It is an error, and the error names the alias.
- **`CROSS JOIN LATERAL` when groups with no rows must still appear.** Use `LEFT JOIN LATERAL … ON TRUE`.
- **Reading `ON TRUE` as a mistake.** It is the idiom; the correlation lives inside the subquery.
- **A lateral over a large outer table with no index on the inner key.** One full scan per outer row.
- **Reaching for a lateral when there are very many groups.** The per-group overhead beats the saving; number the rows instead.
- **Adding a LEFT JOIN around an aggregate lateral.** An aggregate without GROUP BY always returns a row, so it does nothing.
- **Assuming LATERAL is portable.** MySQL 8 has it; SQLite does not.
```

## Practice

```task
id: lateral-per-row
title: "A subquery that can see the current row"
goal: |
  In `/home/learner/lab/joins/lateral`, the setup has created `authors (id, name)` with three
  rows and `books (id, author_id, title, year, pages)` with five, one of which has no author. One
  author has written nothing.

  1. Write `err.txt`: the number of lines reporting an invalid reference to a FROM-clause entry,
     from a plain comma-joined subquery that tries to filter on the outer author's id.
  2. Write `newest.txt`: one line per author who has written something, `name|title|year`, from a
     `CROSS JOIN LATERAL` whose subquery takes the single newest book, ordered by name.
  3. Write `all.txt`: one line per author, `name|title`, from the same lateral written as a left
     join, with `(none)` where there is no book, ordered by name.
  4. Write `counts.txt`: one line, `a|b|c`, the row counts of that cross join lateral, of the left
     join lateral, and of the cross join lateral with the limit raised to two.
folder: /home/learner/lab/joins/lateral
setup: |
  mkdir -p /home/learner/lab/joins/lateral
  rm -f /home/learner/lab/joins/lateral/*.txt
  psql -q -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int, pages int)" \
    -c "INSERT INTO authors VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019,210),(11,1,'Reefs',2021,180),(12,1,'Kelp',2023,300),(13,2,'Dunes',2020,150),(14,NULL,'Anon',2018,90)"
hints:
  - "The failing form is `from authors a, (select … where author_id = a.id …) t` with no LATERAL."
  - "A LEFT JOIN needs a condition even when the subquery has already done the matching; write ON TRUE."
  - "A cross join with an empty right side produces no row for that author."
checks:
  - name: "Without LATERAL the reference is refused"
    run: cat /home/learner/lab/joins/lateral/err.txt
    expect: "1"
  - name: "The newest book of each author who has one"
    run: cat /home/learner/lab/joins/lateral/newest.txt
    expect: |
      ana|Kelp|2023
      bo|Dunes|2020
  - name: "All three authors, including the empty one"
    run: cat /home/learner/lab/joins/lateral/all.txt
    expect: |
      ana|Kelp
      bo|Dunes
      cy|(none)
  - name: "Two, three, and three"
    run: cat /home/learner/lab/joins/lateral/counts.txt
    expect: "2|3|3"
solution: |
  cd /home/learner/lab/joins/lateral
  psql -c "select a.name, t.title from authors a, (select title from books where author_id = a.id order by year desc limit 1) t" 2>&1 | grep -c 'invalid reference to FROM-clause entry' > err.txt
  psql -tA -F '|' -c "select a.name, t.title, t.year from authors a cross join lateral (select title, year from books b where b.author_id = a.id order by b.year desc limit 1) t order by a.name" > newest.txt
  psql -tA -F '|' -c "select a.name, coalesce(t.title,'(none)') from authors a left join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t on true order by a.name" > all.txt
  psql -tA -F '|' -c "select (select count(*) from authors a cross join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t), (select count(*) from authors a left join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t on true), (select count(*) from authors a cross join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 2) t)" > counts.txt
```

```task
id: lateral-top-n
title: "Two newest each, two ways"
goal: |
  In `/home/learner/lab/joins/topn`, the setup has created the same two tables.

  1. Write `lateral.txt`: one line per row, `name|title|year`, of the two newest books of each
     author, from a `CROSS JOIN LATERAL` with a limit of two, ordered by name then year
     descending.
  2. Write `window.txt`: the same report written with `row_number()` partitioned by author and
     ordered by year descending, keeping the rows numbered one and two.
  3. Write `same.txt`: one line holding whether the two row counts are equal.
  4. Write `agg.txt`: one line per author, `name|books|pages`, from a `CROSS JOIN LATERAL` whose
     subquery counts the author's books and sums their pages with a zero where there are none,
     ordered by name.
folder: /home/learner/lab/joins/topn
setup: |
  mkdir -p /home/learner/lab/joins/topn
  rm -f /home/learner/lab/joins/topn/*.txt
  psql -q -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int, pages int)" \
    -c "INSERT INTO authors VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019,210),(11,1,'Reefs',2021,180),(12,1,'Kelp',2023,300),(13,2,'Dunes',2020,150),(14,NULL,'Anon',2018,90)"
hints:
  - "The window form needs the numbering in a derived table, because a window function cannot be filtered in WHERE."
  - "The author with no books appears in neither report, because both start from a join to books."
  - "An aggregate with no GROUP BY always returns one row, so the last part needs no outer join."
checks:
  - name: "Ana's two newest and Bo's only one"
    run: cat /home/learner/lab/joins/topn/lateral.txt
    expect: |
      ana|Kelp|2023
      ana|Reefs|2021
      bo|Dunes|2020
  - name: "The same rows from row_number"
    run: cat /home/learner/lab/joins/topn/window.txt
    expect: |
      ana|Kelp|2023
      ana|Reefs|2021
      bo|Dunes|2020
  - name: "Equal counts"
    run: cat /home/learner/lab/joins/topn/same.txt
    expect: "t"
  - name: "Totals per author, zero included"
    run: cat /home/learner/lab/joins/topn/agg.txt
    expect: |
      ana|3|690
      bo|1|150
      cy|0|0
solution: |
  cd /home/learner/lab/joins/topn
  psql -tA -F '|' -c "select a.name, t.title, t.year from authors a cross join lateral (select title, year from books b where b.author_id = a.id order by b.year desc limit 2) t order by a.name, t.year desc" > lateral.txt
  psql -tA -F '|' -c "select name, title, year from (select a.name, b.title, b.year, row_number() over (partition by a.id order by b.year desc) as rn from authors a join books b on b.author_id = a.id) x where rn <= 2 order by name, year desc" > window.txt
  psql -tA -c "select (select count(*) from authors a cross join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 2) t) = (select count(*) from (select a.name, row_number() over (partition by a.id order by b.year desc) as rn from authors a join books b on b.author_id = a.id) x where x.rn <= 2)" > same.txt
  psql -tA -F '|' -c "select a.name, s.cnt, s.pages from authors a cross join lateral (select count(*) as cnt, coalesce(sum(b.pages),0) as pages from books b where b.author_id = a.id) s order by a.name" > agg.txt
```

```task
id: lateral-other-shapes
title: "Naming a value, and reading the loop"
goal: |
  In `/home/learner/lab/joins/shapes`, the setup has created the same two tables.

  1. Write `reuse.txt`: one line per book, `title|cost|double`, where `cost` is the page count
     times 0.1 computed inside a lateral and `double` is twice that value, ordered by title.
  2. Write `series.txt`: one line per pair, `name|n`, of each author against the numbers 1 and 2
     from `generate_series`, ordered by name then number.
  3. Write `plan.txt`: one line, `a|b`, from `explain (costs off)` of the newest-book lateral: the
     number of lines naming a nested loop, and the number naming a filter on the author id.
  4. Write `sqlite.txt`: the number of lines reporting a syntax error, from asking SQLite to run a
     lateral join.
folder: /home/learner/lab/joins/shapes
setup: |
  mkdir -p /home/learner/lab/joins/shapes
  rm -f /home/learner/lab/joins/shapes/*.txt
  psql -q -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int, pages int)" \
    -c "INSERT INTO authors VALUES (1,'ana'),(2,'bo'),(3,'cy')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019,210),(11,1,'Reefs',2021,180),(12,1,'Kelp',2023,300),(13,2,'Dunes',2020,150),(14,NULL,'Anon',2018,90)" \
    -c "ANALYZE authors" \
    -c "ANALYZE books"
hints:
  - "A lateral with no FROM clause of its own returns one row and can name an expression."
  - "A set-returning function in FROM is already lateral; the keyword is optional there."
  - "The filter line in the plan reads as the author id column equalling the outer alias's id."
checks:
  - name: "A value named once and used twice"
    run: cat /home/learner/lab/joins/shapes/reuse.txt
    expect: |
      Anon|9.0|18.0
      Dunes|15.0|30.0
      Kelp|30.0|60.0
      Reefs|18.0|36.0
      Tides|21.0|42.0
  - name: "Each author against each number"
    run: cat /home/learner/lab/joins/shapes/series.txt
    expect: |
      ana|1
      ana|2
      bo|1
      bo|2
      cy|1
      cy|2
  - name: "A loop with the correlation inside it"
    run: cat /home/learner/lab/joins/shapes/plan.txt
    expect: "1|1"
  - name: "SQLite has no LATERAL"
    run: cat /home/learner/lab/joins/shapes/sqlite.txt
    expect: "1"
solution: |
  cd /home/learner/lab/joins/shapes
  psql -tA -F '|' -c "select b.title, c.cost, c.cost * 2 from books b cross join lateral (select b.pages * 0.1 as cost) c order by b.title" > reuse.txt
  psql -tA -F '|' -c "select a.name, g.n from authors a cross join lateral generate_series(1, 2) as g(n) order by a.name, g.n" > series.txt
  A=$(psql -c "explain (costs off) select a.name, t.title from authors a cross join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t" | grep -c 'Nested Loop')
  B=$(psql -c "explain (costs off) select a.name, t.title from authors a cross join lateral (select title from books b where b.author_id = a.id order by b.year desc limit 1) t" | grep -c 'Filter: (author_id = a.id)')
  echo "$A|$B" > plan.txt
  sqlite3 ":memory:" "create table a (id int); insert into a values (1); select * from a cross join lateral (select 1);" 2>&1 | grep -c 'syntax error' > sqlite.txt
```
