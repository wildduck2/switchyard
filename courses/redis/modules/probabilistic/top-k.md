---
id: top-k
title: Top-K
summary: "Keep the k most frequent items of a stream in fixed memory with Top-K: TOPK.RESERVE sizes it, TOPK.ADD and TOPK.INCRBY feed it and report items they push out, TOPK.LIST returns the current leaders with WITHCOUNT, TOPK.QUERY and TOPK.COUNT check items, and TOPK.INFO shows the settings. Compare the leaders with an exact count."
minutes: 25
objectives:
  - Explain what Top-K tracks, and how its decay lets newcomers rise
  - Create one with `TOPK.RESERVE`, with width, depth and decay
  - Feed it with `TOPK.ADD` and `TOPK.INCRBY`, and read the items they expel
  - Read the leaders with `TOPK.LIST`, and check items with `TOPK.QUERY` and `TOPK.COUNT`
  - Compare its answer with an exact count
sources:
  - title: "Top-K"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/top-k/
  - title: "TOPK.RESERVE"
    url: https://redis.io/docs/latest/commands/topk.reserve/
---

## The heavy hitters

A Count-Min Sketch estimates any item's count, but cannot say which items are the most frequent: it does not store items. **Top-K** keeps a list of the k items it believes most frequent, the "heavy hitters", plus a sketch-like grid of counters that decide when a newcomer deserves a place. It answers "top 10 searches", "most active IPs", "trending tags" for a stream of any size in fixed memory.

`TOPK.RESERVE key k [width depth decay]` creates one. The grid defaults to a width of 8 and a depth of 7, and `decay` (0.9) is how likely a counter is to shrink when a different item collides with it, which lets new heavy items push out old ones:

```console runnable
$ redis-cli TOPK.RESERVE top 5
OK

$ redis-cli TOPK.INFO top
1) k
2) (integer) 5
3) width
4) (integer) 8
5) depth
6) (integer) 7
7) decay
8) "0.9"
```

## Feeding it

`TOPK.ADD key item...` counts one occurrence of each item, and replies, per item, with the item it pushed out of the list, or nil. The lab's title words:

```console runnable
$ seq 1 2000 | sed 's/.*/HGET doc:& title/' | redis-cli --raw | tr ' ' '\n' | tr 'A-Z' 'a-z' > words.txt

$ xargs -n 500 redis-cli TOPK.ADD top < words.txt | grep -v '^$' | head -5
ferment
chicken
for
a
weeknight
```

Those are the words that held a place for a while and were pushed out.

## Reading the leaders

```console runnable
$ redis-cli TOPK.LIST top WITHCOUNT
 1) "to"
 2) (integer) 1997
 3) "how"
 4) (integer) 1995
 5) "a"
 6) (integer) 1804
 7) "in"
 8) (integer) 384
 9) "for"
10) (integer) 12

$ sort words.txt | uniq -c | sort -rn | head -5
   2000 to
   2000 how
   1804 a
    461 in
    404 for
```

The leaders are the exact top five. The counts are estimates and, unlike a Count-Min Sketch's, can be well below the truth: `for` really appears 404 times, but the decay ate into its counter while it competed with other words. The decay is random, so another run gives other counts, and items near the cut can change places. Trust Top-K for which items clearly lead, and keep exact counts elsewhere when the numbers matter.

`TOPK.QUERY` says whether items are in the list, and `TOPK.COUNT` returns their estimated counts:

```console runnable
$ redis-cli TOPK.QUERY top how pasta
1) (integer) 1
2) (integer) 0

$ redis-cli TOPK.COUNT top how pasta
1) (integer) 1995
2) (integer) 0
```

## TOPK.INCRBY

`TOPK.INCRBY key item increment [item increment ...]` adds a count at once, for pre-aggregated data. A sudden burst of a new item pushes the weakest leader out:

```console runnable
$ redis-cli TOPK.INCRBY top zebra 500
1) "for"

$ redis-cli TOPK.LIST top
1) "to"
2) "how"
3) "a"
4) "zebra"
5) "in"
```

The reply named the item it expelled, the leader with the weakest counter.

```mistakes
- **Reading TOPK.LIST counts as exact.** They are estimates that the decay can lower.
- **Making k too small for the question.** Reserve a little more than you display, so items near the cut are tracked.
- **Expecting Top-K to answer for any item.** It only knows its list; use a Count-Min Sketch for others.
```

## Practice

```quiz
id: tk-reply
question: What does TOPK.ADD return for each item?
options:
  - The new count
  - text: The item it pushed out of the list, or nil
    correct: true
  - 1 or 0
  - The item's rank
explain: That is how an application learns about churn.
```

```quiz
id: tk-trust
question: What does Top-K answer reliably?
options:
  - Exact counts of every item
  - text: Which items are the most frequent
    correct: true
  - Whether an item was ever seen
  - The number of distinct items
explain: Counts are estimates.
```

```task
id: tk-topics
title: Top topics
goal: |
  Create a Top-K `toptopics` that keeps 3 items, and add the `topic` of every article from `doc:1` to `doc:240`, one occurrence each. Then write the 3 leaders with their counts, as `TOPK.LIST ... WITHCOUNT` prints them with `--raw`, to `~/lab/topics.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL toptopics >/dev/null
hints:
  - "`seq 1 240 | sed 's/.*/HGET doc:& topic/' | redis-cli --raw | xargs redis-cli TOPK.ADD toptopics > /dev/null`"
checks:
  - name: k is 3
    run: redis-cli TOPK.INFO toptopics | sed -n 2p
    expect: "3"
  - name: three leaders with counts
    run: wc -l < /home/learner/lab/topics.txt | tr -d ' '
    expect: "6"
  - name: the file matches the list
    run: test "$(cat /home/learner/lab/topics.txt)" = "$(redis-cli --raw TOPK.LIST toptopics WITHCOUNT)" && echo match
    expect: match
solution: |
  redis-cli TOPK.RESERVE toptopics 3
  seq 1 240 | sed 's/.*/HGET doc:& topic/' | redis-cli --raw | xargs redis-cli TOPK.ADD toptopics > /dev/null
  redis-cli --raw TOPK.LIST toptopics WITHCOUNT > ~/lab/topics.txt
```
