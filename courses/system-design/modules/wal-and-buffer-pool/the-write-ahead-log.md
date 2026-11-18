---
id: the-write-ahead-log
title: "The write-ahead log"
summary: "A database cannot update a data page and call the write durable: a page write is large, not atomic, and may be interrupted by a crash halfway through. The way out, used by almost every storage engine, is to write a small record of the change to a sequential log and flush that to disk first, before the page it describes is ever touched. This lesson runs PostgreSQL in a container and watches a committed insert advance the write-ahead log while the data page it changed is still dirty in memory, unwritten -- durable in the log before it is durable in its page. Then it reads the insert and the commit back out of the raw log with pg_waldump."
minutes: 34
objectives:
  - "State the write-ahead rule: the log record of a change reaches durable storage before the page it changes"
  - Explain why a sequential log fsync is cheaper and safer than writing the data page in place
  - Watch a committed write advance the WAL LSN while its data page is still dirty and unwritten
  - Read the INSERT and COMMIT records back out of the raw WAL with pg_waldump
  - Capture the before and after log positions as evidence and assert the invariant, not a live value
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval (Chapter 4)"
    url: https://dataintensive.net/
  - title: "Database Internals (Petrov) -- Recovery and the write-ahead log"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL: Write-Ahead Logging (WAL)"
    url: https://www.postgresql.org/docs/17/wal-intro.html
    kind: reference
  - title: "ARIES: A Transaction Recovery Method Supporting Fine-Granularity Locking (Mohan et al., 1992)"
    url: https://dl.acm.org/doi/10.1145/128765.128770
    kind: reference
    note: "The redo/undo recovery design every relational engine's WAL descends from."
---

Imagine the simplest durable store you can: a table is an array of fixed-size pages on disk, and to
change a row you find its page, edit it in place, and write the page back. Now crash the machine
during that last write. A disk does not write a page as one indivisible act -- it writes sectors, and
the power can fail between them. What you have on disk afterwards is neither the old page nor the new
one but a **torn page**: the first half updated, the second half stale, a checksum that no longer
matches anything, a row structure the engine cannot parse. The write was not atomic, so the store is
not durable, and worse, it is now corrupt.

This is the problem the write-ahead log solves, and it solves it with one rule that is almost
embarrassingly simple to state and carries the entire weight of database durability:

> Before you modify a data page on disk, first write a record describing the modification to a log,
> and make sure that log record is safely on durable storage.

That is the **write-ahead rule**. The log record comes first; the page write that it describes can
happen whenever -- seconds later, or never, if a crash intervenes, because the log has enough
information to redo it. The log is append-only and sequential, so writing to it is fast, and because
each record is small and the log is written in order, a crash in the middle of a log write leaves a
torn *record* that the engine recognises as incomplete and simply ignores -- it was never acknowledged
to anyone. The data pages, meanwhile, are allowed to lag arbitrarily far behind, which is what makes
them cheap to maintain.

## Why the log is faster and safer than the page

There are two separate wins here and it is worth keeping them apart.

The first is **speed**. A transaction changes a few rows scattered across pages that live all over the
disk. Writing those pages back means seeking to each one -- random I/O, the slowest thing a spinning
disk does and still not free on an SSD because each page write is a separate durable flush. The log,
by contrast, is one file written strictly end to end. A commit appends a handful of records to the end
of that one file and flushes it. One sequential `fsync` replaces many random ones. The expensive
random page writes are deferred and then **batched**: many transactions' worth of changes to the same
page collapse into a single later write.

The second is **atomicity across a crash**. A log record is small and self-describing; the engine
writes a length and a checksum with it, so a half-written final record is detectable and discarded. A
data page is large and its internal structure must stay consistent, so a half-written page is
undetectable corruption. By insisting the log is written first, the engine guarantees that for any
change on a data page, there is already a durable log record that can reconstruct that change. If the
page write is torn by a crash, recovery throws the torn page away and rebuilds it from the log.

```mermaid The write-ahead rule orders the two writes
sequenceDiagram
  participant T as Transaction
  participant L as WAL (sequential)
  participant B as Buffer pool (page in memory)
  participant D as Data file on disk
  T->>B: modify the row in the cached page (page now dirty)
  T->>L: append a log record for the change
  Note over T,L: COMMIT: flush the WAL up to this point (fsync) and wait
  L-->>T: fsync returns: the change is now durable
  Note over B,D: the dirty page is still only in memory;<br/>it is written to the data file later, lazily
  B-->>D: (seconds later, or at a checkpoint) write the page back
```

Read that diagram's ordering carefully, because it is the whole lesson. At the moment `COMMIT` returns,
the change is durable -- but it is durable **in the log**, not in the data file. The page that actually
holds the row is still sitting dirty in memory. If the power failed one microsecond after the commit
returned, the data file would not contain the row at all; recovery would put it there by replaying the
log record. The log is the source of truth for durability; the data file is a lazily maintained cache
of the log's effect.

## See it in PostgreSQL

PostgreSQL calls its write-ahead log the WAL, keeps it as a series of segment files under `pg_wal/`,
and names positions in it with a **Log Sequence Number** (LSN), a monotonically increasing byte offset
into the logical log. We will start a database, make one committed change, and watch three things at
once: the LSN advances (the log grew), the raw log contains our insert and our commit (pg_waldump
reads it back), and the data page is still dirty in the buffer pool (it has not been written to the
data file yet).

Start PostgreSQL in a container and wait for it to accept connections rather than sleeping and hoping:

```console runnable
$ docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine
2bc74bf31a3b5ee6831da56741c3067c66a941af3d1493a51d1f40a06702f06b
$ wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
```

Give ourselves a table and the `pg_buffercache` extension, which lets us look inside the buffer pool
and ask whether a given relation's pages are dirty:

```console runnable
$ docker exec -u postgres pg psql -q -c "CREATE EXTENSION IF NOT EXISTS pg_buffercache"
$ docker exec -u postgres pg psql -q -c "CREATE TABLE ledger (id int PRIMARY KEY, amount int)"
```

Now the measurement. Record the current log position, commit one insert, and record the position
again. `pg_current_wal_lsn()` reports the write position of the log; `pg_wal_lsn_diff()` subtracts two
LSNs to give the number of bytes between them.

```console runnable
$ BEFORE=$(docker exec -u postgres pg psql -tAc "SELECT pg_current_wal_lsn()")
$ docker exec -u postgres pg psql -q -c "INSERT INTO ledger VALUES (1, 100)"
$ AFTER=$(docker exec -u postgres pg psql -tAc "SELECT pg_current_wal_lsn()")
$ docker exec -u postgres pg psql -tAc "SELECT pg_wal_lsn_diff('$AFTER', '$BEFORE') AS bytes_of_wal"
264
```

The difference is a few hundred bytes: the insert produced a heap record and a commit record, the log
grew by exactly their size, and the commit flushed the log to disk before it returned. That flush is
the durability. By default `synchronous_commit` is on, which means `COMMIT` does not return to the
client until the WAL up to and including its commit record has been `fsync`ed to disk.

Those bytes are not an opaque blob. `pg_waldump` decodes the raw log between two LSNs into one line per
record, so we can see the exact change we just made:

```console runnable
$ docker exec -u postgres pg pg_waldump -p /var/lib/postgresql/data/pg_wal -s "$BEFORE" -e "$AFTER" 2>/dev/null \
    | grep -E 'Heap/INSERT|Transaction/COMMIT'
```

Two lines: a `Heap/INSERT` record naming the relation and the block it landed in, and a
`Transaction/COMMIT` record carrying the commit timestamp. This is the durable truth of the write --
not the row in the table, the record in the log. The row in the table is derived from it.

## The page is durable later than the log

Here is the part that makes the ordering concrete. We just committed. The commit is durable; the log
says so. But has the data page that holds row `1` been written to the data file yet? Ask the buffer
pool:

```console runnable
$ docker exec -u postgres pg psql -tAc \
    "SELECT count(*) FROM pg_buffercache WHERE relfilenode = pg_relation_filenode('ledger'::regclass) AND isdirty"
1
```

The count is greater than zero. The page holding our row is in memory, marked **dirty** -- changed
since it was last written to disk -- and it has not been written back. The committed, durable change
exists on disk only as a log record right now. The data file still holds the old, empty version of
that page (or no page at all). If the server crashed this instant, recovery would read the committed
log record and reconstruct the page from it; that is exactly what the next lessons trigger on purpose.

Force the lazy write to happen with a checkpoint -- which the checkpoints lesson covers properly -- and
the page goes clean:

```console runnable
$ docker exec -u postgres pg psql -q -c "CHECKPOINT"
$ docker exec -u postgres pg psql -tAc \
    "SELECT count(*) FROM pg_buffercache WHERE relfilenode = pg_relation_filenode('ledger'::regclass) AND isdirty"
0
```

Zero dirty pages now: the checkpoint wrote the page to the data file, so disk and memory agree. The
sequence you just watched is the universal shape of a durable write in a page-based store -- log first
and flushed, page later and lazy -- and every B-tree engine in this course, Postgres, MySQL's InnoDB,
SQLite in WAL mode, works this way.

```mermaid A write's two durability milestones, in order
stateDiagram-v2
  [*] --> InMemory: row changed in the cached page
  InMemory --> LogDurable: COMMIT flushes the WAL record (fsync)
  LogDurable --> PageDurable: checkpoint / background writer flushes the page
  PageDurable --> [*]
  note right of LogDurable
    durable here already:
    a crash now is recoverable
    from the log alone
  end note
  note right of PageDurable
    the data file now matches;
    the log record is no longer
    needed for this change
  end note
```

## What the log replays after a crash

The log's payoff is **redo**. After a crash, the engine does not trust the data files -- some pages
made it to disk, some did not, some are torn. Instead it walks the log forward from a known-good
starting point and, for each record, checks whether the change it describes is already reflected in the
page on disk (every page stores the LSN of the last log record applied to it). If the page's LSN is at
or past the record, the change is already there and the record is skipped; if the page is behind, the
record is replayed, bringing the page up to date. Replaying a record that was already applied would be
wrong, so this LSN comparison makes redo **idempotent**: replaying the log twice produces the same
result as replaying it once, which matters because a crash can happen *during* recovery.

Our committed insert is safe across a crash precisely because its log record was flushed before the
commit returned. Its data page being dirty and unwritten does not threaten it at all -- redo will write
the page from the log. That is the demonstration the checkpoints-and-recovery lesson runs end to end:
commit, pull the power, restart, and find the row restored by replay.

Tear the database down before moving on, so the next lesson starts from nothing:

```console runnable
$ docker rm -f pg
pg
```

## Grade the invariant

The exact byte count of our insert, the exact LSNs, the number of dirty pages -- all of these wobble
with the Postgres version and the state of the box. What does not wobble is the *relationship*: a
committed write makes the log grow, and immediately after that commit, before any checkpoint, the
page it touched is still dirty. We capture the two log positions and the dirty-page observation as
evidence, compute the invariants from them, and assert on the verdict rather than racing the live
system.

```task
id: wal-log-before-page
title: "Watch the log outrun the page"
goal: |
  The setup has started PostgreSQL in a container named `pg`, created the `pg_buffercache` extension
  and an empty table `ledger (id int primary key, amount int)`, and truncated `/tmp/evidence.jsonl`.

  Prove that a committed write is durable in the log before it is durable in its page.

  1. Record the current WAL position with `pg_current_wal_lsn()` and capture it as
     `cap wal pos=before lsn=<value>`.
  2. Commit one `INSERT INTO ledger VALUES (1, 100)`.
  3. Record the WAL position again and capture it as `cap wal pos=after lsn=<value>`.
  4. Compute the bytes between the two positions with `pg_wal_lsn_diff` and capture
     `cap verdict wal_grew=<true|false>`, true when the difference is greater than zero.
  5. Without running a checkpoint, ask `pg_buffercache` how many pages of `ledger` are dirty, and
     capture `cap verdict page_still_dirty=<true|false>`, true when that count is greater than zero.

  The LSN values are transient and version-dependent, so capture them and assert the relationship,
  never a fixed number.
folder: /home/learner/lab
hints:
  - "Run SQL with `docker exec -u postgres pg psql -tAc \"...\"`; `-tA` strips headers and alignment so you get the bare value."
  - "Hold the before-LSN in a shell variable, insert, then read the after-LSN; `pg_wal_lsn_diff('$AFTER','$BEFORE')` is the byte count."
  - "`SELECT count(*) FROM pg_buffercache WHERE relfilenode = pg_relation_filenode('ledger'::regclass) AND isdirty` counts this table's dirty pages; do NOT run CHECKPOINT first."
  - "Turn each number into a verdict with awk, e.g. `awk -v d=\"$BYTES\" 'BEGIN{print (d>0)?\"true\":\"false\"}'`, and cap that; assert-evidence reads the capture."
setup: |
  docker rm -f pg >/dev/null 2>&1 || true
  docker run -d --name pg -e POSTGRES_PASSWORD=pw postgres:17-alpine >/dev/null
  wait-for "docker exec -u postgres pg pg_isready -q" --timeout 60
  docker exec -u postgres pg psql -q -c "CREATE EXTENSION IF NOT EXISTS pg_buffercache"
  docker exec -u postgres pg psql -q -c "CREATE TABLE ledger (id int PRIMARY KEY, amount int)"
  : > /tmp/evidence.jsonl
checks:
  - name: "the before position was captured"
    run: assert-evidence wal --where pos=before >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the after position was captured"
    run: assert-evidence wal --where pos=after >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the committed write made the log grow"
    run: assert-evidence verdict --where wal_grew=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
  - name: "the page it changed is still dirty, unwritten to disk"
    run: assert-evidence verdict --where page_still_dirty=true >/dev/null 2>&1 && echo PASS
    expect: "PASS"
solution: |
  PSQL="docker exec -u postgres pg psql -tAc"
  BEFORE=$($PSQL "SELECT pg_current_wal_lsn()")
  cap wal pos=before lsn="$BEFORE"
  docker exec -u postgres pg psql -q -c "INSERT INTO ledger VALUES (1, 100)"
  AFTER=$($PSQL "SELECT pg_current_wal_lsn()")
  cap wal pos=after lsn="$AFTER"
  BYTES=$($PSQL "SELECT pg_wal_lsn_diff('$AFTER', '$BEFORE')")
  grew=$(awk -v d="$BYTES" 'BEGIN{print (d>0)?"true":"false"}')
  cap verdict wal_grew="$grew"
  DIRTY=$($PSQL "SELECT count(*) FROM pg_buffercache WHERE relfilenode = pg_relation_filenode('ledger'::regclass) AND isdirty")
  dirty=$(awk -v d="$DIRTY" 'BEGIN{print (d>0)?"true":"false"}')
  cap verdict page_still_dirty="$dirty"
```

```quiz
id: wal-the-rule
question: "What exactly does the write-ahead rule require?"
options:
  - text: "The log record describing a page change must reach durable storage before the changed page itself is written to disk"
    correct: true
  - text: "Every data page must be written to disk before the transaction that changed it may commit"
    correct: false
  - text: "The log and the data page must be written together in a single atomic disk operation"
    correct: false
  - text: "The data page must be written first, and the log record kept only as a backup copy"
    correct: false
explain: "The rule orders two writes: log first and durable, page afterwards and lazily. That ordering is what lets the data page lag arbitrarily far behind -- the log always holds enough to redo any change whose page write has not happened or was torn by a crash. Requiring the page to be written before commit would throw away the entire speed advantage and reintroduce the torn-page problem the log exists to avoid."
```

```quiz
id: wal-why-log
question: "Why is appending to the WAL and fsyncing it cheaper and safer than writing the changed data pages in place at commit?"
options:
  - text: "The log is one sequential file, so a commit is one ordered append plus one fsync, and a half-written final record is small, checksummed and detectable -- whereas scattered page writes are random I/O and a torn page is undetectable corruption"
    correct: true
  - text: "The log is kept in memory only, so it never needs an fsync at all"
    correct: false
  - text: "Data pages are larger than the disk can write, while log records are not"
    correct: false
  - text: "Writing pages in place cannot be made durable under any circumstances"
    correct: false
explain: "Two wins travel together. Speed: a commit replaces many random page fsyncs with one sequential log fsync, and defers and batches the page writes. Safety: a small, checksummed, in-order log record that is torn by a crash is recognised as incomplete and discarded, while a large data page torn mid-write is structurally broken and silently corrupt. The log is cheap to make durable and the page is not, so you make the log durable and reconstruct the page from it."
```

```quiz
id: wal-commit-returns
question: "`COMMIT` has just returned to your client with `synchronous_commit` on. What is true about where your change lives?"
options:
  - text: "The change is durable in the WAL on disk, but the data page holding the row may still be dirty in memory and not yet written to the data file"
    correct: true
  - text: "Both the WAL record and the data page have been fsynced to disk"
    correct: false
  - text: "Only the data page is on disk; the WAL record is flushed later in the background"
    correct: false
  - text: "Nothing is on disk yet; durability happens at the next checkpoint"
    correct: false
explain: "With synchronous_commit on, COMMIT does not return until the WAL up to its commit record is fsynced, so the change is durable -- in the log. The data page is a separate, lazily written thing; right after commit it is typically still dirty in the buffer pool. You saw exactly this: pg_buffercache reported the ledger page dirty immediately after a committed insert, and only CHECKPOINT cleaned it. Durability is a property of the log, not of the page."
```

```quiz
id: wal-redo-idempotent
question: "During crash recovery the engine replays the log forward. Why can it safely replay a record whose change might already be on the page?"
options:
  - text: "Each page records the LSN of the last record applied to it, so redo compares LSNs and skips any record already reflected -- making replay idempotent even if recovery itself is interrupted and restarted"
    correct: true
  - text: "The engine deletes every data page before recovery, so no change can already be present"
    correct: false
  - text: "Log records are removed as soon as their page is written, so a replayed record is never a duplicate"
    correct: false
  - text: "Recovery runs each record inside a transaction that rolls back on conflict"
    correct: false
explain: "Redo must be idempotent because a crash can happen partway through recovery, forcing recovery to run again over records it has already applied. Postgres stamps each page with the LSN of the last WAL record applied to it; during redo it compares the record's LSN with the page's and applies the record only if the page is behind. Replaying twice therefore yields the same result as replaying once, which is what makes recovery from the log safe to restart."
```

```mistakes
- mistake: "Thinking a committed row is safe only once its data page has been written to disk"
  fix: "A committed row is durable the moment its WAL commit record is fsynced, which is before COMMIT returns. The data page can stay dirty in memory for a long time afterwards and the row is still safe, because recovery will write the page from the log. Durability lives in the log, not in the page."
- mistake: "Assuming the data file is the authoritative copy of the database"
  fix: "The authoritative, durable record of every change is the WAL. The data files are a lazily maintained cache of the log's cumulative effect, allowed to lag behind and even to hold torn pages, because the log can always rebuild them. Back up or replicate without the WAL and you have an inconsistent snapshot."
- mistake: "Writing each changed page in place at commit to be safe"
  fix: "That turns one sequential log fsync into many random page fsyncs and reintroduces the torn-page problem, because a large page write is not atomic across a crash. Let the log be the durable thing and let the pages be written lazily and in batches; that is the entire point of write-ahead logging."
- mistake: "Treating pg_current_wal_lsn values as stable numbers to compare across runs"
  fix: "An LSN is a byte offset into the log that only ever grows and differs run to run. Never assert a specific LSN. Capture two positions and assert the relationship between them -- that the log grew across a committed write -- which holds on any machine and any version."
```
