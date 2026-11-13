---
id: creating-series
title: Creating time series
summary: "Meet the time series type, a key holding timestamped numbers in compressed chunks with labels for finding it. Read the lab's four sensor series with TS.INFO, create series with TS.CREATE and its options (RETENTION, DUPLICATE_POLICY, IGNORE, LABELS, ENCODING, CHUNK_SIZE), change them with TS.ALTER, delete ranges with TS.DEL, and set server-wide defaults."
minutes: 30
objectives:
  - Explain what a time series key holds and which problems it suits
  - Read a series' state with `TS.INFO`
  - Create a series with `TS.CREATE` and every option, and change it with `TS.ALTER`
  - Delete a range of samples with `TS.DEL`
  - Read and set the `ts-*` defaults
sources:
  - title: "Time series"
    url: https://redis.io/docs/latest/develop/data-types/timeseries/
  - title: "Time series configuration"
    url: https://redis.io/docs/latest/develop/data-types/timeseries/configuration/
  - title: "Time series use cases"
    url: https://redis.io/docs/latest/develop/data-types/timeseries/use_cases/
  - title: "TS.CREATE"
    url: https://redis.io/docs/latest/commands/ts.create/
---

## A time series

A **time series** is a key that holds samples: pairs of a timestamp in milliseconds and a number, kept in time order. Sensor readings, request latencies, prices, queue depths and counters per minute are all time series. The type stores samples in compressed chunks, often a byte or two per sample, answers range queries with aggregation in one command, keeps itself trimmed to a retention window, and rolls detail up into coarser series automatically. A sorted set ([[sorted-sets]]) can hold timestamps too, but each member costs far more and every aggregation runs in the client.

The lab ships four series, a day of readings a minute apart from two rooms:

```console runnable
$ redis-cli --scan --pattern 'ts:*' | sort
ts:sensor:1
ts:sensor:2
ts:sensor:3
ts:sensor:4

$ redis-cli TYPE ts:sensor:1
TSDB-TYPE

$ redis-cli TS.INFO ts:sensor:1
 1) totalSamples
 2) (integer) 1440
 3) memoryUsage
 4) (integer) 13850
 5) firstTimestamp
 6) (integer) 1767225600000
 7) lastTimestamp
 8) (integer) 1767311940000
 9) retentionTime
10) (integer) 0
11) chunkCount
12) (integer) 3
13) chunkSize
14) (integer) 4096
15) chunkType
16) compressed
17) duplicatePolicy
18) block
19) labels
20) 1) 1) "room"
       2) "kitchen"
    2) 1) "kind"
       2) "temperature"
    3) 1) "sensor"
       2) "1"
21) sourceKey
22) (nil)
23) rules
24) (empty array)
25) ignoreMaxTimeDiff
26) (integer) 0
27) ignoreMaxValDiff
28) "0"
```

`TS.INFO` reports 1,440 samples, a day of minutes, in about 14 KB: under 10 bytes a sample, timestamps included. It also shows the first and last timestamps, the retention, the chunks, the duplicate policy and the **labels**, name and value pairs used to find series by what they measure rather than by key name.

## TS.CREATE

`TS.CREATE key [options]` creates an empty series. The options:

- `RETENTION ms`: samples older than this, counted back from the newest sample, are dropped. 0, the default, keeps everything.
- `DUPLICATE_POLICY policy`: what to do with a second sample at the same timestamp: `BLOCK` (the default, an error), `FIRST`, `LAST`, `MIN`, `MAX` or `SUM`.
- `IGNORE maxTimeDiff maxValDiff`: drop a new sample that comes within that many milliseconds and that much value of the last one, to thin out sensors that repeat themselves.
- `LABELS name value ...`: the series' labels.
- `ENCODING COMPRESSED|UNCOMPRESSED`: compressed by default; uncompressed is a little faster to write and much bigger.
- `CHUNK_SIZE bytes`: the size of each chunk, 4096 by default.

```console runnable
$ redis-cli TS.CREATE temp:lab RETENTION 86400000 DUPLICATE_POLICY LAST LABELS room lab kind temperature
OK

$ redis-cli TS.CREATE temp:lab
(error) ERR TSDB: key already exists

$ redis-cli TS.INFO temp:lab
 1) totalSamples
 2) (integer) 0
 3) memoryUsage
 4) (integer) 5152
 5) firstTimestamp
 6) (integer) 0
 7) lastTimestamp
 8) (integer) 0
 9) retentionTime
10) (integer) 86400000
11) chunkCount
12) (integer) 1
13) chunkSize
14) (integer) 4096
15) chunkType
16) compressed
17) duplicatePolicy
18) last
19) labels
20) 1) 1) "room"
       2) "lab"
    2) 1) "kind"
       2) "temperature"
21) sourceKey
22) (nil)
23) rules
24) (empty array)
25) ignoreMaxTimeDiff
26) (integer) 0
27) ignoreMaxValDiff
28) "0"
```

A day of retention, a later reading overwrites an earlier one at the same time, and two labels. `TS.ADD` can also create a series on first write, with the same options, which the next lesson shows.

## TS.ALTER

`TS.ALTER key [options]` changes `RETENTION`, `CHUNK_SIZE`, `DUPLICATE_POLICY`, `IGNORE` and `LABELS`. `LABELS` replaces the whole set:

```console runnable
$ redis-cli TS.ALTER temp:lab RETENTION 604800000 LABELS room lab kind temperature floor 2
OK

$ redis-cli TS.INFO temp:lab | sed -n '/^retentionTime$/,+1p;/^labels$/,+6p'
retentionTime
604800000
labels
room
lab
kind
temperature
floor
2
```

The encoding cannot change; that needs a new series.

## TS.DEL and DEL

`TS.DEL key from to` deletes the samples in a time range and returns how many; `DEL` deletes the whole series:

```console runnable
$ redis-cli TS.DEL ts:sensor:1 1767225600000 1767229199999
(integer) 60

$ redis-cli TS.INFO ts:sensor:1 | grep -A1 -E '^(totalSamples|firstTimestamp)$'
totalSamples
1380
--
firstTimestamp
1767229200000
```

The first hour, 60 samples, is gone.

## Defaults

The defaults for new series are server settings named `ts-*`, read with `CONFIG GET` and set with `CONFIG SET` or in `redis.conf`, as for the query engine:

```console runnable
$ redis-cli CONFIG GET ts-retention-policy
1) "ts-retention-policy"
2) "0"

$ redis-cli CONFIG GET ts-duplicate-policy
1) "ts-duplicate-policy"
2) "block"
```

`ts-chunk-size-bytes`, `ts-encoding`, `ts-ignore-max-time-diff`, `ts-ignore-max-val-diff` and `ts-compaction-policy` (automatic compaction rules, in this module's last lesson) set the others. An option on `TS.CREATE` always wins over the default.

```mistakes
- **Keeping time series in sorted sets.** It works, but costs far more memory and leaves aggregation to the client.
- **Expecting retention to count from the wall clock.** It counts back from the series' newest sample.
- **Leaving DUPLICATE_POLICY at BLOCK for sensors that resend.** The resend is an error; choose LAST or FIRST.
- **Changing ENCODING with TS.ALTER.** It cannot change; create a new series.
- **Naming series without labels.** Labels are how multi-series queries find them.
```

## Practice

```quiz
id: cs-retention
question: A series has RETENTION 3600000. What is kept?
options:
  - Samples from the last hour of wall-clock time
  - text: Samples within an hour of the series' newest sample
    correct: true
  - The newest 3600000 samples
  - Everything for an hour, then nothing
explain: Retention is measured from the newest timestamp in the series.
```

```quiz
id: cs-dup
question: Which DUPLICATE_POLICY keeps the higher of two readings at the same timestamp?
options:
  - LAST
  - SUM
  - text: MAX
    correct: true
  - BLOCK
explain: BLOCK, the default, rejects the second one.
```

```task
id: cs-create
title: A pressure series
goal: |
  Create the series `pressure:roof` with a retention of 7 days, a duplicate policy that keeps the last sample, and the labels `room=roof` and `kind=pressure`.
setup: redis-cli DEL pressure:roof >/dev/null
hints:
  - "7 days is 604800000 ms."
  - "`redis-cli TS.CREATE pressure:roof RETENTION 604800000 DUPLICATE_POLICY LAST LABELS room roof kind pressure`"
checks:
  - name: retention is 7 days
    run: redis-cli TS.INFO pressure:roof | grep -A1 -x retentionTime | tail -1
    expect: "604800000"
  - name: the policy is last
    run: redis-cli TS.INFO pressure:roof | grep -A1 -x duplicatePolicy | tail -1
    expect: last
  - name: the labels are set
    run: redis-cli TS.QUERYINDEX room=roof kind=pressure
    expect: pressure:roof
solution: |
  redis-cli TS.CREATE pressure:roof RETENTION 604800000 DUPLICATE_POLICY LAST LABELS room roof kind pressure
```
