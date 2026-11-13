---
id: fields
title: Fields and values
summary: "A hash is a map of string fields to string values at one key: an object, a session, a row. Write fields with HSET and HSETNX, read them with HGET, HMGET and HGETALL, list them with HKEYS and HVALS, test and count with HEXISTS and HLEN, measure with HSTRLEN, count with HINCRBY and HINCRBYFLOAT, and delete with HDEL."
minutes: 35
objectives:
  - Write one or many fields with `HSET`, and only new ones with `HSETNX`
  - Read fields with `HGET`, `HMGET` and `HGETALL`, and list them with `HKEYS` and `HVALS`
  - Test and count with `HEXISTS`, `HLEN` and `HSTRLEN`
  - Count inside a hash with `HINCRBY` and `HINCRBYFLOAT`
  - Delete fields with `HDEL`, and say why `HGETALL` on a large hash is a risk
sources:
  - title: "Redis hashes"
    url: https://redis.io/docs/latest/develop/data-types/hashes/
  - title: "HSET"
    url: https://redis.io/docs/latest/commands/hset/
  - title: "HGETALL"
    url: https://redis.io/docs/latest/commands/hgetall/
---

## An object at a key

A hash maps field names to values, both strings, at one key. It is the natural shape for an object: a user, a product, a session. The lab's users are hashes:

```console runnable
$ redis-cli HGETALL user:3
 1) "name"
 2) "Priya Diallo"
 3) "email"
 4) "priya.diallo3@example.com"
 5) "country"
 6) "VN"
 7) "plan"
 8) "free"
 9) "signup"
10) "2025-06-12"
11) "visits"
12) "42"
```

Each field can be read and written on its own, which is the point: changing a user's plan does not mean reading and rewriting the whole user.

## HSET and HSETNX

`HSET key field value [field value ...]` sets one or more fields and returns how many were **new**:

```console runnable
$ redis-cli HSET car:1 make Volvo model XC40 year 2024
(integer) 3

$ redis-cli HSET car:1 year 2025 colour red
(integer) 1

$ redis-cli HSETNX car:1 make Saab
(integer) 0

$ redis-cli HSETNX car:1 owner user:3
(integer) 1
```

The second `HSET` returned 1: `year` was updated and `colour` was new, and only new fields count. `HSETNX` sets a field only if it does not exist, returning 1 or 0. `HMSET` is the old name of `HSET` with several fields, deprecated since 4.0.

## Reading fields

```console runnable
$ redis-cli HGET car:1 model
"XC40"

$ redis-cli HGET car:1 vin
(nil)

$ redis-cli HMGET car:1 make year vin
1) "Volvo"
2) "2025"
3) (nil)

$ redis-cli HKEYS car:1
1) "make"
2) "model"
3) "year"
4) "colour"
5) "owner"

$ redis-cli HVALS car:1
1) "Volvo"
2) "XC40"
3) "2025"
4) "red"
5) "user:3"
```

`HGET` returns one value or nil, `HMGET` one reply per field asked, with nil for missing ones. `HKEYS` and `HVALS` list all the fields or all the values, and `HGETALL` both, alternating.

`HGETALL`, `HKEYS` and `HVALS` are O(N) in the number of fields. On a hash of five fields that is nothing; on a hash that has grown to a million fields it is a long command that blocks the server and a large reply on the network. Read what you need with `HMGET`, or iterate with `HSCAN`, which the next lesson covers.

## Testing, counting and measuring

```console runnable
$ redis-cli HEXISTS car:1 colour
(integer) 1

$ redis-cli HLEN car:1
(integer) 5

$ redis-cli HSTRLEN car:1 model
(integer) 4

$ redis-cli HLEN nosuch
(integer) 0
```

`HEXISTS` returns 1 or 0, `HLEN` the number of fields, and `HSTRLEN` the length of one value in bytes. A missing hash behaves like an empty one: `HLEN` 0, `HGET` nil.

## Counters inside a hash

A field holding a number can be incremented atomically, like a string counter:

```console runnable
$ redis-cli HINCRBY user:3 visits 1
(integer) 43

$ redis-cli HINCRBY stats:today pageviews 10
(integer) 10

$ redis-cli HINCRBYFLOAT car:1 price 25999.90
"25999.9"

$ redis-cli HINCRBYFLOAT car:1 price -500
"25499.9"
```

A missing field counts as 0, so a hash of counters, one field per counter, needs no initialisation. One hash per day with a field per page keeps a day's counts together, and they can be read in one `HGETALL` or expired as one key.

## HDEL

```console runnable
$ redis-cli HDEL car:1 colour owner nosuch
(integer) 2

$ redis-cli HDEL car:1 make model year price
(integer) 4

$ redis-cli EXISTS car:1
(integer) 0
```

`HDEL` returns how many fields it removed. When the last field goes, the key goes too.

## Hashes or strings, hashes or JSON

The docs' [hashes page](https://redis.io/docs/latest/develop/data-types/hashes/) frames the choice:

- **One string holding a serialized object**: one read and one write for the whole thing, but every change rewrites it, and two clients changing different fields overwrite each other.
- **A hash**: each field read and written alone, atomic per command, counters inside it, and small hashes are very compact. Values are flat strings: no nesting, no lists inside.
- **A JSON document**: nesting, arrays and typed numbers, updated by path. A later module.

Use a hash for flat objects, which most are.

```mistakes
- **Reading `HSET`'s reply as "fields written".** It counts only new fields; an update returns 0 for that field.
- **Using `HGETALL` on hashes that can grow without bound.** Use `HMGET` or `HSCAN`.
- **Storing objects as one JSON string to change one field.** Every change rewrites the whole value; a hash changes one field.
- **Writing new code with `HMSET`.** `HSET` takes many fields since 4.0.
- **Expecting a hash to hold nested values.** Fields and values are strings. Use JSON for nesting.
```

## Practice

```quiz
id: hf-hset-reply
question: car has fields make and year. What does HSET car year 2025 colour red return?
options:
  - '2'
  - text: '1'
    correct: true
  - '0'
  - OK
explain: HSET counts only new fields; year was updated, colour was new.
```

```quiz
id: hf-hgetall-risk
question: Why can HGETALL be a problem on a production hash?
options:
  - It is deprecated
  - text: It is O(N) in the fields; on a huge hash it blocks the server and returns a huge reply
    correct: true
  - It deletes the hash
  - It only returns the first 10 fields
explain: Read what you need with HMGET, or iterate with HSCAN.
```

```task
id: hf-profile
title: Build a profile
goal: |
  Create `user:900` with the fields `name` = `Rin`, `plan` = `free` and `visits` = `0` in one command. Then upgrade the plan to `pro`, and record three visits with one command.
setup: |
  redis-cli DEL user:900 >/dev/null
hints:
  - '`HSET` takes several field-value pairs.'
  - '`HINCRBY user:900 visits 3`'
checks:
  - name: user:900 has name, plan and visits
    run: redis-cli --raw HMGET user:900 name plan visits
    expect: |
      Rin
      pro
      3
solution: |
  redis-cli HSET user:900 name Rin plan free visits 0
  redis-cli HSET user:900 plan pro
  redis-cli HINCRBY user:900 visits 3
```

```task
id: hf-day-counters
title: A day of counters
goal: |
  `stats:2026-11-13` counts page views per page. Record 5 views of `/home`, 2 of `/pricing` and 1 more of `/home`, and write the total for `/home` to `~/lab/home.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL stats:2026-11-13 >/dev/null
hints:
  - '`HINCRBY stats:2026-11-13 /home 5` counts from 0 when the field is new.'
checks:
  - name: the counters are /home 6 and /pricing 2
    run: redis-cli --raw HMGET stats:2026-11-13 /home /pricing
    expect: |
      6
      2
  - name: home.txt says 6
    run: cat /home/learner/lab/home.txt
    expect: "6"
solution: |
  redis-cli HINCRBY stats:2026-11-13 /home 5
  redis-cli HINCRBY stats:2026-11-13 /pricing 2
  redis-cli --raw HINCRBY stats:2026-11-13 /home 1 > ~/lab/home.txt
```
