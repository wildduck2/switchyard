---
id: counting-and-searching-bits
title: Counting and finding bits
summary: "BITCOUNT counts the set bits in a bitmap or a range of it, and BITPOS finds the first 1 or 0. Both take ranges in bytes by default and in bits with BIT since 7.0. Count daily active users, find the first free slot, and see where byte ranges surprise."
minutes: 25
objectives:
  - Count set bits with `BITCOUNT`, over the whole string or a range
  - Give ranges in bytes, the default, or in bits with `BIT`
  - Find the first set or clear bit with `BITPOS`
  - Read what `BITPOS` returns when no bit matches
sources:
  - title: "BITCOUNT"
    url: https://redis.io/docs/latest/commands/bitcount/
  - title: "BITPOS"
    url: https://redis.io/docs/latest/commands/bitpos/
---

## BITCOUNT

```console runnable
$ for u in 0 1 2 9 10 30; do redis-cli SETBIT dau $u 1 > /dev/null; done

$ redis-cli BITCOUNT dau
(integer) 6

$ redis-cli BITCOUNT dau 0 0
(integer) 3

$ redis-cli BITCOUNT dau 1 1
(integer) 2

$ redis-cli BITCOUNT dau 0 9 BIT
(integer) 4
```

`BITCOUNT` with no range counts every set bit: 6 active users. With a range, the default unit is **bytes**: `0 0` is the first byte, bits 0 to 7, which holds users 0, 1 and 2; `1 1` is the second byte, users 9 and 10. `BIT` (7.0) makes the range count bits: bits 0 to 9 hold users 0, 1, 2 and 9. Negative indexes count from the end, as with `GETRANGE`.

`BITCOUNT` is O(N) in the bytes it reads, and it is fast: it counts set bits with processor instructions made for it, so a 125 KB bitmap of a million users takes microseconds.

## BITPOS

`BITPOS key bit [start [end [BYTE|BIT]]]` returns the offset of the first bit equal to `bit`:

```console runnable
$ redis-cli BITPOS dau 1
(integer) 0

$ redis-cli BITPOS dau 0
(integer) 3

$ redis-cli BITPOS dau 1 2
(integer) 30

$ redis-cli BITPOS dau 1 11 29 BIT
(integer) -1
```

The first set bit is 0; the first clear bit is 3, the first free slot in an allocation map. Starting at byte 2 the first set bit is 30. Between bits 11 and 29 there is none, and it returns -1.

Looking for a 0 past the end has a special rule: with no end given, the string is treated as followed by zero bits, so `BITPOS key 0` on a bitmap of all ones returns the first offset past it; with an end given, it returns -1. That makes `BITPOS bitmap 0` a one-call "next free ID" for an allocation bitmap.

```mistakes
- **Reading `BITCOUNT key 0 9` as bits 0 to 9.** It is bytes 0 to 9 unless you add `BIT`.
- **Treating `BITPOS`'s -1 as offset -1.** It means no matching bit in the range.
- **Expecting `BITPOS key 0` on all ones to return -1.** Without an end it returns the first offset past the string.
```

## Practice

```quiz
id: bc-units
question: What range does BITCOUNT k 0 1 count?
options:
  - Bits 0 and 1
  - text: Bytes 0 and 1, so bits 0 to 15
    correct: true
  - The first bit only
  - The whole string
explain: Ranges are bytes unless BIT is given.
```

```quiz
id: bc-free
question: An allocation bitmap has bits 0 to 4 set. What does BITPOS map 0 return?
options:
  - '0'
  - text: '5'
    correct: true
  - '-1'
  - '4'
explain: The first clear bit is the first free slot.
```

```task
id: bc-count
title: Count the active
goal: |
  `logins:week` is a bitmap with one bit per user ID. Write the number of users who logged in this week to `~/lab/count.txt`, and the lowest user ID that did not to `~/lab/free.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL logins:week >/dev/null
  for u in 0 1 2 3 4 5 7 12 40; do redis-cli SETBIT logins:week $u 1 >/dev/null; done
hints:
  - '`BITCOUNT logins:week` and `BITPOS logins:week 0`.'
checks:
  - name: count.txt says 9 and free.txt says 6
    run: cat /home/learner/lab/count.txt /home/learner/lab/free.txt
    expect: |
      9
      6
solution: |
  redis-cli --raw BITCOUNT logins:week > ~/lab/count.txt
  redis-cli --raw BITPOS logins:week 0 > ~/lab/free.txt
```
