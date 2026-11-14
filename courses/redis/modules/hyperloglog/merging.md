---
id: merging
title: Merging sketches
summary: "PFMERGE combines HyperLogLogs into one that counts their union, as if every item had been added to it, so daily sketches roll up into weekly and monthly ones without the raw data. See when to merge and when to PFCOUNT several keys, and why intersections are out of reach."
minutes: 20
objectives:
  - Store the union of several HyperLogLogs with `PFMERGE`
  - Choose between `PFMERGE` and `PFCOUNT` over several keys
  - Roll daily sketches up into longer periods
  - Say why HyperLogLogs give unions but not reliable intersections
sources:
  - title: "PFMERGE"
    url: https://redis.io/docs/latest/commands/pfmerge/
---

## PFMERGE

`PFMERGE destkey sourcekey [sourcekey ...]` stores in `destkey` a sketch of the union of the sources. If `destkey` exists, it is merged in too:

```console runnable
$ redis-cli PFADD u:day1 a b c
(integer) 1

$ redis-cli PFADD u:day2 b c d e
(integer) 1

$ redis-cli PFADD u:day3 e f
(integer) 1

$ redis-cli PFMERGE u:week u:day1 u:day2 u:day3
OK

$ redis-cli PFCOUNT u:week
(integer) 6
```

Six distinct users over the week. The merged sketch is exactly what you would have if every item had been added to it, so merging loses nothing more than the estimate already did.

## Merge or count together?

`PFCOUNT a b c` computes the union each time and stores nothing; `PFMERGE` stores it once. A dashboard that reads the weekly count often should merge once when the day closes, then read one key. A one-off question can count the keys together.

Rolling up keeps the raw data out of memory: one sketch per day for a year is 365 sketches of at most 12 KB, about 4.4 MB, and any range of days is a merge away.

## Unions, not intersections

There is no `PFINTER`. An intersection can be estimated from counts, |A ∩ B| = |A| + |B| - |A ∪ B|, but the errors of three estimates add up, and when the overlap is small compared with the sets, the error can be larger than the answer:

```console runnable
$ redis-cli PFCOUNT u:day1
(integer) 3

$ redis-cli PFCOUNT u:day2
(integer) 4

$ redis-cli PFCOUNT u:day1 u:day2
(integer) 5
```

3 + 4 - 5 is 2, which is right here because the counts are tiny and exact. On millions of users with a few thousand in common, use sets or bitmaps for the intersection.

```mistakes
- **Expecting PFMERGE to overwrite the destination.** It merges the destination's own items in too.
- **Recounting several keys on every request.** Merge once and read one key.
- **Estimating small intersections from HyperLogLog counts.** The errors swamp the answer.
```

## Practice

```quiz
id: merge-dest
question: dst already counts x and y. PFMERGE dst src, where src counts y and z. What does PFCOUNT dst return?
options:
  - '2'
  - text: '3'
    correct: true
  - '4'
  - '1'
explain: The destination's own items are part of the union.
```

```task
id: merge-week
title: A weekly sketch
goal: |
  `seen:d1`, `seen:d2` and `seen:d3` are daily HyperLogLogs. Store their union in `seen:week`, and write its count to `~/lab/week.txt`.
setup: |
  mkdir -p /home/learner/lab
  redis-cli DEL seen:d1 seen:d2 seen:d3 seen:week >/dev/null
  redis-cli PFADD seen:d1 a b >/dev/null
  redis-cli PFADD seen:d2 b c d >/dev/null
  redis-cli PFADD seen:d3 a e >/dev/null
hints:
  - '`PFMERGE seen:week seen:d1 seen:d2 seen:d3`'
checks:
  - name: week.txt says 5
    run: cat /home/learner/lab/week.txt
    expect: "5"
  - name: seen:week counts 5
    run: redis-cli --raw PFCOUNT seen:week
    expect: "5"
solution: |
  redis-cli PFMERGE seen:week seen:d1 seen:d2 seen:d3
  redis-cli --raw PFCOUNT seen:week > ~/lab/week.txt
```
