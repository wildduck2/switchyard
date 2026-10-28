---
id: the-worker-settings
title: "The worker settings"
summary: "The seven settings that decide how many processes a query gets, where each of them applies, and the four places you can put a number so that one table, one query, one role or the whole server is affected."
minutes: 55
objectives:
  - Say which of the seven settings is a request, which is a cap and which is a pool
  - Work out the number of workers the planner will ask for from the size of the relation
  - Set a table's own worker count and override the formula in either direction
  - Read Workers Planned against Workers Launched and name the setting that explains the gap
  - Put a setting in a session, a role, a database or the server's configuration file
---

The previous two lessons read parallel plans. This one changes them. There are seven settings, and almost all of the confusion about them comes from the fact that they do different kinds of job. One is a pool the whole server shares. One is parallel query's share of that pool. One is a ceiling on a single `Gather`. Two are floors a relation has to clear before it is considered at all. One is a separate allowance for maintenance. And one decides whether the leader scans.

The tables are three sizes of the same shape, so the size of a relation is the only thing that differs between them.

```console runnable
$ psql -c "select relname, pg_relation_size(oid) / 8192 as pages, pg_size_pretty(pg_relation_size(oid)) as size from pg_class where relname in ('ws_a','ws_b','ws_c','ws_c_amount') order by 2"
   relname   | pages |  size   
-------------+-------+---------
 ws_c_amount |   338 | 2704 kB
 ws_a        |  1143 | 9144 kB
 ws_b        |  3429 | 27 MB
 ws_c        | 10286 | 80 MB
(4 rows)
```

Each row is a wide one, a bigint and an int and a hundred and eighty characters of text, so about thirty-six rows share a page. `ws_a` is just over the eight megabytes that matter in a moment, `ws_b` is three times that, and `ws_c` is three times again. The index on `ws_c` is small, three hundred and thirty-eight pages, and it will have its own say later.

## The seven settings

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('max_worker_processes','max_parallel_workers','max_parallel_workers_per_gather','max_parallel_maintenance_workers','min_parallel_table_scan_size','min_parallel_index_scan_size','parallel_leader_participation') order by name"
               name               | setting | unit |  context   
----------------------------------+---------+------+------------
 max_parallel_maintenance_workers | 2       |      | user
 max_parallel_workers             | 8       |      | user
 max_parallel_workers_per_gather  | 2       |      | user
 max_worker_processes             | 8       |      | postmaster
 min_parallel_index_scan_size     | 64      | 8kB  | user
 min_parallel_table_scan_size     | 1024    | 8kB  | user
 parallel_leader_participation    | on      |      | user
(7 rows)
```

Four things to read out of that table. The `unit` column says that the two `min_parallel` settings are counted in pages of eight kilobytes, so the default `1024` is eight megabytes and `64` is half a megabyte. The `context` column says that six of the seven are `user`, which means any session can change them for itself with `set`, in the way the module on [[configuration]] describes for every setting, and that `max_worker_processes` is `postmaster`, which means it can only change when the server starts. The `setting` column is this server's values, which are the defaults. And the two names that look alike are the ones that do the most different jobs, `max_parallel_workers` being a pool and `max_parallel_workers_per_gather` being a ceiling on one node.

## The ceiling on one Gather

The default ceiling is two, and the plan asks for two.

```console runnable
$ psql -c "explain (costs off) select count(note) from ws_c"
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ws_c
(5 rows)
```

That number came from the ceiling and not from the table, which the next plan shows by raising the ceiling and getting a different answer.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(note) from ws_c"
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 3
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ws_c
(5 rows)
```

Three, from a table the planner would happily have given more to. With the ceiling at one, the same query asks for one.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 1" -c "explain (costs off) select count(note) from ws_c"
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 1
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ws_c
(5 rows)
```

And with the ceiling at zero there is no `Gather` in the plan at all, which is the quickest way to ask what a query costs without parallelism.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(note) from ws_c"
SET
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on ws_c
(2 rows)
```

`max_parallel_workers_per_gather` is the setting to reach for when you want one query, or one session, to use more or fewer processes. It is a cap and not a request, which the next section is about.

## The number the planner works out

Under the cap, the number comes from the size of the relation the scan reads. The rule is one worker when the relation reaches `min_parallel_table_scan_size`, and one more every time it is three times larger than the previous step. With the default floor of a thousand and twenty-four pages the steps are at 1024, 3072, 9216 and 27648 pages, and the three tables were built to sit just above the first three of those.

```console runnable
$ for T in ws_a ws_b ws_c; do echo -n "$T asks for "; psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "set parallel_setup_cost = 0" -c "explain (costs off) select count(note) from $T" | grep "Workers Planned" | sed 's/^ *Workers Planned: //'; done
ws_a asks for 1
ws_b asks for 2
ws_c asks for 3
```

One, two, three, for eight, twenty-seven and eighty megabytes. The tripling is deliberate, and it is the reason doubling a table does not double its workers.

That loop had to set `parallel_setup_cost` to zero to get those answers, because the formula is not the first gate. The planner costs the parallel plan against the serial one first, and on the two smaller tables the parallel plan loses.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(note) from ws_b"
SET
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on ws_b
(2 rows)
```

Twenty-seven megabytes, three thousand four hundred and twenty-nine pages, and a plain `Aggregate` over a plain `Seq Scan`. The size formula had an answer for `ws_b`, two workers, and the costing threw it away. That is the order to hold on to. The cost decides whether there is a `Gather` at all, and the formula decides how many workers it asks for. The costs are the subject of the next lesson.

## The floor the size is measured against

`min_parallel_table_scan_size` is both the floor a table has to clear and the base the tripling counts from, so lowering it reaches further up the ladder on the same table.

```console runnable
$ for M in 1024 341 114 38 13; do echo -n "min_parallel_table_scan_size $M pages: "; psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "set min_parallel_table_scan_size = $M" -c "explain (costs off) select count(note) from ws_c" | grep "Workers Planned" | sed 's/^ *Workers Planned: //'; done
min_parallel_table_scan_size 1024 pages: 3
min_parallel_table_scan_size 341 pages: 4
min_parallel_table_scan_size 114 pages: 5
min_parallel_table_scan_size 38 pages: 6
min_parallel_table_scan_size 13 pages: 7
```

The same eighty-megabyte table asks for three, four, five, six and seven workers as the floor drops to a third of itself each time. The arithmetic is the same arithmetic; only the starting point moved. Raise the floor above the table instead and there is no parallel plan at all, whatever the ceiling says.

```console runnable
$ psql -c "set min_parallel_table_scan_size = 1000000" -c "explain (costs off) select count(note) from ws_c"
SET
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on ws_c
(2 rows)
```

This is the setting to raise if you have a server where parallel plans appear on tables you consider small. It is in pages, and `set min_parallel_table_scan_size = '64MB'` is accepted as well, which is the form worth writing in a configuration file.

## An index has its own floor

A plan whose scan reads an index is sized against the index, not the table, and against the other floor.

```console runnable
$ for M in 64 8; do echo -n "min_parallel_index_scan_size $M pages: "; psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "set min_parallel_index_scan_size = $M" -c "explain (costs off) select count(*) from ws_c" | grep "Workers Planned" | sed 's/^ *Workers Planned: //'; done
min_parallel_index_scan_size 64 pages: 2
min_parallel_index_scan_size 8 pages: 4
```

The query is `count(*)`, which the planner answers with an index-only scan over the three-hundred-and-thirty-eight-page index on `amount` rather than a scan of the eighty-megabyte table. With `min_parallel_index_scan_size` at its default of sixty-four pages the plan asks for two workers, and with the floor at eight pages the same plan asks for four. Neither number has anything to do with the size of the table. This is worth knowing because it is a common surprise, two plans over the same table asking for different numbers of workers, and the explanation is that one of them is measuring an index, which is a size the module on [[indexes]] showed how to read.

## The number the table carries

A table can carry the answer itself, in a storage parameter, and the planner then skips the formula.

```console runnable
$ psql -c "alter table ws_c set (parallel_workers = 5)" -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(note) from ws_c"
ALTER TABLE
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 5
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ws_c
(5 rows)
```

Five, from a table the formula would have given three. The parameter replaces the arithmetic, and it is still under the ceiling, which the next plan shows by lowering the ceiling and leaving the parameter alone.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 2" -c "explain (costs off) select count(note) from ws_c"
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 2
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ws_c
(5 rows)
```

Two. The order is always the same, the parameter or the formula produces a number and the ceiling cuts it down. The parameter applies to the relation and not to the kind of scan, so the index-only scan gets it too.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(*) from ws_c"
SET
                              QUERY PLAN                              
----------------------------------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 5
         ->  Partial Aggregate
               ->  Parallel Index Only Scan using ws_c_amount on ws_c
(5 rows)
```

Five workers over an index that would have asked for two on its own. The parameter works downwards as well, which is how you stop one large table from taking processes you want elsewhere.

```console runnable
$ psql -c "alter table ws_c set (parallel_workers = 1)" -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(note) from ws_c"
ALTER TABLE
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 1
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ws_c
(5 rows)
```

One worker on an eighty-megabyte table. And zero turns parallelism off for that table completely, in every session, without touching any setting.

```console runnable
$ psql -c "alter table ws_c set (parallel_workers = 0)" -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(note) from ws_c"
ALTER TABLE
SET
       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on ws_c
(2 rows)
```

That is the most useful form of all of this. A table that is large but is only ever read by queries that return many rows, where the transfer through the `Gather` costs more than the division saves, can be marked once and forgotten. The parameter lives in `reloptions` with the others, and `reset` removes it.

```console runnable
$ psql -c "select relname, reloptions from pg_class where relname = 'ws_c'" -c "alter table ws_c reset (parallel_workers)" -c "select relname, reloptions from pg_class where relname = 'ws_c'"
 relname |                 reloptions                  
---------+---------------------------------------------
 ws_c    | {autovacuum_enabled=off,parallel_workers=0}
(1 row)

ALTER TABLE
 relname |        reloptions        
---------+--------------------------
 ws_c    | {autovacuum_enabled=off}
(1 row)
```

## The pool at execution time

Everything so far was planning. The number on the `Gather` is a request, and what is actually started depends on what the pool has left when the query runs. `max_parallel_workers` is parallel query's share of that pool, and it is settable per session, which makes it easy to see.

```console runnable
$ psql -c "set max_parallel_workers = 1" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(note) from ws_c"
SET
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=2.00 loops=1)
         Workers Planned: 2
         Workers Launched: 1
         ->  Partial Aggregate (actual rows=1.00 loops=2)
               ->  Parallel Seq Scan on ws_c (actual rows=180000.00 loops=2)
(6 rows)
```

`Workers Planned: 2` and `Workers Launched: 1`, from a pool of one. The plan did not change; the execution did. The loop count on the two lower nodes is two, the one worker plus the leader, and each of them counted a hundred and eighty thousand rows. With the pool at zero nothing starts at all.

```console runnable
$ psql -c "set max_parallel_workers = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(note) from ws_c"
SET
                                 QUERY PLAN                                  
-----------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=1.00 loops=1)
         Workers Planned: 2
         Workers Launched: 0
         ->  Partial Aggregate (actual rows=1.00 loops=1)
               ->  Parallel Seq Scan on ws_c (actual rows=360000.00 loops=1)
(6 rows)
```

`Workers Launched: 0`, one loop, and all three hundred and sixty thousand rows counted by the leader. The query ran and gave the right answer. This is the pair of numbers to look at first when a parallel plan is slower than you expected, because a plan whose launched number is habitually below its planned number is a server whose pool is too small for the number of parallel queries arriving at it.

## Per Gather means per Gather

The ceiling is on a node, not on a statement, so a query with two `Gather` nodes in it can ask for twice the ceiling.

```console runnable
$ psql -c "explain (costs off) select (select count(note) from ws_c) + (select count(note) from ws_c where amount < 500)"
                         QUERY PLAN                         
------------------------------------------------------------
 Result
   InitPlan 1
     ->  Finalize Aggregate
           ->  Gather
                 Workers Planned: 2
                 ->  Partial Aggregate
                       ->  Parallel Seq Scan on ws_c
   InitPlan 2
     ->  Finalize Aggregate
           ->  Gather
                 Workers Planned: 2
                 ->  Partial Aggregate
                       ->  Parallel Seq Scan on ws_c ws_c_1
                             Filter: (amount < 500)
(14 rows)
```

Two subqueries, two `InitPlan` nodes, two `Gather` nodes, two workers each. The statement asked for four. With the pool set to two, the two boundaries do not get the same answer.

```console runnable
$ psql -c "set max_parallel_workers = 2" -c "explain (analyze, costs off, timing off, summary off, buffers off) select (select count(note) from ws_c) + (select count(note) from ws_c where amount < 500)"
SET
                                         QUERY PLAN                                         
--------------------------------------------------------------------------------------------
 Result (actual rows=1.00 loops=1)
   InitPlan 1
     ->  Finalize Aggregate (actual rows=1.00 loops=1)
           ->  Gather (actual rows=3.00 loops=1)
                 Workers Planned: 2
                 Workers Launched: 2
                 ->  Partial Aggregate (actual rows=1.00 loops=3)
                       ->  Parallel Seq Scan on ws_c (actual rows=120000.00 loops=3)
   InitPlan 2
     ->  Finalize Aggregate (actual rows=1.00 loops=1)
           ->  Gather (actual rows=1.00 loops=1)
                 Workers Planned: 2
                 Workers Launched: 0
                 ->  Partial Aggregate (actual rows=1.00 loops=1)
                       ->  Parallel Seq Scan on ws_c ws_c_1 (actual rows=180000.00 loops=1)
                             Filter: (amount < 500)
                             Rows Removed by Filter: 180000
(17 rows)
```

The first `Gather` launched its two workers; the second launched none. `InitPlan` nodes are evaluated in order, so the first one took the whole pool, and by the time the second ran the pool was empty. The second one counted a hundred and eighty thousand rows in the leader and threw away the other hundred and eighty thousand with its filter, and the query returned the right answer either way. This is what a shared pool looks like from inside one statement, and it is the same thing that happens between statements when several reports run at once.

## The hard ceiling and who else holds a slot

`max_parallel_workers` can be set as high as you like in a session, but `max_worker_processes` is the real pool and needs a restart, so a request above it cannot be met.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 12" -c "set min_parallel_table_scan_size = 4" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(note) from ws_c"
SET
SET
                                 QUERY PLAN                                 
----------------------------------------------------------------------------
 Finalize Aggregate (actual rows=1.00 loops=1)
   ->  Gather (actual rows=8.00 loops=1)
         Workers Planned: 8
         Workers Launched: 7
         ->  Partial Aggregate (actual rows=1.00 loops=8)
               ->  Parallel Seq Scan on ws_c (actual rows=45000.00 loops=8)
(6 rows)
```

Eight planned, seven launched. The planner clamped its own request to `max_parallel_workers`, which is eight here, and the executor could only find seven slots. The missing one is not a mystery.

```console runnable
$ psql -c "select backend_type, count(*) from pg_stat_activity group by 1 order by 1"
         backend_type         | count 
------------------------------+-------
 autovacuum launcher          |     1
 background writer            |     1
 checkpointer                 |     1
 client backend               |     1
 io worker                    |     3
 logical replication launcher |     1
 walwriter                    |     1
(7 rows)
```

The `logical replication launcher` is a background worker the server starts for itself, and it holds one of the eight slots whether or not anything is being replicated. That is the thing to remember about `max_worker_processes`. It is not parallel query's number. It is shared with logical replication, with extensions that register background workers, and with parallel maintenance, and parallel query gets whatever is left.

## The leader's share is not part of the request

`parallel_leader_participation` decides whether the leader runs the nodes below the boundary as well as collecting from them. It does not change the number requested.

```console runnable
$ psql -c "set max_parallel_workers_per_gather = 8" -c "set parallel_leader_participation = off" -c "explain (costs off) select count(note) from ws_c"
SET
SET
                 QUERY PLAN                  
---------------------------------------------
 Finalize Aggregate
   ->  Gather
         Workers Planned: 3
         ->  Partial Aggregate
               ->  Parallel Seq Scan on ws_c
(5 rows)
```

Three workers either way. What the setting changes is the loop count at execution, three processes with it on and two with it off, which the first lesson of this module showed. It belongs in this list because it is one of the seven, and because turning it off is how you compare per-worker lines without the leader's share in the averages, not a way of getting more processes.

## The maintenance allowance

Index builds and vacuum have their own allowance, which is why a `CREATE INDEX` can use processes a query may not.

```console runnable
$ psql -tAq -c "show max_parallel_maintenance_workers"
2
```

Two by default. These workers are the same kind of process as a query's workers, and they come out of the same `max_parallel_workers`, which a background index build makes visible.

```console runnable
$ ( psql -q -c "set max_parallel_maintenance_workers = 2" -c "create index ws_c_note on ws_c (note)" > /dev/null 2>&1 & ) ; psql -tAq -c "select 'a parallel worker was seen: ' || case when max(c) > 0 then 'yes' else 'no' end from (select (select count(*) from pg_stat_activity where backend_type = 'parallel worker') as c from generate_series(1, 60) g, lateral pg_sleep(0.05)) s"  ; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do N=$(psql -tAq -c "select count(*) from pg_class where relname = 'ws_c_note'"); if [ "$N" = "1" ]; then break; fi; sleep 1; done ; psql -q -c "drop index ws_c_note"
a parallel worker was seen: yes
```

The build was started in the background, and a sampling query watched `pg_stat_activity` for three seconds and saw at least one backend whose type is `parallel worker`. With the pool closed in the building session, nothing appears.

```console runnable
$ ( psql -q -c "set max_parallel_workers = 0" -c "set max_parallel_maintenance_workers = 2" -c "create index ws_c_note on ws_c (note)" > /dev/null 2>&1 & ) ; psql -tAq -c "select 'a parallel worker was seen: ' || case when max(c) > 0 then 'yes' else 'no' end from (select (select count(*) from pg_stat_activity where backend_type = 'parallel worker') as c from generate_series(1, 60) g, lateral pg_sleep(0.05)) s"  ; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do N=$(psql -tAq -c "select count(*) from pg_class where relname = 'ws_c_note'"); if [ "$N" = "1" ]; then break; fi; sleep 1; done ; psql -q -c "drop index ws_c_note"
a parallel worker was seen: no
```

So `max_parallel_maintenance_workers` is an allowance within the pool and not a second pool. A server where queries have eaten `max_parallel_workers` is a server where the next index build is single-threaded.

## Vacuum's own workers

Vacuum divides index cleanup rather than table scanning, which is the phase the module on [[mvcc-and-vacuum]] called the second pass, so a table needs several indexes before there is anything to divide. `ws_c` has three, and `VACUUM VERBOSE` says what it launched.

```console runnable
$ psql -q -c "delete from ws_c where id % 50 = 1" ; psql -c "vacuum (verbose, parallel 2) ws_c" 2>&1 | grep "parallel vacuum workers"
INFO:  launched 2 parallel vacuum workers for index vacuuming (planned: 2)
```

Two workers, planned and launched, for index vacuuming. Set the maintenance allowance to zero and there is nothing to launch.

```console runnable
$ psql -q -c "delete from ws_c where id % 50 = 2" ; psql -c "set max_parallel_maintenance_workers = 0" -c "vacuum (verbose, parallel 2) ws_c" 2>&1 | grep -c "parallel vacuum workers"
0
```

No such line at all, which is what the count of zero means. The `PARALLEL` option takes a number too, and zero means the same thing.

```console runnable
$ psql -q -c "delete from ws_c where id % 50 = 3" ; psql -c "vacuum (verbose, parallel 0) ws_c" 2>&1 | grep -c "parallel vacuum workers"
0
```

And leaving the option out does not mean serial, which is the part people get wrong.

```console runnable
$ psql -q -c "delete from ws_c where id % 50 = 4" ; psql -c "vacuum (verbose) ws_c" 2>&1 | grep "parallel vacuum workers"
INFO:  launched 2 parallel vacuum workers for index vacuuming (planned: 2)
```

A plain `VACUUM VERBOSE` launched two workers, because the option is a cap on the allowance rather than the thing that switches the feature on. `vacuum (parallel 0)` is how you ask for a serial vacuum, and `max_parallel_maintenance_workers = 0` is how you ask for every vacuum in the session to be serial.

## Where to put the number

A `set` lasts for the session, which is useful for one report and useless for a server. There are three other places, and they stack.

```console runnable
$ psql -q -c "alter role learner set max_parallel_workers_per_gather = 0" ; psql -c "show max_parallel_workers_per_gather" -c "explain (costs off) select count(note) from ws_c"
 max_parallel_workers_per_gather 
---------------------------------
 0
(1 row)

       QUERY PLAN       
------------------------
 Aggregate
   ->  Seq Scan on ws_c
(2 rows)
```

`alter role` writes the setting into the catalog, and every new session that role opens starts with it. The `show` and the plan above came from a new `psql`, which is why they already have the new value. The session that ran the `alter role` kept the old one, because a role setting is applied at connection time.

```console runnable
$ psql -c "select case when setdatabase = 0 then 'all databases' else setdatabase::regclass::text end as database, coalesce(r.rolname, 'all roles') as role, array_to_string(s.setconfig, ',') as settings from pg_db_role_setting s left join pg_roles r on r.oid = s.setrole"
   database    |  role   |             settings              
---------------+---------+-----------------------------------
 all databases | learner | max_parallel_workers_per_gather=0
(1 row)
```

`pg_db_role_setting` is the catalog, with one row per combination. `all databases` here means the row came from `alter role` with no `in database` clause. The same statement can be narrower, `alter role learner in database learner set ...`, and `alter database` sets it for every role connecting to one database.

```console runnable
$ psql -q -c "alter role learner reset max_parallel_workers_per_gather" -c "alter database learner set max_parallel_workers_per_gather = 4" ; psql -c "show max_parallel_workers_per_gather" ; psql -q -c "alter database learner reset max_parallel_workers_per_gather" ; psql -tAq -c "select count(*) || ' rows left in pg_db_role_setting' from pg_db_role_setting"
 max_parallel_workers_per_gather 
---------------------------------
 4
(1 row)

0 rows left in pg_db_role_setting
```

Four for the next session, and then reset, with the row gone from the catalog. These two are the right place for a setting that belongs to a workload rather than to a server, the reporting role gets a larger ceiling and the application role keeps the default.

For the server, `alter system` writes the value into a file the server reads.

```console runnable
$ psql -q -c "alter system set max_parallel_workers_per_gather = 3" -c "select pg_reload_conf()" > /dev/null ; psql -c "select name, setting, source from pg_settings where name = 'max_parallel_workers_per_gather'" ; sudo grep max_parallel /var/lib/postgresql/18/main/postgresql.auto.conf
              name               | setting |       source       
---------------------------------+---------+--------------------
 max_parallel_workers_per_gather | 3       | configuration file
(1 row)

max_parallel_workers_per_gather = '3'
```

`source` says `configuration file` rather than `default`, and the file is `postgresql.auto.conf` in the data directory, which `alter system` owns and which you should not edit by hand. A reload was enough because this setting's context is `user`. Resetting it is the same statement with `reset`, and another reload.

```console runnable
$ psql -q -c "alter system reset max_parallel_workers_per_gather" -c "select pg_reload_conf()" > /dev/null ; psql -c "show max_parallel_workers_per_gather"
 max_parallel_workers_per_gather 
---------------------------------
 2
(1 row)
```

Back to two. The one setting that cannot be done this way is the pool itself.

```console runnable
$ psql -q -c "alter system set max_worker_processes = 12" -c "select pg_reload_conf()" > /dev/null ; psql -c "select name, setting, source, pending_restart from pg_settings where name = 'max_worker_processes'" ; psql -q -c "alter system reset max_worker_processes" -c "select pg_reload_conf()" > /dev/null ; psql -c "select name, setting, source, pending_restart from pg_settings where name = 'max_worker_processes'"
         name         | setting | source  | pending_restart 
----------------------+---------+---------+-----------------
 max_worker_processes | 8       | default | t
(1 row)

         name         | setting | source  | pending_restart 
----------------------+---------+---------+-----------------
 max_worker_processes | 8       | default | t
(1 row)
```

The value is still eight after the reload, because `max_worker_processes` has the `postmaster` context, and `pending_restart` is `t` to say that the file and the running server now disagree. Resetting it does not clear the flag, which stays until the server restarts. So raising the pool is a restart, and it is worth getting right at the same time as `max_connections`, since both are about how many processes the server may have, which is the arithmetic the module on [[the-server]] starts from.

## MySQL

MySQL has two settings and no plan-level control at all, which is the shape of the difference the module on [[other-engines]] draws in general.

```console runnable
$ mysql learner -e "show variables like 'innodb_parallel_read_threads'; show variables like 'innodb_ddl_threads'; select @@global.innodb_parallel_read_threads as global_value, @@session.innodb_parallel_read_threads as session_value"
Variable_name	Value
innodb_parallel_read_threads	4
Variable_name	Value
innodb_ddl_threads	4
global_value	session_value
4	4
```

`innodb_parallel_read_threads` is how many threads InnoDB may use to read a clustered index, and `innodb_ddl_threads` is how many it may use to build an index. Both have a global value and a session value, which is the whole of the per-query control, and the session value is what you set before a statement you care about.

```console runnable
$ mysql learner -e "set session innodb_parallel_read_threads = 1; select count(*) as rows_with_one_thread from ws_m; set session innodb_parallel_read_threads = 4; select count(*) as rows_with_four_threads from ws_m"
rows_with_one_thread
200000
rows_with_four_threads
200000
```

One thread and four threads, and the same two hundred thousand rows. The setting changes how the work is divided and not what the answer is, and nothing in the output says which it did. There is no `Workers Planned`, no `Workers Launched`, no `pg_db_role_setting` and no `alter system` here, so what you have is two numbers in the configuration file and the session, and no feedback.

## SQLite

SQLite has one setting, and it is per connection.

```console runnable
$ sqlite3 ws.db "pragma threads" ; sqlite3 ws.db "pragma threads = 4; pragma threads" ; sqlite3 ws.db "pragma threads = 100; pragma threads"
0
4
4
8
8
```

`pragma threads` reads zero, which is the default and means the sorter uses no helper threads. Setting it to four prints the new value and reading it back confirms it. Setting it to a hundred prints eight, because the library was built with a limit of eight and clamps the request rather than refusing it. The clamp is the interesting part, since it is the only one of the three engines that tells you it gave you less than you asked for.

```console runnable
$ sqlite3 ws.db "pragma threads = 4; explain query plan select v, count(*) from t group by v order by count(*) desc"
4
QUERY PLAN
|--SCAN t
|--USE TEMP B-TREE FOR GROUP BY
`--USE TEMP B-TREE FOR ORDER BY
```

And the plan of a query that sorts twice says nothing about threads either way, because the pragma affects what the sorter does inside the one thread that called the step function, not the shape of the program.

## What to remember

- `max_parallel_workers_per_gather` is a ceiling on one `Gather` node, settable per session, and zero on it means no parallel plan.
- Under the ceiling the planner works the number out from the size of the relation, one worker at `min_parallel_table_scan_size` and one more per tripling, but only after the parallel plan has beaten the serial one on cost.
- An index scan is sized against the index and `min_parallel_index_scan_size`, so two plans over the same table can ask for different numbers.
- A table's `parallel_workers` storage parameter replaces the formula in either direction, and zero on it turns parallelism off for that table everywhere.
- `Workers Planned` is a request and `Workers Launched` is what the pool gave, with `max_parallel_workers` being parallel query's share and `max_worker_processes` being the whole pool, shared with logical replication whose launcher already holds one slot.
- The ceiling is per node, so a statement with two `Gather` nodes asks for twice as much, and the first one to execute takes what it needs.
- `max_parallel_maintenance_workers` is a separate allowance inside the same pool for index builds and vacuum, and a plain `VACUUM` already uses it.
- A setting can live in a session, a role, a database or `postgresql.auto.conf` through `alter system`, and only `max_worker_processes` needs a restart.
- MySQL has `innodb_parallel_read_threads` and `innodb_ddl_threads` with global and session values and no plan feedback, and SQLite has a per-connection `pragma threads` that clamps at the compiled limit.

```quiz
id: ws-q1
question: A plan over an eighty-megabyte table says Workers Planned 2. Where did the number two come from?
options:
  - text: From max_parallel_workers_per_gather, whose default is two and which caps whatever the formula produced
    correct: true
  - text: From the size of the table, one worker for every forty megabytes
    why: The size formula is a tripling, not a division, and on this table it produced three. The cap cut it to two.
  - text: From max_parallel_workers, which is parallel query's share of the pool
    why: That one is eight here, and it is applied when the query runs rather than when it is planned.
  - text: From the number of processors the machine has
    why: PostgreSQL never looks at the processor count for this. Every number in the calculation is a setting or a page count.
explain: The planner works out a number from the size of the relation and then clamps it to max_parallel_workers_per_gather, which is two by default.
```

```quiz
id: ws-q2
question: A table is trebled in size. What happens to the number of workers the planner asks for?
options:
  - text: It goes up by one, because the formula adds a worker for every tripling above the floor
    correct: true
  - text: It trebles, because the work trebled
    why: That would make a large table ask for hundreds. The growth is deliberately logarithmic.
  - text: It doubles, because the planner rounds the growth to a power of two
    why: There is no power of two in this calculation. The step is a factor of three.
  - text: It stays the same, because the number comes from the ceiling and not from the size
    why: The ceiling only applies once the formula has produced a number larger than it.
explain: One worker at min_parallel_table_scan_size, then one more at three times that, nine times that, twenty-seven times that, and so on.
```

```quiz
id: ws-q3
question: Two queries over the same table ask for different numbers of workers, two and four, with no setting changed between them. What is the most likely explanation?
options:
  - text: One of them is planned as an index scan, so it was sized against the index and min_parallel_index_scan_size
    correct: true
  - text: One of them was planned while the table was being vacuumed
    why: Vacuum does not change the page count the planner uses, and the number would not stay different afterwards.
  - text: The second one ran when the pool had more workers free
    why: The pool affects Workers Launched at execution. Workers Planned is decided before the query runs.
  - text: One of them is an aggregate and aggregates get more workers
    why: The kind of aggregate decides whether there can be a parallel plan, never how many processes it asks for.
explain: The worker count is computed from the relation the scan actually reads, so an index scan is sized against the index pages and the other floor.
```

```quiz
id: ws-q4
question: What does setting a table's parallel_workers storage parameter to zero do?
options:
  - text: It stops every query over that table from getting a parallel plan, in every session, until the parameter is reset
    correct: true
  - text: It tells the planner to use the formula, which is what zero means
    why: Resetting the parameter returns the table to the formula. Zero is a number, and it means no workers.
  - text: It stops parallel scans but leaves parallel joins and aggregates alone
    why: Without a worker there is no process to run any node below the boundary, so the whole plan is serial.
  - text: Nothing, because the parameter is only a hint
    why: It replaces the formula outright, which is why it is the one way to exempt a single table.
explain: The parameter replaces the size formula in either direction, and zero is the way to keep one table serial without changing any server setting.
```

```quiz
id: ws-q5
question: A plan says Workers Planned 2 and Workers Launched 0, and the query returns the right answer. What happened?
options:
  - text: The pool had nothing left to give, so the leader ran the whole plan on its own
    correct: true
  - text: The query hit an error in a worker and fell back to serial execution
    why: A failure in a worker fails the query. A launch of zero is not an error at all.
  - text: The planner changed its mind at execution time and chose a serial plan
    why: The plan is the parallel plan, with the partial and finalize nodes still in it. Only the worker count changed.
  - text: The table turned out to be smaller than min_parallel_table_scan_size
    why: That decision was made at planning time, and it would have left no Gather in the plan at all.
explain: Workers Planned is a request. If max_parallel_workers or max_worker_processes has nothing free, fewer start or none do, and the leader does the work.
```

```quiz
id: ws-q6
question: One statement contains two Gather nodes and max_parallel_workers_per_gather is two. How many workers can the statement ask for?
options:
  - text: Four, because the ceiling applies to each Gather node separately
    correct: true
  - text: Two, because the ceiling applies to the statement
    why: The setting is named per gather for a reason. Each boundary node asks for its own workers.
  - text: Two, because the second Gather reuses the first one's workers
    why: Workers belong to the node that started them and are shut down when it finishes.
  - text: Eight, because the ceiling is multiplied by the number of relations scanned
    why: Nothing in the calculation counts relations. Each Gather asks for at most the ceiling.
explain: The ceiling is on a node. A statement with several boundary nodes can request several times the ceiling, which is one way a single query takes more of the pool than you expect.
```

```quiz
id: ws-q7
question: max_worker_processes is eight and a plan asks for eight workers. Seven are launched. Why?
options:
  - text: One of the eight slots is held by a background worker the server started for itself
    correct: true
  - text: The leader counts as one of the eight
    why: The leader is an ordinary client backend and is not a background worker at all.
  - text: PostgreSQL always keeps one slot in reserve for maintenance
    why: There is no reserve. Maintenance competes for the same slots as everything else.
  - text: The eighth worker failed to start and the query continued without it
    why: Nothing failed. The slot was already occupied before the query was planned.
explain: The logical replication launcher is a background worker in that pool whether or not replication is configured, which is why a request for the whole pool comes back one short.
```

```quiz
id: ws-q8
question: What is max_parallel_maintenance_workers an allowance within?
options:
  - text: max_parallel_workers, the same pool a query's workers come from
    correct: true
  - text: A pool of its own, so maintenance can never be starved by queries
    why: With max_parallel_workers set to zero in the session, an index build gets no workers at all.
  - text: autovacuum_max_workers, since the setting is about maintenance
    why: That number is how many autovacuum workers may run, which is a different kind of process.
  - text: maintenance_work_mem, which is the memory one build may use
    why: That setting is about memory, not processes. Both matter to a build, for different reasons.
explain: Index builds and vacuum take their processes from the same max_parallel_workers, so a server whose queries have taken the pool builds indexes single-threaded.
```

```quiz
id: ws-q9
question: You want a reporting role to use four workers per Gather while everything else keeps the default. Where does the setting go?
options:
  - text: In alter role, which writes it into pg_db_role_setting and applies at connection time
    correct: true
  - text: In alter system, which is the only place a setting can be made to persist
    why: That sets it for the whole server, which is the opposite of what was asked for.
  - text: In a set at the top of every report, which is the only reliable way
    why: It works, but it has to be remembered in every session. The role setting is applied without anyone remembering it.
  - text: In the table's parallel_workers parameter, since the reports read the same tables
    why: That number applies to every role reading the table, so the application would get it too.
explain: A role setting applies to new sessions of that role and leaves everyone else on the default, which is why it is the right place for a per-workload number.
```

```mistakes
- claim: max_parallel_workers is the number of workers a query gets.
  reality: It is the pool parallel query may use across all queries. The number one query asks for is max_parallel_workers_per_gather.
- claim: Doubling a table's size doubles the workers its scans get.
  reality: The formula adds a worker per tripling, so doubling a table usually changes nothing.
- claim: A table above min_parallel_table_scan_size always gets a parallel plan.
  reality: The cost comparison comes first. A twenty-seven-megabyte table here is over the floor and still plans serially.
- claim: Two plans over the same table must ask for the same number of workers.
  reality: A scan is sized against the relation it reads, so an index scan uses the index pages and min_parallel_index_scan_size.
- claim: Setting parallel_workers on a table is a hint the planner may ignore.
  reality: It replaces the formula outright, upwards or downwards, and zero means no parallel plan for that table at all.
- claim: Workers Launched below Workers Planned means something went wrong.
  reality: It means the pool had less to give than the plan asked for. The query runs correctly with whatever started.
- claim: max_parallel_workers_per_gather caps what one statement may use.
  reality: It caps one Gather node. A statement with two of them can ask for twice as much.
- claim: Raising max_worker_processes takes effect after a reload.
  reality: Its context is postmaster. A reload leaves the running value alone and sets pending_restart.
- claim: A plain VACUUM is single-threaded unless you pass the PARALLEL option.
  reality: It already uses up to max_parallel_maintenance_workers for index cleanup. The option is a cap, and zero is how you ask for serial.
- claim: alter system is the only way to make a parallel setting persist.
  reality: alter role and alter database persist it in the catalog for a role or a database, which is usually what a mixed workload wants.
```
## Practice

```task
id: ws-the-ceiling-and-the-formula
title: "The ceiling and the formula"
goal: |
  A table `yw_a` of three hundred and sixty thousand wide rows is built for you, ten thousand two hundred and eighty-six pages with an index on `amount` of three hundred and thirty-eight pages.

  Find out where each of the numbers in a plan comes from. Every plan in this task is a count of the `note` column except where the index floor is being measured, which counts rows instead so that the plan reads the index. Write four files.

  1. `ceiling.txt` -- three lines of `a ceiling of N gives M`, for `max_parallel_workers_per_gather` set to 8, 1 and 0 in that order, with the word none in place of the number when the plan has no worker count in it.
  2. `ladder.txt` -- three lines of `a floor of N pages gives M`, for `min_parallel_table_scan_size` set to 1024, 341 and 114 pages with the ceiling at 8.
  3. `index.txt` -- two lines of `an index floor of N pages gives M`, for `min_parallel_index_scan_size` set to 64 and 8 pages with the ceiling at 8, taken from the plan of a plain count of rows.
  4. `table.txt` -- three lines, the worker count with the table's own `parallel_workers` set to five, then how many lines of the plan mention a gather with it set to zero, then the worker count again after the parameter is reset, all with the ceiling at 8.
folder: /home/learner/lab/yw-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yw_a cascade" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table yw_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yw_a select g, g % 1000, repeat('x', 180) from generate_series(1, 360000) g" -c "create index yw_a_amount on yw_a (amount)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yw_a" > /dev/null
hints:
  - "A setting passed with its own -c flag applies to the rest of that psql invocation, so the set and the explain belong to one command."
  - "The worker count is the number after Workers Planned, and a sed that strips the label and the leading spaces leaves the number alone."
  - "When a plan has no boundary node the grep finds nothing and the variable is empty, which is what the word none is for."
checks:
  - name: the ceiling decides the number
    run: cd /home/learner/lab/yw-lab/one && test -s ceiling.txt && cat ceiling.txt
    expect: |
      a ceiling of 8 gives 3
      a ceiling of 1 gives 1
      a ceiling of 0 gives none
  - name: and the floor decides where the tripling starts
    run: cd /home/learner/lab/yw-lab/one && test -s ladder.txt && cat ladder.txt
    expect: |
      a floor of 1024 pages gives 3
      a floor of 341 pages gives 4
      a floor of 114 pages gives 5
  - name: an index scan is measured against the index
    run: cd /home/learner/lab/yw-lab/one && test -s index.txt && cat index.txt
    expect: |
      an index floor of 64 pages gives 2
      an index floor of 8 pages gives 4
  - name: the table can carry the answer itself
    run: cd /home/learner/lab/yw-lab/one && test -s table.txt && cat table.txt
    expect: |
      the parameter at five gives 5
      the parameter at zero gives 0 gather nodes
      after the reset the formula gives 3
solution: |
  cd /home/learner/lab/yw-lab/one
  rm -f ceiling.txt ladder.txt index.txt table.txt
  for C in 8 1 0; do
    N=$(psql -tAq -c "set max_parallel_workers_per_gather = $C" -c "explain (costs off) select count(note) from yw_a" | grep "Workers Planned" | sed 's/^ *Workers Planned: //')
    if [ -z "$N" ]; then N=none; fi
    echo "a ceiling of $C gives $N"
  done > ceiling.txt
  for M in 1024 341 114; do
    N=$(psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "set min_parallel_table_scan_size = $M" -c "explain (costs off) select count(note) from yw_a" | grep "Workers Planned" | sed 's/^ *Workers Planned: //')
    echo "a floor of $M pages gives $N"
  done > ladder.txt
  for M in 64 8; do
    N=$(psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "set min_parallel_index_scan_size = $M" -c "explain (costs off) select count(*) from yw_a" | grep "Workers Planned" | sed 's/^ *Workers Planned: //')
    echo "an index floor of $M pages gives $N"
  done > index.txt
  psql -q -c "alter table yw_a set (parallel_workers = 5)"
  A=$(psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(note) from yw_a" | grep "Workers Planned" | sed 's/^ *Workers Planned: //')
  psql -q -c "alter table yw_a set (parallel_workers = 0)"
  B=$(psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(note) from yw_a" | grep -c "Gather")
  psql -q -c "alter table yw_a reset (parallel_workers)"
  C=$(psql -tAq -c "set max_parallel_workers_per_gather = 8" -c "explain (costs off) select count(note) from yw_a" | grep "Workers Planned" | sed 's/^ *Workers Planned: //')
  printf 'the parameter at five gives %s\nthe parameter at zero gives %s gather nodes\nafter the reset the formula gives %s\n' "$A" "$B" "$C" > table.txt
```

```task
id: ws-planned-against-launched
title: "Planned against launched"
goal: |
  A table `yw_b` of three hundred and sixty thousand wide rows is built for you, with an index on `amount`.

  The number on a plan is a request. Find out what the pool actually gives, in four situations. Write four files.

  1. `pool.txt` -- two lines of `a pool of N launched M`, with `max_parallel_workers` set to 1 and then 0, taken from an analyzed plan of a count of the `note` column.
  2. `twogathers.txt` -- two lines, `the first gather launched N` and `the second gather launched N`, from an analyzed plan of a statement that adds two counts of `yw_b` together, the second of them filtered to amounts under five hundred, with the pool at two and the ceiling at two.
  3. `hard.txt` -- the line `planned N launched N` from an analyzed plan with the ceiling at twelve and the table floor at four pages, which is a request the server cannot meet.
  4. `maint.txt` -- two lines, `with the pool open yes` or `no` and `with the pool closed yes` or `no`, deciding each by starting an index build on the `note` column in the background and watching `pg_stat_activity` for a backend whose type is parallel worker, once with the pool at its default and once with `max_parallel_workers` set to zero in the building session.
folder: /home/learner/lab/yw-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yw_b cascade" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table yw_b (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yw_b select g, g % 1000, repeat('x', 180) from generate_series(1, 360000) g" -c "create index yw_b_amount on yw_b (amount)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yw_b" > /dev/null
hints:
  - "Two Workers Launched lines come out of one plan in top to bottom order, so awk can label the first and the second."
  - "To watch for a worker without sleeping in the shell, select from generate_series with a lateral pg_sleep and take the maximum count the samples saw."
  - "An index built in the background is only visible in pg_class once it commits, which is the thing to wait for before dropping it."
checks:
  - name: the pool decides what starts
    run: cd /home/learner/lab/yw-lab/two && test -s pool.txt && cat pool.txt
    expect: |
      a pool of 1 launched 1
      a pool of 0 launched 0
  - name: the first boundary node takes what it needs
    run: cd /home/learner/lab/yw-lab/two && test -s twogathers.txt && cat twogathers.txt
    expect: |
      the first gather launched 2
      the second gather launched 0
  - name: a request above the pool comes back short
    run: cd /home/learner/lab/yw-lab/two && test -s hard.txt && cat hard.txt
    expect: |
      planned 8 launched 7
  - name: an index build draws on the same pool
    run: cd /home/learner/lab/yw-lab/two && test -s maint.txt && cat maint.txt
    expect: |
      with the pool open yes
      with the pool closed no
solution: |
  cd /home/learner/lab/yw-lab/two
  rm -f pool.txt twogathers.txt hard.txt maint.txt
  for P in 1 0; do
    L=$(psql -tAq -c "set max_parallel_workers = $P" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(note) from yw_b" | grep "Workers Launched" | sed 's/^ *Workers Launched: //')
    echo "a pool of $P launched $L"
  done > pool.txt
  psql -tAq -c "set max_parallel_workers = 2" -c "set max_parallel_workers_per_gather = 2" -c "explain (analyze, costs off, timing off, summary off, buffers off) select (select count(note) from yw_b) + (select count(note) from yw_b where amount < 500)" | grep "Workers Launched" | sed 's/^ *Workers Launched: //' | awk '{print (NR == 1 ? "the first gather launched " : "the second gather launched ") $0}' > twogathers.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 12" -c "set min_parallel_table_scan_size = 4" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(note) from yw_b" | grep -E "Workers (Planned|Launched)" | sed 's/^ *Workers Planned: /planned /; s/^ *Workers Launched: /launched /' | tr '\n' ' ' | sed 's/ $//' > hard.txt
  echo "" >> hard.txt
  ( psql -q -c "set max_parallel_maintenance_workers = 2" -c "create index yw_b_note on yw_b (note)" > /dev/null 2>&1 & )
  A=$(psql -tAq -c "select case when max(c) > 0 then 'yes' else 'no' end from (select (select count(*) from pg_stat_activity where backend_type = 'parallel worker') as c from generate_series(1, 60) g, lateral pg_sleep(0.05)) s")
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do N=$(psql -tAq -c "select count(*) from pg_class where relname = 'yw_b_note'"); if [ "$N" = "1" ]; then break; fi; sleep 1; done
  psql -q -c "drop index yw_b_note"
  ( psql -q -c "set max_parallel_workers = 0" -c "set max_parallel_maintenance_workers = 2" -c "create index yw_b_note on yw_b (note)" > /dev/null 2>&1 & )
  B=$(psql -tAq -c "select case when max(c) > 0 then 'yes' else 'no' end from (select (select count(*) from pg_stat_activity where backend_type = 'parallel worker') as c from generate_series(1, 60) g, lateral pg_sleep(0.05)) s")
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do N=$(psql -tAq -c "select count(*) from pg_class where relname = 'yw_b_note'"); if [ "$N" = "1" ]; then break; fi; sleep 1; done
  psql -q -c "drop index yw_b_note"
  printf 'with the pool open %s\nwith the pool closed %s\n' "$A" "$B" > maint.txt
```

```task
id: ws-where-the-number-lives
title: "Where the number lives"
goal: |
  A table `yw_c` with three indexes, a MySQL table `yw_m` and a SQLite database `yw.db` are built for you.

  A setting can live in a role, in the server's own configuration file, or in nothing at all. Put one in each place, read it back from a new session, and then undo it. Write four files.

  1. `role.txt` -- three lines, what a new session shows for `max_parallel_workers_per_gather` after the role is given a value of zero, what `pg_db_role_setting` holds for it as a comma separated list, and what a new session shows after the role setting is reset, in the sentences the checks expect.
  2. `system.txt` -- three lines, the `source` column `pg_settings` reports for the setting after `alter system` has set it to three and the configuration has been reloaded, the line the automatic configuration file in the data directory now holds, and the value a session sees after the setting has been reset and the configuration reloaded again.
  3. `vacuum.txt` -- two lines, what a verbose vacuum of `yw_c` with the `PARALLEL` option at two says it launched, and what it says with `max_parallel_maintenance_workers` set to zero, writing the words launched no parallel vacuum workers when the line is absent.
  4. `engines.txt` -- three lines, the two InnoDB thread variables as `name value`, and then `threads N then N then N` for the SQLite pragma read, set to four, and set to a hundred.
folder: /home/learner/lab/yw-lab/three
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yw_c cascade" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table yw_c (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into yw_c select g, g % 1000, repeat('x', 180) from generate_series(1, 360000) g" -c "create index yw_c_amount on yw_c (amount)" -c "create index yw_c_id_amount on yw_c (id, amount)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yw_c" > /dev/null
  mysql learner -e "drop table if exists yw_m; create table yw_m (id int primary key, amount int not null) engine = innodb; insert into yw_m values (1, 10), (2, 20);" > /dev/null
  rm -f yw.db
  sqlite3 yw.db "create table t (id integer primary key, v int not null); insert into t (id, v) select value, value % 100 from generate_series(1, 50000);"
hints:
  - "A role setting is applied when a session connects, so the session that ran the statement still has the old value and a new psql has the new one."
  - "The automatic configuration file is postgresql.auto.conf in the data directory and reading it needs sudo."
  - "grep -o prints only the part of the line that matched, which turns an INFO line into the phrase the check wants."
checks:
  - name: a role setting applies at connection time
    run: cd /home/learner/lab/yw-lab/three && test -s role.txt && cat role.txt
    expect: |
      a new session shows 0
      the catalog holds max_parallel_workers_per_gather=0
      after the reset a new session shows 2
  - name: and alter system writes a file the server reads
    run: cd /home/learner/lab/yw-lab/three && test -s system.txt && cat system.txt
    expect: |
      the source is configuration file
      the file says max_parallel_workers_per_gather = '3'
      after the reset the value is 2
  - name: vacuum has its own allowance
    run: cd /home/learner/lab/yw-lab/three && test -s vacuum.txt && cat vacuum.txt
    expect: |
      with the allowance at two: launched 2 parallel vacuum workers
      with the allowance at zero: launched no parallel vacuum workers
  - name: the other engines have settings and no feedback
    run: cd /home/learner/lab/yw-lab/three && test -s engines.txt && cat engines.txt
    expect: |
      innodb_parallel_read_threads 4
      innodb_ddl_threads 4
      threads 0 then 4 then 8
solution: |
  cd /home/learner/lab/yw-lab/three
  rm -f role.txt system.txt vacuum.txt engines.txt
  psql -q -c "alter role learner set max_parallel_workers_per_gather = 0"
  A=$(psql -tAq -c "show max_parallel_workers_per_gather")
  B=$(psql -tAq -c "select array_to_string(setconfig, ',') from pg_db_role_setting")
  psql -q -c "alter role learner reset max_parallel_workers_per_gather"
  C=$(psql -tAq -c "show max_parallel_workers_per_gather")
  printf 'a new session shows %s\nthe catalog holds %s\nafter the reset a new session shows %s\n' "$A" "$B" "$C" > role.txt
  psql -q -c "alter system set max_parallel_workers_per_gather = 3" -c "select pg_reload_conf()" > /dev/null
  D=$(psql -tAq -c "select source from pg_settings where name = 'max_parallel_workers_per_gather'")
  E=$(sudo grep max_parallel_workers_per_gather /var/lib/postgresql/18/main/postgresql.auto.conf)
  psql -q -c "alter system reset max_parallel_workers_per_gather" -c "select pg_reload_conf()" > /dev/null
  F=$(psql -tAq -c "show max_parallel_workers_per_gather")
  printf 'the source is %s\nthe file says %s\nafter the reset the value is %s\n' "$D" "$E" "$F" > system.txt
  G=$(psql -c "vacuum (verbose, parallel 2) yw_c" 2>&1 | grep -o "launched [0-9]* parallel vacuum workers" || echo "launched no parallel vacuum workers")
  H=$(psql -c "set max_parallel_maintenance_workers = 0" -c "vacuum (verbose, parallel 2) yw_c" 2>&1 | grep -o "launched [0-9]* parallel vacuum workers" || echo "launched no parallel vacuum workers")
  printf 'with the allowance at two: %s\nwith the allowance at zero: %s\n' "$G" "$H" > vacuum.txt
  mysql learner -N -B --raw -e "show variables like 'innodb_parallel_read_threads'; show variables like 'innodb_ddl_threads'" | awk -F'\t' 'NF == 2 {print $1 " " $2}' | sed '/^$/d' > engines.txt
  I=$(sqlite3 yw.db "pragma threads")
  J=$(sqlite3 yw.db "pragma threads = 4; pragma threads" | tail -1)
  K=$(sqlite3 yw.db "pragma threads = 100; pragma threads" | tail -1)
  echo "threads $I then $J then $K" >> engines.txt
```
