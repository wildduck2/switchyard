---
id: begin-commit-rollback
title: "BEGIN, COMMIT and ROLLBACK"
summary: "A transaction is the unit the server either keeps all of or none of. You have been using them all along without writing one, because every statement that arrives on its own is wrapped in one before it runs. This lesson makes that visible by recording the transaction id each statement ran under, then groups two writes into one transaction and watches both ids collapse to a single number. From there it does the thing the word rollback actually means: writes a row, reads it back inside the same transaction, discards it, and finds the table unchanged. The important half is the proof, and the proof needs a second session. A transaction is held open in the background while another connection reads the same row and reports the old value, and the new value appears in that second session at the moment of commit and never before. The lesson ends by weighing what a rollback costs, because the discarded rows were written to disk before anything was discarded."
minutes: 50
objectives:
  - Show that a single statement already runs inside a transaction of its own
  - Group several writes into one transaction with BEGIN and COMMIT
  - Discard a group of writes with ROLLBACK and prove the table is unchanged
  - Read uncommitted changes from inside the writing session and fail to read them from outside
  - Name the synonyms the standard and Postgres accept for each of the three keywords
  - Explain what a rolled back transaction still costs in written pages
  - Compare the behaviour with MySQL and SQLite, including an engine that cannot roll back at all
sources:
  - title: "PostgreSQL tutorial on transactions"
    url: https://www.postgresql.org/docs/18/tutorial-transactions.html
  - title: "PostgreSQL BEGIN"
    url: https://www.postgresql.org/docs/18/sql-begin.html
resources:
  - kind: reference
    title: "PostgreSQL COMMIT"
    url: https://www.postgresql.org/docs/18/sql-commit.html
  - kind: reference
    title: "PostgreSQL ROLLBACK"
    url: https://www.postgresql.org/docs/18/sql-rollback.html
  - kind: reference
    title: "MySQL START TRANSACTION, COMMIT and ROLLBACK"
    url: https://dev.mysql.com/doc/refman/8.4/en/commit.html
  - kind: reference
    title: "SQLite transactions"
    url: https://www.sqlite.org/lang_transaction.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A transaction is a group of statements that the server treats as one indivisible change. Either every statement in the group takes effect, or none of them does, and no other session ever sees a state in between.

That is the definition, and it sounds like a feature you switch on. It is not. Every statement you have run in this course so far was already inside a transaction - the server opened one before the statement, closed it after, and told you nothing about it. Writing `BEGIN` does not turn transactions on. It only widens the boundary, from one statement to as many as you like.

This lesson starts by making the invisible boundary visible, then moves it, then undoes a group of writes and proves from a second connection that nothing outside ever saw them.

Start with a clean table and a look at the two settings that describe the transaction you are currently in.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tn_x" -c "DROP TABLE IF EXISTS tn_t" 2>/dev/null; mysql learner -N -B -e "drop table if exists tn_m; drop table if exists tn_old" 2>/dev/null; rm -f /home/learner/lab/tn.db; echo ready
ready
$ psql -tA -F '|' -c "show transaction_isolation" -c "show transaction_read_only"
read committed
off
```

Both of those are properties of a transaction, and both answer even though you never started one. They answer because one is running. `read committed` is the default isolation level, which is the subject of [[isolation-levels]]; `off` means this transaction is allowed to write.

## A statement you did not wrap is still a transaction

To see the boundary you need something that differs between transactions, and the obvious candidate is the transaction id. The server hands out a number to each transaction that writes, and `pg_current_xact_id()` returns the one the calling statement is running under. Store it in a column alongside the row it wrote and you can read the boundaries back out afterwards.

```console runnable
$ psql -q -c "create table tn_x (n int, x xid8)" -c "insert into tn_x values (1, pg_current_xact_id())" -c "insert into tn_x values (2, pg_current_xact_id())" && psql -q -tA -F '|' -c "select count(*), count(distinct x) from tn_x"
2|2
```

Two rows, two different transaction ids. Those two inserts arrived as two separate commands on one connection, and the server wrapped each of them in its own transaction. The first was committed and durable before the second had started.

The `xid8` type is the 64-bit transaction counter. There is an older 32-bit `xid` type and an older function named `txid_current()` that returns a `bigint`; they describe the same counter and the newer names are the ones to use.

Now ask for the same two inserts inside an explicit transaction.

```console runnable
$ psql -q -c "truncate tn_x" -c "BEGIN; insert into tn_x values (1, pg_current_xact_id()); insert into tn_x values (2, pg_current_xact_id()); COMMIT" && psql -q -tA -F '|' -c "select count(*), count(distinct x) from tn_x"
2|1
```

Two rows again, but one id this time. The boundary moved. That single number is the whole of what `BEGIN` did.

A statement that only reads is subtler. It still runs inside a transaction, but the server does not spend a transaction id on it, because ids are only needed to stamp rows that were written.

```console runnable
$ psql -q -tA -c "select pg_current_xact_id_if_assigned() is null as no_id_for_a_read"
t
$ psql -q -tA -c "BEGIN; select count(*) from tn_x; select pg_current_xact_id_if_assigned() is null as still_no_id; COMMIT"
2
t
```

The `_if_assigned` variant returns null rather than allocating one, which is why it is the safe function to ask with. Calling plain `pg_current_xact_id()` inside a read-only transaction would assign an id just to answer the question, which is a real cost on a busy server and a classic way to make a monitoring query the most expensive thing running.

The id appears the moment the transaction writes something.

```console runnable
$ psql -q -tA -c "BEGIN; insert into tn_x values (3, pg_current_xact_id()); select pg_current_xact_id_if_assigned() is null as still_no_id; ROLLBACK"
f
```

So a read-only transaction is free of the counter entirely, and a writing one takes exactly one number no matter how many rows it touches.

## The three tags, and the pairs of synonyms

Run the three statements separately and psql prints a command tag for each, the same way it does for `INSERT` or `UPDATE`.

```console runnable
$ psql -c "BEGIN" -c "insert into tn_x values (4, pg_current_xact_id())" -c "ROLLBACK" && psql -q -tA -c "select count(*) from tn_x"
BEGIN
INSERT 0 1
ROLLBACK
2
```

Three tags and then a count of two, which is the count from before the insert. Note what this proves about psql: several `-c` options are sent over one connection in one session, so a `BEGIN` in one of them is still in force when the next arrives. They are separate commands, not separate sessions.

The keywords come in pairs. `BEGIN` and `START TRANSACTION` both open one; `COMMIT` and `END` both close one keeping the work; `ROLLBACK` and `ABORT` both close one throwing it away. `START TRANSACTION` is the spelling in the SQL standard, the other three are Postgres extensions, and all six do the same thing.

```console runnable
$ psql -q -tA -c "BEGIN; insert into tn_x values (5, pg_current_xact_id()); END" && psql -q -tA -c "select count(*) from tn_x"
3
$ psql -q -tA -c "START TRANSACTION; insert into tn_x values (6, pg_current_xact_id()); ABORT" && psql -q -tA -c "select count(*) from tn_x"
3
```

The first kept its row, the second discarded it, and the count went from two to three and then stayed there.

There is a fourth way for a transaction to end, and it is the one that matters operationally: the connection goes away while the transaction is still open.

```console runnable
$ psql -q -c "BEGIN" -c "insert into tn_x values (7, pg_current_xact_id())"; psql -q -tA -c "select count(*) from tn_x"
3
```

No `COMMIT` and no `ROLLBACK` were sent. psql ran out of commands and exited, the server saw the connection close with a transaction in progress, and rolled it back. A lost connection, a killed process and a crashed application all end the same way, which is the property that makes the whole mechanism safe to rely on: the default outcome is not to keep the work.

## ROLLBACK discards the whole group

Build a one-row table to watch.

```console runnable
$ psql -q -c "truncate tn_x" -c "create table tn_t (id int primary key, n int)" -c "insert into tn_t values (1, 1)" && psql -q -tA -c "select n from tn_t where id = 1"
1
```

Now update it inside a transaction, read it back inside the same transaction, and roll back.

```console runnable
$ psql -q -tA -c "BEGIN; update tn_t set n = 2 where id = 1; select n from tn_t where id = 1; ROLLBACK" && psql -q -tA -c "select n from tn_t where id = 1"
2
1
```

Two lines, and they disagree on purpose. The first is the transaction reading its own uncommitted write and seeing `2`. The second is a new transaction afterwards, reading `1`. The update was real inside the boundary and never existed outside it.

The same holds for a group of any size, and the point of the group is that it is all or nothing.

```console runnable
$ psql -q -tA -c "BEGIN; insert into tn_t values (2, 20); insert into tn_t values (3, 30); ROLLBACK" && psql -q -tA -c "select count(*) from tn_t"
1
```

Neither insert survived. Not the first one because the second was discarded, and not some fraction of each. The group is the unit.

This is the property that makes a transaction worth writing by hand. A transfer that debits one account and credits another is two statements and one invariant, and the invariant only holds if nobody can observe the moment between them. Wrapping them makes the moment unobservable.

## Proving it from another session

Everything so far was one connection talking about itself, which proves less than it looks. A transaction that reads its own writes could just be a client-side buffer. The claim worth testing is the one about everybody else: that no other session sees the change until the commit, and sees it immediately after.

Testing that needs two sessions at once. Put one in the background holding a transaction open, with a `pg_sleep` after the write to keep it open long enough to look at.

```console runnable
$ (printf "BEGIN;\nupdate tn_t set n = 99 where id = 1;\nselect pg_sleep(4);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'tn_t'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; echo "the other session has written its row"
the other session has written its row
```

The `until` loop is doing something important and is worth reading carefully. A fixed `sleep 1` would be a bet that the background psql connected and ran its update within a second, which is true on an idle machine and false on a loaded one. Instead the loop watches `pg_locks` for the row-level write lock that the update takes, and continues the moment it appears. The lesson is now synchronised with the other session rather than with the clock.

With the other session holding an uncommitted update, read the row from here.

```console runnable
$ psql -tA -c "select n from tn_t where id = 1"
1
$ psql -tA -c "select count(*) from pg_stat_activity where xact_start is not null and pid <> pg_backend_pid() and backend_type = 'client backend'"
1
```

The value is `1`. The other session believes it is `99` and has believed so for several hundred milliseconds. The second query confirms the other session is real and is inside a transaction: `xact_start` in `pg_stat_activity` is non-null exactly while a transaction is open, and it is the column to watch when hunting for transactions somebody left open.

Now wait for the background job to reach its `COMMIT` and read again.

```console runnable
$ wait; psql -tA -c "select n from tn_t where id = 1"
99
```

That is the whole promise, demonstrated in three readings: `1` before, `1` during, `99` after. There was no moment at which this session could observe a half-applied change, and the switch from one value to the other happened at the commit, not at the update.

Run the same shape again with two writes and a rollback at the end.

```console runnable
$ (printf "BEGIN;\nupdate tn_t set n = 7 where id = 1;\ninsert into tn_t values (4, 40);\nselect pg_sleep(4);\nROLLBACK;\n" | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'tn_t'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select count(*), max(n) from tn_t"
1|99
$ wait; psql -tA -F '|' -c "select count(*), max(n) from tn_t"
1|99
```

One row holding `99`, both before and after. From outside, a transaction that rolled back is indistinguishable from a transaction that never ran. The inserted row with `n` of `40` was never visible here for an instant, and neither was the update to `7`.

Note which lock the poll waited for. `RowExclusiveLock` is a table-level lock that any writing statement takes, and it does not block readers - that is why this session could read the row throughout. The locks that do block are the subject of [[locking]].

## A rolled back transaction still wrote to disk

From outside, a rollback leaves no trace. From the file on disk, it leaves quite a lot, and this is the part people are surprised by.

Start from a clean, vacuumed table and measure it.

```console runnable
$ psql -q -c "vacuum tn_t" && psql -tA -F '|' -c "select n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'tn_t'"
1|0
$ psql -q -tA -c "select pg_relation_size('tn_t') / 8192 as pages"
1
```

One live row, no dead rows, one page. Now insert a thousand rows and roll the whole thing back.

```console runnable
$ psql -q -c "BEGIN; insert into tn_t select g, g from generate_series(100, 1099) g; ROLLBACK" && psql -tA -F '|' -c "select count(*) from tn_t"
1
$ psql -q -tA -c "select pg_relation_size('tn_t') / 8192 as pages"
5
$ psql -tA -F '|' -c "select n_live_tup, n_dead_tup from pg_stat_user_tables where relname = 'tn_t'"
1|1000
```

The table still holds one row, and it is now five pages instead of one, with a thousand rows the statistics call dead. The rollback did not erase anything. It recorded that one transaction id had aborted, and every row stamped with that id became invisible to everyone from then on.

That is why `ROLLBACK` is fast regardless of how much the transaction wrote - it is a single entry in the commit log, not an undo of a thousand inserts. The price is paid afterwards instead: those thousand rows occupy pages until a vacuum reclaims the space, and the pages were written and flushed on the way in whether or not anybody ever reads them. A job that loads a million rows and rolls back has done the full cost of the load. How that reclaim works is the subject of [[mvcc-and-vacuum]].

## COMMIT with nothing open, and BEGIN inside BEGIN

Both mistakes are easy to make from a script that is not sure what state the session is in, and the server treats both as warnings rather than errors.

```console runnable
$ psql -c "COMMIT" 2>&1
WARNING:  there is no transaction in progress
COMMIT
$ psql -c "ROLLBACK" 2>&1
WARNING:  there is no transaction in progress
ROLLBACK
```

The warning says nothing happened, and then the command tag says `COMMIT` anyway. A client that only reads the tag cannot tell the difference between a commit that committed and a commit that had nothing to commit.

The other direction is worse, because it looks like it worked.

```console runnable
$ psql -q -tA -c "BEGIN; BEGIN; select 1; COMMIT" 2>&1
WARNING:  there is already a transaction in progress
1
```

The second `BEGIN` did nothing at all. There is no nesting here: a transaction inside a transaction is just the same transaction. The consequence is that the matching `COMMIT` for the inner `BEGIN` commits the outer one too, so a function that opens and closes its own transaction around some work will, when called from inside somebody else's transaction, commit their work early. The tool for genuinely nesting part of a transaction is a savepoint, which gets a lesson of its own two along from this one.

Postgres warns rather than errors because the standard behaviour would break too many scripts. Not every engine makes that choice, as the last section shows.

## One transaction, three clocks

A transaction has a start time, and several of the time functions report it rather than the current time. This matters whenever you stamp rows with a timestamp, because two rows inserted by one transaction will carry the same stamp even if the inserts were minutes apart.

```console runnable
$ psql -q -tA -F '|' -c "select now() = transaction_timestamp(), now() = statement_timestamp(), current_timestamp = now()"
t|t|t
```

In a single statement all three agree, which is why the distinction is invisible until you write a long transaction. Inside one, they separate. Record the three at one point and compare them at a later one.

```console runnable
$ psql -q -tA -F '|' -c "BEGIN" -c "create temp table tn_ts as select transaction_timestamp() t, statement_timestamp() s, clock_timestamp() c" -c "select transaction_timestamp() = (select t from tn_ts), statement_timestamp() = (select s from tn_ts), clock_timestamp() = (select c from tn_ts) from tn_ts" -c "COMMIT"
t|f|f
```

`transaction_timestamp()` still matches, because it is frozen for the life of the transaction and `now()` is a synonym for it. `statement_timestamp()` has moved on, because a new statement started. `clock_timestamp()` has moved on too, and would differ again within one statement, because it reads the system clock each time it is called.

There is one more subtlety in where a statement begins, and it is a protocol detail rather than a SQL one.

```console runnable
$ psql -q -tA -F '|' -c "BEGIN; create temp table tn_ts2 as select statement_timestamp() s; select statement_timestamp() = (select s from tn_ts2) from tn_ts2; COMMIT"
t
```

Here the four commands were sent as one string in one `-c`, so the server received one message containing several statements, and `statement_timestamp()` is per message. Split across separate `-c` options it advanced; joined into one string it did not. If you need a value that always moves, the only one is `clock_timestamp()`.

## Other engines

MySQL opens a transaction per statement too, and advertises it with a setting rather than hiding it.

```console runnable
$ mysql learner -N -B -e "select @@autocommit, @@transaction_isolation"
1	REPEATABLE-READ
```

`autocommit` is on, which is MySQL's name for the behaviour Postgres has with no name. The default isolation level differs from the Postgres default, which is a real portability difference and the subject of [[isolation-levels]]. `START TRANSACTION` suspends autocommit for the group, and `ROLLBACK` behaves as you would expect on an InnoDB table.

```console runnable
$ mysql learner -N -B -e "create table tn_m (id int primary key, n int) engine=innodb; insert into tn_m values (1, 1); start transaction; update tn_m set n = 2 where id = 1; select n from tn_m where id = 1; rollback; select n from tn_m where id = 1"
2
1
```

The same two lines Postgres produced: the transaction reads its own write, and the rollback discards it. Turning the setting off makes every statement part of a transaction that you must end yourself.

```console runnable
$ mysql learner -N -B -e "set autocommit = 0; insert into tn_m values (2, 2); select count(*) from tn_m; rollback; select count(*) from tn_m"
2
1
```

No `START TRANSACTION` was written there. With autocommit off, the insert opened one by itself and the rollback threw it away. Code that connects with autocommit off and never commits leaves a transaction open on every connection in the pool, which is the shape of a very common production incident.

MySQL does not warn about a commit with nothing to commit.

```console runnable
$ mysql learner -N -B -e "commit; select 'no complaint' as outcome" 2>&1
no complaint
```

And the rollback only works if the storage engine supports one. MyISAM does not, and does not refuse the statement either.

```console runnable
$ mysql learner -e "create table tn_old (id int) engine=myisam; start transaction; insert into tn_old values (1); rollback; select count(*) from tn_old" 2>&1
count(*)
1
```

A `START TRANSACTION`, an insert, a `ROLLBACK` that returned without an error, and the row is still there. The rollback was accepted and ignored, because the engine holding the table has no mechanism to undo anything. Mixing a transactional and a non-transactional table in one transaction gives you a rollback that half works, with no error to tell you which half.

SQLite is transactional throughout, with the same three keywords.

```console runnable
$ cd /home/learner/lab && sqlite3 tn.db "create table t (id int primary key, n int); insert into t values (1, 1); begin; update t set n = 2 where id = 1; select n from t; rollback; select n from t"
2
1
```

Where it differs is in refusing what Postgres warns about. Both of the mistakes from the previous section are hard errors here.

```console runnable
$ cd /home/learner/lab && sqlite3 tn.db "commit" 2>&1
Error: stepping, cannot commit - no transaction is active
$ cd /home/learner/lab && sqlite3 tn.db "begin; begin;" 2>&1
Error: stepping, cannot start a transaction within a transaction
```

Three engines, three answers to the same two questions: Postgres warns and carries on, MySQL says nothing at all, SQLite stops. Code that relies on any one of those behaviours does not move.

The mechanism underneath is different as well. SQLite has one writer at a time and rolls back by restoring the original pages from a side file, and in the default journal mode you can watch that file appear and disappear.

```console runnable
$ cd /home/learner/lab && sqlite3 tn.db "pragma journal_mode; begin; insert into t values (2, 2); rollback; select count(*) from t"
delete
1
```

`delete` is the default journal mode, meaning the rollback journal is deleted at the end of each transaction. Postgres never writes the old version anywhere - it writes a new row version and lets the commit log decide which versions are visible, which is why its rollback is cheap and its cleanup is not. Both reach the same promise by opposite routes.

Clean up.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tn_x" -c "DROP TABLE IF EXISTS tn_t" && mysql learner -N -B -e "drop table if exists tn_m; drop table if exists tn_old" && rm -f /home/learner/lab/tn.db && echo tidy
tidy
```

```quiz
id: tn-two-ids
question: "Two inserts sent as two separate commands on one connection recorded two different transaction ids. What does that tell you?"
options:
  - text: Each statement ran in a transaction of its own, which was committed before the next began
    correct: true
  - text: The connection was dropped and reopened between them
    correct: false
  - text: The server assigns a new id for every row it writes
    correct: false
  - text: Transaction ids are random and two calls rarely agree
    correct: false
explain: "A statement that arrives with no transaction open gets one opened around it and closed after it. Two statements, two transactions, two ids. Wrapping the same two inserts in BEGIN and COMMIT collapsed them to one id, which is the only thing that changed."
```

```quiz
id: tn-if-assigned
question: "Why does the lesson ask with pg_current_xact_id_if_assigned() rather than pg_current_xact_id()?"
options:
  - text: The plain function assigns an id if there is not one yet, so asking the question changes the answer
    correct: true
  - text: The plain function is only available to superusers
    correct: false
  - text: The plain function returns the id of the previous transaction
    correct: false
  - text: The plain function cannot be called inside an explicit transaction
    correct: false
explain: "Transaction ids are a finite resource that a read-only transaction never needs. The plain function allocates one in order to return it, so a monitoring query built on it makes every session it touches consume one. The _if_assigned variant returns null instead."
```

```quiz
id: tn-synonyms
question: "Which three statements all end a transaction by discarding its work?"
options:
  - text: ROLLBACK, ABORT, and closing the connection with the transaction still open
    correct: true
  - text: ROLLBACK, END, and ABORT
    correct: false
  - text: ROLLBACK, COMMIT with a warning, and TRUNCATE
    correct: false
  - text: ROLLBACK, ABORT, and a second BEGIN
    correct: false
explain: "END is a synonym for COMMIT, not for ROLLBACK. A dropped connection is the third way to discard, and it is the important one: the default outcome of anything going wrong is that the work does not land."
```

```quiz
id: tn-inner-begin
question: "A script sends BEGIN, then BEGIN again, then COMMIT. What has happened when the COMMIT returns?"
options:
  - text: One transaction was opened and then committed, and the second BEGIN only produced a warning
    correct: true
  - text: Two transactions were opened and the inner one was committed
    correct: false
  - text: The second BEGIN raised an error and the session is in the aborted state
    correct: false
  - text: The COMMIT closed the inner transaction and the outer one is still open
    correct: false
explain: "There is no nesting. The second BEGIN warns that a transaction is already in progress and does nothing, so the single COMMIT ends the only transaction there was. A function that wraps its own work in BEGIN and COMMIT will therefore commit its caller's work when called from inside a transaction."
```

```quiz
id: tn-during
question: "A background session has updated a row to 99 inside an open transaction. Another session reads the row and sees 1. Why?"
options:
  - text: Uncommitted changes are visible only to the transaction that made them
    correct: true
  - text: The reader was blocked and returned the value it had cached earlier
    correct: false
  - text: The update has not reached the table yet and is still in memory on the writer
    correct: false
  - text: The reader is in a transaction that started before the writer connected
    correct: false
explain: "The new row version is already in the table and already on disk. What makes it invisible is that the transaction that wrote it has not committed, so every other snapshot skips it. Nothing was cached and nobody was blocked - the read returned immediately with the old value."
```

```quiz
id: tn-rollback-size
question: "A transaction inserts a million rows and rolls back. Why does the ROLLBACK return almost instantly?"
options:
  - text: It only records that the transaction id aborted, which makes every row stamped with it invisible
    correct: true
  - text: The rows were held in a buffer and never written to the table
    correct: false
  - text: It deletes the rows in one pass using the transaction id as an index
    correct: false
  - text: The server replays the write-ahead log backwards to the start of the transaction
    correct: false
explain: "The rows were written to pages and the pages were written to disk. The rollback is one entry in the commit log saying that transaction aborted, which is why its cost does not depend on how much was written. The space is reclaimed later by vacuum."
```

```quiz
id: tn-pages
question: "After rolling back an insert of a thousand rows, the table reported one live row, a thousand dead rows and five pages where it had one. What should you conclude?"
options:
  - text: The work was done and then discarded, and the space it took is still allocated until a vacuum reclaims it
    correct: true
  - text: The rollback failed and the rows are still there
    correct: false
  - text: The statistics are stale and will correct themselves on the next read
    correct: false
  - text: The table needs a REINDEX to release the pages
    correct: false
explain: "A select returns one row, so the rollback worked. The file grew because the rows were really written before they were discarded, which is the honest price of a load that fails near the end: you pay the whole write and keep none of it."
```

```quiz
id: tn-now
question: "A transaction inserts two rows ten seconds apart, stamping each with now(). What do the two stamps show?"
options:
  - text: The same time, because now() returns the transaction start time
    correct: true
  - text: Times ten seconds apart, because now() reads the system clock
    correct: false
  - text: The same time, because the rows are written at commit
    correct: false
  - text: Times ten seconds apart, because each statement gets a new timestamp
    correct: false
explain: "now() is a synonym for transaction_timestamp() and is frozen for the life of the transaction. statement_timestamp() would have moved between the two statements, and clock_timestamp() moves on every call. The rows are not written at commit - they are written as the inserts run."
```

```quiz
id: tn-myisam
question: "A MySQL transaction inserts into a MyISAM table and rolls back. What happens?"
options:
  - text: The ROLLBACK returns without an error and the row is still there
    correct: true
  - text: The ROLLBACK raises an error naming the engine
    correct: false
  - text: The row is removed, because rollback is handled above the storage engine
    correct: false
  - text: The START TRANSACTION is refused on a non-transactional table
    correct: false
explain: "Nothing in the sequence fails. The engine has no undo mechanism, so the rollback is accepted and ignored. A transaction touching both an InnoDB and a MyISAM table rolls back half of itself with no error to say which half."
```

```mistakes
- mistake: Believing that statements only run in a transaction when you write BEGIN.
  fix: Every statement runs in one. BEGIN widens the boundary from a single statement to a group; it does not switch anything on. The lesson proved it by recording the transaction id each insert ran under.
- mistake: Calling pg_current_xact_id() in a monitoring query or a trigger that runs on reads.
  fix: Use pg_current_xact_id_if_assigned(), which returns null instead of allocating an id. The plain function makes a read-only transaction consume a transaction id purely to answer the question.
- mistake: Treating a nested BEGIN as a nested transaction.
  fix: The inner BEGIN warns and does nothing, and the first COMMIT ends the whole thing. Use a savepoint when you want to undo part of a transaction, and never let a helper function open a transaction it did not start.
- mistake: Reading the command tag to decide whether a COMMIT committed anything.
  fix: A COMMIT with no transaction open still returns the tag COMMIT, after a warning on a separate channel that many clients discard. Track the transaction state in your own code, or ask the server with a query.
- mistake: Assuming a rollback is free because nothing is left behind.
  fix: Nothing is left visible. The rows were written, the pages were extended and flushed, and the dead rows stay until a vacuum reclaims them. A load that fails at the end costs as much as one that succeeds.
- mistake: Leaving a transaction open across a user interaction or a slow external call.
  fix: Everything it has written stays invisible and everything it locked stays locked for the whole time, and its xact_start keeps climbing in pg_stat_activity. Open the transaction immediately before the writes and close it immediately after.
- mistake: Stamping rows with now() inside a long transaction and expecting the real time.
  fix: now() and transaction_timestamp() are frozen at the start of the transaction. Use clock_timestamp() when you want the time the statement actually ran, and remember it is not stable within a single statement either.
- mistake: Porting code that relies on Postgres warning about a stray COMMIT.
  fix: MySQL accepts it silently and SQLite raises an error. The same stray COMMIT is a warning, a no-op and a failure depending on the engine, so do not let the engine be the thing that tells you your state machine is wrong.
- mistake: Assuming a MySQL rollback undoes everything the transaction did.
  fix: It undoes what the transactional engines did. A MyISAM or MEMORY table in the same transaction keeps its changes and the rollback says nothing about it. Check the engine of every table a transaction writes.
- mistake: Connecting with autocommit off and relying on the driver to commit for you.
  fix: With autocommit off, the first statement opens a transaction that stays open until you end it. A pooled connection returned in that state holds locks and a snapshot for the next borrower. Commit or roll back explicitly before releasing a connection.
```

## Practice

```task
id: xt-a-boundary-you-can-see
title: Three ids, then one
goal: |
  Work in `/home/learner/lab/tn-lab/one`. The table `xt_a (n int, x xid8)` is empty.

  Insert three rows, each recording the transaction id it ran under, as three separate commands with no explicit transaction. Record how many rows there are and how many distinct ids.

  Then empty the table and insert the same three rows inside one explicit transaction, and record the same two numbers again.

  Then, inside a transaction that only reads, record whether a transaction id has been assigned at all - the answer is a single `t` or `f`, and you want the function that does not allocate one in order to answer.

  Finally open a transaction, insert a fourth row, and end the session without committing. Record how many rows the table holds afterwards.

  Write four files, one line each:

  - `separate.txt`: the count and the distinct id count, separated by a pipe, for the three unwrapped inserts.
  - `grouped.txt`: the same two numbers for the three wrapped inserts.
  - `noid.txt`: `t` or `f`, whether the read-only transaction had no id assigned.
  - `lost.txt`: the row count after the uncommitted insert.
folder: /home/learner/lab/tn-lab/one
setup: |
  mkdir -p /home/learner/lab/tn-lab/one
  rm -f /home/learner/lab/tn-lab/one/*.txt
  psql -q -c "DROP TABLE IF EXISTS xt_a" -c "create table xt_a (n int, x xid8)" 2>/dev/null
hints:
  - 'Three separate -c options on one psql command are three separate commands on one connection, which is exactly the unwrapped case.'
  - 'pg_current_xact_id_if_assigned() returns null when no id has been assigned, so compare it with is null.'
  - 'Sending BEGIN and an insert and then letting psql exit leaves the transaction unfinished, and the server rolls it back.'
checks:
  - name: Three unwrapped inserts, three ids
    run: cd /home/learner/lab/tn-lab/one && test -s separate.txt && cat separate.txt
    expect: |
      3|3
  - name: Three wrapped inserts, one id
    run: cd /home/learner/lab/tn-lab/one && test -s grouped.txt && cat grouped.txt
    expect: |
      3|1
  - name: A read assigns no id
    run: cd /home/learner/lab/tn-lab/one && test -s noid.txt && cat noid.txt
    expect: |
      t
  - name: The uncommitted row did not survive
    run: cd /home/learner/lab/tn-lab/one && test -s lost.txt && cat lost.txt
    expect: |
      3
solution: |
  cd /home/learner/lab/tn-lab/one
  psql -q -c "insert into xt_a values (1, pg_current_xact_id())" -c "insert into xt_a values (2, pg_current_xact_id())" -c "insert into xt_a values (3, pg_current_xact_id())"
  psql -q -tA -F '|' -c "select count(*), count(distinct x) from xt_a" > separate.txt
  psql -q -c "truncate xt_a" -c "BEGIN; insert into xt_a values (1, pg_current_xact_id()); insert into xt_a values (2, pg_current_xact_id()); insert into xt_a values (3, pg_current_xact_id()); COMMIT"
  psql -q -tA -F '|' -c "select count(*), count(distinct x) from xt_a" > grouped.txt
  psql -q -tA -c "BEGIN; select count(*) from xt_a; select pg_current_xact_id_if_assigned() is null as no_id; COMMIT" | tail -1 > noid.txt
  psql -q -c "BEGIN" -c "insert into xt_a values (4, pg_current_xact_id())"
  psql -q -tA -c "select count(*) from xt_a" > lost.txt
  cat separate.txt grouped.txt noid.txt lost.txt
```

```task
id: xt-what-the-other-session-sees
title: One row, read from outside while it changes
goal: |
  Work in `/home/learner/lab/tn-lab/two`. The table `xt_b (id int PRIMARY KEY, n int)` holds one row
  with `id` of 1 and `n` of 1.

  Put a transaction in the background that updates `n` to 50, sleeps for four seconds and then commits.
  Wait for it to have taken its write lock rather than sleeping a fixed amount of time, then, while it
  is still open, read the row from this session and record what you see. Record as well how many other
  client backends have a transaction open at that moment.

  Wait for the background transaction to finish and read the row again.

  Then do the same shape a second time: a background transaction that updates `n` to 60, inserts a
  second row, sleeps, and rolls back. Record the row count and the largest `n` while it is open, and
  again after it has gone.

  Write four files:

  - `during.txt`: one line, the value read while the first transaction was open.
  - `open.txt`: one line, how many other client backends had a transaction open then.
  - `after.txt`: one line, the value read after it committed.
  - `rolled.txt`: two lines, the count and largest value during the second transaction and after it.
folder: /home/learner/lab/tn-lab/two
setup: |
  mkdir -p /home/learner/lab/tn-lab/two
  rm -f /home/learner/lab/tn-lab/two/*.txt
  psql -q -c "DROP TABLE IF EXISTS xt_b" -c "create table xt_b (id int primary key, n int)" -c "insert into xt_b values (1, 1)" 2>/dev/null
hints:
  - 'An update takes a RowExclusiveLock on the table, so poll pg_locks for that mode until the count is 1.'
  - 'xact_start in pg_stat_activity is non-null exactly while a transaction is open, and pg_backend_pid() excludes your own session.'
  - 'wait with no arguments waits for the background job to finish, which is when the COMMIT or ROLLBACK has run.'
checks:
  - name: The old value, while the new one was uncommitted
    run: cd /home/learner/lab/tn-lab/two && test -s during.txt && cat during.txt
    expect: |
      1
  - name: One other session had a transaction open
    run: cd /home/learner/lab/tn-lab/two && test -s open.txt && cat open.txt
    expect: |
      1
  - name: The new value, after the commit
    run: cd /home/learner/lab/tn-lab/two && test -s after.txt && cat after.txt
    expect: |
      50
  - name: The rolled back transaction changed nothing, before or after
    run: cd /home/learner/lab/tn-lab/two && test -s rolled.txt && cat rolled.txt
    expect: |
      1|50
      1|50
solution: |
  cd /home/learner/lab/tn-lab/two
  (printf "BEGIN;\nupdate xt_b set n = 50 where id = 1;\nselect pg_sleep(4);\nCOMMIT;\n" | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xt_b'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done
  psql -q -tAc "select n from xt_b where id = 1" > during.txt
  psql -q -tAc "select count(*) from pg_stat_activity where xact_start is not null and pid <> pg_backend_pid() and backend_type = 'client backend'" > open.txt
  wait
  psql -q -tAc "select n from xt_b where id = 1" > after.txt
  (printf "BEGIN;\nupdate xt_b set n = 60 where id = 1;\ninsert into xt_b values (2, 2);\nselect pg_sleep(4);\nROLLBACK;\n" | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xt_b'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done
  psql -q -tA -F '|' -c "select count(*), max(n) from xt_b" > rolled.txt
  wait
  psql -q -tA -F '|' -c "select count(*), max(n) from xt_b" >> rolled.txt
  cat during.txt open.txt after.txt rolled.txt
```

```task
id: xt-the-cost-of-a-rollback
title: What the discarded rows left behind
goal: |
  Work in `/home/learner/lab/tn-lab/three`. The table `xt_c (id int PRIMARY KEY, n int)` holds one row
  and has just been vacuumed.

  Record the table's size in pages and its dead row count. A page is 8192 bytes, so divide
  `pg_relation_size` by that, and take the dead count from `pg_stat_user_tables`.

  Then insert two thousand rows inside a transaction and roll it back, and record the same two numbers
  again, plus the number of rows the table now holds.

  Finally collect the two warnings the server gives for the two state mistakes: a `COMMIT` sent with no
  transaction open, and a `BEGIN` sent when one is already open. One line each, in that order.

  Write four files:

  - `before.txt`: one line, pages and dead rows separated by a pipe, before the rollback.
  - `after.txt`: one line, the same two numbers after it.
  - `rows.txt`: one line, how many rows the table holds.
  - `warn.txt`: two lines, the stray COMMIT warning and then the nested BEGIN warning.
folder: /home/learner/lab/tn-lab/three
setup: |
  mkdir -p /home/learner/lab/tn-lab/three
  rm -f /home/learner/lab/tn-lab/three/*.txt
  psql -q -c "DROP TABLE IF EXISTS xt_c" -c "create table xt_c (id int primary key, n int)" -c "insert into xt_c values (1, 1)" -c "vacuum xt_c" 2>/dev/null
hints:
  - 'generate_series(100, 2099) is two thousand values, and select g, g from it fills both columns.'
  - 'The warnings go to stderr, so redirect with 2>&1 before taking the first line.'
  - 'n_dead_tup lives in pg_stat_user_tables, keyed by relname.'
checks:
  - name: One page and nothing dead to begin with
    run: cd /home/learner/lab/tn-lab/three && test -s before.txt && cat before.txt
    expect: |
      1|0
  - name: Nine pages and two thousand dead rows after
    run: cd /home/learner/lab/tn-lab/three && test -s after.txt && cat after.txt
    expect: |
      9|2000
  - name: The table still holds one row
    run: cd /home/learner/lab/tn-lab/three && test -s rows.txt && cat rows.txt
    expect: |
      1
  - name: Both warnings, in order
    run: cd /home/learner/lab/tn-lab/three && test -s warn.txt && cat warn.txt
    expect: |
      WARNING:  there is no transaction in progress
      WARNING:  there is already a transaction in progress
solution: |
  cd /home/learner/lab/tn-lab/three
  psql -q -tA -F '|' -c "select pg_relation_size('xt_c') / 8192, n_dead_tup from pg_stat_user_tables where relname = 'xt_c'" > before.txt
  psql -q -c "BEGIN; insert into xt_c select g, g from generate_series(100, 2099) g; ROLLBACK"
  psql -q -tA -F '|' -c "select pg_relation_size('xt_c') / 8192, n_dead_tup from pg_stat_user_tables where relname = 'xt_c'" > after.txt
  psql -q -tAc "select count(*) from xt_c" > rows.txt
  psql -c "COMMIT" 2>&1 | head -1 > warn.txt
  psql -q -tA -c "BEGIN; BEGIN; select 1; COMMIT" 2>&1 | head -1 >> warn.txt
  cat before.txt after.txt rows.txt warn.txt
```
