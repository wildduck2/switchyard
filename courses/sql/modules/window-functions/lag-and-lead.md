---
id: lag-and-lead
title: "lag and lead"
summary: "Reading a neighbouring row instead of summarising a group: the row before and the row after, the nulls at the ends of the partition and the default that replaces them, why that default does not fill a null value, offsets beyond one, the partition as a wall, what a frame and FILTER do here, the two nesting errors and the two-level fix, and the gap and run idioms the pair exists for."
minutes: 30
objectives:
  - Read the previous and next row's value with lag and lead
  - Compute a difference and a percent change against the row before
  - Supply a default for the ends of the partition, and say why it never fills a null
  - Reach further with an offset, and read the errors a bad offset gives
  - Explain why a frame clause and FILTER do nothing for lag and lead
  - Fix the nesting error by computing the neighbour in an inner query
  - Find gaps and number runs of equal values
sources:
  - title: "PostgreSQL window functions"
    url: https://www.postgresql.org/docs/18/functions-window.html
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
resources:
  - title: "PostgreSQL window function processing"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-WINDOW
    kind: reference
  - title: "PostgreSQL conditional expressions"
    url: https://www.postgresql.org/docs/18/functions-conditional.html
    kind: reference
---

`lag` and `lead` do not summarise anything. They reach into another row of the same partition and
hand back one of its values — the row before, or the row after, in the window's order. Almost every
*compared with last time* question in SQL is one of these two.

The fixture is a small series of daily readings with three features that matter: two equal values in
a row, a missing day, and one row whose reading is null.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS rd CASCADE" \
    -c "CREATE TABLE rd (id int primary key, city text, day int, t int)" \
    -c "INSERT INTO rd VALUES (1,'oslo',1,10),(2,'oslo',2,14),(3,'oslo',3,14),(4,'oslo',5,9),(5,'oslo',6,NULL),(6,'oslo',7,12),(7,'riga',1,20),(8,'riga',2,18)" \
    -c "ANALYZE rd"
$ psql -c "select * from rd order by id"
 id | city | day | t  
----+------+-----+----
  1 | oslo |   1 | 10
  2 | oslo |   2 | 14
  3 | oslo |   3 | 14
  4 | oslo |   5 |  9
  5 | oslo |   6 |   
  6 | oslo |   7 | 12
  7 | riga |   1 | 20
  8 | riga |   2 | 18
(8 rows)
```

## The row before and the row after

```console runnable
$ psql -c "select day, t, lag(t) over w as prev, lead(t) over w as next from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  | prev | next 
-----+----+------+------
   1 | 10 |      |   14
   2 | 14 |   10 |   14
   3 | 14 |   14 |    9
   5 |  9 |   14 |     
   6 |    |    9 |   12
   7 | 12 |      |     
(6 rows)
```

Each `prev` is the `t` one row up the page, each `next` is the `t` one row down. Three cells are
blank, for two different reasons:

- Day 1 has no `prev` and day 7 has no `next`, because there is no such row. That is the end of the
  partition.
- Day 7's `prev` is blank and day 5's `next` is blank because the neighbouring row *exists* and its
  `t` is null. Day 6 is that row.

Keeping those two cases apart is most of what there is to know about `lag`.

## The difference from last time

Subtracting the neighbour is the point of the exercise:

```console runnable
$ psql -c "select day, t, t - lag(t) over w as change from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  | change 
-----+----+--------
   1 | 10 |       
   2 | 14 |      4
   3 | 14 |      0
   5 |  9 |     -5
   6 |    |       
   7 | 12 |       
(6 rows)
```

`4` is `14 - 10`, `0` is the flat pair, `-5` is `9 - 14`. The three blanks are arithmetic on a null,
which is null — day 1 has no previous row, day 6 has no reading, and day 7's previous reading is
missing. A `change` column computed this way answers *null* for every row where the answer is not
known, which is the honest answer, and [[filtering-in-depth]] is why.

The same shape as a percentage needs the numerator to be numeric so the division is not integer
division:

```console runnable
$ psql -c "select day, t, round(100.0 * (t - lag(t) over w) / lag(t) over w, 1) as pct from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  |  pct  
-----+----+-------
   1 | 10 |      
   2 | 14 |  40.0
   3 | 14 |   0.0
   5 |  9 | -35.7
   6 |    |       
   7 | 12 |       
(6 rows)
```

Reading 14 after 10 is `40.0` per cent up; 9 after 14 is `35.7` per cent down. Note that `lag(t)` is
written twice and the window is named once — two identical windows are one window node, as the
`the-over-clause` lesson measured, so this costs no more than the difference did.

## A default for the ends

The third argument of `lag` is what to return when the row it wants does not exist:

```console runnable
$ psql -c "select day, t, lag(t, 1, 0) over w as prev, lead(t, 1, 0) over w as next from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  | prev | next 
-----+----+------+------
   1 | 10 |    0 |   14
   2 | 14 |   10 |   14
   3 | 14 |   14 |    9
   5 |  9 |   14 |     
   6 |    |    9 |   12
   7 | 12 |      |    0
(6 rows)
```

Day 1's `prev` is `0` and day 7's `next` is `0`: the two ends are filled. But day 7's `prev` is
still blank, and day 5's `next` is still blank. **The default replaces a missing row, not a missing
value.** Day 6 exists; its reading is null; `lag` found the row and returned what was in it.

Side by side, that is the difference between the third argument and `coalesce`:

```console runnable
$ psql -c "select day, t, lag(t, 1, 0) over w as prev, coalesce(lag(t) over w, 0) as coalesced from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  | prev | coalesced 
-----+----+------+-----------
   1 | 10 |    0 |         0
   2 | 14 |   10 |        10
   3 | 14 |   14 |        14
   5 |  9 |   14 |        14
   6 |    |    9 |         9
   7 | 12 |      |         0
(6 rows)
```

They agree on the first row and disagree on the last. `coalesce` turns every null into `0`, however
it arose; the third argument turns only the edge of the partition into `0`. Pick whichever one
matches the question, and know which you picked: if `0` is a real reading, filling the ends with it
makes the first day look like a jump of ten degrees.

## Reaching further

The second argument is how many rows to step:

```console runnable
$ psql -c "select day, t, lag(t, 2) over w as back2, lead(t, 2) over w as fwd2 from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  | back2 | fwd2 
-----+----+-------+------
   1 | 10 |       |   14
   2 | 14 |       |    9
   3 | 14 |    10 |     
   5 |  9 |    14 |   12
   6 |    |    14 |     
   7 | 12 |     9 |     
(6 rows)
```

Two rows, not two days: day 5's `back2` is day 2's `14`, skipping over day 3, and the missing day 4
is not a row so it is not counted. Rows, always — if you mean two *days* back on a series with
gaps, you want a `RANGE` frame with an interval, from the frames lesson, or a join against a
generated series of days.

Now both of the first two rows have no `back2`, and a default fills both:

```console runnable
$ psql -c "select day, t, lag(t, 2, 0) over w as back2, lead(t, 2, 0) over w as fwd2 from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  | back2 | fwd2 
-----+----+-------+------
   1 | 10 |     0 |   14
   2 | 14 |     0 |    9
   3 | 14 |    10 |     
   5 |  9 |    14 |   12
   6 |    |    14 |    0
   7 | 12 |     9 |    0
(6 rows)
```

Day 3's `fwd2` stays blank even with the default, for the familiar reason: two rows on is day 6, and
day 6 has no reading.

An offset of zero is the current row, which is a long way to write `t`:

```console runnable
$ psql -c "select day, t, lag(t, 0) over w as same from rd where city = 'oslo' window w as (order by day) order by day limit 3"
 day | t  | same 
-----+----+------
   1 | 10 |   10
   2 | 14 |   14
   3 | 14 |   14
(3 rows)
```

A negative offset turns each function into the other:

```console runnable
$ psql -c "select day, t, lag(t, -1) over w as back_minus_one, lead(t) over w as next from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  | back_minus_one | next 
-----+----+----------------+------
   1 | 10 |             14 |   14
   2 | 14 |             14 |   14
   3 | 14 |              9 |    9
   5 |  9 |                |     
   6 |    |             12 |   12
   7 | 12 |                |     
(6 rows)
```

The two columns are identical. It works, and nobody reading `lag(t, -1)` will believe it means the
next row, so write `lead`.

A null offset gives null, with no error:

```console runnable
$ psql -c "select day, t, lag(t, null) over w as prev from rd where city = 'oslo' window w as (order by day) order by day limit 3"
 day | t  | prev 
-----+----+------
   1 | 10 |     
   2 | 14 |     
   3 | 14 |     
(3 rows)
```

The offset is an integer, and a fractional one is not quietly rounded:

```console runnable
$ psql -c "select day, lag(t, 1.5) over (order by day) from rd where city = 'oslo'"
ERROR:  function lag(integer, numeric) does not exist
LINE 1: select day, lag(t, 1.5) over (order by day) from rd where ci...
                    ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

The default has to fit the column's type, and a literal that cannot be converted fails at the
conversion:

```console runnable
$ psql -c "select day, lag(t, 1, 'none') over (order by day) from rd where city = 'oslo'"
ERROR:  invalid input syntax for type integer: "none"
LINE 1: select day, lag(t, 1, 'none') over (order by day) from rd wh...
                              ^
```

While one that converts the *other* way widens the whole column:

```console runnable
$ psql -c "select day, t, lag(t, 1, 0.5) over w as prev, pg_typeof(lag(t, 1, 0.5) over w) as typ from rd where city = 'oslo' window w as (order by day) order by day limit 3"
 day | t  | prev |   typ   
-----+----+------+---------
   1 | 10 |  0.5 | numeric
   2 | 14 |   10 | numeric
   3 | 14 |   14 | numeric
(3 rows)
```

`t` is an `integer`, the default is a `numeric`, and the result is `numeric` for every row — the
usual type resolution, applied to the pair. That is a real surprise when a downstream cast or an
index was expecting an integer.

## The partition is a wall

Neither function sees past the edge of its own partition:

```console runnable
$ psql -c "select city, day, t, lag(t) over w as prev, lead(t) over w as next from rd window w as (partition by city order by day) order by city, day"
 city | day | t  | prev | next 
------+-----+----+------+------
 oslo |   1 | 10 |      |   14
 oslo |   2 | 14 |   10 |   14
 oslo |   3 | 14 |   14 |    9
 oslo |   5 |  9 |   14 |     
 oslo |   6 |    |    9 |   12
 oslo |   7 | 12 |      |     
 riga |   1 | 20 |      |   18
 riga |   2 | 18 |   20 |     
(8 rows)
```

Oslo's last row has no `next` even though riga's rows follow it in the result, and riga's first row
has no `prev`. This is what makes the pair usable on real data: one window, every series compared
only with itself.

Without a partition, the series run into each other. That is the bug you get from forgetting
`PARTITION BY`, and it is quiet — the numbers look plausible.

## Ties, again

`lag` means *the row before this one in the window's order*. When the order does not distinguish two
rows, which of them is before the other is not something the query asked:

```console runnable
$ psql -c "select id, day, t, lag(t) over (order by t) as prev_by_t, lag(t) over (order by t, id) as prev_by_t_id from rd where city = 'oslo' order by t, id"
 id | day | t  | prev_by_t | prev_by_t_id 
----+-----+----+-----------+--------------
  4 |   5 |  9 |           |             
  1 |   1 | 10 |         9 |            9
  6 |   7 | 12 |        10 |           10
  2 |   2 | 14 |        12 |           12
  3 |   3 | 14 |        14 |           14
  5 |   6 |    |        14 |           14
(6 rows)
```

The two columns agree here, and only the second one is *guaranteed* to. Rows 2 and 3 both hold 14,
so with `order by t` alone the engine was free to put either first; the one it put second sees `14`
as its `prev` and the one it put first sees `12`. Add `id` and the question has an answer. The null
row sorts last, by the usual `NULLS LAST` default for an ascending order, and its `prev` is the last
non-null — `lag` has no opinion about nulls in the ordering column either way.

## Nothing to order by

With no `ORDER BY` in the window, *the row before* means the row that happened to arrive before:

```console runnable
$ psql -c "select id, city, lag(city) over () as prev_city from rd order by id"
 id | city | prev_city 
----+------+-----------
  1 | oslo | 
  2 | oslo | oslo
  3 | oslo | oslo
  4 | oslo | oslo
  5 | oslo | oslo
  6 | oslo | oslo
  7 | riga | oslo
  8 | riga | riga
(8 rows)
```

It runs, and it means nothing beyond this execution. A `lag` without an `ORDER BY` is almost always
a missing `ORDER BY` rather than a deliberate one.

## The frame does nothing, and neither does FILTER

Like the ranking functions, `lag` and `lead` are defined by the order and the offset. A frame clause
is accepted and ignored:

```console runnable
$ psql -c "select day, t, lag(t) over (order by day rows between 1 preceding and 1 following) as prev, lead(t) over (order by day rows between current row and current row) as next from rd where city = 'oslo' order by day"
 day | t  | prev | next 
-----+----+------+------
   1 | 10 |      |   14
   2 | 14 |   10 |   14
   3 | 14 |   14 |    9
   5 |  9 |   14 |     
   6 |    |    9 |   12
   7 | 12 |      |     
(6 rows)
```

The second window's frame is a single row — this one — and `lead` still returned the next row's
value. The `first-last-and-nth` lesson covers the three functions in this family that *do* read the
frame, and the mistake the default frame causes there.

`FILTER` belongs to aggregates, and these are not aggregates:

```console runnable
$ psql -c "select day, lag(t) filter (where t > 10) over (order by day) from rd where city = 'oslo'"
ERROR:  FILTER is not implemented for non-aggregate window functions
LINE 1: select day, lag(t) filter (where t > 10) over (order by day)...
                    ^
```

The standard's way to skip nulls when looking back, `IGNORE NULLS`, is not implemented either:

```console runnable
$ psql -c "select day, lag(t) ignore nulls over (order by day) from rd where city = 'oslo'"
ERROR:  syntax error at or near "nulls"
LINE 1: select day, lag(t) ignore nulls over (order by day) from rd ...
                                  ^
```

When *the last reading that was not null* is what you need, the way to get it in PostgreSQL is a
window aggregate over a frame — `max(t) over (order by day rows between unbounded preceding and
current row)` if the series only rises, or a two-step query that first marks the non-null rows.
There is no single function for it.

And the column argument is required:

```console runnable
$ psql -c "select day, lag() over (order by day) from rd"
ERROR:  function lag() does not exist
LINE 1: select day, lag() over (order by day) from rd
                    ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

## What a window may not contain

A window function cannot be an argument to another window function:

```console runnable
$ psql -c "select day, sum(lag(t) over (order by day)) over (order by day) from rd where city = 'oslo'"
ERROR:  window function calls cannot be nested
LINE 1: select day, sum(lag(t) over (order by day)) over (order by d...
                        ^
```

Nor to a plain aggregate:

```console runnable
$ psql -c "select city, sum(lag(t) over (order by day)) from rd group by city"
ERROR:  aggregate function calls cannot contain window function calls
LINE 1: select city, sum(lag(t) over (order by day)) from rd group b...
                         ^
```

Both are the same rule from a different angle: windows are evaluated in one pass over one level of
the query, so anything built *on* a window result belongs to the level above. The fix is always the
same — compute the `lag` in a subquery or a CTE, then aggregate its column in the outer query. The
next section is that fix in use.

## Gaps and runs

The first thing the pair is good for is finding where a series skips:

```console runnable
$ psql -c "select day, lead(day) over w as next_day, lead(day) over w - day as step from rd where city = 'oslo' window w as (order by day) order by day"
 day | next_day | step 
-----+----------+------
   1 |        2 |    1
   2 |        3 |    1
   3 |        5 |    2
   5 |        6 |    1
   6 |        7 |    1
   7 |          |     
(6 rows)
```

A `step` of more than 1 is a hole in the series — one row, day 3, says day 4 is missing. Filtering
`step > 1` in an outer query is a gap report, and it needs no calendar table.

The second is finding where a value changes:

```console runnable
$ psql -c "select day, t, lag(t) over w as prev, (t is distinct from lag(t) over w) as changed from rd where city = 'oslo' window w as (order by day) order by day"
 day | t  | prev | changed 
-----+----+------+---------
   1 | 10 |      | t
   2 | 14 |   10 | t
   3 | 14 |   14 | f
   5 |  9 |   14 | t
   6 |    |    9 | t
   7 | 12 |      | t
(6 rows)
```

`IS DISTINCT FROM` rather than `<>` is the whole trick: `<>` would answer null wherever either side
is null, so the first row and the rows around day 6 would be neither changed nor unchanged. `IS
DISTINCT FROM` treats null as a value that differs from everything except another null, so day 1 is
a change (from nothing) and day 6 is a change (to nothing).

A running sum over that flag numbers the runs, and this is where the nesting rule bites: the `lag`
goes one level down, the `sum` over the flag one level up, the `min` and `count` per run one level
above that.

```console runnable
$ psql -c "select day, t, grp, min(day) over (partition by grp) as run_start, count(*) over (partition by grp) as run_len from (select day, t, sum(case when changed then 1 else 0 end) over (order by day) as grp from (select day, t, (t is distinct from lag(t) over (order by day)) as changed from rd where city = 'oslo') a) s order by day"
 day | t  | grp | run_start | run_len 
-----+----+-----+-----------+---------
   1 | 10 |   1 |         1 |       1
   2 | 14 |   2 |         2 |       2
   3 | 14 |   2 |         2 |       2
   5 |  9 |   3 |         5 |       1
   6 |    |   4 |         6 |       1
   7 | 12 |   5 |         7 |       1
(6 rows)
```

`grp` counts how many changes have happened so far, so every row of an unbroken run carries the same
number — the two 14s are both in group 2, and `run_len` is 2 for both. That pattern has a name,
*gaps and islands*, and it is the standard answer to questions about consecutive anything: days a
service stayed up, weeks a figure held, rows that belong to one session.

## The plan, and what it keeps

A window with `lag` keeps its real frame in the plan, unlike the ranking functions:

```console runnable
$ psql -tAq -c "explain (costs off) select day, lag(t) over (order by day) from rd"
WindowAgg
  Window: w1 AS (ORDER BY day)
  ->  Sort
        Sort Key: day
        ->  Seq Scan on rd
```

What it costs is the reach. Twenty thousand rows, stepping one row back:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, grp int, n int)" \
    -c "INSERT INTO big SELECT g, g % 50, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(d) from (select n - lag(n) over (order by id) as d from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

And stepping a thousand rows back:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(d) from (select n - lag(n, 1000) over (order by id) as d from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id)
        Storage: Memory  Maximum Storage: 48kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

`17kB` against `48kB`: the node holds the rows between the current one and the one it has to reach,
and a wider reach holds more. `lead` is the same story — it reads ahead by the offset and keeps what
it has read — and neither is anywhere near the `882kB` an `OVER ()` needed, because neither has to
hold the whole partition.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE"
```

## The other engines

Both have the pair, with the offset and the default:

```console runnable
$ sqlite3 ":memory:" "create table r (d int, v int); insert into r values (1,10),(2,14),(3,14),(5,9),(7,12); select d, v, lag(v) over w, lead(v) over w, lag(v,2,0) over w from r window w as (order by d);"
1|10||14|0
2|14|10|14|0
3|14|14|9|10
5|9|14|12|14
7|12|9||14
$ mysql learner -N -B -e "drop table if exists r; create table r (d int, v int); insert into r values (1,10),(2,14),(3,14),(5,9),(7,12); select d, v, lag(v) over w, lead(v) over w, lag(v,2,0) over w from r window w as (order by d); drop table r;"
1	10	NULL	14	0
2	14	10	14	0
3	14	14	9	10
5	9	14	12	14
7	12	9	NULL	14
```

Same answers; the only difference is how each prints a null — SQLite as nothing at all, MySQL as the
word. Neither has `IGNORE NULLS` either:

```console runnable
$ mysql learner -N -B -e "drop table if exists r; create table r (d int, v int); insert into r values (1,10),(2,null),(3,14); select d, lag(v) ignore nulls over (order by d) from r; drop table r;"
ERROR 1235 (42000) at line 1: This version of MySQL doesn't yet support 'IGNORE NULLS'
$ sqlite3 ":memory:" "create table r (d int, v int); insert into r values (1,10),(2,null),(3,14); select d, lag(v) ignore nulls over (order by d) from r;"
Error: in prepare, near "nulls": syntax error
  select d, lag(v) ignore nulls over (order by d) from r;
                          ^--- error here
```

Which makes the two-step workaround portable, at least. [[other-engines]] has the rest of the
comparison.

```quiz
id: ll-two-blanks
question: "A series has a row for day 6 whose reading is null, and day 7 is the last row. Under lag(t) over (order by day), which cells are null and why?"
options:
  - text: "Day 1's, because there is no earlier row, and day 7's, because day 6 exists but holds null"
    correct: true
  - text: "Only day 1's - lag skips null values and reaches day 5 instead"
  - text: "Only day 7's - the first row returns the row's own value"
  - text: "Day 6's and day 7's, because lag returns null for any row adjacent to a null"
explain: "lag finds the previous row by position and returns whatever is in it. A missing row and a null value both come back as null, which is why the third argument - which only replaces a missing row - does not help with the second case."
```

```quiz
id: ll-default-vs-coalesce
question: "What is the difference between lag(t, 1, 0) and coalesce(lag(t), 0)?"
options:
  - text: "The third argument fills only the ends of the partition; coalesce fills every null, however it arose"
    correct: true
  - text: "They are the same thing written two ways"
  - text: "The third argument fills every null; coalesce fills only the ends"
  - text: "The third argument is faster but only works for integers"
explain: "lag's default applies when the row it wants does not exist. coalesce applies to the value it returned, so it also replaces a null that was genuinely stored in the neighbouring row. Which one is right depends on whether a stored null means the same thing as the edge of the series."
```

```quiz
id: ll-offset-is-rows
question: "On a series missing day 4, what does lag(t, 2) return for the row of day 5?"
options:
  - text: "The reading two rows earlier, which is day 2 - the offset counts rows, not days"
    correct: true
  - text: "The reading of day 3, since day 4 does not exist and is skipped"
  - text: "Null, because day 3 is only one row back and day 4 is missing"
  - text: "The reading of day 3, because the offset counts days"
explain: "Offsets are positions in the window's order. A missing day is a missing row, and lag cannot know it should have existed. For an offset in days, use a RANGE frame with an interval or join against a generated series."
```

```quiz
id: ll-partition-wall
question: "Two cities' readings are in one table and the window is PARTITION BY city ORDER BY day. What does lead return for the last row of the first city?"
options:
  - text: "Null - a frame and an offset are both measured inside the partition and never cross it"
    correct: true
  - text: "The first reading of the second city, because the rows are adjacent in the result"
  - text: "The last reading of the second city"
  - text: "An error, since the partition has no following row"
explain: "The partition is the hard boundary for every window function. Leaving PARTITION BY out is the quiet version of this bug: lag then compares one series' first row with another series' last, and the number looks plausible."
```

```quiz
id: ll-is-distinct
question: "Why does a change detector use t IS DISTINCT FROM lag(t) rather than t <> lag(t)?"
options:
  - text: "Because <> answers null when either side is null, so rows at the start and around a null value would be neither changed nor unchanged"
    correct: true
  - text: "Because <> cannot be used on the result of a window function"
  - text: "Because IS DISTINCT FROM also compares the row before the previous one"
  - text: "There is no difference; IS DISTINCT FROM is just clearer"
explain: "IS DISTINCT FROM is the null-aware comparison: null differs from every value and equals another null. That makes the first row of a partition a change from nothing and makes a value becoming null a change, which is what a run-numbering query needs."
```

```quiz
id: ll-nesting
question: "Why is sum(lag(t) over (order by day)) over (order by day) rejected, and what works instead?"
options:
  - text: "Window calls cannot be nested - compute the lag in a subquery, then run the sum over its column outside"
    correct: true
  - text: "Only aggregates may be nested in a window; swap the two functions round"
  - text: "It needs a named window, since two windows in one expression must be shared"
  - text: "Nothing works - a running total over a difference cannot be expressed in SQL"
explain: "Windows are evaluated in one pass over one query level, so anything computed from a window result belongs to the level above. The same rule is why an aggregate cannot contain a window call either, and the fix for both is a subquery or a CTE."
```

```quiz
id: ll-cost
question: "An analysed plan shows Maximum Storage of 17kB for lag(n) and 48kB for lag(n, 1000) over the same twenty thousand rows. What does that measure?"
options:
  - text: "The rows the window node has to keep between the current row and the one it reaches for"
    correct: true
  - text: "The size of the sort beneath the window node"
  - text: "The number of rows the window produced"
  - text: "The memory the default frame needed, which an offset does not change"
explain: "lag and lead hold the span they reach across in the window node's tuplestore, so a wider offset holds more. Both figures are far below the 882kB a window over the whole partition needs, because neither has to buffer the partition."
```

```mistakes
- mistake: "Expecting lag's third argument to replace a null reading"
  fix: "It replaces a missing row only. Use coalesce on the result for a stored null, and be deliberate about whether the two cases should give the same answer."
- mistake: "Reading an offset as a step in the ordering column's units"
  fix: "lag(t, 2) is two rows back, whatever the days or timestamps say. For a step in days, use a RANGE frame with an interval."
- mistake: "Forgetting PARTITION BY on a table holding several series"
  fix: "The first row of each series then compares itself with the last row of the one before. Nothing errors and the numbers look reasonable."
- mistake: "Writing lag without an ORDER BY in the window"
  fix: "The previous row is then whichever row happened to arrive first, which can change between runs. Order the window, and break ties so the order is unique."
- mistake: "Detecting change with t <> lag(t)"
  fix: "That is null at the first row and wherever a null is involved, so those rows fall out of both sides of the filter. Use IS DISTINCT FROM."
- mistake: "Putting a lag inside an aggregate or another window function"
  fix: "Both are rejected. Compute the neighbour one level down in a subquery or CTE, and aggregate its column in the outer query."
- mistake: "Adding a frame clause to make lag look at a range of rows"
  fix: "lag and lead ignore the frame entirely. To summarise neighbours, put an aggregate over a frame instead."
- mistake: "Using a numeric default on an integer column without noticing the type change"
  fix: "The result takes the wider of the two types, so lag(t, 1, 0.5) makes the whole column numeric. Keep the default the same type as the column."
```

## Practice

```task
id: ll-before-and-after
title: "The row before, the row after, and the two kinds of blank"
goal: |
  In `/home/learner/lab/window/ll`, the setup has created `rd (id, city, day, t)` - six oslo
  readings with a missing day 4 and a null reading on day 6, plus two riga rows.

  Every file in this task covers oslo only, ordered by day. Write each with `psql -tA -F '|'`, so a
  null prints as an empty field.

  1. Write `both.txt`: `day|t|prev|next`, the previous and next reading.
  2. Write `change.txt`: `day|t|change`, where `change` is this reading minus the previous one.
  3. Write `pct.txt`: `day|t|pct`, the change as a percentage of the previous reading, rounded to
     one decimal.
  4. Write `ends.txt`: `day|t|prev|coalesced`, where `prev` uses lag's third argument to put a zero
     at the edge of the partition and `coalesced` wraps the plain lag in a coalesce to zero. The two
     columns must differ on the last row.
folder: /home/learner/lab/window/ll
setup: |
  mkdir -p /home/learner/lab/window/ll
  rm -f /home/learner/lab/window/ll/*.txt
  psql -q -c "DROP TABLE IF EXISTS rd CASCADE" \
    -c "CREATE TABLE rd (id int primary key, city text, day int, t int)" \
    -c "INSERT INTO rd VALUES (1,'oslo',1,10),(2,'oslo',2,14),(3,'oslo',3,14),(4,'oslo',5,9),(5,'oslo',6,NULL),(6,'oslo',7,12),(7,'riga',1,20),(8,'riga',2,18)" \
    -c "ANALYZE rd"
hints:
  - "A named window lets lag appear twice without defining the window twice."
  - "Integer division truncates, so start the percentage with 100.0."
  - "lag's third argument covers a missing row; coalesce covers a null value."
checks:
  - name: "The two neighbours"
    run: cd /home/learner/lab/window/ll && test -s both.txt && cat both.txt
    expect: |
      1|10||14
      2|14|10|14
      3|14|14|9
      5|9|14|
      6||9|12
      7|12||
  - name: "The difference from the row before"
    run: cd /home/learner/lab/window/ll && test -s change.txt && cat change.txt
    expect: |
      1|10|
      2|14|4
      3|14|0
      5|9|-5
      6||
      7|12|
  - name: "The change as a percentage"
    run: cd /home/learner/lab/window/ll && test -s pct.txt && cat pct.txt
    expect: |
      1|10|
      2|14|40.0
      3|14|0.0
      5|9|-35.7
      6||
      7|12|
  - name: "The default and the coalesce disagree at the end"
    run: cd /home/learner/lab/window/ll && test -s ends.txt && cat ends.txt
    expect: |
      1|10|0|0
      2|14|10|10
      3|14|14|14
      5|9|14|14
      6||9|9
      7|12||0
solution: |
  cd ~/lab/window/ll
  psql -tA -F '|' -c "select day, t, lag(t) over w, lead(t) over w from rd where city = 'oslo' window w as (order by day) order by day" > both.txt
  psql -tA -F '|' -c "select day, t, t - lag(t) over w from rd where city = 'oslo' window w as (order by day) order by day" > change.txt
  psql -tA -F '|' -c "select day, t, round(100.0 * (t - lag(t) over w) / lag(t) over w, 1) from rd where city = 'oslo' window w as (order by day) order by day" > pct.txt
  psql -tA -F '|' -c "select day, t, lag(t, 1, 0) over w, coalesce(lag(t) over w, 0) from rd where city = 'oslo' window w as (order by day) order by day" > ends.txt
  cat both.txt change.txt pct.txt ends.txt
```

```task
id: ll-reach-and-wall
title: "Reaching further, and the edge of the partition"
goal: |
  Still in `/home/learner/lab/window/ll`, with the same `rd` table and `psql -tA -F '|'`.

  1. Write `back2.txt`: `day|t|back2|fwd2` for oslo ordered by day, two rows back and two rows
     forward, each with a default of zero for a row that does not exist.
  2. Write `mirror.txt`: `day|minus_one|next` for oslo ordered by day, where `minus_one` is lag with
     an offset of minus one and `next` is a plain lead. The two columns must be identical.
  3. Write `cities.txt`: `city|day|prev|next` for every row in the table, with the window restarted
     per city and ordered by day, the whole result ordered by city then day.
  4. Write `badoffset.txt`: one line, the `ERROR` line PostgreSQL prints for a lag whose offset is
     written as `1.5`.
folder: /home/learner/lab/window/ll
setup: |
  mkdir -p /home/learner/lab/window/ll
  rm -f /home/learner/lab/window/ll/back2.txt /home/learner/lab/window/ll/mirror.txt /home/learner/lab/window/ll/cities.txt /home/learner/lab/window/ll/badoffset.txt
  psql -q -c "DROP TABLE IF EXISTS rd CASCADE" \
    -c "CREATE TABLE rd (id int primary key, city text, day int, t int)" \
    -c "INSERT INTO rd VALUES (1,'oslo',1,10),(2,'oslo',2,14),(3,'oslo',3,14),(4,'oslo',5,9),(5,'oslo',6,NULL),(6,'oslo',7,12),(7,'riga',1,20),(8,'riga',2,18)" \
    -c "ANALYZE rd"
hints:
  - "A default fills a row that is not there, so both of the first two rows get it with an offset of two."
  - "A negative offset turns each function into the other one."
  - "The offset is an integer; psql prints the function it looked for and could not find."
checks:
  - name: "Two rows either way, with a default"
    run: cd /home/learner/lab/window/ll && test -s back2.txt && cat back2.txt
    expect: |
      1|10|0|14
      2|14|0|9
      3|14|10|
      5|9|14|12
      6||14|0
      7|12|9|0
  - name: "A negative lag is a lead"
    run: cd /home/learner/lab/window/ll && test -s mirror.txt && test "$(cut -d'|' -f2 mirror.txt)" = "$(cut -d'|' -f3 mirror.txt)" && cat mirror.txt
    expect: |
      1|14|14
      2|14|14
      3|9|9
      5||
      6|12|12
      7||
  - name: "Each city compared only with itself"
    run: cd /home/learner/lab/window/ll && test -s cities.txt && cat cities.txt
    expect: |
      oslo|1||14
      oslo|2|10|14
      oslo|3|14|9
      oslo|5|14|
      oslo|6|9|12
      oslo|7||
      riga|1||18
      riga|2|20|
  - name: "A fractional offset is refused"
    run: cd /home/learner/lab/window/ll && test -s badoffset.txt && cat badoffset.txt
    expect: "ERROR:  function lag(integer, numeric) does not exist"
solution: |
  cd ~/lab/window/ll
  psql -tA -F '|' -c "select day, t, lag(t, 2, 0) over w, lead(t, 2, 0) over w from rd where city = 'oslo' window w as (order by day) order by day" > back2.txt
  psql -tA -F '|' -c "select day, lag(t, -1) over w, lead(t) over w from rd where city = 'oslo' window w as (order by day) order by day" > mirror.txt
  psql -tA -F '|' -c "select city, day, lag(t) over w, lead(t) over w from rd window w as (partition by city order by day) order by city, day" > cities.txt
  psql -c "select day, lag(t, 1.5) over (order by day) from rd where city = 'oslo'" 2>&1 | grep '^ERROR' > badoffset.txt
  cat back2.txt mirror.txt cities.txt badoffset.txt
```

```task
id: ll-gaps-and-runs
title: "Gaps, changes and runs"
goal: |
  Still in `/home/learner/lab/window/ll`, oslo only, ordered by day, with `psql -tA -F '|'`.

  1. Write `steps.txt`: `day|next_day|step`, where `step` is the next day minus this one.
  2. Write `holes.txt`: `day|step` for the rows whose step is more than one - the days with a gap
     after them. Compute the step in a subquery and filter outside it.
  3. Write `changed.txt`: `day|t|changed`, where `changed` is true when this reading differs from
     the previous one, counting a null as a difference. PostgreSQL prints a boolean as `t` or `f`.
  4. Write `runs.txt`: `day|t|grp|run_start|run_len`, where `grp` numbers the runs of equal
     readings, `run_start` is the first day of the run and `run_len` how many rows it has. The two
     days reading 14 must share a group with a length of two.
  5. Write `nested.txt`: one line, the `ERROR` line for putting a lag inside a window sum.
folder: /home/learner/lab/window/ll
setup: |
  mkdir -p /home/learner/lab/window/ll
  rm -f /home/learner/lab/window/ll/steps.txt /home/learner/lab/window/ll/holes.txt /home/learner/lab/window/ll/changed.txt /home/learner/lab/window/ll/runs.txt /home/learner/lab/window/ll/nested.txt
  psql -q -c "DROP TABLE IF EXISTS rd CASCADE" \
    -c "CREATE TABLE rd (id int primary key, city text, day int, t int)" \
    -c "INSERT INTO rd VALUES (1,'oslo',1,10),(2,'oslo',2,14),(3,'oslo',3,14),(4,'oslo',5,9),(5,'oslo',6,NULL),(6,'oslo',7,12),(7,'riga',1,20),(8,'riga',2,18)" \
    -c "ANALYZE rd"
hints:
  - "IS DISTINCT FROM is the comparison that treats null as a value."
  - "The run number is a running sum of the change flag, which has to sit one level above the lag."
  - "Three levels in all - the lag, then the running sum, then the per-run aggregates."
checks:
  - name: "The step to the next day"
    run: cd /home/learner/lab/window/ll && test -s steps.txt && cat steps.txt
    expect: |
      1|2|1
      2|3|1
      3|5|2
      5|6|1
      6|7|1
      7||
  - name: "Only the days with a gap after them"
    run: cd /home/learner/lab/window/ll && test -s holes.txt && cat holes.txt
    expect: "3|2"
  - name: "Where the reading changed"
    run: cd /home/learner/lab/window/ll && test -s changed.txt && cat changed.txt
    expect: |
      1|10|t
      2|14|t
      3|14|f
      5|9|t
      6||t
      7|12|t
  - name: "The runs, numbered and measured"
    run: cd /home/learner/lab/window/ll && test -s runs.txt && cat runs.txt
    expect: |
      1|10|1|1|1
      2|14|2|2|2
      3|14|2|2|2
      5|9|3|5|1
      6||4|6|1
      7|12|5|7|1
  - name: "A window inside a window is refused"
    run: cd /home/learner/lab/window/ll && test -s nested.txt && cat nested.txt
    expect: "ERROR:  window function calls cannot be nested"
solution: |
  cd ~/lab/window/ll
  psql -tA -F '|' -c "select day, lead(day) over w, lead(day) over w - day from rd where city = 'oslo' window w as (order by day) order by day" > steps.txt
  psql -tA -F '|' -c "select day, step from (select day, lead(day) over (order by day) - day as step from rd where city = 'oslo') s where step > 1 order by day" > holes.txt
  psql -tA -F '|' -c "select day, t, (t is distinct from lag(t) over w) from rd where city = 'oslo' window w as (order by day) order by day" > changed.txt
  psql -tA -F '|' -c "select day, t, grp, min(day) over (partition by grp), count(*) over (partition by grp) from (select day, t, sum(case when changed then 1 else 0 end) over (order by day) as grp from (select day, t, (t is distinct from lag(t) over (order by day)) as changed from rd where city = 'oslo') a) s order by day" > runs.txt
  psql -c "select day, sum(lag(t) over (order by day)) over (order by day) from rd where city = 'oslo'" 2>&1 | grep '^ERROR' > nested.txt
  cat steps.txt holes.txt changed.txt runs.txt nested.txt
```
