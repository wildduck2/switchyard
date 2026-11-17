---
id: write-skew-prevented
title: "Write skew, prevented"
summary: "Write skew is the anomaly that survives snapshot isolation, so it catches teams who moved up to REPEATABLE READ and thought they were safe. Two transactions each read an overlapping set of rows, each check an invariant that currently holds, and each write a different row -- so no write conflicts with the other, no lock blocks, and together they break the invariant neither would have broken alone. This lesson reproduces the on-call doctors version on Postgres under REPEATABLE READ, shows why SELECT FOR UPDATE on the rows you read does not save you, and prevents it with SERIALIZABLE, which detects the dangerous read-write dependency and aborts one transaction. You capture the broken invariant and then the abort."
minutes: 32
objectives:
  - "Define write skew as two transactions reading an overlapping set and writing disjoint rows, breaking an invariant neither broke alone"
  - "Reproduce write skew on Postgres under REPEATABLE READ and capture the broken invariant"
  - "Explain why snapshot isolation allows write skew and why locking the rows you wrote does not prevent it"
  - "Prevent write skew with SERIALIZABLE isolation and read the serialization failure it raises"
  - "Describe the cost SERIALIZABLE pays -- an abort that must be retried -- and when it is worth paying"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation (Serializable)"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "Serializable Snapshot Isolation in PostgreSQL (Ports & Grittner, VLDB 2012)"
    url: https://www.vldb.org/pvldb/vol5/p1850_danrkports_vldb2012.pdf
    kind: reference
    note: "How Postgres detects the read-write dependency that makes write skew and aborts one transaction."
  - title: "Jepsen: consistency models"
    url: https://jepsen.io/consistency
    kind: reference
---

Write skew is the anomaly that catches careful people, because it is the one that gets through snapshot
isolation. A team hits lost updates at READ COMMITTED, moves up to REPEATABLE READ -- which on Postgres
is true snapshot isolation -- watches the lost updates disappear, and reasonably concludes they are now
safe. They are not, because snapshot isolation prevents a transaction from overwriting a row another
changed, and write skew never overwrites anything. The two transactions write *different* rows. Nothing
conflicts, nothing blocks, both commit, and an invariant that spanned the rows they read is broken.

The textbook example is on-call doctors, and it is worth keeping because it makes the shape obvious. A
hospital rule says **at least one doctor must be on call at all times**. Two doctors, Alice and Bob, are
both on call. Both feel unwell and both decide to take themselves off, at the same moment, in two
transactions. Each transaction does the same prudent thing: it counts how many doctors are currently on
call, sees that the count is 2, concludes "there will still be one on call after I leave", and sets its
own `on_call` to false. Alice's transaction updates Alice's row; Bob's updates Bob's row. Different rows,
no conflict. Both commit. Now zero doctors are on call, and the invariant each transaction carefully
checked is violated -- because each checked against a snapshot where the other was still on call.

```mermaid
sequenceDiagram
  participant A as Alice's txn
  participant DB as on_call table
  participant B as Bob's txn
  Note over DB: alice = on, bob = on (2 on call)
  A->>DB: count on call -> 2 (ok to leave)
  B->>DB: count on call -> 2 (ok to leave)
  A->>DB: set alice = off (own row)
  B->>DB: set bob = off (own row)
  Note over DB: both commit, no conflict<br/>0 on call -- invariant broken
```

The definition behind the story: **write skew** is when two transactions read an overlapping set of
rows, make a decision based on what they read, and then each update *different* rows, such that the
combined result violates an invariant that held in each transaction's own view. A lost update is the
special case where the two writes hit the *same* row; write skew is the general case where they hit
different rows, which is exactly why it is harder -- there is no write-write conflict for the database to
catch.

## Reproduce it under snapshot isolation

Stand up Postgres, build the on-call table with both doctors on, and write the harness:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
59e0fd6e3adeab1f0a0c912c7d8d9b29a82c6231538de2318843114ad2c3344e
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg psql -q -c "CREATE TABLE on_call (name text PRIMARY KEY, on_call boolean NOT NULL)"
$ docker exec -u postgres pg psql -q -c "INSERT INTO on_call VALUES ('alice', true), ('bob', true)"
```

```console runnable
$ cat > /tmp/harness.sh <<'HS'
CID=${CID:-pg}
set +m  # quiet job control: no async [N] pid / Done lines to race the capture
hstart() {
  rm -f /tmp/a.in /tmp/b.in /tmp/a.out /tmp/b.out
  mkfifo /tmp/a.in /tmp/b.in
  : > /tmp/a.out; : > /tmp/b.out
  docker exec -i -e PGAPPNAME=sessA -u postgres "$CID" psql -X -q -At -v ON_ERROR_STOP=0 -d postgres >/tmp/a.out 2>&1 </tmp/a.in &
  docker exec -i -e PGAPPNAME=sessB -u postgres "$CID" psql -X -q -At -v ON_ERROR_STOP=0 -d postgres >/tmp/b.out 2>&1 </tmp/b.in &
  exec 3>/tmp/a.in
  exec 4>/tmp/b.in
  wait-for "docker exec -u postgres $CID psql -tAc \"select count(*) from pg_stat_activity where application_name in ('sessA','sessB')\" | grep -qx 2" --timeout 20
}
a() { printf '%s\n\\echo A_%s\n' "$2" "$1" >&3; wait-for "grep -qx A_$1 /tmp/a.out" --timeout 20; }
b() { printf '%s\n\\echo B_%s\n' "$2" "$1" >&4; wait-for "grep -qx B_$1 /tmp/b.out" --timeout 20; }
a_block() { printf '%s\n' "$1" >&3; waitlock sessA; }
b_block() { printf '%s\n' "$1" >&4; waitlock sessB; }
waitlock() { wait-for "docker exec -u postgres $CID psql -tAc \"select count(*) from pg_stat_activity where application_name='$1' and wait_event_type='Lock'\" | grep -qx 1" --timeout 20; }
a_sync() { printf '\\echo A_%s\n' "$1" >&3; wait-for "grep -qx A_$1 /tmp/a.out" --timeout 20; }
b_sync() { printf '\\echo B_%s\n' "$1" >&4; wait-for "grep -qx B_$1 /tmp/b.out" --timeout 20; }
hstop() {
  exec 3>&- || true
  exec 4>&- || true
  docker exec -u postgres "$CID" psql -q -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name in ('sessA','sessB')" >/dev/null 2>&1 || true
  rm -f /tmp/a.in /tmp/b.in
}
HS
$ source /tmp/harness.sh
```

Now run both doctors leaving at once under REPEATABLE READ. Each counts the on-call doctors (both see
2), each takes its own row off call, and both commit. Watch that nothing blocks -- the writes are to
different rows:

```console runnable
$ hstart
[1] 6045
[2] 6046
$ a t1 "BEGIN ISOLATION LEVEL REPEATABLE READ;"
$ b t1 "BEGIN ISOLATION LEVEL REPEATABLE READ;"
$ a t2 "SELECT 'A='||count(*) FROM on_call WHERE on_call;"
$ b t2 "SELECT 'B='||count(*) FROM on_call WHERE on_call;"
$ a t3 "UPDATE on_call SET on_call = false WHERE name = 'alice';"
$ b t3 "UPDATE on_call SET on_call = false WHERE name = 'bob';"
$ a t4 "COMMIT;"
$ b t4 "COMMIT;"
```

Both transactions saw 2 on call, both committed, neither blocked, neither errored. Count the on-call
doctors now and capture the broken invariant:

```console runnable
$ oncall=$(docker exec -u postgres pg psql -tAc "SELECT count(*) FROM on_call WHERE on_call")
$ [ "$oncall" -lt 1 ] && cap skew oncall="$oncall" violated=true || cap skew oncall="$oncall" violated=false
$ assert-evidence skew --where violated=true >/dev/null && echo CONFIRMED
CONFIRMED
$ hstop
```

Zero doctors on call. Each transaction preserved the invariant in its own snapshot -- each saw a world
where the other doctor was still on -- and the two correct decisions combined into a wrong result.
Snapshot isolation did exactly what it promises: it gave each transaction a stable snapshot and let two
non-conflicting writes through. It never promised serializability, and this is the gap.

## Why FOR UPDATE does not save you here

A natural reaction is to reach for the tool from the lost-update lesson: lock the rows you read with
`SELECT ... FOR UPDATE`. It does not work for write skew, and understanding why is the point. In the
lost-update case both transactions read and wrote *the same* row, so locking that row on read forced
them into a queue. In write skew the transactions write different rows, and the rows that would need
locking are the ones they *read to make the decision* -- but `FOR UPDATE` locks the rows the query
returned, and the problem is not the rows that exist, it is the rows each transaction is about to change
plus the relationship between them. Even if both transactions lock both doctor rows on read, they would
serialise -- but the real write-skew cases are worse: often the decision is about rows that do not exist
yet (a phantom), and you cannot lock a row that is not there. The honest fix is not a better lock on the
rows you can see; it is to ask the database to guarantee serializability.

## Prevent it with SERIALIZABLE

Postgres's `SERIALIZABLE` level uses serializable snapshot isolation: it runs transactions optimistically
on their snapshots, like REPEATABLE READ, but it also tracks the **read-write dependencies** between
concurrent transactions and detects when they form the dangerous structure that only a non-serializable
schedule could produce. When it finds one, it aborts a transaction with a serialization failure -- the
same `40001` class as before, with a message about read/write dependencies. Reset the doctors and run
the identical interleave at SERIALIZABLE:

```console runnable
$ docker exec -u postgres pg psql -q -c "UPDATE on_call SET on_call = true"
$ hstart
[1] 6405
[2] 6406
$ a t1 "BEGIN ISOLATION LEVEL SERIALIZABLE;"
$ b t1 "BEGIN ISOLATION LEVEL SERIALIZABLE;"
$ a t2 "SELECT 'A='||count(*) FROM on_call WHERE on_call;"
$ b t2 "SELECT 'B='||count(*) FROM on_call WHERE on_call;"
$ a t3 "UPDATE on_call SET on_call = false WHERE name = 'alice';"
$ b t3 "UPDATE on_call SET on_call = false WHERE name = 'bob';"
$ a t4 "COMMIT;"
$ b t4 "COMMIT;"
```

A committed cleanly. B, committing second into a schedule that is no longer serializable, was aborted.
Its output log carries the error. Capture that the abort fired and that the invariant survived -- one
doctor is still on call -- then show the abort cost: B's whole transaction did its work for nothing and
must be retried:

```console runnable
$ grep -q "could not serialize access" /tmp/b.out && cap ser abort=true || cap ser abort=false
$ oncall=$(docker exec -u postgres pg psql -tAc "SELECT count(*) FROM on_call WHERE on_call")
$ [ "$oncall" -ge 1 ] && cap ser oncall="$oncall" held=true || cap ser oncall="$oncall" held=false
$ assert-evidence ser --where abort=true >/dev/null && assert-evidence ser --where held=true >/dev/null && echo CONFIRMED
CONFIRMED
$ hstop
```

The message is `ERROR: could not serialize access due to read/write dependencies among transactions`.
That phrase -- read/write dependencies -- is the difference from the lost-update abort, which spoke of a
concurrent *update*. Here neither transaction updated the other's row; the conflict is that A *read* a
set that B *wrote* into and B *read* a set that A *wrote* into, a cycle of read-write dependencies that
no serial order could produce. SERIALIZABLE saw the cycle forming and broke it by aborting B.

## What it costs, and when to pay

The cost is the abort. B ran its query, made its decision, did its update, and reached commit before
being told to throw it all away and start over. Under low contention that almost never happens, and
SERIALIZABLE is nearly free. Under high contention on an overlapping read set it happens often, and every
abort is wasted work plus a retry, so throughput falls and latency gets a long tail of
transactions-that-ran-twice. This is the optimistic bargain the serializable-snapshot lesson described,
now measured on your own invariant: you pay nothing to acquire locks up front and you pay in retries when
you guess wrong about concurrency.

So the rule for write skew is blunt, because the cheaper tools genuinely do not apply: if an invariant
spans rows that different transactions might write, and correctness of that invariant matters, you need
SERIALIZABLE and a retry loop. READ COMMITTED and REPEATABLE READ both let the skew through, and
row-level locking on the visible rows does not reliably stop it, especially when the invariant is about
rows that do not exist yet. The next lesson turns all of this -- which anomaly each level forbids and what
each costs -- into a single decision procedure.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: ws-definition
question: "What distinguishes write skew from a lost update?"
options:
  - text: "In a lost update both transactions write the same row; in write skew they read an overlapping set but write different rows, so there is no write-write conflict for the database to catch"
    correct: true
  - text: "Write skew happens only at READ COMMITTED, while lost updates happen only at REPEATABLE READ"
    correct: false
  - text: "Write skew involves a crash during commit, while a lost update does not"
    correct: false
  - text: "They are the same anomaly under two different names"
    correct: false
explain: "A lost update is the special case where two read-modify-writes hit the same row, so the later write overwrites the earlier one and the database can catch it as a write-write conflict. Write skew is the general case: the transactions read an overlapping set to make a decision but then write disjoint rows, so nothing conflicts and nothing blocks. That absence of a conflict is exactly why write skew is harder and why it survives snapshot isolation, which prevents the same-row overwrite but has no reason to stop two writes to different rows."
```

```quiz
id: ws-why-si-allows
question: "Why does REPEATABLE READ (snapshot isolation on Postgres) allow the on-call write skew?"
options:
  - text: "Snapshot isolation gives each transaction a stable snapshot and prevents overwriting a row another changed, but the two transactions wrote different rows, so there was no conflict to detect -- each saw the other doctor still on call in its snapshot"
    correct: true
  - text: "REPEATABLE READ does not take a snapshot, so both transactions read uncommitted data"
    correct: false
  - text: "The invariant was never expressed as a CHECK constraint, so snapshot isolation ignored it"
    correct: false
  - text: "Snapshot isolation only applies to reads, not to writes, so writes always race"
    correct: false
explain: "Snapshot isolation makes two promises: each transaction reads from a frozen snapshot, and no transaction may overwrite a row another transaction changed and committed since that snapshot (which is how it stops lost updates). Write skew violates neither. Each transaction read a snapshot in which the other doctor was still on call, so each correctly concluded it could leave, and each wrote a different row, so there was no overwrite to detect. The combined schedule is not serializable, but snapshot isolation never promised serializability -- that is precisely the guarantee SERIALIZABLE adds."
```

```quiz
id: ws-for-update
question: "Why doesn't SELECT ... FOR UPDATE on the rows each transaction reads reliably prevent write skew, the way it prevented the lost update?"
options:
  - text: "The lost update was a conflict on one shared row that FOR UPDATE could serialise; write skew's conflict is a relationship across the read set, and often the deciding rows don't exist yet (a phantom), so there is nothing to lock"
    correct: true
  - text: "FOR UPDATE is not permitted inside a REPEATABLE READ transaction"
    correct: false
  - text: "FOR UPDATE releases its locks at the first COMMIT, so the second transaction is never blocked"
    correct: false
  - text: "FOR UPDATE locks only columns, not rows, so it cannot stop a row-level write"
    correct: false
explain: "FOR UPDATE prevented the lost update because both transactions contended on the same row, and locking it on read forced a queue. Write skew's hazard is not a single shared row; it is that each transaction's write invalidates the predicate the other read. Locking the visible rows can help in the narrow case where the decision is only about rows that already exist, but the general and common case is a predicate over rows that are not there yet -- a phantom -- and you cannot take a row lock on a row that does not exist. The reliable fix is to ask for serializability and let the database track the read-write dependencies."
```

```quiz
id: ws-serializable-abort
question: "Under SERIALIZABLE, the second transaction aborted with a message about read/write dependencies. What does that mean and what must you do?"
options:
  - text: "Postgres tracked that each transaction read a set the other wrote into, forming a dependency cycle no serial order could produce, and aborted one to preserve serializability; you must retry the aborted transaction"
    correct: true
  - text: "The two transactions deadlocked and one was chosen as the victim; you must lower the isolation level"
    correct: false
  - text: "The second transaction tried to overwrite the first's row and was rejected; you must use FOR UPDATE instead"
    correct: false
  - text: "The database ran out of snapshot memory and dropped the transaction; you must add RAM"
    correct: false
explain: "Serializable snapshot isolation runs transactions optimistically but records the read-write dependencies between them. Here A read the on-call set that B wrote into and B read the set A wrote into, a cycle that cannot occur in any one-at-a-time ordering, so Postgres aborted B with could not serialize access due to read/write dependencies among transactions (SQLSTATE 40001). The dependency wording distinguishes it from the lost-update abort, which was about a concurrent update to the same row. As with every 40001, the contract is to catch it and retry the transaction, which on retry sees the committed change and makes the correct decision."
```

```quiz
id: ws-cost
question: "What does SERIALIZABLE cost, and when is that cost worth paying for write skew?"
options:
  - text: "It costs aborts that must be retried -- wasted work and a latency tail under high contention on overlapping read sets; it is worth paying when an invariant spans rows different transactions may write and the cheaper tools cannot protect it"
    correct: true
  - text: "It costs nothing; SERIALIZABLE is always as fast as READ COMMITTED"
    correct: false
  - text: "It costs a permanent exclusive lock on every table, so only one transaction runs at a time"
    correct: false
  - text: "It costs extra disk, because every transaction is written twice"
    correct: false
explain: "SERIALIZABLE is optimistic: it takes no extra locks up front and instead aborts a transaction when the committed schedule would not be serializable. Under low contention aborts are rare and it is nearly free; under high contention on an overlapping read set aborts are frequent, each one is wasted work plus a retry, and throughput drops while tail latency rises from transactions that ran twice. For write skew you pay it anyway when correctness of a cross-row invariant matters, because READ COMMITTED and REPEATABLE READ both let the skew through and locking the visible rows does not reliably stop it."
```

```mistakes
- mistake: "Believing REPEATABLE READ or snapshot isolation makes you safe from all anomalies"
  fix: "Snapshot isolation stops dirty reads, non-repeatable reads and lost updates, but it allows write skew, where two transactions read an overlapping set and write different rows. Moving from READ COMMITTED to REPEATABLE READ removes some anomalies and leaves this one. If a cross-row invariant matters, you need SERIALIZABLE."
- mistake: "Trying to fix write skew by locking the rows you read with FOR UPDATE"
  fix: "That works only when the decision is about rows that already exist and both transactions lock the same ones. Write skew is usually a predicate over rows that may not exist yet (a phantom), which you cannot row-lock. Use SERIALIZABLE, which tracks the read-write dependencies and aborts the transaction that would break serializability."
- mistake: "Expecting a write-write conflict error when write skew occurs"
  fix: "There is none. The two transactions write different rows, so nothing conflicts, nothing blocks, and both commit silently at READ COMMITTED or REPEATABLE READ. The only level that turns the hazard into a visible error is SERIALIZABLE, which raises 40001 about read/write dependencies rather than about a concurrent update."
- mistake: "Using SERIALIZABLE without a retry loop and treating 40001 as a failure"
  fix: "SERIALIZABLE prevents write skew by aborting a transaction, not by blocking one. Code that does not catch the serialization failure and retry will surface it to users under concurrency. Wrap transactions in a bounded retry on the 40001 class, and expect more retries as contention on the shared read set rises."
```

## Practice

```task
id: ws-reproduce-and-prevent
title: "Break the on-call rule, then make SERIALIZABLE stop it"
goal: |
  The setup has started PostgreSQL in a container named `pg`, built `on_call (name text primary key,
  on_call boolean not null)` with `('alice', true)` and `('bob', true)`, written the harness to
  `/tmp/harness.sh`, and truncated `/tmp/evidence.jsonl`. The invariant is that at least one doctor is
  on call.

  Reproduce the write skew under REPEATABLE READ, then show SERIALIZABLE prevents it.

  1. `source /tmp/harness.sh` and `hstart`.
  2. Under REPEATABLE READ, both sessions BEGIN, each counts the on-call doctors (both see 2), session A
     sets `alice` off call, session B sets `bob` off call, both COMMIT. Count the on-call doctors and
     capture `cap skew oncall=<n> violated=<true|false>`, true when the count is 0.
  3. Reset both doctors on call (`UPDATE on_call SET on_call = true`).
  4. Under SERIALIZABLE, run the identical interleave. The second commit will be aborted. Capture
     `cap ser abort=<true|false>` (true when `/tmp/b.out` contains `could not serialize access`), and
     after that, count the on-call doctors and capture `cap ser oncall=<n> held=<true|false>`, true when
     at least one is still on call.
  5. `hstop`.

  The two updates hit different rows, so neither interleave blocks; the difference is only that
  SERIALIZABLE aborts the second committer while REPEATABLE READ lets both through.
hints:
  - "Begin a transaction at a level with `a t1 \"BEGIN ISOLATION LEVEL REPEATABLE READ;\"` and later `\"BEGIN ISOLATION LEVEL SERIALIZABLE;\"`."
  - "Count on-call doctors with `docker exec -u postgres pg psql -tAc \"SELECT count(*) FROM on_call WHERE on_call\"`."
  - "The writes are to different rows, so use plain `a t3 \"...\"` and `b t3 \"...\"` -- neither one blocks; do not use b_block here."
  - "Detect the abort from B's log: `grep -q \"could not serialize access\" /tmp/b.out && cap ser abort=true || cap ser abort=false`."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE TABLE on_call (name text PRIMARY KEY, on_call boolean NOT NULL)"
  docker exec -u postgres pg psql -q -c "INSERT INTO on_call VALUES ('alice', true), ('bob', true)"
  cat > /tmp/harness.sh <<'HS'
  CID=${CID:-pg}
  set +m
  hstart() {
    rm -f /tmp/a.in /tmp/b.in /tmp/a.out /tmp/b.out
    mkfifo /tmp/a.in /tmp/b.in
    : > /tmp/a.out; : > /tmp/b.out
    docker exec -i -e PGAPPNAME=sessA -u postgres "$CID" psql -X -q -At -v ON_ERROR_STOP=0 -d postgres >/tmp/a.out 2>&1 </tmp/a.in &
    docker exec -i -e PGAPPNAME=sessB -u postgres "$CID" psql -X -q -At -v ON_ERROR_STOP=0 -d postgres >/tmp/b.out 2>&1 </tmp/b.in &
    exec 3>/tmp/a.in
    exec 4>/tmp/b.in
    wait-for "docker exec -u postgres $CID psql -tAc \"select count(*) from pg_stat_activity where application_name in ('sessA','sessB')\" | grep -qx 2" --timeout 20
  }
  a() { printf '%s\n\\echo A_%s\n' "$2" "$1" >&3; wait-for "grep -qx A_$1 /tmp/a.out" --timeout 20; }
  b() { printf '%s\n\\echo B_%s\n' "$2" "$1" >&4; wait-for "grep -qx B_$1 /tmp/b.out" --timeout 20; }
  a_block() { printf '%s\n' "$1" >&3; waitlock sessA; }
  b_block() { printf '%s\n' "$1" >&4; waitlock sessB; }
  waitlock() { wait-for "docker exec -u postgres $CID psql -tAc \"select count(*) from pg_stat_activity where application_name='$1' and wait_event_type='Lock'\" | grep -qx 1" --timeout 20; }
  a_sync() { printf '\\echo A_%s\n' "$1" >&3; wait-for "grep -qx A_$1 /tmp/a.out" --timeout 20; }
  b_sync() { printf '\\echo B_%s\n' "$1" >&4; wait-for "grep -qx B_$1 /tmp/b.out" --timeout 20; }
  hstop() {
    exec 3>&- || true
    exec 4>&- || true
    docker exec -u postgres "$CID" psql -q -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name in ('sessA','sessB')" >/dev/null 2>&1 || true
    rm -f /tmp/a.in /tmp/b.in
  }
  HS
  : > /tmp/evidence.jsonl
checks:
  - name: "REPEATABLE READ let the write skew through (zero doctors on call)"
    run: assert-evidence skew --where violated=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "SERIALIZABLE aborted the second transaction"
    run: assert-evidence ser --where abort=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "under SERIALIZABLE the invariant held (at least one on call)"
    run: assert-evidence ser --where held=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the table really has at least one doctor on call at the end"
    run: docker exec -u postgres pg psql -tAc "SELECT count(*) >= 1 FROM on_call WHERE on_call"
    expect: "t"
    within: 20
solution: |
  source /tmp/harness.sh
  hstart
  a t1 "BEGIN ISOLATION LEVEL REPEATABLE READ;"
  b t1 "BEGIN ISOLATION LEVEL REPEATABLE READ;"
  a t2 "SELECT 'A='||count(*) FROM on_call WHERE on_call;"
  b t2 "SELECT 'B='||count(*) FROM on_call WHERE on_call;"
  a t3 "UPDATE on_call SET on_call = false WHERE name = 'alice';"
  b t3 "UPDATE on_call SET on_call = false WHERE name = 'bob';"
  a t4 "COMMIT;"
  b t4 "COMMIT;"
  oncall=$(docker exec -u postgres pg psql -tAc "SELECT count(*) FROM on_call WHERE on_call")
  [ "$oncall" -lt 1 ] && cap skew oncall="$oncall" violated=true || cap skew oncall="$oncall" violated=false
  hstop
  docker exec -u postgres pg psql -q -c "UPDATE on_call SET on_call = true"
  hstart
  a s1 "BEGIN ISOLATION LEVEL SERIALIZABLE;"
  b s1 "BEGIN ISOLATION LEVEL SERIALIZABLE;"
  a s2 "SELECT 'A='||count(*) FROM on_call WHERE on_call;"
  b s2 "SELECT 'B='||count(*) FROM on_call WHERE on_call;"
  a s3 "UPDATE on_call SET on_call = false WHERE name = 'alice';"
  b s3 "UPDATE on_call SET on_call = false WHERE name = 'bob';"
  a s4 "COMMIT;"
  b s4 "COMMIT;"
  grep -q "could not serialize access" /tmp/b.out && cap ser abort=true || cap ser abort=false
  oncall=$(docker exec -u postgres pg psql -tAc "SELECT count(*) FROM on_call WHERE on_call")
  [ "$oncall" -ge 1 ] && cap ser oncall="$oncall" held=true || cap ser oncall="$oncall" held=false
  hstop
```
