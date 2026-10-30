---
id: failover-and-promotion
title: "Failover and promotion"
summary: "Promote a standby to a primary, point the other servers and the clients at it, and deal with the old primary that is still holding rows nobody else has."
minutes: 55
objectives:
  - "Promote a standby with pg_ctl and with pg_promote, and read the six log lines that say it happened"
  - "Explain what a timeline is, read a history file, and watch another standby follow the new one"
  - "Produce a split brain on purpose and find the rows that exist on only one of the two servers"
  - "Rewind the old primary with pg_rewind and put the two settings back that the rewind got wrong"
  - "Point a client at a list of servers and let it find the primary, and compare the whole job with MySQL's"
---

The four lessons before this one built a standby and kept it fed. Every one of them assumed the primary was still there. This one is about the morning it is not.

Failover is two jobs that get confused with each other. Promotion is the one the server does: a standby stops replaying and starts writing, which is one command and about two seconds. Everything else is the one you do: telling the other standbys where to stream from now, telling the clients where to connect, and deciding what happens to the machine that used to be the primary and may still be holding rows that nobody else has.

That last part is the one that costs people data, so most of this lesson is about it. A promoted standby and an old primary are two servers that believe they own the same database, and nothing in either of them will stop you writing to both. The repair for it is pg_rewind, which is the only program in Postgres that makes a server go backwards in time.

This lab is one primary on port 5901 and two standbys on 5902 and 5903, all three under /home/learner/lab/fo with their own sockets. Two MySQL servers on 3307 and 3308 do the same failover with no promotion step at all, and a pair of SQLite files at the end show what divergence looks like when there is no server to blame for it.

## What promotion is

A standby is a server that is in recovery and never leaves it. Promotion is the end of that, and there are exactly two ways to ask for it plus a handful of settings that decide what the result looks like.

```console runnable
$ psql -p 5901 -Xw -c "select name, setting, context from pg_settings where name in ('hot_standby', 'primary_conninfo', 'primary_slot_name', 'recovery_target_timeline', 'restore_command') order by name"
           name           | setting |  context   
--------------------------+---------+------------
 hot_standby              | on      | postmaster
 primary_conninfo         |         | sighup
 primary_slot_name        |         | sighup
 recovery_target_timeline | latest  | postmaster
 restore_command          |         | sighup
(5 rows)
```

recovery_target_timeline is the one to notice. Its default is the word latest, and it is what makes a standby follow a promotion that happened somewhere else. The other four are empty on a primary because a primary has nothing to recover from.

```console runnable
$ psql -p 5901 -Xw -c "select pg_is_in_recovery()"
 pg_is_in_recovery 
-------------------
 f
(1 row)
```

```console runnable
$ ls -A p1 | grep -c signal
0
```

Those two readings are what a primary is: not in recovery, and no signal file in the data directory. A standby is the opposite of both, and promotion turns one into the other.

Asking a primary to promote fails in two different voices, depending on which of the two ways you ask.

```console runnable
$ psql -p 5901 -Xw -c "select pg_promote()"
ERROR:  recovery is not in progress
HINT:  Recovery control functions can only be executed during recovery.
```

```console runnable
$ pg_ctl -D p1 promote 2>&1 | tail -1
pg_ctl: cannot promote server; server is not in standby mode
```

The function is the SQL way and the program is the shell way. They do the same thing, and the difference that matters is that the function has to connect, so a server too busy to accept a connection can still be promoted with the program.

## Two standbys and a primary that is about to go

Both standbys are ordinary base backups with the recovery switch, each with a slot of its own, which is the arrangement the first lesson of this module built.

```console runnable
$ pg_basebackup -h $T -p 5901 -D s1 -R -X stream -C -S slot1 -c fast; echo "exit $?"
exit 0
```

```console runnable
$ printf '%s\n' "port = 5902" >> s1/postgresql.conf
```

```console runnable
$ pg_ctl -D s1 -l s1/pg.log start | tail -1
server started
```

```console runnable
$ pg_basebackup -h $T -p 5901 -D s2 -R -X stream -C -S slot2 -c fast; echo "exit $?"
exit 0
```

```console runnable
$ printf '%s\n' "port = 5903" >> s2/postgresql.conf
```

```console runnable
$ pg_ctl -D s2 -l s2/pg.log start | tail -1
server started
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5901 -XAtw -c "select count(*) from pg_stat_replication")" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5901 -Xw -c "select application_name, state, sync_state from pg_stat_replication order by 1"
 application_name |   state   | sync_state 
------------------+-----------+------------
 walreceiver      | streaming | async
 walreceiver      | streaming | async
(2 rows)
```

Two asynchronous standbys, both streaming. Nothing here is synchronous, which means the primary is not waiting for either of them and either one can be behind.

```console runnable
$ ls -A s1 | grep signal
standby.signal
```

```console runnable
$ grep primary_slot_name s1/postgresql.auto.conf
primary_slot_name = 'slot1'
```

The signal file is what makes it a standby, and the slot name is what it streams through. Both of those matter in half an hour, when one of these servers is a primary and the other is still asking for a slot that no longer exists.

```console runnable
$ psql -p 5901 -Xw -c "insert into orders (pad) values ('before the promotion')"
INSERT 0 1
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XAtw -c "select count(*) from orders")" = "2001" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5903 -XAtw -c "select count(*) from orders")" = "2001" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5902 -Xw -c "select pg_is_in_recovery(), timeline_id from pg_control_checkpoint()"
 pg_is_in_recovery | timeline_id 
-------------------+-------------
 t                 |           1
(1 row)
```

A standby reports itself in recovery, and the timeline it is on is 1, which is the timeline the primary was initialised with. The receiver says the same thing from the other side.

```console runnable
$ psql -p 5902 -Xw -c "select status, received_tli from pg_stat_wal_receiver"
  status   | received_tli 
-----------+--------------
 streaming |            1
(1 row)
```

```console runnable
$ psql -p 5902 -Xw -c "insert into orders (pad) values ('a write on the standby')"
ERROR:  cannot execute INSERT in a read-only transaction
```

And it refuses writes, because a server in recovery is read only to everybody including the superuser. That refusal is the thing promotion removes.

## Promoting one of them

The primary stops. Not crashes, in this lab, but from the standbys' point of view there is no difference between a clean shutdown and a machine that is gone.

```console runnable
$ pg_ctl -D p1 -m fast stop | tail -1
server stopped
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XAtw -c "select count(*) from pg_stat_wal_receiver")" = "0" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ tail -3 s1/pg.log
LOG:  invalid record length at 0/50000A0: expected at least 24, got 0
FATAL:  streaming replication receiver "walreceiver" could not connect to the primary server: connection to server on socket "/home/learner/lab/fo/.s.PGSQL.5901" failed: FATAL:  the database system is shutting down
LOG:  waiting for WAL to become available at 0/50000B8
```

The receiver on the standby is gone and the log says what it is doing about it: waiting for the log to become available at the position it stopped at. It will wait there for ever, answering reads, which is the state the second lesson of this module described. Nothing about that state is broken, and nothing about it is a failover either.

```console runnable
$ pg_ctl -D s1 promote | tail -1
server promoted
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5902 -XAtw -c "select pg_is_in_recovery()::text")" = "false" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

Two seconds, and the standby is a primary. The log is worth reading line by line, because these six lines are the whole of a promotion.

```console runnable
$ sed -n '/received promote request/,$p' s1/pg.log | sed -E 's/at 0\/[0-9A-F]+ system usage.*/at a position, with the usage of the recovery/; s/^LOG:  last completed transaction was at log time .*/LOG:  last completed transaction was at log time <the time of the last commit>/'
LOG:  received promote request
LOG:  redo done at a position, with the usage of the recovery
LOG:  last completed transaction was at log time <the time of the last commit>
LOG:  selected new timeline ID: 2
LOG:  archive recovery complete
LOG:  database system is ready to accept connections
```

The promote request arrives. Redo finishes at the last record the standby had. The server reports the time of the last transaction it managed to replay, which is the number somebody is going to ask you for later and the only place it is written down. It selects a new timeline, which is the subject of the next section. Archive recovery completes, and the server announces that it is ready, this time without the words read only in the line.

```console runnable
$ ls -A s1 | grep -c signal
0
```

```console runnable
$ ls s1/pg_wal | grep history
00000002.history
```

```console runnable
$ cat s1/pg_wal/00000002.history | sed -E 's/0\/[0-9A-F]+/<the position it forked at>/'
1	<the position it forked at>	no recovery target specified
```

The signal file is gone, which is the server telling you it will not start in recovery again, and a history file has appeared with the timeline's number in its name. Its one line says where timeline 2 forked from timeline 1 and why, and no recovery target specified is what a promotion looks like in that column.

```console runnable
$ psql -p 5902 -Xw -c "select pg_is_in_recovery(), timeline_id from pg_control_checkpoint()"
 pg_is_in_recovery | timeline_id 
-------------------+-------------
 f                 |           1
(1 row)
```

The control file still says timeline 1, which is the first surprise. pg_control_checkpoint reports the timeline of the last checkpoint record, and the promotion wrote one at the end of recovery but has not finished it yet. A checkpoint settles it.

```console runnable
$ psql -p 5902 -Xw -c "checkpoint"
CHECKPOINT
```

```console runnable
$ psql -p 5902 -Xw -c "select pg_is_in_recovery(), timeline_id from pg_control_checkpoint()"
 pg_is_in_recovery | timeline_id 
-------------------+-------------
 f                 |           2
(1 row)
```

So a reading of the control file is a reading of the last checkpoint, not of the server's current state. On a standby, pg_stat_wal_receiver.received_tli is the live answer, and on a primary the live answer is in the latest history file.

```console runnable
$ psql -p 5902 -Xw -c "insert into orders (pad) values ('after the promotion')"
INSERT 0 1
```

```console runnable
$ psql -p 5902 -XAtw -c "select count(*) from orders"
2002
```

```console runnable
$ psql -p 5902 -Xw -c "select id, pad from orders order by id desc limit 1"
  id  |         pad         
------+---------------------
 2034 | after the promotion
(1 row)
```

The write is accepted, which is the whole point. But look at the id.

```console runnable
$ psql -p 5902 -XAtw -c "select last_value from pg_sequences where sequencename = 'orders_id_seq'"
2034
```

The row before the promotion got 2001 and the row after it got 2034, with nothing in between. Sequences are written to the log in blocks of 32 values rather than one value at a time, so a promoted standby starts handing out ids from the end of the last block the old primary logged, not from the last id it actually used. Thirty-two ids are lost at every promotion, by design, and an application that treats a sequence as a count of rows is wrong by that much from now on.

## The other standby

The second standby was streaming from a server that no longer exists. Nothing told it about the promotion, because nothing in Postgres tells a standby anything it did not ask for.

```console runnable
$ tail -2 s2/pg.log | sed -E 's/0\/[0-9A-F]+/<a position>/'
FATAL:  streaming replication receiver "walreceiver" could not connect to the primary server: connection to server on socket "/home/learner/lab/fo/.s.PGSQL.5901" failed: FATAL:  the database system is shutting down
LOG:  waiting for WAL to become available at <a position>
```

```console runnable
$ psql -p 5903 -XAtw -c "select count(*) from orders"
2001
```

It is waiting, and it is one row behind the server that is now the primary. A standby in this state is not broken and will not fix itself: it is pointed at a machine that is gone, and the fix is two settings and a reload.

```console runnable
$ psql -p 5903 -XAtw -c "select count(*) from pg_stat_wal_receiver"
0
```

```console runnable
$ psql -p 5903 -Xw -c "alter system set primary_conninfo = 'host=/home/learner/lab/fo port=5902 user=learner'"
ALTER SYSTEM
```

```console runnable
$ psql -p 5903 -Xw -c "alter system set primary_slot_name = ''"
ALTER SYSTEM
```

```console runnable
$ psql -p 5903 -Xw -c "select pg_reload_conf()" > /dev/null
```

Two settings, because the slot is as wrong as the host. The old primary had a slot for this standby, and the new primary has none, since a base backup never carries the contents of pg_replslot. A standby that keeps asking for a slot the new primary does not have will connect and be refused for ever, which is the next section's mistake made twice.

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -p 5903 -XAtw -c "select count(*) from orders")" = "2002" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ tail -9 s2/pg.log | sed -E 's/0\/[0-9A-F]+/<a position>/'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "primary_conninfo" changed to "host=/home/learner/lab/fo port=5902 user=learner"
LOG:  parameter "primary_slot_name" changed to ""
LOG:  fetching timeline history file for timeline 2 from primary server
LOG:  started streaming WAL from primary at <a position> on timeline 1
LOG:  replication terminated by primary server
DETAIL:  End of WAL reached on timeline 1 at <a position>.
LOG:  new target timeline is 2
LOG:  restarted WAL streaming at <a position> on timeline 2
```

The log reads in order. The reload notices both settings. The receiver fetches the history file for timeline 2, which is how a standby learns that a timeline exists at all. Then it starts streaming on timeline 1, is told that timeline 1 has ended at the position the promotion forked from, works out that its new target is timeline 2, and restarts streaming there. That sequence is what recovery_target_timeline being latest actually does, and it is the whole of following a failover.

```console runnable
$ psql -p 5903 -Xw -c "select status, received_tli from pg_stat_wal_receiver"
  status   | received_tli 
-----------+--------------
 streaming |            2
(1 row)
```

```console runnable
$ psql -p 5902 -Xw -c "select application_name, state, sent_lsn = replay_lsn as caught_up from pg_stat_replication order by 1"
 application_name |   state   | caught_up 
------------------+-----------+-----------
 walreceiver      | streaming | t
(1 row)
```

The standby is now streaming timeline 2 from the new primary, and the new primary has one standby again. Nothing was rebuilt and no base backup was taken.

```console runnable
$ ls arch | grep history
00000002.history
```

```console runnable
$ cmp -s arch/00000002.history s1/pg_wal/00000002.history; echo "exit $?"
exit 0
```

The history file is in the archive as well, byte for byte, because the new primary archived it on promotion. That matters for a standby that recovers from the archive instead of streaming: the history file is how it finds the fork, so an archive that is missing it leaves a standby stuck on the old timeline with no error that says why. See [[backup-and-restore]] for what else lives in that directory.

## What the old primary must never do

Starting it. That is the whole answer, and this section is why.

```console runnable
$ pg_ctl -D p1 -l p1/pg.log start | tail -1
server started
```

```console runnable
$ psql -p 5901 -Xw -c "select pg_is_in_recovery(), timeline_id from pg_control_checkpoint()"
 pg_is_in_recovery | timeline_id 
-------------------+-------------
 f                 |           1
(1 row)
```

It comes up as a primary on timeline 1, because nothing about the promotion of another server changed anything in this one's data directory. There is no lock, no flag, no registry: the two servers do not know about each other.

```console runnable
$ psql -p 5901 -XAtw -c "select count(*) from pg_stat_replication"
0
```

```console runnable
$ [ "$(psql -p 5901 -XAtw -c "select system_identifier from pg_control_system()")" = "$(psql -p 5902 -XAtw -c "select system_identifier from pg_control_system()")" ]; echo "exit $?"
exit 0
```

Nobody is streaming from it, and its system identifier is the same as the new primary's, which is the identifier a standby checks when it connects. As far as any tool in Postgres is concerned these are two copies of the same cluster, which is exactly why nothing stops what happens next.

```console runnable
$ psql -p 5901 -Xw -c "insert into orders (pad) values ('written to the old primary')"
INSERT 0 1
```

```console runnable
$ psql -p 5901 -Xw -c "select id, pad from orders order by id desc limit 2"
  id  |            pad             
------+----------------------------
 2002 | written to the old primary
 2001 | before the promotion
(2 rows)
```

```console runnable
$ psql -p 5902 -Xw -c "select id, pad from orders order by id desc limit 2"
  id  |         pad          
------+----------------------
 2034 | after the promotion
 2001 | before the promotion
(2 rows)
```

Both servers took the write. Both of them are right about their own history. The row with id 2002 exists only on the old primary and the row with id 2034 exists only on the new one, and no query on either server will ever mention the other.

```console runnable
$ psql -p 5901 -XAtw -c "select count(*) from orders"
2002
```

```console runnable
$ psql -p 5902 -XAtw -c "select count(*) from orders"
2002
```

That is a split brain, and it is worth being precise about what went wrong. The write to the old primary is not recoverable by replication: the new primary will never fetch it, because the new primary's log forked before it was written. Getting it back means reading it out of the old server and applying it by hand, as data, and knowing to look for it at all.

The only safe thing to do with an old primary is to keep it switched off until you have decided what it is for. If the answer is that it is going to be a standby of the new primary, the next section is the program for that, and it is not the one people expect.

```console runnable
$ pg_ctl -D p1 -m fast stop | tail -1
server stopped
```

## Rewinding the old primary

The old primary cannot stream from the new one. Their logs forked, and the old primary has records the new primary does not have, so there is nothing for it to catch up from: a standby can only replay a log that continues its own. A base backup would fix that by copying the whole cluster again, which on a real database is the reason failover takes a day.

pg_rewind is the alternative. It connects to the new primary, works out where the two histories forked, and copies back only the blocks that changed on the wrong side of the fork, which makes the old primary into a copy of the new one as it was at the fork point. The log takes it from there.

```console runnable
$ pg_rewind --target-pgdata=p1 --source-server="host=/home/learner/lab/fo port=5902 user=learner dbname=shop" --dry-run 2>&1 | sed -E 's/0\/[0-9A-F]+/<a position>/'
pg_rewind: servers diverged at WAL location <a position> on timeline 1
pg_rewind: rewinding from last common checkpoint at <a position> on timeline 1
pg_rewind: Done!
```

The dry run is the form to read first. It names the position the two servers diverged at, the last checkpoint they agreed on, and nothing else: that is the measurement the whole program is built on.

```console runnable
$ pg_rewind --target-pgdata=p1 --source-server="host=/home/learner/lab/fo port=5902 user=learner dbname=shop" -R --progress 2>&1 | grep -v "kB (" | sed -E 's/0\/[0-9A-F]+/<a position>/'
pg_rewind: connected to server
pg_rewind: servers diverged at WAL location <a position> on timeline 1
pg_rewind: rewinding from last common checkpoint at <a position> on timeline 1
pg_rewind: reading source file list
pg_rewind: reading target file list
pg_rewind: reading WAL in target
pg_rewind: need to copy 69 MB (total source directory size is 94 MB)
pg_rewind: creating backup label and updating control file
pg_rewind: syncing target data directory
pg_rewind: Done!
```

The real run says the same two lines and then how much it had to copy, which is the number worth knowing before you start, since it is the difference between this and a base backup. The source directory here is most of a hundred megabytes and the rewind moved about two thirds of it, which is a poor showing because the database is small and the divergence was recent. On a database of any size the ratio is the other way round and the rewind is minutes against hours.

```console runnable
$ ls -A p1 | grep signal
standby.signal
```

```console runnable
$ grep -c primary_conninfo p1/postgresql.auto.conf
2
```

The recovery switch did its usual work: a signal file so the server starts in recovery, and a connection string appended to postgresql.auto.conf. Appended, not replaced, so there are now two of them and the last one wins. That is survivable and ugly, and the file is worth reading after every rewind.

```console runnable
$ grep "^port" p1/postgresql.conf | tr '\n' ' '; echo
port = 5901 port = 5902 
```

This is the part nobody warns you about. pg_rewind copies configuration files along with everything else, because they live in the data directory and they differ, so the old primary's postgresql.conf now ends with the new primary's port. The server will not start.

```console runnable
$ pg_ctl -D p1 -l p1/pg.log start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ tail -3 p1/pg.log | sed -E 's/PID [0-9]+/PID <the process id>/'
FATAL:  lock file "/home/learner/lab/fo/.s.PGSQL.5902.lock" already exists
HINT:  Is another postmaster (PID <the process id>) using socket file "/home/learner/lab/fo/.s.PGSQL.5902"?
LOG:  database system is shut down
```

The lock file in the message is the new primary's socket, and the hint names the process holding it. On a packaged installation where the configuration lives outside the data directory this never happens, which is one of the better arguments for that layout. Here the fix is to put the port back after the rewind, like everything else the rewind overwrote.

```console runnable
$ printf '%s\n' "port = 5901" >> p1/postgresql.conf
```

```console runnable
$ pg_ctl -D p1 -l p1/pg.log start | tail -1
server started
```

```console runnable
$ timeout 60 sh -c 'until grep -q "does not exist" p1/pg.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ tail -2 p1/pg.log | sed -E 's/0\/[0-9A-F]+/<a position>/'
FATAL:  could not start WAL streaming: ERROR:  replication slot "slot1" does not exist
LOG:  waiting for WAL to become available at <a position>
```

Started, and immediately refusing to stream. This is the slot again, from the other side: the recovery switch wrote a connection string but left primary_slot_name alone, and it still names the slot this server created for the standby it used to have.

```console runnable
$ psql -p 5901 -XAtw -c "select count(*) from pg_stat_wal_receiver"
0
```

```console runnable
$ psql -p 5902 -Xw -c "select slot_name, slot_type, active from pg_replication_slots"
 slot_name | slot_type | active 
-----------+-----------+--------
(0 rows)
```

No receiver, and no slots at all on the new primary, which is what the base backup never copied. The old primary replays what the rewind brought it and then stops, waiting for a log it is not allowed to ask for. Nothing in the server's state says promotion, divergence or rewind: it just says that slot1 does not exist, about once a second, for ever.

```console runnable
$ psql -p 5901 -Xw -c "alter system set primary_slot_name = ''"
ALTER SYSTEM
```

```console runnable
$ psql -p 5901 -Xw -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5901 -XAtw -c "select count(*) from pg_stat_wal_receiver")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ tail -2 p1/pg.log | sed -E 's/0\/[0-9A-F]+/<a position>/'
LOG:  parameter "primary_slot_name" changed to ""
LOG:  started streaming WAL from primary at <a position> on timeline 2
```

```console runnable
$ psql -p 5901 -Xw -c "select status, received_tli from pg_stat_wal_receiver"
  status   | received_tli 
-----------+--------------
 streaming |            2
(1 row)
```

```console runnable
$ psql -p 5902 -Xw -c "select application_name, state from pg_stat_replication order by 1"
 application_name |   state   
------------------+-----------
 walreceiver      | streaming
 walreceiver      | streaming
(2 rows)
```

Now it streams, on timeline 2, and the new primary has both of its standbys. The rewind plus two settings replaced a base backup of the whole cluster.

```console runnable
$ psql -p 5902 -Xw -c "insert into orders (pad) values ('after the rewind')"
INSERT 0 1
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5901 -XAtw -c "select count(*) from orders")" = "2003" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5901 -Xw -c "select id, pad from orders order by id desc limit 2"
  id  |         pad         
------+---------------------
 2035 | after the rewind
 2034 | after the promotion
(2 rows)
```

The row written after the rewind arrives on the old primary, and the row the old primary wrote during the split brain is gone. That is what a rewind is: the server gave up its own history to join somebody else's. Anything that was only ever on this server is now only in a backup, which is the last reason to take one before the rewind rather than after it.

## When a rewind is refused

Two refusals, both useful, and both worth meeting before the night you need them.

```console runnable
$ pg_rewind --target-pgdata=p1 --source-server="host=/home/learner/lab/fo port=5902 user=learner dbname=shop" --dry-run 2>&1 | tail -2
pg_rewind: executing "/usr/lib/postgresql/18/bin/postgres" for target server to complete crash recovery
pg_rewind: error: target server must be shut down cleanly
```

A running target is refused, and the first line says what it tried to do about it: pg_rewind starts the target server for long enough to finish crash recovery, because it cannot read a data directory that has unreplayed records in it. What it will not do is work on a server that is up.

```console runnable
$ pg_ctl -D p1 -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_rewind --target-pgdata=p1 --source-server="host=/home/learner/lab/fo port=5902 user=learner dbname=shop" --dry-run 2>&1 | tail -2
pg_rewind: source and target cluster are on the same timeline
pg_rewind: no rewind required
```

And a target that has not diverged is refused as well, in the gentlest possible way. Same timeline, no rewind required, exit zero. A rewind is only ever about a fork, so a standby that was never promoted and a primary that was never written to need nothing at all. That makes the dry run safe to put in a failover script before the decision to rewind has been taken.

```console runnable
$ pg_ctl -D p1 -l p1/pg.log start | tail -1
server started
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5901 -XAtw -c "select count(*) from pg_stat_wal_receiver")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

## Pointing the clients at it

Nothing so far has told a single client anything. Promotion changes the server; the clients keep connecting to the host in their configuration, which in this lab is still the standby.

The server-side answer is a proxy or a floating address, and that is a lesson in a different course. The client-side answer is built into libpq, and it is one connection string with two hosts in it.

```console runnable
$ psql "host=/home/learner/lab/fo,/home/learner/lab/fo port=5901,5902 dbname=shop user=learner target_session_attrs=any" -XAtw -c "select current_setting('port'), pg_is_in_recovery()"
5901|t
```

```console runnable
$ psql "host=/home/learner/lab/fo,/home/learner/lab/fo port=5901,5902 dbname=shop user=learner target_session_attrs=read-write" -XAtw -c "select current_setting('port'), pg_is_in_recovery()"
5902|f
```

```console runnable
$ psql "host=/home/learner/lab/fo,/home/learner/lab/fo port=5901,5902 dbname=shop user=learner target_session_attrs=read-only" -XAtw -c "select current_setting('port'), pg_is_in_recovery()"
5901|t
```

With target_session_attrs the client tries the hosts in order and keeps the first one that matches what it asked for. any takes the first that answers, which here is the standby. read-write skips it, because a standby refuses writes, and lands on the primary. read-only does the opposite and insists on a server that will not take writes.

```console runnable
$ psql "host=/home/learner/lab/fo,/home/learner/lab/fo port=5901,5902 dbname=shop user=learner target_session_attrs=primary" -XAtw -c "select current_setting('port')"
5902
```

```console runnable
$ psql "host=/home/learner/lab/fo,/home/learner/lab/fo port=5901,5902 dbname=shop user=learner target_session_attrs=standby" -XAtw -c "select current_setting('port')"
5901
```

primary and standby are the strict pair: they ask what the server is rather than what it will accept, so primary refuses a writable standby that is not a primary and standby refuses a primary that happens to be read only. For failover, read-write is the one to use, because it is a question about the thing the application actually needs.

```console runnable
$ psql "host=/home/learner/lab/fo,/home/learner/lab/fo port=5901,5902 dbname=shop user=learner target_session_attrs=read-write" -Xw -c "insert into orders (pad) values ('through the connection list')"
INSERT 0 1
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -p 5901 -XAtw -c "select count(*) from orders")" = "2004" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql "host=/home/learner/lab/fo,/home/learner/lab/fo port=5901,5902 dbname=shop user=learner target_session_attrs=read-only" -XAtw -c "select pad from orders order by id desc limit 1"
through the connection list
```

The write went to the new primary and the read came back from the standby, through two connection strings that differ in one word and name the same two servers in the same order. An application configured like this needs nothing done to it during a failover: the first connection after the promotion finds the new primary by itself.

What it does not give you is a connection that survives the promotion. Sessions that were open on the old primary are gone, and a client holding one gets its error at the next statement, so the application still has to reconnect and retry. See [[configuration]] for the timeouts that decide how long that takes.

## The second failover, from SQL

The other standby has been following the new primary for a while now, streaming timeline 2.

```console runnable
$ psql -p 5903 -Xw -c "select status, received_tli from pg_stat_wal_receiver"
  status   | received_tli 
-----------+--------------
 streaming |            2
(1 row)
```

Promoting it is the same operation again, asked for the other way, and it is worth seeing because of what a second promotion makes visible.

```console runnable
$ psql -p 5903 -XAtw -c "select pg_promote(wait => true, wait_seconds => 60)"
t
```

The function returns true when the promotion is done rather than when it was requested, which is what the wait argument is for, and the default is to wait up to sixty seconds. A false return means the promotion did not finish in time, not that it failed.

```console runnable
$ sed -n '/received promote request/,$p' s2/pg.log | sed -E 's/at 0\/[0-9A-F]+ system usage.*/at a position, with the usage of the recovery/; s/^LOG:  last completed transaction was at log time .*/LOG:  last completed transaction was at log time <the time of the last commit>/; s/0\/[0-9A-F]+/<a position>/'
LOG:  received promote request
FATAL:  terminating walreceiver process due to administrator command
LOG:  invalid record length at <a position>: expected at least 24, got 0
LOG:  redo done at a position, with the usage of the recovery
LOG:  last completed transaction was at log time <the time of the last commit>
LOG:  selected new timeline ID: 3
LOG:  archive recovery complete
LOG:  database system is ready to accept connections
```

```console runnable
$ ls s2/pg_wal | grep history | tr '\n' ' '; echo
00000002.history 00000003.history 
```

```console runnable
$ cat s2/pg_wal/00000003.history | sed -E 's/0\/[0-9A-F]+/<the position it forked at>/'
1	<the position it forked at>	no recovery target specified

2	<the position it forked at>	no recovery target specified
```

Two history files now, and the second one has two lines in it: timeline 1 forked at the first promotion and timeline 2 forked at this one. A history file is cumulative, which is how a standby several failovers behind can still work out which timeline it belongs on.

```console runnable
$ psql -p 5903 -Xw -c "select pg_is_in_recovery(), timeline_id from pg_control_checkpoint()"
 pg_is_in_recovery | timeline_id 
-------------------+-------------
 f                 |           1
(1 row)
```

```console runnable
$ psql -p 5903 -Xw -c "insert into orders (pad) values ('written to the third server')"
INSERT 0 1
```

```console runnable
$ psql -p 5903 -XAtw -c "select count(*) from orders"
2005
```

```console runnable
$ psql -p 5902 -XAtw -c "select count(*) from orders"
2004
```

Three servers, three timelines, and two of them answering writes. This is the same split brain as before, produced on purpose from the clean side: the only thing wrong with the third server is that nobody told the clients about it.

```console runnable
$ psql -p 5902 -Xw -c "select application_name, state from pg_stat_replication order by 1"
 application_name |   state   
------------------+-----------
 walreceiver      | streaming
(1 row)
```

```console runnable
$ psql -p 5903 -Xw -c "select pg_promote()"
ERROR:  recovery is not in progress
HINT:  Recovery control functions can only be executed during recovery.
```

The new primary has lost a standby and does not care, and the server that was just promoted refuses to be promoted again in the same words a primary always has. Every failover costs you a standby until somebody rebuilds or rewinds one, and that is the work the lesson keeps coming back to: promotion is the easy half.

## The same job in MySQL

The shape is the same and one step is missing, which changes everything around it.

Two servers again, a source on 3307 and a replica on 3308, both with the global transaction identifiers turned on because that is what makes the rest of this possible.

```console runnable
$ mysqladmin --no-defaults -h 127.0.0.1 -P 3307 -u root shutdown > /dev/null 2>&1; mysqladmin --no-defaults -h 127.0.0.1 -P 3308 -u root shutdown > /dev/null 2>&1; echo "asked both to stop"
asked both to stop
```

```console runnable
$ timeout 60 sh -c 'until ! ss -ltn | grep -qE ":3307|:3308"; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=$M/d1 --user=learner > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=$M/d2 --user=learner > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=$M/d1 --port=3307 --socket=$M/s1.sock --mysqlx=0 --pid-file=$M/d1.pid --log-error=$M/d1.err --server-id=1 --log-bin=$M/d1/binlog --relay-log=$M/d1/relay --gtid-mode=ON --enforce-gtid-consistency=ON --innodb-buffer-pool-size=64M > /dev/null 2>&1 < /dev/null & echo "started"
started
```

```console runnable
$ timeout 180 sh -c 'until ss -ltn | grep -q ":3307"; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=$M/d2 --port=3308 --socket=$M/s2.sock --mysqlx=0 --pid-file=$M/d2.pid --log-error=$M/d2.err --server-id=2 --log-bin=$M/d2/binlog --relay-log=$M/d2/relay --gtid-mode=ON --enforce-gtid-consistency=ON --innodb-buffer-pool-size=64M > /dev/null 2>&1 < /dev/null & echo "started"
started
```

```console runnable
$ timeout 180 sh -c 'until ss -ltn | grep -q ":3308"; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create user repl@'%' identified by 'labpass'; grant replication slave on *.* to repl@'%'"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create database shop; create table shop.orders (id int primary key, pad varchar(40)); insert into shop.orders values (1, 'one'), (2, 'two')"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "change replication source to source_host='127.0.0.1', source_port=3307, source_user='repl', source_password='labpass', source_auto_position=1, get_source_public_key=1; start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 180 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" 2>/dev/null)" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

A replica, streaming, two rows. Now the first difference, and it is the one that catches everybody who comes to MySQL from Postgres.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select @@read_only as read_only, @@super_read_only as super_read_only"
+-----------+-----------------+
| read_only | super_read_only |
+-----------+-----------------+
|         0 |               0 |
+-----------+-----------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "insert into shop.orders values (99, 'written on the replica')"; echo "exit $?"
exit 0
```

The replica is writable. Not read only by default, not read only because it is a replica, writable by anybody with the privilege, and the write succeeds.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select replace(replace(@@gtid_executed, @@server_uuid, 'the replica'), char(10), ' ')" | sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/the source/g'
the source:1-5, the replica:1
```

That write is now in the replica's own transaction set, under the replica's own identifier, next to the five transactions it received from the source. It is a transaction that exists on one server and can never be replicated anywhere, which is called an errant transaction and is the thing that makes a failover unsafe weeks later.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "set global super_read_only = 1"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "insert into shop.orders values (98, 'refused this time')"; echo "exit $?"
ERROR 1290 (HY000) at line 1: The MySQL server is running with the --super-read-only option so it cannot execute this statement
exit 1
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select @@read_only as read_only, @@super_read_only as super_read_only"
+-----------+-----------------+
| read_only | super_read_only |
+-----------+-----------------+
|         1 |               1 |
+-----------+-----------------+
```

super_read_only is the setting that makes a replica behave the way a Postgres standby behaves without being asked. It refuses writes from everybody including the administrator, and it sets read_only along with itself. On a MySQL replica that might ever be promoted, it belongs in the configuration file rather than in a runbook.

Now the source goes away.

```console runnable
$ mysqladmin --no-defaults -h 127.0.0.1 -P 3307 -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select service_state from performance_schema.replication_connection_status")" = "CONNECTING" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running|Last_IO_Errno|Last_IO_Error:" | sed -E 's/This was attempt [0-9]+\/[0-9]+/This was attempt <n of twenty>/'
           Replica_IO_Running: Connecting
          Replica_SQL_Running: Yes
                Last_IO_Errno: 2003
                Last_IO_Error: Error reconnecting to source 'repl@127.0.0.1:3307'. This was attempt <n of twenty>, with a delay of 60 seconds between attempts. Message: Can't connect to MySQL server on '127.0.0.1:3307' (111)
    Replica_SQL_Running_State: Replica has read all relay log; waiting for more updates
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders"
3
```

The receiver is Connecting rather than stopped, the error is the connection refusal with the attempt number in it, and the applier is still running with nothing to apply. A replica in this state will retry for twenty attempts a minute apart and then give up, which is a long time to be down if nobody is watching, and no time at all if the source is coming back.

The promotion is where the step is missing. There is nothing to promote: the server already accepts writes. What there is to do is stop it being a replica, which is two statements.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica; reset replica all"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status"; echo "exit $?"
exit 0
```

reset replica all is the one that matters. stop replica leaves the connection details in place so a later start replica would go looking for the dead source again; the all form forgets them, and the empty output of show replica status afterwards is the whole proof that this server is nobody's replica any more.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "set global super_read_only = 0"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "insert into shop.orders values (4, 'written to the new primary')"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select replace(replace(@@gtid_executed, @@server_uuid, 'the new primary'), char(10), ' ')" | sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/the old source/g'
the old source:1-5, the new primary:1-2
```

The new primary's transaction set still carries the old source's identifier for the five transactions it received, and it will carry them for the rest of the server's life. That is not a leftover: it is the record of what this server has applied, and it is what lets another replica work out exactly which transactions it is missing.

And now the mistake, in the same order as the Postgres one.

```console runnable
$ mysqld --no-defaults --datadir=$M/d1 --port=3307 --socket=$M/s1.sock --mysqlx=0 --pid-file=$M/d1.pid --log-error=$M/d1.err --server-id=1 --log-bin=$M/d1/binlog --relay-log=$M/d1/relay --gtid-mode=ON --enforce-gtid-consistency=ON --innodb-buffer-pool-size=64M > /dev/null 2>&1 < /dev/null & echo "started"
started
```

```console runnable
$ timeout 180 sh -c 'until ss -ltn | grep -q ":3307"; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select @@read_only as read_only, @@super_read_only as super_read_only"
+-----------+-----------------+
| read_only | super_read_only |
+-----------+-----------------+
|         0 |               0 |
+-----------+-----------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders values (3, 'written to the old source')"; echo "exit $?"
exit 0
```

The old source came back writable, took a write, and nothing anywhere complained. Two servers, two different rows with the same id in their own tables, exactly as before.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select replace(replace(gtid_subtract(@@gtid_executed, '$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e 'select replace(@@gtid_executed, char(10), char(32))')'), @@server_uuid, 'the old source'), char(10), ' ') as only_on_the_old_source"
the old source:6
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select replace(replace(gtid_subtract(@@gtid_executed, '$(mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e 'select replace(@@gtid_executed, char(10), char(32))')'), @@server_uuid, 'the new primary'), char(10), ' ') as only_on_the_new_primary"
the new primary:1-2
```

The subtraction is the measurement Postgres does not have an equivalent of. One function call, run on either side, names precisely which transactions exist on one server and not the other: one on the old source, which is the row it took during its moment as a primary, and two on the new primary, which are the write it took and the write the replica took before any of this started.

So the old source has a transaction the new primary will never have. In Postgres that is the fork a rewind exists to undo. In MySQL it is nothing at all.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "change replication source to source_host='127.0.0.1', source_port=3308, source_user='repl', source_password='labpass', source_auto_position=1, get_source_public_key=1; start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select service_state from performance_schema.replication_applier_status")" = "ON" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select count(*) from shop.orders")" = "5" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running|Last_IO_Errno|Last_SQL_Errno|Replica_SQL_Running_State"
           Replica_IO_Running: Yes
          Replica_SQL_Running: Yes
                Last_IO_Errno: 0
               Last_SQL_Errno: 0
    Replica_SQL_Running_State: Replica has read all relay log; waiting for more updates
```

It just works. The old source connected to the new primary, asked for everything it was missing by identifier, got it, and reports both threads running with no error. There is no rewind, no refusal, no warning, and the divergence is still there.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select id, pad from shop.orders order by id"
+----+----------------------------+
| id | pad                        |
+----+----------------------------+
|  1 | one                        |
|  2 | two                        |
|  3 | written to the old source  |
|  4 | written to the new primary |
| 99 | written on the replica     |
+----+----------------------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select id, pad from shop.orders order by id"
+----+----------------------------+
| id | pad                        |
+----+----------------------------+
|  1 | one                        |
|  2 | two                        |
|  4 | written to the new primary |
| 99 | written on the replica     |
+----+----------------------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select replace(replace(gtid_subtract(@@gtid_executed, '$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e 'select replace(@@gtid_executed, char(10), char(32))')'), @@server_uuid, 'the old source'), char(10), ' ') as still_only_on_the_old_source"
the old source:6
```

Five rows on the old source and four on the new primary, for ever, and the subtraction still names the transaction that only one of them has. Every replica built from the new primary from now on will have four rows, and the fifth will sit on that one machine until somebody notices.

That is the trade in full. MySQL's failover is simpler because a replica is already a server, and its divergence is quieter because nothing in the protocol ever has to agree about history. The protection is the one Postgres gets for free from the timeline: super_read_only on every replica, so that the only writes a server ever has are ones it was sent. The repair, when it is needed, is to rebuild the old source from the new primary, because there is no program that makes a MySQL server go backwards.

## And in SQLite

There is no failover, because there is no second server and no connection to move. What there is, is the thing a failover is actually about: two copies of the same data, and a decision about which one is the truth.

```console runnable
$ cd $T/lite
```

```console runnable
$ printf '%s\n' "create table orders (id integer primary key, pad text);" "insert into orders values (1, 'one'), (2, 'two');" "pragma user_version = 1;" | sqlite3 app.db
```

```console runnable
$ sqlite3 app.db "pragma user_version; select count(*) from orders"
1
2
```

```console runnable
$ cp app.db copy.db
```

The copy is the standby. It is the whole of replication in SQLite, and the moment it exists the two files are free to disagree.

```console runnable
$ sqlite3 app.db "insert into orders values (3, 'on the original')"
```

```console runnable
$ sqlite3 copy.db "insert into orders values (3, 'on the copy')"
```

```console runnable
$ sqlite3 app.db "select id, pad from orders where id = 3"
3|on the original
```

```console runnable
$ sqlite3 copy.db "select id, pad from orders where id = 3"
3|on the copy
```

Both files took a row with id 3 and they hold different rows. This is the split brain with every piece of software removed from the explanation: nobody failed, nothing was promoted, there was no network and no log, and the two files still disagree permanently.

```console runnable
$ sqlite3 app.db "pragma integrity_check; pragma schema_version"
ok
1
```

```console runnable
$ sqlite3 copy.db "pragma integrity_check; pragma schema_version"
ok
1
```

Both of them are sound. That is the part worth sitting with, and it is just as true of the two Postgres servers earlier in this lesson: an integrity check, a checksum, a page verification and a backup validation will all pass on a database full of rows that nobody else has. Nothing inside a file can tell you it is the wrong copy.

```console runnable
$ cmp app.db copy.db > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sqlite3 copy.db "pragma user_version = 2"
```

```console runnable
$ sqlite3 copy.db "pragma user_version"
2
```

cmp says what we already knew, and the user version is the only thing SQLite offers for keeping track: a single integer in the header that nothing reads and nothing updates for you, which an application can use to stamp its own idea of a generation. That is the whole of timeline management, done by hand.

```console runnable
$ sqlite3 app.db ".dump orders" | tail -2
INSERT INTO orders VALUES(3,'on the original');
COMMIT;
```

```console runnable
$ sqlite3 copy.db ".dump orders" | tail -2
INSERT INTO orders VALUES(3,'on the copy');
COMMIT;
```

```console runnable
$ cd $T
```

And the rows themselves are the only way to tell the two copies apart, which means a merge, by hand, with somebody who knows which row is supposed to exist. The same sentence is the honest summary of a Postgres split brain: once both servers have taken writes, no program is going to sort it out for you. [[durability-and-recovery]] is about keeping one copy correct. This lesson is about never having two.

## What to remember

Promotion is one command and about two seconds. A standby stops replaying, selects a new timeline, removes its signal file and starts answering writes. Everything else about a failover is work you do around it.

There are two ways to ask and they differ in one thing that matters. pg_promote runs in SQL and needs a connection; pg_ctl promote runs in the shell and does not, which is why it is the one that works on a server too busy to accept one.

A timeline is a numbered branch of the write-ahead log, and a promotion starts a new one. The history file records where it forked from and is cumulative, so a standby several failovers behind can still work out where it belongs. recovery_target_timeline is latest by default, which is what lets a standby follow a promotion it was never told about.

A reading of pg_control_checkpoint is a reading of the last checkpoint, not of the server now. The live timeline is received_tli in pg_stat_wal_receiver on a standby, and the newest history file on a primary.

Pointing another standby at the new primary is two settings, not one. The connection string is the obvious half, and the slot name is the half people miss, because a base backup never carries the contents of pg_replslot and the new primary therefore has no slots at all.

Sequences jump by up to thirty two values at every promotion, because a sequence is written to the log in blocks rather than one value at a time. The ids in between are gone and nothing is wrong.

An old primary that is started is a second server that believes it owns the database. Nothing in Postgres stops it, the two servers have the same system identifier, and every write either of them takes from that moment exists on one machine only.

pg_rewind is the repair, and it is the only program that makes a Postgres server go backwards. It needs a cleanly shut down target, it copies the configuration files along with the data, and it leaves primary_slot_name pointing at a slot that no longer exists, so the two settings to put back after a rewind are the port and the slot.

target_session_attrs with a list of hosts is the client half of a failover. read-write is the useful value, because it asks for a server that will take writes rather than for a server with a particular role.

MySQL has no promotion step, because a replica is writable from the moment it starts. Failover there is stop replica and reset replica all, protection is super_read_only on every replica that might be promoted, and there is no rewind at all, so an old source that took a write is rebuilt rather than repaired.

```quiz
id: fo-q1
question: Which two things in a data directory make a server a standby rather than a primary?
options:
  - text: A standby.signal file, and the server reporting that it is in recovery
    correct: true
    explain: The signal file is what the postmaster reads at startup to decide to enter recovery, and pg_is_in_recovery is the state that follows from it. Promotion removes the file and ends the state, in that order.
  - text: A primary_conninfo setting, and a replication slot on the other server
    why: Both are about where a standby streams from, not about whether it is one. A standby with no connection string at all is still a standby, replaying whatever its restore command can find.
  - text: The recovery_target_timeline setting being latest
    why: That is a default on every server, primary or standby, and it only has an effect during recovery.
  - text: A timeline number above one in the control file
    why: A timeline above one means this server was promoted at some point in its history, which says nothing about what it is now.
```

```quiz
id: fo-q2
question: A standby was streaming from a primary that has just been promoted somewhere else. What does recovery_target_timeline being latest actually make it do?
options:
  - text: Fetch the timeline history file, see that its own timeline ended at the fork position, and restart streaming on the new timeline
    correct: true
    explain: Those are the log lines in order. The history file is how the standby learns a new timeline exists, and the fork position is how it knows its own has ended rather than been truncated.
  - text: Reconnect to whichever server is now the primary
    why: Nothing in Postgres discovers servers. The standby streams from the host in primary_conninfo and nowhere else, which is why repointing it is a manual change.
  - text: Replay the new primary's log from the beginning
    why: A standby continues from where it was. The fork position in the history file is exactly what lets it join the new timeline without recopying anything.
  - text: Promote itself, since the primary it knew about is gone
    why: No setting in Postgres promotes a server automatically. That is the job of whatever is watching from outside.
```

```quiz
id: fo-q3
question: Immediately after a promotion, pg_control_checkpoint still reports the old timeline. Why?
options:
  - text: It reports the timeline of the last completed checkpoint, and the end of recovery checkpoint has not finished yet
    correct: true
    explain: The control file is a record of the last checkpoint rather than of the server's current state. A checkpoint, or simply waiting for the one the promotion started, settles it.
  - text: The promotion failed and the server is still in recovery
    why: pg_is_in_recovery answers that question directly, and it reads false the moment the promotion completes, whatever the control file says.
  - text: The control file is only updated on shutdown
    why: It is updated at every checkpoint and restartpoint, which on a busy server is every few minutes.
  - text: Timelines are only visible on standbys
    why: A primary on timeline 2 is on timeline 2 for everything it writes. The history file names it, and the next checkpoint records it.
```

```quiz
id: fo-q4
question: A standby is repointed at a newly promoted primary by changing primary_conninfo alone, and it never streams. What is in its log?
options:
  - text: That the replication slot it is asking for does not exist, about once a second
    correct: true
    explain: primary_slot_name survives the change and still names the slot the old primary had for it. A base backup never copies the contents of pg_replslot, so the promoted standby has no slots at all and refuses every connection that asks for one.
  - text: That the timeline it wants is not a child of the primary's history
    why: That is the error for a standby whose own log has diverged, which is a rewind problem rather than a slot problem.
  - text: Nothing, because a connection string change needs a restart
    why: primary_conninfo and primary_slot_name are both sighup settings, and the log records a receiver being stopped and restarted on reload.
  - text: That authentication failed, because the slot belonged to another server
    why: Slots have no owner and no password. The refusal names the slot and nothing else.
```

```quiz
id: fo-q5
question: A row inserted on the promoted primary gets an id thirty three higher than the last row the old primary handed out. What happened?
options:
  - text: Sequence values are written to the log in blocks, so the promoted standby resumed from the end of the last block rather than from the last id used
    correct: true
    explain: Postgres logs a sequence every thirty two values to keep commits cheap, which means a crash or a promotion loses the unused remainder of the current block. The gap is expected and permanent.
  - text: The promotion reset the sequence to a safe value above every id in the table
    why: Nothing inspects the table. The value comes from the last sequence record in the log, which is why the size of the gap is the size of the log block.
  - text: The old primary and the new one both handed out ids, so they overlap
    why: That would give repeated ids rather than a gap, and in this lesson the old primary was still shut down when the row was written.
  - text: The sequence cache in the client session was discarded
    why: A cache in a session loses values when that session ends, not when a server is promoted, and the default cache is one value.
```

```quiz
id: fo-q6
question: An old primary is started after another server has been promoted, and a row is written to it. What is true of that row?
options:
  - text: It exists on that one server only, and no replication will ever carry it anywhere
    correct: true
    explain: The new primary's log forked before the row was written, so there is no stream that contains it. Recovering it means reading it out as data and applying it by hand, if anybody knows to look.
  - text: It will be replicated once the old primary is pointed at the new one
    why: Pointing the old primary at the new one means rewinding it, which throws that row away. A standby sends nothing to its primary.
  - text: It will cause a conflict that stops replication until somebody resolves it
    why: Nothing is connected, so there is nothing to conflict. The two servers simply disagree, quietly and for ever.
  - text: It is rejected, because the old primary notices it has been superseded
    why: Nothing tells it. The two servers share a system identifier and have no knowledge of each other.
```

```quiz
id: fo-q7
question: What does pg_rewind need before it will do anything, and what does it leave for you to fix afterwards?
options:
  - text: A cleanly shut down target, and afterwards the configuration it copied from the source, including the port and the slot name
    correct: true
    explain: A running or crashed target is refused in one line, because the program has to read a consistent data directory. And because configuration files live in the data directory, the rewind copies the source's, which is how a rewound server comes back on another server's port still asking for a slot that does not exist.
  - text: A base backup of the target taken beforehand, which it uses as the starting point
    why: The rewind works from the target's own files and the source's current state. A backup is worth taking first because the rewind discards the target's own history, but the program never reads one.
  - text: Nothing in particular, and it leaves a server ready to start as a standby
    why: It writes a signal file and a connection string with the recovery switch, but the settings it copied from the source are still wrong, and the server either fails to start or starts and never streams.
  - text: wal_log_hints turned off, so that the blocks can be compared
    why: It is the opposite. Either wal_log_hints or data checksums has to be on, so that the program can tell which blocks changed.
```

```quiz
id: fo-q8
question: A client connection string lists the standby first and the primary second, with target_session_attrs set to read-write. What happens?
options:
  - text: The client tries the standby, finds it will not take writes, and connects to the primary
    correct: true
    explain: libpq tries the hosts in order and keeps the first one that matches what was asked for. read-write is the useful value in a failover because it is a question about what the application needs rather than about what role a server holds.
  - text: It connects to the standby, because it is first in the list
    why: That is what any does. read-write skips a server that reports itself read only.
  - text: It fails, because the first host in the list is not writable
    why: The list is tried in order until one matches. A failure needs every host to be unreachable or unsuitable.
  - text: It connects to whichever host answers faster
    why: There is a setting for choosing randomly, load_balance_hosts, and it is off by default. Without it the order in the string is the order tried.
```

```quiz
id: fo-q9
question: In MySQL, what makes a failover safe that in Postgres comes for free from the timeline?
options:
  - text: super_read_only on every replica, because a MySQL replica accepts writes from anybody by default
    correct: true
    explain: A write taken by a replica is an errant transaction. It exists under the replica's own identifier, can never be replicated anywhere, and makes every later failover involving that server a divergence. super_read_only refuses writes from everybody including the administrator, which is the behaviour a Postgres standby has without being configured.
  - text: Running reset replica all before anything else, which locks the server against writes
    why: It forgets the connection details and nothing more. The server was already writable before it and is still writable after it.
  - text: Turning on GTID mode, which prevents a server from applying a transaction it has already seen
    why: GTIDs are what let you measure a divergence with gtid_subtract, and they do stop a transaction being applied twice. They do nothing to stop a local write becoming a transaction of its own.
  - text: Semisynchronous replication, which refuses a commit the replica has not acknowledged
    why: That closes the window on losing an acknowledged commit, which is the subject of the lesson before this one. It says nothing about what a replica does with writes of its own.
```

```task
id: fo-promote
title: A promotion, line by line
folder: /home/learner/lab/fo-promote
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fo-promote
  rm -f /home/learner/lab/fo-promote/before.txt /home/learner/lab/fo-promote/promoted.txt /home/learner/lab/fo-promote/history.txt /home/learner/lab/fo-promote/refused.txt
goal: |
  Build a primary on port 5951 with one standby on 5952, stop the primary, promote the standby, and record what changed. Write four files:

  1. `before.txt` -- one line with whether the standby is in recovery and the timeline its receiver is on, before anything happens
  2. `promoted.txt` -- one line with the same recovery answer after the promotion, and the number of signal files left in the standby's data directory
  3. `history.txt` -- one line with the name of the timeline history file the promotion wrote and the reason recorded in it
  4. `refused.txt` -- what pg_promote says when it is asked to promote the server it just promoted
hints:
  - pg_is_in_recovery returns a boolean, and concatenating a boolean into text gives you the words true and false rather than t and f. Pick one and let the check expect it.
  - The live timeline on a standby is received_tli in pg_stat_wal_receiver, which has no row at all until the receiver has connected. Wait for the row.
  - A promotion is finished when pg_is_in_recovery reads false, not when pg_ctl returns. Poll it rather than sleeping.
  - The history file has three tab separated fields, so cut with no arguments but a field number will give you the third one.
solution: |
  cd /home/learner/lab/fo-promote
  rm -f before.txt promoted.txt history.txt refused.txt p1.log s1.log
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/fo-promote'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5951" start
  export PGHOST=/home/learner/lab/fo-promote PGPORT=5951 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create table t (id int)" > /dev/null
  pg_basebackup -D s1 -R -X stream -c fast
  printf '%s\n' "port = 5952" "unix_socket_directories = '/home/learner/lab/fo-promote'" >> s1/postgresql.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -p 5952 -tAq -c "select count(*) from pg_stat_wal_receiver" 2>/dev/null)" = "1" ]; do sleep 1; done'
  psql -w -p 5952 -tA -c "select pg_is_in_recovery()::text || ' ' || (select received_tli from pg_stat_wal_receiver)" > before.txt
  pg_ctl -D p1 -m fast stop
  pg_ctl -D s1 promote
  timeout 90 sh -c 'until [ "$(psql -w -p 5952 -tAq -c "select pg_is_in_recovery()::text")" = "false" ]; do sleep 1; done'
  printf '%s %s\n' "$(psql -w -p 5952 -tAq -c "select pg_is_in_recovery()::text")" "$(ls -A s1 | grep -c signal)" > promoted.txt
  printf '%s %s\n' "$(ls s1/pg_wal | grep history)" "$(cut -f3 s1/pg_wal/00000002.history)" > history.txt
  psql -w -p 5952 -c "select pg_promote()" > refused.txt 2>&1
  pg_ctl -D s1 -m fast stop
checks:
  - name: "a standby, on the first timeline"
    run: cd /home/learner/lab/fo-promote && test -s before.txt && cat before.txt
    expect: |
      true 1
  - name: "a primary, with no signal file"
    run: cd /home/learner/lab/fo-promote && test -s promoted.txt && cat promoted.txt
    expect: |
      false 0
  - name: "the history it wrote"
    run: cd /home/learner/lab/fo-promote && test -s history.txt && cat history.txt
    expect: |
      00000002.history no recovery target specified
  - name: "not twice"
    run: cd /home/learner/lab/fo-promote && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  recovery is not in progress
      HINT:  Recovery control functions can only be executed during recovery.
```

```task
id: fo-follow
title: The standby nobody told
folder: /home/learner/lab/fo-follow
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fo-follow
  rm -f /home/learner/lab/fo-follow/stuck.txt /home/learner/lab/fo-follow/pointed.txt /home/learner/lab/fo-follow/followed.txt /home/learner/lab/fo-follow/slots.txt
goal: |
  Build a primary on port 5961 with two standbys on 5962 and 5963, each streaming through a slot of its own. Stop the primary, promote the one on 5962, and make the one on 5963 follow it. Write four files:

  1. `stuck.txt` -- one line with the number of receiver rows on 5963 and the number of rows it can see, taken after the promotion and before anything is changed
  2. `pointed.txt` -- one line with the receiver status and timeline on 5963 once it is streaming from the new primary
  3. `followed.txt` -- the number of rows on 5963 after a second row is written to the new primary
  4. `slots.txt` -- the number of replication slots on the new primary
hints:
  - Two settings have to change on the standby, not one, and both of them are sighup settings so a reload is enough.
  - A base backup does not copy the contents of pg_replslot, which is what makes the second of those two settings necessary.
  - The receiver is gone for a while after the primary stops and before the reload takes effect. Wait for the count to be zero before recording it, and wait for a row with the new timeline afterwards.
  - Build each standby with the switch that creates its slot on the primary and the switch that writes the recovery configuration, so that only the two settings you mean to change are yours to change.
solution: |
  cd /home/learner/lab/fo-follow
  rm -f stuck.txt pointed.txt followed.txt slots.txt p1.log s1.log s2.log
  for d in s2 s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1 s2
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/fo-follow'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5961" start
  export PGHOST=/home/learner/lab/fo-follow PGPORT=5961 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create table t (id int)" > /dev/null
  psql -w -q -c "insert into t values (1)" > /dev/null
  pg_basebackup -D s1 -R -X stream -C -S slot1 -c fast
  printf '%s\n' "port = 5962" "unix_socket_directories = '/home/learner/lab/fo-follow'" >> s1/postgresql.conf
  pg_basebackup -D s2 -R -X stream -C -S slot2 -c fast
  printf '%s\n' "port = 5963" "unix_socket_directories = '/home/learner/lab/fo-follow'" >> s2/postgresql.conf
  pg_ctl -D s1 -l s1.log start
  pg_ctl -D s2 -l s2.log start
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "2" ]; do sleep 1; done'
  pg_ctl -D p1 -m fast stop
  pg_ctl -D s1 promote
  timeout 90 sh -c 'until [ "$(psql -w -p 5962 -tAq -c "select pg_is_in_recovery()::text")" = "false" ]; do sleep 1; done'
  timeout 90 sh -c 'until [ "$(psql -w -p 5963 -tAq -c "select count(*) from pg_stat_wal_receiver")" = "0" ]; do sleep 1; done'
  printf '%s %s\n' "$(psql -w -p 5963 -tAq -c "select count(*) from pg_stat_wal_receiver")" "$(psql -w -p 5963 -tAq -c "select count(*) from t")" > stuck.txt
  psql -w -p 5963 -q -c "alter system set primary_conninfo = 'host=/home/learner/lab/fo-follow port=5962 user=learner'" > /dev/null
  psql -w -p 5963 -q -c "alter system set primary_slot_name = ''" > /dev/null
  psql -w -p 5963 -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 90 sh -c 'until [ "$(psql -w -p 5963 -tAq -c "select count(*) from pg_stat_wal_receiver where received_tli = 2")" = "1" ]; do sleep 1; done'
  psql -w -p 5963 -tA -c "select status || ' ' || received_tli from pg_stat_wal_receiver" > pointed.txt
  psql -w -p 5962 -q -c "insert into t values (2)" > /dev/null
  timeout 90 sh -c 'until [ "$(psql -w -p 5963 -tAq -c "select count(*) from t")" = "2" ]; do sleep 1; done'
  psql -w -p 5963 -tAq -c "select count(*) from t" > followed.txt
  psql -w -p 5962 -tAq -c "select count(*) from pg_replication_slots" > slots.txt
  pg_ctl -D s2 -m fast stop
  pg_ctl -D s1 -m fast stop
checks:
  - name: "pointed at a server that is gone"
    run: cd /home/learner/lab/fo-follow && test -s stuck.txt && cat stuck.txt
    expect: |
      0 1
  - name: "streaming the new timeline"
    run: cd /home/learner/lab/fo-follow && test -s pointed.txt && cat pointed.txt
    expect: |
      streaming 2
  - name: "and following it"
    run: cd /home/learner/lab/fo-follow && test -s followed.txt && cat followed.txt
    expect: |
      2
  - name: "no slots came with the backup"
    run: cd /home/learner/lab/fo-follow && test -s slots.txt && cat slots.txt
    expect: |
      0
```

```task
id: fo-rewind
title: A split brain and its repair
folder: /home/learner/lab/fo-rewind
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fo-rewind
  rm -f /home/learner/lab/fo-rewind/split.txt /home/learner/lab/fo-rewind/refused.txt /home/learner/lab/fo-rewind/diverged.txt /home/learner/lab/fo-rewind/streaming.txt
goal: |
  Build a primary on port 5971 with one standby on 5972, stop the primary, promote the standby, then start the old primary again and write a row to each of them. Record the divergence, then repair it with pg_rewind. Write four files:

  1. `split.txt` -- one line with the last pad value on the old primary and the last pad value on the new one
  2. `refused.txt` -- the last line pg_rewind prints when it is asked to rewind a server that is running
  3. `diverged.txt` -- the first line of a pg_rewind dry run once the old primary is shut down, with the log position replaced by the words a position
  4. `streaming.txt` -- one line with the receiver status and timeline on the rewound server, and the number of rows there whose pad is old
hints:
  - Write single words into the pad column on each side, so that one line of two values is unambiguous.
  - pg_rewind will not touch a server that is running or that stopped without a clean shutdown, and the error is the last line it prints.
  - The log positions in the dry run are stable for a given run and meaningless across runs, so replace them with a fixed phrase before writing the file.
  - After the rewind two settings are wrong, and neither of them is in postgresql.auto.conf. One is the port, which the rewind copied from the source, and the other is the slot name, which it did not.
solution: |
  cd /home/learner/lab/fo-rewind
  rm -f split.txt refused.txt diverged.txt streaming.txt p1.log s1.log
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/fo-rewind'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5971" start
  export PGHOST=/home/learner/lab/fo-rewind PGPORT=5971 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create table t (id serial primary key, pad text)" > /dev/null
  psql -w -q -c "insert into t (pad) values ('before')" > /dev/null
  pg_basebackup -D s1 -R -X stream -C -S slot1 -c fast
  printf '%s\n' "port = 5972" "unix_socket_directories = '/home/learner/lab/fo-rewind'" >> s1/postgresql.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "1" ]; do sleep 1; done'
  pg_ctl -D p1 -m fast stop
  pg_ctl -D s1 promote
  timeout 90 sh -c 'until [ "$(psql -w -p 5972 -tAq -c "select pg_is_in_recovery()::text")" = "false" ]; do sleep 1; done'
  pg_ctl -D p1 -l p1.log start
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "insert into t (pad) values ('old')" > /dev/null
  psql -w -p 5972 -q -c "insert into t (pad) values ('new')" > /dev/null
  printf '%s %s\n' "$(psql -w -tAq -c "select pad from t order by id desc limit 1")" "$(psql -w -p 5972 -tAq -c "select pad from t order by id desc limit 1")" > split.txt
  pg_rewind --target-pgdata=p1 --source-server="host=/home/learner/lab/fo-rewind port=5972 user=learner dbname=postgres" --dry-run 2>&1 | tail -1 > refused.txt
  pg_ctl -D p1 -m fast stop
  pg_rewind --target-pgdata=p1 --source-server="host=/home/learner/lab/fo-rewind port=5972 user=learner dbname=postgres" --dry-run 2>&1 | head -1 | sed -E 's/0\/[0-9A-F]+/a position/' > diverged.txt
  pg_rewind --target-pgdata=p1 --source-server="host=/home/learner/lab/fo-rewind port=5972 user=learner dbname=postgres" -R
  printf '%s\n' "port = 5971" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log start
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "alter system set primary_slot_name = ''" > /dev/null
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_wal_receiver where received_tli = 2")" = "1" ]; do sleep 1; done'
  printf '%s %s\n' "$(psql -w -tA -c "select status || ' ' || received_tli from pg_stat_wal_receiver")" "$(psql -w -tAq -c "select count(*) from t where pad = 'old'")" > streaming.txt
  pg_ctl -D p1 -m fast stop
  pg_ctl -D s1 -m fast stop
checks:
  - name: "two servers, two last rows"
    run: cd /home/learner/lab/fo-rewind && test -s split.txt && cat split.txt
    expect: |
      old new
  - name: "not while it is running"
    run: cd /home/learner/lab/fo-rewind && test -s refused.txt && cat refused.txt
    expect: |
      pg_rewind: error: target server must be shut down cleanly
  - name: "where they forked"
    run: cd /home/learner/lab/fo-rewind && test -s diverged.txt && cat diverged.txt
    expect: |
      pg_rewind: servers diverged at WAL location a position on timeline 1
  - name: "streaming, and its own row gone"
    run: cd /home/learner/lab/fo-rewind && test -s streaming.txt && cat streaming.txt
    expect: |
      streaming 2 0
```
