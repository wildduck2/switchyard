---
id: setting-expiry
title: Setting an expiry
summary: "Any key can be given a time to live: EXPIRE and PEXPIRE for a duration, EXPIREAT and PEXPIREAT for a moment, and PERSIST to take it away. Use the NX, XX, GT and LT options to set an expiry only when it makes sense, and learn which commands keep, reset or clear a key's TTL."
minutes: 30
objectives:
  - Give a key a TTL with `EXPIRE` and `PEXPIRE`, and an expiry time with `EXPIREAT` and `PEXPIREAT`
  - Remove a TTL with `PERSIST`
  - Use `NX`, `XX`, `GT` and `LT` to set an expiry only under a condition
  - Say which commands keep a TTL, which replace it and which clear it
  - Expire a key immediately with a time in the past
sources:
  - title: "EXPIRE"
    url: https://redis.io/docs/latest/commands/expire/
  - title: "EXPIREAT"
    url: https://redis.io/docs/latest/commands/expireat/
  - title: "PERSIST"
    url: https://redis.io/docs/latest/commands/persist/
---

## A time to live

Every key of every type can have an expiry. When it passes, the key is deleted as if by `DEL`. A key with no expiry lives until it is deleted or evicted.

```console runnable
$ redis-cli SET cache:q1 result
OK

$ redis-cli EXPIRE cache:q1 120
(integer) 1

$ redis-cli TTL cache:q1
(integer) 120

$ redis-cli PEXPIRE cache:q1 2500
(integer) 1

$ redis-cli PTTL cache:q1
(integer) 2499
```

`EXPIRE key seconds` and `PEXPIRE key milliseconds` set a TTL relative to now, and return 1 if the key exists and 0 if it does not. Setting a TTL again replaces the old one. The next lesson reads TTLs back.

## A moment instead of a duration

`EXPIREAT` and `PEXPIREAT` take an absolute Unix time, in seconds or milliseconds. They suit "end of the day" or "when the sale ends", which every client can compute the same way:

```console runnable
$ redis-cli SET sale:black-friday on
OK

$ redis-cli EXPIREAT sale:black-friday 1800000000
(integer) 1

$ redis-cli TTL sale:black-friday
(integer) 5437573

$ redis-cli EXPIREAT sale:black-friday 1
(integer) 1
```

1,800,000,000 is in January 2027. A time in the past deletes the key at once: `EXPIREAT` with 1 returned 1 and the key is gone, which is the same as `DEL`. So is `EXPIRE` with 0 or a negative number.

## PERSIST

`PERSIST` removes the expiry, and returns 1 if there was one to remove:

```console runnable
$ redis-cli SET keep me EX 60
OK

$ redis-cli PERSIST keep
(integer) 1

$ redis-cli PERSIST keep
(integer) 0

$ redis-cli TTL keep
(integer) -1
```

## Conditional expiry: NX, XX, GT, LT

Since 7.0 the four expire commands take one condition:

- **`NX`**: set the expiry only if the key has none.
- **`XX`**: only if it already has one.
- **`GT`**: only if the new expiry is later than the current one.
- **`LT`**: only if it is earlier.

```console runnable
$ redis-cli SET s v
OK

$ redis-cli EXPIRE s 100 XX
(integer) 0

$ redis-cli EXPIRE s 100 NX
(integer) 1

$ redis-cli EXPIRE s 50 GT
(integer) 0

$ redis-cli EXPIRE s 300 GT
(integer) 1

$ redis-cli TTL s
(integer) 300

$ redis-cli EXPIRE s 60 LT
(integer) 1

$ redis-cli TTL s
(integer) 60
```

`XX` did nothing, because `s` had no TTL yet; `NX` set 100. `GT 50` refused to shorten it, `GT 300` extended it. `LT 60` shortened it. For `GT` and `LT`, a key with no expiry counts as infinite: `GT` never applies to it and `LT` always does. `GT` is the safe way to extend a session from several places at once: no client can shorten what another extended.

## What keeps a TTL, and what clears it

The rules are worth knowing exactly, because getting them wrong makes keys live for ever or vanish early:

- **Clears the TTL**: `SET` without `KEEPTTL`, `GETSET`, and any command that replaces the whole value with a new key such as `SET` does. `PERSIST`.
- **Keeps the TTL**: commands that change the value in place: `INCR`, `APPEND`, `LPUSH`, `HSET`, `SADD`, `SETRANGE` and their kind. `RENAME`, which moves the TTL with the key.
- **Replaces it**: `EXPIRE` and its family, `SET ... EX`, `GETEX ... EX`.
- **Deletes the key**: an expiry in the past, or 0 or a negative duration.

```console runnable
$ redis-cli SET n 1 EX 100
OK

$ redis-cli INCR n
(integer) 2

$ redis-cli TTL n
(integer) 100

$ redis-cli RENAME n m
OK

$ redis-cli TTL m
(integer) 100

$ redis-cli SET m 5
OK

$ redis-cli TTL m
(integer) -1
```

`INCR` and `RENAME` kept the TTL; the plain `SET` cleared it.

```mistakes
- **Expecting `EXPIRE` on a missing key to create it.** It returns 0 and does nothing.
- **Extending a session with plain `EXPIRE` from several clients.** One can shorten what another extended. Use `GT`.
- **Updating a cached value with `SET` and expecting it to expire.** A plain `SET` clears the TTL.
- **Using a past time to "refresh" a key.** It deletes the key.
- **Forgetting `GT` and `LT` treat no-expiry as infinite.** `EXPIRE k 10 GT` does nothing to a key with no TTL.
```

## Practice

```quiz
id: exp-gt-none
question: k has no expiry. What does EXPIRE k 60 GT do?
options:
  - Sets a TTL of 60
  - text: Nothing, because no expiry counts as infinite and 60 is not later
    correct: true
  - Deletes k
  - Returns an error
explain: GT applies only when the new expiry is later; LT always applies to a key with no expiry.
```

```quiz
id: exp-incr-keeps
question: n has a TTL of 100. After INCR n, what is its TTL?
options:
  - text: Still about 100
    correct: true
  - '-1'
  - Reset to 100 exactly
  - The key is deleted
explain: Commands that change the value in place keep the TTL.
```

```task
id: exp-session-extend
title: Extend, never shorten
goal: |
  `session:abc` expires in about 300 seconds. Extend it to 1800 seconds with a command that could never shorten it, then send the same kind of command with 60 seconds, which must leave it at about 1800.
setup: |
  redis-cli SET session:abc data EX 300 >/dev/null
hints:
  - '`EXPIRE key seconds GT` applies only when the new expiry is later.'
checks:
  - name: the session expires in about 1800 seconds
    run: t=$(redis-cli --raw TTL session:abc); [ "$t" -gt 1700 ] && [ "$t" -le 1800 ] && echo extended || echo "TTL is $t"
    expect: extended
solution: |
  redis-cli EXPIRE session:abc 1800 GT
  redis-cli EXPIRE session:abc 60 GT
```

```task
id: exp-at-moment
title: Expire at a moment
goal: |
  `promo:code` must expire at the Unix time 1900000000, exactly. Set that expiry.
setup: |
  redis-cli SET promo:code SAVE10 >/dev/null
hints:
  - '`EXPIREAT key unix-seconds`'
  - '`EXPIRETIME key` reads it back.'
checks:
  - name: promo:code expires at 1900000000
    run: redis-cli --raw EXPIRETIME promo:code
    expect: "1900000000"
solution: |
  redis-cli EXPIREAT promo:code 1900000000
```
