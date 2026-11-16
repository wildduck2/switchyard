---
id: write-skew-and-phantoms
title: "Write skew and phantoms"
summary: "The anomaly that survives snapshot isolation and even survives locking every row you read, because the conflict is between writes to different rows. Each transaction reads a set, checks an invariant over it, finds it satisfied, and writes -- and the two writes together break the invariant that each was individually careful to preserve. The on-call doctors who both go home; the two bookings for one room. The enabling mechanism is the phantom: a write in one transaction changes the result of a search another transaction already ran. You reproduce write skew and a phantom on PostgreSQL at REPEATABLE READ, see why a row lock cannot help, and watch SERIALIZABLE abort one transaction to stop it."
minutes: 34
objectives:
  - "Define write skew as two transactions whose individually-valid writes jointly break an invariant over rows they read"
  - "Explain the phantom: a write in one transaction changes the result set of a query another transaction ran"
  - "Reproduce write skew at REPEATABLE READ (the on-call doctors) and capture the broken invariant"
  - "Reproduce a phantom double-booking and show a row lock on the read rows cannot prevent it"
  - "Prevent both with SERIALIZABLE isolation and observe the serialization failure it raises"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "A Critique of ANSI SQL Isolation Levels (Berenson et al., 1995)"
    url: https://www.microsoft.com/en-us/research/publication/a-critique-of-ansi-sql-isolation-levels/
    kind: reference
  - title: "Serializable Snapshot Isolation in PostgreSQL (Ports and Grittner, 2012)"
    url: https://drkp.net/papers/ssi-vldb12.pdf
    kind: reference
  - title: "Hermitage: testing transaction isolation levels"
    url: https://github.com/ept/hermitage
    kind: reference
---

The lost update was a write problem, and it had a cheap cure: close the gap between the read and the
write on one row, with an atomic update or a row lock. That cure works because the conflict was on a
single row, and a single row can be locked. This lesson is about the anomaly that defeats that cure,
because its conflict is not on one row at all.

**Write skew** is the general case the lost update was a special case of. Two transactions each read
some rows, check that an invariant holds over them, and -- finding it satisfied -- each makes a write
that is perfectly fine *on its own*. The trap is that the two writes together break the invariant that
each transaction individually took care to preserve. Neither transaction wrote the same row as the
other, so no row lock was ever contended, and both commit happily into a state neither would have
allowed if it had seen the other's write.

The canonical example is an on-call rota with a rule: at least one doctor must be on call at all
times. Alice and Bob are both on call. Both feel unwell and both open the app to go off call. Each
transaction reads the count of on-call doctors, sees 2, concludes that one going off leaves one
behind, and takes *itself* off. Alice's transaction wrote the Alice row; Bob's wrote the Bob row --
different rows, no conflict. Both commit. Now zero doctors are on call, and the invariant each was so
careful to check is broken.

```mermaid
sequenceDiagram
  participant A as Alice's txn
  participant DB as doctors (on_call: Alice, Bob)
  participant B as Bob's txn
  A->>DB: SELECT count(on_call) -> 2
  B->>DB: SELECT count(on_call) -> 2
  Note over A,B: each sees 2, each concludes "safe for me to leave"
  A->>DB: UPDATE Alice.on_call = false
  B->>DB: UPDATE Bob.on_call = false
  Note over A,B: different rows -- no lock conflict
  A->>DB: COMMIT
  B->>DB: COMMIT
  Note over DB: on_call count = 0, invariant broken
```

Snapshot isolation does nothing to stop this. Both transactions read from a snapshot in which the
count is 2; the snapshot is internally consistent and each transaction reasons correctly from it. The
problem is that the thing each one wrote invalidated the premise the *other* one read -- and snapshot
isolation guarantees a stable read view, not that your premises are still true at commit. This is why
write skew is the headline reason snapshot isolation is not serializable, and the whole point of the
snapshot-isolation module later in this part.

## Reproduce write skew

Start a server with the two doctors, both on call.

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
f5344d59d7a533e4bba12a1ff71c40e8683555b9342ed752e54a79ed4526ab0b
$ wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
$ docker exec pg psql -U postgres -q -c "CREATE TABLE doctors (name text PRIMARY KEY, on_call bool)" -c "INSERT INTO doctors VALUES ('alice',true),('bob',true)" -c "CREATE TABLE seen (who text, cnt int)"
```

Both transactions are persistent sessions at REPEATABLE READ. Each reads the on-call count into
`seen`, then each takes a different doctor off call. The two updates touch different rows, so neither
blocks -- which is exactly why write skew is possible. We poll for each step rather than sleeping.

```console runnable
$ mkfifo /tmp/a /tmp/b
$ docker exec -i -e PGAPPNAME=A pg psql -U postgres -q >/dev/null 2>&1 </tmp/a &
[1] 6102
$ docker exec -i -e PGAPPNAME=B pg psql -U postgres -q >/dev/null 2>&1 </tmp/b &
[2] 6112
$ exec 7>/tmp/a 8>/tmp/b
$ printf '%s\n' "BEGIN ISOLATION LEVEL REPEATABLE READ;" "INSERT INTO seen SELECT 'A', count(*) FROM doctors WHERE on_call /*step=a1*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=a1%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "BEGIN ISOLATION LEVEL REPEATABLE READ;" "INSERT INTO seen SELECT 'B', count(*) FROM doctors WHERE on_call /*step=b1*/;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=b1%'\" | grep -qx 1" --timeout 15
```

Both have read a count of 2. Each now takes itself off call -- Alice in A, Bob in B -- and neither
update blocks, because they are different rows:

```console runnable
$ printf '%s\n' "UPDATE doctors SET on_call=false WHERE name='alice' /*step=a2*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=a2%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "UPDATE doctors SET on_call=false WHERE name='bob' /*step=b2*/;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=b2%'\" | grep -qx 1" --timeout 15
```

Both commit. At REPEATABLE READ there is no write-write conflict to detect -- the rows are disjoint --
so both succeed, and the invariant is now broken.

```console runnable
$ printf '%s\n' "COMMIT;" >&7
$ printf '%s\n' "COMMIT;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name IN ('A','B') AND state='idle'\" | grep -qx 2" --timeout 15
$ exec 7>&- 8>&-
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call"
0
[1]-  Done                       docker exec -i -e PGAPPNAME=A pg psql -U postgres -q > /dev/null 2>&1 < /tmp/a
[2]+  Done                       docker exec -i -e PGAPPNAME=B pg psql -U postgres -q > /dev/null 2>&1 < /tmp/b
$ docker exec pg psql -U postgres -tA -F '|' -c "SELECT who,cnt FROM seen ORDER BY who"
A|2
B|2
```

Zero doctors on call. The `seen` record shows both transactions read a count of 2 -- both reasoned
correctly, both preserved the invariant as they saw it, and together they broke it. There is no row a
lock could have protected: Alice's row and Bob's row were each written by exactly one transaction. The
conflict was not between two writes to one row; it was between one transaction's *write* and the
other transaction's earlier *read*.

## Why a row lock cannot help: the phantom

The lost update was curable with `SELECT ... FOR UPDATE` because the dangerous read and the dangerous
write were the same row. Here they are not, and in the worst case the dangerous write is to a row that
does not exist yet when you read. That is a **phantom**: a write in one transaction (an insert, a
delete, or an update that moves a row in or out of a search's range) changes the result of a query
another transaction has already run. Locking the rows you read cannot stop a phantom, because the
offending row was not in the result to be locked.

Booking a meeting room shows it cleanly. The rule: no two bookings for the same room at the same hour.
Build a bookings table and run two people booking room 1 at 10:00 at once.

```console runnable
$ docker exec pg psql -U postgres -q -c "CREATE TABLE booking (room int, hour int)"
```

```mermaid
sequenceDiagram
  participant A
  participant DB as booking (empty)
  participant B
  A->>DB: SELECT count WHERE room=1 AND hour=10 -> 0
  B->>DB: SELECT count WHERE room=1 AND hour=10 -> 0
  Note over A,B: each sees no conflicting booking
  A->>DB: INSERT (1, 10)
  B->>DB: INSERT (1, 10)
  Note over A,B: different rows (new inserts) -- no lock contention
  A->>DB: COMMIT
  B->>DB: COMMIT
  Note over DB: two bookings for room 1 at 10:00
```

Both transactions check for a conflicting booking, both find none because each reads a snapshot
without the other's uncommitted insert, and both insert. A `SELECT ... FOR UPDATE` in the check would
have locked the rows that matched -- but zero rows matched, so it would have locked nothing, and the
two inserts would still both land.

```console runnable
$ mkfifo /tmp/c /tmp/d
$ docker exec -i -e PGAPPNAME=C pg psql -U postgres -q >/dev/null 2>&1 </tmp/c &
[1] 6587
$ docker exec -i -e PGAPPNAME=D pg psql -U postgres -q >/dev/null 2>&1 </tmp/d &
[2] 6597
$ exec 7>/tmp/c 8>/tmp/d
$ printf '%s\n' "BEGIN ISOLATION LEVEL REPEATABLE READ;" "SELECT count(*) FROM booking WHERE room=1 AND hour=10 /*step=c1*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='C' AND state='idle in transaction' AND query LIKE '%step=c1%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "BEGIN ISOLATION LEVEL REPEATABLE READ;" "SELECT count(*) FROM booking WHERE room=1 AND hour=10 /*step=d1*/;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='D' AND state='idle in transaction' AND query LIKE '%step=d1%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "INSERT INTO booking VALUES (1,10) /*step=c2*/;" "COMMIT;" >&7
$ printf '%s\n' "INSERT INTO booking VALUES (1,10) /*step=d2*/;" "COMMIT;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name IN ('C','D') AND state='idle'\" | grep -qx 2" --timeout 15
$ exec 7>&- 8>&-
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM booking WHERE room=1 AND hour=10"
2
[1]-  Done                       docker exec -i -e PGAPPNAME=C pg psql -U postgres -q > /dev/null 2>&1 < /tmp/c
[2]+  Done                       docker exec -i -e PGAPPNAME=D pg psql -U postgres -q > /dev/null 2>&1 < /tmp/d
```

Two bookings for room 1 at 10:00. The insert each transaction made was a phantom to the other -- it
changed the result of the "is this room free?" query the other had already run and trusted. This is
strictly harder than a lost update: there is no existing row to lock at read time, so the row-level
tools that cured the lost update have nothing to grip.

## The cure: SERIALIZABLE

The only general fix is to make the database behave as if the transactions ran one after another --
true serializability. PostgreSQL's SERIALIZABLE level does this with serializable snapshot isolation,
which the later SSI module takes apart: it tracks the read-write dependencies between concurrent
transactions and, when it spots a pattern that could only arise from a non-serializable schedule,
aborts one of them with a serialization failure. Your job is to catch that error and retry.

Clear the double-booking and run the same race at SERIALIZABLE. We capture the loser's error straight
from its session's standard error, which is unbuffered, so the abort is visible the instant it
happens.

```console runnable
$ docker exec pg psql -U postgres -q -c "TRUNCATE booking"
$ mkfifo /tmp/e /tmp/f
$ docker exec -i -e PGAPPNAME=E pg psql -U postgres -q >/dev/null 2>/tmp/e.err </tmp/e &
[1] 6924
$ docker exec -i -e PGAPPNAME=F pg psql -U postgres -q >/dev/null 2>/tmp/f.err </tmp/f &
[2] 6934
$ exec 7>/tmp/e 8>/tmp/f
$ printf '%s\n' "BEGIN ISOLATION LEVEL SERIALIZABLE;" "SELECT count(*) FROM booking WHERE room=1 AND hour=10 /*step=e1*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='E' AND state='idle in transaction' AND query LIKE '%step=e1%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "BEGIN ISOLATION LEVEL SERIALIZABLE;" "SELECT count(*) FROM booking WHERE room=1 AND hour=10 /*step=f1*/;" >&8
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='F' AND state='idle in transaction' AND query LIKE '%step=f1%'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "INSERT INTO booking VALUES (1,10) /*step=e2*/;" "COMMIT;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='E' AND state='idle'\" | grep -qx 1" --timeout 15
$ printf '%s\n' "INSERT INTO booking VALUES (1,10) /*step=f2*/;" "COMMIT;" >&8
$ wait-for "grep -q 'could not serialize' /tmp/f.err" --timeout 15
$ exec 7>&- 8>&-
$ grep -m1 'could not serialize access' /tmp/f.err
ERROR:  could not serialize access due to read/write dependencies among transactions
[1]-  Done                       docker exec -i -e PGAPPNAME=E pg psql -U postgres -q > /dev/null 2> /tmp/e.err < /tmp/e
[2]+  Done                       docker exec -i -e PGAPPNAME=F pg psql -U postgres -q > /dev/null 2> /tmp/f.err < /tmp/f
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM booking WHERE room=1 AND hour=10"
1
```

One booking survives, not two. The second transaction to commit was aborted with
`could not serialize access due to read/write dependencies among transactions` (SQLSTATE 40001),
because SSI saw that its insert and its read, interleaved with the other transaction's, could not
correspond to any serial order. The application that gets this error re-runs its transaction, and on
the retry it reads a snapshot that already contains the first booking, sees the room is taken, and
does not insert. The invariant holds, at the cost of one retry under contention -- which is the trade
the SSI module measures.

Tear it down.

```console runnable
$ docker rm -f pg
pg
$ rm -f /tmp/a /tmp/b /tmp/c /tmp/d /tmp/e /tmp/f /tmp/e.err /tmp/f.err
```

So write skew is the lost update grown up: not two writes to one row, but two writes to different
rows that jointly break an invariant each transaction checked. Its engine is the phantom, a write that
changes a query result another transaction already relied on, and because the dangerous row may not
exist at read time, no row lock can catch it. The general cures are to make the hidden conflict
visible to the database -- a predicate or range lock, the subject of the two-phase-locking module -- or
to let SERIALIZABLE detect the dangerous pattern and abort a transaction, the subject of the SSI
module. Both are where this part goes next, now that you have seen, and captured, every anomaly they
exist to prevent.

```quiz
id: ws-define
question: "What distinguishes write skew from a lost update?"
options:
  - text: "In write skew the two transactions write different rows whose combination breaks an invariant, so there is no single row to lock; a lost update is two writes to the same row"
    correct: true
  - text: "Write skew involves uncommitted data, while a lost update involves only committed data"
    correct: false
  - text: "Write skew happens only at READ COMMITTED, a lost update only at REPEATABLE READ"
    correct: false
  - text: "A lost update breaks an invariant across rows, while write skew overwrites a single value"
    correct: false
explain: "A lost update is two read-modify-writes to the same row, where the second overwrites the first; it is curable with a row lock or an atomic update because there is one row to protect. Write skew generalises it: each transaction reads a set of rows, checks an invariant, and writes a different row, and the two writes together break the invariant though each is individually valid. Because the writes are to disjoint rows, no write-write lock is ever contended, which is exactly why it survives snapshot isolation and defeats the row-level cure."
```

```quiz
id: ws-phantom
question: "What is a phantom, in the sense that makes write skew hard?"
options:
  - text: "A write in one transaction (insert, delete, or a move in or out of a range) that changes the result of a search query another transaction already ran, so locking the rows that query returned cannot prevent it"
    correct: true
  - text: "A row that appears briefly during a dirty read and then disappears on rollback"
    correct: false
  - text: "A deadlock between two transactions that both time out"
    correct: false
  - text: "A cached query result that is served after the underlying rows changed"
    correct: false
explain: "A phantom is a write that alters which rows match a predicate another transaction has already evaluated. In the booking example, each transaction asks 'is room 1 free at 10:00?', gets zero rows, and inserts; each insert is a phantom to the other's query. SELECT ... FOR UPDATE cannot help because it locks the rows a query returned, and the dangerous row did not exist yet -- zero rows matched, so zero rows were locked. Preventing a phantom needs a lock on the predicate or range, not on existing rows, or a serializable level that tracks the read-write dependency."
```

```quiz
id: ws-serializable
question: "At SERIALIZABLE, the booking race leaves one booking and the second committer gets SQLSTATE 40001. What happened and what must the application do?"
options:
  - text: "PostgreSQL's SSI detected that the interleaving of the two transactions' reads and writes had no equivalent serial order and aborted one; the application catches the serialization failure and retries, and the retry sees the first booking and declines"
    correct: true
  - text: "The second INSERT violated a unique constraint, which the application should add to the schema"
    correct: false
  - text: "The second transaction deadlocked and should lower its isolation level to proceed"
    correct: false
  - text: "SERIALIZABLE locked the table so the second transaction timed out waiting"
    correct: false
explain: "SERIALIZABLE in PostgreSQL is serializable snapshot isolation: it lets the transactions run optimistically while tracking the read-write dependencies between them, and when those dependencies form a pattern that no serial execution could produce, it aborts one with 'could not serialize access due to read/write dependencies among transactions', SQLSTATE 40001. There was no unique constraint and no deadlock. The contract is that the application retries on 40001; the retried transaction runs against a snapshot that now includes the committed booking, so it sees the conflict and does not double-book. The cost is the occasional abort-and-retry under contention."
```

```mistakes
- mistake: "Believing REPEATABLE READ / snapshot isolation prevents all the anomalies below SERIALIZABLE"
  fix: "It prevents dirty reads, non-repeatable reads, and read skew, but not write skew or phantoms. Two transactions reading an invariant and writing disjoint rows both commit from a consistent snapshot and jointly break the invariant. If your correctness depends on such an invariant, you need SERIALIZABLE or an explicit lock, not just a snapshot."
- mistake: "Reaching for SELECT ... FOR UPDATE to fix a write-skew or phantom bug"
  fix: "FOR UPDATE locks the rows a query returned. In write skew the dangerous write is to a row the other transaction did not read, and in a phantom the dangerous row does not exist at read time, so there is nothing for FOR UPDATE to lock. You need a predicate or range lock, a materialized conflict row that both transactions do lock, or SERIALIZABLE."
- mistake: "Running at SERIALIZABLE and not handling the serialization failure"
  fix: "SERIALIZABLE guarantees correctness by aborting a transaction with SQLSTATE 40001 when it detects a dangerous read-write dependency. That is not an error to log and give up on -- it is the mechanism working, and the application must catch it and retry the whole transaction. Code that does not retry will surface these as random failures under load."
- mistake: "Assuming a missing unique constraint is the real bug behind a double-booking"
  fix: "A unique constraint would stop this particular double-booking, and you should often add one. But it is a point fix for one invariant; write skew is a general shape that also covers invariants no single constraint can express, like 'at least one doctor on call' or 'the account total stays non-negative across two rows'. The general answer is SERIALIZABLE or an explicit predicate lock."
```

## Practice

```task
id: ws-both-doctors-leave
title: "Send both doctors home"
goal: |
  The setup has started a PostgreSQL server `pg` with `doctors (name text primary key, on_call bool)`
  holding `('alice', true)` and `('bob', true)`, and an empty `seen (who text, cnt int)` table. The
  rule is that at least one doctor must stay on call. It has truncated `/tmp/evidence.jsonl`.

  Reproduce write skew at REPEATABLE READ: both transactions check the count, both decide it is safe
  to leave, both leave, and the invariant breaks.

  1. Open two persistent transactions A and B at REPEATABLE READ. Each reads the count of on-call
     doctors and records it into `seen` (A as who 'A', B as who 'B'). Poll until each read is done --
     do not sleep.
  2. A takes alice off call; B takes bob off call. These are different rows and will not block.
  3. Commit both.
  4. Read the final on-call count and capture it with `cap oncall n=<count>`. Capture each
     transaction's recorded read with `cap sawA n=<A's count>` and `cap sawB n=<B's count>`.

  The broken state is stable once both commit, but each transaction's reasoning (it saw 2) is only in
  the seen record, so capture from there and assert on the record.
folder: /home/learner/lab
hints:
  - "Two FIFOs, two sessions at REPEATABLE READ: `BEGIN ISOLATION LEVEL REPEATABLE READ;` then the recorded read `INSERT INTO seen SELECT 'A', count(*) FROM doctors WHERE on_call /*step=a1*/;`."
  - "Tag each statement with a /*step=...*/ comment and poll pg_stat_activity for `state='idle in transaction' AND query LIKE '%step=a1%'`."
  - "The two updates hit different rows, so neither blocks: `UPDATE doctors SET on_call=false WHERE name='alice'` in A and `name='bob'` in B."
  - "After both commit: `n=$(docker exec pg psql -U postgres -tAc 'SELECT count(*) FROM doctors WHERE on_call'); cap oncall n=$n`, and read seen for sawA/sawB."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE doctors (name text PRIMARY KEY, on_call bool)" -c "INSERT INTO doctors VALUES ('alice',true),('bob',true)" -c "CREATE TABLE seen (who text, cnt int)"
  : > /tmp/evidence.jsonl
checks:
  - name: "zero doctors are on call -- the invariant is broken"
    run: assert-evidence oncall --where n=0 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "transaction A had seen 2 on call when it decided to leave"
    run: assert-evidence sawA --where n=2 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "transaction B had also seen 2 on call"
    run: assert-evidence sawB --where n=2 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the database really has no one on call"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call"
    expect: "0"
solution: |
  mkfifo /tmp/a /tmp/b
  docker exec -i -e PGAPPNAME=A pg psql -U postgres -q >/dev/null 2>&1 </tmp/a &
  docker exec -i -e PGAPPNAME=B pg psql -U postgres -q >/dev/null 2>&1 </tmp/b &
  exec 7>/tmp/a 8>/tmp/b
  printf '%s\n' "BEGIN ISOLATION LEVEL REPEATABLE READ;" "INSERT INTO seen SELECT 'A', count(*) FROM doctors WHERE on_call /*step=a1*/;" >&7
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=a1%'\" | grep -qx 1" --timeout 15
  printf '%s\n' "BEGIN ISOLATION LEVEL REPEATABLE READ;" "INSERT INTO seen SELECT 'B', count(*) FROM doctors WHERE on_call /*step=b1*/;" >&8
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=b1%'\" | grep -qx 1" --timeout 15
  printf '%s\n' "UPDATE doctors SET on_call=false WHERE name='alice' /*step=a2*/;" >&7
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='A' AND state='idle in transaction' AND query LIKE '%step=a2%'\" | grep -qx 1" --timeout 15
  printf '%s\n' "UPDATE doctors SET on_call=false WHERE name='bob' /*step=b2*/;" >&8
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='B' AND state='idle in transaction' AND query LIKE '%step=b2%'\" | grep -qx 1" --timeout 15
  printf '%s\n' "COMMIT;" >&7
  printf '%s\n' "COMMIT;" >&8
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name IN ('A','B') AND state='idle'\" | grep -qx 2" --timeout 15
  exec 7>&- 8>&-
  n=$(docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call")
  a=$(docker exec pg psql -U postgres -tAc "SELECT cnt FROM seen WHERE who='A'")
  b=$(docker exec pg psql -U postgres -tAc "SELECT cnt FROM seen WHERE who='B'")
  cap oncall n=$n
  cap sawA n=$a
  cap sawB n=$b
```
