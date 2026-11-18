---
id: the-cost-of-2pl
title: "The cost of 2PL"
summary: "Two-phase locking buys serializability with blocking, and blocking is not free. Under contention transactions queue on locks instead of running in parallel, so throughput falls toward the serial rate no matter how many cores you add. Worse, the moment two transactions need each other's locks in opposite order they deadlock, and the only escape is for the system to detect the cycle and abort a victim -- work thrown away, to be retried. This lesson reproduces a deterministic deadlock on Postgres and reads the 40P01 it raises, then measures with pgbench how a single hot row collapses throughput that spreading the same work across many rows keeps high. You capture the aborted victim and prove serializability still held: exactly one transaction's effect survives."
minutes: 36
objectives:
  - Explain why 2PL's throughput falls under contention as transactions serialize on locks rather than run in parallel
  - "Define a deadlock as a cycle in the wait-for graph and explain why detect-and-abort is the only general escape"
  - Reproduce a deterministic deadlock on Postgres and read the deadlock error and its SQLSTATE 40P01
  - Capture the aborted victim and show that exactly one transaction's effect survives, so serializability held
  - Measure with pgbench how a single hot row serializes work that spreading across rows runs in parallel
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8), The performance of two-phase locking"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Explicit Locking -- Deadlocks"
    url: https://www.postgresql.org/docs/17/explicit-locking.html
resources:
  - title: "PostgreSQL: pgbench"
    url: https://www.postgresql.org/docs/17/pgbench.html
    kind: reference
  - title: "PostgreSQL: Error Codes (Class 40 -- Transaction Rollback)"
    url: https://www.postgresql.org/docs/17/errcodes-appendix.html
    kind: reference
---

You now know what two-phase locking gives you: serializability, guaranteed, by forcing conflicting
transactions to take turns. This lesson is about what that costs, because the cost is the reason most
production databases do not run serializable by default. There are two bills, and they arrive
together: throughput that collapses under contention, and deadlocks that throw work away.

## Why throughput falls under contention

A single machine with sixteen cores can run sixteen transactions at once -- as long as they do not
need the same locks. The instant two transactions want the same row in a conflicting mode, 2PL makes
one wait for the other, and waiting is not working. Scale that up: if every transaction in a workload
touches one hot row, then no matter how many cores or connections you throw at it, they all queue on
that one row's exclusive lock and execute strictly one at a time. Your sixteen-core machine runs the
workload at the speed of one core holding a lock, doing the work, committing, releasing, and handing
off. Adding hardware does nothing, because the bottleneck is not compute -- it is the lock.

This is the deep reason serializability is expensive: it is not the overhead of taking locks, which is
small, it is that locks **destroy parallelism exactly where transactions conflict**. A workload with
no conflicts pays almost nothing for 2PL. A workload where everything conflicts runs serially, which
is the literal meaning of serializable but a disaster for throughput. Real workloads live in between,
and their 2PL throughput is governed by how concentrated their contention is -- a long tail of hot
rows or hot ranges can sink an otherwise parallel system.

```mermaid
flowchart TB
  subgraph spread[Spread: each txn a different row]
    T1[txn] --> R1[row a]
    T2[txn] --> R2[row b]
    T3[txn] --> R3[row c]
    note1[all run in parallel]
  end
  subgraph hot[Hot: every txn the same row]
    H1[txn] --> HR[row x]
    H2[txn] --> HR
    H3[txn] --> HR
    note2[serialized through one lock]
  end
```

## Deadlock: the second bill

Blocking has a failure mode that a single waiting transaction does not: two transactions can end up
waiting on **each other**. Transaction A holds row 1 and wants row 2; transaction B holds row 2 and
wants row 1. Neither can proceed, and neither will ever release what the other needs. That is a
**deadlock** -- a cycle in the wait-for graph, the same graph `pg_blocking_pids` gave you an edge of
two lessons ago.

```mermaid
flowchart LR
  A["Txn A<br/>holds row 1"] -->|wants row 2| B["Txn B<br/>holds row 2"]
  B -->|wants row 1| A
```

There is no local escape. Neither transaction can time out its way to correctness, because backing
off and retrying in the same order just re-forms the cycle. The only general solution is for the
database to **notice the cycle and break it** by aborting one transaction -- the *victim* -- rolling
back everything it did, releasing its locks, and letting the other proceed. The victim's application
gets an error and is expected to retry. Postgres runs a deadlock detector on a timer
(`deadlock_timeout`, one second by default): when a transaction has waited that long, Postgres checks
the wait-for graph for a cycle, and if it finds one it aborts a victim with SQLSTATE `40P01`,
`deadlock detected`. Detection is the only general answer because deadlocks cannot be prevented in
general without knowing every transaction's lock order in advance.

## Reproduce a deadlock

Stand up a database with two rows -- the two accounts A and B will fight over:

```console runnable
$ docker run -d --name pg3 -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
376f0c4f529faddc1017bf48ea5980bf8095062e462296b444183cf60f4a4469
$ wait-for --timeout 60 -- docker exec pg3 pg_isready -U postgres -q
$ docker exec pg3 psql -U postgres -c "CREATE TABLE acct (id int PRIMARY KEY, bal int); INSERT INTO acct VALUES (1, 100), (2, 100)"
CREATE TABLE
INSERT 0 2
```

Now run two transactions that lock the two rows in **opposite order**, with a short sleep between the
two locks so both are guaranteed to hold their first row before either reaches for the second. Launch
both detached, writing each session's output to a file in the container. `-v VERBOSITY=verbose` makes
psql print the SQLSTATE in front of the message:

```console runnable
$ docker exec -d pg3 sh -c "psql -U postgres -v VERBOSITY=verbose -c \"BEGIN; UPDATE acct SET bal = bal - 1 WHERE id = 1; SELECT pg_sleep(2); UPDATE acct SET bal = bal - 1 WHERE id = 2; COMMIT;\" > /tmp/sA.out 2>&1"
$ docker exec -d pg3 sh -c "psql -U postgres -v VERBOSITY=verbose -c \"BEGIN; UPDATE acct SET bal = bal - 1 WHERE id = 2; SELECT pg_sleep(2); UPDATE acct SET bal = bal - 1 WHERE id = 1; COMMIT;\" > /tmp/sB.out 2>&1"
```

Both grab their first row immediately, both sleep two seconds, then both reach for the row the other
holds. The cycle forms, the detector fires within a second, and one session is aborted. Wait for the
deadlock message to appear in either output file, then read both:

```console runnable
$ wait-for 'docker exec pg3 sh -c "cat /tmp/sA.out /tmp/sB.out 2>/dev/null" | grep -q "deadlock detected"' --timeout 25
$ docker exec pg3 sh -c "cat /tmp/sA.out /tmp/sB.out"
BEGIN
UPDATE 1
 pg_sleep
----------

(1 row)

ERROR:  40P01: deadlock detected
DETAIL:  Process 94 waits for ShareLock on transaction 741; blocked by process 102.
Process 102 waits for ShareLock on transaction 740; blocked by process 94.
HINT:  See server log for query details.
CONTEXT:  while updating tuple (0,2) in relation "acct"
LOCATION:  DeadLockReport, deadlock.c:1130
BEGIN
UPDATE 1
 pg_sleep
----------

(1 row)

UPDATE 1
COMMIT
```

One file shows the transaction's statements succeeding and committing. The other shows
`ERROR: 40P01: deadlock detected`, with a `DETAIL` line that spells out the cycle -- which process was
waiting for which lock held by which other process. That detail is Postgres handing you the exact
wait-for cycle it found, which is often the fastest way to see which two code paths in an application
take locks in incompatible orders.

## Serializability held -- at the cost of a victim

The deadlock was ugly, but look at what it protected. One whole transaction was rolled back, so its
effect is gone entirely -- not half-applied. Exactly one of the two transactions committed, and it
decremented both rows. Wait for both sessions to finish, then read the balances:

```console runnable
$ wait-for 'docker exec pg3 psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = '\''active'\'' AND pid <> pg_backend_pid()" | grep -qx 0' --timeout 20
$ docker exec pg3 psql -U postgres -tAc "SELECT id, bal FROM acct ORDER BY id"
1|99
2|99
```

Both rows read `99`: the surviving transaction took 1 from each, and the victim's partial work (it had
already decremented one row before it blocked) was rolled back cleanly. The system did not corrupt the
data or lose track of it -- it refused to produce a non-serializable result, and the price was one
transaction's work, thrown away for the application to retry. That is the deadlock bargain: safety is
preserved, progress is paid for.

## Measure the throughput cost with pgbench

Now put numbers on the first bill. `pgbench`, which ships with Postgres, drives many client
connections at a script you choose. Build a table of a hundred rows and two scripts: one where every
transaction updates a **random** row (contention spread thin), one where every transaction updates the
**same** row (all contention on one lock).

```console runnable
$ docker exec pg3 psql -U postgres -c "CREATE TABLE bench (id int PRIMARY KEY, bal int); INSERT INTO bench SELECT g, 0 FROM generate_series(1, 100) g"
CREATE TABLE
INSERT 0 100
$ docker exec pg3 sh -c 'printf "\\set id random(1, 100)\nBEGIN;\nUPDATE bench SET bal = bal + 1 WHERE id = :id;\nEND;\n" > /tmp/spread.sql'
$ docker exec pg3 sh -c 'printf "BEGIN;\nUPDATE bench SET bal = bal + 1 WHERE id = 1;\nEND;\n" > /tmp/hot.sql'
```

Run the spread workload first: eight clients for five seconds, each hitting a random row, so they
rarely collide and mostly run in parallel.

```console runnable
$ docker exec pg3 pgbench -U postgres -n -c 8 -T 5 -f /tmp/spread.sql postgres
pgbench (17.12 (Debian 17.12-1.pgdg13+1))
transaction type: /tmp/spread.sql
scaling factor: 1
query mode: simple
number of clients: 8
number of threads: 1
maximum number of tries: 1
duration: 5 s
number of transactions actually processed: 43000
number of failed transactions: 0 (0.000%)
latency average = 0.928 ms
initial connection time = 14.149 ms
tps = 8616.305497 (without initial connection time)
```

Now the hot workload: the same eight clients for the same five seconds, but every transaction fights
for row 1's exclusive lock, so they serialize into a single-file queue.

```console runnable
$ docker exec pg3 pgbench -U postgres -n -c 8 -T 5 -f /tmp/hot.sql postgres
pgbench (17.12 (Debian 17.12-1.pgdg13+1))
transaction type: /tmp/hot.sql
scaling factor: 1
query mode: simple
number of clients: 8
number of threads: 1
maximum number of tries: 1
duration: 5 s
number of transactions actually processed: 13225
number of failed transactions: 0 (0.000%)
latency average = 3.021 ms
initial connection time = 16.533 ms
tps = 2648.165087 (without initial connection time)
```

Read the `tps` line from each run. The spread workload runs at many times the hot workload's rate --
often an order of magnitude -- despite identical hardware, identical client count, and identical work
per transaction. The only difference is where the contention lands. The hot run's eight clients spend
almost all their time waiting on one lock; the spread run's eight clients mostly work at once. This is
2PL's throughput cost, and it is a property of the *workload's contention*, not of the database's
speed. No configuration change rescues the hot run -- the lock is doing exactly what serializability
requires.

Tear it down:

```console runnable
$ docker rm -f pg3
pg3
```

Two-phase locking charges for serializability twice. Under contention, conflicting transactions
serialize on locks, so throughput falls toward the single-threaded rate no matter how much hardware
you add -- which pgbench shows starkly when one hot row turns eight parallel clients into a queue.
And whenever two transactions acquire locks in opposite orders they deadlock, which no transaction can
escape alone, so the database detects the cycle and aborts a victim with `40P01` for the application
to retry. Both bills are the direct consequence of choosing to block. The next module, serializable
snapshot isolation, asks whether you can get the same guarantee by *not* blocking -- by letting
transactions run and aborting only the ones that turn out to conflict -- and measures when that trade
wins.

```quiz
id: cost-why-throughput
question: "A 2PL workload runs on a 16-core machine. Every transaction updates the same single hot row. Why does adding more cores or more client connections not increase throughput?"
options:
  - text: "Every transaction needs the same row's exclusive lock, so they serialize through it one at a time regardless of how many cores exist -- the bottleneck is the lock, not compute"
    correct: true
  - text: "Postgres caps the number of locks a single row can grant, so extra clients are rejected"
    correct: false
  - text: "More cores increase lock-manager overhead faster than they add capacity, so throughput drops"
    correct: false
  - text: "The CPU cache for the hot row thrashes across cores, which is the real limit"
    correct: false
explain: "2PL destroys parallelism exactly where transactions conflict. If every transaction wants the same row in a conflicting mode, the exclusive lock admits one at a time, so the workload runs at the rate of a single client acquiring, working, committing, and releasing -- in sequence. Extra cores sit idle because there is no independent work to give them. This is why 2PL's throughput is governed by the concentration of contention in the workload, not by raw hardware, and why a hot row or hot range can sink an otherwise parallel system."
```

```quiz
id: cost-deadlock-def
question: "What is a deadlock under 2PL, and why can't a transaction escape one on its own by timing out and retrying?"
options:
  - text: "It is a cycle in the wait-for graph -- each transaction holds a lock the other needs -- and retrying in the same lock order just re-forms the cycle, so an outside party must detect it and abort a victim"
    correct: true
  - text: "It is a single transaction waiting too long for one lock, which a longer timeout always resolves"
    correct: false
  - text: "It is two transactions writing the same row, which the second one's retry fixes automatically"
    correct: false
  - text: "It is a transaction deadlocking against itself by taking a lock twice, resolved by releasing one copy"
    correct: false
explain: "A deadlock is a cycle: A holds what B wants and B holds what A wants, so neither can make progress and neither will release first. Timing out and retrying does not help if both retry in the same order, because they just rebuild the same cycle. The only general solution is for the system to see the cycle in the wait-for graph and abort one transaction, releasing its locks so the other can proceed. Deadlocks cannot be prevented in general without knowing every transaction's lock order up front, so databases detect and recover rather than prevent."
```

```quiz
id: cost-40p01
question: "Postgres aborts a transaction with SQLSTATE 40P01, 'deadlock detected'. What should the application do, and what is true of the database state?"
options:
  - text: "Retry the transaction from the beginning; the aborted transaction was rolled back entirely, so no half-applied effect remains and serializability is preserved"
    correct: true
  - text: "Treat it as data corruption and stop writing until an administrator intervenes"
    correct: false
  - text: "Reconnect, because 40P01 means the connection was lost during the deadlock"
    correct: false
  - text: "Ignore it, because the transaction actually committed and the error is only advisory"
    correct: false
explain: "40P01 is in error class 40, transaction rollback -- the victim was rolled back completely, releasing its locks, so the database is in a consistent, fully serializable state with exactly one of the conflicting transactions applied. The correct response is to retry the whole transaction; on retry the conflicting peer is usually gone, so it succeeds. Any application that uses a blocking serializable level must have this retry loop, because deadlock aborts are a normal, expected outcome, not a failure of the database."
```

```quiz
id: cost-ssi-contrast
question: "Given 2PL's two costs -- throughput collapse under contention and deadlocks -- what question does serializable snapshot isolation (SSI) pose as an alternative?"
options:
  - text: "Whether the same serializability guarantee can be had without blocking -- by letting transactions run on snapshots and aborting only the ones that turn out to have conflicted -- and when that optimistic trade beats blocking"
    correct: true
  - text: "Whether locks can be made fast enough that contention no longer matters"
    correct: false
  - text: "Whether giving up serializability entirely is always the right call"
    correct: false
  - text: "Whether deadlock detection can be turned off to improve throughput"
    correct: false
explain: "2PL is pessimistic: it blocks to prevent conflicts before they happen, which serializes contended work and risks deadlock. SSI is optimistic: it lets transactions proceed against MVCC snapshots without blocking readers and writers against each other, tracks read-write dependencies, and aborts a transaction only if it detects a pattern that would break serializability. The trade is blocking-and-deadlock versus run-and-maybe-abort. SSI tends to win under low-to-moderate contention, where few transactions actually conflict, and can lose under heavy contention, where it wastes work on aborts -- which the next module measures directly."
```

```mistakes
- mistake: "Assuming a serializable (2PL) workload scales with cores the way a conflict-free one does"
  fix: "It scales only to the degree the workload's transactions avoid conflicting. A workload concentrated on a hot row or hot range serializes through that lock no matter how many cores are available, so throughput plateaus at roughly the single-client rate. Profile where the contention lands before sizing hardware; spreading the hot key (sharding a counter, batching) often helps far more than a bigger machine."
- mistake: "Running a serializable workload without a deadlock-retry loop"
  fix: "Under blocking serializability, deadlocks are normal: any two transactions that take locks in opposite orders can hit one, and the database will abort a victim with 40P01. An application without retry logic will surface those aborts as user-facing errors. Wrap serializable transactions in a loop that catches class-40 errors (40P01 deadlock, 40001 serialization failure) and retries the whole transaction."
- mistake: "Trying to prevent deadlocks by adding timeouts and backoff instead of a consistent lock order"
  fix: "A timeout turns a deadlock into a slow failure, not a prevented one, and uniform backoff with the same lock order just re-forms the cycle. The real prevention is to make every transaction acquire locks in a consistent global order (for example, always lock the lower account id first), which makes a cycle impossible. Use timeouts as a backstop, not the primary defence."
- mistake: "Reading pgbench throughput numbers as a fixed property of the database"
  fix: "The tps a run reports is a property of the workload's contention as much as the engine. The same engine, client count and per-transaction work give wildly different throughput depending on whether the transactions hit a shared hot row or spread across many rows. When you benchmark, model the real key distribution; a uniform-random script will flatter a system that would serialize badly on your actual hot keys."
```

## Practice

```task
id: cost-deadlock-and-victim
title: "Force a deadlock and prove exactly one transaction survived"
goal: |
  The setup has started a Postgres container `pg3` with a table `acct (id int primary key, bal int)`
  holding rows `(1, 100)` and `(2, 100)`, and has truncated `/tmp/evidence.jsonl`.

  Force a deadlock by having two transactions lock the two rows in opposite order, capture the
  SQLSTATE of the abort, and prove serializability held.

  1. Launch two detached sessions. Session A: `BEGIN`, update row 1, `pg_sleep(2)`, update row 2,
     `COMMIT`. Session B: the same but row 2 first, then row 1. Run each with
     `-v VERBOSITY=verbose` and redirect its output to a file inside the container
     (`/tmp/sA.out`, `/tmp/sB.out`).
  2. Wait until `deadlock detected` appears in either output file.
  3. Read the SQLSTATE the loser reported (it is `40P01`) out of the files and capture
     `cap deadlock code=<the SQLSTATE>`.
  4. Wait until both sessions have ended (no other active backend), then read the balances. Exactly
     one transaction committed, so both rows are now `99`. Capture `cap survivor_r1 bal=<row 1
     balance>` and `cap survivor_r2 bal=<row 2 balance>`.

  The deadlock and the abort are a transient race, so wait for the evidence in the files and capture
  it rather than asserting on the live sessions.
folder: /home/learner/lab
hints:
  - "Launch a session detached with output to a file: docker exec -d pg3 sh -c \"psql -U postgres -v VERBOSITY=verbose -c \\\"BEGIN; UPDATE acct SET bal = bal - 1 WHERE id = 1; SELECT pg_sleep(2); UPDATE acct SET bal = bal - 1 WHERE id = 2; COMMIT;\\\" > /tmp/sA.out 2>&1\""
  - "Wait for the deadlock: docker exec pg3 sh -c \"cat /tmp/sA.out /tmp/sB.out 2>/dev/null\" | grep -q \"deadlock detected\"."
  - "Pull the code with grep: CODE=$(docker exec pg3 sh -c \"cat /tmp/sA.out /tmp/sB.out\" | grep -o 40P01 | head -1)."
  - "Wait for both sessions to end with: SELECT count(*) FROM pg_stat_activity WHERE state = 'active' AND pid <> pg_backend_pid() returning 0, then read bal for id 1 and id 2 -- both are 99."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg3 >/dev/null 2>&1
  docker run -d --name pg3 -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg3 pg_isready -U postgres -q
  docker exec pg3 psql -U postgres -c "CREATE TABLE acct (id int PRIMARY KEY, bal int); INSERT INTO acct VALUES (1, 100), (2, 100)" >/dev/null
checks:
  - name: "the deadlock was raised as SQLSTATE 40P01"
    run: assert-evidence deadlock --where code=40P01 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "exactly one transaction's effect survived on row 1"
    run: assert-evidence survivor_r1 --where bal=99 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "exactly one transaction's effect survived on row 2"
    run: assert-evidence survivor_r2 --where bal=99 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the table is serializable: both rows are 99"
    run: docker exec pg3 psql -U postgres -tAc "SELECT bal FROM acct ORDER BY id" | tr '\n' ' '
    expect: "99 99 "
    within: 20
solution: |
  docker exec -d pg3 sh -c "psql -U postgres -v VERBOSITY=verbose -c \"BEGIN; UPDATE acct SET bal = bal - 1 WHERE id = 1; SELECT pg_sleep(2); UPDATE acct SET bal = bal - 1 WHERE id = 2; COMMIT;\" > /tmp/sA.out 2>&1"
  docker exec -d pg3 sh -c "psql -U postgres -v VERBOSITY=verbose -c \"BEGIN; UPDATE acct SET bal = bal - 1 WHERE id = 2; SELECT pg_sleep(2); UPDATE acct SET bal = bal - 1 WHERE id = 1; COMMIT;\" > /tmp/sB.out 2>&1"
  wait-for --timeout 25 -- sh -c 'docker exec pg3 sh -c "cat /tmp/sA.out /tmp/sB.out 2>/dev/null" | grep -q "deadlock detected"'
  CODE=$(docker exec pg3 sh -c "cat /tmp/sA.out /tmp/sB.out" | grep -o 40P01 | head -1)
  cap deadlock code=$CODE
  wait-for --timeout 20 -- sh -c 'docker exec pg3 psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = ''active'' AND pid <> pg_backend_pid()" | grep -qx 0'
  R1=$(docker exec pg3 psql -U postgres -tAc "SELECT bal FROM acct WHERE id = 1")
  R2=$(docker exec pg3 psql -U postgres -tAc "SELECT bal FROM acct WHERE id = 2")
  cap survivor_r1 bal=$R1
  cap survivor_r2 bal=$R2
```
