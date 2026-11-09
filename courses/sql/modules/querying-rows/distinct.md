---
id: distinct
title: DISTINCT
summary: "DISTINCT removes rows that are duplicates of each other, which is not the same as removing duplicates from one column. What it does with nulls, why it constrains ORDER BY, how DISTINCT ON picks one row per group, and what each of the two costs in the plan."
minutes: 30
objectives:
  - Remove duplicate rows with DISTINCT, and say why two nulls count as one
  - Explain why DISTINCT applies to the whole select list and not to the first column
  - Pick one row per group with DISTINCT ON, and control which row with ORDER BY
  - Say what ORDER BY may refer to under a DISTINCT, and read the error when it refers to anything else
  - Compare the plan DISTINCT produces with the plan GROUP BY produces for the same question
sources:
  - title: "PostgreSQL select lists"
    url: https://www.postgresql.org/docs/18/queries-select-lists.html
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
resources:
  - title: "PostgreSQL table expressions"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html
    kind: reference
    note: "The GROUP BY section, which is the other way to collapse duplicate rows and the one to reach for as soon as you also want a count of what was collapsed."
  - title: "Use the index, Luke: indexing group by"
    url: https://use-the-index-luke.com/sql/sorting-grouping/indexed-group-by
    kind: article
    note: "When an index lets the server deduplicate without a sort or a hash table, which is the difference between the two plans at the end of this lesson."
---

## A table with repeats in it

```console runnable
$ psql -c "CREATE TABLE loans (id int PRIMARY KEY, book_id int NOT NULL, member text, shelf text)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO loans VALUES (1,1,'ana','A'),(2,1,'ben','A'),(3,2,'ana','B'),(4,3,NULL,'B'),(5,2,'ana',NULL),(6,3,NULL,'A'),(7,1,'ben','A')"
INSERT 0 7
```

```console runnable
$ psql -c "SELECT * FROM loans ORDER BY id"
 id | book_id | member | shelf 
----+---------+--------+-------
  1 |       1 | ana    | A
  2 |       1 | ben    | A
  3 |       2 | ana    | B
  4 |       3 |        | B
  5 |       2 | ana    | 
  6 |       3 |        | A
  7 |       1 | ben    | A
(7 rows)
```

Seven loans, two members, three books, and two rows where nobody recorded the member.

## One row per member

A projection keeps one output row per input row, repeats included:

```console runnable
$ psql -c "SELECT member FROM loans ORDER BY member"
 member 
--------
 ana
 ana
 ana
 ben
 ben
 
 
(7 rows)
```

`DISTINCT` throws away every row that is a duplicate of an earlier one:

```console runnable
$ psql -c "SELECT DISTINCT member FROM loans ORDER BY member"
 member 
--------
 ana
 ben
 
(3 rows)
```

Three rows, and the third is the null. Two nulls count as the same value here, which is the opposite of what `=` says about them: the lesson on three-valued logic had `NULL = NULL` coming back unknown. DISTINCT, GROUP BY and UNION all use a different comparison, one where two nulls are not distinct from each other, and that is why they collapse.

`ALL` is the default, and may be written out where it makes a statement's intent clearer:

```console runnable
$ psql -c "SELECT ALL member FROM loans ORDER BY member"
 member 
--------
 ana
 ana
 ana
 ben
 ben
 
 
(7 rows)
```

## DISTINCT is about the row, not the column

This is the misconception worth a section of its own. `DISTINCT` is a property of the whole select list. Add a second column and the duplicates it removes are duplicate pairs, not duplicate names:

```console runnable
$ psql -c "SELECT DISTINCT member, shelf FROM loans ORDER BY member, shelf"
 member | shelf 
--------+-------
 ana    | A
 ana    | B
 ana    | 
 ben    | A
        | A
        | B
(6 rows)
```

Six rows out of seven, and `ana` appears three times. Nothing is wrong with that result; it is the answer to a different question. There is no syntax for "distinct on the first column, every other column along for the ride", because the request is not well defined: which of ana's three shelves should the surviving row carry? The two honest answers are to aggregate the other columns, in [[grouping-and-aggregates]], or to say which row you want, which is what DISTINCT ON does further down.

A count of distinct values is available inside an aggregate, where it applies to that aggregate's own argument. `count(DISTINCT member)` skips nulls, as every aggregate but `count(*)` does:

```console runnable
$ psql -c "SELECT count(*) AS rows_, count(member) AS members, count(DISTINCT member) AS distinct_members, count(DISTINCT shelf) AS distinct_shelves FROM loans"
 rows_ | members | distinct_members | distinct_shelves 
-------+---------+------------------+------------------
     7 |       5 |                2 |                2
(1 row)
```

Seven rows, five of them with a member, two different members. And `count(DISTINCT member)` is 2 while `SELECT DISTINCT member` returned three rows: the null is a row there and not a value here.

`DISTINCT` works inside other aggregates too, with its own ORDER BY:

```console runnable
$ psql -c "SELECT string_agg(DISTINCT member, ',' ORDER BY member) AS members FROM loans"
 members 
---------
 ana,ben
(1 row)
```

## What ORDER BY may say under a DISTINCT

Deduplicating happens before the sort, so the sort can only see what survived it. A key that is not in the select list no longer has one value per row:

```console runnable
$ psql -c "SELECT DISTINCT member FROM loans ORDER BY id"
ERROR:  for SELECT DISTINCT, ORDER BY expressions must appear in select list
LINE 1: SELECT DISTINCT member FROM loans ORDER BY id
                                                   ^
```

Even an expression over a column that is in the list is refused, because the comparison it would sort by is not the one the deduplication did:

```console runnable
$ psql -c "SELECT DISTINCT member FROM loans ORDER BY length(member)"
ERROR:  for SELECT DISTINCT, ORDER BY expressions must appear in select list
LINE 1: SELECT DISTINCT member FROM loans ORDER BY length(member)
                                                   ^
```

Putting the expression in the select list, where it becomes a column you can name, is the fix. Without DISTINCT both of those statements are legal, which is the asymmetry to remember: adding a DISTINCT to a working query can break its ORDER BY.

## DISTINCT ON picks a row per group

`DISTINCT ON (keys)` keeps the first row of each group of rows with equal keys, and the ORDER BY decides which row is first. It is a Postgres extension, and the shortest answer there is to "the latest row per customer". The earliest loan of each book:

```console runnable
$ psql -c "SELECT DISTINCT ON (book_id) book_id, id, member FROM loans ORDER BY book_id, id"
 book_id | id | member 
---------+----+--------
       1 |  1 | ana
       2 |  3 | ana
       3 |  4 | 
(3 rows)
```

The latest loan of each book is the same statement with the second key reversed:

```console runnable
$ psql -c "SELECT DISTINCT ON (book_id) book_id, id, member FROM loans ORDER BY book_id, id DESC"
 book_id | id | member 
---------+----+--------
       1 |  7 | ben
       2 |  5 | ana
       3 |  6 | 
(3 rows)
```

The ORDER BY has to start with the DISTINCT ON keys, because the grouping is done by walking a sorted stream:

```console runnable
$ psql -c "SELECT DISTINCT ON (book_id) book_id, id FROM loans ORDER BY id"
ERROR:  SELECT DISTINCT ON expressions must match initial ORDER BY expressions
LINE 1: SELECT DISTINCT ON (book_id) book_id, id FROM loans ORDER BY...
                            ^
```

With no ORDER BY at all the statement is legal and the row you get from each group is unspecified, exactly like an unordered LIMIT. Here it kept loan 2 for book 1, where the ordered version kept loan 1:

```console runnable
$ psql -c "SELECT DISTINCT ON (book_id) book_id, id FROM loans"
 book_id | id 
---------+----
       1 |  2
       2 |  3
       3 |  4
(3 rows)
```

Never write it that way. The whole point of DISTINCT ON is choosing which row survives, and the clause that chooses is the ORDER BY.

## The same question as a GROUP BY

Collapsing duplicates is what GROUP BY does to its grouping columns, so these two statements ask the same thing:

```console runnable
$ psql -c "SELECT member FROM loans GROUP BY member ORDER BY member"
 member 
--------
 ana
 ben
 
(3 rows)
```

The plans are identical too, down to the node:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT DISTINCT member FROM loans"
       QUERY PLAN        
-------------------------
 HashAggregate
   Group Key: member
   ->  Seq Scan on loans
(3 rows)
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT member FROM loans GROUP BY member"
       QUERY PLAN        
-------------------------
 HashAggregate
   Group Key: member
   ->  Seq Scan on loans
(3 rows)
```

So the choice between them is about reading rather than speed. DISTINCT says "I want unique rows"; GROUP BY says "I am about to aggregate", and a GROUP BY with no aggregate in the select list usually means somebody wanted DISTINCT. The planner is free to pick a sort-based plan for either on a result too large to hash.

`DISTINCT ON` is the one that cannot be hashed, because first-of-a-group only means something in an ordered stream:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT DISTINCT ON (book_id) book_id, id FROM loans ORDER BY book_id, id"
          QUERY PLAN           
-------------------------------
 Unique
   ->  Sort
         Sort Key: book_id, id
         ->  Seq Scan on loans
(4 rows)
```

`Unique` over `Sort`, which is a sort of the whole input before a single row comes out. With an index on the keys that sort can disappear; without one, the cost of DISTINCT ON is the cost of sorting everything. [[window-functions]] has the other way to write first-per-group, with `row_number()`, which is more verbose, standard, and sometimes faster.

A deduplicated result still takes a LIMIT, and the deduplication still happens first:

```console runnable
$ psql -c "SELECT DISTINCT shelf FROM loans ORDER BY shelf NULLS LAST LIMIT 1"
 shelf 
-------
 A
(1 row)
```

## The other two engines

SQLite and MySQL both have `DISTINCT`, and both collapse nulls the same way:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE l (m text); INSERT INTO l VALUES ('ana'),('ben'),(NULL),('ana'),(NULL); SELECT DISTINCT ifnull(m,'-') FROM l ORDER BY 1;"
-
ana
ben
```

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS l; CREATE TABLE l (m varchar(10)); INSERT INTO l VALUES ('ana'),('ben'),(NULL),('ana'),(NULL); SELECT count(DISTINCT m), count(*) FROM l"
2	5
```

Neither has `DISTINCT ON`:

```console runnable
$ mysql learner -N -B -e "SELECT DISTINCT ON (m) m FROM l"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'ON (m) m FROM l' at line 1
```

And SQLite is more permissive than Postgres about the ORDER BY, accepting a key that is not in the select list even under a DISTINCT:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE l (m text, n int); INSERT INTO l VALUES ('ana',1),('ben',2); SELECT DISTINCT m FROM l ORDER BY n;"
ana
ben
```

Which is a query with no defined meaning as soon as two rows deduplicate into one with different values of `n`. Postgres refusing it is the better behaviour, and it is the standard's.

```quiz
id: distinct-whole-row
question: "`SELECT DISTINCT member, shelf FROM loans` over this table returns six rows, with `ana` in three of them. Why?"
options:
  - text: DISTINCT applies to the whole select list, so the duplicates it removes are duplicate pairs
    correct: true
    why: Each row is compared on every output column, and ana appears with three different shelves.
  - text: Because a null in the shelf column cannot be compared
    why: Nulls are treated as equal to each other for deduplication, and ana's null shelf is one of the three rows.
  - text: Because DISTINCT only looks at the first column
    why: Then there would be three rows, one per member.
  - text: Because the rows have different ids
    why: id is not in the select list and plays no part.
explain: There is no "distinct on the first column only" in standard SQL, because the other columns would have no defined value. DISTINCT ON exists precisely to let you say which row you want.
```

```quiz
id: distinct-order-by
question: "`SELECT DISTINCT member FROM loans ORDER BY id` fails. What is the rule?"
options:
  - text: Under a DISTINCT, every ORDER BY expression has to appear in the select list
    correct: true
    why: Deduplication happens first, so a key outside the result no longer has one value per row to sort by.
  - text: ORDER BY may not name a column of the table, only an output name
    why: Without DISTINCT, ORDER BY id is perfectly legal here.
  - text: id has to be in the GROUP BY
    why: There is no GROUP BY in the statement.
  - text: The sort has to come before the DISTINCT, so the clause order is wrong
    why: Clause order in the text is fixed; it is the order of evaluation that causes this.
explain: Adding a DISTINCT to a working query can break its ORDER BY, which is a good reason to add the key to the select list rather than to drop the sort.
```

```quiz
id: distinct-on-order
question: "What decides which row `SELECT DISTINCT ON (book_id) ... ORDER BY book_id, id DESC` keeps for each book?"
options:
  - text: The ORDER BY, which must start with the DISTINCT ON keys and whose remaining keys choose the survivor
    correct: true
    why: The first row of each sorted group is kept, so the keys after the grouping ones pick it.
  - text: The physical order of the rows in the table
    why: That is what happens with no ORDER BY, and it is unspecified.
  - text: The lowest id in the group, always
    why: id DESC makes it the highest. The sort decides.
  - text: The row with no nulls in it, if there is one
    why: Nulls play no special part in the choice.
explain: One row per group, chosen by a sort, is the whole feature. Writing it without an ORDER BY throws away the only thing it does.
```

```mistakes
- **Expecting DISTINCT to deduplicate one column of several.** It compares whole rows. Use DISTINCT ON, or aggregate the other columns.
- **Expecting two nulls to stay apart.** For DISTINCT, GROUP BY and UNION they are the same value, unlike under `=`.
- **Reading `count(DISTINCT col)` and `SELECT DISTINCT col` as the same number.** The aggregate skips nulls; the projection returns a row for them.
- **Adding a DISTINCT to a query that sorts by a column it does not select.** The query stops working, and the message is about the select list rather than about the sort.
- **Writing DISTINCT ON without an ORDER BY.** Legal, and the row you get from each group is whatever the scan reached first.
- **Reaching for DISTINCT to hide a join that multiplies rows.** It removes the symptom at the cost of a sort or a hash over everything. Fix the join.
- **Using GROUP BY with no aggregate.** It works, and it tells the next reader to look for the aggregate that is not there. DISTINCT says what you meant.
```

## Practice

```task
id: distinct-rows-not-columns
title: Three questions that look like one
goal: |
  The button below creates a `loans` table of seven rows in your `learner` database and empties the working folder.

  Write four files:

  - `members.txt`: the distinct members, one per line, sorted, with the missing member written as a single dash.
  - `pairs.txt`: one line, the number of rows `SELECT DISTINCT member, shelf` returns.
  - `counted.txt`: one line, the value of `count(DISTINCT member)`.
  - `why.txt`: one line, the number of lines in the first file minus the number in the third, which is the row the aggregate does not count.
folder: /home/learner/lab/querying-rows/distinct
setup: |
  d=/home/learner/lab/querying-rows/distinct
  @include shared/loans-table.sh
hints:
  - 'coalesce turns the missing member into a dash, and the dash sorts before the letters.'
  - 'A count of the rows a statement returns is a count over it, or a wc -l of the file you just wrote.'
  - 'The aggregate skips the null. The projection returns a row for it.'
checks:
  - name: The distinct members include a row for the missing one
    run: cd /home/learner/lab/querying-rows/distinct && test -s members.txt && test "$(cat members.txt)" = "$(psql -tAc "SELECT DISTINCT coalesce(member, '-') FROM loans ORDER BY 1")" && cat members.txt
    expect: |
      -
      ana
      ben
  - name: The pairs and the counted members are two different numbers
    run: cd /home/learner/lab/querying-rows/distinct && test -s pairs.txt && test -s counted.txt && cat pairs.txt counted.txt
    expect: |
      6
      2
  - name: The difference is the row the aggregate skipped
    run: cd /home/learner/lab/querying-rows/distinct && test -s why.txt && cat why.txt
    expect: "1"
solution: |
  cd ~/lab/querying-rows/distinct
  psql -tAc "SELECT DISTINCT coalesce(member, '-') FROM loans ORDER BY 1" > members.txt
  psql -tAc 'SELECT count(*) FROM (SELECT DISTINCT member, shelf FROM loans) AS s' > pairs.txt
  psql -tAc 'SELECT count(DISTINCT member) FROM loans' > counted.txt
  echo $(( $(wc -l < members.txt) - $(cat counted.txt) )) > why.txt
  cat members.txt pairs.txt counted.txt why.txt
```

```task
id: distinct-on-first-and-last
title: The first loan and the last, per book
goal: |
  The button below creates the same `loans` table and empties a second folder.

  Using `DISTINCT ON`, write two files, each holding one line per book as `book_id|id`, in book order:

  - `first.txt`: the loan with the lowest id for each book.
  - `last.txt`: the loan with the highest id for each book.

  Then write `members.txt`, one line per book as `book_id|member`, holding the member of each book's last loan, with a missing member written as a single dash.
folder: /home/learner/lab/querying-rows/first-last
setup: |
  d=/home/learner/lab/querying-rows/first-last
  @include shared/loans-table.sh
hints:
  - 'The ORDER BY has to begin with the DISTINCT ON key, and what follows it chooses the row.'
  - 'The two statements differ by one word.'
  - 'Book 3 has no member on either of its loans.'
checks:
  - name: The first loan of each book
    run: cd /home/learner/lab/querying-rows/first-last && test -s first.txt && test "$(cat first.txt)" = "$(psql -tAc 'SELECT DISTINCT ON (book_id) book_id, id FROM loans ORDER BY book_id, id')" && cat first.txt
    expect: |
      1|1
      2|3
      3|4
  - name: The last loan of each book
    run: cd /home/learner/lab/querying-rows/first-last && test -s last.txt && test "$(cat last.txt)" = "$(psql -tAc 'SELECT DISTINCT ON (book_id) book_id, id FROM loans ORDER BY book_id, id DESC')" && cat last.txt
    expect: |
      1|7
      2|5
      3|6
  - name: The member on each book's last loan
    run: cd /home/learner/lab/querying-rows/first-last && test -s members.txt && cat members.txt
    expect: |
      1|ben
      2|ana
      3|-
solution: |
  cd ~/lab/querying-rows/first-last
  psql -tAc 'SELECT DISTINCT ON (book_id) book_id, id FROM loans ORDER BY book_id, id' > first.txt
  psql -tAc 'SELECT DISTINCT ON (book_id) book_id, id FROM loans ORDER BY book_id, id DESC' > last.txt
  psql -tAc "SELECT DISTINCT ON (book_id) book_id, coalesce(member, '-') FROM loans ORDER BY book_id, id DESC" > members.txt
  cat first.txt last.txt members.txt
```

```task
id: distinct-two-spellings
title: Both spellings, one answer
goal: |
  The button below creates the same `loans` table and empties a third folder.

  Ask for the distinct shelves twice, once with `DISTINCT` and once with `GROUP BY`, writing a missing shelf as a single dash and sorting both results the same way.

  Write three files:

  - `with_distinct.txt`: the shelves, one per line.
  - `with_group_by.txt`: the same, from the GROUP BY spelling.
  - `removed.txt`: one line, how many of the seven rows the deduplication removed.
hints:
  - 'Group by the same expression you select, or the grouping will be done on a different value.'
  - 'Seven rows in, three rows out.'
  - 'The two files should be identical, which cmp will confirm without printing anything.'
folder: /home/learner/lab/querying-rows/two-spellings
setup: |
  d=/home/learner/lab/querying-rows/two-spellings
  @include shared/loans-table.sh
checks:
  - name: Both spellings return the same three shelves
    run: cd /home/learner/lab/querying-rows/two-spellings && test -s with_distinct.txt && test -s with_group_by.txt && cmp -s with_distinct.txt with_group_by.txt && test "$(cat with_distinct.txt)" = "$(psql -tAc "SELECT DISTINCT coalesce(shelf, '-') FROM loans ORDER BY 1")" && cat with_distinct.txt
    expect: |
      -
      A
      B
  - name: The second file was written by a GROUP BY
    run: cd /home/learner/lab/querying-rows/two-spellings && test -s with_group_by.txt && test "$(cat with_group_by.txt)" = "$(psql -tAc "SELECT coalesce(shelf, '-') FROM loans GROUP BY coalesce(shelf, '-') ORDER BY 1")" && cat with_group_by.txt
    expect: |
      -
      A
      B
  - name: Four rows were duplicates
    run: cd /home/learner/lab/querying-rows/two-spellings && test -s removed.txt && cat removed.txt
    expect: "4"
solution: |
  cd ~/lab/querying-rows/two-spellings
  psql -tAc "SELECT DISTINCT coalesce(shelf, '-') FROM loans ORDER BY 1" > with_distinct.txt
  psql -tAc "SELECT coalesce(shelf, '-') FROM loans GROUP BY coalesce(shelf, '-') ORDER BY 1" > with_group_by.txt
  psql -tAc 'SELECT count(*) - count(DISTINCT coalesce(shelf, $$-$$)) FROM loans' > removed.txt
  cat with_distinct.txt with_group_by.txt removed.txt
```
