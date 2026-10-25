---
id: ranking-functions
title: "Ranking functions"
summary: "The six functions that number rows instead of aggregating them: row_number, rank and dense_rank on the same tied column, which peer gets which number and how to make that your decision, percent_rank and cume_dist, ntile and its uneven buckets, why a frame clause does nothing here, and the Run Condition that lets a filtered rank stop the scan after four rows."
minutes: 30
objectives:
  - Tell row_number, rank and dense_rank apart on a column with ties
  - Make the numbering of tied rows a decision rather than an accident
  - Read percent_rank and cume_dist, and cast them before rounding
  - Split a partition into buckets with ntile and predict the uneven sizes
  - Explain why a frame clause and FILTER do nothing for a ranking function
  - Filter on a rank through a subquery and find the Run Condition in the plan
sources:
  - title: "PostgreSQL window functions"
    url: https://www.postgresql.org/docs/18/functions-window.html
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
resources:
  - title: "PostgreSQL window function processing"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-WINDOW
    kind: reference
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
    kind: reference
---

Everything so far has put an *aggregate* in a window. The other half of the window functions are
not aggregates at all: they take no column and return a position. There are six of them —
`row_number`, `rank`, `dense_rank`, `percent_rank`, `cume_dist` and `ntile` — and the whole
difference between the first three is what they do when two rows tie.

The fixture is a small score table with two ties in it: `eve` and `fay` both on 40, `bo` and `cy`
both on 20.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sc CASCADE" \
    -c "CREATE TABLE sc (id int primary key, team text, player text, pts int)" \
    -c "INSERT INTO sc VALUES (1,'red','ana',30),(2,'red','bo',20),(3,'red','cy',20),(4,'red','di',10),(5,'blue','eve',40),(6,'blue','fay',40),(7,'blue','gus',25)" \
    -c "ANALYZE sc"
$ psql -c "select * from sc order by id"
 id | team | player | pts 
----+------+--------+-----
  1 | red  | ana    |  30
  2 | red  | bo     |  20
  3 | red  | cy     |  20
  4 | red  | di     |  10
  5 | blue | eve    |  40
  6 | blue | fay    |  40
  7 | blue | gus    |  25
(7 rows)
```

## The three numberings

One statement, one window, three functions:

```console runnable
$ psql -c "select player, pts, row_number() over w as rn, rank() over w as rnk, dense_rank() over w as dns from sc window w as (order by pts desc) order by pts desc, player"
 player | pts | rn | rnk | dns 
--------+-----+----+-----+-----
 eve    |  40 |  1 |   1 |   1
 fay    |  40 |  2 |   1 |   1
 ana    |  30 |  3 |   3 |   2
 gus    |  25 |  4 |   4 |   3
 bo     |  20 |  5 |   5 |   4
 cy     |  20 |  6 |   5 |   4
 di     |  10 |  7 |   7 |   5
(7 rows)
```

Read the three columns down the page:

- `row_number` is `1, 2, 3, 4, 5, 6, 7`. It numbers rows, nothing else. Every number is used exactly
  once, and the tie is broken somehow — more on that below.
- `rank` is `1, 1, 3, 4, 5, 5, 7`. Tied rows share a number, and the next row gets the number it
  would have had anyway, so the sequence has gaps. That is the placing a race gives out: two people
  tie for first, nobody is second, the next one home is third.
- `dense_rank` is `1, 1, 2, 3, 4, 4, 5`. Tied rows share a number and nothing is skipped, so the
  value counts *distinct* values seen so far rather than rows.

The gap is the whole story. `rank` has to add the size of the peer group to the next number; the
previous lesson's peer count is exactly what it adds:

```console runnable
$ psql -c "select player, pts, rank() over w as rnk, count(*) over w as through_peers, count(*) over (partition by pts) as peers from sc window w as (order by pts desc) order by pts desc, player"
 player | pts | rnk | through_peers | peers 
--------+-----+-----+---------------+-------
 eve    |  40 |   1 |             2 |     2
 fay    |  40 |   1 |             2 |     2
 ana    |  30 |   3 |             3 |     1
 gus    |  25 |   4 |             4 |     1
 bo     |  20 |   5 |             6 |     2
 cy     |  20 |   5 |             6 |     2
 di     |  10 |   7 |             7 |     1
(7 rows)
```

`through_peers` is `count(*)` under the default frame, which runs to the last peer — the position of
the *last* member of the group. `rnk` is the position of the first. They differ by `peers - 1`, and
the next `rnk` after a group of two is two more than the one before it.

**Which one do you want?**

- A number per row with no duplicates, for paging, de-duplicating or picking one row — `row_number`.
- A placing where ties share a position and the following position is pushed down — `rank`.
- A level counter, where the third distinct value is 3 no matter how many rows carry the first two —
  `dense_rank`.

## Which tied row gets which number

Add the tie-breaker to the window's order and the three columns converge:

```console runnable
$ psql -c "select player, pts, row_number() over w as rn, rank() over w as rnk, dense_rank() over w as dns from sc window w as (order by pts desc, player) order by pts desc, player"
 player | pts | rn | rnk | dns 
--------+-----+----+-----+-----
 eve    |  40 |  1 |   1 |   1
 fay    |  40 |  2 |   2 |   2
 ana    |  30 |  3 |   3 |   3
 gus    |  25 |  4 |   4 |   4
 bo     |  20 |  5 |   5 |   5
 cy     |  20 |  6 |   6 |   6
 di     |  10 |  7 |   7 |   7
(7 rows)
```

With `player` in the order there are no peers left, so all three functions agree and the question of
ties never arises. That is worth knowing in both directions: the three functions differ only where
the window's `ORDER BY` leaves rows indistinguishable.

And when it does leave them indistinguishable, which of them gets the lower `row_number` is not
something your SQL asked for. It is whatever order the rows arrived in, and that is the planner's
business, not yours. Say which you want and you get it:

```console runnable
$ psql -c "select player, pts, row_number() over (order by pts desc, id) as by_id, row_number() over (order by pts desc, id desc) as by_id_desc from sc order by pts desc, id"
 player | pts | by_id | by_id_desc 
--------+-----+-------+------------
 eve    |  40 |     1 |          2
 fay    |  40 |     2 |          1
 ana    |  30 |     3 |          3
 gus    |  25 |     4 |          4
 bo     |  20 |     5 |          6
 cy     |  20 |     6 |          5
 di     |  10 |     7 |          7
(7 rows)
```

Same rows, same points, two different numberings, both of them *defined*. A `row_number` whose
window order is not unique is a lottery that happens to have been consistent so far — it can change
when the table grows an index, when the row count crosses a plan threshold, or when the same query
runs on another machine. If you are numbering rows to page through them, that lottery is how pages
come back with a row missing and another one twice.

## Nothing to order by

A ranking function with no `ORDER BY` in the window is legal, and it answers the only thing it can:

```console runnable
$ psql -c "select player, pts, row_number() over () as rn, rank() over () as rnk, dense_rank() over () as dns from sc order by id"
 player | pts | rn | rnk | dns 
--------+-----+----+-----+-----
 ana    |  30 |  1 |   1 |   1
 bo     |  20 |  2 |   1 |   1
 cy     |  20 |  3 |   1 |   1
 di     |  10 |  4 |   1 |   1
 eve    |  40 |  5 |   1 |   1
 fay    |  40 |  6 |   1 |   1
 gus    |  25 |  7 |   1 |   1
(7 rows)
```

With no order, every row is a peer of every other, so the whole partition is one group: `rank` and
`dense_rank` are `1` everywhere. `row_number` still counts, in arrival order, which here happened to
be the table's physical order and is guaranteed to be nothing in particular. `row_number() over ()`
is sometimes used to label rows of a result for display, and that is the one honest use of it.

## Per group

`PARTITION BY` restarts the numbering, exactly as it restarts an aggregate:

```console runnable
$ psql -c "select team, player, pts, rank() over (partition by team order by pts desc) as rnk, dense_rank() over (partition by team order by pts desc) as dns, row_number() over (partition by team order by pts desc, player) as rn from sc order by team, pts desc, player"
 team | player | pts | rnk | dns | rn 
------+--------+-----+-----+-----+----
 blue | eve    |  40 |   1 |   1 |  1
 blue | fay    |  40 |   1 |   1 |  2
 blue | gus    |  25 |   3 |   2 |  3
 red  | ana    |  30 |   1 |   1 |  1
 red  | bo     |  20 |   2 |   2 |  2
 red  | cy     |  20 |   2 |   2 |  3
 red  | di     |  10 |   4 |   3 |  4
(7 rows)
```

Both teams start at 1. Blue's tie at the top pushes `gus` to `rnk` 3 while his `dns` is 2; red's tie
in the middle pushes `di` to 4 while his `dns` is 3.

## percent_rank and cume_dist

Two functions turn a position into a fraction, which is what you want when the partition's size is
not fixed:

```console runnable
$ psql -c "select player, pts, rank() over w as rnk, round((percent_rank() over w)::numeric, 3) as pct, round((cume_dist() over w)::numeric, 3) as cume from sc window w as (order by pts desc) order by pts desc, player"
 player | pts | rnk |  pct  | cume  
--------+-----+-----+-------+-------
 eve    |  40 |   1 | 0.000 | 0.286
 fay    |  40 |   1 | 0.000 | 0.286
 ana    |  30 |   3 | 0.333 | 0.429
 gus    |  25 |   4 | 0.500 | 0.571
 bo     |  20 |   5 | 0.667 | 0.857
 cy     |  20 |   5 | 0.667 | 0.857
 di     |  10 |   7 | 1.000 | 1.000
(7 rows)
```

`percent_rank` is `(rank - 1) / (rows - 1)`: it runs from 0 at the top to 1 at the bottom, and with
seven rows the step is a sixth. `ana` has rank 3, so `(3 - 1) / 6` is `0.333`.

`cume_dist` is `rows at or above this one, peers included, over the total`: `eve` and `fay` are two
of seven, `0.286`; through `ana` it is three of seven, `0.429`; through `cy` it is six of seven,
`0.857`. It never reaches 0 and always reaches 1.

Both return `double precision`, unlike the three integer counters:

```console runnable
$ psql -c "select pg_typeof(percent_rank() over (order by pts)) as pct, pg_typeof(cume_dist() over (order by pts)) as cume, pg_typeof(rank() over (order by pts)) as rnk, pg_typeof(ntile(2) over (order by pts)) as nt from sc limit 1"
       pct        |       cume       |  rnk   |   nt    
------------------+------------------+--------+---------
 double precision | double precision | bigint | integer
(1 row)
```

Which is why rounding one needs a cast — there is no two-argument `round` for a float:

```console runnable
$ psql -c "select player, round(percent_rank() over (order by pts desc), 3) from sc"
ERROR:  function round(double precision, integer) does not exist
LINE 1: select player, round(percent_rank() over (order by pts desc)...
                       ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

On a partition of one row, `percent_rank` would divide by zero and does not:

```console runnable
$ psql -c "select player, percent_rank() over (order by pts) as pct, cume_dist() over (order by pts) as cume from sc where id = 1"
 player | pct | cume 
--------+-----+------
 ana    |   0 |    1
(1 row)
```

## ntile

`ntile(n)` splits the partition into `n` buckets as evenly as it can and tells each row which bucket
it is in. Seven rows into three:

```console runnable
$ psql -c "select player, pts, ntile(3) over (order by pts desc, player) as bucket from sc order by pts desc, player"
 player | pts | bucket 
--------+-----+--------
 eve    |  40 |      1
 fay    |  40 |      1
 ana    |  30 |      1
 gus    |  25 |      2
 bo     |  20 |      2
 cy     |  20 |      3
 di     |  10 |      3
(7 rows)
```

Three, two, two. Seven does not divide by three, so the remainder goes to the buckets at the front —
the first `rows % n` buckets get one row more than the rest. Into four it is two, two, two, one:

```console runnable
$ psql -c "select player, pts, ntile(4) over (order by pts desc, player) as bucket from sc order by pts desc, player"
 player | pts | bucket 
--------+-----+--------
 eve    |  40 |      1
 fay    |  40 |      1
 ana    |  30 |      2
 gus    |  25 |      2
 bo     |  20 |      3
 cy     |  20 |      3
 di     |  10 |      4
(7 rows)
```

Ask for more buckets than there are rows and the extra buckets are simply not used — every row gets
its own, and bucket numbers stop at the row count:

```console runnable
$ psql -c "select player, ntile(10) over (order by pts desc, player) as bucket from sc order by pts desc, player"
 player | bucket 
--------+--------
 eve    |      1
 fay    |      2
 ana    |      3
 gus    |      4
 bo     |      5
 cy     |      6
 di     |      7
(7 rows)
```

`ntile` splits by position, not by value, so a tie means nothing to it. Into two buckets, the two
rows on 20 land on either side of the line:

```console runnable
$ psql -c "select player, pts, ntile(2) over (order by pts desc, player) as bucket from sc order by pts desc, player"
 player | pts | bucket 
--------+-----+--------
 eve    |  40 |      1
 fay    |  40 |      1
 ana    |  30 |      1
 gus    |  25 |      1
 bo     |  20 |      2
 cy     |  20 |      2
 di     |  10 |      2
(7 rows)
```

That is the thing to remember before using `ntile` on real data: quartiles from `ntile(4)` are
quartiles *of the row order*, and two rows with the same value can end up in different quartiles. If
the boundary matters, rank first and cut on the value.

The argument must be positive:

```console runnable
$ psql -c "select player, ntile(0) over (order by pts desc) from sc"
ERROR:  argument of ntile must be greater than zero
```

A null argument is not an error — it produces null buckets:

```console runnable
$ psql -c "select player, ntile(null) over (order by pts desc, player) as bucket from sc order by pts desc, player limit 3"
 player | bucket 
--------+--------
 eve    |       
 fay    |       
 ana    |       
(3 rows)
```

And it is read once per partition, from the first row, not re-read per row. Passing a column proves
it — `eve` sorts first and her `id` is 5, so the whole partition is cut into five:

```console runnable
$ psql -c "select player, pts, ntile(id) over (order by pts desc, player) as b from sc order by pts desc, player"
 player | pts | b 
--------+-----+---
 eve    |  40 | 1
 fay    |  40 | 1
 ana    |  30 | 2
 gus    |  25 | 2
 bo     |  20 | 3
 cy     |  20 | 4
 di     |  10 | 5
(7 rows)
```

Seven rows into five buckets is two, two, one, one, one. Write a constant.

Per partition, `ntile` restarts like everything else:

```console runnable
$ psql -c "select team, player, pts, ntile(2) over (partition by team order by pts desc, player) as bucket from sc order by team, pts desc, player"
 team | player | pts | bucket 
------+--------+-----+--------
 blue | eve    |  40 |      1
 blue | fay    |  40 |      1
 blue | gus    |  25 |      2
 red  | ana    |  30 |      1
 red  | bo     |  20 |      1
 red  | cy     |  20 |      2
 red  | di     |  10 |      2
(7 rows)
```

Blue's three rows split two and one; red's four split two and two.

## The frame does nothing here

A frame clause is accepted on a ranking function and has no effect whatsoever:

```console runnable
$ psql -c "select player, pts, row_number() over (order by pts desc, player rows between 1 preceding and 1 following) as rn, rank() over (order by pts desc rows between 1 preceding and 1 following) as rnk from sc order by pts desc, player"
 player | pts | rn | rnk 
--------+-----+----+-----
 eve    |  40 |  1 |   1
 fay    |  40 |  2 |   1
 ana    |  30 |  3 |   3
 gus    |  25 |  4 |   4
 bo     |  20 |  5 |   5
 cy     |  20 |  6 |   5
 di     |  10 |  7 |   7
(7 rows)
```

Identical to the frameless version. These functions are defined in terms of the partition and the
order, not in terms of a frame, so there is nothing for a frame to change — and the planner knows
it. Watch what it writes in the plan:

```console runnable
$ psql -tAq -c "explain (costs off) select player, row_number() over w, rank() over w, dense_rank() over w from sc window w as (order by pts desc)"
WindowAgg
  Window: w AS (ORDER BY pts ROWS UNBOUNDED PRECEDING)
  ->  Sort
        Sort Key: pts DESC
        ->  Seq Scan on sc
```

The window was written with no frame, which would make it the peer-extending `RANGE` default, and
the plan says `ROWS UNBOUNDED PRECEDING` instead. Since none of the three functions reads a frame,
the planner substitutes the cheapest one — a frame that never needs the next row — and the window
node buffers nothing. A window aggregate in the same position keeps its real frame:

```console runnable
$ psql -tAq -c "explain (costs off) select player, sum(pts) over (order by pts desc) from sc"
WindowAgg
  Window: w1 AS (ORDER BY pts)
  ->  Sort
        Sort Key: pts DESC
        ->  Seq Scan on sc
```

No frame printed, which is the default `RANGE` frame, which is the one that reaches through the
peers. Also worth noting in both plans: the `DESC` appears on the `Sort Key` line and not inside the
window's own parentheses, so the direction of a window's order is read from the sort beneath it.

Three more things these functions do not take. No arguments, except `ntile`:

```console runnable
$ psql -c "select player, rank(pts) over (order by pts desc) from sc"
ERROR:  WITHIN GROUP is required for ordered-set aggregate rank
LINE 1: select player, rank(pts) over (order by pts desc) from sc
                       ^
$ psql -c "select player, row_number(pts) over (order by pts desc) from sc"
ERROR:  function row_number(integer) does not exist
LINE 1: select player, row_number(pts) over (order by pts desc) from...
                       ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

The first message is a surprise worth knowing: there *is* a `rank(x)`, a different function
altogether, which answers where a hypothetical value would have placed and is written
`rank(x) within group (order by …)`. Passing an argument to the window `rank` makes PostgreSQL think
you meant that one.

`ntile` is the only one that requires its argument:

```console runnable
$ psql -c "select player, ntile() over (order by pts desc) from sc"
ERROR:  function ntile() does not exist
LINE 1: select player, ntile() over (order by pts desc) from sc
                       ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

No `OVER`, no function:

```console runnable
$ psql -c "select player, rank() from sc"
ERROR:  window function rank requires an OVER clause
LINE 1: select player, rank() from sc
                       ^
```

And no `FILTER`, which the aggregates in a window do accept:

```console runnable
$ psql -c "select player, rank() filter (where pts > 20) over (order by pts desc) from sc"
ERROR:  FILTER is not implemented for non-aggregate window functions
LINE 1: select player, rank() filter (where pts > 20) over (order by...
                       ^
```

The message names the category these six belong to. A ranking function is a *non-aggregate* window
function, and `FILTER`, `DISTINCT` and the frame are all aggregate business.

## Filtering on a rank

The most common thing anyone wants from a rank is the top few, and the obvious way does not work:

```console runnable
$ psql -c "select player, pts from sc where rank() over (order by pts desc) <= 3"
ERROR:  window functions are not allowed in WHERE
LINE 1: select player, pts from sc where rank() over (order by pts d...
                                         ^
```

`WHERE` runs before the window, as the first lesson of this module showed, so the rank does not
exist yet. Compute it in a subquery and filter outside:

```console runnable
$ psql -c "select player, pts, rnk from (select player, pts, rank() over (order by pts desc, player) as rnk from sc) s where rnk <= 3 order by rnk"
 player | pts | rnk 
--------+-----+-----
 eve    |  40 |   1
 fay    |  40 |   2
 ana    |  30 |   3
(3 rows)
```

This reads like it must compute every rank and throw most away, and for a long time it did.
PostgreSQL now recognises the shape and pushes the condition *into* the window node:

```console runnable
$ psql -tAq -c "explain (costs off) select * from (select player, pts, row_number() over (order by pts desc) as rn from sc) s where rn < 4"
WindowAgg
  Window: w1 AS (ORDER BY sc.pts ROWS UNBOUNDED PRECEDING)
  Run Condition: (row_number() OVER w1 < 4)
  ->  Sort
        Sort Key: sc.pts DESC
        ->  Seq Scan on sc
```

`Run Condition` is a stop sign. These functions never decrease as the window walks the partition, so
once the condition is false it stays false, and the node can stop pulling rows. Twenty thousand rows
with a primary key, first with no filter:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, grp int, n int)" \
    -c "INSERT INTO big SELECT g, g % 50, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(rn) from (select row_number() over (order by id) as rn from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id ROWS UNBOUNDED PRECEDING)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Only Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Heap Fetches: 0
              Index Searches: 1
```

Then the same window with the filter:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select * from (select id, row_number() over (order by id) as rn from big) s where rn < 4"
WindowAgg (actual rows=3.00 loops=1)
  Window: w1 AS (ORDER BY big.id ROWS UNBOUNDED PRECEDING)
  Run Condition: (row_number() OVER w1 < 4)
  Storage: Memory  Maximum Storage: 17kB
  ->  Index Only Scan using big_pkey on big (actual rows=4.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
```

Four rows read out of twenty thousand — three that pass and one to discover the condition has
turned false. The index supplied the order, so there was no sort to pay for either.

All six of these functions get a run condition:

```console runnable
$ psql -tAq -c "explain (costs off) select * from (select player, pts, rank() over (order by pts desc) as rnk from sc) s where rnk <= 3"
WindowAgg
  Window: w1 AS (ORDER BY sc.pts ROWS UNBOUNDED PRECEDING)
  Run Condition: (rank() OVER w1 <= 3)
  ->  Sort
        Sort Key: sc.pts DESC
        ->  Seq Scan on sc
$ psql -tAq -c "explain (costs off) select * from (select player, ntile(4) over (order by pts desc) as b from sc) s where b < 3"
Subquery Scan on s
  ->  WindowAgg
        Window: w1 AS (ORDER BY sc.pts ROWS UNBOUNDED PRECEDING)
        Run Condition: (ntile(4) OVER w1 < 3)
        ->  Sort
              Sort Key: sc.pts DESC
              ->  Seq Scan on sc
$ psql -tAq -c "explain (costs off) select * from (select player, cume_dist() over (order by pts desc) as c from sc) s where c < 0.5"
Subquery Scan on s
  ->  WindowAgg
        Window: w1 AS (ORDER BY sc.pts ROWS UNBOUNDED PRECEDING)
        Run Condition: (cume_dist() OVER w1 < '0.5'::double precision)
        ->  Sort
              Sort Key: sc.pts DESC
              ->  Seq Scan on sc
```

A window *aggregate* gets none, because a running sum can go down again and a later row might pass
after an earlier one failed. The condition stays outside, as a plain `Filter`:

```console runnable
$ psql -tAq -c "explain (costs off) select * from (select player, sum(pts) over (order by pts desc) as t from sc) s where t < 100"
Subquery Scan on s
  Filter: (s.t < 100)
  ->  WindowAgg
        Window: w1 AS (ORDER BY sc.pts)
        ->  Sort
              Sort Key: sc.pts DESC
              ->  Seq Scan on sc
```

Nor does a condition that only rules out the *start* of the partition — there is nothing to stop
early for:

```console runnable
$ psql -tAq -c "explain (costs off) select * from (select player, row_number() over (order by pts desc) as rn from sc) s where rn > 4"
Subquery Scan on s
  Filter: (s.rn > 4)
  ->  WindowAgg
        Window: w1 AS (ORDER BY sc.pts ROWS UNBOUNDED PRECEDING)
        ->  Sort
              Sort Key: sc.pts DESC
              ->  Seq Scan on sc
```

An equality gets both treatments, a run condition for the upper half and a filter for the lower:

```console runnable
$ psql -tAq -c "explain (costs off) select * from (select player, row_number() over (order by pts desc) as rn from sc) s where rn = 1"
Subquery Scan on s
  Filter: (s.rn = 1)
  ->  WindowAgg
        Window: w1 AS (ORDER BY sc.pts ROWS UNBOUNDED PRECEDING)
        Run Condition: (row_number() OVER w1 <= 1)
        ->  Sort
              Sort Key: sc.pts DESC
              ->  Seq Scan on sc
```

Two limits are worth being honest about. A run condition stops the *window*, not the sort beneath
it — a partitioned ranking still has to sort every row before the first bucket can be emitted:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select count(*) from (select id, row_number() over (partition by grp order by id) as rn from big) s where rn <= 3"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=150.00 loops=1)
        Window: w1 AS (PARTITION BY big.grp ORDER BY big.id ROWS UNBOUNDED PRECEDING)
        Run Condition: (row_number() OVER w1 <= 3)
        Storage: Memory  Maximum Storage: 17kB
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: big.grp, big.id
              Sort Method: quicksort  Memory: 1237kB
              ->  Seq Scan on big (actual rows=20000.00 loops=1)
```

150 rows out — three from each of fifty groups — after sorting all twenty thousand. The next lesson
but two takes that query apart and compares it with the `LATERAL` version, which can use an index
per group instead.

And with no partition at all, `LIMIT` says the same thing more cheaply, with no window node to run:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select id from big order by id limit 3"
Limit (actual rows=3.00 loops=1)
  ->  Index Only Scan using big_pkey on big (actual rows=3.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
```

A `row_number` filter earns its keep when the numbering is *per group*, or when you need the number
itself in the output. For the plain top three of everything, use `LIMIT`. [[explain-and-the-planner]]
covers reading these plans in full.

## One row per group

The most useful thing `row_number` does is reduce a group to one row — the newest order per
customer, the latest reading per sensor, one survivor per duplicate key:

```console runnable
$ psql -c "select team, player, pts from (select team, player, pts, row_number() over (partition by team order by pts desc, player) as rn from sc) s where rn = 1 order by team"
 team | player | pts 
------+--------+-----
 blue | eve    |  40
 red  | ana    |  30
(2 rows)
```

Note the tie-breaker again. `blue` has two rows on 40 and exactly one of them must come back; with
`, player` in the order it is `eve` every time, and without it the query returns whichever row the
plan happened to produce first. A de-duplicating query whose order is not unique is a query that
quietly returns different rows on different days.

`DISTINCT ON` does the same job in fewer words and [[grouping-and-aggregates]] has it; the window
version is the one that generalises to the top three, and to keeping the number.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE"
```

## Where a ranking function may go

The rules are the ones from the first lesson of this module, and they bite here more often because
a rank is so often something you want to filter or sort by. Sorting by one is fine — the window runs
before `ORDER BY`:

```console runnable
$ psql -c "select player, pts from sc order by rank() over (order by pts desc), player"
 player | pts 
--------+-----
 eve    |  40
 fay    |  40
 ana    |  30
 gus    |  25
 bo     |  20
 cy     |  20
 di     |  10
(7 rows)
```

`GROUP BY` is not, and the error says why rather than naming the window at all:

```console runnable
$ psql -c "select rank() over (order by pts desc) from sc group by player"
ERROR:  column "sc.pts" must appear in the GROUP BY clause or be used in an aggregate function
LINE 1: select rank() over (order by pts desc) from sc group by play...
                                     ^
```

The window runs *after* grouping, so by the time it is evaluated there is no `pts` column left —
only the grouped columns and aggregates over them. `rank() over (order by sum(pts) desc)` is the
version that works, and ranking grouped rows that way is the common case.

Over no rows at all, a ranking function produces no rows — there is nothing to number:

```console runnable
$ psql -c "select player, rank() over (order by pts desc) from sc where pts > 100"
 player | rank 
--------+------
(0 rows)
```

Unlike a bare aggregate, which would have answered one row.

## The other engines

SQLite and MySQL 8 both implement all six, with the same tie behaviour:

```console runnable
$ sqlite3 ":memory:" "create table s (p text, v int); insert into s values ('a',40),('b',40),('c',30),('d',20),('e',20),('f',10); select p, v, row_number() over w, rank() over w, dense_rank() over w, ntile(3) over w from s window w as (order by v desc, p);"
a|40|1|1|1|1
b|40|2|2|2|1
c|30|3|3|3|2
d|20|4|4|4|2
e|20|5|5|5|3
f|10|6|6|6|3
$ mysql learner -N -B -e "drop table if exists s; create table s (p varchar(4), v int); insert into s values ('a',40),('b',40),('c',30),('d',20),('e',20),('f',10); select p, v, row_number() over w, rank() over w, dense_rank() over w, ntile(3) over w from s window w as (order by v desc, p); drop table s;"
a	40	1	1	1	1
b	40	2	2	2	1
c	30	3	3	3	2
d	20	4	4	4	2
e	20	5	5	5	3
f	10	6	6	6	3
```

Both also have the two fractions, printed with their own idea of how many digits a float needs:

```console runnable
$ sqlite3 ":memory:" "create table s (p text, v int); insert into s values ('a',40),('b',40),('c',30),('d',20); select p, round(percent_rank() over w, 3), round(cume_dist() over w, 3) from s window w as (order by v desc);"
a|0.0|0.5
b|0.0|0.5
c|0.667|0.75
d|1.0|1.0
$ mysql learner -N -B -e "drop table if exists s; create table s (p varchar(4), v int); insert into s values ('a',40),('b',40),('c',30),('d',20); select p, round(percent_rank() over w, 3), round(cume_dist() over w, 3) from s window w as (order by v desc); drop table s;"
a	0	0.5
b	0	0.5
c	0.667	0.75
d	1	1
```

Note that neither of them needed the cast PostgreSQL insisted on — `round` on a float is fine there
— and that the tied pair shares `0.5` for `cume_dist` in both, two rows of four. What neither engine
has is the run condition, so a filtered rank on those really does compute every row's number first.
[[other-engines]] keeps the comparison.

```quiz
id: rk-three-apart
question: "Six rows score 40, 40, 30, 20, 20, 10 and the window orders by score descending. What does each of row_number, rank and dense_rank give the row scoring 30?"
options:
  - text: "3, 3 and 2"
    correct: true
  - text: "3, 2 and 2"
  - text: "2, 3 and 3"
  - text: "3, 3 and 3"
explain: "row_number counts rows, so the third row is 3. rank skips the number the tie used up, so the row after two tied firsts is 3. dense_rank counts distinct values, and 30 is the second distinct score."
```

```quiz
id: rk-which-one
question: "You need one row per customer - their most recent order - and the query must return the same row every time it runs. Which function, and what else does the window need?"
options:
  - text: "row_number, with an order unique enough to break every tie"
    correct: true
  - text: "rank, because tied rows should all be kept"
  - text: "dense_rank, because it leaves no gaps"
  - text: "row_number alone - it never produces duplicates, so one row per customer is guaranteed"
explain: "Only row_number guarantees exactly one row numbered 1. But if two orders share the newest timestamp, which of them gets 1 is undefined until the window's ORDER BY makes them distinguishable, so add a tie-breaker such as the primary key."
```

```quiz
id: rk-no-order
question: "What do rank and row_number return when the window has no ORDER BY?"
options:
  - text: "rank returns 1 for every row; row_number counts the rows in whatever order they arrive"
    correct: true
  - text: "Both return 1 for every row"
  - text: "Both are rejected - a ranking function requires an ORDER BY"
  - text: "rank counts the rows; row_number returns 1 for every row"
explain: "With no order every row is a peer of every other, so there is one peer group and rank is 1 throughout. row_number still has to produce distinct numbers, and the sequence it uses is the arrival order, which your SQL did not specify."
```

```quiz
id: rk-ntile-buckets
question: "ntile(4) over seven rows produces buckets of which sizes?"
options:
  - text: "2, 2, 2, 1 - the remainder goes to the buckets at the front"
    correct: true
  - text: "1, 2, 2, 2 - the remainder goes to the buckets at the back"
  - text: "2, 2, 2, 2 with the last bucket short of a row"
  - text: "It is an error, because 7 does not divide by 4"
explain: "ntile makes the buckets as even as it can and gives the first (rows modulo n) buckets one row more. It also splits by position rather than by value, so two rows holding the same value can land in different buckets."
```

```quiz
id: rk-frame-ignored
question: "What happens if you add ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING to a window used only by rank?"
options:
  - text: "Nothing - the frame is accepted and ignored, and the plan substitutes ROWS UNBOUNDED PRECEDING"
    correct: true
  - text: "rank is computed within the three-row frame, restarting at every row"
  - text: "It is rejected, because a frame is not allowed on a non-aggregate window function"
  - text: "The frame is ignored but the plan still buffers the whole partition"
explain: "These six functions are defined by the partition and the order, not the frame. Because none of them reads a frame, the planner rewrites the window with the cheapest frame, which is why a window of ranking functions buffers almost nothing."
```

```quiz
id: rk-where-fails
question: "Why is WHERE rank() OVER (ORDER BY pts DESC) <= 3 rejected, and what replaces it?"
options:
  - text: "WHERE runs before the window, so the rank does not exist yet; compute it in a subquery and filter outside"
    correct: true
  - text: "The rank is ambiguous without a partition; add PARTITION BY and the WHERE works"
  - text: "Nothing replaces it - a rank can only be used in ORDER BY"
  - text: "It needs HAVING instead, which runs after the window"
explain: "Window functions are evaluated after WHERE and HAVING and before ORDER BY, so both of those clauses are too early. The subquery or CTE wrapping is the standard fix, and PostgreSQL pushes the condition back into the window node as a Run Condition."
```

```quiz
id: rk-run-condition
question: "What does a Run Condition line in a WindowAgg node let the executor do, and which window functions get one?"
options:
  - text: "Stop reading rows once the condition can no longer be true - available to the ranking functions, which never decrease, but not to a window aggregate"
    correct: true
  - text: "Skip the sort beneath the window node, for any window function"
  - text: "Evaluate the filter before the window, for any condition on a window column"
  - text: "Stop reading rows, for any window function including aggregates"
explain: "A rank or row_number only ever grows as the window walks the partition, so a false upper-bound condition stays false and the node can stop. A running sum can fall again, so its filter stays outside as a plain Filter. A lower bound such as rn > 4 also gets no run condition - there is nothing to stop early for."
```

```mistakes
- mistake: "Using row_number for a placing and getting no shared positions"
  fix: "row_number never repeats a number. Tied rows share a position only under rank, which then skips, or dense_rank, which does not."
- mistake: "Paging through results with a row_number whose window order is not unique"
  fix: "Which tied row gets which number is undefined, so pages can repeat a row and drop another. Add a tie-breaker, usually the primary key."
- mistake: "Treating ntile(4) as quartiles of the value"
  fix: "ntile cuts by position, so equal values can straddle a bucket boundary. Rank or compute the value's own cut points if the boundary has to mean something."
- mistake: "Rounding percent_rank or cume_dist directly"
  fix: "Both return double precision and there is no two-argument round for a float. Cast to numeric first."
- mistake: "Writing a frame clause to make rank restart or look around"
  fix: "The frame is ignored by all six ranking functions. Restarting is PARTITION BY; looking at neighbours is lag, lead or an aggregate over a frame."
- mistake: "Filtering on a rank in WHERE or HAVING"
  fix: "Both run before the window. Wrap the query and filter outside, which PostgreSQL turns into a Run Condition rather than computing every rank."
- mistake: "Using a window row_number filter where LIMIT would do"
  fix: "With no partition, ORDER BY plus LIMIT is the same answer with no window node. The window version earns its cost for a per-group top N or when the number itself is output."
- mistake: "Expecting a ranking function to return a row for an empty partition"
  fix: "It returns no rows, unlike a bare aggregate which returns one. Nothing is being numbered."
```

## Practice

```task
id: rk-three-numberings
title: "Three numberings and a tie"
goal: |
  In `/home/learner/lab/window/rk`, the setup has created `sc (id, team, player, pts)` with seven
  rows, tied at 40 and tied at 20.

  1. Write `three.txt`: `player|pts|rn|rnk|dns` ordered by pts descending then player, where the
     three numbers are `row_number`, `rank` and `dense_rank` over a window ordered by `pts desc`
     alone, so the ties are visible.
  2. Write `unique.txt`: the same five columns, with `player` added to the window's order. All three
     numbers should agree on every row.
  3. Write `teams.txt`: `team|player|rnk|dns` ordered by team, pts descending, player, with the two
     ranks restarted per team.
  4. Write `gap.txt`: one line, `rnk|through_peers|peers` for the row where `player` is `di` -
     its `rank`, the `count(*)` over the same window with no frame written, and the count of rows
     sharing its `pts`.
folder: /home/learner/lab/window/rk
setup: |
  mkdir -p /home/learner/lab/window/rk
  rm -f /home/learner/lab/window/rk/*.txt
  psql -q -c "DROP TABLE IF EXISTS sc CASCADE" \
    -c "CREATE TABLE sc (id int primary key, team text, player text, pts int)" \
    -c "INSERT INTO sc VALUES (1,'red','ana',30),(2,'red','bo',20),(3,'red','cy',20),(4,'red','di',10),(5,'blue','eve',40),(6,'blue','fay',40),(7,'blue','gus',25)" \
    -c "ANALYZE sc"
hints:
  - "A WINDOW clause lets the three functions share one definition."
  - "Adding a unique column to the window's order leaves no peers, so the three functions converge."
  - "To pick one row out of a windowed result, wrap the query and filter on the player outside."
checks:
  - name: "The three numberings over a tied order"
    run: cd /home/learner/lab/window/rk && test -s three.txt && cat three.txt
    expect: |
      eve|40|1|1|1
      fay|40|2|1|1
      ana|30|3|3|2
      gus|25|4|4|3
      bo|20|5|5|4
      cy|20|6|5|4
      di|10|7|7|5
  - name: "With a unique order they agree"
    run: cd /home/learner/lab/window/rk && test -s unique.txt && cat unique.txt
    expect: |
      eve|40|1|1|1
      fay|40|2|2|2
      ana|30|3|3|3
      gus|25|4|4|4
      bo|20|5|5|5
      cy|20|6|6|6
      di|10|7|7|7
  - name: "Restarted per team"
    run: cd /home/learner/lab/window/rk && test -s teams.txt && cat teams.txt
    expect: |
      blue|eve|1|1
      blue|fay|1|1
      blue|gus|3|2
      red|ana|1|1
      red|bo|2|2
      red|cy|2|2
      red|di|4|3
  - name: "The rank, the peer count and the gap"
    run: cd /home/learner/lab/window/rk && test -s gap.txt && cat gap.txt
    expect: "7|7|1"
solution: |
  cd ~/lab/window/rk
  psql -tA -F '|' -c "select player, pts, row_number() over w, rank() over w, dense_rank() over w from sc window w as (order by pts desc) order by pts desc, player" > three.txt
  psql -tA -F '|' -c "select player, pts, row_number() over w, rank() over w, dense_rank() over w from sc window w as (order by pts desc, player) order by pts desc, player" > unique.txt
  psql -tA -F '|' -c "select team, player, rank() over w, dense_rank() over w from sc window w as (partition by team order by pts desc) order by team, pts desc, player" > teams.txt
  psql -tA -F '|' -c "select rnk, tp, pr from (select player, rank() over w as rnk, count(*) over w as tp, count(*) over (partition by pts) as pr from sc window w as (order by pts desc)) s where player = 'di'" > gap.txt
  cat three.txt unique.txt teams.txt gap.txt
```

```task
id: rk-fractions-and-buckets
title: "Fractions and buckets"
goal: |
  Still in `/home/learner/lab/window/rk`, with the same `sc` table.

  1. Write `pct.txt`: `player|pct|cume` ordered by pts descending then player, where `pct` is
     `percent_rank` and `cume` is `cume_dist` over a window ordered by `pts desc`, each rounded to
     three decimals.
  2. Write `buckets.txt`: `player|b3|b4|b2` ordered by pts descending then player - the `ntile`
     bucket for three, four and two buckets, over a window ordered by `pts desc, player`.
  3. Write `wide.txt`: `player|b` for `ntile(10)` over the same seven rows, same order.
  4. Write `zero.txt`: one line, the `ERROR` line PostgreSQL prints for `ntile(0)`.
folder: /home/learner/lab/window/rk
setup: |
  mkdir -p /home/learner/lab/window/rk
  rm -f /home/learner/lab/window/rk/pct.txt /home/learner/lab/window/rk/buckets.txt /home/learner/lab/window/rk/wide.txt /home/learner/lab/window/rk/zero.txt
  psql -q -c "DROP TABLE IF EXISTS sc CASCADE" \
    -c "CREATE TABLE sc (id int primary key, team text, player text, pts int)" \
    -c "INSERT INTO sc VALUES (1,'red','ana',30),(2,'red','bo',20),(3,'red','cy',20),(4,'red','di',10),(5,'blue','eve',40),(6,'blue','fay',40),(7,'blue','gus',25)" \
    -c "ANALYZE sc"
hints:
  - "Both fractions are double precision, and two-argument round wants numeric."
  - "ntile cuts by position, so a tie means nothing to it."
  - "psql writes errors to stderr; redirect with 2>&1 and keep the ERROR line."
checks:
  - name: "The two fractions"
    run: cd /home/learner/lab/window/rk && test -s pct.txt && cat pct.txt
    expect: |
      eve|0.000|0.286
      fay|0.000|0.286
      ana|0.333|0.429
      gus|0.500|0.571
      bo|0.667|0.857
      cy|0.667|0.857
      di|1.000|1.000
  - name: "Three bucket counts side by side"
    run: cd /home/learner/lab/window/rk && test -s buckets.txt && cat buckets.txt
    expect: |
      eve|1|1|1
      fay|1|1|1
      ana|1|2|1
      gus|2|2|1
      bo|2|3|2
      cy|3|3|2
      di|3|4|2
  - name: "More buckets than rows"
    run: cd /home/learner/lab/window/rk && test -s wide.txt && cat wide.txt
    expect: |
      eve|1
      fay|2
      ana|3
      gus|4
      bo|5
      cy|6
      di|7
  - name: "ntile of zero"
    run: cd /home/learner/lab/window/rk && test -s zero.txt && cat zero.txt
    expect: "ERROR:  argument of ntile must be greater than zero"
solution: |
  cd ~/lab/window/rk
  psql -tA -F '|' -c "select player, round((percent_rank() over w)::numeric, 3), round((cume_dist() over w)::numeric, 3) from sc window w as (order by pts desc) order by pts desc, player" > pct.txt
  psql -tA -F '|' -c "select player, ntile(3) over w, ntile(4) over w, ntile(2) over w from sc window w as (order by pts desc, player) order by pts desc, player" > buckets.txt
  psql -tA -F '|' -c "select player, ntile(10) over (order by pts desc, player) from sc order by pts desc, player" > wide.txt
  psql -c "select player, ntile(0) over (order by pts desc) from sc" 2>&1 | grep '^ERROR' > zero.txt
  cat pct.txt buckets.txt wide.txt zero.txt
```

```task
id: rk-filter-and-stop
title: "Filtering a rank, and where it stops"
goal: |
  Work in `/home/learner/lab/window/rk-plan`. The setup has created `big (id, grp, n)` with twenty
  thousand rows, a primary key on `id` and fifty values of `grp`.

  1. Write `refused.txt`: one line, the `ERROR` line for filtering on a `row_number` directly in
     `WHERE`.
  2. Write `top3.txt`: `id|rn` for the three lowest `id` values, computed with `row_number` over an
     order on `id` in a subquery and filtered outside.
  3. Write `stopped.txt`: two lines - the `Run Condition` line from that query's plan with its
     leading whitespace removed, and then `a|b`, where `a` is the number of rows the `WindowAgg`
     node produced and `b` the number the index scan beneath it produced, both from
     `explain (analyze, timing off, summary off, costs off, buffers off)` and both without the
     decimal part.
  4. Write `grouped.txt`: one line, `rows|sorted` - the rows a `WindowAgg` produces for the first
     three rows of every `grp` and the rows its `Sort` had to read, again without the decimals.
folder: /home/learner/lab/window/rk-plan
setup: |
  mkdir -p /home/learner/lab/window/rk-plan
  rm -f /home/learner/lab/window/rk-plan/*.txt
  psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, grp int, n int)" \
    -c "INSERT INTO big SELECT g, g % 50, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
hints:
  - "A ranking function never decreases, so an upper bound on it can stop the window node early."
  - "The actual rows figures print as rows=N.00; cut the decimals with sed."
  - "The run condition stops the window, not the sort below it."
checks:
  - name: "WHERE refuses the window function"
    run: cd /home/learner/lab/window/rk-plan && test -s refused.txt && cat refused.txt
    expect: "ERROR:  window functions are not allowed in WHERE"
  - name: "The top three through a subquery"
    run: cd /home/learner/lab/window/rk-plan && test -s top3.txt && cat top3.txt
    expect: |
      1|1
      2|2
      3|3
  - name: "The condition pushed into the window, and where the scan stopped"
    run: cd /home/learner/lab/window/rk-plan && test -s stopped.txt && cat stopped.txt
    expect: |
      Run Condition: (row_number() OVER w1 < 4)
      3|4
  - name: "Per group, the window stops but the sort does not"
    run: cd /home/learner/lab/window/rk-plan && test -s grouped.txt && cat grouped.txt
    expect: "150|20000"
solution: |
  cd ~/lab/window/rk-plan
  psql -c "select id from big where row_number() over (order by id) < 4" 2>&1 | grep '^ERROR' > refused.txt
  psql -tA -F '|' -c "select id, rn from (select id, row_number() over (order by id) as rn from big) s where rn < 4 order by rn" > top3.txt
  P=$(psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select * from (select id, row_number() over (order by id) as rn from big) s where rn < 4")
  printf '%s\n' "$P" | grep 'Run Condition' | sed 's/^ *//' > stopped.txt
  A=$(printf '%s\n' "$P" | grep 'WindowAgg' | sed 's/.*actual rows=//; s/\..*//')
  B=$(printf '%s\n' "$P" | grep 'Index Only Scan' | sed 's/.*actual rows=//; s/\..*//')
  printf '%s|%s\n' "$A" "$B" >> stopped.txt
  G=$(psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select count(*) from (select id, row_number() over (partition by grp order by id) as rn from big) s where rn <= 3")
  C=$(printf '%s\n' "$G" | grep 'WindowAgg' | sed 's/.*actual rows=//; s/\..*//')
  D=$(printf '%s\n' "$G" | grep -E '^ *-> *Sort ' | sed 's/.*actual rows=//; s/\..*//')
  printf '%s|%s\n' "$C" "$D" > grouped.txt
  cat refused.txt top3.txt stopped.txt grouped.txt
```
