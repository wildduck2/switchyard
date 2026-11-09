---
id: update
title: "UPDATE"
summary: "Changing rows that are already there, with expressions over the values they hold, and the two sentences that cost the most: the one with no WHERE clause, and the one whose WHERE clause compares a column to null."
minutes: 34
objectives:
  - Update one row and many rows, and say what the count counts
  - Write expressions over a row's current values, including several columns at once
  - Explain why every assignment in one statement reads the same old row
  - Say what an update does to the row on disk even when the value is unchanged
  - Name what an update with no WHERE clause does and how to survive one
  - Recognise the WHERE clause that matches nothing and the one that cannot match
  - Set a column back to its default, and name the two kinds of column that take nothing else
  - Compare the counts and the assignment order of SQLite and MySQL
sources:
  - title: "PostgreSQL UPDATE"
    url: https://www.postgresql.org/docs/18/sql-update.html
  - title: "PostgreSQL DML update"
    url: https://www.postgresql.org/docs/18/dml-update.html
resources:
  - title: "SQLite UPDATE"
    url: https://www.sqlite.org/lang_update.html
    kind: reference
  - title: "MySQL UPDATE"
    url: https://dev.mysql.com/doc/refman/8.4/en/update.html
    kind: reference
  - title: "PostgreSQL CASE"
    url: https://www.postgresql.org/docs/18/functions-conditional.html
    kind: reference
---

An update is a delete and an insert that keep the row's identity. It names a table, a list of
columns to change, the expressions to change them to, and the rows to do it to. The last part is
optional, which is the whole of this lesson's reputation: the statement with no WHERE clause is
syntactically perfect, affects every row in the table, and is the single most expensive typo in SQL.

The rest of it is more interesting than its reputation. The expressions on the right of the equals
signs may read the row being changed, which is how a counter is incremented and a price raised by a
tenth without the client ever seeing the old value. Every one of them reads the row as it was before
the statement, which is how two columns swap without a temporary. And the count it reports is not
the number of values that changed, which matters as soon as you compare it with MySQL's.

## One statement, one count

Three rows, and one of them changed.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wu_t CASCADE"
$ psql -q -c "CREATE TABLE wu_t (id int PRIMARY KEY, label text, price numeric(8,2), n int DEFAULT 0)"
$ psql -q -c "INSERT INTO wu_t VALUES (1, 'alpha', 10.00, 1), (2, 'beta', 20.00, 2), (3, 'gamma', 30.00, 3)"
$ psql -c "UPDATE wu_t SET label = 'ALPHA' WHERE id = 1"
UPDATE 1
$ psql -tA -F '|' -c "select id, label, price, n from wu_t order by id"
1|ALPHA|10.00|1
2|beta|20.00|2
3|gamma|30.00|3
```

The tag is the statement and the number of rows it changed, with no object id in the middle: that
fossil is on INSERT only. The WHERE clause is an ordinary one, the same thing SELECT takes, with the
same operators and the same ability to name a subquery, so everything in [[filtering-in-depth]]
applies here unchanged. What differs is the consequence of getting it wrong.

## Expressions over the old value

The right hand side of an assignment can read the row it is changing.

```console runnable
$ psql -c "UPDATE wu_t SET price = price * 1.1 WHERE id = 2 RETURNING id, price"
 id | price
----+-------
  2 | 22.00
(1 row)

UPDATE 1
$ psql -c "UPDATE wu_t SET n = n + 1"
UPDATE 3
$ psql -tA -F '|' -c "select id, label, price, n from wu_t order by id"
1|ALPHA|10.00|2
2|beta|22.00|3
3|gamma|30.00|4
```

A tenth added to one price and one added to every counter, with no value sent from the client and no
read before the write. The second statement is the no WHERE form used deliberately, which is a thing
that exists: adding one to every row's counter is a sentence about the whole table, and writing it
that way is correct.

Reading the row is also what makes the statement safe under concurrency. Two sessions that both
increment the same counter with n = n + 1 end up at plus two, because the second waits for the
first and then reads the row the first one wrote. Two sessions that select the value, add one in the
application and write it back end up at plus one, and nothing tells them. [[locking]] is where the
waiting comes from and [[isolation-levels]] is where the lost update is named.

Several columns are a comma separated list.

```console runnable
$ psql -c "UPDATE wu_t SET label = 'two', n = n * 10 WHERE id = 2 RETURNING label, n"
 label | n
-------+----
 two   | 30
(1 row)

UPDATE 1
```

One statement, two columns, one row version written. Two separate statements would write two row
versions, take the lock twice and leave the row observable in between in a state that neither
statement intended.

## Every assignment reads the same old row

This is the rule that makes the previous section safe, and it has a demonstration everybody
remembers.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wu_sw CASCADE"
$ psql -q -c "CREATE TABLE wu_sw (id int, a int, b int)"
$ psql -q -c "INSERT INTO wu_sw VALUES (1, 1, 2)"
$ psql -c "UPDATE wu_sw SET a = b, b = a WHERE id = 1 RETURNING a, b"
 a | b
---+---
 2 | 1
(1 row)

UPDATE 1
```

The two columns swapped. Both expressions were evaluated against the row as it was before the
statement, so a got the old b and b got the old a, and no temporary column or second statement was
needed. An assignment in an UPDATE is not a program that runs top to bottom: the whole SET list is
one expression over one input row, and the order you write the assignments in has no meaning at all.
MySQL disagrees, which is in the last section and is a real porting bug.

There is a second way to write it, which puts the columns and the expressions in two lists.

```console runnable
$ psql -c "UPDATE wu_sw SET (a, b) = (b * 100, a * 100) WHERE id = 1 RETURNING a, b"
  a  |  b
-----+-----
 100 | 200
(1 row)

UPDATE 1
$ psql -c "UPDATE wu_sw SET (a, b) = (SELECT max(n), min(n) FROM wu_t) WHERE id = 1 RETURNING a, b"
 a  | b
----+---
 30 | 2
(1 row)

UPDATE 1
```

The row wise form takes a list of columns and a row value, which may be a list of expressions or a
subquery returning one row. It is the readable way to set several columns from one query, because
the alternative is the same subquery written once per column, each one running again. The subquery
must return at most one row; more than one is an error, and none at all sets the columns to null.

## The row moves even when the value does not

An update does not change a row. It writes a new version of it and marks the old one dead.

```console runnable
$ psql -tA -F '|' -c "select id, ctid from wu_t order by id"
1|(0,7)
2|(0,9)
3|(0,6)
$ psql -c "UPDATE wu_t SET label = label WHERE id = 3"
UPDATE 1
$ psql -tA -F '|' -c "select id, ctid from wu_t order by id"
1|(0,7)
2|(0,9)
3|(0,10)
```

The statement set the label to the label it already had, which changes nothing anybody can see, and
the row's physical address changed anyway. The ctid is the block number and the line pointer inside
it, and a new pair means a new copy of the row, with the old copy still on the page taking space
until vacuum reclaims it. Nothing in PostgreSQL looks at your new value and decides the write was
unnecessary.

That is the cost of a no op update, and it is not small: every index that covers a changed column
gets a new entry, the write ahead log gets the whole row, and replicas get it too. An update of a
million rows that changes nothing costs the same as one that changes everything. The fix is a WHERE
clause that excludes the rows that already hold the value, which turns a table rewrite into nothing
at all. [[mvcc-and-vacuum]] is where the dead versions go and why the table grows,
[[physical-storage]] is what a ctid is, and the no op update is the first thing to look for when a
table is twice the size of its data.

## No WHERE clause

The statement that affects every row, run where it can be taken back.

```console runnable
$ printf "BEGIN;\nUPDATE wu_t SET n = 999;\nselect n from wu_t order by id;\nROLLBACK;\n" | psql -tA
BEGIN
UPDATE 3
999
999
999
ROLLBACK
$ psql -tA -F '|' -c "select id, n from wu_t order by id"
1|2
2|30
3|4
```

Inside the transaction every row has 999 in it. After the rollback none of them do, and the three
values are the ones from before. That is the whole recovery procedure for the typo, and it only
works if you were in a transaction when you made it: an UPDATE sent on its own commits on its own,
and the rows are gone before the error has finished being yours.

The habits that prevent it are small. Write the WHERE clause first and the SET clause second. Run it
as a SELECT with the same WHERE before you run it as an update, and read the count. Open a
transaction for anything typed by hand against real data, and check the count before you commit:
UPDATE 1 when you expected UPDATE 1 is a sentence worth reading. [[transactions]] is the mechanism
and [[large-tables]] is what to do when the honest answer is that every row does need changing.

## Nothing matched

An update that matches no rows is not an error, and there are two ways to get there.

```console runnable
$ psql -c "UPDATE wu_t SET n = 5 WHERE id = 99"
UPDATE 0
$ psql -c "UPDATE wu_t SET n = 5 WHERE label = null"
UPDATE 0
$ psql -c "UPDATE wu_t SET n = 5 WHERE label IS NULL"
UPDATE 0
```

The first is honest: there is no row 99. The second is the one that costs an afternoon. Comparing
anything to null with the equals operator gives null, which is not true, so the WHERE clause selects
nothing and the statement succeeds, reports zero and changes nothing. The third is the question that
was meant, and here it also matches nothing because no label is null, but it is the form that can
match. Nothing distinguishes the three in the output, which is why a count of zero deserves the same
suspicion as an error.

## One statement, several different values

A CASE expression in the SET clause gives each row its own answer.

```console runnable
$ psql -c "UPDATE wu_t SET n = CASE WHEN price > 25 THEN 100 ELSE 0 END RETURNING id, price, n"
 id | price |  n
----+-------+-----
  1 | 10.00 |   0
  2 | 22.00 |   0
  3 | 30.00 | 100
(3 rows)

UPDATE 3
```

Three rows, two outcomes, one pass over the table. The alternative is one update per branch, each
with its own WHERE clause, which is more statements, more row versions and a window in between where
half the table has been dealt with. A CASE with no ELSE gives null for the rows that match nothing,
which is a different thing from leaving them alone: every row the WHERE clause selects is written.

To leave rows alone, exclude them in the WHERE clause.

```console runnable
$ psql -c "UPDATE wu_t SET label = upper(label) WHERE id IN (SELECT id FROM wu_t WHERE price > 25) RETURNING id, label"
 id | label
----+-------
  3 | GAMMA
(1 row)

UPDATE 1
$ psql -c "UPDATE wu_t SET n = (SELECT count(*) FROM wu_t x WHERE x.price <= wu_t.price) RETURNING id, price, n"
 id | price | n
----+-------+---
  1 | 10.00 | 1
  2 | 22.00 | 2
  3 | 30.00 | 3
(3 rows)

UPDATE 3
```

The first has a subquery in the WHERE clause, over the table being updated, which is allowed and
sees the table as it was before the statement. The second has a correlated subquery on the right of
an assignment, counting how many rows are no more expensive than this one, which is a rank written
the slow way: it runs once per updated row. A window function computes the same thing in one pass,
and the way to use one in an update is to put it in a CTE and join to it, which is the next lesson.

## Back to the default

A column can be set to the thing it would have had if the insert had left it out.

```console runnable
$ psql -c "UPDATE wu_t SET n = DEFAULT WHERE id = 1 RETURNING id, n"
 id | n
----+---
  1 | 0
(1 row)

UPDATE 1
```

DEFAULT on the right of an assignment means the column's default, evaluated now, which for a column
with no default is null. It is the only way to say that in an update without repeating the default
expression, and it stays correct when somebody changes the default later.

## The columns that take nothing else

Two kinds of column refuse every value except that one.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wu_g CASCADE"
$ psql -q -c "CREATE TABLE wu_g (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, pages int DEFAULT 0, words int GENERATED ALWAYS AS (pages * 250) STORED)"
$ psql -q -c "INSERT INTO wu_g (pages) VALUES (10), (20)"
$ psql -c "UPDATE wu_g SET id = 9 WHERE id = 1" 2>&1 | head -3
ERROR:  column "id" can only be updated to DEFAULT
DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
$ psql -c "UPDATE wu_g SET words = 1 WHERE id = 1" 2>&1 | head -3
ERROR:  column "words" can only be updated to DEFAULT
DETAIL:  Column "words" is a generated column.
```

The message is the same for both and the DETAIL says which kind of column it was. Note what the
identity column does not have here: there is no OVERRIDING SYSTEM VALUE on UPDATE, because that
clause belongs to INSERT. A GENERATED ALWAYS identity cannot be changed by an update at all, except
to the one value the server is willing to compute.

```console runnable
$ psql -c "UPDATE wu_g SET id = DEFAULT WHERE id = 1 RETURNING id"
 id
----
  3
(1 row)

UPDATE 1
$ psql -c "UPDATE wu_g SET pages = 11 WHERE id = 3 RETURNING id, pages, words"
 id | pages | words
----+-------+-------
  3 |    11 |  2750
(1 row)

UPDATE 1
```

Setting the identity to DEFAULT takes the next value from the sequence, which is a renumbering nobody
asked for and a real way to lose track of a row. The generated column, meanwhile, needs no help: it
was recomputed from the new page count, because that is what a stored generated column is. Changing
the column it reads is how you change it. [[creating-tables]] has the declaration of both.

## One bad row

An update is one statement, so a row it cannot write takes the whole thing with it.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wu_ck CASCADE"
$ psql -q -c "CREATE TABLE wu_ck (id int PRIMARY KEY, n int CHECK (n >= 0))"
$ psql -q -c "INSERT INTO wu_ck SELECT g, g FROM generate_series(1,5) g"
$ psql -c "UPDATE wu_ck SET n = n - 3" 2>&1 | head -3
ERROR:  new row for relation "wu_ck" violates check constraint "wu_ck_n_check"
DETAIL:  Failing row contains (1, -2).
$ psql -tA -F '|' -c "select id, n from wu_ck order by id"
1|1
2|2
3|3
4|4
5|5
```

Two of the five rows would have gone negative and the check refused the first one it met, so none of
the five changed. The DETAIL names the row that failed, which is more than the validation error in
[[constraints]] gives you, because here the row exists only inside the statement.

The fix is to say which rows the statement is for.

```console runnable
$ psql -c "UPDATE wu_ck SET n = n - 3 WHERE n >= 3 RETURNING id, n"
 id | n
----+---
  3 | 0
  4 | 1
  5 | 2
(3 rows)

UPDATE 3
```

Three rows, all of them legal, and the two that would have broken the rule were never selected. A
WHERE clause that encodes the precondition is better than a statement that discovers it: the error
tells you one row, and the WHERE clause tells the server all of them.

## What the statement will not take

PostgreSQL has no bound on how much of the table an update touches.

```console runnable
$ psql -c "UPDATE wu_t SET n = 0 LIMIT 1" 2>&1 | head -3
ERROR:  syntax error at or near "LIMIT"
LINE 1: UPDATE wu_t SET n = 0 LIMIT 1
                              ^
$ psql -c "UPDATE wu_t SET n = 0 ORDER BY id" 2>&1 | head -3
ERROR:  syntax error at or near "ORDER"
LINE 1: UPDATE wu_t SET n = 0 ORDER BY id
                              ^
```

No LIMIT and no ORDER BY. The standard has neither and PostgreSQL has not added them, on the grounds
that an update of an unspecified subset of the rows is rarely what anybody means. MySQL has both,
which is in the last section.

When you do want a bounded update, say which rows in a subquery.

```console runnable
$ psql -c "WITH two AS (SELECT id FROM wu_t ORDER BY id LIMIT 2) UPDATE wu_t SET n = 7 WHERE id IN (SELECT id FROM two) RETURNING id, n"
 id | n
----+---
  1 | 7
  2 | 7
(2 rows)

UPDATE 2
```

A CTE picks the rows, with an order and a limit, and the update changes exactly those. This is the
shape of every batched update over a large table, where the limit is the batch size and the order is
the key, and the lesson on batching later in this module adds the loop and the lock that make it
safe to run while the application is up.

## SQLite and MySQL

SQLite behaves like PostgreSQL where it matters and allows two things PostgreSQL does not.

```console runnable
$ rm -f ~/lab/wu.db
$ sqlite3 ~/lab/wu.db "create table t (id integer primary key, a int, b int); insert into t values (1, 1, 2); update t set a = b, b = a where id = 1; select a, b, changes() from t;"
2|1|1
$ sqlite3 ~/lab/wu.db "update t set a = a where id = 1; select changes();"
1
$ sqlite3 ~/lab/wu.db "update t set a = 7 where id = 99; select changes();"
0
```

The swap works, so the assignments read one old row as they do in PostgreSQL. changes reports the
rows the statement wrote, a no op update writes its row and counts it, and a statement that matched
nothing reports zero. The two extras are a limit and the row wise assignment.

```console runnable
$ sqlite3 ~/lab/wu.db "update t set a = 1 order by id limit 1;"
$ sqlite3 ~/lab/wu.db "update t set (a, b) = (1, 2) where id = 1;"
$ sqlite3 ~/lab/wu.db "select a, b from t;"
1|2
```

Both statements were accepted silently and the row holds what the second one set. The ORDER BY and
LIMIT are a compile time option that this build has, so they are not safe to rely on in portable
SQL, and the documentation says as much. The row wise form is the one PostgreSQL also has.

MySQL is where the differences are load bearing.

```console runnable
$ mysql learner -e "drop table if exists wu_m;"
$ mysql learner -e "create table wu_m (id int primary key, a int, b int);"
$ mysql learner -e "insert into wu_m values (1, 1, 2);"
$ mysql learner -e "update wu_m set a = b, b = a where id = 1; select a, b, row_count() from wu_m;"
a	b	row_count()
2	2	1
```

Both columns hold 2. MySQL evaluates the assignments left to right and each one sees the values the
previous ones wrote, so a took the old b and then b took the new a. The swap that is idiomatic in
PostgreSQL and SQLite silently loses a value here, and the statement that ports it has to use a
temporary or compute both sides from something else. This is documented MySQL behaviour, not a bug,
and it is the single most expensive line in this lesson to port in either direction.

The count is the other one.

```console runnable
$ mysql learner -e "update wu_m set a = a where id = 1; select row_count();"
row_count()
0
$ mysql learner -e "update wu_m set a = 99 where id = 1; select row_count();"
row_count()
1
$ mysql learner -e "update wu_m set a = a + 1 order by id limit 1; select row_count();"
row_count()
1
```

Setting a column to the value it already holds reports zero rows. MySQL counts the rows it actually
changed, not the rows the WHERE clause matched, unless the client asks for the found rows flag at
connection time, and then it counts matches like PostgreSQL. Code that tests the affected row count
to find out whether the row existed is therefore correct on PostgreSQL and wrong on MySQL, where
zero means either no such row or no change, and there is no way to tell from the number.

The ORDER BY and LIMIT work, which makes the batched update one statement in MySQL and a CTE in
PostgreSQL. [[other-engines]] has the three engines side by side, and these two rows of that table
are the ones that break code quietly rather than loudly.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS wu_t, wu_sw, wu_g, wu_ck CASCADE"
$ mysql learner -e "drop table if exists wu_m;"
$ rm -f ~/lab/wu.db
```

Four things to carry out of this lesson. The expressions read the row as it was, all of them, which
is why the swap works and why incrementing a counter in the statement is safe when doing it in the
application is not. The count is the rows the WHERE clause matched, which is a different number from
the one MySQL gives you. A write happens for every matched row whether or not the value changes, so
the WHERE clause is also a performance feature. And the statement with no WHERE clause is one
keystroke away from the statement you meant, which is why the transaction is worth opening.

```quiz
id: wu-count
question: "UPDATE t SET n = n WHERE id < 4 matches three rows on PostgreSQL. What does the tag say, and what happens on disk?"
options:
  - text: "UPDATE 3, and three new row versions are written although no value changed"
    correct: true
  - text: "UPDATE 0, because the server notices the values are unchanged"
    correct: false
  - text: "UPDATE 3, and nothing is written because the values are identical"
    correct: false
  - text: "UPDATE 3, and only the index entries are rewritten"
    correct: false
explain: "The count is the rows the WHERE clause matched, and every matched row gets a new version with the old one left dead on the page for vacuum. Nothing compares your new value with the old one. A no op update of a million rows costs a table rewrite, a pile of write ahead log and the same work again on every replica."
```

```quiz
id: wu-swap
question: "On PostgreSQL, UPDATE t SET a = b, b = a swaps the two columns. Why?"
options:
  - text: "Both expressions are evaluated against the row as it was before the statement"
    correct: true
  - text: "The server detects the swap and rewrites it with a temporary"
    correct: false
  - text: "The assignments run right to left, so b is read first"
    correct: false
  - text: "It does not swap; a and b both end up holding the old b"
    correct: false
explain: "The SET list is one expression over one input row, and the order the assignments are written in has no meaning. MySQL is the one that disagrees: it evaluates left to right and each assignment sees what the previous ones wrote, so the same statement leaves both columns holding the old b."
```

```quiz
id: wu-nowhere
question: "You run an UPDATE with no WHERE clause by accident, outside a transaction. What is the recovery?"
options:
  - text: "A backup or point in time recovery, because the statement committed on its own"
    correct: true
  - text: "ROLLBACK, which undoes the last statement"
    correct: false
  - text: "UNDO UPDATE, which PostgreSQL keeps for one statement"
    correct: false
  - text: "Vacuum, which restores the previous row versions"
    correct: false
explain: "A statement sent on its own gets its own transaction and commits when it succeeds. There is no rollback afterwards and the old row versions, although still on the pages, are not reachable by anything you can type. The habit that prevents it is opening a transaction for anything typed by hand, checking the count, and committing then."
```

```quiz
id: wu-null
question: "UPDATE t SET n = 5 WHERE label = null reports UPDATE 0 on a table where some labels are null. Why?"
options:
  - text: "Comparing to null with = gives null, which is not true, so the clause selects nothing"
    correct: true
  - text: "Null labels are skipped by every WHERE clause"
    correct: false
  - text: "The statement needs IS NOT DISTINCT FROM, because = is only for numbers"
    correct: false
  - text: "It is a syntax error that psql reports as a zero count"
    correct: false
explain: "Equality with null is null, the row is not selected, and the statement succeeds having done nothing. IS NULL is the test that works, and IS NOT DISTINCT FROM is the one that treats two nulls as equal. A count of zero deserves the same suspicion as an error, because nothing in the output distinguishes this from a WHERE clause that simply matched no row."
```

```quiz
id: wu-identity
question: "A column is int GENERATED ALWAYS AS IDENTITY. Which update of it is accepted?"
options:
  - text: "SET id = DEFAULT, which takes the next value from the sequence"
    correct: true
  - text: "SET id = 9 OVERRIDING SYSTEM VALUE"
    correct: false
  - text: "Any value, since OVERRIDING applies to the whole statement"
    correct: false
  - text: "None, because an identity column can never be updated"
    correct: false
explain: "The error says the column can only be updated to DEFAULT, and that is literally true: DEFAULT works and takes a fresh sequence value, which is a renumbering you probably did not want. OVERRIDING SYSTEM VALUE is an INSERT clause and has no UPDATE form. A stored generated column gets the same error and changes only when the columns it reads change."
```

```quiz
id: wu-badrow
question: "An UPDATE of five rows would make two of them break a check constraint. What is in the table afterwards?"
options:
  - text: "The five original rows, because the failed statement rolled back"
    correct: true
  - text: "Three updated rows and two unchanged ones"
    correct: false
  - text: "Three updated rows, with the statement reporting UPDATE 3"
    correct: false
  - text: "Five updated rows, with the constraint noted as violated"
    correct: false
explain: "One statement is one unit of work, so a row that cannot be written takes the whole statement with it. The DETAIL line names the first failing row, which exists only inside the statement. Encoding the precondition in the WHERE clause is better than discovering it in an error, because the clause covers every row and the error covers one."
```

```quiz
id: wu-limit
question: "How do you update only the first 100 rows by key on PostgreSQL?"
options:
  - text: "Select the keys in a CTE with ORDER BY and LIMIT, and update the rows whose key is in it"
    correct: true
  - text: "UPDATE t SET ... ORDER BY id LIMIT 100"
    correct: false
  - text: "UPDATE t SET ... WHERE rownum <= 100"
    correct: false
  - text: "UPDATE FIRST 100 t SET ..."
    correct: false
explain: "UPDATE takes no ORDER BY and no LIMIT in PostgreSQL or in the standard. A CTE that selects the keys, ordered and limited, and an update whose WHERE clause reads it, is the portable shape, and it is the shape of every batched update over a big table. MySQL does allow ORDER BY and LIMIT on UPDATE."
```

```quiz
id: wu-rowwise
question: "What does UPDATE t SET (a, b) = (SELECT x, y FROM other WHERE ...) do when the subquery returns no rows?"
options:
  - text: "Sets both columns to null"
    correct: true
  - text: "Leaves both columns unchanged"
    correct: false
  - text: "Fails with an error about a missing row"
    correct: false
  - text: "Sets both columns to their defaults"
    correct: false
explain: "A scalar or row subquery that returns nothing is null, and the assignment stores it, so a row wise SET from an empty subquery wipes the columns. More than one row is an error. The form is still the right one for setting several columns from one query, because writing the subquery once per column runs it once per column."
```

```quiz
id: wu-mysql-count
question: "Application code tests the affected row count of an UPDATE to find out whether the row existed. Where does it break?"
options:
  - text: "On MySQL, where the count is the rows actually changed, so an update to identical values reports zero"
    correct: true
  - text: "On PostgreSQL, where the count includes rows changed by triggers"
    correct: false
  - text: "On SQLite, where changes is always 1 for a successful statement"
    correct: false
  - text: "Nowhere, since all three engines count matched rows"
    correct: false
explain: "MySQL reports changed rows rather than matched rows unless the connection asks for the found rows flag, so zero means either no such row or no change and the number cannot tell you which. PostgreSQL and SQLite both count the rows the statement wrote, including the ones it wrote with identical values."
```

```mistakes
- mistake: "Typing the SET clause before the WHERE clause when working by hand"
  fix: "Write the WHERE clause first, run it as a SELECT, read the count, then put UPDATE and SET in front of it. The statement that destroys a table is the one where the WHERE clause was still being typed when Enter was hit."
- mistake: "Updating real data outside a transaction"
  fix: "A statement on its own commits on its own, and there is no undo. Open a transaction, run the update, check the count against what you expected, and commit then. The cost is one extra line and the saving is the afternoon you would spend restoring a backup."
- mistake: "Comparing a column to null in the WHERE clause"
  fix: "Equality with null is null, so the clause matches nothing and the statement reports zero without complaint. Use IS NULL, or IS NOT DISTINCT FROM when two nulls should count as equal."
- mistake: "Reading a value, changing it in the application and writing it back"
  fix: "Two sessions doing that to the same row end up having applied one of the two changes. An expression over the column in the SET clause is read and written under the row lock, so both changes land. Where the new value genuinely cannot be computed in SQL, lock the row with SELECT FOR UPDATE first."
- mistake: "Running an update that sets columns to the values they already hold"
  fix: "Every matched row is rewritten, every index on a changed column gets a new entry, and all of it reaches the replicas. Add the inequality to the WHERE clause, and a million row no op becomes UPDATE 0."
- mistake: "Expecting a CASE with no ELSE to leave the other rows alone"
  fix: "They are still matched by the WHERE clause and still written, with null in the column, because that is what the CASE returned. Either add the ELSE that keeps the column, or exclude those rows in the WHERE clause."
- mistake: "Writing one update per branch of a condition"
  fix: "Each one is another pass, another set of row versions and another moment when half the table has been dealt with. One statement with a CASE does it once, and the rows that should not change are excluded in the WHERE clause rather than written twice."
- mistake: "Looking for ORDER BY and LIMIT on UPDATE"
  fix: "PostgreSQL has neither. Pick the rows in a CTE with the order and the limit, and update the rows whose key the CTE returned. That is also how a batched update over a large table is written."
- mistake: "Setting several columns from the same subquery, once per column"
  fix: "The subquery runs once per column. SET (a, b, c) = (SELECT x, y, z FROM ...) runs it once, and the whole row of results is assigned together. Remember that an empty subquery assigns nulls rather than leaving the columns alone."
- mistake: "Porting a column swap to MySQL"
  fix: "MySQL evaluates assignments left to right and each one sees the previous writes, so SET a = b, b = a leaves both columns holding the old b. It is documented behaviour. The port needs a temporary, or both values computed from a source other than the row being written."
```

## Practice

```task
id: xu-expr
title: "Expressions over the row you are changing"
goal: |
  Work in `/home/learner/lab/writing/update/expr`. The table `xu_t (id int PRIMARY KEY, a int,
  b int, price numeric(8,2))` already exists with three rows, priced 10, 20 and 30.

  Change rows with expressions over what they hold, and record four files:

  1. `one.txt`: the command tag from adding 5 to `a` on the row with id 2.
  2. `bump.txt`: `id|price` for every row after raising every price by a tenth, ordered by id.
  3. `swap.txt`: `id|a|b` for the row with id 1 after exchanging its `a` and `b` in one statement.
  4. `none.txt`: the command tag from an update whose WHERE clause compares `b` to null with the
     equals operator.
folder: /home/learner/lab/writing/update/expr
setup: |
  mkdir -p /home/learner/lab/writing/update/expr
  rm -f /home/learner/lab/writing/update/expr/*.txt
  psql -q -c "DROP TABLE IF EXISTS xu_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xu_t (id int PRIMARY KEY, a int, b int, price numeric(8,2))" 2>/dev/null
  psql -q -c "INSERT INTO xu_t VALUES (1, 1, 2, 10.00), (2, 3, 4, 20.00), (3, 5, 6, 30.00)" 2>/dev/null
hints:
  - "RETURNING has no ORDER BY, so the ordered file wants the update wrapped in a CTE."
  - "Both sides of every assignment read the row as it was before the statement."
  - "An update that matches nothing is not an error, and the tag is all you get."
checks:
  - name: "One row changed"
    run: cd /home/learner/lab/writing/update/expr && test -s one.txt && cat one.txt
    expect: "UPDATE 1"
  - name: "Every price a tenth higher"
    run: cd /home/learner/lab/writing/update/expr && test -s bump.txt && cat bump.txt
    expect: |
      1|11.00
      2|22.00
      3|33.00
  - name: "Two columns exchanged in one statement"
    run: cd /home/learner/lab/writing/update/expr && test -s swap.txt && cat swap.txt
    expect: "1|2|1"
  - name: "The comparison that cannot be true"
    run: cd /home/learner/lab/writing/update/expr && test -s none.txt && cat none.txt
    expect: "UPDATE 0"
solution: |
  cd /home/learner/lab/writing/update/expr
  psql -c "UPDATE xu_t SET a = a + 5 WHERE id = 2" > one.txt
  psql -q -tA -F '|' -c "WITH u AS (UPDATE xu_t SET price = price * 1.1 RETURNING id, price) SELECT id, price FROM u ORDER BY id" > bump.txt
  psql -q -tA -F '|' -c "UPDATE xu_t SET a = b, b = a WHERE id = 1 RETURNING id, a, b" > swap.txt
  psql -c "UPDATE xu_t SET a = 0 WHERE b = null" > none.txt
```

```task
id: xu-owned
title: "The two columns that only take DEFAULT"
goal: |
  Work in `/home/learner/lab/writing/update/owned`. The table `xu_g` already exists with an
  identity `id`, a `pages` column defaulting to 0 and a stored generated column `words` equal to
  pages times 250, holding two rows of 10 and 20 pages.

  Try to update the two columns the server owns, then do the one thing it allows, and record four
  files:

  1. `ident.txt`: the first two lines of the error from setting `id` to 9 on the row with id 1.
  2. `gen.txt`: the first two lines of the error from setting `words` to 1 on the same row.
  3. `def.txt`: the id that comes back from setting `id` to DEFAULT on that row, and nothing else.
  4. `rows.txt`: `id|pages|words` for every row, ordered by id.
folder: /home/learner/lab/writing/update/owned
setup: |
  mkdir -p /home/learner/lab/writing/update/owned
  rm -f /home/learner/lab/writing/update/owned/*.txt
  psql -q -c "DROP TABLE IF EXISTS xu_g CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xu_g (id int GENERATED ALWAYS AS IDENTITY PRIMARY KEY, pages int DEFAULT 0, words int GENERATED ALWAYS AS (pages * 250) STORED)" 2>/dev/null
  psql -q -c "INSERT INTO xu_g (pages) VALUES (10), (20)" 2>/dev/null
hints:
  - "Both errors are the same sentence with a different DETAIL line under it."
  - "There is no OVERRIDING clause on UPDATE, and DEFAULT takes the next sequence value."
  - "Quiet mode keeps the command tag out of the file."
checks:
  - name: "The identity refuses a value"
    run: cd /home/learner/lab/writing/update/owned && test -s ident.txt && cat ident.txt
    expect: |
      ERROR:  column "id" can only be updated to DEFAULT
      DETAIL:  Column "id" is an identity column defined as GENERATED ALWAYS.
  - name: "The generated column refuses one too"
    run: cd /home/learner/lab/writing/update/owned && test -s gen.txt && cat gen.txt
    expect: |
      ERROR:  column "words" can only be updated to DEFAULT
      DETAIL:  Column "words" is a generated column.
  - name: "DEFAULT renumbers the row"
    run: cd /home/learner/lab/writing/update/owned && test -s def.txt && cat def.txt
    expect: "3"
  - name: "The generated column followed the pages"
    run: cd /home/learner/lab/writing/update/owned && test -s rows.txt && cat rows.txt
    expect: |
      2|20|5000
      3|10|2500
solution: |
  cd /home/learner/lab/writing/update/owned
  psql -c "UPDATE xu_g SET id = 9 WHERE id = 1" 2>&1 | head -2 > ident.txt
  psql -c "UPDATE xu_g SET words = 1 WHERE id = 1" 2>&1 | head -2 > gen.txt
  psql -q -tA -c "UPDATE xu_g SET id = DEFAULT WHERE id = 1 RETURNING id" > def.txt
  psql -q -tA -F '|' -c "select id, pages, words from xu_g order by id" > rows.txt
```

```task
id: xu-bad
title: "One row the statement cannot write"
goal: |
  Work in `/home/learner/lab/writing/update/bad`. The table `xu_ck (id int PRIMARY KEY, n int
  CHECK (n >= 0))` already exists with five rows, where n is 1 to 5.

  Subtract 3 from every n, which two rows cannot survive, then do it to the rows that can, and
  record four files:

  1. `err.txt`: the first two lines of the error from the statement with no WHERE clause.
  2. `after.txt`: one line, `count|min|max`, over n once that statement has failed.
  3. `some.txt`: `id|n` for the rows a bounded version of the statement did change, ordered by id.
  4. `final.txt`: one line, `min|max`, over n at the end.
folder: /home/learner/lab/writing/update/bad
setup: |
  mkdir -p /home/learner/lab/writing/update/bad
  rm -f /home/learner/lab/writing/update/bad/*.txt
  psql -q -c "DROP TABLE IF EXISTS xu_ck CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xu_ck (id int PRIMARY KEY, n int CHECK (n >= 0))" 2>/dev/null
  psql -q -c "INSERT INTO xu_ck SELECT g, g FROM generate_series(1,5) g" 2>/dev/null
hints:
  - "The DETAIL line names the row that failed, which never reached the table."
  - "A failed statement leaves every row as it was, so the second file is the table untouched."
  - "The bounded version encodes the precondition in the WHERE clause."
checks:
  - name: "The statement names one row and writes none"
    run: cd /home/learner/lab/writing/update/bad && test -s err.txt && cat err.txt
    expect: |
      ERROR:  new row for relation "xu_ck" violates check constraint "xu_ck_n_check"
      DETAIL:  Failing row contains (1, -2).
  - name: "Nothing changed at all"
    run: cd /home/learner/lab/writing/update/bad && test -s after.txt && cat after.txt
    expect: "5|1|5"
  - name: "The three rows that could take it"
    run: cd /home/learner/lab/writing/update/bad && test -s some.txt && cat some.txt
    expect: |
      3|0
      4|1
      5|2
  - name: "Nothing went negative"
    run: cd /home/learner/lab/writing/update/bad && test -s final.txt && cat final.txt
    expect: "0|2"
solution: |
  cd /home/learner/lab/writing/update/bad
  psql -c "UPDATE xu_ck SET n = n - 3" 2>&1 | head -2 > err.txt
  psql -q -tA -F '|' -c "select count(*), min(n), max(n) from xu_ck" > after.txt
  psql -q -tA -F '|' -c "WITH u AS (UPDATE xu_ck SET n = n - 3 WHERE n >= 3 RETURNING id, n) SELECT id, n FROM u ORDER BY id" > some.txt
  psql -q -tA -F '|' -c "select min(n), max(n) from xu_ck" > final.txt
```
