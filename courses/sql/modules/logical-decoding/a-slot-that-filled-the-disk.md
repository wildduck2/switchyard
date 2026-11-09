---
id: a-slot-that-filled-the-disk
title: "A slot that filled the disk"
summary: "Watch an unread slot hold the write-ahead log until the disk would have filled, bound it with a setting, and read what the server says when it gives up on it."
minutes: 50
objectives:
  - "Measure how much log an unread slot holds back, and where that log is"
  - "Say what each of the four values of wal_status means, and which one is the end"
  - "Bound a slot with max_slot_wal_keep_size and an idle timeout, and read what the server logs when it invalidates one"
  - "Tell the refusal to drop an active slot from the refusal to read an invalidated one, and know what to do about each"
  - "Compare it with a binary log bounded by a timer that nothing protects, and with a reader that holds a log open by reading"
---

The first lesson in this module measured the two things a slot holds back: a part of the write-ahead log, and some dead rows in the catalog. Every lesson since has created slots and mostly dropped them. This one is about the slot that nobody dropped.

It is the most common way a Postgres server runs out of disk, and the shape of the failure is always the same. Something created a slot, the thing that was going to read it never ran or stopped running, and the server did exactly what a slot asks of it: it kept every log file from the slot's position onwards, for as long as the slot existed, through checkpoints and restarts, until the file system filled up and the server stopped accepting writes.

There are two settings that put a floor under that, and both of them work by giving up on the slot. That is the trade this lesson is about: a slot either protects the log of a consumer that may come back, or it does not, and there is no third option where the log is both reclaimed and still available.

The lab is one cluster under /home/learner/lab/fd on port 5988 at the logical log level, built with one-megabyte log segments on purpose so that the arithmetic is visible in a file listing rather than needing a hundred megabytes of writes. It has a database shop with a table orders and a table filler, which exists to produce log. After that there is the course MySQL server and a second instance of my own, where the same disk fills for the opposite reason, and a SQLite file under lite.

## The settings that decide it

```console runnable
$ psql -w -p 5988 -d shop -c "select name, setting, unit, context from pg_settings where name in ('max_slot_wal_keep_size','wal_keep_size','idle_replication_slot_timeout','min_wal_size','max_wal_size','max_replication_slots') order by name"
             name              | setting | unit |  context   
-------------------------------+---------+------+------------
 idle_replication_slot_timeout | 0       | s    | sighup
 max_replication_slots         | 10      |      | postmaster
 max_slot_wal_keep_size        | -1      | MB   | sighup
 max_wal_size                  | 8       | MB   | sighup
 min_wal_size                  | 4       | MB   | sighup
 wal_keep_size                 | 0       | MB   | sighup
(6 rows)
```

Six settings, in three pairs. The first pair is about checkpoints: the server aims to keep the log between those two sizes, and everything in this lesson is about what overrides that. The second pair is the two ways a slot can be given up on, both of them off by default, both of them a reload. The last is the number of slots, which the second lesson in this module hit on purpose.

Two things to notice about the defaults. A slot may hold back an unlimited amount of log, and a slot that nothing has read for a thousand years is still a slot. Neither default is wrong, but together they are why the failure this lesson is about happens at all.

```console runnable
$ psql -w -p 5988 -d shop -tAc "select current_setting('wal_segment_size')"
1MB
```

One megabyte per segment, where a normal cluster uses sixteen. Every file count below is therefore a count of megabytes, which is the only reason this lab fits in a lesson.

## What a slot has to say about itself

```console runnable
$ psql -w -p 5988 -d shop -c "select count(*) as columns from pg_attribute where attrelid = 'pg_replication_slots'::regclass and attnum > 0"
 columns 
---------
      21
(1 row)
```

```console runnable
$ psql -w -p 5988 -d shop -tAc "select string_agg(attname, ' ' order by attnum) from pg_attribute where attrelid = 'pg_replication_slots'::regclass and attnum > 0"
slot_name plugin slot_type datoid database temporary active active_pid xmin catalog_xmin restart_lsn confirmed_flush_lsn wal_status safe_wal_size two_phase two_phase_at inactive_since conflicting invalidation_reason failover synced
```

Twenty-one columns, and six of them are this lesson. The restart position is the oldest record the decoder might need and therefore the oldest file the server may not delete. The status word summarises how that position stands against the two limits. The safe size says how much more log may be written before the slot is in trouble. The active flag and the process id say whether anything is reading it. The time since it was last read answers the question a human actually has, which is whether this slot was abandoned an hour ago or in March. And the invalidation reason is what the server fills in when it has given up.

## A slot nobody is reading

```console runnable
$ psql -w -p 5988 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('feed','test_decoding')"
feed
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "insert into orders values (1, 10.00)"
```

```console runnable
$ psql -w -p 5988 -d shop -c "select slot_name, active, wal_status, safe_wal_size is null as no_limit, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 1024 as behind_under_a_kb from pg_replication_slots"
 slot_name | active | wal_status | no_limit | behind_under_a_kb 
-----------+--------+------------+----------+-------------------
 feed      | f      | reserved   | t        | t
(1 row)
```

A new slot with one small transaction behind it. The status is reserved, which means the position it needs is inside what the server was going to keep anyway. The safe size is null, which here means there is no limit to be safe against rather than that nothing is known. And the slot is less than a kilobyte behind the end of the log.

```console runnable
$ psql -w -p 5988 -d shop -tAc "select count(*) from pg_ls_waldir() where name like '0%'"
8
```

Eight files, which is a cluster doing nothing in particular.

## Twenty megabytes later

Now the consumer does not run, and the database carries on.

```console runnable
$ psql -w -q -p 5988 -d shop -c "insert into filler select i, repeat('x', 900) from generate_series(1, 20000) i"
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "checkpoint"
```

The checkpoint is the important part. A checkpoint is when the server decides which log files it no longer needs, which [[durability-and-recovery]] went through, and without one nothing would have been reclaimed anyway.

```console runnable
$ psql -w -p 5988 -d shop -tAc "select count(*) from pg_ls_waldir() where name like '0%'"
21
```

```console runnable
$ psql -w -p 5988 -d shop -c "select wal_status, round(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) / 1024.0 / 1024, 0) as behind_mb from pg_replication_slots"
 wal_status | behind_mb 
------------+-----------
 extended   |        20
(1 row)
```

```console runnable
$ du -sm /home/learner/lab/fd/p1/pg_wal
22	/home/learner/lab/fd/p1/pg_wal
```

That is the whole lesson in three readings. Twenty megabytes of changes were written, the slot's position did not move because nothing read it, and the log the server would otherwise have recycled is still on disk. The status word changed from reserved to extended, which means the position is now outside what a checkpoint would have kept and is being kept because of the slot.

Nothing is wrong yet, and nothing will say that anything is wrong. This is a slot working exactly as designed, and the only difference between this and a full disk is how long it is left.

## The oldest segment it needs

```console runnable
$ psql -w -p 5988 -d shop -c "select pg_walfile_name(restart_lsn) as oldest_needed, (select count(*) from pg_ls_dir('pg_wal') f where f = pg_walfile_name(restart_lsn)) as present from pg_replication_slots"
      oldest_needed       | present 
--------------------------+---------
 00000001000000000000000C |       1
(1 row)
```

The slot's position names a file, and that file is still there. That is the mechanism in one line: a slot is not a copy of anything, it is a position, and what it costs is every file from that position onwards.

## The query worth keeping

```console runnable
$ psql -w -p 5988 -d shop -c "select slot_name, active, wal_status, round(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) / 1024.0 / 1024, 0) as behind_mb, now() - inactive_since < interval '1 hour' as idle_recently from pg_replication_slots"
 slot_name | active | wal_status | behind_mb | idle_recently 
-----------+--------+------------+-----------+---------------
 feed      | f      | extended   |        20 | t
(1 row)
```

Five columns and one row per slot, and it belongs with everything [[monitoring]] collected, because it answers every question worth asking at three in the morning: whether anything is reading it, how far behind it is in megabytes, what the server thinks of that, and whether it was being read recently. The last column is the one people forget to look at, and it is usually the one that identifies the slot nobody meant to leave behind.

## The four words wal_status can say

Two of them have been measured. The other two need a limit, so here is one.

```console runnable
$ psql -w -p 5988 -d shop -c "alter system set max_slot_wal_keep_size = '8MB'"
ALTER SYSTEM
```

```console runnable
$ psql -w -p 5988 -d shop -tAc "select pg_reload_conf()"
t
```

```console runnable
$ psql -w -p 5988 -d shop -c "select name, setting, unit from pg_settings where name = 'max_slot_wal_keep_size'"
          name          | setting | unit 
------------------------+---------+------
 max_slot_wal_keep_size | 8       | MB
(1 row)
```

Eight megabytes, and a reload was enough, which matters: this is the one setting in the lesson that can be changed on a server that is already in trouble without restarting it.

```console runnable
$ psql -w -p 5988 -d shop -c "select wal_status, round(safe_wal_size / 1024.0 / 1024, 0) as safe_mb from pg_replication_slots"
 wal_status | safe_mb 
------------+---------
 unreserved |     -12
(1 row)
```

The third word, and a negative number. Unreserved means the slot's position is already beyond what the limit allows and the files have not been removed yet, which is the only moment at which this can be fixed without losing the slot. The safe size is how much more log may be written before that happens, so a negative value is the server saying the margin was used up some time ago.

That value is worth watching rather than the status word, because it goes negative before anything else changes and it is a number rather than a category.

## And then it is lost

```console runnable
$ psql -w -q -p 5988 -d shop -c "insert into filler select i, repeat('x', 900) from generate_series(20001, 40000) i"
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "checkpoint"
```

```console runnable
$ psql -w -p 5988 -d shop -c "select slot_name, wal_status, invalidation_reason, restart_lsn is null as no_position from pg_replication_slots"
 slot_name | wal_status | invalidation_reason | no_position 
-----------+------------+---------------------+-------------
 feed      | lost       | wal_removed         | t
(1 row)
```

The fourth word, and the reason. Lost means the files are gone, and the position is gone with them: the restart position reads null, because there is no longer any sense in which the slot knows where it was.

```console runnable
$ grep "invalidating obsolete" /home/learner/lab/fd/p1/pg.log
LOG:  invalidating obsolete replication slot "feed"
```

```console runnable
$ grep -A1 "invalidating obsolete" /home/learner/lab/fd/p1/pg.log | tail -1 | sed -E 's/restart_lsn 0\/[0-9A-F]+/restart_lsn <a position>/; s/by [0-9]+ bytes/by <a number of> bytes/'
DETAIL:  The slot's restart_lsn <a position> exceeds the limit by <a number of> bytes.
```

Two log lines, and both are worth recognising. The first names the slot, the second says by how much the limit was exceeded. This is the only warning anybody gets, it arrives after the fact, and it is a LOG rather than a WARNING, so a log level that hides notices will still show it.

```console runnable
$ psql -w -p 5988 -d shop -c "select count(*) from pg_logical_slot_peek_changes('feed', null, null)" 2>&1 | head -3
ERROR:  can no longer access replication slot "feed"
DETAIL:  This replication slot has been invalidated due to "wal_removed".
```

And the consumer's side of the same event. A reader that comes back finds an error rather than a gap, which is the right way round: being told the slot is unusable is much better than being handed changes with a hole in them.

```console runnable
$ psql -w -p 5988 -d shop -tAc "select count(*) from pg_ls_waldir() where name like '0%'"
8
```

```console runnable
$ du -sm /home/learner/lab/fd/p1/pg_wal
9	/home/learner/lab/fd/p1/pg_wal
```

The log is back to where it started. That is what the setting bought, and what it cost is the slot: there is no way to repair an invalidated slot, and the consumer has to be started again from a fresh copy of whatever it was tracking.

So the choice this setting offers is between a server that stops accepting writes and a consumer that has to be rebuilt. Which of those is better is a question about the application, which is why the default is neither.

## A lost slot after a restart

```console runnable
$ pg_ctl -D /home/learner/lab/fd/p1 -l /home/learner/lab/fd/p1/pg.log -m fast restart | tail -1
server started
```

```console runnable
$ until psql -w -p 5988 -d shop -c "select 1" > /dev/null 2>&1; do sleep 1; done; echo up
up
```

```console runnable
$ psql -w -p 5988 -d shop -c "select slot_name, wal_status, invalidation_reason from pg_replication_slots"
 slot_name | wal_status | invalidation_reason 
-----------+------------+---------------------
 feed      | lost       | wal_removed
(1 row)
```

Still lost, with the same reason, because the invalidation is written to disk with the slot rather than held in memory. A restart is the usual reaction to a server that has stopped accepting writes, and it is worth knowing that it neither fixes nor hides this.

```console runnable
$ psql -w -p 5988 -d shop -c "select pg_drop_replication_slot('feed')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

The drop works normally. An invalidated slot is an ordinary slot that cannot be read, and it still occupies one of the ten.

## The other way it happens

```console runnable
$ psql -w -p 5988 -d shop -c "alter system set max_slot_wal_keep_size = -1"
ALTER SYSTEM
```

```console runnable
$ psql -w -p 5988 -d shop -c "alter system set idle_replication_slot_timeout = '5s'"
ALTER SYSTEM
```

```console runnable
$ psql -w -p 5988 -d shop -tAc "select pg_reload_conf()"
t
```

The second limit, and the one that is new in PostgreSQL 18. It is a time rather than a size, and five seconds is absurd for anything real, which is exactly why it fits in a lesson.

```console runnable
$ psql -w -p 5988 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('idler','test_decoding')"
idler
```

```console runnable
$ sleep 8
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "checkpoint"
```

```console runnable
$ psql -w -p 5988 -d shop -c "select slot_name, wal_status, invalidation_reason from pg_replication_slots"
 slot_name | wal_status | invalidation_reason 
-----------+------------+---------------------
 idler     | lost       | idle_timeout
(1 row)
```

Same ending, different reason. Nothing was written during those eight seconds and no limit on size was in force; the slot was simply not read.

```console runnable
$ grep -A1 "invalidating obsolete" /home/learner/lab/fd/p1/pg.log | tail -1
DETAIL:  The slot's idle time of 8s exceeds the configured "idle_replication_slot_timeout" duration of 5s.
```

The detail line says it in the server's own words, with the idle time and the configured limit side by side.

```console runnable
$ psql -w -p 5988 -d shop -c "select count(*) from pg_logical_slot_peek_changes('idler', null, null)" 2>&1 | head -2
ERROR:  can no longer access replication slot "idler"
DETAIL:  This replication slot has been invalidated due to "idle_timeout".
```

And the consumer is told the same thing it was told before, with the reason changed.

This setting is the more useful of the two for the failure this lesson is about, because it catches the case the size limit cannot. A slot abandoned on a quiet server holds very little log and will sit there for years without ever exceeding a size limit, and then hold a month of log the first time somebody runs a bulk load. A timeout catches it while it is still cheap.

```console runnable
$ psql -w -p 5988 -d shop -c "select pg_drop_replication_slot('idler')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ psql -w -p 5988 -d shop -c "alter system set idle_replication_slot_timeout = 0"
ALTER SYSTEM
```

```console runnable
$ psql -w -p 5988 -d shop -tAc "select pg_reload_conf()"
t
```

## A physical slot is the same

Nothing in this lesson has been about logical decoding as such, which is worth proving.

```console runnable
$ psql -w -p 5988 -d shop -tAc "select slot_name from pg_create_physical_replication_slot('phys', true)"
phys
```

```console runnable
$ psql -w -p 5988 -d shop -c "select slot_name, slot_type, wal_status, database is null as no_db, plugin is null as no_plugin from pg_replication_slots"
 slot_name | slot_type | wal_status | no_db | no_plugin 
-----------+-----------+------------+-------+-----------
 phys      | physical  | reserved   | t     | t
(1 row)
```

A physical slot, with no database and no plugin, which is what the first lesson in this module said those two columns were for. The reserve argument is what makes it hold log from the moment it is created rather than from the moment a standby connects.

```console runnable
$ psql -w -q -p 5988 -d shop -c "insert into filler select i, repeat('x', 900) from generate_series(40001, 60000) i"
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "checkpoint"
```

```console runnable
$ psql -w -p 5988 -d shop -c "select slot_name, wal_status, invalidation_reason from pg_replication_slots"
 slot_name | wal_status | invalidation_reason 
-----------+------------+---------------------
 phys      | extended   | 
(1 row)
```

Extended, exactly as the logical slot was, and it would go the same way under the same limit. A slot is a slot: a standby that was decommissioned without dropping its slot fills a disk in precisely the same manner as an abandoned logical consumer, and the query from earlier in the lesson finds both.

```console runnable
$ psql -w -p 5988 -d shop -c "select pg_drop_replication_slot('phys')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

## The setting that is not about slots

There is one more way the server keeps log, and it is worth measuring because it is often confused with the others.

```console runnable
$ psql -w -p 5988 -d shop -c "alter system set wal_keep_size = '16MB'"
ALTER SYSTEM
```

```console runnable
$ psql -w -p 5988 -d shop -tAc "select pg_reload_conf()"
t
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "insert into filler select i, repeat('x', 900) from generate_series(60001, 90000) i"
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "checkpoint"
```

```console runnable
$ psql -w -p 5988 -d shop -c "select count(*) >= 16 as at_least_sixteen_kept, count(*) > 8 as more_than_a_checkpoint_would from pg_ls_waldir() where name like '0%'"
 at_least_sixteen_kept | more_than_a_checkpoint_would 
-----------------------+------------------------------
 t                     | t
(1 row)
```

At least sixteen files kept with no slot in existence anywhere, and more than a checkpoint on its own would have left. This setting is a flat amount of log kept for everybody, which is how a standby was given a chance to catch up before slots existed.

```console runnable
$ psql -w -p 5988 -d shop -c "alter system set wal_keep_size = 0"
ALTER SYSTEM
```

```console runnable
$ psql -w -p 5988 -d shop -tAc "select pg_reload_conf()"
t
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "insert into filler select i, repeat('x', 900) from generate_series(90001, 100000) i"
```

```console runnable
$ psql -w -q -p 5988 -d shop -c "checkpoint"
```

```console runnable
$ psql -w -p 5988 -d shop -tAc "select count(*) from pg_ls_waldir() where name like '0%'"
8
```

And back to eight with it turned off. The difference between this and a slot is the difference between a guess and a promise: this setting keeps a fixed amount whether anybody needs it or not, and a slot keeps exactly what one named consumer needs for as long as it needs it. The first cannot fill a disk and cannot guarantee anything; the second can do both.

## Dropping it, and the one time you cannot

```console runnable
$ psql -w -p 5988 -d shop -tAc "select slot_name from pg_create_logical_replication_slot('held','test_decoding')"
held
```

```console runnable
$ pg_recvlogical -h /home/learner/lab/fd -p 5988 -d shop -S held --start -f /home/learner/lab/fd/out.txt > /home/learner/lab/fd/recv.log 2>&1 < /dev/null &
```

```console runnable
$ until psql -w -A -t -p 5988 -d shop -c "select active from pg_replication_slots" | grep -q t; do sleep 1; done; echo attached
attached
```

```console runnable
$ psql -w -p 5988 -d shop -c "select slot_name, active, active_pid is not null as has_pid from pg_replication_slots"
 slot_name | active | has_pid 
-----------+--------+---------
 held      | t      | t
(1 row)
```

```console runnable
$ psql -w -p 5988 -d shop -c "select pg_drop_replication_slot('held')" 2>&1 | sed -E 's/PID [0-9]+/PID <a number>/' | head -2
ERROR:  replication slot "held" is active for PID <a number>
```

The refusal from the third lesson in this module, in the context where it matters most. The obvious reaction to a slot that is holding a disk's worth of log is to drop it, and if something is still attached the server will not let you, which is correct: that process may be a working consumer that is merely slow.

```console runnable
$ pkill -x pg_recvlogical; until psql -w -A -t -p 5988 -d shop -c "select active from pg_replication_slots" | grep -q f; do sleep 1; done; echo gone
gone
```

```console runnable
$ psql -w -p 5988 -d shop -c "select pg_drop_replication_slot('held')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ psql -w -p 5988 -d shop -tAc "select count(*) from pg_replication_slots"
0
```

Stop the consumer, then drop the slot. In that order, and never the other way round, because a slot dropped out from under a running consumer loses the position the consumer was relying on.

## The same job in MySQL

The same disk fills on a MySQL server, and almost nothing about it is the same.

```console runnable
$ mysql -e "select @@binlog_expire_logs_seconds, @@binlog_expire_logs_auto_purge, @@max_binlog_size"
@@binlog_expire_logs_seconds	@@binlog_expire_logs_auto_purge	@@max_binlog_size
2592000	1	104857600
```

```console runnable
$ mysql -e "show variables like 'binlog_space_limit'"; echo "exit $?"
exit 0
```

A month of binary log by default, purged automatically, in files of a hundred megabytes, and no setting at all that caps the total. The variable that would cap it does not exist in this version, which is the first half of the difference: there is no number here that says how much disk the log may use.

The second half is that nothing on the server knows that anybody is reading. That was the whole subject of the third lesson in this module, and here is what it costs.

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/fd/my/data --basedir=/usr > /home/learner/lab/fd/my/init.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --daemonize --datadir=/home/learner/lab/fd/my/data --basedir=/usr --port=3307 --socket=/home/learner/lab/fd/my/s.sock --pid-file=/home/learner/lab/fd/my/m.pid --log-error=/home/learner/lab/fd/my/err.log --server-id=11 --log-bin=/home/learner/lab/fd/my/binlog --max-binlog-size=4096 --mysqlx=0; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -e "select @@max_binlog_size, @@binlog_expire_logs_seconds"
@@max_binlog_size	@@binlog_expire_logs_seconds
4096	2592000
```

A second instance of my own, with four-kilobyte log files so that a handful of inserts rotates several times, and a replication account for a reader to use.

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -e "create user labrepl@'localhost' identified by 'labpass'"
```

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -e "grant replication slave on *.* to labrepl@'localhost'"
```

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -e "create database shop"
```

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -e "create table shop.filler (id int primary key auto_increment, pad varchar(900)) engine=innodb"
```

```console runnable
$ for N in 1 2 3 4 5 6 7 8 9 10 11 12; do mysql --socket=/home/learner/lab/fd/my/s.sock -u root -e "insert into shop.filler (pad) values (repeat('x', 900))"; done
```

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -NB -e "show binary logs" | awk '{print $1}'
binlog.000001
binlog.000002
binlog.000003
binlog.000004
```

Four files for twelve small transactions, which is the rotation working. Now a reader, which is the part Postgres would have refused to let go of.

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog --read-from-remote-server --host=127.0.0.1 --port=3307 --user=labrepl --get-server-public-key --verbose --stop-never binlog.000001 > /home/learner/lab/fd/my/reader.out 2> /home/learner/lab/fd/my/reader.err < /dev/null &
```

```console runnable
$ until mysql --socket=/home/learner/lab/fd/my/s.sock -u root -NB -e "select count(*) from information_schema.processlist where command = 'Binlog Dump'" | grep -q 1; do sleep 1; done; echo attached
attached
```

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -NB -e "select command, state from information_schema.processlist where command = 'Binlog Dump'"
Binlog Dump	Source has sent all binlog to replica; waiting for more updates
```

```console runnable
$ grep -c "^### INSERT" /home/learner/lab/fd/my/reader.out
12
```

The reader is attached, the server sees it as a dump thread waiting for more updates, and it has decoded all twelve rows out of the first file. From the server's side that is a client with a connection and nothing else: no position, no record, nothing that has to be kept for it.

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -e "purge binary logs to 'binlog.000004'"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/fd/my/s.sock -u root -NB -e "show binary logs" | awk '{print $1}'
binlog.000004
```

The purge removed three files while a reader was connected and reading from the first of them, and succeeded without a word. Postgres refused the same request four sections ago and named the process holding the slot.

```console runnable
$ grep -c . /home/learner/lab/fd/my/reader.err
0
```

The reader did not notice either, and it would not: it had already read the file, and nothing tells it that the copy on disk is gone. A reader that had been slower, or that started afterwards, is the one that finds out.

```console runnable
$ pkill -x mysqlbinlog; echo "stopped"
stopped
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog --read-from-remote-server --host=127.0.0.1 --port=3307 --user=labrepl --get-server-public-key binlog.000001 2>&1 | head -1
ERROR: Got error reading packet from server: Could not find first log file name in binary log index file
```

Which is the same failure as an invalidated slot, arriving the same way, with one difference that is the whole point. In Postgres the file was removed because somebody set a limit and the server decided the slot had used it up, and the slot is marked so the reason survives. In MySQL the file was removed because somebody asked, or because a timer expired, and there is nothing anywhere to say that a reader needed it.

```console runnable
$ mysqladmin --socket=/home/learner/lab/fd/my/s.sock -u root shutdown; echo "exit $?"
exit 0
```

So the two engines fail in opposite directions from the same cause. Postgres knows where every consumer is, so it can protect their log and fill its own disk doing so. MySQL knows nothing about its consumers, so its disk is bounded by a timer that is never wrong about disk and is often wrong about readers. Neither arrangement can be safe for both at once, and the setting that reconciles them in Postgres is the one this lesson spent its middle on.

## And in SQLite

There is no slot here and nothing resembling a consumer, and the same thing happens anyway, for a reason worth seeing.

```console runnable
$ cd /home/learner/lab/fd/lite
```

```console runnable
$ sqlite3 app.db "pragma journal_mode = wal" "pragma wal_autocheckpoint" "pragma journal_size_limit"
wal
1000
-1
```

A write-ahead log that is checkpointed automatically once it reaches a thousand pages, and no limit at all on how large the file may become. Those two together are the same pair of defaults the lesson opened with.

```console runnable
$ cat /var/tmp/fd-wal.py
import os
import sqlite3

db = "app.db"
reader = sqlite3.connect(db, isolation_level=None)
reader.execute("pragma journal_mode = wal")
reader.execute("create table if not exists t (id integer primary key, pad text)")

reader.execute("begin")
reader.execute("select count(*) from t").fetchone()

writer = sqlite3.connect(db, isolation_level=None)
writer.execute("begin")
writer.executemany("insert into t (pad) values (?)", [("x" * 400,) for _ in range(20000)])
writer.execute("commit")

size = os.path.getsize(db + "-wal")
print("wal over a megabyte" if size > 1000000 else "wal still small")
print("checkpoint while the reader is open:", writer.execute("pragma wal_checkpoint(truncate)").fetchone()[0])

reader.execute("commit")
print("checkpoint once the reader has gone:", writer.execute("pragma wal_checkpoint(truncate)").fetchone()[0])
print("wal is now", os.path.getsize(db + "-wal"), "bytes")
```

```console runnable
$ python3 /var/tmp/fd-wal.py
wal over a megabyte
checkpoint while the reader is open: 1
checkpoint once the reader has gone: 0
wal is now 0 bytes
```

Four lines, and the second is the one that matters. A checkpoint moves pages out of the log and into the database file, and it may only move pages that no open reader still needs. One connection sat in a read transaction while another wrote eight megabytes, and the checkpoint came back busy: the log could not be reclaimed, because somebody was still reading from a snapshot that depends on it.

Let go of the reader and the same checkpoint succeeds and truncates the file to nothing.

That is a slot, built out of nothing but a transaction. The reader is not registered anywhere, nothing was configured, and no process holds a position on disk, but for as long as that read transaction is open the log cannot be reclaimed and the file grows without limit. A long-running report against a busy SQLite database fills a disk by exactly the mechanism this lesson has been about, and the fix is the same one: find the reader and deal with it.

The difference is what happens when nobody does. Postgres can be told to give up on the consumer and keep the server. SQLite cannot: there is no limit to set and no equivalent of invalidation, so the log grows until the reader finishes or something fails.

## What to remember

A slot is a position, not a copy. What it costs is every log file from that position onwards, kept through checkpoints and restarts for as long as the slot exists.

An unread slot shows no symptom until the disk is full. The status word goes from reserved to extended the moment the position is outside what a checkpoint would keep, and nothing warns anybody.

The five columns worth monitoring are active, wal_status, the distance from the current position in bytes, safe_wal_size and inactive_since. The last one is what identifies the slot nobody meant to leave behind.

wal_status has four values. Reserved means within the checkpoint target, extended means held because of the slot, unreserved means already past the limit with the files still there, and lost means the files are gone and so is the position.

Unreserved is the only state that can still be repaired. Watch safe_wal_size rather than the status word, because it goes negative before the word changes.

max_slot_wal_keep_size caps how much log a slot may hold and can be changed with a reload. When it is exceeded the checkpointer invalidates the slot, logs the slot name and by how much the limit was passed, and the consumer gets an error rather than a gap.

idle_replication_slot_timeout, new in PostgreSQL 18, invalidates a slot that has not been read for long enough regardless of size. It catches the abandoned slot on a quiet server, which the size limit cannot.

An invalidated slot cannot be repaired. It survives a restart with its reason intact, it still occupies one of max_replication_slots, and the only thing to do with it is drop it and rebuild the consumer.

A physical slot behaves identically, so a decommissioned standby fills a disk the same way an abandoned logical consumer does.

wal_keep_size is a flat amount of log kept for everybody and is not a slot. It cannot fill a disk and cannot guarantee anything to a named consumer.

Dropping an active slot is refused with the process id holding it. Stop the consumer first, then drop; never the other way round.

MySQL has no slot, so nothing protects a reader. Its log is bounded by a timer and purged on request or on rotation even while a reader is attached, and a reader that needed a purged file is refused with nothing anywhere recording why. SQLite has no slot either, and an open read transaction holds its write-ahead log open just as firmly, with no limit to set and no way to give up on the reader.

```quiz
id: fd-q1
question: What does a logical slot that nobody is reading cost the server
options:
  - text: Every log file from its restart position onwards has to be kept, so the log directory grows without any bound until the slot is read or dropped
    correct: true
    explain: That is the whole of the subject. A slot is a promise, and the server keeps it by refusing to recycle anything the slot might still need, whatever that does to the disk.
  - text: Nothing at all until a consumer connects to it
    why: The slot in the lesson was never connected to by anything and still took the log directory from eight files to twenty-one. The promise is made when the slot is created, not when somebody reads it.
  - text: A small fixed amount of shared memory and nothing else
    why: It does take one of the max_replication_slots states, but that is not what fills a disk. What fills a disk is the log it holds.
  - text: Only the catalog row it occupies
    why: A slot is not a catalog row. A replication origin is the thing whose whole cost is a catalog row, which is why the previous lesson could create twelve of them without a complaint.
```

```quiz
id: fd-q2
question: A slot reports a wal_status of extended. What has happened
options:
  - text: The slot still needs log older than max_wal_size, so files a checkpoint would otherwise have recycled are being kept for it
    correct: true
    explain: Extended means exactly that the normal size target has been exceeded on this slot's behalf. Nothing is wrong yet and nothing has been lost, but the directory is bigger than max_wal_size because of the slot.
  - text: The slot has gone past max_slot_wal_keep_size and may be invalidated at the next checkpoint
    why: That is unreserved, the next word along. Extended says the normal target has been passed, not that a limit has been.
  - text: The slot has been invalidated and can no longer be read
    why: That is lost. A slot in extended is perfectly readable and the log it needs is all present.
  - text: The consumer has been idle for longer than idle_replication_slot_timeout
    why: That produces lost with an invalidation reason of idle_timeout, and it does not go through extended on the way.
```

```quiz
id: fd-q3
question: A slot's safe_wal_size reads as a negative number of bytes. What does that mean
options:
  - text: The slot is already that far past the limit, so there is no room left at all and the next checkpoint may invalidate it
    correct: true
    explain: The column answers how much more log may be written before this slot is in danger. Once the answer is negative the danger is now, and the slot is waiting for a checkpoint to notice.
  - text: The column is only meaningful for physical slots and reads as a negative number for logical ones
    why: It was negative for a logical slot and would read the same way for a physical one. Nothing about the column depends on the kind of slot.
  - text: Twelve megabytes of log may still be written safely
    why: That is what a positive reading of twelve megabytes would mean. The sign is the whole message.
  - text: The consumer is that far behind the end of the log
    why: How far behind the consumer is comes from subtracting restart_lsn from the current position. safe_wal_size is about the limit, not about the consumer.
```

```quiz
id: fd-q4
question: How does a consumer find out that its slot has been invalidated
options:
  - text: Its next read of the slot fails with an error saying the slot can no longer be accessed, and the detail line names the reason
    correct: true
    explain: There is no softer version of this. The slot is still in the catalog, it still has its name, and reading it is an error with wal_removed or idle_timeout in the detail.
  - text: The read returns no rows, exactly as a slot with nothing new to offer would
    why: That would be the worst possible behaviour, because a consumer would carry on believing it was up to date. The server raises an error instead.
  - text: A warning is written to the consumer's connection and the read goes ahead
    why: Nothing goes ahead. The changes the slot was holding are gone from the log, so there is nothing for a read to return.
  - text: The connection is refused at login
    why: The connection is fine. It is the read of that one slot that fails.
```

```quiz
id: fd-q5
question: A slot is lost with an invalidation reason of wal_removed. Does restarting the server repair it
options:
  - text: No. The status stays lost and the reason stays recorded, because the log the slot needed has been deleted from the disk
    correct: true
    explain: The invalidation is a fact about files that no longer exist, so there is nothing a restart could recover. A lost slot is only ever dropped and recreated, and the consumer starts again from wherever the new slot is put.
  - text: Yes, because restart_lsn is recomputed from the log that is present at startup
    why: It was measured after a restart and read as lost with restart_lsn still null. Nothing recomputes it.
  - text: Yes, as long as max_slot_wal_keep_size is raised before the restart
    why: Raising the limit changes what happens to slots that are still reserved. It cannot bring back log that has already been recycled.
  - text: The server drops the slot itself at startup
    why: It does not, and that is deliberate. The slot stays in the catalog with its reason recorded so that somebody can see what happened.
```

```quiz
id: fd-q6
question: What does idle_replication_slot_timeout catch that max_slot_wal_keep_size does not
options:
  - text: A slot nobody is reading on a server that is writing so little that the log never grows enough to cross a size limit
    correct: true
    explain: A size limit only fires when there is enough traffic to reach it. On a quiet server an abandoned slot can sit there for months holding log nobody will ever read, and the time limit is what notices.
  - text: A slot whose consumer is connected but applying changes more slowly than they arrive
    why: A connected consumer is not idle, however slowly it reads. Only a size limit bounds that case.
  - text: A slot belonging to a database other than the one the setting was changed in
    why: Both settings are cluster-wide. Neither is about which database a slot belongs to.
  - text: A physical slot, which a size limit does not apply to
    why: A size limit applies to physical slots exactly as it does to logical ones, which the lesson measured by taking one through reserved and into extended.
```

```quiz
id: fd-q7
question: What is the difference between wal_keep_size and the log a slot holds
options:
  - text: wal_keep_size keeps a fixed amount of log for anybody who might want it with no record of any consumer, while a slot keeps exactly what one named consumer has not confirmed
    correct: true
    explain: That is why they fail differently. wal_keep_size is bounded by its own value and can be wrong by being too small, and a slot is bounded by nothing and can be wrong by being forgotten.
  - text: They are two names for the same mechanism, one per cluster and one per slot
    why: The lesson kept sixteen files with wal_keep_size and no slot in existence anywhere. The two work independently and either can be the reason a file is still there.
  - text: wal_keep_size only has an effect when at least one slot exists
    why: It was measured with every slot dropped and it kept the files anyway.
  - text: wal_keep_size is a per-slot limit on how much log one slot may hold
    why: That is max_slot_wal_keep_size, which is a different setting with nearly the same name and the opposite job.
```

```quiz
id: fd-q8
question: A physical slot is created and no standby ever streams from it. What happens to the log
options:
  - text: It is held exactly as a logical slot would hold it, and the slot's status goes through the same values as it falls behind
    correct: true
    explain: The mechanism is one mechanism. A physical slot has no plugin and no database and holds the log for the same reason, which is that something asked the server to keep it.
  - text: Nothing is held, because a physical slot only reserves log once a standby connects to it
    why: It was created with the reserve argument and reported reserved immediately, then went to extended as the log grew, with no standby anywhere.
  - text: The slot is invalidated automatically after a short grace period
    why: Nothing happens automatically unless a limit has been set. A physical slot with no limit holds the log for as long as it exists.
  - text: max_slot_wal_keep_size does not apply to physical slots, so no limit can bound it
    why: The limit applies to every slot. The lesson took a physical one through the same statuses to show that it does.
```

```quiz
id: fd-q9
question: A consumer is reading the log and the oldest file it is in the middle of is purged or dropped. What did the two servers do
options:
  - text: MySQL purged the file with the reader attached and reported no error to anybody, while PostgreSQL refused to drop a slot a consumer still held
    correct: true
    explain: It is the same difference as everywhere else in the module. The slot is the server's record of a consumer, so the server can protect it and can refuse to remove it. MySQL has no such record, so a purge is a purge.
  - text: Both servers refused, because both know a reader is attached
    why: The purge succeeded with the reader attached and the reader's error output stayed empty. The server knew about the connection and did not treat it as a reason to refuse.
  - text: Both succeeded, because neither server tracks a consumer
    why: PostgreSQL does track one. The drop of the active slot was refused and the error named the process holding it.
  - text: MySQL refused and PostgreSQL allowed it
    why: It is the other way round, and that asymmetry is the whole point of the comparison.
```

```task
id: fd-grow
title: A slot nobody is reading
folder: /home/learner/lab/fd-grow
timeout: 300
setup: |
  d=/home/learner/lab/fd-grow
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6004 at the logical log level with one megabyte log segments, a maximum log size of eight megabytes, a database called shop and a table filler with an int id and a text pad. Create a logical slot on it called grow with the test_decoding plugin, read what it says about itself, then write twenty thousand rows and run a checkpoint and read it again. Write four files:

  1. `fresh.txt` -- one line with the slot's wal_status and whether its safe_wal_size is null, separated by a space, taken before anything was written
  2. `grown.txt` -- one line with the slot's wal_status and whether the slot is more than eight megabytes behind the end of the log, separated by a space, taken after the rows and the checkpoint
  3. `needed.txt` -- how many files in pg_wal have the name the slot's restart position belongs to, which should be one
  4. `kept.txt` -- one line with whether pg_wal holds more than eight files and whether it holds more than fifteen, separated by a space
hints:
  - 'A one megabyte segment size is an initdb option, not a setting, so it has to be given when the cluster is created.'
  - 'Casting the result of an is null test to text gives the words true and false that this task wants.'
  - 'Subtracting restart_lsn from pg_current_wal_lsn gives a number of bytes, which can be compared against eight times 1024 times 1024 directly.'
  - 'pg_walfile_name turns a position into a file name and pg_ls_dir reads the directory, so the two can be joined in one query.'
solution: |
  cd /home/learner/lab/fd-grow
  rm -f fresh.txt grown.txt needed.txt kept.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --wal-segsize=1 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 6004" "unix_socket_directories = '/home/learner/lab/fd-grow'" "min_wal_size = 4MB" "max_wal_size = 8MB" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/fd-grow
  timeout 90 sh -c 'until psql -w -p 6004 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6004 -d postgres -c "create database shop"
  psql -w -q -p 6004 -d shop -c "create table filler (id int primary key, pad text)"
  psql -w -A -t -p 6004 -d shop -c "select slot_name from pg_create_logical_replication_slot('grow','test_decoding')" > /dev/null
  psql -w -A -t -p 6004 -d shop -c "select wal_status || ' ' || (safe_wal_size is null)::text from pg_replication_slots where slot_name = 'grow'" > fresh.txt
  psql -w -q -p 6004 -d shop -c "insert into filler select i, repeat('x', 900) from generate_series(1, 20000) i"
  psql -w -q -p 6004 -d shop -c "checkpoint"
  psql -w -A -t -p 6004 -d shop -c "select wal_status || ' ' || (pg_current_wal_lsn() - restart_lsn > 8 * 1024 * 1024)::text from pg_replication_slots where slot_name = 'grow'" > grown.txt
  psql -w -A -t -p 6004 -d shop -c "select count(*) from pg_replication_slots s, pg_ls_dir('pg_wal') f where s.slot_name = 'grow' and f = pg_walfile_name(s.restart_lsn)" > needed.txt
  psql -w -A -t -p 6004 -d shop -c "select (count(*) > 8)::text || ' ' || (count(*) > 15)::text from pg_ls_waldir() where name like '0%'" > kept.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "what a slot says before anything has happened"
    run: cd /home/learner/lab/fd-grow && test -s fresh.txt && cat fresh.txt
    expect: |
      reserved true
  - name: "and twenty megabytes later"
    run: cd /home/learner/lab/fd-grow && test -s grown.txt && cat grown.txt
    expect: |
      extended true
  - name: "the oldest segment it needs is still there"
    run: cd /home/learner/lab/fd-grow && test -s needed.txt && cat needed.txt
    expect: |
      1
  - name: "more files than the maximum allows"
    run: cd /home/learner/lab/fd-grow && test -s kept.txt && cat kept.txt
    expect: |
      true true
```

```task
id: fd-lost
title: Bounding it, and losing it
folder: /home/learner/lab/fd-lost
timeout: 300
setup: |
  d=/home/learner/lab/fd-lost
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build the same cluster on port 6005 with a slot called feed, write twenty thousand rows and checkpoint so the slot falls behind, then set max_slot_wal_keep_size to eight megabytes, write twenty thousand more and checkpoint again, and record what became of the slot. Write four files:

  1. `lost.txt` -- one line with the slot's wal_status, its invalidation_reason and whether its restart position is null, separated by spaces
  2. `logged.txt` -- the one phrase from the server log saying the slot was being invalidated, naming the slot, and nothing else from the line
  3. `refused.txt` -- the error line and the detail line from trying to read the slot, and nothing else
  4. `survived.txt` -- one line with the slot's wal_status and its invalidation_reason after the cluster has been restarted
hints:
  - 'A reload does not take effect the instant the function returns, so wait until show reports the new value before writing the second batch of rows.'
  - 'The invalidation happens during a checkpoint, which is why one has to be run after the second batch.'
  - 'grep with the only matching option prints just the part of the line that matched, which is what the second file wants.'
  - 'The error and the detail both arrive on standard error, so redirect it into standard output before filtering.'
solution: |
  cd /home/learner/lab/fd-lost
  rm -f lost.txt logged.txt refused.txt survived.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --wal-segsize=1 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 6005" "unix_socket_directories = '/home/learner/lab/fd-lost'" "min_wal_size = 4MB" "max_wal_size = 8MB" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/fd-lost
  timeout 90 sh -c 'until psql -w -p 6005 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6005 -d postgres -c "create database shop"
  psql -w -q -p 6005 -d shop -c "create table filler (id int primary key, pad text)"
  psql -w -A -t -p 6005 -d shop -c "select slot_name from pg_create_logical_replication_slot('feed','test_decoding')" > /dev/null
  psql -w -q -p 6005 -d shop -c "insert into filler select i, repeat('x', 900) from generate_series(1, 20000) i"
  psql -w -q -p 6005 -d shop -c "checkpoint"
  psql -w -q -p 6005 -d shop -c "alter system set max_slot_wal_keep_size = '8MB'"
  psql -w -A -t -p 6005 -d shop -c "select pg_reload_conf()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -A -t -p 6005 -d shop -c "show max_slot_wal_keep_size")" = "8MB" ]; do sleep 1; done'
  psql -w -q -p 6005 -d shop -c "insert into filler select i, repeat('x', 900) from generate_series(20001, 40000) i"
  psql -w -q -p 6005 -d shop -c "checkpoint"
  psql -w -A -t -p 6005 -d shop -c "select wal_status || ' ' || invalidation_reason || ' ' || (restart_lsn is null)::text from pg_replication_slots where slot_name = 'feed'" > lost.txt
  grep -o 'invalidating obsolete replication slot "feed"' p.log | head -1 > logged.txt
  psql -w -A -t -p 6005 -d shop -c "select count(*) from pg_logical_slot_peek_changes('feed', null, null)" 2>&1 | grep -E '^(ERROR|DETAIL)' > refused.txt
  pg_ctl -D p -l p.log -m fast restart
  timeout 90 sh -c 'until psql -w -p 6005 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -A -t -p 6005 -d shop -c "select wal_status || ' ' || invalidation_reason from pg_replication_slots where slot_name = 'feed'" > survived.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "what a bounded slot became"
    run: cd /home/learner/lab/fd-lost && test -s lost.txt && cat lost.txt
    expect: |
      lost wal_removed true
  - name: "what the server said while doing it"
    run: cd /home/learner/lab/fd-lost && test -s logged.txt && cat logged.txt
    expect: |
      invalidating obsolete replication slot "feed"
  - name: "and what a consumer gets now"
    run: cd /home/learner/lab/fd-lost && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  can no longer access replication slot "feed"
      DETAIL:  This replication slot has been invalidated due to "wal_removed".
  - name: "a restart does not undo it"
    run: cd /home/learner/lab/fd-lost && test -s survived.txt && cat survived.txt
    expect: |
      lost wal_removed
```

```task
id: fd-idle
title: The other way it happens, and the one drop that is refused
folder: /home/learner/lab/fd-idle
timeout: 300
setup: |
  d=/home/learner/lab/fd-idle
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6006 at the logical log level with idle_replication_slot_timeout set to five seconds, a database called shop and a table orders with an int id and a numeric amount of two decimal places. Create a slot called idler, write one row, wait longer than the timeout, checkpoint, and record what happened to it. Then create a second slot called held, attach pg_recvlogical to it, and try to drop it. Write four files:

  1. `idle.txt` -- one line with the idle slot's wal_status and its invalidation_reason, separated by a space
  2. `detail.txt` -- the detail line from trying to read the idle slot, and nothing else
  3. `active.txt` -- the one error line from trying to drop the slot a consumer is holding, with the process id replaced by the words a number in angle brackets
  4. `gone.txt` -- how many slots are left once the consumer has been stopped and the slot dropped
hints:
  - 'The timeout is checked during a checkpoint, so nothing happens to the slot until one is run.'
  - 'The program that attaches to a slot has to be left running in the background, and it needs a file to write to.'
  - 'Waiting for the active column to read as true is more reliable than sleeping for a fixed time after starting the consumer.'
  - 'The process id in the refusal changes every run, so replace it with sed before writing the file.'
solution: |
  cd /home/learner/lab/fd-idle
  rm -f idle.txt detail.txt active.txt gone.txt out.txt recv.log p.log
  pkill -x pg_recvlogical
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "wal_level = logical" "port = 6006" "unix_socket_directories = '/home/learner/lab/fd-idle'" "idle_replication_slot_timeout = 5s" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/fd-idle
  timeout 90 sh -c 'until psql -w -p 6006 -d postgres -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -p 6006 -d postgres -c "create database shop"
  psql -w -q -p 6006 -d shop -c "create table orders (id int primary key, amount numeric(10,2))"
  psql -w -A -t -p 6006 -d shop -c "select slot_name from pg_create_logical_replication_slot('idler','test_decoding')" > /dev/null
  psql -w -q -p 6006 -d shop -c "insert into orders values (1, 9.99)"
  sleep 8
  psql -w -q -p 6006 -d shop -c "checkpoint"
  psql -w -A -t -p 6006 -d shop -c "select wal_status || ' ' || invalidation_reason from pg_replication_slots where slot_name = 'idler'" > idle.txt
  psql -w -A -t -p 6006 -d shop -c "select count(*) from pg_logical_slot_peek_changes('idler', null, null)" 2>&1 | grep -E '^DETAIL' > detail.txt
  psql -w -A -t -p 6006 -d shop -c "select pg_drop_replication_slot('idler')" > /dev/null
  psql -w -A -t -p 6006 -d shop -c "select slot_name from pg_create_logical_replication_slot('held','test_decoding')" > /dev/null
  pg_recvlogical -p 6006 -d shop -S held --start -f /home/learner/lab/fd-idle/out.txt > /home/learner/lab/fd-idle/recv.log 2>&1 < /dev/null &
  timeout 60 sh -c 'until psql -w -A -t -p 6006 -d shop -c "select active from pg_replication_slots" | grep -q t; do sleep 1; done'
  psql -w -A -t -p 6006 -d shop -c "select pg_drop_replication_slot('held')" 2>&1 | grep -E '^ERROR' | sed -E 's/PID [0-9]+/PID <a number>/' > active.txt
  pkill -x pg_recvlogical
  timeout 60 sh -c 'until psql -w -A -t -p 6006 -d shop -c "select active from pg_replication_slots" | grep -q f; do sleep 1; done'
  psql -w -A -t -p 6006 -d shop -c "select pg_drop_replication_slot('held')" > /dev/null
  psql -w -A -t -p 6006 -d shop -c "select count(*) from pg_replication_slots" > gone.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "a slot nobody came back for"
    run: cd /home/learner/lab/fd-idle && test -s idle.txt && cat idle.txt
    expect: |
      lost idle_timeout
  - name: "the reason it names"
    run: cd /home/learner/lab/fd-idle && test -s detail.txt && cat detail.txt
    expect: |
      DETAIL:  This replication slot has been invalidated due to "idle_timeout".
  - name: "the one drop the server refuses"
    run: cd /home/learner/lab/fd-idle && test -s active.txt && cat active.txt
    expect: |
      ERROR:  replication slot "held" is active for PID <a number>
  - name: "and once the consumer has gone"
    run: cd /home/learner/lab/fd-idle && test -s gone.txt && cat gone.txt
    expect: |
      0
```
