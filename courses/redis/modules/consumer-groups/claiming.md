---
id: claiming
title: Claiming stalled entries
summary: "When a consumer dies, its pending entries wait for ever unless another takes them. XCLAIM takes named entries that have been idle long enough, with IDLE, TIME, RETRYCOUNT, FORCE, JUSTID and LASTID; XAUTOCLAIM scans the PEL with a cursor and takes whatever is idle. Build a reaper and know when XREADGROUP CLAIM replaces it."
minutes: 35
objectives:
  - Take named pending entries with `XCLAIM` and a minimum idle time
  - Use `XCLAIM`'s `IDLE`, `TIME`, `RETRYCOUNT`, `FORCE`, `JUSTID` and `LASTID`
  - Take idle entries in batches with `XAUTOCLAIM` and its cursor
  - Say what happens to entries that were deleted from the stream
  - Choose between a reaper with XAUTOCLAIM and XREADGROUP's CLAIM
sources:
  - title: "XCLAIM"
    url: https://redis.io/docs/latest/commands/xclaim/
  - title: "XAUTOCLAIM"
    url: https://redis.io/docs/latest/commands/xautoclaim/
---

## A stalled consumer

```console runnable
$ for i in 1 2 3 4; do redis-cli XADD q $i-0 job j$i > /dev/null; done

$ redis-cli XGROUP CREATE q g 0
OK

$ redis-cli XREADGROUP GROUP g crashed COUNT 4 STREAMS q '>' > /dev/null

$ redis-cli XPENDING q g
1) (integer) 4
2) "1-0"
3) "4-0"
4) 1) 1) "crashed"
      2) "4"
```

The consumer `crashed` took four entries and will never acknowledge them. They stay pending until another consumer claims them.

## XCLAIM

`XCLAIM key group consumer min-idle-time id [id ...]` moves named entries to `consumer`, but only those idle at least `min-idle-time` milliseconds. The minimum is the guard: two reapers that both see an entry as stalled cannot both claim it, because the first claim resets its idle time.

```console runnable
$ redis-cli XCLAIM q g rescuer 0 1-0 2-0
1) 1) "1-0"
   2) 1) "job"
      2) "j1"
2) 1) "2-0"
   2) 1) "job"
      2) "j2"

$ redis-cli XCLAIM q g other 60000 1-0
(empty array)

$ redis-cli XPENDING q g - + 10
1) 1) "1-0"
   2) "rescuer"
   3) (integer) 4
   4) (integer) 2
2) 1) "2-0"
   2) "rescuer"
   3) (integer) 4
   4) (integer) 2
3) 1) "3-0"
   2) "crashed"
   3) (integer) 7
   4) (integer) 1
4) 1) "4-0"
   2) "crashed"
   3) (integer) 7
   4) (integer) 1
```

The first returned the claimed entries with their fields; the second claimed nothing, because 1-0 had just been claimed and was not idle for 60 seconds. Each claim adds one to the delivery count. The options:

- **`JUSTID`**: return only the IDs, and do not raise the delivery count.
- **`IDLE ms`** or **`TIME unix-ms`**: set the entry's idle time explicitly.
- **`RETRYCOUNT n`**: set the delivery count.
- **`FORCE`**: create the PEL entry even if the ID is not pending, for rebuilding a PEL.
- **`LASTID id`**: also move the group's last-delivered ID, used by replication.

```console runnable
$ redis-cli XCLAIM q g rescuer 0 3-0 JUSTID
1) "3-0"
```

## XAUTOCLAIM

A reaper does not know the IDs in advance. `XAUTOCLAIM key group consumer min-idle-time start [COUNT n] [JUSTID]` (6.2) scans the PEL from `start` and claims up to `n` entries idle long enough:

```console runnable
$ redis-cli XAUTOCLAIM q g reaper 0 0-0 COUNT 2
1) "3-0"
2) 1) 1) "1-0"
      2) 1) "job"
         2) "j1"
   2) 1) "2-0"
      2) 1) "job"
         2) "j2"
3) (empty array)

$ redis-cli XAUTOCLAIM q g reaper 0 0-0 COUNT 10 JUSTID
1) "0-0"
2) 1) "1-0"
   2) "2-0"
   3) "3-0"
   4) "4-0"
3) (empty array)
```

The reply is three things: a **cursor** to pass as the next `start`, the claimed entries, and the IDs of pending entries that **no longer exist in the stream**. Those are removed from the PEL, because there is nothing left to process. When the cursor is `0-0`, the scan is complete.

A reaper runs `XAUTOCLAIM` with a minimum idle time above the longest normal processing time, every few seconds, until the cursor comes back `0-0`.

## Or CLAIM in the read

Redis 8.4 folded this into `XREADGROUP ... CLAIM min-idle-ms ... >`, shown in the reading lesson: each worker picks up stalled entries as part of its normal read, and no separate reaper is needed. `XAUTOCLAIM` is still the tool when you want one process to decide, for example to send entries with high delivery counts to a dead-letter stream before anyone retries them.

```mistakes
- **Claiming with a min-idle-time of 0 in production.** It takes entries other workers are still processing.
- **Ignoring the third part of XAUTOCLAIM's reply.** Those entries were deleted from the stream and are gone from the PEL.
- **Stopping XAUTOCLAIM before the cursor is 0-0.** The PEL may hold more stalled entries.
- **Expecting JUSTID claims to raise the delivery count.** They do not.
```

## Practice

```quiz
id: cl-guard
question: Why does XCLAIM take a min-idle-time?
options:
  - To delay the claim
  - text: So an entry being processed, or just claimed by another reaper, is not taken
    correct: true
  - It sets a TTL
  - It is ignored
explain: A claim resets the idle time, so a second reaper's claim fails.
```

```quiz
id: cl-cursor
question: When is an XAUTOCLAIM scan complete?
options:
  - When it claims nothing
  - text: When the returned cursor is 0-0
    correct: true
  - After one call
  - When COUNT entries are claimed
explain: Pass each cursor as the next start until 0-0.
```

```task
id: cl-rescue
title: Rescue a dead worker's jobs
goal: |
  In group `g` of stream `jobs:img`, the consumer `dead` holds three pending entries. Move all of them to the consumer `alive` with XAUTOCLAIM, so `alive` holds all three.
setup: |
  redis-cli DEL jobs:img >/dev/null
  for i in 1 2 3; do redis-cli XADD jobs:img $i-0 j $i >/dev/null; done
  redis-cli XGROUP CREATE jobs:img g 0 >/dev/null
  redis-cli XREADGROUP GROUP g dead COUNT 3 STREAMS jobs:img '>' >/dev/null
hints:
  - '`XAUTOCLAIM jobs:img g alive 0 0-0 COUNT 10`'
checks:
  - name: alive holds three pending entries
    run: redis-cli --raw XPENDING jobs:img g - + 10 alive | grep -c '^alive$'
    expect: "3"
  - name: dead holds none
    run: redis-cli --raw XPENDING jobs:img g - + 10 dead | grep -c '^dead$'
    expect: "0"
solution: |
  redis-cli XAUTOCLAIM jobs:img g alive 0 0-0 COUNT 10
```
