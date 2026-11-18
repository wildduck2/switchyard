---
id: lost-updates
title: "Lost updates"
summary: "The anomaly that survives snapshot isolation, because it is about writing, not reading. Two transactions each read a value, compute a new one from it, and write it back; the second write lands on top of the first and the first transaction's change is simply gone -- a deposit that vanishes, a counter that under-counts, a set of edits silently dropped. The plain write lock that kills dirty writes does nothing here, because both transactions read before either wrote. You reproduce a lost update on PostgreSQL by interleaving two read-modify-write cycles, capture the overwrite, then watch an atomic read-and-write close the gap."
minutes: 32
objectives:
  - "Define a lost update as a read-modify-write race where one transaction's write overwrites another's"
  - "Explain why the plain write lock that prevents dirty writes does not prevent a lost update"
  - "Reproduce a lost update on PostgreSQL by interleaving two read-modify-write cycles and capture the overwrite"
  - "Show that snapshot isolation (REPEATABLE READ) does not prevent it on a blind read-modify-write"
  - "Close the gap with an atomic read-and-write (UPDATE ... SET x = x + n) and confirm no update is lost"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "A Critique of ANSI SQL Isolation Levels (Berenson et al., 1995)"
    url: https://www.microsoft.com/en-us/research/publication/a-critique-of-ansi-sql-isolation-levels/
    kind: reference
  - title: "Hermitage: testing transaction isolation levels"
    url: https://github.com/ept/hermitage
    kind: reference
---

Every anomaly so far has been about reads. A dirty read saw uncommitted data; a non-repeatable read
saw a row move under it; read skew caught two rows mid-transfer. Snapshot isolation closed all of
them by handing each transaction one frozen view to read from. You could be forgiven for thinking the
subject is nearly done. It is not, and the reason is blunt: a snapshot governs what you **read**, and
the next anomaly is about what you **write**.

A **lost update** is a read-modify-write race. The pattern is everywhere: read a value, compute a new
value from it, write the new value back. Increment a counter. Add to a balance. Append an element to a
JSON array stored in a column. Edit a wiki page by loading its text, changing it, and saving the
whole thing. Each of these is read-then-write, and when two of them run concurrently on the same row,
one can clobber the other.

Walk the clock. Both transactions read the counter and see 42. Each adds one in application code and
gets 43. Each writes 43 back. The counter is now 43 -- but it was incremented twice and should be 44.
One increment is gone, not with an error, not with a conflict, just... absent. The write that should
have been built on 43 was built on the stale 42 that the other transaction had already moved past.

```mermaid
sequenceDiagram
  participant T1
  participant DB as counter = 42
  participant T2
  T1->>DB: read 42
  T2->>DB: read 42
  Note over T1,T2: both now hold 42, both compute 43
  T1->>DB: write 43
  T2->>DB: write 43 (overwrites T1)
  Note over DB: counter = 43, should be 44 -- one update lost
```

The sharp part is why nothing stops it. The write lock that makes dirty writes impossible is still
here and still working: when T1 writes, it locks the row, and T2's write blocks until T1 commits.
But that lock does its job and it is not enough, because **both transactions read before either
wrote**. By the time T2's write blocks on T1's lock, T2 has already read 42 and already decided to
write 43. It waits politely for T1 to commit, and then it writes 43 on top -- the lock serialised the
two writes but could not serialise the read-and-think that happened before them. The lock protects
the write; it cannot protect a decision made from a value read earlier.

Snapshot isolation does not save you either, and this surprises people. Under REPEATABLE READ both
transactions read 42 from their snapshots, and when they write, PostgreSQL does detect the conflict --
but only because PostgreSQL adds a rule beyond plain snapshot isolation (it aborts the second writer
with a serialization failure). Plain snapshot isolation as defined, and as several databases ship it,
would let both commit. The lost update is not a reading problem that a consistent snapshot fixes; it
is a writing problem, and it needs a writing solution.

## Reproduce a lost update

Start a server and seed one account at 100. Think of the two transactions as two deposits arriving at
once: one for 10, one for 20. Done correctly the balance ends at 130. We will lose one.

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
9d25256b8351120fa5e3f7ee60f906246cee4e461f9ed068e31ee9757b63256c
$ wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
$ docker exec pg psql -U postgres -q -c "CREATE TABLE account (id int PRIMARY KEY, balance int)" -c "INSERT INTO account VALUES (1,100)" -c "CREATE TABLE seen (who text, step text, val int)"
```

Both transactions must stay open across each other's steps, so both are persistent sessions. The
ordering we need is: both read, then A writes, then B writes (and blocks), then A commits, then B's
write lands on top. Each read goes into `seen` so the record shows both transactions genuinely read
the same starting value. We compute each deposit's result the way an application would -- from the
value it read -- which is why we write literal `110` and `120` rather than `balance + n`.

```console runnable
$ mkfifo /tmp/a /tmp/b
$ docker exec -i -e PGAPPNAME=A pg psql -U postgres -q >/dev/null 2>&1 </tmp/a &
[1] 3490
$ docker exec -i -e PGAPPNAME=B pg psql -U postgres -q >/dev/null 2>&1 </tmp/b &
[2] 3500
$ exec 7>/tmp/a 8>/tmp/b
$ printf '%s\n' "BEGIN;" "INSERT INTO seen SELECT 'A','read',balance FROM account WHERE id=1 /*step=a1*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=a1%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "BEGIN;" "INSERT INTO seen SELECT 'B','read',balance FROM account WHERE id=1 /*step=b1*/;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=b1%'\" | grep -qx 1" --timeout 15
```

Both have read 100. A applies its deposit of 10 and writes 110, taking the row lock:

```console runnable
$ printf '%s\n' "UPDATE account SET balance=110 WHERE id=1 /*step=a2*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=a2%'\" | grep -qx 1" --timeout 15
```

B applies its deposit of 20 and writes 120 -- but B computed 120 from the 100 it read, not from A's
110. Its write blocks on A's row lock. We poll until `pg_stat_activity` shows B waiting on a lock:

```console runnable
$ printf '%s\n' "UPDATE account SET balance=120 WHERE id=1 /*step=b2*/;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND wait_event_type='Lock'\" | grep -qx 1" --timeout 15
```

A commits. Its 110 is now the committed value -- for an instant. B unblocks and writes its 120 on top,
overwriting A's deposit entirely. B commits.

```console runnable
$ printf '%s\n' "COMMIT;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=b2%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "COMMIT;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle'\" | grep -qx 1" --timeout 15
$ exec 7>&- 8>&-
$ docker exec pg psql -U postgres -tAc "SELECT balance FROM account WHERE id=1"
120
[1]-  Done                       docker exec -i -e PGAPPNAME=A pg psql -U postgres -q > /dev/null 2>&1 < /tmp/a
[2]+  Done                       docker exec -i -e PGAPPNAME=B pg psql -U postgres -q > /dev/null 2>&1 < /tmp/b
```

The balance is `120`. Two deposits arrived -- 10 and 20 -- against a starting 100; the right answer is
130. A's deposit of 10 is gone. Not errored, not logged, not conflicted: gone, because B wrote a value
it had computed from a balance that A had already changed. The `seen` table proves the root cause --
both transactions read 100:

```console runnable
$ docker exec pg psql -U postgres -tA -F '|' -c "SELECT who,val FROM seen WHERE step='read' ORDER BY who"
A|100
B|100
```

Both rows read `100`. That shared stale read is the whole anomaly. The lock made the two writes
happen one after another; it could not make B notice that the ground had moved between its read and
its write.

## The fix: read and write in one atomic step

The problem is the gap between reading the value and writing a value derived from it. Close the gap
and the anomaly cannot form. The simplest way, when the new value is a function of the old one the
database can express, is to let the database do the read and the write as a single locked statement:
`UPDATE account SET balance = balance + 20`. The `balance + 20` is evaluated against the current row
*under the write lock*, not against a value the application read earlier, so there is no stale read to
build on.

Reset and run both deposits that way, interleaved the same as before.

```console runnable
$ docker exec pg psql -U postgres -q -c "UPDATE account SET balance=100 WHERE id=1"
$ mkfifo /tmp/a2 /tmp/b2
$ docker exec -i -e PGAPPNAME=A pg psql -U postgres -q >/dev/null 2>&1 </tmp/a2 &
[1] 4006
$ docker exec -i -e PGAPPNAME=B pg psql -U postgres -q >/dev/null 2>&1 </tmp/b2 &
[2] 4016
$ exec 7>/tmp/a2 8>/tmp/b2
$ printf '%s\n' "BEGIN;" "UPDATE account SET balance=balance+10 WHERE id=1 /*step=c1*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=c1%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "BEGIN;" "UPDATE account SET balance=balance+20 WHERE id=1 /*step=c2*/;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND wait_event_type='Lock'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "COMMIT;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=c2%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "COMMIT;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle'\" | grep -qx 1" --timeout 15
$ exec 7>&- 8>&-
$ docker exec pg psql -U postgres -tAc "SELECT balance FROM account WHERE id=1"
130
[1]-  Done                       docker exec -i -e PGAPPNAME=A pg psql -U postgres -q > /dev/null 2>&1 < /tmp/a2
[2]+  Done                       docker exec -i -e PGAPPNAME=B pg psql -U postgres -q > /dev/null 2>&1 < /tmp/b2
```

Now the balance is `130`. B still blocked on A's lock, exactly as before -- but when it unblocked, its
`balance + 20` re-read the committed 110 and produced 130, not a stale 120. The read happened inside
the lock, so it could not be stale. This is the first of several cures, and the next module takes them
apart: this atomic form when the database can express the update, an explicit `SELECT ... FOR UPDATE`
to lock the row at read time when the computation is in application code, or a higher isolation level
that detects the conflict and aborts one side. All of them do the same thing -- stop a write from
being built on a read the world has moved past.

Tear it down.

```console runnable
$ docker rm -f pg
pg
$ rm -f /tmp/a /tmp/b /tmp/a2 /tmp/b2
```

So the lost update is the anomaly that waits past snapshot isolation, because it is a write problem
wearing a read problem's clothes. Two transactions read the same value, each writes a new value
derived from it, and the second write buries the first -- no error, no conflict, just a change that
quietly never happened. The plain write lock cannot stop it because the damage is decided before the
writes ever touch. The next lesson pushes one step further, to write skew, where even reading and
writing the same rows atomically is not enough, because the conflict is between writes to *different*
rows.

```quiz
id: lu-define
question: "What is a lost update?"
options:
  - text: "Two transactions each read a value, compute a new value from it, and write back; the second write overwrites the first, so one transaction's change is silently gone"
    correct: true
  - text: "A transaction reads a value that another transaction never committed"
    correct: false
  - text: "A transaction's write is rolled back because it violated a constraint"
    correct: false
  - text: "A transaction reads the same row twice and gets two different values"
    correct: false
explain: "A lost update is a read-modify-write race: both transactions read the same starting value, each derives a new value and writes it, and because the second write was computed from a value the first had already moved past, it clobbers the first transaction's change. Nothing errors. It is distinct from a dirty read (uncommitted data), a rolled-back write (a constraint firing), and a non-repeatable read (a read problem). The defining feature is that a committed change is overwritten and vanishes."
```

```quiz
id: lu-why-lock-fails
question: "The row write lock prevents dirty writes. Why does it not prevent a lost update?"
options:
  - text: "Both transactions read the value before either wrote, so by the time the second write blocks on the lock it has already computed its new value from the stale read; the lock serialises the writes but not the earlier reads"
    correct: true
  - text: "The write lock is not taken for UPDATE, only for INSERT"
    correct: false
  - text: "The lock is released before the transaction commits, so the second writer never waits"
    correct: false
  - text: "Read-modify-write disables row locking automatically"
    correct: false
explain: "The lock works exactly as designed: the second writer blocks until the first commits, so the two writes do not braid into one row. But a lost update is decided earlier, in the read. Both transactions read the old value and computed their new values before either write happened. When the second writer unblocks, it writes the value it already computed from the stale read, on top of the first's committed change. The lock can order the writes; it cannot retract a decision made from a value that is now out of date."
```

```quiz
id: lu-fix
question: "Why does rewriting the deposit as UPDATE account SET balance = balance + 20 prevent the lost update?"
options:
  - text: "The read of the current balance and the write of the new one happen as one statement under the row lock, so balance + 20 is evaluated against the committed value at write time, with no earlier stale read to build on"
    correct: true
  - text: "It runs at a higher isolation level automatically"
    correct: false
  - text: "Addition in SQL is commutative, so the order of the two writes no longer matters to correctness"
    correct: false
  - text: "It avoids taking a lock, so the two writes never contend"
    correct: false
explain: "The cure removes the gap between read and write. When the second transaction unblocks from the first's lock, its balance + 20 re-reads the now-committed balance under that same lock and computes from it, so it adds to 110 and yields 130 rather than adding to a value it read before the first transaction committed. The computation is simply never based on stale data. This works whenever the new value is a function the database can evaluate; when the logic lives in application code instead, you lock the row at read time with SELECT ... FOR UPDATE or let a serializable level detect and abort the conflict."
```

```mistakes
- mistake: "Assuming snapshot isolation (REPEATABLE READ) prevents lost updates by itself"
  fix: "A snapshot fixes what you read, not how your write interacts with another's. Plain snapshot isolation as defined permits two blind read-modify-writes to both commit and lose one. PostgreSQL happens to detect this and abort one with a serialization failure, but do not rely on the level name across databases -- rely on an atomic update, an explicit row lock, or a tested serializable mode."
- mistake: "Reading a value in the application, computing, and writing the result back under load"
  fix: "That is the exact shape of a lost update. If two requests do it at once, one result is overwritten. Either express the change as an atomic UPDATE ... SET x = x + n, lock the row with SELECT ... FOR UPDATE before computing, or use a compare-and-set (UPDATE ... WHERE x = <value I read>) and retry when it affects zero rows."
- mistake: "Trusting that the row lock on UPDATE makes read-modify-write safe"
  fix: "The lock only serialises the writes. Both transactions read before the writes, so the second one still writes a value derived from a stale read once it unblocks. The lock is necessary and insufficient; the fix must close the read-to-write gap, not just order the writes."
- mistake: "Believing a lost update shows up as an error you can catch"
  fix: "It is silent by construction -- both writes succeed and commit. You notice only later, as a balance that is short or a counter that under-counts. Reproduce it deliberately, as in this lesson, and design the write path so it cannot occur, because nothing at runtime will tell you it did."
```

## Practice

```task
id: lu-lose-a-deposit
title: "Lose a deposit, then capture the overwrite"
goal: |
  The setup has started a PostgreSQL server `pg` with `account (id int primary key, balance int)`
  holding `(1, 100)` and an empty `seen (who text, step text, val int)` table. It has truncated
  `/tmp/evidence.jsonl`.

  Two deposits arrive at once: 10 and 20. Done correctly the balance ends at 130. Reproduce a lost
  update that ends it at 120, and capture the overwrite.

  1. Open two persistent transactions A and B. Each reads `balance` for id 1 and records what it saw
     into `seen` as step `read`. Poll until each read is done -- do not sleep.
  2. A writes `110` (its 100 + 10) and takes the row lock. B writes `120` (its 100 + 20); it will
     block on A's lock -- poll `pg_stat_activity` until B is waiting on a lock.
  3. Commit A, let B's write land on top, commit B.
  4. Read the final balance and capture it with `cap final bal=<value>`. Compute the correct total
     (100 + 10 + 20 = 130) and capture whether an update was lost with `cap lost missing=<130 minus
     final>`.

  The intermediate 110 exists only for an instant before B overwrites it, so record the reads and the
  final balance and assert on the record.
folder: /home/learner/lab
hints:
  - "Two FIFOs, two sessions: `mkfifo /tmp/a /tmp/b; docker exec -i -e PGAPPNAME=A pg psql -U postgres -q >/dev/null 2>&1 </tmp/a & docker exec -i -e PGAPPNAME=B pg psql -U postgres -q >/dev/null 2>&1 </tmp/b & exec 7>/tmp/a 8>/tmp/b`."
  - "Write literal values (110, 120) computed from each session's read, not balance + n -- the whole point is that each writes a value derived from its own stale read."
  - "Detect B blocking with `wait-for \"docker exec pg psql -U postgres -tAc \\\"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND wait_event_type='Lock'\\\" | grep -qx 1\" --timeout 15`."
  - "After both commit, `fin=$(docker exec pg psql -U postgres -tAc 'SELECT balance FROM account WHERE id=1'); cap final bal=$fin; cap lost missing=$((130-fin))`."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE account (id int PRIMARY KEY, balance int)" -c "INSERT INTO account VALUES (1,100)" -c "CREATE TABLE seen (who text, step text, val int)"
  : > /tmp/evidence.jsonl
checks:
  - name: "the final balance is 120 -- one deposit was overwritten"
    run: assert-evidence final --where bal=120 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "exactly 10 went missing (the lost deposit)"
    run: assert-evidence lost --where missing=10 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "both transactions had read the same starting value of 100"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM seen WHERE step='read' AND val=100"
    expect: "2"
  - name: "the database's committed balance really is 120"
    run: docker exec pg psql -U postgres -tAc "SELECT balance FROM account WHERE id=1"
    expect: "120"
solution: |
  mkfifo /tmp/a /tmp/b
  docker exec -i -e PGAPPNAME=A pg psql -U postgres -q >/dev/null 2>&1 </tmp/a &
  docker exec -i -e PGAPPNAME=B pg psql -U postgres -q >/dev/null 2>&1 </tmp/b &
  exec 7>/tmp/a 8>/tmp/b
  printf '%s\n' "BEGIN;" "INSERT INTO seen SELECT 'A','read',balance FROM account WHERE id=1 /*step=a1*/;" >&7
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=a1%'\" | grep -qx 1" --timeout 15
  printf '%s\n' "BEGIN;" "INSERT INTO seen SELECT 'B','read',balance FROM account WHERE id=1 /*step=b1*/;" >&8
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=b1%'\" | grep -qx 1" --timeout 15
  printf '%s\n' "UPDATE account SET balance=110 WHERE id=1 /*step=a2*/;" >&7
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=a2%'\" | grep -qx 1" --timeout 15
  printf '%s\n' "UPDATE account SET balance=120 WHERE id=1 /*step=b2*/;" >&8
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND wait_event_type='Lock'\" | grep -qx 1" --timeout 15
  printf '%s\n' "COMMIT;" >&7
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=b2%'\" | grep -qx 1" --timeout 15
  printf '%s\n' "COMMIT;" >&8
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle'\" | grep -qx 1" --timeout 15
  exec 7>&- 8>&-
  fin=$(docker exec pg psql -U postgres -tAc "SELECT balance FROM account WHERE id=1")
  cap final bal=$fin
  cap lost missing=$((130-fin))
```
