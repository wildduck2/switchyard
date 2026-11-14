---
id: the-array-type
title: The Array type
summary: "Redis 8.8 added a new core type, the array: values at integer indexes, sparse, with O(1) access by index, an insertion cursor, and a ring-buffer mode. See what it is for, how it differs from a list and a hash, and that it is still a preview whose details may change."
minutes: 25
objectives:
  - Say what an array is, and that it arrived in 8.8 as a preview
  - Store and read values by index with `ARSET` and `ARGET`
  - Tell an array's length from its count, and say what sparse means
  - Choose between an array, a list and a hash for indexed data
sources:
  - title: "Redis arrays"
    url: https://redis.io/docs/latest/develop/data-types/arrays/
  - title: "What's new in Redis 8.8"
    url: https://redis.io/docs/latest/develop/whats-new/8-8/
---

## Values at indexes

An **array** holds string values at integer indexes, starting at 0. It is the type for data addressed by position: slot 0 to slot N, sample number k, the kth reading of a sensor. Redis 8.8 added it, and the docs' [arrays page](https://redis.io/docs/latest/develop/data-types/arrays/) marks it as **in preview, subject to change**: the commands here are what 8.10.3 does, and a later release may adjust them.

```console runnable
$ redis-cli ARSET seats 0 ana ben carl
(integer) 3

$ redis-cli ARGET seats 1
"ben"

$ redis-cli TYPE seats
array

$ redis-cli ARGET seats 7
(nil)
```

`ARSET key index value [value ...]` writes values at consecutive indexes starting at `index` and returns how many it set. `ARGET` reads one in O(1) and returns nil for an empty index. `TYPE` says `array`.

## Sparse: length and count

Indexes do not have to be contiguous. Writing at index 10 does not fill 3 to 9:

```console runnable
$ redis-cli ARSET seats 10 zoe
(integer) 1

$ redis-cli ARLEN seats
(integer) 11

$ redis-cli ARCOUNT seats
(integer) 4
```

`ARLEN` is the highest index plus one, 11; `ARCOUNT` is the number of indexes that hold a value, 4. The empty indexes cost nothing: an array is stored in slices, and a slice with few values uses a sparse layout, which the last lesson of this module measures.

## Array, list or hash?

- **A list** is fast only at its ends. `LINDEX 500000` walks half a million elements; `ARGET 500000` is one lookup.
- **A hash** keyed by `"500000"` gives O(1) access too, but it stores each index as a string field, has no order, and cannot answer ranges, counts or "the last N".
- **An array** gives O(1) access by index, ranges in order, sparse storage, and an insertion cursor and ring buffer for logs, which the next lessons cover.

Use a list for queues, a hash for named fields, and an array when the natural key is a position.

```mistakes
- **Treating arrays as stable.** They are a preview in 8.8 and 8.10; check the release notes before relying on details.
- **Reading ARLEN as the number of values.** It is the highest index plus one; ARCOUNT counts the values.
- **Using a list for random access by position.** Its middle is O(N); an array's is O(1).
```

## Practice

```quiz
id: arr-len-count
question: An array has values at indexes 0, 1 and 99. What are ARLEN and ARCOUNT?
options:
  - 3 and 3
  - text: 100 and 3
    correct: true
  - 99 and 3
  - 100 and 100
explain: ARLEN is the highest index plus one; ARCOUNT counts the values.
```

```quiz
id: arr-preview
question: What is the status of the Array type in Redis 8.10?
options:
  - Deprecated
  - Stable since 7.0
  - text: A preview added in 8.8, which may change
    correct: true
  - A module you must load
explain: The docs mark it as in preview.
```

```task
id: arr-slots
title: Fill some slots
goal: |
  Store `red`, `green` and `blue` at indexes 0, 1 and 2 of the array `palette` in one command, and `white` at index 9. Write its `ARLEN` and `ARCOUNT` to `~/lab/palette.txt`, on two lines.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL palette >/dev/null
hints:
  - '`ARSET palette 0 red green blue`, then `ARSET palette 9 white`.'
checks:
  - name: index 1 is green and 9 is white
    run: redis-cli --raw ARMGET palette 1 9
    expect: |
      green
      white
  - name: palette.txt says 10 then 4
    run: cat /home/learner/lab/palette.txt
    expect: |
      10
      4
solution: |
  redis-cli ARSET palette 0 red green blue
  redis-cli ARSET palette 9 white
  redis-cli --raw ARLEN palette > ~/lab/palette.txt
  redis-cli --raw ARCOUNT palette >> ~/lab/palette.txt
```
