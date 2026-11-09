---
id: update-from-and-delete-using
title: "UPDATE FROM and DELETE USING"
summary: "Bringing a second table into an update or a delete, which turns the statement into a join, with everything a join brings: rows on either side that match nothing, and rows that match twice."
minutes: 36
objectives:
  - Update a table from another table with the FROM clause, and delete from one with USING
  - Explain why an unmatched row on either side is left alone, and what the count counts
  - Contrast the FROM clause with a correlated subquery in SET, which writes null instead of skipping
  - Say which row the statement uses when the join matches a target row twice, and make it deterministic
  - Update many target rows from one source row, and name the reverse case
  - Use a list of values or a CTE as the second table
  - Join a table to itself in an update, and read the error the missing alias gives
  - Recognise the missing join condition in both statements, and bound it with a transaction
  - Read both sides of the join back with RETURNING
  - Compare the multi-table syntax of SQLite and MySQL with this one
sources:
  - title: "PostgreSQL UPDATE"
    url: https://www.postgresql.org/docs/18/sql-update.html
  - title: "PostgreSQL DELETE"
    url: https://www.postgresql.org/docs/18/sql-delete.html
resources:
  - title: "SQLite UPDATE FROM"
    url: https://www.sqlite.org/lang_update.html#upfrom
    kind: reference
  - title: "MySQL multiple-table UPDATE"
    url: https://dev.mysql.com/doc/refman/8.4/en/update.html
    kind: reference
  - title: "MySQL multiple-table DELETE"
    url: https://dev.mysql.com/doc/refman/8.4/en/delete.html
    kind: reference
---

The update in the last lesson could only see one row at a time: its own. Every expression in the
SET clause read the row being written and nothing else. That covers a lot of work, and it does not
cover the most common update of all, which is the one where the new values are in another table.
A price feed arrives in a staging table, loaded the way [[loading-and-unloading-data]] loads one,
and the price list has to catch up. A tenant is renamed and
every row that denormalised the name has to follow. A batch of orders is marked shipped from a list
of ids.

PostgreSQL does that with a FROM clause on UPDATE, and a USING clause on DELETE. Both turn the
statement into a join, with the semantics [[joins]] gives any other join: the rows of the target
table are joined to the rows of the second table, and
the rows where the join succeeds are the rows that get written. That one sentence explains every
surprise in this lesson, so it is worth reading twice. A join leaves unmatched rows out. A join can
match one row on one side against several on the other. Neither of those is an error, and neither of
them produces a warning.

Neither clause is in the SQL standard, which reaches a second table through a subquery in the SET
clause or through MERGE, as [[the-standard-and-the-versions]] records. Every major engine has its own spelling, and the last section measures two
of them.

## The second table in the statement

A price list, and a feed that arrives with new prices. Three products, two of them in the feed, and
one row in the feed for a product that is not on the list at all.

```console runnable
$ psql -q -c "CREATE TABLE uf_price (sku text PRIMARY KEY, price numeric(8,2), note text)"
$ psql -q -c "INSERT INTO uf_price VALUES ('a', 10.00, null), ('b', 20.00, null), ('c', 30.00, null)"
$ psql -q -c "CREATE TABLE uf_feed (sku text, price numeric(8,2))"
$ psql -q -c "INSERT INTO uf_feed VALUES ('a', 11.00), ('b', 22.00), ('z', 99.00)"
```

The update names the target table as usual, gives it the alias `p`, and then adds a FROM clause
naming the feed and aliasing it `f`. The WHERE clause is the join condition, and the SET clause
reads a column of the feed row.

```console runnable
$ psql -c "UPDATE uf_price p SET price = f.price FROM uf_feed f WHERE f.sku = p.sku"
UPDATE 2
$ psql -tA -F '|' -c "select sku, price, note from uf_price order by sku"
a|11.00|
b|22.00|
c|30.00|
```

Two rows changed. The two prices that had a feed row took its value, and the third kept the value it
had. The count is the number of target rows written, which here is also the number of join matches,
and the next two sections are about the cases where those two numbers differ.

Three things about the syntax are worth naming now. The target table is written once, after UPDATE,
and the FROM clause lists only the extra tables, which is the opposite of the SELECT you would write
to look at the same join. The join condition goes in the WHERE clause rather than in an ON clause,
and it sits in the same WHERE clause as any other restriction, separated by AND. And the alias on
the target table is optional in this statement but almost never a mistake, because it lets you write
`p.price` and `f.price` side by side and see which is which.

## It is a join, not a merge

The feed had three rows and two of them landed. The third is still sitting in the feed, and nothing
in the output of the update said so.

```console runnable
$ psql -tA -c "select count(*) from uf_feed f where not exists (select 1 from uf_price p where p.sku = f.sku)"
1
$ psql -tA -c "select count(*) from uf_price p where not exists (select 1 from uf_feed f where f.sku = p.sku)"
1
```

One row in the feed matched nothing on the price list, and one row on the price list matched nothing
in the feed. An UPDATE with a FROM clause changes rows; it does not insert them and it does not
delete them. The feed row for a product nobody sells is silently ignored, and the product with no
feed row keeps its old price. If the feed is meant to create the rows it does not find, that is an
upsert or a MERGE, both of which are later lessons in this module, not an UPDATE.

Running those two counts after a feed load is a cheap habit, because the first one is the only thing
that will ever tell you that the feed and the list disagree about what exists.

## Both rows are in scope

Every column of both tables can be read anywhere in the statement: in the SET expressions, in the
WHERE clause, and in a RETURNING list. The statement below adds the feed price to the stored price
rather than replacing it, and writes a note built from a feed column.

```console runnable
$ psql -c "UPDATE uf_price p SET price = p.price + f.price, note = f.sku || ' applied' FROM uf_feed f WHERE f.sku = p.sku"
UPDATE 2
$ psql -tA -F '|' -c "select sku, price, note from uf_price order by sku"
a|22.00|a applied
b|44.00|b applied
c|30.00|
```

Qualifying the names is what makes this readable. `p.price + f.price` says exactly which price is
which, and the left hand side of an assignment needs no qualification at all because it can only be
a column of the target table. Writing `SET price = price + f.price` works and means the same thing,
and it is harder to read a month later.

The third row is untouched, as before: no feed row, no match, no write. Its note is still null.

## The other way to write it

The standard has no FROM clause on UPDATE, and the portable way to reach another table is a scalar
subquery in the SET clause. It looks like a small change and it is not.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS uf_price" -c "CREATE TABLE uf_price (sku text PRIMARY KEY, price numeric(8,2), note text)" -c "INSERT INTO uf_price VALUES ('a', 10.00, null), ('b', 20.00, null), ('c', 30.00, null)"
$ psql -c "UPDATE uf_price p SET price = (SELECT f.price FROM uf_feed f WHERE f.sku = p.sku)"
UPDATE 3
$ psql -tA -F '|' -c "select sku, price from uf_price order by sku"
a|11.00
b|22.00
c|
```

Three rows written, not two, and the third price is now null. There is no join here. The WHERE
clause is missing, so every row of the price list is updated, and for each of them the subquery runs
and returns the matching feed price. For the row with no feed row the subquery returns no rows, a
subquery that returns no rows is null, and null is what gets stored. The statement destroyed a price
and reported success.

The fix is to say out loud which rows you meant, which is the EXISTS clause the FROM form gave you
for free.

```console runnable
$ psql -c "UPDATE uf_price p SET price = (SELECT f.price FROM uf_feed f WHERE f.sku = p.sku) WHERE EXISTS (SELECT 1 FROM uf_feed f WHERE f.sku = p.sku)"
UPDATE 2
```

Two rows, the same two as the FROM clause touched. The cost is that the feed is now looked up twice
per row, once to test and once to read, and the planner will usually turn both into the same join
anyway. The subquery form earns its place when you need several target tables updated from one
source, or when the code has to run on an engine without a FROM clause. Setting several columns from
one source row is better written as the row-wise assignment from the last lesson than as one
subquery per column.

## When the join matches twice

Feeds are not unique. Here is the same feed with a second row for product `a`, which is exactly what
a retry or a double upload produces.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS uf_price" -c "CREATE TABLE uf_price (sku text PRIMARY KEY, price numeric(8,2), note text)" -c "INSERT INTO uf_price VALUES ('a', 10.00, null), ('b', 20.00, null), ('c', 30.00, null)"
$ psql -q -c "INSERT INTO uf_feed VALUES ('a', 77.00)"
$ psql -c "UPDATE uf_price p SET price = f.price FROM uf_feed f WHERE f.sku = p.sku"
UPDATE 2
$ psql -tA -F '|' -c "select sku, price, price in (11.00, 77.00) from uf_price where sku = 'a'"
a|11.00|t
```

Two rows, not three. The join produced three matches, two of them for the same target row, and a row
can only be updated once per statement, so one of the two feed rows won and the other was thrown
away. The last query asks the only question that has a defined answer: the stored price is one of the
two the feed offered. Which one it is is not specified, it is whatever the plan reached first, and it
can change with the data, with the statistics or with a version upgrade.

This is the quietest bug in the lesson. A duplicated feed row does not raise an error, does not
change the count in a way you would notice, and produces a price that is right most of the time.
MERGE is stricter here and raises an error when a target row is matched twice, which is one of the
reasons to prefer it; the other lesson in this module covers it.

The fix is to make the source unique before the join, and the `DISTINCT ON` of [[querying-rows]] is the compact
way to do it when the rule is simply which row to prefer. The order by says the highest price wins.

```console runnable
$ psql -c "UPDATE uf_price p SET price = f.price FROM (SELECT DISTINCT ON (sku) sku, price FROM uf_feed ORDER BY sku, price DESC) f WHERE f.sku = p.sku"
UPDATE 2
$ psql -tA -F '|' -c "select sku, price from uf_price order by sku"
a|77.00
b|22.00
c|30.00
```

Now the statement is deterministic: `77.00` is in the table because the subquery said it should be,
not because of the order the rows happened to be stored in. A unique index on the staging table's key, of the kind [[constraints]]
adds, is the other answer, and it refuses the duplicate at load time rather than at join time.

## One source row, many target rows

The duplicate case has a mirror image, and that one is not a bug. One source row can match many
target rows, and every one of them is written.

```console runnable
$ psql -q -c "CREATE TABLE uf_item (id int PRIMARY KEY, sku text, price numeric(8,2))"
$ psql -q -c "INSERT INTO uf_item VALUES (1, 'a', 0), (2, 'a', 0), (3, 'b', 0)"
$ psql -c "UPDATE uf_item i SET price = p.price FROM uf_price p WHERE p.sku = i.sku"
UPDATE 3
$ psql -tA -F '|' -c "select id, sku, price from uf_item order by id"
1|a|77.00
2|a|77.00
3|b|22.00
```

Three rows written from two source rows. The two items for product `a` both took its price, because
each of them matched once. The rule is the same rule as before, read the other way round: the count
is the target rows written, and a target row is written once however many source rows it matched.

So the question to ask about any UPDATE with a FROM clause is which side can repeat. A repeat on the
source side is a silent choice between values. A repeat on the target side is a fan out, which is
usually what you wanted, and is also how a statement that was meant to touch ten rows touches ten
million, which [[large-tables]] has opinions about.

## The second table does not have to be a table

Anything that produces rows can go in the FROM clause. A literal list of values is the usual way to
apply a handful of changes in one statement, and it saves one round trip per row.

```console runnable
$ psql -c "UPDATE uf_price p SET price = v.price FROM (VALUES ('a', 1.00), ('b', 2.00)) AS v(sku, price) WHERE v.sku = p.sku"
UPDATE 2
$ psql -tA -F '|' -c "select sku, price from uf_price order by sku"
a|1.00
b|2.00
c|30.00
```

The alias clause `AS v(sku, price)` is doing real work: it names the derived table and its columns,
and without it the columns would be `column1` and `column2`. The values are plain literals, so they
are typed by what they look like and by what they are compared with, which means a text key written
without quotes will be a number and, by the rules in [[type-conversion]], will not join to anything.

A CTE, of the kind [[subqueries-ctes-and-sets]] builds, works the same way, and it is how the rows to
change get picked by a query of their own.

```console runnable
$ psql -c "WITH high AS (SELECT sku FROM uf_price WHERE price > 10) UPDATE uf_price p SET note = 'high' FROM high h WHERE h.sku = p.sku"
UPDATE 1
$ psql -tA -F '|' -c "select sku, note from uf_price order by sku"
a|
b|
c|high
```

One row, and it is the third one. The CTE ran against the table as it was when the statement started,
which is after the previous statement had set `a` to 1.00 and `b` to 2.00, so the only price above ten
was the untouched 30.00. That is the snapshot rule of [[mvcc-and-vacuum]], met in the RETURNING
lesson, and it is why a CTE in a writing statement is a safe way to pick rows: the picking cannot see the writing.

## The same table twice

The second table can be the target table. This is how a row reads its neighbour, and the alias is
not optional.

```console runnable
$ psql -q -c "CREATE TABLE uf_seq (id int PRIMARY KEY, n int)"
$ psql -q -c "INSERT INTO uf_seq VALUES (1, 10), (2, 20), (3, 30)"
$ psql -c "UPDATE uf_seq s SET n = t.n FROM uf_seq t WHERE t.id = s.id + 1"
UPDATE 2
$ psql -tA -F '|' -c "select id, n from uf_seq order by id"
1|20
2|30
3|30
```

Each row took the value of the row after it, and the last row kept its own value because there is no
row after it. Two rows changed, and the row the statement read was the row as it was before the
statement, for every one of them, which is the same guarantee the plain update gives: `2` took the
old 30 and not a 30 that had just been written somewhere else.

Leave the aliases off and the parser stops you.

```console runnable
$ psql -c "UPDATE uf_seq SET n = 0 FROM uf_seq WHERE true" 2>&1 | head -3
ERROR:  table name "uf_seq" specified more than once
```

Specified more than once. Without aliases there is no way to say which `uf_seq` a column belongs to,
so the statement is rejected rather than guessed at. Note what the error does not say: it is not
telling you that a self join is wrong, only that this one is ambiguous. With the alias it is accepted,
and a self join with no inequality in it will happily match every row against every row.

## The condition you forgot

The join condition lives in the WHERE clause, in the same place as every other condition and with no
syntax of its own to protect it. Leave it out and the statement is still valid: it is a cross join,
every target row matches every source row, and every target row is written from one of them.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS uf_price" -c "CREATE TABLE uf_price (sku text PRIMARY KEY, price numeric(8,2), note text)" -c "INSERT INTO uf_price VALUES ('a', 10.00, null), ('b', 20.00, null), ('c', 30.00, null)"
$ printf 'BEGIN;\nUPDATE uf_price p SET price = f.price FROM uf_feed f;\nselect count(*) from uf_price where price in (select price from uf_feed);\nROLLBACK;\n' | psql -tA
BEGIN
UPDATE 3
3
ROLLBACK
$ psql -tA -F '|' -c "select sku, price from uf_price order by sku"
a|10.00
b|20.00
c|30.00
```

All three rows written, all three now holding some price out of the feed, and no error anywhere. The
transaction of [[transactions]] is what saved the table, and the last query confirms the original
prices are back.

The missing WHERE clause of the previous lesson at least looked wrong, because an update with a SET clause and
nothing after it is a short line with nothing in it. This one looks finished. It has a FROM clause, it has table
aliases, it was probably assembled by a query builder, and the only thing that would have told you is
a count three times larger than the feed. Open the transaction, read the count, and commit then.

## Reading both sides back

RETURNING can name columns of the second table as well as the target, so one statement can report
what it wrote and what it wrote it from. As always it has no ORDER BY of its own, so the CTE wrap is
what makes the output readable.

```console runnable
$ psql -q -tA -F '|' -c "WITH u AS (UPDATE uf_price p SET price = f.price * 2 FROM uf_feed f WHERE f.sku = p.sku AND f.price < 50 RETURNING p.sku, p.price AS new, f.price AS feed) SELECT sku, new, feed FROM u ORDER BY sku"
a|22.00|11.00
b|44.00|22.00
```

The new price and the feed price it came from, side by side, for the two rows the join matched and
the `f.price < 50` restriction kept. `p.price` in a RETURNING list is the new value, as it always is;
the pre-update value needs the OLD syntax from the RETURNING lesson, which works here too and can be
read beside the feed row in the same list.

## DELETE USING

DELETE has the same feature under a different keyword. The second table goes in a USING clause, the
join condition goes in the WHERE clause, and the rows of the target that match are the rows that go.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS uf_price" -c "CREATE TABLE uf_price (sku text PRIMARY KEY, price numeric(8,2), note text)" -c "INSERT INTO uf_price VALUES ('a', 10.00, null), ('b', 20.00, null), ('c', 30.00, null)"
$ psql -q -c "CREATE TABLE uf_stale (sku text)"
$ psql -q -c "INSERT INTO uf_stale VALUES ('a'), ('z')"
$ psql -c "DELETE FROM uf_price p USING uf_stale s WHERE s.sku = p.sku"
DELETE 1
$ psql -tA -c "select string_agg(sku, ',' order by sku) from uf_price"
b,c
```

One row deleted, the one named in both tables. The `z` in the stale list matched nothing and did
nothing, and the two products that were not on the list are still there. The rows of the USING table
are not deleted; only the target named after DELETE FROM is written to, which is the one real
difference from MySQL's spelling further down.

The duplicate case is tidier here than it was for UPDATE, because a deleted row is a deleted row.

```console runnable
$ psql -q -c "INSERT INTO uf_stale VALUES ('b'), ('b')"
$ psql -c "DELETE FROM uf_price p USING uf_stale s WHERE s.sku = p.sku"
DELETE 1
$ psql -c "DELETE FROM uf_price WHERE EXISTS (SELECT 1 FROM uf_stale s WHERE s.sku = uf_price.sku)"
DELETE 0
$ psql -tA -c "select string_agg(sku, ',' order by sku) from uf_price"
c
```

Two rows in the stale list for `b`, one row gone, and the count says 1. There is no choice to make
when the match is twice over, so there is no silent choice to get wrong. The EXISTS form on the next
line is the portable spelling, and it finds nothing to do because the USING form had already done it;
`IN (SELECT ...)` is the same idea with the same result. The one row left is the product that was
never on the list.

## The condition you forgot, again

A USING clause with no join condition deletes everything, because every target row matches some
source row.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS uf_price" -c "CREATE TABLE uf_price (sku text PRIMARY KEY, price numeric(8,2), note text)" -c "INSERT INTO uf_price VALUES ('a', 10.00, null), ('b', 20.00, null), ('c', 30.00, null)"
$ printf 'BEGIN;\nDELETE FROM uf_price USING uf_stale;\nselect count(*) from uf_price;\nROLLBACK;\n' | psql -tA
BEGIN
DELETE 3
0
ROLLBACK
$ psql -tA -c "select count(*) from uf_price"
3
```

Three rows deleted out of three, a count of zero inside the transaction, and three rows again after
the rollback. There is one mercy: if the USING table is empty, the cross join produces no rows and
the statement deletes nothing, so the accident needs a non-empty list to fire. That is not a safety
feature, it is just arithmetic, and it means the dry run on an empty staging table tells you nothing
about what the real one will do.

## The plan

The join is a real join and the planner treats it as one. Under the Update node, read the way
[[explain-and-the-planner]] reads a plan, is whatever join method it picked, with the target table as one input and the second table as the other.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) UPDATE uf_item i SET price = p.price FROM uf_price p WHERE p.sku = i.sku" 2>&1 | head -7
                             QUERY PLAN
---------------------------------------------------------------------
 Update on uf_item i (actual rows=0.00 loops=1)
   ->  Hash Join (actual rows=3.00 loops=1)
         Hash Cond: (i.sku = p.sku)
         ->  Seq Scan on uf_item i (actual rows=3.00 loops=1)
         ->  Hash (actual rows=3.00 loops=1)
```

A hash join: the price list is hashed, the items are scanned, and three rows reach the Update node.
The `actual rows=0.00` on the Update line is the familiar one from the INSERT lesson, and it means
the statement returned no rows to the client, not that it changed none; the row count of the join
below it is the number of rows written.

That plan is the reason an UPDATE with a FROM clause is usually much better than the loop of
single-row updates [[from-application-code]] warns about: one statement, one pass over each table, one hash table, and one round
trip. It is also the reason it is worth looking at: a join that should be a hash join and is a nested
loop over a sequential scan will finish, eventually, and the only hint will be the time.

## Other engines

The two engines [[other-engines]] keeps beside this one disagree with it and with each other.
SQLite grew UPDATE with a FROM clause in 3.33, and it works exactly as above, with the same join
semantics and the same silent choice when the source repeats.

```console runnable
$ rm -f ~/lab/uf.db
$ sqlite3 ~/lab/uf.db "create table p (sku text primary key, price real); create table f (sku text, price real); insert into p values ('a',10),('b',20),('c',30); insert into f values ('a',11),('b',22),('z',99); update p set price = f.price from f where f.sku = p.sku; select changes(); select sku, price from p order by sku;"
2
a|11.0
b|22.0
c|30.0
```

Two changes, the third row untouched. There is no USING clause on DELETE, though.

```console runnable
$ sqlite3 ~/lab/uf.db "delete from p using f where f.sku = p.sku;"
Error: in prepare, near "using": syntax error
  delete from p using f where f.sku = p.sku;
                ^--- error here
$ sqlite3 ~/lab/uf.db "delete from p where sku in (select sku from f); select changes(); select sku from p;"
2
c
```

A syntax error with a caret under the keyword, and then the subquery form doing the job: two rows
gone, the one that was never in `f` left behind. For deletes, the portable form is the only form.

MySQL has neither clause under these names. Its UPDATE takes a join in the table reference, before
the SET clause, which is the shape of a SELECT rather than the shape of this lesson.

```console runnable
$ mysql learner -e "drop table if exists uf_p, uf_f;"
$ mysql learner -e "create table uf_p (sku varchar(8) primary key, price decimal(8,2)); create table uf_f (sku varchar(8), price decimal(8,2));"
$ mysql learner -e "insert into uf_p values ('a',10),('b',20),('c',30); insert into uf_f values ('a',11),('b',22),('z',99);"
$ mysql learner -e "update uf_p p set price = f.price from uf_f f where f.sku = p.sku;" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'from uf_f f where f.sku = p.sku' at line 1
```

Error 1064, the parser's one error, pointing at the FROM clause. The multiple-table form it does have
puts the join where a SELECT would put it.

```console runnable
$ mysql learner -e "update uf_p p join uf_f f on f.sku = p.sku set p.price = f.price; select row_count();"
row_count()
2
$ mysql learner -N -B -e "select sku, price from uf_p order by sku;"
a	11.00
b	22.00
c	30.00
```

Two rows, the same two, and the SET clause has to qualify its left hand side because the statement
has two tables in it and either could be written. That is the other half of MySQL's difference: a
multiple-table UPDATE can write to more than one table in one statement, which PostgreSQL cannot do
at all.

The delete has the same shape, and the table to delete from is named between DELETE and FROM.

```console runnable
$ mysql learner -e "delete p from uf_p p join uf_f f on f.sku = p.sku; select row_count();"
row_count()
2
$ mysql learner -N -B -e "select sku from uf_p order by sku;"
c
$ mysql learner -e "drop table if exists uf_p, uf_f;"
```

Two rows deleted from `uf_p`, with `uf_f` untouched because it was not named in the delete list. Name
both and both lose rows, which is the feature PostgreSQL answers with two statements in a transaction.

Three spellings, then, for one idea. The standard's answer is MERGE, which every one of these engines
now has in some form, and which the next lessons in this module reach.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS uf_price, uf_feed, uf_item, uf_seq, uf_stale CASCADE"
$ rm -f ~/lab/uf.db
```

Four things to carry out of this lesson. A FROM clause or a USING clause makes the statement a join,
so the two questions to ask about it are which rows match nothing and which side can repeat. A
repeat on the source side is a silent choice between values, and the answer is to make the source
unique before the join rather than afterwards. The subquery in SET is the portable form and it is not
the same statement, because it writes null where the FROM form writes nothing. And the join condition
sits in an ordinary WHERE clause with nothing to protect it, so the statement that was meant to touch
two rows and touched all of them is one AND away in both of these.

```quiz
id: uf-unmatched
question: "A feed table holds a row whose key does not exist in the target table. What does UPDATE t SET ... FROM feed WHERE feed.k = t.k do with it?"
options:
  - text: "Nothing, and nothing in the output says so"
    correct: true
  - text: "Inserts it, since the statement is a merge"
    correct: false
  - text: "Fails with an error about a key that does not exist"
    correct: false
  - text: "Writes it to the target row with the nearest key"
    correct: false
explain: "The clause is a join, and an unmatched row on either side is simply left out. The feed row is ignored and the target row with no feed row keeps its value. If the feed is supposed to create rows it does not find, the statement wanted is an upsert or a MERGE. Counting the unmatched rows on both sides with NOT EXISTS is the only thing that will tell you the two tables disagree."
```

```quiz
id: uf-twice
question: "The feed holds two rows for the same key. What does the update do?"
options:
  - text: "Writes the target row once, from one of the two feed rows, without saying which"
    correct: true
  - text: "Writes the target row twice, ending with the second feed row"
    correct: false
  - text: "Fails, because a row cannot be updated twice in one statement"
    correct: false
  - text: "Writes the target row once, from the feed row inserted last"
    correct: false
explain: "A row can be updated at most once per statement. The join produced two matches, one of them won, and which one is not defined: it is whatever the plan reached first and it can change with the data or the version. MERGE raises an error in this case, which is one reason to prefer it. The fix is DISTINCT ON or a unique index on the staging key."
```

```quiz
id: uf-subquery
question: "You rewrite UPDATE t SET c = f.c FROM f WHERE f.k = t.k as UPDATE t SET c = (SELECT c FROM f WHERE f.k = t.k). What changes?"
options:
  - text: "Every row of t is updated, and rows with no match in f get null"
    correct: true
  - text: "Nothing, the two are the same statement"
    correct: false
  - text: "Only matched rows are updated, but the count is now the number of f rows"
    correct: false
  - text: "The statement fails on rows with no match in f"
    correct: false
explain: "There is no join and no WHERE clause, so every row is written, and a subquery that returns no rows is null. The rewrite silently erases the column on every unmatched row. Adding WHERE EXISTS (SELECT 1 FROM f WHERE f.k = t.k) restores what the FROM form did for free, at the cost of looking the source up twice."
```

```quiz
id: uf-fan
question: "One row of the source table matches fifty rows of the target. How many rows does the update write?"
options:
  - text: "Fifty, and the count says 50"
    correct: true
  - text: "One, because the source has one row"
    correct: false
  - text: "Fifty, but the count says 1"
    correct: false
  - text: "It fails, because the join is not one to one"
    correct: false
explain: "The count is the target rows written. A target row is written once however many source rows matched it, and a source row is applied to every target row that matched it. That fan out is usually what you wanted, and it is also how a statement meant for ten rows reaches ten million."
```

```quiz
id: uf-nojoin
question: "DELETE FROM t USING s is run with no WHERE clause and s holds four rows. What happens?"
options:
  - text: "Every row of t is deleted, because every one matches some row of s"
    correct: true
  - text: "Nothing, because there is no join condition"
    correct: false
  - text: "Four rows of t are deleted"
    correct: false
  - text: "It is a syntax error, since USING requires a WHERE clause"
    correct: false
explain: "With no condition the join is a cross join, every target row matches, and every target row goes. The same mistake on UPDATE writes every row from some arbitrary source row. The one mercy is that an empty source table produces no matches, so a dry run against an empty staging table proves nothing at all."
```

```quiz
id: uf-self
question: "UPDATE t SET n = 0 FROM t WHERE true is rejected. What does the error say, and what fixes it?"
options:
  - text: "The table name is specified more than once, and an alias on one of them fixes it"
    correct: true
  - text: "A table cannot appear in its own FROM clause, and a CTE is the only workaround"
    correct: false
  - text: "The WHERE clause is missing a join condition, and adding one fixes it"
    correct: false
  - text: "Self joins are not allowed in a writing statement, and a temporary table is needed"
    correct: false
explain: "The complaint is ambiguity, not self reference: with two unaliased copies of the table there is no way to say which one a column belongs to. Alias at least one of them and the statement is accepted, which is how a row reads its neighbour. It is also how a statement matches every row against every row, so the inequality in the WHERE clause matters."
```

```quiz
id: uf-using-target
question: "DELETE FROM a USING b WHERE b.id = a.id runs and deletes three rows. What happened to b?"
options:
  - text: "Nothing, only the table named after DELETE FROM loses rows"
    correct: true
  - text: "The three matching rows of b were deleted too"
    correct: false
  - text: "b lost every row that matched, whether or not a had a row for it"
    correct: false
  - text: "b is locked until the transaction ends and then emptied"
    correct: false
explain: "USING brings a table into the statement to be read, exactly as FROM does on an UPDATE. One statement writes to one table in PostgreSQL. MySQL is the engine where a multiple-table delete can name several tables to delete from, which is why its syntax puts the target list between DELETE and FROM, and why a port of that statement needs two statements and a transaction here."
```

```quiz
id: uf-values
question: "What does the alias clause do in FROM (VALUES (1, 10), (2, 20)) AS v(id, n)?"
options:
  - text: "Names the derived table and its two columns, which would otherwise be column1 and column2"
    correct: true
  - text: "Declares the column types, which VALUES cannot infer"
    correct: false
  - text: "Marks the list as a join key, so no WHERE clause is needed"
    correct: false
  - text: "Nothing, it is optional sugar"
    correct: false
explain: "A derived table needs a name, and the column list is how its columns get usable ones. The types still come from the literals and from what they are compared with, which is why a text key written without quotes becomes a number and joins to nothing. A list of values in the FROM clause applies a handful of changes in one statement instead of one round trip per row."
```

```quiz
id: uf-mysql
question: "The same update on MySQL gives error 1064 pointing at the word from. Why?"
options:
  - text: "MySQL has no FROM clause on UPDATE; the join goes before the SET clause"
    correct: true
  - text: "MySQL needs the target table named twice, once after UPDATE and once in FROM"
    correct: false
  - text: "MySQL requires an ON clause instead of a WHERE clause for the join"
    correct: false
  - text: "The feed table has to be a temporary table on MySQL"
    correct: false
explain: "MySQL writes a multiple-table update as UPDATE a JOIN b ON ... SET a.c = b.c, with the join in the table reference where a SELECT would put it, and the assignments qualified because either table could be written. SQLite does have UPDATE with a FROM clause, as of 3.33, but has no USING on DELETE. One idea, three spellings, and the standard answers with MERGE."
```

```mistakes
- mistake: "Expecting the rows the feed could not match to be inserted"
  fix: "An UPDATE with a FROM clause only writes rows that are already there. Count the source rows that match nothing with NOT EXISTS, and if they are meant to become rows, use an upsert or a MERGE instead of discovering the gap a week later."
- mistake: "Joining to a staging table that is not unique on the join key"
  fix: "A target row matched twice is written once, from an undefined one of the matches. Deduplicate the source first with DISTINCT ON, or put a unique index on the staging key so the duplicate is refused at load time rather than silently resolved at join time."
- mistake: "Porting the FROM form to a subquery in SET and dropping the WHERE clause"
  fix: "The subquery form updates every row and stores null wherever the subquery found nothing. Add WHERE EXISTS with the same condition, or keep the FROM clause where the engine has one."
- mistake: "Leaving the join condition out of the WHERE clause"
  fix: "The statement is still valid and becomes a cross join: every target row is written, or deleted, from an arbitrary source row. Nothing warns you. Run it inside a transaction, read the count against the size of the source, and commit then."
- mistake: "Looking for an ON clause"
  fix: "There is none. The second table is listed in FROM or USING and the join condition goes in the ordinary WHERE clause, next to the other restrictions and separated by AND. A join written with ON in these statements is a syntax error."
- mistake: "Writing a self join without aliases"
  fix: "Two unaliased copies of the table give an error about the name being specified more than once, because no column can be resolved. Alias both, and remember the condition has to exclude the row itself, or every row matches every row."
- mistake: "Expecting the USING table to lose rows as well"
  fix: "Only the table named after DELETE FROM is written to. MySQL is the engine that can delete from several tables in one statement, with the targets listed between DELETE and FROM. On PostgreSQL that port is two statements inside one transaction."
- mistake: "Reading the count as the number of source rows that were applied"
  fix: "It is the number of target rows written. Duplicated source rows collapse into one write and the count goes down, while one source row matching many target rows sends it up. Neither number tells you the feed was complete, which is what the NOT EXISTS counts are for."
- mistake: "Updating a batch of rows with one statement per row from the application"
  fix: "A list of values in the FROM clause does the whole batch in one statement, one pass and one round trip, with the join condition doing the matching. The loop pays a network round trip and a plan lookup per row, and holds its transaction open across all of them."
- mistake: "Testing the statement against an empty staging table"
  fix: "An empty source means an empty join, so even the version with no join condition at all does nothing and reports zero. The rehearsal that proves anything uses a copy of the real source in a transaction that gets rolled back."
```

## Practice

```task
id: xf-feed
title: "A price list and the feed that updates it"
goal: |
  Work in `/home/learner/lab/writing/updatefrom/feed`. Two tables already exist. `xf_price (sku
  text PRIMARY KEY, price numeric(8,2))` holds `a`, `b` and `c` priced 10, 20 and 30, and `xf_feed
  (sku text, price numeric(8,2))` holds new prices for `a` and `b` and one for `z`, which is not on
  the price list.

  Apply the feed with a FROM clause, then apply it again the portable way, and record four files:

  1. `tag.txt`: the command tag from the update with the FROM clause.
  2. `after.txt`: `sku|price` for every row, ordered by sku.
  3. `orphan.txt`: how many feed rows matched no row of the price list.
  4. `wiped.txt`: `sku|<t or f>` for the row with sku `c`, saying whether its price is null, after
     running the same update written as a scalar subquery in the SET clause with no WHERE clause.
folder: /home/learner/lab/writing/updatefrom/feed
setup: |
  mkdir -p /home/learner/lab/writing/updatefrom/feed
  rm -f /home/learner/lab/writing/updatefrom/feed/*.txt
  psql -q -c "DROP TABLE IF EXISTS xf_price, xf_feed CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xf_price (sku text PRIMARY KEY, price numeric(8,2))" 2>/dev/null
  psql -q -c "INSERT INTO xf_price VALUES ('a', 10.00), ('b', 20.00), ('c', 30.00)" 2>/dev/null
  psql -q -c "CREATE TABLE xf_feed (sku text, price numeric(8,2))" 2>/dev/null
  psql -q -c "INSERT INTO xf_feed VALUES ('a', 11.00), ('b', 22.00), ('z', 99.00)" 2>/dev/null
hints:
  - "The join condition goes in the WHERE clause, and both tables want an alias."
  - "NOT EXISTS over the price list is the way to count the feed rows that landed nowhere."
  - "A subquery that returns no rows is null, and the SET clause stores it."
checks:
  - name: "Only the matched rows were written"
    run: cd /home/learner/lab/writing/updatefrom/feed && test -s tag.txt && cat tag.txt
    expect: "UPDATE 2"
  - name: "Two new prices and one old one"
    run: cd /home/learner/lab/writing/updatefrom/feed && test -s after.txt && cat after.txt
    expect: |
      a|11.00
      b|22.00
      c|30.00
  - name: "The feed row that matched nothing"
    run: cd /home/learner/lab/writing/updatefrom/feed && test -s orphan.txt && cat orphan.txt
    expect: "1"
  - name: "What the subquery form did to the unmatched row"
    run: cd /home/learner/lab/writing/updatefrom/feed && test -s wiped.txt && cat wiped.txt
    expect: "c|t"
solution: |
  cd /home/learner/lab/writing/updatefrom/feed
  psql -c "UPDATE xf_price p SET price = f.price FROM xf_feed f WHERE f.sku = p.sku" > tag.txt
  psql -q -tA -F '|' -c "select sku, price from xf_price order by sku" > after.txt
  psql -q -tA -c "select count(*) from xf_feed f where not exists (select 1 from xf_price p where p.sku = f.sku)" > orphan.txt
  psql -q -c "UPDATE xf_price p SET price = (SELECT f.price FROM xf_feed f WHERE f.sku = p.sku)"
  psql -q -tA -F '|' -c "select sku, price is null from xf_price where sku = 'c'" > wiped.txt
```

```task
id: xf-twice
title: "The feed row that arrived twice"
goal: |
  Work in `/home/learner/lab/writing/updatefrom/twice`. Three tables already exist. `xf_p2` is the
  same price list with `a`, `b`, `c` at 10, 20 and 30. `xf_f2` holds two rows for `a`, at 11 and 77,
  and one for `b` at 22. `xf_i2` holds two items, both for sku `a`, with a price of 0.

  Apply the duplicated feed, show that the result was a choice, make it a decision, and record four
  files:

  1. `tag.txt`: the command tag from the naive update of `xf_p2` from `xf_f2`.
  2. `oneof.txt`: one line, `t` or `f`, saying whether the stored price for `a` is one of the two the
     feed offered.
  3. `det.txt`: `sku|price` for every row of `xf_p2` after running the update again against a source
     deduplicated so that the highest price per sku wins.
  4. `fan.txt`: the command tag from updating `xf_i2` from `xf_p2`, joining on sku.
folder: /home/learner/lab/writing/updatefrom/twice
setup: |
  mkdir -p /home/learner/lab/writing/updatefrom/twice
  rm -f /home/learner/lab/writing/updatefrom/twice/*.txt
  psql -q -c "DROP TABLE IF EXISTS xf_p2, xf_f2, xf_i2 CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xf_p2 (sku text PRIMARY KEY, price numeric(8,2))" 2>/dev/null
  psql -q -c "INSERT INTO xf_p2 VALUES ('a', 10.00), ('b', 20.00), ('c', 30.00)" 2>/dev/null
  psql -q -c "CREATE TABLE xf_f2 (sku text, price numeric(8,2))" 2>/dev/null
  psql -q -c "INSERT INTO xf_f2 VALUES ('a', 11.00), ('a', 77.00), ('b', 22.00)" 2>/dev/null
  psql -q -c "CREATE TABLE xf_i2 (id int PRIMARY KEY, sku text, price numeric(8,2))" 2>/dev/null
  psql -q -c "INSERT INTO xf_i2 VALUES (1, 'a', 0), (2, 'a', 0)" 2>/dev/null
hints:
  - "Three matches, two of them for one row, and a row can only be written once."
  - "The IN operator takes a list, which is enough to ask whether the value is one of two."
  - "DISTINCT ON takes the first row per key, so the ORDER BY decides which one that is."
checks:
  - name: "Two rows written out of three matches"
    run: cd /home/learner/lab/writing/updatefrom/twice && test -s tag.txt && cat tag.txt
    expect: "UPDATE 2"
  - name: "The price came from the feed, and that is all you know"
    run: cd /home/learner/lab/writing/updatefrom/twice && test -s oneof.txt && cat oneof.txt
    expect: "t"
  - name: "Now the statement decides"
    run: cd /home/learner/lab/writing/updatefrom/twice && test -s det.txt && cat det.txt
    expect: |
      a|77.00
      b|22.00
      c|30.00
  - name: "One source row, two target rows"
    run: cd /home/learner/lab/writing/updatefrom/twice && test -s fan.txt && cat fan.txt
    expect: "UPDATE 2"
solution: |
  cd /home/learner/lab/writing/updatefrom/twice
  psql -c "UPDATE xf_p2 p SET price = f.price FROM xf_f2 f WHERE f.sku = p.sku" > tag.txt
  psql -q -tA -c "select price in (11.00, 77.00) from xf_p2 where sku = 'a'" > oneof.txt
  psql -q -c "UPDATE xf_p2 p SET price = f.price FROM (SELECT DISTINCT ON (sku) sku, price FROM xf_f2 ORDER BY sku, price DESC) f WHERE f.sku = p.sku"
  psql -q -tA -F '|' -c "select sku, price from xf_p2 order by sku" > det.txt
  psql -c "UPDATE xf_i2 i SET price = p.price FROM xf_p2 p WHERE p.sku = i.sku" > fan.txt
```

```task
id: xf-stale
title: "Deleting the rows another table names"
goal: |
  Work in `/home/learner/lab/writing/updatefrom/stale`. Two tables already exist. `xf_p3 (sku text
  PRIMARY KEY)` holds `a`, `b` and `c`, and `xf_s3 (sku text)` holds `a`, `z` and `b` twice.

  Delete the named rows, then find out what the same statement does without its join condition, and
  record four files:

  1. `del.txt`: the command tag from the delete with a USING clause.
  2. `left.txt`: the skus still in `xf_p3`, one per line, ordered.
  3. `cross.txt`: two lines, the command tag and then a count, from a transaction that runs the same
     delete with no WHERE clause, counts the remaining rows and rolls back. Neither the BEGIN nor the
     ROLLBACK line belongs in the file.
  4. `count.txt`: the number of rows in `xf_p3` once that transaction has rolled back.
folder: /home/learner/lab/writing/updatefrom/stale
setup: |
  mkdir -p /home/learner/lab/writing/updatefrom/stale
  rm -f /home/learner/lab/writing/updatefrom/stale/*.txt
  psql -q -c "DROP TABLE IF EXISTS xf_p3, xf_s3 CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xf_p3 (sku text PRIMARY KEY)" 2>/dev/null
  psql -q -c "INSERT INTO xf_p3 VALUES ('a'), ('b'), ('c')" 2>/dev/null
  psql -q -c "CREATE TABLE xf_s3 (sku text)" 2>/dev/null
  psql -q -c "INSERT INTO xf_s3 VALUES ('a'), ('z'), ('b'), ('b')" 2>/dev/null
hints:
  - "A row named twice in the stale list is still one row to delete."
  - "Feed the four lines of the transaction to psql on its standard input, and filter the two you do not want."
  - "With no condition every remaining row matches every stale row."
checks:
  - name: "The two rows the list named"
    run: cd /home/learner/lab/writing/updatefrom/stale && test -s del.txt && cat del.txt
    expect: "DELETE 2"
  - name: "The one that was never on the list"
    run: cd /home/learner/lab/writing/updatefrom/stale && test -s left.txt && cat left.txt
    expect: "c"
  - name: "What the missing condition would have done"
    run: cd /home/learner/lab/writing/updatefrom/stale && test -s cross.txt && cat cross.txt
    expect: |
      DELETE 1
      0
  - name: "The rollback put it back"
    run: cd /home/learner/lab/writing/updatefrom/stale && test -s count.txt && cat count.txt
    expect: "1"
solution: |
  cd /home/learner/lab/writing/updatefrom/stale
  psql -c "DELETE FROM xf_p3 p USING xf_s3 s WHERE s.sku = p.sku" > del.txt
  psql -q -tA -c "select sku from xf_p3 order by sku" > left.txt
  printf 'BEGIN;\nDELETE FROM xf_p3 USING xf_s3;\nselect count(*) from xf_p3;\nROLLBACK;\n' | psql -tA | grep -v -E 'BEGIN|ROLLBACK' > cross.txt
  psql -q -tA -c "select count(*) from xf_p3" > count.txt
```
