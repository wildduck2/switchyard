---
id: how-mvcc-works
title: "How MVCC works"
summary: "Snapshot isolation is a promise; multi-version concurrency control is how the promise is kept. Instead of overwriting a row, the database writes a new version of it and leaves the old one in place, each version stamped with the transaction that created it and the transaction that superseded it. A snapshot is then just a rule for deciding, version by version, which one a transaction is allowed to see. This lesson reads those stamps on a real Postgres -- the xmin and xmax system columns -- watches an UPDATE create a second version rather than change the first, reads the snapshot's own structure with pg_current_snapshot(), and proves the visibility rule directly: a row version committed by a transaction that is 'in the future' relative to your snapshot is invisible to you, which pg_visible_in_snapshot confirms as a boolean."
minutes: 34
objectives:
  - "Explain the core MVCC move: a write creates a new row version and leaves the old one, rather than overwriting in place"
  - "Read the version stamps Postgres exposes: xmin (the transaction that created a version) and xmax (the transaction that superseded or deleted it)"
  - Watch an UPDATE produce a new physical tuple with a new xmin and ctid while the old version lives on for older snapshots
  - "Read a snapshot's structure with pg_current_snapshot() as xmin:xmax:xip_list, and say what each part means"
  - "State the visibility rule: a version is visible if its creating transaction is committed and in the snapshot's past, and no visible transaction has superseded it"
  - Prove the rule with pg_visible_in_snapshot, showing a later-committed transaction's id is not visible in an earlier snapshot
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Chapter 8)"
    url: https://dataintensive.net/
  - title: "PostgreSQL: Transaction Isolation"
    url: https://www.postgresql.org/docs/17/transaction-iso.html
resources:
  - title: "PostgreSQL: System Columns (ctid, xmin, xmax, cmin, cmax)"
    url: https://www.postgresql.org/docs/17/ddl-system-columns.html
    kind: reference
  - title: "PostgreSQL: Transaction ID and snapshot information functions"
    url: https://www.postgresql.org/docs/17/functions-info.html
    kind: reference
  - title: "PostgreSQL: Concurrency Control (MVCC)"
    url: https://www.postgresql.org/docs/17/mvcc.html
    kind: reference
---

The last lesson handed you snapshot isolation as a promise: your transaction reads one frozen instant
of the database. A promise like that raises an immediate mechanical question. If someone updates a row
after your snapshot and you still have to read the old value, where does the old value *live*? It
cannot be overwritten, because you still need it. It cannot be copied into some private area for you,
because a hundred other transactions have their own snapshots at a hundred other instants and each
needs a possibly-different version. The answer is the mechanism this lesson is about:
**multi-version concurrency control**, MVCC, and it is both simpler and more concrete than the name
suggests.

## The one idea: never overwrite

The core move of MVCC is a refusal. The database **does not overwrite a row in place.** When you
update a row, it writes a *new version* of that row and leaves the old version sitting where it was.
When you delete a row, it does not erase it; it marks the existing version as ended. So a logical row
-- "account 1" -- is, on disk, a little chain of physical versions, and at any instant several of them
are real: the current one, and every older one that some still-running snapshot might still be
entitled to read.

To make that work, each version carries two stamps, and these are the entire basis of visibility:

- **xmin** -- the id of the transaction that *created* this version (the insert or the update that
  produced it).
- **xmax** -- the id of the transaction that *superseded* this version (the update that replaced it
  or the delete that ended it), or zero if this version is still live.

A transaction id is just a number handed out in increasing order, so "earlier" and "later" are
literally "smaller" and "larger". A version's lifetime is the interval `[xmin, xmax)` measured in
transaction ids: it came into existence when `xmin` committed and ceased to be current when `xmax`
committed. Postgres exposes both stamps as hidden system columns on every table, so you can read the
mechanism directly rather than taking it on faith.

```mermaid
flowchart LR
  subgraph "logical row: account 1"
    V1["version A<br/>xmin=100 xmax=140<br/>balance=500"]
    V2["version B<br/>xmin=140 xmax=0<br/>balance=400"]
  end
  V1 -->|"superseded by txn 140"| V2
  R1["snapshot from txn 120<br/>sees A"] -.-> V1
  R2["snapshot from txn 150<br/>sees B"] -.-> V2
```

Both versions are on disk at once. A transaction whose snapshot predates 140 reads version A; one
whose snapshot is after 140 reads version B. Nobody blocked anybody -- the reader of A and the writer
who made B coexist, which is exactly the non-blocking property from the last lesson, now explained.

## Read the stamps

Start a Postgres and make a single-row table. Reading `xmin`, `xmax` and `ctid` (the physical
location of the version) alongside the data shows the stamps on the live version:

```console runnable
$ docker run -d --name pg_mvcc \
    -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17
034c344caf80143a664733ef5c4e78384d83f3475248675082a74ed49b6a1c6c
$ wait-for --timeout 60 -- docker exec pg_mvcc pg_isready -U postgres -q
$ docker exec pg_mvcc psql -U postgres -c "CREATE TABLE doc (id int PRIMARY KEY, body text); INSERT INTO doc VALUES (1, 'v1')"
CREATE TABLE
INSERT 0 1
```

```console runnable
$ docker exec pg_mvcc psql -U postgres -c "SELECT ctid, xmin, xmax, body FROM doc WHERE id = 1"
 ctid  | xmin | xmax | body
-------+------+------+------
 (0,1) |  739 |    0 | v1
(1 row)
```

`xmin` is the id of the insert's transaction, `xmax` is `0` because nothing has superseded this
version, and `ctid` like `(0,1)` means page 0, slot 1 -- the physical home of this version. Now update
the row and look again:

```console runnable
$ docker exec pg_mvcc psql -U postgres -c "UPDATE doc SET body = 'v2' WHERE id = 1"
UPDATE 1
$ docker exec pg_mvcc psql -U postgres -c "SELECT ctid, xmin, xmax, body FROM doc WHERE id = 1"
 ctid  | xmin | xmax | body
-------+------+------+------
 (0,2) |  740 |    0 | v2
(1 row)
```

Three things changed and they tell the whole story. `body` is `v2`. `xmin` is a **larger** number --
a new transaction created this version. And `ctid` moved to a new slot, because this is a **different
physical tuple**, not the old one edited. The old version with `body = 'v1'` still exists on the page;
the update stamped its `xmax` with the updating transaction's id and wrote a fresh tuple beside it. A
`SELECT` from the live present skips the old one because its lifetime has ended, but a snapshot old
enough would still find it.

The old versions do not pile up forever. A background process called `VACUUM` eventually reclaims any
version that no snapshot can still reach -- once the oldest living transaction is newer than a
version's `xmax`, that version is dead to everyone and its space is freed. That reclamation, and the
way a long-lived snapshot holds the line and prevents it, is a subject of the storage part; here the
point is only that the old version is genuinely there until then, which is what makes the snapshot
read possible.

## A snapshot is a rule, written down

If each version knows when it was born and when it died, a snapshot only needs to answer one question
per version: *was this version live at my instant?* Postgres records the instant not as a wall-clock
time but as a small structure you can print, with `pg_current_snapshot()`:

```console runnable
$ docker exec pg_mvcc psql -U postgres -c "SELECT pg_current_snapshot()"
 pg_current_snapshot
---------------------
 741:741:
(1 row)
```

It prints as `xmin:xmax:xip_list`, three parts:

- **xmin** -- the oldest transaction still active when the snapshot was taken. Anything older than
  this has definitely finished, so its effects are settled.
- **xmax** -- one past the newest transaction id assigned. Anything at or above this had not started;
  it is strictly in the future and invisible.
- **xip_list** -- the ids *between* xmin and xmax that were still in progress at snapshot time. These
  had started but not committed, so their effects are invisible too, even though their ids are below
  xmax.

With that, the visibility rule for a version is mechanical. A version created by transaction `t` is
visible to a snapshot when `t` had **committed** as of the snapshot -- which means `t < xmin`, or `t`
is below `xmax` and not in `xip_list` -- and the version has not been superseded by another
transaction that is itself visible. Everything in snapshot isolation reduces to applying that test to
each version of each row.

```mermaid
flowchart TB
  A["A version has xmin = t (its creator)"] --> B{"Is t committed<br/>as of the snapshot?"}
  B -->|"t >= snapshot xmax<br/>(in the future)"| N1[Not visible]
  B -->|"t is in xip_list<br/>(in progress)"| N2[Not visible]
  B -->|"t < xmin, or committed and below xmax"| C{"Has a visible txn<br/>set this version's xmax?"}
  C -->|yes| N3["Not visible<br/>(superseded)"]
  C -->|no| Y[Visible]
```

## Prove the rule: the future is invisible

The cleanest demonstration ties the last lesson to this one. Open a REPEATABLE READ transaction and
capture its snapshot. While it sits there, have another transaction update the row and commit, noting
*its* transaction id. Then ask Postgres directly, with `pg_visible_in_snapshot`, whether that
committing transaction is visible in the earlier snapshot. It must not be: it committed after the
snapshot was fixed, so its id is at or above the snapshot's `xmax` -- the future.

First, the reader opens, takes and prints its snapshot, and reads the body, then holds:

```console runnable
$ ( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT pg_current_snapshot();\nSELECT body FROM doc WHERE id = 1;\n"; sleep 8; printf "SELECT body FROM doc WHERE id = 1;\nCOMMIT;\n") | docker exec -i pg_mvcc psql -U postgres -tA > /tmp/reader.log 2>&1 ) &
[1] 48843
$ until docker exec pg_mvcc psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
```

Now a writer updates and commits in one transaction and returns its own transaction id:

```console runnable
$ docker exec pg_mvcc psql -U postgres -tAc "SELECT pg_current_xact_id(); UPDATE doc SET body = 'v3' WHERE id = 1"
741
UPDATE 1
```

Let the reader finish and read its log. Its two body reads match each other and are the old value --
the reader never saw `v3`, because `v3`'s creating transaction is in its future:

```console runnable
$ wait; cat /tmp/reader.log
[1]+  Done                       ( ( printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT pg_current_snapshot();\nSELECT body FROM doc WHERE id = 1;\n"; sleep 8; printf "SELECT body FROM doc WHERE id = 1;\nCOMMIT;\n" ) | docker exec -i pg_mvcc psql -U postgres -tA > /tmp/reader.log 2>&1 )
BEGIN
741:741:
v2
v2
COMMIT
```

The snapshot printed on the reader's first line and the writer's transaction id from the step before
are all we need to confirm the rule as a boolean. Feed the writer's id and the reader's snapshot to
`pg_visible_in_snapshot`:

```console runnable
$ SNAP=$(sed -n 2p /tmp/reader.log)
$ XID=$(docker exec pg_mvcc psql -U postgres -tAc "SELECT max(xmin::text::bigint) FROM doc WHERE id = 1")
$ docker exec pg_mvcc psql -U postgres -tAc "SELECT pg_visible_in_snapshot('$XID'::xid8, '$SNAP'::pg_snapshot)"
f
```

It prints `f`. The transaction that wrote `v3` is not visible in the snapshot that was fixed before it
committed, which is the visibility rule stated as one function call. The row's new version is real and
in the database -- a fresh transaction reads `v3` -- but the reader's snapshot had already drawn the
line, and `v3`'s author is on the far side of it.

## Capture the mechanism as evidence

The practice task makes you read the stamps and then prove the rule, and because transaction ids are
numbers that differ on every run and every machine, you must not assert on their literal values -- that
would be a check that varies with sandbox state, the thing this course forbids. You assert the
**invariants** that do not vary: that an UPDATE moved the row to a new physical tuple (its `ctid`
changed), that the reader under a fixed snapshot still saw the old body while the database moved on,
and that the later-committed transaction is not visible in the earlier snapshot. Capture those facts
with `cap` and assert them with `assert-evidence`.

```task
id: mvcc-visibility
title: "Read the versions, prove the rule"
goal: |
  The setup has started a Postgres container `pg_mvcc` with a table `doc (id int primary key, body
  text)` holding one row `(1, 'v1')`. It has truncated /tmp/evidence.jsonl.

  Read the version stamps, make a new version, and prove the visibility rule.

  1. Read the ctid of the live version of id 1 (before any update). Then UPDATE its body to 'v2'. Read
     the ctid again. Capture the event `version` with field `moved=1` if the ctid changed (a new
     physical tuple was written) or `moved=0` if it did not.
  2. Open a REPEATABLE READ transaction that prints pg_current_snapshot() as its first statement, reads
     the body of id 1, pauses, then reads the body of id 1 again and commits. While it is paused,
     UPDATE the body of id 1 to 'v3' and commit from another session. The reader's second read is its
     snapshot's value; capture `frozen` with field `body=<what the reader's second read returned>`.
  3. Using the snapshot the reader printed and the transaction id that wrote 'v3' (the current xmin of
     the row, read as a number), ask pg_visible_in_snapshot whether that transaction is visible in the
     reader's snapshot. Capture `rule` with field `visible=<t|f that Postgres returns>`.

  Synchronise on the reader being `idle in transaction` before the 'v3' update, so the update lands
  during the reader's pause. Transaction ids vary every run, so assert the invariants (did the tuple
  move, which body did the frozen snapshot see, was the future transaction visible) rather than any
  literal id.
folder: /home/learner/lab
hints:
  - "ctid moves on UPDATE: `docker exec pg_mvcc psql -U postgres -tAc \"SELECT ctid FROM doc WHERE id = 1\"` before and after, compare the two strings."
  - "Background the reader with `( (printf \"BEGIN ISOLATION LEVEL REPEATABLE READ;\\nSELECT pg_current_snapshot();\\nSELECT body FROM doc WHERE id = 1;\\n\"; sleep 8; printf \"SELECT body FROM doc WHERE id = 1;\\nCOMMIT;\\n\") | docker exec -i pg_mvcc psql -U postgres -tA > /tmp/r.log 2>&1 ) &`"
  - "The snapshot is on line 2 of the reader log (`sed -n 2p`); the body the frozen reader saw is the last body line before COMMIT."
  - "The id that wrote v3 is the row's current xmin as a number: `docker exec pg_mvcc psql -U postgres -tAc \"SELECT xmin::text::bigint FROM doc WHERE id = 1\"`; feed it and the snapshot to `pg_visible_in_snapshot('$XID'::xid8, '$SNAP'::pg_snapshot)`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f pg_mvcc >/dev/null 2>&1
  docker run -d --name pg_mvcc -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER=postgres postgres:17 >/dev/null
  wait-for --timeout 60 -- docker exec pg_mvcc pg_isready -U postgres -q
  docker exec pg_mvcc psql -U postgres -c "CREATE TABLE doc (id int PRIMARY KEY, body text); INSERT INTO doc VALUES (1, 'v1')" >/dev/null
checks:
  - name: "the UPDATE wrote a new physical version (ctid moved)"
    run: assert-evidence version --where moved=1 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the frozen snapshot still saw its own version (v2), not the later v3"
    run: assert-evidence frozen --where body=v2 >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the later-committed transaction is not visible in the earlier snapshot"
    run: assert-evidence rule --where visible=f >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the database itself now holds v3, the version the snapshot could not see"
    run: docker exec pg_mvcc psql -U postgres -tAc "SELECT body FROM doc WHERE id = 1"
    expect: "v3"
    within: 20
solution: |
  C1=$(docker exec pg_mvcc psql -U postgres -tAc "SELECT ctid FROM doc WHERE id = 1")
  docker exec pg_mvcc psql -U postgres -c "UPDATE doc SET body = 'v2' WHERE id = 1" >/dev/null
  C2=$(docker exec pg_mvcc psql -U postgres -tAc "SELECT ctid FROM doc WHERE id = 1")
  [ "$C1" != "$C2" ] && cap version moved=1 || cap version moved=0
  ( (printf "BEGIN ISOLATION LEVEL REPEATABLE READ;\nSELECT pg_current_snapshot();\nSELECT body FROM doc WHERE id = 1;\n"; sleep 8; printf "SELECT body FROM doc WHERE id = 1;\nCOMMIT;\n") | docker exec -i pg_mvcc psql -U postgres -tA > /tmp/r.log 2>&1 ) &
  until docker exec pg_mvcc psql -U postgres -tAc "SELECT count(*) FROM pg_stat_activity WHERE state = 'idle in transaction'" | grep -qx 1; do sleep 0.1; done
  docker exec pg_mvcc psql -U postgres -c "UPDATE doc SET body = 'v3' WHERE id = 1" >/dev/null
  wait
  SNAP=$(sed -n 2p /tmp/r.log)
  BODY=$(grep -E '^v[0-9]+$' /tmp/r.log | tail -1)
  cap frozen body=$BODY
  XID=$(docker exec pg_mvcc psql -U postgres -tAc "SELECT xmin::text::bigint FROM doc WHERE id = 1")
  VIS=$(docker exec pg_mvcc psql -U postgres -tAc "SELECT pg_visible_in_snapshot('$XID'::xid8, '$SNAP'::pg_snapshot)")
  cap rule visible=$VIS
```

Tear the container down:

```console runnable
$ docker rm -f pg_mvcc
pg_mvcc
```

MVCC is one refusal and one rule. The refusal: never overwrite -- a write makes a new version and
leaves the old one, each stamped with the transaction that created it (`xmin`) and the one that ended
it (`xmax`). The rule: a snapshot, recorded as `xmin:xmax:xip`, makes each version visible or not by
asking whether its creating transaction had committed as of that instant. Put together, they are
snapshot isolation -- readers read old versions while writers make new ones, nobody blocks, and the
future is invisible by construction. The last lesson of this module shows the sharp edge of all this:
a consistent snapshot is not the same as serial execution, and there is one anomaly it cannot stop.

```quiz
id: mvcc-never-overwrite
question: "What does a Postgres UPDATE do to the physical storage of the row, and how do you see it?"
options:
  - text: "It writes a new version of the row (a new tuple with a new xmin and a new ctid) and leaves the old version in place with its xmax stamped, so the old value is still readable by older snapshots"
    correct: true
  - text: "It overwrites the row's bytes in place, so only one version ever exists and old snapshots read a copy kept in a rollback segment"
    correct: false
  - text: "It deletes the row and inserts a fresh one with the same ctid, reusing the physical slot"
    correct: false
  - text: "It changes only the indexed columns in place and leaves the heap tuple untouched"
    correct: false
explain: "The defining move of MVCC is that writes never overwrite. An UPDATE produces a brand-new physical tuple -- you can watch its ctid move to a new slot and its xmin become a larger transaction id -- while the previous version stays on the page with its xmax now set to the updating transaction. That is why a reader with an older snapshot can still find the old value: it is literally still there until VACUUM proves no snapshot needs it. Overwrite-in-place with a separate rollback area is a different design (closer to Oracle's undo); Postgres keeps the versions in the heap itself."
```

```quiz
id: mvcc-stamps
question: "A row version has xmin = 100 and xmax = 140. What does that tell you about its lifetime?"
options:
  - text: "Transaction 100 created this version and transaction 140 superseded it, so it was the current version for the interval of transaction ids [100, 140) and is visible only to snapshots that fall in that range"
    correct: true
  - text: "The row was read 100 times and written 140 times"
    correct: false
  - text: "100 and 140 are timestamps in seconds marking when the row was created and last accessed"
    correct: false
  - text: "xmin = 100 is the primary key and xmax = 140 is a version counter that increments on every read"
    correct: false
explain: "xmin is the id of the transaction that created the version and xmax is the id of the one that ended it (by updating or deleting), both just increasing integers. The version was the live one while transaction ids between them were current, so a snapshot taken in that window sees it and a snapshot outside it does not. xmax = 0 would mean nothing has superseded it yet -- it is the current version. These are transaction ids, not timestamps, read counts or keys."
```

```quiz
id: mvcc-snapshot-structure
question: "pg_current_snapshot() prints as xmin:xmax:xip_list. A transaction id of 250 appears in xip_list. Is a row version created by transaction 250 visible to this snapshot?"
options:
  - text: "No -- xip_list is the set of transactions that had started but not committed when the snapshot was taken, so transaction 250 is treated as in-progress and its effects are invisible even though 250 is below xmax"
    correct: true
  - text: "Yes -- appearing in xip_list means the transaction is confirmed committed and included in the snapshot"
    correct: false
  - text: "Yes -- any id below xmax is visible regardless of xip_list"
    correct: false
  - text: "It is undefined; xip_list only affects deletes, not inserts"
    correct: false
explain: "The snapshot's three parts answer 'had this transaction committed as of my instant?'. xmin is the oldest still-active transaction (anything older has settled), xmax is one past the newest assigned id (anything at or above it is strictly in the future), and xip_list enumerates the ids between them that were still in flight. A transaction in xip_list had started but not committed when the snapshot was fixed, so its row versions are invisible -- being below xmax is necessary but not sufficient, because the in-progress list carves holes out of that range."
```

```quiz
id: mvcc-future-invisible
question: "A REPEATABLE READ transaction fixes its snapshot, then another transaction updates a row and commits. pg_visible_in_snapshot(that transaction's id, the earlier snapshot) returns f. Why, and what does the reader see?"
options:
  - text: "The updating transaction committed after the snapshot was fixed, so its id is at or above the snapshot's xmax -- the future -- and it is invisible; the reader keeps seeing the old version until it commits and takes a new snapshot"
    correct: true
  - text: "It returns f because the updating transaction rolled back, so there is no new version at all"
    correct: false
  - text: "It returns f because the reader locked the row, blocking the update from committing"
    correct: false
  - text: "It returns f by mistake; a committed transaction is always visible to every snapshot"
    correct: false
explain: "A snapshot draws a line in transaction-id order at the instant it is fixed. Any transaction that commits afterward has an id on the far side of that line (at or above xmax), so pg_visible_in_snapshot reports f and its row version cannot be seen by that snapshot. The new version is perfectly real and durable -- a fresh transaction reads it immediately -- but this reader will keep reading the old version for its whole life, which is precisely the frozen-snapshot guarantee from the previous lesson, now shown as a single boolean. No locking or rollback is involved."
```

```mistakes
- mistake: "Asserting on literal xmin or xmax values in a test, expecting them to be stable"
  fix: "Transaction ids are handed out in increasing order and differ on every run, server and restart. Assert the invariants instead: that a ctid moved after an UPDATE, that a snapshot saw a particular value, or that pg_visible_in_snapshot returned f for a later transaction. Never pin a specific id."
- mistake: "Assuming an UPDATE edits the row in place, so the old value is gone the instant it commits"
  fix: "The old version stays on the heap page with its xmax stamped, readable by any snapshot old enough, until VACUUM proves no living snapshot needs it. That is what makes a concurrent reader's snapshot read possible; the value is not gone, it is superseded."
- mistake: "Reading 'below xmax' as 'visible' and ignoring xip_list"
  fix: "xmax is only the upper bound. The xip_list carries the transactions that were in progress (started, not committed) when the snapshot was taken, and those are invisible even though their ids are below xmax. Visibility is 'committed as of the snapshot', which means below xmin, or below xmax and not in xip_list."
- mistake: "Blaming replication or a cache when a long-running transaction keeps reading an old value after someone else committed"
  fix: "On a single node that is MVCC working as designed. The transaction's snapshot was fixed at its first query; every later read uses it, so a value committed afterward is invisible to it by the visibility rule. It is not stale data from a replica -- it is the snapshot the transaction asked for."
```
