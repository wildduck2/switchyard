---
id: multi-key-strings
title: Many keys at once
summary: "MGET and MSET read and write many strings in one round trip, MSETNX writes all or none, and MSETEX (8.4) writes many with one shared expiry and a condition. See how much a round trip costs, why these commands are atomic, and why they need one hash slot in a cluster."
minutes: 25
objectives:
  - Read many keys with `MGET` and write many with `MSET`, and say what each returns
  - Write all-or-nothing with `MSETNX`
  - Write many keys with a shared expiry and an `NX` or `XX` condition with `MSETEX`
  - Measure what a round trip costs against the command itself
  - Say why multi-key commands need every key in one slot in a cluster
sources:
  - title: "MGET"
    url: https://redis.io/docs/latest/commands/mget/
  - title: "MSET"
    url: https://redis.io/docs/latest/commands/mset/
  - title: "MSETNX"
    url: https://redis.io/docs/latest/commands/msetnx/
  - title: "MSETEX"
    url: https://redis.io/docs/latest/commands/msetex/
---

## MGET and MSET

`MSET` sets several keys in one command, and `MGET` reads several:

```console runnable
$ redis-cli MSET cfg:color blue cfg:size large cfg:lang en
OK

$ redis-cli MGET cfg:color cfg:size cfg:missing cfg:lang
1) "blue"
2) "large"
3) (nil)
4) "en"
```

`MSET` always answers `OK`, overwriting whatever was there. `MGET` returns one reply per key, in the order asked, with nil for a key that is missing or is not a string: it never fails with WRONGTYPE, which makes it safe for reading a batch of cache keys whatever else lives in the database.

Both are **atomic**: no client sees some of `MSET`'s keys changed and others not, and `MGET` reads all its keys at one moment.

## What a round trip costs

The point of `MGET` is fewer round trips. Read 200 users' names one call at a time, then in one call:

```console runnable
$ time (for i in $(seq 1 200); do redis-cli GET u:$i > /dev/null; done)

real	0m0.477s
user	0m0.145s
sys	0m0.319s

$ time redis-cli MGET $(seq -f 'u:%g' 1 200) > /dev/null

real	0m0.007s
user	0m0.007s
sys	0m0.001s
```

The first pays 200 connections and 200 round trips; the second one of each. Here the server is on the same machine; across a network, every round trip adds a fraction of a millisecond to milliseconds more. The pipelining module measures this properly.

## MSETNX

`MSETNX` sets all the keys only if **none** of them exists. It returns 1 if it set them and 0 if it set nothing:

```console runnable
$ redis-cli MSETNX acct:1:email a@example.com acct:1:phone 555-0101
(integer) 1

$ redis-cli MSETNX acct:1:phone 555-0199 acct:1:city Lisbon
(integer) 0

$ redis-cli EXISTS acct:1:city
(integer) 0
```

The second call failed because `acct:1:phone` existed, and it did not set `acct:1:city` either. That all-or-nothing rule is the reason to use it: claiming several unique names at once.

## MSETEX

`MSETEX` (8.4) sets several keys with **one shared expiry**, and optionally a condition. It takes the number of keys first:

```console runnable
$ redis-cli MSETEX 2 sess:a:user 7 sess:a:role admin EX 900
(integer) 1

$ redis-cli TTL sess:a:role
(integer) 900

$ redis-cli MSETEX 2 sess:a:user 8 sess:b:user 9 NX EX 900
(integer) 0

$ redis-cli EXISTS sess:b:user
(integer) 0

$ redis-cli MSETEX 1 sess:a:user 10 XX KEEPTTL
(integer) 1
```

- `numkeys` comes first, then the key-value pairs.
- `EX`, `PX`, `EXAT`, `PXAT` or `KEEPTTL` apply to every key.
- `NX` sets only if none of the keys exists, and `XX` only if all of them do. The `NX` call returned 0 and set nothing, because `sess:a:user` existed.

Before 8.4, setting several keys with one expiry took `MSET` followed by an `EXPIRE` for each key in a transaction.

## In a cluster

In Redis Cluster, every key belongs to one of 16,384 hash slots, and a multi-key command must have all its keys in **one slot**, or it fails with `CROSSSLOT`. Hash tags put related keys in one slot: `{sess:a}:user` and `{sess:a}:role` hash only the part in braces. The cluster part covers it; for now, name keys you will read together so they can share a tag.

```mistakes
- **Expecting `MGET` to fail on a list key.** It returns nil for any key that is not a string.
- **Using `MSET` when one of the keys must not be overwritten.** `MSET` overwrites. Use `MSETNX` or `MSETEX ... NX`.
- **Forgetting `numkeys` in `MSETEX`.** Its first argument is how many pairs follow.
- **Sending multi-key commands across slots in a cluster.** They fail with CROSSSLOT; use hash tags.
```

## Practice

```quiz
id: multi-mget-wrongtype
question: k2 is a list. What does MGET k1 k2 k3 return for k2?
options:
  - A WRONGTYPE error for the whole command
  - text: nil, while k1 and k3 return their values
    correct: true
  - The list's first element
  - An empty string
explain: MGET returns nil for missing keys and keys of other types.
```

```quiz
id: multi-msetnx
question: MSETNX a 1 b 2, where b exists. What happens?
options:
  - a is set, b is not
  - text: Nothing is set, and it returns 0
    correct: true
  - Both are set
  - An error
explain: MSETNX is all or nothing.
```

```task
id: multi-msetex-task
title: A session in one command
goal: |
  Create the session keys `s:77:user` with `user:77` and `s:77:csrf` with `k8x2`, both expiring in 1800 seconds, in one command, and only if neither already exists.
setup: |
  redis-cli DEL s:77:user s:77:csrf >/dev/null
hints:
  - '`MSETEX 2 s:77:user user:77 s:77:csrf k8x2 NX EX 1800`'
checks:
  - name: both keys hold their values
    run: redis-cli --raw MGET s:77:user s:77:csrf
    expect: |
      user:77
      k8x2
  - name: both expire within 1800 seconds
    run: for k in s:77:user s:77:csrf; do t=$(redis-cli --raw TTL $k); [ "$t" -gt 1700 ] && [ "$t" -le 1800 ] && echo ok; done
    expect: |
      ok
      ok
solution: |
  redis-cli MSETEX 2 s:77:user user:77 s:77:csrf k8x2 NX EX 1800
```

```task
id: multi-mget-file
title: A batch read
goal: |
  Write the values of `price:a`, `price:b` and `price:c` to `~/lab/prices.txt`, one per line in that order, reading all three in one command. `price:b` does not exist: its line must be empty.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL price:b >/dev/null
  redis-cli MSET price:a 10 price:c 30 >/dev/null
hints:
  - '`redis-cli --raw MGET price:a price:b price:c` prints a nil as an empty line.'
checks:
  - name: prices.txt has 10, an empty line, 30
    run: cat -A /home/learner/lab/prices.txt 2>/dev/null || sed -n l /home/learner/lab/prices.txt
    expect: |
      10$
      $
      30$
solution: |
  redis-cli --raw MGET price:a price:b price:c > ~/lab/prices.txt
```
