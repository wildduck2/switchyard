---
id: btree-internal
title: "A B+tree: internal nodes"
summary: "Split an internal node when it is full, push the split upward until it reaches the root, and verify that the tree stays balanced however the keys arrive."
minutes: 32
objectives:
  - "Split a full internal node into two, deciding which keys stay, which move and which go up"
  - "Keep every child's parent pointer correct after a node moves its children"
  - "Explain why the tree stays balanced, and use .check to prove it on shuffled input"
sources:
  - title: "Let's Build a Simple Database: Part 13, Updating Parent Node After a Split"
    url: https://cstack.github.io/db_tutorial/parts/part13.html
  - title: "Let's Build a Simple Database: Part 14, Splitting Internal Nodes"
    url: https://cstack.github.io/db_tutorial/parts/part14.html
  - title: "SQLite database file format: B-tree pages"
    url: https://www.sqlite.org/fileformat.html
  - title: "valgrind: Memcheck manual"
    url: https://valgrind.org/docs/manual/mc-manual.html
resources:
  - title: "Wikipedia: B+ tree"
    url: https://en.wikipedia.org/wiki/B%2B_tree
    kind: article
    note: "The general algorithms, with the min and max fill rules this fixed-fanout version leaves out."
---

Lesson 4 left the tree able to grow only until its root held three keys. Past 30 sequential rows the store said `table full`, not because the file was full but because the root, an internal node, had no way to split. This lesson writes that: an internal node that splits, hands the news to its own parent, and so on up to the root.

That makes the B+tree's central trick complete. Nodes split from the bottom, a split can ripple upward through any number of full ancestors, and the only way the tree gets taller is the root splitting. Because height changes only at the top, every leaf stays exactly the same distance from the root, whatever order the rows arrive in. That is the property the name means: the tree is *balanced*, so every lookup costs the same number of page reads.

## Splitting an internal node

An internal node with 3 keys has 4 children, and it is full. A leaf below it splits, and the parent has to take a fifth child. Think of it in the arrays the previous lesson's `internal_insert` already builds, children in order with the largest key under each:

```text
before the leaf split:   parent  [ 6 | 12 | 18 ]   children   L1  L2  L3  L4
leaf L4 splits into L4 and a new L5, whose largest keys are 24 and 31.

the five children, in order, with their largest keys:
       child       L1   L2   L3   L4   L5
       max key      6   12   18   24   31

five children do not fit in a node that holds four: split the five into 3 and 2

   left node   (stays in the old page)    L1 L2 L3     keys 6 12      right pointer L3
   right node  (new page)                 L4 L5        key  24        right pointer L5
```

Look at what happened to the keys. The old node had four candidate keys, 6 12 18 24, one per child except the last. After the split the left node keeps 6 and 12, and the right node keeps 24. The *18* is not in either of them: the left node's last child, L3, became its right-most pointer, and a right-most pointer has no key. Its maximum, 18, is what the left node's own parent needs, because to that parent the left node is just a child whose largest key is 18. The key moved up one level.

So the split of any node, leaf or internal, ends the same way: the parent gets a new child, the right half, immediately after the left half, and the left half's key changes to its new maximum. That uniform step is `tree_add_split`, which you wrote in lesson 4, and it makes the algorithm recursive without a single recursive-looking function:

```text
leaf_split_insert  ->  tree_add_split(leaf, new leaf)
                             |
                             +-- leaf was the root?  tree_new_root                     (done)
                             |
                             +-- internal_insert(parent, leaf, new leaf)
                                      |
                                      +-- parent has room?                            (done)
                                      |
                                      +-- parent splits: tree_add_split(parent, new internal)
                                                   |
                                                   +-- and so on, one level up
```

Each level either finishes or hands one pair of nodes up. The recursion's depth is the tree's height, which is small: with a 512-byte page holding up to 62 keys, a tree of four levels holds about three million rows.

## The code

You write `internal_insert`. Lesson 4's version stopped at an assertion; this one handles the full case:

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

    if (m <= INTERNAL_MAX + 1) { /* room: rewrite the parent with its new child */
        fill(p, ch, mx, m);
        node_set_parent(pager_get_w(s->p, right), parent);
        return ST_OK;
    }

    /* no room: the first half of the children stay, the rest move to a new internal page */
    uint32_t keep = (m + 1) / 2;
    uint32_t qno = pager_alloc(s->p);
    if (qno == PAGE_NONE) return ST_FULL;
    uint8_t *q = pager_get_w(s->p, qno);
    internal_init(q, false);
    node_set_parent(q, node_parent(p));
    fill(p, ch, mx, keep);
    fill(q, ch + keep, mx + keep, m - keep);
    for (uint32_t i = 0; i < m; i++) /* every child must point at the page that now holds it */
        node_set_parent(pager_get_w(s->p, ch[i]), i < keep ? parent : qno);
    return tree_add_split(s, parent, qno);
}
```

The first half is unchanged: gather the children, with the new one after the left half, and the largest key under each. `m` is how many there are. If `m` is at most `INTERNAL_MAX + 1`, the node has room, and the same `fill` rewrites it.

Otherwise it splits. `keep = (m + 1) / 2` children stay in the old page; with five that is three. A new page `q` is allocated and made an internal node with the same parent as the old one. `fill` writes the first `keep` children into the old page and the rest into the new one, and that is both halves done, with the keys landing as in the figure.

The loop is what is easy to forget. Every child that moved into `q` still has its `parent` field pointing at the old page. Nothing in a search reads it, so the tree appears to work, but the next split of any of those children will go to the wrong parent. The loop sets each child's parent to the page that now holds it. It touches every child because it is simpler than working out which moved.

The last line is `tree_add_split(s, parent, qno)`: the page that split, and its new right half, handed to the level above. If `parent` was the root, `tree_new_root` makes a new root over them, and the tree grows by one level.

The store no longer needs to check before a leaf split, because the split can always finish; `store_insert` in `tree.c` is now simply "split and return".

## Running it

Sixty sequential rows now fit, in a tree three levels deep:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined *.c -o prog
$ (for i in $(seq 1 60); do echo "insert $i u$i 30"; done; echo .btree; echo .check; echo .exit) | ./prog tiny.db | grep -v '^ok'
internal page 8 (2 keys: 18 36)
  internal page 3 (2 keys: 6 12)
    leaf page 1 (6 rows: 1 2 3 4 5 6)
    leaf page 2 (6 rows: 7 8 9 10 11 12)
    leaf page 4 (6 rows: 13 14 15 16 17 18)
  internal page 7 (2 keys: 24 30)
    leaf page 5 (6 rows: 19 20 21 22 23 24)
    leaf page 6 (6 rows: 25 26 27 28 29 30)
    leaf page 9 (6 rows: 31 32 33 34 35 36)
  internal page 12 (2 keys: 42 48)
    leaf page 10 (6 rows: 37 38 39 40 41 42)
    leaf page 11 (6 rows: 43 44 45 46 47 48)
    leaf page 13 (12 rows: 49 50 51 52 53 54 55 56 57 58 59 60)
tree ok: 60 rows in 9 leaves, 3 levels
```

The root, page 8, has two keys and three children, each an internal node of two keys and three leaves. Notice the page numbers: page 8 is the root because it was allocated when the old root split, not because it is first. The root is wherever the header says it is. Every leaf is at depth 3, and `.check` says so.

Sequential keys are the friendly case. Shuffled keys split nodes in the middle, which is the case that breaks careless code. A multiplication modulo a prime visits every number from 1 to 600 once, in an order that looks random:

```console
$ rm tiny.db
$ awk 'BEGIN { for (i = 1; i <= 600; i++) { id = (i * 7919) % 601; print "insert " id " u" id " 30" } }' > shuffled.txt
$ head -3 shuffled.txt
insert 106 u106 30
insert 212 u212 30
insert 318 u318 30
$ (cat shuffled.txt; echo .check; echo .exit) | ./prog tiny.db | tail -1
tree ok: 600 rows in 81 leaves, 5 levels
$ printf 'select\n.exit\n' | ./prog tiny.db | wc -l
600
```

All 600 rows, in a tree of five levels, every invariant holding. Reopening the file, which makes the pager reload it from disk, finds them all, in order.

## Why a fixed fan-out

`INTERNAL_MAX` is 3 here, though a page holds 62 cells. A real node fills its whole page, and the height of a real tree is a handful of levels for millions of rows. This project keeps the fan-out tiny on purpose, so that five levels appear after 600 rows rather than after 600,000, and a bug in the split shows up in a test that runs in milliseconds. The algorithm is identical. Raise the constant to 62 and it works with the same code, only shallower.

```quiz
id: internal-split-keys
question: "A full internal node (3 keys) takes a fifth child. The five children have largest keys 6, 12, 18, 24 and 31 in order, and the node splits as 3 children and 2. Which keys are stored in the left node, which in the right, and which key identifies the left node in its parent?"
options:
  - text: "Left keeps 6 and 12, right keeps 24, and the parent's key for the left node is 18"
    correct: true
    why: "The left node's third child becomes its right-most pointer and carries no key. That child's maximum, 18, is the left node's own maximum, which is what its parent records."
  - text: "Left keeps 6, 12 and 18, right keeps 24 and 31, and the parent's key is 18"
    why: "A node with three children has two keys, not three. The last child is the right-most pointer, and the right node's children are L4 and L5, with only L4 getting a key (24)."
  - text: "Left keeps 6 and 12, right keeps 24 and 31, and the parent's key is 12"
    why: "The parent's key for a child is that child's largest key. For the left node that is 18, the maximum of its last child, not the key before it."
  - text: "Left keeps 6, right keeps 12, 18 and 24, and the parent's key is 6"
    why: "The split is by children: ceil(5 / 2) = 3 stay left. A 1 and 4 split would leave the left node with no key at all."
explain: "Split the children, not the keys. The left node's last child becomes its right-most pointer, so its key moves up as the left node's own maximum."
```

```quiz
id: internal-parent-pointers
question: "After an internal node splits, the loop in `internal_insert` sets every child's parent field. If you leave it out, what happens?"
options:
  - text: "Searches and scans still work, but the first later split of a child that moved goes to the wrong parent, and the tree is corrupted"
    correct: true
    why: "Descending from the root never reads a parent field, so reads look fine. A split climbs by the parent field, and a stale one inserts the new half into a node that no longer holds the page."
  - text: "Every search fails immediately because the children cannot be found"
    why: "Searches follow child pointers downward from the root. The parent field is only used when climbing."
  - text: "The program crashes on the next insert"
    why: "Nothing crashes at once. It is a silent inconsistency, which is why the checker verifies the field."
  - text: "Nothing: the parent field is only informational"
    why: "It is how a split finds the node to add the new half to. A wrong value is a corrupt tree."
explain: "The parent pointer is what lets a split go up. Nothing downward reads it, so a stale one hides until a split uses it, and `.check` verifies it for exactly that reason."
```

```quiz
id: internal-balance
question: "Rows arrive in a random order and the tree splits many times. Which statement about the tree's shape is true?"
options:
  - text: "All leaves are at the same depth, because the height grows only when the root splits"
    correct: true
    why: "Splits happen at a node and spread upward, and the root is the only node with no parent to take the new half, so only a root split adds a level, to every path at once."
  - text: "Leaves are at different depths, deeper where more rows were inserted"
    why: "That is a binary search tree without balancing. A B+tree adds height only at the top, so every path stays the same length."
  - text: "The tree is balanced only if rows arrive in ascending order"
    why: "Order changes how full the nodes are (ascending order leaves left leaves half empty), not whether the depths are equal."
  - text: "The depth of a leaf equals the number of rows in it"
    why: "Depth is the number of nodes from the root to the leaf and has nothing to do with how many rows the leaf holds."
explain: "A new level appears only at the root, so every root-to-leaf path grows together. `.check` verifies the equal depths on every run."
```

```task
id: write-internal
title: Split internal nodes
goal: |
  In `~/lab/project-database/db`, `internal.c` still stops at the assertion from lesson 4: the
  5th leaf split under a full parent aborts. Finish `internal_insert`: when the parent already
  holds `INTERNAL_MAX` keys, keep `(m + 1) / 2` of the gathered children in the old page and move
  the rest to a new internal page with the same parent, fill both, set the `parent` field of every
  child to the page that now holds it, and hand the pair (old page, new page) to
  `tree_add_split`. When there is room, keep the code you have.
hints:
  - "`fill(p, ch, mx, keep)` rewrites the old page with the first `keep` children, and `fill(q, ch + keep, mx + keep, m - keep)` writes the new page."
  - "`internal_init(q, false)` then `node_set_parent(q, node_parent(p))` before calling `tree_add_split(s, parent, qno)`."
  - "After the split, child `ch[i]` belongs to `parent` if `i < keep` and to `qno` otherwise. Set its parent field with `pager_get_w`."
folder: /home/learner/lab/project-database/db
setup: |
  @include shared/btree-internal.sh
  prepare_btree_internal
checks:
  - name: the project builds clean
    run: cy-build /home/learner/lab/project-database/db
    expect: ok
  - name: 60 ascending rows build a three-level tree
    run: |
      rm -f /tmp/pd-int.db
      (for i in $(seq 1 60); do echo "insert $i u$i 30"; done; echo .check) | cy-run /home/learner/lab/project-database/db /tmp/pd-int.db | tail -1 | sed 's/ in [0-9]* leaves//'
    expect: "tree ok: 60 rows, 3 levels"
  - name: 600 shuffled rows keep every invariant and come back sorted
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-int2.db
      awk 'BEGIN { for (i = 1; i <= 600; i++) { id = (i * 7919) % 601; print "insert " id " u" id " 30" } }' > /tmp/pd-int2.in
      (cat /tmp/pd-int2.in; echo .check; echo .exit) | cy-run $D /tmp/pd-int2.db | tail -1 | sed 's/ in .*//'
      printf 'select\n.check\n.exit\n' | cy-run $D /tmp/pd-int2.db > /tmp/pd-int2.out
      grep -c '^(' /tmp/pd-int2.out
      grep '^(' /tmp/pd-int2.out | tr -d '(,' | awk '{ if ($1 <= p) bad = 1; p = $1 } END { print (bad ? "unsorted" : "sorted") }'
      tail -1 /tmp/pd-int2.out | sed 's/.* \([0-9]*\) levels/\1/' | awk '{ print ($1 >= 4 ? "deep" : "shallow") }'
    expect: |
      tree ok: 600 rows
      600
      sorted
      deep
  - name: the tree is memory-clean under valgrind
    run: |
      D=/home/learner/lab/project-database/db
      rm -f /tmp/pd-int3.db
      (head -150 /tmp/pd-int2.in; echo .check; echo .exit) > /tmp/pd-int3.in
      cy-mem $D /tmp/pd-int3.db < /tmp/pd-int3.in
    expect: ok
solution: |
  @include shared/btree-internal-solve.sh
  solve_btree_internal
  cd /home/learner/lab/project-database/db && cy-build .
```

````mistakes
The loop that fixes parent pointers is the line a first draft leaves out, because nothing visibly
depends on it. Make that line set every child's parent to the old page (the bug: the moved
children keep a stale pointer) and the inserts report `ok`, `select` returns every row, and only the
checker, which climbs by the parent field the way a split does, reports it:

```console
$ sed -i 's/i < keep ? parent : qno/parent/' internal.c
$ gcc -std=c23 -Wall -Wextra -g *.c -o prog
$ rm -f broken.db
$ (for i in $(seq 1 60); do echo "insert $i u$i 30"; done; echo .check) | ./prog broken.db | tail -1
tree broken: page 5: parent pointer is wrong
```

The damage is invisible to reads and arrives later: a stale parent pointer sends a future split to
the wrong node. That is what makes tree bugs hard, and why the project asks `.check` to verify each
pointer in both directions.
````
