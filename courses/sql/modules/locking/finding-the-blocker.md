---
id: finding-the-blocker
title: "Finding the blocker"
summary: "Everything in this module so far has been produced on purpose, with both sessions in view. In production you get the other half of the picture, which is one query that has not come back and no idea why. This lesson is the walk from that symptom to the session responsible, in one function and one query worth keeping somewhere you can find it at three in the morning, and then the decision at the end of the walk, which is not always to kill anything."
minutes: 50
objectives:
  - Find the sessions that are blocked, and what each one is waiting for
  - Name the session that is blocking them with pg_blocking_pids
  - Follow a chain of blocked sessions back to the one at its root
  - Read a blocked migration and the queue of readers behind it
  - Choose between cancelling a statement and terminating a connection
  - Set the timeouts that resolve this without anybody being woken up
  - Find the blocking transaction in MySQL, and explain why SQLite cannot
sources:
  - title: "PostgreSQL lock functions"
    url: https://www.postgresql.org/docs/18/functions-info.html#FUNCTIONS-INFO-SESSION
  - title: "PostgreSQL pg_stat_activity"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html#MONITORING-PG-STAT-ACTIVITY-VIEW
resources:
  - kind: reference
    title: "PostgreSQL server signalling functions"
    url: https://www.postgresql.org/docs/18/functions-admin.html#FUNCTIONS-ADMIN-SIGNAL
  - kind: reference
    title: "MySQL INNODB_TRX table"
    url: https://dev.mysql.com/doc/refman/8.4/en/information-schema-innodb-trx-table.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The four lessons before this one built the situation on purpose. Two sessions, both visible, one waiting for the other, and the answer known before the question was asked.

What actually happens is that a page stops loading. Somebody says the database is slow, a dashboard shows a count of connections going up, and one query in the log has been running for four minutes. Nobody knows which session is at fault, and the one thing everybody agrees on is that it should be dealt with before the next thing breaks.

That walk has three steps, and this lesson is all three. Find the sessions that are waiting. Name the session they are waiting for. Then decide what to do about it, which is the step people get wrong.

```console runnable
$ mkdir -p /home/learner/lab/fb-lab; cd /home/learner/lab/fb-lab; pwd
/home/learner/lab/fb-lab
```

```console runnable
$ psql -q -c "drop table if exists fb_t" 2>/dev/null; psql -q -c "create table fb_t (id int primary key, n int)" -c "insert into fb_t select g, 0 from generate_series(1, 3) g" -c "vacuum analyze fb_t"; psql -tAc "select count(*) from fb_t"
3
```

Three rows, and two sessions in a moment. One thing to set up first, though, which is not strictly about locks and makes everything below readable.

Every session in the examples sets its application name, with the environment variable psql reads for it. The server records it, every query in this lesson prints it, and the alternative is a column of process numbers that mean nothing to anybody. An application that sets this per job - the name of the service, or of the batch, or of the request - turns the triage query below from a puzzle into a sentence. It costs nothing and it is the single cheapest thing in this lesson.

## The one question to ask

```console runnable
$ ( { printf "begin;\nupdate fb_t set n = n + 1 where id = 1;\n"; sleep 10; printf "rollback;\n"; } | PGAPPNAME=nightly-report psql -q > /dev/null 2>&1 ) & ( sleep 2; PGAPPNAME=checkout-api psql -q -c "update fb_t set n = n + 1 where id = 1" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "1" ] && break; sleep 0.1; done; echo "-- the blocked session, as it sees itself:"; psql -tA -F'|' -c "select application_name, state, wait_event_type, wait_event from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0"; echo "-- and the answer to the only question that matters:"; psql -tAc "select pg_blocking_pids(pid)::text from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0" | sed -E 's/[0-9]+/<pid>/g'; wait; echo "-- both sessions have finished"
-- the blocked session, as it sees itself:
checkout-api|active|Lock|transactionid
-- and the answer to the only question that matters:
{<pid>}
-- both sessions have finished
```

Two facts, and the first is the one to recognise.

A blocked session is `active`. It is not idle, it is not in some special waiting state, and nothing in the state column distinguishes it from a session doing hard work. What distinguishes it is the pair of wait columns: the type is a lock, and the event names the kind of lock, which is the transaction identifier from the row locks lesson. A session with a wait event of this type has stopped and is not coming back until somebody else finishes.

The second fact is the function. Given a process number it returns the process numbers of the sessions that must finish first. An empty array means nothing is in the way. A non-empty one is the answer to the question everybody actually has, and it works for every kind of lock in this module - rows, tables, advisory keys, all of it.

It is not free, because it inspects the lock manager's state, so it belongs in a query somebody runs when something is wrong rather than in a dashboard that polls every second. [[monitoring]] is where the cheap continuous checks go.

## The query worth keeping

```console runnable
$ ( { printf "begin;\nupdate fb_t set n = n + 1 where id = 1;\n"; sleep 10; printf "rollback;\n"; } | PGAPPNAME=nightly-report psql -q > /dev/null 2>&1 ) & ( sleep 2; PGAPPNAME=checkout-api psql -q -c "update fb_t set n = n + 1 where id = 1" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "1" ] && break; sleep 0.1; done; psql -tA -F'|' -c "select a.application_name as blocked, a.wait_event_type || '/' || a.wait_event as waiting_for, b.application_name as blocked_by, b.state as blocker_state, b.query as blocker_last_statement from pg_stat_activity a cross join lateral unnest(pg_blocking_pids(a.pid)) as p(pid) join pg_stat_activity b on b.pid = p.pid"; echo "-- and how long the blocker has been like that:"; psql -tA -F'|' -c "select application_name, state, now() - xact_start > interval '1 second' as transaction_over_a_second, now() - state_change > interval '1 second' as in_this_state_over_a_second from pg_stat_activity where application_name = 'nightly-report'"; wait
checkout-api|Lock/transactionid|nightly-report|idle in transaction|update fb_t set n = n + 1 where id = 1;
-- and how long the blocker has been like that:
nightly-report|idle in transaction|t|t
```

This is the one to save somewhere you can find it. It takes every session that is blocked, expands its list of blockers into one row each, and joins back to the activity view to say who they are. Five columns, and the whole picture.

The last two are the ones that solve the problem. The state says `idle in transaction`, which means the blocker is not working. It is not slow, it is not stuck on anything, it is sitting there with an open transaction doing nothing at all. And the query column holds the statement it ran most recently, which is a statement that has already finished.

That last point is worth being blunt about, because it is the single commonest misreading of this view. The query column of an idle session is not what it is running. It is what it ran. Killing a session on the strength of a statement in that column, without looking at the state, means killing it for something it finished minutes ago.

The second query is the one that turns suspicion into a case. The transaction has been open for more than a second and the session has been in that state for more than a second, which in a real incident will be minutes, and a connection that has been idle in a transaction for minutes is a bug in an application that forgot to commit. [[from-application-code]] is where that bug lives, usually as an exception path that never reaches the commit.

## What the two of them are actually holding

```console runnable
$ ( { printf "begin;\nupdate fb_t set n = n + 1 where id = 1;\n"; sleep 8; printf "rollback;\n"; } | PGAPPNAME=nightly-report psql -q > /dev/null 2>&1 ) & ( sleep 1; PGAPPNAME=checkout-api psql -q -c "update fb_t set n = n + 1 where id = 1" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "1" ] && break; sleep 0.1; done; echo "-- every lock the two of them hold or want:"; psql -tA -F'|' -c "select a.application_name, l.locktype, coalesce(l.relation::regclass::text, '-') as relation, l.mode, l.granted from pg_locks l join pg_stat_activity a using (pid) where a.application_name in ('nightly-report', 'checkout-api') order by a.application_name, l.granted desc, l.locktype, relation"; echo "-- and the same answer from the view alone, without the function:"; psql -tA -F'|' -c "select w.application_name as waiter, h.application_name as holder, wl.locktype from pg_locks wl join pg_locks hl on wl.locktype = hl.locktype and wl.transactionid is not distinct from hl.transactionid and wl.relation is not distinct from hl.relation and wl.pid <> hl.pid join pg_stat_activity w on w.pid = wl.pid join pg_stat_activity h on h.pid = hl.pid where not wl.granted and hl.granted"; wait
-- every lock the two of them hold or want:
checkout-api|relation|fb_t|RowExclusiveLock|t
checkout-api|relation|fb_t_pkey|RowExclusiveLock|t
checkout-api|transactionid|-|ExclusiveLock|t
checkout-api|tuple|fb_t|ExclusiveLock|t
checkout-api|virtualxid|-|ExclusiveLock|t
checkout-api|transactionid|-|ShareLock|f
nightly-report|relation|fb_t|RowExclusiveLock|t
nightly-report|relation|fb_t_pkey|RowExclusiveLock|t
nightly-report|transactionid|-|ExclusiveLock|t
nightly-report|virtualxid|-|ExclusiveLock|t
-- and the same answer from the view alone, without the function:
checkout-api|nightly-report|transactionid
```

The function gives an answer and the view gives the reasons. Four locks each on the ordinary things, the table and its index and the session's own identifiers, and then two rows that matter: the waiter has a `tuple` lock granted, which is the queue position from the row locks lesson, and a share lock on a transaction identifier that it has not got. That last row is the wait, written down.

The second query is how this was done before the function existed, and it is worth seeing once. Join the view to itself on the thing being locked, keep the pairs where one side is waiting and the other is not, and you have the same answer. People wrote and rewrote that query for years, in versions that handled progressively more lock types, and then the function arrived and made it unnecessary. If you find such a query in an old runbook, this is what it was doing.

## A chain, not a pair

```console runnable
$ ( { printf "begin;\nupdate fb_t set n = n + 1 where id = 1;\n"; sleep 12; printf "rollback;\n"; } | PGAPPNAME=report psql -q > /dev/null 2>&1 ) & ( { sleep 1; printf "begin;\nupdate fb_t set n = n + 1 where id = 2;\n"; sleep 1; printf "update fb_t set n = n + 1 where id = 1;\n"; } | PGAPPNAME=invoice psql -q > /dev/null 2>&1 ) & ( sleep 4; PGAPPNAME=checkout psql -q -c "update fb_t set n = n + 1 where id = 2" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "2" ] && break; sleep 0.1; done; echo "-- who is waiting for whom:"; psql -tA -F'|' -c "select a.application_name as blocked, b.application_name as blocked_by from pg_stat_activity a cross join lateral unnest(pg_blocking_pids(a.pid)) as p(pid) join pg_stat_activity b on b.pid = p.pid order by 1"; echo "-- and the one at the root of it:"; psql -tAc "select b.application_name from pg_stat_activity b where exists (select 1 from pg_stat_activity a where b.pid = any(pg_blocking_pids(a.pid))) and cardinality(pg_blocking_pids(b.pid)) = 0"; wait
-- who is waiting for whom:
checkout|invoice
invoice|report
-- and the one at the root of it:
report
```

Three sessions and the thing nobody expects the first time.

The function answers a local question. Asked about the last session, it names the one immediately in front of it and says nothing about what is in front of that. So the pairs read as a chain, and the session that is actually at fault appears in the output only as a blocker, never as a blocked.

Which gives the second query, and it is the one to reach for when more than one thing is stuck. The root is a session that blocks somebody and is itself blocked by nobody. On a healthy server it returns no rows. During an incident it returns one row, and that row is the session to deal with. Everything else in the output will resolve on its own the moment it does.

## The queue behind a migration

```console runnable
$ ( { printf "begin;\nselect count(*) from fb_t;\n"; sleep 8; printf "rollback;\n"; } | PGAPPNAME=reader-one psql -q > /dev/null 2>&1 ) & ( sleep 1; PGAPPNAME=migration psql -q -c "alter table fb_t add column z int" > /dev/null 2>&1 ) & ( sleep 3; PGAPPNAME=reader-two psql -q -c "select count(*) from fb_t" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "2" ] && break; sleep 0.1; done; echo "-- one idle reader, one migration and one ordinary select:"; psql -tA -F'|' -c "select a.application_name as blocked, b.application_name as blocked_by, a.wait_event as waiting_for from pg_stat_activity a cross join lateral unnest(pg_blocking_pids(a.pid)) as p(pid) join pg_stat_activity b on b.pid = p.pid order by 1"; echo "-- and the one at the root of it:"; psql -tAc "select b.application_name from pg_stat_activity b where exists (select 1 from pg_stat_activity a where b.pid = any(pg_blocking_pids(a.pid))) and cardinality(pg_blocking_pids(b.pid)) = 0"; wait; echo "-- the queue drained as soon as the root let go:"; psql -tAc "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_name = 'fb_t'"; psql -q -c "alter table fb_t drop column z"; psql -tAc "select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_name = 'fb_t'"
-- one idle reader, one migration and one ordinary select:
migration|reader-one|relation
reader-two|migration|relation
-- and the one at the root of it:
reader-one
-- the queue drained as soon as the root let go:
id,n,z
id,n
```

The same three lines, with a migration in the middle, and the output is why every piece of advice about migrations sounds so nervous.

An idle reader holds the weakest lock there is. The migration wants the strongest and cannot have it. And the second reader, which wants the same weak lock the first reader already holds and does not conflict with it in the slightest, is blocked by the migration - because a request that cannot be granted queues on the table and later requests go behind it rather than past it.

The table locks lesson built this deliberately. The point here is what it looks like from the outside, which is an entire application hanging on one table with no obvious culprit among the sessions that are hanging. The root query names the one session nobody would have suspected: a reader, holding the weakest lock in the system, inside a transaction it forgot to close. The chain drained the moment it let go, and the column it had been holding up appeared.

The last two lines are housekeeping, putting the table back as it was. [[changing-a-live-schema]] is where the safe way to run that migration belongs.

## Cancel does nothing to an idle transaction

```console runnable
$ psql -q -c "update fb_t set n = 0"; ( { printf "begin;\nupdate fb_t set n = n + 1 where id = 3;\n"; sleep 5; printf "rollback;\n"; } | PGAPPNAME=nightly-report psql -q > /dev/null 2>&1 ) & ( sleep 1; PGAPPNAME=checkout-api psql -q -c "update fb_t set n = n + 1 where id = 3" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "1" ] && break; sleep 0.1; done; echo "-- cancelling the blocker:"; psql -tAc "select pg_cancel_backend(pid) from pg_stat_activity where application_name = 'nightly-report'"; echo "-- the blocker, and the session still waiting for it:"; psql -tA -F'|' -c "select application_name, state from pg_stat_activity where application_name in ('nightly-report', 'checkout-api') order by application_name"; echo "-- terminating it instead:"; psql -tAc "select pg_terminate_backend(pid) from pg_stat_activity where application_name = 'nightly-report'"; for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "0" ] && break; sleep 0.1; done; echo "-- and the waiter got through:"; psql -tA -F'|' -c "select id, n from fb_t where id = 3"; wait
-- cancelling the blocker:
t
-- the blocker, and the session still waiting for it:
checkout-api|active
nightly-report|idle in transaction
-- terminating it instead:
t
-- and the waiter got through:
3|1
```

Two functions, and the difference between them is the most useful thing in this lesson.

One cancels the statement a session is running. The other ends the connection. Both returned true, because both mean the signal was sent to a live process, and neither tells you anything about what the signal achieved.

Look at what the cancel achieved. Nothing. It returned true, the blocker is still there, still idle in a transaction, and the session waiting for it is still waiting. That is not a failure of the function: the session had no statement to cancel, so there was nothing for it to do. The transaction is still open because a transaction is not a statement.

So for the commonest blocker there is - a connection idle in a transaction - the gentle option does not work, and the only thing that does is ending the connection. That rolls the transaction back, the waiter gets the row immediately, and the application that owned the connection gets an error it should have been handling anyway.

The habit to take from this is to read the state before choosing. A blocker that is `active` is running something, and cancelling the statement is the right first move because it leaves the connection and its transaction intact. A blocker that is idle in a transaction has nothing to cancel, and terminating it is the only thing that will help.

## The settings that mean nobody has to run any of this

```console runnable
$ psql -tA -F'|' -c "select name, setting, unit from pg_settings where name in ('idle_in_transaction_session_timeout', 'statement_timeout', 'lock_timeout', 'log_lock_waits') order by name"
idle_in_transaction_session_timeout|0|ms
lock_timeout|0|ms
log_lock_waits|off|
statement_timeout|0|ms
```

Four settings, every one of them off.

The first is the one that matters here, and the whole lesson above is what it costs not to set it. A session idle inside a transaction for longer than the limit is disconnected by the server, and its transaction is rolled back. The second two bound a statement and a lock wait, and the fourth logs the waits so that the next incident starts with evidence rather than with guessing. [[transactions]] covers all four as settings; this is what the first one looks like when it is doing its job.

```console runnable
$ cd /home/learner/lab/fb-lab; psql -q -c "update fb_t set n = 0"; ( { printf "set idle_in_transaction_session_timeout = '2s';\nbegin;\nupdate fb_t set n = n + 1 where id = 2;\n"; sleep 6; printf "select 1;\n"; } | PGAPPNAME=nightly-report psql -q -tA > ir.out 2>&1 ) & ( sleep 1; PGAPPNAME=checkout-api psql -q -tA -F'|' -c "update fb_t set n = n + 1 where id = 2" -c "select id, n from fb_t where id = 2" > ck.out 2>&1 ) & wait; echo "-- what the blocker was told, the next time it said anything:"; cat ir.out; echo "-- and the waiter, which needed no help from anybody:"; cat ck.out
-- what the blocker was told, the next time it said anything:
FATAL:  terminating connection due to idle-in-transaction timeout
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
-- and the waiter, which needed no help from anybody:
2|1
```

The blocker was killed by the server two seconds into its idle transaction. The waiter, which had asked for the same row a second in, got it immediately and finished, and nobody ran a single query to make that happen.

The blocker found out the next time it tried to say anything, which is the part applications have to be ready for: the connection is already gone, and the error arrives on the next statement rather than at the moment of the disconnection. Note what the limit does not do. A session idle outside a transaction is left alone, because it is holding nothing. The setting is specific to the one state that causes this problem.

## MySQL names the two transactions

```console runnable
$ mysql learner -N -B -e "drop table if exists fb_m"; mysql learner -N -B -e "create table fb_m (id int primary key, n int) engine=innodb; insert into fb_m values (1, 0), (2, 0); select count(*) from fb_m"
2
```

```console runnable
$ ( { printf "begin;\nupdate fb_m set n = n + 1 where id = 1;\n"; sleep 8; } | mysql learner -N -B > /dev/null 2>&1 ) & ( { sleep 1; printf "update fb_m set n = n + 1 where id = 1;\n"; } | mysql learner -N -B > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(mysql learner -N -B -e "select count(*) from information_schema.innodb_trx where trx_state = 'LOCK WAIT'")" = "1" ] && break; sleep 0.1; done; echo "-- the two transactions InnoDB knows about:"; mysql learner -N -B -e "select trx_state, coalesce(trx_query, '(nothing running)') as statement, trx_wait_started is not null as is_waiting, trx_rows_modified from information_schema.innodb_trx order by trx_started"; echo "-- the blocker, in the process list:"; mysql learner -N -B -e "select p.user, p.command, coalesce(nullif(p.state, ''), '(none)') as state from information_schema.processlist p join information_schema.innodb_trx t on t.trx_mysql_thread_id = p.id where t.trx_state = 'RUNNING'"; ID=$(mysql learner -N -B -e "select trx_mysql_thread_id from information_schema.innodb_trx where trx_state = 'RUNNING'"); mysql learner -N -B -e "kill $ID" && echo "-- killed, with nothing to say about it"; for i in $(seq 1 300); do [ "$(mysql learner -N -B -e "select count(*) from information_schema.innodb_trx")" = "0" ] && break; sleep 0.1; done; echo "-- and the waiter got through:"; mysql learner -N -B -e "select id, n from fb_m where id = 1"; wait
-- the two transactions InnoDB knows about:
RUNNING	(nothing running)	0	1
LOCK WAIT	update fb_m set n = n + 1 where id = 1	1	0
-- the blocker, in the process list:
learner	Sleep	(none)
-- killed, with nothing to say about it
-- and the waiter got through:
1	1
```

Two rows in a table of transactions, and everything the walk needs.

The states say it outright: one is running, one is waiting for a lock. The statement column holds nothing for the first, which is the same fact as PostgreSQL's idle in transaction expressed differently - the transaction is open and no statement is running - and holds the blocked statement for the second. The modification count tells you the running one has changed a row and is therefore holding something.

There is a view that lists lock waits as a tidy pair of transactions, in the system schema, and it depends on the performance schema, which is off on this server. Without it the table above is what there is, and it is enough: one row waiting, one row running, and the identifier that joins them to the process list. The process list is where the connection's user and its command are, with the command for the blocker reading `Sleep`, which is MySQL's way of saying the same thing a third time.

Ending it is one statement, naming the connection's identifier rather than a process, and like PostgreSQL's terminate it says nothing at all when it works. The waiter got its row.

The two differences from PostgreSQL to keep in mind are that MySQL has no equivalent of the cancel-versus-terminate choice at this level, and that the lock wait would have ended by itself after fifty seconds, since InnoDB bounds it by default. A MySQL application has always had to handle that error.

## SQLite has nothing to tell you

```console runnable
$ cd /home/learner/lab/fb-lab; rm -f fb.db; sqlite3 fb.db "create table fb_s (id integer primary key, n int); insert into fb_s values (1, 0);"; ( { printf "begin exclusive;\nupdate fb_s set n = n + 1 where id = 1;\n"; sleep 4; printf "rollback;\n"; } | sqlite3 fb.db > /dev/null 2>&1 ) & sleep 1; echo "-- a second connection, and everything the database will tell you about it:"; sqlite3 fb.db "update fb_s set n = n + 1 where id = 1" 2>&1 | head -1; echo "-- so you ask the operating system instead, and count the processes holding the file:"; fuser fb.db 2>/dev/null | tr ' ' '\n' | grep -c .; wait
-- a second connection, and everything the database will tell you about it:
Error: in prepare, database is locked (5)
-- so you ask the operating system instead, and count the processes holding the file:
1
```

There is no server, so there is no view of who is connected, and the error names no holder because nothing in the library knows who it is.

What is holding the database is a process on the machine, and the way to find it is to ask the operating system which processes have the file open. That is the honest answer, and it is also the reason the file-based model is simple: there is no session to inspect, no transaction to cancel and nobody to terminate. If a process is holding the database too long, the fix is in that process or in a retry period on everybody else, both of which were covered in the earlier lessons.

## What to take from this

A blocked session looks exactly like a busy one. The two columns that tell them apart are the wait event type and the wait event, and the function that names the culprit takes a process number and gives back process numbers.

Save the triage query. Set an application name on every connection so that its output is a sentence rather than a list of numbers. And read the whole row before acting, because the state is what tells you whether the statement in the query column is running or finished.

When more than one session is stuck, do not look at the longest wait. Look for the session that blocks somebody and is blocked by nobody, because that is the only one worth touching and everything else is downstream of it.

Then choose by state. An active blocker can have its statement cancelled. An idle transaction cannot, and terminating the connection is the only thing that works. And the setting that would have made the whole walk unnecessary is one line and is off by default.

```quiz
id: fb-what-it-looks-like
question: What does the state column say for a session that is blocked waiting for a lock?
options:
  - text: active, exactly as for a session doing work
    correct: true
  - text: waiting
  - text: idle in transaction
  - text: blocked
explain: Nothing in the state distinguishes a blocked session. The two wait columns do - a wait event type of Lock, and an event naming the kind of lock.
```

```quiz
id: fb-what-the-function-returns
question: What does pg_blocking_pids return for a given process number?
options:
  - text: The process numbers of the sessions that must finish before this one can proceed
    correct: true
  - text: The process numbers of every session this one is blocking
  - text: The one process number at the root of the chain
  - text: The number of sessions waiting behind this one
explain: It answers a local question about one session, and an empty array means nothing is in the way.
```

```quiz
id: fb-the-query-column
question: A blocker is idle in transaction and its query column holds an update statement. What does that statement tell you?
options:
  - text: What the session ran most recently, which has already finished
    correct: true
  - text: What the session is running right now
  - text: What the session will run when it is unblocked
  - text: The statement that is holding the lock open
explain: The query column of an idle session is history. Reading it as current work is the commonest misreading of the view, and it leads to killing a session for something it finished minutes ago.
```

```quiz
id: fb-the-chain
question: Session C is blocked by B, and B is blocked by A. What does pg_blocking_pids return for C?
options:
  - text: B only
    correct: true
  - text: A only
  - text: Both A and B
  - text: Nothing, because C is not directly blocked
explain: The function names what is immediately in front of a session. Following the chain back is a second step, and the session at fault appears in the output only as a blocker.
```

```quiz
id: fb-the-root
question: Which session should you act on when several are blocked in a chain?
options:
  - text: The one that blocks somebody and is itself blocked by nobody
    correct: true
  - text: The one that has been waiting longest
  - text: The one holding the most locks
  - text: Every session in the chain, from the back forwards
explain: Everything else in the chain is downstream and resolves on its own the moment the root lets go. On a healthy server the root query returns no rows at all.
```

```quiz
id: fb-the-migration-queue
question: An idle reader holds a weak lock, a migration is waiting for the strongest one, and a second plain select arrives. What is the second select blocked by?
options:
  - text: The migration, because its ungranted request queues on the table and later requests go behind it
    correct: true
  - text: The first reader, since they want the same lock
  - text: Nothing - the two readers do not conflict, so it proceeds
  - text: Both the reader and the migration
explain: The two readers do not conflict at all. The queue is what converts one blocked migration into an application that hangs on one table.
```

```quiz
id: fb-cancel-vs-terminate
question: What does pg_cancel_backend achieve against a session that is idle in a transaction?
options:
  - text: Nothing - it returns true, and there is no statement to cancel
    correct: true
  - text: It rolls the transaction back and releases the locks
  - text: It returns false, since the session is not running anything
  - text: It closes the transaction but leaves the connection open
explain: A transaction is not a statement. For the commonest blocker there is, ending the connection is the only thing that helps.
```

```quiz
id: fb-the-setting
question: Which setting would have resolved the whole incident without anybody running a query?
options:
  - text: idle_in_transaction_session_timeout, which disconnects a session idle inside a transaction
    correct: true
  - text: statement_timeout, which bounds how long one statement may run
  - text: lock_timeout, which bounds how long a session waits for a lock
  - text: log_lock_waits, which records waits in the server log
explain: The others bound the waiter or record the evidence. Only the first one deals with the blocker, and a session idle outside a transaction is left alone because it holds nothing.
```

```quiz
id: fb-mysql
question: In MySQL, with the performance schema off, where do you find the blocked and the blocking transaction?
options:
  - text: In the InnoDB transaction table, as a row in LOCK WAIT state and a row in RUNNING state
    correct: true
  - text: In the lock waits view in the system schema
  - text: In the process list, which marks one connection as blocked
  - text: Nowhere - it has to be read out of the engine status text
explain: The tidy lock waits view depends on the performance schema. The transaction table does not, and its two rows plus the process list are enough to name the connection and kill it.
```

```mistakes
- claim: A blocked session can be spotted by its state.
  fix: Its state is active, like any busy session. The wait event type and wait event are what distinguish it.
- claim: The query column shows what the blocking session is running.
  fix: For an idle session it shows what it last ran. Read the state first, or you will kill a connection for a statement that finished minutes ago.
- claim: pg_blocking_pids gives the session at the root of the problem.
  fix: It gives the direct blockers only. The root is found with a second query, as the session that blocks somebody and is blocked by nobody.
- claim: The session that has been waiting longest is the one to kill.
  fix: It is usually the furthest downstream, and killing it changes nothing. The root is the one worth touching.
- claim: Cancelling is the safe first thing to try on any blocker.
  fix: It is the right first move for an active blocker and achieves nothing at all against an idle transaction, which is the commonest kind.
- claim: pg_cancel_backend returning true means the statement was cancelled.
  fix: It means the signal was sent to a live process. Check the state afterwards to find out what it achieved.
- claim: Two plain selects on one table cannot block each other.
  fix: They cannot conflict, but either can queue behind a migration that is itself waiting, which is what takes applications down.
- claim: A query against pg_blocking_pids is cheap enough to poll continuously.
  fix: It inspects the lock manager. Run it when something is wrong, and keep the continuous checks to the counters.
- claim: idle_in_transaction_session_timeout will disconnect idle connections.
  fix: Only ones idle inside a transaction. A connection sitting in a pool with no transaction open is holding nothing and is left alone.
- claim: An application does not need to handle the server closing its connection.
  fix: It finds out on its next statement, long after the disconnection. Any application running against a server with these timeouts set has to handle that error.
```

## Practice

Three tasks, each in its own folder with its own table.

```task
id: xb-name-the-blocker
title: Name the blocker
goal: |
  Work in `/home/learner/lab/fb-lab/one`. The table `fa_t (id int primary key, n int)` holds three
  rows with `n` at zero.

  Start a background session whose application name is `nightly` which opens a transaction, adds one
  to row one and then goes idle inside that transaction for several seconds. A second later start one
  whose application name is `checkout` which adds one to the same row, and wait until the server
  really shows a blocked session before you ask anything.

  Record in `waiter.txt` the blocked session as `application_name|state|wait_event_type|wait_event`,
  and in `blockers.txt` how many sessions it is waiting for.

  Record in `triage.txt` one line as `blocked|blocked_by|blocker_state|blocker_last_statement`, and
  in `root.txt` the application name of the session that blocks somebody and is blocked by nobody.
folder: /home/learner/lab/fb-lab/one
setup: |
  mkdir -p /home/learner/lab/fb-lab/one
  rm -f /home/learner/lab/fb-lab/one/*.txt
  psql -q -c "drop table if exists fa_t" 2>/dev/null
  psql -q -c "create table fa_t (id int primary key, n int)" -c "insert into fa_t select g, 0 from generate_series(1, 3) g" -c "vacuum analyze fa_t"
hints:
  - 'Set the application name with the PGAPPNAME environment variable in front of psql.'
  - 'A session that is idle in a transaction is one that ran begin and a statement and then had nothing more sent to it, which a printf piped into psql with a sleep in the middle produces.'
  - 'Poll until the count of sessions with a non-empty blocking list reaches one before asking anything else.'
solution: |
  cd /home/learner/lab/fb-lab/one
  ( { printf "begin;\nupdate fa_t set n = n + 1 where id = 1;\n"; sleep 8; printf "rollback;\n"; } | PGAPPNAME=nightly psql -q > /dev/null 2>&1 ) &
  ( sleep 1; PGAPPNAME=checkout psql -q -c "update fa_t set n = n + 1 where id = 1" > /dev/null 2>&1 ) &
  for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "1" ] && break; sleep 0.1; done
  psql -tA -F'|' -c "select application_name, state, wait_event_type, wait_event from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0" > waiter.txt
  psql -tAc "select cardinality(pg_blocking_pids(pid)) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0" > blockers.txt
  psql -tA -F'|' -c "select a.application_name, b.application_name, b.state, b.query from pg_stat_activity a cross join lateral unnest(pg_blocking_pids(a.pid)) as p(pid) join pg_stat_activity b on b.pid = p.pid" > triage.txt
  psql -tAc "select b.application_name from pg_stat_activity b where exists (select 1 from pg_stat_activity a where b.pid = any(pg_blocking_pids(a.pid))) and cardinality(pg_blocking_pids(b.pid)) = 0" > root.txt
  wait
checks:
  - name: The blocked session is active, and waiting on a lock
    run: cd /home/learner/lab/fb-lab/one && test -s waiter.txt && cat waiter.txt
    expect: |
      checkout|active|Lock|transactionid
  - name: It is waiting for exactly one session
    run: cd /home/learner/lab/fb-lab/one && test -s blockers.txt && cat blockers.txt
    expect: |
      1
  - name: The blocker is idle in a transaction, and its query is history
    run: cd /home/learner/lab/fb-lab/one && test -s triage.txt && cat triage.txt
    expect: |
      checkout|nightly|idle in transaction|update fa_t set n = n + 1 where id = 1;
  - name: And the root of it has a name
    run: cd /home/learner/lab/fb-lab/one && test -s root.txt && cat root.txt
    expect: |
      nightly
```

```task
id: xb-follow-the-chain
title: Follow the chain to its root
goal: |
  Work in `/home/learner/lab/fb-lab/two`. The table `fb_c (id int primary key, n int)` holds two rows
  with `n` at zero.

  Build a chain of three sessions on two rows. The one called `one` opens a transaction, adds one to
  row one and stays idle in it for twelve seconds. The one called `two` starts a second later, opens a
  transaction, adds one to row two, waits a second and then asks for row one. The one called `three`
  starts four seconds in and adds one to row two.

  Once the server shows two blocked sessions, record in `blocked.txt` how many there are, in
  `pairs.txt` one line per pair as `blocked|blocked_by` in order of the blocked name, and in
  `root.txt` the name of the session at the root.

  Then let all three finish and record in `final.txt` the two rows as `id|n` in id order, which proves
  every one of the three increments landed.
folder: /home/learner/lab/fb-lab/two
setup: |
  mkdir -p /home/learner/lab/fb-lab/two
  rm -f /home/learner/lab/fb-lab/two/*.txt
  psql -q -c "drop table if exists fb_c" 2>/dev/null
  psql -q -c "create table fb_c (id int primary key, n int)" -c "insert into fb_c select g, 0 from generate_series(1, 2) g" -c "vacuum analyze fb_c"
hints:
  - 'For a real chain each session has to wait for a different row, so the middle one must hold one row and then ask for the other.'
  - 'Expanding the blocking list with a lateral unnest and joining back to the activity view turns process numbers into names.'
  - 'The root is the session that appears as somebody blocker and has an empty blocking list of its own.'
solution: |
  cd /home/learner/lab/fb-lab/two
  ( { printf "begin;\nupdate fb_c set n = n + 1 where id = 1;\n"; sleep 12; printf "commit;\n"; } | PGAPPNAME=one psql -q > /dev/null 2>&1 ) &
  ( { sleep 1; printf "begin;\nupdate fb_c set n = n + 1 where id = 2;\n"; sleep 1; printf "update fb_c set n = n + 1 where id = 1;\ncommit;\n"; } | PGAPPNAME=two psql -q > /dev/null 2>&1 ) &
  ( sleep 4; PGAPPNAME=three psql -q -c "update fb_c set n = n + 1 where id = 2" > /dev/null 2>&1 ) &
  for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "2" ] && break; sleep 0.1; done
  psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0" > blocked.txt
  psql -tA -F'|' -c "select a.application_name as blocked, b.application_name as blocked_by from pg_stat_activity a cross join lateral unnest(pg_blocking_pids(a.pid)) as p(pid) join pg_stat_activity b on b.pid = p.pid order by 1" > pairs.txt
  psql -tAc "select b.application_name from pg_stat_activity b where exists (select 1 from pg_stat_activity a where b.pid = any(pg_blocking_pids(a.pid))) and cardinality(pg_blocking_pids(b.pid)) = 0" > root.txt
  wait
  psql -tA -F'|' -c "select id, n from fb_c order by id" > final.txt
checks:
  - name: Two sessions are stuck
    run: cd /home/learner/lab/fb-lab/two && test -s blocked.txt && cat blocked.txt
    expect: |
      2
  - name: Each names only the one in front of it
    run: cd /home/learner/lab/fb-lab/two && test -s pairs.txt && cat pairs.txt
    expect: |
      three|two
      two|one
  - name: And only one of them is at the root
    run: cd /home/learner/lab/fb-lab/two && test -s root.txt && cat root.txt
    expect: |
      one
  - name: The whole chain drained once it let go
    run: cd /home/learner/lab/fb-lab/two && test -s final.txt && cat final.txt
    expect: |
      1|2
      2|2
```

```task
id: xb-cancel-then-terminate
title: Cancel, terminate, and the setting that does it for you
goal: |
  Work in `/home/learner/lab/fb-lab/three`. The table `fc_t (id int primary key, n int)` holds one row
  with `n` at zero.

  Start a session called `holder` which opens a transaction, adds one to the row and then goes idle
  inside it for six seconds, and a second later one called `waiter` which adds one to the same row.

  Once the server shows a blocked session, cancel the blocker and record in `cancelled.txt` what the
  cancel returned, then the blocker as `application_name|state`, then how many sessions are still
  blocked. Then terminate it and record in `terminated.txt` what that returned and, once nothing is
  blocked any more, how many sessions are blocked. Record the row as `id|n` in `value.txt`.

  Finally reset the row to zero and do the whole thing again with no intervention at all, except that
  the holder bounds its own idle time in a transaction to two seconds. Record in `auto.txt` the first
  line the holder was told the next time it ran a statement, followed by the row as `id|n` as the
  waiter read it back.
folder: /home/learner/lab/fb-lab/three
setup: |
  mkdir -p /home/learner/lab/fb-lab/three
  rm -f /home/learner/lab/fb-lab/three/*.txt /home/learner/lab/fb-lab/three/*.out
  psql -q -c "drop table if exists fc_t" 2>/dev/null
  psql -q -c "create table fc_t (id int primary key, n int)" -c "insert into fc_t values (1, 0)" -c "vacuum analyze fc_t"
hints:
  - 'Both signalling functions take a process number, which a subquery on the activity view can look up by application name.'
  - 'After the cancel, read the blocker state straight away - there is no statement for it to interrupt, so nothing will change no matter how long you wait.'
  - 'The holder can set its own idle-in-transaction limit as its first statement, before it opens the transaction.'
solution: |
  cd /home/learner/lab/fb-lab/three
  ( { printf "begin;\nupdate fc_t set n = n + 1 where id = 1;\n"; sleep 6; printf "rollback;\n"; } | PGAPPNAME=holder psql -q > /dev/null 2>&1 ) &
  ( sleep 1; PGAPPNAME=waiter psql -q -c "update fc_t set n = n + 1 where id = 1" > /dev/null 2>&1 ) &
  for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "1" ] && break; sleep 0.1; done
  psql -tAc "select pg_cancel_backend(pid) from pg_stat_activity where application_name = 'holder'" > cancelled.txt
  psql -tA -F'|' -c "select application_name, state from pg_stat_activity where application_name = 'holder'" >> cancelled.txt
  psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0" >> cancelled.txt
  psql -tAc "select pg_terminate_backend(pid) from pg_stat_activity where application_name = 'holder'" > terminated.txt
  for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0")" = "0" ] && break; sleep 0.1; done
  psql -tAc "select count(*) from pg_stat_activity where cardinality(pg_blocking_pids(pid)) > 0" >> terminated.txt
  psql -tA -F'|' -c "select id, n from fc_t where id = 1" > value.txt
  wait
  psql -q -c "update fc_t set n = 0"
  ( { printf "set idle_in_transaction_session_timeout = '2s';\nbegin;\nupdate fc_t set n = n + 1 where id = 1;\n"; sleep 6; printf "select 1;\n"; } | PGAPPNAME=holder psql -q -tA > h.out 2>&1 ) &
  ( sleep 1; PGAPPNAME=waiter psql -q -tA -F'|' -c "update fc_t set n = n + 1 where id = 1" -c "select id, n from fc_t where id = 1" > w.out 2>&1 ) &
  wait
  head -1 h.out > auto.txt
  cat w.out >> auto.txt
checks:
  - name: The cancel returned true and achieved nothing
    run: cd /home/learner/lab/fb-lab/three && test -s cancelled.txt && cat cancelled.txt
    expect: |
      t
      holder|idle in transaction
      1
  - name: Terminating the connection is what released it
    run: cd /home/learner/lab/fb-lab/three && test -s terminated.txt && cat terminated.txt
    expect: |
      t
      0
  - name: And the waiter had its row
    run: cd /home/learner/lab/fb-lab/three && test -s value.txt && cat value.txt
    expect: |
      1|1
  - name: The server does the same job on its own, and tells the blocker late
    run: cd /home/learner/lab/fb-lab/three && test -s auto.txt && cat auto.txt
    expect: |
      FATAL:  terminating connection due to idle-in-transaction timeout
      1|1
```
