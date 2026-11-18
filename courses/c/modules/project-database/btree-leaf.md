---
id: btree-leaf
title: "A B+tree: leaves"
summary: "Keep rows sorted by key in a leaf page: binary search finds the slot, memmove opens it, and a cursor reads the rows back in order."
minutes: 30
objectives:
  - "Explain why a database stores rows in a B+tree sorted by key instead of in arrival order"
  - "Lay out a leaf page as a header and fixed-size cells, and find a cell's bytes from its index"
  - "Find an insert position with binary search and open it with memmove, rejecting duplicates"
sources:
  - title: "Let's Build a Simple Database: Part 7, Introduction to the B-Tree"
    url: https://cstack.github.io/db_tutorial/parts/part7.html
  - title: "Let's Build a Simple Database: Part 8, B-Tree Leaf Node Format"
    url: https://cstack.github.io/db_tutorial/parts/part8.html
  - title: "SQLite database file format: B-tree pages"
    url: https://www.sqlite.org/fileformat.html
  - title: "cppreference: memmove"
    url: https://en.cppreference.com/w/c/string/byte/memmove
resources:
  - title: "Let's Build a Simple Database: Part 9, Binary Search and Duplicate Keys"
    url: https://cstack.github.io/db_tutorial/parts/part9.html
    kind: guide
    note: "The same leaf search written the db_tutorial way, with the cursor it builds on."
---

The table from lesson 2 appends rows to the end and finds a row by reading all of them. Both are wrong for a database. A query for `id = 8412` should not read 8411 other rows, and `select` should come back in key order without sorting. The structure that fixes both, in nearly every database and file system, is the **B+tree**: a tree whose nodes are pages, whose leaves hold the rows in sorted order, and whose inner nodes hold only enough keys to route a search to the right leaf.

This is the first of three lessons on it. Here the tree is a single leaf, which is a sorted array in one page. Lesson 4 splits a full leaf in two and adds the first inner node; lesson 5 makes the inner nodes split too and keeps the whole tree balanced.

## One page is one node

A tree node is exactly one page, so a node's address is a page number, and following a pointer is `pager_get`. Every node starts with the same 8 bytes, and a leaf adds 4:

```text
byte   0     1          2   3       4   5   6   7      8   9   10  11
       +-----+----------+-------+---------------------+---------------------+
       |type | is_root  | count |   parent page       |  next leaf page     |
       +-----+----------+-------+---------------------+---------------------+
byte  12      cell 0 (40 bytes)  | cell 1 | cell 2 | ... | cell 11 |   20 spare
              id(4) age(4) name(32)
```

`type` is 1 for a leaf, `is_root` is 1 for the topmost node, `count` is the number of cells in use. A **cell** is one row, in the 40-byte encoding of lesson 2, so the key is simply its first four bytes. The remaining two fields wait for later lessons: the parent pointer for the inner nodes, and `next leaf`, which links each leaf to its right neighbour so that a scan of the whole table never climbs the tree.

The header and the accessors that read it are in `node.h`:

```c
#ifndef NODE_H
#define NODE_H

#include <stdbool.h>
#include <string.h>
#include "bytes.h"
#include "pager.h"
#include "row.h"

/* Every tree page starts with the same 8 bytes, and 4 more that depend on its type:
 *
 *   offset  size  field
 *        0     1  type: 1 leaf, 2 internal
 *        1     1  is_root
 *        2     2  count: rows in a leaf, keys in an internal node
 *        4     4  parent page number
 *        8     4  leaf: next leaf to the right (0 = none); internal: right-most child
 *       12     -  cells: a leaf's are 40-byte rows; an internal node's are (child u32, key u32)
 */
enum { NODE_LEAF = 1, NODE_INTERNAL = 2 };

#define NODE_HEADER 12
#define LEAF_CELL ROW_SIZE
#define LEAF_MAX ((PAGE_SIZE - NODE_HEADER) / LEAF_CELL) /* 12 rows */
#define INTERNAL_CELL 8
/* 62 cells fit; three keeps the tree growing taller after only a few dozen rows. */
#define INTERNAL_MAX 3

static inline uint8_t node_type(const uint8_t *pg) { return pg[0]; }
static inline bool node_is_root(const uint8_t *pg) { return pg[1] != 0; }
static inline void node_set_root(uint8_t *pg, bool root) { pg[1] = root; }
static inline uint32_t node_count(const uint8_t *pg) { return get_u16(pg + 2); }
static inline void node_set_count(uint8_t *pg, uint32_t n) { put_u16(pg + 2, (uint16_t)n); }
static inline uint32_t node_parent(const uint8_t *pg) { return get_u32(pg + 4); }
static inline void node_set_parent(uint8_t *pg, uint32_t n) { put_u32(pg + 4, n); }

static inline uint32_t leaf_next(const uint8_t *pg) { return get_u32(pg + 8); }
static inline void leaf_set_next(uint8_t *pg, uint32_t n) { put_u32(pg + 8, n); }
static inline uint8_t *leaf_cell(uint8_t *pg, uint32_t i) { return pg + NODE_HEADER + i * LEAF_CELL; }
static inline uint32_t leaf_key(const uint8_t *pg, uint32_t i) {
    return get_u32(pg + NODE_HEADER + i * LEAF_CELL);
}

static inline uint32_t internal_right(const uint8_t *pg) { return get_u32(pg + 8); }
static inline void internal_set_right(uint8_t *pg, uint32_t n) { put_u32(pg + 8, n); }
static inline uint32_t internal_key(const uint8_t *pg, uint32_t i) {
    return get_u32(pg + NODE_HEADER + i * INTERNAL_CELL + 4);
}
/* Child i for i < count, and the right-most child for i == count. */
static inline uint32_t internal_child(const uint8_t *pg, uint32_t i) {
    return i == node_count(pg) ? internal_right(pg) : get_u32(pg + NODE_HEADER + i * INTERNAL_CELL);
}
static inline void internal_set_cell(uint8_t *pg, uint32_t i, uint32_t child, uint32_t key) {
    put_u32(pg + NODE_HEADER + i * INTERNAL_CELL, child);
    put_u32(pg + NODE_HEADER + i * INTERNAL_CELL + 4, key);
}
static inline void internal_init(uint8_t *pg, bool root) {
    memset(pg, 0, PAGE_SIZE);
    pg[0] = NODE_INTERNAL;
    node_set_root(pg, root);
}

/* leaf.c */
void leaf_init(uint8_t *pg, bool root);
uint32_t leaf_lower_bound(const uint8_t *pg, uint32_t key);
void leaf_insert_at(uint8_t *pg, uint32_t i, const row *r);

#endif
```

Three things in it are pure C. The accessors are `static inline` functions, not macros, so they are type-checked and the compiler still inlines them. Integers go through `get_u16`, `get_u32` and their `put` twins from lesson 2, never through a cast of `pg + 8` to `uint32_t *`: that cast is both a byte-order assumption and, on some machines, an unaligned access, and the standard calls it undefined behaviour either way. And `LEAF_MAX` is computed from the page size, 12 cells, rather than written as a number.

The file also describes the inner nodes' layout. You will meet it in lesson 4; only the leaf matters here.

## Where a key goes

The three leaf functions are what you write in this lesson. `leaf_init` clears a page and makes it an empty leaf. The other two are the heart of it.

**Finding the slot.** The cells are sorted by key, so the position for a new key is found by binary search. `leaf_lower_bound` returns the index of the first cell whose key is greater than or equal to the one you want, or `count` if every key is smaller. That one answer serves three purposes: it is where a new key goes, it is the cell to compare to detect a duplicate, and, for a later query, it is where to start reading:

```text
keys in the leaf:   10   20   30   40   50           count = 5
                     0    1    2    3    4

lower_bound(5)  = 0     (before everything)
lower_bound(30) = 2     (found: cell 2 has key 30)
lower_bound(35) = 3     (not found: would go before the 40)
lower_bound(60) = 5     (after everything: count)
```

The search keeps a half-open range `[lo, hi)` and halves it: if the middle key is smaller than the target the answer is to the right of it, otherwise the middle could itself be the answer, so `hi` becomes `mid`. Writing the midpoint as `lo + (hi - lo) / 2` instead of `(lo + hi) / 2` is the habit of a language where `lo + hi` can overflow.

**Opening the slot.** Inserting at index `i` means the cells `i` to `count - 1` each move one cell to the right, and then the new row is written into the gap. The moved cells overlap their own destination, and that is the one fact about `memmove` this lesson depends on: `memcpy` has undefined behaviour when source and destination overlap, and `memmove` is defined for it. Moving 40-byte cells by 40 bytes overlaps by definition.

```c
#include <string.h>
#include "node.h"

void leaf_init(uint8_t *pg, bool root) {
    memset(pg, 0, PAGE_SIZE);
    pg[0] = NODE_LEAF;
    node_set_root(pg, root);
}

/* The index of the first row whose key is >= key; node_count if every key is smaller. */
uint32_t leaf_lower_bound(const uint8_t *pg, uint32_t key) {
    uint32_t lo = 0, hi = node_count(pg);
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (leaf_key(pg, mid) < key) lo = mid + 1;
        else hi = mid;
    }
    return lo;
}

/* Insert r at index i, sliding the rows from i on one slot to the right. The caller has
 * checked that the leaf has room and that i is the right place. */
void leaf_insert_at(uint8_t *pg, uint32_t i, const row *r) {
    uint32_t n = node_count(pg);
    memmove(leaf_cell(pg, i + 1), leaf_cell(pg, i), (n - i) * LEAF_CELL);
    row_encode(r, leaf_cell(pg, i));
    node_set_count(pg, n + 1);
}
```

`leaf_insert_at` assumes its caller has checked that the leaf has room and that `i` is the right index. It does not check; the caller already knows. Which caller? The store.

## The store on a tree

The store of lesson 2 is replaced. Page 0 is still a header, now with the page number of the **root** of the tree (it is 1, a single leaf, for now), and the tree's pages follow. The code that moves through the tree is in `tree.c`; at this lesson it has one job:

```c
st_status store_insert(store *s, const row *r) {
    if (pager_room(s->p) < 16) return ST_FULL; /* a split may allocate several pages */
    uint32_t leafno = tree_find_leaf(s, r->id);
    if (leafno == PAGE_NONE) return ST_IO;

    uint8_t *pg = pager_get(s->p, leafno);
    uint32_t n = node_count(pg);
    uint32_t i = leaf_lower_bound(pg, r->id);
    if (i < n && leaf_key(pg, i) == r->id) return ST_DUP;

    if (n >= LEAF_MAX) {
        return ST_FULL; /* one leaf is all there is until lesson 4 */
    }
    leaf_insert_at(pager_get_w(s->p, leafno), i, r);
    return ST_OK;
}
```

The decisions line up in the order they are cheapest to make: find the leaf (there is one), find the slot with `leaf_lower_bound`, compare the key already there for a duplicate, and refuse an insert into a full leaf. `pager_get` is used for the reads and `pager_get_w` only at the last line, after every check has passed, so a refused insert marks nothing dirty. A full leaf returns `ST_FULL`: the 13th row has nowhere to go until lesson 4.

Reading is a cursor loop again. `cursor_first` sits on cell 0 of the leaf, `cursor_next` moves to the next cell and, when it runs off the end, would follow the `next leaf` pointer. With one leaf that pointer is 0 and the cursor ends. The loop already works for any number of leaves, which is why lessons 4 and 5 do not touch it.

Two debugging commands arrive with the tree and stay to the end. `.btree` prints the structure, and `.check` walks the whole tree and verifies its rules: keys ascending, every pointer pointing back, every leaf at the same depth.

## Running it

Delete any database from the last lesson first: its header says `tinydb00`, and this version, which keeps the root page number in the header, writes `tinydb01`. The program refuses a file it does not recognise instead of misreading it.

```console
$ printf 'tinydb00' | dd of=old.db bs=512 count=1 conv=sync status=none
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ ./prog old.db
cannot open old.db
$ printf 'insert 30 cy 41\ninsert 10 ada 36\ninsert 20 bo 20\ninsert 20 dup 1\nselect\n.btree\n.check\n.exit\n' | ./prog tiny.db
ok
ok
ok
error: duplicate key 20
(10, ada, 36)
(20, bo, 20)
(30, cy, 41)
leaf page 1 (3 rows: 10 20 30)
tree ok: 3 rows in 1 leaves, 1 levels
```

The rows come back in key order though they arrived 30, 10, 20, and the duplicate is refused. Fill the leaf, and the 13th row has nowhere to go:

```console
$ (for i in 40 39 38 37 36 35 34 33 32 31; do echo "insert $i u$i 50"; done; echo .btree) | ./prog tiny.db | tail -3
ok
error: table full
leaf page 1 (12 rows: 10 20 30 32 33 34 35 36 37 38 39 40)
```

The leaf holds 12 rows: the three from before and nine of the ten new ones. The tenth, key 31, is the 13th row, and its answer is `error: table full`. The `.btree` line shows the 12 keys in order. The next lesson replaces that error with a split.

```quiz
id: leaf-lower-bound
question: "A leaf holds keys 10, 20, 30, 40, 50. What does `leaf_lower_bound` return for 35, and what does the store do with an insert of key 35?"
options:
  - text: "3, and it inserts at index 3, moving the cells for 40 and 50 one slot right"
    correct: true
    why: "35 is not present, so the answer is where it would go: the first key >= 35 is 40, at index 3. The store sees leaf_key(3) != 35, so it is not a duplicate, and leaf_insert_at shifts cells 3 and 4."
  - text: "2, because 30 is the largest key below 35"
    why: "lower_bound returns the first key greater than or equal to the target, not the last smaller one. That is index 3, the cell with key 40."
  - text: "-1, because 35 is not in the leaf"
    why: "lower_bound never reports absence with a sentinel; it always returns a valid insert position from 0 to count."
  - text: "5, because the leaf is searched linearly to the end"
    why: "The search is binary and stops at the first key >= 35. 5 is the answer only for a key above 50."
explain: "lower_bound is an insert position, not a membership test. Comparing the key at that position with the target is how the caller learns whether it is a duplicate."
```

```quiz
id: leaf-memmove
question: "`leaf_insert_at` slides cells `i` to `count - 1` one cell to the right before writing the new row. Why `memmove` and not `memcpy`?"
options:
  - text: "The source and destination ranges overlap, and only memmove is defined for overlapping memory"
    correct: true
    why: "Moving cells by one cell in the same page puts the destination partly on top of the source. memcpy on overlapping ranges is undefined behaviour; memmove behaves as if it copied through a temporary."
  - text: "memmove is faster for large sizes"
    why: "memmove is usually no faster than memcpy. The reason is correctness: memcpy's contract forbids overlap."
  - text: "memcpy cannot copy 40-byte units"
    why: "memcpy copies any number of bytes. Size is not the issue; overlap is."
  - text: "memmove also zeroes the vacated cell"
    why: "Neither function touches bytes outside the destination. The cell at index i keeps its old bytes until row_encode overwrites it."
explain: "Shifting an array within itself overlaps source and destination. That is the case memmove exists for."
```

```quiz
id: leaf-capacity
question: "`LEAF_MAX` is `(PAGE_SIZE - NODE_HEADER) / LEAF_CELL`. With 512-byte pages, a 12-byte header and 40-byte cells, how many rows fit in a leaf, and how many bytes of the page are unused?"
options:
  - text: "12 rows, 20 bytes unused"
    correct: true
    why: "(512 - 12) / 40 = 12 with a remainder of 20: 12 + 12 * 40 = 492, and 512 - 492 = 20."
  - text: "12 rows, 0 bytes unused"
    why: "12 * 40 = 480 and the header is 12, so 492 bytes are used and 20 are left over."
  - text: "13 rows, because 512 / 40 = 12.8 rounds up"
    why: "Integer division truncates, and 13 cells would need 12 + 520 = 532 bytes, which is more than a page."
  - text: "12 rows, 12 bytes unused"
    why: "The 12 header bytes are used, not unused. The unused part is the 20-byte remainder after the last cell."
explain: "Integer division gives the number of whole cells; the remainder is padding at the end of the page."
```

```task
id: write-leaf
title: Write the leaf
goal: |
  In `~/lab/project-database/db`, `leaf.c` is a stub that does nothing. Write the three functions
  declared in `node.h`: `leaf_init` makes the page an empty leaf (zero the whole page, set the type,
  set the root flag), `leaf_lower_bound` is the binary search for the first key greater than or
  equal to the target (or `count`), and `leaf_insert_at` shifts the cells from `i` one place right
  with `memmove`, encodes the row into cell `i`, and increments the count. The tree around them is
  already written.
hints:
  - "Search the half-open range `[lo, hi)`: if `leaf_key(pg, mid) < key` then `lo = mid + 1`, else `hi = mid`."
  - "The number of bytes to move is `(count - i) * LEAF_CELL`, from `leaf_cell(pg, i)` to `leaf_cell(pg, i + 1)`."
  - "`row_encode(r, leaf_cell(pg, i))` writes the 40 bytes; `node_set_count` stores the new count."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/btree-leaf.sh
  prepare_btree_leaf
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: leaf pages stay sorted and the search is a lower bound
    run: |
      cy-test /home/learner/lab/project-database/db <<'C'
      #include <cy/assert.h>
      #include <stdio.h>
      #include "node.h"
      static row mk(uint32_t id) {
          row r = {.id = id, .age = id * 2};
          snprintf(r.name, sizeof r.name, "user%u", id);
          return r;
      }
      CY_TEST(sorted_inserts) {
          uint8_t pg[PAGE_SIZE];
          leaf_init(pg, true);
          CY_ASSERT_EQ(node_type(pg), NODE_LEAF);
          CY_ASSERT(node_is_root(pg));
          CY_ASSERT_EQ(node_count(pg), 0);
          uint32_t order[] = {50, 10, 30, 20, 40};
          for (int i = 0; i < 5; i++) {
              row r = mk(order[i]);
              leaf_insert_at(pg, leaf_lower_bound(pg, r.id), &r);
          }
          CY_ASSERT_EQ(node_count(pg), 5);
          for (uint32_t i = 0; i < 5; i++) CY_ASSERT_EQ(leaf_key(pg, i), (i + 1) * 10);
          row back;
          row_decode(leaf_cell(pg, 2), &back);
          CY_ASSERT_STR(back.name, "user30");
          CY_ASSERT_EQ(back.age, 60);
      }
      CY_TEST(lower_bound) {
          uint8_t pg[PAGE_SIZE];
          leaf_init(pg, false);
          CY_ASSERT(!node_is_root(pg));
          CY_ASSERT_EQ(leaf_lower_bound(pg, 7), 0);
          for (uint32_t k = 10; k <= 50; k += 10) {
              row r = mk(k);
              leaf_insert_at(pg, node_count(pg), &r);
          }
          CY_ASSERT_EQ(leaf_lower_bound(pg, 5), 0);
          CY_ASSERT_EQ(leaf_lower_bound(pg, 10), 0);
          CY_ASSERT_EQ(leaf_lower_bound(pg, 30), 2);
          CY_ASSERT_EQ(leaf_lower_bound(pg, 35), 3);
          CY_ASSERT_EQ(leaf_lower_bound(pg, 50), 4);
          CY_ASSERT_EQ(leaf_lower_bound(pg, 51), 5);
      }
      CY_TEST(a_full_leaf_descending) {
          uint8_t pg[PAGE_SIZE];
          leaf_init(pg, true);
          for (uint32_t k = LEAF_MAX; k >= 1; k--) {
              row r = mk(k);
              leaf_insert_at(pg, leaf_lower_bound(pg, k), &r);
          }
          CY_ASSERT_EQ(node_count(pg), LEAF_MAX);
          for (uint32_t i = 0; i < LEAF_MAX; i++) CY_ASSERT_EQ(leaf_key(pg, i), i + 1);
      }
      C
    expect: ok
  - name: select comes back in key order and a duplicate is refused
    run: |
      rm -f /tmp/pd-leaf.db
      printf 'insert 30 cy 41\ninsert 10 ada 36\ninsert 20 bo 20\ninsert 20 dup 1\nselect\n.btree\n.check\n.exit\n' | cy-run /home/learner/lab/project-database/db /tmp/pd-leaf.db
    expect: |
      ok
      ok
      ok
      error: duplicate key 20
      (10, ada, 36)
      (20, bo, 20)
      (30, cy, 41)
      leaf page 1 (3 rows: 10 20 30)
      tree ok: 3 rows in 1 leaves, 1 levels
  - name: a leaf holds 12 rows and the 13th is refused
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-leaf2.db
      for i in 13 12 11 10 9 8 7 6 5 4 3 2 1; do echo "insert $i u$i 30"; done | cy-run $D /tmp/pd-leaf2.db > /tmp/pd-leaf2.out
      grep -c '^ok' /tmp/pd-leaf2.out
      grep '^error' /tmp/pd-leaf2.out
      printf 'select\n.exit\n' | cy-run $D /tmp/pd-leaf2.db | sed -n '1p;$p'
    expect: |
      12
      error: table full
      (2, u2, 30)
      (13, u13, 30)
solution: |
  @include shared/btree-leaf-solve.sh
  solve_btree_leaf
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
Inserting by shifting an array inside itself is the textbook place to reach for `memcpy`, and it
looks fine on small inputs, because many C libraries implement `memcpy` so that short overlapping
copies happen to work. The sanitizer does not give it the benefit of the doubt:

```console
$ sed -i 's/memmove(/memcpy(/' leaf.c
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ (for i in 5 4 3 2 1; do echo "insert $i u$i 3"; done; echo .exit) | ./prog m.db 2>&1 | grep -E 'ERROR|SUMMARY'
==93653==ERROR: AddressSanitizer: memcpy-param-overlap: memory ranges [0x7c67167e0334,0x7c67167e0384) and [0x7c67167e030c, 0x7c67167e035c) overlap
SUMMARY: AddressSanitizer: memcpy-param-overlap /home/learner/lab/project-database/db/leaf.c:25 in leaf_insert_at
```

The two ranges it prints are the cells before and after the shift: 80 bytes long, 40 bytes apart,
so each overlaps the other by 40. Without the sanitizer, whether the result is right depends on the
libc's copy direction, and a libc update can break a database that passed every test. Use `memmove`
whenever source and destination can be in the same buffer.
````
