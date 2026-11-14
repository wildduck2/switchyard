---
id: deletion-policies
title: Deletion policies
summary: "Redis 8.2 gave stream deletion a say over consumer groups: KEEPREF leaves pending references alone, DELREF removes them from every group, and ACKED deletes only what every group has acknowledged. Use them with XDELEX, with XACKDEL to acknowledge and delete in one step, and with XADD and XTRIM to trim safely."
minutes: 35
objectives:
  - Name the policies `KEEPREF`, `DELREF` and `ACKED` and what each does to consumer groups
  - Delete with `XDELEX`, and read its per-ID reply codes
  - Acknowledge and delete in one command with `XACKDEL`
  - Trim only acknowledged entries with `XADD` and `XTRIM ... ACKED`
  - Choose a policy for a job queue and for an event log
sources:
  - title: "XDELEX"
    url: https://redis.io/docs/latest/commands/xdelex/
  - title: "XACKDEL"
    url: https://redis.io/docs/latest/commands/xackdel/
  - title: "What's new in Redis 8.2"
    url: https://redis.io/docs/latest/develop/whats-new/8-2/
---

## Three policies

When an entry is deleted or trimmed, what should happen to consumer groups that still reference it?

- **`KEEPREF`**: leave their pending entries alone. This is what `XDEL` and plain trimming always did, and it is the default.
- **`DELREF`**: also remove the entry from every group's PEL, so nothing dangles.
- **`ACKED`**: delete only if **every** group has acknowledged it; otherwise keep it.

## XDELEX

`XDELEX key [KEEPREF|DELREF|ACKED] IDS n id ...` (8.2) is `XDEL` with a policy, and it returns a code **per ID**:

- **1**: deleted.
- **2**: not deleted, because of `ACKED`: some group has not acknowledged it.
- **-1**: no such entry.

```console runnable
$ for i in 1 2 3 4 5; do redis-cli XADD q $i-0 job j$i > /dev/null; done

$ redis-cli XGROUP CREATE q g 0
OK

$ redis-cli XREADGROUP GROUP g c COUNT 3 STREAMS q '>' > /dev/null

$ redis-cli XACK q g 1-0
(integer) 1

$ redis-cli XDELEX q KEEPREF IDS 2 1-0 2-0
1) (integer) 1
2) (integer) 1

$ redis-cli XPENDING q g - + 10 | grep -E '^[0-9]+-'
2-0
3-0

$ redis-cli XDELEX q DELREF IDS 1 3-0
1) (integer) 1

$ redis-cli XPENDING q g - + 10 | grep -E '^[0-9]+-'
2-0

$ redis-cli XDELEX q ACKED IDS 3 4-0 5-0 99-0
1) (integer) 2
2) (integer) 2
3) (integer) 2
```

With `KEEPREF`, `2-0` was deleted and stayed in the PEL, dangling. With `DELREF`, `3-0` left the stream and the PEL together. With `ACKED`, `4-0` and `5-0` were kept, code 2, because group `g` has not even delivered them. `99-0` does not exist and still got 2: `ACKED` checks the groups first, and `g` has not been delivered up to `99-0`. On a stream with no groups, a missing ID gets -1 under every policy.

## XACKDEL: acknowledge and delete

A job queue on a stream wants each job gone once it is done. `XACKDEL key group [policy] IDS n id ...` acknowledges for the group and deletes in one step:

```console runnable
$ redis-cli XREADGROUP GROUP g c COUNT 10 STREAMS q '>' > /dev/null

$ redis-cli XACKDEL q g ACKED IDS 1 4-0
1) (integer) 1

$ redis-cli XLEN q
(integer) 1
```

With `ACKED`, the entry is deleted only if this was the last group still holding it; with one group, that is now. With several groups, each group's `XACKDEL ... ACKED` acknowledges, and the last one to do so deletes.

## Trimming with a policy

`XADD` and `XTRIM` take the same policies, so retention can respect consumer groups:

```console runnable
$ redis-cli XTRIM q MAXLEN = 0 ACKED
(integer) 0

$ redis-cli XLEN q
(integer) 1
```

`ACKED` trimmed nothing it should not: entry `5-0` was delivered and not acknowledged, so it stayed even though `MAXLEN 0` asked for an empty stream.

## Choosing

- **A job queue**: `XACKDEL ... ACKED` as each job finishes, and trim with `ACKED` as a backstop. Nothing unprocessed is ever lost, and nothing processed lingers.
- **An event log read by several groups**: trim by age with `MINID ~`, and `DELREF` if dangling references would confuse monitoring. Groups that fall behind the retention window lose events, which is the trade a log makes.

```mistakes
- **Expecting XDELEX to return one number.** It returns a code per ID.
- **Reading 2 as an error.** It means kept because of ACKED.
- **Trimming a queue without ACKED.** Unprocessed jobs can be cut off.
- **Expecting these options before 8.2.** They are 8.2 additions.
```

## Practice

```quiz
id: pol-acked
question: XDELEX s ACKED IDS 1 7-0 returns 2. Why?
options:
  - Two entries were deleted
  - text: Some consumer group has not acknowledged 7-0, so it was kept
    correct: true
  - 7-0 does not exist
  - The policy is invalid
explain: '-1 would mean no such entry.'
```

```quiz
id: pol-delref
question: What does DELREF add to a deletion?
options:
  - It deletes the whole stream
  - text: It also removes the entry from every group's pending list
    correct: true
  - It only deletes acknowledged entries
  - It keeps the entry
explain: KEEPREF would leave a dangling reference.
```

```task
id: pol-queue
title: Finish a job
goal: |
  In the stream `jobs:pdf`, group `render` has delivered `1-0` and `2-0` to consumer `r1`. The job `1-0` is finished: acknowledge it and delete it from the stream in one command, so that it is deleted only if no group still needs it.
setup: |
  redis-cli DEL jobs:pdf >/dev/null
  redis-cli XADD jobs:pdf 1-0 doc a >/dev/null
  redis-cli XADD jobs:pdf 2-0 doc b >/dev/null
  redis-cli XGROUP CREATE jobs:pdf render 0 >/dev/null
  redis-cli XREADGROUP GROUP render r1 COUNT 2 STREAMS jobs:pdf '>' >/dev/null
hints:
  - '`XACKDEL jobs:pdf render ACKED IDS 1 1-0`'
checks:
  - name: 1-0 is gone and 2-0 is still there and pending
    run: redis-cli --raw XLEN jobs:pdf; redis-cli --raw XPENDING jobs:pdf render | head -1
    expect: |
      1
      1
solution: |
  redis-cli XACKDEL jobs:pdf render ACKED IDS 1 1-0
```
