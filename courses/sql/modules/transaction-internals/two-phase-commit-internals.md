---
id: two-phase-commit-internals
title: "Two-phase commit from the inside"
objective: "Follow a prepared transaction through the files it leaves on disk, and say what an abandoned one holds."
objectives:
  - "Prepare a transaction and read it out of pg_prepared_xacts with the locks it still holds."
  - "Find its state file in pg_twophase and decode the first four fields by hand."
  - "Name the three records a prepared transaction writes to the write ahead log."
  - "Say what an abandoned prepared transaction holds, and how it is finished."
---

An ordinary `COMMIT` is one decision taken in one server, and the [[durability-and-recovery]] module showed what makes it durable: the commit record reaches the disk and the transaction has happened. Two-phase commit splits that decision in two. `PREPARE TRANSACTION` makes everything durable except the decision itself, so that the transaction can no longer fail for any reason the server controls, and then goes away and leaves it there. Later, somebody says `COMMIT PREPARED` or `ROLLBACK PREPARED` and the decision is taken. In between, the transaction exists with no session attached to it: it holds its locks, it holds its transaction id, it has rows on pages that nobody can see, and it survives a restart and a crash.

That gap is the point of the feature. A transaction manager outside the database can prepare the same work in two servers, see that both of them said yes, and only then commit both, which is how a distributed transaction is made atomic. It is also the thing that makes a prepared transaction a well known operational hazard: one left behind by a crashed application server holds everything it held at the moment it prepared, and nothing in the database will ever clean it up.

Everything here is readable. The lab is a cluster of our own, and the first thing to notice is that the feature is off.

```console runnable
$ cd /home/learner/lab && rm -rf tp && mkdir -p tp && cd /home/learner/lab/tp && W=/home/learner/lab/tp && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5554" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5; do pg_isready -h $W -p 5554 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5554 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('max_prepared_transactions') as max_prepared_transactions"
5554|0
```

Zero is the default, and the refusal is explicit.

```console runnable
$ $Q -tA -c "begin" -c "create table t (id int primary key, note text)" -c "prepare transaction 'p1'" 2>&1 | tail -2
ERROR:  prepared transactions are disabled
HINT:  Set "max_prepared_transactions" to a nonzero value.
```

A table of two rows, which is the work the rest of the lesson prepares and commits.

```console runnable
$ $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t values (1, 'one'), (2, 'two')" && $Q -tAc "select count(*) as the_rows from t"
2
```

The setting is sized at startup like the lock table of the previous lesson, because a prepared transaction occupies a slot in shared memory, so turning it on is a restart. Two slots is enough for this lesson and small enough to run out of on purpose later.

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null 2>&1 && printf '%s\n' "max_prepared_transactions = 2" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5554 -q && break; sleep 1; done; $Q -q -c "create extension pg_walinspect" && $Q -tAc "select current_setting('max_prepared_transactions') as max_prepared_transactions, (select count(*) from pg_prepared_xacts) as prepared_now, (select count(*) from pg_ls_dir('pg_twophase')) as files_in_pg_twophase"
2|0|0
```

## What PREPARE does

One transaction inserts a row and prepares instead of committing.

```console runnable
$ $Q -tAc "select pg_current_wal_lsn()" > lsn1.txt ; $Q -tA -c "begin" -c "insert into t values (3, 'three')" -c "select pg_current_xact_id() as the_id_it_got" -c "prepare transaction 'orders-7'"
BEGIN
INSERT 0 1
756
PREPARE TRANSACTION
```

The session is free afterwards: the transaction is no longer its transaction, and the next statement it runs starts a new one. The id that transaction got, 756, is now owned by nobody.

The view that reports them has five columns.

```console runnable
$ $Q -tAc "select string_agg(column_name, ' ' order by ordinal_position) as the_columns from information_schema.columns where table_name = 'pg_prepared_xacts'"
transaction gid prepared owner database
```

```console runnable
$ $Q -tAc "select transaction::text as the_id, gid, owner, database, prepared is not null as it_has_a_timestamp from pg_prepared_xacts"
756|orders-7|learner|postgres|t
```

The gid is the name the client chose, which is how it will be referred to from now on; the owner and the database are recorded because finishing it has to happen in the right database and by somebody entitled to. There is no pid column, because there is no process.

The commit log has not been told anything.

```console runnable
$ $Q -tAc "select pg_xact_status(transaction::text::xid8) as what_the_commit_log_says, age(transaction) >= 0 as it_has_an_age from pg_prepared_xacts"
in progress|t
```

`in progress` is the honest answer, as it was for an open transaction in the first lesson of this module: the transaction is neither committed nor aborted, and nothing a reader does can settle it. Which means the row it inserted is invisible, and the session that prepared it is gone without leaving a session behind.

```console runnable
$ $Q -tAc "select (select count(*) from t) as rows_a_reader_sees, (select count(*) from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()) as sessions_other_than_mine"
2|0
```

## It still holds its locks

This is the part that makes an abandoned prepared transaction expensive.

```console runnable
$ $Q -tAc "select locktype, mode, granted, pid is null as no_backend_holds_it, virtualtransaction from pg_locks where pid is null order by locktype, mode"
relation|RowExclusiveLock|t|t|4/2
transactionid|ExclusiveLock|t|t|4/2
```

The same two locks the previous lesson found for a writing transaction, except that `pid` is null for both: no backend holds them. The `virtualtransaction` column reads 4/2 rather than a backend number and a counter, because the entry belongs to a slot in shared memory rather than to a process. A `RowExclusiveLock` on the table conflicts with every form of `ALTER TABLE`, which is the practical consequence, and the `transactionid` lock is what another session waits on when it tries to update the row this transaction wrote.

## The file on disk

A prepared transaction is durable the moment `PREPARE TRANSACTION` returns, but that durability comes from the write ahead log rather than from a file. The directory where the files live is still empty.

```console runnable
$ $Q -tAc "select count(*) as files_before_a_checkpoint from pg_ls_dir('pg_twophase')"
0
```

A checkpoint is what writes it out, because the checkpoint cannot rely on the log records before it any more.

```console runnable
$ $Q -q -c "checkpoint" && ls -1 pgd/pg_twophase && stat -c '%n is %s bytes' pgd/pg_twophase/*
00000000000002F4
pgd/pg_twophase/00000000000002F4 is 228 bytes
```

One file of 228 bytes, and the name is the transaction id in hexadecimal, padded to sixteen digits.

```console runnable
$ $Q -tAc "select transaction::text as the_id, upper(to_hex(transaction::text::bigint)) as the_same_in_hex from pg_prepared_xacts"
756|2F4
```

So this is transaction 756 and nothing else about the name needs decoding. The contents start with a header, and the first sixteen bytes are four 32 bit fields in the machine's byte order, which here is little endian.

```console runnable
$ od -An -tx1 -N 16 pgd/pg_twophase/*
 34 45 f9 57 e4 00 00 00 f4 02 00 00 05 00 00 00
```

Reading each group of four back to front: `57F94534` is the magic number that says this is a two-phase state file, `000000E4` is the total length, `000002F4` is the transaction id again, and `00000005` is the oid of the database. The server can read those four numbers out of a file without consulting a catalogue, which is what it needs during recovery.

```console runnable
$ $Q -tAc "select x'57F94534'::int as the_magic_number, x'000000E4'::int as the_total_length, x'000002F4'::int as the_transaction_id, x'00000005'::int as the_database"
1475953972|228|756|5
```

The gid is in there too, as a plain string.

```console runnable
$ strings pgd/pg_twophase/* | grep -m 1 orders
orders-7
```

## What it writes to the log

The durable fact is a log record, and with the [[the-supplied-modules]] module's `pg_walinspect` we can name it.

```console runnable
$ $Q -tAc "select resource_manager, record_type, record_length from pg_get_wal_records_info('$(cat lsn1.txt)', pg_current_wal_lsn()) where resource_manager = 'Transaction' order by start_lsn"
Transaction|PREPARE|250
```

One `PREPARE` record of 250 bytes, which carries the same header the file carries plus the lists of relations and invalidation messages the commit will need. That record is flushed before `PREPARE TRANSACTION` returns, which is the whole promise: after that point the transaction can be found again after any crash, and the only thing that can change is whether it commits.

## What it blocks

A prepared transaction holds its relation lock, so a schema change on that table waits for it.

```console runnable
$ $Q -tA -c "begin" -c "set lock_timeout = '300ms'" -c "alter table t add column extra int" -c "rollback" 2>&1 | tail -3
SET
ERROR:  canceling statement due to lock timeout
ROLLBACK
```

Three hundred milliseconds of waiting and then the cancellation, for a table that nothing is using, because the thing holding the lock is a transaction with no session. It also holds its transaction id, which pins the horizons the [[mvcc-and-vacuum]] module's vacuum needs to advance, and that is the failure mode worth remembering: a prepared transaction forgotten on a Friday is a table that cannot be altered, rows that cannot be vacuumed, and a wraparound counter that stops moving.

## Who may finish it

Not everybody.

```console runnable
$ $Q -q -c "create role other login password 'labpass'" && PGPASSWORD=labpass psql -w -X -h 127.0.0.1 -p 5554 -d postgres -U other -tAc "commit prepared 'orders-7'" 2>&1 | tail -2
ERROR:  permission denied to finish prepared transaction
HINT:  Must be superuser or the user that prepared the transaction.
```

The owner recorded in the view, or a superuser. That is deliberate: finishing somebody else's prepared transaction means deciding the outcome of work you did not do.

## The errors around it

The gid has to be unique while the transaction exists.

```console runnable
$ $Q -tA -c "begin" -c "insert into t values (4, 'four')" -c "prepare transaction 'orders-7'" 2>&1 | tail -1
ERROR:  transaction identifier "orders-7" is already in use
```

Some transactions cannot be prepared at all, because preparing means handing the work to a process that does not exist yet and some things belong to a session.

```console runnable
$ $Q -tA -c "begin" -c "create temp table tmp (id int)" -c "prepare transaction 'temp-one'" 2>&1 | tail -1
ERROR:  cannot PREPARE a transaction that has operated on temporary objects
```

The gid has a length limit, which is 200 bytes of storage and so 199 characters.

```console runnable
$ G=$(python3 -c "print('x' * 201)") ; $Q -tA -c "begin" -c "insert into t values (5, 'five')" -c "prepare transaction '$G'" 2>&1 | tail -1 | sed -E 's/"x+"/"a gid of 201 characters"/'
ERROR:  transaction identifier "a gid of 201 characters" is too long
```

```console runnable
$ G=$(python3 -c "print('x' * 199)") ; $Q -tA -c "begin" -c "insert into t values (5, 'five')" -c "prepare transaction '$G'" 2>&1 | tail -1 ; $Q -tAc "select max(length(gid)) as the_longest_gid_that_worked from pg_prepared_xacts" ; $Q -q -c "rollback prepared '$G'" && echo "rolled back, and the other one is still there"
PREPARE TRANSACTION
199
rolled back, and the other one is still there
```

And the slots are finite, exactly like the lock table.

```console runnable
$ $Q -tA -c "begin" -c "insert into t values (6, 'six')" -c "prepare transaction 'second'" -c "begin" -c "insert into t values (7, 'seven')" -c "prepare transaction 'third'" 2>&1 | tail -2
ERROR:  maximum number of prepared transactions reached
HINT:  Increase "max_prepared_transactions" (currently 2).
```

`max_prepared_transactions` is a hard limit, unlike the lock table's sizing hint: there are that many slots in shared memory and no more. Two prepared transactions now, and one file, because the second one was prepared after the checkpoint.

```console runnable
$ $Q -tAc "select count(*) as prepared_now, (select count(*) from pg_ls_dir('pg_twophase')) as files_now from pg_prepared_xacts"
2|1
```

## It survives a restart

A clean shutdown writes the state of both of them out.

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null 2>&1 ; pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 ; for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5554 -q && break; sleep 1; done; $Q -tAc "select gid, transaction::text as the_id from pg_prepared_xacts order by gid" ; ls -1 pgd/pg_twophase
orders-7|756
second|763
00000000000002F4
00000000000002FB
```

Both are still there, with a file each, and the ids they had. A restart of a database is not an event a prepared transaction notices, which is exactly what a transaction manager needs: it can come back after a maintenance window and finish what it started.

## It survives a crash

The harder case is the one the [[durability-and-recovery]] module's recovery handles.

```console runnable
$ $Q -q -c "checkpoint" && pg_ctl -D pgd -m immediate stop > /dev/null 2>&1 ; pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 ; for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5554 -q && break; sleep 1; done; grep -m 1 -o "database system was interrupted; last known up at .*" lab.log | sed -E "s/at [0-9].*/at a time this reading masks/" ; grep -o "recovering prepared transaction [0-9]* from shared memory" lab.log | sed -E "s/[0-9]+/N/g" | head -2
database system was interrupted; last known up at a time this reading masks
recovering prepared transaction N from shared memory
recovering prepared transaction N from shared memory
```

The server was interrupted, replayed its log, and found both prepared transactions as it went. Nothing was lost and nothing was decided for them.

```console runnable
$ $Q -tAc "select gid, transaction::text as the_id from pg_prepared_xacts order by gid" ; $Q -tAc "select count(*) as locks_with_no_backend from pg_locks where pid is null"
orders-7|756
second|763
4
```

Four locks held by two transactions that no process owns, after a crash that killed every process in the cluster. That is the strongest statement this lesson can make about what prepared means.

## Finishing them

`COMMIT PREPARED` is one more log record.

```console runnable
$ $Q -tAc "select pg_current_wal_lsn()" > lsn2.txt ; $Q -q -c "commit prepared 'orders-7'" && $Q -tAc "select resource_manager, record_type, record_length from pg_get_wal_records_info('$(cat lsn2.txt)', pg_current_wal_lsn()) where resource_manager = 'Transaction' order by start_lsn"
Transaction|COMMIT_PREPARED|42
```

Forty two bytes, and the transaction is committed: the commit log gets its two bits, the row becomes visible, the locks are released, and the file is removed.

```console runnable
$ $Q -tAc "select (select count(*) from t) as the_rows, (select count(*) from pg_prepared_xacts) as prepared_now, (select count(*) from pg_ls_dir('pg_twophase')) as files_now"
3|1|1
```

`ROLLBACK PREPARED` is the other half, and it leaves the rows it wrote behind as dead rows exactly as any aborted transaction does.

```console runnable
$ $Q -q -c "rollback prepared 'second'" && $Q -tAc "select (select count(*) from t) as the_rows, (select count(*) from pg_prepared_xacts) as prepared_now, (select count(*) from pg_ls_dir('pg_twophase')) as files_now, (select count(*) from pg_locks where pid is null) as locks_with_no_backend"
3|0|0|0
```

Nothing prepared, no files, no locks held by nobody, and three rows: the two we started with and the one `orders-7` committed.

## Prepared transactions and logical decoding

A detail worth knowing if you build on this: a logical replication slot can be told to decode prepared transactions, so that a subscriber sees the prepare and the commit separately rather than a single transaction at commit time. The [[logical-decoding]] module's slot function has an argument for it.

```console runnable
$ $Q -tAc "select proname, pg_get_function_arguments(oid) as arguments from pg_proc where proname = 'pg_create_logical_replication_slot'"
pg_create_logical_replication_slot|slot_name name, plugin name, temporary boolean DEFAULT false, twophase boolean DEFAULT false, failover boolean DEFAULT false, OUT slot_name name, OUT lsn pg_lsn
```

With that argument false, which is the default, a prepared transaction is decoded as one ordinary transaction at the moment it commits, and the subscriber never learns that it was prepared at all. With it true, the prepare is decoded as soon as it happens. Seeing that needs a log carrying enough for logical decoding, which is one more restart.

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null 2>&1 && printf '%s\n' "wal_level = logical" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5554 -q && break; sleep 1; done; $Q -tAc "select current_setting('wal_level') as the_log_level, current_setting('max_prepared_transactions') as max_prepared_transactions"
logical|2
```

```console runnable
$ $Q -tAc "select slot_name from pg_create_logical_replication_slot('two_phase_slot', 'test_decoding', false, true)"
two_phase_slot
```

The slot records that it was created that way, in a column of its own.

```console runnable
$ $Q -tAc "select slot_name, plugin, two_phase from pg_replication_slots"
two_phase_slot|test_decoding|t
```

Prepare one more transaction.

```console runnable
$ $Q -tA -c "begin" -c "insert into t values (8, 'eight')" -c "prepare transaction 'orders-9'" | tail -1
PREPARE TRANSACTION
```

The slot already has it, before anybody has decided anything, and it names the gid the client chose.

```console runnable
$ $Q -tAc "select data from pg_logical_slot_peek_changes('two_phase_slot', null, null)"
BEGIN 766
table public.t: INSERT: id[integer]:8 note[text]:'eight'
PREPARE TRANSACTION 'orders-9', txid 766
```

A subscriber reading that stream prepares the same transaction on its own side and waits, which is how the two servers end up agreeing. When the decision is taken here, it arrives there as a record of its own.

```console runnable
$ $Q -q -c "commit prepared 'orders-9'" && $Q -tAc "select data from pg_logical_slot_get_changes('two_phase_slot', null, null)"
BEGIN 766
table public.t: INSERT: id[integer]:8 note[text]:'eight'
PREPARE TRANSACTION 'orders-9', txid 766
COMMIT PREPARED 'orders-9', txid 766
```

That is the feature in one reading: the prepare and the commit are two separate things on the wire, so that a subscriber can be one of the parties in a distributed transaction rather than a copy that finds out afterwards. Dropping the slot leaves the cluster as it was, with nothing prepared and the four rows we have committed.

```console runnable
$ $Q -tAc "select pg_drop_replication_slot('two_phase_slot') is null as the_slot_is_gone, (select count(*) from pg_replication_slots) as slots_left, (select count(*) from pg_prepared_xacts) as prepared_left, (select count(*) from t) as the_rows"
f|0|0|4
```

## MySQL

That engine implements the same thing under the XA names from the standard, and the shape is close enough that the differences are the interesting part.

```console runnable
$ mysql learner -e "create table xt (id int primary key) engine = innodb" && mysql learner -e "xa start 'x1'; insert into xt values (1); xa end 'x1'; xa prepare 'x1'" && echo "prepared, and the session is free again"
prepared, and the session is free again
```

`XA PREPARE` detaches the transaction from the session exactly as ours does, and the row it wrote is invisible to everybody.

```console runnable
$ mysql learner -N -e "select concat('rows a reader sees ', count(*)) from xt" ; mysql learner -N -e "select concat('open transactions ', count(*)) from information_schema.innodb_trx"
rows a reader sees 0
open transactions 1
```

The transaction is still in the engine's own list of open transactions, which is the first difference: there is no separate view for prepared transactions, so a prepared one looks like a very quiet open one. The command that lists them is a statement rather than a table.

```console runnable
$ mysql learner -e "xa recover"
formatID	gtrid_length	bqual_length	data
1	2	0	x1
```

Four columns: the format id and the two lengths come from the XA identifier structure, which is a transaction id, a branch qualifier and a format, rather than the single string this server uses. There is no SQL you can join against here, which is the second difference, and the third is that any session may finish it, since the engine records no owner.

```console runnable
$ mysql learner -e "xa rollback 'x1'" && mysql learner -e "xa recover" ; mysql learner -N -e "select concat('rows at the end ', count(*)) from xt"
rows at the end 0
```

```console runnable
$ mysql learner -e "drop table xt" && mysql learner -N -e "select concat('tables of yours left ', count(*)) from information_schema.tables where table_schema = 'learner'"
tables of yours left 0
```

## SQLite

One file and one writer means there is nothing to prepare and no second party to agree with.

```console runnable
$ stdbuf -oL sqlite3 m1.db "pragma journal_mode = delete" "create table a (id int)" "attach 'm2.db' as two" "create table two.b (id int)" "begin; insert into a values (1); insert into two.b values (1); commit;" "select 'rows in a ' || (select count(*) from a) || ' and in b ' || (select count(*) from two.b)"
delete
rows in a 1 and in b 1
```

What that engine does have is the same problem in miniature: a transaction that writes to two attached databases has to commit both or neither, and it solves that with a master journal, a small file naming the journals of every database in the transaction. The commit is the rename of that file: before it, recovery rolls everything back, and after it, recovery rolls everything forward. It is two-phase commit with the file system as the transaction manager, and no statement exposes it.

```console runnable
$ stdbuf -oL sqlite3 m1.db "prepare transaction 'a'" 2>&1 | head -2 ; stdbuf -oL sqlite3 m1.db "pragma integrity_check" ; ls -1 m1.db m2.db | tr '\n' ' ' ; echo "" ; rm -f m1.db m2.db
Error: in prepare, near "prepare": syntax error
  prepare transaction 'a'
ok
m1.db m2.db 
```

## The three engines

```console runnable
$ $Q -tAc "select e as engine, h as how_a_prepared_transaction_is_held, w as what_finishes_it from (values ('postgres', 'a slot in shared memory, a write ahead log record, and a file in pg_twophase after a checkpoint', 'commit prepared or rollback prepared, by the owner or a superuser'), ('mysql', 'the transaction stays in the engine and is listed by xa recover', 'xa commit or xa rollback, from any session'), ('sqlite', 'there is nothing to prepare, only a master journal while a multi file commit runs', 'the commit itself, which is one file rename')) as s(e, h, w)"
postgres|a slot in shared memory, a write ahead log record, and a file in pg_twophase after a checkpoint|commit prepared or rollback prepared, by the owner or a superuser
mysql|the transaction stays in the engine and is listed by xa recover|xa commit or xa rollback, from any session
sqlite|there is nothing to prepare, only a master journal while a multi file commit runs|the commit itself, which is one file rename
```

## Clearing up

The role we made goes, the cluster stops, the folder goes, and the nine processes of the course cluster are the only thing left running.

```console runnable
$ $Q -q -c "drop role other" && $Q -tAc "select count(*) as roles_of_mine_left from pg_roles where rolname = 'other'"
0
```

```console runnable
$ cd /home/learner/lab/tp && pg_ctl -D pgd -m fast stop > /dev/null 2>&1 ; cd /home/learner/lab && rm -rf tp && ls -1 /home/learner/lab | wc -l && pgrep -c postgres
1
9
[exit 0]
```

```quiz
id: q-tp-what-prepare-does
question: "What does PREPARE TRANSACTION make durable?"
options:
  - text: "Everything except the decision, so that the transaction can no longer fail for any reason the server controls"
    correct: true
    explain: "The work is flushed and the locks are held, but the commit log says in progress and the rows are invisible until somebody decides."
  - text: "Nothing, because it is only a declaration of intent"
    why: "It writes a log record of 250 bytes and flushes it, which is why the transaction survives a crash."
  - text: "The commit, which is why the rows become visible"
    why: "A reader saw two rows rather than three while the prepared transaction sat there."
  - text: "The locks only"
    why: "The locks are part of it, but so are the rows on the pages and the transaction id."
```

```quiz
id: q-tp-no-session
question: "A prepared transaction is sitting there. Which of these is true?"
options:
  - text: "It holds its locks and its transaction id with no process attached to it"
    correct: true
    explain: "Both of its locks reported a null pid, and no row appeared in the activity view."
  - text: "The session that prepared it still owns it until it disconnects"
    why: "The session was free immediately, and the transaction survived the session ending and the server restarting."
  - text: "It appears in the activity view as an idle session"
    why: "The reading counted zero sessions other than the one asking."
  - text: "Its locks are released until it is committed"
    why: "An ALTER TABLE on the table it wrote waited and then timed out."
```

```quiz
id: q-tp-when-the-file-appears
question: "When does a file appear in pg_twophase?"
options:
  - text: "At the next checkpoint, because before that the log record is the durable copy"
    correct: true
    explain: "The directory was empty right after the prepare and held one 228 byte file after a checkpoint."
  - text: "As soon as PREPARE TRANSACTION returns"
    why: "The reading just after the prepare counted zero files."
  - text: "Only when the server is shut down"
    why: "A plain checkpoint was enough, and a shutdown is one of the things that performs one."
  - text: "Never, in this version"
    why: "The file was there, named after the transaction id in hexadecimal."
```

```quiz
id: q-tp-file-name
question: "A file in pg_twophase is called 00000000000002F4. What is that?"
options:
  - text: "The transaction id in hexadecimal, padded to sixteen digits"
    correct: true
    explain: "0x2F4 is 756, which is the id the prepared transaction got and the id the header repeats inside the file."
  - text: "The gid the client chose"
    why: "The gid was orders-7, and it is inside the file as a string rather than in its name."
  - text: "A log sequence number"
    why: "Those are written as two hexadecimal halves separated by a slash."
  - text: "A checkpoint counter"
    why: "Nothing in this directory is named after a checkpoint, and the id in the header matches the name."
```

```quiz
id: q-tp-records
question: "Which records does a prepared transaction that commits write to the log?"
options:
  - text: "A PREPARE record when it prepares and a COMMIT_PREPARED record when it is committed"
    correct: true
    explain: "250 bytes for the first and 42 for the second, both from the Transaction resource manager."
  - text: "One ordinary COMMIT record, at the end"
    why: "Then a crash between the prepare and the commit would lose the prepared transaction entirely."
  - text: "Nothing until the commit, because a prepare is only in shared memory"
    why: "The PREPARE record is flushed before PREPARE TRANSACTION returns, which is what makes it durable."
  - text: "A record for every statement it ran"
    why: "The statements wrote their own heap records as any transaction does. These two are the transaction records."
```

```quiz
id: q-tp-crash
question: "The server is killed while two transactions are prepared. What happens at startup?"
options:
  - text: "Recovery replays the log, finds both of them, and leaves them prepared"
    correct: true
    explain: "The log said it was recovering each prepared transaction, and both were in the view afterwards holding four locks between them."
  - text: "Both are aborted, like every transaction in flight at a crash"
    why: "That is what happens to an ordinary open transaction. A prepared one is the exception, which is the point of preparing it."
  - text: "Both are committed, because the work was already flushed"
    why: "The work was flushed; the decision was not, and nobody but the client may take it."
  - text: "They are lost, and their rows stay on the pages forever"
    why: "They came back by name with their ids, and finishing them released their locks and removed their files."
```

```quiz
id: q-tp-who-finishes
question: "Who may run COMMIT PREPARED for a given prepared transaction?"
options:
  - text: "The role that prepared it, or a superuser"
    correct: true
    explain: "Another login role got permission denied, with a hint naming exactly those two cases."
  - text: "Any role that can connect to the database"
    why: "Finishing somebody else's prepared transaction means deciding the outcome of work you did not do, so it is restricted."
  - text: "Only a superuser"
    why: "The owner recorded in the view may finish their own."
  - text: "Only from the session that prepared it"
    why: "That session is gone, and the whole feature exists so that another one can finish the work."
```

```quiz
id: q-tp-limits
question: "max_prepared_transactions is 2 and two transactions are prepared. What does a third prepare do?"
options:
  - text: "Fails with the maximum number of prepared transactions reached, because the slots are in shared memory and finite"
    correct: true
    explain: "The hint named the setting and its current value, and this is a hard limit rather than the sizing hint the lock table has."
  - text: "Waits until a slot is free"
    why: "There is no queue for a prepare. It is refused immediately."
  - text: "Succeeds, because the limit grows into spare shared memory"
    why: "That is how the lock table behaves. These slots are allocated once and counted."
  - text: "Succeeds and evicts the oldest prepared transaction"
    why: "Nothing in this server ever decides the outcome of a prepared transaction on its own."
```

```quiz
id: q-tp-engines
question: "Where does MySQL keep a prepared transaction?"
options:
  - text: "In the engine, listed by the XA RECOVER statement rather than by a table you can query"
    correct: true
    explain: "It also shows up in the open transaction list, and any session may commit or roll it back because no owner is recorded."
  - text: "In a directory of state files, like this server"
    why: "There is no such directory there, and nothing to decode by hand."
  - text: "It does not have prepared transactions"
    why: "XA START, XA PREPARE and XA RECOVER are the same feature under the names the standard uses."
  - text: "In a catalogue table in the mysql schema"
    why: "The listing is a statement, which is the practical difference: no SQL to join against."
```

## What to remember

`PREPARE TRANSACTION` makes everything durable except the decision: the work is flushed, the locks stay, the commit log still says in progress, and the session is free.

A prepared transaction has no process. Its locks report a null pid, it has no row in the activity view, and `pg_terminate_backend` has nothing to terminate.

It holds a `RowExclusiveLock` on every table it wrote, so `ALTER TABLE` on those tables waits, and it holds its transaction id, so the vacuum horizons stop moving.

The durable copy is a log record of 250 bytes flushed before the statement returns; the file in `pg_twophase` appears only at the next checkpoint.

The file is named after the transaction id in hexadecimal padded to sixteen digits, and its header starts with the magic number `57F94534`, the total length, the transaction id and the database oid.

`COMMIT PREPARED` writes a `COMMIT_PREPARED` record, sets the commit log bits, releases the locks and removes the file; `ROLLBACK PREPARED` does the same with the other outcome.

Both of them may be run only by the role that prepared the transaction or by a superuser, and only in the database it was prepared in.

`max_prepared_transactions` is zero by default, needs a restart, and is a hard limit: the slots are counted, not sized optimistically like the lock table.

A gid is at most 199 characters, must be unique while the transaction exists, and a transaction that has touched a temporary object cannot be prepared at all.

MySQL has the same feature under the XA names, with `XA RECOVER` as a statement rather than a view and no owner recorded; SQLite has no prepare, only a master journal while a commit across attached databases is in flight.

## Practical tasks

```task
id: p-tp-prepare-one-and-read-it
title: "Prepare one, and read it out of the file"
folder: /home/learner/lab/tp-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tp-t1
  cd /home/learner/lab/tp-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt prepared.txt file.txt finish.txt lsn1.txt lsn2.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5555 with autovacuum off and a table of two rows, then write facts.txt with the port and the setting that allows prepared transactions and the rows, the error a prepare gets while that setting is zero, and the setting and the prepared transactions and the files in pg_twophase once the cluster has been restarted with room for two.
  2. Write prepared.txt with a transaction that inserts a row and prepares as orders-7 and the id it got, its row in the view with the owner and the database and whether it has a timestamp, what the commit log says about it and whether it has an age, the rows a reader sees beside the sessions other than yours, and every lock held by no backend.
  3. Write file.txt with the files in pg_twophase before a checkpoint, the file and its size after one, the transaction id with the same number in hexadecimal, the first sixteen bytes of the file, the magic number and the transaction id and the database oid its header holds, and the gid read out of the file as a string.
  4. Write finish.txt with the transaction records the prepare wrote to the log, the records the commit prepared wrote, and the rows and the prepared transactions and the files and the locks held by no backend at the end.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'max_prepared_transactions is allocated at startup, so it takes a restart rather than a reload'
  - 'pg_stat_file on pg_twophase/<name> gives the size, and od -An -tx1 -N 16 gives the first sixteen bytes'
  - 'pg_get_wal_records_info between two positions reports the records, and the Transaction resource manager is the one that matters here'
solution: |
  cd /home/learner/lab/tp-t1
  W=/home/learner/lab/tp-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5555" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5555 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5555 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, current_setting('max_prepared_transactions') as max_prepared_transactions, (select count(*) from t) as the_rows" > facts.txt
  $Q -tA -c "begin" -c "insert into t values (3, 'three')" -c "prepare transaction 'p1'" 2>&1 | tail -2 >> facts.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  printf '%s\n' "max_prepared_transactions = 2" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5555 -q && break; sleep 1; done
  $Q -q -c "create extension pg_walinspect"
  $Q -tAc "select current_setting('max_prepared_transactions') as max_prepared_transactions, (select count(*) from pg_prepared_xacts) as prepared_now, (select count(*) from pg_ls_dir('pg_twophase')) as files_in_pg_twophase" >> facts.txt
  $Q -tAc "select pg_current_wal_lsn()" > lsn1.txt
  $Q -tA -c "begin" -c "insert into t values (3, 'three')" -c "select pg_current_xact_id() as the_id_it_got" -c "prepare transaction 'orders-7'" | tail -2 > prepared.txt
  $Q -tAc "select transaction::text as the_id, gid, owner, database, prepared is not null as it_has_a_timestamp from pg_prepared_xacts" >> prepared.txt
  $Q -tAc "select pg_xact_status(transaction::text::xid8) as what_the_commit_log_says, age(transaction) >= 0 as it_has_an_age from pg_prepared_xacts" >> prepared.txt
  $Q -tAc "select (select count(*) from t) as rows_a_reader_sees, (select count(*) from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()) as sessions_other_than_mine" >> prepared.txt
  $Q -tAc "select locktype, mode, granted, pid is null as no_backend_holds_it from pg_locks where pid is null order by locktype, mode" >> prepared.txt
  $Q -tAc "select count(*) as files_before_a_checkpoint from pg_ls_dir('pg_twophase')" > file.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select name, (pg_stat_file('pg_twophase/' || name)).size as bytes from pg_ls_dir('pg_twophase') as name" >> file.txt
  $Q -tAc "select transaction::text as the_id, upper(to_hex(transaction::text::bigint)) as the_same_in_hex from pg_prepared_xacts" >> file.txt
  od -An -tx1 -N 16 pgd/pg_twophase/* >> file.txt
  $Q -tAc "select x'57F94534'::int as the_magic_number, transaction::text::bigint as the_transaction_id, (select oid::bigint from pg_database where datname = 'postgres') as the_database_oid from pg_prepared_xacts" >> file.txt
  strings pgd/pg_twophase/* | grep -m 1 orders >> file.txt
  $Q -tAc "select resource_manager, record_type, record_length from pg_get_wal_records_info('$(cat lsn1.txt)', pg_current_wal_lsn()) where resource_manager = 'Transaction' order by start_lsn" > finish.txt
  $Q -tAc "select pg_current_wal_lsn()" > lsn2.txt
  $Q -q -c "commit prepared 'orders-7'"
  $Q -tAc "select resource_manager, record_type, record_length from pg_get_wal_records_info('$(cat lsn2.txt)', pg_current_wal_lsn()) where resource_manager = 'Transaction' order by start_lsn" >> finish.txt
  $Q -tAc "select (select count(*) from t) as the_rows, (select count(*) from pg_prepared_xacts) as prepared_now, (select count(*) from pg_ls_dir('pg_twophase')) as files_now, (select count(*) from pg_locks where pid is null) as locks_with_no_backend" >> finish.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the setting and the refusal"
    run: cd /home/learner/lab/tp-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5555|0|2
      ERROR:  prepared transactions are disabled
      HINT:  Set "max_prepared_transactions" to a nonzero value.
      2|0|0
  - name: "prepared.txt has the view row and the locks"
    run: cd /home/learner/lab/tp-t1 && test -s prepared.txt && cat prepared.txt
    expect: |
      756
      PREPARE TRANSACTION
      756|orders-7|learner|postgres|t
      in progress|t
      2|0
      relation|RowExclusiveLock|t|t
      transactionid|ExclusiveLock|t|t
  - name: "file.txt has the state file decoded"
    run: cd /home/learner/lab/tp-t1 && test -s file.txt && cat file.txt
    expect: |
      0
      00000000000002F4|228
      756|2F4
       34 45 f9 57 e4 00 00 00 f4 02 00 00 05 00 00 00
      1475953972|756|5
      orders-7
  - name: "finish.txt has both log records"
    run: cd /home/learner/lab/tp-t1 && test -s finish.txt && cat finish.txt
    expect: |
      Transaction|PREPARE|250
      Transaction|COMMIT_PREPARED|42
      3|0|0|0
```
```task
id: p-tp-what-an-abandoned-one-holds
title: "What an abandoned prepared transaction holds"
folder: /home/learner/lab/tp-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tp-t2
  cd /home/learner/lab/tp-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt holds.txt survive.txt errors.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5556 with autovacuum off and room for two prepared transactions and a table of two rows, then write facts.txt with the port and the setting and the rows, a transaction that inserts a row and prepares as abandoned, its row in the view with the owner and the database, and what the commit log says about it beside the rows a reader sees.
  2. Write holds.txt with every lock held by no backend, the sessions other than yours, a transaction of your own with a lock timeout of three hundred milliseconds that tries to add a column and the three lines it ends with, and the files in pg_twophase before a checkpoint and after one.
  3. Write survive.txt with the prepared transaction and its id after a clean restart, the file it has with its size, then the two lines the log writes after the server is killed with an immediate stop and started again with their numbers masked, the prepared transaction still there, and the locks held by no backend.
  4. Write errors.txt with the prepared transactions you have, the error a second prepare under the same gid gets, the error a transaction that made a temporary table gets, the error a gid of 201 characters gets with the gid itself masked, a gid of 199 characters that works with the longest gid the view reports, the two lines a third prepare gets, and the rows and the prepared transactions and the files and the locks held by no backend once both have been rolled back.
hints:
  - 'a prepared transaction holds its locks with a null pid, so pg_locks where pid is null is the whole list'
  - 'set lock_timeout inside the transaction block, and send begin in a -c of its own before the statement that waits'
  - 'sed -E over the digits masks the pids in a recovery line, and grep -o keeps the part of the line that does not move'
  - 'python3 -c to print a long string of one character is the easiest way to build a gid of an exact length'
solution: |
  cd /home/learner/lab/tp-t2
  W=/home/learner/lab/tp-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5556" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "max_prepared_transactions = 2" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5556 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5556 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, current_setting('max_prepared_transactions') as max_prepared_transactions, (select count(*) from t) as the_rows" > facts.txt
  $Q -tA -c "begin" -c "insert into t values (3, 'three')" -c "prepare transaction 'abandoned'" | tail -1 >> facts.txt
  $Q -tAc "select transaction::text as the_id, gid, owner, database from pg_prepared_xacts" >> facts.txt
  $Q -tAc "select pg_xact_status(transaction::text::xid8) as what_the_commit_log_says, (select count(*) from t) as rows_a_reader_sees from pg_prepared_xacts" >> facts.txt
  $Q -tAc "select locktype, mode, granted, pid is null as no_backend_holds_it from pg_locks where pid is null order by locktype, mode" > holds.txt
  $Q -tAc "select count(*) as sessions_other_than_mine from pg_stat_activity where backend_type = 'client backend' and pid <> pg_backend_pid()" >> holds.txt
  $Q -tA -c "begin" -c "set lock_timeout = '300ms'" -c "alter table t add column extra int" -c "rollback" 2>&1 | tail -3 >> holds.txt
  $Q -tAc "select count(*) as files_before_a_checkpoint from pg_ls_dir('pg_twophase')" >> holds.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select count(*) as files_after_a_checkpoint from pg_ls_dir('pg_twophase')" >> holds.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5556 -q && break; sleep 1; done
  $Q -tAc "select gid, transaction::text as the_id from pg_prepared_xacts order by gid" > survive.txt
  $Q -tAc "select name, (pg_stat_file('pg_twophase/' || name)).size as bytes from pg_ls_dir('pg_twophase') as name" >> survive.txt
  $Q -q -c "checkpoint"
  pg_ctl -D pgd -m immediate stop > /dev/null 2>&1
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5556 -q && break; sleep 1; done
  grep -m 1 -o "database system was interrupted; last known up at .*" lab.log | sed -E "s/at [0-9].*/at a time this reading masks/" >> survive.txt
  grep -m 1 -o "recovering prepared transaction [0-9]* from shared memory" lab.log | sed -E "s/[0-9]+/N/g" >> survive.txt
  $Q -tAc "select gid, transaction::text as the_id from pg_prepared_xacts order by gid" >> survive.txt
  $Q -tAc "select count(*) as locks_with_no_backend from pg_locks where pid is null" >> survive.txt
  $Q -tAc "select count(*) as prepared_before_the_errors from pg_prepared_xacts" > errors.txt
  $Q -tA -c "begin" -c "insert into t values (4, 'four')" -c "prepare transaction 'abandoned'" 2>&1 | tail -1 >> errors.txt
  $Q -tA -c "begin" -c "create temp table tmp (id int)" -c "prepare transaction 'temp-one'" 2>&1 | tail -1 >> errors.txt
  G=$(python3 -c "print('x' * 201)")
  $Q -tA -c "begin" -c "insert into t values (5, 'five')" -c "prepare transaction '$G'" 2>&1 | tail -1 | sed -E 's/"x+"/"a gid of 201 characters"/' >> errors.txt
  G=$(python3 -c "print('x' * 199)")
  $Q -tA -c "begin" -c "insert into t values (5, 'five')" -c "prepare transaction '$G'" 2>&1 | tail -1 >> errors.txt
  $Q -tAc "select max(length(gid)) as the_longest_gid_that_worked from pg_prepared_xacts" >> errors.txt
  $Q -tA -c "begin" -c "insert into t values (6, 'six')" -c "prepare transaction 'third'" 2>&1 | tail -2 >> errors.txt
  $Q -q -c "rollback prepared '$G'"
  $Q -q -c "rollback prepared 'abandoned'"
  $Q -tAc "select (select count(*) from t) as the_rows, (select count(*) from pg_prepared_xacts) as prepared_now, (select count(*) from pg_ls_dir('pg_twophase')) as files_now, (select count(*) from pg_locks where pid is null) as locks_with_no_backend" >> errors.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the abandoned transaction"
    run: cd /home/learner/lab/tp-t2 && test -s facts.txt && cat facts.txt
    expect: |
      5556|2|2
      PREPARE TRANSACTION
      754|abandoned|learner|postgres
      in progress|2
  - name: "holds.txt has the locks and the blocked schema change"
    run: cd /home/learner/lab/tp-t2 && test -s holds.txt && cat holds.txt
    expect: |
      relation|RowExclusiveLock|t|t
      transactionid|ExclusiveLock|t|t
      0
      SET
      ERROR:  canceling statement due to lock timeout
      ROLLBACK
      0
      1
  - name: "survive.txt has it alive after a crash"
    run: cd /home/learner/lab/tp-t2 && test -s survive.txt && cat survive.txt
    expect: |
      abandoned|754
      00000000000002F2|228
      database system was interrupted; last known up at a time this reading masks
      recovering prepared transaction N from shared memory
      abandoned|754
      2
  - name: "errors.txt has the four refusals"
    run: cd /home/learner/lab/tp-t2 && test -s errors.txt && cat errors.txt
    expect: |
      1
      ERROR:  transaction identifier "abandoned" is already in use
      ERROR:  cannot PREPARE a transaction that has operated on temporary objects
      ERROR:  transaction identifier "a gid of 201 characters" is too long
      PREPARE TRANSACTION
      199
      ERROR:  maximum number of prepared transactions reached
      HINT:  Increase "max_prepared_transactions" (currently 2).
      2|0|0|0
```
```task
id: p-tp-across-a-link-and-the-others
title: "Across a replication link, and the other two engines"
folder: /home/learner/lab/tp-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tp-t3
  cd /home/learner/lab/tp-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt decode.txt xa.txt engines.txt m1.db m2.db initdb.log lab.log
  mysql learner -e "drop table if exists xt" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own on port 5557 with autovacuum off and room for two prepared transactions and a log level that allows logical decoding and a table of two rows, then write facts.txt with the port and the log level and the setting and the rows, the arguments of the function that makes a logical slot, a slot of your own made with the two-phase argument true, and its row with the plugin and the type and that column.
  2. Write decode.txt with the prepared transactions before you start, a transaction that inserts a row and prepares as orders-9, what the slot reports while it is still prepared, what the slot reports once it has been committed, and the slot dropped with the slots left and the prepared transactions left and the rows.
  3. Write xa.txt with a table of your own in the other server engine and the rows it starts with, a transaction there that inserts a row and prepares under the XA names, the rows a reader sees and how many prepared transactions the recovery statement lists, the four columns that statement reports with its row, how many it lists once it has been rolled back, the rows at the end, and the tables of yours left once it is dropped.
  4. Write engines.txt with a SQLite database and a second one attached and its journal mode and the rows a transaction across both leaves in each, the error a prepare gets there with the line it echoes, an integrity check, the files left, and a three row table naming how each engine holds a prepared transaction and what finishes it.
hints:
  - 'pg_create_logical_replication_slot takes the two-phase flag as its fourth argument, after the temporary one'
  - 'pg_logical_slot_peek_changes reads the stream without consuming it, which is how you see the same prepare twice'
  - 'xa start and xa end and xa prepare are three statements of one session, and xa recover lists what is left'
  - 'attach a second file as a schema name and the transaction across both is one commit, which is what a master journal protects'
solution: |
  cd /home/learner/lab/tp-t3
  W=/home/learner/lab/tp-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5557" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "max_prepared_transactions = 2" "wal_level = logical" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5557 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5557 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t values (1, 'one'), (2, 'two')"
  $Q -tAc "select current_setting('port') as the_port, current_setting('wal_level') as the_log_level, current_setting('max_prepared_transactions') as max_prepared_transactions, (select count(*) from t) as the_rows" > facts.txt
  $Q -tAc "select pg_get_function_arguments(oid) as the_arguments from pg_proc where proname = 'pg_create_logical_replication_slot'" >> facts.txt
  $Q -tAc "select slot_name from pg_create_logical_replication_slot('two_phase_slot', 'test_decoding', false, true)" >> facts.txt
  $Q -tAc "select slot_name, plugin, slot_type, two_phase from pg_replication_slots" >> facts.txt
  $Q -tAc "select count(*) as prepared_before from pg_prepared_xacts" > decode.txt
  $Q -tA -c "begin" -c "insert into t values (3, 'three')" -c "prepare transaction 'orders-9'" | tail -1 >> decode.txt
  $Q -tAc "select data from pg_logical_slot_peek_changes('two_phase_slot', null, null)" >> decode.txt
  $Q -q -c "commit prepared 'orders-9'"
  $Q -tAc "select data from pg_logical_slot_get_changes('two_phase_slot', null, null)" >> decode.txt
  $Q -tAc "select pg_drop_replication_slot('two_phase_slot') is null as the_slot_is_gone, (select count(*) from pg_replication_slots) as slots_left, (select count(*) from pg_prepared_xacts) as prepared_left, (select count(*) from t) as the_rows" >> decode.txt
  mysql learner -e "create table xt (id int primary key) engine = innodb"
  mysql learner -N -e "select concat('rows at the start ', count(*)) from xt" > xa.txt
  mysql learner -e "xa start 'x1'; insert into xt values (1); xa end 'x1'; xa prepare 'x1'"
  echo "prepared, and the session is free again" >> xa.txt
  mysql learner -N -e "select concat('rows a reader sees ', count(*)) from xt" >> xa.txt
  echo "prepared transactions xa recover lists $(mysql learner -N -e "xa recover" | wc -l | tr -d ' ')" >> xa.txt
  mysql learner -e "xa recover" >> xa.txt
  mysql learner -e "xa rollback 'x1'"
  echo "prepared transactions after the rollback $(mysql learner -N -e "xa recover" | wc -l | tr -d ' ')" >> xa.txt
  mysql learner -N -e "select concat('rows at the end ', count(*)) from xt" >> xa.txt
  mysql learner -e "drop table xt"
  mysql learner -N -e "select concat('tables of yours left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> xa.txt
  rm -f m1.db m2.db
  stdbuf -oL sqlite3 m1.db "pragma journal_mode = delete" "create table a (id int)" "attach 'm2.db' as two" "create table two.b (id int)" "begin; insert into a values (1); insert into two.b values (1); commit;" "select 'rows in a ' || (select count(*) from a) || ' and in b ' || (select count(*) from two.b)" > engines.txt
  stdbuf -oL sqlite3 m1.db "prepare transaction 'a'" 2>&1 | head -2 >> engines.txt
  stdbuf -oL sqlite3 m1.db "pragma integrity_check" >> engines.txt
  ls -1 m1.db m2.db | tr '\n' ' ' >> engines.txt
  echo "" >> engines.txt
  rm -f m1.db m2.db
  $Q -tAc "select e as engine, h as how_a_prepared_transaction_is_held, w as what_finishes_it from (values ('postgres', 'a slot in shared memory, a log record, and a file in pg_twophase after a checkpoint', 'commit prepared or rollback prepared, by the owner or a superuser'), ('mysql', 'the transaction stays in the engine and is listed by xa recover', 'xa commit or xa rollback, from any session'), ('sqlite', 'there is nothing to prepare, only a master journal while a multi file commit runs', 'the commit itself, which is one file rename')) as s(e, h, w)" >> engines.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the two-phase slot"
    run: cd /home/learner/lab/tp-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5557|logical|2|2
      slot_name name, plugin name, temporary boolean DEFAULT false, twophase boolean DEFAULT false, failover boolean DEFAULT false, OUT slot_name name, OUT lsn pg_lsn
      two_phase_slot
      two_phase_slot|test_decoding|logical|t
  - name: "decode.txt has the prepare on the wire"
    run: cd /home/learner/lab/tp-t3 && test -s decode.txt && cat decode.txt
    expect: |
      0
      PREPARE TRANSACTION
      BEGIN 754
      table public.t: INSERT: id[integer]:3 note[text]:'three'
      PREPARE TRANSACTION 'orders-9', txid 754
      BEGIN 754
      table public.t: INSERT: id[integer]:3 note[text]:'three'
      PREPARE TRANSACTION 'orders-9', txid 754
      COMMIT PREPARED 'orders-9', txid 754
      f|0|0|3
  - name: "xa.txt has the other engine"
    run: cd /home/learner/lab/tp-t3 && test -s xa.txt && cat xa.txt
    expect: |
      rows at the start 0
      prepared, and the session is free again
      rows a reader sees 0
      prepared transactions xa recover lists 1
      formatID	gtrid_length	bqual_length	data
      1	2	0	x1
      prepared transactions after the rollback 0
      rows at the end 0
      tables of yours left 0
  - name: "engines.txt has SQLite and the table"
    run: cd /home/learner/lab/tp-t3 && test -s engines.txt && cat engines.txt
    expect: |
      delete
      rows in a 1 and in b 1
      Error: in prepare, near "prepare": syntax error
        prepare transaction 'a'
      ok
      m1.db m2.db 
      postgres|a slot in shared memory, a log record, and a file in pg_twophase after a checkpoint|commit prepared or rollback prepared, by the owner or a superuser
      mysql|the transaction stays in the engine and is listed by xa recover|xa commit or xa rollback, from any session
      sqlite|there is nothing to prepare, only a master journal while a multi file commit runs|the commit itself, which is one file rename
```
