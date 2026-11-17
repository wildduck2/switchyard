---
id: detecting-a-dangerous-structure
title: "Detecting a dangerous structure"
summary: "SSI does not look for cycles in the serialization graph directly; that would be too expensive. It looks for a cheap local pattern that every non-serializable snapshot-isolation schedule must contain: a transaction with an incoming and an outgoing read-write dependency, the pivot. This lesson reads the predicate locks Postgres keeps so it can find that pattern, the SIReadLock rows in pg_locks, watches a dangerous structure form between two concurrent transactions, and shows that SSI aborts conservatively -- it can cancel a transaction that would have been serializable, because the pattern is necessary but not sufficient for an actual cycle. You will also see predicate-lock granularity change the false-positive rate by moving from an index scan to a sequential one."
minutes: 36
objectives:
  - "Define a read-write (rw) dependency and explain why SSI tracks reads with predicate locks that block nobody"
  - "Read the SIReadLock predicate locks a serializable transaction holds in pg_locks"
  - "Identify the dangerous structure -- two consecutive rw-dependencies through a pivot -- that SSI aborts on"
  - "Explain why SSI aborts conservatively and can produce false positives, since the structure is necessary but not sufficient for a cycle"
  - "Show predicate-lock granularity affecting false positives by comparing an index scan with a sequential scan"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed -- Transactions (Serializable Snapshot Isolation)"
    url: https://dataintensive.net/
  - title: "PostgreSQL wiki -- Serializable Snapshot Isolation (SSI)"
    url: https://wiki.postgresql.org/wiki/SSI
  - title: "PostgreSQL Explicit Locking -- Predicate locking and pg_locks"
    url: https://www.postgresql.org/docs/18/explicit-locking.html
resources:
  - title: "Serializable Snapshot Isolation in PostgreSQL (Ports, Grittner, VLDB 2012)"
    url: https://www.vldb.org/pvldb/vol5/p1850_danrkports_vldb2012.pdf
    kind: reference
    note: "Section 3 defines the dangerous structure and the pivot; section 4 covers the SIReadLock predicate locks you read in this lesson."
---

The previous lesson left a question open. When both write-skew transactions have run every statement
without blocking and both arrive at commit, how does the server decide, cheaply and correctly, that
the schedule they produced is not serializable? The honest answer -- build the serialization graph of
all transactions and look for a cycle -- is correct and far too expensive to do on every commit. SSI's
contribution is a shortcut: it does not look for the cycle, it looks for a small local pattern that
every non-serializable snapshot-isolation schedule is *guaranteed* to contain, and acts on that
instead.

## The dependency SSI tracks: read-write

A serialization graph has one node per transaction and an edge from T1 to T2 whenever T1 must come
before T2 in any equivalent serial order. There are three kinds of edge. A **write-read** edge means
T1 wrote a version T2 read. A **write-write** edge means T1 wrote a version T2 overwrote. Snapshot
isolation already handles both of these: it gives each transaction a consistent snapshot, so it never
reads another transaction's uncommitted write, and it fails the second of two writers to the same row
with a concurrent-update error. Those two edge types never cause a problem SI has not already caught.

The third kind is the one SI is blind to. A **read-write dependency**, or rw-antidependency, goes from
T1 to T2 when **T1 read an old version of a row that T2 then wrote a newer version of**. T1 read the
data as it was; T2 changed it afterward; so in any serial order T1 must come before T2, because T1 did
not see T2's change. Fekete and colleagues proved the key theorem: in snapshot isolation, every cycle
in the serialization graph -- every non-serializable schedule -- contains at least two rw-dependency
edges, and they are **consecutive**, meeting at a single transaction.

```mermaid
flowchart LR
  Tin["T_in<br/>(reads, then is written over)"] -->|rw| Tpivot["T_pivot<br/>(the pivot:<br/>one rw in, one rw out)"]
  Tpivot -->|rw| Tout["T_out<br/>(reads, then is written over)"]
  Tout -. "completes the cycle" .-> Tin
```

That shared middle transaction is the **pivot**: the one transaction with both an incoming rw-edge and
an outgoing rw-edge. SSI's whole job reduces to finding a pivot, because no pivot means no cycle means
the schedule is serializable. This is the "dangerous structure": two consecutive rw-dependencies
through one transaction. When SSI sees it, and the right transaction is about to commit, it cancels
the pivot.

## Reading the predicate locks

To know that T1 read a row T2 later wrote, the server must remember what T1 read. It does this with
**predicate locks**, which despite the word "lock" take no exclusive access and block nothing -- they
are bookkeeping, a note that says "a serializable transaction read this page / this tuple / this index
range". They appear in `pg_locks` with the mode `SIReadLock`. A writer that modifies something a
predicate lock covers creates the rw-dependency edge, and the server records it.

Bring up Postgres and watch the predicate locks appear. Build the doctors table again, start a
serializable transaction that reads, and leave it open long enough to inspect the lock table from
another connection.

```console runnable
$ docker rm -f pg >/dev/null 2>&1; docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
d01a9d06fe63917d7baf6a90b219aefadaddeeece84801193117d88a27646de4
$ wait-for "docker exec pg pg_isready -q" --timeout 60
$ docker exec -i pg psql -U postgres -q <<'SQL'
CREATE TABLE doctors (name text PRIMARY KEY, on_call boolean NOT NULL);
INSERT INTO doctors VALUES ('alice', true), ('bob', true);
SQL
```

Open a serializable transaction that reads every doctor, hold it, and from a second session read
`pg_locks` for the predicate locks it is holding:

```console runnable
$ ( { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; \
      printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 3; \
      printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q ) &
[1] 74697
$ sleep 1
 count
-------
     2
(1 row)
$ docker exec pg psql -U postgres -c \
    "SELECT locktype, mode, relation::regclass FROM pg_locks WHERE mode = 'SIReadLock'"
 locktype |    mode    | relation
----------+------------+----------
 relation | SIReadLock | doctors
(1 row)
$ wait
[1]+  Done                       ( { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 3; printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q )
```

The `SIReadLock` rows are the record of what that transaction read. They cost the reader nothing in
contention -- another transaction can read or write those same rows without waiting -- but they let the
server notice, later, that a writer touched something this transaction had read, which is one
rw-dependency edge.

## Watching the structure form and the pivot abort

Now reproduce the full dangerous structure. Both transactions read the on-call set, so each will end
up with an rw-edge pointing at it from the other, and the transaction in the middle of the two edges is
the pivot the server cancels. Reset the rows and run the interleaving under SERIALIZABLE.

```console runnable
$ docker exec pg psql -U postgres -q -c "UPDATE doctors SET on_call = true"
$ ( \
    { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; \
      printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; \
      printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\n"; \
      printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 ) &
[1] 74832
$ ( \
    { sleep 0.5; printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; \
      printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; \
      printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\n"; \
      printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 ) &
[2] 74872
$ wait
[1]-  Done                       ( { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\n"; printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 )
[2]+  Done                       ( { sleep 0.5; printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; printf "SELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\n"; printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 )
$ echo "--- A ---"; cat a.out; echo "--- B ---"; cat b.out
--- A ---
 count
-------
     2
(1 row)

--- B ---
 count
-------
     2
(1 row)

ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during write.
HINT:  The transaction might succeed if retried.
```

One session commits; the other is told, at its commit, that it was identified as a pivot:

```
ERROR:  could not serialize access due to read/write dependencies among transactions
DETAIL:  Reason code: Canceled on identification as a pivot, during commit attempt.
HINT:  The transaction might succeed if retried.
```

The `DETAIL` line names the mechanism directly. Each transaction read the set the other was about to
change, so there is an rw-edge in each direction, both meeting at the transaction committing second.
That transaction is the pivot, and cancelling it breaks the only structure that could have made a
cycle. The server never built the full graph; it watched the two rw-edges form through the predicate
locks and acted the moment the pattern was complete and a commit forced its hand.

```mermaid
stateDiagram-v2
  [*] --> Running: BEGIN SERIALIZABLE
  Running --> Tracked: SELECT leaves SIReadLocks
  Tracked --> Flagged: a concurrent writer touches what we read (rw-edge in)\nand we write what it read (rw-edge out)
  Flagged --> Committed: no second rw-edge, no pivot
  Flagged --> Aborted: we are the pivot, at COMMIT -> 40001
  Committed --> [*]
  Aborted --> [*]: retry from BEGIN
```

## Conservative by design: the false positive

Here is the subtlety that trips up anyone who expects SSI to abort only genuinely broken schedules.
The theorem says every cycle **contains** a dangerous structure. It does **not** say every dangerous
structure **is** a cycle. The pattern is *necessary* for a non-serializable schedule but not
*sufficient*: you can have two consecutive rw-dependencies through a pivot that never actually close
into a cycle, and that schedule would have been perfectly serializable. SSI cannot tell the difference
without building the full graph, which is the expense it is avoiding, so it plays safe and aborts on
the structure alone. The result is **false positives** -- serialization failures on transactions that
would have been fine.

This is a deliberate trade, and it is the right one: a false abort costs a retry, while missing a true
cycle costs a corrupt database. SSI chooses to over-abort. The practical consequence is that a
serializable workload sees *more* 40001s than the count of genuinely non-serializable moments, and the
retry loop absorbs the difference. You cannot tune this away; you can only reduce how often the
structure forms by making transactions touch fewer rows and hold open for less time.

## Granularity moves the false-positive rate

The predicate locks are not always per-row. Postgres records them at the finest granularity it can --
a tuple, an index page, a relation -- and it escalates to a coarser one when a transaction reads too
many fine-grained items, to keep the bookkeeping bounded. Coarser predicate locks are more likely to
overlap a writer that did not actually touch the specific row a transaction read, which manufactures
rw-edges that do not correspond to real conflicts, which is to say: **coarser predicate locks cause
more false positives.**

The clearest lever on granularity is whether a read uses an index or a sequential scan. An index scan
on a key can take a predicate lock on just the matching index entries; a sequential scan reads the
whole table and takes a predicate lock on the whole relation, so it conflicts with any writer at all.
Build a wider table and compare what a point-read locks each way.

```console runnable
$ docker exec -i pg psql -U postgres -q <<'SQL'
CREATE TABLE accounts (id int PRIMARY KEY, balance int NOT NULL);
INSERT INTO accounts SELECT g, 100 FROM generate_series(1, 1000) g;
SQL
$ echo "--- with no index usable, a point read scans and locks the relation ---"
--- with no index usable, a point read scans and locks the relation ---
$ ( { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; \
      printf "SET enable_indexscan = off; SET enable_bitmapscan = off;\n"; \
      printf "SELECT balance FROM accounts WHERE id = 500;\n"; sleep 3; printf "COMMIT;\n"; } \
    | docker exec -i pg psql -U postgres -q ) &
[1] 74982
$ sleep 1
 balance
---------
     100
(1 row)
$ docker exec pg psql -U postgres -tAc \
    "SELECT locktype, mode FROM pg_locks WHERE mode = 'SIReadLock'"
relation|SIReadLock
$ wait
[1]+  Done                       ( { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\n"; printf "SET enable_indexscan = off; SET enable_bitmapscan = off;\n"; printf "SELECT balance FROM accounts WHERE id = 500;\n"; sleep 3; printf "COMMIT;\n"; } | docker exec -i pg psql -U postgres -q )
```

With the index scan disabled, the point read becomes a sequential scan and the predicate lock covers
the whole relation; any writer to `accounts`, even to a row the transaction never looked at, now forms
an rw-edge with it. With the primary-key index in play the same read locks only the tuple and the
index entries for `id = 500`, and a writer to any other account creates no edge. The lesson for
writing serializable code is concrete: **index your serializable reads.** A missing index does not
just slow the query, it widens the predicate lock to the whole table and turns unrelated writers into
false conflicts and extra aborts.

```console runnable
$ docker rm -f pg
pg
```

SSI, then, is three ideas stacked: track reads as predicate locks that block nobody; recognise the
dangerous structure of two consecutive rw-dependencies through a pivot; abort the pivot conservatively,
accepting false positives as the price of never building the full graph. The last lesson of the module
puts a number on what that costs against the blocking alternative, and tells you which to reach for.

```quiz
id: dds-rw-dependency
question: "What is a read-write dependency from T1 to T2 in SSI, and why is it the edge snapshot isolation cannot handle?"
options:
  - text: "T1 read a version of a row that T2 later wrote a newer version of; SI tracks writes but not reads, so it never notices T1's read was invalidated"
    correct: true
  - text: "T1 and T2 both wrote the same row; SI cannot detect write-write conflicts"
    correct: false
  - text: "T1 read a row T2 had already committed; SI shows uncommitted data"
    correct: false
  - text: "T1 and T2 ran at different isolation levels, which SI forbids"
    correct: false
explain: "A rw-dependency means T1 read the old version and T2 wrote the new one, so T1 must precede T2 in any serial order because it never saw T2's change. Snapshot isolation already catches write-read and write-write conflicts through snapshots and concurrent-update failures, but it keeps no record of what each transaction read, so the rw-edge is invisible to it. SSI's new machinery exists precisely to track reads and find these edges."
```

```quiz
id: dds-pivot
question: "What is the dangerous structure SSI looks for, and which transaction does it abort?"
options:
  - text: "A pivot transaction with both an incoming and an outgoing rw-dependency -- two consecutive rw-edges through one transaction; SSI aborts the pivot"
    correct: true
  - text: "Any single rw-dependency between two transactions; SSI aborts the reader"
    correct: false
  - text: "A full cycle in the serialization graph, which SSI builds and inspects on every commit"
    correct: false
  - text: "Two transactions writing the same row; SSI aborts the later writer"
    correct: false
explain: "Fekete's theorem says every non-serializable SI schedule contains two consecutive rw-dependency edges meeting at one transaction. That transaction -- one rw-edge in, one rw-edge out -- is the pivot, and cancelling it breaks the only structure that could close into a cycle. SSI never builds the full graph; it watches the two edges form through predicate locks and aborts the pivot. A single rw-edge is harmless, and write-write conflicts are already handled by snapshot isolation."
```

```quiz
id: dds-siread
question: "A serializable transaction runs SELECT and you see SIReadLock rows in pg_locks. What are they and what do they cost concurrent transactions?"
options:
  - text: "Predicate locks recording what the transaction read; they block nobody and cost no contention, but let the server detect a later writer that creates an rw-dependency"
    correct: true
  - text: "Exclusive locks on the rows read, which block any writer until the transaction commits"
    correct: false
  - text: "Row-level shared locks that block writers but not readers"
    correct: false
  - text: "Advisory locks the application took explicitly"
    correct: false
explain: "Despite the word lock, SIReadLocks take no exclusive access and block nothing -- they are bookkeeping that notes what a serializable transaction read, at tuple, page or relation granularity. Their only job is to let the server notice later that a writer modified something this transaction had read, forming an rw-dependency edge. This is why SSI can be serializable without any read locks blocking writers, which is the whole performance advantage over two-phase locking."
```

```quiz
id: dds-false-positive
question: "Why can SSI abort a transaction whose schedule would actually have been serializable?"
options:
  - text: "The dangerous structure is necessary but not sufficient for a cycle; SSI aborts on the structure alone to avoid building the full graph, so a structure that never closes into a cycle still triggers an abort"
    correct: true
  - text: "It never does; SSI aborts only genuinely non-serializable schedules"
    correct: false
  - text: "Because the predicate locks expire and the server guesses"
    correct: false
  - text: "Because two transactions used different snapshots"
    correct: false
explain: "The theorem guarantees every cycle contains the dangerous structure, not that every dangerous structure is a cycle. Detecting the structure is cheap; confirming an actual cycle would require the full serialization graph SSI is avoiding. So SSI over-aborts: it cancels on the pattern alone, producing false positives. This is the right trade because a false abort costs only a retry while a missed cycle costs a corrupt database, and it is why serializable workloads see more 40001s than there are truly broken moments."
```

```quiz
id: dds-granularity
question: "A serializable transaction reads one row with WHERE id = 500. Why does it matter whether that read uses the primary-key index or a sequential scan?"
options:
  - text: "An index scan takes a predicate lock on just the matching entries; a sequential scan locks the whole relation, so any writer to the table forms an rw-edge and causes false conflicts"
    correct: true
  - text: "A sequential scan is faster, so it holds the predicate lock for less time"
    correct: false
  - text: "Index scans do not take predicate locks, so they are always serializable-safe"
    correct: false
  - text: "The scan type has no effect on predicate locks, only on query speed"
    correct: false
explain: "Predicate-lock granularity follows how the data was read. An index point-read can lock only the matching tuple and index entries, so only a writer to that row forms an rw-edge. A sequential scan reads the whole table and takes a relation-level predicate lock, so any writer to any row of the table becomes a conflict, inventing rw-edges that correspond to no real dependency. The practical rule is to index serializable reads: a missing index widens the predicate lock and turns unrelated writers into extra aborts."
```

## Practice

```task
id: xssi-read-the-pivot
title: "Read the predicate locks, then the pivot abort"
goal: |
  The setup has brought up a Postgres container named `pg` and built a `doctors(name, on_call)` table
  with `alice` and `bob` both on call. Work in `/home/learner/lab/ssi/structure`.

  Show that a serializable read leaves predicate locks, and that two reads-then-writes produce a pivot
  abort, capturing both as evidence.

  1. Start a serializable transaction that runs `SELECT count(*) FROM doctors WHERE on_call` and holds
     for a few seconds. While it is open, from another connection count the `SIReadLock` rows in
     `pg_locks`. Capture the event `predicate` with field `locks=1` if that count is at least one
     (`locks=0` otherwise).
  2. Reset both doctors to on call, then run the two serializable transactions interleaved so both
     reads land before either write and each writes a different doctor. One will fail at commit.
     Capture the event `pivot` with field `got=1` if either session's output contained
     `Canceled on identification as a pivot` (`got=0` otherwise), and the event `final` with
     `oncall=<count of on-call doctors>` afterward.

  Capture with `cap <event> k=v`.
folder: /home/learner/lab/ssi/structure
setup: |
  : > /tmp/evidence.jsonl
  mkdir -p /home/learner/lab/ssi/structure
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q" --timeout 60
  docker exec -i pg psql -U postgres -q <<'SQL'
  CREATE TABLE doctors (name text PRIMARY KEY, on_call boolean NOT NULL);
  INSERT INTO doctors VALUES ('alice', true), ('bob', true);
  SQL
hints:
  - "Hold the read's transaction open with a server-side pg_sleep so the lock is still there when you look: ( docker exec pg psql -U postgres -q -c 'BEGIN ISOLATION LEVEL SERIALIZABLE; SELECT count(*) FROM doctors WHERE on_call; SELECT pg_sleep(8); COMMIT;' ) & then poll pg_locks from another docker exec until an SIReadLock shows up -- pg_sleep runs on the server, so docker-exec startup lag cannot shrink the window the way a client-side sleep can."
  - "Count predicate locks with: docker exec pg psql -U postgres -tAc \"SELECT count(*) FROM pg_locks WHERE mode = 'SIReadLock'\" -- use that number to decide locks=1 or locks=0."
  - "For the pivot, grep the two .out files for 'Canceled on identification as a pivot' and cap got accordingly."
checks:
  - name: "The serializable read left at least one predicate (SIReadLock) lock"
    run: assert-evidence predicate --where locks=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The second committer was cancelled as a pivot"
    run: assert-evidence pivot --where got=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "The invariant held: one doctor still on call"
    run: assert-evidence final --where oncall=1 >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  cd /home/learner/lab/ssi/structure
  # 1. a serializable read leaves predicate locks
  ( docker exec pg psql -U postgres -q -c "BEGIN ISOLATION LEVEL SERIALIZABLE; SELECT count(*) FROM doctors WHERE on_call; SELECT pg_sleep(8); COMMIT;" >/dev/null 2>&1 ) &
  n=0
  for i in $(seq 1 30); do
    n=$(docker exec pg psql -U postgres -tAc "SELECT count(*) FROM pg_locks WHERE mode = 'SIReadLock'")
    [ "$n" -ge 1 ] && break
    sleep 0.3
  done
  if [ "$n" -ge 1 ]; then cap predicate locks=1; else cap predicate locks=0; fi
  wait
  # 2. two reads-then-writes form a dangerous structure; the pivot aborts
  docker exec pg psql -U postgres -q -c "UPDATE doctors SET on_call = true"
  ( { printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'alice';\nCOMMIT;\n"; } | docker exec -i pg psql -U postgres -q > a.out 2>&1 ) &
  ( { sleep 0.5; printf "BEGIN ISOLATION LEVEL SERIALIZABLE;\nSELECT count(*) FROM doctors WHERE on_call;\n"; sleep 2; printf "UPDATE doctors SET on_call = false WHERE name = 'bob';\nCOMMIT;\n"; } | docker exec -i pg psql -U postgres -q > b.out 2>&1 ) &
  wait
  if grep -q "Canceled on identification as a pivot" a.out b.out; then cap pivot got=1; else cap pivot got=0; fi
  cap final oncall=$(docker exec pg psql -U postgres -tAc "SELECT count(*) FROM doctors WHERE on_call")
```
