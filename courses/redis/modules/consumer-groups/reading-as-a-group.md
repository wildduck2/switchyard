---
id: reading-as-a-group
title: Reading as a group
summary: "XREADGROUP delivers new entries to one consumer of a group with the special ID >, re-reads a consumer's own pending entries with 0, waits with BLOCK, skips the pending list with NOACK, and since 8.4 picks up idle and released entries itself with CLAIM. Share a backlog between two workers and watch the group divide it."
minutes: 35
objectives:
  - Read new entries for a consumer with `XREADGROUP ... STREAMS key >`
  - Re-read a consumer's own pending entries with an ID such as `0`
  - Wait with `BLOCK`, and cap with `COUNT`, `MAXCOUNT` and `MAXSIZE`
  - Skip acknowledgement with `NOACK`, and say what it costs
  - Take over idle or released entries in the same read with `CLAIM` (8.4)
sources:
  - title: "XREADGROUP"
    url: https://redis.io/docs/latest/commands/xreadgroup/
  - title: "What's new in Redis 8.4"
    url: https://redis.io/docs/latest/develop/whats-new/8-4/
---

## > : new entries

`XREADGROUP GROUP group consumer [COUNT n] STREAMS key >` delivers entries the group has not delivered yet, to this consumer, and adds them to the PEL as this consumer's:

```console runnable
$ for i in 1 2 3 4 5; do redis-cli XADD jobs $i-0 task t$i > /dev/null; done

$ redis-cli XGROUP CREATE jobs workers 0
OK

$ redis-cli XREADGROUP GROUP workers alice COUNT 2 STREAMS jobs '>'
1) 1) "jobs"
   2) 1) 1) "1-0"
         2) 1) "task"
            2) "t1"
      2) 1) "2-0"
         2) 1) "task"
            2) "t2"

$ redis-cli XREADGROUP GROUP workers bob COUNT 2 STREAMS jobs '>'
1) 1) "jobs"
   2) 1) 1) "3-0"
         2) 1) "task"
            2) "t3"
      2) 1) "4-0"
         2) 1) "task"
            2) "t4"

$ redis-cli XREADGROUP GROUP workers alice COUNT 2 STREAMS jobs '>'
1) 1) "jobs"
   2) 1) 1) "5-0"
         2) 1) "task"
            2) "t5"
```

Alice got t1 and t2, Bob t3 and t4, Alice then t5: the group divided the backlog. `>` needs quotes in the shell, where it would redirect output. `XREADGROUP` is a write command, because it changes the group's state, so it runs on primaries only.

## 0 : my pending entries

Any other ID returns **this consumer's own pending entries** after that ID: entries it was given and has not acknowledged. A worker starting up reads its history first, to finish what it was doing when it last stopped:

```console runnable
$ redis-cli XREADGROUP GROUP workers alice STREAMS jobs 0
1) 1) "jobs"
   2) 1) 1) "1-0"
         2) 1) "task"
            2) "t1"
      2) 1) "2-0"
         2) 1) "task"
            2) "t2"
      3) 1) "5-0"
         2) 1) "task"
            2) "t5"

$ redis-cli XACK jobs workers 1-0
(integer) 1

$ redis-cli XREADGROUP GROUP workers alice STREAMS jobs 0
1) 1) "jobs"
   2) 1) 1) "2-0"
         2) 1) "task"
            2) "t2"
      2) 1) "5-0"
         2) 1) "task"
            2) "t5"
```

After `XACK` of t1, Alice's history holds t2 and t5. When a consumer's history comes back empty, it switches to `>`.

## BLOCK and the caps

`BLOCK ms` waits for new entries when there are none, as with `XREAD`, and only with `>`. `COUNT` caps the entries per stream, and the 8.10 `MAXCOUNT` and `MAXSIZE` cap the whole reply:

```console runnable
$ redis-cli XREADGROUP GROUP workers bob BLOCK 200 COUNT 10 STREAMS jobs '>'
(nil)
```

Nothing new was left, so Bob waited 200 ms and got nil. Unlike `XREAD`, a new entry wakes **one** waiting consumer of the group, not all of them.

## NOACK

`NOACK` delivers entries without adding them to the PEL, as if acknowledged at once. It suits work where losing an entry on a crash is acceptable and the acknowledgement round trip is not, such as metrics. Without the PEL there is nothing to recover.

## CLAIM: picking up stalled work (8.4)

A consumer that crashes leaves its entries pending for ever. The classic fix is a separate claim step, the topic of the claiming lesson. Redis 8.4 added **`CLAIM min-idle-ms`** to `XREADGROUP`: with `>`, the read first takes pending entries that have been idle at least that long, or that were released with `XNACK`, then returns new entries:

```console runnable
$ redis-cli XREADGROUP GROUP workers carol CLAIM 0 COUNT 5 STREAMS jobs '>'
1) 1) "jobs"
   2) 1) 1) "3-0"
         2) 1) "task"
            2) "t3"
         3) (integer) 264
         4) (integer) 1
      2) 1) "4-0"
         2) 1) "task"
            2) "t4"
         3) (integer) 264
         4) (integer) 1
      3) 1) "2-0"
         2) 1) "task"
            2) "t2"
         3) (integer) 244
         4) (integer) 3
      4) 1) "5-0"
         2) 1) "task"
            2) "t5"
         3) (integer) 244
         4) (integer) 3
```

Carol took over Alice's and Bob's pending entries, everything idle for 0 ms or more. Claimed entries come back with two extra values after their fields: how long they had been idle, in milliseconds, and how many times they have been delivered. Alice's t2 and t5 show 3, because each time Alice re-read her history with `0` counted as a delivery. A real worker uses a minimum idle time well above its normal processing time, such as 60000, so it never steals work another worker is still doing.

```mistakes
- **Forgetting to quote >.** The shell reads it as a redirect.
- **Reading only with > after a restart.** The consumer's own pending entries are never delivered again with >; read with 0 first.
- **Using NOACK for work that must not be lost.** Nothing is pending to recover.
- **Using CLAIM with a tiny idle time in production.** It takes entries other workers are still processing.
- **Sending XREADGROUP to a replica.** It writes group state and runs on the primary.
```

## Practice

```quiz
id: rag-gt
question: What does > mean in XREADGROUP?
options:
  - Entries newer than the stream's last ID
  - text: Entries the group has not delivered to anyone yet
    correct: true
  - This consumer's pending entries
  - The newest entry
explain: Any other ID reads the consumer's own pending entries.
```

```quiz
id: rag-zero
question: A worker restarts. What should its first XREADGROUP read?
options:
  - text: Its own pending entries, with ID 0, before switching to >
    correct: true
  - Only new entries, with >
  - Everything with XRANGE
  - Nothing until another worker acknowledges
explain: Entries it was given before stopping are never delivered again with >.
```

```task
id: rag-share
title: Split the backlog
goal: |
  The stream `tasks` has six entries and a group `team` created at 0. Read three entries as the consumer `w1` and the rest as `w2`, then acknowledge everything `w1` received.
setup: |
  redis-cli DEL tasks >/dev/null
  for i in 1 2 3 4 5 6; do redis-cli XADD tasks $i-0 t $i >/dev/null; done
  redis-cli XGROUP CREATE tasks team 0 >/dev/null
hints:
  - "`XREADGROUP GROUP team w1 COUNT 3 STREAMS tasks '>'`"
  - '`XACK tasks team 1-0 2-0 3-0`'
checks:
  - name: three pending, all w2's
    run: redis-cli --raw XPENDING tasks team | head -1; redis-cli --raw XPENDING tasks team - + 10 | grep -c '^w2$'
    expect: |
      3
      3
  - name: nothing left to deliver
    run: redis-cli --raw XINFO GROUPS tasks | grep -A1 -x lag | tail -1
    expect: "0"
solution: |
  redis-cli XREADGROUP GROUP team w1 COUNT 3 STREAMS tasks '>'
  redis-cli XREADGROUP GROUP team w2 COUNT 10 STREAMS tasks '>'
  redis-cli XACK tasks team 1-0 2-0 3-0
```
