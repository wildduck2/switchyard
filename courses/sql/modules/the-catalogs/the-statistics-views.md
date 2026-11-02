---
id: the-statistics-views
title: "The cumulative statistics views"
summary: "Read the counters the server keeps about itself, say when each one moves and when each one is reset, and tell the cumulative statistics from the planner's."
minutes: 45
objectives:
  - "Name the statistics views, and say which of them are counters and which are not."
  - "Say when a counter appears, what a rollback does to it, and what track_counts off does."
  - "Reset one table, one database and the shared counters, and say what a restart and a crash do to all of them."
  - "Read the cluster wide views, and say what the other two engines keep instead."
---

A database tells you what it holds through the catalogue, which the last three lessons read. It tells you what it has been doing through a second set of views, and those are the subject of this one. They are not catalogue tables. Nothing in them is written to disk as you work, nothing in them is covered by a transaction, and every number in them is a count of something the server did since the last time somebody said to start counting again.

That last clause is the whole difficulty. A counter whose starting point you do not know is a number you cannot use. So this lesson spends most of its time on the resets: the eight functions that zero them, the restart that keeps them, and the crash that throws them away.

Every number in this lesson is one we caused, because after the first two sections the lab is a cluster of our own with autovacuum turned off. The course cluster is left alone.

```console runnable
$ mkdir -p /home/learner/lab/sv && cd /home/learner/lab/sv && echo "a folder of our own"
a folder of our own
```

```console runnable
$ Q="psql -w -X -d learner" && echo "the course cluster, for the first two sections"
the course cluster, for the first two sections
```

```console runnable
$ P="psql -w -X -h /home/learner/lab/sv -p 5471 -d postgres" && echo "a cluster we are about to build"
a cluster we are about to build
```

## Forty six views, and two meanings of the word

Start with the inventory. Every one of these is a view in `pg_catalog`, so counting them is one query against `pg_views`.

```console runnable
$ $Q -c "select count(*) filter (where viewname like 'pg_stat#_%' escape '#') as pg_stat_views, count(*) filter (where viewname like 'pg_statio%') as pg_statio_views, count(*) filter (where viewname like 'pg_stats%') as pg_stats_views, count(*) as every_view_in_pg_catalog from pg_views where schemaname = 'pg_catalog'"
 pg_stat_views | pg_statio_views | pg_stats_views | every_view_in_pg_catalog 
---------------+-----------------+----------------+--------------------------
            34 |               9 |              3 |                       80
(1 row)
```

Forty six views whose name begins with `pg_stat`, out of the eighty views the schema has. Nine of them are `pg_statio`, which is the same idea for block reads rather than row counts. Three of them are `pg_stats`, and those three are the trap in the name.

```console runnable
$ $Q -tAc "select viewname from pg_views where schemaname = 'pg_catalog' and viewname like 'pg_stat%' order by 1" | xargs -n 3
pg_stat_activity pg_stat_all_indexes pg_stat_all_tables
pg_stat_archiver pg_stat_bgwriter pg_stat_checkpointer
pg_stat_database pg_stat_database_conflicts pg_stat_gssapi
pg_stat_io pg_stat_progress_analyze pg_stat_progress_basebackup
pg_stat_progress_cluster pg_stat_progress_copy pg_stat_progress_create_index
pg_stat_progress_vacuum pg_stat_recovery_prefetch pg_stat_replication
pg_stat_replication_slots pg_stat_slru pg_stat_ssl
pg_stat_subscription pg_stat_subscription_stats pg_stat_sys_indexes
pg_stat_sys_tables pg_stat_user_functions pg_stat_user_indexes
pg_stat_user_tables pg_stat_wal pg_stat_wal_receiver
pg_stat_xact_all_tables pg_stat_xact_sys_tables pg_stat_xact_user_functions
pg_stat_xact_user_tables pg_statio_all_indexes pg_statio_all_sequences
pg_statio_all_tables pg_statio_sys_indexes pg_statio_sys_sequences
pg_statio_sys_tables pg_statio_user_indexes pg_statio_user_sequences
pg_statio_user_tables pg_stats pg_stats_ext
pg_stats_ext_exprs
```

The list divides into five families. The per relation ones come in threes, as `all`, `sys` and `user`, where `user` is `all` minus the catalogues: `pg_stat_user_tables`, `pg_stat_user_indexes`, `pg_statio_user_tables` and so on. The `xact` ones are the same counters for the current transaction only. The six `progress` ones are a live report from a command that is running now, and they get a lesson of their own. The cluster wide ones have no relation in them at all: `pg_stat_bgwriter`, `pg_stat_checkpointer`, `pg_stat_wal`, `pg_stat_io`, `pg_stat_slru`, `pg_stat_archiver`. And `pg_stat_activity` is a list of the sessions that exist right now.

The three whose name is `pg_stats` are not counters:

```console runnable
$ $Q -c "select relname, relkind, relpages, reltuples from pg_class where relname in ('pg_statistic', 'pg_stats', 'pg_stat_user_tables', 'pg_stat_activity') order by 1"
       relname       | relkind | relpages | reltuples 
---------------------+---------+----------+-----------
 pg_stat_activity    | v       |        0 |        -1
 pg_stat_user_tables | v       |        0 |        -1
 pg_statistic        | r       |       19 |       412
 pg_stats            | v       |        0 |        -1
(4 rows)
```

`pg_statistic` is a real table, with pages and rows, holding the distributions the planner costs a query with. `pg_stats` is a readable view over it, and `pg_stats_ext` and `pg_stats_ext_exprs` are the same for extended statistics. Those are the planner's statistics, they are written by `analyze`, and they are what [[query-tuning]] and [[explain-and-the-planner]] mean by the word. Everything else in the list is a cumulative counter, written by the server as it works. Two different things, one word, and the only way to tell them apart is to know the names.

Their columns are nothing alike:

```console runnable
$ $Q -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stats'::regclass and attnum > 0" | fold -s -w 72
schemaname tablename attname inherited null_frac avg_width n_distinct 
most_common_vals most_common_freqs histogram_bounds correlation 
most_common_elems most_common_elem_freqs elem_count_histogram 
range_length_histogram range_empty_frac range_bounds_histogram
```

```console runnable
$ $Q -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_user_tables'::regclass and attnum > 0" | fold -s -w 72
relid schemaname relname seq_scan last_seq_scan seq_tup_read idx_scan 
last_idx_scan idx_tup_fetch n_tup_ins n_tup_upd n_tup_del n_tup_hot_upd 
n_tup_newpage_upd n_live_tup n_dead_tup n_mod_since_analyze 
n_ins_since_vacuum last_vacuum last_autovacuum last_analyze 
last_autoanalyze vacuum_count autovacuum_count analyze_count 
autoanalyze_count total_vacuum_time total_autovacuum_time 
total_analyze_time total_autoanalyze_time
```

One is a description of what is in a column. The other is a tally of what has been done to a table.

## A view over a function

The counters are not in a table, and the clearest proof is the definition of the view that reads them. The last lesson's `pg_get_viewdef` does the work:

```console runnable
$ $Q -tAc "select pg_get_viewdef('pg_stat_user_tables'::regclass, true)" | head -6
 SELECT relid,
    schemaname,
    relname,
    seq_scan,
    last_seq_scan,
    seq_tup_read,
```

```console runnable
$ $Q -tAc "select pg_get_viewdef('pg_stat_user_tables'::regclass, true)" | tail -3
    total_autoanalyze_time
   FROM pg_stat_all_tables
  WHERE (schemaname <> ALL (ARRAY['pg_catalog'::name, 'information_schema'::name])) AND schemaname !~ '^pg_toast'::text;
```

So `pg_stat_user_tables` is a filter over `pg_stat_all_tables`, which is where the real work happens:

```console runnable
$ $Q -tAc "select pg_get_viewdef('pg_stat_all_tables'::regclass, true)" | grep -n "pg_stat_get" | head -4
4:    pg_stat_get_numscans(c.oid) AS seq_scan,
5:    pg_stat_get_lastscan(c.oid) AS last_seq_scan,
6:    pg_stat_get_tuples_returned(c.oid) AS seq_tup_read,
7:    sum(pg_stat_get_numscans(i.indexrelid))::bigint AS idx_scan,
```

Every column is a function call. There is no table named in that query at all beyond `pg_class` and `pg_index`, which are there to supply the oid and the name. The numbers come from `pg_stat_get_numscans(c.oid)` and its hundred and nineteen relatives:

```console runnable
$ $Q -c "select count(*) as pg_stat_get_functions, count(distinct l.lanname) as languages, min(l.lanname) as the_language from pg_proc p join pg_language l on l.oid = p.prolang where p.proname like 'pg_stat_get%' and p.pronamespace = 'pg_catalog'::regnamespace"
 pg_stat_get_functions | languages | the_language 
-----------------------+-----------+--------------
                   120 |         1 | internal
(1 row)
```

```console runnable
$ $Q -c "select proname, pg_get_function_arguments(oid) as it_takes, pg_get_function_result(oid) as it_returns from pg_proc where proname in ('pg_stat_get_numscans', 'pg_stat_get_live_tuples', 'pg_stat_get_db_xact_commit') order by 1"
          proname           | it_takes | it_returns 
----------------------------+----------+------------
 pg_stat_get_db_xact_commit | oid      | bigint
 pg_stat_get_live_tuples    | oid      | bigint
 pg_stat_get_numscans       | oid      | bigint
(3 rows)
```

One hundred and twenty functions, all of them `internal`, which means C code in the server with no SQL body to read. Each takes an oid and returns a count. The oid is how the function finds the relation's entry, and the entry is in shared memory, which is why the view has no file, no WAL and no transaction: reading a counter is a read of a shared memory hash table, and writing one is an atomic add in the backend that did the work.

Four settings control the whole business:

```console runnable
$ $Q -c "select name, setting, context from pg_settings where name in ('track_counts', 'track_functions', 'track_io_timing', 'stats_fetch_consistency') order by name"
          name           | setting |  context  
-------------------------+---------+-----------
 stats_fetch_consistency | cache   | user
 track_counts            | on      | superuser
 track_functions         | none    | superuser
 track_io_timing         | off     | superuser
(4 rows)
```

`track_counts` is the master switch for the per relation and per database counters. `track_functions` is off, which is why `pg_stat_user_functions` is empty on a server nobody has configured. `track_io_timing` is off because timing every read costs more than the numbers are usually worth. And `stats_fetch_consistency` says how long a session may cache what it reads, with `cache` meaning the value you read is held for the rest of the transaction so that two reads in one query cannot disagree.

## A cluster of our own

From here on the lab is a cluster we build, so that every counter in it is one we caused. [[installing-and-starting]] built one the same way.

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 ; echo "a cluster of our own, so every counter in this lesson is one we caused"
a cluster of our own, so every counter in this lesson is one we caused
```

```console runnable
$ pg_ctl -D pgd -l lab.log -o "-p 5471 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/sv -c autovacuum=off" start
waiting for server to start.... done
server started
```

```console runnable
$ $P -tAc "select current_setting('port') as the_port, current_setting('autovacuum') as autovacuum"
5471|off
```

Autovacuum is off. That matters more here than anywhere else in the course, because autovacuum writes to the very counters we are about to read, and it decides when to run by reading them.

## The database row

`pg_stat_database` has one row per database, and a brand new cluster has already done some work:

```console runnable
$ $P -c "select datname, xact_commit, xact_rollback, tup_inserted, blks_hit > 0 as it_has_read_a_page, stats_reset is null as never_reset from pg_stat_database where datname = 'postgres'"
 datname  | xact_commit | xact_rollback | tup_inserted | it_has_read_a_page | never_reset 
----------+-------------+---------------+--------------+--------------------+-------------
 postgres |           3 |             0 |            0 | t                  | t
(1 row)
```

Three commits and a page read, before we have run a statement of our own, because connecting is a transaction and reading the catalogue is a page read. `stats_reset` is null, which is the mark of a counter nobody has zeroed: the number is everything since the cluster was created. `tup_inserted` is zero, which is honest, because nothing has been inserted into a table in this database yet.

## A table's counters

One table, one hundred rows:

```console runnable
$ $P -c "create table sv_t (id int primary key, note text)"
CREATE TABLE
```

```console runnable
$ $P -c "insert into sv_t select g, 'row ' || g from generate_series(1, 100) g"
INSERT 0 100
```

```console runnable
$ $P -c "select seq_scan, seq_tup_read, idx_scan, n_tup_ins, n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'sv_t'"
 seq_scan | seq_tup_read | idx_scan | n_tup_ins | n_live_tup | n_dead_tup 
----------+--------------+----------+-----------+------------+------------
        1 |            0 |        0 |       100 |        100 |          0
(1 row)
```

`n_tup_ins` is a hundred, which is the insert. `n_live_tup` is a hundred, which is the server's running estimate of how many rows are visible. `seq_scan` is one, from the insert's own read of the generate_series, and `seq_tup_read` is zero because that scan returned no rows from this table. `idx_scan` is zero: nothing has used the primary key yet.

## When a counter appears

Here is the one thing about these views that catches everybody. Scan the table, then read the counter in the same session:

```console runnable
$ $P -c "select count(*) from sv_t" -c "select seq_scan, seq_tup_read from pg_stat_user_tables where relname = 'sv_t'"
 count 
-------
   100
(1 row)

 seq_scan | seq_tup_read 
----------+--------------
        1 |            0
(1 row)
```

The scan happened. The counter has not moved. Read it from a new session a moment later:

```console runnable
$ $P -c "select seq_scan, seq_tup_read from pg_stat_user_tables where relname = 'sv_t'"
 seq_scan | seq_tup_read 
----------+--------------
        2 |          100
(1 row)
```

Two scans, a hundred rows read. The reason is that a backend does not write to shared memory on every row. It accumulates its counts in private memory and flushes them at the end of a transaction, but not more often than once a second, and the clock starts when the session connects. Both statements above ran in the first second of their session, so the flush was still pending when the second one read the view. The next session saw the flushed numbers because the first session had exited, and exiting always flushes.

If you want your own session's pending numbers, there is a view for that:

```console runnable
$ $P -c "begin" -c "select count(*) from sv_t" -c "select seq_scan, seq_tup_read from pg_stat_xact_user_tables where relname = 'sv_t'" -c "select seq_scan from pg_stat_user_tables where relname = 'sv_t'" -c "rollback"
BEGIN
 count 
-------
   100
(1 row)

 seq_scan | seq_tup_read 
----------+--------------
        1 |          100
(1 row)

 seq_scan 
----------
        2
(1 row)

ROLLBACK
```

`pg_stat_xact_user_tables` is what this transaction has done and has not yet published: one scan, a hundred rows. The cumulative view in the same transaction still says two. The two views disagree on purpose, and the disagreement is the answer to why a monitoring query sometimes seems to be a second behind.

After the rollback, the pending counts are published anyway:

```console runnable
$ sleep 2 && $P -c "select seq_scan, seq_tup_read from pg_stat_user_tables where relname = 'sv_t'"
 seq_scan | seq_tup_read 
----------+--------------
        3 |          200
(1 row)
```

Three scans and three hundred rows. The transaction rolled back. The counters did not.

## A rollback does not roll back a counter

That is worth proving on something less subtle than a scan. Insert ten rows and throw them away:

```console runnable
$ $P -c "begin" -c "insert into sv_t select g, 'gone' from generate_series(1000, 1009) g" -c "rollback"
BEGIN
INSERT 0 10
ROLLBACK
```

```console runnable
$ sleep 2 && $P -c "select n_tup_ins, n_live_tup, n_dead_tup, (select count(*) from sv_t) as the_real_count from pg_stat_user_tables where relname = 'sv_t'"
 n_tup_ins | n_live_tup | n_dead_tup | the_real_count 
-----------+------------+------------+----------------
       110 |        100 |         10 |            100
(1 row)
```

`n_tup_ins` is a hundred and ten. The table has a hundred rows. Both numbers are correct: a hundred and ten rows were inserted, and ten of them were rolled back, which left ten dead row versions behind. That is what `n_dead_tup` is counting. The statistics are a record of work done, not of data held, and an aborted transaction did the work.

This is the reason a bulk load that fails and is retried leaves a table whose `n_dead_tup` is large and whose `n_live_tup` is unchanged, and the reason autovacuum then arrives to clean up after it. [[mvcc-and-vacuum]] is where the dead rows themselves are explained.

## The index counters

An index gets its own row, in `pg_stat_user_indexes`:

```console runnable
$ $P -c "select indexrelname, idx_scan, last_idx_scan is null as never_scanned, idx_tup_read, idx_tup_fetch from pg_stat_user_indexes where relname = 'sv_t'"
 indexrelname | idx_scan | never_scanned | idx_tup_read | idx_tup_fetch 
--------------+----------+---------------+--------------+---------------
 sv_t_pkey    |        0 | t             |            0 |             0
(1 row)
```

Zero scans, and `last_idx_scan` is null, which is a stronger statement than zero: it means this index has never been used since the counters were last reset. Use it once:

```console runnable
$ $P -c "select id, note from sv_t where id = 5"
 id | note  
----+-------
  5 | row 5
(1 row)
```

```console runnable
$ sleep 2 && $P -c "select indexrelname, idx_scan, last_idx_scan is null as never_scanned, idx_tup_read, idx_tup_fetch from pg_stat_user_indexes where relname = 'sv_t'"
 indexrelname | idx_scan | never_scanned | idx_tup_read | idx_tup_fetch 
--------------+----------+---------------+--------------+---------------
 sv_t_pkey    |        1 | f             |            1 |             1
(1 row)
```

One scan, one entry read, one row fetched. The distinction between `idx_tup_read` and `idx_tup_fetch` is that the first counts index entries visited and the second counts table rows fetched through them, so an index only scan moves the first and not the second.

Finding the indexes nobody uses is a query over this view, and it is in [[monitoring]] with the thresholds that make it a decision rather than a number.

## What autovacuum reads

Four of the columns in `pg_stat_user_tables` exist for autovacuum rather than for you:

```console runnable
$ $P -c "select n_mod_since_analyze, n_ins_since_vacuum, last_analyze is null as never_analyzed, analyze_count, vacuum_count, total_vacuum_time from pg_stat_user_tables where relname = 'sv_t'"
 n_mod_since_analyze | n_ins_since_vacuum | never_analyzed | analyze_count | vacuum_count | total_vacuum_time 
---------------------+--------------------+----------------+---------------+--------------+-------------------
                 100 |                110 | t              |             0 |            0 |                 0
(1 row)
```

`n_mod_since_analyze` is a hundred, `n_ins_since_vacuum` is a hundred and ten, and autovacuum compares those two against a fraction of the table size to decide whether this table is next. Nothing has analyzed or vacuumed the table yet, so the four counts are zero and `last_analyze` is null.

Do both by hand:

```console runnable
$ $P -c "vacuum analyze sv_t"
VACUUM
```

```console runnable
$ sleep 2 && $P -c "select n_mod_since_analyze, n_ins_since_vacuum, last_analyze is null as never_analyzed, analyze_count, vacuum_count, total_vacuum_time >= 0 as it_was_timed from pg_stat_user_tables where relname = 'sv_t'"
 n_mod_since_analyze | n_ins_since_vacuum | never_analyzed | analyze_count | vacuum_count | it_was_timed 
---------------------+--------------------+----------------+---------------+--------------+--------------
                   0 |                  0 | f              |             1 |            1 | t
(1 row)
```

Both since counters are back to zero, both counts are one, and `total_vacuum_time` has a value: the server has recorded how long it spent, which is new in version eighteen and is the cheapest way to find the table that is costing you the most vacuum.

The vacuum left its own mark on the scan counters, too:

```console runnable
$ sleep 2 && $P -c "select seq_scan, seq_tup_read, n_dead_tup from pg_stat_user_tables where relname = 'sv_t'"
 seq_scan | seq_tup_read | n_dead_tup 
----------+--------------+------------
        4 |          300 |          0
(1 row)
```

Four scans and three hundred rows, up one scan and a hundred rows from the last reading, because a vacuum reads the table and the read is counted like any other. The dead rows are gone.

## The other statistics, next door

While we are here, the two numbers that are not in these views at all:

```console runnable
$ $P -c "select relname, reltuples from pg_class where relname = 'sv_t'"
 relname | reltuples 
---------+-----------
 sv_t    |       100
(1 row)
```

```console runnable
$ $P -c "select attname, n_distinct, null_frac from pg_stats where tablename = 'sv_t' order by attname"
 attname | n_distinct | null_frac 
---------+------------+-----------
 id      |         -1 |         0
 note    |         -1 |         0
(2 rows)
```

`reltuples` in `pg_class` is the planner's row count, set by that same analyze, and `pg_stats` now has a row per column with the distribution. Those are the planner's statistics. They came from the same command, they live in the catalogue, they are covered by transactions, and they are not counters. An `n_distinct` of minus one means every value is distinct, expressed as a negative fraction of the row count so that it stays true as the table grows.

## Function statistics

Function counters are off by default, which is why the view is empty even after a call:

```console runnable
$ $P -c "create function sv_f(x int) returns int language sql immutable as 'select x * 2'"
CREATE FUNCTION
```

```console runnable
$ $P -c "select sv_f(2)" -c "select count(*) as rows_in_pg_stat_user_functions from pg_stat_user_functions"
 sv_f 
------
    4
(1 row)

 rows_in_pg_stat_user_functions 
--------------------------------
                              0
(1 row)
```

```console runnable
$ $P -c "set track_functions = 'all'" -c "select sv_f(2)" -c "show track_functions"
SET
 sv_f 
------
    4
(1 row)

 track_functions 
-----------------
 all
(1 row)
```

```console runnable
$ sleep 2 && $P -c "select funcname, calls, total_time >= 0 as it_was_timed from pg_stat_user_functions"
 funcname | calls | it_was_timed 
----------+-------+--------------
 sv_f     |     1 | t
(1 row)
```

One call, with a time attached. `track_functions` takes `none`, `pl` or `all`, where `pl` counts procedural language functions only and `all` includes SQL and C ones. The value has to be quoted in a `set`, because `all` is a reserved word.

The cost of `all` is one timing call per function call, which on a function called a million times a minute is not free. [[functions-and-procedures]] has the functions themselves.

## Turning the counters off

`track_counts` is the master switch, and turning it off in a session stops that session from counting:

```console runnable
$ $P -c "set track_counts = off" -c "select count(*) from sv_t" -c "show track_counts"
SET
 count 
-------
   100
(1 row)

 track_counts 
--------------
 off
(1 row)
```

```console runnable
$ sleep 2 && $P -c "select seq_scan, seq_tup_read from pg_stat_user_tables where relname = 'sv_t'"
 seq_scan | seq_tup_read 
----------+--------------
        4 |          300
(1 row)
```

The scan happened, the count is unchanged. The server has no record that this session read the table at all. That is a setting worth knowing about before you spend an afternoon wondering why a table with a million reads a day has `seq_scan` of zero: somebody set `track_counts` off in the configuration file, and autovacuum, which reads these counters to decide what to do, has been flying blind ever since.

## The eight resets

Every counter in every one of these views is cumulative since some moment. Eight functions move that moment:

```console runnable
$ $P -c "select proname, pg_get_function_arguments(oid) as it_takes from pg_proc where proname like 'pg_stat_reset%' and pronamespace = 'pg_catalog'::regnamespace order by 1"
                proname                 |            it_takes            
----------------------------------------+--------------------------------
 pg_stat_reset                          | 
 pg_stat_reset_backend_stats            | integer
 pg_stat_reset_replication_slot         | text
 pg_stat_reset_shared                   | target text DEFAULT NULL::text
 pg_stat_reset_single_function_counters | oid
 pg_stat_reset_single_table_counters    | oid
 pg_stat_reset_slru                     | target text DEFAULT NULL::text
 pg_stat_reset_subscription_stats       | oid
(8 rows)
```

`pg_stat_reset` takes nothing and zeroes everything about the current database. The two `single` ones take an oid and zero one table or one function. `pg_stat_reset_shared` and `pg_stat_reset_slru` take the name of a cluster wide target. The other three are for a replication slot, a subscription, and one backend's own counters, which is new in version eighteen.

The narrow one first:

```console runnable
$ $P -c "select pg_stat_reset_single_table_counters('sv_t'::regclass)"
 pg_stat_reset_single_table_counters 
-------------------------------------
 
(1 row)
```

```console runnable
$ $P -c "select seq_scan, n_tup_ins, n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'sv_t'"
 seq_scan | n_tup_ins | n_live_tup | n_dead_tup 
----------+-----------+------------+------------
        0 |         0 |          0 |          0
(1 row)
```

Four columns, all zero, including `n_live_tup`, which was a hundred a moment ago. That is the part people do not expect. Resetting a table's counters throws away the server's estimate of how many live and dead rows it has, and nothing recomputes those until the next vacuum or analyze. Autovacuum, reading the row it has just been handed, sees a table with nothing in it and nothing to do.

What is not affected is the planner's number:

```console runnable
$ $P -c "select relname, reltuples from pg_class where relname = 'sv_t'"
 relname | reltuples 
---------+-----------
 sv_t    |       100
(1 row)
```

`reltuples` is still a hundred, because that is a catalogue column and the reset did not touch the catalogue. The planner still costs a query over this table correctly. Only autovacuum has been lied to.

## Resetting a database

The wide one takes nothing and zeroes the lot. Read the database row first:

```console runnable
$ $P -c "select xact_commit > 0 as it_has_committed, stats_reset is null as never_reset from pg_stat_database where datname = 'postgres'"
 it_has_committed | never_reset 
------------------+-------------
 t                | f
(1 row)
```

It has committed something, and it has already been reset, which is the table reset from the section above showing through: zeroing one relation's counters stamps the database row's reset time as well, because that timestamp is the server's record that something in this database was reset. So the column is less precise than it looks, and a tool that reads it is being told the last reset of anything, not the last reset of everything.

```console runnable
$ $P -c "select pg_stat_reset()"
 pg_stat_reset 
---------------
 
(1 row)
```

```console runnable
$ $P -c "select xact_commit, tup_inserted, stats_reset is null as never_reset from pg_stat_database where datname = 'postgres'"
 xact_commit | tup_inserted | never_reset 
-------------+--------------+-------------
           2 |            0 | f
(1 row)
```

`xact_commit` is two rather than zero, because the reset itself was a transaction and so was the statement that read the result. `stats_reset` is no longer null, and that timestamp is the single most useful column in the view: it is the answer to how long the counters above it have been counting. Any tool that reports a rate rather than a total has to read it, and a tool that does not will quietly report the average since the dawn of the cluster.

## Resetting the shared ones

The cluster wide counters are not in any database, so they have their own function and their own list of targets:

```console runnable
$ $P -c "select pg_stat_reset_shared('bgwriter')"
 pg_stat_reset_shared 
----------------------
 
(1 row)
```

Ask for one that does not exist and the hint is the documentation:

```console runnable
$ $P -c "select pg_stat_reset_shared('nosuchthing')"
ERROR:  unrecognized reset target: "nosuchthing"
HINT:  Target must be "archiver", "bgwriter", "checkpointer", "io", "recovery_prefetch", "slru", or "wal".
```

Seven targets, each one a view: the archiver, the background writer, the checkpointer, the input and output tallies, the recovery prefetcher, the SLRU caches and the WAL. A reset of one of those is cluster wide, which is worth remembering before you run it on a server somebody else is watching: their graph will show the rate falling to nothing and then climbing back up from zero.

## What a restart keeps

The counters are in shared memory, and shared memory does not survive a restart. So the server writes them out when it shuts down. One more scan to have something to look for, then stop the cluster properly:

```console runnable
$ $P -c "select count(*) from sv_t" > /dev/null ; sleep 2 ; $P -tAc "select seq_scan, n_live_tup from pg_stat_user_tables where relname = 'sv_t'"
1|0
```

```console runnable
$ pg_ctl -D pgd -m fast stop > stop1.log 2>&1 && grep -c "server stopped" stop1.log
1
```

```console runnable
$ ls -1 pgd/pg_stat/
pgstat.stat
```

One file, `pgstat.stat`, in a directory called `pg_stat` under the data directory. That is every counter in the cluster, written at shutdown.

```console runnable
$ ls -1 pgd/pg_stat_tmp/ | wc -l
0
```

`pg_stat_tmp` is empty, and that is a change worth knowing if you have read an older tuning guide: until version fifteen there was a statistics collector process writing temporary files there, and moving that directory to a memory filesystem was a real optimisation. The collector is gone, the statistics live in shared memory, and the directory remains for compatibility with nothing.

Start it again:

```console runnable
$ pg_ctl -D pgd -l lab.log -o "-p 5471 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/sv -c autovacuum=off" start > start2.log 2>&1 && grep -c "server started" start2.log
1
```

```console runnable
$ $P -tAc "select seq_scan, n_live_tup from pg_stat_user_tables where relname = 'sv_t'"
1|0
```

One scan and no live tuple estimate, which is exactly what the cluster had before it stopped. The counters survived. And the file has done its job:

```console runnable
$ ls -1 pgd/pg_stat/ | wc -l
0
```

The directory is empty again: the file is read at startup and removed, so that a crash later cannot restore a stale copy.

## What a crash loses

Now stop it the other way. An immediate stop is what a crash looks like to the server: no shutdown checkpoint, no statistics file.

```console runnable
$ pg_ctl -D pgd -m immediate stop > stop2.log 2>&1 && grep -c "server stopped" stop2.log
1
```

```console runnable
$ ls -1 pgd/pg_stat/ | wc -l
0
```

```console runnable
$ pg_ctl -D pgd -l lab.log -o "-p 5471 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/sv -c autovacuum=off" start > start3.log 2>&1 && grep -c "server started" start3.log
1
```

```console runnable
$ grep -a "not properly shut down" lab.log | tail -1
LOG:  database system was not properly shut down; automatic recovery in progress
```

The log says what happened: recovery ran. And the counters:

```console runnable
$ $P -tAc "select seq_scan, n_live_tup from pg_stat_user_tables where relname = 'sv_t'"
0|0
```

```console runnable
$ $P -tAc "select stats_reset is null as the_database_row_is_fresh from pg_stat_database where datname = 'postgres'"
t
```

Everything is zero and `stats_reset` is null again, as though the cluster had never been used. This is not a bug and it is not recoverable. The statistics are not in the WAL, by design: writing a WAL record for every counter increment would cost more than every query in the system, and the numbers are not worth a single byte of durability. So the deal is that a clean shutdown keeps them and a crash does not, and the practical consequence is that after an unplanned restart every rate on every dashboard starts again from nothing, and autovacuum has to rediscover which tables need work.

## The cluster wide views

Six views have no relation and no database in them. The first two were one view until recently:

```console runnable
$ $P -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_bgwriter'::regclass and attnum > 0" | fold -s -w 72
buffers_clean maxwritten_clean buffers_alloc stats_reset
```

```console runnable
$ $P -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_checkpointer'::regclass and attnum > 0" | fold -s -w 72
num_timed num_requested num_done restartpoints_timed restartpoints_req 
restartpoints_done write_time sync_time buffers_written slru_written 
stats_reset
```

```console runnable
$ $P -c "select num_timed, num_requested, num_done >= num_timed as done_is_the_total, buffers_written >= 0 as it_has_written from pg_stat_checkpointer"
 num_timed | num_requested | done_is_the_total | it_has_written 
-----------+---------------+-------------------+----------------
         0 |             1 | t                 | t
(1 row)
```

`pg_stat_bgwriter` is down to four columns, because version seventeen moved everything about checkpoints out of it into `pg_stat_checkpointer`. A monitoring query written against the old shape does not error, it simply stops finding the columns. `num_timed` and `num_requested` are the two reasons a checkpoint happens, on the clock or because somebody asked, and here there is one requested checkpoint and no timed one: the end of recovery checkpoint from the crash above. [[durability-and-recovery]] is where checkpoints themselves are.

The WAL has a view of its own:

```console runnable
$ $P -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_wal'::regclass and attnum > 0" | fold -s -w 72
wal_records wal_fpi wal_bytes wal_buffers_full stats_reset
```

```console runnable
$ $P -c "select wal_records > 0 as it_has_written_records, wal_bytes > 0 as it_has_written_bytes, wal_buffers_full >= 0 as it_is_a_counter from pg_stat_wal"
 it_has_written_records | it_has_written_bytes | it_is_a_counter 
------------------------+----------------------+-----------------
 t                      | t                    | t
(1 row)
```

Four counters and a reset time. `wal_fpi` is full page images, the expensive kind of WAL record, and `wal_buffers_full` is the number of times a backend had to wait for WAL buffer space, which is the one number in the view that is a tuning signal rather than a tally.

## Input and output

`pg_stat_io` is the newest of them and the most useful, because it answers which part of the server did the reading:

```console runnable
$ $P -c "select count(*) as rows_in_pg_stat_io, count(distinct backend_type) as backend_types, count(distinct object) as objects, count(distinct context) as contexts from pg_stat_io"
 rows_in_pg_stat_io | backend_types | objects | contexts 
--------------------+---------------+---------+----------
                 79 |            14 |       3 |        5
(1 row)
```

```console runnable
$ $P -c "select backend_type, object, context, reads > 0 as it_has_read, hits > 0 as it_has_hit from pg_stat_io where backend_type = 'client backend' and object = 'relation' order by context"
  backend_type  |  object  |  context  | it_has_read | it_has_hit 
----------------+----------+-----------+-------------+------------
 client backend | relation | bulkread  | f           | f
 client backend | relation | bulkwrite | f           | f
 client backend | relation | init      | f           | f
 client backend | relation | normal    | t           | t
 client backend | relation | vacuum    | f           | f
(5 rows)
```

It is a matrix: fourteen kinds of process, three kinds of object, five contexts, and a row for every combination that can occur. The five contexts for a client backend reading a relation are the ordinary one, a bulk read, a bulk write, an initialisation, and a vacuum, and only the ordinary one has done anything here. The value of the view is that it separates the reads a query did from the reads a checkpoint did from the reads autovacuum did, which the old single hit ratio could never do.

## The small ones

Three more, each a single reading:

```console runnable
$ $P -c "select name from pg_stat_slru order by name"
       name       
------------------
 commit_timestamp
 multixact_member
 multixact_offset
 notify
 other
 serializable
 subtransaction
 transaction
(8 rows)
```

The SLRU caches are the server's small fixed size caches for things that are not relations, and there are eight of them, named for what they hold. A high miss rate on `transaction` is a real symptom with a real cure, and it is invisible anywhere else.

```console runnable
$ $P -c "select archived_count, failed_count, last_archived_wal is null as nothing_archived, stats_reset is not null as it_has_a_reset_time from pg_stat_archiver"
 archived_count | failed_count | nothing_archived | it_has_a_reset_time 
----------------+--------------+------------------+---------------------
              0 |            0 | t                | t
(1 row)
```

The archiver has archived nothing, because archiving is off. Note that `stats_reset` is not null here even though nobody has reset anything: the shared counters get their reset time when the cluster starts.

```console runnable
$ $P -c "select (select count(*) from pg_stat_replication) as replication_rows, (select count(*) from pg_stat_replication_slots) as slot_rows, (select count(*) from pg_stat_database_conflicts where datname = 'postgres') as conflict_rows"
 replication_rows | slot_rows | conflict_rows 
------------------+-----------+---------------
                0 |         0 |             1
(1 row)
```

No replication and no slots, because nothing is replicating, and one row in `pg_stat_database_conflicts`, which exists for every database and counts the queries a standby cancelled. [[replication]] is where both become interesting.

## pg_stat_activity is not a counter

The best known of these views is the one that does not belong in this lesson:

```console runnable
$ $P -c "select count(*) as columns_in_pg_stat_activity, count(*) filter (where attname = 'stats_reset') as a_reset_column from pg_attribute where attrelid = 'pg_stat_activity'::regclass and attnum > 0"
 columns_in_pg_stat_activity | a_reset_column 
-----------------------------+----------------
                          22 |              0
(1 row)
```

Twenty two columns and not one of them is `stats_reset`, because there is nothing to reset. Every row is a process that exists right now, and when the process goes the row goes with it.

```console runnable
$ $P -tAc "select pg_get_viewdef('pg_stat_activity'::regclass, true)" | grep -n "pg_stat_get" | cut -c1-66
23:   FROM pg_stat_get_activity(NULL::integer) s(datid, pid, usesy
```

One function supplies the whole view, and it returns a row per backend rather than a number. There is nothing cumulative about it, nothing is written at shutdown, and a crash loses nothing because there was nothing to lose. It is in [[monitoring]] with the wait events, which are the reason anybody reads it.

Version eighteen added a per backend version of the cumulative counters:

```console runnable
$ $P -c "select count(*) as rows_for_this_backend from pg_stat_get_backend_io(pg_backend_pid())"
 rows_for_this_backend 
-----------------------
                     8
(1 row)
```

```console runnable
$ $P -c "select proname from pg_proc where proname like 'pg_stat_get_backend%' and pronamespace = 'pg_catalog'::regnamespace order by 1"
               proname               
-------------------------------------
 pg_stat_get_backend_activity
 pg_stat_get_backend_activity_start
 pg_stat_get_backend_client_addr
 pg_stat_get_backend_client_port
 pg_stat_get_backend_dbid
 pg_stat_get_backend_idset
 pg_stat_get_backend_io
 pg_stat_get_backend_pid
 pg_stat_get_backend_start
 pg_stat_get_backend_subxact
 pg_stat_get_backend_userid
 pg_stat_get_backend_wait_event
 pg_stat_get_backend_wait_event_type
 pg_stat_get_backend_wal
 pg_stat_get_backend_xact_start
(15 rows)
```

Eight rows of input and output for this backend alone, from a function rather than a view, and fifteen functions whose name starts with `pg_stat_get_backend`. The older ones are per backend facts, the two newest are per backend counters, and `pg_stat_reset_backend_stats` zeroes them for one process.

## MySQL: two scopes, and an engine that is off

MySQL keeps two sets of numbers. The modern one is the performance schema, and on this server it is not running:

```console runnable
$ mysql learner -e "show variables like 'performance_schema'"
Variable_name	Value
performance_schema	OFF
```

```console runnable
$ mysql learner -e "select count(*) as tables_in_performance_schema, sum(table_name like '%summary%') as summary_tables from information_schema.tables where table_schema = 'performance_schema'"
tables_in_performance_schema	summary_tables
114	41
```

A hundred and fourteen tables, forty one of them summaries, and every one of them is there whether the engine is on or not. With it off, the instrumented ones are empty:

```console runnable
$ mysql learner -e "select (select count(*) from performance_schema.setup_instruments) as setup_instruments, (select count(*) from performance_schema.events_statements_summary_by_digest) as statement_digests, (select count(*) from performance_schema.table_io_waits_summary_by_table) as table_io_rows"
setup_instruments	statement_digests	table_io_rows
0	0	0
```

No instruments, no statement digests, no per table tallies. The statement digest table is the nearest thing this engine has to `pg_stat_statements`, and the per table one is the nearest thing to `pg_stat_user_tables`, and both are switched off at compile time or in the configuration file because the instrumentation costs real throughput. That is a different trade from Postgres, where the counters in this lesson are always on and the expensive parts, `track_io_timing` and `track_functions`, are the ones you opt into.

The older set is the status variables, and they have two scopes:

```console runnable
$ mysql learner -e "show session status like 'Com_select'"
Variable_name	Value
Com_select	1
```

```console runnable
$ printf "show session status like 'Com_select';\nselect count(*) from (select 1 as one) x;\nshow session status like 'Com_select';\nshow session status like 'Questions';\n" | mysql learner
Variable_name	Value
Com_select	1
count(*)
1
Variable_name	Value
Com_select	2
Variable_name	Value
Questions	6
```

The session scope is per connection and starts at zero when you connect. Here `Com_select` is one at the start of the connection, two after a single select, and `Questions` is six because it counts every statement including the three `show` commands. Each `mysql -e` is a new connection, which is why the first reading is always one: there is no way to read another session's counters, and no `pg_stat_xact` equivalent either, because every number here is already this session's.

```console runnable
$ mysql learner -e "select (select count(*) from performance_schema.session_status) as session_scope, (select count(*) from performance_schema.global_status) as global_scope"
session_scope	global_scope
336	330
```

Three hundred and thirty six variables in the session scope and three hundred and thirty in the global one, the difference being the handful that only make sense for a connection. The global ones are the whole server since it started:

```console runnable
$ mysql learner -e "select variable_name, variable_value + 0 > 0 as above_zero from performance_schema.global_status where variable_name like 'Handler_read_rnd%' order by 1"
variable_name	above_zero
Handler_read_rnd	0
Handler_read_rnd_next	1
```

`Handler_read_rnd_next` is the row read of a table scan, and the server has done plenty. `Handler_read_rnd` is a read of a row by position, which nothing has needed. There is no per table breakdown in either scope, which is the real gap: these are counts of operations by kind, not by object, and getting from one to the other needs the performance schema that is off.

The storage engine keeps a third set, and this one has a switch per counter:

```console runnable
$ mysql learner -e "select count(*) as innodb_metrics, sum(status = 'enabled') as enabled from information_schema.innodb_metrics"
innodb_metrics	enabled
314	74
```

```console runnable
$ mysql learner -e "select name, subsystem, status, case when status = 'disabled' then count else null end as zero_while_disabled from information_schema.innodb_metrics where name in ('dml_inserts', 'dml_reads', 'buffer_pool_reads') order by name"
name	subsystem	status	zero_while_disabled
buffer_pool_reads	buffer	enabled	NULL
dml_inserts	dml	enabled	NULL
dml_reads	dml	disabled	0
```

```console runnable
$ mysql learner -e "show variables like 'innodb_monitor_%'"
Variable_name	Value
innodb_monitor_disable	
innodb_monitor_enable	
innodb_monitor_reset	
innodb_monitor_reset_all	
```

Three hundred and fourteen metrics, seventy four of them enabled. `dml_inserts` and `buffer_pool_reads` are enabled, so they hold a running total of everything the server has done since it started, which is why the query does not print it: it is a different number on every server and after every restart. `dml_reads` is in the same subsystem and is disabled, and a disabled metric is the one case where the number is worth printing, because it is always zero. The four empty variables are how you change that: writing a metric name to `innodb_monitor_enable` starts it, and writing one to `innodb_monitor_reset` zeroes it. They are global settings, so turning one on affects every session, and we leave them alone.

## MySQL: the other kind of statistics

The word has the same two meanings here. The planner's statistics are a table count and, optionally, a histogram:

```console runnable
$ mysql learner -e "create table sv_t (id int primary key, grade char(1))"
```

```console runnable
$ printf "insert into sv_t values (1,'a'),(2,'a'),(3,'b'),(4,'c');\n" | mysql learner
```

```console runnable
$ mysql learner -e "analyze table sv_t"
Table	Op	Msg_type	Msg_text
learner.sv_t	analyze	status	OK
```

```console runnable
$ mysql learner -e "select table_name, table_rows, data_length > 0 as it_has_data from information_schema.tables where table_schema = 'learner' and table_name = 'sv_t'"
TABLE_NAME	TABLE_ROWS	it_has_data
sv_t	4	1
```

`table_rows` in `information_schema.tables` is an estimate, exactly like `reltuples`, and `analyze table` is what refreshes it. On InnoDB it is sampled from the index pages and can be a long way out on a table being written to.

Histograms are the extra:

```console runnable
$ mysql learner -e "select count(*) as histograms from information_schema.column_statistics where schema_name = 'learner'"
histograms
0
```

```console runnable
$ mysql learner -e "analyze table sv_t update histogram on grade with 4 buckets"
Table	Op	Msg_type	Msg_text
learner.sv_t	histogram	status	Histogram statistics created for column 'grade'.
```

```console runnable
$ mysql learner -e "select schema_name, table_name, column_name, json_length(json_extract(histogram, '$.buckets')) as buckets from information_schema.column_statistics where schema_name = 'learner'"
SCHEMA_NAME	TABLE_NAME	COLUMN_NAME	buckets
learner	sv_t	grade	3
```

A histogram lives in `information_schema.column_statistics` as one JSON document per column, and we asked for four buckets and got three, because there are only three distinct values. A column covered by a single part unique index is refused: the optimiser already knows every value in it is distinct, so there is nothing a histogram could add. That refusal is worth seeing once, because it explains why the obvious column to try it on never works.

```console runnable
$ mysql learner -e "analyze table sv_t drop histogram on grade"
Table	Op	Msg_type	Msg_text
learner.sv_t	histogram	status	Histogram statistics removed for column 'grade'.
```

```console runnable
$ mysql learner -e "drop table sv_t" ; echo "nothing of ours left in MySQL"
nothing of ours left in MySQL
```

Dropping a histogram is the same statement with a different verb, and the document goes. Postgres has no equivalent of either statement: there is one `analyze`, it does the ordinary statistics and the extended ones together, and there is no way to ask for a histogram on one column and not another.

## SQLite: no counters, and one table of statistics

An engine with no server has nowhere to keep a counter. There is no process to accumulate into and nothing that outlives your connection.

```console runnable
$ sqlite3 sv.db "create table sv_t (id integer primary key, note text)"  ; echo "one file, nothing running"
one file, nothing running
```

```console runnable
$ sqlite3 sv.db "insert into sv_t select value, 'row ' || value from generate_series(1, 100)"  ; echo "100 rows in"
100 rows in
```

```console runnable
$ sqlite3 sv.db "select count(*) as objects_named_stat from sqlite_schema where name like '%stat%'"
0
```

```console runnable
$ sqlite3 sv.db "select count(*) as functions_named_stat from pragma_function_list where name like '%stat%'"
0
```

```console runnable
$ sqlite3 sv.db "select count(*) as pragmas_named_stat from pragma_pragma_list where name like '%stat%'"
0
```

Nothing in the schema, no function and no pragma whose name mentions statistics. The library does keep counters, in memory, for the life of the connection, and the command line shell can print them because it is a C program that can call the interface the counters are behind:

```console runnable
$ sqlite3 sv.db ".stats vmstep" "select count(*) from sv_t"
100
VM-steps: 9
```

```console runnable
$ sqlite3 sv.db ".stats on" "select count(*) from sv_t" 2>&1 | grep -E "Fullscan Steps|Sort Operations|Virtual Machine Steps"
Fullscan Steps:                      0
Sort Operations:                     0
Virtual Machine Steps:               9
```

Nine virtual machine steps to count a hundred rows, because the count came out of the index without visiting a row. Those numbers are per statement and per connection, they vanish when the shell exits, and there is no SQL that reads them. If you want them in a program, you call `sqlite3_status` and `sqlite3_stmt_status` yourself.

What this engine does have is the planner's statistics, and they are one table:

```console runnable
$ sqlite3 sv.db "analyze"  ; echo "the one thing this engine calls statistics"
the one thing this engine calls statistics
```

```console runnable
$ sqlite3 sv.db ".schema sqlite_stat1"
CREATE TABLE sqlite_stat1(tbl,idx,stat);
```

```console runnable
$ sqlite3 sv.db "select tbl, coalesce(idx, 'the table itself') as idx, stat from sqlite_stat1"
sv_t|the table itself|100
```

```console runnable
$ sqlite3 sv.db "create index sv_i on sv_t (note)" ; sqlite3 sv.db "analyze" ; sqlite3 sv.db -table "select tbl, coalesce(idx, 'the table itself') as idx, stat from sqlite_stat1 order by 2"
+------+------+-------+
| tbl  | idx  | stat  |
+------+------+-------+
| sv_t | sv_i | 100 1 |
+------+------+-------+
```

`analyze` creates `sqlite_stat1` if it is not there and fills it with one row per index, plus one row for the table itself. The `stat` column is a string of numbers: the row count, then for each column of the index the average number of rows that match one value of it. For the index on `note` the string is `100 1`, meaning a hundred rows and one row per distinct value. That is the whole of what this engine knows about distributions, and the planner reads it as text at the start of every connection.

```console runnable
$ sqlite3 sv.db "pragma stats" ; echo "a pragma the build does not have is ignored without a word"
a pragma the build does not have is ignored without a word
```

```console runnable
$ sqlite3 sv.db "pragma optimize" ; echo "the one maintenance command, and it had nothing to say"
the one maintenance command, and it had nothing to say
```

`pragma stats` is a debugging pragma this build does not include, and an unknown pragma is ignored without a word, which is the trap in this interface. `pragma optimize` is the maintenance command: it decides for itself whether any table has changed enough to be worth re-analysing, and here it had nothing to do.

So the three engines divide the work three ways. Postgres keeps counters in shared memory, always on, resettable at several grains, and loses them in a crash. MySQL keeps three overlapping sets, the rich one switched off for throughput and the cheap one global and unresettable without affecting everybody. SQLite keeps none at all, and the planner's statistics are a single table of strings.

## Clearing up

Stop the cluster, remove the file, and check that nothing of ours is left in the other two engines.

```console runnable
$ cd /home/learner/lab/sv && pg_ctl -D pgd -m fast stop > stop3.log 2>&1 && grep -c "server stopped" stop3.log
1
```

```console runnable
$ rm -f sv.db && ls -1 *.db 2>/dev/null | wc -l
0
```

```console runnable
$ mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner'"
tables_left
0
```

```console runnable
$ pgrep -c -x postgres
9
```

Nine processes, which is the course cluster as it was before the lesson. The folder with the lab cluster in it can go the same way as any other directory, and nothing in the course cluster was read or written beyond the first two sections.

## What to remember

The statistics views are views over C functions that read shared memory, so they have no file, no WAL and no transaction.

The word statistics means two things: the cumulative counters in this lesson, and the planner's distributions in `pg_statistic` and `pg_stats`.

A counter can lag by up to a second, because a backend flushes its pending counts at the end of a transaction and no more often than that.

A rollback does not roll back a counter: work done by an aborted transaction is still work done.

`pg_stat_xact_user_tables` is this transaction's own pending numbers; the cumulative view is everybody's published ones.

`stats_reset` is the only thing that tells you what period a counter covers, and a null means since the cluster was created.

Resetting a table's counters also throws away `n_live_tup` and `n_dead_tup`, which is what autovacuum reads.

A clean shutdown writes every counter to `pg_stat/pgstat.stat` and startup reads it back; an immediate stop loses all of them.

`track_counts` off means the server stops counting, and autovacuum stops knowing what to do.

`pg_stat_activity` is not a counter: it has no `stats_reset`, it holds one row per live process, and a crash loses nothing.

MySQL keeps status variables in two scopes with no per object breakdown, and its per object instrumentation is off; SQLite keeps no counters at all.

```quiz
id: q-sv-where-the-numbers-are
question: "The statistics views have no file and no WAL. Where are the numbers?"
options:
  - text: "In shared memory, read by C functions that the views call"
    correct: true
    explain: "Each column of pg_stat_all_tables is a pg_stat_get call, and those functions read a shared memory hash table that every backend adds to."
  - text: "In a table in pg_catalog that the views select from"
    why: "There is no such table. pg_statistic is a table, but it holds the planner's distributions, not these counters."
  - text: "In a file per database under pg_stat_tmp, refreshed by a collector process"
    why: "That was true before version fifteen. The collector is gone, pg_stat_tmp is empty, and the only file is the one written at shutdown."
  - text: "In the WAL, which is replayed into the views at startup"
    why: "Nothing about the statistics is written to the WAL, which is exactly why a crash loses them."
```

```quiz
id: q-sv-counter-lag
question: "You scan a table, then read seq_scan in the same session a millisecond later, and it has not moved. Why?"
options:
  - text: "A backend flushes its pending counts at the end of a transaction, but not more often than once a second"
    correct: true
    explain: "The counts are accumulated in the backend's own memory first. Within the first second of a session the flush is deferred, so the next statement reads the old shared value."
  - text: "seq_scan only counts scans that returned rows"
    why: "seq_tup_read counts the rows. seq_scan counts the scan whatever it returned."
  - text: "The counter is transactional, so it appears only after a commit"
    why: "Nothing here is transactional: the counts are published after a rollback too."
  - text: "stats_fetch_consistency is set to snapshot, so the session is reading a frozen copy"
    why: "The default is cache, and even with snapshot the value would be frozen for the transaction, not for the session. The lag is the flush interval."
```

```quiz
id: q-sv-rollback-counts
question: "A transaction inserts ten rows and rolls back. What does n_tup_ins show?"
options:
  - text: "Ten more than before, with n_dead_tup also up by ten"
    correct: true
    explain: "The insert happened, so the work is counted, and the ten row versions it left behind are dead. The statistics record work done, not data held."
  - text: "No change, because the transaction aborted"
    why: "The counters are not covered by the transaction. The pending counts are flushed whether it commits or aborts."
  - text: "Ten more, with n_live_tup also up by ten"
    why: "n_live_tup is an estimate of visible rows, and the aborted rows are not visible. It is n_dead_tup that moves."
  - text: "No change until the next vacuum recomputes it"
    why: "A vacuum would recompute the live and dead estimates. n_tup_ins is a pure counter and moved immediately."
```

```quiz
id: q-sv-single-table-reset
question: "What does pg_stat_reset_single_table_counters do that catches people out?"
options:
  - text: "It zeroes n_live_tup and n_dead_tup as well, which is what autovacuum reads"
    correct: true
    explain: "Nothing recomputes those two until the next vacuum or analyze, so autovacuum sees an empty table with nothing to do."
  - text: "It resets the whole database, not one table"
    why: "That is pg_stat_reset, which takes no argument. This one takes an oid and affects one relation."
  - text: "It also resets reltuples in pg_class, so the planner loses its row count"
    why: "reltuples is a catalogue column and the reset does not touch the catalogue. The planner is unaffected."
  - text: "It fails unless you are a superuser, and silently does nothing otherwise"
    why: "It is restricted, but it raises rather than doing nothing. The surprise is which counters it clears."
```

```quiz
id: q-sv-a-crash
question: "A cluster is stopped with pg_ctl stop -m immediate and started again. What happened to the statistics?"
options:
  - text: "They are all gone, and stats_reset is null again"
    correct: true
    explain: "The counters live in shared memory and are written to pg_stat/pgstat.stat only by a clean shutdown. An immediate stop writes nothing, so startup finds nothing."
  - text: "They are recovered from the WAL along with the data"
    why: "The statistics are not in the WAL. Recovery replays the data and starts the counters from zero."
  - text: "They survive, because the file in pg_stat is written continuously"
    why: "The file is written once, at shutdown, and removed at startup. There is nothing to read after a crash."
  - text: "The per table ones are lost but the cluster wide ones survive"
    why: "All of them are in the same shared memory and the same file. Everything goes."
```

```quiz
id: q-sv-stats-reset
question: "What is stats_reset for?"
options:
  - text: "It says when the counters above it started counting, so a rate can be computed"
    correct: true
    explain: "A cumulative number is meaningless without its starting point. A null means the counting started when the cluster was created."
  - text: "It records the last time the view was read"
    why: "Nothing records reads. It is the time of the last reset of that row's counters."
  - text: "It is the time of the next scheduled reset"
    why: "There is no scheduler. A reset happens when a function is called."
  - text: "It is null exactly when track_counts is off"
    why: "The two are unrelated. A null simply means nobody has reset this row."
```

```quiz
id: q-sv-not-a-counter
question: "Which of these is not a cumulative statistic?"
options:
  - text: "pg_stat_activity, which has one row per live process and no stats_reset column"
    correct: true
    explain: "It is a live view over pg_stat_get_activity. Nothing in it accumulates, nothing is written at shutdown, and a crash loses nothing."
  - text: "pg_stat_io, which counts reads and writes by process kind and context"
    why: "It is cumulative, it has a stats_reset, and pg_stat_reset_shared can zero it."
  - text: "pg_stat_checkpointer, which counts checkpoints"
    why: "Cumulative and cluster wide, with its own reset target."
  - text: "pg_stat_user_functions, which counts calls"
    why: "Cumulative, per function, and reset by pg_stat_reset_single_function_counters."
```

```quiz
id: q-sv-track-functions
question: "Why is pg_stat_user_functions empty on a server nobody has configured?"
options:
  - text: "track_functions defaults to none, and has to be set to pl or all"
    correct: true
    explain: "Counting calls means timing every call, so the server makes you ask for it. pl counts procedural language functions, all includes SQL and C ones."
  - text: "Only functions in an extension are counted"
    why: "Ownership and origin make no difference. The setting is what decides."
  - text: "SQL functions are inlined, so there is nothing to count"
    why: "Inlining can hide a single expression function from the counter, but the empty view here is the setting, and the same function is counted once it is on."
  - text: "The view only shows functions called since the last vacuum"
    why: "Vacuum has nothing to do with it. The counters run until something resets them."
```

```quiz
id: q-sv-other-engines
question: "What do the other two engines keep instead?"
options:
  - text: "MySQL keeps status variables in a session and a global scope plus an instrumentation engine that is off here, and SQLite keeps no counters at all"
    correct: true
    explain: "MySQL's per object tallies need the performance schema, which costs throughput and is switched off. SQLite has no server, so its only statistics are the planner's sqlite_stat1."
  - text: "Both keep per table counters in their information schema"
    why: "MySQL's per table counters are in the performance schema, not the information schema, and SQLite has none."
  - text: "MySQL keeps them in the data dictionary, and SQLite in sqlite_stat1"
    why: "The dictionary holds the schema and is not readable by SQL. sqlite_stat1 is the planner's statistics, not a counter."
  - text: "Neither engine can reset a counter"
    why: "MySQL can, with innodb_monitor_reset for the engine metrics and flush statements for the status variables. The difference is that those are global."
```

```task
id: p-stats-views
title: "Read the views, then watch a counter move"
folder: /home/learner/lab/sv1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sv1
  cd /home/learner/lab/sv1
  rm -f views.txt counters.txt index.txt off.txt
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd initdb.log lab.log start.log stop.log
goal: |
  1. Count the views in pg_catalog whose name begins with pg_stat, then split that count into the pg_stat, pg_statio and pg_stats families, and print the relkind of pg_statistic, pg_stats, pg_stat_user_tables and pg_stat_activity.
  2. Count the functions in pg_catalog whose name begins with pg_stat_get and print their language. Print the last two lines of the definition of pg_stat_user_tables, count the pg_stat_get calls in the definition of pg_stat_all_tables, and print the four settings that control the counters.
  3. Build a cluster of your own on port 5472 with autovacuum off, print its port and that setting, and read the pg_stat_database row for postgres before doing anything in it.
  4. Create a table with a primary key, insert a hundred rows and read the six per table counters. Scan the table and read seq_scan in the same session, then from a new one. Inside a transaction read the xact view and the cumulative view together. Insert five rows, roll back, and show what n_tup_ins, n_live_tup and n_dead_tup say beside a real count.
  5. Read the index counters before and after one lookup by key. Read the four columns autovacuum uses, run a vacuum analyze, read them again, and show the scan the vacuum itself counted, with reltuples and pg_stats beside them.
  6. Show the function statistics view is empty, call a function, show it is still empty, set track_functions to all, call it again and read the row. Then turn track_counts off in a session, scan the table, show the counter did not move, and stop the cluster.
hints:
  - 'A cluster of your own is initdb and then pg_ctl with -o for the port, the socket directory and autovacuum.'
  - 'A counter can lag by a second, so read it from a new session or wait before reading it.'
  - 'This transaction own pending numbers are in pg_stat_xact_user_tables.'
  - 'track_functions needs its value quoted in a set, because all is a word the parser knows.'
solution: |
  cd /home/learner/lab/sv1
  Q="psql -w -X -d learner"
  $Q -tAc "select count(*) as stat_views from pg_views where schemaname = 'pg_catalog' and viewname like 'pg_stat%'" > views.txt
  $Q -c "select count(*) filter (where viewname like 'pg_stat#_%' escape '#') as pg_stat_views, count(*) filter (where viewname like 'pg_statio%') as pg_statio_views, count(*) filter (where viewname like 'pg_stats%') as pg_stats_views from pg_views where schemaname = 'pg_catalog'" >> views.txt
  $Q -c "select relname, relkind from pg_class where relname in ('pg_statistic', 'pg_stats', 'pg_stat_user_tables', 'pg_stat_activity') order by 1" >> views.txt
  $Q -c "select count(*) as pg_stat_get_functions, min(l.lanname) as the_language, count(distinct l.lanname) as languages from pg_proc p join pg_language l on l.oid = p.prolang where p.proname like 'pg_stat_get%' and p.pronamespace = 'pg_catalog'::regnamespace" >> views.txt
  $Q -tAc "select pg_get_viewdef('pg_stat_user_tables'::regclass, true)" | tail -2 >> views.txt
  $Q -tAc "select pg_get_viewdef('pg_stat_all_tables'::regclass, true)" | grep -c "pg_stat_get" >> views.txt
  $Q -c "select name, setting, context from pg_settings where name in ('track_counts', 'track_functions', 'track_io_timing', 'stats_fetch_consistency') order by name" >> views.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5472 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/sv1 -c autovacuum=off" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/sv1 -p 5472 -d postgres"
  $P -tAc "select current_setting('port') || ' ' || current_setting('autovacuum') as a_cluster_of_our_own" > counters.txt
  $P -c "select datname, xact_commit, tup_inserted, stats_reset is null as never_reset from pg_stat_database where datname = 'postgres'" >> counters.txt
  $P -q -c "create table t1 (id int primary key, note text)"
  $P -q -c "insert into t1 select g, 'row ' || g from generate_series(1, 100) g"
  $P -c "select seq_scan, seq_tup_read, idx_scan, n_tup_ins, n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 't1'" >> counters.txt
  $P -c "select count(*) from t1" -c "select seq_scan, seq_tup_read from pg_stat_user_tables where relname = 't1'" >> counters.txt
  $P -c "select seq_scan, seq_tup_read from pg_stat_user_tables where relname = 't1'" >> counters.txt
  $P -c "begin" -c "select count(*) from t1" -c "select seq_scan, seq_tup_read from pg_stat_xact_user_tables where relname = 't1'" -c "select seq_scan from pg_stat_user_tables where relname = 't1'" -c "rollback" >> counters.txt
  $P -q -c "begin" -c "insert into t1 select g, 'gone' from generate_series(1000, 1004) g" -c "rollback"
  sleep 2
  $P -c "select n_tup_ins, n_live_tup, n_dead_tup, (select count(*) from t1) as the_real_count from pg_stat_user_tables where relname = 't1'" >> counters.txt
  $P -tAc "select indexrelname || ' ' || idx_scan || ' ' || (last_idx_scan is null)::text as index_scans_and_never_used from pg_stat_user_indexes where relname = 't1'" > index.txt
  $P -q -c "select id from t1 where id = 5" > /dev/null
  sleep 2
  $P -c "select indexrelname, idx_scan, last_idx_scan is null as never_scanned, idx_tup_read, idx_tup_fetch from pg_stat_user_indexes where relname = 't1'" >> index.txt
  $P -c "select n_mod_since_analyze, n_ins_since_vacuum, last_analyze is null as never_analyzed, analyze_count, vacuum_count from pg_stat_user_tables where relname = 't1'" >> index.txt
  $P -q -c "vacuum analyze t1"
  sleep 2
  $P -c "select n_mod_since_analyze, n_ins_since_vacuum, last_analyze is null as never_analyzed, analyze_count, vacuum_count, total_vacuum_time >= 0 as it_was_timed from pg_stat_user_tables where relname = 't1'" >> index.txt
  $P -c "select seq_scan, n_dead_tup from pg_stat_user_tables where relname = 't1'" >> index.txt
  $P -c "select relname, reltuples from pg_class where relname = 't1'" >> index.txt
  $P -c "select attname, n_distinct, null_frac from pg_stats where tablename = 't1' order by attname" >> index.txt
  $P -tAc "select count(*) as function_rows from pg_stat_user_functions" > off.txt
  $P -q -c "create function f1(x int) returns int language sql immutable as 'select x * 2'"
  $P -c "select f1(2)" -c "select count(*) as rows_in_the_view from pg_stat_user_functions" >> off.txt
  $P -c "set track_functions = 'all'" -c "select f1(2)" -c "show track_functions" >> off.txt
  sleep 2
  $P -c "select funcname, calls, total_time >= 0 as it_was_timed from pg_stat_user_functions" >> off.txt
  $P -c "select seq_scan from pg_stat_user_tables where relname = 't1'" >> off.txt
  $P -c "set track_counts = off" -c "select count(*) from t1" -c "show track_counts" >> off.txt
  sleep 2
  $P -c "select seq_scan from pg_stat_user_tables where relname = 't1'" >> off.txt
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> off.txt
checks:
  - name: "The views and what is under them"
    run: cd /home/learner/lab/sv1 && test -s views.txt && cat views.txt
    expect: |
      46
       pg_stat_views | pg_statio_views | pg_stats_views 
      ---------------+-----------------+----------------
                  34 |               9 |              3
      (1 row)

             relname       | relkind 
      ---------------------+---------
       pg_stat_activity    | v
       pg_stat_user_tables | v
       pg_statistic        | r
       pg_stats            | v
      (4 rows)

       pg_stat_get_functions | the_language | languages 
      -----------------------+--------------+-----------
                         120 | internal     |         1
      (1 row)

         FROM pg_stat_all_tables
        WHERE (schemaname <> ALL (ARRAY['pg_catalog'::name, 'information_schema'::name])) AND schemaname !~ '^pg_toast'::text;
      27
                name           | setting |  context  
      -------------------------+---------+-----------
       stats_fetch_consistency | cache   | user
       track_counts            | on      | superuser
       track_functions         | none    | superuser
       track_io_timing         | off     | superuser
      (4 rows)
  - name: "A counter from nothing to a hundred"
    run: cd /home/learner/lab/sv1 && test -s counters.txt && cat counters.txt
    expect: |
      5472 off
       datname  | xact_commit | tup_inserted | never_reset 
      ----------+-------------+--------------+-------------
       postgres |           3 |            0 | t
      (1 row)

       seq_scan | seq_tup_read | idx_scan | n_tup_ins | n_live_tup | n_dead_tup 
      ----------+--------------+----------+-----------+------------+------------
              1 |            0 |        0 |       100 |        100 |          0
      (1 row)

       count 
      -------
         100
      (1 row)

       seq_scan | seq_tup_read 
      ----------+--------------
              1 |            0
      (1 row)

       seq_scan | seq_tup_read 
      ----------+--------------
              2 |          100
      (1 row)

      BEGIN
       count 
      -------
         100
      (1 row)

       seq_scan | seq_tup_read 
      ----------+--------------
              1 |          100
      (1 row)

       seq_scan 
      ----------
              2
      (1 row)

      ROLLBACK
       n_tup_ins | n_live_tup | n_dead_tup | the_real_count 
      -----------+------------+------------+----------------
             105 |        100 |          5 |            100
      (1 row)
  - name: "An index, a vacuum and the planner"
    run: cd /home/learner/lab/sv1 && test -s index.txt && cat index.txt
    expect: |
      t1_pkey 0 true
       indexrelname | idx_scan | never_scanned | idx_tup_read | idx_tup_fetch 
      --------------+----------+---------------+--------------+---------------
       t1_pkey      |        1 | f             |            1 |             1
      (1 row)

       n_mod_since_analyze | n_ins_since_vacuum | never_analyzed | analyze_count | vacuum_count 
      ---------------------+--------------------+----------------+---------------+--------------
                       100 |                105 | t              |             0 |            0
      (1 row)

       n_mod_since_analyze | n_ins_since_vacuum | never_analyzed | analyze_count | vacuum_count | it_was_timed 
      ---------------------+--------------------+----------------+---------------+--------------+--------------
                         0 |                  0 | f              |             1 |            1 | t
      (1 row)

       seq_scan | n_dead_tup 
      ----------+------------
              4 |          0
      (1 row)

       relname | reltuples 
      ---------+-----------
       t1      |       100
      (1 row)

       attname | n_distinct | null_frac 
      ---------+------------+-----------
       id      |         -1 |         0
       note    |         -1 |         0
      (2 rows)
  - name: "Function statistics and the master switch"
    run: cd /home/learner/lab/sv1 && test -s off.txt && cat off.txt
    expect: |
      0
       f1 
      ----
        4
      (1 row)

       rows_in_the_view 
      ------------------
                      0
      (1 row)

      SET
       f1 
      ----
        4
      (1 row)

       track_functions 
      -----------------
       all
      (1 row)

       funcname | calls | it_was_timed 
      ----------+-------+--------------
       f1       |     1 | t
      (1 row)

       seq_scan 
      ----------
              4
      (1 row)

      SET
       count 
      -------
         100
      (1 row)

       track_counts 
      --------------
       off
      (1 row)

       seq_scan 
      ----------
              4
      (1 row)

      1
```

```task
id: p-stats-reset
title: "Reset a table, a database and the shared counters, then restart and crash"
folder: /home/learner/lab/sv2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sv2
  cd /home/learner/lab/sv2
  rm -f table.txt database.txt shared.txt restart.txt
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd initdb.log lab.log start.log start2.log start3.log stop1.log stop2.log stop3.log
goal: |
  1. Count the functions in pg_catalog whose name begins with pg_stat_reset and print each one with its arguments.
  2. On a cluster of your own on port 5473 with autovacuum off, build a table of fifty rows, scan it, vacuum analyze it, and read seq_scan, n_tup_ins and n_live_tup with reltuples beside them. Reset that one table and read both again.
  3. Read the database row, reset the database, read xact_commit and tup_inserted and the reset time again, and show the reset time is recent.
  4. Reset the background writer, ask for a target that does not exist and let the hint name the seven, reset one SLRU cache by name, reset the input and output counters, then show the archiver has a reset time and that every pg_stat_io row now shares one.
  5. Scan the table once more and record the counter. Stop the cluster cleanly, show the one file it wrote, start it again, and show the counter survived and the file is gone. Then stop it with an immediate stop, show no file was written, start it again, and show the counters and the database reset time are back to nothing, with the recovery line in the log.
hints:
  - 'The two single forms take an oid, so cast the table name with colon colon regclass.'
  - 'An error and its hint go to the terminal, so append with two greater-than signs and then 2 greater-than and 1.'
  - 'A clean stop is pg_ctl stop -m fast and a crash is pg_ctl stop -m immediate.'
  - 'The file the server writes at shutdown is under pg_stat in the data directory.'
solution: |
  cd /home/learner/lab/sv2
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5473 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/sv2 -c autovacuum=off" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/sv2 -p 5473 -d postgres"
  $P -tAc "select count(*) as reset_functions from pg_proc where proname like 'pg_stat_reset%' and pronamespace = 'pg_catalog'::regnamespace" > table.txt
  $P -c "select proname, pg_get_function_arguments(oid) as it_takes from pg_proc where proname like 'pg_stat_reset%' and pronamespace = 'pg_catalog'::regnamespace order by 1" >> table.txt
  $P -q -c "create table t2 (id int primary key, note text)"
  $P -q -c "insert into t2 select g, 'row ' || g from generate_series(1, 50) g"
  $P -q -c "select count(*) from t2" > /dev/null
  $P -q -c "vacuum analyze t2"
  sleep 2
  $P -c "select seq_scan, n_tup_ins, n_live_tup from pg_stat_user_tables where relname = 't2'" >> table.txt
  $P -c "select relname, reltuples from pg_class where relname = 't2'" >> table.txt
  $P -c "select pg_stat_reset_single_table_counters('t2'::regclass)" >> table.txt
  $P -c "select seq_scan, n_tup_ins, n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 't2'" >> table.txt
  $P -c "select relname, reltuples from pg_class where relname = 't2'" >> table.txt
  $P -tAc "select stats_reset is null as never_reset from pg_stat_database where datname = 'postgres'" > database.txt
  $P -c "select xact_commit > 0 as it_has_committed, tup_inserted > 0 as it_has_inserted from pg_stat_database where datname = 'postgres'" >> database.txt
  $P -c "select pg_stat_reset()" >> database.txt
  $P -c "select xact_commit, tup_inserted, stats_reset is null as never_reset from pg_stat_database where datname = 'postgres'" >> database.txt
  $P -c "select stats_reset > now() - interval '5 minutes' as it_was_just_now from pg_stat_database where datname = 'postgres'" >> database.txt
  $P -tAc "select pg_stat_reset_shared('bgwriter') is null as it_returns_nothing" > shared.txt
  $P -c "select pg_stat_reset_shared('nosuchthing')" >> shared.txt 2>&1
  $P -c "select pg_stat_reset_slru('transaction')" >> shared.txt
  $P -c "select pg_stat_reset_shared('io')" >> shared.txt
  $P -c "select stats_reset is not null as it_has_a_reset_time from pg_stat_archiver" >> shared.txt
  $P -c "select count(distinct stats_reset) as one_time_for_every_io_row from pg_stat_io" >> shared.txt
  $P -q -c "select count(*) from t2" > /dev/null
  sleep 2
  $P -tAc "select seq_scan || ' ' || n_live_tup as before_the_stop from pg_stat_user_tables where relname = 't2'" > restart.txt
  pg_ctl -D pgd -m fast stop > stop1.log 2>&1
  ls -1 pgd/pg_stat/ >> restart.txt
  pg_ctl -D pgd -l lab.log -o "-p 5473 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/sv2 -c autovacuum=off" start > start2.log 2>&1
  $P -tAc "select seq_scan || ' ' || n_live_tup as after_a_clean_restart from pg_stat_user_tables where relname = 't2'" >> restart.txt
  ls -1 pgd/pg_stat/ | wc -l >> restart.txt
  pg_ctl -D pgd -m immediate stop > stop2.log 2>&1
  ls -1 pgd/pg_stat/ | wc -l >> restart.txt
  pg_ctl -D pgd -l lab.log -o "-p 5473 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/sv2 -c autovacuum=off" start > start3.log 2>&1
  sleep 2
  $P -tAc "select seq_scan || ' ' || n_live_tup as after_the_crash from pg_stat_user_tables where relname = 't2'" >> restart.txt
  $P -tAc "select stats_reset is null as the_database_row_is_fresh from pg_stat_database where datname = 'postgres'" >> restart.txt
  grep -a -c "not properly shut down" lab.log >> restart.txt
  pg_ctl -D pgd -m fast stop > stop3.log 2>&1
  grep -c "server stopped" stop3.log >> restart.txt
checks:
  - name: "The eight reset functions, and one table"
    run: cd /home/learner/lab/sv2 && test -s table.txt && cat table.txt
    expect: |
      8
                      proname                 |            it_takes            
      ----------------------------------------+--------------------------------
       pg_stat_reset                          | 
       pg_stat_reset_backend_stats            | integer
       pg_stat_reset_replication_slot         | text
       pg_stat_reset_shared                   | target text DEFAULT NULL::text
       pg_stat_reset_single_function_counters | oid
       pg_stat_reset_single_table_counters    | oid
       pg_stat_reset_slru                     | target text DEFAULT NULL::text
       pg_stat_reset_subscription_stats       | oid
      (8 rows)

       seq_scan | n_tup_ins | n_live_tup 
      ----------+-----------+------------
              2 |        50 |         50
      (1 row)

       relname | reltuples 
      ---------+-----------
       t2      |        50
      (1 row)

       pg_stat_reset_single_table_counters 
      -------------------------------------

      (1 row)

       seq_scan | n_tup_ins | n_live_tup | n_dead_tup 
      ----------+-----------+------------+------------
              0 |         0 |          0 |          0
      (1 row)

       relname | reltuples 
      ---------+-----------
       t2      |        50
      (1 row)
  - name: "Resetting a database"
    run: cd /home/learner/lab/sv2 && test -s database.txt && cat database.txt
    expect: |
      f
       it_has_committed | it_has_inserted 
      ------------------+-----------------
       t                | t
      (1 row)

       pg_stat_reset 
      ---------------

      (1 row)

       xact_commit | tup_inserted | never_reset 
      -------------+--------------+-------------
                 2 |            0 | f
      (1 row)

       it_was_just_now 
      -----------------
       t
      (1 row)
  - name: "The shared targets"
    run: cd /home/learner/lab/sv2 && test -s shared.txt && cat shared.txt
    expect: |
      f
      ERROR:  unrecognized reset target: "nosuchthing"
      HINT:  Target must be "archiver", "bgwriter", "checkpointer", "io", "recovery_prefetch", "slru", or "wal".
       pg_stat_reset_slru 
      --------------------

      (1 row)

       pg_stat_reset_shared 
      ----------------------

      (1 row)

       it_has_a_reset_time 
      ---------------------
       t
      (1 row)

       one_time_for_every_io_row 
      ---------------------------
                               1
      (1 row)
  - name: "What a restart keeps and a crash loses"
    run: cd /home/learner/lab/sv2 && test -s restart.txt && cat restart.txt
    expect: |
      1 0
      pgstat.stat
      1 0
      0
      0
      0 0
      t
      1
      1
```

```task
id: p-stats-engines
title: "The cluster wide views, and what the other two engines count"
folder: /home/learner/lab/sv3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sv3
  cd /home/learner/lab/sv3
  rm -f cluster.txt activity.txt mysql.txt sqlite.txt t3.db
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd initdb.log lab.log start.log stop.log
  mysql learner -e "drop table if exists t3" > /dev/null 2>&1
goal: |
  1. On a cluster of your own on port 5474 with autovacuum off, print the row count and the columns of pg_stat_bgwriter, then the columns of pg_stat_checkpointer and of pg_stat_wal.
  2. Count the rows in pg_stat_io with the number of process kinds, objects and contexts, and group the rows by object. Print the eight SLRU names, the archiver row, and the three views that have nothing in them.
  3. Count the columns of pg_stat_activity, show there is no reset column and there is a wait event one, show one function supplies the whole view, count the rows of per backend input and output for your own backend, count the per backend functions, read your own session out of the view, and stop the cluster.
  4. In MySQL, count the performance schema tables and show the engine is off with three of its summary tables empty. Read Com_select at the start of a connection and after one select, count the variables in each scope, count the InnoDB metrics and how many are enabled, and read one enabled and one disabled metric.
  5. Still in MySQL, build a small table, analyze it and read the estimated row count, create a histogram on a column with four buckets, read how many buckets you got, try the same on the primary key, drop the histogram and show none are left. Then in SQLite, show that nothing in the schema and no function and no pragma mentions statistics, count the virtual machine steps of a count, analyze the file and read sqlite_stat1 with and without an index, check the file is sound, and show a fresh file has nothing in it.
hints:
  - 'The columns of a view are rows in pg_attribute, so string_agg them in attnum order.'
  - 'A MySQL session counter starts again on every connection, so pipe three statements into one client.'
  - 'A histogram is a JSON document in information_schema.column_statistics.'
  - 'The shell prints the step count if you put dot stats vmstep before the statement.'
solution: |
  cd /home/learner/lab/sv3
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5474 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/sv3 -c autovacuum=off" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/sv3 -p 5474 -d postgres"
  $P -tAc "select count(*) as rows_in_pg_stat_bgwriter from pg_stat_bgwriter" > cluster.txt
  $P -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_bgwriter'::regclass and attnum > 0" >> cluster.txt
  $P -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_checkpointer'::regclass and attnum > 0" >> cluster.txt
  $P -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_wal'::regclass and attnum > 0" >> cluster.txt
  $P -c "select count(*) as rows_in_pg_stat_io, count(distinct backend_type) as backend_types, count(distinct object) as objects, count(distinct context) as contexts from pg_stat_io" >> cluster.txt
  $P -c "select object, count(*) as rows_for_it from pg_stat_io group by object order by 1" >> cluster.txt
  $P -c "select name from pg_stat_slru order by name" >> cluster.txt
  $P -c "select archived_count, failed_count, last_archived_wal is null as nothing_archived from pg_stat_archiver" >> cluster.txt
  $P -c "select (select count(*) from pg_stat_replication) as replication_rows, (select count(*) from pg_stat_replication_slots) as slot_rows, (select count(*) from pg_stat_database_conflicts where datname = 'postgres') as conflict_rows" >> cluster.txt
  $P -tAc "select count(*) as columns_in_pg_stat_activity from pg_attribute where attrelid = 'pg_stat_activity'::regclass and attnum > 0" > activity.txt
  $P -c "select count(*) filter (where attname = 'stats_reset') as a_reset_column, count(*) filter (where attname = 'wait_event') as a_wait_event_column from pg_attribute where attrelid = 'pg_stat_activity'::regclass and attnum > 0" >> activity.txt
  $P -tAc "select pg_get_viewdef('pg_stat_activity'::regclass, true)" | grep -c "pg_stat_get_activity" >> activity.txt
  $P -c "select count(*) as rows_for_this_backend from pg_stat_get_backend_io(pg_backend_pid())" >> activity.txt
  $P -c "select count(*) as backend_functions from pg_proc where proname like 'pg_stat_get_backend%' and pronamespace = 'pg_catalog'::regnamespace" >> activity.txt
  $P -c "select datname, usename, state from pg_stat_activity where pid = pg_backend_pid()" >> activity.txt
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> activity.txt
  mysql learner -N -e "select count(*) from information_schema.tables where table_schema = 'performance_schema'" > mysql.txt
  mysql learner -e "show variables like 'performance_schema'" >> mysql.txt
  mysql learner -e "select (select count(*) from performance_schema.setup_instruments) as setup_instruments, (select count(*) from performance_schema.events_statements_summary_by_digest) as statement_digests, (select count(*) from performance_schema.table_io_waits_summary_by_table) as table_io_rows" >> mysql.txt
  printf "show session status like 'Com_select';\nselect count(*) from (select 1 as one) x;\nshow session status like 'Com_select';\n" | mysql learner >> mysql.txt
  mysql learner -e "select (select count(*) from performance_schema.session_status) as session_scope, (select count(*) from performance_schema.global_status) as global_scope" >> mysql.txt
  mysql learner -e "select count(*) as innodb_metrics, sum(status = 'enabled') as enabled from information_schema.innodb_metrics" >> mysql.txt
  mysql learner -e "select name, status, case when status = 'disabled' then count else null end as zero_while_disabled from information_schema.innodb_metrics where name in ('dml_inserts', 'dml_reads') order by name" >> mysql.txt
  mysql learner -e "create table t3 (id int primary key, grade char(1))"
  printf "insert into t3 values (1,'a'),(2,'a'),(3,'b'),(4,'c');\n" | mysql learner
  mysql learner -e "analyze table t3" >> mysql.txt
  mysql learner -e "select table_name, table_rows from information_schema.tables where table_schema = 'learner' and table_name = 't3'" >> mysql.txt
  mysql learner -e "analyze table t3 update histogram on grade with 4 buckets" >> mysql.txt
  mysql learner -e "select column_name, json_length(json_extract(histogram, '$.buckets')) as buckets from information_schema.column_statistics where schema_name = 'learner'" >> mysql.txt
  mysql learner -e "analyze table t3 update histogram on id with 4 buckets" >> mysql.txt
  mysql learner -e "analyze table t3 drop histogram on grade" >> mysql.txt
  mysql learner -e "select count(*) as histograms_left from information_schema.column_statistics where schema_name = 'learner'" >> mysql.txt
  mysql learner -e "drop table t3"
  sqlite3 t3.db "create table t3 (id integer primary key, note text)"
  sqlite3 t3.db "insert into t3 select value, 'row ' || value from generate_series(1, 100)"
  sqlite3 t3.db "select count(*) as objects_named_stat from sqlite_schema where name like '%stat%'" > sqlite.txt
  sqlite3 t3.db "select count(*) as functions_named_stat from pragma_function_list where name like '%stat%'" >> sqlite.txt
  sqlite3 t3.db "select count(*) as pragmas_named_stat from pragma_pragma_list where name like '%stat%'" >> sqlite.txt
  sqlite3 t3.db ".stats vmstep" "select count(*) from t3" >> sqlite.txt
  sqlite3 t3.db "analyze"
  sqlite3 t3.db ".schema sqlite_stat1" >> sqlite.txt
  sqlite3 t3.db "select tbl, coalesce(idx, 'the table itself'), stat from sqlite_stat1" >> sqlite.txt
  sqlite3 t3.db "create index t3_i on t3 (note)"
  sqlite3 t3.db "analyze"
  sqlite3 t3.db -table "select tbl, coalesce(idx, 'the table itself') as idx, stat from sqlite_stat1 order by 2" >> sqlite.txt
  sqlite3 t3.db "pragma integrity_check" >> sqlite.txt
  rm -f t3.db
  sqlite3 t3.db "select count(*) as tables_in_a_fresh_file from sqlite_schema" >> sqlite.txt
  rm -f t3.db
  mysql learner -N -e "select count(*) from information_schema.tables where table_schema = 'learner'" >> sqlite.txt
checks:
  - name: "The cluster wide views"
    run: cd /home/learner/lab/sv3 && test -s cluster.txt && cat cluster.txt
    expect: |
      1
      buffers_clean maxwritten_clean buffers_alloc stats_reset
      num_timed num_requested num_done restartpoints_timed restartpoints_req restartpoints_done write_time sync_time buffers_written slru_written stats_reset
      wal_records wal_fpi wal_bytes wal_buffers_full stats_reset
       rows_in_pg_stat_io | backend_types | objects | contexts 
      --------------------+---------------+---------+----------
                       79 |            14 |       3 |        5
      (1 row)

          object     | rows_for_it 
      ---------------+-------------
       relation      |          46
       temp relation |           5
       wal           |          28
      (3 rows)

             name       
      ------------------
       commit_timestamp
       multixact_member
       multixact_offset
       notify
       other
       serializable
       subtransaction
       transaction
      (8 rows)

       archived_count | failed_count | nothing_archived 
      ----------------+--------------+------------------
                    0 |            0 | t
      (1 row)

       replication_rows | slot_rows | conflict_rows 
      ------------------+-----------+---------------
                      0 |         0 |             1
      (1 row)
  - name: "The view that is not a counter"
    run: cd /home/learner/lab/sv3 && test -s activity.txt && cat activity.txt
    expect: |
      22
       a_reset_column | a_wait_event_column 
      ----------------+---------------------
                    0 |                   1
      (1 row)

      1
       rows_for_this_backend 
      -----------------------
                           8
      (1 row)

       backend_functions 
      -------------------
                      15
      (1 row)

       datname  | usename | state  
      ----------+---------+--------
       postgres | learner | active
      (1 row)

      1
  - name: "MySQL: two scopes and a histogram"
    run: cd /home/learner/lab/sv3 && test -s mysql.txt && cat mysql.txt
    expect: |
      114
      Variable_name	Value
      performance_schema	OFF
      setup_instruments	statement_digests	table_io_rows
      0	0	0
      Variable_name	Value
      Com_select	1
      count(*)
      1
      Variable_name	Value
      Com_select	2
      session_scope	global_scope
      336	330
      innodb_metrics	enabled
      314	74
      name	status	zero_while_disabled
      dml_inserts	enabled	NULL
      dml_reads	disabled	0
      Table	Op	Msg_type	Msg_text
      learner.t3	analyze	status	OK
      TABLE_NAME	TABLE_ROWS
      t3	4
      Table	Op	Msg_type	Msg_text
      learner.t3	histogram	status	Histogram statistics created for column 'grade'.
      COLUMN_NAME	buckets
      grade	3
      Table	Op	Msg_type	Msg_text
      learner.t3	histogram	Error	The column 'id' is covered by a single-part unique index.
      Table	Op	Msg_type	Msg_text
      learner.t3	histogram	status	Histogram statistics removed for column 'grade'.
      histograms_left
      0
  - name: "SQLite: no counters at all"
    run: cd /home/learner/lab/sv3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      0
      0
      0
      100
      VM-steps: 9
      CREATE TABLE sqlite_stat1(tbl,idx,stat);
      t3|the table itself|100
      +-----+------+-------+
      | tbl | idx  | stat  |
      +-----+------+-------+
      | t3  | t3_i | 100 1 |
      +-----+------+-------+
      ok
      0
      0
```
