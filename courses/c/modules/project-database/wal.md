---
id: wal
title: "Write-ahead logging"
summary: "Make every statement a durable unit: append the changed pages to a log, fsync the log, and only later copy the pages into the database file."
minutes: 35
objectives:
  - "Explain why writing a multi-page change straight into the database file can leave it broken, and what a write-ahead log changes"
  - "Write log frames with a commit mark and a chained checksum, and fsync before acknowledging"
  - "Describe a checkpoint: copying logged pages into the file, then emptying the log"
sources:
  - title: "SQLite: Write-Ahead Logging"
    url: https://www.sqlite.org/wal.html
  - title: "SQLite: Atomic Commit In SQLite"
    url: https://www.sqlite.org/atomiccommit.html
  - title: "SQLite: WAL-mode file format"
    url: https://www.sqlite.org/walformat.html
  - title: "fsync(2)"
    url: https://man7.org/linux/man-pages/man2/fsync.2.html
resources:
  - title: "Wikipedia: Fowler-Noll-Vo hash function"
    url: https://en.wikipedia.org/wiki/Fowler%E2%80%93Noll%E2%80%93Vo_hash_function
    kind: article
    note: "The checksum this project chains over log frames, with its offset basis and prime."
---

The database now answers queries, but it keeps one promise very badly: that a row it said `ok` to is a row it has. The pager writes dirty pages to the file when the program closes, so a process that is killed first loses everything since it started. That is the loss lesson 2 demonstrated. There is a second, quieter problem, which the tree makes possible and which needs no kill signal to explain: a single insert can change several pages, and nothing makes them reach the disk together.

## Half a split

The 13th insert splits the leaf. It writes four pages: the old leaf (page 1) with half its rows, a new leaf (page 2) with the rest, a new root (page 3), and the header (page 0), which now names page 3 as the root. The pager writes them one `pwrite` at a time. If the process dies after some of them and before the others, the file holds pieces of two different trees. Here is that state, made by hand. A file with 12 rows, and the same file after the 13th insert, and then a file that has taken only some of the new pages:

```console
$ gcc -std=c23 -Wall -Wextra -g *.c -o prog
$ (for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "insert into users values ($i, 'u$i', 30)"; done) | ./prog before.db > /dev/null
$ cp before.db torn1.db; cp before.db torn2.db
$ echo "insert into users values (13, 'u13', 30)" | ./prog before.db
ok
$ ls -l before.db
-rw-r--r-- 1 learner learner 2048 Nov 18 21:23 before.db
$ dd if=before.db of=torn1.db bs=512 count=1 skip=1 seek=1 conv=notrunc status=none
$ printf '.btree\n.check\n.exit\n' | ./prog torn1.db
leaf page 1 (6 rows: 1 2 3 4 5 6)
tree ok: 6 rows in 1 leaves, 1 levels
$ dd if=before.db of=torn2.db bs=512 count=1 conv=notrunc status=none
$ printf '.check\n.exit\n' | ./prog torn2.db
tree broken: page 3: cannot be read
```

`torn1.db` took only page 1, the left half of the split leaf. It is a valid tree, with six rows. Rows 7 to 12 are gone, and nothing anywhere says so: no error, no failed check. `torn2.db` took only the header, which now points at a root page that was never written, so the file is broken outright. Neither state is "before" and neither is "after". A crash can leave a file in either.

The remedy is the oldest idea in databases: **write ahead**. Before a change touches the database file, describe it in a separate **log**, and make the log durable. Then the file may be updated at leisure, in any order, and a crash during the update is harmless, because the log says what the final state was supposed to be and can be applied again.

## The log

The log is a second file next to the database, `tiny.db.wal`. It begins with a 16-byte header and then holds **frames**, one page each:

```text
tiny.db.wal
  bytes 0..15     "DBWAL001" | page size (u32) | 4 reserved
  frame 0         page number (u32) | commit (u32) | checksum (u32) | 512 bytes of page
  frame 1         ...
  frame n

one frame = 12 + 512 = 524 bytes, so frame k starts at 16 + k * 524
```

A frame is a complete copy of a page as it should be after the change. That makes it a **redo** log: to apply it, copy the page into the file at `page number * 512`. It does not matter whether the file already holds that page, or the old one, or half of the new one. Copying it again gives the same result, and that idempotence is what makes recovery safe to interrupt.

One transaction, here one statement, is a group of consecutive frames. All frames of the group carry a commit field of 0, except the last, which carries the **commit mark**: the size of the database in pages after the change. A group whose last frame is not there is not committed. That is the whole atomicity story. The 13th insert writes four frames, pages 0, 1, 2 and 3, and the one for page 3 says 4.

The **checksum** protects against a frame that did not make it whole to the disk. It is FNV-1a over the frame's page number, its commit field and the 512 bytes of the page, started not from a fixed value but from the previous frame's checksum. The chain means that a frame is valid only in its place: a frame left over from an earlier life of the log, or one whose predecessor is damaged, does not check out.

## Commit

The pager, given, commits like this:

```c
int pager_commit(pager *p) {
    uint32_t last = PAGE_NONE;
    for (uint32_t n = 0; n < p->npages; n++)
        if (p->dirty[n]) last = n;
    if (last == PAGE_NONE) return 0;

    for (uint32_t n = 0; n < p->npages; n++) {
        if (!p->dirty[n]) continue;
        /* the last frame of the group carries the commit mark: the file size in pages */
        if (wal_append(p->log, n, p->cache[n], n == last ? p->npages : 0) < 0) return -1;
        p->dirty[n] = false;
        p->logged[n] = true;
    }
    if (wal_sync(p->log) < 0) return -1;
    return wal_frames(p->log) >= CHECKPOINT_FRAMES ? checkpoint(p) : 0;
}
```

It collects the dirty pages in page order, appends a frame for each (the last carrying the commit mark), then calls `wal_sync`, an `fsync` on the log. The sync is what makes the commit real. The `write` calls only handed the bytes to the operating system's cache; if the machine lost power now they would be gone. `fsync` returns when the data is on stable storage, and only after it returns is it honest to say `ok`. `db.c` calls `store_commit` after every successful statement and prints `ok` after it returns, so the order the user sees (`ok`, then the loss of power) is the order the disk saw.

The database file is **not touched** at commit. The pages stay in the cache, marked as logged and no longer dirty. They are written to the file later, by a **checkpoint**: copy every logged page into the file, `fsync` the file, and only then empty the log.

```c
static int checkpoint(pager *p) {
    for (uint32_t n = 0; n < p->npages; n++) {
        if (!p->logged[n]) continue;
        if (pwrite(p->fd, p->cache[n], PAGE_SIZE, (off_t)n * PAGE_SIZE) != PAGE_SIZE) return -1;
        p->logged[n] = false;
    }
    if (fsync(p->fd) < 0) return -1;
    return wal_reset(p->log);
}
```

The order matters twice. The file is synced before the log is emptied, so that at no instant are the changes in neither place. And the pager checkpoints on a clean close and whenever the log passes 64 frames, so that the log does not grow forever.

## The code you write

`wal.c` is the log: open it, append a frame, sync, reset, count. The pager above is its only caller:

```c
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "bytes.h"
#include "wal.h"

struct wal {
    int fd;
    uint32_t nframes;
    uint32_t ck; /* checksum of the last frame written */
};

uint32_t wal_checksum(uint32_t seed, const uint8_t *buf, size_t n) {
    uint32_t h = seed;
    for (size_t i = 0; i < n; i++) {
        h ^= buf[i];
        h *= 16777619u;
    }
    return h;
}

/* Empty the file and write the header. */
static int start_log(int fd) {
    uint8_t h[WAL_HEADER] = {0};
    memcpy(h, WAL_MAGIC, 8);
    put_u32(h + 8, PAGE_SIZE);
    if (ftruncate(fd, 0) < 0) return -1;
    return pwrite(fd, h, WAL_HEADER, 0) == WAL_HEADER ? 0 : -1;
}

wal *wal_open(const char *path) {
    int fd = open(path, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return nullptr;
    wal *w = calloc(1, sizeof *w);
    if (!w || start_log(fd) < 0) {
        close(fd);
        free(w);
        return nullptr;
    }
    w->fd = fd;
    w->ck = CK_SEED;
    return w;
}

int wal_append(wal *w, uint32_t pageno, const uint8_t *page, uint32_t commit) {
    uint8_t f[FRAME_SIZE];
    put_u32(f, pageno);
    put_u32(f + 4, commit);
    memcpy(f + FRAME_HEADER, page, PAGE_SIZE);

    uint32_t ck = wal_checksum(w->ck, f, 8);
    ck = wal_checksum(ck, f + FRAME_HEADER, PAGE_SIZE);
    put_u32(f + 8, ck);

    off_t off = WAL_HEADER + (off_t)w->nframes * FRAME_SIZE;
    if (pwrite(w->fd, f, FRAME_SIZE, off) != FRAME_SIZE) return -1;
    w->ck = ck;
    w->nframes++;
    return 0;
}

int wal_sync(wal *w) { return fsync(w->fd); }

int wal_reset(wal *w) {
    if (start_log(w->fd) < 0 || fsync(w->fd) < 0) return -1;
    w->nframes = 0;
    w->ck = CK_SEED;
    return 0;
}

uint32_t wal_frames(const wal *w) { return w->nframes; }

void wal_close(wal *w) {
    close(w->fd);
    free(w);
}
```

`start_log` empties the file with `ftruncate` and writes the header. It is used by `wal_open`, which starts a fresh log each time (for this lesson), and by `wal_reset`, after a checkpoint. `wal_append` builds the frame in a stack buffer, computes the chained checksum, and writes the whole 524 bytes at the next frame's offset with one `pwrite`. The checksum is FNV-1a: XOR in the byte, multiply by the prime 16777619, and it runs one byte at a time over the 8 header bytes and then the page. The `w->ck` field is the chain: it holds the checksum of the last frame written, and is where the next one starts.

`wal.h` documents the format and holds the constants. `wal_recover`, which would read a log back after a crash, is in `recover.c` and is a stub that does nothing until the next lesson.

## A crash, on demand

To see the log work without waiting for a real power cut, the REPL has one more dot-command. `.crash` calls `raise(SIGKILL)`: the process is destroyed by the kernel without running `atexit`, without flushing stdio, without closing a file. It is what a power cut looks like from inside:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\n.crash\n" | ./prog tiny.db
ok
ok
Killed
$ ls -l tiny.db tiny.db.wal
-rw-r--r-- 1 learner learner    0 Nov 18 21:23 tiny.db
-rw-r--r-- 1 learner learner 2112 Nov 18 21:23 tiny.db.wal
$ od -A d -t x1z -N 44 tiny.db.wal
0000000 44 42 57 41 4c 30 30 31 00 02 00 00 00 00 00 00  >DBWAL001........<
0000016 00 00 00 00 00 00 00 00 1d 87 87 8a 74 69 6e 79  >............tiny<
0000032 64 62 30 31 00 02 00 00 01 00 00 00              >db01........<
0000044
```

The process printed `ok` twice and then died. The database file is empty, 0 bytes: nothing was checkpointed. The log is 2112 bytes, 16 for the header and four frames of 524. Two of the frames are the header page and the root leaf, written when the database was created, and one is each insert. The `od` output shows the header (`DBWAL001`, then `00 02 00 00`, the page size) and the start of the first frame: page number 0, and a commit field of 0, because it is not the last in its group.

The data is safe, in the log. This lesson stops there, because nothing reads the log back. Open the same file again:

```console
$ printf "select * from users\n.exit\n" | ./prog tiny.db
$ ls -l tiny.db tiny.db.wal
-rw-r--r-- 1 learner learner 1024 Nov 18 21:23 tiny.db
-rw-r--r-- 1 learner learner   16 Nov 18 21:23 tiny.db.wal
```

The rows are not there. `wal_open` starts a new log, so the old one was thrown away, and `wal_recover` does nothing. Making that second open find the rows is the next lesson. A clean exit, by contrast, checkpoints:

```console
$ rm tiny.db tiny.db.wal
$ printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\n.exit\n" | ./prog tiny.db
ok
ok
$ ls -l tiny.db tiny.db.wal
-rw-r--r-- 1 learner learner 1024 Nov 18 21:23 tiny.db
-rw-r--r-- 1 learner learner   16 Nov 18 21:23 tiny.db.wal
$ printf "select * from users\n.exit\n" | ./prog tiny.db
(1, ada, 36)
(2, bo, 20)
```

The file has two pages, its header and the leaf, and the log is back to its 16 header bytes.

```quiz
id: wal-fsync-order
question: "A session inserts a row. In which order must these happen so that a row the user was told `ok` about survives a power cut?"
options:
  - text: "Append the frames to the log, fsync the log, then print ok"
    correct: true
    why: "`write` only hands data to the OS cache. Only after fsync returns is it on stable storage, and only then is it honest to acknowledge. The database file need not be touched at all."
  - text: "Print ok, then append and fsync the log"
    why: "A crash between the two leaves a user who was told the row is stored and a log that does not have it."
  - text: "Write the pages to the database file, then append to the log"
    why: "That is write-behind, not write-ahead. The point of the log is that the file may be updated later because the log already has the change."
  - text: "Append the frames to the log, then print ok, and fsync at the next checkpoint"
    why: "Frames that were written but not synced can be lost with the OS cache. The sync has to come before the acknowledgement."
explain: "Durability is the order: the change reaches stable storage, via fsync, and only then is the user told. The log gives that order for one sequential write instead of several scattered ones."
```

```quiz
id: wal-frames-trace
question: "A leaf split writes the old leaf (page 1), a new leaf (page 2), a new root (page 3) and the header (page 0). What frames does `pager_commit` append, and which carries the commit mark?"
options:
  - text: "Four frames, for pages 0, 1, 2 and 3 in that order, and the frame for page 3 carries the mark (the database size, 4)"
    correct: true
    why: "pager_commit walks the pages in order and appends a frame for each dirty one. The last dirty page, 3, is the one flagged with the new size of the database in pages."
  - text: "Four frames, and each carries the mark, so each is committed on its own"
    why: "If every frame were a commit, a crash after the first would apply half a split. Only the last frame marks the group complete."
  - text: "One frame, for the header, because the others are reachable from it"
    why: "The log must hold every changed page, or redoing it would not rebuild the tree."
  - text: "Four frames in the order the split changed them: 1, 2, 3, 0"
    why: "The order is by page number. Any order works, since the group is applied only as a whole, but pager_commit does not track the order of changes."
explain: "A transaction is a run of frames up to a commit mark. Everything before the mark is provisional until the marked frame is safely on disk."
```

```quiz
id: wal-checksum-chain
question: "Each frame's checksum starts from the previous frame's checksum rather than from a constant. What does that buy?"
options:
  - text: "A frame is only valid after the exact frames before it: stale or reordered frames, or one after a damaged frame, fail the check"
    correct: true
    why: "The checksum depends on the whole history of the log. Replaying an old frame in the wrong position, or any frame after a corrupt one, produces a different value."
  - text: "The checksum is faster to compute"
    why: "Chaining costs nothing extra but does not speed up anything."
  - text: "The checksum can then be recovered from the frames if it is lost"
    why: "A checksum is a check, not a backup. It cannot recreate the data it protects."
  - text: "It makes the log smaller, because the chain replaces the page numbers"
    why: "The page number is still stored in each frame. The chain only affects the checksum value."
explain: "A chained checksum ties each frame to its position, so a log's valid prefix ends exactly at the first frame that does not belong."
```

```task
id: write-wal
title: Write the log
goal: |
  In `~/lab/project-database/db`, `wal.c` is a stub where nothing can be logged, so the database
  cannot open. Write the functions of `wal.h` (all except `wal_recover`): `wal_checksum` is FNV-1a
  (xor the byte, multiply by 16777619, from the seed); `wal_open` creates or empties the file and
  writes the 16-byte header (the magic, the page size as a little-endian u32, zeros); `wal_append`
  builds one 524-byte frame (page number, commit, chained checksum, the page) and writes it at
  `16 + frames * 524`; `wal_sync` is `fsync`; `wal_reset` empties the file back to the header and
  restarts the chain; `wal_frames` and `wal_close` finish the set. The pager that commits through
  them is already written.
hints:
  - "The checksum of a frame is `wal_checksum(w->ck, frame, 8)` continued over the page bytes with the result as the new seed; store it at offset 8 and keep it in `w->ck`."
  - "`start_log` is shared by `wal_open` and `wal_reset`: `ftruncate(fd, 0)` and then `pwrite` the header."
  - "Put the integers into the frame with `put_u32` from `bytes.h`, never by casting the buffer."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/wal.sh
  prepare_wal
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: frames have the documented layout and a chained checksum
    run: |
      cy-test /home/learner/lab/project-database/db <<'C'
      #define _POSIX_C_SOURCE 200809L
      #include <cy/assert.h>
      #include <stdio.h>
      #include <string.h>
      #include "bytes.h"
      #include "wal.h"
      #define PATH "/tmp/pd-wal-unit.wal"
      static size_t slurp(uint8_t *buf, size_t cap) {
          FILE *f = fopen(PATH, "rb");
          size_t n = f ? fread(buf, 1, cap, f) : 0;
          if (f) fclose(f);
          return n;
      }
      CY_TEST(checksum_is_fnv1a) {
          CY_ASSERT_EQ(wal_checksum(CK_SEED, (const uint8_t *)"a", 1), 0xe40c292c);
          CY_ASSERT_EQ(wal_checksum(CK_SEED, (const uint8_t *)"foobar", 6), 0xbf9cf968);
          CY_ASSERT_EQ(wal_checksum(CK_SEED, (const uint8_t *)"", 0), CK_SEED);
      }
      CY_TEST(frame_layout) {
          remove(PATH);
          wal *w = wal_open(PATH);
          CY_ASSERT(w != nullptr);
          CY_ASSERT_EQ(wal_frames(w), 0);
          uint8_t page[PAGE_SIZE];
          memset(page, 0xAB, sizeof page);
          CY_ASSERT_EQ(wal_append(w, 7, page, 0), 0);
          CY_ASSERT_EQ(wal_append(w, 3, page, 9), 0);
          CY_ASSERT_EQ(wal_sync(w), 0);
          CY_ASSERT_EQ(wal_frames(w), 2);
          static uint8_t file[4096];
          size_t n = slurp(file, sizeof file);
          CY_ASSERT_EQ(n, WAL_HEADER + 2 * FRAME_SIZE);
          CY_ASSERT(memcmp(file, "DBWAL001", 8) == 0);
          CY_ASSERT_EQ(get_u32(file + 8), PAGE_SIZE);
          const uint8_t *f0 = file + WAL_HEADER, *f1 = f0 + FRAME_SIZE;
          CY_ASSERT_EQ(get_u32(f0), 7);
          CY_ASSERT_EQ(get_u32(f0 + 4), 0);
          CY_ASSERT_EQ(get_u32(f1), 3);
          CY_ASSERT_EQ(get_u32(f1 + 4), 9);
          CY_ASSERT_EQ(f1[FRAME_HEADER], 0xAB);
          CY_ASSERT_EQ(f1[FRAME_SIZE - 1], 0xAB);
          uint32_t c0 = wal_checksum(wal_checksum(CK_SEED, f0, 8), f0 + FRAME_HEADER, PAGE_SIZE);
          CY_ASSERT_EQ(get_u32(f0 + 8), c0);
          uint32_t c1 = wal_checksum(wal_checksum(c0, f1, 8), f1 + FRAME_HEADER, PAGE_SIZE);
          CY_ASSERT_EQ(get_u32(f1 + 8), c1);
          CY_ASSERT_EQ(wal_reset(w), 0);
          CY_ASSERT_EQ(wal_frames(w), 0);
          CY_ASSERT_EQ(slurp(file, sizeof file), WAL_HEADER);
          wal_close(w);
          remove(PATH);
      }
      C
    expect: ok
  - name: after a crash the log holds the commits and the file has nothing
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-wal.db /tmp/pd-wal.db.wal
      printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\n.crash\n" | cy-run $D /tmp/pd-wal.db
      wc -c < /tmp/pd-wal.db.wal
      wc -c < /tmp/pd-wal.db
    expect: |
      ok
      ok
      2112
      0
  - name: a clean exit checkpoints into the file and empties the log
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-wal2.db /tmp/pd-wal2.db.wal
      printf "insert into users values (1, 'ada', 36)\ninsert into users values (2, 'bo', 20)\n.exit\n" | cy-run $D /tmp/pd-wal2.db >/dev/null
      wc -c < /tmp/pd-wal2.db.wal
      wc -c < /tmp/pd-wal2.db
      printf "select * from users\n.exit\n" | $D/prog /tmp/pd-wal2.db
    expect: |
      16
      1024
      (1, ada, 36)
      (2, bo, 20)
  - name: a split logs all four pages of the change
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-wal3.db /tmp/pd-wal3.db.wal
      (for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert into users values ($i, 'u$i', 30)"; done; echo .crash) | cy-run $D /tmp/pd-wal3.db > /dev/null
      wc -c < /tmp/pd-wal3.db.wal
    expect: "9448"
solution: |
  @include shared/wal-solve.sh
  solve_wal
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
After a checkpoint the log must be emptied, truly emptied. Write the reset as "overwrite the header"
and skip the `ftruncate`, and a clean exit leaves the old frames behind the header. Every statement
still works, so nothing complains, but the file that was supposed to hold 16 bytes does not:

```console
$ rm -f tiny.db tiny.db.wal
$ sed -i '/ftruncate(fd, 0)/d' wal.c
$ gcc -std=c23 -Wall -Wextra -g *.c -o prog
$ printf "insert into users values (1, 'ada', 36)\n.exit\n" | ./prog tiny.db
ok
$ ls -l tiny.db.wal
-rw-r--r-- 1 learner learner 1588 Nov 18 21:23 tiny.db.wal
```

Those leftover bytes are valid frames. The first frame of a log is chained from the same starting
seed every time, so a frame from the previous life of the log checks out in the new one. A recovery
that reads such a log replays a transaction that was already applied, over pages that have moved on
since. SQLite closes this hole with a random salt in every log header, and this project closes it
the simple way: the log is truncated to the header, always.
````
