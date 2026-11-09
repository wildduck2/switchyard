---
id: lost-updates
title: "Lost updates"
summary: "A lost update is the failure with no error message. Two sessions read the same row, each works out a new value from what it read, each writes it, and both are told their write succeeded - and one of the two changes is simply gone. This lesson loses an update on purpose, ten times over, and then prevents it four ways - by letting the server do the arithmetic, by locking the row before reading it, by making the write conditional on the value that was read, and by raising the isolation level until the server refuses. It finishes with the case where none of the row-based fixes apply, and with the same loss and the same fixes in MySQL and SQLite."
minutes: 50
objectives:
  - Lose an update with a read-modify-write and show that both writes reported success
  - Prevent it by doing the arithmetic in the statement, and explain the re-read that makes that safe
  - Prevent it with a locking read, and see what the lock looks like from another session
  - Prevent it with a conditional write, and detect the loss from the command tag
  - Prevent it by raising the level, and recognise the error as the same failure reported instead of hidden
  - Use an advisory lock when there is no single row to lock
  - Reproduce the loss and two of the fixes in MySQL and SQLite
sources:
  - title: "PostgreSQL read committed isolation level"
    url: https://www.postgresql.org/docs/18/transaction-iso.html#XACT-READ-COMMITTED
  - title: "PostgreSQL SELECT FOR UPDATE"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-FOR-UPDATE-SHARE
resources:
  - kind: reference
    title: "PostgreSQL advisory lock functions"
    url: https://www.postgresql.org/docs/18/functions-admin.html#FUNCTIONS-ADVISORY-LOCKS
  - kind: reference
    title: "psql meta-commands"
    url: https://www.postgresql.org/docs/18/app-psql.html#APP-PSQL-META-COMMANDS
  - kind: reference
    title: "MySQL locking reads"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html
  - kind: reference
    title: "SQLite transactions"
    url: https://www.sqlite.org/lang_transaction.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every failure in this module so far has announced itself. A non-repeatable read gives you two different answers and you can see both. A serialization failure arrives as an error with a code and a hint. The lost update is different: it is the one concurrency failure whose entire symptom is a number being wrong later.

The shape is three steps that any application performs without thinking. Read a value. Work out a new value from it. Write the new value back. Put two of those side by side and the second write is computed from a value the first write has already replaced, so the first change is overwritten by a write that never knew about it. Nothing errors. Both sessions are told the update succeeded, and both are telling the truth - one row was updated, twice.

This lesson does it on purpose and then prevents it four separate ways. The four are not interchangeable and the last section of the lesson is about choosing between them, because they differ in how many round trips they need, in whether they make writers queue, in whether the application has to handle a failure, and in whether they work at all when the new value depends on more than one row.

## Losing one

A counter, starting at zero.

```console runnable
$ mkdir -p /home/learner/lab/lu-lab && cd /home/learner/lab/lu-lab && rm -f *.log *.sql *.txt d1 i1 lu.db lu.db-wal lu.db-shm && psql -q -c "DROP TABLE IF EXISTS lu_c" 2>/dev/null; mysql learner -N -B -e "drop table if exists lu_m" 2>/dev/null; echo ready
ready
```

```console runnable
$ psql -q -c "create table lu_c (id int primary key, v int)" -c "insert into lu_c values (1, 0)" && psql -tAc "select v from lu_c where id = 1"
0
```

Two sessions, each of which reads the counter and then writes one. Writing the literal one stands in for the arithmetic an application would do - both sessions read zero, both work out that the new value is one, and both write it. The sleeps are there so the two reads happen before either write.

```console runnable
$ ((printf "BEGIN;\nselect v from lu_c where id = 1;\n"; sleep 4; printf "update lu_c set v = 1 where id = 1;\nCOMMIT;\n") | psql -tA > l1.log 2>&1) &
$ ((printf "BEGIN;\nselect v from lu_c where id = 1;\n"; sleep 8; printf "update lu_c set v = 1 where id = 1;\nCOMMIT;\n") | psql -tA > l2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

```console runnable
$ wait; cat l1.log
BEGIN
0
UPDATE 1
COMMIT
```

```console runnable
$ cat l2.log
BEGIN
0
UPDATE 1
COMMIT
```

Two transactions, both successful, with identical logs. Each read zero, each updated one row, each committed. There is no error anywhere, no lock wait worth noticing, and nothing in the server log.

```console runnable
$ psql -tAc "select v from lu_c where id = 1"
1
```

Two increments, one effect. This is the failure, and notice how little there is to find afterwards. The counter is wrong by one and the only evidence that anything happened is that you know two requests were served.

## Losing nine

The two-session version makes the mechanism visible. The ten-session version makes the scale of it visible. Here the arithmetic really is done outside the database - the shell reads the value into a variable, computes the next one and writes it back.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && for i in 1 2 3 4 5 6 7 8 9 10; do (V=$(psql -tAc "select v from lu_c where id = 1"); sleep 2; psql -q -c "update lu_c set v = $((V + 1)) where id = 1") & done; wait; psql -tAc "select v from lu_c where id = 1"
1
```

Ten increments, one effect. The two-second pause is what makes this certain rather than likely - it guarantees all ten reads finish before the first write starts, so all ten read zero and all ten write one. Without the pause the result would be some number between one and ten, which is the realistic version and the harder one to debug, because the counter is wrong by a different amount every time and nothing reproduces.

Keep that in mind for the rest of the lesson. The pauses in these demonstrations are not part of the problem. They only remove the timing luck, so the same thing happens on every run.

## Fix one, the arithmetic in the statement

The simplest fix is to stop reading the value at all. Write the new value as an expression over the old one and let the server evaluate it.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && for i in 1 2 3 4 5 6 7 8 9 10; do (sleep 1; psql -q -c "update lu_c set v = v + 1 where id = 1") & done; wait; psql -tAc "select v from lu_c where id = 1"
10
```

Ten increments, ten effects, with no transaction block, no isolation level and no retry. One statement, one round trip, and the counter is right.

The reason this works is the mechanism from the read committed lesson, and it is worth restating because it is the foundation of two of the four fixes. When an UPDATE reaches a row another transaction has locked, it waits. When that transaction commits, the waiting statement does not continue with the version it had planned to update - it fetches the new version of the row, re-applies the WHERE clause to it, and evaluates the SET expressions against it. So the second of two concurrent increments reads the value the first one wrote, even at the default isolation level, because the read happens after the wait rather than before it.

That is visible directly. One transaction increments the counter and holds the row for four seconds without committing.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN;\nupdate lu_c set v = v + 1 where id = 1 returning v;\n"; sleep 4; printf "COMMIT;\n") | psql -tA > m1.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); psql -tAc "update lu_c set v = v + 1 where id = 1 returning v"; T1=$(date +%s); echo "it waited at least three seconds: $((T1 - T0 >= 3))"
2
UPDATE 1
it waited at least three seconds: 1
```

The second statement waited for the first to commit and then returned two. It was planned against a row holding zero and it computed its answer from a row holding one.

```console runnable
$ wait; cat m1.log
BEGIN
1
UPDATE 1
COMMIT
```

```console runnable
$ psql -tAc "select v from lu_c where id = 1"
2
```

The RETURNING clause is the other half of this fix. An application that needs to know the value it just wrote - a sequence number, a remaining balance, a decremented stock level - gets it from the statement that wrote it, in the same round trip, with no separate read to go stale. An increment written as one statement with RETURNING is correct at every isolation level and needs no retry logic at all, and it is the right answer whenever the new value can be written as an expression over the old one.

## When the new value is not arithmetic

Plenty of updates cannot be written that way. The new value comes from parsing something, from a decision made in application code, from another service, or from a rule too involved to express in SQL. Then the value genuinely has to travel to the client and back, and the loss returns.

To show that honestly, the read has to end up somewhere outside the server. The psql meta-command that does it is `\gset`, which takes the single row a query returned and stores its columns in client-side variables, which later statements use with a colon prefix. That makes the round trip real: the value is read by the client, held by the client, and sent back by the client.

```console runnable
$ printf '%s\n' 'BEGIN;' 'select v as cur from lu_c where id = 1 \gset' 'select pg_sleep(1);' 'update lu_c set v = :cur + 1 where id = 1;' 'COMMIT;' > rmw-nolock.sql && cat rmw-nolock.sql
BEGIN;
select v as cur from lu_c where id = 1 \gset
select pg_sleep(1);
update lu_c set v = :cur + 1 where id = 1;
COMMIT;
```

Note that the query carrying `\gset` ends with the meta-command rather than with a semicolon, and that the sleep in the middle is only there to make the race certain. Ten of these at once.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && for i in 1 2 3 4 5 6 7 8 9 10; do (psql -q -tA -f rmw-nolock.sql > /dev/null 2>&1) & done; wait; psql -tAc "select v from lu_c where id = 1"
1
```

One, again. Wrapping the read and the write in a transaction changed nothing, which is the point made in the read committed lesson and worth making twice: the problem is not atomicity. Each of those ten transactions was atomic. Nine of them were atomically wrong.

## Fix two, lock the row before reading it

If the value has to be read by the client, then the row must not be allowed to change between the read and the write. That is exactly what a locking read is for. Add two words to the select.

```console runnable
$ printf '%s\n' 'BEGIN;' 'select v as cur from lu_c where id = 1 for update \gset' 'update lu_c set v = :cur + 1 where id = 1;' 'COMMIT;' > rmw.sql && cat rmw.sql
BEGIN;
select v as cur from lu_c where id = 1 for update \gset
update lu_c set v = :cur + 1 where id = 1;
COMMIT;
```

The sleep is gone because it is no longer needed to prove anything - the lock, not the timing, decides the outcome.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && for i in 1 2 3 4 5 6 7 8 9 10; do (psql -q -tA -f rmw.sql > /dev/null 2>&1) & done; wait; psql -tAc "select v from lu_c where id = 1"
10
```

Ten out of ten, with the arithmetic done by the client. FOR UPDATE makes the read behave like a write as far as locking is concerned: it takes the same row lock an UPDATE would, so the second session's read waits for the first session's transaction to end, and then reads the row as it now is rather than as it was. The lock is held until the transaction ends, which is why the read and the write have to be in the same transaction - a locking read followed by a COMMIT and then a separate UPDATE protects nothing, because the lock is released by the commit.

## The lock, from the other side

A locking read is visible in the locks view, and what it shows is not quite what people expect.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN;\nselect v from lu_c where id = 1 for update;\n"; sleep 4; printf "update lu_c set v = 1 where id = 1;\nCOMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select locktype, mode, granted from pg_locks where relation = 'lu_c'::regclass order by mode"
relation|RowShareLock|t
```

One row, on the table rather than on the row. RowShareLock is the table-level mode a locking read takes, and its job is to conflict with the modes that DDL takes, so that nobody drops or rewrites the table underneath a session that is about to write to it. The actual row lock is not in this view at all - it lives in the row itself, in the same header field the row versions use, which is why a table with a million locked rows costs the lock manager nothing. There is more about the table-level modes and what they conflict with in [[locking]].

The effect of the row lock shows up as a wait. This session asks for the same row.

```console runnable
$ T0=$(date +%s); psql -tAc "select v from lu_c where id = 1 for update"; T1=$(date +%s); echo "it waited at least three seconds: $((T1 - T0 >= 3))"
1
it waited at least three seconds: 1
```

It waited, and then returned one rather than zero. A locking read is a read that waits for the current value, which is the whole of what makes it a fix for this problem.

```console runnable
$ wait; psql -tAc "select v from lu_c where id = 1"
1
```

A plain SELECT of the same row during that wait would have returned zero immediately, as the read committed lesson showed. The difference between the two reads is not what they are allowed to see - it is whether they are prepared to wait for it.

## Fix three, make the write conditional

The locking read is pessimistic: it assumes a conflict and pays for a wait on every request, whether or not anyone else is there. The optimistic alternative assumes there is no conflict, and makes the write refuse to apply if there was one.

The implementation is one extra condition in the WHERE clause, naming the value that was read.

```console runnable
$ printf '%s\n' 'BEGIN;' 'select v as cur from lu_c where id = 1 \gset' 'select pg_sleep(1);' 'update lu_c set v = :cur + 1 where id = 1 and v = :cur;' 'COMMIT;' > cas.sql && cat cas.sql
BEGIN;
select v as cur from lu_c where id = 1 \gset
select pg_sleep(1);
update lu_c set v = :cur + 1 where id = 1 and v = :cur;
COMMIT;
```

The read takes no lock, so all five of these read zero. Each then tries to write one, but only on the condition that the row still holds zero.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && for i in 1 2 3 4 5; do (psql -tA -f cas.sql > cas$i.log 2>&1) & done; wait; cat cas1.log cas2.log cas3.log cas4.log cas5.log | grep -c "^UPDATE 1"
1
```

```console runnable
$ cat cas1.log cas2.log cas3.log cas4.log cas5.log | grep -c "^UPDATE 0"
4
```

One session updated a row and four updated nothing. That is the same loss as before - the counter will still read one - with one crucial difference: the four that lost were told so. UPDATE 0 is the detection. The re-read that fix one relies on is doing the work here too: each of the four waited for the winner, fetched the new version of the row, applied the WHERE clause to it, found that v was no longer zero, and matched nothing.

```console runnable
$ psql -tAc "select v from lu_c where id = 1"
1
```

A command tag nobody checks is not a fix, so the condition has to be paired with a loop. Each worker below retries until its update reports one row, with a bound so that a genuine problem surfaces instead of spinning for ever.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && for i in 1 2 3 4 5; do (n=0; until psql -tA -f cas.sql 2>/dev/null | grep -qx "UPDATE 1"; do n=$((n + 1)); if [ $n -ge 20 ]; then break; fi; done) & done; wait; psql -tAc "select v from lu_c where id = 1"
5
```

Five out of five, no locks waited on, and no transaction cancelled. This is the pattern behind every version column in every object-relational mapper. The column is usually called version or lock_version rather than being the value itself, and it is incremented by every write, so the condition is on the version instead of on the data - which matters when the data is a long text column or when several columns change at once. The mechanism is identical: read the version, send it back with the write, and treat zero affected rows as somebody else got there first.

## Fix four, let the server report it

The fourth fix changes nothing about the application's SQL. It raises the isolation level, and the loss becomes an error.

```console runnable
$ printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from lu_c where id = 1 \gset' 'select pg_sleep(1);' 'update lu_c set v = :cur + 1 where id = 1;' 'COMMIT;' > rr.sql && cat rr.sql
BEGIN ISOLATION LEVEL REPEATABLE READ;
select v as cur from lu_c where id = 1 \gset
select pg_sleep(1);
update lu_c set v = :cur + 1 where id = 1;
COMMIT;
```

That is the losing script from earlier with one extra clause on the BEGIN. No condition in the WHERE, no lock on the read.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && for i in 1 2 3 4 5; do (psql -tA -f rr.sql > rr$i.log 2>&1) & done; wait; cat rr1.log rr2.log rr3.log rr4.log rr5.log | grep -c "could not serialize access due to concurrent update"
4
```

```console runnable
$ cat rr1.log rr2.log rr3.log rr4.log rr5.log | grep -m1 "ERROR"
psql:rr.sql:4: ERROR:  could not serialize access due to concurrent update
```

Four of the five failed, on line four of the script, which is the update. The prefix on the error line is psql telling you which script and which line raised it, which is worth recognising when errors come out of a file rather than an interactive session.

```console runnable
$ psql -tAc "select v from lu_c where id = 1"
1
```

The counter still reads one, because this fix does not make the loss not happen - it makes the loss be reported. At repeatable read, a transaction whose write lands on a row that changed after its snapshot was taken is refused rather than allowed to overwrite, which is precisely the lost update turned into an error. What the application does with that error is the retry loop from the previous two lessons, and the end state after retrying is the same five as the conditional write produced.

So the choice between fix three and fix four is not really about correctness, since both end up as a loop. It is about where the check lives. The conditional write puts it in your SQL and works at the default level, so it costs nothing when nobody is contending and it protects exactly the one statement you wrote it on. The isolation level puts it in the server and protects every write in the transaction without anybody having to remember, at the cost of holding a snapshot and of a failure mode that arrives as an exception.

## When there is no row to lock

All three of the first fixes assume there is a single row that represents the thing being changed. Often there is not. The new value depends on an aggregate over many rows, or on rows in another table, or the work is inserting a row whose validity depends on what else is there - and then there is no row to lock and no column to compare, because the thing that changed is a set.

The general-purpose tool for that is an advisory lock: a lock on a number of your choosing, with no table or row behind it, which the server will hand to exactly one transaction at a time.

```console runnable
$ printf '%s\n' 'BEGIN;' 'select pg_advisory_xact_lock(42);' 'select v as cur from lu_c where id = 1 \gset' 'update lu_c set v = :cur + 1 where id = 1;' 'COMMIT;' > adv.sql && cat adv.sql
BEGIN;
select pg_advisory_xact_lock(42);
select v as cur from lu_c where id = 1 \gset
update lu_c set v = :cur + 1 where id = 1;
COMMIT;
```

The read is the unlocked, losing read from earlier. Nothing about it has changed.

```console runnable
$ psql -q -c "update lu_c set v = 0 where id = 1" && for i in 1 2 3 4 5 6 7 8 9 10; do (psql -q -tA -f adv.sql > /dev/null 2>&1) & done; wait; psql -tAc "select v from lu_c where id = 1"
10
```

Ten out of ten. The lock is on the number forty-two, which means nothing to the server and everything to the application - it is the application's agreement with itself that only one transaction at a time runs this particular piece of logic. The transaction-scoped form used here is released by the commit or rollback, with no way to leak it, which is the form to prefer; the session-scoped variants have to be released explicitly and outlive any transaction.

It is an ordinary lock in the locks view.

```console runnable
$ ((printf "BEGIN;\nselect pg_advisory_xact_lock(42);\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where locktype = 'advisory'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select locktype, objid, mode, granted from pg_locks where locktype = 'advisory'"
advisory|42|ExclusiveLock|t
```

```console runnable
$ wait; psql -tAc "select count(*) from pg_locks where locktype = 'advisory'"
0
```

The locktype says advisory, the object id is the number you chose, and the mode is exclusive. It blocks, it deadlocks, it appears in lock waits, and it is subject to lock_timeout like anything else. The cost of using one is that it serialises everything that agrees to take it, including requests that would never have touched the same rows, so the number should be as specific as the logic allows - derived from the account id rather than from the table.

## Which one to use

Four fixes, and they are genuinely different.

The arithmetic in the statement is the best answer whenever it applies. One round trip, no retry logic, correct at every isolation level, and RETURNING gives the application the new value. Reach for it first, and notice that it covers more cases than it looks - a decrement with a floor, a conditional transition, and a running total are all expressions.

The locking read is for when the new value has to be computed by the client. It costs a wait under contention and nothing otherwise, it needs no error handling, and it makes the writers for one row strictly sequential. Its failure mode is queueing, so the row everyone wants becomes the bottleneck, and a long transaction holding the lock blocks everybody behind it.

The conditional write is for when waiting is worse than retrying - a row that is read often, written rarely, and where a wait would tie up a connection. It costs nothing when there is no conflict and a whole extra attempt when there is, and it fails by doing nothing, which means forgetting to check the affected row count turns it silently back into a lost update.

The isolation level is for when you would rather the server enforced this than trust every statement to be written correctly. It protects writes nobody thought about, which is its real value, and the price is a held snapshot, a retry loop, and application code that has to treat one SQLSTATE as a routine event.

And the advisory lock is for the cases where none of the other three have anything to hold on to.

## MySQL loses it the same way

The loss is not a PostgreSQL property. It is a property of reading a value, computing with it and writing it back.

```console runnable
$ mysql learner -N -B -e "create table lu_m (id int primary key, v int) engine=innodb; insert into lu_m values (1, 0)" && echo created
created
```

```console runnable
$ ((printf "begin;\nselect v from lu_m where id = 1;\n"; sleep 4; printf "update lu_m set v = 1 where id = 1;\ncommit;\n") | mysql learner -N -B > q1.log 2>&1) &
$ ((printf "begin;\nselect v from lu_m where id = 1;\n"; sleep 8; printf "update lu_m set v = 1 where id = 1;\ncommit;\n") | mysql learner -N -B > q2.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 2; do sleep 0.1; done; echo "both have read"
both have read
```

The readiness poll is the InnoDB transactions table, which has one row per open transaction, so two rows means both sessions have begun and read.

```console runnable
$ wait; cat q1.log
0
```

```console runnable
$ cat q2.log
0
```

Both read zero. In this batch mode the update and the commit print nothing at all, so the logs hold only the reads, which is itself worth noting - a successful write in a MySQL batch script is silent.

```console runnable
$ mysql learner -N -B -e "select v from lu_m where id = 1"
1
```

The same loss. And the first fix works identically.

```console runnable
$ mysql learner -N -B -e "update lu_m set v = 0 where id = 1" && for i in 1 2 3 4 5 6 7 8 9 10; do (sleep 1; mysql learner -N -B -e "update lu_m set v = v + 1 where id = 1") & done; wait; mysql learner -N -B -e "select v from lu_m where id = 1"
10
```

So does the second.

```console runnable
$ mysql learner -N -B -e "update lu_m set v = 0 where id = 1" && echo reset
reset
```

```console runnable
$ ((printf "begin;\nselect v from lu_m where id = 1 for update;\n"; sleep 4; printf "update lu_m set v = 1 where id = 1;\ncommit;\n") | mysql learner -N -B > r1.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); mysql learner -N -B -e "begin; select v from lu_m where id = 1 for update; commit;"; T1=$(date +%s); echo "it waited at least three seconds: $((T1 - T0 >= 3))"
1
it waited at least three seconds: 1
```

```console runnable
$ wait; mysql learner -N -B -e "select v from lu_m where id = 1"
1
```

A locking read that waits and then returns the current value, exactly as in PostgreSQL. The conditional write works too, and the affected row count comes from a function rather than from a command tag.

```console runnable
$ mysql learner -N -B -e "update lu_m set v = 0 where id = 1; update lu_m set v = 1 where id = 1 and v = 0; select row_count(); update lu_m set v = 2 where id = 1 and v = 0; select row_count();"
1
0
```

One, then zero. The second conditional update matched nothing because the first had already changed the value, which is the detection a retry loop keys on.

What does not carry over is the fourth fix. MySQL's REPEATABLE READ does not refuse a write to a row that changed after the snapshot - as the repeatable read lesson showed, it reads the latest committed version for the write and carries on without an error. So on MySQL the fourth fix is not available at REPEATABLE READ, and the choice is between the first three, or SERIALIZABLE with its locking reads and its deadlocks.

## SQLite loses it too

One writer at a time is not the same thing as one reader-modifier-writer at a time.

```console runnable
$ sqlite3 lu.db "pragma journal_mode=wal; create table c (id int primary key, v int); insert into c values (1, 0);"
wal
```

```console runnable
$ for i in 1 2; do (V=$(sqlite3 lu.db "select v from c where id = 1"); sleep 2; sqlite3 -cmd ".timeout 5000" lu.db "update c set v = $((V + 1)) where id = 1") & done; wait; sqlite3 lu.db "select v from c where id = 1"
1
```

Two increments, one effect, in a database that only ever has one writer. Both reads were in their own connection, both finished before either write began, and the writes queued politely and wrote the same value. The timeout setting makes the second writer wait for the first rather than failing, which is what makes this a clean loss rather than an error.

The first fix works here as well.

```console runnable
$ sqlite3 lu.db "update c set v = 0 where id = 1" && for i in 1 2 3 4 5; do (sleep 1; sqlite3 -cmd ".timeout 5000" lu.db "update c set v = v + 1 where id = 1") & done; wait; sqlite3 lu.db "select v from c where id = 1"
5
```

Five out of five. Each statement is its own transaction, each takes the write lock in turn, and each reads the current value as part of writing it.

The locking read has no equivalent, because SQLite has no FOR UPDATE. What it has instead is a choice of how a transaction starts. The default is deferred, which means the transaction takes no lock until its first statement needs one - so a transaction that reads and then writes starts as a reader and tries to become a writer later. In write-ahead logging mode that is exactly the situation that cannot be allowed.

```console runnable
$ sqlite3 lu.db "update c set v = 0 where id = 1" && echo reset
reset
```

```console runnable
$ ((printf "begin;\nselect v from c where id = 1;\n.system touch d1\n.system sleep 3\nupdate c set v = v + 1 where id = 1;\ncommit;\n") | sqlite3 -cmd ".timeout 5000" lu.db > def1.log 2>&1) &
$ until [ -f d1 ]; do sleep 0.1; done; printf "begin;\nselect v from c where id = 1;\nupdate c set v = v + 1 where id = 1;\ncommit;\n" | sqlite3 -cmd ".timeout 5000" lu.db
0
```

The background script reads, touches a file to say it has read, and sleeps. This session then reads zero, writes one and commits while the other is still sleeping.

```console runnable
$ wait; cat def1.log
0
Runtime error near line 5: database is locked (5)
```

```console runnable
$ sqlite3 lu.db "select v from c where id = 1"
1
```

The sleeping transaction woke up, tried to write, and was refused. Its snapshot was taken before the other commit, so letting it write would mean overwriting a change it cannot see - which is the lost update, and SQLite declines to perform it. The timeout did not help, because waiting cannot make a snapshot current. There is no error code for this beyond the one SQLite uses for every write refusal, and the only recovery is to roll back and run the whole thing again.

The fix is to say up front that this transaction intends to write.

```console runnable
$ sqlite3 lu.db "update c set v = 0 where id = 1" && echo reset
reset
```

```console runnable
$ ((printf "begin immediate;\n.system touch i1\nselect v from c where id = 1;\n.system sleep 3\nupdate c set v = v + 1 where id = 1;\ncommit;\n") | sqlite3 -cmd ".timeout 9000" lu.db > imm1.log 2>&1) &
$ until [ -f i1 ]; do sleep 0.1; done; T0=$(date +%s); printf "begin immediate;\nselect v from c where id = 1;\nupdate c set v = v + 1 where id = 1;\ncommit;\n" | sqlite3 -cmd ".timeout 9000" lu.db; T1=$(date +%s); echo "it waited at least two seconds: $((T1 - T0 >= 2))"
1
it waited at least two seconds: 1
```

```console runnable
$ wait; cat imm1.log
0
```

```console runnable
$ sqlite3 lu.db "select v from c where id = 1"
2
```

BEGIN IMMEDIATE takes the write lock at the beginning rather than at the first write, so the second transaction blocked before its read, waited for the timeout to be worth having, and then read one rather than zero. Both increments landed and the counter is two. That is the same trade the locking read makes in the other two engines: pay for a wait at the start, and never have to handle a conflict.

The rule for SQLite is short enough to memorise. A transaction that will write should begin with BEGIN IMMEDIATE and should set a busy timeout, and a transaction that only reads should not. Code that uses the default deferred form for read-modify-write will work perfectly in testing with one connection and fail under concurrency with a message about the database being locked, which is the single most common SQLite complaint there is.

```quiz
id: lu-what-is-lost
question: "Two sessions read a counter holding zero, both write one, and both commit successfully. What was lost?"
options:
  - text: One of the two increments, with no error anywhere and both sessions told their update succeeded
    correct: true
  - text: The first write, which was rolled back when the second one arrived
    correct: false
  - text: Nothing was lost - the final value of one is correct for two concurrent increments of a counter at zero
    correct: false
  - text: The second write, which was discarded because its snapshot was out of date
    correct: false
explain: "Both updates really did update one row, and both reported so. The loss is that the second write was computed from a value the first had already replaced, so the first change is gone. The only symptom is that the counter is wrong later."
```

```quiz
id: lu-why-the-expression-works
question: "Why is an update written as set v = v + 1 safe against this at the default isolation level?"
options:
  - text: When it waits for another transaction's lock, it re-fetches the new version of the row and evaluates the expression against that
    correct: true
  - text: Because the whole statement runs inside an implicit transaction, which makes it atomic
    correct: false
  - text: Because an expression over a column is evaluated before any other transaction can commit
    correct: false
  - text: Because the server takes a table-level lock for the duration of any update with an expression in it
    correct: false
explain: "The re-read after the lock wait is the mechanism. The statement was planned against the old version and computes its answer from the new one. That is also why the same arithmetic done in the application is not safe - there is no re-read there."
```

```quiz
id: lu-transaction-is-not-enough
question: "A read-modify-write is wrapped in BEGIN and COMMIT at read committed, and the update still loses. Why does the transaction not help?"
options:
  - text: The problem is not atomicity - each transaction is atomic and the losing ones are atomically wrong
    correct: true
  - text: The transaction only protects statements that write, and the read was a select
    correct: false
  - text: BEGIN does not take a snapshot, so the read inside the transaction is unprotected
    correct: false
  - text: The commit of the second transaction silently rolls back the first one
    correct: false
explain: "Atomicity says all of a transaction's statements take effect or none do, and that held. Nothing in it says the value a statement read is still current when a later statement writes it. That needs a lock, a condition, or a stronger isolation level."
```

```quiz
id: lu-for-update-lock
question: "A session runs SELECT ... FOR UPDATE on one row and stays in its transaction. What does pg_locks show for that table?"
options:
  - text: One relation-level RowShareLock; the row lock itself lives in the row header and is not in the view
    correct: true
  - text: One row-level lock per locked row, with locktype tuple
    correct: false
  - text: A RowExclusiveLock, the same mode an update takes
    correct: false
  - text: Nothing, because a select never appears in the locks view
    correct: false
explain: "The table-level mode exists to conflict with DDL, so that nobody rewrites the table underneath a session about to write. Keeping the row locks in the rows themselves is why locking a million rows costs the lock manager nothing."
```

```quiz
id: lu-locking-read-scope
question: "A worker runs BEGIN, then SELECT ... FOR UPDATE, then COMMIT, and then sends the UPDATE computed from what it read. Is it protected?"
options:
  - text: No - the commit released the lock, so the row can change before the update arrives
    correct: true
  - text: Yes - FOR UPDATE marks the row until the next update from the same session
    correct: false
  - text: Yes, provided the update carries the same WHERE clause as the locking read
    correct: false
  - text: No, because FOR UPDATE outside an explicit transaction is an error
    correct: false
explain: "A row lock lives until the end of the transaction that took it and no longer. The read and the write have to be inside the same transaction for the lock to cover the gap between them."
```

```quiz
id: lu-conditional-write
question: "Five workers read zero and then run update ... set v = 1 where id = 1 and v = 0. What do they report?"
options:
  - text: One reports UPDATE 1 and four report UPDATE 0, having waited for the winner and then re-applied the condition
    correct: true
  - text: All five report UPDATE 1, since each matched the row when it was planned
    correct: false
  - text: One reports UPDATE 1 and four raise a serialization failure
    correct: false
  - text: All five report UPDATE 0, since the condition was evaluated against the value after all the writes
    correct: false
explain: "The same re-read that makes the arithmetic fix work is doing the detection here. Each loser fetched the new version, applied the WHERE clause to it and matched nothing. The command tag is the signal, and code that does not check it has turned the fix back into a silent loss."
```

```quiz
id: lu-raise-the-level
question: "The losing read-modify-write is run at repeatable read instead of read committed. What changes?"
options:
  - text: The loss becomes an error - four of five transactions are refused with SQLSTATE 40001 instead of overwriting
    correct: true
  - text: All five succeed, because each transaction holds its own snapshot and they no longer interfere
    correct: false
  - text: The writes queue, so each one reads the previous value and the counter ends up correct
    correct: false
  - text: Nothing changes, since the isolation level governs reads and this is a write problem
    correct: false
explain: "Refusing to overwrite a row that changed after the snapshot was taken is the lost update turned into an error. The end state after retrying is the same as the conditional write produces; what the level buys is that it protects writes nobody wrote a condition for."
```

```quiz
id: lu-advisory
question: "The new value depends on an aggregate over many rows, so there is no single row to lock and no column to compare. What is left?"
options:
  - text: An advisory lock on a number the application chooses, taken by every transaction that runs that logic
    correct: true
  - text: A locking read on the aggregate query, which locks every row it touched
    correct: false
  - text: Nothing at read committed - the only option is to lock the whole table
    correct: false
  - text: A conditional write whose condition repeats the aggregate, which the server evaluates atomically
    correct: false
explain: "The transaction-scoped form is released by the commit or rollback and cannot leak. The cost is that it serialises every transaction that agrees to take it, so the number should be as specific as the logic allows - derived from the account rather than from the table."
```

```quiz
id: lu-sqlite-deferred
question: "A SQLite transaction in WAL mode begins with BEGIN, reads a row, and tries to update it after another connection has committed to that table. What happens?"
options:
  - text: The write is refused with a database is locked error, and no busy timeout helps
    correct: true
  - text: The write waits for the busy timeout and then succeeds against the current value
    correct: false
  - text: The write succeeds and overwrites the other connection's change
    correct: false
  - text: The read is repeated automatically and the write is applied to the new value
    correct: false
explain: "The transaction's snapshot predates the other commit, so writing would mean overwriting a change it cannot see. Waiting cannot make a snapshot current. Beginning with BEGIN IMMEDIATE takes the write lock before the read and turns the failure into a wait."
```

```mistakes
- mistake: Wrapping a read-modify-write in BEGIN and COMMIT and considering it fixed.
  fix: Atomicity is not the problem. Add a locking read, a condition on the value read, or a stronger isolation level.
- mistake: Doing the arithmetic in the application when it could have been written as an expression.
  fix: An update that computes from the column it is setting re-reads the row after any lock wait, needs one round trip and no retry, and RETURNING hands back the new value.
- mistake: Taking a locking read and committing before sending the write.
  fix: The lock lives until the end of its transaction. The read and the write have to be in the same one.
- mistake: Running a conditional write and ignoring the affected row count.
  fix: Zero rows affected is the entire detection. Without checking it the conditional write is a silent loss with extra typing.
- mistake: Looking for the row lock in pg_locks and concluding there is none.
  fix: Only the table-level RowShareLock is in the view. The row lock is in the row header, which is why locking many rows is free.
- mistake: Expecting a plain SELECT to show the value a concurrent transaction is about to commit, and being surprised the locking read differs.
  fix: Both are allowed to see the same thing. The difference is that the locking read waits for the current version and the plain one answers from its snapshot immediately.
- mistake: Raising the isolation level without adding a retry loop.
  fix: The level converts a silent loss into SQLSTATE 40001, which aborts the transaction. Without a loop the loss has become an error page.
- mistake: Using a session-scoped advisory lock and relying on an application code path to release it.
  fix: Prefer the transaction-scoped function, which is released by the commit or the rollback and cannot be leaked.
- mistake: Porting a repeatable read read-modify-write to MySQL and expecting the serialization failure.
  fix: MySQL reads the latest committed version for the write and reports no error. Use the expression, the locking read or the conditional write there.
- mistake: Using plain BEGIN in SQLite for a transaction that reads and then writes.
  fix: It starts as a reader and cannot become a writer once someone else has committed. Use BEGIN IMMEDIATE and set a busy timeout.
```

## Practice

```task
id: xl-lose-it
title: Lose an increment, then keep it
goal: |
  Work in `/home/learner/lab/lu-lab/one`. The table `xl_c (id int primary key, v int)` holds one row
  with `v` set to zero.

  Run ten concurrent read-modify-writes where the arithmetic happens outside the database - each one
  reads `v`, pauses long enough that every other one has also read, and then writes the value it
  computed. Record the final value.

  Put the counter back to zero and run ten concurrent updates that do the arithmetic in the statement
  instead. Record the final value.

  Put the counter back to zero. Open a transaction that increments the counter with an expression and
  holds the row for several seconds without committing. While it is open, run the same increment from
  this session, and record both the value that second statement returned and whether it had to wait at
  least three seconds for it.

  Write four files:

  - `lost.txt`: one line, the final value after the ten read-modify-writes.
  - `kept.txt`: one line, the final value after the ten expression updates.
  - `second.txt`: one line, the value the blocked increment returned.
  - `waited.txt`: one line, 1 if it waited at least three seconds and 0 if not.
folder: /home/learner/lab/lu-lab/one
setup: |
  mkdir -p /home/learner/lab/lu-lab/one
  rm -f /home/learner/lab/lu-lab/one/*.txt /home/learner/lab/lu-lab/one/*.log
  psql -q -c "DROP TABLE IF EXISTS xl_c" -c "create table xl_c (id int primary key, v int)" -c "insert into xl_c values (1, 0)" 2>/dev/null
hints:
  - 'A shell loop with a backgrounded subshell per worker is enough - read into a variable, sleep, then write the computed value.'
  - 'The pause has to be long enough that all ten reads finish before the first write, or the result will vary between runs.'
  - 'RETURNING on the update gives you the value it wrote, and date +%s before and after gives you the wait.'
checks:
  - name: Nine of the ten increments were lost
    run: cd /home/learner/lab/lu-lab/one && test -s lost.txt && cat lost.txt
    expect: |
      1
  - name: All ten expression updates landed
    run: cd /home/learner/lab/lu-lab/one && test -s kept.txt && cat kept.txt
    expect: |
      10
  - name: The blocked increment computed from the new value
    run: cd /home/learner/lab/lu-lab/one && test -s second.txt && cat second.txt
    expect: |
      2
  - name: It waited for the other transaction to commit
    run: cd /home/learner/lab/lu-lab/one && test -s waited.txt && cat waited.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/lu-lab/one
  for i in 1 2 3 4 5 6 7 8 9 10; do (V=$(psql -tAc "select v from xl_c where id = 1"); sleep 2; psql -q -c "update xl_c set v = $((V + 1)) where id = 1") & done
  wait
  psql -tAc "select v from xl_c where id = 1" > lost.txt
  psql -q -c "update xl_c set v = 0 where id = 1"
  for i in 1 2 3 4 5 6 7 8 9 10; do (sleep 1; psql -q -c "update xl_c set v = v + 1 where id = 1") & done
  wait
  psql -tAc "select v from xl_c where id = 1" > kept.txt
  psql -q -c "update xl_c set v = 0 where id = 1"
  ((printf "BEGIN;\nupdate xl_c set v = v + 1 where id = 1;\n"; sleep 5; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; T0=$(date +%s); psql -q -tAc "update xl_c set v = v + 1 where id = 1 returning v" > second.txt; T1=$(date +%s); echo $((T1 - T0 >= 3)) > waited.txt
  wait
  cat lost.txt kept.txt second.txt waited.txt
```

```task
id: xl-lock-or-check
title: Lock the row, or check what you read
goal: |
  Work in `/home/learner/lab/lu-lab/two`. The table `xl_k (id int primary key, v int)` holds one row
  with `v` set to zero.

  Write a psql script that reads `v` into a client variable with a locking read, then updates the row
  to the value it read plus one, all inside one transaction. Run ten of them at once and record the
  final value.

  Put the counter back to zero. Write the same script with the locking words removed and a one second
  pause added between the read and the write, so that every copy reads before any copy writes. Run ten
  of them at once and record the final value.

  Put the counter back to zero. Write a third script which, like the second, reads without locking and
  pauses, but whose update also requires that the row still holds the value that was read. Run five of
  them at once, keeping each one's output, and count how many reported updating one row and how many
  reported updating none.

  Write four files:

  - `locked.txt`: one line, the final value after the ten locking workers.
  - `nolock.txt`: one line, the final value after the ten non-locking workers.
  - `won.txt`: one line, how many of the five conditional workers updated a row.
  - `refused.txt`: one line, how many of them updated nothing.
folder: /home/learner/lab/lu-lab/two
setup: |
  mkdir -p /home/learner/lab/lu-lab/two
  rm -f /home/learner/lab/lu-lab/two/*.txt /home/learner/lab/lu-lab/two/*.log /home/learner/lab/lu-lab/two/*.sql
  psql -q -c "DROP TABLE IF EXISTS xl_k" -c "create table xl_k (id int primary key, v int)" -c "insert into xl_k values (1, 0)" 2>/dev/null
hints:
  - 'The psql meta-command that stores a query result in client variables is \gset, and the query it follows ends with the meta-command rather than with a semicolon.'
  - 'Build the script with printf and one quoted argument per line, so the backslash reaches the file intact.'
  - 'psql with -q prints no command tags, so the script whose tags you need to count should be run without it.'
checks:
  - name: The locking read kept every increment
    run: cd /home/learner/lab/lu-lab/two && test -s locked.txt && cat locked.txt
    expect: |
      10
  - name: Without the lock, nine were lost
    run: cd /home/learner/lab/lu-lab/two && test -s nolock.txt && cat nolock.txt
    expect: |
      1
  - name: Exactly one conditional write applied
    run: cd /home/learner/lab/lu-lab/two && test -s won.txt && cat won.txt
    expect: |
      1
  - name: The other four were told they had updated nothing
    run: cd /home/learner/lab/lu-lab/two && test -s refused.txt && cat refused.txt
    expect: |
      4
solution: |
  cd /home/learner/lab/lu-lab/two
  printf '%s\n' 'BEGIN;' 'select v as cur from xl_k where id = 1 for update \gset' 'update xl_k set v = :cur + 1 where id = 1;' 'COMMIT;' > locked.sql
  for i in 1 2 3 4 5 6 7 8 9 10; do (psql -q -tA -f locked.sql > /dev/null 2>&1) & done
  wait
  psql -tAc "select v from xl_k where id = 1" > locked.txt
  psql -q -c "update xl_k set v = 0 where id = 1"
  printf '%s\n' 'BEGIN;' 'select v as cur from xl_k where id = 1 \gset' 'select pg_sleep(1);' 'update xl_k set v = :cur + 1 where id = 1;' 'COMMIT;' > nolock.sql
  for i in 1 2 3 4 5 6 7 8 9 10; do (psql -q -tA -f nolock.sql > /dev/null 2>&1) & done
  wait
  psql -tAc "select v from xl_k where id = 1" > nolock.txt
  psql -q -c "update xl_k set v = 0 where id = 1"
  printf '%s\n' 'BEGIN;' 'select v as cur from xl_k where id = 1 \gset' 'select pg_sleep(1);' 'update xl_k set v = :cur + 1 where id = 1 and v = :cur;' 'COMMIT;' > cas.sql
  for i in 1 2 3 4 5; do (psql -tA -f cas.sql > w$i.log 2>&1) & done
  wait
  cat w1.log w2.log w3.log w4.log w5.log | grep -c "^UPDATE 1" > won.txt
  cat w1.log w2.log w3.log w4.log w5.log | grep -c "^UPDATE 0" > refused.txt
  cat locked.txt nolock.txt won.txt refused.txt
```

```task
id: xl-three-engines
title: The error form, and the other two engines
goal: |
  Work in `/home/learner/lab/lu-lab/three`. PostgreSQL has `xl_e (id int primary key, v int)` with `v`
  at zero, MySQL has `xl_mm (id int primary key, v int)` with `v` at zero, and there is no SQLite
  database yet.

  Run five concurrent read-modify-writes against the PostgreSQL table at repeatable read, with the read
  unlocked and a pause before the write so that all five read the same value. Count how many of them
  failed with the serialization error, and record the counter afterwards.

  In MySQL, run ten concurrent updates that do the arithmetic in the statement, and record the final
  value.

  Create a SQLite database in write-ahead logging mode with the same single row. Open a transaction
  with the default deferred form that reads the row and then pauses. While it pauses, increment the
  same row to completion from another connection. Then let the first transaction try its write, and
  keep the error it produces.

  Write four files:

  - `errors.txt`: one line, how many of the five transactions failed.
  - `pg.txt`: one line, the PostgreSQL counter afterwards.
  - `mysql.txt`: one line, the MySQL counter afterwards.
  - `sqlite.txt`: one line, the error the deferred transaction produced.
folder: /home/learner/lab/lu-lab/three
setup: |
  mkdir -p /home/learner/lab/lu-lab/three
  rm -f /home/learner/lab/lu-lab/three/*.txt /home/learner/lab/lu-lab/three/*.log /home/learner/lab/lu-lab/three/*.sql /home/learner/lab/lu-lab/three/xl.db /home/learner/lab/lu-lab/three/xl.db-wal /home/learner/lab/lu-lab/three/xl.db-shm /home/learner/lab/lu-lab/three/ready
  psql -q -c "DROP TABLE IF EXISTS xl_e" -c "create table xl_e (id int primary key, v int)" -c "insert into xl_e values (1, 0)" 2>/dev/null
  mysql learner -N -B -e "drop table if exists xl_mm; create table xl_mm (id int primary key, v int) engine=innodb; insert into xl_mm values (1, 0)" 2>/dev/null
hints:
  - 'Send each psql worker output to its own log and count the matching lines across all five with grep -c.'
  - 'The error text to count is the one about not being able to serialize access due to a concurrent update.'
  - 'Have the SQLite script touch a file after its read so the other connection knows when to start, rather than guessing with a sleep.'
checks:
  - name: Four of the five transactions were refused
    run: cd /home/learner/lab/lu-lab/three && test -s errors.txt && cat errors.txt
    expect: |
      4
  - name: Only one increment landed, as an error rather than a silent loss
    run: cd /home/learner/lab/lu-lab/three && test -s pg.txt && cat pg.txt
    expect: |
      1
  - name: MySQL kept all ten expression updates
    run: cd /home/learner/lab/lu-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      10
  - name: SQLite refused the deferred transaction's write
    run: cd /home/learner/lab/lu-lab/three && test -s sqlite.txt && cat sqlite.txt
    match: 'Runtime error near line [0-9]+: database is locked \(5\)'
solution: |
  cd /home/learner/lab/lu-lab/three
  printf '%s\n' 'BEGIN ISOLATION LEVEL REPEATABLE READ;' 'select v as cur from xl_e where id = 1 \gset' 'select pg_sleep(1);' 'update xl_e set v = :cur + 1 where id = 1;' 'COMMIT;' > rr.sql
  for i in 1 2 3 4 5; do (psql -tA -f rr.sql > e$i.log 2>&1) & done
  wait
  cat e1.log e2.log e3.log e4.log e5.log | grep -c "could not serialize access due to concurrent update" > errors.txt
  psql -tAc "select v from xl_e where id = 1" > pg.txt
  for i in 1 2 3 4 5 6 7 8 9 10; do (sleep 1; mysql learner -N -B -e "update xl_mm set v = v + 1 where id = 1") & done
  wait
  mysql learner -N -B -e "select v from xl_mm where id = 1" > mysql.txt
  sqlite3 xl.db "pragma journal_mode=wal; create table c (id int primary key, v int); insert into c values (1, 0);" > /dev/null
  ((printf "begin;\nselect v from c where id = 1;\n.system touch ready\n.system sleep 3\nupdate c set v = v + 1 where id = 1;\ncommit;\n") | sqlite3 -cmd ".timeout 5000" xl.db > s.log 2>&1) &
  until [ -f ready ]; do sleep 0.1; done; sqlite3 -cmd ".timeout 5000" xl.db "update c set v = v + 1 where id = 1"
  wait
  grep "database is locked" s.log > sqlite.txt
  cat errors.txt pg.txt mysql.txt sqlite.txt
```
