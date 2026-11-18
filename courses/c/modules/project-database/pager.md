---
id: pager
title: "The pager"
summary: "Treat a file as numbered fixed-size pages, read and write them through a cache, and store the table's rows in a file that survives the process."
minutes: 28
objectives:
  - "Describe a database file as numbered pages and compute a page's byte offset"
  - "Read and write pages with pread and pwrite through a cache that loads a page on first use"
  - "Track dirty pages so that closing the database writes only what changed"
sources:
  - title: "Let's Build a Simple Database: Part 3, An In-Memory, Append-Only, Single-Table Database"
    url: https://cstack.github.io/db_tutorial/parts/part3.html
  - title: "Let's Build a Simple Database: Part 5, Persistence to Disk"
    url: https://cstack.github.io/db_tutorial/parts/part5.html
  - title: "SQLite database file format"
    url: https://www.sqlite.org/fileformat.html
  - title: "pread(2)"
    url: https://man7.org/linux/man-pages/man2/pread.2.html
  - title: "fsync(2)"
    url: https://man7.org/linux/man-pages/man2/fsync.2.html
resources:
  - title: "SQLite: Change in default page size on new databases"
    url: https://www.sqlite.org/pgszchng2016.html
    kind: article
    note: "Why SQLite's default page size is 4096 and what the choice costs and buys."
---

Lesson 1 left the database with a table in an array, and every row gone when the process exits. This lesson puts the rows in a file, and it does so the way every disk-based database does: by never thinking about the file as bytes. The **pager** is the layer that presents the file as an array of **pages**, fixed-size blocks numbered from 0, and everything above it (the tree, the log, the VM) reads and writes pages and nothing else.

## Why pages

A disk, and the operating system's cache in front of it, moves data in blocks, and a read of one byte costs a read of the whole block. A database does the same: its unit of reading, writing, caching, logging and, later in this project, recovery is the page. A page is also what makes the file addressable. Page `n` lives at byte offset `n * PAGE_SIZE`, so finding it is arithmetic, not a search:

```text
file offset     0          512         1024        1536
                +----------+-----------+-----------+-----------+
                | page 0   | page 1    | page 2    | page 3    | ...
                | header   | rows 0-11 | rows 12-23| ...       |
                +----------+-----------+-----------+-----------+
page n starts at n * 512, and the file's size is always a multiple of 512
```

This project's page is 512 bytes, the smallest SQLite allows. Real engines use 4096 or more; a small page means a tree page fills up after a dozen rows, which makes the B+tree of the next lessons visible without thousands of inserts. Every number that depends on it is a macro, and nothing else in the program knows the figure.

## What the pager promises

The interface is seven functions:

```c
#ifndef PAGER_H
#define PAGER_H

#include <stdbool.h>
#include <stdint.h>

#define PAGE_SIZE 512
#define MAX_PAGES 4096
#define PAGE_NONE UINT32_MAX

/* A file seen as numbered pages of PAGE_SIZE bytes, with a cache in front of it.
 * A page pointer stays valid until pager_close: pages are never moved or evicted. */
typedef struct pager pager;

pager *pager_open(const char *path);

/* Page n for reading; nullptr if n is past the end or the read fails. */
uint8_t *pager_get(pager *p, uint32_t n);

/* Page n for writing: the same bytes, marked dirty. */
uint8_t *pager_get_w(pager *p, uint32_t n);

/* A new zeroed page at the end of the file, already dirty; PAGE_NONE if the cache is full. */
uint32_t pager_alloc(pager *p);

uint32_t pager_count(const pager *p);
uint32_t pager_room(const pager *p); /* pages that can still be allocated */

/* Write what is dirty, close the file, free the cache. */
int pager_close(pager *p);

#endif
```

`pager_get` hands you a pointer to the page's 512 bytes **in memory**. The first request for page `n` reads it from the file; later requests return the same pointer, which is the cache. This pager never evicts, so a pointer to a page stays valid until `pager_close`. That rule is deliberate and the tree code relies on it: a function can hold a pointer to a parent page while it allocates a child, and nothing moves. Real caches evict, and then every pointer comes with a pin and an unpin; the simplification costs memory, not correctness.

`pager_get_w` is the same pointer, but it also records that the caller is about to change the page: the **dirty** flag. Closing writes only dirty pages. The split between reading and writing exists so that a `select` over a thousand pages never writes one byte back.

`pager_alloc` extends the file by one page and returns its number. The new page is zeroed, in the cache, and dirty. It reaches the file only when the pager writes it, so allocating a hundred pages costs no I/O until close.

## The code

Here is the whole pager. The struct holds a file descriptor, the number of pages, and two arrays indexed by page number: a pointer to the cached page (`nullptr` until used) and its dirty flag.

```c
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "pager.h"

struct pager {
    int fd;
    uint32_t npages; /* pages in the file, plus pages allocated since it was opened */
    uint8_t *cache[MAX_PAGES]; /* nullptr until a page is first used */
    bool dirty[MAX_PAGES];
};

pager *pager_open(const char *path) {
    int fd = open(path, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return nullptr;
    off_t size = lseek(fd, 0, SEEK_END);
    if (size < 0 || size % PAGE_SIZE != 0) { /* not a whole number of pages: not ours */
        close(fd);
        return nullptr;
    }
    pager *p = calloc(1, sizeof *p);
    if (!p) {
        close(fd);
        return nullptr;
    }
    p->fd = fd;
    p->npages = (uint32_t)(size / PAGE_SIZE);
    return p;
}

uint8_t *pager_get(pager *p, uint32_t n) {
    if (n >= p->npages) return nullptr;
    if (!p->cache[n]) {
        uint8_t *buf = malloc(PAGE_SIZE);
        if (!buf) return nullptr;
        if (pread(p->fd, buf, PAGE_SIZE, (off_t)n * PAGE_SIZE) != PAGE_SIZE) {
            free(buf);
            return nullptr;
        }
        p->cache[n] = buf;
    }
    return p->cache[n];
}

uint8_t *pager_get_w(pager *p, uint32_t n) {
    uint8_t *buf = pager_get(p, n);
    if (buf) p->dirty[n] = true;
    return buf;
}

uint32_t pager_alloc(pager *p) {
    if (p->npages >= MAX_PAGES) return PAGE_NONE;
    uint8_t *buf = calloc(1, PAGE_SIZE);
    if (!buf) return PAGE_NONE;
    uint32_t n = p->npages++;
    p->cache[n] = buf;
    p->dirty[n] = true;
    return n;
}

uint32_t pager_count(const pager *p) { return p->npages; }
uint32_t pager_room(const pager *p) { return MAX_PAGES - p->npages; }

int pager_close(pager *p) {
    int rc = 0;
    for (uint32_t n = 0; n < p->npages; n++) {
        if (p->dirty[n] && pwrite(p->fd, p->cache[n], PAGE_SIZE, (off_t)n * PAGE_SIZE) != PAGE_SIZE)
            rc = -1;
        free(p->cache[n]);
    }
    if (fsync(p->fd) < 0) rc = -1;
    close(p->fd);
    free(p);
    return rc;
}
```

The decisions worth reading twice:

- **`pread` and `pwrite`** take the offset as an argument. `lseek` followed by `read` moves a shared position in the descriptor, so two steps depend on nothing else running between them. A positional call is one step with no hidden state, which is why a database uses it.
- **The size check in `pager_open`.** A file that is not a whole number of pages cannot have been written by this program, and reading it would produce a short page at the end. Refusing it at open is cheaper than finding out later.
- **`calloc` for a new page.** A page is written to the file as it stands in memory, and an allocation that is not zeroed would write whatever the heap held into the database. The mistakes section below shows valgrind catching exactly that.
- **`pager_close` returns an error.** `pwrite` and `fsync` can fail (disk full, I/O error), and a database that cannot tell its caller that the data did not reach the disk is lying. Every return value is checked; `rc` remembers a failure and the loop still frees everything.

## The table on top of it

The store from lesson 1 changes its insides now, not its interface. Page 0 becomes a **header page**: 8 bytes of magic text so the program can recognise its own file, the page size, and the number of rows. The rows follow from page 1, 12 to a page (`512 / 40` is 12, with 32 bytes left over), packed one after another in arrival order:

```text
page 0   "tinydb00" | page size 512 | row count | ...unused...
page 1   row 0  | row 1  | row 2  | ... | row 11 | 32 bytes unused
page 2   row 12 | row 13 | ...
```

Row `i` is therefore at page `1 + i / 12`, byte `(i % 12) * 40`. Insert is that arithmetic, `row_encode`, and an update of the count in the header:

```c
st_status store_insert(store *s, const row *r) {
    uint32_t page = 1 + s->nrows / ROWS_PER_PAGE;
    if (page >= MAX_PAGES) return ST_FULL;
    if (page >= pager_count(s->p)) pager_alloc(s->p);
    uint8_t *pg = pager_get_w(s->p, page);
    if (!pg) return ST_IO;
    row_encode(r, pg + (s->nrows % ROWS_PER_PAGE) * ROW_SIZE);
    s->nrows++;
    put_u32(pager_get_w(s->p, 0) + 12, s->nrows);
    return ST_OK;
}
```

`row_encode` and `row_decode`, given in `row.c`, write a row as 40 bytes: `id` and `age` as little-endian integers through `put_u32` and `get_u32` in `bytes.h`, then the name padded with zeros. They do this with shifts instead of copying the struct's memory. A struct's layout is the compiler's business (padding, field order, the host's byte order), and a file that depends on it would not open on a machine with different choices. Writing each byte explicitly makes the file mean the same thing everywhere. Lesson 11 meets the opposite choice, big-endian, in a file someone else wrote.

## Running it

Build, insert 13 rows (one more than a page holds), and look at the file:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert $i user$i $((i + 20))"; done | ./prog tiny.db | sort | uniq -c
     13 ok
$ ls -l tiny.db
-rw-r--r-- 1 learner learner 1536 Nov 18 21:08 tiny.db
$ od -A d -t x1z -N 24 tiny.db
0000000 74 69 6e 79 64 62 30 30 00 02 00 00 0d 00 00 00  >tinydb00........<
0000016 00 00 00 00 00 00 00 00                          >........<
0000024
```

The file is 1536 bytes, three pages: the header, and two for the 13 rows. The first line of `od` shows the magic text `tinydb00`, then `00 02 00 00` (512, little-endian) and the row count of 13. The data survives a restart:

```console
$ printf 'select\n.exit\n' | ./prog tiny.db | head -3
(1, user1, 21)
(2, user2, 22)
(3, user3, 23)
$ od -A d -t x1z -j 512 -N 48 tiny.db
0000512 01 00 00 00 15 00 00 00 75 73 65 72 31 00 00 00  >........user1...<
0000528 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00  >................<
0000544 00 00 00 00 00 00 00 00 02 00 00 00 16 00 00 00  >................<
0000560
```

The first row starts at byte 512, the start of page 1: its id `01 00 00 00`, its age `15 00 00 00` (21), and its name `user1` followed by zeros.

What this version does not protect against is a crash. The pager writes dirty pages when it closes. A process killed first leaves a file with no rows:

```console
$ rm -f lost.db
$ (printf 'insert 1 ada 36\n'; sleep 3) | timeout -s KILL 1 ./prog lost.db
ok
$ ls -l lost.db
-rw-r--r-- 1 learner learner 0 Nov 18 21:08 lost.db
```

The insert was acknowledged with `ok`, and the file is empty. Making that answer true is lessons 9 and 10.

```quiz
id: pager-offset
question: "With 512-byte pages, at what byte offset of the file does page 7 start, and what is the largest page number a 4096-byte file can hold?"
options:
  - text: "3584, and page 7"
    correct: true
    why: "7 * 512 = 3584. A 4096-byte file holds 8 pages, numbered 0 to 7."
  - text: "3584, and page 8"
    why: "Numbering starts at 0, so 8 pages are 0 through 7. Page 8 would start at byte 4096, which is the end of the file."
  - text: "3072, and page 7"
    why: "3072 is 6 * 512, the start of page 6."
  - text: "3585, and page 7"
    why: "Page 7 starts at its first byte, 3584. Offsets are zero-based, so there is no +1."
explain: "A page's offset is its number times PAGE_SIZE, and a file of N pages numbers them 0 to N - 1."
```

```quiz
id: pager-dirty-trace
question: "A session opens a 3-page database, reads every row (`pager_get` on pages 1 and 2 only), and exits normally. What does `pager_close` write?"
options:
  - text: "Nothing: no page was marked dirty"
    correct: true
    why: "Only pager_get_w sets the dirty flag. Reads leave every flag clear, so close writes no page, and it still fsyncs and frees."
  - text: "Pages 1 and 2, because they were loaded into the cache"
    why: "Being in the cache is not being changed. The dirty flag, not the cache, decides what is written."
  - text: "All three pages, to be safe"
    why: "Rewriting an unchanged page wastes I/O and widens the window in which a crash can damage the file."
  - text: "Page 0 only, to update the header"
    why: "The header changes only when a row is inserted, and a select inserts nothing."
explain: "The cache holds what was read; the dirty flags record what was changed. A select over thousands of pages writes nothing."
```

```quiz
id: pager-insert-trace
question: "After 13 inserts into an empty lesson-2 database and a clean `.exit`, how many bytes is the file, and which page holds row 12 (the 13th row, counting from 0)?"
options:
  - text: "1536 bytes, and page 2"
    correct: true
    why: "Page 0 is the header, rows 0 to 11 fill page 1, and row 12 is the first row of page 2 (1 + 12 / 12). Three pages is 1536 bytes."
  - text: "1024 bytes, and page 1"
    why: "Page 1 holds only 12 rows (480 bytes of 512 used). The 13th row does not fit and starts a new page."
  - text: "1536 bytes, and page 3"
    why: "There is no page 3: the file has pages 0, 1 and 2."
  - text: "6760 bytes, because 13 rows are 40 bytes each"
    why: "Rows are packed into 512-byte pages, and the file is always a whole number of pages."
explain: "Rows per page is 512 / 40 = 12 with 32 bytes wasted, row i lives on page 1 + i / 12, and the file is header plus two pages."
```

```task
id: write-pager
title: Write the pager
goal: |
  In `~/lab/project-database/db`, `pager.c` is a stub where every call fails. Write the seven
  functions of `pager.h`: open the file (creating it, refusing one whose size is not a whole number
  of pages), load pages with `pread` on first use and keep them in the cache, mark pages dirty in
  `pager_get_w`, extend the file with a zeroed page in `pager_alloc` (`PAGE_NONE` when the cache is
  full), and in `pager_close` write only the dirty pages with `pwrite`, `fsync`, close and free.
  The row store on top of it is already written.
hints:
  - "`pread(fd, buf, PAGE_SIZE, (off_t)n * PAGE_SIZE)` returns the bytes read; anything but `PAGE_SIZE` is a failed read."
  - "`pager_get` returns `nullptr` when `n >= p->npages`: a page that does not exist is not loaded, and `pager_alloc` is how pages come to exist."
  - "Free every cached page in `pager_close` even if a `pwrite` failed, and remember the failure in the return value."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/pager.sh
  prepare_pager
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: pages round-trip through the file and only dirty pages are written
    run: |
      cy-test /home/learner/lab/project-database/db <<'C'
      #include <cy/assert.h>
      #include <stdio.h>
      #include <string.h>
      #include "pager.h"
      #define PATH "/tmp/pd-pager.db"
      CY_TEST(round_trip) {
          remove(PATH);
          pager *p = pager_open(PATH);
          CY_ASSERT(p != nullptr);
          CY_ASSERT_EQ(pager_count(p), 0);
          CY_ASSERT(pager_get(p, 0) == nullptr);
          CY_ASSERT_EQ(pager_alloc(p), 0);
          CY_ASSERT_EQ(pager_alloc(p), 1);
          CY_ASSERT_EQ(pager_count(p), 2);
          uint8_t *a = pager_get_w(p, 0);
          CY_ASSERT(a != nullptr);
          CY_ASSERT_EQ(a[PAGE_SIZE - 1], 0);
          CY_ASSERT(pager_get(p, 0) == a);
          strcpy((char *)a, "page zero");
          strcpy((char *)pager_get_w(p, 1) + PAGE_SIZE - 6, "last");
          CY_ASSERT_EQ(pager_close(p), 0);
          p = pager_open(PATH);
          CY_ASSERT(p != nullptr);
          CY_ASSERT_EQ(pager_count(p), 2);
          CY_ASSERT_STR((const char *)pager_get(p, 0), "page zero");
          CY_ASSERT_STR((const char *)pager_get(p, 1) + PAGE_SIZE - 6, "last");
          CY_ASSERT(pager_get(p, 2) == nullptr);
          CY_ASSERT_EQ(pager_close(p), 0);
          FILE *f = fopen(PATH, "rb");
          fseek(f, 0, SEEK_END);
          CY_ASSERT_EQ(ftell(f), 2 * PAGE_SIZE);
          fclose(f);
      }
      CY_TEST(clean_pages_are_not_written) {
          pager *p = pager_open(PATH);
          uint8_t *x = pager_get(p, 0);
          x[0] = 'Z';
          CY_ASSERT_EQ(pager_close(p), 0);
          p = pager_open(PATH);
          CY_ASSERT_EQ(pager_get(p, 0)[0], 'p');
          pager_close(p);
      }
      CY_TEST(partial_file_is_refused) {
          FILE *f = fopen(PATH, "wb");
          fputs("not a whole page", f);
          fclose(f);
          CY_ASSERT(pager_open(PATH) == nullptr);
          remove(PATH);
      }
      C
    expect: ok
  - name: rows survive a restart and the file is whole pages
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-p.db
      for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert $i user$i 30"; done | cy-run $D /tmp/pd-p.db | sort | uniq -c
      wc -c < /tmp/pd-p.db
      printf 'select\n.exit\n' | cy-run $D /tmp/pd-p.db | sed -n '1p;13p'
    expect: |
      13 ok
      1536
      (1, user1, 30)
      (13, user13, 30)
solution: |
  @include shared/pager-solve.sh
  solve_pager
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
A new page is written to the file exactly as it sits in memory. Allocate it with `malloc` instead of
`calloc`, and the page contains whatever the heap held, and that goes into the database file.
Nothing crashes. Valgrind sees the leak of uninitialised bytes into the file:

```console
$ sed -i 's/calloc(1, PAGE_SIZE)/malloc(PAGE_SIZE)/' pager.c
$ gcc -std=c23 -Wall -Wextra -g *.c -o prog
$ printf 'insert 1 ada 36\n.exit\n' | valgrind ./prog fresh.db 2>&1 | grep -E 'Syscall|pager_alloc'
==89569== Syscall param pwrite64(buf) points to uninitialised byte(s)
==89569==    by 0x4001C83: pager_alloc (pager.c:56)
```

The first line is the symptom, bytes the program never wrote about to be written; the second names
the allocation they came from. Besides the privacy leak (stale heap data in a file you hand to
someone), uninitialised page bytes make a database file differ from run to run, which defeats
every byte-for-byte test and every checksum. Zero a page when you create it.
````
