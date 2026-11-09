---
id: select-and-projection
title: SELECT and projection
summary: "The select list is a list of expressions, not a list of columns. What each result is called and how to name it, the comma whose absence turns a column into an alias, what a null does to an expression built on it, and the two ways a stored SELECT * goes wrong later."
minutes: 30
objectives:
  - Choose columns and compute expressions in a select list, in any order
  - Name a result with AS, and say what it is called when you do not
  - Spot the alias a missing comma creates
  - Predict what a null column does to an expression over it
  - Give two concrete reasons not to store a query that selects a star
sources:
  - title: "PostgreSQL select lists"
    url: https://www.postgresql.org/docs/18/queries-select-lists.html
  - title: "PostgreSQL SELECT"
    url: https://www.postgresql.org/docs/18/sql-select.html
  - title: "PostgreSQL table expressions"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html
resources:
  - title: "PostgreSQL CREATE VIEW"
    url: https://www.postgresql.org/docs/18/sql-createview.html
    kind: reference
    note: "Including the paragraph on what a view's column list is fixed to at creation, which is the mechanism behind the frozen star in this lesson."
  - title: "Use the index, Luke: SELECT clause"
    url: https://use-the-index-luke.com/sql/clustering/index-only-scan-covering-index
    kind: article
    note: "Why the select list is a performance decision and not only a readability one. A query that asks for fewer columns can sometimes be answered by an index alone."
---

## A table of books

Five books, one of them with no author and no page count, which every lesson in this module leans on:

```console runnable
$ psql -c "CREATE TABLE books (id int PRIMARY KEY, title text NOT NULL, author text, year int, pages int, price numeric(6,2))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO books VALUES (1,'Dune','Herbert',1965,412,14.99),(2,'Solaris','Lem',1961,204,9.50),(3,'The Left Hand of Darkness','Le Guin',1969,304,12.00),(4,'Anthology',NULL,1970,NULL,7.25),(5,'Roadside Picnic','Strugatsky',1972,224,11.75)"
INSERT 0 5
```

```console runnable
$ psql -c 'SELECT * FROM books ORDER BY id'
 id |           title           |   author   | year | pages | price 
----+---------------------------+------------+------+-------+-------
  1 | Dune                      | Herbert    | 1965 |   412 | 14.99
  2 | Solaris                   | Lem        | 1961 |   204 |  9.50
  3 | The Left Hand of Darkness | Le Guin    | 1969 |   304 | 12.00
  4 | Anthology                 |            | 1970 |       |  7.25
  5 | Roadside Picnic           | Strugatsky | 1972 |   224 | 11.75
(5 rows)
```

The empty cells in row 4 are nulls. `psql` prints a null as nothing at all by default, which is worth remembering before you conclude that a column holds an empty string.

## The select list is a list of expressions

Choosing columns is called projection, and the output columns come back in the order you asked for them, which has nothing to do with the order they are stored in:

```console runnable
$ psql -c 'SELECT title, year FROM books ORDER BY id LIMIT 2'
  title  | year 
---------+------
 Dune    | 1965
 Solaris | 1961
(2 rows)
```

```console runnable
$ psql -c 'SELECT year, title FROM books ORDER BY id LIMIT 2'
 year |  title  
------+---------
 1965 | Dune
 1961 | Solaris
(2 rows)
```

An item of the list does not have to be a column. It can be any value expression, which is what the module before this one spent its lessons on, and that includes a constant that is the same on every row:

```console runnable
$ psql -c "SELECT 'x' AS c, id FROM books ORDER BY id LIMIT 2"
 c | id 
---+----
 x |  1
 x |  2
(2 rows)
```

```console runnable
$ psql -c 'SELECT 1 FROM books ORDER BY id LIMIT 3'
 ?column? 
----------
        1
        1
        1
(3 rows)
```

That second one is worth looking at twice. It returned three rows, because the `FROM` decides **how many** rows there are and the select list decides **what is in** each one. `SELECT 1 FROM t` is how you ask "does this match anything" without carrying any data back, and it is what you will see inside an `EXISTS`.

With no `FROM` at all there is exactly one row, and the select list is the whole query:

```console runnable
$ psql -c "SELECT 'hello' AS greeting, 42 AS answer, now()::date AS today"
 greeting | answer |   today    
----------+--------+------------
 hello    |     42 | 2026-10-24
(1 row)
```

## What a column is called

Every output column has a name, and when you do not give one the server makes one up. A column reference keeps its own name, a function call takes the function's name, and anything else is `?column?`:

```console runnable
$ psql -c "SELECT 1 + 1, upper(title), title || '!', price * 1.1 FROM books WHERE id = 1"
 ?column? | upper | ?column? | ?column? 
----------+-------+----------+----------
        2 | DUNE  | Dune!    |   16.489
(1 row)
```

A client that reads results by name is then reading a column called `?column?`, which is reason enough to name anything that is not a bare column. `AS` does it:

```console runnable
$ psql -c "SELECT title AS name, pages AS leaves FROM books WHERE id = 2"
  name   | leaves 
---------+--------
 Solaris |    204
(1 row)
```

The `AS` is optional, and leaving it out means exactly the same thing:

```console runnable
$ psql -c "SELECT title name, pages leaves FROM books WHERE id = 2"
  name   | leaves 
---------+--------
 Solaris |    204
(1 row)
```

It stops being optional when the alias is a reserved word, which is where `AS` earns its keep rather than being noise:

```console runnable
$ psql -c "SELECT title AS year FROM books WHERE id = 1"
 year 
------
 Dune
(1 row)
```

An alias can be quoted, and then it keeps its capitals and spaces, which is the one good use for a quoted identifier: a report whose column headings are read by a person rather than by code.

```console runnable
$ psql -c 'SELECT title AS "Book Title", year AS "Year Published" FROM books WHERE id = 3'
        Book Title         | Year Published 
---------------------------+----------------
 The Left Hand of Darkness |           1969
(1 row)
```

Nothing stops two output columns from having the same name, because the names are labels on a result rather than identifiers in a namespace:

```console runnable
$ psql -c "SELECT title AS a, author AS a FROM books WHERE id = 1"
  a   |    a    
------+---------
 Dune | Herbert
(1 row)
```

A driver asked for the column `a` there will hand you one of the two, and which one depends on the driver. Duplicate output names are a bug waiting for a `SELECT *` over a join to introduce them.

## The comma you forgot

Because `AS` is optional, a missing comma does not produce an error. It produces an alias:

```console runnable
$ psql -c "SELECT id, title author FROM books ORDER BY id LIMIT 3"
 id |          author           
----+---------------------------
  1 | Dune
  2 | Solaris
  3 | The Left Hand of Darkness
(3 rows)
```

Two columns were asked for and two came back, the second one labelled `author`, holding titles. Nothing failed. This is the most expensive small typo in SQL, and it hides especially well in a long select list where the wrong column is plausible.

```console runnable
$ psql -c "SELECT id title FROM books ORDER BY id LIMIT 2"
 title 
-------
     1
     2
(2 rows)
```

Two habits make it loud. Write `AS` always, so that a bare pair of words looks wrong; and put one item per line, so that a missing comma is visible at the end of a line rather than buried in the middle of one.

It is only quiet when the second word is not a keyword. When it is, the parser does raise an error, which is luck rather than protection:

```console runnable
$ psql -c "SELECT id, title year FROM books ORDER BY id LIMIT 3"
ERROR:  syntax error at or near "year"
LINE 1: SELECT id, title year FROM books ORDER BY id LIMIT 3
                         ^
```

## An expression over a null

An expression in the select list is evaluated once per row, with that row's values, and a null in any of them usually makes the whole expression null:

```console runnable
$ psql -c "SELECT title, round(price / pages * 100, 2) AS cents_per_page FROM books ORDER BY id"
           title           | cents_per_page 
---------------------------+----------------
 Dune                      |           3.64
 Solaris                   |           4.66
 The Left Hand of Darkness |           3.95
 Anthology                 |               
 Roadside Picnic           |           5.25
(5 rows)
```

The `Anthology` row has no page count, so the division is null, so the rounding of a null is null, and the row still comes back. A null spreads through arithmetic without stopping the query, which is the behaviour to expect and to plan for:

```console runnable
$ psql -c "SELECT title, pages, pages + 10 AS plus_ten FROM books WHERE author IS NULL"
   title   | pages | plus_ten 
-----------+-------+----------
 Anthology |       |         
(1 row)
```

The lesson on nulls later in this module goes through the rules; for now the useful habit is to look at a computed column and ask which of its inputs can be null.

## The star, and the two ways it bites

`SELECT *` expands to every column of the table, in the order the table declares them, and it may be mixed with other items:

```console runnable
$ psql -c 'SELECT *, pages * 2 AS double_pages FROM books WHERE id = 2'
 id |  title  | author | year | pages | price | double_pages 
----+---------+--------+------+-------+-------+--------------
  2 | Solaris | Lem    | 1961 |   204 |  9.50 |          408
(1 row)
```

With a table alias in front of it, the star takes that table's columns only, which is what you want in a join:

```console runnable
$ psql -c 'SELECT b.* FROM books AS b WHERE id = 2'
 id |  title  | author | year | pages | price 
----+---------+--------+------+-------+-------
  2 | Solaris | Lem    | 1961 |   204 |  9.50
(1 row)
```

Without the star, the same name is the whole row as a single value, which the module before this one met as a row constructor:

```console runnable
$ psql -c 'SELECT b FROM books AS b WHERE id = 2'
               b               
-------------------------------
 (2,Solaris,Lem,1961,204,9.50)
(1 row)
```

Typed at a prompt to see what is in a table, the star is exactly right. Stored in a view, a function, a migration or application code, it has two failure modes that both arrive later, when somebody adds a column. Here are both of them being set up, on a schema where nothing is wrong yet:

```console runnable
$ psql -c 'CREATE VIEW everything AS SELECT * FROM books'
CREATE VIEW
```

```console runnable
$ psql -c 'CREATE TABLE books_copy (LIKE books)'
CREATE TABLE
```

```console runnable
$ psql -c 'INSERT INTO books_copy SELECT * FROM books'
INSERT 0 5
```

Both of those work, and would go on working for as long as the table stays as it is. Now somebody adds a column, which is the most ordinary thing that happens to a schema:

```console runnable
$ psql -c "ALTER TABLE books ADD COLUMN isbn text"
ALTER TABLE
```

The first failure is silent. A view's star is expanded **once**, when the view is created, and the column list is frozen there:

```console runnable
$ psql -c "SELECT * FROM everything WHERE id = 1"
 id | title | author  | year | pages | price 
----+-------+---------+------+-------+-------
  1 | Dune  | Herbert | 1965 |   412 | 14.99
(1 row)
```

The table has seven columns now and the view still has six, for ever, because what the view stores is the expanded list:

```console runnable
$ psql -c "SELECT pg_get_viewdef('everything', true)"
 pg_get_viewdef 
----------------
  SELECT id,   +
     title,    +
     author,   +
     year,     +
     pages,    +
     price     +
    FROM books;
(1 row)
```

So the star in a view is not "every column", it is "the columns that existed on a Tuesday", and the only way to refresh it is to recreate the view. A view written with an explicit list says the same thing and says it on purpose.

The second failure is loud, and it happens in something that used to work. The statement that filled the copy a moment ago is now wrong:

```console runnable
$ psql -c 'INSERT INTO books_copy SELECT * FROM books'
ERROR:  INSERT has more expressions than target columns
LINE 1: INSERT INTO books_copy SELECT * FROM books
                                      ^
```

The copy was made before the new column, so the star now expands to seven columns and the target has six. Name the columns on both sides and the same statement is immune to the change:

```console runnable
$ psql -c 'INSERT INTO books_copy (id, title, author, year, pages, price) SELECT id, title, author, year, pages, price FROM books'
INSERT 0 5
```

There is a performance argument as well, and it is smaller than people claim but real: fewer columns means less to read, less to send, and sometimes an index that can answer the query by itself. The readability argument is the one that pays every day. A statement that names its columns tells the next reader what the query is for.

```console runnable
$ psql -c 'DROP TABLE books_copy'
DROP TABLE
```

```console runnable
$ psql -c 'DROP VIEW everything'
DROP VIEW
```

```console runnable
$ psql -c 'ALTER TABLE books DROP COLUMN isbn'
ALTER TABLE
```

## The other two shells

The select list works the same way in both, down to the projection and the constants. What differs is what an unnamed expression is called. SQLite, printing bare values, does not raise the question:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a int, b text); INSERT INTO t VALUES (1,'x'); SELECT * FROM t; SELECT 1+1, upper('ab');"
1|x
2|AB
```

MySQL names an unnamed column after the expression itself, text and all, where PostgreSQL says `?column?`:

```console runnable
$ mysql learner -e "DROP TABLE IF EXISTS t; CREATE TABLE t (a int, b varchar(5)); INSERT INTO t VALUES (1,'x')"
```

```console runnable
$ mysql learner --table -e "SELECT 1+1, upper('ab') FROM t"
+-----+-------------+
| 1+1 | upper('ab') |
+-----+-------------+
|   2 | AB          |
+-----+-------------+
```

Neither name is one to rely on. Code that reads a result by name wants an alias it chose.

```quiz
id: projection-select-one
question: "`SELECT 1 FROM books` over a five-row table returns what?"
options:
  - text: Five rows, each holding the value 1
    correct: true
    why: The FROM clause decides how many rows there are; the select list decides what each row holds.
  - text: One row holding the value 1
    why: That is what happens with no FROM clause at all.
  - text: An error, because 1 is not a column
    why: Any value expression is allowed in a select list.
  - text: Five rows holding the ids
    why: Nothing in the statement mentions a column.
explain: It is the shape used inside EXISTS, where only the existence of a matching row matters and carrying data back would be waste.
```

```quiz
id: projection-missing-comma
question: "What does `SELECT id, title author FROM books` return?"
options:
  - text: Two columns, the second holding titles under the heading `author`, with no error
    correct: true
    why: AS is optional, so `title author` is the title column with an alias. The real author column is not in the result at all.
  - text: Three columns, as though the comma were there
    why: Nothing supplies a missing comma.
  - text: A syntax error about the missing comma
    why: Only when the second word is a reserved word, which is luck rather than a safety net.
  - text: Two columns, the second holding authors
    why: The alias renames the title column; it does not select a different one.
explain: Writing AS always and one item per line are the two habits that make this typo visible before it ships.
```

```quiz
id: projection-star-in-a-view
question: A view is created as `SELECT * FROM books`, then a column is added to the table. What does the view return?
options:
  - text: The columns that existed when the view was created, because the star was expanded once and stored as a list
    correct: true
    why: The stored definition holds the expanded column list, which is why the regenerated definition never shows a star.
  - text: Every column, including the new one, since the star is expanded on each query
    why: Then the view's own column list would change under its users, which is exactly what the freezing prevents.
  - text: An error, because the view no longer matches the table
    why: The view remains valid; it simply no longer shows everything.
  - text: The new column only
    why: Nothing selects a single column.
explain: Dropping a column the view does select is the case that errors, at the moment of the ALTER rather than later, unless CASCADE is given.
```

```mistakes
- **Leaving an expression unnamed.** A result called `?column?` is read by position or not at all. Name anything that is not a bare column reference.
- **Omitting AS and then a comma.** The two together turn a dropped comma into a silent alias. Keep AS, and the typo looks wrong on the page.
- **Reading a result by a name that appears twice.** Duplicate output names are legal, and which column a driver hands back for the name is the driver's choice.
- **Assuming a null column makes the row disappear.** The row comes back with a null in the computed column. Deciding what the null should look like is the select list's job, with COALESCE.
- **Storing a star.** In a view the column list freezes; in an INSERT it breaks the first time somebody adds a column. Name the columns in anything that outlives your session.
```

## Practice

```task
id: projection-name-every-column
title: A result with names of your own
goal: |
  The button below creates the `books` table in your `learner` database and empties the working folder.

  Write a single query over `books` whose result has exactly three columns, named `Book Title`, `Year Published` and `Price In Cents`, in that order, with the capitals and the spaces as written. The price in cents is the price times 100, with no decimal places left on it. Order the rows by id.

  Write two files:

  - `headings.txt`: the result's heading line only, as one line of three names separated by pipes.
  - `rows.txt`: the five rows, as `title|year|cents`, one per line, in id order, with no heading and no row count.
folder: /home/learner/lab/querying-rows/projection
setup: |
  d=/home/learner/lab/querying-rows/projection
  @include shared/books-table.sh
hints:
  - 'An alias with a capital or a space in it has to be double quoted, and single quotes would make it a string instead.'
  - 'psql prints an unaligned result with -A and lets you pick the separator with -F.'
  - 'A price of 14.99 times 100 is 1499.00, which is not the same text as 1499.'
checks:
  - name: The three headings are the ones asked for
    run: cd /home/learner/lab/querying-rows/projection && test -s headings.txt && cat headings.txt
    expect: "Book Title|Year Published|Price In Cents"
  - name: The rows are the table's own, in id order
    run: cd /home/learner/lab/querying-rows/projection && test -s rows.txt && test "$(cat rows.txt)" = "$(psql -tAc 'SELECT title, year, round(price * 100) FROM books ORDER BY id')" && cat rows.txt
    expect: |
      Dune|1965|1499
      Solaris|1961|950
      The Left Hand of Darkness|1969|1200
      Anthology|1970|725
      Roadside Picnic|1972|1175
solution: |
  cd ~/lab/querying-rows/projection
  q='SELECT title AS "Book Title", year AS "Year Published", round(price * 100) AS "Price In Cents" FROM books ORDER BY id'
  psql -A -F'|' -c "$q" | head -1 > headings.txt
  psql -tA -F'|' -c "$q" > rows.txt
  cat headings.txt rows.txt
```

```task
id: projection-find-the-alias
title: The column that is not what it says
goal: |
  The button below creates the same `books` table and empties a second folder.

  A colleague's statement is `SELECT id, title author FROM books ORDER BY id`. It runs, and its second column is wrong.

  Write three files:

  - `wrong.txt`: the heading line of their statement's result, as one line of names separated by pipes.
  - `right.txt`: the heading line of the statement they meant, which asks for all three columns.
  - `proof.txt`: the first row of their result, as `id|value`, which shows what the second column actually holds.
folder: /home/learner/lab/querying-rows/alias
setup: |
  d=/home/learner/lab/querying-rows/alias
  @include shared/books-table.sh
hints:
  - 'Run their statement as it is written and look at the heading before deciding what went wrong.'
  - 'The heading line is the first line of an unaligned result.'
  - 'The fix is one character long.'
checks:
  - name: Their result has two columns, the second misnamed
    run: cd /home/learner/lab/querying-rows/alias && test -s wrong.txt && test "$(cat wrong.txt)" = "$(psql -A -F'|' -c 'SELECT id, title author FROM books ORDER BY id' | head -1)" && cat wrong.txt
    expect: "id|author"
  - name: The corrected statement has three
    run: cd /home/learner/lab/querying-rows/alias && test -s right.txt && test "$(cat right.txt)" = "$(psql -A -F'|' -c 'SELECT id, title, author FROM books ORDER BY id' | head -1)" && cat right.txt
    expect: "id|title|author"
  - name: The second column was holding titles all along
    run: cd /home/learner/lab/querying-rows/alias && test -s proof.txt && test "$(cat proof.txt)" = "$(psql -tA -F'|' -c 'SELECT id, title author FROM books ORDER BY id LIMIT 1')" && cat proof.txt
    expect: "1|Dune"
solution: |
  cd ~/lab/querying-rows/alias
  psql -A -F'|' -c 'SELECT id, title author FROM books ORDER BY id' | head -1 > wrong.txt
  psql -A -F'|' -c 'SELECT id, title, author FROM books ORDER BY id' | head -1 > right.txt
  psql -tA -F'|' -c 'SELECT id, title author FROM books ORDER BY id LIMIT 1' > proof.txt
  cat wrong.txt right.txt proof.txt
```

```task
id: projection-the-frozen-star
title: What a stored star does when a column arrives
goal: |
  The button below creates the same `books` table and empties a third folder.

  Build both of the things this lesson warns about, then add a column and record what each one does.

  - Create a view called `everything` defined as a star over `books`.
  - Create a table called `books_copy` with the same columns as `books`, using the form of CREATE TABLE that copies a definition, and fill it from a star over `books`.
  - Then add a `text` column called `isbn` to `books`.

  Now write three files, as bare lines with no headings:

  - `viewcols.txt`: the view's column names, one per line, in order, read from the catalog.
  - `broken.txt`: the first line of the error from filling `books_copy` from a star again.
  - `fixed.txt`: the count of rows in `books_copy` after you fill it a second time with a statement that names its columns on both sides.
folder: /home/learner/lab/querying-rows/star
setup: |
  d=/home/learner/lab/querying-rows/star
  @include shared/books-table.sh
hints:
  - 'CREATE TABLE x (LIKE y) copies the column definitions of y and nothing else.'
  - 'A view is a relation in the catalog like any other, so its columns are in pg_attribute.'
  - 'The second fill doubles the number of rows in the copy.'
checks:
  - name: The table has the new column and the view does not
    run: psql -tAc "SELECT count(*) FROM pg_attribute WHERE attrelid = 'books'::regclass AND attnum > 0 AND NOT attisdropped" && psql -tAc "SELECT count(*) FROM pg_attribute WHERE attrelid = 'everything'::regclass AND attnum > 0 AND NOT attisdropped"
    expect: |
      7
      6
  - name: The view's columns are the six it was created with
    run: cd /home/learner/lab/querying-rows/star && test -s viewcols.txt && test "$(cat viewcols.txt)" = "$(psql -tAc "SELECT attname FROM pg_attribute WHERE attrelid = 'everything'::regclass AND attnum > 0 AND NOT attisdropped ORDER BY attnum")" && cat viewcols.txt
    expect: |
      id
      title
      author
      year
      pages
      price
  - name: The star-fed insert is refused now
    run: cd /home/learner/lab/querying-rows/star && test -s broken.txt && cat broken.txt
    expect: "ERROR:  INSERT has more expressions than target columns"
  - name: The named insert went through, and the copy holds both fills
    run: cd /home/learner/lab/querying-rows/star && test -s fixed.txt && test "$(cat fixed.txt)" = "$(psql -tAc 'SELECT count(*) FROM books_copy')" && cat fixed.txt
    expect: "10"
solution: |
  cd ~/lab/querying-rows/star
  psql -c 'CREATE VIEW everything AS SELECT * FROM books'
  psql -c 'CREATE TABLE books_copy (LIKE books)'
  psql -c 'INSERT INTO books_copy SELECT * FROM books'
  psql -c 'ALTER TABLE books ADD COLUMN isbn text'
  psql -tAc "SELECT attname FROM pg_attribute WHERE attrelid = 'everything'::regclass AND attnum > 0 AND NOT attisdropped ORDER BY attnum" > viewcols.txt
  psql -c 'INSERT INTO books_copy SELECT * FROM books' 2>&1 | head -1 > broken.txt
  psql -c 'INSERT INTO books_copy (id, title, author, year, pages, price) SELECT id, title, author, year, pages, price FROM books'
  psql -tAc 'SELECT count(*) FROM books_copy' > fixed.txt
  cat viewcols.txt broken.txt fixed.txt
```
