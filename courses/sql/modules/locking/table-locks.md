---
id: table-locks
title: "Table locks"
summary: "Every statement takes a lock on the table it touches, even a plain select, and the strength of that lock is what decides which other statements may run at the same time. This lesson measures the lock each of nine statements asks for rather than copying the matrix out of the documentation, which turns up a vacuum asking for a mode the documentation does not name, takes a table by hand with LOCK TABLE and finds there is no way to let go of it, and then builds the one situation everybody meets in production, where a single ALTER TABLE waiting behind a long read stops every new reader as well, with the two settings that keep a migration from doing that."
minutes: 50
objectives:
  - Name the eight table lock modes and the statements that take them
  - Measure the mode a blocked statement is asking for
  - Take a table by hand with LOCK TABLE and know when it is released
  - Explain why a waiting strong lock blocks statements that conflict with nothing
  - Bound a migration with lock_timeout and refuse to wait with NOWAIT
  - Show that row locks never escalate into a table lock
  - Translate the idea to MySQL's two kinds of table lock and SQLite's one
sources:
  - title: "PostgreSQL explicit locking"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
  - title: "PostgreSQL LOCK"
    url: https://www.postgresql.org/docs/18/sql-lock.html
resources:
  - kind: reference
    title: "MySQL metadata locking"
    url: https://dev.mysql.com/doc/refman/8.4/en/metadata-locking.html
  - kind: reference
    title: "SQLite file locking and concurrency"
    url: https://www.sqlite.org/lockingv3.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous two lessons were about locks on rows, which are written in the page and cost nothing to hold. This one is about locks on the table itself, which are kept in the server's memory, are listed one per lock in a view, and are the reason a migration can stop an entire application for as long as it waits.

Every statement takes one. A plain select takes the weakest, a migration takes the strongest, and everything else is in between. The whole subject is a table of which pairs conflict, so rather than copy that table out of the documentation, this lesson measures it.

```console runnable
$ mkdir -p /home/learner/lab/tl-lab && cd /home/learner/lab/tl-lab && pwd
/home/learner/lab/tl-lab
```

```console runnable
$ psql -q -c "drop table if exists tl_t" -c "create table tl_t (id int primary key, n int)" -c "insert into tl_t select g, g from generate_series(1, 5) g" -c "vacuum analyze tl_t" -c "create or replace function tl_f() returns trigger language plpgsql as \$\$ begin return new; end \$\$" 2>/dev/null && psql -tA -F'|' -c "select count(*) as rows from tl_t"
5
```

## The eight modes, and the one command that takes them by hand

```console runnable
$ psql -c "\h lock" 2>&1 | head -9
Command:     LOCK
Description: lock a table
Syntax:
LOCK [ TABLE ] [ ONLY ] name [ * ] [, ...] [ IN lockmode MODE ] [ NOWAIT ]

where lockmode is one of:

    ACCESS SHARE | ROW SHARE | ROW EXCLUSIVE | SHARE UPDATE EXCLUSIVE
    | SHARE | SHARE ROW EXCLUSIVE | EXCLUSIVE | ACCESS EXCLUSIVE
```

Eight modes, listed weakest first, and the help text is worth reading once because the order is the whole matrix. Each mode conflicts with everything from some point in that list onwards: the weakest conflicts only with the strongest, and the strongest conflicts with all eight including itself.

```console runnable
$ psql -c "lock table tl_t in access exclusive mode" 2>&1 | head -1
ERROR:  LOCK TABLE can only be used in transaction blocks
```

The command exists to take a lock earlier or stronger than a statement would take it on its own, and there would be no point in doing that outside a transaction, because there is nothing to hold it for. The server says so rather than silently doing nothing.

```console runnable
$ psql -q -tA -F'|' -c "begin" -c "lock table tl_t" -c "select mode, granted from pg_locks where relation = 'tl_t'::regclass" -c "commit" -c "select count(*) from pg_locks where relation = 'tl_t'::regclass"
AccessExclusiveLock|t
0
```

Two facts in one invocation. With no mode named the command takes the strongest one, which is a sharp default worth knowing before typing it on a busy server. And the lock is gone after the commit, because a table lock is held to the end of the transaction and released with everything else.

## What each statement takes, measured

The trick for measuring is to make the statement wait. A session takes the strongest lock, which conflicts with everything, and then each statement is started in turn and its row in the lock view read while it is still waiting - a row that names the mode it is asking for and says it has not got it.

```console runnable
$ printf '%s\n' "select count(*) from tl_t" "select id from tl_t for update" "update tl_t set n = n where id = 1" "vacuum tl_t" "analyze tl_t" "create index concurrently tl_c on tl_t (n)" "create index tl_i on tl_t (n)" "create trigger tl_g after insert on tl_t for each row execute function tl_f()" "alter table tl_t add column z int" > stmts.txt && wc -l < stmts.txt
9
```

```console runnable
$ ( psql -q -c "begin" -c "lock table tl_t in access exclusive mode" -c "select pg_sleep(60)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass and granted")" = "1" ] && break; sleep 0.1; done; while IFS= read -r Q; do ( psql -q -c "$Q" > /dev/null 2>&1 ) & for i in $(seq 1 300); do M=$(psql -tAc "select string_agg(distinct mode, ',') from pg_locks where relation = 'tl_t'::regclass and not granted"); [ -n "$M" ] && break; sleep 0.1; done; printf '%-26s %s\n' "$(echo "$Q" | cut -c1-26)" "$M"; psql -tAc "select count(*) from (select pg_cancel_backend(pid) from pg_locks where relation = 'tl_t'::regclass and not granted) x" > /dev/null; for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass and not granted")" = "0" ] && break; sleep 0.1; done; done < stmts.txt; psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_t'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass")" = "0" ] && break; sleep 0.1; done; wait; echo "-- the holder is gone"
select count(*) from tl_t  AccessShareLock
select id from tl_t for up RowShareLock
update tl_t set n = n wher RowExclusiveLock
vacuum tl_t                AccessShareLock
analyze tl_t               AccessShareLock
create index concurrently  ShareUpdateExclusiveLock
create index tl_i on tl_t  ShareLock
create trigger tl_g after  ShareRowExclusiveLock
alter table tl_t add colum AccessExclusiveLock
-- the holder is gone
```

Nine statements and seven different modes, and the two surprises are worth more than the seven expected answers.

A plain select takes a lock, and that is the point of the first line. There is no lock-free read of a table in this server. The lock it takes is weak enough to be compatible with every other statement except a migration, which is why it is easy to forget it exists.

The locking selects from the previous two lessons take the second mode, on the table, in addition to the row locks they write into the page. An ordinary write takes the third, and that same mode covers an insert, an update and a delete alike - the server does not distinguish them at this level, because they all do the same thing to the table, which is to change rows in it.

Then the two that measure differently from what the documentation says. A vacuum and an analyze are documented as taking the fourth mode, and what they asked for here is the weakest mode of all. That is not an error in either place, and the next section is about why.

A concurrent index build asks for the fourth mode, which is the mode whose entire purpose is to be compatible with reads and writes - that is what the word concurrently buys, and the price is in the index module. An ordinary index build asks for the fifth, which lets readers through and blocks writers, which is why building an index without that word is a write outage on that table for as long as the build takes. Creating a trigger asks for the sixth, which blocks writers and other trigger changes but not readers.

And the last line is the one every migration is about. Adding a column asks for the strongest mode, the same one the hand-written command took above, and it conflicts with all eight of the others including the weakest.

The eighth mode is not in this list because no ordinary statement takes it. It is what a concurrent refresh of a materialized view takes, and otherwise it is only ever asked for by hand.

```console runnable
$ psql -tA -F'|' -c "select indexrelid::regclass as index, indisvalid as valid from pg_index where indrelid = 'tl_t'::regclass order by 1" -c "select count(*) as triggers from pg_trigger where tgrelid = 'tl_t'::regclass" -c "select count(*) as column_z from pg_attribute where attrelid = 'tl_t'::regclass and attname = 'z'"
tl_t_pkey|t
0
0
```

Every one of those statements was cancelled while it waited, and nothing was left behind - no index, no trigger, no column. A statement that is waiting for a table lock has not started doing anything yet, which is what makes cancelling one safe and is worth knowing before cancelling a migration that has been stuck for an hour.

## The mode you measure is the first one it asks for

The vacuum result is not a contradiction, it is a consequence of the method. A blocked statement shows the lock it is waiting for at that instant, and for a vacuum the first lock it wants is not the one it works under. Before it can decide anything it has to look the table up and find out whether it is a partitioned table with children, and that lookup is an ordinary read of the table's own row, taken with the weakest mode. It never got past that, because the holder in the last section conflicted with everything.

So the measurement is repeated against a holder that conflicts with the working lock but not with the lookup.

```console runnable
$ printf '%s\n' "vacuum tl_t" "analyze tl_t" > stmts2.txt && ( psql -q -c "begin" -c "lock table tl_t in share mode" -c "select pg_sleep(60)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass and granted and mode = 'ShareLock'")" = "1" ] && break; sleep 0.1; done; echo "-- this time the holder has only a SHARE lock"; while IFS= read -r Q; do ( psql -q -c "$Q" > /dev/null 2>&1 ) & for i in $(seq 1 300); do M=$(psql -tAc "select string_agg(distinct mode, ',') from pg_locks where relation = 'tl_t'::regclass and not granted"); [ -n "$M" ] && break; sleep 0.1; done; printf '%-14s %s\n' "$Q" "$M"; psql -tAc "select count(*) from (select pg_cancel_backend(pid) from pg_locks where relation = 'tl_t'::regclass and not granted) x" > /dev/null; for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass and not granted")" = "0" ] && break; sleep 0.1; done; done < stmts2.txt; psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_t'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass")" = "0" ] && break; sleep 0.1; done; wait
-- this time the holder has only a SHARE lock
vacuum tl_t    ShareUpdateExclusiveLock
analyze tl_t   ShareUpdateExclusiveLock
```

The same two statements, the same server, a different answer: the fourth mode, exactly as documented. The lookup lock was granted this time, because the weakest mode and a share lock do not conflict, and the statement got far enough to ask for the lock it actually needs.

Two things follow. The first is a habit: when a statement is waiting, the mode in the view is the mode of the request it is stuck on, which may not be the mode it will hold. The second is practical, and it is why the [[mvcc-and-vacuum]] module's autovacuum lesson could leave this out: the lock a vacuum holds is compatible with selects, inserts, updates and deletes, so an ordinary vacuum never blocks an application. It conflicts with another vacuum, with an index build, and with a migration, which is the whole of its conflict list.

## The queue behind one waiting ALTER TABLE

This is the situation that takes a site down, and it is built from three sessions, none of which is doing anything unreasonable.

```console runnable
$ rm -f c.out; ( psql -q -c "begin" -c "select count(*) from tl_t" -c "select pg_sleep(60)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass and granted and mode = 'AccessShareLock'")" = "1" ] && break; sleep 0.1; done; echo "-- one reader is inside a transaction"; ( psql -q -c "alter table tl_t add column z int" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass and not granted")" = "1" ] && break; sleep 0.1; done; echo "-- and one ALTER TABLE is waiting behind it"; ( psql -q -tAc "select count(*) from tl_t" > c.out 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass and not granted")" = "2" ] && break; sleep 0.1; done; psql -tA -F'|' -c "select mode, granted from pg_locks where relation = 'tl_t'::regclass order by granted desc, mode"; echo "-- a brand new reader, asked for after the ALTER, has returned nothing so far:"; cat c.out; echo "-- end of its output"; psql -tAc "select count(*) from (select pg_cancel_backend(pid) from pg_locks where relation = 'tl_t'::regclass and not granted and mode = 'AccessExclusiveLock') x" > /dev/null; for i in $(seq 1 300); do [ -s c.out ] && break; sleep 0.1; done; echo "-- and the instant the ALTER gave up:"; cat c.out; psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_t'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass")" = "0" ] && break; sleep 0.1; done; wait
-- one reader is inside a transaction
-- and one ALTER TABLE is waiting behind it
AccessShareLock|t
AccessExclusiveLock|f
AccessShareLock|f
-- a brand new reader, asked for after the ALTER, has returned nothing so far:
-- end of its output
-- and the instant the ALTER gave up:
5
```

Read the three lock rows in order. The first is the reader, which has the weakest lock and has it granted. The second is the migration, which wants the strongest lock and does not have it, because the reader is still there. The third is the new reader, which wants the weakest lock - the same lock the first reader already holds - and does not have it either.

Two readers do not conflict. This one is not waiting for the first reader, it is waiting behind the migration, because a lock request that cannot be granted goes into a queue on that table and later requests go behind it rather than past it. If they went past it the migration would never run at all on a table that is read continuously, so the queue is deliberate. The cost is that one blocked migration converts into a blocked application, and the application's symptom is that every query on one table hangs, with no obvious culprit among them.

The proof is in the last two lines. The new reader returned nothing while it waited, and the instant the migration gave up it returned its answer immediately - it had been ready the whole time.

That is the mechanism behind every piece of advice about migrations: the danger is not how long the ALTER TABLE takes, it is how long it waits. [[changing-a-live-schema]] is where the safe forms live, and the section after this one is the setting that makes the difference.

## There is no unlock

```console runnable
$ psql -c "unlock table tl_t" 2>&1 | head -1
ERROR:  syntax error at or near "unlock"
```

There is no such command and there is no need for one. A table lock is released when the transaction ends, every time, whichever way it ends, and that is the only way it is ever released. The practical consequence is that the length of the outage is the length of the transaction, not the length of the statement: a migration that finishes in four milliseconds inside a transaction that then stays open for ten minutes holds the strongest lock on that table for ten minutes.

MySQL does have an unlock command, which is a real difference and comes up below.

## Refusing to wait, and bounding the wait

```console runnable
$ ( psql -q -c "begin" -c "lock table tl_t in access exclusive mode" -c "select pg_sleep(20)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass and granted")" = "1" ] && break; sleep 0.1; done; echo "-- the table is held in the strongest mode"; echo "-- asking for the weakest lock there is, impatiently"; psql -c "begin" -c "lock table tl_t in access share mode nowait" -c "commit" 2>&1 | grep -E "^(BEGIN|ERROR|ROLLBACK)"; echo "-- a migration with a one second limit"; psql -q -c "set lock_timeout = '1s'" -c "alter table tl_t add column z int" 2>&1 | head -1; echo "-- and a plain SELECT with the same limit"; psql -q -c "set lock_timeout = '1s'" -c "select count(*) from tl_t" 2>&1 | head -1; psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_t'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_t'::regclass")" = "0" ] && break; sleep 0.1; done; wait; echo "-- the holder has gone and the table is unchanged:"; psql -tAc "select count(*) from pg_attribute where attrelid = 'tl_t'::regclass and attname = 'z'"
-- the table is held in the strongest mode
-- asking for the weakest lock there is, impatiently
BEGIN
ERROR:  could not obtain lock on relation "tl_t"
ROLLBACK
-- a migration with a one second limit
ERROR:  canceling statement due to lock timeout
-- and a plain SELECT with the same limit
ERROR:  canceling statement due to lock timeout
-- the holder has gone and the table is unchanged:
0
```

Four answers from one held table.

The impatient form fails rather than queueing, with a message naming the relation rather than a row - compare it with the row version from the previous lesson, which says row in relation. It is the same clause and the same error code family, and inside an explicit transaction it aborts the transaction in exactly the same way.

The migration with a limit is the single most useful line in this lesson. One second is a generous limit for taking a lock and a very short outage, so a migration that cannot have the table within a second gives up, says so distinctly, and leaves the table exactly as it was - which the last line confirms. The alternative to this setting is not a faster migration, it is the queue from the previous section.

And the plain select failing the same way is the part people do not expect. The limit is not a migration setting, it is a lock-wait setting, and once it is set in a session every statement in that session will give up on a lock it cannot have. Setting it globally is therefore a decision about the whole application, while setting it on the session that runs migrations is the one case where it is nearly always right.

## Row locks never become a table lock

Some engines, when a statement locks a great many rows, give up on tracking them individually and take a lock on the whole table instead. It is worth proving that this does not happen here.

```console runnable
$ psql -q -c "drop table if exists tl_b" -c "create table tl_b (id int primary key, n int)" -c "insert into tl_b select g, g from generate_series(1, 100000) g" -c "vacuum analyze tl_b" 2>/dev/null && psql -tA -F'|' -c "select count(*) as rows from tl_b"
100000
```

```console runnable
$ ( psql -q -c "begin" -c "update tl_b set n = n + 1" -c "select pg_sleep(20)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done; echo "-- one transaction has updated a hundred thousand rows"; psql -tA -F'|' -c "select locktype, mode, count(*) from pg_locks l where l.pid <> pg_backend_pid() and (l.relation = 'tl_b'::regclass or l.relation is null) group by locktype, mode order by locktype, mode"; psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_b'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_b'::regclass")" = "0" ] && break; sleep 0.1; done; wait; echo "-- rolled back"
-- one transaction has updated a hundred thousand rows
relation|RowExclusiveLock|1
transactionid|ExclusiveLock|1
virtualxid|ExclusiveLock|1
-- rolled back
```

A hundred thousand rows changed by one transaction, and three lock rows in total: one weak lock on the table saying somebody in here is writing rows, one on the transaction's own id, and one on its virtual id. The row locks themselves are in the pages, which the row locks lesson read out by hand, and they cost no memory in the lock view at all.

So the number of entries in that view does not grow with the number of rows a statement touches. It grows with the number of tables, indexes and transactions, which is why the setting that sizes the lock table is per transaction and small, and why a query against the view is cheap enough to run from a monitoring check - which is what the [[monitoring]] module does with it.

## MySQL has two kinds of table lock

```console runnable
$ mysql learner -N -B -e "drop table if exists tl_m" && mysql learner -N -B -e "create table tl_m (id int primary key, n int) engine = innodb" && mysql learner -N -B -e "insert into tl_m select 1, 1 union select 2, 2" && mysql learner -N -B -e "select @@lock_wait_timeout, @@autocommit"
31536000	1
```

The first number is the metadata lock timeout, and the default is a year in seconds, which is the same answer PostgreSQL gives with a zero. The second is the one that catches people coming from PostgreSQL, because every statement is its own transaction here unless something says otherwise.

```console runnable
$ mysql learner -N -B -e "lock tables tl_m read; insert into tl_m values (3, 3);" 2>&1 | head -1; mysql learner -N -B -e "lock tables tl_m write; insert into tl_m values (3, 3); unlock tables; select count(*) from tl_m;"
ERROR 1099 (HY000) at line 1: Table 'tl_m' was locked with a READ lock and can't be updated
3
```

The explicit form is a different mechanism from anything in this lesson so far. It takes named tables in a named mode for the whole session rather than for a transaction, and it is strict about it: a read lock makes the table read-only for the session that took it, which is the opposite of what people expect from the word. The write form allows the write, and then the command that has no PostgreSQL equivalent gives the tables back without ending a transaction.

```console runnable
$ ( { printf "begin;\nselect count(*) from tl_m;\n"; sleep 12; printf "commit;\n"; } | mysql learner -N -B > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(mysql learner -N -B -e "select count(*) from information_schema.innodb_trx")" = "1" ] && break; sleep 0.1; done; echo "-- a transaction is open on the table"; ( mysql learner -N -B -e "alter table tl_m add column z int" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(mysql learner -N -B -e "select count(*) from information_schema.processlist where state like '%metadata lock%'")" = "1" ] && break; sleep 0.1; done; mysql learner -N -B -e "select command, state from information_schema.processlist where state like '%metadata lock%'"; wait; echo "-- and once the transaction ended, the ALTER went through:"; mysql learner -N -B -e "select count(*) from information_schema.columns where table_name = 'tl_m' and column_name = 'z'"
-- a transaction is open on the table
Query	Waiting for table metadata lock
-- and once the transaction ended, the ALTER went through:
1
```

And this is the mechanism that matters, because it is the one every MySQL application meets whether or not anybody types a lock statement. An open transaction that has merely read the table holds a metadata lock on it, and a migration waits for that lock with a state the process list spells out in words. Once the transaction ended the migration went through and the column exists.

The shape is the same as the PostgreSQL case - a migration waiting on a long-lived reader - with three differences. The waiting is visible as a state string rather than as a row in a lock view, the default wait is a year rather than for ever, and the queue behaves the same way, so the advice is identical: keep the transactions that read short, and bound the wait before the migration starts.

## SQLite locks the file

```console runnable
$ rm -f tl.db tl.db-journal && sqlite3 tl.db "create table t (id integer primary key, n int); insert into t values (1, 1); pragma locking_mode;"
normal
```

```console runnable
$ ( { printf "begin exclusive;\nupdate t set n = 2;\n"; sleep 8; printf "commit;\n"; } | sqlite3 tl.db > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ -f tl.db-journal ] && break; sleep 0.1; done; echo "-- one connection holds the whole database"; echo "-- a second connection writing a different statement"; sqlite3 tl.db "update t set n = 3" 2>&1 | head -1; echo "-- and a second connection merely reading"; sqlite3 tl.db "select n from t" 2>&1 | head -1; echo "-- the same write with a ten second retry period"; sqlite3 tl.db ".timeout 10000" "update t set n = 4" 2>&1 | head -1; wait; echo "-- the holder committed, and the last writer got in:"; sqlite3 tl.db "select n from t"
-- one connection holds the whole database
-- a second connection writing a different statement
Error: in prepare, database is locked (5)
-- and a second connection merely reading
Error: in prepare, database is locked (5)
-- the same write with a ten second retry period
-- the holder committed, and the last writer got in:
4
```

There are no table locks because there is nothing smaller than the database to lock. An exclusive transaction holds the whole file, and the second connection was refused for writing and then refused for reading as well, which is the one case in these three engines where an ordinary select cannot proceed - the journal mode from the transactions module changes that, and the default does not.

The third attempt is the same write with a retry period, and it waited and succeeded, which is the only tool the library offers in place of a lock mode. There is no ACCESS SHARE and no ACCESS EXCLUSIVE because there is nothing to choose between: whoever is writing has everything.

## What to take from this

Every statement takes a table lock, and the strength of that lock is the whole of what it means for two statements to run at the same time. Seven of the eight modes are taken by ordinary statements, and the help text lists them weakest first so that the order itself tells you who waits for whom.

A blocked statement's row in the lock view shows the request it is stuck on, which is not always the lock it will hold - the vacuum in this lesson looked like it wanted the weakest lock and really wanted the fourth. Measure it against the right holder before concluding anything.

The lesson that costs money is the queue. One migration waiting behind one long read blocks every new statement on that table, including statements that conflict with nothing, because requests queue rather than overtake. Two lines prevent it: a bounded wait before the migration, and no long transactions on the table it is changing.

And a lock is held to the end of the transaction, with no way to give it back early. The outage is as long as the transaction, so what matters is not how fast the ALTER TABLE runs but how soon the commit arrives.

```quiz
id: tb-what-a-select-takes
question: What table lock does a plain SELECT take?
options:
  - text: The weakest of the eight, which conflicts only with the strongest
    correct: true
  - text: None, because reads do not lock
  - text: A share lock, which blocks writers
  - text: The same lock an UPDATE takes
explain: There is no lock-free read of a table in this server. The lock is weak enough to be compatible with every statement except a migration, which is exactly why it is easy to forget it exists.
```

```quiz
id: tb-the-default-mode
question: A command says LOCK TABLE t with no mode named. Which mode does it take?
options:
  - text: ACCESS EXCLUSIVE, the strongest of the eight
    correct: true
  - text: ACCESS SHARE, the weakest
  - text: SHARE, which lets readers through
  - text: ROW EXCLUSIVE, the same as an UPDATE
explain: A sharp default worth knowing before typing it on a busy server, and it conflicts with all eight modes including the one a plain SELECT takes.
```

```quiz
id: tb-when-released
question: When is a table lock released?
options:
  - text: At the end of the transaction, whichever way it ends, and there is no command to release it early
    correct: true
  - text: At the end of the statement that took it
  - text: When UNLOCK TABLE is run
  - text: After the lock timeout expires
explain: The consequence is that the outage is as long as the transaction rather than as long as the statement. A migration that finishes in four milliseconds inside a transaction that stays open for ten minutes holds the strongest lock for ten minutes.
```

```quiz
id: tb-the-vacuum-surprise
question: A blocked vacuum appears in the lock view asking for the weakest mode, although the documentation says it takes the fourth. Why?
options:
  - text: The view shows the request it is stuck on, and a vacuum first reads the table's own row to look it up before asking for the lock it works under
    correct: true
  - text: The documentation is out of date
  - text: A vacuum downgrades its lock when it has to wait
  - text: An autovacuum takes a different mode from a hand-typed one
explain: Measured against a holder that conflicts with the working lock but not with the lookup, the same statement asks for the fourth mode exactly as documented.
```

```quiz
id: tb-the-queue
question: One session holds a table with a plain SELECT inside a transaction. An ALTER TABLE is waiting. A brand new SELECT arrives. What happens to it?
options:
  - text: It waits, behind the ALTER TABLE, although it does not conflict with the lock that is held
    correct: true
  - text: It runs at once, because two readers do not conflict
  - text: It fails with a lock error
  - text: It runs, and the ALTER TABLE is cancelled
explain: Requests queue rather than overtake, which is what stops a migration starving for ever on a table that is read continuously. The cost is that one blocked migration becomes a blocked application.
```

```quiz
id: tb-lock-timeout
question: What does setting lock_timeout to one second in the session that runs a migration achieve?
options:
  - text: A migration that cannot have the table within a second gives up with its own error and leaves the table exactly as it was
    correct: true
  - text: It makes the migration itself finish within a second
  - text: It cancels whichever session is holding the table
  - text: It only applies to DDL, so ordinary statements are unaffected
explain: It is a lock-wait setting rather than a migration setting, so every statement in that session will give up on a lock it cannot have - which is why setting it globally is a decision about the whole application.
```

```quiz
id: tb-no-escalation
question: One transaction updates a hundred thousand rows. How many entries does it have in the lock view?
options:
  - text: Three - one weak lock on the table and two on its own transaction identifiers
    correct: true
  - text: One hundred thousand, one per row
  - text: One, because the row locks were escalated into a table lock
  - text: One hundred thousand and one, the rows plus the table
explain: Row locks live in the pages, as the row locks lesson read out by hand, and cost nothing in the lock view. The number of entries grows with tables, indexes and transactions, never with rows.
```

```quiz
id: tb-index-build
question: What does an ordinary CREATE INDEX block, and what does adding the word CONCURRENTLY change?
options:
  - text: The ordinary form blocks writers but not readers; the concurrent form takes a mode compatible with both
    correct: true
  - text: The ordinary form blocks nothing; the concurrent form blocks writers
  - text: Both block readers and writers
  - text: The ordinary form blocks readers but not writers
explain: Building an index without that word is a write outage on that table for as long as the build takes, which on a large table is the difference between a quiet afternoon and an incident.
```

```quiz
id: tb-mysql-metadata
question: In MySQL, what does an open transaction that has only read a table hold, and what does it do to a migration?
options:
  - text: A metadata lock, which the migration waits for with a state the process list spells out in words
    correct: true
  - text: Nothing, because it only read
  - text: A read lock, which the migration ignores
  - text: An InnoDB row lock on every row it read
explain: The shape is the same as the PostgreSQL case, with the waiting visible as a state string rather than a row in a lock view, and a default wait of a year rather than for ever.
```

```mistakes
- claim: A SELECT does not take a lock on the table.
  fix: It takes the weakest of the eight modes. It is compatible with everything except a migration, which is why it is invisible until the day a migration is waiting.
- claim: LOCK TABLE with no mode named takes something gentle.
  fix: It takes the strongest mode there is, which conflicts with every statement including a plain SELECT. Name the mode you want.
- claim: A lock can be released as soon as the statement is finished with it.
  fix: There is no UNLOCK in this server. The lock goes when the transaction goes, so the length of the transaction is the length of the outage.
- claim: The mode in the lock view is the mode that statement will hold.
  fix: For a waiting statement it is the mode of the request it is stuck on. A blocked vacuum shows the weakest mode because it has not got past looking the table up.
- claim: Vacuum blocks the application, so it has to run at night.
  fix: Its working lock is compatible with selects, inserts, updates and deletes. It conflicts with another vacuum, an index build and a migration, and that is the whole list.
- claim: Two readers can never block each other.
  fix: They can, and do, the moment a strong request is queued between them. The second reader is not waiting for the first, it is waiting behind the migration.
- claim: The migration is slow, so the fix is a faster migration.
  fix: Usually it is not running at all, it is waiting. Measure the wait before optimising the work, and bound it with a lock timeout.
- claim: lock_timeout only affects DDL.
  fix: It affects every statement in the session that sets it, including a plain SELECT. That is the argument for setting it on the migration session rather than globally.
- claim: Enough row locks get escalated into a table lock, so a big update locks the table.
  fix: Not in this server. A hundred thousand updated rows produce three entries in the lock view, and the row locks themselves are in the pages.
- claim: Cancelling a migration that has been stuck for an hour is risky.
  fix: A statement waiting for a table lock has not started doing anything. Every cancelled statement in this lesson left no index, no trigger and no column behind.
```

## Practice

Three tasks, each in its own folder with its own table.

```task
id: xt-what-each-statement-takes
title: Measure what a statement asks for
goal: |
  Work in `/home/learner/lab/tl-lab/one`. The table `tl_a (id int primary key, n int)` holds five rows.

  First, in one psql invocation, open a transaction, take the table with `LOCK TABLE` and no mode named,
  read the mode and the granted flag from the lock view as one pipe-separated line, commit, and then
  count the locks on the table again. Put both lines in `default.txt`.

  Then record in `outside.txt` the first line of what the same `LOCK TABLE` produces when it is run
  with no transaction around it.

  Then start a background session holding the table in access exclusive mode, and while it holds,
  measure what three statements ask for - a plain count of the rows, an ordinary index build named
  `tl_ai` on the column `n`, and adding a column `z` - by reading the mode of the lock they have not
  been granted. Put the three modes in `modes.txt`, one per line, in that order, cancelling each
  statement once you have its mode.

  Finally, with the holder gone, record in `clean.txt` one pipe-separated line of the number of indexes
  on the table and the number of columns named `z`, proving the cancelled statements left nothing.
folder: /home/learner/lab/tl-lab/one
setup: |
  mkdir -p /home/learner/lab/tl-lab/one
  rm -f /home/learner/lab/tl-lab/one/*.txt
  psql -q -c "drop table if exists tl_a" 2>/dev/null
  psql -q -c "create table tl_a (id int primary key, n int)" -c "insert into tl_a select g, g from generate_series(1, 5) g" -c "vacuum analyze tl_a"
hints:
  - 'A statement that is waiting has a row in pg_locks with granted false, and that row names the mode it is asking for.'
  - 'Cancel the waiting statement with pg_cancel_backend on the pid from that row, then wait for the row to go before starting the next one.'
  - 'The holder can be ended with pg_terminate_backend on the pid of the granted lock, which is quicker than waiting out its sleep.'
solution: |
  cd /home/learner/lab/tl-lab/one
  psql -q -tA -F'|' -c "begin" -c "lock table tl_a" -c "select mode, granted from pg_locks where relation = 'tl_a'::regclass" -c "commit" -c "select count(*) from pg_locks where relation = 'tl_a'::regclass" > default.txt
  psql -c "lock table tl_a" 2>&1 | head -1 > outside.txt
  printf '%s\n' "select count(*) from tl_a" "create index tl_ai on tl_a (n)" "alter table tl_a add column z int" > stmts.txt
  ( psql -q -c "begin" -c "lock table tl_a in access exclusive mode" -c "select pg_sleep(60)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_a'::regclass and granted")" = "1" ] && break; sleep 0.1; done; : > modes.txt; while IFS= read -r Q; do ( psql -q -c "$Q" > /dev/null 2>&1 ) & for i in $(seq 1 300); do M=$(psql -tAc "select string_agg(distinct mode, ',') from pg_locks where relation = 'tl_a'::regclass and not granted"); [ -n "$M" ] && break; sleep 0.1; done; echo "$M" >> modes.txt; psql -tAc "select count(*) from (select pg_cancel_backend(pid) from pg_locks where relation = 'tl_a'::regclass and not granted) x" > /dev/null; for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_a'::regclass and not granted")" = "0" ] && break; sleep 0.1; done; done < stmts.txt; psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_a'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_a'::regclass")" = "0" ] && break; sleep 0.1; done; wait
  psql -tA -F'|' -c "select (select count(*) from pg_index where indrelid = 'tl_a'::regclass) || '|' || (select count(*) from pg_attribute where attrelid = 'tl_a'::regclass and attname = 'z')" > clean.txt
checks:
  - name: The default mode is the strongest, and it goes at the commit
    run: cd /home/learner/lab/tl-lab/one && test -s default.txt && cat default.txt
    expect: |
      AccessExclusiveLock|t
      0
  - name: The command needs a transaction to hold the lock for
    run: cd /home/learner/lab/tl-lab/one && test -s outside.txt && cat outside.txt
    expect: |
      ERROR:  LOCK TABLE can only be used in transaction blocks
  - name: A read, an index build and a migration ask for three different modes
    run: cd /home/learner/lab/tl-lab/one && test -s modes.txt && cat modes.txt
    expect: |
      AccessShareLock
      ShareLock
      AccessExclusiveLock
  - name: Three cancelled statements left nothing behind
    run: cd /home/learner/lab/tl-lab/one && test -s clean.txt && cat clean.txt
    expect: |
      1|0
```

```task
id: xt-the-queue-behind-the-alter
title: The reader that waits for nothing
goal: |
  Work in `/home/learner/lab/tl-lab/two`. The table `tl_q (id int primary key, n int)` holds five rows.

  Build the three-session situation from the lesson. A background session opens a transaction, counts
  the rows and stays inside the transaction for several seconds. A second background session runs an
  `ALTER TABLE` adding a column `z`, and waits. A third background session counts the rows, writing
  its output to `during.txt`, and waits as well.

  Once all three are in place, record in `locks.txt` one pipe-separated line per lock on the table of
  the mode and the granted flag, granted ones first and then by mode.

  Record in `waiting.txt` the number of bytes the third session has written so far.

  Then cancel the `ALTER TABLE` only, wait for the third session to finish, and record its answer in
  `after.txt`.

  Finally record in `column.txt` the number of columns named `z` on the table.
folder: /home/learner/lab/tl-lab/two
setup: |
  mkdir -p /home/learner/lab/tl-lab/two
  rm -f /home/learner/lab/tl-lab/two/*.txt
  psql -q -c "drop table if exists tl_q" 2>/dev/null
  psql -q -c "create table tl_q (id int primary key, n int)" -c "insert into tl_q select g, g from generate_series(1, 5) g" -c "vacuum analyze tl_q"
hints:
  - 'Wait for each stage by counting rows in pg_locks for the table - one granted, then one not granted, then two not granted.'
  - 'Cancel only the strongest request by adding the mode to the where clause of the cancelling query.'
  - 'The third session is finished when its output file is no longer empty.'
solution: |
  cd /home/learner/lab/tl-lab/two
  rm -f during.txt
  ( psql -q -c "begin" -c "select count(*) from tl_q" -c "select pg_sleep(60)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_q'::regclass and granted and mode = 'AccessShareLock'")" = "1" ] && break; sleep 0.1; done
  ( psql -q -c "alter table tl_q add column z int" > /dev/null 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_q'::regclass and not granted")" = "1" ] && break; sleep 0.1; done
  ( psql -q -tAc "select count(*) from tl_q" > during.txt 2>&1 ) & for i in $(seq 1 300); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_q'::regclass and not granted")" = "2" ] && break; sleep 0.1; done
  psql -tA -F'|' -c "select mode, granted from pg_locks where relation = 'tl_q'::regclass order by granted desc, mode" > locks.txt
  wc -c < during.txt | tr -d ' ' > waiting.txt
  psql -tAc "select count(*) from (select pg_cancel_backend(pid) from pg_locks where relation = 'tl_q'::regclass and not granted and mode = 'AccessExclusiveLock') x" > /dev/null
  for i in $(seq 1 300); do [ -s during.txt ] && break; sleep 0.1; done
  cp during.txt after.txt
  psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_q'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_q'::regclass")" = "0" ] && break; sleep 0.1; done; wait
  psql -tAc "select count(*) from pg_attribute where attrelid = 'tl_q'::regclass and attname = 'z'" > column.txt
checks:
  - name: One lock granted and two waiting, one of which conflicts with nothing
    run: cd /home/learner/lab/tl-lab/two && test -s locks.txt && cat locks.txt
    expect: |
      AccessShareLock|t
      AccessExclusiveLock|f
      AccessShareLock|f
  - name: The new reader had returned nothing at all
    run: cd /home/learner/lab/tl-lab/two && test -s waiting.txt && cat waiting.txt
    expect: |
      0
  - name: And it answered the instant the migration gave up
    run: cd /home/learner/lab/tl-lab/two && test -s after.txt && cat after.txt
    expect: |
      5
  - name: The cancelled migration added nothing
    run: cd /home/learner/lab/tl-lab/two && test -s column.txt && cat column.txt
    expect: |
      0
```

```task
id: xt-refuse-and-bound
title: Refuse, bound, and count
goal: |
  Work in `/home/learner/lab/tl-lab/three`. The table `tl_r (id int primary key, n int)` holds five
  rows and the table `tl_s (id int primary key, n int)` holds twenty thousand.

  Record in `unlock.txt` the first line of what an attempt to unlock `tl_r` produces.

  Then start a background session holding `tl_r` in access exclusive mode. While it holds, record in
  `nowait.txt` every line beginning with BEGIN, ERROR or ROLLBACK from a session that opens a
  transaction, asks for the weakest lock there is on that table without waiting, and commits. Then
  record in `timeout.txt` the first line of what a plain count of the rows produces in a session whose
  lock timeout is one second.

  Then end the holder, and with nothing held, open a transaction in the background that adds one to
  every row of `tl_s` and stays open. While it does, record in `locks.txt` one pipe-separated line per
  kind of lock that session holds, of the lock type, the mode and the count, ordered by type and then
  mode, counting only locks on `tl_s` itself and locks that name no relation at all.
folder: /home/learner/lab/tl-lab/three
setup: |
  mkdir -p /home/learner/lab/tl-lab/three
  rm -f /home/learner/lab/tl-lab/three/*.txt
  psql -q -c "drop table if exists tl_r" -c "drop table if exists tl_s" 2>/dev/null
  psql -q -c "create table tl_r (id int primary key, n int)" -c "insert into tl_r select g, g from generate_series(1, 5) g" -c "create table tl_s (id int primary key, n int)" -c "insert into tl_s select g, g from generate_series(1, 20000) g" -c "vacuum analyze tl_r" -c "vacuum analyze tl_s"
hints:
  - 'The impatient form is the word NOWAIT at the end of the LOCK statement, and its error aborts the transaction like any other.'
  - 'Set the limit with a set command as its own psql option, before the statement that has to wait.'
  - 'A writing transaction is in place once pg_locks has a transactionid lock belonging to another client backend.'
solution: |
  cd /home/learner/lab/tl-lab/three
  psql -c "unlock table tl_r" 2>&1 | head -1 > unlock.txt
  ( psql -q -c "begin" -c "lock table tl_r in access exclusive mode" -c "select pg_sleep(60)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_r'::regclass and granted")" = "1" ] && break; sleep 0.1; done
  psql -c "begin" -c "lock table tl_r in access share mode nowait" -c "commit" 2>&1 | grep -E "^(BEGIN|ERROR|ROLLBACK)" > nowait.txt
  psql -q -c "set lock_timeout = '1s'" -c "select count(*) from tl_r" 2>&1 | head -1 > timeout.txt
  psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_r'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_r'::regclass")" = "0" ] && break; sleep 0.1; done; wait
  ( psql -q -c "begin" -c "update tl_s set n = n + 1" -c "select pg_sleep(30)" -c "commit" > /dev/null 2>&1 ) & for i in $(seq 1 400); do [ "$(psql -tAc "select count(*) from pg_locks l join pg_stat_activity a using (pid) where l.locktype = 'transactionid' and a.pid <> pg_backend_pid() and a.backend_type = 'client backend'")" = "1" ] && break; sleep 0.1; done
  psql -tA -F'|' -c "select locktype, mode, count(*) from pg_locks l where l.pid <> pg_backend_pid() and (l.relation = 'tl_s'::regclass or l.relation is null) group by locktype, mode order by locktype, mode" > locks.txt
  psql -tAc "select pg_terminate_backend(pid) from pg_locks where relation = 'tl_s'::regclass and granted" > /dev/null; for i in $(seq 1 200); do [ "$(psql -tAc "select count(*) from pg_locks where relation = 'tl_s'::regclass")" = "0" ] && break; sleep 0.1; done; wait
checks:
  - name: There is no command for giving a lock back
    run: cd /home/learner/lab/tl-lab/three && test -s unlock.txt && cat unlock.txt
    expect: |
      ERROR:  syntax error at or near "unlock"
  - name: The weakest lock, refused on the spot, with the transaction gone
    run: cd /home/learner/lab/tl-lab/three && test -s nowait.txt && cat nowait.txt
    expect: |
      BEGIN
      ERROR:  could not obtain lock on relation "tl_r"
      ROLLBACK
  - name: A plain count gave up after its second
    run: cd /home/learner/lab/tl-lab/three && test -s timeout.txt && cat timeout.txt
    expect: |
      ERROR:  canceling statement due to lock timeout
  - name: Twenty thousand changed rows, three locks
    run: cd /home/learner/lab/tl-lab/three && test -s locks.txt && cat locks.txt
    expect: |
      relation|RowExclusiveLock|1
      transactionid|ExclusiveLock|1
      virtualxid|ExclusiveLock|1
```
