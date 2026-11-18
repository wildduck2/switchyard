---
id: atomicity-and-durability
title: "Atomicity and durability"
summary: "Atomicity and durability are the two ACID letters you can prove by pulling the power. This lesson runs Postgres and does exactly that. First it holds a transfer half-done -- the debit written, the matching credit not yet -- and hard-kills the server before the commit, then restarts and shows the books are balanced: the uncommitted debit left no trace, which is atomicity across a crash. Then it commits a second transfer and hard-kills again, and shows that one survived, which is durability. The two guarantees are the two halves of the same recovery pass: after a crash, every committed change is present and no uncommitted change is visible."
minutes: 34
objectives:
  - "Hold a transaction half-applied, crash the server before commit, and show recovery left no half-change"
  - "Explain why an uncommitted write that may already be on disk is still invisible after recovery"
  - "Commit a transaction, crash the server, and show the committed change survived"
  - "State atomicity and durability as the two halves of one guarantee: committed present, uncommitted invisible"
  - "Capture the post-crash state as evidence and assert the invariants rather than exact values"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Transactions (Chapter 7)"
    url: https://dataintensive.net/
  - title: "Database Internals (Petrov) -- Recovery, WAL and atomicity"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL: reliability and the write-ahead log"
    url: https://www.postgresql.org/docs/17/wal-reliability.html
    kind: reference
  - title: "PostgreSQL: SET TRANSACTION and COMMIT"
    url: https://www.postgresql.org/docs/17/sql-commit.html
    kind: reference
---

The previous lesson placed the four letters. This one takes the two that you can prove with a
power cord and proves them. Atomicity and durability are the ACID guarantees about *failure*: what the
data looks like after a transaction is interrupted, and what it looks like after a committed
transaction is followed by a crash. They are easy to state and tempting to take on faith, and the
whole spirit of this course is that you do not take the interesting things on faith -- you run a real
database, you kill it the way a data centre kills it, and you read the result.

The two letters turn out to be two halves of one thing. A crash can catch transactions in three
states: already committed, never started, and -- the dangerous one -- in flight, with some of their
writes done and some not. Recovery has to produce a world in which the committed ones are fully
present and the in-flight ones are fully absent. "Committed ones present" is durability. "In-flight
ones absent" is atomicity across a crash. One recovery pass delivers both, which is why it makes sense
to study them together.

```mermaid A crash catches transactions in three states; recovery resolves all three
flowchart TB
  X["crash"] --> C["committed before the crash"]
  X --> N["never started"]
  X --> F["in flight: some writes done,<br/>commit not yet reached"]
  C --> RC["recovery: fully present<br/>(durability)"]
  N --> RN["recovery: nothing to do"]
  F --> RF["recovery: fully absent<br/>(atomicity)"]
```

## The transfer, and the dangerous moment

Use the classic example because it makes the failure vivid: move money between two accounts. A
transfer is two writes -- debit one account, credit another -- and the invariant is that the sum never
changes. The dangerous moment is *between the two writes*. If the server dies there, the debit has
happened and the credit has not, money has vanished, and the books do not balance. Atomicity is the
promise that this intermediate state is never durable: either both writes survive the crash or
neither does.

Start a database and build the two accounts, each holding 1000, so the total in the system is 2000:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
5842ff2f4c6cb50961183f58609550476ba342eacfd2fe65ae7308fa89ca1c67
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE TABLE accounts (id int PRIMARY KEY, balance int NOT NULL)"
$ docker exec -u postgres pg psql -q -c "INSERT INTO accounts VALUES (1, 1000), (2, 1000)"
```

First, the easy direction: atomicity when you abort on purpose, with no crash at all. Begin a
transfer, do the debit, then roll back instead of committing. The debit evaporates:

```console runnable
$ docker exec -i -u postgres pg psql -q <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance - 300 WHERE id = 1;
ROLLBACK;
SQL
$ docker exec -u postgres pg psql -tAc "SELECT id, balance FROM accounts ORDER BY id"
1|1000
2|1000
```

Both balances are still 1000. `ROLLBACK` is atomicity you asked for; the hard case is atomicity you
did not ask for, when the server is killed mid-transaction and never gets to run rollback at all.

## Crash with a transfer half-applied

Here is the real test. We will start a transaction, do the debit, and then *hold* the transaction
open -- not committed -- while we pull the power. To hold it open deterministically we put a long
`pg_sleep` after the debit and run the whole thing in the background, so the transaction is parked
mid-transfer with the debit applied inside its own session and the commit still far away.

Launch the half-transfer in the background. It debits 500 from account 1, then sleeps:

```console runnable
$ docker exec -i -u postgres pg psql -q <<'SQL' &
BEGIN;
UPDATE accounts SET balance = balance - 500 WHERE id = 1;
SELECT pg_sleep(30);
UPDATE accounts SET balance = balance + 500 WHERE id = 2;
COMMIT;
SQL
[1] 32709
```

Do not guess when the debit has run -- **wait for it**. The transaction's current statement, visible
in `pg_stat_activity`, is the `pg_sleep` once the debit is behind it, so poll until a backend is
actively sleeping:

```console runnable
$ wait-for "docker exec -u postgres pg psql -tAc \"SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()\" | grep -qx 1" --timeout 30
wait-for: timed out after 30s waiting for: docker exec -u postgres pg psql -tAc "SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()" | grep -qx 1
--- last attempt ---
 pg_sleep
----------

(1 row)

[1]+  Done                       docker exec -i -u postgres pg psql -q <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance - 500 WHERE id = 1;
SELECT pg_sleep(30);
UPDATE accounts SET balance = balance + 500 WHERE id = 2;
COMMIT;
SQL
```

At this instant the debit is real inside the parked session -- that session, if it read the row, would
see 500 -- but it is uncommitted, so no other session sees it and it may or may not have been written
out to the data files yet. This is precisely the dangerous intermediate state. Pull the power:

```console runnable
$ docker kill pg
pg
```

`docker kill` sends `SIGKILL`, which the process cannot catch, so Postgres dies instantly with the
transaction still open and the credit never issued. The background client's connection breaks; that is
expected. Bring the server back:

```console runnable
$ docker start pg
pg
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
```

On restart Postgres sees it was not shut down cleanly and runs crash recovery before accepting
connections. Now read the books:

```console runnable
$ docker exec -u postgres pg psql -tAc "SELECT id, balance FROM accounts ORDER BY id"
1|500
2|1500
$ docker exec -u postgres pg psql -tAc "SELECT sum(balance) FROM accounts"
2000
```

Both accounts hold 1000 and the sum is 2000. The debit of 500 is gone. The transaction never
committed, so recovery treated its writes as work that must not survive, and the half-transfer left no
trace. That is atomicity across a crash: the one state that would have broken the invariant -- 500 and
1000, sum 1500 -- is exactly the state the system guarantees you will never find after recovery.

A subtle point worth dwelling on, because it is where intuition fails. The uncommitted debit may
genuinely have been written to the write-ahead log and even flushed to a data page before the crash;
Postgres does not hold all of a transaction's changes in memory until commit. So "it was never written
to disk" is not why the debit disappeared. The debit disappeared because it was never *committed*, and
recovery and the multi-version visibility rules together ensure that the changes of a transaction with
no commit record are never visible to anyone. Atomicity is not a promise that uncommitted writes stay
off disk; it is a promise that uncommitted writes never become *visible*, whatever disk they touched.

```mermaid The half-transfer never becomes visible
sequenceDiagram
  participant T as Parked txn
  participant W as WAL / pages
  participant R as Recovery
  T->>W: debit 500 (uncommitted, may reach disk)
  Note over T: crash before COMMIT -- no commit record written
  R->>W: scan on restart
  R->>R: txn has no commit record -> its changes are not visible
  Note over R: accounts read 1000 / 1000, sum 2000 -- no half-change
```

## Commit, then crash: durability

Now the other half. Do a transfer and let it commit normally. Then kill the server and show the
committed change is still there -- that is durability, and it is the guarantee the write-ahead log
exists to provide.

Transfer 200 from account 1 to account 2 and commit it:

```console runnable
$ docker exec -i -u postgres pg psql -q <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance - 200 WHERE id = 1;
UPDATE accounts SET balance = balance + 200 WHERE id = 2;
COMMIT;
SQL
$ docker exec -u postgres pg psql -tAc "SELECT id, balance FROM accounts ORDER BY id"
1|300
2|1700
```

Account 1 holds 800, account 2 holds 1200. With Postgres's default `synchronous_commit`, the commit's
WAL record was fsynced before `COMMIT` returned, so the change is durable in the log even though its
data pages may still be dirty in memory. Kill the server before any checkpoint necessarily flushed
those pages:

```console runnable
$ docker kill pg
pg
$ docker start pg
pg
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
```

Read the books after recovery:

```console runnable
$ docker exec -u postgres pg psql -tAc "SELECT id, balance FROM accounts ORDER BY id"
1|300
2|1700
$ docker exec -u postgres pg psql -tAc "SELECT sum(balance) FROM accounts"
2000
```

Still 800 and 1200, sum still 2000. The committed transfer survived the crash. Recovery replayed the
commit's WAL record forward and rebuilt whatever pages the crash had lost, so the change that was
promised durable when `COMMIT` returned is present after the power came back. Durability came from the
log being flushed at commit, not from the pages ever reaching disk on their own -- the same mechanism
you built and crashed in the storage part, here seen as the D of ACID.

Put the two crashes side by side and the unity is clear. The same hard kill, the same recovery pass,
and two opposite outcomes decided by one fact: was there a commit record? With a commit record the
change is durable and recovery keeps it. Without one the change is atomic-aborted and recovery drops
it. Committed present, uncommitted invisible -- the two letters are one guarantee read from two sides.

```console runnable
$ docker rm -f pg
pg
```

## Grade the invariant

The exact balances during the run do not matter and the log wording varies by version, so the task
asserts relationships: the sum is conserved across both crashes, the half-applied transfer left no
trace, and the committed transfer survived. Capture each post-crash reading and assert the verdicts.

```task
id: ad-crash-atomicity-durability
title: "Crash a half-transfer, then crash a committed one"
goal: |
  The setup has started PostgreSQL in a container named `pg` and built `accounts (id int primary key,
  balance int not null)` with two rows holding 1000 each, so the total is 2000. `/tmp/evidence.jsonl`
  is truncated.

  Prove atomicity across a crash, then durability across a crash.

  1. In the background, run one transaction that debits 500 from account 1, then `SELECT pg_sleep(30)`,
     then credits account 2, then commits -- so the transfer is parked after the debit and before the
     commit.
  2. Wait until the debit has run by polling `pg_stat_activity` for a backend that is `state='active'`
     with a query containing `pg_sleep`. Do not sleep a fixed amount and hope.
  3. Hard-kill the server with `docker kill pg`, restart with `docker start pg`, and wait for it to
     accept connections again.
  4. Read the balances and capture `cap atom sum=<v> acct1=<v>`, then capture
     `cap verdict no_half_change=<true|false>`, true when the sum is 2000 and account 1 is back to
     1000 (the uncommitted debit left no trace).
  5. Now run a transaction that transfers 200 from account 1 to account 2 and commits. Hard-kill,
     restart and wait again.
  6. Read the balances and capture `cap verdict durable=<true|false>`, true when the sum is still
     2000 and account 1 is 800 and account 2 is 1200 (the committed transfer survived).

  Every assertion is a relationship -- a conserved sum, a restored value, a surviving value -- never a
  reading taken live during the race.
hints:
  - "Park the transfer with a heredoc in the background: `docker exec -i -u postgres pg psql -q <<'SQL' &` with BEGIN, the debit, SELECT pg_sleep(30), the credit and COMMIT, then SQL on its own line."
  - "Readiness, not sleep: `wait-for \"docker exec -u postgres pg psql -tAc \\\"SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()\\\" | grep -qx 1\" --timeout 30`."
  - "After `docker start pg`, poll `wait-for \"docker exec -u postgres pg pg_isready -q\" --timeout 60` before you query."
  - "Turn readings into a verdict with awk: `awk -v s=\"$S\" -v a=\"$A\" 'BEGIN{print (s==2000 && a==1000)?\"true\":\"false\"}'`."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE TABLE accounts (id int PRIMARY KEY, balance int NOT NULL)"
  docker exec -u postgres pg psql -q -c "INSERT INTO accounts VALUES (1, 1000), (2, 1000)"
  : > /tmp/evidence.jsonl
checks:
  - name: "the half-applied transfer left no trace after the crash"
    run: assert-evidence verdict --where no_half_change=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the committed transfer survived the crash"
    run: assert-evidence verdict --where durable=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the books balance at the end"
    run: docker exec -u postgres pg psql -tAc "SELECT sum(balance) FROM accounts"
    expect: "2000"
    within: 20
  - name: "the committed transfer is actually present"
    run: docker exec -u postgres pg psql -tAc "SELECT balance FROM accounts WHERE id = 1"
    expect: "800"
    within: 20
solution: |
  bal() { docker exec -u postgres pg psql -tAc "SELECT balance FROM accounts WHERE id = $1"; }
  total() { docker exec -u postgres pg psql -tAc "SELECT sum(balance) FROM accounts"; }
  docker exec -i -u postgres pg psql -q <<'SQL' &
  BEGIN;
  UPDATE accounts SET balance = balance - 500 WHERE id = 1;
  SELECT pg_sleep(30);
  UPDATE accounts SET balance = balance + 500 WHERE id = 2;
  COMMIT;
  SQL
  wait-for "docker exec -u postgres pg psql -tAc \"SELECT count(*) FROM pg_stat_activity WHERE state='active' AND query LIKE '%pg_sleep%' AND pid <> pg_backend_pid()\" | grep -qx 1" --timeout 30
  docker kill pg
  docker start pg
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  S=$(total); A=$(bal 1)
  cap atom sum="$S" acct1="$A"
  nh=$(awk -v s="$S" -v a="$A" 'BEGIN{print (s==2000 && a==1000)?"true":"false"}')
  cap verdict no_half_change="$nh"
  docker exec -i -u postgres pg psql -q <<'SQL'
  BEGIN;
  UPDATE accounts SET balance = balance - 200 WHERE id = 1;
  UPDATE accounts SET balance = balance + 200 WHERE id = 2;
  COMMIT;
  SQL
  docker kill pg
  docker start pg
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  S2=$(total); A2=$(bal 1); B2=$(bal 2)
  dur=$(awk -v s="$S2" -v a="$A2" -v b="$B2" 'BEGIN{print (s==2000 && a==800 && b==1200)?"true":"false"}')
  cap verdict durable="$dur"
```

```quiz
id: ad-half-transfer
question: "A transfer debits account 1 and the server is hard-killed before the matching credit and before any commit. After recovery, what do you find and why?"
options:
  - text: "Both accounts are unchanged and the sum is conserved: the transaction never committed, so recovery makes all of its writes -- including the debit -- invisible, which is atomicity across a crash"
    correct: true
  - text: "Account 1 is debited and account 2 is not credited, because the debit had already been written to disk"
    correct: false
  - text: "Both writes are present, because recovery completes any transaction that had started"
    correct: false
  - text: "The database refuses to start, because the data is now inconsistent"
    correct: false
explain: "Atomicity guarantees all-or-nothing, so the one state that breaks the invariant -- debited but not credited -- is exactly the state you never find after recovery. The transaction had no commit record, so recovery and the visibility rules treat its changes as work that must not survive, and the books balance. Crucially this holds even if the debit reached the WAL or a data page before the crash: atomicity is about visibility, not about keeping uncommitted writes off disk."
```

```quiz
id: ad-uncommitted-on-disk
question: "Why is it wrong to explain the vanished debit by saying the uncommitted write never reached disk?"
options:
  - text: "Postgres may write an uncommitted transaction's changes to the WAL or a data page before commit; the debit vanishes because there was no commit record, so recovery and the visibility rules never make those changes visible, not because they stayed off disk"
    correct: true
  - text: "The uncommitted write is always kept in memory until commit, so it genuinely never reaches disk"
    correct: false
  - text: "The operating system erases uncommitted pages during the crash"
    correct: false
  - text: "Postgres writes uncommitted changes to a separate disk that is wiped on restart"
    correct: false
explain: "A database does not hold all of a transaction's changes in memory until commit -- that would not scale, and it would make long transactions impossible. Uncommitted changes can and do reach durable storage. What makes them disappear is the absence of a commit record: recovery keeps only changes whose transaction committed, and multi-version visibility never shows a row version created by a transaction that did not commit. Atomicity is a statement about what becomes visible, which is why it survives the fact that the write may have touched disk."
```

```quiz
id: ad-durability-source
question: "A committed transfer survives a hard kill even though its data pages were still dirty in memory at the crash. Where did its durability come from?"
options:
  - text: "The commit's write-ahead-log record was fsynced to disk before COMMIT returned, and recovery replayed it forward to rebuild the pages the crash lost"
    correct: true
  - text: "The data pages were secretly flushed to disk at commit time"
    correct: false
  - text: "The operating system preserved the dirty pages across the crash in its cache"
    correct: false
  - text: "The container kept the memory alive between docker kill and docker start"
    correct: false
explain: "With synchronous_commit on, the commit path fsyncs the transaction's WAL record before returning, so the change is durable in the log the instant COMMIT comes back -- regardless of whether its data pages ever made it to the data files. The crash discarded those dirty pages, and recovery replayed the committed WAL record forward to rebuild them. Durability is a property of the log being flushed at commit, not of the pages being written, which is the entire reason a write-ahead log exists."
```

```quiz
id: ad-two-halves
question: "Why does it make sense to treat atomicity and durability as two halves of one recovery guarantee?"
options:
  - text: "A single recovery pass must leave every committed transaction fully present (durability) and every uncommitted one fully absent (atomicity); the outcome for each transaction is decided by one fact -- whether it has a commit record"
    correct: true
  - text: "They are the same property under two names, so any system with one automatically has the other"
    correct: false
  - text: "Both are provided by isolation levels, so configuring isolation configures both at once"
    correct: false
  - text: "Durability is only needed when atomicity fails, so they never apply at the same time"
    correct: false
explain: "A crash catches transactions committed, never-started, or in flight. Recovery resolves all of them in one pass by asking a single question of each: is there a commit record? If yes, replay it forward and keep it -- that is durability. If no, drop its changes and make them invisible -- that is atomicity. Committed present, uncommitted invisible is the same guarantee read from two sides, which is why one mechanism delivers both and why they are studied together."
```

```mistakes
- mistake: "Believing a committed change is lost if its data pages had not reached disk before the crash"
  fix: "Durability comes from the commit's WAL record being fsynced at commit, not from the data pages being written. Recovery replays the committed record forward and rebuilds the lost pages, so a committed row whose page was still dirty is restored. You watched exactly this with the 200 transfer surviving a hard kill."
- mistake: "Explaining atomicity by claiming uncommitted writes never touch disk"
  fix: "They can and do -- Postgres writes a transaction's changes to the WAL and pages before commit. The uncommitted debit vanished because it had no commit record, so recovery and the visibility rules never make it visible. Atomicity is about visibility, not about keeping writes out of durable storage."
- mistake: "Testing durability by stopping the database cleanly"
  fix: "A clean stop flushes everything and writes a shutdown checkpoint, so there is nothing to recover and the test proves nothing. Use docker kill, which sends SIGKILL and cannot be caught, to reproduce a real power loss with dirty pages still in memory. Only then does recovery actually run."
- mistake: "Sleeping a fixed amount to catch a transaction mid-write before crashing it"
  fix: "A fixed sleep is a bet on timing that fails under load. Poll pg_stat_activity for a backend that is active on the pg_sleep statement, which proves the debit already ran, and only then kill the server. Wait for the state you need; do not assume it has arrived."
```
