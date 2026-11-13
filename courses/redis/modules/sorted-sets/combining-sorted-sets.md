---
id: combining-sorted-sets
title: Combining sorted sets
summary: "Unite, intersect and subtract sorted sets with ZUNION, ZINTER and ZDIFF and their STORE forms, weight each input with WEIGHTS, and choose how scores combine with AGGREGATE SUM, MIN, MAX or, since 8.8, COUNT. Count an intersection with ZINTERCARD. Build a weekly board from daily ones and a weighted ranking."
minutes: 35
objectives:
  - Combine sorted sets with `ZUNION`, `ZINTER` and `ZDIFF`, and save with their `STORE` forms
  - Weight inputs with `WEIGHTS`, and combine scores with `AGGREGATE SUM`, `MIN`, `MAX` and `COUNT`
  - Count an intersection with `ZINTERCARD`, with `LIMIT`
  - Mix sets and sorted sets as inputs
  - Build boards over several periods and rankings over several signals
sources:
  - title: "ZUNIONSTORE"
    url: https://redis.io/docs/latest/commands/zunionstore/
  - title: "ZINTER"
    url: https://redis.io/docs/latest/commands/zinter/
  - title: "ZDIFF"
    url: https://redis.io/docs/latest/commands/zdiff/
  - title: "ZINTERCARD"
    url: https://redis.io/docs/latest/commands/zintercard/
---

## Union, intersection, difference

The sorted-set operations take the number of keys first, then the keys, and combine scores when a member is in several inputs:

```console runnable
$ redis-cli ZADD day:mon 10 ana 20 ben 5 carl
(integer) 3

$ redis-cli ZADD day:tue 15 ana 30 dina 5 carl
(integer) 3

$ redis-cli ZUNION 2 day:mon day:tue WITHSCORES
1) "carl"
2) "10"
3) "ben"
4) "20"
5) "ana"
6) "25"
7) "dina"
8) "30"

$ redis-cli ZINTER 2 day:mon day:tue WITHSCORES
1) "carl"
2) "10"
3) "ana"
4) "25"

$ redis-cli ZDIFF 2 day:mon day:tue WITHSCORES
1) "ben"
2) "20"
```

By default scores are **summed**: ana has 25 over the two days. `ZINTER` keeps members in every input, `ZDIFF` members of the first in none of the others, with the first set's scores. `ZUNIONSTORE`, `ZINTERSTORE` and `ZDIFFSTORE` take a destination first and save the result.

## AGGREGATE and WEIGHTS

```console runnable
$ redis-cli ZUNION 2 day:mon day:tue AGGREGATE MAX WITHSCORES
1) "carl"
2) "5"
3) "ana"
4) "15"
5) "ben"
6) "20"
7) "dina"
8) "30"

$ redis-cli ZUNION 2 day:mon day:tue AGGREGATE MIN WITHSCORES
1) "carl"
2) "5"
3) "ana"
4) "10"
5) "ben"
6) "20"
7) "dina"
8) "30"

$ redis-cli ZUNION 2 day:mon day:tue AGGREGATE COUNT WITHSCORES
1) "ben"
2) "1"
3) "dina"
4) "1"
5) "ana"
6) "2"
7) "carl"
8) "2"

$ redis-cli ZUNION 2 day:mon day:tue WEIGHTS 1 2 WITHSCORES
1) "carl"
2) "15"
3) "ben"
4) "20"
5) "ana"
6) "40"
7) "dina"
8) "60"
```

- **`SUM`** (default), **`MIN`**, **`MAX`** combine the scores of a member found in several inputs.
- **`COUNT`** (8.8) ignores the scores and gives each member the number of inputs it appears in: "on how many days did each player score?".
- **`WEIGHTS`** multiplies each input's scores before combining: Tuesday counted double.

## A weekly board

```console runnable
$ redis-cli ZADD day:wed 8 ben 12 ana
(integer) 2

$ redis-cli ZUNIONSTORE week:46 3 day:mon day:tue day:wed
(integer) 4

$ redis-cli ZRANGE week:46 0 -1 REV WITHSCORES
1) "ana"
2) "37"
3) "dina"
4) "30"
5) "ben"
6) "28"
7) "carl"
8) "10"
```

The weekly board is the sum of the daily ones, built in one command and readable by rank. A weighted ranking works the same way: one sorted set per signal (views, likes, recency), combined with `WEIGHTS` into one score.

## Sets as inputs

A plain set can be an input; its members count as score 1:

```console runnable
$ redis-cli SADD vip ana dina
(integer) 2

$ redis-cli ZINTER 2 week:46 vip WITHSCORES
1) "dina"
2) "31"
3) "ana"
4) "38"
```

`ZINTER` with a set filters a board by membership: the VIPs' weekly scores, each plus the set's 1.

## ZINTERCARD

`ZINTERCARD numkeys key ... [LIMIT n]` (7.0) counts an intersection without building it:

```console runnable
$ redis-cli ZINTERCARD 3 day:mon day:tue day:wed
(integer) 1

$ redis-cli ZINTERCARD 2 day:mon day:tue LIMIT 1
(integer) 1
```

Only ana scored on all three days, since carl missed Wednesday; `LIMIT 1` stops at the first match.

## Cost

`ZUNION` and `ZINTER` are O(N) plus the cost of sorting the result, where N is the total size of the inputs, so they are for boards of thousands, not for combining millions on every request. Build the combined board on a schedule, or when a day closes, and read it with `ZRANGE`.

```mistakes
- **Forgetting numkeys.** `ZUNION day:mon day:tue` treats `day:mon` as the count and fails.
- **Expecting ZDIFF to combine scores.** It keeps the first set's scores.
- **Expecting COUNT on 8.6.** The COUNT aggregator arrived in 8.8.
- **Combining large sets on every request.** Store the result and refresh it.
```

## Practice

```quiz
id: comb-count
question: A member appears in two of three inputs. What score does ZUNION 3 a b c AGGREGATE COUNT give it?
options:
  - The sum of its scores
  - text: '2'
    correct: true
  - '3'
  - '1'
explain: COUNT counts the inputs containing the member.
```

```quiz
id: comb-weights
question: x is 10 in a and 4 in b. What does ZUNION 2 a b WEIGHTS 1 3 give x?
options:
  - '14'
  - text: '22'
    correct: true
  - '42'
  - '30'
explain: 10 times 1 plus 4 times 3.
```

```task
id: comb-week
title: A board for two days
goal: |
  `pts:sat` and `pts:sun` hold each player's points for the day. Store a weekend board in `pts:weekend` where Sunday's points count double.
setup: |
  redis-cli DEL pts:sat pts:sun pts:weekend >/dev/null
  redis-cli ZADD pts:sat 10 kim 20 lee >/dev/null
  redis-cli ZADD pts:sun 5 kim 1 lee 7 max >/dev/null
hints:
  - '`ZUNIONSTORE pts:weekend 2 pts:sat pts:sun WEIGHTS 1 2`'
checks:
  - name: kim 20, lee 22, max 14
    run: redis-cli --raw ZMSCORE pts:weekend kim lee max
    expect: |
      20
      22
      14
solution: |
  redis-cli ZUNIONSTORE pts:weekend 2 pts:sat pts:sun WEIGHTS 1 2
```

```task
id: comb-streak
title: Days played
goal: |
  `played:d1`, `played:d2` and `played:d3` are sorted sets of the players who played each day. Store in `played:days` each player with the number of days they played.
setup: |
  redis-cli DEL played:d1 played:d2 played:d3 played:days >/dev/null
  redis-cli ZADD played:d1 1 ana 1 ben >/dev/null
  redis-cli ZADD played:d2 1 ana >/dev/null
  redis-cli ZADD played:d3 1 ana 1 carl >/dev/null
hints:
  - '`ZUNIONSTORE played:days 3 played:d1 played:d2 played:d3 AGGREGATE COUNT`'
checks:
  - name: ana 3, ben 1, carl 1
    run: redis-cli --raw ZMSCORE played:days ana ben carl
    expect: |
      3
      1
      1
solution: |
  redis-cli ZUNIONSTORE played:days 3 played:d1 played:d2 played:d3 AGGREGATE COUNT
```
