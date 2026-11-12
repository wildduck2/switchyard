---
id: checkpoints-and-the-writer
title: "Checkpoints and the writer"
summary: "What a checkpoint is for, the two reasons one happens, how to read what it wrote out of the statistics and the log, and the trade-off between a long interval and a short recovery."
minutes: 55
objectives:
  - "Explain what a checkpoint writes and what the control file remembers afterwards."
  - "Tell a timed checkpoint from a requested one, in the counters and in the log."
  - "Measure how much work a crash would have to replay, and watch a crash replay it."
  - "Say what full_page_writes costs and when it costs it."
  - "Separate the checkpointer's job from the background writer's, and read both from pg_stat_io."
---

A committed transaction is safe because its record reached the write ahead log, not because its data pages reached the table. Those pages are still in the buffer cache, dirty, and they may stay there for a long time. Something has to write them out eventually, and the longer it waits the more of the log a crash would have to replay.

That is the whole subject of this lesson. A checkpoint is the point in the log the server can start replaying from, and making one means writing out every dirty page older than that point and then recording where it is. Everything else, the interval, the target, the warning, the background writer, is about when that work happens and how evenly it is spread.

Two processes do it. The checkpointer makes checkpoints. The background writer writes a few dirty pages continuously so that an ordinary query looking for a free buffer usually finds one. They are separate processes with separate settings and separate counters, and the usual confusion is to attribute one's work to the other.

The sizing advice, the how long should the interval be question, belongs to [[configuration]]. What the log records and how replay uses it belongs to [[durability-and-recovery]]. The buffer cache itself was the first half of the memory lesson. Here we will make checkpoints happen on purpose, for both reasons, and read what each one did.

The work happens on a cluster of our own in `/home/learner/lab/cp-lab`, started on port 5520, with a table of two hundred thousand rows in it and the compiled in defaults everywhere else.

```console runnable
$ cd /home/learner/lab/cp-lab
```

```console runnable
$ export PGHOST=/home/learner/lab/cp-lab PGPORT=5520 PGDATABASE=postgres
```

## Thirteen settings and two processes

Everything in this lesson is one of thirteen parameters.

```console runnable
$ psql -c "select count(*) from pg_settings where name like 'checkpoint%' or name like 'bgwriter%' or name in ('max_wal_size', 'min_wal_size', 'full_page_writes', 'wal_buffers', 'log_checkpoints')"
 count 
-------
    13
(1 row)
```

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name like 'checkpoint%' or name like 'bgwriter%' or name in ('max_wal_size', 'min_wal_size', 'full_page_writes', 'wal_buffers', 'log_checkpoints') order by name"
             name             | setting | unit |  context   
------------------------------+---------+------+------------
 bgwriter_delay               | 200     | ms   | sighup
 bgwriter_flush_after         | 64      | 8kB  | sighup
 bgwriter_lru_maxpages        | 100     |      | sighup
 bgwriter_lru_multiplier      | 2       |      | sighup
 checkpoint_completion_target | 0.9     |      | sighup
 checkpoint_flush_after       | 32      | 8kB  | sighup
 checkpoint_timeout           | 300     | s    | sighup
 checkpoint_warning           | 30      | s    | sighup
 full_page_writes             | on      |      | sighup
 log_checkpoints              | on      |      | sighup
 max_wal_size                 | 1024    | MB   | sighup
 min_wal_size                 | 80      | MB   | sighup
 wal_buffers                  | 512     | 8kB  | postmaster
(13 rows)
```

Four of them belong to the background writer and four to the checkpointer. Two are the size of the log the checkpointer watches. The remaining three are worth naming now: `log_checkpoints` is why there is anything in the log to read, `full_page_writes` is the setting that makes the first write to a page after a checkpoint more expensive than the ones after it, and `wal_buffers` is the only one of the thirteen that cannot be changed by a reload, because it belongs to the walwriter rather than to either of our two processes.

The two numbers that decide when a checkpoint happens are `checkpoint_timeout`, five minutes, and `max_wal_size`, one gigabyte. Whichever comes first wins. `checkpoint_completion_target` then says how much of the interval the writing is allowed to take.

```console runnable
$ psql -c "select (select setting::int from pg_settings where name = 'checkpoint_timeout') as timeout_seconds, (select setting::float from pg_settings where name = 'checkpoint_completion_target') as target, (select setting::int from pg_settings where name = 'checkpoint_timeout') * (select setting::float from pg_settings where name = 'checkpoint_completion_target') as aim_to_finish_within"
 timeout_seconds | target | aim_to_finish_within 
-----------------+--------+----------------------
             300 |    0.9 |                  270
(1 row)
```

Two hundred and seventy seconds of the three hundred. That is not a guess at the duration, it is a throttle: the checkpointer paces itself so that the writing finishes at ninety per cent of the way to the next checkpoint, rather than writing everything as fast as the disk will take it and leaving every other query waiting behind it. The default was 0.5 until version fourteen and 0.9 since, which is one of the few tuning changes the project made on everybody's behalf.

The flush settings are the other half of that politeness, and they are counted in blocks rather than bytes.

```console runnable
$ psql -c "show checkpoint_flush_after" -c "show bgwriter_flush_after" -c "show wal_buffers"
 checkpoint_flush_after 
------------------------
 256kB
(1 row)

 bgwriter_flush_after 
----------------------
 512kB
(1 row)

 wal_buffers 
-------------
 4MB
(1 row)
```

Two hundred and fifty six kilobytes for the checkpointer and five hundred and twelve for the background writer. After writing that much, the process asks the operating system to start flushing it, so that the final fsync at the end of the checkpoint does not find half a gigabyte of dirty kernel pages waiting for it. `wal_buffers` is five hundred and twelve blocks, four megabytes, derived from `shared_buffers` at startup.

Both processes exist from the moment the postmaster starts, and the postmaster's children are the easiest way to see them.

```console runnable
$ pgrep -P $(head -1 dd/postmaster.pid) -a | sed 's/^[0-9]* //' | sort
postgres: autovacuum launcher 
postgres: background writer 
postgres: checkpointer 
postgres: io worker 0
postgres: io worker 1
postgres: io worker 2
postgres: logical replication launcher 
postgres: walwriter 
```

Eight children, with the background writer and the checkpointer second and third once the list is sorted. Neither is a backend, neither handles a connection, and both of them sleep most of the time.

```console runnable
$ psql -c "select backend_type, wait_event_type from pg_stat_activity where backend_type in ('checkpointer', 'background writer') order by 1"
   backend_type    | wait_event_type 
-------------------+-----------------
 background writer | Activity
 checkpointer      | Activity
(2 rows)
```

Waiting on `Activity` is what an auxiliary process reports when it is idle between rounds. That is the normal state for both of them, and a monitoring query that treats a sleeping checkpointer as a problem has misread it.

## What the counters say

There is one view per process. The checkpointer's is `pg_stat_checkpointer`, and it is new in version seventeen: before that these columns were inside `pg_stat_bgwriter`, mixed in with the background writer's own, which is exactly why they were so often misattributed.

```console runnable
$ psql -c "\d pg_stat_checkpointer"
                     View "pg_catalog.pg_stat_checkpointer"
       Column        |           Type           | Collation | Nullable | Default 
---------------------+--------------------------+-----------+----------+---------
 num_timed           | bigint                   |           |          | 
 num_requested       | bigint                   |           |          | 
 num_done            | bigint                   |           |          | 
 restartpoints_timed | bigint                   |           |          | 
 restartpoints_req   | bigint                   |           |          | 
 restartpoints_done  | bigint                   |           |          | 
 write_time          | double precision         |           |          | 
 sync_time           | double precision         |           |          | 
 buffers_written     | bigint                   |           |          | 
 slru_written        | bigint                   |           |          | 
 stats_reset         | timestamp with time zone |           |          | 
```

Three counters for checkpoints, three for restartpoints, which are what a checkpoint is called on a standby, two timers, two counts of buffers and a reset timestamp. On a cluster nobody has written to, all of it is zero.

```console runnable
$ psql -c "select num_timed, num_requested, num_done, buffers_written, slru_written from pg_stat_checkpointer"
 num_timed | num_requested | num_done | buffers_written | slru_written 
-----------+---------------+----------+-----------------+--------------
         0 |             0 |        0 |               0 |            0
(1 row)
```

Now a checkpoint on purpose. The `checkpoint` command asks for one and waits for it to finish, which is why the log line says `immediate force wait`: immediate because it is not to be spread over the interval, force because it is to happen even if nothing has changed, and wait because the command does not return until it is done.

```console runnable
$ N=$(wc -l < cp.log); psql -q -c "checkpoint"; until [ "$(wc -l < cp.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //; s/[0-9]+\.[0-9]+ s/<n> s/g; s/[0-9A-F]+\/[0-9A-F]+/<lsn>/g'
LOG:  checkpoint starting: immediate force wait
LOG:  checkpoint complete: wrote 1953 buffers (11.9%), wrote 3 SLRU buffers; 0 WAL file(s) added, 0 removed, 1 recycled; write=<n> s, sync=<n> s, total=<n> s; sync files=51, longest=<n> s, average=<n> s; distance=22490 kB, estimate=22490 kB; lsn=<lsn>, redo lsn=<lsn>
```

The times and the log positions are different every run, so they are masked here. Everything else in that second line is worth reading field by field. It wrote one thousand nine hundred and fifty three buffers, which was eleven point nine per cent of the cache, and three SLRU buffers, which are the commit status and multixact pages from the directories the data directory lesson walked through. It added no write ahead log segment and removed none, and recycled one, which means a segment that was no longer needed was renamed to be the next one rather than deleted and recreated. It flushed fifty one files. And the distance from the previous checkpoint was twenty two megabytes, with the server's estimate of the next one the same, because there is nothing yet to average.

The counters now say what happened.

```console runnable
$ psql -c "select num_timed, num_requested, num_done, buffers_written, slru_written from pg_stat_checkpointer"
 num_timed | num_requested | num_done | buffers_written | slru_written 
-----------+---------------+----------+-----------------+--------------
         0 |             1 |        1 |            1953 |            3
(1 row)
```

One requested, one done, none timed, and the buffer count matches the log line exactly. `slru_written` is the three. That pair of numbers, requested against timed, is the single most useful thing in the view: a server whose checkpoints are nearly all timed is writing at a pace it chose, and a server whose checkpoints are nearly all requested is being driven by its own write volume.

The other place the work shows up is `pg_stat_io`, which splits every read and write in the server by who did it and why.

```console runnable
$ psql -c "select count(*) from pg_stat_io"
 count 
-------
    79
(1 row)
```

```console runnable
$ psql -c "select backend_type, object, context, writes, fsyncs from pg_stat_io where backend_type in ('checkpointer', 'background writer') and writes > 0 order by 1, 2, 3"
 backend_type |  object  | context | writes | fsyncs 
--------------+----------+---------+--------+--------
 checkpointer | relation | normal  |   1953 |     49
 checkpointer | wal      | normal  |      1 |      1
(2 rows)
```

Seventy nine rows of which two have anything in them. The checkpointer wrote one thousand nine hundred and fifty three relation blocks, the same number the log line reported, and called fsync forty nine times, and it wrote one block of write ahead log, which is the checkpoint record itself. This is the view to reach for when the question is who is doing the writing on this server, because it answers for every process type at once rather than one view per process.

## The one number the server has to remember

A checkpoint is useless unless the server can find it again after a crash, and the place it writes it down is the control file in the data directory, the one the data directory lesson opened with a program rather than a query. There is a function that reads the checkpoint part of it.

```console runnable
$ psql -c "select unnest(proargnames) as field from pg_proc where proname = 'pg_control_checkpoint'"
        field         
----------------------
 checkpoint_lsn
 redo_lsn
 redo_wal_file
 timeline_id
 prev_timeline_id
 full_page_writes
 next_xid
 next_oid
 next_multixact_id
 next_multi_offset
 oldest_xid
 oldest_xid_dbid
 oldest_active_xid
 oldest_multi_xid
 oldest_multi_dbid
 oldest_commit_ts_xid
 newest_commit_ts_xid
 checkpoint_time
(18 rows)
```

Eighteen fields, and the first two are the subject of this lesson. `checkpoint_lsn` is where the checkpoint record itself is in the log. `redo_lsn` is where replay has to start from, which is not the same place: it is where the log was when the checkpoint began, because any change written while the checkpoint was running has to be replayed too. Everything from `next_xid` down is transaction bookkeeping that belongs to [[transaction-internals]].

```console runnable
$ psql -c "select checkpoint_lsn = redo_lsn as positions_equal, timeline_id, prev_timeline_id, full_page_writes from pg_control_checkpoint()"
 positions_equal | timeline_id | prev_timeline_id | full_page_writes 
-----------------+-------------+------------------+------------------
 f               |           1 |                1 | t
(1 row)
```

The two positions are not equal, and for an online checkpoint they never are: the checkpointer notes the redo position when it starts and writes the checkpoint record when it finishes, and everything the server did in between is in the log between them. They are equal only for a checkpoint taken with nothing else running, which means a clean shutdown or the end of recovery. The timeline is one and has always been one, because this cluster has never been restored from a backup. And `full_page_writes` here is not the setting but what the setting was when that checkpoint was taken, which matters later.

The useful question is not where the redo point is but how far behind it the server has got, and that is one subtraction.

```console runnable
$ psql -c "select pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), redo_lsn)) as to_replay from pg_control_checkpoint()"
 to_replay 
-----------
 208 bytes
(1 row)
```

Two hundred and eight bytes. That is the whole of what a crash would have to replay right now, which is the checkpoint record and nothing else. Now some work.

```console runnable
$ psql -q -c "insert into big select g, md5(g::text) from generate_series(1, 100000) g"
```

```console runnable
$ psql -c "select checkpoint_lsn = redo_lsn as positions_equal, pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), redo_lsn)) as to_replay from pg_control_checkpoint()"
 positions_equal | to_replay 
-----------------+-----------
 f               | 9440 kB
(1 row)
```

Nine and a half megabytes to replay. That number is the real meaning of `max_wal_size` and `checkpoint_timeout`: between them they decide how big it is allowed to get, and therefore how long starting up after a power cut takes. Watching this one expression is a better alarm than almost anything else in this lesson, because it is the thing that actually hurts.

A checkpoint takes it back to nothing.

```console runnable
$ N=$(wc -l < cp.log); psql -q -c "checkpoint"; until [ "$(wc -l < cp.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //; s/[0-9]+\.[0-9]+ s/<n> s/g; s/[0-9A-F]+\/[0-9A-F]+/<lsn>/g'
LOG:  checkpoint starting: immediate force wait
LOG:  checkpoint complete: wrote 838 buffers (5.1%), wrote 1 SLRU buffers; 0 WAL file(s) added, 0 removed, 1 recycled; write=<n> s, sync=<n> s, total=<n> s; sync files=4, longest=<n> s, average=<n> s; distance=9440 kB, estimate=21185 kB; lsn=<lsn>, redo lsn=<lsn>
```

Second checkpoint, and now the two distance fields differ. The distance is nine thousand four hundred and forty kilobytes, which is exactly the number the subtraction gave before it ran. The estimate is twenty one thousand one hundred and eighty five, because the server keeps a moving average of recent distances and uses it to decide how many log segments to keep preallocated rather than delete. A distance well under the estimate pulls the estimate down slowly, which is why a quiet hour does not immediately throw away the segments a busy hour will need.

```console runnable
$ psql -c "select num_timed, num_requested, num_done, buffers_written from pg_stat_checkpointer"
 num_timed | num_requested | num_done | buffers_written 
-----------+---------------+----------+-----------------
         0 |             2 |        2 |            2791
(1 row)
```

## Timed, or requested

Everything so far was requested, because the `checkpoint` command asks for one. The other reason is the clock, and thirty seconds is the smallest interval the server will accept.

```console runnable
$ psql -q -c "alter system set checkpoint_timeout = '30s'"
```

```console runnable
$ N=$(wc -l < cp.log); pg_ctl -D dd reload; until [ "$(wc -l < cp.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "checkpoint_timeout" changed to "30s"
```

Something has to have been written, or the checkpointer skips the timed checkpoint rather than writing an identical one, so one row of ten is enough to make it fire.

```console runnable
$ N=$(wc -l < cp.log); psql -q -c "insert into big select g, md5(g::text) from generate_series(1, 10) g"; until grep -q "checkpoint starting: time" cp.log; do sleep 1; done; sleep 0.5; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //; s/[0-9]+\.[0-9]+ s/<n> s/g; s/[0-9A-F]+\/[0-9A-F]+/<lsn>/g'
LOG:  checkpoint starting: time
LOG:  checkpoint complete: wrote 1 buffers (0.0%), wrote 1 SLRU buffers; 0 WAL file(s) added, 0 removed, 0 recycled; write=<n> s, sync=<n> s, total=<n> s; sync files=2, longest=<n> s, average=<n> s; distance=1 kB, estimate=19067 kB; lsn=<lsn>, redo lsn=<lsn>
```

`checkpoint starting: time` rather than `immediate force wait`, and this is what the overwhelming majority of checkpoints on a healthy server look like: one buffer, one SLRU buffer, one kilobyte of distance. The estimate has come down from twenty one thousand to nineteen thousand because of it.

```console runnable
$ psql -c "select num_timed, num_requested, num_done from pg_stat_checkpointer"
 num_timed | num_requested | num_done 
-----------+---------------+----------
         1 |             2 |        3
(1 row)
```

One timed, two requested, three done. The pair is the diagnosis: on a server where the great majority are requested rather than timed, `max_wal_size` is too small for the write volume, and the fix is to raise it rather than to lengthen the interval.

An hour is not a setting anybody should use, but for the rest of this lesson it keeps the clock out of the way.

```console runnable
$ psql -q -c "alter system set checkpoint_timeout = '1h'"
```

```console runnable
$ N=$(wc -l < cp.log); pg_ctl -D dd reload; until [ "$(wc -l < cp.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "checkpoint_timeout" changed to "1h"
```

The counters can be put back to zero without restarting anything, which is how you measure a window rather than the whole uptime of the server.

```console runnable
$ psql -c "select pg_stat_reset_shared('checkpointer')"
 pg_stat_reset_shared 
----------------------
 
(1 row)
```

```console runnable
$ psql -c "select num_timed, num_requested, num_done, buffers_written from pg_stat_checkpointer"
 num_timed | num_requested | num_done | buffers_written 
-----------+---------------+----------+-----------------
         0 |             0 |        0 |               0
(1 row)
```

The argument names one of the server's shared statistics targets, and the checkpointer is one of them, so a window can be measured without disturbing anything else.

## The other reason, and the warning that comes with it

`max_wal_size` is not a limit on the size of the log directory. It is the amount of new log the server is prepared to accumulate before it decides a checkpoint is overdue.

```console runnable
$ psql -c "show max_wal_size" -c "show min_wal_size" -c "show checkpoint_warning"
 max_wal_size 
--------------
 1GB
(1 row)

 min_wal_size 
--------------
 80MB
(1 row)

 checkpoint_warning 
--------------------
 30s
(1 row)
```

One gigabyte before a checkpoint is requested, eighty megabytes kept preallocated at the quiet end, and a warning if two requested checkpoints land less than thirty seconds apart.

```console runnable
$ psql -c "select count(*) as segments, pg_size_pretty(sum(size)) as total from pg_ls_waldir()"
 segments | total 
----------+-------
        2 | 32 MB
(1 row)
```

Two segments and thirty two megabytes, which is nowhere near either number, because this cluster has done almost no work. Now make the limit small enough to be hit.

```console runnable
$ psql -q -c "alter system set max_wal_size = '48MB'"
```

```console runnable
$ N=$(wc -l < cp.log); pg_ctl -D dd reload; until [ "$(wc -l < cp.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "max_wal_size" changed to "48MB"
```

```console runnable
$ psql -c "show max_wal_size"
 max_wal_size 
--------------
 48MB
(1 row)
```

Forty eight megabytes is three segments. Six hundred thousand rows is a great deal more than that, so the next insert will fill it several times over.

```console runnable
$ N=$(wc -l < cp.log); psql -q -c "insert into big select g, md5(g::text) from generate_series(1, 600000) g"; sleep 1
```

```console runnable
$ tail -n +$((N + 1)) cp.log | grep -m1 -A1 "occurring too frequently" | sed -E 's/^[^]]+\] //; s/\([0-9]+ seconds? apart\)/(<n> seconds apart)/'
LOG:  checkpoints are occurring too frequently (<n> seconds apart)
HINT:  Consider increasing the configuration parameter "max_wal_size".
```

This is the message the setting exists to produce, and the number in it is how far apart the last two requested checkpoints were. The hint says what to do and it is right: the server is checkpointing because of volume, and the way to make it stop is to allow more volume, not to write less. The interval between them here was a second or two, because a six hundred thousand row insert writes a hundred megabytes in a hurry.

```console runnable
$ tail -n +$((N + 1)) cp.log | grep -m1 "checkpoint starting: wal" | sed -E 's/^[^]]+\] //'
LOG:  checkpoint starting: wal
```

`checkpoint starting: wal` is the third of the three reasons a line like this appears, after `time` and `immediate force wait`. Nobody asked for this one and the clock did not ask for it either.

```console runnable
$ psql -c "select num_timed, num_requested > 1 as more_than_one_requested, buffers_written > 0 as wrote_buffers from pg_stat_checkpointer"
 num_timed | more_than_one_requested | wrote_buffers 
-----------+-------------------------+---------------
         0 | t                       | t
(1 row)
```

```console runnable
$ psql -c "select count(*) <= 4 as a_handful_of_segments, sum(size) < 64 * 1024 * 1024 as still_near_the_limit from pg_ls_waldir()"
 a_handful_of_segments | still_near_the_limit 
-----------------------+----------------------
 t                     | t
(1 row)
```

More than one requested checkpoint, and the log directory stayed within shouting distance of the limit, which is the other half of what `max_wal_size` does: the checkpointer recycles segments behind the redo point as fast as it moves it. The reason a full log directory is almost never caused by `max_wal_size` is that the setting is a trigger rather than a cap, and the things that genuinely fill `pg_wal` are a replication slot nobody reads and an archive command that fails, both of which hold segments the checkpointer would otherwise have recycled.

```console runnable
$ psql -q -c "alter system reset max_wal_size"
```

```console runnable
$ N=$(wc -l < cp.log); pg_ctl -D dd reload; until [ "$(wc -l < cp.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "max_wal_size" changed to "1GB"
```

## Why the first write after a checkpoint is the expensive one

A torn page is what you get if the operating system writes half of an eight kilobyte page and then the power goes. Replay cannot fix such a page, because replay applies changes to a page it assumes was whole. PostgreSQL's answer is to write a copy of the entire page into the log the first time that page is touched after a checkpoint, so that replay can put the whole page back before applying anything to it.

That is `full_page_writes`, and the cost of it is not spread evenly. It is paid at the start of each checkpoint cycle.

```console runnable
$ psql -c "show full_page_writes" -c "select full_page_writes from pg_control_checkpoint()"
 full_page_writes 
------------------
 on
(1 row)

 full_page_writes 
------------------
 t
(1 row)
```

The setting is on and the last checkpoint was taken with it on. The table for this experiment is twenty thousand rows with a fill factor of a hundred, so every update has to write new row versions somewhere.

```console runnable
$ psql -q -c "checkpoint"
```

```console runnable
$ psql -q -c "create temp table w as select pg_current_wal_lsn() as lsn" -c "update pg100 set b = b" -c "select round((pg_current_wal_lsn() - (select lsn from w)) / 1024.0 / 1024, 1) || ' MB' as wal_written"
 wal_written 
-------------
 6.5 MB
(1 row)
```

```console runnable
$ psql -q -c "create temp table w as select pg_current_wal_lsn() as lsn" -c "update pg100 set b = b" -c "select round((pg_current_wal_lsn() - (select lsn from w)) / 1024.0 / 1024, 1) || ' MB' as wal_written"
 wal_written 
-------------
 4.6 MB
(1 row)
```

Six and a half megabytes of log for the first update after the checkpoint, and four point six for the same update immediately afterwards. The two megabyte difference is full page images of the heap and index pages the first update touched for the first time since that checkpoint. The second update touched pages whose log position was already past the redo point, so it wrote only the row changes.

The numbers are rounded to a tenth of a megabyte on purpose. The exact byte count moves by a kilobyte or so between runs, because other things in the cluster are writing log as well, and nothing in the lesson depends on the last digit.

Scale that up and it is the thing people describe as the server stuttering every five minutes. It is not the checkpoint writing, it is the transactions after it paying for their first touch of every page.

The setting is reloadable, and turning it off is supported, but only on storage that cannot tear a page.

```console runnable
$ psql -q -c "alter system set full_page_writes = off"
```

```console runnable
$ N=$(wc -l < cp.log); pg_ctl -D dd reload; until [ "$(wc -l < cp.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "full_page_writes" changed to "off"
```

```console runnable
$ psql -c "show full_page_writes" -c "select full_page_writes from pg_control_checkpoint()"
 full_page_writes 
------------------
 off
(1 row)

 full_page_writes 
------------------
 t
(1 row)
```

The setting says off and the control file still says the last checkpoint was taken with it on, which is the detail worth stopping on. Recovery reads the control file, not the configuration file, because what matters to replay is whether the log it is about to replay has the images in it. The change becomes real at the next checkpoint.

```console runnable
$ psql -q -c "checkpoint"
```

```console runnable
$ psql -c "select full_page_writes from pg_control_checkpoint()"
 full_page_writes 
------------------
 f
(1 row)
```

```console runnable
$ psql -q -c "create temp table w as select pg_current_wal_lsn() as lsn" -c "update pg100 set b = b" -c "select round((pg_current_wal_lsn() - (select lsn from w)) / 1024.0 / 1024, 1) || ' MB' as wal_written"
 wal_written 
-------------
 4.6 MB
(1 row)
```

Four point six megabytes, the same as an ordinary update, for the first update after a checkpoint. The expensive first touch has gone.

It goes back on by taking the line out, because a cluster that cannot guarantee its storage never tears a page needs it.

```console runnable
$ psql -q -c "alter system reset full_page_writes"
```

```console runnable
$ N=$(wc -l < cp.log); pg_ctl -D dd reload; until [ "$(wc -l < cp.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) cp.log | sed -E 's/^[^]]+\] //'
server signaled
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "full_page_writes" removed from configuration file, reset to default
```

## What a crash actually replays

Everything above has been about moving the redo point. This is what the redo point is for.

```console runnable
$ psql -q -c "checkpoint"
```

```console runnable
$ psql -c "select pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), redo_lsn)) as to_replay from pg_control_checkpoint()"
 to_replay 
-----------
 208 bytes
(1 row)
```

Two hundred and eight bytes behind. A crash here would start up as fast as a clean start. Now three hundred thousand rows and no checkpoint.

```console runnable
$ psql -q -c "create table crash (a int, b text)" -c "insert into crash select g, md5(g::text) from generate_series(1, 300000) g"
```

```console runnable
$ psql -c "select count(*) from crash" -c "select pg_size_pretty(pg_wal_lsn_diff(pg_current_wal_lsn(), redo_lsn)) as to_replay from pg_control_checkpoint()"
 count  
--------
 300000
(1 row)

 to_replay 
-----------
 28 MB
(1 row)
```

Twenty eight megabytes of log between the redo point and the end, and three hundred thousand rows that are committed and almost certainly not on disk in the table.

```console runnable
$ psql -c "select num_timed, num_requested, num_done, buffers_written from pg_stat_checkpointer"
 num_timed | num_requested | num_done | buffers_written 
-----------+---------------+----------+-----------------
         0 |             6 |        6 |            6274
(1 row)
```

Now pull the power out. The immediate mode does not write anything out, does not disconnect clients politely and does not take a shutdown checkpoint: it is a kill, and the data directory is left in exactly the state a power cut would leave it in.

```console runnable
$ pg_ctl -D dd -m immediate stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ N=$(wc -l < cp.log); pg_ctl -D dd -l cp.log start > /dev/null; sleep 1
```

```console runnable
$ tail -n +$((N + 1)) cp.log | grep -E "interrupted|not properly|redo |invalid record|checkpoint |ready to accept" | sed -E 's/^[^]]+\] //; s/[0-9]+\.[0-9]+ s/<n> s/g; s/[0-9A-F]+\/[0-9A-F]+/<lsn>/g; s/last known up at .*/last known up at <time>/'
LOG:  database system was interrupted; last known up at <time>
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo starts at <lsn>
LOG:  invalid record length at <lsn>: expected at least 24, got 0
LOG:  redo done at <lsn> system usage: CPU: user: <n> s, system: <n> s, elapsed: <n> s
LOG:  checkpoint starting: end-of-recovery immediate wait
LOG:  checkpoint complete: wrote 2530 buffers (15.4%), wrote 3 SLRU buffers; 0 WAL file(s) added, 0 removed, 2 recycled; write=<n> s, sync=<n> s, total=<n> s; sync files=27, longest=<n> s, average=<n> s; distance=28380 kB, estimate=28380 kB; lsn=<lsn>, redo lsn=<lsn>
LOG:  database system is ready to accept connections
```

That is the whole of crash recovery in eight lines, and every one of them is worth knowing by sight. The server was interrupted and knows when it was last up. It was not shut down properly, so recovery runs. Replay starts at the redo point from the control file. It stops at a record whose length is zero, which is not an error but the normal way replay finds the end of the log: the next twenty four bytes were never written. It reports what redo cost in processor time. Then it takes a checkpoint of its own, `end-of-recovery immediate wait`, so that a second crash during startup does not have to replay the same log again. And then it accepts connections.

```console runnable
$ psql -c "select count(*) from crash"
 count  
--------
 300000
(1 row)
```

Three hundred thousand rows. Nothing was lost, because every one of them was in the log before the commit returned.

```console runnable
$ psql -c "select num_timed, num_requested, num_done, buffers_written from pg_stat_checkpointer"
 num_timed | num_requested | num_done | buffers_written 
-----------+---------------+----------+-----------------
         0 |             1 |        1 |            2530
(1 row)
```

The counters are back to one, which is not a bug and not the reset we did earlier. Statistics live in shared memory and are written out only at a clean shutdown, so a crash discards them all, and the one checkpoint counted here is the end-of-recovery one. If a crash is being investigated, every number in `pg_stat_checkpointer`, `pg_stat_io` and `pg_stat_bgwriter` is from after the crash, and the ones from before it are gone.

```console runnable
$ psql -c "select checkpoint_lsn = redo_lsn as positions_equal from pg_control_checkpoint()"
 positions_equal 
-----------------
 t
(1 row)
```

And the two positions are equal again, which they have not been anywhere else in this lesson: the checkpoint at the end of recovery ran with nothing else happening, so there was no log between the redo point and the record.

## The other process

The background writer is not a small checkpointer. The checkpointer writes dirty pages because they are older than a point in the log. The background writer writes dirty pages because a backend is about to need a free buffer and would otherwise have to write one itself.

Its own view is four columns, and since version seventeen that is all it is.

```console runnable
$ psql -c "\d pg_stat_bgwriter"
                      View "pg_catalog.pg_stat_bgwriter"
      Column      |           Type           | Collation | Nullable | Default 
------------------+--------------------------+-----------+----------+---------
 buffers_clean    | bigint                   |           |          | 
 maxwritten_clean | bigint                   |           |          | 
 buffers_alloc    | bigint                   |           |          | 
 stats_reset      | timestamp with time zone |           |          | 
```

`buffers_clean` is how many pages it wrote. `maxwritten_clean` is how many of its rounds ended because it had written `bgwriter_lru_maxpages` and had to stop rather than because it had run out of candidates, which is the one number that says the setting is too small. `buffers_alloc` is how many buffers were handed out, which is the demand the whole thing is responding to.

```console runnable
$ psql -c "select name, setting, unit, short_desc from pg_settings where name like 'bgwriter%' order by name" -P expanded=on
-[ RECORD 1 ]----------------------------------------------------------------------------
name       | bgwriter_delay
setting    | 200
unit       | ms
short_desc | Background writer sleep time between rounds.
-[ RECORD 2 ]----------------------------------------------------------------------------
name       | bgwriter_flush_after
setting    | 64
unit       | 8kB
short_desc | Number of pages after which previously performed writes are flushed to disk.
-[ RECORD 3 ]----------------------------------------------------------------------------
name       | bgwriter_lru_maxpages
setting    | 100
unit       | 
short_desc | Background writer maximum number of LRU pages to flush per round.
-[ RECORD 4 ]----------------------------------------------------------------------------
name       | bgwriter_lru_multiplier
setting    | 2
unit       | 
short_desc | Multiple of the average buffer usage to free per round.
```

A round every two hundred milliseconds. Each round looks at the recent rate of buffer allocation, multiplies it by two to guess what the next few rounds will need, and writes that many dirty pages from the least recently used end, up to a hundred of them.

```console runnable
$ psql -c "select buffers_clean, maxwritten_clean, buffers_alloc > 0 as allocations from pg_stat_bgwriter"
 buffers_clean | maxwritten_clean | allocations 
---------------+------------------+-------------
             0 |                0 | t
(1 row)
```

Nothing at all, on a cluster with a hundred and twenty eight megabytes of cache and nothing in it worth evicting. That is the honest answer for a great many servers: with a cache comfortably larger than the working set, a backend almost never has to look hard for a free buffer, and the background writer has nothing useful to do. To see it work the cache has to be too small for the job, which takes a restart.

```console runnable
$ psql -q -c "alter system set shared_buffers = '32MB'"
```

```console runnable
$ pg_ctl -D dd -l cp.log -m fast restart > /dev/null
```

```console runnable
$ psql -c "show shared_buffers"
 shared_buffers 
----------------
 32MB
(1 row)
```

Thirty two megabytes is four thousand and ninety six buffers. A four hundred thousand row table is about thirty five megabytes, so it does not fit, and two updates across it will keep every buffer in the pool busy.

```console runnable
$ psql -q -c "create table bw (a int, b text)" -c "insert into bw select g, md5(g::text) from generate_series(1, 400000) g"
```

```console runnable
$ psql -q -c "update bw set b = md5(b) where a % 7 = 0" -c "update bw set b = md5(b) where a % 5 = 0"
```

```console runnable
$ sleep 2; psql -c "select buffers_clean > 0 as background_writer_wrote, buffers_alloc > 0 as allocations from pg_stat_bgwriter"
 background_writer_wrote | allocations 
-------------------------+-------------
 t                       | t
(1 row)
```

The wait in front of that read is not decoration. The background writer hands its counters to the statistics system at the end of a round and no more often than about once a second, so a read taken the instant the last update returns can report zero for work that has already been done. Two seconds is comfortably more than enough.

Now the writer has written. The absolute numbers are a matter of timing and are different every run, so they are reported here as whether they moved at all, which is what a monitoring query should be asking anyway.

```console runnable
$ psql -c "select backend_type, object, context, writes > 0 as wrote from pg_stat_io where writes > 0 and backend_type in ('background writer', 'checkpointer', 'client backend') order by 1, 2, 3"
   backend_type    |  object  | context | wrote 
-------------------+----------+---------+-------
 background writer | relation | normal  | t
 checkpointer      | relation | normal  | t
 checkpointer      | wal      | normal  | t
 client backend    | relation | normal  | t
 client backend    | wal      | init    | t
 client backend    | wal      | normal  | t
(6 rows)
```

Six rows, and this is the clearest picture in the lesson. The background writer wrote relation pages. So did the checkpointer. So did the client backend, twice, once for the table and once for the log, and once more in the `init` context, which is a newly extended file being zeroed. The important row is the third kind: when a backend cannot find a clean buffer it writes one out itself, and those writes are the ones the background writer exists to prevent. A server where the client backend row is large and the background writer row is small is a server where queries are paying for their own eviction.

```console runnable
$ psql -c "select num_timed, num_requested, buffers_written > 0 as checkpointer_wrote from pg_stat_checkpointer"
 num_timed | num_requested | checkpointer_wrote 
-----------+---------------+--------------------
         0 |             2 | t
(1 row)
```

## The same job in MySQL

InnoDB has the same problem and solves it with the same two ideas, a redo log and a point in it that recovery starts from. What it does not have is a checkpoint you can ask for, a counter of how many there have been, or a log line per checkpoint. Its checkpoint is continuous: a page cleaner thread writes dirty pages all the time, and the checkpoint position follows the oldest page still dirty.

Fourteen variables cover the subject.

```console runnable
$ mysql -NB -e "select variable_name, variable_value from performance_schema.global_variables where variable_name in ('innodb_redo_log_capacity', 'innodb_log_file_size', 'innodb_log_files_in_group', 'innodb_max_dirty_pages_pct', 'innodb_max_dirty_pages_pct_lwm', 'innodb_io_capacity', 'innodb_io_capacity_max', 'innodb_adaptive_flushing', 'innodb_adaptive_flushing_lwm', 'innodb_flush_neighbors', 'innodb_flush_sync', 'innodb_page_cleaners', 'innodb_flush_log_at_trx_commit', 'innodb_fast_shutdown') order by variable_name"
innodb_adaptive_flushing	ON
innodb_adaptive_flushing_lwm	10
innodb_fast_shutdown	1
innodb_flush_log_at_trx_commit	1
innodb_flush_neighbors	0
innodb_flush_sync	ON
innodb_io_capacity	10000
innodb_io_capacity_max	20000
innodb_log_file_size	50331648
innodb_log_files_in_group	2
innodb_max_dirty_pages_pct	90.000000
innodb_max_dirty_pages_pct_lwm	10.000000
innodb_page_cleaners	1
innodb_redo_log_capacity	33554432
```

`innodb_redo_log_capacity` is the one that matters, and here it is thirty two megabytes. It replaced the pair below it in 8.0.30, and those two are kept for compatibility: a server that sets the capacity ignores `innodb_log_file_size` and `innodb_log_files_in_group` entirely, which is why so much advice about sizing the InnoDB log is now about variables that do nothing.

The dirty page percentages are the throttle. Below the low water mark of ten per cent the cleaner does the minimum, above ninety per cent it flushes as hard as it can, and `innodb_adaptive_flushing` between them paces the work against the rate the log is filling, which is the same job `checkpoint_completion_target` does by pacing against the interval. The two io capacity numbers are the budget in pages per second that pacing is allowed to spend.

`innodb_flush_log_at_trx_commit` is not a checkpoint setting at all. It is the equivalent of `synchronous_commit`, and the one is a commit that waits for the log to be on the disk.

The closest thing to a checkpoint log line is a section of the engine status.

```console runnable
$ mysql -NB -e "show engine innodb status" | sed 's/\\n/\n/g' | sed -n '/^LOG$/,/^----------------------$/p' | sed -E 's/[0-9]{9,}/<lsn>/g; s/(file id is +)[0-9]+/\1<n>/; s/^[0-9]+ log i/<n> log i/; s/, [0-9]+\.[0-9]+ log i/, <n> log i/'
LOG
---
Log capacity                 33554432
Log capacity used            33554432
Log sequence number          <lsn>
Log buffer assigned up to    <lsn>
Log buffer completed up to   <lsn>
Log written up to            <lsn>
Log flushed up to            <lsn>
Added dirty pages up to      <lsn>
Pages flushed up to          <lsn>
Last checkpoint at           <lsn>
Log minimum file id is       <n>
Log maximum file id is       <n>
<n> log i/o's done, <n> log i/o's/second
----------------------
```

The log positions are different every second, so they are masked, but the field names are the lesson. The log sequence number is where the log is now. `Pages flushed up to` is how far the page cleaner has got. `Last checkpoint at` is where recovery would start. The difference between the first and the last is the checkpoint age, and it is the number this whole section is really about, because when it approaches the capacity InnoDB stops accepting writes until the cleaner catches up.

That difference has a counter of its own, in a table of several hundred metrics that are mostly turned off.

```console runnable
$ mysql -NB -e "select subsystem, count(*) from information_schema.innodb_metrics where name like 'log%' or name like 'buffer_flush%' group by subsystem order by subsystem"
buffer	32
log	53
```

```console runnable
$ mysql -NB -e "select name, status from information_schema.innodb_metrics where name like 'log_lsn%' order by name"
log_lsn_archived	disabled
log_lsn_buf_dirty_pages_added	disabled
log_lsn_buf_pool_oldest_approx	disabled
log_lsn_buf_pool_oldest_lwm	disabled
log_lsn_checkpoint_age	disabled
log_lsn_current	disabled
log_lsn_last_checkpoint	disabled
log_lsn_last_flush	disabled
```

Fifty three log metrics and thirty two buffer ones, and every one of the eight that reports a log position is disabled. This is not like PostgreSQL, where the statistics views are always on: an InnoDB metric has to be enabled, globally, before it counts anything.

```console runnable
$ mysql -NB -e "select name, comment from information_schema.innodb_metrics where name in ('log_lsn_checkpoint_age', 'log_lsn_current', 'log_lsn_last_checkpoint') order by name"
log_lsn_checkpoint_age	Current LSN value minus LSN at last checkpoint
log_lsn_current	Current LSN value
log_lsn_last_checkpoint	LSN at last checkpoint
```

```console runnable
$ mysql -NB -e "set global innodb_monitor_enable = 'log_lsn_checkpoint_age'; set global innodb_monitor_enable = 'log_lsn_current'; set global innodb_monitor_enable = 'log_lsn_last_checkpoint'"
```

```console runnable
$ mysql -NB -e "select name, status, count = 0 as starts_at_zero from information_schema.innodb_metrics where name = 'log_lsn_checkpoint_age'"
log_lsn_checkpoint_age	enabled	1
```

Enabled, and the count starts from zero rather than from the real age, because enabling a metric resets it. Now some writing.

```console runnable
$ mysql learner -NB -e "set session cte_max_recursion_depth = 1000000; insert into cp_m (a, b) with recursive g (n) as (select 1 union all select n + 1 from g where n < 200000) select n, md5(n) from g"
```

```console runnable
$ mysql -NB -e "select name, count > 0 as above_zero from information_schema.innodb_metrics where name = 'log_lsn_checkpoint_age'"
log_lsn_checkpoint_age	1
```

```console runnable
$ mysql -NB -e "select (select count from information_schema.innodb_metrics where name = 'log_lsn_current') - (select count from information_schema.innodb_metrics where name = 'log_lsn_last_checkpoint') = (select count from information_schema.innodb_metrics where name = 'log_lsn_checkpoint_age') as age_is_the_difference"
1
```

The age is above zero, and the arithmetic holds exactly: the age is the current position minus the position of the last checkpoint. That is the same subtraction `pg_wal_lsn_diff(pg_current_wal_lsn(), redo_lsn)` does, and on a busy InnoDB server the ratio of that age to `innodb_redo_log_capacity` is the one number to watch, in the same way and for the same reason.

The dirty pages themselves are in a one row view.

```console runnable
$ mysql -NB -e "select pool_size, modified_database_pages > 0 as some_dirty from information_schema.innodb_buffer_pool_stats"
4096	1
```

Four thousand and ninety six pages of sixteen kilobytes is the sixty four megabyte buffer pool, and some of them are dirty, which is the state a healthy server is in nearly all the time.

```console runnable
$ mysql -NB -e "set global innodb_monitor_disable = 'log_lsn_checkpoint_age'; set global innodb_monitor_disable = 'log_lsn_current'; set global innodb_monitor_disable = 'log_lsn_last_checkpoint'"
```

```console runnable
$ mysql -NB -e "select name, status from information_schema.innodb_metrics where name like 'log_lsn%' order by name"
log_lsn_archived	disabled
log_lsn_buf_dirty_pages_added	disabled
log_lsn_buf_pool_oldest_approx	disabled
log_lsn_buf_pool_oldest_lwm	disabled
log_lsn_checkpoint_age	disabled
log_lsn_current	disabled
log_lsn_last_checkpoint	disabled
log_lsn_last_flush	disabled
```

Turning the metrics off again is the other half of the courtesy. They cost something, which is why they ship disabled.

## And in SQLite

SQLite in its default rollback journal mode has nothing to checkpoint, because a write goes into the database file and the journal holds the old pages until the commit. In write ahead log mode it is the same shape as the two servers above: new pages go into a log beside the database, readers consult the log, and a checkpoint copies those pages back into the database file.

```console runnable
$ sqlite3 cp.db "pragma journal_mode = wal" "pragma journal_mode" "pragma wal_autocheckpoint" "pragma journal_size_limit" "pragma synchronous" "pragma page_size"
wal
wal
1000
-1
2
4096
```

The mode is in the file header, so it survives the process. The other four are the subject. `wal_autocheckpoint` is a thousand pages, which at four kilobytes a page is four megabytes, and it is the `max_wal_size` of this library. `journal_size_limit` of minus one means the log file is never truncated back. `synchronous` of two is full, an fsync at every commit.

A checkpoint here is observable because the files are observable.

```console runnable
$ sqlite3 cp.db ".output /dev/null" "create table t (a integer primary key, b text)" "insert into t select value, hex(randomblob(16)) from generate_series(1, 2000)" ".output stdout" ".shell stat -c '%n %s' cp.db cp.db-wal" ".output /dev/null" "pragma wal_checkpoint" ".output stdout" ".shell stat -c '%n %s' cp.db cp.db-wal" ".output /dev/null" "pragma wal_checkpoint(truncate)" ".output stdout" ".shell stat -c '%n %s' cp.db cp.db-wal"
cp.db 4096
cp.db-wal 98912
cp.db 90112
cp.db-wal 98912
cp.db 90112
cp.db-wal 0
```

Two thousand rows went into the log and the database file is still one page. After the first checkpoint the database is ninety thousand bytes and the log file is still the same size, because a passive checkpoint copies the pages across and then rewinds the log to be overwritten rather than shortening it. The third mode truncates it to nothing.

The pragma returns three numbers.

```console runnable
$ sqlite3 cp2.db ".output /dev/null" "pragma journal_mode = wal" "create table t (a integer primary key, b text)" "insert into t select value, hex(randomblob(16)) from generate_series(1, 2000)" ".output stdout" "pragma wal_checkpoint" "pragma wal_checkpoint(truncate)" "pragma wal_checkpoint"
0|24|24
0|0|0
0|0|0
```

Busy, the size of the log in pages, and how many of those pages were checkpointed. Twenty four of twenty four the first time. After the truncating checkpoint, nothing and nothing, because there is nothing left in the log and the file has been cut to zero length. A nonzero first column means another connection was reading and the checkpoint could not finish, which is the thing to look for when a log file grows without limit.

The automatic checkpoint is the one that matters in an application, because almost nobody calls the pragma by hand.

```console runnable
$ sqlite3 cp3.db ".output /dev/null" "pragma journal_mode = wal" "pragma wal_autocheckpoint = 20" "create table t (a integer primary key, b text)" "insert into t select value, hex(randomblob(16)) from generate_series(1, 2000)" ".output stdout" ".shell stat -c '%n %s' cp3.db cp3.db-wal"
cp3.db 90112
cp3.db-wal 98912
```

Twenty pages rather than a thousand, and the database file was already written by the time the insert finished, because the limit was crossed forty times during it. The log file is the same size as before, since being checkpointed does not shrink it.

```console runnable
$ sqlite3 cp3.db "pragma wal_autocheckpoint"
1000
```

A thousand again in a new process. The automatic checkpoint threshold is a property of the connection, not of the file, so every connection that writes has to set it, which is the same trap as every other per connection pragma.

```console runnable
$ sqlite3 cp3.db ".output /dev/null" "pragma journal_mode = delete" ".output stdout" ".shell ls -1 cp3.db*"
cp3.db
```

```console runnable
$ sqlite3 cp3.db "pragma journal_mode"
delete
```

Leaving write ahead log mode deletes the log file, and the mode is remembered in the header. That is also the only safe way to move a database in this mode to another machine: the log file is part of the database until a checkpoint has put it away.

## What to remember

A checkpoint is a point in the log that replay can start from, and making one means writing out every dirty page older than it and then recording where it is in the control file.

The two reasons are the clock and the volume. `checkpoint_timeout` is five minutes and `max_wal_size` is a gigabyte, and whichever comes first wins.

`num_timed` against `num_requested` in `pg_stat_checkpointer` is the diagnosis. Mostly requested means `max_wal_size` is too small for the write rate.

The distance between `pg_current_wal_lsn()` and the `redo_lsn` in `pg_control_checkpoint()` is how much a crash would replay. It is the number that decides how long starting up takes after a power cut.

`checkpoint_completion_target` is a throttle rather than a duration. At the default of 0.9 the checkpointer paces its writing to finish ninety per cent of the way to the next checkpoint.

The first write to a page after a checkpoint carries a copy of the whole page into the log, which is why transactions just after a checkpoint are more expensive than transactions just before one.

The control file records what `full_page_writes` was at the last checkpoint, not what it is now, because recovery needs to know what is in the log it is about to replay.

A crash discards every statistic in shared memory. Numbers read after a crash are from after the crash.

The background writer is not a small checkpointer. It writes dirty pages so that backends find free buffers, and on a server whose cache fits its working set it has nothing to do.

`pg_stat_io` answers who wrote, in one query, for every process type. Writes by `client backend` are queries evicting their own buffers, which is what the background writer exists to prevent.

InnoDB has no checkpoint command and no checkpoint counter. Its equivalent number is the checkpoint age, the current log position minus the last checkpoint position, and it has to be enabled before it is counted.

SQLite in write ahead log mode has the same shape, a passive checkpoint rewinds the log while a truncating one shortens it, and `wal_autocheckpoint` belongs to the connection rather than to the file.

```quiz
id: cp-q1
question: What does a checkpoint make possible that the write ahead log alone does not?
options:
  - text: Starting replay from a known point rather than from the beginning of the log.
    correct: true
  - text: Making the committed transactions durable, which they are not until a checkpoint writes them.
    why: A commit is durable the moment its log record is on the disk. The checkpoint is about the pages, not about the commits.
  - text: Freeing the buffer cache, which cannot evict a dirty page until a checkpoint has written it.
    why: Any backend can write a dirty buffer out and reuse it. A checkpoint is not what makes eviction possible.
  - text: Flushing the log, which is otherwise only written when the buffer fills.
    why: The log is written at commit by the committing backend and continuously by the walwriter. A checkpoint writes data pages.
explain: a checkpoint is a starting point for replay, and everything else about it follows from that
```

```quiz
id: cp-q2
question: A server has four thousand requested checkpoints and eleven timed ones. What does that say?
options:
  - text: The write volume is filling max_wal_size long before checkpoint_timeout expires, so the limit is too small for this server.
    correct: true
  - text: Somebody is running the checkpoint command from a script, because requested means asked for by a client.
    why: Requested covers both a client asking and the log filling up. On a server doing real work the second is almost always the explanation.
  - text: checkpoint_timeout is too long, and shortening it would reduce the number of checkpoints.
    why: Shortening the interval makes more checkpoints, not fewer, and would not stop the volume driven ones at all.
  - text: The checkpointer cannot keep up, so checkpoints are being queued.
    why: Checkpoints are not queued. The counter is telling you which of the two triggers fired, nothing about the speed of the writing.
explain: the ratio of requested to timed is how you tell which trigger is firing
```

```quiz
id: cp-q3
question: Why are checkpoint_lsn and redo_lsn almost never the same position?
options:
  - text: The redo position is noted when the checkpoint starts and the record is written when it finishes, so the log written in between lies between them.
    correct: true
  - text: The redo position is rounded down to the start of the segment that holds it.
    why: It is an exact position in the log, not a segment boundary. The redo WAL file field is the segment that holds it.
  - text: The checkpoint record is written first and the redo position is calculated afterwards from the oldest dirty page.
    why: The other way round. The redo position is decided at the start, before any page is written.
  - text: They differ by the size of the checkpoint record itself, always and only.
    why: That is the difference on an idle cluster. On a busy one it is everything else the server wrote while the checkpoint was running.
explain: replay has to cover the work that happened during the checkpoint, so it starts before the record
```

```quiz
id: cp-q4
question: An application writes evenly all day, and its commit latency is visibly worse in the first few seconds of every checkpoint interval. What is the likely cause?
options:
  - text: full_page_writes, because the first write to each page after a checkpoint carries a copy of the whole page into the log.
    correct: true
  - text: The checkpointer competing for the disk, which is busiest at the start of the interval.
    why: At the default completion target the checkpointer spreads its writing across ninety per cent of the interval rather than rushing the start of it.
  - text: The background writer, which restarts its scan at every checkpoint.
    why: The background writer has no notion of the checkpoint cycle. It walks the buffers continuously on its own clock.
  - text: The log switching to a new segment, which is preallocated at the checkpoint.
    why: Recycled segments are renamed in advance precisely so a switch is cheap, and it happens on volume rather than at the checkpoint.
explain: the cost of full page images is paid by the transactions after a checkpoint, not by the checkpoint
```

```quiz
id: cp-q5
question: full_page_writes was turned off and reloaded, and pg_control_checkpoint() still reports it as true. What is wrong?
options:
  - text: Nothing. The control file records what the setting was at the last checkpoint, and the next checkpoint will update it.
    correct: true
  - text: The reload failed, and the server is still running with the old value.
    why: The running value would then say on as well. Reading both is how you tell these two cases apart.
  - text: The parameter needs a restart, and the control file is showing the value that is actually in force.
    why: It is a reloadable parameter and the new value is in force for new writes. The control file is about the log that already exists.
  - text: The field is the compiled in default rather than anything to do with the setting.
    why: There is no compiled in field in the control file for this. It is written at each checkpoint from the value then in force.
explain: recovery reads the control file, so the field describes the log rather than the configuration
```

```quiz
id: cp-q6
question: pg_wal has grown to forty gigabytes on a server with max_wal_size set to one gigabyte. What should be looked at first?
options:
  - text: Replication slots and the archive command, because both hold segments that the checkpointer would otherwise recycle.
    correct: true
  - text: max_wal_size, which is clearly not being obeyed and should be lowered further.
    why: It is a trigger for a checkpoint rather than a cap on the directory. Lowering it makes more checkpoints and frees nothing that is being held.
  - text: checkpoint_timeout, because a long interval lets the log grow without limit.
    why: Whichever of the two triggers comes first wins, so the volume trigger would have fired long before forty gigabytes.
  - text: wal_buffers, since a log that cannot be written out accumulates on disk.
    why: That is four megabytes of shared memory for log not yet written. It has nothing to do with segments that are already on disk.
explain: the setting is a trigger, and a directory that will not shrink is something holding segments
```

```quiz
id: cp-q7
question: A server crashed, recovered, and pg_stat_checkpointer now reports one checkpoint and two and a half thousand buffers. What is that number?
options:
  - text: The end of recovery checkpoint, because the crash discarded every statistic and the counters started again from zero.
    correct: true
  - text: The checkpoint that was running when the crash happened, which was completed by recovery.
    why: An interrupted checkpoint is not resumed. Recovery replays the log and then takes a new checkpoint of its own.
  - text: The cumulative total since the cluster was created, which survives a crash in the statistics file.
    why: The statistics are written out only at a clean shutdown. After a crash there is nothing from before it.
  - text: A bug. The view should be empty until a checkpoint happens after recovery.
    why: The end of recovery checkpoint is a checkpoint, and it is counted like any other requested one.
explain: nothing in the statistics views survives a crash, so every number is from after it
```

```quiz
id: cp-q8
question: In pg_stat_io, writes by client backend in the relation and normal row are large while the background writer row is small. What does that mean?
options:
  - text: Queries are evicting their own buffers because they cannot find a clean one, which is the work the background writer exists to take off them.
    correct: true
  - text: The background writer is disabled, which is the only way a backend ends up writing a data page.
    why: It cannot be disabled. A backend writes a page whenever it needs a buffer and the one it picks is dirty, whatever the writer is doing.
  - text: Those writes are the backends writing their own log records, which is normal and expected.
    why: Log records are the wal object in that view. This row is relation, which means table and index pages.
  - text: The checkpointer is behind, and its work has been handed to the backends.
    why: Checkpoint work is never handed to a backend. These are evictions, driven by the cache being too small for the working set.
explain: a backend writing relation pages is a buffer eviction it had to do itself
```

```quiz
id: cp-q9
question: What is the InnoDB number that answers the same question as the distance between the current log position and the redo position in PostgreSQL?
options:
  - text: The checkpoint age, which is the current log sequence number minus the position of the last checkpoint, and which has to be enabled before it is counted.
    correct: true
  - text: Innodb_os_log_written, which is how much log the server has written since it started.
    why: That is a cumulative total since startup. The question is how far the checkpoint is behind right now, which is a difference between two positions.
  - text: innodb_redo_log_capacity, which is how much log there can be.
    why: That is the size of the space, the counterpart of max_wal_size. The age is how much of it is currently in use.
  - text: The number of requested checkpoints, read from the engine status.
    why: InnoDB has no such counter, because its checkpoint is continuous rather than an event with a beginning and an end.
explain: the age is the same subtraction, and it is the number that decides how long recovery takes
```

```task
id: cp-why
title: "Two reasons for a checkpoint, and what one wrote"
goal: |
  Make a cluster of your own on port 5521, ask it for a checkpoint, and read what the counters and the log have to say about it. Write four files.

  1. `counters.txt` -- one line with two fields, `num_timed` and `num_requested` from `pg_stat_checkpointer` after exactly one `checkpoint` command.
  2. `replay.txt` -- two lines, whether the distance between the end of the log and the checkpoint's redo position is under one thousand and twenty four bytes, read once immediately after that checkpoint and once after inserting a hundred thousand rows.
  3. `starting.txt` -- one line, the three words the log gives as the reason for that checkpoint, which is the text after the colon in its `checkpoint starting` line.
  4. `requested.txt` -- one number, `num_requested` after three more `checkpoint` commands.
folder: /home/learner/lab/cp-lab/why
setup: |
  mkdir -p /home/learner/lab/cp-lab/why
  rm -f /home/learner/lab/cp-lab/why/counters.txt /home/learner/lab/cp-lab/why/replay.txt /home/learner/lab/cp-lab/why/starting.txt /home/learner/lab/cp-lab/why/requested.txt
hints:
  - 'Start the cluster with pg_ctl -D c -l c.log -o "-p 5521 -k /home/learner/lab/cp-lab/why" start and point PGHOST at the folder.'
  - 'The distance is pg_wal_lsn_diff(pg_current_wal_lsn(), redo_lsn) with redo_lsn coming from pg_control_checkpoint().'
  - 'A boolean comes out of psql -tAq as t or f, which is what both files want.'
  - 'Three checkpoint commands in one psql invocation each count as a separate request.'
checks:
  - name: none timed and one requested
    run: cd /home/learner/lab/cp-lab/why && test -s counters.txt && cat counters.txt
    expect: |
      0 1
  - name: close behind, then not
    run: cd /home/learner/lab/cp-lab/why && test -s replay.txt && cat replay.txt
    expect: |
      t
      f
  - name: the reason in the log
    run: cd /home/learner/lab/cp-lab/why && test -s starting.txt && cat starting.txt
    expect: |
      immediate force wait
  - name: four requests in all
    run: cd /home/learner/lab/cp-lab/why && test -s requested.txt && cat requested.txt
    expect: |
      4
solution: |
  cd /home/learner/lab/cp-lab/why
  rm -f counters.txt replay.txt starting.txt requested.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5521 -k /home/learner/lab/cp-lab/why" start > /dev/null
  export PGHOST=/home/learner/lab/cp-lab/why PGPORT=5521 PGDATABASE=postgres
  psql -q -c "checkpoint"
  psql -tAq -c "select num_timed || ' ' || num_requested from pg_stat_checkpointer" > counters.txt
  psql -tAq -c "select pg_wal_lsn_diff(pg_current_wal_lsn(), redo_lsn) < 1024 from pg_control_checkpoint()" > replay.txt
  psql -q -c "create table t (a int, b text)" -c "insert into t select g, md5(g::text) from generate_series(1, 100000) g"
  psql -tAq -c "select pg_wal_lsn_diff(pg_current_wal_lsn(), redo_lsn) < 1024 from pg_control_checkpoint()" >> replay.txt
  grep -m1 "checkpoint starting" c.log | sed 's/.*checkpoint starting: //' > starting.txt
  psql -q -c "checkpoint" -c "checkpoint" -c "checkpoint"
  psql -tAq -c "select num_requested from pg_stat_checkpointer" > requested.txt
```

```task
id: cp-fpw
title: "What the first write after a checkpoint costs"
goal: |
  Make a cluster of your own on port 5522 with a twenty thousand row table at a fill factor of a hundred, then measure how much write ahead log one full table update writes, with full page writes on and with it off. Write four files.

  1. `setting.txt` -- one line with two fields, what `show full_page_writes` said before the change and after it.
  2. `control.txt` -- one line with two fields, what `pg_control_checkpoint()` reported for `full_page_writes` after a checkpoint taken with the setting on and after a checkpoint taken with it off.
  3. `cmp.txt` -- one line, `t` if the first update after a checkpoint wrote more log than the identical update immediately after it, and `f` if it did not.
  4. `off.txt` -- one line, `t` if the first update after a checkpoint with the setting off wrote less log than the first update after a checkpoint with it on, and `f` if it did not.
folder: /home/learner/lab/cp-lab/fpw
setup: |
  mkdir -p /home/learner/lab/cp-lab/fpw
  rm -f /home/learner/lab/cp-lab/fpw/setting.txt /home/learner/lab/cp-lab/fpw/control.txt /home/learner/lab/cp-lab/fpw/cmp.txt /home/learner/lab/cp-lab/fpw/off.txt
hints:
  - 'Capture the log position into a temporary table, run the update, then subtract, all in one psql invocation so the table is still there.'
  - 'pg_current_wal_lsn() minus a stored position gives a numeric, which is easier to compare than the pretty form.'
  - 'The setting is reloadable, so pg_ctl -D c reload is enough, but the control file only learns about it at the next checkpoint.'
  - 'Take a checkpoint immediately before each measured update, or the comparison measures something else.'
checks:
  - name: the setting before and after
    run: cd /home/learner/lab/cp-lab/fpw && test -s setting.txt && cat setting.txt
    expect: |
      on off
  - name: the control file follows one checkpoint later
    run: cd /home/learner/lab/cp-lab/fpw && test -s control.txt && cat control.txt
    expect: |
      t f
  - name: the first update after a checkpoint is the expensive one
    run: cd /home/learner/lab/cp-lab/fpw && test -s cmp.txt && cat cmp.txt
    expect: |
      t
  - name: and it is not expensive with the setting off
    run: cd /home/learner/lab/cp-lab/fpw && test -s off.txt && cat off.txt
    expect: |
      t
solution: |
  cd /home/learner/lab/cp-lab/fpw
  rm -f setting.txt control.txt cmp.txt off.txt first.txt second.txt offfirst.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5522 -k /home/learner/lab/cp-lab/fpw" start > /dev/null
  export PGHOST=/home/learner/lab/cp-lab/fpw PGPORT=5522 PGDATABASE=postgres
  psql -q -c "create table t (a int primary key, b text) with (fillfactor = 100, autovacuum_enabled = off)"
  psql -q -c "insert into t select g, md5(g::text) from generate_series(1, 20000) g"
  psql -q -c "vacuum (analyze) t"
  psql -tAq -c "show full_page_writes" | tr '\n' ' ' > setting.txt
  psql -q -c "checkpoint"
  psql -tAq -c "select full_page_writes from pg_control_checkpoint()" | tr '\n' ' ' > control.txt
  psql -q -tAq -c "create temp table w as select pg_current_wal_lsn() as lsn" -c "update t set b = b" -c "select pg_current_wal_lsn() - (select lsn from w)" > first.txt
  psql -q -tAq -c "create temp table w as select pg_current_wal_lsn() as lsn" -c "update t set b = b" -c "select pg_current_wal_lsn() - (select lsn from w)" > second.txt
  psql -q -c "alter system set full_page_writes = off"
  pg_ctl -D c reload > /dev/null
  sleep 1
  psql -tAq -c "show full_page_writes" >> setting.txt
  psql -q -c "checkpoint"
  psql -tAq -c "select full_page_writes from pg_control_checkpoint()" >> control.txt
  psql -q -tAq -c "create temp table w as select pg_current_wal_lsn() as lsn" -c "update t set b = b" -c "select pg_current_wal_lsn() - (select lsn from w)" > offfirst.txt
  awk 'NR == FNR { a = $1; next } { print (a > $1) ? "t" : "f" }' first.txt second.txt > cmp.txt
  awk 'NR == FNR { a = $1; next } { print ($1 < a) ? "t" : "f" }' first.txt offfirst.txt > off.txt
```

```task
id: cp-crash
title: "A crash, and what the restart has to replay"
goal: |
  Make a cluster of your own on port 5523, write three hundred thousand rows with no checkpoint after them, stop it the way a power cut would, and read what the restart did. Write four files.

  1. `rows.txt` -- one number, how many rows are in the table once the server is back.
  2. `log.txt` -- one line, the message the server logged about not having been shut down properly, with the timestamp, the process id and the severity removed.
  3. `stats.txt` -- one line with three fields, `num_timed`, `num_requested` and `num_done` from `pg_stat_checkpointer` after the restart.
  4. `replay.txt` -- one line, whether the checkpoint position and the redo position in `pg_control_checkpoint()` are equal after the restart.
folder: /home/learner/lab/cp-lab/crash
setup: |
  mkdir -p /home/learner/lab/cp-lab/crash
  rm -f /home/learner/lab/cp-lab/crash/rows.txt /home/learner/lab/cp-lab/crash/log.txt /home/learner/lab/cp-lab/crash/stats.txt /home/learner/lab/cp-lab/crash/replay.txt
hints:
  - 'pg_ctl -D c -m immediate stop is the power cut. The fast mode would take a shutdown checkpoint and there would be nothing to replay.'
  - 'pg_ctl start does not replay the options of the previous start, so pass the same -o on the way back up.'
  - 'The default log line prefix puts the timestamp and the process id in front of LOG, so strip everything up to and including it.'
  - 'Take a checkpoint before the insert, not after it, or the restart has nothing to do.'
checks:
  - name: every row survived
    run: cd /home/learner/lab/cp-lab/crash && test -s rows.txt && cat rows.txt
    expect: |
      300000
  - name: the message recovery logged
    run: cd /home/learner/lab/cp-lab/crash && test -s log.txt && cat log.txt
    expect: |
      database system was not properly shut down; automatic recovery in progress
  - name: the counters start again from zero
    run: cd /home/learner/lab/cp-lab/crash && test -s stats.txt && cat stats.txt
    expect: |
      0 1 1
  - name: the end of recovery checkpoint left the two positions equal
    run: cd /home/learner/lab/cp-lab/crash && test -s replay.txt && cat replay.txt
    expect: |
      t
solution: |
  cd /home/learner/lab/cp-lab/crash
  rm -f rows.txt log.txt stats.txt replay.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5523 -k /home/learner/lab/cp-lab/crash" start > /dev/null
  export PGHOST=/home/learner/lab/cp-lab/crash PGPORT=5523 PGDATABASE=postgres
  psql -q -c "checkpoint"
  psql -q -c "create table c (a int, b text)" -c "insert into c select g, md5(g::text) from generate_series(1, 300000) g"
  pg_ctl -D c -m immediate stop > /dev/null
  pg_ctl -D c -l c.log -o "-p 5523 -k /home/learner/lab/cp-lab/crash" start > /dev/null
  psql -tAq -c "select count(*) from c" > rows.txt
  grep -m1 "not properly shut down" c.log | sed 's/^.*LOG:  //' > log.txt
  psql -tAq -c "select num_timed || ' ' || num_requested || ' ' || num_done from pg_stat_checkpointer" > stats.txt
  psql -tAq -c "select checkpoint_lsn = redo_lsn from pg_control_checkpoint()" > replay.txt
```
