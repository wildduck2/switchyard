---
id: bitop
title: BITOP
summary: "Combine bitmaps on the server with BITOP: AND, OR, XOR and NOT, and the four operators Redis 8.2 added, DIFF, DIFF1, ANDOR and ONE. Answer active-every-day, active-any-day, active-only-today and new-this-week questions over millions of users in one command each."
minutes: 30
objectives:
  - Combine bitmaps with `BITOP AND`, `OR`, `XOR` and `NOT`
  - Use the 8.2 operators `DIFF`, `DIFF1`, `ANDOR` and `ONE`, and say what each computes
  - Say how strings of different lengths are combined
  - Answer retention questions with bitmaps per day
sources:
  - title: "BITOP"
    url: https://redis.io/docs/latest/commands/bitop/
  - title: "What's new in Redis 8.2"
    url: https://redis.io/docs/latest/develop/whats-new/8-2/
---

## The classic four

`BITOP op destkey key [key ...]` combines bitmaps byte by byte and stores the result, returning its length in bytes. Three days of activity, one bit per user:

```console runnable
$ for u in 1 2 3 4; do redis-cli SETBIT day1 $u 1 > /dev/null; done

$ for u in 2 3 5; do redis-cli SETBIT day2 $u 1 > /dev/null; done

$ for u in 3 4 5 6; do redis-cli SETBIT day3 $u 1 > /dev/null; done

$ redis-cli BITOP AND every day1 day2 day3
(integer) 1

$ redis-cli BITCOUNT every
(integer) 1

$ redis-cli BITOP OR any day1 day2 day3
(integer) 1

$ redis-cli BITCOUNT any
(integer) 6

$ redis-cli BITOP XOR changed day1 day2
(integer) 1

$ redis-cli BITOP NOT inactive1 day1
(integer) 1
```

- **`AND`**: active on every day. One user, 3.
- **`OR`**: active on any day. Six users, 1 to 6.
- **`XOR`**: bits set in an odd number of inputs.
- **`NOT`**: takes one key and flips every bit, including the unused bits up to the byte's end.

Inputs of different lengths are padded with zero bytes to the longest, and the result has the longest length.

## The 8.2 operators

Redis 8.2 added four operators that used to take two or three `BITOP` calls. They treat the **first** key as special:

```console runnable
$ redis-cli BITOP DIFF only1 day1 day2 day3
(integer) 1

$ redis-cli BITPOS only1 1
(integer) 1

$ redis-cli BITOP DIFF1 new day1 day2 day3
(integer) 1

$ redis-cli BITOP ANDOR back day1 day2 day3
(integer) 1

$ redis-cli BITOP ONE once day1 day2 day3
(integer) 1
```

- **`DIFF X Y1 Y2 ...`**: bits in X and in none of the Ys. Users active on day 1 only: just 1.
- **`DIFF1 X Y1 Y2 ...`**: bits in at least one Y but not in X. Users who appeared after day 1: 5 and 6.
- **`ANDOR X Y1 Y2 ...`**: bits in X and in at least one Y. Day-1 users who came back: 2, 3 and 4.
- **`ONE`**: bits set in exactly one input. Users seen on exactly one day: 1 and 6.

Read them back with `BITCOUNT` or `BITPOS`, or pull bits out with `GETBIT`:

```console runnable
$ for k in only1 new back once; do printf '%s: ' $k; for u in 1 2 3 4 5 6; do [ "$(redis-cli GETBIT $k $u)" = 1 ] && printf '%s ' $u; done; echo; done
only1: 1 
new: 5 6 
back: 2 3 4 
once: 1 6 
```

## Cost

`BITOP` is O(N) in the length of the longest input, and it runs on the server's one thread. Combining a few bitmaps of a million users each is milliseconds; combining a year of daily bitmaps on every request is not. Store the results and refresh them when a day closes.

```mistakes
- **Giving `NOT` several keys.** It takes exactly one.
- **Expecting `DIFF` to be symmetric.** It keeps bits of the first key only.
- **Expecting the 8.2 operators on an older server.** They arrived in 8.2.
- **Running BITOP over long histories on every request.** Precompute.
```

## Practice

```quiz
id: bitop-andor
question: Which operator gives users active on day 1 who were also active on at least one later day?
options:
  - AND
  - DIFF
  - text: ANDOR
    correct: true
  - ONE
explain: ANDOR keeps bits in the first key and in at least one of the others.
```

```quiz
id: bitop-diff1
question: What does BITOP DIFF1 d x y z compute?
options:
  - Bits in x but not in y or z
  - text: Bits in y or z but not in x
    correct: true
  - Bits set in exactly one key
  - Bits in all three
explain: DIFF1 is the reverse view of DIFF.
```

```task
id: bitop-retention
title: Who came back?
goal: |
  `seen:mon`, `seen:tue` and `seen:wed` are bitmaps of users seen each day. Store in `seen:returned` the users seen on Monday and on at least one of the later days, and in `seen:all3` those seen on all three days.
setup: |
  redis-cli DEL seen:mon seen:tue seen:wed seen:returned seen:all3 >/dev/null
  for u in 1 2 3 4; do redis-cli SETBIT seen:mon $u 1 >/dev/null; done
  for u in 2 3 9; do redis-cli SETBIT seen:tue $u 1 >/dev/null; done
  for u in 3 4 9; do redis-cli SETBIT seen:wed $u 1 >/dev/null; done
hints:
  - '`BITOP ANDOR seen:returned seen:mon seen:tue seen:wed`'
  - '`BITOP AND seen:all3 seen:mon seen:tue seen:wed`'
checks:
  - name: returned holds users 2, 3 and 4
    run: for u in 1 2 3 4 9; do redis-cli --raw GETBIT seen:returned $u; done | tr '\n' ' '
    expect: 0 1 1 1 0
  - name: all3 holds user 3 only
    run: redis-cli --raw BITCOUNT seen:all3; redis-cli --raw BITPOS seen:all3 1
    expect: |
      1
      3
solution: |
  redis-cli BITOP ANDOR seen:returned seen:mon seen:tue seen:wed
  redis-cli BITOP AND seen:all3 seen:mon seen:tue seen:wed
```
