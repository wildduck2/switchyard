---
id: the-coordinator-fails
title: "The coordinator fails"
summary: "In the happy path the in-doubt window is milliseconds wide and nobody notices it. This lesson stops time inside that window: the participants have voted yes and the coordinator dies before it sends the decision. The prepared transactions do not roll back, they do not commit, and they do not time out. They sit there holding their locks, and any other transaction that touches the same rows blocks behind them. You reproduce it with two PostgreSQL resource managers, kill the coordinator, and prove the locks are still held after a full restart of the participant."
minutes: 32
objectives:
  - "Reproduce the state where participants have prepared and the coordinator is gone before deciding"
  - "Show the in-doubt transaction holds its locks and blocks an unrelated writer on the same row"
  - "Prove the prepared state is durable: it survives a restart of the participant and still blocks"
  - "Capture the blocked outcome as evidence and assert the invariant rather than racing a live lock wait"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Consistency and Consensus (Coordinator Failure)"
    url: https://dataintensive.net/
  - title: "PostgreSQL ROLLBACK PREPARED"
    url: https://www.postgresql.org/docs/17/sql-rollback-prepared.html
resources:
  - title: "PostgreSQL lock_timeout"
    url: https://www.postgresql.org/docs/17/runtime-config-client.html
    kind: reference
    note: "Used here to turn an unbounded lock wait into a prompt, provable error."
---

The previous lesson left one sentence hanging: as long as the coordinator is alive and reachable, the
in-doubt wait is milliseconds. Here we make the coordinator not alive. Everything about the protocol
is the same -- same prepare, same yes votes -- except that the decision never arrives, and we get to
see what "in doubt" actually costs when the doubt does not resolve.

Recall the exact moment. Both participants have answered yes to prepare. Each has made its change
durable, is holding every lock the transaction took, and has given up the right to abort on its own.
The outcome is now entirely in the coordinator's hands. If the coordinator dies right here -- before
it has written or sent its decision -- there is no one left who is allowed to decide.

```mermaid
sequenceDiagram
    participant C as Coordinator
    participant A as Participant A
    participant B as Participant B
    C->>A: prepare
    C->>B: prepare
    A-->>C: yes (locked, in doubt)
    B-->>C: yes (locked, in doubt)
    Note over C: coordinator crashes here
    Note over A,B: no decision ever arrives
    A--xA: still holding locks
    B--xB: still holding locks
```

A participant cannot rescue itself, and it is worth being precise about why. It voted yes, so it may
not abort -- some other participant might have voted yes too and be about to commit, and if this one
aborted the group would split. It has no decision in hand, so it may not commit -- some other
participant might have voted no, and committing would split the group the other way. The only safe
action is to wait for the coordinator to tell it which happened. That wait has no upper bound, because
the coordinator is dead. The participant is stuck, and it stays stuck holding locks.

## Reproducing the stuck state

Set up the two resource managers again, with one account each and a prepared transaction enabled
server.

```console runnable
$ docker run -d --name rm1 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10
0865ae85131a9dc2c641bb1f05b0ec162b31f0ba1ba4924b34e70eb503db6227
$ docker run -d --name rm2 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17-alpine -c max_prepared_transactions=10
8fe8d69e817d81073b3f2db8bfec549a75916c4268286f33ddd2c0ddfbae4353
$ wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60
$ wait-for "docker exec rm2 pg_isready -U postgres" --timeout 60
$ docker exec rm1 psql -U postgres -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('alice', 100);"
CREATE TABLE
INSERT 0 1
$ docker exec rm2 psql -U postgres -c "CREATE TABLE accounts (name text primary key, balance int); INSERT INTO accounts VALUES ('bob', 0);"
CREATE TABLE
INSERT 0 1
```

Run phase one on both. Both vote yes, both are now in doubt:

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

Now the coordinator crashes. In our setup the coordinator is the orchestrating client, not a database,
and it has sent no `COMMIT PREPARED` yet. We model its death simply: the decision command never runs.
The prepared transactions are left exactly as they are, and `pg_prepared_xacts` proves they are still
pending on both servers:

```console runnable
$ docker exec rm1 psql -U postgres -tAc "select gid from pg_prepared_xacts"
xfer1
$ docker exec rm2 psql -U postgres -tAc "select gid from pg_prepared_xacts"
xfer1
```

### The locks are real, and they block

The in-doubt transaction on `rm1` updated Alice's row, so it holds a row lock on Alice. Any other
transaction that tries to write Alice now has to wait behind a transaction that will never finish. We
do not want to wait forever to prove this, so we set `lock_timeout` and let the writer give up loudly.
The error is the proof: it did not fail because Alice is missing or the value is wrong, it failed
because it could not get the lock in time.

```console runnable
$ docker exec rm1 psql -U postgres -c "SET lock_timeout = '3s'; UPDATE accounts SET balance = balance + 1 WHERE name = 'alice';"
ERROR:  canceling statement due to lock timeout
CONTEXT:  while updating tuple (0,1) in relation "accounts"
SET
```

That `canceling statement due to lock timeout` is a healthy database refusing to wait on a dead
transaction. There is nothing wrong with `rm1` -- it will serve any row except the one the prepared
transaction has pinned. A row, or a table, or whatever the stuck transaction happened to touch, is now
unavailable for writes to everyone, indefinitely, because one coordinator process went away at the
wrong instant.

### Durability makes it worse, not better

You might hope a restart clears the jam. It does the opposite. The whole point of the prepare vote was
that the participant can honour it across a crash, so the prepared transaction is written to durable
storage and comes back after a restart, locks and all. Restart `rm1` and look again:

```console runnable
$ docker restart rm1
rm1
$ wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60
$ docker exec rm1 psql -U postgres -tAc "select gid from pg_prepared_xacts"
xfer1
```

The transaction `xfer1` is still there after a full restart, and the lock is still held. This is not a
bug you can clear by bouncing the service; it is the protocol keeping its promise. The participant
said "I can still commit this after a crash", and it meant it. The only way out is an explicit
decision -- `COMMIT PREPARED` or `ROLLBACK PREPARED` -- made by someone who knows what the dead
coordinator intended. Deciding that correctly, and who is even allowed to decide it, is the subject of
the next lesson.

For now, clean up by hand the way a cornered operator would, picking abort because the transfer never
completed:

```console runnable
$ docker exec rm1 psql -U postgres -c "ROLLBACK PREPARED 'xfer1'"
ROLLBACK PREPARED
$ docker exec rm2 psql -U postgres -c "ROLLBACK PREPARED 'xfer1'"
ROLLBACK PREPARED
$ docker rm -f rm1 rm2
rm1
rm2
```

## Why capture instead of watch

Whether the blocked writer has given up *yet* depends on the exact instant you look relative to the
three-second timeout -- a live check that peeked at the lock wait would pass or fail on timing. So the
practice task uses the course's evidence contract: it runs the blocked write, captures the outcome the
instant it resolves as one line in `/tmp/evidence.jsonl` with `cap`, and then asserts the stable
invariant with `assert-evidence`. The record does not move even though the moment it recorded was a
race. The other facts here -- that `pg_prepared_xacts` still has a row after the coordinator is gone
and after a restart -- are not transient at all; they are standing invariants, so the task asserts
them directly.

```task
id: xcf-stuck-in-doubt
title: "Kill the coordinator and show the lock is stuck"
goal: |
  Two PostgreSQL resource managers are running, `rm1` (account `alice`, balance 100) and `rm2`
  (account `bob`, balance 0), both with prepared transactions enabled and nothing prepared yet.

  Drive phase one, let the coordinator die before deciding, and prove the participant is stuck:

  1. On `rm1`, inside a transaction, debit alice by 50 and `PREPARE TRANSACTION 'xfer'`. Do the
     matching credit and prepare on `rm2`. Both have now voted yes.
  2. The coordinator dies here -- you send no decision. Leave both prepared.
  3. Show the lock is held: on `rm1`, set `lock_timeout` to 3s and try to UPDATE alice. It will fail
     with a lock timeout. Capture the outcome as event `blocked` with field `ok=1` when the write was
     blocked (the statement failed), or `ok=0` if it unexpectedly succeeded.
  4. Restart `rm1`, wait for it to come back, and leave the prepared transaction in place -- do not
     resolve it.

  The grader checks that the blocked write was recorded, and that the in-doubt transaction is still
  pending on both servers, including across the restart of `rm1`.
hints:
  - "Prepare each half with a heredoc: `docker exec -i rm1 psql -U postgres <<'SQL'` ... `SQL`, using the global id 'xfer' on both servers."
  - "`docker exec rm1 psql -U postgres -c \"SET lock_timeout='3s'; UPDATE accounts SET balance=balance+1 WHERE name='alice';\"` fails when the lock is held; wrap it: `... && cap blocked ok=0 || cap blocked ok=1` so a failure records ok=1."
  - "`docker restart rm1` then `wait-for \"docker exec rm1 pg_isready -U postgres\" --timeout 60` before you check anything."
  - "Do NOT run COMMIT PREPARED or ROLLBACK PREPARED -- the point is that it stays stuck."
checks:
  - name: "the unrelated writer was blocked by the in-doubt lock"
    run: assert-evidence blocked --where ok=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "rm1 still has the prepared transaction after its restart"
    run: wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60 >/dev/null && docker exec rm1 psql -U postgres -tAc "select count(*) from pg_prepared_xacts"
    expect: "1"
  - name: "rm2 still has the prepared transaction"
    run: docker exec rm2 psql -U postgres -tAc "select count(*) from pg_prepared_xacts"
    expect: "1"
setup: |
  : > /tmp/evidence.jsonl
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
  docker exec rm1 psql -U postgres -c "SET lock_timeout='3s'; UPDATE accounts SET balance=balance+1 WHERE name='alice';" && cap blocked ok=0 || cap blocked ok=1
  docker restart rm1
  wait-for "docker exec rm1 pg_isready -U postgres" --timeout 60
```

A clean crash of a participant is survivable -- it comes back, finds its prepared transactions, and
asks the coordinator what to do. A crash of the coordinator inside the in-doubt window is the case
2PC cannot ride out on its own, because the one component allowed to decide is the one that is gone.
The next lesson explains why no amount of cleverness among the surviving participants fixes this, and
what consensus changes about it.

```quiz
id: cf-who-decides
question: "The coordinator dies after both participants voted yes but before sending the decision. Why can't the participants agree among themselves to commit?"
options:
  - text: "A participant that voted yes may not abort (another may be about to commit) and has no decision so may not commit (another may have voted no); only the coordinator saw all the votes, and it is gone"
    correct: true
  - text: "Participants have no network path to each other, only to the coordinator"
    correct: false
  - text: "They could, but PostgreSQL forbids COMMIT PREPARED from a session other than the one that prepared"
    correct: false
  - text: "The prepared transactions were rolled back automatically when the coordinator's connection dropped"
    correct: false
explain: "Each surviving participant is boxed in: having voted yes it cannot unilaterally abort, because some other participant might commit and split the group; and without the decision it cannot commit, because some other participant might have voted no. The decision required knowing every vote, which only the coordinator did. With the coordinator gone, no survivor holds enough information to choose safely, so the correct action is to keep waiting -- and that wait is what blocks. (COMMIT PREPARED can in fact run from any session; the obstacle is knowledge, not permission.)"
```

```quiz
id: cf-restart
question: "You restart the participant whose prepared transaction is stuck. What happens to the in-doubt transaction and its locks?"
options:
  - text: "They come back exactly as they were -- the prepared state is durable by design, so the transaction is still pending and still holding its locks after the restart"
    correct: true
  - text: "The restart rolls the prepared transaction back and releases the locks, clearing the jam"
    correct: false
  - text: "The restart commits the prepared transaction, since recovery always rolls forward"
    correct: false
  - text: "The locks are released but the prepared transaction remains, so other writers can proceed"
    correct: false
explain: "The prepare vote's entire meaning is 'I can still commit this after a crash', so the participant forced the prepared transaction to durable storage and reinstates it -- locks included -- on restart. Bouncing the service does not help and cannot help; keeping the transaction alive across the crash is the protocol working correctly. The only exit is an explicit COMMIT PREPARED or ROLLBACK PREPARED from someone who can reconstruct what the dead coordinator intended."
```

```quiz
id: cf-blast-radius
question: "While the coordinator is dead, an application tries to update a different account on the same participant and it also hangs. What is the most likely reason?"
options:
  - text: "That update touches a row (or other object) locked by the in-doubt transaction, so it waits behind a transaction that will never complete until the in-doubt state is resolved"
    correct: true
  - text: "The whole server is down because one prepared transaction crashes PostgreSQL"
    correct: false
  - text: "Prepared transactions take a global write lock on the entire database"
    correct: false
  - text: "The application is misconfigured and cannot reach the server"
    correct: false
explain: "The in-doubt transaction holds exactly the locks its statements took -- the rows it wrote, and any index or table-level locks those writes implied. Anything that needs to conflict with those locks waits, potentially forever, while unrelated rows are served normally. That is the blast radius of a coordinator failure: not the whole server, but every operation that collides with the pinned data, stalled until an operator or a recovery process resolves the prepared transaction."
```
