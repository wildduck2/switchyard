---
id: pg-stat-statements
title: "pg_stat_statements"
summary: "The library that has to be loaded before the extension can be read, the fifty-two columns it keeps, the one row a normalized statement gets, and the three rankings of one workload that give three different answers."
minutes: 55
objectives:
  - Tell the library apart from the extension and read the symptom of each one missing
  - Map the fifty-two columns of the view onto the eight kinds of thing they count
  - Account for the single row a normalized statement gets and for what normalization throws away
  - Rank a workload by total time, by calls and by mean and say what each ranking answers
  - Control what is tracked, reset only what you meant to, and know what happens at the cap
---

Everything in this part of the course so far has been about one statement at a time. You had a query, you asked the planner what it intended to do with it, and you measured it. This module is about the other direction: a server is running, something is slow, and nobody has told you which statement it is.

The first tool for that is `pg_stat_statements`, which keeps one row per statement the server has executed, with counters for how often, how long, how many rows and how many blocks. It is the single most useful thing you can install on a database you have to look after, and it is not installed by default, for reasons the first section makes clear.

Start with what the server is loading.
```console runnable
$ psql -tAq -c "show shared_preload_libraries" | sed 's/^$/(nothing)/'
(nothing)
```

Nothing. This server loads no extra libraries at startup, which is the state a freshly installed PostgreSQL is in, and it is the reason the rest of this section exists. The extension itself is already on the machine, as a control file and a set of SQL scripts, which the catalog of available extensions reports.

```console runnable
$ psql -c "select name, default_version, comment from pg_available_extensions where name = 'pg_stat_statements'"
        name        | default_version |                                comment                                 
--------------------+-----------------+------------------------------------------------------------------------
 pg_stat_statements | 1.12            | track planning and execution statistics of all SQL statements executed
(1 row)
```

That is the description from the control file, and the version of the SQL script that would run. Nothing in it is loaded yet. The usual next step is the one the module on [[extensions]] teaches, and on this server it works.

```console runnable
$ psql -c "create extension pg_stat_statements"
CREATE EXTENSION
```

`CREATE EXTENSION`, no complaint. If you stop here you have a server that looks instrumented and records nothing, which is the first trap of the lesson, and the view says why.

```console runnable
$ psql -c "select count(*) from pg_stat_statements"
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

The error is the whole design in one line. `pg_stat_statements` is not a view over something the server already keeps. It is a C library that has to be in the server's address space before the first backend starts, because it hooks the executor and keeps its counters in shared memory that has to be sized at startup. What `CREATE EXTENSION` made is the SQL wrapper around a library that is not there.

The obvious thing to try next does not help either.

```console runnable
$ psql -c "load 'pg_stat_statements'" -c "select count(*) from pg_stat_statements"
LOAD
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

`LOAD` succeeded, and the view still refuses. The library will load into one backend on demand and then tell you it is in the wrong place, because its hooks and its shared memory have to be installed before the postmaster finishes starting. There is no way to turn this feature on without restarting the server, and no amount of session-level cleverness changes that.

While the library is absent there is one diagnostic worth knowing, because it works from any session and does not depend on the extension existing at all.

```console runnable
$ psql -tAq -c "select count(*) as settings_from_the_library from pg_settings where name like 'pg_stat_statements%'"
0
```

A library that is loaded registers its own settings. Five of them, on this one, and none of them exist yet. So on a server where somebody swears the extension is installed and nothing is ever recorded, the count of settings whose name begins with the library's name is the first thing to look at: zero means the library was never loaded, whatever the catalog says about the extension.

Now install it properly. The setting is `shared_preload_libraries`, it is written with `ALTER SYSTEM` the way the module on [[configuration]] describes, and the extension gets dropped first so that the rest of the section can show the two halves arriving separately.

```console runnable
$ psql -c "drop extension pg_stat_statements" -c "alter system set shared_preload_libraries = 'pg_stat_statements'" -c "select pg_reload_conf()"
DROP EXTENSION
ALTER SYSTEM
 pg_reload_conf 
----------------
 t
(1 row)
```

`ALTER SYSTEM` wrote the line into the automatic configuration file and the reload told the server to re-read it. Read the setting from a new session.

```console runnable
$ psql -c "select coalesce(nullif(setting, ''), '(nothing)') as running_value, context, pending_restart from pg_settings where name = 'shared_preload_libraries'"
 running_value |  context   | pending_restart 
---------------+------------+-----------------
 (nothing)     | postmaster | t
(1 row)
```

Three columns, each saying a different thing. The running value is still nothing, because the postmaster context means the value in use was fixed when the server started. The context itself is `postmaster`, which is the formal statement of that. And `pending_restart` is true, which is the server telling you that the configuration file and the running server now disagree and that only a restart will settle it.

So restart it.

```console runnable
$ sudo pg_ctlcluster 18 main restart && psql -c "select setting, context, pending_restart from pg_settings where name = 'shared_preload_libraries'" && psql -tAq -c "select count(*) as settings_from_the_library from pg_settings where name like 'pg_stat_statements%'"
      setting       |  context   | pending_restart 
--------------------+------------+-----------------
 pg_stat_statements | postmaster | f
(1 row)

5
```

The running value is the library, `pending_restart` is back to false, and the count of settings is five. The library is loaded. What is not there is the extension, because it was dropped two steps ago, and the view says so in a completely different voice.

```console runnable
$ psql -c "select count(*) from pg_stat_statements"
ERROR:  relation "pg_stat_statements" does not exist
LINE 1: select count(*) from pg_stat_statements
                             ^
```

That is a missing relation, not a missing library. The two halves fail in two distinguishable ways, which is worth holding on to: `must be loaded via shared_preload_libraries` means the extension exists and the library does not, and `relation pg_stat_statements does not exist` means the library is there and nobody has created the extension in this database. The second one is per database, since an extension is a database-local object while the library is server-wide.

```console runnable
$ psql -c "create extension pg_stat_statements" -c "select extname, extversion from pg_extension where extname = 'pg_stat_statements'"
CREATE EXTENSION
      extname       | extversion 
--------------------+------------
 pg_stat_statements | 1.12
(1 row)
```

Both halves are now in place. Everything else in this lesson reads that view.

## The five settings the library brought

```console runnable
$ psql -c "select name, setting, context from pg_settings where name like 'pg_stat_statements%' order by name"
               name                | setting |  context   
-----------------------------------+---------+------------
 pg_stat_statements.max            | 5000    | postmaster
 pg_stat_statements.save           | on      | sighup
 pg_stat_statements.track          | top     | superuser
 pg_stat_statements.track_planning | off     | superuser
 pg_stat_statements.track_utility  | on      | superuser
(5 rows)
```

Five settings, and the context column is the interesting part of this table.

`pg_stat_statements.max` is the number of statements the view will hold and it is `postmaster`, which means changing it is another restart, for the same reason the library is: the entries live in shared memory sized at startup. The section on the cap below spends the restart.

`pg_stat_statements.save` is `sighup`, so a reload is enough, and it decides whether the counters are written to disk at shutdown and read back at startup.

The three `track` settings are `superuser`, which means any superuser can change them for a session or for the server without a restart, and they decide what is recorded: `track` is `top` by default and takes `none`, `top` or `all`, `track_planning` is off, and `track_utility` is on.

Those five are the whole configuration surface. There is no per table setting, no per role setting, and no way to ask it to record only slow statements, which is a difference from the slow query log two lessons from now and the reason both exist.

## Fifty-two columns

```console runnable
$ psql -tAq -c "select count(*) as columns_in_the_view from information_schema.columns where table_name = 'pg_stat_statements'"
52
```

Fifty-two is a lot of columns to meet at once, and they fall into eight groups.

```console runnable
$ psql -c "select case when column_name in ('userid','dbid','toplevel','queryid','query') then '1 which statement' when column_name like '%plan_time' or column_name = 'plans' then '2 planning' when column_name in ('calls','rows') or column_name like '%exec_time' then '3 execution' when column_name like '%blk%' then '4 blocks' when column_name like 'wal%' then '5 wal' when column_name like 'jit%' then '6 jit' when column_name like 'parallel%' then '7 parallel' else '8 since when' end as part, count(*) as columns from information_schema.columns where table_name = 'pg_stat_statements' group by 1 order by 1"
       part        | columns 
-------------------+---------
 1 which statement |       5
 2 planning        |       6
 3 execution       |       7
 4 blocks          |      16
 5 wal             |       4
 6 jit             |      10
 7 parallel        |       2
 8 since when      |       2
(8 rows)
```

The first five say which statement the row is about: `userid` and `dbid` are who ran it and where, `toplevel` says whether it was executed directly or from inside something else, `queryid` is the hash the server computes from the parsed statement, and `query` is the text.

The six planning columns are a count of plans and five numbers about planning time, all of which stay at zero unless `track_planning` is turned on.

The seven execution columns are the ones you came for: `calls`, `rows`, and the total, minimum, maximum, mean and standard deviation of execution time.

The sixteen block columns count buffers, split by shared, local and temporary, and by hit, read, dirtied and written, with a read and write time for each kind. The lesson on cache and I/O statistics in this module takes them apart.

The four WAL columns count what the statement wrote to the write-ahead log, which is how you find the statements responsible for a server's write volume.

The ten JIT columns are the ones the module on [[parallel-query-and-jit]] used to find statements paying the compiler for nothing.

The two parallel columns are new enough to be worth knowing about: `parallel_workers_to_launch` and `parallel_workers_launched`, which turn the planned-against-launched comparison from a single plan into a per statement total.

And the last two are timestamps: `stats_since` is when this row started counting and `minmax_stats_since` is when its minimum and maximum were last cleared, which the section on resetting explains.

## One row per statement, with the constants gone

The counters are per statement, and what counts as one statement is the single most important thing to understand about this view. Write fifty lookups of fifty different rows.

```console runnable
$ seq 1 50 | awk '{print "select amount from ms_a where id = " $1 * 11 ";"}' > fifty.sql && wc -l < fifty.sql
50
```

Fifty separate statements in a file, no two of them the same text. Run them and look.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" && psql -tAq -f fifty.sql | wc -l && psql -c "select calls, rows, query from pg_stat_statements where query like 'select amount from ms_a%'"
t
50
 calls | rows |                 query                 
-------+------+---------------------------------------
    50 |   50 | select amount from ms_a where id = $1
(1 row)
```

One row. Fifty calls, fifty rows, and a text with `$1` where the constant was. The server computes the identity of a statement from its parsed form with the constants replaced by placeholders, which is what makes the view useful: a statement run with ten thousand different parameter values is one line in your report rather than ten thousand.

The identity is the parse tree, not the text, and the next three blocks are three ways of proving that.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select count(*) from ms_a" -c "SELECT COUNT(*) FROM ms_a" -c "select  count(*)   from   ms_a" && psql -c "select count(distinct queryid) as ids, sum(calls) as calls, min(query) as text_the_view_kept from pg_stat_statements where query ilike '%count(*)%ms_a%'"
t
200000
200000
200000
 ids | calls |    text_the_view_kept     
-----+-------+---------------------------
   1 |     3 | select count(*) from ms_a
(1 row)
```

Three spellings, one of them shouting, one of them with extra whitespace. One row, three calls, and the text the view kept is the first spelling it saw, which is worth remembering when the text in the view does not look like the text in your application: it is one of the forms, not a canonical one.

A list of constants is normalized too, which has not always been true.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select count(*) from ms_a where id in (1,2,3)" -c "select count(*) from ms_a where id in (1,2,3,4)" && psql -c "select calls, query from pg_stat_statements where query like '%id in%'"
t
3
4
 calls |                         query                         
-------+-------------------------------------------------------
     2 | select count(*) from ms_a where id in ($1 /*, ... */)
(1 row)
```

A list of three values and a list of four are the same statement, and the text says so with `$1` followed by a comment standing in for the rest. Before this was added, a query built by an application with a variable number of values in an `IN` list produced a new row for every length, which was the fastest known way to fill the view with rubbish.

The last one is the surprising one.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select 1 as c1" -c "select 1 as c2" -c "select 1" && psql -c "select calls, query from pg_stat_statements where query like '%as c1'"
t
1
1
1
 calls |      query      
-------+-----------------
     3 | select $1 as c1
(1 row)
```

A column alias is not part of the identity. Three statements, one of which does not even have an alias, and the view holds one row with three calls under the first alias it saw. The parse tree the hash is computed from does not include the output column names, so renaming a column in a report does not give you a new row to watch, and finding a statement by the alias you changed last week will not work.

What does split a row is the user who ran it.

```console runnable
$ psql -c "create role ms_reader" -c "grant select on ms_a to ms_reader"
CREATE ROLE
GRANT
```

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select count(*) from ms_a" -c "set role ms_reader" -c "select count(*) from ms_a" && psql -c "select r.rolname, s.calls, s.query from pg_stat_statements s join pg_roles r on r.oid = s.userid where s.query = 'select count(*) from ms_a' order by r.rolname"
t
200000
200000
  rolname  | calls |           query           
-----------+-------+---------------------------
 learner   |     1 | select count(*) from ms_a
 ms_reader |     1 | select count(*) from ms_a
(2 rows)
```

Two rows, same text, one per role, because `userid` is part of the key. On a server where one application role does the work this never matters. On a server where a reporting role and an application role run the same statements it matters a great deal, since the same query can be fast for one and slow for the other for reasons the module on [[roles-and-security]] covers, and the view keeps them apart for you.

## What the counters actually count

Run one statement three times and look at the timing columns.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select sum(amount) from ms_a" -c "select sum(amount) from ms_a" -c "select sum(amount) from ms_a" && psql -x -c "select calls, rows, total_exec_time, min_exec_time, max_exec_time, mean_exec_time, stddev_exec_time from pg_stat_statements where query = 'select sum(amount) from ms_a'" | sed -E 's/[0-9]+\.[0-9]+/N/g'
t
99900000
99900000
99900000
-[ RECORD 1 ]----+-------------------
calls            | 3
rows             | 3
total_exec_time  | N
min_exec_time    | N
max_exec_time    | N
mean_exec_time   | N
stddev_exec_time | N
```

The millisecond figures differ in every run, which is why the command above replaces them, and the shape is what to read: one row for the statement, `calls` at three, `rows` at three because an aggregate returns one row per call, and five numbers about execution time. `total_exec_time` is the sum, which is what you rank by when you want to know where the server's time goes. `mean_exec_time` is that divided by calls. `min` and `max` are the best and worst single execution ever recorded for this row, and `stddev` is how much the calls varied, which is the only hint the view gives you that a statement with a comfortable mean sometimes takes a hundred times longer.

The block counters are exact rather than statistical, and they are the easiest column in the view to check against something you already know.

```console runnable
$ psql -tAq -c "select pg_prewarm('ms_a') as blocks_prewarmed" -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select sum(amount) from ms_a" && psql -c "select s.shared_blks_hit, c.relpages, s.shared_blks_hit = c.relpages as every_page_once, s.shared_blks_read as read_from_a_disk from pg_stat_statements s, pg_class c where c.relname = 'ms_a' and s.query = 'select sum(amount) from ms_a'"
5715
t
99900000
 shared_blks_hit | relpages | every_page_once | read_from_a_disk 
-----------------+----------+-----------------+------------------
            5715 |     5715 | t               |                0
(1 row)
```

The table was prewarmed, so every page it needed was already in the buffer cache, and the statement recorded a hit for each one: five thousand seven hundred and fifteen buffer hits against five thousand seven hundred and fifteen pages in the table, nothing read from a disk. That is the number the module on [[query-tuning]] taught you to get from a plan with buffers on, except that here it is accumulated per statement across every call, which is how you find the statement that is reading the most without reading a single plan.

## Three rankings of one workload

Build a workload with three different shapes in it: one big aggregate, one small count, and the fifty lookups from earlier.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select sum(amount) from ms_a" -c "select count(*) from ms_s" && psql -tAq -f fifty.sql | wc -l
t
99900000
20000
50
```

Fifty-two calls in total, three rows in the view. Rank them by the column everybody ranks by first.

```console runnable
$ psql -c "select row_number() over (order by total_exec_time desc) as rank, calls, query from pg_stat_statements where query not like '%pg_stat_statements%' order by total_exec_time desc"
 rank | calls |                 query                 
------+-------+---------------------------------------
    1 |     1 | select sum(amount) from ms_a
    2 |     1 | select count(*) from ms_s
    3 |    50 | select amount from ms_a where id = $1
(3 rows)
```

The aggregate over two hundred thousand rows is first, the small count is second, and the fifty lookups together come last. That ranking answers the question where did the server's time go, and it is the right question when you are looking for something to fix.

The same three rows, by calls.

```console runnable
$ psql -c "select row_number() over (order by calls desc) as rank, calls, query from pg_stat_statements where query not like '%pg_stat_statements%' order by calls desc"
 rank | calls |                 query                 
------+-------+---------------------------------------
    1 |    50 | select amount from ms_a where id = $1
    2 |     1 | select sum(amount) from ms_a
    3 |     1 | select count(*) from ms_s
(3 rows)
```

The order is reversed, and this ranking answers a different question: what is this server mostly doing. A statement at the top of this list with a small mean is not a problem, but it is a constraint, because anything you make it do, it does fifty times, and because a tenth of a millisecond saved on it is worth more than a second saved on the report that runs at midnight.

Ranking by mean time gives the same answer as the total here, since every row has either one call or fifty of nearly identical work, and the two rankings only separate on a real server where a statement called ten thousand times has a mean worth looking at. The useful way to read a list of totals is as a share.

```console runnable
$ psql -c "select query, total_exec_time > 0.8 * sum(total_exec_time) over () as more_than_four_fifths_of_the_time from pg_stat_statements where query not like '%pg_stat_statements%' order by total_exec_time desc limit 1"
            query             | more_than_four_fifths_of_the_time 
------------------------------+-----------------------------------
 select sum(amount) from ms_a | t
(1 row)
```

One statement, more than four fifths of the recorded time. On a real server that sentence is the one you want: when the top statement holds most of the total, you have one thing to fix, and when the top twenty statements hold a twentieth each, you have a server that is simply busy and no single fix.

## What it is told to track

The `track` setting decides whether anything is recorded at all, and `none` is a real setting that somebody may have left behind.

```console runnable
$ psql -tAq -c "set pg_stat_statements.track = 'none'" -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select count(*) from ms_a" -c "select count(*) as rows_recorded from pg_stat_statements where query = 'select count(*) from ms_a'"
t
200000
0
```

The statement ran, the view holds nothing about it. That combination is worth recognising because it is indistinguishable from a quiet server if you do not check the setting. The default records it.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select count(*) from ms_a" -c "select count(*) as rows_recorded from pg_stat_statements where query = 'select count(*) from ms_a'"
t
200000
1
```

Utility statements are recorded too, by default, which surprises people who expect a statement view to hold queries.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "create table ms_t (id int)" -c "drop table ms_t" -c "vacuum ms_s" && psql -c "select calls, query from pg_stat_statements where query like 'create%' or query like 'drop%' or query like 'vacuum%' order by query"
t
 calls |           query            
-------+----------------------------
     1 | create table ms_t (id int)
     1 | drop table ms_t
     1 | vacuum ms_s
(3 rows)
```

Three rows for three pieces of work that are not queries at all: a `CREATE TABLE`, a `DROP TABLE` and a `VACUUM`. That is on by default and it is usually what you want, since a server spending its time on utility statements is a thing you would like to see. Turning it off removes them.

```console runnable
$ psql -tAq -c "set pg_stat_statements.track_utility = off" -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "create table ms_t2 (id int)" -c "drop table ms_t2" -c "select count(*) as utility_rows from pg_stat_statements where query like 'create%' or query like 'drop%'"
t
0
```

Planning is the other half that is off by default.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select count(*) from ms_s" -c "select plans, calls from pg_stat_statements where query = 'select count(*) from ms_s'"
t
20000
0|1
```

One call, no plans, which does not mean the statement was never planned. It means nobody asked for planning to be counted.

```console runnable
$ psql -tAq -c "set pg_stat_statements.track_planning = on" -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select count(*) from ms_s" -c "select plans, calls from pg_stat_statements where query = 'select count(*) from ms_s'"
t
20000
1|1
```

With `track_planning` on, the same statement reports one plan for one call, and the five planning time columns start filling. It is off by default because counting planning takes a lock on the entry for every plan, which on a workload of short statements planned constantly is measurable, and the module on [[query-tuning]] has the better tool when you suspect planning time specifically.

The last of the three decides whether statements inside other statements get their own row.

```console runnable
$ psql -q -c "create function ms_f() returns bigint language sql as 'select count(*) from ms_a'" && psql -tAq -c "set pg_stat_statements.track = 'all'" -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select ms_f()" && psql -c "select toplevel, calls, query from pg_stat_statements where query like '%ms_f%' or query = 'select count(*) from ms_a' order by toplevel desc"
t
200000
 toplevel | calls |           query           
----------+-------+---------------------------
 t        |     1 | select ms_f()
 f        |     1 | select count(*) from ms_a
(2 rows)
```

With `track` set to `all`, a call of a function appears twice: the call itself with `toplevel` true, and the statement inside the function body with `toplevel` false. That is how you find out that a cheap looking call is doing something expensive, and the module on [[functions-and-procedures]] is where functions with bodies worth watching come from.

The default hides the inside.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select ms_f()" && psql -c "select toplevel, calls, query from pg_stat_statements where query like '%ms_f%' or query = 'select count(*) from ms_a' order by toplevel desc"
t
200000
 toplevel | calls |     query     
----------+-------+---------------
 t        |     1 | select ms_f()
(1 row)
```

One row, the call, and nothing about what it did. `top` is the default because a server full of nested statements can double or triple the number of entries, and the cap at the end of this lesson is what that costs.

## Resetting, and resetting less

The function that clears the counters takes four arguments, all of them optional.

```console runnable
$ psql -tAq -c "select pg_get_function_arguments(oid) as reset_takes from pg_proc where proname = 'pg_stat_statements_reset'"
userid oid DEFAULT 0, dbid oid DEFAULT 0, queryid bigint DEFAULT 0, minmax_only boolean DEFAULT false
```

`userid`, `dbid` and `queryid` each default to zero meaning all of them, so a bare call clears everything, and any combination of the three clears a subset. Build two statements and clear one.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select count(*) from ms_s" -c "select sum(amount) from ms_a" -c "select count(*) as statements_recorded from pg_stat_statements"
t
20000
99900000
3
```

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset(0, 0, (select queryid from pg_stat_statements where query = 'select count(*) from ms_s')) is not null as one_statement_cleared" && psql -c "select calls, query from pg_stat_statements where query in ('select count(*) from ms_s', 'select sum(amount) from ms_a')"
t
 calls |            query             
-------+------------------------------
     1 | select sum(amount) from ms_a
(1 row)
```

Two statements before, one after. Clearing a single statement's row by its `queryid` is the form to reach for when you have made a change to one query and want to watch it from zero without losing the baseline for everything else.

The fourth argument is newer and finer.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select sum(amount) from ms_a" -c "select sum(amount) from ms_a" > /dev/null && psql -c "select calls, min_exec_time > 0 as has_a_minimum, max_exec_time > 0 as has_a_maximum, minmax_stats_since > stats_since as minmax_is_newer from pg_stat_statements where query = 'select sum(amount) from ms_a'"
 calls | has_a_minimum | has_a_maximum | minmax_is_newer 
-------+---------------+---------------+-----------------
     2 | t             | t             | f
(1 row)
```

Two calls, a minimum and a maximum, and `minmax_stats_since` equal to `stats_since` because nothing has been cleared separately yet. Now clear only the minimum and the maximum.

```console runnable
$ psql -tAq -c "select pg_stat_statements_reset(0, 0, 0, true) is not null as minmax_cleared" && psql -c "select calls, min_exec_time > 0 as has_a_minimum, max_exec_time > 0 as has_a_maximum, minmax_stats_since > stats_since as minmax_is_newer from pg_stat_statements where query = 'select sum(amount) from ms_a'"
t
 calls | has_a_minimum | has_a_maximum | minmax_is_newer 
-------+---------------+---------------+-----------------
     2 | f             | f             | t
(1 row)
```

The calls are still two, the minimum and the maximum are gone, and `minmax_stats_since` is now newer than `stats_since`. That is the form for a monitoring system that wants the worst case since the last check without throwing away the totals it has been accumulating all week, and the two timestamps are there so that a reading can say how long a window it covers. A row whose `stats_since` is two minutes old is not evidence that the server is quiet.

## The cap, and what survives a restart

The view holds a fixed number of statements.

```console runnable
$ psql -tAq -c "show pg_stat_statements.max"
5000
```

Five thousand, which is a lot for an application with a hundred queries and not very many for one that builds SQL by string concatenation. The setting is `postmaster` context, so proving what happens at the cap costs a restart.

```console runnable
$ psql -q -c "alter system set pg_stat_statements.max = 100" && sudo pg_ctlcluster 18 main restart && psql -tAq -c "show pg_stat_statements.max"
100
```

A hundred is the smallest value it accepts. Now give it more statements than that, and they have to be genuinely different statements rather than the same shape with different constants, which after the normalization section you know how to arrange: a hundred and fifty different numbers of additions is a hundred and fifty different parse trees.

```console runnable
$ seq 1 150 | awk '{s="1"; for (i = 1; i < $1; i++) s = s"+1"; print "select " s ";"}' > many.sql && wc -l < many.sql && psql -tAq -c "select pg_stat_statements_reset() is not null as counters_cleared" > /dev/null && psql -q -f many.sql > /dev/null && psql -c "select count(*) <= 100 as at_the_cap, (select dealloc > 0 from pg_stat_statements_info) as something_was_evicted from pg_stat_statements"
150
 at_the_cap | something_was_evicted 
------------+-----------------------
 t          | t
(1 row)
```

The view is at or under its cap and the information view says something was evicted. When the table is full, the least recently used entries are thrown away in blocks, so the counters you lose are the ones nobody has run lately, which is the sensible choice and still a loss: a statement that ran a thousand times this morning and nothing since can vanish before you look. The `dealloc` counter is the one to watch. A server whose `dealloc` grows all day has a workload wider than the cap, and the answer is either a bigger cap or an application that uses parameters.

Put the cap back.

```console runnable
$ psql -q -c "alter system reset pg_stat_statements.max" && sudo pg_ctlcluster 18 main restart && psql -tAq -c "show pg_stat_statements.max"
5000
```

The other thing the information view and the two timestamps hint at is that the counters are not only in memory.

```console runnable
$ psql -tAq -c "show pg_stat_statements.save" -c "select pg_stat_statements_reset() is not null as counters_cleared" -c "select sum(amount) from ms_a" -c "select calls from pg_stat_statements where query = 'select sum(amount) from ms_a'"
on
t
99900000
1
```

One call recorded, `save` on. The statistics directory is empty while the server runs, because the counters live in shared memory, and the file appears when the server shuts down.

```console runnable
$ sudo ls /var/lib/postgresql/18/main/pg_stat/ | wc -l && sudo pg_ctlcluster 18 main stop && sudo ls /var/lib/postgresql/18/main/pg_stat/
0
pg_stat_statements.stat
pgstat.stat
```

Two files, one of them the saved statement counters. Start the server again and the row is still there.

```console runnable
$ sudo pg_ctlcluster 18 main start && psql -tAq -c "select calls from pg_stat_statements where query = 'select sum(amount) from ms_a'"
1
```

One call, the same row, across a stop and a start. That is `pg_stat_statements.save` doing its job, and it is worth knowing in both directions: a restart does not give you a clean slate unless you ask for one, and a server that crashed rather than stopped cleanly loses the file and starts empty.

## What it does not tell you

It does not tell you when. Every number in the view is a total since `stats_since`, so a statement that was slow for ten minutes this morning and fine since is an average that hides the ten minutes. The way to get a time series out of it is to read it on a schedule and subtract, which is what every monitoring system built on it does.

It does not tell you the values. The constants are gone and `$1` is not a parameter you can recover, so the view will tell you that a statement is slow and never which argument made it slow. The slow query log two lessons from now is the tool that keeps the values.

It does not tell you the plan. Two executions of one statement with different parameters can get different plans, and the view adds their times together without a hint that it happened.

And an average is an average. A mean of two milliseconds over a hundred thousand calls is consistent with ninety-nine thousand calls at one millisecond and a thousand at a hundred, which is why `max_exec_time` and `stddev_exec_time` are worth reading next to the mean, and why PostgreSQL's lack of percentiles here is a real gap. The next engine has them.

## MySQL

MySQL's equivalent is a table in the performance schema rather than an extension, and it is wider than PostgreSQL's view.

```console runnable
$ mysql learner -e "select count(*) as digest_columns from information_schema.columns where table_schema = 'performance_schema' and table_name = 'events_statements_summary_by_digest'"
digest_columns
39
```

Thirty-nine columns, keyed by a digest of the normalized statement, which is the same idea as `queryid` with a different hash. The columns include `COUNT_STAR` for calls, `SUM_TIMER_WAIT` and its minimum, maximum and average, `SUM_ROWS_SENT` and `SUM_ROWS_EXAMINED`, counters for temporary tables and full scans and sorts, `FIRST_SEEN` and `LAST_SEEN` timestamps that PostgreSQL has no equivalent of in this view, three percentiles in `QUANTILE_95`, `QUANTILE_99` and `QUANTILE_999`, and `QUERY_SAMPLE_TEXT`, which keeps one real statement with its real values next to the normalized form. That last pair is exactly what the previous section said PostgreSQL does not give you.

None of it is collecting anything on this machine.

```console runnable
$ mysql learner -e "select @@performance_schema as performance_schema, @@max_digest_length as max_digest_length, @@performance_schema_digests_size as digests_size"
performance_schema	max_digest_length	digests_size
0	1024	0
```

The performance schema is off, which takes the digest table with it, and `performance_schema_digests_size` reads zero for the same reason. It cannot be turned on from a session.

```console runnable
$ mysql learner -e "set global performance_schema = on"
ERROR 1238 (HY000) at line 1: Variable 'performance_schema' is a read only variable
```

Read only, like `shared_preload_libraries` and for the same kind of reason: the instrumentation allocates its memory at startup. The difference is where the decision is written.

```console runnable
$ grep -n "performance_schema" /etc/mysql/conf.d/sandbox.cnf
9:performance_schema = OFF
```

A line in a configuration file, and a restart of the server to make it take effect. It is off here because the performance schema costs a few hundred megabytes of memory that this sandbox would rather spend on the databases, and on a real MySQL server it is on by default, which is the one place MySQL is friendlier than PostgreSQL in this lesson: there is nothing to install, and the thing you have to do is only not to turn it off.

With it off, the table is present and empty.

```console runnable
$ mysql learner -e "select count(*) as digest_rows from performance_schema.events_statements_summary_by_digest"
digest_rows
0
```

Zero rows and no error, which is a trap of the same shape as PostgreSQL's `track = none`: a monitoring query that reads this table gets an empty answer rather than a complaint, and an empty answer looks like a quiet server. Checking `@@performance_schema` before believing a digest report is the MySQL habit that corresponds to counting the library's settings in PostgreSQL.

What MySQL does have, when it is on, is ready-made reporting on top of the raw table.

```console runnable
$ mysql learner -e "select count(*) as statement_views from information_schema.views where table_schema = 'sys' and table_name like '%statement%' and table_name not like 'x\$%'"
statement_views
10
```

Ten views in the `sys` schema whose names begin with statement, including `statement_analysis`, which is the digest table sorted by total latency with the times formatted, and `statements_with_full_table_scans` and `statements_with_sorting` and `statements_with_temp_tables`, which are the questions you would otherwise write by hand against `pg_stat_statements`. PostgreSQL ships the counters and leaves the queries to you.

## SQLite

SQLite has nothing of the kind, and the reason is structural rather than an omission.

```console runnable
$ sqlite3 ms.db "select count(*) as pragmas_about_statements from pragma_pragma_list() where name like '%stat%'"
0
```

No pragma about statements, because there is no server for a statement table to live in. Every connection is a library inside somebody's process, and a table of statements accumulated across connections would have nowhere to be.

What it has instead is per statement reporting in the shell, for the statement you just ran. One of them is not in this build.

```console runnable
$ sqlite3 -cmd ".scanstats on" ms.db "select count(*) from t where amount < 900;"
Warning: .scanstats not available in this build.
180000
```

`.scanstats` wants a compile-time option that this library was not built with, and says so before answering the query anyway. The other one works.

```console runnable
$ sqlite3 -cmd ".stats on" ms.db "select count(*) from t where amount < 900;" 2>&1 | grep -E "Page cache hits|Page cache misses|Fullscan Steps|Sort Operations"
Page cache hits:                     2
Page cache misses:                   533
Fullscan Steps:                      199999
Sort Operations:                     0
```

Those four lines are about the statement that just ran: two page cache hits, five hundred and thirty-three misses, and a hundred and ninety-nine thousand nine hundred and ninety-nine full scan steps, which is the row count of the table less one and the clearest possible statement that the query read everything. No sorting happened.

That is per statement, printed once, kept nowhere. The C library has `sqlite3_stmt_status` for an application that wants the same numbers for its own prepared statements, and the honest summary is that monitoring SQLite means instrumenting the program that uses it, because there is nothing else to ask.
## What to remember

`CREATE EXTENSION pg_stat_statements` succeeds on a server that never loaded the library, and then every read of the view fails. Creating the extension is half the job.

The library has to be in `shared_preload_libraries` when the postmaster starts, because it hooks the executor and its entries live in shared memory sized at startup. `LOAD` does not help and nothing but a restart will do.

The two halves fail in two distinguishable ways. A message naming `shared_preload_libraries` means the library is missing; `relation "pg_stat_statements" does not exist` means the library is there and the extension is not, in this database.

The diagnostic that works from a session which cannot read the view is a count of `pg_settings` rows whose name begins with the library's name. Zero means it was never loaded, whatever the extension catalog says. Five means it was.

The five settings are a cap that needs a restart, a `save` that needs a reload, and three `track` settings any superuser can change for a session.

The view has fifty-two columns: five that say which statement, six about planning, seven about execution time, sixteen about buffers, four about the write-ahead log, ten about the compiler, two about parallel workers, and two timestamps.

The identity of a statement is its parse tree with the constants replaced. Case and whitespace collapse, an `IN` list of any length collapses, a column alias is ignored, and the user who ran it is kept, so the same text under two roles is two rows.

The text stored is the first spelling the server saw, not a canonical form.

The block counters are exact. A prewarmed table's `shared_blks_hit` equals its `relpages` with nothing read.

Ranking by `total_exec_time` answers where the server's time went. Ranking by `calls` answers what the server mostly does. The largest total as a share of the sum answers whether there is one thing to fix.

An empty view is not evidence of a quiet server. It is also what `pg_stat_statements.track = none` looks like.

Utility statements are recorded by default and planning is not. `track = all` gives the statements inside a function their own rows, with `toplevel` false.

`pg_stat_statements_reset` takes a `queryid` to clear one row and `minmax_only` to clear just the minimum and maximum, which moves `minmax_stats_since` above `stats_since` and keeps every total.

At `pg_stat_statements.max` the least recently used entries are evicted in blocks, and the `dealloc` counter in the information view is the one to watch.

`pg_stat_statements.save` is on by default, so the counters are written at shutdown and read back at startup. A clean restart does not give you a clean slate; a crash does.

Four things it does not tell you: when, since every number is a total; which parameter value was slow, since the constants are gone; which plan ran; and how the calls were distributed, since a mean hides everything.

MySQL's equivalent is wider, with percentiles and a sample statement, and on this machine it is off at startup and read only. SQLite has no cross-session statement store at all.

```quiz
id: ms-q1
question: CREATE EXTENSION pg_stat_statements succeeded and every read of the view errors with must be loaded via shared_preload_libraries. What is the state of the server?
options:
  - text: The SQL wrapper exists and the C library was never loaded at startup, so a restart is needed
    correct: true
  - text: The extension was created in the wrong database
    why: That failure says the relation does not exist. This one says the library is missing, which is a server-wide condition.
  - text: The current role lacks permission to read the view
    why: A permission failure says permission denied. This message names the setting that has to be changed.
  - text: The view is empty because nothing has been recorded yet
    why: An empty view returns zero rows without an error. This read never got as far as returning rows.
explain: The two halves fail in two distinguishable ways, and the message naming shared_preload_libraries is always the library half.
```
```quiz
id: ms-q2
question: LOAD pg_stat_statements printed LOAD and the view still refuses. Why does loading it by hand not help?
options:
  - text: Because its hooks and its shared memory have to be installed before the postmaster finishes starting
    correct: true
  - text: Because LOAD only works for superusers and this session is not one
    why: The LOAD succeeded. The refusal came from the next statement, not from the load.
  - text: Because LOAD loads the library into the postmaster and not into the backend
    why: It is the other way round. LOAD affects one backend, which is exactly why it is not enough.
  - text: Because the extension has to be dropped and created again after a LOAD
    why: Creating it again changes nothing while the library is not preloaded. The error is about the library, not the extension.
explain: Shared memory for the entry table is sized at startup, so there is no way to turn this feature on without restarting the server.
```
```quiz
id: ms-q3
question: You suspect a server is not recording statements although somebody says the extension is installed. What is the quickest check that works from any session?
options:
  - text: Count the rows in pg_settings whose name begins with pg_stat_statements, since a loaded library registers its own settings
    correct: true
  - text: Read pg_extension to see whether the extension exists
    why: It can exist with the library absent, which is the exact state that records nothing. The catalog would say yes.
  - text: Read pg_stat_statements and see whether it has rows
    why: That is the thing that is failing. The settings count answers why, and it answers from a session that cannot read the view at all.
  - text: Check whether the postgresql-18-jit package is installed
    why: That package is the LLVM provider for JIT compilation and has nothing to do with this extension.
explain: Zero settings means the library was never loaded, whatever the extension catalog says, and five means it was.
```
```quiz
id: ms-q4
question: Fifty lookups of fifty different ids produced one row with calls 50 and a text containing a dollar one. What was replaced, and when?
options:
  - text: The constants, when the statement's identity was computed from its parsed form
    correct: true
  - text: The constants, by a rewrite of the statement text after it was recorded
    why: Nothing rewrites the text afterwards. The identity is computed from the parse tree and the text kept is the first spelling seen.
  - text: The parameters, because the statements were prepared
    why: They were plain statements with literal values. The normalization happens whether or not parameters are used.
  - text: Nothing was replaced; dollar one was in the statement as written
    why: The file held fifty literal ids. The placeholder is the view's work.
explain: Normalizing constants is what makes the view a report rather than a log, and it is also why the view cannot tell you which value was slow.
```
```quiz
id: ms-q5
question: Three statements were run, one of them select 1 as c1, one select 1 as c2 and one a bare select 1. How many rows does the view hold for them?
options:
  - text: One, because a column alias is not part of the statement's identity
    correct: true
  - text: Three, because the texts differ
    why: Differing text is not differing identity. Case and whitespace also collapsed to one row earlier in the lesson.
  - text: Two, one for the aliased form and one for the bare one
    why: One row with three calls. The output column names are not in the part of the parse tree the hash covers.
  - text: One, but only because the constant was the same in all three
    why: The constant was normalized away in any case. What is being tested here is the alias, which is also ignored.
explain: Renaming a column in a report does not give you a new row to watch, and searching for a statement by last week's alias will not find it.
```
```quiz
id: ms-q6
question: A statement recorded shared_blks_hit equal to the table's relpages and shared_blks_read of zero. What does that mean?
options:
  - text: Every page the statement needed was already in the buffer cache, because the table had been prewarmed
    correct: true
  - text: The statement used an index and so read no table pages
    why: It read the same number of pages as the table has, which is a full read. Hit against read is about where the pages came from.
  - text: The counters are estimates derived from the plan's cost
    why: The block counters are exact counts of buffer accesses, which is why they can be checked against relpages like this.
  - text: The table was small enough to be read from the operating system cache instead
    why: A page that is not in shared buffers counts as a read even when the kernel served it quickly. Zero reads means shared buffers had it.
explain: These are the same numbers EXPLAIN shows with buffers on, accumulated per statement across every call, which is how you find a heavy reader without reading a plan.
```
```quiz
id: ms-q7
question: Ranking the same three statements by total_exec_time and by calls gave opposite orders. What different questions do the two rankings answer?
options:
  - text: The total says where the server's time went; the calls say what the server is mostly doing
    correct: true
  - text: The total is reliable and the calls are not
    why: Both are exact counters. They are answers to different questions, not better and worse answers to one.
  - text: The total covers the whole history and the calls only the last window
    why: Both accumulate since stats_since. There is no window difference between columns of the same row.
  - text: The calls ranking is only useful when track_planning is on
    why: Planning is counted separately in plans. The calls column is the execution count and is always filled.
explain: A statement at the top of the calls list with a small mean is a constraint rather than a problem, and a tenth of a millisecond saved on it is worth more than a second saved on a nightly report.
```
```quiz
id: ms-q8
question: With pg_stat_statements.track at the default, a call of a SQL function appears as one row. What does setting it to all add?
options:
  - text: A second row for the statement inside the function body, with toplevel false
    correct: true
  - text: Rows for utility statements such as VACUUM, which top excludes
    why: Utility statements are controlled by track_utility and are recorded by default. The lesson showed three of them under the default.
  - text: The planning counters for every statement
    why: Those come from track_planning, which is a separate setting and off by default.
  - text: Rows for statements run by other users, which top hides
    why: Statements by other users are always recorded, as separate rows keyed by userid. That is not what top means.
explain: top means top level only, and all is how you find out that a cheap looking function call is doing something expensive inside.
```
```quiz
id: ms-q9
question: A monitoring system wants the worst case since its last check without losing the totals it has accumulated all week. Which reset does that?
options:
  - text: pg_stat_statements_reset with minmax_only true, which clears the minimum and maximum and moves minmax_stats_since
    correct: true
  - text: A bare pg_stat_statements_reset, which is cheap enough to run often
    why: That clears everything, including the week of totals the system wants to keep.
  - text: A reset with the queryid of each statement it is watching
    why: That removes those rows completely, totals included. The fourth argument exists precisely so the totals can stay.
  - text: No reset at all, since max_exec_time already covers only the recent past
    why: It covers everything since minmax_stats_since, which without a reset is the same as stats_since.
explain: The two timestamps are there so a reading can say how long a window it covers, and a row whose stats_since is two minutes old is not evidence of a quiet server.
```
```mistakes
- claim: Creating the extension is enough to start recording statements.
  reality: CREATE EXTENSION succeeds with the library absent and every read of the view then errors. The library has to be in shared_preload_libraries at startup.
- claim: LOAD pg_stat_statements turns it on for the session.
  reality: The LOAD succeeds and the view still refuses, because the hooks and the shared memory are installed when the postmaster starts.
- claim: An empty view means a quiet server.
  reality: It also means pg_stat_statements.track is none, or on MySQL that the performance schema is off. Both return zero rows without an error.
- claim: The text in the view is the text the application sent.
  reality: It is the first spelling the server saw, with the constants replaced. Three spellings of one statement keep one text and three calls.
- claim: Two statements that differ only in a column alias are two rows.
  reality: One row with the first alias. Output column names are not part of the identity the queryid is computed from.
- claim: The view tells you which parameter value was slow.
  reality: The values are gone and dollar one is not recoverable. That is what the slow query log is for.
- claim: A mean execution time of two milliseconds means the statement is always about two milliseconds.
  reality: It is consistent with a thousand calls at a hundred. Read max_exec_time and stddev_exec_time next to the mean.
- claim: Utility statements such as VACUUM are not recorded.
  reality: track_utility is on by default and the lesson recorded a CREATE, a DROP and a VACUUM. Turning it off is a deliberate choice.
- claim: Restarting the server clears the counters.
  reality: pg_stat_statements.save is on by default, the counters are written at shutdown and read back at startup. A crash loses them; a clean stop does not.
- claim: Hitting pg_stat_statements.max just stops new statements being recorded.
  reality: The least recently used entries are evicted in blocks and the dealloc counter grows. A statement that ran a thousand times this morning can vanish before you look.
```
```task
id: ms-one-row-per-statement
title: "One row per statement"
goal: |
  Two tables are built, analyzed and prewarmed: `mt_a` with two hundred thousand wide rows and a primary key on `id`, and a role `mt_reader` that can read it. The library is loaded and the extension is created.

  Find out what the view treats as one statement. Reset the counters before each measurement so that each file reports one piece of work, and exclude the rows about `pg_stat_statements` itself from every count. Write four files.

  1. `fifty.txt` -- the line `fifty lookups arrived as N row with M calls`, from fifty lookups of fifty different ids.
  2. `spellings.txt` -- the line `three spellings arrived as N row with M calls`, from one statement written three times, once in capitals and once with extra whitespace.
  3. `aliases.txt` -- the line `three output names arrived as N row with M calls`, from `select 1 as c1`, `select 1 as c2` and `select 1`.
  4. `roles.txt` -- the line `one statement under two roles arrived as N rows`, from the same lookup run as `learner` and then under `set role mt_reader`.
folder: /home/learner/lab/ms-lab/one
setup: |
  psql -tAq -c "show shared_preload_libraries" | grep -q pg_stat_statements || { psql -q -c "alter system set shared_preload_libraries = 'pg_stat_statements'" > /dev/null; sudo pg_ctlcluster 18 main restart; }
  psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_stat_statements" -c "drop table if exists mt_a" -c "drop role if exists mt_reader" -c "create table mt_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into mt_a select g, g % 1000, repeat('x', 180) from generate_series(1, 200000) g" -c "vacuum (analyze) mt_a" -c "create role mt_reader" -c "grant mt_reader to learner" -c "grant select on mt_a to mt_reader" -c "select pg_prewarm('mt_a')" > /dev/null
hints:
  - 'A reset leaves the view holding only what you run next, so each measurement can be counted without naming the statement.'
  - 'Every statement that mentions the extension is one you ran to read or clear the view, which is what makes "not ilike" a good enough filter.'
  - 'The role step records a SET ROLE of its own, and the SET is not the statement being counted.'
checks:
  - name: fifty lookups are one row
    run: cd /home/learner/lab/ms-lab/one && test -s fifty.txt && cat fifty.txt
    expect: |
      fifty lookups arrived as 1 row with 50 calls
  - name: and so are three spellings of one statement
    run: cd /home/learner/lab/ms-lab/one && test -s spellings.txt && cat spellings.txt
    expect: |
      three spellings arrived as 1 row with 3 calls
  - name: a column alias is not part of the identity
    run: cd /home/learner/lab/ms-lab/one && test -s aliases.txt && cat aliases.txt
    expect: |
      three output names arrived as 1 row with 3 calls
  - name: but the user who ran it is
    run: cd /home/learner/lab/ms-lab/one && test -s roles.txt && cat roles.txt
    expect: |
      one statement under two roles arrived as 2 rows
solution: |
  cd /home/learner/lab/ms-lab/one
  rm -f fifty.txt spellings.txt aliases.txt roles.txt fifty.sql
  F="count(*) || ' row with ' || sum(calls) || ' calls' from pg_stat_statements where query not ilike '%pg_stat_statements%'"
  seq 1 50 | awk '{print "select amount from mt_a where id = " $1 * 7 ";"}' > fifty.sql
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -f fifty.sql > /dev/null
  echo "fifty lookups arrived as $(psql -tAq -c "select $F")" > fifty.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select count(*) from mt_a where amount > 10" -c "SELECT COUNT(*) FROM mt_a WHERE amount > 10" -c "select  count(*)  from  mt_a  where  amount  >  10" > /dev/null
  echo "three spellings arrived as $(psql -tAq -c "select $F")" > spellings.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select 1 as c1" -c "select 1 as c2" -c "select 1" > /dev/null
  echo "three output names arrived as $(psql -tAq -c "select $F")" > aliases.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select amount from mt_a where id = 1" > /dev/null
  psql -q -c "set role mt_reader" -c "select amount from mt_a where id = 1" > /dev/null
  R=$(psql -tAq -c "select count(*) from pg_stat_statements where query not ilike '%pg_stat_statements%' and query not like 'set role%'")
  echo "one statement under two roles arrived as $R rows" > roles.txt
```

```task
id: ms-rank-and-reset
title: "Rank a workload, then clear part of it"
goal: |
  The same `mt_a` is built with two hundred thousand rows, and a small `mt_s` with twenty thousand, both analyzed and prewarmed.

  Build one workload of three shapes and read it three ways, then take it apart. The workload is one `sum` over `mt_a`, one `count` over `mt_s`, and fifty lookups of different ids in `mt_a`. Reset before building it and exclude the rows about `pg_stat_statements` itself. Write four files.

  1. `ranks.txt` -- the line `top by total has N call and top by calls has M`, where the two numbers are the `calls` of the first row when the workload is ordered by `total_exec_time` and by `calls`.
  2. `share.txt` -- the line `the top statement holds more than four fifths of the total` when the largest `total_exec_time` is more than four fifths of their sum, and `the top statement holds less` otherwise.
  3. `onequeryid.txt` -- the line `N rows before and M rows after clearing one queryid`, from a fresh pair of statements of which one is cleared by its `queryid`.
  4. `minmax.txt` -- the line `calls N min M and the window moved B`, read after a statement has been run twice and then reset with `minmax_only`, where `B` compares `minmax_stats_since` with `stats_since`.
folder: /home/learner/lab/ms-lab/two
setup: |
  psql -tAq -c "show shared_preload_libraries" | grep -q pg_stat_statements || { psql -q -c "alter system set shared_preload_libraries = 'pg_stat_statements'" > /dev/null; sudo pg_ctlcluster 18 main restart; }
  psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_stat_statements" -c "drop table if exists mt_a" -c "drop table if exists mt_s" -c "create table mt_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into mt_a select g, g % 1000, repeat('x', 180) from generate_series(1, 200000) g" -c "create table mt_s (id bigint primary key, amount int not null) with (autovacuum_enabled = off)" -c "insert into mt_s select g, g % 100 from generate_series(1, 20000) g" -c "vacuum (analyze) mt_a" -c "vacuum (analyze) mt_s" -c "select pg_prewarm('mt_a')" -c "select pg_prewarm('mt_s')" > /dev/null
hints:
  - 'Ordering by one column and then by another needs two queries, not one, and both want a limit of one row.'
  - 'A boolean concatenated into a string comes out as true or false rather than as the t and f psql prints in a column of its own.'
  - 'The reset function takes userid, dbid, queryid and minmax_only in that order, so clearing one statement means passing zero for the first two.'
checks:
  - name: the two rankings disagree
    run: cd /home/learner/lab/ms-lab/two && test -s ranks.txt && cat ranks.txt
    expect: |
      top by total has 1 call and top by calls has 50
  - name: one statement holds most of the time
    run: cd /home/learner/lab/ms-lab/two && test -s share.txt && cat share.txt
    expect: |
      the top statement holds more than four fifths of the total
  - name: a queryid clears one row
    run: cd /home/learner/lab/ms-lab/two && test -s onequeryid.txt && cat onequeryid.txt
    expect: |
      2 rows before and 1 rows after clearing one queryid
  - name: minmax_only keeps the totals
    run: cd /home/learner/lab/ms-lab/two && test -s minmax.txt && cat minmax.txt
    expect: |
      calls 2 min 0 and the window moved true
solution: |
  cd /home/learner/lab/ms-lab/two
  rm -f ranks.txt share.txt onequeryid.txt minmax.txt fifty.sql
  W="from pg_stat_statements where query not ilike '%pg_stat_statements%'"
  seq 1 50 | awk '{print "select amount from mt_a where id = " $1 * 7 ";"}' > fifty.sql
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select sum(amount) from mt_a" -c "select count(*) from mt_s" -f fifty.sql > /dev/null
  A=$(psql -tAq -c "select calls $W order by total_exec_time desc limit 1")
  B=$(psql -tAq -c "select calls $W order by calls desc limit 1")
  echo "top by total has $A call and top by calls has $B" > ranks.txt
  psql -tAq -c "select case when max(total_exec_time) / sum(total_exec_time) > 0.8 then 'the top statement holds more than four fifths of the total' else 'the top statement holds less' end $W" > share.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select count(*) from mt_s" -c "select max(amount) from mt_s" > /dev/null
  C=$(psql -tAq -c "select count(*) $W")
  Q=$(psql -tAq -c "select queryid $W and query like 'select max%'")
  psql -q -c "select pg_stat_statements_reset(0, 0, $Q)" > /dev/null
  D=$(psql -tAq -c "select count(*) $W")
  echo "$C rows before and $D rows after clearing one queryid" > onequeryid.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select count(*) from mt_s" -c "select count(*) from mt_s" > /dev/null
  psql -q -c "select pg_stat_statements_reset(0, 0, 0, true)" > /dev/null
  psql -tAq -c "select 'calls ' || calls || ' min ' || min_exec_time::int || ' and the window moved ' || (minmax_stats_since > stats_since) $W and query like 'select count%'" > minmax.txt
```

```task
id: ms-what-is-tracked
title: "What it is told to track"
goal: |
  The same `mt_a` is built with two hundred thousand rows, and a SQL function `mt_f` whose body counts them.

  Four settings decide what reaches the view. Find out what each of them changes, resetting before each measurement and excluding the rows about `pg_stat_statements` itself and the `set` statements you run. Write four files.

  1. `none.txt` -- the line `with track none the server recorded N rows and with the default M`, from the same statement run under both.
  2. `utility.txt` -- the line `a vacuum is recorded N times by default and M times with utility tracking off`.
  3. `planning.txt` -- the line `track_planning off gives plans N and on gives plans M`, for one call of one statement each way.
  4. `nested.txt` -- the line `the default records N row for a function call and track all records M`, counting the rows a call of `mt_f` leaves behind.
folder: /home/learner/lab/ms-lab/three
setup: |
  psql -tAq -c "show shared_preload_libraries" | grep -q pg_stat_statements || { psql -q -c "alter system set shared_preload_libraries = 'pg_stat_statements'" > /dev/null; sudo pg_ctlcluster 18 main restart; }
  psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_stat_statements" -c "drop table if exists mt_a" -c "create table mt_a (id bigint primary key, amount int not null, note text not null) with (autovacuum_enabled = off)" -c "insert into mt_a select g, g % 1000, repeat('x', 180) from generate_series(1, 200000) g" -c "vacuum (analyze) mt_a" -c "create or replace function mt_f() returns bigint language sql as 'select count(*) from mt_a'" -c "select pg_prewarm('mt_a')" > /dev/null
hints:
  - 'All four settings are superuser context, so a plain SET in the session that runs the statement is enough; nothing here needs a restart.'
  - 'The three track settings take a string, so the value needs quoting the way any other string does.'
  - 'A utility statement needs something to be done to, so create and drop a throwaway table in the same psql call as the vacuum.'
checks:
  - name: track none records nothing
    run: cd /home/learner/lab/ms-lab/three && test -s none.txt && cat none.txt
    expect: |
      with track none the server recorded 0 rows and with the default 1
  - name: utility statements are recorded by default
    run: cd /home/learner/lab/ms-lab/three && test -s utility.txt && cat utility.txt
    expect: |
      a vacuum is recorded 1 times by default and 0 times with utility tracking off
  - name: planning is not
    run: cd /home/learner/lab/ms-lab/three && test -s planning.txt && cat planning.txt
    expect: |
      track_planning off gives plans 0 and on gives plans 1
  - name: and nor is the inside of a function
    run: cd /home/learner/lab/ms-lab/three && test -s nested.txt && cat nested.txt
    expect: |
      the default records 1 row for a function call and track all records 2
solution: |
  cd /home/learner/lab/ms-lab/three
  rm -f none.txt utility.txt planning.txt nested.txt
  W="from pg_stat_statements where query not ilike '%pg_stat_statements%' and query not like 'set %'"
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set pg_stat_statements.track = 'none'" -c "select count(*) from mt_a" > /dev/null
  A=$(psql -tAq -c "select count(*) $W")
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select count(*) from mt_a" > /dev/null
  B=$(psql -tAq -c "select count(*) $W")
  echo "with track none the server recorded $A rows and with the default $B" > none.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "create table mt_t (id int)" -c "vacuum mt_t" -c "drop table mt_t" > /dev/null
  C=$(psql -tAq -c "select count(*) $W and query like 'vacuum%'")
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "set pg_stat_statements.track_utility = off" -c "create table mt_t (id int)" -c "vacuum mt_t" -c "drop table mt_t" > /dev/null
  D=$(psql -tAq -c "select count(*) $W and query like 'vacuum%'")
  echo "a vacuum is recorded $C times by default and $D times with utility tracking off" > utility.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select count(*) from mt_a" > /dev/null
  E=$(psql -tAq -c "select plans $W and query like 'select count%'")
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set pg_stat_statements.track_planning = on" -c "select count(*) from mt_a" > /dev/null
  F=$(psql -tAq -c "select plans $W and query like 'select count%'")
  echo "track_planning off gives plans $E and on gives plans $F" > planning.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select mt_f()" > /dev/null
  G=$(psql -tAq -c "select count(*) $W")
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "set pg_stat_statements.track = 'all'" -c "select mt_f()" > /dev/null
  H=$(psql -tAq -c "select count(*) $W")
  echo "the default records $G row for a function call and track all records $H" > nested.txt
```
