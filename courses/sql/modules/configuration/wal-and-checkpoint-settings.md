---
id: wal-and-checkpoint-settings
title: "WAL and checkpoint settings"
summary: "The level the log is written at, the buffer it is staged in, the moment a commit waits for the disk, and the four reasons a segment is kept rather than recycled."
minutes: 55
objectives:
  - "Set `wal_level` and explain which features each level buys and what it costs in volume."
  - "Read the write ahead log settings out of their own category and say which need a restart."
  - "Turn the commit fsync off and count the difference in the statistics."
  - "Say which of the four retention settings is keeping a segment, and watch a slot lose its reservation."
  - "Turn archiving on, archive a segment, and read a failing archive command out of the log."
---

Every change a Postgres cluster makes is written twice. It goes into the write ahead log first, as a record of what is about to happen, and into the data files later, when a checkpoint or the background writer gets round to it. The settings in this lesson decide how much detail goes into that log, how hard the server works to get it onto the disk before saying yes to a commit, and how long a segment of it is kept afterwards.

They are worth more care than most parameters because they are the ones that trade correctness for speed. Three of them can lose committed data if they are set wrongly and the machine stops, which is a sentence that is true of almost nothing else in `postgresql.conf`. The checkpoint half of the subject, what triggers a checkpoint and how the writing is spread out, belongs to [[the-server]] and is only listed here; what this lesson is about is the log itself.

Everything happens in `/home/learner/lab/wl`, on port 5447, on a cluster of its own so that restarts and a level change cost nothing.

## The settings, in their own category

```console runnable
$ export PGHOST=/home/learner/lab/wl PGPORT=5447 PGDATABASE=postgres; echo "$PGHOST $PGPORT"
/home/learner/lab/wl 5447
```

The three environment variables save a flag on every command that follows. The cluster is new, and so is its log.

```console runnable
$ initdb -D pc -U learner --locale=C --encoding=UTF8 > init.log 2>&1; echo "initdb exit $?"
initdb exit 0
```

Autovacuum is switched off in it before the first start. That is not a thing to do to a real cluster for a moment longer than a measurement takes, and the reason here is that every figure in the next few pages is a count of bytes written to the log. A vacuum that woke up in the middle of one would add its own writes to the total and the numbers would stop repeating.

```console runnable
$ echo "autovacuum = off" >> pc/postgresql.conf
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5447 -k /home/learner/lab/wl" start | tail -1
server started
```

The parameters have a category of their own, and it has seven parts.

```console runnable
$ psql -c "select category, count(*) from pg_settings where category like 'Write-Ahead Log%' group by 1 order by 1"
              category              | count 
------------------------------------+-------
 Write-Ahead Log / Archive Recovery |     3
 Write-Ahead Log / Archiving        |     4
 Write-Ahead Log / Checkpoints      |     6
 Write-Ahead Log / Recovery         |     2
 Write-Ahead Log / Recovery Target  |     8
 Write-Ahead Log / Settings         |    15
 Write-Ahead Log / Summarization    |     2
(7 rows)
```

Three of those parts are about recovery and are set on a server that is being restored rather than one that is running, which is [[backup-and-restore]]. The two summarization parameters are for incremental backup. What is left is the fifteen settings of the log itself and the six of the checkpoint.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where category = 'Write-Ahead Log / Settings' order by 1"
          name          |  setting  | unit |  context   
------------------------+-----------+------+------------
 commit_delay           | 0         |      | superuser
 commit_siblings        | 5         |      | user
 fsync                  | on        |      | sighup
 full_page_writes       | on        |      | sighup
 synchronous_commit     | on        |      | user
 wal_buffers            | 512       | 8kB  | postmaster
 wal_compression        | off       |      | superuser
 wal_init_zero          | on        |      | superuser
 wal_level              | replica   |      | postmaster
 wal_log_hints          | off       |      | postmaster
 wal_recycle            | on        |      | superuser
 wal_skip_threshold     | 2048      | kB   | user
 wal_sync_method        | fdatasync |      | sighup
 wal_writer_delay       | 200       | ms   | sighup
 wal_writer_flush_after | 128       | 8kB  | sighup
(15 rows)
```

Read the context column before anything else. Two of the fifteen are `postmaster`, which means a restart: the level the log is written at and the size of the buffer it is staged in. One more, `wal_log_hints`, is also a restart. Everything else can be changed on a running server, and four of them can be changed by one session for one query.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where category = 'Write-Ahead Log / Checkpoints' order by 1"
             name             | setting | unit | context 
------------------------------+---------+------+---------
 checkpoint_completion_target | 0.9     |      | sighup
 checkpoint_flush_after       | 32      | 8kB  | sighup
 checkpoint_timeout           | 300     | s    | sighup
 checkpoint_warning           | 30      | s    | sighup
 max_wal_size                 | 1024    | MB   | sighup
 min_wal_size                 | 80      | MB   | sighup
(6 rows)
```

The six checkpoint settings are the other half of the same machinery, and [[the-server]] covers what they do. They are listed here so that the shape is complete: two of them, `min_wal_size` and `max_wal_size`, will come back later in this lesson because they are also retention settings.

```console runnable
$ psql -c "select name, setting, boot_val, unit, context from pg_settings where name in ('wal_buffers','wal_segment_size')"
       name       | setting  | boot_val | unit |  context   
------------------+----------+----------+------+------------
 wal_buffers      | 512      | -1       | 8kB  | postmaster
 wal_segment_size | 16777216 | 16777216 | B    | internal
(2 rows)
```

`wal_buffers` has a boot value of minus one, which is the same trick `effective_cache_size` and several others use. Minus one means work it out at startup, and the rule is a thirty second of `shared_buffers` with a floor of sixty four kilobytes and a ceiling of one segment.

```console runnable
$ psql -tAq -c "select current_setting('wal_buffers'), current_setting('shared_buffers'), current_setting('wal_segment_size')"
4MB|128MB|16MB
```

A hundred and twenty eight megabytes of shared buffers gives four megabytes of log buffer, which is one quarter of a segment. The segment size is sixteen megabytes and is fixed when the cluster is created, not in the file: it is the only parameter in the group whose context is `internal`, and changing it means `initdb --wal-segsize` and a new cluster.

## The level, and what each one buys

`wal_level` has three values. At `replica` the log carries enough to replay the cluster from a base backup and enough to feed a streaming standby. At `logical` it carries enough on top of that to reconstruct the rows as rows, which is what [[logical-decoding]] needs. At `minimal` it carries only enough to recover the cluster after a crash, and the saving is that some bulk operations are not logged at all.

Setting it to `minimal` on a default cluster does not work, and the refusal is worth reading.

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ echo "wal_level = minimal" >> pc/postgresql.conf
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5447 -k /home/learner/lab/wl" start > s.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ tail -2 s.txt
pg_ctl: could not start server
Examine the log output.
```

That is the start failing, not a warning. The reason is in the log.

```console runnable
$ tail -1 pc.log | sed -E 's/^[^]]+\] //'
FATAL:  WAL streaming ("max_wal_senders" > 0) requires "wal_level" to be "replica" or "logical"
```

Streaming requires a log a standby can follow, and `max_wal_senders` is ten by default, so a cluster set to `minimal` has to say so twice.

```console runnable
$ echo "max_wal_senders = 0" >> pc/postgresql.conf
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5447 -k /home/learner/lab/wl" start | tail -1
server started
```

```console runnable
$ psql -tAq -c "select current_setting('wal_level'), current_setting('max_wal_senders')"
minimal|0
```

## What the level costs in volume

A table of two hundred thousand rows, and a copy of it made in one statement, is the shape that `minimal` is for.

```console runnable
$ psql -c "create table src as select g i, 'row ' || g s from generate_series(1, 200000) g"
SELECT 200000
```

```console runnable
$ psql -c "checkpoint"
CHECKPOINT
```

A checkpoint first, so that the measurement starts from a clean page. Then the copy, with the log position read before and after.

```console runnable
$ A=$(psql -tAq -c "select pg_current_wal_lsn()"); psql -c "create table c1 as select * from src"; psql -tAq -c "select round((pg_current_wal_lsn() - '$A') / 1024.0 / 1024, 1) || ' MB'"
SELECT 200000
8.7 MB
```

Eight point seven megabytes, on a cluster that is not supposed to be logging the copy at all. The table is eight thousand seven hundred kilobytes, so what was written is almost exactly one copy of it, and the copy that was written was not the new table.

```console runnable
$ psql -tAq -c "select current_setting('data_checksums'), current_setting('full_page_writes')"
on|on
```

Data checksums are on, which is the default for a cluster created by this version. A checksummed page cannot have a single byte changed on disk without the change being logged, and reading a freshly loaded table for the first time changes a byte on every page of it: the hint bits that record that the rows are committed. So the statement wrote a full image of every page of the source table into the log, and nothing of the destination table.

Do it a second time and the hint bits are already set.

```console runnable
$ psql -c "drop table c1"
DROP TABLE
```

```console runnable
$ psql -c "checkpoint"
CHECKPOINT
```

```console runnable
$ A=$(psql -tAq -c "select pg_current_wal_lsn()"); psql -c "create table c1 as select * from src"; psql -tAq -c "select (pg_current_wal_lsn() - '$A') < 1024 * 1024 as under_a_megabyte"
SELECT 200000
t
```

Under a megabyte, for a statement that creates a nine megabyte table. That is `minimal` doing what it says: the new relation is written straight to its file and fsynced at commit, and the log gets the catalogue rows and nothing else. The rule is that the relation has to have been created or truncated in the same transaction, so that a crash can simply throw the whole file away.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name = 'wal_skip_threshold'"
        name        | setting | unit | context 
--------------------+---------+------+---------
 wal_skip_threshold | 2048    | kB   | user
(1 row)
```

There is a floor on it. A relation smaller than `wal_skip_threshold` is logged normally, because for two megabytes the fsync costs more than the log records would.

Now the same statement at the default level.

```console runnable
$ psql -c "drop table c1"
DROP TABLE
```

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ sed -i '/^wal_level = minimal/d;/^max_wal_senders = 0/d' pc/postgresql.conf
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5447 -k /home/learner/lab/wl" start | tail -1
server started
```

```console runnable
$ psql -c "checkpoint"
CHECKPOINT
```

```console runnable
$ A=$(psql -tAq -c "select pg_current_wal_lsn()"); psql -c "create table c1 as select * from src"; psql -tAq -c "select round((pg_current_wal_lsn() - '$A') / 1024.0 / 1024, 1) || ' MB'"
SELECT 200000
13.9 MB
```

Thirteen point nine megabytes for a nine megabyte table, and the difference between the two numbers is the price of being able to restore the cluster from a backup and feed a standby. For a bulk load that runs once a night the saving is real, and so is the cost: a cluster at `minimal` cannot be backed up while it runs, cannot have a standby, and cannot be restored to a point in time.

```console runnable
$ psql -c "drop table c1"
DROP TABLE
```

## What the server counts

```console runnable
$ psql -c "select column_name, data_type from information_schema.columns where table_name = 'pg_stat_wal' order by ordinal_position"
   column_name    |        data_type         
------------------+--------------------------
 wal_records      | bigint
 wal_fpi          | bigint
 wal_bytes        | numeric
 wal_buffers_full | bigint
 stats_reset      | timestamp with time zone
(5 rows)
```

`pg_stat_wal` has five columns and they are all cumulative since the last reset: the number of records, the number of full page images inside them, the bytes, the number of times a backend found the buffer full and had to wait, and the time of the reset.

The write and sync counts used to live there too. In this version they are in `pg_stat_io` instead, under an object of its own.

```console runnable
$ psql -c "select object, context, count(*) as backend_types from pg_stat_io where object = 'wal' group by 1, 2 order by 1, 2"
 object | context | backend_types 
--------+---------+---------------
 wal    | init    |            14
 wal    | normal  |            14
(2 rows)
```

Fourteen kinds of process can write to the log, in two contexts. The `init` context is a segment being created or zeroed for the first time; `normal` is everything else.

## Whether a commit waits

```console runnable
$ psql -c "create table s1 (i int)"
CREATE TABLE
```

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('synchronous_commit','wal_writer_delay','wal_writer_flush_after','commit_delay','commit_siblings','synchronous_standby_names','wal_sync_method') order by 1"
           name            |  setting  | unit |  context  
---------------------------+-----------+------+-----------
 commit_delay              | 0         |      | superuser
 commit_siblings           | 5         |      | user
 synchronous_commit        | on        |      | user
 synchronous_standby_names |           |      | sighup
 wal_sync_method           | fdatasync |      | sighup
 wal_writer_delay          | 200       | ms   | sighup
 wal_writer_flush_after    | 128       | 8kB  | sighup
(7 rows)
```

`synchronous_commit` is the one setting in the group that an ordinary session can change for itself, and it is the one that decides whether `COMMIT` returns before or after the log record for it is on the disk. Counting the difference needs nothing more than the statistics.

```console runnable
$ psql -tAq -c "select pg_stat_reset_shared('io')"
```

```console runnable
$ psql -c 'set synchronous_commit = on' -c 'do $$ begin for i in 1..300 loop insert into s1 values (i); commit; end loop; end $$'
SET
DO
```

Three hundred commits, each one its own transaction.

```console runnable
$ psql -tAq -c "select sum(fsyncs) from pg_stat_io where object = 'wal'"
300
```

Three hundred fsyncs. One per commit, which is the whole of the guarantee: when the client is told the transaction committed, the record is durable.

```console runnable
$ psql -tAq -c "select pg_stat_reset_shared('io')"
```

```console runnable
$ psql -c 'set synchronous_commit = off' -c 'do $$ begin for i in 1..300 loop insert into s1 values (i); commit; end loop; end $$'
SET
DO
```

```console runnable
$ psql -tAq -c "select sum(fsyncs) < 10 as under_ten from pg_stat_io where object = 'wal'"
t
```

Fewer than ten, and usually zero or one. The three hundred commits returned without waiting for anything, and the log writer flushed what had accumulated on its own schedule, which is `wal_writer_delay` and is two hundred milliseconds.

```console runnable
$ psql -tAq -c "select count(*) from s1"
600
```

The rows are all there, and they are all there on a cluster that did not crash. What `synchronous_commit = off` risks is the window between a commit returning and the log writer flushing: if the machine loses power inside it, those transactions are gone, and nothing else is. The database is not corrupted, no other transaction is affected, and recovery is clean. That is a very different failure from `fsync = off`, which is in the same category and is in a different class of danger, since it risks the data files and the log disagreeing in a way recovery cannot repair.

```console runnable
$ psql -tAq -c "select wal_buffers_full > 0 as buffers_ran_out from pg_stat_wal"
t
```

The buffer did run out during the load, which is what `wal_buffers_full` counts. A backend that fills the buffer has to write some of it out itself before it can carry on, and a number that climbs steadily under load is the signal to raise the buffer above the computed four megabytes.

## Full pages, and why the log is bigger than the changes

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('full_page_writes','wal_compression','wal_log_hints','wal_init_zero','wal_recycle') order by 1"
       name       | setting |  context   
------------------+---------+------------
 full_page_writes | on      | sighup
 wal_compression  | off     | superuser
 wal_init_zero    | on      | superuser
 wal_log_hints    | off     | postmaster
 wal_recycle      | on      | superuser
(5 rows)
```

`full_page_writes` is the setting that makes the log bigger than the changes it describes, and it is the one people reach for when they see the size. The first time a page is written after a checkpoint, the whole eight kilobytes of it go into the log rather than just the bytes that changed. The reason is that a machine that stops during an eight kilobyte write to the data file can leave four kilobytes of the old page and four of the new, and no record of a change can repair that. A full image can.

The counter is in `pg_stat_wal`, so the effect is visible without reading a single byte of the log.

```console runnable
$ psql -c "checkpoint"
CHECKPOINT
```

```console runnable
$ A=$(psql -tAq -c "select wal_fpi from pg_stat_wal"); psql -c "update s1 set i = i + 1"; psql -tAq -c "select (select wal_fpi from pg_stat_wal) > $A as full_pages_logged"
UPDATE 600
t
```

Six hundred rows updated, and the full page counter moved. Now with the setting off.

```console runnable
$ psql -tAq -c "alter system set full_page_writes = off"; psql -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -tAq -c 'show full_page_writes')" = "off" ]; do sleep 0.2; done; psql -tAq -c "show full_page_writes"
off
```

```console runnable
$ psql -c "checkpoint"
CHECKPOINT
```

```console runnable
$ A=$(psql -tAq -c "select wal_fpi from pg_stat_wal"); psql -c "update s1 set i = i + 1"; psql -tAq -c "select (select wal_fpi from pg_stat_wal) > $A as full_pages_logged"
UPDATE 600
f
```

The same statement, the same checkpoint before it, and no full pages logged at all. The log for that update is a few kilobytes rather than the size of every page it touched.

That is the saving, and the price of it is a cluster that cannot be recovered from a crash that happens during a page write. Some filesystems and some storage make a page write atomic and the setting safe to turn off; on anything else it is the setting that keeps a crash recoverable. `wal_compression` is the honest version of the same idea: it compresses the full page images instead of removing them.

```console runnable
$ psql -tAq -c "alter system reset full_page_writes"; psql -tAq -c "select pg_reload_conf()"
t
```

## How long a segment is kept

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('min_wal_size','max_wal_size','wal_keep_size','max_slot_wal_keep_size') order by 1"
          name          | setting | unit | context 
------------------------+---------+------+---------
 max_slot_wal_keep_size | -1      | MB   | sighup
 max_wal_size           | 1024    | MB   | sighup
 min_wal_size           | 80      | MB   | sighup
 wal_keep_size          | 0       | MB   | sighup
(4 rows)
```

A segment that has been checkpointed and archived is no longer needed, and the server would like to reuse the file rather than delete it and create another. `min_wal_size` is how much it keeps around for reuse, `max_wal_size` is the amount of log that will accumulate before a checkpoint is triggered to let the oldest ones go, and the other two are reasons to keep a segment that is otherwise finished with.

```console runnable
$ ls pc/pg_wal | grep -c '^0'
2
```

```console runnable
$ psql -tAq -c "select pg_walfile_name(pg_current_wal_lsn())"
000000010000000000000002
```

Two segments on disk, and the current position is in the second of them. `wal_keep_size` is the blunt reason to keep more: a number of megabytes to hold on to regardless, so that a standby that falls behind can still catch up. A replication slot is the sharp version of the same thing, because the standby says how far it has got and the server keeps exactly that much.

```console runnable
$ psql -tAq -c "select slot_name from pg_create_physical_replication_slot('s_keep', true)"
s_keep
```

```console runnable
$ psql -c "select slot_name, slot_type, active, wal_status, safe_wal_size is not null as has_budget from pg_replication_slots"
 slot_name | slot_type | active | wal_status | has_budget 
-----------+-----------+--------+------------+------------
 s_keep    | physical  | f      | reserved   | f
(1 row)
```

The slot is not active, because nothing is connected to it, and the server is keeping every segment since it was created anyway. That is the hazard a slot carries, and it is the most common way a Postgres cluster fills its disk: a standby is decommissioned, its slot is left behind, and the log grows until there is no room left.

`max_slot_wal_keep_size` is the fence. It is minus one by default, which means no limit.

```console runnable
$ psql -tAq -c "alter system set max_slot_wal_keep_size = '32MB'"; psql -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -tAq -c 'show max_slot_wal_keep_size')" = "32MB" ]; do sleep 0.2; done; psql -tAq -c "show max_slot_wal_keep_size"
32MB
```

```console runnable
$ psql -tAq -c "select slot_name from pg_create_physical_replication_slot('s_lost', true)"
s_lost
```

```console runnable
$ psql -c "select slot_name, wal_status, safe_wal_size is not null as has_budget from pg_replication_slots order by 1"
 slot_name | wal_status | has_budget 
-----------+------------+------------
 s_keep    | reserved   | t
 s_lost    | reserved   | t
(2 rows)
```

Both slots now have a budget, because the setting is cluster wide rather than per slot, and the slot created before it was set is inside the fence too. Now generate more log than the budget allows.

```console runnable
$ for i in 1 2 3 4 5 6; do psql -tAq -c "create table g$i as select * from src" > /dev/null; psql -tAq -c "drop table g$i" > /dev/null; psql -tAq -c "checkpoint" > /dev/null; done; echo "six rounds of about 14 MB each"
six rounds of about 14 MB each
```

```console runnable
$ psql -c "select slot_name, wal_status, safe_wal_size is not null as has_budget from pg_replication_slots order by 1"
 slot_name | wal_status | has_budget 
-----------+------------+------------
 s_keep    | lost       | f
 s_lost    | lost       | f
(2 rows)
```

Both of them are `lost`, which is a one way door: a standby that tries to use an invalidated slot has to be rebuilt from a new base backup. What the cluster bought by that is its disk, and the log says so.

```console runnable
$ grep -m1 'invalidating obsolete replication slot' pc.log | sed -E 's/^[^]]+\] //'
LOG:  invalidating obsolete replication slot "s_keep"
```

```console runnable
$ grep -m1 'You might need' pc.log | sed -E 's/^[^]]+\] //'
HINT:  You might need to increase "max_slot_wal_keep_size".
```

Two lines, and the hint is the one to pay attention to in a real incident, because it is the server telling you which of the two bad outcomes it chose. [[replication]] is where the other side of this appears.

```console runnable
$ psql -tAq -c "select pg_drop_replication_slot('s_lost')"; psql -tAq -c "select pg_drop_replication_slot('s_keep')"
```

```console runnable
$ psql -tAq -c "alter system reset max_slot_wal_keep_size"; psql -tAq -c "select pg_reload_conf()"
t
```

The slots are gone and the fence is back to no limit.

```console runnable
$ ls pc/pg_wal | grep -c '^0'
4
```

Four segments now, against two before the six rounds. The directory grew while the slots held it and did not shrink back the moment they were dropped, because the files are kept for reuse up to `min_wal_size` and the shrinking happens at a checkpoint rather than at a drop.

## Archiving, which is the fourth reason

The last reason to keep a segment is that it has not been archived yet. Archiving is a copy of every finished segment into somewhere that is not the data directory, and it is what makes a base backup restorable to any moment after it rather than only to the moment it was taken.

```console runnable
$ mkdir -p arch
```

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ printf "archive_mode = on\narchive_command = 'test ! -f /home/learner/lab/wl/arch/%%f && cp %%p /home/learner/lab/wl/arch/%%f'\narchive_timeout = 60\n" >> pc/postgresql.conf
```

```console runnable
$ tail -3 pc/postgresql.conf
archive_mode = on
archive_command = 'test ! -f /home/learner/lab/wl/arch/%f && cp %p /home/learner/lab/wl/arch/%f'
archive_timeout = 60
```

Three lines, and the middle one is the whole of the interface. `archive_command` is a shell command with two substitutions: `%p` is the path of the segment to archive, relative to the data directory, and `%f` is its bare name. The command must return zero if and only if the segment is safely stored, and the test in front of the copy is there because the server may call the command again for a segment it already archived, and overwriting a good copy with a partial one is the one mistake this interface makes easy.

`archive_mode` is `postmaster` context, so it is a restart.

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5447 -k /home/learner/lab/wl" start | tail -1
server started
```

```console runnable
$ psql -tAq -c "select name, setting from pg_settings where name in ('archive_mode','archive_command','archive_library','archive_timeout') order by 1"
archive_command|test ! -f /home/learner/lab/wl/arch/%f && cp %p /home/learner/lab/wl/arch/%f
archive_library|
archive_mode|on
archive_timeout|60
```

`archive_library` is the alternative to a command: a module that does the same job inside the server, without a shell for each segment. It is empty here, which means the command is in charge.

A segment is archived when it is finished, so the quickest way to see one archived is to finish one.

```console runnable
$ psql -tAq -c "select pg_walfile_name(pg_switch_wal())"
000000010000000000000008
```

```console runnable
$ until [ "$(ls arch | wc -l)" -gt 0 ]; do sleep 0.2; done; ls arch
000000010000000000000008
```

```console runnable
$ psql -c "select archived_count > 0 as archived, failed_count, last_archived_wal is not null as has_last from pg_stat_archiver"
 archived | failed_count | has_last 
----------+--------------+----------
 t        |            0 | t
(1 row)
```

Rather than print counts that climb while the lesson is being read, those are booleans: something has been archived, nothing has failed, and there is a record of the last one. `archive_timeout` is sixty seconds in this file, and that is the setting that makes an idle cluster archive anyway, so that the gap between the last archived segment and the present never grows beyond a minute.

Now a command that fails.

```console runnable
$ psql -tAq -c "alter system set archive_command = 'false'"; psql -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -tAq -c 'show archive_command')" = "false" ]; do sleep 0.2; done; psql -tAq -c "select pg_walfile_name(pg_switch_wal())"
000000010000000000000009
```

```console runnable
$ N=0; until [ "$(psql -tAq -c 'select failed_count > 0 from pg_stat_archiver')" = "t" ] || [ "$N" -ge 60 ]; do sleep 0.5; N=$((N + 1)); done; psql -c "select failed_count > 0 as failing, last_failed_wal is not null as has_failed from pg_stat_archiver"
 failing | has_failed 
---------+------------
 t       | t
(1 row)
```

```console runnable
$ ls pc/pg_wal/archive_status | sed -E 's/^[0-9A-F]+\./SEGMENT./' | sort | uniq -c
      1 SEGMENT.done
      1 SEGMENT.ready
```

The marker file is the mechanism. Every finished segment gets a file in `archive_status`, named after the segment, with a suffix of `.ready`. The archiver walks that directory, runs the command for each ready segment and renames the marker to `.done` when the command returns zero. A failing command leaves the marker, so the segment is kept, and the server retries.

```console runnable
$ grep -m1 'archive command failed' pc.log | sed -E 's/^[^]]+\] //'
LOG:  archive command failed with exit code 1
```

It retries about once a second, forever, and the segment stays. That is the right behaviour, and it is also how a cluster with a broken archive command fills its disk. Fix the command and the backlog drains on its own.

```console runnable
$ psql -tAq -c "alter system reset archive_command"; psql -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(ls pc/pg_wal/archive_status | grep -c ready)" = "0" ]; do sleep 0.3; done; ls arch | wc -l
2
```

Two files in the archive: the one that worked first time and the one that waited for the command to be fixed.

## The logical level

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ echo "wal_level = logical" >> pc/postgresql.conf
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5447 -k /home/learner/lab/wl" start | tail -1
server started
```

```console runnable
$ psql -tAq -c "show wal_level"
logical
```

```console runnable
$ psql -tAq -c "select slot_name from pg_create_logical_replication_slot('s_log', 'pgoutput')"
s_log
```

```console runnable
$ psql -c "select slot_name, plugin, slot_type, two_phase, wal_status from pg_replication_slots"
 slot_name |  plugin  | slot_type | two_phase | wal_status 
-----------+----------+-----------+-----------+------------
 s_log     | pgoutput | logical   | f         | reserved
(1 row)
```

A logical slot names a plugin, and `pgoutput` is the one built into the server that native logical replication uses. The level matters because at `replica` the log identifies a changed row by its physical location, which is meaningless on a machine with different physical files, and at `logical` it carries the key of the row as well. That costs volume, and [[logical-decoding]] is where the rest of it lives.

```console runnable
$ psql -tAq -c "select pg_drop_replication_slot('s_log')"
```

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('summarize_wal','wal_summary_keep_time','max_wal_senders','max_replication_slots') order by 1"
         name          | setting |  context   
-----------------------+---------+------------
 max_replication_slots | 10      | postmaster
 max_wal_senders       | 10      | postmaster
 summarize_wal         | off     | sighup
 wal_summary_keep_time | 14400   | sighup
(4 rows)
```

`summarize_wal` is the newest member of the group. With it on, a background process writes a summary of which blocks each segment touched, which is what an incremental base backup reads instead of the blocks themselves.

## The same job in MySQL

MySQL writes two logs, not one, and they are owned by different parts of the server. InnoDB has a redo log, which is the same idea as the write ahead log: a record of page changes, written before the pages, replayed after a crash. The server above it has a binary log, which is a record of the changes as statements or as rows, and is what replication and point in time recovery read. A committing transaction may therefore be waiting for two fsyncs rather than one.

```console runnable
$ mysql -e "select @@innodb_flush_log_at_trx_commit, @@sync_binlog, @@innodb_flush_method"
@@innodb_flush_log_at_trx_commit	@@sync_binlog	@@innodb_flush_method
1	1	O_DIRECT
```

`innodb_flush_log_at_trx_commit` is `synchronous_commit` with three values rather than several. One is flush and sync at every commit, which is the durable setting. Two is write at every commit but sync once a second, so a crash of the server loses nothing and a crash of the machine loses up to a second. Zero does neither at commit. `sync_binlog` is the same question for the other log, and one means every commit.

```console runnable
$ mysql -e "select @@innodb_redo_log_capacity, @@innodb_log_buffer_size, @@innodb_log_writer_threads"
@@innodb_redo_log_capacity	@@innodb_log_buffer_size	@@innodb_log_writer_threads
33554432	67108864	1
```

The redo log is a fixed size rather than a stream of segments that come and go. `innodb_redo_log_capacity` is thirty two megabytes on this server, which is small, and a server that writes more than that between checkpoints will stall until the checkpoint catches up. There is no equivalent of `max_wal_size` as a trigger, because the capacity is the trigger.

```console runnable
$ mysql -e "select @@log_bin, @@log_bin_basename, @@max_binlog_size, @@binlog_expire_logs_seconds, @@binlog_format"
@@log_bin	@@log_bin_basename	@@max_binlog_size	@@binlog_expire_logs_seconds	@@binlog_format
1	/var/lib/mysql/binlog	104857600	2592000	ROW
```

```console runnable
$ mysql -e "select @@innodb_doublewrite, @@innodb_doublewrite_files"
@@innodb_doublewrite	@@innodb_doublewrite_files
ON	2
```

The doublewrite buffer is what `full_page_writes` is, moved out of the log and into two files of its own. Every page is written there first and then to its real home, so a torn write can always be repaired from the copy. It is on by default and it is the same trade: pages written twice, in exchange for a crash that cannot leave a half written page behind.

```console runnable
$ sudo ls /var/lib/mysql/#innodb_redo | wc -l
32
```

Thirty two files, which is the capacity divided into a fixed count. Postgres creates and recycles sixteen megabyte segments as it goes; InnoDB preallocates the lot and writes round them.

Counting the syncs works the same way here, because the server exposes the number.

```console runnable
$ mysql -NB -e "create database if not exists wl_db"; mysql wl_db -NB -e "drop table if exists w1; create table w1 (i int) engine=innodb"; echo "wl_db.w1 ready"
wl_db.w1 ready
```

```console runnable
$ seq 1 200 | sed 's/.*/insert into w1 values (&);/' > ins.sql; wc -l < ins.sql
200
```

```console runnable
$ A=$(mysql -NB -e "show global status like 'Innodb_os_log_fsyncs'" | cut -f2); mysql wl_db < ins.sql; B=$(mysql -NB -e "show global status like 'Innodb_os_log_fsyncs'" | cut -f2); echo "over 100 syncs for 200 commits: $([ $((B - A)) -gt 100 ] && echo yes || echo no)"
over 100 syncs for 200 commits: yes
```

Over a hundred syncs for two hundred commits, which is what the durable setting costs. The number is not exactly two hundred because the binary log is being synced as well and the two interleave.

```console runnable
$ mysql -e "set global innodb_flush_log_at_trx_commit = 2; select @@innodb_flush_log_at_trx_commit"
@@innodb_flush_log_at_trx_commit
2
```

```console runnable
$ A=$(mysql -NB -e "show global status like 'Innodb_os_log_fsyncs'" | cut -f2); mysql wl_db < ins.sql; B=$(mysql -NB -e "show global status like 'Innodb_os_log_fsyncs'" | cut -f2); echo "under 10 syncs for 200 commits: $([ $((B - A)) -lt 10 ] && echo yes || echo no)"
under 10 syncs for 200 commits: yes
```

```console runnable
$ mysql -e "set global innodb_flush_log_at_trx_commit = 1; select @@innodb_flush_log_at_trx_commit"
@@innodb_flush_log_at_trx_commit
1
```

Almost none. This is the single biggest knob in MySQL performance tuning and the single most common piece of bad advice, because the two next to each other look like a small change and a large one, and the thing that is given up is the last second of committed transactions.

```console runnable
$ mysql wl_db -e "select count(*) from w1"
count(*)
400
```

```console runnable
$ mysql -NB -e "drop database wl_db"
```

Worth noticing while that was happening: `innodb_flush_log_at_trx_commit` is a global variable with no session value at all, so one connection changing it changes the durability of every other connection on the server. The Postgres equivalent is per session, and a bulk load can be fast without the rest of the application becoming unsafe for the duration.

## And in SQLite

```console runnable
$ rm -f wl.db wl.db-wal wl.db-shm; sqlite3 wl.db "create table t (a integer)"; echo "made wl.db"
made wl.db
```

```console runnable
$ sqlite3 wl.db "pragma journal_mode; pragma synchronous; pragma wal_autocheckpoint; pragma journal_size_limit"
delete
2
1000
-1
```

Four pragmas and four answers. The default journal is `delete`, which is the rollback journal: before a page is changed, its old contents are written to a file beside the database, and a commit deletes that file. It is the opposite arrangement to a write ahead log, where the new contents are written to the side file and the database is updated later.

```console runnable
$ sqlite3 wl.db "pragma journal_mode = wal"
wal
```

```console runnable
$ sqlite3 wl.db "pragma journal_mode"
wal
```

The journal mode is the one pragma in this lesson that is stored in the database file rather than in the connection, so a second connection sees it too.

```console runnable
$ ls wl.db*
wl.db
```

The side file is not there, because nothing is connected. A write ahead log in SQLite exists only while a connection is open: the last connection to close checkpoints it and removes it.

```console runnable
$ printf '%s\n' ".output /dev/null" "insert into t select value from generate_series(1, 20000);" ".output stdout" ".shell ls -s wl.db wl.db-wal" "select 'rows ' || count(*) from t;" | sqlite3 wl.db
  8 wl.db
192 wl.db-wal
rows 20000
```

Inside a connection that has written, there it is, and it is bigger than the database, which tells you the whole of what a checkpoint is for.

```console runnable
$ ls wl.db*
wl.db
```

Gone again, on a clean close.

```console runnable
$ printf '%s\n' ".output /dev/null" "pragma wal_autocheckpoint = 0;" "insert into t select value from generate_series(1, 20000);" ".output stdout" ".shell ls -s wl.db-wal" "pragma wal_checkpoint(passive);" | sqlite3 wl.db
212 wl.db-wal
0|52|52
```

`wal_autocheckpoint` is the number of pages the log may reach before a commit also runs a checkpoint, and it is a thousand by default. Set to zero, it stops, and the log grows until something asks for a checkpoint by hand. The three numbers the checkpoint returns are whether it was blocked, how many pages were in the log, and how many of them it moved.

```console runnable
$ printf '%s\n' ".output /dev/null" "insert into t select value from generate_series(1, 20000);" ".output stdout" ".shell ls -s wl.db-wal" "pragma wal_checkpoint(truncate);" ".shell ls -s wl.db-wal" | sqlite3 wl.db
212 wl.db-wal
0|0|0
0 wl.db-wal
```

`truncate` is the mode that actually shortens the file. The plain one moves the pages into the database and leaves the file at its size, ready to be overwritten, which is the same reasoning as `min_wal_size`.

```console runnable
$ sqlite3 wl.db "pragma synchronous = normal; pragma synchronous"
1
```

```console runnable
$ sqlite3 wl.db "pragma synchronous"
2
```

`synchronous` is the durability setting, and it is a property of the connection, so the second one is back to the default. Two is `full`, which syncs at every commit; one is `normal`, which in write ahead log mode syncs at a checkpoint rather than at a commit and is the common choice; zero trusts the operating system entirely.

```console runnable
$ sqlite3 wl.db "pragma journal_mode = delete"
delete
```

```console runnable
$ ls wl.db*
wl.db
```

## What to remember

`wal_level` decides what the log is good for, not just how big it is: `minimal` can only recover a crash, `replica` can feed a backup and a standby, and `logical` can feed a decoder.

A cluster set to `minimal` will not start unless `max_wal_senders` is zero as well, and both of them need a restart.

Data checksums mean the first read of a page after a checkpoint can write a full page image to the log, so a measurement repeated once is worth more than a measurement taken once.

`synchronous_commit = off` risks the last fraction of a second of committed transactions and nothing else, while `fsync = off` risks the whole cluster.

`full_page_writes` is why the log is bigger than the changes, and the images are what makes a crash during a page write recoverable.

Four things keep a segment: the checkpoint has not passed it, `wal_keep_size` covers it, a replication slot needs it, or the archiver has not archived it yet.

An abandoned replication slot is the most common way a cluster fills its disk, and `max_slot_wal_keep_size` is the fence that chooses the disk over the standby.

An `archive_command` must return zero only when the segment is safely stored, and a failing one leaves the `.ready` marker in place so the segment is kept and retried.

MySQL has two logs and two durability settings, and `innodb_flush_log_at_trx_commit` is global, so one session changing it changes the guarantee for everyone.

SQLite keeps its write ahead log only while a connection is open, stores the journal mode in the file and the synchronous level in the connection.

```quiz
id: wl-q1
question: A cluster is set to wal_level = minimal and refuses to start. What else has to change?
options:
  - text: max_wal_senders has to be zero, because streaming needs a log a standby can follow.
    correct: true
  - text: archive_mode has to be off, because archiving needs full records.
    why: Archiving is refused at minimal too, but the message in the log names the senders, and a default cluster has ten of those and archiving off.
  - text: Nothing. The level can be lowered on its own with a reload.
    why: It is postmaster context, so it needs a restart, and on a default cluster that restart fails.
  - text: wal_buffers has to be raised, since minimal writes larger records.
    why: Minimal writes fewer records, not larger ones, and the buffer is unrelated.
explain: the level and the sender count have to agree, and the server checks it at startup rather than letting a standby discover it later
```

```quiz
id: wl-q2
question: The same CREATE TABLE AS is measured twice at wal_level = minimal. The first writes nine megabytes and the second writes a tenth of one. Why?
options:
  - text: The first read of the source table set hint bits on every page, and with data checksums on each of those pages was logged in full.
    correct: true
  - text: The second one was served from the cache, so no pages were read.
    why: Reading does not write the log. What was logged was the change the read made to the pages it read.
  - text: The first run included the checkpoint before it.
    why: The measurement starts after the checkpoint, and a checkpoint writes data files rather than a log record of that size.
  - text: minimal only skips logging from the second statement in a session onwards.
    why: There is no such rule. The skip depends on the relation being created in the same transaction, which was true both times.
explain: a measurement of log volume taken once is a measurement of the hint bits as much as of the statement, and repeating it is the cheapest way to separate them
```

```quiz
id: wl-q3
question: What does synchronous_commit = off put at risk?
options:
  - text: The most recently committed transactions, for the length of the flush delay, and nothing else.
    correct: true
  - text: The consistency of the data files, since pages may be written without a log record.
    why: That is fsync = off. The log records are still written in order, they are just not synced at the moment of the commit.
  - text: Nothing at all, since the log writer flushes them anyway.
    why: It flushes them shortly afterwards. A machine that stops inside that window loses them.
  - text: Every transaction in the session, because the session is no longer transactional.
    why: The transactions are as atomic and as isolated as before. Only the durability of the last few is given up.
explain: this is the one unsafe setting whose failure mode is bounded and clean, which is why it is reasonable for a bulk load and not for a ledger
```

```quiz
id: wl-q4
question: Why is the write ahead log bigger than the changes recorded in it?
options:
  - text: The first write to each page after a checkpoint logs the whole page, so that a torn write can be repaired.
    correct: true
  - text: Each record carries a copy of the row before and after the change.
    why: That is a logical log. The physical log records the change to the page, which is usually far smaller than the row.
  - text: The log is padded to the segment size.
    why: Segments are a fixed size, but the records inside them are not padded out to fill one.
  - text: Every record is written twice, once for the log and once for the archive.
    why: The archive copies finished segments. Nothing is written twice inside the log.
explain: full page images are the cost of crash recovery on storage where an eight kilobyte write is not atomic, and the counter for them is in pg_stat_wal
```

```quiz
id: wl-q5
question: A cluster has filled its disk with segments in pg_wal. Which of these is the most likely cause?
options:
  - text: A replication slot left behind by a standby that no longer exists.
    correct: true
  - text: max_wal_size set too low, so checkpoints never complete.
    why: A low max_wal_size makes checkpoints more frequent, which keeps fewer segments rather than more.
  - text: min_wal_size set too low, so segments are not recycled.
    why: That only decides how many empty files are kept for reuse. It cannot grow the directory beyond what is needed.
  - text: wal_level set to logical, which doubles the volume.
    why: Logical does increase the volume, but the segments are still released once checkpointed and archived.
explain: a slot keeps every segment since its restart position forever, and the fence against it is max_slot_wal_keep_size
```

```quiz
id: wl-q6
question: What does a wal_status of lost mean for a replication slot?
options:
  - text: The segments it needed have been removed, so the standby using it has to be rebuilt from a new base backup.
    correct: true
  - text: The slot was dropped and the row is left over.
    why: A dropped slot has no row at all. This one still exists and still has a name.
  - text: The standby disconnected, and the status returns to reserved when it comes back.
    why: Disconnecting sets active to false. The status is about the segments, not the connection.
  - text: The server will recreate the missing segments from the archive on demand.
    why: Nothing restores a segment into pg_wal for a slot. The invalidation is a one way door.
explain: invalidation is the cluster choosing its disk over the standby, and the log records both the choice and the setting that caused it
```

```quiz
id: wl-q7
question: An archive_command copies the segment and returns zero even when the copy is partial. What is the consequence?
options:
  - text: The segment is marked done and removed, and the backup it belonged to can no longer be restored past that point.
    correct: true
  - text: Nothing, because the server verifies the copy afterwards.
    why: The server verifies nothing. The exit status is the whole of the contract.
  - text: The archiver will retry it anyway at the next checkpoint.
    why: It retries only while the command keeps failing. A zero means finished.
  - text: The segment is kept, since the marker is only renamed on a successful restore.
    why: The marker is renamed on a zero exit status from the command, and restoring happens much later if at all.
explain: the exit status is a promise about durability, which is why a real archive command tests, copies to a temporary name and renames
```

```quiz
id: wl-q8
question: Which statement about innodb_flush_log_at_trx_commit is true?
options:
  - text: It is global only, so one connection changing it changes the durability guarantee for every connection.
    correct: true
  - text: It is a session variable, like the Postgres equivalent.
    why: Postgres has synchronous_commit per session. This one has no session scope at all.
  - text: Setting it to two turns the redo log off.
    why: Two still writes the log at every commit. It syncs once a second instead of at each commit.
  - text: It also controls the binary log, so sync_binlog is redundant.
    why: They are two separate logs with two separate settings, and a durable server sets both to one.
explain: the two logs and the two settings are the shape of MySQL durability, and the scope of the setting is the operational difference from Postgres
```

```quiz
id: wl-q9
question: An SQLite database in write ahead log mode is closed cleanly. What happens to the side file?
options:
  - text: The last connection to close checkpoints it and removes it, so only the database file is left.
    correct: true
  - text: It stays, because the journal mode is stored in the database file.
    why: The mode is stored in the file and survives, but the side file itself does not.
  - text: It stays until wal_autocheckpoint is reached.
    why: That threshold triggers a checkpoint during use. Closing the last connection checkpoints regardless.
  - text: It is renamed to a rollback journal.
    why: The two journal kinds are different mechanisms, and switching between them is an explicit pragma.
explain: the side file existing only while a connection is open is why a listing of the directory after the fact shows nothing, and why the proof has to be taken from inside a connection
```

```task
id: wl-level
title: "What the level costs"
goal: |
  Build a cluster of your own on port 5448 and measure what `wal_level` is worth. Make a table of two hundred thousand rows holding an integer and a short string, and write four files.

  1. `refuse.txt` -- one line, the sentence the server logs when the cluster is set to `wal_level = minimal` with the sender count left alone, starting at the word `WAL`.
  2. `small.txt` -- one line, whether a second copy of the table made in one statement at `minimal` writes less than a megabyte of log.
  3. `big.txt` -- one line, the log written by the same statement at the default level, in megabytes rounded to one decimal, with ` MB` after it.
  4. `skip.txt` -- one line, the name, value and unit of the setting below which a relation is logged normally even at `minimal`, separated by vertical bars.
folder: /home/learner/lab/wl-lab/level
setup: |
  mkdir -p /home/learner/lab/wl-lab/level
  rm -f /home/learner/lab/wl-lab/level/refuse.txt /home/learner/lab/wl-lab/level/small.txt /home/learner/lab/wl-lab/level/big.txt /home/learner/lab/wl-lab/level/skip.txt
hints:
  - 'Switch autovacuum off in the new cluster so nothing writes log behind the measurement.'
  - 'grep -o starting at the word WAL trims the timestamp and the severity off the log line.'
  - 'Measure the second copy, not the first: the first one logs a full image of every page it reads.'
  - 'The difference between two log positions subtracts as a number of bytes.'
checks:
  - name: the level the senders refuse
    run: cd /home/learner/lab/wl-lab/level && test -s refuse.txt && cat refuse.txt
    expect: |
      WAL streaming ("max_wal_senders" > 0) requires "wal_level" to be "replica" or "logical"
  - name: what minimal skips
    run: cd /home/learner/lab/wl-lab/level && test -s small.txt && cat small.txt
    expect: |
      t
  - name: what replica costs
    run: cd /home/learner/lab/wl-lab/level && test -s big.txt && cat big.txt
    expect: |
      13.9 MB
  - name: the floor under the skip
    run: cd /home/learner/lab/wl-lab/level && test -s skip.txt && cat skip.txt
    expect: |
      wal_skip_threshold|2048|kB
timeout: 300
solution: |
  cd /home/learner/lab/wl-lab/level
  rm -f refuse.txt small.txt big.txt skip.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/wl-lab/level
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  echo "wal_level = minimal" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5448 -k $T" start > /dev/null 2>&1
  grep -o "WAL streaming .*" pg.log | head -1 > refuse.txt
  echo "max_wal_senders = 0" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5448 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5448 PGDATABASE=postgres
  psql -q -c "create table src as select g i, 'row ' || g s from generate_series(1, 200000) g" > /dev/null
  psql -q -c "checkpoint" > /dev/null
  psql -q -c "create table c1 as select * from src" > /dev/null
  psql -q -c "drop table c1" > /dev/null
  psql -q -c "checkpoint" > /dev/null
  A=$(psql -tAq -c "select pg_current_wal_lsn()")
  psql -q -c "create table c1 as select * from src" > /dev/null
  psql -tAq -c "select (pg_current_wal_lsn() - '$A') < 1024 * 1024" > small.txt
  psql -q -c "drop table c1" > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
  sed -i '/^wal_level = minimal/d;/^max_wal_senders = 0/d' pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5448 -k $T" start > /dev/null
  psql -q -c "checkpoint" > /dev/null
  A=$(psql -tAq -c "select pg_current_wal_lsn()")
  psql -q -c "create table c1 as select * from src" > /dev/null
  psql -tAq -c "select round((pg_current_wal_lsn() - '$A') / 1024.0 / 1024, 1) || ' MB'" > big.txt
  psql -tAq -c "select name || '|' || setting || '|' || unit from pg_settings where name = 'wal_skip_threshold'" > skip.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: wl-sync
title: "Counting the syncs"
goal: |
  On a cluster of your own on port 5448, count what durability costs. Write four files.

  1. `on.txt` -- one line, the number of log fsyncs recorded for two hundred commits made one at a time with `synchronous_commit` left alone, counted from a reset of the shared statistics.
  2. `off.txt` -- one line, whether the same two hundred commits with it off cost fewer than ten.
  3. `fpw.txt` -- two lines, whether the full page counter moved for an update of the same table after a checkpoint, first with `full_page_writes` on and then with it off.
  4. `ctx.txt` -- two lines, the context of `synchronous_commit` and of `full_page_writes`, in that order.
folder: /home/learner/lab/wl-lab/sync
setup: |
  mkdir -p /home/learner/lab/wl-lab/sync
  rm -f /home/learner/lab/wl-lab/sync/on.txt /home/learner/lab/wl-lab/sync/off.txt /home/learner/lab/wl-lab/sync/fpw.txt /home/learner/lab/wl-lab/sync/ctx.txt
hints:
  - 'A loop of single commits is a DO block with a commit inside it.'
  - 'The fsync counts are in pg_stat_io, under the object called wal.'
  - 'Switch autovacuum off so nothing else writes between the reset and the count.'
  - 'A reload has to be waited for, so poll show until the value changes rather than sleeping.'
checks:
  - name: one sync per commit
    run: cd /home/learner/lab/wl-lab/sync && test -s on.txt && cat on.txt
    expect: |
      200
  - name: and almost none without
    run: cd /home/learner/lab/wl-lab/sync && test -s off.txt && cat off.txt
    expect: |
      t
  - name: the full pages, and then none
    run: cd /home/learner/lab/wl-lab/sync && test -s fpw.txt && cat fpw.txt
    expect: |
      t
      f
  - name: who may set each one
    run: cd /home/learner/lab/wl-lab/sync && test -s ctx.txt && cat ctx.txt
    expect: |
      user
      sighup
timeout: 300
solution: |
  cd /home/learner/lab/wl-lab/sync
  rm -f on.txt off.txt fpw.txt ctx.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/wl-lab/sync
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5448 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5448 PGDATABASE=postgres
  psql -q -c "create table s1 (i int)" > /dev/null
  psql -tAq -c "select pg_stat_reset_shared('io')" > /dev/null
  psql -q -c 'do $$ begin for i in 1..200 loop insert into s1 values (i); commit; end loop; end $$' > /dev/null
  psql -tAq -c "select sum(fsyncs) from pg_stat_io where object = 'wal'" > on.txt
  psql -tAq -c "select pg_stat_reset_shared('io')" > /dev/null
  psql -q -c 'set synchronous_commit = off' -c 'do $$ begin for i in 1..200 loop insert into s1 values (i); commit; end loop; end $$' > /dev/null
  psql -tAq -c "select sum(fsyncs) < 10 from pg_stat_io where object = 'wal'" > off.txt
  psql -q -c "checkpoint" > /dev/null
  A=$(psql -tAq -c "select wal_fpi from pg_stat_wal")
  psql -q -c "update s1 set i = i + 1" > /dev/null
  psql -tAq -c "select (select wal_fpi from pg_stat_wal) > $A" > fpw.txt
  psql -tAq -c "alter system set full_page_writes = off" > /dev/null
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  until [ "$(psql -tAq -c 'show full_page_writes')" = "off" ]; do sleep 0.2; done
  psql -q -c "checkpoint" > /dev/null
  A=$(psql -tAq -c "select wal_fpi from pg_stat_wal")
  psql -q -c "update s1 set i = i + 1" > /dev/null
  psql -tAq -c "select (select wal_fpi from pg_stat_wal) > $A" >> fpw.txt
  psql -tAq -c "select context from pg_settings where name = 'synchronous_commit'" > ctx.txt
  psql -tAq -c "select context from pg_settings where name = 'full_page_writes'" >> ctx.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: wl-keep
title: "Kept, lost and archived"
goal: |
  On a cluster of your own on port 5448 with `max_slot_wal_keep_size` set to thirty two megabytes and archiving on into a directory beside the data directory, show both reasons a segment is kept and what happens when each one gives way. Write four files.

  1. `status.txt` -- two lines, the status of a physical replication slot immediately after it is created and again after the cluster has written far more log than the fence allows.
  2. `hint.txt` -- one line, the hint the server logs when it invalidates the slot, starting at the word `You`.
  3. `arch.txt` -- one line, whether the segment finished by a log switch turns up in the archive directory under its own name.
  4. `fail.txt` -- one line, the sentence the server logs when the archive command is one that always fails, starting at the word `archive`.
folder: /home/learner/lab/wl-lab/keep
setup: |
  mkdir -p /home/learner/lab/wl-lab/keep
  rm -f /home/learner/lab/wl-lab/keep/status.txt /home/learner/lab/wl-lab/keep/hint.txt /home/learner/lab/wl-lab/keep/arch.txt /home/learner/lab/wl-lab/keep/fail.txt
hints:
  - 'A slot made with the reserve flag true has a position to defend from the moment it exists.'
  - 'Writing and dropping a large table several times with a checkpoint after each is the quickest way to burn through the fence.'
  - 'archive_mode needs a restart, and the command needs the two substitutions for the path and the name.'
  - 'Wait for the archived file to appear by name rather than sleeping a fixed time, and bound every wait so a race cannot hang the script.'
checks:
  - name: reserved, then lost
    run: cd /home/learner/lab/wl-lab/keep && test -s status.txt && cat status.txt
    expect: |
      reserved
      lost
  - name: what the server suggests
    run: cd /home/learner/lab/wl-lab/keep && test -s hint.txt && cat hint.txt
    expect: |
      You might need to increase "max_slot_wal_keep_size".
  - name: one segment archived
    run: cd /home/learner/lab/wl-lab/keep && test -s arch.txt && cat arch.txt
    expect: |
      t
  - name: and one that could not be
    run: cd /home/learner/lab/wl-lab/keep && test -s fail.txt && cat fail.txt
    expect: |
      archive command failed with exit code 1
timeout: 300
solution: |
  cd /home/learner/lab/wl-lab/keep
  rm -f status.txt hint.txt arch.txt fail.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log arch
  T=/home/learner/lab/wl-lab/keep
  mkdir -p arch
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  echo "max_slot_wal_keep_size = 32MB" >> pg/postgresql.conf
  printf "archive_mode = on\narchive_command = 'test ! -f $T/arch/%%f && cp %%p $T/arch/%%f'\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5448 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5448 PGDATABASE=postgres
  psql -q -c "create table src as select g i, 'row ' || g s from generate_series(1, 200000) g" > /dev/null
  psql -tAq -c "select slot_name from pg_create_physical_replication_slot('s1', true)" > /dev/null
  psql -tAq -c "select wal_status from pg_replication_slots where slot_name = 's1'" > status.txt
  for i in 1 2 3 4 5 6; do
    psql -tAq -c "create table g$i as select * from src" > /dev/null
    psql -tAq -c "drop table g$i" > /dev/null
    psql -tAq -c "checkpoint" > /dev/null
  done
  psql -tAq -c "select wal_status from pg_replication_slots where slot_name = 's1'" >> status.txt
  grep -o "You might need .*" pg.log | head -1 > hint.txt
  W=$(psql -tAq -c "select pg_walfile_name(pg_switch_wal())")
  N=0
  until [ -f "arch/$W" ] || [ "$N" -ge 100 ]; do sleep 0.3; N=$((N + 1)); done
  if [ -f "arch/$W" ]; then echo t > arch.txt; else echo "missing $W" > arch.txt; fi
  psql -tAq -c "alter system set archive_command = 'false'" > /dev/null
  psql -tAq -c "select pg_reload_conf()" > /dev/null
  until [ "$(psql -tAq -c 'show archive_command')" = "false" ]; do sleep 0.2; done
  N=0
  until [ "$(psql -tAq -c 'select failed_count > 0 from pg_stat_archiver')" = "t" ] || [ "$N" -ge 5 ]; do
    psql -tAq -c "select pg_switch_wal()" > /dev/null
    M=0
    until [ "$(psql -tAq -c 'select failed_count > 0 from pg_stat_archiver')" = "t" ] || [ "$M" -ge 20 ]; do sleep 0.5; M=$((M + 1)); done
    N=$((N + 1))
  done
  grep -o "archive command failed .*" pg.log | head -1 > fail.txt
  psql -tAq -c "select pg_drop_replication_slot('s1')" > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
```
