---
id: lex-ranges
title: Lexicographic ranges
summary: "When every member has the same score, a sorted set is ordered by member, and BYLEX ranges turn it into an index on strings: prefixes, autocomplete and composite keys. Use ZRANGE BYLEX with its [ and ( bounds, ZLEXCOUNT, ZREMRANGEBYLEX, and the older ZRANGEBYLEX and ZREVRANGEBYLEX."
minutes: 25
objectives:
  - Explain why lexicographic ranges need every score to be equal
  - Read `[`, `(`, `-` and `+` bounds, and query with `ZRANGE ... BYLEX`
  - Count with `ZLEXCOUNT` and remove with `ZREMRANGEBYLEX`
  - Recognise `ZRANGEBYLEX` and `ZREVRANGEBYLEX` as older forms
  - Build a prefix search and a composite index
sources:
  - title: "Redis sorted sets: lexicographical scores"
    url: https://redis.io/docs/latest/develop/data-types/sorted-sets/
  - title: "ZRANGEBYLEX"
    url: https://redis.io/docs/latest/commands/zrangebylex/
  - title: "ZLEXCOUNT"
    url: https://redis.io/docs/latest/commands/zlexcount/
---

## Same score, ordered by member

Ties in a sorted set are ordered by the member's bytes. Give every member the same score, and the whole set is in byte order, which lex ranges then query. With mixed scores, lex ranges return nonsense: they are only defined when all scores are equal.

```console runnable
$ redis-cli ZADD words 0 apple 0 apricot 0 banana 0 blueberry 0 cherry 0 avocado
(integer) 6

$ redis-cli ZRANGE words 0 -1
1) "apple"
2) "apricot"
3) "avocado"
4) "banana"
5) "blueberry"
6) "cherry"
```

## Bounds

A lex bound starts with `[` (inclusive) or `(` (exclusive), or is `-` (the lowest possible) or `+` (the highest):

```console runnable
$ redis-cli ZRANGE words '[b' '[c' BYLEX
1) "banana"
2) "blueberry"

$ redis-cli ZRANGE words '[ap' '(aq' BYLEX
1) "apple"
2) "apricot"

$ redis-cli ZRANGE words - '(b' BYLEX LIMIT 0 2
1) "apple"
2) "apricot"

$ redis-cli ZLEXCOUNT words '[a' '(b'
(integer) 3
```

`[b` to `[c` returned the b words; `cherry` sorts after `c`. A **prefix search** for `ap` is the range from `[ap` to `(aq`: everything starting `ap` and nothing after. `ZLEXCOUNT` counts a range.

## Autocomplete and composite indexes

A prefix range is an autocomplete:

```console runnable
$ for w in redis redact red reduce reef refund rely; do echo "ZADD ac 0 $w"; done | redis-cli --pipe > /dev/null

$ redis-cli ZRANGE ac '[red' '(ree' BYLEX LIMIT 0 10
1) "red"
2) "redact"
3) "redis"
4) "reduce"
```

Because members can hold any bytes, a member can carry several fields in order, which makes a **composite index**: `country:city:user`, queried by prefix:

```console runnable
$ redis-cli ZADD idx 0 PT:lisbon:u1 0 PT:porto:u2 0 PT:lisbon:u3 0 ES:madrid:u4
(integer) 4

$ redis-cli ZRANGE idx '[PT:lisbon:' '(PT:lisbon;' BYLEX
1) "PT:lisbon:u1"
2) "PT:lisbon:u3"
```

`;` is the byte after `:`, so `(PT:lisbon;` ends the range just past every member starting `PT:lisbon:`.

## Removing, and the older forms

```console runnable
$ redis-cli ZREMRANGEBYLEX words '[a' '(b'
(integer) 3

$ redis-cli ZRANGEBYLEX words - +
1) "banana"
2) "blueberry"
3) "cherry"

$ redis-cli ZREVRANGEBYLEX words + - LIMIT 0 1
1) "cherry"
```

`ZRANGEBYLEX key min max` is `ZRANGE key min max BYLEX`, and `ZREVRANGEBYLEX key max min` is the same with `REV`, the high bound first. Both are deprecated.

```mistakes
- **Using lex ranges on members with different scores.** The result is undefined; give every member the same score.
- **Forgetting the `[` or `(`.** A lex bound without one is a syntax error, except `-` and `+`.
- **Expecting a case-insensitive order.** Order is by bytes: `B` sorts before `a`. Lowercase the members.
- **Writing a prefix range as `[ap` to `[ap`.** That matches only `ap` itself; end at `(aq`.
```

## Practice

```quiz
id: lex-prefix
question: Which range returns every member starting with car?
options:
  - "'[car' '[car'"
  - text: "'[car' '(cas'"
    correct: true
  - "'(car' '(cas'"
  - "car cas"
explain: Start inclusive at the prefix, end exclusive at the next prefix.
```

```quiz
id: lex-scores
question: When are BYLEX ranges meaningful?
options:
  - Always
  - text: When every member has the same score
    correct: true
  - When scores are integers
  - Only on small sets
explain: Lex order applies only among equal scores.
```

```task
id: lex-complete
title: An autocomplete
goal: |
  `cities` is a sorted set of lowercase city names, all with score 0. Write the names that start with `san`, in order, to `~/lab/san.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL cities >/dev/null
  for c in madrid santiago santander sao-paulo san-diego sydney seoul; do redis-cli ZADD cities 0 $c >/dev/null; done
hints:
  - "`ZRANGE cities '[san' '(sao' BYLEX`"
checks:
  - name: san.txt lists the three
    run: cat /home/learner/lab/san.txt
    expect: |
      san-diego
      santander
      santiago
solution: |
  redis-cli --raw ZRANGE cities '[san' '(sao' BYLEX > ~/lab/san.txt
```
