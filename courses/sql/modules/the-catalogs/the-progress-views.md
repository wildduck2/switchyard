---
id: the-progress-views
title: "The progress views"
summary: "Watch a vacuum, an index build, an analyze, a rewrite, a copy and a base backup report their progress, and say what the views will not tell you."
minutes: 45
objectives:
  - "Name the six progress views, and say what supplies their columns."
  - "Read a progress row while a command is running, and say why the next reading differs."
  - "Say what a role without pg_read_all_stats sees in them, and what it does not."
  - "Say what is left when the command ends, and what the other two engines offer instead."
---

The last lesson read counters that go up and stay up. This one reads the other kind of number the server keeps about itself: a row that exists only while one command is running, says how far along it is, and disappears when the command ends. There are six of these views, one per kind of long command, and between them they cover almost everything that can take a long time in this server.

The shape of the lesson is forced by what they are. You cannot read a progress row from the session that is doing the work, because that session is busy. So every section here starts a command in the background, waits for its row to turn up, reads it, and lets the command finish. That is also how you will use them for real: somebody says the database has been stuck for twenty minutes, and these are the views that tell you whether it is working or waiting.

## The lab

A folder of our own, and the course cluster for reading the catalogue.

```console runnable
$ mkdir -p /home/learner/lab/pv && cd /home/learner/lab/pv && echo "a folder of our own"
a folder of our own
```

```console runnable
$ Q="psql -w -X -d learner" && echo "the course cluster, for reading the catalogue"
the course cluster, for reading the catalogue
```

## Six views, and one function behind them

Six views, one per kind of command:

```console runnable
$ $Q -tAc "select count(*) from pg_views where schemaname = 'pg_catalog' and viewname like 'pg_stat_progress%'"
6
```

```console runnable
$ $Q -c "select viewname from pg_views where schemaname = 'pg_catalog' and viewname like 'pg_stat_progress%' order by 1"
           viewname            
-------------------------------
 pg_stat_progress_analyze
 pg_stat_progress_basebackup
 pg_stat_progress_cluster
 pg_stat_progress_copy
 pg_stat_progress_create_index
 pg_stat_progress_vacuum
(6 rows)
```

A vacuum, an analyze, a rewrite, an index build, a base backup and a copy. That is the whole list, and it is worth knowing what is not on it: there is no progress view for an ordinary query, no progress view for a join that is spilling to disk, and no progress view for a transaction that is waiting on a lock. A plain `select` reports nothing about how far it has got, and nothing in this lesson will tell you otherwise.

All six are views over one function:

```console runnable
$ $Q -c "select proname, pg_get_function_arguments(oid) like '%param20%' as twenty_params, proretset as it_returns_rows, provolatile from pg_proc where proname = 'pg_stat_get_progress_info'"
          proname          | twenty_params | it_returns_rows | provolatile 
---------------------------+---------------+-----------------+-------------
 pg_stat_get_progress_info | t             | t               | s
(1 row)
```

```console runnable
$ $Q -tAc "select pg_get_function_arguments(oid) from pg_proc where proname = 'pg_stat_get_progress_info'" | tr ',' '\n' | head -6
cmdtype text
 OUT pid integer
 OUT datid oid
 OUT relid oid
 OUT param1 bigint
 OUT param2 bigint
```

```console runnable
$ $Q -c "select * from pg_stat_get_progress_info('NOSUCHCOMMAND')" 2>&1
ERROR:  invalid command name: "NOSUCHCOMMAND"
```

The function takes the name of a command and returns one row per backend currently running one. Its output columns are a process id, a database, a relation, and then twenty columns called `param1` to `param20` of type `bigint`. That is the whole interface between the server's C code and these views: a command that wants to report progress writes integers into twenty slots, and a view gives those slots names. The name has to be one the server knows, and a name it does not know is an error rather than an empty result, which is the same behaviour the reset functions had in the last lesson.

It is marked stable rather than volatile, and it reads shared memory like the statistics functions in [[monitoring]] do.

## A view is a mapping of twenty columns

Reading the vacuum view's definition shows the trick with nothing hidden:

```console runnable
$ $Q -tAc "select pg_get_viewdef('pg_stat_progress_vacuum'::regclass, true)" | tail -1 | fold -w 86
     LEFT JOIN pg_database d ON s.datid = d.oid;
```

```console runnable
$ $Q -tAc "select pg_get_viewdef('pg_stat_progress_vacuum'::regclass, true)" | grep "AS "
        END AS phase,
    s.param2 AS heap_blks_total,
    s.param3 AS heap_blks_scanned,
    s.param4 AS heap_blks_vacuumed,
    s.param5 AS index_vacuum_count,
    s.param6 AS max_dead_tuple_bytes,
    s.param7 AS dead_tuple_bytes,
    s.param8 AS num_dead_item_ids,
    s.param9 AS indexes_total,
    s.param10 AS indexes_processed,
    s.param11::double precision / 1000000::double precision AS delay_time
```

`param1` goes through a `case` that turns a small integer into a phase name. `param2` is called `heap_blks_total`, `param3` is `heap_blks_scanned`, and so on down to `param11`, which is divided by a million on the way out because the server stores microseconds and the view publishes seconds. That last one is `delay_time`, the time this vacuum has spent asleep under the cost delay, and it is new in this version.

So a progress view is a naming convention. The C code in `vacuumlazy.c` writes into slot two; the view says slot two is called `heap_blks_total`; nothing in between validates anything. This is why a progress view can be added for a new command without touching the statistics system at all, and why the columns of two different views have nothing to do with each other even when they have the same number.

## Nothing to reset, and nothing to keep

These are not counters, and the difference shows in two counts:

```console runnable
$ $Q -c "select count(*) as views_with_a_reset_column from pg_attribute where attrelid in ('pg_stat_progress_vacuum'::regclass, 'pg_stat_progress_analyze'::regclass, 'pg_stat_progress_cluster'::regclass, 'pg_stat_progress_create_index'::regclass, 'pg_stat_progress_basebackup'::regclass, 'pg_stat_progress_copy'::regclass) and attname = 'stats_reset'"
 views_with_a_reset_column 
---------------------------
                         0
(1 row)
```

```console runnable
$ $Q -c "select count(*) as functions_that_reset_a_progress_view from pg_proc where proname like '%progress%' and proname like '%reset%'"
 functions_that_reset_a_progress_view 
--------------------------------------
                                    0
(1 row)
```

Not one of the six views has a `stats_reset` column, and there is no function anywhere that resets one, because there is nothing to reset. A counter accumulates and therefore needs a way back to zero. A progress row is a live reading from a running command: when the command ends the row is gone, and no reset could be more thorough than that.

## A cluster of our own

The work in this lesson is slow on purpose and some of it writes a copy of the whole data directory, so it happens in a cluster of our own rather than in the course cluster, exactly as in the last lesson.

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && head -2 initdb.log
The files belonging to this database system will be owned by user "learner".
This user must also own the server process.
```

```console runnable
$ pg_ctl -D pgd -l lab.log -o "-p 5481 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/pv -c autovacuum=off" start > start.log 2>&1 && grep -c "server started" start.log
1
```

```console runnable
$ P="psql -w -X -h /home/learner/lab/pv -p 5481 -d postgres" && echo "a cluster of our own, with autovacuum off"
a cluster of our own, with autovacuum off
```

```console runnable
$ $P -tAc "select current_setting('port') || ' ' || current_setting('autovacuum') as port_and_autovacuum"
5481 off
```

Autovacuum is off, so the only vacuum in this cluster is the one we ask for. The settings go on the `pg_ctl` command line, as [[configuration]] established, because a value with a slash in it has to be quoted in the file and does not have to be quoted here.

## Two helpers, because a progress row does not wait

Three small shell functions, and then there is no polling code in the rest of the lesson.

```console runnable
$ waitrow() { V=0; while [ $V -lt 900 ]; do C=$($P -tAc "select count(*) from $1" 2>/dev/null); [ "$C" = "1" ] && break; V=$((V+1)); sleep 0.1; done; echo "the row is there"; } && echo "a waiter, because a progress row exists only while the command runs"
a waiter, because a progress row exists only while the command runs
```

```console runnable
$ phases() { : > $2; V=0; while [ $V -lt 600 ]; do R=$($P -tAc "select $3 from $1" 2>/dev/null); [ -n "$R" ] && echo "$R" >> $2; C=$($P -tAc "select count(*) from $1" 2>/dev/null); [ "$C" = "0" ] && [ -s $2 ] && break; V=$((V+1)); sleep 0.1; done; echo "every reading recorded"; } && echo "a collector, for every phase one command goes through"
a collector, for every phase one command goes through
```

```console runnable
$ known() { $Q -tAc "select pg_get_viewdef(('pg_stat_progress_' || '$1')::regclass, true)" | grep "THEN '" | sed "s/.*THEN '//; s/'.*//" > $2; wc -l < $2; } && echo "the phase names, taken out of the view definition itself"
the phase names, taken out of the view definition itself
```

The first waits until a view has a row in it, polling ten times a second, and gives up after ninety seconds so a mistake cannot hang the lesson. The second records a reading from the view every tenth of a second until the view is empty again, which is how we see every phase one command went through rather than whichever phase it happened to be in. The third pulls the phase names out of the view definition itself with the same `pg_get_viewdef` this module's lesson on the helper functions used, so the list we check against comes from the server and not from me.

The one thing to notice about the second helper is why it exists. A single reading of a progress view tells you one phase, and which phase you get depends on when you looked. Nothing in the server records the phases a finished command went through. If you want the sequence, you have to sample it yourself.

## A table big enough to watch

```console runnable
$ $P -q -c "create table big (id int primary key, note text)" && echo "a table with one index"
a table with one index
```

```console runnable
$ $P -q -c "insert into big select g, repeat('x', 180) from generate_series(1, 200000) g" && echo "two hundred thousand rows"
two hundred thousand rows
```

```console runnable
$ $P -c "select pg_size_pretty(pg_total_relation_size('big')) as on_disk, pg_relation_size('big') / 8192 as heap_pages from pg_class where relname = 'big'"
 on_disk | heap_pages 
---------+------------
 47 MB   |       5406
(1 row)
```

```console runnable
$ $P -q -c "delete from big where id % 3 = 0" && echo "a third of them deleted, so a vacuum has work to do"
a third of them deleted, so a vacuum has work to do
```

Two hundred thousand rows of two hundred bytes is forty seven megabytes in all, with the heap alone running to five thousand four hundred and six pages and a primary key index on top of that. Deleting every third row leaves about sixty seven thousand dead rows for a vacuum to find, which is the work we are going to watch.

## The seven phases of a vacuum

```console runnable
$ known vacuum known-vac.txt
7
```

```console runnable
$ cat known-vac.txt
initializing
scanning heap
vacuuming indexes
vacuuming heap
cleaning up indexes
truncating heap
performing final cleanup
```

Seven, in the order a vacuum goes through them: it initialises, scans the heap to find dead rows, vacuums the indexes, vacuums the heap to free the line pointers, cleans up the indexes, truncates the heap if the end of it is empty, and does its final bookkeeping. The middle three can repeat: a vacuum whose dead row list fills up before it has finished scanning goes round the index and heap phases more than once, which is what `index_vacuum_count` counts. [[mvcc-and-vacuum]] explains why the work is shaped like that.

## A vacuum, slowed down on purpose

A vacuum of a forty seven megabyte table takes about two seconds, which is not long enough to read anything. The cost delay settings make it crawl:

```console runnable
$ PGOPTIONS='-c vacuum_cost_delay=20ms -c vacuum_cost_limit=40' $P -c "vacuum (parallel 0) big" > vac.log 2>&1 & echo "a vacuum, slowed down on purpose"
a vacuum, slowed down on purpose
```

```console runnable
$ waitrow "pg_stat_progress_vacuum where heap_blks_scanned > 0 and num_dead_item_ids > 0 and dead_tuple_bytes > 0"
the row is there
```

```console runnable
$ $P -c "select pid > 0 as a_real_pid, datname, relid::regclass as the_table, phase from pg_stat_progress_vacuum"
 a_real_pid | datname  | the_table |     phase     
------------+----------+-----------+---------------
 t          | postgres | big       | scanning heap
(1 row)
```

```console runnable
$ $P -c "select heap_blks_total > 0 as it_knows_the_size, heap_blks_scanned > 0 as it_has_started, heap_blks_scanned <= heap_blks_total as not_past_the_end, index_vacuum_count, indexes_total, indexes_processed from pg_stat_progress_vacuum"
 it_knows_the_size | it_has_started | not_past_the_end | index_vacuum_count | indexes_total | indexes_processed 
-------------------+----------------+------------------+--------------------+---------------+-------------------
 t                 | t              | t                |                  0 |             0 |                 0
(1 row)
```

```console runnable
$ $P -c "select max_dead_tuple_bytes > 0 as a_budget, dead_tuple_bytes > 0 as some_of_it_used, num_dead_item_ids > 0 as it_found_dead_rows from pg_stat_progress_vacuum"
 a_budget | some_of_it_used | it_found_dead_rows 
----------+-----------------+--------------------
 t        | t               | t
(1 row)
```

Forty cost units every twenty milliseconds is two thousand units a second, which is a small fraction of what this vacuum would otherwise be allowed, and it stretches a two second vacuum into one that can be read several times over. That is the only thing the two settings do here, and it is worth knowing that autovacuum is throttled this way by default while a manual vacuum is not.

The row says the process id, the database, the table and the phase, and the phase is `scanning heap` because that is where a vacuum spends most of its life. The next reading says it knows the table is five thousand four hundred and six pages, that it has started, and that it has not scanned more pages than exist. `index_vacuum_count` is zero because it has not reached the index phase yet, and `indexes_total` is zero for the same reason: that column is set when the index phase begins, not when the vacuum starts, so a zero there means not yet rather than none.

The third reading is the dead row budget. `max_dead_tuple_bytes` is how much memory this vacuum may use to remember dead row pointers, `dead_tuple_bytes` is how much it has used, and `num_dead_item_ids` is how many pointers that is. When the first two meet, the vacuum stops scanning and goes to vacuum the indexes with what it has.

## A second reading is a different reading

One session, two readings two seconds apart, and the comparison done by the server:

```console runnable
$ $P -c "create temp table snap as select heap_blks_scanned as h from pg_stat_progress_vacuum" -c "select pg_sleep(2)" -c "select (select heap_blks_scanned from pg_stat_progress_vacuum) > (select h from snap) as it_moved_on, (select heap_blks_scanned from pg_stat_progress_vacuum) <= (select heap_blks_total from pg_stat_progress_vacuum) as still_not_past_the_end"
SELECT 1
 pg_sleep 
----------
 
(1 row)

 it_moved_on | still_not_past_the_end 
-------------+------------------------
 t           | t
(1 row)
```

```console runnable
$ $P -c "select p.relid::regclass as the_table, a.state, a.query from pg_stat_progress_vacuum p join pg_stat_activity a using (pid)"
 the_table | state  |          query          
-----------+--------+-------------------------
 big       | active | vacuum (parallel 0) big
(1 row)
```

A temporary table holds the first value, `pg_sleep` waits, and the third statement compares. The answer is that the page count moved on, which is the whole point of a progress view and also its one trap: every number in it was true when you read it and is not true now. There is no snapshot, no consistency between columns read in one row, and no way to ask what the value was a minute ago.

Joining to `pg_stat_activity` on the process id gives the other half of the picture. The activity view says what statement this backend is running and that it is active; the progress view says how far through it is. Neither is any use without the other, which is why every real investigation reads both.

## Every phase it went through

```console runnable
$ phases pg_stat_progress_vacuum vac-phases.txt phase
every reading recorded
```

```console runnable
$ sort -u vac-phases.txt | grep -c -v -F -f known-vac.txt
0
```

```console runnable
$ test -s vac-phases.txt && echo "at least one phase was recorded"
at least one phase was recorded
```

```console runnable
$ wait && cat vac.log
VACUUM
```

The collector sampled the view until it was empty, and the comparison says that nothing it recorded was outside the seven names the view definition knows. That is a deliberately weak claim, and it is the strongest one that can be made twice in a row: which phases a sampler catches depends on how long each one lasts and how often you look. Run this yourself and you will probably see `scanning heap` and `vacuuming indexes` and `vacuuming heap`; you may well miss `truncating heap`, because an unlucky sampler can walk straight past a phase that lasted thirty milliseconds.

The `wait` is the shell waiting for the background job, and the vacuum's own output is the command tag it would have printed if we had run it in the foreground.

## When it ends, the row ends with it

```console runnable
$ $P -c "select count(*) as progress_rows from pg_stat_progress_vacuum"
 progress_rows 
---------------
             0
(1 row)
```

```console runnable
$ $P -c "select last_vacuum is not null as there_is_a_timestamp, vacuum_count, n_dead_tup from pg_stat_all_tables where relname = 'big'"
 there_is_a_timestamp | vacuum_count | n_dead_tup 
----------------------+--------------+------------
 t                    |            1 |          0
(1 row)
```

No rows, immediately. The only thing left anywhere in the server is in the cumulative statistics from the last lesson: a timestamp saying when the table was last vacuumed, a count of how many times, and the dead row estimate now back at zero. There is no history of the vacuum, no record of how long it took, no list of the phases, and nothing that says it was the one we ran rather than an autovacuum. If you want that, the server has to be told to log it, which is what `log_autovacuum_min_duration` and `log_min_duration_statement` are for.

## What a role that is not a superuser sees

A progress view is readable by everybody, which does not mean it tells everybody the same thing.

```console runnable
$ $P -q -c "create role watcher login password 'labpass'" && echo "a role that is not a superuser"
a role that is not a superuser
```

```console runnable
$ $P -q -c "grant connect on database postgres to watcher" && echo "it may connect"
it may connect
```

```console runnable
$ W="psql -w -X -h /home/learner/lab/pv -p 5481 -U watcher -d postgres" && echo "the watcher's client"
the watcher's client
```

```console runnable
$ $P -q -c "delete from big where id % 7 = 0" && echo "more dead rows, for a second vacuum"
more dead rows, for a second vacuum
```

```console runnable
$ PGOPTIONS='-c vacuum_cost_delay=20ms -c vacuum_cost_limit=40' $P -c "vacuum (parallel 0) big" > vac2.log 2>&1 & echo "the same slow vacuum again"
the same slow vacuum again
```

```console runnable
$ waitrow pg_stat_progress_vacuum
the row is there
```

The watcher can see that some backend in this database is vacuuming something: it gets a row, and it gets a real process id and the database name. Everything else is null. Not zero, not hidden behind an error, but null: no relation, no phase, no page counts. The row is there because the command is running and the detail is missing because this role has no business knowing which table another role is working on.

One grant changes it:

```console runnable
$ PGPASSWORD=labpass $W -c "select pid > 0 as a_real_pid, datname, relid is null as no_relation, phase is null as no_phase, heap_blks_total is null as no_numbers from pg_stat_progress_vacuum"
 a_real_pid | datname  | no_relation | no_phase | no_numbers 
------------+----------+-------------+----------+------------
 t          | postgres | t           | t        | t
(1 row)
```

```console runnable
$ $P -q -c "grant pg_read_all_stats to watcher" && echo "the role for reading other sessions' statistics"
the role for reading other sessions' statistics
```

```console runnable
$ PGPASSWORD=labpass $W -c "select pid > 0 as a_real_pid, datname, relid::regclass as the_table, phase is not null as a_phase, heap_blks_total > 0 as numbers from pg_stat_progress_vacuum"
 a_real_pid | datname  | the_table | a_phase | numbers 
------------+----------+-----------+---------+---------
 t          | postgres | big       | t       | t
(1 row)
```

```console runnable
$ wait && cat vac2.log
VACUUM
```

`pg_read_all_stats` is the predefined role from [[roles-and-security]] that exists for exactly this: a monitoring account that may read every statistics and progress view in the cluster without being able to read a single row of anybody's data. With it, the same query from the same role gives the table, the phase and the numbers.

## An index build, parked behind a writer

The index build view is the most useful of the six, because an index build on a large table is the long command people most often want a progress reading on, and because a concurrent build can be waiting rather than working.

```console runnable
$ known create_index known-ci.txt
14
```

```console runnable
$ head -4 known-ci.txt
CREATE INDEX
CREATE INDEX CONCURRENTLY
REINDEX
REINDEX CONCURRENTLY
```

```console runnable
$ tail -10 known-ci.txt
initializing
waiting for writers before build
building index
waiting for writers before validation
index validation: scanning index
index validation: sorting tuples
index validation: scanning table
waiting for old snapshots
waiting for readers before marking dead
waiting for readers before dropping
```

The command column distinguishes four statements: an ordinary build, a concurrent build, a reindex and a concurrent reindex. The phase column has ten values, and five of the ten begin with the word waiting. That proportion is the lesson: much of what a concurrent build does is wait for other sessions, because that is the price of not taking a lock that blocks them.

To see one waiting on purpose, a session that has written to the table and will not commit:

```console runnable
$ $P -c "begin" -c "insert into big values (9999999, 'held')" -c "select pg_sleep(30)" > hold.log 2>&1 & echo "a transaction that has written to the table and will not let go"
a transaction that has written to the table and will not let go
```

```console runnable
$ sleep 1 && echo "a moment for it to take its lock"
a moment for it to take its lock
```

```console runnable
$ $P -c "create index concurrently big_note on big (note)" > cic.log 2>&1 & echo "a concurrent build, which has to wait for the writers"
a concurrent build, which has to wait for the writers
```

```console runnable
$ waitrow "pg_stat_progress_create_index where phase = 'waiting for writers before build'"
the row is there
```

```console runnable
$ $P -c "select relid::regclass as the_table, index_relid::regclass as the_index, command, phase from pg_stat_progress_create_index"
 the_table | the_index |          command          |              phase               
-----------+-----------+---------------------------+----------------------------------
 big       | big_note  | CREATE INDEX CONCURRENTLY | waiting for writers before build
(1 row)
```

```console runnable
$ $P -c "select lockers_total, lockers_done, current_locker_pid = (select pid from pg_stat_activity where query like 'select pg_sleep%') as it_is_the_holder, blocks_total, blocks_done, tuples_total, tuples_done from pg_stat_progress_create_index"
 lockers_total | lockers_done | it_is_the_holder | blocks_total | blocks_done | tuples_total | tuples_done 
---------------+--------------+------------------+--------------+-------------+--------------+-------------
             1 |            0 | t                |            0 |           0 |            0 |           0
(1 row)
```

```console runnable
$ sleep 3 && $P -c "select phase, lockers_done from pg_stat_progress_create_index"
              phase               | lockers_done 
----------------------------------+--------------
 waiting for writers before build |            0
(1 row)
```

The phase is `waiting for writers before build`, and it will stay there as long as the other transaction is open. `lockers_total` is one and `lockers_done` is zero: there is one transaction in the way and none of them has finished. `current_locker_pid` is the process id of the transaction being waited for, and the comparison proves it is the session holding our insert open. Every other number is zero, because a build that has not started has built nothing.

Three seconds later it is in the same phase with the same numbers. This is what a stuck index build looks like, and the view names the process to go and look at.

Terminating the holder lets the build finish:

```console runnable
$ $P -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like 'select pg_sleep%'"
t
```

```console runnable
$ wait && cat cic.log
CREATE INDEX
```

```console runnable
$ $P -c "select indexrelid::regclass as the_index, indisvalid, indisready from pg_index where indrelid = 'big'::regclass order by 1"
 the_index | indisvalid | indisready 
-----------+------------+------------
 big_pkey  | t          | t
 big_note  | t          | t
(2 rows)
```

```console runnable
$ $P -c "select count(*) as progress_rows from pg_stat_progress_create_index"
 progress_rows 
---------------
             0
(1 row)
```

Both indexes are valid and ready. That matters because a concurrent build that fails leaves an invalid index behind, as [[indexes]] showed, and the progress view is how you tell a build that is still working from one that has stopped.

## An ordinary build, and the access method's own phases

```console runnable
$ $P -q -c "drop index big_note" && echo "the index dropped, to build it again without the concurrently"
the index dropped, to build it again without the concurrently
```

```console runnable
$ PGOPTIONS='-c maintenance_work_mem=1MB' $P -c "create index big_note on big (note)" > ci.log 2>&1 & echo "an ordinary build, with a small sort budget"
an ordinary build, with a small sort budget
```

```console runnable
$ phases pg_stat_progress_create_index ci-phases.txt phase
every reading recorded
```

```console runnable
$ sort -u ci-phases.txt | grep -c -v -F -f known-ci.txt
0
```

```console runnable
$ wait && cat ci.log
CREATE INDEX
```

An ordinary build takes a lock that keeps writers out, so it never waits for anybody; it goes straight to building. With the sort budget cut to a megabyte the sort spills to disk and the build takes long enough to sample. Nothing the sampler saw was outside the fourteen names in the view definition.

The phase names during the build come from somewhere else again:

```console runnable
$ $P -c "select proname, pg_get_function_arguments(oid) as it_takes from pg_proc where proname = 'pg_indexam_progress_phasename'"
            proname            |  it_takes   
-------------------------------+-------------
 pg_indexam_progress_phasename | oid, bigint
(1 row)
```

```console runnable
$ $P -c "select n, pg_indexam_progress_phasename((select oid from pg_am where amname = 'btree'), n) as the_phase from generate_series(1, 5) n"
 n |       the_phase        
---+------------------------
 1 | initializing
 2 | scanning table
 3 | sorting live tuples
 4 | sorting dead tuples
 5 | loading tuples in tree
(5 rows)
```

```console runnable
$ $Q -tAc "select pg_get_viewdef('pg_stat_progress_create_index'::regclass, true)" | grep "phasename"
            WHEN 2 THEN 'building index'::text || COALESCE(': '::text || pg_indexam_progress_phasename(s.param9::oid, s.param11), ''::text)
```

The view's `case` has one branch that calls `pg_indexam_progress_phasename` with an access method and a number, and glues the result onto the word building index with a colon. So the sub phases of a build are the access method's own, not the server's: a btree reports initialising, scanning the table, sorting live tuples, sorting dead tuples and loading tuples into the tree, and a different access method reports whatever its own code decides to name. [[access-method-interfaces]] is where that function belongs; here it is enough to know that a phase like `building index: loading tuples in tree` is two strings joined, and the second one came from the index type.

## A reindex, through the same view

```console runnable
$ PGOPTIONS='-c maintenance_work_mem=1MB' $P -c "reindex index big_note" > ri.log 2>&1 & echo "a reindex, through the same view"
a reindex, through the same view
```

```console runnable
$ phases pg_stat_progress_create_index ri-phases.txt command
every reading recorded
```

```console runnable
$ sort -u ri-phases.txt
REINDEX
```

```console runnable
$ wait && cat ri.log
REINDEX
```

A reindex is an index build, so it reports through the index build view, and the only reading the sampler ever got for the command column was REINDEX. That is how you tell which of the four statements a row belongs to, and it is the reason the view has a command column at all.

## An analyze

```console runnable
$ known analyze known-an.txt
6
```

```console runnable
$ cat known-an.txt
initializing
acquiring sample rows
acquiring inherited sample rows
computing statistics
computing extended statistics
finalizing analyze
```

```console runnable
$ $P -q -c "alter table big alter column note set statistics 10000" && echo "a statistics target high enough to make the work visible"
a statistics target high enough to make the work visible
```

```console runnable
$ $P -c "analyze big" > an.log 2>&1 & echo "an analyze in the background"
an analyze in the background
```

```console runnable
$ phases pg_stat_progress_analyze an-phases.txt phase
every reading recorded
```

```console runnable
$ sort -u an-phases.txt | grep -c -v -F -f known-an.txt
0
```

```console runnable
$ wait && cat an.log
ANALYZE
```

```console runnable
$ $P -c "select count(*) as progress_rows_after_it_ended from pg_stat_progress_analyze"
 progress_rows_after_it_ended 
------------------------------
                            0
(1 row)
```

Six phases: initialising, acquiring the sample, acquiring the sample from child tables for a partitioned or inherited table, computing the statistics, computing the extended statistics if there are any, and finalising. The statistics target is set to ten thousand first, because with the default target an analyze of this table is over in a few hundred milliseconds. Again nothing outside the six, and again the row is gone the moment the command finishes.

The other columns, which this run moves through too fast to show one at a time, are the sample block counts, the child table counts for an inherited scan, and the extended statistics counts. They are the analyze equivalent of the vacuum's page counts and they mean what their names say.

## A rewrite: cluster and vacuum full

```console runnable
$ known cluster known-cl.txt
10
```

```console runnable
$ cat known-cl.txt
CLUSTER
VACUUM FULL
initializing
seq scanning heap
index scanning heap
sorting tuples
writing new heap
swapping relation files
rebuilding index
performing final cleanup
```

```console runnable
$ PGOPTIONS='-c maintenance_work_mem=1MB' $P -c "cluster big using big_pkey" > cl.log 2>&1 & echo "a cluster, which rewrites the table in index order"
a cluster, which rewrites the table in index order
```

```console runnable
$ phases pg_stat_progress_cluster cl-phases.txt "command || ': ' || phase"
every reading recorded
```

```console runnable
$ sort -u cl-phases.txt | grep -c -v -F -f known-cl.txt
0
```

```console runnable
$ wait && cat cl.log
CLUSTER
```

One view for two commands and eight phases: it initialises, scans the heap either sequentially or through the index, sorts the tuples if it needed to, writes the new heap, swaps the files, rebuilds the indexes and finishes. Both the commands and the phases came out of the view definition, so the sampler's readings are checked against the server's own list, and nothing was outside it.

`vacuum full` is the same machinery:

```console runnable
$ PGOPTIONS='-c maintenance_work_mem=1MB' $P -c "vacuum full big" > vf.log 2>&1 & echo "a vacuum full, which is the same machinery"
a vacuum full, which is the same machinery
```

```console runnable
$ phases pg_stat_progress_cluster vf-phases.txt command
every reading recorded
```

```console runnable
$ sort -u vf-phases.txt
VACUUM FULL
```

```console runnable
$ wait && cat vf.log
VACUUM
```

The only reading for the command column was VACUUM FULL, and the phases are the same eight, because a `vacuum full` is a rewrite of the table into a new file exactly like a `cluster` without the ordering. The command tag it prints is still VACUUM, which is the one place the two are hard to tell apart from the outside.

## A copy, which has no phases at all

```console runnable
$ $P -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_progress_copy'::regclass and attnum > 0"
pid datid datname relid command type bytes_processed bytes_total tuples_processed tuples_excluded tuples_skipped
```

```console runnable
$ $Q -tAc "select pg_get_viewdef('pg_stat_progress_copy'::regclass, true)" | grep "THEN '"
            WHEN 1 THEN 'COPY FROM'::text
            WHEN 2 THEN 'COPY TO'::text
            WHEN 1 THEN 'FILE'::text
            WHEN 2 THEN 'PROGRAM'::text
            WHEN 3 THEN 'PIPE'::text
            WHEN 4 THEN 'CALLBACK'::text
```

The copy view is the odd one out: no phase column anywhere. A copy has nothing a phase would describe, since it reads rows and writes them until there are none left. What it has instead is two more mappings, a command of either COPY FROM or COPY TO, and a type saying where the data is coming from or going to: a file, a program, the client connection, or a callback, which is what a copy from inside a C function uses.

A file to load, a table to load it into, and a trigger to make the load slow enough to watch:

```console runnable
$ $P -q -c "copy (select g, 'row ' || g from generate_series(1, 20000) g) to '/home/learner/lab/pv/mini.csv' with (format csv)" && wc -c < mini.csv
297788
```

```console runnable
$ $P -q -c "create table mini (id int, note text)" && echo "a table to load it into"
a table to load it into
```

```console runnable
$ $P -q -c "create function slow() returns trigger language plpgsql as 'begin perform pg_sleep(0.001); return new; end'" && echo "a trigger function that sleeps a millisecond a row"
a trigger function that sleeps a millisecond a row
```

```console runnable
$ $P -q -c "create trigger mini_slow before insert on mini for each row execute function slow()" && echo "which makes a twenty thousand row load slow enough to watch"
which makes a twenty thousand row load slow enough to watch
```

```console runnable
$ $P -c "copy mini from '/home/learner/lab/pv/mini.csv' with (format csv)" > cp1.log 2>&1 & echo "the load started"
the load started
```

```console runnable
$ waitrow "pg_stat_progress_copy where bytes_processed > 0 and tuples_processed > 0"
the row is there
```

```console runnable
$ $P -c "select relid::regclass as the_table, command, type, bytes_total = (pg_stat_file('/home/learner/lab/pv/mini.csv')).size as bytes_total_is_the_file_size from pg_stat_progress_copy"
 the_table |  command  | type | bytes_total_is_the_file_size 
-----------+-----------+------+------------------------------
 mini      | COPY FROM | FILE | t
(1 row)
```

```console runnable
$ $P -c "select bytes_processed > 0 as it_has_read_some, bytes_processed <= bytes_total as not_past_the_end, tuples_processed > 0 as it_has_inserted_some, tuples_excluded, tuples_skipped from pg_stat_progress_copy"
 it_has_read_some | not_past_the_end | it_has_inserted_some | tuples_excluded | tuples_skipped 
------------------+------------------+----------------------+-----------------+----------------
 t                | t                | t                    |               0 |              0
(1 row)
```

```console runnable
$ $P -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like 'copy mini from%'"
t
```

```console runnable
$ wait && grep -c "terminating connection" cp1.log
1
```

Twenty thousand rows and a shade under three hundred kilobytes. The row says the table, that this is a COPY FROM, and that the source is a FILE, and `bytes_total` is exactly the size of that file: when the source is a file the server stats it up front and so can tell you what fraction is done. `bytes_processed` has moved, has not passed the total, and rows are going in. The two columns for rows that did not go in are both zero.

Terminating it mid load leaves the table with however many rows had been inserted and rolled back, which is to say empty, and the client's log has the one line the server sends when a backend is terminated. [[loading-and-unloading-data]] is the module for what `copy` itself does; this is only about watching it.

## A where clause, and rows that never arrive

```console runnable
$ $P -q -c "truncate mini" && echo "empty again"
empty again
```

```console runnable
$ $P -c "copy mini from '/home/learner/lab/pv/mini.csv' with (format csv) where (id % 2 = 0)" > cp2.log 2>&1 & echo "the same load with a where clause"
the same load with a where clause
```

```console runnable
$ waitrow "pg_stat_progress_copy where tuples_excluded > 0 and tuples_processed > 0"
the row is there
```

```console runnable
$ $P -c "select tuples_processed > 0 as it_has_inserted_some, tuples_excluded > 0 as the_where_clause_rejected_some, tuples_processed + tuples_excluded <= 20000 as never_more_than_the_file from pg_stat_progress_copy"
 it_has_inserted_some | the_where_clause_rejected_some | never_more_than_the_file 
----------------------+--------------------------------+--------------------------
 t                    | t                              | t
(1 row)
```

```console runnable
$ $P -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like 'copy mini from%'"
t
```

```console runnable
$ wait && echo "stopped again"
stopped again
```

A `copy` with a `where` clause reads every row and inserts the ones that pass, and the two counts are kept separately: `tuples_processed` is what went in, `tuples_excluded` is what the clause threw away, and together they can never exceed the number of rows in the file. The third column of that kind, `tuples_skipped`, is for rows that could not be parsed at all under `on_error ignore`, and it stays at zero here because every row in our file is good.

## A source with no size

```console runnable
$ $P -q -c "drop trigger mini_slow on mini" && $P -q -c "truncate mini" && echo "the trigger gone, for a source that is slow by itself"
the trigger gone, for a source that is slow by itself
```

```console runnable
$ $P -c "copy mini from program 'for i in 1 2 3 4 5 6 7 8 9 10; do echo 7,a row; sleep 1; done' with (format csv)" > cp3.log 2>&1 & echo "a program that prints one row a second"
a program that prints one row a second
```

```console runnable
$ waitrow pg_stat_progress_copy
the row is there
```

```console runnable
$ sleep 3 && $P -c "select command, type, bytes_total as no_total_at_all, bytes_processed, tuples_processed from pg_stat_progress_copy"
  command  |  type   | no_total_at_all | bytes_processed | tuples_processed 
-----------+---------+-----------------+-----------------+------------------
 COPY FROM | PROGRAM |               0 |               0 |                0
(1 row)
```

```console runnable
$ wait && cat cp3.log
COPY 10
```

```console runnable
$ $P -tAc "select count(*) from mini"
10
```

A program that prints one row a second, and three seconds in the view says `bytes_total` is zero, `bytes_processed` is zero and `tuples_processed` is zero. The first zero is honest: the server cannot stat a program's output, so there is no total to report and no percentage to compute. The other two are the interesting ones. The server reads a copy source in sixty four kilobyte chunks, and a chunk read from a pipe does not return until the pipe is full or the writer has closed it. Our program has written about thirty bytes, so the server is still inside one read, and a counter that is updated per chunk has nothing to report.

So the progress row for a trickling source says nothing at all until the source closes, and then the copy finishes and the row disappears. Ten rows arrived in the end. This is the one case in the lesson where the progress view is useless, and knowing why is more useful than the view would have been.

## A copy out

```console runnable
$ $P -c "copy (select g, repeat('y', 200) from generate_series(1, 400000) g) to '/home/learner/lab/pv/out.csv' with (format csv)" > cp4.log 2>&1 & echo "a copy out of the server this time"
a copy out of the server this time
```

```console runnable
$ V=0; while [ $V -lt 600 ]; do R=$($P -tAc "select command || ' ' || type || ' ' || bytes_total from pg_stat_progress_copy" 2>/dev/null); [ -n "$R" ] && echo "$R" && break; V=$((V+1)); sleep 0.02; done
COPY TO FILE 0
```

```console runnable
$ wait && cat cp4.log
COPY 400000
```

```console runnable
$ rm -f out.csv && echo "the file removed"
the file removed
```

A copy out of the server reports a command of COPY TO, a type of FILE, and a `bytes_total` of zero: the server knows how much it has written but not how much it is going to write, because that depends on rows it has not formatted yet. Four hundred thousand rows went out. The poll here is tighter than elsewhere, twenty milliseconds, because a copy to a local file is fast and this reading is the only thing in the lesson that has to be caught rather than waited for.

## A base backup

```console runnable
$ $P -q -c "drop table big" && $P -q -c "drop table mini" && $P -q -c "drop function slow" && echo "the tables gone, so the backup is only the cluster"
the tables gone, so the backup is only the cluster
```

```console runnable
$ $P -q -c "checkpoint" && echo "and everything on disk"
and everything on disk
```

```console runnable
$ $P -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_stat_progress_basebackup'::regclass and attnum > 0"
pid phase backup_total backup_streamed tablespaces_total tablespaces_streamed
```

```console runnable
$ known basebackup known-bb.txt
6
```

```console runnable
$ cat known-bb.txt
initializing
waiting for checkpoint to finish
estimating backup size
streaming database files
waiting for wal archiving to finish
transferring wal files
```

The last view is the one that is not about a database at all: six columns, and no `datid` and no `relid` among them, because a base backup copies the whole cluster. Its phases are the six steps `pg_basebackup` goes through, and the two pairs of counters are bytes and tablespaces.

```console runnable
$ rm -rf bk && pg_basebackup -h /home/learner/lab/pv -p 5481 -U learner -D bk -X none --max-rate=2048 --checkpoint=fast > bb.log 2>&1 & echo "a base backup, rate limited so it can be watched"
a base backup, rate limited so it can be watched
```

```console runnable
$ phases pg_stat_progress_basebackup bb-phases.txt phase
every reading recorded
```

```console runnable
$ sort -u bb-phases.txt | grep -c -v -F -f known-bb.txt
0
```

```console runnable
$ wait && cat bb.log
NOTICE:  WAL archiving is not enabled; you must ensure that all required WAL segments are copied through other means to complete the backup
```

```console runnable
$ cat bk/PG_VERSION
18
```

```console runnable
$ test -f bk/backup_label && echo "with a backup label in it"
with a backup label in it
```

```console runnable
$ rm -rf bk && echo "the copy removed"
the copy removed
```

The rate limit is what makes it watchable: two megabytes a second over a cluster of a few dozen megabytes gives a backup that lasts long enough to sample, and the phases the sampler saw were all in the server's list. The notice is the server pointing out that this cluster has no WAL archiving, so a backup taken with `-X none` is not restorable on its own, which [[backup-and-restore]] goes into properly. What is on disk afterwards is a copy of the cluster with its version file and a backup label, and we remove it because a second copy of a cluster is not what this lesson is about.

The thing to carry away is that this is the view to read when somebody asks how long the nightly backup has left, and that it reports the backup from inside the server rather than from the client. The client's own progress output needs `-P`, and [[the-command-line-programs]] covers that; the view works whether or not anybody passed it.

## MySQL: the instrumentation that is off

The other engine's answer to this whole lesson is the performance schema, and in this build it is switched off.

```console runnable
$ mysql learner -e "show variables like 'performance_schema'"
Variable_name	Value
performance_schema	OFF
```

```console runnable
$ mysql learner -e "select count(*) as tables_named_stage from information_schema.tables where table_schema = 'performance_schema' and table_name like '%stage%'"
tables_named_stage
8
```

```console runnable
$ mysql learner -e "select table_name from information_schema.tables where table_schema = 'performance_schema' and table_name like 'events_stages%' order by 1"
TABLE_NAME
events_stages_current
events_stages_history
events_stages_history_long
events_stages_summary_by_account_by_event_name
events_stages_summary_by_host_by_event_name
events_stages_summary_by_thread_by_event_name
events_stages_summary_by_user_by_event_name
events_stages_summary_global_by_event_name
```

```console runnable
$ mysql learner -e "select column_name, data_type from information_schema.columns where table_schema = 'performance_schema' and table_name = 'events_stages_current' and column_name like 'WORK%' order by 1"
COLUMN_NAME	DATA_TYPE
WORK_COMPLETED	bigint
WORK_ESTIMATED	bigint
```

```console runnable
$ mysql learner -e "select (select count(*) from performance_schema.setup_instruments where name like 'stage/%') as stage_instruments, (select count(*) from performance_schema.events_stages_current) as stages_running"
stage_instruments	stages_running
0	0
```

Eight tables with stage in the name, which is that engine's word for a phase. The current one, three levels of history, and four summaries by account, host, thread and user. The two columns that would carry a progress reading are there in the current table: `WORK_COMPLETED` and `WORK_ESTIMATED`, both `bigint`, which is the same idea as `heap_blks_scanned` and `heap_blks_total` with the names generalised.

What is not there is any data. With the engine off there are no stage instruments at all, not disabled ones but none, and no stages running. So on this server there is no progress reporting of any kind: an `alter table` that takes an hour reports nothing, and the only way to change that is to turn the performance schema on at startup and enable the stage instruments, which is a server restart and a measurable overhead rather than a view you can read.

## MySQL: what is left

```console runnable
$ mysql learner -e "select count(*) as columns_in_processlist from information_schema.columns where table_schema = 'information_schema' and table_name = 'PROCESSLIST'"
columns_in_processlist
8
```

```console runnable
$ mysql learner -e "select command, state, info from information_schema.processlist where id = connection_id()"
command	state	info
Query	executing	select command, state, info from information_schema.processlist where id = connection_id()
```

```console runnable
$ mysql learner -e "select sleep(5)" > /dev/null 2>&1 & echo "a statement that will take five seconds"
a statement that will take five seconds
```

```console runnable
$ sleep 1 && mysql learner -e "select command, state, info from information_schema.processlist where info like 'select sleep%'"
command	state	info
Query	User sleep	select sleep(5)
```

```console runnable
$ wait && echo "it finished on its own"
it finished on its own
```

The process list, eight columns, one row per connection. For your own session it says the command kind, a state of executing, and the statement text. For somebody else's it says the same, and the state is the only thing resembling progress: here a statement that is sleeping reports `User sleep`, and a long `alter table` would report something like altering table. It is a word, not a number. There is no page count, no row count, no estimate and no percentage, and the row disappears when the statement ends exactly as in Postgres.

So the comparison is not that one engine has progress views and the other has none. It is that one engine reports progress by default with numbers, and the other reports a state word by default and numbers only if you turn on an instrumentation framework first.

## SQLite: no views, and one handler

```console runnable
$ sqlite3 /home/learner/pv.db "create table t (id integer primary key, note text)" && sqlite3 /home/learner/pv.db "insert into t select value, 'row ' || value from generate_series(1, 1000)" && echo "a thousand rows in a file of our own"
a thousand rows in a file of our own
```

```console runnable
$ sqlite3 /home/learner/pv.db "select (select count(*) from pragma_function_list where name like '%progress%') as functions, (select count(*) from pragma_pragma_list where name like '%progress%') as pragmas"
0|0
```

```console runnable
$ sqlite3 /home/learner/pv.db ".help progress" 2>&1 | head -5
.progress N              Invoke progress handler after every N opcodes
   --limit N                 Interrupt after N progress callbacks
   --once                    Do no more than one progress interrupt
   --quiet|-q                No output except at interrupts
   --reset                   Reset the count for each input and interrupt
```

```console runnable
$ sqlite3 /home/learner/pv.db ".progress 100000" "select count(*) from t" 2>&1
1000
```

```console runnable
$ sqlite3 /home/learner/pv.db ".progress 1000 --limit 2 --quiet" "with recursive c(n) as (select 1 union all select n+1 from c where n < 500000) select count(*) from c" 2>&1
Error: stepping, interrupted (9)
Progress limit reached (2)
```

```console runnable
$ sqlite3 /home/learner/pv.db "pragma integrity_check" && rm -f /home/learner/pv.db && echo "the file removed"
ok
the file removed
```

Nothing in the function list and nothing in the pragma list mentions progress, because the library's answer is a C callback: a program registers a function and the engine calls it every so many virtual machine instructions. There is no SQL interface to it at all, which is consistent with everything else in this engine: a progress view would need a second connection reading shared state, and there is no second connection.

The command line shell exposes the callback as a dot command. With a large count it prints nothing extra. With a small count and a limit it interrupts the statement after that many callbacks, which is the other thing a progress handler is for: it is the only way to put a time limit on a query in a library that has no statement timeout. The error is the interrupt arriving inside the step, and the line after it is the shell saying why.

The file is sound afterwards, because interrupting a read changes nothing.

## Clearing up

```console runnable
$ $P -q -c "drop owned by watcher" && $P -q -c "drop role watcher" && echo "the watcher gone"
the watcher gone
```

```console runnable
$ $P -tAc "select count(*) from pg_class where relname in ('big', 'mini')"
0
```

```console runnable
$ pg_ctl -D pgd -m fast stop > stop.log 2>&1 && grep -c "server stopped" stop.log
1
```

```console runnable
$ mysql learner -N -e "select count(*) from information_schema.tables where table_schema = 'learner'"
0
```

```console runnable
$ cd /home/learner && rm -rf /home/learner/lab/pv && test -d /home/learner/lab/pv || echo "the folder of our own is gone"
the folder of our own is gone
```

```console runnable
$ pgrep -c -x postgres
9
```

Nothing of ours in any of the three engines, no cluster of our own, no folder of our own, and the nine processes the course cluster started with.

## What to remember

Six progress views, one per kind of long command, all of them views over `pg_stat_get_progress_info` with twenty generic integer columns given names.

A progress row exists only while the command runs, has no `stats_reset` column, and cannot be reset because nothing is kept.

Which phase a single reading shows depends on when you looked, and no part of the server records the phases a finished command went through.

A role without `pg_read_all_stats` sees the row and the process id and nulls for everything else.

A concurrent index build spends most of its phases waiting, and `current_locker_pid` names the session it is waiting for.

The copy view has no phase column, a `bytes_total` only when the source is a file, and nothing at all to say while a trickling program source is still inside one chunk read.

`cluster` and `vacuum full` report through one view and differ only in whether the scan is ordered.

The sub phases of an index build come from the access method through `pg_indexam_progress_phasename`.

When a command ends, the only record left is in the cumulative statistics and in the log if the server was told to write one.

MySQL reports a state word in the process list and keeps its numbers behind a performance schema that is off here; SQLite has a C callback and no SQL interface at all.

```quiz
id: q-pv-where-the-columns-come-from
question: "Where do the columns of a progress view come from?"
options:
  - text: "From twenty generic bigint columns of one C function, which each view renames"
    correct: true
    explain: "Every one of the six is a view over pg_stat_get_progress_info, whose output is a pid, a database, a relation and param1 to param20."
  - text: "From a table in pg_catalog that each running command inserts into"
    why: "There is no such table. A command that reports progress writes integers into shared memory slots, and nothing is inserted anywhere."
  - text: "From one function per view, written for that command"
    why: "There is one function for all six. The command name is its argument."
  - text: "From the cumulative statistics, filtered to the current command"
    why: "The cumulative statistics are a different system with its own functions, and they keep nothing about a command in flight."
```

```quiz
id: q-pv-two-readings-disagree
question: "Two readings of pg_stat_progress_vacuum a second apart disagree. What is wrong?"
options:
  - text: "Nothing. The command has done more work, and a progress row is a live reading with no snapshot behind it"
    correct: true
    explain: "Every number in the row was true when it was read. There is no consistency guarantee between readings, or even between columns."
  - text: "The statistics have not been flushed yet, so the first reading was stale"
    why: "That is the cumulative statistics, which flush at transaction end. Progress values are written straight into shared memory and read live."
  - text: "The vacuum restarted, which resets the counters"
    why: "A vacuum that goes round its index and heap phases again increments index_vacuum_count and keeps its page counts."
  - text: "One of the two sessions is in a different snapshot"
    why: "Snapshots govern table rows, not shared memory counters. Both sessions read the same live values."
```

```quiz
id: q-pv-no-read-all-stats
question: "A role with no extra privileges selects from pg_stat_progress_vacuum while another role vacuums a table. What does it get?"
options:
  - text: "A row with a real pid and the database name, and nulls for the relation, the phase and the numbers"
    correct: true
    explain: "The row exists because the command is running; the detail is withheld because the role has no business knowing which table another role is working on."
  - text: "No rows at all"
    why: "The row is visible. Only its detail is nulled out."
  - text: "The whole row, because the progress views are world readable"
    why: "They are readable, but the function nulls the detail for a caller without pg_read_all_stats or ownership."
  - text: "An error about insufficient privilege"
    why: "There is no refusal here. Nulls are the whole mechanism."
```

```quiz
id: q-pv-stuck-concurrent-build
question: "A create index concurrently has been in the phase waiting for writers before build for twenty minutes. What do you look at?"
options:
  - text: "current_locker_pid, which names the session the build is waiting for"
    correct: true
    explain: "A concurrent build waits for every transaction that could write to the table. The column names the one it is waiting on, and pg_stat_activity says what that session is doing."
  - text: "blocks_done against blocks_total, to see how far the build has got"
    why: "Both are zero. A build that is still waiting has not read a block."
  - text: "The lock table, because the build is blocked on a lock"
    why: "It is not blocked on a lock. It holds its own lock and is waiting for other transactions to finish."
  - text: "index_vacuum_count, which counts the retries"
    why: "That column belongs to the vacuum view and has nothing to do with an index build."
```

```quiz
id: q-pv-copy-has-no-phase
question: "What is the phase column of pg_stat_progress_copy?"
options:
  - text: "There is no phase column. A copy has a command, a type, and four counters"
    correct: true
    explain: "A copy reads rows and writes them until there are none left, so there is nothing a phase would describe."
  - text: "A single phase called copying, for the whole run"
    why: "There is no phase column at all, not a one-valued one."
  - text: "The same phases as a cluster, because both move rows"
    why: "Those eight phases describe a rewrite. The copy view has no phase column."
  - text: "A phase per million rows processed"
    why: "Phases are named steps in a command, never a progress bar."
```

```quiz
id: q-pv-bytes-total-zero
question: "A copy from a file reports bytes_total; a copy from a program reports zero. Why?"
options:
  - text: "The server can ask the filesystem how big a file is, and cannot ask a program how much it will print"
    correct: true
    explain: "A file source is stat'd up front, so there is a total to report. A program, a pipe or a client connection has no knowable size."
  - text: "A program source is read in one go, so there is nothing to report"
    why: "It is read in chunks like any other source. The zero is about the unknown total, not the reading."
  - text: "bytes_total is only set once the copy completes"
    why: "For a file it is set at the start, which is what makes a percentage possible."
  - text: "The program's output is compressed, so the size would be wrong"
    why: "There is no compression. The size is simply unknowable before the program has finished writing."
```

```quiz
id: q-pv-what-is-left
question: "What is left in the server after a vacuum you watched finishes?"
options:
  - text: "A last vacuum timestamp and a vacuum count in the cumulative statistics, and nothing else unless the server was told to log it"
    correct: true
    explain: "The progress row is gone immediately. There is no history of phases, no duration, and no record of which command it was."
  - text: "The last progress row, kept until the next command of the same kind"
    why: "It disappears the moment the command ends. A count of the view is zero straight afterwards."
  - text: "A row in a progress history table"
    why: "There is no such table. Sampling the view yourself is the only way to get a sequence of phases."
  - text: "The phase sequence, in pg_stat_all_tables"
    why: "That view holds counters and timestamps, not phases."
```

```quiz
id: q-pv-am-sub-phases
question: "Where do the sub phases of an index build, such as loading tuples in tree, come from?"
options:
  - text: "From the access method, through pg_indexam_progress_phasename, glued onto the word building index by the view"
    correct: true
    explain: "The view's case branch for the build phase calls that function with the access method's oid and its own phase number."
  - text: "From the server's list of create index phases, like the other nine"
    why: "The other nine are the server's. This one branch delegates to the index type."
  - text: "From the sort code, which names its own passes"
    why: "The function is the access method's, and a different index type reports entirely different sub phases."
  - text: "From the planner, which chose the build strategy"
    why: "The planner has nothing to do with it. The names come from the access method at run time."
```

```quiz
id: q-pv-other-engines
question: "What do the other two engines offer in place of these views?"
options:
  - text: "MySQL has a state word in the process list, with numbers only if the performance schema is on; SQLite has a C callback and no SQL interface"
    correct: true
    explain: "The two work columns exist in the stage tables, but with the engine off there are no stage instruments at all; SQLite's handler is registered from C and exposed only by the shell."
  - text: "MySQL has one progress view per command kind, like Postgres"
    why: "It has stage tables that could carry a reading, and in this build they are empty because the performance schema is off."
  - text: "SQLite has a pragma that reports the progress of the current statement"
    why: "No pragma and no function in this build mentions progress. The only facility is the callback."
  - text: "Neither engine has anything at all"
    why: "MySQL has the process list state, and SQLite has a progress handler that can also interrupt a statement."
```

```task
id: p-progress-views
title: "The six views, and a vacuum from nothing"
folder: /home/learner/lab/pv1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pv1
  cd /home/learner/lab/pv1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf /home/learner/lab/pv1/pgd
  rm -f views.txt vacuum.txt phases.txt privilege.txt known-vac.txt vac-phases.txt waits.log
  echo "a folder for the six views and one vacuum"
goal: |
  1. In views.txt, count the views in pg_catalog whose name begins with pg_stat_progress, list them, then read the three things worth knowing about pg_stat_get_progress_info: that its arguments go up to param20, that it returns rows, and its volatility. Ask it for a command name the server does not know. Count the lines of the vacuum view definition that name a column, and count the columns of that view called stats_reset.
  2. In vacuum.txt, start a cluster of your own on port 5482 with autovacuum off, read back its port and that setting, then make a table of a hundred and twenty thousand rows with a primary key and delete every third row.
  3. Write a shell function that polls a view until it has a row. Start a vacuum in the background with a cost delay of twenty milliseconds and a cost limit of forty, wait until its phase is scanning heap, and read the row: the process id, the database, the table and the phase. Then read the page counts and the index counts, then the dead row budget, then join the progress view to pg_stat_activity for the state and the statement.
  4. In phases.txt, pull the vacuum phase names out of the view definition itself, count them and list them. Write a second shell function that records a reading from a view every tenth of a second until the view is empty.
  5. In privilege.txt, read a role name and whether it is a superuser for a new role called pv_watcher, with a password and the right to connect. Delete more rows, start a second slow vacuum, wait for the scanning heap phase, and have the watcher read the row: a real process id, the database, and nulls for the relation, the phase and the numbers. Grant pg_read_all_stats and have it read the same row again, this time with the table, a phase and the numbers.
  6. Sample the rest of that vacuum into phases.txt, count how many readings were outside the names you extracted, and say that at least one was recorded. When it has finished, count the rows left in the view and read the table's cumulative vacuum statistics. Then drop what the role owns and the role itself, count the roles left with that name, stop the cluster and count the line that says so.
hints:
  - 'A progress row exists only while the command runs, so start the command in the background with an ampersand and poll for the row before reading it'
  - 'Poll with a shell function that selects count from the view with a where clause on the phase you want, so the reading you take is always from the same phase'
  - 'The phase names are in the view definition: pipe pg_get_viewdef through grep for the word THEN and strip everything around the quoted string'
  - 'The watcher needs a password in the environment and the host form of the connection, because a local connection as another role is refused by peer authentication'
solution: |
  cd /home/learner/lab/pv1
  Q="psql -w -X -d learner"
  $Q -tAc "select count(*) as progress_views from pg_views where schemaname = 'pg_catalog' and viewname like 'pg_stat_progress%'" > views.txt
  $Q -c "select viewname from pg_views where schemaname = 'pg_catalog' and viewname like 'pg_stat_progress%' order by 1" >> views.txt
  $Q -c "select pg_get_function_arguments(oid) like '%param20%' as twenty_params, proretset as it_returns_rows, provolatile from pg_proc where proname = 'pg_stat_get_progress_info'" >> views.txt
  $Q -c "select * from pg_stat_get_progress_info('NOSUCHCOMMAND')" >> views.txt 2>&1
  $Q -tAc "select pg_get_viewdef('pg_stat_progress_vacuum'::regclass, true)" | grep -c "AS " >> views.txt
  $Q -c "select count(*) as reset_columns from pg_attribute where attrelid = 'pg_stat_progress_vacuum'::regclass and attname = 'stats_reset'" >> views.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5482 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/pv1 -c autovacuum=off" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/pv1 -p 5482 -d postgres"
  $P -tAc "select current_setting('port') || ' ' || current_setting('autovacuum') as a_cluster_of_our_own" > vacuum.txt
  $P -q -c "create table big (id int primary key, note text)"
  $P -q -c "insert into big select g, repeat('x', 180) from generate_series(1, 120000) g"
  $P -q -c "delete from big where id % 3 = 0"
  waitrow() { V=0; while [ $V -lt 400 ]; do C=$($P -tAc "select count(*) from $1" 2>/dev/null); [ "$C" = "1" ] && break; V=$((V+1)); sleep 0.1; done; echo "waitrow $V $C" >> waits.log; }
  PGOPTIONS='-c vacuum_cost_delay=20ms -c vacuum_cost_limit=40' $P -c "vacuum (parallel 0) big" > vac.log 2>&1 &
  waitrow "pg_stat_progress_vacuum where phase = 'scanning heap' and heap_blks_scanned > 0 and num_dead_item_ids > 0 and dead_tuple_bytes > 0"
  $P -c "select pid > 0 as a_real_pid, datname, relid::regclass as the_table, phase from pg_stat_progress_vacuum" >> vacuum.txt
  $P -c "select heap_blks_total > 0 as it_knows_the_size, heap_blks_scanned > 0 as it_has_started, heap_blks_scanned <= heap_blks_total as not_past_the_end, index_vacuum_count, indexes_total from pg_stat_progress_vacuum" >> vacuum.txt
  $P -c "select max_dead_tuple_bytes > 0 as a_budget, dead_tuple_bytes > 0 as some_of_it_used, num_dead_item_ids > 0 as it_found_dead_rows from pg_stat_progress_vacuum" >> vacuum.txt
  $P -c "select a.state, a.query from pg_stat_progress_vacuum p join pg_stat_activity a using (pid)" >> vacuum.txt
  wait
  $Q -tAc "select pg_get_viewdef('pg_stat_progress_vacuum'::regclass, true)" | grep "THEN '" | sed "s/.*THEN '//; s/'.*//" > known-vac.txt
  wc -l < known-vac.txt > phases.txt
  cat known-vac.txt >> phases.txt
  phases() { : > $2; V=0; while [ $V -lt 300 ]; do R=$($P -tAc "select $3 from $1" 2>/dev/null); [ -n "$R" ] && echo "$R" >> $2; C=$($P -tAc "select count(*) from $1" 2>/dev/null); [ "$C" = "0" ] && [ -s $2 ] && break; V=$((V+1)); sleep 0.1; done; echo "phases $V" >> waits.log; }
  $P -q -c "create role pv_watcher login password 'labpass'"
  $P -q -c "grant connect on database postgres to pv_watcher"
  W="psql -w -X -h /home/learner/lab/pv1 -p 5482 -U pv_watcher -d postgres"
  $P -tAc "select rolname || ' ' || rolsuper::text as the_role_and_whether_it_is_a_superuser from pg_roles where rolname = 'pv_watcher'" > privilege.txt
  $P -q -c "delete from big where id % 7 = 0"
  PGOPTIONS='-c vacuum_cost_delay=20ms -c vacuum_cost_limit=40' $P -c "vacuum (parallel 0) big" > vac2.log 2>&1 &
  waitrow "pg_stat_progress_vacuum where phase = 'scanning heap' and heap_blks_scanned > 0 and num_dead_item_ids > 0 and dead_tuple_bytes > 0"
  PGPASSWORD=labpass $W -c "select pid > 0 as a_real_pid, datname, relid is null as no_relation, phase is null as no_phase, heap_blks_total is null as no_numbers from pg_stat_progress_vacuum" >> privilege.txt
  $P -q -c "grant pg_read_all_stats to pv_watcher"
  PGPASSWORD=labpass $W -c "select pid > 0 as a_real_pid, datname, relid::regclass as the_table, phase is not null as a_phase, heap_blks_total > 0 as numbers from pg_stat_progress_vacuum" >> privilege.txt
  phases pg_stat_progress_vacuum vac-phases.txt phase
  sort -u vac-phases.txt | grep -c -v -F -f known-vac.txt >> phases.txt
  test -s vac-phases.txt && echo "at least one phase was recorded" >> phases.txt
  wait
  $P -c "select count(*) as progress_rows_when_it_ended from pg_stat_progress_vacuum" >> phases.txt
  $P -c "select last_vacuum is not null as there_is_a_timestamp, vacuum_count, n_dead_tup from pg_stat_all_tables where relname = 'big'" >> phases.txt
  $P -q -c "drop owned by pv_watcher"
  $P -q -c "drop role pv_watcher"
  $P -tAc "select count(*) as roles_left from pg_roles where rolname = 'pv_watcher'" >> privilege.txt
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> privilege.txt
checks:
  - name: "the six views and the function behind them"
    run: cd /home/learner/lab/pv1 && test -s views.txt && cat views.txt
    expect: |
      6
                 viewname            
      -------------------------------
       pg_stat_progress_analyze
       pg_stat_progress_basebackup
       pg_stat_progress_cluster
       pg_stat_progress_copy
       pg_stat_progress_create_index
       pg_stat_progress_vacuum
      (6 rows)

       twenty_params | it_returns_rows | provolatile 
      ---------------+-----------------+-------------
       t             | t               | s
      (1 row)

      ERROR:  invalid command name: "NOSUCHCOMMAND"
      11
       reset_columns 
      ---------------
                   0
      (1 row)
  - name: "a vacuum reporting its progress"
    run: cd /home/learner/lab/pv1 && test -s vacuum.txt && cat vacuum.txt
    expect: |
      5482 off
       a_real_pid | datname  | the_table |     phase     
      ------------+----------+-----------+---------------
       t          | postgres | big       | scanning heap
      (1 row)

       it_knows_the_size | it_has_started | not_past_the_end | index_vacuum_count | indexes_total 
      -------------------+----------------+------------------+--------------------+---------------
       t                 | t              | t                |                  0 |             0
      (1 row)

       a_budget | some_of_it_used | it_found_dead_rows 
      ----------+-----------------+--------------------
       t        | t               | t
      (1 row)

       state  |          query          
      --------+-------------------------
       active | vacuum (parallel 0) big
      (1 row)
  - name: "every phase it went through, and nothing after it"
    run: cd /home/learner/lab/pv1 && test -s phases.txt && cat phases.txt
    expect: |
      7
      initializing
      scanning heap
      vacuuming indexes
      vacuuming heap
      cleaning up indexes
      truncating heap
      performing final cleanup
      0
      at least one phase was recorded
       progress_rows_when_it_ended 
      -----------------------------
                                 0
      (1 row)

       there_is_a_timestamp | vacuum_count | n_dead_tup 
      ----------------------+--------------+------------
       t                    |            2 |          0
      (1 row)
  - name: "what a role without pg_read_all_stats sees"
    run: cd /home/learner/lab/pv1 && test -s privilege.txt && cat privilege.txt
    expect: |
      pv_watcher false
       a_real_pid | datname  | no_relation | no_phase | no_numbers 
      ------------+----------+-------------+----------+------------
       t          | postgres | t           | t        | t
      (1 row)

       a_real_pid | datname  | the_table | a_phase | numbers 
      ------------+----------+-----------+---------+---------
       t          | postgres | big       | t       | t
      (1 row)

      0
      1
```

```task
id: p-progress-index
title: "An index build, a rewrite and a copy"
folder: /home/learner/lab/pv2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pv2
  cd /home/learner/lab/pv2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf /home/learner/lab/pv2/pgd
  rm -f build.txt phases.txt rewrite.txt copy.txt known-ci.txt known-cl.txt mini.csv out.csv waits.log
  echo "a folder for an index build, a rewrite and a copy"
goal: |
  1. In build.txt, pull the phase and command names out of the index build view definition, count them, print the first four, which are the four statements, and count how many mention waiting. Start a cluster of your own on port 5483 with autovacuum off and make a table of eighty thousand rows.
  2. Start a transaction in the background that inserts a row and then sleeps, so it holds its lock, and start a create index concurrently behind it. Wait until its phase is waiting for writers before build and read the table, the index, the command and the phase. Then read the locker counts, whether the locker is the holder, and the block and tuple counts. Terminate the holder, and when the build has finished read both indexes with their valid and ready flags and count the rows left in the progress view.
  3. In phases.txt, make a table of five thousand rows and a function that sleeps half a millisecond, and build an index on that function of a column so the build is slow enough to read. Wait until the phase is building index scanning table and read the table, the index, the command and the phase, then the block counts and the locker and partition counts. Print what the build said.
  4. Read the first five phases the btree access method reports through pg_indexam_progress_phasename, and the one line of the view definition that calls it. Then park a reindex index concurrently behind another holding transaction, read its command and phase and locker count, terminate the holder and print what the reindex said.
  5. In rewrite.txt, pull the names out of the cluster view definition, count them and list them. Cluster the small table in the background, wait until its phase is rebuilding index, and read the table and the command and the phase, then the heap counters. Print what it said. Then run a vacuum full the same way, waiting for the same phase under the other command name, and print what that said.
  6. In copy.txt, read the columns of the copy view, count the ones called phase, and print the six mappings in its definition. Write twenty thousand rows to a file, make a table with a trigger that sleeps a millisecond a row, and start a load. Read the table, the command, the type and whether the total is the size of the file, then the byte and row counters, then terminate it. Load it again with a where clause and read the two row counters. Drop the trigger and load from a program that prints a row a second, read the three zeros it reports three seconds in, and print what the copy said. Then copy four hundred thousand rows out to a file, catch the command, the type and the total while it runs, print what it said, remove the files and stop the cluster.
hints:
  - 'Park a concurrent build by starting a transaction in the background that inserts a row and then calls pg_sleep, so the build has a writer to wait for'
  - 'An ordinary build of an index on a function that sleeps is slow enough to read without any cost delay, because the function runs once per row'
  - 'A cluster and a vacuum full of a table with such an index spend all their time in the rebuilding index phase, which is the phase to wait for'
  - 'Terminate a holding transaction with pg_terminate_backend chosen by a like pattern on the query column of pg_stat_activity'
solution: |
  cd /home/learner/lab/pv2
  Q="psql -w -X -d learner"
  $Q -tAc "select pg_get_viewdef('pg_stat_progress_create_index'::regclass, true)" | grep "THEN '" | sed "s/.*THEN '//; s/'.*//" > known-ci.txt
  wc -l < known-ci.txt > build.txt
  head -4 known-ci.txt >> build.txt
  grep -c "waiting" known-ci.txt >> build.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5483 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/pv2 -c autovacuum=off" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/pv2 -p 5483 -d postgres"
  $P -q -c "create table big (id int primary key, note text)"
  $P -q -c "insert into big select g, 'row ' || g from generate_series(1, 80000) g"
  waitrow() { V=0; while [ $V -lt 400 ]; do C=$($P -tAc "select count(*) from $1" 2>/dev/null); [ "$C" = "1" ] && break; V=$((V+1)); sleep 0.1; done; echo "waitrow $V $C" >> waits.log; }
  $P -c "begin" -c "insert into big values (9999999, 'held')" -c "select pg_sleep(40)" > hold.log 2>&1 &
  sleep 1
  $P -c "create index concurrently big_note on big (note)" > cic.log 2>&1 &
  waitrow "pg_stat_progress_create_index where phase = 'waiting for writers before build'"
  $P -c "select relid::regclass as the_table, index_relid::regclass as the_index, command, phase from pg_stat_progress_create_index" >> build.txt
  $P -c "select lockers_total, lockers_done, current_locker_pid = (select pid from pg_stat_activity where query like 'select pg_sleep%') as it_is_the_holder, blocks_total, blocks_done, tuples_done from pg_stat_progress_create_index" >> build.txt
  $P -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like 'select pg_sleep%'" >> build.txt
  wait
  $P -c "select indexrelid::regclass as the_index, indisvalid, indisready from pg_index where indrelid = 'big'::regclass order by 1" >> build.txt
  $P -c "select count(*) as progress_rows_when_it_ended from pg_stat_progress_create_index" >> build.txt
  $P -q -c "create table small (id int primary key, note text)"
  $P -q -c "insert into small select g, 'row ' || g from generate_series(1, 5000) g"
  $P -q -c "create function slowf(t text) returns int language plpgsql immutable as 'begin perform pg_sleep(0.0005); return length(t); end'"
  $P -tAc "select count(*) || ' rows, and an index of a function that sleeps on every one of them' as a_build_slow_enough_to_read from small" > phases.txt
  $P -c "create index small_slow on small (slowf(note))" > ci2.log 2>&1 &
  waitrow "pg_stat_progress_create_index where phase = 'building index: scanning table' and blocks_total > 0"
  $P -c "select relid::regclass as the_table, index_relid::regclass as the_index, command, phase from pg_stat_progress_create_index" >> phases.txt
  $P -c "select blocks_total > 0 as it_knows_the_size, blocks_done <= blocks_total as not_past_the_end, lockers_total, partitions_total from pg_stat_progress_create_index" >> phases.txt
  wait
  cat ci2.log >> phases.txt
  $P -c "select n, pg_indexam_progress_phasename((select oid from pg_am where amname = 'btree'), n) as the_phase from generate_series(1, 5) n" >> phases.txt
  $Q -tAc "select pg_get_viewdef('pg_stat_progress_create_index'::regclass, true)" | grep "phasename" | sed "s/^ *//" >> phases.txt
  $P -c "begin" -c "insert into big values (9999998, 'held')" -c "select pg_sleep(40)" > hold2.log 2>&1 &
  sleep 1
  $P -c "reindex index concurrently big_note" > ri.log 2>&1 &
  waitrow "pg_stat_progress_create_index where phase = 'waiting for writers before build'"
  $P -c "select command, phase, lockers_total from pg_stat_progress_create_index" >> phases.txt
  $P -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like 'select pg_sleep%'" >> phases.txt
  wait
  cat ri.log >> phases.txt
  $Q -tAc "select pg_get_viewdef('pg_stat_progress_cluster'::regclass, true)" | grep "THEN '" | sed "s/.*THEN '//; s/'.*//" > known-cl.txt
  wc -l < known-cl.txt > rewrite.txt
  cat known-cl.txt >> rewrite.txt
  $P -c "cluster small using small_pkey" > cl.log 2>&1 &
  waitrow "pg_stat_progress_cluster where phase = 'rebuilding index' and heap_tuples_scanned > 0"
  $P -c "select relid::regclass as the_table, command, phase from pg_stat_progress_cluster" >> rewrite.txt
  $P -c "select heap_tuples_scanned > 0 as it_scanned_the_heap, heap_tuples_written = heap_tuples_scanned as it_wrote_them_all, heap_blks_scanned <= heap_blks_total as not_past_the_end from pg_stat_progress_cluster" >> rewrite.txt
  wait
  cat cl.log >> rewrite.txt
  $P -c "vacuum full small" > vf.log 2>&1 &
  waitrow "pg_stat_progress_cluster where command = 'VACUUM FULL' and phase = 'rebuilding index' and heap_tuples_scanned > 0"
  $P -c "select command, phase, heap_tuples_scanned > 0 as it_scanned_the_heap from pg_stat_progress_cluster" >> rewrite.txt
  wait
  cat vf.log >> rewrite.txt
  $P -q -c "drop table small"
  $P -q -c "drop function slowf"
  $P -tAc "select string_agg(attname, ' ' order by attnum) as the_columns_of_the_copy_view from pg_attribute where attrelid = 'pg_stat_progress_copy'::regclass and attnum > 0" > copy.txt
  $P -c "select count(*) as phase_columns from pg_attribute where attrelid = 'pg_stat_progress_copy'::regclass and attname = 'phase'" >> copy.txt
  $Q -tAc "select pg_get_viewdef('pg_stat_progress_copy'::regclass, true)" | grep "THEN '" | sed "s/^ *//" >> copy.txt
  $P -q -c "copy (select g, 'row ' || g from generate_series(1, 20000) g) to '/home/learner/lab/pv2/mini.csv' with (format csv)"
  $P -q -c "create table mini (id int, note text)"
  $P -q -c "create function slow() returns trigger language plpgsql as 'begin perform pg_sleep(0.001); return new; end'"
  $P -q -c "create trigger mini_slow before insert on mini for each row execute function slow()"
  $P -c "copy mini from '/home/learner/lab/pv2/mini.csv' with (format csv)" > cp1.log 2>&1 &
  waitrow "pg_stat_progress_copy where bytes_processed > 0 and tuples_processed > 0"
  $P -c "select relid::regclass as the_table, command, type, bytes_total = (pg_stat_file('/home/learner/lab/pv2/mini.csv')).size as bytes_total_is_the_file_size from pg_stat_progress_copy" >> copy.txt
  $P -c "select bytes_processed > 0 as it_has_read_some, bytes_processed <= bytes_total as not_past_the_end, tuples_processed > 0 as it_has_inserted_some, tuples_excluded, tuples_skipped from pg_stat_progress_copy" >> copy.txt
  $P -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like 'copy mini from%'" >> copy.txt
  wait
  $P -q -c "truncate mini"
  $P -c "copy mini from '/home/learner/lab/pv2/mini.csv' with (format csv) where (id % 2 = 0)" > cp2.log 2>&1 &
  waitrow "pg_stat_progress_copy where tuples_excluded > 0 and tuples_processed > 0"
  $P -c "select tuples_processed > 0 as it_has_inserted_some, tuples_excluded > 0 as the_where_clause_rejected_some, tuples_processed + tuples_excluded <= 20000 as never_more_than_the_file from pg_stat_progress_copy" >> copy.txt
  $P -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like 'copy mini from%'" >> copy.txt
  wait
  $P -q -c "drop trigger mini_slow on mini"
  $P -q -c "truncate mini"
  $P -c "copy mini from program 'for i in 1 2 3 4 5 6 7 8; do echo 7,a row; sleep 1; done' with (format csv)" > cp3.log 2>&1 &
  waitrow pg_stat_progress_copy
  sleep 3
  $P -c "select command, type, bytes_total as no_total_at_all, bytes_processed, tuples_processed from pg_stat_progress_copy" >> copy.txt
  wait
  cat cp3.log >> copy.txt
  $P -c "copy (select g, repeat('y', 200) from generate_series(1, 400000) g) to '/home/learner/lab/pv2/out.csv' with (format csv)" > cp4.log 2>&1 &
  V=0; while [ $V -lt 600 ]; do R=$($P -tAc "select command || ' ' || type || ' ' || bytes_total from pg_stat_progress_copy" 2>/dev/null); [ -n "$R" ] && echo "$R" >> copy.txt && break; V=$((V+1)); sleep 0.02; done
  wait
  cat cp4.log >> copy.txt
  rm -f out.csv mini.csv
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> copy.txt
checks:
  - name: "a concurrent build waiting for a writer"
    run: cd /home/learner/lab/pv2 && test -s build.txt && cat build.txt
    expect: |
      14
      CREATE INDEX
      CREATE INDEX CONCURRENTLY
      REINDEX
      REINDEX CONCURRENTLY
      5
       the_table | the_index |          command          |              phase               
      -----------+-----------+---------------------------+----------------------------------
       big       | big_note  | CREATE INDEX CONCURRENTLY | waiting for writers before build
      (1 row)

       lockers_total | lockers_done | it_is_the_holder | blocks_total | blocks_done | tuples_done 
      ---------------+--------------+------------------+--------------+-------------+-------------
                   1 |            0 | t                |            0 |           0 |           0
      (1 row)

      t
       the_index | indisvalid | indisready 
      -----------+------------+------------
       big_pkey  | t          | t
       big_note  | t          | t
      (2 rows)

       progress_rows_when_it_ended 
      -----------------------------
                                 0
      (1 row)
  - name: "a slow build, and a parked reindex"
    run: cd /home/learner/lab/pv2 && test -s phases.txt && cat phases.txt
    expect: |
      5000 rows, and an index of a function that sleeps on every one of them
       the_table | the_index |   command    |             phase              
      -----------+-----------+--------------+--------------------------------
       small     | -         | CREATE INDEX | building index: scanning table
      (1 row)

       it_knows_the_size | not_past_the_end | lockers_total | partitions_total 
      -------------------+------------------+---------------+------------------
       t                 | t                |             0 |                0
      (1 row)

      CREATE INDEX
       n |       the_phase        
      ---+------------------------
       1 | initializing
       2 | scanning table
       3 | sorting live tuples
       4 | sorting dead tuples
       5 | loading tuples in tree
      (5 rows)

      WHEN 2 THEN 'building index'::text || COALESCE(': '::text || pg_indexam_progress_phasename(s.param9::oid, s.param11), ''::text)
             command        |              phase               | lockers_total 
      ----------------------+----------------------------------+---------------
       REINDEX CONCURRENTLY | waiting for writers before build |             1
      (1 row)

      t
      REINDEX
  - name: "a cluster and a vacuum full through one view"
    run: cd /home/learner/lab/pv2 && test -s rewrite.txt && cat rewrite.txt
    expect: |
      10
      CLUSTER
      VACUUM FULL
      initializing
      seq scanning heap
      index scanning heap
      sorting tuples
      writing new heap
      swapping relation files
      rebuilding index
      performing final cleanup
       the_table | command |      phase       
      -----------+---------+------------------
       small     | CLUSTER | rebuilding index
      (1 row)

       it_scanned_the_heap | it_wrote_them_all | not_past_the_end 
      ---------------------+-------------------+------------------
       t                   | t                 | t
      (1 row)

      CLUSTER
         command   |      phase       | it_scanned_the_heap 
      -------------+------------------+---------------------
       VACUUM FULL | rebuilding index | t
      (1 row)

      VACUUM
  - name: "a copy, with and without a known total"
    run: cd /home/learner/lab/pv2 && test -s copy.txt && cat copy.txt
    expect: |
      pid datid datname relid command type bytes_processed bytes_total tuples_processed tuples_excluded tuples_skipped
       phase_columns 
      ---------------
                   0
      (1 row)

      WHEN 1 THEN 'COPY FROM'::text
      WHEN 2 THEN 'COPY TO'::text
      WHEN 1 THEN 'FILE'::text
      WHEN 2 THEN 'PROGRAM'::text
      WHEN 3 THEN 'PIPE'::text
      WHEN 4 THEN 'CALLBACK'::text
       the_table |  command  | type | bytes_total_is_the_file_size 
      -----------+-----------+------+------------------------------
       mini      | COPY FROM | FILE | t
      (1 row)

       it_has_read_some | not_past_the_end | it_has_inserted_some | tuples_excluded | tuples_skipped 
      ------------------+------------------+----------------------+-----------------+----------------
       t                | t                | t                    |               0 |              0
      (1 row)

      t
       it_has_inserted_some | the_where_clause_rejected_some | never_more_than_the_file 
      ----------------------+--------------------------------+--------------------------
       t                    | t                              | t
      (1 row)

      t
        command  |  type   | no_total_at_all | bytes_processed | tuples_processed 
      -----------+---------+-----------------+-----------------+------------------
       COPY FROM | PROGRAM |               0 |               0 |                0
      (1 row)

      COPY 8
      COPY TO FILE 0
      COPY 400000
      1
```

```task
id: p-progress-engines
title: "A base backup, what is left, and the other engines"
folder: /home/learner/lab/pv3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pv3
  cd /home/learner/lab/pv3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf /home/learner/lab/pv3/pgd /home/learner/lab/pv3/bk
  rm -f backup.txt ended.txt mysql.txt sqlite.txt known-bb.txt bb-phases.txt known-vac.txt vac-phases.txt waits.log
  mysql learner -e "drop table if exists pv3_t" > /dev/null 2>&1
  rm -f /home/learner/pv3.db
  echo "a folder for a base backup and the other two engines"
goal: |
  1. In backup.txt, read the columns of the base backup view, then pull its phase names out of the view definition, count them and list them.
  2. Start a cluster of your own on port 5484 with autovacuum off and take a base backup of it into a folder, rate limited to two megabytes a second with a fast checkpoint, sampling the view until it is empty. Count the readings outside the extracted names, say at least one was recorded, then read the version file out of the copy, say that it has a backup label, and remove it.
  3. In ended.txt, make a table of eighty thousand rows and delete every third one, extract the vacuum phase names and count them, then run a slow vacuum in the background and sample the view until it is empty. Count the readings outside the names and say at least one was recorded.
  4. When it has finished, count the rows left in the view, read the table's cumulative vacuum statistics, count the functions in the server whose name mentions both progress and reset, and count the columns called stats_reset across all six progress views. Stop the cluster and count the line that says so.
  5. In mysql.txt, read whether the performance schema is on, count the tables in it whose name mentions a stage, read the two columns of the current stage table whose names begin with WORK, and count the stage instruments and the stages running. Count the columns of the process list, then start a statement that sleeps for five seconds in the background and read its command, state and statement text out of the process list.
  6. In sqlite.txt, count the functions and the pragmas whose name mentions progress in a file of your own with a thousand rows, print the first five lines of the help for the progress dot command, run a count with a large progress count, then run a recursive query with a small one and a limit of two to see the interrupt and the line after it, check the integrity of the file and remove it.
hints:
  - 'The rate limit is what makes a base backup watchable: without it the copy of a small cluster is over before the first poll'
  - 'A fast checkpoint keeps the first phase short, so the sampler reaches the streaming phase'
  - 'The MySQL process list is a view in information_schema, and the row for another session is found with a like pattern on its info column'
  - 'The progress dot command takes a limit and a quiet flag, and hitting the limit interrupts the statement rather than finishing it'
solution: |
  cd /home/learner/lab/pv3
  Q="psql -w -X -d learner"
  $Q -tAc "select string_agg(attname, ' ' order by attnum) as the_columns_of_the_backup_view from pg_attribute where attrelid = 'pg_stat_progress_basebackup'::regclass and attnum > 0" > backup.txt
  $Q -tAc "select pg_get_viewdef('pg_stat_progress_basebackup'::regclass, true)" | grep "THEN '" | sed "s/.*THEN '//; s/'.*//" > known-bb.txt
  wc -l < known-bb.txt >> backup.txt
  cat known-bb.txt >> backup.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D pgd -l lab.log -o "-p 5484 -c log_line_prefix= -c unix_socket_directories=/home/learner/lab/pv3 -c autovacuum=off" start > start.log 2>&1
  P="psql -w -X -h /home/learner/lab/pv3 -p 5484 -d postgres"
  phases() { : > $2; V=0; while [ $V -lt 300 ]; do R=$($P -tAc "select $3 from $1" 2>/dev/null); [ -n "$R" ] && echo "$R" >> $2; C=$($P -tAc "select count(*) from $1" 2>/dev/null); [ "$C" = "0" ] && [ -s $2 ] && break; V=$((V+1)); sleep 0.1; done; echo "phases $V" >> waits.log; }
  pg_basebackup -h /home/learner/lab/pv3 -p 5484 -U learner -D bk -X none --max-rate=2048 --checkpoint=fast > bb.log 2>&1 &
  phases pg_stat_progress_basebackup bb-phases.txt phase
  sort -u bb-phases.txt | grep -c -v -F -f known-bb.txt >> backup.txt
  test -s bb-phases.txt && echo "at least one phase was recorded" >> backup.txt
  wait
  cat bk/PG_VERSION >> backup.txt
  test -f bk/backup_label && echo "with a backup label in it" >> backup.txt
  rm -rf bk
  $P -q -c "create table big (id int primary key, note text)"
  $P -q -c "insert into big select g, repeat('x', 180) from generate_series(1, 80000) g"
  $P -q -c "delete from big where id % 3 = 0"
  $Q -tAc "select pg_get_viewdef('pg_stat_progress_vacuum'::regclass, true)" | grep "THEN '" | sed "s/.*THEN '//; s/'.*//" > known-vac.txt
  wc -l < known-vac.txt > ended.txt
  PGOPTIONS='-c vacuum_cost_delay=20ms -c vacuum_cost_limit=40' $P -c "vacuum (parallel 0) big" > vac.log 2>&1 &
  phases pg_stat_progress_vacuum vac-phases.txt phase
  sort -u vac-phases.txt | grep -c -v -F -f known-vac.txt >> ended.txt
  test -s vac-phases.txt && echo "at least one phase was recorded" >> ended.txt
  wait
  $P -c "select count(*) as progress_rows_when_it_ended from pg_stat_progress_vacuum" >> ended.txt
  $P -c "select last_vacuum is not null as there_is_a_timestamp, vacuum_count, n_dead_tup from pg_stat_all_tables where relname = 'big'" >> ended.txt
  $P -c "select count(*) as functions_that_reset_one from pg_proc where proname like '%progress%' and proname like '%reset%'" >> ended.txt
  $P -c "select count(*) as columns_called_stats_reset from pg_attribute where attrelid in ('pg_stat_progress_vacuum'::regclass, 'pg_stat_progress_analyze'::regclass, 'pg_stat_progress_cluster'::regclass, 'pg_stat_progress_create_index'::regclass, 'pg_stat_progress_basebackup'::regclass, 'pg_stat_progress_copy'::regclass) and attname = 'stats_reset'" >> ended.txt
  pg_ctl -D pgd -m fast stop > stop.log 2>&1
  grep -c "server stopped" stop.log >> ended.txt
  mysql learner -e "show variables like 'performance_schema'" > mysql.txt
  mysql learner -e "select count(*) as tables_named_stage from information_schema.tables where table_schema = 'performance_schema' and table_name like '%stage%'" >> mysql.txt
  mysql learner -e "select column_name, data_type from information_schema.columns where table_schema = 'performance_schema' and table_name = 'events_stages_current' and column_name like 'WORK%' order by 1" >> mysql.txt
  mysql learner -e "select (select count(*) from performance_schema.setup_instruments where name like 'stage/%') as stage_instruments, (select count(*) from performance_schema.events_stages_current) as stages_running" >> mysql.txt
  mysql learner -e "select count(*) as columns_in_processlist from information_schema.columns where table_schema = 'information_schema' and table_name = 'PROCESSLIST'" >> mysql.txt
  mysql learner -e "select sleep(5)" > /dev/null 2>&1 &
  sleep 1
  mysql learner -e "select command, state, info from information_schema.processlist where info like 'select sleep%'" >> mysql.txt
  wait
  sqlite3 /home/learner/pv3.db "create table t (id integer primary key, note text)"
  sqlite3 /home/learner/pv3.db "insert into t select value, 'row ' || value from generate_series(1, 1000)"
  sqlite3 /home/learner/pv3.db "select (select count(*) from pragma_function_list where name like '%progress%') as functions, (select count(*) from pragma_pragma_list where name like '%progress%') as pragmas" > sqlite.txt
  sqlite3 /home/learner/pv3.db ".help progress" 2>&1 | head -5 >> sqlite.txt
  sqlite3 /home/learner/pv3.db ".progress 100000" "select count(*) from t" >> sqlite.txt 2>&1
  sqlite3 /home/learner/pv3.db ".progress 1000 --limit 2 --quiet" "with recursive c(n) as (select 1 union all select n+1 from c where n < 500000) select count(*) from c" >> sqlite.txt 2>&1
  sqlite3 /home/learner/pv3.db "pragma integrity_check" >> sqlite.txt
  rm -f /home/learner/pv3.db
  echo "the file removed" >> sqlite.txt
checks:
  - name: "a base backup reporting its phases"
    run: cd /home/learner/lab/pv3 && test -s backup.txt && cat backup.txt
    expect: |
      pid phase backup_total backup_streamed tablespaces_total tablespaces_streamed
      6
      initializing
      waiting for checkpoint to finish
      estimating backup size
      streaming database files
      waiting for wal archiving to finish
      transferring wal files
      0
      at least one phase was recorded
      18
      with a backup label in it
  - name: "what is left when the command ends"
    run: cd /home/learner/lab/pv3 && test -s ended.txt && cat ended.txt
    expect: |
      7
      0
      at least one phase was recorded
       progress_rows_when_it_ended 
      -----------------------------
                                 0
      (1 row)

       there_is_a_timestamp | vacuum_count | n_dead_tup 
      ----------------------+--------------+------------
       t                    |            1 |          0
      (1 row)

       functions_that_reset_one 
      --------------------------
                              0
      (1 row)

       columns_called_stats_reset 
      ----------------------------
                                0
      (1 row)

      1
  - name: "the instrumentation MySQL keeps switched off"
    run: cd /home/learner/lab/pv3 && test -s mysql.txt && cat mysql.txt
    expect: |
      Variable_name	Value
      performance_schema	OFF
      tables_named_stage
      8
      COLUMN_NAME	DATA_TYPE
      WORK_COMPLETED	bigint
      WORK_ESTIMATED	bigint
      stage_instruments	stages_running
      0	0
      columns_in_processlist
      8
      command	state	info
      Query	User sleep	select sleep(5)
  - name: "the callback SQLite offers instead"
    run: cd /home/learner/lab/pv3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      0|0
      .progress N              Invoke progress handler after every N opcodes
         --limit N                 Interrupt after N progress callbacks
         --once                    Do no more than one progress interrupt
         --quiet|-q                No output except at interrupts
         --reset                   Reset the count for each input and interrupt
      1000
      Error: stepping, interrupted (9)
      Progress limit reached (2)
      ok
      the file removed
```
