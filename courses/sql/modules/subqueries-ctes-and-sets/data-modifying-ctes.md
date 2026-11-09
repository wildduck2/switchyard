---
id: data-modifying-ctes
title: "Data-modifying CTEs"
summary: "A CTE that writes: DELETE ... RETURNING feeding an INSERT so that rows move in one statement, why RETURNING is the only way to read the result, the write that runs although nothing references it, the one snapshot every part of the statement sees, several writes in a single statement, the two ways parts of one statement can fight over a row, the top-level-only rule, the Insert and Delete nodes in the plan, and the two engines that reject the whole idea."
minutes: 25
objectives:
  - Write a CTE whose body is an INSERT, UPDATE or DELETE with RETURNING
  - Move rows between two tables in a single statement
  - Explain why a data-modifying CTE runs even when nothing references it
  - State what snapshot each part of such a statement sees
  - Predict what happens when two parts modify the same row
  - Place the WITH correctly, including inside an INSERT
  - Read the Insert, Delete and CTE Scan nodes in the plan
sources:
  - title: "PostgreSQL data-modifying statements in WITH"
    url: https://www.postgresql.org/docs/18/queries-with.html
  - title: "PostgreSQL INSERT"
    url: https://www.postgresql.org/docs/18/sql-insert.html
resources:
  - title: "PostgreSQL DELETE"
    url: https://www.postgresql.org/docs/18/sql-delete.html
    kind: reference
---

A CTE does not have to be a `SELECT`. It can be an `INSERT`, an `UPDATE`, a `DELETE` or a `MERGE`,
and with `RETURNING` it hands the rows it touched to the rest of the statement. That turns `WITH`
into a one-statement pipeline: take these rows out of here, put them over there, and tell me what
moved.

It is the right tool for a small number of jobs — archiving, moving rows between tables, logging
what a write did — and it comes with rules that no other part of SQL has. Everything in it happens
in one statement, against one snapshot, in an order you do not control.

## Two tables

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS archive CASCADE" -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "CREATE TABLE archive (id int PRIMARY KEY, body text)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -c "select * from inbox order by id"
 id | body | done 
----+------+------
  1 | ping | t
  2 | pong | f
  3 | echo | t
  4 | tick | f
(4 rows)
```

Two of the four are done. The job is to move those two into `archive` and leave the rest.

## Moving rows in one statement

```console runnable
$ psql -c "with moved as (delete from inbox where done returning id, body) insert into archive (id, body) select id, body from moved"
INSERT 0 2
$ psql -c "select * from inbox order by id"
 id | body | done 
----+------+------
  2 | pong | f
  4 | tick | f
(2 rows)
$ psql -c "select * from archive order by id"
 id | body 
----+------
  1 | ping
  3 | echo
(2 rows)
```

One statement, two tables changed, and no window in between where a row exists in both places or in
neither. Done without a CTE this is a `SELECT`, an `INSERT` and a `DELETE`, which needs an explicit
transaction to be safe and still has to repeat the `WHERE` clause twice — and the second copy of
that clause is where the bug lives, because the rows it matches at `DELETE` time may not be the rows
the `INSERT` copied.

The command tag reads `INSERT 0 2`, because the outermost statement is the `INSERT`. The `DELETE`
inside the CTE reports nothing; it is not the statement, it is a part of one. If you want to see
what moved, start from the same four rows again and put `RETURNING` on the outer statement too:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS archive CASCADE" -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "CREATE TABLE archive (id int PRIMARY KEY, body text)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -c "with moved as (delete from inbox where done returning id, body) insert into archive (id, body) select id, body from moved returning id, body"
 id | body 
----+------
  1 | ping
  3 | echo
(2 rows)

INSERT 0 2
```

The rows come first and the tag after, which is how `psql` prints any `RETURNING`.

An `INSERT` reads the same way, and its `RETURNING` is the only way to learn the ids a sequence
generated:

```console runnable
$ psql -c "with new_rows as (insert into inbox (id, body) values (9,'nine'),(10,'ten') returning id, body) select * from new_rows order by id"
 id | body 
----+------
  9 | nine
 10 | ten
(2 rows)
```

## RETURNING is the whole interface

A data-modifying CTE without `RETURNING` has no columns, and asking for them is an error rather
than an empty result:

```console runnable
$ psql -c "with d as (delete from inbox where id = 1) select * from d"
ERROR:  WITH query "d" does not have a RETURNING clause
LINE 1: with d as (delete from inbox where id = 1) select * from d
                                                                 ^
```

Which raises the question of what such a CTE is for, and the answer is the rule that separates
writes from reads. A `SELECT` CTE that nothing references is never executed. A data-modifying CTE is
always executed:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS archive CASCADE" -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "CREATE TABLE archive (id int PRIMARY KEY, body text)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -c "with d as (delete from inbox where id = 1) select 'ok' as answer"
 answer 
--------
 ok
(1 row)
$ psql -tAc "select count(*) from inbox"
3
```

Three rows left. Nothing referenced `d`, the answer came from nowhere near it, and the row is gone
anyway. The same is true with a `RETURNING` clause that nobody reads:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS archive CASCADE" -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "CREATE TABLE archive (id int PRIMARY KEY, body text)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -c "with d as (delete from inbox where id = 4 returning id) select 'unrelated' as answer"
  answer   
-----------
 unrelated
(1 row)
$ psql -tAc "select count(*) from inbox"
3
```

So a write in a `WITH` is not lazy, not optional, and not visible in the output unless you ask. The
ordinary way to write one is still to reference it, if only to count it.

## One snapshot for the whole statement

This is the rule that surprises people, and it follows from how Postgres isolates statements: every
part of one statement sees the database as it was when the statement began. A `SELECT` beside a
`DELETE` therefore does not see the deletion:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -c "with d as (delete from inbox where id = 1 returning id) select (select count(*) from inbox) as still_there, (select count(*) from d) as deleted"
 still_there | deleted 
-------------+---------
           4 |       1
(1 row)
$ psql -tAc "select count(*) from inbox"
3
```

Four rows still there and one row deleted, in the same breath. The deletion is real — the next
statement sees three rows — but the `SELECT` in that statement counted the table as it stood before
any of it ran. The only part of the statement that can see what a write did is the write's own
`RETURNING` output.

Read that twice before writing anything that depends on it. A statement that deletes rows and then
tries to count what is left, in one go, is not reading the count you meant.

## Several writes, one statement

A statement may hold more than one data-modifying CTE, and any of them may read an earlier one:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS archive CASCADE" -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "CREATE TABLE archive (id int PRIMARY KEY, body text)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -c "with done_rows as (delete from inbox where done returning id, body), logged as (insert into archive (id, body) select id, body from done_rows returning id) select count(*) from logged"
 count 
-------
     2
(1 row)
$ psql -tA -F '|' -c "select (select count(*) from inbox), (select count(*) from archive)"
2|2
```

The `DELETE` feeds the `INSERT`, the `INSERT` reports what it wrote, and the outer `SELECT` counts
that. Two rows out of one table and into the other, with the count as the statement's answer rather
than a second query.

An `UPDATE` works the same way, which is the shape to use for a write plus an audit row:

```console runnable
$ psql -c "with flipped as (update inbox set done = true where id = 2 returning id, body) insert into archive (id, body) select id, body from flipped returning *"
 id | body 
----+------
  2 | pong
(1 row)

INSERT 0 1
```

## When the parts fight

Order is where the guarantees run out. The documentation is explicit: the sub-statements are
executed concurrently, they cannot see each other's effects, and the order in which they affect the
database is not predictable. Two consequences you can trip over.

Two writes to the same row: only one of them happens.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -c "with a as (update inbox set body = 'first' where id = 1 returning id), b as (update inbox set body = 'second' where id = 1 returning id) select (select count(*) from a) as a_rows, (select count(*) from b) as b_rows"
 a_rows | b_rows 
--------+--------
      1 |      0
(1 row)
$ psql -tA -F '|' -c "select id, body from inbox where id = 1"
1|first
```

One update matched a row and the other matched nothing, because `b` searched the same snapshot and
found a row that the statement had already rewritten. Which of the two wins is not documented and
not worth learning — this run says `first`, and the rule to take away is that a statement whose
parts write the same row is a statement to rewrite.

And a `DELETE` plus an `INSERT` of the same key, which looks like the obvious way to replace a row:

```console runnable
$ psql -c "with d as (delete from inbox where id = 1 returning id) insert into inbox (id, body) values (1, 'reborn')"
ERROR:  duplicate key value violates unique constraint "inbox_pkey"
DETAIL:  Key (id)=(1) already exists.
$ psql -tA -F '|' -c "select id, body from inbox order by id"
1|first
2|pong
3|echo
4|tick
```

The `INSERT` checked the index for a conflicting key and found the row the `DELETE` was in the
middle of removing. The statement failed as a whole, so nothing changed at all — row 1 still says
`first`, from the previous example. Replacing a row is `INSERT ... ON CONFLICT DO UPDATE`, which
works perfectly well inside a CTE:

```console runnable
$ psql -c "with up as (insert into inbox (id, body) values (1,'again') on conflict (id) do update set body = 'merged' returning id, body) select * from up"
 id |  body  
----+--------
  1 | merged
(1 row)
```

## Where the WITH may go

A data-modifying CTE is allowed only at the top level of a statement. Hide one inside a subquery
and Postgres refuses outright:

```console runnable
$ psql -c "select * from (with d as (delete from inbox where id = 1 returning id) select id from d) s"
ERROR:  WITH clause containing a data-modifying statement must be at the top level
LINE 1: select * from (with d as (delete from inbox where id = 1 ret...
                            ^
```

The reverse arrangement is fine and often tidier — a `WITH` in front of the `SELECT` that feeds an
`INSERT`:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS archive CASCADE" -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "CREATE TABLE archive (id int PRIMARY KEY, body text)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -c "insert into archive (id, body) with picked as (select id, body from inbox where done) select id, body from picked returning id"
 id 
----
  1
  3
(2 rows)

INSERT 0 2
```

Here the `WITH` belongs to the `INSERT`'s query, not to the statement, and the CTE is a plain
`SELECT`. Both spellings are legal; this one keeps the write at the front where a reader looks for
it.

## The plan

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS archive CASCADE" -c "DROP TABLE IF EXISTS inbox CASCADE" \
  -c "CREATE TABLE inbox (id int PRIMARY KEY, body text, done bool DEFAULT false)" \
  -c "CREATE TABLE archive (id int PRIMARY KEY, body text)" \
  -c "INSERT INTO inbox VALUES (1,'ping',true),(2,'pong',false),(3,'echo',true),(4,'tick',false)"
$ psql -tAq -c "explain (costs off) with moved as (delete from inbox where done returning id, body) insert into archive (id, body) select id, body from moved"
Insert on archive
  CTE moved
    ->  Delete on inbox
          ->  Seq Scan on inbox
                Filter: done
  ->  CTE Scan on moved
```

The outermost statement is the top node, the write inside the CTE is a `Delete on` node under a
`CTE` label, and the rows travel between them through a `CTE Scan`. A data-modifying CTE is always
materialized — there is no folding to argue about, and no keyword to apply.

With `ANALYZE` the statement actually runs, so read it on a table you are willing to change:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) with moved as (delete from inbox where done returning id, body) insert into archive (id, body) select id, body from moved"
Insert on archive (actual rows=0.00 loops=1)
  CTE moved
    ->  Delete on inbox (actual rows=2.00 loops=1)
          ->  Seq Scan on inbox (actual rows=2.00 loops=1)
                Filter: done
                Rows Removed by Filter: 2
  ->  CTE Scan on moved (actual rows=2.00 loops=1)
        Storage: Memory  Maximum Storage: 17kB
```

`Delete on inbox` reports two rows because of the `RETURNING`; the `Insert` reports none because it
has no `RETURNING` to emit. And the rows really were moved — `EXPLAIN ANALYZE` on a data-modifying
statement is not a dry run. Wrap it in a transaction you roll back if that matters.

## The other two engines

Neither of the other engines on this machine accepts a write inside a CTE. SQLite has `RETURNING`
and has `WITH`, but not the combination:

```console runnable
$ sqlite3 ":memory:" "create table a (id int, body text); create table b (id int, body text); insert into a values (1,'x'),(2,'y'); with moved as (delete from a where id = 1 returning id, body) insert into b select id, body from moved; select * from b;"
Error: in prepare, near "delete": syntax error
  with moved as (delete from a where id = 1 returning id, body) insert into b se
                 ^--- error here
```

MySQL has neither `RETURNING` nor data-modifying CTEs:

```console runnable
$ mysql learner -N -B -e "drop table if exists ma; create table ma (id int, body varchar(9)); insert into ma values (1,'x'); with d as (delete from ma where id = 1 returning id) select * from d; drop table ma;"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'delete from ma where id = 1 returning id) select * from d' at line 1
```

On both, a move is three statements in an explicit transaction. The construct is in the SQL standard
as an optional feature, and Postgres is where it is actually implemented. [[other-engines]] has the
comparison.

```quiz
id: dmc-returning-required
question: "`with d as (delete from inbox where id = 1) select * from d` fails. Why?"
options:
  - text: "A data-modifying CTE has no output columns unless it has a RETURNING clause"
    correct: true
  - text: "A DELETE may not appear in a WITH clause"
  - text: "The CTE has to be referenced before it is defined"
  - text: "DELETE returns a count, which cannot be selected from"
explain: "The error names the missing RETURNING. Such a CTE is still legal without one — it just cannot be read, and it still runs."
```

```quiz
id: dmc-always-runs
question: "What happens to a data-modifying CTE that nothing in the statement references?"
options:
  - text: "It runs anyway — unlike a SELECT CTE, which is skipped when unreferenced"
    correct: true
  - text: "It is skipped, like any unreferenced CTE"
  - text: "The statement fails with a warning about an unused CTE"
  - text: "It runs only if it has a RETURNING clause"
explain: "This is the one place where an unreferenced CTE has an effect. A statement that deletes rows and returns an unrelated constant deletes the rows."
```

```quiz
id: dmc-snapshot
question: "A statement reads `with d as (delete from inbox where id = 1 returning id) select (select count(*) from inbox) as still_there, (select count(*) from d) as deleted`. The table had four rows. What comes back?"
options:
  - text: "still_there 4 and deleted 1, because every part of the statement sees the snapshot taken before it ran"
    correct: true
  - text: "still_there 3 and deleted 1, because the delete happens first"
  - text: "still_there 4 and deleted 0, because the delete happens last"
  - text: "An error, since the table is being modified and read at once"
explain: "The deletion is real and the next statement sees three rows. Within the statement, only the write's own RETURNING output reflects it."
```

```quiz
id: dmc-same-row-twice
question: "Two UPDATE CTEs in one statement target the same row. What happens?"
options:
  - text: "Only one of the updates takes effect, and which one is not predictable"
    correct: true
  - text: "Both apply, in the order written"
  - text: "The statement fails with a serialization error"
  - text: "The second waits for the first and then applies"
explain: "The sub-statements run concurrently against one snapshot and cannot see each other's effects. The second finds a row it is not allowed to update again and reports zero rows. Rewrite the statement rather than guessing the winner."
```

```quiz
id: dmc-delete-then-insert
question: "`with d as (delete from inbox where id = 1 returning id) insert into inbox (id, body) values (1, 'reborn')` fails with a duplicate key error. Why?"
options:
  - text: "The INSERT checks the unique index against the snapshot, where row 1 still exists"
    correct: true
  - text: "The DELETE had not been given a RETURNING clause"
  - text: "A table may not be both read and written in one statement"
  - text: "The INSERT ran before the DELETE was planned"
explain: "Replacing a row is INSERT ... ON CONFLICT DO UPDATE, which works inside a CTE. The failed statement changes nothing, since a statement either commits whole or not at all."
```

```quiz
id: dmc-top-level
question: "Where may a data-modifying CTE appear?"
options:
  - text: "Only at the top level of a statement, never inside a subquery"
    correct: true
  - text: "Anywhere a SELECT CTE may appear"
  - text: "Only in front of another data-modifying statement"
  - text: "Only inside a transaction block"
explain: "Hidden inside a subquery it raises an error saying the WITH clause containing a data-modifying statement must be at the top level. A WITH in front of an INSERT's SELECT is a different and legal arrangement."
```

```quiz
id: dmc-plan-nodes
question: "In the plan of `with moved as (delete ... returning ...) insert into archive ...`, what is the top node?"
options:
  - text: "Insert on archive, with the Delete on inbox node under a CTE label beneath it"
    correct: true
  - text: "Delete on inbox, since it runs first"
  - text: "A Recursive Union, since two statements are involved"
  - text: "CTE Scan on moved"
explain: "The outermost statement is the top node and the CTE's write hangs below it, feeding a CTE Scan. Note that EXPLAIN ANALYZE on such a statement really performs the write."
```

```mistakes
- mistake: "Expecting a SELECT in the same statement to see what a data-modifying CTE did"
  fix: "It cannot. Every part sees the pre-statement snapshot, and only the write's own RETURNING shows the change. Count in the next statement, or count the RETURNING rows."
- mistake: "Leaving a write in a WITH and assuming it is skipped because nothing reads it"
  fix: "Unlike a SELECT CTE, a data-modifying CTE always runs. If you do not want the write, remove it."
- mistake: "Selecting from a data-modifying CTE with no RETURNING"
  fix: "The error names the missing clause. Add RETURNING with the columns the rest of the statement needs."
- mistake: "Deleting and re-inserting the same key in one statement"
  fix: "The INSERT sees the old row in the unique index and fails. Use INSERT ... ON CONFLICT DO UPDATE, or do the two writes in separate statements inside a transaction."
- mistake: "Writing two CTEs that modify the same rows"
  fix: "Only one modification happens and the choice is not yours. Combine them into one write, or sequence them as separate statements."
- mistake: "Running EXPLAIN ANALYZE on a data-modifying CTE to see what it would do"
  fix: "It does it. Use plain EXPLAIN for the shape, or wrap the ANALYZE in a transaction you roll back."
- mistake: "Reaching for a data-modifying CTE where a plain statement would do"
  fix: "The value is atomicity across two tables and a single evaluation of the WHERE clause. For one table and one condition, an ordinary UPDATE with RETURNING is simpler and portable."
```

## Practice

```task
id: dmc-move-rows
title: "Move rows between two tables, once"
goal: |
  In `/home/learner/lab/subqueries/dmc`, the setup has created `job (id, label, finished)` with
  five rows, three of them finished, and an empty `done (id, label)`.

  1. Write `moved.txt`: `id|label` for the rows a single statement moves out of `job` and into
     `done`, in id order. Delete them in a CTE and let the INSERT report what it wrote.
  2. Write `left.txt`: `id|label` for the rows still in `job`, in id order.
  3. Write `counts.txt`: one line, `job|done` — the number of rows in each table after the move.
  4. Write `again.txt`: one line, the number of rows a second run of the same move reports, which
     is not an error. Use the count of lines the RETURNING produces.
folder: /home/learner/lab/subqueries/dmc
setup: |
  mkdir -p /home/learner/lab/subqueries/dmc
  rm -f /home/learner/lab/subqueries/dmc/*.txt
  psql -q -c "DROP TABLE IF EXISTS done CASCADE" -c "DROP TABLE IF EXISTS job CASCADE" \
    -c "CREATE TABLE job (id int PRIMARY KEY, label text, finished bool)" \
    -c "CREATE TABLE done (id int PRIMARY KEY, label text)" \
    -c "INSERT INTO job VALUES (1,'build',true),(2,'test',false),(3,'lint',true),(4,'ship',false),(5,'tag',true)"
hints:
  - "A CTE may be a DELETE with RETURNING, and the outer statement may be an INSERT that selects from it."
  - "RETURNING on the outer INSERT is what prints the rows that moved."
  - "wc -l counts lines, and a move with nothing left to move prints none."
checks:
  - name: "The rows that moved"
    run: cat /home/learner/lab/subqueries/dmc/moved.txt
    expect: |
      1|build
      3|lint
      5|tag
  - name: "The rows left behind"
    run: cat /home/learner/lab/subqueries/dmc/left.txt
    expect: |
      2|test
      4|ship
  - name: "Both tables after the move"
    run: cat /home/learner/lab/subqueries/dmc/counts.txt
    expect: "2|3"
  - name: "The second run moves nothing"
    run: cat /home/learner/lab/subqueries/dmc/again.txt
    expect: "0"
solution: |
  cd /home/learner/lab/subqueries/dmc
  psql -tAq -F '|' -c "with moved as (delete from job where finished returning id, label) insert into done (id, label) select id, label from moved returning id, label" | sort -n > moved.txt
  psql -tA -F '|' -c "select id, label from job order by id" > left.txt
  psql -tA -F '|' -c "select (select count(*) from job), (select count(*) from done)" > counts.txt
  psql -tAq -F '|' -c "with moved as (delete from job where finished returning id, label) insert into done (id, label) select id, label from moved returning id, label" | wc -l | tr -d ' ' > again.txt
  cat moved.txt left.txt counts.txt again.txt
```

```task
id: dmc-snapshot-and-laziness
title: "One snapshot, and the write that happens anyway"
goal: |
  In `/home/learner/lab/subqueries/dmcsnap`, the setup has created `job (id, label, finished)`
  with five rows. Each part starts from that table as the setup left it, so re-create the row you
  delete before the next step, or order the steps so it does not matter.

  1. Write `snap.txt`: one line, `still_there|deleted` from a single statement that deletes the
     row with id 1 in a CTE and, beside it, counts the rows of `job` and the rows the CTE
     returned.
  2. Write `after.txt`: one line, the number of rows in `job` in the next statement.
  3. Write `lazy.txt`: one line, the number of rows left in `job` after a statement whose CTE
     deletes id 2 and whose select list returns the text unrelated, referencing nothing.
  4. Write `noret.txt`: one line, the number of lines mentioning `RETURNING` in the error from
     selecting from a CTE that deletes without one.
folder: /home/learner/lab/subqueries/dmcsnap
setup: |
  mkdir -p /home/learner/lab/subqueries/dmcsnap
  rm -f /home/learner/lab/subqueries/dmcsnap/*.txt
  psql -q -c "DROP TABLE IF EXISTS job CASCADE" \
    -c "CREATE TABLE job (id int PRIMARY KEY, label text, finished bool)" \
    -c "INSERT INTO job VALUES (1,'build',true),(2,'test',false),(3,'lint',true),(4,'ship',false),(5,'tag',true)"
hints:
  - "Every part of one statement sees the table as it was before the statement began."
  - "A data-modifying CTE runs whether or not anything references it."
  - "psql writes errors to stderr, so a count needs 2>&1 before the pipe."
checks:
  - name: "The count beside the delete"
    run: cat /home/learner/lab/subqueries/dmcsnap/snap.txt
    expect: "5|1"
  - name: "The next statement sees the deletion"
    run: cat /home/learner/lab/subqueries/dmcsnap/after.txt
    expect: "4"
  - name: "The unreferenced write happened"
    run: cat /home/learner/lab/subqueries/dmcsnap/lazy.txt
    expect: "3"
  - name: "The missing clause is named"
    run: cat /home/learner/lab/subqueries/dmcsnap/noret.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/dmcsnap
  psql -tA -F '|' -c "with d as (delete from job where id = 1 returning id) select (select count(*) from job) as still_there, (select count(*) from d) as deleted" > snap.txt
  psql -tAc "select count(*) from job" > after.txt
  psql -tAqc "with d as (delete from job where id = 2 returning id) select 'unrelated' as answer" > /dev/null
  psql -tAc "select count(*) from job" > lazy.txt
  psql -c "with d as (delete from job where id = 3) select * from d" 2>&1 | grep -c 'RETURNING' > noret.txt
  cat snap.txt after.txt lazy.txt noret.txt
```

```task
id: dmc-when-parts-fight
title: "Two writes, one row, and the rule at the top level"
goal: |
  In `/home/learner/lab/subqueries/dmcfight`, the setup has created `job (id, label, finished)`
  with five rows.

  1. Write `one.txt`: one line, the total number of rows reported by two UPDATE CTEs in a single
     statement that both target id 1 — add the two counts together. Exactly one of them happens.
  2. Write `label.txt`: one line, the number of rows whose label is still build after that
     statement, which is zero because one of the two updates did take effect.
  3. Write `dup.txt`: one line, the number of lines mentioning `duplicate key` in the error from a
     statement that deletes id 4 in a CTE and inserts a new row with id 4.
  4. Write `nested.txt`: one line, the number of lines mentioning `top level` in the error from a
     data-modifying CTE written inside a subquery.
folder: /home/learner/lab/subqueries/dmcfight
setup: |
  mkdir -p /home/learner/lab/subqueries/dmcfight
  rm -f /home/learner/lab/subqueries/dmcfight/*.txt
  psql -q -c "DROP TABLE IF EXISTS job CASCADE" \
    -c "CREATE TABLE job (id int PRIMARY KEY, label text, finished bool)" \
    -c "INSERT INTO job VALUES (1,'build',true),(2,'test',false),(3,'lint',true),(4,'ship',false),(5,'tag',true)"
hints:
  - "Two scalar subqueries over the two CTEs, added, give the total without caring which one won."
  - "The INSERT checks the unique index against the snapshot, where the deleted row is still present."
  - "A data-modifying CTE is allowed only at the top level of a statement."
checks:
  - name: "Exactly one of the two updates happened"
    run: cat /home/learner/lab/subqueries/dmcfight/one.txt
    expect: "1"
  - name: "And the old label is gone"
    run: cat /home/learner/lab/subqueries/dmcfight/label.txt
    expect: "0"
  - name: "Delete and insert of one key collide"
    run: cat /home/learner/lab/subqueries/dmcfight/dup.txt
    expect: "1"
  - name: "A write in a subquery is refused"
    run: cat /home/learner/lab/subqueries/dmcfight/nested.txt
    expect: "1"
solution: |
  cd /home/learner/lab/subqueries/dmcfight
  psql -tAc "with a as (update job set label = 'first' where id = 1 returning id), b as (update job set label = 'second' where id = 1 returning id) select (select count(*) from a) + (select count(*) from b)" > one.txt
  psql -tAc "select count(*) from job where label = 'build'" > label.txt
  psql -c "with d as (delete from job where id = 4 returning id) insert into job (id, label, finished) values (4, 'again', false)" 2>&1 | grep -c 'duplicate key' > dup.txt
  psql -c "select * from (with d as (delete from job where id = 5 returning id) select id from d) s" 2>&1 | grep -c 'top level' > nested.txt
  cat one.txt label.txt dup.txt nested.txt
```
