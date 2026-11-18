---
id: read-skew-non-repeatable
title: "Read skew"
summary: "The anomaly that appears the moment you stop permitting dirty reads and settle for READ COMMITTED, the default on most databases. Within one transaction you read a row, someone else commits a change to it, and you read it again and get a different answer -- a non-repeatable read. The two-row form is worse: you read two rows that should balance, a transfer commits between your reads, and you catch the system mid-move so your two values no longer add up. You reproduce both on PostgreSQL at READ COMMITTED, then turn the dial to REPEATABLE READ and watch a frozen snapshot make them vanish. Every value a transaction saw is captured so the check asserts the inconsistency, not a race."
minutes: 31
objectives:
  - "Define a non-repeatable read and read skew, and distinguish them from a dirty read"
  - "Reproduce a non-repeatable read at READ COMMITTED: the same row returns two different values in one transaction"
  - "Reproduce two-row read skew where a transfer commits between two reads and the totals no longer balance"
  - "Prevent both by raising the level to REPEATABLE READ, which reads from one consistent snapshot"
  - "Capture each value a transaction saw and assert the inconsistency on the record rather than on the live interleaving"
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

READ COMMITTED is where most of your databases sit right now. It is the default in PostgreSQL,
Oracle, and SQL Server, and it makes two promises and no more: you will never see an uncommitted
value (no dirty read), and you will never overwrite one (no dirty write). That is the whole
guarantee. Everything the previous lesson ruled out is gone. What it does *not* promise is that two
reads in the same transaction agree, and the gap between those two promises is this lesson.

The mechanism behind the gap is simple once you see it. At READ COMMITTED, **each statement gets its
own fresh snapshot** of the committed state as of the moment that statement begins. A transaction is
not a window onto one frozen version of the database; it is a sequence of statements, each looking at
whatever was committed when it ran. So if another transaction commits a change between your first
`SELECT` and your second, your second statement sees the new world and the first saw the old one.

A **non-repeatable read** is the single-row form: you read a row, someone commits an update to it,
you read it again, and the value has changed under you. The read was not repeatable -- the same query
in the same transaction gave two answers.

```mermaid
sequenceDiagram
  participant T1
  participant DB as PostgreSQL (READ COMMITTED)
  participant T2
  T1->>DB: BEGIN; SELECT balance (snapshot 1)
  DB-->>T1: 100
  T2->>DB: UPDATE balance = 200; COMMIT
  T1->>DB: SELECT balance (snapshot 2, after T2 committed)
  DB-->>T1: 200
  Note over T1: same row, same transaction, two values
```

Note how this differs from a dirty read. A dirty read showed you a value that was never committed; a
non-repeatable read shows you two values that were *both* committed, just at different instants. No
uncommitted data crosses the boundary. The transaction is behaving exactly as READ COMMITTED
promises -- and still gives you an answer that is hard to reason about, because most application code
that reads a value twice assumes it will not move.

## Reproduce the non-repeatable read

Start a Postgres server and seed one account at 100.

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
4270da15ccba372b7bcb475010773407ab6a5ebb9126f203617431b8f3bd52d3
$ wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
$ docker exec pg psql -U postgres -q -c "CREATE TABLE account (id int PRIMARY KEY, balance int)" -c "INSERT INTO account VALUES (1,100),(2,100)" -c "CREATE TABLE seen (who text, step text, val int)"
```

T1 is a persistent session so it can read, pause, and read again across T2's commit. Each read writes
the value it saw into `seen`, inside T1's own transaction, so after T1 commits we have a durable
record of both observations. We never sleep between steps; we poll `pg_stat_activity` until T1 is
idle-in-transaction with the read we just sent, which proves that read finished before T2 runs.

```console runnable
$ mkfifo /tmp/t1
$ docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q >/dev/null 2>&1 </tmp/t1 &
[1] 4802
$ exec 7>/tmp/t1
$ printf '%s\n' "BEGIN ISOLATION LEVEL READ COMMITTED;" "INSERT INTO seen SELECT 'T1','r1',balance FROM account WHERE id=1 /*step=a1*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle in transaction' AND query LIKE '%step=a1%'\" | grep -qx 1" --timeout 15
```

T1 has now read the row once (seeing 100) inside an open transaction. T2 commits a change to the same
row. T2 does not block, because a plain `SELECT` takes no lock that a writer must wait for:

```console runnable
$ docker exec pg psql -U postgres -q -c "UPDATE account SET balance=200 WHERE id=1"
$ docker exec pg psql -U postgres -tAc "SELECT balance FROM account WHERE id=1"
200
```

The committed value is now 200. T1 reads the same row a second time -- same transaction, same query --
and records what it sees:

```console runnable
$ printf '%s\n' "INSERT INTO seen SELECT 'T1','r2',balance FROM account WHERE id=1 /*step=a2*/;" "COMMIT;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle'\" | grep -qx 1" --timeout 15
$ exec 7>&-
$ docker exec pg psql -U postgres -tA -F '|' -c "SELECT step,val FROM seen WHERE who='T1' ORDER BY step"
r1|100
r2|200
[1]+  Done                       docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q > /dev/null 2>&1 < /tmp/t1
```

The record reads `r1|100` and `r2|200`. One transaction, one row, two values. If T1 had read a
balance, checked that it was under a limit, and then read it again to apply a charge, the second read
could have moved past the limit without T1 ever seeing a value it disallowed.

## The two-row form: read skew

The single-row case is easy to dismiss -- just do not read twice. The two-row case is the one that
corrupts reports, and you cannot dismiss it, because the two reads are of *different* rows and each is
perfectly reasonable on its own. This is **read skew**: you read row A, a transaction that moves value
from A to B commits, you read row B, and because you caught the system exactly mid-transfer your two
values describe a state that never existed as a whole.

Reset the two accounts to 500 each -- a total of 1000 that a transfer between them must preserve.

```console runnable
$ docker exec pg psql -U postgres -q -c "UPDATE account SET balance=500" -c "TRUNCATE seen"
```

```mermaid
sequenceDiagram
  participant T1 as T1 (reader, READ COMMITTED)
  participant DB as PostgreSQL
  participant T2 as T2 (transfer)
  T1->>DB: read acct 1
  DB-->>T1: 500
  T2->>DB: BEGIN; acct1 -= 100; acct2 += 100; COMMIT
  T1->>DB: read acct 2
  DB-->>T1: 600
  Note over T1: T1 believes acct1=500, acct2=600, total 1100 -- 100 too much
```

T1 reads account 1 before the transfer, recording 500:

```console runnable
$ mkfifo /tmp/t1b
$ docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q >/dev/null 2>&1 </tmp/t1b &
[1] 5116
$ exec 7>/tmp/t1b
$ printf '%s\n' "BEGIN ISOLATION LEVEL READ COMMITTED;" "INSERT INTO seen SELECT 'T1','acct1',balance FROM account WHERE id=1 /*step=b1*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle in transaction' AND query LIKE '%step=b1%'\" | grep -qx 1" --timeout 15
```

The transfer commits atomically: 100 moves from account 1 to account 2, so the total is still 1000.
The transfer itself is correct -- it is a single atomic transaction that never leaves the pair out of
balance:

```console runnable
$ docker exec pg psql -U postgres -q -c "BEGIN; UPDATE account SET balance=balance-100 WHERE id=1; UPDATE account SET balance=balance+100 WHERE id=2; COMMIT"
$ docker exec pg psql -U postgres -tAc "SELECT sum(balance) FROM account"
1000
```

The database's total is `1000`, as it must be. Now T1 reads account 2 -- after the transfer -- and
records 600, then totals what it saw across its two reads:

```console runnable
$ printf '%s\n' "INSERT INTO seen SELECT 'T1','acct2',balance FROM account WHERE id=2 /*step=b2*/;" "COMMIT;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle'\" | grep -qx 1" --timeout 15
$ exec 7>&-
$ docker exec pg psql -U postgres -tAc "SELECT sum(val) FROM seen WHERE who='T1' AND step IN ('acct1','acct2')"
1100
[1]+  Done                       docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q > /dev/null 2>&1 < /tmp/t1b
```

T1's total is `1100`. The database never held 1100 -- the invariant was preserved at every instant --
but T1's two reads straddled the transfer and captured account 1 from before and account 2 from
after. A backup taken this way, or a reconciliation report, would show money that does not exist. The
damage is not a wrong row; it is a wrong *relationship* between rows, which no single-row check would
ever catch.

## Freeze the world: REPEATABLE READ

Both anomalies come from each statement taking a fresh snapshot. The fix is to take the snapshot
*once*, at the start of the transaction, and read everything from it: this is **snapshot isolation**,
and in PostgreSQL you ask for it by name as REPEATABLE READ. Every read in the transaction then sees
the database as it was committed at the transaction's start, no matter what commits afterward.

Reset and run the two-row scenario again, with T1 at REPEATABLE READ.

```console runnable
$ docker exec pg psql -U postgres -q -c "UPDATE account SET balance=500" -c "TRUNCATE seen"
$ mkfifo /tmp/t1c
$ docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q >/dev/null 2>&1 </tmp/t1c &
[1] 5435
$ exec 7>/tmp/t1c
$ printf '%s\n' "BEGIN ISOLATION LEVEL REPEATABLE READ;" "INSERT INTO seen SELECT 'T1','acct1',balance FROM account WHERE id=1 /*step=c1*/;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle in transaction' AND query LIKE '%step=c1%'\" | grep -qx 1" --timeout 15
$ docker exec pg psql -U postgres -q -c "BEGIN; UPDATE account SET balance=balance-100 WHERE id=1; UPDATE account SET balance=balance+100 WHERE id=2; COMMIT"
$ printf '%s\n' "INSERT INTO seen SELECT 'T1','acct2',balance FROM account WHERE id=2 /*step=c2*/;" "COMMIT;" >&7
$ wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle'\" | grep -qx 1" --timeout 15
$ exec 7>&-
$ docker exec pg psql -U postgres -tA -F '|' -c "SELECT step,val FROM seen WHERE who='T1' ORDER BY step"
acct1|500
acct2|500
[1]+  Done                       docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q > /dev/null 2>&1 < /tmp/t1c
```

Now T1 reads `acct1|500` and `acct2|500`, total 1000, even though the transfer committed between its
two reads. T1's second read saw account 2 as it was at T1's *start*, not as the transfer left it,
because the whole transaction reads from one frozen snapshot. The transfer is still there -- a fresh
transaction sees 400 and 600 -- but it is invisible to T1, which is exactly the point: T1 sees one
coherent moment, not a smear across several.

Tear it down.

```console runnable
$ docker rm -f pg
pg
$ rm -f /tmp/t1 /tmp/t1b /tmp/t1c
```

So READ COMMITTED buys you no dirty reads and nothing about agreement between reads: a row can change
under you, and two rows can be caught mid-transfer so their relationship is wrong. REPEATABLE READ
buys the missing guarantee by reading everything from one snapshot taken at the start. It feels like
the end of the story -- a frozen, consistent view is surely enough. It is not, and the reason is
that a snapshot governs what you *read*, not how your *writes* interact with the reads of others. That
is the lost update, next.

```quiz
id: rs-mechanism
question: "At READ COMMITTED, why can one transaction read the same row twice and get two different values?"
options:
  - text: "Each statement takes a fresh snapshot of committed state, so a commit by another transaction between the two reads is visible to the second read but not the first"
    correct: true
  - text: "The second read returns uncommitted data that the first read did not"
    correct: false
  - text: "READ COMMITTED caches the first read and invalidates it on any write anywhere"
    correct: false
  - text: "The transaction is silently restarted between the two statements"
    correct: false
explain: "READ COMMITTED guarantees you never see uncommitted data, but it snapshots per statement, not per transaction. The first SELECT sees committed state as of when it ran; a concurrent transaction commits; the second SELECT sees committed state as of when it ran, which now includes that commit. Both values were genuinely committed -- this is not a dirty read -- but they differ, which is why the read is called non-repeatable. REPEATABLE READ removes the effect by snapshotting once at transaction start."
```

```quiz
id: rs-read-skew
question: "Two accounts hold 500 each. A reader reads account 1 (500), a transfer of 100 from account 1 to account 2 commits, then the reader reads account 2 (600). What has gone wrong, given the transfer itself was a correct atomic transaction?"
options:
  - text: "The reader's two reads straddled the transfer, so it saw account 1 before and account 2 after and computed a total of 1100 that the database never actually held"
    correct: true
  - text: "The transfer was not atomic, since the total briefly became 1100"
    correct: false
  - text: "The reader performed a dirty read of the transfer's uncommitted state"
    correct: false
  - text: "Account 2 was double-counted because of a missing lock on it"
    correct: false
explain: "This is read skew, the two-row form of a non-repeatable read. The transfer preserved the total of 1000 at every instant -- it was atomic and correct. The error is entirely in the reader: at READ COMMITTED its two reads were taken from different snapshots, one before and one after the transfer, so the pair of values it holds describes a state the database never occupied. No uncommitted data was involved, and no single-row check would catch it because each value is individually correct; only the relationship between them is wrong."
```

```quiz
id: rs-fix
question: "How does REPEATABLE READ (snapshot isolation) prevent read skew?"
options:
  - text: "The transaction takes one snapshot at its start and reads everything from it, so commits by others after that point are invisible and all reads describe one consistent instant"
    correct: true
  - text: "It locks every row the transaction reads until the transaction commits"
    correct: false
  - text: "It re-runs the transaction until two consecutive reads agree"
    correct: false
  - text: "It forbids other transactions from committing while this one is open"
    correct: false
explain: "Snapshot isolation freezes the read view at transaction start. Every statement in the transaction reads from that one snapshot, so a transfer that commits afterward simply does not exist from this transaction's point of view, and the two account reads come from the same consistent moment. Crucially it does this without locking readers against writers -- other transactions keep committing freely; their work is just not visible here. That read-side guarantee is strong, but it says nothing about write conflicts, which is why snapshot isolation still permits lost updates and write skew."
```

```mistakes
- mistake: "Treating READ COMMITTED as 'the transaction sees a consistent view'"
  fix: "It does not. READ COMMITTED snapshots per statement, so two reads in one transaction can disagree and two rows can be caught mid-update. For a consistent view across multiple reads you need REPEATABLE READ (snapshot isolation), which snapshots once at transaction start."
- mistake: "Confusing a non-repeatable read with a dirty read"
  fix: "A dirty read returns uncommitted data that may be rolled back. A non-repeatable read returns two values that were both committed, at different instants. READ COMMITTED forbids the first and permits the second; the difference is whether the data you saw was ever committed, not whether it changed."
- mistake: "Assuming a correct atomic transfer cannot produce an inconsistent report"
  fix: "The transfer can be flawless and still be caught mid-move by a reader whose statements straddle the commit. The inconsistency lives in the reader, not the writer. Run the reader at REPEATABLE READ so its reads come from one snapshot, or the report will occasionally show money that does not exist."
- mistake: "Reaching for locks to fix read skew"
  fix: "Locking every row a long report reads throttles the writers it runs alongside. Snapshot isolation gives the same consistent view with no reader-writer locking at all -- the reader sees a frozen instant while writers proceed. That is the mechanism REPEATABLE READ uses, and it is why it scales where read locks do not."
```

## Practice

```task
id: rs-non-repeatable
title: "Make one row return two values"
goal: |
  The setup has started a PostgreSQL server `pg` with `account (id int primary key, balance int)`
  holding `(1, 100)` and an empty `seen (who text, step text, val int)` table. It has truncated
  `/tmp/evidence.jsonl`.

  Reproduce a non-repeatable read at READ COMMITTED and capture both values the reader saw.

  1. Open a persistent transaction T1 at READ COMMITTED and read `balance` for id 1, recording what it
     saw into `seen` as step `r1`. Poll `pg_stat_activity` until T1 is idle-in-transaction with that
     read done -- do not sleep.
  2. In a separate connection, commit an update of `balance` to `200`.
  3. In T1, read `balance` again and record it as step `r2`, then COMMIT T1.
  4. Read the two recorded values back and capture them: `cap r1 val=<step r1>` and
     `cap r2 val=<step r2>`.

  The first value is gone from the live row the moment the update commits, so record both reads inside
  T1 and assert on the record, not on the current balance.
folder: /home/learner/lab
hints:
  - "Tag each read with a SQL comment so you can poll for it: `INSERT INTO seen SELECT 'T1','r1',balance FROM account WHERE id=1 /*step=a1*/;` then wait for `query LIKE '%step=a1%'` and `state='idle in transaction'`."
  - "Feed T1 through a FIFO: `mkfifo /tmp/t1; docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q >/dev/null 2>&1 </tmp/t1 & exec 7>/tmp/t1`."
  - "The concurrent update is a one-shot: `docker exec pg psql -U postgres -q -c \"UPDATE account SET balance=200 WHERE id=1\"`."
  - "After T1 commits, read the record with `docker exec pg psql -U postgres -tAc \"SELECT val FROM seen WHERE step='r1'\"` and cap it."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE TABLE account (id int PRIMARY KEY, balance int)" -c "INSERT INTO account VALUES (1,100)" -c "CREATE TABLE seen (who text, step text, val int)"
  : > /tmp/evidence.jsonl
checks:
  - name: "the first read saw 100"
    run: assert-evidence r1 --where val=100 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the second read of the same row saw 200"
    run: assert-evidence r2 --where val=200 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "both values are genuinely in the seen record"
    run: docker exec pg psql -U postgres -tAc "SELECT count(DISTINCT val) FROM seen WHERE who='T1' AND step IN ('r1','r2')"
    expect: "2"
solution: |
  mkfifo /tmp/t1
  docker exec -i -e PGAPPNAME=T1 pg psql -U postgres -q >/dev/null 2>&1 </tmp/t1 &
  exec 7>/tmp/t1
  printf '%s\n' "BEGIN ISOLATION LEVEL READ COMMITTED;" "INSERT INTO seen SELECT 'T1','r1',balance FROM account WHERE id=1 /*step=a1*/;" >&7
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle in transaction' AND query LIKE '%step=a1%'\" | grep -qx 1" --timeout 15
  docker exec pg psql -U postgres -q -c "UPDATE account SET balance=200 WHERE id=1"
  printf '%s\n' "INSERT INTO seen SELECT 'T1','r2',balance FROM account WHERE id=1 /*step=a2*/;" "COMMIT;" >&7
  wait-for "docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE application_name='T1' AND state='idle'\" | grep -qx 1" --timeout 15
  exec 7>&-
  r1=$(docker exec pg psql -U postgres -tAc "SELECT val FROM seen WHERE who='T1' AND step='r1'")
  r2=$(docker exec pg psql -U postgres -tAc "SELECT val FROM seen WHERE who='T1' AND step='r2'")
  cap r1 val=$r1
  cap r2 val=$r2
```
