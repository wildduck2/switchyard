---
id: listen-and-notify
title: "LISTEN and NOTIFY"
summary: "A worker that polls a queue table every second is doing a hundred thousand pointless queries a day and still taking a second to notice a job. This server can tell it instead. The mechanism is two statements and it takes about ten minutes to learn; the rest of the lesson is the list of things it does not promise, because every one of them has put a job queue into production with jobs that silently never ran."
minutes: 50
objectives:
  - Send and receive a notification with NOTIFY and LISTEN
  - Say exactly when a notification is delivered and when the client finds out
  - Name what collapses, what is lost, and what is never stored
  - Wake a worker from a trigger on the queue table
  - Choose between a trigger that fires per row and one that fires per statement
  - Treat the payload as a hint and drain the queue in a loop
  - Fall back to polling where there is no notification at all
sources:
  - title: "PostgreSQL NOTIFY"
    url: https://www.postgresql.org/docs/18/sql-notify.html
  - title: "PostgreSQL LISTEN"
    url: https://www.postgresql.org/docs/18/sql-listen.html
resources:
  - kind: reference
    title: "PostgreSQL notification functions"
    url: https://www.postgresql.org/docs/18/functions-info.html#FUNCTIONS-INFO-NOTIFY
  - kind: reference
    title: "MySQL locking reads"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The queue in the previous lesson works and has one flaw, which is that nothing tells the worker a job has arrived. A worker that asks every second does about ninety thousand pointless queries a day and still takes up to a second to notice work that was ready immediately, and a worker that asks every ten seconds does fewer and takes longer.

This server can tell it instead. Two statements, one to ask to be told and one to tell, and the delay goes from the poll interval to the time it takes a packet to cross a socket.

The mechanism takes ten minutes to learn. The rest of this lesson is the list of things it does not promise, and that list is the valuable part, because every item on it has put a queue into production with jobs that silently never ran.

One practical note before anything else: psql reports a notification by printing the server process number of the session that sent it, and that number is different on every connection. Every command below that shows a notification is piped through a small substitution that replaces it, so the output can be compared with yours.

```console runnable
$ mkdir -p /home/learner/lab/nt-lab; cd /home/learner/lab/nt-lab; pwd
/home/learner/lab/nt-lab
```

## Three settings, and that is all there is

```console runnable
$ psql -tA -F'|' -c "select name, setting, unit, context from pg_settings where name like '%notify%' order by name"
max_notify_queue_pages|1048576||postmaster
notify_buffers|16|8kB|postmaster
trace_notify|off||user
```

The first is the size of the queue that holds notifications which have been committed but not yet collected by every listener, in pages, which works out at eight gigabytes. It is not a setting anybody tunes: it is a ceiling that exists so that one stuck listener cannot fill the disk, and if you ever reach it the problem is the stuck listener. The second is the shared memory for the same mechanism and changes with the first. The third logs what the mechanism is doing and is for somebody debugging the server rather than an application.

That is the entire configuration surface. There is no delivery guarantee to turn on, no persistence setting, no retry count, because none of those things exist here.

## The whole mechanism in one session

A session asks to be told about a channel, something sends to that channel, and the session is told. Both halves work in the same session, which makes the first demonstration a single line.

```console runnable
$ psql -q -tA -c "listen jobs" -c "notify jobs, 'one'" -c "select 'the statement after the notify' as ran" 2>&1 | sed -E "s/PID [0-9]+/PID <pid>/"
Asynchronous notification "jobs" with payload "one" received from server process with PID <pid>.
the statement after the notify
```

The channel name is an identifier, not a string, so it follows the rules identifiers follow. The payload is a string and is optional. And the notification came back to the session that sent it, because a listener is a listener regardless of who notifies; a worker that both inserts jobs and processes them will hear its own.

The thing to notice is where the notification appears in the output, which is before the result of the next statement. The server sent it at the commit of the notifying statement, and psql printed it when it next had the connection in its hands.

## Two sessions, and when the client finds out

With two sessions the gap between those two moments becomes visible.

```console runnable
$ cd /home/learner/lab/nt-lab; ( { printf "listen jobs;\n"; sleep 3; printf "select 'the next statement the listener ran' as ran;\n"; } | psql -q -tA 2>&1 | sed -E "s/PID [0-9]+/PID <pid>/" > a1.out ) & sleep 1; psql -q -c "notify jobs, 'hello'"; wait; cat a1.out
the next statement the listener ran
Asynchronous notification "jobs" with payload "hello" received from server process with PID <pid>.
```

The listener asked to be told, then sat doing nothing for three seconds. The notification was sent one second in. It is printed after the result of the statement the listener ran at the three second mark, which is the one part of this mechanism that surprises everybody at least once.

A notification is pushed by the server to the connection as soon as the sending transaction commits. It does not interrupt the client. A client learns about it either because it ran a statement and found the notification waiting on the reply, or because it was watching the socket and the data woke it up. psql is doing the first. A worker written properly does the second, which is what the client library's wait function is for, and it means a worker can sit on a connection doing nothing and burning nothing until the server has something to say. [[from-application-code]] is where that loop belongs.

A worker that instead runs a cheap statement every second to collect notifications has reinvented polling with extra steps.

## Nothing is delivered until the commit

```console runnable
$ psql -q -c "begin" -c "notify jobs, 'rolled back'" -c "rollback"; echo "-- nothing was delivered, and the queue holds nothing:"; psql -tAc "select pg_notification_queue_usage()"
-- nothing was delivered, and the queue holds nothing:
0
```

A notify inside a transaction that rolls back sends nothing at all. There was no listener to see it here, but it would have made no difference: the notification is queued by the transaction and released at the commit, exactly like a row.

That is the one promise in this whole lesson worth leaning on. If you notify from a trigger on the queue table, the notification cannot arrive before the job row is visible, because both become visible at the same instant. A worker woken by it will find the row. The reverse arrangement, where the application inserts the job, commits, and then sends a notification itself, has a window in between where the process can die with the job in the table and nobody told.

The second line is the queue usage, which is the fraction of that eight gigabytes currently in use. It reads zero here and it will read zero on a healthy server for ever, because notifications are collected as fast as they are sent. A number that is not zero and climbing means a session is listening and not collecting, which is the only failure mode this mechanism has that needs monitoring, and [[monitoring]] is where that check belongs.

## Duplicates inside one transaction collapse

```console runnable
$ cd /home/learner/lab/nt-lab; ( { printf "listen jobs;\n"; sleep 3; printf "select 1;\n"; } | psql -q 2>&1 | sed -E "s/PID [0-9]+/PID <pid>/" | grep Asynchronous > a2.out ) & sleep 1; psql -q -c "begin" -c "notify jobs, 'same'" -c "notify jobs, 'same'" -c "notify jobs, 'same'" -c "notify jobs, 'other'" -c "commit"; wait; echo "-- four notifies in one transaction, delivered:"; cat a2.out
-- four notifies in one transaction, delivered:
Asynchronous notification "jobs" with payload "same" received from server process with PID <pid>.
Asynchronous notification "jobs" with payload "other" received from server process with PID <pid>.
```

Four notifies, two notifications. Within one transaction, the server keeps one notification per distinct pair of channel and payload, so the three identical ones became one and the different one came through.

This is a feature and it is the reason the payload-free form is useful: a transaction that touches two hundred rows and notifies once per row on the same channel with no payload wakes the worker once. It is also a trap if you were using the payload to carry the work, because then the number of notifications is the number of distinct payloads and not the number of things that happened.

## Across transactions, nothing collapses

```console runnable
$ cd /home/learner/lab/nt-lab; ( { printf "listen jobs;\n"; sleep 3; printf "select 1;\n"; } | psql -q 2>&1 | sed -E "s/PID [0-9]+/PID <pid>/" | grep Asynchronous > a3.out ) & sleep 1; psql -q -c "notify jobs, 'same'"; psql -q -c "notify jobs, 'same'"; psql -q -c "notify jobs"; wait; echo "-- the same three notifies in three transactions, delivered:"; cat a3.out
-- the same three notifies in three transactions, delivered:
Asynchronous notification "jobs" with payload "same" received from server process with PID <pid>.
Asynchronous notification "jobs" with payload "same" received from server process with PID <pid>.
Asynchronous notification "jobs" received from server process with PID <pid>.
```

The same three notifies, one transaction each, three notifications. Collapsing happens inside a transaction and nowhere else, so two separate jobs inserted by two separate requests wake the worker twice even if the payloads are identical.

The third line is the form with no payload at all, which prints a shorter message. A worker that needs nothing but a nudge should use it, because it is the form that collapses best.

## A notification nobody is listening for is gone

```console runnable
$ cd /home/learner/lab/nt-lab; psql -q -c "notify jobs, 'nobody is listening'"; ( { printf "listen jobs;\n"; sleep 2; printf "select 1;\n"; } | psql -q -tA 2>&1 | grep -c Asynchronous > a4.out ) & wait; echo "-- notifications the listener that arrived a moment later saw:"; cat a4.out
-- notifications the listener that arrived a moment later saw:
0
```

Nothing was stored, nothing was queued, and the listener that connected a moment later received exactly nothing. This is the item on the list that costs people jobs: a notification is delivered to the sessions listening at the moment the sending transaction commits, and to no others, ever.

A worker that is restarting during a deploy is not listening. A worker whose connection dropped and is reconnecting is not listening. A worker that is busy processing a job is still listening, because the listening is in the server and not in the worker's code, so that case is safe; but the first two are not, and no setting changes them.

The consequence is a rule with no exceptions. A notification is an optimisation over polling, not a replacement for it. A worker reads the queue table on startup, reads it again after every wake-up, and reads it on a slow timer anyway. What the notification buys is that the slow timer can be slow, which is the whole point: a thirty second poll with notifications is better than a one second poll without, both in latency and in load.

## A listener inside a transaction hears nothing until it commits

```console runnable
$ cd /home/learner/lab/nt-lab; ( { printf "listen jobs;\nbegin;\nselect 'inside the transaction' as where_we_are;\n"; sleep 3; printf "commit;\nselect 'after the commit' as where_we_are;\n"; } | psql -q -tA 2>&1 | sed -E "s/PID [0-9]+/PID <pid>/" > a5.out ) & sleep 1; psql -q -c "notify jobs, 'while you were in a transaction'"; wait; cat a5.out
inside the transaction
Asynchronous notification "jobs" with payload "while you were in a transaction" received from server process with PID <pid>.
after the commit
```

The listener opened a transaction and the notification was sent while it was inside it. The notification appears after the result of the statement inside the transaction, and before the commit, but what fixed the moment it was printed is the commit arriving.

The mechanism holds notifications for a session that is in a transaction and releases them when the transaction ends. That is not an arbitrary choice: delivering them mid-transaction would mean a client learning about a change it cannot see, since its snapshot was taken earlier, which is the subject of [[isolation-levels]].

For a worker it means a transaction left open is a worker that has stopped hearing anything, which is one more reason the previous lesson insisted on claiming a job in a short transaction and doing the work with nothing open.

## The payload, and its limit

```console runnable
$ psql -q -tAc "select length(repeat('x', 8000)) as a_payload_this_long_is_fine"; psql -c "select pg_notify('jobs', repeat('x', 8001))" 2>&1 | head -2
8000
ERROR:  payload string too long
```

Eight thousand bytes of payload is fine and eight thousand and one is an error, which is the limit written into the server. It sounds generous and it is a trap all the same, because the moment a payload carries the job itself rather than a reference to it, the queue stops being a table and becomes the notification mechanism, which has none of the properties the previous lesson spent a page establishing. Nothing is durable, nothing retries, nothing can be inspected afterwards and nothing can be claimed exactly once.

The function form shown here is the other way to send one, and it is the one to reach for when the channel name or the payload is computed rather than written out, since the statement form takes an identifier and a literal.

## What this session is listening to

```console runnable
$ psql -q -tA -c "listen one" -c "listen two" -c "select pg_listening_channels()" -c "unlisten one" -c "select count(*) as still_listening from pg_listening_channels()" -c "unlisten *" -c "select count(*) as after_unlisten_all from pg_listening_channels()"
one
two
1
0
```

Two channels, then one after the first is dropped, then none after the form that drops all of them. The function is the only way to ask, and it answers for the current session only, because listening is a property of a connection and nothing else. There is no view of who is listening to what across the server, which is worth knowing before anybody tries to build a dashboard of it.

For a pooled application, that property matters in a different way. A connection that was used to listen is still listening when it goes back to the pool, and will deliver notifications to whatever code gets it next. Listening belongs on a connection a worker owns for its lifetime, never on a pooled one.

## The queue table with a trigger on it

Here is the arrangement the previous lesson was missing, which is a trigger on the queue table that notifies whenever a job is inserted.

```console runnable
$ cd /home/learner/lab/nt-lab; psql -q -c "drop table if exists nt_t" -c "drop function if exists nt_wake() cascade" -c "drop function if exists nt_wake_once() cascade" 2>/dev/null; psql -q -c "create table nt_t (id bigint generated always as identity primary key, state text not null default 'ready', body text not null)" -c "create function nt_wake() returns trigger language plpgsql as 'begin perform pg_notify(''jobs'', new.id::text); return null; end'" -c "create trigger nt_wake_t after insert on nt_t for each row execute function nt_wake()"; psql -tA -F'|' -c "select tgname, tgtype & 1 = 1 as per_row from pg_trigger where tgrelid = 'nt_t'::regclass and not tgisinternal"
nt_wake_t|t
```

```console runnable
$ cd /home/learner/lab/nt-lab; ( { printf "listen jobs;\n"; sleep 3; printf "select 1;\n"; } | psql -q 2>&1 | sed -E "s/PID [0-9]+/PID <pid>/" | grep Asynchronous > a6.out ) & sleep 1; psql -q -c "insert into nt_t (body) values ('send-email'), ('send-sms')"; wait; echo "-- one insert of two rows, and the worker heard:"; cat a6.out
-- one insert of two rows, and the worker heard:
Asynchronous notification "jobs" with payload "1" received from server process with PID <pid>.
Asynchronous notification "jobs" with payload "2" received from server process with PID <pid>.
```

Two rows in one insert, two notifications, each carrying the identity of the job that arrived. The trigger fires per row, which is what the per-row flag in the previous block says, and because it is an after trigger the row is already there.

Worth saying plainly why this is better than having the application send the notification after its commit. There is no window. The notification is part of the inserting transaction, so if the transaction rolls back there is no notification and no job, and if it commits there is both. Nothing to get wrong, and nothing for a crash to land in the middle of. [[triggers]] has the rest of what a trigger can do.

## A hundred rows, a hundred wake-ups

The per-row trigger has a cost that only shows up the first time somebody loads work in bulk.

```console runnable
$ cd /home/learner/lab/nt-lab; psql -q -c "truncate nt_t restart identity"; ( { printf "listen jobs;\n"; sleep 4; printf "select 1;\n"; } | psql -q 2>&1 | grep -c Asynchronous > a7.out ) & sleep 1; psql -q -c "insert into nt_t (body) select 'bulk' from generate_series(1, 100) g"; wait; echo "-- notifications for a hundred rows inserted in one transaction:"; cat a7.out; psql -q -c "drop trigger nt_wake_t on nt_t" -c "create function nt_wake_once() returns trigger language plpgsql as 'begin notify jobs; return null; end'" -c "create trigger nt_wake_once_t after insert on nt_t for each statement execute function nt_wake_once()"; psql -q -c "truncate nt_t restart identity"; ( { printf "listen jobs;\n"; sleep 4; printf "select 1;\n"; } | psql -q 2>&1 | grep -c Asynchronous > a8.out ) & sleep 1; psql -q -c "insert into nt_t (body) select 'bulk' from generate_series(1, 100) g"; wait; echo "-- and with a trigger that fires once per statement instead:"; cat a8.out
-- notifications for a hundred rows inserted in one transaction:
100
-- and with a trigger that fires once per statement instead:
1
```

A hundred rows inserted by one statement produced a hundred notifications, because each one had a different payload and so nothing collapsed. The worker wakes a hundred times to do work it could have found in one query, and on a bulk load of a million rows that is a million notifications through an eight gigabyte queue.

The second half is the fix, which is a trigger that fires once per statement and notifies with no payload. One notification for the same hundred rows. The worker is told that something arrived and goes to look, which is all it ever needed to know.

Choose between them by asking whether the payload is doing any work. If the worker takes the payload as a job identity and claims that row, the per-row form is tempting and the next section is about why it is still wrong. If the worker treats the notification as a nudge and reads the table, the statement form is strictly better.

## The payload is a hint, not the job

```console runnable
$ cd /home/learner/lab/nt-lab; psql -q -c "drop trigger nt_wake_once_t on nt_t" -c "create trigger nt_wake_t after insert on nt_t for each row execute function nt_wake()"; psql -q -c "truncate nt_t restart identity"; ( { printf "listen jobs;\n"; sleep 3; printf "select 1;\n"; } | psql -q 2>&1 | sed -E "s/PID [0-9]+/PID <pid>/" | grep Asynchronous > a9.out ) & sleep 1; psql -q -c "insert into nt_t (body) values ('the race')"; psql -q -c "update nt_t set state = 'running' where id = 1"; wait; echo "-- the notification named a job:"; cat a9.out; echo "-- and the worker that woke up and went to claim it got:"; psql -q -tAc "select count(*) as rows_it_could_claim from (select id from nt_t where id = 1 and state = 'ready' for update skip locked) s"
-- the notification named a job:
Asynchronous notification "jobs" with payload "1" received from server process with PID <pid>.
-- and the worker that woke up and went to claim it got:
0
```

The notification said job one had arrived. By the time the worker looked, job one was running, taken by somebody else, and the claim that trusted the payload came back with nothing.

Nothing is broken here. This is simply what a payload is: a statement about the past. Between the commit that sent it and the moment the worker acts on it, any number of things can have happened to that row, including another worker claiming it, a reaper moving it, or a human cancelling it. A worker that takes the payload as an instruction has a race in it, and the race is not visible in testing because in testing there is one worker.

The payload is useful for exactly two things. It can tell a worker which kind of work arrived, so that one listener can dispatch to several queues. And it is invaluable in a log, because a notification with a job identity in it makes an incident readable afterwards. What it cannot be is the job.

## The worker loop that is correct

```console runnable
$ cd /home/learner/lab/nt-lab; psql -q -c "truncate nt_t restart identity"; psql -q -c "insert into nt_t (body) select 'drain-me' from generate_series(1, 5) g"; N=0; while true; do ID=$(psql -q -tAc "update nt_t set state = 'done' where id = (select id from nt_t where state = 'ready' order by id limit 1 for update skip locked) returning id"); [ -z "$ID" ] && break; N=$((N + 1)); done; echo "-- jobs claimed after a single wake-up: $N"; psql -tA -F'|' -c "select state, count(*) from nt_t group by state"
-- jobs claimed after a single wake-up: 5
done|5
```

One wake-up, five jobs claimed. The loop is the shape to remember and it is three lines of logic: claim, and if the claim returned nothing stop, otherwise do the work and claim again.

Every property from the list above is handled by that shape and not by any cleverness. Collapsed notifications are handled because one wake-up drains everything. Lost notifications are handled because the next wake-up drains them too, and because the loop runs on startup and on a slow timer. A stale payload is handled because the loop does not use the payload. And a job that arrives while the worker is working is handled because the claim is tried again before the worker goes back to waiting.

The order matters in one place. A worker that waits for a notification and then claims will eventually sleep with a job in the table, because a notification that arrived while it was claiming has already been collected. A worker that claims until empty and then waits cannot, because anything that arrives during the drain is still a notification it has not yet collected, which wakes it immediately.

## MySQL has nothing like it

```console runnable
$ mysql learner -e "notify jobs" 2>&1 | head -2; mysql learner -N -B -e "drop table if exists nt_m"; mysql learner -N -B -e "create table nt_m (id int auto_increment primary key, state varchar(10) not null default 'ready', body text not null) engine=innodb; insert into nt_m (body) values ('a'), ('b'); start transaction; select id from nt_m where state = 'ready' order by id limit 1 for update skip locked; rollback"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'notify jobs' at line 1
1
```

The statement does not exist, and nothing in MySQL does. There is no channel mechanism, no payload, no listener, and the usual answer is a message broker beside the database, which is a second thing to run and a second thing that can disagree with the table.

What the output shows is the alternative that needs nothing extra, which is the claim from the previous lesson run on a timer. The clause works in MySQL since version 8.0, so the queue table and the claim transfer exactly; only the wake-up is missing. The honest consequence is that a MySQL queue's latency is its poll interval, so the interval is a direct trade between latency and load, and a second is the number most people pick.

## SQLite has nothing like it either

```console runnable
$ sqlite3 /home/learner/lab/nt-lab/nt.db "notify jobs" 2>&1 | head -2
Error: in prepare, near "notify": syntax error
  notify jobs
```

No statement, and for a better reason than in MySQL, which is that there is no server for a notification to come from and no session for it to go to. The library does offer a hook that calls a function of yours when a row changes, but it runs inside your own process on your own connection, which tells you nothing about what another process did.

So a SQLite queue polls, and the poll is cheap because the index from the previous lesson makes the claim a single row read from a local file. The pattern that comes up instead of notifications is a second process watching the database file for changes, which works and is one more moving part than a query on a timer.

## What to take from this

- A notification is sent at the commit of the transaction that sent it, and delivered only to the sessions listening at that moment. Nothing is stored and nothing is replayed.
- The client learns about it when it next reads the connection. A worker should wait on the socket with the library's wait function, not poll for notifications with a statement.
- Inside one transaction, identical channel and payload pairs collapse to one notification. Across transactions nothing collapses.
- A listener inside an open transaction hears nothing until that transaction ends, which is one more reason to keep the claiming transaction short.
- Notify from a trigger on the queue table rather than from the application after its commit, so the notification and the row become visible together.
- Prefer a statement-level trigger with no payload unless the payload is doing real work, or a bulk insert becomes one notification per row.
- Treat the payload as a hint about the past. The worker claims from the table, drains in a loop until the claim returns nothing, and only then waits.
- Keep the slow poll. A thirty second poll with notifications beats a one second poll without, and it is the only thing that covers a worker that was restarting when the notification went out.

```quiz
id: nt-when-delivered
question: A transaction inserts a row and notifies a channel, then rolls back. What does a session listening to that channel receive?
options:
  - text: Nothing, because notifications are released at the commit
    correct: true
  - text: The notification, because notify is not transactional
  - text: The notification, but with an empty payload
  - text: Nothing, and an error on its next statement
explain: A notification is queued by the transaction and released when it commits, exactly like a row. That is what makes a trigger on the queue table safe - the notification and the job become visible at the same instant.
```

```quiz
id: nt-when-the-client-finds-out
question: A listener sits idle for three seconds and a notification is sent one second in. When does psql print it?
options:
  - text: After the result of the next statement it runs
    correct: true
  - text: One second in, interrupting whatever it is doing
  - text: When the connection closes
  - text: Three seconds in, because notifications are batched
explain: The server pushes it to the connection at the commit, but nothing interrupts the client. A client learns about it either from the reply to a statement or by watching the socket, which is what a client library's wait function is for.
```

```quiz
id: nt-collapse
question: One transaction runs notify ch with payload x three times and notify ch with payload y once. How many notifications are delivered?
options:
  - text: Two
    correct: true
  - text: Four
  - text: One
  - text: Three
explain: Within one transaction the server keeps one notification per distinct pair of channel and payload. The three identical ones become one. Across separate transactions nothing collapses.
```

```quiz
id: nt-no-listener
question: A notification is sent while no session is listening to that channel. What happens to it?
options:
  - text: It is gone, and a session that starts listening a moment later receives nothing
    correct: true
  - text: It is held in the queue until a listener appears
  - text: It is held for the time the queue setting allows
  - text: It is written to the log so it can be replayed
explain: Delivery is to the sessions listening at the moment the sending transaction commits, and to no others. Nothing is stored, which is why a worker restarting during a deploy misses everything sent while it was down.
```

```quiz
id: nt-still-poll
question: Given that, what must a worker that relies on notifications still do?
options:
  - text: Read the queue table on startup, after every wake-up, and on a slow timer
    correct: true
  - text: Nothing, as long as it reconnects and listens again
  - text: Ask the server to replay anything it missed
  - text: Keep two connections listening so one is always up
explain: A notification is an optimisation over polling rather than a replacement for it. The notification is what lets the timer be slow, and a thirty second poll with notifications beats a one second poll without.
```

```quiz
id: nt-in-transaction
question: A listening session has a transaction open. A notification is sent to its channel. When is it delivered?
options:
  - text: When that transaction ends
    correct: true
  - text: Immediately, since listening is independent of transactions
  - text: Never, because the session was busy
  - text: At the next checkpoint
explain: Notifications are held for a session inside a transaction and released when it ends. Delivering one mid-transaction would tell a client about a change its snapshot cannot see. A worker holding a transaction open has stopped hearing anything.
```

```quiz
id: nt-bulk
question: A per-row trigger notifies with the row identity as the payload. One statement inserts a hundred rows. How many notifications are delivered?
options:
  - text: A hundred, because every payload is different so nothing collapses
    correct: true
  - text: One, because it is one transaction
  - text: One, because it is one statement
  - text: Two, the first and the last
explain: Collapsing keys on the pair of channel and payload, and all hundred payloads differ. A statement-level trigger notifying with no payload delivers exactly one for the same hundred rows.
```

```quiz
id: nt-payload-hint
question: A worker takes the job identity from the payload and claims that row. Why is this wrong?
options:
  - text: Between the commit that sent it and the claim, that row may have been taken, moved or cancelled
    correct: true
  - text: The payload is not big enough to hold an identity
  - text: Payloads are delivered out of order
  - text: The payload is encoded and must be decoded first
explain: A payload is a statement about the past. The race does not show up in testing because testing has one worker. The worker should claim from the table and ignore the payload, or use it only to choose which queue to drain.
```

```quiz
id: nt-loop-order
question: Why should a worker drain the queue until the claim returns nothing before it waits for a notification, rather than waiting first?
options:
  - text: A notification that arrived while it was claiming has already been collected, so waiting first can sleep with a job in the table
    correct: true
  - text: Waiting first holds a transaction open
  - text: The claim is cheaper than the wait
  - text: The server refuses to deliver a notification to a session that has not claimed
explain: Anything that arrives during the drain is a notification the worker has not yet collected, so it wakes immediately. Claim until empty, then wait.
```

```mistakes
- text: Sending the notification from the application after the insert has committed.
  fix: Notify from a trigger on the queue table. Then the notification and the row become visible in the same instant, and a crash in between is impossible because there is no in between.
- text: Treating a notification as a delivery guarantee.
  fix: It reaches the sessions listening at that moment and nobody else. A worker that was restarting missed it for ever. Keep a slow poll as the floor.
- text: Putting the job itself in the payload.
  fix: The payload has an eight thousand byte limit and none of the properties a queue table has. Nothing is durable, nothing retries, nothing can be claimed exactly once and nothing can be looked at afterwards.
- text: Claiming the row named in the payload without checking it is still claimable.
  fix: Claim from the table with the locking clause and let the payload tell you only which queue to look at. Another worker may already have the row the payload names.
- text: Processing one job per notification.
  fix: Notifications collapse inside a transaction and are lost while a worker is down, so one wake-up may mean any number of jobs. Drain in a loop until the claim returns nothing.
- text: Collecting notifications by running a cheap statement on a timer.
  fix: That is polling with extra steps. Wait on the socket with the client library's wait function, so the worker burns nothing until the server has something to say.
- text: Keeping a transaction open in a worker that listens.
  fix: Notifications are held until the transaction ends, so the worker stops hearing anything. Claim in a short transaction and do the work with nothing open.
- text: Listening on a connection that comes from a pool.
  fix: The connection is still listening when it goes back, and the notifications go to whatever code is handed it next. A listening connection must be owned by the worker for its lifetime.
- text: Leaving a per-row trigger on a table that gets bulk loads.
  fix: A million row load becomes a million notifications. Use a statement-level trigger with no payload, which collapses to one, unless the payload is doing real work.
- text: Ignoring the notification queue usage figure because it is always zero.
  fix: Zero is what healthy looks like. A figure that is not zero and climbing is a session listening and not collecting, which is the one failure mode here that needs a monitoring check.
```

## Practice

Three tasks, each in its own folder.

```task
id: xn-what-arrives-and-what-does-not
title: What arrives, and what does not
goal: |
  Work in `/home/learner/lab/nt-lab/one`. Every listener below is a session that asks to be told
  about the channel `ta`, waits a few seconds, and then runs one more statement so that psql prints
  anything that arrived. Count the notifications each one received by keeping only the lines psql
  prints for them.

  Run a listener and, while it waits, send three notifications in one transaction, two with the
  payload `x` and one with the payload `y`. Record the number received in `one.txt`.

  Run another listener and, while it waits, send three notifications with the payload `x` in three
  separate transactions. Record the number received in `two.txt`.

  Run a third listener and, while it waits, send a notification inside a transaction that you roll
  back. Record the number received in `three.txt`.

  Finally, in one session, listen to `ta` and `tb`, stop listening to `ta`, and record the channels
  that session is still listening to in `chan.txt`.
folder: /home/learner/lab/nt-lab/one
setup: |
  mkdir -p /home/learner/lab/nt-lab/one
  rm -f /home/learner/lab/nt-lab/one/*.txt
hints:
  - 'A listener is a sequence of statements piped into psql, where a sleep between them keeps the session alive and doing nothing.'
  - 'The line psql prints for a notification begins with the word for something that happens out of step, and counting matching lines is a job for grep with its counting switch.'
  - 'The function that answers which channels a session listens to returns one row per channel.'
solution: |
  cd /home/learner/lab/nt-lab/one
  ( { printf "listen ta;\n"; sleep 3; printf "select 1;\n"; } | psql -q -tA 2>&1 | grep -c Asynchronous > one.txt ) &
  sleep 1
  psql -q -c "begin" -c "notify ta, 'x'" -c "notify ta, 'x'" -c "notify ta, 'y'" -c "commit"
  wait
  ( { printf "listen ta;\n"; sleep 3; printf "select 1;\n"; } | psql -q -tA 2>&1 | grep -c Asynchronous > two.txt ) &
  sleep 1
  psql -q -c "notify ta, 'x'"
  psql -q -c "notify ta, 'x'"
  psql -q -c "notify ta, 'x'"
  wait
  ( { printf "listen ta;\n"; sleep 3; printf "select 1;\n"; } | psql -q -tA 2>&1 | grep -c Asynchronous > three.txt ) &
  sleep 1
  psql -q -c "begin" -c "notify ta, 'z'" -c "rollback"
  wait
  psql -q -tA -c "listen ta" -c "listen tb" -c "unlisten ta" -c "select pg_listening_channels()" > chan.txt
checks:
  - name: Three notifies in one transaction collapsed to two
    run: cd /home/learner/lab/nt-lab/one && test -s one.txt && cat one.txt
    expect: |
      2
  - name: The same three in three transactions did not collapse
    run: cd /home/learner/lab/nt-lab/one && test -s two.txt && cat two.txt
    expect: |
      3
  - name: The rolled back transaction delivered nothing
    run: cd /home/learner/lab/nt-lab/one && test -s three.txt && cat three.txt
    expect: |
      0
  - name: One channel left after the other was dropped
    run: cd /home/learner/lab/nt-lab/one && test -s chan.txt && cat chan.txt
    expect: |
      tb
```

```task
id: xn-per-row-or-per-statement
title: Per row, or per statement
goal: |
  Work in `/home/learner/lab/nt-lab/two`. The table `nt2_t` is a queue with an identity `id`, a
  `state` defaulting to ready, and a `body`.

  Write a trigger called `nt2_row_t`, firing after an insert for each row, whose function
  `nt2_wake` notifies the channel `jobs2` with the row's identity as the payload. Then, with a
  listener on `jobs2` waiting, insert twenty rows in one statement and record the number of
  notifications received in `row.txt`.

  Now replace it. Drop that trigger and write `nt2_once_t`, firing after an insert for each
  statement, whose function `nt2_once` notifies the same channel with no payload. Empty the table so
  the identities start again, and with a listener waiting insert the same twenty rows in one
  statement. Record the number received in `stmt.txt`.

  Record in `trig.txt` the name of the trigger that is now on the table and whether it fires per
  row, as `tgname|per_row`.
folder: /home/learner/lab/nt-lab/two
setup: |
  mkdir -p /home/learner/lab/nt-lab/two
  rm -f /home/learner/lab/nt-lab/two/*.txt
  psql -q -c "drop table if exists nt2_t" -c "drop function if exists nt2_wake() cascade" -c "drop function if exists nt2_once() cascade" 2>/dev/null
  psql -q -c "create table nt2_t (id bigint generated always as identity primary key, state text not null default 'ready', body text not null)"
hints:
  - 'A trigger function body written as a single quoted string needs its inner quotes doubled, and a trigger function returns the type for a trigger and may return nothing useful from an after trigger.'
  - 'The statement that empties a table and makes the identity start again takes an extra two words.'
  - 'The per row flag is the lowest bit of the trigger type column in the catalog of triggers.'
solution: |
  cd /home/learner/lab/nt-lab/two
  psql -q -c "create function nt2_wake() returns trigger language plpgsql as 'begin perform pg_notify(''jobs2'', new.id::text); return null; end'" -c "create trigger nt2_row_t after insert on nt2_t for each row execute function nt2_wake()"
  ( { printf "listen jobs2;\n"; sleep 4; printf "select 1;\n"; } | psql -q -tA 2>&1 | grep -c Asynchronous > row.txt ) &
  sleep 1
  psql -q -c "insert into nt2_t (body) select 'bulk' from generate_series(1, 20) g"
  wait
  psql -q -c "drop trigger nt2_row_t on nt2_t" -c "create function nt2_once() returns trigger language plpgsql as 'begin notify jobs2; return null; end'" -c "create trigger nt2_once_t after insert on nt2_t for each statement execute function nt2_once()"
  psql -q -c "truncate nt2_t restart identity"
  ( { printf "listen jobs2;\n"; sleep 4; printf "select 1;\n"; } | psql -q -tA 2>&1 | grep -c Asynchronous > stmt.txt ) &
  sleep 1
  psql -q -c "insert into nt2_t (body) select 'bulk' from generate_series(1, 20) g"
  wait
  psql -tA -F'|' -c "select tgname, tgtype & 1 = 1 as per_row from pg_trigger where tgrelid = 'nt2_t'::regclass and not tgisinternal" > trig.txt
checks:
  - name: Twenty rows through a per-row trigger woke the listener twenty times
    run: cd /home/learner/lab/nt-lab/two && test -s row.txt && cat row.txt
    expect: |
      20
  - name: The same twenty through a statement trigger woke it once
    run: cd /home/learner/lab/nt-lab/two && test -s stmt.txt && cat stmt.txt
    expect: |
      1
  - name: The trigger left on the table fires per statement
    run: cd /home/learner/lab/nt-lab/two && test -s trig.txt && cat trig.txt
    expect: |
      nt2_once_t|f
  - name: And the table holds the twenty rows from the second insert
    run: psql -tA -F'|' -c "select count(*) as rows, min(id) as first_id, max(id) as last_id from nt2_t"
    expect: |
      20|1|20
```

```task
id: xn-one-wake-up-many-jobs
title: One wake-up, many jobs
goal: |
  Work in `/home/learner/lab/nt-lab/three`. The table `nt3_t` holds seven ready jobs.

  Drain it the way a woken worker should, claiming one job at a time with the locking clause that
  skips what another worker holds, marking each one done, and stopping when a claim returns nothing.
  Record the number of jobs claimed in `drained.txt`.

  Then show what a payload is worth. Insert one more job and note its identity, mark it running as
  another worker would have, and then run the claim for that identity exactly as a worker trusting a
  payload would. Record the number of rows that claim could take in `stale.txt`.

  Record the queue by state in `states.txt`, as `state|count` in state order.
folder: /home/learner/lab/nt-lab/three
setup: |
  mkdir -p /home/learner/lab/nt-lab/three
  rm -f /home/learner/lab/nt-lab/three/*.txt
  psql -q -c "drop table if exists nt3_t" 2>/dev/null
  psql -q -c "create table nt3_t (id bigint generated always as identity primary key, state text not null default 'ready', body text not null)" -c "insert into nt3_t (body) select 'drain-me' from generate_series(1, 7) g"
hints:
  - 'The claim is the one statement from the job queue lesson, an update whose where clause compares the identity against a locking subquery with an order, a limit of one and the skipping clause.'
  - 'A claim that returns nothing gives an empty string when captured, and the shell can test for that.'
  - 'psql prints the command tag as well as the returned value unless it is told to be quiet.'
solution: |
  cd /home/learner/lab/nt-lab/three
  N=0
  while true; do ID=$(psql -q -tAc "update nt3_t set state = 'done' where id = (select id from nt3_t where state = 'ready' order by id limit 1 for update skip locked) returning id"); [ -z "$ID" ] && break; N=$((N + 1)); done
  echo "$N" > drained.txt
  ID=$(psql -q -tAc "insert into nt3_t (body) values ('the race') returning id")
  psql -q -c "update nt3_t set state = 'running' where id = $ID"
  psql -q -tAc "select count(*) from (select id from nt3_t where id = $ID and state = 'ready' for update skip locked) s" > stale.txt
  psql -tA -F'|' -c "select state, count(*) from nt3_t group by state order by state" > states.txt
checks:
  - name: One wake-up drained all seven jobs
    run: cd /home/learner/lab/nt-lab/three && test -s drained.txt && cat drained.txt
    expect: |
      7
  - name: The claim that trusted the payload found nothing to take
    run: cd /home/learner/lab/nt-lab/three && test -s stale.txt && cat stale.txt
    expect: |
      0
  - name: Seven done and the eighth running
    run: cd /home/learner/lab/nt-lab/three && test -s states.txt && cat states.txt
    expect: |
      done|7
      running|1
  - name: Nothing was lost and nothing was taken twice
    run: psql -tA -F'|' -c "select count(*) as rows, count(*) filter (where state = 'ready') as still_ready from nt3_t"
    expect: |
      8|0
```
