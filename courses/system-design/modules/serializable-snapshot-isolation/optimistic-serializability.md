---
id: optimistic-serializability
title: "Optimistic serializability"
summary: "Two-phase locking buys serializability by making transactions wait for each other; serializable snapshot isolation buys the same guarantee by letting them all run at full speed and aborting one at the end if, and only if, the schedule they produced was not serializable. This lesson runs the canonical write-skew anomaly three ways on Postgres: under snapshot isolation where both transactions commit a broken result, and under SERIALIZABLE where SSI lets both run without blocking and then cancels one with a 40001 at its commit. You will see that nothing waited, which is the whole point, and that the price of never waiting is a transaction that must be retried."
minutes: 34
objectives:
  - "Explain why SSI is optimistic: it runs transactions on a snapshot and checks serializability at commit instead of blocking reads and writes"
  - "Reproduce write skew under snapshot isolation where both transactions commit and break an invariant"
  - "Run the same workload under SERIALIZABLE and watch SSI abort one transaction with a 40001 serialization failure"
  - "Show that neither transaction blocked the other, so the cost is a retry rather than a wait"
  - "Wrap a serializable transaction in the retry loop that the abort requires"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Serializable Snapshot Isolation)"
    url: https://dataintensive.net/
  - title: "PostgreSQL Transaction Isolation -- Serializable"
    url: https://www.postgresql.org/docs/18/transaction-iso.html
  - title: "PostgreSQL wiki -- Serializable Snapshot Isolation (SSI)"
    url: https://wiki.postgresql.org/wiki/SSI
resources:
  - title: "Serializable Snapshot Isolation in PostgreSQL (Ports, Grittner, VLDB 2012)"
    url: https://www.vldb.org/pvldb/vol5/p1850_danrkports_vldb2012.pdf
    kind: reference
    note: "The design paper for Postgres's implementation; read it for the predicate-locking and pivot-detection details that the next lesson opens up."
---

The two-phase locking lesson ended on a cost: serializability, paid for with blocking. A reader holds
a shared lock that stops a writer; a writer holds an exclusive lock that stops everyone; a range of
rows that does not exist yet is held by a predicate lock so no phantom can slip in. The guarantee is
exact and the price is that transactions spend their lives waiting in each other's queues, and under
contention they deadlock and one of them dies anyway.

Serializable snapshot isolation is the other way to reach the same guarantee, and it inverts the
trade. It is **optimistic**: it assumes conflicts are rare, lets every transaction run at full speed
on its own snapshot without taking a single read lock, and only at the end asks the question *was the
schedule we just produced equivalent to running these transactions one after another?* If yes, both
commit. If no, it cancels one. Nobody ever waited for anybody; the cost moved from a wait at the start
to an abort at the end.

That is the sentence to carry through the whole module. Pessimistic concurrency control prevents a bad
schedule from ever forming, by blocking. Optimistic concurrency control lets the bad schedule form and
then refuses to commit it, by aborting. Snapshot isolation plus a conflict check at commit is exactly
what "serializable snapshot isolation" names, and it is what Postgres does when you ask for
`SERIALIZABLE`.

```mermaid
flowchart TB
  subgraph TwoPL["Two-phase locking (pessimistic)"]
    direction TB
    L1[Take locks as you read and write] --> L2[Conflicting transaction blocks and waits]
    L2 --> L3[Commit: schedule was never allowed to go wrong]
  end
  subgraph SSI["Serializable snapshot isolation (optimistic)"]
    direction TB
    S1[Read and write on a snapshot, no read locks] --> S2[Everyone runs at full speed, no waiting]
    S2 --> S3{At commit: was the schedule serializable?}
    S3 -->|yes| S4[Commit]
    S3 -->|no| S5[Abort one with 40001, it retries]
  end
```

## The anomaly snapshot isolation lets through

Snapshot isolation is strong. It gives every transaction a frozen, consistent view of the database as
of the instant it began, it never shows a dirty or non-repeatable read, and it stops the lost update
in the common case. The snapshot-isolation module showed the one thing it does not stop: **write
skew**. Two transactions read an overlapping set of rows, each makes a decision based on what it read,
and each writes a *different* row. Neither write conflicts with the other -- they touch different rows
-- so snapshot isolation sees no reason to complain, and both commit. The trouble is that each
decision was correct only against a database that the other transaction was busy invalidating.

The textbook case is on-call doctors. The rule is that at least one doctor must be on call at all
times. Two doctors, Alice and Bob, are both on call. Each independently decides to go off call, and
each first checks the rule: *are at least two of us on call right now?* Both read two, both conclude it
is safe to drop out, both update their own row. The result is zero doctors on call, an outcome neither
transaction would ever have produced running alone.

Bring up a Postgres container and build it. The course runs databases in containers, so there is no
`psql` on the bare sandbox; it lives inside the container.

```console runnable
$ docker rm -f pg >/dev/null 2>&1; docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
02c6942bbbbd7330e9a2df47e3dfb4ae42da5be8098441a1cc1fc52aaf915a15
$ wait-for "docker exec pg pg_isready -q" --timeout 60
```

```console runnable
$ docker exec -i pg psql -U postgres -q <<'SQL'
CREATE TABLE doctors (name text PRIMARY KEY, on_call boolean NOT NULL);
INSERT INTO doctors VALUES ('alice', true), ('bob', true);
SQL
$ docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call"
2
```

Now run the two transactions so their reads both land before either write. The technique is the one
from the deadlock lesson: feed each session its statements over time with a `printf` and a `sleep` in
the middle, run both in the background, and `wait`. The default isolation here is read committed, so
`BEGIN ISOLATION LEVEL REPEATABLE READ` asks for snapshot isolation, which is what Postgres's
repeatable read actually is.

```console runnable
$ docker exec pg psql -U postgres -q -c "UPDATE doctors SET on_call = true"
$ ( \
    { printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\n"; \
      printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; \
      printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\n"; \
      printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 ) &
[1] 75557
$ ( \
    { sleep 0.5; printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\n"; \
      printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; \
      printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\n"; \
      printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 ) &
[2] 75598
$ wait
[1]-  Done                       ( { printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\n"; printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\n"; printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 )
[2]+  Done                       ( { sleep 0.5; printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\n"; printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\n"; printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 )
$ echo "doctors on call now:"; docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call"
doctors on call now:
0
```

Both transactions read two doctors on call, both decided it was safe, both committed, and the count is
now zero. The invariant that there is always a doctor on call has been violated, and no error was
raised, because under snapshot isolation nothing illegal happened: two transactions wrote two
different rows and neither saw a stale version of what it touched. The anomaly lives entirely in what
each one *read* and acted on, and snapshot isolation does not track reads.

## The same workload under SERIALIZABLE

Change one phrase -- `REPEATABLE READ` becomes `SERIALIZABLE` -- and the story changes completely.
Reset the rows and run the identical interleaving.

```console runnable
$ docker exec pg psql -U postgres -q -c "UPDATE doctors SET on_call = true"
$ ( \
    { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; \
      printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; \
      printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\n"; \
      printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 ) &
[1] 75720
$ ( \
    { sleep 0.5; printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; \
      printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; \
      printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\n"; \
      printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 ) &
[2] 75757
$ wait
[1]-  Done                       ( { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\n"; printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 )
[2]+  Done                       ( { sleep 0.5; printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\n"; printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 )
$ echo "--- session A ---"; cat a.out; echo "--- session B ---"; cat b.out
--- session A ---
 count
-------
     2
(1 row)

--- session B ---
 count
-------
     2
(1 row)

ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
HINT:  The transaction might succeed if retried.
$ echo "doctors on call now:"; docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call"
doctors on call now:
1
```

One of the two sessions prints an error on its commit:

```
ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during commit attempt.
HINT:  The transaction might succeed if retried.
```

Its whole transaction was rolled back, its update is gone, and the count stays at one. That is SSI
doing its job: it watched both transactions read the set of on-call doctors and then write into that
same set, recognised that committing both would produce a result no serial order could, and cancelled
the one it had marked as the pivot. The guarantee is the same one two-phase locking gives. The
mechanism could not be more different.

## Nothing waited: the cost is a retry, not a wait

This is the property that separates SSI from locking, and it is easy to miss because the write-skew
demo makes both styles look similar from the outside -- one transaction does not get its way. Watch
the *timing*. Under two-phase locking the second transaction's conflicting statement would have
**blocked** the instant it ran, sitting idle until the first transaction committed or rolled back.
Under SSI nothing blocked: both sessions ran their select, both ran their update, both reached their
commit, all without ever pausing on each other. The abort happened at the very end, after all the work
was done.

```mermaid
sequenceDiagram
  participant A as Txn A (SERIALIZABLE)
  participant DB as Postgres (SSI)
  participant B as Txn B (SERIALIZABLE)
  A->>DB: BEGIN; SELECT count(on_call) -> 2
  B->>DB: BEGIN; SELECT count(on_call) -> 2
  A->>DB: UPDATE alice off call (no block)
  B->>DB: UPDATE bob off call (no block)
  A->>DB: COMMIT
  DB-->>A: ok
  B->>DB: COMMIT
  DB-->>B: ERROR 40001 (pivot cancelled)
  Note over A,B: no statement ever waited; the loser aborts at the end
```

That difference is the entire design bet. Blocking spends time; aborting spends work. When conflicts
are rare the work is almost never wasted, so SSI runs at snapshot-isolation speed -- no read locks, no
queues -- and pays essentially nothing for its correctness. When conflicts are common the wasted work
piles up as repeated aborts, and the bet starts to look worse. The final lesson of this module
measures exactly that crossover.

Because any serializable transaction can be aborted this way at commit, through no fault of the code
that wrote it, **every serializable transaction must be wrapped in a retry loop**. The 40001 is not a
bug and not a deadlock in your logic; it is the server saying *you lost a race, run the whole thing
again.* The hint line says as much. Retrying is the correct and expected response, and a serializable
application that does not retry is simply broken under load.

```console runnable
$ docker exec pg psql -U postgres -q -c "UPDATE doctors SET on_call = true"
$ cat > retry.sh <<'SH'
#!/bin/sh
# Try to take 'bob' off call under SERIALIZABLE, retrying on 40001.
for attempt in 1 2 3 4 5; do
  out=$(docker exec -i pg psql -U postgres -v ON_ERROR_STOP=1 -q 2>&1 <<'SQL'
BEGIN ISOLATION LEVEL SERIALIZABLE;
SELECT count(*) FROM doctors WHERE on_call;
UPDATE doctors SET on_call = false WHERE name = 'bob';
COMMIT;
SQL
)
  if [ $? -eq 0 ]; then echo "committed on attempt $attempt"; exit 0; fi
  case "$out" in
    *"could not serialize"*) echo "attempt $attempt: serialization failure, retrying"; continue ;;
    *) echo "non-retryable error:"; echo "$out"; exit 1 ;;
  esac
done
echo "gave up after retries"; exit 1
SH
$ sh retry.sh
committed on attempt 1
```

Run on its own with no competitor, that transaction commits on the first attempt; the loop exists for
the day a competitor is there. The shape -- begin, do the work, commit, and on 40001 start over from
begin -- is the one every serializable workload wears, and it is the reason the serialization failure
code 40001 is worth building an application-wide retry around rather than handling at each call site.

## Why reads are the thing SSI watches

Snapshot isolation already tracks writes: two transactions that write the same row collide, and the
later one gets a "could not serialize access due to concurrent update". What snapshot isolation throws
away, and what SSI keeps, is the record of what each transaction **read**. Write skew is invisible to
snapshot isolation precisely because the damage runs through reads -- each transaction read a row the
other was about to change and made a decision on the strength of that now-doomed read. SSI's one new
idea is to remember those reads, as predicate locks that take no exclusive access and block nobody,
and use them at commit time to find the read-write dependency that snapshot isolation is blind to.

How it finds the specific dangerous pattern, why it sometimes aborts a transaction that would actually
have been fine, and how to read those predicate locks in `pg_locks` is the next lesson. For now, hold
onto the two facts this one established: SSI reaches serializability without ever blocking a read or a
write, and the bill for that arrives as an abort at commit that your code must be ready to retry.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: ssi-optimistic
question: "What makes serializable snapshot isolation optimistic rather than pessimistic?"
options:
  - text: "It lets transactions run on a snapshot without taking read locks and checks serializability at commit, aborting a transaction only if the schedule turned out non-serializable"
    correct: true
  - text: "It takes read and write locks like two-phase locking but releases them earlier"
    correct: false
  - text: "It assumes every transaction will conflict and serializes them into a single queue"
    correct: false
  - text: "It never aborts a transaction; it blocks the conflicting one until the first commits"
    correct: false
explain: "Pessimistic control prevents a bad schedule from forming by blocking, and pays with waiting and deadlocks. Optimistic control lets the schedule form, assuming conflicts are rare, and refuses to commit it if it turned out non-serializable, paying with an abort instead. SSI runs on top of snapshot isolation with no read locks, so nothing waits; the price is a 40001 at commit that must be retried."
```

```quiz
id: ssi-writeskew-si
question: "Two transactions under REPEATABLE READ each read 'two doctors on call', then each sets a different doctor off call and commits. Why does snapshot isolation allow this?"
options:
  - text: "The two writes touch different rows, so there is no write-write conflict, and snapshot isolation does not track what either transaction read"
    correct: true
  - text: "Snapshot isolation is not a real isolation level, so it enforces nothing"
    correct: false
  - text: "Postgres downgraded the transactions to read committed automatically"
    correct: false
  - text: "The first commit blocked the second until it was safe"
    correct: false
explain: "This is write skew. Snapshot isolation stops dirty reads, non-repeatable reads and the common lost update, but the damage here runs entirely through reads: each transaction read a row the other was about to invalidate and decided on the strength of it. Because the two writes hit different rows there is no write-write conflict, and snapshot isolation keeps no record of reads, so it sees nothing wrong and commits both. The correct answer is the first option -- different rows plus untracked reads."
```

```quiz
id: ssi-40001
question: "Under SERIALIZABLE, one of the two write-skew transactions commits and the other gets ERROR: could not serialize access due to read/write dependencies among transactions. What should the application do?"
options:
  - text: "Retry the whole aborted transaction from BEGIN; the 40001 means it lost a race, not that its logic is wrong"
    correct: true
  - text: "Log the error and move on, since one transaction did commit"
    correct: false
  - text: "Lower the isolation level to READ COMMITTED and run it again"
    correct: false
  - text: "Reconnect, because a 40001 means the connection is broken"
    correct: false
explain: "A serialization failure is the server asking you to run the transaction again: the work was fine but the concurrent schedule was not serializable, so one transaction was cancelled to preserve the guarantee. The hint line says the transaction might succeed if retried, and it usually does because the competitor is gone. Every serializable transaction needs a retry loop around it; lowering the isolation level would silently reintroduce the write skew you asked SERIALIZABLE to prevent."
```

```quiz
id: ssi-no-block
question: "In the SERIALIZABLE run, when does the losing transaction find out it has been aborted?"
options:
  - text: "At its COMMIT, after both transactions already ran every statement without blocking"
    correct: true
  - text: "The moment it runs its UPDATE, which blocks until the other transaction finishes"
    correct: false
  - text: "At BEGIN, because SSI pre-declares the conflict"
    correct: false
  - text: "Never; the transaction hangs until a timeout fires"
    correct: false
explain: "The point of optimistic control is that nothing waits. Both transactions ran their SELECT and their UPDATE at full speed with no lock contention, and the conflict was only detected and acted on at commit time. Under two-phase locking the second UPDATE would have blocked immediately; under SSI the cost is deferred to the end and paid as an abort, which is why the abort-and-retry loop, not a lock queue, is the shape of a serializable workload."
```

## Practice

```task
id: xssi-write-skew-both-ways
title: "Write skew, allowed then forbidden"
goal: |
  The setup has brought up a Postgres container named `pg` and built a `doctors(name, on_call)` table
  with `alice` and `bob` both on call. Work in `/home/learner/lab/ssi/optimistic`.

  Reproduce write skew under snapshot isolation, then show SERIALIZABLE forbids it, by capturing
  evidence of each run rather than racing the live interleaving in a check.

  1. Reset both doctors to on call. Run two transactions under `REPEATABLE READ` that each read the
     count of on-call doctors, then set a different doctor off call, interleaved so both reads happen
     before either write. After they finish, read the count of on-call doctors and capture it as the
     event `si` with field `oncall=<n>`.
  2. Reset both doctors to on call. Run the identical interleaving under `SERIALIZABLE`. One session
     will fail at commit. Capture the event `ser` with field `oncall=<n>` for the final count, and the
     event `abort` with field `got=1` if either session's output contained `could not serialize`
     (`got=0` otherwise).

  Capture with `cap <event> k=v`; it appends one JSON line to /tmp/evidence.jsonl.
folder: /home/learner/lab/ssi/optimistic
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/ssi/optimistic
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q" --timeout 60
  docker exec -i pg psql -U postgres -q <<'SQL'
  CREATE TABLE doctors (name text PRIMARY KEY, on_call boolean NOT NULL);
  INSERT INTO doctors VALUES ('alice', true), ('bob', true);
  SQL
hints:
  - "Feed each session its statements over time: { printf 'BEGIN ...'; printf 'SELECT ...'; sleep 2; printf 'UPDATE ...'; printf 'COMMIT;'; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 & -- run both and then wait."
  - "Start session B with a short sleep (sleep 0.5) so both SELECTs land before either UPDATE."
  - "After the SERIALIZABLE run, grep the two .out files for 'could not serialize' to set got=1 or got=0, then cap abort got=<n>."
checks:
  - name: "Snapshot isolation allowed write skew: zero doctors on call"
    run: assert-evidence si --where oncall=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "SERIALIZABLE preserved the invariant: one doctor still on call"
    run: assert-evidence ser --where oncall=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "SERIALIZABLE aborted one transaction with a serialization failure"
    run: assert-evidence abort --where got=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/ssi/optimistic
  # 1. snapshot isolation (repeatable read) -- write skew is allowed
  docker exec pg psql -U postgres -q -c "UPDATE doctors SET on_call = true"
  ( { printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\nCOMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 ) &
  ( { sleep 0.5; printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\nCOMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 ) &
  wait
  cap si oncall=$(docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call")
  # 2. serializable -- the same interleaving is forbidden
  docker exec pg psql -U postgres -q -c "UPDATE doctors SET on_call = true"
  ( { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\nCOMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 ) &
  ( { sleep 0.5; printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\nCOMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 ) &
  wait
  cap ser oncall=$(docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call")
  if grep -q "could not serialize" a.out b.out; then cap abort got=1; else cap abort got=0; fi
```
