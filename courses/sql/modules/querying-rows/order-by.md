---
id: order-by
title: ORDER BY
summary: "A result has no order until you ask for one. How to sort by a column, an expression, an alias or an output position, what happens to rows whose keys are equal, where nulls land and how to move them, and why the sort is a step in the plan with a cost of its own."
minutes: 30
objectives:
  - Sort by one key or several, each with its own direction
  - Sort by an expression, an output name or an output position, and say which of the three the standard allows
  - Predict where nulls land in an ascending and a descending sort, and move them with NULLS FIRST and NULLS LAST
  - Explain why tied rows come back in no particular order, and add a tiebreak that makes the result reproducible
  - Read the Sort node and its sort key out of a plan
sources:
  - title: "PostgreSQL sorting rows"
    url: https://www.postgresql.org/docs/18/queries-order.html
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
  - title: "PostgreSQL collation support"
    url: https://www.postgresql.org/docs/18/collation.html
resources:
  - title: "Use the index, Luke: indexing ORDER BY"
    url: https://use-the-index-luke.com/sql/sorting-grouping
    kind: article
    note: "How an index can supply the order instead of a sort, and what the index has to look like for that to work, down to the direction of each column."
  - title: "PostgreSQL runtime configuration: work_mem"
    url: https://www.postgresql.org/docs/18/runtime-config-resource.html
    kind: reference
    note: "The setting that decides whether a sort stays in memory or spills to disk, which is the difference between a fast query and a slow one on a large result."
---

## No order until you ask

The rows of a table have no order. A result has one only if the statement says so, and `ORDER BY` is where it says it. Ascending is the default, and may be written out as `ASC`:

```console runnable
$ psql -c "CREATE TABLE books (id int PRIMARY KEY, title text NOT NULL, author text, year int, pages int, price numeric(6,2))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO books VALUES (1,'Dune','Herbert',1965,412,14.99),(2,'Solaris','Lem',1961,204,9.50),(3,'The Left Hand of Darkness','Le Guin',1969,304,12.00),(4,'Anthology',NULL,1970,NULL,7.25),(5,'Roadside Picnic','Strugatsky',1972,224,11.75)"
INSERT 0 5
```

```console runnable
$ psql -c "SELECT id, year FROM books ORDER BY year"
 id | year 
----+------
  2 | 1961
  1 | 1965
  3 | 1969
  4 | 1970
  5 | 1972
(5 rows)
```

```console runnable
$ psql -c "SELECT id, year FROM books ORDER BY year DESC"
 id | year 
----+------
  5 | 1972
  4 | 1970
  3 | 1969
  1 | 1965
  2 | 1961
(5 rows)
```

## Several keys, each with its own direction

The keys are tried in order: the second only decides between rows the first called equal. `ASC` and `DESC` attach to one key, not to the whole clause:

```console runnable
$ psql -c "SELECT id, author, length(author) AS len FROM books WHERE author IS NOT NULL ORDER BY length(author), author DESC"
 id |   author   | len 
----+------------+-----
  2 | Lem        |   3
  3 | Le Guin    |   7
  1 | Herbert    |   7
  5 | Strugatsky |  10
(4 rows)
```

Two authors have names of seven letters, and the second key put them in descending order by name.

## Tied rows are in no order at all

Drop the second key and the tie has nothing to break it. The two seven-letter authors come back in whatever order the sort produced, which here is the other way round:

```console runnable
$ psql -c "SELECT id, author FROM books WHERE author IS NOT NULL ORDER BY length(author)"
 id |   author   
----+------------
  2 | Lem
  1 | Herbert
  3 | Le Guin
  5 | Strugatsky
(4 rows)
```

Nothing is wrong with that result, and nothing promises it either. Two runs of the same statement may differ, and a version upgrade, a new index or more rows in the table can all change which of two tied rows comes first. A result that has to be reproducible, and any result that is going to be paged, needs enough keys to make the order total: in practice, a last key on a unique column.

## An expression, an output name, a position

The sort key does not have to be a column. An expression works:

```console runnable
$ psql -c "SELECT id, round(price / pages * 1000, 2) AS per_1000 FROM books WHERE pages IS NOT NULL ORDER BY per_1000"
 id | per_1000 
----+----------
  1 |    36.38
  3 |    39.47
  2 |    46.57
  5 |    52.46
(4 rows)
```

That one sorted by the output name, which ORDER BY is allowed to see because it runs after the select list. [[sql-syntax]] has the full order of evaluation; the short version is that ORDER BY and GROUP BY are the only clauses that can use an alias from the select list.

An output column number also works, counting from one:

```console runnable
$ psql -c "SELECT id, title FROM books ORDER BY 2"
 id |           title           
----+---------------------------
  4 | Anthology
  1 | Dune
  5 | Roadside Picnic
  2 | Solaris
  3 | The Left Hand of Darkness
(5 rows)
```

And a number with no column under it is an error, caught before the statement runs:

```console runnable
$ psql -c "SELECT id, title FROM books ORDER BY 7"
ERROR:  ORDER BY position 7 is not in select list
LINE 1: SELECT id, title FROM books ORDER BY 7
                                             ^
```

Positions are compact and they are a liability: inserting a column into the select list silently changes what the query sorts by. Name the key unless the statement is a throwaway.

A key that is not in the select list at all is fine too, since the sort happens before the result is handed back:

```console runnable
$ psql -c "SELECT title FROM books ORDER BY year DESC"
           title           
---------------------------
 Roadside Picnic
 Anthology
 The Left Hand of Darkness
 Dune
 Solaris
(5 rows)
```

The reader cannot check that order from the output, which is an argument for selecting what you sort by.

## The type decides the order

Sorting is the type's business, not the clause's. Integers sort as numbers:

```console runnable
$ psql -c "SELECT n FROM (VALUES (2), (10), (1)) AS t(n) ORDER BY n"
 n  
----
  1
  2
 10
(3 rows)
```

The same values as text sort as text, left to right, one character at a time:

```console runnable
$ psql -c "SELECT n FROM (VALUES (2), (10), (1)) AS t(n) ORDER BY n::text"
 n  
----
  1
 10
  2
(3 rows)
```

Which is the bug behind every list where item 10 sits between 1 and 2. For text, the order comes from the collation, and this database was created with `C.UTF-8`:

```console runnable
$ psql -c "SELECT datcollate, datctype FROM pg_database WHERE datname = current_database()"
 datcollate | datctype 
------------+----------
 C.UTF-8    | C.UTF-8
(1 row)
```

`C` means byte order, so every capital letter sorts before every lower-case one:

```console runnable
$ psql -c "SELECT w FROM (VALUES ('apple'), ('Banana'), ('cherry')) AS t(w) ORDER BY w"
   w    
--------
 Banana
 apple
 cherry
(3 rows)
```

Sorting by a folded copy of the value is the portable fix, and costs the sort the chance of using an index on the column itself:

```console runnable
$ psql -c "SELECT w FROM (VALUES ('apple'), ('Banana'), ('cherry')) AS t(w) ORDER BY lower(w)"
   w    
--------
 apple
 Banana
 cherry
(3 rows)
```

A linguistic collation does the same job inside the comparison rather than outside it, and that is [[localization]].

## Where the nulls go

A null is neither greater nor less than anything, so its place in a sort is a decision rather than a consequence. Postgres treats nulls as larger than every value, which puts them last going up and first coming down:

```console runnable
$ psql -c "SELECT id, pages FROM books ORDER BY pages"
 id | pages 
----+-------
  2 |   204
  5 |   224
  3 |   304
  1 |   412
  4 |      
(5 rows)
```

```console runnable
$ psql -c "SELECT id, pages FROM books ORDER BY pages DESC"
 id | pages 
----+-------
  4 |      
  1 |   412
  3 |   304
  5 |   224
  2 |   204
(5 rows)
```

`NULLS FIRST` and `NULLS LAST` override that, per key:

```console runnable
$ psql -c "SELECT id, pages FROM books ORDER BY pages NULLS FIRST"
 id | pages 
----+-------
  4 |      
  2 |   204
  5 |   224
  3 |   304
  1 |   412
(5 rows)
```

```console runnable
$ psql -c "SELECT id, pages FROM books ORDER BY pages DESC NULLS LAST"
 id | pages 
----+-------
  1 |   412
  3 |   304
  5 |   224
  2 |   204
  4 |      
(5 rows)
```

A report that puts the rows with nothing in them at the top of the first page is this default, met for the first time on a descending sort. Writing the clause out is cheaper than explaining it later.

## USING, for a type with an unusual order

`DESC` is shorthand for `USING >`, and `ASC` for `USING <`. The long form takes any ordering operator a type's operator family offers, which matters for types where "greater" is not obvious:

```console runnable
$ psql -c "SELECT id, year FROM books ORDER BY year USING >"
 id | year 
----+------
  5 | 1972
  4 | 1970
  3 | 1969
  1 | 1965
  2 | 1961
(5 rows)
```

## The sort is a step in the plan

`ORDER BY` becomes a node, with the key printed under it, exactly as written:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books ORDER BY year DESC NULLS LAST"
            QUERY PLAN            
----------------------------------
 Sort
   Sort Key: year DESC NULLS LAST
   ->  Seq Scan on books
(3 rows)
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books ORDER BY length(author)"
          QUERY PLAN          
------------------------------
 Sort
   Sort Key: (length(author))
   ->  Seq Scan on books
(3 rows)
```

A sort has to see every row before it can emit the first one, and on a result bigger than `work_mem` it writes to disk to do it. That is why the interesting question about an ORDER BY is usually whether an index can supply the order instead, so the node disappears from the plan altogether; [[indexes]] and [[explain-and-the-planner]] take that up.

## The order of a subquery is not a promise

A sort inside a subquery or a view is not an output order for the statement around it. Here the sort still happens, and the rows do come back in that order:

```console runnable
$ psql -c "SELECT id FROM (SELECT id FROM books ORDER BY year) AS s"
 id 
----
  2
  1
  3
  4
  5
(5 rows)
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM (SELECT id FROM books ORDER BY year) AS s"
          QUERY PLAN           
-------------------------------
 Subquery Scan on s
   ->  Sort
         Sort Key: books.year
         ->  Seq Scan on books
(4 rows)
```

Nothing guarantees it. Add a join, a grouping or a different plan above that subquery and the order can be lost on the way out. An inner sort is worth writing only where it is part of the meaning, as under a LIMIT; the order you want in the answer belongs in the outermost query.

## The other two engines

Both of the others put nulls first in an ascending sort, which is the opposite of Postgres:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a int); INSERT INTO t VALUES (3),(NULL),(1); SELECT coalesce(a, -1) FROM t ORDER BY a;"
-1
1
3
```

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS n; CREATE TABLE n (a int); INSERT INTO n VALUES (3),(NULL),(1); SELECT ifnull(a, -1) FROM n ORDER BY a"
-1
1
3
```

SQLite accepts `NULLS LAST`, so a statement that cares can say so:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a int); INSERT INTO t VALUES (3),(NULL),(1); SELECT coalesce(a, -1) FROM t ORDER BY a NULLS LAST;"
1
3
-1
```

MySQL has no such clause, and the idiom there is a leading boolean key, since false sorts before true:

```console runnable
$ mysql learner -N -B -e "SELECT ifnull(a, -1) FROM n ORDER BY a NULLS LAST"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'NULLS LAST' at line 1
```

```console runnable
$ mysql learner -N -B -e "SELECT ifnull(a, -1) FROM n ORDER BY a IS NULL, a"
1
3
-1
```

Anything that sorts a nullable column and runs on more than one engine has to be explicit, because no two of the three agree by default.

```quiz
id: order-by-nulls-default
question: "In Postgres, `ORDER BY pages DESC` over a column with one null puts that row where?"
options:
  - text: First, because nulls sort as larger than every value and the sort is descending
    correct: true
    why: The default is NULLS LAST for ascending and NULLS FIRST for descending, from the same rule.
  - text: Last, because a null is not a value
    why: That is the ascending default, and the descending sort reverses it.
  - text: Wherever the scan found it, since a null has no place in an order
    why: The placement is defined, not arbitrary.
  - text: It is excluded, like a filter would exclude it
    why: ORDER BY never drops rows.
explain: SQLite and MySQL both do the opposite by default, which is why a portable statement writes NULLS LAST or sorts on a boolean first.
```

```quiz
id: order-by-tie
question: Two rows have equal values in the only sort key. What does the standard promise about their relative order?
options:
  - text: Nothing at all, so a result that must be reproducible needs another key
    correct: true
    why: Tied rows may come back in any order, and the order may change between runs or plans.
  - text: They keep the order they were inserted in
    why: Nothing records insertion order, and an update can move a row in the heap.
  - text: They are ordered by the primary key as a fallback
    why: No implicit tiebreak exists.
  - text: They are ordered by their physical position, which is stable
    why: Physical position changes with updates and vacuums, and the plan may not read rows in that order anyway.
explain: This is the bug that paging exposes, since a row can appear on two pages or on none when the order is not total.
```

```quiz
id: order-by-position
question: "What is the risk in `SELECT id, title FROM books ORDER BY 2`?"
options:
  - text: Inserting a column into the select list changes what the query sorts by, with no error
    correct: true
    why: The number refers to a position in the output, so the meaning moves when the list does.
  - text: Nothing; positions are the standard way to write a sort key
    why: They are allowed, but they bind to a position rather than to a name.
  - text: It only works when the column is in the select list, unlike a named key
    why: It is the other way round. A named key may be any expression, including one not selected.
  - text: Postgres rejects it unless the number is 1
    why: Any position in range is accepted; out of range is the error.
explain: A position out of range is caught at parse time. A position that moved to another column is not caught at all.
```

```mistakes
- **Expecting an order nobody asked for.** Without ORDER BY the rows come back in whatever order the plan produced. A result that looked sorted yesterday is not a promise.
- **Sorting by a key that leaves ties.** Add a unique last key. Paging over a non-total order loses and repeats rows.
- **Sorting a number stored as text.** 10 lands between 1 and 2. Cast, or store it as a number.
- **Forgetting that DESC puts nulls first.** The surprise always arrives on the descending sort, in production. Write NULLS LAST.
- **Attaching DESC to the clause instead of the key.** `ORDER BY a, b DESC` sorts a ascending. Every key needs its own direction.
- **Sorting by a position.** It survives until somebody edits the select list.
- **Relying on an ORDER BY inside a subquery or a view.** It is not an output order. Put the sort in the outermost query.
```

## Practice

```task
id: order-by-two-keys
title: A total order, and the tie it breaks
goal: |
  The button below creates the `books` table in your `learner` database and empties the working folder.

  Two authors in this table have names of the same length, so sorting by name length alone leaves a tie.

  Write two files:

  - `tied.txt`: the ids of the four books that have an author, sorted by the length of the author's name only, one id per line.
  - `total.txt`: the same four ids, sorted by the length of the author's name and then by the author's name itself, both ascending, one id per line.

  Then write `pair.txt`, one line, holding the two ids that are tied, in ascending id order, separated by a pipe.
folder: /home/learner/lab/querying-rows/sorting
setup: |
  d=/home/learner/lab/querying-rows/sorting
  @include shared/books-table.sh
hints:
  - 'length(author) is the key. One book has no author at all and is not part of this task.'
  - 'Run the first sort twice. Whether or not the two tied rows swap, nothing promised they would not.'
  - 'The tie is between the two names of seven letters.'
checks:
  - name: The second key settles the tie the first one leaves
    run: cd /home/learner/lab/querying-rows/sorting && test -s total.txt && test "$(cat total.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE author IS NOT NULL ORDER BY length(author), author')" && cat total.txt
    expect: |
      2
      1
      3
      5
  - name: The sort with one key returns the same four books
    run: cd /home/learner/lab/querying-rows/sorting && test -s tied.txt && test "$(sort tied.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE author IS NOT NULL ORDER BY id')" && sort tied.txt
    expect: |
      1
      2
      3
      5
  - name: The tied pair is named
    run: cd /home/learner/lab/querying-rows/sorting && test -s pair.txt && cat pair.txt
    expect: "1|3"
solution: |
  cd ~/lab/querying-rows/sorting
  psql -tAc 'SELECT id FROM books WHERE author IS NOT NULL ORDER BY length(author)' > tied.txt
  psql -tAc 'SELECT id FROM books WHERE author IS NOT NULL ORDER BY length(author), author' > total.txt
  psql -tAc "SELECT string_agg(id::text, '|' ORDER BY id) FROM books WHERE length(author) = 7" > pair.txt
  cat tied.txt total.txt pair.txt
```

```task
id: order-by-move-the-nulls
title: The missing page count, at both ends
goal: |
  The button below creates the same `books` table and empties a second folder.

  One book has no page count. Write four files, each holding the five ids one per line, in the order the sort produces:

  - `asc.txt`: sorted by pages ascending, with the default null placement.
  - `desc.txt`: sorted by pages descending, with the default null placement.
  - `asc_first.txt`: sorted by pages ascending, with the null at the top.
  - `desc_last.txt`: sorted by pages descending, with the null at the bottom.
folder: /home/learner/lab/querying-rows/nulls-order
setup: |
  d=/home/learner/lab/querying-rows/nulls-order
  @include shared/books-table.sh
hints:
  - 'The defaults are not the same at both ends. Run the first two before writing anything.'
  - 'NULLS FIRST and NULLS LAST attach to one key, after its direction.'
  - 'The book with no page count is id 4.'
checks:
  - name: The two default sorts put the null at opposite ends
    run: cd /home/learner/lab/querying-rows/nulls-order && test -s asc.txt && test -s desc.txt && test "$(cat asc.txt; echo --; cat desc.txt)" = "$(psql -tAc 'SELECT id FROM books ORDER BY pages'; echo --; psql -tAc 'SELECT id FROM books ORDER BY pages DESC')" && head -1 asc.txt && head -1 desc.txt
    expect: |
      2
      4
  - name: Both overrides move the null to the other end
    run: cd /home/learner/lab/querying-rows/nulls-order && test -s asc_first.txt && test -s desc_last.txt && test "$(cat asc_first.txt; echo --; cat desc_last.txt)" = "$(psql -tAc 'SELECT id FROM books ORDER BY pages NULLS FIRST'; echo --; psql -tAc 'SELECT id FROM books ORDER BY pages DESC NULLS LAST')" && head -1 asc_first.txt && tail -1 desc_last.txt
    expect: |
      4
      4
solution: |
  cd ~/lab/querying-rows/nulls-order
  psql -tAc 'SELECT id FROM books ORDER BY pages' > asc.txt
  psql -tAc 'SELECT id FROM books ORDER BY pages DESC' > desc.txt
  psql -tAc 'SELECT id FROM books ORDER BY pages NULLS FIRST' > asc_first.txt
  psql -tAc 'SELECT id FROM books ORDER BY pages DESC NULLS LAST' > desc_last.txt
  head -1 asc.txt desc.txt asc_first.txt
  tail -1 desc_last.txt
```

```task
id: order-by-sort-a-number-as-text
title: The list where ten comes before two
goal: |
  The button below empties a third folder. This task needs no table.

  Write one statement that returns the numbers 2, 10 and 1 sorted as text, and another that returns them sorted as numbers. A `VALUES` list is the shortest way to produce three rows without a table.

  Write two files, each holding three lines:

  - `as_text.txt`: the three values in text order.
  - `as_number.txt`: the three values in numeric order.

  Then write `first.txt`, one line, holding the value that comes first in text order.
folder: /home/learner/lab/querying-rows/text-order
setup: |
  d=/home/learner/lab/querying-rows/text-order
  mkdir -p "$d"
  rm -f "$d"/*.txt
hints:
  - 'SELECT n FROM (VALUES (2), (10), (1)) AS t(n) is the three rows.'
  - 'Casting the key and casting the output are different things. Only the key needs to change.'
  - 'Text comparison goes one character at a time, so the first character decides.'
checks:
  - name: Text order puts ten in the middle
    run: cd /home/learner/lab/querying-rows/text-order && test -s as_text.txt && test "$(cat as_text.txt)" = "$(psql -tAc 'SELECT n FROM (VALUES (2), (10), (1)) AS t(n) ORDER BY n::text')" && cat as_text.txt
    expect: |
      1
      10
      2
  - name: Numeric order does not
    run: cd /home/learner/lab/querying-rows/text-order && test -s as_number.txt && test "$(cat as_number.txt)" = "$(psql -tAc 'SELECT n FROM (VALUES (2), (10), (1)) AS t(n) ORDER BY n')" && cat as_number.txt
    expect: |
      1
      2
      10
  - name: The first value in text order is named
    run: cd /home/learner/lab/querying-rows/text-order && test -s first.txt && cat first.txt
    expect: "1"
solution: |
  cd ~/lab/querying-rows/text-order
  psql -tAc 'SELECT n FROM (VALUES (2), (10), (1)) AS t(n) ORDER BY n::text' > as_text.txt
  psql -tAc 'SELECT n FROM (VALUES (2), (10), (1)) AS t(n) ORDER BY n' > as_number.txt
  head -1 as_text.txt > first.txt
  cat as_text.txt as_number.txt first.txt
```
