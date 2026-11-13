---
id: expiry-everywhere
title: Expiry in replicas, files and clocks
summary: "Expiry has to stay consistent beyond one server: how replicas hide expired keys but leave deleting them to the primary, how the AOF and replication record relative TTLs as absolute times, what loading a snapshot does with keys that expired while it sat on disk, and what a wrong clock does to all of it."
minutes: 30
objectives:
  - Explain why a replica does not delete expired keys itself, and what it returns for one
  - Say how EXPIRE is written to the AOF and to replicas, and why
  - Say what happens to expired keys when a snapshot is loaded on a primary and on a replica
  - Explain what a clock jump does to expiry, and why a server's clock matters
  - Name the expired event that keyspace notifications send
sources:
  - title: "EXPIRE: expires and replication"
    url: https://redis.io/docs/latest/commands/expire/
  - title: "Redis replication"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/replication/
---

## Replicas leave deleting to the primary

If each replica expired keys on its own clock, a replica and its primary could disagree about which keys exist. So replicas do not delete expired keys themselves. When a key expires on the primary, lazily or actively, the primary sends a `DEL` to its replicas, and they delete it then.

Between the moment the key expires and the arrival of that `DEL`, a read on the replica would find the key still in memory. Since 3.2 a replica checks the expiry on reads anyway, and returns no key, as the primary would. It just does not free the memory until the primary says so. `redis-cli --replica` shows the `DEL` arriving:

```console runnable
$ timeout 12 redis-cli --replica > ~/lab/expiry-repl.log 2>&1 &

$ until grep -q 'Logging commands' ~/lab/expiry-repl.log; do sleep 0.2; done

$ redis-cli SET gone soon PX 300
OK

$ until [ "$(redis-cli EXISTS gone)" = 0 ]; do sleep 0.1; done

$ until grep -q '"DEL"' ~/lab/expiry-repl.log; do sleep 0.1; done

$ grep -E '"(SET|DEL|PEXPIREAT)"' ~/lab/expiry-repl.log
"SET","gone","soon","PXAT","1794562436325"
"DEL","gone"
```

The replica received the `SET` with its expiry, as an absolute time, and then the `DEL` the primary sent when the key expired.

## Absolute times in the AOF and the stream

`EXPIRE k 60` means "60 seconds from now", and "now" is different on a replica reading the stream a moment later, or on a server replaying an AOF tomorrow. So the primary rewrites every relative TTL as an absolute one before it writes it to the AOF or sends it to replicas:

- `EXPIRE`, `PEXPIRE`, `SETEX` and `SET ... EX` become `PEXPIREAT` with a Unix time in milliseconds, or `SET ... PXAT`.

That is what the replication stream above showed: `PXAT` with a time, not `PX 300`. Replaying the AOF next week then gives the key the expiry it really had, which by then has passed.

## Loading a snapshot

When a primary loads an RDB file, keys whose expiry has passed are skipped: they never enter memory. A replica loading the snapshot its primary sent keeps them all, because the primary will send the `DEL`s. `redis-check-rdb` reports the counts, as the special-modes lesson showed: `expires` is how many keys in the file have a TTL, and `already expired` how many had passed when the file was checked.

## Clocks

Expiry times are absolute Unix times, so the server's clock is part of the data:

- If the clock jumps **forward**, keys expire early: everything with a TTL shorter than the jump is gone at once.
- If it jumps **backward**, keys live longer than intended.
- A snapshot moved to a machine whose clock is off expires its keys by that machine's clock.

Run servers with NTP, and expect the TTLs on a restored backup to be checked against the restoring machine's time. Redis measures elapsed time inside the server with a monotonic clock, which `INFO server` names (`monotonic_clock`), so timeouts and latency measurements are not fooled by jumps; only the expiry times, which are wall-clock moments, are.

## Expiry events

Keyspace notifications can publish an event when a key expires, which an application can listen for. The event fires when the key is actually removed, lazily or by the cycle, not at the expiry moment, so it can be late by as much as the active cycle allows. The keyspace-notifications module uses it.

```mistakes
- **Expecting a replica to free expired keys on its own.** It hides them from reads and waits for the primary's DEL.
- **Expecting the AOF to hold `EXPIRE k 60`.** It holds an absolute `PEXPIREAT`, so a replay never extends a key's life.
- **Restoring a backup on a machine with a wrong clock.** Keys expire by that clock.
- **Using expired events as an exact timer.** They fire when the key is removed, which can be later than its expiry.
```

## Practice

```quiz
id: everywhere-replica
question: A key has expired on the primary, but its DEL has not reached a replica yet. What does GET on the replica return?
options:
  - The old value
  - text: nil, because the replica checks expiry on reads, though it keeps the memory until the DEL
    correct: true
  - An error
  - It blocks until the DEL arrives
explain: Since 3.2 replicas hide logically expired keys from reads.
```

```quiz
id: everywhere-aof
question: How does EXPIRE k 60 appear in the AOF?
options:
  - As EXPIRE k 60
  - text: As PEXPIREAT k with an absolute time in milliseconds
    correct: true
  - It is not written
  - As a SET with EX
explain: Relative TTLs become absolute so a later replay does not extend the key's life.
```

```task
id: everywhere-absolute
title: Relative becomes absolute
goal: |
  Set `promo:flash` to `on` with a TTL of 600 seconds, then write its expiry moment in milliseconds, as the server stores it, to `~/lab/pxat.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - '`PEXPIRETIME` returns the absolute expiry in milliseconds.'
checks:
  - name: pxat.txt holds the key's expiry time
    run: test "$(cat /home/learner/lab/pxat.txt)" = "$(redis-cli --raw PEXPIRETIME promo:flash)" && echo matches
    expect: matches
  - name: it is about 600 seconds from now
    run: |
      now=$(redis-cli --raw TIME | head -1); at=$(cat /home/learner/lab/pxat.txt)
      d=$(( at / 1000 - now )); [ "$d" -gt 500 ] && [ "$d" -le 600 ] && echo ok || echo "$d seconds"
    expect: ok
solution: |
  redis-cli SET promo:flash on EX 600
  redis-cli --raw PEXPIRETIME promo:flash > ~/lab/pxat.txt
```
