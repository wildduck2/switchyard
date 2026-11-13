---
id: reading-ttls
title: Reading TTLs
summary: "Read a key's time to live with TTL and PTTL, and its expiry moment with EXPIRETIME and PEXPIRETIME. Know the two special replies, -1 and -2, and why the remaining TTL you read is already slightly out of date."
minutes: 20
objectives:
  - Read the remaining time with `TTL` in seconds and `PTTL` in milliseconds
  - Read the absolute expiry time with `EXPIRETIME` and `PEXPIRETIME`
  - Tell -1 (no expiry) from -2 (no key)
  - Say why `TTL` rounds and why a stored moment is better than a duration for comparisons
sources:
  - title: "TTL"
    url: https://redis.io/docs/latest/commands/ttl/
  - title: "PTTL"
    url: https://redis.io/docs/latest/commands/pttl/
  - title: "EXPIRETIME"
    url: https://redis.io/docs/latest/commands/expiretime/
  - title: "PEXPIRETIME"
    url: https://redis.io/docs/latest/commands/pexpiretime/
---

## TTL and PTTL

`TTL` returns the seconds left, `PTTL` the milliseconds left:

```console runnable
$ redis-cli SET t v PX 90500
OK

$ redis-cli TTL t
(integer) 90

$ redis-cli PTTL t
(integer) 90497
```

`TTL` rounds to the nearest second, so 90,500 ms reads as 91 or 90 depending on the moment. When the difference matters, read `PTTL`.

## The special replies

```console runnable
$ redis-cli SET forever v
OK

$ redis-cli TTL forever
(integer) -1

$ redis-cli TTL nosuchkey
(integer) -2

$ redis-cli PTTL nosuchkey
(integer) -2
```

- **-1**: the key exists and has no expiry.
- **-2**: the key does not exist, or has just expired.

Before 2.8 both cases returned -1, which old client code may still assume.

## EXPIRETIME and PEXPIRETIME

`EXPIRETIME` (7.0) returns the moment the key expires, as a Unix time in seconds, and `PEXPIRETIME` in milliseconds:

```console runnable
$ redis-cli SET e v EXAT 1900000000
OK

$ redis-cli EXPIRETIME e
(integer) 1900000000

$ redis-cli PEXPIRETIME e
(integer) 1900000000000

$ redis-cli EXPIRETIME forever
(integer) -1

$ redis-cli EXPIRETIME nosuchkey
(integer) -2
```

The same -1 and -2 apply. A moment does not change as time passes, so it is the right thing to store or compare: "does this key expire after the end of the campaign?" is one comparison with `EXPIRETIME`, and a race with `TTL`.

## A TTL is already old

A `TTL` reply is true at the instant the server sent it. By the time the client reads it, a network round trip has passed, and the key may be closer to expiring than the number says. Code that does "if TTL is more than 1, then read the key" can still find the key gone. Read the value and handle nil instead.

```mistakes
- **Treating -1 and -2 as the same.** -1 means no expiry; -2 means no key.
- **Comparing `TTL` with a deadline.** It rounds and ages; compare `EXPIRETIME` or `PEXPIRETIME`.
- **Checking TTL before reading.** The key can expire between the two commands. Read and handle nil.
```

## Practice

```quiz
id: ttl-minus-two
question: TTL k returns -2. What does that mean?
options:
  - k has no expiry
  - text: k does not exist
    correct: true
  - k expires in 2 seconds
  - An error
explain: '-1 is a key with no expiry; -2 is a missing key.'
```

```quiz
id: ttl-expiretime
question: Why prefer EXPIRETIME to TTL when comparing with a deadline?
options:
  - It is faster
  - text: It is a fixed moment that does not change as time passes, and does not round
    correct: true
  - TTL is deprecated
  - EXPIRETIME works on missing keys
explain: TTL is a countdown that ages; EXPIRETIME is the expiry time itself.
```

```task
id: ttl-report
title: Three kinds of keys
goal: |
  Write the `TTL` of `k:none`, `k:missing` and `k:soon` to `~/lab/ttls.txt`, one per line in that order, then write `k:soon`'s `EXPIRETIME` as a fourth line.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL k:missing >/dev/null
  redis-cli SET k:none v >/dev/null
  redis-cli SET k:soon v EXAT 1950000000 >/dev/null
hints:
  - '`redis-cli --raw TTL key` prints the bare number.'
checks:
  - name: the first two lines are -1 and -2
    run: head -2 /home/learner/lab/ttls.txt
    expect: |
      -1
      -2
  - name: the third is a positive TTL and the fourth the expiry time
    run: f=/home/learner/lab/ttls.txt; [ "$(sed -n 3p $f)" -gt 0 ] && sed -n 4p $f
    expect: "1950000000"
solution: |
  for k in k:none k:missing k:soon; do redis-cli --raw TTL $k; done > ~/lab/ttls.txt
  redis-cli --raw EXPIRETIME k:soon >> ~/lab/ttls.txt
```
