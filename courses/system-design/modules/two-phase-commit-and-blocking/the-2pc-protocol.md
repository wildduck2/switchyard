---
id: the-2pc-protocol
title: "The 2PC protocol"
summary: "A single database commits atomically because one disk either writes the commit record or it does not. Spread the same transaction across two databases and that trick stops working: each can commit on its own, and nothing stops one from committing while the other aborts. Two-phase commit buys all-or-nothing across machines by splitting commit into a vote and a decision, and the price is that a participant who votes yes has thrown away its right to change its mind. You run a real transfer across two PostgreSQL resource managers with PREPARE TRANSACTION and COMMIT PREPARED and read each phase in the catalog."
minutes: 36
objectives:
  - "Say why a local commit does not generalise to a transaction spread over several nodes"
  - "Name the two phases, the coordinator and the participants, and what the prepare vote actually promises"
  - "Run prepare and commit across two resource managers with PostgreSQL prepared transactions and read each phase"
  - "Show that a prepared change is durable but invisible until the second phase decides"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Atomic Commit and Two-Phase Commit)"
    url: https://dataintensive.net/
  - title: "PostgreSQL PREPARE TRANSACTION"
    url: https://www.postgresql.org/docs/17/sql-prepare-transaction.html
resources:
  - title: "PostgreSQL COMMIT PREPARED"
    url: https://www.postgresql.org/docs/17/sql-commit-prepared.html
    kind: reference
  - title: "Consensus on Transaction Commit (Gray, Lamport, 2006)"
    url: https://www.microsoft.com/en-us/research/publication/consensus-on-transaction-commit/
    kind: reference
    note: "Frames 2PC as the single-acceptor special case of a consensus protocol, which is the thread the next two lessons pull on."
---

A transaction on one database is atomic for a reason you can point at. The commit is a single record
appended to the write-ahead log, and the moment that record is on disk the transaction has happened;
the moment before, it has not. One `fsync` is the whole story. There is no instant where half the
transaction is committed, because "committed" is defined by one write to one device, and a write
either reaches the platter or it does not.

Now put one half of a transaction on database A and the other half on database B. Debit Alice's
account on A, credit Bob's account on B, and the two must either both happen or both not happen, or
money is created or destroyed. But A has its own log and its own `fsync`, and B has its own. A can
commit its half and crash before telling B. B can refuse its half for a constraint violation A knew
nothing about. There is no shared disk whose single write decides the matter for both. The clean
local definition of "committed" does not survive the step across the network, and getting it back is
the entire subject of atomic commit.

The naive attempt fails in an instructive way. Tell A to commit, wait for its ok, then tell B to
commit. If B now refuses, A has already committed and cannot be called back -- a committed
transaction is, by definition, one you can no longer undo. You have the inconsistency you were trying
to prevent, and you built it yourself by committing one side before you knew the other side could
follow. The fix has to be that **nobody commits until everybody has promised they can.**

## Two phases: a vote, then a decision

Two-phase commit (2PC) adds a role and splits commit in two. The new role is the **coordinator** --
the component driving the transaction, often a library inside the application, not a database. The
databases are the **participants**, or resource managers. The coordinator runs two rounds.

```mermaid
sequenceDiagram
    participant C as Coordinator
    participant A as Participant A
    participant B as Participant B
    Note over C,B: Phase 1 -- prepare (the vote)
    C->>A: prepare
    C->>B: prepare
    A-->>C: yes (I can commit, and I have made it durable)
    B-->>C: yes
    Note over C,B: Phase 2 -- commit (the decision)
    C->>A: commit
    C->>B: commit
    A-->>C: done
    B-->>C: done
```

In **phase one** the coordinator asks each participant to *prepare*. A participant that answers yes is
making a specific and expensive promise: it has written enough to its own durable log that it can
commit this transaction even if it crashes and restarts right now, and it will not let anything --
not a conflicting transaction, not a restart, not a constraint recheck -- make the commit fail later.
To keep that promise it holds every lock the transaction took and refuses to release them. A
participant may still vote no in phase one; once it has voted yes it has given up the right to abort
on its own.

In **phase two** the coordinator counts the votes. If every participant voted yes, it decides commit
and tells them all to commit. If any participant voted no, or did not answer, it decides abort and
tells them all to roll back. The decision is the coordinator's alone, and it is the single point
where the outcome becomes real -- the moment analogous to the single `fsync` on one machine. Once the
coordinator has written its decision down, the transaction has happened (or not) for the whole group,
and phase two is just delivering that news.

The property this buys is **atomic commit**: all participants reach the same outcome. The property it
spends to get there is autonomy. Between its yes vote and the coordinator's decision, a participant is
*in doubt* -- it has committed to an outcome it does not yet know, cannot choose one itself, and sits
there holding locks until it is told. That in-doubt window is harmless when everything is fast and
nobody fails. The next two lessons are about what it costs when the coordinator does fail inside it.

## Running it for real

PostgreSQL implements exactly this with `PREPARE TRANSACTION` (vote yes and become in-doubt) and
`COMMIT PREPARED` / `ROLLBACK PREPARED` (the phase-two decision, delivered later, possibly by a
different session). We use two separate PostgreSQL servers as the two participants and play the
coordinator by hand so you can read each phase in the catalog. Prepared transactions are off by
default, so each server is started with `max_prepared_transactions` turned up.

```console runnable
$ docker run -d --name rm1 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10
8f5986985227f1ca539b5f5f7fde715cd9d63360539e930a194dc81ee0814041
$ docker run -d --name rm2 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10
cde4b20be664220e9817d47c2e7928cdb89715630df947c0e64d8020f9bd2446
```

Wait for both to accept connections rather than sleeping and hoping:

```console runnable
$ wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60
$ wait-for "docker exec rm2 pg_isready -U postgres" --timeout 60
```

Give each participant its half of the world. Alice's account lives on `rm1`, Bob's on `rm2`, and we
will move 50 from one to the other as a single cross-database transaction:

```console runnable
$ docker exec rm1 psql -U postgres -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);"
CREATE TABLE
INSERT 0 1
$ docker exec rm2 psql -U postgres -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('bob', 0);"
CREATE TABLE
INSERT 0 1
```

### Phase one: prepare on both

Each participant runs its half inside an explicit transaction and ends it with `PREPARE TRANSACTION`
instead of `COMMIT`. The string `'xfer1'` is the global transaction id, the name the coordinator will
use to refer to this transaction on every participant. The statements go in together so the whole
local transaction is one unit:

```console runnable
$ docker exec -i rm1 psql -U postgres <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance - 50 WHERE name = 'alice';
PREPARE TRANSACTION 'xfer1';
SQL
BEGIN
UPDATE 1
PREPARE TRANSACTION
$ docker exec -i rm2 psql -U postgres <<'SQL'
BEGIN;
UPDATE accounts SET balance = balance + 50 WHERE name = 'bob';
PREPARE TRANSACTION 'xfer1';
SQL
BEGIN
UPDATE 1
PREPARE TRANSACTION
```

Both answered `PREPARE TRANSACTION`, which is the yes vote. Each server now has a prepared, in-doubt
transaction, and the catalog view `pg_prepared_xacts` is where it shows up:

```console runnable
$ docker exec rm1 psql -U postgres -tAc "select gid, prepared is not null as durable from pg_prepared_xacts"
xfer1|t
$ docker exec rm2 psql -U postgres -tAc "select gid, prepared is not null as durable from pg_prepared_xacts"
xfer1|t
```

Here is the part worth slowing down for. The prepared change is **durable** -- it survived to disk,
it will survive a crash, the participant has promised it can commit. And it is **invisible** -- no
other transaction can see it, because it has not committed. Ask either server for the balance from a
fresh session and you get the old value, not the prepared one:

```console runnable
$ docker exec rm1 psql -U postgres -tAc "select name, balance from accounts where name = 'alice'"
alice|100
$ docker exec rm2 psql -U postgres -tAc "select name, balance from accounts where name = 'bob'"
bob|0
```

Alice still reads 100 and Bob still reads 0. The money is in neither the old world nor the new one; it
is suspended in the prepared transaction, waiting for phase two. That suspension is precisely the
atomic-commit guarantee at work: no observer will ever see Alice debited while Bob is not credited,
because nobody sees either change until the coordinator commits both.

### Phase two: the decision

Every participant voted yes, so the coordinator decides commit and delivers it to both. `COMMIT
PREPARED` names the global id and can be issued from any session -- it does not have to be the one
that prepared:

```console runnable
$ docker exec rm1 psql -U postgres -c "COMMIT PREPARED 'xfer1'"
COMMIT PREPARED
$ docker exec rm2 psql -U postgres -c "COMMIT PREPARED 'xfer1'"
COMMIT PREPARED
```

Now the change is visible everywhere and the prepared entries are gone:

```console runnable
$ docker exec rm1 psql -U postgres -tAc "select name, balance from accounts where name = 'alice'"
alice|50
$ docker exec rm2 psql -U postgres -tAc "select name, balance from accounts where name = 'bob'"
bob|50
$ docker exec rm1 psql -U postgres -tAc "select count(*) from pg_prepared_xacts"
0
```

Alice reads 50, Bob reads 50, the fifty moved across two independent databases as one unit, and
`pg_prepared_xacts` is empty because the in-doubt transaction has been resolved. Had either
participant voted no in phase one, the coordinator would have sent `ROLLBACK PREPARED 'xfer1'` to both
instead, and both would read their original balances. The decision is uniform by construction: the
coordinator sends one verdict to everyone.

```console runnable
$ docker rm -f rm1 rm2
rm1
rm2
```

## What you have and have not solved

2PC gives atomic commit across nodes, and it does it with machinery you can now read at every step:
the prepare vote, the durable-but-invisible prepared state, and the single coordinator decision that
makes the outcome real. What it has quietly introduced is the in-doubt window and a component whose
survival everything depends on. A participant that has voted yes is holding locks and waiting for a
decision it cannot make itself. As long as the coordinator is alive and reachable, that wait is
milliseconds. The next lesson kills the coordinator inside the window and watches the wait become
unbounded.

```quiz
id: pc-why-local-fails
question: "Why does the single-machine definition of 'committed' not carry over to a transaction split across two databases?"
options:
  - text: "Committed on one machine means one commit record reached one disk; across two databases there are two independent logs and two independent fsyncs, so one side can commit and the other fail with nothing tying the two outcomes together"
    correct: true
  - text: "Network latency makes the second commit arrive too late to count as part of the same transaction"
    correct: false
  - text: "Two databases cannot share a transaction id, so neither knows the other exists"
    correct: false
  - text: "It does carry over; a cross-database transaction is atomic as long as both servers use write-ahead logging"
    correct: false
explain: "Atomicity on one node is defined by a single durable write: the commit record is on disk or it is not. Give the transaction two logs on two machines and there is no single write that decides the matter for both, so A can commit and then crash before B commits, or B can refuse after A committed. The naive fix -- commit A, then commit B -- creates exactly this split, because a committed transaction cannot be recalled when the other side then fails. 2PC exists to restore the single decision point that the second disk took away."
```

```quiz
id: pc-prepare-promise
question: "A participant answers yes to prepare. What has it actually committed to?"
options:
  - text: "That it has made the transaction durable enough to commit after a crash and will hold its locks and keep the commit possible until told the decision -- it has given up the right to abort on its own"
    correct: true
  - text: "That it has committed its half of the transaction and made the change visible to other readers"
    correct: false
  - text: "That it will commit only if it does not crash before phase two"
    correct: false
  - text: "Nothing binding; it can still change its vote to no during phase two if a conflict appears"
    correct: false
explain: "The yes vote is the expensive part of 2PC. The participant writes enough to its own log to guarantee it can commit even across a restart, holds every lock the transaction took, and surrenders its ability to decide abort -- from now on the outcome is the coordinator's to choose. That promise is what makes the whole group's commit atomic, and it is also what puts the participant in doubt and holding locks until the decision arrives. If it could change its mind in phase two, prepare would guarantee nothing."
```

```quiz
id: pc-prepared-visibility
question: "On a PostgreSQL participant, a transaction has been PREPAREd but not yet committed. What does a fresh session reading the affected row see, and why?"
options:
  - text: "The old value: the prepared change is durable but not committed, so it is invisible to everyone until COMMIT PREPARED runs"
    correct: true
  - text: "The new value, because PREPARE TRANSACTION writes the change to the table immediately"
    correct: false
  - text: "An error, because the row is locked by the prepared transaction"
    correct: false
  - text: "Whichever value the reader's own snapshot was taken before or after the PREPARE"
    correct: false
explain: "Prepared is the in-doubt state: the change has been forced to durable storage so the participant can honour its yes vote across a crash, but the transaction has not committed, so its effects are not visible under any other transaction's snapshot. A fresh read returns the pre-transaction value. This is the atomic-commit guarantee made concrete -- no one ever observes Alice debited while Bob is uncredited, because neither change is visible until the coordinator commits both in phase two."
```

## Practice

```task
id: x2pc-run-a-transfer
title: "Commit a transfer across two resource managers"
goal: |
  Two PostgreSQL servers are running as resource managers: container `rm1` holds account `alice` with
  balance 100, container `rm2` holds account `bob` with balance 0. Both were started with prepared
  transactions enabled. There is no prepared transaction yet.

  Act as the coordinator and move 50 from `alice` on `rm1` to `bob` on `rm2` as a single atomic
  cross-database transaction, using two-phase commit:

  1. Phase one: on each server, run the account update inside a transaction and end it with
     `PREPARE TRANSACTION 'xfer'` -- debit alice by 50 on `rm1`, credit bob by 50 on `rm2`.
  2. Phase two: since both prepared successfully, send `COMMIT PREPARED 'xfer'` to both servers.

  When you are done, alice reads 50, bob reads 50, and neither server has a prepared transaction left.
hints:
  - "Feed the three statements into one psql session with a heredoc: `docker exec -i rm1 psql -U postgres <<'SQL'` then BEGIN; the UPDATE; PREPARE TRANSACTION 'xfer'; then SQL on its own line."
  - "The global id must be the same string on both servers -- use 'xfer' on each."
  - "COMMIT PREPARED 'xfer' can run from a plain `docker exec rm1 psql -U postgres -c` ; it does not need the session that prepared it."
  - "Check your work with `docker exec rm1 psql -U postgres -tAc \"select count(*) from pg_prepared_xacts\"` -- it should be 0 after you commit."
checks:
  - name: "alice was debited to 50 on rm1"
    run: wait-for "docker exec rm1 pg_isready -U postgres" --timeout 30 >/dev/null && docker exec rm1 psql -U postgres -tAc "select balance from accounts where name='alice'"
    expect: "50"
  - name: "bob was credited to 50 on rm2"
    run: wait-for "docker exec rm2 pg_isready -U postgres" --timeout 30 >/dev/null && docker exec rm2 psql -U postgres -tAc "select balance from accounts where name='bob'"
    expect: "50"
  - name: "no prepared transaction is left dangling on rm1"
    run: docker exec rm1 psql -U postgres -tAc "select count(*) from pg_prepared_xacts"
    expect: "0"
  - name: "no prepared transaction is left dangling on rm2"
    run: docker exec rm2 psql -U postgres -tAc "select count(*) from pg_prepared_xacts"
    expect: "0"
setup: |
  docker rm -f rm1 rm2 >/dev/null 2>&1
  docker run -d --name rm1 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10 >/dev/null
  docker run -d --name rm2 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10 >/dev/null
  wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60
  wait-for "docker exec rm2 pg_isready -U postgres" --timeout 60
  docker exec rm1 psql -U postgres -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);" >/dev/null
  docker exec rm2 psql -U postgres -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('bob', 0);" >/dev/null
solution: |
  docker exec -i rm1 psql -U postgres <<'SQL'
  BEGIN;
  UPDATE accounts SET balance = balance - 50 WHERE name = 'alice';
  PREPARE TRANSACTION 'xfer';
  SQL
  docker exec -i rm2 psql -U postgres <<'SQL'
  BEGIN;
  UPDATE accounts SET balance = balance + 50 WHERE name = 'bob';
  PREPARE TRANSACTION 'xfer';
  SQL
  docker exec rm1 psql -U postgres -c "COMMIT PREPARED 'xfer'"
  docker exec rm2 psql -U postgres -c "COMMIT PREPARED 'xfer'"
```
