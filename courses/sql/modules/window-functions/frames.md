---
id: frames
title: "Frames"
summary: "The frame a window function actually sees: the two defaults and why an ORDER BY over a tied column hands every peer the same answer, ROWS against RANGE against GROUPS on the same eight rows, moving frames and the remaining total, RANGE over values and over an interval, the four EXCLUDE forms, what a frame costs in buffered rows, and the frame as the plan prints it."
minutes: 30
objectives:
  - State the default frame with and without an ORDER BY in the window
  - Fix a running total over a tied column by writing the frame as ROWS
  - Choose between ROWS, RANGE and GROUPS and predict the three answers
  - Build a moving window, a remaining total and a single offset row
  - Use RANGE with a numeric offset and with an interval, and read its restrictions
  - Apply EXCLUDE CURRENT ROW, GROUP, TIES and NO OTHERS
  - Read the frame in the plan and the storage it forces the node to keep
sources:
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
  - title: "PostgreSQL SELECT, WINDOW clause"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-WINDOW
resources:
  - title: "PostgreSQL window functions tutorial"
    url: https://www.postgresql.org/docs/18/tutorial-window.html
    kind: reference
  - title: "PostgreSQL window function processing"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-WINDOW
    kind: reference
---

A window function does not see the whole partition. It sees a *frame*: a stretch of the partition
defined relative to the current row. Every answer in the last two lessons came from a frame nobody
wrote down, and the two defaults are different enough that the same `sum` means two different things
depending on whether the window has an `ORDER BY`.

The frame clause is the third thing allowed inside the parentheses, after `PARTITION BY` and
`ORDER BY`. It is a mode — `ROWS`, `RANGE` or `GROUPS` — a start, an end, and optionally an
exclusion:

```text
{ ROWS | RANGE | GROUPS } BETWEEN <start> AND <end> [ EXCLUDE ... ]
```

where each of `<start>` and `<end>` is `UNBOUNDED PRECEDING`, `<offset> PRECEDING`, `CURRENT ROW`,
`<offset> FOLLOWING` or `UNBOUNDED FOLLOWING`. The mode decides what the offsets count: rows, values
of the order column, or peer groups.

The fixture has eight rows, with a tie at day 2 and another at day 9, and gaps between days 2 and 5
and between days 6 and 9. Every one of those features is there to make a frame visible.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ev CASCADE" \
    -c "CREATE TABLE ev (id int primary key, day int, at date, v int)" \
    -c "INSERT INTO ev VALUES (1,1,'2026-01-01',10),(2,2,'2026-01-02',20),(3,2,'2026-01-02',30),(4,5,'2026-01-05',40),(5,6,'2026-01-06',50),(6,9,'2026-01-09',60),(7,9,'2026-01-09',70),(8,10,'2026-01-10',80)" \
    -c "ANALYZE ev"
$ psql -c "select * from ev order by id"
 id | day |     at     | v  
----+-----+------------+----
  1 |   1 | 2026-01-01 | 10
  2 |   2 | 2026-01-02 | 20
  3 |   2 | 2026-01-02 | 30
  4 |   5 | 2026-01-05 | 40
  5 |   6 | 2026-01-06 | 50
  6 |   9 | 2026-01-09 | 60
  7 |   9 | 2026-01-09 | 70
  8 |  10 | 2026-01-10 | 80
(8 rows)
```

The eight values add up to `360`.

## The frame you get by default

With no `ORDER BY` in the window, the default frame is
`RANGE BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING` — the whole partition:

```console runnable
$ psql -c "select id, day, v, sum(v) over () as s from ev order by id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 | 360
  2 |   2 | 20 | 360
  3 |   2 | 30 | 360
  4 |   5 | 40 | 360
  5 |   6 | 50 | 360
  6 |   9 | 60 | 360
  7 |   9 | 70 | 360
  8 |  10 | 80 | 360
(8 rows)
```

Add an `ORDER BY` and the default becomes
`RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`. That is the running total from the last lesson
— except that `CURRENT ROW` in `RANGE` mode does not mean this row. It means *the last row that
compares equal to this one*:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 |  10
  2 |   2 | 20 |  60
  3 |   2 | 30 |  60
  4 |   5 | 40 | 100
  5 |   6 | 50 | 150
  6 |   9 | 60 | 280
  7 |   9 | 70 | 280
  8 |  10 | 80 | 360
(8 rows)
```

Rows 2 and 3 both show `60`, which is `10 + 20 + 30`: each of them sees the other, because they are
peers on day 2. Rows 6 and 7 both show `280`. Writing that frame out by hand gives the identical
result, which is the point:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day range between unbounded preceding and current row) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 |  10
  2 |   2 | 20 |  60
  3 |   2 | 30 |  60
  4 |   5 | 40 | 100
  5 |   6 | 50 | 150
  6 |   9 | 60 | 280
  7 |   9 | 70 | 280
  8 |  10 | 80 | 360
(8 rows)
```

## ROWS, and the running total people meant

Change one word and the frame counts rows instead of comparing values:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day rows between unbounded preceding and current row) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 |  10
  2 |   2 | 20 |  30
  3 |   2 | 30 |  60
  4 |   5 | 40 | 100
  5 |   6 | 50 | 150
  6 |   9 | 60 | 210
  7 |   9 | 70 | 280
  8 |  10 | 80 | 360
(8 rows)
```

Now every row has its own number — `10`, `30`, `60`, … — because `CURRENT ROW` in `ROWS` mode means
exactly this row, ties or no ties. The last row still reaches `360`, so the two frames agree at the
end of the partition and disagree everywhere a tie occurs.

This is the fix for the problem the previous lesson left open. A running total over a column with
duplicates needs either a tie-breaker in the order or `ROWS` in the frame, and `ROWS` is the one
that keeps working when the duplicates are genuine.

The same distinction turns up wherever an aggregate is read as *so far*:

```console runnable
$ psql -c "select id, day, v, max(v) over (order by day rows between unbounded preceding and current row) as running_max, max(v) over () as overall from ev order by day, id"
 id | day | v  | running_max | overall 
----+-----+----+-------------+---------
  1 |   1 | 10 |          10 |      80
  2 |   2 | 20 |          20 |      80
  3 |   2 | 30 |          30 |      80
  4 |   5 | 40 |          40 |      80
  5 |   6 | 50 |          50 |      80
  6 |   9 | 60 |          60 |      80
  7 |   9 | 70 |          70 |      80
  8 |  10 | 80 |          80 |      80
(8 rows)
```

`running_max` is the largest value seen up to here; `overall` is the largest in the partition. Same
function, same column, two frames.

## The three modes, side by side

`1 PRECEDING AND CURRENT ROW` means three different things in the three modes. One statement shows
all of them:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day rows between 1 preceding and current row) as by_rows, sum(v) over (order by day range between 1 preceding and current row) as by_range, sum(v) over (order by day groups between 1 preceding and current row) as by_groups from ev order by day, id"
 id | day | v  | by_rows | by_range | by_groups 
----+-----+----+---------+----------+-----------
  1 |   1 | 10 |      10 |       10 |        10
  2 |   2 | 20 |      30 |       60 |        60
  3 |   2 | 30 |      50 |       60 |        60
  4 |   5 | 40 |      70 |       40 |        90
  5 |   6 | 50 |      90 |       90 |        90
  6 |   9 | 60 |     110 |      130 |       180
  7 |   9 | 70 |     130 |      130 |       180
  8 |  10 | 80 |     150 |      210 |       210
(8 rows)
```

Take row 4, the row for day 5, and read across. `by_rows` is `70`: this row and the one physically
before it, `40 + 30`. `by_range` is `40`: rows whose `day` is between `4` and `5`, and the only one
is this row — the gap in the data emptied the frame. `by_groups` is `90`: this peer group and the
one before it, which is day 2's pair, so `40 + 30 + 20`.

Row 6, day 9: `by_rows` is `110` (`60 + 50`), `by_range` is `130` (days 8 to 9, so both day-9 rows:
`60 + 70`), `by_groups` is `180` (day 6's group and day 9's group: `50 + 60 + 70`).

The rule to carry away:

- `ROWS` counts rows. Offsets are positions, the frame ignores ties and gaps, and it is what you
  want for a running total or a moving average over *rows*.
- `RANGE` compares values of the order column. `CURRENT ROW` extends to the last peer, offsets are
  arithmetic on the column, and a gap in the values makes the frame smaller.
- `GROUPS` counts peer groups. Offsets are numbers of distinct values, so a group is included
  whole or not at all.

## Moving frames

A frame with offsets on both sides follows the current row along:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day rows between 1 preceding and 1 following) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 |  30
  2 |   2 | 20 |  60
  3 |   2 | 30 |  90
  4 |   5 | 40 | 120
  5 |   6 | 50 | 150
  6 |   9 | 60 | 180
  7 |   9 | 70 | 210
  8 |  10 | 80 | 150
(8 rows)
```

Three rows wide in the middle, two at the ends: the first row has no predecessor, so its frame is
`10 + 20 = 30`, and the last has no successor, so it is `70 + 80 = 150`. A frame is never padded;
it is clipped at the ends of the partition.

The same frame under `avg` is a moving average:

```console runnable
$ psql -c "select id, v, round(avg(v) over (order by day rows between 1 preceding and 1 following), 2) as m from ev order by day, id"
 id | v  |   m   
----+----+-------
  1 | 10 | 15.00
  2 | 20 | 20.00
  3 | 30 | 30.00
  4 | 40 | 40.00
  5 | 50 | 50.00
  6 | 60 | 60.00
  7 | 70 | 70.00
  8 | 80 | 75.00
(8 rows)
```

`15.00` is the average of `10` and `20`; `75.00` is the average of `70` and `80`; the smooth middle
is the average of three consecutive values. Dividing by the frame's own row count rather than a
constant three is what makes the ends come out right, and `avg` does that for you.

A frame can also start at the current row and run to the end, which gives the total still to come:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day rows between current row and unbounded following) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 | 360
  2 |   2 | 20 | 350
  3 |   2 | 30 | 330
  4 |   5 | 40 | 300
  5 |   6 | 50 | 260
  6 |   9 | 60 | 210
  7 |   9 | 70 | 150
  8 |  10 | 80 |  80
(8 rows)
```

And both ends can sit on the same side, which picks out one row rather than a range:

```console runnable
$ psql -c "select id, v, sum(v) over (order by day rows between 2 preceding and 2 preceding) as s from ev order by day, id"
 id | v  | s  
----+----+----
  1 | 10 |   
  2 | 20 |   
  3 | 30 | 10
  4 | 40 | 20
  5 | 50 | 30
  6 | 60 | 40
  7 | 70 | 50
  8 | 80 | 60
(8 rows)
```

`s` is the `v` of the row two places back: row 3 sees row 1's `10`, row 8 sees row 6's `60`. The
first two rows have an empty frame, and the sum of nothing is null — not zero. (The `lag` function
in a later lesson of this module says the same thing without the frame, and with a default for the
ends.)

Two shorthands save typing. A frame clause with a start and no `BETWEEN` ends at the current row:

```console runnable
$ psql -c "select id, v, sum(v) over (order by day rows 1 preceding) as a, sum(v) over (order by day rows unbounded preceding) as b from ev order by day, id limit 4"
 id | v  | a  |  b  
----+----+----+-----
  1 | 10 | 10 |  10
  2 | 20 | 30 |  30
  3 | 30 | 50 |  60
  4 | 40 | 70 | 100
(4 rows)
```

`rows 1 preceding` is `rows between 1 preceding and current row`, and `rows unbounded preceding` is
the running total. The long form is worth writing anyway in anything someone else will read.

## RANGE over values

In `RANGE` mode an offset is added to and subtracted from the order column's value, so the frame is
a window in the data rather than in the row sequence:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day range between 1 preceding and 1 following) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 |  60
  2 |   2 | 20 |  60
  3 |   2 | 30 |  60
  4 |   5 | 40 |  90
  5 |   6 | 50 |  90
  6 |   9 | 60 | 210
  7 |   9 | 70 | 210
  8 |  10 | 80 | 210
(8 rows)
```

Day 1's frame is days 0 to 2, which is `10 + 20 + 30 = 60`. Day 5's frame is days 4 to 6: `40 + 50`.
Day 9's frame is days 8 to 10: `60 + 70 + 80 = 210`, and day 10 gets the same `210` because days 9
to 11 contain the same three rows. The gaps did the work — no row is in another's frame unless their
`day` values are within one of each other.

Widen it and watch the frames merge:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day range between 3 preceding and current row) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 |  10
  2 |   2 | 20 |  60
  3 |   2 | 30 |  60
  4 |   5 | 40 |  90
  5 |   6 | 50 |  90
  6 |   9 | 60 | 180
  7 |   9 | 70 | 180
  8 |  10 | 80 | 210
(8 rows)
```

The real use of a value range is time. On a `date` column the offset is an `interval`:

```console runnable
$ psql -c "select id, at, v, sum(v) over (order by at range between interval '1 day' preceding and current row) as s from ev order by at, id"
 id |     at     | v  |  s  
----+------------+----+-----
  1 | 2026-01-01 | 10 |  10
  2 | 2026-01-02 | 20 |  60
  3 | 2026-01-02 | 30 |  60
  4 | 2026-01-05 | 40 |  40
  5 | 2026-01-06 | 50 |  90
  6 | 2026-01-09 | 60 | 130
  7 | 2026-01-09 | 70 | 130
  8 | 2026-01-10 | 80 | 210
(8 rows)
```

That is a two-day trailing total, and it is correct across the gaps: the 5th sees only itself
because the 4th has no rows, while the 10th sees both of the 9th's rows and its own. A wider span
is the same statement with a bigger interval:

```console runnable
$ psql -c "select id, at, v, sum(v) over (order by at range between interval '4 days' preceding and current row) as s from ev order by at, id"
 id |     at     | v  |  s  
----+------------+----+-----
  1 | 2026-01-01 | 10 |  10
  2 | 2026-01-02 | 20 |  60
  3 | 2026-01-02 | 30 |  60
  4 | 2026-01-05 | 40 | 100
  5 | 2026-01-06 | 50 | 140
  6 | 2026-01-09 | 60 | 220
  7 | 2026-01-09 | 70 | 220
  8 | 2026-01-10 | 80 | 260
(8 rows)
```

No calendar table, no join, no generated series of days: a frame over the column's own values covers
the days that are missing from the data, which is exactly what a trailing total has to do.

An offset `RANGE` frame has two requirements. There must be exactly one `ORDER BY` column, because
the offset has to be added to something unambiguous:

```console runnable
$ psql -c "select id, sum(v) over (range between 1 preceding and 1 following) from ev"
ERROR:  RANGE with offset PRECEDING/FOLLOWING requires exactly one ORDER BY column
LINE 1: select id, sum(v) over (range between 1 preceding and 1 foll...
                               ^
$ psql -c "select id, sum(v) over (order by day, id range between 1 preceding and 1 following) from ev"
ERROR:  RANGE with offset PRECEDING/FOLLOWING requires exactly one ORDER BY column
LINE 1: select id, sum(v) over (order by day, id range between 1 pre...
                               ^
```

And that column's type must support the arithmetic:

```console runnable
$ psql -c "select id, sum(v) over (order by at::text range between 1 preceding and current row) from ev"
ERROR:  RANGE with offset PRECEDING/FOLLOWING is not supported for column type text
LINE 1: ... id, sum(v) over (order by at::text range between 1 precedin...
                                                             ^
```

Note that neither restriction applies to `RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW`, the
default — it compares rather than adds, so any orderable type and any number of order columns work.

## GROUPS over peer groups

`GROUPS` counts distinct values of the order column, which is useful when the data has ties you want
to treat as single steps:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day groups between 1 preceding and current row) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 |  10
  2 |   2 | 20 |  60
  3 |   2 | 30 |  60
  4 |   5 | 40 |  90
  5 |   6 | 50 |  90
  6 |   9 | 60 | 180
  7 |   9 | 70 | 180
  8 |  10 | 80 | 210
(8 rows)
```

Day 5 sees day 2's group and its own: `20 + 30 + 40 = 90`. Day 9 sees day 6's group and both of its
own rows: `50 + 60 + 70 = 180`. Compare that with the `RANGE` version above, which gave day 5 only
`40` — `GROUPS` steps over the gap, `RANGE` falls into it. If "the previous day that has data" is
what you mean, `GROUPS` is the mode that says it.

Peers also explain a pair of counts worth keeping in mind:

```console runnable
$ psql -c "select id, day, count(*) over (order by day rows between unbounded preceding and current row) as nth, count(*) over (order by day) as through_peers from ev order by day, id"
 id | day | nth | through_peers 
----+-----+-----+---------------
  1 |   1 |   1 |             1
  2 |   2 |   2 |             3
  3 |   2 |   3 |             3
  4 |   5 |   4 |             4
  5 |   6 |   5 |             5
  6 |   9 |   6 |             7
  7 |   9 |   7 |             7
  8 |  10 |   8 |             8
(8 rows)
```

`nth` counts rows and is a row number. `through_peers` uses the default `RANGE` frame and counts
rows through the end of the peer group — which is exactly what `rank` does, as the next lesson
shows. And the size of a peer group itself is a partition, not a frame:

```console runnable
$ psql -c "select id, day, count(*) over (partition by day) as peers from ev order by day, id"
 id | day | peers 
----+-----+-------
  1 |   1 |     1
  2 |   2 |     2
  3 |   2 |     2
  4 |   5 |     1
  5 |   6 |     1
  6 |   9 |     2
  7 |   9 |     2
  8 |  10 |     1
(8 rows)
```

## EXCLUDE

An exclusion removes rows from the frame after the start and end have been worked out. There are
four forms, and they are easiest to read over the whole partition, where the unexcluded answer is
always `360`:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day rows between unbounded preceding and unbounded following exclude current row) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 | 350
  2 |   2 | 20 | 340
  3 |   2 | 30 | 330
  4 |   5 | 40 | 320
  5 |   6 | 50 | 310
  6 |   9 | 60 | 300
  7 |   9 | 70 | 290
  8 |  10 | 80 | 280
(8 rows)
```

`EXCLUDE CURRENT ROW` drops this row: every `s` is `360` minus the row's own `v`. That is the
*everybody else* aggregate, and it is the shortest way to write "how does this row compare with the
rest":

```console runnable
$ psql -c "select id, v, round(avg(v) over (order by day rows between unbounded preceding and unbounded following exclude current row), 2) as others from ev order by day, id"
 id | v  | others 
----+----+--------
  1 | 10 |  50.00
  2 | 20 |  48.57
  3 | 30 |  47.14
  4 | 40 |  45.71
  5 | 50 |  44.29
  6 | 60 |  42.86
  7 | 70 |  41.43
  8 | 80 |  40.00
(8 rows)
```

Each `others` is the average of the other seven rows — `350/7` is `50.00` for the first, `280/7` is
`40.00` for the last.

`EXCLUDE GROUP` drops the current row and all its peers:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day rows between unbounded preceding and unbounded following exclude group) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 | 350
  2 |   2 | 20 | 310
  3 |   2 | 30 | 310
  4 |   5 | 40 | 320
  5 |   6 | 50 | 310
  6 |   9 | 60 | 230
  7 |   9 | 70 | 230
  8 |  10 | 80 | 280
(8 rows)
```

Rows 2 and 3 both show `310`, which is `360 - 20 - 30`: the whole day-2 group is gone, so the two
rows get the same answer. For the rows with no peers, `EXCLUDE GROUP` and `EXCLUDE CURRENT ROW`
agree — row 1 shows `350` in both.

`EXCLUDE TIES` is the opposite half: it drops the peers but keeps the current row:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day rows between unbounded preceding and unbounded following exclude ties) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 | 360
  2 |   2 | 20 | 330
  3 |   2 | 30 | 340
  4 |   5 | 40 | 360
  5 |   6 | 50 | 360
  6 |   9 | 60 | 290
  7 |   9 | 70 | 300
  8 |  10 | 80 | 360
(8 rows)
```

Row 2 shows `330`, which is `360 - 30` — its peer is gone and it is still there. A row with no peers
is unaffected and shows the full `360`.

`EXCLUDE NO OTHERS` is the default, spelled out:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day rows between unbounded preceding and unbounded following exclude no others) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 | 360
  2 |   2 | 20 | 360
  3 |   2 | 30 | 360
  4 |   5 | 40 | 360
  5 |   6 | 50 | 360
  6 |   9 | 60 | 360
  7 |   9 | 70 | 360
  8 |  10 | 80 | 360
(8 rows)
```

An exclusion works on any frame, not only the unbounded one:

```console runnable
$ psql -c "select id, day, v, sum(v) over (order by day range between unbounded preceding and current row exclude current row) as s from ev order by day, id"
 id | day | v  |  s  
----+-----+----+-----
  1 |   1 | 10 |    
  2 |   2 | 20 |  40
  3 |   2 | 30 |  30
  4 |   5 | 40 |  60
  5 |   6 | 50 | 100
  6 |   9 | 60 | 220
  7 |   9 | 70 | 210
  8 |  10 | 80 | 280
(8 rows)
```

Row 1's frame is itself, and excluding itself leaves nothing, so the sum is null. Row 2's frame is
rows 1 to 3 minus itself: `10 + 30 = 40`.

The exclusion is part of the frame clause, so there has to be a frame clause for it to be part of:

```console runnable
$ psql -c "select id, sum(v) over (order by day exclude current row) from ev"
ERROR:  syntax error at or near "exclude"
LINE 1: select id, sum(v) over (order by day exclude current row) fr...
                                             ^
```

Write the default frame out —
`range between unbounded preceding and current row exclude current row` — and it parses.

## Frames and partitions

A frame is always measured inside the current partition and never reaches past its edges:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS p2 CASCADE" \
    -c "CREATE TABLE p2 (g text, id int, v int)" \
    -c "INSERT INTO p2 VALUES ('a',1,10),('a',2,20),('b',3,30),('b',4,40)"
$ psql -c "select g, id, v, sum(v) over (partition by g order by id rows between 1 preceding and 1 following) as s from p2 order by g, id"
 g | id | v  | s  
---+----+----+----
 a |  1 | 10 | 30
 a |  2 | 20 | 30
 b |  3 | 30 | 70
 b |  4 | 40 | 70
(4 rows)
```

Row 2 of group `a` has a following row in the table — row 3 — but not in its partition, so its frame
stops at `30`. Asking for a frame larger than the partition is not an error; it is clipped:

```console runnable
$ psql -c "select g, id, v, sum(v) over (partition by g order by id rows between 5 preceding and 5 following) as s from p2 order by g, id"
 g | id | v  | s  
---+----+----+----
 a |  1 | 10 | 30
 a |  2 | 20 | 30
 b |  3 | 30 | 70
 b |  4 | 40 | 70
(4 rows)
```

## What a frame costs

The frame decides how many rows the window node has to keep in its tuplestore, and an analysed plan
reports it. Twenty thousand rows, ordered by the primary key so there is no sort to confuse the
picture:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, grp int, n int)" \
    -c "INSERT INTO big SELECT g, g % 50, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id rows between unbounded preceding and current row) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

`17kB`. The frame ends at the current row, so each row can be answered and released as it arrives.
Move the end of the frame to the end of the partition and nothing can be released until everything
has been read:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id rows between unbounded preceding and unbounded following) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
        Storage: Memory  Maximum Storage: 882kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

`882kB` — the whole result, the same figure `OVER ()` produced in the last lesson, and for the same
reason. A *moving* frame is cheap again, however wide, because only its own width has to be held:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id rows between 10 preceding and 10 following) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id ROWS BETWEEN '10'::bigint PRECEDING AND '10'::bigint FOLLOWING)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

`17kB` for a twenty-one row frame. The same holds for the `RANGE` version, which has to compare
values rather than count but still only buffers what the frame covers:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id range between 10 preceding and 10 following) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id RANGE BETWEEN 10 PRECEDING AND 10 FOLLOWING)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

So the expensive frames are the ones that have to see the future: anything ending in
`UNBOUNDED FOLLOWING`, and the unordered default which is exactly that. Over a result big enough,
the `Storage` line reads `Disk` instead of `Memory` and the figure is what was written out —
the same `work_mem` story as a sort, and [[query-tuning]] has the levers.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" -c "DROP TABLE IF EXISTS p2 CASCADE"
```

## The frame in the plan

The `Window:` line prints the frame whenever it is not the default:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(v) over (order by day rows between 1 preceding and 1 following) from ev"
WindowAgg
  Window: w1 AS (ORDER BY day ROWS BETWEEN '1'::bigint PRECEDING AND '1'::bigint FOLLOWING)
  ->  Sort
        Sort Key: day
        ->  Seq Scan on ev
```

The offsets appear as typed constants — `'1'::bigint` for `ROWS`, since a row offset is a count —
and an exclusion is printed too:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(v) over (order by day rows between unbounded preceding and unbounded following exclude ties) from ev"
WindowAgg
  Window: w1 AS (ORDER BY day ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING EXCLUDE TIES)
  ->  Sort
        Sort Key: day
        ->  Seq Scan on ev
```

The default frame is not printed at all:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(v) over (order by day) from ev"
WindowAgg
  Window: w1 AS (ORDER BY day)
  ->  Sort
        Sort Key: day
        ->  Seq Scan on ev
```

Which is itself useful to know: a `Window:` line with an `ORDER BY` and no frame is the
peer-extending `RANGE` default, and that is the plan of the bug people report as *my running total
repeats itself*.

## The errors

A frame start cannot come after its end, and the message names the clash:

```console runnable
$ psql -c "select id, sum(v) over (order by day rows between 1 following and current row) from ev"
ERROR:  frame starting from following row cannot have preceding rows
LINE 1: ...) over (order by day rows between 1 following and current ro...
                                                             ^
```

An offset is a distance, so it may not be negative — write `FOLLOWING` instead of a negative
`PRECEDING`:

```console runnable
$ psql -c "select id, sum(v) over (order by day rows between -1 preceding and current row) from ev"
ERROR:  frame starting offset must not be negative
```

And the start may not be `UNBOUNDED FOLLOWING`, which would be the end of the partition:

```console runnable
$ psql -c "select id, sum(v) over (order by day rows between unbounded following and unbounded following) from ev"
ERROR:  frame start cannot be UNBOUNDED FOLLOWING
LINE 1: select id, sum(v) over (order by day rows between unbounded ...
                                                          ^
```

## The other engines

SQLite implements the whole frame clause, including `GROUPS` and `EXCLUDE`:

```console runnable
$ sqlite3 ":memory:" "create table e (d int, v int); insert into e values (1,10),(2,20),(2,30),(5,40); select d, v, sum(v) over (order by d rows between unbounded preceding and current row), sum(v) over (order by d) from e order by d;"
1|10|10|10
2|20|30|60
2|30|60|60
5|40|100|100
$ sqlite3 ":memory:" "create table e (d int, v int); insert into e values (1,10),(2,20),(2,30),(5,40); select d, sum(v) over (order by d groups between 1 preceding and current row), sum(v) over (order by d rows between unbounded preceding and unbounded following exclude current row) from e order by d;"
1|10|90
2|60|80
2|60|70
5|90|60
```

The same `ROWS` against default-`RANGE` difference, the same `GROUPS` arithmetic, the same
*everybody else* sum. MySQL 8.4 has `ROWS` and `RANGE` with the same defaults, but neither of the
two newer forms:

```console runnable
$ mysql learner -N -B -e "drop table if exists e; create table e (d int, v int); insert into e values (1,10),(2,20),(2,30),(5,40); select d, v, sum(v) over (order by d rows between unbounded preceding and current row), sum(v) over (order by d) from e order by d; drop table e;"
1	10	10	10
2	20	30	60
2	30	60	60
5	40	100	100
$ mysql learner -N -B -e "drop table if exists e; create table e (d int, v int); insert into e values (1,10),(2,20),(2,30),(5,40); select d, sum(v) over (order by d groups between 1 preceding and current row) from e order by d; drop table e;"
ERROR 1235 (42000) at line 1: This version of MySQL doesn't yet support 'GROUPS'
$ mysql learner -N -B -e "drop table if exists e; create table e (d int, v int); insert into e values (1,10),(2,20),(2,30),(5,40); select d, sum(v) over (order by d rows between unbounded preceding and unbounded following exclude current row) from e order by d; drop table e;"
ERROR 1235 (42000) at line 1: This version of MySQL doesn't yet support 'EXCLUDE'
```

Both say `doesn't yet support`, which is the honest form of a missing feature. Porting a `GROUPS`
frame to MySQL means a self-join or a subquery over the distinct values; porting
`EXCLUDE CURRENT ROW` over a full frame means subtracting the row's own value from the total, which
works for `sum` and `count` and not for `max`. [[other-engines]] keeps the table of what is missing
where.

```quiz
id: fr-two-defaults
question: "What is the default frame of a window with an ORDER BY, and of one without?"
options:
  - text: "With an ORDER BY, RANGE from the start of the partition to the current row's last peer; without one, the whole partition"
    correct: true
  - text: "ROWS from the start of the partition to the current row in both cases"
  - text: "The whole partition in both cases"
  - text: "There is no default — a frame clause is required whenever a window has an ORDER BY"
explain: "The two defaults are RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW with an order, and RANGE BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING without one. CURRENT ROW in RANGE mode extends through the peers, which is why a tie repeats a value."
```

```quiz
id: fr-rows-vs-range-current
question: "What is the difference between CURRENT ROW in ROWS mode and in RANGE mode?"
options:
  - text: "In ROWS mode it is this row; in RANGE mode it is the last row that compares equal to this one"
    correct: true
  - text: "There is none — the mode only changes how offsets are counted"
  - text: "In ROWS mode it includes the peers; in RANGE mode it does not"
  - text: "In RANGE mode it is this row; in ROWS mode it is the whole partition"
explain: "That one difference is the whole reason a running total over a tied column repeats itself. Writing ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW fixes it without touching the ORDER BY."
```

```quiz
id: fr-three-modes
question: "Days 1, 2, 2, 5 hold values 10, 20, 30, 40. For the day-5 row, what does 1 PRECEDING AND CURRENT ROW sum to in ROWS, RANGE and GROUPS mode?"
options:
  - text: "70, 40 and 90"
    correct: true
  - text: "70, 70 and 70"
  - text: "40, 70 and 90"
  - text: "90, 40 and 70"
explain: "ROWS takes this row and the one before it, 40 + 30. RANGE takes days 4 to 5, which is only this row, 40. GROUPS takes this peer group and the one before it, which is day 2's pair, so 40 + 30 + 20."
```

```quiz
id: fr-moving-ends
question: "A frame of 1 PRECEDING AND 1 FOLLOWING is used with avg over eight rows. What does the first row get?"
options:
  - text: "The average of two rows, since the frame is clipped at the start of the partition"
    correct: true
  - text: "The average of three rows, with a null standing in for the missing one"
  - text: "Null, because the frame is incomplete"
  - text: "The row's own value, since neither neighbour exists yet"
explain: "A frame is clipped at the partition's edges, never padded, and avg divides by the number of rows actually in the frame. That is why a moving average comes out right at the ends without any special case."
```

```quiz
id: fr-range-offset-rules
question: "What does an offset RANGE frame require?"
options:
  - text: "Exactly one ORDER BY column, of a type the offset can be added to and subtracted from"
    correct: true
  - text: "An integer ORDER BY column, and at most one partition key"
  - text: "Nothing — RANGE works wherever ROWS does"
  - text: "An index on the ORDER BY column"
explain: "The offset is arithmetic on the column's value, so two order columns are ambiguous and text has no such arithmetic. A date column takes an interval offset, which is how a trailing total over a span of days is written."
```

```quiz
id: fr-exclude-ties
question: "Over a frame covering the whole partition, what does EXCLUDE TIES do?"
options:
  - text: "Removes the current row's peers but keeps the current row"
    correct: true
  - text: "Removes the current row and its peers"
  - text: "Removes the current row only"
  - text: "Removes every row that has a peer anywhere in the partition"
explain: "EXCLUDE GROUP removes the row and its peers, EXCLUDE CURRENT ROW removes only the row, and EXCLUDE TIES is the remaining combination. A row with no peers is unaffected by TIES and GROUP behaves like CURRENT ROW for it."
```

```quiz
id: fr-frame-cost
question: "Why does a frame ending in UNBOUNDED FOLLOWING report so much more storage than one ending at the current row?"
options:
  - text: "It cannot answer any row until the whole partition has been read, so every row stays in the tuplestore"
    correct: true
  - text: "It sorts the partition twice"
  - text: "It copies the partition once per row"
  - text: "It stores the frame's offsets for each row"
explain: "A frame that ends at or near the current row lets each row be emitted and released as it arrives, so the measured storage stays at the floor even for a wide moving frame. Ending at the end of the partition buffers the result, and spills to disk past work_mem."
```

```mistakes
- mistake: "Writing a running total over a column with duplicate values and getting repeats"
  fix: "The default frame is RANGE, whose CURRENT ROW runs through the peers. Use ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW, or make the window's ORDER BY unique."
- mistake: "Reading CURRENT ROW as this row in a RANGE frame"
  fix: "It is the last peer of this row. The only mode where CURRENT ROW means one row is ROWS."
- mistake: "Using RANGE with an offset over a gappy column and expecting the previous row"
  fix: "RANGE frames are measured in the column's values, so a gap empties the frame. GROUPS counts peer groups and steps over gaps; ROWS counts rows."
- mistake: "Expecting a moving frame to be padded at the ends of the partition"
  fix: "It is clipped. The first and last rows see narrower frames, which is what makes avg over a moving frame correct at the edges and count over one smaller there."
- mistake: "Writing EXCLUDE straight after the window's ORDER BY"
  fix: "The exclusion belongs to the frame clause, so a frame has to be written out first - the default spelled in full, if that is the frame you want."
- mistake: "Giving a RANGE offset frame two ORDER BY columns"
  fix: "It is rejected, because the offset has nothing unambiguous to be added to. Use ROWS, or order by one column and break ties another way."
- mistake: "Negating an offset to look forwards"
  fix: "Offsets must not be negative. The direction is in the keyword: write 1 FOLLOWING, not -1 PRECEDING."
- mistake: "Putting UNBOUNDED FOLLOWING on a window over a large result without looking at the cost"
  fix: "Nothing can be emitted until the partition is read, so the whole thing is buffered and may spill to disk. An analysed plan's Storage line says Memory or Disk and how much."
```

## Practice

```task
id: fr-default-and-rows
title: "The default frame, and the frame people meant"
goal: |
  In `/home/learner/lab/window/fr`, the setup has created `ev (id, day, at, v)` with eight rows: a
  tie on day 2, another on day 9, and gaps between the days.

  1. Write `default.txt`: `id|day|s` ordered by day then id, where `s` is `sum(v)` over a window
     ordered by `day` with no frame written - so the tied rows share a value.
  2. Write `rows.txt`: the same three columns in the same order, with a frame that makes `s` a true
     row-by-row running total.
  3. Write `spelled.txt`: the same three columns again, with the default frame written out in full
     rather than left implicit. It must match `default.txt` exactly.
  4. Write `remaining.txt`: `id|s` ordered by day then id, where `s` is the total of this row and
     every row after it.
folder: /home/learner/lab/window/fr
setup: |
  mkdir -p /home/learner/lab/window/fr
  rm -f /home/learner/lab/window/fr/*.txt
  psql -q -c "DROP TABLE IF EXISTS ev CASCADE" \
    -c "CREATE TABLE ev (id int primary key, day int, at date, v int)" \
    -c "INSERT INTO ev VALUES (1,1,'2026-01-01',10),(2,2,'2026-01-02',20),(3,2,'2026-01-02',30),(4,5,'2026-01-05',40),(5,6,'2026-01-06',50),(6,9,'2026-01-09',60),(7,9,'2026-01-09',70),(8,10,'2026-01-10',80)" \
    -c "ANALYZE ev"
hints:
  - "The default frame with an ORDER BY is RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW."
  - "CURRENT ROW means the last peer in RANGE mode and this row in ROWS mode."
  - "A frame may also start at the current row and run to UNBOUNDED FOLLOWING."
checks:
  - name: "The default frame, with its shared values"
    run: cd /home/learner/lab/window/fr && test -s default.txt && cat default.txt
    expect: |
      1|1|10
      2|2|60
      3|2|60
      4|5|100
      5|6|150
      6|9|280
      7|9|280
      8|10|360
  - name: "The row-by-row running total"
    run: cd /home/learner/lab/window/fr && test -s rows.txt && cat rows.txt
    expect: |
      1|1|10
      2|2|30
      3|2|60
      4|5|100
      5|6|150
      6|9|210
      7|9|280
      8|10|360
  - name: "The default frame written out"
    run: cd /home/learner/lab/window/fr && test -s spelled.txt && diff -q spelled.txt default.txt && cat spelled.txt
    expect: |
      1|1|10
      2|2|60
      3|2|60
      4|5|100
      5|6|150
      6|9|280
      7|9|280
      8|10|360
  - name: "Everything from here on"
    run: cd /home/learner/lab/window/fr && test -s remaining.txt && cat remaining.txt
    expect: |
      1|360
      2|350
      3|330
      4|300
      5|260
      6|210
      7|150
      8|80
solution: |
  cd ~/lab/window/fr
  psql -tA -F '|' -c "select id, day, sum(v) over (order by day) as s from ev order by day, id" > default.txt
  psql -tA -F '|' -c "select id, day, sum(v) over (order by day rows between unbounded preceding and current row) as s from ev order by day, id" > rows.txt
  psql -tA -F '|' -c "select id, day, sum(v) over (order by day range between unbounded preceding and current row) as s from ev order by day, id" > spelled.txt
  psql -tA -F '|' -c "select id, sum(v) over (order by day rows between current row and unbounded following) as s from ev order by day, id" > remaining.txt
  cat default.txt rows.txt spelled.txt remaining.txt
```

```task
id: fr-modes-and-exclusions
title: "Three modes and three exclusions"
goal: |
  Still in `/home/learner/lab/window/fr`, with the same `ev` table.

  1. Write `modes.txt`: `id|day|by_rows|by_range|by_groups` ordered by day then id, where the three
     columns are `sum(v)` over the frame `1 PRECEDING AND CURRENT ROW` in each of the three modes.
  2. Write `trailing.txt`: `id|s` ordered by `at` then id, where `s` is a two-day trailing total -
     this row's date and the day before it - computed with a `RANGE` frame over the `at` column and
     an interval offset.
  3. Write `exclusions.txt`: `id|cur|grp|ties` ordered by day then id, where the three columns are
     `sum(v)` over the whole partition with `EXCLUDE CURRENT ROW`, `EXCLUDE GROUP` and
     `EXCLUDE TIES`.
  4. Write `others.txt`: `id|others` ordered by day then id, where `others` is the average of every
     row except this one, rounded to two decimals.
folder: /home/learner/lab/window/fr
setup: |
  mkdir -p /home/learner/lab/window/fr
  rm -f /home/learner/lab/window/fr/modes.txt /home/learner/lab/window/fr/trailing.txt /home/learner/lab/window/fr/exclusions.txt /home/learner/lab/window/fr/others.txt
  psql -q -c "DROP TABLE IF EXISTS ev CASCADE" \
    -c "CREATE TABLE ev (id int primary key, day int, at date, v int)" \
    -c "INSERT INTO ev VALUES (1,1,'2026-01-01',10),(2,2,'2026-01-02',20),(3,2,'2026-01-02',30),(4,5,'2026-01-05',40),(5,6,'2026-01-06',50),(6,9,'2026-01-09',60),(7,9,'2026-01-09',70),(8,10,'2026-01-10',80)" \
    -c "ANALYZE ev"
hints:
  - "ROWS counts rows, RANGE compares the order column's values, GROUPS counts peer groups."
  - "An interval offset over a date column is written as RANGE BETWEEN INTERVAL '1 day' PRECEDING AND CURRENT ROW."
  - "An exclusion has to follow a frame clause, so write the frame out even when it is the whole partition."
checks:
  - name: "The same frame in three modes"
    run: cd /home/learner/lab/window/fr && test -s modes.txt && cat modes.txt
    expect: |
      1|1|10|10|10
      2|2|30|60|60
      3|2|50|60|60
      4|5|70|40|90
      5|6|90|90|90
      6|9|110|130|180
      7|9|130|130|180
      8|10|150|210|210
  - name: "A two-day trailing total"
    run: cd /home/learner/lab/window/fr && test -s trailing.txt && cat trailing.txt
    expect: |
      1|10
      2|60
      3|60
      4|40
      5|90
      6|130
      7|130
      8|210
  - name: "The three exclusions"
    run: cd /home/learner/lab/window/fr && test -s exclusions.txt && cat exclusions.txt
    expect: |
      1|350|350|360
      2|340|310|330
      3|330|310|340
      4|320|320|360
      5|310|310|360
      6|300|230|290
      7|290|230|300
      8|280|280|360
  - name: "The average of everybody else"
    run: cd /home/learner/lab/window/fr && test -s others.txt && cat others.txt
    expect: |
      1|50.00
      2|48.57
      3|47.14
      4|45.71
      5|44.29
      6|42.86
      7|41.43
      8|40.00
solution: |
  cd ~/lab/window/fr
  psql -tA -F '|' -c "select id, day, sum(v) over (order by day rows between 1 preceding and current row), sum(v) over (order by day range between 1 preceding and current row), sum(v) over (order by day groups between 1 preceding and current row) from ev order by day, id" > modes.txt
  psql -tA -F '|' -c "select id, sum(v) over (order by at range between interval '1 day' preceding and current row) as s from ev order by at, id" > trailing.txt
  psql -tA -F '|' -c "select id, sum(v) over (order by day rows between unbounded preceding and unbounded following exclude current row), sum(v) over (order by day rows between unbounded preceding and unbounded following exclude group), sum(v) over (order by day rows between unbounded preceding and unbounded following exclude ties) from ev order by day, id" > exclusions.txt
  psql -tA -F '|' -c "select id, round(avg(v) over (order by day rows between unbounded preceding and unbounded following exclude current row), 2) as others from ev order by day, id" > others.txt
  cat modes.txt trailing.txt exclusions.txt others.txt
```

```task
id: fr-cost-and-errors
title: "What the frame costs, and the frames it refuses"
goal: |
  Work in `/home/learner/lab/window/fr-plan`. The setup has created `big (id, grp, n)` with twenty
  thousand rows and a primary key on `id`.

  1. Write `storage.txt`: one line, `a|b|c` — the `Maximum Storage` figures, as printed, for three
     windows ordered by `id` over this table: the frame ending at the current row, the frame ending
     at `UNBOUNDED FOLLOWING`, and a `ROWS BETWEEN 10 PRECEDING AND 10 FOLLOWING` frame. Wrap each
     window in `select max(r) from (...) s` so it is not optimised away.
  2. Write `window.txt`: one line, the `Window` line from the plan of the moving frame above, with
     its leading whitespace removed.
  3. Write `nodefault.txt`: one line, the `Window` line from the plan of a window that is only
     `order by id`, with its leading whitespace removed - the default frame does not appear in it.
  4. Write `errors.txt`: three lines, the `ERROR` line PostgreSQL prints for a frame that starts at
     `1 following` and ends at `current row`, for one with a negative offset, and for one whose start
     is `unbounded following`.
folder: /home/learner/lab/window/fr-plan
setup: |
  mkdir -p /home/learner/lab/window/fr-plan
  rm -f /home/learner/lab/window/fr-plan/*.txt
  psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, grp int, n int)" \
    -c "INSERT INTO big SELECT g, g % 50, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
hints:
  - "The Storage line of a WindowAgg node appears only with explain analyze."
  - "A frame that ends at or near the current row releases each row as it goes; one that ends at the end of the partition cannot."
  - "psql writes errors to stderr, so redirect with 2>&1 and keep the lines starting with ERROR."
checks:
  - name: "Three frames, three storage figures"
    run: cd /home/learner/lab/window/fr-plan && test -s storage.txt && cat storage.txt
    expect: "17kB|882kB|17kB"
  - name: "The frame as the plan prints it"
    run: cd /home/learner/lab/window/fr-plan && test -s window.txt && cat window.txt
    expect: "Window: w1 AS (ORDER BY big.id ROWS BETWEEN '10'::bigint PRECEDING AND '10'::bigint FOLLOWING)"
  - name: "The default frame is not printed"
    run: cd /home/learner/lab/window/fr-plan && test -s nodefault.txt && cat nodefault.txt
    expect: "Window: w1 AS (ORDER BY big.id)"
  - name: "The three frames it refuses"
    run: cd /home/learner/lab/window/fr-plan && test -s errors.txt && cat errors.txt
    expect: |
      ERROR:  frame starting from following row cannot have preceding rows
      ERROR:  frame starting offset must not be negative
      ERROR:  frame start cannot be UNBOUNDED FOLLOWING
solution: |
  cd ~/lab/window/fr-plan
  A=$(psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id rows between unbounded preceding and current row) as r from big) s" | grep 'Maximum Storage' | sed 's/.*Maximum Storage: //')
  B=$(psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id rows between unbounded preceding and unbounded following) as r from big) s" | grep 'Maximum Storage' | sed 's/.*Maximum Storage: //')
  C=$(psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id rows between 10 preceding and 10 following) as r from big) s" | grep 'Maximum Storage' | sed 's/.*Maximum Storage: //')
  printf '%s|%s|%s\n' "$A" "$B" "$C" > storage.txt
  psql -tAq -c "explain (costs off) select max(r) from (select sum(n) over (order by id rows between 10 preceding and 10 following) as r from big) s" | grep 'Window:' | sed 's/^ *//' > window.txt
  psql -tAq -c "explain (costs off) select max(r) from (select sum(n) over (order by id) as r from big) s" | grep 'Window:' | sed 's/^ *//' > nodefault.txt
  psql -c "select id, sum(n) over (order by id rows between 1 following and current row) from big" 2>&1 | grep '^ERROR' > errors.txt
  psql -c "select id, sum(n) over (order by id rows between -1 preceding and current row) from big" 2>&1 | grep '^ERROR' >> errors.txt
  psql -c "select id, sum(n) over (order by id rows between unbounded following and unbounded following) from big" 2>&1 | grep '^ERROR' >> errors.txt
  cat storage.txt window.txt nodefault.txt errors.txt
```
