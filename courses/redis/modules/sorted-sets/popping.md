---
id: popping
title: Popping by score
summary: "Take the lowest or highest members off a sorted set with ZPOPMIN and ZPOPMAX, from the first non-empty of several with ZMPOP, and wait for one with BZPOPMIN, BZPOPMAX and BZMPOP. Together they make a priority queue and a delayed-job schedule."
minutes: 25
objectives:
  - Pop the lowest or highest scoring members with `ZPOPMIN` and `ZPOPMAX`, with a count
  - Pop from the first non-empty of several sorted sets with `ZMPOP`
  - Wait for a member with `BZPOPMIN`, `BZPOPMAX` and `BZMPOP`
  - Build a priority queue, and a schedule of delayed jobs by time
sources:
  - title: "ZPOPMIN"
    url: https://redis.io/docs/latest/commands/zpopmin/
  - title: "ZMPOP"
    url: https://redis.io/docs/latest/commands/zmpop/
  - title: "BZPOPMIN"
    url: https://redis.io/docs/latest/commands/bzpopmin/
  - title: "BZMPOP"
    url: https://redis.io/docs/latest/commands/bzmpop/
---

## ZPOPMIN and ZPOPMAX

```console runnable
$ redis-cli ZADD tasks 3 write-docs 1 fix-outage 2 review-pr 5 tidy-desk
(integer) 4

$ redis-cli ZPOPMIN tasks
1) "fix-outage"
2) "1"

$ redis-cli ZPOPMAX tasks
1) "tidy-desk"
2) "5"

$ redis-cli ZPOPMIN tasks 5
1) "review-pr"
2) "2"
3) "write-docs"
4) "3"
```

Each returns members with their scores and removes them, atomically: two workers never take the same task. With priority as the score, `ZPOPMIN` takes the most urgent first. A count pops up to that many.

## ZMPOP

`ZMPOP numkeys key ... MIN|MAX [COUNT n]` (7.0) pops from the first non-empty of several sorted sets and names it, as `LMPOP` does for lists:

```console runnable
$ redis-cli ZADD q:eu 2 job-a 1 job-b
(integer) 2

$ redis-cli ZMPOP 2 q:us q:eu MIN COUNT 1
1) "q:eu"
2) 1) 1) "job-b"
      2) "1"
```

## Blocking forms

`BZPOPMIN` and `BZPOPMAX` wait for a member, with a timeout in seconds; `BZMPOP timeout numkeys ...` waits on several:

```console runnable
$ redis-cli BZPOPMIN q:eu 1
1) "q:eu"
2) "job-a"
3) "2"

$ redis-cli BZPOPMAX q:eu 0.5
(nil)

$ redis-cli BZMPOP 0.5 2 q:us q:eu MAX
(nil)
```

The first found `job-a` at once; the others found the set empty, waited, and returned nil. The same rules as blocking list pops apply: longest waiter first, never inside `MULTI`, and a finite timeout in workers.

## A delayed-job schedule

With a Unix time as the score, a sorted set is a schedule: a job is due when its score is in the past. A worker takes due jobs with a score range, not a pop, because it must leave future ones alone:

```console runnable
$ now=$(redis-cli --raw TIME | head -1); redis-cli ZADD delayed $((now - 5)) send-reminder $((now + 3600)) send-report
(integer) 2

$ now=$(redis-cli --raw TIME | head -1); redis-cli ZRANGE delayed -inf $now BYSCORE
1) "send-reminder"

$ redis-cli ZREM delayed send-reminder
(integer) 1
```

Only the job whose time had passed came back. Between the `ZRANGE` and the `ZREM`, another worker could take the same job; making that read and remove one step needs a transaction or a script, which the programming part covers.

```mistakes
- **Using ZPOPMIN for a schedule.** It takes the earliest job even if it is not due. Read by score up to now.
- **Expecting ZPOPMIN to return just the member.** It returns member and score.
- **Using timeout 0 in BZPOPMIN workers.** Use a finite timeout and loop.
```

## Practice

```quiz
id: pop-priority
question: Scores are priorities, 1 most urgent. Which command takes the most urgent task?
options:
  - text: ZPOPMIN
    correct: true
  - ZPOPMAX
  - ZRANGE 0 0
  - ZRANK
explain: The lowest score is the most urgent; ZRANGE would not remove it.
```

```quiz
id: pop-due
question: Why does a delayed-job worker read with ZRANGE -inf now BYSCORE rather than ZPOPMIN?
options:
  - ZPOPMIN is slower
  - text: ZPOPMIN would take the earliest job even when it is not due yet
    correct: true
  - ZPOPMIN only works on integers
  - ZRANGE removes the jobs
explain: Only jobs with scores up to now are due.
```

```task
id: pop-urgent
title: The two most urgent
goal: |
  `support:queue` holds tickets with priority scores, 1 most urgent. Take the two most urgent off the queue in one command, and save the reply to `~/lab/urgent.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL support:queue >/dev/null
  redis-cli ZADD support:queue 3 t-301 1 t-101 2 t-201 1 t-102 >/dev/null
hints:
  - '`ZPOPMIN support:queue 2`'
checks:
  - name: urgent.txt has the two priority-1 tickets with their scores
    run: cat /home/learner/lab/urgent.txt
    expect: |
      t-101
      1
      t-102
      1
  - name: two tickets remain
    run: redis-cli --raw ZCARD support:queue
    expect: "2"
solution: |
  redis-cli --raw ZPOPMIN support:queue 2 > ~/lab/urgent.txt
```
