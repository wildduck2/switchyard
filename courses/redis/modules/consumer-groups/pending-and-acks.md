---
id: pending-and-acks
title: Pending entries and acknowledgements
summary: "Every delivered entry waits in the group's pending entries list until a consumer acknowledges it with XACK. Read the PEL with XPENDING in its summary and extended forms, filter by idle time and consumer, and since 8.8 hand entries back with XNACK, choosing SILENT, FAIL or FATAL to decide what their delivery count says."
minutes: 35
objectives:
  - Acknowledge entries with `XACK`, and say what happens to unacknowledged ones
  - Read the PEL summary and details with `XPENDING`, filtered by `IDLE` and consumer
  - Read each pending entry's owner, idle time and delivery count
  - Release entries with `XNACK` (8.8), in `SILENT`, `FAIL` and `FATAL` mode, with `RETRYCOUNT` and `FORCE`
  - Spot a poison message by its delivery count
sources:
  - title: "XACK"
    url: https://redis.io/docs/latest/commands/xack/
  - title: "XPENDING"
    url: https://redis.io/docs/latest/commands/xpending/
  - title: "XNACK"
    url: https://redis.io/docs/latest/commands/xnack/
---

## XACK

`XACK key group id [id ...]` removes entries from the group's PEL and returns how many it removed. An entry not in the PEL, already acknowledged or never delivered, counts 0. The entry stays in the stream; acknowledging only tells the group it was handled.

```console runnable
$ for i in 1 2 3 4; do redis-cli XADD q $i-0 job j$i > /dev/null; done

$ redis-cli XGROUP CREATE q g 0
OK

$ redis-cli XREADGROUP GROUP g w1 COUNT 3 STREAMS q '>' > /dev/null

$ redis-cli XACK q g 1-0 99-0
(integer) 1

$ redis-cli XLEN q
(integer) 4
```

## XPENDING

With just the key and group, `XPENDING` summarises the PEL:

```console runnable
$ redis-cli XPENDING q g
1) (integer) 2
2) "2-0"
3) "3-0"
4) 1) 1) "w1"
      2) "2"
```

The count of pending entries, the smallest and largest pending IDs, and how many each consumer holds. With a range and a count it lists the entries:

```console runnable
$ redis-cli XPENDING q g - + 10
1) 1) "2-0"
   2) "w1"
   3) (integer) 14
   4) (integer) 1
2) 1) "3-0"
   2) "w1"
   3) (integer) 14
   4) (integer) 1
```

Each pending entry shows its **ID**, its **owner**, its **idle time** in milliseconds since it was last delivered, and its **delivery count**, how many times it has been delivered. `IDLE ms` keeps only entries idle at least that long, and a consumer name at the end keeps only that consumer's:

```console runnable
$ redis-cli XPENDING q g IDLE 0 - + 10 w1
1) 1) "2-0"
   2) "w1"
   3) (integer) 17
   4) (integer) 1
2) 1) "3-0"
   2) "w1"
   3) (integer) 17
   4) (integer) 1
```

The delivery count is how to find a **poison message**: an entry that makes every worker fail is redelivered again and again, and its count keeps climbing. A worker that sees a count above some limit, say 5, moves the entry to a dead-letter stream and acknowledges it, which the queues module builds.

## XNACK: handing entries back (8.8)

Before 8.8, a worker that could not handle an entry had two choices: acknowledge it and lose it, or leave it pending until someone claimed it after a timeout. `XNACK key group mode IDS n id ...` releases entries back to the group **without an owner**, so the next `XREADGROUP ... CLAIM` picks them up at once. The mode says what the delivery count should mean:

- **`SILENT`**: the delivery is undone, the count goes back down. For a worker shutting down cleanly: the entry did not fail.
- **`FAIL`**: the count stays. The entry failed this time and will be retried.
- **`FATAL`**: the count is set to the maximum, marking the entry as one that must not be retried.

```console runnable
$ redis-cli XNACK q g SILENT IDS 1 2-0
(integer) 1

$ redis-cli XNACK q g FAIL IDS 1 3-0
(integer) 1

$ redis-cli XPENDING q g - + 10
1) 1) "2-0"
   2) ""
   3) (integer) -1
   4) (integer) 0
2) 1) "3-0"
   2) ""
   3) (integer) -1
   4) (integer) 1
```

Both entries now have no owner and an idle time of -1. `2-0`'s count went back to 0, and `3-0`'s stayed at 1. `RETRYCOUNT n` sets the count to an exact value, and `FORCE` adds an entry to the PEL even if it is not there yet.

```console runnable
$ redis-cli XNACK q g FATAL IDS 1 3-0
(integer) 1

$ redis-cli XPENDING q g - + 10
1) 1) "2-0"
   2) ""
   3) (integer) -1
   4) (integer) 0
2) 1) "3-0"
   2) ""
   3) (integer) -1
   4) (integer) 9223372036854775807
```

`3-0` now has the largest possible delivery count, which any worker's poison check treats as dead.

```mistakes
- **Expecting XACK to delete the entry.** It only clears it from the PEL; trimming removes entries.
- **Never acknowledging.** The PEL grows for ever and every entry looks stuck.
- **Retrying a poison message for ever.** Check the delivery count and dead-letter it.
- **Using FAIL when shutting down.** SILENT undoes the delivery, so a clean stop does not look like a failure.
```

## Practice

```quiz
id: pa-count
question: An entry's delivery count in XPENDING is 7. What does that suggest?
options:
  - It was acknowledged 7 times
  - text: It has been delivered 7 times without being acknowledged, so it may be a poison message
    correct: true
  - It is 7 ms old
  - Seven consumers hold it
explain: Each delivery or claim raises the count.
```

```quiz
id: pa-silent
question: A worker is shutting down with an entry in hand. Which XNACK mode returns it without counting a failure?
options:
  - text: SILENT
    correct: true
  - FAIL
  - FATAL
  - FORCE
explain: SILENT undoes the delivery count.
```

```task
id: pa-ack
title: Acknowledge your work
goal: |
  In the group `g` of the stream `work`, the consumer `w1` holds four pending entries. It finished `1-0` and `3-0`. Acknowledge those two, and hand `4-0` back to the group as a failure, keeping its delivery count.
setup: |
  redis-cli DEL work >/dev/null
  for i in 1 2 3 4; do redis-cli XADD work $i-0 j $i >/dev/null; done
  redis-cli XGROUP CREATE work g 0 >/dev/null
  redis-cli XREADGROUP GROUP g w1 COUNT 4 STREAMS work '>' >/dev/null
hints:
  - '`XACK work g 1-0 3-0`'
  - '`XNACK work g FAIL IDS 1 4-0`'
checks:
  - name: two entries pending
    run: redis-cli --raw XPENDING work g | head -1
    expect: "2"
  - name: 2-0 is w1's and 4-0 has no owner but a count of 1
    run: 'redis-cli --raw XPENDING work g - + 10 | paste - - - - | awk ''{print $1, ($2 == "w1" ? "w1" : "none"), $NF}'''
    expect: |
      2-0 w1 1
      4-0 none 1
solution: |
  redis-cli XACK work g 1-0 3-0
  redis-cli XNACK work g FAIL IDS 1 4-0
```
