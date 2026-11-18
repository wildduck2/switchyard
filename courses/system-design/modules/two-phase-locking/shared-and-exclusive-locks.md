---
id: shared-and-exclusive-locks
title: "Shared and exclusive locks"
summary: "Two-phase locking is the oldest answer to serializability: take a lock before you touch a row, hold every lock until the transaction ends, and the schedules that result are as if the transactions ran one at a time. This lesson builds the two lock modes it runs on -- shared for reads, exclusive for writes -- and the compatibility rule that makes a writer block a reader and a reader block a writer, while two readers run side by side. You hold an exclusive row lock open on one Postgres session, watch a second writer stall on it, and read the lock table (pg_locks, pg_stat_activity, pg_blocking_pids) that names exactly who is waiting for whom."
minutes: 32
objectives:
  - "Define two-phase locking: a growing phase that only acquires locks and a shrinking phase that only releases them, and why strict 2PL holds every lock to commit"
  - "State the two lock modes and the compatibility rule: shared is compatible with shared, exclusive with nothing"
  - "Explain why 2PL makes readers block writers and writers block readers, and why Postgres does not do this for plain SELECT"
  - Hold an exclusive row lock open and watch a second writer block on it under the 2PL rule
  - "Read the lock table with pg_locks, pg_stat_activity and pg_blocking_pids to name who waits on whom"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8), Two-Phase Locking"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Explicit Locking"
    url: https://www.postgresql.org/docs/17/explicit-locking.html
resources:
  - title: "PostgreSQL: The pg_locks view"
    url: https://www.postgresql.org/docs/17/view-pg-locks.html
    kind: reference
  - title: "The Notions of Consistency and Predicate Locks in a Database System (Eswaran, Gray, Lorie, Traiger, 1976)"
    url: https://dl.acm.org/doi/10.1145/360363.360369
    kind: reference
---

The previous part gave you snapshot isolation, which lets a transaction read a frozen view of the
database while others commit around it, and showed you the one thing it still gets wrong: write skew.
Two-phase locking is the older, blunter instrument that gets everything right, and the price it
charges for that is the subject of this module. It predates MVCC by a decade, it is still what SQL
Server and DB2 reach for when you ask for the serializable isolation level, and it is the baseline
every other concurrency control scheme is measured against. If you understand 2PL you understand what
"serializable" is supposed to mean, because 2PL is the definition made mechanical.

The idea is almost embarrassingly simple. Before a transaction reads or writes a piece of data, it
must take a lock on it. It keeps that lock. Only when the transaction is finished -- committed or
aborted -- does it let go. The "two phases" are the shape this forces on every transaction's life: a
**growing phase** in which it only ever acquires locks and never releases one, followed by a
**shrinking phase** in which it only ever releases locks and never acquires one. Once you release
your first lock you have entered the shrinking phase and may never grab another. In practice almost
every real system uses the stricter variant, **strict 2PL**, where the shrinking phase is a single
instant: you hold every lock until the very end and drop them all at commit. Strict 2PL is what makes
rollback clean, because no other transaction could have seen your uncommitted writes -- they were
locked away the whole time.

```mermaid
stateDiagram-v2
  [*] --> Growing
  Growing --> Growing: acquire a lock
  Growing --> Shrinking: release first lock
  Shrinking --> Shrinking: release a lock
  Shrinking --> [*]: all locks released (commit/abort)
  note right of Growing
    may acquire, must not release
  end note
  note right of Shrinking
    may release, must not acquire
  end note
```

That rule -- grow then shrink, never grab a lock after letting one go -- is the whole theorem. It is
provable that any schedule produced by transactions that all obey it is **conflict-serializable**:
there is some serial order of the transactions that would have produced the identical result. You do
not have to reason about interleavings at all; the locking does the reasoning for you. That is the
promise. The cost is everything else in this module.

## Two modes, one compatibility rule

Not all access conflicts. Two transactions both *reading* the same row do not interfere -- neither
changes it, so the order between them does not matter. Two transactions where at least one *writes*
do interfere. 2PL captures this with two lock modes:

- A **shared lock** (S, a read lock) is what you take to read a row. Many transactions can hold a
  shared lock on the same row at once, because reading does not conflict with reading.
- An **exclusive lock** (X, a write lock) is what you take to write a row. Only one transaction can
  hold it, and no shared lock may be held on the row while it is.

Everything 2PL does to your concurrency falls out of one small table, the **compatibility matrix**:

```mermaid
flowchart TB
  SS["held S, request S"] --> Y1["compatible: granted"]
  SX["held S, request X"] --> N1["conflict: wait"]
  XS["held X, request S"] --> N2["conflict: wait"]
  XX["held X, request X"] --> N3["conflict: wait"]
```

Read it as a sentence: **shared is compatible only with shared; exclusive is compatible with
nothing.** That single line produces every blocking behaviour you will ever see under 2PL. Two
readers coexist. A writer and a reader exclude each other in either order -- a writer blocks a reader,
and a reader blocks a writer. Two writers exclude each other. The reason this is enough to give
serializability is that it is enough to serialize every *conflicting* pair, and non-conflicting pairs
never needed ordering in the first place.

The consequence worth burning in is the one people forget: under 2PL, **reads block writes.** A
transaction that merely looked at a row holds a shared lock on it until it commits, and any
transaction that wants to write that row must wait for the reader to finish. A long-running report
that reads half the table can stall every writer that touches those rows for as long as it runs. This
is exactly the pain that drove the industry toward MVCC, where readers and writers do not block each
other at all -- which is the next thing you need to understand about the system in front of you.

## Postgres is not a 2PL system (until you ask it to be)

Here is the thing that confuses everyone who learned 2PL from a textbook and then opens a psql prompt:
a plain `SELECT` in PostgreSQL takes **no row lock at all**, and never blocks a writer. Postgres gives
reads a consistent MVCC snapshot instead of a shared lock, so the "readers block writers" rule above
simply does not apply to ordinary reads. Postgres is a multi-version system, not a lock-based one, for
its default behaviour.

What Postgres does give you is the 2PL lock modes **on demand**, which is how we will make 2PL
visible and real in this lesson rather than only drawing it:

- `SELECT ... FOR SHARE` takes a shared row lock -- the S lock, explicitly.
- `SELECT ... FOR UPDATE`, and any `UPDATE` or `DELETE`, takes an exclusive row lock -- the X lock.

With those, Postgres behaves exactly like the compatibility matrix above for the rows you name, and a
genuine 2PL system (SQL Server under `SERIALIZABLE`, DB2) takes these same locks automatically on
every read and write without you asking. So everything you are about to watch -- a writer blocking a
writer, a `FOR SHARE` reader blocking a writer, two `FOR SHARE` readers coexisting -- is the real 2PL
mechanism; you are just driving it by hand so you can see it.

## Stand up a database and hold a lock open

Everything runs as a container on your one sandbox box. `POSTGRES_HOST_AUTH_METHOD=trust` lets you
connect without a password, which is a lab shortcut and never a production setting.

```console runnable
$ docker run -d --name pg2pl -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
e2ba49e92001298f1515b58525a46299d53abc670e872afdc701902dcb75d0fc
$ wait-for --timeout 60 -- docker exec pg2pl pg_isready -U postgres -q
```

Give it one small table and two rows -- two bank accounts is the classic shape, because the
transactions that fight over them are easy to picture:

```console runnable
$ docker exec pg2pl psql -U postgres -c "CREATE TABLE acct (id int PRIMARY KEY, bal int); INSERT INTO acct VALUES (1, 100), (2, 100)"
CREATE TABLE
INSERT 0 2
```

To watch a lock conflict you need one transaction that *keeps* its lock while you poke at it from
another. Open a transaction, take an exclusive lock on row 1 with an `UPDATE`, and then hold the
transaction open by sleeping inside it. `docker exec -d` runs this detached, so the transaction stays
live in the background while your shell gets its prompt back:

```console runnable
$ docker exec -d pg2pl psql -U postgres -c "BEGIN; UPDATE acct SET bal = bal - 10 WHERE id = 1; SELECT pg_sleep(20); COMMIT;"
```

The `UPDATE` grabbed an exclusive lock on row 1 and the transaction is now parked on `pg_sleep`,
still holding that lock -- it will not release it until the `COMMIT` twenty seconds later. Do not
guess that it is ready; wait until the sleeping backend is actually there:

```console runnable
$ wait-for 'docker exec pg2pl psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = '\''active'\'' AND pid <> pg_backend_pid()" | grep -qx 1' --timeout 15
```

## Watch a writer block

Now send a second writer at the same row. It wants the exclusive lock row 1 already has, and
exclusive is compatible with nothing, so it must wait. Launch it detached too, because it is going to
stall:

```console runnable
$ docker exec -d pg2pl psql -U postgres -c "UPDATE acct SET bal = bal - 5 WHERE id = 1"
```

That `UPDATE` is now blocked. It is not failing, not retrying, not timing out -- it is simply
suspended, waiting for the lock, and it will sit there as long as the first transaction holds on.
Wait until the block is visible in the lock table: an ungranted lock request is the signature of a
transaction stuck in a growing phase that cannot grow.

```console runnable
$ wait-for 'docker exec pg2pl psql -U postgres -tAc "SELECT count(*) FROM pg_locks WHERE NOT granted" | grep -qx 1' --timeout 15
```

## Read the lock table

`pg_locks` is the raw truth: one row per lock held or requested, with a `granted` flag that is false
exactly for the requests that are waiting. Join it to `pg_stat_activity` to see the SQL behind each
side:

```console runnable
$ docker exec pg2pl psql -U postgres -x -c "SELECT a.pid, a.state, a.wait_event_type, l.locktype, l.mode, l.granted, left(a.query, 40) AS query
>      FROM pg_locks l JOIN pg_stat_activity a ON a.pid = l.pid
>      WHERE l.relation = 'acct'::regclass ORDER BY l.granted DESC, a.pid"
-[ RECORD 1 ]---+-----------------------------------------
pid             | 96
state           | active
wait_event_type | Timeout
locktype        | relation
mode            | RowExclusiveLock
granted         | t
query           | BEGIN; UPDATE acct SET bal = bal - 10 WH
-[ RECORD 2 ]---+-----------------------------------------
pid             | 109
state           | active
wait_event_type | Lock
locktype        | tuple
mode            | ExclusiveLock
granted         | t
query           | UPDATE acct SET bal = bal - 5 WHERE id =
-[ RECORD 3 ]---+-----------------------------------------
pid             | 109
state           | active
wait_event_type | Lock
locktype        | relation
mode            | RowExclusiveLock
granted         | t
query           | UPDATE acct SET bal = bal - 5 WHERE id =
```

You will see two backends. One holds its locks with `granted = t`; the other has a row with
`granted = f`, and its `wait_event_type` is `Lock` -- that is the blocked writer, stopped at the lock
manager. The cleanest way to ask "who is holding up whom" is `pg_blocking_pids`, which Postgres built
for exactly this question:

```console runnable
$ docker exec pg2pl psql -U postgres -c "SELECT pid, wait_event_type, pg_blocking_pids(pid) AS blocked_by, left(query, 40) AS query
>      FROM pg_stat_activity WHERE state <> 'idle' AND pid <> pg_backend_pid()"
 pid | wait_event_type | blocked_by |                  query
-----+-----------------+------------+------------------------------------------
  96 | Timeout         | {}         | BEGIN; UPDATE acct SET bal = bal - 10 WH
 109 | Lock            | {96}       | UPDATE acct SET bal = bal - 5 WHERE id =
(2 rows)
```

The blocked writer's `blocked_by` column names the pid of the transaction holding the exclusive lock.
That array is the edge of a wait-for graph, and the whole graph is what the deadlock detector walks in
the last lesson of this module. For now it is a plain answer to a plain question: this writer is
waiting on that one.

Let the first transaction commit (it will, when its sleep ends) and the blocked writer wakes up and
applies its own change. Both writes land, one after the other -- serialized, exactly as 2PL promises.
Wait for the result rather than for the clock:

```console runnable
$ wait-for 'docker exec pg2pl psql -U postgres -tAc "SELECT bal FROM acct WHERE id = 1" | grep -qx 85' --timeout 25
$ docker exec pg2pl psql -U postgres -tAc "SELECT bal FROM acct WHERE id = 1"
85
```

`85`: the row started at 100, the first transaction took 10, the second took 5. Neither update was
lost, and they did not interleave into nonsense, because the lock forced them into an order. That is
the entire value proposition of 2PL in one number.

## Readers coexist; a reader still blocks a writer

The other half of the compatibility rule is that two shared locks sit happily on the same row. Open
two transactions that each take a `FOR SHARE` lock on row 2 and hold it:

```console runnable
$ docker exec -d pg2pl psql -U postgres -c "BEGIN; SELECT bal FROM acct WHERE id = 2 FOR SHARE; SELECT pg_sleep(20); COMMIT;"
$ docker exec -d pg2pl psql -U postgres -c "BEGIN; SELECT bal FROM acct WHERE id = 2 FOR SHARE; SELECT pg_sleep(20); COMMIT;"
$ wait-for 'docker exec pg2pl psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = '\''active'\'' AND pid <> pg_backend_pid()" | grep -qx 2' --timeout 15
```

Both are granted -- neither blocked the other, because shared is compatible with shared. Now send a
writer at row 2. It wants an exclusive lock, which conflicts with *both* readers, so it waits for both
to finish:

```console runnable
$ docker exec -d pg2pl psql -U postgres -c "UPDATE acct SET bal = bal - 1 WHERE id = 2"
$ wait-for 'docker exec pg2pl psql -U postgres -tAc "SELECT count(*) FROM pg_locks WHERE NOT granted" | grep -qx 1' --timeout 15
$ docker exec pg2pl psql -U postgres -c "SELECT pid, wait_event_type, pg_blocking_pids(pid) AS blocked_by FROM pg_stat_activity WHERE wait_event_type = 'Lock'"
 pid | wait_event_type | blocked_by
-----+-----------------+------------
 293 | Lock            | {271}
(1 row)
```

`blocked_by` holds **two** pids this time: the writer is waiting on both readers at once. This is the
textbook "a reader blocks a writer" -- in a real 2PL system every ordinary `SELECT` takes that shared
lock, so a read-heavy workload makes writers queue behind reads constantly. It is the reason the
default isolation on most databases is *not* serializable, and the reason MVCC exists.

Tear it down so the next lesson starts clean:

```console runnable
$ docker rm -f pg2pl
pg2pl
```

Two-phase locking is grow-then-shrink: take every lock before you release any, and in the strict form
everyone uses, hold them all to commit. It runs on two modes -- shared for reads, exclusive for writes
-- governed by one rule: shared is compatible with shared, exclusive with nothing. That rule makes
writers block writers, writers and readers block each other, and only readers run in parallel, and it
is enough to guarantee serializability. Postgres does not apply it to plain reads -- it uses MVCC --
but `FOR SHARE` and `FOR UPDATE` let you drive the real lock modes, and `pg_locks` with
`pg_blocking_pids` shows you precisely who is waiting on whom. The next lesson shows the one anomaly
these row locks still cannot stop, and the lock that can.

```quiz
id: sx-two-phases
question: "What exactly are the two phases in two-phase locking?"
options:
  - text: "A growing phase that only acquires locks, followed by a shrinking phase that only releases them; once any lock is released, no new lock may be acquired"
    correct: true
  - text: "A read phase where all shared locks are taken, followed by a write phase where all exclusive locks are taken"
    correct: false
  - text: "A phase before commit and a phase after commit, each lasting half the transaction"
    correct: false
  - text: "A phase that locks rows and a phase that locks tables, in that order"
    correct: false
explain: "The two phases are about acquisition versus release, not reads versus writes. In the growing phase a transaction may take locks but must not release any; the moment it releases its first lock it enters the shrinking phase and may never acquire another. That ordering is what guarantees conflict-serializability. Strict 2PL, which nearly every real system uses, collapses the shrinking phase to a single instant at commit, so all locks are held to the end -- which is also what makes rollback safe, since no one could have read the uncommitted writes."
```

```quiz
id: sx-compat
question: "Under 2PL, which pair of lock requests on the same row can both be granted at the same time?"
options:
  - text: "Two shared (read) locks -- shared is compatible with shared"
    correct: true
  - text: "A shared lock and an exclusive lock, since the reader does not modify the row"
    correct: false
  - text: "Two exclusive locks, as long as they write different columns"
    correct: false
  - text: "An exclusive lock and a shared lock, if the exclusive one was taken first"
    correct: false
explain: "The compatibility rule is: shared is compatible only with shared, and exclusive is compatible with nothing. Two readers do not conflict because neither changes the row, so both shared locks are granted. Every combination that involves an exclusive lock conflicts, in either order -- a writer blocks a reader and a reader blocks a writer, and two writers block each other. That single rule produces all of 2PL's blocking behaviour."
```

```quiz
id: sx-postgres-select
question: "You run a plain SELECT on a row in PostgreSQL while another transaction is updating that same row. What happens?"
options:
  - text: "The SELECT does not block -- Postgres gives reads an MVCC snapshot instead of a shared lock, so it returns the last committed version immediately"
    correct: true
  - text: "The SELECT blocks until the UPDATE commits, because a read takes a shared lock that conflicts with the writer's exclusive lock"
    correct: false
  - text: "The SELECT fails with a lock-timeout error, since the row is exclusively locked"
    correct: false
  - text: "The SELECT returns the uncommitted new value, because readers see writers' in-flight changes"
    correct: false
explain: "Postgres is a multi-version system, not a lock-based one, for ordinary reads. A plain SELECT takes no row lock and never blocks a writer; it reads a consistent snapshot and returns the last committed value. The textbook 'readers block writers' rule of 2PL applies only when you explicitly ask for lock modes with SELECT ... FOR SHARE or FOR UPDATE, or when you run a true 2PL system like SQL Server under SERIALIZABLE, which takes those locks on every read automatically."
```

```quiz
id: sx-reader-blocks-writer
question: "Two transactions each hold a FOR SHARE lock on the same row. A third transaction issues an UPDATE on it. What does pg_blocking_pids report for the UPDATE?"
options:
  - text: "Both reader pids -- the writer's exclusive request conflicts with every shared lock, so it waits for all of them to release"
    correct: true
  - text: "Only the pid of the reader that took its lock first, since later shared locks queue behind the writer"
    correct: false
  - text: "An empty array, because FOR SHARE locks do not block writes"
    correct: false
  - text: "The writer's own pid, since it is blocking itself"
    correct: false
explain: "An exclusive lock is incompatible with a shared lock, and both readers hold one on the row, so the writer cannot proceed until both have released -- which under strict 2PL means both readers have committed. pg_blocking_pids returns the full set of pids whose locks a given backend is waiting on, so it names both readers. This is 'a reader blocks a writer' at its most visible: ordinary reads, in a real 2PL system, make writers queue."
```

```mistakes
- mistake: "Assuming a plain SELECT in Postgres takes a shared lock and blocks writers, the way a 2PL textbook describes"
  fix: "Postgres uses MVCC: an ordinary SELECT takes no row lock and reads a consistent snapshot, so it never blocks an UPDATE and an UPDATE never blocks it. The 2PL lock modes only appear when you write SELECT ... FOR SHARE or FOR UPDATE, or run a lock-based engine. Do not reason about Postgres read/write blocking from a 2PL model unless you are using the explicit lock clauses."
- mistake: "Believing a blocked writer will eventually error out on its own"
  fix: "A transaction waiting on a lock is suspended, not failing -- it waits indefinitely by default. It only ends if the lock holder commits or aborts, if a deadlock is detected (next lessons), or if you set lock_timeout or statement_timeout. A query that seems hung is often a healthy transaction stuck behind a lock someone forgot to commit; read pg_locks and pg_blocking_pids before killing anything."
- mistake: "Releasing a lock early to improve concurrency, then taking another lock later in the same transaction"
  fix: "That violates the two-phase rule and breaks serializability -- once you release any lock you have entered the shrinking phase and must acquire nothing more. Early release can expose your uncommitted state to another transaction that then commits, which no amount of care elsewhere can repair. Strict 2PL holds everything to commit precisely to avoid this; let the system manage release at commit."
- mistake: "Running a long analytical read under an isolation level that takes shared locks, on a write-heavy table"
  fix: "Under true 2PL every row the report reads is shared-locked until it commits, so every writer touching those rows queues behind a query that may run for minutes. That is the classic 'reports block the application' outage. Use a snapshot-based read (Postgres default, or SET TRANSACTION ISOLATION LEVEL REPEATABLE READ) so the reader takes no locks, or run the report on a replica."
```

## Practice

```task
id: sx-writer-blocks-writer
title: "Hold a lock, watch a writer stall, read the lock table"
goal: |
  The setup has started a Postgres container `pg2pl` with a table `acct (id int primary key, bal int)`
  holding rows `(1, 100)` and `(2, 100)`, and has truncated `/tmp/evidence.jsonl`.

  Make one writer block another on the same row, capture that it blocked, and prove both writes still
  landed in order.

  1. Open a transaction that takes an exclusive lock on row 1 (an `UPDATE` that subtracts 10) and holds
     it open with `pg_sleep`, detached so your shell returns.
  2. Wait until that transaction is active and holding the lock.
  3. Send a second `UPDATE` at row 1 that subtracts 5, detached -- it will block.
  4. Wait until a lock request is ungranted, then capture `cap writer_blocked n=<number of ungranted
     locks>`.
  5. Wait until row 1 reads 85 (the first transaction committed and the second then applied), and
     capture `cap final bal=<the balance of row 1>`.

  The block is a transient race against the lock manager, so wait for the lock state and capture it,
  rather than asserting on the live moment.
folder: /home/learner/lab
hints:
  - "Hold a transaction open with: docker exec -d pg2pl psql -U postgres -c \"BEGIN; UPDATE acct SET bal = bal - 10 WHERE id = 1; SELECT pg_sleep(8); COMMIT;\""
  - "A backend sleeping inside a transaction shows state = 'active'; wait for one whose pid is not your own: SELECT count(*) FROM pg_stat_activity WHERE state = 'active' AND pid <> pg_backend_pid()."
  - "A blocked writer leaves a row in pg_locks with granted = false: SELECT count(*) FROM pg_locks WHERE NOT granted returns 1 while it waits."
  - "Final balance is 100 - 10 - 5 = 85 once both writes have applied; wait-for that value before reading it."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg2pl >/dev/null 2>&1
  docker run -d --name pg2pl -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg2pl pg_isready -U postgres -q
  docker exec pg2pl psql -U postgres -c "CREATE TABLE acct (id int PRIMARY KEY, bal int); INSERT INTO acct VALUES (1, 100), (2, 100)" >/dev/null
checks:
  - name: "a writer was blocked while the lock was held"
    run: assert-evidence writer_blocked --where n=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "both writes landed in order, so row 1 is 85"
    run: assert-evidence final --where bal=85 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the table really holds 85 -- no update was lost"
    run: docker exec pg2pl psql -U postgres -tAc "SELECT bal FROM acct WHERE id = 1"
    expect: "85"
    within: 20
solution: |
  docker exec -d pg2pl psql -U postgres -c "BEGIN; UPDATE acct SET bal = bal - 10 WHERE id = 1; SELECT pg_sleep(8); COMMIT;"
  wait-for 'docker exec pg2pl psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = '\''active'\'' AND pid <> pg_backend_pid()" | grep -qx 1' --timeout 15
  docker exec -d pg2pl psql -U postgres -c "UPDATE acct SET bal = bal - 5 WHERE id = 1"
  wait-for 'docker exec pg2pl psql -U postgres -tAc "SELECT count(*) FROM pg_locks WHERE NOT granted" | grep -qx 1' --timeout 15
  BLOCKED=$(docker exec pg2pl psql -U postgres -tAc "SELECT count(*) FROM pg_locks WHERE NOT granted")
  cap writer_blocked n=$BLOCKED
  wait-for 'docker exec pg2pl psql -U postgres -tAc "SELECT bal FROM acct WHERE id = 1" | grep -qx 85' --timeout 25
  FINAL=$(docker exec pg2pl psql -U postgres -tAc "SELECT bal FROM acct WHERE id = 1")
  cap final bal=$FINAL
```
