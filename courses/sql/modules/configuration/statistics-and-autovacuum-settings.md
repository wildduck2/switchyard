---
id: statistics-and-autovacuum-settings
title: "Statistics and autovacuum settings"
summary: "The counters the server keeps about itself, the settings that switch each kind of counting on, and the thresholds that decide when a table is vacuumed without anybody asking."
minutes: 55
objectives:
  - "Name the two statistics categories and the four vacuuming ones, and say which settings are new in version 18."
  - "Switch each kind of counting on and show the counter that only moves afterwards."
  - "Work out by hand when autovacuum will fire on a table, and watch it fire."
  - "Set a vacuum threshold on one table without changing it for the cluster."
  - "Read the equivalent settings in MySQL and SQLite and say what each engine has no equivalent of."
---

Every lesson in this module so far has been about settings that change what the server does. This one is about settings that change what the server knows about what it did, and then about the one piece of maintenance the server performs on its own because of what it knows.

The two halves are one lesson because the second depends on the first. Autovacuum does not scan tables looking for work. It reads a counter, compares it against a threshold, and acts. Turn the counting off and autovacuum has nothing to read, so it does nothing, quietly, forever. That is the single most important fact in this lesson and it is a two line demonstration.

The cluster for this lesson is its own, on port 5459, with autovacuum switched off in the file so that the first half can measure counters without a worker waking up in the middle and changing them.

```console runnable
$ initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; echo "autovacuum = off" >> pg/postgresql.conf; echo initdb ok
initdb ok
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5459 -k /home/learner/lab/av" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/av PGPORT=5459 PGDATABASE=postgres
```

## Six categories, two of them statistics

Read the categories first, as every lesson in this module has.

```console runnable
$ psql -c "select category, count(*) from pg_settings where category like 'Statistics%' or category like 'Vacuuming%' or category like 'Autovacuum%' group by 1 order by 1"
                      category                      | count 
----------------------------------------------------+-------
 Statistics / Cumulative Query and Index Statistics |     8
 Statistics / Monitoring                            |     5
 Vacuuming / Automatic Vacuuming                    |    15
 Vacuuming / Cost-Based Vacuum Delay                |     5
 Vacuuming / Default Behavior                       |     1
 Vacuuming / Freezing                               |     7
(6 rows)
```

Thirteen settings for the statistics and twenty eight for the vacuuming. There is no `Autovacuum` category, which is worth saying plainly because every book written before version 18 has a chapter heading with that name. The settings did not go anywhere. They were regrouped under `Vacuuming`, which now has four parts, and the autovacuum settings are one of them. A reader working from memory will look for a category that no longer exists and conclude the settings were removed.

The statistics settings are split between the counters themselves and a handful of monitoring switches.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where category like 'Statistics%' order by category, name"
           name            | setting | unit |  context   
---------------------------+---------+------+------------
 stats_fetch_consistency   | cache   |      | user
 track_activities          | on      |      | superuser
 track_activity_query_size | 1024    | B    | postmaster
 track_cost_delay_timing   | off     |      | superuser
 track_counts              | on      |      | superuser
 track_functions           | none    |      | superuser
 track_io_timing           | off     |      | superuser
 track_wal_io_timing       | off     |      | superuser
 compute_query_id          | auto    |      | superuser
 log_executor_stats        | off     |      | superuser
 log_parser_stats          | off     |      | superuser
 log_planner_stats         | off     |      | superuser
 log_statement_stats       | off     |      | superuser
(13 rows)
```

Eight in the first category and five in the second, and the five are the ones that write timings into the log rather than into a counter. The first eight are the ones that matter in ordinary operation.

Note what is not here. There is no setting that says how long statistics are kept, no setting that says how often they are written down, and no setting that caps how much memory they take. The cumulative statistics system has very few knobs because it is not a thing you tune, it is a thing you turn on or off. What you do with the counters once they are on is the subject of [[monitoring]].

```console runnable
$ psql -c "select context, count(*) from pg_settings where category like 'Statistics%' group by 1 order by 2 desc"
  context   | count 
------------+-------
 superuser  |    11
 postmaster |     1
 user       |     1
(3 rows)
```

Eleven of the thirteen are superuser context, which is a different thing from the user context that most of the planner settings had. A superuser setting can be changed on a running server, and can be changed per session, but only by a superuser, so an ordinary role cannot switch off the counting that somebody else is relying on. One setting is postmaster and needs a restart, and exactly one is user context and may be set by anybody for their own session. Which of the three any particular setting is turns out to follow from what the setting does, and the rest of this half works through them in that order.

## The counters, and the one switch that stops them

Make a table with a hundred thousand rows and vacuum it so that the counters start from a known state.

```console runnable
$ psql -q -c "create table t as select g i, repeat('a', 50) s from generate_series(1, 100000) g" > /dev/null; psql -q -c "vacuum analyze t" > /dev/null; echo table ready
table ready
```

```console runnable
$ psql -c "select n_tup_upd, n_dead_tup, seq_scan from pg_stat_user_tables where relname = 't'"
 n_tup_upd | n_dead_tup | seq_scan 
-----------+------------+----------
         0 |          0 |        0
(1 row)
```

Three zeroes. The table was created and analysed in the same two statements and nothing has read it since, so no sequential scan is recorded, no row has been updated, and no row is dead.

Update a quarter of the rows.

```console runnable
$ psql -q -c "update t set s = s where i % 4 = 0" > /dev/null; sleep 1; psql -c "select n_tup_upd, n_dead_tup from pg_stat_user_tables where relname = 't'"
 n_tup_upd | n_dead_tup 
-----------+------------
     25000 |      25000
(1 row)
```

Twenty five thousand updates and twenty five thousand dead rows, which is the same number from two different directions. An update in Postgres writes a new version of the row and leaves the old one behind, so one update is one dead tuple. The `sleep 1` is there because the counters are sent to the statistics collector in the background and a read taken immediately after the statement sometimes arrives first.

Now switch the counting off. It is a superuser setting with sighup context, so a reload is enough.

```console runnable
$ psql -tAq -c "alter system set track_counts = off" > /dev/null; psql -tAq -c "select pg_reload_conf()" > /dev/null; sleep 1; echo "counting off"
counting off
```

Update a different set of rows, fifteen thousand or so this time, and read the counters again.

```console runnable
$ psql -q -c "update t set s = s where i % 7 = 0" > /dev/null; sleep 1; psql -c "select current_setting('track_counts') as counting, n_tup_upd, n_dead_tup from pg_stat_user_tables where relname = 't'"
 counting | n_tup_upd | n_dead_tup 
----------+-----------+------------
 off      |     25000 |      25000
(1 row)
```

Nothing moved. The counters still say twenty five thousand because they are the numbers from before, held in shared memory, not reset but not advanced either. The fifteen thousand updates genuinely happened and the fifteen thousand dead rows are genuinely on disk, and the server has no record of either.

This is the setting that silently disables autovacuum. Nothing warns about it, the autovacuum worker still wakes up on its naptime, and it finds every table reporting zero dead rows. A cluster can run like this for months and the first sign of trouble is a table that has quietly grown to forty times its useful size. Turn it back on.

```console runnable
$ psql -tAq -c "alter system reset track_counts" > /dev/null; psql -tAq -c "select pg_reload_conf()" > /dev/null; sleep 1; echo "counting on again"
counting on again
```

## Three more things that can be counted, each off by default

The counting switch above is on by default and three more are off. Each of them costs something to keep, which is why each is a separate setting rather than part of the first.

The first is timing on reads and writes.

```console runnable
$ psql -c "select current_setting('track_io_timing') as timing, sum(read_time) as read_time, sum(write_time) as write_time from pg_stat_io where object = 'relation'"
 timing | read_time | write_time 
--------+-----------+------------
 off    |         0 |          0
(1 row)
```

Zero and zero, and the setting is off, which is why. The input and output view counts operations whatever this setting says. What it does not do unless told is take a clock reading before and after each one. On most hardware that is two system calls per block read and the cost is small, but on machines where the clock reading is not cheap it is not small at all, and the documentation suggests measuring before leaving it on.

Reset the input and output counters, make a bigger table so there is something to read from disk, and turn the timing on for one session.

```console runnable
$ psql -q -c "select pg_stat_reset_shared('io')" > /dev/null; psql -q -c "create table big as select g i, repeat('y', 60) s from generate_series(1, 400000) g" > /dev/null; psql -c "set track_io_timing = on" -c "select count(*) from big" -c "select sum(read_time) > 0 as read_time_recorded from pg_stat_io where object = 'relation'" | tail -5
 read_time_recorded 
--------------------
 t
(1 row)
```

True. The setting is session changeable by a superuser, which means the honest way to find out what it costs on a particular machine is to turn it on in one session and compare, rather than turning it on in the file and finding out later.

The second is function calls.

```console runnable
$ psql -tAq -c "select name, setting, enumvals from pg_settings where name = 'track_functions'"
track_functions|none|{none,pl,all}
```

Three values rather than a boolean. The middle one counts calls to functions written in a procedural language and the last one counts every function call including the ones written in C, which is almost every operator in every query you have ever run, and is therefore expensive enough that nobody leaves it on.

Make a function and call it with the counting at the default.

```console runnable
$ psql -q -c "create function g() returns int language plpgsql as 'begin return 1; end'" > /dev/null; psql -q -c "select g()" > /dev/null; sleep 2; psql -tAq -c "select count(*) as rows_in_the_view from pg_stat_user_functions"
0
```

Nothing in the view, which is correct. Now call the same function with the counting on.

```console runnable
$ psql -c "set track_functions = 'all'" -c "select g()" > /dev/null; sleep 2; psql -c "select funcname, calls, self_time >= 0 as has_timing from pg_stat_user_functions"
 funcname | calls | has_timing 
----------+-------+------------
 g        |     1 | t
(1 row)
```

One call and a timing. Note that the function is written in plpgsql rather than in SQL, and that is not an accident. A function written in the SQL language with a simple body is inlined by the planner, which means it stops being a function call before execution begins and no counter can see it. A reader who tries this with a one line SQL function and sees an empty view has not found a bug in the setting.

The third is how much of each query is remembered.

```console runnable
$ psql -tAq -c "select name, setting, unit, context from pg_settings where name = 'track_activity_query_size'"
track_activity_query_size|1024|B|postmaster
```

A thousand and twenty four bytes, and a postmaster context, and this is the one setting of the thirteen that needs a restart. The reason is in the unit. This is not a limit the server checks, it is the width of a fixed size slot in shared memory, one per connection slot, allocated once at startup. Raising it on a busy cluster with a thousand slots costs a megabyte per kilobyte of increase, which is nothing, and the reason to raise it is that an application with long generated statements sees every one of them truncated to the same prefix in the activity view and cannot tell them apart.

Set it to a hundred and restart.

```console runnable
$ psql -tAq -c "alter system set track_activity_query_size = 100" > /dev/null; pg_ctl -D pg -m fast restart -l pg.log -o "-p 5459 -k /home/learner/lab/av" > /dev/null 2>&1; echo restarted
restarted
```

Now run a query that is longer than a hundred characters and ask how long the server thinks it is.

```console runnable
$ psql -tAq -c "select length(query) from pg_stat_activity where pid = pg_backend_pid() /* padding padding padding padding padding padding padding padding */"
99
```

Ninety nine, not a hundred. One byte of the slot holds the terminator. This is the sort of off by one that does not matter until you are trying to work out whether a query was truncated, and the way to tell is that the recorded length is exactly one less than the setting.

There is a floor under it.

```console runnable
$ psql -tAq -c "alter system set track_activity_query_size = 64" 2>&1 | tail -1
ERROR:  64 B is outside the valid range for parameter "track_activity_query_size" (100 B .. 1048576 B)
```

The error names the setting, gives the value that was refused with its unit, and gives the whole valid range. That is the standard shape of a range error in this server and it is worth recognising, because it tells you the two ends of the range without looking anything up. Put it back.

```console runnable
$ psql -tAq -c "alter system reset track_activity_query_size" > /dev/null; pg_ctl -D pg -m fast restart -l pg.log -o "-p 5459 -k /home/learner/lab/av" > /dev/null 2>&1; echo restarted
restarted
```

## What one transaction sees

Here is the one setting of the thirteen that any role may change for itself.

```console runnable
$ psql -tAq -c "select name, setting, enumvals, context from pg_settings where name = 'stats_fetch_consistency'"
stats_fetch_consistency|cache|{none,cache,snapshot}|user
```

Three values, and the question they answer is not what is counted but what a reader sees while somebody else is counting. The counters live in shared memory and move constantly. A query that reads them has to decide whether to read them live, or to remember what it read, and if it remembers, how much.

The default remembers per object. Read a table's counters inside a transaction, wait three seconds while another session updates that table, and read them again.

```console runnable
$ ( sleep 1; psql -q -c "update t set s = s where i = 1" > /dev/null ) & psql -c "begin; select n_tup_upd as first_read from pg_stat_user_tables where relname = 't'; select pg_sleep(3) is null as waited; select n_tup_upd as second_read from pg_stat_user_tables where relname = 't'; commit;" | grep -E "read|-----|^ +[0-9]+|BEGIN|COMMIT"
BEGIN
 first_read 
------------
      25000
--------
 second_read 
-------------
       25000
COMMIT
```

The same number twice. The update landed in the middle, which is the point of the sleep, and the second read did not see it because the first read cached that table's row for the rest of the transaction. The `waited` line between the two reads is the sleep making itself visible in the output so that the ordering is not something you have to take on trust.

Now the same thing with the caching off.

```console runnable
$ ( sleep 1; psql -q -c "update t set s = s where i = 2" > /dev/null ) & psql -c "set stats_fetch_consistency = none" -c "begin; select n_tup_upd as first_read from pg_stat_user_tables where relname = 't'; select pg_sleep(3) is null as waited; select n_tup_upd as second_read from pg_stat_user_tables where relname = 't'; commit;" | grep -E "read|-----|^ +[0-9]+"
 first_read 
------------
      25001
--------
 second_read 
-------------
       25002
```

Twenty five thousand and one, then twenty five thousand and two. The update of one row during the sleep moved the counter by one, and the second read saw it, and the extra one beyond that is the update from the previous demonstration which is still counted.

The third value, which is not shown here because it is expensive to demonstrate and trivial to describe, takes a snapshot of every object's counters at the first read and holds the whole thing for the transaction. It is the one to pick when a monitoring query reads twenty views and the numbers have to agree with each other. The default is the middle one because it gives consistency where it is almost always wanted, within one object, without copying a cluster's worth of counters for a query that will read three rows.

## The identifier that ties a plan to a counter

```console runnable
$ psql -tAq -c "select name, setting, enumvals from pg_settings where name = 'compute_query_id'"
compute_query_id|auto|{auto,regress,on,off}
```

Four values, and the default is the interesting one. Automatic means compute a query identifier only if something has asked for one, where something means an extension that declared it needs identifiers. With nothing loaded, nothing asks.

```console runnable
$ psql -c "select query_id is null as no_id from pg_stat_activity where pid = pg_backend_pid()"
 no_id 
-------
 t
(1 row)
```

Null, as promised. Turn it on explicitly in one session.

```console runnable
$ psql -c "set compute_query_id = on" -c "select query_id is not null as has_id from pg_stat_activity where pid = pg_backend_pid()" | tail -4
--------
 t
(1 row)
```

Not null. The identifier is a hash of the parsed statement with the constants removed, so two statements that differ only in a literal get the same one, and that is the whole reason it exists. It is the column that lets a plan in the activity view, a line in the log, and a row in the statement statistics extension be recognised as the same statement, which is the extension [[the-supplied-modules]] covers. The regress value is the fourth and exists so that the server's own test suite can print plans without a number in them that changes whenever the parser changes.

## Where the counters actually live

A reasonable guess is that the counters are in a file that is written continuously. Look.

```console runnable
$ ls -A pg/pg_stat pg/pg_stat_tmp
pg/pg_stat:

pg/pg_stat_tmp:
```

Two empty directories. Since version 15 the cumulative statistics live in shared memory and are never written down while the server runs. The directories exist because the mechanism still needs somewhere to put them when it stops.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ ls -A pg/pg_stat; stat -c "%n is %s bytes" pg/pg_stat/pgstat.stat
pgstat.stat
pg/pg_stat/pgstat.stat is 132562 bytes
```

There it is, written at shutdown, a hundred and thirty odd kilobytes for a cluster with a handful of tables. The exact size depends on how many objects the cluster has, since it is one record per table, per index and per function.

Start the server again and look once more.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5459 -k /home/learner/lab/av" start | tail -1; ls -A pg/pg_stat; echo "(nothing above this line)"
server started
(nothing above this line)
```

Gone. The file is read at startup and removed, which is why it is only ever on disk while the server is not running, and why a crash loses the statistics entirely. There is nothing to recover from and nothing to repair. A cluster that was stopped with the immediate mode, or that was killed, comes back with every counter at zero and autovacuum therefore believing every table is clean. That is a real consequence rather than a curiosity, and it is the reason a crashed cluster often does a great deal of vacuuming a few hours later, which is worth knowing alongside what [[durability-and-recovery]] says about what a crash does keep.

```console runnable
$ psql -c "select relname, seq_scan, n_tup_upd from pg_stat_user_tables where relname in ('t', 'big') order by relname"
 relname | seq_scan | n_tup_upd 
---------+----------+-----------
 big     |        3 |         0
 t       |        3 |     25002
(2 rows)
```

Three sequential scans on each table, which are the reads from the earlier sections, and the twenty five thousand and two updates. The statistics survived a clean shutdown.

## Throwing them away on purpose

Three functions reset counters, and the one to know first is the narrow one.

```console runnable
$ psql -q -c "select pg_stat_reset_single_table_counters('t'::regclass)" > /dev/null; psql -c "select relname, seq_scan, n_tup_upd from pg_stat_user_tables where relname in ('t', 'big') order by relname"
 relname | seq_scan | n_tup_upd 
---------+----------+-----------
 big     |        3 |         0
 t       |        0 |         0
(2 rows)
```

One table's counters are zero and the other table's are untouched. This is the one to reach for when a particular table's numbers are misleading, usually because it was bulk loaded or rewritten and its scan counts describe a shape it no longer has.

The broad one takes nothing and resets everything in the database.

```console runnable
$ psql -q -c "select pg_stat_reset()" > /dev/null; psql -c "select relname, seq_scan, n_tup_upd from pg_stat_user_tables where relname in ('t', 'big') order by relname"
 relname | seq_scan | n_tup_upd 
---------+----------+-----------
 big     |        0 |         0
 t       |        0 |         0
(2 rows)
```

Both tables at zero. There is a third, which takes the name of a shared counter set as a string and was used in the input and output section above, and it exists because those counters are cluster wide rather than per database and so are not covered by either of the other two.

## Fifteen settings that decide when a table is vacuumed

```console runnable
$ psql -c "select name, setting, unit, context, boot_val from pg_settings where category = 'Vacuuming / Automatic Vacuuming' order by name"
                 name                  |  setting  | unit |  context   | boot_val  
---------------------------------------+-----------+------+------------+-----------
 autovacuum                            | off       |      | sighup     | on
 autovacuum_analyze_scale_factor       | 0.1       |      | sighup     | 0.1
 autovacuum_analyze_threshold          | 50        |      | sighup     | 50
 autovacuum_freeze_max_age             | 200000000 |      | postmaster | 200000000
 autovacuum_max_workers                | 3         |      | sighup     | 3
 autovacuum_multixact_freeze_max_age   | 400000000 |      | postmaster | 400000000
 autovacuum_naptime                    | 60        | s    | sighup     | 60
 autovacuum_vacuum_cost_delay          | 2         | ms   | sighup     | 2
 autovacuum_vacuum_cost_limit          | -1        |      | sighup     | -1
 autovacuum_vacuum_insert_scale_factor | 0.2       |      | sighup     | 0.2
 autovacuum_vacuum_insert_threshold    | 1000      |      | sighup     | 1000
 autovacuum_vacuum_max_threshold       | 100000000 |      | sighup     | 100000000
 autovacuum_vacuum_scale_factor        | 0.2       |      | sighup     | 0.2
 autovacuum_vacuum_threshold           | 50        |      | sighup     | 50
 autovacuum_worker_slots               | 16        |      | postmaster | 16
(15 rows)
```

Read the context column first. Thirteen of the fifteen are sighup, which means a running cluster's whole autovacuum policy can be changed with a reload. Two are postmaster. One of those two is the freeze age, which is postmaster because it participates in a calculation the server makes at startup about how close the cluster is to wraparound. The other is the worker slot count, which is postmaster for the reason every slot count in this module has been postmaster, because it sizes an array.

Two of these names are new in version 18. The maximum threshold at a hundred million is one, and the worker slot count at sixteen is the other, and the second of those changed the context of a third setting, which is covered below.

The rest of the vacuuming settings are the ones a manual vacuum obeys too.

```console runnable
$ psql -c "select category, name, setting, context from pg_settings where category like 'Vacuuming%' and category <> 'Vacuuming / Automatic Vacuuming' order by category, name"
              category               |                 name                 |  setting   | context 
-------------------------------------+--------------------------------------+------------+---------
 Vacuuming / Cost-Based Vacuum Delay | vacuum_cost_delay                    | 0          | user
 Vacuuming / Cost-Based Vacuum Delay | vacuum_cost_limit                    | 200        | user
 Vacuuming / Cost-Based Vacuum Delay | vacuum_cost_page_dirty               | 20         | user
 Vacuuming / Cost-Based Vacuum Delay | vacuum_cost_page_hit                 | 1          | user
 Vacuuming / Cost-Based Vacuum Delay | vacuum_cost_page_miss                | 2          | user
 Vacuuming / Default Behavior        | vacuum_truncate                      | on         | user
 Vacuuming / Freezing                | vacuum_failsafe_age                  | 1600000000 | user
 Vacuuming / Freezing                | vacuum_freeze_min_age                | 50000000   | user
 Vacuuming / Freezing                | vacuum_freeze_table_age              | 150000000  | user
 Vacuuming / Freezing                | vacuum_max_eager_freeze_failure_rate | 0.03       | user
 Vacuuming / Freezing                | vacuum_multixact_failsafe_age        | 1600000000 | user
 Vacuuming / Freezing                | vacuum_multixact_freeze_min_age      | 5000000    | user
 Vacuuming / Freezing                | vacuum_multixact_freeze_table_age    | 150000000  | user
(13 rows)
```

Five for the cost budget, which the previous lesson covered because the budget is a resource question rather than a scheduling one, one for whether a vacuum shortens the file, and seven for freezing. Freezing is its own subject and belongs with [[mvcc-and-vacuum]] rather than here. What matters in this lesson is that these are user context, so a session or a role can change them, while the autovacuum settings above are sighup and belong to the cluster.

## The arithmetic

Autovacuum does not have a rule about percentages. It has a sum, and the sum is in two of the settings above.

```console runnable
$ psql -c "select reltuples, current_setting('autovacuum_vacuum_threshold')::int as threshold, current_setting('autovacuum_vacuum_scale_factor')::float as scale_factor, current_setting('autovacuum_vacuum_threshold')::int + current_setting('autovacuum_vacuum_scale_factor')::float * reltuples as fires_at from pg_class where relname = 't'"
 reltuples | threshold | scale_factor | fires_at 
-----------+-----------+--------------+----------
    100000 |        50 |          0.2 |    20050
(1 row)
```

Fifty plus two tenths of a hundred thousand is twenty thousand and fifty. When the dead row counter for this table passes that number, the next worker to wake up will vacuum it. That is the whole decision.

The two terms do different jobs. The flat threshold is there so that a table with eleven rows is not vacuumed every time two of them change. The scale factor is there so that the trigger grows with the table. A fifth is a lot, and a very large table is the case where it becomes absurd.

```console runnable
$ psql -c "select current_setting('autovacuum_vacuum_max_threshold')::bigint as cap, current_setting('autovacuum_vacuum_threshold')::int + current_setting('autovacuum_vacuum_scale_factor')::float * 10000000000 as without_the_cap, least(current_setting('autovacuum_vacuum_threshold')::int + current_setting('autovacuum_vacuum_scale_factor')::float * 10000000000, current_setting('autovacuum_vacuum_max_threshold')::bigint) as fires_at"
    cap    | without_the_cap | fires_at  
-----------+-----------------+-----------
 100000000 |      2000000050 | 100000000
(1 row)
```

A ten billion row table would, under the old arithmetic, wait for two billion dead rows before anything happened. That is the problem the new cap solves. The smaller of the two wins, so a hundred million dead rows is the most any table will ever accumulate before a vacuum is triggered, regardless of size. A reader who has tuned large tables before will recognise this as the setting they used to emulate by putting a scale factor of zero and a large flat threshold on each big table by hand.

## Watching it fire

Switch autovacuum on, drop the naptime to a second so that nothing in this lesson waits a minute, and ask the server to log every automatic vacuum however short it was.

```console runnable
$ psql -tAq -c "alter system set autovacuum = on" > /dev/null; psql -tAq -c "alter system set autovacuum_naptime = 1" > /dev/null; psql -tAq -c "alter system set log_autovacuum_min_duration = 0" > /dev/null; psql -tAq -c "select pg_reload_conf()" > /dev/null; sleep 2; psql -tAq -c "select current_setting('autovacuum'), current_setting('autovacuum_naptime')"
on|1s
```

```console runnable
$ psql -q -c "create table a2 as select g i, repeat('b', 40) s from generate_series(1, 50000) g" > /dev/null; psql -q -c "vacuum analyze a2" > /dev/null; psql -q -c "select pg_stat_reset()" > /dev/null; echo "a2 ready"
a2 ready
```

```console runnable
$ psql -q -c "update a2 set s = s" > /dev/null; N=0; until [ "$(psql -tAq -c "select autovacuum_count from pg_stat_user_tables where relname = 'a2'")" != "0" ] || [ $N -ge 120 ]; do sleep 0.5; N=$((N + 1)); done; echo "autovacuum has run"
autovacuum has run
```

The wait is a loop that polls the count rather than a fixed sleep, which matters because how long a worker takes to notice depends on where in its naptime it was when the counter moved.

```console runnable
$ psql -c "select autovacuum_count, n_dead_tup, n_live_tup, last_autovacuum is not null as has_timestamp from pg_stat_user_tables where relname = 'a2'"
 autovacuum_count | n_dead_tup | n_live_tup | has_timestamp 
------------------+------------+------------+---------------
                1 |          0 |      50000 | t
(1 row)
```

One automatic vacuum, no dead rows left, fifty thousand live rows, and a timestamp. The table had fifty thousand dead rows after the update, which is well past the fifty plus a fifth of fifty thousand that this table's threshold works out to, so it was collected on the first pass.

Because the minimum duration was set to zero, there is a line in the log.

```console runnable
$ grep -m1 -o 'automatic vacuum of table "postgres.public.a2".*' pg.log
automatic vacuum of table "postgres.public.a2": index scans: 0
```

The first line names the database, schema and table in one dotted string, and gives the index scan count, which is zero here because the table has no indexes. Underneath it is a block of tab indented detail.

```console runnable
$ grep -m1 -A3 'automatic vacuum of table "postgres.public.a2"' pg.log | tail -3 | sed -E 's/^\t/  /'
  pages: 0 removed, 935 remain, 935 scanned (100.00% of total), 0 eagerly scanned
  tuples: 50000 removed, 50000 remain, 0 are dead but not yet removable
  removable cutoff: 775, which was 0 XIDs old when operation ended
```

Pages removed and remaining and scanned, tuples removed and remaining and not yet removable, and the cutoff transaction id with how old it was when the vacuum ended. The eagerly scanned figure is new in version 18 and belongs to the freezing work. The most useful line in ordinary operation is the third one, because a vacuum that reports a large number of rows that are dead but not yet removable is a vacuum being held back by an old transaction somewhere else, and no amount of tuning the thresholds will help with that.

## The other threshold

Dead rows are not the only reason to vacuum. A table that is only ever inserted into has no dead rows at all and still needs its visibility map maintained, or every query against it does a heap fetch it should not need. That is what the insert threshold is for.

```console runnable
$ psql -q -c "create table ins (i int)" > /dev/null; psql -q -c "select pg_stat_reset()" > /dev/null; psql -q -c "insert into ins select generate_series(1, 2000)" > /dev/null; N=0; until [ "$(psql -tAq -c "select autovacuum_count from pg_stat_user_tables where relname = 'ins'")" != "0" ] || [ $N -ge 120 ]; do sleep 0.5; N=$((N + 1)); done; echo "the insert threshold fired"
the insert threshold fired
```

```console runnable
$ psql -c "select n_ins_since_vacuum, autovacuum_count, current_setting('autovacuum_vacuum_insert_threshold') as insert_threshold, n_dead_tup from pg_stat_user_tables where relname = 'ins'"
 n_ins_since_vacuum | autovacuum_count | insert_threshold | n_dead_tup 
--------------------+------------------+------------------+------------
                  0 |                1 | 1000             |          0
(1 row)
```

The insert counter is back to zero because the vacuum reset it, the autovacuum count is one, and there were never any dead rows. Two thousand inserts against a threshold of a thousand, so it fired. This pair of settings arrived in version 13 and is the reason an append only table in a modern cluster gets index only scans without anybody running a vacuum by hand, which did not used to be true.

## One table at a time

Every setting above is cluster wide, and the one thing a real cluster always needs is a different policy for one table. That is not a setting, it is a table option.

```console runnable
$ psql -q -c "alter table a2 set (autovacuum_vacuum_scale_factor = 0.01, autovacuum_vacuum_threshold = 100)" > /dev/null; psql -c "select relname, reloptions from pg_class where relname = 'a2'"
 relname |                              reloptions                               
---------+-----------------------------------------------------------------------
 a2      | {autovacuum_vacuum_scale_factor=0.01,autovacuum_vacuum_threshold=100}
(1 row)
```

The options are stored on the table, in the catalogue, as an array of strings. They are named after the settings and they override them for this table only.

```console runnable
$ psql -c "select name, setting from pg_settings where name = 'autovacuum_vacuum_scale_factor'"
              name              | setting 
--------------------------------+---------
 autovacuum_vacuum_scale_factor | 0.2
(1 row)
```

The cluster setting is untouched, which is the point. There is no row in the settings view for a table's override and no way to find one from that side. The way to find every table with an override is to read the reloptions column for a null.

The same mechanism turns autovacuum off for one table.

```console runnable
$ psql -q -c "alter table a2 set (autovacuum_enabled = false)" > /dev/null; psql -tAq -c "select unnest(reloptions) from pg_class where relname = 'a2' order by 1"
autovacuum_enabled=false
autovacuum_vacuum_scale_factor=0.01
autovacuum_vacuum_threshold=100
```

Three options now, because setting one does not replace the others. This is the option to reach for on a table that is loaded nightly and vacuumed by the loading job, and it is also the option that, left behind by somebody who was debugging something in 2019, is the single most common cause of one table in a cluster being forty times its useful size while every other table is fine. Worth checking for, with the same query, when a table is inexplicably large.

## How many workers

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('autovacuum_max_workers', 'autovacuum_worker_slots') order by name"
          name           | setting |  context   
-------------------------+---------+------------
 autovacuum_max_workers  | 3       | sighup
 autovacuum_worker_slots | 16      | postmaster
(2 rows)
```

Here is the context change the new setting caused. The worker count used to need a restart because it sized the array of worker slots. In version 18 the array is sized by its own setting, which still needs a restart, and the count of workers that may actually run was freed to be a reload. That is a genuine operational improvement, because the count is the one you want to change when a cluster is falling behind and the array size is the one you never think about.

The pair can be set inconsistently, and the server has an opinion about it.

```console runnable
$ psql -tAq -c "alter system set autovacuum_max_workers = 20" > /dev/null; psql -tAq -c "select pg_reload_conf()" > /dev/null; sleep 1; grep -m1 -o 'WARNING.*autovacuum_max_workers.*' pg.log
WARNING:  "autovacuum_max_workers" (20) should be less than or equal to "autovacuum_worker_slots" (16)
```

A warning rather than an error, in the log rather than to the client, naming both settings and both values, with a detail line under it saying that the server will only start as many workers as there are slots. It is written by the autovacuum launcher rather than by the postmaster, which has a consequence worth knowing. A cluster with autovacuum switched off has no launcher, so the same inconsistent pair produces no warning at all and the only trace of it is the changed value.

```console runnable
$ psql -tAq -c "select current_setting('autovacuum_max_workers') as configured, current_setting('autovacuum_worker_slots') as slots"
20|16
```

Twenty, which is more than the sixteen slots that exist. The setting is accepted and reported back exactly as given, and only sixteen workers can ever run, which is the same shape of trap as the combine limit in the previous lesson. Read the outer number first and take the smaller. Put it back and stop the cluster.

```console runnable
$ psql -tAq -c "alter system reset autovacuum_max_workers" > /dev/null; psql -tAq -c "select pg_reload_conf()" > /dev/null; pg_ctl -D pg -m fast stop | tail -1
server stopped
```

## The same job in MySQL

The split is different here, and the difference is the whole comparison. MySQL has no autovacuum, because InnoDB does not leave dead row versions in the table the way Postgres does. Old versions go to the undo log and a background purge thread removes them, and there is nothing to schedule per table. What MySQL does have, and configures far more than Postgres does, is the sampling that produces the planner's statistics.

```console runnable
$ mysql -NB -e "select @@innodb_stats_persistent, @@innodb_stats_auto_recalc, @@innodb_stats_persistent_sample_pages, @@innodb_stats_transient_sample_pages, @@innodb_stats_on_metadata, @@innodb_stats_method"
1	1	20	8	0	nulls_equal
```

Persistent statistics are on, which means the numbers are stored in tables in the `mysql` database and survive a restart. Automatic recalculation is on, which means InnoDB recomputes a table's statistics when roughly a tenth of its rows have changed, and that is the closest thing in this engine to an autovacuum threshold. The sample page counts are the two that matter, twenty pages for a persistent recalculation and eight for a transient one, and they are the reason a MySQL statistics problem is almost always a sampling problem rather than a scheduling one. The plan side of that story belongs to [[explain-and-the-planner]].

Make a table with fifty thousand rows and a secondary index, and analyse it.

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 100000; create table av_t (i int primary key, k int, s varchar(60), key (k)); insert into av_t with recursive c(n) as (select 1 union all select n + 1 from c where n < 50000) select n, n % 1000, repeat('y', 60) from c" && echo "fifty thousand rows"
fifty thousand rows
```

```console runnable
$ mysql learner -e "analyze table av_t" | tail -1
learner.av_t	analyze	status	OK
```

The result is a four column status row rather than a silent success, which is the convention for maintenance statements in this engine.

```console runnable
$ mysql -e "select n_rows between 49000 and 50000 as row_estimate_is_close, clustered_index_size, sum_of_other_index_sizes from mysql.innodb_table_stats where database_name = 'learner' and table_name = 'av_t'"
row_estimate_is_close	clustered_index_size	sum_of_other_index_sizes
1	353	97
```

The row estimate is close rather than exact, because it comes from a sample. The two size columns are pages in the clustered index and pages in everything else, and they are exact. Postgres keeps the equivalent pair in the catalogue as relpages and reltuples, where the row count is likewise an estimate and the page count is exact.

The per index detail is a row per statistic rather than an array.

```console runnable
$ mysql -e "select index_name, stat_name, sample_size, stat_description from mysql.innodb_index_stats where database_name = 'learner' and table_name = 'av_t' order by index_name, stat_name"
index_name	stat_name	sample_size	stat_description
PRIMARY	n_diff_pfx01	20	i
PRIMARY	n_leaf_pages	NULL	Number of leaf pages in the index
PRIMARY	size	NULL	Number of pages in the index
k	n_diff_pfx01	20	k
k	n_diff_pfx02	20	k,i
k	n_leaf_pages	NULL	Number of leaf pages in the index
k	size	NULL	Number of pages in the index
```

The prefix statistics are the ones the planner uses, one per leading column count. For the secondary index there are two, one for the column on its own and one for the column plus the primary key that is appended to every secondary index in InnoDB. The sample size column says how many pages went into each figure, and that is the number the setting controls.

Set it to one page and recompute.

```console runnable
$ mysql learner -e "alter table av_t stats_sample_pages = 1" > /dev/null; mysql learner -e "analyze table av_t" > /dev/null; mysql -e "select sample_size, stat_value = 1000 as got_it_exactly from mysql.innodb_index_stats where database_name = 'learner' and table_name = 'av_t' and index_name = 'k' and stat_name = 'n_diff_pfx01'"
sample_size	got_it_exactly
1	0
```

One page sampled, and the distinct count for a column with exactly a thousand distinct values is wrong. It is not wrong by a predictable amount either, which is the problem with a sample of one. Set it to sixty four.

```console runnable
$ mysql learner -e "alter table av_t stats_sample_pages = 64" > /dev/null; mysql learner -e "analyze table av_t" > /dev/null; mysql -e "select sample_size, stat_value = 1000 as got_it_exactly from mysql.innodb_index_stats where database_name = 'learner' and table_name = 'av_t' and index_name = 'k' and stat_name = 'n_diff_pfx01'"
sample_size	got_it_exactly
63	1
```

Sixty three pages sampled, which is every leaf page there is, and the distinct count is exactly right. Note that this is a per table setting, written with the same statement that changes any other table option.

```console runnable
$ mysql -e "select create_options from information_schema.tables where table_schema = 'learner' and table_name = 'av_t'"
CREATE_OPTIONS
stats_sample_pages=64
```

It shows up in the create options, which is where every InnoDB per table setting lives, and is the equivalent of the reloptions array read earlier. The arrangement is the same idea reached from different directions. Postgres has a general per table override mechanism that happens to carry autovacuum settings, and MySQL has a general per table option mechanism that happens to carry sampling settings.

One trap worth knowing.

```console runnable
$ mysql learner -e "alter table av_t stats_persistent = 0" > /dev/null; mysql -e "select count(*) as rows_still_stored from mysql.innodb_table_stats where database_name = 'learner' and table_name = 'av_t'"
rows_still_stored
1
```

Switching persistent statistics off for a table does not delete the stored row. It stops being read and stays behind, so a reader who checks the stored table to find out what the planner believes may be reading a row nothing has updated in a year.

The purge settings are the closest MySQL gets to autovacuum tuning.

```console runnable
$ mysql learner -e "alter table av_t stats_persistent = 1" > /dev/null; mysql -NB -e "select @@innodb_purge_threads, @@innodb_purge_batch_size, @@innodb_max_purge_lag, @@innodb_max_purge_lag_delay"
1	300	0	0
```

One purge thread, three hundred undo log pages per batch, and both of the lag settings at zero meaning no limit. The lag settings are the interesting pair, because they are what you reach for when a long transaction has let the undo log grow and the purge thread cannot keep up, and what they do is deliberately slow down the statements that are making it worse.

```console runnable
$ mysql -e "select count(*) as purge_metrics, sum(status = 'enabled') as enabled from information_schema.innodb_metrics where subsystem = 'purge'"
purge_metrics	enabled
9	0
```

Nine counters for the purge subsystem and all nine disabled, which is the default for almost every counter in that view. They are enabled by name when you need them, and they are the way to find out whether purge is keeping up, which is the question Postgres answers by reading a dead row counter.

## And SQLite

There is no background anything in SQLite, so the whole of this lesson reduces to two commands and two pragmas. There is no statistics collector, no activity view, no counter that survives a connection, and no process to run a vacuum.

Make a table with two hundred thousand rows and an index.

```console runnable
$ cd /home/learner/lab/av && rm -f av.db && sqlite3 av.db "create table t (i integer primary key, k integer, s text); insert into t select value, value % 1000, 'row ' || value from generate_series(1, 200000); create index t_k on t (k);" && echo "two hundred thousand rows"
two hundred thousand rows
```

```console runnable
$ sqlite3 av.db "select count(*) as stat_tables from sqlite_master where name = 'sqlite_stat1';"
0
```

No statistics table at all. The planner is working from nothing but the schema, which in practice means it assumes an index is worth using and guesses at the rest.

```console runnable
$ sqlite3 av.db "analyze; select tbl || ' ' || idx || ' -> ' || stat from sqlite_stat1;"
t t_k -> 200000 200
```

One row. That string is the entire statistics system. Two hundred thousand rows in the index, and on average two hundred rows for each distinct value of the indexed column. Everything the SQLite planner knows about the contents of this table is in those two numbers, which is a useful thing to hold in mind next to the thirteen settings and the sampled histograms at the other end of this lesson.

Analysing a large table means reading the whole index, and that is what the one planning pragma is for.

```console runnable
$ sqlite3 av.db "pragma analysis_limit;"
0
```

```console runnable
$ sqlite3 av.db "pragma analysis_limit = 400; analyze; select idx || ' -> ' || stat from sqlite_stat1;"
400
t_k -> 200000 134
```

Zero means no limit. Four hundred means stop after approximately four hundred rows of each index, and the result is a different second number, a hundred and thirty four rather than two hundred, computed from a fraction of the work. The documentation suggests a few hundred as a good value for a database that is analysed regularly, and the trade is exactly the trade MySQL makes with sample pages.

```console runnable
$ sqlite3 av.db "pragma optimize(-1);"
```

That is the recommended way to run it, and it prints nothing, which is correct. The optimize pragma with that argument analyses only the tables whose statistics it believes are missing or stale, and it is meant to be run when a long lived connection is about to close.

The other half of this lesson maps onto the one pragma about space.

```console runnable
$ sqlite3 av.db "pragma auto_vacuum;"
0
```

Zero, which means off, and off is the default for a database created without saying otherwise. With it off, deleting data leaves free pages in the file and the file never shrinks on its own.

Make a database with the incremental mode on and two tables of fifty thousand rows each.

```console runnable
$ rm -f av5.db && sqlite3 av5.db "pragma auto_vacuum = incremental; create table a (i integer primary key, s text); create table b (i integer primary key, s text); insert into a select value, replace(hex(zeroblob(60)), '0', 'y') from generate_series(1, 50000); insert into b select value, replace(hex(zeroblob(60)), '0', 'y') from generate_series(1, 50000);" && sqlite3 av5.db "select 'mode ' || (select * from pragma_auto_vacuum()) || ', ' || (select * from pragma_freelist_count()) || ' free of ' || (select * from pragma_page_count());"
mode 2, 0 free of 3241
```

Mode two, which is incremental, nothing free, and about three thousand two hundred pages. Drop one of the tables.

```console runnable
$ sqlite3 av5.db "drop table b; select (select * from pragma_freelist_count()) || ' free of ' || (select * from pragma_page_count());"
1618 free of 3241
```

Half the file is free and the file is exactly as large as it was. Nothing happened automatically, which is what incremental means. The free pages are tracked and nothing more.

```console runnable
$ sqlite3 av5.db "pragma incremental_vacuum(500); select (select * from pragma_freelist_count()) || ' free of ' || (select * from pragma_page_count());"
1118 free of 2741
```

Exactly five hundred pages returned to the operating system, and the free count down by exactly five hundred. This is the one knob in SQLite that behaves like a cost limit, because it lets a program give back space in bounded pieces rather than in one long pause.

```console runnable
$ sqlite3 av5.db "pragma incremental_vacuum; select (select * from pragma_freelist_count()) || ' free of ' || (select * from pragma_page_count());"
0 free of 1621
```

With no argument it takes the lot.

Now the same thing without the mode set.

```console runnable
$ rm -f av6.db && sqlite3 av6.db "create table a (i integer primary key, s text); create table b (i integer primary key, s text); insert into a select value, replace(hex(zeroblob(60)), '0', 'y') from generate_series(1, 50000); insert into b select value, replace(hex(zeroblob(60)), '0', 'y') from generate_series(1, 50000);" && sqlite3 av6.db "drop table b; select 'mode ' || (select * from pragma_auto_vacuum()) || ', ' || (select * from pragma_freelist_count()) || ' free of ' || (select * from pragma_page_count());"
mode 0, 1618 free of 3237
```

```console runnable
$ sqlite3 av6.db "pragma incremental_vacuum(500); select (select * from pragma_freelist_count()) || ' free of ' || (select * from pragma_page_count());"
1618 free of 3237
```

A thousand six hundred and eighteen free pages, and the incremental pragma does nothing at all, with no error. The pointer map that makes incremental vacuuming possible does not exist in this file, so there is nothing to move pages with. The only thing that will shrink this file is a full rebuild, which is the same trade [[large-tables]] makes for a table rewrite.

```console runnable
$ sqlite3 av6.db "vacuum; select (select * from pragma_freelist_count()) || ' free of ' || (select * from pragma_page_count());"
0 free of 1619
```

Which works, and leaves no free pages, because a full vacuum writes a new file.

The last trap is that the mode cannot simply be switched on.

```console runnable
$ sqlite3 av6.db "pragma auto_vacuum = full;" ; sqlite3 av6.db "select 'still ' || (select * from pragma_auto_vacuum());"
still 0
```

Still zero. The statement did not fail and did not warn.

```console runnable
$ sqlite3 av6.db "pragma auto_vacuum = full; vacuum;" ; sqlite3 av6.db "select 'now ' || (select * from pragma_auto_vacuum());"
now 1
```

Changing the auto vacuum mode on an existing database requires a vacuum to take effect, because it changes the file format by adding the pointer map. This is the SQLite equivalent of a postmaster context setting, and the restart is a rewrite of the whole file.

## What to remember

There is no `Autovacuum` category in version 18. The autovacuum settings are fifteen of the twenty eight under `Vacuuming`, and a book written before this version will send you looking for a heading that no longer exists.

Autovacuum reads counters. Switch the counting off and autovacuum does nothing at all, with no warning and no log line, for as long as the setting stays off.

Eleven of the thirteen statistics settings are superuser context, one needs a restart because it sizes a slot in shared memory, and exactly one may be set by any role for its own session.

Three kinds of counting are off by default because each costs something to keep, and the way to find out what it costs on a particular machine is to turn it on in one session rather than in the file.

A function written in the SQL language with a simple body is inlined and never appears in the function statistics, however the counting is set.

The query length recorded in the activity view is one less than `track_activity_query_size`, because one byte of the slot holds the terminator.

The cumulative statistics live in shared memory and are written to a file only at a clean shutdown. A crash loses them, which means a crashed cluster comes back believing every table is clean.

The trigger for a vacuum is a flat threshold plus a scale factor times the row count, with a new cap in version 18 so that a very large table does not wait for an absurd number of dead rows.

The insert threshold is the second trigger, and it is why an append only table gets index only scans in a modern cluster without anybody vacuuming it by hand.

A per table override is stored in the table's reloptions array and does not appear in the settings view at all. An `autovacuum_enabled` of false left behind by somebody years ago is the commonest cause of one table in a cluster being enormous while every other table is fine.

In version 18 the worker count is a reload and the worker slot count is a restart. Setting the count above the slots is a warning in the log, not an error, and the setting reads back exactly as given while only the slots can run.

MySQL has no autovacuum because InnoDB keeps old versions in the undo log, and configures instead how many pages a statistics recalculation samples. A sample of one page gets a distinct count wrong in a way no amount of rerunning will fix.

SQLite's entire statistics system is one row per index in a table that does not exist until `analyze` has been run, and its incremental vacuum does nothing at all on a database whose mode was never set, because the pointer map that would move the pages is not in the file.

```quiz
id: av-q1
question: A cluster has `track_counts` set to `off`. What does autovacuum do?
options:
  - text: Nothing, because the counters it compares against the thresholds never move
    correct: true
  - text: It scans each table to find the dead rows for itself
    why: It has no scanning mechanism of its own. The launcher reads the statistics and nothing else, which is what makes it cheap.
  - text: It vacuums everything on every naptime, to be safe
    why: The opposite. With no counter above a threshold there is no table on its list.
  - text: The server refuses to start with both `autovacuum` on and `track_counts` off
    why: The two settings are not checked against each other. The cluster starts and the worker wakes up and finds nothing to do.
explain: This is the trap worth carrying out of the lesson. Switching off the counting switches off the maintenance, silently, and the first sign is a table that has grown many times its useful size.
```

```quiz
id: av-q2
question: Why is `track_activity_query_size` the only one of the thirteen statistics settings that needs a restart?
options:
  - text: Because it is the width of a fixed size slot in shared memory, one per connection slot, allocated once at startup
    correct: true
  - text: Because changing it would invalidate the recorded queries
    why: Nothing is invalidated. The recorded text is replaced constantly as statements run.
  - text: Because it is a superuser setting and superuser settings need a restart
    why: It is not a superuser setting, it is postmaster, and eleven of the thirteen are superuser and reload fine.
  - text: Because the activity view is rebuilt at startup
    why: The view is a function over shared memory and is not built at all. What is built at startup is the array it reads.
explain: Every allocation sized per connection in this module has been postmaster for the same reason. The unit of the setting, which is bytes, is the clue.
```

```quiz
id: av-q3
question: A plpgsql function is called twice with `track_functions` at its default, then once with it set to `all`. What does `pg_stat_user_functions` report?
options:
  - text: One call, because the two calls made while the counting was off were never recorded
    correct: true
  - text: Three calls, because the counter is cumulative
    why: It is cumulative over what was counted. A call made while the counting was off is not counted later.
  - text: Two calls, because the default counts procedural languages
    why: The default is `none`. The value that counts procedural language functions is `pl`.
  - text: Nothing, because `all` counts only C functions
    why: 'The value `all` counts every function including the C ones. It is a superset of `pl`, not an alternative to it.'
explain: This is true of every counter in the lesson. The setting decides whether an event is recorded as it happens, and nothing reconstructs the past when the setting changes.
```

```quiz
id: av-q4
question: Two reads of the same table's counters inside one transaction, three seconds apart, return the same number although another session updated that table in between. Why?
options:
  - text: Because `stats_fetch_consistency` defaults to `cache`, which holds each object's counters for the rest of the transaction
    correct: true
  - text: Because the counters are only written at the end of a transaction
    why: They are written continuously to shared memory by the session doing the work, which is a different session here.
  - text: Because the reading transaction took a snapshot of the whole statistics system
    why: That is the `snapshot` value, which is not the default and is more expensive.
  - text: Because the update had not been committed yet
    why: It had. The three second sleep is there so that it lands in the middle of the transaction.
explain: Set the value to `none` and the second read moves. The default exists so that the several columns of one row agree with each other without copying a cluster's worth of counters.
```

```quiz
id: av-q5
question: Where do the cumulative statistics live while the server is running?
options:
  - text: In shared memory, with nothing on disk until a clean shutdown writes `pgstat.stat`
    correct: true
  - text: In the `pg_stat_tmp` directory, which is rewritten periodically
    why: That directory is empty on a running server in this version. It was the staging area in versions before 15.
  - text: In a table in the system catalogue
    why: The statistics views are functions over shared memory, not tables. Nothing about them is transactional.
  - text: In the write ahead log, so that they survive a crash
    why: They are deliberately not logged, which is exactly why a crash loses them.
explain: The consequence is the thing to remember. A cluster that was killed rather than stopped comes back with every counter at zero, so every table looks clean and a great deal of vacuuming happens a few hours later.
```

```quiz
id: av-q6
question: A table has two hundred million rows. With the version 18 defaults, how many dead rows must accumulate before autovacuum will collect it?
options:
  - text: A hundred million, because the cap is smaller than fifty plus a fifth of two hundred million
    correct: true
  - text: Forty million and fifty, which is the sum of the threshold and the scale factor term
    why: That is the old arithmetic. In version 18 the smaller of that sum and `autovacuum_vacuum_max_threshold` wins, and the cap is a hundred million.
  - text: Fifty, because the flat threshold is what triggers it
    why: The flat threshold is one term of a sum, not the trigger on its own. It exists so that tiny tables are not vacuumed constantly.
  - text: Two hundred million, when every row is dead
    why: No setting produces that figure. The scale factor is a fifth, not one.
explain: The cap is the setting that replaces what people used to do by hand, which was to put a scale factor of zero and a large flat threshold on each large table individually.
```

```quiz
id: av-q7
question: A table is vacuumed far less often than the cluster settings suggest it should be. Where do you look?
options:
  - text: The table's `reloptions` array, which may carry an override or `autovacuum_enabled=false`
    correct: true
  - text: The settings view, filtered by the table name
    why: There is no table column in that view. A per table override does not appear in it at all.
  - text: The configuration file, for a second mention of the setting
    why: Worth a look in general, but a per table override beats anything in the file and is invisible from it.
  - text: The log, for a message saying the table was skipped
    why: Nothing is logged. A table with autovacuum disabled is simply not on the list.
explain: The override is stored on the table, as an array of strings named after the settings. Reading that column for a non null value is the only way to find every table that has one.
```

```quiz
id: av-q8
question: 'The setting `autovacuum_max_workers` is set to twenty and reloaded on a cluster where `autovacuum_worker_slots` is sixteen. What happens?'
options:
  - text: A warning in the log naming both settings, the value reads back as twenty, and sixteen workers can run
    correct: true
  - text: The reload is rejected and the old value stays in force
    why: Nothing is rejected. The reload succeeds and the setting reports twenty.
  - text: The value is clamped to sixteen when it is assigned
    why: That is what MySQL does with its own capacity pair. Postgres stores what it was given and ignores it later.
  - text: Twenty workers run, because the slots setting is only a hint
    why: The slots setting is an array size fixed at startup. There is no seventeenth slot for a worker to use.
explain: Read the outer number first and take the smaller of the two, and remember that the pair can be left inconsistent indefinitely with nothing but one line in the log to say so.
```

```quiz
id: av-q9
question: A SQLite database created with the default settings has had a large table dropped. `pragma incremental_vacuum` returns without error and the file is the same size. Why?
options:
  - text: Because the database was never created in an auto vacuum mode, so it has no pointer map and the pages cannot be moved
    correct: true
  - text: Because the free pages have not been committed yet
    why: The drop committed. The free page count shows them, which is how you know they are there.
  - text: Because the pragma needs a page count argument to do anything
    why: With no argument it reclaims every free page, which is more than the bounded form does, not less.
  - text: Because incremental vacuuming only runs when the connection closes
    why: It runs when called. The pragma that defers work to a convenient moment is `optimize`, and it is about statistics rather than space.
explain: Setting the mode on an existing database takes effect only after a full `vacuum`, because the mode is a change to the file format. That rewrite is the SQLite equivalent of a setting that needs a restart.
```

```task
id: av-counting
title: "The switches and what they stop"
goal: |
  Build a cluster of your own on port 5461 with autovacuum off, load a table of forty thousand rows holding an integer `i` and a fifty character string, vacuum and analyse it, and write four files.

  1. `dead.txt` -- one line, the dead row count for the table after updating every row whose `i` divides by four.
  2. `frozen.txt` -- one line, the value of `track_counts` and the dead row count, separated by a vertical bar, taken after switching the counting off, updating every row whose `i` divides by five, and reading again.
  3. `func.txt` -- one line, the function name and the call count, separated by a vertical bar, for a plpgsql function called once with `track_functions` set to `all`.
  4. `size.txt` -- one line, the error the server gives when `track_activity_query_size` is set to sixty four.
folder: /home/learner/lab/av-lab/counting
setup: |
  mkdir -p /home/learner/lab/av-lab/counting
  rm -f /home/learner/lab/av-lab/counting/dead.txt /home/learner/lab/av-lab/counting/frozen.txt /home/learner/lab/av-lab/counting/func.txt /home/learner/lab/av-lab/counting/size.txt
hints:
  - 'The dead row counter is n_dead_tup in pg_stat_user_tables, and a short sleep after the update lets the collector catch up.'
  - 'track_counts is sighup context, so a reload is enough, and alter system reset puts it back.'
  - 'A function written in the SQL language is inlined and never counted, so write the body in plpgsql.'
  - 'Redirect stderr into stdout to capture the error text from the refused setting.'
checks:
  - name: the dead rows counted
    run: cd /home/learner/lab/av-lab/counting && test -s dead.txt && cat dead.txt
    expect: |
      10000
  - name: and then not counted
    run: cd /home/learner/lab/av-lab/counting && test -s frozen.txt && cat frozen.txt
    expect: |
      off|10000
  - name: one function call
    run: cd /home/learner/lab/av-lab/counting && test -s func.txt && cat func.txt
    expect: |
      g|1
  - name: the floor under the slot
    run: cd /home/learner/lab/av-lab/counting && test -s size.txt && cat size.txt
    match: 'ERROR: +64 B is outside the valid range for parameter "track_activity_query_size" \(100 B \.\. 1048576 B\)'
timeout: 300
solution: |
  cd /home/learner/lab/av-lab/counting
  rm -f dead.txt frozen.txt func.txt size.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/av-lab/counting
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5461 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5461 PGDATABASE=postgres
  psql -q -c "create table t as select g i, repeat('a', 50) s from generate_series(1, 40000) g" > /dev/null
  psql -q -c "vacuum analyze t" > /dev/null
  psql -q -c "update t set s = s where i % 4 = 0" > /dev/null
  sleep 1
  psql -tAq -c "select n_dead_tup from pg_stat_user_tables where relname = 't'" > dead.txt
  psql -tAq -c "alter system set track_counts = off" > /dev/null
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  sleep 1
  psql -q -c "update t set s = s where i % 5 = 0" > /dev/null
  sleep 1
  psql -tAq -c "select current_setting('track_counts') || '|' || n_dead_tup from pg_stat_user_tables where relname = 't'" > frozen.txt
  psql -tAq -c "alter system reset track_counts" > /dev/null
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  sleep 1
  psql -q -c "create function g() returns int language plpgsql as 'begin return 1; end'" > /dev/null
  psql -c "set track_functions = 'all'" -c "select g()" > /dev/null
  sleep 2
  psql -tAq -c "select funcname || '|' || calls from pg_stat_user_functions" > func.txt
  psql -tAq -c "alter system set track_activity_query_size = 64" 2>&1 | tail -1 > size.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: av-thresholds
title: "The arithmetic and the firing"
goal: |
  Build a cluster of your own on port 5462, with autovacuum on, a naptime of one second, and every automatic vacuum logged however short it is. Load a table of sixty thousand rows, vacuum and analyse it, and write four files.

  1. `fires.txt` -- one line, the dead row count at which autovacuum will collect that table, worked out from `pg_class` and the two settings rather than typed in.
  2. `cap.txt` -- one line, the same figure for a table of ten billion rows, with the version 18 cap applied.
  3. `count.txt` -- one line, the autovacuum count for the table after updating every row and waiting for a worker to collect it.
  4. `ins.txt` -- one line, the inserted row count since the last vacuum and the autovacuum count, separated by a vertical bar, for a freshly created table that has had two thousand rows inserted and nothing else.
folder: /home/learner/lab/av-lab/thresholds
setup: |
  mkdir -p /home/learner/lab/av-lab/thresholds
  rm -f /home/learner/lab/av-lab/thresholds/fires.txt /home/learner/lab/av-lab/thresholds/cap.txt /home/learner/lab/av-lab/thresholds/count.txt /home/learner/lab/av-lab/thresholds/ins.txt
hints:
  - 'reltuples in pg_class is exact after a vacuum, and current_setting casts to int and float give the two terms.'
  - 'The cap is autovacuum_vacuum_max_threshold and the rule is the smaller of the two, which is the least function.'
  - 'Poll autovacuum_count in a bounded loop rather than sleeping a fixed time.'
  - 'The second trigger is autovacuum_vacuum_insert_threshold, whose default is a thousand, and the vacuum resets n_ins_since_vacuum to zero.'
checks:
  - name: fifty plus a fifth
    run: cd /home/learner/lab/av-lab/thresholds && test -s fires.txt && cat fires.txt
    expect: |
      12050
  - name: the cap on a huge table
    run: cd /home/learner/lab/av-lab/thresholds && test -s cap.txt && cat cap.txt
    expect: |
      100000000
  - name: one automatic vacuum
    run: cd /home/learner/lab/av-lab/thresholds && test -s count.txt && cat count.txt
    expect: |
      1
  - name: and one with no dead rows at all
    run: cd /home/learner/lab/av-lab/thresholds && test -s ins.txt && cat ins.txt
    expect: |
      0|1
timeout: 300
solution: |
  cd /home/learner/lab/av-lab/thresholds
  rm -f fires.txt cap.txt count.txt ins.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/av-lab/thresholds
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum_naptime = 1" >> pg/postgresql.conf
  echo "log_autovacuum_min_duration = 0" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5462 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5462 PGDATABASE=postgres
  psql -q -c "create table t as select g i, repeat('a', 50) s from generate_series(1, 60000) g" > /dev/null
  psql -q -c "vacuum analyze t" > /dev/null
  psql -tAq -c "select (current_setting('autovacuum_vacuum_threshold')::int + current_setting('autovacuum_vacuum_scale_factor')::float * reltuples)::bigint from pg_class where relname = 't'" > fires.txt
  psql -tAq -c "select least(current_setting('autovacuum_vacuum_threshold')::int + current_setting('autovacuum_vacuum_scale_factor')::float * 10000000000, current_setting('autovacuum_vacuum_max_threshold')::bigint)::bigint" > cap.txt
  psql -q -c "select pg_stat_reset()" > /dev/null
  psql -q -c "update t set s = s" > /dev/null
  N=0
  until [ "$(psql -tAq -c "select autovacuum_count from pg_stat_user_tables where relname = 't'")" != "0" ] || [ $N -ge 120 ]; do sleep 0.5; N=$((N + 1)); done
  psql -tAq -c "select autovacuum_count from pg_stat_user_tables where relname = 't'" > count.txt
  psql -q -c "create table ins (i int)" > /dev/null
  psql -q -c "insert into ins select generate_series(1, 2000)" > /dev/null
  N=0
  until [ "$(psql -tAq -c "select autovacuum_count from pg_stat_user_tables where relname = 'ins'")" != "0" ] || [ $N -ge 120 ]; do sleep 0.5; N=$((N + 1)); done
  psql -tAq -c "select n_ins_since_vacuum || '|' || autovacuum_count from pg_stat_user_tables where relname = 'ins'" > ins.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: av-one-table
title: "One table, and the two worker numbers"
goal: |
  Build a cluster of your own on port 5463, create an empty table called `one`, and write four files.

  1. `opts.txt` -- the table's options after giving it a scale factor of five hundredths, a threshold of two hundred, and autovacuum disabled, one option per line in alphabetical order.
  2. `cluster.txt` -- one line, the cluster wide value of `autovacuum_vacuum_scale_factor`, which the table's option must not have changed.
  3. `warn.txt` -- one line, the warning the server writes to its log when `autovacuum_max_workers` is set to twenty above the default sixteen slots and reloaded.
  4. `ctx.txt` -- two lines, each the name of one of the two worker settings and its context separated by a vertical bar, in alphabetical order by name.
folder: /home/learner/lab/av-lab/onetable
setup: |
  mkdir -p /home/learner/lab/av-lab/onetable
  rm -f /home/learner/lab/av-lab/onetable/opts.txt /home/learner/lab/av-lab/onetable/cluster.txt /home/learner/lab/av-lab/onetable/warn.txt /home/learner/lab/av-lab/onetable/ctx.txt
hints:
  - 'A table option is set with alter table and a parenthesised list, and setting one does not remove the others.'
  - 'The options are an array in pg_class, and unnest with an order by gives one per line.'
  - 'The warning goes to the server log and not to the client, and the autovacuum launcher is what writes it, so autovacuum has to be running for it to appear at all.'
  - 'Wait for the log to grow rather than sleeping a fixed time, and the two settings are autovacuum_max_workers and autovacuum_worker_slots.'
checks:
  - name: three options on one table
    run: cd /home/learner/lab/av-lab/onetable && test -s opts.txt && cat opts.txt
    expect: |
      autovacuum_enabled=false
      autovacuum_vacuum_scale_factor=0.05
      autovacuum_vacuum_threshold=200
  - name: the cluster is untouched
    run: cd /home/learner/lab/av-lab/onetable && test -s cluster.txt && cat cluster.txt
    expect: |
      0.2
  - name: more workers than slots
    run: cd /home/learner/lab/av-lab/onetable && test -s warn.txt && cat warn.txt
    match: 'WARNING: +"autovacuum_max_workers" \(20\) should be less than or equal to "autovacuum_worker_slots" \(16\)'
  - name: one reloads and one does not
    run: cd /home/learner/lab/av-lab/onetable && test -s ctx.txt && cat ctx.txt
    expect: |
      autovacuum_max_workers|sighup
      autovacuum_worker_slots|postmaster
timeout: 300
solution: |
  cd /home/learner/lab/av-lab/onetable
  rm -f opts.txt cluster.txt warn.txt ctx.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/av-lab/onetable
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D pg -l pg.log -o "-p 5463 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5463 PGDATABASE=postgres
  psql -q -c "create table one (i int)" > /dev/null
  psql -q -c "alter table one set (autovacuum_vacuum_scale_factor = 0.05, autovacuum_vacuum_threshold = 200)" > /dev/null
  psql -q -c "alter table one set (autovacuum_enabled = false)" > /dev/null
  psql -tAq -c "select unnest(reloptions) from pg_class where relname = 'one' order by 1" > opts.txt
  psql -tAq -c "select setting from pg_settings where name = 'autovacuum_vacuum_scale_factor'" > cluster.txt
  L=$(wc -l < pg.log)
  psql -tAq -c "alter system set autovacuum_max_workers = 20" > /dev/null
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  N=0
  until [ "$(wc -l < pg.log)" -gt "$L" ] || [ $N -ge 100 ]; do sleep 0.2; N=$((N + 1)); done
  sleep 0.4
  grep -o 'WARNING.*autovacuum_max_workers.*' pg.log | head -1 > warn.txt
  psql -tAq -c "alter system reset autovacuum_max_workers" > /dev/null
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  psql -tAq -c "select name || '|' || context from pg_settings where name in ('autovacuum_max_workers', 'autovacuum_worker_slots') order by name" > ctx.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
