---
id: sorted-set-encodings
title: How sorted sets are stored
summary: "A small sorted set is a listpack of member-score pairs; a large one is a skiplist for order plus a hash table for lookups by member. See why that pairing gives O(log N) ranges and O(1) ZSCORE, watch the conversion at the zset-max-listpack limits, and measure the cost."
minutes: 25
objectives:
  - Name the two sorted-set encodings and when each is used
  - Explain how a skiplist and a hash table together give O(log N) ranges and O(1) scores
  - Watch the conversion at `zset-max-listpack-entries` and `zset-max-listpack-value`
  - Measure what the conversion costs in memory
sources:
  - title: "Redis sorted sets: implementation"
    url: https://redis.io/docs/latest/develop/data-types/sorted-sets/
  - title: "Memory optimization"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/memory-optimization/
---

## listpack and skiplist

```console runnable
$ redis-cli ZADD small 1 a 2 b
(integer) 2

$ redis-cli OBJECT ENCODING small
"listpack"

$ redis-cli OBJECT ENCODING leaderboard:global
"skiplist"

$ redis-cli CONFIG GET 'zset-max-listpack-*'
1) "zset-max-listpack-value"
2) "64"
3) "zset-max-listpack-entries"
4) "128"
```

- **`listpack`**: members and scores packed in order in one block. Up to 128 members of at most 64 bytes each, every operation walks it, which at that size is fast.
- **`skiplist`**: two structures kept in step. A **skiplist** holds the members in score order: a linked list with extra "express lanes" at random heights, so finding a position takes O(log N) steps, and each node records how many it skips, which is how a rank is computed. A **hash table** maps each member to its score, so `ZSCORE` and the "is it there?" check in `ZADD` are O(1).

That pairing is why sorted sets do everything well: lookups by member through the hash, ranges and ranks through the skiplist, at the cost of holding each member in both.

## Watching the conversion

```console runnable
$ for i in $(seq 1 128); do echo "ZADD z128 $i m$i"; done | redis-cli --pipe > /dev/null

$ redis-cli OBJECT ENCODING z128
"listpack"

$ redis-cli MEMORY USAGE z128
(integer) 947

$ redis-cli ZADD z128 129 m129
(integer) 1

$ redis-cli OBJECT ENCODING z128
"skiplist"

$ redis-cli MEMORY USAGE z128
(integer) 10735

$ redis-cli ZREM z128 m129 m128
(integer) 2

$ redis-cli OBJECT ENCODING z128
"skiplist"
```

The 129th member made it a skiplist and several times bigger, and removing members did not convert it back. A member longer than 64 bytes converts it too. The old `zset-max-ziplist-*` names, from before listpacks replaced ziplists in 7.0, still work as aliases.

```mistakes
- **Expecting a sorted set to shrink back to a listpack.** The conversion is one-way.
- **Storing long members, such as whole JSON objects, in a big sorted set.** Each is held twice; store an ID and keep the object elsewhere.
- **Thinking ZSCORE walks the skiplist.** The hash table answers it in O(1).
```

## Practice

```quiz
id: zenc-two
question: Why does a large sorted set use both a skiplist and a hash table?
options:
  - For replication
  - text: The skiplist gives ordered ranges and ranks in O(log N); the hash table gives scores by member in O(1)
    correct: true
  - The hash table is a backup
  - To compress members
explain: Each member is held in both.
```

```quiz
id: zenc-limit
question: A sorted set has 128 short members and gets one more. What happens?
options:
  - Nothing
  - text: It converts from listpack to skiplist
    correct: true
  - It is refused
  - It becomes a hashtable
explain: zset-max-listpack-entries is 128 by default.
```

```task
id: zenc-task
title: Find the limit
goal: |
  Create `zt` with members `k1` to `k128`, each scored by its number, so that it is still a `listpack`, then add one more member `k129` and check that it became a `skiplist`.
setup: |
  redis-cli DEL zt >/dev/null
hints:
  - "`for i in $(seq 1 128); do echo \"ZADD zt $i k$i\"; done | redis-cli --pipe`"
checks:
  - name: zt has 129 members and is a skiplist
    run: redis-cli --raw ZCARD zt; redis-cli --raw OBJECT ENCODING zt
    expect: |
      129
      skiplist
solution: |
  for i in $(seq 1 128); do echo "ZADD zt $i k$i"; done | redis-cli --pipe
  redis-cli OBJECT ENCODING zt
  redis-cli ZADD zt 129 k129
  redis-cli OBJECT ENCODING zt
```
