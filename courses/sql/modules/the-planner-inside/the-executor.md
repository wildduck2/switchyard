---
id: the-executor
title: "The executor"
objective: "Follow a row up a plan tree, and read the per-node counters EXPLAIN ANALYZE prints."
objectives:
  - "Say what the executor asks a node for, and what a node does to answer."
  - "Read actual rows and loops for every node in a plan, and say which node ran how many times."
  - "Recognise a blocking node from a streaming one, and name what each buffers."
  - "Drive a plan by hand with a cursor, and say what SCROLL and WITH HOLD change."
---

The planner produces a tree. This lesson is about what walks it.

The executor has one question for a node: give me your next row. The node answers by asking the same question of its own children, as many times as it needs, and doing something with their answers. A sequential scan asks nobody and reads the next tuple off a page. A filter asks its child repeatedly until a row passes. A nested loop asks its left child for a row, then asks its right child for rows until that child is exhausted, then goes back to the left. A sort asks its child for every row there is before it can answer at all.

That design has a name, the volcano or iterator model, and three consequences worth knowing. A query that is cancelled halfway has done half the work and no more. A LIMIT costs what it consumes rather than what the plan could produce. And memory is bounded by what the nodes buffer rather than by the size of the result, which is why this server can return a hundred million rows to a client that reads them one at a time.

EXPLAIN ANALYZE is the executor's own report on all of this. It is the only tool in the lesson, and every number in it comes from a counter a node incremented while it ran. Reading the shape of a plan and the estimates in it was [[explain-and-the-planner]]; this is the other half, what the run actually did.

## The lab

A cluster of our own, a big table and a small one.

```console runnable
$ cd /home/learner/lab && rm -rf ex && mkdir -p ex && cd /home/learner/lab/ex && W=/home/learner/lab/ex && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5587" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5587 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5587 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('server_version_num') as the_version"
5587|180006
```

```console runnable
$ $Q -q -c "create table big (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into big select i, i % 100, 'row ' || i from generate_series(1, 20000) as i" -c "create index big_v on big (v)" -c "create table small (id int primary key, label text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into small select i, 'label ' || i from generate_series(1, 10) as i" -c "analyze big" -c "analyze small" && $Q -tAc "select (select count(*) from big) as rows_in_big, (select count(*) from small) as rows_in_small"
20000|10
```

## One node, one counter

The simplest plan has one node.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Seq Scan on big (actual rows=20000.00 loops=1)
```

Two numbers. The rows the node produced, and the number of times the executor ran the node from the start. The rows are printed with two decimal places in this version, because for a node that ran many times the figure is an average and an average of rows is not an integer.

Nothing else here is a measurement; the timing is off and the costs are off, so what is left is the shape and the counters.

## What a LIMIT does to the node under it

Here is the pull model in one reading.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big limit 5" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Limit (actual rows=5.00 loops=1)
  ->  Seq Scan on big (actual rows=5.00 loops=1)
```

The scan produced five rows. Not twenty thousand, five. The LIMIT node asked its child for a row five times and then stopped asking, and the scan never read the rest of the table. Nothing about the scan node knows there is a limit above it; it was simply never asked again.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big order by pad limit 5" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Memory: [0-9]+kB/Memory: NkB/"
Limit (actual rows=5.00 loops=1)
  ->  Sort (actual rows=5.00 loops=1)
        Sort Key: pad
        Sort Method: top-N heapsort  Memory: NkB
        ->  Seq Scan on big (actual rows=20000.00 loops=1)
```

With an ordering that needs a sort, the same limit reads the whole table. The sort cannot answer the first request until it has seen every row, so the scan under it produced all twenty thousand. The sort itself produced five, and the method line says top-N heapsort, which is the sort recognising that only five rows are wanted and keeping a heap of five rather than sorting twenty thousand.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big order by id limit 5" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Limit (actual rows=5.00 loops=1)
  ->  Index Scan using big_pkey on big (actual rows=5.00 loops=1)
        Index Searches: 1
```

And with an index that already provides the order, five rows again. Three plans for the same shape of statement, and the difference in work done is four orders of magnitude, all of it visible in the actual rows of the bottom node.

That is the single most useful habit when reading EXPLAIN ANALYZE: look at the bottom of the tree and ask how many rows came out of it.

## Loops

A node can run more than once.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select big.v, small.label from small join big on big.id = small.id" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Memory: [0-9]+kB/Memory: NkB/"
Merge Join (actual rows=10.00 loops=1)
  Merge Cond: (big.id = small.id)
  ->  Index Scan using big_pkey on big (actual rows=11.00 loops=1)
        Index Searches: 1
  ->  Sort (actual rows=10.00 loops=1)
        Sort Key: small.id
        Sort Method: quicksort  Memory: NkB
        ->  Seq Scan on small (actual rows=10.00 loops=1)
```

The natural plan here is a merge join, which runs each side once. Forcing the other strategy:

```console runnable
$ PGOPTIONS='-c enable_mergejoin=off -c enable_hashjoin=off' $Q -tc "explain (analyze, timing off, buffers off, costs off) select big.v, small.label from small join big on big.id = small.id" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Nested Loop (actual rows=10.00 loops=1)
  ->  Seq Scan on small (actual rows=10.00 loops=1)
  ->  Index Scan using big_pkey on big (actual rows=1.00 loops=10)
        Index Cond: (id = small.id)
        Index Searches: 10
```

Ten loops. The nested loop asked its outer child for ten rows, and for each one it ran the inner child from scratch, which means ten descents of the index. The actual rows of the inner node is one, which is an average over the ten runs rather than a total: one row per run, ten rows in total. This is the second habit worth having, because a plan that looks cheap can be a node with a small row count and a loops of ten thousand.

The Index Searches line beside it is this version counting the descents explicitly, which saves you the multiplication.

```console runnable
$ PGOPTIONS='-c enable_mergejoin=off -c enable_hashjoin=off' $Q -tc "explain (analyze, timing off, buffers off, costs off) select s1.id, s2.label from small s1, small s2" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Nested Loop (actual rows=100.00 loops=1)
  ->  Seq Scan on small s1 (actual rows=10.00 loops=1)
  ->  Materialize (actual rows=10.00 loops=10)
        Storage: Memory  Maximum Storage: 17kB
        ->  Seq Scan on small s2 (actual rows=10.00 loops=1)
```

A cross join, and the inner side is a Materialize node. The scan under it ran once and produced ten rows; the Materialize ran ten times. That is what the node is for: it buffers its child's output on the first pass and replays the buffer on every later one, so the join rescans a memory structure instead of the table. The storage line says where the buffer lived.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select count(*) from big, small where big.v > small.id" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Memory Usage: [0-9]+kB/Memory Usage: NkB/"
Aggregate (actual rows=1.00 loops=1)
  ->  Nested Loop (actual rows=187000.00 loops=1)
        ->  Seq Scan on big (actual rows=20000.00 loops=1)
        ->  Memoize (actual rows=9.35 loops=20000)
              Cache Key: big.v
              Cache Mode: binary
              Hits: 19900  Misses: 100  Evictions: 0  Overflows: 0  Memory Usage: NkB
              ->  Index Only Scan using small_pkey on small (actual rows=9.35 loops=100)
                    Index Cond: (id < big.v)
                    Heap Fetches: 935
                    Index Searches: 100
```

A Memoize node is the same idea with a cache keyed by the parameter. Twenty thousand loops, a hundred of which missed the cache and reached the index scan under it, and nineteen thousand nine hundred of which were answered from memory. The cache key, the hit and miss counts, and the memory it used are all in the report.

## Nodes that run once no matter what

Two kinds of subplan, with two different counters.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big where v = (select max(v) from big)" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Bitmap Heap Scan on big (actual rows=200.00 loops=1)
  Recheck Cond: (v = (InitPlan 2).col1)
  Heap Blocks: exact=127
  InitPlan 2
    ->  Result (actual rows=1.00 loops=1)
          InitPlan 1
            ->  Limit (actual rows=1.00 loops=1)
                  ->  Index Only Scan Backward using big_v on big big_1 (actual rows=1.00 loops=1)
                        Index Cond: (v IS NOT NULL)
                        Heap Fetches: 1
                        Index Searches: 1
  ->  Bitmap Index Scan on big_v (actual rows=200.00 loops=1)
        Index Cond: (v = (InitPlan 2).col1)
        Index Searches: 1
```

An InitPlan is evaluated once, before the node above it starts, because its result does not depend on anything in the outer query. Here the maximum is computed by reading one row backwards off the index, and the outer scan then uses the answer as a constant. Two InitPlans appear because the aggregate itself is rewritten into a limit over an ordered index scan.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select id, (select label from small where small.id = big.v) from big where id <= 1000" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Index Scan using big_pkey on big (actual rows=1000.00 loops=1)
  Index Cond: (id <= 1000)
  Index Searches: 1
  SubPlan 1
    ->  Seq Scan on small (actual rows=0.10 loops=1000)
          Filter: (id = big.v)
          Rows Removed by Filter: 10
```

A SubPlan is the other case. This one references the outer row, so it has to run per row: a thousand loops, one for each row the outer scan produced. Its actual rows is 0.10, which is a tenth of a row per run, which is the average over a thousand runs of which a hundred found a match. A correlated subquery over a large table, which is the shape [[subqueries-ctes-and-sets]] is full of, is exactly this, and the loops count is how you discover that the inner scan ran a million times.

## Rows removed

A filter reports what it threw away.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big where pad = 'row 77'" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Seq Scan on big (actual rows=1.00 loops=1)
  Filter: (pad = 'row 77'::text)
  Rows Removed by Filter: 19999
```

One row out, nineteen thousand nine hundred and ninety nine thrown away, which is the scan doing twenty thousand comparisons to answer a statement about one row. That counter is the first thing to look at when a plan is slower than it looks: a node whose removed count dwarfs its output count is a node that wants an index.

## Blocking and streaming

Some nodes can answer immediately and some cannot.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select v, count(*) from big group by v" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Memory Usage: [0-9]+kB/Memory Usage: NkB/"
HashAggregate (actual rows=100.00 loops=1)
  Group Key: v
  Batches: 1  Memory Usage: NkB
  ->  Seq Scan on big (actual rows=20000.00 loops=1)
```

A hash aggregate builds its whole hash table before it returns a row, so its child ran to completion. The Batches line says the table fitted in memory in one pass; a value above one means it spilled and read its input again.

```console runnable
$ PGOPTIONS='-c enable_hashagg=off' $Q -tc "explain (analyze, timing off, buffers off, costs off) select v, count(*) from big group by v" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Memory: [0-9]+kB/Memory: NkB/"
GroupAggregate (actual rows=100.00 loops=1)
  Group Key: v
  ->  Index Only Scan using big_v on big (actual rows=20000.00 loops=1)
        Heap Fetches: 20000
        Index Searches: 1
```

The other aggregation strategy streams. A group aggregate reads its input in order and emits a group as soon as the key changes, so it can return the first group after reading the first few rows. It still read everything here because we asked for every group, but under a LIMIT it would not have.

Blocking nodes are the ones to know by name: sorts, hash aggregates, hash joins on their build side, materialize nodes, and common table expressions that are materialized. Everything else streams.

## Append and projection

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select id from big where id <= 10 union all select id from small" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Append (actual rows=20.00 loops=1)
  ->  Index Only Scan using big_pkey on big (actual rows=10.00 loops=1)
        Index Cond: (id <= 10)
        Heap Fetches: 10
        Index Searches: 1
  ->  Seq Scan on small (actual rows=10.00 loops=1)
```

An Append runs its children one after another and concatenates. A partitioned table is read by the same node, which is why a partitioned scan from [[large-tables]] and a union all look alike in a report. Each child has loops=1 because each ran once, and the parent's row count is the sum.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off, verbose) select id, v from big where id = 7" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Index Scan using big_pkey on public.big (actual rows=1.00 loops=1)
  Output: id, v
  Index Cond: (big.id = 7)
  Index Searches: 1
```

The Output line is the projection, which is the executor evaluating the expressions in the select list against the row it just got. A node's projection is why two plans with identical shapes can differ in cost: the work of forming the output row happens per row, per node.

## Driving the executor by hand

A cursor is the pull model exposed to the client.

```console runnable
$ $Q -tA -c "begin" -c "declare c cursor for select id from big order by id" -c "fetch 3 from c" -c "fetch 3 from c" -c "select name, statement, is_scrollable from pg_cursors" -c "close c" -c "commit"
BEGIN
DECLARE CURSOR
1
2
3
4
5
6
c|declare c cursor for select id from big order by id|t
CLOSE CURSOR
COMMIT
```

A cursor is a plan the executor has started and not finished. Each FETCH asks for that many rows and leaves the plan where it stopped; the catalogue view lists the open ones with the statement each is running. Nothing in the server is reading ahead, which is why a cursor over a hundred million rows costs nothing until you fetch from it.

```console runnable
$ $Q -tA -c "begin" -c "declare c scroll cursor for select id from big order by id" -c "fetch 2 from c" -c "move 5 in c" -c "fetch 1 from c" -c "fetch backward 2 from c" -c "close c" -c "commit"
BEGIN
DECLARE CURSOR
1
2
MOVE 5
8
7
6
CLOSE CURSOR
COMMIT
```

With SCROLL the cursor can go backwards. MOVE skips rows without returning them, and FETCH BACKWARD walks back up the result, which means the executor has to be able to run the plan in reverse or buffer what it has produced.

```console runnable
$ $Q -tA -c "begin" -c "declare c cursor for select v, count(*) from big group by v" -c "fetch 2 from c" -c "fetch backward 1 from c" -c "rollback" 2>&1 | grep -E "ERROR|HINT"
ERROR:  cursor can only scan forward
HINT:  Declare it with SCROLL option to enable backward scan.
```

Without SCROLL it refuses, and the error says why. Not every plan can run backwards: a hash aggregate has no meaningful reverse, so a cursor over one is forward only unless you ask for SCROLL when you declare it, which makes the server buffer the result so that it can.

```console runnable
$ $Q -tA -c "begin" -c "declare c cursor with hold for select id from big order by id" -c "fetch 2 from c" -c "commit" -c "fetch 2 from c" -c "select name, is_holdable from pg_cursors" -c "close c"
BEGIN
DECLARE CURSOR
1
2
COMMIT
3
4
c|t
CLOSE CURSOR
```

WITH HOLD is the other option. An ordinary cursor dies with its transaction, because the snapshot it is reading against dies too. A holdable cursor survives the commit, and the way it survives is that the server runs the plan to completion at commit time and keeps the rows, which is why a holdable cursor over a huge result is expensive at exactly the moment you commit.

```console runnable
$ $Q -tAc "select count(*) as cursors_once_the_session_has_closed_them from pg_cursors"
0
```

## What else the report carries

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off, serialize text) select * from big where id <= 100" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/output=[0-9]+kB/output=NkB/"
Index Scan using big_pkey on big (actual rows=100.00 loops=1)
  Index Cond: (id <= 100)
  Index Searches: 1
Serialization: output=NkB  format=text
```

The serialize option measures the work of turning the result into bytes for the client, which is the one part of the cost of a query that happens outside the plan tree. It is there for the case where a query is fast and the response is slow because the rows are wide.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select count(*) from big" 2>&1 | grep -vE "^$" | sed -E "s/^ //; s/[0-9]+\.[0-9]+ ms/N ms/"
Aggregate (actual rows=1.00 loops=1)
  ->  Seq Scan on big (actual rows=20000.00 loops=1)
Planning Time: N ms
Execution Time: N ms
```

And the two timings at the bottom are the planner and the executor measured separately, which is the pair to compare when a short query feels slow: a plan with thirty joins can spend more time being planned than being run.

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name like '%executor%' order by name"
log_executor_stats|off
```

There is exactly one setting with executor in the name and it is the stage timer from the lesson on the stages. The executor is not configurable in the way the planner is; it does what the plan says.

```console runnable
$ $Q -tA -c "prepare p (int) as select count(*) from big where v = \$1" -c "explain (analyze, timing off, buffers off, costs off) execute p (7)" -c "deallocate p" 2>&1 | grep -vE "^$|Planning|Execution"
PREPARE
Aggregate (actual rows=1.00 loops=1)
  ->  Bitmap Heap Scan on big (actual rows=200.00 loops=1)
        Recheck Cond: (v = 7)
        Heap Blocks: exact=126
        ->  Bitmap Index Scan on big_v (actual rows=200.00 loops=1)
              Index Cond: (v = 7)
              Index Searches: 1
DEALLOCATE
```

```console runnable
$ $Q -tAc "select count(*) as rows_really from big where v = 7"
200
```

A prepared statement's plan is executed by the same machinery, and EXPLAIN ANALYZE EXECUTE reports it the same way, which is how you see what a generic plan really did with a parameter.

## MySQL

The engine on port 3306 calls its executor the iterator executor, and the names in its report say so.

```console runnable
$ mysql learner -e "drop table if exists ebig" && mysql learner -e "drop table if exists esmall" && mysql learner -e "create table ebig (id int primary key, v int, pad varchar(40), key (v)) engine = innodb" && mysql learner -e "create table esmall (id int primary key, label varchar(40)) engine = innodb" && mysql learner -e "insert into ebig select seq, seq % 100, concat('row ', seq) from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 1000) select seq from r) as g" && mysql learner -e "insert into esmall select seq, concat('label ', seq) from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 10) select seq from r) as g" && mysql learner -e "analyze table ebig" | tail -1 && mysql learner -N -e "select concat('rows in ebig ', (select count(*) from ebig), ' and in esmall ', (select count(*) from esmall))"
learner.ebig	analyze	status	OK
rows in ebig 1000 and in esmall 10
```

```console runnable
$ mysql learner --raw -e "explain analyze select * from ebig where v = 7" | sed -E "s/actual time=[0-9.]+\.\.[0-9.]+/actual time=N..N/g; s/cost=[0-9.]+/cost=N/g" | grep -v "^$"
EXPLAIN
-> Index lookup on ebig using v (v=7)  (cost=N rows=10) (actual time=N..N rows=10 loops=1)
```

One iterator, with the estimate in one bracket and the measurement in the other. The rows and loops mean what ours mean.

```console runnable
$ mysql learner --raw -e "explain analyze select esmall.label, ebig.v from esmall join ebig on ebig.id = esmall.id" | sed -E "s/actual time=[0-9.]+\.\.[0-9.]+/actual time=N..N/g; s/cost=[0-9.]+/cost=N/g" | grep -v "^$"
EXPLAIN
-> Nested loop inner join  (cost=N rows=10) (actual time=N..N rows=10 loops=1)
    -> Table scan on esmall  (cost=N rows=10) (actual time=N..N rows=10 loops=1)
    -> Single-row index lookup on ebig using PRIMARY (id=esmall.id)  (cost=N rows=1) (actual time=N..N rows=1 loops=10)
```

A nested loop with ten loops on the inner side, described as a single-row index lookup, which is that engine naming the access method and the expected row count in the node label rather than in a separate line.

```console runnable
$ mysql learner --raw -e "explain analyze select * from ebig order by pad limit 5" | sed -E "s/actual time=[0-9.]+\.\.[0-9.]+/actual time=N..N/g; s/cost=[0-9.]+/cost=N/g" | grep -v "^$"
EXPLAIN
-> Limit: 5 row(s)  (cost=N rows=5) (actual time=N..N rows=5 loops=1)
    -> Sort: ebig.pad, limit input to 5 row(s) per chunk  (cost=N rows=1000) (actual time=N..N rows=5 loops=1)
        -> Table scan on ebig  (cost=N rows=1000) (actual time=N..N rows=1000 loops=1)
```

A sort with a limit, and the phrase about limiting the input to five rows per chunk is the same top-N optimisation ours does, named differently. The scan under it read all thousand rows, exactly as ours did.

```console runnable
$ mysql learner --raw -e "explain analyze select esmall.label, (select count(*) from ebig where ebig.v = esmall.id) as n from esmall" | sed -E "s/actual time=[0-9.]+\.\.[0-9.]+/actual time=N..N/g; s/cost=[0-9.]+/cost=N/g" | grep -v "^$"
EXPLAIN
-> Table scan on esmall  (cost=N rows=10) (actual time=N..N rows=10 loops=1)
-> Select #2 (subquery in projection; dependent)
    -> Aggregate: count(0)  (cost=N rows=1) (actual time=N..N rows=1 loops=10)
        -> Covering index lookup on ebig using v (v=esmall.id)  (cost=N rows=10) (actual time=N..N rows=10 loops=10)
```

A dependent subquery is printed as a separate tree rather than nested in the first one, with its own loops count of ten. That presentation is worth knowing because it hides the relationship: the second tree runs once per row of the first.

```console runnable
$ mysql learner -e "drop procedure if exists walk" && printf '%s\n' "delimiter \$\$" "create procedure walk() begin declare done int default 0; declare n int; declare total int default 0; declare cur cursor for select v from ebig where id <= 10; declare continue handler for not found set done = 1; open cur; read_loop: loop fetch cur into n; if done = 1 then leave read_loop; end if; set total = total + n; end loop; close cur; select total as what_the_cursor_added_up; end\$\$" | mysql learner && mysql learner -e "call walk()"
what_the_cursor_added_up
55
```

And a cursor in that engine lives inside a stored program rather than in SQL. The FETCH is the same operation, the NOT FOUND handler is how the loop ends, and the whole walk happens server side.

```console runnable
$ mysql learner -N -e "select concat('routines of mine ', count(*)) from information_schema.routines where routine_schema = 'learner'" && mysql learner -e "drop procedure walk" && mysql learner -e "drop table ebig" && mysql learner -e "drop table esmall" && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'"
routines of mine 1
tables of mine left 0
```

## SQLite

One file, one writer, and an executor that is a virtual machine.

```console runnable
$ rm -f ex1.db && stdbuf -oL sqlite3 ex1.db "create table ct (id integer primary key, v int, pad text)" "insert into ct select value, value % 100, 'row ' || value from generate_series(1, 2000)" "create index ct_v on ct (v)" "analyze" "select count(*) as the_rows from ct"
2000
```

```console runnable
$ stdbuf -oL sqlite3 ex1.db "explain select v from ct where id = 7" | awk 'NR > 2 {printf "%s ", $2} END {print ""}' | sed -E "s/ +$//"
Init OpenRead Integer SeekRowid Column ResultRow Halt Transaction Goto
```

There is no tree of nodes in that engine. The planner emits a bytecode program and the executor is a loop over its instructions. Nine of them for a lookup by primary key: open the table, load the key into a register, seek to the row, read a column, emit the row, halt.

```console runnable
$ printf '%s' "instructions for a lookup "; stdbuf -oL sqlite3 ex1.db "explain select v from ct where id = 7" | tail -n +3 | wc -l | tr -d ' '; printf '%s' "instructions for a sort "; stdbuf -oL sqlite3 ex1.db "explain select * from ct order by pad limit 1" | tail -n +3 | wc -l | tr -d ' '
instructions for a lookup 9
instructions for a sort 25
```

Nine instructions for the lookup and twenty five for a sort with a limit, which is the whole structural difference between the two plans.

```console runnable
$ stdbuf -oL sqlite3 ex1.db ".stats vmstep" "select count(*) from ct" 2>&1 | grep -E "^[0-9]+$|VM-steps"
2000
VM-steps: 9
```

```console runnable
$ stdbuf -oL sqlite3 ex1.db "explain select count(*) from ct" | awk 'NR > 2 {printf "%s ", $2} END {print ""}' | sed -E "s/ +$//"
Init OpenRead Count Close Copy ResultRow Halt Transaction Goto
```

The step counter says nine steps for counting two thousand rows, which looks wrong until you read the program: one instruction counts the whole B-tree. A dedicated opcode for a count with no condition means the loop over rows happens inside one instruction rather than in the virtual machine.

```console runnable
$ stdbuf -oL sqlite3 ex1.db ".stats vmstep" "select * from ct limit 1" 2>&1 | grep -E "^[0-9]+\||VM-steps"
1|1|row 1
VM-steps: 12
```

```console runnable
$ stdbuf -oL sqlite3 ex1.db ".stats vmstep" "select * from ct order by pad limit 1" 2>&1 | grep -E "^[0-9]+\||VM-steps"
1|1|row 1
VM-steps: 12016
```

Twelve steps to return one row with a limit, and twelve thousand and sixteen to return one row after a sort. Same one row out, three orders of magnitude apart, and the counter is the honest measure of work in that engine exactly as actual rows is in ours.

```console runnable
$ stdbuf -oL sqlite3 ex1.db "explain query plan select * from ct order by pad limit 1"
QUERY PLAN
|--SCAN ct
`--USE TEMP B-TREE FOR ORDER BY
```

```console runnable
$ stdbuf -oL sqlite3 ex1.db "explain select * from ct order by pad limit 1" | tail -n +3 | awk '{print $2}' | sort | uniq -c | sort -rn | head -4 | awk '{print $2 " appears " $1 " times"}'
Column appears 5 times
Next appears 2 times
Transaction appears 1 times
Sort appears 1 times
```

The plan says what the program does, and a census of the opcodes says how. The temporary B-tree in the plan and the Sort instruction in the program are the same thing described twice.

## The three engines

All three executors pull. This server walks a tree of nodes, each with its own state and counters, and reports actual rows and loops per node. The other server engine walks a tree of iterators and reports the same two numbers in the same places with different names. The file based engine runs a bytecode program and counts instructions.

What is the same is the question. Every one of them produces the next row on demand, which is why a LIMIT is cheap in all three and why a cursor is possible at all.

## Clearing up

```console runnable
$ rm -f ex1.db && cd /home/learner/lab/ex && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf ex && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" && pgrep -c postgres
tables of mine left 0
9
[exit 0]
```

The course cluster is the only thing still running.

```quiz
id: q-ex-pull-model
question: "What does the executor ask a plan node for?"
options:
  - text: "Its next row, which the node produces by asking the same of its children as many times as it needs"
    correct: true
    explain: "That is the whole protocol. Every node in every plan answers the same request, which is why the tree composes and why work stops when nobody asks again."
  - text: "All of its rows, which it returns as a block"
    why: "Only blocking nodes materialise everything, and even they hand rows up one at a time."
  - text: "Its cost, so the executor can decide what to run"
    why: "Costs are a planning concept. By execution time the decisions are made."
  - text: "A page of tuples from the buffer cache"
    why: "That is what a scan node does internally. The executor deals in rows, not pages."
```

```quiz
id: q-ex-limit-under
question: "A LIMIT 5 over a sequential scan reports actual rows=5 on the scan. What happened to the other rows?"
options:
  - text: "They were never read, because the LIMIT stopped asking after five"
    correct: true
    explain: "The scan has no idea a limit exists. It produced a row each time it was asked and was asked five times."
  - text: "They were read and discarded by the LIMIT node"
    why: "Then the scan's actual rows would be twenty thousand. The counter is what the node produced."
  - text: "They were read but not counted, because the counter only counts returned rows"
    why: "The counter counts every row the node emitted, and it emitted five."
  - text: "The planner rewrote the scan to stop early"
    why: "Nothing was rewritten. Stopping early is a property of the protocol, not of the plan."
```

```quiz
id: q-ex-sort-blocks
question: "Why does the same LIMIT 5 read every row when an ORDER BY needs a sort?"
options:
  - text: "A sort cannot produce its first row until it has read all of its input, so the node under it runs to completion"
    correct: true
    explain: "That is what makes a sort a blocking node. The top-N method reduces the memory it keeps, not the rows it reads."
  - text: "Because LIMIT is applied after ORDER BY in the SQL standard, so the rows must all be fetched"
    why: "The ordering of clauses does not force the reading. A plan that gets order from an index reads five rows."
  - text: "Because the sort reads the table twice"
    why: "It reads it once. The scan's actual rows is exactly the table size."
  - text: "Because a top-N heapsort is slower than a quicksort"
    why: "It is the cheaper method for this case. The reading is the same either way."
```

```quiz
id: q-ex-loops
question: "An inner node of a nested loop reports actual rows=1.00 loops=10. How many rows did it produce in total?"
options:
  - text: "Ten, because actual rows is the average per loop"
    correct: true
    explain: "Multiply by loops to get the total. That is the one piece of arithmetic EXPLAIN ANALYZE expects of you."
  - text: "One, and it was asked ten times for the same row"
    why: "Each loop is a fresh execution with a different parameter, producing its own row."
  - text: "Ten thousand, because loops multiply through the whole subtree"
    why: "Loops do compound down a subtree, but this node has none under it and its own figure is one row per loop."
  - text: "It is unknowable from the report"
    why: "The two numbers are exactly what is needed."
```

```quiz
id: q-ex-materialize
question: "A Materialize node reports loops=10 while the sequential scan under it reports loops=1. Why?"
options:
  - text: "It buffered the scan's output on the first pass and replayed the buffer for the nine rescans"
    correct: true
    explain: "That is what the node exists for. The join rescans a memory structure rather than re-running the child."
  - text: "The scan was cached by the buffer manager, so it did not need to run again"
    why: "The buffer cache saves I/O, not execution. Without the Materialize the scan node itself would run ten times."
  - text: "The counters are inconsistent because Materialize is not a real node"
    why: "It is a real node with its own state, and the two counts are exactly right."
  - text: "The nested loop ran the scan ten times but only counted the first"
    why: "The counter would say ten if it had. The whole point is that it ran once."
```

```quiz
id: q-ex-initplan-subplan
question: "What is the difference between an InitPlan and a SubPlan in a report?"
options:
  - text: "An InitPlan is evaluated once before the plan above it starts; a SubPlan references the outer row and runs per row"
    correct: true
    explain: "The loops count says which you are looking at, and a SubPlan with a large loops count is one of the most common slow plans there is."
  - text: "An InitPlan is a subquery in the FROM clause and a SubPlan is one in the WHERE clause"
    why: "Either can appear in either place. What matters is whether the subquery references the outer row."
  - text: "A SubPlan is always slower"
    why: "A SubPlan that runs twice is cheap. The cost is in the loops, not in the kind."
  - text: "An InitPlan runs at plan time rather than at execution time"
    why: "Nothing runs at plan time. It runs once at the start of execution."
```

```quiz
id: q-ex-blocking
question: "Which of these buffers its whole input before returning a row?"
options:
  - text: "A hash aggregate, which builds its entire hash table first"
    correct: true
    explain: "Sorts, hash aggregates, hash join build sides and materialize nodes all block. The Batches line tells you whether the table fitted in memory."
  - text: "A group aggregate reading an ordered input"
    why: "It emits a group as soon as the key changes, so it streams."
  - text: "An Append node"
    why: "It passes its children's rows straight up, one at a time, in order."
  - text: "A filter"
    why: "It asks its child until one row passes and returns it."
```

```quiz
id: q-ex-no-scroll
question: "FETCH BACKWARD on a cursor declared without SCROLL raised an error. Why does the option exist at all?"
options:
  - text: "Because not every plan can run in reverse, so backward fetch may need the server to buffer the result, which it only does when asked"
    correct: true
    explain: "A scan and a sort can go backwards; a hash aggregate cannot. SCROLL is you accepting the cost of making it possible."
  - text: "Because backward fetching is deprecated"
    why: "It works, and the hint tells you how to enable it."
  - text: "Because the cursor would have to re-run the whole query"
    why: "Re-running would give a different snapshot. The server buffers instead, and that is the cost SCROLL buys."
  - text: "Because the rows were already freed"
    why: "Nothing was freed. The plan simply has no reverse."
```

```quiz
id: q-ex-with-hold
question: "What does WITH HOLD make the server do, and when?"
options:
  - text: "Run the plan to completion at commit time and keep the rows, so the cursor outlives its transaction"
    correct: true
    explain: "The snapshot cannot outlive the transaction, so the result is materialised instead, which makes the COMMIT itself expensive for a large result."
  - text: "Keep the transaction open in the background"
    why: "The transaction really commits. That is the point."
  - text: "Re-run the query on the next fetch after the commit"
    why: "Re-running would read a newer snapshot and return different rows."
  - text: "Nothing until the next fetch, which then fails"
    why: "The fetches after the commit work, which is what the reading shows."
```

## What to remember

The executor asks every node the same question, its next row, and a node answers by asking its children.

EXPLAIN ANALYZE prints actual rows and loops per node, and the row figure is an average when loops is more than one.

The rows at the bottom of the tree are the measure of work actually done.

A LIMIT over a streaming plan reads what it consumes; over a blocking node it reads everything.

A sort is blocking, and top-N heapsort reduces the memory it keeps rather than the rows it reads.

A nested loop runs its inner side once per outer row, and loops is where a plan hides its real cost.

Materialize buffers a child's output so a rescan reads memory, and Memoize does the same with a cache keyed by the parameter.

An InitPlan runs once at the start; a SubPlan runs per outer row.

Rows Removed by Filter is the first counter to read when a plan does more work than its output suggests.

Blocking nodes are sorts, hash aggregates, hash join build sides and materialized common table expressions; everything else streams.

A cursor is a started plan, and a FETCH is the pull model in the hands of the client.

SCROLL makes backward fetch possible, by buffering when the plan has no reverse.

WITH HOLD materialises the whole result at commit time so the cursor can outlive its transaction.

The other server engine reports the same rows and loops on a tree of iterators, and the file based engine counts virtual machine steps instead.

## Practical tasks
```task
id: p-ex-counters-and-the-pull-model
title: "Counters, and the pull model"
folder: /home/learner/lab/ex-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ex-t1
  cd /home/learner/lab/ex-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt pull.txt loops.txt removed.txt initdb.log lab.log
goal: |
  1. In facts.txt put the port, the rows in both tables, every setting whose
     name mentions the executor, and the plan a bare select of the big table gets
     under explain analyze with the timing and the buffers and the costs off.
  2. In pull.txt put that plan with a limit of five rows, then the plan the same
     limit gets when the ordering needs a sort, then the plan it gets when an
     index provides the ordering. Mask the sort memory.
  3. In loops.txt put the plan the join of the two tables gets with the merge and
     hash strategies switched off, then the plan a cross join of the small table
     with itself gets the same way with the storage figures masked, then the rows
     that cross join really returns.
  4. In removed.txt put the plan a condition on the unindexed column gets, then
     the plan a correlated subquery over a thousand rows gets, then the plan a
     hundred rows get with the serialize option on and its output size masked.
hints:
  - 'initdb a cluster of your own on port 5588 with autovacuum off, and stop it when you are done'
  - 'explain (analyze, timing off, buffers off, costs off) is the four options that leave only the shape and the counters'
  - 'PGOPTIONS with enable_mergejoin and enable_hashjoin off is how you force the nested loop'
  - 'pipe every plan through sed to strip one leading space so the first line starts at column zero'
solution: |
  cd /home/learner/lab/ex-t1
  W=/home/learner/lab/ex-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5588" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5588 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5588 -d postgres"
  $Q -q -c "create table big (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into big select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "create index big_v on big (v)"
  $Q -q -c "create table small (id int primary key, label text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into small select i, 'label ' || i from generate_series(1, 10) as i"
  $Q -q -c "analyze big"
  $Q -q -c "analyze small"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from big) as rows_in_big, (select count(*) from small) as rows_in_small" >> facts.txt
  $Q -tAc "select name, setting from pg_settings where name like '%executor%' order by name" >> facts.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> facts.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big limit 5" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> pull.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big order by pad limit 5" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Memory: [0-9]+kB/Memory: NkB/" >> pull.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big order by id limit 5" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> pull.txt
  PGOPTIONS='-c enable_mergejoin=off -c enable_hashjoin=off' $Q -tc "explain (analyze, timing off, buffers off, costs off) select big.v, small.label from small join big on big.id = small.id" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> loops.txt
  PGOPTIONS='-c enable_mergejoin=off -c enable_hashjoin=off' $Q -tc "explain (analyze, timing off, buffers off, costs off) select s1.id, s2.label from small s1, small s2" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Storage: [0-9]+kB/Storage: NkB/; s/Maximum Storage: [0-9]+kB/Maximum Storage: NkB/" >> loops.txt
  $Q -tAc "select count(*) as rows_a_cross_join_of_ten_and_ten_returns from small s1, small s2" >> loops.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big where pad = 'row 77'" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> removed.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select id, (select label from small where small.id = big.v) from big where id <= 1000" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> removed.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off, serialize text) select * from big where id <= 100" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/output=[0-9]+kB/output=NkB/" >> removed.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the port, the rows, the setting and a bare scan"
    run: cd /home/learner/lab/ex-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5588|20000|10
      log_executor_stats|off
      Seq Scan on big (actual rows=20000.00 loops=1)
  - name: "what a limit does to the node under it"
    run: cd /home/learner/lab/ex-t1 && test -s pull.txt && cat pull.txt
    expect: |
      Limit (actual rows=5.00 loops=1)
        ->  Seq Scan on big (actual rows=5.00 loops=1)
      Limit (actual rows=5.00 loops=1)
        ->  Sort (actual rows=5.00 loops=1)
              Sort Key: pad
              Sort Method: top-N heapsort  Memory: NkB
              ->  Seq Scan on big (actual rows=20000.00 loops=1)
      Limit (actual rows=5.00 loops=1)
        ->  Index Scan using big_pkey on big (actual rows=5.00 loops=1)
              Index Searches: 1
  - name: "loops, and a node that runs more than once"
    run: cd /home/learner/lab/ex-t1 && test -s loops.txt && cat loops.txt
    expect: |
      Nested Loop (actual rows=10.00 loops=1)
        ->  Seq Scan on small (actual rows=10.00 loops=1)
        ->  Index Scan using big_pkey on big (actual rows=1.00 loops=10)
              Index Cond: (id = small.id)
              Index Searches: 10
      Nested Loop (actual rows=100.00 loops=1)
        ->  Seq Scan on small s1 (actual rows=10.00 loops=1)
        ->  Materialize (actual rows=10.00 loops=10)
              Storage: Memory  Maximum Storage: NkB
              ->  Seq Scan on small s2 (actual rows=10.00 loops=1)
      100
  - name: "rows removed, a subplan and the serialized output"
    run: cd /home/learner/lab/ex-t1 && test -s removed.txt && cat removed.txt
    expect: |
      Seq Scan on big (actual rows=1.00 loops=1)
        Filter: (pad = 'row 77'::text)
        Rows Removed by Filter: 19999
      Index Scan using big_pkey on big (actual rows=1000.00 loops=1)
        Index Cond: (id <= 1000)
        Index Searches: 1
        SubPlan 1
          ->  Seq Scan on small (actual rows=0.10 loops=1000)
                Filter: (id = big.v)
                Rows Removed by Filter: 10
      Index Scan using big_pkey on big (actual rows=100.00 loops=1)
        Index Cond: (id <= 100)
        Index Searches: 1
      Serialization: output=NkB  format=text
```
```task
id: p-ex-cursors-and-blocking-nodes
title: "Cursors, and blocking nodes"
folder: /home/learner/lab/ex-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ex-t2
  cd /home/learner/lab/ex-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt cursors.txt scroll.txt blocking.txt initdb.log lab.log
goal: |
  1. In facts.txt put the port, the rows in the big table, and how many cursors
     are open before you start.
  2. In cursors.txt put a transaction that declares a cursor, fetches three rows
     twice, reads the catalogue view, closes it and commits; then one that
     declares a holdable cursor, fetches two rows, commits, fetches two more,
     reads the view and closes it; then how many cursors are left.
  3. In scroll.txt put a transaction that declares a scroll cursor, fetches two
     rows, moves five, fetches one and fetches two backwards; then the error and
     the hint a backward fetch gets on a cursor that was declared without it.
  4. In blocking.txt put the plan a grouping gets, then the plan it gets with the
     hash strategy off, then the plan a condition against a scalar subquery gets,
     then the rows it really returns. Mask the memory figures.
hints:
  - 'initdb a cluster of your own on port 5589 with autovacuum off, and stop it when you are done'
  - 'a list of -c arguments is one session, so the begin and the fetches and the commit all belong to one psql call'
  - 'the cursor that refuses a backward fetch is one over a grouping, and you want only the error and the hint lines'
  - 'enable_hashagg off through PGOPTIONS is what turns the hash aggregate into the other strategy'
solution: |
  cd /home/learner/lab/ex-t2
  W=/home/learner/lab/ex-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5589" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5589 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5589 -d postgres"
  $Q -q -c "create table big (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into big select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "create index big_v on big (v)"
  $Q -q -c "analyze big"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from big) as rows_in_big" >> facts.txt
  $Q -tAc "select count(*) as cursors_before_you_start from pg_cursors" >> facts.txt
  $Q -tA -c "begin" -c "declare c cursor for select id from big order by id" -c "fetch 3 from c" -c "fetch 3 from c" -c "select name, statement, is_scrollable from pg_cursors" -c "close c" -c "commit" >> cursors.txt
  $Q -tA -c "begin" -c "declare c cursor with hold for select id from big order by id" -c "fetch 2 from c" -c "commit" -c "fetch 2 from c" -c "select name, is_holdable from pg_cursors" -c "close c" >> cursors.txt
  $Q -tAc "select count(*) as cursors_once_they_are_closed from pg_cursors" >> cursors.txt
  $Q -tA -c "begin" -c "declare c scroll cursor for select id from big order by id" -c "fetch 2 from c" -c "move 5 in c" -c "fetch 1 from c" -c "fetch backward 2 from c" -c "close c" -c "commit" >> scroll.txt
  $Q -tA -c "begin" -c "declare c cursor for select v, count(*) from big group by v" -c "fetch 2 from c" -c "fetch backward 1 from c" -c "rollback" 2>&1 | grep -E "ERROR|HINT" >> scroll.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select v, count(*) from big group by v" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Memory Usage: [0-9]+kB/Memory Usage: NkB/" >> blocking.txt
  PGOPTIONS='-c enable_hashagg=off' $Q -tc "explain (analyze, timing off, buffers off, costs off) select v, count(*) from big group by v" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> blocking.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select * from big where v = (select max(v) from big)" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> blocking.txt
  $Q -tAc "select count(*) as rows_really from big where v = (select max(v) from big)" >> blocking.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the port, the rows and the cursors you start with"
    run: cd /home/learner/lab/ex-t2 && test -s facts.txt && cat facts.txt
    expect: |
      5589|20000
      0
  - name: "a cursor fetched by hand, and one that outlives its transaction"
    run: cd /home/learner/lab/ex-t2 && test -s cursors.txt && cat cursors.txt
    expect: |
      BEGIN
      DECLARE CURSOR
      1
      2
      3
      4
      5
      6
      c|declare c cursor for select id from big order by id|t
      CLOSE CURSOR
      COMMIT
      BEGIN
      DECLARE CURSOR
      1
      2
      COMMIT
      3
      4
      c|t
      CLOSE CURSOR
      0
  - name: "scrolling, and the cursor that refuses to"
    run: cd /home/learner/lab/ex-t2 && test -s scroll.txt && cat scroll.txt
    expect: |
      BEGIN
      DECLARE CURSOR
      1
      2
      MOVE 5
      8
      7
      6
      CLOSE CURSOR
      COMMIT
      ERROR:  cursor can only scan forward
      HINT:  Declare it with SCROLL option to enable backward scan.
  - name: "blocking and streaming, and a subquery run once"
    run: cd /home/learner/lab/ex-t2 && test -s blocking.txt && cat blocking.txt
    expect: |
      HashAggregate (actual rows=100.00 loops=1)
        Group Key: v
        Batches: 1  Memory Usage: NkB
        ->  Seq Scan on big (actual rows=20000.00 loops=1)
      GroupAggregate (actual rows=100.00 loops=1)
        Group Key: v
        ->  Index Only Scan using big_v on big (actual rows=20000.00 loops=1)
              Heap Fetches: 20000
              Index Searches: 1
      Bitmap Heap Scan on big (actual rows=200.00 loops=1)
        Recheck Cond: (v = (InitPlan 2).col1)
        Heap Blocks: exact=127
        InitPlan 2
          ->  Result (actual rows=1.00 loops=1)
                InitPlan 1
                  ->  Limit (actual rows=1.00 loops=1)
                        ->  Index Only Scan Backward using big_v on big big_1 (actual rows=1.00 loops=1)
                              Index Cond: (v IS NOT NULL)
                              Heap Fetches: 1
                              Index Searches: 1
        ->  Bitmap Index Scan on big_v (actual rows=200.00 loops=1)
              Index Cond: (v = (InitPlan 2).col1)
              Index Searches: 1
      200
```
```task
id: p-ex-the-executor-in-the-others
title: "The executor in the other engines"
folder: /home/learner/lab/ex-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ex-t3
  cd /home/learner/lab/ex-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt append.txt mysql.txt sqlite.txt initdb.log lab.log
  rm -f ex1.db
  mysql learner -e "drop procedure if exists ewalk" > /dev/null 2>&1
  mysql learner -e "drop table if exists etbig" > /dev/null 2>&1
  mysql learner -e "drop table if exists etsmall" > /dev/null 2>&1
goal: |
  1. In facts.txt put the port, the rows in both tables, and the verbose plan a
     lookup by primary key gets with the output line in it.
  2. In append.txt put the plan a union all of ten rows and ten rows gets, then
     the plan an inequality join of the two tables gets with its memory masked,
     then the plan a prepared statement gets when it is executed with a
     parameter, then the rows it really returns.
  3. In mysql.txt put a thousand row table and a ten row table of your own in the
     other server engine, what analyze reports, the rows in both, then the
     iterator reports a join and a sort with a limit and a dependent subquery
     get with the times and the costs masked, then the total a cursor in a stored
     program adds up, the routines you have and the tables you have left once you
     have dropped them.
  4. In sqlite.txt put a SQLite table of two thousand rows with an index and
     analyzed, the opcodes of a lookup and of a count, how many instructions a
     lookup and a sort need, the step counts of a count and of a limit and of a
     sort with a limit, and a three row table naming how each engine produces a
     row.
hints:
  - 'initdb a cluster of your own on port 5590 with autovacuum off, and stop it when you are done'
  - 'the prepare and the explain of the execute have to be in one psql call or the statement is gone'
  - 'the recursive generator in the other server engine stops at a thousand iterations, so keep the big table at a thousand rows'
  - 'awk from the third line onwards is how you drop the header and the separator the bytecode listing prints'
solution: |
  cd /home/learner/lab/ex-t3
  W=/home/learner/lab/ex-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5590" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5590 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5590 -d postgres"
  $Q -q -c "create table big (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into big select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "create index big_v on big (v)"
  $Q -q -c "create table small (id int primary key, label text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into small select i, 'label ' || i from generate_series(1, 10) as i"
  $Q -q -c "analyze big"
  $Q -q -c "analyze small"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from big) as rows_in_big, (select count(*) from small) as rows_in_small" >> facts.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off, verbose) select id, v from big where id = 7" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> facts.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select id from big where id <= 10 union all select id from small" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> append.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select count(*) from big, small where big.v > small.id" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //; s/Memory Usage: [0-9]+kB/Memory Usage: NkB/" >> append.txt
  $Q -tA -c "prepare p (int) as select count(*) from big where v = \$1" -c "explain (analyze, timing off, buffers off, costs off) execute p (7)" -c "deallocate p" 2>&1 | grep -vE "^$|Planning|Execution" >> append.txt
  $Q -tAc "select count(*) as rows_really from big where v = 7" >> append.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
  mysql learner -e "drop table if exists etbig"
  mysql learner -e "drop table if exists etsmall"
  mysql learner -e "create table etbig (id int primary key, v int, pad varchar(40), key (v)) engine = innodb"
  mysql learner -e "create table etsmall (id int primary key, label varchar(40)) engine = innodb"
  mysql learner -e "insert into etbig select seq, seq % 100, concat('row ', seq) from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 1000) select seq from r) as g"
  mysql learner -e "insert into etsmall select seq, concat('label ', seq) from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 10) select seq from r) as g"
  mysql learner -e "analyze table etbig" | tail -1 >> mysql.txt
  mysql learner -N -e "select concat('rows in etbig ', (select count(*) from etbig), ' and in etsmall ', (select count(*) from etsmall))" >> mysql.txt
  mysql learner --raw -e "explain analyze select etsmall.label, etbig.v from etsmall join etbig on etbig.id = etsmall.id" | sed -E "s/actual time=[0-9.]+\.\.[0-9.]+/actual time=N..N/g; s/cost=[0-9.]+/cost=N/g" | grep -v "^$" >> mysql.txt
  mysql learner --raw -e "explain analyze select * from etbig order by pad limit 5" | sed -E "s/actual time=[0-9.]+\.\.[0-9.]+/actual time=N..N/g; s/cost=[0-9.]+/cost=N/g" | grep -v "^$" >> mysql.txt
  mysql learner --raw -e "explain analyze select etsmall.label, (select count(*) from etbig where etbig.v = etsmall.id) as n from etsmall" | sed -E "s/actual time=[0-9.]+\.\.[0-9.]+/actual time=N..N/g; s/cost=[0-9.]+/cost=N/g" | grep -v "^$" >> mysql.txt
  mysql learner -e "drop procedure if exists ewalk"
  printf '%s\n' "delimiter \$\$" "create procedure ewalk() begin declare done int default 0; declare n int; declare total int default 0; declare cur cursor for select v from etbig where id <= 10; declare continue handler for not found set done = 1; open cur; read_loop: loop fetch cur into n; if done = 1 then leave read_loop; end if; set total = total + n; end loop; close cur; select total as what_the_cursor_added_up; end\$\$" | mysql learner
  mysql learner -e "call ewalk()" >> mysql.txt
  mysql learner -N -e "select concat('routines of mine ', count(*)) from information_schema.routines where routine_schema = 'learner'" >> mysql.txt
  mysql learner -e "drop procedure ewalk"
  mysql learner -e "drop table etbig"
  mysql learner -e "drop table etsmall"
  mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f ex1.db
  stdbuf -oL sqlite3 ex1.db "create table ct (id integer primary key, v int, pad text)" "insert into ct select value, value % 100, 'row ' || value from generate_series(1, 2000)" "create index ct_v on ct (v)" "analyze" "select count(*) as the_rows from ct" >> sqlite.txt
  stdbuf -oL sqlite3 ex1.db "explain select v from ct where id = 7" | awk 'NR > 2 {printf "%s ", $2} END {print ""}' | sed -E "s/ +$//" >> sqlite.txt
  stdbuf -oL sqlite3 ex1.db "explain select count(*) from ct" | awk 'NR > 2 {printf "%s ", $2} END {print ""}' | sed -E "s/ +$//" >> sqlite.txt
  printf '%s' "instructions for a lookup " >> sqlite.txt
  stdbuf -oL sqlite3 ex1.db "explain select v from ct where id = 7" | tail -n +3 | wc -l | tr -d ' ' >> sqlite.txt
  printf '%s' "instructions for a sort " >> sqlite.txt
  stdbuf -oL sqlite3 ex1.db "explain select * from ct order by pad limit 1" | tail -n +3 | wc -l | tr -d ' ' >> sqlite.txt
  stdbuf -oL sqlite3 ex1.db ".stats vmstep" "select count(*) from ct" 2>&1 | grep -E "^[0-9]+$|VM-steps" >> sqlite.txt
  stdbuf -oL sqlite3 ex1.db ".stats vmstep" "select * from ct limit 1" 2>&1 | grep -E "^[0-9]+\||VM-steps" >> sqlite.txt
  stdbuf -oL sqlite3 ex1.db ".stats vmstep" "select * from ct order by pad limit 1" 2>&1 | grep -E "^[0-9]+\||VM-steps" >> sqlite.txt
  rm -f ex1.db
  stdbuf -oL sqlite3 ex2.db "create table engines (engine text, how_a_row_is_produced text)" "insert into engines values ('postgres', 'a tree of nodes pulled one row at a time'), ('mysql', 'a tree of iterators pulled one row at a time'), ('sqlite', 'a bytecode program stepped one instruction at a time')" "select * from engines order by engine" >> sqlite.txt
  rm -f ex2.db
checks:
  - name: "the port, the rows and a verbose plan"
    run: cd /home/learner/lab/ex-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5590|20000|10
      Index Scan using big_pkey on public.big (actual rows=1.00 loops=1)
        Output: id, v
        Index Cond: (big.id = 7)
        Index Searches: 1
  - name: "append, memoize and a prepared statement"
    run: cd /home/learner/lab/ex-t3 && test -s append.txt && cat append.txt
    expect: |
      Append (actual rows=20.00 loops=1)
        ->  Index Only Scan using big_pkey on big (actual rows=10.00 loops=1)
              Index Cond: (id <= 10)
              Heap Fetches: 10
              Index Searches: 1
        ->  Seq Scan on small (actual rows=10.00 loops=1)
      Aggregate (actual rows=1.00 loops=1)
        ->  Nested Loop (actual rows=187000.00 loops=1)
              ->  Seq Scan on big (actual rows=20000.00 loops=1)
              ->  Memoize (actual rows=9.35 loops=20000)
                    Cache Key: big.v
                    Cache Mode: binary
                    Hits: 19900  Misses: 100  Evictions: 0  Overflows: 0  Memory Usage: NkB
                    ->  Index Only Scan using small_pkey on small (actual rows=9.35 loops=100)
                          Index Cond: (id < big.v)
                          Heap Fetches: 935
                          Index Searches: 100
      PREPARE
      Aggregate (actual rows=1.00 loops=1)
        ->  Bitmap Heap Scan on big (actual rows=200.00 loops=1)
              Recheck Cond: (v = 7)
              Heap Blocks: exact=126
              ->  Bitmap Index Scan on big_v (actual rows=200.00 loops=1)
                    Index Cond: (v = 7)
                    Index Searches: 1
      DEALLOCATE
      200
  - name: "the iterator reports and a cursor in a stored program"
    run: cd /home/learner/lab/ex-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      learner.etbig	analyze	status	OK
      rows in etbig 1000 and in etsmall 10
      EXPLAIN
      -> Nested loop inner join  (cost=N rows=10) (actual time=N..N rows=10 loops=1)
          -> Table scan on etsmall  (cost=N rows=10) (actual time=N..N rows=10 loops=1)
          -> Single-row index lookup on etbig using PRIMARY (id=etsmall.id)  (cost=N rows=1) (actual time=N..N rows=1 loops=10)
      EXPLAIN
      -> Limit: 5 row(s)  (cost=N rows=5) (actual time=N..N rows=5 loops=1)
          -> Sort: etbig.pad, limit input to 5 row(s) per chunk  (cost=N rows=1000) (actual time=N..N rows=5 loops=1)
              -> Table scan on etbig  (cost=N rows=1000) (actual time=N..N rows=1000 loops=1)
      EXPLAIN
      -> Table scan on etsmall  (cost=N rows=10) (actual time=N..N rows=10 loops=1)
      -> Select #2 (subquery in projection; dependent)
          -> Aggregate: count(0)  (cost=N rows=1) (actual time=N..N rows=1 loops=10)
              -> Covering index lookup on etbig using v (v=etsmall.id)  (cost=N rows=10) (actual time=N..N rows=10 loops=10)
      what_the_cursor_added_up
      55
      routines of mine 1
      tables of mine left 0
  - name: "the bytecode, the instruction counts and the step counts"
    run: cd /home/learner/lab/ex-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      2000
      Init OpenRead Integer SeekRowid Column ResultRow Halt Transaction Goto
      Init OpenRead Count Close Copy ResultRow Halt Transaction Goto
      instructions for a lookup 9
      instructions for a sort 25
      2000
      VM-steps: 9
      1|1|row 1
      VM-steps: 12
      1|1|row 1
      VM-steps: 12016
      mysql|a tree of iterators pulled one row at a time
      postgres|a tree of nodes pulled one row at a time
      sqlite|a bytecode program stepped one instruction at a time
```