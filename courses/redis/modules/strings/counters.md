---
id: counters
title: Counters
summary: "A string holding a number can be incremented atomically: INCR, INCRBY, DECR, DECRBY and INCRBYFLOAT, their range, their errors, and why concurrent increments never lose a count. Then INCREX (8.8), which adds bounds, saturation and an expiry in one command, the building block of a rate limiter."
minutes: 35
objectives:
  - Count with `INCR`, `INCRBY`, `DECR` and `DECRBY`, and say their range
  - Use `INCRBYFLOAT`, and say how it stores the result
  - Explain why atomic increments never lose a count, where GET then SET would
  - Bound a counter with `INCREX`'s `LBOUND` and `UBOUND`, and clamp it with `SATURATE`
  - Give a counter an expiry in the same command with `INCREX`'s `EX`, `PX` and `ENX`
sources:
  - title: "Redis strings"
    url: https://redis.io/docs/latest/develop/data-types/strings/
  - title: "INCR"
    url: https://redis.io/docs/latest/commands/incr/
  - title: "INCREX"
    url: https://redis.io/docs/latest/commands/increx/
  - title: "INCRBYFLOAT"
    url: https://redis.io/docs/latest/commands/incrbyfloat/
---

## INCR and friends

A string that holds a base-10 integer can be incremented in place. A missing key counts as 0:

```console runnable
$ redis-cli INCR page:views
(integer) 1

$ redis-cli INCRBY page:views 10
(integer) 11

$ redis-cli DECR page:views
(integer) 10

$ redis-cli DECRBY page:views 5
(integer) 5

$ redis-cli GET page:views
"5"
```

Each returns the new value as an integer, and the stored value stays a string of digits, which `GET` returns as such. The range is a signed 64-bit integer, from -9223372036854775808 to 9223372036854775807. Going past it is an error, and so is a value that is not an integer:

```console runnable
$ redis-cli SET big 9223372036854775807
OK

$ redis-cli INCR big
(error) ERR increment or decrement would overflow

$ redis-cli SET name alice
OK

$ redis-cli INCR name
(error) ERR value is not an integer or out of range
```

Neither error changes the value.

## Why atomic matters

Two clients counting with `GET`, add one, `SET` can both read 41 and both write 42, and one visit is lost. `INCR` reads and writes in one command, and commands run one at a time, so no increment is ever lost. Here 20 increments race from 10 background clients:

```console runnable
$ redis-cli SET race 0
OK

$ for i in 1 2 3 4 5 6 7 8 9 10; do redis-cli -r 2 INCR race > /dev/null & done; wait

$ redis-cli GET race
"20"
```

Twenty, always.

## INCRBYFLOAT

`INCRBYFLOAT` adds a floating-point number, positive or negative:

```console runnable
$ redis-cli SET price 10.50
OK

$ redis-cli INCRBYFLOAT price 0.1
"10.6"

$ redis-cli INCRBYFLOAT price -5
"5.6"

$ redis-cli INCRBYFLOAT price 5.0e3
"5005.6"
```

The result is stored as a string with up to 17 digits of precision and no trailing zeros, and exponent notation is accepted on input. There is no `DECRBYFLOAT`: add a negative number. It replicates as a `SET` of the result, so a replica never computes a float differently from its primary.

## INCREX: bounds and expiry in one command

`INCREX` (8.8) is an increment with rules. Its reply is two numbers: the counter's value afterwards, and the increment actually applied:

```console runnable
$ redis-cli INCREX hits
1) (integer) 1
2) (integer) 1

$ redis-cli INCREX hits BYINT 5 UBOUND 8
1) (integer) 6
2) (integer) 5

$ redis-cli INCREX hits BYINT 5 UBOUND 8
1) (integer) 6
2) (integer) 0

$ redis-cli INCREX hits BYINT 5 UBOUND 8 SATURATE
1) (integer) 8
2) (integer) 2
```

- With no options, it adds 1, like `INCR`: value 1, applied 1.
- **`BYINT n`** or **`BYFLOAT f`** sets the step.
- **`UBOUND`** and **`LBOUND`** set limits. An increment that would cross a limit is **not applied**: the second `+5` would have reached 11, past 8, so the value stayed 6 and the applied increment is 0.
- **`SATURATE`** applies as much of the increment as fits instead: the value became 8, and the reply says 2 was applied.

The applied increment is how a caller learns whether its request fitted. A rate limiter allowing 8 calls asks for `+1` with `UBOUND 8` and lets the call through only when the applied increment is 1.

`INCREX` can also set the expiry in the same command, which the rate-limiter module uses:

```console runnable
$ redis-cli DEL window
(integer) 0

$ redis-cli INCREX window EX 60 ENX
1) (integer) 1
2) (integer) 1

$ redis-cli INCREX window EX 60 ENX
1) (integer) 2
2) (integer) 1

$ redis-cli TTL window
(integer) 60

$ redis-cli INCREX window EX 10
1) (integer) 3
2) (integer) 1

$ redis-cli TTL window
(integer) 10
```

`EX`, `PX`, `EXAT` and `PXAT` set the TTL on every call. **`ENX`** sets it only if the key has no expiry yet, so the first increment starts a 60-second window and later ones count inside it without moving it. Without `ENX`, the last call reset the TTL to 10. `PERSIST` removes the expiry instead. Before 8.8 this took `INCR` and `EXPIRE` in a transaction or a script.

```mistakes
- **Counting with GET and SET.** Two clients can read the same value and lose a count. Use `INCR`.
- **Expecting `INCR` on `"3.5"` to work.** It needs an integer string; use `INCRBYFLOAT`.
- **Reading `INCREX`'s reply as one number.** It is the value and the applied increment; the second tells you whether a bounded increment happened.
- **Setting a window's TTL on every increment.** The window keeps sliding. Use `ENX`, so only the first increment sets it.
- **Expecting `INCRBYFLOAT` to keep trailing zeros.** It stores the shortest form: 10.60 becomes 10.6.
```

## Practice

```quiz
id: cnt-lost-update
question: Two clients each run GET n, add 1, SET n on n = 41 at the same moment. What can n end up as?
options:
  - text: 42, because both may read 41 before either writes
    correct: true
  - Always 43
  - An error
  - 41
explain: The read and the write are separate commands, so another client's write can fall between them. INCR does both in one.
```

```quiz
id: cnt-increx-applied
question: n is 9. What does INCREX n BYINT 3 UBOUND 10 return?
options:
  - 12 and 3
  - 10 and 1
  - text: 9 and 0
    correct: true
  - An error
explain: The increment would cross the bound, so without SATURATE it is not applied. With SATURATE it would be 10 and 1.
```

```quiz
id: cnt-enx
question: What does ENX do in INCREX key EX 60 ENX?
options:
  - Fails if the key exists
  - text: Sets the 60-second expiry only if the key has no expiry yet
    correct: true
  - Sets the expiry only if the key does not exist
  - Removes the expiry
explain: The first call starts the window; later calls count without moving it.
```

```task
id: cnt-views
title: Count views
goal: |
  `article:7:views` holds 100. Record 25 more views on it with one command, then record a quarter of a star on its rating `article:7:stars`, which holds 4.5, so that it reads 4.75.
setup: |
  redis-cli SET article:7:views 100 >/dev/null
  redis-cli SET article:7:stars 4.5 >/dev/null
hints:
  - '`INCRBY` for the views, `INCRBYFLOAT` for the stars.'
checks:
  - name: views is 125 and stars is 4.75
    run: redis-cli --raw MGET article:7:views article:7:stars
    expect: |
      125
      4.75
solution: |
  redis-cli INCRBY article:7:views 25
  redis-cli INCRBYFLOAT article:7:stars 0.25
```

```task
id: cnt-quota
title: A quota that cannot be exceeded
goal: |
  `quota:user:5` counts API calls and must never pass 100. It holds 97. Record a batch of 5 calls so that the counter goes as high as it can without passing 100, and write the increment that was applied to `~/lab/applied.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli SET quota:user:5 97 >/dev/null
hints:
  - '`INCREX key BYINT 5 UBOUND 100 SATURATE` clamps at the bound.'
  - 'The second line of the reply is the applied increment: `redis-cli --raw ... | tail -1`.'
checks:
  - name: the quota is at 100
    run: redis-cli --raw GET quota:user:5
    expect: "100"
  - name: applied.txt says 3
    run: cat /home/learner/lab/applied.txt
    expect: "3"
solution: |
  redis-cli --raw INCREX quota:user:5 BYINT 5 UBOUND 100 SATURATE | tail -1 > ~/lab/applied.txt
```
