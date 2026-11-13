---
id: ranges-and-lcs
title: Ranges, APPEND and LCS
summary: "Work on part of a string: APPEND to the end, GETRANGE and its old name SUBSTR to read a slice with negative offsets, SETRANGE to overwrite in place and pad with zero bytes, and LCS to find the longest common subsequence of two strings, with its length and the matching positions."
minutes: 30
objectives:
  - Grow a string with `APPEND`, and say when that is a good pattern
  - Read a slice with `GETRANGE` and `SUBSTR`, with negative offsets
  - Overwrite part of a string with `SETRANGE`, and say what happens past the end
  - Find the longest common subsequence of two strings with `LCS`, its `LEN`, and its positions with `IDX`
  - Filter matches with `MINMATCHLEN` and read their lengths with `WITHMATCHLEN`
sources:
  - title: "Redis strings"
    url: https://redis.io/docs/latest/develop/data-types/strings/
  - title: "GETRANGE"
    url: https://redis.io/docs/latest/commands/getrange/
  - title: "SETRANGE"
    url: https://redis.io/docs/latest/commands/setrange/
  - title: "LCS"
    url: https://redis.io/docs/latest/commands/lcs/
---

## APPEND

`APPEND key value` adds bytes to the end and returns the new length. A missing key is created:

```console runnable
$ redis-cli APPEND log "start;"
(integer) 6

$ redis-cli APPEND log "step1;"
(integer) 12

$ redis-cli APPEND log "done;"
(integer) 17

$ redis-cli GET log
"start;step1;done;"
```

`APPEND` is amortised O(1): Redis allocates extra room as a string grows, so appending a little at a time does not copy the whole string each time. It suits a compact log of fixed-size records, read back by position with `GETRANGE`. For anything you will search or trim, a list or a stream is a better fit.

## GETRANGE and SUBSTR

`GETRANGE key start end` returns the bytes from `start` to `end`, both inclusive, counting from 0. Negative offsets count from the end, -1 being the last byte:

```console runnable
$ redis-cli SET s "Hello, Redis"
OK

$ redis-cli GETRANGE s 0 4
"Hello"

$ redis-cli GETRANGE s -5 -1
"Redis"

$ redis-cli GETRANGE s 7 1000
"Redis"

$ redis-cli GETRANGE s 20 30
""

$ redis-cli SUBSTR s 0 4
"Hello"
```

A range past the end is cut to the string, and one entirely past it returns an empty string. `SUBSTR` is the command's old name, kept for compatibility and deprecated since 2.0.

## SETRANGE

`SETRANGE key offset value` overwrites bytes starting at `offset`, and returns the new length:

```console runnable
$ redis-cli SETRANGE s 7 "World"
(integer) 12

$ redis-cli GET s
"Hello, World"

$ redis-cli SETRANGE pad 5 "x"
(integer) 6

$ redis-cli GET pad
"\x00\x00\x00\x00\x00x"
```

Writing past the end grows the string and fills the gap with zero bytes: `pad` did not exist, so it became five `\x00` bytes and then `x`. The largest offset is 512 MB minus one, and writing near it allocates the whole string at once, which can stall the server. `SETRANGE` and `GETRANGE` together make a string a fixed-layout record: field 1 at bytes 0 to 7, field 2 at bytes 8 to 15, and so on.

## LCS

`LCS key1 key2` (7.0) finds the **longest common subsequence** of two strings: the longest sequence of bytes that appears in both in the same order, not necessarily next to each other. It is the core of a diff:

```console runnable
$ redis-cli MSET a ohmytext b mynewtext
OK

$ redis-cli LCS a b
"mytext"

$ redis-cli LCS a b LEN
(integer) 6

$ redis-cli LCS a b IDX
1) "matches"
2) 1) 1) 1) (integer) 4
         2) (integer) 7
      2) 1) (integer) 5
         2) (integer) 8
   2) 1) 1) (integer) 2
         2) (integer) 3
      2) 1) (integer) 0
         2) (integer) 1
3) "len"
4) (integer) 6
```

The subsequence is `mytext`, length 6. `IDX` returns where the matching runs are in each string, as `[start, end]` ranges, the first for `key1` and the second for `key2`, longest run first: `text` is at 4 to 7 in `a` and 5 to 8 in `b`, and `my` is at 2 to 3 and 0 to 1.

```console runnable
$ redis-cli LCS a b IDX MINMATCHLEN 4 WITHMATCHLEN
1) "matches"
2) 1) 1) 1) (integer) 4
         2) (integer) 7
      2) 1) (integer) 5
         2) (integer) 8
      3) (integer) 4
3) "len"
4) (integer) 6
```

`MINMATCHLEN 4` drops runs shorter than 4 bytes, and `WITHMATCHLEN` adds each run's length. `LCS` is O(N*M) in the two lengths, so it is for short strings: two 10 KB strings mean a hundred million steps on the server's one thread.

```mistakes
- **Treating `GETRANGE`'s end as exclusive.** Both ends are inclusive: `0 4` is five bytes.
- **Expecting `SETRANGE` past the end to fail.** It pads with zero bytes and grows the string.
- **Using a huge `SETRANGE` offset casually.** The whole string is allocated at once.
- **Confusing LCS with the longest common substring.** The subsequence need not be contiguous; `IDX` shows its runs.
- **Running LCS on long values.** It is O(N*M) and blocks the server.
```

## Practice

```quiz
id: rng-getrange
question: s is Hello, Redis. What does GETRANGE s -5 -1 return?
options:
  - text: Redis
    correct: true
  - Hello
  - ', Red'
  - An empty string
explain: '-1 is the last byte and -5 the fifth from the end; both ends are inclusive.'
```

```quiz
id: rng-setrange-pad
question: pad does not exist. What does SETRANGE pad 3 x leave in it?
options:
  - x
  - '   x, with spaces'
  - text: Three zero bytes, then x
    correct: true
  - An error
explain: The gap before the offset is filled with zero bytes.
```

```task
id: rng-fixed-record
title: A fixed-layout record
goal: |
  `rec:1` is a 16-byte record: bytes 0 to 7 are a code, bytes 8 to 15 a status. Overwrite the status with `SHIPPED_` (8 bytes) without touching the code, then save the code part to `~/lab/code.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli SET rec:1 "ORD00042PENDING_" >/dev/null
hints:
  - '`SETRANGE rec:1 8 SHIPPED_`'
  - '`GETRANGE rec:1 0 7` reads the code.'
checks:
  - name: rec:1 is the code then SHIPPED_
    run: redis-cli --raw GET rec:1
    expect: ORD00042SHIPPED_
  - name: code.txt holds the code
    run: cat /home/learner/lab/code.txt
    expect: ORD00042
solution: |
  redis-cli SETRANGE rec:1 8 SHIPPED_
  redis-cli --raw GETRANGE rec:1 0 7 > ~/lab/code.txt
```

```task
id: rng-lcs-task
title: How similar are two versions?
goal: |
  `ver:a` and `ver:b` hold two versions of a sentence. Write the length of their longest common subsequence to `~/lab/lcs.txt`, as a bare number.
setup: |
  mkdir -p /home/learner/lab
  redis-cli MSET ver:a "the quick brown fox" ver:b "the quick red fox" >/dev/null
hints:
  - '`LCS ver:a ver:b LEN`'
checks:
  - name: lcs.txt has the length
    run: test "$(cat /home/learner/lab/lcs.txt)" = "$(redis-cli --raw LCS ver:a ver:b LEN)" && cat /home/learner/lab/lcs.txt
    expect: "15"
solution: |
  redis-cli --raw LCS ver:a ver:b LEN > ~/lab/lcs.txt
```
