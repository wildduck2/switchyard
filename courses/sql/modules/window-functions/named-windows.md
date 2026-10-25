---
id: named-windows
title: "Named windows"
summary: "The WINDOW clause: define a window once, call four functions on it, and read in the plan that one definition means one sort. Copying a named window to change its frame, the three things a copy may not override, where the clause sits in a SELECT, and the measured cost of a second window definition."
minutes: 25
objectives:
  - Define a window in a WINDOW clause and refer to it by name
  - Show that a repeated inline definition and a named one plan identically
  - Count the sorts a plan needs from the number of distinct window definitions
  - Copy a named window to add or change a frame
  - Name the three overrides a copy rejects
  - Place the WINDOW clause correctly in a SELECT
sources:
  - title: "PostgreSQL SELECT and WINDOW"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-WINDOW
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
resources:
  - title: "PostgreSQL window function processing"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-WINDOW
    kind: reference
  - title: "SQLite window functions"
    url: https://sqlite.org/windowfunctions.html
    kind: reference
---

Every lesson in this module has been writing `over (partition by ... order by ...)` out in full,
sometimes four times in one statement. The `WINDOW` clause names a window definition so the
functions can refer to it, which is shorter to write, far easier to change, and — as the plans below
show — exactly the same work for the server.

Six days of sales in two regions:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sl CASCADE" \
    -c "CREATE TABLE sl (id int primary key, region text, day date, amt int)" \
    -c "INSERT INTO sl VALUES (1,'north','2026-05-01',100),(2,'north','2026-05-02',200),(3,'north','2026-05-03',50),(4,'south','2026-05-01',10),(5,'south','2026-05-02',30),(6,'south','2026-05-03',60)" \
    -c "ANALYZE sl"
$ psql -c "select * from sl order by id"
 id | region |    day     | amt 
----+--------+------------+-----
  1 | north  | 2026-05-01 | 100
  2 | north  | 2026-05-02 | 200
  3 | north  | 2026-05-03 |  50
  4 | south  | 2026-05-01 |  10
  5 | south  | 2026-05-02 |  30
  6 | south  | 2026-05-03 |  60
(6 rows)
```

## The same window, four times over

Here is the query everybody writes first — four functions, four copies of the same window:

```console runnable
$ psql -c "select region, day, amt, sum(amt) over (partition by region order by day) as run, count(*) over (partition by region order by day) as n, round(avg(amt) over (partition by region order by day), 2) as mean, row_number() over (partition by region order by day) as rn from sl order by region, day"
 region |    day     | amt | run | n |  mean  | rn 
--------+------------+-----+-----+---+--------+----
 north  | 2026-05-01 | 100 | 100 | 1 | 100.00 |  1
 north  | 2026-05-02 | 200 | 300 | 2 | 150.00 |  2
 north  | 2026-05-03 |  50 | 350 | 3 | 116.67 |  3
 south  | 2026-05-01 |  10 |  10 | 1 |  10.00 |  1
 south  | 2026-05-02 |  30 |  40 | 2 |  20.00 |  2
 south  | 2026-05-03 |  60 | 100 | 3 |  33.33 |  3
(6 rows)
```

And the same thing with the window defined once:

```console runnable
$ psql -c "select region, day, amt, sum(amt) over w as run, count(*) over w as n, round(avg(amt) over w, 2) as mean, row_number() over w as rn from sl window w as (partition by region order by day) order by region, day"
 region |    day     | amt | run | n |  mean  | rn 
--------+------------+-----+-----+---+--------+----
 north  | 2026-05-01 | 100 | 100 | 1 | 100.00 |  1
 north  | 2026-05-02 | 200 | 300 | 2 | 150.00 |  2
 north  | 2026-05-03 |  50 | 350 | 3 | 116.67 |  3
 south  | 2026-05-01 |  10 |  10 | 1 |  10.00 |  1
 south  | 2026-05-02 |  30 |  40 | 2 |  20.00 |  2
 south  | 2026-05-03 |  60 | 100 | 3 |  33.33 |  3
(6 rows)
```

Identical output, and the window definition exists in one place, so changing the partition key is a
one-word edit rather than a search. The syntax is `WINDOW name AS ( definition )`, with the
definition in parentheses and the name used bare after `OVER`.

## The name is for you, not for the server

It is tempting to think the named version is faster. It is not — the planner had already noticed
that the four inline windows were the same window:

```console runnable
$ psql -tAq -c "explain (costs off) select sum(amt) over (partition by region order by day), count(*) over (partition by region order by day), row_number() over (partition by region order by day) from sl"
WindowAgg
  Window: w1 AS (PARTITION BY region ORDER BY day)
  ->  Sort
        Sort Key: region, day
        ->  Seq Scan on sl
$ psql -tAq -c "explain (costs off) select sum(amt) over w, count(*) over w, row_number() over w from sl window w as (partition by region order by day)"
WindowAgg
  Window: w AS (PARTITION BY region ORDER BY day)
  ->  Sort
        Sort Key: region, day
        ->  Seq Scan on sl
```

One `WindowAgg`, one `Sort`, in both. The only difference in the two plans is the name on the
`Window:` line: `w1` is a name PostgreSQL invented for a window you did not name, and `w` is the
name you gave it. That is a small gift when you are reading a plan for a query with several windows
in it — name them and the plan tells you which is which.

## One sort per window definition

What does cost something is a *different* window. Twenty thousand rows, three functions, one
definition:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS slb CASCADE" \
    -c "CREATE TABLE slb (id int primary key, grp int, n int)" \
    -c "INSERT INTO slb SELECT g, g % 20, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE slb"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(a), max(c) from (select sum(n) over w as a, row_number() over w as c from slb window w as (partition by grp order by id)) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w AS (PARTITION BY slb.grp ORDER BY slb.id)
        Storage: Memory  Maximum Storage: 17kB
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: slb.grp, slb.id
              Sort Method: quicksort  Memory: 1394kB
              ->  Seq Scan on slb (actual rows=20000.00 loops=1)
```

Now two definitions that disagree about the partition key:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(a), max(b) from (select sum(n) over w1 as a, sum(n) over w2 as b from slb window w1 as (partition by grp order by id), w2 as (partition by n order by id)) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (PARTITION BY slb.grp ORDER BY slb.id)
        Storage: Memory  Maximum Storage: 17kB
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: slb.grp, slb.id
              Sort Method: quicksort  Memory: 1550kB
              ->  WindowAgg (actual rows=20000.00 loops=1)
                    Window: w2 AS (PARTITION BY slb.n ORDER BY slb.id)
                    Storage: Memory  Maximum Storage: 17kB
                    ->  Sort (actual rows=20000.00 loops=1)
                          Sort Key: slb.n, slb.id
                          Sort Method: quicksort  Memory: 1394kB
                          ->  Seq Scan on slb (actual rows=20000.00 loops=1)
```

Two `WindowAgg` nodes, each with its own `Sort` below it, stacked: the rows are sorted by `(n, id)`,
windowed, sorted again by `(grp, id)`, windowed again. That is the price list. **Each distinct window
definition in a query is one more window node, and usually one more sort of every row.** Naming
them does not change the price; noticing how many you have does.

A query whose windows differ for a reason is fine — that is what the clause is for. A query whose
windows differ because one of them was typed with the columns in the other order is a second sort of
twenty thousand rows for nothing, and the WINDOW clause makes that kind of accident visible.

## Two windows that share one sort

Not every extra definition costs a sort. Two windows over the same partition and order, differing
only in the frame:

```console runnable
$ psql -c "select region, day, amt, sum(amt) over w as run, sum(amt) over (w rows between unbounded preceding and unbounded following) as total from sl window w as (partition by region order by day) order by region, day"
 region |    day     | amt | run | total 
--------+------------+-----+-----+-------
 north  | 2026-05-01 | 100 | 100 |   350
 north  | 2026-05-02 | 200 | 300 |   350
 north  | 2026-05-03 |  50 | 350 |   350
 south  | 2026-05-01 |  10 |  10 |   100
 south  | 2026-05-02 |  30 |  40 |   100
 south  | 2026-05-03 |  60 | 100 |   100
(6 rows)
```

The running total and the partition total side by side, which is the pattern the first lesson of this
module needed two queries for. In the plan:

```console runnable
$ psql -tAq -c "explain (costs off) select sum(amt) over w, sum(amt) over (w rows between unbounded preceding and unbounded following) from sl window w as (partition by region order by day)"
WindowAgg
  Window: w1 AS (PARTITION BY region ORDER BY day ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
  ->  WindowAgg
        Window: w AS (PARTITION BY region ORDER BY day)
        ->  Sort
              Sort Key: region, day
              ->  Seq Scan on sl
```

Two window nodes, **one sort**. The second window wants the rows in the order the first one already
left them in, so the planner stacks the nodes and sorts once. The same is true when one window is
the other with its ORDER BY removed:

```console runnable
$ psql -tAq -c "explain (costs off) select sum(amt) over w1, sum(amt) over w2 from sl window w1 as (partition by region), w2 as (partition by region order by day)"
WindowAgg
  Window: w1 AS (PARTITION BY region)
  ->  WindowAgg
        Window: w2 AS (PARTITION BY region ORDER BY day)
        ->  Sort
              Sort Key: region, day
              ->  Seq Scan on sl
```

One sort again, and note the order the planner chose: the more specific window runs first, closest
to the sort. On the twenty thousand rows the two nodes report different storage, which is worth
seeing:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(a), max(b) from (select sum(n) over w1 as a, sum(n) over w2 as b from slb window w1 as (partition by grp), w2 as (partition by grp order by id)) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (PARTITION BY slb.grp)
        Storage: Memory  Maximum Storage: 63kB
        ->  WindowAgg (actual rows=20000.00 loops=1)
              Window: w2 AS (PARTITION BY slb.grp ORDER BY slb.id)
              Storage: Memory  Maximum Storage: 17kB
              ->  Sort (actual rows=20000.00 loops=1)
                    Sort Key: slb.grp, slb.id
                    Sort Method: quicksort  Memory: 1394kB
                    ->  Seq Scan on slb (actual rows=20000.00 loops=1)
```

`63kB` for the unordered window against `17kB` for the ordered one. A window with no ORDER BY has
the whole partition as its frame, so it has to hold a thousand rows at a time; the ordered one's
frame ends at the current row and holds almost nothing. The frames lesson measured that difference
in detail — here it is as two lines of one plan.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS slb CASCADE"
```

## Copying a window

`over (w rows between ...)` above is the copy syntax: the parentheses start with the name of a
window to inherit, and what follows is added to it. It is how you get several frames over one
partition and order without writing them out again:

```console runnable
$ psql -c "select region, day, amt, sum(amt) over w as run, sum(amt) over (w range between unbounded preceding and current row) as same from sl window w as (partition by region order by day) order by region, day"
 region |    day     | amt | run | same 
--------+------------+-----+-----+------
 north  | 2026-05-01 | 100 | 100 |  100
 north  | 2026-05-02 | 200 | 300 |  300
 north  | 2026-05-03 |  50 | 350 |  350
 south  | 2026-05-01 |  10 |  10 |   10
 south  | 2026-05-02 |  30 |  40 |   40
 south  | 2026-05-03 |  60 | 100 |  100
(6 rows)
```

Spelling out the default frame changes nothing, as it should.

A copy can add a frame. It cannot change the partition:

```console runnable
$ psql -c "select sum(amt) over (w partition by day) from sl window w as (partition by region order by day)"
ERROR:  cannot override PARTITION BY clause of window "w"
LINE 1: select sum(amt) over (w partition by day) from sl window w a...
                             ^
```

It cannot change the order:

```console runnable
$ psql -c "select sum(amt) over (w order by amt) from sl window w as (partition by region order by day)"
ERROR:  cannot override ORDER BY clause of window "w"
LINE 1: select sum(amt) over (w order by amt) from sl window w as (p...
                             ^
```

And it cannot even add a frame to a window that already has one:

```console runnable
$ psql -c "select sum(amt) over (w rows between 1 preceding and current row) from sl window w as (partition by region order by day rows between unbounded preceding and current row)"
ERROR:  cannot copy window "w" because it has a frame clause
LINE 1: select sum(amt) over (w rows between 1 preceding and current...
                             ^
```

So a named window meant to be copied should carry the partition and the order and leave the frame
out. One more restriction, which the frames lesson met from the other side: `EXCLUDE` is part of a
frame clause, so it cannot be added on its own either:

```console runnable
$ psql -c "select region, day, amt, sum(amt) over w as run, sum(amt) over (w exclude current row) as others from sl window w as (partition by region order by day rows between unbounded preceding and unbounded following) order by region, day"
ERROR:  syntax error at or near "exclude"
LINE 1: ...ay, amt, sum(amt) over w as run, sum(amt) over (w exclude cu...
                                                             ^
```

## A window built from a window

The WINDOW clause can do the same inheriting, so the frames get names too:

```console runnable
$ psql -c "select region, day, amt, sum(amt) over w as run, sum(amt) over v as around from sl window w as (partition by region order by day), v as (w rows between 1 preceding and 1 following) order by region, day"
 region |    day     | amt | run | around 
--------+------------+-----+-----+--------
 north  | 2026-05-01 | 100 | 100 |    300
 north  | 2026-05-02 | 200 | 300 |    350
 north  | 2026-05-03 |  50 | 350 |    250
 south  | 2026-05-01 |  10 |  10 |     40
 south  | 2026-05-02 |  30 |  40 |    100
 south  | 2026-05-03 |  60 | 100 |     90
(6 rows)
```

`v` is `w` plus a three-row frame, and both names are usable. The plan prints `v` with the whole
inherited definition spelled out:

```console runnable
$ psql -tAq -c "explain (costs off) select sum(amt) over w, sum(amt) over v from sl window w as (partition by region order by day), v as (w rows between 1 preceding and 1 following)"
WindowAgg
  Window: v AS (PARTITION BY region ORDER BY day ROWS BETWEEN '1'::bigint PRECEDING AND '1'::bigint FOLLOWING)
  ->  WindowAgg
        Window: w AS (PARTITION BY region ORDER BY day)
        ->  Sort
              Sort Key: region, day
              ->  Seq Scan on sl
```

The offsets print as `'1'::bigint` — the frames lesson has that cast. Two nodes, one sort, as
before.

## over w and over (w)

Both spellings work, and mean the same thing:

```console runnable
$ psql -c "select region, day, sum(amt) over (w) as a, sum(amt) over w as b from sl window w as (partition by region order by day) order by region, day"
 region |    day     |  a  |  b  
--------+------------+-----+-----
 north  | 2026-05-01 | 100 | 100
 north  | 2026-05-02 | 300 | 300
 north  | 2026-05-03 | 350 | 350
 south  | 2026-05-01 |  10 |  10
 south  | 2026-05-02 |  40 |  40
 south  | 2026-05-03 | 100 | 100
(6 rows)
```

`over (w)` is a copy that adds nothing. Prefer the bare `over w` for a plain reference and keep the
parentheses for when you are adding a frame — then the parentheses mean something.

## Where the clause goes

`WINDOW` comes after `HAVING` and before `ORDER BY`. Put it anywhere else and the parser says so:

```console runnable
$ psql -c "select sum(amt) over w from sl window w as (partition by region) where amt > 10"
ERROR:  syntax error at or near "where"
LINE 1: ... over w from sl window w as (partition by region) where amt ...
                                                             ^
```

In its proper place it can window over the output of a GROUP BY, which is the one position that
surprises people:

```console runnable
$ psql -c "select region, sum(amt) as total, rank() over w as r from sl group by region having sum(amt) > 50 window w as (order by sum(amt) desc) order by r"
 region | total | r 
--------+-------+---
 north  |   350 | 1
 south  |   100 | 2
(2 rows)
```

The window sees two rows, because grouping happened first — the module's first lesson has the full
order of operations. The window's own ORDER BY is an aggregate, `sum(amt) desc`, which is allowed
for exactly the same reason.

A definition that nothing refers to is not an error:

```console runnable
$ psql -c "select region, sum(amt) over w as run from sl window w as (partition by region order by day), unused as (order by amt) order by region, day"
 region | run 
--------+-----
 north  | 100
 north  | 300
 north  | 350
 south  |  10
 south  |  40
 south  | 100
(6 rows)
```

An empty definition is legal too, and means one partition of everything:

```console runnable
$ psql -c "select region, amt, sum(amt) over w as all_total from sl window w as () order by region, amt"
 region | amt | all_total 
--------+-----+-----------
 north  |  50 |       450
 north  | 100 |       450
 north  | 200 |       450
 south  |  10 |       450
 south  |  30 |       450
 south  |  60 |       450
(6 rows)
```

`window w as ()` is the named form of `over ()`. The two name mistakes are both caught:

```console runnable
$ psql -c "select sum(amt) over nosuch from sl"
ERROR:  window "nosuch" does not exist
LINE 1: select sum(amt) over nosuch from sl
                             ^
$ psql -c "select sum(amt) over w from sl window w as (partition by region), w as (order by day)"
ERROR:  window "w" is already defined
LINE 1: ...w from sl window w as (partition by region), w as (order by ...
                                                             ^
```

And a trailing comma, which is easy to leave behind when deleting the last window of a list:

```console runnable
$ psql -c "select sum(amt) over w from sl window w as (partition by region),"
ERROR:  syntax error at end of input
LINE 1: ...t sum(amt) over w from sl window w as (partition by region),
                                                                       ^
```

## Everything shares one window

Aggregates, ranking functions, value functions and `lag` all take the same named window:

```console runnable
$ psql -c "select region, day, amt, lag(amt) over w as prev, sum(amt) over w as run, first_value(amt) over w as first from sl window w as (partition by region order by day) order by region, day"
 region |    day     | amt | prev | run | first 
--------+------------+-----+------+-----+-------
 north  | 2026-05-01 | 100 |      | 100 |   100
 north  | 2026-05-02 | 200 |  100 | 300 |   100
 north  | 2026-05-03 |  50 |  200 | 350 |   100
 south  | 2026-05-01 |  10 |      |  10 |    10
 south  | 2026-05-02 |  30 |   10 |  40 |    10
 south  | 2026-05-03 |  60 |   30 | 100 |    10
(6 rows)
```

One definition, four behaviours: `lag` ignores the frame, `sum` runs to the current row,
`first_value` reads the frame's first row. And `FILTER` works on the aggregates among them:

```console runnable
$ psql -c "select region, day, amt, count(*) filter (where amt >= 60) over w as big_so_far, count(*) over w as n from sl window w as (partition by region order by day) order by region, day"
 region |    day     | amt | big_so_far | n 
--------+------------+-----+------------+---
 north  | 2026-05-01 | 100 |          1 | 1
 north  | 2026-05-02 | 200 |          2 | 2
 north  | 2026-05-03 |  50 |          2 | 3
 south  | 2026-05-01 |  10 |          0 | 1
 south  | 2026-05-02 |  30 |          0 | 2
 south  | 2026-05-03 |  60 |          1 | 3
(6 rows)
```

Two counts over one window, one of them counting only the big days so far. `FILTER` on a
non-aggregate window function is still rejected, as the previous lesson measured.

## The other engines

SQLite has the WINDOW clause:

```console runnable
$ sqlite3 ":memory:" "create table s (r text, d int, v int); insert into s values ('n',1,100),('n',2,200),('s',1,10),('s',2,30); select r, d, sum(v) over w, count(*) over w from s window w as (partition by r order by d) order by r, d;"
n|1|100|1
n|2|300|2
s|1|10|1
s|2|40|2
```

And window copying:

```console runnable
$ sqlite3 ":memory:" "create table s (r text, d int, v int); insert into s values ('n',1,100),('n',2,200); select r, sum(v) over w, sum(v) over (w rows between unbounded preceding and unbounded following) from s window w as (partition by r order by d) order by r, d;"
n|100|300
n|300|300
```

MySQL has both as well:

```console runnable
$ mysql learner -N -B -e "drop table if exists s; create table s (r varchar(2), d int, v int); insert into s values ('n',1,100),('n',2,200),('s',1,10),('s',2,30); select r, d, sum(v) over w, count(*) over w from s window w as (partition by r order by d) order by r, d; drop table s;"
n	1	100	1
n	2	300	2
s	1	10	1
s	2	40	2
$ mysql learner -N -B -e "drop table if exists s; create table s (r varchar(2), d int, v int); insert into s values ('n',1,100),('n',2,200); select r, sum(v) over w, sum(v) over (w rows between unbounded preceding and unbounded following) from s window w as (partition by r order by d) order by r, d; drop table s;"
n	100	300
n	300	300
```

The WINDOW clause is one of the better-supported corners of the standard: all three engines take it,
with the same syntax and the same copy rules. [[other-engines]] has the parts that are not so
portable.

```quiz
id: nw-syntax
question: "Where does the WINDOW clause go in a SELECT, and how is a named window referred to?"
options:
  - text: "After HAVING and before ORDER BY, referred to as OVER name"
    correct: true
  - text: "Immediately after SELECT, referred to as OVER (name)"
  - text: "After FROM and before WHERE, referred to as USING name"
  - text: "Anywhere after FROM, referred to as WINDOW name"
explain: "WINDOW w AS (...) sits between HAVING and ORDER BY, and the functions say OVER w. OVER (w) also works - it is a copy of w that adds nothing - but the bare name is the clearer spelling for a plain reference."
```

```quiz
id: nw-plan-same
question: "A query repeats the identical inline window definition three times. How does its plan differ from the named version?"
options:
  - text: "Only in the name on the Window line - both have one WindowAgg and one Sort"
    correct: true
  - text: "The inline version has three WindowAgg nodes"
  - text: "The inline version sorts three times"
  - text: "The named version adds a materialise step"
explain: "Identical window definitions are one window to the planner however they are written, so naming changes nothing about the work. It changes the query's readability, the size of a future edit, and the name you see in the plan - w1 for an unnamed window, your own name otherwise."
```

```quiz
id: nw-two-sorts
question: "A query has two windows, one partitioned by grp and one by n. What does the plan look like?"
options:
  - text: "Two stacked WindowAgg nodes, each with its own Sort - every row is sorted twice"
    correct: true
  - text: "One WindowAgg that computes both windows in one pass"
  - text: "Two WindowAgg nodes sharing one Sort"
  - text: "A Hash Join between two window computations"
explain: "Different partition keys mean different orders, and a window node needs its input in its own order. The rows are sorted, windowed, sorted again and windowed again. Two definitions that agree on partition and order - differing only in frame, or with one lacking the ORDER BY - share a single sort instead."
```

```quiz
id: nw-shared-sort
question: "Two windows differ only in their frame clause. How many sorts does the plan need?"
options:
  - text: "One - the second window wants the rows in the order the first already left them in"
    correct: true
  - text: "Two, one per frame"
  - text: "One, but only if both frames are ROWS frames"
  - text: "None, since a frame does not need an order"
explain: "A frame is evaluated inside the partition the window node is already walking, so a different frame over the same partition and order costs another window node and no extra sort. That is why a running total and a partition total together are cheap."
```

```quiz
id: nw-copy-rules
question: "Given WINDOW w AS (PARTITION BY region ORDER BY day), which OVER clause is rejected?"
options:
  - text: "OVER (w ORDER BY amt)"
    correct: true
  - text: "OVER (w ROWS BETWEEN 1 PRECEDING AND 1 FOLLOWING)"
  - text: "OVER (w RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)"
  - text: "OVER (w)"
explain: "A copy may add a frame and nothing else: cannot override ORDER BY clause of window w. The partition cannot be overridden either, and a window that already has a frame cannot be copied at all - cannot copy window w because it has a frame clause."
```

```quiz
id: nw-copyable
question: "You want one named window several functions can copy with different frames. What should its definition contain?"
options:
  - text: "The PARTITION BY and ORDER BY only, with no frame clause"
    correct: true
  - text: "The PARTITION BY, ORDER BY and a default frame written out"
  - text: "The PARTITION BY only, with each function adding its own order"
  - text: "Nothing - an empty definition copies most cleanly"
explain: "A frame clause in the base window makes it uncopyable, and the copy cannot supply the order itself because overriding ORDER BY is refused. Partition and order in the name, frames at the call sites."
```

```quiz
id: nw-empty-and-unused
question: "What happens to WINDOW w AS () and to a named window no function refers to?"
options:
  - text: "The empty definition means one partition of every row; the unused definition is simply ignored"
    correct: true
  - text: "Both are syntax errors"
  - text: "The empty definition is an error; the unused one is ignored"
  - text: "Both are accepted but the unused one still costs a sort"
explain: "window w as () is the named form of over (), so an aggregate over it sees the whole result set. An unused definition is allowed and the planner drops it - it does not appear in the plan and costs nothing, though leaving it behind is a sign of an unfinished edit."
```

```mistakes
- mistake: "Repeating the same window definition at every call site"
  fix: "It is not slower, but every future change has to be made in several places and the plan calls it w1. Name it once in a WINDOW clause."
- mistake: "Putting the WINDOW clause after ORDER BY, or before WHERE"
  fix: "It sits after HAVING and before ORDER BY. Anywhere else is a syntax error at the next keyword."
- mistake: "Adding a frame to a named window that already has one"
  fix: "The copy is refused outright. Leave the frame out of the definition you intend to copy and add it at each call site."
- mistake: "Trying to change the order or the partition in a copy"
  fix: "Only a frame may be added. A genuinely different order is a different window, with its own name and its own sort."
- mistake: "Defining two windows that differ only by the order of the partition columns"
  fix: "That is two definitions and two sorts of every row. Make them one, or check the plan to see what the second one cost."
- mistake: "Assuming several windows always mean several sorts"
  fix: "Windows that agree on partition and order share a sort, even with different frames. Read the plan rather than guessing either way."
- mistake: "Adding EXCLUDE to a copied window without a frame"
  fix: "EXCLUDE belongs to a frame clause, so it cannot appear alone. Write the frame out and put EXCLUDE at its end."
- mistake: "Leaving an unused window definition behind after an edit"
  fix: "It is legal and free, and it misleads the next reader into thinking something uses it. Delete it, and mind the trailing comma."
```

## Practice

```task
id: nw-one-definition
title: "One definition, four functions"
goal: |
  In `/home/learner/lab/window/nw`, the setup has created `sl (id, region, day, amt)` - three days
  in each of two regions.

  Use `psql -tA -F '|'` for every file, and order the output by region then day.

  1. Write `four.txt`: `region|day|amt|run|n|mean|rn` - a running total, a running count, a running
     average rounded to two decimals and a row number, all over one named window partitioned by
     region and ordered by day.
  2. Write `both.txt`: `region|day|run|total` - the running total and the whole region's total,
     from one named window and one copy of it with an opened frame.
  3. Write `mixed.txt`: `region|day|prev|run|first` - the previous day's amount, the running total
     and the region's first amount, all over the same named window.
  4. Write `filtered.txt`: `region|day|amt|big_so_far|n` - a count of the days so far whose amount
     is at least 60, beside the count of all days so far, both over one named window.
folder: /home/learner/lab/window/nw
setup: |
  mkdir -p /home/learner/lab/window/nw
  rm -f /home/learner/lab/window/nw/*.txt
  psql -q -c "DROP TABLE IF EXISTS sl CASCADE" \
    -c "CREATE TABLE sl (id int primary key, region text, day date, amt int)" \
    -c "INSERT INTO sl VALUES (1,'north','2026-05-01',100),(2,'north','2026-05-02',200),(3,'north','2026-05-03',50),(4,'south','2026-05-01',10),(5,'south','2026-05-02',30),(6,'south','2026-05-03',60)" \
    -c "ANALYZE sl"
hints:
  - "WINDOW w AS (...) goes after FROM and before ORDER BY."
  - "A copy of a named window is written OVER (w frame-clause)."
  - "FILTER goes before OVER, and only works on aggregates."
checks:
  - name: "Four functions on one window"
    run: cd /home/learner/lab/window/nw && test -s four.txt && cat four.txt
    expect: |
      north|2026-05-01|100|100|1|100.00|1
      north|2026-05-02|200|300|2|150.00|2
      north|2026-05-03|50|350|3|116.67|3
      south|2026-05-01|10|10|1|10.00|1
      south|2026-05-02|30|40|2|20.00|2
      south|2026-05-03|60|100|3|33.33|3
  - name: "A window and a copy with an opened frame"
    run: cd /home/learner/lab/window/nw && test -s both.txt && cat both.txt
    expect: |
      north|2026-05-01|100|350
      north|2026-05-02|300|350
      north|2026-05-03|350|350
      south|2026-05-01|10|100
      south|2026-05-02|40|100
      south|2026-05-03|100|100
  - name: "Three kinds of function, one window"
    run: cd /home/learner/lab/window/nw && test -s mixed.txt && cat mixed.txt
    expect: |
      north|2026-05-01||100|100
      north|2026-05-02|100|300|100
      north|2026-05-03|200|350|100
      south|2026-05-01||10|10
      south|2026-05-02|10|40|10
      south|2026-05-03|30|100|10
  - name: "A filtered count beside a plain one"
    run: cd /home/learner/lab/window/nw && test -s filtered.txt && cat filtered.txt
    expect: |
      north|2026-05-01|100|1|1
      north|2026-05-02|200|2|2
      north|2026-05-03|50|2|3
      south|2026-05-01|10|0|1
      south|2026-05-02|30|0|2
      south|2026-05-03|60|1|3
solution: |
  cd ~/lab/window/nw
  psql -tA -F '|' -c "select region, day, amt, sum(amt) over w, count(*) over w, round(avg(amt) over w, 2), row_number() over w from sl window w as (partition by region order by day) order by region, day" > four.txt
  psql -tA -F '|' -c "select region, day, sum(amt) over w, sum(amt) over (w rows between unbounded preceding and unbounded following) from sl window w as (partition by region order by day) order by region, day" > both.txt
  psql -tA -F '|' -c "select region, day, lag(amt) over w, sum(amt) over w, first_value(amt) over w from sl window w as (partition by region order by day) order by region, day" > mixed.txt
  psql -tA -F '|' -c "select region, day, amt, count(*) filter (where amt >= 60) over w, count(*) over w from sl window w as (partition by region order by day) order by region, day" > filtered.txt
  cat four.txt both.txt mixed.txt filtered.txt
```

```task
id: nw-copies-and-errors
title: "Copies, inheritance and the three refusals"
goal: |
  Still in `/home/learner/lab/window/nw`, with `psql -tA -F '|'` unless a step says otherwise.

  1. Write `around.txt`: `region|day|run|around` - the running total from a named window, and a
     three-day centred total from a second *named* window defined as the first one plus a frame.
  2. Write `empty.txt`: `region|amt|all_total`, ordered by region then amount - a total over a named
     window with an empty definition.
  3. Write `grouped.txt`: `region|total|r`, one line per region whose total is over 50, with a rank
     by total descending from a named window. Order by the rank.
  4. Each of the next three queries fails. Run them and keep only the first line of each message,
     in this order, in `errors.txt`: a copy that tries to override the partition, a copy that tries
     to override the order, and a copy of a window that already has a frame.
folder: /home/learner/lab/window/nw
setup: |
  mkdir -p /home/learner/lab/window/nw
  rm -f /home/learner/lab/window/nw/around.txt /home/learner/lab/window/nw/empty.txt /home/learner/lab/window/nw/grouped.txt /home/learner/lab/window/nw/errors.txt
  psql -q -c "DROP TABLE IF EXISTS sl CASCADE" \
    -c "CREATE TABLE sl (id int primary key, region text, day date, amt int)" \
    -c "INSERT INTO sl VALUES (1,'north','2026-05-01',100),(2,'north','2026-05-02',200),(3,'north','2026-05-03',50),(4,'south','2026-05-01',10),(5,'south','2026-05-02',30),(6,'south','2026-05-03',60)" \
    -c "ANALYZE sl"
hints:
  - "A window in the WINDOW clause can be defined from an earlier one: v as (w rows between ...)."
  - "The WINDOW clause comes after HAVING, and a window may order by an aggregate."
  - "psql writes errors to stderr - redirect them with 2>&1 and keep the first line."
checks:
  - name: "A named window built from another"
    run: cd /home/learner/lab/window/nw && test -s around.txt && cat around.txt
    expect: |
      north|2026-05-01|100|300
      north|2026-05-02|300|350
      north|2026-05-03|350|250
      south|2026-05-01|10|40
      south|2026-05-02|40|100
      south|2026-05-03|100|90
  - name: "An empty definition is one partition"
    run: cd /home/learner/lab/window/nw && test -s empty.txt && cat empty.txt
    expect: |
      north|50|450
      north|100|450
      north|200|450
      south|10|450
      south|30|450
      south|60|450
  - name: "A window over grouped rows"
    run: cd /home/learner/lab/window/nw && test -s grouped.txt && cat grouped.txt
    expect: |
      north|350|1
      south|100|2
  - name: "The three things a copy may not do"
    run: cd /home/learner/lab/window/nw && test -s errors.txt && cat errors.txt
    expect: |
      ERROR:  cannot override PARTITION BY clause of window "w"
      ERROR:  cannot override ORDER BY clause of window "w"
      ERROR:  cannot copy window "w" because it has a frame clause
solution: |
  cd ~/lab/window/nw
  psql -tA -F '|' -c "select region, day, sum(amt) over w, sum(amt) over v from sl window w as (partition by region order by day), v as (w rows between 1 preceding and 1 following) order by region, day" > around.txt
  psql -tA -F '|' -c "select region, amt, sum(amt) over w from sl window w as () order by region, amt" > empty.txt
  psql -tA -F '|' -c "select region, sum(amt), rank() over w from sl group by region having sum(amt) > 50 window w as (order by sum(amt) desc) order by 3" > grouped.txt
  psql -c "select sum(amt) over (w partition by day) from sl window w as (partition by region order by day)" 2>&1 | head -1 > errors.txt
  psql -c "select sum(amt) over (w order by amt) from sl window w as (partition by region order by day)" 2>&1 | head -1 >> errors.txt
  psql -c "select sum(amt) over (w rows between 1 preceding and current row) from sl window w as (partition by region order by day rows between unbounded preceding and current row)" 2>&1 | head -1 >> errors.txt
  cat around.txt empty.txt grouped.txt errors.txt
```

```task
id: nw-sorts-in-the-plan
title: "Counting the sorts a plan needs"
goal: |
  Still in `/home/learner/lab/window/nw`. This task reads plans rather than rows, with
  `explain (costs off)` and `psql -tAq`.

  Each file holds a single number, counted from a plan with `grep -c`.

  1. Write `one.txt`: how many `Sort Key` lines appear in the plan of three functions over one
     named window partitioned by region and ordered by day.
  2. Write `two.txt`: how many `Sort Key` lines appear when two named windows disagree about the
     partition - one by region ordered by day, one by day ordered by id.
  3. Write `frame.txt`: how many `Sort Key` lines appear when a named window and a copy of it with
     an opened frame are both used.
  4. Write `nodes.txt`: how many `WindowAgg` lines appear in that same frame-copy plan.
folder: /home/learner/lab/window/nw
setup: |
  mkdir -p /home/learner/lab/window/nw
  rm -f /home/learner/lab/window/nw/one.txt /home/learner/lab/window/nw/two.txt /home/learner/lab/window/nw/frame.txt /home/learner/lab/window/nw/nodes.txt
  psql -q -c "DROP TABLE IF EXISTS sl CASCADE" \
    -c "CREATE TABLE sl (id int primary key, region text, day date, amt int)" \
    -c "INSERT INTO sl VALUES (1,'north','2026-05-01',100),(2,'north','2026-05-02',200),(3,'north','2026-05-03',50),(4,'south','2026-05-01',10),(5,'south','2026-05-02',30),(6,'south','2026-05-03',60)" \
    -c "ANALYZE sl"
hints:
  - "psql -tAq prints the plan with no header and no row count."
  - "grep -c counts matching lines, which is the number you want in the file."
  - "Windows that agree on partition and order share a sort; windows that do not, do not."
checks:
  - name: "One window, one sort"
    run: cd /home/learner/lab/window/nw && test -s one.txt && cat one.txt
    expect: |
      1
  - name: "Two disagreeing windows, two sorts"
    run: cd /home/learner/lab/window/nw && test -s two.txt && cat two.txt
    expect: |
      2
  - name: "A frame copy adds no sort"
    run: cd /home/learner/lab/window/nw && test -s frame.txt && cat frame.txt
    expect: |
      1
  - name: "But it does add a window node"
    run: cd /home/learner/lab/window/nw && test -s nodes.txt && cat nodes.txt
    expect: |
      2
solution: |
  cd ~/lab/window/nw
  psql -tAq -c "explain (costs off) select sum(amt) over w, count(*) over w, row_number() over w from sl window w as (partition by region order by day)" | grep -c "Sort Key" > one.txt
  psql -tAq -c "explain (costs off) select sum(amt) over w1, sum(amt) over w2 from sl window w1 as (partition by region order by day), w2 as (partition by day order by id)" | grep -c "Sort Key" > two.txt
  psql -tAq -c "explain (costs off) select sum(amt) over w, sum(amt) over (w rows between unbounded preceding and unbounded following) from sl window w as (partition by region order by day)" | grep -c "Sort Key" > frame.txt
  psql -tAq -c "explain (costs off) select sum(amt) over w, sum(amt) over (w rows between unbounded preceding and unbounded following) from sl window w as (partition by region order by day)" | grep -c "WindowAgg" > nodes.txt
  cat one.txt two.txt frame.txt nodes.txt
```
