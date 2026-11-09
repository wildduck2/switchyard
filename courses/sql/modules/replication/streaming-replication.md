---
id: streaming-replication
title: "Streaming replication"
summary: "Build a standby from a base backup, watch the log stream to it, and read every view and process that tells you it is working."
minutes: 50
objectives:
  - "Name the four settings and the three authentication lines a standby needs, and say which of them need a restart"
  - "Build a standby with pg_basebackup and start it, and read the eight log lines of its first start"
  - "Read pg_stat_replication and pg_stat_wal_receiver, and say which of the four positions each column reports"
  - "Say what a hot standby refuses, what it allows, and why an unlogged table is a hole in the copy"
  - "Keep a standby that was down with a slot, bring back one that was not with an archive, and cascade from a standby"
---

A backup is a copy of a database at a moment, and a restore is a copy of that moment onto a server you start by hand. This lesson is the same copy kept up to date by a second server that never stops applying, so that the moment is always a second ago and the server is already running.

The mechanism is the log. Everything the previous module wrote to disk, the primary also offers over a connection, and a standby reads it and replays it. There is nothing else to it. A physical standby is a cluster whose recovery never ends, as described in [[durability-and-recovery]], being fed by a socket instead of an archive.

This lab is a primary on port 5901 with its own data directory, its own archive, and a database of two thousand orders. The three standbys built in it run on 5902, 5903 and 5904, which is the shape of a real installation squeezed onto one machine.

## What a primary needs

Four settings decide whether a standby is possible at all, and this server already has them.

```console runnable
$ psql -w -c "select name, setting, unit from pg_settings where name in ('wal_level', 'max_wal_senders', 'max_replication_slots', 'hot_standby', 'wal_keep_size', 'wal_sender_timeout') order by name"
         name          | setting | unit 
-----------------------+---------+------
 hot_standby           | on      | 
 max_replication_slots | 10      | 
 max_wal_senders       | 10      | 
 wal_keep_size         | 0       | MB
 wal_level             | replica | 
 wal_sender_timeout    | 60000   | ms
(6 rows)
```

The log level has to be replica or above, because a log written at the minimal level leaves out the records a standby needs to rebuild an index page it did not see being built. The sender count is the number of replication connections the primary will accept at once, and it is a cap on standbys plus base backups plus anything else holding a replication connection open. The slot count is the number of slots that may exist, which is a different question answered later in this lesson. Hot standby decides whether a standby answers queries or merely replays in silence, and it is read on the standby rather than here.

Two of those four need a restart, which is why they are worth getting right before the first standby rather than during it. The log level and the sender count are both restart-only settings; the slot count is too. Hot standby is read at startup on the standby side.

The two timeouts are the ones that decide what happens when the network goes away rather than what happens when it works, and they appear again when the primary is stopped later in this lesson.

Then the authentication, which is where most first attempts fail.

```console runnable
$ grep -nE "^(local|host) +replication" p1/pg_hba.conf
124:local   replication     all                                     trust
125:host    replication     all             127.0.0.1/32            trust
126:host    replication     all             ::1/128                 trust
```

A replication connection does not name a database the way an ordinary connection does, so the database column of the entry that matches it holds the word replication rather than a name, and an entry whose database column says all does not match a replication connection at all. Those three lines are written by initdb, and a cluster whose administrator tidied them away has a standby that cannot connect whatever the password is, and an error message that says no entry rather than wrong password. The rules for the rest of that file are in [[client-authentication]]; this is the one line of it that is about replication.

The role needs an attribute as well.

```console runnable
$ psql -w -c "select rolname, rolsuper, rolreplication, rolcanlogin from pg_roles where rolname in ('learner', 'repl') order by rolname"
 rolname | rolsuper | rolreplication | rolcanlogin 
---------+----------+----------------+-------------
 learner | t        | t              | t
 repl    | f        | t              | t
(2 rows)
```

The replication attribute is the right to open a replication connection, and it is separate from superuser because a standby needs exactly that right and nothing else. The role here cannot read a single table and does not need to: the log it streams is the whole cluster, below the level of any permission.

The database to copy is small on purpose.

```console runnable
$ psql -w -d shop -c "select count(*) as orders, pg_size_pretty(pg_database_size('shop')) as database_size from orders"
 orders | database_size 
--------+---------------
   2000 | 7958 kB
(1 row)
```

Nothing is replicating yet.

```console runnable
$ psql -w -c "select count(*) as senders from pg_stat_replication"
 senders 
---------
       0
(1 row)
```

```console runnable
$ psql -w -c "select slot_name from pg_replication_slots"
 slot_name 
-----------
(0 rows)
```

Both of those views are empty, which is what a primary with no standbys looks like. They are the two views to learn in this lesson, and the rest of it is mostly reading them.

## The connection underneath

A standby is a client. It is worth connecting as one by hand once, because every message in the rest of the lesson comes from this protocol.

```console runnable
$ psql -w -tA "user=repl dbname=postgres replication=database" -c "IDENTIFY_SYSTEM" | awk -F'|' '{print "timeline " $2 ", database " $4 ", and a system identifier of " length($1) " digits"}'
timeline 1, database postgres, and a system identifier of 19 digits
```

That connection is not a normal one. The replication keyword in the connection string asks for the replication protocol, and the server answers with a tiny command set of its own rather than SQL. IDENTIFY_SYSTEM is the first thing every standby and every base backup sends, and it answers with the cluster's system identifier, the timeline the server is on, the position its log is currently at, and the database the connection landed in.

The system identifier is the number that makes a standby a copy of this cluster and not of some other one, and it is generated by initdb. Two clusters created from the same data are different clusters for the rest of their lives, and this is the number that says so.

The protocol has a few more commands.

```console runnable
$ psql -w -tA "user=repl dbname=postgres replication=database" -c "SHOW wal_level"
replica
```

```console runnable
$ psql -w -tA "user=repl dbname=postgres replication=database" -c "select 1 as sql_still_works"
1
```

SHOW works, and because the connection asked for a database, ordinary SQL works too. The commands this protocol adds are the ones that matter for replication: START_REPLICATION streams the log, BASE_BACKUP copies the cluster, and CREATE_REPLICATION_SLOT and DROP_REPLICATION_SLOT manage slots. Every program in this lesson speaks exactly this.

One more thing about the primary before building anything. The processes that do this work are ordinary background processes.

```console runnable
$ psql -w -c "select backend_type, count(*) from pg_stat_activity where backend_type in ('walsender', 'walwriter', 'archiver', 'checkpointer', 'client backend') group by backend_type order by backend_type"
  backend_type  | count 
----------------+-------
 archiver       |     1
 checkpointer   |     1
 client backend |     1
 walwriter      |     1
(4 rows)
```

There is no walsender yet, because a walsender is started per connection. The walwriter, the checkpointer and the archiver are the processes from [[durability-and-recovery]], doing the same work they always do; replication adds a process per standby and nothing else.

Finally, the control file, which is the one place that records what this server thinks it is.

```console runnable
$ pg_controldata -D p1 | grep -E "Database cluster state|wal_level setting|max_wal_senders setting"
Database cluster state:               in production
wal_level setting:                    replica
max_wal_senders setting:              10
```

A cluster in production is a cluster that is not recovering. The two settings copied into the control file are there because a standby reads them out of the copy and refuses to start if they are too low for what it has been asked to do, which is a mistake you want at startup rather than an hour into the night.


## The first standby

A standby starts life as a base backup, for the reason the previous module ended on: a dump is a description of rows and cannot be rolled forward, while a copy of the pages can be, and a standby is a copy that is being rolled forward continuously.

```console runnable
$ pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R -P 2>&1 | tail -1
31605/31605 kB (100%), 1/1 tablespace
```

Four switches, and each one is a decision. The log method streams the log on a second connection while the copy runs, so the finished directory is consistent on its own. The two slot switches create a replication slot named standby1 on the primary and record it in the copy, which is the arrangement that keeps the primary from recycling log this standby has not read. And the last switch is the one that turns a backup into a standby.

What arrived is a cluster.

```console runnable
$ ls -A s1 | tr '\n' ' '
PG_VERSION backup_label backup_manifest base global pg_commit_ts pg_dynshmem pg_hba.conf pg_ident.conf pg_logical pg_multixact pg_notify pg_replslot pg_serial pg_snapshots pg_stat pg_stat_tmp pg_subtrans pg_tblspc pg_twophase pg_wal pg_xact postgresql.auto.conf postgresql.conf standby.signal 
```

Two files in there are not copies of anything on the primary, and both were invented by the backup. The manifest and the label are the files from [[backup-and-restore]]; the other two are new.

```console runnable
$ cat s1/postgresql.auto.conf | head -3
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
primary_conninfo = 'user=repl passfile=''/home/learner/.pgpass'' channel_binding=prefer host=''/home/learner/lab/st'' port=5901 sslmode=prefer sslnegotiation=postgres sslcompression=0 sslcertmode=allow sslsni=1 ssl_min_protocol_version=TLSv1.2 gssencmode=prefer krbsrvname=postgres gssdelegation=0 target_session_attrs=any load_balance_hosts=disable dbname=postgres'
```

```console runnable
$ grep -oE "(user|host|port)=[^ ]+" s1/postgresql.auto.conf
user=repl
host=''/home/learner/lab/st''
port=5901
```

That is the connection string the standby will use, written out with every default spelled out, which is why it is four lines long when the part that matters is three words. The user, the host and the port are the ones to read: the host is the socket directory this lab uses, and the port is the primary. A password would never appear here even if one had been used, because the switch writes a reference to the password file instead.

```console runnable
$ grep -E "^primary_slot_name" s1/postgresql.auto.conf
primary_slot_name = 'standby1'
```

The slot name is recorded in the copy as an ordinary setting, so a standby that was built with a slot asks for that slot every time it connects, for the rest of its life or until somebody edits the file.

Then the file that makes this a standby rather than a restored backup.

```console runnable
$ ls -l s1/standby.signal | awk '{print $5 " bytes, named " $9}'
0 bytes, named s1/standby.signal
```

The signal file is empty. Its contents are not the instruction; its existence is. A cluster started with a file of that name in its data directory enters recovery and stays there, waiting for more log, rather than recovering to the end and opening for business. That single empty file is the difference between restoring a backup and running a standby.

And the slot the two slot switches created, which lives on the primary and not in the copy.

```console runnable
$ psql -w -c "select slot_name, slot_type, active, wal_status, restart_lsn is not null as has_a_position from pg_replication_slots"
 slot_name | slot_type | active | wal_status | has_a_position 
-----------+-----------+--------+------------+----------------
 standby1  | physical  | f      | reserved   | t
(1 row)
```

The slot is a row on the primary with a position in it. It is not active, because nothing is connected to it yet. Reserved means the log it needs is still on disk. Those two columns are the ones to watch later in this lesson, when a standby is down and the slot is the only thing standing between it and a rebuild.

Two settings of its own, and the copy can start.

```console runnable
$ printf '%s\n' "port = 5902" "unix_socket_directories = '/home/learner/lab/st'" "cluster_name = 'standby1'" >> s1/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D s1 -l s1.log start | tail -1
server started
```

The port and the socket directory are needed because this standby shares a machine with its primary, which a real standby does not. The cluster name is the useful one: it becomes the name this standby reports to the primary, and without it every standby in pg_stat_replication is called walreceiver.

The log of that first start is worth reading line by line, because these eight lines are a standby coming up and every one of them means something.

```console runnable
$ grep -vE "listening on|starting PostgreSQL" s1.log | sed -E "s/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]+ UTC/<time>/"
LOG:  database system was interrupted; last known up at <time>
LOG:  starting backup recovery with redo LSN 0/2000028, checkpoint LSN 0/2000080, on timeline ID 1
LOG:  entering standby mode
LOG:  redo starts at 0/2000028
LOG:  completed backup recovery with redo LSN 0/2000028 and end LSN 0/2000120
LOG:  consistent recovery state reached at 0/2000120
LOG:  database system is ready to accept read-only connections
LOG:  started streaming WAL from primary at 0/3000000 on timeline 1
```

The first line is the server noticing that the cluster it is starting was not shut down cleanly, which is true of every base backup, since the files were copied while the primary was running. The second and the fifth are the backup label being read and then finished with: the label said where redo has to begin and where the backup ended, and the server cannot open until it has replayed at least that far. Entering standby mode is the signal file being noticed. Redo starts at the position the label named.

Consistent recovery state is the important one. Until that line, the pages on disk are a mixture of ages and no query could be answered correctly; after it, the standby is a coherent snapshot of some moment, and the next line opens it for read-only connections. The last line is the walreceiver connecting and streaming, and from here the standby is seconds behind rather than minutes.

```console runnable
$ psql -w -p 5902 -c "select pg_is_in_recovery() as in_recovery, pg_postmaster_start_time() is not null as running"
 in_recovery | running 
-------------+---------
 t           | t
(1 row)
```

```console runnable
$ psql -w -p 5902 -d shop -c "select count(*) as orders, max(placed) as newest from orders"
 orders |   newest   
--------+------------
   2000 | 2026-10-27
(1 row)
```

A standby in recovery, serving the two thousand orders the primary had when the backup was taken, with no further work from anybody.

## The two views

Everything about a running standby is in two views, one on each side. On the primary:

```console runnable
$ psql -w -x -c "select usename, application_name, state, sync_state, sync_priority, client_addr is null as over_a_socket from pg_stat_replication"
-[ RECORD 1 ]----+----------
usename          | repl
application_name | standby1
state            | streaming
sync_state       | async
sync_priority    | 0
over_a_socket    | t
```

One row per connected standby. The user is the replication role, the application name is the cluster name set two blocks ago, the state is streaming, and the sync state is async, which means the primary does not wait for this standby before telling a client its commit is done. Synchronous replication is a setting away and is the subject of its own lesson. The client address is null because this connection came over a Unix socket; on a real pair it is the standby's address, which is usually how you tell two of them apart.

The same view has four positions in it, and they are the heart of the matter.

```console runnable
$ psql -w -c "select sent_lsn = write_lsn as sent_is_written, write_lsn = flush_lsn as written_is_flushed, flush_lsn = replay_lsn as flushed_is_replayed from pg_stat_replication"
 sent_is_written | written_is_flushed | flushed_is_replayed 
-----------------+--------------------+---------------------
 t               | t                  | t
(1 row)
```

Sent, written, flushed, replayed. The log the primary has handed to the socket, the log the standby has written, the log the standby has flushed to its own disk, and the log the standby has actually applied to its data files. On an idle pair all four are equal. Under load they spread out, and the differences are the only honest measure of how far behind a standby is: the gap between sent and flushed is how much is in flight, and the gap between flushed and replayed is how much the standby is safely holding but has not yet applied, which is the gap a query on the standby can see.

On the standby, the view is the other half of the same connection.

```console runnable
$ psql -w -p 5902 -x -c "select status, slot_name, sender_host, sender_port, receive_start_tli, received_tli, last_msg_send_time is not null as hears_from_it from pg_stat_wal_receiver"
-[ RECORD 1 ]-----+---------------------
status            | streaming
slot_name         | standby1
sender_host       | /home/learner/lab/st
sender_port       | 5901
receive_start_tli | 1
received_tli      | 1
hears_from_it     | t
```

Streaming, through the slot it was told to use, from that host and port, on timeline one, having heard from the primary recently. A standby that is connected has exactly one row here and a standby that is not has none, which makes this the cheapest health check there is.

The processes match the views.

```console runnable
$ ps -eo args | grep -E "walsender|walreceiver" | grep -v grep | sed -E "s#[0-9A-F]+/[0-9A-F]+#<position>#" | sort
postgres: standby1: walreceiver 
postgres: walsender repl [local] START_REPLICATION
```

One walsender on the primary, started for this connection and named after the role that opened it, and one walreceiver on the standby, named after the cluster name. Those two processes are the whole of streaming replication. Everything else in this lesson is about what happens when one of them cannot do its job.

```console runnable
$ pg_controldata -D s1 | grep -E "Database cluster state|Latest checkpoint's TimeLineID"
Database cluster state:               in archive recovery
Latest checkpoint's TimeLineID:       1
```

The standby's control file says it is in archive recovery, which is the state a standby is in permanently, and both servers are on timeline one. A timeline change is what a promotion causes, and it is the subject of the failover lesson.

```console runnable
$ psql -w -tAq -c "select system_identifier from pg_control_system()" > p-id.txt
```

```console runnable
$ psql -w -p 5902 -tAq -c "select system_identifier = $(cat p-id.txt) as the_same_cluster from pg_control_system()"
t
```

The same system identifier on both sides. That is the number from IDENTIFY_SYSTEM, and it is how a standby and a primary know they belong together. Point a standby at a cluster with a different identifier and it refuses the stream rather than quietly replaying somebody else's log.


## A write arriving

One row on the primary.

```console runnable
$ psql -w -d shop -c "insert into orders (amount, placed) values (99.50, '2026-06-01')"
INSERT 0 1
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -d shop -c "select count(*) as orders, sum(amount) as total from orders"
 orders |   total   
--------+-----------
   2001 | 108419.50
(1 row)
```

The wait loop is there because this is a lesson and not a race: it asks the standby for its count until the count matches the primary's. In practice the wait is a fraction of a second over a socket, and the row is on the standby before you can type the next command.

The standby can also say how far behind it is without being asked about any particular row.

```console runnable
$ psql -w -p 5902 -c "select pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() as nothing_left_to_replay, pg_last_xact_replay_timestamp() is not null as knows_the_time_of_the_last_one"
 nothing_left_to_replay | knows_the_time_of_the_last_one 
------------------------+--------------------------------
 t                      | t
(1 row)
```

The first column compares what the standby has received with what it has replayed, and equal means there is nothing left in the buffer waiting to be applied. The second is the commit time of the last transaction the standby replayed, which is the number a monitoring check should actually use, because the difference between it and the clock is the lag a user would notice. Both of those functions only work on a standby; on a primary the first is null and the second is too.

Back on the primary, the same lag is reported as three intervals.

```console runnable
$ psql -w -c "select write_lag is not null as has_write_lag, flush_lag is not null as has_flush_lag, replay_lag is not null as has_replay_lag from pg_stat_replication"
 has_write_lag | has_flush_lag | has_replay_lag 
---------------+---------------+----------------
 t             | t             | t
(1 row)
```

```console runnable
$ psql -w -c "select coalesce(extract(epoch from replay_lag), 0) < 1 as replayed_inside_a_second from pg_stat_replication"
 replayed_inside_a_second 
--------------------------
 t
(1 row)
```

Those three columns are the time it took the standby to write, flush and replay the most recent batch, measured by the primary from the moment it sent it. They are intervals rather than byte counts, and they are null until the standby has acknowledged something, which is why a brand new standby shows nulls for a moment and then numbers. On an idle pair the numbers are tiny; the honest way to print one in a lesson is to compare it with a threshold, because the actual microsecond count is different every time.

Now a write worth measuring.

```console runnable
$ psql -w -q -d shop -c "insert into orders (amount, placed) select 5, '2026-07-01' from generate_series(1, 20000)"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) = 0 as caught_up, pg_size_pretty(pg_wal_lsn_diff(sent_lsn, '0/0')) is not null as has_a_position from pg_stat_replication"
 caught_up | has_a_position 
-----------+----------------
 t         | t
(1 row)
```

Twenty thousand rows, and the standby has them. Caught up here means the primary's current write position and the standby's replay position are the same number, which is the strictest definition of up to date there is: not a count of rows, not a timestamp, but the same byte offset in the same log.

Four settings govern what happens between those positions.

```console runnable
$ psql -w -c "select name, setting, unit from pg_settings where name in ('wal_receiver_status_interval', 'wal_receiver_timeout', 'wal_sender_timeout', 'wal_retrieve_retry_interval') order by name"
             name             | setting | unit 
------------------------------+---------+------
 wal_receiver_status_interval | 10      | s
 wal_receiver_timeout         | 60000   | ms
 wal_retrieve_retry_interval  | 5000    | ms
 wal_sender_timeout           | 60000   | ms
(4 rows)
```

The status interval is how often the walreceiver reports its positions back even when nothing is happening, which is why an idle standby still shows a recent message time. The two timeouts are each side's patience: a sender that hears nothing from a standby for that long closes the connection, and a receiver that hears nothing from a primary does the same. The retry interval is how long a standby waits before trying again after its connection failed, and it is the number that decides how quickly the standby in a later section reconnects.


## What a standby will not do

A hot standby answers queries. That is the whole point of hot, and it is also where the surprises are, because a standby refuses several things that look like queries.

```console runnable
$ psql -w -p 5902 -d shop -c "insert into orders (amount, placed) values (1, '2026-01-01')" 2>&1 | head -2
ERROR:  cannot execute INSERT in a read-only transaction
```

```console runnable
$ psql -w -p 5902 -d shop -c "create table t (i int)" 2>&1 | head -2
ERROR:  cannot execute CREATE TABLE in a read-only transaction
```

```console runnable
$ psql -w -p 5902 -d shop -c "create temporary table t (i int)" 2>&1 | head -2
ERROR:  cannot execute CREATE TABLE in a read-only transaction
```

An insert, a create, and a temporary table, all refused with the same sentence. The last one catches people out: a temporary table is temporary and nobody else would ever see it, but creating one writes a catalog row, and a standby cannot write a catalog row because the catalog is part of the cluster it is replaying.

The state those three errors come from is visible as a setting.

```console runnable
$ psql -w -p 5902 -c "show transaction_read_only" -c "show default_transaction_read_only"
 transaction_read_only 
-----------------------
 on
(1 row)

 default_transaction_read_only 
-------------------------------
 off
(1 row)
```

Read-only is on for this transaction while the default for new transactions is off, and the difference matters. Nobody turned read-only on. Recovery forces it, transaction by transaction, and the default setting is left exactly where the primary had it. That is why promoting a standby makes it writable with no configuration change at all: the force goes away when recovery ends.

A sequence is the same story one level down.

```console runnable
$ psql -w -p 5902 -d shop -c "select nextval('orders_id_seq')" 2>&1 | head -2
ERROR:  cannot execute nextval() in a read-only transaction
```

Reading a sequence's current value works, because that is a read. Advancing it does not, because advancing a sequence writes a page and a log record. Any part of an application that calls nextval is a write, however much it looks like a function call.

Maintenance is refused for a different reason, and says so.

```console runnable
$ psql -w -p 5902 -d shop -c "vacuum orders" 2>&1 | head -2
ERROR:  cannot execute VACUUM during recovery
```

```console runnable
$ psql -w -p 5902 -d shop -c "analyze orders" 2>&1 | head -2
ERROR:  cannot execute ANALYZE during recovery
```

Those two say during recovery rather than in a read-only transaction. A vacuum on a standby would remove row versions the primary still intends to keep, and an analyze would write statistics into a catalog, so neither is a matter of permission: there is no sensible way to do them here. Statistics on a standby are whatever the primary last computed and replicated, which is a real consideration when a reporting query runs there, and the planner's view of them is the subject of [[configuration]].

The log control functions are blunter still.

```console runnable
$ psql -w -p 5902 -c "select pg_switch_wal()" 2>&1 | head -3
ERROR:  recovery is in progress
HINT:  WAL control functions cannot be executed during recovery.
```

Recovery is in progress, with a hint that names the whole family. Switching the log, taking a backup position, archiving a segment, all of them belong to the server that is writing the log, and there is exactly one of those.

Not everything is refused, though.

```console runnable
$ psql -w -p 5902 -c "checkpoint"
CHECKPOINT
```

```console runnable
$ psql -w -p 5902 -d shop -c "explain (costs off) select count(*) from orders"
        QUERY PLAN        
--------------------------
 Aggregate
   ->  Seq Scan on orders
(2 rows)
```

```console runnable
$ psql -w -p 5902 -d shop -c "set temp_buffers = '8MB'" -c "select count(*) as tracked_locally from pg_stat_all_tables where relname = 'orders'"
SET
 tracked_locally 
-----------------
               1
(1 row)
```

A checkpoint on a standby is accepted and is called a restartpoint internally: it writes the pages recovery has replayed and records how far it got, so that a standby restarted after a crash does not have to replay from the beginning. Explain works, because planning is a read. And SET works, because a setting is per session and lives in memory.

Then the hole in the copy.

```console runnable
$ psql -w -q -d shop -c "create unlogged table scratch (i int)"
```

```console runnable
$ psql -w -d shop -c "insert into scratch select generate_series(1, 500)" -c "insert into orders (amount, placed) values (3, '2026-08-01')" -c "select count(*) from scratch"
INSERT 0 500
INSERT 0 1
 count 
-------
   500
(1 row)
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -d shop -c "select relname, relpersistence from pg_class where relname = 'scratch'"
 relname | relpersistence 
---------+----------------
 scratch | u
(1 row)
```

```console runnable
$ psql -w -p 5902 -d shop -c "select count(*) from scratch" 2>&1 | head -2
ERROR:  cannot access temporary or unlogged relations during recovery
```

```console runnable
$ psql -w -d shop -c "select count(*) from scratch"
 count 
-------
   500
(1 row)
```

The table exists on the standby and reading it is an error. Nothing about the error is a mistake: an unlogged table writes no log records for its contents, so there is nothing for the standby to replay, and the only honest answers are to refuse the read or to return rows that are not there. Postgres refuses.

The catalog row arrived because creating the table is an ordinary logged change, which is why the table is listed with a persistence of u. What a standby holds for it is an empty file that will be truncated the next time the cluster starts normally. If part of an application keeps its scratch data in unlogged tables, as is often sensible on a primary, that part cannot run on a standby at all, and the error tells you so at the first select rather than quietly.


## A second standby, and telling them apart

Nothing about the first standby was special, so a second one is the same command with one switch removed.

```console runnable
$ pg_basebackup -U repl -D s2 -X stream -R > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c primary_slot_name s2/postgresql.auto.conf
0
```

No slot this time, which is a decision with consequences and the subject of the next section. Everything else is identical, so this standby needs the same two settings and the same start.

```console runnable
$ printf '%s\n' "port = 5903" "unix_socket_directories = '/home/learner/lab/st'" >> s2/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D s2 -l s2.log start | tail -1
server started
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "2" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, state, sync_state from pg_stat_replication order by application_name"
 application_name |   state   | sync_state 
------------------+-----------+------------
 standby1         | streaming | async
 walreceiver      | streaming | async
(2 rows)
```

Two standbys, and the second one is called walreceiver. That is the fallback name a walreceiver sends when it has nothing better, and a primary with four of them shows four rows all called walreceiver, with nothing in the view to tell you which is which. The reason is one unset setting.

```console runnable
$ psql -w -p 5903 -c "show cluster_name"
 cluster_name 
--------------
 
(1 row)
```

The cluster name is empty on this one, because nobody set it. There are two ways to give this standby a name, and the second one is worth seeing because it works without touching the standby's own configuration at all.

```console runnable
$ psql -w -p 5903 -c "alter system set primary_conninfo = 'user=repl host=/home/learner/lab/st port=5901 application_name=standby2'"
ALTER SYSTEM
```

```console runnable
$ psql -w -p 5903 -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ timeout 60 sh -c 'until [ "$(grep -c "started streaming" s2.log)" -ge 2 ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ tail -5 s2.log | sed -E "s#[0-9A-F]+/[0-9A-F]+#<position>#"
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "primary_conninfo" changed to "user=repl host=/home/learner/lab/st port=5901 application_name=standby2"
LOG:  WAL receiver process shutdown requested
FATAL:  terminating walreceiver process due to administrator command
LOG:  started streaming WAL from primary at <position> on timeline 1
```

Three log lines for one reload. The receiver was told to shut down, it did, with a FATAL that is not a problem, and a new one started with the new connection string. A primary_conninfo change is applied by reconnecting, which is the only way to apply it, and the reconnection is quick because the standby already knows where it got to.

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where application_name = (chr(115) || chr(116) || chr(97) || chr(110) || chr(100) || chr(98) || chr(121) || chr(50))")" = "1" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, state, sync_state from pg_stat_replication order by application_name"
 application_name |   state   | sync_state 
------------------+-----------+------------
 standby1         | streaming | async
 standby2         | streaming | async
(2 rows)
```

Now both standbys have names. The application name in the connection string wins over the cluster name, which makes it the setting to reach for when the standby's configuration is managed by somebody else and the primary's view needs to be readable. And the slot question is settled by the same file:

```console runnable
$ psql -w -p 5903 -tAq -c "select slot_name is null as no_slot_of_its_own from pg_stat_wal_receiver"
t
```

This standby has no slot of its own, which is the ordinary arrangement and is fine as long as the standby keeps up. The next section is what happens when it does not.


## A standby that was down

The useful question about a standby is not what happens while it works. It is what happens after an hour of not working, and the answer is different for the two standbys now running.

Stop the one with the slot.

```console runnable
$ pg_ctl -D s1 stop | tail -1
server stopped
```

```console runnable
$ psql -w -c "select application_name, state from pg_stat_replication order by application_name"
 application_name |   state   
------------------+-----------
 standby2         | streaming
(1 row)
```

```console runnable
$ psql -w -c "select slot_name, active, wal_status, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16 * 1024 * 1024 as holding_less_than_a_segment from pg_replication_slots"
 slot_name | active | wal_status | holding_less_than_a_segment 
-----------+--------+------------+-----------------------------
 standby1  | f      | reserved   | t
(1 row)
```

The slot is still there and is no longer active, which is what a slot is for: a row on the primary that remembers where an absent standby got to. Right now it is holding back less than a segment, because the standby only just left.

Then do an hour of work in a few seconds. Six writes, each followed by a log switch, which forces a new segment per write and is the quickest way to burn through log.

```console runnable
$ for i in 1 2 3 4 5 6; do psql -w -q -d shop -c "insert into orders (amount, placed) values (1, '2026-11-01')"; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done
```

```console runnable
$ psql -w -c "checkpoint" -c "checkpoint"
CHECKPOINT
CHECKPOINT
```

```console runnable
$ psql -w -c "select slot_name, active, wal_status, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) > 16 * 1024 * 1024 as holding_more_than_a_segment from pg_replication_slots"
 slot_name | active | wal_status | holding_more_than_a_segment 
-----------+--------+------------+-----------------------------
 standby1  | f      | reserved   | t
(1 row)
```

```console runnable
$ ls p1/pg_wal | grep -cE "^[0-9A-F]{24}$" | awk '{print $1 " segments still in pg_wal"}'
9 segments still in pg_wal
```

```console runnable
$ ls arch | grep -cE "^[0-9A-F]{24}$" | awk '{print $1 " segments in the archive"}'
10 segments in the archive
```

The slot is now holding back more than a segment of log, and nine segments are still in pg_wal on a cluster that would normally keep two or three. That is the slot doing its job and the cost of it being paid: the primary cannot recycle a segment the slot has not released, so a slot for a standby that never comes back is a disk that fills up. The archive has the same segments, because this primary archives as well, which is the arrangement the previous module ended on.

Start the standby and it simply catches up.

```console runnable
$ pg_ctl -D s1 -l s1.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -d shop -c "select count(*) as orders, max(placed) as newest from orders"
 orders |   newest   
--------+------------
  22008 | 2026-11-01
(1 row)
```

```console runnable
$ psql -w -c "select slot_name, active, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16 * 1024 * 1024 as holding_less_than_a_segment from pg_replication_slots"
 slot_name | active | holding_less_than_a_segment 
-----------+--------+-----------------------------
 standby1  | t      | t
(1 row)
```

Everything the standby missed was still on the primary, so it streamed the lot and the slot is current again. No archive, no base backup, no decisions. That is the whole argument for a slot per standby.

Now the other one, which has no slot.

```console runnable
$ pg_ctl -D s2 stop | tail -1
server stopped
```

```console runnable
$ for i in 1 2 3 4 5 6; do psql -w -q -d shop -c "insert into orders (amount, placed) values (2, '2026-11-15')"; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done
```

```console runnable
$ psql -w -c "checkpoint" -c "checkpoint"
CHECKPOINT
CHECKPOINT
```

```console runnable
$ ls p1/pg_wal | grep -cE "^[0-9A-F]{24}$" | awk '{print $1 " segments still in pg_wal"}'
13 segments still in pg_wal
```

```console runnable
$ psql -w -c "select slot_name, active, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16 * 1024 * 1024 as holding_less_than_a_segment from pg_replication_slots"
 slot_name | active | holding_less_than_a_segment 
-----------+--------+-----------------------------
 standby1  | t      | t
(1 row)
```

The same six writes and the same two checkpoints, and this time the only slot on the primary belongs to a standby that is up to date, so there is nothing to stop the primary recycling. The segments the stopped standby needs are gone.

```console runnable
$ pg_ctl -D s2 -l s2b.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until grep -q "has already been removed" s2b.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -oE "requested WAL segment [0-9A-F]{24} has already been removed" s2b.log | sed -E "s/[0-9A-F]{24}/<segment>/" | sort -u
requested WAL segment <segment> has already been removed
```

That is the message that sends people to the documentation, and it means exactly what it says: the standby asked to stream from a position whose segment no longer exists on the primary. The segment name is masked here because it depends on how much log this lab happened to write, but in real life it is the detail to copy into the ticket.

What matters next is what the standby does about it.

```console runnable
$ psql -w -p 5903 -c "select pg_is_in_recovery() as still_up, count(*) as receivers from pg_stat_wal_receiver"
 still_up | receivers 
----------+-----------
 t        |         0
(1 row)
```

```console runnable
$ psql -w -p 5903 -d shop -c "select count(*) as rows_it_can_serve, max(placed) as newest from orders"
 rows_it_can_serve |   newest   
-------------------+------------
             22008 | 2026-11-01
(1 row)
```

```console runnable
$ psql -w -d shop -c "select count(*) as rows_on_the_primary, max(placed) as newest from orders"
 rows_on_the_primary |   newest   
---------------------+------------
               22014 | 2026-11-15
(1 row)
```

It stays up. It is still a standby, it has no receiver, and it serves every row it had when it was stopped, which is six rows and two weeks of orders behind the primary. A standby that cannot stream is not a standby that is down, and an application reading from it gets stale answers with no error at all. That is the failure to monitor for, and the view to monitor is the one that now has no rows in it.

The way back is the archive, and it is one setting.

```console runnable
$ pg_ctl -D s2 stop | tail -1
server stopped
```

```console runnable
$ printf '%s\n' "restore_command = 'cp /home/learner/lab/st/arch/%f %p'" >> s2/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D s2 -l s2c.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until grep -q "started streaming" s2c.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -cE "restored log file" s2c.log | awk '{print $1 " segments came out of the archive"}'
6 segments came out of the archive
```

```console runnable
$ grep -E "restored log file|started streaming" s2c.log | head -3 | sed -E "s/\"[0-9A-F]{24}\"/\"<segment>\"/" | sed -E "s#[0-9A-F]+/[0-9A-F]+#<position>#"
LOG:  restored log file "<segment>" from archive
LOG:  restored log file "<segment>" from archive
LOG:  restored log file "<segment>" from archive
```

The standby read six segments out of the archive, one at a time, replayed them, and when it reached a position the primary still has, it switched to streaming on its own. No new base backup, and nothing to do by hand beyond the one line. This is why a primary that archives is worth the trouble even when every standby streams: the archive is the gap between what the primary still has and what a standby needs.

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5903 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5903 -d shop -c "select count(*) as orders, max(placed) as newest from orders"
 orders |   newest   
--------+------------
  22014 | 2026-11-15
(1 row)
```

Current again, with the same count as the primary.

Two settings exist for the same problem, from the other direction.

```console runnable
$ psql -w -c "select name, setting, unit from pg_settings where name in ('wal_keep_size', 'max_slot_wal_keep_size') order by name"
          name          | setting | unit 
------------------------+---------+------
 max_slot_wal_keep_size | -1      | MB
 wal_keep_size          | 0       | MB
(2 rows)
```

The first keeps a fixed amount of log on the primary whatever the standbys are doing, which buys a standby a fixed amount of downtime and is the cheap insurance for a pair with no archive. The second is the limit on how much log a slot may hold, with minus one meaning no limit, which is the default and the reason a forgotten slot can fill a disk. Setting it turns a disk-full incident into a standby that has to be rebuilt, which is a trade worth making deliberately rather than by accident.


## When the primary goes away

A standby losing its primary is not a failover. It is a standby with nothing to read, and it is worth seeing on purpose once, because the log lines are the ones you will meet at three in the morning.

```console runnable
$ pg_ctl -D p1 stop | tail -1
server stopped
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "select count(*) from pg_stat_wal_receiver")" = "0" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -E "replication terminated|End of WAL|could not send|invalid socket|waiting for WAL" s1.log | sed -E "s#[0-9A-F]+/[0-9A-F]+#<position>#" | sed -E "s#/home/learner/lab/st/\.s\.PGSQL\.5901#<the socket>#" | head -5
LOG:  replication terminated by primary server
DETAIL:  End of WAL reached on timeline 1 at <position>.
FATAL:  could not send end-of-streaming message to primary: server closed the connection unexpectedly
	invalid socket
LOG:  waiting for WAL to become available at <position>
```

Read those in order. Replication terminated by primary server is the sender closing the connection, which a clean shutdown does politely. The detail line names the position the log stopped at, which is the last byte this standby will ever get from this primary unless it comes back. The FATAL is the receiver failing to say goodbye to a socket that has already gone, which looks alarming and is not: the connection it wanted to write to is the one that just closed. And the last line is the standby going into the state it will stay in, waiting for the log to become available, retrying every few seconds.

```console runnable
$ psql -w -p 5902 -d shop -c "select count(*) as orders, max(placed) as newest from orders"
 orders |   newest   
--------+------------
  22014 | 2026-11-15
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_is_in_recovery() as still_a_standby, count(*) as receivers from pg_stat_wal_receiver"
 still_a_standby | receivers 
-----------------+-----------
 t               |         0
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() as replayed_all_it_has"
 replayed_all_it_has 
---------------------
 t
(1 row)
```

It is still a standby, it has no receiver, and it has replayed everything it ever received. That last column is the one that distinguishes this from the stale standby of the previous section: that one was missing log it knew about, this one has applied every byte it was ever given. Both of them answer queries, and only the primary's absence tells them apart.

Then the primary comes back.

```console runnable
$ pg_ctl -D p1 -l p1.log -o "-p 5901" start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, state from pg_stat_replication order by application_name"
 application_name |   state   
------------------+-----------
 standby1         | streaming
 standby2         | streaming
(2 rows)
```

```console runnable
$ psql -w -d shop -c "insert into orders (amount, placed) values (42, '2026-12-01')"
INSERT 0 1
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -d shop -c "select count(*) as orders, max(placed) as newest from orders"
 orders |   newest   
--------+------------
  22015 | 2026-12-01
(1 row)
```

Both standbys reconnected on their own and both are streaming, with no intervention anywhere, and a new write reaches them. A standby retries for as long as it takes, which is the behaviour you want on a network that comes and goes and the behaviour that makes the stale standby of the previous section so easy to miss: a standby that cannot stream looks exactly like a standby whose primary is briefly away.


## Cascading, and the limit on connections

A standby can feed another standby. The copy is taken from the standby rather than the primary, which is how a second site gets a standby without a second stream across the link between them.

```console runnable
$ pg_basebackup -p 5902 -U repl -D s3 -X stream -R > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -E "BACKUP FROM|START TIMELINE" s3/backup_label
BACKUP FROM: standby
START TIMELINE: 1
```

The label says the backup came from a standby. That is the only difference in the copy: a backup taken from a standby is a backup of the same cluster at a slightly older position, taken without touching the primary at all, which on a busy primary is the whole reason to do it.

What the copy inherits is the interesting part.

```console runnable
$ grep -nE "^primary_conninfo" s3/postgresql.auto.conf | grep -oE "^[0-9]+:primary_conninfo|port=[0-9]+"
3:primary_conninfo
port=5901
8:primary_conninfo
port=5902
```

```console runnable
$ grep -nE "^primary_slot_name" s3/postgresql.auto.conf
4:primary_slot_name = 'standby1'
```

Two connection strings, because the copy carries the standby's own and the switch appended a new one, and the last one wins. And one line that should not be there at all: the slot name belonging to the server this copy was made from. That slot exists on the primary, not on the standby this copy will stream from, so the copy asks a server that has never heard of it.

```console runnable
$ printf '%s\n' "port = 5904" "unix_socket_directories = '/home/learner/lab/st'" "cluster_name = 'standby3'" >> s3/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D s3 -l s3.log start | tail -1
server started
```

```console runnable
$ timeout 60 sh -c 'until grep -q "could not start WAL streaming" s3.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -oE "could not start WAL streaming: ERROR:  replication slot \"[a-z0-9]+\" does not exist" s3.log | sort -u
could not start WAL streaming: ERROR:  replication slot "standby1" does not exist
```

That error is worth meeting once, because nothing in it says the word cascade and the fix is not obvious from the message. The copy is asking for a slot by the name it inherited, the server it is asking has no such slot, and the standby retries that question for ever. The fix is one line, and an empty slot name is how you say no slot at all.

```console runnable
$ pg_ctl -D s3 stop | tail -1
server stopped
```

```console runnable
$ printf '%s\n' "primary_slot_name = ''" >> s3/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D s3 -l s3b.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "select count(*) from pg_stat_replication")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -c "select application_name, state, sync_state from pg_stat_replication"
 application_name |   state   | sync_state 
------------------+-----------+------------
 standby3         | streaming | async
(1 row)
```

```console runnable
$ psql -w -c "select application_name, state from pg_stat_replication order by application_name"
 application_name |   state   
------------------+-----------
 standby1         | streaming
 standby2         | streaming
(2 rows)
```

The cascaded standby appears in the middle server's view, not the primary's, and the primary still shows the two standbys it had. That is the point of a cascade: the primary pays for one stream and the middle server pays for the second one, which is how a hundred read replicas are fed without a hundred connections to the primary.

```console runnable
$ psql -w -d shop -c "insert into orders (amount, placed) values (7, '2026-12-15')"
INSERT 0 1
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5904 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5904 -d shop -c "select count(*) as orders, max(placed) as newest from orders"
 orders |   newest   
--------+------------
  22016 | 2026-12-15
(1 row)
```

```console runnable
$ psql -w -p 5904 -x -c "select status, sender_port, slot_name is null as no_slot_of_its_own from pg_stat_wal_receiver"
-[ RECORD 1 ]------+----------
status             | streaming
sender_port        | 5902
no_slot_of_its_own | t
```

```console runnable
$ psql -w -p 5902 -c "select count(*) as slots_on_the_middle_server from pg_replication_slots"
 slots_on_the_middle_server 
----------------------------
                          0
(1 row)
```

A write on the primary reaches the third server through the second one, with the same lag arithmetic applied twice. The receiver on the cascaded standby reports the middle server's port as its sender, and it has no slot of its own; and the middle server has no slots at all, because a cascading standby is allowed to feed another standby without one. It could have a slot if it were asked for, and on a cascade worth keeping it should have one, for exactly the reason the previous section gave.

Then the setting that counts all of this.

```console runnable
$ psql -w -c "select count(*) as senders_on_the_primary, current_setting('max_wal_senders') as allowed from pg_stat_replication"
 senders_on_the_primary | allowed 
------------------------+---------
                      2 | 10
(1 row)
```

```console runnable
$ psql -w -c "alter system set max_wal_senders = 2"
ALTER SYSTEM
```

```console runnable
$ pg_ctl -D p1 restart -l p1.log -o "-p 5901" > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

Two standbys and a limit of two, which is a configuration that looks correct and is a trap.

```console runnable
$ pg_basebackup -U repl -D bbfail -X stream 2>&1 | sed -E "s#/home/learner/lab/st/\.s\.PGSQL\.5901#<the socket>#" | head -2
pg_basebackup: error: connection to server on socket "<the socket>" failed: FATAL:  number of requested standby connections exceeds "max_wal_senders" (currently 2)
```

```console runnable
$ ls bbfail 2>&1 | head -1
ls: cannot access 'bbfail': No such file or directory
```

A base backup is a replication connection. With the default log method it is two, one for the data and one for the log stream, so a limit chosen to fit exactly the standbys you have is a limit that refuses your next backup. The number to set is the standbys you expect plus two for a backup plus room for the ones that have not reconnected yet, and the error is clear enough that nobody who reads it will be confused for long, which is small comfort at the start of a backup window.

```console runnable
$ psql -w -c "alter system set max_wal_senders = 10"
ALTER SYSTEM
```

```console runnable
$ pg_ctl -D p1 restart -l p1.log -o "-p 5901" > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ pg_basebackup -U repl -D bbok -X none > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ rm -rf bbok
```

Put back, both standbys reconnected, and the next backup works. The other way to fit into a tight limit is the one that switch shows: a backup that collects no log takes one connection rather than two, at the cost of needing an archive to be restorable. And the setting needs a restart, which is the last thing worth remembering about it, because raising the sender count on a primary that is refusing connections is not something you can do while it is refusing them.


## The same job in MySQL

MySQL replicates the same way in outline and with different names for every part. The log is the binary log, the sender is a dump thread, the receiver is the IO thread, and the thing that applies the log is a separate applier thread, which is the one real structural difference: in Postgres one process receives and one process replays, and in MySQL the receiving and the applying are two threads that can be started and stopped independently.

Everything here runs against two servers of its own on ports 3307 and 3308, so the course server is left alone.

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/st/my/src --user=learner > my/i1.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/st/my/rep --user=learner > my/i2.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/st/my/src --port=3307 --socket=/home/learner/lab/st/my/src.sock --pid-file=/home/learner/lab/st/my/src.pid --mysqlx=0 --log-error=/home/learner/lab/st/my/src.err --server-id=1 --log-bin=/home/learner/lab/st/my/src/binlog --gtid-mode=ON --enforce-gtid-consistency=ON --bind-address=127.0.0.1 < /dev/null > /dev/null 2>&1 &
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/st/my/rep --port=3308 --socket=/home/learner/lab/st/my/rep.sock --pid-file=/home/learner/lab/st/my/rep.pid --mysqlx=0 --log-error=/home/learner/lab/st/my/rep.err --server-id=2 --log-bin=/home/learner/lab/st/my/rep/binlog --relay-log=/home/learner/lab/st/my/rep/relay --gtid-mode=ON --enforce-gtid-consistency=ON --bind-address=127.0.0.1 < /dev/null > /dev/null 2>&1 &
```

```console runnable
$ timeout 120 sh -c 'until mysqladmin --no-defaults -h 127.0.0.1 -P 3307 -u root ping > /dev/null 2>&1 && mysqladmin --no-defaults -h 127.0.0.1 -P 3308 -u root ping > /dev/null 2>&1; do sleep 0.5; done'; echo "exit $?"
exit 0
```

Two data directories, two servers, and the source started with three switches that matter. A server identifier, because replication refuses to work between two servers that claim the same number. The binary log, which is off by default on a server with no identifier and is the whole mechanism. And global transaction identifiers, which are the modern way to say where a replica has got to.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select @@server_id, @@log_bin, @@gtid_mode"
+-------------+-----------+-------------+
| @@server_id | @@log_bin | @@gtid_mode |
+-------------+-----------+-------------+
|           1 |         1 | ON          |
+-------------+-----------+-------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select @@server_id, @@gtid_mode, @@read_only, @@super_read_only"
+-------------+-------------+-------------+-------------------+
| @@server_id | @@gtid_mode | @@read_only | @@super_read_only |
+-------------+-------------+-------------+-------------------+
|           2 | ON          |           0 |                 0 |
+-------------+-------------+-------------+-------------------+
```

The replica has an identifier of its own, the same GTID mode, and the two read-only settings both off, which is worth noticing now and is the subject of a surprise later in this section.

A database and some rows on the source.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create database shop; create table shop.orders (id bigint primary key, amount decimal(10,2) not null)"
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "set session cte_max_recursion_depth = 5000; insert into shop.orders (id, amount) select seq, 10 + (seq % 90) from (with recursive s(seq) as (select 1 union all select seq + 1 from s where seq < 2000) select seq from s) q"
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select count(*) as orders, sum(amount) as total from shop.orders"
+--------+-----------+
| orders | total     |
+--------+-----------+
|   2000 | 108320.00 |
+--------+-----------+
```

Then an account for the replica to use, with the one privilege it needs.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create user 'repl'@'%' identified by 'labpass'; grant replication slave on *.* to 'repl'@'%'"
```

Replication slave is the equivalent of the replication attribute in Postgres, and like it, it is the right to read the log rather than the right to read any table.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "show binary log status\G" | grep -E "File|Position|Executed_Gtid_Set" | sed -E "s/^ +//" | sed -E "s/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<the source uuid>/" | sed -E "s/^Position: [0-9]+/Position: <a byte offset>/"
File: binlog.000001
Position: <a byte offset>
Executed_Gtid_Set: <the source uuid>:1-5
```

That is the source's position, stated three ways. The file and the offset are the old coordinate, the one a replica used before GTIDs and the one a dump still records in the comment the backup module showed. The executed set is the modern coordinate: every transaction this server has ever committed, named by the server that first committed it and a number, which makes it meaningful on any server rather than only on this one.

Now the replica is told where to stream from.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "change replication source to source_host='127.0.0.1', source_port=3307, source_user='repl', source_password='labpass', source_auto_position=1, get_source_public_key=1, source_connect_retry=5, source_retry_count=20"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 120 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" 2>/dev/null)" = "2000" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select count(*) as orders, sum(amount) as total from shop.orders"
+--------+-----------+
| orders | total     |
+--------+-----------+
|   2000 | 108320.00 |
+--------+-----------+
```

One statement and the rows arrive. Read the statement again, because every clause in it is a decision. The host, port, user and password are the connection. Automatic position is the switch that says to use the executed set rather than a file and an offset, which is what makes this arrangement survive a source that was restarted or a replica that was rebuilt. The public key clause is a detail of how this version authenticates over a plain connection. And the retry clauses are how long the IO thread keeps trying when the source is not there, which is used at the end of this section.

The state is in one statement with a vertical terminator.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_State|Source_Host|Source_Port|Source_User|Replica_IO_Running|Replica_SQL_Running:|Seconds_Behind_Source|Auto_Position|Replica_SQL_Running_State" | sed -E "s/^ +//"
Replica_IO_State: Waiting for source to send event
Source_Host: 127.0.0.1
Source_User: repl
Source_Port: 3307
Replica_IO_Running: Yes
Replica_SQL_Running: Yes
Seconds_Behind_Source: 0
Replica_SQL_Running_State: Replica has read all relay log; waiting for more updates
Auto_Position: 1
```

Read it as four facts. The IO state is a sentence rather than a code, and waiting for the source to send an event is the normal idle one. Both threads are running. Seconds behind the source is zero, and it is worth knowing that this column measures the applier against the timestamp in the event it is applying, so it reads zero on an idle replica even when the IO thread has been disconnected for an hour. And automatic position confirms the GTID arrangement.

The same information lives in two tables that are easier to query.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select channel_name, service_state from performance_schema.replication_connection_status; select channel_name, service_state from performance_schema.replication_applier_status"
+--------------+---------------+
| channel_name | service_state |
+--------------+---------------+
|              | ON            |
+--------------+---------------+
+--------------+---------------+
| channel_name | service_state |
+--------------+---------------+
|              | ON            |
+--------------+---------------+
```

Those are the two halves: the connection and the applier, each with a service state. A monitoring check that reads these two rows learns what the long status statement says, in a form a query can compare.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders (id, amount) values (3000, 99.50)"
```

```console runnable
$ timeout 60 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders")" = "2001" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select @@gtid_executed" | sed -E "s/[0-9a-f-]{36}/<the source uuid>/"
<the source uuid>:1-6
```

A write and its arrival, and then the source's executed set with one more transaction in it than before. That number is the replica's measure of how far behind it is: the difference between the source's executed set and its own.

## Two threads, not one

Stopping the receiving thread while the applier keeps running is a thing MySQL can do and Postgres cannot.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica io_thread"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:" | sed -E "s/^ +//"
Replica_IO_Running: No
Replica_SQL_Running: Yes
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders (id, amount) values (3001, 30.00)"
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " on the source"}'
2002 on the source
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " on the replica"}'
2001 on the replica
```

The source has a row the replica does not, and the replica is not broken: its applier has applied everything it was given and is waiting for more, and nothing is arriving because the thread that collects events is stopped. This is the same stale standby as the Postgres section, reached in one statement, and the reason to show it is that the only thing wrong with that replica is one thread.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "start replica io_thread"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders")" = "2002" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

Started again, and the gap closes from the relay log. The events the IO thread collects are written to the relay log first and read from it by the applier, which is why the two can run at different speeds and why a replica that is applying slowly still has the events safely on its own disk.

## A replica that accepts writes

This is the mistake that bites people who come to MySQL from Postgres, where a standby refuses writes because recovery forces it.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "insert into shop.orders (id, amount) values (5000, 1.00)"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " on the replica"}'
2003 on the replica
```

The write succeeded. A MySQL replica is an ordinary server that happens to be applying somebody else's log, and nothing in the arrangement stops a client writing to it. The row counts have now diverged, and nothing has reported a problem.

What happens next is the problem.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders (id, amount) values (5000, 2.00)"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select service_state from performance_schema.replication_applier_status")" = "OFF" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:|Last_SQL_Errno" | sed -E "s/^ +//"
Replica_IO_Running: Yes
Replica_SQL_Running: No
Last_SQL_Errno: 1062
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Last_SQL_Error:" | sed -E "s/^ +//" | sed -E "s/[0-9a-f-]{36}/<the source uuid>/" | cut -c1-120
Last_SQL_Error: Coordinator stopped because there were error(s) in the worker(s). The most recent failure being: Worker 
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select id, amount from shop.orders where id = 5000"
+------+--------+
| id   | amount |
+------+--------+
| 5000 |   1.00 |
+------+--------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select id, amount from shop.orders where id = 5000"
+------+--------+
| id   | amount |
+------+--------+
| 5000 |   2.00 |
+------+--------+
```

The source committed the same key, the event reached the replica, and the applier could not apply it because the replica already had a row with that key and a different value. The applier stopped, with the duplicate key error number and a message naming the worker and the transaction it was applying. The two servers now hold different values for the same row and replication is not running.

That state is recoverable because the replica is wrong by definition.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica; delete from shop.orders where id = 5000; start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select service_state from performance_schema.replication_applier_status")" = "ON" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select id, amount from shop.orders where id = 5000"
+------+--------+
| id   | amount |
+------+--------+
| 5000 |   2.00 |
+------+--------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_SQL_Running:|Last_SQL_Errno" | sed -E "s/^ +//"
Replica_SQL_Running: Yes
Last_SQL_Errno: 0
```

Stop, remove the row that was never the source's, start again, and the applier replays the transaction it was stuck on and carries on. The replica now has the source's value and the error number is back to zero. In a real incident the hard part is not the three statements, it is knowing which rows were written locally, which is why the next statement is the one to run on every replica before it is ever used.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "set global super_read_only = on"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "insert into shop.orders (id, amount) values (600, 1.00)" 2>&1 | head -2
ERROR 1290 (HY000) at line 1: The MySQL server is running with the --super-read-only option so it cannot execute this statement
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:" | sed -E "s/^ +//"
Replica_IO_Running: Yes
Replica_SQL_Running: Yes
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select @@read_only, @@super_read_only"
+-------------+-------------------+
| @@read_only | @@super_read_only |
+-------------+-------------------+
|           1 |                 1 |
+-------------+-------------------+
```

Super read-only makes the server refuse writes from everybody, including accounts with the privilege that would otherwise be allowed through, and setting it turns the ordinary read-only setting on as well. The applier is not affected, which is the point: both threads are still running after the setting is on, because the applier is exempt by design. A MySQL replica that nobody has set this on is a server anybody can write to, and the divergence above is what that means in practice.

## When the source goes away

```console runnable
$ mysqladmin --no-defaults -h 127.0.0.1 -P 3307 -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select last_error_number from performance_schema.replication_connection_status")" != "0" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:|Last_IO_Errno" | sed -E "s/^ +//"
Replica_IO_Running: Connecting
Replica_SQL_Running: Yes
Last_IO_Errno: 2003
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Last_IO_Error:" | sed -E "s/^ +//" | sed -E "s#attempt [0-9]+/20#attempt <n> of 20#" | cut -c1-200
Last_IO_Error: Error reconnecting to source 'repl@127.0.0.1:3307'. This was attempt <n> of 20, with a delay of 5 seconds between attempts. Message: Can't connect to MySQL server on '127.0.0.1:3307' (1
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " rows, still being served"}'
2003 rows, still being served
```

The connection thread is retrying rather than stopped, the error number is the one every network tool returns for a refused connection, and the message is explicit about how many attempts it has made and how long it will keep going. The applier is still running, and the replica is serving its rows. That is the same picture as the Postgres standby whose primary went away, with better wording.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select replace(@@gtid_executed, char(10), ' ')" | sed -E "s/[0-9a-f-]{36}/<the source uuid>/" | sed -E "s/[0-9a-f-]{36}/<the replica uuid>/"
<the source uuid>:1-8, <the replica uuid>:1-2
```

That executed set is the one piece of evidence the whole section was for. It names two servers: the source, with eight transactions, and the replica itself, with two, because the local write and the delete that cleaned it up were transactions of its own and are recorded as such for ever. A replica that has been written to carries the proof in its GTID set, which is how you find out that somebody did it.

```console runnable
$ ls my/rep | grep -E "^relay" | sed -E "s/relay\.[0-9]+/relay.<n>/" | sort -u | tr '\n' ' '
relay.<n> relay.index 
```

```console runnable
$ mysqladmin --no-defaults -h 127.0.0.1 -P 3308 -u root shutdown; echo "exit $?"
exit 0
```

The relay log is the replica's copy of what it collected, and the index file is the list of those files, which is the same arrangement as the binary log on the source. Both servers are shut down now, and the course server was never touched.


## SQLite, which has nothing to stream

There is no server, so there is no connection, no sender and no receiver. What SQLite does have is a write-ahead log in a file, and copying that file to another machine is replication of a kind, which is worth seeing because it is exactly the mechanism with all the software removed.

```console runnable
$ sqlite3 lite/shop.db "pragma journal_mode = wal; create table orders (id integer primary key, amount real not null)"
wal
```

```console runnable
$ printf '%s\n' "pragma wal_autocheckpoint = 0;" "insert into orders (amount) select 10.0 + (value % 90) from generate_series(1, 2000);" "insert into orders (amount) values (99.5);" ".shell wc -c lite/shop.db lite/shop.db-wal" ".shell cp lite/shop.db lite/shop.db-wal standby/" | sqlite3 lite/shop.db
0
 8192 lite/shop.db
32992 lite/shop.db-wal
41184 total
```

```console runnable
$ sqlite3 lite/shop.db "select count(*) from orders"
2001
```

Two thousand rows, and the database file is one page. Everything that was inserted is in the log beside it, because the automatic checkpoint was turned off and nothing has moved it across. That is the state this section needs: a database whose contents are in the log.

```console runnable
$ ls -l standby | awk 'NR > 1 {print $5, $9}'
8192 shop.db
32992 shop.db-wal
```

```console runnable
$ sqlite3 standby/shop.db "select count(*) from orders"
2001
```

```console runnable
$ sqlite3 standby/shop.db "pragma integrity_check"
ok
```

Copying both files gives a database with every row and a clean integrity check. Two files copied together is a standby, and the copy is as current as the moment the pair was taken.

Then the part that makes it replication rather than a backup. Delete the copy, write more rows, and copy the two files separately.

```console runnable
$ rm -f standby/shop.db standby/shop.db-wal
```

```console runnable
$ printf '%s\n' "pragma wal_autocheckpoint = 0;" "insert into orders (amount) values (1.0), (2.0), (3.0);" ".shell cp lite/shop.db standby/base-only.db" ".shell cp lite/shop.db standby/with-log.db" ".shell cp lite/shop.db-wal standby/with-log.db-wal" ".shell ls standby" | sqlite3 lite/shop.db
0
base-only.db
with-log.db
with-log.db-wal
```

```console runnable
$ sqlite3 lite/shop.db "select count(*) from orders"
2004
```

```console runnable
$ sqlite3 standby/base-only.db "select count(*) from orders"
2001
```

```console runnable
$ sqlite3 standby/with-log.db "select count(*) from orders"
2004
```

The base file alone is three rows behind, because those rows have never been written into it. The base plus the log is current. Shipping the log file to a second machine and letting it be opened there is the whole of what streaming replication does, in two copies and no software: everything committed is in the log, and whoever has the log has the rows.

```console runnable
$ sqlite3 standby/base-only.db "pragma integrity_check"
ok
```

And the trap is that the stale copy is not damaged. It passes an integrity check, it opens, it answers queries, and it is missing three rows that were committed before it was taken. There is nothing in the file to tell you so, which is the same lesson the backup module ended on and the reason the client's own backup command exists.

```console runnable
$ sqlite3 lite/shop.db ".backup standby/copy.db"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 standby/copy.db "select count(*) from orders"
2004
```

The backup command reads pages through the connection rather than off the disk, so it sees the log as part of the database and produces one file with everything in it.

```console runnable
$ sqlite3 lite/shop.db "insert into orders (amount) values (7.0); select count(*) from orders"
2005
```

```console runnable
$ sqlite3 standby/copy.db "select count(*) from orders"
2004
```

And that is the limit of the comparison. The copy was current when it was taken and is stale a second later, with no mechanism to catch up, because there is no process watching the log and no connection to stream it over. A SQLite standby is whatever you can arrange with a timer and a copy, and the gap between the copies is the data you lose. That is the difference a server makes, and it is the whole subject of this lesson.

## What to remember

A standby is a cluster whose recovery never ends, fed by a replication connection. Everything else in this lesson is detail around that one sentence.

A standby needs four settings on the primary, an authentication entry whose database column says replication, and a role with the replication attribute. Two of the settings need a restart, so they are worth setting before the first standby.

pg_basebackup with the recovery switch writes the connection string and the empty signal file into the copy. The signal file's existence is the instruction: it makes the copy a standby instead of a restored backup.

The primary's view has four positions in it. Sent, written, flushed and replayed are four stages of one journey, and the gap between flushed and replayed is the one a query on the standby can see.

A standby forces every transaction to be read-only, which is why promotion needs no configuration change. It refuses writes, sequence advances, vacuum, analyze and the log control functions, and it accepts checkpoints, explain and SET.

An unlogged table arrives as a catalog row with no contents, and reading it on a standby is an error. Any part of an application that depends on one cannot run there.

Without a cluster name or an application name in the connection string, every standby reports itself as walreceiver, and a view of several of them tells you nothing.

A replication slot makes the primary keep every segment the standby has not confirmed, so a standby that was down can always resume. The cost is on the primary's disk, and a forgotten slot with no size limit will fill it.

A standby with no slot whose segments were recycled says that a requested WAL segment has already been removed, stays up, and goes on serving stale rows with no error. A restore_command pointed at the archive brings it back without a new base backup.

A cascaded standby is copied from a standby and inherits that standby's own slot name, which does not exist on the server it will stream from. An empty slot name is the fix.

max_wal_senders counts connections rather than standbys, and a base backup with a streamed log takes two of them.

In MySQL the receiving and applying are separate threads, a replica accepts writes unless super read-only is set, and a replica that has been written to records its own transactions in its GTID set for ever.

## Check yourself

```quiz
id: st-q1
question: A standby cannot connect to a primary whose pg_hba.conf has an entry reading host all all 127.0.0.1/32 scram-sha-256 and nothing else. Why?
options:
  - text: A replication connection is matched only by an entry whose database column is the word replication, and an all entry never matches one
    correct: true
    explain: The database column of a replication connection does not hold a database name, so no all entry can match it. The three lines initdb writes are what make a standby possible, and a cluster whose administrator deleted them has a program that cannot connect whatever the password is.
  - text: The standby connects to the replication database, which has to be created first
    why: There is no such database. The word replication in the database column is a keyword for a kind of connection, not the name of anything in pg_database.
  - text: The role needs the replication attribute, which that entry does not grant
    why: The attribute is needed as well, but it is a property of the role rather than of the entry, and a role that has it still cannot get past an authentication file with no replication entry in it.
  - text: scram-sha-256 cannot be used for replication connections
    why: It can. The authentication method is independent of the kind of connection; what matters is that the entry is reached at all.
```

```quiz
id: st-q2
question: pg_basebackup was run with -R. What did that switch put in the copy?
options:
  - text: primary_conninfo and primary_slot_name in postgresql.auto.conf, and an empty file named standby.signal
    correct: true
    explain: The connection string records how the backup itself connected, the slot name appears when one was asked for, and the empty signal file is the whole instruction to start in recovery and stay there.
  - text: A recovery.conf holding the connection string
    why: That file was removed in PostgreSQL 12. The settings are ordinary settings now and live in the automatic configuration file.
  - text: standby.signal, and nothing else
    why: The signal file alone would start a standby that has no idea where to stream from. The connection string is the other half.
  - text: A replication slot on the primary
    why: That is -C with -S, which is a different switch. -R only writes files into the copy.
```

```quiz
id: st-q3
question: pg_stat_replication on a primary shows sent_lsn, write_lsn, flush_lsn and replay_lsn. What does the difference between flush_lsn and replay_lsn measure?
options:
  - text: Log that has reached the standby's disk but has not been applied to its data files yet
    correct: true
    explain: The four columns are four stages of one journey. Flushed means the standby has it safely; replayed means a query there can see it. A standby can be perfectly safe and still be showing yesterday's rows.
  - text: Log the primary has not managed to send yet
    why: That is the difference between the primary's current position and sent_lsn.
  - text: Log the standby received but has not written to its own log yet
    why: That is the difference between sent_lsn and write_lsn.
  - text: Transactions the standby has refused to apply
    why: A physical standby does not refuse records. It applies them in order or it stops.
```

```quiz
id: st-q4
question: On a hot standby, show transaction_read_only reports on while show default_transaction_read_only reports off. Why both?
options:
  - text: Recovery forces every transaction to be read-only regardless of the default, so the default is left where it was
    correct: true
    explain: The read-only state is a property of being in recovery, not a setting somebody turned on. That is why promoting a standby makes it writable with no configuration change at all.
  - text: The default applies only to new sessions, and these were already open
    why: The default applies when a transaction starts, and a new session on a standby reports the same pair.
  - text: pg_basebackup set the default to off in the copy
    why: It copies the primary's settings unchanged and sets nothing of its own except what -R writes.
  - text: One of the two is a bug in the standby's view of its own settings
    why: Both are correct, because they are different settings, one saying what this transaction is and the other what the next one will default to.
```

```quiz
id: st-q5
question: A table on the primary was created with CREATE UNLOGGED TABLE and filled with 500 rows. What does a standby see?
options:
  - text: The table in its catalogs with a persistence of u, and an error on any attempt to read it
    correct: true
    explain: The catalog change is an ordinary logged change, so the table exists on the standby. Its contents are never written to the log at all, so there is nothing to replay and the standby refuses the read rather than pretending the table is empty.
  - text: The table with no rows in it
    why: That would be worse than an error, because a query would quietly return the wrong answer. The standby refuses instead.
  - text: Nothing at all, since unlogged means nothing about it is logged
    why: Only the contents are exempt. The row in pg_class is a normal catalog change.
  - text: The table and its 500 rows, since the catalog and the data travel together
    why: They do not. That is the whole point of an unlogged table, and the reason it is faster.
```

```quiz
id: st-q6
question: Two standbys stream from one primary and pg_stat_replication shows both with the application_name walreceiver. What is the cheapest way to tell them apart?
options:
  - text: Set cluster_name on each standby, or put application_name in its primary_conninfo
    correct: true
    explain: The walreceiver sends the cluster name as its application name, and anything explicit in the connection string wins over that. Without either, every standby reports the fallback name and a view of ten of them tells you nothing.
  - text: Read client_addr, which is unique per standby
    why: It is, for standbys on other machines. For standbys on the same machine, or over a Unix socket, it is the same address or null for all of them.
  - text: Read the slot name, which pg_stat_replication reports per standby
    why: pg_stat_replication does not have a slot column, and a standby need not use a slot at all.
  - text: Give each standby its own replication role
    why: That works but costs a role per standby and an authentication entry each. The name is one setting.
```

```quiz
id: st-q7
question: A standby was down for an hour. Its primary has since recycled the segments it needs. What does a replication slot change about that?
options:
  - text: The primary keeps every segment the slot has not confirmed, so the standby can always resume streaming
    correct: true
    explain: The slot's restart position is a promise, and the primary honours it by not recycling. The cost is on the primary's disk, which is why max_slot_wal_keep_size exists and why a slot for a standby that will never come back is a disk-full incident waiting to happen.
  - text: Nothing. A slot only matters for logical replication
    why: Physical slots are the ordinary way to protect a streaming standby, and pg_basebackup can create one for you with -C.
  - text: The primary archives the segments instead of recycling them
    why: Archiving is a separate mechanism with its own setting. A slot stops recycling; it does not copy anything anywhere.
  - text: The standby can skip the missing segments and carry on from the current position
    why: There is no skipping in physical replication. A gap in the log is a standby that cannot be used.
```

```quiz
id: st-q8
question: A standby without a slot reports that a requested WAL segment has already been removed. Its primary has been archiving all along. What is the cheapest way back?
options:
  - text: Give the standby a restore_command that reads the archive, and restart it
    correct: true
    explain: The standby replays the segments it needs out of the archive one at a time and switches to streaming as soon as it catches up with what the primary still has. No new base backup, and the log lines say which segments came from where.
  - text: Take a fresh base backup of the primary
    why: It works and is sometimes the only option, but it copies the whole cluster to recover an hour of log that is already sitting in the archive.
  - text: Raise wal_keep_size on the primary and restart the standby
    why: That helps the next time. It cannot bring back a segment that is already gone.
  - text: Promote the standby and rebuild the primary from it
    why: That is a failover, not a repair, and it throws away everything the primary has that the standby does not.
```

```quiz
id: st-q9
question: A primary with max_wal_senders set to 2 has two streaming standbys. pg_basebackup fails. Why?
options:
  - text: A base backup is itself a walsender connection, and with -X stream it takes two
    correct: true
    explain: The setting counts connections, not standbys. A backup takes one for the data and, with the default log method, a second for the log stream, which is why a number chosen to fit exactly the standbys you have is a number that refuses your next backup.
  - text: max_wal_senders counts standbys, and a third standby was connected
    why: It counts walsender processes. There were two standbys and the backup was the third and fourth connection.
  - text: The backup needs a replication slot and max_replication_slots was also 2
    why: A base backup needs no slot unless you ask for one with -C, and the error names max_wal_senders.
  - text: The two standbys must be stopped before any base backup
    why: They need not be. The backup is an ordinary replication connection and runs alongside them when there is room for it.
```

## Practice

```task
id: st-build
title: "Build a standby and watch a write arrive"
folder: /home/learner/lab/st-build
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-build
  rm -f /home/learner/lab/st-build/label.txt /home/learner/lab/st-build/signal.txt /home/learner/lab/st-build/stream.txt /home/learner/lab/st-build/arrived.txt
goal: |
  Build a primary on port 5911 with a database of 500 orders, then a standby on 5912 from a base backup, and leave four files behind.

  1. `label.txt` -- the number of lines in the copy's backup label, and the line naming the method
  2. `signal.txt` -- the size of standby.signal and the slot name -R wrote into the copy
  3. `stream.txt` -- the standby's application name and state, as the primary reports them
  4. `arrived.txt` -- the row count on the standby after one more row is written on the primary
hints:
  - "initdb -D p1, then append unix_socket_directories and start it with pg_ctl -D p1 -l p1.log -o '-p 5911' start. Export PGHOST, PGPORT and PGDATABASE so every later command is short."
  - "The role needs the replication attribute: create role repl with replication login. The authentication file initdb wrote already has a local replication line, so no password is needed over the socket."
  - "pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R gives you the copy, the slot and the two files in one command."
  - "The standby needs a port and a socket directory of its own, appended to s1/postgresql.auto.conf, and cluster_name is what makes it report a name of its own in pg_stat_replication."
solution: |
  cd /home/learner/lab/st-build
  rm -f label.txt signal.txt stream.txt arrived.txt
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "unix_socket_directories = '/home/learner/lab/st-build'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5911" start
  export PGHOST=/home/learner/lab/st-build PGPORT=5911 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role repl with replication login"
  createdb shop
  psql -w -q -d shop -c "create table orders (id bigserial primary key, amount numeric(10,2) not null)"
  psql -w -q -d shop -c "insert into orders (amount) select 10 + (g % 90) from generate_series(1, 500) g"
  pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R
  wc -l < s1/backup_label | awk '{print $1 " lines in the label"}' > label.txt
  grep -E "^BACKUP METHOD" s1/backup_label >> label.txt
  ls -l s1/standby.signal | awk '{print $5 " byte signal file"}' > signal.txt
  grep -E "^primary_slot_name" s1/postgresql.auto.conf >> signal.txt
  printf '%s\n' "port = 5912" "unix_socket_directories = '/home/learner/lab/st-build'" "cluster_name = 'standby1'" >> s1/postgresql.auto.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "1" ]; do sleep 0.5; done'
  psql -w -tAq -c "select application_name || ' is ' || state from pg_stat_replication" > stream.txt
  psql -w -q -d shop -c "insert into orders (amount) values (99.50)"
  timeout 90 sh -c 'until [ "$(psql -w -p 5912 -d shop -tAq -c "select count(*) from orders")" = "501" ]; do sleep 0.2; done'
  psql -w -p 5912 -d shop -tAq -c "select count(*) || ' rows on the standby' from orders" > arrived.txt
checks:
  - name: "the label of the copy"
    run: cd /home/learner/lab/st-build && test -s label.txt && cat label.txt
    expect: |
      7 lines in the label
      BACKUP METHOD: streamed
  - name: "what -R left behind"
    run: cd /home/learner/lab/st-build && test -s signal.txt && cat signal.txt
    expect: |
      0 byte signal file
      primary_slot_name = 'standby1'
  - name: "the standby, streaming"
    run: cd /home/learner/lab/st-build && test -s stream.txt && cat stream.txt
    expect: |
      standby1 is streaming
  - name: "and a write arriving"
    run: cd /home/learner/lab/st-build && test -s arrived.txt && cat arrived.txt
    expect: |
      501 rows on the standby
```

```task
id: st-readonly
title: "What a standby will not do"
folder: /home/learner/lab/st-readonly
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-readonly
  rm -f /home/learner/lab/st-readonly/refused.txt /home/learner/lab/st-readonly/flags.txt /home/learner/lab/st-readonly/unlogged.txt /home/learner/lab/st-readonly/accepted.txt
goal: |
  Build a primary on port 5913 and a standby on 5914, then record what the standby refuses and what it allows.

  1. `refused.txt` -- the error from an insert on the standby, and the exit status
  2. `flags.txt` -- transaction_read_only on the standby, and what the default is
  3. `unlogged.txt` -- the persistence of an unlogged table as the standby sees it, and the error reading it
  4. `accepted.txt` -- the reply to a checkpoint on the standby, and the error from switching its log
hints:
  - "The primary and standby are built exactly as in the previous task, with the ports changed and no slot needed."
  - "Redirect both streams to the file and record the status on the same line: psql ... > refused.txt 2>&1; echo exit $? >> refused.txt."
  - "An unlogged table's catalog row is replicated like any other change, so wait for something logged to arrive before reading pg_class on the standby."
  - "A checkpoint on a standby is a restartpoint and is accepted. pg_switch_wal is refused, and the first line of its error is the one to keep."
solution: |
  cd /home/learner/lab/st-readonly
  rm -f refused.txt flags.txt unlogged.txt accepted.txt
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "unix_socket_directories = '/home/learner/lab/st-readonly'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5913" start
  export PGHOST=/home/learner/lab/st-readonly PGPORT=5913 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role repl with replication login"
  createdb shop
  psql -w -q -d shop -c "create table orders (id bigserial primary key, amount numeric(10,2) not null)"
  psql -w -q -d shop -c "insert into orders (amount) select 10 + (g % 90) from generate_series(1, 200) g"
  pg_basebackup -U repl -D s1 -X stream -R
  printf '%s\n' "port = 5914" "unix_socket_directories = '/home/learner/lab/st-readonly'" >> s1/postgresql.auto.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -p 5914 -d shop -tAq -c "select count(*) from orders")" = "200" ]; do sleep 0.5; done'
  psql -w -p 5914 -d shop -c "insert into orders (amount) values (1)" > refused.txt 2>&1; echo "exit $?" >> refused.txt
  psql -w -p 5914 -tAq -c "select current_setting('transaction_read_only') || ' and the default is ' || current_setting('default_transaction_read_only')" > flags.txt
  psql -w -q -d shop -c "create unlogged table scratch (i int)"
  psql -w -q -d shop -c "insert into scratch select generate_series(1, 100)"
  psql -w -q -d shop -c "insert into orders (amount) values (5)"
  timeout 90 sh -c 'until [ "$(psql -w -p 5914 -d shop -tAq -c "select count(*) from orders")" = "201" ]; do sleep 0.2; done'
  psql -w -p 5914 -d shop -tAq -c "select relname || ' has persistence ' || relpersistence::text from pg_class where relname = 'scratch'" > unlogged.txt
  psql -w -p 5914 -d shop -c "select count(*) from scratch" 2>&1 | head -1 >> unlogged.txt
  psql -w -p 5914 -c "checkpoint" > accepted.txt 2>&1
  psql -w -p 5914 -tAq -c "select pg_switch_wal()" 2>&1 | head -1 >> accepted.txt
checks:
  - name: "a write on the standby"
    run: cd /home/learner/lab/st-readonly && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  cannot execute INSERT in a read-only transaction
      exit 1
  - name: "the state it is in"
    run: cd /home/learner/lab/st-readonly && test -s flags.txt && cat flags.txt
    expect: |
      on and the default is off
  - name: "the table whose rows never came"
    run: cd /home/learner/lab/st-readonly && test -s unlogged.txt && cat unlogged.txt
    expect: |
      scratch has persistence u
      ERROR:  cannot access temporary or unlogged relations during recovery
  - name: "and what it does allow"
    run: cd /home/learner/lab/st-readonly && test -s accepted.txt && cat accepted.txt
    expect: |
      CHECKPOINT
      ERROR:  recovery is in progress
```

```task
id: st-slot
title: "A slot, a standby left behind, and the archive"
folder: /home/learner/lab/st-slot
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-slot
  rm -f /home/learner/lab/st-slot/held.txt /home/learner/lab/st-slot/resumed.txt /home/learner/lab/st-slot/removed.txt /home/learner/lab/st-slot/restored.txt
goal: |
  Build an archiving primary on port 5915, a standby on 5916 that has a slot of its own, and a standby on 5917 that has none. Stop each of them in turn, burn six segments while it is down, and find out which one needs the archive to come back.

  1. `held.txt` -- the slot while its standby is down, whether it is active, and whether it is holding more than a segment
  2. `resumed.txt` -- the row count on that standby once it has caught up, and whether its slot is active again
  3. `removed.txt` -- the complaint of the standby that had no slot, with the segment name replaced by a placeholder
  4. `restored.txt` -- whether any segment reached that standby from the archive, and the row count on it once it caught up
hints:
  - "The primary needs archive_mode and an archive_command of its own: test ! -f arch/%f && cp %p arch/%f, written with absolute paths, since the command runs with the data directory as its working directory."
  - "The first standby gets its slot from pg_basebackup -C -S standby1 -R. The second is another base backup without those two switches, so nothing on the primary is keeping anything for it."
  - "A write and pg_switch_wal six times over, then two checkpoints, is what makes the primary recycle. Do it once with the slotted standby down and once with the slotless one down."
  - "restore_command goes into the standby's postgresql.auto.conf and is read when it starts, so append it and start the standby again rather than reloading."
solution: |
  cd /home/learner/lab/st-slot
  rm -f held.txt resumed.txt removed.txt restored.txt
  for d in s2 s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1 s2 arch
  rm -f p1.log s1.log s1b.log s2.log s2b.log s2c.log
  mkdir -p arch
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "unix_socket_directories = '/home/learner/lab/st-slot'" "archive_mode = on" "archive_command = 'test ! -f /home/learner/lab/st-slot/arch/%f && cp %p /home/learner/lab/st-slot/arch/%f'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5915" start
  export PGHOST=/home/learner/lab/st-slot PGPORT=5915 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role repl with replication login"
  createdb shop
  psql -w -q -d shop -c "create table orders (id bigserial primary key, amount numeric(10,2) not null)"
  psql -w -q -d shop -c "insert into orders (amount) select 10 + (g % 90) from generate_series(1, 500) g"
  pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R
  printf '%s\n' "port = 5916" "unix_socket_directories = '/home/learner/lab/st-slot'" >> s1/postgresql.auto.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -p 5916 -d shop -tAq -c "select count(*) from orders")" = "500" ]; do sleep 0.5; done'
  pg_basebackup -U repl -D s2 -X stream -R
  printf '%s\n' "port = 5917" "unix_socket_directories = '/home/learner/lab/st-slot'" >> s2/postgresql.auto.conf
  pg_ctl -D s2 -l s2.log start
  timeout 90 sh -c 'until [ "$(psql -w -p 5917 -d shop -tAq -c "select count(*) from orders")" = "500" ]; do sleep 0.5; done'
  pg_ctl -D s1 stop
  for i in 1 2 3 4 5 6; do psql -w -q -d shop -c "insert into orders (amount) values (1)"; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done
  psql -w -c "checkpoint" -c "checkpoint" > /dev/null
  psql -w -tAq -c "select slot_name || ' active=' || active || ' holding more than a segment=' || (pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) > 16 * 1024 * 1024) from pg_replication_slots" > held.txt
  pg_ctl -D s1 -l s1b.log start
  timeout 90 sh -c 'until [ "$(psql -w -p 5916 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.5; done'
  psql -w -p 5916 -d shop -tAq -c "select count(*) || ' rows came back out of the slot' from orders" > resumed.txt
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select active from pg_replication_slots")" = "t" ]; do sleep 0.5; done'
  psql -w -tAq -c "select 'and the slot is active=' || active from pg_replication_slots" >> resumed.txt
  pg_ctl -D s2 stop
  for i in 1 2 3 4 5 6; do psql -w -q -d shop -c "insert into orders (amount) values (2)"; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done
  psql -w -c "checkpoint" -c "checkpoint" > /dev/null
  pg_ctl -D s2 -l s2b.log start
  timeout 90 sh -c 'until grep -q "has already been removed" s2b.log; do sleep 0.5; done'
  grep -oE "requested WAL segment [0-9A-F]{24} has already been removed" s2b.log | sed -E "s/[0-9A-F]{24}/<segment>/" | sort -u > removed.txt
  pg_ctl -D s2 stop
  printf '%s\n' "restore_command = 'cp /home/learner/lab/st-slot/arch/%f %p'" >> s2/postgresql.auto.conf
  pg_ctl -D s2 -l s2c.log start
  timeout 90 sh -c 'until grep -q "started streaming" s2c.log; do sleep 0.5; done'
  grep -c "restored log file" s2c.log | awk '{if ($1 > 0) print "segments came out of the archive"; else print "nothing came out of the archive"}' > restored.txt
  timeout 90 sh -c 'until [ "$(psql -w -p 5917 -d shop -tAq -c "select count(*) from orders")" = "512" ]; do sleep 0.5; done'
  psql -w -p 5917 -d shop -tAq -c "select count(*) || ' rows on the standby that had no slot' from orders" >> restored.txt
checks:
  - name: "the slot while its standby is down"
    run: cd /home/learner/lab/st-slot && test -s held.txt && cat held.txt
    expect: |
      standby1 active=false holding more than a segment=true
  - name: "the standby that had one"
    run: cd /home/learner/lab/st-slot && test -s resumed.txt && cat resumed.txt
    expect: |
      506 rows came back out of the slot
      and the slot is active=true
  - name: "the standby that had none"
    run: cd /home/learner/lab/st-slot && test -s removed.txt && cat removed.txt
    expect: |
      requested WAL segment <segment> has already been removed
  - name: "the way back"
    run: cd /home/learner/lab/st-slot && test -s restored.txt && cat restored.txt
    expect: |
      segments came out of the archive
      512 rows on the standby that had no slot
```
