---
id: recovery
title: "Recovery"
summary: "Read the log back when the database opens: replay every committed transaction, ignore the torn tail, and prove it by killing the process mid-write."
minutes: 35
objectives:
  - "Replay a write-ahead log into the database file, applying a transaction only when its commit frame is reached"
  - "Stop at the first short or damaged frame, and explain why everything after it is discarded"
  - "Test recovery by killing the process, tearing the log by hand, and checking the tree afterwards"
sources:
  - title: "SQLite: Write-Ahead Logging"
    url: https://www.sqlite.org/wal.html
  - title: "SQLite: WAL-mode file format"
    url: https://www.sqlite.org/walformat.html
  - title: "pread(2)"
    url: https://man7.org/linux/man-pages/man2/pread.2.html
  - title: "ftruncate(2)"
    url: https://man7.org/linux/man-pages/man2/ftruncate.2.html
resources:
  - title: "SQLite: How SQLite Is Tested (crash and I/O error tests)"
    url: https://www.sqlite.org/testing.html
    kind: article
    note: "How a real database proves recovery: simulated power loss and I/O failure at every step."
---

Last lesson ended with a file that remembered a crash and an `open` that forgot it: the log held two committed rows, and the next start threw the log away. This lesson reads it. Recovery is a function that runs once, at open, before the pager looks at the database file, and its whole job is to make the file equal to what the log says it should be.

## What is in a log after a crash

A process can die at any instruction. What it leaves in the log is always a run of frames that begins at the header and ends somewhere, in one of three ways:

```text
log after a crash:

   header | frames of txn A .. commit | frames of txn B .. commit | frames of txn C ...  (ends)
                                                                     ^ no commit frame yet
   header | txn A .. commit | txn B .. commit | txn C .. | half a frame
   header | txn A .. commit | txn B .. commit | txn C .. commit | garbage
```

In every case a prefix of whole transactions is complete, and after it comes something that is not: frames without their commit, a frame cut short by the crash, or bytes that are not a frame at all. Recovery's rule is the one the commit mark was designed for. Apply the complete prefix. Ignore the rest. Transactions A and B were acknowledged to the user, because their `fsync` had returned. C was not, and the user was never told it succeeded, so dropping it breaks no promise.

The rule needs a way to find where the valid prefix ends, and the chained checksum is it. Read frames from the start, recomputing each checksum from the previous one. The first frame whose checksum does not match, or that is shorter than a frame, is where the log's valid part stops.

## Replay

```text
open the log; if it is missing or its header is not ours: nothing to do
ck = seed; pending = []
for each frame, in order:
    read 524 bytes; if short, stop
    recompute its checksum from ck; if it differs from the stored one, stop
    ck = the checksum; add the frame to pending
    if its commit field is not 0:
        write every pending frame's page into the database file; pending = []
drop whatever is still pending
fsync the database file
truncate the log to nothing
```

The frames of a transaction are held in memory and written into the file only when its commit frame arrives. That is the one place the algorithm can be wrong in a way that looks right. Apply each frame as soon as it is read, and a transaction torn halfway reaches the file halfway, and you have rebuilt exactly the broken tree lesson 9 started from, only now with the log's blessing. The mistakes section below does it on purpose.

The order at the end is the other half. The database file is synced before the log is truncated. If the machine dies between the two, the log is still there, and the next open replays it again onto pages that already hold the same bytes. Recovery is **idempotent**: running it twice gives the same file as running it once, so a crash during recovery is just another crash for recovery to recover from.

## The code you write

```c
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "bytes.h"
#include "wal.h"

/* Apply the frames of one committed transaction to the database file. */
static int apply(int dfd, const uint8_t *frames, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) {
        const uint8_t *f = frames + (size_t)i * FRAME_SIZE;
        off_t at = (off_t)get_u32(f) * PAGE_SIZE;
        if (pwrite(dfd, f + FRAME_HEADER, PAGE_SIZE, at) != PAGE_SIZE) return -1;
    }
    return 0;
}

int wal_recover(const char *dbpath, const char *walpath) {
    int wfd = open(walpath, O_RDWR);
    if (wfd < 0) return errno == ENOENT ? 0 : -1;

    uint8_t h[WAL_HEADER];
    if (pread(wfd, h, WAL_HEADER, 0) != WAL_HEADER || memcmp(h, WAL_MAGIC, 8) != 0 ||
        get_u32(h + 8) != PAGE_SIZE) {
        close(wfd); /* no usable log: nothing to replay */
        return 0;
    }
    int dfd = open(dbpath, O_RDWR | O_CREAT, 0644);
    if (dfd < 0) {
        close(wfd);
        return -1;
    }

    uint8_t *pending = nullptr; /* frames of the transaction being read */
    uint32_t npending = 0, cap = 0;
    uint32_t ck = CK_SEED;
    int committed = 0, rc = 0;
    off_t off = WAL_HEADER;
    uint8_t f[FRAME_SIZE];

    while (pread(wfd, f, FRAME_SIZE, off) == FRAME_SIZE) { /* a short read is a torn tail */
        uint32_t sum = wal_checksum(ck, f, 8);
        sum = wal_checksum(sum, f + FRAME_HEADER, PAGE_SIZE);
        if (sum != get_u32(f + 8)) break; /* damaged or left over from before: stop */
        ck = sum;
        off += FRAME_SIZE;

        if (npending == cap) {
            cap = cap ? cap * 2 : 8;
            uint8_t *grown = realloc(pending, (size_t)cap * FRAME_SIZE);
            if (!grown) {
                rc = -1;
                break;
            }
            pending = grown;
        }
        memcpy(pending + (size_t)npending++ * FRAME_SIZE, f, FRAME_SIZE);

        if (get_u32(f + 4) != 0) { /* the commit frame: the whole group counts now */
            if (apply(dfd, pending, npending) < 0) {
                rc = -1;
                break;
            }
            npending = 0;
            committed++;
        }
    }
    free(pending); /* frames after the last commit belong to a transaction that never finished */

    if (rc == 0 && committed > 0 && fsync(dfd) < 0) rc = -1;
    if (rc == 0 && (ftruncate(wfd, 0) < 0 || fsync(wfd) < 0)) rc = -1;
    close(dfd);
    close(wfd);
    return rc;
}
```

Some details, all about what C makes you spell out.

`pread` with an offset reads a frame at a known position with no hidden state. It returns the number of bytes read, and `== FRAME_SIZE` is both the success test and the torn-tail test: a short read at the end of the file is the signature of a crash in the middle of a `pwrite`. The loop's condition is that call.

`pending` is a heap buffer that grows by doubling, one whole frame at a time, so applying a transaction is a walk over contiguous memory. It is `free`d on every path, which is why the cleanup is at the bottom and not after each `break`. The frames after the last commit are in `pending` when the loop ends, and freeing them is how they are dropped.

`rc` records a failure and the function still goes on to close both descriptors. An I/O error during recovery is serious, and `wal_recover` returns -1, which makes `pager_open` fail, which makes the REPL print `cannot open`. A database that cannot recover should refuse to open, not guess.

`wal_open`, called next by `pager_open`, creates a fresh log, so the log is empty again whether or not there was anything to replay.

## Killing it

There are three ways to interrupt a write, and a trustworthy recovery test uses all of them.

**On demand.** `.crash` kills the process at a chosen moment. Three inserts, then death:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\ninsert into users values (3, 'cy', 50)\n.crash\n" | ./prog tiny.db
ok
ok
ok
Killed
$ ls -l tiny.db tiny.db.wal
-rw-r--r-- 1 learner learner    0 Nov 18 21:24 tiny.db
-rw-r--r-- 1 learner learner 2636 Nov 18 21:24 tiny.db.wal
$ printf "select * from users\n.check\n.exit\n" | ./prog tiny.db
(1, ada, 36)
(2, bo, 20)
(3, cy, 50)
tree ok: 3 rows in 1 leaves, 1 levels
$ ls -l tiny.db tiny.db.wal
-rw-r--r-- 1 learner learner 1024 Nov 18 21:24 tiny.db
-rw-r--r-- 1 learner learner   16 Nov 18 21:24 tiny.db.wal
```

The first start after the crash found a database file of 0 bytes and a log of five frames. Recovery wrote the pages into the file, truncated the log, and the pager opened a database with three rows in it. Last lesson the same sequence printed nothing.

**By tearing the log by hand.** A file is just bytes, and `truncate` can cut it where a crash might have. The 13th insert is the one that splits, so its transaction is four frames. Cut 100 bytes off the end of the log, into the middle of its last frame:

```console
$ rm tiny.db tiny.db.wal
$ (for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert into users values ($i, 'u$i', 30)"; done; echo .crash) | ./prog tiny.db > /dev/null
Killed
$ ls -l tiny.db.wal
-rw-r--r-- 1 learner learner 9448 Nov 18 21:24 tiny.db.wal
$ truncate -s -100 tiny.db.wal
$ printf ".check\nselect id from users\n.exit\n" | ./prog tiny.db | head -4
tree ok: 12 rows in 1 leaves, 1 levels
(1)
(2)
(3)
```

Twelve rows, a consistent one-leaf tree. The thirteenth insert is gone, and so is all of its split: not one of the three pages that were whole in the log reached the file. A transaction commits as a whole or not at all. Garbage after the last commit is ignored the same way:

```console
$ rm tiny.db tiny.db.wal
$ printf "insert into users values (1, 'ada', 36)\n.crash\n" | ./prog tiny.db
ok
Killed
$ printf 'garbage that is not a frame' >> tiny.db.wal
$ printf "select * from users\n.exit\n" | ./prog tiny.db
(1, ada, 36)
```

**By a real kill.** The cases above are the ones you thought of. A real kill lands anywhere. Feed the REPL twenty thousand inserts, kill it after one second without warning, and compare what it acknowledged with what it kept:

```console
$ rm -f tiny.db tiny.db.wal
$ awk 'BEGIN { for (i = 1; i <= 20000; i++) printf "insert into users values (%d, \047u%d\047, 30)\n", i, i }' > bulk.sql
$ timeout -s KILL 1 ./prog tiny.db < bulk.sql > answers.txt
$ acked=$(grep -c '^ok' answers.txt); rows=$(printf 'select id from users\n.exit\n' | ./prog tiny.db | wc -l); echo "acknowledged $acked, found $rows"
acknowledged 1488, found 1489
$ printf '.check\n.exit\n' | ./prog tiny.db
tree ok: 1489 rows in 248 leaves, 6 levels
```

The numbers change every run, since the kill lands at a different instruction every time. What does not change is the relation between them: `found` is `acknowledged` or one more. Every row the REPL said `ok` to is in the database, and the one more is a row whose `fsync` finished at the instant the process died, before its `ok` was flushed. The first two statements of the check are the promise lesson 9 made, and this is the first time it has been tested rather than argued. The REPL flushes `stdout` after every line for exactly this reason: an `ok` that the kernel never received is an `ok` the test cannot count.

```quiz
id: recovery-which-pages
question: "The log holds three transactions: A (2 frames, commit mark on the second), B (3 frames, commit mark on the third) and C (2 frames, no commit mark). Recovery runs. Which frames are written into the database file?"
options:
  - text: "The 5 frames of A and B; C's 2 frames are dropped"
    correct: true
    why: "A and B each end in a commit frame, so each is applied as a whole. C never reached its commit frame, so it is not part of the database."
  - text: "All 7 frames, since they are all valid frames"
    why: "A valid frame in an uncommitted transaction is still provisional. Applying it would reintroduce the half-written tree the log exists to prevent."
  - text: "Only the 2 frames of A, because recovery stops at the first transaction"
    why: "Recovery replays every committed transaction in order, not just the first."
  - text: "The 5 frames of A and B, and the first frame of C, because it was written before the crash"
    why: "Being written before the crash is not enough. A transaction counts only if its commit frame made it."
explain: "The commit frame is the only thing that makes a group of frames real. Everything after the last one is thrown away."
```

```quiz
id: recovery-bad-checksum
question: "Transaction B is 3 frames and its second frame has a damaged page (its checksum does not match). A is complete before it, and C is complete and committed after it. What does recovery leave in the database?"
options:
  - text: "Only A: it stops at B's damaged frame, so B is incomplete and C is unreachable"
    correct: true
    why: "The checksums are chained, so nothing after a bad frame can be trusted, and the replay stops there. B never reached its commit frame, and C is beyond the stop."
  - text: "A and C: B is skipped, and the replay carries on"
    why: "Every frame's checksum is computed from its predecessor's. After a damaged frame the chain is broken, so C's frames could not verify even if the bytes are intact."
  - text: "A, B and C, since the damaged frame's page number is probably still valid"
    why: "Applying a frame with a bad checksum writes unknown bytes into the file."
  - text: "Nothing: one bad frame voids the whole log"
    why: "A is complete and committed before the damage. Discarding it would lose acknowledged data."
explain: "The log's valid part is its longest prefix of verified frames, and only the committed transactions inside that prefix count."
```

```quiz
id: recovery-idempotent
question: "The machine loses power while recovery is copying pages into the database file, before it has truncated the log. What happens on the next start?"
options:
  - text: "Recovery runs again over the same log and writes the same pages again, and the end result is the same as if it had never been interrupted"
    correct: true
    why: "Each frame is a whole page image. Writing it twice leaves the same bytes, and the log is truncated only after the file is synced, so the log is still there."
  - text: "The database is corrupt, because pages were half applied"
    why: "That would be so if the log had been emptied first. The order, file synced then log truncated, keeps the log until the file is safe."
  - text: "The log is gone, so the pages written so far are all there is"
    why: "The log is truncated only at the very end. A crash before that leaves it intact."
  - text: "The program refuses to start until the log is deleted by hand"
    why: "Recovery needs no help. Running it again is how it recovers from itself."
explain: "Redo frames are full page images, so replaying them is idempotent, and the file is synced before the log is emptied. Crash anywhere, run it again."
```

```task
id: write-recovery
title: Write recovery
goal: |
  In `~/lab/project-database/db`, `recover.c` is a stub: `wal_recover` returns without reading the
  log, so a database that crashed opens empty. Write it. If the log is missing, return 0; if its
  header is not ours (the magic, then the page size), return 0 too. Read frames from the start with
  `pread`, stopping at a short frame or at the first checksum that does not match the chain from
  `CK_SEED`. Hold a transaction's frames in memory and write them into the database file with
  `pwrite` at `page number * PAGE_SIZE` only when a frame with a non-zero commit field arrives. At
  the end drop the uncommitted frames, `fsync` the file, then truncate the log. Return -1 on an
  I/O error. The pager already calls it before it opens anything.
hints:
  - "A frame is valid when `wal_checksum(wal_checksum(ck, f, 8), f + FRAME_HEADER, PAGE_SIZE)` equals `get_u32(f + 8)`; the next frame's `ck` is that value."
  - "Keep the pending frames in one `realloc`ed buffer and apply them all at the commit frame; the commit field is `get_u32(f + 4)`."
  - "Sync the database file first (`fsync(dfd)`), then `ftruncate(wfd, 0)`: the log must outlive the changes it describes."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/recovery.sh
  prepare_recovery
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: a database that crashed after commits opens with its rows
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-rec.db /tmp/pd-rec.db.wal
      printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\ninsert into users values (3, 'cy', 50)\n.crash\n" | cy-run $D /tmp/pd-rec.db > /dev/null
      printf "select * from users\n.check\n.exit\n" | $D/prog /tmp/pd-rec.db | sed 's/ in .*//'
      wc -c < /tmp/pd-rec.db.wal
      printf "select name from users\n.exit\n" | $D/prog /tmp/pd-rec.db
    expect: |
      (1, ada, 36)
      (2, bo, 20)
      (3, cy, 50)
      tree ok: 3 rows
      16
      (ada)
      (bo)
      (cy)
  - name: a torn tail drops the whole last transaction, never half of it
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-rec2.db /tmp/pd-rec2.db.wal
      (for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert into users values ($i, 'u$i', 30)"; done; echo .crash) | cy-run $D /tmp/pd-rec2.db > /dev/null
      truncate -s -100 /tmp/pd-rec2.db.wal
      printf ".check\nselect id from users\n.exit\n" | $D/prog /tmp/pd-rec2.db | sed 's/ in .*//' | sed -n '1p;2p;$p'
      printf "select id from users\n.exit\n" | $D/prog /tmp/pd-rec2.db | wc -l
    expect: |
      tree ok: 12 rows
      (1)
      (12)
      12
  - name: bytes after the last commit are ignored
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-rec3.db /tmp/pd-rec3.db.wal
      printf "insert into users values (1, 'ada', 36)\n.crash\n" | cy-run $D /tmp/pd-rec3.db > /dev/null
      printf 'garbage that is not a frame' >> /tmp/pd-rec3.db.wal
      printf "select * from users\n.exit\n" | $D/prog /tmp/pd-rec3.db
    expect: "(1, ada, 36)"
  - name: killing the process mid-stream loses nothing it acknowledged
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-rec4.db /tmp/pd-rec4.db.wal
      cy-build $D > /dev/null
      awk 'BEGIN { for (i = 1; i <= 20000; i++) printf "insert into users values (%d, \047u%d\047, 30)\n", i, i }' > /tmp/pd-rec4.sql
      timeout -s KILL 1 $D/prog /tmp/pd-rec4.db < /tmp/pd-rec4.sql > /tmp/pd-rec4.out
      acked=$(grep -c '^ok' /tmp/pd-rec4.out)
      rows=$(printf 'select id from users\n.exit\n' | $D/prog /tmp/pd-rec4.db | wc -l)
      if [ "$rows" -ge "$acked" ] && [ "$rows" -le $((acked + 1)) ]; then echo kept; else echo "acked $acked found $rows"; fi
      printf '.check\n.exit\n' | $D/prog /tmp/pd-rec4.db | sed 's/^\(tree ok\): .*/\1/'
      [ "$acked" -gt 0 ] && echo progress
    expect: |
      kept
      tree ok
      progress
solution: |
  @include shared/recovery-solve.sh
  solve_recovery
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
The one change that turns recovery into a source of corruption is applying frames as they are
read, before their transaction's commit frame has arrived. Here the test `get_u32(f + 4) != 0`
is replaced with `1`, so every frame is applied at once. The tear from the lesson, 100 bytes off the
log, leaves the first three pages of the split in the log, and they all reach the file:

```console
$ rm tiny.db tiny.db.wal
$ (for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert into users values ($i, 'u$i', 30)"; done; echo .crash) | ./prog tiny.db > /dev/null
Killed
$ truncate -s -100 tiny.db.wal
$ sed -i 's/if (get_u32(f + 4) != 0) {/if (1) {/' recover.c
$ gcc -std=c23 -Wall -Wextra -g *.c -o prog
$ printf '.check\n.exit\n' | ./prog tiny.db
tree broken: page 3: cannot be read
```

The header page was among them, and it now names page 3 as the root, but page 3 is the frame the
tear cut off. This is `torn2.db` from the last lesson again, produced this time by a recovery that
was supposed to prevent it. The commit mark exists so that the question "may I apply this?" has a
one-bit answer, and recovery has to ask it before it writes.
````
