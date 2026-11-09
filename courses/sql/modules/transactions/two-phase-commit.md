---
id: two-phase-commit
title: "Two-phase commit"
summary: "PREPARE TRANSACTION splits a commit in two. The first half writes everything to disk and promises the transaction can be committed later; the second half, which may come from a different session on a different day, commits it or rolls it back. Between the two halves the transaction belongs to nobody: it holds its locks and its transaction id with no backend behind it, it survives a server restart, it blocks vacuum in its database, it refuses to let the database be dropped, and with enough of them the server will not start at all."
minutes: 45
objectives:
  - Turn on max_prepared_transactions and say why it needs a restart
  - Prepare a transaction, find it in pg_prepared_xacts, and finish it with COMMIT PREPARED or ROLLBACK PREPARED
  - Show that a prepared transaction holds locks with no backend behind it and survives a restart
  - Measure what an orphaned prepared transaction costs vacuum, and which databases it costs it in
  - Recover a server that refuses to start because of prepared transactions on disk
  - List the statements a transaction cannot contain if it is to be prepared
  - Contrast XA in MySQL and the absence of anything like it in SQLite
sources:
  - title: "PostgreSQL PREPARE TRANSACTION"
    url: https://www.postgresql.org/docs/18/sql-prepare-transaction.html
  - title: "MySQL XA transactions"
    url: https://dev.mysql.com/doc/refman/8.4/en/xa.html
resources:
  - kind: reference
    title: "PostgreSQL the pg_prepared_xacts view"
    url: https://www.postgresql.org/docs/18/view-pg-prepared-xacts.html
  - kind: reference
    title: "PostgreSQL resource consumption settings"
    url: https://www.postgresql.org/docs/18/runtime-config-resource.html
  - kind: reference
    title: "PostgreSQL COMMIT PREPARED"
    url: https://www.postgresql.org/docs/18/sql-commit-prepared.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every transaction you have written so far ends with one statement. `COMMIT` is a single point: before it
the work is invisible and can still be thrown away, after it the work is permanent, and there is no
moment in between that anybody can observe.

Two-phase commit breaks that single point into two. The first half, `PREPARE TRANSACTION`, writes
everything the transaction did to disk and makes a promise: this transaction can be committed, whenever
you ask, and nothing will stop it. The second half, `COMMIT PREPARED` or `ROLLBACK PREPARED`, collects
on that promise. The two halves do not have to come from the same session, the same connection, the
same program, or the same day.

It exists for one job. If one piece of work has to land in two databases or it must land in neither,
something has to hold both databases at the point where they are each ready to commit but have not
committed yet, so that a failure on one side can still undo the other. That something is called a
transaction manager, and `PREPARE TRANSACTION` is the half of the protocol the database provides.

The reason this lesson spends most of its length on what goes wrong is that the gap between the halves
is the dangerous part. A prepared transaction that nobody ever finishes does not time out, does not get
cleaned up, is not closed when its connection drops, and is not forgotten when the server restarts. It
sits there holding its locks, and it stops vacuum from doing its job, and it will not let you drop its
database. The feature is small and the footgun is large, which is why the setting that enables it ships
turned off.

Set up a folder to work in. The first line clears out anything a previous run of this lesson left
behind, which matters more here than in other lessons because the things this lesson creates outlive
their sessions. The rest returns the server to the state a fresh install is in.

```console runnable
$ mkdir -p /home/learner/lab/tp-lab && cd /home/learner/lab/tp-lab && psql -q -tAc "select 'rollback prepared ' || quote_literal(gid) || ';' from pg_prepared_xacts" | psql -q -tA; mysql learner -N -B -e "xa rollback 'x1'" 2>/dev/null; psql -q -c "drop table if exists tp_t" -c "drop table if exists tp_v" -c "drop database if exists tp_b" 2>/dev/null; mysql learner -N -B -e "drop table if exists tp_m" 2>/dev/null; psql -q -c "alter system reset max_prepared_transactions" && sudo pg_ctlcluster 18 main restart && until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; echo ready
ready
```

## A setting that is off

The number of prepared transactions the server will hold at once is a setting, and on a server nobody
has configured it is zero, which means the feature does not work at all.

```console runnable
$ psql -tA -F '|' -c "select name, setting, context, boot_val from pg_settings where name = 'max_prepared_transactions'"
max_prepared_transactions|0|postmaster|0
```

Four columns. `setting` is the value in force and `boot_val` is the value the server would use if
nothing said otherwise, and they agree at zero, so nothing on this machine has ever changed it. The
interesting column is `context`, which says when the value can change. `postmaster` is the most
restrictive of the contexts: the value is read once when the server starts and cannot be changed while
it runs, not by a superuser, not by a reload, not by anything. A server that starts with this at zero
will refuse prepared transactions until somebody restarts it.

That is not an accident of implementation. The server allocates a fixed slot in shared memory for each
prepared transaction it might have to hold, and shared memory is sized at startup. The same reason
makes it impossible to raise the limit in an emergency, which is the detail that turns a bad afternoon
into a worse one later in this lesson.

## Preparing with it off

Write a transaction and try to prepare it.

```console runnable
$ psql -tA -c "BEGIN" -c "create table tp_t (id int primary key, v int)" -c "PREPARE TRANSACTION 'g1'" 2>&1
BEGIN
CREATE TABLE
ERROR:  prepared transactions are disabled
HINT:  Set "max_prepared_transactions" to a nonzero value.
```

The transaction opened, the table was created inside it, and the prepare was refused. The quoted string
after `PREPARE TRANSACTION` is the transaction's name, called a global transaction identifier or gid
in the documentation. It is an arbitrary string of up to two hundred bytes that you choose, and it is
how the second half of the commit will find this transaction again. A transaction manager usually puts
something traceable in it, like the identifier of the business operation the transaction is part of.

The error and the hint are both worth reading. `prepared transactions are disabled` is the feature
telling you it is switched off, and the hint names the setting. The transaction itself is now in the
aborted state, and the table it created does not exist.

## Turning it on

Change the setting with `ALTER SYSTEM`, which writes it into a file the server reads at startup, and
then ask the server to reload its configuration.

```console runnable
$ psql -tAc "alter system set max_prepared_transactions = 10" && psql -q -tAc "select pg_reload_conf()" > /dev/null && psql -tA -F '|' -c "select setting, pending_restart from pg_settings where name = 'max_prepared_transactions'"
ALTER SYSTEM
0|t
```

The reload happened and the setting is still zero. The second column is the server telling you why:
`pending_restart` is true, which means the value on disk no longer matches the value the running server
is using, and only a restart will close the gap. This column is worth remembering outside this lesson.
Any time a configuration change appears to have been ignored, `pending_restart` is the first thing to
read, because for a `postmaster` setting a reload is not a mistake that gets reported, it simply does
nothing.

```console runnable
$ sudo pg_ctlcluster 18 main restart && until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; psql -tAc "show max_prepared_transactions"
10
```

The restart command returns as soon as the server has been told to come up, which is not the same as
the server being ready to answer queries, so the `until` loop polls with the cheapest statement there
is until one of them succeeds. Waiting for a condition rather than sleeping for a guessed number of
seconds is the right shape for every readiness check you write, in a lesson or in a deploy script.

Now the setting reads ten. The server will hold up to ten prepared transactions at once, across all
databases.

## Preparing a transaction

Make a table with one row in it, so there is something to watch.

```console runnable
$ psql -q -c "create table tp_t (id int primary key, v int)" -c "insert into tp_t values (1, 0)" && psql -tAc "select v from tp_t where id = 1"
0
```

Now open a transaction, change that row, and prepare instead of committing.

```console runnable
$ psql -tA -c "BEGIN" -c "update tp_t set v = 9 where id = 1" -c "PREPARE TRANSACTION 'g1'"
BEGIN
UPDATE 1
PREPARE TRANSACTION
```

Three statements and three command tags, and the third one is a tag you have not seen before.
`PREPARE TRANSACTION` reports itself the way `COMMIT` and `ROLLBACK` do, because like them it ends the
transaction as far as this session is concerned. The session that ran those three statements is now
outside any transaction and can go on to do other work.

What it left behind is a transaction that is neither committed nor rolled back.

```console runnable
$ psql -tA -F '|' -c "select v from tp_t where id = 1" -c "select count(*) from pg_stat_activity where state like 'idle in transaction%'"
0
0
```

The row still reads zero, so the update is not visible to anybody. And there is no session sitting in
an open transaction, because the session that prepared it disconnected when psql exited. This is the
state that has no equivalent anywhere else in the system: work that has been done, is invisible, is
guaranteed to be committable, and has no connection behind it.

The catalog view that lists them is `pg_prepared_xacts`.

```console runnable
$ psql -tA -F '|' -c "select gid, owner, database, transaction is not null as has_xid, now() - prepared < interval '1 minute' as recent from pg_prepared_xacts"
g1|learner|learner|t|t
```

Five values. `gid` is the name you chose, `owner` is the role that prepared it, and `database` is the
database it belongs to, which matters because the statement that finishes it has to be sent to that
same database. `transaction` is the transaction id, still assigned and still held, which is the
column this lesson keeps coming back to. `prepared` is the timestamp, and comparing it to `now()` is
how you find the old ones, which is the only query you will actually run against this view in anger.

Note what is not here. There is no process id, no client address, no application name and no state,
because there is no process. The view is reading rows out of files in the data directory, not out of a
backend's memory.

## The session is free immediately

The session that prepared a transaction keeps nothing. Prove it by preparing one and then carrying on
in the same session.

```console runnable
$ psql -tA -c "BEGIN" -c "insert into tp_t values (2, 2)" -c "PREPARE TRANSACTION 'free'" -c "insert into tp_t values (3, 3)" -c "select count(*) from tp_t"
BEGIN
INSERT 0 1
PREPARE TRANSACTION
INSERT 0 1
2
```

Five statements. The transaction opened, inserted row two, and was prepared. Then the same session
inserted row three, outside any transaction, and it committed by itself in the ordinary way. The count
at the end is two: the original row one and the new row three. Row two is in the prepared transaction
and is invisible even to the session that wrote it.

That last point is the one people find strangest. The session has no special relationship with the
transaction it prepared. Once prepared, the transaction belongs to the database, not to a connection,
and the connection sees it exactly the way every other connection sees it, which is to say not at all.

```console runnable
$ psql -q -tAc "ROLLBACK PREPARED 'free'" && psql -tAc "select count(*) from tp_t"
2
```

`ROLLBACK PREPARED` takes the gid, finds the transaction wherever it is, and throws it away. The count
is still two, which is what you would expect, since the row it was going to add never became visible.

## It is not a session any more

A prepared transaction holds its locks. This is the whole point of the promise it makes: it cannot be
allowed to fail at commit time, so everything it would need to commit, including every lock, stays
held.

```console runnable
$ psql -tA -F '|' -c "select locktype, mode, granted, pid is null as no_backend from pg_locks where relation = 'tp_t'::regclass"
relation|RowExclusiveLock|t|t
```

One lock row, on the table, in the mode an `UPDATE` takes, granted. The fourth column is the unusual
part: `pid` is null. Every other lock you will ever see in this view has a process id, because locks
are held by backends. This one is held by a transaction with no backend. Code that joins `pg_locks` to
`pg_stat_activity` on `pid`, which is most of the lock-investigation queries you will find on the
internet, silently drops this row, which is how a prepared transaction manages to block a production
system for an hour while everybody stares at a query that shows nothing.

```console runnable
$ psql -tA -F '|' -c "select count(*) from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()" -c "select count(*) from pg_prepared_xacts"
0
1
```

Zero other client backends on the whole server, and one prepared transaction. There is nothing
connected that could be holding anything, and something is holding something.

What it holds is enough to stop a writer. Try to update the same row, with a short lock timeout so the
attempt gives up rather than waiting forever.

```console runnable
$ psql -tA -c "set lock_timeout = '500ms'" -c "update tp_t set v = 7 where id = 1" 2>&1 | head -3
SET
ERROR:  canceling statement due to lock timeout
CONTEXT:  while updating tuple (0,1) in relation "tp_t"
```

The same error a writer gets when it is blocked behind a live transaction, with the same context line
naming the tuple. From the blocked side, a prepared transaction is indistinguishable from an ordinary
one that is taking its time. The difference only shows up when you go looking for the session to talk
to, and there is no session.

## It survives a restart

Durability is the promise. A prepared transaction has been written to disk in full, so a crash or a
restart does not lose it, and more to the point does not clear it.

Build something for vacuum to work on. A thousand rows, vacuumed so the table is clean, then all of
them deleted.

```console runnable
$ psql -q -c "create table tp_v (id int)" -c "insert into tp_v select g from generate_series(1, 1000) g" -c "vacuum tp_v" -c "delete from tp_v" && psql -c "vacuum (verbose) tp_v" 2>&1 | grep tuples:
tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
```

A thousand dead rows and vacuum removed none of them. It is the same sentence an idle transaction
produces, and for the same reason: something in this database still holds a transaction id older than
the deletes, so vacuum is not allowed to remove versions that something might still be entitled to see.
The something, in this case, is `g1`. Note that `g1` never touched `tp_v`. A held transaction id pins
the horizon for the whole database, not for the tables the transaction happened to read or write.

Now restart the server.

```console runnable
$ sudo pg_ctlcluster 18 main restart && until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; psql -tA -F '|' -c "select gid, database from pg_prepared_xacts"
g1|learner
```

Still there. Every other thing that can hold up vacuum ends when its connection does, and every
connection ends when the server does. This one does not. An idle transaction is a problem that solves
itself the moment somebody bounces the server, and a prepared transaction is a problem that a bounce
makes no difference to at all.

```console runnable
$ psql -c "vacuum (verbose) tp_v" 2>&1 | grep tuples:
tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
```

Same sentence after the restart. The table will keep growing for as long as the prepared transaction
exists, and so will every other table in this database, and autovacuum will keep running and keep
achieving nothing. There is more on what that costs in [[mvcc-and-vacuum]].

## One database, not the whole server

The damage is bounded by the database. Make a second database with the same thousand dead rows in it
and vacuum there.

```console runnable
$ psql -q -c "create database tp_b" && psql -q -d tp_b -c "create table tp_w (id int)" -c "insert into tp_w select g from generate_series(1, 1000) g" -c "vacuum tp_w" -c "delete from tp_w" && psql -d tp_b -c "vacuum (verbose) tp_w" 2>&1 | grep tuples:
tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
```

All thousand removed. The prepared transaction in the `learner` database does not hold the horizon in
`tp_b`, because the snapshot it holds is only meaningful for the database it belongs to. That is a
genuine limit on the blast radius, and it is the one piece of good news in this section.

The bad news is what it does to its own database. It will not let you drop it.

```console runnable
$ printf "BEGIN;\ninsert into tp_w values (1);\nPREPARE TRANSACTION 'db1';\n" | psql -q -tA -d tp_b && psql -tAc "drop database tp_b" 2>&1 | head -2
ERROR:  database "tp_b" is being accessed by other users
DETAIL:  There is 1 prepared transaction using the database.
```

The first command prepared a transaction inside `tp_b`, and now the database cannot be dropped. The
error line is the ordinary one you get when somebody is connected, and the detail line is the part
that tells you the truth: nobody is connected, there is a prepared transaction. Read the detail line.
A team that reads only the first line goes looking for connections to kill, finds none, and concludes
that the server is lying.

```console runnable
$ psql -q -tA -d tp_b -c "ROLLBACK PREPARED 'db1'" && psql -q -c "drop database tp_b" && echo "dropped once the prepared transaction was gone"
dropped once the prepared transaction was gone
```

The rollback has to be sent to `tp_b`, because that is the database the transaction belongs to. Once
it is gone the drop goes through.

## The server that will not start

This is the failure that makes the feature frightening, and it follows directly from two facts you
have already seen: the limit cannot be raised without a restart, and prepared transactions survive
restarts.

A server that starts up and finds more prepared transactions on disk than its configured limit cannot
honour them all, and it will not start at all. Put the setting back to zero, with `g1` still on disk,
and restart.

```console runnable
$ psql -q -c "alter system set max_prepared_transactions = 0" && sudo pg_ctlcluster 18 main restart 2>&1 | grep -oE "(FATAL|HINT):.*"
FATAL:  maximum number of prepared transactions reached
HINT:  Increase "max_prepared_transactions" (currently 0).
```

The restart stopped the server and then failed to bring it back. The message is a `FATAL`, not an
`ERROR`, because it happened during startup and the thing that failed is the server itself.

```console runnable
$ psql -tAc "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: No such file or directory
```

Nothing is listening. The socket file is not there because no server created it.

```console runnable
$ pg_lsclusters | tail -1 | tr -s ' ' | cut -d' ' -f1-4
18 main 5432 down
```

Down. Notice how you got here: a configuration change that was wrong, applied by a restart that looked
routine. The setting did not have to go to zero for this to happen. Lowering it from ten to five with
six prepared transactions on disk does exactly the same thing, and so does restoring a configuration
file from a machine that was configured differently.

The way out does not involve editing any file. `pg_ctlcluster` passes options straight through to the
server, so you can start it once with a value large enough to hold what is on disk.

```console runnable
$ sudo pg_ctlcluster 18 main start -o "-c max_prepared_transactions=10" && until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; psql -tA -c "show max_prepared_transactions" -c "select gid from pg_prepared_xacts"
10
g1
```

The server is up, the running value is ten, and the transaction that caused the problem is sitting
there waiting to be dealt with. From here you can roll it back, or commit it, or leave it and fix the
configuration, but you have a running server to do it from, which you did not have a moment ago.

The value given on the command line applies to this one run. Make the stored configuration agree with
it, or the next restart puts you straight back where you were.

```console runnable
$ psql -q -c "alter system set max_prepared_transactions = 10" && psql -q -tAc "select pg_reload_conf()" > /dev/null && echo "the stored setting matches the running one again"
the stored setting matches the running one again
```

## Finding them and clearing them

The query worth having is the age of each one.

```console runnable
$ psql -tA -F '|' -c "select gid, now() - prepared > interval '1 second' as older_than_a_second from pg_prepared_xacts"
g1|t
```

In a monitoring check the interval is minutes rather than a second, and the rule is simple: a prepared
transaction older than the longest a transaction manager could reasonably take to make up its mind is
an orphan, and it is costing you from the moment it becomes one. There is nothing to balance here the
way there is with a long-running query that might be doing useful work.

Finish `g1` properly, now that it has served its purpose.

```console runnable
$ psql -tAc "COMMIT PREPARED 'g1'" && psql -tA -F '|' -c "select v from tp_t where id = 1" -c "select count(*) from pg_prepared_xacts"
COMMIT PREPARED
9
0
```

The command tag is `COMMIT PREPARED`, the row finally reads nine, and the view is empty. That update
was written half an hour of lesson ago, by a session that no longer exists, through a server restart,
and it committed exactly as promised.

```console runnable
$ psql -c "vacuum (verbose) tp_v" 2>&1 | grep tuples:
tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
```

And with the horizon released, the thousand dead rows go in the first vacuum that runs.

The limit, when you reach it, reports itself clearly. Prepare eleven transactions on a server that
allows ten.

```console runnable
$ for i in 1 2 3 4 5 6 7 8 9 10 11; do psql -q -tA -c "BEGIN" -c "insert into tp_t values (100 + $i, $i)" -c "PREPARE TRANSACTION 'lim$i'" 2>&1 | tail -2; done; psql -tAc "select count(*) from pg_prepared_xacts"
ERROR:  maximum number of prepared transactions reached
HINT:  Increase "max_prepared_transactions" (currently 10).
10
```

Ten went through quietly and the eleventh was refused, with the running value named in the hint. This
is the same message the server printed when it refused to start, which is a useful thing to know,
because it means a running server that starts refusing prepares is one restart away from being a
server that will not start.

Clearing them out in bulk is a two-step shell pattern worth keeping: generate the statements, then run
them.

```console runnable
$ psql -q -tAc "select 'rollback prepared ' || quote_literal(gid) || ';' from pg_prepared_xacts order by prepared" | head -2
rollback prepared 'lim1';
rollback prepared 'lim2';
```

`quote_literal` is doing real work there. A gid is an arbitrary string chosen by whatever prepared the
transaction, and a transaction manager that builds gids out of hostnames and operation ids can easily
produce one with a quote in it. Building the statement with string concatenation and no quoting is how
you turn a cleanup script into an incident.

Pipe the generated statements straight back into psql.

```console runnable
$ psql -q -tAc "select 'rollback prepared ' || quote_literal(gid) || ';' from pg_prepared_xacts" | psql -q -tA && psql -tAc "select count(*) from pg_prepared_xacts"
0
```

All ten gone. Rolling back is the safe default for an orphan whose owner you cannot identify, because
the work was never visible to anybody and never will be. Committing an orphan is the dangerous
direction: somewhere there may be a transaction manager that has already decided to roll this one back
and recorded that decision, and committing it here makes the two halves of a distributed operation
disagree permanently.

## What cannot be prepared

A transaction that is going to be prepared has to be able to live without its session, which rules out
anything whose state is tied to one. The errors are specific and they name the thing.

```console runnable
$ printf "BEGIN;\ncreate temp table tp_tmp (id int);\nPREPARE TRANSACTION 'g4';\n" | psql -tA 2>&1 | tail -2
CREATE TABLE
ERROR:  cannot PREPARE a transaction that has operated on temporary objects
```

A temporary table lives in a schema that belongs to the session and disappears with it, so a prepared
transaction that had touched one could not be committed after the session went away.

```console runnable
$ printf "BEGIN;\ndeclare c cursor with hold for select 1;\nPREPARE TRANSACTION 'g8';\n" | psql -tA 2>&1 | tail -2
DECLARE CURSOR
ERROR:  cannot PREPARE a transaction that has created a cursor WITH HOLD
```

A cursor declared `WITH HOLD` is the one kind of cursor that outlives its transaction, and the work of
materialising it happens at commit. There is nowhere to do that work when the commit arrives from a
different session.

And preparing when there is nothing to prepare is a warning rather than an error.

```console runnable
$ psql -tAc "PREPARE TRANSACTION 'g9'" 2>&1 | head -2
WARNING:  there is no transaction in progress
ROLLBACK
```

The tag is `ROLLBACK`, which is the same thing a bare `COMMIT` outside a transaction reports. The
statement did nothing, told you so at warning level, and did not fail, so a script that only checks
exit status will not notice. This is the one case in this lesson where the server lets something
through quietly.

## Not the same as PREPARE

There is a completely unrelated statement called `PREPARE`, which creates a prepared statement: a
parsed and planned query that you execute later with parameters. The similar name causes real
confusion, and the two have nothing to do with each other.

```console runnable
$ psql -tA -c 'PREPARE p1 AS select $1::int + 1' -c "EXECUTE p1 (41)" -c "select count(*) from pg_prepared_statements" -c "select count(*) from pg_prepared_xacts"
PREPARE
42
1
0
```

The tag is `PREPARE`, not `PREPARE TRANSACTION`. It made a prepared statement, which `EXECUTE` then
ran with the argument forty-one. The two counts at the end are the tell: one prepared statement, zero
prepared transactions. Prepared statements live in the session and vanish with it, which is the exact
opposite of everything in the rest of this lesson. Note the single quotes around that first statement,
which stop the shell from treating the parameter placeholder as a shell variable.

## Two databases, by hand

Here is the thing the feature is for, done manually so you can see the shape. Two databases, one table
each, one piece of work that has to land in both or neither.

```console runnable
$ psql -q -c "create database tp_b" && psql -q -d tp_b -c "create table tp_x (id int)" && echo "two databases, one table each"
two databases, one table each
```

Do the work on both sides and prepare both, with gids that name the operation.

```console runnable
$ printf "BEGIN;\ninsert into tp_t values (300, 1);\nPREPARE TRANSACTION 'order-42-a';\n" | psql -q -tA; printf "BEGIN;\ninsert into tp_x values (300);\nPREPARE TRANSACTION 'order-42-b';\n" | psql -q -tA -d tp_b; psql -tA -F '|' -c "select gid, database from pg_prepared_xacts order by gid"
order-42-a|learner
order-42-b|tp_b
```

This is the moment the protocol exists for. Both sides have done their work, both have written it
durably, both have promised to commit on demand, and neither has committed. If the second prepare had
failed, the correct action would have been to roll the first one back, and that option is still open.
Both sides said yes, so commit both.

```console runnable
$ psql -q -tAc "COMMIT PREPARED 'order-42-a'" && psql -q -tA -d tp_b -c "COMMIT PREPARED 'order-42-b'" && psql -tAc "select count(*) from tp_t where id = 300" && psql -tA -d tp_b -c "select count(*) from tp_x"
1
1
```

One row on each side. What is missing from this demonstration is the hard part. A real transaction
manager writes down its decision somewhere durable before it sends the first `COMMIT PREPARED`, so
that if it dies between the two commits it can come back and finish the job. Without that written
decision, a crash in the middle leaves one side committed and one side prepared, and nothing in the
database can tell you which way it was supposed to go. Writing that log correctly is why you use a
transaction manager rather than writing this yourself, and why the honest answer to most requests for
distributed transactions is to redesign the work so it does not need them.

## Other engines

MySQL implements the same protocol under the name XA, with different statements and the same hazards.
The transaction is bracketed by `xa start` and `xa end` rather than `BEGIN`, and then prepared.

```console runnable
$ mysql learner -N -B -e "create table tp_m (id int primary key, v int) engine=innodb; insert into tp_m values (1, 0)" && mysql learner -N -B -e "select v from tp_m where id = 1"
0
```

```console runnable
$ printf "xa start 'x1';\nupdate tp_m set v = 9 where id = 1;\nxa end 'x1';\nxa prepare 'x1';\n" | mysql learner -N -B && echo "prepared, and the client has gone"
prepared, and the client has gone
```

Four statements, and the client exited at the end of them. Nothing is connected.

```console runnable
$ mysql learner -N -B -e "select v from tp_m where id = 1"
0
```

Invisible, like the PostgreSQL one. The view equivalent is a statement rather than a table.

```console runnable
$ mysql learner -N -B -e "xa recover" | tr '\t' '|'
1|2|0|x1
```

Four columns, run through `tr` to make the tab separators visible. The first is the format id, the
second and third are the lengths of the two parts of the identifier, and the fourth is the identifier
itself. XA identifiers have more structure than a PostgreSQL gid, which is why the output needs three
numbers to describe one name.

The locks are held, exactly as they are in PostgreSQL.

```console runnable
$ mysql learner -N -B -e "set innodb_lock_wait_timeout = 2; update tp_m set v = 7 where id = 1" 2>&1 | head -1
ERROR 1205 (HY000) at line 1: Lock wait timeout exceeded; try restarting transaction
```

Error 1205 after two seconds, which is the ordinary lock wait timeout. From the blocked side a
dangling XA transaction is indistinguishable from a slow one, and the advice in the message, to restart
the transaction, is useless here because retrying will block again.

There is one wrinkle worth knowing about `xa recover`. An identifier with unprintable bytes in it comes
back unreadable, so the statement has a variant that prints the identifier as hexadecimal instead.

```console runnable
$ mysql learner -N -B -e "xa recover convert xid" | tr '\t' '|'
1|2|0|0x7831
```

`0x7831` is the two bytes of the string x1. You need this form to build the `xa commit` or
`xa rollback` statement for any identifier a transaction manager generated, because those are rarely
printable.

```console runnable
$ mysql learner -N -B -e "xa commit 'x1'" && mysql learner -N -B -e "select v from tp_m where id = 1"
9
```

Committed, by a client that had nothing to do with the one that prepared it.

SQLite has nothing of the kind, and the parser does not recognise the words.

```console runnable
$ sqlite3 :memory: "prepare transaction 'g';" 2>&1 | head -1
Error: in prepare, near "prepare": syntax error
```

Which is the right answer for what SQLite is. Two-phase commit coordinates a commit across more than
one independent resource, and a database that is one file being written by one writer at a time has no
second resource to coordinate with. If you need a piece of work to span a SQLite database and something
else, the coordination has to happen in your application, and it will look like the written-down
decision that the transaction manager in the previous section was keeping.

Three engines and two answers, and the advice that holds across both of them is that a prepared
transaction is a promise nobody is around to keep. Set `max_prepared_transactions` to zero unless a
transaction manager actually needs it, and if one does, monitor the age of the oldest prepared
transaction with the same seriousness you monitor disk space. More on the settings side of this in
[[configuration]], on the locks in [[locking]], and on what the application end of a transaction
manager looks like in [[from-application-code]]. Watching for them is part of [[monitoring]].

```quiz
id: tp-why-a-restart
question: "max_prepared_transactions is zero and you need prepared transactions working right now, on a server you cannot take down. What can you do?"
options:
  - text: Nothing; its context is postmaster, so the value is fixed for the life of the running server and only a restart can change it
    correct: true
  - text: Set it with ALTER SYSTEM and reload, which takes effect immediately
    correct: false
  - text: Set it with SET for the session that needs it
    correct: false
  - text: Set it with ALTER DATABASE, which applies to the next connection
    correct: false
explain: "The server allocates a shared memory slot for each prepared transaction it might have to hold, and shared memory is sized once at startup. ALTER SYSTEM writes the new value down and pg_settings reports pending_restart as true, but the running server keeps using the old one."
```

```quiz
id: tp-the-session-after
question: "A session runs BEGIN, one UPDATE, then PREPARE TRANSACTION. What state is that session in afterwards?"
options:
  - text: Outside any transaction, holding nothing, free to run other work that commits normally
    correct: true
  - text: Still in the transaction, which it must now commit or roll back
    correct: false
  - text: In the aborted state until it issues COMMIT PREPARED
    correct: false
  - text: Holding the transaction's locks until it disconnects
    correct: false
explain: "PREPARE TRANSACTION ends the transaction as far as the session is concerned, which is why it reports a command tag like COMMIT and ROLLBACK do. The transaction now belongs to the database. The session cannot even see the rows it just wrote."
```

```quiz
id: tp-locks-with-no-pid
question: "Your lock investigation query joins pg_locks to pg_stat_activity on pid, and it returns nothing while an update has been blocked for ten minutes. What is the most likely explanation?"
options:
  - text: The lock is held by a prepared transaction, whose pg_locks rows have a null pid and so are dropped by the join
    correct: true
  - text: The blocked update is waiting on disk rather than on a lock
    correct: false
  - text: pg_locks only shows locks taken in the current database
    correct: false
  - text: The blocking session is in another database, so it does not appear in pg_stat_activity
    correct: false
explain: "A prepared transaction holds every lock the transaction took, with no backend behind it, so its pg_locks rows carry a null pid. An inner join to pg_stat_activity silently discards exactly the rows you are looking for."
```

```quiz
id: tp-after-a-restart
question: "A prepared transaction has been blocking vacuum for an hour. Somebody restarts the server. What happens to it?"
options:
  - text: Nothing; it is on disk, it comes back with the server, and it goes on blocking vacuum
    correct: true
  - text: It is rolled back, because the session that created it is gone
    correct: false
  - text: It is committed, because it already promised it could be
    correct: false
  - text: It is rolled back only if the restart was clean
    correct: false
explain: "A prepared transaction is written to disk in full, which is what makes the promise durable. Every other thing that holds up vacuum dies with its connection, and every connection dies with the server. This one comes back with the server and carries on."
```

```quiz
id: tp-which-databases
question: "A prepared transaction sits in the database orders. Which tables can vacuum no longer clean up dead rows in?"
options:
  - text: Every table in orders, whether or not the transaction touched it
    correct: true
  - text: Only the tables the prepared transaction wrote to
    correct: false
  - text: Every table on the server, in every database
    correct: false
  - text: None; a prepared transaction has already written everything to disk and holds no snapshot
    correct: false
explain: "A held transaction id pins the horizon for its whole database, so a prepared transaction that updated one row stops vacuum reclaiming anything anywhere in that database. Other databases are unaffected, which is the one real limit on the damage."
```

```quiz
id: tp-cannot-drop
question: "DROP DATABASE reports that the database is being accessed by other users, and pg_stat_activity shows no connections to it at all. What should you read next?"
options:
  - text: The DETAIL line of the error, which says how many prepared transactions are using the database
    correct: true
  - text: pg_locks, to find the session holding the database lock
    correct: false
  - text: The server log, because the connection count in pg_stat_activity is only refreshed periodically
    correct: false
  - text: pg_stat_database, which counts connections more accurately
    correct: false
explain: "The headline error is the same one you get for a live connection, and the detail line is where the real cause is. A prepared transaction counts as a user of its database for this purpose, and the database cannot be dropped until it is finished."
```

```quiz
id: tp-will-not-start
question: "A server has eight prepared transactions on disk. Somebody lowers max_prepared_transactions to four and restarts. What happens?"
options:
  - text: The server refuses to start, with a FATAL about the maximum number of prepared transactions
    correct: true
  - text: It starts, keeps four of them and discards the rest
    correct: false
  - text: It starts and rolls all eight back
    correct: false
  - text: It starts with the old value and logs a warning
    correct: false
explain: "The server cannot honour more prepared transactions than it has slots for, so it refuses to start rather than silently discarding any. The way out is to start it once with the setting passed through pg_ctlcluster with -o, then clear the transactions and fix the configuration."
```

```quiz
id: tp-what-cannot-be-prepared
question: "Which of these makes a transaction impossible to prepare?"
options:
  - text: It created a temporary table
    correct: true
  - text: It updated ten thousand rows
    correct: false
  - text: It ran at the repeatable read isolation level
    correct: false
  - text: It took an explicit table lock
    correct: false
explain: "A temporary table lives in a schema that belongs to the session, so a transaction that touched one could not be committed after the session is gone. A cursor declared WITH HOLD is refused for the same kind of reason. Row counts, isolation level and explicit locks are all fine."
```

```quiz
id: tp-orphan-direction
question: "You find a prepared transaction that is three days old, with a gid you cannot trace to anything. What is the safer way to clear it?"
options:
  - text: ROLLBACK PREPARED, because the work was never visible to anybody and committing it could disagree with a decision some transaction manager already recorded
    correct: true
  - text: COMMIT PREPARED, because the transaction already promised it could commit
    correct: false
  - text: Delete its row from pg_prepared_xacts
    correct: false
  - text: Restart the server, which clears prepared transactions that have no session
    correct: false
explain: "Rolling back loses work that was never visible. Committing an orphan can permanently split a distributed operation whose other half was already rolled back. The view is read-only, and a restart changes nothing."
```

```mistakes
- mistake: Turning on max_prepared_transactions because a tutorial or a connection pool mentioned it.
  fix: Leave it at zero unless a transaction manager genuinely needs it. The feature has no safety net and nothing in the server cleans up after it.
- mistake: Changing max_prepared_transactions with ALTER SYSTEM and a reload, then wondering why prepares are still refused.
  fix: Its context is postmaster. Read pending_restart in pg_settings, and plan a restart.
- mistake: Lowering max_prepared_transactions on a server that has prepared transactions on disk.
  fix: The next restart will fail with a FATAL and the server will stay down. Clear the prepared transactions first, or start once with the old value passed on the command line.
- mistake: Expecting a prepared transaction to be rolled back when its connection drops.
  fix: It is not tied to a connection. It survives disconnection, a server restart and a crash, and it is still there next week.
- mistake: Looking for the session that holds a blocking lock by joining pg_locks to pg_stat_activity.
  fix: A prepared transaction has a null pid, so the join drops it. Query pg_prepared_xacts separately whenever a lock has no visible holder.
- mistake: Assuming an orphan is harmless because the work it did is invisible.
  fix: It holds a transaction id, which pins the vacuum horizon for every table in its database, and it holds every lock the transaction took.
- mistake: Treating the DROP DATABASE error about other users as a connection problem.
  fix: Read the detail line. A prepared transaction counts as a user of the database, and it has to be finished in that database before the drop can proceed.
- mistake: Committing an orphaned prepared transaction to make it go away.
  fix: Roll it back. Its other half may already have been rolled back elsewhere, and committing this one makes the two sides disagree with no way to tell.
- mistake: Building rollback statements by concatenating the gid into a string.
  fix: A gid is arbitrary text chosen by a transaction manager and can contain quotes. Use quote_literal to build the statement.
- mistake: Confusing PREPARE with PREPARE TRANSACTION.
  fix: PREPARE makes a prepared statement, which lives in the session and disappears with it. They appear in different views, pg_prepared_statements and pg_prepared_xacts.
```

## Practice

```task
id: xp-preparing-and-finishing
title: Preparing and finishing
goal: |
  Work in `/home/learner/lab/tp-lab/one`. The table `xp_t (id int primary key, v int)` holds one row,
  `(1, 0)`.

  Open a transaction, set that row's `v` to 9, and prepare it under the name `xp-a`. Record the three
  command tags it printed.

  With it prepared, read the gid, owner and database out of the catalog view that lists prepared
  transactions, and then read the value of the row, from a new session. Record both.

  Finish `xp-a` so that the change lands, and record the command tag and the value of the row
  afterwards.

  Then prepare a second transaction, under the name `xp-b`, that inserts the row `(2, 2)`. Finish that
  one so that the change does not land, and record the command tag, the number of rows in the table
  and the number of prepared transactions left.

  Write four files:

  - `prepared.txt`: three lines, the command tags from the prepare.
  - `view.txt`: two lines, the catalog row with its fields separated by `|`, then the value of the row.
  - `committed.txt`: two lines, the command tag and the value.
  - `rolled.txt`: three lines, the command tag, the row count and the count of prepared transactions.
folder: /home/learner/lab/tp-lab/one
setup: |
  mkdir -p /home/learner/lab/tp-lab/one
  rm -f /home/learner/lab/tp-lab/one/*.txt
  for d in $(psql -tAc "select distinct database from pg_prepared_xacts"); do psql -q -tAc "select 'rollback prepared ' || quote_literal(gid) || ';' from pg_prepared_xacts where database = current_database()" -d "$d" | psql -q -tA -d "$d"; done
  if [ "$(psql -tAc "show max_prepared_transactions")" = "0" ]; then psql -q -c "alter system set max_prepared_transactions = 10"; sudo pg_ctlcluster 18 main restart; until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; fi
  psql -q -c "drop table if exists xp_t" -c "create table xp_t (id int primary key, v int)" -c "insert into xp_t values (1, 0)"
hints:
  - 'psql -tA prints command tags and values with no decoration, and -F sets the separator between columns.'
  - 'The view is pg_prepared_xacts, and the statements that finish a prepared transaction name it by its gid.'
  - 'A gid with a dash in it still has to be a single quoted string in the SQL.'
checks:
  - name: The transaction was prepared
    run: cd /home/learner/lab/tp-lab/one && test -s prepared.txt && cat prepared.txt
    expect: |
      BEGIN
      UPDATE 1
      PREPARE TRANSACTION
  - name: The catalog shows it and the row does not
    run: cd /home/learner/lab/tp-lab/one && test -s view.txt && cat view.txt
    expect: |
      xp-a|learner|learner
      0
  - name: Committing it landed the change
    run: cd /home/learner/lab/tp-lab/one && test -s committed.txt && cat committed.txt
    expect: |
      COMMIT PREPARED
      9
  - name: Rolling the second one back left nothing
    run: cd /home/learner/lab/tp-lab/one && test -s rolled.txt && cat rolled.txt
    expect: |
      ROLLBACK PREPARED
      1
      0
solution: |
  cd /home/learner/lab/tp-lab/one
  psql -tA -c "BEGIN" -c "update xp_t set v = 9 where id = 1" -c "PREPARE TRANSACTION 'xp-a'" > prepared.txt
  psql -tA -F '|' -c "select gid, owner, database from pg_prepared_xacts" -c "select v from xp_t where id = 1" > view.txt
  psql -tA -c "COMMIT PREPARED 'xp-a'" -c "select v from xp_t where id = 1" > committed.txt
  psql -q -tA -c "BEGIN" -c "insert into xp_t values (2, 2)" -c "PREPARE TRANSACTION 'xp-b'"
  psql -tA -c "ROLLBACK PREPARED 'xp-b'" -c "select count(*) from xp_t" -c "select count(*) from pg_prepared_xacts" > rolled.txt
  cat prepared.txt view.txt committed.txt rolled.txt
```

```task
id: xp-what-an-orphan-costs
title: What an orphan costs
goal: |
  Work in `/home/learner/lab/tp-lab/two`. The database `learner` holds `xp_k (id int, v int)` with one
  row and `xp_v (id int)` with a thousand rows, both vacuumed. A second database, `xp_b`, holds
  `xp_w (id int)`.

  Prepare a transaction named `xp-orphan` that updates the row in `xp_k`, and leave it. Then delete
  every row from `xp_v` and run a verbose vacuum on it. Record the line of that vacuum's output that
  counts tuples, and nothing else.

  Restart the server, wait for it to answer again, and record the gid and database of every prepared
  transaction that is still there.

  Then prepare a transaction named `xp-other` inside `xp_b` that inserts a row into `xp_w`, and try to
  drop `xp_b`. Record the first two lines of what that prints.

  Finally finish both prepared transactions so that neither change lands, run the verbose vacuum on
  `xp_v` again, and record its tuple line.

  Write four files:

  - `blocked.txt`: one line, the tuple count while the orphan exists.
  - `restart.txt`: one line, the gid and database separated by `|`, read after the restart.
  - `dropdb.txt`: two lines, the refusal and its detail.
  - `freed.txt`: one line, the tuple count once nothing is prepared.
folder: /home/learner/lab/tp-lab/two
setup: |
  mkdir -p /home/learner/lab/tp-lab/two
  rm -f /home/learner/lab/tp-lab/two/*.txt
  for d in $(psql -tAc "select distinct database from pg_prepared_xacts"); do psql -q -tAc "select 'rollback prepared ' || quote_literal(gid) || ';' from pg_prepared_xacts where database = current_database()" -d "$d" | psql -q -tA -d "$d"; done
  if [ "$(psql -tAc "show max_prepared_transactions")" = "0" ]; then psql -q -c "alter system set max_prepared_transactions = 10"; sudo pg_ctlcluster 18 main restart; until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done; fi
  psql -q -c "drop database if exists xp_b"
  psql -q -c "drop table if exists xp_k" -c "create table xp_k (id int, v int)" -c "insert into xp_k values (1, 0)" -c "vacuum xp_k"
  psql -q -c "drop table if exists xp_v" -c "create table xp_v (id int)" -c "insert into xp_v select g from generate_series(1, 1000) g" -c "vacuum xp_v"
  psql -q -c "create database xp_b"
  psql -q -d xp_b -c "create table xp_w (id int)"
hints:
  - 'A verbose vacuum writes its report to standard error, so redirect it before grepping for the line about tuples.'
  - 'After pg_ctlcluster restarts the server, poll with a cheap statement until it answers rather than sleeping.'
  - 'A prepared transaction has to be finished in the database it belongs to, which is the database column of the view.'
checks:
  - name: The orphan stopped vacuum
    run: cd /home/learner/lab/tp-lab/two && test -s blocked.txt && cat blocked.txt
    expect: |
      tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
  - name: It survived the restart
    run: cd /home/learner/lab/tp-lab/two && test -s restart.txt && cat restart.txt
    expect: |
      xp-orphan|learner
  - name: The database could not be dropped
    run: cd /home/learner/lab/tp-lab/two && test -s dropdb.txt && cat dropdb.txt
    expect: |
      ERROR:  database "xp_b" is being accessed by other users
      DETAIL:  There is 1 prepared transaction using the database.
  - name: Clearing them freed the dead rows
    run: cd /home/learner/lab/tp-lab/two && test -s freed.txt && cat freed.txt
    expect: |
      tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
solution: |
  cd /home/learner/lab/tp-lab/two
  printf "BEGIN;\nupdate xp_k set v = 1;\nPREPARE TRANSACTION 'xp-orphan';\n" | psql -q -tA
  psql -q -c "delete from xp_v"
  psql -c "vacuum (verbose) xp_v" 2>&1 | grep tuples: > blocked.txt
  sudo pg_ctlcluster 18 main restart
  until psql -tAc "select 1" > /dev/null 2>&1; do sleep 0.2; done
  psql -tA -F '|' -c "select gid, database from pg_prepared_xacts" > restart.txt
  printf "BEGIN;\ninsert into xp_w values (1);\nPREPARE TRANSACTION 'xp-other';\n" | psql -q -tA -d xp_b
  psql -tAc "drop database xp_b" 2>&1 | head -2 > dropdb.txt
  psql -q -tA -d xp_b -c "ROLLBACK PREPARED 'xp-other'"
  psql -q -tAc "ROLLBACK PREPARED 'xp-orphan'"
  psql -c "vacuum (verbose) xp_v" 2>&1 | grep tuples: > freed.txt
  cat blocked.txt restart.txt dropdb.txt freed.txt
```

```task
id: xp-xa-in-mysql
title: XA in MySQL
goal: |
  Work in `/home/learner/lab/tp-lab/three`. The MySQL table `xp_m (id int primary key, v int)` holds
  one row, `(1, 0)`.

  Prepare an XA transaction named `xm1` that sets that row's `v` to 9, and let the client exit.

  Record what the statement that lists prepared XA transactions reports, with its tab separators
  turned into `|` so the columns are readable.

  Then show what the rest of the server sees: read the value of the row, and try to update it with a
  lock wait timeout of two seconds. Record the value and the first line of the error, in that order.

  Then commit the XA transaction and record the value of the row.

  Finally, ask SQLite to prepare a transaction and record the first line of what it says.

  Write four files:

  - `recover.txt`: one line, the columns separated by `|`.
  - `held.txt`: two lines, the value and the error.
  - `after.txt`: one line, the value after the commit.
  - `sqlite.txt`: one line, what SQLite answered.
folder: /home/learner/lab/tp-lab/three
setup: |
  mkdir -p /home/learner/lab/tp-lab/three
  rm -f /home/learner/lab/tp-lab/three/*.txt
  for g in $(mysql learner -N -B -e "xa recover" 2>/dev/null | cut -f4); do mysql learner -N -B -e "xa rollback '$g'" 2>/dev/null; done
  mysql learner -N -B -e "drop table if exists xp_m; create table xp_m (id int primary key, v int) engine=innodb; insert into xp_m values (1, 0)"
hints:
  - 'An XA transaction is bracketed by xa start and xa end before it can be prepared.'
  - 'The mysql client with -N -B prints rows with no headers and tabs between the columns, which tr can translate.'
  - 'innodb_lock_wait_timeout can be set for one statement batch with a set before the update.'
checks:
  - name: The prepared XA transaction is listed
    run: cd /home/learner/lab/tp-lab/three && test -s recover.txt && cat recover.txt
    expect: |
      1|3|0|xm1
  - name: It is invisible and it holds its locks
    run: cd /home/learner/lab/tp-lab/three && test -s held.txt && cat held.txt
    expect: |
      0
      ERROR 1205 (HY000) at line 1: Lock wait timeout exceeded; try restarting transaction
  - name: Committing it landed the change
    run: cd /home/learner/lab/tp-lab/three && test -s after.txt && cat after.txt
    expect: |
      9
  - name: SQLite has nothing of the kind
    run: cd /home/learner/lab/tp-lab/three && test -s sqlite.txt && cat sqlite.txt
    expect: |
      Error: in prepare, near "prepare": syntax error
solution: |
  cd /home/learner/lab/tp-lab/three
  printf "xa start 'xm1';\nupdate xp_m set v = 9 where id = 1;\nxa end 'xm1';\nxa prepare 'xm1';\n" | mysql learner -N -B
  mysql learner -N -B -e "xa recover" | tr '\t' '|' > recover.txt
  mysql learner -N -B -e "select v from xp_m where id = 1" > held.txt
  mysql learner -N -B -e "set innodb_lock_wait_timeout = 2; update xp_m set v = 7 where id = 1" 2>&1 | head -1 >> held.txt
  mysql learner -N -B -e "xa commit 'xm1'"
  mysql learner -N -B -e "select v from xp_m where id = 1" > after.txt
  sqlite3 :memory: "prepare transaction 'g';" 2>&1 | head -1 > sqlite.txt
  cat recover.txt held.txt after.txt sqlite.txt
```
