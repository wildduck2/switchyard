---
id: writing-arrays
title: Writing arrays
summary: "Write values with ARSET for a run and ARMSET for scattered indexes, append at the cursor with ARINSERT, keep the last N values in a ring with ARRING, delete with ARDEL and ARDELRANGE, and compute over a range on the server with AROP's SUM, MIN, MAX, AND, OR, XOR, MATCH and USED."
minutes: 35
objectives:
  - Write runs with `ARSET` and scattered values with `ARMSET`
  - Append at the insertion cursor with `ARINSERT`
  - Keep a fixed-size ring of recent values with `ARRING`
  - Delete with `ARDEL` and `ARDELRANGE`
  - Aggregate a range with `AROP`
sources:
  - title: "ARMSET"
    url: https://redis.io/docs/latest/commands/armset/
  - title: "ARINSERT"
    url: https://redis.io/docs/latest/commands/arinsert/
  - title: "ARRING"
    url: https://redis.io/docs/latest/commands/arring/
  - title: "AROP"
    url: https://redis.io/docs/latest/commands/arop/
---

## ARSET and ARMSET

`ARSET key index v1 v2 ...` writes a run starting at `index`; `ARMSET key i1 v1 i2 v2 ...` writes scattered pairs:

```console runnable
$ redis-cli ARSET grid 0 a b c
(integer) 3

$ redis-cli ARMSET grid 5 f 100 z 2 C
(integer) 2

$ redis-cli ARSCAN grid 0 1000
1) 1) (integer) 0
   2) "a"
2) 1) (integer) 1
   2) "b"
3) 1) (integer) 2
   2) "C"
4) 1) (integer) 5
   2) "f"
5) 1) (integer) 100
   2) "z"
```

Both return how many values they set, and overwrite what was at those indexes.

## ARINSERT: append at the cursor

`ARINSERT key v1 v2 ...` writes at the insertion cursor and moves it on, returning the last index it wrote. The cursor starts at 0:

```console runnable
$ redis-cli ARINSERT events login view
(integer) 1

$ redis-cli ARINSERT events purchase
(integer) 2

$ redis-cli ARNEXT events
(integer) 3

$ redis-cli ARGETRANGE events 0 2
1) "login"
2) "view"
3) "purchase"
```

Appends land at 0, 1, then 2, and the cursor is at 3. `ARINSERT` overwrites whatever is at the cursor's positions, so mixing it with `ARSET` on the same indexes overwrites values; keep one array per writing style, or move the cursor first with `ARSEEK`.

## ARRING: the last N

`ARRING key size v1 v2 ...` writes into a ring of `size` slots: when it reaches the end it wraps to 0 and overwrites the oldest. It returns the last index written:

```console runnable
$ redis-cli ARRING recent 3 a b c d e
(integer) 1

$ redis-cli ARSCAN recent 0 10
1) 1) (integer) 0
   2) "d"
2) 1) (integer) 1
   2) "e"
3) 1) (integer) 2
   2) "c"

$ redis-cli ARLASTITEMS recent 3
1) "c"
2) "d"
3) "e"

$ redis-cli ARRING recent 3 f
(integer) 2

$ redis-cli ARLASTITEMS recent 3
1) "d"
2) "e"
3) "f"
```

Five values in a ring of three: `a` and `b` were overwritten by `d` and `e`, so the positions hold d, e, c, and `ARLASTITEMS` reads them in order of insertion, c, d, e. One more insert drops c. That is a capped log in O(1) per insert with no trimming command, where a list needs `LPUSH` plus `LTRIM`.

## ARDEL and ARDELRANGE

```console runnable
$ redis-cli ARDEL grid 1 5 99
(integer) 2

$ redis-cli ARDELRANGE grid 50 150 0 0
(integer) 2

$ redis-cli ARSCAN grid 0 1000
1) 1) (integer) 2
   2) "C"
```

`ARDEL` empties single indexes and `ARDELRANGE` one or more ranges, each returning how many values it removed. Deleting does not shift later values down: indexes stay where they were. `ARDELRANGE`'s cost follows the values present, not the span, so clearing a wide, sparse range is cheap.

## AROP: compute on the server

`AROP key start end op` aggregates the values in a range:

```console runnable
$ redis-cli ARSET readings 0 12 15 9 oops 30
(integer) 5

$ redis-cli AROP readings 0 10 SUM
"66"

$ redis-cli AROP readings 0 10 MIN
"9"

$ redis-cli AROP readings 0 10 MAX
"30"

$ redis-cli AROP readings 0 10 USED
(integer) 5

$ redis-cli AROP readings 0 10 MATCH 15
(integer) 1
```

- **`SUM`**, **`MIN`**, **`MAX`** over the values that are numbers; `oops` is skipped.
- **`AND`**, **`OR`**, **`XOR`** combine integer values bitwise.
- **`USED`** counts the values in the range, the range's own `ARCOUNT`.
- **`MATCH v`** counts the values equal to `v`.

Computing on the server returns one number instead of the whole range.

```mistakes
- **Expecting ARDEL to shift later values.** Indexes never move.
- **Mixing ARINSERT and ARSET on the same indexes.** ARINSERT writes over whatever is at the cursor.
- **Trimming a ring with ARDEL.** ARRING overwrites the oldest by itself.
- **Expecting AROP SUM to fail on text.** It skips values that are not numbers.
```

## Practice

```quiz
id: aw-ring
question: ARRING r 2 a b c on a new key. What does ARLASTITEMS r 2 return?
options:
  - a b
  - text: b c
    correct: true
  - c b
  - a c
explain: The ring has two slots; c overwrote a, and the last two inserted are b then c.
```

```quiz
id: aw-shift
question: An array has a, b, c at 0, 1, 2. After ARDEL a 0, where is c?
options:
  - Index 1
  - text: Index 2
    correct: true
  - Index 0
  - Deleted
explain: Deleting empties an index; nothing shifts.
```

```task
id: aw-ring-task
title: The last five readings
goal: |
  Keep the last 5 readings of a sensor in the array `sensor:last5` as a ring. Insert the readings 1 to 7 in order, then write the five it holds, oldest first, to `~/lab/last5.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL sensor:last5 >/dev/null
hints:
  - '`ARRING sensor:last5 5 1 2 3 4 5 6 7`, then `ARLASTITEMS sensor:last5 5`.'
checks:
  - name: last5.txt holds 3 to 7
    run: cat /home/learner/lab/last5.txt | tr '\n' ' '
    expect: 3 4 5 6 7
solution: |
  redis-cli ARRING sensor:last5 5 1 2 3 4 5 6 7
  redis-cli --raw ARLASTITEMS sensor:last5 5 > ~/lab/last5.txt
```

```task
id: aw-sum
title: Sum on the server
goal: |
  The array `sales:hour` holds sales figures at indexes 0 to 23, with some hours empty. Write the total of hours 9 to 17 to `~/lab/day.txt`, computed by the server.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL sales:hour >/dev/null
  redis-cli ARMSET sales:hour 8 5 9 10 10 20 12 30 17 40 20 100 >/dev/null
hints:
  - '`AROP sales:hour 9 17 SUM`'
checks:
  - name: day.txt says 100
    run: cat /home/learner/lab/day.txt
    expect: "100"
solution: |
  redis-cli --raw AROP sales:hour 9 17 SUM > ~/lab/day.txt
```
