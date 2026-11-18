---
id: the-page
title: "The page"
summary: "A relational database does not read rows from disk, it reads pages, and a page is a fixed-size block with a strict internal shape. This lesson opens a real PostgreSQL page byte by byte with pageinspect: the 24-byte header, the array of 4-byte line pointers that grows down from the top, and the tuples that grow up from the bottom. You learn why the two arrays grow toward each other, what the free space between them is, and how inserting a row moves one number in the header by exactly four."
minutes: 30
objectives:
  - "Explain why a storage engine reads and writes fixed-size pages, not individual rows"
  - "Read the three regions of a heap page: the header, the line-pointer array, and the tuples"
  - "Predict pd_lower and pd_upper from the number and size of the rows on a page"
  - "Show that inserting a row grows the line-pointer array down and the tuple area up"
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval (Chapter 3)"
    url: https://dataintensive.net/
  - title: "Database Internals -- File Formats and B-Tree Pages (Part 1)"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL pageinspect"
    url: https://www.postgresql.org/docs/17/pageinspect.html
    kind: docs
  - title: "PostgreSQL Database Page Layout"
    url: https://www.postgresql.org/docs/17/storage-page-layout.html
    kind: reference
---

A disk, spinning or solid-state, does not hand you one row. It hands you a block, because that is the
unit the hardware and the operating system move. So a storage engine never thinks in rows when it
talks to the disk; it thinks in **pages**, fixed-size blocks that are the atom of reading, writing,
caching and locking. PostgreSQL's page is 8 KB. A row is a thing that lives *inside* a page, and
understanding the shape of that page is the key to everything else in this part: why an index points
where it points, why a heap scatters and a clustered table does not, why a covering index can skip a
read entirely.

The page has a fixed size, so the engine needs a way to pack a variable number of variable-length
rows into it and still find any one of them in constant time. The answer is the same one a hundred
on-disk formats use: put a small directory at one end and the data at the other, and let them grow
toward each other. PostgreSQL calls the directory entries **line pointers** (or item identifiers) and
the rows **tuples**.

```mermaid
flowchart TB
  subgraph Page["One 8 KB heap page"]
    direction TB
    H["Header (24 bytes)<br/>pd_lower, pd_upper, pagesize ..."]
    LP["Line pointers: (offset, length) x N<br/>grows DOWN from pd_lower"]
    FREE["Free space<br/>pd_upper - pd_lower bytes"]
    T["Tuples: the actual rows<br/>grows UP from pd_upper"]
    SPECIAL["Special space (0 bytes on a heap page)"]
    H --> LP --> FREE --> T --> SPECIAL
  end
```

The header records where the two frontiers are. `pd_lower` is the byte offset of the end of the line
-pointer array; `pd_upper` is the byte offset of the start of the tuple area. The bytes between them,
`pd_upper - pd_lower`, are free. When they meet, the page is full. This is the whole trick, and once
you have seen it in real bytes you will never forget it.

## Opening a real page

Everything below runs against a real PostgreSQL. We bring one up in a container and wait for it to be
ready rather than sleeping and hoping.

```console runnable
$ docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17
3ca13a1e487d3e34ee4e91da7e6ed75667932a705e3db3b3c08901f1bf97a007
$ wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
```

`pageinspect` is a contrib extension that lets you read raw pages and decode them. It ships in the
official image; we just have to switch it on.

```console runnable
$ docker exec pg psql -U postgres -c "CREATE EXTENSION IF NOT EXISTS pageinspect"
CREATE EXTENSION
```

Build a tiny table and put three rows in it. Three rows fit easily on one page, which is block
number 0.

```console runnable
$ docker exec pg psql -U postgres -c "CREATE TABLE page_demo (id int, label text)"
CREATE TABLE
$ docker exec pg psql -U postgres -c "INSERT INTO page_demo VALUES (1,'alpha'),(2,'bravo'),(3,'charlie')"
INSERT 0 3
```

Now read the header of page 0. `get_raw_page` returns the 8192 bytes; `page_header` decodes the
fixed part at the front.

```console runnable
$ docker exec pg psql -U postgres -x -c "SELECT lower, upper, special, pagesize FROM page_header(get_raw_page('page_demo', 0))"
-[ RECORD 1 ]--
lower    | 36
upper    | 8072
special  | 8192
pagesize | 8192
```

Three numbers tell the story. `pagesize` is 8192, the fixed block size compiled into the server.
`lower` is 36, and that is not a coincidence: the header is 24 bytes, each of the three line pointers
is 4 bytes, and 24 + 3 x 4 = 36. `upper` is wherever the three tuples start, somewhere up near 8192,
and `upper - lower` is the free space still on the page. `special` equals `pagesize` because a heap
page has no special region (B-tree pages use it, which the index lessons come back to).

## The line-pointer array and the tuples

`heap_page_items` decodes the directory and the rows together, one row of output per line pointer.

```console runnable
$ docker exec pg psql -U postgres -c "SELECT lp, lp_off, lp_len, lp_flags, t_ctid FROM heap_page_items(get_raw_page('page_demo', 0))"
 lp | lp_off | lp_len | lp_flags | t_ctid
----+--------+--------+----------+--------
  1 |   8152 |     34 |        1 | (0,1)
  2 |   8112 |     34 |        1 | (0,2)
  3 |   8072 |     36 |        1 | (0,3)
(3 rows)
```

Read that carefully. `lp` is the line-pointer number, 1 through 3, and it is the second half of the
row's address. `lp_off` is where the tuple sits in the page; notice the offsets *descend* as `lp`
ascends, because the first row inserted went nearest the bottom (highest offset) and later rows were
placed just above it. `lp_len` is the size of each tuple. `lp_flags` is 1, meaning `LP_NORMAL`, a
live pointer to a real tuple (a dead or redirected pointer carries a different flag, which the vacuum
and index lessons use). `t_ctid` is the tuple's own address written inside it, `(block, line
pointer)`, so `(0,1)` is "page 0, line pointer 1".

That `(block, line pointer)` pair is the single most important fact in this whole part. It is how
every row is addressed. An index does not store "row number 2"; it stores the ctid `(0,2)`, and to
fetch the row it goes to page 0, reads line pointer 2 to find the offset, and reads the tuple there.
The indirection through the line pointer is what lets PostgreSQL move a tuple within its page (during
a vacuum compaction) without touching any index: the ctid still points at the line pointer, and the
line pointer's offset is updated. The directory is a layer of stable addresses over movable rows.

## Inserting a row moves one number by four

The claim that each line pointer is exactly 4 bytes is testable. Insert a fourth row and read
`lower` again.

```console runnable
$ docker exec pg psql -U postgres -c "INSERT INTO page_demo VALUES (4,'delta')"
INSERT 0 1
$ docker exec pg psql -U postgres -tA -c "SELECT lower FROM page_header(get_raw_page('page_demo', 0))"
40
```

`lower` was 36 and is now 40. The new line pointer pushed the frontier down by exactly four bytes,
and the new tuple pushed `upper` up by its own size. The two arrays grew toward each other, and the
free space between them shrank by four plus the size of the tuple. Keep inserting and eventually the
frontiers meet; PostgreSQL then allocates page 1 and the table grows by another 8 KB. A table's size
on disk is just its page count times 8192, which is why `relpages` and the table's byte size are
always multiples of the block size.

This is also why a storage engine's performance is counted in **pages read**, not rows read. A query
that touches one row still reads the whole 8 KB page that row lives on. A query that touches a
thousand rows scattered across a thousand pages reads eight megabytes; the same thousand rows packed
onto six pages read forty-eight kilobytes. The rest of this module is, in a sense, one long argument
about how to make the rows you want land on as few pages as possible.

```console runnable
$ docker rm -f pg
pg
```

```quiz
id: page-why-pages
question: "Why does a storage engine read and write whole fixed-size pages rather than individual rows?"
options:
  - text: "The block is the unit the disk and operating system actually transfer, so the engine aligns its reads, writes, caching and locking to that block"
    correct: true
  - text: "Rows are too small to address individually, so the engine pads each one up to 8 KB"
    correct: false
  - text: "SQL requires every table to be a multiple of 8 KB"
    correct: false
  - text: "Pages make rows faster to compress; it has nothing to do with the disk"
    correct: false
explain: "Hardware moves blocks, not rows, so the cheapest design makes the database's unit match the device's unit. A page is then the atom of I/O, of the buffer pool, and of much of the locking. A row lives inside a page, which is why a query that wants one row still pays for the whole page it sits on, and why cost is measured in pages touched."
```

```quiz
id: page-lower-math
question: "A fresh heap page has three rows on it and pd_lower is 36. You insert two more rows. What is pd_lower now, and why?"
options:
  - text: "44, because each row adds a 4-byte line pointer to the array and 36 + 2 x 4 = 44"
    correct: true
  - text: "38, because each row adds one byte to the header"
    correct: false
  - text: "It stays 36, because pd_lower only tracks the header, not the rows"
    correct: false
  - text: "It depends on the length of the row text, because pd_lower follows the tuples"
    correct: false
explain: "pd_lower is the end of the line-pointer array, and every row gets exactly one 4-byte line pointer regardless of how big the row is. The tuple's size moves pd_upper (the top of the tuple area), not pd_lower. So two more rows move the lower frontier down by 8 bytes to 44, while the upper frontier moves up by the two tuples' combined size."
```

```quiz
id: page-ctid
question: "An index entry stores the ctid (0,2) for a row. What does the engine do with that pair to fetch the row, and why the indirection?"
options:
  - text: "Go to page 0, read line pointer 2 to get the tuple's offset, then read the tuple there; the indirection lets the tuple be moved within its page without updating the index"
    correct: true
  - text: "Treat it as row number 2 and count two rows into the table from the start"
    correct: false
  - text: "Read byte offset 2 of page 0 directly, with no line-pointer lookup"
    correct: false
  - text: "Look up (0,2) in a global row-id table that maps every ctid to a byte address"
    correct: false
explain: "A ctid is (block number, line-pointer number). The engine reads the page, uses the line pointer as a small local directory to find the tuple's current offset, and reads the tuple. Because the index points at the stable line pointer rather than a raw byte offset, a vacuum can compact the page and relocate the tuple while leaving every index untouched -- it just rewrites the line pointer's offset."
```

## Practice

```task
id: xp-read-the-page
title: "Prove the header math on a page you fill"
goal: |
  A PostgreSQL container `pg` is running with the `pageinspect` extension already created and an empty
  table `heap_lab(id int, note text)`.

  Insert exactly five rows into `heap_lab`, then read page 0 and prove the layout:

  1. The five rows all landed on block 0 as five live line pointers.
  2. `pd_lower` is 44, which is the 24-byte header plus five 4-byte line pointers.
  3. The page size is 8192.

  You do not need to write any files; the checks read the database directly. Your job is to get the
  five rows onto the page so the header and the line-pointer count come out right.
hints:
  - "A single INSERT with five VALUES rows, or five INSERTs, both put five live tuples on page 0."
  - "heap_page_items(get_raw_page('heap_lab', 0)) returns one row per line pointer; count them."
  - "page_header(get_raw_page('heap_lab', 0)) has the lower and pagesize columns."
setup: |
  docker rm -f pg >/dev/null 2>&1
  docker run -d --name pg -e POSTGRES_HOST_AUTH_METHOD=trust postgres:17 >/dev/null
  wait-for "docker exec pg pg_isready -q -U postgres" --timeout 60
  docker exec pg psql -U postgres -q -c "CREATE EXTENSION IF NOT EXISTS pageinspect"
  docker exec pg psql -U postgres -q -c "CREATE TABLE heap_lab (id int, note text)"
checks:
  - name: "Five live line pointers sit on page 0"
    run: docker exec pg psql -U postgres -tAc "SELECT count(*) FROM heap_page_items(get_raw_page('heap_lab', 0)) WHERE lp_flags = 1"
    expect: "5"
    within: 20
  - name: "pd_lower is 24 + 5 x 4 = 44"
    run: docker exec pg psql -U postgres -tAc "SELECT lower FROM page_header(get_raw_page('heap_lab', 0))"
    expect: "44"
    within: 20
  - name: "The page is 8192 bytes"
    run: docker exec pg psql -U postgres -tAc "SELECT pagesize FROM page_header(get_raw_page('heap_lab', 0))"
    expect: "8192"
    within: 20
solution: |
  docker exec pg psql -U postgres -c "INSERT INTO heap_lab VALUES (1,'a'),(2,'b'),(3,'c'),(4,'d'),(5,'e')"
  docker exec pg psql -U postgres -c "SELECT lp, lp_off, lp_len, lp_flags FROM heap_page_items(get_raw_page('heap_lab', 0))"
  docker exec pg psql -U postgres -c "SELECT lower, upper, pagesize FROM page_header(get_raw_page('heap_lab', 0))"
```
