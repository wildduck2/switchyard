---
id: a-consistent-snapshot
title: "A consistent snapshot"
summary: "Snapshot isolation is the single most useful isolation level you will meet, and the idea behind it is small: every transaction reads from a frozen picture of the database taken the moment it began, and no commit made by anyone else after that moment is ever visible to it. This lesson builds the picture from the anomaly it exists to kill -- read skew, where a transaction that reads a value, then reads a second value after someone commits in between, sees a pair that never existed together. You reproduce read skew on a real Postgres under READ COMMITTED, then switch the same interleaving to REPEATABLE READ and watch it vanish, with the reader's two reads agreeing because they came from one snapshot while a transfer committed around it."
minutes: 30
objectives:
  - "Define snapshot isolation: every read in a transaction comes from one consistent snapshot fixed at the transaction's start"
  - "Name the anomaly it removes -- read skew (a non-repeatable read across a straddling commit) -- and say why it is a correctness bug, not a staleness annoyance"
  - Reproduce read skew under READ COMMITTED where a reader's two reads straddle a committed transfer and sum to an impossible total
  - Switch the same interleaving to REPEATABLE READ and show the reader sees a frozen snapshot while the transfer commits around it
  - "Explain the property that makes snapshots cheap: readers never block writers and writers never block readers"
  - Capture each observer's view as evidence and assert the invariant on the capture rather than on the live interleaving
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "A Critique of ANSI SQL Isolation Levels (Berenson, Bernstein, Gray, Melton, O'Neil, O'Neil)"
    url: https://www.microsoft.com/en-us/research/publication/a-critique-of-ansi-sql-isolation-levels/
    kind: reference
    note: "The paper that named snapshot isolation and showed the ANSI levels do not describe it."
  - title: "PostgreSQL: Multiversion Concurrency Control intro"
    url: https://www.postgresql.org/docs/17/mvcc-intro.html
    kind: reference
---

The previous module was a tour of what weak isolation lets slip through: dirty reads, lost updates,
read skew, write skew. This module is the first strong answer to most of that list, and it is strong
in a way that costs almost nothing to read against, which is why it is the default or near-default in
most databases you will touch. The idea is called **snapshot isolation**, and once you hold it the
behaviour of Postgres, Oracle, SQL Server's snapshot mode, MySQL's InnoDB and half the distributed
stores stops being a pile of special cases and becomes one rule.

The rule: **a transaction sees the database as it was at a single instant -- the instant it
started -- and nothing committed by anyone else after that instant is ever visible to it.** Every
`SELECT` the transaction runs, whether it is the first or the fortieth, reads from that one frozen
picture. Other transactions commit while yours runs; their changes land in the database; your
transaction does not see any of them. It reads its snapshot, start to finish, as if it had the
database to itself.

That sounds like a convenience -- consistent reports, a backup that is not a smear of a hundred
different moments -- and it is. But it is first a correctness fix, and to see why you have to meet
the bug it removes.

## The bug: read skew

Read skew is what happens when a transaction reads one value, something commits, and then the
transaction reads a second value that is now inconsistent with the first. Neither read is wrong on
its own. The pair is wrong, because the two halves describe two different moments, and nothing in the
database ever looked like the pair together.

The canonical shape is money moving between two accounts. Alice has 500 in checking and 500 in
savings; the invariant everyone relies on is that her total is 1000. A transfer moves 100 from
checking to savings -- it debits one and credits the other in a single transaction, so the total is
1000 before it and 1000 after it. Now a reader comes along and reads the two accounts in two separate
queries, and the transfer commits in the gap between them:

```mermaid
sequenceDiagram
  participant R as Reader (two reads)
  participant DB as Database
  participant T as Transfer (one commit)
  R->>DB: read checking
  DB-->>R: 500
  T->>DB: checking -= 100, savings += 100, COMMIT
  R->>DB: read savings
  DB-->>R: 600
  Note over R: reader adds 500 + 600 = 1100
```

The reader read checking before the transfer (500) and savings after it (600) and concluded Alice
has 1100. She never had 1100. The database never held 1100. The number is an artefact of reading two
moments and pretending they were one. Had the reader instead read checking after and savings before,
it would have seen 400 and 500 and concluded 900 -- money vanished. Either way the reader has
observed a state that never existed, and if it is a nightly reconciliation job or a balance shown to
a customer or a backup, it has recorded a lie.

This is worse than staleness. A stale read gives you an old but *real* state -- the database did look
like that, a moment ago. Read skew gives you a state that is not old and not current and not real:
a Frankenstein stitched from two instants. You cannot defend against it by reading faster or by
accepting that data is a little behind, because the problem is not lag, it is the lack of a single
point in time that both reads share.

## Reproduce it under READ COMMITTED

READ COMMITTED -- the default isolation level in Postgres -- takes a **fresh** snapshot for every
statement. Each query sees everything committed up to the moment that query began. That is enough to
keep you from reading uncommitted garbage (no dirty reads), and it is not enough to keep two queries
in one transaction agreeing with each other. Let us watch it fail.

Everything runs as a container on your one sandbox box. Start a Postgres and give it the two
accounts. `POSTGRES_HOST_AUTH_METHOD=trust` lets us connect without a password, which is a lab
shortcut and never a production setting:

```console runnable
$ docker run -d --name pg_snap \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
ca1952b23225b430167b2ee8308f06be1f453c5e5d10ad703b4587f373feda3a
$ wait-for --timeout 60 -- docker exec pg_snap pg_isready -U postgres -q
```

```console runnable
$ docker exec pg_snap psql -U postgres -c \
    "CREATE TABLE accounts (id int PRIMARY KEY, balance int); INSERT INTO accounts VALUES (1, 500), (2, 500)"
CREATE TABLE
INSERT 0 2
```

Now run the reader as a background transaction that reads checking, pauses, and reads savings, and
commit the transfer into the gap. The pause is not how we synchronise -- a fixed sleep is a bet on
timing. We synchronise by waiting for the reader to actually be sitting in its transaction (Postgres
reports it as `idle in transaction`) before we run the transfer, so the transfer is guaranteed to
land between the two reads:

```console runnable
$ ( (printf "BEGIN ISOLATION LEVEL READ COMMITTED;\nSELECT balance FROM accounts WHERE id = 1;\n"; sleep 6; printf "SELECT balance FROM accounts WHERE id = 2;\nCOMMIT;\n") | docker exec -i pg_snap psql -U postgres -tA > /tmp/rc.log 2>&1 ) &
[1] 47946
$ until docker exec pg_snap psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
$ docker exec pg_snap psql -U postgres -c "UPDATE accounts SET balance = balance - 100 WHERE id = 1; UPDATE accounts SET balance = balance + 100 WHERE id = 2"
UPDATE 1
UPDATE 1
```

The transfer is one transaction, so it is atomic: the total stayed 1000 throughout. Read the
reader's log:

```console runnable
$ wait; cat /tmp/rc.log
[1]+  Done                       ( ( printf "BEGIN ISOLATION LEVEL READ COMMITTED;\nSELECT balance FROM accounts WHERE id = 1;\n"; sleep 6; printf "SELECT balance FROM accounts WHERE id = 2;\nCOMMIT;\n" ) | docker exec -i pg_snap psql -U postgres -tA > /tmp/rc.log 2>&1 )
BEGIN
500
600
COMMIT
```

The reader printed `500` then `600`. It read checking before the debit and savings after the credit,
and its own two numbers add to 1100 -- a total Alice never had. The database is fine; its sum is
exactly 1000:

```console runnable
$ docker exec pg_snap psql -U postgres -tAc "SELECT sum(balance) FROM accounts"
1000
```

The bug is entirely in the reader. READ COMMITTED gave each of its two statements a correct,
up-to-the-moment answer, and the two moments were different, so the answers do not belong together.

## The same interleaving under REPEATABLE READ

Now change one word. `REPEATABLE READ` in Postgres *is* snapshot isolation (the SQL standard's name
and the real behaviour do not line up, which the Berenson paper is about; Postgres gives you the
stronger thing under the standard's name). It takes **one** snapshot at the transaction's first query
and every later read in the transaction uses it. Reset the balances and run the identical
interleaving:

```console runnable
$ docker exec pg_snap psql -U postgres -c "UPDATE accounts SET balance = 500"
UPDATE 2
$ ( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT balance FROM accounts WHERE id = 1;\n"; sleep 6; printf "SELECT balance FROM accounts WHERE id = 2;\nCOMMIT;\n") | docker exec -i pg_snap psql -U postgres -tA > /tmp/rr.log 2>&1 ) &
[1] 48149
$ until docker exec pg_snap psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
$ docker exec pg_snap psql -U postgres -c "UPDATE accounts SET balance = balance - 100 WHERE id = 1; UPDATE accounts SET balance = balance + 100 WHERE id = 2"
UPDATE 1
UPDATE 1
```

```console runnable
$ wait; cat /tmp/rr.log
[1]+  Done                       ( ( printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT balance FROM accounts WHERE id = 1;\n"; sleep 6; printf "SELECT balance FROM accounts WHERE id = 2;\nCOMMIT;\n" ) | docker exec -i pg_snap psql -U postgres -tA > /tmp/rr.log 2>&1 )
BEGIN
500
500
COMMIT
```

`500` and `500`. The transfer committed in the gap exactly as before -- and the reader did not see it,
because the reader's snapshot was fixed before the transfer existed. Its two reads sum to 1000, which
is a total Alice really had: the one that was true at the instant the reader started. The commit is
not lost; it is in the database, and the next transaction to start will see it. It is simply not in
*this* reader's world.

That is the whole of snapshot isolation. A transaction reads one coherent instant of the database.
Reports add up. Backups are a single point in time. A query that joins six tables describes one moment
rather than six. You did nothing but name the level, and the Frankenstein read became impossible.

## Why it is nearly free

The property that makes snapshot isolation practical, and the reason it displaced lock-based reading
almost everywhere, is this: **readers never block writers, and writers never block readers.** The
reader above held its snapshot across a six-second pause and the transfer committed straight through
it -- no waiting, no lock, no contention. The reader is looking at an old version of each row that the
database keeps around precisely so that readers do not have to be stopped. (How those old versions are
stored and chosen is the next lesson; it is called multi-version concurrency control, and it is the
machinery under everything you just saw.)

Contrast the old way, two-phase locking, where a reader takes a shared lock on every row it reads and
a writer must wait for all readers to let go. There, a long report freezes every writer touching its
tables, and a long write freezes every reader. Snapshot isolation breaks that coupling by keeping
multiple versions, so the reader and the writer each get their own and neither waits. It is a trade:
you pay in storage (old versions pile up until they can be cleaned) and you accept that reads can be
a snapshot behind. For reads, that trade is almost always worth it.

```mermaid
flowchart TB
  B[Transaction begins] --> S["Snapshot fixed:<br/>everything committed so far is visible"]
  S --> R1[First read: from snapshot]
  S --> R2[Later reads: same snapshot]
  C["Other transactions commit<br/>after the snapshot"] -.->|invisible to this transaction| S
  R1 --> E[All reads describe one instant]
  R2 --> E
```

## Capture the view, then assert on it

The interleaving above is timing-sensitive by nature: whether a given read falls before or after the
transfer depends on the exact instant it runs. We removed the race in the demo by synchronising on
`idle in transaction` rather than on a sleep, but the result each observer saw is still a transient
thing. So the practice task records it the way every lab in this course records transient facts: it
**captures** each observer's computed total to `/tmp/evidence.jsonl` with `cap` as it happens, and
then asserts the **invariant** over the captured evidence with `assert-evidence`. The record does not
move even though the moment it recorded was fleeting, and the grader reads the record, never the
live interleaving.

The invariant is exactly the point of the lesson: the READ COMMITTED observer recorded an impossible
total, and the REPEATABLE READ observer recorded the real one, while the database's own sum was 1000
the entire time.

```task
id: si-read-skew-lab
title: "Read skew, and the snapshot that kills it"
goal: |
  The setup has started a Postgres container `pg_snap` with a table `accounts (id int primary key,
  balance int)` holding `(1, 500)` and `(2, 500)` -- Alice's checking and savings, total 1000. It has
  truncated /tmp/evidence.jsonl.

  Reproduce read skew, then show snapshot isolation removing it, and capture what each observer saw.

  1. Run a READ COMMITTED reader transaction that reads the balance of id 1, pauses, then reads the
     balance of id 2. While it is paused between the two reads, commit a transfer of 100 from id 1 to
     id 2 (debit id 1, credit id 2, in one transaction). Add the reader's two balances together and
     capture the event `rc_total` with field `total=<that sum>`.
  2. Reset both balances to 500. Do the identical interleaving again, but with the reader at
     REPEATABLE READ. Add its two balances together and capture `rr_total` with field
     `total=<that sum>`.

  Synchronise on the reader being `idle in transaction` before you run each transfer, so the transfer
  lands between the reader's two reads -- do not rely on the length of a sleep. The result each reader
  computed is transient, so capture it to evidence with `cap` rather than letting a check race the
  live interleaving.
folder: /home/learner/lab
hints:
  - "Background the reader as `( (printf \"BEGIN ...;\\nSELECT ...;\\n\"; sleep 6; printf \"SELECT ...;\\nCOMMIT;\\n\") | docker exec -i pg_snap psql -U postgres -tA > /tmp/rc.log 2>&1 ) &` then `wait` after the transfer."
  - "Poll with `until docker exec pg_snap psql -U postgres -tAc \"SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'\" | grep -qx 1; do sleep 0.1; done` before the transfer."
  - "The log holds BEGIN, the two balances on their own lines, and COMMIT; `awk '/^[0-9]+$/{s+=$1} END{print s}' /tmp/rc.log` sums just the numbers."
  - "`cap rc_total total=1100` appends one JSON line; `assert-evidence rc_total --where total=1100` reads it back."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg_snap >/dev/null 2>&1
  docker run -d --name pg_snap -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg_snap pg_isready -U postgres -q
  docker exec pg_snap psql -U postgres -c "CREATE TABLE accounts (id int PRIMARY KEY, balance int); INSERT INTO accounts VALUES (1, 500), (2, 500)" >/dev/null
checks:
  - name: "the READ COMMITTED reader recorded an impossible total (1100)"
    run: assert-evidence rc_total --where total=1100 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the REPEATABLE READ reader recorded the real total (1000)"
    run: assert-evidence rr_total --where total=1000 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the database's own sum was 1000 the whole time"
    run: docker exec pg_snap psql -U postgres -tAc "SELECT sum(balance) FROM accounts"
    expect: "1000"
    within: 20
solution: |
  ( (printf "BEGIN ISOLATION LEVEL READ COMMITTED;\nSELECT balance FROM accounts WHERE id = 1;\n"; sleep 6; printf "SELECT balance FROM accounts WHERE id = 2;\nCOMMIT;\n") | docker exec -i pg_snap psql -U postgres -tA > /tmp/rc.log 2>&1 ) &
  until docker exec pg_snap psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  docker exec pg_snap psql -U postgres -c "UPDATE accounts SET balance = balance - 100 WHERE id = 1; UPDATE accounts SET balance = balance + 100 WHERE id = 2" >/dev/null
  wait
  RC=$(awk '/^[0-9]+$/{s+=$1} END{print s}' /tmp/rc.log)
  cap rc_total total=$RC
  docker exec pg_snap psql -U postgres -c "UPDATE accounts SET balance = 500" >/dev/null
  ( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT balance FROM accounts WHERE id = 1;\n"; sleep 6; printf "SELECT balance FROM accounts WHERE id = 2;\nCOMMIT;\n") | docker exec -i pg_snap psql -U postgres -tA > /tmp/rr.log 2>&1 ) &
  until docker exec pg_snap psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  docker exec pg_snap psql -U postgres -c "UPDATE accounts SET balance = balance - 100 WHERE id = 1; UPDATE accounts SET balance = balance + 100 WHERE id = 2" >/dev/null
  wait
  RR=$(awk '/^[0-9]+$/{s+=$1} END{print s}' /tmp/rr.log)
  cap rr_total total=$RR
```

Tear the container down so the next lesson starts clean:

```console runnable
$ docker rm -f pg_snap
pg_snap
```

Snapshot isolation is one sentence -- a transaction reads one frozen instant of the database -- and
it dissolves a whole class of bugs that come from reading more than one moment and pretending they
were the same. It does it cheaply, because the database keeps old row versions so readers never have
to block writers. The next lesson opens up those versions and shows exactly how the database decides,
for any given row, which version your snapshot is allowed to see.

```quiz
id: si-what-it-is
question: "What does snapshot isolation guarantee a transaction about what it reads?"
options:
  - text: "Every read in the transaction comes from one consistent snapshot fixed when the transaction started; commits made by others after that point are invisible to it"
    correct: true
  - text: "Every read returns the most recently committed value as of that individual statement, so two reads can differ if someone commits between them"
    correct: false
  - text: "Reads block any concurrent writer to the same row until the transaction commits, guaranteeing nobody changes what it read"
    correct: false
  - text: "The transaction sees its own uncommitted writes and everyone else's uncommitted writes, so all transactions share one live view"
    correct: false
explain: "Snapshot isolation fixes a single instant at the transaction's start and serves every read from it. Other transactions keep committing and those changes land in the database, but this transaction never sees them -- it reads one coherent point in time from first query to last. The second option describes READ COMMITTED, which takes a fresh snapshot per statement and so permits read skew. The third describes lock-based reading, which snapshot isolation exists to avoid. The fourth is read-uncommitted chaos."
```

```quiz
id: si-read-skew
question: "A reader reads Alice's checking (500), a transfer of 100 from checking to savings commits, and the reader then reads savings (600) and reports a total of 1100. What kind of error is this, and why is it worse than a stale read?"
options:
  - text: "Read skew -- the two reads describe two different instants, so the pair is a state that never existed; a stale read at least returns a real past state, while this returns a total Alice never had"
    correct: true
  - text: "A dirty read -- the reader saw the transfer's uncommitted changes before it committed"
    correct: false
  - text: "A lost update -- the transfer overwrote the reader's value"
    correct: false
  - text: "Nothing is wrong; 1100 is a valid temporary total during a transfer"
    correct: false
explain: "The transfer is atomic, so the database's total was 1000 before it and 1000 after it -- it was never 1100. The reader read checking before the debit and savings after the credit, stitching two instants into one answer that describes no real state. A stale read is merely old: the database did look like that a moment ago. Read skew is a value that was never true, which is why it corrupts reports, reconciliations and backups rather than just lagging them. It is not a dirty read (nothing uncommitted was seen) and not a lost update (nothing was overwritten)."
```

```quiz
id: si-rc-vs-rr
question: "Why does the identical interleaving produce read skew under READ COMMITTED but not under REPEATABLE READ in Postgres?"
options:
  - text: "READ COMMITTED takes a fresh snapshot for each statement, so the second read sees the committed transfer; REPEATABLE READ fixes one snapshot at the first query and every later read uses it, so the transfer is invisible"
    correct: true
  - text: "REPEATABLE READ locks the rows the reader touched so the transfer cannot commit until the reader finishes"
    correct: false
  - text: "READ COMMITTED allows dirty reads and REPEATABLE READ does not, which is the only difference between them"
    correct: false
  - text: "REPEATABLE READ runs the two reads as a single atomic statement, so there is no gap for a commit to land in"
    correct: false
explain: "The levels differ in snapshot scope. READ COMMITTED re-snapshots per statement, so each query is individually current and two queries can straddle a commit. REPEATABLE READ snapshots once, at the first query, and reuses that frozen view for the whole transaction, so a commit landing in the gap is simply not in the reader's world. No locking is involved -- the reader never blocked the transfer and the transfer never blocked the reader; the reader just read older row versions. Both levels forbid dirty reads, so that is not the distinction, and REPEATABLE READ does not merge statements."
```

```quiz
id: si-no-block
question: "During the REPEATABLE READ demo the reader held its snapshot across a six-second pause while a transfer committed straight through it, with no waiting on either side. What property is that, and what does it cost?"
options:
  - text: "Readers never block writers and writers never block readers, because each reads its own row version; the cost is storage for old versions and the acceptance that a read may be a snapshot behind"
    correct: true
  - text: "Readers and writers share one lock queue, so the lack of waiting means the demo had no concurrency"
    correct: false
  - text: "The writer was blocked but the six-second pause hid it, so there is no real non-blocking property"
    correct: false
  - text: "There is no cost; snapshot isolation is strictly better than locking in every dimension"
    correct: false
explain: "Keeping multiple versions of each row lets a reader see an old version while a writer creates a new one, so neither has to wait for the other -- the coupling that two-phase locking imposes (a reader's shared lock blocks writers, a writer's exclusive lock blocks readers) is broken. It is not free: old versions accumulate until the database can prove no snapshot still needs them and reclaims the space, and a reader by definition sees the instant it started, not the live present. For reads that trade is almost always worth it, which is why snapshot isolation displaced lock-based reading nearly everywhere."
```

```mistakes
- mistake: "Treating read skew as a staleness problem and trying to fix it by reading fresher data"
  fix: "The problem is not that the data is old, it is that the two reads come from two different instants. Reading faster or more recently still lets a commit land between your reads. The fix is a single snapshot shared by all the reads -- REPEATABLE READ (snapshot isolation) -- so every read in the transaction describes one point in time."
- mistake: "Assuming Postgres READ COMMITTED gives one consistent view per transaction because it forbids dirty reads"
  fix: "READ COMMITTED takes a new snapshot for every statement. It forbids reading uncommitted data, but two statements in the same transaction can still straddle someone else's commit and disagree. If a transaction runs more than one query and expects them to add up, it needs REPEATABLE READ."
- mistake: "Expecting a committed transfer to be lost because a snapshot reader did not see it"
  fix: "The commit is durable and in the database; the reader's snapshot simply predates it. The very next transaction to start sees the new values. Snapshot isolation hides later commits from the current reader, it does not discard them."
- mistake: "Thinking snapshot isolation blocks writers while a long read runs"
  fix: "It is the opposite: readers and writers do not block each other at all, because each works on its own row version. The price of that is storage for the old versions and the fact that your read reflects the instant your transaction began, not the live present."
```
