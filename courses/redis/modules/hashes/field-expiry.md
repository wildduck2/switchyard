---
id: field-expiry
title: Field expiry
summary: "Since 7.4 a single hash field can expire on its own: HEXPIRE, HPEXPIRE, HEXPIREAT and HPEXPIREAT set it, HTTL, HPTTL, HEXPIRETIME and HPEXPIRETIME read it, HPERSIST removes it. Redis 8.0 added HSETEX, HGETEX and HGETDEL to set, read and delete fields with their expiry in one step. Learn the per-field reply codes, which are different from the key-level ones."
minutes: 40
objectives:
  - Give fields a TTL with `HEXPIRE`, `HPEXPIRE`, `HEXPIREAT` and `HPEXPIREAT`, with `NX`, `XX`, `GT` and `LT`
  - Read per-field TTLs with `HTTL`, `HPTTL`, `HEXPIRETIME` and `HPEXPIRETIME`, and remove them with `HPERSIST`
  - Read each per-field reply code
  - Set fields and their expiry in one step with `HSETEX`, with `FNX` and `FXX`
  - Read fields while changing their expiry with `HGETEX`, and read and delete with `HGETDEL`
sources:
  - title: "Redis hashes: field expiration"
    url: https://redis.io/docs/latest/develop/data-types/hashes/
  - title: "HEXPIRE"
    url: https://redis.io/docs/latest/commands/hexpire/
  - title: "HSETEX"
    url: https://redis.io/docs/latest/commands/hsetex/
  - title: "HGETEX"
    url: https://redis.io/docs/latest/commands/hgetex/
  - title: "HGETDEL"
    url: https://redis.io/docs/latest/commands/hgetdel/
---

## Why fields expire

A session hash may hold a long-lived user ID and a short-lived one-time token. Before 7.4 the only expiry was the whole key's, so the token needed a key of its own. Now each field can have its own TTL, and an expired field disappears from the hash as if `HDEL` had removed it.

## Setting a field's TTL

The field commands mirror the key commands, and all take a list of fields after `FIELDS numfields`:

```console runnable
$ redis-cli HSET sess:1 user user:3 csrf k9x2 cart 4
(integer) 3

$ redis-cli HEXPIRE sess:1 60 FIELDS 2 csrf nosuch
1) (integer) 1
2) (integer) -2

$ redis-cli HEXPIRE sess:1 30 GT FIELDS 1 csrf
1) (integer) 0

$ redis-cli HPEXPIRE sess:1 1500 FIELDS 1 cart
1) (integer) 1

$ redis-cli HEXPIREAT sess:1 1900000000 FIELDS 1 user
1) (integer) 1
```

Each command returns **one code per field**:

- **1**: the expiry was set.
- **0**: a condition (`NX`, `XX`, `GT`, `LT`) was not met.
- **2**: the field was deleted at once, because the time was 0 or in the past.
- **-2**: no such field, or no such key.

`nosuch` got -2, and `GT 30` got 0 because 30 is earlier than 60. `HPEXPIRE` takes milliseconds and `HEXPIREAT` and `HPEXPIREAT` absolute Unix times.

## Reading and removing

```console runnable
$ redis-cli HTTL sess:1 FIELDS 3 csrf user nosuch
1) (integer) 60
2) (integer) 105436947
3) (integer) -2

$ redis-cli HPTTL sess:1 FIELDS 1 csrf
1) (integer) 59993

$ redis-cli HEXPIRETIME sess:1 FIELDS 1 user
1) (integer) 1900000000

$ redis-cli HPERSIST sess:1 FIELDS 2 user csrf
1) (integer) 1
2) (integer) 1

$ redis-cli HTTL sess:1 FIELDS 2 user csrf
1) (integer) -1
2) (integer) -1
```

The read commands return -1 for a field with no TTL and -2 for a missing field, like `TTL`. `HPERSIST` returns 1 where it removed a TTL and -1 where there was none.

Wait for `cart` to expire, and see it gone:

```console runnable
$ until [ "$(redis-cli HEXISTS sess:1 cart)" = 0 ]; do sleep 0.1; done

$ redis-cli HGETALL sess:1
1) "user"
2) "user:3"
3) "csrf"
4) "k9x2"

$ redis-cli INFO keyspace | grep db0
db0:keys=3208,expires=0,avg_ttl=0,subexpiry=0
```

`cart` vanished on its own. In `INFO keyspace`, `subexpiry` counts the hashes that have fields with a TTL; it is 0 now, because `cart` is gone and the other two TTLs were removed by `HPERSIST`. Expired fields are removed lazily and by an active cycle, as keys are.

## HSETEX: set and expire in one step

`HSETEX` (8.0) sets fields and their expiry together, with a condition on the fields:

```console runnable
$ redis-cli HSETEX sess:2 EX 120 FIELDS 2 otp 4821 tries 0
(integer) 1

$ redis-cli HSETEX sess:2 FNX EX 120 FIELDS 1 otp 9999
(integer) 0

$ redis-cli HSETEX sess:2 FXX KEEPTTL FIELDS 1 tries 1
(integer) 1

$ redis-cli HTTL sess:2 FIELDS 2 otp tries
1) (integer) 120
2) (integer) 120
```

- **`FNX`** sets only if **none** of the fields exists; **`FXX`** only if **all** exist. It returns 1 or 0 for the whole command.
- `EX`, `PX`, `EXAT`, `PXAT` set the TTL; **`KEEPTTL`** keeps each field's current one. Without any of them, the fields are set with no expiry.

## HGETEX and HGETDEL

`HGETEX` (8.0) reads fields and changes their expiry in the same step, and `PERSIST` removes it. `HGETDEL` reads fields and deletes them:

```console runnable
$ redis-cli HGETEX sess:2 EX 600 FIELDS 1 otp
1) "4821"

$ redis-cli HTTL sess:2 FIELDS 1 otp
1) (integer) 600

$ redis-cli HGETDEL sess:2 FIELDS 1 otp
1) "4821"

$ redis-cli HEXISTS sess:2 otp
(integer) 0
```

`HGETDEL` makes a one-time code inside a hash: whoever reads it first takes it. When the last field of a hash is deleted or expires, the key goes too.

## What changes and what does not

- `HSET` on a field with a TTL **removes** that field's TTL, as `SET` does for a key; `HSETEX ... KEEPTTL` keeps it.
- `HINCRBY` and `HINCRBYFLOAT` keep it.
- `RENAME` and `COPY` keep each field's TTL with the hash.
- A hash with field TTLs is stored in a different listpack variant, so it costs a little more memory, which the encodings lesson shows.

```mistakes
- **Reading HEXPIRE's reply as one number.** It returns a code per field.
- **Reading 2 as "two fields".** It means that field was deleted because the time was 0 or past.
- **Updating a field with `HSET` and expecting its TTL to stay.** HSET clears it; use `HSETEX ... KEEPTTL`.
- **Forgetting `FIELDS numfields`.** Every field-expiry command needs it before the field names.
- **Expecting `FNX` or `FXX` to apply per field.** They apply to the whole set of fields, all or none.
```

## Practice

```quiz
id: fe-codes
question: HEXPIRE h 0 FIELDS 1 a, where a exists. What does it return?
options:
  - '1'
  - text: '2, because the field was deleted at once'
    correct: true
  - '0'
  - '-2'
explain: A TTL of 0 or a past time deletes the field and returns 2.
```

```quiz
id: fe-hset-clears
question: Field f has a TTL. What happens to it after HSET h f new?
options:
  - text: The TTL is removed
    correct: true
  - The TTL is kept
  - The TTL is reset to its original duration
  - The command fails
explain: As with SET on a key; HSETEX ... KEEPTTL keeps it.
```

```quiz
id: fe-fnx
question: h has field a. What does HSETEX h FNX EX 60 FIELDS 2 a 1 b 2 do?
options:
  - Sets b only
  - text: Nothing, and returns 0, because FNX needs none of the fields to exist
    correct: true
  - Sets both
  - Fails with an error
explain: FNX and FXX apply to all the fields together.
```

```task
id: fe-session
title: A token that expires inside a session
goal: |
  Create the hash `sess:77` with `user` = `user:77`, which never expires, and `csrf` = `t0k3n`, which expires in 900 seconds. Use one command for both fields, then give only `csrf` its expiry.
setup: |
  redis-cli DEL sess:77 >/dev/null
hints:
  - '`HSET sess:77 user user:77 csrf t0k3n`, then `HEXPIRE sess:77 900 FIELDS 1 csrf`.'
checks:
  - name: both fields hold their values
    run: redis-cli --raw HMGET sess:77 user csrf
    expect: |
      user:77
      t0k3n
  - name: user has no TTL and csrf expires within 900 seconds
    run: |
      set -- $(redis-cli --raw HTTL sess:77 FIELDS 2 user csrf)
      [ "$1" = -1 ] && [ "$2" -gt 800 ] && [ "$2" -le 900 ] && echo right || echo "TTLs are $1 and $2"
    expect: right
solution: |
  redis-cli HSET sess:77 user user:77 csrf t0k3n
  redis-cli HEXPIRE sess:77 900 FIELDS 1 csrf
```

```task
id: fe-one-time
title: Use the code once
goal: |
  `login:42` holds a one-time code in the field `code`, which expires in a minute. Read it and delete it in one command, saving the code to `~/lab/code.txt`. The hash keeps its other field.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL login:42 >/dev/null
  redis-cli HSET login:42 user user:42 code 774411 >/dev/null
  redis-cli HEXPIRE login:42 60 FIELDS 1 code >/dev/null
hints:
  - '`HGETDEL login:42 FIELDS 1 code`'
checks:
  - name: code.txt holds the code
    run: cat /home/learner/lab/code.txt
    expect: "774411"
  - name: the code is gone and user remains
    run: redis-cli --raw HEXISTS login:42 code; redis-cli --raw HGET login:42 user
    expect: |
      0
      user:42
solution: |
  redis-cli --raw HGETDEL login:42 FIELDS 1 code > ~/lab/code.txt
```
