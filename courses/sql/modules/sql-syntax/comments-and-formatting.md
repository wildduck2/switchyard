---
id: comments-and-formatting
title: Comments and formatting
summary: "The two kinds of comment and what each one swallows, the fact that comments are sent to the server and can be read back out of it, the comments the database stores about its own objects with COMMENT ON, and how to lay out a statement that no longer fits on a line."
minutes: 35
objectives:
  - Write both kinds of comment, and say what a line comment takes with it
  - Show that a comment reaches the server, and use one to tag a query
  - Store, read and remove a description on a table, a column and a view
  - Lay out a long statement, and compare your layout with the one the server prints back
  - Name the comment forms the other two engines add or refuse
sources:
  - title: "PostgreSQL comments"
    url: https://www.postgresql.org/docs/18/sql-syntax-lexical.html#SQL-SYNTAX-COMMENTS
  - title: "PostgreSQL COMMENT"
    url: https://www.postgresql.org/docs/18/sql-comment.html
  - title: "MySQL comment syntax"
    url: https://dev.mysql.com/doc/refman/8.4/en/comments.html
  - title: "SQLite comment syntax"
    url: https://sqlite.org/lang_comment.html
resources:
  - title: "MySQL comments in which versions run"
    url: https://dev.mysql.com/doc/refman/8.4/en/comments.html#comments-executable
    kind: reference
    note: "The executable comment, which makes a dump portable by hiding MySQL-only clauses from every other parser. Worth knowing before you read a mysqldump file."
  - title: "Google sqlcommenter"
    url: https://google.github.io/sqlcommenter/
    kind: tool
    note: "A convention for the query tags this lesson demonstrates by hand, with drivers that add them automatically. The idea is older than the project; the spelling is what the project standardised."
  - title: "PostgreSQL system information functions"
    url: https://www.postgresql.org/docs/18/functions-info.html#FUNCTIONS-INFO-COMMENT
    kind: reference
    note: "obj_description, col_description and shobj_description, the three ways to read a stored comment back, and the catalogs behind them."
---

## A table to annotate

```console runnable
$ psql -c "CREATE TABLE rides (id int PRIMARY KEY, city text NOT NULL, minutes int, fare numeric(6,2))"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO rides VALUES (1,'Rabat',12,30.50),(2,'Rabat',40,95.00),(3,'Fes',8,18.25),(4,'Fes',55,120.00),(5,'Fes',22,52.75),(6,'Tanger',31,70.00)"
INSERT 0 6
```

## The two comments, and what each one swallows

This module opened with the token rules: `--` runs to the end of the line, `/* ... */` runs to its closing marker and may be nested. What matters when you write SQL rather than read it is what each form takes with it.

A block comment can sit inside a statement, between any two tokens, because to the parser it is whitespace:

```console runnable
$ psql -c "SELECT city /* the pickup city */ FROM rides WHERE /* nothing yet */ minutes > 50"
 city 
------
 Fes
(1 row)
```

A line comment takes **everything** to the end of the line, and that includes the semicolon that would have ended the statement. Here is a file where the terminator has been commented out, and a second line that puts it back:

```console runnable
$ printf 'SELECT 1 AS one -- ; the semicolon here is inside the comment\n;\n' > semi.sql
```

```console runnable
$ cat semi.sql
SELECT 1 AS one -- ; the semicolon here is inside the comment
;
```

```console runnable
$ psql -f semi.sql
 one 
-----
   1
(1 row)
```

Had the second line not been there, `psql` would have reached the end of the file with an unterminated statement and sent nothing. That is the single most common way a line comment bites: commenting out the last line of a statement takes the semicolon with it.

PostgreSQL does not insist on a space after the dashes, which the next section's MySQL does:

```console runnable
$ psql -c "SELECT 1 AS one --no space here"
 one 
-----
   1
(1 row)
```

## A comment is part of the query

Comments are not stripped by the client. They are sent to the server as part of the statement text, and the server keeps that text while the statement runs. A query can therefore read its own comment back out of `pg_stat_activity`:

```console runnable
$ psql -c "/* job: nightly-rollup */ SELECT substring(query, 1, 34) AS as_the_server_has_it FROM pg_stat_activity WHERE pid = pg_backend_pid()"
        as_the_server_has_it        
------------------------------------
 /* job: nightly-rollup */ SELECT s
(1 row)
```

That is the whole mechanism behind query tagging: an application prefixes every statement with a comment naming the job, the request or the source file, and then a slow statement found in the server's own logs or views can be traced back to the code that sent it. The same text appears in the log line when `log_min_duration_statement` catches a query, and in `pg_stat_statements` once that extension is loaded, which [[the-supplied-modules]] sets up.

`psql` can show you exactly what it sends. With `-e` it echoes each statement as the server receives it, comments included:

```console runnable
$ printf '/* a tagged query */\n-- a line comment\nSELECT count(*) FROM rides; -- trailing\n' > echo.sql
```

```console runnable
$ psql -e -f echo.sql
/* a tagged query */
-- a line comment
SELECT count(*) FROM rides;
 count 
-------
     6
(1 row)
```

With `-a` it echoes the input lines instead, which is the same thing plus whatever came after the semicolon:

```console runnable
$ psql -a -f echo.sql
/* a tagged query */
-- a line comment
SELECT count(*) FROM rides; -- trailing
 count 
-------
     6
(1 row)
```

The difference between those two outputs is the trailing comment. It belongs to the **next** statement, not to the one that just ran, which is why `-e` leaves it for later and `-a` prints it with the line it was typed on.

## The comments the database keeps

Everything above is a comment in a file. A comment in the **database** is a different thing with the same name: `COMMENT ON` attaches a description to an object, stored in a catalog, surviving long after the file that created the table has gone.

```console runnable
$ psql -c "COMMENT ON TABLE rides IS 'One row per completed ride.'"
COMMENT
```

```console runnable
$ psql -c "COMMENT ON COLUMN rides.minutes IS 'Door to door, rounded down.'"
COMMENT
```

Two functions read them back, by object and by column number:

```console runnable
$ psql -c "SELECT obj_description('rides'::regclass) AS table_note, col_description('rides'::regclass, 3) AS column_note"
         table_note          |         column_note         
-----------------------------+-----------------------------
 One row per completed ride. | Door to door, rounded down.
(1 row)
```

Both read one catalog, where the description is keyed by the object and, for a column, by its number inside it. A row with `objsubid` of 0 is a comment on the object itself:

```console runnable
$ psql -c "SELECT objoid::regclass AS object, objsubid, description FROM pg_description WHERE objoid = 'rides'::regclass"
 object | objsubid |         description         
--------+----------+-----------------------------
 rides  |        0 | One row per completed ride.
 rides  |        3 | Door to door, rounded down.
(2 rows)
```

In `psql` the descriptions show up in the `+` forms of the listing commands. `\d+` puts the column comments in a Description column of their own:

```console runnable
$ psql -c '\d+ rides'
                                                     Table "public.rides"
 Column  |     Type     | Collation | Nullable | Default | Storage  | Compression | Stats target |         Description         
---------+--------------+-----------+----------+---------+----------+-------------+--------------+-----------------------------
 id      | integer      |           | not null |         | plain    |             |              | 
 city    | text         |           | not null |         | extended |             |              | 
 minutes | integer      |           |          |         | plain    |             |              | Door to door, rounded down.
 fare    | numeric(6,2) |           |          |         | main     |             |              | 
Indexes:
    "rides_pkey" PRIMARY KEY, btree (id)
Not-null constraints:
    "rides_id_not_null" NOT NULL "id"
    "rides_city_not_null" NOT NULL "city"
Access method: heap
```

There is no `UNCOMMENT`. A description is removed by setting it to null, which deletes the catalog row rather than storing an empty string:

```console runnable
$ psql -c "COMMENT ON COLUMN rides.minutes IS NULL"
COMMENT
```

```console runnable
$ psql -c "SELECT col_description('rides'::regclass, 3) IS NULL AS gone"
 gone 
------
 t
(1 row)
```

Almost every kind of object can carry one, views included, and a view is the place where a description earns its keep, because the name rarely says what was filtered out:

```console runnable
$ psql -c "CREATE VIEW long_rides AS SELECT id, city, minutes, fare FROM rides WHERE minutes > 20 AND fare < 100 ORDER BY fare DESC"
CREATE VIEW
```

```console runnable
$ psql -c "COMMENT ON VIEW long_rides IS 'Rides over twenty minutes under a hundred dirhams.'"
COMMENT
```

```console runnable
$ psql -c '\dv+ long_rides'
                                                   List of views
 Schema |    Name    | Type |  Owner  | Persistence |  Size   |                    Description                     
--------+------------+------+---------+-------------+---------+----------------------------------------------------
 public | long_rides | view | learner | permanent   | 0 bytes | Rides over twenty minutes under a hundred dirhams.
(1 row)
```

A comment is the only documentation that cannot drift away from the thing it documents, since it lives in the same catalog and goes out in the same dump. It is worth spending on tables, on views, and on any column whose name is a compromise.

## Laying out a statement

Layout changes nothing about meaning and everything about review. This statement is perfectly good SQL and nearly unreadable:

```console runnable
$ psql -c "SELECT city, count(*) AS rides, round(avg(fare), 2) AS avg_fare FROM rides WHERE minutes > 10 GROUP BY city HAVING count(*) > 1 ORDER BY avg_fare DESC"
 city  | rides | avg_fare 
-------+-------+----------
 Fes   |     2 |    86.38
 Rabat |     2 |    62.75
(2 rows)
```

The same statement in a file, one clause per line, the keywords right-aligned on the clause boundary, the aliases in a column, and a comment on the condition that needed one:

```console runnable
$ printf 'SELECT city,\n       count(*)             AS rides,\n       round(avg(fare), 2)  AS avg_fare\n  FROM rides\n -- only the rides that lasted more than ten minutes\n WHERE minutes > 10\n GROUP BY city\nHAVING count(*) > 1\n ORDER BY avg_fare DESC;\n' > report.sql
```

```console runnable
$ cat report.sql
SELECT city,
       count(*)             AS rides,
       round(avg(fare), 2)  AS avg_fare
  FROM rides
 -- only the rides that lasted more than ten minutes
 WHERE minutes > 10
 GROUP BY city
HAVING count(*) > 1
 ORDER BY avg_fare DESC;
```

```console runnable
$ psql -f report.sql
 city  | rides | avg_fare 
-------+-------+----------
 Fes   |     2 |    86.38
 Rabat |     2 |    62.75
(2 rows)
```

Same answer, and a reviewer can now see at a glance which clause does what. The conventions worth adopting, none of which the parser cares about:

- **One clause per line**, in the order they are written. A reader who knows the evaluation order from the lesson before this one can then follow the statement without hunting.
- **Keywords in upper case**, identifiers in lower case. The parser folds unquoted names to lower case anyway, so lower case is what the catalog will show.
- **One item per line in a long select list**, with the aliases lined up. A column added later is then a one-line change in the diff.
- **A comment for the condition that needs one.** Not for the clause itself, which says what it does.

Commas at the start of a line rather than the end is the other common style, and it exists because it makes adding and removing the last item a clean one-line diff:

```console runnable
$ printf 'SELECT city\n     , count(*)            AS rides\n     , round(avg(fare), 2) AS avg_fare\n  FROM rides\n WHERE minutes > 10\n GROUP BY city\nHAVING count(*) > 1\n ORDER BY avg_fare DESC;\n' > leading.sql
```

```console runnable
$ psql -f leading.sql
 city  | rides | avg_fare 
-------+-------+----------
 Fes   |     2 |    86.38
 Rabat |     2 |    62.75
(2 rows)
```

Either style, consistently, beats both styles mixed. What no style survives is a comma with nothing after it, and the caret lands where the parser lost hope:

```console runnable
$ psql -c "SELECT id, city, FROM rides"
ERROR:  syntax error at or near "FROM"
LINE 1: SELECT id, city, FROM rides
                         ^
```

There is one place where your layout is not kept, and it is worth seeing once. A view stores a parsed tree, not your text. Ask for its definition and the server prints the tree back in its own canonical layout:

```console runnable
$ psql -c "SELECT pg_get_viewdef('long_rides', true)"
                pg_get_viewdef                
----------------------------------------------
  SELECT id,                                 +
     city,                                   +
     minutes,                                +
     fare                                    +
    FROM rides                               +
   WHERE minutes > 20 AND fare < 100::numeric+
   ORDER BY fare DESC;
(1 row)
```

The `+` at the end of each line is `psql` marking a line break inside one value, not part of the text. Two things changed on the way through: the layout is the server's, and `100` has become `100::numeric`, because the comparison against a `numeric` column resolved to an explicit cast that the parse tree records. `\sv` prints the same definition as a statement you could run again:

```console runnable
$ psql -c '\sv long_rides'
CREATE OR REPLACE VIEW public.long_rides AS
 SELECT id,
    city,
    minutes,
    fare
   FROM rides
  WHERE minutes > 20 AND fare < 100::numeric
  ORDER BY fare DESC
```

Comments inside a view's body are not kept either, for the same reason. If a view needs an explanation, `COMMENT ON VIEW` is where it survives, and the migration file that created the view is where the reasoning belongs.

## The other two shells

SQLite takes both forms, and is relaxed about the end of input. An unterminated block comment is not an error, it is a comment that ends when the input does:

```console runnable
$ sqlite3 ":memory:" "SELECT 1; /* this comment never closes"
1
```

MySQL adds two forms of its own. `#` to the end of the line is a comment:

```console runnable
$ mysql learner -N -B -e "SELECT 1 # a hash comment"
1
```

And `--` **requires** whitespace after the dashes, which is the one portability trap in this lesson. The statement PostgreSQL and SQLite accepted above is a syntax error here:

```console runnable
$ mysql learner -N -B -e "SELECT 1 --no space here"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'here' at line 1
```

```console runnable
$ sqlite3 ":memory:" "SELECT 1 --no space here"
1
```

Then there is the executable comment, which is a comment to every other parser and a statement fragment to MySQL. A `/*!` block runs:

```console runnable
$ mysql learner --table -e "SELECT 1 /*! + 1 */ AS maybe"
+-------+
| maybe |
+-------+
|     2 |
+-------+
```

A version number after the marker makes it run only on that version or newer, so the same text can carry a clause that older servers must not see:

```console runnable
$ mysql learner --table -e "SELECT 1 /*!99999 + 1 */ AS maybe"
+-------+
| maybe |
+-------+
|     1 |
+-------+
```

```console runnable
$ mysql learner --table -e "SELECT 1 /*!80000 + 1 */ AS maybe"
+-------+
| maybe |
+-------+
|     2 |
+-------+
```

This is why a `mysqldump` file is full of lines that look like comments and are not. Reading one in PostgreSQL, those blocks genuinely are comments, and the statements they modify arrive without them.

For stored descriptions the two engines part company completely. MySQL has no `COMMENT ON`; a comment is a clause of the definition itself, on the table and on each column:

```console runnable
$ mysql learner -e "DROP TABLE IF EXISTS rides; CREATE TABLE rides (id int COMMENT 'surrogate key', minutes int COMMENT 'door to door') COMMENT 'one row per ride'"
```

```console runnable
$ mysql learner --table -e "SELECT table_comment FROM information_schema.tables WHERE table_schema = 'learner' AND table_name = 'rides'"
+------------------+
| TABLE_COMMENT    |
+------------------+
| one row per ride |
+------------------+
```

```console runnable
$ mysql learner --table -e "SHOW FULL COLUMNS FROM rides"
+---------+------+-----------+------+-----+---------+-------+---------------------------------+---------------+
| Field   | Type | Collation | Null | Key | Default | Extra | Privileges                      | Comment       |
+---------+------+-----------+------+-----+---------+-------+---------------------------------+---------------+
| id      | int  | NULL      | YES  |     | NULL    |       | select,insert,update,references | surrogate key |
| minutes | int  | NULL      | YES  |     | NULL    |       | select,insert,update,references | door to door  |
+---------+------+-----------+------+-----+---------+-------+---------------------------------+---------------+
```

Because the comment is part of the definition, changing one in MySQL means an `ALTER TABLE` that restates the whole column. SQLite has neither mechanism, and says so plainly:

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (a int); COMMENT ON TABLE t IS 'nope';"
Error: in prepare, near "COMMENT": syntax error
  COMMENT ON TABLE t IS 'nope';
  ^--- error here
```

The portable place for documentation about a SQLite schema is the migration file, and the convention there is a line comment above each table.

```quiz
id: comments-line-eats-semicolon
question: A statement's last line is commented out with a leading double dash, and the statement no longer runs at all. What happened?
options:
  - text: The semicolon that ended the statement was on that line, so it was commented out too
    correct: true
    why: A line comment runs to the end of the line, terminator included, and the client is left with an unterminated statement.
  - text: A comment is not allowed as the last line of a file
    why: It is allowed; the problem is what the comment swallowed.
  - text: psql refuses a statement containing a comment
    why: Comments are sent to the server as part of the statement.
  - text: The dashes were read as a subtraction and broke the expression
    why: Two dashes start a comment wherever they appear outside a string.
explain: When commenting out the tail of a statement, check where the semicolon went. A block comment, which ends where you say it ends, is the safer tool for commenting out part of a line.
```

```quiz
id: comments-where-they-go
question: Which of these is true of a comment written in front of a SELECT that an application sends?
options:
  - text: It reaches the server, which keeps it with the query text, so it can be read back from pg_stat_activity and appears in the log
    correct: true
    why: That is what makes query tagging work, and why a tag is a cheap way to trace a slow statement back to its caller.
  - text: The client strips it before sending, to save bandwidth
    why: Nothing strips it; psql with the -e flag shows the comment going out with the statement.
  - text: It is stored with the table, like a COMMENT ON
    why: Those are unrelated. COMMENT ON writes a catalog row; a comment in a statement is part of that statement only.
  - text: It makes the statement fail to use a prepared plan
    why: The text differs, so a plan cached by text may be missed, but the statement runs normally.
explain: Two different things share the word comment. One travels with a statement and lives as long as it runs; the other is stored in the database and outlives the file that wrote it.
```

```quiz
id: comments-view-layout
question: You create a view from a carefully laid out statement with a comment in the middle, then ask for its definition. What comes back?
options:
  - text: The server's own layout, without your comment, and with implicit casts written out
    correct: true
    why: A view stores a parse tree. The text is regenerated from that tree, so formatting and comments are gone and resolved casts are visible.
  - text: Exactly the text you typed, comment and all
    why: Nothing stores your text. That is the reason the regenerated definition sometimes surprises people after an upgrade.
  - text: An error, because a view definition may not contain comments
    why: It may; they simply are not kept.
  - text: Your layout, with the comment moved to the end
    why: There is no text to move it within.
explain: Keep the reasoning in the migration file and the one-line description in COMMENT ON VIEW. Neither survives inside the view body.
```

```mistakes
- **Commenting out the last line of a statement.** The semicolon goes with it, and the client waits for an end that never comes. Comment out the condition, not the terminator.
- **Assuming a double dash needs no space.** PostgreSQL and SQLite accept it; MySQL rejects the statement. Write the space and the comment is portable.
- **Reading a mysqldump as if the `/*!` lines were comments.** They are statements to MySQL, and dropping them silently changes the schema you thought you were porting.
- **Documenting a table in a comment in the migration file only.** Nobody reading the database will ever see it. `COMMENT ON` puts the sentence where `\d+` and every schema browser will show it.
- **Expecting a view to keep your formatting.** It keeps a parse tree. Diffing a regenerated definition against your file produces noise that is not a change.
```

## Practice

```task
id: comments-document-the-table
title: Three descriptions the database keeps
goal: |
  The button below creates the `rides` table in your `learner` database with no descriptions on it, and empties the working folder.

  Describe the table and two of its columns, then read your own work back out of the catalog.

  - Attach the description `One row per completed ride.` to the table.
  - Attach `Door to door, rounded down.` to its `minutes` column.
  - Attach `Fare in dirhams, including the tip.` to its `fare` column.
  - Write to `notes.txt` the table's description and the two column descriptions, as three lines in that order, read from the catalog rather than typed again.
folder: /home/learner/lab/sql-syntax/comments-catalog
setup: |
  d=/home/learner/lab/sql-syntax/comments-catalog
  @include shared/rides-table.sh
hints:
  - 'COMMENT ON TABLE and COMMENT ON COLUMN both take the description after the word IS.'
  - 'obj_description takes the table; col_description takes the table and the column number.'
  - 'minutes is the third column and fare the fourth.'
checks:
  - name: The table carries its description
    run: psql -tAc "SELECT obj_description('rides'::regclass)"
    expect: "One row per completed ride."
  - name: Both columns carry theirs
    run: psql -tAc "SELECT col_description('rides'::regclass, 3), col_description('rides'::regclass, 4)"
    expect: "Door to door, rounded down.|Fare in dirhams, including the tip."
  - name: The file holds what the catalog holds
    run: cd /home/learner/lab/sql-syntax/comments-catalog && test -s notes.txt && test "$(cat notes.txt)" = "$(psql -tAc "SELECT obj_description('rides'::regclass) UNION ALL SELECT col_description('rides'::regclass, 3) UNION ALL SELECT col_description('rides'::regclass, 4)")" && cat notes.txt
    expect: |
      One row per completed ride.
      Door to door, rounded down.
      Fare in dirhams, including the tip.
solution: |
  cd ~/lab/sql-syntax/comments-catalog
  psql -c "COMMENT ON TABLE rides IS 'One row per completed ride.'"
  psql -c "COMMENT ON COLUMN rides.minutes IS 'Door to door, rounded down.'"
  psql -c "COMMENT ON COLUMN rides.fare IS 'Fare in dirhams, including the tip.'"
  psql -tAc "SELECT obj_description('rides'::regclass) UNION ALL SELECT col_description('rides'::regclass, 3) UNION ALL SELECT col_description('rides'::regclass, 4)" > notes.txt
  cat notes.txt
```

```task
id: comments-lay-out-a-report
title: A statement a reviewer can read
goal: |
  The button below creates the same `rides` table and empties a second folder.

  Write a file called `report.sql` holding one statement that gives, for each city with more than one ride of over ten minutes, the city, the number of such rides as `rides`, and their average fare rounded to two places as `avg_fare`, most expensive average first.

  Lay it out so a reviewer can read it. The checks ask for at least six lines, with the statement spread over them, and at least one comment line explaining a condition. Then run the file and write its result to `report.txt`, as `city|rides|avg_fare`, one line per city, with no headers.
folder: /home/learner/lab/sql-syntax/comments-layout
setup: |
  d=/home/learner/lab/sql-syntax/comments-layout
  @include shared/rides-table.sh
hints:
  - 'A statement may be broken across as many lines as you like; the parser only wants the semicolon at the end.'
  - 'psql reads a file with -f, and prints bare values with -tA.'
  - 'A comment line starts with two dashes and a space.'
checks:
  - name: The file is a statement laid out over several lines
    run: cd /home/learner/lab/sql-syntax/comments-layout && test -s report.sql && test "$(grep -c . report.sql)" -ge 6 && grep -c '^ *--' report.sql
    match: '[1-9][0-9]*'
  - name: The file runs and gives the two cities
    run: cd /home/learner/lab/sql-syntax/comments-layout && psql -tA -f report.sql
    expect: |
      Fes|2|86.38
      Rabat|2|62.75
  - name: The result file is the file's own answer
    run: cd /home/learner/lab/sql-syntax/comments-layout && test -s report.txt && test "$(cat report.txt)" = "$(psql -tA -f report.sql)" && cat report.txt
    expect: |
      Fes|2|86.38
      Rabat|2|62.75
solution: |
  cd ~/lab/sql-syntax/comments-layout
  cat > report.sql <<'SQL'
  SELECT city,
         count(*)             AS rides,
         round(avg(fare), 2)  AS avg_fare
    FROM rides
   -- only the rides that lasted more than ten minutes
   WHERE minutes > 10
   GROUP BY city
  HAVING count(*) > 1
   ORDER BY avg_fare DESC;
  SQL
  psql -tA -f report.sql > report.txt
  cat report.sql report.txt
```

```task
id: comments-what-the-server-keeps
title: What the server keeps, and what it throws away
goal: |
  The button below creates the same `rides` table, drops any view left from the lesson, and empties a third folder.

  Answer three questions, writing bare values with no headers:

  - `tagged.txt`: the first sixteen characters of the query text the server holds for your own backend, from a statement whose text begins with the comment `/* job: audit */` and which reads `pg_stat_activity` for its own process.
  - `refused.txt`: the first line of the error from a select list with a comma and nothing after it.
  - `viewdef.txt`: the definition of a view called `long_rides`, which selects `id`, `city`, `minutes` and `fare` for rides over twenty minutes whose fare is under 100, highest fare first, as the server prints the definition back with its line breaks.
folder: /home/learner/lab/sql-syntax/comments-server
setup: |
  d=/home/learner/lab/sql-syntax/comments-server
  @include shared/rides-table.sh
hints:
  - 'pg_backend_pid() is the process your own psql is talking to.'
  - 'substring takes the string, the start and the length.'
  - 'pg_get_viewdef takes the view and a boolean asking it to break the definition over lines.'
checks:
  - name: The tag arrived at the server with the query
    run: cd /home/learner/lab/sql-syntax/comments-server && test -s tagged.txt && cat tagged.txt
    expect: "/* job: audit */"
  - name: The trailing comma was refused
    run: cd /home/learner/lab/sql-syntax/comments-server && test -s refused.txt && cat refused.txt
    expect: 'ERROR:  syntax error at or near "FROM"'
  - name: The view exists and the file holds the definition the server prints
    run: cd /home/learner/lab/sql-syntax/comments-server && test -s viewdef.txt && test "$(cat viewdef.txt)" = "$(psql -tAc "SELECT pg_get_viewdef('long_rides', true)")" && grep -c '100::numeric' viewdef.txt
    expect: "1"
  - name: The definition came back over several lines
    run: cd /home/learner/lab/sql-syntax/comments-server && grep -c . viewdef.txt
    expect: "7"
solution: |
  cd ~/lab/sql-syntax/comments-server
  psql -tAc "/* job: audit */ SELECT substring(query, 1, 16) FROM pg_stat_activity WHERE pid = pg_backend_pid()" > tagged.txt
  psql -c "SELECT id, city, FROM rides" 2>&1 | head -1 > refused.txt
  psql -c "CREATE VIEW long_rides AS SELECT id, city, minutes, fare FROM rides WHERE minutes > 20 AND fare < 100 ORDER BY fare DESC"
  psql -tAc "SELECT pg_get_viewdef('long_rides', true)" > viewdef.txt
  cat tagged.txt refused.txt viewdef.txt
```
