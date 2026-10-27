---
id: repeatable-read
title: "Repeatable read"
summary: "Repeatable read takes one snapshot at the transaction's first query and uses it until the transaction ends, which makes every read inside it agree with every other read. The price is paid in two currencies. A writing transaction can be told at the last moment that its snapshot is out of date, with an error that has no fix other than running the whole transaction again, and a long-running reader holds the vacuum horizon for the whole database while it sits there. This lesson provokes the error four ways, shows the three cases that look like conflicts and are not, writes a retry loop, and finishes with the feature that exists only at this level and above - handing a snapshot to another session."
minutes: 50
objectives:
  - Hold one snapshot across several statements and show the moment it is taken
  - Measure what an open repeatable read transaction costs a table being vacuumed
  - Provoke a serialization failure with an update, a delete, a locking read and an upsert
  - Explain why the failure ends the transaction rather than the statement, and write a retry loop around it
  - Name the writes that do not conflict and say why
  - Export a snapshot and import it into another session
  - Contrast the same scenario in MySQL, where it neither errors nor holds the snapshot for a write
sources:
  - title: "PostgreSQL repeatable read"
    url: https://www.postgresql.org/docs/18/transaction-iso.html#XACT-REPEATABLE-READ
  - title: "PostgreSQL applications using transaction isolation"
    url: https://www.postgresql.org/docs/18/applevel-consistency.html
resources:
  - kind: reference
    title: "PostgreSQL snapshot synchronization functions"
    url: https://www.postgresql.org/docs/18/functions-admin.html#FUNCTIONS-SNAPSHOT-SYNCHRONIZATION
  - kind: reference
    title: "PostgreSQL error codes"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
  - kind: reference
    title: "MySQL consistent nonlocking reads"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-consistent-read.html
  - kind: reference
    title: "SQLite write-ahead logging"
    url: https://www.sqlite.org/wal.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous lesson ended with a transaction whose two counts disagreed. Repeatable read is the answer to that: one snapshot, taken at the first query, used by every statement in the transaction until it commits or rolls back. Every read agrees with every other read, and a report built out of six queries describes one moment rather than six.

That is the whole of what it adds, and it is worth being precise about what it does not add. It does not stop two transactions from writing the same row - it stops them from doing so silently. When this transaction's write lands on a row that changed after the snapshot was taken, the server refuses, and the refusal is final for the transaction. Writing code at this level means writing a retry loop, which is the second half of this lesson.

```console runnable
$ mkdir -p /home/learner/lab/rr-lab && cd /home/learner/lab/rr-lab && rm -f *.log *.txt *.py ready rr.db rw.db rw.db-wal rw.db-shm && psql -q -c "DROP TABLE IF EXISTS rr_u" -c "DROP TABLE IF EXISTS rr_c" -c "DROP TABLE IF EXISTS rr_d" 2>/dev/null; mysql learner -N -B -e "drop table if exists rr_m" 2>/dev/null; echo ready
ready
```

```console runnable
$ psql -q -c "create table rr_u (id int primary key, v int)" -c "insert into rr_u values (1, 0), (2, 0)" -c "create table rr_c (id int)" -c "insert into rr_c values (1), (2), (3)" && psql -tA -F '|' -c "select (select count(*) from rr_u) as u, (select count(*) from rr_c) as c"
2|3
```

## One snapshot for the whole transaction

The same script that produced three then four at read committed. A transaction counts the table, pauses six seconds while another session inserts a row and commits, and counts again.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from rr_c;\n"; sleep 6; printf "select count(*) from rr_c;\nCOMMIT;\n") | psql -tA > r1.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into rr_c values (4)" && echo inserted
inserted
```

```console runnable
$ wait; cat r1.log
BEGIN
3
3
COMMIT
```

Three both times, and the committed insert is simply not in the transaction's world. It is in the database.

```console runnable
$ psql -tAc "select count(*) from rr_c"
4
```

Nothing was blocked and nothing failed. A reading transaction at this level is as cheap to run as one at read committed and gives a far stronger guarantee, which is why a reporting job that issues more than one query should be using it.

## Taken at the first query, not at BEGIN

The snapshot is acquired by the first statement that needs one, not by `BEGIN`. That distinction is invisible most of the time and decisive when a transaction is opened early and used later - a connection pool that issues `BEGIN` on checkout, for instance, or a driver that opens a transaction and then waits for the application to send something.

Here the transaction opens, waits six seconds while a row is committed, and only then runs its first query.

```console runnable
$ psql -q -c "truncate rr_c" -c "insert into rr_c values (1), (2), (3)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\n"; sleep 6; printf "select count(*) from rr_c;\nCOMMIT;\n") | psql -tA > r2.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into rr_c values (4)" && echo inserted
inserted
```

```console runnable
$ wait; cat r2.log
BEGIN
4
COMMIT
```

Four. The transaction was open for the whole insert and still saw it, because it had not yet taken a snapshot. `BEGIN` marks where the transaction starts; the first query marks where its view of the world starts.

## What the snapshot costs

A snapshot is a promise that rows visible to it will stay readable, so nothing visible to it can be removed while it exists. That is the entire cost of this level, and it is not paid by the transaction holding the snapshot - it is paid by every table in the database.

A thousand rows, vacuumed clean, in five pages.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS rr_d" -c "create table rr_d (id int)" -c "insert into rr_d select generate_series(1, 1000)" -c "vacuum rr_d" && psql -tA -F '|' -c "select count(*) as rows, pg_relation_size('rr_d') / 8192 as pages from rr_d"
NOTICE:  table "rr_d" does not exist, skipping
1000|5
```

Now a repeatable read transaction takes its snapshot, and only afterwards are all thousand rows deleted and the table vacuumed. The reader has never touched `rr_d` and never will.

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from rr_d;\n"; sleep 12; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "delete from rr_d" && psql -c "vacuum (verbose) rr_d" 2>&1 | grep -E "^tuples:"
tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
```

Not one row removed. The phrase to recognise is dead but not yet removable: the rows are deleted and no new transaction will ever see them, and they cannot be reclaimed because one transaction still could. The moment that transaction ends, the same command reclaims everything.

```console runnable
$ wait; psql -c "vacuum (verbose) rr_d" 2>&1 | grep -E "^tuples:"
tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
```

So a repeatable read transaction is a transaction with a deadline attached, and the deadline is set by how much write traffic the rest of the database is carrying. A long one on a busy server bloats tables it has never heard of, as the lesson on timeouts in [[transactions]] measured in pages. The mechanics of the horizon are in [[mvcc-and-vacuum]].

## The error a conflicting write produces

Reading is free. Writing is where the level shows its teeth. This transaction reads a row, pauses while another session updates that row and commits, and then writes it.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 5; printf "update rr_u set v = 2 where id = 1;\nCOMMIT;\n") | psql -tA > c1.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rr_u set v = 1 where id = 1" && echo "the other session committed v = 1"
the other session committed v = 1
```

```console runnable
$ wait; cat c1.log
BEGIN
0
ERROR:  could not serialize access due to concurrent update
ROLLBACK
```

At read committed this same statement would have waited for the lock, re-read the row at its new version, and either applied the predicate again or computed from the new value. Repeatable read cannot do that: re-reading the row would mean showing the transaction a version its snapshot says does not exist. The only honest options are to write over a change the transaction cannot see, or to refuse. It refuses.

```console runnable
$ psql -tAc "select v from rr_u where id = 1"
1
```

The other session's value stands. Nothing of the failed transaction survives, which is the point - it is the lost update from the previous lesson, turned into an error instead of silence.

## The code behind the message

One code, `40001`, and it is worth memorising because it is the code every retry loop in this module keys on. The class `40` is transaction rollback, and this is the member of it that means try again.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ ((printf "\\\\set VERBOSITY verbose\nBEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 5; printf "update rr_u set v = 2 where id = 1;\nCOMMIT;\n") | psql -tA 2>&1 | grep -E "^(ERROR|DETAIL|HINT)" > c2.log) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rr_u set v = 1 where id = 1" && echo "the other session committed v = 1"
the other session committed v = 1
```

```console runnable
$ wait; cat c2.log
ERROR:  40001: could not serialize access due to concurrent update
```

No detail line and no hint, because there is nothing useful to say: the server cannot tell the application which rows to re-read or what the right answer would have been. All it can report is that the work was done against a view of the data that is no longer current.

## The transaction is over, not the statement

This is the part that catches people who have treated `40001` as a statement-level error. The failure aborts the transaction, exactly as any other statement error does, so every statement after it is refused for the state rather than for anything of its own.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 5; printf "update rr_u set v = 2 where id = 1;\nselect 1;\nupdate rr_u set v = 3 where id = 1;\nCOMMIT;\n") | psql -tA > c3.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rr_u set v = 1 where id = 1" && echo "the other session committed v = 1"
the other session committed v = 1
```

```console runnable
$ wait; cat c3.log
BEGIN
0
ERROR:  could not serialize access due to concurrent update
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ERROR:  current transaction is aborted, commands ignored until end of transaction block
ROLLBACK
```

Retrying the statement inside the same transaction is therefore not a thing that can work, and neither is rewinding to a savepoint and carrying on: the snapshot is the problem, and the snapshot belongs to the transaction. The retry has to start over from `BEGIN`, which means the application has to be able to replay everything the transaction had done so far.

## Which writes conflict

Any write that lands on a row version newer than the snapshot. The conflicting change does not have to be an update - a concurrent delete produces its own message with the same code.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 5; printf "update rr_u set v = 2 where id = 1;\nCOMMIT;\n") | psql -tA > c4.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "delete from rr_u where id = 1" && echo "the other session deleted the row"
the other session deleted the row
```

```console runnable
$ wait; cat c4.log
BEGIN
0
ERROR:  could not serialize access due to concurrent delete
ROLLBACK
```

A locking read is a write as far as this rule is concerned, because it has to establish the current version of the row in order to lock it. So the read committed technique of taking `FOR UPDATE` on a row before modifying it does not avoid the error here - it only moves it to the `SELECT`.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 5; printf "select v from rr_u where id = 1 for update;\nCOMMIT;\n") | psql -tA > c5.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rr_u set v = 1 where id = 1" && echo "the other session committed v = 1"
the other session committed v = 1
```

```console runnable
$ wait; cat c5.log
BEGIN
0
ERROR:  could not serialize access due to concurrent update
ROLLBACK
```

And an upsert is a write too. `INSERT ... ON CONFLICT DO UPDATE` is often reached for precisely because it handles races at read committed, where it is the safest way to write a row that may or may not exist. At repeatable read, taking the update branch on a row that changed after the snapshot earns the same error.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 5; printf "insert into rr_u values (1, 9) on conflict (id) do update set v = excluded.v;\nCOMMIT;\n") | psql -tA > c6.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rr_u set v = 1 where id = 1" && echo "the other session committed v = 1"
the other session committed v = 1
```

```console runnable
$ wait; cat c6.log
BEGIN
0
ERROR:  could not serialize access due to concurrent update
ROLLBACK
```

## Which writes do not

The rule is about the row, not about the table and not about what the transaction read. A transaction can read row one, watch somebody else change row one, and write row two without complaint - even though its decision to write row two was made from a view of row one that is now wrong.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 5; printf "update rr_u set v = 5 where id = 2;\nCOMMIT;\n") | psql -tA > c7.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rr_u set v = 1 where id = 1" && echo "the other session committed v = 1"
the other session committed v = 1
```

```console runnable
$ wait; cat c7.log
BEGIN
0
UPDATE 1
COMMIT
```

```console runnable
$ psql -tA -F '|' -c "select id, v from rr_u order by id"
1|1
2|5
```

Both transactions committed and both got what they asked for, and if the rule connecting the two rows was an invariant then that invariant is now broken with nothing in the log to say so. That is write skew, and it is the one anomaly repeatable read does not address. The lesson on it in this module builds the case properly.

Two inserts never conflict either, whatever the transaction counted beforehand. There is no older version of a new row to be out of date about.

```console runnable
$ psql -q -c "truncate rr_c" -c "insert into rr_c values (1), (2), (3)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from rr_c;\n"; sleep 5; printf "insert into rr_c values (10);\nCOMMIT;\n") | psql -tA > c8.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into rr_c values (11)" && echo "the other session inserted a row"
the other session inserted a row
```

```console runnable
$ wait; cat c8.log
BEGIN
3
INSERT 0 1
COMMIT
```

```console runnable
$ psql -tAc "select count(*) from rr_c"
5
```

The transaction counted three, inserted one, and committed into a table that now holds five. Its count was correct about the past and wrong about the present, and the server has no basis for objecting.

And a transaction that only reads never fails, however much changes under it.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 5; printf "select v from rr_u where id = 1;\nCOMMIT;\n") | psql -tA > c9.log 2>&1) &
$ until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rr_u set v = 1 where id = 1" && echo "the other session committed v = 1"
the other session committed v = 1
```

```console runnable
$ wait; cat c9.log
BEGIN
0
0
COMMIT
```

Which gives the practical rule for this level: read-only transactions get the strong guarantee for free, and writing transactions buy it with a retry loop.

## Retrying

The loop has to re-run the whole transaction, including the read, because the read is where the stale snapshot came from. Here the first attempt conflicts with a concurrent write of `100` and the second attempt starts from a fresh snapshot and commits.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ (until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update rr_u set v = 100 where id = 1") &
$ n=0; while [ $n -lt 5 ]; do n=$((n + 1)); out=$( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from rr_u where id = 1;\n"; sleep 3; printf "update rr_u set v = v + 1 where id = 1;\nCOMMIT;\n") | psql -q -tA 2>&1 ); if printf '%s' "$out" | grep -q "could not serialize"; then echo "attempt $n: conflict, retrying"; else echo "attempt $n: committed"; break; fi; done
attempt 1: conflict, retrying
attempt 2: committed
```

```console runnable
$ wait; psql -tAc "select v from rr_u where id = 1"
101
```

`101`, which is the other session's `100` plus the one this transaction added on its second attempt. The first attempt left nothing behind at all.

Three properties of that loop are worth naming, and the lesson on retrying serialization failures in this module takes each of them apart. It has a bound, so a permanently conflicting workload fails rather than spinning. It re-runs the read, so the retry computes from current data. And it is safe to retry only because the failed attempt was rolled back whole - which is the guarantee the first module in [[transactions]] established and the reason this error is survivable at all.

## Sharing a snapshot

One feature exists only at this level and above, and it is the reason `pg_dump` uses repeatable read. A transaction can publish its snapshot, and another session can adopt it, so two connections read exactly the same version of the database while both of them keep working independently.

```console runnable
$ psql -q -c "truncate rr_c" -c "insert into rr_c values (1), (2), (3)" && echo reset
reset
```

```console runnable
$ ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect pg_export_snapshot();\n"; sleep 8; printf "COMMIT;\n") | psql -q -tA > snap.txt 2>&1) &
$ until [ -s snap.txt ]; do sleep 0.1; done; psql -q -c "insert into rr_c values (4)" && SN=$(cat snap.txt) && echo "the snapshot id is $(printf '%s' "$SN" | wc -c) characters long"
the snapshot id is 19 characters long
```

The id is written to a file rather than shown, because it is made out of transaction numbers and so differs on every server and every run. What matters is what a session gets by importing it: the exporting transaction's view, taken before the insert.

```console runnable
$ psql -tA -c "BEGIN ISOLATION LEVEL REPEATABLE READ" -c "set transaction snapshot '$SN'" -c "select count(*) from rr_c" -c "COMMIT"
BEGIN
SET
3
COMMIT
```

```console runnable
$ psql -tAc "select count(*) from rr_c"
4
```

Three, from a session that connected after the fourth row was committed. That is how a parallel dump stays consistent: one worker exports, the rest import, and all of them read one instant of the database across however many tables and however many hours. The same mechanism is what makes a logical replication slot's initial copy line up with the stream that follows it, which [[backup-and-restore]] and the replication modules come back to.

Letting the exporter finish releases the snapshot, and with it the right to import it.

```console runnable
$ wait; echo done
done
```

The import is refused at read committed, for the obvious reason that a read committed transaction has nowhere to keep a snapshot between statements - and the level is checked before the id is, so the message is about the level even after the exporter has gone.

```console runnable
$ psql -tA -c "BEGIN" -c "set transaction snapshot '$SN'" -c "ROLLBACK" 2>&1
BEGIN
ERROR:  a snapshot-importing transaction must have isolation level SERIALIZABLE or REPEATABLE READ
ROLLBACK
```

An exported snapshot lives only as long as the transaction that exported it, so the importing session has to connect and import while the exporter is still open. That is why the exporter in a parallel dump sits there doing nothing until every worker has checked in.

## From application code

The driver turns the error into an exception class of its own, which is what makes a retry loop in application code tidy: catch the class, roll back, run the block again. The class name and the code travel together.

```console runnable
$ psql -q -c "truncate rr_u" -c "insert into rr_u values (1, 0), (2, 0)" && echo reset
reset
```

```console runnable
$ printf '%s\n' 'import subprocess, psycopg' 'c = psycopg.connect("dbname=learner")' 'c.isolation_level = psycopg.IsolationLevel.REPEATABLE_READ' 'cur = c.cursor()' 'cur.execute("select v from rr_u where id = 1")' 'print("read:", cur.fetchone()[0])' 'subprocess.run(["psql", "-q", "-c", "update rr_u set v = 1 where id = 1"], check=True)' 'try:' '    cur.execute("update rr_u set v = 2 where id = 1")' 'except psycopg.errors.SerializationFailure as e:' '    print("class:", type(e).__name__)' '    print("sqlstate:", e.sqlstate)' 'c.rollback()' 'cur.execute("select v from rr_u where id = 1")' 'print("after the rollback:", cur.fetchone()[0])' 'c.close()' > rr.py && echo written
written
```

```console runnable
$ python3 rr.py
read: 0
class: SerializationFailure
sqlstate: 40001
after the rollback: 1
```

The rollback is not optional. Until it happens the connection is in the aborted state and every statement on it is refused, which is the single most common way a retry loop fails in practice - the retry runs on a connection nobody rolled back and gets the aborted-state error instead of the real one. More on how drivers handle this in [[from-application-code]].

## Other engines

MySQL with InnoDB calls its default level repeatable read and means something different by it. Plain reads do get one consistent snapshot per transaction, which is why the previous lesson's two reads returned the same number. Writes do not: an update inside a repeatable read transaction reads the latest committed version of the row, not the snapshot, and it does so without any error at all.

```console runnable
$ mysql learner -N -B -e "create table rr_m (id int primary key, v int) engine=innodb; insert into rr_m values (1, 0)" && echo created
created
```

```console runnable
$ ((printf "begin;\nselect v from rr_m where id = 1;\n"; sleep 5; printf "update rr_m set v = v + 10 where id = 1;\nselect v from rr_m where id = 1;\ncommit;\n") | mysql learner -N -B > m1.log 2>&1) &
$ until mysql learner -N -B -e "select count(*) from information_schema.innodb_trx" | grep -qx 1; do sleep 0.1; done; mysql learner -N -B -e "update rr_m set v = 1 where id = 1" && echo "the other session committed v = 1"
the other session committed v = 1
```

```console runnable
$ wait; cat m1.log
0
11
```

Read `0`, add ten, and the answer is `11`. The transaction's own snapshot said the row was `0`, so a reader of this code would predict `10`, and the second select inside the same transaction now reports `11` - the row the update touched is pulled into the transaction's view, while every row it did not touch stays at the snapshot. One transaction, two different ideas of what the data is.

```console runnable
$ mysql learner -N -B -e "select v from rr_m where id = 1"
11
```

Neither engine is wrong here; they are answering different questions. PostgreSQL refuses to let a transaction write over something it cannot see. MySQL lets the write through and quietly repoints that row. Code that relies on the error to catch a lost update is correct on one of them and silently broken on the other, and that is the single most important difference between the two defaults.

SQLite has one writer, so its version of this question is about what happens when a reader decides to become a writer. In write-ahead logging mode a read transaction gets a snapshot and does not block writers, so a reader can sit on its snapshot while the database moves on underneath it.

```console runnable
$ sqlite3 rw.db "pragma journal_mode=wal; create table t (id int, v int); insert into t values (1, 0);"
wal
```

```console runnable
$ ((printf "begin;\nselect v from t where id = 1;\n.system touch ready\n.system sleep 5\nselect v from t where id = 1;\ncommit;\n") | sqlite3 rw.db > l1.log 2>&1) &
$ until [ -f ready ]; do sleep 0.1; done; sqlite3 rw.db "update t set v = 1 where id = 1" && echo "the other connection committed 1"
the other connection committed 1
```

The sentinel file is how this session knows the reader has taken its snapshot - `.system` runs a shell command from inside the sqlite3 script, so the reader can announce itself rather than being guessed at with a sleep.

```console runnable
$ wait; cat l1.log
0
0
```

Two reads, one answer, exactly like repeatable read. Now the same thing where the reader tries to write after the other connection has committed.

```console runnable
$ rm -f ready && sqlite3 rw.db "update t set v = 0 where id = 1" && echo reset
reset
```

```console runnable
$ ((printf "begin;\nselect v from t where id = 1;\n.system touch ready\n.system sleep 5\nupdate t set v = 2 where id = 1;\ncommit;\n") | sqlite3 rw.db > l2.log 2>&1) &
$ until [ -f ready ]; do sleep 0.1; done; sqlite3 rw.db "update t set v = 1 where id = 1" && echo "the other connection committed 1"
the other connection committed 1
```

```console runnable
$ wait; cat l2.log
0
Runtime error near line 5: database is locked (5)
```

```console runnable
$ sqlite3 rw.db "select v from t where id = 1"
1
```

The same failure under a less helpful name. SQLite will not let a transaction holding an old snapshot upgrade to a writer, because that is the one case where it would have to choose between showing stale data and overwriting fresh data - and like PostgreSQL, it refuses. The error is the busy snapshot case, the transaction has to be rolled back and retried from the start, and a busy timeout does not help because waiting cannot make the snapshot current again.

Three engines, and on this question two of them agree: a transaction that reads an old version and then writes is a transaction that has to be prepared to start over.

```quiz
id: rr-when-the-snapshot-is-taken
question: "A transaction issues BEGIN ISOLATION LEVEL REPEATABLE READ, waits six seconds while another session inserts and commits a row, and then runs its first count. What does it count?"
options:
  - text: The new row is included, because the snapshot is taken by the first query and not by BEGIN
    correct: true
  - text: The new row is excluded, because the snapshot is taken when BEGIN runs
    correct: false
  - text: The count fails, because the table changed between BEGIN and the first query
    correct: false
  - text: The new row is excluded, because a repeatable read transaction sees the database as it was when its session connected
    correct: false
explain: "BEGIN marks where the transaction starts and the first statement that needs a snapshot marks where its view of the world starts. This matters whenever something opens a transaction early and uses it later, such as a pool that issues BEGIN on checkout or a driver that opens one and waits for the application."
```

```quiz
id: rr-the-conflict
question: "A repeatable read transaction reads a row, another session updates that row and commits, and then the first transaction updates it. What happens?"
options:
  - text: The update fails with could not serialize access due to concurrent update, SQLSTATE 40001
    correct: true
  - text: The update waits for the lock, re-reads the row and reports zero rows affected
    correct: false
  - text: The update succeeds and overwrites the other session's value
    correct: false
  - text: The update succeeds and the other session's transaction is rolled back instead
    correct: false
explain: "Re-reading the row would mean showing the transaction a version its snapshot says does not exist, and writing over it would mean discarding a change the transaction cannot see. The server refuses instead. The re-read behaviour in the first option is what read committed does."
```

```quiz
id: rr-scope-of-the-failure
question: "After a serialization failure, what can the transaction still do?"
options:
  - text: Nothing but end - every further statement is refused for the aborted state, so the retry has to start from BEGIN
    correct: true
  - text: Retry the failed statement, which will succeed because the row is no longer locked
    correct: false
  - text: Rewind to a savepoint taken before the statement and carry on with a fresh snapshot
    correct: false
  - text: Commit, since only the failed statement was rolled back
    correct: false
explain: "The failure aborts the transaction like any other statement error. A savepoint does not help either, because the stale thing is the snapshot and the snapshot belongs to the transaction. The application has to be able to replay the whole transaction, read included."
```

```quiz
id: rr-locking-read
question: "A repeatable read transaction reads a row, and after a concurrent commit it issues select ... for update on that row. What happens?"
options:
  - text: The same serialization failure, because a locking read has to establish the row's current version
    correct: true
  - text: It returns the snapshot's version, since SELECT never fails at this level
    correct: false
  - text: It returns the newly committed version, because FOR UPDATE always reads the latest row
    correct: false
  - text: It blocks until the transaction holding the row ends, and then returns the new version
    correct: false
explain: "The read committed habit of locking a row before modifying it does not avoid the error here, it only moves it to the SELECT. The same is true of INSERT ... ON CONFLICT DO UPDATE when the update branch lands on a row that changed after the snapshot."
```

```quiz
id: rr-no-conflict
question: "Which of these does NOT raise a serialization failure at repeatable read?"
options:
  - text: Reading row one, watching another session change row one, and then updating row two
    correct: true
  - text: Reading a row and updating it after another session deleted it
    correct: false
  - text: Reading a row and taking FOR UPDATE on it after another session updated it
    correct: false
  - text: Reading a row and upserting it after another session updated it
    correct: false
explain: "The rule is about the row being written, not about what the transaction read. Writing an untouched row is allowed even though the decision to write it came from a view of another row that is now wrong. That gap is write skew, and it is what serializable exists to close."
```

```quiz
id: rr-what-it-costs
question: "A repeatable read transaction takes its snapshot and then sits idle for an hour, having only read one small table. What does that cost?"
options:
  - text: Vacuum cannot remove rows that were visible to that snapshot anywhere in the database, so unrelated tables bloat
    correct: true
  - text: Nothing measurable, since the transaction holds no locks and has written nothing
    correct: false
  - text: Only the one table it read is affected, because the snapshot records which relations it touched
    correct: false
  - text: Writers to the tables it read block until it ends
    correct: false
explain: "A snapshot is a promise that rows visible to it stay readable, and the horizon it pins is database-wide. A verbose vacuum reports the rows as dead but not yet removable, and reclaims them the moment the transaction ends. Nothing is blocked - the cost is paid in space and in planning estimates."
```

```quiz
id: rr-exported-snapshot
question: "What is true of a snapshot exported with pg_export_snapshot?"
options:
  - text: It can only be imported by a repeatable read or serializable transaction, and only while the exporting transaction is still open
    correct: true
  - text: It can be imported by any transaction at any level, which is how pg_dump works
    correct: false
  - text: It is written to disk and can be imported after the exporting session has disconnected
    correct: false
  - text: It makes the importing session read-only for the rest of its life
    correct: false
explain: "A read committed transaction has nowhere to keep a snapshot between statements, so the import is refused with a message naming the two levels that can take one. The snapshot also lives only as long as its exporter, which is why the exporter in a parallel dump waits until every worker has imported."
```

```quiz
id: rr-mysql
question: "The same scenario in MySQL with InnoDB at its default level: read 0, another session commits 1, then update ... set v = v + 10. What is the row afterwards?"
options:
  - text: 11, with no error, and a later read in the same transaction reports 11 while other rows still show the snapshot
    correct: true
  - text: 10, because the transaction's snapshot says the row is 0
    correct: false
  - text: The transaction fails with a serialization error, as PostgreSQL does
    correct: false
  - text: 1, because the update is refused and the other session's value stands
    correct: false
explain: "InnoDB gives plain reads a consistent snapshot per transaction and gives writes the latest committed version, with no error. Code that relies on the error to catch a lost update is correct on PostgreSQL and silently broken on MySQL, which is the most important difference between the two defaults."
```

```quiz
id: rr-retry-loop
question: "A retry loop around 40001 is written in application code. What must it do?"
options:
  - text: Roll back, then re-run the whole transaction including its reads, with a bound on the number of attempts
    correct: true
  - text: Re-send only the statement that failed, on the same connection, until it succeeds
    correct: false
  - text: Roll back to a savepoint taken before the failing statement and re-send from there
    correct: false
  - text: Re-run the transaction without rolling back, since the server already rolled it back
    correct: false
explain: "The read is where the stale snapshot came from, so a retry that reuses the old values computes the same wrong answer. The rollback is not optional either - until it happens the connection is in the aborted state and the retry gets the aborted-state error rather than the real one, which is the most common way a retry loop fails in practice."
```

```mistakes
- mistake: Treating a serialization failure as a statement-level error and re-sending the statement.
  fix: It aborts the transaction, so the next statement is refused for the state. The retry starts at BEGIN and re-runs everything, reads included.
- mistake: Retrying on a connection that was never rolled back.
  fix: The connection sits in the aborted state and every attempt gets the aborted-state error instead of the real one. Roll back first, then retry.
- mistake: Taking a savepoint before the write so a conflict can be rewound.
  fix: The stale thing is the snapshot and the snapshot belongs to the transaction, not to the subtransaction. A rewind leaves the same snapshot in place.
- mistake: Locking the row with FOR UPDATE to avoid the conflict.
  fix: A locking read has to establish the row's current version, so it earns the same error - the failure moves to the SELECT. That habit is a read committed technique.
- mistake: Assuming INSERT with ON CONFLICT DO UPDATE is safe at this level because it is safe at read committed.
  fix: Taking the update branch on a row that changed after the snapshot raises the same error. The upsert solves a different problem, which is whether the row exists.
- mistake: Expecting repeatable read to protect an invariant that spans two rows.
  fix: It only refuses writes to rows that changed. Reading one row and writing another is allowed, and that is write skew - the anomaly serializable exists to stop.
- mistake: Leaving a repeatable read reporting transaction open while a human looks at the first page of results.
  fix: Its snapshot pins the vacuum horizon for every table in the database. Read what is needed, commit, and hold the rows in the application.
- mistake: Issuing BEGIN early and assuming the snapshot dates from then.
  fix: The first query takes the snapshot. A pool that opens a transaction on checkout gives a view of whenever the first statement ran, which can be much later.
- mistake: Porting code that relies on 40001 to MySQL and expecting the same protection.
  fix: InnoDB lets the write through against the latest version with no error at all. The lost update the error was catching comes back, silently.
- mistake: Saving an exported snapshot id to use later.
  fix: It is valid only while the exporting transaction is open, and only for a repeatable read or serializable importer. Keep the exporter open until every reader has imported.
```

## Practice

```task
id: xq-one-snapshot
title: One snapshot, and what holding it costs
goal: |
  Work in `/home/learner/lab/rr-lab/one`. The table `xq_a (id int)` holds three rows, and `xq_d (id int)`
  holds a thousand rows and has just been vacuumed.

  Open a repeatable read transaction that counts `xq_a`, pauses long enough for another session to
  insert one row and commit, and counts `xq_a` again. Record both counts.

  Put `xq_a` back to three rows. Now open a repeatable read transaction that does nothing at all for
  a few seconds, insert and commit one row from another session during that pause, and only then run
  the transaction's first count. Record that count.

  Then open a repeatable read transaction, let it take a snapshot, and only afterwards delete every
  row of `xq_d` and run a verbose vacuum on it. Keep the line that starts with the word tuples. Let
  the transaction end and run the same vacuum again, keeping the same line.

  Write four files:

  - `held.txt`: two lines, the two counts from the first transaction.
  - `late.txt`: one line, the count from the transaction whose first query ran after the insert.
  - `blocked.txt`: one line, the tuples line from the vacuum that ran while the snapshot was held.
  - `freed.txt`: one line, the tuples line from the vacuum that ran after it was released.
folder: /home/learner/lab/rr-lab/one
setup: |
  mkdir -p /home/learner/lab/rr-lab/one
  rm -f /home/learner/lab/rr-lab/one/*.txt /home/learner/lab/rr-lab/one/*.log
  psql -q -c "DROP TABLE IF EXISTS xq_a" -c "DROP TABLE IF EXISTS xq_d" -c "create table xq_a (id int)" -c "insert into xq_a values (1), (2), (3)" -c "create table xq_d (id int)" -c "insert into xq_d select generate_series(1, 1000)" -c "vacuum xq_d" 2>/dev/null
hints:
  - 'Poll pg_stat_activity for a session in the idle in transaction state to know the other transaction has run its first statement, rather than guessing with a sleep.'
  - 'A transaction that has run no statement at all is also idle in transaction, so the second case cannot use that poll to decide when to insert - any moment during its pause will do.'
  - 'The verbose vacuum detail lines go to stderr and start at the beginning of the line, so grep for a pattern anchored with a caret.'
checks:
  - name: The snapshot was held across both counts
    run: cd /home/learner/lab/rr-lab/one && test -s held.txt && cat held.txt
    expect: |
      3
      3
  - name: The snapshot was taken by the first query, not by BEGIN
    run: cd /home/learner/lab/rr-lab/one && test -s late.txt && cat late.txt
    expect: |
      4
  - name: Nothing could be removed while the snapshot was held
    run: cd /home/learner/lab/rr-lab/one && test -s blocked.txt && cat blocked.txt
    expect: |
      tuples: 0 removed, 1000 remain, 1000 are dead but not yet removable
  - name: Everything was removed once it was released
    run: cd /home/learner/lab/rr-lab/one && test -s freed.txt && cat freed.txt
    expect: |
      tuples: 1000 removed, 0 remain, 0 are dead but not yet removable
solution: |
  cd /home/learner/lab/rr-lab/one
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from xq_a;\n"; sleep 6; printf "select count(*) from xq_a;\nCOMMIT;\n") | psql -q -tA > a.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into xq_a values (4)"
  wait
  cat a.log > held.txt
  psql -q -c "truncate xq_a" -c "insert into xq_a values (1), (2), (3)"
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\n"; sleep 5; printf "select count(*) from xq_a;\nCOMMIT;\n") | psql -q -tA > b.log 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "insert into xq_a values (4)"
  wait
  cat b.log > late.txt
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect count(*) from xq_a;\n"; sleep 10; printf "COMMIT;\n") | psql -q -tA > /dev/null 2>&1) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "delete from xq_d"; psql -c "vacuum (verbose) xq_d" 2>&1 | grep -E "^tuples:" > blocked.txt
  wait
  psql -c "vacuum (verbose) xq_d" 2>&1 | grep -E "^tuples:" > freed.txt
  cat held.txt late.txt blocked.txt freed.txt
```

```task
id: xq-the-conflict
title: Four ways to be told the snapshot is out of date
goal: |
  Work in `/home/learner/lab/rr-lab/two`. The table `xq_b (id int primary key, v int)` holds the rows
  `(1, 0)` and `(2, 0)`.

  Open a repeatable read transaction that reads row `1`, pause while another session updates that row
  and commits, and then update it from the first transaction. Keep the ERROR line.

  Do the same again, but have the other session delete the row instead of updating it. Keep that
  ERROR line too, and notice that it is not the same sentence.

  Do it a third time, and after the failing statement send one more statement in the same transaction.
  Keep the error that second statement received.

  Do it a fourth time with the verbosity turned up, and keep only the five characters of the SQLSTATE.

  Write four files:

  - `update.txt`: one line, the ERROR line when the other session updated the row.
  - `delete.txt`: one line, the ERROR line when the other session deleted it.
  - `aborted.txt`: one line, the error the statement after the failure received.
  - `sqlstate.txt`: one line, the five characters of the code.
folder: /home/learner/lab/rr-lab/two
setup: |
  mkdir -p /home/learner/lab/rr-lab/two
  rm -f /home/learner/lab/rr-lab/two/*.txt /home/learner/lab/rr-lab/two/*.log
  psql -q -c "DROP TABLE IF EXISTS xq_b" -c "create table xq_b (id int primary key, v int)" -c "insert into xq_b values (1, 0), (2, 0)" 2>/dev/null
hints:
  - 'Put the reading transaction in the background with a sleep between its two statements, and poll pg_stat_activity before the other session writes.'
  - 'The backslash command that raises verbosity has to reach psql as the first line of its input, which means doubling the backslash inside a printf.'
  - 'A verbose ERROR line puts the code in its second whitespace-separated field, with a colon stuck to the end of it.'
checks:
  - name: A concurrent update
    run: cd /home/learner/lab/rr-lab/two && test -s update.txt && cat update.txt
    expect: |
      ERROR:  could not serialize access due to concurrent update
  - name: A concurrent delete says so
    run: cd /home/learner/lab/rr-lab/two && test -s delete.txt && cat delete.txt
    expect: |
      ERROR:  could not serialize access due to concurrent delete
  - name: The transaction is over, not the statement
    run: cd /home/learner/lab/rr-lab/two && test -s aborted.txt && cat aborted.txt
    expect: |
      ERROR:  current transaction is aborted, commands ignored until end of transaction block
  - name: The code a retry loop keys on
    run: cd /home/learner/lab/rr-lab/two && test -s sqlstate.txt && cat sqlstate.txt
    expect: |
      40001
solution: |
  cd /home/learner/lab/rr-lab/two
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from xq_b where id = 1;\n"; sleep 5; printf "update xq_b set v = 2 where id = 1;\nCOMMIT;\n") | psql -tA 2>&1 | grep -E "^ERROR" > update.txt) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update xq_b set v = 1 where id = 1"
  wait
  psql -q -c "truncate xq_b" -c "insert into xq_b values (1, 0), (2, 0)"
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from xq_b where id = 1;\n"; sleep 5; printf "update xq_b set v = 2 where id = 1;\nCOMMIT;\n") | psql -tA 2>&1 | grep -E "^ERROR" > delete.txt) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "delete from xq_b where id = 1"
  wait
  psql -q -c "truncate xq_b" -c "insert into xq_b values (1, 0), (2, 0)"
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from xq_b where id = 1;\n"; sleep 5; printf "update xq_b set v = 2 where id = 1;\nselect 1;\nCOMMIT;\n") | psql -tA 2>&1 | grep -E "^ERROR" | tail -1 > aborted.txt) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update xq_b set v = 1 where id = 1"
  wait
  psql -q -c "truncate xq_b" -c "insert into xq_b values (1, 0), (2, 0)"
  ((printf "\\\\set VERBOSITY verbose\nBEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from xq_b where id = 1;\n"; sleep 5; printf "update xq_b set v = 2 where id = 1;\nCOMMIT;\n") | psql -tA 2>&1 | grep -E "^ERROR" | awk '{print $2}' | tr -d ':' > sqlstate.txt) &
  until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update xq_b set v = 1 where id = 1"
  wait
  cat update.txt delete.txt aborted.txt sqlstate.txt
```

```task
id: xq-retry-and-share
title: A retry loop and a shared snapshot
goal: |
  Work in `/home/learner/lab/rr-lab/three`. The table `xq_u (id int primary key, v int)` holds
  `(1, 0)` and `xq_c (id int)` holds three rows.

  Write a loop that runs this transaction at repeatable read, up to five times: read `v` from `xq_u`,
  pause, then set `v` to one more than the value it read, and commit. Arrange for another session to
  commit `v = 100` while the first attempt is holding its snapshot, so that the first attempt fails
  and the second succeeds. For each attempt write one word - `conflict` if it could not serialize,
  `committed` if it went through - and stop at the first success.

  Then have one session open a repeatable read transaction and export its snapshot. While that
  session is still open, insert and commit a row into `xq_c` from somewhere else, and then have a
  third session import the snapshot and count `xq_c`.

  Finally, try to import that same snapshot into a read committed transaction and keep the ERROR line.

  Write four files:

  - `attempts.txt`: one word per attempt, in order.
  - `value.txt`: one line, the value of `xq_u` row `1` at the end.
  - `shared.txt`: one line, the count the importing session saw.
  - `refused.txt`: one line, the ERROR line from importing into a read committed transaction.
folder: /home/learner/lab/rr-lab/three
setup: |
  mkdir -p /home/learner/lab/rr-lab/three
  rm -f /home/learner/lab/rr-lab/three/*.txt /home/learner/lab/rr-lab/three/*.log
  psql -q -c "DROP TABLE IF EXISTS xq_u" -c "DROP TABLE IF EXISTS xq_c" -c "create table xq_u (id int primary key, v int)" -c "insert into xq_u values (1, 0)" -c "create table xq_c (id int)" -c "insert into xq_c values (1), (2), (3)" 2>/dev/null
hints:
  - 'Put the competing write in the background with the same idle in transaction poll in front of it, so it fires once, during the first attempt.'
  - 'The exported id is made of transaction numbers and differs every run, so write it to a file and read it back into a shell variable rather than typing it.'
  - 'An exported snapshot is only valid while its exporting transaction is open, so the importing session has to run before that transaction commits.'
checks:
  - name: The first attempt conflicted and the second committed
    run: cd /home/learner/lab/rr-lab/three && test -s attempts.txt && cat attempts.txt
    expect: |
      conflict
      committed
  - name: The retry computed from the current value
    run: cd /home/learner/lab/rr-lab/three && test -s value.txt && cat value.txt
    expect: |
      101
  - name: The importing session saw the exporter's view
    run: cd /home/learner/lab/rr-lab/three && test -s shared.txt && cat shared.txt
    expect: |
      3
  - name: Read committed cannot import a snapshot
    run: cd /home/learner/lab/rr-lab/three && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  a snapshot-importing transaction must have isolation level SERIALIZABLE or REPEATABLE READ
solution: |
  cd /home/learner/lab/rr-lab/three
  (until psql -tAc "select count(*) from pg_stat_activity where state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done; psql -q -c "update xq_u set v = 100 where id = 1") &
  n=0; while [ $n -lt 5 ]; do n=$((n + 1)); out=$( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect v from xq_u where id = 1;\n"; sleep 3; printf "update xq_u set v = v + 1 where id = 1;\nCOMMIT;\n") | psql -q -tA 2>&1 ); if printf '%s' "$out" | grep -q "could not serialize"; then echo conflict >> attempts.txt; else echo committed >> attempts.txt; break; fi; done
  wait
  psql -q -tAc "select v from xq_u where id = 1" > value.txt
  ((printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nselect pg_export_snapshot();\n"; sleep 8; printf "COMMIT;\n") | psql -q -tA > snap.txt 2>&1) &
  until [ -s snap.txt ]; do sleep 0.1; done; psql -q -c "insert into xq_c values (4)"; SN=$(cat snap.txt); psql -q -tA -c "BEGIN ISOLATION LEVEL REPEATABLE READ" -c "set transaction snapshot '$SN'" -c "select count(*) from xq_c" -c "COMMIT" > shared.txt
  wait
  psql -tA -c "BEGIN" -c "set transaction snapshot '$SN'" -c "ROLLBACK" 2>&1 | grep -E "^ERROR" > refused.txt
  cat attempts.txt value.txt shared.txt refused.txt
```
