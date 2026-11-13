---
id: counting-uniques
title: Counting unique items
summary: "A HyperLogLog estimates how many distinct items it has seen, in at most 12 KB whatever the count, with a standard error of 0.81%. Add items with PFADD, read the estimate with PFCOUNT, count the union of several at once, and compare it with an exact set."
minutes: 30
objectives:
  - Add items with `PFADD` and read what its reply means
  - Estimate distinct counts with `PFCOUNT`, on one key or the union of several
  - Compare a HyperLogLog's estimate and size with an exact set
  - 'Say what a HyperLogLog cannot do: list members or test one'
sources:
  - title: "HyperLogLog"
    url: https://redis.io/docs/latest/develop/data-types/probabilistic/hyperloglogs/
  - title: "PFADD"
    url: https://redis.io/docs/latest/commands/pfadd/
  - title: "PFCOUNT"
    url: https://redis.io/docs/latest/commands/pfcount/
---

## Counting without remembering

Counting unique visitors exactly means remembering every visitor, and a set of ten million user IDs takes hundreds of megabytes. A **HyperLogLog** gives up exactness to count in constant memory: it keeps a fixed-size sketch, at most 12 KB, from which it estimates the number of distinct items it has seen, with a standard error of 0.81% ([HyperLogLog](https://redis.io/docs/latest/develop/data-types/probabilistic/hyperloglogs/)). The `PF` prefix honours Philippe Flajolet, who invented the algorithm.

```console runnable
$ redis-cli PFADD visitors:today alice bob carol
(integer) 1

$ redis-cli PFADD visitors:today alice bob
(integer) 0

$ redis-cli PFADD visitors:today dave
(integer) 1

$ redis-cli PFCOUNT visitors:today
(integer) 4
```

`PFADD` returns 1 if the sketch changed and 0 if it did not. Adding alice and bob again changed nothing, so it returned 0. A 1 does not prove the item was new, and a 0 does not prove it was seen: it only says whether the sketch's registers moved. `PFCOUNT` returns the estimate, here exact because the count is tiny.

## At scale, against a set

```console runnable
$ for i in $(seq 1 100000); do echo "PFADD hll:big u$i"; done | redis-cli --pipe > /dev/null

$ for i in $(seq 1 100000); do echo "SADD set:big u$i"; done | redis-cli --pipe > /dev/null

$ redis-cli PFCOUNT hll:big
(integer) 100425

$ redis-cli SCARD set:big
(integer) 100000

$ redis-cli MEMORY USAGE hll:big
(integer) 14362

$ redis-cli MEMORY USAGE set:big
(integer) 3961841
```

The estimate, 100,425, is within half a percent of 100,000, and the sketch takes about 14 KB with its key and header, where the set takes almost 4 MB. That ratio grows with the count: a billion distinct items still take 12 KB.

## Several keys at once

`PFCOUNT` with several keys estimates the size of their **union**, without changing any of them:

```console runnable
$ redis-cli PFADD v:mon a b c d
(integer) 1

$ redis-cli PFADD v:tue c d e
(integer) 1

$ redis-cli PFCOUNT v:mon v:tue
(integer) 5
```

Five distinct visitors over the two days, where adding the two counts would say seven. Weekly uniques are the union of daily sketches, with no need to keep the raw IDs. The next lesson stores such a union with `PFMERGE`.

## What it cannot do

A HyperLogLog does not store items. It cannot list them, cannot tell whether one particular item was added, and cannot remove one. Use it for "how many distinct", and a set or a Bloom filter for "is this one in it".

```mistakes
- **Reading PFADD's 1 as "this item is new".** It means the sketch changed, which is close but not the same.
- **Adding daily counts to get a weekly count.** Visitors repeat. PFCOUNT the daily keys together.
- **Expecting to list or remove items.** A HyperLogLog keeps only the sketch.
- **Using a set for huge unique counts that tolerate a small error.** It costs megabytes; a HyperLogLog costs 12 KB.
```

## Practice

```quiz
id: hll-error
question: What is a HyperLogLog's standard error in Redis?
options:
  - 0%
  - text: 0.81%
    correct: true
  - 5%
  - It depends on the item size
explain: In a fixed 12 KB at most.
```

```quiz
id: hll-union
question: v:mon counted a, b, c and v:tue counted b, c, d. What does PFCOUNT v:mon v:tue return?
options:
  - '6'
  - text: '4'
    correct: true
  - '2'
  - '3'
explain: The union of the two, a, b, c, d.
```

```task
id: hll-uniques
title: Unique products viewed
goal: |
  Record views of the products `p1`, `p2`, `p1`, `p3` and `p2` in the HyperLogLog `views:unique`, and write its estimate to `~/lab/unique.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL views:unique >/dev/null
hints:
  - '`PFADD views:unique p1 p2 p1 p3 p2`, then `PFCOUNT`.'
checks:
  - name: unique.txt says 3
    run: cat /home/learner/lab/unique.txt
    expect: "3"
  - name: views:unique is a HyperLogLog
    run: redis-cli --raw PFCOUNT views:unique
    expect: "3"
solution: |
  redis-cli PFADD views:unique p1 p2 p1 p3 p2
  redis-cli --raw PFCOUNT views:unique > ~/lab/unique.txt
```
