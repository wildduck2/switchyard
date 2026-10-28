---
id: pg-stat-activity
title: "pg_stat_activity"
summary: "One row per process the server is running, read live: the states, the wait events, the clocks, the locks, and the three ways to make a session stop."
minutes: 55
objectives:
  - "Read a session's row and say what its state, wait event and four timestamps mean."
  - "Tell an idle session from one idle inside a transaction, and say which of them is a problem."
  - "Find out which session is blocking another, by name rather than by process id."
  - "Stop a statement without stopping its connection, and stop the connection when you have to."
  - "Set the five timeouts that make the server do that for you, and recognise each one's message."
---

The previous lesson was about history: totals accumulated since somebody last reset them, which answer where this server spends its time. This lesson is the opposite kind of number. `pg_stat_activity` has one row per process the server is running right now, and nothing in it survives the next second. It is the view you read when something is happening and you want to know what.

It needs nothing installed. There is no library to preload and no extension to create, because the server keeps this information for its own purposes and the view is a formatted read of it.

Everything in this lesson is one of four things: what the columns mean, how to tell a session that is working from one that is stuck, how to find out what it is stuck behind, and how to make it stop. Start with what is actually there.
```console runnable
$ psql -tAq -c "select count(*) as views_in_pg_catalog_whose_name_starts_with_pg_stat from pg_views where schemaname = 'pg_catalog' and viewname like 'pg\_stat\_%'"
34
```

Thirty-four views in the system catalog whose names begin with the same four letters, all of them there on a server where nothing has been installed. The previous lesson's extension is the exception rather than the rule: most of what the server knows about itself is already readable, and this one is the view of the present moment.

```console runnable
$ psql -tAq -c "select count(*) from information_schema.columns where table_name = 'pg_stat_activity'"
22
```

Twenty-two columns, which is a lot for one screen and not very many once you know what they are for.

```console runnable
$ psql -c "select ordinal_position / 6 as part, string_agg(column_name, ' ' order by ordinal_position) as columns from information_schema.columns where table_name = 'pg_stat_activity' group by 1 order by 1"
 part |                                    columns                                     
------+--------------------------------------------------------------------------------
    0 | datid datname pid leader_pid usesysid
    1 | usename application_name client_addr client_hostname client_port backend_start
    2 | xact_start query_start state_change wait_event_type wait_event state
    3 | backend_xid backend_xmin query_id query backend_type
(4 rows)
```

They come in groups. The first five say who the row is about: the database by oid and by name, the process id, the process id of this process's leader if it has one, and the user by oid. The next six say where the connection came from and when: the user name, the application name the client sent, the client's address and host name and port, and when the connection was made. The six after that are the clocks and the state: when the current transaction started, when the current statement started, when the state last changed, what the process is waiting for in two columns, and the state itself. The last five are the transaction identity, the hash of the statement, the statement text, and the kind of process this is.

That last one is where to start, because not every row is a connection.

```console runnable
$ psql -c "select backend_type, count(*) from pg_stat_activity group by backend_type order by backend_type"
         backend_type         | count 
------------------------------+-------
 autovacuum launcher          |     1
 background writer            |     1
 checkpointer                 |     1
 client backend               |     1
 io worker                    |     3
 logical replication launcher |     1
 walwriter                    |     1
(7 rows)
```

Seven kinds of process on an idle server, and only one of them is somebody's session. The checkpointer and the background writer and the write-ahead log writer do the work the module on [[durability-and-recovery]] is about. The autovacuum launcher starts the workers the module on [[mvcc-and-vacuum]] describes. The logical replication launcher is the one that holds a slot in the worker pool whether or not anything is being replicated, which the module on [[parallel-query-and-jit]] ran into from the other side. The three io workers are new: this server does some of its reading through a pool of processes rather than in the backend that wants the page.

None of those five kinds have a session's columns filled in.

```console runnable
$ psql -c "select backend_type, datname is null as no_database, usename is null as no_user, query = '' as no_query from pg_stat_activity where backend_type in ('checkpointer', 'walwriter', 'io worker') order by backend_type limit 3"
 backend_type | no_database | no_user | no_query 
--------------+-------------+---------+----------
 checkpointer | t           | t       | t
 io worker    | t           | t       | t
 io worker    | t           | t       | t
(3 rows)
```

No database, no user, no statement. A query that counts connections and forgets to say `backend_type = 'client backend'` counts the server's own processes as users, which is the most common way to misread this view.

## Your own row

The quickest way to learn the columns is to look at yourself.

```console runnable
$ psql -x -c "select (pid = pg_backend_pid()) as my_own_row, datname, usename, application_name, client_addr, client_port, state, wait_event_type, wait_event, backend_type, query_id is not null as has_a_query_id from pg_stat_activity where pid = pg_backend_pid()"
-[ RECORD 1 ]----+---------------
my_own_row       | t
datname          | learner
usename          | learner
application_name | psql
client_addr      | 
client_port      | -1
state            | active
wait_event_type  | 
wait_event       | 
backend_type     | client backend
has_a_query_id   | t
```

A row about the session reading it. The database and the user are the ones you connected as. The application name is `psql` because that is what psql sends unless told otherwise, which is worth knowing because it is the only column in this view the client controls, and an application that sets it well makes everything in this lesson easier.

The address columns say Unix socket: no address at all and a port of minus one. A connection over TCP has the client's address in `client_addr` and its real port number in `client_port`, and the module on [[client-authentication]] is about how the server decides which of those it will accept.

The state is `active`, the wait columns are empty because nothing is being waited for, and the kind of process is a client backend. The statement hash is filled in because the previous lesson's library is loaded, which is a connection this lesson comes back to.

And the statement it reports is the one asking.

```console runnable
$ psql -c "select state, left(query, 46) as what_it_says_i_am_running from pg_stat_activity where pid = pg_backend_pid()"
 state  |           what_it_says_i_am_running            
--------+------------------------------------------------
 active | select state, left(query, 46) as what_it_says_
(1 row)
```

Which is the first thing to understand about reading this view: your own row is always active and always running the query you are using to look, so a query that counts active sessions counts itself.

## A session you can watch

Nothing else in this lesson can be seen from one session. The rest of it needs a second session doing something slow enough to look at, so start one in the background and wait until it has been running for a second.

```console runnable
$ (PGAPPNAME=probe-sleep psql -q -c "select pg_sleep(60)" > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-sleep' and clock_timestamp() - query_start > interval '1 second'" | grep -qx 1; do sleep 0.1; done ; echo the sleeper has been running for a second
the sleeper has been running for a second
```

The waiting is the part worth copying. A fixed sleep is a bet about how fast the machine is; a loop that waits for the condition it needs is not, and this one waits until the statement has been running for a second so that the numbers below are not a race.

```console runnable
$ psql -c "select application_name, state, wait_event_type, wait_event, backend_type, leader_pid, query from pg_stat_activity where application_name = 'probe-sleep'"
 application_name | state  | wait_event_type | wait_event |  backend_type  | leader_pid |        query        
------------------+--------+-----------------+------------+----------------+------------+---------------------
 probe-sleep      | active | Timeout         | PgSleep    | client backend |            | select pg_sleep(60)
(1 row)
```

One row, and six answers. The state is `active`, which means the process is executing a statement right now. The wait columns say it is not executing anything at all at this instant: it is in a `Timeout` wait of kind `PgSleep`, which is what `pg_sleep` does. That pair is the single most useful thing in the view, because a session that is active and waiting is not using a processor, and the wait event names what it is using instead. There are hundreds of them, grouped into kinds like `Lock` and `LWLock` and `IO` and `Client` and `Timeout`, and the kind is usually enough to know where to look.

The leader column is empty, because this session has no leader. The statement text is the whole statement.

Now the clocks.

```console runnable
$ psql -c "select (clock_timestamp() - backend_start) > interval '0 second' as connected_before_now, (clock_timestamp() - query_start) > interval '0.5 second' as running_over_half_a_second, (clock_timestamp() - query_start) > interval '30 second' as running_over_thirty_seconds, xact_start = query_start as the_transaction_is_this_statement from pg_stat_activity where application_name = 'probe-sleep'"
 connected_before_now | running_over_half_a_second | running_over_thirty_seconds | the_transaction_is_this_statement 
----------------------+----------------------------+-----------------------------+-----------------------------------
 t                    | t                          | f                           | t
(1 row)
```

Four columns of the twenty-two are timestamps, and none of them is a duration. You subtract them from the current time yourself, which is why every monitoring query in this lesson has `clock_timestamp() - something` in it. Use `clock_timestamp()` rather than `now()`, because `now()` is the transaction's start time and would give you the same answer every time inside a long transaction.

`backend_start` is when the connection was made and is how you find connections that have been open for days. `query_start` is when the current statement started, and the current time minus it is the number everybody actually wants: how long this has been running. The third column is false because the statement has been running for a second and not thirty, which is the shape of a threshold: a monitoring query asks for statements older than some interval rather than asking for a duration and comparing it afterwards.

And `xact_start` equals `query_start` here because this statement is its own transaction. When they differ, the transaction started before the statement, which means there is a `BEGIN` somewhere.

That is enough to stop it.

```console runnable
$ psql -c "select pg_cancel_backend(pid) as asked_it_to_stop from pg_stat_activity where application_name = 'probe-sleep'"
 asked_it_to_stop 
------------------
 t
(1 row)
```

`pg_cancel_backend` asks a backend to abandon what it is doing. It returns true when the signal was sent, which is not the same as the statement being over, so the loop again.

```console runnable
$ until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-sleep'" | grep -qx 0; do sleep 0.1; done ; echo the sleeper is gone
the sleeper is gone
```

The session that was cancelled did not stay connected here only because `psql` was running one statement and had nothing else to do. A cancel ends the statement, not the connection, which is the distinction the section on stopping things is about.

## Idle, and idle inside a transaction

The state column has six possible values and two of them look alike. Start three sessions that do nothing, in three different ways: one that ran a statement and is sitting at the prompt, one that did the same inside a transaction, and one that did the same inside a transaction after writing.

```console runnable
$ ((printf 'select amount from pa_s where id = 1;\n'; sleep 120) | PGAPPNAME=probe-1-idle psql -q > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-1-idle' and state = 'idle'" | grep -qx 1; do sleep 0.1; done ; echo one session is idle
one session is idle
```

```console runnable
$ ((printf 'begin;\nselect amount from pa_s where id = 1;\n'; sleep 120) | PGAPPNAME=probe-2-read psql -q > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-2-read' and state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done ; echo one is idle inside a transaction that only read
one is idle inside a transaction that only read
```

```console runnable
$ ((printf 'begin;\nupdate pa_s set amount = amount + 1 where id = 1;\n'; sleep 120) | PGAPPNAME=probe-3-write psql -q > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-3-write' and state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done ; echo one is idle inside a transaction that wrote
one is idle inside a transaction that wrote
```

All three are doing nothing. The view does not treat them alike.

```console runnable
$ psql -c "select application_name, state, wait_event_type, wait_event, backend_xid is not null as transaction_id, backend_xmin is not null as snapshot from pg_stat_activity where application_name like 'probe-%' order by application_name"
 application_name |        state        | wait_event_type | wait_event | transaction_id | snapshot 
------------------+---------------------+-----------------+------------+----------------+----------
 probe-1-idle     | idle                | Client          | ClientRead | f              | f
 probe-2-read     | idle in transaction | Client          | ClientRead | f              | f
 probe-3-write    | idle in transaction | Client          | ClientRead | t              | f
(3 rows)
```

The first is `idle`, which means connected with no transaction open. The other two are `idle in transaction`, which means connected with a transaction open and nothing happening in it. All three are waiting on `Client` for a `ClientRead`, which is the wait event that means the server is waiting for the client to say something: an idle session is not idle from the server's point of view, it is blocked on the network.

The two transaction columns are where the difference is. The session that only read holds no transaction id, because PostgreSQL does not assign one until a transaction writes, and at read committed it has already released the snapshot it used for its statement. The session that wrote holds a transaction id, and that is the one that matters, because every other session's vacuum is now held back and every row it changed is locked. An `idle in transaction` session that has written is the single most expensive thing on this list, and the module on [[mvcc-and-vacuum]] is why.

Both of them report a statement.

```console runnable
$ psql -c "select application_name, query from pg_stat_activity where application_name like 'probe-%' order by application_name"
 application_name |                       query                       
------------------+---------------------------------------------------
 probe-1-idle     | select amount from pa_s where id = 1;
 probe-2-read     | select amount from pa_s where id = 1;
 probe-3-write    | update pa_s set amount = amount + 1 where id = 1;
(3 rows)
```

Which is the second thing to understand about the query column: for a session that is not active, it is the last statement that ran, not a statement that is running. A row showing `idle` next to an expensive looking query is not a problem, and reading it as one is a common false alarm.

How long they have been like that is the question to ask instead.

```console runnable
$ until psql -tAq -c "select count(*) from pg_stat_activity where application_name like 'probe-%' and clock_timestamp() - state_change > interval '1 second'" | grep -qx 3; do sleep 0.1; done ; psql -c "select application_name, (clock_timestamp() - state_change) > interval '1 second' as in_this_state_over_a_second, xact_start is null as no_transaction, xact_start < query_start as transaction_older_than_the_statement from pg_stat_activity where application_name like 'probe-%' order by application_name"
 application_name | in_this_state_over_a_second | no_transaction | transaction_older_than_the_statement 
------------------+-----------------------------+----------------+--------------------------------------
 probe-1-idle     | t                           | t              | 
 probe-2-read     | t                           | f              | t
 probe-3-write    | t                           | f              | t
(3 rows)
```

`state_change` is when the state last changed, so the current time minus it is how long a session has been idle, which is the number to threshold on. The first session has no transaction at all, so `xact_start` is null and the comparison with it is null as well, which is worth seeing: a monitoring query that filters on `xact_start` silently drops every session that is not in a transaction. The other two started their transactions before their statements, which is what a `BEGIN` looks like from here.

## Who is blocking whom

Add one more session that wants the row the writing session has already changed.

```console runnable
$ ((printf 'update pa_s set amount = amount + 1 where id = 1;\n'; sleep 120) | PGAPPNAME=probe-4-blocked psql -q > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-4-blocked' and wait_event_type = 'Lock'" | grep -qx 1; do sleep 0.1; done ; echo one session is waiting for a lock
one session is waiting for a lock
```

```console runnable
$ psql -c "select application_name, state, wait_event_type, wait_event from pg_stat_activity where application_name in ('probe-3-write', 'probe-4-blocked') order by application_name"
 application_name |        state        | wait_event_type |  wait_event   
------------------+---------------------+-----------------+---------------
 probe-3-write    | idle in transaction | Client          | ClientRead
 probe-4-blocked  | active              | Lock            | transactionid
(2 rows)
```

The new session is `active` and waiting, and its wait event says exactly what for: a wait of kind `Lock` on a `transactionid`, which is what waiting for another transaction to finish looks like. The module on [[locking]] is about the lock types; what this view adds is that you can see the wait at all.

What it does not say is who. For that there is a function.

```console runnable
$ psql -c "select w.application_name as waiter, cardinality(pg_blocking_pids(w.pid)) as how_many_block_it, b.application_name as blocked_by, b.state as blocker_state from pg_stat_activity w join pg_stat_activity b on b.pid = any (pg_blocking_pids(w.pid)) where w.application_name = 'probe-4-blocked'"
     waiter      | how_many_block_it |  blocked_by   |    blocker_state    
-----------------+-------------------+---------------+---------------------
 probe-4-blocked |                 1 | probe-3-write | idle in transaction
(1 row)
```

`pg_blocking_pids` takes a process id and returns the process ids that are blocking it, and joining that array back to the view turns process ids into names. The answer is the session that is idle in a transaction, which is the usual answer on a real server: the thing blocking your query is often not a query but a transaction somebody left open.

This is the query to keep. A process id tells you nothing; an application name and a state tell you which part of which system to go and look at.

```console runnable
$ psql -c "select count(pg_terminate_backend(pid)) as sessions_terminated from pg_stat_activity where application_name like 'probe-%'"
 sessions_terminated 
---------------------
                   4
(1 row)
```

```console runnable
$ until psql -tAq -c "select count(*) from pg_stat_activity where application_name like 'probe-%'" | grep -qx 0; do sleep 0.1; done ; echo all four are gone
all four are gone
```

`pg_terminate_backend` ends the connection, which rolls back whatever transaction it had open, which releases the lock, which lets the blocked session finish. Doing it to four sessions at once is not something to be casual about on a real server, and the section below is about the difference between that and a cancel.

## Parallel workers

A parallel query is several processes, and the view has a column that says so.

```console runnable
$ (PGAPPNAME=probe-parallel psql -q -c "set max_parallel_workers_per_gather = 2" -c "select sum(length(md5(note || g::text))) from pa_a, generate_series(1, 40) g" > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-parallel' and backend_type = 'parallel worker'" | grep -qx 2; do sleep 0.05; done ; echo two workers are running
two workers are running
```

```console runnable
$ psql -c "select backend_type, count(*) as processes, count(leader_pid) as with_a_leader, count(distinct leader_pid) as distinct_leaders from pg_stat_activity where application_name = 'probe-parallel' group by backend_type order by backend_type"
  backend_type   | processes | with_a_leader | distinct_leaders 
-----------------+-----------+---------------+------------------
 client backend  |         1 |             0 |                0
 parallel worker |         2 |             2 |                1
(2 rows)
```

Three processes for one query: the client backend that asked, and two parallel workers. The workers have a leader, the client backend does not, and all three share one leader id, which is how you group a parallel query's processes back together. Without that column a parallel query looks like three unrelated sessions, all running the same statement, and anybody counting connections counts it three times.

```console runnable
$ psql -c "select backend_type, state, wait_event_type, left(query, 40) as statement from pg_stat_activity where application_name = 'probe-parallel' and backend_type = 'parallel worker' limit 1"
  backend_type   | state  | wait_event_type |                statement                 
-----------------+--------+-----------------+------------------------------------------
 parallel worker | active |                 | select sum(length(md5(note || g::text)))
(1 row)
```

A worker's row reports the whole statement, not the part of it the worker is running, and its application name is inherited from the leader. The module on [[parallel-query-and-jit]] is where the plan that produced these two processes comes from; what this view adds is the ability to see them while they exist.

```console runnable
$ until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-parallel'" | grep -qx 0; do sleep 0.1; done ; echo the parallel query has finished and its workers are gone
the parallel query has finished and its workers are gone
```

## The statement text, and four ways to lose it

The query column is the one everybody reads and the one with the most ways to disappoint. The first is that it is cut off.

```console runnable
$ (PGAPPNAME=probe-long psql -q -c "select pg_sleep(60) /* $(python3 -c "print('x' * 1200)") */" > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-long'" | grep -qx 1; do sleep 0.1; done ; psql -c "select length(query) as query_length, (select setting::int from pg_settings where name = 'track_activity_query_size') as the_limit, right(query, 4) as how_it_ends from pg_stat_activity where application_name = 'probe-long'"
 query_length | the_limit | how_it_ends 
--------------+-----------+-------------
         1023 |      1024 | xxxx
(1 row)
```

A statement of twelve hundred characters arrives as one thousand and twenty-three, which is one less than the limit, because `track_activity_query_size` counts the terminating byte as well. Raising it costs shared memory per connection and needs a restart, since the space is allocated when the server starts. A statement cut off in the middle is still usually enough to recognise, but an application that puts its interesting part in a trailing comment will find that part gone.

```console runnable
$ psql -tAq -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'probe-long'" ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-long'" | grep -qx 0; do sleep 0.1; done
1
```

The second way is that somebody turned the tracking off.

```console runnable
$ (PGAPPNAME=probe-dark psql -q -c "set track_activities = off" -c "select pg_sleep(60)" > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-dark'" | grep -qx 1; do sleep 0.1; done ; psql -x -c "select application_name, state, query, backend_type, query_start is null as no_query_start, backend_start is null as no_backend_start from pg_stat_activity where application_name = 'probe-dark'"
-[ RECORD 1 ]----+---------------
application_name | probe-dark
state            | disabled
query            | 
backend_type     | client backend
no_query_start   | t
no_backend_start | f
```

The state is `disabled`, which is the sixth state value and means exactly this: the server is not recording what this session is doing. The statement is empty and there is no statement start time, while the connection's own columns are still there, because the connection is a fact about the postmaster and the activity is a fact the backend reports. `track_activities` is on by default and the only reason to turn it off is a benchmark, so a `disabled` row on a real server is a session that did it to itself.

The third way is that you are not allowed to see it.

```console runnable
$ psql -tAq -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'probe-dark'" ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-dark'" | grep -qx 0; do sleep 0.1; done
1
```

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "create role pa_watcher" -c "grant pa_watcher to learner" ; echo a role with nothing granted to it
a role with nothing granted to it
```

```console runnable
$ (PGAPPNAME=probe-other psql -q -c "select pg_sleep(60)" > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-other'" | grep -qx 1; do sleep 0.1; done ; psql -c "set role pa_watcher" -c "select application_name, state, wait_event_type, query from pg_stat_activity where application_name = 'probe-other'"
SET
 application_name | state | wait_event_type |          query           
------------------+-------+-----------------+--------------------------
 probe-other      |       |                 | <insufficient privilege>
(1 row)
```

The statement says `<insufficient privilege>`, the state is empty, and the row is still there with its application name. A role sees the details of its own sessions and nothing else, which is a sensible default and a surprise the first time a monitoring user reports a server with no queries on it.

```console runnable
$ psql -q -c "grant pg_read_all_stats to pa_watcher" ; psql -c "set role pa_watcher" -c "select application_name, state, wait_event_type, query from pg_stat_activity where application_name = 'probe-other'"
SET
 application_name | state  | wait_event_type |        query        
------------------+--------+-----------------+---------------------
 probe-other      | active | Timeout         | select pg_sleep(60)
(1 row)
```

`pg_read_all_stats` is the predefined role for exactly this, and it is what a monitoring user should have instead of superuser. The module on [[roles-and-security]] has the rest of them.

```console runnable
$ psql -tAq -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'probe-other'" ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-other'" | grep -qx 0; do sleep 0.1; done
1
```

## The statement hash, and the bridge to the other view

The fourth way to lose the statement text is not to need it, because there is a column that identifies the statement without it.

```console runnable
$ psql -c "select name, setting, context from pg_settings where name = 'compute_query_id'"
       name       | setting |  context  
------------------+---------+-----------
 compute_query_id | auto    | superuser
(1 row)
```

`compute_query_id` is `auto`, which means the server computes the hash when something wants it, and the previous lesson's library is exactly such a something. Turning it off empties the column.

```console runnable
$ psql -c "set compute_query_id = off" -c "select query_id is not null as has_a_query_id from pg_stat_activity where pid = pg_backend_pid()"
SET
 has_a_query_id 
----------------
 f
(1 row)
```

With it on, the column is the join key between the two views in this module.

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null ; psql -q -c "set max_parallel_workers_per_gather = 0" -c "select sum(length(md5(note || g::text))) from pa_a, generate_series(1, 40) g" > /dev/null ; echo the statement view has now seen it once
the statement view has now seen it once
```

```console runnable
$ (PGAPPNAME=probe-join psql -q -c "set max_parallel_workers_per_gather = 0" -c "select sum(length(md5(note || g::text))) from pa_a, generate_series(1, 40) g" > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-join'" | grep -qx 1; do sleep 0.1; done ; psql -c "select a.application_name, a.state, s.calls, s.mean_exec_time > 1000 as mean_over_a_second, left(s.query, 30) as the_normalized_text from pg_stat_activity a join pg_stat_statements s on s.queryid = a.query_id where a.application_name = 'probe-join'"
 application_name | state  | calls | mean_over_a_second |      the_normalized_text       
------------------+--------+-------+--------------------+--------------------------------
 probe-join       | active |     1 | t                  | select sum(length(md5(note || 
(1 row)
```

One row that says what is running now and what it usually costs. The activity view supplies the state and the fact that it is running; the statement view supplies the call count and the mean. That join is the most useful thing in this lesson, because it answers the question the two views cannot answer alone: is this statement slow right now, or is it always like this.

```console runnable
$ until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-join'" | grep -qx 0; do sleep 0.1; done ; echo it has finished
it has finished
```

## Cancel, terminate, and the difference

Two functions, and the difference between them is worth being precise about.

```console runnable
$ psql -tAq -c "select proname || '(' || pg_get_function_arguments(oid) || ')' from pg_proc where proname in ('pg_cancel_backend', 'pg_terminate_backend') order by 1"
pg_cancel_backend(integer)
pg_terminate_backend(pid integer, timeout bigint DEFAULT 0)
```

```console runnable
$ ((until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-victim'" | grep -qx 1; do sleep 0.1; done ; psql -tAq -c "select pg_cancel_backend(pid) from pg_stat_activity where application_name = 'probe-victim'" > /dev/null) &) ; PGAPPNAME=probe-victim psql -q -c "select pg_sleep(60)"
ERROR:  canceling statement due to user request
```

A cancel produces an error in the session that was cancelled. The statement is over, the transaction it was in is aborted, and the connection is still there, so an application with a connection pool keeps its connection and the next statement works. This is the one to reach for first, always.

```console runnable
$ ((until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-victim'" | grep -qx 1; do sleep 0.1; done ; psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name = 'probe-victim'" > /dev/null) &) ; PGAPPNAME=probe-victim psql -q -c "select pg_sleep(60)"
FATAL:  terminating connection due to administrator command
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
```

A terminate produces a fatal error and then the client's own complaint that the connection has gone. Everything the connection held is released, which is the point, and the application gets a broken connection rather than a failed statement. That matters to the application: a failed statement is an error it can handle and a broken connection is often a retry it does not do.

A cancel does not always work. A statement stuck inside the operating system can take a long time to notice the signal, which is why the newer function takes a second argument.

```console runnable
$ (PGAPPNAME=probe-tw psql -q -c "select pg_sleep(60)" > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-tw'" | grep -qx 1; do sleep 0.1; done ; psql -c "select pg_terminate_backend(pid, 2000) as gone_within_two_seconds from pg_stat_activity where application_name = 'probe-tw'"
 gone_within_two_seconds 
-------------------------
 t
(1 row)
```

`pg_terminate_backend` with a timeout waits that many milliseconds for the process to actually go and returns false if it has not. Without the argument it returns true as soon as the signal is sent, which is a different claim: the signal was delivered, not the process is gone. On a server where something refuses to die, the two-argument form is the one that tells you the truth.

## Five timeouts, so you do not have to watch

Everything above is you noticing. The server can do the noticing itself, with five settings that each kill a different thing.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('statement_timeout', 'lock_timeout', 'idle_in_transaction_session_timeout', 'idle_session_timeout', 'transaction_timeout') order by name"
                name                 | setting | unit | context 
-------------------------------------+---------+------+---------
 idle_in_transaction_session_timeout | 0       | ms   | user
 idle_session_timeout                | 0       | ms   | user
 lock_timeout                        | 0       | ms   | user
 statement_timeout                   | 0       | ms   | user
 transaction_timeout                 | 0       | ms   | user
(5 rows)
```

All five are milliseconds, all five are zero meaning no limit, and all five are user context, which means a session can set them for itself, a role can carry one, and the module on [[configuration]] has the rest of the places a value can live. What they differ in is what they measure.

```console runnable
$ psql -c "set statement_timeout = 300" -c "select pg_sleep(5)"
SET
ERROR:  canceling statement due to statement timeout
```

`statement_timeout` is a limit on one statement's execution. The statement is cancelled, the error is the same shape as a cancel, and the connection survives. This is the setting to put on a reporting role, and the setting not to put on the server as a whole without thinking about the nightly batch job.

```console runnable
$ ((printf 'begin;\nupdate pa_s set amount = amount + 1 where id = 1;\n'; sleep 30) | PGAPPNAME=probe-holder psql -q > /dev/null 2>&1 &) ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-holder' and state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done ; psql -c "set lock_timeout = 400" -c "update pa_s set amount = amount + 1 where id = 1"
SET
ERROR:  canceling statement due to lock timeout
CONTEXT:  while updating tuple (0,1) in relation "pa_s"
```

`lock_timeout` is a limit on how long one statement will wait for a lock, which is a different thing from how long it runs. The error says so, and the context line names the row it was waiting for. The pair to remember is that a statement that waits two minutes for a lock and then runs for one second needs the lock timeout, not the statement timeout, and the module on [[changing-a-live-schema]] is where that distinction earns its keep.

```console runnable
$ psql -tAq -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'probe-holder'" ; until psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'probe-holder'" | grep -qx 0; do sleep 0.1; done
1
```

The remaining three kill the connection rather than the statement, because what they are measuring is a connection doing nothing.

```console runnable
$ (printf 'set idle_in_transaction_session_timeout = 500;\nbegin;\nselect 1;\n'; sleep 2; printf 'select 2;\n') | psql -q 2>&1 | grep -E 'FATAL|ERROR'
FATAL:  terminating connection due to idle-in-transaction timeout
```

`idle_in_transaction_session_timeout` ends a connection that has held a transaction open and idle for too long. This is the one setting in this lesson that is worth turning on almost everywhere, because an application that leaks open transactions will otherwise hold back vacuum until something more expensive breaks.

```console runnable
$ (printf 'set idle_session_timeout = 500;\nselect 1;\n'; sleep 2; printf 'select 2;\n') | psql -q 2>&1 | grep -E 'FATAL|ERROR'
FATAL:  terminating connection due to idle-session timeout
```

`idle_session_timeout` ends a connection that has been idle with no transaction open. That one is a matter of taste and often wrong, since a connection pool's whole purpose is to keep idle connections, and the module on [[from-application-code]] is where that argument belongs.

```console runnable
$ (printf 'set transaction_timeout = 500;\nbegin;\nselect 1;\n'; sleep 2; printf 'select 2;\n') | psql -q 2>&1 | grep -E 'FATAL|ERROR'
FATAL:  terminating connection due to transaction timeout
```

`transaction_timeout` is the newest of the three and the bluntest: a limit on the whole transaction, whether it is working or idle. A transaction that runs statements continuously for an hour is not idle and not running any one statement for long, so it escapes the other two, and this is the setting that catches it.

The messages are worth reading twice, because three of them are the client's only clue about what happened. The client sees the same lost-connection complaint every time, and the line above it is the only thing that distinguishes an idle-in-transaction timeout from a transaction timeout from an administrator terminating the session by hand.

## What it does not tell you

It does not tell you the past. Every number in the view is this instant, so a statement that ran for two minutes and finished leaves nothing behind here at all. Finding out that something was slow after it has stopped is the slow query log and the statement view, which is why all three exist.

It does not tell you progress. A statement that has been running for ten minutes does not say whether it is nearly done, and nothing in this view does. There is a separate set of progress views for the few commands that report it, which the module on [[the-server]] covers.

It does not tell you the plan. The statement text is there and the plan it is running is not, so a statement that is slow this time because it got a different plan looks exactly like a statement that is slow every time.

And reading it is a sample. A query that runs for a millisecond is almost never in the view, so a server doing thousands of those per second looks nearly idle from here. That is not a flaw to work around, it is the division of labour: this view is for things that last long enough to see, and the counters in the previous lesson are for everything else.

## MySQL

MySQL's equivalent is the process list, and it is the same idea with a quarter of the columns.

```console runnable
$ mysql -N -e "select concat(count(*), ' columns against the twenty-two of pg_stat_activity') from information_schema.columns where table_schema = 'information_schema' and table_name = 'PROCESSLIST'"
8 columns against the twenty-two of pg_stat_activity
```

```console runnable
$ mysql -N -e "select group_concat(concat(column_name, ' ', data_type) order by ordinal_position separator ', ') from information_schema.columns where table_schema = 'information_schema' and table_name = 'PROCESSLIST'"
ID bigint, USER varchar, HOST varchar, DB varchar, COMMAND varchar, TIME int, STATE varchar, INFO varchar
```

Eight columns: the connection id, the user, the host, the database, the command, the time, the state, and the statement. There is no wait event, no leader, no transaction id, no statement hash, and no `backend_start`, and the one timestamp PostgreSQL gives you four of is an integer.

```console runnable
$ (mysql -D pa_db -e "select count(*) from pa_m a join pa_m b on a.id = b.id + 1 where md5(a.note) < md5(b.note) and a.note <> repeat('z', 100)" > /dev/null 2>&1 &) ; until mysql -N -e "select count(*) from information_schema.processlist where id <> connection_id() and command = 'Query'" | grep -qx 1; do sleep 0.05; done ; mysql -e "select id > 0 as has_an_id, user, db, command, state, left(info, 45) as what_it_is_running from information_schema.processlist where id <> connection_id() and command = 'Query'"
has_an_id	user	db	command	state	what_it_is_running
1	learner	pa_db	Query	executing	select count(*) from pa_m a join pa_m b on a.
```

The command column is MySQL's state column, with values like `Query` and `Sleep`, and the state column is the finer detail of what the server is doing inside the statement. The time column is whole seconds since the command started, which is enough to find a long statement and not enough to find a slow one, and the statement is in `INFO`.

That column is cut off too, in a place that depends on how you ask.

```console runnable
$ mysql -N -e "select concat('information_schema gives ', length(info), ' characters') from information_schema.processlist where id <> connection_id() and command = 'Query'" ; mysql -N -e "show processlist" | awk -F'\t' '/md5/ {print "show processlist gives " length($8) " characters"}' ; mysql -N -e "show full processlist" | awk -F'\t' '/md5/ {print "show full processlist gives " length($8) " characters"}'
information_schema gives 121 characters
show processlist gives 100 characters
show full processlist gives 121 characters
```

`SHOW PROCESSLIST` cuts the statement at a hundred characters and `SHOW FULL PROCESSLIST` does not, and the information schema table never does. A hundred characters is short enough that the truncated form is often useless, so the habit worth having is to always say `FULL` or to read the table.

Stopping something is two statements rather than two functions.

```console runnable
$ mysql -N -e "kill query $(mysql -N -e "select id from information_schema.processlist where id <> connection_id() and command = 'Query'")" ; until mysql -N -e "select count(*) from information_schema.processlist where id <> connection_id() and command = 'Query'" | grep -qx 0; do sleep 0.1; done ; echo the query was killed and the connection is still there
the query was killed and the connection is still there
```

`KILL QUERY` ends the statement and leaves the connection, which is `pg_cancel_backend`, and a plain `KILL` ends the connection, which is `pg_terminate_backend`. The naming is the other way round from what the words suggest, which is worth being careful about on a production server.

What MySQL does not have here is the lock information.

```console runnable
$ mysql -N -e "select concat(count(*), ' tables exist for threads and locks and waits') from information_schema.tables where table_schema = 'performance_schema' and table_name in ('threads', 'data_locks', 'data_lock_waits', 'events_waits_current')"
4 tables exist for threads and locks and waits
```

```console runnable
$ mysql -N -e "select concat(count(*), ' rows in performance_schema.threads') from performance_schema.threads" ; mysql -N -e "select concat(count(*), ' rows in performance_schema.data_lock_waits') from performance_schema.data_lock_waits"
0 rows in performance_schema.threads
0 rows in performance_schema.data_lock_waits
```

The tables that would tell you who is blocking whom exist and are empty, because the performance schema is off on this machine, which the previous lesson's MySQL section went into. With it on, `data_lock_waits` is the closest thing to `pg_blocking_pids` and `threads` is a wider process list. With it off, the process list still works, because it comes from the server's own connection table rather than from the instrumentation, and a blocked statement shows up as a statement that has been running for a long time with no way to find out what it is behind.

## SQLite

SQLite has nothing like this, and the reason is the same one as in the previous lesson.

```console runnable
$ sqlite3 pa.db "select count(*) as pragmas_about_other_connections from pragma_pragma_list where name like '%process%' or name like '%connection%' or name like '%activity%'"
0
```

There is no process list because there is no server. Every connection is a library inside somebody's process, and a connection cannot see the others except through the lock on the file.

What it has instead is a limit on waiting for that lock.

```console runnable
$ sqlite3 pa.db "select name, 'is the only one about waiting' as note from pragma_pragma_list where name like '%busy%' or name like '%timeout%'"
busy_timeout|is the only one about waiting
```

```console runnable
$ ((printf 'begin immediate;\nupdate t set v = v + 1 where id = 1;\n'; sleep 10) | sqlite3 pa.db > /dev/null 2>&1 &) ; until test -f pa.db-journal; do sleep 0.05; done ; echo another connection is holding a write transaction
another connection is holding a write transaction
```

```console runnable
$ T1=$(date +%s%N) ; sqlite3 pa.db "update t set v = v + 1 where id = 2" ; T2=$(date +%s%N) ; echo "it gave up after $(( (T2 - T1) / 100000000 )) tenths of a second"
Error: stepping, database is locked (5)
it gave up after 0 tenths of a second
```

Immediately, with an error. A second connection that cannot get the write lock does not queue, it fails, which is the behaviour that makes people think SQLite cannot handle concurrency.

```console runnable
$ T1=$(date +%s%N) ; sqlite3 -cmd ".timeout 2000" pa.db "update t set v = v + 1 where id = 2" ; T2=$(date +%s%N) ; echo "with a timeout of two seconds it gave up after $(( (T2 - T1) / 100000000 )) tenths of a second"
Error: stepping, database is locked (5)
with a timeout of two seconds it gave up after 20 tenths of a second
```

With a busy timeout it retries for two seconds and then fails the same way. That is the whole of SQLite's answer to this lesson: no view of who is doing what, no way to ask who holds the lock, and one number that says how long to keep trying. The module on [[other-engines]] has the rest of the comparison, and the honest summary is that when a SQLite application needs to know what it is waiting for, the answer has to be built into the application.
## What to remember

`pg_stat_activity` needs nothing installed. It is one row per process the server is running, as of the moment you read it, and nothing in it survives.

Not every row is a session. Five of the seven kinds of process on an idle server are the server's own, with no database, no user and no statement, so a connection count that forgets `backend_type = 'client backend'` is wrong.

Your own row is always `active` and always running the query you are using to look.

`application_name` is the only column in the view the client controls, and setting it well is the cheapest monitoring improvement an application can make.

A session that is `active` and has a wait event is not using a processor. The wait event kind, one of `Lock` and `LWLock` and `IO` and `Client` and `Timeout` among others, is usually enough to know where to look.

Four of the columns are timestamps and none is a duration. Subtract them from `clock_timestamp()`, not from `now()`, which is the transaction's start time.

`idle` means no transaction open. `idle in transaction` means one is open and nothing is happening in it, and the dangerous version is the one whose `backend_xid` is filled in, because it has written.

For a session that is not active, the query column is the last statement that ran, not a running one.

`state_change` is how long the session has been in its current state, which is the number to threshold on for an idle transaction.

`pg_blocking_pids(pid)` returns the processes blocking one process, and joining it back to the view turns process ids into application names and states. The answer is often a transaction rather than a query.

A parallel query is several rows that share one `leader_pid`, each reporting the whole statement.

The statement text is cut to `track_activity_query_size`, one byte of which is the terminator, so a limit of 1024 yields 1023 characters. Raising it needs a restart.

`state = 'disabled'` means `track_activities` is off for that session. `<insufficient privilege>` in the query column means you are not that session's owner and do not have `pg_read_all_stats`.

`query_id` joins this view to `pg_stat_statements`, which answers whether a statement is slow right now or always.

`pg_cancel_backend` ends the statement and keeps the connection; `pg_terminate_backend` ends the connection. Try the cancel first. The second argument to the terminate waits and tells you whether the process is actually gone.

Five timeouts, all in milliseconds, all zero by default, all `user` context: `statement_timeout` for one statement's execution, `lock_timeout` for how long it waits for a lock, `idle_in_transaction_session_timeout` and `idle_session_timeout` for a connection doing nothing, and `transaction_timeout` for the whole transaction either way.

The client sees the same lost-connection complaint for all three connection timeouts, so the `FATAL` line above it is the only thing that says which one fired.

It does not tell you the past, the progress, or the plan, and a statement that takes a millisecond is almost never in it.

MySQL's process list has eight columns, a whole-second time, no wait events and no lock information without the performance schema. `KILL QUERY` is the cancel and a bare `KILL` is the terminate. `SHOW PROCESSLIST` cuts the statement at a hundred characters and `SHOW FULL PROCESSLIST` does not.

SQLite has no process list because it has no server. Its only answer is `busy_timeout`, which decides how long a blocked write retries before failing with the same error it would have given at once.

```quiz
id: pa-q1
question: A query counts the rows in pg_stat_activity to report how many connections the server has. What is wrong with it?
options:
  - text: Five of the seven kinds of process on an idle server are the server's own, so it needs backend_type = 'client backend'
    correct: true
  - text: Nothing, as long as it is run by a superuser
    why: Privileges change what the query column shows, not which rows exist. The checkpointer is still a row.
  - text: It misses connections that are idle
    why: An idle connection has a row with state idle. Nothing about being idle removes it from the view.
  - text: It double counts parallel workers
    why: It does, which is a second problem, but the workers are also not client backends, so the same filter removes them.
explain: The view is one row per process rather than one row per connection, which is also why a parallel query appears three times.
```
```quiz
id: pa-q2
question: A session shows state active with wait_event_type Lock. What is it doing?
options:
  - text: Executing a statement that is waiting for a lock, and using no processor while it waits
    correct: true
  - text: Holding a lock that something else wants
    why: The wait columns say what this process is waiting for, not what it holds. The holder was the session that was idle in a transaction.
  - text: Nothing, because active and waiting are contradictory
    why: They are not. Active means a statement is being executed, and the wait event says what that execution is currently blocked on.
  - text: Running a statement that is using a processor hard
    why: That is active with no wait event at all, which is what the parallel worker's row showed.
explain: Active plus a wait event is the most useful pair in the view, because the wait event names the resource rather than the symptom.
```
```quiz
id: pa-q3
question: Two sessions both show idle in transaction. One has backend_xid filled in and the other does not. Why does that matter?
options:
  - text: A transaction id is only assigned once a transaction writes, so the one that has it is holding row locks and holding vacuum back
    correct: true
  - text: The one without a transaction id is not really in a transaction
    why: It is; its state says so and its xact_start is set. It has simply not written anything yet.
  - text: The one without a transaction id is about to be rolled back
    why: Nothing in the view predicts that. Both will sit there until the client says something or a timeout fires.
  - text: The one with a transaction id is using more memory
    why: Memory is not what the column is about. What it costs the rest of the server is locks and the vacuum horizon.
explain: Both are worth a timeout, and the one that has written is the one that is actively costing the rest of the server something.
```
```quiz
id: pa-q4
question: A row shows state idle next to an expensive looking query. What does the query column mean here?
options:
  - text: It is the last statement that session ran, which finished some time ago
    correct: true
  - text: The statement is running and the state column is stale
    why: The state and the statement come from the same report. Idle means the statement is over.
  - text: The statement is queued and has not started
    why: There is no queue of statements. A session either executes one or waits for the client to send one.
  - text: The session is running the statement in a background worker
    why: A background worker for a parallel query has its own rows, and its leader's state would be active.
explain: An idle row with a frightening query in it is the most common false alarm this view produces.
```
```quiz
id: pa-q5
question: You have a blocked session's pid and want to know which session is blocking it, by name. What do you use?
options:
  - text: pg_blocking_pids on the waiter's pid, joined back to pg_stat_activity to turn the pids into names
    correct: true
  - text: The waiter's own wait_event column, which names the blocker
    why: It names what kind of thing is being waited for, such as a transactionid. It never names which process holds it.
  - text: The leader_pid column of the blocked session
    why: That column is about parallel workers and their leader. It is empty for an ordinary session.
  - text: pg_locks alone, since it has both sides of every lock
    why: It has them, as rows that have to be matched up by hand. The function does that matching for you.
explain: A pid tells you nothing on its own; the join gives you an application name and a state, which is what says where to go and look.
```
```quiz
id: pa-q6
question: A statement in the view is 1023 characters long and ends in the middle of a word. What happened and what fixes it?
options:
  - text: It was cut to track_activity_query_size, whose 1024 includes the terminating byte, and raising it needs a restart
    correct: true
  - text: The client sent only that much
    why: The client sent twelve hundred characters in the demonstration. The limit is on what the server keeps for the view.
  - text: The query column holds the normalized text, which is shorter
    why: Normalization is pg_stat_statements. This view keeps the statement as sent, up to the limit.
  - text: It can be raised with a reload, like most logging settings
    why: The space is allocated per connection when the server starts, so the setting is postmaster context.
explain: A statement cut off is usually still recognisable, unless the application puts the part you need in a trailing comment.
```
```quiz
id: pa-q7
question: A monitoring role reads the view and every query column says insufficient privilege. What is the fix?
options:
  - text: Grant it pg_read_all_stats, which is the predefined role for exactly this
    correct: true
  - text: Make it a superuser
    why: It works and it is far more than the job needs. The predefined role exists so that a monitoring user does not have to be one.
  - text: Turn track_activities on
    why: That is a different symptom. With tracking off the state reads disabled and the query is empty rather than masked.
  - text: Grant it select on pg_stat_activity
    why: It can already select from the view. What it lacks is permission to see other roles' details in the rows it reads.
explain: A role sees the details of its own sessions by default, which makes a fresh monitoring user report a server with no queries on it.
```
```quiz
id: pa-q8
question: A statement has been running for forty seconds and you want it to stop without breaking the application's connection pool. Which call, and why?
options:
  - text: pg_cancel_backend, because it ends the statement and leaves the connection open for the next one
    correct: true
  - text: pg_terminate_backend, because a cancel does not always work
    why: A cancel does not always work, which is a reason to check afterwards rather than to start with the blunter tool.
  - text: pg_terminate_backend with a timeout, because it reports whether the process has gone
    why: It does, and it still ends the connection. The timeout argument is about trusting the answer, not about being gentler.
  - text: Either one, since both abort the transaction
    why: Both abort the transaction and only one keeps the connection, which is the difference the application notices.
explain: A failed statement is an error an application can handle, and a broken connection is often a retry it does not do.
```
```quiz
id: pa-q9
question: A transaction runs short statements continuously for an hour, never idle and never slow. Which of the five timeouts can stop it?
options:
  - text: transaction_timeout, which limits the whole transaction whether it is working or idle
    correct: true
  - text: statement_timeout, since the transaction is made of statements
    why: It limits one statement's execution. Every statement here finishes well inside any sensible limit.
  - text: idle_in_transaction_session_timeout, since the transaction is open
    why: That one measures time spent idle with a transaction open, and this transaction is never idle.
  - text: idle_session_timeout, since the connection has been there an hour
    why: That measures a connection idle with no transaction open, which this one never is.
explain: The four older settings each have a gap, and a transaction that keeps busy for an hour falls through all of them.
```
```mistakes
- claim: pg_stat_activity needs the extension from the previous lesson.
  reality: It needs nothing. The server keeps this information for itself and thirty-four such views ship in the catalog.
- claim: Counting the rows in the view counts the connections.
  reality: It counts processes, including the checkpointer and the io workers and every parallel worker. Filter on backend_type.
- claim: A session that is active is using a processor.
  reality: Not if it has a wait event. The sleeper was active and waiting on a Timeout, and the blocked session was active and waiting on a Lock.
- claim: An idle session is idle from the server's point of view too.
  reality: Its wait event is Client and ClientRead. The server is blocked on the network waiting for the client to say something.
- claim: The query column shows what the session is running.
  reality: Only when the state is active. Otherwise it is the last statement that ran, which is where most false alarms come from.
- claim: Any idle in transaction session is equally bad.
  reality: The one with backend_xid filled in has written, so it holds row locks and holds vacuum back. The read-only one mostly just occupies a connection.
- claim: wait_event names the session that is blocking you.
  reality: It names the kind of thing being waited for. pg_blocking_pids names the process, and a join turns that into an application name.
- claim: now() is fine for working out how long a statement has been running.
  reality: now() is the transaction's start time, so inside a transaction it stops moving. Use clock_timestamp().
- claim: A query column that says insufficient privilege means the server is misconfigured.
  reality: It means the reader is not that session's owner and lacks pg_read_all_stats, which is the default for a new role.
- claim: pg_terminate_backend returning true means the process is gone.
  reality: Without the second argument it means the signal was sent. The two argument form waits and returns false if the process is still there.
```
```task
id: pa-read-a-session
title: "Read one session's row"
goal: |
  Nothing is built for you here beyond a small table `qa_s` with a thousand rows. Everything in this task is about the view.

  Start one session you can watch and read its row. A background session plus a loop that waits for it to appear is the whole technique, and a loop that waits for a condition is what to use rather than a fixed sleep. Write four files.

  1. `columns.txt` -- the line `the view has N columns and M of them are timestamps`, counted from the information schema.
  2. `state.txt` -- the line `the sleeper is S and waiting on T E`, from the row of a background session running `select pg_sleep(60)` with the application name `qa-sleep`, where `S` is its state and `T` and `E` are the two wait columns.
  3. `clocks.txt` -- the line `running over a second B1 and the transaction is the statement B2 and no leader B3`, where the three values compare `clock_timestamp()` with `query_start`, `xact_start` with `query_start`, and `leader_pid` with null.
  4. `cancel.txt` -- the line `the cancel returned B and then N sessions were left`, from cancelling that session and then counting the rows with its application name.
folder: /home/learner/lab/pa-lab/one
setup: |
  psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name like 'qa-%'" > /dev/null 2>&1
  psql -q -c "set client_min_messages = warning" -c "drop table if exists qa_s" -c "create table qa_s (id bigint primary key, amount int not null) with (autovacuum_enabled = off)" -c "insert into qa_s select g, g % 100 from generate_series(1, 1000) g" -c "vacuum (analyze) qa_s" > /dev/null
hints:
  - 'An application name can be set for one psql without touching anything else, by putting PGAPPNAME in front of the command.'
  - 'Wait for the condition you need rather than for a number of seconds, which here means looping until the statement has already been running for longer than you are about to ask about.'
  - 'A boolean concatenated into a string comes out as true or false, while a boolean read as a column of its own is the t or f psql prints, so two of these four files disagree about how to spell the same thing.'
checks:
  - name: the shape of the view
    run: cd /home/learner/lab/pa-lab/one && test -s columns.txt && cat columns.txt
    expect: |
      the view has 22 columns and 4 of them are timestamps
  - name: active, and waiting all the same
    run: cd /home/learner/lab/pa-lab/one && test -s state.txt && cat state.txt
    expect: |
      the sleeper is active and waiting on Timeout PgSleep
  - name: the three clocks
    run: cd /home/learner/lab/pa-lab/one && test -s clocks.txt && cat clocks.txt
    expect: |
      running over a second true and the transaction is the statement true and no leader true
  - name: the cancel landed
    run: cd /home/learner/lab/pa-lab/one && test -s cancel.txt && cat cancel.txt
    expect: |
      the cancel returned t and then 0 sessions were left
solution: |
  cd /home/learner/lab/pa-lab/one
  rm -f columns.txt state.txt clocks.txt cancel.txt
  psql -tAq -c "select 'the view has ' || count(*) || ' columns and ' || count(*) filter (where data_type like 'timestamp%') || ' of them are timestamps' from information_schema.columns where table_name = 'pg_stat_activity'" > columns.txt
  (PGAPPNAME=qa-sleep psql -q -c "select pg_sleep(60)" > /dev/null 2>&1 &)
  for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-sleep' and clock_timestamp() - query_start > interval '1 second'" | grep -qx 1 && break; sleep 0.1; done
  psql -tAq -c "select 'the sleeper is ' || state || ' and waiting on ' || wait_event_type || ' ' || wait_event from pg_stat_activity where application_name = 'qa-sleep'" > state.txt
  psql -tAq -c "select 'running over a second ' || ((clock_timestamp() - query_start) > interval '1 second') || ' and the transaction is the statement ' || (xact_start = query_start) || ' and no leader ' || (leader_pid is null) from pg_stat_activity where application_name = 'qa-sleep'" > clocks.txt
  C=$(psql -tAq -c "select pg_cancel_backend(pid) from pg_stat_activity where application_name = 'qa-sleep'")
  for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-sleep'" | grep -qx 0 && break; sleep 0.1; done
  N=$(psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-sleep'")
  echo "the cancel returned $C and then $N sessions were left" > cancel.txt
```

```task
id: pa-idle-and-blocked
title: "Idle, idle in transaction, and blocked"
goal: |
  The same `qa_s` is built with a thousand rows.

  Four background sessions, four different kinds of doing nothing or waiting, and the view tells them apart. Name them `qa-1-idle` for a session that ran a statement and is sitting at the prompt, `qa-2-read` for one that did the same inside a transaction, `qa-3-write` for one that updated the row with `id = 1` inside a transaction, and `qa-4-blocked` for one that then tried to update the same row. A session stays idle for as long as its input does not arrive, which a subshell that prints the statements and then sleeps will arrange. Write four files.

  1. `states.txt` -- one line per session for the first three, ordered by name, each `NAME STATE X` where `X` compares `backend_xid` with null.
  2. `waits.txt` -- the line `all three are waiting on T E`, from the distinct wait columns of those same three.
  3. `blocked.txt` -- the line `qa-4-blocked is S and waiting on T E`.
  4. `blocker.txt` -- the line `qa-4-blocked is blocked by N session and it is NAME which is STATE`, built with `pg_blocking_pids` and a join back to the view.
folder: /home/learner/lab/pa-lab/two
setup: |
  psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name like 'qa-%'" > /dev/null 2>&1
  psql -q -c "set client_min_messages = warning" -c "drop table if exists qa_s" -c "create table qa_s (id bigint primary key, amount int not null) with (autovacuum_enabled = off)" -c "insert into qa_s select g, g % 100 from generate_series(1, 1000) g" -c "vacuum (analyze) qa_s" > /dev/null
hints:
  - 'A transaction id is not assigned until a transaction writes, so one of the two sessions inside a transaction has none.'
  - 'Wait for each session to reach the state you want before starting the next one, and wait for the blocked one by its wait event kind rather than by its state.'
  - 'Terminate every session whose name begins with the same prefix when you are done, since a transaction left open holds a lock on the row.'
checks:
  - name: three kinds of doing nothing
    run: cd /home/learner/lab/pa-lab/two && test -s states.txt && cat states.txt
    expect: |
      qa-1-idle idle false
      qa-2-read idle in transaction false
      qa-3-write idle in transaction true
  - name: all of them waiting on the client
    run: cd /home/learner/lab/pa-lab/two && test -s waits.txt && cat waits.txt
    expect: |
      all three are waiting on Client ClientRead
  - name: the fourth is waiting on a lock
    run: cd /home/learner/lab/pa-lab/two && test -s blocked.txt && cat blocked.txt
    expect: |
      qa-4-blocked is active and waiting on Lock transactionid
  - name: and the view says who has it
    run: cd /home/learner/lab/pa-lab/two && test -s blocker.txt && cat blocker.txt
    expect: |
      qa-4-blocked is blocked by 1 session and it is qa-3-write which is idle in transaction
solution: |
  cd /home/learner/lab/pa-lab/two
  rm -f states.txt waits.txt blocked.txt blocker.txt
  psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name like 'qa-%'" > /dev/null
  ( (printf 'select amount from qa_s where id = 1;\n'; sleep 120) | PGAPPNAME=qa-1-idle psql -q > /dev/null 2>&1 &)
  for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-1-idle' and state = 'idle'" | grep -qx 1 && break; sleep 0.1; done
  ( (printf 'begin;\nselect amount from qa_s where id = 1;\n'; sleep 120) | PGAPPNAME=qa-2-read psql -q > /dev/null 2>&1 &)
  for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-2-read' and state = 'idle in transaction'" | grep -qx 1 && break; sleep 0.1; done
  ( (printf 'begin;\nupdate qa_s set amount = amount + 1 where id = 1;\n'; sleep 120) | PGAPPNAME=qa-3-write psql -q > /dev/null 2>&1 &)
  for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-3-write' and state = 'idle in transaction'" | grep -qx 1 && break; sleep 0.1; done
  psql -tAq -c "select application_name || ' ' || state || ' ' || (backend_xid is not null) from pg_stat_activity where application_name like 'qa-%' order by application_name" > states.txt
  psql -tAq -c "select 'all three are waiting on ' || string_agg(distinct wait_event_type || ' ' || wait_event, ', ') from pg_stat_activity where application_name like 'qa-%'" > waits.txt
  ( (printf 'update qa_s set amount = amount + 1 where id = 1;\n'; sleep 120) | PGAPPNAME=qa-4-blocked psql -q > /dev/null 2>&1 &)
  for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-4-blocked' and wait_event_type = 'Lock'" | grep -qx 1 && break; sleep 0.1; done
  psql -tAq -c "select application_name || ' is ' || state || ' and waiting on ' || wait_event_type || ' ' || wait_event from pg_stat_activity where application_name = 'qa-4-blocked'" > blocked.txt
  psql -tAq -c "select w.application_name || ' is blocked by ' || cardinality(pg_blocking_pids(w.pid)) || ' session and it is ' || b.application_name || ' which is ' || b.state from pg_stat_activity w join pg_stat_activity b on b.pid = any (pg_blocking_pids(w.pid)) where w.application_name = 'qa-4-blocked'" > blocker.txt
  psql -tAq -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name like 'qa-%'" > /dev/null
```

```task
id: pa-stop-it
title: "Make it stop"
goal: |
  The same `qa_s` is built with a thousand rows.

  Collect the messages. Four of the things in this lesson end a statement or a connection, and each one says something different to the client, which is worth having written down somewhere you can find it. The client's lost connection complaint is boilerplate, so keep only the lines that begin with `ERROR` or `FATAL`. Write four files.

  1. `settings.txt` -- the line `N timeouts, all in ms and all user context`, counted over the five timeout settings.
  2. `cancel.txt` -- the one line a cancelled statement produces, from a background session running `select pg_sleep(60)` under the name `qa-victim` that something else cancels.
  3. `terminate.txt` -- the one line a terminated connection produces, from the same arrangement with a terminate instead.
  4. `timeouts.txt` -- three lines in this order, from `statement_timeout`, from `idle_in_transaction_session_timeout` and from `transaction_timeout`, each set to a few hundred milliseconds in a session of its own.
folder: /home/learner/lab/pa-lab/three
setup: |
  psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name like 'qa-%'" > /dev/null 2>&1
  psql -q -c "set client_min_messages = warning" -c "drop table if exists qa_s" -c "create table qa_s (id bigint primary key, amount int not null) with (autovacuum_enabled = off)" -c "insert into qa_s select g, g % 100 from generate_series(1, 1000) g" -c "vacuum (analyze) qa_s" > /dev/null
hints:
  - 'To capture what a cancelled session is told, the session has to be the one in the foreground, so the cancelling has to happen in the background instead.'
  - 'The two connection timeouts need a session that goes idle, which means a subshell that prints the statements, sleeps longer than the timeout, and then prints one more statement to find out that the connection has gone.'
  - 'A timeout is in milliseconds, so it can be set to a plain integer with no units and no quotes.'
checks:
  - name: five of them, all alike
    run: cd /home/learner/lab/pa-lab/three && test -s settings.txt && cat settings.txt
    expect: |
      5 timeouts, all in ms and all user context
  - name: a cancel ends the statement
    run: cd /home/learner/lab/pa-lab/three && test -s cancel.txt && cat cancel.txt
    expect: |
      ERROR:  canceling statement due to user request
  - name: a terminate ends the connection
    run: cd /home/learner/lab/pa-lab/three && test -s terminate.txt && cat terminate.txt
    expect: |
      FATAL:  terminating connection due to administrator command
  - name: and three timeouts say three different things
    run: cd /home/learner/lab/pa-lab/three && test -s timeouts.txt && cat timeouts.txt
    expect: |
      ERROR:  canceling statement due to statement timeout
      FATAL:  terminating connection due to idle-in-transaction timeout
      FATAL:  terminating connection due to transaction timeout
solution: |
  cd /home/learner/lab/pa-lab/three
  rm -f settings.txt cancel.txt terminate.txt timeouts.txt
  psql -tAq -c "select count(*) || ' timeouts, all in ' || max(unit) || ' and all ' || max(context) || ' context' from pg_settings where name in ('statement_timeout', 'lock_timeout', 'idle_in_transaction_session_timeout', 'idle_session_timeout', 'transaction_timeout')" > settings.txt
  ( (for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-victim'" | grep -qx 1 && break; sleep 0.1; done; psql -tAq -c "select pg_cancel_backend(pid) from pg_stat_activity where application_name = 'qa-victim'" > /dev/null) &)
  PGAPPNAME=qa-victim psql -q -c "select pg_sleep(60)" 2>&1 | grep -E '^ERROR|^FATAL' > cancel.txt
  ( (for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'qa-victim'" | grep -qx 1 && break; sleep 0.1; done; psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name = 'qa-victim'" > /dev/null) &)
  PGAPPNAME=qa-victim psql -q -c "select pg_sleep(60)" 2>&1 | grep -E '^ERROR|^FATAL' > terminate.txt
  psql -q -c "set statement_timeout = 300" -c "select pg_sleep(5)" 2>&1 | grep -E '^ERROR|^FATAL' > timeouts.txt
  (printf 'set idle_in_transaction_session_timeout = 500;\nbegin;\nselect 1;\n'; sleep 2; printf 'select 2;\n') | psql -q 2>&1 | grep -E '^ERROR|^FATAL' >> timeouts.txt
  (printf 'set transaction_timeout = 500;\nbegin;\nselect 1;\n'; sleep 2; printf 'select 2;\n') | psql -q 2>&1 | grep -E '^ERROR|^FATAL' >> timeouts.txt
```
