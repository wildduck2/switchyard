---
id: why-2pc-blocks
title: "Why 2PC blocks"
summary: "The coordinator failure from the last lesson is not an implementation weakness you can patch; it is a property of the protocol. A participant that has voted yes is trapped in a state it cannot leave alone, and the survivors cannot safely finish the job because they cannot tell which decision the dead coordinator reached. This lesson makes that argument precise, connects it to the impossibility results behind consensus, and shows what a replicated, recoverable decision buys you -- the step from 2PC to a consensus-backed commit. You recover a real in-doubt transaction from a durable decision log."
minutes: 28
objectives:
  - "Define the in-doubt window and explain why a yes-voted participant cannot leave it on its own"
  - "Explain precisely why the surviving participants cannot complete the transaction without the coordinator"
  - "Describe what a replicated, recoverable decision adds, and why 2PC is the single-acceptor special case of consensus commit"
  - "Recover an in-doubt transaction from a durable decision log, the mechanism consensus generalises"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Three-Phase Commit; Fault-Tolerant Consensus)"
    url: https://dataintensive.net/
  - title: "Consensus on Transaction Commit (Gray, Lamport, 2006)"
    url: https://www.microsoft.com/en-us/research/publication/consensus-on-transaction-commit/
resources:
  - title: "Impossibility of Distributed Consensus with One Faulty Process (Fischer, Lynch, Paterson, 1985)"
    url: https://groups.csail.mit.edu/tds/papers/Lynch/jacm85.pdf
    kind: reference
    note: "The FLP result: no deterministic protocol guarantees agreement in an asynchronous network where even one process may fail. 2PC's blocking is this result wearing work clothes."
---

The last lesson showed a coordinator crash leaving participants stuck. It is tempting to read that as
a gap in the implementation -- surely a smarter protocol, or a cleverer set of participants, could
notice the coordinator is gone and finish the transaction themselves. This lesson is the argument that
they cannot, not without adding something genuinely new. The blocking is intrinsic.

## The in-doubt window, stated exactly

Walk a single participant through its states. It starts working, doing the transaction's reads and
writes. When the coordinator says prepare, it either votes no -- in which case it aborts locally and
is done, free and clear -- or it votes yes, and in voting yes it enters the **prepared** state. In the
prepared state it has made the transaction durable, it holds all its locks, and it has surrendered the
right to decide. It leaves that state only when a decision arrives: commit, and it commits; abort, and
it rolls back.

```mermaid
stateDiagram-v2
    [*] --> Working
    Working --> Aborted: vote no (free to decide)
    Working --> Prepared: vote yes (durable, locked)
    Prepared --> Committed: decision = commit
    Prepared --> Aborted: decision = abort
    Committed --> [*]
    Aborted --> [*]
    note right of Prepared
      In doubt: cannot abort
      (another may commit) and
      cannot commit (another may
      have voted no). Only an
      external decision exits.
    end note
```

The prepared state is a trap with exactly one exit, and the participant does not hold the key. This is
the whole of the problem. Everything else follows.

## Why the survivors cannot decide

Suppose the coordinator vanishes and the participants try to agree among themselves. For them to
finish the transaction safely, they would have to work out which decision the coordinator reached, or
would have reached. Consider what a surviving participant actually knows: its own vote was yes, and it
can ask the others for theirs. Two cases look identical to it and demand opposite actions.

In the first, every participant voted yes and the coordinator, before dying, decided commit and
managed to tell one participant, which then also died. In the second, every participant voted yes but
the coordinator died before deciding anything, having told no one. A survivor polling the reachable
participants sees the same thing in both cases -- a set of yes votes and some unreachable peers -- yet
the first case must end in commit and the second is free to abort. It cannot tell them apart, because
the distinguishing fact (what the coordinator decided, and whether it told anyone) lives only in nodes
it cannot reach. So it cannot act. It can only wait.

```mermaid
flowchart TB
  Q{"Survivor asks:<br/>what did the coordinator decide?"} --> A["Coordinator decided commit,<br/>told one peer, both now unreachable"]
  Q --> B["Coordinator died before deciding,<br/>told no one"]
  A --> R["Looks identical from here:<br/>yes votes + unreachable peers"]
  B --> R
  R --> W["Cannot choose safely -> must block"]
```

This is not a failure of imagination. It is the same shape as the impossibility result that sits under
all of consensus: in an asynchronous network where even one process can fail, no deterministic
protocol can guarantee that the live nodes reach agreement, because they cannot distinguish a crashed
peer from a slow one and cannot force progress without risking disagreement. 2PC runs straight into
this. The coordinator is a single point whose knowledge is not replicated anywhere, so losing it loses
the only copy of the decision, and the survivors are left in exactly the undecidable situation above.
This is the same "you cannot tell a slow node from a dead one" problem from Part 0, now with a
transaction's atomicity riding on the answer.

## What consensus adds

The fix is not to make the participants cleverer; it is to stop keeping the decision in one fragile
place. Make the commit decision itself a value that a group of nodes agrees on and stores durably and
redundantly -- a consensus decision -- rather than a thought in a single coordinator's head. Then the
decision survives any single failure, and any participant can learn it by reading from the group
instead of waiting on one process that might be gone for good.

```mermaid
flowchart LR
  subgraph TPC["2PC: one acceptor"]
    C["Coordinator<br/>(sole holder of the decision)"]
  end
  subgraph CC["Consensus commit: a quorum of acceptors"]
    A1["Acceptor 1"]
    A2["Acceptor 2"]
    A3["Acceptor 3"]
  end
  C -->|single point of failure| X["decision lost if it dies"]
  A1 --- A2
  A2 --- A3
  A3 --- A1
  CC -->|decision survives a minority failure| Y["any participant can recover it"]
```

This is the content of Gray and Lamport's result: ordinary two-phase commit is the degenerate case of
a consensus-based commit protocol in which there is exactly one acceptor -- the coordinator. One
acceptor means the decision is stored in one place, which means one failure destroys it, which is why
2PC blocks. Give the decision a quorum of acceptors, as Paxos Commit does, and a minority of them can
fail without the decision being lost or the protocol stalling. The cost is more messages and more
machines; the benefit is that no single crash can freeze the transaction. The Raft you build later in
this part is the same idea in a different dress: a replicated log of decisions that survives any
minority failure, and that is precisely what you would put under a commit protocol to make it
non-blocking.

A historical note so you recognise it: three-phase commit (3PC) is an older attempt to make atomic
commit non-blocking by inserting an extra "prepared to commit" round so survivors can infer the
decision. It works only under a synchronous-network, no-partition model with reliable failure
detection -- assumptions Part 0 spent its time demolishing. Under a real network that can partition and
delay, 3PC is not safe, which is why production systems that need non-blocking commit reach for real
consensus rather than 3PC.

## The recoverable decision, in your hands

The mechanism that unblocks a stuck participant is a decision that outlived the coordinator. In full
generality that decision is replicated across a quorum; the essential property, though, is just that
it is **durable and recoverable** -- written down somewhere a recovery process can read after the
coordinator is gone. We can show that essential property directly. A participant `rm1` has an in-doubt
transaction `xfer`, and the coordinator managed to record its decision to a durable log before dying.
A recovery process reads the log and applies the decision the participant has been waiting for.

```console runnable
$ docker run -d --name rm1 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10
904d18e49df4b52f78d49757a7aebb0fbc341ac901e1320144d2528e3df8025e
$ wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60
$ docker exec rm1 psql -U postgres -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);"
CREATE TABLE
INSERT 0 1
$ docker exec -i rm1 psql -U postgres <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance - 50 WHERE name = 'alice';
PREPARE TRANSACTION 'xfer';
SQL
BEGIN
UPDATE 1
PREPARE TRANSACTION
```

The coordinator's durable decision log says commit. The recovery process reads the verb and delivers
the matching phase-two command, the one the dead coordinator never got to send:

```console runnable
$ printf 'xfer commit\n' > /tmp/decision.log
$ verb=$(awk '/^xfer /{print $2}' /tmp/decision.log)
$ test "$verb" = commit && docker exec rm1 psql -U postgres -c "COMMIT PREPARED 'xfer'"
COMMIT PREPARED
$ docker exec rm1 psql -U postgres -tAc "select balance from accounts where name='alice'; select count(*) from pg_prepared_xacts;"
50
0
```

Alice reads 50 and no prepared transaction remains: the in-doubt participant made progress the instant
a surviving record of the decision reached it. That is the entire difference between a blocking and a
non-blocking commit, boiled down to one file read. 2PC keeps that record in one place and blocks when
that place is lost; a consensus commit keeps it in a quorum so no single loss can take it away.

```console runnable
$ docker rm -f rm1
rm1
$ rm -f /tmp/decision.log
```

## The takeaway for a designer

2PC is not broken -- it gives genuine atomic commit across nodes, and when the coordinator is healthy
it is cheap and correct. What you must know when you reach for it is the failure mode you are signing
up for: a coordinator crash inside the in-doubt window freezes every resource the transaction touched
until the coordinator (or its log) returns, and there is no safe way for the survivors to break the
freeze on their own. If that blast radius is acceptable -- a short-lived coordinator, fast recovery,
locks on data that can tolerate a stall -- 2PC is a reasonable tool. If it is not, you do not patch
2PC; you move the decision into a consensus group, which is where the rest of this part is headed.

```quiz
id: wb-intrinsic
question: "Is the coordinator-failure block in 2PC an implementation shortcoming or a property of the protocol?"
options:
  - text: "A property of the protocol: a yes-voted participant has no safe move without the decision, and the decision lives only in the coordinator, so losing the coordinator leaves survivors unable to choose"
    correct: true
  - text: "An implementation shortcoming: a production-grade 2PC library detects the dead coordinator and completes the transaction"
    correct: false
  - text: "A PostgreSQL-specific limitation that other databases do not have"
    correct: false
  - text: "A consequence of slow disks; faster storage removes the block"
    correct: false
explain: "No cleverness local to the participants removes the block, because the information needed to decide -- what the coordinator concluded, and whether it told anyone -- is not present at any surviving node. A smarter library can shorten the window or automate recovery once the coordinator or its log returns, but it cannot let survivors safely decide in the coordinator's absence. The block is built into keeping the decision in a single place, which is the defining trait of plain 2PC."
```

```quiz
id: wb-indistinguishable
question: "After the coordinator dies, why can't a surviving participant decide by polling the other reachable participants for their votes?"
options:
  - text: "Two situations -- coordinator decided commit then died, versus coordinator died before deciding -- look identical (yes votes plus unreachable peers) yet require opposite outcomes, and the distinguishing fact lives only in unreachable nodes"
    correct: true
  - text: "Polling is too slow, so the transaction times out before the votes come back"
    correct: false
  - text: "Participants are not allowed to send messages to each other, only to the coordinator"
    correct: false
  - text: "The votes are not durable, so they are gone after the coordinator dies"
    correct: false
explain: "A survivor that sees all-yes among reachable peers still cannot tell whether the coordinator had already decided commit (and must therefore commit) or died undecided (and could therefore safely abort), because the difference is recorded only where it cannot look. Choosing commit risks contradicting an abort it could not see; choosing abort risks contradicting a commit it could not see. The only safe action is to wait, which is the block. This is the FLP shape: you cannot force a safe decision when a crashed node is indistinguishable from an unreachable one."
```

```quiz
id: wb-consensus-adds
question: "Gray and Lamport describe 2PC as a special case of consensus-based commit. What is the special case, and what does moving to full consensus change?"
options:
  - text: "2PC is consensus commit with a single acceptor (the coordinator); replicating the decision across a quorum of acceptors lets it survive a minority failure, so no single crash loses the decision or blocks the participants"
    correct: true
  - text: "2PC is consensus with a single participant; adding participants makes it non-blocking"
    correct: false
  - text: "2PC skips the voting phase that consensus requires; adding votes removes the block"
    correct: false
  - text: "There is no real relationship; the comparison is only an analogy"
    correct: false
explain: "In 2PC the decision is held by exactly one acceptor, the coordinator, so a single failure destroys the only copy and freezes everyone in doubt. A consensus commit such as Paxos Commit stores the decision across a quorum of acceptors, so a minority can fail without losing the decision or stalling progress, and any participant can recover the outcome from the group. The price is more messages and nodes; the gain is a commit that does not block on one crash. Three-phase commit tries for non-blocking without real consensus but only under synchronous, partition-free assumptions that do not hold in practice."
```

## Practice

```task
id: xwb-recover-from-log
title: "Recover an in-doubt transaction from the decision log"
goal: |
  Participant `rm1` is stuck: it has an in-doubt prepared transaction with global id `xfer` that
  debited `alice` by 50, and the coordinator died before sending the decision. Before it died, the
  coordinator wrote its decision to a durable log at `/tmp/decision.log`. You are the recovery process.

  1. Read `/tmp/decision.log`. It contains one line, `xfer <verb>`, where `<verb>` is `commit` or
     `abort`.
  2. Deliver the matching phase-two command to `rm1`: `COMMIT PREPARED 'xfer'` if the log says commit,
     `ROLLBACK PREPARED 'xfer'` if it says abort. (The log here says commit.)
  3. The in-doubt transaction must be resolved afterwards -- `pg_prepared_xacts` is empty and alice's
     balance reflects the decision.

  Resolve it according to the log, not according to a guess.
hints:
  - "Read the verb with `verb=$(awk '/^xfer /{print $2}' /tmp/decision.log)` and branch on it."
  - "`docker exec rm1 psql -U postgres -c \"COMMIT PREPARED 'xfer'\"` delivers the decision from a fresh session; it does not need the original coordinator."
  - "A commit of this transaction leaves alice at 50; check with `docker exec rm1 psql -U postgres -tAc \"select balance from accounts where name='alice'\"`."
checks:
  - name: "the in-doubt transaction was resolved"
    run: wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60 >/dev/null && docker exec rm1 psql -U postgres -tAc "select count(*) from pg_prepared_xacts"
    expect: "0"
  - name: "the decision from the log was applied (commit): alice is 50"
    run: docker exec rm1 psql -U postgres -tAc "select balance from accounts where name='alice'"
    expect: "50"
setup: |
  docker rm -f rm1 >/dev/null 2>&1
  docker run -d --name rm1 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10 >/dev/null
  wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60
  docker exec rm1 psql -U postgres -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);" >/dev/null
  docker exec -i rm1 psql -U postgres >/dev/null <<'SQL'
  BEGIN;
  UPDATE accounts SET balance = balance - 50 WHERE name = 'alice';
  PREPARE TRANSACTION 'xfer';
  SQL
  printf 'xfer commit\n' > /tmp/decision.log
solution: |
  verb=$(awk '/^xfer /{print $2}' /tmp/decision.log)
  if [ "$verb" = commit ]; then
    docker exec rm1 psql -U postgres -c "COMMIT PREPARED 'xfer'"
  else
    docker exec rm1 psql -U postgres -c "ROLLBACK PREPARED 'xfer'"
  fi
```
