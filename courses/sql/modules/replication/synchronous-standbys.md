---
id: synchronous-standbys
title: "Synchronous standbys"
summary: "Make a standby synchronous, measure what the commit costs, and watch what happens when the standby you are waiting for is not there."
minutes: 50
objectives:
  - "Read the five values of synchronous_commit and say which of the four standby positions each one waits for"
  - "Name one standby, then a quorum, and read sync_state and sync_priority for each form"
  - "Measure what a commit costs at each level on the same database"
  - "Produce a commit that waits for ever, find it in pg_stat_activity, and cancel it"
  - "Watch the synchronous role move to another standby by itself, and compare the whole design with MySQL's timeout"
---

The three lessons before this one built a standby, read from it, and explained the slot that keeps its log. In all of them a commit on the primary returned as soon as the primary had written it. The standby caught up afterwards, and if the primary had burned down in between, the rows it had just acknowledged would have been gone.

This lesson is about closing that window. A synchronous standby is one the primary waits for before telling the client that the commit is done, and the whole subject is two settings: one that says how far the standby has to get, and one that says which standby counts.

The cost is the point. Waiting for another machine turns a commit from a local disk flush into a network round trip, and the lesson measures that on the same database rather than asserting it. The other cost is less obvious and worse: a primary told to wait for a standby that is not there waits for ever, which is an outage with no failed component in it.

This lab is one primary on port 5901 with two standbys on 5902 and 5903, named standby1 and standby2 by their cluster_name. Two MySQL servers on 3307 and 3308 do the same job with a timeout instead, and a SQLite database at the end shows what the same dial looks like when there is no second machine at all.

## What synchronous means here

Two settings, and they are not the same kind of thing.

```console runnable
$ psql -w -c "select name, setting, coalesce(enumvals::text, 'free text') as values, context from pg_settings where name in ('synchronous_commit', 'synchronous_standby_names')"
           name            | setting |                  values                  | context 
---------------------------+---------+------------------------------------------+---------
 synchronous_commit        | on      | {local,remote_write,remote_apply,on,off} | user
 synchronous_standby_names |         | free text                                | sighup
(2 rows)
```

synchronous_commit is an enumeration of five values and its context is user, which means any session can change it for itself and any transaction can change it for itself. synchronous_standby_names is free text and its context is sighup, which means a reload is enough and a restart is never needed.

The five levels are a list of how far a commit has to get before the client is told about it. off means not even the primary's own log has been flushed, which is the setting the [[durability-and-recovery]] module measured on its own. local means the primary's log is flushed and nothing else is waited for, which is what the first three lessons of this module were doing without saying so. remote_write means the bytes have reached a standby's process. on means a standby has flushed them to its own disk. remote_apply means a standby has replayed them, so a query there can see the row.

Four of those five are positions in pg_stat_replication: sent, written, flushed, replayed. That is the whole of the subject, and the rest of this lesson is that sentence with the numbers filled in.

```console runnable
$ psql -w -tA -c "select current_setting('synchronous_commit') as level, (current_setting('synchronous_standby_names') = '') as nobody_named"
on|t
```

The default is on, and no standby is named, which is the combination most installations run without ever reading it. on with nobody named is not synchronous replication. It is a local flush, because there is nobody to wait for.

```console runnable
$ psql -w -c "insert into orders (pad) values ('nobody named yet')"
INSERT 0 1
```

```console runnable
$ psql -w -tA -c "select count(*) from pg_stat_replication"
0
```

That commit returned at the speed of the local disk, with no standby in existence. The level was on the whole time.

## Two standbys, and nobody waiting

Both standbys are built the way the first lesson of this module built one, with a slot each and the recovery switch writing the connection string. The only addition is a cluster_name, because that is the name synchronous_standby_names will match on.

```console runnable
$ pg_basebackup -D s1 -C -S standby1 -R -X stream; echo "exit $?"
exit 0
```

```console runnable
$ printf '%s\n' "port = 5902" "unix_socket_directories = '/home/learner/lab/sy'" "cluster_name = 'standby1'" >> s1/postgresql.conf; echo "exit $?"
exit 0
```

```console runnable
$ pg_basebackup -D s2 -C -S standby2 -R -X stream; echo "exit $?"
exit 0
```

```console runnable
$ printf '%s\n' "port = 5903" "unix_socket_directories = '/home/learner/lab/sy'" "cluster_name = 'standby2'" >> s2/postgresql.conf; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D s1 -l s1.log start | tail -1
server started
```

```console runnable
$ pg_ctl -D s2 -l s2.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

Both are streaming. This is the state to read carefully before anything is made synchronous.

```console runnable
$ psql -w -c "select application_name, state, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name |   state   | sync_state | sync_priority 
------------------+-----------+------------+---------------
 standby1         | streaming | async      |             0
 standby2         | streaming | async      |             0
(2 rows)
```

sync_state is async for both of them and sync_priority is zero for both of them. Those two columns are the whole answer to the question of who is being waited for, and zero means nobody.

```console runnable
$ psql -w -c "insert into orders (pad) values ('two standbys, neither waited for')"
INSERT 0 1
```

Asynchronous does not mean slow or unreliable. The row is on both standbys a moment later.

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sent_lsn = replay_lsn")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, (sent_lsn = write_lsn) as sent_is_written, (write_lsn = flush_lsn) as written_is_flushed, (flush_lsn = replay_lsn) as flushed_is_replayed from pg_stat_replication order by application_name"
 application_name | sent_is_written | written_is_flushed | flushed_is_replayed 
------------------+-----------------+--------------------+---------------------
 standby1         | t               | t                  | t
 standby2         | t               | t                  | t
(2 rows)
```

All four positions are equal for both standbys: what was sent was written, what was written was flushed, what was flushed was replayed. It took a wait loop to be sure of that, which is the whole difference. The primary did not check. The commit returned, and the positions became equal afterwards, in their own time.

## Naming one standby

The setting takes a name, and the name it takes is the standby's application_name, which is the cluster_name the standby was given in its own configuration file.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = 'standby1'"
ALTER SYSTEM
```

```console runnable
$ psql -w -c "select pg_reload_conf()"
 pg_reload_conf 
----------------
 t
(1 row)
```

The function returns true and nothing was interrupted. A reload is the whole of the change, for the reason the [[configuration]] module gave it: the setting's context is sighup.

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby1         | sync       |             1
 standby2         | async      |             0
(2 rows)
```

One row changed. standby1 is sync with priority 1, standby2 is async with priority 0. From this moment every commit on the primary waits for standby1 to flush the commit record to its disk before the client is told anything.

```console runnable
$ psql -w -c "show synchronous_standby_names"
 synchronous_standby_names 
---------------------------
 standby1
(1 row)
```

```console runnable
$ grep -n 'synchronous_standby_names' p1.log | tail -1
8:LOG:  parameter "synchronous_standby_names" changed to "standby1"
```

The log says what changed and to what. This is the only line the primary writes when the setting changes, and it is worth knowing that it says nothing about standbys at all, because the standbys are evaluated separately and later.

```console runnable
$ psql -w -c "insert into orders (pad) values ('one standby had to answer')"
INSERT 0 1
```

That insert waited for the standby. Nothing about the output says so, which is the first practical difficulty with synchronous replication: a commit that waited and a commit that did not look identical from the client.

```console runnable
$ psql -w -c "select application_name, sync_state, write_lag is not null as has_write_lag, flush_lag is not null as has_flush_lag, replay_lag is not null as has_replay_lag from pg_stat_replication order by application_name"
 application_name | sync_state | has_write_lag | has_flush_lag | has_replay_lag 
------------------+------------+---------------+---------------+----------------
 standby1         | sync       | t             | t             | t
 standby2         | async      | t             | t             | t
(2 rows)
```

The three lag columns are not null for both standbys, which is a reminder that they are measured for every standby whether it is synchronous or not. The lag columns are the subject of the second lesson of this module. Here they are only useful as a warning: they are times, measured by sending a timestamp and waiting for it to come back, and they are not what synchronous replication waits for. What it waits for is the positions.

## FIRST and ANY

A single name is the simple case. The setting's full form is a number and a list, with a word in front of the number that decides whether the list is ordered.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = 'FIRST 2 (standby1, standby2)'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby1         | sync       |             1
 standby2         | sync       |             2
(2 rows)
```

FIRST 2 of two names means wait for both. The priorities are 1 and 2, which is their position in the list, and both read as sync because both are being waited for.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = 'ANY 1 (standby1, standby2)'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where ascii(sync_state) = 113")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby1         | quorum     |             1
 standby2         | quorum     |             1
(2 rows)
```

ANY 1 of the same two names means wait for whichever answers first. Both read as quorum and both have priority 1, because ANY has no order in it. This is the form to reach for when you want a commit on two machines without making either machine able to stop the database on its own.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = 'FIRST 1 (standby2, standby1)'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where ascii(sync_state) = 112")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby1         | potential  |             2
 standby2         | sync       |             1
(2 rows)
```

FIRST 1 with standby2 written first is the same two standbys and a different answer. standby2 is sync with priority 1 and standby1 is potential with priority 2. Potential means named, connected, and not currently waited for. It is the queue behind the synchronous standby, and the primary moves a potential standby into the role by itself when the one ahead of it goes away.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = '*'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority = 1")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby1         | sync       |             1
 standby2         | potential  |             1
(2 rows)
```

A star means every connected standby is a candidate, which gives one sync and the rest potential, all at priority 1. It is the setting that looks convenient and is rarely what anybody wants, because the standby that gets the role is whichever one the primary happened to pick, and it changes when standbys reconnect.

## What a commit actually waits for

The five levels differ in which of the four positions they wait for, and the cleanest way to see the difference between the last two is to stop one of them from happening. Pausing replay on a standby stops it applying the log and does not stop it receiving or flushing it.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = 'standby1'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -c "select pg_wal_replay_pause()"
 pg_wal_replay_pause 
---------------------
 
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_get_wal_replay_pause_state()"
 pg_get_wal_replay_pause_state 
-------------------------------
 paused
(1 row)
```

The standby is paused. It is still connected, still receiving, still flushing to its own disk, and no longer replaying.

```console runnable
$ psql -w -c "insert into orders (pad) values ('flushed on the standby, not applied')"
INSERT 0 1
```

That commit went through. The level was on, which waits for the flush, and the flush is still happening. A paused standby satisfies on completely.

```console runnable
$ psql -w -c "set synchronous_commit = remote_apply" -c "insert into orders (pad) values ('needs the standby to apply it')" > apply.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select state, wait_event_type, wait_event from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7"
 state  | wait_event_type | wait_event 
--------+-----------------+------------
 active | IPC             | SyncRep
(1 row)
```

That one is still waiting. The wait event is SyncRep, its type is IPC, and the state is active, which is the shape of every synchronous commit that is in progress. The level was remote_apply, which waits for the record to be replayed, and replay is the one thing a paused standby is not doing.

```console runnable
$ psql -w -tA -c "select count(*) from orders where pad like 'needs the standby%'"
0
```

While the commit waits, no other session can see the row. The commit record is flushed on the primary, the transaction is committed locally, and the row is invisible because the committing backend has not finished the commit from the client's point of view.

```console runnable
$ psql -w -p 5902 -c "select pg_wal_replay_resume()"
 pg_wal_replay_resume 
----------------------
 
(1 row)
```

```console runnable
$ timeout 60 sh -c 'until [ -s apply.log ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ cat apply.log
SET
INSERT 0 1
```

```console runnable
$ psql -w -tA -c "select count(*) from orders where pad like 'needs the standby%'"
1
```

Resuming replay released it. Nothing was lost and nothing was retried; the commit was waiting for an event that then happened.

```console runnable
$ psql -w -c "alter system reset synchronous_standby_names"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "0" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "set synchronous_commit = remote_apply" -c "insert into orders (pad) values ('remote apply with nobody named')"
SET
INSERT 0 1
```

And this is the sentence worth keeping about the levels: remote_apply with nobody named is not slow and not dangerous, it is nothing at all. The level says how far to wait. The names say whether anybody is being waited for. Setting one without the other is the most common way to think you have synchronous replication and not have it.

## A commit with nobody to answer it

So far every name in the setting belonged to a standby that was connected. This section is what happens when it does not, which is the failure mode that takes down more databases than any other part of this subject.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = 'standby3'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "0" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state from pg_stat_replication order by application_name"
 application_name | sync_state 
------------------+------------
 standby1         | async
 standby2         | async
(2 rows)
```

Both standbys read as async, because neither of them is named. standby3 does not exist. Nothing is wrong with the primary, nothing is wrong with the standbys, and the view shows no sign at all of what is about to happen.

```console runnable
$ psql -w -c "insert into orders (pad) values ('waits for a standby that is not there')" > waits.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select state, wait_event_type, wait_event, backend_type from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7"
 state  | wait_event_type | wait_event |  backend_type  
--------+-----------------+------------+----------------
 active | IPC             | SyncRep    | client backend
(1 row)
```

The commit is waiting on SyncRep and it will wait for ever. The backend type is a client backend, the state is active, and there is no timeout anywhere in Postgres that will end this wait. Reads carry on throughout, which is what makes the symptom confusing: the database answers every select and accepts every connection, and nothing can be written.

```console runnable
$ psql -w -tA -c "select count(*) from orders where pad like 'waits for a standby%'"
0
```

```console runnable
$ psql -w -tA -c "select count(*) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7"
1
```

```console runnable
$ psql -w -tAq -c "select pg_cancel_backend(pid) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7"
t
```

```console runnable
$ timeout 60 sh -c 'until [ -s waits.log ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ cat waits.log
WARNING:  canceling wait for synchronous replication due to user request
DETAIL:  The transaction has already committed locally, but might not have been replicated to the standby.
INSERT 0 1
```

That is the message to know by heart. It is a warning and not an error, and the detail line says why: the transaction has already committed locally. The wait happens after the commit record is flushed, so cancelling the wait cannot undo the commit. The insert reports success underneath the warning because it did succeed.

```console runnable
$ psql -w -tA -c "select count(*) from orders where pad like 'waits for a standby%'"
1
```

```console runnable
$ psql -w -p 5902 -tA -c "select count(*) from orders where pad like 'waits for a standby%'"
1
```

The row is on the primary and on the standby, and the only thing that was cancelled was the waiting. This is the hole in synchronous replication that no setting closes: a client that was told its commit failed, or told nothing at all because it timed out and gave up, may have committed. The guarantee synchronous replication gives is about the standby having the data, not about the client knowing whether it does.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = 'FIRST 3 (standby1, standby2)'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "2" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby1         | sync       |             1
 standby2         | sync       |             2
(2 rows)
```

Now the other way to reach the same outage. FIRST 3 of a list of two names is accepted without complaint, and both standbys read as sync, which is the healthiest-looking view in this lesson. Three acknowledgements can never arrive, because there are two standbys.

```console runnable
$ psql -w -c "insert into orders (pad) values ('three of two')" > three.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -tAq -c "select pg_cancel_backend(pid) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7"
t
```

```console runnable
$ timeout 60 sh -c 'until [ -s three.log ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ cat three.log
WARNING:  canceling wait for synchronous replication due to user request
DETAIL:  The transaction has already committed locally, but might not have been replicated to the standby.
INSERT 0 1
```

The same warning, from a setting with no typo in the names and a wrong number in front of them. Only the syntax of this setting is checked at reload. The count is not compared with the length of the list, and nothing on the primary will ever tell you the number is unreachable.

## When the synchronous standby goes away

A standby being waited for is a standby that can stop the database by failing. That is the trade at the centre of this subject, and Postgres offers exactly one thing to soften it: a list with more than one name in it.

```console runnable
$ psql -w -c "alter system set synchronous_standby_names = 'FIRST 1 (standby1, standby2)'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where ascii(sync_state) = 112")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby1         | sync       |             1
 standby2         | potential  |             2
(2 rows)
```

FIRST 1 of two names. standby1 holds the role, standby2 is the candidate behind it.

```console runnable
$ pg_ctl -D s1 -m fast stop | tail -1
server stopped
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby2         | sync       |             2
(1 row)
```

The role moved by itself. standby2 is sync now, with priority 2, which is still its position in the list. No reload happened, nothing was reconfigured, and the primary did not pause for anything other than the moment it took to notice.

```console runnable
$ psql -w -c "insert into orders (pad) values ('the second standby answered instead')"
INSERT 0 1
```

```console runnable
$ timeout 60 sh -c 'until [ "$(grep -c "is now a synchronous standby" p1.log)" -gt 0 ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep 'is now a synchronous standby' p1.log | grep standby2 | tail -1
LOG:  standby "standby2" is now a synchronous standby with priority 2
```

That log line is written by the walsender of the standby that took over, and it is written when the walsender next has something to do rather than at the moment the other standby disconnected. That is why the insert above it is load bearing: on an idle primary the line can be seconds late, which makes it a poor thing to alert on and a useful thing to read afterwards.

```console runnable
$ pg_ctl -D s1 -l s1.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority = 1 and ascii(sync_state) = 115")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, sync_state, sync_priority from pg_stat_replication order by application_name"
 application_name | sync_state | sync_priority 
------------------+------------+---------------
 standby1         | sync       |             1
 standby2         | potential  |             2
(2 rows)
```

And it moved back, because the list is ordered and standby1 is first in it. standby2 is potential again.

```console runnable
$ grep -c 'is now a synchronous standby' p1.log
4
```

Four of those lines in the log for two standbys and one failover, which is the other half of the warning about alerting on them: the line is written whenever a walsender works out that it holds the role, including on every reconnection, so a count of them is a count of events and not a count of failovers.

What this section does not show, because it cannot be shown without an outage, is the case with one name in the list. FIRST 1 of one standby, or a bare name, is a database that stops accepting writes when that standby stops. Two names is the smallest configuration that is both synchronous and able to survive a standby failure, and that is the real reason the quorum forms exist.

## What it costs

The objective of this lesson includes measuring the cost, and the measurement is worth doing on your own hardware rather than taking from somebody else's. Two hundred single row commits in one session, four times, with only the level changed.

```console runnable
$ for i in $(seq 1 200); do echo "insert into orders (pad) values ('one commit');"; done > cmt.sql; echo "exit $?"
exit 0
```

```console runnable
$ date +%s%N > w0; psql -w -q -c "set synchronous_commit = off" -f cmt.sql > /dev/null; date +%s%N > w1; echo "exit $?"
exit 0
```

```console runnable
$ date +%s%N > w2; psql -w -q -c "set synchronous_commit = local" -f cmt.sql > /dev/null; date +%s%N > w3; echo "exit $?"
exit 0
```

```console runnable
$ date +%s%N > w4; psql -w -q -c "set synchronous_commit = on" -f cmt.sql > /dev/null; date +%s%N > w5; echo "exit $?"
exit 0
```

```console runnable
$ date +%s%N > w6; psql -w -q -c "set synchronous_commit = remote_apply" -f cmt.sql > /dev/null; date +%s%N > w7; echo "exit $?"
exit 0
```

Four runs of the same two hundred commits. The comparisons are the interesting part, and they are comparisons rather than millisecond readings because the numbers themselves depend on the disk, the filesystem and what else the machine is doing.

```console runnable
$ echo "flushing the primary cost more than not flushing it: $([ $(( $(cat w3) - $(cat w2) )) -gt $(( $(cat w1) - $(cat w0) )) ] && echo yes || echo no)"
flushing the primary cost more than not flushing it: yes
```

```console runnable
$ echo "waiting for a standby cost more than flushing the primary: $([ $(( $(cat w5) - $(cat w4) )) -gt $(( $(cat w3) - $(cat w2) )) ] && echo yes || echo no)"
waiting for a standby cost more than flushing the primary: yes
```

```console runnable
$ echo "waiting for a standby cost less than ten times what flushing the primary did: $([ $(( $(cat w5) - $(cat w4) )) -lt $(( 10 * ($(cat w3) - $(cat w2)) )) ] && echo yes || echo no)"
waiting for a standby cost less than ten times what flushing the primary did: yes
```

```console runnable
$ echo "waiting for apply cost less than twice what waiting for flush did: $([ $(( $(cat w7) - $(cat w6) )) -lt $(( 2 * ($(cat w5) - $(cat w4)) )) ] && echo yes || echo no)"
waiting for apply cost less than twice what waiting for flush did: yes
```

```console runnable
$ psql -w -tA -c "select count(*) from orders"
2809
```

Read those four answers in order. Flushing the primary's log costs more than not flushing it, which is the difference between off and local and is the oldest durability trade there is. Waiting for a standby costs more again, which is the difference between local and on. It does not cost twice as much, because this standby is on the same machine and its disk is the same disk, so the round trip is a socket write and a flush that the standby was going to do anyway.

Waiting for apply costs no more than waiting for flush here, and that is the one number in this lesson that will not survive being moved to a real pair of machines. On an idle standby replay happens immediately after the flush, so remote_apply and on finish together. On a standby that is replaying a long transaction, resolving a conflict, or paused, remote_apply is the level that waits and on is the level that does not, which the section before this one showed with the pause.

What this measurement does not capture is the shape of the cost. A local flush is a fixed amount of work on one machine. Waiting for a standby is a round trip, which means the cost is the network plus the standby's worst moment, and the standby's worst moment is not something your primary controls.

## A default that is not the session's

synchronous_commit is a user setting, which means it has the full set of places a user setting can be set from, and it is worth knowing them because a level set in one of them is a level nobody reading the configuration file will find.

```console runnable
$ psql -w -c "alter database shop set synchronous_commit = local"
ALTER DATABASE
```

```console runnable
$ psql -w -tA -c "select d.datname, s.setconfig from pg_db_role_setting s join pg_database d on d.oid = s.setdatabase"
shop|{synchronous_commit=local}
```

```console runnable
$ psql -w -c "show synchronous_commit"
 synchronous_commit 
--------------------
 local
(1 row)
```

The level now comes from the database. A new session connecting to shop reads local, and a session connecting to another database on the same cluster does not. The setting lives in pg_db_role_setting, which is the catalog [[backup-and-restore]] described as the one no database dump carries.

```console runnable
$ psql -w -c "alter database shop reset synchronous_commit"
ALTER DATABASE
```

```console runnable
$ psql -w -c "alter role learner set synchronous_commit = remote_apply"
ALTER ROLE
```

```console runnable
$ psql -w -c "show synchronous_commit"
 synchronous_commit 
--------------------
 remote_apply
(1 row)
```

The same applies to a role, which is how one reporting account can be given a cheaper level than everybody else, or one account that writes money can be given an expensive one.

```console runnable
$ psql -w -c "alter role learner reset synchronous_commit"
ALTER ROLE
```

```console runnable
$ psql -w -c "show synchronous_commit"
 synchronous_commit 
--------------------
 on
(1 row)
```

```console runnable
$ psql -w -tA -c "select count(*) from pg_db_role_setting"
0
```

Both reset, and the catalog is empty again. The practical point is the order of precedence: the transaction's own setting wins, then the session's, then the role and database pair, then the role, then the database, then the configuration file. A commit that did not wait when you expected it to has six places to look, and the configuration file is the last of them.

```console runnable
$ psql -w -c "alter system reset synchronous_standby_names"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D s2 -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_ctl -D s1 -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_ctl -D p1 -m fast stop | tail -1
server stopped
```

## The same job in MySQL

MySQL calls this semisynchronous replication, and the name is the design. A source waits for one replica to acknowledge the transaction, and if no acknowledgement arrives within a timeout it stops waiting, says so in its log, and carries on asynchronously. Postgres has no such timeout. That one difference is most of what there is to compare.

Two servers of their own, so the course server on 3306 is left alone.

```console runnable
$ ls /usr/lib/mysql/plugin/ | grep semisync
semisync_master.so
semisync_replica.so
semisync_slave.so
semisync_source.so
```

Four files, because the old names are still shipped beside the new ones. semisync_source.so and semisync_replica.so are the current pair; semisync_master.so and semisync_slave.so are the same plugins under the names they had before the terminology changed, kept so that older configuration files still start, and there is no reason to name them on a new server.

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/sy/my/d1 --log-error=/home/learner/lab/sy/my/i1.err; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/sy/my/d2 --log-error=/home/learner/lab/sy/my/i2.err; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/sy/my/d1 --port=3307 --socket=/home/learner/lab/sy/my/s1.sock --mysqlx=0 --pid-file=/home/learner/lab/sy/my/d1.pid --log-error=/home/learner/lab/sy/my/d1.err --log-error-verbosity=3 --server-id=1 --log-bin=/home/learner/lab/sy/my/d1/binlog --gtid-mode=ON --enforce-gtid-consistency=ON < /dev/null > /dev/null 2>&1 &
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/sy/my/d2 --port=3308 --socket=/home/learner/lab/sy/my/s2.sock --mysqlx=0 --pid-file=/home/learner/lab/sy/my/d2.pid --log-error=/home/learner/lab/sy/my/d2.err --server-id=2 --log-bin=/home/learner/lab/sy/my/d2/binlog --relay-log=/home/learner/lab/sy/my/d2/relay --gtid-mode=ON --enforce-gtid-consistency=ON < /dev/null > /dev/null 2>&1 &
```

```console runnable
$ timeout 120 sh -c 'until mysqladmin --no-defaults -h 127.0.0.1 -P 3307 -u root ping > /dev/null 2>&1 && mysqladmin --no-defaults -h 127.0.0.1 -P 3308 -u root ping > /dev/null 2>&1; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create database shop; create table shop.orders (id int primary key, amount decimal(10,2)); insert into shop.orders values (1, 1.00), (2, 1.00); create user repl@'%' identified by 'labpass'; grant replication slave on *.* to repl@'%'"; echo "exit $?"
exit 0
```

The source has a database, two rows and a replication account. The verbosity on the source is turned up to note level deliberately, because everything semisynchronous replication has to say about itself is written at that level and the default verbosity hides all of it.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select count(*) from information_schema.plugins where plugin_name like 'rpl_semi%'"
0
```

Nothing is loaded. Semisynchronous replication is not part of the server; it is a pair of plugins, one for each side, and a server that has never loaded them has no settings for it and no status variables either.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "install plugin rpl_semi_sync_source soname 'semisync_source.so'"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "install plugin rpl_semi_sync_replica soname 'semisync_replica.so'"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select plugin_name, plugin_status, plugin_type from information_schema.plugins where plugin_name like 'rpl_semi%'"
+----------------------+---------------+-------------+
| plugin_name          | plugin_status | plugin_type |
+----------------------+---------------+-------------+
| rpl_semi_sync_source | ACTIVE        | REPLICATION |
+----------------------+---------------+-------------+
```

The source has the source half loaded and nothing else. The replica has the replica half, on the other server. Installing the wrong half on a server is an error that only shows up as nothing ever being waited for.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "show variables like 'rpl_semi_sync_source%'"
+---------------------------------------------+------------+
| Variable_name                               | Value      |
+---------------------------------------------+------------+
| rpl_semi_sync_source_enabled                | OFF        |
| rpl_semi_sync_source_timeout                | 10000      |
| rpl_semi_sync_source_trace_level            | 32         |
| rpl_semi_sync_source_wait_for_replica_count | 1          |
| rpl_semi_sync_source_wait_no_replica        | ON         |
| rpl_semi_sync_source_wait_point             | AFTER_SYNC |
+---------------------------------------------+------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "show variables like 'rpl_semi_sync_replica%'"
+-----------------------------------+-------+
| Variable_name                     | Value |
+-----------------------------------+-------+
| rpl_semi_sync_replica_enabled     | OFF   |
| rpl_semi_sync_replica_trace_level | 32    |
+-----------------------------------+-------+
```

Six settings on the source and two on the replica, and the six are worth reading one at a time. enabled is off, so loading the plugin changes nothing by itself. timeout is ten thousand milliseconds, which is the most important number on the list because it is how long a commit waits before the guarantee is abandoned. wait_for_replica_count is one, which is the quorum. wait_no_replica is on, which means wait for the timeout even when no replica is connected at all; turning it off makes the source skip the wait entirely when nobody is there. wait_point is AFTER_SYNC, which is the equivalent of choosing between on and remote_write in Postgres and is explained below. trace_level is how much the plugin says about itself.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "set global rpl_semi_sync_source_enabled = 1"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "set global rpl_semi_sync_replica_enabled = 1"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "change replication source to source_host='127.0.0.1', source_port=3307, source_user='repl', source_password='labpass', source_auto_position=1, get_source_public_key=1; start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until grep -q "Start semi-sync binlog_dump" my/d1.err; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders")" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "show global status like 'Rpl_semi_sync_source_status'"
+-----------------------------+-------+
| Variable_name               | Value |
+-----------------------------+-------+
| Rpl_semi_sync_source_status | ON    |
+-----------------------------+-------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "show global status like 'Rpl_semi_sync_source_clients'"
+------------------------------+-------+
| Variable_name                | Value |
+------------------------------+-------+
| Rpl_semi_sync_source_clients | 1     |
+------------------------------+-------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "show global status like 'Rpl_semi_sync_replica_status'"
+------------------------------+-------+
| Variable_name                | Value |
+------------------------------+-------+
| Rpl_semi_sync_replica_status | ON    |
+------------------------------+-------+
```

ON on both sides, and one client. That status variable is the whole monitoring story: it says whether the source is currently honouring the guarantee, and it is the variable that goes OFF by itself when the guarantee is dropped.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "show global status like 'Rpl_semi_sync_source%'" | awk '{print $1}'
Rpl_semi_sync_source_clients
Rpl_semi_sync_source_net_avg_wait_time
Rpl_semi_sync_source_net_wait_time
Rpl_semi_sync_source_net_waits
Rpl_semi_sync_source_no_times
Rpl_semi_sync_source_no_tx
Rpl_semi_sync_source_status
Rpl_semi_sync_source_timefunc_failures
Rpl_semi_sync_source_tx_avg_wait_time
Rpl_semi_sync_source_tx_wait_time
Rpl_semi_sync_source_tx_waits
Rpl_semi_sync_source_wait_pos_backtraverse
Rpl_semi_sync_source_wait_sessions
Rpl_semi_sync_source_yes_tx
```

Fourteen status variables, and only the first of them is a state rather than a counter. The rest count transactions and measure waits, and the two worth knowing by name are yes_tx, which counts transactions that were acknowledged, and no_tx, which counts transactions that were not.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "show global status like 'Rpl_semi_sync_source_yes_tx'" | awk '{print $2}' > y1.txt; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders values (3, 1.00)"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "show global status like 'Rpl_semi_sync_source_yes_tx'" | awk '{print $2}' > y2.txt; echo "exit $?"
exit 0
```

```console runnable
$ echo "acknowledged commits went up: $([ "$(cat y2.txt)" -gt "$(cat y1.txt)" ] && echo yes || echo no)"
acknowledged commits went up: yes
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders"
3
```

A commit, an acknowledgement, and the row on the replica. The count of acknowledged transactions went up, which is how you prove the guarantee was in force for a particular write rather than assuming it from the status variable.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select @@rpl_semi_sync_source_wait_point, @@rpl_semi_sync_source_timeout, @@rpl_semi_sync_source_wait_for_replica_count, @@rpl_semi_sync_source_wait_no_replica"
AFTER_SYNC	10000	1	1
```

Those four values are the policy in one line. AFTER_SYNC is the wait point that matters: the source writes the transaction to its binary log, flushes it, waits for the replica, and only then commits in the storage engine. The other value, AFTER_COMMIT, commits first and then waits, which means a client can see a row on the source that no replica has yet acknowledged. AFTER_SYNC is the default for the same reason on is the default in Postgres: it is the one that does not let anybody read something that might be lost.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "set global rpl_semi_sync_source_timeout = 4000"; echo "exit $?"
exit 0
```

```console runnable
$ date +%s > t0; mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders values (4, 1.00)"; date +%s > t1; echo "exit $?"
exit 0
```

```console runnable
$ echo "the commit waited for the timeout: $([ $(( $(cat t1) - $(cat t0) )) -ge 3 ] && echo yes || echo no)"
the commit waited for the timeout: yes
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "show global status like 'Rpl_semi_sync_source_status'"
+-----------------------------+-------+
| Variable_name               | Value |
+-----------------------------+-------+
| Rpl_semi_sync_source_status | OFF   |
+-----------------------------+-------+
```

The replica is gone, the commit waited, and the status variable is OFF. That is the timeout doing exactly what it is for. The commit succeeded, no error reached the client, and the only record of the guarantee having been abandoned is the status variable and a line in the log.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "show global status like 'Rpl_semi_sync_source_clients'"
+------------------------------+-------+
| Variable_name                | Value |
+------------------------------+-------+
| Rpl_semi_sync_source_clients | 1     |
+------------------------------+-------+
```

The client count is still one, which is the one misleading reading in this section. The dump thread on the source has not been cleaned up yet, so a monitoring check that looks at the number of semisynchronous clients can report a healthy pair while the status says the guarantee is off. The status variable is the one to watch.

```console runnable
$ grep -c 'Semi-sync replication enabled on the source' my/d1.err
1
```

```console runnable
$ grep -m1 'Semi-sync replication switched OFF' my/d1.err | sed -E 's/^[0-9T:.-]+Z +[0-9]+ /<timestamp> <thread> /'
<timestamp> <thread> [Note] [MY-011155] [Repl] Semi-sync replication switched OFF.
```

One line for the switch off, with its timestamp and thread masked. The log is the only place a brief loss of the guarantee is recorded, which is why the verbosity matters.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until grep -q "switched ON" my/d1.err; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 'Semi-sync replication switched ON' my/d1.err | sed -E 's/^[0-9T:.-]+Z +[0-9]+ /<timestamp> <thread> /; s/at \(binlog\.[0-9]+, [0-9]+\)/at <a position in the log>/'
<timestamp> <thread> [Note] [MY-011156] [Repl] Semi-sync replication switched ON at <a position in the log>.
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "show global status like 'Rpl_semi_sync_source_status'"
+-----------------------------+-------+
| Variable_name               | Value |
+-----------------------------+-------+
| Rpl_semi_sync_source_status | ON    |
+-----------------------------+-------+
```

Back on, by itself, at the position where the guarantee resumed. Nothing was reconfigured. A replica that comes back turns semisynchronous replication back on, which is the other half of the timeout design and the reason this is a reasonable thing to run in production.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "set global rpl_semi_sync_source_wait_for_replica_count = 2"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "set global rpl_semi_sync_source_timeout = 3000"; echo "exit $?"
exit 0
```

```console runnable
$ date +%s > t0; mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders values (5, 1.00)"; date +%s > t1; echo "exit $?"
exit 0
```

```console runnable
$ echo "the second acknowledgement never came, and the commit waited: $([ $(( $(cat t1) - $(cat t0) )) -ge 2 ] && echo yes || echo no)"
the second acknowledgement never came, and the commit waited: yes
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "show global status like 'Rpl_semi_sync_source_status'"
+-----------------------------+-------+
| Variable_name               | Value |
+-----------------------------+-------+
| Rpl_semi_sync_source_status | OFF   |
+-----------------------------+-------+
```

Asking for two acknowledgements with one replica is MySQL's version of FIRST 3 of two names, and it ends differently: the commit waits for the timeout, gives up, and goes through. Postgres would have waited for ever. Neither behaviour is obviously right, and knowing which one you have is the whole point of this comparison.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "set global rpl_semi_sync_source_wait_for_replica_count = 1"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "set global rpl_semi_sync_source_wait_no_replica = 0"; echo "exit $?"
exit 0
```

```console runnable
$ date +%s > t0; mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders values (6, 1.00)"; date +%s > t1; echo "exit $?"
exit 0
```

```console runnable
$ echo "this one waited: $([ $(( $(cat t1) - $(cat t0) )) -ge 2 ] && echo yes || echo no)"
this one waited: yes
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select count(*) from shop.orders"
6
```

With wait_no_replica turned off and no replica connected, the commit does not wait at all. That is the setting to reach for if you would rather have a source that is fast when alone than a source that pays ten seconds for every commit after a replica fails, and the cost of it is that the window where nothing is protected is also the window where nothing is slow enough to notice.

```console runnable
$ mysqladmin --no-defaults -h 127.0.0.1 -P 3308 -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ mysqladmin --no-defaults -h 127.0.0.1 -P 3307 -u root shutdown; echo "exit $?"
exit 0
```

## And in SQLite

There is no second machine, so there is nothing to make synchronous. What there is is the same dial with the network taken out of it: a setting that says how hard to insist that a commit has reached the disk before saying it is done.

```console runnable
$ cd lite; sqlite3 app.db "pragma journal_mode = wal; create table t (id integer primary key, pad text);"
wal
```

```console runnable
$ sqlite3 app.db "pragma synchronous;"
2
```

Two is the default, and the numbers are the values. Zero is off, one is normal, two is full, three is extra.

```console runnable
$ for v in off normal full extra; do printf '%s -> ' "$v"; sqlite3 app.db "pragma synchronous = $v; pragma synchronous;"; done
off -> 0
normal -> 1
full -> 2
extra -> 3
```

The pragma takes the words and reports the numbers, which is worth knowing when you read one back and find a digit. In write ahead log mode the meanings are: off does not flush at all and trusts the operating system, normal flushes the log when a checkpoint happens and not on every commit, full flushes the log on every commit, and extra adds a flush of the directory entry as well.

The important one is normal, because in write ahead log mode it is the usual recommendation and it is a real trade rather than a careless one. A commit at normal survives the application crashing, because the bytes are in the operating system's hands. It does not survive the machine losing power, because the bytes may still be in a cache.

```console runnable
$ printf '%s\n' "import sqlite3, sys, time" "c = sqlite3.connect('app.db', isolation_level=None)" "c.execute('pragma journal_mode = wal')" "c.execute('pragma synchronous = ' + sys.argv[1])" "a = time.monotonic()" "for i in range(2000):" "    c.execute(\"insert into t (pad) values ('x')\")" "b = time.monotonic()" "c.close()" "open(sys.argv[2], 'w').write(str(int((b - a) * 1000)))" > bench.py; echo "exit $?"
exit 0
```

```console runnable
$ python3 bench.py full full.ms; echo "exit $?"
exit 0
```

```console runnable
$ python3 bench.py off off.ms; echo "exit $?"
exit 0
```

```console runnable
$ echo "full is more than five times slower than off: $([ $(cat full.ms) -gt $(( $(cat off.ms) * 5 )) ] && echo yes || echo no)"
full is more than five times slower than off: yes
```

```console runnable
$ sqlite3 app.db "select count(*) from t;"
4000
```

Two thousand single row commits at full and the same at off, and full is more than five times slower on this machine. That is the same measurement the Postgres section made between local and off, and it has the same shape, because it is the same mechanism: one flush per commit against none.

```console runnable
$ printf '%s\n' "import sqlite3, os" "c = sqlite3.connect('app.db', isolation_level=None)" "c.execute('pragma journal_mode = wal')" "c.execute('pragma synchronous = off')" "for i in range(500):" "    c.execute(\"insert into t (pad) values ('gone?')\")" "open('crashed.txt', 'w').write('the process died here' + chr(10))" "os._exit(1)" > crash.py; echo "exit $?"
exit 0
```

```console runnable
$ python3 crash.py; echo "exit $?"
exit 1
```

```console runnable
$ cat crashed.txt
the process died here
```

```console runnable
$ sqlite3 app.db "select count(*) from t where pad = 'gone?';"
500
```

Five hundred rows written at off by a process that then died without closing the database, and every one of them is there. This is the point people get wrong about the setting. Off does not mean the writes are in memory in your program; they were handed to the operating system as they happened. Off means that if the machine stops, the operating system's cache goes with it.

```console runnable
$ sqlite3 app.db "pragma integrity_check;"
ok
```

```console runnable
$ stat -c '%n %s' app.db
app.db 53248
```

```console runnable
$ cd ..; echo "exit $?"
exit 0
```

The integrity check passes and the file is what it should be. Nothing is corrupt, because none of these levels risk corruption in write ahead log mode; what they risk is losing the last commits. That distinction is the same one the whole lesson rests on: synchronous_commit set to off in Postgres is not a risk to the database's structure either, only to the transactions nobody has flushed yet.

## What to remember

synchronous_commit says how far a commit has to get, and synchronous_standby_names says whose progress counts. One without the other is not synchronous replication: the level with nobody named is a local flush, and the names with the level set to local are ignored.

The five levels map onto four positions in pg_stat_replication. off waits for nothing, local for the primary's own flush, remote_write for the bytes reaching a standby's process, on for the standby's flush, remote_apply for the standby's replay.

synchronous_standby_names is read at sighup, so changing who is waited for is a reload and never a restart, and the level itself is a user setting that any session or transaction can change for itself.

sync_state is the answer to who is waited for: async means not named, sync means holding the role, potential means named and next in line, quorum means one of a group in an ANY list.

FIRST is an ordered list and ANY is a quorum. FIRST 1 of two names gives one sync and one potential, with the role moving to the potential one by itself when the first goes. ANY 1 of the same two gives two quorum rows and waits for whichever answers first.

A name that no standby answers to makes every commit wait for ever, and so does a count larger than the list, because only the syntax of the setting is checked. Reads carry on throughout, which is what makes this the hardest outage in the subject to recognise.

Cancelling a waiting commit gives a warning, not an error, and the detail line says why: the transaction has already committed locally. The guarantee is about the standby having the row, never about the client knowing whether it does.

A list with one name in it is a database that stops accepting writes when that standby stops. Two names is the smallest synchronous configuration that survives losing a standby, which is the practical reason the quorum forms exist.

MySQL does the same job with a timeout: a source that gets no acknowledgement within rpl_semi_sync_source_timeout logs that it has switched semisynchronous replication off, carries on asynchronously, and switches it back on by itself when a replica acknowledges something again.

SQLite has the same dial with no second machine in it, where full flushes on every commit and normal flushes at checkpoints, and the thing at risk in either case is the last commits rather than the file.

```quiz
id: sy-q1
question: With synchronous_commit set to on and one synchronous standby, what has happened by the time the commit returns?
options:
  - text: The standby has written the commit record and flushed it to its own disk, but may not have replayed it yet
    correct: true
    explain: on means flush on the standby, which is the third of the four positions in pg_stat_replication. The record is safe on two disks, which is the point, but a query on the standby may still not see the row, because replaying it is a separate step.
  - text: The standby has replayed the commit record, so a query on the standby can see the row
    why: That is remote_apply, which is one step further and the only level that makes a read on the standby see your own write.
  - text: The standby has received the bytes into memory
    why: That is remote_write, which is one step earlier and survives the standby's process dying but not its machine dying.
  - text: Nothing at all, because the primary never waits for a standby
    why: It waits whenever synchronous_standby_names names a standby that is connected, which is exactly what this level is for.
```

```quiz
id: sy-q2
question: You add a standby's name to synchronous_standby_names. What does the primary need in order to start using it?
options:
  - text: A reload, because the setting's context is sighup
    correct: true
    explain: The setting is read at sighup, so pg_reload_conf is enough and no session is interrupted. The level, synchronous_commit, is a user setting and can be changed inside a session.
  - text: A restart, because it changes how the log is written
    why: It changes nothing about how the log is written, only who the primary waits for, and the view says sighup.
  - text: Nothing, because the setting is read for every commit
    why: The value is read from the configuration at reload time, not parsed per commit, and a reload is what makes it take effect.
  - text: A new base backup of the standby
    why: The standby is unchanged by this setting. The only thing that changes is whether the primary waits for it.
```

```quiz
id: sy-q3
question: pg_stat_replication shows a standby with sync_state of potential. What does that mean?
options:
  - text: It is named in the list and connected, but another standby ahead of it is holding the synchronous role
    correct: true
    explain: Potential means next in line. Commits do not wait for it today, and it takes over the role by itself if the standby ahead of it disconnects.
  - text: It is synchronous but has not caught up yet
    why: A standby that is behind is still sync if it holds the role. Potential is about position in the list, not about lag.
  - text: It could be made synchronous by a restart
    why: No restart is involved. It is already a candidate, and the promotion happens on its own when the one ahead of it goes.
  - text: It is not named in synchronous_standby_names at all
    why: A standby that is not named reads as async. Potential means it is named.
```

```quiz
id: sy-q4
question: synchronous_standby_names is set to ANY 1 (standby1, standby2). What does a commit wait for?
options:
  - text: An acknowledgement from either one of the two, whichever answers first
    correct: true
    explain: ANY 1 is a quorum of one out of two, so the slower standby never holds a commit up, and both read as quorum with the same priority. It is the form to reach for when you want durability on two machines without making either one of them a single point of failure.
  - text: An acknowledgement from both of them
    why: That is ANY 2, or FIRST 2, of the same two names.
  - text: An acknowledgement from standby1, with standby2 as a fallback
    why: That is FIRST 1, which is ordered. ANY has no order, which is why both rows show priority 1.
  - text: Nothing, because ANY means asynchronous
    why: ANY is one of the two quorum forms and both of its standbys are waited on as a group.
```

```quiz
id: sy-q5
question: A commit is waiting for a synchronous standby and you cancel it. The server answers with a warning saying the transaction has already committed locally but might not have been replicated. What is the state of the row?
options:
  - text: It is committed on the primary and visible to everybody, and may or may not be on the standby
    correct: true
    explain: The wait happens after the commit record is flushed locally, so cancelling the wait does not undo anything. That is the whole reason the message is a warning and not an error, and the reason a failover right after one of these can lose a row that your application was told about.
  - text: It is rolled back, which is why the client is warned
    why: Nothing is rolled back. The local commit is already durable, and the message says so in as many words.
  - text: It is held open until a standby acknowledges it
    why: The transaction is over. Only the wait was cancelled.
  - text: It is visible on the primary but will be rolled back when a standby connects
    why: Postgres never reverses a commit after the fact. A standby that connects later simply receives the record.
```

```quiz
id: sy-q6
question: synchronous_standby_names names standby3, and no standby with that name is connected. What happens to writes?
options:
  - text: Every commit waits for ever, while reads carry on normally
    correct: true
    explain: The primary is up, it answers reads, and nothing is wrong with it except that it has been told to wait for somebody who is not there. This is the one configuration mistake in synchronous replication that takes a database down without any component having failed.
  - text: Commits fail with an error naming the missing standby
    why: There is no error. There is a wait, which is harder to diagnose than an error.
  - text: Commits go through asynchronously, because there is nothing to wait for
    why: Postgres does not make that decision for you. MySQL's semisynchronous replication does, after a timeout, which is the real difference between the two designs.
  - text: The primary refuses new connections
    why: Connections and reads are unaffected. Only committing waits.
```

```quiz
id: sy-q7
question: Two standbys are connected and synchronous_standby_names is set to FIRST 3 (standby1, standby2). What does the view show, and what happens to commits?
options:
  - text: Both standbys read as sync, and every commit waits for ever because a third acknowledgement can never arrive
    correct: true
    explain: The number is not checked against the length of the list, so the setting is accepted and the state looks healthy. It is the same outage as naming a standby that does not exist, reached by a typo in a number rather than in a name.
  - text: The setting is rejected, because three is more than the number of names
    why: Only the syntax is checked at reload. A count larger than the list is accepted.
  - text: Both read as sync and commits wait for both, which is what FIRST 2 would do
    why: It waits for three acknowledgements, and two standbys can only ever send two.
  - text: The third standby is waited for only if it ever connects
    why: That is true in the sense that nothing commits until it does, which is the problem.
```

```quiz
id: sy-q8
question: A synchronous standby has had its replay paused with pg_wal_replay_pause. Which commits on the primary wait, and which do not?
options:
  - text: A commit at remote_apply waits, and a commit at on does not
    correct: true
    explain: A paused standby still receives and flushes the log, so flush level commits are satisfied. Only apply level commits need the record replayed, which is the thing the pause stops. The same arithmetic applies to a standby that is slow at replay rather than paused.
  - text: Both wait, because the standby is not keeping up
    why: Flush and apply are separate positions. The standby is keeping up on flush.
  - text: Neither waits, because the standby is still connected
    why: Being connected is not the same as having applied. remote_apply waits for the fourth position.
  - text: Both go through, and the standby applies them when it is resumed
    why: That is true of on. A commit at remote_apply is still waiting when you resume.
```

```quiz
id: sy-q9
question: A MySQL source has semisynchronous replication enabled and its only replica is stopped. What happens to commits on the source?
options:
  - text: Each commit waits for the timeout and then the source falls back to asynchronous replication and logs that it has done so
    correct: true
    explain: The timeout is the design difference. MySQL trades the guarantee for availability after a bounded wait, and the status variable goes OFF until a replica acknowledges something again. Postgres has no such timeout and waits for ever.
  - text: Commits fail with an error until a replica connects
    why: Nothing fails. The first commit after the replica goes is slow, and the ones after it are not.
  - text: Commits wait for ever, the same as Postgres
    why: That is what the timeout exists to prevent, and the status variable going OFF is the source telling you it gave up.
  - text: The source refuses to accept writes until semisynchronous replication is turned off
    why: Writes are accepted throughout. Only the first one pays the timeout.
```

```task
id: sy-roles
title: Who is waited for
folder: /home/learner/lab/sy-roles
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sy-roles
  rm -f /home/learner/lab/sy-roles/async.txt /home/learner/lab/sy-roles/named.txt /home/learner/lab/sy-roles/quorum.txt /home/learner/lab/sy-roles/potential.txt
goal: |
  Build a primary on port 5941 with two standbys on 5942 and 5943, whose cluster names are standby1 and standby2, and record what pg_stat_replication says about them as synchronous_standby_names changes. Write four files:

  1. `async.txt` -- one line naming both standbys with their state and priority, before any of them is named
  2. `named.txt` -- the same line once synchronous_standby_names is standby1
  3. `quorum.txt` -- the same line once it is ANY 1 of the two
  4. `potential.txt` -- the same line once it is FIRST 1 with standby2 first
hints:
  - A one line answer out of a view with two rows is string_agg with an order by inside it.
  - synchronous_standby_names is read at sighup, so pg_reload_conf is enough, but the walsender takes a moment to pick up its new role. Wait for the view rather than sleeping.
  - Waiting for the view is easier on sync_priority than on sync_state, because a number needs no quoting inside a shell loop.
  - ANY gives every named standby the same priority, so a wait on priority alone cannot tell ANY 1 from FIRST 2. Wait on the state for that one.
solution: |
  cd /home/learner/lab/sy-roles
  rm -f async.txt named.txt quorum.txt potential.txt p1.log s1.log s2.log
  for d in s2 s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1 s2
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/sy-roles'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5941" start
  export PGHOST=/home/learner/lab/sy-roles PGPORT=5941 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  pg_basebackup -D s1 -C -S standby1 -R -X stream
  printf '%s\n' "port = 5942" "unix_socket_directories = '/home/learner/lab/sy-roles'" "cluster_name = 'standby1'" >> s1/postgresql.conf
  pg_basebackup -D s2 -C -S standby2 -R -X stream
  printf '%s\n' "port = 5943" "unix_socket_directories = '/home/learner/lab/sy-roles'" "cluster_name = 'standby2'" >> s2/postgresql.conf
  pg_ctl -D s1 -l s1.log start
  pg_ctl -D s2 -l s2.log start
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "2" ]; do sleep 0.5; done'
  psql -w -tA -c "select string_agg(application_name || ' ' || sync_state || ' ' || sync_priority, ', ' order by application_name) from pg_stat_replication" > async.txt
  psql -w -q -c "alter system set synchronous_standby_names = 'standby1'" > /dev/null
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "1" ]; do sleep 0.5; done'
  psql -w -tA -c "select string_agg(application_name || ' ' || sync_state || ' ' || sync_priority, ', ' order by application_name) from pg_stat_replication" > named.txt
  psql -w -q -c "alter system set synchronous_standby_names = 'ANY 1 (standby1, standby2)'" > /dev/null
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where ascii(sync_state) = 113")" = "2" ]; do sleep 0.5; done'
  psql -w -tA -c "select string_agg(application_name || ' ' || sync_state || ' ' || sync_priority, ', ' order by application_name) from pg_stat_replication" > quorum.txt
  psql -w -q -c "alter system set synchronous_standby_names = 'FIRST 1 (standby2, standby1)'" > /dev/null
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where ascii(sync_state) = 112")" = "1" ]; do sleep 0.5; done'
  psql -w -tA -c "select string_agg(application_name || ' ' || sync_state || ' ' || sync_priority, ', ' order by application_name) from pg_stat_replication" > potential.txt
  pg_ctl -D s2 -m fast stop
  pg_ctl -D s1 -m fast stop
  pg_ctl -D p1 -m fast stop
checks:
  - name: "nobody named"
    run: cd /home/learner/lab/sy-roles && test -s async.txt && cat async.txt
    expect: |
      standby1 async 0, standby2 async 0
  - name: "one named"
    run: cd /home/learner/lab/sy-roles && test -s named.txt && cat named.txt
    expect: |
      standby1 sync 1, standby2 async 0
  - name: "either of two"
    run: cd /home/learner/lab/sy-roles && test -s quorum.txt && cat quorum.txt
    expect: |
      standby1 quorum 1, standby2 quorum 1
  - name: "first of two, in order"
    run: cd /home/learner/lab/sy-roles && test -s potential.txt && cat potential.txt
    expect: |
      standby1 potential 2, standby2 sync 1
```

```task
id: sy-wait
title: A commit with nobody to answer it
folder: /home/learner/lab/sy-wait
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sy-wait
  rm -f /home/learner/lab/sy-wait/waiting.txt /home/learner/lab/sy-wait/invisible.txt /home/learner/lab/sy-wait/cancelled.txt /home/learner/lab/sy-wait/committed.txt
goal: |
  Build a primary on port 5961 with one standby on 5962, then point synchronous_standby_names at a name no standby has, and watch what a commit does. Write four files:

  1. `waiting.txt` -- one line giving the state, the wait event type and the wait event of the backend that is stuck committing
  2. `invisible.txt` -- the number of rows another session can see while that commit is waiting
  3. `cancelled.txt` -- everything the waiting client was told when you cancelled its wait, warning and detail and result
  4. `committed.txt` -- the number of rows another session can see afterwards
hints:
  - Run the insert in the background with its output going to a file, and give it stdin from /dev/null so it cannot read the rest of your script.
  - The wait event is called SyncRep. Matching it on the first letter's code and its length saves a layer of quoting inside a shell loop.
  - pg_cancel_backend takes the pid from the same view you found the wait event in.
  - A cancelled wait is a warning, not an error, so psql still prints the result line for the insert underneath it.
solution: |
  cd /home/learner/lab/sy-wait
  rm -f waiting.txt invisible.txt cancelled.txt committed.txt p1.log s1.log
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/sy-wait'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5961" start
  export PGHOST=/home/learner/lab/sy-wait PGPORT=5961 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create table t (id bigserial primary key, pad text)"
  pg_basebackup -D s1 -C -S standby1 -R -X stream
  printf '%s\n' "port = 5962" "unix_socket_directories = '/home/learner/lab/sy-wait'" "cluster_name = 'standby1'" >> s1/postgresql.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "1" ]; do sleep 0.5; done'
  psql -w -q -c "alter system set synchronous_standby_names = 'standby9'" > /dev/null
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "0" ]; do sleep 0.5; done'
  psql -w -c "insert into t (pad) values ('waited for nobody')" > waited.log 2>&1 < /dev/null &
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7")" = "1" ]; do sleep 0.5; done'
  psql -w -tA -c "select state || ' ' || wait_event_type || ' ' || wait_event from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7" > waiting.txt
  psql -w -tA -c "select count(*) from t" > invisible.txt
  psql -w -tAq -c "select pg_cancel_backend(pid) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7" > /dev/null
  timeout 60 sh -c 'until [ -s waited.log ]; do sleep 0.5; done'
  sleep 1
  cp waited.log cancelled.txt
  psql -w -tA -c "select count(*) from t" > committed.txt
  pg_ctl -D s1 -m fast stop
  pg_ctl -D p1 -m fast stop
checks:
  - name: "what the backend is waiting on"
    run: cd /home/learner/lab/sy-wait && test -s waiting.txt && cat waiting.txt
    expect: |
      active IPC SyncRep
  - name: "nothing to see yet"
    run: cd /home/learner/lab/sy-wait && test -s invisible.txt && cat invisible.txt
    expect: |
      0
  - name: "what the client was told"
    run: cd /home/learner/lab/sy-wait && test -s cancelled.txt && cat cancelled.txt
    expect: |
      WARNING:  canceling wait for synchronous replication due to user request
      DETAIL:  The transaction has already committed locally, but might not have been replicated to the standby.
      INSERT 0 1
  - name: "committed all along"
    run: cd /home/learner/lab/sy-wait && test -s committed.txt && cat committed.txt
    expect: |
      1
```

```task
id: sy-levels
title: Flush against apply
folder: /home/learner/lab/sy-levels
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sy-levels
  rm -f /home/learner/lab/sy-levels/levels.txt /home/learner/lab/sy-levels/flushed.txt /home/learner/lab/sy-levels/waiting.txt /home/learner/lab/sy-levels/applied.txt
goal: |
  Build a primary on port 5971 with one synchronous standby on 5972, pause the standby's replay, and show which of the two levels notices. Write four files:

  1. `levels.txt` -- the values synchronous_commit accepts, as the settings view lists them
  2. `flushed.txt` -- the standby's pause state, and then the result of a commit at the default level while it is paused
  3. `waiting.txt` -- one line giving the wait event type and wait event of a commit at remote_apply against the same paused standby
  4. `applied.txt` -- the number of those rows on the standby once replay is resumed
hints:
  - The accepted values are in pg_settings as enumvals, which prints as a list in braces.
  - pg_wal_replay_pause and pg_get_wal_replay_pause_state are run on the standby, which means a psql pointed at its own port.
  - A commit at the default level goes through against a paused standby, because pausing stops replay and not the flush that on waits for.
  - Run the remote_apply commit in the background so you can look at pg_stat_activity while it is still waiting, then resume replay to let it finish.
solution: |
  cd /home/learner/lab/sy-levels
  rm -f levels.txt flushed.txt waiting.txt applied.txt p1.log s1.log
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/sy-levels'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5971" start
  export PGHOST=/home/learner/lab/sy-levels PGPORT=5971 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create table t (id bigserial primary key, pad text)"
  psql -w -tA -c "select enumvals from pg_settings where name = 'synchronous_commit'" > levels.txt
  pg_basebackup -D s1 -C -S standby1 -R -X stream
  printf '%s\n' "port = 5972" "unix_socket_directories = '/home/learner/lab/sy-levels'" "cluster_name = 'standby1'" >> s1/postgresql.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "1" ]; do sleep 0.5; done'
  psql -w -q -c "alter system set synchronous_standby_names = 'standby1'" > /dev/null
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sync_priority > 0")" = "1" ]; do sleep 0.5; done'
  psql -w -p 5972 -tAq -c "select pg_wal_replay_pause()" > /dev/null
  psql -w -p 5972 -tA -c "select pg_get_wal_replay_pause_state()" > flushed.txt
  psql -w -tA -c "insert into t (pad) values ('flushed, not applied')" >> flushed.txt
  psql -w -c "set synchronous_commit = remote_apply" -c "insert into t (pad) values ('needs applying')" > applying.log 2>&1 < /dev/null &
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7")" = "1" ]; do sleep 0.5; done'
  psql -w -tA -c "select wait_event_type || ' ' || wait_event from pg_stat_activity where ascii(wait_event) = 83 and length(wait_event) = 7" > waiting.txt
  psql -w -p 5972 -tAq -c "select pg_wal_replay_resume()" > /dev/null
  timeout 60 sh -c 'until [ -s applying.log ]; do sleep 0.5; done'
  timeout 60 sh -c 'until [ "$(psql -w -p 5972 -tAq -c "select count(*) from t")" = "2" ]; do sleep 0.5; done'
  psql -w -p 5972 -tA -c "select count(*) from t" > applied.txt
  pg_ctl -D s1 -m fast stop
  pg_ctl -D p1 -m fast stop
checks:
  - name: "the five levels"
    run: cd /home/learner/lab/sy-levels && test -s levels.txt && cat levels.txt
    expect: |
      {local,remote_write,remote_apply,on,off}
  - name: "paused, and committed anyway"
    run: cd /home/learner/lab/sy-levels && test -s flushed.txt && cat flushed.txt
    expect: |
      paused
      INSERT 0 1
  - name: "apply is a different question"
    run: cd /home/learner/lab/sy-levels && test -s waiting.txt && cat waiting.txt
    expect: |
      IPC SyncRep
  - name: "both rows, once replay moved"
    run: cd /home/learner/lab/sy-levels && test -s applied.txt && cat applied.txt
    expect: |
      2
```
