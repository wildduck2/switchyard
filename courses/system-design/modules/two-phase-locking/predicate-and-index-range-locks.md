---
id: predicate-and-index-range-locks
title: "Predicate and range locks"
summary: "Row locks lock rows that exist. A phantom is a row that does not exist yet: one transaction reads a range, another inserts a new row into that range, and the first transaction's view of the range silently changes under it. No row lock can stop that, because there was no row to lock. The textbook fix is a predicate lock on the condition itself; the practical fix every engine ships is an index-range (next-key) lock that locks the gaps between rows as well as the rows. This lesson reproduces a phantom and then stops it cold with MySQL InnoDB's next-key lock, reading the gap locks out of performance_schema and capturing the insert that had to wait for the range."
minutes: 34
objectives:
  - "Define a phantom: a read of a range whose result changes because another transaction inserted a matching row the reader could not have locked"
  - Explain why row locks cannot prevent a phantom and why a predicate lock on the condition can
  - "Explain the index-range (next-key) lock as the practical approximation of a predicate lock: lock the gaps as well as the rows"
  - Reproduce a phantom under a point-locking read and then prevent it with a next-key range lock in InnoDB
  - Read the gap and next-key locks from performance_schema.data_locks and capture the insert that blocked on the range
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8), Predicate and Index-Range Locks"
    url: https://dataintensive.net/
  - title: "MySQL 8.4 Reference Manual: InnoDB Locking"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-locking.html
resources:
  - title: "MySQL 8.4 Reference Manual: Locks Set by Different SQL Statements in InnoDB"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-locks-set.html
    kind: reference
  - title: "MySQL 8.4 Reference Manual: The data_locks table"
    url: https://dev.mysql.com/doc/refman/8.4/en/performance-schema-data-locks-table.html
    kind: reference
---

Row locks have a blind spot, and it is not a small one. A lock protects a row that exists. It can do
nothing about a row that does not exist yet, because there is nothing there to lock. That gap is where
the **phantom** lives, and the phantom is the anomaly that separates "serializable" from everything
that merely looks like it.

Picture a transaction that asks a question about a range: "how many meetings are booked in room 7
between 2pm and 3pm?" It reads the rows, gets two, and makes a decision based on that -- say, it books
a third, because two is under the limit. Meanwhile a second transaction asks the same question, also
gets two, and also books. Each transaction locked every row it read. Neither broke a single row lock.
And yet the room is now triple-booked, because the thing that mattered was not any row that existed
when they looked -- it was the *set of rows matching a predicate*, and that set changed when each of
them inserted into it. The rows they locked were not the rows that caused the harm.

```mermaid
sequenceDiagram
  participant A as Txn A
  participant DB as room 7, 2-3pm
  participant B as Txn B
  A->>DB: SELECT count(*) WHERE room=7 AND slot -> 2
  B->>DB: SELECT count(*) WHERE room=7 AND slot -> 2
  A->>DB: INSERT meeting (room 7, 2-3pm)
  B->>DB: INSERT meeting (room 7, 2-3pm)
  Note over DB: both saw 2, both inserted; now 4
```

This is write skew's close cousin, and under plain row locking it is unstoppable. You cannot lock a
row that has not been inserted. So two-phase locking, to deliver true serializability, needs a lock on
something other than a row.

## Predicate locks, and the lock everyone actually ships

The clean theoretical answer is the **predicate lock**, proposed in the same 1976 paper that gave us
2PL. Instead of locking rows, you lock a *condition*: `room = 7 AND slot BETWEEN 2pm AND 3pm`. Any
transaction that wants to insert, update, or delete a row that would match that predicate must wait,
even though the row does not exist yet. A predicate lock locks the future. It is exactly what
serializability needs.

It is also brutally expensive. Checking whether an arbitrary new row matches an arbitrary set of held
predicates, on every write, is a lot of work, and the predicates can be anything. So no mainstream
engine implements general predicate locks for blocking. Instead they approximate it with something
tied to the one structure that already organizes rows by value: the **index**.

An **index-range lock**, or in InnoDB's name a **next-key lock**, locks a stretch of the index rather
than a single entry. It is the combination of a lock on an index record and a **gap lock** on the gap
just before it -- the empty space between one indexed value and the next. Lock the range `[2pm, 3pm]`
on the index over `slot`, and you have locked not just the rows that are there but the *gaps between
and around them*, so no one can insert a new row into that range until you are done. It is a coarser
instrument than a true predicate lock -- it can lock more than the predicate strictly covers, which
costs concurrency -- but it is cheap, because the index is already sorted by exactly the value the
range is expressed in. This is the lock that actually stops phantoms in production, and you are about
to watch it work.

(Postgres takes a different road to the same guarantee: under `SERIALIZABLE` it uses MVCC plus
lightweight predicate locks called SIReadLocks that *detect* a dangerous read-write pattern and
**abort** one transaction rather than block it. That is serializable snapshot isolation, the next
module. Here we want the blocking version, so we use InnoDB, which takes real range locks.)

## Stand up MySQL and seed a gap

InnoDB's default isolation level is `REPEATABLE READ`, and under it a locking read takes next-key
locks -- which is exactly what we want to see. Start a MySQL container (the lab password is a
shortcut, never a production value):

```console runnable
$ docker run -d --name rng -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4
20ebf70cf9d9a7ff07b80d2017504985cce3766d6d6770dfaa71dab543cc90ee
$ wait-for "docker exec rng mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
```

Make a table whose primary key leaves gaps -- rows at 10, 20 and 30, so the ranges between them are
genuinely empty and a new row can be inserted into one:

```console runnable
$ docker exec rng mysql -uroot -prootpass 2>/dev/null -e "CREATE DATABASE lab; USE lab; CREATE TABLE t (id int PRIMARY KEY, v int); INSERT INTO t VALUES (10, 100), (20, 200), (30, 300)"; echo
```

## First, let the phantom in

To show that row locks alone cannot stop a phantom, run the locking read under `READ COMMITTED`, where
InnoDB takes **no gap locks** -- it locks only the rows that actually match, record by record. Open a
transaction that locks the range `(10, 20)` for update and holds it:

```console runnable
$ docker exec -d rng mysql -uroot -prootpass lab -e "SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED; START TRANSACTION; SELECT * FROM t WHERE id BETWEEN 11 AND 19 FOR UPDATE; SELECT SLEEP(12); COMMIT;"; echo
```

There are no rows between 11 and 19, so under `READ COMMITTED` this locks nothing at all -- there are
no records to lock and no gaps are locked. A second transaction can insert straight into the range:

```console runnable
$ wait-for 'docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM information_schema.innodb_trx" 2>/dev/null | grep -vqx 0' --timeout 15
$ docker exec rng mysql -uroot -prootpass lab -e "INSERT INTO t VALUES (15, 150)"; echo
mysql: [Warning] Using a password on the command line interface can be insecure.
$ docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM t WHERE id BETWEEN 11 AND 19"
mysql: [Warning] Using a password on the command line interface can be insecure.
1
```

The insert returned immediately and the count is now 1. Had the first transaction re-run its
`SELECT`, it would see a row that was not there before: a phantom. Row-level locking did not and could
not prevent it. Clean up the phantom row before the next run:

```console runnable
$ wait-for 'docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM information_schema.innodb_trx" 2>/dev/null | grep -qx 0' --timeout 20
$ docker exec rng mysql -uroot -prootpass lab -e "DELETE FROM t WHERE id = 15"; echo
mysql: [Warning] Using a password on the command line interface can be insecure.
```

## Now lock the range

Run the identical locking read under `REPEATABLE READ`, InnoDB's default. Now the `SELECT ... FOR
UPDATE` over a range takes a **next-key lock**: it locks the gap between 10 and 20, so nothing can be
inserted into it:

```console runnable
$ docker exec -d rng mysql -uroot -prootpass lab -e "SET SESSION TRANSACTION ISOLATION LEVEL REPEATABLE READ; START TRANSACTION; SELECT * FROM t WHERE id BETWEEN 11 AND 19 FOR UPDATE; SELECT SLEEP(12); COMMIT;"; echo
$ wait-for 'docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM performance_schema.data_locks WHERE lock_type = '\''RECORD'\''" 2>/dev/null | grep -vqx 0' --timeout 15
```

Read the locks InnoDB is holding. `performance_schema.data_locks` names them, and the `LOCK_MODE`
column is where the gap shows up -- you will see modes like `X,GAP` (a pure gap lock) alongside the
record locks:

```console runnable
$ docker exec rng mysql -uroot -prootpass lab -e "SELECT index_name, lock_type, lock_mode, lock_status, lock_data FROM performance_schema.data_locks WHERE object_name = 't'"
mysql: [Warning] Using a password on the command line interface can be insecure.
index_name	lock_type	lock_mode	lock_status	lock_data
NULL	TABLE	IX	GRANTED	NULL
PRIMARY	RECORD	X,GAP	GRANTED	20
```

That `GAP` in the mode is the range lock made visible -- InnoDB has locked the empty space around the
predicate, not just rows that exist. Send the same insert as before. This time it has nowhere to go:
the gap it wants to insert into is locked, so it **blocks**.

```console runnable
$ docker exec -d rng mysql -uroot -prootpass lab -e "INSERT INTO t VALUES (15, 150)"; echo
$ wait-for 'docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM performance_schema.data_lock_waits" 2>/dev/null | grep -qx 1' --timeout 15
```

`data_lock_waits` has one row, which is the whole point: a wait that did not exist in the
`READ COMMITTED` run. The join below names the blocking side and the blocked side together -- the gap
lock on one transaction, the insert's request on the other:

```console runnable
$ docker exec rng mysql -uroot -prootpass lab -e "SELECT w.requesting_engine_transaction_id AS waiter, w.blocking_engine_transaction_id AS blocker, l.lock_mode
>      FROM performance_schema.data_lock_waits w
>      JOIN performance_schema.data_locks l ON l.engine_transaction_id = w.blocking_engine_transaction_id
>      WHERE l.lock_type = 'RECORD'"
mysql: [Warning] Using a password on the command line interface can be insecure.
waiter	blocker	lock_mode
1822	1821	X,GAP
```

The insert sits there until the first transaction commits and drops its range lock, and only then does
it go in -- which means while the first transaction was deciding, no phantom could appear in the range
it had read. That is serializable behaviour, bought with a lock on a range instead of on rows. Wait
for the first transaction to end and the insert to land:

```console runnable
$ wait-for 'docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM t WHERE id = 15" 2>/dev/null | grep -qx 1' --timeout 20
$ docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM t WHERE id BETWEEN 11 AND 19"
mysql: [Warning] Using a password on the command line interface can be insecure.
1
```

Tear it down:

```console runnable
$ docker rm -f rng
rng
```

A phantom is a row that did not exist when you looked, so no row lock can defend against it. True
serializability needs a lock on the predicate -- the condition -- not on rows, and that is what a
predicate lock is. Because general predicate locks are too expensive to enforce by blocking, engines
approximate them with index-range locks: InnoDB's next-key lock locks the gaps in the index as well as
the records, so an insert into a range someone else has read must wait. You watched it fail to stop a
phantom under point locking and then stop it cleanly once the gap was locked, and you read the gap
lock straight out of `performance_schema`. The range lock is more expensive and locks more than the
predicate strictly requires -- which is a down payment on the cost the final lesson of this module
measures.

```quiz
id: pr-what-is-phantom
question: "What is a phantom, and why can't a row lock prevent it?"
options:
  - text: "A transaction reads a set of rows matching a condition, another transaction inserts a new row that also matches, and the first transaction's result set changes -- a row lock can't help because the new row did not exist to be locked when the read happened"
    correct: true
  - text: "A transaction reads a row and another transaction deletes it, so the row vanishes mid-transaction; row locks cannot protect deleted rows"
    correct: false
  - text: "A transaction sees its own uncommitted writes as if they were committed, which no lock can prevent"
    correct: false
  - text: "Two transactions update the same row and one update is silently lost, because the row lock was released too early"
    correct: false
explain: "A phantom is about the set of rows matching a predicate, not about any single existing row. You can lock every row your query returned and still be blindsided, because the harm comes from a row that gets inserted into the range after you read it -- a row that was not there to lock. Preventing it requires locking the condition or the index range, not the rows. (A disappearing or lost-update problem is a different anomaly, handled by ordinary row locks.)"
```

```quiz
id: pr-predicate-vs-range
question: "Why do real database engines use index-range (next-key) locks instead of true predicate locks?"
options:
  - text: "A general predicate lock would require checking every write against arbitrary held conditions, which is too expensive; an index-range lock reuses the already-sorted index to lock a stretch of values cheaply, at the cost of sometimes locking more than the predicate needs"
    correct: true
  - text: "Predicate locks are not powerful enough to stop phantoms, so range locks are strictly necessary"
    correct: false
  - text: "Index-range locks are exact where predicate locks are approximate, so they allow more concurrency"
    correct: false
  - text: "Predicate locks only work on primary keys, while range locks work on any column"
    correct: false
explain: "A predicate lock is the exact tool -- it locks precisely the condition -- but enforcing it by blocking means testing every insert, update and delete against every held predicate, which is impractical for arbitrary conditions. The index-range lock is the pragmatic approximation: the index already orders rows by value, so locking a contiguous range of index entries plus the gaps between them is cheap. The trade is that it can lock more than the predicate strictly covers, which reduces concurrency but keeps the check fast."
```

```quiz
id: pr-gap-lock
question: "Under InnoDB REPEATABLE READ, a transaction runs SELECT * FROM t WHERE id BETWEEN 11 AND 19 FOR UPDATE on a table with rows only at id 10, 20, 30. Another transaction tries INSERT INTO t VALUES (15, ...). What happens, and why?"
options:
  - text: "The insert blocks, because the range read took a next-key lock that includes a gap lock on the empty space between 10 and 20, so a new row cannot be inserted there until the first transaction commits"
    correct: true
  - text: "The insert succeeds immediately, because there are no rows between 11 and 19 to lock"
    correct: false
  - text: "The insert fails with a duplicate-key error, since 15 falls inside the locked range"
    correct: false
  - text: "The insert blocks only if a row already exists at id 15, otherwise it proceeds"
    correct: false
explain: "InnoDB's default REPEATABLE READ makes a locking range read take next-key locks, which combine a record lock with a gap lock on the gap before each record. The range 11-19 has no rows, but the gap between the existing 10 and 20 is locked, so an insert of id=15 lands in a locked gap and must wait. That is precisely the phantom-prevention a row lock cannot give you; under READ COMMITTED, where InnoDB takes no gap locks, the same insert would go straight in."
```

```quiz
id: pr-postgres-contrast
question: "How does PostgreSQL's SERIALIZABLE isolation prevent the same phantom, compared to InnoDB's next-key lock?"
options:
  - text: "Postgres uses MVCC plus lightweight predicate locks (SIReadLocks) that detect a dangerous read-write pattern and abort one transaction, rather than blocking the insert with a range lock"
    correct: true
  - text: "Postgres takes the identical gap locks as InnoDB, so the insert blocks the same way"
    correct: false
  - text: "Postgres cannot prevent phantoms at all, which is why it has no SERIALIZABLE level"
    correct: false
  - text: "Postgres locks the whole table on any ranged SELECT, which is coarser but also stops the phantom"
    correct: false
explain: "InnoDB prevents the phantom pessimistically: it blocks the conflicting insert with a next-key range lock until the reader commits. Postgres prevents it optimistically under SERIALIZABLE: it lets both transactions run, tracks the read-write dependencies with SIReadLock predicate locks, and if a cycle that would violate serializability forms, it aborts one transaction with a serialization failure for the application to retry. Same guarantee, opposite strategy -- blocking versus detect-and-abort -- which is the 2PL-versus-SSI contrast the next module is built on."
```

```mistakes
- mistake: "Thinking SELECT ... FOR UPDATE on a range is enough to stop phantoms regardless of isolation level"
  fix: "It depends entirely on the isolation level, because that determines whether gap locks are taken. Under InnoDB READ COMMITTED a ranged FOR UPDATE takes only record locks on rows that exist, so a new row can still be inserted into the range -- the phantom gets in. You need REPEATABLE READ (or SERIALIZABLE) for the next-key lock that locks the gaps. Check the isolation level before trusting a locking read to hold a range."
- mistake: "Assuming gap locks cost nothing because the gap holds no rows"
  fix: "A gap lock blocks every insert into a stretch of index values, so it can serialize many transactions that never touch the same row -- they only touch the same gap. On a hot range this is a concurrency sink that is invisible if you only look at row contention. Keep locking range reads narrow, and prefer not to hold them open across slow work."
- mistake: "Expecting PostgreSQL to block an insert into a range the way InnoDB does"
  fix: "Postgres SERIALIZABLE does not block the insert; it lets it proceed and may later abort one of the transactions with a serialization_failure (SQLSTATE 40001) when it detects the dangerous structure. If you port a design that relied on InnoDB's blocking range lock to Postgres, you must add retry logic for the aborts, because the prevention is detect-and-abort, not wait."
- mistake: "Reading only innodb row-lock counts and concluding there is no contention"
  fix: "Gap and next-key locks show up in performance_schema.data_locks with a LOCK_MODE containing GAP, and waits on them show up in data_lock_waits just like record-lock waits. A workload can have near-zero same-row contention and heavy gap contention at the same time. Query data_locks for GAP modes and data_lock_waits for the blocked requests to see the full picture."
```

## Practice

```task
id: pr-stop-the-phantom
title: "Let a phantom in, then lock the range to stop it"
goal: |
  The setup has started a MySQL container `rng` with database `lab` and a table
  `t (id int primary key, v int)` holding rows at id 10, 20 and 30, and has truncated
  `/tmp/evidence.jsonl`.

  Show that a next-key range lock stops a phantom insert that a point lock could not.

  1. Open a transaction under `REPEATABLE READ` that runs `SELECT * FROM t WHERE id BETWEEN 11 AND 19
     FOR UPDATE` and holds it open with `SLEEP`, detached. This takes a gap lock on the empty range
     between 10 and 20.
  2. Wait until InnoDB is holding a record/gap lock on `t`.
  3. Send `INSERT INTO t VALUES (15, 150)` detached -- it must block on the locked gap.
  4. Wait until exactly one lock wait exists, then capture `cap insert_blocked n=<count of rows in
     performance_schema.data_lock_waits>`.
  5. Wait until the first transaction has committed and the insert has landed (row 15 now exists), and
     capture `cap inserted id=15`.

  The block is a transient race, so wait for the lock-wait state and capture it rather than asserting
  on the live moment.
folder: /home/learner/lab
hints:
  - "Hold the range lock open with: docker exec -d rng mysql -uroot -prootpass lab -e \"SET SESSION TRANSACTION ISOLATION LEVEL REPEATABLE READ; START TRANSACTION; SELECT * FROM t WHERE id BETWEEN 11 AND 19 FOR UPDATE; SELECT SLEEP(8); COMMIT;\""
  - "Wait for the lock: SELECT count(*) FROM performance_schema.data_locks WHERE lock_type = 'RECORD' returns a non-zero count once the range read has taken its locks."
  - "A blocked insert shows up as one row in performance_schema.data_lock_waits; wait for that count to be 1."
  - "After the holder's SLEEP ends and it commits, the insert proceeds; wait-for SELECT count(*) FROM t WHERE id = 15 to be 1 before capturing."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f rng >/dev/null 2>&1
  docker run -d --name rng -e MYSQL_ROOT_PASSWORD=rootpass mysql:8.4 >/dev/null
  wait-for "docker exec rng mysqladmin -uroot -prootpass ping 2>/dev/null | grep -q alive" --timeout 90
  docker exec rng mysql -uroot -prootpass 2>/dev/null -e "CREATE DATABASE lab; USE lab; CREATE TABLE t (id int PRIMARY KEY, v int); INSERT INTO t VALUES (10, 100), (20, 200), (30, 300)"
checks:
  - name: "the insert blocked on the locked range"
    run: assert-evidence insert_blocked --where n=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "after the range lock released, the insert landed"
    run: assert-evidence inserted --where id=15 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the row really exists now"
    run: docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM t WHERE id = 15" 2>/dev/null
    expect: "1"
    within: 20
solution: |
  docker exec -d rng mysql -uroot -prootpass lab -e "SET SESSION TRANSACTION ISOLATION LEVEL REPEATABLE READ; START TRANSACTION; SELECT * FROM t WHERE id BETWEEN 11 AND 19 FOR UPDATE; SELECT SLEEP(8); COMMIT;"
  wait-for 'docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM performance_schema.data_locks WHERE lock_type = '\''RECORD'\''" 2>/dev/null | grep -vqx 0' --timeout 15
  docker exec -d rng mysql -uroot -prootpass lab -e "INSERT INTO t VALUES (15, 150)"
  wait-for 'docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM performance_schema.data_lock_waits" 2>/dev/null | grep -qx 1' --timeout 15
  WAITS=$(docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM performance_schema.data_lock_waits" 2>/dev/null)
  cap insert_blocked n=$WAITS
  wait-for 'docker exec rng mysql -uroot -prootpass -N lab -e "SELECT count(*) FROM t WHERE id = 15" 2>/dev/null | grep -qx 1' --timeout 20
  cap inserted id=15
```
