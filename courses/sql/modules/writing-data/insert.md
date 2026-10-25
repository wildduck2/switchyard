---
id: insert
title: "INSERT"
summary: "The statement that puts rows in a table, the count it answers with, the columns you may leave out, the columns you are not allowed to fill, and the single bad value that cancels a thousand good rows."
minutes: 32
objectives:
  - Insert one row, many rows and the rows of a query, and read the command tag each form returns
  - Leave columns out and name what the server puts there instead
  - Use the DEFAULT keyword and DEFAULT VALUES, and say when each is the only way
  - Explain why one bad value in a multi row insert leaves nothing behind
  - Insert into a table with an identity column and a generated column, and override the first
  - Read the sequence value a failed insert used up
  - Insert through an updatable view and find the row that left it
  - Compare the counts and the type handling of SQLite and MySQL
sources:
  - title: "PostgreSQL INSERT"
    url: https://www.postgresql.org/docs/18/sql-insert.html
  - title: "PostgreSQL VALUES lists"
    url: https://www.postgresql.org/docs/18/queries-values.html
resources:
  - title: "PostgreSQL identity columns"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
    kind: reference
  - title: "SQLite INSERT"
    url: https://www.sqlite.org/lang_insert.html
    kind: reference
  - title: "MySQL INSERT"
    url: https://dev.mysql.com/doc/refman/8.4/en/insert.html
    kind: reference
---

Every table so far in this course was filled by an INSERT written for you, and the only part of it
you had to read was the error when a constraint refused the row. This lesson is the statement
itself. It has four shapes: a list of values, the rows of a query, a row made entirely of defaults,
and a list of values with holes in it that the defaults fill. All four answer with one line, and
that line is the only thing the server volunteers about what it did.

The rest of the lesson is what the line means, which columns you may leave out of the list, which
columns the server will refuse to let you fill, what happens to the other rows when the fourth value
in the sixth row is not a number, and what SQLite and MySQL say to the same five statements. The way
to get more than a count back is RETURNING, which is the next lesson.

## A row, and what the statement says back

A table with three columns, one of which has a default, and one row put into it.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wi_t CASCADE"
$ psql -q -c "CREATE TABLE wi_t (a int, b text, c int DEFAULT 7)"
$ psql -c "INSERT INTO wi_t VALUES (1, 'one', 3)"
INSERT 0 1
```

The last line is the command tag, and psql prints it for every statement that is not a query. The
word is the statement. The second number is the number of rows the statement inserted. The first
number is zero, and it is zero in every INSERT you will ever run on a modern PostgreSQL: the tag is
defined as the word, then the object id of the inserted row, then the count, and the object id is
only non zero when exactly one row went into a table that has object ids. User tables stopped having
them in PostgreSQL 12. The zero is a fossil that the wire protocol still carries, and the number
after it is the one you read.

With no column list the values go in by position, left to right, in the order the columns were
declared. That order is a property of the table, not of your statement, and the next section is why
writing it out is worth the characters.

## The column list, in any order

The list names the columns the values belong to, and the server matches them up by name.

```console runnable
$ psql -c "INSERT INTO wi_t (b, a) VALUES ('two', 2)"
INSERT 0 1
$ psql -tA -F '|' -c "select a, b, c from wi_t order by a"
1|one|3
2|two|7
```

The second row went in with its text first and its number second, because the list said so. Nothing
about the table changed and nothing about the row is different: b holds the word, a holds the number.
A column list that names the columns in a different order from the table is legal and does exactly
what it says.

The reason to write the list even when the order matches is that the table outlives your statement.
Somebody adds a column in the middle, or drops one, and a positional INSERT either breaks loudly or,
worse, starts putting values in the wrong columns. A named list breaks loudly or keeps working. The
only statements in this lesson without a list are the ones demonstrating what the list does.

## What the server fills in

A column left out of the list is not left empty. It gets its default, and a column with no default
gets null.

```console runnable
$ psql -c "INSERT INTO wi_t (a) VALUES (3)"
INSERT 0 1
$ psql -c "INSERT INTO wi_t VALUES (4, 'four')"
INSERT 0 1
$ psql -tA -F '|' -c "select a, b, c from wi_t order by a"
1|one|3
2|two|7
3||7
4|four|7
```

Row 3 named one column, so b is null and c is 7. Row 4 had no list and gave two values, which filled
the first two columns by position and left the third to its default. A short value list is not an
error: the values run out, and the remaining columns take defaults. This is the one case where a
positional INSERT is readable, and it only works from the right hand end.

To skip a column in the middle you need a word for it. DEFAULT is that word, and it is a value you
can write wherever a value goes.

```console runnable
$ psql -c "INSERT INTO wi_t VALUES (DEFAULT, 'six', DEFAULT)"
INSERT 0 1
$ psql -c "INSERT INTO wi_t DEFAULT VALUES"
INSERT 0 1
$ psql -tA -F '|' -c "select a, b, c from wi_t order by a nulls last"
1|one|3
2|two|7
3||7
4|four|7
|six|7
||7
```

DEFAULT in the first position means the default of a, which is nothing, so a is null. DEFAULT in the
third means 7. The second statement is the form with no values at all: DEFAULT VALUES inserts one
row made entirely of defaults, which is the only way to insert a row into a table whose every column
you want left alone. Writing an empty value list instead is a syntax error, so the keyword form
exists for exactly this.

Two rows now have a null in a, which is why the order by has nulls last on it. A null is not a
missing row, it is a value in a row, and the count went up by one for each of those statements.

## Too many values

The one shape the server cannot guess at is a value list longer than the columns it is for.

```console runnable
$ psql -c "INSERT INTO wi_t VALUES (5, 'five', 1, 9)" 2>&1 | head -4
ERROR:  INSERT has more expressions than target columns
LINE 1: INSERT INTO wi_t VALUES (5, 'five', 1, 9)
                                               ^
```

The table has three columns and the statement offered four values. The caret under the fourth value
is psql showing you where the parser gave up, which is the last thing it read rather than the thing
that was wrong, but with one extra value they are the same place. There is a matching message in the
other direction, more target columns than expressions, which you get by naming more columns than you
have values; the section on inserting from a query has both of them.

## Many rows in one statement

A value list can be repeated, comma separated, and the whole thing is one statement.

```console runnable
$ psql -c "INSERT INTO wi_t (a, b, c) VALUES (7, 'seven', 1), (8, 'eight', 2), (9, 'nine', 3)"
INSERT 0 3
```

Three rows, one count, one statement, one transaction, one pass over the indexes and one write to
the write ahead log for the lot. Three separate INSERT statements would do the same work in three
transactions with three round trips to the server, and on a network that is the difference between a
hundred rows a second and ten thousand. This is the single cheapest change you can make to a loader
you did not write, and [[loading-and-unloading-data]] has the one that beats it, which is COPY.

The limit on how many rows you can put in one statement is the size of the statement text and the
memory to parse it. A thousand rows of a few columns each is comfortable, ten thousand is fine, and
a million is a statement nobody can read in a log. [[large-tables]] puts numbers on where the
batching matters.

## Reading the count

The tag psql prints is for humans. The same number is available as a variable, which is how a shell
script gets at it.

```console runnable
$ psql -q -c "INSERT INTO wi_t (a) VALUES (10)" -c "\echo :ROW_COUNT"
1
```

ROW_COUNT is set by psql after every statement, and it holds the number of rows the last statement
affected. With the quiet flag on, nothing else is printed, so the script gets a bare number on
standard output and can test it. [[psql-in-depth]] has the other variables, including the error code
of the last statement, which is the other half of a script that has to decide what happened. From
application code the same number arrives as the driver's affected rows, and [[from-application-code]]
is where that lives.

## One bad row takes the statement with it

A multi row insert is one statement, and a statement either happens or does not.

```console runnable
$ psql -c "INSERT INTO wi_t (a, c) VALUES (11, 1), (12, 'x')" 2>&1 | head -3
ERROR:  invalid input syntax for type integer: "x"
LINE 1: INSERT INTO wi_t (a, c) VALUES (11, 1), (12, 'x')
                                                     ^
$ psql -tA -c "select count(*) from wi_t where a in (11, 12)"
0
$ psql -tA -c "select count(*) from wi_t"
10
```

The first row was fine. The second had the word x where an integer goes, and the statement failed,
and the first row is not there either. The count of the two ids is zero, and the table has the ten
rows it had before. This is not a special rule about INSERT: a statement outside an explicit
transaction runs in a transaction of its own, and a failed transaction leaves nothing.

That matters for the thousand row insert above. One bad value in row 937 and nothing goes in, and
the error names the value but not the row number, so you are left with a caret into a statement that
is forty thousand characters long. Loaders that have to be told about bad rows one at a time insert
one row at a time and pay for it; loaders that can reject a whole file do what this one did.
[[transactions]] is where the all or nothing comes from, and it applies to every statement in this
course.

## The names and the values it will not take

Four statements that are refused, and one that is accepted and should not be.

```console runnable
$ psql -c "INSERT INTO wi_t (a, a) VALUES (1, 2)" 2>&1 | head -3
ERROR:  column "a" specified more than once
LINE 1: INSERT INTO wi_t (a, a) VALUES (1, 2)
                             ^
$ psql -c "INSERT INTO wi_t (d) VALUES (1)" 2>&1 | head -3
ERROR:  column "d" of relation "wi_t" does not exist
LINE 1: INSERT INTO wi_t (d) VALUES (1)
                          ^
$ psql -c "INSERT INTO wi_t (a, b) VALUES ('x', 'y')" 2>&1 | head -4
ERROR:  invalid input syntax for type integer: "x"
LINE 1: INSERT INTO wi_t (a, b) VALUES ('x', 'y')
                                        ^
```

A column named twice in one list is refused outright, because the second value would have nowhere to
go. A column that does not exist is refused with the table named, which is the error a typo in a
hand written loader produces. A value of the wrong type is refused the same way the bad row above
was, with the caret under the value that would not convert.

The accepted one is the other direction.

```console runnable
$ psql -c "INSERT INTO wi_t (a, b) VALUES (13, 14)" 2>&1 | head -3
INSERT 0 1
```

Column b is text and the value is the number 14, and the row went in with the text 14 in it. The
rule is assignment cast: a value being stored into a column is converted if a cast from its type to
the column's type is marked as allowed in assignment, and integer to text is. The reverse, the x into
the integer column, is not. [[type-conversion]] has the table of which casts are allowed where, and
it is worth reading once, because this is the kind of thing that puts the string 14 in a column that
every other row spells out in words.

## Rows from a query

The second shape of INSERT replaces the value list with a query, and inserts whatever it returns.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wi_dst, wi_src CASCADE"
$ psql -q -c "CREATE TABLE wi_src (id int, label text, score int)"
$ psql -q -c "INSERT INTO wi_src SELECT g, 'row ' || g, g * 10 FROM generate_series(1,10) g"
$ psql -q -c "CREATE TABLE wi_dst (id int, label text)"
$ psql -c "INSERT INTO wi_dst (id, label) SELECT id, label FROM wi_src WHERE score > 60"
INSERT 0 4
$ psql -tA -F '|' -c "select id, label from wi_dst order by id"
7|row 7
8|row 8
9|row 9
10|row 10
```

Four rows, because four rows of the source have a score over 60. The query can be anything a SELECT
can be: joins, grouping, window functions, a CTE, another table in another schema. The columns it
returns are matched to the column list by position, and their types have to be assignable, which is
the same rule as the value list.

There is no VALUES keyword in this form and no parentheses around the query. The statement that
filled wi_src is the same shape, and it is how every table in this course that has a thousand rows
in it got them.

```console runnable
$ psql -c "INSERT INTO wi_dst SELECT g, 'bulk' FROM generate_series(1,1000) g"
INSERT 0 1000
$ psql -tA -c "select count(*) from wi_dst"
1004
$ psql -c "INSERT INTO wi_dst (id, label) SELECT 1, 'one' WHERE false"
INSERT 0 0
```

A thousand rows out of a set returning function, and the count is a thousand. Then a query that
returns no rows at all, and the count is zero. That last one is the case worth remembering: an insert
from a query that matches nothing is not an error. It succeeds, it inserts nothing, and a script that
only checks for an error will carry on believing it loaded the data. ROW_COUNT, or the driver's
affected rows, is what tells you otherwise.

## VALUES on its own

The value list is not a part of INSERT. It is a statement.

```console runnable
$ psql -c "VALUES (1, 'a'), (2, 'b')"
 column1 | column2
---------+---------
       1 | a
       2 | b
(2 rows)
```

VALUES returns rows, with made up column names, and can be used anywhere a query can: in a join, in
a CTE, as the right hand side of an IN, as the source of an INSERT. That last one means the two
shapes of INSERT in this lesson are really one shape, and the value list form is sugar for inserting
from a VALUES query. [[subqueries-ctes-and-sets]] uses it as a table of literals, which is the most
common reason to write it on its own.

## Nothing stops a duplicate

A table with no key will take the same row as often as you send it.

```console runnable
$ psql -c "INSERT INTO wi_dst (id, label) VALUES (1, 'a'), (1, 'a')"
INSERT 0 2
$ psql -tA -c "select count(*) from wi_dst where id = 1 and label = 'a'"
2
```

Two rows, identical, and a third already there from the thousand. INSERT has no opinion about rows
that already exist: that is what a unique constraint is for, and [[constraints]] is where the
refusal comes from. Without one, a loader that runs twice puts everything in twice, and the fix is
either a key or the upsert later in this module.

## The columns the server owns

Some columns are not yours to fill. A table with an identity column, a generated column, a not null
column and a default makes all four cases at once.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wi_book CASCADE"
$ psql -q -c "CREATE TABLE wi_book (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, title text NOT NULL, pages int DEFAULT 0, added date DEFAULT current_date, words int GENERATED ALWAYS AS (pages * 250) STORED)"
$ psql -c "INSERT INTO wi_book (title, pages) VALUES ('Dune', 412)"
INSERT 0 1
$ psql -tA -F '|' -c "select id, title, pages, added = current_date, words from wi_book"
1|Dune|412|t|103000
$ psql -c "INSERT INTO wi_book VALUES (DEFAULT, 'Positional', 100, DEFAULT, DEFAULT)"
INSERT 0 1
```

Two columns were named and five were filled. The id came from the identity sequence, the date came
from the default, and words came from the expression over pages, which is 412 times 250. The second
statement is the positional form, and it shows what DEFAULT is for: there is no other way to write a
value list that covers five columns while letting the server fill three of them.

Naming one of those columns in the list is an error, and the two errors are not the same.

```console runnable
$ psql -c "INSERT INTO wi_book (id, title) VALUES (5, 'Forced')" 2>&1 | head -3
ERROR:  cannot insert a non-DEFAULT value into column "id"
DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
HINT:  Use OVERRIDING SYSTEM VALUE to override.
$ psql -c "INSERT INTO wi_book (title, words) VALUES ('Bad', 1)" 2>&1 | head -3
ERROR:  cannot insert a non-DEFAULT value into column "words"
DETAIL:  Column "words" is a generated column.
```

Both say the same first line, and the DETAIL says which kind of column it was. The identity column
has a hint, because there is a way to override it. The generated column does not, because there is
not: a stored generated column is the expression and nothing else, and the only way to change it is
to change the columns it reads. GENERATED BY DEFAULT AS IDENTITY, which [[creating-tables]] covers,
is the identity that takes your value without being asked twice.

```console runnable
$ psql -c "INSERT INTO wi_book (id, title) OVERRIDING SYSTEM VALUE VALUES (5, 'Forced')"
INSERT 0 1
```

OVERRIDING SYSTEM VALUE goes between the column list and the values, and it means take my id. The
statement succeeded, there is now a row with id 5, and the sequence behind the column knows nothing
about it. That is the whole of the next section.

## What the statement used up

A failed insert is not free. Watch the sequence.

```console runnable
$ psql -c "INSERT INTO wi_book (title) VALUES (null)" 2>&1 | head -1
ERROR:  null value in column "title" of relation "wi_book" violates not-null constraint
$ psql -tA -F '|' -c "select last_value, is_called from wi_book_id_seq"
3|t
```

The row was refused by the not null constraint on title, and the id it would have had is gone. Two
rows have gone in, so the sequence should be at 2, and it is at 3: the identity default was evaluated
before the row was checked, the sequence moved, and the rollback did not move it back. Sequences are
deliberately outside the transaction, because a sequence that could be rolled back would have to lock
out every other session that wanted a number. The price is gaps, and an identity column with gaps in
it is a correct identity column.

The sequence also does not know about the id 5 we forced into the table.

```console runnable
$ psql -c "INSERT INTO wi_book (title) VALUES ('Fourth')"
INSERT 0 1
$ psql -c "INSERT INTO wi_book (title) VALUES ('Fifth')" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "wi_book_pkey"
DETAIL:  Key (id)=(5) already exists.
```

Fourth took 4 and went in. Fifth asked the sequence for the next number, got 5, and collided with
the row we put there by hand. This is the cost of OVERRIDING SYSTEM VALUE, and it is why the clause
is a sentence long and not a flag: every value you insert by hand is a future duplicate key error,
unless you also move the sequence.

```console runnable
$ psql -c "SELECT setval('wi_book_id_seq', (select max(id) from wi_book))"
 setval
--------
      5
(1 row)
$ psql -c "INSERT INTO wi_book (title) VALUES ('Sixth')"
INSERT 0 1
$ psql -tA -F '|' -c "select id, title from wi_book order by id"
1|Dune
2|Positional
4|Fourth
5|Forced
6|Sixth
```

setval moves the sequence to the largest id in the table, the next insert gets 6, and the table has
the five rows it should have with a gap at 3 where the failed insert took a number. Running setval
after a load that supplied its own keys is the step that gets forgotten, and the symptom is a
duplicate key error on the first row somebody else inserts, hours later, in code that did nothing
wrong.

## Through a view

An INSERT can name a view. If the view is simple enough, the row lands in the table underneath it.

```console runnable
$ psql -q -c "CREATE VIEW wi_cheap AS SELECT id, title, pages FROM wi_book WHERE pages < 500"
$ psql -c "INSERT INTO wi_cheap (title, pages) VALUES ('Via view', 10)"
INSERT 0 1
$ psql -c "INSERT INTO wi_cheap (title, pages) VALUES ('Too long', 900)"
INSERT 0 1
$ psql -tA -F '|' -c "select (select count(*) from wi_cheap where title = 'Too long'), (select count(*) from wi_book where title = 'Too long')"
0|1
```

Both inserts succeeded. The first row satisfies the view's condition and is visible through it. The
second has 900 pages, which the view's WHERE excludes, so the row is in the table and not in the
view you inserted it through. The server reported INSERT 0 1 and then showed you nothing.

A view over one table with no grouping, no DISTINCT and no set operations is automatically
updatable, which is why no trigger and no rule were needed here. The clause that closes the hole is
WITH CHECK OPTION, which makes the view refuse a row it could not see, and [[views]] has it along
with the rules for which views qualify.

## What the plan says

An insert has a query plan, and running it with ANALYZE shows both halves.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) INSERT INTO wi_book (title, pages) SELECT 'bulk', g FROM generate_series(1,100) g"
                              QUERY PLAN
-----------------------------------------------------------------------
 Insert on wi_book (actual rows=0.00 loops=1)
   ->  Function Scan on generate_series g (actual rows=100.00 loops=1)
(2 rows)
$ psql -tA -c "select count(*) from wi_book"
107
```

The top node is the insert and the node under it is where the rows come from. The function scan
produced a hundred rows and the insert node reports zero, because rows out of an insert node means
rows returned to the client, and without RETURNING there are none. ANALYZE on a data modifying
statement runs it: the hundred rows are in the table, which is what the count says. Wrapping it in a
transaction and rolling back is the only way to explain an insert without performing it, and
[[explain-and-the-planner]] makes that a habit.

The mismatch error has a second form that only the query shape can produce.

```console runnable
$ psql -c "INSERT INTO wi_book (title, pages) SELECT 'short'" 2>&1 | head -3
ERROR:  INSERT has more target columns than expressions
LINE 1: INSERT INTO wi_book (title, pages) SELECT 'short'
                                    ^
$ psql -c "INSERT INTO wi_book (title) SELECT 'a', 2" 2>&1 | head -3
ERROR:  INSERT has more expressions than target columns
LINE 1: INSERT INTO wi_book (title) SELECT 'a', 2
                                                ^
```

Two columns named and one returned is more target columns than expressions. One named and two
returned is the message from the beginning of the lesson. Both are parse time errors with a caret,
and both are the error you get when somebody adds a column to the query in the middle of a sixty line
statement and does not count again.

## SQLite and MySQL

SQLite has no command tag. The count is a function, and so is the key it just made up.

```console runnable
$ rm -f ~/lab/wi.db
$ sqlite3 ~/lab/wi.db "create table t (id integer primary key, b text, c int default 7); insert into t (b) values ('one'); select changes(), last_insert_rowid();"
1|1
$ sqlite3 ~/lab/wi.db "insert into t (b) values ('two'), ('three'); select changes();"
2
$ sqlite3 ~/lab/wi.db "insert into t default values; select id, b, c from t;"
1|one|7
2|two|7
3|three|7
4||7
```

changes returns the rows the last statement changed and last_insert_rowid returns the rowid it
assigned, which for a table with an integer primary key is that key. Both are per connection, so a
script that opens a new connection to read them gets nothing useful. The multi row value list and
DEFAULT VALUES are both there and both spelled the same way.

What is not the same is the types.

```console runnable
$ sqlite3 ~/lab/wi.db "insert into t (b, c) values ('x', 'not a number'); select id, b, c, typeof(c) from t where b = 'x';"
5|x|not a number|text
$ sqlite3 ~/lab/wi.db "insert into t (b, c) values ('y', 'y', 1);"
Error: in prepare, 3 values for 2 columns
```

The column is declared int and it is holding the words not a number, as text, and SQLite is content.
A declared type in SQLite is an affinity: a value that can be converted is converted, and a value
that cannot is stored as it came. The statement PostgreSQL refused with a caret is a row here.
[[other-engines]] has what a strict table does about it, which is the one way to get the refusal.
The value count is still checked, and the message counts columns rather than pointing at one.

MySQL keeps the counts in functions too, and reports them for the connection.

```console runnable
$ mysql learner -e "drop table if exists wi_m;"
$ mysql learner -e "create table wi_m (id int auto_increment primary key, b text, c int default 7);"
$ mysql learner -e "insert into wi_m (b) values ('one'); select row_count(), last_insert_id();"
row_count()	last_insert_id()
1	1
$ mysql learner -e "insert into wi_m (b) values ('two'),('three'); select row_count(), last_insert_id();"
row_count()	last_insert_id()
2	2
```

row_count and last_insert_id are the pair, and the second one is worth reading twice: three rows are
in the table and last_insert_id is 2, because for a multi row insert it returns the first id of the
batch, not the last. Code that inserts a batch and then reads one id back gets the first row of it.

The type handling has a third answer, different from both of the others.

```console runnable
$ mysql learner -e "insert into wi_m (b, c) values ('x', 'y');" 2>&1 | head -2
ERROR 1366 (HY000) at line 1: Incorrect integer value: 'y' for column 'c' at row 1
$ mysql learner -e "insert ignore into wi_m (b, c) values ('x', 'y'); show warnings;" 2>&1 | head -4
Level	Code	Message
Warning	1366	Incorrect integer value: 'y' for column 'c' at row 1
$ mysql learner -N -B -e "select id, b, c from wi_m order by id;"
1	one	7
2	two	7
3	three	7
4	x	0
$ mysql learner -e "drop table if exists wi_m;"
```

In its default strict mode MySQL refuses the row with error 1366, which is the behaviour you want.
INSERT IGNORE turns the error into a warning, and the row goes in with a zero where the word was.
Nothing in the output of the insert says so: the warning is there for one statement if you ask for
it, and the row is there forever either way. IGNORE also swallows duplicate key errors and not null
violations the same way, which makes it the single most dangerous word in this lesson.
[[other-engines]] lists what each engine does with a value it cannot store, and the three answers
here are refuse, keep it as text, and keep a zero.

## Putting it away

```console runnable
$ psql -q -c "DROP VIEW wi_cheap"
$ psql -q -c "DROP TABLE wi_book, wi_dst, wi_src, wi_t"
$ rm -f ~/lab/wi.db
```

Three sentences carry this lesson. A statement is all or nothing, so the bad value in one row of a
thousand leaves the table exactly as it was. A column you do not name is not empty, it is whatever
the table says it should be, and that includes a sequence that moves whether or not the row survives.
And the count the server gives you back is the only report you get, so a script that does not read
it cannot tell a successful load from a successful nothing.

```quiz
id: wi-tag
question: "An insert of one row answers with INSERT 0 1. What is the 0?"
options:
  - text: "The object id of the inserted row, which is 0 because user tables have not had object ids since PostgreSQL 12"
    correct: true
  - text: "The number of rows the statement skipped because of a conflict"
    correct: false
  - text: "The number of rows updated, as against the 1 row inserted"
    correct: false
  - text: "An error code, where 0 means no error"
    correct: false
explain: "The command tag for INSERT is the word, then an object id, then the row count. The object id was only ever filled in when exactly one row went into a table created WITH OIDS, and that option was removed in PostgreSQL 12, so the field is now always 0. The number you want is the second one."
```

```quiz
id: wi-short
question: "A table has four columns and you give a positional value list with two values. What happens?"
options:
  - text: "The two values fill the first two columns and the other two take their defaults, or null"
    correct: true
  - text: "The statement is refused, because a positional list must cover every column"
    correct: false
  - text: "The two values fill the last two columns, since the list is right aligned"
    correct: false
  - text: "The statement is refused unless the missing columns have defaults"
    correct: false
explain: "A short value list is legal and fills from the left. Columns past the end of the list behave exactly as if they had been left out of a column list, which means their default, or null when there is no default. A list longer than the table is the error, not a list shorter than it."
```

```quiz
id: wi-middle
question: "You want to insert a row where the third of five columns takes its default, writing no column list. What do you write in the third position?"
options:
  - text: "The keyword DEFAULT"
    correct: true
  - text: "null, which the server then replaces with the default"
    correct: false
  - text: "An empty pair of commas, which the parser reads as a gap"
    correct: false
  - text: "Nothing, since you cannot skip a column in a positional list"
    correct: false
explain: "DEFAULT is a value you may write wherever a value goes, and it means the default of the column in that position. Writing null means null, which is a different thing and is what you get for a column with no default. DEFAULT VALUES is the form for a row where every column takes its default."
```

```quiz
id: wi-allornothing
question: "A single INSERT with a thousand value rows has one row whose third value will not convert to the column's type. How many rows end up in the table?"
options:
  - text: "None, because the statement failed and a failed statement rolls back"
    correct: true
  - text: "999, with the bad row skipped and a warning"
    correct: false
  - text: "The rows before the bad one, since it stops where the error is"
    correct: false
  - text: "All thousand, with the bad value stored as null"
    correct: false
explain: "One statement is one unit of work. Outside an explicit transaction it gets a transaction of its own, and the failure rolls that transaction back, so the 999 good rows are gone with the bad one. This is why loaders that must report bad rows individually insert one row per statement, and why a loader that can reject the whole file does not."
```

```quiz
id: wi-zero
question: "INSERT INTO t SELECT ... runs with no error and the tag says INSERT 0 0. What happened?"
options:
  - text: "The query matched no rows, so the statement succeeded and inserted nothing"
    correct: true
  - text: "The rows were inserted but the count is only reported with RETURNING"
    correct: false
  - text: "The statement was blocked by a constraint that silently discards rows"
    correct: false
  - text: "The target table is a view, so the count is always 0"
    correct: false
explain: "An insert from a query that matches nothing is a success with nothing in it. Nothing about the exit status or the error output distinguishes it from a load that worked, which is why the count matters: psql has it as ROW_COUNT and every driver has it as affected rows."
```

```quiz
id: wi-identity
question: "A column is declared int GENERATED ALWAYS AS IDENTITY. You name it in the column list and give it 5. What does PostgreSQL do?"
options:
  - text: "Refuses the statement, and hints that OVERRIDING SYSTEM VALUE would allow it"
    correct: true
  - text: "Accepts the 5 and advances the sequence past it"
    correct: false
  - text: "Ignores the 5 and uses the next sequence value"
    correct: false
  - text: "Refuses the statement, with no way to override short of altering the column"
    correct: false
explain: "GENERATED ALWAYS means your value is refused by default, and the HINT names the clause that overrides it. A generated column gets the same first line with no hint, because a stored generated column has no override: its value is its expression. GENERATED BY DEFAULT AS IDENTITY is the variant that takes your value without the clause."
```

```quiz
id: wi-sequence
question: "Two rows are in a table with an identity column, and one insert has failed on a not null violation. What does last_value on the sequence say?"
options:
  - text: "3, because the default was evaluated before the row was checked and a sequence does not roll back"
    correct: true
  - text: "2, because the failed statement rolled the sequence back with the row"
    correct: false
  - text: "2, because the sequence is only advanced once the row is written"
    correct: false
  - text: "3, but the next insert will reuse the gap"
    correct: false
explain: "The identity default is a nextval, evaluated while the row is being built, before any constraint is checked. Rolling it back would mean holding a lock on the sequence for the length of the transaction, so sequences are deliberately non transactional. Gaps in an identity column are normal and nothing reuses them."
```

```quiz
id: wi-view
question: "You insert into an automatically updatable view and the row does not satisfy the view's WHERE clause. What happens?"
options:
  - text: "The row is inserted into the base table and is not visible through the view"
    correct: true
  - text: "The row is refused, because a view only accepts rows it could show"
    correct: false
  - text: "The row is inserted and the view's condition is ignored from then on"
    correct: false
  - text: "The statement succeeds and inserts nothing, with a count of 0"
    correct: false
explain: "An insert through a view is rewritten into an insert on the base table, and the view's condition takes no part in it. The tag says one row, and the row is gone from the view you used. WITH CHECK OPTION on the view is what makes it refuse such a row instead."
```

```quiz
id: wi-ignore
question: "MySQL in its default strict mode refuses a bad integer with error 1366. What does INSERT IGNORE do with the same statement?"
options:
  - text: "Inserts the row with a zero in that column and demotes the error to a warning"
    correct: true
  - text: "Skips the bad row and inserts the rest of the value list"
    correct: false
  - text: "Inserts the row with null in that column"
    correct: false
  - text: "Behaves identically, since IGNORE only affects duplicate keys"
    correct: false
explain: "IGNORE turns a whole class of errors into warnings, and a value that will not convert becomes the zero of the column's type. The warning is only visible for one statement, and nothing in the insert's own output mentions it. Duplicate keys and not null violations are swallowed the same way, which is why the word belongs nowhere near a load you care about."
```

```mistakes
- mistake: "Writing a positional INSERT into a table somebody else maintains"
  fix: "The statement is correct until a column is added in the middle, and then it either fails or quietly puts values in the wrong columns. Name the columns. The only positional inserts worth writing are the ones demonstrating what the column list does."
- mistake: "Sending a thousand rows as a thousand statements"
  fix: "One INSERT with a thousand value rows is one parse, one transaction and one round trip. Over a network the difference is two orders of magnitude. For anything bigger than that, COPY is the statement that exists for the job."
- mistake: "Expecting the good rows of a failed multi row insert to be there"
  fix: "A statement is all or nothing, so one bad value out of a thousand leaves an empty table and an error that names the value but not the row. Validate the batch before sending it, or insert row by row if you must report each failure."
- mistake: "Checking only for an error after an insert from a query"
  fix: "A query that matches nothing inserts nothing and reports success. Read the row count, as ROW_COUNT in psql or as the driver's affected rows, and decide whether zero is acceptable."
- mistake: "Writing null where you mean the default"
  fix: "null is a value and the server stores it. DEFAULT is the keyword that asks for the column's default, and DEFAULT VALUES is the form for a row where every column takes its own. A not null column with a default will refuse your null and accept DEFAULT."
- mistake: "Supplying identity values with OVERRIDING SYSTEM VALUE and stopping there"
  fix: "The sequence knows nothing about the values you supplied, so the next ordinary insert collides with one of them, hours later, in code that did nothing wrong. Run setval to the maximum id as the last step of any load that brought its own keys."
- mistake: "Treating gaps in an identity column as corruption"
  fix: "Every failed insert, every rolled back transaction and every cached block of sequence values leaves a gap, because the default is evaluated before the row is checked and sequences do not roll back. An identity column is unique, not consecutive. Row numbers come from a window function over an ordering you choose."
- mistake: "Relying on a view's WHERE clause to validate inserts"
  fix: "An insert through an automatically updatable view reaches the base table whatever the view's condition says, and the row vanishes from the view that accepted it. Add WITH CHECK OPTION to the view, or put the rule in a constraint where it belongs."
- mistake: "Running EXPLAIN ANALYZE on an insert to see what it would cost"
  fix: "ANALYZE runs the statement, so the rows are in the table when you are done reading the plan. Wrap it in BEGIN and ROLLBACK, or use plain EXPLAIN, which plans without executing."
- mistake: "Carrying INSERT IGNORE over from MySQL habits"
  fix: "It converts the values it cannot store, swallows duplicate keys and not null violations, and says nothing in the insert's output. PostgreSQL has no equivalent and does not want one: the deliberate forms are ON CONFLICT DO NOTHING for duplicates, which is in this module, and a constraint for everything else."
```

## Practice

```task
id: xi-tags
title: "Three statements and three counts"
goal: |
  Work in `/home/learner/lab/writing/insert/tags`. The table `xi_log (id int, note text, level int
  DEFAULT 1)` already exists and is empty.

  Put rows in it three times, reading the command tag each time, and record what the server said in
  four files:

  1. `one.txt`: the tag from inserting one row, id 1 and note `start`, without naming level.
  2. `many.txt`: the tag from inserting three rows in one statement, ids 2, 3 and 4, with levels 2,
     2 and 3.
  3. `none.txt`: the tag from an insert whose query returns no rows, for instance one selecting the
     literals 5 and `never` with a WHERE clause that is false.
  4. `rows.txt`: one line, `count|level1`, the total rows in the table and how many of them have
     level 1.
folder: /home/learner/lab/writing/insert/tags
setup: |
  mkdir -p /home/learner/lab/writing/insert/tags
  rm -f /home/learner/lab/writing/insert/tags/*.txt
  psql -q -c "DROP TABLE IF EXISTS xi_log CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xi_log (id int, note text, level int DEFAULT 1)" 2>/dev/null
hints:
  - "Without the quiet flag psql prints the tag on standard output, so a plain redirect captures it."
  - "The second number of the tag is the row count, and the first is always zero."
  - "count(*) filter (where level = 1) gives the second number on the same line as the total."
checks:
  - name: "One row, one count"
    run: cd /home/learner/lab/writing/insert/tags && test -s one.txt && cat one.txt
    expect: "INSERT 0 1"
  - name: "Three rows, one statement"
    run: cd /home/learner/lab/writing/insert/tags && test -s many.txt && cat many.txt
    expect: "INSERT 0 3"
  - name: "A success with nothing in it"
    run: cd /home/learner/lab/writing/insert/tags && test -s none.txt && cat none.txt
    expect: "INSERT 0 0"
  - name: "Four rows, one of them defaulted"
    run: cd /home/learner/lab/writing/insert/tags && test -s rows.txt && cat rows.txt
    expect: "4|1"
solution: |
  cd /home/learner/lab/writing/insert/tags
  psql -c "INSERT INTO xi_log (id, note) VALUES (1, 'start')" > one.txt
  psql -c "INSERT INTO xi_log (id, note, level) VALUES (2, 'a', 2), (3, 'b', 2), (4, 'c', 3)" > many.txt
  psql -c "INSERT INTO xi_log (id, note) SELECT 5, 'never' WHERE false" > none.txt
  psql -tA -F '|' -c "select count(*), count(*) filter (where level = 1) from xi_log" > rows.txt
```

```task
id: xi-owned
title: "The columns that are not yours"
goal: |
  Work in `/home/learner/lab/writing/insert/owned`. The table `xi_item` already exists with an
  identity column `id`, a not null `name`, a `qty` defaulting to 1 and a stored generated column
  `total` equal to qty times 10. One row is in it already, a widget with qty 3.

  Try to fill the two columns the server owns, then force one of them, and record four files:

  1. `ident.txt`: the first three lines of the error from inserting `forced` with id 9.
  2. `gen.txt`: the first two lines of the error from inserting `bad` with total 1.
  3. `forced.txt`: the tag from the insert that does put id 9 in, overriding the identity.
  4. `rows.txt`: `id|name|qty|total` for every row, ordered by id.
folder: /home/learner/lab/writing/insert/owned
setup: |
  mkdir -p /home/learner/lab/writing/insert/owned
  rm -f /home/learner/lab/writing/insert/owned/*.txt
  psql -q -c "DROP TABLE IF EXISTS xi_item CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xi_item (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, name text NOT NULL, qty int DEFAULT 1, total int GENERATED ALWAYS AS (qty * 10) STORED)" 2>/dev/null
  psql -q -c "INSERT INTO xi_item (name, qty) VALUES ('widget', 3)" 2>/dev/null
hints:
  - "Redirect with 2>&1 and pipe through head to keep the first lines of an error."
  - "The hint line of the first error is the clause the third file needs."
  - "The clause goes between the column list and the word VALUES."
checks:
  - name: "The identity is refused, with a way out"
    run: cd /home/learner/lab/writing/insert/owned && test -s ident.txt && cat ident.txt
    expect: |
      ERROR:  cannot insert a non-DEFAULT value into column "id"
      DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
      HINT:  Use OVERRIDING SYSTEM VALUE to override.
  - name: "The generated column is refused, with none"
    run: cd /home/learner/lab/writing/insert/owned && test -s gen.txt && cat gen.txt
    expect: |
      ERROR:  cannot insert a non-DEFAULT value into column "total"
      DETAIL:  Column "total" is a generated column.
  - name: "The override goes in"
    run: cd /home/learner/lab/writing/insert/owned && test -s forced.txt && cat forced.txt
    expect: "INSERT 0 1"
  - name: "Two rows, both totals computed"
    run: cd /home/learner/lab/writing/insert/owned && test -s rows.txt && cat rows.txt
    expect: |
      1|widget|3|30
      9|forced|1|10
solution: |
  cd /home/learner/lab/writing/insert/owned
  psql -c "INSERT INTO xi_item (id, name) VALUES (9, 'forced')" 2>&1 | head -3 > ident.txt
  psql -c "INSERT INTO xi_item (name, total) VALUES ('bad', 1)" 2>&1 | head -2 > gen.txt
  psql -c "INSERT INTO xi_item (id, name) OVERRIDING SYSTEM VALUE VALUES (9, 'forced')" > forced.txt
  psql -tA -F '|' -c "select id, name, qty, total from xi_item order by id" > rows.txt
```

```task
id: xi-query
title: "Copied rows, and one bad value"
goal: |
  Work in `/home/learner/lab/writing/insert/query`. The table `xi_src (id, label, score)` already
  exists with ten rows, scored 10 to 100, and `xi_dst` has the same three columns and no rows.

  Copy rows between them with a query, then try a value list with one bad value in it, and record
  four files:

  1. `copy.txt`: the tag from copying every source row with a score above 60.
  2. `empty.txt`: the tag from copying every source row with a score above 1000.
  3. `bad.txt`: the first line of the error from a three row value list with ids 11, 12 and 13 where
     the score of the middle row is the word `x`.
  4. `after.txt`: one line, `count|min|max`, over the ids in `xi_dst`, which shows what the failed
     statement left behind.
folder: /home/learner/lab/writing/insert/query
setup: |
  mkdir -p /home/learner/lab/writing/insert/query
  rm -f /home/learner/lab/writing/insert/query/*.txt
  psql -q -c "DROP TABLE IF EXISTS xi_dst, xi_src CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xi_src (id int, label text, score int)" 2>/dev/null
  psql -q -c "INSERT INTO xi_src SELECT g, 'row ' || g, g * 10 FROM generate_series(1,10) g" 2>/dev/null
  psql -q -c "CREATE TABLE xi_dst (id int, label text, score int)" 2>/dev/null
hints:
  - "The query form has no VALUES keyword and no parentheses around the SELECT."
  - "A query that matches nothing is not an error, and the tag says so."
  - "Three scalar aggregates in one select give you the last line."
checks:
  - name: "Four rows copied"
    run: cd /home/learner/lab/writing/insert/query && test -s copy.txt && cat copy.txt
    expect: "INSERT 0 4"
  - name: "Nothing matched, nothing inserted"
    run: cd /home/learner/lab/writing/insert/query && test -s empty.txt && cat empty.txt
    expect: "INSERT 0 0"
  - name: "The bad value names itself"
    run: cd /home/learner/lab/writing/insert/query && test -s bad.txt && cat bad.txt
    expect: 'ERROR:  invalid input syntax for type integer: "x"'
  - name: "The good rows of the failed statement are gone too"
    run: cd /home/learner/lab/writing/insert/query && test -s after.txt && cat after.txt
    expect: "4|7|10"
solution: |
  cd /home/learner/lab/writing/insert/query
  psql -c "INSERT INTO xi_dst (id, label, score) SELECT id, label, score FROM xi_src WHERE score > 60" > copy.txt
  psql -c "INSERT INTO xi_dst (id, label, score) SELECT id, label, score FROM xi_src WHERE score > 1000" > empty.txt
  psql -c "INSERT INTO xi_dst (id, label, score) VALUES (11, 'k', 1), (12, 'l', 'x'), (13, 'm', 3)" 2>&1 | head -1 > bad.txt
  psql -tA -F '|' -c "select count(*), min(id), max(id) from xi_dst" > after.txt
```
