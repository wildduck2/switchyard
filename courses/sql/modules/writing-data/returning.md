---
id: returning
title: "RETURNING"
summary: "The clause that makes a write answer with rows instead of a count, the generated key it hands back, the before and after of an update in one statement, and the data modifying CTE that moves rows from one table to another."
minutes: 34
objectives:
  - Add RETURNING to an insert, an update and a delete, and read the rows and the tag
  - Take a generated identity key back without a second query
  - Return expressions and aliases, and say why there is no ORDER BY
  - Use the OLD and NEW rows of an update, and name what each is for an insert and a delete
  - Wrap a write in a CTE and feed its rows to another write
  - Explain the snapshot a data modifying CTE sees
  - Read what an upsert and a MERGE return, including the action of each row
  - Capture a returned value into a psql variable, and compare the two other engines
sources:
  - title: "PostgreSQL INSERT"
    url: https://www.postgresql.org/docs/18/sql-insert.html
  - title: "PostgreSQL WITH queries"
    url: https://www.postgresql.org/docs/18/queries-with.html
resources:
  - title: "PostgreSQL UPDATE"
    url: https://www.postgresql.org/docs/18/sql-update.html
    kind: reference
  - title: "PostgreSQL DELETE"
    url: https://www.postgresql.org/docs/18/sql-delete.html
    kind: reference
  - title: "SQLite RETURNING"
    url: https://www.sqlite.org/lang_returning.html
    kind: reference
---

The last lesson ended with a complaint: the server tells you how many rows it wrote and nothing else,
so the key it generated for your row is a second query away, and by the time you run it somebody else
has inserted another row. RETURNING is the answer, and it is the single clause that most changes how
application code talks to PostgreSQL. It turns a write into a query: the statement does its work and
hands back the rows it wrote, as they are now stored, in the same round trip.

This lesson puts it on all three writing statements, reads the rows back in the aligned and the
unaligned form, returns expressions over them, takes the old and the new version of an updated row in
one statement, feeds the rows of a delete into an insert without them ever reaching the client, and
ends on what SQLite and MySQL do with the same requests. Two of the things here are new enough that
an older server will refuse them, and the lesson says which.

## The clause that turns a write into a query

A table with an identity key, and an insert that asks for it.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wr_book CASCADE"
$ psql -q -c "CREATE TABLE wr_book (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, title text NOT NULL, pages int DEFAULT 0, words int GENERATED ALWAYS AS (pages * 250) STORED)"
$ psql -c "INSERT INTO wr_book (title, pages) VALUES ('Dune', 412) RETURNING id"
 id
----
  1
(1 row)

INSERT 0 1
```

The statement printed a result set and then the command tag. That is the whole feature: RETURNING
takes a select list, the same kind of list a SELECT takes, and evaluates it over every row the
statement wrote. The 1 is the identity value the server generated, read out of the row it just
stored, with no second statement and no guessing.

Without it, getting that key means asking the sequence what it last handed out, which is a different
question with a different answer: currval is per session and lastval is the last sequence touched by
anything in your session, including a trigger you did not write. RETURNING asks the row.

## Everything, or an expression

The select list can be the star, or columns, or anything you can compute from them.

```console runnable
$ psql -c "INSERT INTO wr_book (title, pages) VALUES ('Emma', 300) RETURNING *"
 id | title | pages | words
----+-------+-------+-------
  2 | Emma  |   300 | 75000
(1 row)

INSERT 0 1
$ psql -tA -F '|' -c "INSERT INTO wr_book (title, pages) VALUES ('Ilium', 700) RETURNING id, words"
3|175000
INSERT 0 1
```

The star returns the stored row, which includes the generated column: words is pages times 250 and
the server worked it out while writing. The second statement is the same thing in the unaligned
form, which is what a shell script wants, and the tag still follows on its own line. Quiet mode
suppresses that tag, and the two together are how a script gets nothing but the values it asked for.

An expression is allowed anywhere a column is, with an alias to name it.

```console runnable
$ psql -c "INSERT INTO wr_book (title, pages) VALUES ('Long', 900) RETURNING id AS new_id, pages * 2 AS double_pages, upper(title) AS shout"
 new_id | double_pages | shout
--------+--------------+-------
      4 |         1800 | LONG
(1 row)

INSERT 0 1
```

Columns in RETURNING refer to the row as written, which matters for every column the server filled
in: defaults, identity values, generated columns and anything a BEFORE trigger changed. That last one
is a section of its own further down.

## One row per row written

A multi row insert returns one row for each row it wrote, in the order it wrote them.

```console runnable
$ psql -c "INSERT INTO wr_book (title, pages) VALUES ('A', 1), ('B', 2), ('C', 3) RETURNING id, title"
 id | title
----+-------
  5 | A
  6 | B
  7 | C
(3 rows)

INSERT 0 3
$ psql -c "INSERT INTO wr_book (title) SELECT 'none' WHERE false RETURNING id"
 id
----
(0 rows)

INSERT 0 0
```

Three rows written, three rows returned, three identity values in one round trip. That is the
bulk insert from the last lesson with the keys of every row attached, and it replaces the loop that
inserts one row at a time because it needs each key.

The second statement is the empty case. The query matched nothing, so nothing was written and nothing
is returned, and the result set is empty rather than absent. A driver reading rows from this
statement gets an empty list, not an error, which is the same silence the last lesson warned about
with a count of zero.

## What an update returns

On an update, RETURNING sees the row after the update.

```console runnable
$ psql -c "UPDATE wr_book SET pages = pages + 10 WHERE title = 'Dune' RETURNING id, pages, words"
 id | pages | words
----+-------+--------
  1 |   422 | 105500
(1 row)

UPDATE 1
```

Pages went from 412 to 422, and the generated column was recomputed before the row was handed back.
One statement answered both what did you change and what is it now, which an application would
otherwise ask with an update followed by a select, with another session free to change the row in
between.

## The old row, which is new in this version

What an update will not tell you that way is what the value used to be. PostgreSQL 18 added the
syntax that will.

```console runnable
$ psql -c "UPDATE wr_book SET pages = pages + 10 WHERE title = 'Dune' RETURNING WITH (OLD AS o, NEW AS n) o.pages AS was, n.pages AS became, n.words - o.words AS more"
 was | became | more
-----+--------+------
 422 |    432 | 2500
(1 row)

UPDATE 1
```

Both versions of the row are available, under the names the WITH clause gives them, and an
expression may read from either or both. The difference of the generated column is a number that did
not exist anywhere before this statement ran: it is the change the statement made, computed from two
versions of one row, returned once.

The aliases are optional. OLD and NEW are visible without them.

```console runnable
$ psql -c "UPDATE wr_book SET pages = pages + 1 WHERE title = 'Dune' RETURNING old.pages, new.pages" 2>&1 | head -4
 pages | pages
-------+-------
   432 |   433
(1 row)
```

Two columns, both called pages, which is legal and unhelpful. The WITH form exists for two reasons:
to give them readable names, and because a table or an alias in your statement may already be called
old or new, in which case the bare names mean that table and the WITH clause is the only way to ask
for the row versions. On PostgreSQL 17 and earlier neither form parses, and the way to get the old
value is to read it in a CTE before the update, which costs a second lookup and a second snapshot.

An update that matches nothing returns nothing, and says so twice.

```console runnable
$ psql -c "UPDATE wr_book SET pages = 1 WHERE title = 'Nothing' RETURNING id"
 id
----
(0 rows)

UPDATE 0
```

No rows in the result set and a zero in the tag. For code that has to know whether the row it meant
to change was there, this is the test, and it is cheaper and more reliable than selecting first and
updating after.

## The half that is missing

An insert has no old row and a delete has no new one. Both are allowed to ask.

```console runnable
$ psql -c "INSERT INTO wr_book (title, pages) VALUES ('New', 5) RETURNING WITH (OLD AS o) o.id AS old_id, id AS new_id"
 old_id | new_id
--------+--------
        |      8
(1 row)

INSERT 0 1
$ psql -c "DELETE FROM wr_book WHERE title = 'C' RETURNING WITH (OLD AS o, NEW AS n) o.title AS gone, n.title AS left_behind"
 gone | left_behind
------+-------------
 C    |
(1 row)

DELETE 1
```

The old id of an inserted row is null and the new title of a deleted row is null. Nothing is refused,
because the point of allowing it is the upsert and the MERGE later in this lesson, where one
statement writes some rows that have an old version and some that do not, and the nulls are how you
tell them apart.

## What a delete returns

A delete returns the rows as they were, which is the only chance you get to look at them.

```console runnable
$ psql -c "DELETE FROM wr_book WHERE title IN ('A', 'B') RETURNING id, title"
 id | title
----+-------
  5 | A
  6 | B
(2 rows)

DELETE 2
```

Two rows deleted and both handed back. Without the clause those rows are gone and unrecoverable
short of a backup, so a delete that cannot be rerun is a delete worth returning: log what it took,
or write it somewhere else, which is the CTE two sections down.

## Where RETURNING cannot go

It is a clause of the three writing statements and nothing else.

```console runnable
$ psql -c "SELECT id FROM wr_book RETURNING id" 2>&1 | head -3
ERROR:  syntax error at or near "RETURNING"
LINE 1: SELECT id FROM wr_book RETURNING id
                               ^
$ psql -c "INSERT INTO wr_book (title, pages) VALUES ('Order', 1), ('Order', 2) RETURNING id ORDER BY id" 2>&1 | head -3
ERROR:  syntax error at or near "ORDER"
LINE 1: ...s) VALUES ('Order', 1), ('Order', 2) RETURNING id ORDER BY i...
                                                             ^
```

A SELECT already returns rows, so the clause has nothing to add and the parser says so. The second
error is the one people hit: there is no ORDER BY, no LIMIT and no grouping in a RETURNING clause.
It is a select list, not a query, and the rows come out in whatever order the statement wrote them,
which for an update is the order it found them in the plan.

The fix is to make it a query, by putting the write in a CTE.

```console runnable
$ psql -c "WITH ins AS (INSERT INTO wr_book (title, pages) VALUES ('Cte', 1) RETURNING id, title) SELECT id, title FROM ins"
 id | title
----+-------
  9 | Cte
(1 row)
```

A statement with RETURNING can be a WITH clause, and the rows it returns are a table the outer query
reads. Everything a query can do to a table it can do to those rows: order them, filter them, join
them, aggregate them, and the outer query can be another write.

## A write inside a query

This is the pattern the clause is really for. Two tables, and a delete whose rows become an insert.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wr_arch, wr_live CASCADE"
$ psql -q -c "CREATE TABLE wr_live (id int PRIMARY KEY, label text, done boolean DEFAULT false)"
$ psql -q -c "CREATE TABLE wr_arch (id int PRIMARY KEY, label text)"
$ psql -q -c "INSERT INTO wr_live SELECT g, 'row ' || g, g % 2 = 0 FROM generate_series(1,6) g"
$ psql -c "WITH moved AS (DELETE FROM wr_live WHERE done RETURNING id, label) INSERT INTO wr_arch (id, label) SELECT id, label FROM moved"
INSERT 0 3
$ psql -tA -F '|' -c "select (select count(*) from wr_live), (select count(*) from wr_arch)"
3|3
```

Three rows left one table and arrived in the other, in one statement, in one transaction, and the
rows never left the server. The tag is the outer statement's, so it reports the insert. This is the
archive move, the queue claim and the retry sweep, all of which are the same shape: delete some rows,
and write them somewhere based on what they were.

The outer query does not have to be a write.

```console runnable
$ psql -c "WITH gone AS (DELETE FROM wr_live WHERE id = 1 RETURNING *) SELECT id, label, done FROM gone"
 id | label | done
----+-------+------
  1 | row 1 | f
(1 row)
$ psql -tA -F '|' -c "WITH ins AS (INSERT INTO wr_arch (id, label) VALUES (99, 'nine') RETURNING id) SELECT count(*) FROM ins"
1
```

The first is a delete whose rows are reported as a result set with a chosen column order. The second
counts what it inserted, which is the one way to get a number out of a write that is computed rather
than reported: the count comes from the rows, not from the tag.

Both of those statements are a SELECT that writes, which is a sentence worth distrusting. The write
happens whether or not the outer query reads the CTE.

```console runnable
$ psql -q -c "CREATE TABLE IF NOT EXISTS wr_cte (id int)"
$ psql -q -c "INSERT INTO wr_cte SELECT g FROM generate_series(1,5) g"
$ psql -c "WITH ins AS (INSERT INTO wr_cte VALUES (99) RETURNING id) SELECT 1 AS ignored"
 ignored
---------
       1
(1 row)
$ psql -tA -F '|' -c "select count(*), max(id) from wr_cte"
6|99
```

The outer query never mentioned the CTE and the row went in anyway. A data modifying CTE is executed
exactly once, for its effect, whatever the outer query does with its rows, which is unlike an
ordinary CTE: a plain WITH clause nobody selects from may not be executed at all.

## The snapshot a write inside a query sees

The other half of that rule is what the rest of the statement can see.

```console runnable
$ psql -c "WITH d AS (DELETE FROM wr_cte WHERE id = 1 RETURNING id) SELECT count(*) AS still_there FROM wr_cte"
 still_there
-------------
           6
(1 row)
$ psql -tA -c "select count(*) from wr_cte"
5
```

The delete removed a row and the count in the same statement says the row is still there. Five rows
before, five rows counted, four rows afterwards. Every part of one statement sees the same snapshot,
taken before the statement ran, so the outer query is reading the table as it was and the delete is
not in it. The only part of the statement that can see what the delete did is the delete's own
RETURNING rows.

This is the trap in the pattern. A statement that deletes rows in a CTE and then counts the table,
or updates in a CTE and then reads the updated column, is reading the past, and it will do it
consistently and without complaint. [[isolation-levels]] is where the snapshot rule comes from and
[[mvcc-and-vacuum]] is how one table holds two versions of a row at once. Two sibling CTEs that
write to the same row are worse: they do not see each other either, and the result depends on which
one wrote last.

## Upsert and merge

An upsert writes some rows and updates others, and RETURNING tells you which rows it touched at all.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wr_u CASCADE"
$ psql -q -c "CREATE TABLE wr_u (id int PRIMARY KEY, n int)"
$ psql -q -c "INSERT INTO wr_u VALUES (1, 1)"
$ psql -c "INSERT INTO wr_u VALUES (1, 5), (2, 5) ON CONFLICT (id) DO NOTHING RETURNING id, n"
 id | n
----+---
  2 | 5
(1 row)

INSERT 0 1
$ psql -c "INSERT INTO wr_u VALUES (1, 9) ON CONFLICT (id) DO UPDATE SET n = EXCLUDED.n RETURNING id, n"
 id | n
----+---
  1 | 9
(1 row)

INSERT 0 1
```

Two rows were offered and one was written, so one row comes back and the tag says one. DO NOTHING
returns nothing for the row it skipped, which makes RETURNING the only way to find out which rows of
a batch were new: the tag counts the rows written, and the returned keys name them. DO UPDATE
returns the row it updated, with the new value in it. The upsert itself is a lesson later in this
module.

MERGE goes further, because it has more than one thing it might have done.

```console runnable
$ psql -c "MERGE INTO wr_u t USING (VALUES (1, 100), (3, 100)) v(id, n) ON t.id = v.id WHEN MATCHED THEN UPDATE SET n = v.n WHEN NOT MATCHED THEN INSERT (id, n) VALUES (v.id, v.n) RETURNING merge_action(), t.id, t.n"
 merge_action | id |  n
--------------+----+-----
 UPDATE       |  1 | 100
 INSERT       |  3 | 100
(2 rows)

MERGE 2
$ psql -c "INSERT INTO wr_u VALUES (1, 500) ON CONFLICT (id) DO UPDATE SET n = EXCLUDED.n RETURNING WITH (OLD AS o, NEW AS n) o.n AS before_row, n.n AS after_row"
 before_row | after_row
------------+-----------
        100 |       500
(1 row)

INSERT 0 1
```

merge_action is a function that only exists inside a MERGE, and it names what happened to each
returned row: UPDATE, INSERT or DELETE. One statement, two kinds of work, one result set that says
which was which, and a tag that counts both.

The second statement is the two halves put together: an upsert with the old and the new row. The row
existed with 100 in it, the upsert found the conflict and updated it to 500, and both numbers come
back. For a row the upsert inserts instead, the old columns would be null, which is how one result
set distinguishes the rows that were new from the rows that were already there.

## After the trigger, not before

RETURNING hands back the row as stored, which means a BEFORE trigger has already had it.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wr_tr CASCADE"
$ psql -q -c "CREATE TABLE wr_tr (id int, label text)"
$ psql -q -c "CREATE OR REPLACE FUNCTION wr_fix() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN NEW.label := upper(NEW.label); RETURN NEW; END'"
$ psql -q -c "CREATE TRIGGER wr_fix_t BEFORE INSERT ON wr_tr FOR EACH ROW EXECUTE FUNCTION wr_fix()"
$ psql -c "INSERT INTO wr_tr VALUES (1, 'quiet') RETURNING id, label"
 id | label
----+-------
  1 | QUIET
(1 row)

INSERT 0 1
```

The statement inserted a lowercase word and the clause returned an uppercase one, because the trigger
rewrote the row on its way in and RETURNING reports what was written rather than what was sent. An
AFTER trigger cannot change the row, so it cannot change what comes back. [[triggers]] is the whole
story, including what happens when the BEFORE trigger returns null and the row is not written at all,
in which case RETURNING has nothing to return for it.

## Keeping the value

In psql the returned value can go into a variable, which needs the statement in a file because the
command that does it is a backslash command.

```console runnable
$ printf '%s\n' "INSERT INTO wr_tr VALUES (2, 'second') RETURNING id AS newid \gset" "\echo :newid" > ~/lab/wr-gset.sql
$ cat ~/lab/wr-gset.sql
INSERT INTO wr_tr VALUES (2, 'second') RETURNING id AS newid \gset
\echo :newid
$ psql -q -f ~/lab/wr-gset.sql
2
```

The gset command runs the statement and assigns each returned column to a variable named after it,
so a one row RETURNING becomes variables the rest of the script can use. It replaces the statement's
own output, which is why nothing was printed before the echo. [[psql-in-depth]] has the rest of the
family, including the form that sends a statement and writes its output to a file.

From application code none of this is needed: a driver executing an insert with RETURNING gets a
result set and reads the column, which is what every ORM does to fill in the identity field of the
object you just saved. [[from-application-code]] has the shapes that go wrong, starting with the one
that sends the insert and the select separately.

## SQLite and MySQL

SQLite has RETURNING on all three statements, and has had it since 2021.

```console runnable
$ rm -f ~/lab/wr.db
$ sqlite3 ~/lab/wr.db "create table t (id integer primary key, b text); insert into t (b) values ('one') returning id, b;"
1|one
$ sqlite3 ~/lab/wr.db "insert into t (b) values ('two'), ('three') returning id;"
2
3
$ sqlite3 ~/lab/wr.db "update t set b = 'ONE' where id = 1 returning id, b;"
1|ONE
$ sqlite3 ~/lab/wr.db "delete from t where id = 3 returning *;"
3|three
```

The same clause, the same place, the same rows. The differences are at the edges: SQLite has no OLD
and NEW in RETURNING, the rows may come back in any order and may be interleaved with the writing,
and the documentation is explicit that you should not expect to read them as a stream while the
statement is still running. The two refusals are the same as PostgreSQL's.

```console runnable
$ sqlite3 ~/lab/wr.db "select 1 returning 1;"
Error: in prepare, near "returning": syntax error
  select 1 returning 1;
           ^--- error here
$ sqlite3 ~/lab/wr.db "insert into t (b) values ('four') returning id order by id;"
Error: in prepare, near "order": syntax error
  insert into t (b) values ('four') returning id order by id;
                                   error here ---^
```

MySQL has nothing. The clause is a syntax error, and the only thing on offer is the per connection
function from the last lesson.

```console runnable
$ mysql learner -e "drop table if exists wr_m;"
$ mysql learner -e "create table wr_m (id int auto_increment primary key, b text);"
$ mysql learner -e "insert into wr_m (b) values ('one') returning id;" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'returning id' at line 1
$ mysql learner -e "insert into wr_m (b) values ('one'); select last_insert_id(), row_count();"
last_insert_id()	row_count()
1	1
$ mysql learner -e "insert into wr_m (b) values ('two'),('three'); select last_insert_id();"
last_insert_id()
2
$ mysql learner -e "update wr_m set b = 'z' where id = 1; select row_count();"
row_count()
1
```

One id for a one row insert, the first id of a batch for a multi row insert, and for an update
nothing but a count: there is no way to ask MySQL which rows an update touched, or what they used to
hold, short of selecting them before and after inside a transaction. MariaDB has the clause on insert
and delete, which is one of the places the two have diverged. [[other-engines]] has the table.

RETURNING is not in the SQL standard either. The standard's answer is a feature nobody implements
quite this way, and [[the-standard-and-the-versions]] is where the gap between what the standard says
and what three engines do is laid out. This clause is one of the places PostgreSQL went first and the
others followed.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wr_book, wr_arch, wr_live, wr_u, wr_cte, wr_tr CASCADE"
$ psql -q -c "DROP FUNCTION IF EXISTS wr_fix()"
$ mysql learner -e "drop table if exists wr_m;"
$ rm -f ~/lab/wr.db ~/lab/wr-gset.sql
```

One clause, and two habits worth taking from it. Ask the statement what it wrote, rather than asking
the table afterwards, because afterwards is a different moment with different rows in it. And when
the rows a write produced are the input to another write, keep them on the server: a CTE that deletes
and an outer statement that inserts is one statement, one transaction and one snapshot, and the
client never sees the rows at all.

```quiz
id: wr-what
question: "An insert on a table with a default, a generated column and a BEFORE trigger runs with RETURNING *. Which values come back?"
options:
  - text: "The row as stored, with the default filled in, the generated column computed and the trigger's changes in place"
    correct: true
  - text: "The values the statement sent, since RETURNING echoes the input row"
    correct: false
  - text: "The values the statement sent, plus the default, but before the trigger ran"
    correct: false
  - text: "Only the columns the statement named, since the others were not part of it"
    correct: false
explain: "RETURNING is evaluated over the row as actually written, which is after defaults, after identity and generated values, and after any BEFORE trigger has rewritten it. That is why it is the right way to learn the key the server chose, and why a trigger that normalises a value shows you the normalised one."
```

```quiz
id: wr-order
question: "You want the rows of a multi row insert returned in key order. What works?"
options:
  - text: "Wrap the insert in a CTE and put the ORDER BY on the outer query"
    correct: true
  - text: "ORDER BY after the RETURNING list, which is allowed on INSERT only"
    correct: false
  - text: "RETURNING ... SORTED BY id"
    correct: false
  - text: "Nothing, because a write cannot be ordered under any syntax"
    correct: false
explain: "RETURNING takes a select list and nothing else: no ORDER BY, no LIMIT, no grouping. A write with RETURNING can be a WITH clause, and the rows it returns are a table the outer query can order, filter, join or aggregate. That is also how you count what a write did rather than reading the tag."
```

```quiz
id: wr-empty
question: "An UPDATE with RETURNING matches no rows. What does the client get?"
options:
  - text: "An empty result set and a tag of UPDATE 0"
    correct: true
  - text: "An error, since RETURNING requires at least one row"
    correct: false
  - text: "One row of nulls, standing for the row that was not there"
    correct: false
  - text: "No result set at all, so a driver expecting one raises"
    correct: false
explain: "The result set is empty rather than absent, which makes this the cheapest way for application code to find out whether the row it meant to change existed. Selecting first and updating after asks two questions about two different moments."
```

```quiz
id: wr-oldnew
question: "RETURNING WITH (OLD AS o, NEW AS n) is used on an INSERT. What do the columns of o hold?"
options:
  - text: "Null, because an inserted row has no previous version"
    correct: true
  - text: "The values the statement supplied, before defaults were applied"
    correct: false
  - text: "The same values as n, since there is only one version"
    correct: false
  - text: "Nothing, because the clause is refused on INSERT"
    correct: false
explain: "An insert has no old row and a delete has no new one, and both are allowed to ask: the missing side is null. That is what makes the clause useful on an upsert, where one statement writes rows that have a previous version and rows that do not, and the nulls tell them apart. The syntax arrived in PostgreSQL 18."
```

```quiz
id: wr-cte-run
question: "A statement is WITH ins AS (INSERT ... RETURNING id) SELECT 1. The outer query never reads ins. What happens?"
options:
  - text: "The insert runs exactly once anyway, because a data modifying CTE is executed for its effect"
    correct: true
  - text: "Nothing is inserted, because an unreferenced CTE is not executed"
    correct: false
  - text: "The insert runs once per row of the outer query"
    correct: false
  - text: "The statement is refused, since a data modifying CTE must be referenced"
    correct: false
explain: "An ordinary CTE that nobody selects from may never be executed. A data modifying one is different: it is executed exactly once, whatever the outer query does with its rows, which is both the guarantee the move pattern relies on and a way to write a statement that does more than it looks like it does."
```

```quiz
id: wr-snapshot
question: "WITH d AS (DELETE FROM t WHERE id = 1 RETURNING id) SELECT count(*) FROM t runs on a table of five rows. What is the count?"
options:
  - text: "5, because every part of the statement sees the snapshot taken before it ran"
    correct: true
  - text: "4, because the delete happens before the outer query"
    correct: false
  - text: "4 or 5, depending on the plan"
    correct: false
  - text: "5, but only because the delete is not committed yet"
    correct: false
explain: "The sub statements of one statement all see the same snapshot, from before the statement started, so the outer query reads the table with the deleted row still in it. Nothing warns you. The only part of the statement that can see the effect is the write's own RETURNING rows, which is why the move pattern passes rows rather than re-reading the table."
```

```quiz
id: wr-conflict
question: "An insert of two rows with ON CONFLICT DO NOTHING skips one of them. What does RETURNING give back?"
options:
  - text: "One row, for the row that was actually inserted"
    correct: true
  - text: "Two rows, one of them marked as skipped"
    correct: false
  - text: "Two rows, since RETURNING reports every row offered"
    correct: false
  - text: "No rows, because a conflict suppresses the whole clause"
    correct: false
explain: "RETURNING reports rows that were written, and a skipped row was not. The tag counts the same rows, so the pair of them tells you how many of a batch were new and which keys they got. There is no form of the clause that reports the rows it did not write."
```

```quiz
id: wr-merge
question: "What does merge_action() return, and where can it be used?"
options:
  - text: "The word UPDATE, INSERT or DELETE for each returned row, in the RETURNING clause of a MERGE"
    correct: true
  - text: "The number of rows each action touched, anywhere in a MERGE"
    correct: false
  - text: "The word for the whole statement, usable in any RETURNING clause"
    correct: false
  - text: "A boolean saying whether the row matched, in the ON clause"
    correct: false
explain: "A MERGE can do several kinds of work in one statement, so its RETURNING clause has a function that names what happened to each row it hands back. It only exists inside a MERGE. The tag counts every row the statement touched, whatever the action was."
```

```quiz
id: wr-mysql
question: "You port an insert with RETURNING id to MySQL 8.4. What do you have to write instead?"
options:
  - text: "The insert, then a select of last_insert_id, remembering it gives the first id of a multi row insert"
    correct: true
  - text: "The same statement, since MySQL has had RETURNING since 8.0"
    correct: false
  - text: "An insert with an OUTPUT clause"
    correct: false
  - text: "Nothing, since the driver returns the key automatically from any insert"
    correct: false
explain: "MySQL rejects the clause as a syntax error and offers the per connection functions instead: last_insert_id for the key and row_count for the count. For a batch, last_insert_id is the first id of the batch, not the last. MariaDB has RETURNING on insert and delete, which is one of the places the two have diverged."
```

```mistakes
- mistake: "Inserting a row and then selecting the maximum key to find out what it got"
  fix: "Another session can insert between the two statements, so the key you read may not be yours. RETURNING hands back the key of the row you wrote, and currval and lastval are the fragile alternatives: one is per sequence and the other is the last sequence anything in your session touched, including a trigger."
- mistake: "Looking for ORDER BY or LIMIT inside RETURNING"
  fix: "It is a select list, not a query. Wrap the write in a CTE and put the ordering, filtering or aggregation on the outer query, which is also how you get a computed count of what the write did."
- mistake: "Expecting an update's RETURNING to show the old value"
  fix: "The columns are the row after the update. PostgreSQL 18 has RETURNING WITH (OLD AS o, NEW AS n) for both versions, and on an older server you read the old row in a CTE before the update instead."
- mistake: "Counting the table in the same statement that modified it in a CTE"
  fix: "Every part of one statement sees the snapshot from before the statement ran, so the count is the count from before. It is consistent, silent and wrong for what you meant. Read the write's own RETURNING rows."
- mistake: "Writing to the same row from two sibling CTEs"
  fix: "They cannot see each other's work, so the row ends up with whatever the last write put there, and which one that is depends on the plan. Put the second write in the outer statement, reading the first one's returned rows."
- mistake: "Treating a SELECT with a data modifying CTE as read only"
  fix: "It writes, whether or not the outer query reads the CTE, and the word SELECT at the front of it will fool a reviewer and a read only replica alike. The replica refuses it, which is the honest outcome."
- mistake: "Deleting rows and planning to look at them afterwards"
  fix: "A delete without RETURNING is the last moment those rows existed. Return what you deleted and write it somewhere, or move it in one statement with a CTE, which is cheaper than the backup you would otherwise need."
- mistake: "Reading the tag of a move statement as the number of rows deleted"
  fix: "The tag belongs to the outer statement, so a delete inside a CTE feeding an insert reports INSERT and its count. If you need both numbers, return the rows and count them, or run the two statements in one transaction."
- mistake: "Assuming the returned rows of a multi row insert arrive in the order you wrote them"
  fix: "For an insert from a value list they do, but for an update or a delete the order is the order the plan found the rows in, and nothing promises it will be stable. Order the outer query of a CTE if the order matters."
- mistake: "Porting RETURNING to MySQL and reading last_insert_id after a batch"
  fix: "It gives the first id of the batch. Code that inserts three rows and reads one id back gets the first one and silently associates the wrong key, which is the kind of bug that surfaces months later in a foreign key."
```

## Practice

```task
id: xr-keys
title: "Keys without a second query"
goal: |
  Work in `/home/learner/lab/writing/returning/keys`. The table `xr_item` already exists, empty,
  with an identity `id`, a not null `name`, a `qty` defaulting to 1 and a stored generated column
  `total` equal to qty times 10.

  Insert rows and take back what the server chose, into four files:

  1. `one.txt`: the id of one inserted row, a widget with qty 3, and nothing else on the line.
  2. `many.txt`: the ids of three rows inserted in one statement, named a, b and c, one per line.
  3. `all.txt`: every column of a fourth row, a crate with qty 7, as `id|name|qty|total`.
  4. `none.txt`: the row count line that psql prints for an insert from a query that matches
     nothing, which is one line in brackets.
folder: /home/learner/lab/writing/returning/keys
setup: |
  mkdir -p /home/learner/lab/writing/returning/keys
  rm -f /home/learner/lab/writing/returning/keys/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_item CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_item (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, name text NOT NULL, qty int DEFAULT 1, total int GENERATED ALWAYS AS (qty * 10) STORED)" 2>/dev/null
hints:
  - "Quiet mode drops the command tag, so the file holds only the returned rows."
  - "RETURNING * gives the stored row, generated column and all."
  - "The last file needs the aligned output, where the row count line is the one with brackets in it."
checks:
  - name: "The identity value of one row"
    run: cd /home/learner/lab/writing/returning/keys && test -s one.txt && cat one.txt
    expect: "1"
  - name: "Three keys from one statement"
    run: cd /home/learner/lab/writing/returning/keys && test -s many.txt && cat many.txt
    expect: |
      2
      3
      4
  - name: "The whole stored row"
    run: cd /home/learner/lab/writing/returning/keys && test -s all.txt && cat all.txt
    expect: "5|crate|7|70"
  - name: "An empty result set, not a missing one"
    run: cd /home/learner/lab/writing/returning/keys && test -s none.txt && cat none.txt
    expect: "(0 rows)"
solution: |
  cd /home/learner/lab/writing/returning/keys
  psql -q -tA -c "INSERT INTO xr_item (name, qty) VALUES ('widget', 3) RETURNING id" > one.txt
  psql -q -tA -c "INSERT INTO xr_item (name) VALUES ('a'), ('b'), ('c') RETURNING id" > many.txt
  psql -q -tA -F '|' -c "INSERT INTO xr_item (name, qty) VALUES ('crate', 7) RETURNING *" > all.txt
  psql -c "INSERT INTO xr_item (name) SELECT 'never' WHERE false RETURNING id" 2>&1 | grep rows > none.txt
```

```task
id: xr-oldnew
title: "Before and after in one statement"
goal: |
  Work in `/home/learner/lab/writing/returning/oldnew`. The table `xr_price (id int PRIMARY KEY,
  price int)` already exists with three rows, priced 10, 20 and 30.

  Use the clause that returns both versions of an updated row, and record four files:

  1. `one.txt`: `id|was|now` for the row with id 2 after adding 5 to its price.
  2. `all.txt`: `id|was|now` for every row after doubling every price, ordered by id.
  3. `none.txt`: the command tag from an update that matches no row.
  4. `del.txt`: `id|price` for the row with id 3, taken back as it is deleted.
folder: /home/learner/lab/writing/returning/oldnew
setup: |
  mkdir -p /home/learner/lab/writing/returning/oldnew
  rm -f /home/learner/lab/writing/returning/oldnew/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_price CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_price (id int PRIMARY KEY, price int)" 2>/dev/null
  psql -q -c "INSERT INTO xr_price VALUES (1, 10), (2, 20), (3, 30)" 2>/dev/null
hints:
  - "The clause is RETURNING WITH (OLD AS o, NEW AS n), and then the list refers to o and n."
  - "There is no ORDER BY in RETURNING, so the ordered file needs the update wrapped in a CTE."
  - "The tag of an update that matched nothing is the last line psql prints."
checks:
  - name: "One row, both versions"
    run: cd /home/learner/lab/writing/returning/oldnew && test -s one.txt && cat one.txt
    expect: "2|20|25"
  - name: "Every row, in order"
    run: cd /home/learner/lab/writing/returning/oldnew && test -s all.txt && cat all.txt
    expect: |
      1|10|20
      2|25|50
      3|30|60
  - name: "Nothing matched"
    run: cd /home/learner/lab/writing/returning/oldnew && test -s none.txt && cat none.txt
    expect: "UPDATE 0"
  - name: "The row as it was deleted"
    run: cd /home/learner/lab/writing/returning/oldnew && test -s del.txt && cat del.txt
    expect: "3|60"
solution: |
  cd /home/learner/lab/writing/returning/oldnew
  psql -q -tA -F '|' -c "UPDATE xr_price SET price = price + 5 WHERE id = 2 RETURNING WITH (OLD AS o, NEW AS n) id, o.price AS was, n.price AS now_price" > one.txt
  psql -q -tA -F '|' -c "WITH u AS (UPDATE xr_price SET price = price * 2 RETURNING WITH (OLD AS o, NEW AS n) id, o.price AS was, n.price AS now_price) SELECT id, was, now_price FROM u ORDER BY id" > all.txt
  psql -c "UPDATE xr_price SET price = 1 WHERE id = 9 RETURNING id" 2>&1 | tail -1 > none.txt
  psql -q -tA -F '|' -c "DELETE FROM xr_price WHERE id = 3 RETURNING id, price" > del.txt
```

```task
id: xr-move
title: "Moving rows without a round trip"
goal: |
  Work in `/home/learner/lab/writing/returning/move`. Two tables already exist: `xr_live (id,
  label, done)` with six rows, of which the three even numbered ones are done, and an empty
  `xr_arch (id, label)`.

  Move rows between them in single statements, and record four files:

  1. `tag.txt`: the command tag from moving every done row into the archive in one statement.
  2. `counts.txt`: one line, `live|arch`, the rows left in each table afterwards.
  3. `gone.txt`: `id|label` for the row with id 1, returned by the statement that deletes it,
     ordered by id.
  4. `snap.txt`: the number a count of `xr_live` reports in the same statement that deletes the row
     with id 3 in a CTE.
folder: /home/learner/lab/writing/returning/move
setup: |
  mkdir -p /home/learner/lab/writing/returning/move
  rm -f /home/learner/lab/writing/returning/move/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_arch, xr_live CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_live (id int PRIMARY KEY, label text, done boolean DEFAULT false)" 2>/dev/null
  psql -q -c "CREATE TABLE xr_arch (id int PRIMARY KEY, label text)" 2>/dev/null
  psql -q -c "INSERT INTO xr_live SELECT g, 'row ' || g, g % 2 = 0 FROM generate_series(1,6) g" 2>/dev/null
hints:
  - "The delete goes in a WITH clause and the outer statement is the insert that reads it."
  - "The tag belongs to the outer statement, not to the delete inside the CTE."
  - "The last file is the trap from the lesson, and the answer is not the number of rows left."
checks:
  - name: "The outer statement reports the move"
    run: cd /home/learner/lab/writing/returning/move && test -s tag.txt && cat tag.txt
    expect: "INSERT 0 3"
  - name: "Three rows each side"
    run: cd /home/learner/lab/writing/returning/move && test -s counts.txt && cat counts.txt
    expect: "3|3"
  - name: "The deleted row, reported"
    run: cd /home/learner/lab/writing/returning/move && test -s gone.txt && cat gone.txt
    expect: "1|row 1"
  - name: "The count from before the statement"
    run: cd /home/learner/lab/writing/returning/move && test -s snap.txt && cat snap.txt
    expect: "2"
solution: |
  cd /home/learner/lab/writing/returning/move
  psql -c "WITH moved AS (DELETE FROM xr_live WHERE done RETURNING id, label) INSERT INTO xr_arch (id, label) SELECT id, label FROM moved" > tag.txt
  psql -q -tA -F '|' -c "select (select count(*) from xr_live), (select count(*) from xr_arch)" > counts.txt
  psql -q -tA -F '|' -c "WITH gone AS (DELETE FROM xr_live WHERE id = 1 RETURNING id, label) SELECT id, label FROM gone ORDER BY id" > gone.txt
  psql -q -tA -c "WITH d AS (DELETE FROM xr_live WHERE id = 3 RETURNING id) SELECT count(*) FROM xr_live" > snap.txt
```
