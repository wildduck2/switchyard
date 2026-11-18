---
id: what-si-still-allows
title: "What snapshot isolation still allows"
summary: "Snapshot isolation feels like safety, and for reading it almost is -- but it is not serializability, and the gap between them has a name: write skew. Two transactions each read an overlapping set of rows, each check a rule against what they read, each write a different row, and both commit from snapshots that were individually valid -- and together they break an invariant neither broke alone. Nothing is overwritten, so the lost-update defence does not fire; the writes touch different rows, so there is no write-write conflict to catch. This lesson reproduces the classic on-call-doctors write skew under REPEATABLE READ on Postgres, watches both transactions commit an invariant into ruin, and then flips the same interleaving to SERIALIZABLE and watches Postgres abort one -- which is the whole reason the next module exists."
minutes: 32
objectives:
  - "Define write skew: two transactions read an overlapping set, each decides from a valid snapshot, each writes a different row, and together they violate an invariant"
  - Distinguish write skew from a lost update -- nothing is overwritten and the writes land on different rows, so neither snapshot-isolation defence applies
  - Reproduce write skew under Postgres REPEATABLE READ with two doctors each going off-call from a snapshot that said someone else was covering
  - "Explain why snapshot isolation cannot catch it: it tracks write-write conflicts, not the read-write dependency (anti-dependency) that forms the cycle"
  - Flip the same interleaving to SERIALIZABLE and show Postgres aborting one transaction with a serialization failure to preserve the invariant
  - Capture the broken and the preserved invariant as evidence and assert on the capture
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation (Repeatable Read and Serializable)"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "Serializable Isolation for Snapshot Databases (Cahill, Rohm, Fekete)"
    url: https://dl.acm.org/doi/10.1145/1620585.1620587
    kind: reference
    note: "The SSI result Postgres implements: catch write skew by detecting the dangerous read-write structure."
  - title: "A Critique of ANSI SQL Isolation Levels (Berenson et al.)"
    url: https://www.microsoft.com/en-us/research/publication/a-critique-of-ansi-sql-isolation-levels/
    kind: reference
    note: "Names write skew (anomaly A5B) and shows it is exactly what snapshot isolation leaves open."
---

Snapshot isolation did so much good in the last two lessons -- read skew gone, consistent reports,
non-blocking readers -- that it is tempting to file it under "solved" and move on. Do not. Snapshot
isolation is **not** serializability, and the difference is not academic. There is a whole class of
bug that runs clean through it, commits without an error, overwrites nothing, and leaves an invariant
in ruins. It is called **write skew**, and it is the most important thing to understand about the
limits of the isolation level you will most often be running.

## The shape of write skew

Here is the pattern, and it is worth memorising because once you see it you see it everywhere:

1. Two transactions read an **overlapping set** of rows.
2. Each **checks a rule** against what it read and concludes it may proceed.
3. Each **writes a different row** (or inserts one), so the writes do not collide.
4. Both commit.
5. The rule, which each transaction honestly verified, is now **false** -- and neither transaction
   could have broken it alone.

The textbook instance is on-call doctors. A hospital requires **at least one doctor on call** at all
times. Two doctors, Alice and Bob, are both on call and both feeling unwell, and each opens the app to
go off call. Each transaction does the same thing: it checks how many doctors are currently on call,
sees that the count is 2 (so there will still be coverage after I leave), and sets its own doctor to
off call.

```mermaid
flowchart TB
  subgraph T1["Alice's transaction"]
    A1["read: on-call count = 2"] --> A2["rule holds (>= 1 will remain)"] --> A3["set Alice off call"]
  end
  subgraph T2["Bob's transaction"]
    B1["read: on-call count = 2"] --> B2["rule holds (>= 1 will remain)"] --> B3["set Bob off call"]
  end
  A3 --> C["both commit"]
  B3 --> C
  C --> D["on-call count = 0<br/>invariant broken"]
```

Run either transaction alone and nothing goes wrong: Alice checks, sees 2, goes off, and Bob is still
covering. Run them *concurrently under snapshot isolation* and both read the count 2 from their own
snapshots -- taken before either write -- both conclude coverage is safe, both write their own row,
both commit. Now the count is 0, the hospital has nobody on call, and there is no error anywhere, no
overwritten value, no lock wait. Each doctor made a correct decision from a view of the world that was
true when they looked and false by the time they acted.

## Why neither snapshot-isolation defence fires

You met two things snapshot isolation does stop. It is worth being precise about why both miss here.

A **lost update** is two transactions reading the same row, both computing a new value from it, and
both writing it back, so one write is silently discarded. Snapshot isolation (in Postgres REPEATABLE
READ) catches that: when your write lands on a row that changed after your snapshot, it aborts you with
a serialization error. But write skew does not write the same row. Alice writes Alice's row; Bob writes
Bob's. Neither write lands on a row the other changed, so there is no stale-row conflict to detect.

A **write-write conflict** is two transactions trying to modify the same row; the database can serialise
those by making one wait or abort. But again, the two writes here are to **different rows**. From the
database's point of view, Alice updating her row and Bob updating his are completely independent writes
that happen to commit near each other. There is nothing about the *writes* that is in conflict.

The conflict is entirely in the **reads**. Alice's decision depended on Bob's row still saying "on
call"; Bob's decision depended on Alice's. Each transaction read a row the other then changed. That is
a **read-write dependency** -- an anti-dependency -- and plain snapshot isolation does not track it,
because it only watches for writes colliding with writes. The information needed to catch write skew is
"who read what that someone else then wrote", and snapshot isolation throws that information away.

## Reproduce it under REPEATABLE READ

Start a Postgres and set up the two on-call doctors:

```console runnable
$ docker run -d --name pg_ws \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
ebde9913d27cecfbb66c6b9eaa375a9de90a2e8cc3a4f84c60375e52c820d6ae
$ wait-for --timeout 60 -- docker exec pg_ws pg_isready -U postgres -q
$ docker exec pg_ws psql -U postgres -c \
    "CREATE TABLE oncall (name text PRIMARY KEY, on_call boolean); INSERT INTO oncall VALUES ('alice', true), ('bob', true)"
CREATE TABLE
INSERT 0 2
```

Run both doctors' transactions at REPEATABLE READ, concurrently. Each counts the on-call doctors,
pauses, then takes itself off call and commits. The two pauses are staggered (4 and 8 seconds) only so
the commits are cleanly ordered; the synchronisation that matters is waiting for **both** transactions
to be sitting in their transaction (`idle in transaction`) before anything commits, which guarantees
both took their snapshots -- both read 2 -- before either write:

```console runnable
$ ( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 4; printf "UPDATE oncall SET on_call = false WHERE name = 'alice';\nCOMMIT;\n") | docker exec -i pg_ws psql -U postgres -tA > /tmp/alice.log 2>&1 ) &
[1] 49483
$ ( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 8; printf "UPDATE oncall SET on_call = false WHERE name = 'bob';\nCOMMIT;\n") | docker exec -i pg_ws psql -U postgres -tA > /tmp/bob.log 2>&1 ) &
[2] 49523
$ until docker exec pg_ws psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
$ wait; cat /tmp/alice.log /tmp/bob.log
[1]-  Done                       ( ( printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 4; printf "UPDATE oncall SET on_call = false WHERE name = 'alice';\nCOMMIT;\n" ) | docker exec -i pg_ws psql -U postgres -tA > /tmp/alice.log 2>&1 )
[2]+  Done                       ( ( printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 8; printf "UPDATE oncall SET on_call = false WHERE name = 'bob';\nCOMMIT;\n" ) | docker exec -i pg_ws psql -U postgres -tA > /tmp/bob.log 2>&1 )
BEGIN
2
UPDATE 1
COMMIT
BEGIN
2
UPDATE 1
COMMIT
```

Both logs show the count `2`, an `UPDATE 1`, and a clean `COMMIT`. Nobody was blocked, nobody was
aborted. And the result:

```console runnable
$ docker exec pg_ws psql -U postgres -tAc "SELECT count(*) FROM oncall WHERE on_call"
0
```

`0`. No doctor is on call. Each transaction verified the rule against a true snapshot and committed a
write that was fine in isolation, and the pair walked the database straight out of its invariant with
no complaint. This is write skew, and REPEATABLE READ -- snapshot isolation -- permits it by design.

## Flip to SERIALIZABLE

Serializability means the result must equal *some* serial order of the transactions -- Alice then Bob,
or Bob then Alice. In either serial order, the second doctor would read a count of 1 and be refused. So
a correct serializable database must not allow the outcome we just got. Postgres offers a SERIALIZABLE
level that does exactly this, using the technique the next module is about: it watches the read-write
dependencies at runtime, and when it spots the dangerous cycle that write skew forms, it aborts one of
the transactions. Reset and run the identical interleaving at SERIALIZABLE:

```console runnable
$ docker exec pg_ws psql -U postgres -c "UPDATE oncall SET on_call = true"
UPDATE 2
$ ( (printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 4; printf "UPDATE oncall SET on_call = false WHERE name = 'alice';\nCOMMIT;\n") | docker exec -i pg_ws psql -U postgres -tA > /tmp/salice.log 2>&1 ) &
[1] 49685
$ ( (printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 8; printf "UPDATE oncall SET on_call = false WHERE name = 'bob';\nCOMMIT;\n") | docker exec -i pg_ws psql -U postgres -tA > /tmp/sbob.log 2>&1 ) &
[2] 49726
$ until docker exec pg_ws psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
$ wait; cat /tmp/salice.log /tmp/sbob.log
[1]-  Done                       ( ( printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 4; printf "UPDATE oncall SET on_call = false WHERE name = 'alice';\nCOMMIT;\n" ) | docker exec -i pg_ws psql -U postgres -tA > /tmp/salice.log 2>&1 )
[2]+  Done                       ( ( printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 8; printf "UPDATE oncall SET on_call = false WHERE name = 'bob';\nCOMMIT;\n" ) | docker exec -i pg_ws psql -U postgres -tA > /tmp/sbob.log 2>&1 )
BEGIN
2
UPDATE 1
COMMIT
BEGIN
2
ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
HINT:  The transaction might succeed if retried.
ROLLBACK
```

Alice's transaction commits (it got in first); Bob's transaction gets

```
ERROR:  could not serialize access due to read/write dependencies among transactions
```

with SQLSTATE `40001` -- the same retry-me code you would get for a lost update, now raised for a
read-write dependency instead of a write-write one. The invariant survives:

```console runnable
$ docker exec pg_ws psql -U postgres -tAc "SELECT count(*) FROM oncall WHERE on_call"
1
```

`1` -- Bob is still on call, because his transaction was thrown out and never applied its update. The
cost is visible too: one transaction did useful work and was told to run again. That abort-and-retry is
the price of serializability under this scheme, and whether it is worth paying over the blocking
alternative is the subject of the two modules after this one.

```mermaid
flowchart LR
  T1["Alice: reads Bob's status,<br/>writes Alice's row"]
  T2["Bob: reads Alice's status,<br/>writes Bob's row"]
  T1 -->|"rw: Alice read what Bob wrote"| T2
  T2 -->|"rw: Bob read what Alice wrote"| T1
  T1 -.->|cycle = not serializable| T2
```

That two-way read-write dependency is the "dangerous structure". Under REPEATABLE READ nobody is
watching for it, so both commit. Under SERIALIZABLE the database tracks it and breaks the cycle by
aborting a participant. Note what did **not** change between the two runs: the SQL, the interleaving,
the snapshots each transaction read. The only difference is whether the database was willing to look at
the reads.

## Capture the invariant, both ways

The practice task reproduces the anomaly and its prevention and asserts the invariant on captured
evidence rather than on the live race. Under REPEATABLE READ the captured on-call count is 0 (invariant
broken); under SERIALIZABLE it is at least 1 (invariant held) and one transaction recorded a
serialization failure. The exact doctor who aborts can depend on commit timing, so the invariant you
assert is the count, not which name survived.

```task
id: ws-write-skew
title: "Write skew, and the level that refuses it"
goal: |
  The setup has started a Postgres container `pg_ws` with a table `oncall (name text primary key,
  on_call boolean)` holding `('alice', true)` and `('bob', true)`. The rule the hospital relies on is
  that at least one doctor is on call. It has truncated /tmp/evidence.jsonl.

  Show write skew breaking the rule under snapshot isolation, then show serializable refusing it.

  1. Run two REPEATABLE READ transactions concurrently. Each counts the doctors currently on call,
     pauses, then sets its own doctor (one 'alice', one 'bob') to on_call = false and commits. Stagger
     the pauses so the commits are ordered, and wait until BOTH are `idle in transaction` before any
     commit, so both read the count 2 before either writes. Afterward read the number of doctors still
     on call and capture `rr_oncall` with field `count=<that number>`.
  2. Reset both doctors to on_call = true. Run the identical interleaving at SERIALIZABLE. One
     transaction will fail with a serialization error. Afterward read the number still on call and
     capture `ser_oncall` with field `count=<that number>`. Also capture `ser_abort` with field
     `aborted=1` if either session's log contains "could not serialize", else `aborted=0`.

  The outcome of the live interleaving is transient, so capture the counts with `cap` and assert on the
  evidence. Assert the on-call counts (the invariant), not which doctor happened to survive.
folder: /home/learner/lab
hints:
  - "Background each doctor as `( (printf \"BEGIN ISOLATION LEVEL REPEATABLE READ;\\nSELECT count(*) FROM oncall WHERE on_call;\\n\"; sleep 4; printf \"UPDATE oncall SET on_call = false WHERE name = 'alice';\\nCOMMIT;\\n\") | docker exec -i pg_ws psql -U postgres -tA > /tmp/a.log 2>&1 ) &` with sleep 8 and name 'bob' for the other."
  - "Gate on both snapshots: `until docker exec pg_ws psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'\" | grep -qx 2; do sleep 0.1; done` then `wait`."
  - "For the serializable run, change REPEATABLE READ to SERIALIZABLE in both and reset with `docker exec pg_ws psql -U postgres -c \"UPDATE oncall SET on_call = true\"` first."
  - "Read the surviving count with `docker exec pg_ws psql -U postgres -tAc \"SELECT count(*) FROM oncall WHERE on_call\"`; detect the abort with `grep -q 'could not serialize' /tmp/sa.log /tmp/sb.log`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg_ws >/dev/null 2>&1
  docker run -d --name pg_ws -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg_ws pg_isready -U postgres -q
  docker exec pg_ws psql -U postgres -c "CREATE TABLE oncall (name text PRIMARY KEY, on_call boolean); INSERT INTO oncall VALUES ('alice', true), ('bob', true)" >/dev/null
checks:
  - name: "under REPEATABLE READ write skew broke the invariant (0 on call)"
    run: assert-evidence rr_oncall --where count=0 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "under SERIALIZABLE the invariant held (1 still on call)"
    run: assert-evidence ser_oncall --where count=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "SERIALIZABLE aborted one transaction with a serialization failure"
    run: assert-evidence ser_abort --where aborted=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the database ends with at least one doctor on call"
    run: docker exec pg_ws psql -U postgres -tAc "SELECT count(*) >= 1 FROM oncall WHERE on_call"
    expect: "t"
    within: 20
solution: |
  ( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 4; printf "UPDATE oncall SET on_call = false WHERE name = 'alice';\nCOMMIT;\n") | docker exec -i pg_ws psql -U postgres -tA > /tmp/a.log 2>&1 ) &
  ( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 8; printf "UPDATE oncall SET on_call = false WHERE name = 'bob';\nCOMMIT;\n") | docker exec -i pg_ws psql -U postgres -tA > /tmp/b.log 2>&1 ) &
  until docker exec pg_ws psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  RR=$(docker exec pg_ws psql -U postgres -tAc "SELECT count(*) FROM oncall WHERE on_call")
  cap rr_oncall count=$RR
  docker exec pg_ws psql -U postgres -c "UPDATE oncall SET on_call = true" >/dev/null
  ( (printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 4; printf "UPDATE oncall SET on_call = false WHERE name = 'alice';\nCOMMIT;\n") | docker exec -i pg_ws psql -U postgres -tA > /tmp/sa.log 2>&1 ) &
  ( (printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM oncall WHERE on_call;\n"; sleep 8; printf "UPDATE oncall SET on_call = false WHERE name = 'bob';\nCOMMIT;\n") | docker exec -i pg_ws psql -U postgres -tA > /tmp/sb.log 2>&1 ) &
  until docker exec pg_ws psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 2; do sleep 0.1; done
  wait
  SER=$(docker exec pg_ws psql -U postgres -tAc "SELECT count(*) FROM oncall WHERE on_call")
  cap ser_oncall count=$SER
  grep -q 'could not serialize' /tmp/sa.log /tmp/sb.log && cap ser_abort aborted=1 || cap ser_abort aborted=0
```

Tear the container down:

```console runnable
$ docker rm -f pg_ws
pg_ws
```

Snapshot isolation is a consistent snapshot, not a serial order, and the gap between them is write
skew: two transactions reading an overlapping set, deciding from valid snapshots, writing different
rows, and committing an invariant into ruin that neither broke alone. It slips through because the
conflict lives in the reads -- a read-write dependency snapshot isolation does not track -- not in the
writes, so the lost-update and write-write defences never fire. Serializable isolation closes the gap
by watching those read-write dependencies and aborting a transaction when they form the dangerous
cycle, at the cost of a retry. How it watches without locking everything, and when that optimism beats
the blocking alternative, is the next two modules.

```quiz
id: ws-definition
question: "Which sequence is write skew?"
options:
  - text: "Two transactions each read an overlapping set, each check a rule that holds in their snapshot, each write a different row, both commit, and the rule is now false"
    correct: true
  - text: "Two transactions read the same row, both compute a new value from it, both write it back, and one write is silently discarded"
    correct: false
  - text: "A transaction reads a value, another commits a change, and the first transaction's second read returns the changed value"
    correct: false
  - text: "A transaction reads data another transaction has written but not yet committed"
    correct: false
explain: "Write skew is the pattern where the writes land on different rows (so they do not collide) but each transaction's decision depended on a row the other then changed. Both snapshots were individually valid and both commit cleanly, yet an invariant spanning the rows is broken. The second option is a lost update (same row, overwritten). The third is read skew / a non-repeatable read. The fourth is a dirty read. Only the first has the read-an-overlapping-set, write-different-rows, break-a-joint-invariant shape."
```

```quiz
id: ws-why-si-misses
question: "Why does Postgres REPEATABLE READ (snapshot isolation) fail to prevent the on-call write skew?"
options:
  - text: "The two writes touch different rows, so there is no write-write conflict and no stale-row overwrite to detect; the conflict is in the reads (a read-write dependency), which snapshot isolation does not track"
    correct: true
  - text: "REPEATABLE READ permits dirty reads, so each transaction saw the other's uncommitted change and trusted it"
    correct: false
  - text: "The snapshots were taken too late, so each transaction read a count of 1 and wrongly proceeded"
    correct: false
  - text: "REPEATABLE READ does not take a snapshot at all; it reads live data per statement like READ COMMITTED"
    correct: false
explain: "Snapshot isolation's write defences watch writes: a write landing on a row changed after your snapshot (lost update) is aborted, and two writes to the same row are serialised. Write skew defeats both by having each transaction write a different row, so nothing collides. The actual conflict is that each transaction read a row the other then wrote -- an anti-dependency -- and snapshot isolation discards the information about what each transaction read, so it has no way to see the cycle. REPEATABLE READ does take one snapshot per transaction and forbids dirty reads; those facts are real but not the reason it misses write skew."
```

```quiz
id: ws-serializable
question: "Running the identical interleaving at SERIALIZABLE, what does Postgres do and what is the result?"
options:
  - text: "It tracks the read-write dependencies, detects the dangerous cycle the two transactions form, and aborts one with a serialization failure (SQLSTATE 40001); the surviving transaction keeps the invariant intact"
    correct: true
  - text: "It makes both transactions block until the other commits, then lets both through, so the result is the same as REPEATABLE READ"
    correct: false
  - text: "It silently merges the two writes so that exactly one doctor stays on call, with no error"
    correct: false
  - text: "It rejects the SERIALIZABLE level because write skew cannot be detected without locking every row"
    correct: false
explain: "Postgres SERIALIZABLE uses serializable snapshot isolation: it runs transactions optimistically on snapshots but monitors the read-write dependencies between them, and when those form the cycle that makes a schedule non-serializable it aborts a participant with 'could not serialize access due to read/write dependencies', SQLSTATE 40001. The application retries, and because any serial order of the two would have refused the second doctor, the invariant holds. It is not blocking (that is two-phase locking, a different module) and it does not merge or silently fix writes."
```

```quiz
id: ws-vs-lost-update
question: "How is write skew different from a lost update, and why does that difference matter for detection?"
options:
  - text: "A lost update overwrites the same row so one change disappears, and snapshot isolation catches it; write skew writes different rows so nothing is overwritten and nothing collides, which is why snapshot isolation cannot catch it"
    correct: true
  - text: "They are the same anomaly under two names, and both are caught by REPEATABLE READ"
    correct: false
  - text: "A lost update breaks an invariant across two rows while write skew corrupts a single row"
    correct: false
  - text: "Write skew only happens at READ COMMITTED, while lost updates only happen at SERIALIZABLE"
    correct: false
explain: "In a lost update both transactions target the same row, so the later write destroys the earlier one's change -- and because the write lands on a row that changed after the snapshot, Postgres REPEATABLE READ aborts it. Write skew's writes are to different rows, so there is no overwrite and no write-write conflict; both commit, and the damage is in the relationship between the rows. That is exactly why detection differs: the lost-update defence keys on a write hitting a changed row, which never happens in write skew. Catching write skew needs the read-write dependency, which only serializable isolation tracks."
```

```mistakes
- mistake: "Treating REPEATABLE READ or snapshot isolation as 'safe enough' for an invariant that spans more than one row"
  fix: "Snapshot isolation stops read skew and lost updates but not write skew. If correctness depends on a rule across several rows (at least one on call, total balance non-negative, no double-booking), concurrent transactions can each verify the rule and together break it. Use SERIALIZABLE, or enforce the invariant with a constraint or a lock the database can see."
- mistake: "Adding SELECT ... FOR UPDATE on the rows you write, expecting it to stop write skew"
  fix: "Locking the rows you write does not help when the two transactions write different rows -- there is nothing in common to lock. Only locking the rows you read (the overlapping set each decision depends on), or materialising the conflict onto a shared row, or SERIALIZABLE, addresses it. For an invariant about rows that do not exist yet (a phantom), even locking read rows is not enough."
- mistake: "Assuming a clean commit with no error means the transaction was safe under concurrency"
  fix: "Write skew commits with no error, no lock wait and nothing overwritten. The absence of a complaint is not evidence of serializability at snapshot isolation. If two transactions could each read a set, decide, and write disjoint rows, assume write skew is possible until you have ruled it out or moved to SERIALIZABLE."
- mistake: "Running at SERIALIZABLE without a retry loop for 40001"
  fix: "SERIALIZABLE prevents write skew by aborting a transaction when it detects the dangerous read-write cycle, raising SQLSTATE 40001. That transaction did real work and must be re-run from the start. Code at this level needs a bounded retry loop around the whole transaction; without it, the serialization failure surfaces to the user as an error."
```
