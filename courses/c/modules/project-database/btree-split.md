---
id: btree-split
title: "A B+tree: splitting"
summary: "When a leaf is full, split it in two, link the halves, and grow the tree upward with its first internal node."
minutes: 32
objectives:
  - "Describe the split of a full leaf: how the rows divide, which page is new, and what the parent must learn"
  - "Lay out an internal node as child pointers and separator keys, and say what each key promises"
  - "Create a new root when the root splits, and keep the header's root pointer correct"
sources:
  - title: "Let's Build a Simple Database: Part 10, Splitting a Leaf Node"
    url: https://cstack.github.io/db_tutorial/parts/part10.html
  - title: "Let's Build a Simple Database: Part 11, Recursively Searching the B-Tree"
    url: https://cstack.github.io/db_tutorial/parts/part11.html
  - title: "SQLite database file format: B-tree pages"
    url: https://www.sqlite.org/fileformat.html
  - title: "cppreference: memcpy"
    url: https://en.cppreference.com/w/c/string/byte/memcpy
resources:
  - title: "Let's Build a Simple Database: Part 12, Scanning a Multi-Level B-Tree"
    url: https://cstack.github.io/db_tutorial/parts/part12.html
    kind: guide
    note: "How the cursor moves from one leaf to the next, which this project does with the next-leaf pointer."
---

At the end of lesson 3 the 13th insert returned `table full`. A B+tree never says that. When a node has no room it **splits**: it gives half its contents to a new sibling, and the parent, which has to know about the new sibling, gains one entry. If the node was the root there is no parent, so a new root is made, and the tree gets one level taller. A B+tree grows from the top, which is why every leaf is always the same distance from the root.

This lesson is the first split and the first internal node. The leaf is yours to split; the code that inserts into an existing parent is given, and lesson 5 is where you write that.

## What an internal node holds

A leaf holds rows. An **internal node** holds no rows at all: it holds pointers to child pages and, between them, the keys that tell a search which child to follow. In this tree an internal node with `n` keys has `n + 1` children, laid out like this:

```text
internal page:   header (12 bytes, count = n, right-most child in bytes 8..11)
                 cell 0: child 0, key 0    ->  every key in child 0 is <= key 0
                 cell 1: child 1, key 1    ->  every key in child 1 is  > key 0 and <= key 1
                 ...
                 cell n-1: child n-1, key n-1
                 right child                ->  every key in it is > key n-1

        page 3  [ 6 | 12 | 18 ]
               /    |     |    \
        page 1   page 2  page 4  page 5
        1..6     7..12   13..18  19..30
```

Each **key** is the largest key found anywhere in the subtree to its left. That is a promise the tree keeps, and it is what makes a search work: to find key 14, walk the keys until one is greater than or equal to 14 (that is 18), and follow the child to its left, page 4. A key bigger than all of them goes to the right-most child, which has no key of its own. `tree_find_leaf` in `tree.c` does this walk with the same binary search as a leaf, then reads the child page and repeats until it reaches a leaf. Its loop is already written.

## What a split does

A full leaf holds 12 rows and the 13th arrives at index `i`. The rows divide in two, and the new row goes into whichever half it belongs to:

```text
before:   page 1 (root leaf)   1  2  3  4  5  6  7  8  9 10 11 12      insert 13

step 1    gather the 13 rows in order in a scratch buffer
step 2    page 1 keeps the first 6:   1 2 3 4 5 6
step 3    new page 2 gets the other 7:   7 8 9 10 11 12 13
step 4    chain:  page 1 -> page 2 -> (what page 1 pointed to before)
step 5    the parent learns about page 2.  There is no parent, so:
          new page 3 becomes the root:   [ 6 ]   child 0 = page 1, right child = page 2

after:                page 3  [ 6 ]
                       /           \
               page 1 (1..6)  ->  page 2 (7..13)
```

The scratch buffer in step 1 is the design choice worth noticing. Sliding the right half of the old page into the new one in place is possible, but it has three cases (the new row lands in the left half, in the right half, or exactly between), each with its own arithmetic, and a failure halfway through leaves two half-moved pages. Gathering all 13 cells in a stack buffer of `(LEAF_MAX + 1) * LEAF_CELL` bytes, in sorted order, and then dealing them out with two `memcpy`s has no cases at all. The price is 520 bytes of stack and one extra copy per split, and splits are rare: a leaf must fill up again before it splits again.

Step 4 is the **leaf chain**: each leaf's `next` points at the leaf to its right. A scan of the whole table never has to go back up to a parent, because it walks the leaves like a linked list; that is why the cursor from lesson 3 needs no change.

## The code you write

`split.c` has three functions. The first is the split itself:

```c
st_status leaf_split_insert(store *s, uint32_t leafno, uint32_t i, const row *r) {
    /* lay out the 13 rows the two leaves must hold, in order, in a scratch buffer */
    uint8_t all[(LEAF_MAX + 1) * LEAF_CELL];
    uint8_t *old = pager_get_w(s->p, leafno);
    memcpy(all, leaf_cell(old, 0), i * LEAF_CELL);
    row_encode(r, all + i * LEAF_CELL);
    memcpy(all + (i + 1) * LEAF_CELL, leaf_cell(old, i), (LEAF_MAX - i) * LEAF_CELL);

    uint32_t newno = pager_alloc(s->p);
    if (newno == PAGE_NONE) return ST_FULL;
    uint8_t *right = pager_get_w(s->p, newno);
    leaf_init(right, false);

    uint32_t keep = (LEAF_MAX + 1) / 2;
    memcpy(leaf_cell(old, 0), all, keep * LEAF_CELL);
    node_set_count(old, keep);
    memcpy(leaf_cell(right, 0), all + keep * LEAF_CELL, (LEAF_MAX + 1 - keep) * LEAF_CELL);
    node_set_count(right, LEAF_MAX + 1 - keep);

    leaf_set_next(right, leaf_next(old)); /* splice into the chain of leaves */
    leaf_set_next(old, newno);
    return tree_add_split(s, leafno, newno);
}
```

`memcpy` is correct here, unlike in lesson 3: the scratch buffer and the pages never overlap. `pager_alloc` is called after the scratch buffer is built and before the pages are rewritten, and the new page comes back zeroed and dirty. Both pointers stay valid across it because the pager never moves a page.

The last line hands the pair to `tree_add_split`, and that decides what happens next:

```c
st_status tree_add_split(store *s, uint32_t left, uint32_t right) {
    if (node_is_root(pager_get(s->p, left))) return tree_new_root(s, left, right);
    return internal_insert(s, node_parent(pager_get(s->p, left)), left, right);
}
```

If the page that split was the root, the tree needs a new root. Otherwise the new half must be recorded in the parent, which is `internal_insert`, given for this lesson. Making the new root is the other half of your work:

```c
st_status tree_new_root(store *s, uint32_t left, uint32_t right) {
    uint32_t no = pager_alloc(s->p);
    if (no == PAGE_NONE) return ST_FULL;
    uint8_t *root = pager_get_w(s->p, no);
    uint8_t *l = pager_get_w(s->p, left);
    uint8_t *r = pager_get_w(s->p, right);

    internal_init(root, true);
    internal_set_cell(root, 0, left, node_max_key(s, left));
    node_set_count(root, 1);
    internal_set_right(root, right);

    node_set_root(l, false);
    node_set_parent(l, no);
    node_set_parent(r, no);
    tree_set_root(s, no);
    return ST_OK;
}
```

The old root does not stay the root, and neither page is moved: a **new** page is allocated, it becomes the parent of both, and the root flag moves. The tree's address changes, which is why the root page number is recorded in the header page and not a constant: `tree_set_root` updates both the in-memory `s->root` and the 4 bytes in page 0. Skip the second and the file reopens with a root that is now a leaf in the middle of the tree. The two children need their `parent` field set to the new root, and the left one needs `is_root` cleared.

## The part that is given

`internal_insert` puts a new child into an existing parent, just after the child that split. In this lesson it has no answer for a parent that is already full; lesson 5 supplies one. It is short, and the idea is the same one the leaf split used: gather, then rewrite.

```c
#include <assert.h>
#include "tree.h"

/* Write m children and their max keys into an internal page: the last child has no key
 * of its own, it becomes the right-most pointer. */
static void fill(uint8_t *pg, const uint32_t *ch, const uint32_t *mx, uint32_t m) {
    for (uint32_t i = 0; i + 1 < m; i++) internal_set_cell(pg, i, ch[i], mx[i]);
    node_set_count(pg, m - 1);
    internal_set_right(pg, ch[m - 1]);
}

/* Page `left` split in two; `right` is the new half. Put `right` into `parent` just after left. */
st_status internal_insert(store *s, uint32_t parent, uint32_t left, uint32_t right) {
    uint8_t *p = pager_get_w(s->p, parent);
    uint32_t n = node_count(p);

    /* the parent's children with the new one after left, and the largest key under each */
    uint32_t ch[INTERNAL_MAX + 2], mx[INTERNAL_MAX + 2];
    uint32_t m = 0;
    for (uint32_t i = 0; i <= n; i++) {
        uint32_t c = internal_child(p, i);
        if (c == left) {
            ch[m] = left;
            mx[m++] = node_max_key(s, left);
            ch[m] = right;
            mx[m++] = node_max_key(s, right);
        } else {
            ch[m] = c;
            mx[m++] = i < n ? internal_key(p, i) : node_max_key(s, c);
        }
    }

    assert(m <= INTERNAL_MAX + 1); /* lesson 5 handles a full parent */
    fill(p, ch, mx, m);
    node_set_parent(pager_get_w(s->p, right), parent);
    return ST_OK;
}
```

The arrays hold the parent's children in order, with the new right half after the left, and the largest key under each (`node_max_key` walks down the right-most children to a leaf). `fill` writes them back, and the last child becomes the right-most pointer, which has no key. When the parent already has `INTERNAL_MAX` keys (3 for this project, far below the 62 that fit in a page, so that a few dozen rows build a deep tree) the assertion would fire. The store checks first and refuses the insert, so it never does:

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
        /* the parent has no room and internal nodes cannot split yet */
        if (!node_is_root(pg) && node_count(pager_get(s->p, node_parent(pg))) >= INTERNAL_MAX)
            return ST_FULL;
        return leaf_split_insert(s, leafno, i, r);
    }
    leaf_insert_at(pager_get_w(s->p, leafno), i, r);
    return ST_OK;
}
```

## Running it

Thirteen inserts split the root leaf:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ (for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert $i u$i 30"; done; echo .btree; echo .check; echo .exit) | ./prog tiny.db | tail -4
internal page 3 (1 key: 6)
  leaf page 1 (6 rows: 1 2 3 4 5 6)
  leaf page 2 (7 rows: 7 8 9 10 11 12 13)
tree ok: 13 rows in 2 leaves, 2 levels
```

Rows come back in key order across both leaves. Keep going: 40 rows go in a fresh file, in order, and the tree grows until the root has no room:

```console
$ rm tiny.db
$ (for i in $(seq 1 40); do echo "insert $i u$i 30"; done; echo .btree; echo .check; echo .exit) | ./prog tiny.db > out.txt
$ grep -c 'table full' out.txt
10
$ grep -v -e '^ok' -e 'table full' out.txt
internal page 3 (3 keys: 6 12 18)
  leaf page 1 (6 rows: 1 2 3 4 5 6)
  leaf page 2 (6 rows: 7 8 9 10 11 12)
  leaf page 4 (6 rows: 13 14 15 16 17 18)
  leaf page 5 (12 rows: 19 20 21 22 23 24 25 26 27 28 29 30)
tree ok: 30 rows in 4 leaves, 2 levels
```

The root holds three keys and four leaves, and a fifth leaf would need a fifth child, so keys 31 to 40 are refused (`table full`) and, importantly, refused cleanly: `.check` still says the tree is sound. Lesson 5 lifts that limit.

```quiz
id: split-trace-end
question: "A leaf holds keys 1 to 12 and is the root. Key 13 is inserted. After the split, what are the two leaves and the new root's single key?"
options:
  - text: "Leaves 1..6 and 7..13, and the root's key is 6"
    correct: true
    why: "13 rows split as 6 and 7. The root's key is the largest key in its left child, which is 6."
  - text: "Leaves 1..12 and 13, and the root's key is 12"
    why: "That is a split by the new key alone. This split deals the 13 rows out evenly: (12 + 1) / 2 = 6 stay in the old leaf."
  - text: "Leaves 1..6 and 7..13, and the root's key is 7"
    why: "A key is the largest in the left subtree, 6, not the smallest in the right one."
  - text: "Leaves 1..7 and 8..13, and the root's key is 7"
    why: "The left leaf keeps (LEAF_MAX + 1) / 2 = 6 rows, so the right gets 7."
explain: "The 13 rows are dealt 6 and 7, the old page keeps the left 6, and the new root's key is the left child's maximum."
```

```quiz
id: split-trace-front
question: "A leaf holds keys 1 to 12 and is the root. Key 0 is inserted, so `i` is 0. What is the new root's key?"
options:
  - text: "5"
    correct: true
    why: "The 13 rows in order are 0..12. The first 6 (0 to 5) stay on the left, so the left child's maximum, and the root's key, is 5."
  - text: "6"
    why: "6 would be the answer if the new row went on the right; here it sorts first, so the left half is 0, 1, 2, 3, 4, 5."
  - text: "0"
    why: "The key is the largest key in the left subtree, not the key that was just inserted."
  - text: "12"
    why: "12 is the largest key overall, which is the right child's maximum. The root's key is for the left child."
explain: "Where the new row lands does not change the division: 13 sorted rows, 6 on the left. The new row at the front just shifts the keys, so the left maximum is 5."
```

```quiz
id: split-root-pointer
question: "Why does `tree_new_root` call `tree_set_root`, which writes into page 0, instead of leaving the old root in place and copying the new contents into it?"
options:
  - text: "The root is a page like any other, so the tree's entry point is a number kept in the header and updated when the root changes"
    correct: true
    why: "The old root page now holds the left half of the rows and cannot also be the parent. A new page becomes the root, and the header's root field is how the next open finds it."
  - text: "Page 0 is where the new root page is stored"
    why: "Page 0 holds the header, with the magic text, the page size and the root page number. The new root is a freshly allocated page."
  - text: "The pager requires page 0 to be written after every split"
    why: "The pager has no such rule. The header is written because it holds the root pointer that changed."
  - text: "So that the old root can be freed"
    why: "Nothing is freed. The old root page keeps living as the left child."
explain: "The tree is reached through one number in the header. Growing at the top changes that number, so it must be saved with the pages it points to."
```

```task
id: write-split
title: Write the leaf split
goal: |
  In `~/lab/project-database/db`, `split.c` is a stub where nothing can split, so the table is full
  after 12 rows. Write the three functions declared in `tree.h`. `leaf_split_insert` gathers the
  leaf's 12 rows plus the new one (at index `i`) in a scratch buffer, allocates a new page, keeps
  the first `(LEAF_MAX + 1) / 2` rows in the old leaf and puts the rest in the new one, links the
  new leaf into the chain after the old one, and calls `tree_add_split`. `tree_add_split` makes a
  new root if the page that split is the root, and otherwise calls `internal_insert` with the
  split page's parent. `tree_new_root` allocates a root page, gives it the old page as child 0 (key
  = its maximum) and the new page as the right-most child, fixes both children's parent field and
  the old page's root flag, and calls `tree_set_root`.
hints:
  - "The scratch buffer is `uint8_t all[(LEAF_MAX + 1) * LEAF_CELL]`: copy `i` cells, `row_encode` the new row at `i`, then copy the remaining `LEAF_MAX - i` cells after it."
  - "`leaf_set_next(right, leaf_next(old))` before `leaf_set_next(old, newno)`, or the chain loses the leaves to the right."
  - "`internal_set_cell(root, 0, left, node_max_key(s, left))`, `node_set_count(root, 1)`, `internal_set_right(root, right)`."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/btree-split.sh
  prepare_btree_split
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: 13 rows make two leaves under a root
    run: |
      rm -f /tmp/pd-split.db
      (for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert $i u$i 30"; done; echo .btree; echo .check) | cy-run /home/learner/lab/project-database/db /tmp/pd-split.db | tail -4 | sed 's/page [0-9]*/page N/; s/ in .*//'
    expect: |
      internal page N (1 key: 6)
        leaf page N (6 rows: 1 2 3 4 5 6)
        leaf page N (7 rows: 7 8 9 10 11 12 13)
      tree ok: 13 rows
  - name: descending inserts split at the front and rows stay in order
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-split2.db
      (for i in $(seq 30 -1 1); do echo "insert $i u$i 30"; done; echo .check) | cy-run $D /tmp/pd-split2.db | grep -c '^ok'
      printf '.check\nselect\n.exit\n' | cy-run $D /tmp/pd-split2.db | sed 's/ in .*//' | sed -n '1p;2p;$p'
    expect: |
      30
      tree ok: 30 rows
      (1, u1, 30)
      (30, u30, 30)
  - name: the store still works when the tree cannot grow further
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-split3.db
      (for i in $(seq 1 45); do echo "insert $i u$i 30"; done; echo .check) | cy-run $D /tmp/pd-split3.db > /tmp/pd-split3.out
      grep -c '^ok' /tmp/pd-split3.out | awk '{ print ($1 >= 25 ? "enough" : "too few") }'
      grep -c 'table full' /tmp/pd-split3.out | awk '{ print ($1 >= 1 ? "refused" : "nothing refused") }'
      tail -1 /tmp/pd-split3.out | cut -c1-8
    expect: |
      enough
      refused
      tree ok:
  - name: every row is found through the tree by the store API
    run: |
      cy-test /home/learner/lab/project-database/db <<'C'
      #include <cy/assert.h>
      #include <stdio.h>
      #include "store.h"
      CY_TEST(scan_in_order) {
          remove("/tmp/pd-split4.db");
          store *s = store_open("/tmp/pd-split4.db");
          CY_ASSERT(s != nullptr);
          uint32_t n = 0;
          for (uint32_t k = 1; k <= 24; k++) {
              uint32_t id = (k * 7) % 25;
              row r = {.id = id, .age = k};
              snprintf(r.name, sizeof r.name, "u%u", id);
              CY_ASSERT_EQ(store_insert(s, &r), ST_OK);
          }
          FILE *devnull = fopen("/dev/null", "w");
          CY_ASSERT_EQ(store_check(s, devnull), 0);
          fclose(devnull);
          cursor c;
          row r;
          uint32_t prev = 0;
          for (cursor_first(s, &c); cursor_row(&c, &r); cursor_next(&c)) {
              CY_ASSERT(r.id > prev);
              prev = r.id;
              n++;
          }
          CY_ASSERT_EQ(n, 24);
          cursor_seek(s, 13, &c);
          CY_ASSERT(cursor_row(&c, &r));
          CY_ASSERT_EQ(r.id, 13);
          CY_ASSERT_EQ(store_close(s), 0);
          remove("/tmp/pd-split4.db");
      }
      C
    expect: ok
solution: |
  @include shared/btree-split-solve.sh
  solve_btree_split
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
A split touches three pages and five fields, and a missed field is a corrupt tree that still
answers some queries. Leave out clearing the old root's flag (`node_set_root(l, false)`) and the
inserts all report `ok`, the rows come back, and only the checker notices that page 1 claims to be
the root while it hangs under another page:

```console
$ sed -i '/node_set_root(l, false);/d' split.c
$ gcc -std=c23 -Wall -Wextra -g *.c -o prog
$ rm -f broken.db
$ (for i in 1 2 3 4 5 6 7 8 9 10 11 12 13; do echo "insert $i u$i 30"; done; echo .check) | ./prog broken.db | tail -2
ok
tree broken: page 1: is marked root but has a parent
```

This is why `.check` exists and why this project keeps running it. A tree is a set of invariants
spread over many pages, and no single insert can tell you that one of them is broken. Run the
checker after anything that restructures, the way you would run a test after a refactor.
````
