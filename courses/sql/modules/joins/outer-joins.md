---
id: outer-joins
title: "Outer joins"
summary: "Keeping the rows an inner join would have thrown away: LEFT, RIGHT and FULL, the nulls the missing side leaves behind, the one-word difference between a condition in ON and the same condition in WHERE that turns an outer join back into an inner one, the anti-join that finds the rows with no partner, why count(*) says one for an author with no books, the stored null you cannot tell apart from a manufactured one, the inner join further down a chain that quietly undoes the outer join above it, and the plan that renames your LEFT JOIN."
minutes: 25
objectives:
  - Write LEFT, RIGHT and FULL joins and predict each one's row count
  - Read the nulls an outer join manufactures for the missing side
  - Explain why a condition in ON and the same condition in WHERE give different answers
  - Find rows with no partner using the IS NULL anti-join pattern
  - Avoid the count(*) that reports one for a row that matched nothing
  - Tell a stored null apart from a null the join invented
  - Recognise a chain where an inner join cancels an outer join above it
sources:
  - title: "PostgreSQL joined tables"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-JOIN
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
resources:
  - title: "MySQL outer join simplification"
    url: https://dev.mysql.com/doc/refman/8.4/en/outer-join-simplification.html
    kind: reference
    note: "The optimizer's own description of when it converts an outer join to an inner one, which is the plan-level version of this lesson's WHERE trap."
  - title: "SQLite query language, join operators"
    url: https://www.sqlite.org/syntax/join-operator.html
    kind: reference
    note: "Where RIGHT and FULL appear, with the version that added them."
---

An inner join keeps the pairs that matched. An outer join keeps those too, and adds back the rows from one side, or both, that matched nothing — filling the other side's columns with nulls. That is the whole idea; the rest of the lesson is the three or four ways it surprises people.

The same tables as the last lesson, with Cy who wrote nothing and Anon who was written by nobody:

```console runnable
$ psql -c "select * from authors order by id" -c "select * from books order by id"
 id | name | country
----+------+---------
  1 | ana  | pt
  2 | bo   | br
  3 | cy   | pt
(3 rows)

 id | author_id | title | year
----+-----------+-------+------
 10 |         1 | Tides | 2019
 11 |         1 | Reefs | 2021
 12 |         2 | Dunes | 2020
 13 |           | Anon  | 2018
(4 rows)
```

## The three of them

```console runnable
$ psql -c "select a.name, b.title from authors a left join books b on b.author_id = a.id order by a.name, b.title"
 name | title
------+-------
 ana  | Reefs
 ana  | Tides
 bo   | Dunes
 cy   |
(4 rows)
```

Cy is back, with a blank where the title would be. The blank is a null: there is no book, so there is nothing to put there, and `LEFT JOIN` is a promise that **every row of the left table appears at least once**.

`RIGHT JOIN` makes the same promise about the right table:

```console runnable
$ psql -c "select a.name, b.title from authors a right join books b on b.author_id = a.id order by b.title"
 name | title
------+-------
      | Anon
 bo   | Dunes
 ana  | Reefs
 ana  | Tides
(4 rows)
```

`FULL JOIN` makes it about both:

```console runnable
$ psql -c "select a.name, b.title from authors a full join books b on b.author_id = a.id order by a.name nulls last, b.title"
 name | title
------+-------
 ana  | Reefs
 ana  | Tides
 bo   | Dunes
 cy   |
      | Anon
(5 rows)
```

Four counts, side by side:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors a join books b on b.author_id = a.id), (select count(*) from authors a left join books b on b.author_id = a.id), (select count(*) from authors a right join books b on b.author_id = a.id), (select count(*) from authors a full join books b on b.author_id = a.id)"
3|4|4|5
```

Three matched pairs, plus one unmatched author on the left, plus one unmatched book on the right. Every outer join's row count is the inner count plus the rows the named side could not match — which is also the reason an outer join can never return fewer rows than the inner join of the same tables.

`OUTER` is an optional noise word: `LEFT OUTER JOIN` and `LEFT JOIN` are the same thing, and `INNER JOIN` and `JOIN` are the same thing. Most people write the short forms.

`RIGHT JOIN` is `LEFT JOIN` with the tables written in the other order, and nothing else:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from (select a.name, b.title from authors a right join books b on b.author_id = a.id) x) = (select count(*) from (select a.name, b.title from books b left join authors a on b.author_id = a.id) y)"
t
```

Because of that, a lot of teams write only `LEFT JOIN` and order the tables to suit. A query that mixes `LEFT` and `RIGHT` in one `FROM` clause is hard to read, and reordering it later changes what it means.

## ON and WHERE part company

For an inner join, moving a condition between `ON` and `WHERE` changed nothing. Here it changes everything:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors a left join books b on b.author_id = a.id and b.year > 2019), (select count(*) from authors a left join books b on b.author_id = a.id where b.year > 2019)"
3|2
```

With the condition in `ON`:

```console runnable
$ psql -c "select a.name, coalesce(b.title,'(none)') as title from authors a left join books b on b.author_id = a.id and b.year > 2019 order by a.name, title"
 name | title
------+--------
 ana  | Reefs
 bo   | Dunes
 cy   | (none)
(3 rows)
```

With it in `WHERE`:

```console runnable
$ psql -c "select a.name, b.title from authors a left join books b on b.author_id = a.id where b.year > 2019 order by a.name, b.title"
 name | title
------+-------
 ana  | Reefs
 bo   | Dunes
(2 rows)
```

The order of operations explains it. `ON` decides which rows **match**: Tides fails the year test, so Ana keeps only Reefs, and Cy still matches nothing and is still kept with nulls. `WHERE` runs after the join has been formed, on the rows it produced — and Cy's row has `b.year` null, so `null > 2019` is unknown, and the filter discards the very row the `LEFT JOIN` was there to preserve.

That is the trap, and it is worth saying in its blunt form: **a WHERE condition on the nullable side of an outer join turns it back into an inner join.** The planner knows this too; MySQL's manual calls the rewrite "outer join simplification" and does it deliberately.

Two rules keep you out of it:

- Conditions that decide what counts as a match go in `ON`.
- Conditions that filter the result go in `WHERE` — and if one mentions the outer side, write `or b.id is null` on purpose, or accept that you meant an inner join.

```console runnable
$ psql -c "select a.name, b.title from authors a left join books b on b.author_id = a.id where b.year > 2019 or b.id is null order by a.name"
 name | title
------+-------
 ana  | Reefs
 bo   | Dunes
 cy   |
(3 rows)
```

## Finding the rows with no partner

If a `WHERE … IS NULL` on the outer side destroys the join, the same expression used on purpose is how you ask for exactly the unmatched rows:

```console runnable
$ psql -c "select a.name from authors a left join books b on b.author_id = a.id where b.id is null"
 name
------
 cy
(1 row)
```

This is the **anti-join**, and it is the standard way to ask "which rows on this side have nothing on that side": authors with no books, orders with no payment, users who never logged in. Test a column that cannot be null in the right table — a primary key is ideal — because that null can only have come from the join.

A `FULL JOIN` asks it of both sides at once:

```console runnable
$ psql -c "select coalesce(a.name,'(no author)') as who, coalesce(b.title,'(no book)') as what from authors a full join books b on b.author_id = a.id where a.id is null or b.id is null order by who, what"
     who     |   what
-------------+-----------
 (no author) | Anon
 cy          | (no book)
(2 rows)
```

That query is a reconciliation report in one statement: everything on either side that the other side does not know about. `EXISTS` and `NOT EXISTS` do the same job with different trade-offs, and the semi-and-anti-join lesson later in this module compares them properly.

## The count that lies

```console runnable
$ psql -c "select a.name, count(*) as star, count(b.id) as books from authors a left join books b on b.author_id = a.id group by a.name order by a.name"
 name | star | books
------+------+-------
 ana  |    2 |     2
 bo   |    1 |     1
 cy   |    1 |     0
(3 rows)
```

Cy wrote no books and `count(*)` says 1, because the outer join gave Cy one row — a row with nulls in it, but a row. `count(*)` counts rows; `count(b.id)` counts non-null values of that column, which is 0 for a row that matched nothing.

**After a LEFT JOIN, count a column from the right-hand table, never `count(*)`.** The same applies to `sum`, `avg` and the rest in a quieter way: they skip nulls, so `sum(b.year)` over Cy's row is null rather than 0, and `coalesce(sum(b.year), 0)` is how you get a number. [[grouping-and-aggregates]] has the full set of rules for nulls in aggregates.

## Two kinds of null

A null in the output of an outer join may be one the join invented, or one that was in the table all along. Nothing in the value distinguishes them:

```console runnable
$ psql -c "create table notes (book_id int, note text)" -c "insert into notes values (10,'kept'),(12,null)"
CREATE TABLE
INSERT 0 2
```

```console runnable
$ psql -c "select b.title, n.note, (n.book_id is null) as no_row from books b left join notes n on n.book_id = b.id order by b.title"
 title | note | no_row
-------+------+--------
 Anon  |      | t
 Dunes |      | f
 Reefs |      | t
 Tides | kept | f
(4 rows)
```

Dunes has a note row whose text is null. Reefs and Anon have no note row at all. The `note` column cannot tell you which is which — only a column that is never null in the source table can, which is what `no_row` tests.

The difference is not academic:

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where n.note is null), count(*) filter (where n.book_id is null) from books b left join notes n on n.book_id = b.id"
3|2
```

"Books with no note text" is 3 and "books with no note row" is 2, and a report that asked one question and computed the other is wrong by one row. This is the same three-valued logic as [[filtering-in-depth]], met from a new direction: the join does not mark its nulls.

`USING` needs the column to have the same name on both sides, which `books.id` and `notes.book_id` do not. With a copy of the books keyed `book_id`, it behaves as you would expect, merging the key into a single column that is never null on either side:

```console runnable
$ psql -q -c "CREATE TABLE book_key AS SELECT id AS book_id, author_id, title, year FROM books"
$ psql -c "select * from book_key b left join notes n using (book_id) order by b.book_id"
 book_id | author_id | title | year | note
---------+-----------+-------+------+------
      10 |         1 | Tides | 2019 | kept
      11 |         1 | Reefs | 2021 |
      12 |         2 | Dunes | 2020 |
      13 |           | Anon  | 2018 |
(4 rows)
```

(The `books` key is called `id`, so that example renames it to `book_id` first; the next-but-one lesson is about `USING` and `NATURAL` properly.)

## A chain that loses what the first join kept

Join types in a chain are applied left to right, and an inner join further down undoes an outer join above it:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from authors a left join books b on b.author_id = a.id join sales s on s.book_id = b.id), (select count(*) from authors a left join books b on b.author_id = a.id left join sales s on s.book_id = b.id)"
4|5
```

Four rows against five. Cy survived the `LEFT JOIN` with a null `b.id`, then the inner join to `sales` asked for `s.book_id = b.id` with `b.id` null, which is not true, so Cy was dropped. The second query keeps Cy:

```console runnable
$ psql -c "select a.name, b.title, s.region from authors a left join books b on b.author_id = a.id left join sales s on s.book_id = b.id order by a.name, b.title, s.region"
 name | title | region
------+-------+--------
 ana  | Reefs | eu
 ana  | Tides | eu
 ana  | Tides | us
 bo   | Dunes | us
 cy   |       |
(5 rows)
```

**Once a chain goes outer, every join after it on the same branch must be outer too**, or the row you preserved is thrown away two lines later. This is the version of the `WHERE` trap that hides in a long query, because nothing about the third join looks wrong on its own.

## What the plan calls it

```console runnable
$ psql -c "explain (costs off) select a.name, b.title from authors a left join books b on b.author_id = a.id"
            QUERY PLAN
-----------------------------------
 Hash Right Join
   Hash Cond: (b.author_id = a.id)
   ->  Seq Scan on books b
   ->  Hash
         ->  Seq Scan on authors a
(5 rows)
```

The query says `LEFT JOIN` and the plan says `Hash Right Join`. Nothing is wrong: the planner put `books` on the outside and `authors` in the hash table, which swaps which side is which, so the preserved side is now on the right. The result is identical. A full join has no such freedom, because both sides are preserved:

```console runnable
$ psql -c "explain (costs off) select a.name, b.title from authors a full join books b on b.author_id = a.id"
            QUERY PLAN
-----------------------------------
 Hash Full Join
   Hash Cond: (b.author_id = a.id)
   ->  Seq Scan on books b
   ->  Hash
         ->  Seq Scan on authors a
(5 rows)
```

Full joins are also the most restricted: PostgreSQL can only do them by hash or merge, never by nested loop, which is why a full join on an inequality is refused outright. [[explain-and-the-planner]] is where the rest of this belongs.

## The other two engines

SQLite 3.46 has all three:

```console runnable
$ sqlite3 ":memory:" "create table a (id int, name text); create table b (id int, a_id int, title text); insert into a values (1,'ana'),(2,'bo'),(3,'cy'); insert into b values (10,1,'Tides'),(11,1,'Reefs'),(12,2,'Dunes'),(13,null,'Anon'); select count(*) from a left join b on b.a_id = a.id; select count(*) from a right join b on b.a_id = a.id; select count(*) from a full join b on b.a_id = a.id;"
4
4
5
```

It did not always: `LEFT JOIN` has been there since the beginning, and `RIGHT` and `FULL` arrived only in 3.39, released in 2022. Code that must run on an older SQLite writes the left join with the tables swapped.

MySQL 8.4 has two of the three:

```console runnable
$ mysql learner -N -B -e "select count(*) from au a left join bk b on b.author_id = a.id; select count(*) from au a right join bk b on b.author_id = a.id"
4
4
```

```console runnable
$ mysql learner -N -B -e "select count(*) from au a full join bk b on b.author_id = a.id"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'full join bk b on b.author_id = a.id' at line 1
```

There is no `FULL JOIN` in MySQL. The portable rewrite is a left join unioned with the right join's unmatched rows, which [[other-engines]] spells out.

```quiz
id: outer-on-vs-where
question: "`left join books b on b.author_id = a.id where b.year > 2019` returns 2 rows; moving the year test into ON returns 3. Why?"
options:
  - text: "ON decides what matches, so unmatched authors are still kept with nulls; WHERE runs on the joined rows and discards those, since null > 2019 is unknown"
    correct: true
  - text: "WHERE is evaluated before the join, so it filters books before they can be matched"
  - text: "The ON form counts the null row twice"
  - text: "A condition in ON is applied to both tables and one in WHERE only to the right one"
explain: "The join is formed first, giving each unmatched left row a set of nulls; the WHERE then tests those nulls and the result is unknown, so the row is dropped. A condition on the nullable side of an outer join, written in WHERE, silently converts it to an inner join."
```

```quiz
id: outer-count-star
question: "After `authors LEFT JOIN books`, an author with no books shows `count(*)` of 1. What should the query use instead?"
options:
  - text: "count(b.id) — a column from the right table, which counts non-null values and gives 0"
    correct: true
  - text: "count(distinct *), which removes the manufactured row"
  - text: "count(*) - 1, since the outer join adds exactly one row per unmatched author"
  - text: "sum(1) filter (where true), which ignores nulls"
explain: "The outer join really did produce a row for that author, so count(*) is 1 and is not wrong about rows — it is the wrong question. Counting a column from the preserved-against side skips the null and gives 0. The same care applies to sum and avg, where coalesce supplies the 0."
```

```quiz
id: outer-anti-join
question: "Which rows does `authors a LEFT JOIN books b ON b.author_id = a.id WHERE b.id IS NULL` return, and why test `b.id` in particular?"
options:
  - text: "Authors with no books — and b.id is the primary key, so a null there can only have been manufactured by the join"
    correct: true
  - "Books with no author, because the null is on the books side"
  - text: "All authors, since b.id is null for every row of a left join"
  - text: "Nothing, because a WHERE on the outer side always empties the result"
explain: "Testing a column that is never null in the source table is what makes the pattern reliable: a null in b.id cannot have come from the data. Testing a nullable column like b.title would also match a book whose title happens to be null."
```

```quiz
id: outer-two-nulls
question: "A LEFT JOIN to `notes` shows a null note for three books, but only two of them have no note row. What distinguishes them?"
options:
  - text: "One book has a note row whose text is null; a non-nullable column of notes, such as its key, is the only way to tell"
    correct: true
  - text: "The join marks manufactured nulls, which `is distinct from` can detect"
  - text: "A stored null prints as an empty string and a manufactured one prints as nothing"
  - text: "count(*) counts the stored null and count(note) counts neither"
explain: "A null is a null; nothing in the value records where it came from. Only a column that cannot be null in the source table separates 'no row matched' from 'the row matched and that field was empty' — and the two answer different questions, so a report that confuses them is off by the difference."
```

```quiz
id: outer-chain
question: "`authors LEFT JOIN books JOIN sales` returns 4 rows while `authors LEFT JOIN books LEFT JOIN sales` returns 5. What happened to the fifth?"
options:
  - text: "The author with no books survived the first join with a null book id, and the inner join to sales then failed to match that null and dropped the row"
    correct: true
  - text: "The inner join deduplicated two identical rows"
  - text: "The second LEFT JOIN added a row that does not exist in the data"
  - text: "Joins are applied right to left, so the inner join ran first"
explain: "Joins chain left to right, and each one filters what the previous one produced. A preserved row carries nulls in the columns of the side it failed to match, and an inner join on those columns throws it away. Once a chain goes outer, the joins after it on that branch must be outer too."
```

```quiz
id: outer-engines
question: "Which of the three joins is missing from MySQL 8.4, and what is the usual rewrite?"
options:
  - text: "FULL JOIN — written as a LEFT JOIN unioned with the rows of the RIGHT JOIN that have no left match"
    correct: true
  - text: "RIGHT JOIN — written as a LEFT JOIN with the tables in the other order"
  - text: "LEFT JOIN — written as a correlated subquery per row"
  - text: "None; all three exist, but FULL JOIN requires an index on both keys"
explain: "MySQL has LEFT and RIGHT but no FULL, and a query using it fails with a syntax error at the words FULL JOIN. SQLite gained RIGHT and FULL in 3.39, so older versions need the same kind of rewrite."
```

```mistakes
- **Filtering the nullable side in WHERE.** It turns the outer join back into an inner join. Put match conditions in `ON`, or add `or b.key is null` on purpose.
- **`count(*)` after a LEFT JOIN.** An unmatched row is still a row. Count a column from the other table.
- **Testing a nullable column in an anti-join.** `where b.title is null` also matches a book with no title. Test the key.
- **Reading a null in the result as "no matching row".** It may have been stored that way. Only a non-nullable column of the source table tells you.
- **An inner join later in an outer chain.** It discards exactly the rows the outer join preserved, and looks innocent on its own line.
- **Mixing LEFT and RIGHT in one FROM clause.** Readable to nobody, and reordering the tables later changes the meaning.
- **Expecting FULL JOIN to work everywhere.** MySQL has no such clause, and SQLite gained one only in 3.39.
- **Reading the plan's join name as a bug.** A LEFT JOIN may appear as `Hash Right Join` because the planner swapped the inputs; the result is the same.
```

## Practice

```task
id: outer-three-joins
title: "The rows an inner join would have dropped"
goal: |
  In `/home/learner/lab/joins/outer`, the setup has created `authors` with three rows — one of whom
  wrote nothing — and `books` with four, one of which has a null `author_id`.

  1. Write `counts.txt`: one line, `a|b|c|d`, the row counts of the inner, left, right and full
     joins of `authors` to `books` on `books.author_id = authors.id`.
  2. Write `left.txt`: one line per row of the left join, `name|title`, with a title of `(none)`
     where there is no book, ordered by name then title.
  3. Write `unmatched.txt`: one line per row of the full join that matched nothing on one side,
     `who|what`, writing `(no author)` and `(no book)` for the missing side, ordered by both
     columns.
  4. Write `counts2.txt`: one line per author, `name|star|books`, the `count(*)` and the count of
     book ids over the left join, grouped by name and ordered by it.
folder: /home/learner/lab/joins/outer
setup: |
  mkdir -p /home/learner/lab/joins/outer
  rm -f /home/learner/lab/joins/outer/*.txt
  psql -q -c "DROP TABLE IF EXISTS sales CASCADE" \
    -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)"
hints:
  - "Four scalar subqueries in one select put the four counts on one line."
  - "`coalesce(b.title, '(none)')` supplies the text for a row that matched nothing."
  - "A row of a full join that matched nothing has a null on one side; test the key, not the text."
checks:
  - name: "Inner, left, right and full"
    run: cat /home/learner/lab/joins/outer/counts.txt
    expect: "3|4|4|5"
  - name: "The author with no books is kept"
    run: cat /home/learner/lab/joins/outer/left.txt
    expect: |
      ana|Reefs
      ana|Tides
      bo|Dunes
      cy|(none)
  - name: "Both orphans, from one query"
    run: cat /home/learner/lab/joins/outer/unmatched.txt
    expect: |
      (no author)|Anon
      cy|(no book)
  - name: "A star that counts one and a column that counts none"
    run: cat /home/learner/lab/joins/outer/counts2.txt
    expect: |
      ana|2|2
      bo|1|1
      cy|1|0
solution: |
  cd /home/learner/lab/joins/outer
  psql -tA -F '|' -c "select (select count(*) from authors a join books b on b.author_id = a.id), (select count(*) from authors a left join books b on b.author_id = a.id), (select count(*) from authors a right join books b on b.author_id = a.id), (select count(*) from authors a full join books b on b.author_id = a.id)" > counts.txt
  psql -tA -F '|' -c "select a.name, coalesce(b.title,'(none)') from authors a left join books b on b.author_id = a.id order by a.name, 2" > left.txt
  psql -tA -F '|' -c "select coalesce(a.name,'(no author)'), coalesce(b.title,'(no book)') from authors a full join books b on b.author_id = a.id where a.id is null or b.id is null order by 1, 2" > unmatched.txt
  psql -tA -F '|' -c "select a.name, count(*), count(b.id) from authors a left join books b on b.author_id = a.id group by a.name order by a.name" > counts2.txt
```

```task
id: outer-on-and-where
title: "The same condition in two places"
goal: |
  In `/home/learner/lab/joins/onwhere`, the setup has created the same `authors` and `books`.

  1. Write `on.txt`: one line per row of the left join whose `ON` clause also requires
     `b.year > 2019`, as `name|title`, with `(none)` where there is no book, ordered by name then
     title.
  2. Write `where.txt`: one line per row of the left join with the year test in `WHERE` instead, as
     `name|title`, ordered by name then title.
  3. Write `counts.txt`: one line, `a|b`, the row counts of those two queries.
  4. Write `swap.txt`: one line holding whether a right join of `authors` to `books` returns the
     same number of rows as the left join of `books` to `authors`.
folder: /home/learner/lab/joins/onwhere
setup: |
  mkdir -p /home/learner/lab/joins/onwhere
  rm -f /home/learner/lab/joins/onwhere/*.txt
  psql -q -c "DROP TABLE IF EXISTS sales CASCADE" \
    -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)"
hints:
  - "An extra condition in ON is joined to the key test with AND."
  - "The author with no books survives the ON form and not the WHERE form."
  - "A comparison of two scalar subqueries with = yields t or f on one line."
checks:
  - name: "In ON, the unmatched author survives"
    run: cat /home/learner/lab/joins/onwhere/on.txt
    expect: |
      ana|Reefs
      bo|Dunes
      cy|(none)
  - name: "In WHERE, it does not"
    run: cat /home/learner/lab/joins/onwhere/where.txt
    expect: |
      ana|Reefs
      bo|Dunes
  - name: "Three rows against two"
    run: cat /home/learner/lab/joins/onwhere/counts.txt
    expect: "3|2"
  - name: "Right is left with the sides swapped"
    run: cat /home/learner/lab/joins/onwhere/swap.txt
    expect: "t"
solution: |
  cd /home/learner/lab/joins/onwhere
  psql -tA -F '|' -c "select a.name, coalesce(b.title,'(none)') from authors a left join books b on b.author_id = a.id and b.year > 2019 order by a.name, 2" > on.txt
  psql -tA -F '|' -c "select a.name, b.title from authors a left join books b on b.author_id = a.id where b.year > 2019 order by a.name, b.title" > where.txt
  psql -tA -F '|' -c "select (select count(*) from authors a left join books b on b.author_id = a.id and b.year > 2019), (select count(*) from authors a left join books b on b.author_id = a.id where b.year > 2019)" > counts.txt
  psql -tA -F '|' -c "select (select count(*) from (select a.name, b.title from authors a right join books b on b.author_id = a.id) x) = (select count(*) from (select a.name, b.title from books b left join authors a on b.author_id = a.id) y)" > swap.txt
```

```task
id: outer-nulls-and-chains
title: "Two kinds of null, and a chain that drops a row"
goal: |
  In `/home/learner/lab/joins/chainnull`, the setup has created `authors`, `books`, `sales` and a
  `notes` table holding a note for book 10 and a note row for book 12 whose text is null.

  1. Write `notes.txt`: one line per book, `title|note|no_row`, where `note` is the note text or
     `-` when it is null, and `no_row` says whether the book has no note row at all, ordered by
     title.
  2. Write `twonulls.txt`: one line, `a|b`, the number of joined rows whose note text is null and
     the number whose note row is missing.
  3. Write `chain.txt`: one line, `a|b`, the row counts of `authors` left joined to `books` and
     then inner joined to `sales`, and of the same chain with the second join also outer.
  4. Write `plan.txt`: one line, `a|b`, the number of plan lines naming a full join in the full
     join's plan, and the number naming any join in the left join's plan.
folder: /home/learner/lab/joins/chainnull
setup: |
  mkdir -p /home/learner/lab/joins/chainnull
  rm -f /home/learner/lab/joins/chainnull/*.txt
  psql -q -c "DROP TABLE IF EXISTS notes CASCADE" \
    -c "DROP TABLE IF EXISTS sales CASCADE" \
    -c "DROP TABLE IF EXISTS books CASCADE" \
    -c "DROP TABLE IF EXISTS authors CASCADE" \
    -c "CREATE TABLE authors (id int primary key, name text, country text)" \
    -c "CREATE TABLE books (id int primary key, author_id int references authors(id), title text, year int)" \
    -c "CREATE TABLE sales (book_id int, qty int, region text)" \
    -c "CREATE TABLE notes (book_id int, note text)" \
    -c "INSERT INTO authors VALUES (1,'ana','pt'),(2,'bo','br'),(3,'cy','pt')" \
    -c "INSERT INTO books VALUES (10,1,'Tides',2019),(11,1,'Reefs',2021),(12,2,'Dunes',2020),(13,NULL,'Anon',2018)" \
    -c "INSERT INTO sales VALUES (10,3,'eu'),(10,2,'us'),(11,5,'eu'),(12,1,'us')" \
    -c "INSERT INTO notes VALUES (10,'kept'),(12,NULL)"
hints:
  - "`(n.book_id is null)` prints t or f, and is the only thing that separates the two kinds of null."
  - "`count(*) filter (where …)` counts a subset without a second query."
  - "`explain (costs off)` piped through `grep -c` counts the matching plan lines."
checks:
  - name: "One book has an empty note, two have none"
    run: cat /home/learner/lab/joins/chainnull/notes.txt
    expect: |
      Anon|-|t
      Dunes|-|f
      Reefs|-|t
      Tides|kept|f
  - name: "Three null notes, two missing rows"
    run: cat /home/learner/lab/joins/chainnull/twonulls.txt
    expect: "3|2"
  - name: "An inner join further down drops the preserved row"
    run: cat /home/learner/lab/joins/chainnull/chain.txt
    expect: "4|5"
  - name: "One join node in each plan"
    run: cat /home/learner/lab/joins/chainnull/plan.txt
    expect: "1|1"
solution: |
  cd /home/learner/lab/joins/chainnull
  psql -tA -F '|' -c "select b.title, coalesce(n.note,'-'), (n.book_id is null) from books b left join notes n on n.book_id = b.id order by b.title" > notes.txt
  psql -tA -F '|' -c "select count(*) filter (where n.note is null), count(*) filter (where n.book_id is null) from books b left join notes n on n.book_id = b.id" > twonulls.txt
  psql -tA -F '|' -c "select (select count(*) from authors a left join books b on b.author_id = a.id join sales s on s.book_id = b.id), (select count(*) from authors a left join books b on b.author_id = a.id left join sales s on s.book_id = b.id)" > chain.txt
  A=$(psql -c "explain (costs off) select a.name, b.title from authors a full join books b on b.author_id = a.id" | grep -c 'Full Join')
  B=$(psql -c "explain (costs off) select a.name, b.title from authors a left join books b on b.author_id = a.id" | grep -c 'Join')
  echo "$A|$B" > plan.txt
```
