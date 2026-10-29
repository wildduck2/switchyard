---
id: synchronous-commit
title: "synchronous_commit"
summary: "The one setting that decides whether a commit waits for the disk, measured in flushes rather than in opinions."
minutes: 45
objectives:
  - "Say what each of the five values waits for, and which ones mean anything without a standby."
  - "Count the flush calls a thousand commits make at on and at off."
  - "State exactly what off risks and what it does not risk."
  - "Tell the risk of off apart from the risk of turning fsync off."
  - "Recognise a commit waiting for a standby that is not there, and get out of it."
---

The previous lesson ended on the sentence that makes a database trustworthy: a commit returns when the log is on disk. This lesson is about the setting that can take that sentence away, what you get for it, and what you are agreeing to lose.

The name of the setting is `synchronous_commit` and the thing to understand first is that it does not control whether the log is written. The log is always written. What it controls is whether your session waits for the write to be forced to the platter before the server says the commit succeeded. Turning it off does not make the database less consistent, and that distinction, between losing recent transactions and corrupting a database, is the whole of the second half of this lesson.

The cluster is its own, on port 5762, with autovacuum off and no log line prefix.

## One setting, five values

```console runnable
$ psql -w -c "select name, setting, context, vartype from pg_settings where name = 'synchronous_commit'"
        name        | setting | context | vartype 
--------------------+---------+---------+---------
 synchronous_commit | on      | user    | enum
(1 row)
```

A `user` context setting, which means any session can change its own, and any transaction can change it for itself. That is unusual for something that sounds this dangerous, and it is deliberate, because the right answer is often different for different work in the same database.

```console runnable
$ psql -w -tAq -c "select enumvals from pg_settings where name = 'synchronous_commit'"
{local,remote_write,remote_apply,on,off}
```

Five values, and three of them are about a standby. Read them as two groups. `on` and `off` and `local` are about this machine, where `on` means wait for the local flush and for any synchronous standby, `local` means wait for the local flush only, and `off` means do not wait at all. `remote_write` and `remote_apply` are about a standby and are the subject of the module on [[replication]]. With no standby configured, which is the state of this cluster and of most clusters, `on` and `local` do exactly the same thing.

```console runnable
$ psql -w -c "select name, boot_val, reset_val, source from pg_settings where name in ('synchronous_commit', 'synchronous_standby_names')"
           name            | boot_val | reset_val | source  
---------------------------+----------+-----------+---------
 synchronous_commit        | on       | on        | default
 synchronous_standby_names |          |           | default
(2 rows)
```

Both are at their boot values, and the one that names standbys is empty, which is what makes `on` and `local` equivalent here.

## Counting the flushes

Opinions about this setting are cheap, so count instead. The thing to count is calls to the operating system asking it to force a file to disk, and the statistics view for input and output has a column for exactly that, which the previous lesson used.

A thousand commits, one row each, in a single session so that nothing else is in the measurement.

```console runnable
$ psql -w -q -c "create table t (i int)"
```

```console runnable
$ psql -w -tAq -c "select pg_stat_reset_shared('io')" > /dev/null
```

```console runnable
$ psql -w -q -c "do 'begin for i in 1..1000 loop insert into t values (i); commit; end loop; end'"
```

```console runnable
$ psql -w -c "select backend_type, writes, fsyncs from pg_stat_io where object = 'wal' and fsyncs > 0 order by 1"
  backend_type  | writes | fsyncs 
----------------+--------+--------
 client backend |   1000 |   1000
(1 row)
```

A thousand commits, a thousand writes, a thousand flushes. One each, by the backend doing the work, which is the honest picture of what `on` means: your session makes the call and waits for it to come back.

## The same thousand without the wait

```console runnable
$ psql -w -q -c "truncate t"
```

```console runnable
$ psql -w -q -c "alter system set synchronous_commit = off"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -tAq -c "show synchronous_commit")" = off ]; do sleep 0.2; done'
```

```console runnable
$ psql -w -tAq -c "show synchronous_commit"
off
```

```console runnable
$ psql -w -tAq -c "select pg_stat_reset_shared('io')" > /dev/null
```

```console runnable
$ psql -w -q -c "do 'begin for i in 1..1000 loop insert into t values (i); commit; end loop; end'"
```

```console runnable
$ psql -w -tAq -c "select coalesce(sum(fsyncs), 0) as fsyncs_by_my_own_backend from pg_stat_io where object = 'wal' and backend_type = 'client backend'"
0
```

Zero. The backend that ran the thousand commits did not force anything to disk at all. The flushing still happens, but somebody else does it, which is the walwriter from the previous lesson, and it does far fewer of them because it writes whatever has accumulated since it last woke.

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_io where object = (chr(119) || chr(97) || chr(108)) and fsyncs > 0")" = 1 ]; do sleep 0.5; done'
```

```console runnable
$ psql -w -c "select backend_type, writes < 100 as a_few_writes, fsyncs < 100 as a_few_fsyncs from pg_stat_io where object = 'wal' and fsyncs > 0"
 backend_type | a_few_writes | a_few_fsyncs 
--------------+--------------+--------------
 walwriter    | t            | t
(1 row)
```

A few writes and a few flushes instead of a thousand of each, and the rows are all there.

```console runnable
$ psql -w -tAq -c "select count(*) from t"
1000
```

That number is worth looking at, because the temptation is to read `off` as unsafe and conclude that something was skipped. Nothing was skipped. The thousand rows are in the table, the log records are in the log, and the only thing that did not happen is a backend sitting still waiting for a disk.

## What the wait costs

```console runnable
$ psql -w -q -c "truncate t"
```

```console runnable
$ A1=$(date +%s%N)
```

```console runnable
$ psql -w -q -c "set synchronous_commit = on" -c "do 'begin for i in 1..1000 loop insert into t values (i); commit; end loop; end'"
```

```console runnable
$ A2=$(date +%s%N)
```

```console runnable
$ psql -w -q -c "truncate t"
```

```console runnable
$ B1=$(date +%s%N)
```

```console runnable
$ psql -w -q -c "set synchronous_commit = off" -c "do 'begin for i in 1..1000 loop insert into t values (i); commit; end loop; end'"
```

```console runnable
$ B2=$(date +%s%N)
```

```console runnable
$ ON=$(( (A2 - A1) / 1000000 ))
```

```console runnable
$ OFF=$(( (B2 - B1) / 1000000 ))
```

```console runnable
$ test "$ON" -gt "$OFF" && echo "the flushed thousand took longer"
the flushed thousand took longer
```

```console runnable
$ test "$(( ON / OFF ))" -ge 3 && echo "by a factor of at least three"
by a factor of at least three
```

The absolute numbers are a property of this machine and not worth quoting, which is why they are compared rather than printed. The shape is what matters, and on any storage that honours a flush request the shape is the same: a small transaction at `on` costs a disk round trip, and a small transaction at `off` costs almost nothing, so the busier the cluster is with small writes the larger the difference. On a cluster whose transactions are large, the difference disappears into the work, which is the first thing to check before reaching for this setting at all.

## Where the flush position is while you work

Inside a transaction, nothing is flushed, whatever the setting says. The flush happens at the commit and only at the commit, which can be seen by asking for both positions in the middle of a statement.

```console runnable
$ psql -w -q -c "alter system reset synchronous_commit"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -tAq -c "show synchronous_commit")" = on ]; do sleep 0.2; done'
```

```console runnable
$ psql -w -c "with i as (insert into t values (-1) returning 1) select pg_current_wal_insert_lsn() > pg_current_wal_flush_lsn() as insert_past_flush from i"
 insert_past_flush 
-------------------
 t
(1 row)
```

The insert has written its record into the WAL buffers and the flush position is behind it, because the transaction has not committed yet. By the time the next statement runs, the commit has happened and the two have met.

```console runnable
$ psql -w -tAq -c "select pg_current_wal_insert_lsn() = pg_current_wal_flush_lsn() as caught_up_after_commit"
t
```

That is also the reason the setting is read at commit time rather than at the start of the transaction, which is what makes the next thing possible.

```console runnable
$ psql -w -c "begin; set local synchronous_commit = off; select current_setting('synchronous_commit') as inside; insert into t values (-2); commit; select current_setting('synchronous_commit') as after_commit;"
BEGIN
SET
 inside 
--------
 off
(1 row)

INSERT 0 1
COMMIT
 after_commit 
--------------
 on
(1 row)
```

A transaction can set it for itself, with `set local`, and the session goes back to whatever it had afterwards. This is the form to reach for in real code, because it lets one piece of work opt out without changing the setting for anything else. A table of audit events that nobody will miss can commit asynchronously inside a program whose other transactions are synchronous, and the decision sits in the transaction that makes it rather than in a configuration file somebody will change later.

## Per role and per database

The other two places it can live are a role and a database, which is the mechanism from the module on [[configuration]] rather than anything specific to this setting.

```console runnable
$ psql -w -q -c "create role app login"
```

```console runnable
$ psql -w -q -c "alter role app set synchronous_commit = off"
```

```console runnable
$ psql -w -q -c "alter database postgres set synchronous_commit = local"
```

```console runnable
$ psql -w -c "select coalesce(a.rolname, 'all roles') as role, coalesce(d.datname, 'all databases') as database, s.setconfig::text from pg_db_role_setting s left join pg_authid a on a.oid = s.setrole left join pg_database d on d.oid = s.setdatabase order by 1, 2"
   role    |   database    |         setconfig          
-----------+---------------+----------------------------
 all roles | postgres      | {synchronous_commit=local}
 app       | all databases | {synchronous_commit=off}
(2 rows)
```

```console runnable
$ psql -w -q -c "alter role app reset synchronous_commit"
```

```console runnable
$ psql -w -q -c "alter database postgres reset synchronous_commit"
```

One row per setting that has been attached to something, with the role or the database it belongs to. This is how a reporting role or a scratch database gets asynchronous commits without the application that matters being touched.

## What off actually risks

Here is the sentence to be exact about. With `synchronous_commit = off`, a transaction that the server said was committed can be lost if the machine loses power or the server is killed, and the database that comes back will be consistent and will simply not contain it.

How much can be lost is bounded by the walwriter.

```console runnable
$ psql -w -c "select name, setting, unit, context from pg_settings where name in ('wal_writer_delay', 'wal_writer_flush_after')"
          name          | setting | unit | context 
------------------------+---------+------+---------
 wal_writer_delay       | 200     | ms   | sighup
 wal_writer_flush_after | 128     | 8kB  | sighup
(2 rows)
```

The walwriter wakes every two hundred milliseconds, and a commit record written at `off` waits at most three of those rounds before it is flushed, so the exposure is under a second of commits. Not one transaction, and not all of them, but whatever was committed in the last fraction of a second.

What is not at risk is the database. The log records are written in order and the commit record is written before the data pages are allowed to go out, so a crash leaves a log that is shorter than you wanted and never one that is inconsistent. And a clean shutdown flushes everything, which means a server that is stopped properly loses nothing at all.

```console runnable
$ psql -w -q -c "truncate t"
```

```console runnable
$ psql -w -q -c "set synchronous_commit = off" -c "insert into t select g from generate_series(1, 5000) g"
```

```console runnable
$ psql -w -tAq -c "select count(*) from t"
5000
```

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5762 -k /home/learner/lab/sc" start | tail -1
server started
```

```console runnable
$ psql -w -tAq -c "select count(*) from t"
5000
```

Five thousand rows committed asynchronously, a clean stop, a start, and five thousand rows. The risk of `off` is a power cable, not an administrator.

## What fsync off risks instead

There is a second setting that sounds like the same decision and is a different one entirely.

```console runnable
$ psql -w -c "select name, setting, context from pg_settings where name in ('fsync', 'data_sync_retry', 'recovery_init_sync_method')"
           name            | setting |  context   
---------------------------+---------+------------
 data_sync_retry           | off     | postmaster
 fsync                     | on      | sighup
 recovery_init_sync_method | fsync   | sighup
(3 rows)
```

`fsync` is not about commits. It is about every flush the server makes, including the ones that write data pages at a checkpoint and the one that writes the control file. Turning it off means the server never asks the operating system to force anything, anywhere.

```console runnable
$ psql -w -q -c "alter system set fsync = off"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -tAq -c "show fsync")" = off ]; do sleep 0.2; done'
```

```console runnable
$ N=$(grep -c 'parameter .fsync' pg.log)
```

```console runnable
$ psql -w -tAq -c "select pg_stat_reset_shared('io')" > /dev/null
```

```console runnable
$ psql -w -q -c "truncate t"
```

```console runnable
$ psql -w -q -c "do 'begin for i in 1..300 loop insert into t values (i); commit; end loop; end'"
```

```console runnable
$ psql -w -tAq -c "select coalesce(sum(fsyncs), 0) as fsyncs_with_fsync_off from pg_stat_io where object = 'wal'"
0
```

Three hundred commits and not one flush. The difference from the previous section is not the number, it is what the number means. At `synchronous_commit = off` the log is still being flushed, by the walwriter, slightly later. At `fsync = off` nothing is ever flushed on purpose at all, so a crash can leave data pages half written with no log entry forced out either, and the result is not a database that is missing the last second of work. It is a database that may not start.

The thing worth seeing is what the server says about it.

```console runnable
$ grep 'parameter .fsync' pg.log
LOG:  parameter "fsync" changed to "off"
```

```console runnable
$ grep -c -i 'warning' pg.log
0
```

One line saying the parameter changed, and not a single warning anywhere in the log. The server will do what it is told and will not mention it again, which is why this setting is the one to check first on a cluster that came back corrupt after a power failure and whose administrator remembers a benchmark from last year.

```console runnable
$ psql -w -q -c "alter system reset fsync"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -tAq -c "show fsync")" = on ]; do sleep 0.2; done'
```

The honest summary is that `synchronous_commit = off` is a reasonable production decision for work that can be lost, and `fsync = off` is a thing to do while loading a database you can rebuild from scratch and never otherwise.

## Which flush call

The flush itself is a system call and there is more than one of them, which is another setting.

```console runnable
$ psql -w -c "select name, setting, context from pg_settings where name = 'wal_sync_method'"
      name       |  setting  | context 
-----------------+-----------+---------
 wal_sync_method | fdatasync | sighup
(1 row)
```

```console runnable
$ psql -w -tAq -c "select enumvals from pg_settings where name = 'wal_sync_method'"
{fsync,fdatasync,open_sync,open_datasync}
```

Four methods. On Linux the default is the one that forces the data of a file without also forcing its metadata, which is the right default because the WAL file's size is not changing. Changing it is a thing to do only with a measurement, and the measurement comes with the server.

```console runnable
$ pg_test_fsync -s 1 2>&1 | sed -n '4,11p' | sed -E 's/[0-9]+\.[0-9]+ ops\/sec/<rate> ops\/sec/; s/[0-9]+ usecs/<n> usecs/' | tr -s ' '
Compare file sync methods using one 8kB write:
(in "wal_sync_method" preference order, except fdatasync is Linux's default)
 open_datasync <rate> ops/sec <n> usecs/op
 fdatasync <rate> ops/sec <n> usecs/op
 fsync <rate> ops/sec <n> usecs/op
 fsync_writethrough n/a
 open_sync <rate> ops/sec <n> usecs/op
```

Each method is timed with real writes to a real file in the current directory, which is why it has to be run on the machine and the filesystem that will hold the WAL, and why the numbers here are masked. One of the five is not available on this platform at all, and reports so rather than being left out. What the program is for is the question of whether this storage is faster with one call or another, and it is also the quickest way to find out whether your storage is lying about flushes, since a device reporting tens of thousands of synchronous writes per second is a device with a cache it is not telling anybody about.

Two more settings sit next to this one, for the case where many sessions commit at once.

```console runnable
$ psql -w -c "select name, setting, unit, context, min_val, max_val from pg_settings where name in ('commit_delay', 'commit_siblings')"
      name       | setting | unit |  context  | min_val | max_val 
-----------------+---------+------+-----------+---------+---------
 commit_delay    | 0       |      | superuser | 0       | 100000
 commit_siblings | 5       |      | user      | 0       | 1000
(2 rows)
```

A delay of a few microseconds before flushing gives other transactions a chance to arrive, so that one flush covers several commits, which is called group commit. It only applies when at least `commit_siblings` other transactions are active, and the delay is paid by every commit that takes it, so it trades a little latency for much less flushing on a cluster with many small concurrent writers. Both default to a state that does nothing, and the setting is one to reach for with a measurement in hand and not before.

## A standby that is not there

The last thing in this lesson is the failure people meet without warning, and it comes from the value the setting has by default.

```console runnable
$ psql -w -q -c "alter system set synchronous_standby_names = 'standby1'"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -tAq -c "show synchronous_standby_names")" = standby1 ]; do sleep 0.2; done'
```

```console runnable
$ psql -w -tAq -c "select count(*) as standbys_connected from pg_stat_replication"
0
```

The setting now names a standby, and no standby is connected. `on` means wait for the local flush and for that standby, so every commit on this cluster is now waiting for a machine that does not exist.

```console runnable
$ psql -w -q -c "insert into t values (4242)" > ins.out 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where wait_event = chr(83) || chr(121) || chr(110) || chr(99) || chr(82) || chr(101) || chr(112)")" = 1 ]; do sleep 0.2; done'
```

```console runnable
$ psql -w -c "select state, wait_event_type, wait_event, left(query, 27) as query from pg_stat_activity where wait_event = 'SyncRep'"
 state  | wait_event_type | wait_event |            query            
--------+-----------------+------------+-----------------------------
 active | IPC             | SyncRep    | insert into t values (4242)
(1 row)
```

The session is active and waiting on an event called `SyncRep`, under the type for interprocess communication. That one row is the whole diagnosis, and it is the thing to look for when an application has gone quiet and nothing in the log explains it.

```console runnable
$ psql -w -tAq -c "select count(*) as visible_while_it_waits from t where i = 4242"
0
```

```console runnable
$ wc -l < ins.out
0
```

```console runnable
$ grep -c 4242 pg.log
0
```

Read those three carefully. The row is not visible to anybody else. The client has been told nothing at all. And the log says nothing either, because from the server's point of view nothing has gone wrong, a commit is simply waiting for the acknowledgement it was configured to wait for. A cluster in this state looks, from a monitoring system, exactly like a cluster that has stopped.

The way out for a single transaction is to cancel it.

```console runnable
$ psql -w -tAq -c "select pg_cancel_backend(pid) from pg_stat_activity where wait_event = 'SyncRep'"
t
```

```console runnable
$ timeout 30 sh -c 'until grep -q . ins.out 2>/dev/null; do sleep 0.2; done'
```

```console runnable
$ cat ins.out
WARNING:  canceling wait for synchronous replication due to user request
DETAIL:  The transaction has already committed locally, but might not have been replicated to the standby.
```

```console runnable
$ psql -w -tAq -c "select count(*) as visible_after_the_cancel from t where i = 4242"
1
```

A warning rather than an error, and the detail is the important sentence. The transaction committed locally. It is in the log, it is on disk, it is visible, and the only thing that did not happen is the standby's acknowledgement. Cancelling the wait does not undo the commit, and there is no mechanism in Postgres that could, which is why the message is phrased the way it is.

The way out for a session is the value that does not wait for anybody else.

```console runnable
$ timeout 5 psql -w -q -c "set synchronous_commit = local" -c "insert into t values (4243)"; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -tAq -c "select count(*) as inserted_with_local from t where i = 4243"
1
```

Which is why `local` exists. It means every durability guarantee this lesson has been about and none of the ones about another machine, and it is the setting to put in a session that must keep working while the replication arrangement is being repaired.

```console runnable
$ psql -w -q -c "alter system reset synchronous_standby_names"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

## The same job in MySQL

InnoDB has this decision too, and makes it in two settings rather than one, because it has two logs.

```console runnable
$ mysql -NB -e "select @@innodb_flush_log_at_trx_commit, @@sync_binlog, @@log_bin, @@innodb_doublewrite"
1	1	1	ON
```

The first is the redo log from the previous lesson, where one means flush at every commit, two means write at every commit and flush once a second, and zero means write and flush once a second. The second is the binary log, which is the replication and point in time recovery log, and one means flush that at every commit too. A fully durable MySQL commit therefore costs two flushes, which is the arrangement people mean when they say MySQL commits are expensive.

The difference in shape from Postgres is the one this course keeps finding, and here it is sharper than usual.

```console runnable
$ mysql -e "set session innodb_flush_log_at_trx_commit = 0"
ERROR 1229 (HY000) at line 1: Variable 'innodb_flush_log_at_trx_commit' is a GLOBAL variable and should be set with SET GLOBAL
```

The setting is global and cannot be set for a session, let alone for a transaction. In Postgres the decision belongs to whoever writes the transaction. In MySQL it belongs to whoever configures the server, and the only way to have one transaction commit asynchronously is to change the server for everybody and change it back.

The counters are in the status variables rather than in a view.

```console runnable
$ mysql -NB -e "show global status where Variable_name like 'Innodb_os_log%'" | awk '{print $1}'
Innodb_os_log_fsyncs
Innodb_os_log_pending_fsyncs
Innodb_os_log_pending_writes
Innodb_os_log_written
```

```console runnable
$ mysql learner -e "drop table if exists sc_t"
```

```console runnable
$ mysql learner -e "create table sc_t (i int)"
```

```console runnable
$ F1=$(mysql -NB -e "show global status like 'Innodb_os_log_fsyncs'" | awk '{print $2}')
```

```console runnable
$ i=0; while [ $i -lt 50 ]; do mysql learner -e "insert into sc_t values ($i)"; i=$((i+1)); done
```

```console runnable
$ F2=$(mysql -NB -e "show global status like 'Innodb_os_log_fsyncs'" | awk '{print $2}')
```

```console runnable
$ test "$(( F2 - F1 ))" -ge 100 && echo "fifty commits cost at least a hundred flushes"
fifty commits cost at least a hundred flushes
```

```console runnable
$ mysql learner -e "drop table sc_t"
```

Fifty separate commits cost at least a hundred flushes, which is the two logs each being flushed once per commit. The counter for the redo log is the one to graph on a MySQL server, exactly as the WAL flush count is on a Postgres one.

## And in SQLite

SQLite's version of this setting has four values and is a pragma.

```console runnable
$ sqlite3 sc.db "create table t (x int)"
```

```console runnable
$ sqlite3 sc.db "pragma synchronous"
2
```

The default is two, which is called full, and means the file is flushed at the right moments to survive a power failure. One is called normal and means the flushes that protect against a crash of the process are still made while the ones that protect against a power failure are not, which in journal mode means a power failure can corrupt the database and in WAL mode means it can only lose recent transactions. Zero is called off and means no flushing at all, which is the engine telling the operating system to do its best. Three is called extra and adds one more flush of the directory.

```console runnable
$ sqlite3 sc.db "pragma synchronous = 0; pragma synchronous;"
0
```

```console runnable
$ sqlite3 sc.db "pragma synchronous"
2
```

And there is the difference from the pragma in the previous lesson. The journal mode is written into the database file and survives the connection that set it. This one is a property of the connection, so it goes back to the default the moment that connection closes, which means an application that wants it has to set it on every connection it opens.

```console runnable
$ sqlite3 sc.db "pragma journal_mode = wal"
wal
```

```console runnable
$ sqlite3 sc.db "pragma journal_mode"
wal
```

```console runnable
$ sqlite3 sc.db "pragma synchronous"
2
```

The database is still in WAL mode from the pragma that was written into the file, and the flush setting is back at the default, and those two facts about the same database come from two different places.

```console runnable
$ sqlite3 sc.db "pragma compile_options" | grep -i synchronous
DEFAULT_SYNCHRONOUS=2
DEFAULT_WAL_SYNCHRONOUS=2
```

Both defaults are compiled in, and there are two of them because the WAL mode has its own.

```console runnable
$ sqlite3 sc.db "pragma fullfsync; pragma checkpoint_fullfsync;"
0
0
```

The two pragmas above are for a filesystem that has a stronger flush than the usual one, which is a macOS question rather than a Linux one, and they are off.

## What to remember

`synchronous_commit` does not decide whether the log is written. It decides whether your session waits for the log to be forced to disk before the commit returns.

Its context is `user`, so a session can set it, a transaction can set it with `set local`, and a role or a database can carry it.

With no standby, `on` and `local` do the same thing, and `remote_write` and `remote_apply` are about a standby.

A thousand commits at `on` are a thousand flushes by your own backend. The same thousand at `off` are no flushes by your backend at all, and a handful by the walwriter.

What `off` risks is losing transactions the server said were committed, bounded by about three times `wal_writer_delay`, and nothing else. The database stays consistent and a clean shutdown loses nothing.

What `fsync = off` risks is the database. It stops every flush the server makes, including the data pages at a checkpoint, and the log says nothing but the line saying the parameter changed.

Inside a transaction the flush position is behind the insert position, because the flush happens at the commit and only there.

`wal_sync_method` picks the system call, and `pg_test_fsync` is how you choose it, on the filesystem that will hold the WAL. Implausibly high numbers mean a lying cache.

`commit_delay` and `commit_siblings` buy group commit, trading a little latency for fewer flushes when many sessions commit at once.

A `synchronous_standby_names` naming a standby that is not connected makes every commit wait forever, with nothing in the log, nothing to the client and the row invisible. The wait event is `SyncRep`.

Cancelling that wait gives a warning, not an error, and the transaction stays committed, because a local commit cannot be taken back.

MySQL makes the same decision in two global settings, one per log, so a durable commit is two flushes and no transaction can opt out for itself.

SQLite's `synchronous` pragma is per connection and resets when the connection closes, unlike `journal_mode`, which is written into the file.

```quiz
id: sc-q1
question: What does synchronous_commit set to off stop the server doing?
options:
  - text: Waiting for the log to be forced to disk before the commit returns
    correct: true
  - text: Writing the log at all for that transaction
    why: The log is always written. Only the wait for the flush goes away.
  - text: Writing the commit record
    why: The commit record is written exactly as it would be. It is flushed slightly later.
  - text: Flushing the log, which then only happens at a checkpoint
    why: The walwriter flushes it within a few hundred milliseconds, long before any checkpoint.
explain: The counting shows a thousand commits writing a thousand records either way, with the flush done by somebody else.
```
```quiz
id: sc-q2
question: A thousand single row commits at synchronous_commit on made a thousand flush calls. Who made them?
options:
  - text: The backend running the transactions, one per commit, waiting for each
    correct: true
  - text: The walwriter, on behalf of the backend
    why: At on the backend makes the call itself. The walwriter is what does it at off.
  - text: The checkpointer, in one batch
    why: The checkpointer flushes data pages. These are WAL flushes at commit time.
  - text: The operating system, whenever it felt like it
    why: That is close to what off means, and it is the opposite of on.
explain: The statistics view attributes a thousand writes and a thousand fsyncs to the client backend.
```
```quiz
id: sc-q3
question: On a cluster with synchronous_commit off, the machine loses power. What is the state of the database afterwards?
options:
  - text: Consistent, and missing whatever was committed in the last fraction of a second
    correct: true
  - text: Possibly corrupt, since commits were not flushed
    why: That is the risk of turning fsync off. The log is still written in order and still flushed, just later.
  - text: Missing every transaction since the last checkpoint
    why: The exposure is bounded by the walwriter's cycle, which is a fraction of a second, not a checkpoint interval.
  - text: Unaffected, because the walwriter had already flushed everything
    why: It may have, and it may not. The honest answer is that the last fraction of a second is at risk.
explain: Losing recent transactions and corrupting a database are different risks, and this setting only buys the first.
```
```quiz
id: sc-q4
question: Why is set local synchronous_commit off the form to use in application code?
options:
  - text: Because the setting is read at commit time, so one transaction can opt out while the session stays as it was
    correct: true
  - text: Because set local is the only form that works on a replica
    why: Nothing here is about replicas, and the ordinary set works in any session.
  - text: Because it also disables the flush for the transactions around it
    why: It applies to the transaction that ran it and nothing else, which is the point of it.
  - text: Because a plain set would need superuser
    why: The setting is user context, so a plain set needs nothing special either.
explain: The value is consulted when the commit record is flushed, which is why a transaction can decide for itself.
```
```quiz
id: sc-q5
question: What is the difference between synchronous_commit off and fsync off?
options:
  - text: The first stops the wait for the commit flush, the second stops every flush the server makes
    correct: true
  - text: The first is a reload and the second needs a restart
    why: Both are sighup here, and the context is not the interesting difference.
  - text: The first risks the database and the second risks recent transactions
    why: That is the wrong way round, which is exactly the confusion worth fixing.
  - text: They are the same thing with different names
    why: One loses a fraction of a second of work. The other can leave a cluster that will not start.
explain: With fsync off the data pages and the control file are not forced either, so a crash can leave a database that cannot be recovered.
```
```quiz
id: sc-q6
question: What does the server log say when fsync is turned off with a reload?
options:
  - text: One line saying the parameter changed, and no warning of any kind
    correct: true
  - text: A warning that durability is disabled
    why: There is none. A count of warning lines in the log comes back at zero.
  - text: An error, because the setting cannot be changed with a reload
    why: It is a sighup setting and the reload takes effect.
  - text: Nothing at all, since the value was not logged
    why: The parameter change is logged like any other. What is missing is any comment on it.
explain: The server does what it is told and never mentions it again, which is why the setting has to be checked rather than remembered.
```
```quiz
id: sc-q7
question: synchronous_standby_names names a standby that has never connected. What happens to a commit at synchronous_commit on?
options:
  - text: It waits forever, with nothing in the log and the row invisible to everybody
    correct: true
  - text: It fails with an error naming the missing standby
    why: There is no error. There is no message at all, which is what makes it hard to diagnose.
  - text: It commits locally and logs a warning
    why: A warning appears only if the wait is cancelled. Left alone it simply waits.
  - text: It waits for wal_sender_timeout and then gives up
    why: That timeout is about a connected sender. A standby that never connected is not timed out of anything.
explain: The waiting session shows a wait event called SyncRep, and that row is the whole diagnosis.
```
```quiz
id: sc-q8
question: A session waiting for a synchronous standby is cancelled. What happens to its transaction?
options:
  - text: It stays committed, and the client gets a warning saying so
    correct: true
  - text: It is rolled back, since the commit never completed
    why: The row is there afterwards. The commit record was flushed before the wait began.
  - text: It stays uncommitted until the standby appears
    why: The cancel ends the wait and the transaction is already committed locally.
  - text: It is committed only if the cancel came from a superuser
    why: Who cancelled it makes no difference to a transaction that has already committed locally.
explain: The detail line says the transaction has already committed locally but might not have been replicated, which is exactly the situation.
```
```quiz
id: sc-q9
question: An application sets pragma synchronous to normal on a SQLite connection. What does the next connection see?
options:
  - text: The default again, because the setting belongs to the connection
    correct: true
  - text: Normal, because the pragma is written into the database file
    why: That is journal_mode. This pragma is not stored anywhere.
  - text: Normal, until the file is checkpointed
    why: Checkpointing has nothing to do with it. The value is per connection.
  - text: An error, because the two connections disagree
    why: There is nothing to disagree about. Each connection has its own value.
explain: journal_mode persists in the file and synchronous does not, which is why an application has to set it on every connection.
```
```task
id: sc-count
title: "Counting the flushes"
goal: |
  Build a cluster of your own on port 5763 in this folder, with autovacuum off. Run a thousand single row commits at each setting and count what reached the disk, then write four files.

  1. `ctx.txt` -- the context of `synchronous_commit`.
  2. `on.txt` -- the number of flush calls your own backend made for a thousand commits at `on`.
  3. `off.txt` -- the same number for a thousand commits at `off`.
  4. `rows.txt` -- how many rows the table holds after the asynchronous thousand.
folder: /home/learner/lab/sc-lab/count
setup: |
  mkdir -p /home/learner/lab/sc-lab/count
  rm -f /home/learner/lab/sc-lab/count/ctx.txt /home/learner/lab/sc-lab/count/on.txt /home/learner/lab/sc-lab/count/off.txt /home/learner/lab/sc-lab/count/rows.txt
hints:
  - 'The column is fsyncs in pg_stat_io, filtered to the rows whose object is wal and whose backend type is client backend.'
  - 'Reset the statistics with pg_stat_reset_shared before each run so the two measurements do not include each other.'
  - 'A thousand commits in one session is a do block with a loop that inserts and commits, which plpgsql allows.'
  - 'Sum the column and wrap it in coalesce, because at off there may be no matching row at all.'
checks:
  - name: who may set it
    run: cd /home/learner/lab/sc-lab/count && test -s ctx.txt && cat ctx.txt
    expect: |
      user
  - name: a thousand waits
    run: cd /home/learner/lab/sc-lab/count && test -s on.txt && cat on.txt
    expect: |
      1000
  - name: and none
    run: cd /home/learner/lab/sc-lab/count && test -s off.txt && cat off.txt
    expect: |
      0
  - name: the rows are there anyway
    run: cd /home/learner/lab/sc-lab/count && test -s rows.txt && cat rows.txt
    expect: |
      1000
timeout: 300
solution: |
  cd /home/learner/lab/sc-lab/count
  rm -f ctx.txt on.txt off.txt rows.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/sc-lab/count
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5763 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5763 PGDATABASE=postgres
  psql -w -tAq -c "select context from pg_settings where name = 'synchronous_commit'" > ctx.txt
  psql -w -q -c "create table t (i int)"
  psql -w -tAq -c "select pg_stat_reset_shared('io')" > /dev/null
  psql -w -q -c "set synchronous_commit = on" -c "do 'begin for i in 1..1000 loop insert into t values (i); commit; end loop; end'"
  psql -w -tAq -c "select coalesce(sum(fsyncs), 0) from pg_stat_io where object = 'wal' and backend_type = 'client backend'" > on.txt
  psql -w -q -c "truncate t"
  psql -w -tAq -c "select pg_stat_reset_shared('io')" > /dev/null
  psql -w -q -c "set synchronous_commit = off" -c "do 'begin for i in 1..1000 loop insert into t values (i); commit; end loop; end'"
  psql -w -tAq -c "select coalesce(sum(fsyncs), 0) from pg_stat_io where object = 'wal' and backend_type = 'client backend'" > off.txt
  psql -w -tAq -c "select count(*) from t" > rows.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
```task
id: sc-scope
title: "Where the value can live"
goal: |
  Build a cluster of your own on port 5764 in this folder, with autovacuum off, and put the setting in each of the places it can go. Write four files.

  1. `tx.txt` -- two lines, the value inside a transaction that set it to off for itself, and the value in the same session after the commit.
  2. `role.txt` -- what `pg_db_role_setting` holds for a role given the value off.
  3. `db.txt` -- what it holds for a database given the value local.
  4. `bad.txt` -- the part of the error from the words invalid value onwards, for a session trying to set it to the word bogus.
folder: /home/learner/lab/sc-lab/scope
setup: |
  mkdir -p /home/learner/lab/sc-lab/scope
  rm -f /home/learner/lab/sc-lab/scope/tx.txt /home/learner/lab/sc-lab/scope/role.txt /home/learner/lab/sc-lab/scope/db.txt /home/learner/lab/sc-lab/scope/bad.txt
hints:
  - 'set local applies to the transaction, so the two readings have to be in one psql session, which a single -c with semicolons gives you.'
  - 'current_setting is the function form of show and can be selected like any other value.'
  - 'The setconfig column is an array, so cast it to text before writing it out.'
  - 'Match the role row on setrole and the database row on setdatabase, since each has one of the two set and the other at zero.'
checks:
  - name: inside and after
    run: cd /home/learner/lab/sc-lab/scope && test -s tx.txt && cat tx.txt
    expect: |
      off
      on
  - name: attached to a role
    run: cd /home/learner/lab/sc-lab/scope && test -s role.txt && cat role.txt
    expect: |
      {synchronous_commit=off}
  - name: attached to a database
    run: cd /home/learner/lab/sc-lab/scope && test -s db.txt && cat db.txt
    expect: |
      {synchronous_commit=local}
  - name: a value it will not take
    run: cd /home/learner/lab/sc-lab/scope && test -s bad.txt && cat bad.txt
    expect: |
      invalid value for parameter "synchronous_commit": "bogus"
timeout: 300
solution: |
  cd /home/learner/lab/sc-lab/scope
  rm -f tx.txt role.txt db.txt bad.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/sc-lab/scope
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5764 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5764 PGDATABASE=postgres
  psql -w -tAq -c "begin; set local synchronous_commit = off; select current_setting('synchronous_commit'); commit; select current_setting('synchronous_commit');" > tx.txt
  psql -w -q -c "create role app login"
  psql -w -q -c "alter role app set synchronous_commit = off"
  psql -w -q -c "alter database postgres set synchronous_commit = local"
  psql -w -tAq -c "select setconfig::text from pg_db_role_setting where setrole <> 0" > role.txt
  psql -w -tAq -c "select setconfig::text from pg_db_role_setting where setdatabase <> 0" > db.txt
  psql -w -tAq -c "set synchronous_commit = bogus" 2>&1 | grep -o 'invalid value for parameter.*' > bad.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
```task
id: sc-wait
title: "A standby that is not there"
goal: |
  Build a cluster of your own on port 5765 in this folder, with autovacuum off, make a table, and then set `synchronous_standby_names` to the word standby1 and reload. Start an insert in the background, catch it waiting, cancel it, and write four files.

  1. `stand.txt` -- how many standbys `pg_stat_replication` reports.
  2. `wait.txt` -- the wait event type and wait event of the stuck session, separated by a pipe.
  3. `warn.txt` -- the warning line the cancelled client was given, without the level at the front.
  4. `after.txt` -- how many rows hold the value the insert was writing, after the cancel.
folder: /home/learner/lab/sc-lab/wait
setup: |
  mkdir -p /home/learner/lab/sc-lab/wait
  rm -f /home/learner/lab/sc-lab/wait/stand.txt /home/learner/lab/sc-lab/wait/wait.txt /home/learner/lab/sc-lab/wait/warn.txt /home/learner/lab/sc-lab/wait/after.txt
hints:
  - 'Background the insert with its output redirected to a file and its input from /dev/null, or it will read the rest of your script.'
  - 'Wait for the session to appear by polling pg_stat_activity for the wait event rather than sleeping for a guess.'
  - 'pg_cancel_backend takes the pid, which the same query gives you.'
  - 'The client is given a warning and a detail. Take the warning line and cut the level off the front of it.'
checks:
  - name: nothing is connected
    run: cd /home/learner/lab/sc-lab/wait && test -s stand.txt && cat stand.txt
    expect: |
      0
  - name: what it is waiting on
    run: cd /home/learner/lab/sc-lab/wait && test -s wait.txt && cat wait.txt
    expect: |
      IPC|SyncRep
  - name: what the client was told
    run: cd /home/learner/lab/sc-lab/wait && test -s warn.txt && cat warn.txt
    expect: |
      canceling wait for synchronous replication due to user request
  - name: and the row is there
    run: cd /home/learner/lab/sc-lab/wait && test -s after.txt && cat after.txt
    expect: |
      1
timeout: 300
solution: |
  cd /home/learner/lab/sc-lab/wait
  rm -f stand.txt wait.txt warn.txt after.txt ins.out
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/sc-lab/wait
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5765 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5765 PGDATABASE=postgres
  psql -w -q -c "create table t (i int)"
  psql -w -q -c "alter system set synchronous_standby_names = 'standby1'"
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 30 sh -c 'until [ "$(psql -w -tAq -c "show synchronous_standby_names")" = standby1 ]; do sleep 0.2; done'
  psql -w -tAq -c "select count(*) from pg_stat_replication" > stand.txt
  psql -w -q -c "insert into t values (4242)" > ins.out 2>&1 < /dev/null &
  timeout 30 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where wait_event = chr(83) || chr(121) || chr(110) || chr(99) || chr(82) || chr(101) || chr(112)")" = 1 ]; do sleep 0.2; done'
  psql -w -tAq -c "select wait_event_type, wait_event from pg_stat_activity where wait_event = 'SyncRep'" > wait.txt
  psql -w -tAq -c "select pg_cancel_backend(pid) from pg_stat_activity where wait_event = 'SyncRep'" > /dev/null
  timeout 30 sh -c 'until grep -q . ins.out 2>/dev/null; do sleep 0.2; done'
  grep -o 'canceling wait.*' ins.out > warn.txt
  psql -w -tAq -c "select count(*) from t where i = 4242" > after.txt
  psql -w -q -c "alter system reset synchronous_standby_names"
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
```
