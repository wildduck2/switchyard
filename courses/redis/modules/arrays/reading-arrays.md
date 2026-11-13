---
id: reading-arrays
title: Reading arrays
summary: "Read an array by index with ARGET and ARMGET, by range with ARGETRANGE and ARSCAN, from the most recent insertions with ARLASTITEMS, and by content with ARGREP. Measure it with ARLEN and ARCOUNT, and read the insertion cursor with ARNEXT and move it with ARSEEK."
minutes: 35
objectives:
  - Read single and several indexes with `ARGET` and `ARMGET`
  - Read ranges with `ARGETRANGE`, gaps included, and with `ARSCAN`, gaps skipped
  - Read the most recent insertions with `ARLASTITEMS`, oldest or newest first
  - Search values with `ARGREP`'s `EXACT`, `MATCH`, `GLOB` and `RE` predicates
  - Read and move the insertion cursor with `ARNEXT` and `ARSEEK`, and measure with `ARLEN` and `ARCOUNT`
sources:
  - title: "ARGETRANGE"
    url: https://redis.io/docs/latest/commands/argetrange/
  - title: "ARSCAN"
    url: https://redis.io/docs/latest/commands/arscan/
  - title: "ARGREP"
    url: https://redis.io/docs/latest/commands/argrep/
  - title: "ARLASTITEMS"
    url: https://redis.io/docs/latest/commands/arlastitems/
---

## By index

```console runnable
$ redis-cli ARSET temps 0 18 19 21 23 22
(integer) 5

$ redis-cli ARSET temps 9 15
(integer) 1

$ redis-cli ARGET temps 2
"21"

$ redis-cli ARMGET temps 0 4 7 9
1) "18"
2) "22"
3) (nil)
4) "15"
```

`ARMGET` returns one reply per index, in the order asked, with nil for empty ones.

## By range: ARGETRANGE and ARSCAN

```console runnable
$ redis-cli ARGETRANGE temps 3 9
1) "23"
2) "22"
3) (nil)
4) (nil)
5) (nil)
6) (nil)
7) "15"

$ redis-cli ARSCAN temps 3 9
1) 1) (integer) 3
   2) "23"
2) 1) (integer) 4
   2) "22"
3) 1) (integer) 9
   2) "15"

$ redis-cli ARSCAN temps 0 100 LIMIT 3
1) 1) (integer) 0
   2) "18"
2) 1) (integer) 1
   2) "19"
3) 1) (integer) 2
   2) "21"
```

- **`ARGETRANGE start end`** returns every position in the range, empty ones as nil: seven replies for indexes 3 to 9. It is O(N) in the range length, so a huge range over a sparse array returns mostly nils.
- **`ARSCAN start end [LIMIT n]`** returns only the positions that hold values, as index, value pairs, and its cost follows the values present, not the span. Use it on sparse arrays.

## Measuring

```console runnable
$ redis-cli ARLEN temps
(integer) 10

$ redis-cli ARCOUNT temps
(integer) 6
```

Both are O(1): the highest index plus one, and the number of values.

## The insertion cursor: ARNEXT and ARSEEK

Arrays keep a cursor for `ARINSERT`, the command that appends at the next position, which the next lesson uses. `ARNEXT` reads it and `ARSEEK` moves it:

```console runnable
$ redis-cli ARNEXT temps
(integer) 0

$ redis-cli ARSEEK temps 5
(integer) 1

$ redis-cli ARNEXT temps
(integer) 5
```

The cursor starts at 0, whatever `ARSET` wrote: `ARSET` writes at the indexes it is given and does not move it. Only `ARINSERT`, `ARRING` and `ARSEEK` do.

## The most recent: ARLASTITEMS

`ARLASTITEMS key count [REV]` returns the values most recently written by `ARINSERT` or `ARRING`, ending at the cursor, oldest first, or newest first with `REV`:

```console runnable
$ redis-cli ARINSERT temps 24 25
(integer) 6

$ redis-cli ARLASTITEMS temps 3
1) "22"
2) "24"
3) "25"

$ redis-cli ARLASTITEMS temps 3 REV
1) "25"
2) "24"
3) "22"
```

The insert wrote 24 and 25 at indexes 5 and 6, from the cursor; the last three items before the cursor are 22, 24 and 25.

## By content: ARGREP

`ARGREP key start end predicate... [AND|OR] [LIMIT n] [WITHVALUES] [NOCASE]` searches values in a range and returns their indexes:

```console runnable
$ redis-cli ARSET log 0 "GET /home" "POST /login" "GET /about" "ERROR timeout" "GET /home"
(integer) 5

$ redis-cli ARGREP log 0 100 EXACT "GET /home"
1) (integer) 0
2) (integer) 4

$ redis-cli ARGREP log 0 100 MATCH "/home" WITHVALUES
1) 1) (integer) 0
   2) "GET /home"
2) 1) (integer) 4
   2) "GET /home"

$ redis-cli ARGREP log 0 100 GLOB "GET *" LIMIT 2
1) (integer) 0
2) (integer) 2

$ redis-cli ARGREP log 0 100 RE "^(POST|ERROR)" WITHVALUES
1) 1) (integer) 1
   2) "POST /login"
2) 1) (integer) 3
   2) "ERROR timeout"

$ redis-cli ARGREP log 0 100 MATCH get NOCASE MATCH about AND
1) (integer) 2
```

- **`EXACT s`**: the whole value equals `s`.
- **`MATCH s`**: the value contains `s`.
- **`GLOB p`**: a glob pattern over the whole value.
- **`RE p`**: a regular expression.
- Several predicates combine with `OR` (the default) or `AND`; `NOCASE` ignores case; `WITHVALUES` returns the values with the indexes; `LIMIT` stops early.

The cost is the positions visited times the cost of the predicates, so search ranges you need, not the whole array.

```mistakes
- **Using ARGETRANGE over a sparse range.** It returns a nil for every empty position; ARSCAN returns only values.
- **Expecting ARSET to move the insertion cursor.** Only ARINSERT, ARRING and ARSEEK do.
- **Expecting ARLASTITEMS to show ARSET writes.** It follows the insertion cursor.
- **Running ARGREP with RE over a huge range.** Regular expressions on every position are the slowest predicate.
```

## Practice

```quiz
id: ar-scan-vs-range
question: An array has values at 0 and 1000000. Which command returns just the two values?
options:
  - ARGETRANGE a 0 1000000
  - text: ARSCAN a 0 1000000
    correct: true
  - ARMGET a 0 1000000 with every index
  - ARLEN a
explain: ARSCAN skips empty positions; ARGETRANGE returns a nil for each.
```

```quiz
id: ar-cursor
question: ARSET a 0 x y z on a new array. What does ARNEXT a return?
options:
  - '3'
  - text: '0'
    correct: true
  - '2'
  - nil
explain: ARSET does not move the insertion cursor.
```

```task
id: ar-errors
title: Find the errors
goal: |
  The array `requests` holds log lines. Write the indexes of every line that starts with `ERROR`, one per line, to `~/lab/errors.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL requests >/dev/null
  redis-cli ARSET requests 0 "GET /" "ERROR disk" "GET /a" "ERROR net" "POST /b" >/dev/null
hints:
  - "`ARGREP requests 0 100 GLOB 'ERROR*'` or `RE '^ERROR'`."
checks:
  - name: errors.txt has 1 and 3
    run: cat /home/learner/lab/errors.txt
    expect: |
      1
      3
solution: |
  redis-cli --raw ARGREP requests 0 100 GLOB 'ERROR*' > ~/lab/errors.txt
```
