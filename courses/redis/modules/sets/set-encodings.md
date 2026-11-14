---
id: set-encodings
title: How sets are stored
summary: "A set of integers is an intset, a small set of strings a listpack, and a large one a hashtable. Watch each conversion, read the three settings that decide them, and measure how much an intset saves for numeric IDs."
minutes: 25
objectives:
  - Name the set encodings `intset`, `listpack` and `hashtable`
  - Watch a set convert when a non-integer is added or a limit is passed
  - Read `set-max-intset-entries`, `set-max-listpack-entries` and `set-max-listpack-value`
  - Measure the memory an intset saves
sources:
  - title: "Memory optimization"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/optimization/memory-optimization/
---

## Three encodings

```console runnable
$ redis-cli SADD ids 1 2 3 1000
(integer) 4

$ redis-cli OBJECT ENCODING ids
"intset"

$ redis-cli SADD words apple banana
(integer) 2

$ redis-cli OBJECT ENCODING words
"listpack"

$ redis-cli CONFIG GET 'set-max-*'
1) "set-max-listpack-entries"
2) "128"
3) "set-max-listpack-value"
4) "64"
5) "set-max-intset-entries"
6) "512"
```

- **`intset`**: a sorted array of integers, all of one width (16, 32 or 64 bits). Membership is a binary search, O(log N), and there is almost no overhead per member.
- **`listpack`** (7.2): a small set of strings, packed in one block.
- **`hashtable`**: the general case, O(1) membership, more memory per member.

A set stays an intset while every member is an integer and there are at most `set-max-intset-entries` (512) of them. A set of strings stays a listpack up to `set-max-listpack-entries` (128) members of at most `set-max-listpack-value` (64) bytes each.

## Conversions

```console runnable
$ redis-cli SADD ids hello
(integer) 1

$ redis-cli OBJECT ENCODING ids
"listpack"

$ redis-cli SREM ids hello
(integer) 1

$ redis-cli OBJECT ENCODING ids
"listpack"

$ for i in $(seq 1 600); do echo "SADD many $i"; done | redis-cli --pipe > /dev/null

$ redis-cli OBJECT ENCODING many
"hashtable"
```

Adding a string to an intset converted it to a listpack, and removing the string did not convert it back: conversions go one way. 600 integers passed the intset limit of 512, and that set became a hashtable directly.

## What an intset saves

```console runnable
$ for i in $(seq 1 500); do echo "SADD num $i"; done | redis-cli --pipe > /dev/null

$ for i in $(seq 1 500); do echo "SADD str id-$i"; done | redis-cli --pipe > /dev/null

$ redis-cli OBJECT ENCODING num
"intset"

$ redis-cli OBJECT ENCODING str
"hashtable"

$ redis-cli MEMORY USAGE num
(integer) 1030

$ redis-cli MEMORY USAGE str
(integer) 16066
```

Five hundred small integers in an intset take about two bytes each; five hundred short strings in a hashtable take many times that. When a set holds numeric IDs, store them as plain numbers, not `user:42`, and keep the set under 512 members per key if memory matters: several small intsets beat one large hashtable.

```mistakes
- **Storing numeric IDs with a prefix in a set.** `user:42` is a string; `42` keeps the set an intset.
- **Expecting a set to convert back.** Conversions are one-way until the key is rewritten.
- **Raising `set-max-intset-entries` very high.** Inserting into a sorted array is O(N); past a few thousand members a hashtable is faster.
```

## Practice

```quiz
id: se-intset
question: A set holds 300 integers and gets the member abc. What is its encoding then?
options:
  - intset
  - text: listpack, or hashtable if it passes the listpack limits
    correct: true
  - It refuses the member
  - quicklist
explain: An intset holds integers only; a string converts it.
```

```quiz
id: se-ids
question: How should a set of user IDs be stored to stay small?
options:
  - As user:42 strings
  - text: As plain integers, so the set can be an intset
    correct: true
  - As a JSON array
  - As one string
explain: Intsets store integers with almost no overhead.
```

```task
id: se-keep-intset
title: Keep it an intset
goal: |
  Create the set `team:7:members` holding the user IDs 101, 102, 103 and 104 so that it is stored as an `intset`.
setup: |
  redis-cli DEL team:7:members >/dev/null
hints:
  - 'Use the bare numbers, not user:101.'
checks:
  - name: the set is an intset of four members
    run: redis-cli --raw OBJECT ENCODING team:7:members; redis-cli --raw SCARD team:7:members
    expect: |
      intset
      4
solution: |
  redis-cli SADD team:7:members 101 102 103 104
```
