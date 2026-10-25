---
id: running-totals-and-averages
title: "Running totals and moving averages"
summary: "The two most-asked window queries, built and then checked: a running total proved against a correlated subquery and against the plain total, the cumulative share, a total that resets each month, a moving average with its own divisor, the two ways people get that divisor wrong, seven rows against seven days, and why a money column should not be a float."
minutes: 30
objectives:
  - Write a running total with the frame spelled out, and check it against a subquery and a total
  - Compare the window's one pass with the correlated subquery's loop per row
  - Add a cumulative share using two windows in one statement
  - Reset a running total per month or per group with PARTITION BY
  - Compute a moving average that is correct at the ends of the partition
  - Tell a trailing window from a centred one
  - Choose between an offset in rows and an offset in days
sources:
  - title: "PostgreSQL window functions"
    url: https://www.postgresql.org/docs/18/functions-window.html
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
resources:
  - title: "PostgreSQL window function processing"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-WINDOW
    kind: reference
  - title: "PostgreSQL numeric types"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html
    kind: reference
---

A running total and a moving average are the two things people reach for window functions to get.
Both are one aggregate over one frame, which the last few lessons have already covered — so this
lesson is mostly about the second half of the job: proving the number is the number you meant.

The fixture is two regions of daily takings over two months, with a gap in the dates and amounts
chosen so the arithmetic can be done in your head.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tx CASCADE" \
    -c "CREATE TABLE tx (id int primary key, d date, region text, amt int)" \
    -c "INSERT INTO tx VALUES (1,'2026-01-01','a',100),(2,'2026-01-02','a',200),(3,'2026-01-03','a',50),(4,'2026-01-05','a',150),(5,'2026-01-31','a',500),(6,'2026-02-01','a',300),(7,'2026-02-02','a',100),(8,'2026-01-01','b',10),(9,'2026-01-02','b',20),(10,'2026-02-01','b',30)" \
    -c "ANALYZE tx"
$ psql -c "select * from tx order by id"
 id |     d      | region | amt 
----+------------+--------+-----
  1 | 2026-01-01 | a      | 100
  2 | 2026-01-02 | a      | 200
  3 | 2026-01-03 | a      |  50
  4 | 2026-01-05 | a      | 150
  5 | 2026-01-31 | a      | 500
  6 | 2026-02-01 | a      | 300
  7 | 2026-02-02 | a      | 100
  8 | 2026-01-01 | b      |  10
  9 | 2026-01-02 | b      |  20
 10 | 2026-02-01 | b      |  30
(10 rows)
```

## The running total

```console runnable
$ psql -c "select d, amt, sum(amt) over w as running from tx where region = 'a' window w as (order by d rows between unbounded preceding and current row) order by d"
     d      | amt | running 
------------+-----+---------
 2026-01-01 | 100 |     100
 2026-01-02 | 200 |     300
 2026-01-03 |  50 |     350
 2026-01-05 | 150 |     500
 2026-01-31 | 500 |    1000
 2026-02-01 | 300 |    1300
 2026-02-02 | 100 |    1400
(7 rows)
```

Hand-check it down the column: 100, then 100 + 200 = 300, then +50 = 350, +150 = 500, +500 = 1000,
+300 = 1300, +100 = 1400. Seven additions, and the last one is the first thing to compare against:

```console runnable
$ psql -tA -F '|' -c "select region, sum(amt) from tx group by region order by region"
a|1400
b|60
$ psql -tA -F '|' -c "select sum(amt) from tx"
1460
```

Region `a` sums to `1400`, which is exactly what the last row of the running total says. **The last
row of a running total is the plain total**, and if it is not, the window's partition or frame is
wrong. That one comparison catches most mistakes in this shape of query, costs one line, and is the
check to write first.

## Check it against a subquery

The other check is to compute the same column a completely different way and compare. The obvious
other way is a correlated subquery — for each row, sum every row up to this date:

```console runnable
$ psql -c "select t.d, t.amt, (select sum(t2.amt) from tx t2 where t2.region = t.region and t2.d <= t.d) as by_subquery, sum(t.amt) over (order by t.d rows between unbounded preceding and current row) as by_window from tx t where t.region = 'a' order by t.d"
     d      | amt | by_subquery | by_window 
------------+-----+-------------+-----------
 2026-01-01 | 100 |         100 |       100
 2026-01-02 | 200 |         300 |       300
 2026-01-03 |  50 |         350 |       350
 2026-01-05 | 150 |         500 |       500
 2026-01-31 | 500 |        1000 |      1000
 2026-02-01 | 300 |        1300 |      1300
 2026-02-02 | 100 |        1400 |      1400
(7 rows)
```

Two columns, same seven numbers. Better than reading them side by side is counting the rows where
they differ, which should be zero and is:

```console runnable
$ psql -tA -c "select count(*) from (select t.d, (select sum(t2.amt) from tx t2 where t2.region = t.region and t2.d <= t.d) as a, sum(t.amt) over (order by t.d rows between unbounded preceding and current row) as b from tx t where t.region = 'a') s where a is distinct from b"
0
```

`IS DISTINCT FROM` rather than `<>`, so a pair of nulls counts as agreement and a null against a
number counts as a difference. A check written with `<>` quietly passes when both sides are null.

That is a cross-check, not a replacement. Here is why the window version exists, on two thousand
rows:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS med CASCADE" \
    -c "CREATE TABLE med (id int primary key, n int)" \
    -c "INSERT INTO med SELECT g, g FROM generate_series(1,2000) g" \
    -c "VACUUM ANALYZE med"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select (select sum(m2.n) from med m2 where m2.id <= m.id) as r from med m) s"
Aggregate (actual rows=1.00 loops=1)
  ->  Seq Scan on med m (actual rows=2000.00 loops=1)
  SubPlan 1
    ->  Aggregate (actual rows=1.00 loops=2000)
          ->  Index Scan using med_pkey on med m2 (actual rows=1000.50 loops=2000)
                Index Cond: (id <= m.id)
                Index Searches: 2000
```

`loops=2000`, each loop reading an average of `1000.50` rows: the subquery did two million row
reads and two thousand index searches to produce two thousand answers. The window does it in one
pass:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id rows between unbounded preceding and current row) as r from med) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=2000.00 loops=1)
        Window: w1 AS (ORDER BY med.id ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using med_pkey on med (actual rows=2000.00 loops=1)
              Index Searches: 1
```

One scan, one search, 17kB held. And the two agree on the answer, which for the sum of 1 to 2000 is
a number you can check with the schoolbook formula:

```console runnable
$ psql -tA -F '|' -c "select (select max(r) from (select (select sum(m2.n) from med m2 where m2.id <= m.id) as r from med m) a), (select max(r) from (select sum(n) over (order by id rows between unbounded preceding and current row) as r from med) b)"
2001000|2001000
```

`2000 × 2001 / 2` is `2001000`. The subquery cost grows with the square of the row count and the
window's with the row count, so the subquery is a fine check at two thousand rows and not an option
at two million.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS med CASCADE"
```

## The frame, spelled out or not

On this data the default frame gives the same answer:

```console runnable
$ psql -c "select d, amt, sum(amt) over (order by d) as running from tx where region = 'a' order by d"
     d      | amt | running 
------------+-----+---------
 2026-01-01 | 100 |     100
 2026-01-02 | 200 |     300
 2026-01-03 |  50 |     350
 2026-01-05 | 150 |     500
 2026-01-31 | 500 |    1000
 2026-02-01 | 300 |    1300
 2026-02-02 | 100 |    1400
(7 rows)
```

It agrees because region `a` has one row per date, so the `RANGE` default's reach through the peers
reaches nothing. Take the region filter away and the two dates shared with region `b` become ties,
and the default starts answering a different question — the frames lesson has that measured in
detail. Writing `ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW` costs six words and means the
query keeps working when the data grows a duplicate.

## Running count, running peak

Any aggregate works over the same frame, and two of them are worth knowing by sight:

```console runnable
$ psql -c "select d, amt, count(*) over w as n, max(amt) over w as peak from tx where region = 'a' window w as (order by d rows between unbounded preceding and current row) order by d"
     d      | amt | n | peak 
------------+-----+---+------
 2026-01-01 | 100 | 1 |  100
 2026-01-02 | 200 | 2 |  200
 2026-01-03 |  50 | 3 |  200
 2026-01-05 | 150 | 4 |  200
 2026-01-31 | 500 | 5 |  500
 2026-02-01 | 300 | 6 |  500
 2026-02-02 | 100 | 7 |  500
(7 rows)
```

`n` is the row's position, the same number `row_number` gives. `peak` is the best figure so far,
which is what a *record high* or a drawdown calculation starts from — `amt - max(amt) over w` is how
far below the running peak this row sits.

## The cumulative share

Two windows in one statement turn the running total into a percentage of the whole:

```console runnable
$ psql -c "select d, amt, sum(amt) over w as running, round(100.0 * sum(amt) over w / sum(amt) over (), 2) as pct from tx where region = 'a' window w as (order by d rows between unbounded preceding and current row) order by d"
     d      | amt | running |  pct   
------------+-----+---------+--------
 2026-01-01 | 100 |     100 |   7.14
 2026-01-02 | 200 |     300 |  21.43
 2026-01-03 |  50 |     350 |  25.00
 2026-01-05 | 150 |     500 |  35.71
 2026-01-31 | 500 |    1000 |  71.43
 2026-02-01 | 300 |    1300 |  92.86
 2026-02-02 | 100 |    1400 | 100.00
(7 rows)
```

The named window `w` gives the numerator and the unnamed `over ()` gives the denominator; both are
computed in the same pass over the same rows. The last row reads `100.00`, which is the running
total's check again in another form — a cumulative share that does not end at 100 has a frame or a
partition that does not match its denominator.

The `100.0` has to be the numeric literal, not `100`. Both of these columns are integers, and
integer division would truncate every percentage to a whole number before the multiplication could
save it. The next section shows what that looks like when it bites.

## Resetting the total

A running total that restarts each month is a `PARTITION BY` on the month, and it sits happily
beside the one that does not restart:

```console runnable
$ psql -c "select d, amt, sum(amt) over (partition by date_trunc('month', d) order by d rows between unbounded preceding and current row) as month_to_date, sum(amt) over (order by d rows between unbounded preceding and current row) as all_time from tx where region = 'a' order by d"
     d      | amt | month_to_date | all_time 
------------+-----+---------------+----------
 2026-01-01 | 100 |           100 |      100
 2026-01-02 | 200 |           300 |      300
 2026-01-03 |  50 |           350 |      350
 2026-01-05 | 150 |           500 |      500
 2026-01-31 | 500 |          1000 |     1000
 2026-02-01 | 300 |           300 |     1300
 2026-02-02 | 100 |           400 |     1400
(7 rows)
```

January's five rows run to `1000` and February starts again at `300`. The `all_time` column carries
straight on, because its window has no partition. Two different windows, two window nodes, one
statement.

Per region instead of per month is the same shape:

```console runnable
$ psql -c "select region, d, amt, sum(amt) over (partition by region order by d rows between unbounded preceding and current row) as running from tx order by region, d"
 region |     d      | amt | running 
--------+------------+-----+---------
 a      | 2026-01-01 | 100 |     100
 a      | 2026-01-02 | 200 |     300
 a      | 2026-01-03 |  50 |     350
 a      | 2026-01-05 | 150 |     500
 a      | 2026-01-31 | 500 |    1000
 a      | 2026-02-01 | 300 |    1300
 a      | 2026-02-02 | 100 |    1400
 b      | 2026-01-01 |  10 |      10
 b      | 2026-01-02 |  20 |      30
 b      | 2026-02-01 |  30 |      60
(10 rows)
```

Both regions end on their own total — 1400 and 60, the two numbers the `GROUP BY` gave earlier. That
is the same check as before, now once per partition, and it is the reason to prefer one query with a
partition over one query per region.

## The moving average

A moving average is `avg` over a frame that does not start at the beginning. Three rows, trailing:

```console runnable
$ psql -c "select d, amt, avg(amt) over (order by d rows between 2 preceding and current row) as trailing3 from tx where region = 'a' order by d"
     d      | amt |      trailing3       
------------+-----+----------------------
 2026-01-01 | 100 | 100.0000000000000000
 2026-01-02 | 200 | 150.0000000000000000
 2026-01-03 |  50 | 116.6666666666666667
 2026-01-05 | 150 | 133.3333333333333333
 2026-01-31 | 500 | 233.3333333333333333
 2026-02-01 | 300 | 316.6666666666666667
 2026-02-02 | 100 | 300.0000000000000000
(7 rows)
```

`avg` of an `integer` column is `numeric`, and `numeric` division carries sixteen fractional digits
by default, so the raw column is unreadable. Round it, and print the frame's own row count beside
it:

```console runnable
$ psql -c "select d, amt, round(avg(amt) over w, 2) as trailing3, count(*) over w as n from tx where region = 'a' window w as (order by d rows between 2 preceding and current row) order by d"
     d      | amt | trailing3 | n 
------------+-----+-----------+---
 2026-01-01 | 100 |    100.00 | 1
 2026-01-02 | 200 |    150.00 | 2
 2026-01-03 |  50 |    116.67 | 3
 2026-01-05 | 150 |    133.33 | 3
 2026-01-31 | 500 |    233.33 | 3
 2026-02-01 | 300 |    316.67 | 3
 2026-02-02 | 100 |    300.00 | 3
(7 rows)
```

Now hand-check three of them. Row 3 is `(100 + 200 + 50) / 3`, which is `350 / 3` or `116.67`. Row 4
is `(200 + 50 + 150) / 3`, which is `400 / 3` or `133.33`. The last is `(500 + 300 + 100) / 3`, which
is `900 / 3` or exactly `300.00`.

And look at `n` on the first two rows: `1` and `2`. The frame is clipped at the start of the
partition, so the first row's average is itself and the second's is the mean of two. `avg` divided by
the right number without being told. That is the whole reason to use `avg` over a frame rather than
dividing a sum yourself, and the next section is the proof.

## Two ways to get the divisor wrong

First, dividing the running sum by the running count, with integers:

```console runnable
$ psql -c "select d, amt, sum(amt) over w / count(*) over w as by_hand, round(avg(amt) over w, 2) as by_avg from tx where region = 'a' window w as (order by d rows between 2 preceding and current row) order by d"
     d      | amt | by_hand | by_avg 
------------+-----+---------+--------
 2026-01-01 | 100 |     100 | 100.00
 2026-01-02 | 200 |     150 | 150.00
 2026-01-03 |  50 |     116 | 116.67
 2026-01-05 | 150 |     133 | 133.33
 2026-01-31 | 500 |     233 | 233.33
 2026-02-01 | 300 |     316 | 316.67
 2026-02-02 | 100 |     300 | 300.00
(7 rows)
```

The frame and the divisor are both right; the division is integer division, so every fractional
answer is truncated towards zero. `116` instead of `116.67`. Cast one side — `sum(amt)::numeric /
count(*) over w` — or just use `avg`.

Second, and worse, dividing by the window's *width* instead of the frame's row count:

```console runnable
$ psql -c "select d, amt, round(sum(amt) over w / 3.0, 2) as over3, round(avg(amt) over w, 2) as proper from tx where region = 'a' window w as (order by d rows between 1 preceding and 1 following) order by d"
     d      | amt | over3  | proper 
------------+-----+--------+--------
 2026-01-01 | 100 | 100.00 | 150.00
 2026-01-02 | 200 | 116.67 | 116.67
 2026-01-03 |  50 | 133.33 | 133.33
 2026-01-05 | 150 | 233.33 | 233.33
 2026-01-31 | 500 | 316.67 | 316.67
 2026-02-01 | 300 | 300.00 | 300.00
 2026-02-02 | 100 | 133.33 | 200.00
(7 rows)
```

The middle five rows agree and both ends are wrong. The first row's frame holds two rows and `300 /
3` is `100.00` where the mean is `150.00`; the last row's holds two and `400 / 3` is `133.33` where
the mean is `200.00`. On a long series those two rows are easy to miss, and they are exactly the
rows a chart draws at its edges.

## Centred instead of trailing

The frame above was `1 PRECEDING AND 1 FOLLOWING`, which is a *centred* average — it uses the
future. Side by side with its row count:

```console runnable
$ psql -c "select d, amt, round(avg(amt) over w, 2) as centred3, count(*) over w as n from tx where region = 'a' window w as (order by d rows between 1 preceding and 1 following) order by d"
     d      | amt | centred3 | n 
------------+-----+----------+---
 2026-01-01 | 100 |   150.00 | 2
 2026-01-02 | 200 |   116.67 | 3
 2026-01-03 |  50 |   133.33 | 3
 2026-01-05 | 150 |   233.33 | 3
 2026-01-31 | 500 |   316.67 | 3
 2026-02-01 | 300 |   300.00 | 3
 2026-02-02 | 100 |   200.00 | 2
(7 rows)
```

The same seven numbers as the trailing average, shifted up one row, with the ends recomputed. Which
one you want is a question about meaning, not SQL: a trailing average is what you could have known
at the time, so it is what belongs on a dashboard or in an alert. A centred average is smoother and
reads better on a chart of the past, and it cannot be computed for the most recent row until the
next one arrives.

## Seven rows or seven days

A *last seven days* total is not a seven-row frame unless every day has exactly one row. This data
has a gap and a jump, and the two readings part company:

```console runnable
$ psql -c "select d, amt, sum(amt) over (order by d rows between 6 preceding and current row) as last7rows, sum(amt) over (order by d range between interval '6 days' preceding and current row) as last7days from tx where region = 'a' order by d"
     d      | amt | last7rows | last7days 
------------+-----+-----------+-----------
 2026-01-01 | 100 |       100 |       100
 2026-01-02 | 200 |       300 |       300
 2026-01-03 |  50 |       350 |       350
 2026-01-05 | 150 |       500 |       500
 2026-01-31 | 500 |      1000 |       500
 2026-02-01 | 300 |      1300 |       800
 2026-02-02 | 100 |      1400 |       900
(7 rows)
```

The first four rows agree, because the first four rows are within a week of each other. From January
31 they diverge completely: `last7rows` is still adding up everything there has ever been — there
have only ever been seven rows — while `last7days` correctly sees only January 31 itself, then
January 31 plus February 1, then those two plus February 2. `900` is the honest answer to *how much
came in over the last seven days* on February 2, and `1400` is the answer to a question nobody
asked.

Use `ROWS` when the series is dense and one row means one period. Use `RANGE` with an interval
whenever a period might be missing, which on real data is most of the time.

## A running total of grouped rows

The totals do not have to be of raw rows. Group first, then run the window over the groups:

```console runnable
$ psql -c "select date_trunc('month', d)::date as month, sum(amt) as month_total, sum(sum(amt)) over (order by date_trunc('month', d) rows between unbounded preceding and current row) as running from tx group by date_trunc('month', d) order by month"
   month    | month_total | running 
------------+-------------+---------
 2026-01-01 |        1030 |    1030
 2026-02-01 |         430 |    1460
(2 rows)
```

`sum(sum(amt))` looks wrong and is not: the inner `sum` is the aggregate that `GROUP BY` asks for,
the outer one is the window over the grouped rows. Both regions are in here, so January is
`1000 + 30` and February `400 + 30`, and the last running figure is `1460` — the grand total from
the top of the lesson. The first lesson of this module has the rule behind it: a window sees the
grouped rows, so inside a window every column must already be grouped or aggregated.

## The running average is not the average of the running total

One last confusion worth seeing side by side:

```console runnable
$ psql -c "select d, amt, round(avg(amt) over w, 2) as running_avg, sum(amt) over w as running_sum from tx where region = 'a' window w as (order by d rows between unbounded preceding and current row) order by d"
     d      | amt | running_avg | running_sum 
------------+-----+-------------+-------------
 2026-01-01 | 100 |      100.00 |         100
 2026-01-02 | 200 |      150.00 |         300
 2026-01-03 |  50 |      116.67 |         350
 2026-01-05 | 150 |      125.00 |         500
 2026-01-31 | 500 |      200.00 |        1000
 2026-02-01 | 300 |      216.67 |        1300
 2026-02-02 | 100 |      200.00 |        1400
(7 rows)
```

`running_avg` is the mean of everything so far — `1400 / 7` is `200.00` on the last row. It is not a
moving average, because its frame keeps growing, so it gets less and less sensitive to the newest
row. A *moving* average needs a frame with a fixed start offset; an *expanding* average is this one.
Both are useful; calling one by the other's name is how a smoothing bug survives review.

## What it costs

A running total is the cheapest shape of window there is, because the frame ends at the current row:

```console runnable
$ psql -tAq -c "explain (costs off) select d, sum(amt) over (order by d rows between unbounded preceding and current row) from tx"
WindowAgg
  Window: w1 AS (ORDER BY d ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
  ->  Sort
        Sort Key: d
        ->  Seq Scan on tx
```

The partitioned version has to sort by the partition key first, and that sort is the real cost at
scale:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, grp int, n int)" \
    -c "INSERT INTO big SELECT g, g % 50, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (partition by grp order by id rows between unbounded preceding and current row) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (PARTITION BY big.grp ORDER BY big.id ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
        Storage: Memory  Maximum Storage: 17kB
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: big.grp, big.id
              Sort Method: quicksort  Memory: 1394kB
              ->  Seq Scan on big (actual rows=20000.00 loops=1)
```

`17kB` in the window node and `1394kB` in the sort below it. An index on `(grp, id)` removes the
sort entirely, as the partition lesson measured, and [[indexes]] is where that choice belongs.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE"
```

## Money is not a float

One detail that matters precisely because running totals accumulate. The same six values of `0.1`,
added as `double precision` and as `numeric`:

```console runnable
$ psql -c "select i, sum(v) over (order by i rows between unbounded preceding and current row) as float_total, sum(w) over (order by i rows between unbounded preceding and current row) as numeric_total from (select i, 0.1::float8 as v, 0.1::numeric as w from generate_series(1,6) i) s order by i"
 i |     float_total     | numeric_total 
---+---------------------+---------------
 1 |                 0.1 |           0.1
 2 |                 0.2 |           0.2
 3 | 0.30000000000000004 |           0.3
 4 |                 0.4 |           0.4
 5 |                 0.5 |           0.5
 6 |                 0.6 |           0.6
(6 rows)
```

The third row of the float column is not `0.3`. Binary floating point has no exact `0.1`, so three
of them do not add to three tenths, and a running total puts every intermediate value on the page
where a single total would have hidden it:

```console runnable
$ psql -tA -F '|' -c "select sum(0.1::float8), sum(0.1::numeric) from generate_series(1,6)"
0.6|0.6
```

Both print `0.6` at the end. The `numeric` column was exact at every step; the float column was
wrong in the middle and happened to land on the right-looking value at the end, which is the worst
kind of wrong. Store money as `numeric`, and [[data-types]] has the rest of that argument.

## The other engines

Both have the same two queries, with the same frames:

```console runnable
$ sqlite3 ":memory:" "create table t (d text, v int); insert into t values ('2026-01-01',100),('2026-01-02',200),('2026-01-03',50),('2026-01-05',150); select d, v, sum(v) over w, round(avg(v) over (order by d rows between 2 preceding and current row), 2) from t window w as (order by d rows between unbounded preceding and current row);"
2026-01-01|100|100|100.0
2026-01-02|200|300|150.0
2026-01-03|50|350|116.67
2026-01-05|150|500|133.33
$ mysql learner -N -B -e "drop table if exists t; create table t (d date, v int); insert into t values ('2026-01-01',100),('2026-01-02',200),('2026-01-03',50),('2026-01-05',150); select d, v, sum(v) over w, round(avg(v) over (order by d rows between 2 preceding and current row), 2) from t window w as (order by d rows between unbounded preceding and current row); drop table t;"
2026-01-01	100	100	100.00
2026-01-02	200	300	150.00
2026-01-03	50	350	116.67
2026-01-05	150	500	133.33
```

The only differences are cosmetic — SQLite prints `100.0` where MySQL prints `100.00`, because
SQLite's `round` returns a float and prints it as short as it can. MySQL also takes an interval in a
`RANGE` frame, with its own spelling of the literal:

```console runnable
$ mysql learner -N -B -e "drop table if exists t; create table t (d date, v int); insert into t values ('2026-01-01',100),('2026-01-02',200),('2026-01-03',50),('2026-01-05',150); select d, v, sum(v) over (order by d range between interval 6 day preceding and current row) from t; drop table t;"
2026-01-01	100	100
2026-01-02	200	300
2026-01-03	50	350
2026-01-05	150	500
```

`interval 6 day` rather than PostgreSQL's `interval '6 days'`. SQLite has no interval type at all, so
a seven-day window there is arithmetic on a date string or a Julian day number. [[other-engines]]
has the comparison in full.

```quiz
id: rt-last-row-check
question: "What is the quickest check that a running total's window is right?"
options:
  - text: "Its last row per partition must equal the plain GROUP BY total for that partition"
    correct: true
  - text: "Its first row must equal the smallest value"
  - text: "Every row must be larger than the one before it"
  - text: "The row count must match the table's row count"
explain: "A frame running from the start of the partition to the current row ends up covering the whole partition on its last row, so the final figure is the plain total. If it is not, the partition or the frame is wrong. Rows need not increase - a negative amount makes a running total fall."
```

```quiz
id: rt-subquery-cost
question: "An analysed plan for the correlated-subquery version of a running total over 2000 rows shows loops=2000 with 1000.50 rows per loop. What does the window version show?"
options:
  - text: "One pass - loops=1 over 2000 rows, with a small tuplestore"
    correct: true
  - text: "The same loop count, but each loop reads fewer rows"
  - text: "loops=2000 as well, since both have to revisit earlier rows"
  - text: "One pass, but a tuplestore holding the whole table"
explain: "The subquery re-aggregates the rows up to each row, so its cost grows with the square of the row count. The window node walks the partition once and keeps only what its frame needs, which for a frame ending at the current row is almost nothing."
```

```quiz
id: rt-divisor
question: "A centred three-row moving average is written as sum(v) over w / 3.0. Which rows are wrong?"
options:
  - text: "The first and last rows of each partition, where the frame holds two rows rather than three"
    correct: true
  - text: "None - the frame is three rows wide everywhere"
  - text: "Every row, because the division should be integer division"
  - text: "Only the first row, since the last row's frame is still full"
explain: "A frame is clipped at the partition's edges and never padded, so the end rows cover fewer rows than the frame's width. avg divides by the frame's actual row count, which is why it is right at the ends and a hand-rolled division by a constant is not."
```

```quiz
id: rt-integer-division
question: "Why does sum(amt) over w / count(*) over w print 116 where avg prints 116.67?"
options:
  - text: "Both operands are integers, so the division truncates before anything is rounded"
    correct: true
  - text: "count returns a bigint, which loses the fraction"
  - text: "The frame is different for the two expressions"
  - text: "avg uses a wider frame than sum does"
explain: "Integer divided by integer is integer in SQL. Casting either side to numeric fixes it, and avg already returns numeric for an integer column. The same trap turns a cumulative percentage into whole numbers unless the literal is written 100.0."
```

```quiz
id: rt-rows-vs-days
question: "A table has one row per day except for gaps. What does ROWS BETWEEN 6 PRECEDING AND CURRENT ROW compute?"
options:
  - text: "The total over the last seven rows, which spans more than seven days wherever days are missing"
    correct: true
  - text: "The total over the last seven days, treating a missing day as zero"
  - text: "The total over the last seven days, skipping the missing ones"
  - text: "An error, because the frame is wider than the data in places"
explain: "A ROWS frame counts rows and cannot know a day should have existed. For a true seven-day total use RANGE BETWEEN INTERVAL '6 days' PRECEDING AND CURRENT ROW, which is measured in the order column's values and covers the gaps correctly."
```

```quiz
id: rt-expanding
question: "What is the difference between avg(v) over (order by d rows between unbounded preceding and current row) and a moving average?"
options:
  - text: "That frame keeps growing, so it is an expanding average over everything so far, not a window of fixed width"
    correct: true
  - text: "There is none - both average the same rows"
  - text: "The expanding version ignores the order and averages the whole partition"
  - text: "A moving average must use RANGE, and an expanding one must use ROWS"
explain: "A moving average has a fixed offset at the start of its frame, so each row averages the same number of neighbours. An expanding average grows one row at a time and becomes steadily less sensitive to the newest value. Both are useful, and they are not interchangeable."
```

```quiz
id: rt-float-money
question: "A running total over a double precision column shows 0.30000000000000004 at the third row while the single total prints 0.6. What does that tell you?"
options:
  - text: "Binary floating point cannot hold 0.1 exactly, and a running total exposes every intermediate value"
    correct: true
  - text: "The window frame is wrong at the third row"
  - text: "The running total uses a different accumulator than sum does"
  - text: "Nothing - printing differs but the stored values are exact"
explain: "The error is in the representation, not the window. A single total can hide it by landing on a value that prints cleanly, while a running total puts every step on the page. Money belongs in numeric, where every step is exact."
```

```mistakes
- mistake: "Shipping a running total without comparing its last row with the plain total"
  fix: "One extra query per partition catches a wrong partition key, a wrong frame and a filter applied in the wrong place."
- mistake: "Leaving the frame out of a running total over a column with duplicates"
  fix: "The default RANGE frame reaches through the peers, so tied rows share a figure. Write ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW."
- mistake: "Dividing a windowed sum by the frame's nominal width"
  fix: "The ends of a partition hold fewer rows than the frame asks for. Use avg, which divides by the frame's actual row count, or divide by count(*) over the same window."
- mistake: "Writing 100 instead of 100.0 in a cumulative percentage"
  fix: "Integer division truncates before the multiplication can help. Make one operand numeric, and check that the last row reads 100."
- mistake: "Reading a seven-row frame as seven days"
  fix: "It is seven days only if every day has exactly one row. Use a RANGE frame with an interval when a period can be missing."
- mistake: "Calling an unbounded-preceding average a moving average"
  fix: "That frame expands, so each row averages everything so far. A moving average needs a fixed offset at the start of the frame."
- mistake: "Computing a per-group running total with one query per group"
  fix: "PARTITION BY does every group in one pass, and each partition's last row checks against that group's total."
- mistake: "Accumulating money in a double precision column"
  fix: "Every intermediate figure can be slightly wrong, and a running total shows all of them. Use numeric for anything that has to add up exactly."
```

## Practice

```task
id: rt-running-and-checked
title: "A running total, and two ways to check it"
goal: |
  In `/home/learner/lab/window/rt`, the setup has created `tx (id, d, region, amt)` - seven rows for
  region `a` over two months, with a gap in the dates, and three rows for region `b`.

  Use `psql -tA -F '|'` for every file. Files 1 to 3 cover region `a` only, ordered by date.

  1. Write `running.txt`: `d|amt|running`, the running total with the frame written out in full.
  2. Write `checks.txt`: two lines - the plain total of region `a` from a GROUP BY, and then the
     number of rows where the running total disagrees with a correlated subquery that sums every
     row of the same region up to and including this date. Use IS DISTINCT FROM for the
     disagreement count.
  3. Write `share.txt`: `d|running|pct`, where `pct` is the running total as a percentage of the
     region's whole total, rounded to two decimals. The last row must read 100.00.
  4. Write `peak.txt`: `d|amt|n|peak|below`, where `n` is the number of rows so far, `peak` the
     largest amount so far and `below` how far this amount is under that peak.
folder: /home/learner/lab/window/rt
setup: |
  mkdir -p /home/learner/lab/window/rt
  rm -f /home/learner/lab/window/rt/*.txt
  psql -q -c "DROP TABLE IF EXISTS tx CASCADE" \
    -c "CREATE TABLE tx (id int primary key, d date, region text, amt int)" \
    -c "INSERT INTO tx VALUES (1,'2026-01-01','a',100),(2,'2026-01-02','a',200),(3,'2026-01-03','a',50),(4,'2026-01-05','a',150),(5,'2026-01-31','a',500),(6,'2026-02-01','a',300),(7,'2026-02-02','a',100),(8,'2026-01-01','b',10),(9,'2026-01-02','b',20),(10,'2026-02-01','b',30)" \
    -c "ANALYZE tx"
hints:
  - "The running total's last row and the GROUP BY total are the same number."
  - "A percentage of integers needs a numeric literal, or the division truncates."
  - "The correlated subquery takes its region and its date from the outer row."
checks:
  - name: "The running total"
    run: cd /home/learner/lab/window/rt && test -s running.txt && cat running.txt
    expect: |
      2026-01-01|100|100
      2026-01-02|200|300
      2026-01-03|50|350
      2026-01-05|150|500
      2026-01-31|500|1000
      2026-02-01|300|1300
      2026-02-02|100|1400
  - name: "The total it must end on, and no disagreements"
    run: cd /home/learner/lab/window/rt && test -s checks.txt && cat checks.txt
    expect: |
      1400
      0
  - name: "The cumulative share ends at 100"
    run: cd /home/learner/lab/window/rt && test -s share.txt && cat share.txt
    expect: |
      2026-01-01|100|7.14
      2026-01-02|300|21.43
      2026-01-03|350|25.00
      2026-01-05|500|35.71
      2026-01-31|1000|71.43
      2026-02-01|1300|92.86
      2026-02-02|1400|100.00
  - name: "The running peak and the distance below it"
    run: cd /home/learner/lab/window/rt && test -s peak.txt && cat peak.txt
    expect: |
      2026-01-01|100|1|100|0
      2026-01-02|200|2|200|0
      2026-01-03|50|3|200|-150
      2026-01-05|150|4|200|-50
      2026-01-31|500|5|500|0
      2026-02-01|300|6|500|-200
      2026-02-02|100|7|500|-400
solution: |
  cd ~/lab/window/rt
  psql -tA -F '|' -c "select d, amt, sum(amt) over w from tx where region = 'a' window w as (order by d rows between unbounded preceding and current row) order by d" > running.txt
  psql -tA -c "select sum(amt) from tx where region = 'a'" > checks.txt
  psql -tA -c "select count(*) from (select t.d, (select sum(t2.amt) from tx t2 where t2.region = t.region and t2.d <= t.d) as a, sum(t.amt) over (order by t.d rows between unbounded preceding and current row) as b from tx t where t.region = 'a') s where a is distinct from b" >> checks.txt
  psql -tA -F '|' -c "select d, sum(amt) over w, round(100.0 * sum(amt) over w / sum(amt) over (), 2) from tx where region = 'a' window w as (order by d rows between unbounded preceding and current row) order by d" > share.txt
  psql -tA -F '|' -c "select d, amt, count(*) over w, max(amt) over w, amt - max(amt) over w from tx where region = 'a' window w as (order by d rows between unbounded preceding and current row) order by d" > peak.txt
  cat running.txt checks.txt share.txt peak.txt
```

```task
id: rt-moving-and-divisor
title: "A moving average, and the divisor"
goal: |
  Still in `/home/learner/lab/window/rt`, region `a` only, ordered by date, with
  `psql -tA -F '|'`.

  1. Write `trailing.txt`: `d|amt|avg3|n`, a trailing three-row average rounded to two decimals,
     with the number of rows its frame actually covered.
  2. Write `centred.txt`: `d|amt|avg3|n` for the centred three-row version - one row back, one row
     forward.
  3. Write `wrong.txt`: `d|trunc|const|proper` for the trailing three-row frame, where `trunc` is
     the windowed sum divided by the windowed count with no cast, `const` is the windowed sum
     divided by `3.0` rounded to two decimals, and `proper` is the rounded average. The three
     disagree.
  4. Write `expanding.txt`: `d|moving|expanding`, the trailing three-row average beside the average
     over everything so far, both rounded to two decimals.
folder: /home/learner/lab/window/rt
setup: |
  mkdir -p /home/learner/lab/window/rt
  rm -f /home/learner/lab/window/rt/trailing.txt /home/learner/lab/window/rt/centred.txt /home/learner/lab/window/rt/wrong.txt /home/learner/lab/window/rt/expanding.txt
  psql -q -c "DROP TABLE IF EXISTS tx CASCADE" \
    -c "CREATE TABLE tx (id int primary key, d date, region text, amt int)" \
    -c "INSERT INTO tx VALUES (1,'2026-01-01','a',100),(2,'2026-01-02','a',200),(3,'2026-01-03','a',50),(4,'2026-01-05','a',150),(5,'2026-01-31','a',500),(6,'2026-02-01','a',300),(7,'2026-02-02','a',100),(8,'2026-01-01','b',10),(9,'2026-01-02','b',20),(10,'2026-02-01','b',30)" \
    -c "ANALYZE tx"
hints:
  - "count(*) over the same window is the frame's own row count."
  - "The two ends of a partition are where a hand-rolled divisor goes wrong."
  - "An unbounded-preceding frame gives an expanding average, not a moving one."
checks:
  - name: "The trailing average and its divisor"
    run: cd /home/learner/lab/window/rt && test -s trailing.txt && cat trailing.txt
    expect: |
      2026-01-01|100|100.00|1
      2026-01-02|200|150.00|2
      2026-01-03|50|116.67|3
      2026-01-05|150|133.33|3
      2026-01-31|500|233.33|3
      2026-02-01|300|316.67|3
      2026-02-02|100|300.00|3
  - name: "The centred average and its divisor"
    run: cd /home/learner/lab/window/rt && test -s centred.txt && cat centred.txt
    expect: |
      2026-01-01|100|150.00|2
      2026-01-02|200|116.67|3
      2026-01-03|50|133.33|3
      2026-01-05|150|233.33|3
      2026-01-31|500|316.67|3
      2026-02-01|300|300.00|3
      2026-02-02|100|200.00|2
  - name: "Two wrong divisors beside the right one"
    run: cd /home/learner/lab/window/rt && test -s wrong.txt && cat wrong.txt
    expect: |
      2026-01-01|100|33.33|100.00
      2026-01-02|150|100.00|150.00
      2026-01-03|116|116.67|116.67
      2026-01-05|133|133.33|133.33
      2026-01-31|233|233.33|233.33
      2026-02-01|316|316.67|316.67
      2026-02-02|300|300.00|300.00
  - name: "Moving beside expanding"
    run: cd /home/learner/lab/window/rt && test -s expanding.txt && cat expanding.txt
    expect: |
      2026-01-01|100.00|100.00
      2026-01-02|150.00|150.00
      2026-01-03|116.67|116.67
      2026-01-05|133.33|125.00
      2026-01-31|233.33|200.00
      2026-02-01|316.67|216.67
      2026-02-02|300.00|200.00
solution: |
  cd ~/lab/window/rt
  psql -tA -F '|' -c "select d, amt, round(avg(amt) over w, 2), count(*) over w from tx where region = 'a' window w as (order by d rows between 2 preceding and current row) order by d" > trailing.txt
  psql -tA -F '|' -c "select d, amt, round(avg(amt) over w, 2), count(*) over w from tx where region = 'a' window w as (order by d rows between 1 preceding and 1 following) order by d" > centred.txt
  psql -tA -F '|' -c "select d, sum(amt) over w / count(*) over w, round(sum(amt) over w / 3.0, 2), round(avg(amt) over w, 2) from tx where region = 'a' window w as (order by d rows between 2 preceding and current row) order by d" > wrong.txt
  psql -tA -F '|' -c "select d, round(avg(amt) over (order by d rows between 2 preceding and current row), 2), round(avg(amt) over (order by d rows between unbounded preceding and current row), 2) from tx where region = 'a' order by d" > expanding.txt
  cat trailing.txt centred.txt wrong.txt expanding.txt
```

```task
id: rt-reset-and-period
title: "Resetting the total, and the length of a period"
goal: |
  Still in `/home/learner/lab/window/rt`, with `psql -tA -F '|'`.

  1. Write `mtd.txt`: `d|amt|mtd|all_time` for region `a` ordered by date - a running total that
     restarts each calendar month beside one that does not restart at all.
  2. Write `regions.txt`: `region|d|running` for every row in the table, the running total restarted
     per region, ordered by region then date.
  3. Write `ends.txt`: `region|last_running|total` - one line per region, holding the last value of
     that region's running total and the region's plain total, which must agree.
  4. Write `period.txt`: `d|last7rows|last7days` for region `a` ordered by date - the total over the
     last seven rows beside the total over the last seven days.
  5. Write `months.txt`: `month|month_total|running` over the whole table - one row per calendar
     month, the month's total and the running total of the monthly totals, with the month printed as
     a date.
folder: /home/learner/lab/window/rt
setup: |
  mkdir -p /home/learner/lab/window/rt
  rm -f /home/learner/lab/window/rt/mtd.txt /home/learner/lab/window/rt/regions.txt /home/learner/lab/window/rt/ends.txt /home/learner/lab/window/rt/period.txt /home/learner/lab/window/rt/months.txt
  psql -q -c "DROP TABLE IF EXISTS tx CASCADE" \
    -c "CREATE TABLE tx (id int primary key, d date, region text, amt int)" \
    -c "INSERT INTO tx VALUES (1,'2026-01-01','a',100),(2,'2026-01-02','a',200),(3,'2026-01-03','a',50),(4,'2026-01-05','a',150),(5,'2026-01-31','a',500),(6,'2026-02-01','a',300),(7,'2026-02-02','a',100),(8,'2026-01-01','b',10),(9,'2026-01-02','b',20),(10,'2026-02-01','b',30)" \
    -c "ANALYZE tx"
hints:
  - "date_trunc on the month is the partition key for a month-to-date total."
  - "The last value of a partition's running total is the partition's total - a GROUP BY proves it."
  - "A seven-day frame is RANGE with an interval; a seven-row frame counts rows."
checks:
  - name: "Month to date beside all time"
    run: cd /home/learner/lab/window/rt && test -s mtd.txt && cat mtd.txt
    expect: |
      2026-01-01|100|100|100
      2026-01-02|200|300|300
      2026-01-03|50|350|350
      2026-01-05|150|500|500
      2026-01-31|500|1000|1000
      2026-02-01|300|300|1300
      2026-02-02|100|400|1400
  - name: "One running total per region"
    run: cd /home/learner/lab/window/rt && test -s regions.txt && cat regions.txt
    expect: |
      a|2026-01-01|100
      a|2026-01-02|300
      a|2026-01-03|350
      a|2026-01-05|500
      a|2026-01-31|1000
      a|2026-02-01|1300
      a|2026-02-02|1400
      b|2026-01-01|10
      b|2026-01-02|30
      b|2026-02-01|60
  - name: "Each region's last figure is its total"
    run: cd /home/learner/lab/window/rt && test -s ends.txt && cat ends.txt
    expect: |
      a|1400|1400
      b|60|60
  - name: "Seven rows against seven days"
    run: cd /home/learner/lab/window/rt && test -s period.txt && cat period.txt
    expect: |
      2026-01-01|100|100
      2026-01-02|300|300
      2026-01-03|350|350
      2026-01-05|500|500
      2026-01-31|1000|500
      2026-02-01|1300|800
      2026-02-02|1400|900
  - name: "A running total of monthly totals"
    run: cd /home/learner/lab/window/rt && test -s months.txt && cat months.txt
    expect: |
      2026-01-01|1030|1030
      2026-02-01|430|1460
solution: |
  cd ~/lab/window/rt
  psql -tA -F '|' -c "select d, amt, sum(amt) over (partition by date_trunc('month', d) order by d rows between unbounded preceding and current row), sum(amt) over (order by d rows between unbounded preceding and current row) from tx where region = 'a' order by d" > mtd.txt
  psql -tA -F '|' -c "select region, d, sum(amt) over (partition by region order by d rows between unbounded preceding and current row) from tx order by region, d" > regions.txt
  psql -tA -F '|' -c "select s.region, s.running, g.total from (select region, d, sum(amt) over (partition by region order by d rows between unbounded preceding and current row) as running, row_number() over (partition by region order by d desc) as rn from tx) s join (select region, sum(amt) as total from tx group by region) g on g.region = s.region where s.rn = 1 order by s.region" > ends.txt
  psql -tA -F '|' -c "select d, sum(amt) over (order by d rows between 6 preceding and current row), sum(amt) over (order by d range between interval '6 days' preceding and current row) from tx where region = 'a' order by d" > period.txt
  psql -tA -F '|' -c "select date_trunc('month', d)::date, sum(amt), sum(sum(amt)) over (order by date_trunc('month', d) rows between unbounded preceding and current row) from tx group by date_trunc('month', d) order by 1" > months.txt
  cat mtd.txt regions.txt ends.txt period.txt months.txt
```
