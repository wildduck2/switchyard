---
id: scores-and-ranks
title: Scores and ranks
summary: "A sorted set keeps unique members in order of a floating-point score. Add and update with ZADD and its NX, XX, GT, LT, CH and INCR options, read scores with ZSCORE and ZMSCORE, change them with ZINCRBY, rank members with ZRANK and ZREVRANK, count with ZCARD and ZCOUNT, and remove with ZREM."
minutes: 35
objectives:
  - Add members with scores using `ZADD`, and control updates with `NX`, `XX`, `GT`, `LT`, `CH` and `INCR`
  - Read scores with `ZSCORE` and `ZMSCORE`, and change one with `ZINCRBY`
  - Rank members with `ZRANK` and `ZREVRANK`, with `WITHSCORE`
  - Count all members with `ZCARD` and a score range with `ZCOUNT`
  - Remove members with `ZREM`, and say how ties are ordered
sources:
  - title: "Redis sorted sets"
    url: https://redis.io/docs/latest/develop/data-types/sorted-sets/
  - title: "ZADD"
    url: https://redis.io/docs/latest/commands/zadd/
  - title: "ZRANK"
    url: https://redis.io/docs/latest/commands/zrank/
---

## Members in score order

A sorted set holds unique string members, each with a **score**, a double-precision float. The set is always kept in score order, so ranks, top tens and ranges come back without sorting. The lab's leaderboard is one:

```console runnable
$ redis-cli ZCARD leaderboard:global
(integer) 1000

$ redis-cli ZRANGE leaderboard:global 0 2 REV WITHSCORES
1) "player:56"
2) "99936"
3) "player:539"
4) "99890"
5) "player:906"
6) "99791"
```

1,000 players, and the top three by score. Most operations are O(log N), which is why sorted sets are the standard tool for leaderboards, priority queues, time-ordered indexes and rate limiters ([sorted sets](https://redis.io/docs/latest/develop/data-types/sorted-sets/)).

## ZADD and its options

`ZADD key score member [score member ...]` adds members or updates their scores, and returns how many were **added**:

```console runnable
$ redis-cli ZADD race 12.5 ana 11.9 ben 13.1 carl
(integer) 3

$ redis-cli ZADD race 11.2 ana dina 14.0
(error) ERR value is not a valid float
```

The second call failed: arguments come in score-member pairs, and `dina 14.0` has them the wrong way round. Scores are numbers; `-inf` and `+inf` are allowed.

```console runnable
$ redis-cli ZADD race 11.2 ana 14.0 dina
(integer) 1

$ redis-cli ZADD race NX 10.0 ana 15.5 eve
(integer) 1

$ redis-cli ZADD race XX 10.0 ana 9.9 fred
(integer) 0

$ redis-cli ZADD race GT CH 12.0 ana 9.0 ben
(integer) 1

$ redis-cli ZADD race LT CH 13.5 carl
(integer) 0

$ redis-cli ZADD race INCR -0.5 eve
"15"
```

- **`NX`**: only add new members, never update. `eve` was added; `ana` was left alone.
- **`XX`**: only update existing members, never add. `ana` became 10.0; `fred` was not added. It returned 0, because nothing was **added**.
- **`GT`** and **`LT`**: update only if the new score is greater or less than the current one. `GT` raised `ana` to 12.0 and refused to lower `ben`; `LT` refused to move `carl` from 13.1 up to 13.5, so `CH` reported 0.
- **`CH`**: count **changed** members, not only added ones, so the reply says what happened.
- **`INCR`**: like `ZINCRBY`, for one member, returning the new score.

A personal best, kept only when beaten, is `ZADD best GT score player`; for a race where lower is better, use `LT`.

## Reading and changing scores

```console runnable
$ redis-cli ZSCORE race ana
"12"

$ redis-cli ZMSCORE race ana nobody carl
1) "12"
2) (nil)
3) "13.1"

$ redis-cli ZINCRBY race 0.25 ben
"12.15"
```

`ZSCORE` returns one score or nil, `ZMSCORE` (6.2) several, and `ZINCRBY` adds to a score, creating the member at 0 first if needed.

## Ranks

`ZRANK` is a member's position counting from the lowest score, 0 first; `ZREVRANK` from the highest:

```console runnable
$ redis-cli ZRANGE race 0 -1 WITHSCORES
 1) "ana"
 2) "12"
 3) "ben"
 4) "12.15"
 5) "carl"
 6) "13.1"
 7) "dina"
 8) "14"
 9) "eve"
10) "15"

$ redis-cli ZRANK race ana
(integer) 0

$ redis-cli ZREVRANK race ana
(integer) 4

$ redis-cli ZREVRANK leaderboard:global player:1 WITHSCORE
1) (integer) 131
2) "87360"

$ redis-cli ZRANK race nobody
(nil)
```

`WITHSCORE` (7.2) returns the rank and the score together, which is exactly what a "you are number N with M points" screen needs. A missing member returns nil.

Members with **equal scores** are ordered by the member string, byte by byte: ties never come out in a random order. Leaderboards that should rank ties by who got there first encode a time in the score, as the leaderboards module does.

## Counting and removing

```console runnable
$ redis-cli ZCOUNT race 11 13
(integer) 2

$ redis-cli ZCOUNT race '(12' +inf
(integer) 4

$ redis-cli ZREM race fred eve
(integer) 1

$ redis-cli ZCARD race
(integer) 4
```

`ZCOUNT min max` counts members with scores in a range, inclusive. A `(` before a bound makes it exclusive, and `-inf` and `+inf` are open ends. The `(` needs quotes in the shell. `ZREM` returns how many it removed.

```mistakes
- **Writing member before score in ZADD.** Arguments are score, member pairs.
- **Reading `ZADD XX`'s reply as updates.** Without `CH` it counts only added members, so updates return 0.
- **Expecting ties in random order.** Equal scores are ordered by member, lexicographically.
- **Forgetting to quote `(` in the shell.** `(12` without quotes is a shell syntax error.
- **Using ZRANK for "rank from the top".** That is `ZREVRANK`.
```

## Practice

```quiz
id: sr-gt
question: player has score 50. What does ZADD best GT 40 player do?
options:
  - Sets 40
  - text: Nothing, because 40 is not greater than 50
    correct: true
  - Sets 90
  - Fails
explain: GT updates only when the new score is greater.
```

```quiz
id: sr-ties
question: Two members have the same score. In what order does ZRANGE return them?
options:
  - Random
  - Insertion order
  - text: By the member string, lexicographically
    correct: true
  - Reverse insertion order
explain: Ties are broken by comparing the members' bytes.
```

```task
id: sr-best-time
title: Keep the best lap
goal: |
  `laps:best` keeps each driver's best (lowest) lap time. Record new laps for `kim` (61.4) and `lee` (59.8) so that a score changes only if the new lap is faster, and write how many scores changed to `~/lab/changed.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL laps:best >/dev/null
  redis-cli ZADD laps:best 60.9 kim 60.2 lee >/dev/null
hints:
  - '`ZADD laps:best LT CH 61.4 kim 59.8 lee`'
checks:
  - name: kim keeps 60.9 and lee has 59.8
    run: redis-cli --raw ZMSCORE laps:best kim lee
    expect: |
      60.9
      59.8
  - name: one score changed
    run: cat /home/learner/lab/changed.txt
    expect: "1"
solution: |
  redis-cli --raw ZADD laps:best LT CH 61.4 kim 59.8 lee > ~/lab/changed.txt
```

```task
id: sr-my-rank
title: Where am I?
goal: |
  Write `player:42`'s rank on `leaderboard:global` counting from the top (0 is first), and then its score, on two lines, to `~/lab/rank.txt`, using one command.
setup: mkdir -p /home/learner/lab
hints:
  - '`ZREVRANK key member WITHSCORE`'
checks:
  - name: rank.txt has the rank and the score
    run: test "$(cat /home/learner/lab/rank.txt)" = "$(redis-cli --raw ZREVRANK leaderboard:global player:42 WITHSCORE)" && wc -l < /home/learner/lab/rank.txt | tr -d ' '
    expect: "2"
solution: |
  redis-cli --raw ZREVRANK leaderboard:global player:42 WITHSCORE > ~/lab/rank.txt
```
