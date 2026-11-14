---
id: how-expiry-works
title: How expiry works
summary: "Redis removes expired keys two ways: lazily, when a command touches one, and actively, in a background cycle that samples keys with a TTL ten times a second. Turn the active cycle off to watch lazy expiry alone, read the expire statistics in INFO, and see how hz and active-expire-effort trade CPU for memory."
minutes: 35
objectives:
  - Explain lazy expiry, and show that an expired key still uses memory until something touches it
  - Explain the active expire cycle's sampling and its 25% rule
  - Read `expired_keys`, `expired_keys_active`, `expired_stale_perc` and `expire_cycle_cpu_milliseconds`
  - Say what `hz` and `active-expire-effort` change
  - Explain why a key's expiry is exact for readers even when its memory is freed later
sources:
  - title: "EXPIRE: how Redis expires keys"
    url: https://redis.io/docs/latest/commands/expire/
  - title: "INFO"
    url: https://redis.io/docs/latest/commands/info/
---

## Two ways a key goes

An expired key has to be deleted by someone, and Redis does it two ways at once:

- **Lazily.** Every command that looks up a key first checks its expiry. If it has passed, the key is deleted right there, and the command sees no key. That is why a reader never sees an expired value.
- **Actively.** Keys nobody reads would stay in memory for ever on lazy expiry alone, so a background cycle also hunts for expired keys, sampling those with a TTL.

The docs describe both on the [EXPIRE](https://redis.io/docs/latest/commands/expire/) page, under "How Redis expires keys".

## Lazy expiry on its own

`DEBUG SET-ACTIVE-EXPIRE 0` turns the active cycle off, which nobody does in production but which shows lazy expiry alone. Use a server of your own:

```console runnable
$ rlab server 6399
server 6399

$ redis-cli -p 6399 DEBUG SET-ACTIVE-EXPIRE 0
OK

$ redis-cli -p 6399 DEBUG POPULATE 10000 tmp 10
OK

$ for i in $(seq 0 9999); do echo "PEXPIRE tmp:$i 100"; done | redis-cli -p 6399 --pipe > /dev/null

$ until [ "$(redis-cli -p 6399 PTTL tmp:0)" -le 0 ]; do sleep 0.05; done

$ redis-cli -p 6399 DBSIZE
(integer) 9999

$ redis-cli -p 6399 GET tmp:5
(nil)

$ redis-cli -p 6399 DBSIZE
(integer) 9998
```

`DEBUG POPULATE` made 10,000 keys, and each got a 100 ms TTL. After they had all expired, `DBSIZE` still counted 9,999: only one had been deleted, `tmp:0`, because the wait loop's own `PTTL` looked it up and found it expired. Nothing had touched the others, and the cycle was off. `GET tmp:5` found that one expired, deleted it and returned nil, and `DBSIZE` dropped by one more. Every expired key was invisible to commands the whole time, but its memory was still in use.

## The active cycle

Turn the cycle back on and watch it clean up:

```console runnable
$ redis-cli -p 6399 DEBUG SET-ACTIVE-EXPIRE 1
OK

$ until [ "$(redis-cli -p 6399 DBSIZE)" -eq 0 ]; do sleep 0.1; done

$ redis-cli -p 6399 INFO stats | grep -E '^(expired_keys|expired_keys_active|expired_stale_perc|expire_cycle_cpu_milliseconds):'
expired_keys:10000
expired_keys_active:9998
expired_stale_perc:9.75
expire_cycle_cpu_milliseconds:5
```

The cycle runs `hz` times a second, 10 by default. Each run, for each database:

1. It samples 20 keys from those that have a TTL.
2. It deletes the ones that have expired.
3. If more than 25% of the sample was expired, it repeats at once, because there are probably many more.
4. It stops when fewer than 25% were expired, or when it has used its time budget, about 25% of one CPU.

The figures add up: 10,000 keys expired, 9,998 of them removed by the cycle and the 2 others lazily, by the `PTTL` and the `GET`. The result is a bound, not a guarantee: at any moment, about a quarter of the keys with a TTL may be expired and still in memory, and on a server with few expired keys the cycle costs almost nothing. The statistics:

- **`expired_keys`**: keys removed by expiry, lazily or actively.
- **`expired_keys_active`**: those removed by the active cycle (8.x).
- **`expired_stale_perc`**: the cycle's estimate of what share of keys with a TTL are expired but not yet removed.
- **`expire_cycle_cpu_milliseconds`**: CPU time spent in the cycle.

A rising `expired_stale_perc` means the cycle is not keeping up: memory is going to keys nobody can read.

## Tuning: hz and active-expire-effort

```console runnable
$ redis-cli CONFIG GET hz active-expire-effort dynamic-hz
1) "active-expire-effort"
2) "1"
3) "hz"
4) "10"
5) "dynamic-hz"
6) "yes"
```

- **`hz`** (default 10, at most 500) is how often background tasks run, the expire cycle among them. Higher means expired keys go sooner, for more CPU.
- **`dynamic-hz`** (on) raises `hz` automatically when many clients are connected.
- **`active-expire-effort`** (1 to 10, default 1) makes the cycle sample more keys, accept a lower share of stale keys, and use more CPU. A server with many short-lived keys and tight memory raises it.

Raise them only when `expired_stale_perc` stays high and memory matters more than CPU.

## Exact for readers

The cycle is approximate, but expiry is exact for anyone reading: a key is never returned after its expiry moment, because every lookup checks first. What is approximate is only when its **memory** is returned. The precision of the expiry itself is a millisecond or better: Redis stores the expiry as an absolute Unix time in milliseconds.

```mistakes
- **Expecting memory to drop the moment keys expire.** Lazy expiry frees a key when it is touched, and the cycle frees about three quarters of the rest within moments.
- **Counting on `DBSIZE` to exclude expired keys.** It counts keys not yet removed.
- **Leaving `DEBUG SET-ACTIVE-EXPIRE 0` on.** Without the cycle, unread expired keys stay in memory for ever.
- **Raising `hz` to fix slow expiry without checking `expired_stale_perc`.** Measure first; it costs CPU on every run.
```

## Practice

```quiz
id: hew-lazy
question: A key expired a minute ago and nothing has touched it. Can a client read its value?
options:
  - Yes, until the active cycle deletes it
  - text: No; every lookup checks the expiry first and deletes it if it has passed
    correct: true
  - Only with GETEX
  - Only on a replica
explain: Expiry is exact for readers; only the freeing of memory is delayed.
```

```quiz
id: hew-cycle
question: Each active cycle samples 20 keys with a TTL. When does it repeat at once?
options:
  - Always
  - text: When more than 25% of the sample had expired
    correct: true
  - When fewer than 25% had expired
  - Never; it waits for the next tick
explain: A high share of expired keys means many more are probably waiting.
```

```task
id: hew-stats
title: Count what expired
goal: |
  On a server of your own on port 6440, create 100 keys `x:0` to `x:99`, each with a TTL of 200 milliseconds, wait until they are all gone without reading them, and write the server's `expired_keys` figure to `~/lab/expired.txt` as a bare number.
setup: |
  mkdir -p /home/learner/lab/r6440
  if ! redis-cli -p 6440 PING >/dev/null 2>&1; then
    redis-server --port 6440 --daemonize yes --dir /home/learner/lab/r6440 --save "" --appendonly no --logfile /home/learner/lab/r6440/log --pidfile /home/learner/lab/r6440/pid
    i=0; until redis-cli -p 6440 PING >/dev/null 2>&1 || [ $i -ge 50 ]; do i=$((i+1)); sleep 0.1; done
  fi
  redis-cli -p 6440 FLUSHALL >/dev/null
  redis-cli -p 6440 CONFIG RESETSTAT >/dev/null
hints:
  - "`for i in $(seq 0 99); do echo \"SET x:$i v PX 200\"; done | redis-cli -p 6440 --pipe`"
  - 'Wait with `until [ "$(redis-cli -p 6440 DBSIZE)" -eq 0 ]; do sleep 0.1; done`.'
  - "`redis-cli -p 6440 INFO stats | grep '^expired_keys:' | cut -d: -f2 | tr -d '\\r'`"
checks:
  - name: the server has no keys left
    run: |
      i=0; while [ "$(redis-cli -p 6440 --raw DBSIZE)" != 0 ] && [ $i -lt 100 ]; do i=$((i+1)); sleep 0.1; done
      redis-cli -p 6440 --raw DBSIZE
    expect: "0"
  - name: expired.txt says 100
    run: cat /home/learner/lab/expired.txt
    expect: "100"
solution: |
  for i in $(seq 0 99); do echo "SET x:$i v PX 200"; done | redis-cli -p 6440 --pipe
  until [ "$(redis-cli -p 6440 DBSIZE)" -eq 0 ]; do sleep 0.1; done
  redis-cli -p 6440 INFO stats | grep '^expired_keys:' | cut -d: -f2 | tr -d '\r' > ~/lab/expired.txt
```
