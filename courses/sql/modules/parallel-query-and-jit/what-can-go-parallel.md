---
id: what-can-go-parallel
title: "What can go parallel"
summary: "The scans, joins and aggregates that have a parallel form and the ones that do not, the three parallel safety markings and where each of them leaves your query, and the statements that are serial whatever the plan around them looks like."
minutes: 55
objectives:
  - Name the scan nodes with a parallel form and the ones with none
  - Say which part of a join below a boundary is divided and which is repeated
  - Decide from the catalog whether an aggregate can be computed in parallel
  - Read the three parallel safety markings and predict the plan each one gives
  - List the statements and clauses that make a plan serial outright
---

Whether a query can go parallel is three questions, not one. Is there a parallel node for the work it does. Is everything it calls marked safe to run in a worker. And is the statement itself one the server is willing to parallelize at all. A query can fail any of the three, and the plan looks the same in each case: no `Gather` anywhere in it.

This lesson is the enumeration. The tables are the ones from the previous lesson, built again, with a partitioned table added.

```console runnable
$ psql -c "select 'pw_a' as rel, pg_size_pretty(pg_relation_size('pw_a')) as size, pg_relation_size('pw_a') / 8192 as pages union all select 'pw_b', pg_size_pretty(pg_relation_size('pw_b')), pg_relation_size('pw_b') / 8192 union all select 'pw_p_jan', pg_size_pretty(pg_relation_size('pw_p_jan')), pg_relation_size('pw_p_jan') / 8192 order by 1"
   rel    |  size   | pages 
----------+---------+-------
 pw_a     | 50 MB   |  6370
 pw_b     | 4328 kB |   541
 pw_p_jan | 13 MB   |  1676
(3 rows)
```

Fifty megabytes in the main table, four megabytes in the small one, and three monthly partitions of thirteen megabytes each. Everything below comes from plans over those three.

## The scans with a parallel form

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a"
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pw_a
(5 rows)
```

The sequential scan, which divides the table's pages among the processes as they ask for them.

```console runnable
$ psql -c "set enable_seqscan = off" -c "set enable_bitmapscan = off" -c "explain (costs off) select sum(id) from pw_a where amount < 900"
SET
SET
                           QUERY PLAN                            
-----------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Index Scan using pw_a_amount on pw_a
                     Index Cond: (amount < 900)
(6 rows)
```

An index scan. The processes take turns advancing through the index, each taking a block of index entries and fetching the heap rows they point at, so the scan is divided without any of them walking the whole index. The two settings are turned off to force this plan: with them on the planner prefers a cheaper path, and the point here is the node.

```console runnable
$ psql -c "explain (costs off) select sum(amount) from pw_a where amount > 500"
                              QUERY PLAN                              
----------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Index Only Scan using pw_a_amount on pw_a
                     Index Cond: (amount > 500)
(6 rows)
```

An index-only scan, which is the same arrangement with no heap access because the index has every column the query asks for. This one needs no coaxing, since an index-only scan over half the table is genuinely the cheapest way to add up a column that is in the index.

```console runnable
$ psql -c "set enable_indexonlyscan = off" -c "set enable_indexscan = off" -c "explain (costs off) select count(*) from pw_a where amount between 1 and 200"
SET
SET
                                QUERY PLAN                                 
---------------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Bitmap Heap Scan on pw_a
                     Recheck Cond: ((amount >= 1) AND (amount <= 200))
                     ->  Bitmap Index Scan on pw_a_amount
                           Index Cond: ((amount >= 1) AND (amount <= 200))
(8 rows)
```

A bitmap heap scan. The heap part is parallel-aware and divides the pages the bitmap named; the index part below it is not, and the previous lesson showed that it runs in exactly one process.

Those four are the whole list for tables. There is no parallel form of a TID scan, and the index scans are a B-tree facility, so the other index types of [[the-other-index-types]] can be scanned below a boundary but not divided by one.

## The scans with none

```console runnable
$ psql -c "explain (costs off) select count(*) from generate_series(1, 1000000)"
               QUERY PLAN               
----------------------------------------
 Aggregate
   ->  Function Scan on generate_series
(2 rows)
```

A function scan has no parallel form. There is no way to ask `generate_series` for its second third, so the set-returning function runs once, in one process, and a million rows come out of it serially. The same is true of a values scan and of anything else whose rows come from somewhere other than a relation.

```console runnable
$ psql -c "create temp table pw_t as select * from pw_a" -c "analyze pw_t" -c "explain (costs off) select count(*) from pw_t"
SELECT 1000000
ANALYZE
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on pw_t
(2 rows)
```

A temporary table is not scanned in parallel either, and this one has a million rows in it. A temporary table lives in the private buffers of one session, and a worker is a different process with no access to them, so there is nothing a parallel scan could read. This is worth knowing because it turns a staging table into a serial query by accident: the same data in an ordinary table gets the parallel plan, and the temporary one does not.

```console runnable
$ psql -c "explain (costs off) with x as materialized (select amount from pw_a) select count(*) from x"
        QUERY PLAN        
--------------------------
 Aggregate
   CTE x
     ->  Seq Scan on pw_a
   ->  CTE Scan on x
(4 rows)
```

A materialized CTE is the third case. `CTE Scan` has no parallel form, and the subquery that fills it is planned on its own and planned serially, so the whole statement is serial in both halves.

```console runnable
$ psql -c "explain (costs off) with x as not materialized (select amount from pw_a) select count(*) from x"
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pw_a
(5 rows)
```

Without the materialization the CTE is folded into the query around it and the plan is the parallel one. This is the practical reading of the two keywords from [[subqueries-ctes-and-sets]]: a materialized CTE is a fence, and a fence is also a fence around parallelism.

## The joins

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a a join pw_b b on b.id = a.amount"
                                    QUERY PLAN                                    
----------------------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Hash Join
                     Hash Cond: (a.amount = b.id)
                     ->  Parallel Seq Scan on pw_a a
                     ->  Parallel Hash
                           ->  Parallel Index Only Scan using pw_b_pkey on pw_b b
(9 rows)
```

A hash join below the boundary in its parallel form, with one shared hash table that every process helps to build.

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a a full join pw_b b on b.id = a.amount"
                                    QUERY PLAN                                    
----------------------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Hash Full Join
                     Hash Cond: (a.amount = b.id)
                     ->  Parallel Seq Scan on pw_a a
                     ->  Parallel Hash
                           ->  Parallel Index Only Scan using pw_b_pkey on pw_b b
(9 rows)
```

A full outer join also has a parallel form. This has not always been true, and a full join used to be a reason a plan stayed serial, so it is one to check rather than to remember from an older version.

```console runnable
$ psql -c "set enable_hashjoin = off" -c "explain (costs off) select count(*) from pw_a a join pw_b b on b.id = a.amount"
SET
                                  QUERY PLAN                                  
------------------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Merge Join
                     Merge Cond: (a.amount = b.id)
                     ->  Parallel Index Only Scan using pw_a_amount on pw_a a
                     ->  Index Only Scan using pw_b_pkey on pw_b b
(8 rows)
```

A merge join has no parallel form of its own, and that does not make the plan serial. The join node itself is parallel-oblivious, its outer side is a parallel-aware index-only scan, and its inner side is an ordinary index-only scan that every process walks for itself. So the rows are divided three ways, the inner relation is read three times, and the arithmetic of whether that is a good idea is the planner's.

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a where amount in (select amount from pw_p)"
                              QUERY PLAN                               
-----------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Hash Join
                     Hash Cond: (pw_a.amount = pw_p.amount)
                     ->  Parallel Seq Scan on pw_a
                     ->  Hash
                           ->  HashAggregate
                                 Group Key: pw_p.amount
                                 ->  Append
                                       ->  Seq Scan on pw_p_jan pw_p_1
                                       ->  Seq Scan on pw_p_feb pw_p_2
                                       ->  Seq Scan on pw_p_mar pw_p_3
(14 rows)
```

The same pattern with a subquery in place of the inner table. The semi-join became a hash join, and below the boundary the entire right-hand side is parallel-oblivious: a `HashAggregate` over a plain `Append` over three plain sequential scans. Every process reads all three partitions and builds the same deduplicated hash table. Three processes, nine partition scans. That is the cost of a parallel-oblivious subtree and the reason a plan can be parallel and still be doing three times the reading it needs to.

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_p where amount > 500"
                          QUERY PLAN                          
--------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Append
                     ->  Parallel Seq Scan on pw_p_jan pw_p_1
                           Filter: (amount > 500)
                     ->  Parallel Seq Scan on pw_p_mar pw_p_3
                           Filter: (amount > 500)
                     ->  Parallel Seq Scan on pw_p_feb pw_p_2
                           Filter: (amount > 500)
(11 rows)
```

`Parallel Append` is the node for a scan of several relations at once. It hands whole children out to processes, and its children here are also parallel-aware, so two processes can share one partition as well. The children are listed in descending order of cost, which is why the two thirty-one day months come before the twenty-eight day one, and the order is the order the processes will claim them in.

## The aggregates

```console runnable
$ psql -c "select aggfnoid::regprocedure as aggregate, case when aggcombinefn = 0 then 'none' else aggcombinefn::regproc::text end as combine from pg_aggregate where aggfnoid::regprocedure::text in ('sum(bigint)', 'max(integer)', 'bool_or(boolean)', 'string_agg(text,text)', 'array_agg(anyarray)', 'json_agg(anyelement)') order by aggfnoid::regprocedure::text"
       aggregate       |         combine         
-----------------------+-------------------------
 array_agg(anyarray)   | array_agg_array_combine
 bool_or(boolean)      | boolor_statefunc
 json_agg(anyelement)  | none
 max(integer)          | int4larger
 string_agg(text,text) | string_agg_combine
 sum(bigint)           | int8_avg_combine
(6 rows)
```

An aggregate needs a combine function to be computed in two stages, and the catalog says which have one. The sums and the extremes combine arithmetically. `bool_or` combines with its own state function, because combining two partial booleans is the same operation as adding a row to one. `string_agg` and `array_agg` have combine functions too, which is newer than people expect, and the practical consequence is that an aggregate over a large table that builds a list can be parallelized.

`json_agg` has none, so a query that builds a JSON array over a large table is serial in the aggregate. The reason is the same as for the median: the combine function would have to know how to merge two partial documents, and nobody has written one.

```console runnable
$ psql -c "set enable_indexonlyscan = off" -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "explain (costs off) select count(distinct amount) from pw_a"
SET
SET
SET
          QUERY PLAN          
------------------------------
 Aggregate
   ->  Sort
         Sort Key: amount
         ->  Seq Scan on pw_a
(4 rows)
```

A distinct aggregate is the other way an aggregate blocks parallelism. The cheap index paths are turned off here to be sure that the plan is serial because of the aggregate and not because an index-only scan was cheaper, and it still is: counting distinct values needs every value in one place, so there is no partial form and the server does not even put the scan under a `Gather`.

```console runnable
$ psql -c "explain (costs off) select distinct amount from pw_a"
                    QUERY PLAN                     
---------------------------------------------------
 Unique
   ->  Gather Merge
         Workers Planned: 2
         ->  Sort
               Sort Key: amount
               ->  HashAggregate
                     Group Key: amount
                     ->  Parallel Seq Scan on pw_a
(8 rows)
```

The bare `DISTINCT` of the same column, with no aggregate around it, is a different matter, and this plan is the one to look at twice. The duplicate removal happens in two stages like an aggregate: a `HashAggregate` in each process reduces its own third to a thousand groups, the `Gather Merge` brings three sorted streams of a thousand back, and the `Unique` above the boundary removes the duplicates between them. Three thousand rows cross the boundary instead of a million.

```console runnable
$ psql -c "set enable_indexonlyscan = off" -c "set enable_indexscan = off" -c "explain (costs off) select amount, sum(amount) over (partition by amount) from pw_a order by amount limit 3"
SET
SET
                    QUERY PLAN                     
---------------------------------------------------
 Limit
   ->  WindowAgg
         Window: w1 AS (PARTITION BY amount)
         ->  Gather Merge
               Workers Planned: 2
               ->  Sort
                     Sort Key: amount
                     ->  Parallel Seq Scan on pw_a
(8 rows)
```

A window function cannot be divided, and it does not make the plan serial either. The `WindowAgg` sits above the `Gather Merge`, which means the sorting and the scanning happen in three processes and only the window arithmetic happens in the leader. A node that needs to see every row in order is a node that belongs above the boundary, and the planner is perfectly happy to put it there, so the rule of thumb that window functions prevent parallelism is wrong. The ones in [[window-functions]] all behave this way.

## Parallel safety

Every function carries a marking that says where it may run. The letters are in the catalog.

```console runnable
$ psql -c "select proname, proparallel from pg_proc where proname in ('pw_unsafe', 'pw_safe', 'pw_restricted') order by proparallel"
    proname    | proparallel 
---------------+-------------
 pw_restricted | r
 pw_safe       | s
 pw_unsafe     | u
(3 rows)
```

Three functions declared with the three markings. `s` is safe, meaning it may run in a worker. `r` is restricted, meaning it may run in the leader of a parallel plan but not in a worker. `u` is unsafe, meaning a query that calls it cannot be parallelized at all.

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a where pw_unsafe(amount)"
            QUERY PLAN             
-----------------------------------
 Aggregate
   ->  Seq Scan on pw_a
         Filter: pw_unsafe(amount)
(3 rows)
```

The unsafe one in a WHERE clause, and the plan is serial. This is the marking a function written in a procedural language gets by default, and it is why the most common answer to why is this query not parallel is a function somebody wrote. Nothing in the plan says so.

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a where pw_safe(amount)"
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pw_a
                     Filter: pw_safe(amount)
(6 rows)
```

The same function body declared safe, and the parallel plan is back. Marking is a promise rather than a check: the server believes the declaration, and a function declared safe that writes to a table or reads a sequence will produce errors in the workers rather than being refused.

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a where pw_restricted(amount)"
              QUERY PLAN               
---------------------------------------
 Aggregate
   ->  Seq Scan on pw_a
         Filter: pw_restricted(amount)
(3 rows)
```

The restricted one, which is also a serial plan here, and for a different reason than the unsafe one. Restricted means the call may happen in the leader, so a plan that evaluates it above the boundary is legal. Here it is a filter on the scan, which is below the boundary, so there is nowhere legal to put it and the whole query goes serial. The same function in the target list, applied to the output of a parallel aggregate, would have kept the plan.

```console runnable
$ psql -c "select proparallel, count(*) as functions from pg_proc where pronamespace = 'pg_catalog'::regnamespace group by 1 order by 1"
 proparallel | functions 
-------------+-----------
 r           |       202
 s           |      3107
 u           |        93
(3 rows)
```

The built-in functions by marking. Three thousand one hundred and seven are safe, two hundred and two are restricted, and ninety-three are unsafe, which is the proportion to expect: almost everything a query does is safe, and the exceptions are the functions that touch session state, sequences, transaction identity or the file system.

```console runnable
$ psql -c "select distinct proname, proparallel from pg_proc where proname in ('now', 'nextval', 'currval', 'random', 'setseed', 'txid_current') and pronamespace = 'pg_catalog'::regnamespace order by 1"
   proname    | proparallel 
--------------+-------------
 currval      | u
 nextval      | u
 now          | s
 random       | r
 setseed      | r
 txid_current | u
(6 rows)
```

Six of them by name. `now` is safe because the transaction timestamp is the same in every process. `random` and `setseed` are restricted because the seed is per process and a worker's sequence would diverge from the leader's. `nextval` and `currval` are unsafe because a sequence is session state and the value a worker consumed would be invisible to the leader. `txid_current` is unsafe because it would assign a transaction identifier in a worker.

## The statements that cannot

```console runnable
$ psql -c "explain (costs off) select * from pw_a where note = 'row 1'"
               QUERY PLAN               
----------------------------------------
 Gather
   Workers Planned: 2
   ->  Parallel Seq Scan on pw_a
         Filter: (note = 'row 1'::text)
(4 rows)
```

A query that returns a single row out of a million, planned in parallel.

```console runnable
$ psql -c "explain (costs off) select * from pw_a where note = 'row 1' for update"
               QUERY PLAN               
----------------------------------------
 LockRows
   ->  Seq Scan on pw_a
         Filter: (note = 'row 1'::text)
(3 rows)
```

The same query with a locking clause, and the plan is serial. `LockRows` has no parallel form, and more to the point a row lock is held by a transaction through the process that took it, so a worker cannot take one. Any `FOR UPDATE`, `FOR NO KEY UPDATE`, `FOR SHARE` or `FOR KEY SHARE` makes the statement serial, which matters when a batch job locks the rows it is about to change: the select that finds them cannot be parallelized, and the way to get the parallel plan back is to find the rows without the clause and lock them in a second statement, as the patterns in [[locking]] do.

```console runnable
$ psql -c "explain (costs off) update pw_a set note = note where amount < 900"
           QUERY PLAN           
--------------------------------
 Update on pw_a
   ->  Seq Scan on pw_a
         Filter: (amount < 900)
(3 rows)
```

An `UPDATE` over nine hundred thousand rows, and the scan beneath it is an ordinary sequential scan. A `DELETE` gives the same shape. The rule here is simple and absolute in this version: a data-modifying statement is executed by one process, including the part of it that only reads.

```console runnable
$ psql -c "explain (costs off) create table pw_z as select count(*) from pw_a"
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pw_a
(5 rows)
```

`CREATE TABLE AS` is the exception, and the shape is the full parallel aggregate. The server knows the target table is new and that nobody can see it until the statement commits, so the reading half may be divided. `CREATE MATERIALIZED VIEW` and `SELECT INTO` behave the same way.

```console runnable
$ psql -c "explain (costs off) insert into pw_b select g, 'x' from generate_series(2000000, 2000005) g"
                QUERY PLAN                
------------------------------------------
 Insert on pw_b
   ->  Function Scan on generate_series g
(2 rows)
```

And `INSERT` with a `SELECT` inside it does not, which is the asymmetry worth remembering, because the obvious way to fill a staging table is the serial one and the rewrite into a `CREATE TABLE AS` is the parallel one.

## Subqueries

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a a where a.note = (select b.tag from pw_b b where b.id = a.amount)"
                     QUERY PLAN                     
----------------------------------------------------
 Aggregate
   ->  Seq Scan on pw_a a
         Filter: (note = (SubPlan 1))
         SubPlan 1
           ->  Index Scan using pw_b_pkey on pw_b b
                 Index Cond: (id = a.amount)
(6 rows)
```

A correlated subquery in the filter, evaluated once per row, and the plan is serial. A `SubPlan` executed by a worker would need its own copy of the executor state for the inner plan, and the planner does not build that arrangement, so a plan whose filter contains a `SubPlan` stays in one process.

```console runnable
$ psql -c "explain (costs off) select count(*) from pw_a where amount < (select max(id) from pw_b)"
                               QUERY PLAN                               
------------------------------------------------------------------------
 Finalize Aggregate
   InitPlan 2
     ->  Result
           InitPlan 1
             ->  Limit
                   ->  Index Only Scan Backward using pw_b_pkey on pw_b
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Index Only Scan using pw_a_amount on pw_a
                     Index Cond: (amount < (InitPlan 2).col1)
(11 rows)
```

An uncorrelated subquery is a different thing entirely. It becomes an `InitPlan`, evaluated once before the main plan starts, and what it produces is a constant by the time the scan runs. The `InitPlan` is above the boundary, the scan below it is parallel, and the index condition names the result of the init plan rather than the subquery. So the rule is not about subqueries but about where the subquery has to be evaluated.

## One thing that is no longer true

```console runnable
$ psql -c "begin isolation level serializable" -c "explain (costs off) select count(*) from pw_a" -c "commit"
BEGIN
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on pw_a
(5 rows)

COMMIT
```

A serializable transaction gets a parallel plan. For several versions it did not, and the advice that parallel query and serializable isolation do not mix is still repeated. It stopped being true a long time ago, and the predicate locks that [[isolation-levels]] describes are taken by the workers as well as the leader.

## MySQL

```console runnable
$ mysql learner -B --raw -e "create table pw_m (id int primary key, amount int not null) engine = innodb; set session cte_max_recursion_depth = 300000; insert into pw_m select seq, seq % 1000 from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 200000) select seq from s) g; select count(*) as rows_loaded from pw_m"
rows_loaded
200000
```

Two hundred thousand rows in InnoDB to ask about.

```console runnable
$ mysql learner -B --raw -e "set session innodb_parallel_read_threads = 1; select count(*) as with_one_thread from pw_m; set session innodb_parallel_read_threads = 4; select count(*) as with_four_threads from pw_m"
with_one_thread
200000
with_four_threads
200000
```

The setting that divides work, used twice with different values, and the answer is the same both times. That is the whole shape of parallelism in MySQL: a setting that changes how many threads read a clustered index for the operations that support it, with the same result either way and nothing in the plan about it. The operations that use it are counting rows and checking a table, and nothing else.

```console runnable
$ mysql learner -B --raw -e "check table pw_m"
Table	Op	Msg_type	Msg_text
learner.pw_m	check	status	OK
```

The check, which is the other consumer of those threads. It reports a status of OK and says nothing about how the read was divided. There is no list of parallel nodes to learn in MySQL because there are no parallel nodes: you learn instead which two operations the threads apply to.

## SQLite

```console runnable
$ sqlite3 /home/learner/lab/pw-probe/pw.db "create table t (id integer primary key, amount int not null, note text not null); insert into t (id, amount, note) select value, value % 1000, 'row ' || value from generate_series(1, 200000); explain query plan select amount, count(*) from t group by amount order by count(*) desc;"
QUERY PLAN
|--SCAN t
|--USE TEMP B-TREE FOR GROUP BY
`--USE TEMP B-TREE FOR ORDER BY
```

A plan with a scan and two temporary B-trees, all of it in one thread.

```console runnable
$ sqlite3 /home/learner/lab/pw-probe/pw.db "pragma threads = 4; select 'the sorter may use ' || (select * from pragma_threads()) || ' threads';"
4
the sorter may use 4 threads
```

And the one setting there is. The sorter may use helper threads, which affects the two temporary B-trees in that plan if they are large enough to be worth dividing, and nothing else in the library is parallel at all. The answer to what can go parallel in SQLite is one word, sorting.

## What to remember

Four scan nodes have a parallel form: `Parallel Seq Scan`, `Parallel Index Scan`, `Parallel Index Only Scan` and `Parallel Bitmap Heap Scan`, with the bitmap's index half built by one process.

A function scan, a temporary table and a materialized CTE have none, so each of them makes its own part of the plan serial. Dropping the materialization puts the CTE back inside a parallel plan.

A hash join has a parallel form, including the full outer form. A merge join and a nested loop do not, which does not make the plan serial: their outer side is divided and their inner side is repeated in every process. A parallel-oblivious subtree below a boundary is read once per process, so three processes over a three-partition subquery is nine partition scans.

An aggregate is computed in two stages only if `pg_aggregate` gives it a combine function. Sums, extremes, `bool_or`, `string_agg` and `array_agg` have one; `json_agg` and the median do not. A distinct aggregate has no partial form at all, while a bare `DISTINCT` is reduced per process and finished above the boundary.

A window function does not prevent parallelism. It runs above the boundary while the sort and the scan below it are divided.

The three safety markings are safe, restricted and unsafe. Unsafe anywhere in the query makes it serial; restricted is allowed in the leader only, so a restricted function in a WHERE clause is serial while the same function above the boundary is not; and a function written in a procedural language is unsafe unless it says otherwise. `now` is safe, `random` is restricted, and `nextval` and `txid_current` are unsafe.

A locking clause makes a statement serial because a row lock belongs to the process that took it. `UPDATE` and `DELETE` are serial throughout, including their scans, while `CREATE TABLE AS` parallelizes its query and `INSERT` with a `SELECT` does not.

A correlated `SubPlan` keeps a plan in one process. An uncorrelated subquery becomes an `InitPlan`, evaluated once above the boundary, and leaves the plan below it parallel.

A serializable transaction can run a parallel plan, whatever older advice says.

MySQL has one setting for dividing a clustered index read, used by counting and checking, with nothing about it in the plan. SQLite parallelizes its sorter and nothing else.
```quiz
id: pw-q1
question: Which of these scan nodes has no parallel form at all?
options:
  - text: A function scan, because there is no way to ask a set-returning function for part of its output
    correct: true
  - text: A bitmap heap scan, because the bitmap has to be built first
    why: The heap half is parallel-aware and divides the pages. One process builds the bitmap and the others wait for it.
  - text: An index-only scan, because the processes would read the same index pages
    why: The processes take turns advancing through the index, which is exactly what the parallel form does.
  - text: A sequential scan of a large table, because the pages are handed out in order
    why: Handing pages out as processes ask for them is the whole mechanism of a parallel sequential scan.
explain: The four parallel-aware scans are the sequential, index, index-only and bitmap heap scans. A function scan, a values scan and a CTE scan have no parallel form.
```
```quiz
id: pw-q2
question: A query over a temporary table with a million rows in it plans serially. Why?
options:
  - text: A temporary table lives in the private buffers of one session, so a worker process cannot read it
    correct: true
  - text: Temporary tables are too small to be worth parallelizing
    why: This one is fifty megabytes. The size is not the reason.
  - text: A temporary table has no statistics, so the planner cannot cost a parallel plan
    why: It was analyzed. Even with perfect statistics there is no parallel path for it.
  - text: Parallel query is disabled inside a transaction, and a temporary table implies one
    why: Parallel plans run inside transactions all the time, including serializable ones.
explain: Temporary tables are read through local buffers that belong to the creating backend. A worker is a separate process, so there is nothing it could scan.
```
```quiz
id: pw-q3
question: A merge join sits below a Gather with a parallel-aware outer side and an ordinary index-only scan on its inner side. What is the inner side doing?
options:
  - text: Being read in full by every process, because a parallel-oblivious node repeats its work rather than dividing it
    correct: true
  - text: Being read once and shared, because only one copy of a plan node exists
    why: Below a Gather each process has its own copy of the node. Sharing happens only where a node is built to share, like a parallel hash.
  - text: Nothing, because a merge join without a parallel form makes the plan serial
    why: The plan has a Gather in it. A parallel-oblivious join below a boundary still gets a divided outer side.
  - text: Being divided by the join node, which hands ranges of the inner relation to the processes
    why: The join node has no mechanism for that. Only a parallel-aware node divides its own input.
explain: A merge join and a nested loop have no parallel form. Below a boundary their outer side is divided and their inner side is repeated once per process.
```
```quiz
id: pw-q4
question: Which of these aggregates cannot be computed in two stages?
options:
  - text: json_agg, because there is no combine function for merging two partial documents
    correct: true
  - text: string_agg, because text concatenation is order dependent
    why: It has a combine function, string_agg_combine, and parallelizes.
  - text: array_agg, because an array cannot be split
    why: It has array_agg_array_combine for exactly this.
  - text: bool_or, because a boolean cannot be partially true
    why: Its combine function is its own state function, since merging two partial booleans is the same operation as adding one row.
explain: The test is whether pg_aggregate gives the aggregate a combine function. Sums, extremes, bool_or, string_agg and array_agg have one; json_agg and the ordered-set aggregates do not.
```
```quiz
id: pw-q5
question: A function written in PL/pgSQL with no parallel marking appears in a WHERE clause. What happens to the plan?
options:
  - text: It is serial, because an unmarked function is unsafe and an unsafe call anywhere in the query rules out a parallel plan
    correct: true
  - text: It is parallel, and the function is evaluated in the leader
    why: That is what the restricted marking allows, and only where the call can be placed above the boundary. Unsafe rules the plan out entirely.
  - text: It is parallel, because the server inspects the function body and sees that it is safe
    why: There is no such inspection. The marking is a declaration the server takes at its word.
  - text: The query is refused with an error about parallel safety
    why: Nothing is refused. You get a serial plan with no hint in it about why.
explain: Functions default to parallel unsafe. One unsafe call makes the whole query serial, and the plan says nothing about the reason, which is why this is the most common surprise.
```
```quiz
id: pw-q6
question: A function marked parallel restricted is used as a filter on a scan, and the plan is serial. Where could the same function have been used without losing the parallel plan?
options:
  - text: Above the boundary, for instance applied to the result of a parallel aggregate
    correct: true
  - text: Anywhere, as long as the table is large enough
    why: The marking decides where the call may be placed, not how big the table is.
  - text: Nowhere, since restricted and unsafe mean the same thing in practice
    why: Restricted allows the call in the leader. Unsafe allows it nowhere in a parallel plan.
  - text: In the join condition, which is evaluated by the leader
    why: A join below a Gather is executed in every process, so a join condition is no better than a filter.
explain: Restricted means the call may happen in the leader but not in a worker. A filter on a scan is below the boundary, so there is nowhere legal to put it and the plan goes serial.
```
```quiz
id: pw-q7
question: Which statement parallelizes the query inside it?
options:
  - text: CREATE TABLE AS, because the target table is new and invisible to anyone else until it commits
    correct: true
  - text: INSERT with a SELECT inside it, because the SELECT is just a query
    why: Both halves are serial. Rewriting the load as a CREATE TABLE AS is how you get the parallel plan.
  - text: UPDATE over a large table, because the scan half only reads
    why: A data-modifying statement is executed by one process, scan included.
  - text: DELETE with a selective predicate, because few rows are touched
    why: The same rule applies, and the number of rows does not change it.
explain: In this version only CREATE TABLE AS, CREATE MATERIALIZED VIEW and SELECT INTO parallelize their query. Every other data-modifying statement is serial throughout.
```
```quiz
id: pw-q8
question: Why does adding FOR UPDATE to a query make its plan serial?
options:
  - text: A row lock belongs to the process that took it, and LockRows has no parallel form
    correct: true
  - text: The locking clause forces a sequential scan, which cannot be divided
    why: A sequential scan is the one node that divides best. The locking is the problem, not the scan.
  - text: Locking requires serializable isolation, where parallel query is unavailable
    why: It does not, and parallel query works in serializable transactions anyway.
  - text: It does not, and the serial plan must have another cause
    why: The same query without the clause gets a Gather, and with it does not.
explain: Any FOR UPDATE, FOR NO KEY UPDATE, FOR SHARE or FOR KEY SHARE makes the statement serial. Finding the rows without the clause and locking them in a second statement is the way to keep the parallel plan.
```
```quiz
id: pw-q9
question: A plan has an InitPlan above the Gather and a parallel scan below it. What does that say about subqueries?
options:
  - text: An uncorrelated subquery is evaluated once before the main plan runs, so it does not stop the rest from being parallel
    correct: true
  - text: Subqueries are always evaluated in the leader, so they never affect parallelism
    why: A correlated SubPlan in a filter does keep the plan in one process. The distinction is where the subquery has to be evaluated.
  - text: The InitPlan is executed once in each process, which is why it is above the boundary
    why: It is executed once, by the leader, before the Gather starts. Being above the boundary is what once means.
  - text: The subquery was rewritten as a join, which is why the plan is parallel
    why: A join would appear in the plan as a join node. This one is an InitPlan whose result the index condition refers to.
explain: An uncorrelated subquery becomes an InitPlan evaluated once above the boundary, and its result is a constant by the time the parallel scan runs. A correlated SubPlan in a filter has to be evaluated per row and makes the plan serial.
```
```mistakes
- claim: A query with no Gather in its plan is a query whose table was too small.
  reality: Size is one of three reasons. The others are a node with no parallel form and a call that is not parallel safe.
- claim: A function scan over a million rows will be divided between processes.
  reality: There is no parallel form of a function scan. The rows come out of one process however many there are.
- claim: Putting the data in a temporary table first makes a heavy query faster.
  reality: A temporary table cannot be scanned in parallel at all, because its buffers are private to one session.
- claim: A materialized CTE is just a hint about when the subquery runs.
  reality: It is a fence, and a CTE scan has no parallel form, so both halves of the statement go serial.
- claim: A merge join below a Gather means the plan is not really parallel.
  reality: Its outer side is divided like any other. Its inner side is read once per process, which is the cost of the shape rather than a failure of it.
- claim: string_agg and array_agg cannot be parallelized because order matters.
  reality: Both have combine functions in the catalog. json_agg is the one in that family with none.
- claim: A window function in the query rules out a parallel plan.
  reality: The WindowAgg runs above the boundary while the sort and the scan below it are divided three ways.
- claim: Parallel restricted and parallel unsafe are two words for the same thing.
  reality: Restricted allows the call in the leader, so the same function is serial in a WHERE clause and harmless above the boundary.
- claim: The scan half of an UPDATE can be parallel even though the writing is not.
  reality: A data-modifying statement is executed by one process throughout. CREATE TABLE AS is the exception, and INSERT with a SELECT is not one.
- claim: Parallel query does not work in a serializable transaction.
  reality: It has for many versions. The predicate locks are taken by the workers as well as the leader.
```
## Practice

```task
id: pw-the-scans-that-divide
title: "The scans that divide"
goal: |
  A table `zw_a` is built with six hundred thousand rows and an index on `amount`.

  Collect the scan nodes that have a parallel form, the ones that have none, and two plans that differ only in a keyword. Write four files.

  1. `scans.txt` -- four lines, the parallel scan node name from each of four plans in this order, a count over the whole table, a sum of the key column over most of the rows with sequential and bitmap scans turned off, a sum of the indexed column over half the rows, and a count over two hundred values with index and index-only scans turned off.
  2. `nopar.txt` -- two lines, the scan node of a count over a million generated rows and the scan node of a count over a temporary copy of the table, with the leading spaces and arrows removed from both.
  3. `cte.txt` -- the line `materialized N and not materialized N`, with each number being how many lines of the plan mention a gather when the same CTE is written both ways.
  4. `distinct.txt` -- three lines from the plan of a bare DISTINCT on the indexed column, being the node above the boundary, the boundary node, and the node that reduces each process's own rows.
folder: /home/learner/lab/pw-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists zw_a cascade" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table zw_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into zw_a select g, g % 1000, 'row ' || g from generate_series(1, 600000) g" -c "create index zw_a_amount on zw_a (amount)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) zw_a" > /dev/null
hints:
  - "A setting passed with its own -c flag applies to the rest of that psql invocation, which is how you force a plan to use a particular scan."
  - "A temporary table only exists in the session that made it, so the create and the explain have to be flags of the same psql command."
  - "grep -c on a plan counts the lines that match, which is the quickest way to ask whether a plan has a boundary node in it."
checks:
  - name: the four scans with a parallel form
    run: cd /home/learner/lab/pw-lab/one && test -s scans.txt && cat scans.txt
    expect: |
      Parallel Seq Scan on zw_a
      Parallel Index Scan using zw_a_amount on zw_a
      Parallel Index Only Scan using zw_a_amount on zw_a
      Parallel Bitmap Heap Scan on zw_a
  - name: and two that have none
    run: cd /home/learner/lab/pw-lab/one && test -s nopar.txt && cat nopar.txt
    expect: |
      Function Scan on generate_series
      Seq Scan on zw_t
  - name: the fence costs the whole plan its boundary
    run: cd /home/learner/lab/pw-lab/one && test -s cte.txt && cat cte.txt
    expect: |
      materialized 0 and not materialized 1
  - name: a bare distinct is reduced per process
    run: cd /home/learner/lab/pw-lab/one && test -s distinct.txt && cat distinct.txt
    expect: |
      Unique
      Gather Merge
      HashAggregate
solution: |
  cd /home/learner/lab/pw-lab/one
  rm -f scans.txt nopar.txt cte.txt distinct.txt
  psql -tAq -c "explain (costs off) select count(*) from zw_a" | grep "Parallel" | sed 's/^ *//; s/^-> *//' > scans.txt
  psql -tAq -c "set enable_seqscan = off" -c "set enable_bitmapscan = off" -c "explain (costs off) select sum(id) from zw_a where amount < 900" | grep "Parallel" | sed 's/^ *//; s/^-> *//' >> scans.txt
  psql -tAq -c "explain (costs off) select sum(amount) from zw_a where amount > 500" | grep "Parallel" | sed 's/^ *//; s/^-> *//' >> scans.txt
  psql -tAq -c "set enable_indexonlyscan = off" -c "set enable_indexscan = off" -c "explain (costs off) select count(*) from zw_a where amount between 1 and 200" | grep "Parallel" | sed 's/^ *//; s/^-> *//' >> scans.txt
  psql -tAq -c "explain (costs off) select count(*) from generate_series(1, 1000000)" | grep "Scan" | sed 's/^ *//; s/^-> *//' > nopar.txt
  psql -tAq -c "create temp table zw_t as select * from zw_a" -c "analyze zw_t" -c "explain (costs off) select count(*) from zw_t" | grep "Scan" | sed 's/^ *//; s/^-> *//' >> nopar.txt
  M=$(psql -tAq -c "explain (costs off) with x as materialized (select amount from zw_a) select count(*) from x" | grep -c "Gather")
  N=$(psql -tAq -c "explain (costs off) with x as not materialized (select amount from zw_a) select count(*) from x" | grep -c "Gather")
  echo "materialized $M and not materialized $N" > cte.txt
  psql -tAq -c "explain (costs off) select distinct amount from zw_a" | grep -E "Unique|Gather Merge|HashAggregate" | sed 's/^ *//; s/^-> *//' > distinct.txt
```

```task
id: pw-the-three-markings
title: "The three markings"
goal: |
  A table `zw_b` of six hundred thousand rows is built for you, and no functions are defined yet.

  Declare the same function body three times with the three parallel markings, find out what each one does to a plan, and ask the catalog about two aggregates. Write four files.

  1. `letters.txt` -- three lines of `name letter` in order of the function name, for functions called `zw_restricted`, `zw_safe` and `zw_unsafe`, each taking an integer and returning whether it is positive, each declared in PL/pgSQL, and each carrying the marking its name describes with the unsafe one carrying no marking at all.
  2. `plans.txt` -- three lines of `safe N`, `restricted N` and `unsafe N` in that order, with each number being how many lines of the plan mention a gather when that function is the only thing in the WHERE clause of a count over `zw_b`.
  3. `combine.txt` -- two lines of `aggregate combine`, in order of the aggregate name, for `json_agg(anyelement)` and `string_agg(text,text)`, with the word none where there is no combine function.
  4. `aggs.txt` -- two lines, `count distinct N` for a count of the distinct values of `amount` with every index path turned off, and `distinct N` for a bare DISTINCT of the same column, with the numbers again being the gather lines.
folder: /home/learner/lab/pw-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists zw_b cascade" -c "drop function if exists zw_unsafe(int)" -c "drop function if exists zw_safe(int)" -c "drop function if exists zw_restricted(int)" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table zw_b (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into zw_b select g, g % 1000, 'row ' || g from generate_series(1, 600000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) zw_b" > /dev/null
hints:
  - "A PL/pgSQL body can be written as an ordinary quoted string, which saves you the trouble of dollar quoting inside a shell command."
  - "The marking is the proparallel column of pg_proc and its type prints as a single character, so it needs a cast to text before it can be joined to a name."
  - "The combine function is the aggcombinefn column of pg_aggregate and is zero when there is none, which a case expression can turn into a word."
checks:
  - name: three markings on one function body
    run: cd /home/learner/lab/pw-lab/two && test -s letters.txt && cat letters.txt
    expect: |
      zw_restricted r
      zw_safe s
      zw_unsafe u
  - name: only the safe one keeps the boundary
    run: cd /home/learner/lab/pw-lab/two && test -s plans.txt && cat plans.txt
    expect: |
      safe 1
      restricted 0
      unsafe 0
  - name: one of the two aggregates has nothing to combine with
    run: cd /home/learner/lab/pw-lab/two && test -s combine.txt && cat combine.txt
    expect: |
      json_agg(anyelement) none
      string_agg(text,text) string_agg_combine
  - name: a distinct aggregate and a bare distinct are not the same question
    run: cd /home/learner/lab/pw-lab/two && test -s aggs.txt && cat aggs.txt
    expect: |
      count distinct 0
      distinct 1
solution: |
  cd /home/learner/lab/pw-lab/two
  rm -f letters.txt plans.txt combine.txt aggs.txt
  psql -q -c "drop function if exists zw_unsafe(int)" -c "drop function if exists zw_safe(int)" -c "drop function if exists zw_restricted(int)"
  psql -q -c "create function zw_unsafe(i int) returns boolean language plpgsql as 'begin return i > 0; end'" -c "create function zw_safe(i int) returns boolean language plpgsql parallel safe as 'begin return i > 0; end'" -c "create function zw_restricted(i int) returns boolean language plpgsql parallel restricted as 'begin return i > 0; end'"
  psql -tAq -c "select proname || ' ' || proparallel::text from pg_proc where proname in ('zw_unsafe', 'zw_safe', 'zw_restricted') order by proname" > letters.txt
  for F in safe restricted unsafe; do
    G=$(psql -tAq -c "explain (costs off) select count(*) from zw_b where zw_${F}(amount)" | grep -c "Gather")
    echo "$F $G"
  done > plans.txt
  psql -tAq -c "select aggfnoid::regprocedure || ' ' || case when aggcombinefn = 0 then 'none' else aggcombinefn::regproc::text end from pg_aggregate where aggfnoid::regprocedure::text in ('json_agg(anyelement)', 'string_agg(text,text)') order by aggfnoid::regprocedure::text" > combine.txt
  C=$(psql -tAq -c "set enable_indexonlyscan = off" -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "explain (costs off) select count(distinct amount) from zw_b" | grep -c "Gather")
  D=$(psql -tAq -c "explain (costs off) select distinct amount from zw_b" | grep -c "Gather")
  printf 'count distinct %s\ndistinct %s\n' "$C" "$D" > aggs.txt
```

```task
id: pw-the-statements-and-the-engines
title: "The statements and the engines"
goal: |
  A table `zw_c` of six hundred thousand rows with an index on `amount`, a smaller `zw_d` of a hundred thousand rows, a MySQL table `zw_m` and a SQLite database `zw.db` are built for you.

  Find out which statements and clauses keep a boundary node and which do not, then ask the other two engines their one question each. Write four files.

  1. `lock.txt` -- the line `without the clause N and with it N`, counting gather lines in the plan of a select of the row whose note is row 1, with and without a FOR UPDATE.
  2. `write.txt` -- three lines of `update N`, `create table as N` and `insert select N` in that order, counting gather lines in the plan of an update of the note column where the amount is under nine hundred, of a CREATE TABLE AS over a count of `zw_c`, and of an INSERT into `zw_d` of six generated rows.
  3. `subquery.txt` -- the line `correlated N and uncorrelated N`, counting gather lines in the plan of a count whose filter compares the note against a correlated subquery on `zw_d`, and then against the maximum tag of `zw_d`.
  4. `engines.txt` -- two lines, the four fields of the row MySQL prints for a check of `zw_m` separated by single spaces, and then `threads N then N` for the SQLite thread pragma before and after setting it to four.
folder: /home/learner/lab/pw-lab/three
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists zw_c cascade" -c "drop table if exists zw_d cascade" -c "drop table if exists zw_new cascade" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table zw_c (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into zw_c select g, g % 1000, 'row ' || g from generate_series(1, 600000) g" -c "create index zw_c_amount on zw_c (amount)" -c "create table zw_d (id bigint primary key, tag text not null) with (autovacuum_enabled = off)" -c "insert into zw_d select g, 'tag ' || (g % 50) from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) zw_c" -c "vacuum (analyze) zw_d" > /dev/null
  mysql learner -B --raw -e "drop table if exists zw_m; create table zw_m (id int primary key, amount int not null) engine = innodb; set session cte_max_recursion_depth = 300000; insert into zw_m select seq, seq % 1000 from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 200000) select seq from s) g;" > /dev/null
  rm -f zw.db
  sqlite3 zw.db "create table t (id integer primary key, amount int not null); insert into t (id, amount) select value, value % 1000 from generate_series(1, 200000);"
hints:
  - "EXPLAIN on a CREATE TABLE AS or an UPDATE plans the statement without running it, so none of these commands change anything."
  - "The MySQL check prints a header line as well, so the -N flag is what leaves you with the row alone, and awk with a tab separator picks the four fields out of it."
  - "The assignment form of the SQLite pragma prints the new value, so take the last line of its output when you read the value back."
checks:
  - name: the locking clause costs the plan its boundary
    run: cd /home/learner/lab/pw-lab/three && test -s lock.txt && cat lock.txt
    expect: |
      without the clause 1 and with it 0
  - name: only one of the three writing statements divides its query
    run: cd /home/learner/lab/pw-lab/three && test -s write.txt && cat write.txt
    expect: |
      update 0
      create table as 1
      insert select 0
  - name: where the subquery has to be evaluated is what matters
    run: cd /home/learner/lab/pw-lab/three && test -s subquery.txt && cat subquery.txt
    expect: |
      correlated 0 and uncorrelated 1
  - name: the other engines answer their one question
    run: cd /home/learner/lab/pw-lab/three && test -s engines.txt && cat engines.txt
    expect: |
      learner.zw_m check status OK
      threads 0 then 4
solution: |
  cd /home/learner/lab/pw-lab/three
  rm -f lock.txt write.txt subquery.txt engines.txt
  A=$(psql -tAq -c "explain (costs off) select * from zw_c where note = 'row 1'" | grep -c "Gather")
  B=$(psql -tAq -c "explain (costs off) select * from zw_c where note = 'row 1' for update" | grep -c "Gather")
  echo "without the clause $A and with it $B" > lock.txt
  U=$(psql -tAq -c "explain (costs off) update zw_c set note = note where amount < 900" | grep -c "Gather")
  C=$(psql -tAq -c "explain (costs off) create table zw_new as select count(*) from zw_c" | grep -c "Gather")
  I=$(psql -tAq -c "explain (costs off) insert into zw_d select g, 'x' from generate_series(2000000, 2000005) g" | grep -c "Gather")
  printf 'update %s\ncreate table as %s\ninsert select %s\n' "$U" "$C" "$I" > write.txt
  P=$(psql -tAq -c "explain (costs off) select count(*) from zw_c a where a.note = (select b.tag from zw_d b where b.id = a.amount)" | grep -c "Gather")
  Q=$(psql -tAq -c "explain (costs off) select count(*) from zw_c where note > (select max(tag) from zw_d)" | grep -c "Gather")
  echo "correlated $P and uncorrelated $Q" > subquery.txt
  mysql learner -N -B --raw -e "check table zw_m" | awk -F'\t' '{print $1 " " $2 " " $3 " " $4}' > engines.txt
  D=$(sqlite3 zw.db "pragma threads")
  F=$(sqlite3 zw.db "pragma threads = 4; pragma threads" | tail -1)
  echo "threads $D then $F" >> engines.txt
```
