---
id: sqlite-in-production
title: "SQLite in production"
objective: "Configure WAL mode, busy timeouts and synchronous settings, and state the concurrency SQLite really offers."
objectives:
  - "Turn on WAL mode and pair it with synchronous=NORMAL, and say what each setting trades between speed and durability."
  - "Set a busy_timeout and explain the SQLITE_BUSY it prevents, given that only one connection may write at a time."
  - "State SQLite's concurrency model: many readers with one writer under WAL, where the rollback journal lets a reader block a writer."
---

## Journal modes: the rollback journal and WAL

SQLite keeps a whole database in a single file, and protects every change with a second file so a crash leaves the database consistent. The default scheme is the *rollback journal*: before a page is overwritten, its old contents are copied to a `-journal` file, and a crash mid-write rolls the pages back. The alternative, and the one you want for anything concurrent, is the *write-ahead log* (WAL), where a change is appended to a `-wal` file and merged into the database later. The lab is a folder `/home/learner/lab/pr` with a driver `pr.py`; each subcommand makes its own database file and cleans up after itself. Two pragmas name the scheme: `journal_mode` and `synchronous`.

```console runnable
$ python3 pr.py journalmode
########## journalmode
SQLite keeps a database in one file and protects a change with a second file. The
default scheme is the rollback journal: before a write, the old pages are copied to
a journal, and a crash rolls them back. journal_mode and synchronous name the scheme
and how hard the engine syncs to disk:
  default journal_mode: delete -- the rollback journal
  default synchronous:  2 -- 2 is FULL, the safe default
  switch to WAL:        wal -- the write-ahead log
  journal_mode now:     wal -- and it is stored in the db file, so it persists
  reopened connection:  wal -- a new connection inherits WAL from the file
WAL is the mode to choose for anything concurrent; it is a property of the file, set once.
```

Setting `journal_mode=WAL` is a one-time act: the mode is written into the database file's header, so every later connection opens in WAL without being told. Choose it once, at deploy, for any database more than one connection will touch.

## The -wal and -shm files

WAL mode adds two files beside the database. The `-wal` file holds committed transactions that have not yet been folded back into the main file; the `-shm` file is a shared-memory index that lets several connections find their way around the WAL. Seeing them is normal operation, not a sign of a crash.

```console runnable
$ python3 pr.py walfiles
########## walfiles
In WAL mode a committed change is appended to a -wal file and an index lives in a
-shm shared-memory file; the main db file is updated later, at a checkpoint. While a
connection is open the two sidecar files sit beside the database:
  wf.db      -- the database
  wf.db-shm  -- the shared-memory index
  wf.db-wal  -- committed frames not yet checkpointed
the -wal and -shm files are normal operation, not a crash; a clean final close folds them in.
```

The main `.db` file, a `-wal` and a `-shm`: three files are the database now. A clean final close (the last connection detaching) checkpoints the WAL and removes the sidecars; while any connection is open they stay. Copy or back up the set together, never the `.db` alone while the database is live.

## synchronous: how hard to sync to disk

The `synchronous` pragma decides how often SQLite waits for the disk to confirm a write before carrying on. `FULL` (2) is the default and is durable even against sudden power loss. `NORMAL` (1) syncs less and is the right pairing with WAL: it stays durable across an application or OS crash, and risks only the last transaction on a power cut. `OFF` (0) trusts the operating system entirely and can corrupt the database on power loss.

```console runnable
$ python3 pr.py synchronous
########## synchronous
synchronous decides how often the engine waits for the disk to confirm a write. FULL
(2) is durable against power loss; NORMAL (1) is the right pairing with WAL, durable
across an application crash and losing at most the last transaction on power loss; OFF
(0) trusts the OS and can corrupt on power loss.
  default synchronous:    2 -- FULL
  WAL + synchronous=NORMAL: 1 -- the standard production pairing
set journal_mode=WAL and synchronous=NORMAL together: fast, and safe for all but power loss.
```

The production setting is `journal_mode=WAL` with `synchronous=NORMAL`: much faster than FULL, and safe against everything short of a power cut, where it costs at most the most recent transaction. Reserve `FULL` for a database on hardware that can lose power without warning and where that last transaction must never be lost.

## busy_timeout: waiting instead of failing

Only one connection may write to a SQLite database at a time. When a second writer arrives, SQLite returns `SQLITE_BUSY` -- the Python driver raises it as `database is locked`. By default this happens immediately, because the busy timeout is zero. Set `busy_timeout` to a number of milliseconds and the engine retries internally for that long before giving up.

```console runnable
$ python3 pr.py busytimeout
########## busytimeout
Only one connection may write at a time. A second writer gets SQLITE_BUSY at once
unless busy_timeout is set, which tells the engine to keep retrying for that many
milliseconds before giving up:
  default busy_timeout: 0 -- milliseconds; 0 means fail immediately
  after setting 3000:  3000 -- now a blocked writer waits up to 3s
set a busy_timeout of a few seconds so a brief write collision waits instead of erroring.
```

A busy timeout of a few seconds is almost always right: it turns a brief, normal collision between two writers into a short wait rather than an error your application has to catch and retry. Set it on every connection, early, before the first statement.

## Two writers always conflict

The one-writer rule holds in every journal mode. The first connection to take the write lock holds it until it commits; a second writer that arrives meanwhile, with no busy timeout, is refused at once.

```console runnable
$ python3 pr.py twowriters
########## twowriters
Two writers at once always conflict. The first takes the write lock; the second, with
no busy_timeout, is refused immediately:
  writer A holds the write lock after BEGIN IMMEDIATE
  writer B (busy_timeout=0): database is locked
  after A commits, B can write: done
one writer at a time is the rule in every mode; busy_timeout turns a collision into a wait.
```

`BEGIN IMMEDIATE` takes the write lock up front, which is why writer B is refused as soon as it tries the same. Once A commits and releases the lock, B proceeds. A busy timeout would have made B wait for that release rather than raise -- but two writers never run at the same instant.

## WAL lets a reader and the writer run at once

What WAL buys is concurrency between a reader and the writer. A reader opens a *snapshot* of the database as it was when its transaction began; the writer appends a new commit to the WAL without waiting for the reader, and the reader keeps seeing its original snapshot until its own transaction ends.

```console runnable
$ python3 pr.py walreaders
########## walreaders
WAL's gain is that a reader and the writer run at once. A reader sees the snapshot it
began with; the writer commits a new row without being blocked, and the reader does
not see it until the reader's own transaction ends:
  reader A begins; it sees 3 rows
  writer B inserts and commits while A is open: ok
  reader A still sees its snapshot: 3 rows
  after A ends, a fresh read sees: 4 rows
in WAL the writer never blocks a reader and a reader never blocks the writer.
```

Reader A began seeing three rows and still sees three while writer B commits a fourth; only when A ends and reads again does it see four. In WAL mode the writer never blocks a reader and a reader never blocks the writer -- the property that makes SQLite usable under a web server's concurrent requests.

## The rollback journal blocks on an open reader

The rollback journal cannot offer that. To commit, a writer must take the whole file exclusively, and it cannot do so while a reader holds a read lock. The same test in the default mode shows the writer blocked outright.

```console runnable
$ python3 pr.py rollbackblocks
########## rollbackblocks
The rollback journal cannot do that. A writer needs the whole file to itself to
commit, so an open reader blocks the writer's commit outright:
  reader A holds a read lock (rollback-journal mode, not WAL)
  writer B blocked by the open reader: database is locked
this is why WAL matters: without it a long read stalls every write.
```

With reader A holding a read lock in rollback-journal mode, writer B cannot commit and is refused. A single long-running read stalls every write -- which is exactly the problem WAL was designed to remove, and the reason to turn WAL on for any database with concurrent access.

## Checkpointing: folding the WAL back in

The `-wal` file grows as commits accumulate; a *checkpoint* copies its committed frames back into the main database and lets the WAL be reused. SQLite checkpoints automatically every `wal_autocheckpoint` pages (1000 by default), and you can force one with the `wal_checkpoint` pragma.

```console runnable
$ python3 pr.py checkpoint
########## checkpoint
A checkpoint folds the -wal file's committed frames back into the main database. It
runs automatically every wal_autocheckpoint pages, and you can force one:
  wal_autocheckpoint: 1000 -- pages; the automatic trigger
  the -wal file has frames before the checkpoint: True
  wal_checkpoint(TRUNCATE) busy flag: 0 -- 0 means it completed
  the -wal file is truncated to empty after: True
checkpointing is automatic; force TRUNCATE when you want the -wal file emptied on disk.
```

The `TRUNCATE` form checkpoints and then shrinks the `-wal` file back to empty on disk; the busy flag of `0` means it completed with no reader holding it back. You rarely call this by hand -- the automatic checkpoint keeps the WAL bounded -- but `TRUNCATE` is the way to reclaim the `-wal` file's space at a quiet moment.

## The concurrency SQLite really offers

Put the pieces together and the model is simple, and it is the thing to be clear about before you reach for SQLite in a service.

```console runnable
$ python3 pr.py concurrency
########## concurrency
the concurrency SQLite really offers, in one picture:
  rollback journal: many readers OR one writer -- a writer excludes every reader
  WAL:              many readers AND one writer at once -- readers and the writer do not block
  in every mode:    only one writer at a time; a second writer gets SQLITE_BUSY
  busy_timeout:     turns that SQLITE_BUSY into a bounded wait instead of an immediate error
SQLite is built for one writer with many readers; it is not a many-writer database.
```

SQLite is a one-writer, many-reader engine. Under WAL those readers and the single writer run concurrently; under the rollback journal a writer excludes the readers. It serves a web application's read-heavy load very well and is the wrong choice when many clients must write at the same instant -- that is what a client/server database like PostgreSQL is for.

## The rule

Three pragmas and one fact about writers are the whole of running SQLite well.

```console runnable
$ python3 pr.py rule
########## rule
  turn on WAL once (pragma journal_mode=WAL); it is stored in the file and persists
  pair it with synchronous=NORMAL: fast, and safe for all but power loss
  set a busy_timeout so a brief write collision waits instead of raising SQLITE_BUSY
  WAL gives many readers and one writer at once; the rollback journal does not
  only ever one writer at a time -- SQLite is a one-writer, many-reader engine
```

Turn on WAL once and it persists in the file; pair it with `synchronous=NORMAL` for speed that is safe against everything but power loss; set a `busy_timeout` so a brief write collision waits rather than raising `SQLITE_BUSY`; and remember that WAL gives you many readers with one writer, while only ever one connection writes at a time. The next lesson leaves SQLite for MySQL, and builds the same schema on InnoDB to see what a different engine does with the primary key and the row.

```quiz
id: q-pr-journalmode
question: "You run `pragma journal_mode=WAL` once from one connection. What happens to later connections?"
options:
  - text: "They open in WAL too, because the mode is stored in the database file's header and persists."
    correct: true
    explain: "journal_mode=WAL is written into the database file, so every later connection inherits WAL without setting it again."
  - text: "They open in the default rollback-journal mode, since the pragma is per-connection."
    why: "journal_mode is a property of the file, not the connection; once set to WAL it persists for all later connections."
  - text: "They fail until each one also runs the pragma."
    why: "No connection needs to repeat the pragma; the WAL mode is already recorded in the file header."
  - text: "Only connections from the same process inherit WAL."
    why: "Any connection from any process that opens the file sees WAL, because the mode lives in the file, not the process."
```

```quiz
id: q-pr-walfiles
question: "In WAL mode you see a `-wal` and a `-shm` file beside the database. What are they?"
options:
  - text: "The `-wal` file holds committed frames not yet checkpointed; the `-shm` file is a shared-memory index into the WAL. Both are normal."
    correct: true
    explain: "WAL mode keeps committed-but-uncheckpointed changes in the -wal file and an index to them in the -shm file; they are normal operation, not a crash."
  - text: "Leftover temporary files from a crash that should be deleted."
    why: "They are not crash debris; they are how WAL works. Deleting them under a live database would lose committed data."
  - text: "Backups of the database that SQLite writes automatically."
    why: "Neither file is a backup; the -wal holds pending frames and the -shm is an index. To back up, copy all three together."
  - text: "The rollback journal and its index."
    why: "The rollback journal is a -journal file used in the default mode; -wal and -shm belong to WAL mode specifically."
```

```quiz
id: q-pr-synchronous
question: "What is the standard production pairing of journal_mode and synchronous, and what does it risk?"
options:
  - text: "`journal_mode=WAL` with `synchronous=NORMAL`: fast and durable across a crash, risking at most the last transaction on a power cut."
    correct: true
    explain: "WAL plus NORMAL is the recommended pairing: durable across application and OS crashes, losing only the most recent transaction if power is cut mid-write."
  - text: "WAL with synchronous=OFF, which is fully durable."
    why: "OFF is not durable; it can corrupt the database on power loss. The safe fast pairing is WAL with NORMAL."
  - text: "The rollback journal with synchronous=FULL, the only safe option."
    why: "FULL is safe but slower, and WAL+NORMAL is the standard production choice; the rollback journal is not required for safety."
  - text: "WAL with synchronous=FULL, which is required for WAL to work."
    why: "WAL works with NORMAL and that is the recommended pairing; FULL is heavier and only needed where even the last transaction must survive power loss."
```

```quiz
id: q-pr-busytimeout
question: "By default, what happens when a second connection tries to write while another holds the write lock?"
options:
  - text: "It fails immediately with SQLITE_BUSY (`database is locked`), because the default busy_timeout is 0."
    correct: true
    explain: "With busy_timeout at its default of 0, a blocked writer is refused at once; setting a timeout makes it retry internally for that many milliseconds."
  - text: "It waits indefinitely until the lock is free."
    why: "SQLite does not wait forever; with the default timeout of 0 it returns SQLITE_BUSY immediately. A busy_timeout sets a bounded wait."
  - text: "Both writes are merged automatically."
    why: "SQLite does not merge concurrent writes; the second writer is refused with SQLITE_BUSY unless a busy_timeout lets it wait for the lock."
  - text: "The second write silently overwrites the first."
    why: "Nothing is overwritten; the one-writer rule means the second writer gets SQLITE_BUSY rather than clobbering the first."
```

```quiz
id: q-pr-twowriters
question: "Two connections both run `BEGIN IMMEDIATE` to write, with no busy_timeout. What is the outcome?"
options:
  - text: "The first takes the write lock and proceeds; the second is refused with `database is locked` until the first commits."
    correct: true
    explain: "Only one writer holds the lock at a time; BEGIN IMMEDIATE on the second connection is refused immediately when no busy_timeout is set."
  - text: "Both proceed, because WAL allows two concurrent writers."
    why: "WAL allows concurrent readers with one writer, not two writers; the second BEGIN IMMEDIATE is refused."
  - text: "Both are refused, because BEGIN IMMEDIATE always conflicts with itself."
    why: "The first BEGIN IMMEDIATE succeeds and takes the lock; only the second is refused while the first holds it."
  - text: "The second waits forever until the first commits."
    why: "With no busy_timeout the second does not wait; it is refused immediately with SQLITE_BUSY."
```

```quiz
id: q-pr-walreaders
question: "In WAL mode, a reader begins a transaction seeing 3 rows; a writer then commits a 4th. What does the reader see next?"
options:
  - text: "Still 3 rows -- the reader holds the snapshot it began with until its transaction ends, then a fresh read sees 4."
    correct: true
    explain: "A WAL reader sees a stable snapshot from the start of its transaction; the writer's new commit is invisible to it until it ends and reads again."
  - text: "4 rows immediately, because the commit is global."
    why: "The reader's snapshot is fixed at the start of its transaction; it does not see the new row until that transaction ends."
  - text: "An error, because the writer's commit invalidated the read."
    why: "The commit does not disturb the open reader at all; WAL lets them run concurrently, and the reader keeps its snapshot."
  - text: "3 rows forever, even in a new transaction."
    why: "The snapshot lasts only for the current transaction; once the reader ends and reads again it sees the 4th row."
```

```quiz
id: q-pr-rollback
question: "In the default rollback-journal mode, a reader holds a read lock and a writer tries to commit. What happens?"
options:
  - text: "The writer is blocked and refused (`database is locked`), because a rollback-journal commit needs exclusive access the open reader denies."
    correct: true
    explain: "Under the rollback journal a writer must take the whole file to commit; an open reader blocks it, which is the limitation WAL removes."
  - text: "The writer commits normally, as in WAL mode."
    why: "Only WAL lets a writer commit alongside a reader; in rollback-journal mode the open reader blocks the writer's commit."
  - text: "The reader is forcibly ended so the writer can commit."
    why: "SQLite does not evict the reader; the writer is the one refused, with SQLITE_BUSY, until the reader finishes."
  - text: "Both are rolled back to avoid a deadlock."
    why: "There is no deadlock and no rollback of the reader; the writer simply cannot get the exclusive lock and is refused."
```

```quiz
id: q-pr-checkpoint
question: "What does a WAL checkpoint do, and when does it happen on its own?"
options:
  - text: "It copies the -wal file's committed frames into the main database; it runs automatically every wal_autocheckpoint pages (1000 by default)."
    correct: true
    explain: "A checkpoint folds committed WAL frames back into the .db file and frees the WAL to be reused; SQLite triggers one automatically at the autocheckpoint threshold."
  - text: "It deletes uncommitted transactions from the WAL."
    why: "A checkpoint moves committed frames into the database; it does not discard transactions. Uncommitted data was never in the WAL to begin with."
  - text: "It must be run by hand or the WAL grows forever."
    why: "The automatic checkpoint at wal_autocheckpoint pages keeps the WAL bounded; manual checkpointing is only occasionally useful, as with TRUNCATE to reclaim space."
  - text: "It switches the database back to rollback-journal mode."
    why: "Checkpointing does not change the journal mode; it only merges the WAL into the database while the file stays in WAL mode."
```

```quiz
id: q-pr-model
question: "Which sentence best states SQLite's concurrency model?"
options:
  - text: "One writer at a time, with many concurrent readers under WAL; the rollback journal lets a writer exclude readers."
    correct: true
    explain: "SQLite is a one-writer, many-reader engine: WAL runs readers and the single writer at once, while the rollback journal has a writer exclude readers."
  - text: "Many writers and many readers concurrently, like a client/server database."
    why: "SQLite allows only one writer at a time; concurrent many-writer workloads are what a client/server engine like PostgreSQL is for."
  - text: "One connection total; SQLite cannot be used concurrently at all."
    why: "SQLite supports many concurrent readers (and, under WAL, a concurrent writer); it is only multiple simultaneous writers it does not allow."
  - text: "Readers block each other, so only one reader runs at a time."
    why: "Readers never block other readers; many can read at once. The single-access rule applies to the writer."
```

## Practical tasks

```task
id: pr-t1
title: "Journal modes and durability"
folder: /home/learner/lab/pr-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pr-t1
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/pr.py $W/pr.py
  echo "setup done"
goal: |
  A folder with `pr.py` is ready; each subcommand makes its own database and cleans up. Record the journal modes, the WAL sidecar files, the synchronous setting and the page size.
  journal.txt: the default rollback journal, switching to WAL, and that WAL persists in the file.
  walfiles.txt: the -wal and -shm files that WAL adds beside the database.
  synchronous.txt: the synchronous levels and the WAL + NORMAL production pairing.
  pagesize.txt: the page size, set at creation, and the cache size.
hints:
  - 'The subcommands are journalmode, walfiles, synchronous and pagesize, one per file.'
  - 'The default journal_mode is delete (the rollback journal); WAL is set with pragma journal_mode=WAL.'
  - 'WAL mode is stored in the database header, so it persists across connections.'
  - 'The production pairing is journal_mode=WAL with synchronous=NORMAL.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pr-t1
  W=/home/learner/lab/pr-t1
  echo "=== the rollback journal and switching to WAL" > $W/journal.txt
  python3 pr.py journalmode >> $W/journal.txt
  echo "=== the -wal and -shm sidecar files" > $W/walfiles.txt
  python3 pr.py walfiles >> $W/walfiles.txt
  echo "=== synchronous levels and the WAL+NORMAL pairing" > $W/synchronous.txt
  python3 pr.py synchronous >> $W/synchronous.txt
  echo "=== the page size, fixed at creation" > $W/pagesize.txt
  python3 pr.py pagesize >> $W/pagesize.txt
  cd $W
  for F in journal.txt walfiles.txt synchronous.txt pagesize.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' journal.txt walfiles.txt synchronous.txt pagesize.txt
  ls -1 journal.txt walfiles.txt synchronous.txt pagesize.txt
checks:
  - name: "the rollback journal and switching to WAL"
    run: cd /home/learner/lab/pr-t1 && test -s journal.txt && cat journal.txt
    expect: |
      === the rollback journal and switching to WAL
      ########## journalmode
      SQLite keeps a database in one file and protects a change with a second file. The
      default scheme is the rollback journal: before a write, the old pages are copied to
      a journal, and a crash rolls them back. journal_mode and synchronous name the scheme
      and how hard the engine syncs to disk:
        default journal_mode: delete -- the rollback journal
        default synchronous:  2 -- 2 is FULL, the safe default
        switch to WAL:        wal -- the write-ahead log
        journal_mode now:     wal -- and it is stored in the db file, so it persists
        reopened connection:  wal -- a new connection inherits WAL from the file
      WAL is the mode to choose for anything concurrent; it is a property of the file, set once.
  - name: "the -wal and -shm sidecar files"
    run: cd /home/learner/lab/pr-t1 && test -s walfiles.txt && cat walfiles.txt
    expect: |
      === the -wal and -shm sidecar files
      ########## walfiles
      In WAL mode a committed change is appended to a -wal file and an index lives in a
      -shm shared-memory file; the main db file is updated later, at a checkpoint. While a
      connection is open the two sidecar files sit beside the database:
        wf.db      -- the database
        wf.db-shm  -- the shared-memory index
        wf.db-wal  -- committed frames not yet checkpointed
      the -wal and -shm files are normal operation, not a crash; a clean final close folds them in.
  - name: "synchronous levels and the WAL+NORMAL pairing"
    run: cd /home/learner/lab/pr-t1 && test -s synchronous.txt && cat synchronous.txt
    expect: |
      === synchronous levels and the WAL+NORMAL pairing
      ########## synchronous
      synchronous decides how often the engine waits for the disk to confirm a write. FULL
      (2) is durable against power loss; NORMAL (1) is the right pairing with WAL, durable
      across an application crash and losing at most the last transaction on power loss; OFF
      (0) trusts the OS and can corrupt on power loss.
        default synchronous:    2 -- FULL
        WAL + synchronous=NORMAL: 1 -- the standard production pairing
      set journal_mode=WAL and synchronous=NORMAL together: fast, and safe for all but power loss.
  - name: "the page size, fixed at creation"
    run: cd /home/learner/lab/pr-t1 && test -s pagesize.txt && cat pagesize.txt
    expect: |
      === the page size, fixed at creation
      ########## pagesize
      the database is a sequence of fixed-size pages; the size is set at creation and cannot
      change afterwards without a VACUUM that rewrites the whole file:
        default page_size: 4096 -- bytes
        cache_size:        -2000 -- pages the engine keeps in memory (negative means KiB)
      the 4096-byte page is the right default; change it only before the first table is made.
```

```task
id: pr-t2
title: "The busy timeout and the writers"
folder: /home/learner/lab/pr-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pr-t2
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/pr.py $W/pr.py
  echo "setup done"
goal: |
  The same driver is ready here. Record the busy timeout, the two-writer conflict, WAL reader/writer concurrency, and the rollback journal blocking a writer.
  busy.txt: the default busy_timeout of 0 and setting it to wait instead of failing.
  twowriters.txt: the first writer taking the lock and the second refused.
  walreaders.txt: a reader keeping its snapshot while the writer commits, in WAL.
  rollback.txt: a reader blocking the writer's commit in the default rollback-journal mode.
hints:
  - 'The subcommands are busytimeout, twowriters, walreaders and rollbackblocks, one per file.'
  - 'The default busy_timeout is 0: a blocked writer fails immediately with SQLITE_BUSY.'
  - 'Only one connection may write at a time; the second writer is refused with database is locked.'
  - 'In WAL a reader sees a stable snapshot and does not block the writer; in the rollback journal an open reader blocks the writer''s commit.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pr-t2
  W=/home/learner/lab/pr-t2
  echo "=== the busy timeout, default 0" > $W/busy.txt
  python3 pr.py busytimeout >> $W/busy.txt
  echo "=== two writers conflict, the second refused" > $W/twowriters.txt
  python3 pr.py twowriters >> $W/twowriters.txt
  echo "=== WAL: a reader and the writer run at once" > $W/walreaders.txt
  python3 pr.py walreaders >> $W/walreaders.txt
  echo "=== the rollback journal blocks on an open reader" > $W/rollback.txt
  python3 pr.py rollbackblocks >> $W/rollback.txt
  cd $W
  for F in busy.txt twowriters.txt walreaders.txt rollback.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' busy.txt twowriters.txt walreaders.txt rollback.txt
  ls -1 busy.txt twowriters.txt walreaders.txt rollback.txt
checks:
  - name: "the busy timeout, default 0"
    run: cd /home/learner/lab/pr-t2 && test -s busy.txt && cat busy.txt
    expect: |
      === the busy timeout, default 0
      ########## busytimeout
      Only one connection may write at a time. A second writer gets SQLITE_BUSY at once
      unless busy_timeout is set, which tells the engine to keep retrying for that many
      milliseconds before giving up:
        default busy_timeout: 0 -- milliseconds; 0 means fail immediately
        after setting 3000:  3000 -- now a blocked writer waits up to 3s
      set a busy_timeout of a few seconds so a brief write collision waits instead of erroring.
  - name: "two writers conflict, the second refused"
    run: cd /home/learner/lab/pr-t2 && test -s twowriters.txt && cat twowriters.txt
    expect: |
      === two writers conflict, the second refused
      ########## twowriters
      Two writers at once always conflict. The first takes the write lock; the second, with
      no busy_timeout, is refused immediately:
        writer A holds the write lock after BEGIN IMMEDIATE
        writer B (busy_timeout=0): database is locked
        after A commits, B can write: done
      one writer at a time is the rule in every mode; busy_timeout turns a collision into a wait.
  - name: "WAL: a reader and the writer run at once"
    run: cd /home/learner/lab/pr-t2 && test -s walreaders.txt && cat walreaders.txt
    expect: |
      === WAL: a reader and the writer run at once
      ########## walreaders
      WAL's gain is that a reader and the writer run at once. A reader sees the snapshot it
      began with; the writer commits a new row without being blocked, and the reader does
      not see it until the reader's own transaction ends:
        reader A begins; it sees 3 rows
        writer B inserts and commits while A is open: ok
        reader A still sees its snapshot: 3 rows
        after A ends, a fresh read sees: 4 rows
      in WAL the writer never blocks a reader and a reader never blocks the writer.
  - name: "the rollback journal blocks on an open reader"
    run: cd /home/learner/lab/pr-t2 && test -s rollback.txt && cat rollback.txt
    expect: |
      === the rollback journal blocks on an open reader
      ########## rollbackblocks
      The rollback journal cannot do that. A writer needs the whole file to itself to
      commit, so an open reader blocks the writer's commit outright:
        reader A holds a read lock (rollback-journal mode, not WAL)
        writer B blocked by the open reader: database is locked
      this is why WAL matters: without it a long read stalls every write.
```

```task
id: pr-t3
title: "Checkpointing and the model"
folder: /home/learner/lab/pr-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/pr-t3
  rm -rf $W; mkdir -p $W; cd $W
  cp /var/tmp/pr.py $W/pr.py
  echo "setup done"
goal: |
  The driver is ready here too. Record checkpointing, what persists against what is per-connection, the concurrency model, and the rule.
  checkpoint.txt: a forced checkpoint folding WAL frames in and emptying the -wal file.
  persist.txt: journal_mode persisting in the file while synchronous is per-connection.
  model.txt: SQLite's concurrency model stated in one picture.
  rule.txt: the rule for running SQLite in production.
hints:
  - 'The subcommands are checkpoint, persist, concurrency and rule, one per file.'
  - 'A checkpoint copies committed WAL frames into the database; wal_checkpoint(TRUNCATE) also empties the -wal file.'
  - 'journal_mode is stored in the file and persists; synchronous resets to FULL on each new connection.'
  - 'SQLite is a one-writer, many-reader engine: WAL runs readers with the writer, the rollback journal does not.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/pr-t3
  W=/home/learner/lab/pr-t3
  echo "=== checkpointing folds the WAL into the database" > $W/checkpoint.txt
  python3 pr.py checkpoint >> $W/checkpoint.txt
  echo "=== WAL persists, synchronous is per-connection" > $W/persist.txt
  python3 pr.py persist >> $W/persist.txt
  echo "=== the concurrency model in one picture" > $W/model.txt
  python3 pr.py concurrency >> $W/model.txt
  echo "=== the rule for running SQLite well" > $W/rule.txt
  python3 pr.py rule >> $W/rule.txt
  cd $W
  for F in checkpoint.txt persist.txt model.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' checkpoint.txt persist.txt model.txt rule.txt
  ls -1 checkpoint.txt persist.txt model.txt rule.txt
checks:
  - name: "checkpointing folds the WAL into the database"
    run: cd /home/learner/lab/pr-t3 && test -s checkpoint.txt && cat checkpoint.txt
    expect: |
      === checkpointing folds the WAL into the database
      ########## checkpoint
      A checkpoint folds the -wal file's committed frames back into the main database. It
      runs automatically every wal_autocheckpoint pages, and you can force one:
        wal_autocheckpoint: 1000 -- pages; the automatic trigger
        the -wal file has frames before the checkpoint: True
        wal_checkpoint(TRUNCATE) busy flag: 0 -- 0 means it completed
        the -wal file is truncated to empty after: True
      checkpointing is automatic; force TRUNCATE when you want the -wal file emptied on disk.
  - name: "WAL persists, synchronous is per-connection"
    run: cd /home/learner/lab/pr-t3 && test -s persist.txt && cat persist.txt
    expect: |
      === WAL persists, synchronous is per-connection
      ########## persist
      journal_mode=WAL is written into the database header, so it outlives the connection
      that set it: every later connection opens in WAL without setting it again.
        set by connection 1: wal
        read by connection 2: wal -- inherited from the file
        synchronous, by contrast, is per-connection and resets to 2 on a fresh connection
      set journal_mode once at deploy; set synchronous (and busy_timeout) on every connection.
  - name: "the concurrency model in one picture"
    run: cd /home/learner/lab/pr-t3 && test -s model.txt && cat model.txt
    expect: |
      === the concurrency model in one picture
      ########## concurrency
      the concurrency SQLite really offers, in one picture:
        rollback journal: many readers OR one writer -- a writer excludes every reader
        WAL:              many readers AND one writer at once -- readers and the writer do not block
        in every mode:    only one writer at a time; a second writer gets SQLITE_BUSY
        busy_timeout:     turns that SQLITE_BUSY into a bounded wait instead of an immediate error
      SQLite is built for one writer with many readers; it is not a many-writer database.
  - name: "the rule for running SQLite well"
    run: cd /home/learner/lab/pr-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule for running SQLite well
      ########## rule
        turn on WAL once (pragma journal_mode=WAL); it is stored in the file and persists
        pair it with synchronous=NORMAL: fast, and safe for all but power loss
        set a busy_timeout so a brief write collision waits instead of raising SQLITE_BUSY
        WAL gives many readers and one writer at once; the rollback journal does not
        only ever one writer at a time -- SQLite is a one-writer, many-reader engine
```
