---
id: replication-slots
title: "Replication slots"
summary: "Create a physical slot, watch it hold the log for a standby that is not there, and meet the cap that turns a held slot into a lost one."
minutes: 50
objectives:
  - "Create a slot that reserves nothing and a slot that reserves immediately, and read the difference in one view"
  - "Watch a slot hold the log past max_wal_size and say why the setting stops being a limit"
  - "Set a cap, read the four values of wal_status, and produce an invalidated slot on purpose"
  - "Join a slot to the standby using it, and say what a lost slot does to that standby"
  - "Say what a logical slot holds that a physical one does not, and find the same disk risk in MySQL and SQLite"
---

The previous two lessons built a standby and read from it. Both of them used a slot without saying much about what it was. This lesson is about that object on its own, because it is the one part of replication that can fill a disk.

A slot is a named marker on the primary saying do not throw away the log past this point. That is the whole of it. It is persistent, it survives a restart, it does not care whether anything is connected to it, and it will keep the log for a standby that was decommissioned three months ago just as faithfully as for one that is five seconds behind.

That faithfulness is the feature and the risk in the same sentence. Without a slot a standby that falls behind gets told its segment has already been removed, which the first lesson of this module produced on purpose. With a slot that cannot happen, and the price is that the primary's log directory grows without limit until somebody notices.

This lab is one primary on port 5901 holding two thousand orders, with max_wal_size deliberately small at 64MB so that the log directory's growth is easy to see. A standby joins it on 5902 partway through, two MySQL servers on 3307 and 3308 do the same job without slots at all, and a SQLite database at the end shows the same mechanism with every piece of software removed.

## What a slot is

Five settings matter, and only two of them are about slots.

```console runnable
$ psql -w -c "select name, setting, context from pg_settings where name in ('max_replication_slots', 'max_slot_wal_keep_size', 'max_wal_size', 'min_wal_size', 'wal_level') order by name"
          name          | setting |  context   
------------------------+---------+------------
 max_replication_slots  | 10      | postmaster
 max_slot_wal_keep_size | -1      | sighup
 max_wal_size           | 64      | sighup
 min_wal_size           | 32      | sighup
 wal_level              | replica | postmaster
(5 rows)
```

The slot count is a ceiling on how many may exist, the keep size is the cap this lesson is built around and is off by default, and the two log sizes decide how much log a cluster keeps when nothing is holding any. The log level has to be replica or above for a physical slot to be any use, and has to be logical for the slot at the end of the lesson.

A new cluster has none.

```console runnable
$ psql -w -c "select count(*) as slots_on_a_new_cluster from pg_replication_slots"
 slots_on_a_new_cluster 
------------------------
                      0
(1 row)
```

There are two ways to make a physical one, and the difference is one argument.

```console runnable
$ psql -w -c "select slot_name, lsn is null as no_position from pg_create_physical_replication_slot('idle_slot')"
 slot_name | no_position 
-----------+-------------
 idle_slot | t
(1 row)
```

```console runnable
$ psql -w -c "select slot_name, lsn is not null as has_position from pg_create_physical_replication_slot('held_slot', true)"
 slot_name | has_position 
-----------+--------------
 held_slot | t
(1 row)
```

The first reserved nothing and returned no position. The second reserved the log from where the cluster is right now and returned that position. Both are called slots and only one of them is holding anything, which is the first thing to know about them.

```console runnable
$ psql -w -c "select slot_name, slot_type, temporary, active, restart_lsn is null as holds_nothing, coalesce(wal_status, 'not reserving') as wal_status from pg_replication_slots order by slot_name"
 slot_name | slot_type | temporary | active | holds_nothing |  wal_status   
-----------+-----------+-----------+--------+---------------+---------------
 held_slot | physical  | f         | f      | f             | reserved
 idle_slot | physical  | f         | f      | t             | not reserving
(2 rows)
```

Read that row by row. Both are physical, neither is temporary, neither is active because nothing is connected, and the difference is in the last two columns. A slot that reserves nothing has no restart position and no log status at all, which the query above fills in as a phrase so the empty column does not read like a bug. The other one says reserved, which is the healthy state and means the log it needs is where it expects it.

The other columns answer what kind of thing a physical slot is not.

```console runnable
$ psql -w -c "select slot_name, plugin is null as no_plugin, database is null as cluster_wide, catalog_xmin is null as no_catalog_horizon, failover, synced from pg_replication_slots order by slot_name"
 slot_name | no_plugin | cluster_wide | no_catalog_horizon | failover | synced 
-----------+-----------+--------------+--------------------+----------+--------
 held_slot | t         | t            | t                  | f        | f
 idle_slot | t         | t            | t                  | f        | f
(2 rows)
```

No plugin, no database, no catalog horizon. A physical slot holds log for the whole cluster and knows nothing about the contents of any database in it. The last two columns belong to a standby that is itself synchronised from another one, which is not this lab.

A slot is a directory on disk.

```console runnable
$ ls -1 p1/pg_replslot
held_slot
idle_slot
```

```console runnable
$ stat -c '%n %s' p1/pg_replslot/held_slot/state
p1/pg_replslot/held_slot/state 200
```

Two hundred bytes each, holding the slot's name and its position and little else. That file is why a slot survives the server stopping.

```console runnable
$ pg_ctl -D p1 -l p1.log -m fast restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 120 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select slot_name, active, coalesce(wal_status, 'not reserving') as wal_status from pg_replication_slots order by slot_name"
 slot_name | active |  wal_status   
-----------+--------+---------------
 held_slot | f      | reserved
 idle_slot | f      | not reserving
(2 rows)
```

Both are still there, both still inactive, and the reserving one still says reserved. A connection cannot survive a restart and a slot is not a connection, which is the difference that makes slots useful and dangerous at once.

Dropping one is a function call.

```console runnable
$ psql -w -c "select pg_drop_replication_slot('idle_slot')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ psql -w -c "select count(*) as slots_now from pg_replication_slots"
 slots_now 
-----------
         1
(1 row)
```

## A slot holding the log

One slot is left, it reserves, and nothing is connected to it. That is the shape of a forgotten slot, and this section measures what it costs.

The log directory starts with one segment.

```console runnable
$ ls -1 p1/pg_wal | grep -c '^00000001'
1
```

```console runnable
$ psql -w -c "select slot_name, wal_status, safe_wal_size is null as no_cap, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16777216 as within_one_segment from pg_replication_slots"
 slot_name | wal_status | no_cap | within_one_segment 
-----------+------------+--------+--------------------
 held_slot | reserved   | t      | t
(1 row)
```

The slot is inside one segment of the current position, there is no cap on how far it may fall behind, and the status is reserved. Now write past it. Six batches of twenty thousand rows with a log switch after each, which is about a hundred megabytes of log on a cluster told to keep sixty-four.

```console runnable
$ for i in 1 2 3 4 5 6; do psql -w -q -c "insert into orders (pad) select repeat('x', 200) from generate_series(1, 20000)" > /dev/null; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "checkpoint" -c "checkpoint"
CHECKPOINT
CHECKPOINT
```

The two checkpoints matter. A checkpoint is where the server decides which segments it may recycle, so nothing about log retention changes until one runs. The lesson on [[durability-and-recovery]] has the mechanism in full.

```console runnable
$ ls -1 p1/pg_wal | grep -c '^00000001'
8
```

```console runnable
$ psql -w -c "show max_wal_size"
 max_wal_size 
--------------
 64MB
(1 row)
```

```console runnable
$ psql -w -c "select slot_name, wal_status, safe_wal_size is null as no_cap, round(pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) / 1024.0 / 1024, 0) || ' MB' as held from pg_replication_slots"
 slot_name | wal_status | no_cap |  held  
-----------+------------+--------+--------
 held_slot | extended   | t      | 100 MB
(1 row)
```

Eight segments where max_wal_size says the cluster should settle around four, and the slot is holding a hundred megabytes. The status has moved from reserved to extended, which is the word for a slot keeping log beyond what the cluster would otherwise keep. The cap column still says there is no cap, which is why nothing stopped it.

That is the sentence worth carrying out of this lesson. max_wal_size is not a limit on the log directory. It is the point at which a checkpoint starts trying to recycle, and a slot is allowed to override it indefinitely.

```console runnable
$ du -sm p1/pg_wal
129	p1/pg_wal
```

A hundred and twenty-nine megabytes of a database whose data is a few tens of megabytes, and all of it held for a standby that does not exist.

A slot that reserved nothing holds nothing, and that is still true after all this writing.

```console runnable
$ psql -w -c "select slot_name from pg_create_physical_replication_slot('idle_slot')"
 slot_name 
-----------
 idle_slot
(1 row)
```

```console runnable
$ psql -w -c "select slot_name, restart_lsn is null as holds_nothing, coalesce(wal_status, 'not reserving') as wal_status from pg_replication_slots order by slot_name"
 slot_name | holds_nothing |  wal_status   
-----------+---------------+---------------
 held_slot | f             | extended
 idle_slot | t             | not reserving
(2 rows)
```

So the view has two slots on the same cluster, one keeping a hundred megabytes and one keeping nothing, and the only difference between them is an argument passed when they were created. A slot that reserves nothing starts holding log the moment something connects to it and not before.

The last column of the monitoring query is the one that tells you a slot has been abandoned.

```console runnable
$ psql -w -c "select slot_name, active, inactive_since is not null as idle_since_recorded, coalesce(invalidation_reason, 'none') as invalidated from pg_replication_slots order by slot_name"
 slot_name | active | idle_since_recorded | invalidated 
-----------+--------+---------------------+-------------
 held_slot | f      | t                   | none
 idle_slot | f      | t                   | none
(2 rows)
```

```console runnable
$ psql -w -tAq -c "select pg_drop_replication_slot('idle_slot')" > /dev/null; echo "exit $?"
exit 0
```

inactive_since is a timestamp of when the slot last had a connection, which is the column to compare against the clock in a check. The invalidation reason is empty here and will not be empty for long.

## The cap, and a slot that is lost

max_slot_wal_keep_size is the only thing standing between a forgotten slot and a full disk. It is -1 by default, meaning no limit, and setting it is a reload rather than a restart, which the lesson on [[configuration]] covers for every setting of its kind.

```console runnable
$ printf '%s\n' "max_slot_wal_keep_size = '32MB'" >> p1/postgresql.conf; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "show max_slot_wal_keep_size")" = "32MB" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

The slot is already a hundred megabytes behind and the cap is thirty-two, so it is past the cap before the cap was ever set.

```console runnable
$ psql -w -c "select slot_name, wal_status, safe_wal_size is null as no_room_reported from pg_replication_slots"
 slot_name | wal_status | no_room_reported 
-----------+------------+------------------
 held_slot | unreserved | f
(1 row)
```

unreserved is the third of the four values, and it means the log this slot needs is still there but is no longer protected. The slot is living on borrowed time: the next checkpoint may remove what it needs. The cap column reads differently now, because once a slot is past the cap there is no safe size left to report.

The checkpoint is where the decision happens.

```console runnable
$ psql -w -c "checkpoint" -c "checkpoint"
CHECKPOINT
CHECKPOINT
```

```console runnable
$ psql -w -c "select slot_name, wal_status, invalidation_reason, restart_lsn is null as holds_nothing from pg_replication_slots"
 slot_name | wal_status | invalidation_reason | holds_nothing 
-----------+------------+---------------------+---------------
 held_slot | lost       | wal_removed         | t
(1 row)
```

lost, and a reason. The slot still exists, it still has a name, and it holds nothing at all because the log it was holding has been removed. invalidation_reason is the column that says why, and wal_removed is the only value this lesson produces.

The server says so in its log, once, in one line.

```console runnable
$ grep "invalidating obsolete replication slot" p1.log
LOG:  invalidating obsolete replication slot "held_slot"
```

Nothing else is logged. There is no warning as the slot approaches the cap and no second line when it is dropped. One line at one checkpoint is the whole of the notification, which is why a check on wal_status is worth having.

The log directory is back to what the settings asked for.

```console runnable
$ ls -1 p1/pg_wal | grep -c '^00000001'
4
```

```console runnable
$ du -sm p1/pg_wal
65	p1/pg_wal
```

Four segments and sixty-five megabytes, down from eight and a hundred and twenty-nine. The cap worked exactly as designed, and what it did was choose the disk over the slot.

```console runnable
$ psql -w -c "select slot_name, active, inactive_since is not null as idle_known, coalesce(conflicting::text, 'not applicable') as conflicting from pg_replication_slots"
 slot_name | active | idle_known |  conflicting   
-----------+--------+------------+----------------
 held_slot | f      | t          | not applicable
(1 row)
```

conflicting belongs to logical slots on a standby and is not applicable here, which the query says in words rather than leaving a blank. inactive_since is still recorded, because a lost slot is still a slot.

A lost slot is useless and has to be removed by hand.

```console runnable
$ psql -w -c "select pg_drop_replication_slot('held_slot')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ psql -w -c "select count(*) as slots_now from pg_replication_slots"
 slots_now 
-----------
         0
(1 row)
```

Put the cap back to no limit for the rest of the lesson, so the next sections start from the default.

```console runnable
$ printf '%s\n' "max_slot_wal_keep_size = -1" >> p1/postgresql.conf; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "show max_slot_wal_keep_size")" = "-1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

## A standby's own slot

Everything so far was a slot with nothing on the other end. This section puts a standby there, which is what slots are for.

The base backup program creates the slot itself when told to, and says so.

```console runnable
$ pg_basebackup -h /home/learner/lab/rs -p 5901 -U learner -D s1 -C -S standby1 -R -X stream -v 2>&1 | grep "replication slot"
pg_basebackup: created replication slot "standby1"
```

The recovery switch writes the slot's name into the copy, so the standby knows which slot to stream from without anybody editing a file.

```console runnable
$ grep primary_slot_name s1/postgresql.auto.conf
primary_slot_name = 'standby1'
```

```console runnable
$ psql -w -c "select slot_name, slot_type, active, wal_status, restart_lsn is not null as holds_wal from pg_replication_slots"
 slot_name | slot_type | active | wal_status | holds_wal 
-----------+-----------+--------+------------+-----------
 standby1  | physical  | f      | reserved   | t
(1 row)
```

The slot was created by the backup and is already reserving, because a backup that streams its log is itself a consumer of the slot. Start the standby and it becomes the consumer instead. The lesson on [[backup-and-restore]] has the base backup itself in detail.

```console runnable
$ printf '%s\n' "port = 5902" "unix_socket_directories = '/home/learner/lab/rs'" "cluster_name = 'standby1'" >> s1/postgresql.conf; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D s1 -l s1.log start > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select slot_name, active, active_pid is not null as has_a_walsender, wal_status, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16777216 as within_one_segment from pg_replication_slots"
 slot_name | active | has_a_walsender | wal_status | within_one_segment 
-----------+--------+-----------------+------------+--------------------
 standby1  | t      | t               | reserved   | t
(1 row)
```

Three columns changed. The slot is active, it has a process behind it, and it is within one segment of the current position because the standby is keeping up.

The view does not say which standby, though, and that catches people out. There is no slot name in the replication view and no application name in the slot view. The join is on the process id.

```console runnable
$ psql -w -c "select s.slot_name, r.application_name, r.state, r.sync_state from pg_replication_slots s join pg_stat_replication r on r.pid = s.active_pid"
 slot_name | application_name |   state   | sync_state 
-----------+------------------+-----------+------------
 standby1  | standby1         | streaming | async
(1 row)
```

That is the query to keep. It is the only way to answer which of these standbys is using which slot, and the only column the two views share is the one holding the walsender's process id.

An active slot cannot be dropped.

```console runnable
$ psql -w -c "select pg_drop_replication_slot('standby1')" 2>&1 | sed -E 's/PID [0-9]+/PID <the walsender>/'
ERROR:  replication slot "standby1" is active for PID <the walsender>
```

The error names the process rather than the standby, because as far as the primary is concerned a slot is held by a connection. Stopping the standby is the only way to free it, which is correct: a slot being droppable while something streams from it would be a way to break a standby by accident.

A write travels as it did in the first lesson of this module, and the slot's position follows it.

```console runnable
$ psql -w -c "insert into orders (amount, pad) values (99.99, 'after the slot')"
INSERT 0 1
```

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "select count(*) from orders")" = "$(psql -w -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16777216 from pg_replication_slots")" = "t" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select slot_name, active, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16777216 as within_one_segment from pg_replication_slots"
 slot_name | active | within_one_segment 
-----------+--------+--------------------
 standby1  | t      | t
(1 row)
```

Two waits there, because two different things have to happen. The first is the standby replaying the row, which is what a query against it can see. The second is the standby telling the primary how far it has got, which is what moves the slot. They are not the same event and the second runs on a timer of its own, so a slot can sit ten seconds behind a standby that is completely up to date, and a check written against the slot's position rather than the standby's own report has to allow for that.

Now stop the standby and leave the slot behind, which is the situation the whole lesson is about.

```console runnable
$ pg_ctl -D s1 -m fast stop > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select active from pg_replication_slots")" = "f" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select slot_name, active, active_pid is null as no_walsender, wal_status from pg_replication_slots"
 slot_name | active | no_walsender | wal_status 
-----------+--------+--------------+------------
 standby1  | f      | t            | reserved
(1 row)
```

No walsender, not active, still reserved. The slot is doing its job: the position it recorded is the one the standby last confirmed, and the primary will keep the log from there until the standby comes back.

Write five more batches while it is away.

```console runnable
$ for i in 1 2 3 4 5; do psql -w -q -c "insert into orders (pad) select repeat('x', 200) from generate_series(1, 20000)" > /dev/null; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "checkpoint" -c "checkpoint"
CHECKPOINT
CHECKPOINT
```

```console runnable
$ ls -1 p1/pg_wal | grep -c '^00000001' | awk '{ if ($1 > 4) print "more segments than max_wal_size asks for"; else print "at the size max_wal_size asks for" }'
more segments than max_wal_size asks for
```

```console runnable
$ psql -w -c "select slot_name, wal_status, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) > 67108864 as beyond_max_wal_size from pg_replication_slots"
 slot_name | wal_status | beyond_max_wal_size 
-----------+------------+---------------------
 standby1  | extended   | t
(1 row)
```

More segments than the setting asks for, and more than max_wal_size held, for a server that is switched off. Both readings are comparisons rather than figures on purpose, because the exact numbers move between runs: they depend on where the standby's last report left the slot before it stopped, which is the ten second timer from a moment ago. The state is the thing that matters and the state is unambiguous. This is what fills disks, and the only thing that distinguishes it from the healthy case is how long it lasts.

Bring the standby back.

```console runnable
$ pg_ctl -D s1 -l s1.log start > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 180 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "select count(*) from orders")" = "$(psql -w -tAq -c "select count(*) from orders")" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select slot_name, active, wal_status, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16777216 as within_one_segment from pg_replication_slots"
 slot_name | active | wal_status | within_one_segment 
-----------+--------+------------+--------------------
 standby1  | t      | reserved   | t
(1 row)
```

It caught up out of the slot with no complaint and no base backup, which is what the slot bought. Compare that with the first lesson of this module, where the standby without a slot came back to a segment that had already been removed and needed an archive to recover.

```console runnable
$ psql -w -c "checkpoint" -c "checkpoint"
CHECKPOINT
CHECKPOINT
```

```console runnable
$ ls -1 p1/pg_wal | grep -c '^00000001'
4
```

The segment count falls back once the slot is current again, because the next checkpoint is free to recycle what nobody is keeping.

## The cap meeting a real standby

The cap and the standby have been shown separately. Putting them together is the decision an administrator actually makes, and it is worth seeing the consequence once rather than reading about it.

```console runnable
$ pg_ctl -D s1 -m fast stop > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select active from pg_replication_slots")" = "f" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ printf '%s\n' "max_slot_wal_keep_size = '32MB'" >> p1/postgresql.conf; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "show max_slot_wal_keep_size")" = "32MB" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select slot_name, wal_status, safe_wal_size > 0 as room_left from pg_replication_slots"
 slot_name | wal_status | room_left 
-----------+------------+-----------
 standby1  | reserved   | t
(1 row)
```

The standby is down, the cap is thirty-two megabytes, and the slot still has room. Write past it.

```console runnable
$ for i in 1 2 3 4 5; do psql -w -q -c "insert into orders (pad) select repeat('x', 200) from generate_series(1, 20000)" > /dev/null; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select slot_name, wal_status, safe_wal_size is null as no_room_reported from pg_replication_slots"
 slot_name | wal_status | no_room_reported 
-----------+------------+------------------
 standby1  | lost       | t
(1 row)
```

Lost already, and nothing in this lesson asked for a checkpoint. That is the difference between this section and the one before it. There the writing happened before the cap was set, so no checkpoint had run under the new value and the slot sat at unreserved waiting for one. Here the cap was in place while the log was being written, so the ordinary checkpoints a busy server runs by itself did the invalidating, which is how it happens in production.

```console runnable
$ psql -w -c "checkpoint" -c "checkpoint"
CHECKPOINT
CHECKPOINT
```

```console runnable
$ psql -w -c "select slot_name, wal_status, invalidation_reason, restart_lsn is null as holds_nothing from pg_replication_slots"
 slot_name | wal_status | invalidation_reason | holds_nothing 
-----------+------------+---------------------+---------------
 standby1  | lost       | wal_removed         | t
(1 row)
```

```console runnable
$ grep -c "invalidating obsolete replication slot" p1.log
2
```

Two lines in the log now, one for each slot this cluster has lost, and both of them identical except for the name. Nothing about the cap knows or cares that a standby was using this one.

Now start that standby.

```console runnable
$ rm -f s1.log; pg_ctl -D s1 -l s1.log start > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 120 sh -c 'until grep -q "can no longer access replication slot" s1.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -m1 "can no longer access replication slot" s1.log
FATAL:  could not start WAL streaming: ERROR:  can no longer access replication slot "standby1"
```

That is the message, and it is a different one from the lesson on streaming replication. A standby whose segment was recycled is told the segment has already been removed. A standby whose slot was invalidated is told it can no longer access the slot, which is a clearer sentence about a worse situation: the slot is still there, it still has the right name, and it is of no use to anybody.

The standby stays up.

```console runnable
$ psql -w -p 5902 -c "select count(*) as rows_on_the_standby from orders"
 rows_on_the_standby 
---------------------
              222001
(1 row)
```

```console runnable
$ psql -w -c "select count(*) as rows_on_the_primary from orders"
 rows_on_the_primary 
---------------------
              322001
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select count(*) as receivers from pg_stat_wal_receiver"
 receivers 
-----------
         0
(1 row)
```

```console runnable
$ psql -w -c "select count(*) as standbys_connected from pg_stat_replication"
 standbys_connected 
--------------------
                  0
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_is_in_recovery() as still_a_standby"
 still_a_standby 
-----------------
 t
(1 row)
```

Up, in recovery, serving rows that are five batches old, with no receiver and no connection to the primary, and no error anywhere a client can see. A query against it answers. The answer is simply wrong by a hundred thousand rows, and will stay wrong for ever.

There is no way back from here that does not involve a new base backup. Dropping and recreating the slot gives the standby a slot to stream from, but the log it needs to bridge the gap is gone, so the standby would be told its segment has already been removed instead. That is the trade in full: the cap protects the primary's disk by sacrificing the standby, and a standby sacrificed this way has to be rebuilt.

```console runnable
$ pg_ctl -D s1 -m fast stop > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select pg_drop_replication_slot('standby1')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ rm -rf s1; echo "exit $?"
exit 0
```

Which leaves the question of what the cap should be. The honest answer is that it should be larger than the most log your primary can write in the longest outage you are willing to survive without rebuilding, and that a cluster with a cap and a monitoring check on wal_status is in a better position than one with neither, because the first one loses a standby and the second one loses the primary.

## Temporary slots, and the limit on how many

A slot can be tied to the session that made it, which is the one form of slot that cannot be forgotten.

```console runnable
$ psql -w -c "select slot_name, lsn is not null as has_position from pg_create_physical_replication_slot('session_slot', true, true)"
  slot_name   | has_position 
--------------+--------------
 session_slot | t
(1 row)
```

```console runnable
$ psql -w -c "select count(*) as temporary_slots_now from pg_replication_slots where temporary"
 temporary_slots_now 
---------------------
                   0
(1 row)
```

The slot was created and the next command found no temporary slots at all, because the session that created it was the psql that ran that one statement and it ended when the statement did. That is not a bug in the demonstration, it is the whole behaviour: a temporary slot lives exactly as long as its connection and is removed when the connection goes, cleanly or otherwise.

This is what a base backup uses when no slot is named. It needs the log kept for the length of the copy and not a second longer, so it makes a temporary slot, holds it for the duration, and leaves nothing behind. It is also what a tool should use for a one-off read of the log, and it is the wrong choice for a standby, because a standby that disconnects for thirty seconds would come back to find its slot gone.

There is a ceiling on how many slots may exist at once.

```console runnable
$ psql -w -c "show max_replication_slots"
 max_replication_slots 
-----------------------
 10
(1 row)
```

```console runnable
$ for i in 1 2 3 4 5 6 7 8 9 10 11; do psql -w -tAq -c "select pg_create_physical_replication_slot('s$i')" > /dev/null 2>> slots.err; done; echo "exit $?"
exit 1
```

```console runnable
$ cat slots.err
ERROR:  all replication slots are in use
HINT:  Free one or increase "max_replication_slots".
```

```console runnable
$ psql -w -c "select count(*) as slots_now from pg_replication_slots"
 slots_now 
-----------
        10
(1 row)
```

Ten created, the eleventh refused, and the hint names the setting. The number is a postmaster setting, so raising it is a restart, and the slots themselves take almost nothing except the log they hold, which is the part that is not free.

```console runnable
$ for i in 1 2 3 4 5 6 7 8 9 10; do psql -w -tAq -c "select pg_drop_replication_slot('s$i')" > /dev/null; done; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select count(*) as slots_now from pg_replication_slots"
 slots_now 
-----------
         0
(1 row)
```

A loop of drops is the honest way to clean up after this, and it is worth noticing that nothing in the server would ever have done it for you.

## Logical slots, in one page

Everything so far has been a physical slot, which holds log for a server. A logical slot holds log for a program, and it is a different enough object to be worth meeting here even though decoding itself belongs in a later lesson.

The first difference is that it needs a different log level.

```console runnable
$ psql -w -c "show wal_level"
 wal_level 
-----------
 replica
(1 row)
```

```console runnable
$ psql -w -c "select slot_name from pg_create_logical_replication_slot('changes', 'test_decoding')"
ERROR:  logical decoding requires "wal_level" >= "logical"
```

replica is enough to describe every page change, which is all a standby needs. A logical slot needs to know which row changed in which table, and that information is only written when the level is logical. Changing it is a restart.

```console runnable
$ printf '%s\n' "wal_level = logical" >> p1/postgresql.conf; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D p1 -l p1.log -m fast restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 120 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "show wal_level"
 wal_level 
-----------
 logical
(1 row)
```

```console runnable
$ psql -w -c "select slot_name from pg_create_logical_replication_slot('changes', 'test_decoding')"
 slot_name 
-----------
 changes
(1 row)
```

A plugin name is required, because a logical slot does not produce log records, it produces whatever its output plugin decides to produce. test_decoding is the one that ships with the server for exactly this purpose: it prints the changes as text.

Make a physical slot alongside it for comparison, then write two rows.

```console runnable
$ psql -w -c "select slot_name from pg_create_physical_replication_slot('plain_slot', true)"
 slot_name  
------------
 plain_slot
(1 row)
```

```console runnable
$ psql -w -c "insert into orders (amount, pad) values (12.50, 'one'), (7.25, 'two')"
INSERT 0 2
```

```console runnable
$ psql -w -c "select count(*) as change_rows from pg_logical_slot_peek_changes('changes', null, null)"
 change_rows 
-------------
           4
(1 row)
```

Four rows for two inserts, because the transaction's beginning and end are changes too. The transaction identifier in the first and last line is different every time, so it is replaced here rather than quoted.

The slot's own row is where the differences are.

```console runnable
$ psql -w -tAq -c "select data from pg_logical_slot_peek_changes('changes', null, null)" | sed -E 's/^(BEGIN|COMMIT) [0-9]+$/\1 <a transaction id>/'
BEGIN <a transaction id>
table public.orders: INSERT: id[bigint]:322002 amount[numeric]:12.50 pad[text]:'one'
table public.orders: INSERT: id[bigint]:322003 amount[numeric]:7.25 pad[text]:'two'
COMMIT <a transaction id>
```

```console runnable
$ psql -w -x -c "select slot_name, plugin, slot_type, database, temporary, active, catalog_xmin is not null as holds_catalog_horizon, confirmed_flush_lsn is not null as has_flush, wal_status from pg_replication_slots where slot_name = 'changes'"
-[ RECORD 1 ]---------+--------------
slot_name             | changes
plugin                | test_decoding
slot_type             | logical
database              | shop
temporary             | f
active                | f
holds_catalog_horizon | t
has_flush             | t
wal_status            | reserved
```

A plugin, a database rather than the whole cluster, and a catalog horizon. That last column is the cost of a logical slot and the reason they need watching more closely than physical ones: the slot is holding back the removal of old versions of catalog rows, because a decoder reading an old change needs the table definition as it was when the change happened. The lesson on [[mvcc-and-vacuum]] has what a held horizon does to a vacuum.

The database column is the other thing to notice. A logical slot belongs to one database and can only ever decode changes in that one. A physical slot has no database because it holds log for everything.

Reading changes out of the slot is what advances it.

```console runnable
$ psql -w -c "select slot_name, slot_type, coalesce(database, 'the whole cluster') as scope, coalesce(plugin, 'none') as plugin, catalog_xmin is null as no_catalog_horizon from pg_replication_slots order by slot_name"
 slot_name  | slot_type |       scope       |    plugin     | no_catalog_horizon 
------------+-----------+-------------------+---------------+--------------------
 changes    | logical   | shop              | test_decoding | f
 plain_slot | physical  | the whole cluster | none          | t
(2 rows)
```

```console runnable
$ psql -w -c "select count(*) as change_rows from pg_logical_slot_get_changes('changes', null, null)"
 change_rows 
-------------
           4
(1 row)
```

The peek left the changes where they were and the get consumed them, which is the difference between the two functions and the difference between a monitoring query and a consumer. A program that peeks forever is a program whose slot never advances.

```console runnable
$ psql -w -c "select count(*) as change_rows_left from pg_logical_slot_peek_changes('changes', null, null)"
 change_rows_left 
------------------
                0
(1 row)
```

```console runnable
$ psql -w -c "select slot_name from pg_replication_slots where slot_name = 'changes' and confirmed_flush_lsn is not null"
 slot_name 
-----------
 changes
(1 row)
```

```console runnable
$ psql -w -c "select pg_drop_replication_slot('changes')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ psql -w -c "select pg_drop_replication_slot('plain_slot')"
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ psql -w -c "select count(*) as slots_now from pg_replication_slots"
 slots_now 
-----------
         0
(1 row)
```

## The same job in MySQL

MySQL has no slots. That is the whole of the difference, and it changes the failure mode rather than removing it, so this section is worth reading even by somebody who will never run MySQL.

Two servers of its own on 3307 and 3308, so the course server is left alone.

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/rs/my/d1 --user=learner > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/rs/my/d2 --user=learner > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/rs/my/d1 --port=3307 --socket=/home/learner/lab/rs/my/s1.sock --mysqlx=0 --pid-file=/home/learner/lab/rs/my/d1.pid --log-error=/home/learner/lab/rs/my/d1.err --server-id=1 --log-bin=/home/learner/lab/rs/my/d1/binlog --max-binlog-size=4096 --gtid-mode=ON --enforce-gtid-consistency=ON > /dev/null 2>&1 < /dev/null & echo "started"
started
```

```console runnable
$ timeout 180 sh -c 'until ss -ltn | grep -q ":3307"; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/rs/my/d2 --port=3308 --socket=/home/learner/lab/rs/my/s2.sock --mysqlx=0 --pid-file=/home/learner/lab/rs/my/d2.pid --log-error=/home/learner/lab/rs/my/d2.err --server-id=2 --log-bin=/home/learner/lab/rs/my/d2/binlog --relay-log=/home/learner/lab/rs/my/d2/relay --gtid-mode=ON --enforce-gtid-consistency=ON > /dev/null 2>&1 < /dev/null & echo "started"
started
```

```console runnable
$ timeout 180 sh -c 'until ss -ltn | grep -q ":3308"; do sleep 1; done'; echo "exit $?"
exit 0
```

The binary log is on, it expires after a number of seconds, and each file is capped at a size. The expiry is the only retention rule there is, and it is a clock. Nothing in it knows whether a replica needs the file it is about to delete.

The size here is four kilobytes, which is absurdly small and is set that way so the lesson can produce a lot of files quickly.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select @@log_bin as binary_log_on, @@binlog_expire_logs_seconds as expire_seconds, @@max_binlog_size as max_size"
+---------------+----------------+----------+
| binary_log_on | expire_seconds | max_size |
+---------------+----------------+----------+
|             1 |        2592000 |     4096 |
+---------------+----------------+----------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create user repl@'%' identified by 'labpass'; grant replication slave on *.* to repl@'%'"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create database shop; create table shop.orders (id int primary key, amount decimal(10,2)); insert into shop.orders values (1, 10.00), (2, 20.00)"; echo "exit $?"
exit 0
```

One file to start with. Make a replication user and a database and point the second server at the first.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "show binary logs" | awk '{print $1}' | tr '\n' ' '; echo
binlog.000001 
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "change replication source to source_host='127.0.0.1', source_port=3307, source_user='repl', source_password='labpass', source_auto_position=1, get_source_public_key=1; start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 180 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" 2>/dev/null)" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select count(*) as rows_on_the_replica from shop.orders"
+---------------------+
| rows_on_the_replica |
+---------------------+
|                   2 |
+---------------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select count(*) as dump_threads from information_schema.processlist where command like 'Binlog Dump%'"
+--------------+
| dump_threads |
+--------------+
|            1 |
+--------------+
```

The replica has the rows. Now look for the slot.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica"; echo "exit $?"
exit 0
```

There is one thread, and a thread is all there is. Stop the replica and the record of it disappears entirely.

```console runnable
$ timeout 120 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select count(*) from information_schema.processlist where command like '"'"'Binlog Dump%'"'"'")" = "0" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select count(*) as dump_threads from information_schema.processlist where command like 'Binlog Dump%'"
+--------------+
| dump_threads |
+--------------+
|            0 |
+--------------+
```

```console runnable
$ for i in 1 2 3 4 5 6; do mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders values ($((i + 10)), 1.00); flush binary logs"; done; echo "exit $?"
exit 0
```

Zero. The source has no memory of the replica at all: no name, no position, no record that it ever connected. Compare that with the Postgres slot, which was still sitting in the view with the exact position the standby had confirmed, holding the log at that point, with a timestamp saying when it was last seen.

So write past it and see what the source does.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "show binary logs" | awk '{print $1}' | tr '\n' ' '; echo
binlog.000001 binlog.000002 binlog.000003 binlog.000004 binlog.000005 binlog.000006 binlog.000007 
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "purge binary logs to 'binlog.000005'"; echo "exit $?"
exit 0
```

Seven files. Nothing is holding any of them, and the retention rule is thirty days, so the source would keep all seven. A real installation with a real expiry would delete the older ones on its own schedule, and this is the quick way to do the same thing by hand.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "show binary logs" | awk '{print $1}' | tr '\n' ' '; echo
binlog.000005 binlog.000006 binlog.000007 
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select @@gtid_purged" | sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<the source uuid>/g'
<the source uuid>:1-9
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "start replica"; echo "exit $?"
exit 0
```

Three files left and a purged set recorded. The purged set is the nearest thing MySQL has to the information a slot carries, and it points the other way: it is the list of transactions the source has thrown away, rather than the position something still needs.

Start the replica.

```console runnable
$ timeout 180 sh -c 'until mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -q 13114; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:|Last_IO_Errno"
           Replica_IO_Running: No
          Replica_SQL_Running: Yes
                Last_IO_Errno: 13114
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep "Last_IO_Error:" | sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<the source uuid>/g'
                Last_IO_Error: Got fatal error 1236 from source when reading data from binary log: 'Cannot replicate because the source purged required binary logs. Replicate the missing transactions from elsewhere, or provision a new replica from backup. Consider increasing the source's binary log expiration period. The GTID set sent by the replica is '<the source uuid>:1-5', and the missing transactions are '<the source uuid>:6-9''
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select count(*) as rows_on_the_replica from shop.orders"
+---------------------+
| rows_on_the_replica |
+---------------------+
|                   2 |
+---------------------+
```

The receiving thread is stopped, the applying thread is fine, and the error says the source purged required binary logs and names the transactions that are missing. The last sentence of it is the advice: provision a new replica from backup, or increase the expiration period. That is the same conclusion the Postgres standby reached after its slot was invalidated, arrived at from the opposite direction.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select count(*) as rows_on_the_source from shop.orders"
+--------------------+
| rows_on_the_source |
+--------------------+
|                  8 |
+--------------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -t -e "select @@binlog_expire_logs_seconds / 86400 as expire_days"
+-------------+
| expire_days |
+-------------+
|     30.0000 |
+-------------+
```

Two rows against eight, and no way to close the gap except a fresh copy.

The two designs are a straight trade. Postgres defaults to keeping the log for ever and makes you set a cap. MySQL defaults to a cap of thirty days and makes you notice that a replica is behind. Postgres fills a disk if nobody is watching, MySQL breaks a replica if nobody is watching, and both of them are fine if somebody is.

## And in SQLite

SQLite has no standby to keep log for, which makes it the clearest place to see what a slot really is: something that needs the old data, and therefore stops the cleanup.

```console runnable
$ cd /home/learner/lab/rs/lite; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 app.db "pragma journal_mode = wal; create table t (id integer primary key, pad text); insert into t (pad) select 'x' from generate_series(1, 100);"
wal
```

```console runnable
$ sqlite3 app.db "pragma wal_autocheckpoint;"
1000
```

A thousand pages is the point at which a writer checkpoints the log by itself. That number is the nearest thing SQLite has to max_wal_size, and the rest of this section is about what happens to it when a reader is in the way.

Open a reader that holds a transaction for the length of the demonstration.

```console runnable
$ ( printf 'begin;\nselect count(*) from t;\n'; sleep 50; printf 'select count(*) from t;\n' ) | sqlite3 app.db > reader.log 2>&1 & echo "a reader is open"
a reader is open
```

```console runnable
$ timeout 60 sh -c 'until [ -s reader.log ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%n %s' app.db app.db-wal
app.db 8192
app.db-wal 0
```

An empty log and a one page database. Now write twenty thousand rows with the automatic checkpoint turned off.

```console runnable
$ sqlite3 app.db "pragma wal_autocheckpoint = 0; insert into t (pad) select 'y' from generate_series(1, 20000);"; echo "exit $?"
0
exit 0
```

The zero on the first line is the pragma answering with the value it was just set to. The setting is per connection, so it has to be in the same invocation as the insert or it does not apply to it.

```console runnable
$ stat -c '%n %s' app.db app.db-wal
app.db 8192
app.db-wal 197792
```

Forty-eight pages of log beside a database that has not grown at all, because not one of those pages has been copied into it. The reader is holding a snapshot from before the write, so every page the writer added is a page the reader must not see.

Ask for a checkpoint explicitly.

```console runnable
$ sqlite3 app.db "pragma wal_checkpoint(truncate);"
1|48|0
```

```console runnable
$ sqlite3 app.db "pragma wal_checkpoint(passive);"
0|48|0
```

The truncating form reports busy and copies nothing. The passive form reports that it is not busy and copies nothing, which is the more interesting answer: it did run, it looked at forty-eight pages, and it was allowed to copy none of them.

Now turn the automatic checkpoint up to its most aggressive setting and write again.

```console runnable
$ sqlite3 app.db "pragma wal_autocheckpoint = 1; insert into t (pad) select 'z' from generate_series(1, 20000);"; echo "exit $?"
1
exit 0
```

```console runnable
$ stat -c '%n %s' app.db app.db-wal
app.db 8192
app.db-wal 412032
```

The log is larger still. A checkpoint after every single page is no help whatever, because the thing stopping the copy is not how often it is attempted. This is the same fact as max_slot_wal_keep_size not making a slot release anything: a cap on the log is not a mechanism for shrinking it while something still needs it.

```console runnable
$ sqlite3 app.db "select count(*) as rows_a_new_reader_sees from t"
40100
```

A new reader sees all forty thousand one hundred rows, because a new reader starts from the end of the log rather than the beginning. The old reader's snapshot is the only thing keeping those pages, and it is keeping them for one connection.

```console runnable
$ timeout 120 sh -c 'until [ "$(wc -l < reader.log)" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ cat reader.log
100
100
```

The reader saw the same count twice, fifty seconds apart, while two writers added forty thousand rows it will never see. Its own transaction began before any of them.

```console runnable
$ ls -1 app.db*
app.db
```

```console runnable
$ stat -c '%n %s' app.db
app.db 397312
```

```console runnable
$ sqlite3 app.db "pragma wal_checkpoint(passive);"
0|0|0
```

```console runnable
$ sqlite3 app.db "select count(*) from t"
40100
```

The log file is gone and the database holds every row. Nothing was lost, nothing was corrupted, and the only thing that ever stood between the pages and the database was a connection with an open transaction.

That is a slot with the server taken away. A reader in SQLite, a standby in Postgres, and a consumer of a logical slot are all the same thing from the log's point of view: something that still needs what you were about to delete.

## What to remember

A replication slot is a named position on the primary saying do not remove the log past here, it is stored on disk and survives restarts, and it does its job whether or not anything is connected to it.

There are two ways to create a physical slot and the difference is whether it reserves the log immediately or waits until something connects; a slot that has reserved nothing has no restart position and no log status at all.

max_wal_size is not a limit on the size of the log directory. It is the point at which a checkpoint tries to recycle, and a slot is allowed to hold the log past it without limit, which is how a forgotten slot fills a disk.

wal_status has four values in order of increasing trouble: reserved is healthy, extended means the slot is keeping log beyond what the cluster would otherwise keep, unreserved means it is past the cap and living on borrowed time, and lost means the log is gone and the slot is useless.

max_slot_wal_keep_size is the cap and it is off by default; when a slot passes it, the next checkpoint invalidates the slot, sets invalidation_reason to wal_removed, and writes exactly one line to the server log.

A standby whose slot was invalidated is told it can no longer access the slot, stays up, keeps answering queries with rows that are now permanently out of date, and can only be fixed with a new base backup.

To find out which standby is using which slot you join the slot's active_pid to the replication view's pid, because neither view holds the other's name.

A temporary slot lives as long as the connection that created it, which makes it right for a base backup or a one-off read of the log and wrong for a standby.

A logical slot needs wal_level set to logical, belongs to one database, names an output plugin, and additionally holds back the vacuuming of catalog rows through catalog_xmin, which is a cost a physical slot does not have.

MySQL has no slots at all: the source keeps a thread while a replica is connected and forgets it completely when it disconnects, so retention is a clock and a replica that falls too far behind is told the source purged required binary logs and has to be rebuilt.

The two designs trade the same risk in opposite directions, so the check worth writing is the same in both: on Postgres watch wal_status and inactive_since, on MySQL watch how far behind each replica is against how long the log is kept.

```quiz
id: rs-q1
question: A cluster has a physical replication slot called reporting that has never had a standby connected to it. Nothing streams from it and nothing ever will. What is it doing?
options:
  - text: If it reserved the log when it was created it is holding every segment from that moment onward, and the primary will never remove any of them
    correct: true
    explain: A slot does not need a connection to do its job. That is exactly what makes a forgotten slot dangerous, because it is state on disk, it survives restarts, and it will hold the log until the disk is full or somebody drops it.
  - text: Nothing, because a slot only holds the log while a standby is connected to it
    why: The connection is what advances a slot. Its absence is what makes it stop advancing, which is the opposite of harmless.
  - text: Nothing, because a slot with no connection is removed automatically after a timeout
    why: There is no such timeout for an ordinary slot. Only a temporary slot goes away on its own, and it goes when its session ends rather than after a delay.
  - text: It is holding the log but only up to max_wal_size, after which the primary recycles anyway
    why: That is the behaviour when there is no slot. A slot overrides max_wal_size, which is the whole reason it can fill a disk.
```

```quiz
id: rs-q2
question: Two slots are created one after the other, the second with an extra argument of true. A view of them shows one with no restart position and no log status at all, and one that says reserved. What is the difference?
options:
  - text: The second reserved the log immediately, and the first will not reserve anything until something connects to it
    correct: true
    explain: pg_create_physical_replication_slot takes an immediately_reserve argument. Without it the slot exists as a name and starts holding log when a consumer arrives, which is why its restart position and its log status are both empty.
  - text: The second is a logical slot and the first is physical
    why: A logical slot is made by a different function and needs a plugin name. Both of these are physical.
  - text: The second is temporary and the first is persistent
    why: Temporary is the third argument, not the second, and a temporary slot would show true in the temporary column.
  - text: The first one failed to be created and the row is a leftover
    why: It was created and the function returned its name. A slot that holds nothing is a normal state, not a failure.
```

```quiz
id: rs-q3
question: max_wal_size is 64MB. A slot with no standby has been left behind, a hundred megabytes of log has been written, and two checkpoints have run. The log directory holds eight segments. Why did the setting not cap it?
options:
  - text: max_wal_size is the point at which a checkpoint tries to recycle, not a limit on the directory, and a slot is allowed to hold the log past it without limit
    correct: true
    explain: The setting is a target for how much log the cluster keeps when nothing is holding any. A slot overrides it, which is why wal_status moved to extended, a word that means the slot is keeping log beyond what the cluster would otherwise keep.
  - text: Two checkpoints is not enough and the directory would shrink after a third
    why: A checkpoint cannot recycle a segment a slot still needs, so a hundred checkpoints would make no difference.
  - text: The setting only applies when archiving is turned on
    why: It applies regardless of archiving. What overrode it here is the slot.
  - text: The setting was changed but not reloaded, so the running server is still using the default
    why: The query read the running value, which is the value in effect.
```

```quiz
id: rs-q4
question: wal_status on a slot reads unreserved. What does that mean, and what should you do about it?
options:
  - text: The log the slot needs is still present but is past the cap and no longer protected, so the next checkpoint may remove it
    correct: true
    explain: The four values in order of increasing trouble are reserved, extended, unreserved and lost. unreserved is the only one that is a warning rather than a statement, and it is the moment to reconnect the standby or raise the cap.
  - text: The slot has been dropped and this row is what is left of it
    why: A dropped slot has no row at all. This slot still exists and still has a position.
  - text: The log the slot needs has already been removed and the slot is useless
    why: That is lost, which is the value after this one. unreserved still has its log.
  - text: The slot was created without reserving the log immediately and has not been connected to yet
    why: Such a slot has no log status at all, not this one.
```

```quiz
id: rs-q5
question: max_slot_wal_keep_size is left at its default on a busy primary with one slot for a standby that has been switched off for a week. What happens?
options:
  - text: Nothing stops the log growing, because the default is -1, which means no limit at all
    correct: true
    explain: The default is to keep the log for ever rather than to break a standby, so the growth continues until the filesystem fills, at which point the primary itself cannot write. Setting the cap is the decision to lose the standby instead.
  - text: The slot is invalidated once the log passes max_wal_size
    why: max_wal_size is a recycling target, and a slot overrides it. Only max_slot_wal_keep_size can invalidate a slot.
  - text: The slot is invalidated after a week, because there is a default retention of seven days
    why: There is no time based retention for a slot anywhere in Postgres. The only cap is a size.
  - text: The primary logs a warning every checkpoint until somebody acts
    why: There is no warning as a slot grows. The single line in the log comes when the slot is invalidated, which under the default never happens.
```

```quiz
id: rs-q6
question: Three standbys stream from a primary and three slots are in use. Which query tells you which standby is using which slot?
options:
  - text: A join of pg_replication_slots to pg_stat_replication on the slot's active_pid against the view's pid
    correct: true
    explain: The slot view has no application name and the replication view has no slot name, so the walsender's process id is the only column the two share. It is worth keeping that join in a file.
  - text: A select of slot_name and application_name from pg_stat_replication
    why: There is no slot_name column in pg_stat_replication, which is exactly why the join is needed.
  - text: A select of application_name from pg_replication_slots
    why: There is no application name in the slot view either. The slot does not record who is using it beyond the process id.
  - text: A read of each standby's postgresql.auto.conf from the primary
    why: That file says which slot each standby was told to use, but it lives on the standby and says nothing about which of them is connected now.
```

```quiz
id: rs-q7
question: A standby was down for an hour, its slot passed max_slot_wal_keep_size and was invalidated, and the standby has now been started again. What is its state?
options:
  - text: Up, in recovery, answering queries with rows that are an hour old, logging that it can no longer access the slot, and recoverable only from a new base backup
    correct: true
    explain: That is the trade the cap makes in full. The server is running and its answers are wrong, there is no error any client sees, and the log it would need to close the gap no longer exists, so recreating the slot would not help.
  - text: Refusing to start, because a standby whose slot is gone cannot enter recovery
    why: It starts normally. Recovery of the log it already has is unaffected by the state of a slot on another server.
  - text: Caught up, because invalidating a slot does not remove any log
    why: Invalidating a slot is what allows the log to be removed, and the removal is why the standby cannot catch up.
  - text: Promoted automatically, because a standby that cannot reach its primary promotes itself
    why: Nothing in Postgres promotes a standby on its own. Promotion is always an explicit act.
```

```quiz
id: rs-q8
question: What is a temporary slot for?
options:
  - text: Work that needs the log kept for exactly as long as one connection lasts, such as a base backup streaming its own log
    correct: true
    explain: A temporary slot is removed when its session ends, cleanly or otherwise, which makes it impossible to forget. That also makes it wrong for a standby, which must survive a disconnection without losing its place.
  - text: A standby that will only be used for a few days
    why: A few days is many disconnections. The slot would be gone after the first one, and the standby would be told its segment had been removed.
  - text: Reducing the disk a slot uses, because a temporary slot holds less log
    why: While it exists it holds log exactly as a persistent one does. What is temporary is the slot, not the retention.
  - text: Slots created by a superuser, since ordinary roles may only create persistent ones
    why: Temporary has nothing to do with who created it. It is the third argument to the creation function.
```

```quiz
id: rs-q9
question: A MySQL replica is stopped for a week while the source rotates and expires its binary logs. It is started again and the receiving thread fails with error 13114. Why can MySQL not do what a Postgres slot does?
options:
  - text: Because there is nothing to do it with. The source keeps a thread while a replica is connected and forgets it completely when it disconnects, so retention is a clock and nothing records what a replica still needs
    correct: true
    explain: A query of the source while the replica is stopped finds no dump thread and no record of the replica at all. The expiry is the only retention rule there is, so the replica has to be provisioned again from a backup, which is what the error text says.
  - text: Because the replica forgot its position while it was stopped
    why: The replica knows exactly which transactions it has. The error even quotes them. It is the source that no longer has the log.
  - text: Because binary logs can only be read by a replica that is already connected
    why: A replica reconnecting and continuing is the normal case. It failed because the files it needed were deleted.
  - text: Because the replica needed a slot created on it rather than on the source
    why: There are no slots on either side in MySQL. The nearest equivalent information is the purged transaction set, and it records what has been thrown away rather than what is needed.
```

```task
id: rs-hold
title: "Leave a slot behind and then cap it"
folder: /home/learner/lab/rs-hold
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-hold
  rm -f /home/learner/lab/rs-hold/held.txt /home/learner/lab/rs-hold/grown.txt /home/learner/lab/rs-hold/capped.txt /home/learner/lab/rs-hold/recycled.txt
goal: |
  Build a primary on port 5951 with max_wal_size at 32MB, create a slot that reserves the log immediately and connect nothing to it, write past the setting, then cap the slot and watch it be invalidated. Leave four files behind.

  1. `held.txt` -- one line giving the slot name, its log status, and whether it is holding any log
  2. `grown.txt` -- the slot's log status after the writes, and one line saying whether the directory holds more segments than max_wal_size asks for
  3. `capped.txt` -- one line giving the log status, the invalidation reason, and whether the slot still holds any log
  4. `recycled.txt` -- one line saying whether the directory holds fewer segments than it did before the slot was invalidated
hints:
  - "initdb -D p1, append min_wal_size, max_wal_size and unix_socket_directories to p1/postgresql.conf, start with pg_ctl -D p1 -l p1.log -o '-p 5951' start, then export PGHOST, PGPORT and PGDATABASE."
  - "pg_create_physical_replication_slot takes a second argument of true to reserve the log at once. Without it the slot holds nothing and none of this lesson happens."
  - "Count segments with ls -1 p1/pg_wal piped through grep -c for the timeline prefix, and save the count in a shell variable so the last file can compare against it."
  - "max_slot_wal_keep_size is a reload, but the invalidation itself happens at a checkpoint, so run one after the reload has taken effect."
solution: |
  cd /home/learner/lab/rs-hold
  rm -f held.txt grown.txt capped.txt recycled.txt p1.log
  if [ -f p1/postmaster.pid ]; then pg_ctl -D p1 -m immediate stop; fi
  rm -rf p1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/rs-hold'" "min_wal_size = 32MB" "max_wal_size = 32MB" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5951" start
  export PGHOST=/home/learner/lab/rs-hold PGPORT=5951 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create table t (id bigserial primary key, pad text)"
  psql -w -tAq -c "select pg_create_physical_replication_slot('keeper', true)" > /dev/null
  psql -w -tA -c "select slot_name || ' ' || wal_status || ' holding ' || (restart_lsn is not null)::text from pg_replication_slots" > held.txt
  for i in 1 2 3 4; do psql -w -q -c "insert into t (pad) select repeat('x', 200) from generate_series(1, 20000)" > /dev/null; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done
  psql -w -c "checkpoint" > /dev/null
  psql -w -c "checkpoint" > /dev/null
  BEFORE=$(ls -1 p1/pg_wal | grep -c '^00000001')
  psql -w -tA -c "select wal_status from pg_replication_slots" > grown.txt
  if [ "$BEFORE" -gt 2 ]; then echo "segments beyond max_wal_size yes" >> grown.txt; else echo "segments beyond max_wal_size no" >> grown.txt; fi
  printf '%s\n' "max_slot_wal_keep_size = '16MB'" >> p1/postgresql.conf
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "show max_slot_wal_keep_size")" = "16MB" ]; do sleep 0.5; done'
  psql -w -c "checkpoint" > /dev/null
  psql -w -c "checkpoint" > /dev/null
  psql -w -tA -c "select wal_status || ' ' || invalidation_reason || ' holding ' || (restart_lsn is not null)::text from pg_replication_slots" > capped.txt
  AFTER=$(ls -1 p1/pg_wal | grep -c '^00000001')
  if [ "$AFTER" -lt "$BEFORE" ]; then echo "fewer segments than before yes" > recycled.txt; else echo "fewer segments than before no" > recycled.txt; fi
  pg_ctl -D p1 -m fast stop
checks:
  - name: "a slot holding the log"
    run: cd /home/learner/lab/rs-hold && test -s held.txt && cat held.txt
    expect: |
      keeper reserved holding true
  - name: "past the setting it overrides"
    run: cd /home/learner/lab/rs-hold && test -s grown.txt && cat grown.txt
    expect: |
      extended
      segments beyond max_wal_size yes
  - name: "capped, and lost"
    run: cd /home/learner/lab/rs-hold && test -s capped.txt && cat capped.txt
    expect: |
      lost wal_removed holding false
  - name: "and the log comes back"
    run: cd /home/learner/lab/rs-hold && test -s recycled.txt && cat recycled.txt
    expect: |
      fewer segments than before yes
```

```task
id: rs-standby
title: "Join a slot to the standby using it"
folder: /home/learner/lab/rs-standby
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-standby
  rm -f /home/learner/lab/rs-standby/joined.txt /home/learner/lab/rs-standby/refused.txt /home/learner/lab/rs-standby/frozen.txt /home/learner/lab/rs-standby/back.txt
goal: |
  Build a primary on port 5961 and a standby on 5962 whose slot the base backup creates, name the pair in one query, try to drop the slot while it is in use, then stop the standby, write past a segment, and bring it back. Leave four files behind.

  1. `joined.txt` -- one line giving the slot name, the standby's application name, and the state, from a join of the two views
  2. `refused.txt` -- the error from dropping the slot while the standby is streaming, with the process id replaced
  3. `frozen.txt` -- one line giving whether the slot is active, its log status, and whether it is holding more than one segment, while the standby is down
  4. `back.txt` -- the same three facts once the standby has caught up again
hints:
  - "pg_basebackup -D s1 -C -S standby1 -R creates the slot and writes its name into the copy, so nothing has to be edited by hand."
  - "The two views share only the walsender's process id. Join pg_replication_slots.active_pid to pg_stat_replication.pid."
  - "The drop refusal names the process rather than the standby, so pipe it through sed to replace the number before writing the file."
  - "A segment is 16777216 bytes. Compare pg_wal_lsn_diff of the current position against the slot's restart position with that number."
solution: |
  cd /home/learner/lab/rs-standby
  rm -f joined.txt refused.txt frozen.txt back.txt p1.log s1.log
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/rs-standby'" "min_wal_size = 32MB" "max_wal_size = 64MB" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5961" start
  export PGHOST=/home/learner/lab/rs-standby PGPORT=5961 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create table t (id bigserial primary key, pad text)"
  pg_basebackup -D s1 -C -S standby1 -R -X stream
  printf '%s\n' "port = 5962" "unix_socket_directories = '/home/learner/lab/rs-standby'" "cluster_name = 'standby1'" >> s1/postgresql.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication")" = "1" ]; do sleep 0.5; done'
  psql -w -tA -c "select s.slot_name || ' ' || r.application_name || ' ' || r.state from pg_replication_slots s join pg_stat_replication r on r.pid = s.active_pid" > joined.txt
  psql -w -c "select pg_drop_replication_slot('standby1')" 2>&1 | sed -E 's/PID [0-9]+/PID <the walsender>/' > refused.txt
  pg_ctl -D s1 -m fast stop
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select active from pg_replication_slots")" = "f" ]; do sleep 0.5; done'
  for i in 1 2 3 4 5 6; do psql -w -q -c "insert into t (pad) select repeat('x', 200) from generate_series(1, 20000)" > /dev/null; psql -w -tAq -c "select pg_switch_wal()" > /dev/null; done
  psql -w -c "checkpoint" > /dev/null
  psql -w -tA -c "select active::text || ' ' || wal_status || ' beyond one segment ' || (pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) > 16777216)::text from pg_replication_slots" > frozen.txt
  pg_ctl -D s1 -l s1.log start
  timeout 120 sh -c 'until [ "$(psql -w -p 5962 -tAq -c "select count(*) from t")" = "$(psql -w -tAq -c "select count(*) from t")" ]; do sleep 0.5; done'
  psql -w -tA -c "select active::text || ' ' || wal_status || ' within one segment ' || (pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) < 16777216)::text from pg_replication_slots" > back.txt
  pg_ctl -D s1 -m fast stop
  pg_ctl -D p1 -m fast stop
checks:
  - name: "which standby uses which slot"
    run: cd /home/learner/lab/rs-standby && test -s joined.txt && cat joined.txt
    expect: |
      standby1 standby1 streaming
  - name: "an active slot refuses to go"
    run: cd /home/learner/lab/rs-standby && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  replication slot "standby1" is active for PID <the walsender>
  - name: "the position, frozen"
    run: cd /home/learner/lab/rs-standby && test -s frozen.txt && cat frozen.txt
    expect: |
      false extended beyond one segment true
  - name: "caught up out of the slot"
    run: cd /home/learner/lab/rs-standby && test -s back.txt && cat back.txt
    expect: |
      true reserved within one segment true
```

```task
id: rs-logical
title: "A logical slot and what it holds"
folder: /home/learner/lab/rs-logical
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rs-logical
  rm -f /home/learner/lab/rs-logical/refused.txt /home/learner/lab/rs-logical/made.txt /home/learner/lab/rs-logical/changes.txt /home/learner/lab/rs-logical/consumed.txt
goal: |
  Build a cluster on port 5971 with a database called shop, try to create a logical slot before the log level allows it, then raise the level and read two inserts back out of the slot. Leave four files behind.

  1. `refused.txt` -- the error from creating a logical slot while wal_level is replica
  2. `made.txt` -- one line giving the plugin, the slot type, the database and whether a catalog horizon is held
  3. `changes.txt` -- the four decoded lines for two inserts, with the transaction identifier replaced
  4. `consumed.txt` -- one line saying how many changes are left after they have been read with the consuming function
hints:
  - "Put port = 5971 in postgresql.conf rather than passing it to pg_ctl, because the cluster has to be restarted once and a restart is easier if the port lives in the file."
  - "pg_create_logical_replication_slot takes a plugin name. test_decoding ships with the server and prints the changes as text."
  - "pg_logical_slot_peek_changes leaves the changes in place and pg_logical_slot_get_changes consumes them. The last file needs one of each, in that order."
  - "The transaction identifier differs every run, so pipe the decoded lines through sed and replace the number on the BEGIN and COMMIT lines."
solution: |
  cd /home/learner/lab/rs-logical
  rm -f refused.txt made.txt changes.txt consumed.txt p1.log
  if [ -f p1/postmaster.pid ]; then pg_ctl -D p1 -m immediate stop; fi
  rm -rf p1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "unix_socket_directories = '/home/learner/lab/rs-logical'" "port = 5971" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log start
  export PGHOST=/home/learner/lab/rs-logical PGPORT=5971 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  createdb shop
  export PGDATABASE=shop
  psql -w -q -c "create table orders (id bigserial primary key, amount numeric(10,2))"
  psql -w -c "select slot_name from pg_create_logical_replication_slot('changes', 'test_decoding')" 2>&1 | head -1 > refused.txt
  printf '%s\n' "wal_level = logical" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -m fast restart
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -tAq -c "select pg_create_logical_replication_slot('changes', 'test_decoding')" > /dev/null
  psql -w -tA -c "select plugin || ' ' || slot_type || ' ' || database || ' catalog horizon ' || (catalog_xmin is not null)::text from pg_replication_slots where slot_name = 'changes'" > made.txt
  psql -w -q -c "insert into orders (amount) values (12.50), (7.25)"
  psql -w -tAq -c "select data from pg_logical_slot_peek_changes('changes', null, null)" | sed -E 's/^(BEGIN|COMMIT) [0-9]+$/\1 <a transaction id>/' > changes.txt
  psql -w -tAq -c "select count(*) from pg_logical_slot_get_changes('changes', null, null)" > /dev/null
  psql -w -tA -c "select count(*)::text || ' changes left' from pg_logical_slot_peek_changes('changes', null, null)" > consumed.txt
  pg_ctl -D p1 -m fast stop
checks:
  - name: "refused at the wrong log level"
    run: cd /home/learner/lab/rs-logical && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  logical decoding requires "wal_level" >= "logical"
  - name: "what a logical slot holds"
    run: cd /home/learner/lab/rs-logical && test -s made.txt && cat made.txt
    expect: |
      test_decoding logical shop catalog horizon true
  - name: "two inserts, decoded"
    run: cd /home/learner/lab/rs-logical && test -s changes.txt && cat changes.txt
    expect: |
      BEGIN <a transaction id>
      table public.orders: INSERT: id[bigint]:1 amount[numeric]:12.50
      table public.orders: INSERT: id[bigint]:2 amount[numeric]:7.25
      COMMIT <a transaction id>
  - name: "read once, and gone"
    run: cd /home/learner/lab/rs-logical && test -s consumed.txt && cat consumed.txt
    expect: |
      0 changes left
```
