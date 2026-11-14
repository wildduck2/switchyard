---
id: querying-ranges
title: Querying ranges
summary: "Read samples with TS.RANGE and TS.REVRANGE: whole ranges or slices, filtered by timestamps or values, and aggregated into buckets with every aggregator, ALIGN, BUCKETTIMESTAMP and EMPTY. Read several series side by side with 8.10's TS.NRANGE and TS.NREVRANGE, and wait for new samples with TS.READ."
minutes: 35
objectives:
  - Read a range with `TS.RANGE` and `TS.REVRANGE`, with `-`, `+` and `COUNT`
  - Filter samples with `FILTER_BY_TS` and `FILTER_BY_VALUE`
  - Aggregate into buckets with every aggregator, and shape buckets with `ALIGN`, `BUCKETTIMESTAMP` and `EMPTY`
  - Read several series pivoted by timestamp with `TS.NRANGE` and `TS.NREVRANGE` (8.10)
  - Read new samples, and wait for them, with `TS.READ` (8.10)
sources:
  - title: "TS.RANGE"
    url: https://redis.io/docs/latest/commands/ts.range/
  - title: "TS.NRANGE"
    url: https://redis.io/docs/latest/commands/ts.nrange/
  - title: "TS.READ"
    url: https://redis.io/docs/latest/commands/ts.read/
---

## TS.RANGE

`TS.RANGE key from to` returns the samples between two timestamps, oldest first; `-` and `+` mean the first and last. `TS.REVRANGE` returns newest first, and `COUNT n` stops after `n`:

```console runnable
$ redis-cli TS.RANGE ts:sensor:1 - + COUNT 3
1) 1) (integer) 1767225600000
   2) 21.24
2) 1) (integer) 1767225660000
   2) 21.08
3) 1) (integer) 1767225720000
   2) 21.27

$ redis-cli TS.REVRANGE ts:sensor:1 - + COUNT 2
1) 1) (integer) 1767311940000
   2) 20.59
2) 1) (integer) 1767311880000
   2) 20.6
```

The lab's day runs from 1767225600000, midnight on 1 January 2026 in UTC, to 1767311940000, one sample a minute.

## Filters

`FILTER_BY_TS ts...` keeps only the listed timestamps, and `FILTER_BY_VALUE min max` only values in a range:

```console runnable
$ redis-cli TS.RANGE ts:sensor:1 - + FILTER_BY_TS 1767225600000 1767225720000
1) 1) (integer) 1767225600000
   2) 21.24
2) 1) (integer) 1767225720000
   2) 21.27

$ redis-cli TS.RANGE ts:sensor:1 - + FILTER_BY_VALUE 24.45 100
1) 1) (integer) 1767245640000
   2) 24.46
2) 1) (integer) 1767246060000
   2) 24.45
3) 1) (integer) 1767246420000
   2) 24.46
4) 1) (integer) 1767247560000
   2) 24.48
5) 1) (integer) 1767248460000
   2) 24.49
```

The second shows every minute the kitchen reached 24.45 degrees or more.

## Aggregation

`AGGREGATION aggregator bucketDuration` splits the range into buckets of that many milliseconds and returns one value per bucket, stamped with the bucket's start:

```console runnable
$ redis-cli TS.RANGE ts:sensor:1 - + AGGREGATION avg 21600000
1) 1) (integer) 1767225600000
   2) 22.92180555555555
2) 1) (integer) 1767247200000
   2) 22.93544444444445
3) 1) (integer) 1767268800000
   2) 19.083249999999982
4) 1) (integer) 1767290400000
   2) 19.063027777777783
```

Four six-hour averages: warm during the day, cooler at night. The aggregators:

| Aggregator | Gives |
|---|---|
| `avg`, `sum`, `min`, `max` | as named |
| `range` | max minus min |
| `count` | samples in the bucket; `countnan` and `countall` count NaN and all |
| `first`, `last` | the earliest and latest value |
| `std.p`, `std.s`, `var.p`, `var.s` | population and sample standard deviation and variance |
| `twa` | time-weighted average, which weights each value by how long it held |

```console runnable
$ for a in min max range std.p twa; do echo "$a $(redis-cli TS.RANGE ts:sensor:1 - + AGGREGATION $a 86400000 | tail -1)"; done
min 17.53
max 24.49
range 6.959999999999997
std.p 2.1580482404907158
twa 21.000941626129258
```

`twa` matters for irregular samples: a value that held for an hour counts more than one that held for a second, where `avg` counts them equally.

## Shaping buckets

`ALIGN` sets where buckets start: `start` at the query's start (which must then be a timestamp, not `-`), `end` at its end, or a timestamp; the default is 0, the epoch. `BUCKETTIMESTAMP` stamps each bucket with its `start` (default), `end` or `mid`, and must come right after the aggregation. `EMPTY` returns empty buckets too, which charts need to show gaps:

```console runnable
$ redis-cli TS.RANGE ts:sensor:1 1767225630000 + ALIGN start AGGREGATION max 3600000 BUCKETTIMESTAMP mid COUNT 2
1) 1) (integer) 1767227430000
   2) 22.18
2) 1) (integer) 1767231030000
   2) 22.82

$ redis-cli TS.DEL ts:sensor:2 1767225660000 1767225779999
(integer) 2

$ redis-cli TS.RANGE ts:sensor:2 1767225600000 1767225840000 AGGREGATION max 60000 EMPTY
1) 1) (integer) 1767225600000
   2) 45.23
2) 1) (integer) 1767225660000
   2) NaN
3) 1) (integer) 1767225720000
   2) NaN
4) 1) (integer) 1767225780000
   2) 44.82
5) 1) (integer) 1767225840000
   2) 45.33
```

Two minutes were deleted from the humidity series; with `EMPTY` their buckets come back with `NaN` instead of disappearing.

## TS.NRANGE and TS.NREVRANGE

`TS.NRANGE numkeys key... from to` (8.10) reads several series over the same range and returns one row per timestamp, with a column per key, ready for a table or a chart. With aggregation, each key gets its own aggregator:

```console runnable
$ redis-cli TS.NRANGE 2 ts:sensor:1 ts:sensor:3 - + COUNT 3
1) 1) (integer) 1767225600000
   2) 1) 21.24
      2) 23.13
2) 1) (integer) 1767225660000
   2) 1) 21.08
      2) 23.04
3) 1) (integer) 1767225720000
   2) 1) 21.27
      2) 23.05

$ redis-cli TS.NRANGE 2 ts:sensor:1 ts:sensor:3 - + AGGREGATION avg max 21600000 COUNT 2
1) 1) (integer) 1767225600000
   2) 1) 22.92180555555555
      2) 26.45
2) 1) (integer) 1767247200000
   2) 1) 22.93544444444445
      2) 26.49
```

The kitchen and office temperatures side by side; then each six hours' kitchen average beside the office maximum. `TS.NREVRANGE` runs newest first. In a cluster the keys must share a slot.

## TS.READ

`TS.READ key timestamp [MAX_COUNT n]` (8.10) returns the samples at or after a timestamp, the way a consumer catches up. `BLOCK ms min_count` waits until at least `min_count` such samples exist, like `XREAD BLOCK` on a stream ([[streams]]):

```console runnable
$ redis-cli TS.READ ts:sensor:1 1767311880000
1) 1) (integer) 1767311880000
   2) 20.6
2) 1) (integer) 1767311940000
   2) 20.59

$ (sleep 0.5; redis-cli TS.ADD ts:sensor:1 1767312000000 21.5 > /dev/null) & redis-cli TS.READ ts:sensor:1 1767312000000 BLOCK 5000 1; wait
1) 1) (integer) 1767312000000
   2) 21.5
```

The second call waited until a writer added the next minute's sample, then returned it. A dashboard can keep one `TS.READ ... BLOCK` open per series and redraw as samples arrive, passing the last timestamp seen plus one each time.

```mistakes
- **Using - with ALIGN start.** start alignment needs an explicit from timestamp.
- **Putting BUCKETTIMESTAMP anywhere.** It must follow the AGGREGATION arguments directly.
- **Charting without EMPTY.** Missing buckets vanish and the line joins across the gap.
- **Averaging irregular samples with avg.** Use twa to weight by time.
- **Giving TS.NRANGE one aggregator for several keys.** It takes one per key.
```

## Practice

```quiz
id: qr-twa
question: A value of 10 held for 59 minutes, then 100 for 1 minute. Which aggregator gives about 11.5 for the hour?
options:
  - avg
  - text: twa
    correct: true
  - max
  - last
explain: avg would give 55.
```

```quiz
id: qr-empty
question: What does EMPTY add to an aggregated range?
options:
  - Empty series
  - text: Buckets with no samples, reported as NaN
    correct: true
  - A blank first row
  - Nothing in 8.10
explain: Charts need gaps to show as gaps.
```

```task
id: qr-hourly
title: Hourly maximum humidity
goal: |
  Write the maximum humidity in the office, `ts:sensor:4`, for each hour of the lab's day, as `TS.RANGE` prints it with `--raw`, to `~/lab/hourly.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli --raw TS.RANGE ts:sensor:4 - + AGGREGATION max 3600000 > ~/lab/hourly.txt`"
checks:
  - name: 24 buckets
    run: echo $(( $(wc -l < /home/learner/lab/hourly.txt) / 2 ))
    expect: "24"
  - name: the file matches the aggregation
    run: test "$(cat /home/learner/lab/hourly.txt)" = "$(redis-cli --raw TS.RANGE ts:sensor:4 - + AGGREGATION max 3600000)" && echo match
    expect: match
solution: |
  redis-cli --raw TS.RANGE ts:sensor:4 - + AGGREGATION max 3600000 > ~/lab/hourly.txt
```

```task
id: qr-side
title: Side by side
goal: |
  Write the six-hour average of both humidity series, `ts:sensor:2` and `ts:sensor:4`, side by side in one command, as `TS.NRANGE` prints it with `--raw`, to `~/lab/side.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli --raw TS.NRANGE 2 ts:sensor:2 ts:sensor:4 - + AGGREGATION avg avg 21600000`"
checks:
  - name: four rows of three values
    run: wc -l < /home/learner/lab/side.txt | tr -d ' '
    expect: "12"
  - name: the file matches the query
    run: test "$(cat /home/learner/lab/side.txt)" = "$(redis-cli --raw TS.NRANGE 2 ts:sensor:2 ts:sensor:4 - + AGGREGATION avg avg 21600000)" && echo match
    expect: match
solution: |
  redis-cli --raw TS.NRANGE 2 ts:sensor:2 ts:sensor:4 - + AGGREGATION avg avg 21600000 > ~/lab/side.txt
```
