---
id: ranges-and-positions
title: Ranges and positions
summary: "Reach into a list: read a range with LRANGE, one element with LINDEX, find an element's index with LPOS and its RANK, COUNT and MAXLEN, change one with LSET, insert before or after with LINSERT, remove by value with LREM, and cut the list with LTRIM. Know which of these are O(N)."
minutes: 35
objectives:
  - Read ranges with `LRANGE` and elements with `LINDEX`, with negative indexes
  - Find positions with `LPOS`, using `RANK`, `COUNT` and `MAXLEN`
  - Change elements with `LSET` and insert with `LINSERT`
  - Remove elements by value with `LREM`, from either end or all
  - Keep a slice with `LTRIM`, and say which commands cost O(N)
sources:
  - title: "Redis lists"
    url: https://redis.io/docs/latest/develop/data-types/lists/
  - title: "LPOS"
    url: https://redis.io/docs/latest/commands/lpos/
  - title: "LREM"
    url: https://redis.io/docs/latest/commands/lrem/
---

## LRANGE and LINDEX

```console runnable
$ redis-cli RPUSH l a b c d e f
(integer) 6

$ redis-cli LRANGE l 0 2
1) "a"
2) "b"
3) "c"

$ redis-cli LRANGE l -2 -1
1) "e"
2) "f"

$ redis-cli LRANGE l 4 100
1) "e"
2) "f"

$ redis-cli LINDEX l 0
"a"

$ redis-cli LINDEX l -1
"f"

$ redis-cli LINDEX l 99
(nil)
```

Indexes start at 0 at the head, and -1 is the tail. `LRANGE start stop` includes both ends and cuts a range past the end. `LINDEX` returns one element or nil. `LRANGE l 0 -1` reads the whole list, which on a long list sends the whole list over the network: read pages instead.

The cost depends on where you reach: `LINDEX` and `LRANGE` are O(N) in the distance from the nearer end, so the ends are cheap and the middle of a million-element list is not.

## LPOS

`LPOS key element` (6.0.6) returns the index of the first match, or nil:

```console runnable
$ redis-cli RPUSH p x y x z x
(integer) 5

$ redis-cli LPOS p x
(integer) 0

$ redis-cli LPOS p x RANK 2
(integer) 2

$ redis-cli LPOS p x RANK -1
(integer) 4

$ redis-cli LPOS p x COUNT 0
1) (integer) 0
2) (integer) 2
3) (integer) 4

$ redis-cli LPOS p x COUNT 2 MAXLEN 3
1) (integer) 0
2) (integer) 2
```

- **`RANK n`** returns the nth match, and a negative rank counts from the tail: `RANK -1` is the last `x`.
- **`COUNT n`** returns up to n matches as a list, and `COUNT 0` all of them.
- **`MAXLEN n`** looks at no more than n elements, which bounds the cost on a long list: here only the first three, so only two matches.

## LSET and LINSERT

```console runnable
$ redis-cli LSET l 1 B
OK

$ redis-cli LINSERT l BEFORE d c2
(integer) 7

$ redis-cli LINSERT l AFTER nosuch zz
(integer) -1

$ redis-cli LRANGE l 0 -1
1) "a"
2) "B"
3) "c"
4) "c2"
5) "d"
6) "e"
7) "f"

$ redis-cli LSET l 99 oops
(error) ERR index out of range
```

`LSET` replaces the element at an index, and fails with `index out of range` past the end. `LINSERT` inserts before or after the **first** element equal to a pivot, returns the new length, or -1 if the pivot is not found. Both are O(N) in the distance they walk.

## LREM

`LREM key count element` removes elements equal to `element`:

- `count > 0`: up to `count` of them, from the head.
- `count < 0`: up to `-count`, from the tail.
- `count = 0`: all of them.

```console runnable
$ redis-cli RPUSH r a x b x c x
(integer) 6

$ redis-cli LREM r 1 x
(integer) 1

$ redis-cli LREM r -1 x
(integer) 1

$ redis-cli LRANGE r 0 -1
1) "a"
2) "b"
3) "x"
4) "c"

$ redis-cli LREM r 0 x
(integer) 1
```

`LREM` returns how many it removed, and always walks the list, O(N).

## LTRIM

`LTRIM key start stop` keeps only the elements in the range and deletes the rest:

```console runnable
$ redis-cli RPUSH t 1 2 3 4 5 6 7 8 9 10
(integer) 10

$ redis-cli LTRIM t 0 2
OK

$ redis-cli LRANGE t 0 -1
1) "1"
2) "2"
3) "3"

$ redis-cli LTRIM t 5 10
OK

$ redis-cli EXISTS t
(integer) 0
```

A range that keeps nothing deletes the key. `LTRIM` is O(N) in the number of elements removed, so trimming one element after each push, as a capped list does, costs O(1) each time.

```mistakes
- **Reading `LRANGE l 0 -1` on a long list.** It returns everything. Page through it.
- **Using lists for lookups by position in the middle.** `LINDEX`, `LSET` and `LINSERT` walk the list. Use a hash, a sorted set or an array.
- **Expecting `LINSERT` to insert at every matching pivot.** It uses the first one only.
- **Mixing up `LREM`'s sign.** Positive removes from the head, negative from the tail, 0 removes all.
- **Leaving `LPOS` unbounded on huge lists.** Add `MAXLEN` to cap the work.
```

## Practice

```quiz
id: lrp-lpos-rank
question: p is x y x z x. What does LPOS p x RANK -1 return?
options:
  - '0'
  - '2'
  - text: '4'
    correct: true
  - nil
explain: A negative rank searches from the tail; the last x is at index 4.
```

```quiz
id: lrp-lrem
question: r is a x b x c x. What does LREM r -2 x leave?
options:
  - b c
  - text: a x b c
    correct: true
  - a b c x
  - a x b x c
explain: 'A negative count removes from the tail: the last two x.'
```

```task
id: lrp-fix-typo
title: Fix a list in place
goal: |
  `menu` holds `soup`, `salad`, `stake`, `cake`. Change `stake` to `steak` in place, insert `bread` before `soup`, and remove `cake`. The result must be `bread soup salad steak`.
setup: |
  redis-cli DEL menu >/dev/null
  redis-cli RPUSH menu soup salad stake cake >/dev/null
hints:
  - '`LSET menu 2 steak`, `LINSERT menu BEFORE soup bread`, `LREM menu 1 cake`.'
  - 'Indexes shift after an insert: fix the typo first.'
checks:
  - name: menu is bread soup salad steak
    run: redis-cli --raw LRANGE menu 0 -1
    expect: |
      bread
      soup
      salad
      steak
solution: |
  redis-cli LSET menu 2 steak
  redis-cli LINSERT menu BEFORE soup bread
  redis-cli LREM menu 1 cake
```

```task
id: lrp-positions
title: Where is it?
goal: |
  `events` is a list of event names. Write every index where `error` appears to `~/lab/errors.txt`, one per line, in order.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL events >/dev/null
  redis-cli RPUSH events ok error ok ok error warn error >/dev/null
hints:
  - '`LPOS events error COUNT 0` returns every match.'
checks:
  - name: errors.txt has 1, 4 and 6
    run: cat /home/learner/lab/errors.txt
    expect: |
      1
      4
      6
solution: |
  redis-cli --raw LPOS events error COUNT 0 > ~/lab/errors.txt
```
