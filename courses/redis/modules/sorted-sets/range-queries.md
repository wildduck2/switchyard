---
id: range-queries
title: Range queries
summary: "ZRANGE reads by rank, by score with BYSCORE and by member with BYLEX, forwards or with REV, paged with LIMIT, and ZRANGESTORE saves the result. Meet the older ZRANGEBYSCORE, ZREVRANGE and ZREVRANGEBYSCORE it replaces, remove ranges with ZREMRANGEBYRANK and ZREMRANGEBYSCORE, sample with ZRANDMEMBER and iterate with ZSCAN."
minutes: 40
objectives:
  - Read by rank with `ZRANGE`, from the top with `REV`, with `WITHSCORES`
  - Read by score with `BYSCORE`, with exclusive and infinite bounds, paged with `LIMIT`
  - Save a range with `ZRANGESTORE`
  - Recognise `ZRANGEBYSCORE`, `ZREVRANGE` and `ZREVRANGEBYSCORE` as older forms
  - Remove ranges with `ZREMRANGEBYRANK` and `ZREMRANGEBYSCORE`, sample with `ZRANDMEMBER`, iterate with `ZSCAN`
sources:
  - title: "ZRANGE"
    url: https://redis.io/docs/latest/commands/zrange/
  - title: "ZRANGESTORE"
    url: https://redis.io/docs/latest/commands/zrangestore/
  - title: "ZREMRANGEBYSCORE"
    url: https://redis.io/docs/latest/commands/zremrangebyscore/
---

## By rank

`ZRANGE key start stop` returns members by rank, lowest score first, with the same index rules as `LRANGE`: 0 is first, -1 last, both ends included. `REV` reverses the order, and `WITHSCORES` adds each score:

```console runnable
$ redis-cli ZADD temps 21.5 mon 19.0 tue 23.1 wed 18.4 thu 25.0 fri
(integer) 5

$ redis-cli ZRANGE temps 0 1
1) "thu"
2) "tue"

$ redis-cli ZRANGE temps 0 2 REV WITHSCORES
1) "fri"
2) "25"
3) "wed"
4) "23.1"
5) "mon"
6) "21.5"

$ redis-cli ZRANGE temps -1 -1
1) "fri"
```

The coolest two days, the warmest three with their temperatures, and the warmest one. Reading a page from a rank is O(log N + M), M being the page size, so the top ten of a million-member board is cheap.

## By score

`BYSCORE` (6.2) reads by score instead of rank. Bounds are inclusive; `(` makes one exclusive and `-inf`/`+inf` are open:

```console runnable
$ redis-cli ZRANGE temps 20 24 BYSCORE WITHSCORES
1) "mon"
2) "21.5"
3) "wed"
4) "23.1"

$ redis-cli ZRANGE temps '(21.5' +inf BYSCORE
1) "wed"
2) "fri"

$ redis-cli ZRANGE temps +inf 20 BYSCORE REV
1) "fri"
2) "wed"
3) "mon"

$ redis-cli ZRANGE temps -inf +inf BYSCORE LIMIT 1 2
1) "tue"
2) "mon"
```

With `REV`, the bounds are given high first. `LIMIT offset count` pages through a score range, the way a time-ordered index is read: "the next 50 events after this time".

A time index is the classic use: the score is a Unix time, the member an ID, and "everything in the last hour" is one `BYSCORE` query.

## ZRANGESTORE

`ZRANGESTORE dst src ...` (6.2) takes the same range arguments and saves the result as a sorted set, returning its size:

```console runnable
$ redis-cli ZRANGESTORE temps:warm temps 22 +inf BYSCORE
(integer) 2

$ redis-cli ZRANGE temps:warm 0 -1 WITHSCORES
1) "wed"
2) "23.1"
3) "fri"
4) "25"
```

## The older forms

Before 6.2, each direction and type of range had its own command. They still work, and old code is full of them:

```console runnable
$ redis-cli ZRANGEBYSCORE temps 20 24 WITHSCORES
1) "mon"
2) "21.5"
3) "wed"
4) "23.1"

$ redis-cli ZREVRANGE temps 0 1
1) "fri"
2) "wed"

$ redis-cli ZREVRANGEBYSCORE temps +inf 22 LIMIT 0 1
1) "fri"
```

- `ZRANGEBYSCORE key min max` is `ZRANGE key min max BYSCORE`.
- `ZREVRANGE key start stop` is `ZRANGE key start stop REV`.
- `ZREVRANGEBYSCORE key max min` is `ZRANGE key max min BYSCORE REV`.

All three are deprecated in favour of `ZRANGE`.

## Removing ranges

```console runnable
$ redis-cli ZREMRANGEBYSCORE temps -inf '(19'
(integer) 1

$ redis-cli ZREMRANGEBYRANK temps 0 0
(integer) 1

$ redis-cli ZRANGE temps 0 -1 WITHSCORES
1) "mon"
2) "21.5"
3) "wed"
4) "23.1"
5) "fri"
6) "25"
```

`ZREMRANGEBYSCORE` removed thu (18.4); `ZREMRANGEBYRANK 0 0` removed the new lowest, tue. Trimming a time index of old entries is `ZREMRANGEBYSCORE key -inf <cutoff>`, and keeping a top-N board is `ZREMRANGEBYRANK key 0 -(N+1)`.

## Sampling and scanning

```console runnable
$ redis-cli ZRANDMEMBER leaderboard:global 3 WITHSCORES
1) "player:805"
2) "91562"
3) "player:925"
4) "79313"
5) "player:673"
6) "64642"

$ redis-cli ZSCAN leaderboard:global 0 MATCH 'player:100?' COUNT 1000
1) "1023"
2) 1) "player:1000"
   2) "6684"
```

`ZRANDMEMBER` (6.2) follows the same count rules as `SRANDMEMBER`. `ZSCAN` iterates with a cursor and returns member, score pairs.

```mistakes
- **Giving `REV` with `BYSCORE` the low bound first.** Reverse ranges take the high bound first.
- **Using `LIMIT` with a plain rank range.** `LIMIT` needs `BYSCORE` or `BYLEX`; for ranks, change start and stop.
- **Writing new code with ZRANGEBYSCORE and ZREVRANGE.** `ZRANGE` covers them.
- **Forgetting the quotes around `(19`.** The shell reads the parenthesis.
```

## Practice

```quiz
id: rq-rev-bounds
question: Which command returns members with scores from 100 down to 50?
options:
  - ZRANGE z 50 100 BYSCORE REV
  - text: ZRANGE z 100 50 BYSCORE REV
    correct: true
  - ZRANGE z 100 50 REV
  - ZRANGE z 50 100 BYSCORE
explain: With REV the high bound comes first.
```

```quiz
id: rq-old
question: ZREVRANGEBYSCORE z +inf 0 is the old form of which command?
options:
  - ZRANGE z 0 +inf BYSCORE
  - text: ZRANGE z +inf 0 BYSCORE REV
    correct: true
  - ZREVRANGE z 0 -1
  - ZRANGE z +inf 0 REV
explain: The deprecated range commands all map to ZRANGE with options.
```

```task
id: rq-last-hour
title: The last hour
goal: |
  `events:by-time` is a time index: scores are Unix times, members event IDs. Store the events with times from 1767229200 to 1767232800 inclusive in `events:hour`, then remove every event older than 1767229200 from the index.
setup: |
  redis-cli DEL events:by-time events:hour >/dev/null
  redis-cli ZADD events:by-time 1767225600 e1 1767229200 e2 1767231000 e3 1767232800 e4 1767236400 e5 >/dev/null
hints:
  - '`ZRANGESTORE events:hour events:by-time 1767229200 1767232800 BYSCORE`'
  - "`ZREMRANGEBYSCORE events:by-time -inf '(1767229200'`"
checks:
  - name: events:hour holds e2, e3 and e4
    run: redis-cli --raw ZRANGE events:hour 0 -1
    expect: |
      e2
      e3
      e4
  - name: e1 is gone from the index and e2 is not
    run: redis-cli --raw ZRANGE events:by-time 0 -1
    expect: |
      e2
      e3
      e4
      e5
solution: |
  redis-cli ZRANGESTORE events:hour events:by-time 1767229200 1767232800 BYSCORE
  redis-cli ZREMRANGEBYSCORE events:by-time -inf '(1767229200'
```

```task
id: rq-top10
title: Keep the top ten
goal: |
  `board:weekly` has 15 players. Remove everyone but the ten with the highest scores.
setup: |
  redis-cli DEL board:weekly >/dev/null
  for i in $(seq 1 15); do redis-cli ZADD board:weekly $((i * 10)) p$i >/dev/null; done
hints:
  - 'The lowest five have ranks 0 to 4: `ZREMRANGEBYRANK board:weekly 0 4`, or 0 to -11.'
checks:
  - name: ten remain, p6 lowest and p15 highest
    run: redis-cli --raw ZCARD board:weekly; redis-cli --raw ZRANGE board:weekly 0 0; redis-cli --raw ZRANGE board:weekly -1 -1
    expect: |
      10
      p6
      p15
solution: |
  redis-cli ZREMRANGEBYRANK board:weekly 0 -11
```
