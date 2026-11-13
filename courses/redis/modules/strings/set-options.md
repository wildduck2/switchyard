---
id: set-options
title: SET's options, and GETEX
summary: "SET does far more than store a value: NX and XX make it conditional on the key, IFEQ, IFNE, IFDEQ and IFDNE on the value, GET returns the old value, and EX, PX, EXAT, PXAT and KEEPTTL set or keep an expiry. GETEX reads a value and changes its expiry in the same step."
minutes: 35
objectives:
  - Make `SET` conditional on the key with `NX` and `XX`
  - Make it conditional on the current value with `IFEQ`, `IFNE`, `IFDEQ` and `IFDNE` (8.4)
  - Return the old value with `GET`, and read what `SET` returns in each case
  - Set an expiry with `EX`, `PX`, `EXAT` and `PXAT`, and keep one with `KEEPTTL`
  - Read and change an expiry in one step with `GETEX`, including `PERSIST`
sources:
  - title: "SET"
    url: https://redis.io/docs/latest/commands/set/
  - title: "GETEX"
    url: https://redis.io/docs/latest/commands/getex/
---

## Conditional on the key: NX and XX

`NX` sets only if the key does **not** exist, and `XX` only if it **does**. When the condition fails, `SET` returns nil instead of `OK` and changes nothing:

```console runnable
$ redis-cli SET seat:14A alice NX
OK

$ redis-cli SET seat:14A bob NX
(nil)

$ redis-cli GET seat:14A
"alice"

$ redis-cli SET seat:99Z carol XX
(nil)

$ redis-cli SET seat:14A dave XX
OK
```

The first booking won the seat; the second, also `NX`, got nil. `XX` refused to create `seat:99Z`, and it changed `seat:14A` because it existed. `NX` is the basis of every lock and every "first writer wins" pattern.

## Conditional on the value: IFEQ, IFNE, IFDEQ, IFDNE

Redis 8.4 added conditions on the **current value**, which make `SET` a compare-and-set:

```console runnable
$ redis-cli SET doc:status draft
OK

$ redis-cli SET doc:status published IFEQ review
(nil)

$ redis-cli SET doc:status review IFEQ draft
OK

$ redis-cli GET doc:status
"review"

$ redis-cli SET doc:status archived IFNE published
OK
```

- **`IFEQ v`** sets only if the current value equals `v`. The move from draft to published failed because the status was not `review`; the move from draft to review worked.
- **`IFNE v`** sets only if the current value does not equal `v`.
- **`IFDEQ digest`** and **`IFDNE digest`** compare the value's `DIGEST` instead, so a client need not send a large value back to prove it has not changed.

A failed condition returns nil. These conditions are mutually exclusive with `NX` and `XX`. Before 8.4 the same took `WATCH` and a transaction, or a Lua script; both lessons come later and say when you still need them.

## GET: the old value

`GET` makes `SET` return the value it replaced, or nil if there was none. With a condition, it returns the old value even when the condition fails, which tells you why:

```console runnable
$ redis-cli SET counter:mode fast
OK

$ redis-cli SET counter:mode slow GET
"fast"

$ redis-cli SET counter:mode turbo NX GET
"slow"
```

The first `GET` returned `fast`, the old value. The second set nothing, because of `NX`, and still returned the current value, `slow`. This replaces `GETSET`.

## Expiry: EX, PX, EXAT, PXAT, KEEPTTL

`SET` can set the key's time to live in the same command:

```console runnable
$ redis-cli SET otp 482913 EX 300
OK

$ redis-cli TTL otp
(integer) 300

$ redis-cli SET otp 482913 PX 1500
OK

$ redis-cli PTTL otp
(integer) 1497

$ redis-cli SET otp 999999
OK

$ redis-cli TTL otp
(integer) -1
```

- **`EX seconds`** and **`PX milliseconds`** set a TTL relative to now.
- **`EXAT unix-seconds`** and **`PXAT unix-ms`** set an absolute expiry time.

A plain `SET` **removes** any expiry: the last command left `otp` with a TTL of -1, which means no expiry. That surprises people who update a cached value and find it never expires again. `KEEPTTL` keeps the existing TTL:

```console runnable
$ redis-cli SET cache:x v1 EX 600
OK

$ redis-cli SET cache:x v2 KEEPTTL
OK

$ redis-cli TTL cache:x
(integer) 600
```

## GETEX

`GETEX` reads a value and changes its expiry in one step, which suits a sliding session: each read pushes the expiry back:

```console runnable
$ redis-cli SET session:42 data EX 60
OK

$ redis-cli GETEX session:42 EX 1800
"data"

$ redis-cli TTL session:42
(integer) 1800

$ redis-cli GETEX session:42 PERSIST
"data"

$ redis-cli TTL session:42
(integer) -1
```

`GETEX` takes the same `EX`, `PX`, `EXAT` and `PXAT`, and `PERSIST` to remove the expiry. With no option it is a `GET`.

```mistakes
- **Updating a cached value with a plain SET.** It drops the TTL, and the key never expires. Use `KEEPTTL` or set the TTL again.
- **Reading a nil from `SET` as an error.** With `NX`, `XX` or `IF*`, nil means the condition failed and nothing changed.
- **Combining `NX` with `IFEQ`.** They are alternatives; the server refuses both together.
- **Using `GETSET` in new code.** `SET ... GET` replaces it and takes every other option.
- **Implementing a sliding session with GET then EXPIRE.** `GETEX` does both atomically.
```

## Practice

```quiz
id: setopt-nx-nil
question: SET seat:1 bob NX returns (nil). What happened?
options:
  - An error occurred
  - text: The key already existed, so nothing was set
    correct: true
  - The value was set to nil
  - The key was deleted
explain: NX sets only if the key is absent; nil means the condition failed.
```

```quiz
id: setopt-plain-set-ttl
question: cache:x has a TTL of 600. What is its TTL after SET cache:x v2?
options:
  - About 600
  - text: '-1, no expiry, because a plain SET removes it'
    correct: true
  - '0'
  - The key is deleted
explain: KEEPTTL keeps the TTL; without it SET clears it.
```

```quiz
id: setopt-ifeq
question: status is draft. Which command moves it to review only if it is still draft?
options:
  - SET status review NX
  - SET status review XX
  - text: SET status review IFEQ draft
    correct: true
  - SET status review GET
explain: IFEQ compares the current value; NX and XX only test whether the key exists.
```

```task
id: setopt-book
title: First booking wins
goal: |
  Book `seat:22C` for `you` so that it is booked only if nobody has it, and expires after 120 seconds unless confirmed. Then book `seat:22D`, which someone already holds, the same way: it must stay theirs.
setup: |
  redis-cli DEL seat:22C >/dev/null
  redis-cli SET seat:22D someone-else >/dev/null
hints:
  - '`SET key value NX EX 120`'
checks:
  - name: seat:22C is yours with a TTL
    run: |
      redis-cli --raw GET seat:22C
      t=$(redis-cli --raw TTL seat:22C); [ "$t" -gt 0 ] && [ "$t" -le 120 ] && echo expires
    expect: |
      you
      expires
  - name: seat:22D is still someone else's, with no TTL
    run: redis-cli --raw GET seat:22D; redis-cli --raw TTL seat:22D
    expect: |
      someone-else
      -1
solution: |
  redis-cli SET seat:22C you NX EX 120
  redis-cli SET seat:22D you NX EX 120
```

```task
id: setopt-keepttl
title: Refresh a value, keep its expiry
goal: |
  `cache:rates` holds rates and expires in about an hour. Store the new value `v2` in it without changing its expiry.
setup: |
  redis-cli SET cache:rates v1 EX 3600 >/dev/null
hints:
  - '`KEEPTTL` keeps the existing TTL.'
checks:
  - name: cache:rates holds v2
    run: redis-cli --raw GET cache:rates
    expect: v2
  - name: it still expires within the hour
    run: t=$(redis-cli --raw TTL cache:rates); [ "$t" -gt 3000 ] && [ "$t" -le 3600 ] && echo kept || echo "TTL is $t"
    expect: kept
solution: |
  redis-cli SET cache:rates v2 KEEPTTL
```
