---
id: your-first-queries
title: Your first queries
summary: "Fill a table with a dozen rows, then ask it questions: which columns you want, which rows, in what order, and how many. The four clauses of a basic SELECT in the order the server reads them, what psql's row count is telling you, and the first two surprises that NULL has in store."
minutes: 35
objectives:
  - Choose columns and rename them in the result with AS
  - Filter rows with WHERE, combining conditions with AND, OR and IN
  - Order results with ORDER BY, by several keys and in both directions
  - Limit how many rows come back, and know why that needs an order
  - Read the row count and the tags psql prints after a statement
  - Count rows and distinct values, and see what NULL does to both
sources:
  - title: "PostgreSQL 2.5. Querying a Table"
    url: https://www.postgresql.org/docs/current/tutorial-select.html
  - title: "PostgreSQL 7.3. Select Lists"
    url: https://www.postgresql.org/docs/current/queries-select-lists.html
  - title: "PostgreSQL 7.6. Sorting Rows"
    url: https://www.postgresql.org/docs/current/queries-order.html
  - title: "PostgreSQL 7.7. LIMIT and OFFSET"
    url: https://www.postgresql.org/docs/current/queries-limit.html
resources:
  - title: "SELECT"
    url: https://www.postgresql.org/docs/current/sql-select.html
    kind: reference
    note: "The whole statement in one page, clauses in the order they are written. Long, and the page you will come back to for years."
  - title: "PostgreSQL 9.2. Comparison Functions and Operators"
    url: https://www.postgresql.org/docs/current/functions-comparison.html
    kind: reference
    note: "Everything that can go in a WHERE, including IS NULL, BETWEEN and the difference between them and their negations."
  - title: "Use the index, Luke: anatomy of an SQL query"
    url: https://use-the-index-luke.com/sql/anatomy
    kind: guide
    note: "Markus Winand on what the server does with the clauses you wrote. Read it now for the shape, again after the module on the planner."
---

## A table with something in it

Queries need rows, so start by making some. Everything in this lesson happens in your own `learner` database, and the sandbox gives you a clean one at the start of every lesson:

```console runnable
$ mkdir -p ~/lab/getting-started/your-first-queries

$ cd ~/lab/getting-started/your-first-queries

$ psql -c "CREATE TABLE visits (id integer PRIMARY KEY, city text NOT NULL, country text NOT NULL, day date NOT NULL, minutes integer)"
CREATE TABLE

$ psql -c "INSERT INTO visits VALUES (1, 'Cairo', 'EG', '2026-03-01', 34), (2, 'Lagos', 'NG', '2026-03-01', 12), (3, 'Cairo', 'EG', '2026-03-02', 51), (4, 'Nairobi', 'KE', '2026-03-02', 7), (5, 'Lagos', 'NG', '2026-03-03', 23), (6, 'Tunis', 'TN', '2026-03-03', 44), (7, 'Cairo', 'EG', '2026-03-04', 8), (8, 'Accra', 'GH', '2026-03-04', NULL), (9, 'Nairobi', 'KE', '2026-03-05', 19), (10, 'Lagos', 'NG', '2026-03-05', NULL)"
INSERT 0 10
```

Two new things in that output. **`CREATE TABLE`** is the tag a successful `CREATE TABLE` returns — the server echoes the kind of statement it ran. **`INSERT 0 10`** is the insert's tag, and it has two numbers: the first is an object id, which is always 0 now and exists only for compatibility with a feature removed years ago, and the second is the row count, ten. `UPDATE` and `DELETE` return one number, their row count, and `SELECT` returns `SELECT n` when a client asks for the tag — psql shows you `(n rows)` instead.

The table has five columns: `id`, an integer primary key; `city` and `country`, text that cannot be null; `day`, a `date`, which is a real date type rather than the text SQLite made do with; and `minutes`, an integer that is allowed to be null, because two of these visits have no duration recorded. Those two nulls are deliberate, and they come back twice before the lesson ends.

## Every row, every column

The simplest query names a table and asks for everything in it:

```console runnable
$ psql -c "SELECT * FROM visits"
 id |  city   | country |    day     | minutes 
----+---------+---------+------------+---------
  1 | Cairo   | EG      | 2026-03-01 |      34
  2 | Lagos   | NG      | 2026-03-01 |      12
  3 | Cairo   | EG      | 2026-03-02 |      51
  4 | Nairobi | KE      | 2026-03-02 |       7
  5 | Lagos   | NG      | 2026-03-03 |      23
  6 | Tunis   | TN      | 2026-03-03 |      44
  7 | Cairo   | EG      | 2026-03-04 |       8
  8 | Accra   | GH      | 2026-03-04 |        
  9 | Nairobi | KE      | 2026-03-05 |      19
 10 | Lagos   | NG      | 2026-03-05 |        
(10 rows)
```

**`SELECT *`** asks for all columns, in the order the table declares them. **`FROM visits`** names where the rows come from. **`(10 rows)`** is psql counting what came back, and that line is the client's, not the server's.

Two things to notice. The `day` values print as `2026-03-01`: that is the `date` type's output format, which is a setting and not a fact about the stored value, since a date is stored as a number of days and formatted on the way out. And rows 8 and 10 have **nothing** in the `minutes` column, not a zero — those are the nulls.

`SELECT *` is fine at a prompt and a mistake in anything you keep. A view or an application that asks for `*` gets different columns the day someone adds one, in a different order after a rebuild, and more data over the wire than it reads. Name what you want:

```console runnable
$ psql -c "SELECT city, day, minutes FROM visits"
  city   |    day     | minutes 
---------+------------+---------
 Cairo   | 2026-03-01 |      34
 Lagos   | 2026-03-01 |      12
 Cairo   | 2026-03-02 |      51
 Nairobi | 2026-03-02 |       7
 Lagos   | 2026-03-03 |      23
 Tunis   | 2026-03-03 |      44
 Cairo   | 2026-03-04 |       8
 Accra   | 2026-03-04 |        
 Nairobi | 2026-03-05 |      19
 Lagos   | 2026-03-05 |        
(10 rows)
```

The list after `SELECT` is called the **select list**, and its items do not have to be columns. An expression works, and so does a literal, and `AS` gives the result a name:

```console runnable
$ psql -c "SELECT city AS place, minutes AS mins, minutes / 60.0 AS hours FROM visits WHERE id = 3"
 place | mins |         hours          
-------+------+------------------------
 Cairo |   51 | 0.85000000000000000000
(1 row)
```

**`AS place`** renames the column in the result and nowhere else; the table is untouched. **`minutes / 60.0`** is arithmetic on each row, and the column it produces is named `hours` because we said so — without `AS` the server would have called it something unhelpful. Note `60.0` rather than `60`: integer division in SQL truncates, so `51 / 60` is 0, while `51 / 60.0` is the number you meant. That is one of the oldest ways to get a wrong answer in SQL, and [[type-conversion]] is the module that explains exactly when a value becomes a different type.

A `SELECT` does not even need a table. The server will happily evaluate things for you, which is how you test an expression you are unsure about:

```console runnable
$ psql -c "SELECT 2 + 2 AS sum, upper('cairo') AS shouted, current_date AS today"
 sum | shouted |   today    
-----+---------+------------
   4 | CAIRO   | 2026-10-24
(1 row)
```

## Which rows

`WHERE` takes a condition and keeps the rows for which it is true:

```console runnable
$ psql -c "SELECT id, city, minutes FROM visits WHERE city = 'Cairo'"
 id | city  | minutes 
----+-------+---------
  1 | Cairo |      34
  3 | Cairo |      51
  7 | Cairo |       8
(3 rows)

$ psql -c "SELECT id, city, minutes FROM visits WHERE minutes > 30"
 id | city  | minutes 
----+-------+---------
  1 | Cairo |      34
  3 | Cairo |      51
  6 | Tunis |      44
(3 rows)
```

The comparison operators are `=`, `<>` (also spelled `!=`), `<`, `<=`, `>` and `>=`. Note `=` for equality, with one equals sign: SQL has no assignment in a condition, so there is no need for `==`, and typing it is an error in PostgreSQL.

Conditions combine with `AND`, `OR` and `NOT`, and parentheses settle what binds first:

```console runnable
$ psql -c "SELECT id, city, day, minutes FROM visits WHERE country = 'NG' AND minutes > 15"
 id | city  |    day     | minutes 
----+-------+------------+---------
  5 | Lagos | 2026-03-03 |      23
(1 row)

$ psql -c "SELECT id, city, day FROM visits WHERE city = 'Tunis' OR city = 'Accra'"
 id | city  |    day     
----+-------+------------
  6 | Tunis | 2026-03-03
  8 | Accra | 2026-03-04
(2 rows)
```

That last one has a shorter form. **`IN`** takes a list, and **`BETWEEN`** takes a range whose ends are both included:

```console runnable
$ psql -c "SELECT id, city FROM visits WHERE city IN ('Tunis', 'Accra', 'Rabat')"
 id | city  
----+-------
  6 | Tunis
  8 | Accra
(2 rows)

$ psql -c "SELECT id, day, minutes FROM visits WHERE day BETWEEN '2026-03-02' AND '2026-03-03'"
 id |    day     | minutes 
----+------------+---------
  3 | 2026-03-02 |      51
  4 | 2026-03-02 |       7
  5 | 2026-03-03 |      23
  6 | 2026-03-03 |      44
(4 rows)
```

`Rabat` is not in the table and nothing complains: a list is a list, and matching nothing is not an error. `BETWEEN '2026-03-02' AND '2026-03-03'` includes both days, which is the first thing people get wrong about it, usually with timestamps rather than dates. The text in quotes is compared as a `date` because the column is one; [[type-conversion]] covers how that conversion is chosen.

Now the first surprise. Ask for the visits with no duration the obvious way:

```console runnable
$ psql -c "SELECT id, city, minutes FROM visits WHERE minutes = NULL"
 id | city | minutes 
----+------+---------
(0 rows)

$ psql -c "SELECT id, city, minutes FROM visits WHERE minutes IS NULL"
 id | city  | minutes 
----+-------+---------
  8 | Accra |        
 10 | Lagos |        
(2 rows)
```

`minutes = NULL` returns nothing, for every row, including the two that are null. `NULL` means *unknown*, and comparing something to an unknown value gives an unknown answer rather than true or false, so no row qualifies. `WHERE` keeps only rows whose condition is **true**, so unknown is as good as false here. The test for *is there a value at all* is the operator **`IS NULL`**, and its opposite is `IS NOT NULL`. This three-valued logic is one of the two or three things that most often makes a query quietly wrong, and it gets a full lesson in [[filtering-in-depth]].

```quiz
id: first-queries-null-equals
question: "`WHERE minutes = NULL` returned no rows even though two rows have a null `minutes`. Why?"
options:
  - "`NULL` has to be written in lower case in a comparison"
  - text: Comparing with `NULL` yields unknown, and WHERE keeps only rows whose condition is true
    correct: true
  - The two null rows were excluded because `minutes` is an integer column
  - "`=` works only on text; integers need `IS`"
explain: "`NULL` stands for an unknown value, so `minutes = NULL` is neither true nor false but unknown, for every row. `WHERE` passes only true. `IS NULL` is a test of the value's presence rather than a comparison, which is why it works."
```

## In what order, and how many

A table's rows have no order of their own. The query above came back by id because that is how the rows happen to sit in the file, and nothing promises that will continue after an update. If order matters, say so:

```console runnable
$ psql -c "SELECT city, minutes FROM visits WHERE minutes IS NOT NULL ORDER BY minutes DESC"
  city   | minutes 
---------+---------
 Cairo   |      51
 Tunis   |      44
 Cairo   |      34
 Lagos   |      23
 Nairobi |      19
 Lagos   |      12
 Cairo   |       8
 Nairobi |       7
(8 rows)
```

**`ORDER BY minutes DESC`** sorts descending; `ASC` is the default and is usually left out. Sort by several keys by listing them, each with its own direction, and the second key decides ties in the first:

```console runnable
$ psql -c "SELECT city, day, minutes FROM visits ORDER BY city ASC, day DESC"
  city   |    day     | minutes 
---------+------------+---------
 Accra   | 2026-03-04 |        
 Cairo   | 2026-03-04 |       8
 Cairo   | 2026-03-02 |      51
 Cairo   | 2026-03-01 |      34
 Lagos   | 2026-03-05 |        
 Lagos   | 2026-03-03 |      23
 Lagos   | 2026-03-01 |      12
 Nairobi | 2026-03-05 |      19
 Nairobi | 2026-03-02 |       7
 Tunis   | 2026-03-03 |      44
(10 rows)
```

Text sorts by the database's collation, which here is `C.UTF-8`, meaning byte order. That is why a capital letter sorts before every lower-case one in this cluster, and why the same query can order differently on a server with a different locale — a real portability trap that [[localization]] takes seriously.

Where do the nulls go? PostgreSQL puts them last when ascending and first when descending, and you can say which you want:

```console runnable
$ psql -c "SELECT city, minutes FROM visits ORDER BY minutes ASC NULLS FIRST LIMIT 4"
  city   | minutes 
---------+---------
 Accra   |        
 Lagos   |        
 Nairobi |       7
 Cairo   |       8
(4 rows)
```

**`LIMIT 4`** returns at most four rows. It is the clause people reach for first and misuse most, because *the first four* means nothing without an order: a `LIMIT` with no `ORDER BY` returns whichever rows the server found first, which can differ between runs of the same query on the same data. Always pair them. **`OFFSET`** skips rows before taking them, which is how the second page of results is fetched:

```console runnable
$ psql -c "SELECT id, city FROM visits ORDER BY id LIMIT 3 OFFSET 6"
 id |  city   
----+---------
  7 | Cairo
  8 | Accra
  9 | Nairobi
(3 rows)
```

That is rows seven to nine, because six were skipped. Paging this way gets slower as the offset grows, since the server must produce and discard those rows; [[query-tuning]] has the better pattern.

## Counting

`count(*)` counts rows. It is an aggregate: it turns the group of rows the query produced into one row:

```console runnable
$ psql -c "SELECT count(*) FROM visits"
 count 
-------
    10
(1 row)

$ psql -c "SELECT count(*) FROM visits WHERE country = 'NG'"
 count 
-------
     3
(1 row)
```

Now the second surprise with nulls. Counting a *column* is not counting rows:

```console runnable
$ psql -c "SELECT count(*) AS rows, count(minutes) AS with_minutes, count(DISTINCT city) AS cities FROM visits"
 rows | with_minutes | cities 
------+--------------+--------
   10 |            8 |      5
(1 row)
```

**`count(*)`** counts rows: ten. **`count(minutes)`** counts rows where `minutes` is not null: eight. Every aggregate ignores nulls, which is usually what you want — an average of eight numbers rather than an average that treats two unknowns as zero — but it means `count(column)` and `count(*)` answer different questions, and choosing the wrong one is a real bug rather than a style preference. **`count(DISTINCT city)`** counts the different values: five cities among ten visits. `DISTINCT` also works on its own, in the select list, to collapse duplicate rows:

```console runnable
$ psql -c "SELECT DISTINCT country FROM visits ORDER BY country"
 country 
---------
 EG
 GH
 KE
 NG
 TN
(5 rows)
```

[[grouping-and-aggregates]] is the module where counting becomes counting per city, with `GROUP BY`, and where `sum`, `avg`, `min` and `max` join `count`.

```quiz
id: first-queries-count-column
question: "`count(*)` is 10 and `count(minutes)` is 8 on the same table. What does that tell you?"
options:
  - Two rows were deleted but not vacuumed
  - text: Two rows have a null in `minutes`, and aggregates ignore nulls
    correct: true
  - "`count(minutes)` counts distinct values"
  - "`count(*)` includes the header row"
explain: "`count(*)` counts rows; `count(expr)` counts the rows where that expression is not null. The difference is exactly the number of nulls in the column. `count(DISTINCT minutes)` would be the question about distinct values."
```

## The clauses, in the order the server reads them

You write a query in one order and the server evaluates it in another, and knowing both ends arguments about why a name is not available where you expected it:

| Written | Read | What it does |
| --- | --- | --- |
| `SELECT city, minutes` | 4th | chooses and computes the output columns |
| `FROM visits` | 1st | produces the rows to work on |
| `WHERE minutes > 30` | 2nd | drops rows that do not qualify |
| `ORDER BY minutes DESC` | 5th | puts the surviving rows in order |
| `LIMIT 4` | 6th | takes the first few of that order |

The third step, missing here, is `GROUP BY` with its `HAVING`, which is why [[grouping-and-aggregates]] follows this module's part. Two consequences you can use today: a column alias made in `SELECT` cannot be used in `WHERE`, because `WHERE` ran first — PostgreSQL will tell you the column does not exist — but it *can* be used in `ORDER BY`, which runs after. And `WHERE` filters rows before any ordering or limiting, so a `WHERE` that keeps fewer rows is almost always cheaper than a `LIMIT` that takes fewer.

```console runnable
$ psql -c "SELECT minutes / 60.0 AS hours FROM visits WHERE hours > 0.5"
ERROR:  column "hours" does not exist
LINE 1: SELECT minutes / 60.0 AS hours FROM visits WHERE hours > 0.5
                                                         ^

$ psql -c "SELECT city, minutes / 60.0 AS hours FROM visits WHERE minutes > 30 ORDER BY hours DESC"
 city  |         hours          
-------+------------------------
 Cairo | 0.85000000000000000000
 Tunis | 0.73333333333333333333
 Cairo | 0.56666666666666666667
(3 rows)
```

The error is worth reading closely, because PostgreSQL's errors are better than most. **`ERROR:`** then the message, then **`LINE 1:`** with the statement quoted and a caret under the exact token it objected to. When a long query fails, that caret is the fastest way to the problem.

```mistakes
- **`WHERE column = NULL`.** Always empty. Use `IS NULL` or `IS NOT NULL`.
- **`LIMIT` without `ORDER BY`.** Returns an arbitrary set of rows that can change between runs. Order first, then limit.
- **Integer division where you wanted a fraction.** `51 / 60` is 0. Divide by `60.0`, or cast one side.
- **Using a `SELECT` alias in `WHERE`.** `WHERE` is evaluated before the select list. Repeat the expression, or wrap the query in another one.
- **Taking `count(column)` for the number of rows.** It skips nulls. `count(*)` counts rows.
- **Keeping `SELECT *` in application code or a view.** The result changes shape when the table does. Name the columns.
- **Assuming a query without `ORDER BY` keeps returning rows in the same order.** It holds until an update, a vacuum or a plan change, and then it does not.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each task can be done on its own.

```task
id: first-queries-build-and-ask
title: Build the table and answer three questions
goal: |
  The button below creates the `visits` table in your `learner` database and fills it with the ten rows this lesson used.

  Answer three questions with three queries, and save each answer, one per file, in `~/lab/getting-started/your-first-queries`:

  - "`longest.txt`: the city and the minutes of the single longest visit, as two values on one line, unaligned and without a header."
  - "`nigeria.txt`: the ids of the visits in country `NG`, one per line, smallest first."
  - "`unknown.txt`: how many visits have no `minutes` recorded, as a bare number."
setup: |
  @include shared/visits-table.sh
hints:
  - '`psql -tAc "..."` prints bare values; two values on a line come back separated by a vertical bar.'
  - 'The longest visit is an `ORDER BY ... DESC LIMIT 1`, not a `max()`, if you want the city beside the number.'
  - 'Descending order puts the nulls first in PostgreSQL, so the first row of that order is a visit with no minutes at all until you say `NULLS LAST` or filter them out.'
  - 'Counting the rows with no value needs `IS NULL`, not `= NULL`.'
checks:
  - name: The longest visit is reported with its city
    run: cd /home/learner/lab/getting-started/your-first-queries && cat longest.txt
    expect: Cairo|51
  - name: The Nigerian visit ids are listed in order
    run: cd /home/learner/lab/getting-started/your-first-queries && cat nigeria.txt
    expect: |
      2
      5
      10
  - name: The count of visits with no minutes is right
    run: cd /home/learner/lab/getting-started/your-first-queries && cat unknown.txt
    expect: "2"
  - name: Each answer still matches the table it came from
    run: cd /home/learner/lab/getting-started/your-first-queries && test "$(cat longest.txt)" = "$(psql -tAc 'SELECT city, minutes FROM visits ORDER BY minutes DESC NULLS LAST LIMIT 1')" && test "$(cat unknown.txt)" = "$(psql -tAc 'SELECT count(*) FROM visits WHERE minutes IS NULL')" && echo consistent
    expect: consistent
solution: |
  cd ~/lab/getting-started/your-first-queries
  psql -tAc "SELECT city, minutes FROM visits ORDER BY minutes DESC NULLS LAST LIMIT 1" > longest.txt
  psql -tAc "SELECT id FROM visits WHERE country = 'NG' ORDER BY id" > nigeria.txt
  psql -tAc "SELECT count(*) FROM visits WHERE minutes IS NULL" > unknown.txt
  cat longest.txt nigeria.txt unknown.txt
```

```task
id: first-queries-page-two
title: Page through the visits
goal: |
  With the same table, write `page2.txt` holding the second page of visits when the pages are three rows long and the order is by `day` then by `id`, both ascending.

  Each line must be the id, the day and the city separated by a vertical bar, and the file must have exactly three lines.
setup: |
  @include shared/visits-table.sh
hints:
  - 'Three rows per page means `LIMIT 3`; the second page skips the first three.'
  - 'Two sort keys go in one `ORDER BY`, separated by a comma.'
  - '`-tAc` separates the columns of a row with a vertical bar, which is what the file wants.'
checks:
  - name: The file is the second page, in day then id order
    run: cd /home/learner/lab/getting-started/your-first-queries && cat page2.txt
    expect: |
      4|2026-03-02|Nairobi
      5|2026-03-03|Lagos
      6|2026-03-03|Tunis
  - name: It matches the query it claims to be
    run: cd /home/learner/lab/getting-started/your-first-queries && test "$(cat page2.txt)" = "$(psql -tAc 'SELECT id, day, city FROM visits ORDER BY day, id LIMIT 3 OFFSET 3')" && echo matches
    expect: matches
solution: |
  cd ~/lab/getting-started/your-first-queries
  psql -tAc "SELECT id, day, city FROM visits ORDER BY day, id LIMIT 3 OFFSET 3" > page2.txt
  cat page2.txt
```

```task
id: first-queries-two-counts
title: Keep both counts, and say what the difference is
goal: |
  Write `counts.txt` with three lines: the number of rows in `visits`, the number of rows whose `minutes` is not null, and the number of different cities. Bare numbers, in that order.

  Then write `why.txt` with one line naming the SQL operator that finds the rows the second count left out. One operator, nothing else, upper case.
setup: |
  @include shared/visits-table.sh
hints:
  - 'All three numbers come from one query with three aggregates, or from three queries appended to the file.'
  - '`count(*)`, `count(column)` and `count(DISTINCT column)` are the three forms.'
  - 'The operator is the one that tests whether a value is absent.'
checks:
  - name: The three counts are right
    run: cd /home/learner/lab/getting-started/your-first-queries && cat counts.txt
    expect: |
      10
      8
      5
  - name: They match the table as it stands
    run: cd /home/learner/lab/getting-started/your-first-queries && test "$(tr '\n' '|' < counts.txt)" = "$(psql -tAc 'SELECT count(*) || chr(124) || count(minutes) || chr(124) || count(DISTINCT city) || chr(124) FROM visits')" && echo agrees
    expect: agrees
  - name: The operator named is IS NULL
    run: cd /home/learner/lab/getting-started/your-first-queries && tr -d ' \n' < why.txt
    expect: ISNULL
solution: |
  cd ~/lab/getting-started/your-first-queries
  psql -tAc "SELECT count(*) FROM visits" > counts.txt
  psql -tAc "SELECT count(minutes) FROM visits" >> counts.txt
  psql -tAc "SELECT count(DISTINCT city) FROM visits" >> counts.txt
  printf 'IS NULL\n' > why.txt
  cat counts.txt why.txt
```
