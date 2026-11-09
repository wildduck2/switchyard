---
id: limit-and-offset
title: LIMIT and OFFSET
summary: "LIMIT takes the first few rows of a result, OFFSET throws some away first, and neither means anything without an ORDER BY that settles every tie. The standard spelling, the plan that shows the sort happening before the limit, and why paging with OFFSET loses rows the moment the table changes."
minutes: 30
objectives:
  - Take a page of rows with LIMIT and OFFSET, and with the standard FETCH FIRST spelling
  - Show that an unordered LIMIT returns whatever the scan reached first, and that an UPDATE changes it
  - Read a plan where the limit sits above the sort, and say what that costs for a large OFFSET
  - Page through a result with OFFSET and demonstrate the row it skips when a row is deleted
  - Replace OFFSET paging with a key comparison that does not lose rows
sources:
  - title: "PostgreSQL LIMIT and OFFSET"
    url: https://www.postgresql.org/docs/18/queries-limit.html
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
resources:
  - title: "Use the index, Luke: fetching the next page"
    url: https://use-the-index-luke.com/sql/partial-results/fetch-next-page
    kind: article
    note: "The case against OFFSET for paging, with the key-comparison alternative and the index each one needs. Read it before building a paged API."
  - title: "PostgreSQL window functions"
    url: https://www.postgresql.org/docs/18/tutorial-window.html
    kind: reference
    note: "How to get a total count alongside a page without a second query, which is the one thing LIMIT cannot do for you."
---

## The first few rows

`LIMIT` stops the result after a number of rows. With an `ORDER BY` above it, that means the first few in that order:

```console runnable
$ psql -c "CREATE TABLE books (id int PRIMARY KEY, title text NOT NULL, author text, year int, pages int, price numeric(6,2))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO books VALUES (1,'Dune','Herbert',1965,412,14.99),(2,'Solaris','Lem',1961,204,9.50),(3,'The Left Hand of Darkness','Le Guin',1969,304,12.00),(4,'Anthology',NULL,1970,NULL,7.25),(5,'Roadside Picnic','Strugatsky',1972,224,11.75)"
INSERT 0 5
```

```console runnable
$ psql -c "SELECT id, year FROM books ORDER BY year LIMIT 2"
 id | year 
----+------
  2 | 1961
  1 | 1965
(2 rows)
```

`OFFSET` discards rows from the front before the limit counts:

```console runnable
$ psql -c "SELECT id, year FROM books ORDER BY year LIMIT 2 OFFSET 2"
 id | year 
----+------
  3 | 1969
  4 | 1970
(2 rows)
```

An OFFSET with no LIMIT runs to the end of the result:

```console runnable
$ psql -c "SELECT id, year FROM books ORDER BY year OFFSET 4"
 id | year 
----+------
  5 | 1972
(1 row)
```

And an OFFSET past the end is not an error. It is an empty result, which is how a pager finds out it has run off the end:

```console runnable
$ psql -c "SELECT id FROM books ORDER BY year OFFSET 9"
 id 
----
(0 rows)
```

`LIMIT ALL` and `LIMIT NULL` both mean no limit, which is useful when the number is coming from a parameter that may be absent:

```console runnable
$ psql -c "SELECT id FROM books ORDER BY year LIMIT ALL"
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
$ psql -c "SELECT id FROM books ORDER BY id LIMIT NULL"
 id 
----
  1
  2
  3
  4
  5
(5 rows)
```

A negative limit is refused outright:

```console runnable
$ psql -c "SELECT id FROM books LIMIT -1"
ERROR:  LIMIT must not be negative
```

## The standard spelling

`LIMIT` and `OFFSET` are Postgres and MySQL syntax. The standard writes the same thing as `FETCH FIRST`, which Postgres accepts in full, down to the singular and plural of `ROW`:

```console runnable
$ psql -c "SELECT id, year FROM books ORDER BY year FETCH FIRST 2 ROWS ONLY"
 id | year 
----+------
  2 | 1961
  1 | 1965
(2 rows)
```

```console runnable
$ psql -c "SELECT id, year FROM books ORDER BY year OFFSET 1 ROW FETCH NEXT 2 ROWS ONLY"
 id | year 
----+------
  1 | 1965
  3 | 1969
(2 rows)
```

The long form has one thing the short one does not: `WITH TIES`, which keeps every row whose sort key equals the last row's. Two authors here have names of seven letters, so a limit of two rows comes back as three:

```console runnable
$ psql -c "SELECT id, length(author) AS len FROM books WHERE author IS NOT NULL ORDER BY length(author) FETCH FIRST 2 ROWS WITH TIES"
 id | len 
----+-----
  2 |   3
  1 |   7
  3 |   7
(3 rows)
```

```console runnable
$ psql -c "SELECT id, length(author) AS len FROM books WHERE author IS NOT NULL ORDER BY length(author) FETCH FIRST 2 ROWS ONLY"
 id | len 
----+-----
  2 |   3
  1 |   7
(2 rows)
```

`WITH TIES` requires an ORDER BY, for the obvious reason that without one there is no tie to detect.

## The limit sits above the sort

A plan reads from the bottom up, and the `Limit` node is the top one. Everything under it has already happened:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books ORDER BY year LIMIT 2 OFFSET 2"
          QUERY PLAN           
-------------------------------
 Limit
   ->  Sort
         Sort Key: year
         ->  Seq Scan on books
(4 rows)
```

So `LIMIT 2 OFFSET 2` did not read two rows. It read all five, sorted them, threw two away and returned two. On a million-row table, `OFFSET 100000` is a hundred thousand rows sorted and discarded before the first one you wanted, every time the page is requested. The limit does help the sort, which can stop once it knows the top rows, but it cannot help the scan under it.

When an index already supplies the order, there is no sort to do and the limit stops the scan early. That is the paging query you want:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books ORDER BY id LIMIT 2"
                   QUERY PLAN                    
-------------------------------------------------
 Limit
   ->  Index Only Scan using books_pkey on books
(2 rows)
```

## A limit with no order is a lottery

Without `ORDER BY` there is no first row, only whichever row the plan reached first. The plan has no Sort node in it at all:

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT id FROM books LIMIT 2"
       QUERY PLAN        
-------------------------
 Limit
   ->  Seq Scan on books
(2 rows)
```

```console runnable
$ psql -c "SELECT id FROM books LIMIT 2"
 id 
----
  1
  2
(2 rows)
```

Ids 1 and 2, which looks like the answer anybody would want, and is a coincidence: the rows are in the table in the order they were inserted. Update one of them and that stops being true. An update writes a new version of the row, and the new version goes wherever there is room, which here is the end:

```console runnable
$ psql -c "UPDATE books SET price = price WHERE id = 1"
UPDATE 1
```

```console runnable
$ psql -c "SELECT id FROM books LIMIT 2"
 id 
----
  2
  3
(2 rows)
```

```console runnable
$ psql -c "SELECT id FROM books"
 id 
----
  2
  3
  4
  5
  1
(5 rows)
```

The same statement, the same five rows, a different answer, and the statement that caused it did not change any value. This is why `LIMIT` without `ORDER BY` is a bug and not a shortcut, and why the order has to be total: a key with ties leaves the tied rows to the same lottery, one page at a time.

## Paging with OFFSET, and the row it loses

Page one, two rows at a time, in id order:

```console runnable
$ psql -c "SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 0"
 id 
----
  1
  2
(2 rows)
```

Between the two requests, somebody deletes a book. It is not even one of the books on the page:

```console runnable
$ psql -c "DELETE FROM books WHERE id = 1"
DELETE 1
```

Page two asks for rows three and four of the result:

```console runnable
$ psql -c "SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 2"
 id 
----
  4
  5
(2 rows)
```

Book 3 was never shown. It was row three of the old result and row two of the new one, and the reader skipped straight over it. An insert does the mirror image, showing one row on two consecutive pages. OFFSET counts positions in a result that is recomputed for every request, so any change underneath it shifts the window.

```console runnable
$ psql -c "INSERT INTO books VALUES (1,'Dune','Herbert',1965,412,14.99)"
INSERT 0 1
```

The fix is to page by the key instead of by the position. Remember the last key you showed, and ask for what comes after it:

```console runnable
$ psql -c "SELECT id FROM books WHERE id > 2 ORDER BY id LIMIT 2"
 id 
----
  3
  4
(2 rows)
```

That query cannot skip or repeat a row, because it does not count anything: it asks a question about values. It also uses the index, so page one thousand costs the same as page one. The cost is that the key has to be unique and has to be the sort key, which for a report sorted by something else means a compound key and a compound comparison, and that is the subject of the paging section in [[query-tuning]].

## The total that LIMIT cannot give you

A page usually wants to say which page it is, and a result limited to two rows knows nothing about the other three. The plain answer is a second statement:

```console runnable
$ psql -c "SELECT count(*) AS total FROM books"
 total 
-------
     5
(1 row)
```

Running both inside one transaction is what makes the page and the count agree; [[transactions]] has that. Getting both from one statement is a window function, `count(*) OVER ()` alongside the rows, in [[window-functions]].

## An inner LIMIT is a legitimate sort

The lesson on ORDER BY said that a sort inside a subquery is not an output order. The exception is a subquery whose sort is there to decide what the LIMIT keeps: then the inner sort has a meaning of its own, and the outer query orders the result it wants:

```console runnable
$ psql -c "WITH oldest AS (SELECT id, year FROM books ORDER BY year LIMIT 3) SELECT id, year FROM oldest ORDER BY year DESC"
 id | year 
----+------
  3 | 1969
  1 | 1965
  2 | 1961
(3 rows)
```

Three oldest books, newest of the three first. Two sorts, both necessary, neither redundant.

## The other two engines

Both accept `LIMIT` and `OFFSET` as Postgres spells them, and both also accept a two-argument form where the offset comes first and the count second, which is the opposite of the order the words appear in:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a int); INSERT INTO t VALUES (1),(2),(3),(4); SELECT a FROM t ORDER BY a LIMIT 2, 2;"
3
4
```

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS t; CREATE TABLE t (a int); INSERT INTO t VALUES (1),(2),(3),(4); SELECT a FROM t ORDER BY a LIMIT 2, 2"
3
4
```

`LIMIT 2, 2` means skip two and take two. Read as English it says the opposite, and a statement copied between the two forms by hand is how a report ends up one page out. Postgres does not accept that form at all, which is one fewer thing to get wrong.

```quiz
id: limit-no-order
question: "`SELECT id FROM books LIMIT 2` with no ORDER BY returns which two rows?"
options:
  - text: Whichever two the plan reaches first, which can change after an update with no value changed
    correct: true
    why: An update writes a new row version elsewhere in the table, so the scan meets the rows in a different order.
  - text: The two with the lowest ids, since that is the primary key order
    why: Nothing asked for that order. It happens to hold on a freshly loaded table and stops holding later.
  - text: The two most recently inserted
    why: Also an accident of physical layout rather than a rule.
  - text: Two rows chosen at random each time
    why: It is not random, which is worse. It is stable until the day it is not.
explain: The lottery pays out the same number for a while, which is exactly what makes it dangerous in a test suite.
```

```quiz
id: limit-offset-cost
question: "What does `ORDER BY year LIMIT 10 OFFSET 100000` have to do before it returns a row?"
options:
  - text: Produce and order the first 100010 rows of the result, then discard 100000 of them
    correct: true
    why: OFFSET counts rows of a result that has to exist first, and the sort is below the limit in the plan.
  - text: Skip 100000 rows in the table without reading them
    why: There is no way to skip rows of a sorted result without producing them.
  - text: Use an index to jump to row 100001
    why: An index can supply the order, but it cannot count positions in a result.
  - text: Nothing special; OFFSET is free when an index exists
    why: The index removes the sort, not the rows that have to be walked past.
explain: This is why deep paging gets slower page by page, and why key-based paging is flat.
```

```quiz
id: limit-offset-paging
question: A reader is on page one of a two-rows-per-page list in id order. A row before page two is deleted, then they ask for page two with OFFSET 2. What do they see?
options:
  - text: A page that skips one row, because every row after the deleted one moved up a position
    correct: true
    why: OFFSET counts positions in a freshly computed result, and the positions shifted.
  - text: The same rows they would have seen, since the deleted row was not on either page
    why: Its absence changes the position of every row after it.
  - text: An error, because the result changed between requests
    why: Each statement is independent and knows nothing about the previous one.
  - text: A duplicated row from page one
    why: That is what an insert does. A delete skips instead.
explain: Paging by a key comparison asks about values rather than positions, so neither an insert nor a delete can shift the window.
```

```mistakes
- **LIMIT without ORDER BY.** The answer is whatever the scan reached first, and it is stable just long enough to get into a test.
- **ORDER BY with ties under a LIMIT.** The tied rows are still a lottery, so a row can appear on two pages or on none.
- **Expecting OFFSET to be cheap.** The rows it skips are produced and thrown away. Deep pages get slower in proportion to their depth.
- **Paging a changing table with OFFSET.** An insert or a delete shifts every position after it. Page by the last key you showed.
- **Reading `LIMIT 2, 2` as limit two from two.** In MySQL and SQLite the first number is the offset. Postgres refuses the form, which is a mercy.
- **Assuming FETCH FIRST and LIMIT are identical.** Only the standard spelling has WITH TIES.
- **Taking a count from the same request as a page without a transaction.** The two statements can see different data, and the footer disagrees with the list.
```

## Practice

```task
id: limit-page-through
title: Three pages, in a total order
goal: |
  The button below creates the `books` table in your `learner` database and empties the working folder.

  Page through all five books in id order, two rows to a page, and write each page to its own file as ids one per line: `page1.txt`, `page2.txt`, `page3.txt`. The third page has one row on it.

  Then write `page4.txt`, which is what the fourth page returns. The file has to exist and be empty.
folder: /home/learner/lab/querying-rows/paging
setup: |
  d=/home/learner/lab/querying-rows/paging
  @include shared/books-table.sh
hints:
  - 'The offsets are 0, 2, 4 and 6, and the limit is 2 every time.'
  - 'A redirection creates an empty file even when the statement returns nothing.'
  - 'psql -tAc keeps the heading and the row count out of the files.'
checks:
  - name: The three pages hold the five books in order
    run: cd /home/learner/lab/querying-rows/paging && test -s page1.txt && test -s page2.txt && test -s page3.txt && test "$(cat page1.txt page2.txt page3.txt)" = "$(psql -tAc 'SELECT id FROM books ORDER BY id')" && cat page1.txt page2.txt page3.txt
    expect: |
      1
      2
      3
      4
      5
  - name: The second page is the middle two
    run: cd /home/learner/lab/querying-rows/paging && test "$(cat page2.txt)" = "$(psql -tAc 'SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 2')" && cat page2.txt
    expect: |
      3
      4
  - name: The fourth page exists and is empty
    run: cd /home/learner/lab/querying-rows/paging && test -f page4.txt && test ! -s page4.txt && wc -c < page4.txt
    expect: "0"
solution: |
  cd ~/lab/querying-rows/paging
  psql -tAc 'SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 0' > page1.txt
  psql -tAc 'SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 2' > page2.txt
  psql -tAc 'SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 4' > page3.txt
  psql -tAc 'SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 6' > page4.txt
  wc -l page1.txt page2.txt page3.txt page4.txt
```

```task
id: limit-the-row-that-vanishes
title: The row nobody sees
goal: |
  The button below creates the same `books` table and empties a second folder.

  Reproduce the paging bug, then fix it. In order:

  1. Ask for page one in id order, two rows, and write the ids to `before.txt`.
  2. Delete the book with id 1.
  3. Ask for page two the way an OFFSET pager would, `LIMIT 2 OFFSET 2`, and write the ids to `offset_page.txt`.
  4. Ask for the same page by key instead, the first two books whose id is greater than the last id on page one, and write the ids to `keyset_page.txt`.
  5. Write to `lost.txt` the id of the book that the OFFSET pager never showed.
folder: /home/learner/lab/querying-rows/lost-row
setup: |
  d=/home/learner/lab/querying-rows/lost-row
  @include shared/books-table.sh
hints:
  - 'The last id on page one is 2, so the keyset query asks for ids greater than 2.'
  - 'Compare the two page-two files before deciding which id went missing.'
  - 'The deleted book is not the one that gets lost.'
checks:
  - name: Page one was taken before the delete
    run: cd /home/learner/lab/querying-rows/lost-row && test -s before.txt && cat before.txt
    expect: |
      1
      2
  - name: The OFFSET page skipped a row, the keyset page did not
    run: cd /home/learner/lab/querying-rows/lost-row && test -s offset_page.txt && test -s keyset_page.txt && test "$(cat offset_page.txt)" = "$(psql -tAc 'SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 2')" && test "$(cat keyset_page.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE id > 2 ORDER BY id LIMIT 2')" && cat offset_page.txt keyset_page.txt
    expect: |
      4
      5
      3
      4
  - name: The lost row is named
    run: cd /home/learner/lab/querying-rows/lost-row && test -s lost.txt && cat lost.txt
    expect: "3"
solution: |
  cd ~/lab/querying-rows/lost-row
  psql -tAc 'SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 0' > before.txt
  psql -q -c 'DELETE FROM books WHERE id = 1'
  psql -tAc 'SELECT id FROM books ORDER BY id LIMIT 2 OFFSET 2' > offset_page.txt
  psql -tAc 'SELECT id FROM books WHERE id > 2 ORDER BY id LIMIT 2' > keyset_page.txt
  echo 3 > lost.txt
  cat before.txt offset_page.txt keyset_page.txt lost.txt
```

```task
id: limit-with-ties
title: The limit that keeps the ties
goal: |
  The button below creates the same `books` table and empties a third folder.

  Two of the four books with an author have authors whose names are the same length.

  Write three files, each holding ids one per line:

  - `only.txt`: the first two books by the length of the author's name, with ties cut off.
  - `ties.txt`: the same query asking for two rows but keeping every row tied with the second.
  - `extra.txt`: the id that the second query returns and the first does not.

  Use the standard spelling for both queries, since only one of the two spellings can do this.
folder: /home/learner/lab/querying-rows/ties
setup: |
  d=/home/learner/lab/querying-rows/ties
  @include shared/books-table.sh
hints:
  - 'FETCH FIRST 2 ROWS ONLY and FETCH FIRST 2 ROWS WITH TIES are the two queries.'
  - 'The books with no author are not part of the comparison.'
  - 'The row the ties keep is the last line of the longer result, since it is the one tied with the row before it.'
checks:
  - name: The plain limit stops at two rows
    run: cd /home/learner/lab/querying-rows/ties && test -s only.txt && test "$(cat only.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE author IS NOT NULL ORDER BY length(author) FETCH FIRST 2 ROWS ONLY')" && cat only.txt
    expect: |
      2
      1
  - name: WITH TIES returns three
    run: cd /home/learner/lab/querying-rows/ties && test -s ties.txt && test "$(cat ties.txt)" = "$(psql -tAc 'SELECT id FROM books WHERE author IS NOT NULL ORDER BY length(author) FETCH FIRST 2 ROWS WITH TIES')" && cat ties.txt
    expect: |
      2
      1
      3
  - name: The extra row is named
    run: cd /home/learner/lab/querying-rows/ties && test -s extra.txt && cat extra.txt
    expect: "3"
solution: |
  cd ~/lab/querying-rows/ties
  q='SELECT id FROM books WHERE author IS NOT NULL ORDER BY length(author) FETCH FIRST 2 ROWS'
  psql -tAc "$q ONLY" > only.txt
  psql -tAc "$q WITH TIES" > ties.txt
  tail -1 ties.txt > extra.txt
  cat only.txt ties.txt extra.txt
```
