---
id: merge
title: "MERGE"
summary: "The standard's statement for applying a set of changes, which decides per row whether to update, insert, delete or do nothing, says which it did, and refuses the ambiguity an upsert resolves silently."
minutes: 36
objectives:
  - Write a MERGE with a join condition and the three kinds of WHEN clause
  - Use a table, a query or a list of values as the source
  - Handle rows the source does not mention with WHEN NOT MATCHED BY SOURCE
  - Order several WHEN clauses with conditions, including DO NOTHING
  - Read the action taken for each row with merge_action in RETURNING
  - Explain the error a source that matches a target row twice gets
  - Say why MERGE is not a drop-in replacement for ON CONFLICT under concurrency
  - Read the per-action counts out of the plan
  - Name what SQLite and MySQL offer instead
sources:
  - title: "PostgreSQL MERGE"
    url: https://www.postgresql.org/docs/18/sql-merge.html
  - title: "PostgreSQL MERGE examples"
    url: https://www.postgresql.org/docs/18/sql-merge.html#id-1.9.3.148.10
resources:
  - title: "PostgreSQL 15 release notes"
    url: https://www.postgresql.org/docs/release/15.0/
    kind: reference
  - title: "SQLite UPSERT"
    url: https://www.sqlite.org/lang_upsert.html
    kind: reference
---

The upsert in the last lesson answers one question: this row, in or out. MERGE answers a different
one: here is a set of rows, work out what each of them means. It is the statement the SQL standard
defines for the job, it arrived in PostgreSQL 15, and it grew the parts that make it genuinely
useful in 17: a clause for the rows the source never mentioned, and a way to report what it did to
each row.

The shape is a join with a list of verdicts. A target table, a source of rows, an ON condition that
pairs them up, and then WHEN clauses: what to do with a target row the source matched, what to do
with a source row that matched nothing, and what to do with a target row the source has nothing to
say about. Each row of the join takes the first clause that applies to it, and the statement reports
how many rows it touched.

## Two tables and one statement

A stock table and a feed of quantities. The feed knows about three of the products and one the stock
table has never seen.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE" -c "CREATE TABLE mg_stock (sku text PRIMARY KEY, qty int, note text)" -c "INSERT INTO mg_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null)" -c "CREATE TABLE mg_delta (sku text, qty int)" -c "INSERT INTO mg_delta VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)"
$ psql -tA -F '|' -c "select sku, qty from mg_stock order by sku"
a|1
b|2
c|3
$ psql -tA -F '|' -c "select sku, qty from mg_delta order by sku"
a|200
b|10
c|1
d|40
```

The statement reads like a sentence. Merge into the stock table, using the feed, pairing rows by sku,
and when a pair exists take the feed quantity, and when there is no pair insert the feed row.

```console runnable
$ psql -c "MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)"
MERGE 4
$ psql -tA -F '|' -c "select sku, qty from mg_stock order by sku"
a|200
b|10
c|1
d|40
```

Four rows: three updated and one inserted. The tag is `MERGE` and the number is the rows the
statement acted on, with no breakdown, exactly as the upsert's count has no breakdown. What is
different is that the statement said what it meant. There is no conflict here, no constraint being
caught, no row proposed and excluded. The ON condition is a join condition like the one in
[[joins]], and the WHEN clauses are branches over its result.

That is the whole idea, and the rest of this lesson is the parts of it that are not obvious.

## The source is anything that produces rows

A table, a view, a subquery, a CTE or a list of values, aliased and with its columns named.

```console runnable
$ psql -c "MERGE INTO mg_stock t USING (VALUES ('e', 50)) AS s(sku, qty) ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)"
MERGE 1
$ psql -tA -F '|' -c "select sku, qty from mg_stock order by sku"
a|200
b|10
c|1
d|40
e|50
```

One row, inserted, because no stock row has that sku. A list of values is how an application applies
a batch of changes it is holding in memory, and it is the form worth knowing by heart, because it
replaces a loop of statements with one statement, as [[from-application-code]] argues at more length.

## The third kind of row

A join over two tables has three interesting outcomes, not two. There are target rows the source
matched, source rows that matched nothing, and target rows the source said nothing about. The last of
those is what PostgreSQL 17 added, and it is the clause that makes MERGE able to synchronise a table
rather than just add to it.

Here the stock table has a fourth product the feed has never heard of.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE" -c "CREATE TABLE mg_stock (sku text PRIMARY KEY, qty int, note text)" -c "INSERT INTO mg_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null), ('z', 9, null)" -c "CREATE TABLE mg_delta (sku text, qty int)" -c "INSERT INTO mg_delta VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)"
$ psql -c "MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET note = 'in the feed' WHEN NOT MATCHED THEN INSERT (sku, qty, note) VALUES (s.sku, s.qty, 'new') WHEN NOT MATCHED BY SOURCE THEN UPDATE SET note = 'not in the feed'"
MERGE 5
$ psql -tA -F '|' -c "select sku, qty, note from mg_stock order by sku"
a|1|in the feed
b|2|in the feed
c|3|in the feed
d|40|new
z|9|not in the feed
```

Five rows: three matched and updated, one source row inserted with its own note, and one target row
the feed never mentioned, marked as such. Read the three WHEN clauses against the three outcomes and
the statement is a full description of what synchronising means.

`WHEN NOT MATCHED` and `WHEN NOT MATCHED BY TARGET` are the same clause, and the longer spelling is
worth writing when the statement also has a BY SOURCE clause, so that the pair reads as a pair.

The clause that really matters for synchronising is the one that deletes.

```console runnable
$ psql -c "MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN NOT MATCHED BY SOURCE THEN DELETE"
MERGE 1
$ psql -tA -F '|' -c "select sku, qty, note from mg_stock order by sku"
a|1|in the feed
b|2|in the feed
c|3|in the feed
d|40|new
```

One row, and the product the feed had stopped listing is gone. Put those four clauses in one
statement and you have the whole of a mirror: rows that changed are updated, rows that appeared are
inserted, rows that vanished are deleted, and nothing else in the table is touched. Doing that with
separate statements means three passes, three snapshots and a window in the middle where the table is
half synchronised.

A word of caution about the delete: it fires for every target row the source does not mention, which
means a truncated or half loaded source table deletes everything. The condition that protects you is
a count on the source before the statement runs, not anything the statement itself can offer.

## The clauses are tried in order

A WHEN clause can carry a condition of its own, and the first clause whose kind and condition both
match is the one that runs. That makes a MERGE a small decision table, read top to bottom.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE" -c "CREATE TABLE mg_stock (sku text PRIMARY KEY, qty int, note text)" -c "INSERT INTO mg_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null)" -c "CREATE TABLE mg_delta (sku text, qty int)" -c "INSERT INTO mg_delta VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)"
$ psql -c "MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN MATCHED AND s.qty > 100 THEN DELETE WHEN MATCHED AND s.qty > 5 THEN UPDATE SET qty = s.qty WHEN MATCHED THEN DO NOTHING WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)"
MERGE 3
$ psql -tA -F '|' -c "select sku, qty from mg_stock order by sku"
b|10
c|3
d|40
```

Four pairs and three rows acted on. The feed's 200 for `a` was over the first clause's threshold, so
that row was deleted rather than updated. The 10 for `b` fell through to the second clause and became
an update. The 1 for `c` reached the third clause, DO NOTHING, which is a real action meaning leave
this row alone and do not try the clauses below. And `d` matched nothing, so it was inserted.

Two things to take from that. The count is three, not four, because DO NOTHING is not counted as
acting on a row. And the order of the clauses is the logic: put the general MATCHED clause above the
specific one and the specific one can never fire, with nothing to warn you, exactly like an
unreachable branch in code.

## What each row got

PostgreSQL 17 added RETURNING to MERGE, and with it a function that says which clause ran for the
row being returned.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE" -c "CREATE TABLE mg_stock (sku text PRIMARY KEY, qty int, note text)" -c "INSERT INTO mg_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null)" -c "CREATE TABLE mg_delta (sku text, qty int)" -c "INSERT INTO mg_delta VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)"
$ psql -q -tA -F '|' -c "WITH m AS (MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN MATCHED AND s.qty > 100 THEN DELETE WHEN MATCHED AND s.qty > 5 THEN UPDATE SET qty = s.qty WHEN MATCHED THEN DO NOTHING WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty) RETURNING merge_action() AS act, s.sku AS sku, t.qty AS qty) SELECT act, sku, qty FROM m ORDER BY sku"
DELETE|a|1
UPDATE|b|10
INSERT|d|40
```

Three rows and three verdicts, in a statement wrapped in a CTE so the output can be ordered. This is
the thing the upsert could not do without reaching for a system column: a per row report of what
happened, as a documented interface. `merge_action()` returns INSERT, UPDATE or DELETE as text, and
it is only callable inside the RETURNING list of a MERGE.

Notice which rows came back. The row that got DO NOTHING is not there at all, and for the deleted row
`t.qty` is the value the row held before it went. Both source and target columns are available, which
makes a RETURNING list over a MERGE the natural place to build an audit record.

## The row the source matches twice

A feed that mentions the same product twice is the error case that separates MERGE from everything
else in this module.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE" -c "CREATE TABLE mg_stock (sku text PRIMARY KEY, qty int, note text)" -c "INSERT INTO mg_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null)" -c "CREATE TABLE mg_delta (sku text, qty int)" -c "INSERT INTO mg_delta VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)"
$ psql -q -c "INSERT INTO mg_delta VALUES ('b', 11)"
$ psql -c "MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" 2>&1 | head -2
ERROR:  MERGE command cannot affect row a second time
HINT:  Ensure that not more than one source row matches any one target row.
$ psql -tA -F '|' -c "select sku, qty from mg_stock order by sku"
a|1
b|2
c|3
```

Cannot affect row a second time, a hint that names the cause, and a table that has not changed at
all. Compare the three statements this module has shown for the same mistake. An UPDATE with a FROM
clause picks one of the two source rows, silently, and you cannot tell which. An upsert refuses it,
with the same sort of message, when the duplicate is in the rows being inserted. MERGE refuses it
whenever two source rows reach one target row, which is the broadest check of the three and the
reason to prefer MERGE for applying a feed you do not control.

The fix is the same in all three cases: make the source unique on the join key before it reaches the
statement, with `DISTINCT ON` or an aggregate or a unique index on the staging table.

## The row with no clause for it

Every WHEN clause is optional, and a row that no clause covers is simply left alone.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE" -c "CREATE TABLE mg_stock (sku text PRIMARY KEY, qty int, note text)" -c "INSERT INTO mg_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null)" -c "CREATE TABLE mg_delta (sku text, qty int)" -c "INSERT INTO mg_delta VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)"
$ psql -c "MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)"
MERGE 1
$ psql -tA -F '|' -c "select sku, qty from mg_stock order by sku"
a|1
b|2
c|3
d|40
```

One row. The three matched pairs had no MATCHED clause to fall into, so nothing happened to them, and
no error says so. That is a MERGE that only inserts, which is a useful statement, and it is also the
shape of a MERGE that was supposed to update and lost its clause in a refactor. The count is the only
witness.

## It is not an upsert

MERGE looks like a safer ON CONFLICT and it is not the same thing, because the two decide
differently. ON CONFLICT asks the index, at the moment of writing, whether this key is taken. MERGE
evaluates a join against its snapshot and then does what the verdict says. If the ON condition fails
to pair a source row with a target row that does exist, MERGE takes the NOT MATCHED branch and tries
to insert, and the constraint stops it.

Here the ON condition is deliberately impossible, which is exactly what a concurrent insert from
another session produces.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE" -c "CREATE TABLE mg_stock (sku text PRIMARY KEY, qty int, note text)" -c "INSERT INTO mg_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null)" -c "CREATE TABLE mg_delta (sku text, qty int)" -c "INSERT INTO mg_delta VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)"
$ psql -c "MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku AND false WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "mg_stock_pkey"
DETAIL:  Key (sku)=(a) already exists.
```

A duplicate key error out of a statement whose whole purpose was to avoid one. Under the default
isolation level, as [[isolation-levels]] describes it, a MERGE that paired nothing because another
transaction had not committed yet will insert and fail the same way. The documentation says so
plainly: MERGE does not prevent the unique violation, and the application has to be prepared to
retry.

There is also no way to borrow the upsert's machinery inside it.

```console runnable
$ psql -c "MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty) ON CONFLICT DO NOTHING" 2>&1 | head -3
ERROR:  syntax error at or near "ON"
LINE 1: ...CHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty) ON CONFLIC...
                                                             ^
```

A syntax error at the ON, because the INSERT inside a MERGE is an action, not a statement, and it
takes no ON CONFLICT clause. So the choice is a real one. For one row arriving from a request,
concurrently, use ON CONFLICT, which cannot lose that race. For a set of changes applied in a batch,
where the source is yours and the per row verdicts matter, use MERGE and retry the whole statement if
it loses one.

## A view as the target

The target can be an auto-updatable view, which is more than the upsert offers.

```console runnable
$ psql -q -c "CREATE VIEW mg_live AS SELECT sku, qty, note FROM mg_stock WHERE qty > 0"
$ psql -c "MERGE INTO mg_live t USING mg_delta s ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" 2>&1 | head -3
MERGE 4
```

Four rows through the view. The rules in [[views]] apply: the view has to be auto-updatable, and a
row inserted through it can land outside what the view can see unless the view was declared with a
check option. A view with INSTEAD OF triggers works too, with the usual caveat that the triggers have
to cover every action the MERGE can take.

## The plan

The per action counts the tag will not give you are in the plan.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE" -c "CREATE TABLE mg_stock (sku text PRIMARY KEY, qty int, note text)" -c "INSERT INTO mg_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null)" -c "CREATE TABLE mg_delta (sku text, qty int)" -c "INSERT INTO mg_delta VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)"
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) MERGE INTO mg_stock t USING mg_delta s ON t.sku = s.sku WHEN MATCHED AND s.qty > 100 THEN DELETE WHEN MATCHED AND s.qty > 5 THEN UPDATE SET qty = s.qty WHEN MATCHED THEN DO NOTHING WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" 2>&1 | head -7
                             QUERY PLAN
---------------------------------------------------------------------
 Merge on mg_stock t (actual rows=0.00 loops=1)
   Tuples: inserted=1 updated=1 deleted=1 skipped=1
   ->  Hash Left Join (actual rows=4.00 loops=1)
         Hash Cond: (s.sku = t.sku)
         ->  Seq Scan on mg_delta s (actual rows=4.00 loops=1)
```

Inserted, updated, deleted and skipped, one number each, and the skipped one is the DO NOTHING row
the count left out. Below the Merge node is the join, which is a left join from the source to the
target: every source row, with its target row when there is one. That is how the NOT MATCHED branch
gets its rows, and reading it as [[explain-and-the-planner]] reads a plan is how you find out that
the join over a million row source is a nested loop.

A right join appears instead when the statement has a BY SOURCE clause, because then the target rows
with no source row have to come out of the join too.

## Other engines

Neither of the two engines beside this one has MERGE at all.

```console runnable
$ rm -f ~/lab/mg.db
$ sqlite3 ~/lab/mg.db "create table t (k int primary key, v int); create table s (k int, v int); merge into t using s on t.k = s.k when matched then update set v = s.v;" 2>&1 | head -3
Error: in prepare, near "merge": syntax error
  merge into t using s on t.k = s.k when matched then update set v = s.v;
  ^--- error here
```

A syntax error with the caret under the first word. SQLite's answer is the upsert of the last lesson,
which covers the matched and not matched cases and leaves the rest to separate statements.

```console runnable
$ mysql learner -e "drop table if exists mg_t, mg_s;"
$ mysql learner -e "create table mg_t (k int primary key, v int); create table mg_s (k int, v int);"
$ mysql learner -e "merge into mg_t t using mg_s s on t.k = s.k when matched then update set v = s.v;" 2>&1 | head -2
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'merge into mg_t t using mg_s s on t.k = s.k when matched then update set v = s.v' at line 1
$ mysql learner -e "drop table if exists mg_t, mg_s;"
```

Error 1064 again, the parser's one complaint. MySQL's answer is `ON DUPLICATE KEY UPDATE`, also from
the last lesson, with the same restriction and the same per row count quirk.

So MERGE is the portable statement in the sense that the standard defines it and the big server
engines implement it, and it is not the portable statement in the sense of running everywhere, which
[[other-engines]] is the lesson for. Oracle, SQL Server and DB2 have had it for years, with their own
differences around the NOT MATCHED BY SOURCE clause, which arrived in the standard late.

## Putting it away

```console runnable
$ psql -q -c "DROP VIEW IF EXISTS mg_live" -c "DROP TABLE IF EXISTS mg_stock, mg_delta CASCADE"
$ rm -f ~/lab/mg.db
```

Four things to carry out of this lesson. MERGE is one statement over two tables, and the ON condition
is a join condition, which is why every warning about join conditions in [[joins]] applies to it. The
WHEN clauses are tried in order and the first one whose condition holds decides the row, so a bare
WHEN MATCHED at the top makes every clause under it unreachable. The count is rows acted on, and the
rows that fell to DO NOTHING or to no clause at all are invisible in it, so merge_action in a
RETURNING list is the only way to learn what happened row by row. And it is not an upsert, because
nothing arbitrates on an index. A row the ON condition did not pair is inserted, and if it is there
after all, you get a duplicate key error rather than an update, which is a thing to think about
alongside [[isolation-levels]] and the retry loop in [[from-application-code]].

```quiz
id: mg-count
question: "A MERGE over a four row source reports MERGE 3. What do you know about the fourth row?"
options:
  - text: "It was skipped, either by a DO NOTHING clause or because no clause matched it"
    correct: true
  - text: "It failed, and the other three were committed"
    correct: false
  - text: "It was counted under a different tag in the same output"
    correct: false
  - text: "It matched two target rows and was therefore counted once"
    correct: false
explain: "The number after MERGE is rows inserted plus rows updated plus rows deleted. A row that fell to DO NOTHING, and a row that matched no clause at all, are both complete successes that changed nothing, and neither appears in the count. The statement is still atomic, so nothing failed and nothing was left half done. If you need the fourth row accounted for, put merge_action in a RETURNING list, where DO NOTHING rows are still absent but every acted row names its action."
```

```quiz
id: mg-order
question: "Why does WHEN MATCHED THEN DO NOTHING have to come after the conditional MATCHED clauses?"
options:
  - text: "The clauses are tried in order and the first matching one wins, so an unconditional clause ends the search"
    correct: true
  - text: "DO NOTHING is only legal as the last clause in the statement"
    correct: false
  - text: "The planner reorders them by selectivity, so the written order is a hint"
    correct: false
  - text: "It does not matter, because DO NOTHING changes nothing either way"
    correct: false
explain: "For each row the server walks the clauses of the matching kind from top to bottom and takes the first whose condition is true. An unconditional clause is true for every row, so everything below it is dead code the server will never reach. Order the specific conditions first and keep the catch-all last, exactly as with a CASE expression."
```

```quiz
id: mg-nomatch
question: "A target row the source does not mention, in a MERGE with no BY SOURCE clause. What happens to it?"
options:
  - text: "Nothing, and that is not an error"
    correct: true
  - text: "It is deleted, since the source is the authority"
    correct: false
  - text: "The statement fails, because every row needs a clause"
    correct: false
  - text: "It is updated to its default values"
    correct: false
explain: "MERGE drives off the source. A target row the join did not pair is simply not visited, which is what you want when the feed is a set of changes rather than a full snapshot. WHEN NOT MATCHED BY SOURCE is the clause that visits those rows, and it is the clause to reach for when the source is a snapshot and absence means gone."
```

```quiz
id: mg-bysource
question: "Which rows does WHEN NOT MATCHED BY SOURCE see?"
options:
  - text: "Target rows the ON condition paired with no source row"
    correct: true
  - text: "Source rows the ON condition paired with no target row"
    correct: false
  - text: "Rows in neither table, which is why the clause is rarely used"
    correct: false
  - text: "Target rows whose source row failed the conditions on every other clause"
    correct: false
explain: "The plain NOT MATCHED clause is about source rows with no target row, which is the insert case. BY SOURCE is its mirror, target rows with no source row, which is the delete or the mark-as-gone case. Both names read as the standard wrote them, and the trick to remembering which is which is that the unqualified one is the one MERGE has always had."
```

```quiz
id: mg-twice
question: "One source row matches a target row that another source row already updated. What does the server do?"
options:
  - text: "It fails the whole statement with a message about affecting a row a second time"
    correct: true
  - text: "It applies both in order, so the last one wins"
    correct: false
  - text: "It skips the second one and reports the first in the count"
    correct: false
  - text: "It fails only if the two assignments disagree"
    correct: false
explain: "A target row may be acted on at most once per MERGE. Two source rows for the same target is ambiguity the server will not resolve for you, so it raises an error and the HINT says plainly that no more than one source row may match any one target row. The fix is in the source: deduplicate it with DISTINCT ON or an aggregate, and decide on purpose which of the duplicates you meant."
```

```quiz
id: mg-upsert
question: "Why is MERGE not a drop-in replacement for INSERT ... ON CONFLICT?"
options:
  - text: "Nothing arbitrates on an index, so a row that arrives between the join and the insert is a duplicate key error"
    correct: true
  - text: "MERGE cannot insert, only update and delete"
    correct: false
  - text: "MERGE takes a table lock, so concurrency is not a question"
    correct: false
  - text: "They are the same statement with different syntax"
    correct: false
explain: "ON CONFLICT lets the unique index detect the conflict at insert time, which is what makes it atomic against other sessions. MERGE decides matched or not matched from the join, and then does what the clause says. Under concurrency the decision can be stale, and the insert hits the index without any instruction about what to do there. MERGE is the statement for applying a batch you own; ON CONFLICT is the statement for a row that may be racing another session."
```

```quiz
id: mg-action
question: "What does merge_action return, and which rows is it missing?"
options:
  - text: "INSERT, UPDATE or DELETE per acted row, and rows that did nothing are absent entirely"
    correct: true
  - text: "The count of each action, as one row per action"
    correct: false
  - text: "The name of the WHEN clause that fired"
    correct: false
  - text: "MATCHED or NOT MATCHED, which is why the action still has to be inferred"
    correct: false
explain: "It is a function legal only in the RETURNING list of a MERGE, and it says what happened to the row it is returning. A row that fell to DO NOTHING produced no returned row, so it cannot appear. The returning list can also read columns from both tables, which is how a log of what a feed did gets written in the same statement that applied it, usually by wrapping the MERGE in a CTE."
```

```quiz
id: mg-source
question: "Which of these cannot be the source of a MERGE?"
options:
  - text: "Another MERGE, since a data-modifying statement cannot be a source"
    correct: true
  - text: "A VALUES list with a column alias"
    correct: false
  - text: "A subquery with a WHERE clause"
    correct: false
  - text: "A view, or a CTE defined on the same statement"
    correct: false
explain: "The source is a query, so anything that produces rows and can be named will do, which is how a feed arrives as a VALUES list, as a staging table, as a filtered subquery or as a CTE. What it may not be is another data-modifying statement, and the target may not be a CTE either. Keep the source read-only and the one statement that writes is the MERGE itself."
```

```quiz
id: mg-engines
question: "You need the same apply-a-feed logic on PostgreSQL, SQLite and MySQL. What travels?"
options:
  - text: "Nothing at the statement level, because only PostgreSQL has MERGE, and the other two need their own upsert"
    correct: true
  - text: "MERGE, since the standard defines it and all three implement it"
    correct: false
  - text: "MERGE on PostgreSQL and SQLite, with only MySQL needing a rewrite"
    correct: false
  - text: "The clauses travel, only the keyword MERGE differs"
    correct: false
explain: "SQLite reports a syntax error near merge and MySQL reports error 1064, because neither has the statement at all. Both have an upsert, ON CONFLICT in SQLite and ON DUPLICATE KEY UPDATE in MySQL, which covers the matched and not matched cases and nothing else. A delete branch becomes a second statement there. The engines with MERGE are the large commercial ones and PostgreSQL."
```

```mistakes
- mistake: "Putting an unconditional WHEN MATCHED first"
  fix: "Every conditional MATCHED clause under it is unreachable, and the server will not warn you. The clauses are tried in order and the first match wins, so write the narrow conditions first and the catch-all last. A statement that mysteriously treats every matched row the same way usually has a bare clause at the top."
- mistake: "Reading the count to find out what the statement did"
  fix: "MERGE n is inserts plus updates plus deletes, with no breakdown and with skipped rows missing entirely. Three inserts and one delete look exactly like four updates. Put merge_action in a RETURNING list, wrap the statement in a CTE if the rows need to be aggregated, and log from that."
- mistake: "Using MERGE where ON CONFLICT belongs"
  fix: "MERGE decides from the join and then obeys the clause, so a row inserted by another session between those two moments becomes a duplicate key error. For a row that may be racing another writer, use the upsert and let the index arbitrate. For a batch you own, MERGE is the better statement because it can delete too."
- mistake: "Sending a source that contains the same key twice"
  fix: "The statement fails with a message about affecting a row a second time, and nothing is applied. Deduplicate in the source query, with DISTINCT ON over an ordering that says which duplicate wins, or with an aggregate that combines them. Discovering this in production means the feed repeated itself for the first time at the worst moment."
- mistake: "Expecting a target row with no clause to be an error"
  fix: "It is a success that changed nothing. MERGE drives off the source, so target rows the join did not pair are never visited. If absence in the source should mean deletion, say so with WHEN NOT MATCHED BY SOURCE, and be sure the source really is a full snapshot before you do."
- mistake: "Confusing NOT MATCHED with NOT MATCHED BY SOURCE"
  fix: "The first is a source row with no target row, which inserts. The second is a target row with no source row, which deletes or marks. Writing the wrong one gives you a statement that compiles, runs, reports a plausible count and does the opposite of what you meant on exactly the rows you were not watching."
- mistake: "Forgetting the ON condition is a join condition"
  fix: "An ON condition that is too loose pairs rows that should not be paired, and one that is too tight makes existing rows look new, which then collide on the primary key. Give the pairing the same attention as a join: check it with a plain SELECT first, and count the rows on both sides that do not pair."
- mistake: "Assuming the clauses can reference the other table freely"
  fix: "A MATCHED clause sees both rows, so an assignment can combine them. A NOT MATCHED clause has no target row, so a column of the target is null there and the insert has only the source to work from. Expressions written for one kind of clause often make no sense in the other."
- mistake: "Reaching for ON CONFLICT inside a MERGE"
  fix: "It is a syntax error. The two statements are alternatives, not layers, and there is no way to ask MERGE to let the index arbitrate its insert. If the insert branch needs to survive a concurrent arrival, the insert branch belongs in its own statement."
- mistake: "Writing MERGE in code that has to run on SQLite or MySQL"
  fix: "Neither has the statement, so this is a syntax error on the other engine rather than a slow path. Decide early which engines the code supports; if MERGE is on the list for one of them only, keep the apply step behind a function with one implementation per engine and test both."
```

## Practice

```task
id: xm-apply
title: "One statement, two tables"
goal: |
  Work in `/home/learner/lab/writing/merge/apply`. Two tables already exist. `xm_stock (sku text
  PRIMARY KEY, qty int, note text)` holds `a` at 1, `b` at 2 and `c` at 3, all with a null note.
  `xm_delta (sku text, qty int)` holds `a` at 10 and `d` at 40.

  Apply the feed and record four files:

  1. `tag.txt`: the command tag from a MERGE that updates the quantity of a matched row from the
     feed and inserts a sku and quantity the stock does not have.
  2. `rows.txt`: `sku|qty` for every row of the stock table, ordered by sku.
  3. `vals.txt`: the command tag from the same statement whose source is a literal row for sku `e`
     at 50 rather than a table.
  4. `only.txt`: the command tag from running the original feed again through a statement whose only
     clause is the not matched one.
folder: /home/learner/lab/writing/merge/apply
setup: |
  mkdir -p /home/learner/lab/writing/merge/apply
  rm -f /home/learner/lab/writing/merge/apply/*.txt
  psql -q -c "DROP TABLE IF EXISTS xm_stock, xm_delta CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xm_stock (sku text PRIMARY KEY, qty int, note text)" 2>/dev/null
  psql -q -c "INSERT INTO xm_stock VALUES ('a', 1, null), ('b', 2, null), ('c', 3, null)" 2>/dev/null
  psql -q -c "CREATE TABLE xm_delta (sku text, qty int)" 2>/dev/null
  psql -q -c "INSERT INTO xm_delta VALUES ('a', 10), ('d', 40)" 2>/dev/null
hints:
  - "The target takes an alias, the source takes an alias, and the ON condition joins them."
  - "A literal source needs a column alias, as in AS s(sku, qty)."
  - "After the first statement there is nothing left for a not matched clause to do."
checks:
  - name: "One updated and one inserted"
    run: cd /home/learner/lab/writing/merge/apply && test -s tag.txt && cat tag.txt
    expect: "MERGE 2"
  - name: "The row the feed never mentioned is untouched"
    run: cd /home/learner/lab/writing/merge/apply && test -s rows.txt && cat rows.txt
    expect: |
      a|10
      b|2
      c|3
      d|40
  - name: "A literal row is a source"
    run: cd /home/learner/lab/writing/merge/apply && test -s vals.txt && cat vals.txt
    expect: "MERGE 1"
  - name: "Nothing left to insert"
    run: cd /home/learner/lab/writing/merge/apply && test -s only.txt && cat only.txt
    expect: "MERGE 0"
solution: |
  cd /home/learner/lab/writing/merge/apply
  psql -c "MERGE INTO xm_stock t USING xm_delta s ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" > tag.txt
  psql -q -tA -F '|' -c "select sku, qty from xm_stock order by sku" > rows.txt
  psql -c "MERGE INTO xm_stock t USING (VALUES ('e', 50)) AS s(sku, qty) ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" > vals.txt
  psql -c "MERGE INTO xm_stock t USING xm_delta s ON t.sku = s.sku WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" > only.txt
```

```task
id: xm-actions
title: "Four clauses, one feed"
goal: |
  Work in `/home/learner/lab/writing/merge/actions`. Two pairs of tables already exist, each pair
  identical in shape and contents. `xm_s2` and `xm_s3` are `(sku text PRIMARY KEY, qty int)` holding
  `a` at 1, `b` at 2 and `c` at 3. `xm_d2` and `xm_d3` are `(sku text, qty int)` holding `a` at 200,
  `b` at 10, `c` at 1 and `d` at 40.

  Write one MERGE with four clauses, in this order: a matched row whose feed quantity is above 100
  is deleted, a matched row whose feed quantity is above 5 takes the feed quantity, any other
  matched row does nothing, and an unmatched row is inserted. Record four files:

  1. `tag.txt`: the command tag from running that statement against `xm_s2` and `xm_d2`.
  2. `rows.txt`: `sku|qty` for every row of `xm_s2`, ordered by sku.
  3. `acts.txt`: `action|sku|qty` for each row the same statement acted on against `xm_s3` and
     `xm_d3`, taking the sku from the source and the quantity from the target, ordered by sku.
  4. `none.txt`: the command tag from a second statement over `xm_s2` and `xm_d2` whose only clause
     is a matched row that does nothing.
folder: /home/learner/lab/writing/merge/actions
setup: |
  mkdir -p /home/learner/lab/writing/merge/actions
  rm -f /home/learner/lab/writing/merge/actions/*.txt
  psql -q -c "DROP TABLE IF EXISTS xm_s2, xm_d2, xm_s3, xm_d3 CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xm_s2 (sku text PRIMARY KEY, qty int)" -c "CREATE TABLE xm_d2 (sku text, qty int)" 2>/dev/null
  psql -q -c "INSERT INTO xm_s2 VALUES ('a', 1), ('b', 2), ('c', 3)" -c "INSERT INTO xm_d2 VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)" 2>/dev/null
  psql -q -c "CREATE TABLE xm_s3 (sku text PRIMARY KEY, qty int)" -c "CREATE TABLE xm_d3 (sku text, qty int)" 2>/dev/null
  psql -q -c "INSERT INTO xm_s3 VALUES ('a', 1), ('b', 2), ('c', 3)" -c "INSERT INTO xm_d3 VALUES ('a', 200), ('b', 10), ('c', 1), ('d', 40)" 2>/dev/null
hints:
  - "Four rows in the feed and one of them does nothing, so the count is not four."
  - "merge_action is legal only in the RETURNING list of a MERGE, and a CTE lets you order it."
  - "A clause that does nothing acts on no rows, whatever the join found."
checks:
  - name: "The skipped row is missing from the count"
    run: cd /home/learner/lab/writing/merge/actions && test -s tag.txt && cat tag.txt
    expect: "MERGE 3"
  - name: "One gone, one raised, one left alone, one new"
    run: cd /home/learner/lab/writing/merge/actions && test -s rows.txt && cat rows.txt
    expect: |
      b|10
      c|3
      d|40
  - name: "Each row names its action"
    run: cd /home/learner/lab/writing/merge/actions && test -s acts.txt && cat acts.txt
    expect: |
      DELETE|a|1
      UPDATE|b|10
      INSERT|d|40
  - name: "Doing nothing counts for nothing"
    run: cd /home/learner/lab/writing/merge/actions && test -s none.txt && cat none.txt
    expect: "MERGE 0"
solution: |
  cd /home/learner/lab/writing/merge/actions
  psql -c "MERGE INTO xm_s2 t USING xm_d2 s ON t.sku = s.sku WHEN MATCHED AND s.qty > 100 THEN DELETE WHEN MATCHED AND s.qty > 5 THEN UPDATE SET qty = s.qty WHEN MATCHED THEN DO NOTHING WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" > tag.txt
  psql -q -tA -F '|' -c "select sku, qty from xm_s2 order by sku" > rows.txt
  psql -q -tA -F '|' -c "WITH m AS (MERGE INTO xm_s3 t USING xm_d3 s ON t.sku = s.sku WHEN MATCHED AND s.qty > 100 THEN DELETE WHEN MATCHED AND s.qty > 5 THEN UPDATE SET qty = s.qty WHEN MATCHED THEN DO NOTHING WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty) RETURNING merge_action() AS act, s.sku AS sku, t.qty AS qty) SELECT act, sku, qty FROM m ORDER BY sku" > acts.txt
  psql -c "MERGE INTO xm_s2 t USING xm_d2 s ON t.sku = s.sku WHEN MATCHED THEN DO NOTHING" > none.txt
```

```task
id: xm-refused
title: "The three refusals"
goal: |
  Work in `/home/learner/lab/writing/merge/refused`. Four tables and one view already exist.
  `xm_s4 (sku text PRIMARY KEY, qty int)` holds `a` at 1 and `b` at 2, and `xm_d4 (sku text, qty
  int)` holds sku `b` twice, at 10 and at 11. `xm_s5` has the same shape and contents as `xm_s4`,
  `xm_d5` holds `a` at 200 and `d` at 40, and the view `xm_live` selects the sku and quantity of
  every row of `xm_s5` whose quantity is above zero.

  Each file below holds the output of a statement that updates a matched row from the feed and
  inserts an unmatched one. Record four files:

  1. `twice.txt`: the first two lines from running it against `xm_s4` and `xm_d4`.
  2. `dup.txt`: the first two lines from running it against `xm_s5` and `xm_d5` with the ON
     condition weakened by an AND false, so that no row is ever matched.
  3. `noconf.txt`: the first line from running it against `xm_s5` and `xm_d5` with an ON CONFLICT
     DO NOTHING clause added to the end, in the hope of surviving the collision above.
  4. `view.txt`: the command tag from running it against the view and `xm_d5`.
folder: /home/learner/lab/writing/merge/refused
setup: |
  mkdir -p /home/learner/lab/writing/merge/refused
  rm -f /home/learner/lab/writing/merge/refused/*.txt
  psql -q -c "DROP VIEW IF EXISTS xm_live" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xm_s4, xm_d4, xm_s5, xm_d5 CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xm_s4 (sku text PRIMARY KEY, qty int)" -c "CREATE TABLE xm_d4 (sku text, qty int)" 2>/dev/null
  psql -q -c "INSERT INTO xm_s4 VALUES ('a', 1), ('b', 2)" -c "INSERT INTO xm_d4 VALUES ('b', 10), ('b', 11)" 2>/dev/null
  psql -q -c "CREATE TABLE xm_s5 (sku text PRIMARY KEY, qty int)" -c "CREATE TABLE xm_d5 (sku text, qty int)" 2>/dev/null
  psql -q -c "INSERT INTO xm_s5 VALUES ('a', 1), ('b', 2)" -c "INSERT INTO xm_d5 VALUES ('a', 200), ('d', 40)" 2>/dev/null
  psql -q -c "CREATE VIEW xm_live AS SELECT sku, qty FROM xm_s5 WHERE qty > 0" 2>/dev/null
hints:
  - "Two feed rows for one stored row is the ambiguity the server will not resolve."
  - "A statement that matches nothing inserts everything, including the rows that are there."
  - "An auto-updatable view is a target like any other."
checks:
  - name: "One target row, one action"
    run: cd /home/learner/lab/writing/merge/refused && test -s twice.txt && cat twice.txt
    expect: |
      ERROR:  MERGE command cannot affect row a second time
      HINT:  Ensure that not more than one source row matches any one target row.
  - name: "The insert meets the index with no instructions"
    run: cd /home/learner/lab/writing/merge/refused && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xm_s5_pkey"
      DETAIL:  Key (sku)=(a) already exists.
  - name: "The two statements do not nest"
    run: cd /home/learner/lab/writing/merge/refused && test -s noconf.txt && cat noconf.txt
    expect: 'ERROR:  syntax error at or near "ON"'
  - name: "A view is a target"
    run: cd /home/learner/lab/writing/merge/refused && test -s view.txt && cat view.txt
    expect: "MERGE 2"
solution: |
  cd /home/learner/lab/writing/merge/refused
  psql -c "MERGE INTO xm_s4 t USING xm_d4 s ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" 2>&1 | head -2 > twice.txt
  psql -c "MERGE INTO xm_s5 t USING xm_d5 s ON t.sku = s.sku AND false WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" 2>&1 | head -2 > dup.txt
  psql -c "MERGE INTO xm_s5 t USING xm_d5 s ON t.sku = s.sku WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty) ON CONFLICT DO NOTHING" 2>&1 | head -1 > noconf.txt
  psql -c "MERGE INTO xm_live t USING xm_d5 s ON t.sku = s.sku WHEN MATCHED THEN UPDATE SET qty = s.qty WHEN NOT MATCHED THEN INSERT (sku, qty) VALUES (s.sku, s.qty)" > view.txt
```
