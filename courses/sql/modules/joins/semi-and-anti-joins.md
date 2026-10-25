---
id: semi-and-anti-joins
title: "Semi and anti joins"
summary: "Two joins with no syntax of their own: the semi join, which keeps a row if a match exists and never duplicates it, and the anti join, which keeps a row if no match exists. Four ways to write each, the one that returns three rows where two were meant, the NOT IN that returns nothing at all when the subquery contains a null, why NOT EXISTS and a LEFT JOIN with IS NULL do not have that fault, and the plan nodes — Semi Join and Anti Join — that tell you which of the four the planner actually got."
minutes: 22
objectives:
  - Write a semi join with EXISTS and with IN, and say why neither duplicates rows
  - Explain why a plain join is not a semi join
  - Write an anti join four ways and compare their results
  - Predict what NOT IN returns when the subquery yields a null
  - Read Semi Join and Anti Join nodes in a plan
  - Choose between EXISTS, IN, a join and a LEFT JOIN by what each guarantees
sources:
  - title: "PostgreSQL subquery expressions"
    url: https://www.postgresql.org/docs/18/functions-subquery.html
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
resources:
  - title: "PostgreSQL wiki, Don't Do This"
    url: https://wiki.postgresql.org/wiki/Don%27t_Do_This
    kind: reference
    note: "The project's own list, which includes NOT IN against a nullable column."
  - title: "MySQL subquery optimization"
    url: https://dev.mysql.com/doc/refman/8.4/en/subquery-optimization.html
    kind: reference
    note: "How MySQL turns IN and EXISTS subqueries into semi joins, and when it cannot."
---

The joins so far produce pairs. These two produce rows from one side only, decided by whether the other side has a match. They have no keyword of their own — you get them by writing `EXISTS`, `IN` or an outer join with an `IS NULL`, and the planner recognises the shape.

- A **semi join** keeps a left row if **at least one** right row matches. It never duplicates and it never adds columns.
- An **anti join** keeps a left row if **no** right row matches.

The same tables as the rest of the module, including one book whose `author_id` is null — which is the whole story of the second half of this lesson:

```console runnable
$ psql -c "select * from books order by id"
 id | author_id | title | year
----+-----------+-------+------
 10 |         1 | Tides | 2019
 11 |         1 | Reefs | 2021
 12 |         2 | Dunes | 2020
 13 |           | Anon  | 2018
(4 rows)
```

## The semi join, four ways

"Which authors have written at least one book?"

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors a where a.id in (select author_id from books)), (select count(*) from authors a where exists (select 1 from books b where b.author_id = a.id)), (select count(*) from authors a join books b on b.author_id = a.id), (select count(*) from (select distinct a.id from authors a join books b on b.author_id = a.id) x)"
2|2|3|2
```

Three of the four agree. The odd one out is the plain join, which returns 3 because Ana wrote two books and appears twice — it answers "which author-book pairs exist", a different question that happens to look the same when you only select the author's name. `SELECT DISTINCT` patches it back to 2, at the price of sorting or hashing the result to find the duplicates it should not have made.

```console runnable
$ psql -tA -c "select name from authors a where exists (select 1 from books b where b.author_id = a.id) order by name"
ana
bo
```

That is the semi join's guarantee, and it is worth stating as a rule: **`EXISTS` and `IN` cannot change the number of rows on the left side, and a join can.** When the question is "does a match exist", reaching for a join means remembering `DISTINCT` forever after.

Two more properties follow from the shape:

The `select 1` inside `EXISTS` is a convention, not a requirement. `EXISTS` asks only whether a row was produced; the select list is never evaluated, so `select 1`, `select *` and `select 1/0` all behave identically.

And you cannot use the inner table's columns outside the subquery, because it is not in the `FROM` clause:

```console runnable
$ psql -c "select a.name, b.title from authors a where exists (select 1 from books b where b.author_id = a.id)"
ERROR:  missing FROM-clause entry for table "b"
LINE 1: select a.name, b.title from authors a where exists (select 1...
                       ^
```

If you need a column from the other table, you need a real join — and then you need to think about duplicates. That is the trade, and it is the honest reason both forms exist.

## The anti join, four ways

"Which authors have written nothing?"

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors a where a.id not in (select author_id from books)), (select count(*) from authors a where not exists (select 1 from books b where b.author_id = a.id)), (select count(*) from authors a left join books b on b.author_id = a.id where b.id is null), (select count(*) from (select id from authors except select author_id from books) x)"
0|1|1|1
```

Three say one — Cy — and `NOT IN` says none at all.

## The NOT IN that can never say yes

`NOT IN` is not broken. It is doing exactly what three-valued logic requires, and the result is still a bug in almost every query that contains it.

```console runnable
$ psql -tA -F '|' -c "select coalesce((3 not in (1,2,null))::text,'null'), coalesce((3 in (1,2,null))::text,'null'), coalesce((3 not in (1,2))::text,'null')"
null|null|true
```

`3 not in (1, 2, null)` expands to `3 <> 1 and 3 <> 2 and 3 <> null`. The first two are true and the third is **unknown**, and true and unknown is unknown — so the whole expression is null, which `WHERE` treats as not true, so the row is dropped. Remove the null and the same test is plainly true.

The consequence is severe and silent: **if the subquery of a `NOT IN` yields even one null, the query returns no rows, whatever the data.** Not an error, not a warning — an empty result that looks like "there are none", which is a perfectly plausible answer.

Removing the nulls restores it:

```console runnable
$ psql -tA -c "select count(*) from authors a where a.id not in (select author_id from books where author_id is not null)"
1
```

That works, and it is still the wrong habit, because it only works as long as nobody forgets the filter. `NOT EXISTS` has no such failure mode:

```console runnable
$ psql -tA -c "select name from authors a where not exists (select 1 from books b where b.author_id = a.id) order by name"
cy
```

`NOT EXISTS` asks whether a matching row was produced. A book whose `author_id` is null does not match `b.author_id = a.id` for any author, so it simply is not a match — there is no three-valued arithmetic to go wrong, because the question is about rows, not about values.

The `LEFT JOIN … WHERE b.id IS NULL` form from the outer-joins lesson is equally safe, for the same reason. `EXCEPT` is safe too, and it deduplicates and compares whole rows, which is sometimes what you want and sometimes a surprise; [[subqueries-ctes-and-sets]] covers it.

**Use `NOT EXISTS`.** It is the only one of the four that is correct by construction, readable, and fast — and the comparison with `IN` from [[filtering-in-depth]] is the same argument seen from the value side rather than the row side.

## What the planner makes of them

PostgreSQL has real join nodes for both shapes:

```console runnable
$ psql -c "explain (costs off) select * from authors a where exists (select 1 from books b where b.author_id = a.id)"
            QUERY PLAN
-----------------------------------
 Hash Right Semi Join
   Hash Cond: (b.author_id = a.id)
   ->  Seq Scan on books b
   ->  Hash
         ->  Seq Scan on authors a
(5 rows)
```

```console runnable
$ psql -c "explain (costs off) select * from authors a where not exists (select 1 from books b where b.author_id = a.id)"
            QUERY PLAN
-----------------------------------
 Hash Right Anti Join
   Hash Cond: (b.author_id = a.id)
   ->  Seq Scan on books b
   ->  Hash
         ->  Seq Scan on authors a
(5 rows)
```

A semi join stops scanning a left row's matches as soon as it finds one, and an anti join stops as soon as it finds one and discards the row. Neither builds the pairs, which is why both are usually faster than the join-plus-`DISTINCT` that returns the same answer.

`IN` gets the same treatment — the planner recognises the shape, not the keyword:

```console runnable
$ psql -c "explain (costs off) select * from authors a where a.id in (select author_id from books)"
              QUERY PLAN
---------------------------------------
 Hash Right Semi Join
   Hash Cond: (books.author_id = a.id)
   ->  Seq Scan on books
   ->  Hash
         ->  Seq Scan on authors a
(5 rows)
```

`NOT IN` does not:

```console runnable
$ psql -c "explain (costs off) select * from authors a where a.id not in (select author_id from books)"
                      QUERY PLAN
------------------------------------------------------
 Seq Scan on authors a
   Filter: (NOT (ANY (id = (hashed SubPlan 1).col1)))
   SubPlan 1
     ->  Seq Scan on books
(4 rows)
```

No anti join node. Because of the null rule, the planner cannot treat `NOT IN` as an anti join: it has to build the whole subquery result and test every row against it, keeping the three-valued answer. On large tables that is the difference between a hash anti join and a scan with a `SubPlan` hanging off it. The correctness argument and the performance argument point the same way, which is unusual and worth noticing.

The `LEFT JOIN … IS NULL` form is correct but also misses the node:

```console runnable
$ psql -c "explain (costs off) select a.* from authors a left join books b on b.author_id = a.id where b.id is null"
            QUERY PLAN
-----------------------------------
 Hash Right Join
   Hash Cond: (b.author_id = a.id)
   Filter: (b.id IS NULL)
   ->  Seq Scan on books b
   ->  Hash
         ->  Seq Scan on authors a
(6 rows)
```

A full outer-style join, every pair built, then a filter that throws most of them away. For Cy and three books that costs nothing; for a million customers and ten million orders it builds ten million rows to keep a handful. [[explain-and-the-planner]] reads these in detail and [[query-tuning]] is where the fix lives, but the short version is that `NOT EXISTS` is the form that gets the good plan.

## The other two engines

Both agree about the semi join, the anti join, and the null:

```console runnable
$ sqlite3 ":memory:" "create table a (id int); create table b (aid int); insert into a values (1),(2),(3); insert into b values (1),(1),(2),(null); select count(*) from a where id in (select aid from b); select count(*) from a where id not in (select aid from b); select count(*) from a where not exists (select 1 from b where b.aid = a.id);"
2
0
1
```

```console runnable
$ mysql learner -N -B -e "create table a3 (id int); create table b3 (aid int); insert into a3 values (1),(2),(3); insert into b3 values (1),(1),(2),(null); select count(*) from a3 where id in (select aid from b3); select count(*) from a3 where id not in (select aid from b3); select count(*) from a3 where not exists (select 1 from b3 where b3.aid = a3.id); drop table a3; drop table b3;"
2
0
1
```

Two, none, one — in all three engines. The `NOT IN` null trap is in the SQL standard, not in any one implementation, so it travels with your query wherever you take it. [[other-engines]] has the differences that do not.

```quiz
id: semi-vs-join
question: "`authors JOIN books ON books.author_id = authors.id` returns 3 rows while `EXISTS` returns 2 authors. What is the difference?"
options:
  - text: "The join returns one row per matching pair, so an author with two books appears twice; a semi join returns each left row at most once"
    correct: true
  - text: "The join excludes the author whose book has a null key"
  - text: "EXISTS filters out duplicate books before joining"
  - text: "The join counts the books and EXISTS counts the authors; both are 3 if you count correctly"
explain: "They answer different questions. If you need columns from the other table, the join is the only option and DISTINCT or an aggregate handles the duplicates. If you only need to know that a match exists, EXISTS says so without creating rows you then have to remove."
```

```quiz
id: semi-not-in-null
question: "`where a.id not in (select author_id from books)` returns no rows, although one author has no books. Why?"
options:
  - text: "One book has a null author_id, so the test is true AND unknown for every author, which is unknown, and WHERE keeps only true"
    correct: true
  - text: "NOT IN requires an index on the subquery column and silently returns nothing without one"
  - text: "The subquery returns duplicates, which NOT IN cannot handle"
  - text: "NOT IN compares rows rather than values, so the types do not match"
explain: "NOT IN expands to a chain of <> joined by AND. A comparison with null is unknown, and anything AND unknown is at best unknown, so no row can ever be true. One null in the subquery empties the result regardless of the data."
```

```quiz
id: semi-not-exists-safe
question: "Why does NOT EXISTS give the right answer where NOT IN does not?"
options:
  - text: "It asks whether a matching row was produced, and a row whose key is null simply never matches — there is no three-valued value comparison to go wrong"
    correct: true
  - text: "It ignores nulls in the subquery by definition"
  - text: "It evaluates the subquery once and caches the non-null values"
  - text: "It implicitly adds IS NOT NULL to the correlation condition"
explain: "The question is about the existence of a row, not the truth of a value comparison across a list. A book with a null author_id fails the correlation for every author, so it contributes nothing — which is exactly what you meant. The same holds for a LEFT JOIN with IS NULL."
```

```quiz
id: semi-plan-nodes
question: "An EXISTS query plans as a Hash Semi Join and a NOT EXISTS as a Hash Anti Join, but NOT IN plans as a Seq Scan with a SubPlan. Why can the planner not use an anti join for NOT IN?"
options:
  - text: "Because NOT IN must preserve its three-valued result, which an anti join does not express; it has to build the subquery result and test against it"
    correct: true
  - text: "Because the subquery is uncorrelated and anti joins require a correlation"
  - text: "Because an anti join requires an index on both sides"
  - text: "It can, but only after ANALYZE has run on both tables"
explain: "An anti join means 'no matching row', which is not the same as 'the NOT IN expression is true'. When a null can appear, the two differ, so the planner keeps the literal semantics and loses the join node. Declaring the column NOT NULL lets it use the anti join again."
```

```quiz
id: semi-exists-select
question: "Does it matter what the subquery of EXISTS selects?"
options:
  - text: "No — the select list is never evaluated, so select 1, select * and anything else behave identically"
    correct: true
  - text: "Yes — select * is faster because the planner can use a covering index"
  - text: "Yes — the subquery must select exactly one column or it is an error"
  - text: "Yes — selecting a null column makes EXISTS return unknown"
explain: "EXISTS asks only whether a row was produced. The convention of writing select 1 is a habit from engines that once evaluated the list; it has no effect on PostgreSQL's plan or result, and neither does the number of columns."
```

```quiz
id: semi-left-join-cost
question: "`LEFT JOIN … WHERE b.id IS NULL` gives the same rows as NOT EXISTS. Why prefer NOT EXISTS on a large table?"
options:
  - text: "The left join builds every matching pair before the filter discards them, while an anti join stops at the first match for each left row"
    correct: true
  - text: "The left join returns wrong results when the key is nullable"
  - text: "The left join cannot use an index on the join key"
  - text: "There is no difference; the planner rewrites one into the other"
explain: "Both are correct. The plan differs: the outer join materializes the pairs and filters afterwards, which costs one row per match, while the anti join short-circuits per left row. On small tables it does not matter; on ten million orders it is the whole query."
```

```mistakes
- **`NOT IN` against a column that can be null.** One null and the result is empty, with no error. Use `NOT EXISTS`.
- **Filtering the nulls out of a `NOT IN` subquery and calling it fixed.** It works until somebody edits the subquery.
- **A plain join when you meant "at least one".** It duplicates the left row once per match.
- **Reaching for `DISTINCT` to undo that.** The duplicates should not have been made; `EXISTS` does not make them.
- **Trying to select the inner table's columns beside `EXISTS`.** They are not in scope; if you need them, join.
- **Thinking `select 1` inside `EXISTS` is a performance trick.** The select list is never evaluated.
- **Writing `LEFT JOIN … IS NULL` on large tables out of habit.** Correct, but it builds every pair first.
- **Assuming the `NOT IN` trap is a PostgreSQL quirk.** It is in the standard, and SQLite and MySQL do the same.
```

## Practice

```task
id: semi-four-ways
title: "Four ways to ask whether a match exists"
goal: |
  In `/home/learner/lab/joins/semi`, the setup has created `authors` with three rows and `books`
  with four, one of which has a null `author_id`. Two authors have written something.

  1. Write `counts.txt`: one line, `a|b|c|d`, the row counts of the four forms of "authors who
     have written at least one book": `IN`, `EXISTS`, a plain inner join, and the same join
     wrapped so that only distinct author ids are counted.
  2. Write `who.txt`: one line per author who has written something, from the `EXISTS` form,
     ordered by name.
  3. Write `plan.txt`: one line, `a|b`, the number of plan lines naming a semi join in
     `explain (costs off)` of the `EXISTS` form and of the `IN` form.
  4. Write `scope.txt`: the number of lines reporting a missing FROM-clause entry, from selecting
     a column of the inner table beside an `EXISTS`.
folder: /home/learner/lab/joins/semi
setup: |
  mkdir -p /home/learner/lab/joins/semi
  rm -f /home/learner/lab/joins/semi/*.txt
  psql -q -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)" \
    -c "ANALYZE authors" \
    -c "ANALYZE books"
hints:
  - "The plain join is the one that disagrees, because one author wrote two books."
  - "`select distinct a.id` inside a derived table is one way to count the authors rather than the pairs."
  - "A plan line naming a semi join can be counted with `grep -c 'Semi Join'`."
checks:
  - name: "Three agree and the join does not"
    run: cat /home/learner/lab/joins/semi/counts.txt
    expect: "2|2|3|2"
  - name: "The two who wrote something"
    run: cat /home/learner/lab/joins/semi/who.txt
    expect: |
      ana
      bo
  - name: "Both forms get a semi join"
    run: cat /home/learner/lab/joins/semi/plan.txt
    expect: "1|1"
  - name: "The inner table is not in scope outside"
    run: cat /home/learner/lab/joins/semi/scope.txt
    expect: "1"
solution: |
  cd /home/learner/lab/joins/semi
  psql -tA -F '|' -c "select (select count(*) from authors a where a.id in (select author_id from books)), (select count(*) from authors a where exists (select 1 from books b where b.author_id = a.id)), (select count(*) from authors a join books b on b.author_id = a.id), (select count(*) from (select distinct a.id from authors a join books b on b.author_id = a.id) x)" > counts.txt
  psql -tA -c "select name from authors a where exists (select 1 from books b where b.author_id = a.id) order by name" > who.txt
  A=$(psql -c "explain (costs off) select * from authors a where exists (select 1 from books b where b.author_id = a.id)" | grep -c 'Semi Join')
  B=$(psql -c "explain (costs off) select * from authors a where a.id in (select author_id from books)" | grep -c 'Semi Join')
  echo "$A|$B" > plan.txt
  psql -c "select a.name, b.title from authors a where exists (select 1 from books b where b.author_id = a.id)" 2>&1 | grep -c 'missing FROM-clause entry' > scope.txt
```

```task
id: semi-the-null-trap
title: "The NOT IN that answers nothing"
goal: |
  In `/home/learner/lab/joins/antinull`, the setup has created the same `authors` and `books`.
  Exactly one author has written nothing.

  1. Write `counts.txt`: one line, `a|b|c|d`, the row counts of the four forms of "authors who
     have written nothing": `NOT IN`, `NOT EXISTS`, a left join with an `IS NULL` test on the
     book id, and an `EXCEPT` of the two id lists.
  2. Write `fixed.txt`: the row count of the `NOT IN` form once the subquery excludes null author
     ids.
  3. Write `logic.txt`: one line, `a|b|c`, the values of `3 not in (1,2,null)`, `3 in (1,2,null)`
     and `3 not in (1,2)`, each cast to text and shown as `null` when it is null.
  4. Write `who.txt`: the name of the author who has written nothing, from the `NOT EXISTS` form.
folder: /home/learner/lab/joins/antinull
setup: |
  mkdir -p /home/learner/lab/joins/antinull
  rm -f /home/learner/lab/joins/antinull/*.txt
  psql -q -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)"
hints:
  - "One of the four returns nothing, and the data is not the reason."
  - "`coalesce(expr::text, 'null')` prints a null boolean as the word rather than as a blank."
  - "`EXCEPT` takes two select lists of the same shape, not a condition."
checks:
  - name: "Three say one and NOT IN says none"
    run: cat /home/learner/lab/joins/antinull/counts.txt
    expect: "0|1|1|1"
  - name: "Excluding the null restores the answer"
    run: cat /home/learner/lab/joins/antinull/fixed.txt
    expect: "1"
  - name: "Unknown, unknown, and true"
    run: cat /home/learner/lab/joins/antinull/logic.txt
    expect: "null|null|true"
  - name: "The author with nothing to show"
    run: cat /home/learner/lab/joins/antinull/who.txt
    expect: "cy"
solution: |
  cd /home/learner/lab/joins/antinull
  psql -tA -F '|' -c "select (select count(*) from authors a where a.id not in (select author_id from books)), (select count(*) from authors a where not exists (select 1 from books b where b.author_id = a.id)), (select count(*) from authors a left join books b on b.author_id = a.id where b.id is null), (select count(*) from (select id from authors except select author_id from books) x)" > counts.txt
  psql -tA -c "select count(*) from authors a where a.id not in (select author_id from books where author_id is not null)" > fixed.txt
  psql -tA -F '|' -c "select coalesce((3 not in (1,2,null))::text,'null'), coalesce((3 in (1,2,null))::text,'null'), coalesce((3 not in (1,2))::text,'null')" > logic.txt
  psql -tA -c "select name from authors a where not exists (select 1 from books b where b.author_id = a.id) order by name" > who.txt
```

```task
id: semi-what-the-planner-gets
title: "Which of the four gets the join node"
goal: |
  In `/home/learner/lab/joins/antiplan`, the setup has created the same two tables and analyzed
  them.

  1. Write `nodes.txt`: one line, `a|b|c|d`, the number of plan lines naming a semi join in the
     `EXISTS` plan, an anti join in the `NOT EXISTS` plan, an anti join in the `NOT IN` plan, and
     an anti join in the left-join-with-`IS NULL` plan.
  2. Write `subplan.txt`: the number of lines in the `NOT IN` plan that are a sub-plan heading on
     their own — a line consisting of the word SubPlan and a number.
  3. Write `filter.txt`: the number of lines mentioning `IS NULL` in the left-join plan.
  4. Write `engines.txt`: one line, `a|b|c`, from SQLite over a three-row table and a four-row
     table whose key column holds a null: the counts returned by `IN`, by `NOT IN` and by
     `NOT EXISTS`.
folder: /home/learner/lab/joins/antiplan
setup: |
  mkdir -p /home/learner/lab/joins/antiplan
  rm -f /home/learner/lab/joins/antiplan/*.txt
  psql -q -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)" \
    -c "ANALYZE authors" \
    -c "ANALYZE books"
hints:
  - "Two of the four plans have no join node for the shape at all."
  - "`grep -c -E '^ *SubPlan [0-9]+$'` counts only the sub-plan headings, not the lines that mention one."
  - "SQLite can concatenate three scalar subqueries with the pipe operator to make one line."
checks:
  - name: "A node for the two that deserve one"
    run: cat /home/learner/lab/joins/antiplan/nodes.txt
    expect: "1|1|0|0"
  - name: "NOT IN gets a sub-plan instead"
    run: cat /home/learner/lab/joins/antiplan/subplan.txt
    expect: "1"
  - name: "The left join filters after the fact"
    run: cat /home/learner/lab/joins/antiplan/filter.txt
    expect: "1"
  - name: "The same three answers in SQLite"
    run: cat /home/learner/lab/joins/antiplan/engines.txt
    expect: "2|0|1"
solution: |
  cd /home/learner/lab/joins/antiplan
  A=$(psql -c "explain (costs off) select * from authors a where exists (select 1 from books b where b.author_id = a.id)" | grep -c 'Semi Join')
  B=$(psql -c "explain (costs off) select * from authors a where not exists (select 1 from books b where b.author_id = a.id)" | grep -c 'Anti Join')
  C=$(psql -c "explain (costs off) select * from authors a where a.id not in (select author_id from books)" | grep -c 'Anti Join')
  D=$(psql -c "explain (costs off) select a.* from authors a left join books b on b.author_id = a.id where b.id is null" | grep -c 'Anti Join')
  echo "$A|$B|$C|$D" > nodes.txt
  psql -c "explain (costs off) select * from authors a where a.id not in (select author_id from books)" | grep -c -E '^ *SubPlan [0-9]+$' > subplan.txt
  psql -c "explain (costs off) select a.* from authors a left join books b on b.author_id = a.id where b.id is null" | grep -c 'IS NULL' > filter.txt
  sqlite3 ":memory:" "create table a (id int); create table b (aid int); insert into a values (1),(2),(3); insert into b values (1),(1),(2),(null); select (select count(*) from a where id in (select aid from b)) || '|' || (select count(*) from a where id not in (select aid from b)) || '|' || (select count(*) from a where not exists (select 1 from b where b.aid = a.id));" > engines.txt
```
