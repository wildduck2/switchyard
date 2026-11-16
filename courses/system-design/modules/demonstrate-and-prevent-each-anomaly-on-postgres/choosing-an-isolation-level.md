---
id: choosing-an-isolation-level
title: "Choosing an isolation level"
summary: "After reproducing each anomaly and preventing it, the engineering question is which isolation level a given workload should actually run at. This lesson turns the anomaly table into a decision procedure: list the anomalies the workload cannot tolerate, pick the lowest Postgres level that forbids all of them, and budget for the retries that level costs. You measure the cost directly with pgbench under contention -- READ COMMITTED never raises a serialization failure while SERIALIZABLE raises many -- and capture the failure counts so the trade is a number, not a vibe. The takeaway is that the right level is the cheapest one that forbids the anomalies you actually care about, plus a retry loop whenever that level is above READ COMMITTED."
minutes: 30
objectives:
  - "Map each anomaly to the lowest Postgres isolation level that forbids it"
  - "Choose a level from the anomalies a workload must forbid rather than by reputation"
  - "Measure the serialization-failure cost of each level under contention with pgbench and capture it"
  - "Explain why any level above READ COMMITTED requires a retry loop on serialization failures"
  - "State the default-level trade: READ COMMITTED is fastest and weakest, SERIALIZABLE is strongest and costs retries"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "PostgreSQL: pgbench"
    url: https://www.postgresql.org/docs/17/pgbench.html
    kind: reference
  - title: "PostgreSQL: error codes (class 40 -- serialization failure)"
    url: https://www.postgresql.org/docs/17/errcodes-appendix.html
    kind: reference
---

You have now reproduced each anomaly and prevented it, which means you can stop treating isolation
levels as a reputation contest -- "SERIALIZABLE is the safe one, READ COMMITTED is the fast one" -- and
start choosing one the way you would size any other resource: from the requirement. The requirement for
a transaction is the set of anomalies it cannot tolerate. The level is the cheapest one that forbids all
of them. Everything else is measurement.

Postgres offers three distinct levels (it accepts the SQL standard's four names, but `READ UNCOMMITTED`
behaves identically to `READ COMMITTED` -- Postgres never shows you uncommitted data). Here is what each
one forbids, built directly from the anomalies of the last three lessons:

```mermaid
flowchart TB
  RC["READ COMMITTED (default)<br/>forbids: dirty read, dirty write<br/>allows: non-repeatable read,<br/>lost update, write skew, phantom<br/>never aborts for serialization -- it blocks"]
  RR["REPEATABLE READ (snapshot isolation)<br/>also forbids: non-repeatable read,<br/>phantom, lost update<br/>allows: write skew<br/>aborts on concurrent update (40001)"]
  SE["SERIALIZABLE (SSI)<br/>forbids: everything, including write skew<br/>aborts on dangerous rw-dependency (40001)"]
  RC --> RR --> SE
```

Read that top to bottom as a ladder of promises, each rung adding guarantees and cost. Three facts carry
the whole decision.

First, **READ COMMITTED never raises a serialization failure.** When two transactions conflict, it makes
one wait on a lock rather than aborting it. That is why it is the default and why it has the highest
throughput under contention: no transaction is ever thrown away. The price is that it allows the most
anomalies -- a read-modify-write can lose an update, a repeated read can change, write skew gets through.

Second, **REPEATABLE READ and SERIALIZABLE prevent anomalies by aborting, not by blocking.** Both are
optimistic: they let transactions run on their snapshots and, at commit (or at a conflicting write),
abort one with SQLSTATE `40001`. That abort is not an error to log and page on; it is the mechanism
working. It does mean every transaction at these levels must be wrapped in a retry loop, because an
un-retried `40001` becomes a user-visible failure the moment there is any concurrency.

Third, **REPEATABLE READ still allows write skew; only SERIALIZABLE forbids it.** This is the rung people
miss. Moving from READ COMMITTED to REPEATABLE READ fixes lost updates and non-repeatable reads but not a
cross-row invariant, so a workload that must protect one needs the top rung.

## The decision procedure

```mermaid
flowchart TB
  Q1{"Does a transaction read a value,<br/>then write based on it?"}
  Q1 -->|no| RC1["READ COMMITTED is enough"]
  Q1 -->|yes| Q2{"Can the write be one atomic<br/>statement (col = col + 1)?"}
  Q2 -->|yes| RC2["READ COMMITTED + atomic update"]
  Q2 -->|no| Q3{"Is the invariant about rows the<br/>SAME transaction also writes?"}
  Q3 -->|"same row"| LU["REPEATABLE READ + retry,<br/>or SELECT FOR UPDATE"]
  Q3 -->|"different rows / a predicate"| WS["SERIALIZABLE + retry"]
```

The procedure is mechanical. Does the transaction decide what to write from what it read? If not, READ
COMMITTED is fine -- its anomalies are all about read-modify-write hazards. If it does, can you express
the write as a single atomic statement? If yes, do that and stay at READ COMMITTED, because the race
cannot form. If the decision needs application logic or another round trip, you have a lost-update risk:
`SELECT FOR UPDATE` or REPEATABLE READ with a retry both close it. And if the invariant spans rows that
*different* transactions might write -- the write-skew shape, including predicates over rows that do not
exist yet -- only SERIALIZABLE protects it. Pick the lowest rung that reaches your requirement, then pay
for the retries it costs.

## Measure the cost

The cost of a level is not a vibe; it is a number you can read off a benchmark. Stand up Postgres,
initialise pgbench's tables, and build a read-modify-write script that hammers one hot row -- the
contention that makes isolation expensive:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
ee6d6f919bb4c6b271115e52cafd95bd76e0d47cbcda14e50e9c92e680284e44
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
$ docker exec -u postgres pg pgbench -i -s 1 -q postgres
dropping old tables...
NOTICE:  table "pgbench_accounts" does not exist, skipping
NOTICE:  table "pgbench_branches" does not exist, skipping
NOTICE:  table "pgbench_history" does not exist, skipping
NOTICE:  table "pgbench_tellers" does not exist, skipping
creating tables...
generating data (client-side)...
100000 of 100000 tuples (100%) of pgbench_accounts done (elapsed 0.04 s, remaining 0.00 s)
vacuuming...
creating primary keys...
done in 0.14 s (drop tables 0.00 s, create tables 0.00 s, client-side generate 0.05 s, vacuum 0.02 s, primary keys 0.06 s).
```

Write two scripts that differ only in the isolation level they open with. Each reads the hot row, then
updates it from the value it read -- exactly the read-modify-write that the last lessons showed is
hazardous:

```console runnable
$ docker exec -u postgres pg sh -lc "printf '%s\n' 'BEGIN ISOLATION LEVEL READ COMMITTED;' 'SELECT abalance FROM pgbench_accounts WHERE aid = 1;' 'UPDATE pgbench_accounts SET abalance = abalance + 1 WHERE aid = 1;' 'END;' > /tmp/hot_rc.sql"
$ docker exec -u postgres pg sh -lc "printf '%s\n' 'BEGIN ISOLATION LEVEL SERIALIZABLE;' 'SELECT abalance FROM pgbench_accounts WHERE aid = 1;' 'UPDATE pgbench_accounts SET abalance = abalance + 1 WHERE aid = 1;' 'END;' > /tmp/hot_ser.sql"
```

Run each with eight concurrent clients and ask pgbench to break failures down by type. At READ
COMMITTED, the conflicting transactions block and wait; none is ever aborted:

```console runnable
$ docker exec -u postgres pg pgbench -n -c 8 -j 4 -t 200 --failures-detailed -f /tmp/hot_rc.sql postgres 2>&1 | grep -iE "processed|serialization failures|deadlock failures"
number of transactions actually processed: 1600/1600
number of serialization failures: 0 (0.000%)
number of deadlock failures: 0 (0.000%)
```

At SERIALIZABLE, the same workload throws serialization failures, because concurrent read-modify-writes
on one row form exactly the dependency the level refuses:

```console runnable
$ docker exec -u postgres pg pgbench -n -c 8 -j 4 -t 200 --failures-detailed -f /tmp/hot_ser.sql postgres 2>&1 | grep -iE "processed|serialization failures|deadlock failures"
number of transactions actually processed: 300/1600
number of serialization failures: 1300 (81.250%)
number of deadlock failures: 0 (0.000%)
```

Capture the serialization-failure count from each run and assert the invariant that distinguishes the
levels -- READ COMMITTED produces zero, SERIALIZABLE produces some:

```console runnable
$ rc=$(docker exec -u postgres pg pgbench -n -c 8 -j 4 -t 200 --failures-detailed -f /tmp/hot_rc.sql postgres 2>&1 | grep -i "serialization failures" | grep -oE '[0-9]+' | head -1)
$ se=$(docker exec -u postgres pg pgbench -n -c 8 -j 4 -t 200 --failures-detailed -f /tmp/hot_ser.sql postgres 2>&1 | grep -i "serialization failures" | grep -oE '[0-9]+' | head -1)
$ [ "$rc" = "0" ] && [ "$se" -gt 0 ] && cap levels rc_failures="$rc" ser_failures="$se" ordered=true || cap levels rc_failures="$rc" ser_failures="$se" ordered=false
$ assert-evidence levels --where ordered=true >/dev/null && echo CONFIRMED
CONFIRMED
```

The number is the argument. READ COMMITTED absorbed all the contention by making transactions wait, so
every one eventually committed and the serialization-failure count was zero -- at the cost of allowing
the lost update you measured two lessons ago. SERIALIZABLE refused to let any non-serializable schedule
commit, so a chunk of the transactions were aborted and would, in a real application, be retried. Same
workload, same hardware; the only variable is how much safety you demanded, and the failures are what
that safety costs under contention.

```console runnable
$ docker rm -f pg
pg
```

## Putting it together

The right isolation level is the cheapest one that forbids the anomalies your workload genuinely cannot
tolerate. Default to READ COMMITTED and reach for a single atomic statement first, because it dissolves
the most common hazard for free. Go to REPEATABLE READ (or `SELECT FOR UPDATE`) when a read-modify-write
cannot be one statement and a lost update would be real harm. Go to SERIALIZABLE when an invariant spans
rows that different transactions write, which is the only level that stops write skew. And whenever you
go above READ COMMITTED, wrap the transaction in a retry loop, because those levels keep their promises
by aborting, and under contention they will. Choosing a level is choosing where on the safety-versus-
throughput curve this particular workload should sit -- and now you can put a number on both axes.

```quiz
id: ci-procedure
question: "What is the correct way to choose an isolation level for a transaction?"
options:
  - text: "List the anomalies the transaction cannot tolerate, then pick the lowest Postgres level that forbids all of them, and add a retry loop if that level is above READ COMMITTED"
    correct: true
  - text: "Always use SERIALIZABLE, since it is the only level that is truly safe"
    correct: false
  - text: "Always use READ COMMITTED, since it is the default and the fastest"
    correct: false
  - text: "Pick the level that matches the database the team used last, to keep behaviour familiar"
    correct: false
explain: "The level is a requirement-driven choice, not a reputation one. Start from the anomalies this workload must forbid -- can it tolerate a lost update, a non-repeatable read, write skew? -- and choose the lowest level that forbids exactly those, since every rung up the ladder adds cost. Defaulting to SERIALIZABLE everywhere pays for retries you may not need; defaulting to READ COMMITTED everywhere ships anomalies you may not tolerate. And any level above READ COMMITTED prevents anomalies by aborting, so it is only correct together with a retry loop on the serialization-failure class."
```

```quiz
id: ci-read-committed-failures
question: "In the benchmark, READ COMMITTED produced zero serialization failures while SERIALIZABLE produced many on the same workload. Why?"
options:
  - text: "READ COMMITTED resolves conflicts by making transactions wait on locks rather than aborting them, so all commit; SERIALIZABLE aborts any transaction whose commit would make the schedule non-serializable"
    correct: true
  - text: "SERIALIZABLE is simply buggy under contention and should not be used"
    correct: false
  - text: "READ COMMITTED skipped the conflicting transactions entirely, so there was nothing to fail"
    correct: false
  - text: "The pgbench script ran fewer transactions at READ COMMITTED, so fewer could fail"
    correct: false
explain: "READ COMMITTED never raises a serialization failure: when two transactions conflict it blocks one until the other commits, so every transaction eventually succeeds. That is why its throughput is highest under contention and why it is the default -- and it is exactly why it allows anomalies like the lost update, since blocking does not make a transaction reconsider a stale decision. SERIALIZABLE is optimistic and aborts any transaction whose commit would produce a non-serializable schedule, so under heavy contention on a hot row a large fraction abort. Same workload and hardware; the failures are the measured price of the stronger guarantee."
```

```quiz
id: ci-write-skew-level
question: "A workload must protect an invariant that spans rows which different transactions may write -- like at least one doctor on call. Which level do you need, and why not a lower one?"
options:
  - text: "SERIALIZABLE, because REPEATABLE READ (snapshot isolation) allows write skew: the transactions write different rows, so there is no conflict for a lower level to detect"
    correct: true
  - text: "REPEATABLE READ, because it freezes a snapshot and that is enough for any invariant"
    correct: false
  - text: "READ COMMITTED with SELECT FOR UPDATE, which always covers cross-row invariants"
    correct: false
  - text: "Any level works as long as you add a CHECK constraint"
    correct: false
explain: "Write skew is the anomaly that survives snapshot isolation: two transactions read an overlapping set, each write a different row, and together break an invariant neither broke alone. Because the writes do not conflict, neither READ COMMITTED nor REPEATABLE READ has anything to detect, and FOR UPDATE on the visible rows does not reliably help -- especially when the invariant is a predicate over rows that do not exist yet. SERIALIZABLE tracks the read-write dependencies between the transactions and aborts one when they form a cycle, which is the only mechanism here that keeps the invariant. A CHECK constraint can express only a single-row rule, not a cross-row count."
```

```quiz
id: ci-retry
question: "Why must any transaction running above READ COMMITTED be wrapped in a retry loop?"
options:
  - text: "REPEATABLE READ and SERIALIZABLE prevent anomalies by aborting a conflicting transaction with SQLSTATE 40001 rather than blocking it, so under concurrency an un-retried abort surfaces to the user as a failure"
    correct: true
  - text: "Those levels are unstable and crash often, so retrying hides the crashes"
    correct: false
  - text: "A retry loop is what upgrades READ COMMITTED to REPEATABLE READ"
    correct: false
  - text: "Retrying is only needed for read-only transactions at those levels"
    correct: false
explain: "The optimistic levels keep their guarantees by letting transactions run and then aborting one whose commit would violate the level, returning a serialization failure in the 40001 class. That abort is routine and expected under contention, not a malfunction -- but if the application does not catch it and re-run the transaction, it becomes a user-visible error exactly when load is highest. So the contract for REPEATABLE READ and SERIALIZABLE is: wrap every transaction in a bounded retry on 40001, and expect the retry rate to climb with contention, which is the cost the benchmark measured."
```

```mistakes
- mistake: "Choosing an isolation level by reputation -- SERIALIZABLE because it sounds safe, READ COMMITTED because it sounds fast"
  fix: "Choose from the requirement: list the anomalies the workload cannot tolerate and pick the lowest level that forbids all of them. SERIALIZABLE everywhere pays for retries you may not need; READ COMMITTED everywhere ships anomalies you may not tolerate. The level is a resource you size, not a personality you pick."
- mistake: "Assuming a higher isolation level is free when contention is high"
  fix: "Above READ COMMITTED, conflicts are resolved by aborting transactions, and aborts are wasted work plus retries. The benchmark showed zero serialization failures at READ COMMITTED and many at SERIALIZABLE on the same hot-row workload. Budget for the retry rate, and if it is too high, reduce contention (shard the hot row, shorten transactions) rather than silently dropping the guarantee."
- mistake: "Moving to REPEATABLE READ to fix a write-skew bug"
  fix: "REPEATABLE READ is snapshot isolation and it allows write skew, because the two transactions write different rows and nothing conflicts. Only SERIALIZABLE tracks the read-write dependencies that make the skew and aborts one transaction. If the invariant spans rows different transactions write, go to the top rung."
- mistake: "Running at REPEATABLE READ or SERIALIZABLE without catching 40001"
  fix: "These levels prevent anomalies by aborting, not blocking, so a serialization failure is the normal outcome of a conflict, not an exceptional error. Without a retry loop it reaches the user under load. Wrap every such transaction in a bounded retry on the serialization-failure class and keep the transaction short so a retry is cheap."
```

## Practice

```task
id: ci-measure-the-cost
title: "Put a number on the cost of SERIALIZABLE"
goal: |
  The setup has started PostgreSQL in a container named `pg`, initialised pgbench's tables with
  `pgbench -i -s 1`, written two read-modify-write scripts to the container -- `/tmp/hot_rc.sql`
  (opens with BEGIN ISOLATION LEVEL READ COMMITTED) and `/tmp/hot_ser.sql` (opens with BEGIN ISOLATION
  LEVEL SERIALIZABLE), each reading row `aid = 1` and then updating it -- and truncated
  `/tmp/evidence.jsonl`.

  Measure what the stronger level costs on a contended hot row.

  1. Run pgbench with 8 clients over `/tmp/hot_rc.sql` using `--failures-detailed`, and pull the
     serialization-failure count out of the summary.
  2. Run the same over `/tmp/hot_ser.sql` and pull its serialization-failure count.
  3. Capture `cap levels rc_failures=<n> ser_failures=<m> ordered=<true|false>`, where `ordered` is true
     when READ COMMITTED had zero serialization failures and SERIALIZABLE had more than zero.

  The invariant you are asserting is the shape of the trade, not a particular number: READ COMMITTED
  absorbs contention by waiting (zero aborts), SERIALIZABLE refuses non-serializable schedules (some
  aborts). Assert the ordering, never the exact count, which varies run to run.
hints:
  - "Run a script with `docker exec -u postgres pg pgbench -n -c 8 -j 4 -t 200 --failures-detailed -f /tmp/hot_rc.sql postgres 2>&1`."
  - "The summary line reads like `number of serialization failures: 37 (3.700%)`; isolate the count with `grep -i 'serialization failures' | grep -oE '[0-9]+' | head -1`."
  - "A count can be empty if the line is absent; default it to 0 with `${rc:-0}` before comparing."
  - "`[ \"$rc\" = \"0\" ] && [ \"$se\" -gt 0 ]` is the ordering test; cap ordered=true on success, false otherwise."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg pgbench -i -s 1 -q postgres >/dev/null 2>&1
  docker exec -u postgres pg sh -lc "printf '%s\n' 'BEGIN ISOLATION LEVEL READ COMMITTED;' 'SELECT abalance FROM pgbench_accounts WHERE aid = 1;' 'UPDATE pgbench_accounts SET abalance = abalance + 1 WHERE aid = 1;' 'END;' > /tmp/hot_rc.sql"
  docker exec -u postgres pg sh -lc "printf '%s\n' 'BEGIN ISOLATION LEVEL SERIALIZABLE;' 'SELECT abalance FROM pgbench_accounts WHERE aid = 1;' 'UPDATE pgbench_accounts SET abalance = abalance + 1 WHERE aid = 1;' 'END;' > /tmp/hot_ser.sql"
  : > /tmp/evidence.jsonl
checks:
  - name: "the failure ordering was captured: READ COMMITTED zero, SERIALIZABLE more than zero"
    run: assert-evidence levels --where ordered=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "READ COMMITTED recorded zero serialization failures"
    run: assert-evidence levels --where rc_failures=0 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  rc=$(docker exec -u postgres pg pgbench -n -c 8 -j 4 -t 200 --failures-detailed -f /tmp/hot_rc.sql postgres 2>&1 | grep -i "serialization failures" | grep -oE '[0-9]+' | head -1)
  se=$(docker exec -u postgres pg pgbench -n -c 8 -j 4 -t 200 --failures-detailed -f /tmp/hot_ser.sql postgres 2>&1 | grep -i "serialization failures" | grep -oE '[0-9]+' | head -1)
  rc=${rc:-0}
  se=${se:-0}
  if [ "$rc" = "0" ] && [ "$se" -gt 0 ]; then
    cap levels rc_failures="$rc" ser_failures="$se" ordered=true
  else
    cap levels rc_failures="$rc" ser_failures="$se" ordered=false
  fi
```
