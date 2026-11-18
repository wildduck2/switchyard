---
id: reading-sqlite
title: "Reading a real SQLite file"
summary: "Open a database file written by the real sqlite3, read its 100-byte header and the first page, and list its tables, in big-endian integers and varints."
minutes: 35
objectives:
  - "Read the fields of SQLite's file header at their documented offsets, in big-endian byte order"
  - "Decode a varint and a record header, and walk the cell pointer array of a b-tree page"
  - "Compare SQLite's page layout with the one built in this project, and name the choices that differ"
sources:
  - title: "SQLite database file format"
    url: https://www.sqlite.org/fileformat.html
  - title: "SQLite: The SQLite file format, 2nd edition"
    url: https://www.sqlite.org/fileformat2.html
  - title: "SQLite: Write-Ahead Logging file format"
    url: https://www.sqlite.org/walformat.html
  - title: "cppreference: fread"
    url: https://en.cppreference.com/w/c/io/fread
resources:
  - title: "SQLite: Dbstat virtual table"
    url: https://www.sqlite.org/dbstat.html
    kind: reference
    note: "A way to inspect the pages of a real database from inside SQL, for checking what a hand-written reader finds."
---

For ten lessons you have worked inside a file format you designed: little-endian integers, 512-byte pages, a tree whose root is named in a header. It is tempting to think of that as the way a database file looks. This lesson opens one that was not designed by you. The file format of SQLite is the most widely deployed in the world, it is fully documented, and it is organised around the ideas you built: fixed-size pages, a B-tree per table, a header in front. The differences are the lesson. You will read a file written by the real `sqlite3` command, check your reading against the tool's own, and see where an industrial format made different choices.

## A file written by someone else

The sandbox has the real `sqlite3`. Make a database with two tables and an index, and one with a different page size, and ask the tool about the first:

```console
$ sqlite3 real.db "create table users (id integer primary key, name text, age integer); insert into users values (1,'ada',36),(2,'bo',20); create table orders (id integer primary key, user_id integer); create index orders_user on orders(user_id);"
$ sqlite3 small.db "pragma page_size=1024; create table t(a); create table u(b);"
$ ls -l real.db small.db
-rw-r--r-- 1 learner learner 16384 Nov 18 21:27 real.db
-rw-r--r-- 1 learner learner  3072 Nov 18 21:27 small.db
$ sqlite3 real.db ".dbinfo" | head -8
database page size:  4096
write format:        1
read format:         1
reserved bytes:      0
file change counter: 4
database page count: 4
freelist page count: 0
schema cookie:       3
```

`real.db` is 16384 bytes, four pages of 4096: page 1, one page for each table's tree, one for the index. Now the first 112 bytes, which is where all of this lesson's information lives:

```console
$ od -A d -t x1z -N 112 real.db
0000000 53 51 4c 69 74 65 20 66 6f 72 6d 61 74 20 33 00  >SQLite format 3.<
0000016 10 00 01 01 00 40 20 20 00 00 00 04 00 00 00 04  >.....@  ........<
0000032 00 00 00 00 00 00 00 00 00 00 00 03 00 00 00 04  >................<
0000048 00 00 00 00 00 00 00 00 00 00 00 01 00 00 00 00  >................<
0000064 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00  >................<
0000080 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 04  >................<
0000096 00 2e 7a 71 0d 00 00 00 03 0f 02 00 0f a4 0f 4c  >..zq...........L<
0000112
```

## The header

The first 100 bytes are the **database header**, and the first 16 of them are a magic string, `SQLite format 3` and a NUL. That is the first thing to check, because a program that opens any file it is given needs to know whether this is one of its own. Then fixed fields at documented offsets, of which this lesson reads six:

```text
offset  size  field
     0    16  "SQLite format 3\0"
    16     2  page size in bytes (the value 1 means 65536)         10 00  = 4096
    28     4  size of the database in pages                        00 00 00 04  = 4
    44     4  schema format number                                 00 00 00 04  = 4
    56     4  text encoding: 1 UTF-8, 2 UTF-16le, 3 UTF-16be        00 00 00 01  = UTF-8
    60     4  user version                                          00 00 00 00
```

Look at the page size: `10 00`. Your own pages store 512 as `00 02 00 00`, least significant byte first. SQLite's integers are **big-endian**: the most significant byte first, so `10 00` is `0x1000`, 4096, and the same two bytes read the other way would be 16. Neither order is better. What matters is that the file format fixes one, and that the reader says which. C itself has no opinion about byte order, which is why the code reads one byte at a time and combines them with shifts:

```c
static uint32_t be16(const uint8_t *p) { return (uint32_t)p[0] << 8 | p[1]; }
```

The page size is two bytes because it was chosen in 2004, and 65536 does not fit in two, so SQLite stores 1 for it. That one-off is the kind of detail a format collects, and a reader must know it.

## Page 1

A SQLite database is a collection of **b-trees** in pages, and page 1 holds the first of them. Page 1 is special: its first 100 bytes are the database header, so its own page header starts at byte 100. It begins with a type byte, and the tree it describes is the one that lists everything in the database:

```text
offset 100   0d            page type: 0x0d table leaf, 0x05 table interior, 0x0a index leaf, 0x02 index interior
       101   00 00         start of the first free block (0 = none)
       103   00 03         number of cells: 3
       105   0f 02         start of the cell content area: 0x0f02 = 3842
       107   00            fragmented free bytes
       108   0f a4  0f 4c  0f 02    the cell pointer array: one 2-byte offset per cell, in key order
```

This is the tree your own pages build, in a different arrangement. Where your leaf has a header and then cells of fixed size packed from the front, a SQLite leaf has a header, an **array of pointers**, and cells of any length packed from the **back** of the page toward the front. Cells vary in size (a row can be a few bytes or a few kilobytes), so they cannot be found by multiplying an index, and the pointer array is the index. The free space is the gap between the end of the array and the start of the cells. The first pointer, `0fa4`, is a cell near the end of the page, because it was written first.

The tree on page 1 is a table called **`sqlite_master`**, with one row for every table, index and view in the file. Its columns are type, name, tbl_name, rootpage and sql. That is the catalog your project does without: SQLite stores its schema as a table inside the file, in the same format as the data, and the `rootpage` column is how it finds each tree. The `rootpage` of `users` is page 2. Reading `sqlite_master` is how you list a file's tables with nothing but pread.

## Varints and records

A cell in a table leaf is three things in a row: the length of its payload, the row's key (called the `rowid`), and the payload, which is the row. The first two are **varints**, SQLite's variable-length integers: 1 to 9 bytes, big-endian, seven bits per byte, with the high bit of every byte but the last set to mean "more follow". Small numbers, which are most numbers, cost one byte:

```text
05              -> 5                      one byte, high bit clear
81 00           -> (1 << 7) | 0  = 128    two bytes: 0x81 has the high bit set, low seven bits 1
82 2c           -> (2 << 7) | 44 = 300
ff ... (9 bytes) -> the ninth byte carries all 8 of its bits
```

The payload is a **record**: a header and a body. The header begins with its own length (a varint), then one varint per column called a **serial type**, which says what kind of value the column holds and how many bytes it takes in the body:

```text
serial type        meaning                    body bytes
0                  NULL                       0
1, 2, 3, 4         integer                    1, 2, 3, 4 bytes (big-endian, signed)
5, 6               integer                    6, 8 bytes
7                  float                      8 bytes
8, 9               the constants 0 and 1      0
12, 14, 16 ...     blob                       (n - 12) / 2
13, 15, 17 ...     text                       (n - 13) / 2
```

The text `users` is 5 bytes, so its serial type is `13 + 2 * 5 = 23`, or `0x17`. A `sqlite_master` record for the `users` table therefore has a header that starts `[header size] 17 17 17 01 ...`, three 5-byte texts and then a 1-byte integer, and a body of `table`, `users`, `users`, the number 2, then the SQL text. A reader that wants the first four columns adds up the sizes of the earlier ones to find where each begins.

## The code

Your piece is `sqlite.c`. The interface is small, and `db.c` gets a `.sqlite FILE` command that uses it:

```c
#ifndef SQLITE_H
#define SQLITE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

/* The fields of the 100-byte header at the start of every SQLite file. */
typedef struct {
    uint32_t page_size;
    uint32_t page_count;
    uint32_t schema_format;
    uint32_t encoding; /* 1 UTF-8, 2 UTF-16le, 3 UTF-16be */
    uint32_t user_version;
} sqlite_header;

/* Read and check the header. False, with a message in err, if the file is not a SQLite database. */
bool sqlite_read_header(const char *path, sqlite_header *h, char *err, size_t errsz);

/* Decode a SQLite varint (1 to 9 bytes, big-endian, 7 bits each) into *out; returns its length. */
int sqlite_varint(const uint8_t *p, uint64_t *out);

/* Read page 1 and list the tables and indexes in sqlite_master. 0, or -1 if the page is unreadable. */
int sqlite_tables(const char *path, const sqlite_header *h, FILE *out);

#endif
```

```c
#include <stdlib.h>
#include <string.h>
#include "sqlite.h"

/* SQLite stores its integers big-endian, the opposite of this project's own pages. */
static uint32_t be16(const uint8_t *p) { return (uint32_t)p[0] << 8 | p[1]; }
static uint32_t be32(const uint8_t *p) {
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

bool sqlite_read_header(const char *path, sqlite_header *h, char *err, size_t errsz) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        snprintf(err, errsz, "cannot open %s", path);
        return false;
    }
    uint8_t b[100];
    size_t n = fread(b, 1, sizeof b, f);
    fclose(f);
    if (n < sizeof b || memcmp(b, "SQLite format 3", 16) != 0) {
        snprintf(err, errsz, "%s is not a SQLite database", path);
        return false;
    }
    h->page_size = be16(b + 16);
    if (h->page_size == 1) h->page_size = 65536; /* 65536 does not fit in two bytes */
    h->page_count = be32(b + 28);
    h->schema_format = be32(b + 44);
    h->encoding = be32(b + 56);
    h->user_version = be32(b + 60);
    if (h->page_size < 512 || (h->page_size & (h->page_size - 1)) != 0) {
        snprintf(err, errsz, "page size %u is not a valid SQLite page size", h->page_size);
        return false;
    }
    return true;
}

int sqlite_varint(const uint8_t *p, uint64_t *out) {
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) {
        v = v << 7 | (p[i] & 0x7f);
        if (!(p[i] & 0x80)) {
            *out = v;
            return i + 1;
        }
    }
    *out = v << 8 | p[8]; /* the ninth byte contributes all eight bits */
    return 9;
}

/* How many bytes a column of this serial type takes in the record body. */
static size_t serial_size(uint64_t t) {
    static const size_t fixed[] = {0, 1, 2, 3, 4, 6, 8, 8, 0, 0};
    if (t < 10) return fixed[t];
    return t >= 12 ? (size_t)(t - 12) / 2 : 0;
}

static int64_t serial_int(uint64_t t, const uint8_t *p) {
    if (t == 8) return 0;
    if (t == 9) return 1;
    int64_t v = 0;
    for (size_t i = 0; i < serial_size(t); i++) v = v << 8 | p[i];
    return v;
}

int sqlite_tables(const char *path, const sqlite_header *h, FILE *out) {
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    uint8_t *pg = malloc(h->page_size);
    size_t got = pg ? fread(pg, 1, h->page_size, f) : 0;
    fclose(f);
    if (got < h->page_size) {
        free(pg);
        return -1;
    }

    /* page 1 holds the 100-byte file header, then the usual page header */
    const uint8_t *hdr = pg + 100;
    uint32_t ncells = be16(hdr + 3);
    const char *kind = hdr[0] == 0x0d ? "table leaf" : hdr[0] == 0x05 ? "table interior"
                     : hdr[0] == 0x0a ? "index leaf" : hdr[0] == 0x02 ? "index interior" : "unknown";
    fprintf(out, "page 1: %s, %u cells\n", kind, ncells);

    if (hdr[0] == 0x0d) { /* the cell pointer array follows the 8-byte leaf header */
        for (uint32_t i = 0; i < ncells; i++) {
            size_t off = be16(hdr + 8 + 2 * i);
            if (off >= h->page_size) continue;
            const uint8_t *c = pg + off;
            uint64_t payload, rowid, hsize;
            c += sqlite_varint(c, &payload);
            c += sqlite_varint(c, &rowid);
            if (payload > h->page_size - 100) continue; /* spills onto overflow pages: skip */

            /* a record: a header of serial types, then the column bodies */
            const uint8_t *rec = c, *types = c;
            types += sqlite_varint(types, &hsize);
            const uint8_t *body = rec + hsize;
            uint64_t t[5] = {0};
            for (int k = 0; k < 5 && types < rec + hsize; k++) types += sqlite_varint(types, &t[k]);

            /* columns: type, name, tbl_name, rootpage, sql */
            size_t o_name = serial_size(t[0]);
            size_t o_root = o_name + serial_size(t[1]) + serial_size(t[2]);
            fprintf(out, "%.*s %.*s: root page %lld\n", (int)serial_size(t[0]), (const char *)body,
                    (int)serial_size(t[1]), (const char *)body + o_name,
                    (long long)serial_int(t[3], body + o_root));
        }
    }
    free(pg);
    return 0;
}
```

`sqlite_read_header` reads the first 100 bytes with `fread`, checks the 16 magic bytes (the NUL included, which is why the `memcmp` length is 16 and not 15), and decodes the fields. A page size that is not a power of two between 512 and 65536 is refused: a damaged header, or a file that is not a database, would otherwise lead to an allocation of an arbitrary size in `sqlite_tables`. Input from outside the program is checked before it is used as a length.

`sqlite_tables` reads page 1 whole, since the header said how big it is, and works through the cells. The `payload > page_size - 100` test skips the rare cell whose payload spilled onto overflow pages, a case this reader does not follow. The code carries three pointers, `c`, `rec` and `types`, because the header's length is relative to the start of the record and the body begins after it. It prints the type and the name, as text from the front of the body, and the root page, from the integer that follows the three text columns (type, name and tbl_name).

`.sqlite` prints the header, then `sqlite_tables`:

```c
    if (strncmp(line, ".sqlite ", 8) == 0) {
        sqlite_header h;
        char err[128];
        if (!sqlite_read_header(line + 8, &h, err, sizeof err)) {
            fprintf(out, "error: %s\n", err);
            return DB_OK;
        }
        fprintf(out, "page size: %u\n", h.page_size);
        fprintf(out, "pages: %u\n", h.page_count);
        fprintf(out, "encoding: %s\n", h.encoding == 1 ? "UTF-8" : h.encoding == 2 ? "UTF-16le" : "UTF-16be");
        fprintf(out, "schema format: %u\n", h.schema_format);
        if (sqlite_tables(line + 8, &h, out) < 0) fputs("error: cannot read page 1\n", out);
        return DB_OK;
    }
    fprintf(out, "error: unknown command %s\n", line);
    return DB_OK;
```

## Running it

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ printf '.sqlite real.db\n.sqlite small.db\n.exit\n' | ./prog tiny.db
page size: 4096
pages: 4
encoding: UTF-8
schema format: 4
page 1: table leaf, 3 cells
table users: root page 2
table orders: root page 3
index orders_user: root page 4
page size: 1024
pages: 3
encoding: UTF-8
schema format: 4
page 1: table leaf, 2 cells
table t: root page 2
table u: root page 3
$ sqlite3 real.db "select type, name, rootpage from sqlite_master"
table|users|2
table|orders|3
index|orders_user|4
```

The tool's own answer, in the last line, matches what your code found by reading bytes: `users` on page 2, `orders` on page 3, the index on page 4. The second file, with the 1024-byte pages, is read just as well, because every offset in the code comes from the header and not from a constant. Files that are not SQLite databases, or that do not exist, are refused with a message:

```console
$ printf '.sqlite /etc/passwd\n.sqlite missing.db\n.exit\n' | ./prog tiny.db
error: /etc/passwd is not a SQLite database
error: cannot open missing.db
```

## What the formats share, and where they part

Put the two files side by side and the same design shows up twice, as you would expect: pages as the unit, a B-tree of pages, a header page with the root, a catalog. The differences are all consequences of problems this project sidestepped by being small:

- **Cell layout.** Fixed 40-byte rows pack from the front. Variable rows need the pointer array and the back-to-front content area, and with them come free blocks, fragmentation and defragmentation.
- **Byte order and integers.** Little-endian fixed-width here, big-endian varints there: SQLite picked varints because most keys and lengths are small.
- **Schema.** One hard-wired table here, a catalog table there.
- **The log.** SQLite's WAL is the design of lessons 9 and 10: a header, frames of one page each with a commit mark in the last frame of a transaction, and a checkpoint. It adds a random salt to the header, so that frames from an earlier life of the log can never validate, which closes the hole the mistakes section of lesson 9 pointed at, and a shared index in memory so that readers can see committed frames before a checkpoint.

None of this is magic, and all of it is bytes. You can now read the file that holds most of the world's local data.

```quiz
id: sqlite-be-header
question: "At offset 16 of a SQLite file the bytes are `04 00`. What is the page size, and what would the little-endian `get_u16` from this project's `bytes.h` return for the same two bytes?"
options:
  - text: "1024 (big-endian 0x0400), and get_u16 would return 4"
    correct: true
    why: "Big-endian puts the most significant byte first: 0x04 << 8 | 0x00 = 1024. Little-endian reads the first byte as the low one: 0x04 | 0x00 << 8 = 4."
  - text: "4, and get_u16 would return 1024"
    why: "That reads the pair as little-endian. SQLite's integers are big-endian, so the page size is 1024 and the project's little-endian reader would get the wrong answer."
  - text: "1024, and get_u16 would also return 1024"
    why: "The two byte orders disagree unless the two bytes are equal. get_u16 puts the first byte in the low position."
  - text: "400, because the bytes are hexadecimal digits"
    why: "The bytes are values, not digits: 0x04 and 0x00. Combined big-endian they make 0x0400, which is 1024."
explain: "Byte order is part of the file format. SQLite fixes big-endian, so a reader combines the first byte as the high one."
```

```quiz
id: sqlite-varint
question: "A table leaf cell begins with the bytes `82 2c 05 ...`. What are the first two varints, and how many bytes did they use?"
options:
  - text: "300 (from `82 2c`) and 5, using 3 bytes in total"
    correct: true
    why: "0x82 has its high bit set, so the varint continues: (2 << 7) | 0x2c = 300, two bytes. 0x05 has the high bit clear, so it is a one-byte varint: 5."
  - text: "130 and 44, using 2 bytes"
    why: "0x82 is 130 as a plain byte, but its high bit means the number continues into the next byte. A varint carries seven bits per byte."
  - text: "300 and 44, using 2 bytes"
    why: "0x2c is the second byte of the first varint, not a varint of its own. The next varint begins at 0x05."
  - text: "2 and 44, using 2 bytes"
    why: "Dropping the high bit gives 2 from the first byte, but the 2 is only the top part of a number, (2 << 7) | 44."
explain: "A varint is read byte by byte until one has its high bit clear, collecting seven bits from each."
```

```quiz
id: sqlite-serial-type
question: "A `sqlite_master` record header for the table `orders` lists the serial types `17 19 19 01 ...` (hexadecimal). How many bytes do the first two columns, `table` and `orders`, take in the body?"
options:
  - text: "5 bytes and 6 bytes: 0x17 is 23 and (23 - 13) / 2 = 5, and 0x19 is 25 and (25 - 13) / 2 = 6"
    correct: true
    why: "Odd serial types of 13 or more are text of (n - 13) / 2 bytes. The two names are `table`, 5 bytes, and `orders`, 6 bytes."
  - text: "23 bytes and 25 bytes"
    why: "The serial type encodes the kind and the size together. It is not the size itself."
  - text: "10 bytes and 12 bytes, because text takes n - 13"
    why: "The size is halved: a text of k bytes has serial type 13 + 2k, so k = (n - 13) / 2."
  - text: "1 byte each, since each header entry is one byte"
    why: "The header entries are one byte each, but the body sizes are derived from their values."
explain: "A text column has an odd serial type of at least 13, and its length is (n - 13) / 2. The header lets a reader skip columns without parsing them."
```

```task
id: write-sqlite-reader
title: Read a SQLite file
goal: |
  In `~/lab/project-database/db`, `sqlite.c` is a stub: no file is recognised. Write the three
  functions of `sqlite.h`. `sqlite_read_header` reads the first 100 bytes, refuses a file without
  the 16 magic bytes (`SQLite format 3` and its NUL) or with a page size that is not a power of two
  between 512 and 65536, and fills the six fields from their big-endian offsets (page size at 16,
  where 1 means 65536; page count at 28; schema format at 44; encoding at 56; user version at 60).
  `sqlite_varint` decodes 1 to 9 bytes. `sqlite_tables` reads page 1, prints
  `page 1: <kind>, <n> cells`, and for a table leaf prints one line per `sqlite_master` row:
  `<type> <name>: root page <n>`.
hints:
  - "A varint: `v = (v << 7) | (byte & 0x7f)` for each byte until one has the high bit clear; if eight bytes all have it set, the ninth contributes all 8 bits."
  - "The page's b-tree header starts at byte 100 of page 1; for a leaf, the cell pointer array starts 8 bytes after it, and each pointer is a big-endian u16 offset from the start of the page."
  - "In the record, the header size varint counts itself, so the body begins at `record start + header size`; the column sizes come from the serial types, in order."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/reading-sqlite.sh
  prepare_reading_sqlite
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: varints and the header decode as the format says
    run: |
      cy-test /home/learner/lab/project-database/db <<'C'
      #include <cy/assert.h>
      #include <stdio.h>
      #include <string.h>
      #include "sqlite.h"
      CY_TEST(varints) {
          uint64_t v = 0;
          const uint8_t one[] = {0x05}, big[] = {0x81, 0x00}, three[] = {0x82, 0x2c}, max[] = {0x7f};
          const uint8_t nine[] = {0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff};
          CY_ASSERT_EQ(sqlite_varint(one, &v), 1);
          CY_ASSERT_EQ(v, 5);
          CY_ASSERT_EQ(sqlite_varint(big, &v), 2);
          CY_ASSERT_EQ(v, 128);
          CY_ASSERT_EQ(sqlite_varint(three, &v), 2);
          CY_ASSERT_EQ(v, 300);
          CY_ASSERT_EQ(sqlite_varint(max, &v), 1);
          CY_ASSERT_EQ(v, 127);
          CY_ASSERT_EQ(sqlite_varint(nine, &v), 9);
          CY_ASSERT(v == 0xffffffffffffffffULL);
      }
      CY_TEST(header_fields) {
          uint8_t b[100] = {0};
          memcpy(b, "SQLite format 3", 16);
          b[16] = 0x04; b[17] = 0x00;
          b[28] = 0x00; b[29] = 0x00; b[30] = 0x01; b[31] = 0x02;
          b[44 + 3] = 4;
          b[56 + 3] = 1;
          b[60 + 3] = 9;
          FILE *f = fopen("/tmp/pd-sqlite-unit.db", "wb");
          fwrite(b, 1, sizeof b, f);
          fclose(f);
          sqlite_header h;
          char err[128];
          CY_ASSERT(sqlite_read_header("/tmp/pd-sqlite-unit.db", &h, err, sizeof err));
          CY_ASSERT_EQ(h.page_size, 1024);
          CY_ASSERT_EQ(h.page_count, 258);
          CY_ASSERT_EQ(h.schema_format, 4);
          CY_ASSERT_EQ(h.encoding, 1);
          CY_ASSERT_EQ(h.user_version, 9);
          b[16] = 0x00; b[17] = 0x01;
          f = fopen("/tmp/pd-sqlite-unit.db", "wb");
          fwrite(b, 1, sizeof b, f);
          fclose(f);
          CY_ASSERT(sqlite_read_header("/tmp/pd-sqlite-unit.db", &h, err, sizeof err));
          CY_ASSERT_EQ(h.page_size, 65536);
          b[16] = 0x03; b[17] = 0x00;
          f = fopen("/tmp/pd-sqlite-unit.db", "wb");
          fwrite(b, 1, sizeof b, f);
          fclose(f);
          CY_ASSERT(!sqlite_read_header("/tmp/pd-sqlite-unit.db", &h, err, sizeof err));
          CY_ASSERT(!sqlite_read_header("/tmp/pd-sqlite-missing.db", &h, err, sizeof err));
          CY_ASSERT(err[0] != '\0');
          remove("/tmp/pd-sqlite-unit.db");
      }
      C
    expect: ok
  - name: a file written by the real sqlite3 is described correctly
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-real.db
      sqlite3 /tmp/pd-real.db "create table users (id integer primary key, name text, age integer); insert into users values (1,'ada',36),(2,'bo',20); create table orders (id integer primary key, user_id integer); create index orders_user on orders(user_id);"
      printf '.sqlite /tmp/pd-real.db\n.exit\n' | cy-run $D /tmp/pd-sqlite-scratch.db
    expect: |
      page size: 4096
      pages: 4
      encoding: UTF-8
      schema format: 4
      page 1: table leaf, 3 cells
      table users: root page 2
      table orders: root page 3
      index orders_user: root page 4
  - name: another page size agrees with the tool, and bad files are refused
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-small.db
      sqlite3 /tmp/pd-small.db "pragma page_size=1024; create table t(a); create table u(b);"
      ours=$(printf '.sqlite /tmp/pd-small.db\n.exit\n' | cy-run $D /tmp/pd-sqlite-scratch.db | sed -n 's/^page size: //p')
      theirs=$(sqlite3 /tmp/pd-small.db 'pragma page_size')
      [ "$ours" = "$theirs" ] && echo "agree $ours"
      printf '.sqlite /etc/passwd\n.sqlite /tmp/no-such-file.db\n.exit\n' | $D/prog /tmp/pd-sqlite-scratch.db
    expect: |
      agree 1024
      error: /etc/passwd is not a SQLite database
      error: cannot open /tmp/no-such-file.db
solution: |
  @include shared/reading-sqlite-solve.sh
  solve_reading_sqlite
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
Byte order is the bug that every format reader meets once. Write the two-byte reader the way the
rest of this project reads integers, least significant byte first, and the file is "read" without
any failure, just wrongly: `10 00` is 16 instead of 4096. The sanity check on the page size is what
turns it into a message:

```console
$ sed -i 's/(uint32_t)p\[0\] << 8 | p\[1\]/(uint32_t)p[1] << 8 | p[0]/' sqlite.c
$ gcc -std=c23 -Wall -Wextra -g *.c -o prog
$ printf '.sqlite real.db\n.exit\n' | ./prog tiny.db
error: page size 16 is not a valid SQLite page size
```

Without that check the program would carry on with a page size of 16, allocate a 16-byte page 1 and
read 100 bytes of header out of it. The rule for input that comes from outside the program is the
one applied to the name in lesson 1: a number read from a file is a claim, not a fact, and it is
checked against what the program can handle before it is used as a size or an offset.
````
