---
id: what-holds-the-horizon
title: "What holds the horizon"
summary: "Every lesson in this module has at some point run a vacuum that removed nothing and explained it with the same sentence - something can still see those rows. This lesson is about finding that something. There are five things it can be, and only two of them are a session you could notice in the activity view. The other three are a transaction with no session attached to it, a replication slot nobody is reading, and a standby reporting back, and each of them holds the line with nothing in the process list to show for it. It works through all five, builds the one query that asks about every one of them at once, and ends with the settings that stop the commonest case from happening again - including one that kills the session before the user even knows it was idle."
minutes: 50
objectives:
  - List the five things that can hold the removal horizon back
  - Explain why the session asking the question always appears in the answer
  - Show a reading transaction stopping a vacuum from removing anything
  - Show an idle session holding the line from the moment it first wrote
  - Find a prepared transaction that holds the horizon with no session at all
  - State what a replication slot holds and what it does not
  - Write one query that asks about all five sources at once
  - Use the timeouts that end a holder before anybody notices it
  - Name the equivalent in MySQL and the one holder SQLite has
sources:
  - title: "PostgreSQL routine vacuuming"
    url: https://www.postgresql.org/docs/18/routine-vacuuming.html
  - title: "PostgreSQL pg_stat_activity"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html#MONITORING-PG-STAT-ACTIVITY-VIEW
resources:
  - kind: reference
    title: "PostgreSQL replication slots"
    url: https://www.postgresql.org/docs/18/warm-standby.html#STREAMING-REPLICATION-SLOTS
  - kind: reference
    title: "PostgreSQL client connection defaults"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html#RUNTIME-CONFIG-CLIENT-STATEMENT
  - kind: reference
    title: "MySQL InnoDB transaction information"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-information-schema-transactions.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every lesson in this module has reached the same point. A table is full of dead versions, a vacuum runs, and it removes nothing. The explanation has been the same sentence each time: something can still see those rows, so the vacuum was not allowed to touch them. The lesson before this one ended on the same note - when a table will not freeze, the settings are almost never the cause.

This lesson is about finding the something. There are five things it can be. Two of them are sessions, and even those are easy to miss. The other three hold the line with nothing in the process list to show for it at all.

```console runnable
$ mkdir -p /home/learner/lab/wh-lab && cd /home/learner/lab/wh-lab && pwd
/home/learner/lab/wh-lab
```

```console runnable
$ psql -q -tA -c "drop extension if exists pgstattuple cascade" -c "create extension pgstattuple" -c "select extname from pg_extension where extname = 'pgstattuple'" 2>/dev/null
pgstattuple
```

## The view that always includes you

```console runnable
$ psql -tA -F'|' -c "select count(*) filter (where backend_xmin is not null) as sessions_with_a_horizon, count(*) filter (where backend_xmin is not null and pid = pg_backend_pid()) as and_one_of_them_is_this_one from pg_stat_activity where backend_type = 'client backend'"
1|1
```

On a server with nothing else running, one session holds a horizon, and it is the one doing the asking. That is not a bug in the question: a statement runs inside a transaction, the transaction has a snapshot, and while the query is being answered the server cannot let anything that snapshot can see be removed.

Two consequences follow, and both of them matter for everything below. Every query in this lesson excludes the session's own process id, because including it means finding yourself and concluding the server is in trouble. And every query also filters on the kind of backend, because the view holds the daemon's workers as well as clients, and an autovacuum worker in the middle of a table legitimately holds a horizon of its own. A monitoring check that forgets either filter reports a holder on an idle server.

A table with a thousand rows, vacuumed clean, to run the demonstrations against:

```console runnable
$ psql -q -c "create table wh_a (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into wh_a select g, g from generate_series(1, 1000) g" -c "vacuum wh_a"
```

## A reader that is doing nothing wrong

The first holder is a transaction that took a snapshot and kept it. The pattern is the one from the second lesson of this module: a session in the background that reads once and then waits, and a loop that waits for its horizon to appear rather than guessing at how long it takes to connect.

```console runnable
$ ( psql -q -c "begin isolation level repeatable read" -c "select count(*) from wh_a" -c "select pg_sleep(8)" -c "commit" > /dev/null 2>&1 ) & until psql -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid() and backend_type = 'client backend'" | grep -qx 1; do sleep 0.1; done; psql -tA -F'|' -c "select state, backend_xmin is not null as holds_a_horizon, backend_xid is null as wrote_nothing from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid() and backend_type = 'client backend'"; psql -q -c "update wh_a set n = n + 1 where id <= 500"; psql -tA -F'|' -c "select tuple_count, dead_tuple_count from pgstattuple('wh_a')"; psql -c "vacuum (verbose) wh_a" 2>&1 | grep -E "^tuples:"; wait
active|t|t
1000|500
tuples: 0 removed, 1500 remain, 500 are dead but not yet removable
```

Three facts in three lines. There is a session holding a horizon and it has written nothing, so there is no transaction id of its own to find it by - only the snapshot. The table really has five hundred dead versions, counted by reading every page rather than by asking the statistics. And the vacuum found all five hundred, said so in the only part of its report that distinguishes the two cases, and removed none of them.

That last line is the sentence this whole lesson exists for. `0 removed` and `500 are dead but not yet removable` is not a failed vacuum. It is a vacuum that worked perfectly and was not allowed to do anything.

```console runnable
$ psql -c "vacuum (verbose) wh_a" 2>&1 | grep -E "^tuples:"
tuples: 500 removed, 1000 remain, 0 are dead but not yet removable
```

The same command, the same table, a few seconds later, with nothing changed except that the reader finished. This is why running vacuum again after an hour is a reasonable first response to a table that will not shrink, and why it tells you nothing about the cause when it works.

## A session that is doing nothing at all

The second holder is the one people have heard of and usually describe wrongly. A session that begins a transaction, writes one row, and then stops talking is not holding a snapshot - at the default isolation level the snapshot ended with the statement. It holds the line with its transaction id instead, and the effect is nearly the same.

The device here is a shell pipeline rather than a list of statements, because the session has to be genuinely between statements rather than inside one:

```console runnable
$ ( { printf "begin;\nupdate wh_a set n = n + 1 where id = 1;\n"; sleep 10; printf "commit;\n"; } | psql -q > /dev/null 2>&1 ) & until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction' and backend_type = 'client backend'" | grep -qx 1; do sleep 0.1; done; psql -tA -F'|' -c "select state, backend_xid is not null as has_an_id_of_its_own, backend_xmin is null as holds_no_snapshot from pg_stat_activity where state = 'idle in transaction' and backend_type = 'client backend'"; psql -q -c "update wh_a set n = n + 1 where id between 2 and 501"; psql -c "vacuum (verbose) wh_a" 2>&1 | grep -E "^tuples:"; wait
idle in transaction|t|t
tuples: 0 removed, 1500 remain, 500 are dead but not yet removable
```

The state is the one every operations manual tells you to look for, and the two columns say what it is holding and what it is not: an id of its own, and no snapshot at all. The five hundred versions superseded afterwards cannot be removed, because the transaction that is sitting there doing nothing started before they died, and nothing started before it can be told that they are gone.

```console runnable
$ psql -c "vacuum (verbose) wh_a" 2>&1 | grep -E "^tuples:"
tuples: 501 removed, 1000 remain, 0 are dead but not yet removable
```

Five hundred and one, because its own update finally committed and superseded a version too. The practical point is that the damage from this holder is not measured from the moment it went idle but from the moment it first wrote, which on an application that opens a transaction at the start of a request and holds it through a slow external call is the whole request.

## The holder with no session

The third holder is the one that defeats everybody, because the first thing anyone does is look at the activity view, and this one is not in it.

A prepared transaction needs the server to be configured for them, and that setting takes a restart. This is the machinery from the two-phase commit lesson, used here to make one on purpose:

```console runnable
$ psql -q -c "alter system set max_prepared_transactions = 10" -c "alter system set wal_level = logical"
```

```console runnable
$ sudo pg_ctlcluster 18 main restart && until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; psql -tA -F'|' -c "select current_setting('max_prepared_transactions'), current_setting('wal_level')"
10|logical
```

The second setting is for the section after next, set now so that the server only has to be restarted once. Both are reset at the end of the lesson.

```console runnable
$ psql -q -c "begin" -c "update wh_a set n = n + 1 where id = 2" -c "prepare transaction 'wh_stuck'"
```

```console runnable
$ psql -tA -F'|' -c "select gid, database, owner from pg_prepared_xacts"
wh_stuck|learner|learner
```

```console runnable
$ psql -tAc "select count(*) as sessions_holding_anything from pg_stat_activity where (backend_xid is not null or backend_xmin is not null) and pid <> pg_backend_pid() and backend_type = 'client backend'"
0
```

A transaction exists. It has written a row, it has not committed, and it will still be there after a restart, because that is the entire point of preparing one. And there is no session holding anything, because the session that prepared it disconnected and the transaction does not need one.

```console runnable
$ psql -q -c "update wh_a set n = n + 1 where id between 3 and 502"
```

```console runnable
$ psql -c "vacuum (verbose) wh_a" 2>&1 | grep -E "^tuples:"
tuples: 0 removed, 1500 remain, 500 are dead but not yet removable
```

The same five hundred, held by nothing anybody can see in the process list. An application that crashes between preparing and committing, or a transaction manager that loses track of one, leaves exactly this, and it stops vacuum on every table in the database for as long as it exists - which, since it survives restarts, is until somebody deals with it.

## One query that asks all five

Rather than checking four views in turn, ask all of them in one statement. The five branches are the five things that can hold the line:

```console runnable
$ psql -tA -F'|' -c "select source, held from (select 'prepared transaction' as source, count(*) as held from pg_prepared_xacts union all select 'replication slot', count(*) from pg_replication_slots where xmin is not null or catalog_xmin is not null union all select 'session with a snapshot', count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid() and backend_type = 'client backend' union all select 'standby feeding back', count(*) from pg_stat_replication where backend_xmin is not null union all select 'writing session', count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid() and backend_type = 'client backend') s order by source"
prepared transaction|1
replication slot|0
session with a snapshot|0
standby feeding back|0
writing session|0
```

One line is not zero, and it is the one that no amount of looking at sessions would have found. On a healthy server every line reads zero; on an unhealthy one the line that does not tells you which of five quite different fixes you need, before you have looked at anything else.

The fix for this one is two words and the identifier:

```console runnable
$ psql -c "rollback prepared 'wh_stuck'" 2>&1 | tail -1
ROLLBACK PREPARED
```

```console runnable
$ psql -c "vacuum (verbose) wh_a" 2>&1 | grep -E "^tuples:"
tuples: 501 removed, 1000 remain, 0 are dead but not yet removable
```

Whether it should be rolled back or committed is a question about the application that prepared it, not about vacuum. What matters here is that the horizon moved the instant it was resolved, with no restart and nothing else to do.

## The slot, and what it actually holds

The fourth holder is a replication slot, and it is the one most often blamed for the wrong thing. The second setting changed before the restart was for this: a logical slot cannot be created on a server that is not writing enough detail to its log for one.

```console runnable
$ psql -tA -F'|' -c "select slot_name, lsn is not null as wal_reserved from pg_create_logical_replication_slot('wh_slot', 'test_decoding')"
wh_slot|t
```

```console runnable
$ psql -tA -F'|' -c "select slot_name, slot_type, active, xmin is null as no_user_horizon, catalog_xmin is not null as holds_the_catalogs, pg_wal_lsn_diff(pg_current_wal_lsn(), restart_lsn) >= 0 as wal_kept_from_here from pg_replication_slots"
wh_slot|logical|f|t|t|t
```

Nobody is connected to it - that is what the third column says - and it is holding two things. It is keeping write-ahead log from the point it has reached, which is the column every article about slots is about. And it holds a horizon for the catalogs, because decoding needs to know what the tables looked like when each change was made, so the system catalogue rows that describe them cannot be removed.

What it is not holding is a horizon for ordinary tables:

```console runnable
$ psql -q -c "update wh_a set n = n + 1 where id between 600 and 700"
```

```console runnable
$ psql -c "vacuum (verbose) wh_a" 2>&1 | grep -E "^tuples:"
tuples: 101 removed, 1000 remain, 0 are dead but not yet removable
```

A hundred and one removed with the slot sitting there untouched. A logical slot that nobody is reading will fill a disk with log files and will stop the catalogs being vacuumed, and it will not stop your table being vacuumed. The slot that does that is a physical one with a standby attached that reports its own horizon back, which is the fifth source in the query, and which needs a standby to demonstrate.

```console runnable
$ psql -tA -F'|' -c "select source, held from (select 'prepared transaction' as source, count(*) as held from pg_prepared_xacts union all select 'replication slot', count(*) from pg_replication_slots where xmin is not null or catalog_xmin is not null union all select 'session with a snapshot', count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid() and backend_type = 'client backend' union all select 'standby feeding back', count(*) from pg_stat_replication where backend_xmin is not null union all select 'writing session', count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid() and backend_type = 'client backend') s order by source"
prepared transaction|0
replication slot|1
session with a snapshot|0
standby feeding back|0
writing session|0
```

```console runnable
$ psql -tAc "show max_slot_wal_keep_size"
-1
```

Minus one means no limit, which is the default and is why an abandoned slot can fill a disk. Setting it bounds the damage by letting the server throw away log a slot still needed, which breaks that slot rather than the server - a trade worth making on purpose rather than discovering.

```console runnable
$ psql -q -c "select pg_drop_replication_slot('wh_slot')" > /dev/null && psql -tAc "select count(*) as slots_left from pg_replication_slots"
0
```

Dropping it is the fix, and the only question is whether anything was going to use it. A slot created by a subscription that no longer exists is rubbish; a slot belonging to a standby that is merely down is the only thing keeping that standby able to catch up.

## Stopping it happening again

```console runnable
$ psql -tA -F'|' -c "select name, setting, unit, context from pg_settings where name in ('idle_in_transaction_session_timeout', 'transaction_timeout', 'statement_timeout', 'idle_session_timeout') order by name"
idle_in_transaction_session_timeout|0|ms|user
idle_session_timeout|0|ms|user
statement_timeout|0|ms|user
transaction_timeout|0|ms|user
```

Four timeouts, all off by default, all settable per session, per user or per database as the transactions module showed. In increasing order of bluntness: `statement_timeout` ends one statement that runs too long, `idle_in_transaction_session_timeout` ends a session that is between statements inside a transaction, `transaction_timeout` ends a transaction that has lasted too long whatever it is doing, and `idle_session_timeout` ends a connection that is idle outside a transaction, which holds nothing and is about connection slots rather than about this lesson.

The second one is the one that fixes the second holder, and the way it behaves is worth seeing rather than reading. The session sets it on itself, begins, writes, and goes quiet:

```console runnable
$ ( { printf "set idle_in_transaction_session_timeout = '2s';\nbegin;\nupdate wh_a set n = n + 1 where id = 3;\n"; sleep 8; printf "commit;\n"; } | psql -q 2>&1 | grep -oE "FATAL:.*" > fatal.txt ) & until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction' and backend_type = 'client backend'" | grep -qx 1; do sleep 0.1; done; until psql -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid() and backend_type = 'client backend'" | grep -qx 0; do sleep 0.2; done; echo "nothing holds an id any more, and the client has not said commit yet"; wait; cat fatal.txt
nothing holds an id any more, and the client has not said commit yet
FATAL:  terminating connection due to idle-in-transaction timeout
```

Two seconds after it went idle the server ended the connection, which rolled the transaction back and freed the horizon. The client found out six seconds later, when it finally said commit and got that message instead of a confirmation. That ordering is the whole value of the setting and also the reason to think before setting it globally: the server protects itself immediately, and the application learns about it at its own convenience, in the form of a lost transaction.

The server is left as it was found:

```console runnable
$ psql -q -c "alter system reset max_prepared_transactions" -c "alter system reset wal_level"
```

```console runnable
$ sudo pg_ctlcluster 18 main restart && until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; psql -tA -F'|' -c "select current_setting('max_prepared_transactions'), current_setting('wal_level')"
0|replica
```

## MySQL keeps the same list under another name

```console runnable
$ mysql learner -N -B -e "create table wh_m (id int primary key, n int) engine = innodb"
```

```console runnable
$ mysql learner -N -B -e "insert into wh_m values (1, 1), (2, 2), (3, 3), (4, 4), (5, 5)"
```

```console runnable
$ ( { printf "start transaction with consistent snapshot;\nselect count(*) from wh_m;\n"; sleep 6; printf "commit;\n"; } | mysql learner -N -B > /dev/null 2>&1 ) & until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.2; done; mysql learner -N -B -e "select trx_state, trx_isolation_level, timestampdiff(second, trx_started, now()) >= 0 as open_since from information_schema.innodb_trx"; mysql learner -N -B -e "delete from wh_m where id = 5"; mysql learner -N -B -e "select count > 0 as waiting_to_be_purged from information_schema.innodb_metrics where name = 'trx_rseg_history_len'"; wait
RUNNING	REPEATABLE READ	1
1
```

The same shape with different names. The transaction view is the equivalent of the activity view for this purpose, with one row per transaction that has an id rather than one per connection, and the column saying when it started is what you sort by. The second number is the history list from the previous lessons: the deleted row cannot be purged while that snapshot exists, exactly as it cannot be removed on the other engine.

```console runnable
$ mysql learner -N -B -e "select count(*) as still_open from information_schema.innodb_trx"
0
```

What MySQL has fewer of is holders. There are no replication slots, so the fourth source does not exist; a replica that is behind costs log files rather than a horizon. Prepared transactions do exist, under the two-phase commit statements the transactions module covered, and they hold the same way. The usual holder, as here, is a session that opened a transaction and went to sleep, and the usual symptom is the history list growing rather than a table growing.

## SQLite has one holder and one victim

```console runnable
$ sqlite3 wh.db "pragma journal_mode = wal"
wal
```

```console runnable
$ sqlite3 wh.db "create table t (id integer primary key, s text); with recursive c(i) as (select 1 union all select i + 1 from c where i < 1000) insert into t select i, 'x' from c; select count(*) from t;"
1000
```

```console runnable
$ ls wh.db-wal 2>&1 | head -1
ls: cannot access 'wh.db-wal': No such file or directory
```

There is no log file beside the database, although the mode was set and a thousand rows were written, because the connection that wrote them closed: the last connection to leave checkpoints the log into the database and deletes it. That is the clue to what holds things here.

```console runnable
$ ( { printf "begin;\nselect count(*) from t;\n.shell touch reader-ready\n"; sleep 8; printf "commit;\n"; } | sqlite3 wh.db > /dev/null 2>&1 ) & until [ -f reader-ready ]; do sleep 0.1; done; sqlite3 wh.db "insert into t select 3000 + i, 'x' from (with recursive c(i) as (select 1 union all select i + 1 from c where i < 500) select i from c);"; sqlite3 wh.db "pragma wal_checkpoint(truncate)" | cut -d'|' -f1; test -s wh.db-wal && echo "the log is still there"; wait; rm -f reader-ready
1
the log is still there
```

A reader holds a transaction open, five hundred rows are written by somebody else, and the attempt to fold the log back into the database and remove it reports one, which is this interface's word for busy. The log stays, and it keeps growing for as long as the reader sits there, because every writer has to append to it and nobody is allowed to reset it.

```console runnable
$ sqlite3 wh.db "pragma wal_checkpoint(truncate)" | cut -d'|' -f1
0
```

```console runnable
$ test -s wh.db-wal && echo "still there" || echo "the log is empty now"
the log is empty now
```

The moment the reader finished, the same command succeeded. So the holder is the same thing it is everywhere - a transaction somebody left open - and what it holds back is not dead row versions, because there are none, but the checkpoint. An application whose database file is fine and whose log file grows without limit has one open read transaction it has forgotten about, which is the same diagnosis as a horizon that will not move, reached through the one mechanism SQLite has.

## What to take from this

A vacuum that removes nothing and reports dead rows that are not yet removable has told you everything it can. The question it leaves is which of five things can still see them, and four of the five are not in the process list, or are in it in a form that is easy to walk past.

Ask all five at once. The query in the middle of this lesson is five counts against four views, it runs in milliseconds, and the line that is not zero names the fix: end or terminate a session, resolve a prepared transaction, drop a slot, or go and look at a standby. Exclude your own process id and filter on the kind of backend, or the answer will always be at least one.

Two of the five are prevented rather than fixed. The idle transaction has a timeout that ends it in seconds, and the server does that before the application knows, which is a trade to make deliberately. The abandoned slot has a size limit which is off by default and which breaks the slot instead of the server. Both are in [[configuration]]; the views are in [[monitoring]]; slots and standbys belong to [[replication]].

And the symptom to keep in mind when none of this is to hand: the table that will not shrink, the log that will not stop growing, and the history list that will not drain are the same fault seen from three different engines. Somebody is holding a transaction open.

```quiz
id: wh-your-own-session
question: On an idle server, the query for sessions holding a horizon returns one row, and it is your own. Why?
options:
  - text: A statement runs in a transaction with a snapshot, so while the query is being answered it holds a horizon of its own
    correct: true
  - text: The view caches the last session that held one
  - text: Reading pg_stat_activity takes an exclusive snapshot of the whole server
  - text: The session is counted twice, once as a client and once as a backend
explain: Any statement has a snapshot while it runs, including the one asking the question, so the view honestly includes it. Every query of this kind excludes pg_backend_pid() for that reason, and filters on backend_type as well so that an autovacuum worker in the middle of a table does not look like a problem.
```

```quiz
id: wh-not-yet-removable
question: A vacuum reports 0 removed and 500 are dead but not yet removable. What does that mean?
options:
  - text: The vacuum worked correctly and was not permitted to remove anything, because something can still see those versions
    correct: true
  - text: The vacuum ran out of memory for dead line pointers
  - text: The table needs the full rewriting form instead
  - text: The dead versions are on pages the visibility map let it skip
explain: It is the diagnostic line, not a failure. The vacuum found the dead versions and counted them, and the removal horizon stopped it from touching them. Running it again changes nothing until the holder has gone.
```

```quiz
id: wh-idle-in-transaction
question: A session is idle in transaction at the default isolation level, having updated one row. What is it holding?
options:
  - text: Its own transaction id, which holds the line from the moment it first wrote; it holds no snapshot at all
    correct: true
  - text: A snapshot taken when the transaction began
  - text: A snapshot taken by its last statement, refreshed as it idles
  - text: Nothing, until it runs another statement
explain: At read committed the snapshot ends with the statement, so the horizon column is empty, but the transaction id is still running and nothing older than it can be told that later versions died. The damage is measured from its first write, not from when it went idle.
```

```quiz
id: wh-prepared
question: Why is a forgotten prepared transaction the hardest of the five to find?
options:
  - text: It has no session, so nothing appears in the activity view, and it survives a restart
    correct: true
  - text: It holds a horizon only for the database it was prepared in
  - text: It appears only in the log, never in a view
  - text: It can only be seen while its original session is still connected
explain: Preparing a transaction is exactly the act of detaching it from the session so that it can outlive one, including a restart of the server. It is in pg_prepared_xacts and nowhere else, and it holds the horizon for as long as it sits there.
```

```quiz
id: wh-slot-holds
question: An unused logical replication slot exists. What does it hold back?
options:
  - text: Write-ahead log from the point it has reached, and the horizon for the catalogs, but not ordinary tables
    correct: true
  - text: Everything a standby would hold, including ordinary tables
  - text: Only disk space for log files
  - text: Nothing until a subscriber connects to it
explain: The output showed a table vacuumed normally with the slot in place. Decoding needs to know what the tables looked like at each change, so the catalog rows are held; user table versions are not. The slot that holds those is a physical one with a standby reporting its own horizon back.
```

```quiz
id: wh-one-query
question: What makes the five-branch query worth running before anything else?
options:
  - text: The line that is not zero names which of five different fixes is needed, in one cheap statement
    correct: true
  - text: It shows how long each holder has been there
  - text: It is the only way to see a prepared transaction
  - text: It removes the holders it finds
explain: It costs five counts against four views and answers the only question worth asking first. It does not say how long or how bad, which the individual views do, but it turns a vague complaint about vacuum into one of five concrete jobs.
```

```quiz
id: wh-timeout-order
question: A session was killed by the idle-in-transaction timeout two seconds after going idle, but its client only learned of it six seconds later. Why?
options:
  - text: The server ended the connection at once and the client found out on its next statement, which was the commit
    correct: true
  - text: The server waits for the client to speak before ending the connection
  - text: The message is queued until the timeout period has fully elapsed
  - text: The client retried silently for six seconds
explain: The horizon was freed immediately, which is the point of the setting. The client was asleep and discovered the loss when it next sent something. That asymmetry is why setting it globally is a decision about the application as well as the server.
```

```quiz
id: wh-mysql
question: Which of the five sources does MySQL not have?
options:
  - text: The replication slot, because a replica that is behind costs log files rather than a horizon
    correct: true
  - text: The prepared transaction, because it has no two-phase commit
  - text: The idle transaction, because it ends transactions automatically
  - text: The reading transaction, because readers never block purge
explain: Prepared transactions exist under the XA statements and hold the same way, and an open transaction is the usual holder on both engines. There are no slots; a lagging replica is a log retention problem. The symptom moves from a growing table to a growing history list.
```

```quiz
id: wh-sqlite
question: A SQLite database in write-ahead mode has a log file that keeps growing. What is wrong?
options:
  - text: Something is holding a read transaction open, so the log cannot be folded back and reset
    correct: true
  - text: The database needs vacuuming
  - text: Write-ahead mode never shrinks its log by design
  - text: The page size is too small for the write volume
explain: There are no dead versions in SQLite, so the victim is the checkpoint rather than a table. A truncating checkpoint returns busy while any reader is in a transaction, and succeeds the moment it ends. Same cause, different symptom.
```

```mistakes
- claim: A vacuum that removes nothing means vacuum is broken, or the settings are wrong.
  fix: Read the second half of the tuples line. Dead but not yet removable means it worked and was not allowed to act. The cause is a holder, not a setting.
- claim: The activity view shows every holder, so if nothing is there nothing is holding the line.
  fix: Three of the five sources are not sessions. Check prepared transactions, replication slots and standby feedback before concluding there is no holder.
- claim: A session in the activity view holding a horizon means something is wrong.
  fix: Exclude your own process id and filter on backend_type. The session asking always holds one, and an autovacuum worker in the middle of a table holds one legitimately.
- claim: An idle in transaction session only matters once it has been idle a long time.
  fix: It holds the line from the moment it first wrote, not from when it went idle. A transaction opened at the start of a slow request holds everything for the whole request.
- claim: Only repeatable read transactions hold the horizon back; read committed releases everything between statements.
  fix: Read committed releases the snapshot, not the transaction id. A read committed transaction that has written anything holds the line until it ends.
- claim: A prepared transaction will go away when the connection drops or the server restarts.
  fix: Surviving both is its purpose. It has to be committed or rolled back by name, and until then it holds the horizon for the whole database.
- claim: A replication slot nobody is using will stop vacuum on my tables.
  fix: A logical slot holds write-ahead log and the catalog horizon. Ordinary tables vacuum normally. The slot that holds user tables is a physical one with a standby feeding its horizon back.
- claim: An abandoned slot is harmless as long as the disk has room.
  fix: It keeps log from its position for ever, because the size limit is off by default. Either set a limit, which breaks the slot instead of the server, or drop the slot.
- claim: Setting the idle-in-transaction timeout globally is a safe default with no consequences.
  fix: It ends the connection as soon as the limit passes and the application finds out at its next statement, as a lost transaction. Decide that deliberately, per user or per database if need be.
- claim: Vacuuming again later is a diagnosis.
  fix: It is a workaround that often appears to work, because the holder left in the meantime. It tells you nothing about which of the five it was, or whether it will be back tomorrow.
```

## Practice

Three tasks, one for each of the holders that can be made without a second server, and one for the query and the guard.

```task
id: xw-find-the-holder
title: Catch a reader holding the line
goal: |
  Work in `/home/learner/lab/wh-lab/one`. The table `wh_t (id int primary key, n int)` holds a
  thousand rows and has been vacuumed clean, and autovacuum is off for it.

  Start a session in the background that takes a snapshot at repeatable read, reads the table and
  then waits several seconds before committing, and wait for its horizon to appear rather than
  sleeping. While it is holding, update three hundred rows by id and record the vacuum's line about
  tuples in `held.txt`, and record the five-source summary in `source.txt`, one line per source with
  its count, ordered by the source name.

  After it has finished, vacuum again and record the same line in `free.txt`.

  Finally record one line in `caveat.txt`: how many client sessions hold a horizon with nothing else
  running, and how many of those are the session asking the question.
folder: /home/learner/lab/wh-lab/one
setup: |
  mkdir -p /home/learner/lab/wh-lab/one
  rm -f /home/learner/lab/wh-lab/one/*.txt
  psql -q -c "drop table if exists wh_t" 2>/dev/null
  psql -q -c "create table wh_t (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into wh_t select g, g from generate_series(1, 1000) g" -c "vacuum wh_t"
hints:
  - 'Put the background session in a subshell with its output discarded, then poll the activity view until one session other than your own has a horizon.'
  - 'The line you want from the verbose report is the one that begins with tuples, which names both what was removed and what was dead but not removable.'
  - 'Every count against the activity view needs to exclude your own process id and to filter on the kind of backend.'
solution: |
  cd /home/learner/lab/wh-lab/one
  ( psql -q -c "begin isolation level repeatable read" -c "select count(*) from wh_t" -c "select pg_sleep(8)" -c "commit" > /dev/null 2>&1 ) & until psql -tAc "select count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid() and backend_type = 'client backend'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update wh_t set n = n + 1 where id <= 300"; psql -c "vacuum (verbose) wh_t" 2>&1 | grep -E "^tuples:" > held.txt; psql -tA -F'|' -c "select source, held from (select 'prepared transaction' as source, count(*) as held from pg_prepared_xacts union all select 'replication slot', count(*) from pg_replication_slots where xmin is not null or catalog_xmin is not null union all select 'session with a snapshot', count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid() and backend_type = 'client backend' union all select 'standby feeding back', count(*) from pg_stat_replication where backend_xmin is not null union all select 'writing session', count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid() and backend_type = 'client backend') s order by source" > source.txt; wait
  psql -c "vacuum (verbose) wh_t" 2>&1 | grep -E "^tuples:" > free.txt
  psql -tA -F'|' -c "select count(*) filter (where backend_xmin is not null) as with_a_horizon, count(*) filter (where backend_xmin is not null and pid = pg_backend_pid()) as this_one from pg_stat_activity where backend_type = 'client backend'" > caveat.txt
checks:
  - name: Three hundred dead, and none of them removable
    run: cd /home/learner/lab/wh-lab/one && test -s held.txt && cat held.txt
    expect: |
      tuples: 0 removed, 1300 remain, 300 are dead but not yet removable
  - name: The same command once the reader has gone
    run: cd /home/learner/lab/wh-lab/one && test -s free.txt && cat free.txt
    expect: |
      tuples: 300 removed, 1000 remain, 0 are dead but not yet removable
  - name: One source out of five, and it is the session
    run: cd /home/learner/lab/wh-lab/one && test -s source.txt && cat source.txt
    expect: |
      prepared transaction|0
      replication slot|0
      session with a snapshot|1
      standby feeding back|0
      writing session|0
  - name: The session asking is the one it finds
    run: cd /home/learner/lab/wh-lab/one && test -s caveat.txt && cat caveat.txt
    expect: |
      1|1
```

```task
id: xw-the-one-with-no-session
title: Find the holder with no session
goal: |
  Work in `/home/learner/lab/wh-lab/two`. The table `wh_u (id int primary key, n int)` holds a
  thousand rows and has been vacuumed clean, and the server has been configured to allow prepared
  transactions.

  Begin a transaction, update the row with id one, and prepare it under the name `wh_lab`. Record
  one line in `who.txt`: its identifier, its database and its owner, separated by pipes. Record in
  `sessions.txt` how many client sessions other than your own are holding a transaction id or a
  horizon.

  Then update the two hundred rows with ids two to two hundred and one, and record the vacuum's line
  about tuples in `stuck.txt`.

  Then resolve the prepared transaction by rolling it back, vacuum again, and record the same line in
  `free.txt`.
folder: /home/learner/lab/wh-lab/two
setup: |
  mkdir -p /home/learner/lab/wh-lab/two
  rm -f /home/learner/lab/wh-lab/two/*.txt
  psql -q -tAc "select 'rollback prepared ' || quote_literal(gid) || ';' from pg_prepared_xacts" 2>/dev/null | psql -q -tA 2>/dev/null
  if [ "$(psql -tAc "show max_prepared_transactions")" = "0" ]; then psql -q -c "alter system set max_prepared_transactions = 10"; sudo pg_ctlcluster 18 main restart; until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; fi
  psql -q -c "drop table if exists wh_u" 2>/dev/null
  psql -q -c "create table wh_u (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into wh_u select g, g from generate_series(1, 1000) g" -c "vacuum wh_u"
hints:
  - 'Preparing a transaction is the last statement of it, and it takes a quoted identifier of your choosing.'
  - 'The view with one row per prepared transaction is the only place it appears; the activity view will not have it.'
  - 'Rolling one back names it the same way, and the horizon moves as soon as it is resolved.'
solution: |
  cd /home/learner/lab/wh-lab/two
  psql -q -c "begin" -c "update wh_u set n = n + 1 where id = 1" -c "prepare transaction 'wh_lab'"
  psql -tA -F'|' -c "select gid, database, owner from pg_prepared_xacts" > who.txt
  psql -tAc "select count(*) from pg_stat_activity where (backend_xid is not null or backend_xmin is not null) and pid <> pg_backend_pid() and backend_type = 'client backend'" > sessions.txt
  psql -q -c "update wh_u set n = n + 1 where id between 2 and 201"
  psql -c "vacuum (verbose) wh_u" 2>&1 | grep -E "^tuples:" > stuck.txt
  psql -q -c "rollback prepared 'wh_lab'"
  psql -c "vacuum (verbose) wh_u" 2>&1 | grep -E "^tuples:" > free.txt
checks:
  - name: The transaction, its database and its owner
    run: cd /home/learner/lab/wh-lab/two && test -s who.txt && cat who.txt
    expect: |
      wh_lab|learner|learner
  - name: And no session to go with it
    run: cd /home/learner/lab/wh-lab/two && test -s sessions.txt && cat sessions.txt
    expect: |
      0
  - name: Two hundred dead, none removable
    run: cd /home/learner/lab/wh-lab/two && test -s stuck.txt && cat stuck.txt
    expect: |
      tuples: 0 removed, 1200 remain, 200 are dead but not yet removable
  - name: Resolved, and the horizon moves at once
    run: cd /home/learner/lab/wh-lab/two && test -s free.txt && cat free.txt
    expect: |
      tuples: 201 removed, 1000 remain, 0 are dead but not yet removable
```

```task
id: xw-prove-it-and-guard-it
title: Prove nothing is holding, then guard it
goal: |
  Work in `/home/learner/lab/wh-lab/three`. The table `wh_v (id int primary key, n int)` holds ten
  rows, and nothing is holding the horizon.

  Record the five-source summary in `clean.txt`, one line per source with its count, ordered by the
  source name, with every line reading zero.

  Then record in `settings.txt` the four timeout settings - the one for a single statement, the one
  for a session idle inside a transaction, the one for a transaction however busy, and the one for a
  connection idle outside a transaction - as four lines of name and value separated by a pipe,
  ordered by name.

  Then start a background session that sets the idle-in-transaction timeout to two seconds on
  itself, begins a transaction, updates a row and then waits eight seconds before committing. Wait
  for it to appear as idle in transaction, then wait until no client session other than your own
  holds a transaction id, and record in `fatal.txt` the message the client eventually received,
  which is the only line of its output beginning with FATAL.

  Finally record in `after.txt` how many client sessions other than your own hold a transaction id.
folder: /home/learner/lab/wh-lab/three
setup: |
  mkdir -p /home/learner/lab/wh-lab/three
  rm -f /home/learner/lab/wh-lab/three/*.txt
  psql -q -tAc "select 'rollback prepared ' || quote_literal(gid) || ';' from pg_prepared_xacts" 2>/dev/null | psql -q -tA 2>/dev/null
  psql -q -c "drop table if exists wh_v" 2>/dev/null
  psql -q -c "create table wh_v (id int primary key, n int) with (autovacuum_enabled = off)" -c "insert into wh_v select g, g from generate_series(1, 10) g" -c "vacuum wh_v"
hints:
  - 'The four settings are three with timeout in the name and one more; read them from the settings view by an explicit list of names.'
  - 'The timeout is set by the session on itself, so it has to be the first statement of the piped script, before the transaction begins.'
  - 'Extract the message with a grep that prints only the matching part, so that nothing else from the client output lands in the file.'
solution: |
  cd /home/learner/lab/wh-lab/three
  psql -tA -F'|' -c "select source, held from (select 'prepared transaction' as source, count(*) as held from pg_prepared_xacts union all select 'replication slot', count(*) from pg_replication_slots where xmin is not null or catalog_xmin is not null union all select 'session with a snapshot', count(*) from pg_stat_activity where backend_xmin is not null and pid <> pg_backend_pid() and backend_type = 'client backend' union all select 'standby feeding back', count(*) from pg_stat_replication where backend_xmin is not null union all select 'writing session', count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid() and backend_type = 'client backend') s order by source" > clean.txt
  psql -tA -F'|' -c "select name, setting from pg_settings where name in ('idle_in_transaction_session_timeout', 'transaction_timeout', 'statement_timeout', 'idle_session_timeout') order by name" > settings.txt
  ( { printf "set idle_in_transaction_session_timeout = '2s';\nbegin;\nupdate wh_v set n = n + 1 where id = 1;\n"; sleep 8; printf "commit;\n"; } | psql -q 2>&1 | grep -oE "FATAL:.*" > fatal.txt ) & until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction' and backend_type = 'client backend'" | grep -qx 1; do sleep 0.1; done; until psql -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid() and backend_type = 'client backend'" | grep -qx 0; do sleep 0.2; done; wait
  psql -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid() and backend_type = 'client backend'" > after.txt
checks:
  - name: Five sources, all of them zero
    run: cd /home/learner/lab/wh-lab/three && test -s clean.txt && cat clean.txt
    expect: |
      prepared transaction|0
      replication slot|0
      session with a snapshot|0
      standby feeding back|0
      writing session|0
  - name: The four timeouts, all off
    run: cd /home/learner/lab/wh-lab/three && test -s settings.txt && cat settings.txt
    expect: |
      idle_in_transaction_session_timeout|0
      idle_session_timeout|0
      statement_timeout|0
      transaction_timeout|0
  - name: What the client was told when it finally spoke
    run: cd /home/learner/lab/wh-lab/three && test -s fatal.txt && cat fatal.txt
    expect: |
      FATAL:  terminating connection due to idle-in-transaction timeout
  - name: And nothing holds an id afterwards
    run: cd /home/learner/lab/wh-lab/three && test -s after.txt && cat after.txt
    expect: |
      0
```
