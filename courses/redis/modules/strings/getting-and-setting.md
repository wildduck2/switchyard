---
id: getting-and-setting
title: Getting and setting strings
summary: "The string is Redis's simplest type and its most used: binary-safe bytes up to 512 MB. Set and read them with SET and GET, get-and-change in one step with GETSET and GETDEL, the old one-purpose forms SETNX, SETEX and PSETEX, the length with STRLEN, and the 8.4 compare-and-delete pair DELEX and DIGEST."
minutes: 35
objectives:
  - Store and read strings with `SET` and `GET`, and say what binary-safe means
  - Read and change in one atomic step with `GETSET` and `GETDEL`
  - Recognise `SETNX`, `SETEX` and `PSETEX` as older forms of `SET` options
  - Measure a value with `STRLEN`
  - Delete a key only if its value is what you expect, with `DELEX`, and compare values cheaply with `DIGEST`
sources:
  - title: "Redis strings"
    url: https://redis.io/docs/latest/develop/data-types/strings/
  - title: "SET"
    url: https://redis.io/docs/latest/commands/set/
  - title: "DELEX"
    url: https://redis.io/docs/latest/commands/delex/
  - title: "DIGEST"
    url: https://redis.io/docs/latest/commands/digest/
---

## Bytes, not text

A Redis string is a sequence of bytes, up to 512 MB. It can hold text, a number, a serialized object, an image, or a bitmap; Redis never interprets the bytes unless a command asks it to treat them as a number. That is what **binary-safe** means: a zero byte in the middle is just another byte.

```console runnable
$ redis-cli SET greeting "hello, world"
OK

$ redis-cli GET greeting
"hello, world"

$ redis-cli SET greeting "hello again"
OK

$ redis-cli GET nosuch
(nil)

$ redis-cli STRLEN greeting
(integer) 11
```

`SET` creates the key or replaces its value, of any type, and answers `OK`. `GET` returns the value, or nil for a missing key. `STRLEN` returns the length in bytes, which for text in UTF-8 is not the number of characters:

```console runnable
$ redis-cli SET word "café"
OK

$ redis-cli STRLEN word
(integer) 5
```

`é` is two bytes in UTF-8, so `café` is 5 bytes. `STRLEN` of a missing key is 0.

`SET` replaces a value of **any** type, which `GET` will not read: `SET` on a list key throws the list away. That is the one write command that ignores the WRONGTYPE rule, and it is worth remembering when a key's type changes unexpectedly.

## Get and change in one step

Reading a value and then changing it with two commands leaves a gap in which another client can change it. Some commands do both in one step:

```console runnable
$ redis-cli SET token abc
OK

$ redis-cli GETSET token def
"abc"

$ redis-cli GETDEL token
"def"

$ redis-cli EXISTS token
(integer) 0
```

`GETSET` returns the old value and stores the new one; it is deprecated in favour of `SET ... GET`, which the next lesson shows. `GETDEL` returns the value and deletes the key, which suits a one-time token: whoever reads it first gets it, and nobody else can.

## The old one-purpose forms

Before `SET` took options, three commands did one job each. They still work, and you will meet them in old code:

```console runnable
$ redis-cli SETNX lock owner-1
(integer) 1

$ redis-cli SETNX lock owner-2
(integer) 0

$ redis-cli SETEX session:1 300 data
OK

$ redis-cli PSETEX session:2 1500 data
OK

$ redis-cli PTTL session:2
(integer) 1497
```

- **`SETNX key value`** sets only if the key does not exist, returning 1 or 0. It is `SET key value NX`.
- **`SETEX key seconds value`** sets with an expiry in seconds. It is `SET key value EX seconds`.
- **`PSETEX key ms value`** does the same in milliseconds. It is `SET key value PX ms`.

New code uses `SET` with options, because one command can combine them: `SET lock owner-1 NX PX 30000` sets only if absent **and** expires, which `SETNX` followed by `EXPIRE` cannot do atomically.

## Compare and delete: DELEX and DIGEST

Redis 8.4 added a way to delete a key only if its value is what you expect, in one atomic command. That is the safe release of a lock, which used to need a Lua script:

```console runnable
$ redis-cli SET lock owner-1
OK

$ redis-cli DELEX lock IFEQ owner-2
(integer) 0

$ redis-cli DELEX lock IFEQ owner-1
(integer) 1

$ redis-cli EXISTS lock
(integer) 0
```

`IFEQ value` deletes only if the value equals it, and `IFNE value` only if it does not. `DELEX` returns 1 if it deleted and 0 if the condition failed. The locks module builds on it.

For large values, sending the whole expected value just to compare it is wasteful. `DIGEST` returns a short hash of a string's value, XXH3 in hex, and `IFDEQ` and `IFDNE` compare against a digest instead:

```console runnable
$ redis-cli SET doc "a long document body ..."
OK

$ redis-cli DIGEST doc
"b38943157ba26049"

$ d=$(redis-cli --raw DIGEST doc); redis-cli DELEX doc IFDEQ "$d"
(integer) 1
```

A client keeps the 16-character digest of what it last read, and deletes (or, with `SET`, overwrites) only if nobody changed the value since. `DIGEST` of a missing key is nil.

```mistakes
- **Counting characters with `STRLEN`.** It counts bytes; UTF-8 characters can be two to four bytes.
- **Expecting `SET` to refuse a key of another type.** It replaces any value. The WRONGTYPE check does not apply to it.
- **Using `SETNX` then `EXPIRE` for a lock.** If the client dies between them, the lock never expires. Use `SET ... NX PX`.
- **Deleting a lock with `DEL`.** Another client may own it by now. Delete only if the value is still yours, with `DELEX ... IFEQ`.
- **Using `GETSET` in new code.** `SET key value GET` does the same and takes the other options too.
```

## Practice

```quiz
id: str-strlen-bytes
question: What does STRLEN return for the value naïve, stored as UTF-8?
options:
  - '5'
  - text: '6'
    correct: true
  - '10'
  - 'An error'
explain: ï is two bytes in UTF-8, so five characters take six bytes.
```

```quiz
id: str-set-any-type
question: colours is a list. What does SET colours red do?
options:
  - Fails with WRONGTYPE
  - text: Replaces the list with the string red
    correct: true
  - Appends red to the list
  - Creates a second key
explain: SET is the one write command that replaces a value of any type.
```

```quiz
id: str-delex
question: lock holds owner-7. What does DELEX lock IFEQ owner-3 return?
options:
  - 1, and the lock is deleted
  - text: 0, and the lock stays
    correct: true
  - An error
  - nil
explain: IFEQ deletes only when the value matches.
```

```task
id: str-one-time-token
title: A token that works once
goal: |
  `invite:abc` holds an invitation code. Read it so that it is deleted in the same command, and save what you read to `~/lab/invite.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli SET invite:abc WELCOME-2026 >/dev/null
hints:
  - '`GETDEL` returns the value and deletes the key in one step.'
checks:
  - name: invite.txt holds the code
    run: cat /home/learner/lab/invite.txt
    expect: WELCOME-2026
  - name: the key is gone
    run: redis-cli --raw EXISTS invite:abc
    expect: "0"
solution: |
  redis-cli --raw GETDEL invite:abc > ~/lab/invite.txt
```

```task
id: str-release-lock
title: Release only your own lock
goal: |
  `job:lock` is held by whoever's ID it holds. Your ID is `worker-9`. Release the lock only if it is still yours, in one atomic command. Then do the same for `report:lock`, which also claims to be yours: it must be released too if it is.
setup: |
  redis-cli SET job:lock worker-4 >/dev/null
  redis-cli SET report:lock worker-9 >/dev/null
hints:
  - '`DELEX key IFEQ worker-9` deletes only when the value matches.'
checks:
  - name: job:lock, held by worker-4, is still there
    run: redis-cli --raw GET job:lock
    expect: worker-4
  - name: report:lock is released
    run: redis-cli --raw EXISTS report:lock
    expect: "0"
solution: |
  redis-cli DELEX job:lock IFEQ worker-9
  redis-cli DELEX report:lock IFEQ worker-9
```
