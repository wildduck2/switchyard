---
id: bitfields
title: Bitfields
summary: "BITFIELD treats a string as an array of integers of any width from 1 to 64 bits, signed or unsigned: GET, SET and INCRBY them by bit offset or by index with #, and choose what happens on overflow with WRAP, SAT or FAIL. BITFIELD_RO runs the reads on replicas. Pack thousands of small counters into a few bytes."
minutes: 35
objectives:
  - Read and write integers of any width with `BITFIELD GET` and `SET`, signed `i` and unsigned `u`
  - Address fields by bit offset or by index with `#`
  - Increment fields with `INCRBY`, and choose `OVERFLOW WRAP`, `SAT` or `FAIL`
  - Run several operations in one atomic call, and reads on replicas with `BITFIELD_RO`
  - Size a packed array of counters
sources:
  - title: "Redis bitfields"
    url: https://redis.io/docs/latest/develop/data-types/strings/bitfields/
  - title: "BITFIELD"
    url: https://redis.io/docs/latest/commands/bitfield/
  - title: "BITFIELD_RO"
    url: https://redis.io/docs/latest/commands/bitfield_ro/
---

## Integers of any width

`BITFIELD key` followed by operations reads and writes integers packed into a string. Each operation names a **type**, `u` for unsigned or `i` for signed and a width (`u8`, `i5`, `u63`, `i64`), and an **offset** in bits:

```console runnable
$ redis-cli BITFIELD player SET u8 0 200 SET u8 8 15
1) (integer) 0
2) (integer) 0

$ redis-cli BITFIELD player GET u8 0 GET u8 8
1) (integer) 200
2) (integer) 15

$ redis-cli BITFIELD player GET u4 0 GET i8 0
1) (integer) 12
2) (integer) -56

$ redis-cli STRLEN player
(integer) 2
```

`SET` returns each field's old value. Two 8-bit fields fill two bytes. The same bits read differently by type: the first byte, 200, is `1100` (12) in its first four bits, and -56 as a signed byte. Unsigned fields go up to 63 bits and signed ones to 64.

## By index

Prefixing the offset with `#` multiplies it by the type's width, so `#3` with `u8` is bit 24, the fourth 8-bit field. That turns a string into an array:

```console runnable
$ redis-cli BITFIELD scores SET u16 '#0' 1000 SET u16 '#1' 2000 SET u16 '#2' 65535
1) (integer) 0
2) (integer) 0
3) (integer) 0

$ redis-cli BITFIELD scores GET u16 '#2' GET u16 '#1'
1) (integer) 65535
2) (integer) 2000
```

The `#` needs quotes in the shell, which would otherwise read the rest of the word as a comment.

## INCRBY and overflow

`INCRBY type offset n` adds to a field and returns the new value. What happens when the result does not fit is set by `OVERFLOW` before it, and applies to the operations after it in the same call:

```console runnable
$ redis-cli BITFIELD scores INCRBY u16 '#2' 10
1) (integer) 9

$ redis-cli BITFIELD scores SET u16 '#2' 65535 OVERFLOW SAT INCRBY u16 '#2' 10
1) (integer) 9
2) (integer) 65535

$ redis-cli BITFIELD scores OVERFLOW FAIL INCRBY u16 '#2' 10
1) (nil)

$ redis-cli BITFIELD scores GET u16 '#2'
1) (integer) 65535
```

- **`WRAP`** (default): modular arithmetic. 65535 + 10 in 16 unsigned bits is 9.
- **`SAT`**: clamp at the type's maximum or minimum. The counter stops at 65535.
- **`FAIL`**: refuse the change and return nil for that operation; the field keeps its value.

## Many operations, one command

All the operations in one `BITFIELD` run atomically, in order, and the reply has one entry per operation. A packed array of counters, say one 4-bit "warnings" counter per user, can be read and bumped in one round trip:

```console runnable
$ redis-cli BITFIELD warn OVERFLOW SAT INCRBY u4 '#7' 1 INCRBY u4 '#7' 1 GET u4 '#7' GET u4 '#8'
1) (integer) 1
2) (integer) 2
3) (integer) 2
4) (integer) 0

$ redis-cli STRLEN warn
(integer) 4
```

Ten thousand 4-bit counters take 5,000 bytes; as ten thousand string keys they would take hundreds of kilobytes.

## BITFIELD_RO

Because `BITFIELD` can write, it is a write command, and a read-only replica refuses even a `GET`. `BITFIELD_RO key GET ...` (6.0) accepts only `GET`, so it runs on replicas:

```console runnable
$ redis-cli BITFIELD_RO scores GET u16 '#0' GET u16 '#1'
1) (integer) 1000
2) (integer) 2000

$ redis-cli BITFIELD_RO scores SET u16 '#0' 1
(error) ERR BITFIELD_RO only supports the GET subcommand
```

```mistakes
- **Forgetting that `#` is a shell comment.** Quote `'#0'`.
- **Expecting overflow to fail by default.** It wraps; choose `SAT` or `FAIL`.
- **Putting `OVERFLOW` after the operation.** It applies to the operations that follow it.
- **Reading BITFIELD from a replica with `BITFIELD`.** Use `BITFIELD_RO`.
- **Asking for `u64`.** Unsigned fields go to 63 bits; `i64` is the widest.
```

## Practice

```quiz
id: bf-overflow
question: A u8 field holds 250. What does INCRBY u8 0 10 return with the default overflow?
options:
  - '260'
  - '255'
  - text: '4'
    correct: true
  - nil
explain: WRAP is the default; 260 modulo 256 is 4.
```

```quiz
id: bf-index
question: With u8, which bit offset does '#3' mean?
options:
  - '3'
  - text: '24'
    correct: true
  - '8'
  - '32'
explain: '# multiplies the index by the width.'
```

```task
id: bf-counters
title: Packed counters
goal: |
  `strikes` holds one 4-bit unsigned counter per player, by index. Add 3 strikes to player 2 and 20 strikes to player 5, capping every counter at its maximum, in one command.
setup: |
  redis-cli DEL strikes >/dev/null
hints:
  - "`BITFIELD strikes OVERFLOW SAT INCRBY u4 '#2' 3 INCRBY u4 '#5' 20`"
checks:
  - name: player 2 has 3 and player 5 has 15
    run: redis-cli --raw BITFIELD_RO strikes GET u4 '#2' GET u4 '#5'
    expect: |
      3
      15
solution: |
  redis-cli BITFIELD strikes OVERFLOW SAT INCRBY u4 '#2' 3 INCRBY u4 '#5' 20
```
