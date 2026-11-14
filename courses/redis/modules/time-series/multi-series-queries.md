---
id: multi-series-queries
title: Labels and multi-series queries
summary: "Find and query many series by their labels: the filter language (=, !=, lists, present and absent), TS.QUERYINDEX to list matching keys, 8.10's TS.QUERYLABELS to list label names and values, TS.MGET for the latest sample of each, and TS.MRANGE and TS.MREVRANGE for ranges, with WITHLABELS, SELECTED_LABELS and GROUPBY ... REDUCE to combine series."
minutes: 30
objectives:
  - Write label filters with `=`, `!=`, lists, and present or absent labels
  - List matching series with `TS.QUERYINDEX`, and label names and values with `TS.QUERYLABELS` (8.10)
  - Read the latest sample of many series with `TS.MGET`
  - Read ranges of many series with `TS.MRANGE` and `TS.MREVRANGE`
  - Combine series with `GROUPBY label REDUCE reducer`
sources:
  - title: "TS.MRANGE"
    url: https://redis.io/docs/latest/commands/ts.mrange/
  - title: "TS.QUERYINDEX"
    url: https://redis.io/docs/latest/commands/ts.queryindex/
  - title: "TS.QUERYLABELS"
    url: https://redis.io/docs/latest/commands/ts.querylabels/
  - title: "TS.MGET"
    url: https://redis.io/docs/latest/commands/ts.mget/
---

## Labels and filters

Every series can carry labels. The lab's four:

| Key | room | kind | sensor |
|---|---|---|---|
| `ts:sensor:1` | kitchen | temperature | 1 |
| `ts:sensor:2` | kitchen | humidity | 2 |
| `ts:sensor:3` | office | temperature | 3 |
| `ts:sensor:4` | office | humidity | 4 |

Multi-series commands take `FILTER` expressions over labels, all of which must hold:

- `label=value` and `label!=value`
- `label=(a,b)` and `label!=(a,b)`, any of a list
- `label=` the label is absent, and `label!=` it is present

At least one filter must be an `=` with a value, so a query never scans every series.

## TS.QUERYINDEX and TS.QUERYLABELS

`TS.QUERYINDEX filter...` lists the keys that match:

```console runnable
$ redis-cli TS.QUERYINDEX kind=temperature
1) "ts:sensor:1"
2) "ts:sensor:3"

$ redis-cli TS.QUERYINDEX room=office 'sensor!=(3)'
1) "ts:sensor:4"

$ redis-cli TS.QUERYINDEX room!=kitchen
(error) ERR TSDB: please provide at least one matcher
```

`TS.QUERYLABELS` (8.10) lists label names, or the values of one label, across all series or those matching a filter, which is what a dashboard's drop-downs need:

```console runnable
$ redis-cli TS.QUERYLABELS LABELS
1) "kind"
2) "room"
3) "sensor"

$ redis-cli TS.QUERYLABELS VALUES room
1) "kitchen"
2) "office"

$ redis-cli TS.QUERYLABELS VALUES kind FILTER room=office
1) "humidity"
2) "temperature"
```

## TS.MGET

`TS.MGET [WITHLABELS | SELECTED_LABELS label...] FILTER filter...` returns the newest sample of every matching series, the "current readings" panel of a dashboard:

```console runnable
$ redis-cli TS.MGET FILTER kind=temperature
1) 1) "ts:sensor:1"
   2) (empty array)
   3) 1) (integer) 1767311940000
      2) 20.59
2) 1) "ts:sensor:3"
   2) (empty array)
   3) 1) (integer) 1767311940000
      2) 23.02

$ redis-cli TS.MGET SELECTED_LABELS room FILTER kind=humidity
1) 1) "ts:sensor:2"
   2) 1) 1) "room"
         2) "kitchen"
   3) 1) (integer) 1767311940000
      2) 45.31
2) 1) "ts:sensor:4"
   2) 1) 1) "room"
         2) "office"
   3) 1) (integer) 1767311940000
      2) 39.67
```

Each entry is the key, its labels (empty unless asked for), and the sample. `WITHLABELS` returns all of them; `SELECTED_LABELS` only those named.

## TS.MRANGE

`TS.MRANGE from to [options] FILTER filter...` is `TS.RANGE` over every matching series, with the same filters and aggregation. `TS.MREVRANGE` runs newest first:

```console runnable
$ redis-cli TS.MRANGE - + AGGREGATION avg 86400000 FILTER kind=temperature
1) 1) "ts:sensor:1"
   2) (empty array)
   3) 1) 1) (integer) 1767225600000
         2) 21.000881944444444
2) 1) "ts:sensor:3"
   2) (empty array)
   3) 1) 1) (integer) 1767225600000
         2) 23.006076388888868

$ redis-cli TS.MREVRANGE - + COUNT 1 FILTER room=office
1) 1) "ts:sensor:3"
   2) (empty array)
   3) 1) 1) (integer) 1767311940000
         2) 23.02
2) 1) "ts:sensor:4"
   2) (empty array)
   3) 1) 1) (integer) 1767311940000
         2) 39.67
```

The day's average temperature in each room, then the last reading of each office series.

## GROUPBY and REDUCE

`GROUPBY label REDUCE reducer` merges the matching series that share a label value into one series per value. The reducers are those of `AGGREGATION`: `avg`, `sum`, `min`, `max`, `range`, `count`, `std.p` and the rest:

```console runnable
$ redis-cli TS.MRANGE - + AGGREGATION max 86400000 WITHLABELS FILTER 'sensor=(1,2,3,4)' GROUPBY kind REDUCE max
1) 1) "kind=humidity"
   2) 1) 1) "kind"
         2) "humidity"
      2) 1) "__reducer__"
         2) "max"
      3) 1) "__source__"
         2) "ts:sensor:2,ts:sensor:4"
   3) 1) 1) (integer) 1767225600000
         2) 48.49
2) 1) "kind=temperature"
   2) 1) 1) "kind"
         2) "temperature"
      2) 1) "__reducer__"
         2) "max"
      3) 1) "__source__"
         2) "ts:sensor:1,ts:sensor:3"
   3) 1) 1) (integer) 1767225600000
         2) 26.49
```

The day's highest humidity and temperature across both rooms. Aggregation runs on each series first, then `REDUCE` combines the series at each timestamp. With `WITHLABELS`, `__source__` names the series that went into each group. With hundreds of hosts labelled by region, `GROUPBY region REDUCE sum` turns them into one line per region.

In a cluster these commands fan out to every shard, so labels, not key names, decide which series take part.

```mistakes
- **Filtering only with !=.** At least one label=value is required.
- **Expecting GROUPBY to aggregate over time.** AGGREGATION buckets time; REDUCE combines series.
- **Reading series by key pattern.** Use labels; they are indexed, key names are not.
- **Asking WITHLABELS on large fleets for a chart.** SELECTED_LABELS returns only what you need.
```

## Practice

```quiz
id: ms-filter
question: Which filter matches series that have no room label?
options:
  - room!=
  - text: room=
    correct: true
  - '!room'
  - room=()
explain: room= is absent, room!= is present.
```

```quiz
id: ms-groupby
question: What does GROUPBY room REDUCE sum do in TS.MRANGE?
options:
  - Sums each series over time
  - text: Adds together the series that share a room value, timestamp by timestamp
    correct: true
  - Counts the rooms
  - Sorts series by room
explain: AGGREGATION handles time; REDUCE handles series.
```

```task
id: ms-now
title: Current readings
goal: |
  Write the latest sample of every kitchen series, with only their `kind` label, as `TS.MGET` prints it with `--raw`, to `~/lab/now.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli --raw TS.MGET SELECTED_LABELS kind FILTER room=kitchen > ~/lab/now.txt`"
checks:
  - name: both kitchen kinds are there
    run: grep -c -x -e temperature -e humidity /home/learner/lab/now.txt
    expect: "2"
  - name: no room labels were returned
    run: grep -c -x room /home/learner/lab/now.txt
    expect: "0"
solution: |
  redis-cli --raw TS.MGET SELECTED_LABELS kind FILTER room=kitchen > ~/lab/now.txt
```

```task
id: ms-rooms
title: Average temperature per room
goal: |
  Write, for each room, the average of its temperature over each six hours, as one series per room from `TS.MRANGE` with `GROUPBY room REDUCE avg`, printed with `--raw`, to `~/lab/rooms.txt`.
setup: mkdir -p /home/learner/lab
hints:
  - "`redis-cli --raw TS.MRANGE - + AGGREGATION avg 21600000 FILTER kind=temperature GROUPBY room REDUCE avg`"
checks:
  - name: two room groups
    run: grep -c '^room=' /home/learner/lab/rooms.txt
    expect: "2"
  - name: the file matches the query
    run: test "$(cat /home/learner/lab/rooms.txt)" = "$(redis-cli --raw TS.MRANGE - + AGGREGATION avg 21600000 FILTER kind=temperature GROUPBY room REDUCE avg)" && echo match
    expect: match
solution: |
  redis-cli --raw TS.MRANGE - + AGGREGATION avg 21600000 FILTER kind=temperature GROUPBY room REDUCE avg > ~/lab/rooms.txt
```
