---
id: adding-samples
title: Adding samples
summary: "Write samples with TS.ADD, with the server's clock or your own timestamp, creating the series on the way; resolve duplicates with ON_DUPLICATE; insert out of order and know what it costs; write to many series at once with TS.MADD; count with TS.INCRBY and TS.DECRBY; and read the newest sample with TS.GET."
minutes: 30
objectives:
  - Add samples with `TS.ADD`, with `*` or an explicit timestamp, and create a series on first write
  - Resolve a duplicate with `ON_DUPLICATE`, and see `IGNORE` drop near-repeats
  - Insert out of order, and know when retention rejects a sample
  - Write several series in one command with `TS.MADD`
  - Keep counters with `TS.INCRBY` and `TS.DECRBY`, and read the latest sample with `TS.GET`
sources:
  - title: "TS.ADD"
    url: https://redis.io/docs/latest/commands/ts.add/
  - title: "Out-of-order performance"
    url: https://redis.io/docs/latest/develop/data-types/timeseries/out-of-order_performance_considerations/
  - title: "TS.INCRBY"
    url: https://redis.io/docs/latest/commands/ts.incrby/
---

## TS.ADD

`TS.ADD key timestamp value` appends a sample and returns its timestamp. `*` uses the server's clock, which suits a value measured now; an explicit timestamp suits values measured elsewhere and sent later:

```console runnable
$ redis-cli TS.ADD cpu:web1 1767225600000 12.5 LABELS host web1 kind cpu
(integer) 1767225600000

$ redis-cli TS.ADD cpu:web1 1767225660000 14
(integer) 1767225660000

$ redis-cli TS.ADD cpu:web1 '*' 9 > /dev/null; redis-cli TS.INFO cpu:web1 | grep -A1 -x totalSamples
totalSamples
3
```

The first call created the series, with the labels given. `TS.ADD` accepts every `TS.CREATE` option and applies them only when it creates the key.

## Duplicates

A second sample at a timestamp that already has one follows the series' duplicate policy, `BLOCK` by default. `ON_DUPLICATE policy` overrides it for one call:

```console runnable
$ redis-cli TS.ADD cpu:web1 1767225660000 30
(error) ERR TSDB: Error at upsert, update is not supported when DUPLICATE_POLICY is set to BLOCK mode, or either current or new value is NaN and DUPLICATE_POLICY is MAX/MIN/SUM

$ redis-cli TS.ADD cpu:web1 1767225660000 30 ON_DUPLICATE MAX
(integer) 1767225660000

$ redis-cli TS.RANGE cpu:web1 1767225660000 1767225660000
1) 1) (integer) 1767225660000
   2) 30
```

A series created with `IGNORE maxTimeDiff maxValDiff` silently drops a sample that is close in both time and value to the last one, and returns the last sample's timestamp instead. It needs `DUPLICATE_POLICY LAST`:

```console runnable
$ redis-cli TS.CREATE door IGNORE 60000 0.5 DUPLICATE_POLICY LAST
OK

$ redis-cli TS.ADD door 1000 10
(integer) 1000

$ redis-cli TS.ADD door 30000 10.2
(integer) 1000

$ redis-cli TS.ADD door 40000 12
(integer) 40000

$ redis-cli TS.RANGE door - +
1) 1) (integer) 1000
   2) 10
2) 1) (integer) 40000
   2) 12
```

## Out of order

Samples may arrive late, from a buffer or a retry. `TS.ADD` accepts a timestamp older than the newest and puts the sample in order:

```console runnable
$ redis-cli TS.ADD late 5000 1
(integer) 5000

$ redis-cli TS.ADD late 3000 2
(integer) 3000

$ redis-cli TS.RANGE late - +
1) 1) (integer) 3000
   2) 2
2) 1) (integer) 5000
   2) 1
```

An in-order append writes to the end of the last chunk. An out-of-order sample has to find its chunk and decompress and recompress it, which costs more the further back it lands; the docs' [out-of-order performance](https://redis.io/docs/latest/develop/data-types/timeseries/out-of-order_performance_considerations/) page measures it. Mostly in-order writes with a few stragglers are fine.

Retention sets a limit: a sample older than the retention window, counted back from the newest sample, is rejected:

```console runnable
$ redis-cli TS.CREATE short RETENTION 600000
OK

$ redis-cli TS.ADD short 1000000000 1
(integer) 1000000000

$ redis-cli TS.ADD short 1000000 2
(error) ERR TSDB: Timestamp is older than retention
```

## TS.MADD

`TS.MADD key timestamp value [key timestamp value ...]` writes samples to several series in one round trip, and replies per sample:

```console runnable
$ redis-cli TS.MADD cpu:web1 1767225720000 11 late 6000 3 nosuch 1 1
1) (integer) 1767225720000
2) (integer) 6000
3) (error) ERR TSDB: the key is not a TSDB key
```

Unlike `TS.ADD`, it does not create series: each one must exist.

## Counters

`TS.INCRBY key value [TIMESTAMP ts]` adds to the newest sample if the timestamp is the same, or appends a sample of the newest value plus `value` if it is later. `TS.DECRBY` subtracts. With a timestamp per minute, they count events per minute:

```console runnable
$ redis-cli TS.INCRBY hits 1 TIMESTAMP 60000
(integer) 60000

$ redis-cli TS.INCRBY hits 1 TIMESTAMP 60000
(integer) 60000

$ redis-cli TS.INCRBY hits 3 TIMESTAMP 120000
(integer) 120000

$ redis-cli TS.DECRBY hits 1 TIMESTAMP 120000
(integer) 120000

$ redis-cli TS.RANGE hits - +
1) 1) (integer) 60000
   2) 2
2) 1) (integer) 120000
   2) 4

$ redis-cli TS.INCRBY hits 1 TIMESTAMP 1000
(error) TSDB: timestamp must be equal to or higher than the maximum existing timestamp
```

The counter is cumulative: the second minute started from 2. A counter cannot go back in time. For "events in each minute" rather than a running total, add `1` per event with `TS.ADD ... ON_DUPLICATE SUM` instead.

## TS.GET

`TS.GET key` returns the newest sample, the live reading:

```console runnable
$ redis-cli TS.GET ts:sensor:3
1) (integer) 1767311940000
2) 23.02
```

```mistakes
- **Using * for values measured elsewhere.** The server's clock stamps arrival, not measurement; send the real timestamp.
- **Expecting TS.MADD to create series.** Create them first, or use TS.ADD.
- **Resending into a BLOCK series.** The resend errors; pick a policy or pass ON_DUPLICATE.
- **Backfilling far into the past at volume.** Out-of-order writes recompress chunks; load history in order.
- **Reading TS.INCRBY values as per-interval counts.** They are running totals.
```

## Practice

```quiz
id: as-madd
question: What does TS.MADD do when one of its keys does not exist?
options:
  - Creates it
  - text: Returns an error for that sample and writes the others
    correct: true
  - Fails the whole command
  - Skips it silently
explain: Replies are per sample.
```

```quiz
id: as-incr
question: A series has 5 at t=1000. What does TS.INCRBY k 2 TIMESTAMP 2000 write?
options:
  - 2 at 2000
  - text: 7 at 2000
    correct: true
  - 7 at 1000
  - An error
explain: It adds to the newest value.
```

```task
id: as-batch
title: Load a batch
goal: |
  The series `power:a` and `power:b` exist. In one command, add the reading 120 to `power:a` at timestamp 1767225600000 and 80 to `power:b` at the same timestamp. Then add a second reading of 130 to `power:a` at that same timestamp, keeping the higher value.
setup: |
  redis-cli DEL power:a power:b >/dev/null
  redis-cli TS.CREATE power:a LABELS kind power >/dev/null
  redis-cli TS.CREATE power:b LABELS kind power >/dev/null
hints:
  - "`redis-cli TS.MADD power:a 1767225600000 120 power:b 1767225600000 80`"
  - "`redis-cli TS.ADD power:a 1767225600000 130 ON_DUPLICATE MAX`"
checks:
  - name: power:a holds 130
    run: redis-cli TS.GET power:a | tail -1
    expect: "130"
  - name: power:b holds 80
    run: redis-cli TS.GET power:b | tail -1
    expect: "80"
solution: |
  redis-cli TS.MADD power:a 1767225600000 120 power:b 1767225600000 80
  redis-cli TS.ADD power:a 1767225600000 130 ON_DUPLICATE MAX
```

```task
id: as-count
title: Count logins
goal: |
  Count logins per minute in a running counter `logins`: two logins in the minute starting at 60000 and one in the minute starting at 120000, using `TS.INCRBY` with those timestamps.
setup: redis-cli DEL logins >/dev/null
hints:
  - "`redis-cli TS.INCRBY logins 1 TIMESTAMP 60000`, twice."
checks:
  - name: the counter reads 2 then 3
    run: redis-cli TS.RANGE logins - + | tr '\n' ' '
    expect: "60000 2 120000 3 "
solution: |
  redis-cli TS.INCRBY logins 1 TIMESTAMP 60000
  redis-cli TS.INCRBY logins 1 TIMESTAMP 60000
  redis-cli TS.INCRBY logins 1 TIMESTAMP 120000
```
