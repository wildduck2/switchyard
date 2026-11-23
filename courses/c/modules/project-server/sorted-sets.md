---
id: sorted-sets
title: "Sorted sets"
summary: "Build a sorted set on a skip list: members ordered by score, with O(log n) insert and delete, rank by position, and range queries that walk in order."
minutes: 28
objectives:
  - "Build a skip list ordered by (score, member) with insert, delete and rank"
  - "Back a sorted set with the skip list plus a member-to-score dict for O(1) score lookup"
  - "Implement ZADD, ZRANGE, ZRANK, ZSCORE and ZCARD against the real redis-cli"
sources:
  - title: "Redis sorted sets"
    url: https://redis.io/docs/latest/develop/data-types/sorted-sets/
  - title: "Skip Lists: A Probabilistic Alternative to Balanced Trees (Pugh, 1990)"
    url: https://15721.courses.cs.cmu.edu/spring2018/papers/08-oltpindexes1/pugh-skiplists-cacm1990.pdf
  - title: "cppreference: struct with flexible array member"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "Redis ZADD command"
    url: https://redis.io/docs/latest/commands/zadd/
    kind: reference
    note: "The update-in-place and return-count-added semantics you reproduce here."
---

This is the data structure the whole project builds toward. A *sorted set* keeps members ordered
by a floating-point *score*, and answers questions a hash cannot, such as the member at rank 3,
the members between two ranks, or the rank of a given member, all in logarithmic time. Redis
implements it on a *skip list*, and so do you. A skip list is simpler than the balanced tree it
replaces, and this lesson is where you build one by hand and unit-test it before a single command
touches it.

## A skip list is a tower of shortcuts

A sorted linked list finds a position in O(n), because you walk every node. A skip list keeps the
ordered chain at the bottom but adds express lanes above it. Each node has a random height, and a
node of height 3 appears on the bottom three levels. A search starts at the top level of a
sentinel head and moves right until the next node would overshoot, then drops a level and
repeats. High levels skip over most nodes, and low levels pin down the exact spot.
`random_level` in `skiplist.c` adds a level while `(rand() & 0x3) == 0`, a one in four chance, so
each level holds about a quarter of the nodes of the one below, and a search touches O(log n)
nodes.

```text
level 3  head ------------------------------> e
level 2  head --------> c ------------------> e
level 1  head --> a --> c --> d ------------> e
level 0  head --> a --> b --> c --> d --> e
```

A node stores its forward pointers as a flexible array sized to its height, so a tall node costs
more and a short one costs less. `server.h` declares it:

```c
typedef struct skipnode {
    char   *member;
    size_t  mlen;
    double  score;
    struct skipnode *backward;
    struct skipnode *level[];   /* forward pointers, one per level */
} skipnode;
```

Insertion is the subtle part. You walk down from the top, recording in `update[i]` the last node on
each level before the insertion point. You pick a random height, and if it is taller than the list
has ever been, the new upper levels start at the head, so you must point those extra `update[]`
slots at the head sentinel. Then you splice the new node in at every level it reaches. The middle
of `skiplist_insert` in the finished `skiplist.c`:

```c
int level = random_level();
if (level > sl->level) {
    for (int i = sl->level; i < level; i++) update[i] = sl->head;   /* new levels start at head */
    sl->level = level;
}
skipnode *n = node_new(level, score, member, mlen);
for (int i = 0; i < level; i++) {
    n->level[i] = update[i]->level[i];
    update[i]->level[i] = n;
}
```

Forget that one `for` loop, and the high `update[]` slots hold whatever was on the stack, and the
splice dereferences it, as the Mistakes box shows. Ordering is by score, with ties broken by the
member bytes, so two members with the same score still have a well-defined position, and
`skiplist_rank` counts the nodes it skips on the way down to return a 0-based rank.

The task's second check tests the structure directly, with no server in sight, through a test it
feeds to `cy-test`, which prints `ok` when it passes. It builds a five-node list and checks the
order, the rank of three members, the node at two positions, and a delete, then inserts a hundred
members so the list grows many levels and checks the node at rank 42. Testing the structure in
isolation, before wiring it to commands, is why a bug in the splice is a failed check here and not
a mysterious crash three lessons later.

## The sorted set is a skip list plus a dict

One structure is not quite enough. `ZSCORE member` and "does this member exist?" want a lookup by
member, and the skip list is ordered by score, not member. So a sorted set pairs the skip list with
a member-to-score dict. The dict answers `ZSCORE` and membership in O(1), and the skip list
answers rank and range in O(log n). `ZADD` keeps both in step. A new member is inserted into both,
and a re-scored member is deleted from the skip list at its old score and inserted again at the
new one, while the dict is updated in place. The sorted-set commands are already written, so with
your skip list in place and the server running on port 7706:

```console
$ redis-cli -p 7706 zadd leaderboard 100 alice 85 bob 95 carol
(integer) 3
$ redis-cli -p 7706 zrange leaderboard 0 -1 WITHSCORES
1) "bob"
2) "85"
3) "carol"
4) "95"
5) "alice"
6) "100"
$ redis-cli -p 7706 zrank leaderboard carol
(integer) 1
$ redis-cli -p 7706 zadd leaderboard 90 bob
(integer) 0
$ redis-cli -p 7706 zrange leaderboard 0 -1
1) "bob"
2) "carol"
3) "alice"
```

`ZRANGE` came back in score order, with `WITHSCORES` putting each score after its member as one
flat array. `ZRANK carol` is 1, counting from zero over bob, carol, alice. Re-scoring bob to 90
returned 0 because he was updated, not added, and left him still ahead of carol at 95. Two structures, kept consistent on every write, each doing what it is good at.

```quiz
id: skiplist-complexity
question: "Why does a search in a skip list touch about O(log n) nodes instead of the O(n) a sorted linked list would?"
options:
  - text: "Higher levels link only a fraction of the nodes, so a search skips over most of the list at the top and drops down only to pin the exact position."
    correct: true
    why: "Each level holds roughly a quarter of the one below, so each drop narrows the search to a small stretch of the next level, like a tree."
  - text: "The nodes are stored in a contiguous array, so the search can binary-search them."
    why: "Skip list nodes are heap-allocated and linked by pointers, not contiguous. The speed comes from the express lanes, not array indexing."
  - text: "Each node caches the rank of every other node."
    why: "Nodes store only forward pointers and a score, and rank is computed by the search, not cached."
  - text: "The list is rebalanced after every insert, like an AVL tree."
    why: "A skip list is never rebalanced. Heights are random, and the expected O(log n) comes from that randomness."
explain: "The upper levels are sparse express lanes. A search rides them to skip most nodes, then drops down to place the position exactly, touching O(log n) nodes on average, the same shape as a balanced tree without the rebalancing."
```

```quiz
id: zset-two-structures
question: "Why does a sorted set keep both a skip list and a member-to-score dict, rather than just the skip list?"
options:
  - text: "The skip list is ordered by score, so finding a member's score by name would be O(n), while the dict answers ZSCORE and membership in O(1)."
    correct: true
    why: "Each structure is fast at a different query, the skip list at rank and range and the dict at lookup by member."
  - text: "The dict stores the members and the skip list stores only the scores."
    why: "Both store the member. The dict maps member to score for fast lookup, while the skip list orders the members by score."
  - text: "The dict is a backup in case the skip list is corrupted."
    why: "They are not redundant copies. They answer different queries and are both needed on every operation."
  - text: "The skip list cannot store floating-point scores."
    why: "The skip list orders by the score. The dict exists for lookup by member name, which the skip list's ordering does not help with."
explain: "A sorted set faces two kinds of query. Queries by position, rank and range, are what the skip list does in O(log n), and queries by member, ZSCORE and exists, are what the dict does in O(1). Keeping both, consistent on every write, makes each query fast."
```

```task
id: build-skiplist
title: Build the skip list
goal: |
  In `~/lab/project-server/server`, `skiplist.c` is a stub in which every function returns nothing
  useful. Build the real skip list, ordered by `(score, member)`:

  - `skiplist_insert`, which walks down recording the `update[]` path, picks a random level,
    extends the path to the head for any new levels, and splices the node in at each level
  - `skiplist_delete`, which relinks the `update[]` path around the node and frees it
  - `skiplist_rank`, which counts the nodes skipped on the way down and returns a 0-based rank or
    -1
  - `skiplist_at`, which returns the node at a 0-based rank

  The hidden tests check order, rank, position and delete on a five-node list, then position on a
  hundred-node one, and the last check drives the sorted-set commands with `redis-cli`.
hints:
  - "Order by score, breaking ties with `memcmp` on the member bytes, then by length."
  - "When the random level exceeds the list's, point the new `update[]` slots at `sl->head`."
  - "`skiplist_at` can walk the bottom level, which is the full in-order chain."
folder: /home/learner/lab/project-server/server
setup: |
  @include shared/sorted-sets.sh
  prepare_sorted_sets
checks:
  - name: the server builds clean
    run: cy-build /home/learner/lab/project-server/server
    expect: ok
  - name: the skip list orders, ranks and deletes correctly
    run: |
      cy-test /home/learner/lab/project-server/server <<'T'
      #include <cy/assert.h>
      #include "server.h"
      #include <string.h>
      CY_TEST(order_rank_delete) {
          skiplist *sl = skiplist_new();
          skiplist_insert(sl, 50, "e", 1);
          skiplist_insert(sl, 10, "a", 1);
          skiplist_insert(sl, 30, "c", 1);
          skiplist_insert(sl, 20, "b", 1);
          skiplist_insert(sl, 40, "d", 1);
          CY_ASSERT_EQ(sl->len, (size_t)5);
          CY_ASSERT_EQ(skiplist_rank(sl, 10, "a", 1), 0L);
          CY_ASSERT_EQ(skiplist_rank(sl, 30, "c", 1), 2L);
          CY_ASSERT_EQ(skiplist_rank(sl, 50, "e", 1), 4L);
          CY_ASSERT_STR(skiplist_at(sl, 0)->member, "a");
          CY_ASSERT_STR(skiplist_at(sl, 3)->member, "d");
          CY_ASSERT(skiplist_delete(sl, 30, "c", 1));
          CY_ASSERT_EQ(skiplist_rank(sl, 40, "d", 1), 2L);
          CY_ASSERT_EQ(skiplist_rank(sl, 30, "c", 1), -1L);
          skiplist_free(sl);
      }
      CY_TEST(many_levels) {
          skiplist *sl = skiplist_new();
          for (int i = 0; i < 100; i++) {
              char m[8]; int n = snprintf(m, sizeof m, "m%03d", i);
              skiplist_insert(sl, i, m, (size_t)n);
          }
          CY_ASSERT_EQ(sl->len, (size_t)100);
          CY_ASSERT_STR(skiplist_at(sl, 42)->member, "m042");
          skiplist_free(sl);
      }
      T
    expect: ok
  - name: the sorted-set commands behave over redis-cli
    run: |
      D=/home/learner/lab/project-server/server
      cy-build "$D" >/dev/null 2>&1
      "$D/prog" 7706 >/dev/null 2>&1 &
      p=$!
      i=0; while [ $i -lt 30 ]; do redis-cli -p 7706 ping 2>/dev/null | grep -q PONG && break; i=$((i+1)); sleep 0.1; done
      redis-cli -p 7706 zadd leaderboard 100 alice 85 bob 95 carol
      redis-cli -p 7706 zrange leaderboard 0 -1
      redis-cli -p 7706 zrank leaderboard carol
      redis-cli -p 7706 zscore leaderboard alice
      redis-cli -p 7706 zadd leaderboard 90 bob
      redis-cli -p 7706 zrange leaderboard 0 -1
      redis-cli -p 7706 zcard leaderboard
      kill $p 2>/dev/null
    expect: |
      3
      bob
      carol
      alice
      1
      100
      0
      bob
      carol
      alice
      3
solution: |
  @include shared/sorted-sets.sh
  solve_sorted_sets
  cd /home/learner/lab/project-server/server && cy-build .
```

````mistakes
The insertion path is where skip lists go wrong. When a new node is taller than the list has ever
been, its upper `update[]` slots were never set, because the downward walk only touched the levels
that existed. Delete the loop on line 83 of the finished `skiplist.c`, splice through those slots,
and you dereference whatever was on the stack. The task's second check stops on it:

```console
skiplist.c:89:39: runtime error: member access within null pointer of type 'struct skipnode'
```

Line 89 is `n->level[i] = update[i]->level[i];` in the splice. Here the unset slot happened to
hold a null pointer, the same on every run, and on another build it could be any address. The fix
is the `for (int i = sl->level; i < level; i++) update[i] = sl->head;` loop. The new upper levels
begin at the head sentinel, so the splice links the node in from the top of the list. The
undefined-behaviour sanitizer naming the exact line is why you build the structure under it,
tested on its own, before any command depends on it.
````
