---
id: read-committed
title: "Read committed"
summary: "Read committed is the level every connection in this course has been using, and it is the only level in PostgreSQL where a statement can see work that was invisible one statement earlier. This lesson pins down what it actually promises - one fresh snapshot per statement, nothing held between statements - and then shows the three places that rule produces results people find surprising: a second count that disagrees with the first, an UPDATE with a predicate that reports zero rows after waiting for a lock, and a function whose volatility decides whether it sees a concurrent insert. It ends on the failure read committed does not prevent, which is the subject of the next lessons."
minutes: 50
objectives:
  - Read the current isolation level and its default out of the server, with the context that says who may change it
  - Set the level on a transaction three ways and name the one place it is too late to set
  - Demonstrate a non-repeatable read and a phantom at read committed, and show the same script holding still at repeatable read
  - Show that one statement is one snapshot, including inside a subquery, a cursor and a function
  - Explain why an UPDATE with a predicate can report zero rows after waiting for a lock
  - Choose where to put the default and prefer the connection option
  - Contrast the default level in MySQL and the single-writer story in SQLite
sources:
  - title: "PostgreSQL transaction isolation"
    url: https://www.postgresql.org/docs/18/transaction-iso.html
  - title: "PostgreSQL SET TRANSACTION"
    url: https://www.postgresql.org/docs/18/sql-set-transaction.html
resources:
  - kind: reference
    title: "PostgreSQL client connection defaults"
    url: https://www.postgresql.org/docs/18/runtime-config-client.html
  - kind: reference
    title: "MySQL InnoDB transaction isolation levels"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-transaction-isolation-levels.html
  - kind: reference
    title: "SQLite isolation"
    url: https://www.sqlite.org/isolation.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every transaction in the previous module ran at read committed, because that is what this server hands out and nothing asked for anything else. The name is a promise about what a statement may see: only rows written by transactions that have already committed, never a row sitting in somebody's open transaction. That half of the promise is easy and this server keeps it absolutely.

The interesting half is the part the name does not mention. At read committed, each statement gets its own fresh view of the database, taken at the moment the statement starts. Two statements in one transaction are two views, and anything that committed in between is visible to the second one and was not visible to the first. That is not a defect being worked around - it is the level working exactly as specified, and it is the reason the next two lessons exist.

This lesson measures that rule in every place it shows up, including the three places where the result surprises people the first time: a count that changes inside a transaction that wrote nothing, an `UPDATE` whose predicate is re-checked against a row it had to wait for, and a function that sees different things depending on one keyword in its definition.

```console runnable
$ mkdir -p /home/learner/lab/rc-lab && cd /home/learner/lab/rc-lab && rm -f *.py *.sql *.log rc.db && psql -q -c "DROP TABLE IF EXISTS rc_t" -c "DROP TABLE IF EXISTS rc_c" -c "DROP TABLE IF EXISTS rc_u" -c "DROP FUNCTION IF EXISTS rc_vol()" -c "DROP FUNCTION IF EXISTS rc_sta()" 2>/dev/null; mysql learner -N -B -e "drop table if exists rc_m" 2>/dev/null; echo ready
ready
```

Three tables. `rc_t` holds one row whose value gets read twice, `rc_c` holds three rows that get counted, and `rc_u` holds one row that gets updated from two sessions at once.

```console runnable
$ psql -q -c "create table rc_t (id int primary key, v int)" -c "insert into rc_t values (1, 0)" -c "create table rc_c (id int)" -c "insert into rc_c values (1), (2), (3)" -c "create table rc_u (id int primary key, v int)" -c "insert into rc_u values (1, 0)" && psql -tA -F '|' -c "select (select count(*) from rc_t) as t, (select count(*) from rc_c) as c, (select count(*) from rc_u) as u"
1|3|1
```

## The level you are already using

Two settings carry the level. `transaction_isolation` is the level of the transaction running right now, and outside a transaction block it reports what the next one will get. `default_transaction_isolation` is the value new transactions start from.

```console runnable
$ psql -tAc "show transaction_isolation"
read committed
```

```console runnable
$ psql -tAc "show default_transaction_isolation"
read committed
```

The catalog row says a little more than `show` does. The boot value is `read committed`, so nothing in this server's configuration put it there - that is the value PostgreSQL ships. The context is `user`, which means any client may change it for itself at any time, without a reload and without privileges.

```console runnable
$ psql -tA -F '|' -c "select name, setting, boot_val, context from pg_settings where name = 'default_transaction_isolation'"
default_transaction_isolation|read committed|read committed|user
```

The setting is an enum, so the server will list the accepted values. They are in order from strictest to loosest, which is the order the SQL standard puts them in.

```console runnable
$ psql -tAc "select unnest(enumvals) from pg_settings where name = 'default_transaction_isolation'"
serializable
repeatable read
read committed
read uncommitted
```

## Four names, three behaviours

PostgreSQL accepts all four names and implements three levels. `READ UNCOMMITTED` is accepted and behaves exactly like read committed, because this server has no way to show a row that has not committed - the row version is simply not visible to any snapshot yet. The standard permits that: it says a level may be stricter than asked for, never looser.

What is worth knowing is that the server reports back the name you asked for rather than the name of the behaviour you got.

```console runnable
$ psql -tA -c "BEGIN ISOLATION LEVEL READ UNCOMMITTED" -c "show transaction_isolation" -c "COMMIT"
BEGIN
read uncommitted
COMMIT
```

So a monitoring query that groups sessions by `transaction_isolation` will show a `read uncommitted` bucket on a server that has never performed a dirty read in its life. Here is the proof that the behaviour is the stricter one. One session opens a transaction, updates the row to `5`, and sits there for six seconds without committing. The background job writes nothing to the terminal.

```console runnable
$ ((printf "BEGIN;\nupdate rc_t set v = 5 where id = 1;\n"; sleep 6; printf "ROLLBACK;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'rc_t'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tA -c "BEGIN ISOLATION LEVEL READ UNCOMMITTED" -c "select v from rc_t where id = 1" -c "COMMIT"
BEGIN
0
COMMIT
```

The second command waits for the other session's row lock to appear before reading, so the read is guaranteed to happen while the uncommitted `5` exists. It returns `0`. A dirty read would have returned `5`. The other session then rolls back, and the committed value was `0` all along.

```console runnable
$ wait; psql -tAc "select v from rc_t where id = 1"
0
```

## Where the level is set

Three places, in increasing order of how early they take effect. `BEGIN ISOLATION LEVEL ...` sets it as the transaction opens, which is the form used throughout this module. `SET TRANSACTION ISOLATION LEVEL` sets it on a transaction that is already open.

```console runnable
$ psql -tA -c "BEGIN" -c "show transaction_isolation" -c "set transaction isolation level repeatable read" -c "show transaction_isolation" -c "COMMIT"
BEGIN
read committed
SET
repeatable read
COMMIT
```

That one has a deadline. The level may be changed only before the transaction has run a query, because the first query is what takes the snapshot, and the level is a statement about how snapshots are taken. After that the server refuses.

```console runnable
$ psql -tA -c "BEGIN" -c "select 1" -c "set transaction isolation level repeatable read" -c "ROLLBACK" 2>&1
BEGIN
1
ERROR:  SET TRANSACTION ISOLATION LEVEL must be called before any query
ROLLBACK
```

The same statement carries two other transaction properties, and they are worth knowing because they appear in the same place. `READ ONLY` refuses anything that writes, which is a useful guard on a reporting transaction, and `DEFERRABLE` matters only at serializable, where a later lesson picks it up.

```console runnable
$ psql -tA -c "BEGIN ISOLATION LEVEL READ COMMITTED READ ONLY" -c "insert into rc_c values (9)" -c "ROLLBACK" 2>&1
BEGIN
ERROR:  cannot execute INSERT in a read-only transaction
ROLLBACK
```

All three have a default setting of their own, all three carry the `user` context, and all three are off or loose out of the box.

```console runnable
$ psql -tA -F '|' -c "select name, setting, context from pg_settings where name like 'default_transaction%' order by name"
default_transaction_deferrable|off|user
default_transaction_isolation|read committed|user
default_transaction_read_only|off|user
```

## The row that changed between two statements

This is the behaviour the level is named for, and the whole of it. A session opens a transaction, reads one row, waits six seconds without doing anything, and reads the same row again. In between, another session updates that row and commits.

The reading session is the one backgrounded here, because its sleep has to happen between two statements rather than inside one - a session running `pg_sleep` is busy, and a session sleeping between statements is idle in a transaction, which is the state being demonstrated.

```console runnable
$ ((printf "BEGIN;\nselect v from rc_t where id = 1;\n"; sleep 6; printf "select v from rc_t where id = 1;\nCOMMIT;\n") | psql -q -tA > r1.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rc_t set v = 1 where id = 1" && echo updated
updated
```

The poll waits until the reading session is sitting idle inside its transaction, which means its first read has already happened. The update then commits. And here is what the reading transaction saw.

```console runnable
$ wait; cat r1.log
0
1
```

Two reads of one row, no writes of its own, two different answers. That is a non-repeatable read, and at read committed it is not an anomaly - it is the documented behaviour. The transaction did not see a value change under it in the sense of being tricked; it asked twice, and each time it was given the current state of the database, which is exactly what the level promises.

The same script with four words changed holds still. `REPEATABLE READ` takes one snapshot at the first query and uses it for every statement until the transaction ends.

```console runnable
$ psql -q -c "update rc_t set v = 0 where id = 1" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rc_t where id = 1;\n"; sleep 6; printf "select v from rc_t where id = 1;\nCOMMIT;\n") | psql -q -tA > r2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rc_t set v = 1 where id = 1" && echo updated
updated
```

```console runnable
$ wait; cat r2.log
0
0
```

Same two statements, same concurrent update, same commit - and the second read still says `0`. The next lesson is about what that costs and what it adds.

## The rows that appeared

The other shape of the same rule. Instead of one row changing value, new rows appear in a range the transaction has already counted. Two counts of the same table, six seconds apart, with an insert committed in between.

```console runnable
$ ((printf "BEGIN;\nselect count(*) from rc_c;\n"; sleep 6; printf "select count(*) from rc_c;\nCOMMIT;\n") | psql -q -tA > r3.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into rc_c values (4)" && echo inserted
inserted
```

```console runnable
$ wait; cat r3.log
3
4
```

Three then four. The traditional name for this is a phantom read, and the distinction between it and a non-repeatable read is only whether the row existed before. Both come from the same mechanism and both disappear at repeatable read. The practical consequence is that a report which runs several queries in one read committed transaction and then adds the numbers up can produce a total that was never true at any single moment.

## One statement is one snapshot

The granularity is the statement, not the query, and not the table access. However complicated a single statement is, every part of it sees the same snapshot. This statement counts the table, sleeps three seconds, and counts the table again, all inside one `select`.

```console runnable
$ psql -q -c "truncate rc_c" -c "insert into rc_c values (1), (2), (3)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN;\nselect (select count(*) from rc_c) as a, pg_sleep(3) is null as slept, (select count(*) from rc_c) as b;\nCOMMIT;\n") | psql -q -tA -F '|' > r4.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'active' and query like 'select (select count%'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into rc_c values (4)" && echo inserted
inserted
```

This poll waits for a different state. The statement is running rather than idle, so the condition is `active` plus a match on the query text. The insert lands while the three second sleep is in progress, which is to say between the two subqueries.

```console runnable
$ wait; cat r4.log; psql -tAc "select count(*) from rc_c"
3|f|3
4
```

Both subqueries say `3`, and the table has four rows the moment the statement finishes. The middle column is `f` because `pg_sleep` returns no value at all, so `pg_sleep(3) is null` is false rather than true - it is in the statement to make the three seconds pass, and its answer is a curiosity rather than a result.

So the unit of consistency at read committed is one statement. A single statement that reads the same table five times is internally consistent. Five statements that read it once each are not.

## A cursor keeps the snapshot it opened with

A cursor is the one construct that stretches a single statement's snapshot across several commands. `DECLARE` runs the query's snapshot acquisition, and every `FETCH` afterwards draws from that, however much time passes and whatever else commits.

```console runnable
$ psql -q -c "truncate rc_c" -c "insert into rc_c values (1), (2), (3)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN;\ndeclare c cursor for select id from rc_c order by id;\nfetch 1 from c;\n"; sleep 6; printf "fetch all from c;\nCOMMIT;\n") | psql -tA > r5.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into rc_c values (4)" && echo inserted
inserted
```

```console runnable
$ wait; cat r5.log
BEGIN
DECLARE CURSOR
1
2
3
COMMIT
```

The cursor fetched `1`, waited while a fourth row was committed, and then fetched `2` and `3` and stopped. The row with id `4` is in the table and the cursor will never return it.

```console runnable
$ psql -tAc "select count(*) from rc_c"
4
```

That is worth holding on to, because it is the one way to walk a large table consistently at read committed without holding a repeatable read transaction open. It is also why a cursor loop that assumes it will see rows inserted during the loop is wrong at every isolation level.

## What is fixed for the whole transaction

Read committed does not mean nothing is stable within the transaction. The clock is. `now()` and `transaction_timestamp()` are the same function under two names, and both return the time the transaction started, not the time the statement started. `statement_timestamp()` moves with each statement and `clock_timestamp()` moves continuously, which is why the second column is false - the two are read a few microseconds apart inside the same statement.

```console runnable
$ psql -tA -F '|' -c "BEGIN" -c "select now() = transaction_timestamp() as fixed, statement_timestamp() = clock_timestamp() as also_fixed" -c "COMMIT"
BEGIN
t|f
COMMIT
```

So a long read committed transaction has a stable idea of what time it is and an unstable idea of what the data is. That combination catches people writing audit rows: every row inserted by one transaction carries the same `now()`, however long the transaction ran.

## Nothing is held between statements

The reason the second read sees new data is that there is nothing left over from the first one. A read committed transaction that has only read, sitting idle between statements, is holding no transaction id and no snapshot at all. Both columns of `pg_stat_activity` that would show those are null.

```console runnable
$ ((printf "BEGIN;\nselect count(*) from rc_c;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select backend_xid is null as no_id, backend_xmin is null as no_snapshot from pg_stat_activity where state = 'idle in transaction'"
t|t
```

```console runnable
$ wait; echo done
done
```

The same session at repeatable read is holding a snapshot, which is the second column turning false. That snapshot is what makes its second read repeatable, and it is also what stops vacuum from removing dead rows anywhere in the database for as long as the session sits there - the cost measured in the lesson on timeouts in [[transactions]], and the mechanism explained in [[mvcc-and-vacuum]].

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from rc_c;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select backend_xid is null as no_id, backend_xmin is null as no_snapshot from pg_stat_activity where state = 'idle in transaction'"
t|f
```

```console runnable
$ wait; echo done
done
```

Neither session is holding a transaction id, because neither has written anything. An id is handed out on the first write, as the first lesson of [[transactions]] established.

## The update that re-reads

Now the part that is genuinely surprising, and the reason this lesson is longer than its name suggests. A writing statement at read committed does not simply use its snapshot. When it reaches a row that another transaction has locked, it waits, and when the lock is released it re-reads that row at its new version and applies the `WHERE` clause again.

Here is what that produces. The row starts at `0`. Another session sets it to `1` and holds the lock for four seconds. This session asks to set it to `2`, but only where the value is still `0`.

```console runnable
$ psql -q -c "truncate rc_u" -c "insert into rc_u values (1, 0)" && psql -tAc "select v from rc_u where id = 1"
0
```

```console runnable
$ ((printf "BEGIN;\nupdate rc_u set v = 1 where id = 1;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'rc_u'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tAc "update rc_u set v = 2 where id = 1 and v = 0"
UPDATE 0
```

`UPDATE 0`. The statement found the row in its snapshot, queued behind the other session's lock for four seconds, woke up, re-read the row, found `v` was now `1`, and the predicate no longer matched. So it updated nothing and reported nothing updated - after waiting.

```console runnable
$ wait; psql -tAc "select v from rc_u where id = 1"
1
```

This is the single most useful thing to know about read committed, because `UPDATE 0` is how optimistic locking works and most people have written it without knowing why it works. A statement of the form `update ... set state = 'taken' where id = 1 and state = 'free'` either affects one row or affects none, and the none case means somebody else got there first. No `SELECT` beforehand, no explicit lock, no retry loop needed to detect the race - the re-check is doing it.

The same mechanism also explains a case that looks like a contradiction. Here the predicate does not mention the column that changed, so the re-check passes, and the new value is computed from the version the statement re-read rather than from the version in its snapshot.

```console runnable
$ psql -q -c "truncate rc_u" -c "insert into rc_u values (1, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN;\nupdate rc_u set v = 1 where id = 1;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'rc_u'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tAc "update rc_u set v = v + 10 where id = 1"
UPDATE 1
```

```console runnable
$ wait; psql -tAc "select v from rc_u where id = 1"
11
```

`11`, not `10`. The statement's snapshot said `v` was `0`, so a naive reading predicts `10`. What happened instead is that the row was re-read at version `1` and `v + 10` was evaluated against that. An increment written as `set v = v + 10` is therefore safe against concurrent increments, and the same arithmetic written as a read in the application followed by `set v = 11` is not - that second form is what the next lessons in this module call a lost update.

`DELETE` behaves the same way as `UPDATE`, which is easy to forget because a delete has no new value to compute. It still re-checks its predicate.

```console runnable
$ psql -q -c "truncate rc_u" -c "insert into rc_u values (1, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN;\nupdate rc_u set v = 1 where id = 1;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'rc_u'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tAc "delete from rc_u where id = 1 and v = 0"
DELETE 0
```

```console runnable
$ wait; psql -tA -F '|' -c "select count(*), max(v) from rc_u"
1|1
```

The row survived, holding the other session's value.

## Asking for the current row

A plain `SELECT` does not do any of that. It reads its snapshot and returns, which means it can return a value that is already stale by the time the row arrives. Adding `FOR UPDATE` changes the question from what does my snapshot say to what does the row say now, and the statement takes the same path a write does: wait for the lock, then re-read the latest committed version.

Both of these run against the same row while another session holds an uncommitted `7`.

```console runnable
$ psql -q -c "truncate rc_u" -c "insert into rc_u values (1, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN;\nupdate rc_u set v = 7 where id = 1;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'rc_u'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tAc "select v from rc_u where id = 1"; psql -tAc "select v from rc_u where id = 1 for update"
0
7
```

```console runnable
$ wait; echo done
done
```

The first read came back instantly with `0`, the committed value. The second one blocked until the other session committed and then returned `7`. Two reads of one row in one second, two different answers, and the difference is two words.

That blocking is often the wrong behaviour for a queue worker, and the locking clause has two modifiers for saying so. `NOWAIT` turns the wait into an error, and `SKIP LOCKED` quietly leaves locked rows out of the result - which is why a worker that claims jobs with `SKIP LOCKED` can run twenty copies of itself without any two of them fighting over a row. The error message names the relation and says nothing about which session holds the lock, because finding that out is the job of the views in [[monitoring]], covered properly in [[locking]].

```console runnable
$ psql -q -c "truncate rc_u" -c "insert into rc_u values (1, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN;\nupdate rc_u set v = 7 where id = 1;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_locks where relation = 'rc_u'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tAc "select v from rc_u where id = 1 for update nowait" 2>&1 | head -2; psql -tAc "select count(*) from (select v from rc_u where id = 1 for update skip locked) s"
ERROR:  could not obtain lock on row in relation "rc_u"
0
```

```console runnable
$ wait; echo done
done
```

`SKIP LOCKED` returned zero rows rather than an error. The row exists and matches the predicate; it was skipped because it was locked.

## Inside a function

A function body is where the one statement, one snapshot rule produces a result that depends on something invisible at the call site. A `VOLATILE` function is allowed to see changes made during the statement that called it, so each query inside it takes a fresh snapshot. A `STABLE` function promises not to, so its queries use the calling statement's snapshot.

These two functions are identical except for that one keyword. Each counts `rc_c`, sleeps three seconds, counts it again, and returns both numbers.

```console runnable
$ printf '%s\n' "create function rc_vol() returns text language plpgsql volatile as \$fn\$ declare a int; b int; begin select count(*) into a from rc_c; perform pg_sleep(3); select count(*) into b from rc_c; return a || ',' || b; end \$fn\$;" > fn.sql && printf '%s\n' "create function rc_sta() returns text language plpgsql stable as \$fn\$ declare a int; b int; begin select count(*) into a from rc_c; perform pg_sleep(3); select count(*) into b from rc_c; return a || ',' || b; end \$fn\$;" >> fn.sql && psql -q -f fn.sql && echo created
created
```

The backslashes in front of the dollar signs are for the shell, not for SQL. The file ends up holding ordinary dollar-quoted function bodies.

```console runnable
$ psql -q -c "truncate rc_c" -c "insert into rc_c values (1), (2), (3)" && echo reset
reset
```

```console runnable
$ (until psql -tAc "select count(*) from pg_stat_activity where query like 'select rc_%'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into rc_c values (4)") &
$ psql -tAc "select rc_vol()"
3,4
```

```console runnable
$ wait; psql -tAc "select count(*) from rc_c"
4
```

The volatile function disagreed with itself inside one call. Its two counts are two statements as far as the snapshot machinery is concerned, so the insert that committed between them is visible to the second.

```console runnable
$ psql -q -c "truncate rc_c" -c "insert into rc_c values (1), (2), (3)" && echo reset
reset
```

```console runnable
$ (until psql -tAc "select count(*) from pg_stat_activity where query like 'select rc_%'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into rc_c values (4)") &
$ psql -tAc "select rc_sta()"
3,3
```

```console runnable
$ wait; psql -tAc "select count(*) from rc_c"
4
```

Same call, same concurrent insert, same timing, and the stable function is internally consistent. The volatility marker is not only a planner hint about how often the function may be called - it decides what the function is allowed to see. A function that reads several tables and compares them wants to be `STABLE` for that reason alone, and `VOLATILE` is the default, so saying nothing gets the inconsistent one.

## The failure this level does not stop

Read committed stops dirty reads and nothing else. Here is the classic failure, in the form it takes in real code: read a value into the application, compute from it, write the result back. No concurrency trick, no odd timing, just three statements in the order a program would issue them.

```console runnable
$ psql -q -c "truncate rc_u" -c "insert into rc_u values (1, 0)" && V=$(psql -q -tAc "select v from rc_u where id = 1") && echo "the program read $V"
the program read 0
```

```console runnable
$ psql -q -c "update rc_u set v = 100 where id = 1" && echo "someone else wrote 100"
someone else wrote 100
```

```console runnable
$ psql -q -c "update rc_u set v = $((V + 1)) where id = 1" && psql -tAc "select v from rc_u where id = 1"
1
```

The other session's `100` is gone without trace. Nothing errored, nothing blocked, no lock was contended - the second write simply overwrote a value its author had never seen. Wrapping all three statements in a read committed transaction changes nothing, because the problem is not atomicity. It is that the value was read in one statement and used in another.

That is a lost update, and it has three different fixes with three different costs: the arithmetic form shown earlier, an explicit `FOR UPDATE` on the read, or a stricter isolation level that refuses to commit. The lost-updates lesson in this module does all three and measures them.

## Choosing the default

Since the context is `user`, the level can be set at four scopes, and the only interesting question is which one is hardest to forget. Session-wide, with a plain `SET`, lasts until the connection closes - which on a pooled connection means it reaches whoever borrows that connection next.

```console runnable
$ psql -tA -c "set default_transaction_isolation = 'repeatable read'" -c "BEGIN" -c "show transaction_isolation" -c "COMMIT"
SET
BEGIN
repeatable read
COMMIT
```

Per role, stored in the catalog and applied at connection time, which covers every client that logs in as that role including `psql` sessions nobody wrote code for.

```console runnable
$ psql -q -c "alter role learner set default_transaction_isolation = 'repeatable read'" && psql -tAc "show default_transaction_isolation"
repeatable read
```

```console runnable
$ psql -q -c "alter role learner reset default_transaction_isolation" && psql -tAc "show default_transaction_isolation"
read committed
```

And as a connection option, which is the form to prefer for an application, because it applies from the first statement, survives a reconnect, and lives next to the host and port rather than in code somebody has to remember to run. Passing it through the environment has one trap worth seeing: `PGOPTIONS` is split on whitespace, so the space in `repeatable read` makes the server see a value of `repeatable`.

```console runnable
$ PGOPTIONS="-c default_transaction_isolation=repeatable read" psql -tAc "show default_transaction_isolation" 2>&1 | head -2
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  invalid value for parameter "default_transaction_isolation": "repeatable"
HINT:  Available values: serializable, repeatable read, read committed, read uncommitted.
```

The fix is to escape the space, which libpq then removes. In a connection string or a driver's keyword argument there is no splitting and no escaping needed - this is a quirk of packing options into one environment variable.

```console runnable
$ PGOPTIONS="-c default_transaction_isolation=repeatable\ read" psql -tAc "show default_transaction_isolation"
repeatable read
```

## From application code

A driver usually exposes the level as a connection attribute rather than as SQL, and it sends the SQL for you at the right moment. In psycopg the attribute starts as `None`, which does not mean the connection has no level - it means the driver has not been told to override the server's.

```console runnable
$ python3 -c 'import psycopg; c = psycopg.connect("dbname=learner"); print("driver attribute:", c.isolation_level); cur = c.cursor(); cur.execute("show transaction_isolation"); print("server says:", cur.fetchone()[0]); c.rollback(); c.isolation_level = psycopg.IsolationLevel.REPEATABLE_READ; cur.execute("show transaction_isolation"); print("now:", cur.fetchone()[0]); c.rollback(); c.close()'
driver attribute: None
server says: read committed
now: repeatable read
```

The attribute can only be changed between transactions, for the reason the error earlier gave: once a transaction has run a query it is too late. And because the driver opens a transaction on the first statement and leaves it open, the non-repeatable read is the default experience from application code, not an edge case. Two counts in one function, an insert from elsewhere in between, and the function returns two different numbers having written nothing.

```console runnable
$ psql -q -c "truncate rc_c" -c "insert into rc_c values (1), (2), (3)" && echo reset
reset
```

```console runnable
$ python3 -c 'import subprocess, psycopg; c = psycopg.connect("dbname=learner"); cur = c.cursor(); cur.execute("select count(*) from rc_c"); print("first:", cur.fetchone()[0]); subprocess.run(["psql", "-q", "-c", "insert into rc_c values (4)"], check=True); cur.execute("select count(*) from rc_c"); print("second:", cur.fetchone()[0]); c.rollback(); c.close()'
first: 3
second: 4
```

That is the whole lesson in six lines of Python, and it is why code that computes a total from several queries wants either one statement or a stricter level. More on the driver side of transactions in [[from-application-code]].

## Other engines

MySQL with InnoDB implements all four levels and defaults to the stricter one. Both the session and the global value are `REPEATABLE-READ`, spelled with a hyphen, which is worth noticing because the value you write in a `SET` statement is also hyphenated and the value PostgreSQL wants is not.

```console runnable
$ mysql learner -N -B -e "select @@transaction_isolation, @@global.transaction_isolation" | tr '\t' '|'
REPEATABLE-READ|REPEATABLE-READ
```

```console runnable
$ mysql learner -N -B -e "create table rc_m (id int primary key, v int) engine=innodb; insert into rc_m values (1, 0)" && echo created
created
```

So the script that produced two different numbers here produces two identical numbers there, with no isolation level mentioned anywhere. An application ported from MySQL to PostgreSQL without a word about isolation moves from repeatable read to read committed, and the bug that shows up afterwards is a report whose columns do not add up.

```console runnable
$ ((printf "begin;\nselect v from rc_m where id = 1;\n"; sleep 4; printf "select v from rc_m where id = 1;\ncommit;\n") | mysql learner -N -B > m1.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.1; done; mysql learner -N -B -e "update rc_m set v = 1 where id = 1" && echo updated
updated
```

```console runnable
$ wait; cat m1.log
0
0
```

Asking MySQL for this server's default gets this server's behaviour back, which is the useful half of the comparison: the levels mean the same things in both engines, and only the default differs.

```console runnable
$ mysql learner -N -B -e "update rc_m set v = 0 where id = 1" && echo reset
reset
```

```console runnable
$ ((printf "set transaction_isolation = 'READ-COMMITTED';\nbegin;\nselect v from rc_m where id = 1;\n"; sleep 4; printf "select v from rc_m where id = 1;\ncommit;\n") | mysql learner -N -B > m2.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.1; done; mysql learner -N -B -e "update rc_m set v = 1 where id = 1" && echo updated
updated
```

```console runnable
$ wait; cat m2.log
0
1
```

SQLite has no isolation levels in this sense, because it has one writer at a time. What it does have is a pragma that reads like the level it is named after and is almost never the right thing to set. It is off by default, it affects only connections sharing a cache inside one process, and it does nothing for separate connections like the ones here.

```console runnable
$ sqlite3 rc.db "create table t (id int, v int); insert into t values (1, 0)" && sqlite3 rc.db "pragma read_uncommitted"
0
```

```console runnable
$ sqlite3 rc.db "pragma read_uncommitted = 1; pragma read_uncommitted;"
1
```

The real behaviour is in what a second connection can do while a write is in progress. It can read, and it sees the old value, which is the same promise read committed makes. It cannot write, and it does not queue by default - it gets an error immediately.

```console runnable
$ ((printf "begin immediate;\nupdate t set v = 1 where id = 1;\n"; sleep 4; printf "commit;\n") | sqlite3 rc.db > /dev/null 2>&1) &
$ until [ -f rc.db-journal ]; do sleep 0.1; done; sqlite3 rc.db "select v from t where id = 1"; sqlite3 rc.db "update t set v = 2 where id = 1" 2>&1 | head -1
0
Error: stepping, database is locked (5)
```

```console runnable
$ wait; sqlite3 rc.db "select v from t where id = 1"
1
```

Three engines, and on the question this lesson asks they give three answers: PostgreSQL defaults to one snapshot per statement, MySQL defaults to one snapshot per transaction, and SQLite answers the question by not having two writers to ask it about.

```quiz
id: rc-snapshot-granularity
question: "At read committed, when is a snapshot taken?"
options:
  - text: At the start of each statement, so two statements in one transaction see two different states
    correct: true
  - text: At the start of each transaction, so every statement in it sees one state
    correct: false
  - text: Every time a table is read, so one statement can disagree with itself
    correct: false
  - text: At the first write, so a read-only transaction has no snapshot and reads live rows
    correct: false
explain: "One fresh snapshot per statement is the whole definition of the level. Within one statement everything sees the same snapshot, however many times it reads the same table, which is why the subquery sandwich around a three second sleep returned the same count twice."
```

```quiz
id: rc-read-uncommitted
question: "A transaction is opened with BEGIN ISOLATION LEVEL READ UNCOMMITTED. What happens?"
options:
  - text: It is accepted, show transaction_isolation reports read uncommitted, and the behaviour is read committed
    correct: true
  - text: It is accepted and reported as read committed, since the server maps the name to the level it implements
    correct: false
  - text: It is rejected, because PostgreSQL implements only three of the four levels
    correct: false
  - text: It is accepted and the transaction can see rows from other sessions' open transactions
    correct: false
explain: "PostgreSQL has no mechanism for a dirty read - an uncommitted row version is not visible to any snapshot - so the loosest level it implements is read committed. The name is accepted and echoed back, which means a query grouping sessions by level will show a read uncommitted bucket that behaves like every other session."
```

```quiz
id: rc-too-late
question: "A transaction runs one SELECT and then issues SET TRANSACTION ISOLATION LEVEL REPEATABLE READ. What does the server do?"
options:
  - text: Raises an error saying the statement must be called before any query, and the transaction is aborted
    correct: true
  - text: Accepts it, and the new level applies from the next statement onwards
    correct: false
  - text: Accepts it with a warning, since the first query only took a read committed snapshot
    correct: false
  - text: Raises an error, but the transaction stays usable because the statement never ran
    correct: false
explain: "The first query is what takes the snapshot, and the level describes how snapshots are taken, so after a query it is too late. The refusal is an ordinary statement error, which means the transaction is in the aborted state and the next statement is refused for that reason."
```

```quiz
id: rc-update-zero
question: "Another session holds an uncommitted update setting v to 1. This session runs update rc_u set v = 2 where id = 1 and v = 0. What happens?"
options:
  - text: It waits for the lock, re-reads the row at v = 1, finds the predicate no longer matches and reports UPDATE 0
    correct: true
  - text: It reports UPDATE 1 immediately, because its snapshot still shows v = 0
    correct: false
  - text: It waits for the lock and then reports UPDATE 1, overwriting the other session's value with 2
    correct: false
  - text: It raises a serialization failure, because the row changed after the statement's snapshot was taken
    correct: false
explain: "A writing statement at read committed re-reads a locked row at its new version once the lock is released, and applies the WHERE clause again. The predicate on v no longer matches, so nothing is updated - after the wait. That re-check is what makes an optimistic update of the form where id = ... and state = ... safe without an explicit lock."
```

```quiz
id: rc-plus-ten
question: "The same row starts at 0, another session commits v = 1, and this statement is update rc_u set v = v + 10 where id = 1. What is the row afterwards?"
options:
  - text: 11, because the row was re-read at the new version and the arithmetic used that
    correct: true
  - text: 10, because the statement's snapshot says v is 0
    correct: false
  - text: 1, because the predicate re-check failed and the statement affected no rows
    correct: false
  - text: 10 or 11 depending on which statement acquired the lock first
    correct: false
explain: "The re-check applies the WHERE clause, which here mentions only the key, so the statement proceeds - and it computes the new value from the version it re-read, not from its snapshot. This is why an increment expressed as set v = v + 10 is safe against concurrent increments while a read in the application followed by set v = 11 is not."
```

```quiz
id: rc-for-update
question: "A row has a committed value of 0 and another session is holding an uncommitted 7. What do select v and select v for update return?"
options:
  - text: The plain select returns 0 at once, and the FOR UPDATE select blocks and then returns 7
    correct: true
  - text: Both return 0, since neither can see uncommitted data
    correct: false
  - text: Both block, since the row is locked and any read of it must wait
    correct: false
  - text: The plain select returns 0 and the FOR UPDATE select returns 0 after taking the lock
    correct: false
explain: "A plain SELECT answers from its snapshot and never waits. Adding FOR UPDATE changes the question to what the row says now, so it takes the same path a write does - wait for the lock, then re-read the latest committed version. NOWAIT turns the wait into an error and SKIP LOCKED leaves the row out of the result entirely."
```

```quiz
id: rc-volatility
question: "Two PL/pgSQL functions differ only in being VOLATILE and STABLE. Each counts a table, sleeps, and counts again. A row is committed during the sleep. What do they return?"
options:
  - text: The volatile one returns two different counts and the stable one returns two equal counts
    correct: true
  - text: Both return two equal counts, because a function body runs inside one statement
    correct: false
  - text: Both return two different counts, because each query inside a function takes its own snapshot
    correct: false
  - text: The stable one raises an error, because its body is not allowed to read a table that changed
    correct: false
explain: "VOLATILE means the function may see changes made during the calling statement, so each query inside it takes a fresh snapshot. STABLE promises it will not, so its queries use the calling statement's snapshot and the function is internally consistent. VOLATILE is the default, so a function that compares several tables and says nothing gets the inconsistent behaviour."
```

```quiz
id: rc-cursor
question: "A cursor is declared inside a read committed transaction, one row is fetched, a row is committed by another session, and then the rest are fetched. What does the cursor return?"
options:
  - text: Only the rows in the snapshot taken when the cursor was declared, so the new row never appears
    correct: true
  - text: Every row including the new one, since each FETCH is a separate statement with its own snapshot
    correct: false
  - text: The new row only if it sorts after the current cursor position
    correct: false
  - text: An error on the next FETCH, because the underlying table changed
    correct: false
explain: "DECLARE takes the snapshot and every FETCH draws from it, which makes a cursor the one way to walk a table consistently at read committed without holding a repeatable read transaction open. It also means a loop that expects to pick up rows inserted during the loop is wrong at every isolation level."
```

```quiz
id: rc-mysql-default
question: "An application moves from MySQL with InnoDB to PostgreSQL and never mentions isolation anywhere. What changes?"
options:
  - text: The default level drops from repeatable read to read committed, so queries in one transaction can now disagree
    correct: true
  - text: Nothing, since both engines default to read committed
    correct: false
  - text: The default level rises from read committed to repeatable read, so more transactions can fail
    correct: false
  - text: Nothing in behaviour, but the level has to be spelled with a hyphen in PostgreSQL
    correct: false
explain: "InnoDB defaults to REPEATABLE-READ and PostgreSQL defaults to read committed, so code that silently relied on a stable view inside a transaction stops getting one. The symptom is usually a report whose separately queried numbers do not add up, which looks nothing like an isolation problem."
```

```mistakes
- mistake: Assuming two queries in one transaction see the same data.
  fix: At read committed they do not, and no BEGIN changes that. If several queries have to agree with each other, make them one statement, or raise the level for that transaction.
- mistake: Believing READ UNCOMMITTED enables dirty reads on this server.
  fix: It is accepted and behaves as read committed, while show transaction_isolation echoes the name you asked for. Asking for it buys nothing and misleads anyone reading the monitoring views.
- mistake: Setting the isolation level after the transaction has run its first query.
  fix: The server refuses with a message about being called before any query, and the refusal aborts the transaction. Put the level on BEGIN, or on the connection.
- mistake: Treating UPDATE 0 as a lost race to be retried blindly.
  fix: It is the re-check reporting that the row no longer matches the predicate. That is the answer, not a transient failure - re-reading and retrying the same statement will usually report zero again.
- mistake: Reading a value into the application and writing back a value computed from it.
  fix: The other session's write between the two statements is lost silently. Compute in the statement, lock the row on the read, or use a level that refuses to commit the conflict.
- mistake: Expecting a plain SELECT to return the latest committed row.
  fix: It returns what the statement's snapshot holds, which can already be stale. Only a locking read asks the row what it says now, and only a locking read waits.
- mistake: Leaving a function VOLATILE when its body compares several queries.
  fix: Each query inside a volatile function takes its own snapshot, so the comparison can be made against two different states. Mark it STABLE and it uses the calling statement's snapshot.
- mistake: Writing a cursor loop that expects to see rows inserted while it runs.
  fix: The snapshot is taken by DECLARE and every FETCH uses it. Rows committed afterwards are invisible to that cursor for its whole life.
- mistake: Setting the level with a plain SET on a pooled connection.
  fix: It lasts for the session, so the next borrower of that connection inherits it. Set it on BEGIN for one transaction, or as a connection option for every one.
- mistake: Passing a two-word level through PGOPTIONS without escaping the space.
  fix: The variable is split on whitespace, so the server is handed the value repeatable and refuses the connection with a FATAL. Escape the space, or put the option in the connection string where no splitting happens.
```

## Practice

```task
id: xr-what-one-statement-sees
title: What one statement sees and what two statements see
goal: |
  Work in `/home/learner/lab/rc-lab/one`. The table `xr_a (id int)` holds three rows.

  Open a read committed transaction that counts `xr_a`, pauses long enough for another session to
  insert one row and commit, and then counts `xr_a` again. Record both counts.

  Do the same again at `REPEATABLE READ`, with another row inserted and committed during the pause.

  Then run a single statement that counts `xr_a`, sleeps three seconds and counts `xr_a` again as
  two subqueries of one `select`, with a row inserted and committed while it sleeps.

  Finally, while a read committed transaction that has only read is sitting idle, read
  `backend_xid is null` and `backend_xmin is null` for it out of `pg_stat_activity`.

  Write four files:

  - `two-counts.txt`: two lines, the two counts from the read committed transaction, in order.
  - `held.txt`: two lines, the two counts from the repeatable read transaction, in order.
  - `one-statement.txt`: one line, the two counts from the single statement, separated by a pipe.
  - `idle.txt`: one line, the two booleans for the idle read committed session, separated by a pipe.
folder: /home/learner/lab/rc-lab/one
setup: |
  mkdir -p /home/learner/lab/rc-lab/one
  rm -f /home/learner/lab/rc-lab/one/*.txt /home/learner/lab/rc-lab/one/*.log
  psql -q -c "DROP TABLE IF EXISTS xr_a" -c "create table xr_a (id int)" -c "insert into xr_a values (1), (2), (3)" 2>/dev/null
hints:
  - 'A session that sleeps between two statements is idle in a transaction, so pipe a printf with a sleep in the middle into psql in the background and poll pg_stat_activity for that state before inserting.'
  - 'A session running pg_sleep inside a statement is active rather than idle, so the single-statement case needs a different poll condition.'
  - 'psql -tA -F "|" puts one row of several columns on one line with pipes between them.'
checks:
  - name: The read committed transaction saw the row appear
    run: cd /home/learner/lab/rc-lab/one && test -s two-counts.txt && awk 'NR==1{a=$1} NR==2{b=$1} END{if (NR==2 && b==a+1) print "grew"; else print "no"}' two-counts.txt
    expect: |
      grew
  - name: The repeatable read transaction did not
    run: cd /home/learner/lab/rc-lab/one && test -s held.txt && awk 'NR==1{a=$1} NR==2{b=$1} END{if (NR==2 && b==a) print "same"; else print "no"}' held.txt
    expect: |
      same
  - name: One statement is one snapshot
    run: cd /home/learner/lab/rc-lab/one && test -s one-statement.txt && awk -F'|' '{if ($1 == $2 && $1 > 0) print "same"; else print "no"}' one-statement.txt
    expect: |
      same
  - name: An idle read committed reader holds no id and no snapshot
    run: cd /home/learner/lab/rc-lab/one && test -s idle.txt && cat idle.txt
    expect: |
      t|t
  - name: The inserts really happened
    run: cd /home/learner/lab/rc-lab/one && psql -tAc "select count(*) > 3 from xr_a"
    expect: |
      t
solution: |
  cd /home/learner/lab/rc-lab/one
  ((printf "BEGIN;\nselect count(*) from xr_a;\n"; sleep 6; printf "select count(*) from xr_a;\nCOMMIT;\n") | psql -q -tA > a.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into xr_a values (4)"
  wait
  cat a.log > two-counts.txt
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from xr_a;\n"; sleep 6; printf "select count(*) from xr_a;\nCOMMIT;\n") | psql -q -tA > b.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into xr_a values (5)"
  wait
  cat b.log > held.txt
  ((printf "select (select count(*) from xr_a) as a, pg_sleep(3) is null as slept, (select count(*) from xr_a) as b;\n") | psql -q -tA -F '|' > c.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'active' and query like 'select (select count%'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into xr_a values (6)"
  wait
  cut -d'|' -f1,3 c.log > one-statement.txt
  ((printf "BEGIN;\nselect count(*) from xr_a;\n"; sleep 6; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -tA -F '|' -c "select backend_xid is null, backend_xmin is null from pg_stat_activity where state = 'idle in transaction'" > idle.txt
  wait
  cat two-counts.txt held.txt one-statement.txt idle.txt
```

```task
id: xr-the-recheck
title: The re-check a writing statement performs
goal: |
  Work in `/home/learner/lab/rc-lab/two`. The table `xr_b (id int primary key, v int)` holds the
  single row `(1, 0)`.

  With another session holding an uncommitted `update xr_b set v = 1 where id = 1`, run
  `update xr_b set v = 2 where id = 1 and v = 0` from this session and let the other session commit.
  Record the command tag the update reported and the value the row ends up with.

  Put the row back to `0` and do it again, this time with `update xr_b set v = v + 10 where id = 1`,
  which does not mention `v` in its predicate. Record its tag and the final value.

  Put the row back to `0` once more, and while another session holds an uncommitted
  `update xr_b set v = 7 where id = 1`, read the row twice from this session - once with a plain
  `select v` and once with `select v ... for update`.

  Write five files:

  - `tag.txt`: one line, the command tag from the update whose predicate mentioned `v`.
  - `after.txt`: one line, the value of the row after that attempt.
  - `tag2.txt`: one line, the command tag from the `v + 10` update.
  - `after2.txt`: one line, the value of the row after that one.
  - `select.txt`: two lines, the plain read and then the locking read.
folder: /home/learner/lab/rc-lab/two
setup: |
  mkdir -p /home/learner/lab/rc-lab/two
  rm -f /home/learner/lab/rc-lab/two/*.txt
  psql -q -c "DROP TABLE IF EXISTS xr_b" -c "create table xr_b (id int primary key, v int)" -c "insert into xr_b values (1, 0)" 2>/dev/null
hints:
  - 'Poll pg_locks for a RowExclusiveLock on the table to know the other session is holding its row, rather than guessing with a sleep.'
  - 'psql prints the command tag of an update on stdout with -tA, so redirecting the invocation captures it.'
  - 'The locking read blocks until the other session commits, so run it after the plain read in the same command.'
checks:
  - name: The predicate was re-checked against the new version
    run: cd /home/learner/lab/rc-lab/two && test -s tag.txt && cat tag.txt
    expect: |
      UPDATE 0
  - name: The row kept the other session's value
    run: cd /home/learner/lab/rc-lab/two && test -s after.txt && cat after.txt
    expect: |
      1
  - name: The arithmetic update used the version it re-read
    run: cd /home/learner/lab/rc-lab/two && test -s tag2.txt && test -s after2.txt && cat tag2.txt after2.txt
    expect: |
      UPDATE 1
      11
  - name: The plain read and the locking read disagree
    run: cd /home/learner/lab/rc-lab/two && test -s select.txt && cat select.txt
    expect: |
      0
      7
solution: |
  cd /home/learner/lab/rc-lab/two
  ((printf "BEGIN;\nupdate xr_b set v = 1 where id = 1;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xr_b'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tAc "update xr_b set v = 2 where id = 1 and v = 0" > tag.txt
  wait
  psql -q -tAc "select v from xr_b where id = 1" > after.txt
  psql -q -c "update xr_b set v = 0 where id = 1"
  ((printf "BEGIN;\nupdate xr_b set v = 1 where id = 1;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xr_b'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -tAc "update xr_b set v = v + 10 where id = 1" > tag2.txt
  wait
  psql -q -tAc "select v from xr_b where id = 1" > after2.txt
  psql -q -c "update xr_b set v = 0 where id = 1"
  ((printf "BEGIN;\nupdate xr_b set v = 7 where id = 1;\n"; sleep 4; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_locks where relation = 'xr_b'::regclass and mode = 'RowExclusiveLock'" | grep -qx 1; do sleep 0.1; done; psql -q -tAc "select v from xr_b where id = 1" > select.txt; psql -q -tAc "select v from xr_b where id = 1 for update" >> select.txt
  wait
  cat tag.txt after.txt tag2.txt after2.txt select.txt
```

```task
id: xr-levels-and-defaults
title: The four names and the four places to set them
goal: |
  Work in `/home/learner/lab/rc-lab/three`.

  Read the accepted values of `default_transaction_isolation` out of `pg_settings`, one per line, in
  the order the server lists them.

  Open a transaction, run one query, and then try to change its isolation level. Keep the error line.

  Set `default_transaction_isolation` to `repeatable read` on the `learner` role, read what a new
  connection reports, then reset the role setting and read it again.

  Pass the same value to a connection through `PGOPTIONS` in the form that works despite the space
  in it, and read back what the connection got.

  Write four files:

  - `levels.txt`: four lines, the accepted values in the order the server lists them.
  - `late.txt`: one line, the ERROR line from changing the level after a query.
  - `role.txt`: two lines, the default level with the role setting in place and after resetting it.
  - `escaped.txt`: one line, the level a connection gets through PGOPTIONS.
folder: /home/learner/lab/rc-lab/three
setup: |
  mkdir -p /home/learner/lab/rc-lab/three
  rm -f /home/learner/lab/rc-lab/three/*.txt
  psql -q -c "alter role learner reset default_transaction_isolation" 2>/dev/null
hints:
  - 'enumvals is an array column of pg_settings, and unnest turns it into one row per value.'
  - 'A plain SET inside a transaction is not the statement being asked about here - the one that is refused is SET TRANSACTION ISOLATION LEVEL.'
  - 'PGOPTIONS is split on whitespace before libpq sees it, so the space inside the value has to survive the shell as an escaped space.'
checks:
  - name: The four accepted values, strictest first
    run: cd /home/learner/lab/rc-lab/three && test -s levels.txt && cat levels.txt
    expect: |
      serializable
      repeatable read
      read committed
      read uncommitted
  - name: Too late to change the level
    run: cd /home/learner/lab/rc-lab/three && test -s late.txt && cat late.txt
    expect: |
      ERROR:  SET TRANSACTION ISOLATION LEVEL must be called before any query
  - name: The role setting applied and then went away
    run: cd /home/learner/lab/rc-lab/three && test -s role.txt && cat role.txt
    expect: |
      repeatable read
      read committed
  - name: The connection option carried the two-word value
    run: cd /home/learner/lab/rc-lab/three && test -s escaped.txt && cat escaped.txt
    expect: |
      repeatable read
solution: |
  cd /home/learner/lab/rc-lab/three
  psql -q -tAc "select unnest(enumvals) from pg_settings where name = 'default_transaction_isolation'" > levels.txt
  psql -tA -c "BEGIN" -c "select 1" -c "set transaction isolation level repeatable read" -c "ROLLBACK" 2>&1 | grep -E "^ERROR" > late.txt
  psql -q -c "alter role learner set default_transaction_isolation = 'repeatable read'"
  psql -q -tAc "show default_transaction_isolation" > role.txt
  psql -q -c "alter role learner reset default_transaction_isolation"
  psql -q -tAc "show default_transaction_isolation" >> role.txt
  PGOPTIONS="-c default_transaction_isolation=repeatable\ read" psql -q -tAc "show default_transaction_isolation" > escaped.txt
  cat levels.txt late.txt role.txt escaped.txt
```
