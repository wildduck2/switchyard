---
id: compaction-rules
title: Compaction rules
summary: "Keep detail for a short time and summaries for a long one: TS.CREATERULE aggregates every new sample of a source series into a destination series bucket by bucket, LATEST reads the bucket still open, TS.DELETERULE removes a rule, and different retentions on source and destinations make a tiered history. The ts-compaction-policy setting creates rules automatically."
minutes: 25
objectives:
  - Create a compaction rule with `TS.CREATERULE` and remove one with `TS.DELETERULE`
  - Explain when a bucket is written, and read the open one with `LATEST`
  - 'Design tiers of retention: raw for days, hourly for months'
  - 'Know the limits: one source per destination, no backfill of existing samples'
  - Create rules automatically with `ts-compaction-policy`
sources:
  - title: "TS.CREATERULE"
    url: https://redis.io/docs/latest/commands/ts.createrule/
  - title: "TS.DELETERULE"
    url: https://redis.io/docs/latest/commands/ts.deleterule/
  - title: "Time series configuration"
    url: https://redis.io/docs/latest/develop/data-types/timeseries/configuration/
---

## Why compact

A sensor sending a reading a second makes 86,400 samples a day. A week of them answers "what happened at 14:03 on Tuesday", and a year of them is mostly answering "what was the average in March", which needs far less. **Compaction** writes a summary series, such as one average per hour, while the detail arrives. The detail can then expire after days and the summary live for years.

## TS.CREATERULE

`TS.CREATERULE source destination AGGREGATION aggregator bucketDuration` aggregates the source's new samples into the destination. Both series must exist:

```console runnable
$ redis-cli TS.CREATE raw RETENTION 86400000 LABELS kind demo res raw
OK

$ redis-cli TS.CREATE raw:1h LABELS kind demo res 1h
OK

$ redis-cli TS.CREATE raw:1h:max LABELS kind demo res 1h
OK

$ redis-cli TS.CREATERULE raw raw:1h AGGREGATION avg 3600000
OK

$ redis-cli TS.CREATERULE raw raw:1h:max AGGREGATION max 3600000
OK

$ redis-cli TS.CREATERULE raw raw:1h AGGREGATION sum 3600000
(error) ERR TSDB: the destination key already has a src rule
```

A source can feed several destinations, each with its own aggregator and bucket; a destination takes one source. Three hours of minute readings, values cycling 0 to 9:

```console runnable
$ for i in $(seq 0 179); do redis-cli TS.ADD raw $((1767225600000 + i * 60000)) $((i % 10)) > /dev/null; done

$ redis-cli TS.RANGE raw:1h - +
1) 1) (integer) 1767225600000
   2) 4.5
2) 1) (integer) 1767229200000
   2) 4.5

$ redis-cli TS.RANGE raw:1h - + LATEST
1) 1) (integer) 1767225600000
   2) 4.5
2) 1) (integer) 1767229200000
   2) 4.5
3) 1) (integer) 1767232800000
   2) 4.5
```

Only two hours were written, although three were sent. A bucket is written when the first sample of the next bucket arrives, because until then more samples may come. `LATEST` computes the open bucket on the fly and includes it, which a live chart wants.

## Rules in TS.INFO

```console runnable
$ redis-cli TS.INFO raw | sed -n '/^rules$/,/^ignoreMaxTimeDiff$/p'
rules
raw:1h
3600000
AVG
0
raw:1h:max
3600000
MAX
0
ignoreMaxTimeDiff

$ redis-cli TS.INFO raw:1h | grep -A1 -x sourceKey
sourceKey
raw
```

The source lists its rules, each with its destination, bucket, aggregator and alignment; the destination names its source.

## TS.DELETERULE

`TS.DELETERULE source destination` stops a rule. The destination keeps what it has:

```console runnable
$ redis-cli TS.DELETERULE raw raw:1h:max
OK

$ redis-cli TS.RANGE raw:1h:max - + | head -2
1767225600000
9
```

## Limits

- **No backfill.** A rule aggregates samples added after it exists. To summarize history, create the rule on an empty source and load the history through it, or aggregate with `TS.RANGE ... AGGREGATION` and write the results with `TS.MADD`.
- **Late samples.** A sample added out of order into a closed bucket recomputes that bucket in the destination.
- **Deleting the source.** `DEL` on the source deletes its rules; the destinations stay as plain series.

## Tiers

Retention per series makes tiers: raw samples for a day, hourly averages for 90 days, daily ones forever. Labels such as `res` above let `TS.MRANGE` pick the tier: `FILTER kind=demo res=1h`.

The `ts-compaction-policy` setting creates such tiers automatically. It lists aggregator, bucket and retention per tier, separated by semicolons, and applies to series that `TS.ADD`, `TS.INCRBY` or `TS.DECRBY` create on first write, not to `TS.CREATE`:

```console runnable
$ redis-cli CONFIG SET ts-compaction-policy 'avg:1h:90d;max:1d:0'
OK

$ redis-cli TS.ADD probe 1000 1
(integer) 1000

$ redis-cli --scan --pattern 'probe*' | sort
probe
probe_AVG_3600000
probe_MAX_86400000

$ redis-cli CONFIG SET ts-compaction-policy ''
OK
```

The destinations are named after the source, the aggregator and the bucket. Set the policy before data arrives; it does nothing for existing series.

```mistakes
- **Expecting a rule to summarize existing samples.** It only sees new ones.
- **Reading a compacted series without LATEST.** The current bucket is missing until the next one starts.
- **Feeding one destination from two sources.** A destination has one source rule.
- **Giving the destination a shorter retention than the source.** The summary should outlive the detail.
```

## Practice

```quiz
id: cr-open
question: Samples arrive from 10:00 to 10:40 into a source with an hourly rule. What does the destination hold?
options:
  - text: Nothing for 10:00 yet, unless read with LATEST
    correct: true
  - The 10:00 average so far
  - 40 samples
  - An error
explain: The bucket is written when an 11:00 sample arrives.
```

```quiz
id: cr-backfill
question: A rule is added to a series that already holds a year of data. What does the destination get?
options:
  - The year, aggregated
  - text: Only aggregates of samples added from now on
    correct: true
  - An error
  - The last day only
explain: Rules do not backfill.
```

```task
id: cr-tier
title: A daily tier
goal: |
  The series `meter` receives a reading a minute. Create a series `meter:daily` with the label `res=1d`, and a rule that writes the daily sum of `meter` into it.
setup: |
  redis-cli DEL meter meter:daily >/dev/null
  redis-cli TS.CREATE meter LABELS res raw >/dev/null
hints:
  - "`redis-cli TS.CREATE meter:daily LABELS res 1d`"
  - "`redis-cli TS.CREATERULE meter meter:daily AGGREGATION sum 86400000`"
checks:
  - name: meter:daily has meter as its source
    run: redis-cli TS.INFO meter:daily | grep -A1 -x sourceKey | tail -1
    expect: meter
  - name: the rule sums by day
    run: redis-cli TS.INFO meter | grep -A3 -x meter:daily | tr '\n' ' '
    expect: "meter:daily 86400000 SUM 0 "
solution: |
  redis-cli TS.CREATE meter:daily LABELS res 1d
  redis-cli TS.CREATERULE meter meter:daily AGGREGATION sum 86400000
```
