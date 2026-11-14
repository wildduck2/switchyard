---
id: bits
title: Bits in a string
summary: "A bitmap is a string read and written one bit at a time: SETBIT and GETBIT address any bit by offset, the string grows to fit, and one bit per user makes a daily-active-users map of a million users in 125 KB. Learn the bit order inside each byte, and what a large offset costs."
minutes: 25
objectives:
  - Set and read single bits with `SETBIT` and `GETBIT`
  - 'Explain bit order: offset 0 is the most significant bit of the first byte'
  - Say how a bitmap grows, and what setting a very high offset costs
  - Size a bitmap with one bit per ID, and say when IDs make it sparse
sources:
  - title: "Redis bitmaps"
    url: https://redis.io/docs/latest/develop/data-types/strings/bitmaps/
  - title: "SETBIT"
    url: https://redis.io/docs/latest/commands/setbit/
---

## A string, bit by bit

Redis has no bitmap type: a bitmap is a string, and the bit commands treat its bytes as a sequence of bits. `SETBIT key offset 0|1` sets one bit and returns its old value; `GETBIT` reads one:

```console runnable
$ redis-cli SETBIT flags 7 1
(integer) 0

$ redis-cli SETBIT flags 7 1
(integer) 1

$ redis-cli GETBIT flags 7
(integer) 1

$ redis-cli GETBIT flags 100
(integer) 0

$ redis-cli STRLEN flags
(integer) 1

$ redis-cli GET flags
"\x01"
```

Bit 7 was 0, then 1. Reading past the end returns 0. The string is one byte long, and that byte is `\x01`: bit offset 0 is the **most significant** bit of byte 0, so offset 7 is its least significant bit, value 1.

## The string grows

Setting a bit beyond the end grows the string to reach it, filling with zero bits:

```console runnable
$ redis-cli SETBIT flags 1000 1
(integer) 0

$ redis-cli STRLEN flags
(integer) 126
```

Offset 1000 is in byte 125, so the string is now 126 bytes. The largest offset is 2^32 - 1, a 512 MB string, and setting a bit near it allocates the whole string at once, which blocks the server while it does. Grow big bitmaps gradually, or set the highest bit first when the server is quiet.

## One bit per user

The docs' [bitmaps page](https://redis.io/docs/latest/develop/data-types/strings/bitmaps/) gives the canonical use: one bitmap per day, one bit per user ID, set when the user is active:

```console runnable
$ for u in 3 17 42 999999; do redis-cli SETBIT active:2026-11-13 $u 1 > /dev/null; done

$ redis-cli GETBIT active:2026-11-13 42
(integer) 1

$ redis-cli STRLEN active:2026-11-13
(integer) 125000
```

A million users fit in 125,000 bytes, whether 4 of them are active or all of them. That is the trade: bitmaps are tiny when IDs are dense integers starting near 0, and wasteful when IDs are huge or sparse. Map external IDs to a dense sequence first, or use a set or a HyperLogLog. The next lessons count and combine these maps.

```mistakes
- **Expecting offset 0 to be the lowest bit.** It is the highest bit of the first byte.
- **Using UUIDs or large IDs as offsets.** The string grows to the largest offset; map IDs to small integers.
- **Setting a bit near 2^32 casually.** It allocates 512 MB at once.
- **Looking for a bitmap type in TYPE.** A bitmap is a string.
```

## Practice

```quiz
id: bits-order
question: An empty key gets SETBIT k 0 1. What byte does it hold?
options:
  - '\x01'
  - text: '\x80'
    correct: true
  - '\x00'
  - '\xff'
explain: Offset 0 is the most significant bit of the first byte.
```

```quiz
id: bits-size
question: How many bytes does a bitmap with only bit 80000 set use?
options:
  - '1'
  - text: '10,001'
    correct: true
  - '80,000'
  - '8'
explain: It grows to reach byte 10000, so 10,001 bytes.
```

```task
id: bits-active
title: Who was active?
goal: |
  Mark users 5, 10 and 15 as active in the bitmap `active:today`, then write whether user 10 and user 11 were active, as `1` and `0` on two lines, to `~/lab/active.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL active:today >/dev/null
hints:
  - '`SETBIT active:today 10 1` for each user, then `GETBIT`.'
checks:
  - name: bits 5, 10 and 15 are set
    run: for b in 5 10 15; do redis-cli --raw GETBIT active:today $b; done
    expect: |
      1
      1
      1
  - name: active.txt says 1 then 0
    run: cat /home/learner/lab/active.txt
    expect: |
      1
      0
solution: |
  for u in 5 10 15; do redis-cli SETBIT active:today $u 1; done
  redis-cli --raw GETBIT active:today 10 > ~/lab/active.txt
  redis-cli --raw GETBIT active:today 11 >> ~/lab/active.txt
```
