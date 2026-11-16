---
id: saga-vs-2pc
title: "Saga vs 2PC"
summary: "Two-phase commit and sagas solve the same problem -- a change across more than one resource -- and sit at opposite ends of a trade-off. 2PC gives you atomicity and isolation by holding locks across every participant until a single coordinator decides, and pays with blocking: a coordinator crash in the in-doubt window freezes every locked resource. A saga gives up atomicity and isolation to never hold a cross-service lock and never block, and pays with visible intermediate states and the obligation to write compensations. This lesson puts the two side by side on blocking, consistency and complexity, and demonstrates the difference directly: a prepared 2PC transaction that holds a lock and blocks a conflicting write, against a saga step whose committed intermediate state is visible immediately and locks nothing."
minutes: 28
objectives:
  - "Compare a saga and two-phase commit on blocking, atomicity, isolation, availability and complexity"
  - "Explain why 2PC holds locks across participants for the whole exchange and a saga holds none across services"
  - "Demonstrate 2PC blocking: a prepared transaction holds a lock so a conflicting write waits, and its change is invisible until the decision"
  - "Demonstrate a saga's committed intermediate state being visible immediately and locking nothing"
  - "Choose 2PC or a saga for an interaction from its latency, trust boundary, duration and failure needs"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Atomic Commit and Two-Phase Commit)"
    url: https://dataintensive.net/
  - title: "Sagas (Garcia-Molina & Salem, 1987)"
    url: https://www.cs.cornell.edu/andru/cs711/2002fa/reading/sagas.pdf
resources:
  - title: "Building Microservices, 2nd ed (Sam Newman) -- Workflow (Sagas vs distributed transactions)"
    url: https://www.oreilly.com/library/view/building-microservices-2nd/9781492034018/
    kind: book
  - title: "Microservices Patterns (Chris Richardson) -- Managing transactions with sagas"
    url: https://www.manning.com/books/microservices-patterns
    kind: book
---

You now have two ways to change more than one resource at once. Two-phase commit, from earlier in this
part, gives a genuine atomic commit across separate resource managers. A saga, from the last two
lessons, runs a chain of local commits with compensations instead. They are not competing
implementations of the same guarantee; they are opposite trades, and the whole of this lesson is
understanding which cost you are choosing to pay.

## The one picture that explains the trade

Line the two up on a time axis for the same order-payment-inventory change.

```mermaid
flowchart TB
  subgraph tpc["2PC: locks held across all participants until one decision"]
    direction LR
    P1["prepare order<br/>LOCK held"] --> P2["prepare payment<br/>LOCK held"] --> P3["prepare inventory<br/>LOCK held"] --> D["coordinator decides<br/>commit/abort"] --> U["all unlock together"]
  end
  subgraph sg["Saga: each step commits and unlocks before the next"]
    direction LR
    S1["commit order<br/>unlocked"] --> S2["commit payment<br/>unlocked"] --> S3["commit inventory<br/>unlocked"]
  end
```

In 2PC every participant takes its locks, moves to prepared, and then *holds* -- durable, locked, and
unable to decide for itself -- until the coordinator delivers one decision to all of them. The locks
span the whole exchange, across every machine, including the network round trips. That is what buys
atomicity (they all commit or all abort) and isolation (nobody sees a half-done change, because the
changes are not visible until the simultaneous commit). It is also exactly what blocks: if the
coordinator dies after the participants prepare, every one of them sits locked in the in-doubt window
until the coordinator or its decision log returns, and there is no safe way for them to break the
freeze on their own.

In a saga no step waits for another. Each local transaction takes its locks, commits, and releases
them before the next step starts. No lock is ever held across a service boundary, so no service's
availability freezes another, and a coordinator crash leaves committed steps and a log, not a field of
locked resources. The price is the mirror image of 2PC's benefit: because each step commits and
unlocks, its change is visible immediately, so there is no atomicity across the saga and no isolation
around it.

## Side by side

| | Two-phase commit | Saga |
|---|---|---|
| Atomicity | Yes -- all participants commit or all abort | No -- each step commits on its own; a later failure needs compensation |
| Isolation | Yes -- prepared changes are invisible until the joint commit | No -- each committed step is visible immediately to everyone |
| Locks | Held across all participants for the whole exchange | Held only within one local transaction at a time |
| Blocking | Blocks on coordinator failure in the in-doubt window | Never blocks across services; a slow service delays a step |
| Availability | Lower -- one slow or dead participant stalls the whole commit | Higher -- steps proceed independently |
| Consistency model | Strong, immediate | Eventual -- correct only once the saga completes or compensates |
| Complexity | In the protocol and the coordinator; application code is simple | In the application -- compensations, idempotency, visible intermediate states |
| Good fit | Short transactions, few participants, one trust/latency domain, XA-capable resources | Long or cross-service operations, independent services, high availability needed |

Read the complexity row twice, because it is the one people get wrong. 2PC's complexity lives in the
protocol -- you need resource managers that speak a prepare/commit protocol (XA, or `PREPARE
TRANSACTION`), and a coordinator with a durable decision log -- but the application code is a plain
transaction. A saga's complexity lives in your code: you write every compensation, make each one
idempotent, and make every intermediate state safe to observe. Neither is simple; they are complex in
different places, and a saga moves the burden from infrastructure you buy to code you own and must get
right.

## See it: 2PC holds a lock and blocks

Make the blocking concrete. One PostgreSQL instance, configured to allow prepared transactions, with
alice at 100.

```console runnable
$ docker run -d --name bank -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10
18849cc6c6f89c11e5cbc018b27604ba4317f58376dfbb47d1f7203ccdf81102
$ wait-for "docker exec bank pg_isready -U postgres" --timeout 60
$ docker exec bank psql -U postgres -q -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);"
```

Prepare a transaction that debits alice but do not commit it. `PREPARE TRANSACTION` is the end of
phase one: the change is durable, the row lock is held, and the decision has not arrived. This is the
in-doubt state every 2PC participant sits in.

```console runnable
$ docker exec -i bank psql -U postgres <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance - 50 WHERE name = 'alice';
PREPARE TRANSACTION 'p1';
SQL
BEGIN
UPDATE 1
PREPARE TRANSACTION
```

Now a different session tries a conflicting write on the same row. It cannot proceed, because the
prepared transaction holds the lock. With a short `lock_timeout` it gives up loudly instead of hanging
forever -- which is the whole point: the resource is frozen until the decision comes.

```console runnable
$ docker exec bank psql -U postgres -c "SET lock_timeout='2s'; UPDATE accounts SET balance = balance + 1 WHERE name = 'alice';"
ERROR:  canceling statement due to lock timeout
CONTEXT:  while updating tuple (0,1) in relation "accounts"
SET
```

That `canceling statement due to lock timeout` is 2PC blocking, reproduced in one statement. And while
the transaction is prepared, its change is invisible to everyone else -- that is the isolation 2PC
gives you. A reader sees 100, not 50:

```console runnable
$ docker exec bank psql -U postgres -tAc "SELECT balance FROM accounts WHERE name='alice'"
100
```

Deliver the decision and the lock releases and the change becomes visible at the same instant:

```console runnable
$ docker exec bank psql -U postgres -c "COMMIT PREPARED 'p1'"
COMMIT PREPARED
$ docker exec bank psql -U postgres -tAc "SELECT balance FROM accounts WHERE name='alice'"
50
```

## See it: a saga step commits, is visible, and locks nothing

Now the saga shape on the same table. A saga step is a plain committed transaction, so the moment it
runs, its change is durable and visible and no lock survives it.

```console runnable
$ docker exec bank psql -U postgres -c "UPDATE accounts SET balance = balance - 50 WHERE name = 'alice'"
UPDATE 1
```

A concurrent reader sees the intermediate state immediately -- no isolation, which is the saga's cost:

```console runnable
$ docker exec bank psql -U postgres -tAc "SELECT balance FROM accounts WHERE name='alice'"
0
```

And a concurrent writer is not blocked, because the step released its lock when it committed -- no
blocking, which is the saga's benefit. The second write goes straight through:

```console runnable
$ docker exec bank psql -U postgres -c "SET lock_timeout='2s'; UPDATE accounts SET balance = balance + 1 WHERE name = 'alice'"
SET
UPDATE 1
$ docker exec bank psql -U postgres -tAc "SELECT balance FROM accounts WHERE name='alice'"
1
```

The same two lines -- a conflicting write and a read -- give opposite results under the two schemes.
Under 2PC the write blocked and the read saw the old value; under a saga the write succeeded and the
read saw the new one. That single contrast is the whole trade: 2PC trades availability for isolation,
a saga trades isolation for availability.

```console runnable
$ docker rm -f bank
bank
```

## Choosing

The decision is not about taste; it is about where the interaction sits.

Reach for **2PC** when the change is short, touches few participants, lives inside one trust and
latency domain (one datacenter, resources you operate), and the participants speak a real
prepare/commit protocol. A booking that must atomically reserve a seat and take payment against two
databases you own, completing in milliseconds, is a reasonable 2PC. You accept the blocking risk
because the in-doubt window is short and recovery is fast, and you get strong consistency with simple
application code in return.

Reach for a **saga** when the operation crosses services you do not want coupled, may run for a long
time, must stay available when one participant is slow or down, or involves resources that do not
support 2PC at all (a third-party payment API has no `PREPARE`). Almost every multi-service business
workflow is here, which is why sagas dominate microservice architectures. You accept eventual
consistency and the work of writing compensations because the alternative -- locking three services
across the network for the length of the operation -- is worse.

The honest summary is that 2PC keeps the hard part in the protocol and the saga keeps it in your code,
and that neither removes the fundamental tension: a change across independent failure domains cannot be
both perfectly consistent and perfectly available while the network can fail underneath it. You are
choosing which half to give up, deliberately, per interaction.

```quiz
id: sv-blocking
question: "Why does 2PC block while a saga does not?"
options:
  - text: "2PC holds locks on every participant from prepare until one coordinator delivers the decision, so losing the coordinator freezes all of them; a saga commits and releases each step's locks before the next, so no lock is ever held across a service and no participant waits on another"
    correct: true
  - text: "2PC uses slower disks than a saga, so its transactions take longer"
    correct: false
  - text: "A saga blocks too, just for a shorter time"
    correct: false
  - text: "2PC blocks only in PostgreSQL; other databases make it non-blocking"
    correct: false
explain: "The prepared state is the trap: a participant that has prepared holds its locks, has made its change durable, and cannot decide for itself -- it waits for the coordinator's single decision. If the coordinator dies in that window, every prepared participant stays locked with no safe way to proceed. A saga has no prepared state and no cross-service lock: each local transaction commits and unlocks before the next begins, so a slow or dead participant delays a step but freezes nothing."
```

```quiz
id: sv-isolation
question: "In the demonstration, a prepared (but not committed) 2PC transaction had debited alice, yet a concurrent reader saw 100, not 50. What does that show?"
options:
  - text: "2PC provides isolation: the prepared change is invisible to others until the joint commit, which is exactly the guarantee a saga gives up by committing each step immediately"
    correct: true
  - text: "The debit failed, which is why the reader saw the original balance"
    correct: false
  - text: "PostgreSQL lost the prepared transaction, so the change was discarded"
    correct: false
  - text: "The reader was querying a stale replica"
    correct: false
explain: "A prepared transaction's change is durable and locked but not yet visible -- other sessions read the pre-change value until COMMIT PREPARED makes it visible, at which instant the lock also releases. That invisibility is 2PC's isolation. A saga does the opposite: each step commits and is visible at once, so a reader between steps sees the intermediate state, which is why a saga has no isolation and you must make intermediate states safe to observe."
```

```quiz
id: sv-complexity
question: "Both 2PC and sagas are complex. Where does each put the complexity?"
options:
  - text: "2PC puts it in the protocol and infrastructure -- prepare/commit-capable resources and a coordinator with a durable decision log -- while application code stays a plain transaction; a saga puts it in the application -- compensations, idempotency, and intermediate states safe to observe"
    correct: true
  - text: "2PC is complex and sagas are simple with no added complexity"
    correct: false
  - text: "Both put all their complexity in the database engine; application code is identical"
    correct: false
  - text: "Sagas are complex only because they are slower"
    correct: false
explain: "They are complex in different places. 2PC needs resource managers that speak a prepare/commit protocol and a coordinator that durably records the decision, but the application just runs a transaction. A saga needs you to write a compensation for every step, make each idempotent so retries are safe, and make every committed intermediate state meaningful to other readers. A saga moves the burden from infrastructure you buy to code you own and must get right."
```

```quiz
id: sv-choosing
question: "You must coordinate a reservation across your own seat database and a third-party payment API, keep the booking flow available when payment is slow, and the API has no prepare/commit support. Saga or 2PC?"
options:
  - text: "A saga: 2PC is impossible because the payment API cannot prepare, and you need availability when a participant is slow, which a cross-participant lock would destroy -- so commit each step locally and compensate on failure"
    correct: true
  - text: "2PC, because a booking plus payment must be perfectly atomic and only 2PC can do that"
    correct: false
  - text: "2PC, because the third-party API will support XA if you ask"
    correct: false
  - text: "Neither; such an operation cannot be coordinated at all"
    correct: false
explain: "2PC requires every participant to speak prepare/commit, and a third-party API that only exposes charge and refund cannot hold a prepared state -- so 2PC is off the table before you weigh anything else. You also need the flow to stay up when payment is slow, and a cross-participant lock would couple your availability to the API's. A saga fits: reserve the seat locally, call charge, and if a later step fails, compensate with a refund and a reservation release, each idempotent."
```

## Practice

```task
id: xsv-block-vs-commit
title: "2PC blocks and isolates; a saga commits and shows"
goal: |
  The setup has built a PostgreSQL container `bank` that allows prepared transactions
  (`max_prepared_transactions=10`), with a single account `alice` at balance 100. Demonstrate the two
  halves of the trade and capture each outcome as evidence.

  Part A -- 2PC blocks and isolates:

  1. Prepare (do not commit) a transaction that debits alice by 50, with global id `p1`
     (`BEGIN; UPDATE ...; PREPARE TRANSACTION 'p1';`).
  2. From another session, run `SET lock_timeout='2s'; UPDATE accounts SET balance = balance + 1 WHERE name='alice';`.
     It is blocked by the prepared transaction's lock and fails with a lock timeout. Capture
     `cap tpc name=conflict blocked=1` on failure.
  3. Read the balance from another session: it is still 100, because the prepared change is isolated.
     Capture `cap tpc name=isolated balance=100` if the read is 100.
  4. `COMMIT PREPARED 'p1'` to release. Alice is now 50.

  Part B -- a saga commits, shows, and locks nothing:

  5. Run a plain committed `UPDATE accounts SET balance = balance - 50 WHERE name='alice'` (alice -> 0).
  6. Read the balance from another session immediately: it is 0 -- visible at once, no isolation.
     Capture `cap saga name=visible balance=0` if the read is 0.
  7. From another session run `SET lock_timeout='2s'; UPDATE accounts SET balance = balance + 1 WHERE name='alice';`.
     It succeeds -- nothing is locked -- taking alice to 1. Capture `cap saga name=nonblocking ok=1` on success.

  Capture each transient outcome with `cap` so the checks assert on the record, not a live race.
folder: /home/learner/lab/dtx/compare
setup: |
  mkdir -p /home/learner/lab/dtx/compare
  : > /tmp/evidence.jsonl
  docker rm -f bank >/dev/null 2>&1 || true
  docker run -d --name bank -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10 >/dev/null
  wait-for "docker exec bank pg_isready -U postgres" --timeout 60
  docker exec bank psql -U postgres -q -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);" >/dev/null
hints:
  - "A prepared transaction holds its row lock until COMMIT PREPARED or ROLLBACK PREPARED; a conflicting UPDATE with lock_timeout fails rather than hanging."
  - "Detect the blocked write by its non-zero exit: run it and `cap tpc name=conflict blocked=1` in the failure branch."
  - "After COMMIT PREPARED, a plain UPDATE is a saga step: it commits and releases its lock at once, so the next read sees the new value and the next writer is not blocked."
  - "`assert-evidence tpc --where blocked=1` and `assert-evidence saga --where name=nonblocking --where ok=1` read the captured lines back."
checks:
  - name: "the conflicting write was blocked by the prepared 2PC transaction"
    run: assert-evidence tpc --where blocked=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the prepared change was isolated -- a reader saw 100"
    run: assert-evidence tpc --where name=isolated --where balance=100 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the saga step's change was visible immediately -- a reader saw 0"
    run: assert-evidence saga --where name=visible --where balance=0 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the saga step locked nothing -- a concurrent write succeeded"
    run: assert-evidence saga --where name=nonblocking --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the final balance reflects debit 50, debit 50, then +1"
    run: docker exec bank psql -U postgres -tAc "SELECT balance FROM accounts WHERE name='alice'"
    expect: "1"
    within: 15
solution: |
  cd /home/learner/lab/dtx/compare
  docker exec -i bank psql -U postgres <<'SQL'
  BEGIN;
  UPDATE accounts SET balance = balance - 50 WHERE name = 'alice';
  PREPARE TRANSACTION 'p1';
  SQL
  if docker exec bank psql -U postgres -c "SET lock_timeout='2s'; UPDATE accounts SET balance = balance + 1 WHERE name='alice';" >/dev/null 2>&1; then
    cap tpc name=conflict blocked=0
  else
    cap tpc name=conflict blocked=1
  fi
  iso=$(docker exec bank psql -U postgres -tAc "SELECT balance FROM accounts WHERE name='alice'")
  [ "$iso" = "100" ] && cap tpc name=isolated balance=100
  docker exec bank psql -U postgres -c "COMMIT PREPARED 'p1'"
  docker exec bank psql -U postgres -c "UPDATE accounts SET balance = balance - 50 WHERE name='alice'"
  vis=$(docker exec bank psql -U postgres -tAc "SELECT balance FROM accounts WHERE name='alice'")
  [ "$vis" = "0" ] && cap saga name=visible balance=0
  if docker exec bank psql -U postgres -c "SET lock_timeout='2s'; UPDATE accounts SET balance = balance + 1 WHERE name='alice';" >/dev/null 2>&1; then
    cap saga name=nonblocking ok=1
  else
    cap saga name=nonblocking ok=0
  fi
```

Clean up:

```console runnable
$ docker rm -f bank
```

Two-phase commit and sagas are the two honest answers to a change across failure domains, and this
module has run both. 2PC gives strong consistency and simple application code and pays with blocking
and lower availability; a saga gives availability and loose coupling and pays with eventual
consistency and the code you write to compensate. The design skill is not preferring one forever but
placing each interaction on that trade -- short and co-located and atomic to 2PC, long and distributed
and available to a saga -- and knowing exactly which guarantee you let go of when you choose.

```mistakes
- mistake: "Treating a saga and 2PC as interchangeable ways to get the same guarantee"
  fix: "They give opposite guarantees. 2PC is atomic and isolated but blocks and lowers availability; a saga is available and non-blocking but eventually consistent with visible intermediate states. Choosing one is choosing which property to give up, so decide from the interaction's latency, trust boundary, duration and failure needs, not habit."
- mistake: "Reaching for 2PC across services or third-party APIs"
  fix: "2PC needs every participant to speak a prepare/commit protocol and holds locks across all of them for the whole exchange. A third-party API usually cannot prepare, and locking independent services across the network couples their availability -- the coupling you split the system up to avoid. Across services, a saga is almost always the right shape."
- mistake: "Thinking a saga is simpler than 2PC because it avoids a coordinator protocol"
  fix: "A saga moves the complexity, it does not remove it. 2PC's hard part is in the protocol and infrastructure; a saga's hard part is in your application -- a correct, idempotent compensation for every step and an intermediate state safe for others to observe. That code is yours to get right, and getting it wrong loses money quietly."
- mistake: "Assuming 2PC's blocking never actually happens"
  fix: "It happens exactly when the coordinator crashes in the in-doubt window, which is rare per transaction and inevitable at scale. Every prepared participant then holds its locks until the coordinator or its decision log returns, freezing those resources for every other transaction that needs them. If that blast radius is unacceptable, you do not patch 2PC -- you use a saga or move the decision into a consensus group."
```
