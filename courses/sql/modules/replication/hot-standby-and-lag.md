---
id: hot-standby-and-lag
title: "Hot standby and lag"
summary: "Read from a standby, measure how far behind it is in bytes and in time, and meet the three ways a long read there is cancelled."
minutes: 50
objectives:
  - "Say what a hot standby will answer and what it will not, and read a plan on one"
  - "Measure lag four ways and say which of them is honest when the primary is idle or replay is paused"
  - "Delay a standby on purpose and read the difference between received and replayed"
  - "Produce a snapshot conflict and a lock conflict, and read the four ways out of each"
  - "Turn on feedback and say what it costs the primary, and find the same lag in MySQL"
---

The previous lesson built a standby and proved a write arrived on it. This one uses it. A standby that answers queries is the cheapest second server a database has, and the whole of the difficulty is that its answers are a moment old and its reads are interruptible by the replay it cannot stop.

Three numbers run through the lesson. How far behind the standby is in bytes, how far behind it is in time, and how long a read on it may hold up replay. The first two are measurements, the third is a setting, and most of the arguments people have about standbys are really about the third one.

This lab is a primary on port 5901 with twenty thousand orders and an index on their amounts. Two standbys run beside it on 5902 and 5903, built the way the previous lesson built one, and a pair of MySQL servers on 3307 and 3308 do the same job at the end under different names for every part of it.

## What a hot standby answers

Six settings decide how a standby behaves as a server rather than as a copy, and they are worth reading in one place before any of them is changed.

```console runnable
$ psql -w -c "select name, setting, unit, context from pg_settings where name in ('hot_standby', 'hot_standby_feedback', 'max_standby_streaming_delay', 'max_standby_archive_delay', 'recovery_min_apply_delay', 'wal_receiver_status_interval') order by name"
             name             | setting | unit |  context   
------------------------------+---------+------+------------
 hot_standby                  | on      |      | postmaster
 hot_standby_feedback         | off     |      | sighup
 max_standby_archive_delay    | 30000   | ms   | sighup
 max_standby_streaming_delay  | 30000   | ms   | sighup
 recovery_min_apply_delay     | 0       | ms   | sighup
 wal_receiver_status_interval | 10      | s    | sighup
(6 rows)
```

Hot standby is the one that decides whether queries are answered at all, and it is read at startup on the standby, which is why its context is postmaster. The other five are all reloadable, which is the practical point of this lesson: everything you will tune about a standby's reads can be changed without restarting it.

The feedback setting is off, which is the default and the subject of a section of its own further down. The two delays are thirty seconds each, which is how long replay will wait for a query that is in its way before cancelling it, one of them for log that arrived over a connection and the other for log that came out of an archive. The apply delay is zero, which means replay as fast as the log arrives. The status interval is how often the standby tells the primary where it has got to, and it is the reason a lag reading can be ten seconds stale while being perfectly correct.

Build the standby the previous lesson's way, with a slot of its own and a name.

```console runnable
$ pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R
```

```console runnable
$ printf '%s\n' "port = 5902" "unix_socket_directories = '/home/learner/lab/hl'" "cluster_name = 'standby1'" >> s1/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D s1 -l s1.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "20000" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

The name in the third line is not decoration. A primary with two standbys and no names has two rows in its view and no way to tell which is which, so every standby in this lesson gets a cluster name that becomes its application name on the primary.

The two servers now disagree about one thing only.

```console runnable
$ psql -w -c "select pg_is_in_recovery() as in_recovery, current_setting('port') as port"
 in_recovery | port 
-------------+------
 f           | 5901
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_is_in_recovery() as in_recovery, current_setting('port') as port"
 in_recovery | port 
-------------+------
 t           | 5902
(1 row)
```

Recovery is the whole difference. The standby is in recovery and will stay there until somebody promotes it, and every refusal in the previous lesson comes from that one boolean.

What it will answer is everything that reads.

```console runnable
$ psql -w -p 5902 -d shop -c "select count(*), round(sum(amount), 2) as total, min(placed) as oldest from orders"
 count |   total    |   oldest   
-------+------------+------------
 20000 | 1089320.00 | 2026-01-01
(1 row)
```

The rows are the primary's rows, the sum is the primary's sum, and the date is the primary's date. A read on a standby is not an approximation of the primary's answer, it is the primary's answer as of a moment in the past.

The planner is the same planner.

```console runnable
$ psql -w -p 5902 -d shop -c "explain (costs off) select count(*) from orders where amount between 11 and 13"
                                     QUERY PLAN                                      
-------------------------------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on orders
         Recheck Cond: ((amount >= '11'::numeric) AND (amount <= '13'::numeric))
         ->  Bitmap Index Scan on orders_amount_idx
               Index Cond: ((amount >= '11'::numeric) AND (amount <= '13'::numeric))
(5 rows)
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select count(*) from orders where amount between 11 and 13"
669
```

The plan is the plan the primary would produce, because the statistics are the primary's statistics, copied page for page with everything else. There is no separate analyze on a standby and no way to run one; the planner there reads the same rows of pg_statistic described in [[explain-and-the-planner]], which arrived in the log like any other write.

What it will not do is remember that it read anything.

```console runnable
$ psql -w -p 5902 -d shop -c "select 'the standby has used the index: ' || (idx_scan > 0) as reading from pg_stat_user_tables where relname = 'orders'"
               reading                
--------------------------------------
 the standby has used the index: true
(1 row)
```

```console runnable
$ psql -w -d shop -c "select 'index scans recorded on the primary: ' || idx_scan as reading from pg_stat_user_tables where relname = 'orders'"
                reading                 
----------------------------------------
 index scans recorded on the primary: 0
(1 row)
```

The standby's own statistics counters are its own. It recorded the index scan it just performed, and the primary recorded nothing, because statistics are not replicated and never have been. That cuts both ways and both ways matter. A read that only happens on the standby is invisible in the primary's view of how its indexes are used, which is how an index gets dropped for being unused while a reporting standby reads it all day. And a standby's counters start at zero every time it is rebuilt, so the usual advice in [[monitoring]] about unused indexes has to be run on every server that answers queries, not on the primary alone.

## Four ways to measure lag

The primary's view of the standby holds two kinds of column, and confusing them is the most common mistake in this whole area.

```console runnable
$ psql -w -c "select application_name, state, sent_lsn = replay_lsn as all_replayed, pg_wal_lsn_diff(sent_lsn, replay_lsn) as bytes_behind from pg_stat_replication"
 application_name |   state   | all_replayed | bytes_behind 
------------------+-----------+--------------+--------------
 standby1         | streaming | t            |            0
(1 row)
```

Those are positions. Four of them in the full view, of which two are shown here, and the difference between any two of them is a number of bytes. Bytes are exact. If the difference between what has been sent and what has been replayed is zero then the standby has replayed everything the primary has sent it, and no interpretation is required.

Beside them are three intervals.

```console runnable
$ psql -w -c "select write_lag is not null as has_write_lag, flush_lag is not null as has_flush_lag, replay_lag < interval '1 second' as replay_under_a_second from pg_stat_replication"
 has_write_lag | has_flush_lag | replay_under_a_second 
---------------+---------------+-----------------------
 t             | t             | t
(1 row)
```

Those are times, and they are measured rather than computed. The primary sends a timestamp along with the log, the standby reports back when it wrote it and flushed it and replayed it, and the difference is the interval. The interval says how long this standby took to deal with the log it has been given, which is a statement about the standby's speed and not about how out of date it is.

The standby has two functions of its own that answer the same question from the other side.

```console runnable
$ psql -w -p 5902 -c "select pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() as received_equals_replayed, pg_last_xact_replay_timestamp() is not null as last_transaction_is_known"
 received_equals_replayed | last_transaction_is_known 
--------------------------+---------------------------
 t                        | f
(1 row)
```

The second one is null, and that is not a fault. The timestamp of the last replayed transaction is null on a standby that has not yet replayed a transaction. This standby has replayed the base backup and everything after it, but nothing after it was a commit, so there is no commit timestamp to report. Any monitoring check that subtracts that function from the clock has to survive a null, and a surprising number of them do not.

Write something, and it appears.

```console runnable
$ psql -w -q -d shop -c "insert into orders (amount) values (1)"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "20001" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -c "select pg_last_xact_replay_timestamp() is not null as last_transaction_is_known, now() - pg_last_xact_replay_timestamp() < interval '5 seconds' as replayed_just_now"
 last_transaction_is_known | replayed_just_now 
---------------------------+-------------------
 t                         | t
(1 row)
```

Now the timestamp is known and the clock is within five seconds of it, which is the reading everybody wants: how old is the newest transaction this standby has applied. It is the most useful single number about a standby and it has one trap in it, which is worth producing on purpose rather than meeting at four in the morning.

```console runnable
$ sleep 5
```

```console runnable
$ psql -w -p 5902 -c "select now() - pg_last_xact_replay_timestamp() > interval '4 seconds' as looks_four_seconds_behind, pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn() as actually_caught_up"
 looks_four_seconds_behind | actually_caught_up 
---------------------------+--------------------
 t                         | t
(1 row)
```

Nothing happened in those five seconds. Nothing at all; no transaction was committed on the primary and no log was sent. The timestamp of the last replayed transaction is therefore five seconds old, and the subtraction says the standby is four seconds behind. It is not. The second column is the honest answer: everything received has been replayed, and there is nothing outstanding.

That is the single most common false alarm in replication monitoring. On a quiet database, the age of the last replayed commit grows at one second per second, because it is the age of the last commit and not the lag of the standby. The bytes agree with the clock only while the primary is busy.

```console runnable
$ psql -w -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) as bytes_behind, replay_lag < interval '1 second' as replay_under_a_second from pg_stat_replication"
 bytes_behind | replay_under_a_second 
--------------+-----------------------
            0 | t
(1 row)
```

Zero bytes behind, and the interval under a second. The rule that follows from this is short enough to keep: alert on bytes, report time to humans. A check that pages somebody when the replay position falls behind the sent position by more than a few megabytes is a check that never fires on an idle Sunday, and a dashboard that shows the age of the last replayed transaction is the number an application owner understands.

One more write, and the age is fresh again.

```console runnable
$ psql -w -q -d shop -c "insert into orders (amount) values (2)"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "20002" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -c "select now() - pg_last_xact_replay_timestamp() < interval '5 seconds' as fresh_again"
 fresh_again 
-------------
 t
(1 row)
```

## Replay paused

A standby can be told to stop applying the log while going on receiving it, which separates the two halves of its job cleanly enough to see them.

```console runnable
$ psql -w -p 5902 -tAq -c "select pg_wal_replay_pause()"
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "select pg_get_wal_replay_pause_state()")" = "paused" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -c "select pg_is_wal_replay_paused() as paused, pg_get_wal_replay_pause_state() as state"
 paused | state  
--------+--------
 t      | paused
(1 row)
```

The state has three values and the function that returns a boolean only distinguishes two of them. The third is requested, which is what you see between asking for a pause and replay reaching a point where it can stop. A pause takes effect at a record boundary, so a standby in the middle of a long transaction's replay reports requested until it gets there. A monitoring check that reads the boolean will tell you a pause is not in effect while it is being arranged.

Now write on the primary while the standby is not applying.

```console runnable
$ psql -w -q -d shop -c "insert into orders (amount) select 20 + (g % 10) from generate_series(1, 500) g"
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal()" > /dev/null
```

```console runnable
$ psql -w -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0 as behind_now, flush_lsn = sent_lsn as received_everything_sent from pg_stat_replication"
 behind_now | received_everything_sent 
------------+--------------------------
 t          | t
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_last_wal_receive_lsn() > pg_last_wal_replay_lsn() as received_more_than_replayed"
 received_more_than_replayed 
-----------------------------
 t
(1 row)
```

The standby has the log. It received every byte the primary sent and flushed it to its own disk, and it has not applied any of it. That is the state a delayed standby lives in permanently, and it is the state a standby with a slow disk falls into briefly, and it is worth knowing that received and replayed are two different positions precisely because this is possible.

The two servers now hold different numbers of rows.

```console runnable
$ psql -w -d shop -tAq -c "select count(*) from orders"
20502
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select count(*) from orders"
20002
```

Five hundred rows apart, with all five hundred of them sitting in the standby's own log directory waiting to be replayed. Nothing has been lost and nothing will be; a resume applies them in order.

Here is where the interval columns stop being useful.

```console runnable
$ sleep 3
```

```console runnable
$ psql -w -c "select replay_lag > interval '2 seconds' as the_interval_shows_it, pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0 as the_bytes_show_it from pg_stat_replication"
 the_interval_shows_it | the_bytes_show_it 
-----------------------+-------------------
 f                     | t
(1 row)
```

The interval says replay is not behind, and the bytes say it is five hundred rows behind. The bytes are right. The interval is computed from the standby's reports, and a standby that is not replaying has nothing new to report about replay, so the last interval it sent stands, which was under a second and was true when it was sent. This is the second false reading in this lesson and it points the other way from the first one: an idle primary makes the time look bad when it is fine, and a paused standby makes the time look fine when it is not. Both are answered by the same rule, which is that the byte difference between two positions is the only measurement that cannot be stale.

Resume, and the five hundred rows arrive.

```console runnable
$ psql -w -p 5902 -tAq -c "select pg_wal_replay_resume()"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "$(psql -w -d shop -tAq -c "select count(*) from orders")" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select count(*) from orders"
20502
```

```console runnable
$ psql -w -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) as bytes_behind, replay_lag < interval '1 second' as replay_under_a_second from pg_stat_replication"
 bytes_behind | replay_under_a_second 
--------------+-----------------------
            0 | f
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_get_wal_replay_pause_state() as state"
   state    
------------
 not paused
(1 row)
```

Not paused, nothing outstanding, and both servers hold the same rows again. A pause is a tool for exactly one thing, which is holding a standby still while you look at something on it, and the two reasons to know it exists are that it is how a delayed standby is built by hand and that a standby someone paused and forgot is a disk filling up with a slot holding every segment since.

## A standby that is behind on purpose

The last section paused replay by hand. One setting does the same thing on a timer, and it is the reason to care about the difference between received and replayed.

```console runnable
$ pg_basebackup -U repl -D s2 -X stream -C -S standby2 -R
```

```console runnable
$ printf '%s\n' "port = 5903" "unix_socket_directories = '/home/learner/lab/hl'" "cluster_name = 'standby2'" "recovery_min_apply_delay = '20s'" >> s2/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D s2 -l s2.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until psql -w -p 5903 -c "select 1" > /dev/null 2>&1; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5903 -c "show recovery_min_apply_delay"
 recovery_min_apply_delay 
--------------------------
 20s
(1 row)
```

Twenty seconds. The standby will receive the log as fast as the primary sends it, and apply each commit only once twenty seconds have passed since that commit was made on the primary. The delay is measured from the commit's own timestamp, not from when the log arrived, so a standby that was down for an hour catches up to twenty seconds behind and then stays there.

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -p 5903 -d shop -tAq -c "select count(*) from orders")" = "20502" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

Why anybody does this is worth stating plainly, because it looks like deliberately breaking a standby. A delayed standby is protection against a mistake rather than against a failure. A table dropped on the primary at ten past two is still there on this standby until half past, and the standby can be paused inside that window, which turns a twenty minute delay into as long as you need to copy the table back. It is the cheapest insurance there is against the one kind of damage backups are slow at recovering from, and the price is a server that is twenty seconds useless for reads.

Write a row and watch where it goes. The two waits are what make the next three blocks worth reading rather than a coin toss: the first waits until exactly one of the two standbys has replayed everything it was sent, and the second until the delayed one has the record on its own disk.

```console runnable
$ psql -w -q -d shop -c "insert into orders (amount) values (99)"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select count(*) from pg_stat_replication where sent_lsn = replay_lsn")" = "1" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5903 -tAq -c "select pg_last_wal_receive_lsn() > pg_last_wal_replay_lsn()")" = "t" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0 as behind from pg_stat_replication order by application_name"
 application_name | behind 
------------------+--------
 standby1         | f
 standby2         | t
(2 rows)
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select count(*) from orders"
20503
```

```console runnable
$ psql -w -p 5903 -d shop -tAq -c "select count(*) from orders"
20502
```

```console runnable
$ psql -w -p 5903 -c "select pg_last_wal_receive_lsn() > pg_last_wal_replay_lsn() as has_it_but_has_not_applied_it"
 has_it_but_has_not_applied_it 
-------------------------------
 t
(1 row)
```

One standby has it, the other has the log that contains it and has not applied it. That is what a delayed standby looks like from the primary, which is permanently behind, by design, with nothing wrong, and what it looks like from its own side, which is a receive position ahead of a replay position.

The interval columns are no better here than they were for the pause.

```console runnable
$ sleep 5
```

```console runnable
$ psql -w -c "select application_name, replay_lag > interval '4 seconds' as the_interval_shows_it, pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0 as the_bytes_show_it from pg_stat_replication order by application_name"
 application_name | the_interval_shows_it | the_bytes_show_it 
------------------+-----------------------+-------------------
 standby1         | f                     | f
 standby2         | f                     | t
(2 rows)
```

Both standbys report a replay interval under four seconds, and one of them is twenty seconds behind by design. The reason is the one from the previous section: a standby that is deliberately not applying a record has nothing new to say about replay, so the last interval it reported stands. The byte difference is the only column that tells these two standbys apart, which is the third time in this lesson that it has been the only honest measurement available.

The row arrives when the clock says it may.

```console runnable
$ P1=$(date +%s)
```

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -p 5903 -d shop -tAq -c "select count(*) from orders")" = "20503" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ P2=$(date +%s)
```

```console runnable
$ if [ $((P2 - P1)) -ge 10 ] && [ $((P2 - P1)) -le 60 ]; then echo "the row appeared between ten and sixty seconds after it was written"; else echo "the wait was outside the window"; fi
the row appeared between ten and sixty seconds after it was written
```

```console runnable
$ psql -w -p 5903 -d shop -c "select amount from orders order by id desc limit 1"
 amount 
--------
  99.00
(1 row)
```

```console runnable
$ psql -w -p 5903 -c "select pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn()) = 0 as nothing_outstanding_now"
 nothing_outstanding_now 
-------------------------
 t
(1 row)
```

The wait is the delay, less whatever time had already passed while the earlier blocks ran. Nothing is outstanding afterwards, because a delayed standby does catch up completely, just twenty seconds late.

That standby has served its purpose, so stop it and tidy up its slot, which otherwise keeps the primary's log forever.

```console runnable
$ pg_ctl -D s2 -m fast stop | tail -1
server stopped
```

```console runnable
$ psql -w -tAq -c "select pg_drop_replication_slot('standby2')"
```

```console runnable
$ psql -w -c "select slot_name, active from pg_replication_slots"
 slot_name | active 
-----------+--------
 standby1  | t
(1 row)
```

## Why a read on a standby gets cancelled

Everything so far has been measurement. This section is the part of hot standby that surprises people, and it comes from one fact: replay cannot wait forever, and a query can be in its way.

The primary removes a row version once no transaction needs it, as described in [[mvcc-and-vacuum]]. That decision is made on the primary, using the primary's transactions, and it arrives on the standby as a log record that says this page now looks like this. A query running on the standby that still needed one of those row versions cannot be given it, because it is gone. There is no way to replay that record and keep the query's answer correct, so one of them has to go, and the setting decides how long replay waits before it is the query.

Set it to one second so the wait is short enough to watch.

```console runnable
$ printf '%s\n' "max_standby_streaming_delay = '1s'" >> s1/postgresql.auto.conf
```

```console runnable
$ psql -w -p 5902 -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "show max_standby_streaming_delay")" = "1s" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -c "select current_setting('max_standby_streaming_delay') as cancel_after, current_setting('hot_standby_feedback') as feedback"
 cancel_after | feedback 
--------------+----------
 1s           | off
(1 row)
```

```console runnable
$ psql -w -p 5902 -d shop -c "select confl_snapshot, confl_lock, confl_bufferpin, confl_deadlock from pg_stat_database_conflicts where datname = 'shop'"
 confl_snapshot | confl_lock | confl_bufferpin | confl_deadlock 
----------------+------------+-----------------+----------------
              0 |          0 |               0 |              0
(1 row)
```

All four counters are zero. There are four kinds of conflict and a fifth in the full view, and each of them has its own column, which is the first place to look when somebody says queries on the standby fail at random.

A long read is a read that holds a snapshot open.

```console runnable
$ printf '%s\n' "begin isolation level repeatable read;" "select count(*) from orders;" "select pg_sleep(120);" > longread.sql
```

```console runnable
$ cat longread.sql
begin isolation level repeatable read;
select count(*) from orders;
select pg_sleep(120);
```

The isolation level matters. A repeatable read transaction holds one snapshot for its whole length, which is what makes it a conflict risk; the same work in three separate statements at the default level would hold three short snapshots and most likely survive. The levels are in [[isolation-levels]], and the practical consequence of them is right here.

```console runnable
$ psql -w -p 5902 -d shop -f longread.sql > longread.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until grep -q 20503 longread.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select count(*) from pg_stat_activity where query like '%pg_sleep%' and pid <> pg_backend_pid()"
1
```

The read has its count and is sitting on a sleep with its snapshot open. Now make the primary remove row versions that snapshot can see.

```console runnable
$ psql -w -q -d shop -c "update orders set amount = amount + 1 where id <= 200"
```

```console runnable
$ psql -w -d shop -c "vacuum orders"
VACUUM
```

The update made two hundred old row versions dead, and the vacuum removed them and wrote records saying so. Those records reach the standby a moment later, and one second after that the wait is over.

```console runnable
$ timeout 60 sh -c 'until grep -q "conflict with recovery" longread.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ cat longread.log
BEGIN
 count 
-------
 20503
(1 row)

psql:longread.sql:3: ERROR:  canceling statement due to conflict with recovery
DETAIL:  User query might have needed to see row versions that must be removed.
```

That is the error, and the detail line underneath is the clearest sentence in the whole of Postgres about what happened. The query might have needed to see row versions that must be removed. Not did; might. Replay does not know which rows this query would have read, only that the snapshot it holds is older than the rows being removed, so the conflict is decided conservatively and the query loses.

```console runnable
$ psql -w -p 5902 -d shop -c "select confl_snapshot, confl_lock from pg_stat_database_conflicts where datname = 'shop'"
 confl_snapshot | confl_lock 
----------------+------------
              1 |          0
(1 row)
```

```console runnable
$ grep -c "canceling statement due to conflict with recovery" s1.log
1
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select count(*) from orders"
20503
```

```console runnable
$ psql -w -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) as bytes_behind from pg_stat_replication"
 bytes_behind 
--------------
            0
(1 row)
```

One snapshot conflict, one line in the standby's log, replay caught up, and the standby still holding every row. Nothing was lost except the query, and the query's client got an error it can retry.

### Letting replay wait instead

The setting has a value that means wait forever.

```console runnable
$ printf '%s\n' "max_standby_streaming_delay = -1" >> s1/postgresql.auto.conf
```

```console runnable
$ psql -w -p 5902 -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "show max_standby_streaming_delay")" = "-1" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

Run the same long read and do the same thing to it.

```console runnable
$ psql -w -p 5902 -d shop -f longread.sql > longread2.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until grep -q 20503 longread2.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -q -d shop -c "update orders set amount = amount + 1 where id <= 200"
```

```console runnable
$ psql -w -d shop -c "vacuum orders"
VACUUM
```

```console runnable
$ sleep 5
```

```console runnable
$ psql -w -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0 as replay_stalled, flush_lsn = sent_lsn as received_it_all from pg_stat_replication"
 replay_stalled | received_it_all 
----------------+-----------------
 t              | t
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_last_wal_receive_lsn() > pg_last_wal_replay_lsn() as waiting_to_apply"
 waiting_to_apply 
------------------
 t
(1 row)
```

```console runnable
$ grep -c "conflict with recovery" longread2.log
0
```

The query is alive and replay has stopped. The standby received every byte and is holding the record it cannot apply, and it will hold it until the query finishes, which in this case is two minutes. Meanwhile every other read on the standby is answering from an increasingly old copy of the database, and the primary cannot recycle the log the standby has not replayed.

That is the trade in full, and there are only two ways to have it. Either reads on the standby are interruptible, or replay is. A minus one makes the standby a reliable reporting server whose data is as old as its longest query, and a thirty second value makes it a current copy whose long queries sometimes die. Most installations want a value in between and want it tuned to the longest query they are willing to protect, which is a different number for a standby that runs a nightly report than for one that answers a web page.

End the query and replay resumes immediately.

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where query like '%pg_sleep%' and pid <> pg_backend_pid()"
t
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "select pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn())")" = "0" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) as bytes_behind from pg_stat_replication"
 bytes_behind 
--------------
            0
(1 row)
```

```console runnable
$ tail -4 longread2.log
psql:longread.sql:3: server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
psql:longread.sql:3: error: connection to server was lost
```

The client did not get an error message at all, because terminating a backend closes the socket rather than answering on it, and all four lines are the client working out that there is nobody there any more. Replay applied the record it had been holding as soon as the snapshot was gone, and the lag went back to zero with nobody doing anything about it.

### Feedback

There is a third way, and it moves the cost onto the primary.

```console runnable
$ printf '%s\n' "max_standby_streaming_delay = '1s'" "hot_standby_feedback = on" >> s1/postgresql.auto.conf
```

```console runnable
$ psql -w -p 5902 -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "show hot_standby_feedback")" = "on" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -c "select current_setting('max_standby_streaming_delay') as cancel_after, current_setting('hot_standby_feedback') as feedback"
 cancel_after | feedback 
--------------+----------
 1s           | on
(1 row)
```

With feedback on, the standby tells the primary the oldest transaction its own queries still need, and the primary refuses to remove row versions newer than that. The conflict is prevented rather than resolved, because the rows the query needs are never removed in the first place.

Start from a clean table so the dead row count is easy to read.

```console runnable
$ psql -w -d shop -c "vacuum orders"
VACUUM
```

```console runnable
$ psql -w -d shop -c "select n_dead_tup as dead_rows_before from pg_stat_user_tables where relname = 'orders'"
 dead_rows_before 
------------------
                0
(1 row)
```

```console runnable
$ psql -w -p 5902 -d shop -f longread.sql > longread3.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until grep -q 20503 longread3.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select xmin is not null from pg_replication_slots")" = "t" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select slot_name, xmin is not null as the_slot_holds_an_xmin from pg_replication_slots"
 slot_name | the_slot_holds_an_xmin 
-----------+------------------------
 standby1  | t
(1 row)
```

```console runnable
$ psql -w -c "select application_name, backend_xmin is not null as the_walsender_holds_one from pg_stat_replication"
 application_name | the_walsender_holds_one 
------------------+-------------------------
 standby1         | f
(1 row)
```

The oldest transaction the standby needs is now held on the primary, and where it is held is worth knowing. Because this standby uses a slot, the number lives in the slot, and the walsender's own column is empty. A standby streaming without a slot puts it in the walsender's column instead, which is why a monitoring query that reads only one of the two can report that feedback is doing nothing while it is working perfectly.

Now make the same two hundred rows dead and try to remove them.

```console runnable
$ psql -w -q -d shop -c "update orders set amount = amount + 1 where id <= 200"
```

```console runnable
$ psql -w -d shop -c "vacuum (verbose) orders" 2>&1 | grep -oE "[0-9]+ are dead but not yet removable"
200 are dead but not yet removable
```

```console runnable
$ psql -w -d shop -c "select n_dead_tup as dead_rows_kept from pg_stat_user_tables where relname = 'orders'"
 dead_rows_kept 
----------------
            200
(1 row)
```

The vacuum ran and removed nothing. Two hundred dead rows that it can see, cannot remove, and says so in one line, because a transaction on another server needs them. This is the cost of feedback, and it is the ordinary cost of any long transaction anywhere, which is covered in [[mvcc-and-vacuum]]; feedback simply extends the set of transactions the primary has to respect to include the ones running on its standbys.

```console runnable
$ sleep 5
```

```console runnable
$ grep -c "conflict with recovery" longread3.log
0
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select count(*) from orders"
20503
```

```console runnable
$ psql -w -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) as bytes_behind from pg_stat_replication"
 bytes_behind 
--------------
            0
(1 row)
```

No conflict, no cancelled query, and no lag. The long read is still running and will run to its two minutes, and the primary is carrying two hundred rows of bloat on its behalf.

End it and the rows become removable again.

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where query like '%pg_sleep%' and pid <> pg_backend_pid()"
t
```

```console runnable
$ sleep 15
```

```console runnable
$ psql -w -d shop -c "vacuum orders"
VACUUM
```

```console runnable
$ psql -w -d shop -c "select n_dead_tup as dead_rows_now from pg_stat_user_tables where relname = 'orders'"
 dead_rows_now 
---------------
             0
(1 row)
```

The wait in the middle is not decoration. The standby reports its oldest needed transaction on a timer, every ten seconds by default, so a primary learns that a standby's query has finished up to ten seconds after it did. A vacuum run inside that window still sees the rows as unremovable, which is the one surprise in an otherwise simple feature and the reason the status interval appeared in the first query of this lesson.

### The other conflict worth meeting

A snapshot is not the only thing a query on a standby holds. It holds locks too, and replay needs some of the same ones.

```console runnable
$ psql -w -p 5902 -d shop -f longread.sql > longread4.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until grep -q 20503 longread4.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select mode from pg_locks where relation = 'orders'::regclass and pid <> pg_backend_pid()"
AccessShareLock
```

A read holds the lightest lock there is on the table it reads, which is in [[locking]] and conflicts with almost nothing. Almost. A statement that changes the table's definition takes the heaviest lock on the primary, and replaying that statement on the standby needs the heaviest lock there as well.

```console runnable
$ psql -w -d shop -c "alter table orders add column note text"
ALTER TABLE
```

```console runnable
$ timeout 60 sh -c 'until grep -q "conflict with recovery" longread4.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ tail -3 longread4.log

psql:longread.sql:3: ERROR:  canceling statement due to conflict with recovery
DETAIL:  User was holding a relation lock for too long.
```

```console runnable
$ psql -w -p 5902 -d shop -c "select confl_snapshot, confl_lock from pg_stat_database_conflicts where datname = 'shop'"
 confl_snapshot | confl_lock 
----------------+------------
              1 |          1
(1 row)
```

```console runnable
$ psql -w -p 5902 -d shop -c "select count(*) as columns_on_the_standby from information_schema.columns where table_name = 'orders'"
 columns_on_the_standby 
------------------------
                      4
(1 row)
```

A different detail line for a different reason. The user was holding a relation lock for too long, which is a plainer sentence than the snapshot one because this conflict is not conservative: replay genuinely could not take the lock it needed, and the query genuinely was holding it.

Two things follow. The first is that feedback does not help here at all, and feedback is still on from the previous section. Feedback is about row versions, and a lock is not a row version, so the only two settings that matter for this conflict are the delay and the length of the query. The second is that the column was added anyway, a moment after the query died, which is the usual outcome: a schema change on the primary is replayed on the standby on schedule, and whatever was reading the table there is collateral.

An idle transaction is in the way just as much as a running one, and loses differently. Turn feedback off first, so the primary is allowed to remove rows again.

```console runnable
$ printf '%s\n' "hot_standby_feedback = off" >> s1/postgresql.auto.conf
```

```console runnable
$ psql -w -p 5902 -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -p 5902 -tAq -c "show hot_standby_feedback")" = "off" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ (printf '%s\n' "begin isolation level repeatable read;" "select count(*) from orders;"; sleep 90) < /dev/null | psql -w -p 5902 -d shop > idle.log 2>&1 &
```

```console runnable
$ timeout 30 sh -c 'until grep -q 20503 idle.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -p 5902 -d shop -tAq -c "select count(*) from pg_stat_activity where state = 'idle in transaction'"
1
```

The connection is idle in transaction with a snapshot open. It is not running anything, so there is nothing to cancel.

```console runnable
$ psql -w -q -d shop -c "update orders set amount = amount + 1 where id <= 200"
```

```console runnable
$ psql -w -d shop -c "vacuum orders"
VACUUM
```

```console runnable
$ timeout 60 sh -c 'until grep -q "terminating connection due to conflict with recovery" s1.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

The standby has resolved the conflict, and it did it by ending the connection rather than cancelling a statement, because there was no statement to cancel. Look at what the client knows about it.

```console runnable
$ tail -3 idle.log
 20503
(1 row)
```

Nothing. The client's output ends where it ended before, with the count it ran twenty seconds ago, because a client sitting idle in a transaction is not reading from its connection and will not find out it has been closed until it next tries to use it. The whole of the event is on the server.

```console runnable
$ grep -A2 "terminating connection due to conflict with recovery" s1.log | tail -3
FATAL:  terminating connection due to conflict with recovery
DETAIL:  User query might have needed to see row versions that must be removed.
HINT:  In a moment you should be able to reconnect to the database and repeat your command.
```

```console runnable
$ grep -cE "terminating connection due to conflict with recovery" s1.log
1
```

So the two outcomes are a cancelled statement and a terminated connection, and which one a client gets depends on whether it happened to be running a query at the moment the conflict was resolved. An application that opens a repeatable read transaction, reads a page of results, and waits for the user to click something will get the second one, and it will look like the standby dropped the connection for no reason. The log line on the standby is the only place the reason is written down.

The counters hold the whole history.

```console runnable
$ psql -w -p 5902 -d shop -c "select confl_tablespace, confl_lock, confl_snapshot, confl_bufferpin, confl_deadlock, confl_active_logicalslot from pg_stat_database_conflicts where datname = 'shop'"
 confl_tablespace | confl_lock | confl_snapshot | confl_bufferpin | confl_deadlock | confl_active_logicalslot 
------------------+------------+----------------+-----------------+----------------+--------------------------
                0 |          1 |              2 |               0 |              0 |                        0
(1 row)
```

```console runnable
$ psql -w -d shop -c "select confl_snapshot, confl_lock from pg_stat_database_conflicts where datname = 'shop'"
 confl_snapshot | confl_lock 
----------------+------------
              0 |          0
(1 row)
```

Four conflicts on the standby, of which the snapshots and the locks are the two that happen in practice; buffer pins and deadlocks are rare enough that a non-zero value in either is worth investigating rather than tuning. The primary's own row is all zeros and always will be, because a conflict with recovery can only happen on a server that is recovering. Reading that view on the wrong server is the most common reason somebody concludes they have never had a conflict.

Finish with the two queries worth keeping.

```console runnable
$ psql -w -q -d shop -c "insert into orders (amount) values (3)"
```

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -p 5902 -d shop -tAq -c "select count(*) from orders")" = "20504" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -c "select application_name, pg_wal_lsn_diff(sent_lsn, replay_lsn) as bytes_behind, coalesce(replay_lag, interval '0') < interval '1 second' as replay_under_a_second from pg_stat_replication"
 application_name | bytes_behind | replay_under_a_second 
------------------+--------------+-----------------------
 standby1         |            0 | t
(1 row)
```

```console runnable
$ psql -w -p 5902 -c "select pg_is_in_recovery() as standby, pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn()) as outstanding_bytes, now() - pg_last_xact_replay_timestamp() < interval '1 minute' as replayed_recently"
 standby | outstanding_bytes | replayed_recently 
---------+-------------------+-------------------
 t       |                 0 | t
(1 row)
```

The first is run on the primary and answers how far behind each standby is, in bytes for the alert and in time for the human. The second is run on the standby and answers whether it has applied what it has received, which is the only question whose answer does not depend on the primary being reachable. A standby whose primary is gone can still answer the second one, and the previous lesson showed what it says then.

## The same job in MySQL

MySQL replicates by sending statements rather than pages, which is a difference the next module is about. What matters here is that the lag and the conflicts look different in one structural way: the receiving and the applying are two separate threads, so a MySQL replica can be current in its collecting and hours behind in its applying, and the two states have different symptoms.

Everything in this section runs against two servers of its own, so the course server on 3306 is left alone.

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/hl/my/src --user=learner > my/i1.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/hl/my/rep --user=learner > my/i2.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/hl/my/src --port=3307 --socket=/home/learner/lab/hl/my/src.sock --pid-file=/home/learner/lab/hl/my/src.pid --mysqlx=0 --log-error=/home/learner/lab/hl/my/src.err --server-id=1 --log-bin=/home/learner/lab/hl/my/src/binlog --gtid-mode=ON --enforce-gtid-consistency=ON --bind-address=127.0.0.1 < /dev/null > /dev/null 2>&1 &
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/hl/my/rep --port=3308 --socket=/home/learner/lab/hl/my/rep.sock --pid-file=/home/learner/lab/hl/my/rep.pid --mysqlx=0 --log-error=/home/learner/lab/hl/my/rep.err --server-id=2 --log-bin=/home/learner/lab/hl/my/rep/binlog --relay-log=/home/learner/lab/hl/my/rep/relay --gtid-mode=ON --enforce-gtid-consistency=ON --bind-address=127.0.0.1 < /dev/null > /dev/null 2>&1 &
```

```console runnable
$ timeout 120 sh -c 'until mysqladmin --no-defaults -h 127.0.0.1 -P 3307 -u root ping > /dev/null 2>&1 && mysqladmin --no-defaults -h 127.0.0.1 -P 3308 -u root ping > /dev/null 2>&1; do sleep 0.5; done'; echo "exit $?"
exit 0
```

Two servers with their own data directories and ports, each with its own binary log, each with a server id of its own, and both with global transaction identifiers on, which is what makes the position bookkeeping automatic.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create database shop; create table shop.orders (id bigint primary key, amount decimal(10,2) not null)"
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "set session cte_max_recursion_depth = 5000; insert into shop.orders (id, amount) select seq, 10 + (seq % 90) from (with recursive s(seq) as (select 1 union all select seq + 1 from s where seq < 2000) select seq from s) q"
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "create user 'repl'@'%' identified by 'labpass'; grant replication slave on *.* to 'repl'@'%'"
```

The account needs one privilege and it is the equivalent of the replication attribute on the Postgres role: the right to read the log, and nothing else.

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

Two thousand rows arrived. The statement that sets it up names the host and the port and the account, and the automatic position switch is the one that makes it find its own place in the source's log rather than being told a file name and an offset.

The long status statement is the first place anybody looks, and five of its lines are the whole of lag.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:|Seconds_Behind_Source|SQL_Delay|Replica_SQL_Running_State" | sed -E "s/^ +//"
Replica_IO_Running: Yes
Replica_SQL_Running: Yes
Seconds_Behind_Source: 0
SQL_Delay: 0
Replica_SQL_Running_State: Replica has read all relay log; waiting for more updates
```

The two threads are running, the replica reports zero seconds behind, the delay is zero, and the state line says it has read everything and is waiting. Those two Running columns are the pair to watch: the first is the thread that collects the log into a relay log of its own, and the second is the thread that applies the relay log to the tables.

The same facts are in the performance schema in a form a query can compare.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select channel_name, service_state, remaining_delay, count_transactions_retries from performance_schema.replication_applier_status"
+--------------+---------------+-----------------+----------------------------+
| channel_name | service_state | remaining_delay | count_transactions_retries |
+--------------+---------------+-----------------+----------------------------+
|              | ON            |            NULL |                          0 |
+--------------+---------------+-----------------+----------------------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select max(timestampdiff(MICROSECOND, last_applied_transaction_original_commit_timestamp, last_applied_transaction_end_apply_timestamp)) < 1000000 as applied_within_a_second from performance_schema.replication_applier_status_by_worker"
+-------------------------+
| applied_within_a_second |
+-------------------------+
|                       1 |
+-------------------------+
```

The second is the equivalent of the replay interval in Postgres, measured the same way, by the difference between when a transaction was committed on the source and when it finished being applied here. There is one row per applier worker, which is why it is aggregated: a replica with four workers has three rows reporting nothing in particular at any given moment.

Now stop the applier and leave the collector running, which is the state Postgres has no equivalent of.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica sql_thread"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders (id, amount) values (3000, 99.50)"
```

```console runnable
$ sleep 4
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep "Seconds_Behind_Source" | awk '{print ($2 > 1) ? "the replica reports more than a second behind" : "the replica reports it is current"}'
the replica reports more than a second behind
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " rows on the source"}'
2001 rows on the source
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " rows on the replica"}'
2000 rows on the replica
```

The replica has the transaction in its relay log and has not applied it. The row count differs, the seconds behind grows, both threads are configured and only one is running, and nothing is wrong with any of it. This is the MySQL version of the paused standby from earlier in this lesson, and it is one statement away rather than a function call.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "start replica sql_thread"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders")" = "2001" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -q "Seconds_Behind_Source: 0"; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep "Seconds_Behind_Source" | awk '{print ($2 == 0) ? "the replica reports it is current" : "the replica reports it is behind"}'
the replica reports it is current
```

Start the applier and the gap closes. Note the wait in the middle: the row count catches up before the reported seconds behind does, because that number is computed from the timestamp of the last applied event and takes a moment to settle.

Stopping the other thread looks completely different.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica io_thread"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders (id, amount) values (3001, 30.00)"
```

```console runnable
$ sleep 4
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_IO_Running|Replica_SQL_Running:|Seconds_Behind_Source" | sed -E "s/^ +//"
Replica_IO_Running: No
Replica_SQL_Running: Yes
Seconds_Behind_Source: NULL
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " rows on the source"}'
2002 rows on the source
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " rows on the replica"}'
2001 rows on the replica
```

The seconds behind is null. Not zero and not a number: null, because the column is defined as how far behind the applied events are, and with nothing arriving there is no event to compare the clock against. A monitoring check that treats null as zero reports a perfectly healthy replica that is collecting nothing, which is the MySQL equivalent of the idle primary trap from earlier and is worse, because this one is a real failure.

The transaction identifiers answer the question the seconds cannot.

```console runnable
$ P3=$(mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select replace(@@gtid_executed, char(10), '')")
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select if(gtid_subtract('$P3', @@gtid_executed) = '', 'the replica has every transaction', 'the replica is missing transactions') as gtid_check"
+-------------------------------------+
| gtid_check                          |
+-------------------------------------+
| the replica is missing transactions |
+-------------------------------------+
```

That is the honest measurement in MySQL and the one to build an alert on: the set of transactions the source has executed, minus the set the replica has executed, and whether the remainder is empty. It is the same idea as comparing two log positions in Postgres, with the difference that it survives both threads being stopped, and it is a comparison of sets rather than of numbers.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "start replica io_thread"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders")" = "2002" ]; do sleep 0.2; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select if(gtid_subtract('$P3', @@gtid_executed) = '', 'the replica has every transaction', 'the replica is missing transactions') as gtid_check"
+-----------------------------------+
| gtid_check                        |
+-----------------------------------+
| the replica has every transaction |
+-----------------------------------+
```

Start the collector and everything arrives, and the remainder is empty again.

A delayed replica is one setting here too.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica; change replication source to source_delay = 10; start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 30 sh -c 'until mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -q "waiting for more updates"; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "SQL_Delay|Replica_SQL_Running_State" | sed -E "s/^ +//"
SQL_Delay: 10
Replica_SQL_Running_State: Replica has read all relay log; waiting for more updates
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "insert into shop.orders (id, amount) values (3002, 45.00)"
```

```console runnable
$ P4=$(date +%s)
```

```console runnable
$ sleep 3
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_SQL_Running_State|Seconds_Behind_Source" | sed -E "s/^ +//" | sed -E "s/^Seconds_Behind_Source: [0-9]+/Seconds_Behind_Source: <a number of seconds>/"
Seconds_Behind_Source: <a number of seconds>
Replica_SQL_Running_State: Waiting until SOURCE_DELAY seconds after source executed event
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select remaining_delay is not null as waiting_out_the_delay from performance_schema.replication_applier_status"
+-----------------------+
| waiting_out_the_delay |
+-----------------------+
|                     1 |
+-----------------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " rows on the source"}'
2003 rows on the source
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders" | awk '{print $1 " rows on the replica"}'
2002 rows on the replica
```

```console runnable
$ timeout 120 sh -c 'until [ "$(mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select count(*) from shop.orders")" = "2003" ]; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ P5=$(date +%s)
```

```console runnable
$ if [ $((P5 - P4)) -ge 5 ] && [ $((P5 - P4)) -le 60 ]; then echo "the row arrived between five and sixty seconds after it was written"; else echo "the wait was outside the window"; fi
the row arrived between five and sixty seconds after it was written
```

The state line says what it is doing in so many words, waiting until the delay has passed since the source executed the event, and the remaining delay column counts it down. The row arrives when the clock allows, exactly as it did on the delayed Postgres standby, and the seconds behind during the wait reports the delay rather than a fault.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "stop replica; change replication source to source_delay = 0; start replica"; echo "exit $?"
exit 0
```

Finally the conflict, which is where MySQL and Postgres differ most.

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "start transaction; select count(*) from shop.orders; select sleep(20)" > mylong.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 30 sh -c 'until mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "select info from information_schema.processlist" | grep -q sleep; do sleep 0.5; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3307 -u root -e "alter table shop.orders add column note varchar(20)"; echo "exit $?"
exit 0
```

```console runnable
$ sleep 3
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -t -e "select user, state from information_schema.processlist where state like '%metadata%'"
+-------------+---------------------------------+
| user        | state                           |
+-------------+---------------------------------+
| system user | Waiting for table metadata lock |
+-------------+---------------------------------+
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_SQL_Running:|Last_SQL_Errno|Last_SQL_Error:" | sed -E "s/^ +//"
Replica_SQL_Running: Yes
Last_SQL_Errno: 0
Last_SQL_Error: 
```

```console runnable
$ grep -c ERROR mylong.log
0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "show columns from shop.orders" | awk '{print $1}' | tr '\n' ' '
id amount 
```

The applier is waiting for a metadata lock, and the reader has not been cancelled. Compare that with the Postgres section: there, a schema change arriving from the primary cancels the query that holds the lock, and the lock conflict counter goes up. Here the applier waits, and it waits for as long as the reader takes, and the only thing that suffers is the replica's lag.

Which is the better behaviour depends on what the replica is for, and the point of putting them side by side is that neither engine lets you have both. Postgres protects replay and interrupts reads, with a setting to invert it. MySQL protects reads and lets replay stall, with no setting to invert it, and a long read on a MySQL replica is therefore a replication outage rather than a cancelled query.

```console runnable
$ timeout 90 sh -c 'until grep -q sleep mylong.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ cat mylong.log
+----------+
| count(*) |
+----------+
|     2003 |
+----------+
+-----------+
| sleep(20) |
+-----------+
|         0 |
+-----------+
```

```console runnable
$ timeout 60 sh -c 'until mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "show columns from shop.orders" | grep -q note; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -NB -e "show columns from shop.orders" | awk '{print $1}' | tr '\n' ' '
id amount note 
```

```console runnable
$ mysql --no-defaults -h 127.0.0.1 -P 3308 -u root -e "show replica status\G" | grep -E "Replica_SQL_Running:|Seconds_Behind_Source" | sed -E "s/^ +//"
Replica_SQL_Running: Yes
Seconds_Behind_Source: 0
```

The read finished on its own, the applier took its lock, the column appeared, and the replica is current again. Nothing was lost and nothing was cancelled; the lag was simply as long as the query.

```console runnable
$ mysqladmin --no-defaults -h 127.0.0.1 -P 3308 -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ mysqladmin --no-defaults -h 127.0.0.1 -P 3307 -u root shutdown; echo "exit $?"
exit 0
```

## And in SQLite

There is no standby in SQLite, no second server and no lag, so this section is about the one piece of the mechanism that is there, which is a reader that holds a snapshot and a writer that cannot clean up behind it. That is the whole of the conflict this lesson has been about, with the network and the second machine removed.

```console runnable
$ sqlite3 lite/shop.db "pragma journal_mode = wal; create table orders (id integer primary key, amount real not null); insert into orders (amount) select 10.0 from generate_series(1, 2000);"
wal
```

```console runnable
$ sqlite3 lite/shop.db "select count(*) from orders"
2000
```

```console runnable
$ ls -l lite | awk 'NR > 1 {print $5, $9}'
28672 shop.db
```

The write ahead log mode is covered in [[durability-and-recovery]]. The file is one file again, because the last connection to close checkpointed its log into the database and removed it.

Open a reader and leave it open.

```console runnable
$ (printf '%s\n' "begin;" "select count(*) from orders;"; sleep 25; printf '%s\n' "select count(*) from orders;") < /dev/null | sqlite3 lite/shop.db > litelong.log 2>&1 &
```

```console runnable
$ timeout 30 sh -c 'until grep -q 2000 litelong.log; do sleep 0.5; done'; echo "exit $?"
exit 0
```

It has read two thousand rows inside a transaction, which fixes the version of the database it will see for as long as that transaction lasts. Now write, from a different connection, with the automatic checkpoint turned off so the log is allowed to grow.

```console runnable
$ sqlite3 lite/shop.db "pragma wal_autocheckpoint = 0; insert into orders (amount) select 20.0 from generate_series(1, 500);"
0
```

```console runnable
$ ls -l lite | awk 'NR > 1 {print $5, $9}'
28672 shop.db
32768 shop.db-shm
16512 shop.db-wal
```

Three files. The new rows are in the log, the database file is untouched, and the reader is still looking at the database file.

Now try to clean up.

```console runnable
$ sqlite3 lite/shop.db "pragma wal_checkpoint(truncate)" | awk -F'|' '{print "busy " $1 ", log pages " $2 ", checkpointed " $3}'
busy 1, log pages 4, checkpointed 0
```

```console runnable
$ sqlite3 lite/shop.db "pragma wal_checkpoint(passive)" | awk -F'|' '{print "busy " $1 ", log pages " $2 ", checkpointed " $3}'
busy 0, log pages 4, checkpointed 0
```

Both refused, in two different ways, and the two numbers are the lesson. The truncating checkpoint reported busy, because it needs every reader out of the way before it can start the log from the beginning again. The passive checkpoint did not report busy and copied none of the four pages anyway, because the only pages it could copy are ones no reader still needs, and the one reader there is needs the database file to stay exactly as it was.

That is a snapshot conflict without a standby in it. The reader has a view of the data, the cleanup would destroy that view, and the engine resolves it by refusing to clean up. Postgres on a standby resolves the same conflict the other way by default, and that difference is the only thing separating a cancelled query from a log that will not shrink.

The reader's own view has not changed.

```console runnable
$ sqlite3 lite/shop.db "select count(*) as a_fresh_connection_sees from orders"
2500
```

```console runnable
$ timeout 60 sh -c 'until [ "$(wc -l < litelong.log)" -ge 2 ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ cat litelong.log
2000
2000
```

Two thousand five hundred rows to anybody who looks now, and two thousand to the reader, twice, twenty-five seconds apart. The second count in that file is the same as the first because a transaction sees the database as it was when it began, which is the ordinary promise in [[isolation-levels]] and is also, exactly, what a hot standby offers a query while replay carries on around it.

Once the reader has gone, the cleanup works.

```console runnable
$ sqlite3 lite/shop.db "pragma wal_checkpoint(truncate)" | awk -F'|' '{print "busy " $1 ", log pages " $2 ", checkpointed " $3}'
busy 0, log pages 0, checkpointed 0
```

```console runnable
$ ls -l lite | awk 'NR > 1 {print $5, $9}'
32768 shop.db
```

Zero pages in the log and one file on disk again, a little larger than it was because it now holds five hundred more rows.

## What to remember

A hot standby answers every read the primary would answer and gives the primary's answer as of a moment in the past, with the primary's plans and the primary's statistics, because all of it arrived in the log.

Lag has two kinds of measurement and only one of them is always honest. The difference between two log positions is a number of bytes and cannot be stale; the three interval columns and the age of the last replayed commit are both wrong in ordinary circumstances, the first when replay is paused and the second when the primary is idle.

Alert on bytes and report time to humans. A check on the byte difference between sent and replayed never fires on a quiet Sunday, and the age of the last replayed transaction is the number an application owner understands.

Received and replayed are two different positions, and everything interesting lives between them. A delayed standby holds that gap open on purpose, which is insurance against a mistake rather than against a failure, and twenty minutes of delay is twenty minutes to notice a dropped table.

Replay cannot wait forever and a query can be in its way. The setting decides which of them loses, a positive value cancels the query after that long and minus one stalls replay instead, and there is no third option because the two of them are the only possible outcomes.

The two conflicts that happen in practice are the snapshot and the lock. A snapshot conflict is decided conservatively and says the query might have needed rows that must be removed; a lock conflict is decided exactly and says the query was holding a relation lock for too long. Feedback prevents the first and does nothing at all about the second.

A conflict that catches an idle transaction terminates the connection instead of cancelling a statement, and the client finds out only when it next tries to speak, which is why that failure arrives at an application as a connection that dropped for no reason.

Feedback moves the cost onto the primary. The standby reports the oldest transaction its queries need, the primary keeps those row versions, and a vacuum there reports rows it can see and cannot remove. The report travels on a timer, so the primary learns a query has finished up to a status interval after it did.

In MySQL the collecting and the applying are separate threads, so a replica can be current in one and behind in the other. The seconds behind column is null when the collector is stopped, and the honest measurement is the difference between the two transaction sets. A schema change there waits for a long read instead of cancelling it, which makes a long read on a replica a replication delay rather than an error.

## Check yourself

```quiz
id: hl-q1
question: A standby is monitored by subtracting pg_last_xact_replay_timestamp() from the clock. The database is quiet all weekend and the number climbs steadily to forty hours. What is wrong?
options:
  - text: Nothing is wrong. That subtraction is the age of the last commit, and on a quiet primary it grows at one second per second
    correct: true
    explain: The reading is correct and the conclusion drawn from it is not. Nothing was committed, so nothing was replayed, so the newest replayed transaction gets older. A check on the byte difference between the sent and replayed positions reports zero throughout.
  - text: The standby has stopped replaying and the connection is dead
    why: Then the byte difference between the primary's sent position and the standby's replay position would be growing. It is zero.
  - text: The function returns the time the standby started when nothing has been replayed since
    why: It returns the commit timestamp of the last replayed transaction, which is a real transaction from Friday afternoon.
  - text: The clocks on the two servers have drifted apart
    why: Drift would show up as a constant offset, not as a number that grows by one second every second.
```

```quiz
id: hl-q2
question: Replay is paused on a standby and five hundred rows have been written on the primary since. What does replay_lag in pg_stat_replication report?
options:
  - text: Whatever it reported last, because a standby that is not replaying has nothing new to report about replay
    correct: true
    explain: The interval columns are built from the standby's own reports about log it has dealt with. A paused standby deals with nothing, so the last interval it sent stands, and it was accurate when it was sent.
  - text: The time since the pause was requested
    why: Nothing measures that. The intervals are measured by sending a timestamp and waiting for it to come back, and a paused standby sends nothing back about replay.
  - text: Null, because replay is not happening
    why: It keeps its last value rather than going null. Null appears when the standby has not reported anything at all yet.
  - text: An interval that grows with the number of unreplayed bytes
    why: The intervals are times, not conversions of a byte count. The byte count is the column that grows.
```

```quiz
id: hl-q3
question: A standby was built an hour ago from a base backup and has been streaming ever since, with no writes on the primary in that time. pg_last_xact_replay_timestamp() returns null. Why?
options:
  - text: It has replayed no transaction, because nothing it received was a commit
    correct: true
    explain: The function reports the commit timestamp of the last replayed transaction, and there has not been one. A monitoring query that subtracts it from the clock has to survive the null, which a surprising number of them do not.
  - text: The function only works after the standby has been promoted
    why: It is a standby function and returns a value as soon as a commit has been replayed.
  - text: track_commit_timestamp is off
    why: That setting is about keeping commit timestamps for application use. This function works without it.
  - text: The standby has lost its connection to the primary
    why: Then the connection would be absent from pg_stat_replication, and it is there.
```

```quiz
id: hl-q4
question: max_standby_streaming_delay is set to -1 on a standby that runs a two hour report every night. What happens during the report?
options:
  - text: Replay stops at the first conflicting record and waits for the report to finish, so the standby falls up to two hours behind
    correct: true
    explain: Minus one means wait forever. The report survives, every other reader on the standby sees an increasingly old copy, and the primary cannot recycle the log the standby has not replayed. Either reads are interruptible or replay is.
  - text: The report is cancelled as soon as a conflicting record arrives
    why: That is what a positive value does. Minus one is the opposite setting.
  - text: Replay continues and the report gets wrong answers
    why: It never gets wrong answers. The conflict exists precisely because the correct answer would need rows that are being removed.
  - text: The standby disconnects and reconnects when the report finishes
    why: The connection is unaffected. The log arrives throughout; only applying it stops.
```

```quiz
id: hl-q5
question: Two queries on a standby are cancelled an hour apart. One detail line says the user query might have needed to see row versions that must be removed, the other says the user was holding a relation lock for too long. What is the difference?
options:
  - text: The first is a snapshot conflict decided conservatively, the second is a lock conflict decided exactly
    correct: true
    explain: Replay does not know which rows the first query would have read, only that its snapshot is older than the rows being removed, so the word is might. The second is not a guess at all, because replay genuinely could not take a lock the query genuinely held.
  - text: The first came from a vacuum and the second from a checkpoint
    why: The second came from a statement that changed the table's definition, which needs the heaviest lock on both servers.
  - text: The first is controlled by max_standby_streaming_delay and the second by max_standby_archive_delay
    why: Both are controlled by whichever of the two applies to where the log came from. They are the same pair of settings.
  - text: The second means the query itself was holding a lock it should not have been
    why: It was holding the lightest lock there is, which is what reading a table takes. The statement being replayed needed the heaviest one.
```

```quiz
id: hl-q6
question: hot_standby_feedback is on and the standby streams through a replication slot. Where does the primary keep the oldest transaction the standby's queries still need?
options:
  - text: In the slot's xmin column, and the walsender's backend_xmin stays empty
    correct: true
    explain: A standby with a slot has its feedback recorded in the slot, which is why a monitoring query that reads only pg_stat_replication can report that feedback is doing nothing while it is working perfectly. Without a slot, the walsender's own column is where it lands.
  - text: In pg_stat_replication.backend_xmin, which is the only place it is ever kept
    why: That is where it lands when the standby streams without a slot. With a slot, that column stays null.
  - text: In the standby's own pg_stat_activity, since the transaction is running there
    why: The transaction does run there, but the point of feedback is that the primary has to know about it, so the primary has to store it.
  - text: Nowhere. The primary recomputes it from the standby's replay position
    why: A replay position says nothing about which snapshots the standby's queries hold. That is exactly why feedback has to be sent.
```

```quiz
id: hl-q7
question: A standby with hot_standby_feedback on keeps losing queries to conflicts whose detail line mentions a relation lock. What will turning feedback up further achieve?
options:
  - text: Nothing. Feedback is about row versions, and a lock is not a row version
    correct: true
    explain: Feedback prevents the primary from removing rows a standby query needs. It has no effect on a replayed statement needing a lock the query holds, and the only two things that matter for that conflict are the delay setting and the length of the query.
  - text: It will make the primary wait for the lock instead of replaying the change
    why: The primary is not waiting for anything. The lock being waited for is on the standby, by replay.
  - text: It will convert the cancellations into waits
    why: That is max_standby_streaming_delay set to minus one, which is a different setting with a different cost.
  - text: It will work once the schema changes are made inside a transaction
    why: They almost certainly already are, and the lock is held to the end of that transaction either way.
```

```quiz
id: hl-q8
question: An application opens a repeatable read transaction on a standby, reads a page of results, and waits for the user. The primary vacuums. What does the application see?
options:
  - text: Nothing, until it next tries to use the connection, which fails because the connection was terminated
    correct: true
    explain: With no statement running there is nothing to cancel, so the conflict is resolved by terminating the connection. A client sitting idle in a transaction is not reading from its socket and finds out only when it speaks, which is why this arrives as a connection that dropped for no reason.
  - text: A cancelled statement error on the statement it was running
    why: It was not running a statement. That is the whole reason this outcome is different.
  - text: Nothing at all, because an idle transaction holds no snapshot
    why: A repeatable read transaction holds one snapshot for its whole length, whether or not it is running anything.
  - text: Stale rows, because the standby keeps the old versions for it
    why: It cannot. The rows were removed on the primary, and the standby is replaying that removal.
```

```quiz
id: hl-q9
question: A MySQL replica's Seconds_Behind_Source reads NULL. A monitoring script treats that as zero. What is it failing to report?
options:
  - text: That the thread collecting the log has stopped, so nothing is arriving at all
    correct: true
    explain: The column is defined as how far behind the applied events are, and with nothing arriving there is no event to compare the clock against. Comparing the two transaction sets with gtid_subtract is the measurement that survives either thread being stopped.
  - text: That the applier has stopped while the collector runs
    why: In that state the column reports a growing number of seconds, because the relay log holds events it can date.
  - text: That the delay setting is in effect
    why: A delay reports the delay as a number of seconds, along with a state line saying what it is waiting for.
  - text: That the replica has been promoted
    why: A promoted server has no replication status at all, so the whole row is absent rather than null in one column.
```

## Practice

```task
id: hl-lag
title: "Pause a standby and find the honest measurement"
folder: /home/learner/lab/hl-lag
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hl-lag
  rm -f /home/learner/lab/hl-lag/paused.txt /home/learner/lab/hl-lag/apart.txt /home/learner/lab/hl-lag/honest.txt /home/learner/lab/hl-lag/caught.txt
goal: |
  Build a primary on port 5921 with 500 orders and a standby on 5922, pause replay on the standby, write 300 more rows, and leave four files behind.

  1. `paused.txt` -- the replay pause state, and whether the standby has received more than it has replayed
  2. `apart.txt` -- the row count on each of the two servers while replay is paused
  3. `honest.txt` -- one line giving the byte difference as a boolean and the replay interval as a boolean
  4. `caught.txt` -- the standby's row count and the byte difference once replay has been resumed
hints:
  - "initdb -D p1, append unix_socket_directories, start it with pg_ctl -D p1 -l p1.log -o '-p 5921' start, then export PGHOST, PGPORT and PGDATABASE."
  - "pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R, then append port, unix_socket_directories and cluster_name to s1/postgresql.auto.conf before starting it."
  - "pg_wal_replay_pause() returns before the pause is in effect. Wait until pg_get_wal_replay_pause_state() reports paused."
  - "For the third file, coalesce the interval comparison to a text value so a null interval does not make the whole line null."
solution: |
  cd /home/learner/lab/hl-lag
  rm -f paused.txt apart.txt honest.txt caught.txt p1.log s1.log
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "unix_socket_directories = '/home/learner/lab/hl-lag'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5921" start
  export PGHOST=/home/learner/lab/hl-lag PGPORT=5921 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role repl with replication login"
  createdb shop
  psql -w -q -d shop -c "create table orders (id bigserial primary key, amount numeric(10,2) not null)"
  psql -w -q -d shop -c "insert into orders (amount) select 10 + (g % 90) from generate_series(1, 500) g"
  pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R
  printf '%s\n' "port = 5922" "unix_socket_directories = '/home/learner/lab/hl-lag'" "cluster_name = 'standby1'" >> s1/postgresql.auto.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -p 5922 -d shop -tAq -c "select count(*) from orders")" = "500" ]; do sleep 0.5; done'
  psql -w -p 5922 -tAq -c "select pg_wal_replay_pause()" > /dev/null
  timeout 30 sh -c 'until [ "$(psql -w -p 5922 -tAq -c "select pg_get_wal_replay_pause_state()")" = "paused" ]; do sleep 0.5; done'
  psql -w -p 5922 -tAq -c "select 'replay is ' || pg_get_wal_replay_pause_state()" > paused.txt
  psql -w -q -d shop -c "insert into orders (amount) select 20 + (g % 10) from generate_series(1, 300) g"
  psql -w -tAq -c "select pg_switch_wal()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0 from pg_stat_replication")" = "t" ]; do sleep 0.5; done'
  psql -w -p 5922 -tAq -c "select 'received more than replayed ' || (pg_last_wal_receive_lsn() > pg_last_wal_replay_lsn())" >> paused.txt
  psql -w -d shop -tAq -c "select count(*) || ' rows on the primary' from orders" > apart.txt
  psql -w -p 5922 -d shop -tAq -c "select count(*) || ' rows on the standby' from orders" >> apart.txt
  psql -w -tAq -c "select 'the bytes say behind ' || (pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0) || ', the interval under two seconds ' || coalesce((replay_lag < interval '2 seconds')::text, 'true') from pg_stat_replication" > honest.txt
  psql -w -p 5922 -tAq -c "select pg_wal_replay_resume()" > /dev/null
  timeout 90 sh -c 'until [ "$(psql -w -p 5922 -d shop -tAq -c "select count(*) from orders")" = "800" ]; do sleep 0.2; done'
  psql -w -p 5922 -d shop -tAq -c "select count(*) || ' rows on the standby' from orders" > caught.txt
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn)")" = "0" ]; do sleep 0.5; done'
  psql -w -tAq -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) || ' bytes behind' from pg_stat_replication" >> caught.txt
checks:
  - name: "replay, paused"
    run: cd /home/learner/lab/hl-lag && test -s paused.txt && cat paused.txt
    expect: |
      replay is paused
      received more than replayed true
  - name: "the two servers, apart"
    run: cd /home/learner/lab/hl-lag && test -s apart.txt && cat apart.txt
    expect: |
      800 rows on the primary
      500 rows on the standby
  - name: "which of the two is honest"
    run: cd /home/learner/lab/hl-lag && test -s honest.txt && cat honest.txt
    expect: |
      the bytes say behind true, the interval under two seconds true
  - name: "and caught up again"
    run: cd /home/learner/lab/hl-lag && test -s caught.txt && cat caught.txt
    expect: |
      800 rows on the standby
      0 bytes behind
```

```task
id: hl-delay
title: "A standby that is behind on purpose"
folder: /home/learner/lab/hl-delay
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hl-delay
  rm -f /home/learner/lab/hl-delay/delay.txt /home/learner/lab/hl-delay/holding.txt /home/learner/lab/hl-delay/appeared.txt /home/learner/lab/hl-delay/nothing.txt
goal: |
  Build a primary on port 5931 with 500 orders and a standby on 5932 that applies the log fifteen seconds late, write one row, and leave four files behind.

  1. `delay.txt` -- the apply delay the standby reports
  2. `holding.txt` -- that the standby has log it has not applied, and the row count on each server
  3. `appeared.txt` -- one line saying the row arrived inside the expected window
  4. `nothing.txt` -- that nothing is outstanding on the standby once it has caught up
hints:
  - "recovery_min_apply_delay goes in s1/postgresql.auto.conf beside the port and the socket directory, as recovery_min_apply_delay = '15s'."
  - "The standby holds the 500 rows from the backup straight away. Only log written after the backup is delayed."
  - "Record the clock with P1=$(date +%s) before the wait and P2=$(date +%s) after it, and compare the difference in a separate command."
  - "Measure the window with a test that accepts anything between five and sixty seconds, because the lesson's own timings move with the machine."
solution: |
  cd /home/learner/lab/hl-delay
  rm -f delay.txt holding.txt appeared.txt nothing.txt p1.log s1.log
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "unix_socket_directories = '/home/learner/lab/hl-delay'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5931" start
  export PGHOST=/home/learner/lab/hl-delay PGPORT=5931 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role repl with replication login"
  createdb shop
  psql -w -q -d shop -c "create table orders (id bigserial primary key, amount numeric(10,2) not null)"
  psql -w -q -d shop -c "insert into orders (amount) select 10 + (g % 90) from generate_series(1, 500) g"
  pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R
  printf '%s\n' "port = 5932" "unix_socket_directories = '/home/learner/lab/hl-delay'" "cluster_name = 'standby1'" "recovery_min_apply_delay = '15s'" >> s1/postgresql.auto.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -p 5932 -d shop -tAq -c "select count(*) from orders")" = "500" ]; do sleep 0.5; done'
  psql -w -p 5932 -tAq -c "select 'the apply delay is ' || current_setting('recovery_min_apply_delay')" > delay.txt
  psql -w -q -d shop -c "insert into orders (amount) values (99.50)"
  P1=$(date +%s)
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0 from pg_stat_replication")" = "t" ]; do sleep 0.5; done'
  psql -w -p 5932 -tAq -c "select 'has it but has not applied it ' || (pg_last_wal_receive_lsn() > pg_last_wal_replay_lsn())" > holding.txt
  psql -w -d shop -tAq -c "select count(*) || ' rows on the primary' from orders" >> holding.txt
  psql -w -p 5932 -d shop -tAq -c "select count(*) || ' rows on the standby' from orders" >> holding.txt
  timeout 120 sh -c 'until [ "$(psql -w -p 5932 -d shop -tAq -c "select count(*) from orders")" = "501" ]; do sleep 0.5; done'
  P2=$(date +%s)
  if [ $((P2 - P1)) -ge 5 ] && [ $((P2 - P1)) -le 60 ]; then echo "the row arrived between five and sixty seconds after it was written" > appeared.txt; else echo "the wait was outside the window" > appeared.txt; fi
  timeout 60 sh -c 'until [ "$(psql -w -p 5932 -tAq -c "select pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn())")" = "0" ]; do sleep 0.5; done'
  psql -w -p 5932 -tAq -c "select 'outstanding bytes ' || pg_wal_lsn_diff(pg_last_wal_receive_lsn(), pg_last_wal_replay_lsn())" > nothing.txt
checks:
  - name: "the delay itself"
    run: cd /home/learner/lab/hl-delay && test -s delay.txt && cat delay.txt
    expect: |
      the apply delay is 15s
  - name: "received, not applied"
    run: cd /home/learner/lab/hl-delay && test -s holding.txt && cat holding.txt
    expect: |
      has it but has not applied it true
      501 rows on the primary
      500 rows on the standby
  - name: "the row, late"
    run: cd /home/learner/lab/hl-delay && test -s appeared.txt && cat appeared.txt
    expect: |
      the row arrived between five and sixty seconds after it was written
  - name: "caught up in the end"
    run: cd /home/learner/lab/hl-delay && test -s nothing.txt && cat nothing.txt
    expect: |
      outstanding bytes 0
```

```task
id: hl-conflict
title: "Cancel a read, then stall replay instead"
folder: /home/learner/lab/hl-conflict
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hl-conflict
  rm -f /home/learner/lab/hl-conflict/cancelled.txt /home/learner/lab/hl-conflict/counted.txt /home/learner/lab/hl-conflict/stalled.txt /home/learner/lab/hl-conflict/recovered.txt
goal: |
  Build a primary on port 5941 with 500 orders and a standby on 5942 that cancels a conflicting read after one second, produce a snapshot conflict, then set the delay to minus one and produce the other outcome, leaving four files behind.

  1. `cancelled.txt` -- the error and detail lines the cancelled read printed, with the file and line prefix removed
  2. `counted.txt` -- the snapshot conflict counter on the standby
  3. `stalled.txt` -- with the delay at minus one, that replay has stalled and everything sent has been received
  4. `recovered.txt` -- the byte difference once the long read has been terminated
hints:
  - "Put max_standby_streaming_delay = '1s' in s1/postgresql.auto.conf with the port and the socket directory, before the standby is started."
  - "The long read is three lines in a file -- begin isolation level repeatable read, a count, and select pg_sleep(120) -- run with psql -f in the background with its stdin from /dev/null."
  - "Make the rows dead on the primary with an update and then a vacuum. Without the vacuum there is nothing to remove and no conflict."
  - "Change the setting with a reload rather than a restart, and wait until show max_standby_streaming_delay reports the new value before running the second read."
solution: |
  cd /home/learner/lab/hl-conflict
  rm -f cancelled.txt counted.txt stalled.txt recovered.txt long.log long2.log p1.log s1.log
  for d in s1 p1; do if [ -f $d/postmaster.pid ]; then pg_ctl -D $d -m immediate stop; fi; done
  rm -rf p1 s1
  initdb -D p1 -U learner --locale=C --encoding=UTF8 > /dev/null
  printf '%s\n' "log_line_prefix = ''" "unix_socket_directories = '/home/learner/lab/hl-conflict'" >> p1/postgresql.conf
  pg_ctl -D p1 -l p1.log -o "-p 5941" start
  export PGHOST=/home/learner/lab/hl-conflict PGPORT=5941 PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create role repl with replication login"
  createdb shop
  psql -w -q -d shop -c "create table orders (id bigserial primary key, amount numeric(10,2) not null)"
  psql -w -q -d shop -c "insert into orders (amount) select 10 + (g % 90) from generate_series(1, 500) g"
  pg_basebackup -U repl -D s1 -X stream -C -S standby1 -R
  printf '%s\n' "port = 5942" "unix_socket_directories = '/home/learner/lab/hl-conflict'" "cluster_name = 'standby1'" "max_standby_streaming_delay = '1s'" >> s1/postgresql.auto.conf
  pg_ctl -D s1 -l s1.log start
  timeout 90 sh -c 'until [ "$(psql -w -p 5942 -d shop -tAq -c "select count(*) from orders")" = "500" ]; do sleep 0.5; done'
  printf '%s\n' "begin isolation level repeatable read;" "select count(*) from orders;" "select pg_sleep(120);" > longread.sql
  psql -w -p 5942 -d shop -f longread.sql > long.log 2>&1 < /dev/null &
  timeout 30 sh -c 'until grep -q 500 long.log; do sleep 0.5; done'
  psql -w -q -d shop -c "update orders set amount = amount + 1 where id <= 200"
  psql -w -q -d shop -c "vacuum orders"
  timeout 60 sh -c 'until grep -q "conflict with recovery" long.log; do sleep 0.5; done'
  grep -E "ERROR|DETAIL" long.log | sed -E "s/^psql:[^ ]+ //" > cancelled.txt
  psql -w -p 5942 -d shop -tAq -c "select 'snapshot conflicts ' || confl_snapshot from pg_stat_database_conflicts where datname = 'shop'" > counted.txt
  printf '%s\n' "max_standby_streaming_delay = -1" >> s1/postgresql.auto.conf
  psql -w -p 5942 -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 30 sh -c 'until [ "$(psql -w -p 5942 -tAq -c "show max_standby_streaming_delay")" = "-1" ]; do sleep 0.5; done'
  psql -w -p 5942 -d shop -f longread.sql > long2.log 2>&1 < /dev/null &
  timeout 30 sh -c 'until grep -q 500 long2.log; do sleep 0.5; done'
  psql -w -q -d shop -c "update orders set amount = amount + 1 where id <= 200"
  psql -w -q -d shop -c "vacuum orders"
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0 and flush_lsn = sent_lsn from pg_stat_replication")" = "t" ]; do sleep 0.5; done'
  psql -w -tAq -c "select 'replay stalled ' || (pg_wal_lsn_diff(sent_lsn, replay_lsn) > 0) || ', received it all ' || (flush_lsn = sent_lsn) from pg_stat_replication" > stalled.txt
  psql -w -p 5942 -d shop -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where query like '%pg_sleep%' and pid <> pg_backend_pid()" > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -tAq -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn)")" = "0" ]; do sleep 0.5; done'
  psql -w -tAq -c "select pg_wal_lsn_diff(sent_lsn, replay_lsn) || ' bytes behind' from pg_stat_replication" > recovered.txt
checks:
  - name: "the read that lost"
    run: cd /home/learner/lab/hl-conflict && test -s cancelled.txt && cat cancelled.txt
    expect: |
      ERROR:  canceling statement due to conflict with recovery
      DETAIL:  User query might have needed to see row versions that must be removed.
  - name: "counted on the standby"
    run: cd /home/learner/lab/hl-conflict && test -s counted.txt && cat counted.txt
    expect: |
      snapshot conflicts 1
  - name: "replay losing instead"
    run: cd /home/learner/lab/hl-conflict && test -s stalled.txt && cat stalled.txt
    expect: |
      replay stalled true, received it all true
  - name: "and moving again"
    run: cd /home/learner/lab/hl-conflict && test -s recovered.txt && cat recovered.txt
    expect: |
      0 bytes behind
```
