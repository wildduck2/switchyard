---
id: explain-analyze
title: "EXPLAIN ANALYZE"
summary: "ANALYZE runs the statement and prints what happened beside what the planner expected. This lesson reads the measured half of a plan: actual rows against estimated rows, the loop count that makes a per-row average out of a total, rows removed by a filter, nodes that never executed, the sort method, and the two numbers in the summary. It also shows the two things ANALYZE will do to your data if you are not careful."
minutes: 50
objectives:
  - Read actual rows, loops and actual time, and say which of them is an average
  - Compare an estimate against the measurement beside it and judge the gap
  - Read rows removed by a filter, a never executed node and a one-time filter
  - Read the sort method and the hash memory out of a measured plan
  - Tell planning time from execution time
  - Run ANALYZE on a statement that writes without losing the data
sources:
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
  - title: "PostgreSQL using EXPLAIN ANALYZE"
    url: https://www.postgresql.org/docs/18/using-explain.html#USING-EXPLAIN-ANALYZE
resources:
  - kind: reference
    title: "MySQL EXPLAIN ANALYZE"
    url: https://dev.mysql.com/doc/refman/8.4/en/explain.html
  - kind: reference
    title: "SQLite command line shell"
    url: https://www.sqlite.org/cli.html
---

The plans in the previous lesson were predictions. Every number in them came out of the catalog and the cost settings, and not one of them was measured. `ANALYZE` is the option that changes that: it runs the statement, times every node, counts the rows every node produced, and prints those measurements beside the estimates.

That gives you the one comparison this module is built around. The planner chose a plan because it expected a node to produce two thousand rows; the measurement says it produced thirty-eight. The plan is not wrong because it is slow, it is slow because the estimate was wrong, and the measured plan is where you see which estimate it was.

Two warnings before the first command. `ANALYZE` runs the statement, which means an `UPDATE` with `ANALYZE` updates and a `DELETE` with `ANALYZE` deletes. And the option has nothing to do with the `ANALYZE` statement that collects statistics, which is covered in its own lesson later in this module. Same word, two unrelated things.

## The table

The same shape as the previous lesson: a hundred thousand rows spread over fifty customers, with the statistics collected at a high enough target that every estimate below is exact.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists ea_t" -c "drop table if exists ea_c" -c "create table ea_c (id int primary key, name text not null)" -c "insert into ea_c select g, 'customer-' || g from generate_series(1, 50) g" -c "create table ea_t (id bigint generated always as identity primary key, cust int not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into ea_t (cust, amount, note) select (g % 50) + 1, ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 100000) g" -c "create index ea_t_cu on ea_t (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ea_t, ea_c" && psql -tAq -c "select count(*) || ' rows in ' || pg_size_pretty(pg_table_size('ea_t')) from ea_t"
100000 rows in 6712 kB
```

## What ANALYZE adds

Here is the whole thing with no options switched off, which is almost never how you want to read it, but you should see it once.

```console runnable
$ psql -tAq -c "explain (analyze) select count(*) from ea_t where cust = 7"
Aggregate  (cost=48.29..48.30 rows=1 width=8) (actual time=0.182..0.182 rows=1.00 loops=1)
  Buffers: shared hit=1 read=4
  ->  Index Only Scan using ea_t_cu on ea_t  (cost=0.29..43.29 rows=2000 width=0) (actual time=0.058..0.137 rows=2000.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=1 read=4
Planning:
  Buffers: shared hit=91
Planning Time: 0.105 ms
Execution Time: 0.201 ms
```

Every line now carries a second pair of brackets. The first pair is the estimate, which is what the previous lesson took apart. The second pair is the measurement: `actual time=0.058..0.137` is the first row and the last row in milliseconds, `rows=2000.00` is how many rows the node actually produced, and `loops=1` is how many times the node was run.

Two lines at the bottom are not nodes at all. `Planning Time` is how long the planner spent choosing this plan, and `Execution Time` is how long running it took. They are separate numbers for a reason that matters: a statement that takes six milliseconds, five of them in planning, has a planning problem and not a query problem, and no amount of indexing will fix it.

The `Buffers` lines come for free: since PostgreSQL 18, `ANALYZE` turns `BUFFERS` on by default. They are the subject of the next lesson and are switched off for the rest of this one.

Run the command again and every one of those numbers will be different, because they are measurements of a real machine with a real cache and a real scheduler. The row counts will not change. That is the whole reason the course prints plans the way it does next.

## The four options that make it readable

`COSTS OFF` removes the estimates, `TIMING OFF` removes the per-node times, `SUMMARY OFF` removes the two lines at the bottom, and `BUFFERS OFF` removes the buffer counts. What is left is the shape and the row counts, which are the same on every machine and in every run.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from ea_t where cust = 7"
Aggregate (actual rows=1.00 loops=1)
  ->  Index Only Scan using ea_t_cu on ea_t (actual rows=2000.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
```

This is the form the course uses whenever a measured plan has to be printed and compared. It is also a useful form to paste into a bug report, because it carries no timings for somebody to argue about.

`TIMING OFF` is not only for tidiness. Timing a node means reading the clock twice per row, and on a machine with a slow clock source that overhead is large enough to show up in the total. If `Execution Time` looks implausible next to how long the statement takes without `EXPLAIN`, turn the timing off and look again: the row counts are still there and they cost almost nothing to collect.

## The estimate and the actual

Now the comparison the option exists for. Two statements, costs left on this time.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from ea_t where cust = 7" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from ea_t where cust = 7 and note like '%99%'"
Aggregate  (cost=48.29..48.30 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Index Only Scan using ea_t_cu on ea_t  (cost=0.29..43.29 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
Aggregate  (cost=887.50..887.51 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Bitmap Heap Scan on ea_t  (cost=23.31..887.31 rows=74 width=0) (actual rows=38.00 loops=1)
        Recheck Cond: (cust = 7)
        Filter: (note ~~ '%99%'::text)
        Rows Removed by Filter: 1962
        Heap Blocks: exact=833
        ->  Bitmap Index Scan on ea_t_cu  (cost=0.00..23.29 rows=2000 width=0) (actual rows=2000.00 loops=1)
              Index Cond: (cust = 7)
              Index Searches: 1
```

The first node estimated two thousand rows and produced two thousand. The planner had a statistic for the condition and the statistic was right.

The second added a pattern to the same condition. The estimate on the bitmap heap scan is seventy-four rows; the measurement is thirty-eight. There is no statistic about how many rows contain a given run of characters, so the planner applied a fixed assumption and the assumption was out by a factor of two.

A factor of two is nothing. What you are looking for is a factor of a hundred, because that is where the planner chooses the wrong shape: an estimate of ten rows on the inner side of a nested loop is a different plan from an estimate of ten thousand, and when the ten turns out to be ten thousand the loop runs ten thousand times. Reading a measured plan is mostly scanning down the tree for the first node where the two numbers disagree badly, because every estimate above it was built on that one.

## Rows removed by the filter

A node that produced a thousand rows may have looked at a great many more.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select note from ea_t where cust = 7 and amount > 50"
Bitmap Heap Scan on ea_t (actual rows=1000.00 loops=1)
  Recheck Cond: (cust = 7)
  Filter: (amount > '50'::numeric)
  Rows Removed by Filter: 1000
  Heap Blocks: exact=833
  ->  Bitmap Index Scan on ea_t_cu (actual rows=2000.00 loops=1)
        Index Cond: (cust = 7)
        Index Searches: 1
```

The bitmap index scan handed two thousand rows to the heap scan, the filter on the amount threw away a thousand of them, and a thousand came out. `Rows Removed by Filter` is the work that did not show up in the output, and it is the number that tells you an index would help: two thousand rows read to return one thousand is fine, and two thousand read to return one is an index waiting to be created.

The line only appears when the node removed something. A node with no `Rows Removed by Filter` line removed nothing.

## Loops, and what actual rows means

This is the single most misread number in a measured plan.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select c.name, t.note from ea_c c join ea_t t on t.cust = c.id where c.id < 4 and t.amount < 1"
Nested Loop (actual rows=60.00 loops=1)
  ->  Seq Scan on ea_c c (actual rows=3.00 loops=1)
        Filter: (id < 4)
        Rows Removed by Filter: 47
  ->  Bitmap Heap Scan on ea_t t (actual rows=20.00 loops=3)
        Recheck Cond: (c.id = cust)
        Filter: (amount < '1'::numeric)
        Rows Removed by Filter: 1980
        Heap Blocks: exact=2500
        ->  Bitmap Index Scan on ea_t_cu (actual rows=2000.00 loops=3)
              Index Cond: (cust = c.id)
              Index Searches: 3
```

The nested loop produced sixty rows. The bitmap heap scan under it says `rows=20.00 loops=3`, which does not mean it produced twenty rows. It was run three times, once per row from the outer side, and twenty is the average of the three runs. The total is twenty times three, which is the sixty at the top.

Everything in a looped node is a per-loop average: `Rows Removed by Filter: 1980` means each of the three runs threw away about that many, so nearly six thousand rows were examined and sixty survived. The `Heap Blocks: exact=2500` line is the exception, being a total across the loops.

Multiplying back is not optional. A node reporting two rows with a hundred thousand loops is two hundred thousand rows of work, and it will be the slowest thing in the plan while looking like the cheapest.

## A plan that runs once per row

The same arithmetic, in the shape where it bites hardest.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select c.name, (select count(*) from ea_t t where t.cust = c.id and t.amount > 90) from ea_c c where c.id < 4"
Seq Scan on ea_c c (actual rows=3.00 loops=1)
  Filter: (id < 4)
  Rows Removed by Filter: 47
  SubPlan 1
    ->  Aggregate (actual rows=1.00 loops=3)
          ->  Bitmap Heap Scan on ea_t t (actual rows=196.67 loops=3)
                Recheck Cond: (cust = c.id)
                Filter: (amount > '90'::numeric)
                Rows Removed by Filter: 1803
                Heap Blocks: exact=2500
                ->  Bitmap Index Scan on ea_t_cu (actual rows=2000.00 loops=3)
                      Index Cond: (cust = c.id)
                      Index Searches: 3
```

The subquery is correlated, so it cannot be run once in advance: it has to be run for each row the outer scan produces. `loops=3` says it was, and `rows=196.67` is the average over those three runs, which is why it has a fraction in it. The three runs together produced five hundred and ninety rows.

Three loops is nothing. The same plan over a table where the outer side produces a hundred thousand rows runs the subquery a hundred thousand times, and the only sign of it in the plan is the loop count on a node whose own numbers look small.

## Never executed

A node can be in the plan and never run at all.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select c.name, t.note from ea_c c join ea_t t on t.cust = c.id where c.id = 999"
Nested Loop (actual rows=0.00 loops=1)
  ->  Seq Scan on ea_c c (actual rows=0.00 loops=1)
        Filter: (id = 999)
        Rows Removed by Filter: 50
  ->  Index Scan using ea_t_cu on ea_t t (never executed)
        Index Cond: (cust = 999)
        Index Searches: 0
```

The outer scan found no customer with that identity, so the inner side of the nested loop was never reached. PostgreSQL prints `never executed` where the measurements would be, and the index searches line agrees at zero.

This is not a problem and not a warning. It is what a nested loop looks like when the outer side is empty, and it is worth recognising so that you do not go looking for the missing numbers.

## A node the planner removed

A different kind of nothing.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select note from ea_t where cust = 7 and cust = 8"
Result (actual rows=0.00 loops=1)
  One-Time Filter: false
```

The condition asks for rows where one column equals two different constants, which is a contradiction the planner can see at plan time. It replaced the whole scan with a node that produces nothing. There is no table access in the plan at all, measured or otherwise, and `One-Time Filter: false` is the planner telling you it worked out the answer without looking.

## The sort, in memory

A sort node measures itself.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select * from ea_t where cust = 7 order by amount" | grep -E "Sort|Scan on"
Sort (actual rows=2000.00 loops=1)
  Sort Key: amount
  Sort Method: quicksort  Memory: 158kB
  ->  Bitmap Heap Scan on ea_t (actual rows=2000.00 loops=1)
        ->  Bitmap Index Scan on ea_t_cu (actual rows=2000.00 loops=1)
```

`Sort Method: quicksort  Memory: 158kB` says the two thousand rows fitted in the memory the sort was allowed and were sorted in one pass. The method and the memory are measurements: you do not get them from a plain `EXPLAIN`, because nothing has sorted anything.

## The sort, on disk

The same sort over the whole table.

```console runnable
$ psql -tAq -c "show work_mem" -c "explain (analyze, costs off, timing off, summary off, buffers off) select * from ea_t order by amount" | grep -E "MB|Sort Method" && psql -tAq -c "set work_mem = '64kB'" -c "explain (analyze, costs off, timing off, summary off, buffers off) select * from ea_t order by amount" | grep "Sort Method"
4MB
  Sort Method: external merge  Disk: 4696kB
  Sort Method: external merge  Disk: 4728kB
```

A hundred thousand rows do not fit in the four megabytes of `work_mem` this server allows, so the sort wrote runs to disk and merged them. `external merge` is the method and `Disk: 4696kB` is how much it wrote.

The second run allows sixty-four kilobytes instead of four megabytes, and the plan writes slightly more, not less: less memory means shorter runs and more merging, so the amount on disk goes up. The practical reading is that an `external merge` line is an invitation to check `work_mem`, and that the disk figure tells you roughly how much memory the sort would have needed to stay in one.

## The hash

A hash join measures its hash table the same way.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select c.name, count(*) from ea_c c join ea_t t on t.cust = c.id group by c.name" | grep -E "Aggregate|Hash|Buckets"
HashAggregate (actual rows=50.00 loops=1)
  ->  Hash Join (actual rows=100000.00 loops=1)
        Hash Cond: (t.cust = c.id)
        ->  Hash (actual rows=50.00 loops=1)
              Buckets: 1024  Batches: 1  Memory Usage: 11kB
```

`Buckets: 1024  Batches: 1  Memory Usage: 11kB` says the fifty rows of the small side were loaded into a hash table of a thousand buckets in one batch. The number to watch is the batches: anything above one means the hash did not fit in `work_mem` and was split into pieces, which costs a write and a read of both sides for every batch after the first.

## ANALYZE runs the statement

The warning from the top of the lesson, demonstrated.

```console runnable
$ psql -tAq -c "begin" -c "explain (analyze, costs off, timing off, summary off, buffers off) update ea_t set amount = amount + 1 where cust = 7" -c "select 'inside the transaction customer 7 totals ' || sum(amount) from ea_t where cust = 7" -c "rollback" -c "select 'after the rollback customer 7 totals ' || sum(amount) from ea_t where cust = 7"
Update on ea_t (actual rows=0.00 loops=1)
  ->  Bitmap Heap Scan on ea_t (actual rows=2000.00 loops=1)
        Recheck Cond: (cust = 7)
        Heap Blocks: exact=833
        ->  Bitmap Index Scan on ea_t_cu (actual rows=2000.00 loops=1)
              Index Cond: (cust = 7)
              Index Searches: 1
inside the transaction customer 7 totals 101620.00
after the rollback customer 7 totals 99620.00
```

The update ran. Inside the transaction the total for that customer is two thousand higher, because two thousand rows each gained one, and the plan says so: the bitmap heap scan under the modify node reports two thousand rows. The rollback is what undoes it.

Note the top line. `Update on ea_t (actual rows=0.00 loops=1)` reports no rows because a modifying statement produces none unless you ask for `RETURNING`. The row count you want is on the scan underneath.

The habit worth forming is simple. Wrap every `EXPLAIN (ANALYZE)` of an `INSERT`, `UPDATE`, `DELETE` or `MERGE` in a transaction you roll back, and type the rollback before you type the explain. What the [[transactions]] module said about a rollback holds here unchanged: the rows come back as they were, and nothing outside the transaction ever saw the change.

## MySQL

MySQL has had the same feature since 8.0.18, spelled as its own keyword.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 100000; drop table if exists ea_m; create table ea_m (id int primary key auto_increment, cust int not null, note text not null, index ea_m_cu (cust)) engine = innodb; insert into ea_m (cust, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 50000) select (n % 50) + 1, concat('note for row ', n) from s; analyze table ea_m;" | tail -1; mysql learner -N -B --raw -e "explain analyze select count(*) from ea_m where cust = 7;"
learner.ea_m	analyze	status	OK
-> Aggregate: count(0)  (cost=200 rows=1) (actual time=0.114..0.114 rows=1 loops=1)
    -> Covering index lookup on ea_m using ea_m_cu (cust=7)  (cost=100 rows=1000) (actual time=0.0284..0.0818 rows=1000 loops=1)
```

The format is the tree format from the previous lesson with a second pair of brackets added, and the fields are the ones PostgreSQL prints: a first-row time, a last-row time, a row count and a loop count. The estimate of a thousand rows and the measurement of a thousand rows sit side by side, which is the comparison that matters.

The differences are in what is not there. There is no sort method, no hash memory, no buffer accounting, no planning time, and no equivalent of `TIMING OFF`, so there is no way to ask for the row counts without the clock. There is also only one output format.

```console runnable
$ mysql learner -N -B --raw -e "explain analyze format=json select count(*) from ea_m where cust = 7;"
ERROR 1235 (42000) at line 1: This version of MySQL doesn't yet support 'EXPLAIN ANALYZE with JSON format'
```

## SQLite

SQLite has nothing of the kind. `EXPLAIN QUERY PLAN` prints the shape it intends to use and runs nothing, and there is no option that makes it measure.

What the shell offers instead is a set of counters for the statement as a whole.

```console runnable
$ cd /home/learner/lab/ea-probe && rm -f ea.db && sqlite3 ea.db "create table ea_s (id integer primary key, cust integer, note text); insert into ea_s (cust, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select (n % 50) + 1, 'note for row ' || n from s; create index ea_s_cu on ea_s (cust); analyze;" && sqlite3 ea.db "explain query plan select count(*) from ea_s where cust = 7" && sqlite3 ea.db ".stats on" "select count(*) from ea_s where cust = 7" | grep -E "Fullscan Steps|Sort Operations|^[0-9]" && sqlite3 ea.db ".stats on" "select note from ea_s order by note limit 5" | grep -E "Fullscan Steps|Sort Operations"
QUERY PLAN
`--SEARCH ea_s USING COVERING INDEX ea_s_cu (cust=?)
400
Fullscan Steps:                      0
Sort Operations:                     0
Fullscan Steps:                      19999
Sort Operations:                     1
```

`Fullscan Steps` is how many rows were examined by a scan with no index behind it, and `Sort Operations` is how many sorts ran. For the indexed query both are zero. For the ordered query the whole table was stepped through and one sort ran.

These are counters for the statement, not for a node, so they will not tell you which part of a join is the expensive one. They are still the closest thing SQLite has to a measurement, and the two numbers above happen to be the two that most often explain a slow statement.

## What to take from this

`ANALYZE` runs the statement and prints the measurement beside the estimate. For a statement that writes, run it inside a transaction and roll back.

`actual rows` is per loop, not per node. Multiply it by `loops` before comparing it with anything, and remember that `Rows Removed by Filter` is per loop too.

The gap between the estimate and the measurement is what you are reading for. Scan down the tree for the first node where the two disagree by a factor of a hundred; everything above it inherited that error.

`never executed` means a node was never reached, usually because the outer side of a loop was empty. `One-Time Filter: false` means the planner proved the condition impossible and did not look at the table at all.

`Sort Method` and the hash `Batches` are measurements you cannot get any other way. `external merge` and `Batches` above one both mean the operation did not fit in `work_mem`.

`Planning Time` and `Execution Time` are different problems with different fixes. `COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF` leaves the shape and the row counts, which are the parts that are the same on every machine.

MySQL prints the same measurements in its tree format with no way to switch the timing off, and SQLite has no measured plan at all, only a handful of counters for the whole statement.

```quiz
id: ea-q1
question: In a measured plan a node reports actual rows=20.00 loops=3. How many rows did it produce in total?
options:
  - text: Sixty, because actual rows is the average per loop
    correct: true
    why: The row count on a looped node is the average of the loops. Multiply it by the loop count for the total.
  - text: Twenty, because that is what the node produced
    why: Twenty is the average of three runs, not the total.
  - text: Twenty-three
    why: The two numbers are multiplied, not added.
  - text: It cannot be worked out from the plan
    why: It can. Rows times loops is the total.
explain: Every measured number on a looped node is a per-loop average, so the total is the product of the two.
```

```quiz
id: ea-q2
question: Which of these does EXPLAIN print only when ANALYZE is given?
options:
  - text: Sort Method and the memory or disk the sort used
    correct: true
    why: The method is decided while the sort runs, so a plan that was not run cannot report it.
  - text: The startup cost and the total cost
    why: Those are estimates and are printed by a plain EXPLAIN.
  - text: The row width
    why: The width is an estimate from the catalog.
  - text: The index condition
    why: The condition is part of the plan, not a measurement.
explain: Sort Method, the sort memory, the hash batches, the loop count and the actual rows are all measurements.
```

```quiz
id: ea-q3
question: A plan node says never executed where its measurements would be. What happened?
options:
  - text: The node was reached zero times, usually because the side feeding it produced no rows
    correct: true
    why: A nested loop whose outer side is empty never runs its inner side.
  - text: The node failed with an error
    why: An error aborts the statement; nothing is printed.
  - text: The planner disabled the node
    why: A disabled node would not be in the plan at all.
  - text: The node was skipped because its result was cached
    why: There is no such caching in a plan node.
explain: Never executed is a loop count of zero. It is normal and is not a sign of a problem.
```

```quiz
id: ea-q4
question: Why should EXPLAIN ANALYZE of a DELETE be wrapped in a transaction?
options:
  - text: Because ANALYZE runs the statement, so the rows are really deleted
    correct: true
    why: ANALYZE executes. The only safe way to measure a write is to roll it back.
  - text: Because the plan is only correct inside a transaction
    why: The plan is the same either way.
  - text: Because EXPLAIN takes a lock that has to be released
    why: Locks are released at the end of the statement in any case.
  - text: It should not; EXPLAIN never runs the statement
    why: A plain EXPLAIN does not, but ANALYZE does.
explain: EXPLAIN alone predicts; EXPLAIN ANALYZE executes. Type the rollback before you type the explain.
```

```quiz
id: ea-q5
question: A scan reports an estimate of seventy-four rows and an actual count of thirty-eight. What should you do?
options:
  - text: Nothing; a factor of two is not what breaks a plan
    correct: true
    why: The errors worth chasing are factors of a hundred, which change the shape of the plan.
  - text: Collect statistics again until the two numbers match
    why: An estimate derived from a fixed assumption will not converge on the truth.
  - text: Add an index on the filtered column
    why: Nothing in the numbers says the scan is the problem.
  - text: Rewrite the query to avoid the pattern
    why: The pattern is the question being asked.
explain: Read down the tree for the first node where the estimate and the measurement differ by orders of magnitude.
```

```quiz
id: ea-q6
question: What does Rows Removed by Filter count on a node that reports three loops?
options:
  - text: The average number removed per loop
    correct: true
    why: Like the row count, it is divided by the loop count before printing.
  - text: The total removed across all three loops
    why: Only the heap block counts are totals.
  - text: The rows removed by every filter in the plan
    why: The line belongs to the node it is printed under.
  - text: The rows the index excluded before the heap was read
    why: Those never reach the filter and are not counted here.
explain: On a looped node everything but the block counts is a per-loop average.
```

```quiz
id: ea-q7
question: A plan shows Planning Time of 5 ms and Execution Time of 1 ms. What is the problem?
options:
  - text: Choosing the plan costs more than running it, so the fix is in planning, not in indexing
    correct: true
    why: Generic plans, fewer indexes to consider or a prepared statement address planning time; an index does not.
  - text: The query needs an index on the filtered column
    why: Execution is already a millisecond.
  - text: The statistics are out of date
    why: Stale statistics show up as bad estimates, not as slow planning.
  - text: The two numbers are not comparable
    why: They are both milliseconds and they are measured on the same statement.
explain: The summary lines separate two different problems that have two different fixes.
```

```quiz
id: ea-q8
question: What does Batches above one mean on a Hash node?
options:
  - text: The hash table did not fit in work_mem and was split, so both sides are written and read again
    correct: true
    why: Batching is the hash join spilling to disk.
  - text: The join ran several times
    why: That would be the loop count.
  - text: The hash was partitioned for parallel workers
    why: Parallel workers each build their own hash or share one; the batch count is about memory.
  - text: The planner tried several hash functions
    why: There is only one.
explain: Batches is the hash equivalent of an external merge sort, and it points at the same setting.
```

```quiz
id: ea-q9
question: Which options leave a measured plan that is the same on every machine?
options:
  - text: COSTS OFF, TIMING OFF, SUMMARY OFF and BUFFERS OFF
    correct: true
    why: The shape and the row counts are determined by the data; everything else is a property of the machine.
  - text: COSTS OFF alone
    why: The per-node times and the summary are still printed.
  - text: FORMAT JSON
    why: A different format carries the same varying numbers.
  - text: VERBOSE
    why: Verbose adds columns; it removes nothing.
explain: Those four options are why the measured plans in this course can be compared between runs at all.
```

```mistakes
- text: Reading actual rows on a looped node as a total.
  fix: Multiply by the loop count. A node reporting two rows with a hundred thousand loops did two hundred thousand rows of work.
- text: Running EXPLAIN ANALYZE on an UPDATE or a DELETE against real data.
  fix: Wrap it in a transaction and roll back. Type the rollback first.
- text: Treating the ANALYZE option and the ANALYZE statement as the same thing.
  fix: The option measures one statement. The statement collects table statistics. They share a word and nothing else.
- text: Chasing a factor-of-two gap between an estimate and a measurement.
  fix: Look for factors of a hundred. Small errors do not change which plan the planner picks.
- text: Comparing execution times between two runs with the timing left on.
  fix: The clock measures the machine as much as the query. Compare the row counts, which do not move.
- text: Reading Planning Time as part of the query cost and adding an index to fix it.
  fix: Planning and execution are separate numbers with separate fixes. An index makes planning slower, not faster.
- text: Taking never executed as an error.
  fix: It means the node was reached zero times, which is what an empty outer side looks like.
- text: Expecting a Sort Method line from a plain EXPLAIN.
  fix: The method is chosen while the sort runs. Without ANALYZE nothing has run.
- text: Ignoring Rows Removed by Filter because the node produced the right answer.
  fix: It is the work that did not appear in the output, and it is usually the reason the node was slow.
- text: Assuming the measured plan proves the planner was wrong.
  fix: It proves an estimate was wrong. Which estimate, and why, is the rest of this module.
```

## Practice

```task
id: ea-the-estimate-and-the-actual
title: The estimate and the actual
folder: /home/learner/lab/ea-lab/one
goal: |
  Build a table, measure a plan, and write down where the planner was right and where it was not.

  Create a table xa_a with 60000 rows: a column cust holding the row number modulo 30 plus one, and a column note holding the text note for row followed by the row number. Index cust, and collect statistics with a target of 10000 so the estimates are exact.

  Then measure two statements with explain (analyze, timing off, summary off, buffers off) and write four files.

  In est.txt put the estimated row count of the scan node for the count of rows where cust is 5. In act.txt put the actual row count of the same node, with its two decimals. In gap.txt put the estimated and the actual row counts of the bitmap heap scan for the count of rows where cust is 5 and note is like a pattern matching 77 anywhere, one per line, estimate first. In rem.txt put the number on the rows removed by filter line of that same plan.
setup: |
  rm -f est.txt act.txt gap.txt rem.txt
hints:
  - The estimate is the rows field in the first pair of brackets and the measurement is the rows field in the second pair.
  - Pull the scan line out with grep and the numbers out with sed.
checks:
  - name: the estimate for one customer is 2000
    run: cd /home/learner/lab/ea-lab/one && test -s est.txt && cat est.txt
    expect: |
      2000
  - name: the measurement for one customer agrees
    run: cd /home/learner/lab/ea-lab/one && test -s act.txt && cat act.txt
    expect: |
      2000.00
  - name: the pattern estimate and the truth do not agree
    run: cd /home/learner/lab/ea-lab/one && test -s gap.txt && cat gap.txt
    expect: |
      56
      38.00
  - name: the filter threw away the rest
    run: cd /home/learner/lab/ea-lab/one && test -s rem.txt && cat rem.txt
    expect: |
      1962
solution: |
  cd /home/learner/lab/ea-lab/one
  rm -f est.txt act.txt gap.txt rem.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_a" -c "create table xa_a (id bigint generated always as identity primary key, cust int not null, note text not null)" -c "insert into xa_a (cust, note) select (g % 30) + 1, 'note for row ' || g from generate_series(1, 60000) g" -c "create index xa_a_cu on xa_a (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xa_a"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xa_a where cust = 5" > p1.txt
  grep "Scan using" p1.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > est.txt
  grep "Scan using" p1.txt | sed -E 's/.*actual rows=([0-9.]+) loops.*/\1/' > act.txt
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xa_a where cust = 5 and note like '%77%'" > p2.txt
  grep "Bitmap Heap Scan" p2.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > gap.txt
  grep "Bitmap Heap Scan" p2.txt | sed -E 's/.*actual rows=([0-9.]+) loops.*/\1/' >> gap.txt
  grep "Rows Removed by Filter" p2.txt | sed -E 's/.*: //' > rem.txt
```

```task
id: ea-loops-and-the-average
title: Loops and the average
folder: /home/learner/lab/ea-lab/two
goal: |
  Measure a plan that runs a node more than once, and prove that the printed row count is an average.

  Create a table xa_b with 40000 rows over 20 customers: a column cust holding the row number modulo 20 plus one, and a column amount holding the row number modulo 100. Index cust and collect statistics with a target of 10000. Create a second table xa_c with four rows holding the identities 1 to 4.

  Measure, with explain (analyze, costs off, timing off, summary off, buffers off), a join of xa_c to xa_b on the customer identity that selects the identity and the amount. Force a nested loop by turning hash joins and merge joins off in the same session.

  Write the loop count of the bitmap heap scan over xa_b to loops.txt, its printed row count to avg.txt, and the row count of the top node to total.txt. Then write to check.txt the word yes if the average times the loop count equals the total, and no otherwise.
setup: |
  rm -f loops.txt avg.txt total.txt check.txt
hints:
  - Repeated -c options are separate transactions but the same session, so the two settings stay in force for the explain.
  - The top node is the first line of the plan.
checks:
  - name: the inner side ran once per outer row
    run: cd /home/learner/lab/ea-lab/two && test -s loops.txt && cat loops.txt
    expect: |
      4
  - name: the printed row count is the per-loop average
    run: cd /home/learner/lab/ea-lab/two && test -s avg.txt && cat avg.txt
    expect: |
      2000.00
  - name: the top of the plan has the total
    run: cd /home/learner/lab/ea-lab/two && test -s total.txt && cat total.txt
    expect: |
      8000.00
  - name: the average times the loops is the total
    run: cd /home/learner/lab/ea-lab/two && test -s check.txt && cat check.txt
    expect: |
      yes
solution: |
  cd /home/learner/lab/ea-lab/two
  rm -f loops.txt avg.txt total.txt check.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_b" -c "drop table if exists xa_c" -c "create table xa_b (id bigint generated always as identity primary key, cust int not null, amount int not null)" -c "insert into xa_b (cust, amount) select (g % 20) + 1, g % 100 from generate_series(1, 40000) g" -c "create index xa_b_cu on xa_b (cust)" -c "create table xa_c (id int primary key)" -c "insert into xa_c select generate_series(1, 4)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xa_b, xa_c"
  psql -tAq -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select c.id, b.amount from xa_c c join xa_b b on b.cust = c.id" > p3.txt
  grep "Heap Scan on xa_b" p3.txt | sed -E 's/.*loops=([0-9]+).*/\1/' > loops.txt
  grep "Heap Scan on xa_b" p3.txt | sed -E 's/.*actual rows=([0-9.]+) loops.*/\1/' > avg.txt
  head -1 p3.txt | sed -E 's/.*actual rows=([0-9.]+) loops.*/\1/' > total.txt
  A=$(cat avg.txt); L=$(cat loops.txt); T=$(cat total.txt)
  psql -tAq -c "select case when $A * $L = $T then 'yes' else 'no' end" > check.txt
```

```task
id: ea-analyze-runs-it
title: ANALYZE runs it
folder: /home/learner/lab/ea-lab/three
goal: |
  Measure a statement that writes, without losing the rows, and read two kinds of nothing out of a plan.

  Create a table xa_d with 5000 rows: a column cust holding the row number modulo 10 plus one, and a column amount holding the row number modulo 50. Index cust and collect statistics with a target of 10000. Create a second table xa_e holding one row whose identity is 99.

  Open a transaction, measure a delete of every row whose customer identity is 3 with explain (analyze, costs off, timing off, summary off, buffers off), count the remaining rows inside the transaction, roll back, and count again. Write the plan lines to plan.txt, the count inside the transaction to inside.txt and the count after the rollback to after.txt.

  Then write to none.txt the two words a node prints when it was never reached, taken from the plan of a join of xa_e to xa_d on the customer identity restricted to an identity xa_e does not hold, with hash joins and merge joins turned off. And write to impossible.txt the one-time filter line of the plan for a select of rows where cust is both 3 and 4, with no leading spaces.
setup: |
  rm -f plan.txt inside.txt after.txt none.txt impossible.txt
hints:
  - Repeated -c options are separate transactions but the same session, so begin, the explain, the counts and rollback can be five of them.
  - The two counts are the only lines of that output that are entirely digits.
checks:
  - name: the delete really ran inside the transaction
    run: cd /home/learner/lab/ea-lab/three && test -s inside.txt && cat inside.txt
    expect: |
      4500
  - name: the rollback put the rows back
    run: cd /home/learner/lab/ea-lab/three && test -s after.txt && cat after.txt
    expect: |
      5000
  - name: the rows deleted are reported on the scan below the modify node
    run: cd /home/learner/lab/ea-lab/three && test -s plan.txt && grep -c "actual rows=500.00" plan.txt
    expect: |
      2
  - name: the two kinds of nothing
    run: cd /home/learner/lab/ea-lab/three && test -s none.txt && test -s impossible.txt && cat none.txt impossible.txt
    expect: |
      never executed
      One-Time Filter: false
solution: |
  cd /home/learner/lab/ea-lab/three
  rm -f plan.txt inside.txt after.txt none.txt impossible.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_d" -c "drop table if exists xa_e" -c "create table xa_d (id bigint generated always as identity primary key, cust int not null, amount int not null)" -c "insert into xa_d (cust, amount) select (g % 10) + 1, g % 50 from generate_series(1, 5000) g" -c "create index xa_d_cu on xa_d (cust)" -c "create table xa_e (id int primary key)" -c "insert into xa_e values (99)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xa_d, xa_e"
  psql -tAq -c "begin" -c "explain (analyze, costs off, timing off, summary off, buffers off) delete from xa_d where cust = 3" -c "select count(*) from xa_d" -c "rollback" -c "select count(*) from xa_d" > p4.txt
  grep -vE "^[0-9]+$" p4.txt > plan.txt
  grep -E "^[0-9]+$" p4.txt | head -1 > inside.txt
  grep -E "^[0-9]+$" p4.txt | tail -1 > after.txt
  psql -tAq -c "set enable_hashjoin = off" -c "set enable_mergejoin = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select d.amount from xa_e e join xa_d d on d.cust = e.id where e.id = 100" | grep -o "never executed" > none.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select amount from xa_d where cust = 3 and cust = 4" | grep "One-Time Filter" | sed 's/^ *//' > impossible.txt
```
