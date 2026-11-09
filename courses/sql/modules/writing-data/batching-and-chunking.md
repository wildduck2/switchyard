---
id: batching-and-chunking
title: "Batching and chunking"
summary: "One statement over a million rows is one transaction, one lock and one burst of write-ahead log that nobody else can get around, and the loop that does the same work in bounded pieces costs slightly more in total and vastly less to everyone else."
minutes: 40
objectives:
  - Delete and update a large set of rows in bounded batches from the shell
  - Say why PostgreSQL has no LIMIT clause on DELETE and what to write instead
  - Measure the write-ahead log and the dead rows one huge statement leaves
  - Explain what a long transaction costs other sessions and autovacuum
  - Chunk on the key rather than with OFFSET, and read the plan that proves why
  - Write the loop as a procedure that commits each batch
  - Say why that procedure cannot be called inside a transaction block
  - Hand batches to several workers at once with FOR UPDATE SKIP LOCKED
  - Name the clause SQLite and MySQL have that PostgreSQL does not
sources:
  - title: "PostgreSQL DELETE"
    url: https://www.postgresql.org/docs/18/sql-delete.html
  - title: "PostgreSQL transaction management in procedures"
    url: https://www.postgresql.org/docs/18/plpgsql-transactions.html
resources:
  - title: "PostgreSQL routine vacuuming"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html
    kind: reference
  - title: "MySQL DELETE with LIMIT"
    url: https://dev.mysql.com/doc/refman/8.4/en/delete.html
    kind: reference
---

Every statement in this module has been one statement over a handful of rows. The habit that breaks
is the one where the row count grows: a delete of a million rows is one transaction, which means one
lock held from the first row to the last, every dead row version kept until the end, the whole
write-ahead log record stream produced in one burst, and no way to stop it except to throw the work
away.

The alternative is a loop: the same work in pieces small enough that each piece commits, and small
enough that stopping between pieces is harmless. This lesson measures both on three hundred thousand
rows, which is small enough to wait for and large enough to show the difference. Autovacuum is turned
off on the table so that the numbers hold still while we read them.

## One statement for a hundred thousand rows

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS b_t CASCADE" -c "CREATE TABLE b_t (id int PRIMARY KEY, pad text, junk boolean) WITH (autovacuum_enabled = false)"
$ psql -q -c "INSERT INTO b_t SELECT g, repeat('x', 40), g % 3 = 0 FROM generate_series(1,300000) g"
$ psql -tA -F '|' -c "select count(*), count(*) filter (where junk), pg_size_pretty(pg_relation_size('b_t')) from b_t"
300000|100000|22 MB
```

Three hundred thousand rows, a hundred thousand of them junk, twenty-two megabytes. The obvious first
attempt at a batch is the obvious first disappointment.

```console runnable
$ psql -c "DELETE FROM b_t WHERE junk LIMIT 25000" 2>&1 | head -3
ERROR:  syntax error at or near "LIMIT"
LINE 1: DELETE FROM b_t WHERE junk LIMIT 25000
                                   ^
```

There is no LIMIT clause on DELETE in PostgreSQL, and none on UPDATE either. The standard does not
have one, and the argument against adding it is that a limit without an order is a limit on an
unspecified set of rows. What you write instead is a subquery that picks the rows, which is the shape
the rest of this lesson uses. First, though, the whole thing in one statement, with the write-ahead
log measured around it.

```console runnable
$ A=$(psql -tAc "select pg_current_wal_lsn()")
$ psql -c "DELETE FROM b_t WHERE junk"
DELETE 100000
$ psql -tAc "select pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), '$A'))"
5485 kB
```

A hundred thousand rows gone and five and a half megabytes of write-ahead log written, which every
replica and every archive will read. The number will not be the same on your machine, and it is the
comparison that matters: hold onto it. The table itself has not moved.

```console runnable
$ psql -tA -F '|' -c "select n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'b_t'"
200000|100000
$ psql -tAc "select pg_size_pretty(pg_relation_size('b_t'))"
22 MB
```

Two hundred thousand live rows and a hundred thousand dead ones, in a file that is still twenty-two
megabytes, which is the shape [[mvcc-and-vacuum]] describes. Now the same hundred thousand rows in
four pieces.

## The same work in batches

```console runnable
$ psql -q -c "TRUNCATE b_t" -c "INSERT INTO b_t SELECT g, repeat('x', 40), g % 3 = 0 FROM generate_series(1,300000) g"
$ B=$(psql -tAc "select pg_current_wal_lsn()")
$ while true; do N=$(psql -tAc "WITH d AS (DELETE FROM b_t WHERE id IN (SELECT id FROM b_t WHERE junk LIMIT 25000) RETURNING 1) SELECT count(*) FROM d"); echo "batch $N"; test "$N" -gt 0 || break; done
batch 25000
batch 25000
batch 25000
batch 25000
batch 0
```

The loop is five lines of shell. Each iteration deletes the rows a subquery picked, counts them with
a CTE so that the count comes back as a value rather than a tag, prints it, and stops when a batch
comes back empty. Four batches of twenty-five thousand and then a zero, which is the condition the
loop needs: not a row count you computed in advance, but the statement itself reporting that there
was nothing left to do.

```console runnable
$ psql -tAc "select pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), '$B'))"
5749 kB
$ psql -tA -F '|' -c "select count(*), count(*) filter (where junk) from b_t"
200000|0
```

Five point seven megabytes against five point five, so the batched run wrote slightly more
write-ahead log, and it took slightly longer in total because each batch pays for its own commit and
its own subquery. That is the honest arithmetic: batching is not faster and it does not write less.
What it buys is that no single moment of it is large.

## What the one statement costs everyone else

```console runnable
$ printf "BEGIN;\nDELETE FROM b_t WHERE id <= 100000;\nselect count(*) from pg_locks where pid = pg_backend_pid();\nROLLBACK;\n" | psql -tA
BEGIN
DELETE 66667
5
ROLLBACK
```

Five lock table entries for a delete of sixty-six thousand rows, because row locks live in the rows
themselves: PostgreSQL writes the locking transaction id into the tuple header and needs no lock
table entry per row, so there is no lock escalation to worry about here and no setting to tune. The
cost of the long statement is not the number of locks, it is the duration of the one it holds. A
RowExclusiveLock on the table for an hour lets other sessions read and write rows, and blocks every
ALTER TABLE, every index build and every TRUNCATE for that hour, with everything behind them in the
queue. [[locking]] is where queueing behind a lock is worked through.

The second cost is the one that outlives the statement.

```console runnable
$ psql -tAc "select pg_size_pretty(pg_relation_size('b_t'))"
22 MB
$ printf "BEGIN;\nUPDATE b_t SET pad = pad;\nROLLBACK;\n" | psql -tA
BEGIN
UPDATE 200000
ROLLBACK
$ psql -tA -F '|' -c "select n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'b_t'"
400000|400000
```

An update of two hundred thousand rows, rolled back. The counters now disagree with the table in both
directions, because they are counters and not a count, which is reason enough to run ANALYZE after a
bulk write. The real state is simple enough to read.

```console runnable
$ psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('b_t')) from b_t"
200000|30 MB
$ psql -c "VACUUM b_t"
VACUUM
$ psql -tA -F '|' -c "select n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'b_t'"
200000|0
$ psql -tAc "select pg_size_pretty(pg_relation_size('b_t'))"
22 MB
```

Two hundred thousand rows in thirty megabytes, up from twenty-two. The update wrote a new version of
every row it touched before deciding none of them counted, and the rollback did not unwrite them. A
vacuum could give this particular eight megabytes back, because the new versions went on the end of
the file and that is where vacuum can release pages, and a vacuum of a table in the middle of a
working day is work the server has to find time for. A rolled back statement is not a statement that
did not happen.

The third cost does not show up in any of these numbers. A transaction that runs for an hour holds
the oldest snapshot in the system for that hour, and nothing dead after that snapshot can be removed
by any vacuum anywhere in the database while it runs, so a single long delete makes every other
table bloat as well. [[mvcc-and-vacuum]] and [[isolation-levels]] are the two lessons that explain
why, and it is the strongest argument for the loop.

## Chunk on the key, not on OFFSET

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off) select id from b_t order by id offset 150000 limit 10" 2>&1 | head -6
                                 QUERY PLAN
-----------------------------------------------------------------------------
 Limit (actual rows=10.00 loops=1)
   Buffers: shared hit=712
   ->  Index Only Scan using b_t_pkey on b_t (actual rows=150010.00 loops=1)
         Heap Fetches: 0
```

That is the shape of OFFSET: to return ten rows it walked a hundred and fifty thousand and ten, and
read seven hundred and twelve pages of index to do it. This is the cheap version of the plan, because
the vacuum a moment ago set the visibility map and the scan therefore never goes to the heap at all;
run the same statement on the table as the rolled back update left it and it reads a hundred and
fifty-nine thousand pages and fetches from the heap a quarter of a million times. Either way, a loop
that pages through a table with OFFSET does this again on every iteration, with the offset growing, so
the last batch is the slowest and the whole job is quadratic in the number of batches. Chunking on the
key is linear.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off) select id from b_t where id > 150000 order by id limit 10" 2>&1 | head -6
                               QUERY PLAN
-------------------------------------------------------------------------
 Limit (actual rows=10.00 loops=1)
   Buffers: shared hit=4
   ->  Index Only Scan using b_t_pkey on b_t (actual rows=10.00 loops=1)
         Index Cond: (id > 150000)
```

Ten rows, four buffers, and the index condition doing the work: a hundred and seventy-eight times
fewer pages than the offset read for the same ten rows, on a table this size, and the gap grows with
the table. The rule that follows is to remember
where the last batch stopped and start the next one there, which the watermark loop below does, and
never to write a loop whose nth iteration asks the server to skip what the first n minus one
iterations already handled. [[explain-and-the-planner]] is where these two plans get read in full,
and [[large-tables]] is where the same idea appears for scans.

## The loop inside the server

A shell loop is the right tool when a person is watching. For a job that has to run unattended, the
same loop goes into a procedure, and the reason it has to be a procedure rather than a function is
that only a procedure may commit.

```console runnable
$ printf "CREATE PROCEDURE b_chunk() LANGUAGE plpgsql AS \$\$\nDECLARE n int;\nBEGIN\n  LOOP\n    DELETE FROM b_t WHERE id IN (SELECT id FROM b_t WHERE junk LIMIT 25000);\n    GET DIAGNOSTICS n = ROW_COUNT;\n    EXIT WHEN n = 0;\n    RAISE NOTICE 'batch %%', n;\n    COMMIT;\n  END LOOP;\nEND \$\$;\n" > ~/lab/chunk.sql
$ cat ~/lab/chunk.sql
CREATE PROCEDURE b_chunk() LANGUAGE plpgsql AS $$
DECLARE n int;
BEGIN
  LOOP
    DELETE FROM b_t WHERE id IN (SELECT id FROM b_t WHERE junk LIMIT 25000);
    GET DIAGNOSTICS n = ROW_COUNT;
    EXIT WHEN n = 0;
    RAISE NOTICE 'batch %', n;
    COMMIT;
  END LOOP;
END $$;
```

The loop deletes a batch, asks how many rows that was with GET DIAGNOSTICS, leaves when the answer is
zero, and commits otherwise. The COMMIT is the whole point: without it the procedure is one
transaction again and the loop has bought nothing.

```console runnable
$ psql -q -c "TRUNCATE b_t" -c "INSERT INTO b_t SELECT g, repeat('x', 40), g % 3 = 0 FROM generate_series(1,300000) g"
$ psql -q -f ~/lab/chunk.sql
$ psql -c "CALL b_chunk()"
NOTICE:  batch 25000
NOTICE:  batch 25000
NOTICE:  batch 25000
NOTICE:  batch 25000
CALL
$ psql -tA -F '|' -c "select count(*), count(*) filter (where junk) from b_t"
200000|0
```

Four notices, four commits, one CALL. Two things are not allowed in there, and both are worth seeing.

```console runnable
$ psql -c "DO \$\$ BEGIN VACUUM b_t; END \$\$" 2>&1 | head -3
ERROR:  VACUUM cannot be executed from a function
CONTEXT:  SQL statement "VACUUM b_t"
PL/pgSQL function inline_code_block line 1 at SQL statement
```

VACUUM cannot run from a function or a procedure at all, because it manages its own transactions, so
a loop that wants to vacuum between batches has to be a shell loop or a scheduled job. And the
procedure that commits cannot be called from a transaction that someone else started.

```console runnable
$ psql -q -c "INSERT INTO b_t SELECT g + 1000000, repeat('x', 40), true FROM generate_series(1,30000) g"
$ printf "BEGIN;\nCALL b_chunk();\nROLLBACK;\n" | psql -tA 2>&1 | head -5
BEGIN
NOTICE:  batch 25000
ERROR:  invalid transaction termination
CONTEXT:  PL/pgSQL function b_chunk() line 9 at COMMIT
ROLLBACK
$ psql -tA -F '|' -c "select count(*), count(*) filter (where junk) from b_t"
230000|30000
```

The first batch deleted its rows, the COMMIT was refused because the transaction was not the
procedure's to commit, and the rollback took the batch with it: thirty thousand junk rows still
there, nothing applied. This is not a limitation to work around, it is the contract. A procedure that
commits has to own its transactions, which means the caller runs it with no transaction open, and
means nothing else can be made atomic with it.

## Batching an update with a watermark

```console runnable
$ psql -q -c "TRUNCATE b_t" -c "INSERT INTO b_t SELECT g, repeat('x', 40), g % 3 = 0 FROM generate_series(1,300000) g"
$ L=0; while true; do N=$(psql -tAc "WITH u AS (UPDATE b_t SET pad = 'y' WHERE id > $L AND id <= $L + 50000 RETURNING 1) SELECT count(*) FROM u"); echo "rows $N from $L"; L=$(( L + 50000 )); test "$N" -gt 0 || break; done
rows 50000 from 0
rows 50000 from 50000
rows 50000 from 100000
rows 50000 from 150000
rows 50000 from 200000
rows 50000 from 250000
rows 0 from 300000
```

Six batches and a zero. This loop keeps a watermark instead of asking for a limit: each iteration
takes the next fifty thousand ids, moves the watermark past them, and stops when a range comes back
empty. On a table nobody else is writing to, the subquery form and the watermark form do the same
work. On a table that is being written to, the watermark is the one that terminates, because it moves
forward whatever the rows do, while a loop that selects the first n rows matching a condition will
loop forever if the condition keeps becoming true again. The watermark also makes the job
restartable: a crash at batch four means starting at the id in the log rather than from the
beginning. [[from-application-code]] is where a job like this gets its retries.

## Several workers at once

```console runnable
$ psql -c "explain (costs off) DELETE FROM b_t WHERE id IN (SELECT id FROM b_t WHERE junk LIMIT 25000 FOR UPDATE SKIP LOCKED)" 2>&1 | head -9
                        QUERY PLAN
-----------------------------------------------------------
 Delete on b_t
   ->  Nested Loop
         ->  HashAggregate
               Group Key: "ANY_subquery".id
               ->  Subquery Scan on "ANY_subquery"
                     ->  Limit
                           ->  LockRows
```

The LockRows node under the Limit is the piece that makes a batch loop safe to run twice at once. FOR
UPDATE locks the rows the subquery picked, and SKIP LOCKED passes over any row another worker has
already locked rather than waiting for it, so two copies of the same loop take different batches and
neither blocks. Without SKIP LOCKED the second worker waits on the first worker's batch and then
deletes rows that are already gone; without FOR UPDATE both workers pick the same rows and one of
them does the work twice. [[locking]] covers the two clauses properly, and the same pattern is how a
queue table is drained.

## Other engines

```console runnable
$ rm -f ~/lab/bc.db
$ sqlite3 ~/lab/bc.db "create table t (id integer primary key, pad text); insert into t (pad) select 'x' from generate_series(1,1000); select count(*) from t;"
1000
$ sqlite3 ~/lab/bc.db "delete from t limit 100; select changes();"
100
$ sqlite3 ~/lab/bc.db "delete from t where rowid in (select rowid from t limit 100); select changes(), (select count(*) from t);"
100|800
```

SQLite does have a LIMIT clause on DELETE, when it is compiled in, which it is here: a hundred rows
went in one statement. The portable spelling is the same subquery PostgreSQL requires, on the rowid
rather than the primary key, and it is the one to write if the code has to run on a build without the
option.

```console runnable
$ mysql learner -e "drop table if exists bc_m;"
$ mysql learner -e "create table bc_m (id int primary key, pad text);"
$ mysql learner -e "insert into bc_m with recursive s(g) as (select 1 union all select g+1 from s where g < 1000) select g, 'x' from s; select row_count();"
row_count()
1000
$ mysql learner -e "delete from bc_m limit 100; select row_count();"
row_count()
100
$ mysql learner -e "update bc_m set pad = 'y' limit 100; select row_count();"
row_count()
100
$ mysql learner -e "drop table if exists bc_m;"
```

MySQL has the clause on both statements, and the row count after each one is the batch size, which is
the loop condition. What MySQL does not have is the procedure that commits per batch in the
PostgreSQL sense, because a stored procedure there runs inside the caller's transaction and a COMMIT
in it commits that. The batching idea travels; the three implementations of it do not.
[[other-engines]] is the lesson that keeps that list.

## Putting it away

```console runnable
$ psql -q -c "DROP PROCEDURE IF EXISTS b_chunk()" -c "DROP TABLE IF EXISTS b_t CASCADE"
$ rm -f ~/lab/bc.db ~/lab/chunk.sql
```

Four things to carry out of this lesson. There is no LIMIT on DELETE or UPDATE here, so a batch is a
subquery that picks the rows or a condition over a range of the key. Batching costs slightly more in
total work and slightly more write-ahead log, and buys short transactions, a moving snapshot horizon
and a job you can stop; those three are worth far more than the overhead on any table large enough to
be asking the question. Chunk on the key and keep a watermark, because OFFSET turns a linear job into
a quadratic one and a loop that re-selects the same condition may never finish. And the server side
version of the loop is a procedure that commits, which means it cannot be called inside a transaction
block and cannot vacuum between batches.

```quiz
id: bc-limit
question: "DELETE FROM t WHERE junk LIMIT 5000 is a syntax error in PostgreSQL. What do you write?"
options:
  - text: "A delete whose WHERE clause names rows a subquery picked with a LIMIT"
    correct: true
  - text: "A delete with FETCH FIRST 5000 ROWS ONLY, which is the standard spelling"
    correct: false
  - text: "A delete inside a cursor loop, since that is the only bounded form"
    correct: false
  - text: "SET statement_limit before the delete"
    correct: false
explain: "The clause does not exist on DELETE or UPDATE in PostgreSQL and the standard does not define one. The usual form is DELETE FROM t WHERE id IN (SELECT id FROM t WHERE junk LIMIT 5000), which makes the choice of rows explicit and lets you add an ORDER BY to it. A condition over a range of the primary key is the other form, and the better one for a loop."
```

```quiz
id: bc-wal
question: "The same hundred thousand rows deleted in four batches instead of one statement. What happens to the write-ahead log?"
options:
  - text: "Slightly more of it, because each batch pays for its own commit"
    correct: true
  - text: "Roughly a quarter of it, because each batch is a quarter of the rows"
    correct: false
  - text: "None at all until the last batch commits"
    correct: false
  - text: "Exactly the same, because the same rows were written"
    correct: false
explain: "Every deleted row is logged either way, so the bulk of the volume is identical, and the batched run adds a commit record and the overhead of re-running the subquery per batch. Batching is not an optimisation of the total work. It is a way of spending the same work in pieces nobody has to wait for."
```

```quiz
id: bc-why
question: "If batching is slightly slower and writes slightly more, why do it?"
options:
  - text: "No single transaction is long, so locks are brief, the snapshot horizon keeps moving and the job can be stopped"
    correct: true
  - text: "Because the planner picks a better plan for a smaller statement"
    correct: false
  - text: "Because a smaller statement cannot deadlock"
    correct: false
  - text: "Because the rows are freed as the loop goes rather than at the end"
    correct: false
explain: "A transaction that runs for an hour holds its lock for an hour, holds the oldest snapshot in the system for an hour, and cannot be stopped without throwing away all of its work. Each of those is a problem for other sessions rather than for the statement itself, which is why the cost shows up as everyone else being slower and as every table in the database bloating."
```

```quiz
id: bc-offset
question: "A loop pages through a table with OFFSET and a growing offset. What is wrong with it?"
options:
  - text: "Each iteration walks everything the earlier iterations already handled, so the job is quadratic"
    correct: true
  - text: "OFFSET is not allowed in a subquery feeding a DELETE"
    correct: false
  - text: "OFFSET without ORDER BY is non-deterministic, and that is the only problem"
    correct: false
  - text: "Nothing, as long as the offset moves by the batch size"
    correct: false
explain: "OFFSET is not a seek, it is a count. The plan for an offset of a hundred and fifty thousand reads a hundred and fifty thousand and ten rows and throws away all but ten. Doing that once per batch, with the offset growing, makes the last batch the slowest and the whole job quadratic in the number of batches. A condition on the key is a seek, and the plan shows four pages rather than seven hundred and twelve."
```

```quiz
id: bc-commit
question: "Why does the server side batch loop have to be a procedure rather than a function?"
options:
  - text: "Only a procedure may commit, and without the commit the loop is one transaction again"
    correct: true
  - text: "A function cannot contain a LOOP"
    correct: false
  - text: "A function cannot run a DELETE"
    correct: false
  - text: "A procedure runs with a larger work_mem by default"
    correct: false
explain: "A function always runs inside the transaction of the statement that called it, so a loop inside one is a long transaction with extra steps. A procedure called with CALL may run COMMIT, and that is the line that makes each batch its own transaction. The same applies to a DO block, which is a procedure body with no name and the same restriction when a transaction is already open."
```

```quiz
id: bc-txn
question: "BEGIN, then CALL on a procedure that commits each batch. What happens?"
options:
  - text: "The first COMMIT is refused with an invalid transaction termination error, and the rollback undoes the batch"
    correct: true
  - text: "The procedure runs and its commits are folded into the outer transaction"
    correct: false
  - text: "The procedure runs and its commits end the outer transaction early"
    correct: false
  - text: "The call is refused before the procedure starts"
    correct: false
explain: "A procedure may only commit the transaction it owns, and inside an explicit transaction block the transaction belongs to the caller. The error arrives at the COMMIT, so a batch has already been deleted by then, and the rollback takes it back. The contract is the other way round: a procedure that commits is called with no transaction open, and nothing can be made atomic with it."
```

```quiz
id: bc-locks
question: "A delete of sixty-six thousand rows shows five entries in pg_locks. Why not sixty-six thousand?"
options:
  - text: "Row locks are written into the rows themselves and need no lock table entry"
    correct: true
  - text: "The lock table shows a summary row once a threshold is passed"
    correct: false
  - text: "The locks escalated to a single table lock"
    correct: false
  - text: "pg_locks only shows locks other sessions are waiting for"
    correct: false
explain: "PostgreSQL stores the locking transaction id in the tuple header, so the number of locked rows costs nothing in shared memory and there is no lock escalation to tune or to be surprised by. The entries you do see are the relation and its indexes, plus the transaction's own id. The cost of a long statement is the duration of those few locks, not their number."
```

```quiz
id: bc-rollback
question: "A bulk UPDATE of two hundred thousand rows is rolled back. What did it cost?"
options:
  - text: "A new version of every row it touched, on disk, dead, waiting for a vacuum"
    correct: true
  - text: "Nothing, because the transaction was rolled back"
    correct: false
  - text: "Only the write-ahead log, which is recycled"
    correct: false
  - text: "The rows are locked until the next vacuum"
    correct: false
explain: "An update writes a new row version and leaves the old one; a rollback means the new versions are the dead ones instead of the old ones. The file is as large as the update made it, the counters in the statistics view disagree with reality in both directions, and a vacuum has to come and sort it out. Stopping a huge statement is a way of wasting the work, not of avoiding it."
```

```quiz
id: bc-skip
question: "Two copies of a batch loop run at once. What does FOR UPDATE SKIP LOCKED in the subquery do?"
options:
  - text: "Each worker takes rows the other has not locked, so neither waits and neither repeats the other's batch"
    correct: true
  - text: "It makes the two statements serialise, so one waits for the other"
    correct: false
  - text: "It skips rows that are locked by any transaction, including long readers"
    correct: false
  - text: "It is only meaningful inside a REPEATABLE READ transaction"
    correct: false
explain: "FOR UPDATE locks the rows the subquery chose, so the other worker cannot choose them, and SKIP LOCKED means it passes over them immediately rather than waiting. Readers do not lock rows, so they are not skipped. The same two clauses are how a queue table hands a job to exactly one consumer."
```

```mistakes
- mistake: "Running the one huge statement because the loop is more code"
  fix: "The loop is five lines of shell. The statement is one lock, one snapshot and one commit over the whole job, and the only way to stop it is to throw the work away. Write the loop as soon as the row count is large enough that you would mind waiting for it, which is long before it is large enough to fail."
- mistake: "Expecting LIMIT to work on DELETE or UPDATE"
  fix: "It is a syntax error in PostgreSQL, deliberately. Pick the rows in a subquery with its own LIMIT and an ORDER BY if the choice matters, or bound the statement with a range of the primary key, which is the better form in a loop because it needs no subquery at all."
- mistake: "Looping with OFFSET"
  fix: "OFFSET counts rather than seeks, so each batch re-reads everything the earlier batches handled and the job becomes quadratic. Keep a watermark of where the last batch stopped and start the next one after it. The plan for the two forms differs by a factor of a hundred and seventy-eight in pages read on a table of three hundred thousand rows, and by much more than that on a table whose visibility map is not set."
- mistake: "Putting the loop in one transaction"
  fix: "A loop inside BEGIN and COMMIT, or inside a function, is the long statement again with extra steps: the locks and the snapshot last to the end and nothing is reclaimable until then. The loop has to commit between batches, which means the shell, a procedure called with no transaction open, or a scheduler."
- mistake: "Calling the batching procedure from a transaction block"
  fix: "The first COMMIT inside it is refused and the rollback takes the batch with it. A procedure that controls transactions owns them, so the caller must have none open. If something has to be atomic with the batch, it belongs inside the procedure, in the same iteration, before the commit."
- mistake: "Looping on a condition instead of a watermark"
  fix: "A loop that deletes the first n rows matching a condition never terminates if the condition keeps becoming true, and on a live table it often does. A watermark over the key moves forward whatever the rows do, which also makes the job restartable after a crash and auditable while it runs."
- mistake: "Choosing a batch size by feel and never measuring it"
  fix: "Too small and the per statement overhead dominates and the job takes all night; too large and each batch is itself a long transaction. Start around a few thousand to tens of thousands of rows, time one batch, and size the batch so that it finishes inside a second or two. Then look at it again when the table has grown."
- mistake: "Forgetting that the rows are only reclaimable after the vacuum"
  fix: "Deleting in batches lets autovacuum keep up, but it still has to run. On a big job it is worth vacuuming the table between batches from the shell loop, which a procedure cannot do because VACUUM may not run inside a function, and worth checking that the dead row count is actually going down rather than just up more slowly."
- mistake: "Running two copies of the loop without SKIP LOCKED"
  fix: "The second worker blocks on the first worker's batch, then wakes up and deletes rows that no longer exist, or picks the same rows and does the work twice. FOR UPDATE SKIP LOCKED in the subquery gives each worker a batch nobody else holds, which is the same pattern a queue table uses."
- mistake: "Porting the loop to MySQL unchanged"
  fix: "The statements get simpler, because DELETE and UPDATE both take LIMIT there, and the procedure gets harder, because a stored procedure runs inside the caller's transaction and a COMMIT in it commits that. Keep the loop in the application for portable code, and write the batch statement per engine."
```

## Practice

```task
id: xb-one
title: "One statement, measured"
goal: |
  Work in `/home/learner/lab/writing/batching/one`. The table `xb_t (id int PRIMARY KEY, pad text,
  junk boolean)` already exists with autovacuum turned off on it, and holds sixty thousand rows of
  which every third one is junk.

  Delete the junk rows in one statement and record four files:

  1. `limit.txt`: the first three lines of the error from a delete that tries to take five thousand
     junk rows with a LIMIT clause.
  2. `del.txt`: the command tag from deleting every junk row in one statement.
  3. `dead.txt`: `<live>|<dead>` from the statistics view for this table after that delete.
  4. `same.txt`: `t` or `f` for whether the table occupies exactly as many bytes after the delete as
     it did before it.
folder: /home/learner/lab/writing/batching/one
setup: |
  mkdir -p /home/learner/lab/writing/batching/one
  rm -f /home/learner/lab/writing/batching/one/*.txt
  psql -q -c "DROP TABLE IF EXISTS xb_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xb_t (id int PRIMARY KEY, pad text, junk boolean) WITH (autovacuum_enabled = false)" 2>/dev/null
  psql -q -c "INSERT INTO xb_t SELECT g, repeat('x', 40), g % 3 = 0 FROM generate_series(1,60000) g" 2>/dev/null
hints:
  - "The clause does not exist on this statement, and the caret shows where the parser stopped."
  - "pg_stat_user_tables has a row per table, keyed by relname."
  - "Read the size into a shell variable before the delete and compare it afterwards."
checks:
  - name: "No such clause"
    run: cd /home/learner/lab/writing/batching/one && test -s limit.txt && cat limit.txt
    expect: |
      ERROR:  syntax error at or near "LIMIT"
      LINE 1: DELETE FROM xb_t WHERE junk LIMIT 5000
                                          ^
  - name: "Twenty thousand rows in one transaction"
    run: cd /home/learner/lab/writing/batching/one && test -s del.txt && cat del.txt
    expect: "DELETE 20000"
  - name: "Live and dead"
    run: cd /home/learner/lab/writing/batching/one && test -s dead.txt && cat dead.txt
    expect: "40000|20000"
  - name: "The file did not move"
    run: cd /home/learner/lab/writing/batching/one && test -s same.txt && cat same.txt
    expect: "t"
solution: |
  cd /home/learner/lab/writing/batching/one
  psql -c "DELETE FROM xb_t WHERE junk LIMIT 5000" 2>&1 | head -3 > limit.txt
  S=$(psql -tAc "select pg_relation_size('xb_t')")
  psql -c "DELETE FROM xb_t WHERE junk" > del.txt
  psql -q -tA -F '|' -c "select n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'xb_t'" > dead.txt
  psql -q -tAc "select pg_relation_size('xb_t') = $S" > same.txt
```

```task
id: xb-batch
title: "The same work in pieces"
goal: |
  Work in `/home/learner/lab/writing/batching/pieces`. The table `xb_t` has the same shape and the
  same sixty thousand rows as above, with every third row junk.

  Do the same job in batches, then update what is left in batches, and record four files:

  1. `loop.txt`: one line per iteration reading `batch <count>`, from a shell loop that deletes five
     thousand junk rows at a time and stops when a batch comes back empty.
  2. `left.txt`: `<rows>|<junk rows>` for the table afterwards.
  3. `wm.txt`: one line per iteration reading `rows <count> from <watermark>`, from a shell loop that
     sets the pad of every row to `y` in key ranges of twenty thousand, starting from a watermark of
     zero, and stops when a range comes back empty.
  4. `calls.txt`: the number of rows whose pad is now `y`.
folder: /home/learner/lab/writing/batching/pieces
setup: |
  mkdir -p /home/learner/lab/writing/batching/pieces
  rm -f /home/learner/lab/writing/batching/pieces/*.txt
  psql -q -c "DROP TABLE IF EXISTS xb_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xb_t (id int PRIMARY KEY, pad text, junk boolean) WITH (autovacuum_enabled = false)" 2>/dev/null
  psql -q -c "INSERT INTO xb_t SELECT g, repeat('x', 40), g % 3 = 0 FROM generate_series(1,60000) g" 2>/dev/null
hints:
  - "A CTE around the delete turns the row count into a value the shell can read."
  - "The loop condition is the statement reporting zero, not a count worked out in advance."
  - "The watermark goes up by the range size whatever the batch returned."
checks:
  - name: "Four batches and a zero"
    run: cd /home/learner/lab/writing/batching/pieces && test -s loop.txt && cat loop.txt
    expect: |
      batch 5000
      batch 5000
      batch 5000
      batch 5000
      batch 0
  - name: "Nothing junk left"
    run: cd /home/learner/lab/writing/batching/pieces && test -s left.txt && cat left.txt
    expect: "40000|0"
  - name: "Three ranges and a zero"
    run: cd /home/learner/lab/writing/batching/pieces && test -s wm.txt && cat wm.txt
    expect: |
      rows 13334 from 0
      rows 13333 from 20000
      rows 13333 from 40000
      rows 0 from 60000
  - name: "Every row updated once"
    run: cd /home/learner/lab/writing/batching/pieces && test -s calls.txt && cat calls.txt
    expect: "40000"
solution: |
  cd /home/learner/lab/writing/batching/pieces
  while true; do N=$(psql -tAc "WITH d AS (DELETE FROM xb_t WHERE id IN (SELECT id FROM xb_t WHERE junk LIMIT 5000) RETURNING 1) SELECT count(*) FROM d"); echo "batch $N"; test "$N" -gt 0 || break; done > loop.txt
  psql -q -tA -F '|' -c "select count(*), count(*) filter (where junk) from xb_t" > left.txt
  L=0; while true; do N=$(psql -tAc "WITH u AS (UPDATE xb_t SET pad = 'y' WHERE id > $L AND id <= $L + 20000 RETURNING 1) SELECT count(*) FROM u"); echo "rows $N from $L"; L=$(( L + 20000 )); test "$N" -gt 0 || break; done > wm.txt
  psql -q -tAc "select count(*) from xb_t where pad = 'y'" > calls.txt
```

```task
id: xb-server
title: "The loop inside the server"
goal: |
  Work in `/home/learner/lab/writing/batching/server`. The table `xb_t` holds the same sixty thousand
  rows with every third one junk, and the procedure `xb_chunk()` already exists: it deletes five
  thousand junk rows at a time, asks how many rows that was, leaves the loop when the answer is zero
  and commits otherwise.

  Find out what the procedure can and cannot do, and record four files:

  1. `vac.txt`: the first line of the error from a DO block whose body is a VACUUM of the table.
  2. `lock.txt`: the one word naming the plan node that takes the row locks, from the plan of a
     delete whose subquery ends in FOR UPDATE SKIP LOCKED.
  3. `txn.txt`: the one line beginning with ERROR from a session that opens a transaction, calls the
     procedure and rolls back.
  4. `after.txt`: `<rows>|<junk rows>` after calling the procedure with no transaction open.
folder: /home/learner/lab/writing/batching/server
setup: |
  mkdir -p /home/learner/lab/writing/batching/server
  rm -f /home/learner/lab/writing/batching/server/*.txt
  psql -q -c "DROP PROCEDURE IF EXISTS xb_chunk()" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xb_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xb_t (id int PRIMARY KEY, pad text, junk boolean) WITH (autovacuum_enabled = false)" 2>/dev/null
  psql -q -c "INSERT INTO xb_t SELECT g, repeat('x', 40), g % 3 = 0 FROM generate_series(1,60000) g" 2>/dev/null
  psql -q -c 'CREATE PROCEDURE xb_chunk() LANGUAGE plpgsql AS $proc$ DECLARE n int; BEGIN LOOP DELETE FROM xb_t WHERE id IN (SELECT id FROM xb_t WHERE junk LIMIT 5000); GET DIAGNOSTICS n = ROW_COUNT; EXIT WHEN n = 0; COMMIT; END LOOP; END $proc$' 2>/dev/null
hints:
  - "A DO block takes a dollar quoted body, and one spelling of the quote is a word between dollars."
  - "The plan needs no analyze, and the node name appears once."
  - "The error from the transaction arrives at the first commit inside the procedure."
checks:
  - name: "Not from a function"
    run: cd /home/learner/lab/writing/batching/server && test -s vac.txt && cat vac.txt
    expect: "ERROR:  VACUUM cannot be executed from a function"
  - name: "The node that locks the rows"
    run: cd /home/learner/lab/writing/batching/server && test -s lock.txt && cat lock.txt
    expect: "LockRows"
  - name: "Not the procedure's transaction to commit"
    run: cd /home/learner/lab/writing/batching/server && test -s txn.txt && cat txn.txt
    expect: "ERROR:  invalid transaction termination"
  - name: "Called on its own it empties the junk"
    run: cd /home/learner/lab/writing/batching/server && test -s after.txt && cat after.txt
    expect: "40000|0"
solution: |
  cd /home/learner/lab/writing/batching/server
  psql -c 'DO $proc$ BEGIN VACUUM xb_t; END $proc$' 2>&1 | head -1 > vac.txt
  psql -c "explain (costs off) DELETE FROM xb_t WHERE id IN (SELECT id FROM xb_t WHERE junk LIMIT 5000 FOR UPDATE SKIP LOCKED)" | grep -m1 -o LockRows > lock.txt
  printf "BEGIN;\nCALL xb_chunk();\nROLLBACK;\n" | psql -tA 2>&1 | grep -m1 "^ERROR" > txn.txt
  psql -q -c "CALL xb_chunk()"
  psql -q -tA -F '|' -c "select count(*), count(*) filter (where junk) from xb_t" > after.txt
```
