---
id: the-b-tree
title: "The B-tree"
summary: "The B-tree is the data structure under almost every relational database you have used -- Postgres, MySQL's InnoDB, SQLite, Oracle. It keeps keys sorted on fixed-size pages and updates them in place, which is why a point read is a handful of page reads at a predictable depth and why it is the default for a store that is updated as much as it is read. This lesson traces a read down a real B-tree and a write back up through a page split, using Postgres and the pageinspect extension to look at the actual root, internal and leaf pages on disk."
minutes: 34
objectives:
  - Describe the B-tree as fixed-size pages of sorted keys with high fan-out and a shallow, balanced depth
  - Trace a read from the root page down to the leaf and count the page reads it costs
  - Trace a write that fills a leaf and splits it, and say how the split propagates toward the root
  - Explain why in-place updates and a predictable read depth make the B-tree the default for an update-heavy store
  - Inspect a real B-tree's metapage, internal pages and leaf pages with Postgres pageinspect
sources:
  - title: "Designing Data-Intensive Applications, 2nd ed. -- Storage and Retrieval"
    url: https://dataintensive.net/
  - title: "Database Internals -- Part I, B-Tree Basics"
    url: https://www.databass.dev/
resources:
  - title: "PostgreSQL pageinspect"
    url: https://www.postgresql.org/docs/18/pageinspect.html
    kind: reference
  - title: "Modern B-Tree Techniques (Goetz Graefe)"
    url: https://w6113.github.io/files/papers/btreesurvey-graefe.pdf
    kind: reference
---

Every storage engine answers one question: given a key, where on disk is the row, and how few seeks
does it take to get there. A sorted array answers it in `log n` comparisons but turns every insert
into a shift of half the file. An append-only log answers inserts in one write but turns every lookup
into a full scan. The B-tree is the structure that refused to choose: it keeps the keys sorted *and*
makes an insert touch only a few places, and that balance is why it has been the default index for
fifty years and sits under Postgres, MySQL's InnoDB, SQLite and Oracle.

The idea is to break the sorted key space into **fixed-size pages** -- 8 KB in Postgres, 16 KB in
InnoDB -- and arrange the pages as a shallow, balanced tree. A page is the unit the engine reads from
and writes to disk; it never reads half a page. Each page holds many keys in sorted order, so the
tree's **fan-out** is high: an 8 KB page of 8-byte integer keys with child pointers holds a few
hundred entries. High fan-out means shallow depth, and depth is what you pay on a read. Three levels
of a few-hundred-way fan-out already address tens of millions of rows; four levels reach billions.
A lookup in a table of a billion rows is four page reads.

```mermaid A read descends from the root to a leaf, one page per level
flowchart TB
  R["root page<br/>keys: 50, 120, 200 ..."] -->|"id = 150<br/>between 120 and 200"| I["internal page<br/>keys: 130, 150, 175 ..."]
  I -->|"id = 150<br/>follow the 150 downlink"| L["leaf page<br/>148, 149, 150 -> heap tuple"]
  L --> H["heap: the row itself"]
```

## Tracing a read

A read starts at the **root** page and walks down. On each page it binary-searches the sorted keys to
find the child whose key range contains the target, follows that downlink to the next page, and
repeats until it reaches a **leaf**. The leaf holds the key together with a pointer to the row (in
Postgres, a `ctid` into the heap; in InnoDB's clustered index, the row itself). The number of pages
read is exactly the height of the tree, and the tree is kept balanced so that height is the same for
every key -- there is no lucky key and no unlucky key.

Let us look at a real one. Start a Postgres container and wait for it to actually answer a query
rather than sleeping and hoping it booted.

```console runnable
$ docker rm -f btree >/dev/null 2>&1; true
$ docker run -d --name btree -e POSTGRES_PASSWORD=pw postgres:17
Unable to find image 'postgres:17' locally
17: Pulling from library/postgres
c3bc1a027dcf: Pull complete
f3589750d3da: Pull complete
d87aa76f256b: Pull complete
4278c2b2d0d5: Pull complete
5ce7df00a012: Pull complete
76182fde0167: Pull complete
f5562868080d: Pull complete
18bfe721dfa8: Pull complete
248ea5e73d9c: Pull complete
28685a9ce95a: Pull complete
7d3d509c877d: Pull complete
107417ba71ff: Pull complete
acd43e9bebc3: Pull complete
00bb77f358e8: Pull complete
d3004ddf13ce: Download complete
2a0b4382f3fc: Download complete
Digest: sha256:846a7ddaa67a4b354ae1d21087b683901aa6113a4ed626d3787cfbf6c85e3e07
Status: Downloaded newer image for postgres:17
9c2c42a29eee2363c55bdb6ddfeb7d66f2e17f5a24428605020bc501ff7b0307
$ wait-for "docker exec -u postgres btree psql -q -c 'select 1'" --timeout 60
```

Build a table with a primary key -- which creates a B-tree index behind it -- and load enough rows
that the tree has more than one level. The `pageinspect` extension lets us read the raw index pages.

```console runnable
$ docker exec -u postgres btree psql -c "CREATE EXTENSION IF NOT EXISTS pageinspect"
CREATE EXTENSION
$ docker exec -u postgres btree psql -c "CREATE TABLE t (id int PRIMARY KEY, v text)"
CREATE TABLE
$ docker exec -u postgres btree psql -c "INSERT INTO t SELECT g, repeat('x', 40) FROM generate_series(1, 200000) g"
INSERT 0 200000
```

The **metapage** (block 0 of the index) records where the root is and how tall the tree is. `level`
is the height above the leaves: 0 means the root *is* a leaf (a tiny index that is one page), 1 means
root plus a layer of leaves, 2 means root, internal layer, leaves.

```console runnable
$ docker exec -u postgres btree psql -c "SELECT root, level FROM bt_metap('t_pkey')"
 root | level
------+-------
  412 |     2
(1 row)
```

Two hundred thousand integer keys cannot fit on one 8 KB leaf, so the root is not a leaf -- the tree
is at least two levels. Look at the root page's statistics: its type and how many live items (child
downlinks) it holds.

```console runnable
$ docker exec -u postgres btree psql -c "SELECT type, live_items, btpo_level FROM bt_page_stats('t_pkey', (SELECT root FROM bt_metap('t_pkey')))"
 type | live_items | btpo_level
------+------------+------------
 r    |          2 |          2
(1 row)
```

The root's items are **downlinks**: each carries a key and a `ctid` that, on an internal page, points
not at a heap row but at the child index page for that key range. This is the descent made concrete --
pick the downlink whose range covers your key and follow its block number down.

```console runnable
$ docker exec -u postgres btree psql -c "SELECT itemoffset, ctid, data FROM bt_page_items('t_pkey', (SELECT root FROM bt_metap('t_pkey'))) ORDER BY itemoffset LIMIT 5"
 itemoffset |  ctid   |          data
------------+---------+-------------------------
          1 | (3,0)   |
          2 | (411,1) | 77 97 01 00 00 00 00 00
(2 rows)
```

A leaf page is the bottom of the descent. Its items carry the indexed key and a `ctid` into the heap
-- the address of the actual row. Block 1 of a freshly built index is a leaf:

```console runnable
$ docker exec -u postgres btree psql -c "SELECT itemoffset, ctid, data FROM bt_page_items('t_pkey', 1) ORDER BY itemoffset LIMIT 5"
 itemoffset | ctid  |          data
------------+-------+-------------------------
          1 | (3,1) | 6f 01 00 00 00 00 00 00
          2 | (0,1) | 01 00 00 00 00 00 00 00
          3 | (0,2) | 02 00 00 00 00 00 00 00
          4 | (0,3) | 03 00 00 00 00 00 00 00
          5 | (0,4) | 04 00 00 00 00 00 00 00
(5 rows)
```

Now watch the planner do the walk. `EXPLAIN (ANALYZE, BUFFERS)` reports how many pages (`shared hit`)
the lookup read, which for a point query on the primary key is the tree height plus the one heap page
holding the row -- a small, *predictable* number that does not grow with the size of the table.

```console runnable
$ docker exec -u postgres btree psql -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT v FROM t WHERE id = 150000"
                               QUERY PLAN
------------------------------------------------------------------------
 Index Scan using t_pkey on t (actual time=0.032..0.033 rows=1 loops=1)
   Index Cond: (id = 150000)
   Buffers: shared hit=4
 Planning:
   Buffers: shared hit=61
 Planning Time: 0.241 ms
 Execution Time: 0.069 ms
(7 rows)
```

That predictability is half the reason the B-tree is the default. A point read is `O(height)` page
reads, the height is 3 or 4 for any table you will meet, and the leaves are chained left-to-right so a
range scan reads them in order without going back up the tree. Sorted order comes for free, which is
why `ORDER BY`, `BETWEEN` and merge joins all lean on the same index.

## Tracing a write, and the split

The other half is what a write costs. To insert a key, the engine descends to the leaf exactly as a
read does, then inserts the key into the leaf's sorted order *in place* -- it rewrites that one page.
If the leaf has room, that is the whole story: one page read down, one page written back. Crucially,
the engine overwrites the key's existing page rather than appending a new copy somewhere, so an
*update* to a key that already exists is also a single in-place page write. Nothing accumulates.

The interesting case is a leaf that is already full. The engine **splits** it: it allocates a new
page, moves the upper half of the keys into it, and inserts a new downlink into the parent so the
parent now points at both halves. If the parent is full too, the parent splits, and the split can
propagate all the way to the root. When the root itself splits, the tree gains a level -- the only way
a B-tree ever grows taller, and the reason its height stays the same for every key.

```mermaid A full leaf splits and pushes a new key up into its parent
stateDiagram-v2
  [*] --> Descend: insert key, walk to the leaf
  Descend --> Fits: leaf has free space
  Fits --> [*]: write one page in place
  Descend --> Full: leaf is full
  Full --> Split: allocate a new page, move the upper half
  Split --> PushUp: insert a downlink into the parent
  PushUp --> ParentFits: parent has room
  ParentFits --> [*]: two pages written, done
  PushUp --> ParentFull: parent is full too
  ParentFull --> Split: parent splits, propagate upward
```

A split is several page writes that must all survive a crash together: a crash after the new leaf is
written but before the parent's downlink is, and the tree is corrupt -- a page the index cannot reach.
This is why every B-tree engine writes changes to a **write-ahead log** first, so a torn split can be
replayed or rolled back on recovery. That log is the subject of the next module; for now, hold the
fact that a B-tree's correctness under crashes is bought with the WAL, and that the WAL is itself an
extra write every modification pays.

So the B-tree's write cost is: descend (a few page reads, usually cached), rewrite the target page in
place, and in the occasional split rewrite two or three pages and a WAL record. The dominant number is
*one page written per modification* -- a full 8 KB page rewritten to change a 40-byte row. That is the
B-tree's write amplification, and it is the price of keeping reads cheap and predictable. We measure it
two lessons from now.

## Why it is the default for update-heavy work

Put the two traces together. Reads are `O(height)` and height barely moves. Updates and deletes touch
the key in place, so re-updating the same hot key a million times leaves exactly one copy of it on disk
and the file does not grow. Range scans and ordered reads fall out of the sorted leaf chain for free.
Transactions and locking have a well-understood home because each row lives in exactly one place. The
cost is a page-sized write per modification and the WAL behind it -- real, but bounded and predictable.

That profile -- cheap predictable reads, in-place updates, no accumulation of obsolete data -- is
exactly an OLTP workload: many small reads and writes to existing rows, latency that must not have a
long tail, range queries over ordered keys. It is why when you reach for "a database" without thinking
about it, you reach for a B-tree. The next lesson builds the structure that makes the opposite trade --
the LSM-tree -- which gives up the B-tree's predictable read to make writes nearly free, and you will
spend the rest of the module learning to tell which trade a given workload wants.

Tear the container down before the next lesson; this course runs one heavy system at a time.

```console runnable
$ docker rm -f btree
btree
```

```quiz
id: bt-read-cost
question: "A table has one billion rows and a B-tree primary-key index that is four levels tall. How many index page reads does a single point lookup by primary key cost?"
options:
  - text: "Four -- one page per level, from the root down to the leaf, regardless of table size"
    correct: true
  - text: "About thirty, which is log2 of one billion"
    correct: false
  - text: "One billion in the worst case, since the key might be anywhere"
    correct: false
  - text: "It depends on how fragmented the table is and cannot be predicted"
    correct: false
explain: "A B-tree read descends one page per level and the tree is kept balanced, so the cost is the height -- here four index pages, plus one heap page for the row. The high fan-out of a page (hundreds of keys) is what keeps the height at three or four even for billions of rows, and the balance is what makes that height the same for every key. The log2 figure would be right for a binary tree; the B-tree's whole point is a fan-out far above two, which collapses the depth."
```

```quiz
id: bt-inplace
question: "You update the same row a million times in a B-tree table. What happens to the index entry for that key on disk?"
options:
  - text: "The leaf page holding the key is rewritten in place each time, so one copy of the key remains and the index does not grow"
    correct: true
  - text: "A new version of the key is appended each time, and the old versions are cleaned up later by compaction"
    correct: false
  - text: "The key moves to a new leaf page on every update to keep the tree balanced"
    correct: false
  - text: "The index grows by one page per update until a vacuum reclaims the space"
    correct: false
explain: "A B-tree updates in place: the engine descends to the leaf and overwrites it, so repeatedly updating a hot key leaves exactly one index entry and the structure does not accumulate obsolete copies. (Postgres's MVCC does keep old row versions in the heap until vacuum, but that is the table's concern, not the index structure's.) This in-place behaviour is the opposite of the LSM-tree, which appends a new version on every write and reclaims space only during compaction -- the core trade the next two lessons measure."
```

```quiz
id: bt-split
question: "An insert lands on a leaf page that is already full. What does the B-tree do, and how can the tree get taller?"
options:
  - text: "It splits the leaf into two, moves half the keys to a new page, and inserts a downlink into the parent; if splits propagate all the way up and the root splits, the tree gains a level"
    correct: true
  - text: "It overwrites the oldest key on the page, since pages are fixed size"
    correct: false
  - text: "It appends the new key to the end of the file and records its location in the parent"
    correct: false
  - text: "It rebuilds the entire index to make room, which is why large inserts are slow"
    correct: false
explain: "A full leaf splits: a new page is allocated, the upper half of the keys move to it, and a new downlink is inserted into the parent. If the parent is also full it splits too, and the propagation can reach the root. A root split is the only event that adds a level, which is exactly why the tree stays balanced and every key is the same depth. A split is several page writes that must be crash-atomic, which is why B-trees rely on a write-ahead log."
```

```quiz
id: bt-why-default
question: "Why is the B-tree the default storage structure for OLTP (small reads and in-place updates, latency-sensitive)?"
options:
  - text: "Reads are a small predictable number of page reads, updates and deletes touch the key in place with no accumulation, and sorted range scans come for free from the chained leaves"
    correct: true
  - text: "It writes less to disk per modification than any other structure"
    correct: false
  - text: "It never needs a write-ahead log, so writes are cheaper than in a log-structured store"
    correct: false
  - text: "It stores data compressed, so it uses less space than any alternative"
    correct: false
explain: "The B-tree's strengths line up with OLTP: point reads cost the tree height (a small, flat number), in-place updates mean a hot key never accumulates obsolete copies, and the sorted leaf chain gives ordered scans and range queries for free. What it is not is write-cheap: it rewrites a whole page per modification and pays for a WAL on top, which is precisely where the LSM-tree beats it. The RUM trade-off here is reads-and-space won at the cost of writes."
```

## Practice

```task
id: bt-walk-the-tree
title: "Find the tree's height and prove the read uses it"
goal: |
  The setup starts a Postgres container named `btree_lab`, installs `pageinspect`, and builds a table
  `t (id int PRIMARY KEY, v text)` with 200,000 rows, so its primary-key index `t_pkey` is a
  multi-level B-tree. Work in `/home/learner/lab/btree`.

  Look at the real index and write three files:

  1. `multilevel.txt`: one line, the result of `SELECT (level >= 1) FROM bt_metap('t_pkey')` -- true
     when the root is not itself a leaf, i.e. the tree has more than one level.
  2. `rootnotleaf.txt`: one line, the result of
     `SELECT (type <> 'l') FROM bt_page_stats('t_pkey', (SELECT root FROM bt_metap('t_pkey')))` --
     true when the root page is an internal or root page rather than a leaf.
  3. `plan.txt`: the full plan of `EXPLAIN (COSTS OFF) SELECT v FROM t WHERE id = 150000`.

  Run psql inside the container with `docker exec -u postgres btree_lab psql -At -c "..."` for the two
  boolean queries so the output is a bare `t` with no borders, and without `-At` (or with a plain
  `-c`) for the plan so the node names are on their own lines.
folder: /home/learner/lab/btree
setup: |
  mkdir -p /home/learner/lab/btree
  rm -f /home/learner/lab/btree/*.txt
  docker rm -f btree_lab >/dev/null 2>&1 || true
  docker run -d --name btree_lab -e POSTGRES_PASSWORD=pw postgres:17 >/dev/null
  wait-for "docker exec -u postgres btree_lab psql -q -c 'select 1'" --timeout 60
  docker exec -u postgres btree_lab psql -q -c "CREATE EXTENSION IF NOT EXISTS pageinspect"
  docker exec -u postgres btree_lab psql -q -c "CREATE TABLE t (id int PRIMARY KEY, v text)"
  docker exec -u postgres btree_lab psql -q -c "INSERT INTO t SELECT g, repeat('x', 40) FROM generate_series(1, 200000) g"
hints:
  - "bt_metap('t_pkey') returns a row with a level column; wrap the comparison in the SELECT so psql prints t or f."
  - "The root block number is (SELECT root FROM bt_metap('t_pkey')); pass it to bt_page_stats as the second argument."
  - "A primary-key equality lookup always plans as an Index Scan on a 200,000-row table; capture the plan with a plain docker exec ... psql -c into plan.txt."
checks:
  - name: "The tree has more than one level"
    run: cd /home/learner/lab/btree && test -s multilevel.txt && cat multilevel.txt
    expect: "t"
  - name: "The root page is not a leaf"
    run: cd /home/learner/lab/btree && test -s rootnotleaf.txt && cat rootnotleaf.txt
    expect: "t"
  - name: "The point lookup descends the index"
    run: cd /home/learner/lab/btree && test -s plan.txt && grep -q "Index Scan" plan.txt && echo PASS
    expect: "PASS"
solution: |
  cd /home/learner/lab/btree
  docker exec -u postgres btree_lab psql -At -c "SELECT (level >= 1) FROM bt_metap('t_pkey')" > multilevel.txt
  docker exec -u postgres btree_lab psql -At -c "SELECT (type <> 'l') FROM bt_page_stats('t_pkey', (SELECT root FROM bt_metap('t_pkey')))" > rootnotleaf.txt
  docker exec -u postgres btree_lab psql -c "EXPLAIN (COSTS OFF) SELECT v FROM t WHERE id = 150000" > plan.txt
```
