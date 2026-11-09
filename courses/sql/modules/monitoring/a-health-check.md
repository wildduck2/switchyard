---
id: a-health-check
title: "A health check"
summary: "The handful of numbers worth waking somebody for, the threshold on each one, and the single query that reports them."
minutes: 55
objectives:
  - "Separate the numbers worth paging about from the numbers worth graphing."
  - "Measure connections, old transactions, lock waits, the xmin horizon, wraparound and the vacuum backlog, and give each one a threshold."
  - "Put all of them in one view whose thresholds are settings, and read it as a single line of output."
  - "Wrap it in a script with the exit codes a monitoring system expects."
  - "Run the same check against MySQL, and the one check SQLite has that no server does."
---

The other six lessons in this module answer questions you are asking. This one answers the question nobody is awake to ask, which is whether this server is in trouble right now.

That changes what counts as a good number. A statement view ranked by total time is wonderful at four in the afternoon when you are tuning and useless at four in the morning when something is broken, because it has no idea what normal looks like on your server. A health check has to decide, on its own, whether to wake somebody. So every check in this lesson has the same three parts, and anything missing one of them belongs on a dashboard instead.

It has to be a number the server will give you cheaply, so the check can run every minute without becoming the problem.

It has to have a threshold you can defend out loud, because every threshold is a promise that crossing it is worth somebody's sleep.

It has to have an action, since a page that leaves the person reading it with nothing to do trains everybody to ignore the next one.

Ten checks pass all three tests on a PostgreSQL server. This lesson builds each of them, puts them in one view, and wraps that in nine lines of shell.

## Is it there at all

The first check needs no SQL, and it is the only one that can still answer when the server is too sick to run a query.

```console runnable
$ pg_isready
/var/run/postgresql:5432 - accepting connections
```

`pg_isready` opens a connection, says hello, and hangs up without running anything. The reply here names the socket rather than a host and port, because that is what a local connection uses.

The reason it is the first check is the exit code.

```console runnable
$ pg_isready -q ; echo "exit code $?"
exit code 0
```

```console runnable
$ pg_isready -h 127.0.0.1 -p 5433 ; echo "exit code $?"
127.0.0.1:5433 - no response
exit code 2
```

Zero means the server answered. Two means nothing answered at that address, which is what a stopped server, a wrong port, or a machine that is not there all look like from outside. One would be the server answering with a refusal, three means the attempt could not even be made. A health script leads with this because every other check in the lesson needs a working connection, and reporting eight failed queries when the real news is that the server is down is noise.

Two more facts come from the server itself and are worth having in the first line of a report.

```console runnable
$ psql -c "select pg_is_in_recovery() as in_recovery, current_setting('data_checksums') as checksums, pg_postmaster_start_time() < now() as started"
 in_recovery | checksums | started 
-------------+-----------+---------
 f           | on        | t
(1 row)
```

`pg_is_in_recovery` is false on a primary and true on a standby, which matters because half the checks below mean something different on each. Checksums being on is what makes one of the later checks meaningful at all. And a start time in the past is the dullest `true` in this lesson, but a server that restarted twenty minutes ago is a server somebody should know restarted.

One of the checks below needs a setting this server does not switch on by itself, and `max_prepared_transactions` has the postmaster context, which [[configuration]] calls the context that costs a restart. So it goes first, before anything is running that a restart would interrupt.

```console runnable
$ psql -q -c "alter system set max_prepared_transactions = 10" && sudo pg_ctlcluster 18 main restart && until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; psql -tAc "show max_prepared_transactions"
10
```

That is a small lesson in itself. A health check that needs a setting the server does not have is a health check you cannot deploy today, and finding that out is worth doing before the incident rather than during it.

## How many connections are left

[[configuration]] calls `max_connections` the hard ceiling and it is the only ceiling in the whole server that refuses work outright when you reach it.

```console runnable
$ psql -c "select count(*) as backends, count(*) filter (where state = 'idle') as idle, current_setting('max_connections')::int as cap from pg_stat_activity where backend_type = 'client backend'"
 backends | idle | cap 
----------+------+-----
        1 |    0 | 100
(1 row)
```

One backend, which is the session doing the asking, out of a hundred. The filter on `backend_type` is doing real work here: the view also holds the checkpointer, the writer, the autovacuum launcher and the I/O workers, and counting those as connections would report a server that is twelve per cent full when nobody is connected at all.

The hundred is not all yours.

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('max_connections', 'superuser_reserved_connections', 'reserved_connections') order by name"
              name              | setting |  context   
--------------------------------+---------+------------
 max_connections                | 100     | postmaster
 reserved_connections           | 0       | postmaster
 superuser_reserved_connections | 3       | postmaster
(3 rows)
```

Three of the hundred are held back for superusers, which is exactly why the threshold on this check is not a hundred per cent. By the time the last three are gone you cannot connect to find out what went wrong. Eighty per cent gives you the time to look.

```console runnable
$ psql -c "select count(*) * 100 / current_setting('max_connections')::int as pct_used, count(*) * 100 > current_setting('max_connections')::int * 80 as over_80_pct from pg_stat_activity where backend_type = 'client backend'"
 pct_used | over_80_pct 
----------+-------------
        1 | f
(1 row)
```

That is the check: a percentage and a comparison. One per cent used, nothing to say.

The action behind it is the useful part. A server at eighty per cent of `max_connections` is almost never a server that needs a bigger `max_connections`, because the previous lesson measured what each of those processes costs. It is a server whose application has stopped returning connections to its pool, or one that has just lost a database and is retrying. Raising the limit turns a refusal into a slow server, which is worse.

## A transaction that will not end

This is the check that catches more real trouble than any other, and it is three lines of SQL.

First, a table and a session that opens a transaction and then stops.

```console runnable
$ psql -c "create table hc_rows(id int primary key, v int) with (autovacuum_enabled = off)" -c "insert into hc_rows select g, 0 from generate_series(1, 5000) g" -c "vacuum analyze hc_rows"
CREATE TABLE
INSERT 0 5000
VACUUM
```

```console runnable
$ (printf 'begin;\nupdate hc_rows set v = v + 1 where id = 4500;\n'; sleep 600) | PGAPPNAME=hc-hold psql -q > /dev/null 2>&1 &
```

The session runs a `begin` and an `update`, and then holds the connection open with nothing happening on it. That is the shape of an application that opened a transaction and then went off to call an HTTP API.

```console runnable
$ until [ "$(psql -tAc "select count(*) from pg_stat_activity where application_name = 'hc-hold' and state = 'idle in transaction'")" = 1 ]; do sleep 0.2; done ; psql -c "select count(*) filter (where now() - xact_start > interval '3 s') as over_3s, count(*) filter (where state = 'idle in transaction' and now() - state_change > interval '3 s') as idle_over_3s from pg_stat_activity where backend_type = 'client backend'"
 over_3s | idle_over_3s 
---------+--------------
       0 |            0
(1 row)
```

Nothing yet, because the check is about age and this transaction is a second old. A threshold of three seconds is far too small for a real server and exactly right for a lesson; the production number is at the end of the section.

```console runnable
$ sleep 4 ; psql -c "select count(*) filter (where now() - xact_start > interval '3 s') as over_3s, count(*) filter (where state = 'idle in transaction' and now() - state_change > interval '3 s') as idle_over_3s from pg_stat_activity where backend_type = 'client backend'"
 over_3s | idle_over_3s 
---------+--------------
       1 |            1
(1 row)
```

Four seconds later the same query counts it twice: once as a transaction older than the threshold, and once as a session that is idle inside one. Those two counts are deliberately separate, because they are different problems. A long running transaction may be a report that is genuinely taking a long time. A long idle transaction is always a bug, since the server is holding locks and a transaction id for a client that is not asking it to do anything.

What the session actually holds is worth looking at directly.

```console runnable
$ psql -c "select application_name, state, wait_event_type, wait_event, backend_xid is not null as has_written, backend_xmin is not null as holds_a_snapshot from pg_stat_activity where application_name = 'hc-hold'"
 application_name |        state        | wait_event_type | wait_event | has_written | holds_a_snapshot 
------------------+---------------------+-----------------+------------+-------------+------------------
 hc-hold          | idle in transaction | Client          | ClientRead | t           | f
(1 row)
```

It has written, so it has a transaction id. It is not holding a snapshot, because at read committed a session releases its snapshot at the end of each statement, and this one has not run a statement for several seconds. That combination is why the check matters and why it cannot be replaced by something cleverer: an idle transaction that has written pins the oldest transaction id the whole server can clean up to, so [[mvcc-and-vacuum]] cannot remove any dead row newer than it, anywhere in the cluster, in any database. A read only idle transaction at repeatable read pins the horizon too, through its snapshot. One at read committed pins nothing at all. From the outside all three look identical, which is why the check is on the age of the state and not on what the session happens to be doing.

Five minutes is the threshold worth defending. It is long enough that no normal web request reaches it and short enough that the bloat has not started.

## Somebody is waiting

The next check is the one your users notice first.

```console runnable
$ (printf 'update hc_rows set v = v + 1 where id = 4500;\n'; sleep 600) | PGAPPNAME=hc-wait psql -q > /dev/null 2>&1 &
```

A second session tries to update the row the first one is holding.

```console runnable
$ until [ "$(psql -tAc "select count(*) from pg_locks where not granted")" = 1 ]; do sleep 0.2; done ; psql -c "select count(*) as waiting from pg_locks where not granted"
 waiting 
---------
       1
(1 row)
```

One ungranted lock. `pg_locks` has a row per lock held or wanted, and `granted` is false only while somebody is waiting for one, so a count of ungranted locks is the cheapest possible measure of contention. On a healthy server it is zero almost every time you look.

A count alone will not tell you what to do, so the check that pages should come with the one that explains.

```console runnable
$ psql -c "select a.application_name as waiter, a.wait_event_type, a.wait_event, b.application_name as blocked_by, b.state as blocker_state from pg_stat_activity a join lateral unnest(pg_blocking_pids(a.pid)) p(pid) on true join pg_stat_activity b on b.pid = p.pid where a.application_name = 'hc-wait'"
 waiter  | wait_event_type |  wait_event   | blocked_by |    blocker_state    
---------+-----------------+---------------+------------+---------------------
 hc-wait | Lock            | transactionid | hc-hold    | idle in transaction
(1 row)
```

[[locking]] introduced `pg_blocking_pids`, and this is where it earns its place: one row naming the waiter, the kind of wait, who is holding it up, and the state of the holder. A blocker whose state is `idle in transaction` is the previous check and this one firing together, which is the single most common two line story in a PostgreSQL incident.

The threshold here is not a count. One waiter for twenty milliseconds is normal on any busy server. The honest check is on the age of the oldest wait, which is why the view below uses the count of waits and the script runs every minute: a wait that is still there a minute later is a wait worth knowing about.

Three sessions are connected now.

```console runnable
$ psql -c "select count(*) as backends from pg_stat_activity where backend_type = 'client backend'"
 backends 
----------
        3
(1 row)
```

## What holds the horizon back

There are exactly three things on a PostgreSQL server that can stop vacuum from cleaning up, and a health check should count all three in one query. The previous section made the first one. Here are the other two.

```console runnable
$ psql -c "begin" -c "insert into hc_rows values (99999, 0)" -c "prepare transaction 'hc_one'"
BEGIN
INSERT 0 1
PREPARE TRANSACTION
```

A prepared transaction is a transaction that has been written to disk and left there, waiting for a commit or a rollback that may never come, which [[transactions]] covers as the two phase commit protocol. It survives a restart. It is invisible in `pg_stat_activity` because it has no session. And it holds the horizon forever.

```console runnable
$ psql -c "select pg_create_physical_replication_slot('hc_spare', true) is not null as slot_created"
 slot_created 
--------------
 t
(1 row)
```

A replication slot is the other one. [[replication]] uses slots so a standby can disconnect for an hour and still find the WAL it missed, which is exactly what makes an abandoned slot dangerous: the server keeps every WAL segment the slot has not consumed, and it keeps the rows the slot's consumer might still need.

All three in one query.

```console runnable
$ psql -c "select 'backends' as source, count(*) from pg_stat_activity where backend_xmin is not null union all select 'prepared transactions', count(*) from pg_prepared_xacts union all select 'inactive slots', count(*) from pg_replication_slots where not active"
        source         | count 
-----------------------+-------
 backends              |     2
 prepared transactions |     1
 inactive slots        |     1
(3 rows)
```

Two backends, because the session running the query has a snapshot of its own while it runs, and the one waiting on the lock has one too. One prepared transaction, one inactive slot.

```console runnable
$ psql -c "select gid, database, owner, age(transaction) > 0 as has_an_xid, prepared < now() as prepared_in_the_past from pg_prepared_xacts"
  gid   | database |  owner  | has_an_xid | prepared_in_the_past 
--------+----------+---------+------------+----------------------
 hc_one | learner  | learner | t          | t
(1 row)
```

The prepared transaction has a transaction id, an owner, a database and a name, and that name is the only way to get rid of it, with `commit prepared` or `rollback prepared`.

```console runnable
$ psql -c "select slot_name, slot_type, active, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) > 0 as retaining_wal from pg_replication_slots"
 slot_name | slot_type | active | retaining_wal 
-----------+-----------+--------+---------------
 hc_spare  | physical  | f      | t
(1 row)
```

The slot is physical, it is not active, and it is holding WAL. On this server that is a few megabytes. On a server where somebody created a slot for a standby that was never built, it is however much WAL the server has written since, and it does not stop until the disk is full.

```console runnable
$ psql -c "select name, setting, unit from pg_settings where name in ('max_slot_wal_keep_size', 'wal_keep_size') order by name"
          name          | setting | unit 
------------------------+---------+------
 max_slot_wal_keep_size | -1      | MB
 wal_keep_size          | 0       | MB
(2 rows)
```

Minus one on `max_slot_wal_keep_size` means no limit, which is the default and the dangerous one. Setting it to a number tells the server to break the slot rather than fill the disk, which is almost always the right trade, and [[durability-and-recovery]] is where that decision belongs.

The threshold on this check is one. Any prepared transaction, any inactive slot, is worth a look.

## The number that stops the server

Everything else in this lesson is about a server that is slow or getting bigger. This one is about a server that stops.

```console runnable
$ psql -c "select max(age(datfrozenxid)) < 1000000 as under_a_million, round(100.0 * max(age(datfrozenxid)) / current_setting('autovacuum_freeze_max_age')::int, 1) as pct_of_the_limit from pg_database"
 under_a_million | pct_of_the_limit 
-----------------+------------------
 t               |              0.1
(1 row)
```

Every transaction id is a thirty two bit number that wraps around, and a row stays visible only while the server can tell that its transaction happened in the past. Vacuum freezes old rows to keep that true, and `age(datfrozenxid)` is how far behind the oldest unfrozen rows in a database are. Here the raw age is under a million and that is a tenth of a per cent of the limit, which is the form the check wants, because the absolute number means nothing without the limit beside it.

```console runnable
$ psql -c "select name, setting from pg_settings where name like '%freeze%' order by name"
                 name                 |  setting  
--------------------------------------+-----------
 autovacuum_freeze_max_age            | 200000000
 autovacuum_multixact_freeze_max_age  | 400000000
 vacuum_freeze_min_age                | 50000000
 vacuum_freeze_table_age              | 150000000
 vacuum_max_eager_freeze_failure_rate | 0.03
 vacuum_multixact_freeze_min_age      | 5000000
 vacuum_multixact_freeze_table_age    | 150000000
(7 rows)
```

Seven settings with `freeze` in the name and only one of them is the check. `autovacuum_freeze_max_age` is the age at which the server starts an autovacuum whatever else you have told it, including on a table with autovacuum disabled. `vacuum_freeze_table_age` is where an ordinary vacuum stops skipping pages. The three multixact settings are the same idea for a different counter, and a thorough check reads `mxid_age(datminmxid)` against them as well.

At seventy five per cent of the limit something is wrong with vacuum, because the emergency autovacuum should have fixed it at a hundred. At a hundred and ninety per cent or so the server refuses new transactions until somebody vacuums it in single user mode, and that is a long and famous outage. Seventy five per cent gives you weeks.

The database wide number hides one thing, which is a single table nobody is vacuuming.

```console runnable
$ psql -c "select c.relname, round(100.0 * age(c.relfrozenxid) / current_setting('autovacuum_freeze_max_age')::int, 1) as pct_of_the_limit from pg_class c where c.relkind in ('r', 'm', 't') order by age(c.relfrozenxid) desc, c.relname limit 3"
     relname     | pct_of_the_limit 
-----------------+------------------
 pg_aggregate    |              0.1
 pg_am           |              0.1
 pg_auth_members |              0.1
(3 rows)
```

Everything on this server is the same age, which is what a cluster that has never been near a freeze looks like, and the ordering among equals is alphabetical only because the query asks for it. On a real server this is where you find the one table with a trigger that errors, or the one nobody can afford to lock.

```console runnable
$ psql -c "select count(*) as relations_over_half from pg_class where relkind in ('r', 'm', 't') and age(relfrozenxid) > current_setting('autovacuum_freeze_max_age')::int / 2"
 relations_over_half 
---------------------
                   0
(1 row)
```

Zero relations past half the limit. That is the per table version of the check, and it is the one worth running, since the database wide figure is a maximum over tables anyway.

## The vacuum backlog

Wraparound is the emergency. The ordinary version is a table filling up with rows nobody can see.

```console runnable
$ psql -c "delete from hc_rows where id <= 4000"
DELETE 4000
```

```console runnable
$ psql -c "select relname, n_live_tup, n_dead_tup, round(100.0 * n_dead_tup / (n_live_tup + n_dead_tup)) as pct_dead, last_autovacuum is null as never_autovacuumed from pg_stat_user_tables where relname = 'hc_rows'"
 relname | n_live_tup | n_dead_tup | pct_dead | never_autovacuumed 
---------+------------+------------+----------+--------------------
 hc_rows |       6000 |       4000 |       40 | t
(1 row)
```

Four thousand dead rows, a table autovacuum has never touched because it was created with autovacuum disabled, and a live estimate that does not match what is in the table, because that estimate is whatever analyze last wrote plus whatever the backends have reported since, and those two race. The percentage is what the check uses, which is the point: a count of dead rows means nothing without the size of the table under it.

```console runnable
$ psql -c "select count(*) as tables_over_the_line from pg_stat_user_tables where n_dead_tup > 1000 and n_dead_tup > 0.2 * greatest(n_live_tup, 1)"
 tables_over_the_line 
----------------------
                    1
(1 row)
```

One table over the line, where the line is two conditions. More than a thousand dead rows, because twenty per cent of a ten row table is two rows and nobody should be woken for that. And more than twenty per cent dead, because a big table with a steady five per cent of dead rows is a healthy table with a working autovacuum.

```console runnable
$ psql -c "select relname, pg_size_pretty(pg_table_size(relid)) as size from pg_stat_user_tables where n_dead_tup > 1000 and n_dead_tup > 0.2 * greatest(n_live_tup, 1) order by relname"
 relname |  size  
---------+--------
 hc_rows | 216 kB
(1 row)
```

The size is there so you can tell whether to care. A table that is two hundred kilobytes and eighty per cent dead is noise. The same ratio on a two hundred gigabyte table is a disk filling up and an index growing at the same time.

The action is not to vacuum it by hand. It is to find out why autovacuum has not, and the usual answers are the horizon check above, a per table setting somebody left behind, or an autovacuum that cannot keep up and needs more workers or a smaller scale factor.

## The counters that need two readings

Four numbers in `pg_stat_database` are worth watching and all four have the same problem.

```console runnable
$ psql -c "select deadlocks, temp_files, temp_bytes, checksum_failures from pg_stat_database where datname = current_database()"
 deadlocks | temp_files | temp_bytes | checksum_failures 
-----------+------------+------------+-------------------
         0 |          0 |          0 |                 0
(1 row)
```

All zero, because the counters were reset at the start of this lesson. Deadlocks, temporary files, and checksum failures are all cumulative since that reset, and a cumulative counter cannot answer the question a health check asks, which is whether something is happening now.

The fix is to keep your own previous reading.

```console runnable
$ psql -c "create table hc_prev as select deadlocks, temp_files, now() as taken_at from pg_stat_database where datname = current_database()"
SELECT 1
```

```console runnable
$ psql -q -c "set work_mem = '64kB'" -c "select count(*) from (select g from generate_series(1, 200000) g order by g desc) s" ; psql -c "select d.temp_files - p.temp_files as temp_files_since, d.deadlocks - p.deadlocks as deadlocks_since from pg_stat_database d, hc_prev p where d.datname = current_database()"
 count  
--------
 200000
(1 row)

 temp_files_since | deadlocks_since 
------------------+-----------------
                2 |               0
(1 row)
```

A sort that does not fit in `work_mem` wrote two files, and the difference between the two readings is two. That is the whole technique: read the counters, store them, compare them to the last stored reading, and alert on the difference. A monitoring system that scrapes these views every minute is doing exactly this, which is why the right answer for most people is to let it.

The one view that records anything about the window is not much help either.

```console runnable
$ psql -c "select stats_reset is not null as there_is_a_reset_time, stats_reset < now() as in_the_past from pg_stat_database where datname = current_database()"
 there_is_a_reset_time | in_the_past 
-----------------------+-------------
 t                     | t
(1 row)
```

There is a reset time and it is in the past, and that is all it tells you. It says when somebody last cleared the counters, not how long they have been accumulating, and nothing in either view records what happened in between. If nothing ever reset them, it is the time the database was created.

Checksum failures are the exception to all of this. They are cumulative too, but any value above zero at any time is a page, because it means the server read a page from disk whose contents did not match its checksum. The action is to stop writing to that server and go and read [[backup-and-restore]].

## Space

Two of the three space questions can be answered in SQL and the important one cannot.

```console runnable
$ psql -c "select pg_database_size(current_database()) > 1024 ^ 3 as over_a_gigabyte, (select count(*) > 0 from pg_ls_waldir()) as wal_segments_exist, (select sum(size) > 0 from pg_ls_waldir()) as wal_has_bytes"
 over_a_gigabyte | wal_segments_exist | wal_has_bytes 
-----------------+--------------------+---------------
 t               | t                  | t
(1 row)
```

The database is over a gigabyte, there are WAL segments, and they have bytes in them. None of that is a check, because none of it has a threshold that means anything on its own; a database getting bigger is what a working database does.

```console runnable
$ psql -c "select name, setting, unit from pg_settings where name in ('max_wal_size', 'min_wal_size', 'checkpoint_timeout') order by name"
        name        | setting | unit 
--------------------+---------+------
 checkpoint_timeout | 300     | s
 max_wal_size       | 1024    | MB
 min_wal_size       | 80      | MB
(3 rows)
```

`max_wal_size` is a target rather than a limit, so a WAL directory somewhat over a gigabyte is normal and one at ten times that is the slot check above firing in slow motion.

The check that matters is the one SQL cannot answer.

```console runnable
$ [ "$(df -BG --output=avail /var/lib/postgresql | tr -dc 0-9)" -gt 10 ] && echo "more than 10G free where the data directory lives"
more than 10G free where the data directory lives
```

Nothing inside the server knows how much room is left on the filesystem, which is why the wrapper script below has a line of shell in it. A PostgreSQL server that runs out of disk does not degrade. It panics and shuts down, and if it was the WAL filesystem that filled, starting it again is a careful operation rather than a command.

While the subject is WAL, one counter worth watching is how checkpoints are being triggered.

```console runnable
$ psql -q -c "select pg_stat_reset_shared('checkpointer')" ; psql -c "select num_timed, num_requested, num_done from pg_stat_checkpointer"
 pg_stat_reset_shared 
----------------------
 
(1 row)

 num_timed | num_requested | num_done 
-----------+---------------+----------
         0 |             0 |        0
(1 row)
```

```console runnable
$ psql -c "checkpoint" ; psql -c "select num_timed, num_requested, num_done from pg_stat_checkpointer"
CHECKPOINT
 num_timed | num_requested | num_done 
-----------+---------------+----------
         0 |             1 |        1
(1 row)
```

A checkpoint by hand counts as requested rather than timed. On a running server you want the timed ones to dominate, because a server doing many requested checkpoints is filling `max_wal_size` faster than `checkpoint_timeout` expects, and that is a tuning signal rather than an emergency. It is on a dashboard, not in a page.

## One query

Ten checks, each of them a small query with a threshold. Put them in a view and the whole health check becomes one statement that any client can run.

```console runnable
$ psql -c "create view health as with t as (select coalesce(current_setting('health.max_xact_seconds', true), '300')::int as xact_s, coalesce(current_setting('health.max_conn_pct', true), '80')::int as conn_pct), conns as (select count(*) as n, current_setting('max_connections')::int as cap from pg_stat_activity where backend_type = 'client backend'), xacts as (select count(*) filter (where now() - xact_start > (select xact_s from t) * interval '1 s') as old_n, count(*) filter (where state = 'idle in transaction' and now() - state_change > (select xact_s from t) * interval '1 s') as idle_n from pg_stat_activity where backend_type = 'client backend'), waits as (select count(*) as n from pg_locks where not granted), frozen as (select max(age(datfrozenxid)) as oldest, current_setting('autovacuum_freeze_max_age')::int as cap from pg_database), horizon as (select (select count(*) from pg_prepared_xacts) as prepared, (select count(*) from pg_replication_slots where not active) as slots), backlog as (select count(*) as n from pg_stat_user_tables where n_dead_tup > 1000 and n_dead_tup > 0.2 * greatest(n_live_tup, 1)), fails as (select coalesce(sum(checksum_failures), 0) as n from pg_stat_database) select * from (select 'connections' as item, case when conns.n * 100 > conns.cap * (select conn_pct from t) then 'WARN' else 'ok' end as status, conns.n || ' of ' || conns.cap as detail from conns union all select 'long transactions', case when old_n > 0 then 'WARN' else 'ok' end, old_n || ' over ' || (select xact_s from t) || ' s' from xacts union all select 'idle in transaction', case when idle_n > 0 then 'WARN' else 'ok' end, idle_n || ' over ' || (select xact_s from t) || ' s' from xacts union all select 'lock waits', case when waits.n > 0 then 'WARN' else 'ok' end, waits.n || ' waiting' from waits union all select 'wraparound', case when oldest > cap * 0.75 then 'WARN' else 'ok' end, round(100.0 * oldest / cap, 1) || '% of ' || cap from frozen union all select 'horizon holders', case when prepared + slots > 0 then 'WARN' else 'ok' end, prepared || ' prepared, ' || slots || ' inactive' from horizon union all select 'vacuum backlog', case when backlog.n > 0 then 'WARN' else 'ok' end, backlog.n || ' over 20% dead' from backlog union all select 'checksum failures', case when fails.n > 0 then 'CRIT' else 'ok' end, fails.n::text from fails) h order by case status when 'CRIT' then 0 when 'WARN' then 1 else 2 end, item"
CREATE VIEW
```

Three things about that definition are worth saying out loud.

It is one statement, so it is one round trip and one consistent moment. Running ten separate queries from a script gives you ten moments and ten chances for the script to die halfway through.

Every row has the same three columns: what was checked, a status, and a short detail. A check that returns a number leaves the thresholds in whatever reads it, which means two different dashboards disagreeing about whether the server is healthy.

The two time thresholds are read from settings with a default, using the two argument form of `current_setting` that returns null instead of erroring when the setting does not exist. That is what makes the view testable without editing it.

```console runnable
$ psql -c "table health"
        item         | status |         detail         
---------------------+--------+------------------------
 horizon holders     | WARN   | 1 prepared, 1 inactive
 lock waits          | WARN   | 1 waiting
 vacuum backlog      | WARN   | 1 over 20% dead
 checksum failures   | ok     | 0
 connections         | ok     | 3 of 100
 idle in transaction | ok     | 0 over 300 s
 long transactions   | ok     | 0 over 300 s
 wraparound          | ok     | 0.1% of 200000000
(8 rows)
```

Three of the eight rows are over their line, which is exactly the mess the lesson has been making: a prepared transaction and a slot holding the horizon, a session waiting on a lock, and a table that is forty per cent dead. The other rows are the ones that were never in trouble, and `wraparound` is reporting a tenth of a per cent of the limit.

The two transaction checks say `ok` because their threshold is five minutes and the sleeper has been there for about one. Lowering the threshold for the length of one session is what the setting is for.

```console runnable
$ psql -c "set health.max_xact_seconds = 3" -c "table health"
SET
        item         | status |         detail         
---------------------+--------+------------------------
 horizon holders     | WARN   | 1 prepared, 1 inactive
 idle in transaction | WARN   | 1 over 3 s
 lock waits          | WARN   | 1 waiting
 long transactions   | WARN   | 1 over 3 s
 vacuum backlog      | WARN   | 1 over 20% dead
 checksum failures   | ok     | 0
 connections         | ok     | 3 of 100
 wraparound          | ok     | 0.1% of 200000000
(8 rows)
```

Now five rows are over the line, the two detail strings say what the threshold was, and nothing about the view changed. That is how you test a health check: not by waiting for an incident, but by making the condition and moving the line.

For a script, the whole answer is one word, so the right output format is the one with no decoration.

```console runnable
$ psql -tAq -c "table health" | grep -v "|ok|"
horizon holders|WARN|1 prepared, 1 inactive
lock waits|WARN|1 waiting
vacuum backlog|WARN|1 over 20% dead
```

```console runnable
$ psql -tAq -c "table health" | grep -cv "|ok|"
3
```

Three lines and a count of three. That count is the entire interface between this view and whatever is going to page somebody.

The thresholds that are not settings live in the definition, where the server keeps them.

```console runnable
$ psql -tAc "select pg_get_viewdef('health'::regclass, true)" | grep -nE "max_xact_seconds|max_conn_pct|0.75|1000"
2:         SELECT COALESCE(current_setting('health.max_xact_seconds'::text, true), '300'::text)::integer AS xact_s,
3:            COALESCE(current_setting('health.max_conn_pct'::text, true), '80'::text)::integer AS conn_pct
33:          WHERE pg_stat_user_tables.n_dead_tup > 1000 AND pg_stat_user_tables.n_dead_tup::numeric > (0.2 * GREATEST(pg_stat_user_tables.n_live_tup, 1::bigint)::numeric)
78:                    WHEN frozen.oldest::numeric > (frozen.cap::numeric * 0.75) THEN 'WARN'::text
```

Two of them are the settings with their defaults, one is the dead row rule, and one is the wraparound fraction. Anybody with access to this database can read exactly what the check means, which is more than can be said for a threshold typed into a monitoring web interface two years ago by somebody who has left.

The settings themselves belong to the database, not to your session.

```console runnable
$ psql -c "alter database learner set health.max_xact_seconds = 300"
ALTER DATABASE
```

```console runnable
$ psql -c "show health.max_xact_seconds" -c "select unnest(setconfig) as database_setting from pg_db_role_setting where setdatabase = (select oid from pg_database where datname = current_database())"
 health.max_xact_seconds 
-------------------------
 300
(1 row)

      database_setting       
-----------------------------
 health.max_xact_seconds=300
(1 row)
```

`show` reads it back and `pg_db_role_setting` is where it is kept, so every connection to this database gets the same thresholds without a single line of configuration outside the server. A custom setting has a dot in its name, which is what tells the server not to reject it as a typo.

## Clean it up and read it again

A health check is only convincing if it goes quiet when the problem goes away.

```console runnable
$ psql -c "rollback prepared 'hc_one'" ; psql -c "select pg_drop_replication_slot('hc_spare')"
ROLLBACK PREPARED
 pg_drop_replication_slot 
--------------------------
 
(1 row)
```

```console runnable
$ psql -c "select count(pg_terminate_backend(pid)) as stopped from pg_stat_activity where application_name like 'hc-%'" ; pkill -x -f "sleep 600"
 stopped 
---------
       2
(1 row)
```

```console runnable
$ psql -c "vacuum (analyze) hc_rows" ; psql -c "select n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'hc_rows'"
VACUUM
 n_live_tup | n_dead_tup 
------------+------------
       1000 |          0
(1 row)
```

The prepared transaction is rolled back, the slot is dropped, the two sleeping sessions are terminated, and the dead rows are vacuumed away. The table is back to a thousand live rows and none dead.

```console runnable
$ psql -c "table health"
        item         | status |         detail         
---------------------+--------+------------------------
 checksum failures   | ok     | 0
 connections         | ok     | 1 of 100
 horizon holders     | ok     | 0 prepared, 0 inactive
 idle in transaction | ok     | 0 over 300 s
 lock waits          | ok     | 0 waiting
 long transactions   | ok     | 0 over 300 s
 vacuum backlog      | ok     | 0 over 20% dead
 wraparound          | ok     | 0.1% of 200000000
(8 rows)
```

```console runnable
$ psql -tAq -c "table health" | grep -cv "|ok|"
0
```

Eight rows, every one of them `ok`, and a count of zero. On a server that is actually healthy this is what the check costs you to look at, and the lesson's point is that it fits in eight lines.

## The wrapper

The view answers the question. Something has to ask it every minute, add the one check SQL cannot make, and turn the answer into an exit code.

```console runnable
$ cd /home/learner/lab/hc-probe && printf '%s\n' 'pg_isready -q || { echo "CRIT: not accepting connections"; exit 2; }' 'FREE=$(df -BG --output=avail /var/lib/postgresql | tr -dc 0-9)' '[ "$FREE" -lt 10 ] && { echo "CRIT: only ${FREE}G free where the data lives"; exit 2; }' 'BAD=$(psql -tAqX -c "table health" | grep -cv "|ok|")' '[ "$BAD" -gt 0 ] && { psql -tAqX -c "table health" | grep -v "|ok|"; echo "WARN: $BAD checks over the line"; exit 1; }' 'echo "OK: every check under its threshold"' > health.sh ; cat health.sh
pg_isready -q || { echo "CRIT: not accepting connections"; exit 2; }
FREE=$(df -BG --output=avail /var/lib/postgresql | tr -dc 0-9)
[ "$FREE" -lt 10 ] && { echo "CRIT: only ${FREE}G free where the data lives"; exit 2; }
BAD=$(psql -tAqX -c "table health" | grep -cv "|ok|")
[ "$BAD" -gt 0 ] && { psql -tAqX -c "table health" | grep -v "|ok|"; echo "WARN: $BAD checks over the line"; exit 1; }
echo "OK: every check under its threshold"
```

Six lines. The first is `pg_isready`, because a health script whose first act is to connect has nothing to say about a server that is down. The second and third are the disk, which is the check that has to live outside the database. The fourth counts the rows in the view that are not `ok`, using the unaligned tuples-only output and a `grep -c -v` so no SQL has to be written twice. The fifth prints those rows and exits one. The last says everything is fine.

The exit codes are not arbitrary. Nagios set this convention decades ago and almost every monitoring system since has followed it: zero is fine, one is a warning, two is critical. Choosing them means this script can be dropped into whatever is already running without a line of glue.

```console runnable
$ cd /home/learner/lab/hc-probe && sh health.sh ; echo "exit code $?"
OK: every check under its threshold
exit code 0
```

Now break something and run it again.

```console runnable
$ cd /home/learner/lab/hc-probe && psql -tAqc "select pg_create_physical_replication_slot('hc_spare', true)" > /dev/null ; sh health.sh ; echo "exit code $?"
horizon holders|WARN|0 prepared, 1 inactive
WARN: 1 checks over the line
exit code 1
```

One line naming what is wrong, one line counting, exit code one. That is the whole output a monitoring system needs, and it is also exactly what you want to read at four in the morning.

```console runnable
$ cd /home/learner/lab/hc-probe && psql -tAqc "select pg_drop_replication_slot('hc_spare')" > /dev/null ; sh health.sh ; echo "exit code $?"
OK: every check under its threshold
exit code 0
```

Drop the slot and it is quiet again. A check that cannot go back to quiet is a check nobody will trust twice.

What is deliberately missing from those six lines is anything that decides who to wake, how often to repeat, or whether this is the third time tonight. That is the monitoring system's job and it is good at it. The script's job is to answer one question with one exit code.

## What not to page on

Three numbers that look like health checks and are not. Each of them is in every tuning guide, and none of them belongs in the script above.

```console runnable
$ psql -c "select round(100.0 * sum(blks_hit) / nullif(sum(blks_hit + blks_read), 0)) > 90 as hit_ratio_over_90 from pg_stat_database"
 hit_ratio_over_90 
-------------------
 t
(1 row)
```

The cache hit ratio, which the lesson on cache and I/O statistics measured at length: it is cumulative since the last reset, so it climbs towards a hundred the longer the server runs however badly it is behaving, and a read that misses shared buffers has usually come from the operating system's cache anyway. It is a number for a graph you look at while tuning, not a threshold.

```console runnable
$ psql -c "select count(*) > 0 as some_index_has_no_scans from pg_stat_user_indexes where idx_scan = 0"
 some_index_has_no_scans 
-------------------------
 t
(1 row)
```

Indexes with no scans. True on almost every server, and the lesson on table and index usage spent a section on why: an index with no scans may be enforcing a unique constraint, may be the parent side of a foreign key, or may simply have been reset an hour ago. Paging on this wakes somebody up to tell them the counters are young.

```console runnable
$ psql -c "select count(*) as standbys from pg_stat_replication"
 standbys 
----------
        0
(1 row)
```

Replication lag belongs in this category only on a server with no standbys, which this one is. On a server with standbys it is one of the most important checks there is, read from this view as the difference between the sent and the replayed position, and [[replication]] is where the thresholds live. The rule is that a check which is critical on one server and meaningless on another has to be configured per server rather than shipped on by default.

## Is the data sound

One check sits outside every other category, because it is the only one that can tell you the storage is lying to you.

```console runnable
$ psql -c "select bt_index_check('hc_rows_pkey'::regclass)"
 bt_index_check 
----------------
 
(1 row)
```

`bt_index_check` from the amcheck extension walks a B-tree and verifies that it is internally consistent and agrees with the table. It returns nothing at all when the index is sound, and raises an error naming the page when it is not. The reason it is not in the script above is the cost.

```console runnable
$ psql -c "select count(*) as indexes_in_this_database from pg_index i join pg_class c on c.oid = i.indrelid join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public'"
 indexes_in_this_database 
--------------------------
                      600
(1 row)
```

Six hundred indexes in this one schema, most of them the catalog's. Checking all of them means reading every index page, which on a real server means reading the whole database through the cache that everything else is trying to use. The heavier form, `bt_index_parent_check`, also takes a lock that blocks writes.

So this is a check you schedule rather than poll: a handful of indexes a night, in the quiet hour, with the result mailed rather than paged. What makes it worth scheduling at all is that it finds the one class of problem no other check in the lesson can, which is an index that has silently stopped matching its table after a storage fault or a bad upgrade, and [[the-other-index-types]] is where the other access methods' own checkers live.

With the index count read, the setting from the top of the lesson goes back where it was.

```console runnable
$ psql -q -c "alter system reset max_prepared_transactions" && sudo pg_ctlcluster 18 main restart && until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; psql -tAc "show max_prepared_transactions"
0
```

A server that does not use two phase commit should not have `max_prepared_transactions` on, for exactly the reason the horizon section gave: it is a way for a transaction nobody remembers to hold the whole cluster's cleanup hostage across restarts.

## MySQL

MySQL's health check has the same shape and reads from different places, so the interesting part is which numbers move.

```console runnable
$ mysqladmin ping ; echo "exit code $?"
mysqld is alive
exit code 0
```

`mysqladmin ping` is `pg_isready` with a cheerier message, and the exit code is the part that matters. It answers even when the server is too busy to run a query, which makes it the right first line of a MySQL health script for exactly the same reason.

```console runnable
$ mysql learner -e "create table hc_m(id int primary key, v int) engine = innodb; insert into hc_m values (1, 0), (2, 0)" ; mysql learner -e "select count(*) as rows_in_hc_m from hc_m"
rows_in_hc_m
2
```

```console runnable
$ (printf 'start transaction;\nupdate hc_m set v = v + 1 where id = 1;\n'; sleep 600) | mysql learner > /dev/null 2>&1 &
```

```console runnable
$ until [ "$(mysql -N -e "select count(*) from information_schema.innodb_trx")" = 1 ]; do sleep 0.2; done ; (printf 'update hc_m set v = v + 1 where id = 1;\n'; sleep 600) | mysql learner > /dev/null 2>&1 &
```

A table, a session holding a row, and a second session waiting for it.

```console runnable
$ until [ "$(mysql -N -e "select count(*) from information_schema.innodb_trx")" = 2 ]; do sleep 0.2; done ; mysql learner -e "select trx_state, trx_rows_locked, ifnull(trx_query, 'none') as query from information_schema.innodb_trx order by trx_state"
trx_state	trx_rows_locked	query
LOCK WAIT	1	update hc_m set v = v + 1 where id = 1
RUNNING	1	none
```

`information_schema.innodb_trx` is the closest thing MySQL has to `pg_stat_activity` crossed with `pg_locks`. One transaction is in `LOCK WAIT` with the statement it is stuck on, the other is `RUNNING` with no statement at all, which is MySQL's way of saying it is sitting at a prompt inside an open transaction. Each has one row locked. That is the same two row answer the PostgreSQL section produced, from one table instead of three.

The whole check in one query looks like this.

```console runnable
$ mysql learner -e "with s as (select variable_name n, variable_value v from performance_schema.global_status) select 'connections' as item, case when (select v from s where n = 'Threads_connected') * 100 > @@max_connections * 80 then 'WARN' else 'ok' end as status, concat((select v from s where n = 'Threads_connected'), ' of ', @@max_connections) as detail union all select 'refused at the limit', case when (select v from s where n = 'Connection_errors_max_connections') > 0 then 'WARN' else 'ok' end, (select v from s where n = 'Connection_errors_max_connections') union all select 'aborted connects', case when (select v from s where n = 'Aborted_connects') > 0 then 'WARN' else 'ok' end, (select v from s where n = 'Aborted_connects') union all select 'row lock waits now', case when (select v from s where n = 'Innodb_row_lock_current_waits') > 0 then 'WARN' else 'ok' end, (select v from s where n = 'Innodb_row_lock_current_waits') union all select 'transactions over 300 s', case when (select count(*) from information_schema.innodb_trx where timestampdiff(second, trx_started, now()) > 300) > 0 then 'WARN' else 'ok' end, cast((select count(*) from information_schema.innodb_trx where timestampdiff(second, trx_started, now()) > 300) as char) union all select 'history list', case when (select count from information_schema.innodb_metrics where name = 'trx_rseg_history_len') > 10000 then 'WARN' else 'ok' end, (select case when count > 10000 then 'over 10000' else 'under 10000' end from information_schema.innodb_metrics where name = 'trx_rseg_history_len')"
item	status	detail
connections	ok	3 of 151
refused at the limit	WARN	7
aborted connects	WARN	16
row lock waits now	WARN	1
transactions over 300 s	ok	0
history list	ok	under 10000
```

Six rows, and the two `WARN`s are the lesson in the section. `Connection_errors_max_connections` is seven and `Aborted_connects` is sixteen, which sounds alarming and is not: both are cumulative since the server started, and nothing in MySQL resets them. Those sixteen aborted connects are this course's earlier lessons.

That is the same trap as the PostgreSQL counters, with one more turn of the screw, because `pg_stat_reset()` at least exists. A MySQL health check on any of the `global_status` counters must store its previous reading and compare, and a threshold of greater than zero on a counter that only ever grows is a check that fires once and then never goes quiet.

The rows that are honest in that query are the three computed from current state rather than from history: the connection count against `max_connections`, `Innodb_row_lock_current_waits`, which is a gauge of waits happening right now, and the count of transactions older than three hundred seconds, which is the long transaction check from the PostgreSQL section written against `innodb_trx`.

The history list length is MySQL's version of the vacuum backlog, since it counts undo log records that cannot be purged yet, and the usual reason it grows is the usual reason dead rows pile up in PostgreSQL, which is a transaction somebody left open.

```console runnable
$ mysql -e "select status, count(*) as metrics from information_schema.innodb_metrics group by status order by status"
status	metrics
disabled	242
enabled	72
```

MySQL's other source is `information_schema.innodb_metrics`, which has over three hundred counters of which most are off. A health check reading a metric has to check that the metric is enabled, because a disabled counter is not an error and returns a row.

```console runnable
$ mysql -e "select name, count, status from information_schema.innodb_metrics where name = 'lock_deadlocks'"
name	count	status
lock_deadlocks	17	enabled
```

Deadlocks are one of the enabled ones, counted cumulatively like everything else here.

```console runnable
$ mysql -e "show replica status" ; echo "exit code $?"
exit code 0
```

`show replica status` returns nothing on a server that is not a replica, with a successful exit code. That is worth knowing because the natural way to write a lag check is to read a column of that result, and on a primary there is no result to read, which makes a naive script fail rather than report.

```console runnable
$ mysqladmin kill "$(mysql -N -e "select group_concat(id) from information_schema.processlist where user = 'learner' and id <> connection_id()")" ; pkill -x -f "sleep 600" ; until [ "$(mysql -N -e "select count(*) from information_schema.innodb_trx")" = 0 ]; do sleep 0.2; done ; mysql learner -e "select count(*) as transactions_left from information_schema.innodb_trx"
transactions_left
0
```

```console runnable
$ mysql learner -e "drop table hc_m"
```

Cleaned up.

## SQLite

SQLite has no server, so eight of the ten checks have nothing to run against. What it has instead is the one check none of the servers can offer, which is a verification of the entire database in one statement.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "pragma integrity_check"
ok
```

`integrity_check` reads every page, verifies every index against its table, checks every constraint it can, and prints `ok`. That is amcheck for the whole file. It is possible here and impossible on a server because the file is a few megabytes and nobody else is using it, and the same property that makes SQLite easy to check makes it a database you have to check yourself, since nothing is running in the background to notice.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "pragma quick_check"
ok
```

`quick_check` is the same thing without the index-to-table comparison, which makes it much faster and still catches a corrupted page. On a large file it is the one to run often, with the full check kept for occasionally.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "pragma foreign_key_check"
```

Foreign keys are their own check, and they need to be, because SQLite enforces them only when you ask it to.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "pragma foreign_keys = off; insert into c values (99999, 42424242); pragma foreign_key_check"
c|99999|t|0
```

With `foreign_keys` off, a row pointing at a parent that does not exist goes in without complaint, and `foreign_key_check` then reports it as the table, the rowid, the parent table and which key. That is the check for any SQLite file written by a program that did not turn foreign keys on, which is the default and therefore most of them.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "delete from c where id = 99999; pragma foreign_key_check" ; echo "and nothing is wrong again"
and nothing is wrong again
```

The space checks are pragmas rather than queries.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "pragma page_count; pragma freelist_count; pragma page_size"
5576
0
4096
```

Five and a half thousand pages of four kilobytes, with nothing on the free list. Page count times page size is the file's size, and the free list is the part of it that is empty.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "delete from t where id > 10000" ; sqlite3 hc.db "select 'pages: ' || (select * from pragma_page_count()) || ', free: ' || (select * from pragma_freelist_count())"
pages: 5576, free: 4455
```

Deleting most of the rows does not make the file smaller. The pages go on the free list, which is what a growing free list means: a file that is mostly empty and will not shrink on its own.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "vacuum" ; sqlite3 hc.db "select 'pages: ' || (select * from pragma_page_count()) || ', free: ' || (select * from pragma_freelist_count())"
pages: 1121, free: 0
```

`vacuum` rewrites the file and the free list goes to nothing. The check worth having is the ratio of the two numbers, because a file that is eighty per cent free list is a file that needs a vacuum, and on a file this size that is a second of work rather than the careful operation [[large-tables]] describes for a server.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "pragma journal_mode = wal"
wal
```

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db ".output /dev/null" "pragma wal_autocheckpoint = 0" "insert into t select value + 200000, hex(randomblob(200)) from generate_series(1, 5000)" ".output stdout" ".shell wc -c < hc.db-wal"
2315472
```

In write-ahead log mode there is a second file, and it is the SQLite check closest to a server's. A WAL that keeps growing means something is stopping the checkpoints, usually a long lived read transaction, and a reader that never finishes pins the WAL the same way an old transaction pins the horizon.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "pragma wal_checkpoint(truncate)"
0|0|0
```

```console runnable
$ cd /home/learner/lab/hc-probe && [ -f hc.db-wal ] && echo "the WAL file is still here" || echo "the WAL file goes when the last connection closes"
the WAL file goes when the last connection closes
```

Three zeros mean the checkpoint succeeded, no frames were left, and the file was truncated. The WAL file itself is then gone, because SQLite deletes it when the last connection closes.

```console runnable
$ cd /home/learner/lab/hc-probe && sqlite3 hc.db "pragma application_id; pragma user_version; pragma journal_mode"
0
0
wal
```

Two more pragmas are worth putting in a check for a file your program owns. `application_id` and `user_version` are two integers in the header that SQLite never touches, so a program can stamp its own identity and schema version there, and a health check that reads a file it does not recognise can say so instead of guessing. And `journal_mode` is worth asserting, because a file that was supposed to be in WAL mode and is not has usually been copied by something that did not know to copy its WAL alongside it.

```console runnable
$ cd /home/learner/lab/hc-probe && B=$(date +%s%N) ; sqlite3 hc.db "pragma integrity_check" > /dev/null ; E=$(date +%s%N) ; [ $(( (E - B) / 1000000 )) -lt 200 ] && echo "integrity_check over the whole file finished in under 200 ms"
integrity_check over the whole file finished in under 200 ms
```

That is the last measurement in the module, and it is the one that explains why all of this is so different. Checking an entire SQLite database costs less time than a single PostgreSQL connection, which is why SQLite's health check is a cron entry and a server's is a view, a script and a monitoring system.

## What to remember

A check belongs in a health check only if it has a cheap number, a threshold you can defend out loud, and an action for whoever reads it.

`pg_isready` goes first, because its exit code answers when nothing else can: zero is up, two is nothing listening.

Count connections from `pg_stat_activity` filtered to client backends, and warn at eighty per cent of `max_connections`, not a hundred, because the last three are reserved for the superuser who has to come and look.

Count transactions older than five minutes and sessions idle in a transaction older than five minutes as two separate checks, because a long query is sometimes fine and a long idle transaction never is.

Count ungranted rows in `pg_locks` for contention, and report `pg_blocking_pids` beside it so the page says who is blocking as well as who is stuck.

Three things hold the xmin horizon and a health check counts all three: old transactions, prepared transactions in `pg_prepared_xacts`, and inactive slots in `pg_replication_slots`.

`age(datfrozenxid)` against `autovacuum_freeze_max_age` is the only check here whose consequence is the server refusing to work, so it is the one to warn on early, at seventy five per cent.

The vacuum backlog needs both conditions, more than a thousand dead rows and more than twenty per cent dead, because a percentage on a tiny table is noise and a count on a huge one is normal.

Deadlocks, temporary files and conflicts are cumulative, so they need a stored previous reading and a difference; checksum failures are the exception, where any value above zero is a page.

Free disk space cannot be read from inside the server, which is why the health check is a script with SQL in it rather than SQL alone.

Put every check in one view returning `item`, `status` and `detail`, keep the thresholds in the definition and in settings read with the two argument `current_setting`, and the whole thing becomes `table health` plus a `grep -c -v` for the count of rows that are not `ok`.

Exit zero, one and two, because that is the convention every monitoring system already understands.

The cache hit ratio, indexes with no scans and replication lag on a server with no standbys all look like health checks and are not.

`bt_index_check` is the only check that finds an index that has silently stopped matching its table, and it is too expensive to poll, so schedule it.

MySQL answers the same questions from `global_status`, `innodb_trx` and `innodb_metrics`, where the gauges are honest and the counters are cumulative with no reset at all.

SQLite has no server to check and one statement that checks everything, so `integrity_check`, `foreign_key_check` and the free list ratio are its health check, and running them is your job because nothing else is running.

```quiz
id: hk-q1
question: Why does a health check run pg_isready before it runs any query?
options:
  - text: Because it can answer when the server cannot run a query at all, and its exit code separates a server that refused from an address where nothing is listening.
    correct: true
  - text: Because it is faster than a query, so the check finishes sooner.
    why: It is cheap, but speed is not the point. A query against a working server would also be fast. The point is what it can still answer when the server is not working.
  - text: Because it reports the recovery state, which decides what the other checks mean.
    why: That comes from pg_is_in_recovery inside a query. pg_isready reports only whether the server accepted a connection.
  - text: Because it resets the statistics so the checks that follow start from zero.
    why: It resets nothing. It connects, says hello and hangs up.
explain: Zero means the server answered, two means nothing answered at that address, and leading with it stops a health check from reporting eight failed queries when the real news is that the server is down.
```

```quiz
id: hk-q2
question: Why warn at eighty per cent of max_connections rather than at a hundred?
options:
  - text: Because the last few slots are reserved for superusers, and if they are gone nobody can connect to find out what went wrong.
    correct: true
  - text: Because the server starts refusing connections at eighty per cent anyway.
    why: It refuses at the limit, not before it. Eighty per cent is a choice about warning early, not about where the server stops.
  - text: Because connections above eighty per cent of the limit are slower than the ones below it.
    why: A connection costs what it costs wherever it is in the count. Nothing changes at eighty per cent except how much room is left.
  - text: Because max_connections can be raised while the server runs, and eighty per cent leaves time for the reload.
    why: It has the postmaster context, so raising it needs a restart. That is another reason not to plan on raising it during an incident.
explain: superuser_reserved_connections and reserved_connections keep a few slots back, and a check that fires only when they are gone fires when you have already lost the ability to look.
```

```quiz
id: hk-q3
question: A session is idle in transaction and has written a row. Its backend_xid is set and its backend_xmin is null. What does it hold?
options:
  - text: Its own transaction id, which pins the oldest id vacuum can clean up to across the whole cluster, even though it is holding no snapshot.
    correct: true
  - text: Nothing, because a null backend_xmin means it is not holding back the horizon.
    why: The xmin column is about the snapshot. A running transaction id pins the horizon on its own, which is why the check is on the age of the state rather than on which columns are set.
  - text: A snapshot of the database as it was when the transaction began, which is what the null means.
    why: A null means there is no snapshot. At read committed the snapshot is released at the end of each statement.
  - text: Only the row locks from its update, which block other writers to those rows and nothing else.
    why: It holds those too, and they are the lock wait check. The horizon is the more expensive thing it is holding.
explain: A read committed session that has written holds an xid and no snapshot, a repeatable read session that has only read holds a snapshot and no xid, and a read committed session that has only read holds neither, which is why the check measures how long the state has lasted rather than trying to be clever.
```

```quiz
id: hk-q4
question: Which three things does a horizon check count, and why count all three in one query?
options:
  - text: Old transactions, prepared transactions and inactive replication slots, because each one on its own stops vacuum from cleaning up anywhere in the cluster.
    correct: true
  - text: Old transactions, lock waits and dead rows, because those are the three symptoms of bloat.
    why: Lock waits and dead rows are their own checks. Dead rows are the consequence of the horizon being held, not a cause of it.
  - text: Replication slots, standbys and WAL segments, because all three are about what the server must keep.
    why: A standby that is connected and keeping up holds nothing back. The slot is what holds, and only while it is inactive or behind.
  - text: Autovacuum workers, freeze ages and the dead row estimate, because those are what vacuum reads.
    why: Those describe vacuum's own work. The horizon is about what it is forbidden to remove.
explain: A prepared transaction survives a restart and has no session, and an inactive slot keeps WAL as well as rows, so a check that only looks at pg_stat_activity misses two of the three.
```

```quiz
id: hk-q5
question: Why is the wraparound check the one to warn on earliest, at seventy five per cent of autovacuum_freeze_max_age?
options:
  - text: Because the consequence at the far end is the server refusing new transactions until somebody vacuums it offline, and at seventy five per cent there are still weeks of room.
    correct: true
  - text: Because performance degrades steadily as the age rises, so seventy five per cent is where queries start slowing down.
    why: Nothing slows down as the age rises. The number is fine until it is nearly fatal, which is exactly why the warning has to be early.
  - text: Because autovacuum stops working entirely once the age passes the setting.
    why: The setting is where autovacuum starts a freeze whatever else it has been told, including on a table with autovacuum turned off. It is a floor on action, not a ceiling.
  - text: Because the transaction id counter cannot be reset without reinitializing the cluster.
    why: Freezing rows is what moves the age back down, and vacuum does it as ordinary work. The emergency is running out of room before that happens.
explain: Every other check in the lesson is about a server that is slow or growing. This one is about a server that stops, which is worth weeks of notice.
```

```quiz
id: hk-q6
question: Why does the vacuum backlog check require both more than a thousand dead rows and more than twenty per cent dead?
options:
  - text: Because a percentage alone fires on tiny tables where a handful of dead rows is most of the table, and a count alone fires on large tables where a steady fraction of dead rows is healthy.
    correct: true
  - text: Because n_dead_tup is only accurate above a thousand rows.
    why: It is an estimate maintained by the backends and corrected by vacuum, and its accuracy does not depend on crossing a thousand.
  - text: Because autovacuum uses the same two conditions, so the check has to match it exactly.
    why: Autovacuum uses a threshold plus a scale factor, which is the same idea, but the point of the two conditions here is to avoid waking somebody for noise.
  - text: Because a table under a thousand rows cannot be vacuumed.
    why: Any table can be vacuumed. A small one is just not worth a page.
explain: Two conditions turn a ratio into a check, and the table's size belongs in the detail so whoever reads the page can tell two hundred kilobytes from two hundred gigabytes.
```

```quiz
id: hk-q7
question: Deadlocks, temporary files and checksum failures are all cumulative counters. Which one can still be checked with a threshold of greater than zero?
options:
  - text: Checksum failures, because any failure at any time means the server read a page whose contents did not match its checksum.
    correct: true
  - text: Deadlocks, because a healthy server never has one.
    why: A busy server has them occasionally and resolves them itself. A count that has been accumulating since the last reset tells you nothing about tonight.
  - text: Temporary files, because work_mem should be large enough that none are written.
    why: Sorting on disk is normal and often correct. The number worth watching is how it changes, not that it is above zero.
  - text: None of them, because a cumulative counter can never be checked at all.
    why: Any of them can be checked as the difference between two readings, which is what a monitoring system scraping these views is doing.
explain: The others need a stored previous reading and a difference, and the one exception is the counter whose every increment is evidence that the storage is lying.
```

```quiz
id: hk-q8
question: Why does the wrapper script have a line of shell reading df, and what does its exit code of one mean?
options:
  - text: Because nothing inside the server knows how much room is left on the filesystem, and one is the convention for a warning that most monitoring systems already understand.
    correct: true
  - text: Because reading the disk from SQL would need a superuser, and the health check should not run as one.
    why: There is no function for it at any privilege level. pg_database_size and pg_ls_waldir report what the server is using, never what is left.
  - text: Because df is faster than pg_database_size, and one means the query returned no rows.
    why: Speed is not the issue and the exit code is about status rather than rows. Zero is fine, one is a warning, two is critical.
  - text: Because the data directory may be on a different machine, and one means the script could not reach it.
    why: The script runs beside the server. One is the warning code, and a script that cannot reach the server exits two.
explain: A PostgreSQL server that fills its filesystem panics and shuts down rather than degrading, which is why the one check SQL cannot make is the one that must not be left out.
```

```quiz
id: hk-q9
question: Why does the cache hit ratio not belong in a health check?
options:
  - text: Because it is a cumulative average since the last reset, so it climbs towards a hundred the longer the server runs however badly it is behaving.
    correct: true
  - text: Because it is expensive to compute, since it reads one row per buffer.
    why: That is pg_buffercache, which does walk the whole descriptor array. The ratio is two sums over a small view.
  - text: Because a read always comes from a disk, so the ratio only measures how much memory the machine has.
    why: A read means the block was not in shared buffers, and on most servers it came from the operating system's cache. That is one of the reasons the ratio cannot be interpreted on its own.
  - text: Because the counters it reads are not collected unless track_io_timing is on.
    why: Timing is separate and off by default. The hit and read counts are always collected.
explain: It is a number for a graph you look at while tuning, where the difference between two readings means something, and it is a threshold that has nothing to say about tonight.
```

```task
id: hk-holders
title: "What holds the horizon"
goal: |
  Prove the server is up, then make all three kinds of horizon holder and measure what each one holds. Write four files.

  1. `up.txt` -- one line with three words, the exit code of `pg_isready -q`, then `pg_is_in_recovery()`, then the value of `data_checksums`.
  2. `holders.txt` -- one line with two numbers separated by a space, how many prepared transactions exist and how many replication slots are inactive, after you have made one of each. Call the prepared transaction `tk_one` and the slot `tk_spare`.
  3. `idle.txt` -- one line with two words, whether a session that is idle inside a transaction after an update has a `backend_xid`, and whether it has a `backend_xmin`. Give that session the application name `tk-hold`.
  4. `clean.txt` -- the same two numbers as `holders.txt`, after you have rolled back the prepared transaction, dropped the slot and stopped the session.
folder: /home/learner/lab/hk-lab/holders
setup: |
  mkdir -p /home/learner/lab/hk-lab/holders
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name like 'tk-%'" > /dev/null
  psql -q -tAc "select 'rollback prepared ' || quote_literal(gid) || ';' from pg_prepared_xacts" | psql -q > /dev/null
  psql -q -tAc "select pg_drop_replication_slot(slot_name) from pg_replication_slots" > /dev/null
  if [ "$(psql -tAc "show max_prepared_transactions")" = "0" ]; then psql -q -c "alter system set max_prepared_transactions = 10"; sudo pg_ctlcluster 18 main restart; until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; fi
  psql -q -c "drop table if exists hk_t" -c "create table hk_t(id int primary key, v int)" -c "insert into hk_t values (1, 0), (2, 0)" > /dev/null
hints:
  - 'A prepared transaction is made with three statements in one session, which psql will do with three -c options, and the slot comes from pg_create_physical_replication_slot with its second argument true.'
  - 'An inactive slot is one whose active column is false, and a slot nobody has connected to has never been active.'
  - 'The session that stays idle in a transaction can be a subshell feeding psql, and the loop that waits for it should ask pg_stat_activity for the state rather than sleeping for a fixed time.'
checks:
  - name: the server is up and sound
    run: cd /home/learner/lab/hk-lab/holders && test -s up.txt && cat up.txt
    expect: |
      0 f on
  - name: one prepared transaction and one inactive slot
    run: cd /home/learner/lab/hk-lab/holders && test -s holders.txt && cat holders.txt
    expect: |
      1 1
  - name: an idle writer holds an id and no snapshot
    run: cd /home/learner/lab/hk-lab/holders && test -s idle.txt && cat idle.txt
    expect: |
      t f
  - name: and all three let go
    run: cd /home/learner/lab/hk-lab/holders && test -s clean.txt && cat clean.txt
    expect: |
      0 0
solution: |
  cd /home/learner/lab/hk-lab/holders
  rm -f up.txt holders.txt idle.txt clean.txt
  pg_isready -q
  E=$?
  psql -tAqF ' ' -c "select $E, pg_is_in_recovery(), current_setting('data_checksums')" > up.txt
  psql -q -c "begin" -c "update hk_t set v = 1 where id = 1" -c "prepare transaction 'tk_one'"
  psql -q -tAc "select pg_create_physical_replication_slot('tk_spare', true)" > /dev/null
  psql -tAqF ' ' -c "select (select count(*) from pg_prepared_xacts), (select count(*) from pg_replication_slots where not active)" > holders.txt
  ((printf 'begin;\nupdate hk_t set v = 2 where id = 2;\n'; sleep 25) | PGAPPNAME=tk-hold psql -q > /dev/null 2>&1 &)
  until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'tk-hold' and state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  psql -tAqF ' ' -c "select backend_xid is not null, backend_xmin is not null from pg_stat_activity where application_name = 'tk-hold'" > idle.txt
  psql -q -c "rollback prepared 'tk_one'" > /dev/null
  psql -q -tAc "select pg_drop_replication_slot('tk_spare')" > /dev/null
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'tk-hold'" > /dev/null
  psql -tAqF ' ' -c "select (select count(*) from pg_prepared_xacts), (select count(*) from pg_replication_slots where not active)" > clean.txt
```

```task
id: hk-view
title: "Thresholds that live in the database"
goal: |
  Write one view called `hk_health` that returns three rows, one per check, with the columns `item`, `status` and `detail`. The items are `connections`, warning over eighty per cent of `max_connections`, `long transactions`, warning when any client backend has had a transaction open for longer than the threshold, and `horizon holders`, warning when any replication slot is inactive. The transaction threshold comes from the setting `hk.max_xact_seconds` read with the two argument form of `current_setting`, falling back to 300 when nothing has set it. Then write four files.

  1. `shape.txt` -- one line with two numbers, how many rows the view returns and how many columns it has.
  2. `quiet.txt` -- how many of those rows are not `ok` on a server where nothing is wrong, as a single number.
  3. `tripped.txt` -- the `item` of every row that is not `ok`, one per line ordered by item, measured with a slot called `tk_spare` and a session called `tk-hold` idle in a transaction, in a session where the threshold has been set to 1.
  4. `threshold.txt` -- one line with two numbers, the threshold the view would use with nothing set, and the threshold after `set hk.max_xact_seconds = 1` in the same session.
folder: /home/learner/lab/hk-lab/view
setup: |
  mkdir -p /home/learner/lab/hk-lab/view
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name like 'tk-%'" > /dev/null
  psql -q -tAc "select pg_drop_replication_slot(slot_name) from pg_replication_slots" > /dev/null
  psql -q -c "drop view if exists hk_health" -c "drop table if exists hk_v" -c "create table hk_v(id int primary key, v int)" -c "insert into hk_v values (1, 0)" > /dev/null
hints:
  - 'The column count of a view is a row count in information_schema.columns, and the row count is a count over the view itself.'
  - 'A union all of three selects gives its column names from the first one, so name the three columns there.'
  - 'now() - xact_start compares against an interval, and a threshold in seconds becomes one by multiplying it by interval of one second.'
checks:
  - name: three checks and three columns
    run: cd /home/learner/lab/hk-lab/view && test -s shape.txt && cat shape.txt
    expect: |
      3 3
  - name: quiet on a healthy server
    run: cd /home/learner/lab/hk-lab/view && test -s quiet.txt && cat quiet.txt
    expect: |
      0
  - name: two of them over the line
    run: cd /home/learner/lab/hk-lab/view && test -s tripped.txt && cat tripped.txt
    expect: |
      horizon holders
      long transactions
  - name: and the threshold comes from the setting
    run: cd /home/learner/lab/hk-lab/view && test -s threshold.txt && cat threshold.txt
    expect: |
      300 1
solution: |
  cd /home/learner/lab/hk-lab/view
  rm -f shape.txt quiet.txt tripped.txt threshold.txt
  psql -q -c "create view hk_health as with t as (select coalesce(current_setting('hk.max_xact_seconds', true), '300')::int as xact_s) select 'connections' as item, case when (select count(*) from pg_stat_activity where backend_type = 'client backend') * 100 > current_setting('max_connections')::int * 80 then 'WARN' else 'ok' end as status, (select count(*)::text from pg_stat_activity where backend_type = 'client backend') as detail union all select 'long transactions', case when (select count(*) from pg_stat_activity where backend_type = 'client backend' and now() - xact_start > (select xact_s from t) * interval '1 s') > 0 then 'WARN' else 'ok' end, (select count(*)::text from pg_stat_activity where backend_type = 'client backend' and now() - xact_start > (select xact_s from t) * interval '1 s') union all select 'horizon holders', case when (select count(*) from pg_replication_slots where not active) > 0 then 'WARN' else 'ok' end, (select count(*)::text from pg_replication_slots where not active)"
  R=$(psql -tAqc "select count(*) from hk_health")
  C=$(psql -tAqc "select count(*) from information_schema.columns where table_name = 'hk_health'")
  echo "$R $C" > shape.txt
  psql -tAqc "select count(*) from hk_health where status <> 'ok'" > quiet.txt
  psql -q -tAc "select pg_create_physical_replication_slot('tk_spare', true)" > /dev/null
  ((printf 'begin;\nupdate hk_v set v = 1 where id = 1;\n'; sleep 25) | PGAPPNAME=tk-hold psql -q > /dev/null 2>&1 &)
  until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'tk-hold' and state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  until [ "$(psql -tAqc "select count(*) from pg_stat_activity where application_name = 'tk-hold' and now() - xact_start > interval '1 s'")" = "1" ]; do sleep 0.2; done
  psql -tAq -c "set hk.max_xact_seconds = 1" -c "select item from hk_health where status <> 'ok' order by item" > tripped.txt
  A=$(psql -tAqc "select coalesce(current_setting('hk.max_xact_seconds', true), '300')")
  B=$(psql -tAq -c "set hk.max_xact_seconds = 1" -c "select coalesce(current_setting('hk.max_xact_seconds', true), '300')")
  echo "$A $B" > threshold.txt
  psql -q -tAc "select pg_drop_replication_slot('tk_spare')" > /dev/null
  psql -q -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'tk-hold'" > /dev/null
```

```task
id: hk-script
title: "The script and the other two"
goal: |
  Wrap a view in a script with the exit codes a monitoring system expects, then run the same checks against the other two engines. A view called `hk_health` is already here, returning one row per check with the columns `item` and `status`, and a SQLite file called `hk.db` with a parent table and a child table with a foreign key. Write a script called `check.sh` and four files.

  `check.sh` exits 2 after printing a line of its own when `pg_isready` fails, exits 1 after printing the rows that are not `ok` when any of them is, and otherwise prints one line and exits 0.

  1. `codes.txt` -- one line with three numbers, the exit code of the script on a healthy server, then with a replication slot called `tk_spare` sitting inactive, then after you have dropped it again.
  2. `disk.txt` -- one word, `yes` or `no`, for whether more than one gigabyte is free on the filesystem holding `/var/lib/postgresql`, measured without using SQL.
  3. `mysql.txt` -- one line with two words, the exit code of `mysqladmin ping`, then `yes` or `no` for whether MySQL reports no InnoDB row lock waits happening right now.
  4. `sqlite.txt` -- one line with three words, the result of `integrity_check` on `hk.db`, then of `quick_check`, then `clean` or `dirty` for whether `foreign_key_check` printed any rows.
folder: /home/learner/lab/hk-lab/script
setup: |
  mkdir -p /home/learner/lab/hk-lab/script
  psql -q -tAc "select pg_drop_replication_slot(slot_name) from pg_replication_slots" > /dev/null
  psql -q -c "drop view if exists hk_health" > /dev/null
  psql -q -c "create view hk_health as select 'connections' as item, case when (select count(*) from pg_stat_activity where backend_type = 'client backend') * 100 > current_setting('max_connections')::int * 80 then 'WARN' else 'ok' end as status union all select 'horizon holders', case when (select count(*) from pg_replication_slots where not active) > 0 then 'WARN' else 'ok' end" > /dev/null
  rm -f /home/learner/lab/hk-lab/script/hk.db
  sqlite3 /home/learner/lab/hk-lab/script/hk.db "create table p(id integer primary key); create table c(id integer primary key, p int references p(id)); insert into p values (1), (2); insert into c values (10, 1), (11, 2)"
hints:
  - 'The unaligned tuples-only output of psql is one line per row with a bar between the columns, so counting the rows that are not ok is a grep away.'
  - 'df with --output=avail prints a header and a number, and tr can keep the digits.'
  - 'The MySQL gauge is Innodb_row_lock_current_waits in performance_schema.global_status, and mysql -N leaves the column name out.'
checks:
  - name: zero then one then zero again
    run: cd /home/learner/lab/hk-lab/script && test -s codes.txt && cat codes.txt
    expect: |
      0 1 0
  - name: the one check SQL cannot make
    run: cd /home/learner/lab/hk-lab/script && test -s disk.txt && cat disk.txt
    expect: |
      yes
  - name: MySQL answers and nothing is waiting
    run: cd /home/learner/lab/hk-lab/script && test -s mysql.txt && cat mysql.txt
    expect: |
      0 yes
  - name: and SQLite checks the whole file
    run: cd /home/learner/lab/hk-lab/script && test -s sqlite.txt && cat sqlite.txt
    expect: |
      ok ok clean
solution: |
  cd /home/learner/lab/hk-lab/script
  rm -f check.sh codes.txt disk.txt mysql.txt sqlite.txt
  printf '%s\n' 'pg_isready -q || { echo "CRIT: not accepting connections"; exit 2; }' 'BAD=$(psql -tAqX -c "table hk_health" | grep -cv "|ok")' '[ "$BAD" -gt 0 ] && { psql -tAqX -c "table hk_health" | grep -v "|ok"; echo "WARN: $BAD over the line"; exit 1; }' 'echo "OK: every check under its threshold"' > check.sh
  sh check.sh > /dev/null
  A=$?
  psql -q -tAc "select pg_create_physical_replication_slot('tk_spare', true)" > /dev/null
  sh check.sh > /dev/null
  B=$?
  psql -q -tAc "select pg_drop_replication_slot('tk_spare')" > /dev/null
  sh check.sh > /dev/null
  C=$?
  echo "$A $B $C" > codes.txt
  F=$(df -BG --output=avail /var/lib/postgresql | tr -dc 0-9)
  if [ "$F" -gt 1 ]; then echo yes > disk.txt; else echo no > disk.txt; fi
  mysqladmin ping > /dev/null 2>&1
  M=$?
  W=$(mysql -N -e "select variable_value from performance_schema.global_status where variable_name = 'Innodb_row_lock_current_waits'")
  if [ "$W" = "0" ]; then echo "$M yes" > mysql.txt; else echo "$M no" > mysql.txt; fi
  I=$(sqlite3 hk.db "pragma integrity_check")
  Q=$(sqlite3 hk.db "pragma quick_check")
  K=$(sqlite3 hk.db "pragma foreign_key_check" | wc -l)
  if [ "$K" -eq 0 ]; then echo "$I $Q clean" > sqlite.txt; else echo "$I $Q dirty" > sqlite.txt; fi
```
