---
id: refreshing-concurrently
title: "Refreshing concurrently"
summary: "REFRESH MATERIALIZED VIEW CONCURRENTLY keeps the matview readable while it runs, by building the new result beside the old one and applying the difference as ordinary row changes. It costs a unique index, more time, and dead rows - and it is the only refresh you can run while anybody is looking."
minutes: 40
objectives:
  - Read the refusal and the hint a concurrent refresh gives with no unique index
  - Know why a non-unique, partial or expression index does not qualify
  - Watch a plain refresh replace the file and a concurrent one keep it
  - Read the inserts, deletes and dead rows a concurrent refresh leaves behind
  - Compare the two forms on the clock and say which is cheaper
  - Measure the lock each form takes and what it lets through
  - Watch a read succeed during one refresh and time out during the other
  - Know the two states CONCURRENTLY refuses to work from
  - Know that a concurrent refresh is transactional
  - Build the equivalent swap by hand in MySQL and SQLite
sources:
  - title: "PostgreSQL REFRESH MATERIALIZED VIEW"
    url: https://www.postgresql.org/docs/18/sql-refreshmaterializedview.html
  - title: "PostgreSQL CREATE INDEX"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
resources:
  - title: "PostgreSQL explicit locking"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
    kind: reference
  - title: "PostgreSQL routine vacuuming"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html
    kind: reference
  - title: "MySQL RENAME TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/rename-table.html
    kind: reference
---

A plain REFRESH builds a new copy of the result, swaps it in, and drops the old one. That swap is a
file-level operation, so it takes an AccessExclusiveLock, so every reader of the matview waits for
the whole refresh - and the refresh waits for every reader that got there first. On a matview that
exists to serve a dashboard, that is the one thing you cannot afford.

CONCURRENTLY is the other deal. The new result is computed into a temporary table, compared against
what the matview currently holds, and the difference is applied to the existing rows as ordinary
inserts, updates and deletes. The matview's file is never replaced, so it never needs the lock that
replacing a file needs, so readers keep reading throughout.

Nothing is free. The comparison is extra work, the row-by-row application is extra work, the dead
rows it leaves behind are work for vacuum later, and PostgreSQL needs a way to line the old rows up
against the new ones - which is where the unique index comes in, and where the first refusal comes
from.

## It refuses until you give it an index

Two hundred thousand orders over two thousand customers, and the usual grouped matview.

```console runnable
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
$ psql -q -c "CREATE TABLE rc_t (id int PRIMARY KEY, customer text, amount numeric(10,2))"
$ psql -q -c "INSERT INTO rc_t SELECT g, 'c' || (g % 2000), g * 0.75 FROM generate_series(1,200000) g"
$ psql -c "CREATE MATERIALIZED VIEW rc_sum AS SELECT customer, count(*) AS orders, sum(amount) AS total FROM rc_t GROUP BY customer"
SELECT 2000
$ psql -tA -F '|' -c "select hasindexes, ispopulated from pg_matviews where matviewname = 'rc_sum'"
f|t
```

Two thousand rows stored, no indexes on it, populated. Ask for a concurrent refresh.

```console runnable
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum" 2>&1 | head -3
ERROR:  cannot refresh materialized view "public.rc_sum" concurrently
HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
```

Refused, with the schema-qualified name in the error and a hint that is unusually specific about the
fix: a unique index, with no WHERE clause, on one or more columns of the materialized view. Each of
those three conditions is load-bearing. Start with the one people get wrong first.

```console runnable
$ psql -c "CREATE INDEX rc_sum_c ON rc_sum (customer)"
CREATE INDEX
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum" 2>&1 | head -3
ERROR:  cannot refresh materialized view "public.rc_sum" concurrently
HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
```

An index is not enough. The same refusal, word for word, because an ordinary index does not promise
that a row can be identified by that column - and without that promise there is no way to decide
which old row a new row corresponds to. Make it unique and the statement goes through.

```console runnable
$ psql -q -c "DROP INDEX rc_sum_c"
$ psql -c "CREATE UNIQUE INDEX rc_sum_c ON rc_sum (customer)"
CREATE INDEX
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum"
REFRESH MATERIALIZED VIEW
$ psql -tA -F '|' -c "select hasindexes, ispopulated from pg_matviews where matviewname = 'rc_sum'"
t|t
```

`REFRESH MATERIALIZED VIEW`, and `hasindexes` in `pg_matviews` now reads true beside `ispopulated`.
The index is what makes the diff possible: the refresh joins the temporary result against the
matview on the indexed columns, and the uniqueness is what makes that join one row to one row.

Now the WHERE clause condition. A partial unique index is unique only over the rows it covers.

```console runnable
$ psql -q -c "DROP INDEX rc_sum_c" -c "CREATE UNIQUE INDEX rc_sum_p ON rc_sum (customer) WHERE orders > 0"
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum" 2>&1 | head -3
ERROR:  cannot refresh materialized view "public.rc_sum" concurrently
HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
```

Refused again. Even though every row in this matview satisfies `orders > 0`, the server does not look
at the data to decide; a partial index cannot be relied on to cover whatever the next refresh
produces, so it does not qualify. The third condition is about expressions.

```console runnable
$ psql -q -c "DROP INDEX rc_sum_p" -c "CREATE UNIQUE INDEX rc_sum_e ON rc_sum (lower(customer))"
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum" 2>&1 | head -3
ERROR:  cannot refresh materialized view "public.rc_sum" concurrently
HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
```

Also refused. A unique index on `lower(customer)` is perfectly unique here, but the hint says columns
and means it - the diff is built on column equality, and an index over an expression does not give
the refresh a column to match on. Put the plain unique index back.

```console runnable
$ psql -q -c "DROP INDEX rc_sum_e" -c "CREATE UNIQUE INDEX rc_sum_c ON rc_sum (customer)"
$ psql -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'rc_sum'"
rc_sum_c|CREATE UNIQUE INDEX rc_sum_c ON public.rc_sum USING btree (customer)
```

One unique btree index on one column, which is the minimum CONCURRENTLY needs and usually the right
thing anyway: the grouping key of a grouped matview is unique in the result by construction. See
[[indexes]] for the rest of what an index can be, and note that any one qualifying index is enough -
the refresh does not care how many others there are.

## The file stays where it is

The difference between the two forms is visible in the filenode. Capture it, run a plain refresh,
and compare.

```console runnable
$ F=$(psql -tAc "select pg_relation_filenode('rc_sum'::regclass)")
$ psql -c "REFRESH MATERIALIZED VIEW rc_sum"
REFRESH MATERIALIZED VIEW
$ psql -tAc "select pg_relation_filenode('rc_sum'::regclass) <> '$F'::oid"
t
```

A different file, as the previous lesson showed: a plain refresh writes a new heap and swaps it in.
Now the same measurement around a concurrent one.

```console runnable
$ G=$(psql -tAc "select pg_relation_filenode('rc_sum'::regclass)")
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum"
REFRESH MATERIALIZED VIEW
$ psql -tAc "select pg_relation_filenode('rc_sum'::regclass) = '$G'::oid"
t
```

The same file. Nothing was swapped. The rows inside it were changed in place, which is why no
file-level lock was needed, and which is also where the costs come from.

## What the diff actually does

Reset the table's statistics counters, change ten of the two thousand groups, and refresh
concurrently.

```console runnable
$ psql -q -tAc "select pg_stat_reset_single_table_counters('rc_sum'::regclass)"
$ psql -q -c "INSERT INTO rc_t SELECT g, 'c' || (g % 2000), 1.00 FROM generate_series(200001, 200010) g"
$ psql -q -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum"
$ psql -tA -F '|' -c "select n_tup_ins, n_tup_upd, n_tup_del, n_dead_tup from pg_stat_all_tables where relname = 'rc_sum'"
10|0|10|10
```

Ten rows inserted, no rows updated, ten rows deleted, ten dead rows left behind. Read that carefully:
ten groups changed and the refresh did not update them, it deleted the old rows and inserted new
ones. That is how the diff is applied - as a DELETE of the rows that differ followed by an INSERT of
their replacements - and every one of those deleted rows is now dead space in the matview's heap
waiting for vacuum. One thousand nine hundred and ninety unchanged groups were not touched at all,
which is the whole point: the work is proportional to what changed, even though the query that found
out what changed is not.

Compare with the plain form from the same starting point.

```console runnable
$ psql -q -tAc "select pg_stat_reset_single_table_counters('rc_sum'::regclass)"
$ psql -q -c "REFRESH MATERIALIZED VIEW rc_sum"
$ psql -tA -F '|' -c "select n_tup_ins, n_tup_upd, n_tup_del, n_dead_tup from pg_stat_all_tables where relname = 'rc_sum'"
2000|0|0|0
```

Two thousand inserts, no deletes, no dead rows. A plain refresh writes every row into a brand new
file, so there is nothing to delete and nothing left dead - the old file is dropped whole. The two
forms leave the heap in genuinely different states, and over a day of hourly concurrent refreshes the
matview accumulates dead rows the way a busy table does. [[mvcc-and-vacuum]] is where that gets
cleaned up, and [[monitoring]] is where you watch it happen.

## Which one is faster

Both forms on the same matview, with the same data, one after the other.

```console runnable
$ S=$(date +%s%N); psql -q -c "REFRESH MATERIALIZED VIEW rc_sum"; P=$(( ($(date +%s%N) - S) / 1000000 ))
$ S=$(date +%s%N); psql -q -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum"; Q=$(( ($(date +%s%N) - S) / 1000000 ))
$ echo "plain ${P}ms concurrent ${Q}ms"
plain 34ms concurrent 40ms
```

Thirty-four milliseconds against forty. The concurrent form is slower, and it will be slower on any
matview: it does everything the plain form does - run the query, materialise the result - and then
does the comparison and the row changes on top. The numbers here are small and the ratio is not the
interesting part; the interesting part is that you are paying extra time, extra WAL and extra vacuum
work in exchange for not holding a lock. That is a reasonable trade for a matview people read, and a
bad one for a matview nobody is reading at four in the morning.

## It is a transaction like any other

A concurrent refresh can run inside a transaction block, alongside other statements.

```console runnable
$ psql -c "BEGIN; REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum; COMMIT" 2>&1 | head -4
BEGIN
REFRESH MATERIALIZED VIEW
COMMIT
```

BEGIN, the refresh, COMMIT. It is ordinary DML underneath, so it participates in the transaction the
way DML does - roll back and the matview is untouched. [[transactions]] has the general rules.

## The two states it will not start from

CONCURRENTLY and WITH NO DATA are contradictory requests.

```console runnable
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum WITH NO DATA" 2>&1 | head -2
ERROR:  CONCURRENTLY and WITH NO DATA options cannot be used together
```

Refused outright, which makes sense - one of them says keep the matview readable while you replace
its contents, the other says throw the contents away. And an unpopulated matview cannot be filled
concurrently, even with a unique index in place.

```console runnable
$ psql -c "CREATE MATERIALIZED VIEW rc_empty AS SELECT customer, count(*) AS orders FROM rc_t GROUP BY customer WITH NO DATA"
CREATE MATERIALIZED VIEW
$ psql -c "CREATE UNIQUE INDEX rc_empty_c ON rc_empty (customer)"
CREATE INDEX
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_empty" 2>&1 | head -2
ERROR:  CONCURRENTLY cannot be used when the materialized view is not populated
$ psql -c "DROP MATERIALIZED VIEW rc_empty"
DROP MATERIALIZED VIEW
```

`CONCURRENTLY cannot be used when the materialized view is not populated`. There is nothing to
compare the new result against, so there is no diff to apply. The first refresh after a WITH NO DATA
creation has to be a plain one; every refresh after that can be concurrent. A migration that creates
matviews empty and fills them later needs to know this, because the script that fills them cannot be
the same script that keeps them up to date - see [[migrations]].

## The locks, measured

To see the locks a refresh holds you need a refresh that lasts long enough to look at. This matview
takes four seconds to compute on purpose, because its query selects from `pg_sleep`.

```console runnable
$ psql -c "CREATE MATERIALIZED VIEW rc_slow AS SELECT 1 AS k, (SELECT count(*) FROM rc_t) AS n FROM pg_sleep(4)"
SELECT 1
$ psql -q -c "CREATE UNIQUE INDEX rc_slow_k ON rc_slow (k)"
$ psql -tA -F '|' -c "select k, n from rc_slow"
1|200010
```

One row, holding the row count the table had when it was built. Now start a concurrent refresh in the
background, give it a moment, and look at the lock it holds.

```console runnable
$ (psql -q -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_slow" > /dev/null 2>&1 &) ; sleep 1
$ psql -tA -F '|' -c "select mode, granted from pg_locks where relation = 'rc_slow'::regclass"
ExclusiveLock|t
$ psql -tA -F '|' -c "select k, n from rc_slow"
1|200010
$ psql -c "INSERT INTO rc_t VALUES (300001, 'c0', 1.00)"
INSERT 0 1
$ psql -c "SET lock_timeout = '1s'; REFRESH MATERIALIZED VIEW CONCURRENTLY rc_slow" 2>&1 | head -2
SET
ERROR:  canceling statement due to lock timeout
```

Four things in that block, and each one is a claim about CONCURRENTLY.

`ExclusiveLock` is the lock it takes - strong enough to keep other writers of the matview out, and
deliberately weaker than the `AccessExclusiveLock` a plain refresh needs. In PostgreSQL's lock
matrix, ExclusiveLock conflicts with everything except AccessShareLock, which is exactly the lock a
plain SELECT takes.

So the read in the middle succeeds, during the refresh, and returns the old contents. That is the
feature. A reader sees the previous result right up to the moment the refresh commits, and then sees
the new one.

The insert into the base table succeeds too. A refresh reads the table and holds nothing that would
stop a writer, concurrent or not.

And a second concurrent refresh is refused - not because of CONCURRENTLY itself, but because
ExclusiveLock conflicts with ExclusiveLock. With a lock timeout set it gives up after a second; with
no timeout it would wait as long as the first one takes. Two refreshes of the same matview serialise
no matter which form they use.

Now the same examination of a plain refresh.

```console runnable
$ sleep 5
$ (psql -q -c "REFRESH MATERIALIZED VIEW rc_slow" > /dev/null 2>&1 &) ; sleep 1
$ psql -tA -F '|' -c "select mode, granted from pg_locks where relation = 'rc_slow'::regclass"
ExclusiveLock|t
AccessExclusiveLock|t
$ psql -c "SET lock_timeout = '1s'; SELECT k, n FROM rc_slow" 2>&1 | head -2
SET
ERROR:  canceling statement due to lock timeout
$ sleep 5
```

Two locks this time, the second of them `AccessExclusiveLock`, and a plain SELECT that cannot get its
AccessShareLock and dies on the timeout. This is the behaviour the concurrent form exists to avoid,
and it is worth being precise about what it means: not slow, not degraded - unavailable. Every query
touching that matview fails or waits for as long as the refresh runs. [[locking]] has the full
conflict table.

```console runnable
$ psql -tA -F '|' -c "select k, n from rc_slow"
1|200011
```

And the refresh did land, with the row the base table gained along the way.

## The queue forms from both ends

The lock is symmetric, which is the part that bites in production. A reader that holds its snapshot
open blocks the refresh just as hard as the refresh blocks readers. Start a transaction that reads
the matview and then sits there for eight seconds.

```console runnable
$ (psql -q -c "BEGIN; SELECT count(*) FROM rc_sum; SELECT pg_sleep(8); COMMIT" > /dev/null 2>&1 &) ; sleep 2
$ psql -tA -F '|' -c "select mode, granted from pg_locks where relation = 'rc_sum'::regclass"
AccessShareLock|t
$ psql -c "SET lock_timeout = '2s'; REFRESH MATERIALIZED VIEW rc_sum" 2>&1 | head -2
SET
ERROR:  canceling statement due to lock timeout
$ psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY rc_sum"
REFRESH MATERIALIZED VIEW
$ sleep 8
$ psql -tAc "select count(*) from pg_locks where relation = 'rc_sum'::regclass"
0
```

The reader holds `AccessShareLock`. The plain refresh cannot get its AccessExclusiveLock, waits, and
gives up when the two-second timeout fires - and had there been no timeout it would have waited for
the reader, with every subsequent reader queueing behind it, which is how a single long-running
report turns an hourly refresh into an outage. The concurrent refresh in the next line walks straight
past, because AccessShareLock and ExclusiveLock do not conflict. Afterwards the lock table is empty
again.

Always set a `lock_timeout` on a plain refresh. A refresh that fails and retries is an inconvenience;
a refresh that waits behind a report while a queue of readers builds up behind it is an incident. See
[[large-tables]] for the same lesson in other shapes.

## Other engines

Neither of the other two engines has a materialized view, so neither has a concurrent refresh. What
they have instead is a way to make the swap atomic. MySQL's is RENAME TABLE, which takes several
pairs and applies them as one operation.

```console runnable
$ mysql learner -e "drop table if exists rc_m_sum, rc_m_new, rc_m_old, rc_m;"
$ mysql learner -e "create table rc_m (id int primary key, amount decimal(10,2)); insert into rc_m values (1, 10), (2, 20); create table rc_m_sum (n int, total decimal(12,2)); insert into rc_m_sum select count(*), sum(amount) from rc_m;"
$ mysql learner -B -N -e "select concat(n, '|', total) from rc_m_sum"
2|30.00
$ mysql learner -e "insert into rc_m values (3, 30);"
$ mysql learner -e "create table rc_m_new (n int, total decimal(12,2)); insert into rc_m_new select count(*), sum(amount) from rc_m; rename table rc_m_sum to rc_m_old, rc_m_new to rc_m_sum; drop table rc_m_old;"
$ mysql learner -B -N -e "select concat(n, '|', total) from rc_m_sum"
3|60.00
$ mysql learner -e "drop table if exists rc_m_sum, rc_m_new, rc_m_old, rc_m;"
```

Two rows totalling thirty, then a third row, then a fresh summary table built beside the live one and
rotated into place with a single RENAME TABLE naming both pairs. Readers see either the old summary
or the new one and never an empty table, which is as close to a concurrent refresh as the engine
gets - and unlike PostgreSQL's version it rebuilds everything every time.

SQLite has one writer at a time, so the swap is a transaction.

```console runnable
$ rm -f ~/lab/rc.db
$ sqlite3 ~/lab/rc.db "create table t (a real); insert into t values (1.5), (2.5); create table t_sum (n int, total real); insert into t_sum select count(*), sum(a) from t; select n || '|' || total from t_sum;"
2|4.0
$ sqlite3 ~/lab/rc.db "insert into t values (3.5);"
$ sqlite3 ~/lab/rc.db "begin immediate; delete from t_sum; insert into t_sum select count(*), sum(a) from t; commit; select n || '|' || total from t_sum;"
3|7.5
```

`BEGIN IMMEDIATE` takes the write lock up front, the delete and the insert replace the contents, and
the commit publishes both at once. Readers in WAL mode keep reading the old contents until then. It
is the same idea with a smaller blast radius, and the same limitation: the whole summary is
recomputed, because nothing is tracking what changed. [[other-engines]] collects the rest of the
comparison.

```console runnable
$ rm -f ~/lab/rc.db
$ psql -q -c "DROP SCHEMA public CASCADE" -c "CREATE SCHEMA public"
```

The choice between the two forms is not really about speed. A plain refresh is cheaper and simpler
and perfectly correct for a matview nobody is reading. A concurrent refresh costs more of everything
except availability, and availability is usually why the matview exists.


```quiz
id: rc-need
question: "REFRESH MATERIALIZED VIEW CONCURRENTLY on a matview with no indexes is refused. What does the hint ask for?"
options:
  - text: A unique index with no WHERE clause on one or more columns of the materialized view
    correct: true
  - text: Any index at all, so the refresh has somewhere to look up rows
    correct: false
  - text: A primary key, which a materialized view cannot have
    correct: false
  - text: An ANALYZE, so the planner knows how many rows there are
    correct: false
explain: "The concurrent form computes the new result into a temporary table and applies the difference to the existing rows, which means matching each new row against the old one it replaces. A unique index over plain columns is what makes that match one row to one row."
```
```quiz
id: rc-nonunique
question: "You create a plain, non-unique index on the grouping column and try again. What happens?"
options:
  - text: The same refusal and the same hint, because the index does not promise uniqueness
    correct: true
  - text: It works, because the refresh only needs a way to find rows
    correct: false
  - text: It works, but more slowly than with a unique index
    correct: false
  - text: A different error, saying the index is not unique
    correct: false
explain: "The check is on the index's properties, not on the data. A non-unique index would let two old rows match one new row, so it does not qualify, and the server repeats the original refusal verbatim."
```
```quiz
id: rc-shape
question: "Which of these unique indexes qualifies?"
options:
  - text: A unique btree index on one or more of the matview's columns, with no WHERE clause
    correct: true
  - text: A unique index with WHERE orders > 0, when every stored row satisfies that condition
    correct: false
  - text: A unique index on lower(customer)
    correct: false
  - text: Any two indexes together, if between them they cover every column
    correct: false
explain: "Partial and expression indexes are both refused with the same message. The server does not inspect the data to decide whether a partial index happens to cover every row, and the diff is built on column equality, so an expression gives it nothing to match on."
```
```quiz
id: rc-heap
question: "What happens to the matview's relation filenode across each form of refresh?"
options:
  - text: A plain refresh changes it and a concurrent refresh leaves it alone
    correct: true
  - text: Both change it, because both replace the contents
    correct: false
  - text: Neither changes it, because the matview keeps its identity
    correct: false
  - text: A plain refresh leaves it alone and a concurrent refresh changes it
    correct: false
explain: "A plain refresh writes a new heap and swaps it in, which is why it needs an AccessExclusiveLock. A concurrent refresh changes rows inside the existing heap, which is why it does not."
```
```quiz
id: rc-stats
question: "Ten groups out of two thousand change, and a concurrent refresh runs. What do the matview's row statistics show?"
options:
  - text: Ten inserts, ten deletes and ten dead rows, with the other groups untouched
    correct: true
  - text: Ten updates, because ten existing rows changed value
    correct: false
  - text: Two thousand inserts, because the whole result was recomputed
    correct: false
  - text: Nothing, because a refresh is not ordinary DML
    correct: false
explain: "The query still runs over the whole base table, but the changes applied to the matview are only the differing rows, and they are applied as a delete of the old row and an insert of the new one. Those deleted rows are dead space until vacuum reclaims them."
```
```quiz
id: rc-cost
question: "Which refresh form is faster on the same matview and the same data?"
options:
  - text: The plain one, because the concurrent one does the same work plus a comparison and row changes
    correct: true
  - text: The concurrent one, because it only touches the rows that changed
    correct: false
  - text: They are the same, because the query is the same
    correct: false
  - text: It depends on how many rows changed, so neither is reliably faster
    correct: false
explain: "Both forms run the whole query. The concurrent form then materialises the result into a temporary table, compares it against the stored rows and applies the difference, so it is strictly more work. What it buys is the lock, not the clock."
```
```quiz
id: rc-locks
question: "What lock does a concurrent refresh hold, and what does that allow?"
options:
  - text: An ExclusiveLock, which lets plain readers through and keeps a second refresh out
    correct: true
  - text: An AccessExclusiveLock, like the plain form, but for less time
    correct: false
  - text: No lock at all, which is why it is called concurrent
    correct: false
  - text: An AccessShareLock, the same lock a SELECT takes
    correct: false
explain: "ExclusiveLock conflicts with everything except AccessShareLock, the lock a plain SELECT takes. So readers keep reading the previous contents while the refresh runs, and a second refresh of the same matview waits or times out."
```
```quiz
id: rc-states
question: "Which two requests does CONCURRENTLY refuse outright?"
options:
  - text: Combining it with WITH NO DATA, and running it on a matview that is not populated
    correct: true
  - text: Running it inside a transaction block, and running it on a matview with no index
    correct: false
  - text: Running it on a matview built over another matview, and running it twice in a row
    correct: false
  - text: Running it on a grouped query, and running it on a query with a window function
    correct: false
explain: "Both refusals come from the same cause: a diff needs something to compare against. WITH NO DATA says discard the contents, and an unpopulated matview has no contents. The first refresh after a WITH NO DATA creation has to be a plain one."
```
```quiz
id: rc-engines
question: "How do MySQL and SQLite do this?"
options:
  - text: Neither has materialized views; the equivalent is a summary table swapped in with RENAME TABLE or replaced inside a transaction
    correct: true
  - text: MySQL has REFRESH CONCURRENTLY and SQLite does not
    correct: false
  - text: Both have materialized views that refresh themselves as the base table changes
    correct: false
  - text: Both refuse the statement, and there is no way to get the same effect
    correct: false
explain: "MySQL's RENAME TABLE applies several renames as one operation, so a freshly built summary table can be rotated into place without readers ever seeing an empty one. SQLite's single writer makes a BEGIN IMMEDIATE transaction do the same job. Both rebuild everything every time."
```

```mistakes
- mistake: "Reaching for CONCURRENTLY without building the unique index first"
  fix: "The statement is refused outright, not downgraded to a plain refresh. Create the unique index when you create the matview, in the same migration, so the refresh job never meets this error in production."
- mistake: "Creating a plain index and expecting it to count"
  fix: "The refusal is about uniqueness, and the message is identical, so it looks as though the index did nothing. Check the index definition rather than its existence - pg_indexes shows the word UNIQUE or it does not."
- mistake: "Making the unique index partial"
  fix: "A WHERE clause disqualifies it even when the condition is true for every stored row. The server reasons about the index's definition, not the current data, because the next refresh may produce rows the index does not cover."
- mistake: "Indexing an expression instead of a column"
  fix: "A unique index on lower(customer) is refused the same way. The diff matches rows on column equality, so the index has to be over columns - index the expression as a stored column of the matview if you need both."
- mistake: "Expecting the concurrent form to be the faster one"
  fix: "It is slower, always: the whole query runs either way, and the comparison and the row changes are extra. Choose it for availability, and keep the plain form for matviews nobody reads while they refresh."
- mistake: "Forgetting that a concurrent refresh leaves dead rows"
  fix: "Every changed group is a delete and an insert, so a frequently refreshed matview bloats like a busy table. Let autovacuum see it, or vacuum it after the refresh, and watch n_dead_tup rather than assuming a matview is static."
- mistake: "Running two refresh jobs against the same matview"
  fix: "ExclusiveLock conflicts with itself, so the second one waits for the first however they are spelled. Two overlapping cron entries do not halve the staleness, they build a queue - make the job refuse to start when one is already running."
- mistake: "Using CONCURRENTLY for the first refresh after WITH NO DATA"
  fix: "It is refused, because an unpopulated matview gives the diff nothing to compare against. The script that fills a new matview has to use the plain form; only the ones that keep it up to date can be concurrent."
- mistake: "Running a plain refresh with no lock_timeout"
  fix: "One long reader is enough to make it wait, and every reader that arrives after it queues behind the refresh. A timeout turns an outage into a retry, and the retry is nearly always the right answer."
- mistake: "Assuming the matview is merely slow during a plain refresh"
  fix: "It is unavailable. Readers cannot get an AccessShareLock, so they wait for the whole refresh or fail on their own timeout. That is the behaviour the concurrent form removes, and the only reason to pay for it."
```

## Practice

```task
id: xr-index
title: "The index the concurrent form requires"
goal: |
  Work in `/home/learner/lab/views/concurrent/index`. The table `xr_t (id int PRIMARY KEY, customer
  text, amount numeric(10,2))` holds twenty thousand rows over five hundred customers, and the
  materialized view `xr_sum` groups them into the customer, a count of rows as `orders` and a sum of
  amounts as `total`. It has no indexes.

  Find out what a concurrent refresh needs, by asking for one and then satisfying the hint. Try it
  three times: as it stands, with a plain index on `customer` named `xr_sum_c`, and with that index
  replaced by a unique one of the same name.

  Write four files:

  1. `first.txt`: the error and the hint from the first attempt, two lines.
  2. `plain.txt`: the same two lines from the attempt with the non-unique index.
  3. `ok.txt`: one line, the command tag the successful refresh prints.
  4. `idx.txt`: one line, `indexname|indexdef` for the index that made it work.
folder: /home/learner/lab/views/concurrent/index
setup: |
  mkdir -p /home/learner/lab/views/concurrent/index
  rm -f /home/learner/lab/views/concurrent/index/*.txt
  psql -q -c "DROP MATERIALIZED VIEW IF EXISTS xr_sum" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xr_t CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_t (id int PRIMARY KEY, customer text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xr_t SELECT g, 'c' || (g % 500), g * 0.50 FROM generate_series(1,20000) g" 2>/dev/null
  psql -q -c "CREATE MATERIALIZED VIEW xr_sum AS SELECT customer, count(*) AS orders, sum(amount) AS total FROM xr_t GROUP BY customer" 2>/dev/null
hints:
  - "The error goes to standard error; redirect it and keep the first two lines."
  - "A plain index and a unique index cannot share a name, so drop one before creating the other."
  - "pg_indexes gives both the name and the regenerated definition, which spells out UNIQUE."
checks:
  - name: The first attempt is refused with a hint that names the fix
    run: cd /home/learner/lab/views/concurrent/index && test -s first.txt && cat first.txt
    expect: |
      ERROR:  cannot refresh materialized view "public.xr_sum" concurrently
      HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
  - name: An index that is not unique changes nothing
    run: cd /home/learner/lab/views/concurrent/index && test -s plain.txt && cat plain.txt
    expect: |
      ERROR:  cannot refresh materialized view "public.xr_sum" concurrently
      HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
  - name: With a unique index it goes through
    run: cd /home/learner/lab/views/concurrent/index && test -s ok.txt && cat ok.txt
    expect: "REFRESH MATERIALIZED VIEW"
  - name: And the catalog shows what kind of index it was
    run: cd /home/learner/lab/views/concurrent/index && test -s idx.txt && cat idx.txt
    expect: "xr_sum_c|CREATE UNIQUE INDEX xr_sum_c ON public.xr_sum USING btree (customer)"
solution: |
  cd /home/learner/lab/views/concurrent/index
  psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY xr_sum" 2>&1 | head -2 > first.txt
  psql -q -c "CREATE INDEX xr_sum_c ON xr_sum (customer)"
  psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY xr_sum" 2>&1 | head -2 > plain.txt
  psql -q -c "DROP INDEX xr_sum_c" -c "CREATE UNIQUE INDEX xr_sum_c ON xr_sum (customer)"
  psql -c "REFRESH MATERIALIZED VIEW CONCURRENTLY xr_sum" | sed -n '1p' > ok.txt
  psql -q -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'xr_sum'" > idx.txt
  cat first.txt plain.txt ok.txt idx.txt
```

```task
id: xr-diff
title: "What the two forms leave behind"
goal: |
  Work in `/home/learner/lab/views/concurrent/diff`. The table `xr_d` holds twenty thousand rows
  over five hundred customers, and `xr_dsum` is the same grouped materialized view with a unique
  index on `customer` already in place.

  Measure the difference between the two refresh forms. First capture the relation filenode, run a
  plain refresh and record whether the filenode changed; then capture it again, run a concurrent
  refresh and record whether it stayed the same. Then reset the matview's statistics counters, add
  five rows to the base table with ids 20001 to 20005 and an amount of 1.00 each, refresh
  concurrently and read the row counters; reset them again, run a plain refresh and read them again.

  Write four files:

  1. `node.txt`: two lines, whether the filenode changed under the plain refresh and whether it was
     unchanged under the concurrent one.
  2. `conc.txt`: one line, `n_tup_ins|n_tup_del|n_dead_tup` after the concurrent refresh.
  3. `full.txt`: one line, the same three counters after the plain refresh.
  4. `rows.txt`: one line, the number of rows in the matview and the number of distinct customers in
     the table, to show both forms arrived at the same answer.
folder: /home/learner/lab/views/concurrent/diff
setup: |
  mkdir -p /home/learner/lab/views/concurrent/diff
  rm -f /home/learner/lab/views/concurrent/diff/*.txt
  psql -q -c "DROP MATERIALIZED VIEW IF EXISTS xr_dsum" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xr_d CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_d (id int PRIMARY KEY, customer text, amount numeric(10,2))" 2>/dev/null
  psql -q -c "INSERT INTO xr_d SELECT g, 'c' || (g % 500), g * 0.50 FROM generate_series(1,20000) g" 2>/dev/null
  psql -q -c "CREATE MATERIALIZED VIEW xr_dsum AS SELECT customer, count(*) AS orders, sum(amount) AS total FROM xr_d GROUP BY customer" 2>/dev/null
  psql -q -c "CREATE UNIQUE INDEX xr_dsum_c ON xr_dsum (customer)" 2>/dev/null
hints:
  - "pg_relation_filenode of the matview's regclass, into a shell variable, then compared after."
  - "pg_stat_reset_single_table_counters takes the same regclass and returns nothing useful; -q -tAc keeps it quiet."
  - "Five changed groups is five rows of difference, whatever the five hundred unchanged ones do."
checks:
  - name: One form replaces the file and the other does not
    run: cd /home/learner/lab/views/concurrent/diff && test -s node.txt && cat node.txt
    expect: |
      t
      t
  - name: The concurrent refresh touched only what changed
    run: cd /home/learner/lab/views/concurrent/diff && test -s conc.txt && cat conc.txt
    expect: "5|5|5"
  - name: The plain refresh wrote every row and left nothing dead
    run: cd /home/learner/lab/views/concurrent/diff && test -s full.txt && cat full.txt
    expect: "500|0|0"
  - name: Both arrive at the same contents
    run: cd /home/learner/lab/views/concurrent/diff && test -s rows.txt && cat rows.txt
    expect: "500|500"
solution: |
  cd /home/learner/lab/views/concurrent/diff
  N=$(psql -tAc "select pg_relation_filenode('xr_dsum'::regclass)")
  psql -q -c "REFRESH MATERIALIZED VIEW xr_dsum"
  psql -q -tAc "select pg_relation_filenode('xr_dsum'::regclass) <> '$N'::oid" > node.txt
  M=$(psql -tAc "select pg_relation_filenode('xr_dsum'::regclass)")
  psql -q -c "REFRESH MATERIALIZED VIEW CONCURRENTLY xr_dsum"
  psql -q -tAc "select pg_relation_filenode('xr_dsum'::regclass) = '$M'::oid" >> node.txt
  psql -q -tAc "select pg_stat_reset_single_table_counters('xr_dsum'::regclass)" > /dev/null
  psql -q -c "INSERT INTO xr_d SELECT g, 'c' || (g % 500), 1.00 FROM generate_series(20001, 20005) g"
  psql -q -c "REFRESH MATERIALIZED VIEW CONCURRENTLY xr_dsum"
  psql -q -tA -F '|' -c "select n_tup_ins, n_tup_del, n_dead_tup from pg_stat_all_tables where relname = 'xr_dsum'" > conc.txt
  psql -q -tAc "select pg_stat_reset_single_table_counters('xr_dsum'::regclass)" > /dev/null
  psql -q -c "REFRESH MATERIALIZED VIEW xr_dsum"
  psql -q -tA -F '|' -c "select n_tup_ins, n_tup_del, n_dead_tup from pg_stat_all_tables where relname = 'xr_dsum'" > full.txt
  psql -q -tA -F '|' -c "select (select count(*) from xr_dsum), (select count(distinct customer) from xr_d)" > rows.txt
  cat node.txt conc.txt full.txt rows.txt
```

```task
id: xr-locks
title: "Who gets through and who waits"
goal: |
  Work in `/home/learner/lab/views/concurrent/locks`. The matview `xr_slow` is built over a query
  that takes six seconds on purpose - `SELECT 1 AS k, (SELECT count(*) FROM xr_l) AS n FROM
  pg_sleep(6)` - and it has a unique index on `k`, so both refresh forms are available. The table
  `xr_l` holds a thousand rows.

  Show what each form lets through. Start a concurrent refresh in the background, wait a second,
  record the lock it holds, and read the matview while it runs. Wait for it to finish, then do the
  same with a plain refresh: record its locks, and try the same read with `lock_timeout` set to one
  second. Then wait for it to finish and read the matview once more.

  Write four files:

  1. `conc.txt`: two lines - `mode|granted` during the concurrent refresh, then the row the read
     returned.
  2. `plain.txt`: the `mode|granted` lines held during the plain refresh.
  3. `blocked.txt`: one line, what the read said when it could not get its lock.
  4. `after.txt`: one line, the row the matview returns once everything has finished.
folder: /home/learner/lab/views/concurrent/locks
setup: |
  mkdir -p /home/learner/lab/views/concurrent/locks
  rm -f /home/learner/lab/views/concurrent/locks/*.txt
  psql -q -c "DROP MATERIALIZED VIEW IF EXISTS xr_slow" 2>/dev/null
  psql -q -c "DROP TABLE IF EXISTS xr_l CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xr_l (id int PRIMARY KEY, v int)" 2>/dev/null
  psql -q -c "INSERT INTO xr_l SELECT g, g FROM generate_series(1,1000) g" 2>/dev/null
  psql -q -c "CREATE MATERIALIZED VIEW xr_slow AS SELECT 1 AS k, (SELECT count(*) FROM xr_l) AS n FROM pg_sleep(6)" 2>/dev/null
  psql -q -c "CREATE UNIQUE INDEX xr_slow_k ON xr_slow (k)" 2>/dev/null
hints:
  - "Put the refresh in a background subshell with its output discarded, then sleep a second before looking."
  - "pg_locks joined to nothing, filtered on the matview's regclass, gives mode and granted."
  - "The read that fails prints SET first, because the statement before it succeeded; keep the second line."
checks:
  - name: A concurrent refresh holds one lock and lets the read through
    run: cd /home/learner/lab/views/concurrent/locks && test -s conc.txt && cat conc.txt
    expect: |
      ExclusiveLock|t
      1|1000
  - name: A plain refresh takes the lock that replaces the file as well
    run: cd /home/learner/lab/views/concurrent/locks && test -s plain.txt && cat plain.txt
    expect: |
      ExclusiveLock|t
      AccessExclusiveLock|t
  - name: And the reader does not get in
    run: cd /home/learner/lab/views/concurrent/locks && test -s blocked.txt && cat blocked.txt
    expect: "ERROR:  canceling statement due to lock timeout"
  - name: Both refreshes landed the same row
    run: cd /home/learner/lab/views/concurrent/locks && test -s after.txt && cat after.txt
    expect: "1|1000"
solution: |
  cd /home/learner/lab/views/concurrent/locks
  (psql -q -c "REFRESH MATERIALIZED VIEW CONCURRENTLY xr_slow" > /dev/null 2>&1 &) ; sleep 1
  psql -q -tA -F '|' -c "select mode, granted from pg_locks where relation = 'xr_slow'::regclass" > conc.txt
  psql -q -tA -F '|' -c "select k, n from xr_slow" >> conc.txt
  sleep 7
  (psql -q -c "REFRESH MATERIALIZED VIEW xr_slow" > /dev/null 2>&1 &) ; sleep 1
  psql -q -tA -F '|' -c "select mode, granted from pg_locks where relation = 'xr_slow'::regclass" > plain.txt
  psql -c "SET lock_timeout = '1s'; SELECT k, n FROM xr_slow" 2>&1 | sed -n '2p' > blocked.txt
  sleep 7
  psql -q -tA -F '|' -c "select k, n from xr_slow" > after.txt
  cat conc.txt plain.txt blocked.txt after.txt
```
