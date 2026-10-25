---
id: first-last-and-nth
title: "first_value, last_value and nth_value"
summary: "Three functions that fetch a value from somewhere else in the partition, and the one mistake everybody makes with them: last_value over the default frame returns the row you are standing on. The fix three ways, nth_value and its null, what the standard offers that PostgreSQL does not, why these are not aggregates, and the memory a value function costs that a sum does not."
minutes: 30
objectives:
  - Read a value from the start, the end or the nth row of a frame
  - Explain why last_value over the default frame returns the current row
  - Fix it with a full frame, a reversed order or an aggregate
  - Use nth_value, and know what it returns when the frame is too short
  - Tell a value function from an aggregate when nulls are involved
  - Recognise the syntax the SQL standard defines that PostgreSQL and MySQL reject
  - Weigh the memory these functions hold against a plain running total
sources:
  - title: "PostgreSQL window functions"
    url: https://www.postgresql.org/docs/18/functions-window.html
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
resources:
  - title: "PostgreSQL SELECT and WINDOW"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-WINDOW
    kind: reference
  - title: "MySQL window function descriptions"
    url: https://dev.mysql.com/doc/refman/8.4/en/window-function-descriptions.html
    kind: reference
---

`sum`, `avg` and `count` turn a frame into one number. The three functions in this lesson do
something else: they go and fetch the value a particular row of the frame holds. Which row? The
first, the last, or the nth — counting from the start of the frame, not of the partition. That last
clause is where everyone gets caught, and it is most of this lesson.

The fixture is a short price list in two categories, with a tie in one of them.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS pr CASCADE" \
    -c "CREATE TABLE pr (id int primary key, cat text, item text, price int)" \
    -c "INSERT INTO pr VALUES (1,'tools','hammer',10),(2,'tools','saw',30),(3,'tools','drill',30),(4,'tools','vise',70),(5,'seeds','basil',5),(6,'seeds','mint',15),(7,'seeds','sage',40)" \
    -c "ANALYZE pr"
$ psql -c "select * from pr order by id"
 id |  cat  |  item  | price 
----+-------+--------+-------
  1 | tools | hammer |    10
  2 | tools | saw    |    30
  3 | tools | drill  |    30
  4 | tools | vise   |    70
  5 | seeds | basil  |     5
  6 | seeds | mint   |    15
  7 | seeds | sage   |    40
(7 rows)
```

## The mistake, first

Ask for the cheapest and the dearest price in the tools category, the obvious way:

```console runnable
$ psql -c "select item, price, first_value(price) over w as first, last_value(price) over w as last from pr where cat = 'tools' window w as (order by price) order by price"
  item  | price | first | last 
--------+-------+-------+------
 hammer |    10 |    10 |   10
 saw    |    30 |    10 |   30
 drill  |    30 |    10 |   30
 vise   |    70 |    10 |   70
(4 rows)
```

`first` is `10` on every row, which is right. `last` is `10`, `30`, `30`, `70` — the row's own
price, every time. Only the bottom row is correct, and only by accident.

Nothing is broken. The window has no frame clause, so it got the default frame: `RANGE BETWEEN
UNBOUNDED PRECEDING AND CURRENT ROW`. The frame **ends at the current row**, so the last row of the
frame *is* the current row. `last_value` answered the question it was asked.

## The fix

Say where the frame ends:

```console runnable
$ psql -c "select item, price, first_value(price) over w as first, last_value(price) over w as last from pr where cat = 'tools' window w as (order by price rows between unbounded preceding and unbounded following) order by price"
  item  | price | first | last 
--------+-------+-------+------
 hammer |    10 |    10 |   70
 saw    |    30 |    10 |   70
 drill  |    30 |    10 |   70
 vise   |    70 |    10 |   70
(4 rows)
```

`UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING` is the whole partition, so now `first` and `last` are
the cheapest and the dearest, the same on every row. **Any time you write `last_value`, write the
frame on the same line.** It is the only one of the three whose default answer is almost never what
was wanted.

Two other routes reach the same number:

```console runnable
$ psql -c "select item, price, last_value(price) over (order by price rows between unbounded preceding and unbounded following) as by_frame, first_value(price) over (order by price desc) as by_desc, max(price) over () as by_max from pr where cat = 'tools' order by price"
  item  | price | by_frame | by_desc | by_max 
--------+-------+----------+---------+--------
 hammer |    10 |       70 |      70 |     70
 saw    |    30 |       70 |      70 |     70
 drill  |    30 |       70 |      70 |     70
 vise   |    70 |       70 |      70 |     70
(4 rows)
```

`by_desc` reverses the order and takes the first value, which under the default frame is always the
first row of the partition and so needs no frame clause. `by_max` ignores the order completely: the
largest price is the largest price. All three are correct here, and they stop being
interchangeable the moment the column you want is not the column you are ordering by — which is the
next section.

## Fetching a different column

`max(price)` gives the dearest price. It cannot give the dearest *item*, and that is what these
functions are for:

```console runnable
$ psql -c "select item, price, last_value(item) over (order by price, item) as default_frame, last_value(item) over (order by price, item rows between unbounded preceding and current row) as by_rows, last_value(item) over (order by price, item rows between unbounded preceding and unbounded following) as full_frame from pr where cat = 'tools' order by price, item"
  item  | price | default_frame | by_rows | full_frame 
--------+-------+---------------+---------+------------
 hammer |    10 | hammer        | hammer  | vise
 drill  |    30 | drill         | drill   | vise
 saw    |    30 | saw           | saw     | vise
 vise   |    70 | vise          | vise    | vise
(4 rows)
```

The first two columns are the same expensive mistake in two spellings — both frames end at the
current row, so `last_value(item)` hands back the row's own name. The third column is the answer.

The window above has `item` in its ORDER BY as a tiebreaker. Take it out and the tie starts to
show through the default frame:

```console runnable
$ psql -c "select item, price, last_value(item) over (order by price) as default_frame, last_value(item) over (order by price rows between unbounded preceding and current row) as by_rows from pr where cat = 'tools' order by price, item"
  item  | price | default_frame | by_rows 
--------+-------+---------------+---------
 hammer |    10 | hammer        | hammer
 drill  |    30 | drill         | drill
 saw    |    30 | drill         | saw
 vise   |    70 | vise          | vise
(4 rows)
```

Look at the `saw` row: `default_frame` says `drill`. A `RANGE` frame ending at the current row
reaches through the current row's peers, and with only `price` to order by, `drill` and `saw` are
peers. So the frame's last row is whichever of the two the sort happened to put second, and the
value you get is another row's name. `by_rows` counts rows instead of values and gives each row its
own name back. Neither is the dearest item, and which tied row wins is not pinned down by anything
you wrote — add the tiebreaker.

## The frame decides, and nothing else

The rule behind all of it: `first_value` reads the first row of the frame, `last_value` the last,
`nth_value` counts from the first. Move the frame and all three answers move with it.

```console runnable
$ psql -c "select item, price, first_value(price) over w as fv, last_value(price) over w as lv from pr where cat = 'tools' window w as (order by price rows between current row and unbounded following) order by price"
  item  | price | fv | lv 
--------+-------+----+----
 hammer |    10 | 10 | 70
 saw    |    30 | 30 | 70
 drill  |    30 | 30 | 70
 vise   |    70 | 70 | 70
(4 rows)
```

This frame starts at the current row and runs to the end, so the two functions have swapped
problems: `last_value` is now right on every row and `first_value` is the row itself. There is no
such thing as "the first row of the partition" to these functions — only the first row of the
frame.

## nth_value

The third function takes a position:

```console runnable
$ psql -c "select item, price, nth_value(price, 2) over (order by price) as nth_default, nth_value(price, 2) over (order by price rows between unbounded preceding and unbounded following) as nth_full from pr where cat = 'tools' order by price"
  item  | price | nth_default | nth_full 
--------+-------+-------------+----------
 hammer |    10 |             |       30
 saw    |    30 |          30 |       30
 drill  |    30 |          30 |       30
 vise   |    70 |          30 |       30
(4 rows)
```

`nth_full` is the second cheapest price, on every row. `nth_default` is blank on the first row —
that frame holds one row, there is no second row in it, and the answer is null rather than an
error. From the second row on the frame is long enough and the answer appears.

That running form is useful in its own right. With a tiebreaker and a descending order it is "the
second dearest item seen so far":

```console runnable
$ psql -c "select cat, item, price, nth_value(item, 2) over (partition by cat order by price desc, item) as second_so_far from pr order by cat, price desc, item"
  cat  |  item  | price | second_so_far 
-------+--------+-------+---------------
 seeds | sage   |    40 | 
 seeds | mint   |    15 | mint
 seeds | basil  |     5 | mint
 tools | vise   |    70 | 
 tools | drill  |    30 | drill
 tools | saw    |    30 | drill
 tools | hammer |    10 | drill
(7 rows)
```

Null on the dearest row of each category, because at that point only one row has been seen. And
with the frame opened up, it is the plain "second dearest" for the whole category:

```console runnable
$ psql -c "select cat, item, price, nth_value(item, 2) over w as second_dearest from pr window w as (partition by cat order by price desc, item rows between unbounded preceding and unbounded following) order by cat, price desc, item"
  cat  |  item  | price | second_dearest 
-------+--------+-------+----------------
 seeds | sage   |    40 | mint
 seeds | mint   |    15 | mint
 seeds | basil  |     5 | mint
 tools | vise   |    70 | drill
 tools | drill  |    30 | drill
 tools | saw    |    30 | drill
 tools | hammer |    10 | drill
(7 rows)
```

Three ways to get nothing back. A position past the end of the frame is null, not an error:

```console runnable
$ psql -c "select item, nth_value(price, 9) over (order by price rows between unbounded preceding and unbounded following) as n from pr where cat = 'tools' order by price"
  item  | n 
--------+---
 hammer |  
 saw    |  
 drill  |  
 vise   |  
(4 rows)
```

A null position is null too, on every row:

```console runnable
$ psql -c "select item, nth_value(price, null) over (order by price rows between unbounded preceding and unbounded following) as n from pr where cat = 'tools' order by price"
  item  | n 
--------+---
 hammer |  
 saw    |  
 drill  |  
 vise   |  
(4 rows)
```

And a zero is the one that is an error, because there is no zeroth row:

```console runnable
$ psql -c "select nth_value(price, 0) over (order by price) from pr"
ERROR:  argument of nth_value must be greater than zero
```

Counting starts at one. `nth_value(x, 1)` is `first_value(x)` written longhand.

## Two pieces of syntax PostgreSQL does not have

The SQL standard defines `nth_value(x, n) FROM LAST`, to count from the end of the frame instead of
the start. PostgreSQL does not implement it, and the error it gives is confusing until you see why:

```console runnable
$ psql -c "select nth_value(price, 2) from last over (order by price) from pr"
ERROR:  syntax error at or near "order"
LINE 1: select nth_value(price, 2) from last over (order by price) f...
                                                   ^
```

The parser read `from last` as the start of a FROM clause naming a table called `last`, then found
`over` where it wanted a comma or a WHERE. To count from the end, reverse the window's ORDER BY and
count from the start.

The standard also defines `IGNORE NULLS`, to make these functions skip over null values. That is
not implemented either:

```console runnable
$ psql -c "select first_value(price) ignore nulls over (order by price) from pr"
ERROR:  syntax error at or near "nulls"
LINE 1: select first_value(price) ignore nulls over (order by price)...
                                         ^
```

Which matters, because of what comes next.

## These are not aggregates

`max` and `last_value` answer different questions, and it is easy to use one while meaning the
other. Three daily readings make it plain:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS rr CASCADE" \
    -c "CREATE TABLE rr (day date primary key, t int)" \
    -c "INSERT INTO rr VALUES ('2026-03-01',10),('2026-03-02',25),('2026-03-03',18)"
$ psql -c "select day, t, last_value(t) over w as newest, max(t) over w as biggest, first_value(t) over w as oldest, min(t) over w as smallest from rr window w as (order by day rows between unbounded preceding and unbounded following) order by day"
    day     | t  | newest | biggest | oldest | smallest 
------------+----+--------+---------+--------+----------
 2026-03-01 | 10 |     18 |      25 |     10 |       10
 2026-03-02 | 25 |     18 |      25 |     10 |       10
 2026-03-03 | 18 |     18 |      25 |     10 |       10
(3 rows)
```

`newest` is 18 and `biggest` is 25. The value functions answer *where*, the aggregates answer *what*
— and only the value functions know what "latest" means, because only they look at the order.

The same split shows up with nulls, and here it is a trap:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS q CASCADE" \
    -c "CREATE TABLE q (id int primary key, v int)" \
    -c "INSERT INTO q VALUES (1,NULL),(2,20),(3,NULL),(4,40)"
$ psql -c "select id, v, first_value(v) over w as fv, last_value(v) over w as lv, min(v) over w as mn from q window w as (order by id rows between unbounded preceding and unbounded following) order by id"
 id | v  | fv | lv | mn 
----+----+----+----+----
  1 |    |    | 40 | 20
  2 | 20 |    | 40 | 20
  3 |    |    | 40 | 20
  4 | 40 |    | 40 | 20
(4 rows)
```

`fv` is blank on every row. The first row of the frame is row 1, row 1's `v` is null, and
`first_value` fetched it faithfully — a value function has no opinion about nulls. `min` skipped
them, as every aggregate does. With `IGNORE NULLS` unavailable, the usual workaround is to put the
nulls at the end of the window's own order:

```console runnable
$ psql -c "select id, v, first_value(v) over (order by v nulls last rows between unbounded preceding and unbounded following) as first_non_null from q order by id"
 id | v  | first_non_null 
----+----+----------------
  1 |    |             20
  2 | 20 |             20
  3 |    |             20
  4 | 40 |             20
(4 rows)
```

That works when you want the smallest non-null value. When you want the *latest* non-null value the
order has to carry both keys, or the whole thing is easier as a subquery with `WHERE v IS NOT NULL`.
[[filtering-in-depth]] has the null semantics these two columns are made of.

## One value, every row of the group

Per-partition, the three functions put a group-level fact on each of its rows without a join or a
second pass:

```console runnable
$ psql -c "select cat, item, price, first_value(item) over w as cheapest, last_value(item) over w as dearest, last_value(price) over w - first_value(price) over w as spread from pr window w as (partition by cat order by price rows between unbounded preceding and unbounded following) order by cat, price"
  cat  |  item  | price | cheapest | dearest | spread 
-------+--------+-------+----------+---------+--------
 seeds | basil  |     5 | basil    | sage    |     35
 seeds | mint   |    15 | basil    | sage    |     35
 seeds | sage   |    40 | basil    | sage    |     35
 tools | hammer |    10 | hammer   | vise    |     60
 tools | saw    |    30 | hammer   | vise    |     60
 tools | drill  |    30 | hammer   | vise    |     60
 tools | vise   |    70 | hammer   | vise    |     60
(7 rows)
```

Two window calls in one arithmetic expression are still one window, computed once. Hand-check the
spread: seeds run 5 to 40, so 35; tools run 10 to 70, so 60.

With the ends in hand, every row can say where it sits between them:

```console runnable
$ psql -c "select cat, item, price, price - first_value(price) over w as over_cheapest, price - last_value(price) over w as under_dearest from pr window w as (partition by cat order by price rows between unbounded preceding and unbounded following) order by cat, price"
  cat  |  item  | price | over_cheapest | under_dearest 
-------+--------+-------+---------------+---------------
 seeds | basil  |     5 |             0 |           -35
 seeds | mint   |    15 |            10 |           -25
 seeds | sage   |    40 |            35 |             0
 tools | hammer |    10 |             0 |           -60
 tools | saw    |    30 |            20 |           -40
 tools | drill  |    30 |            20 |           -40
 tools | vise   |    70 |            60 |             0
(7 rows)
```

Zero on the cheapest row of each group in the first column, zero on the dearest in the second, and
every row's two figures differing by that group's spread. As a ratio it needs the numeric literal,
for the reason the running-totals lesson measured:

```console runnable
$ psql -c "select cat, item, price, round(100.0 * price / first_value(price) over w, 1) as pct_of_cheapest from pr window w as (partition by cat order by price rows between unbounded preceding and unbounded following) order by cat, price"
  cat  |  item  | price | pct_of_cheapest 
-------+--------+-------+-----------------
 seeds | basil  |     5 |           100.0
 seeds | mint   |    15 |           300.0
 seeds | sage   |    40 |           800.0
 tools | hammer |    10 |           100.0
 tools | saw    |    30 |           300.0
 tools | drill  |    30 |           300.0
 tools | vise   |    70 |           700.0
(7 rows)
```

## The dearest item per category, three ways

If all you want is one row per group, the window version needs a `DISTINCT` to collapse the
duplicates it necessarily produces:

```console runnable
$ psql -c "select distinct cat, first_value(item) over w as by_window from pr window w as (partition by cat order by price desc, item rows between unbounded preceding and unbounded following) order by cat"
  cat  | by_window 
-------+-----------
 seeds | sage
 tools | vise
(2 rows)
$ psql -c "select distinct on (cat) cat, item as by_distinct_on from pr order by cat, price desc, item"
  cat  | by_distinct_on 
-------+----------------
 seeds | sage
 tools | vise
(2 rows)
$ psql -c "select cat, (select p2.item from pr p2 where p2.cat = p1.cat order by p2.price desc, p2.item limit 1) as by_subquery from pr p1 group by cat order by cat"
  cat  | by_subquery 
-------+-------------
 seeds | sage
 tools | vise
(2 rows)
```

Three spellings, one answer. `DISTINCT ON` is the shortest and PostgreSQL-only; the window version
is portable and keeps every row if you want the other columns too; the subquery is the one every
engine understands. The next lesson puts their plans side by side, and for the top *three* rather
than the top one the choice starts to matter.

## A moving frame, and lag

Give `first_value` a frame that starts a fixed number of rows back and it becomes a near-twin of
`lag`:

```console runnable
$ psql -c "select id, item, price, first_value(price) over w as fv2, lag(price, 2) over (order by id) as lag2 from pr window w as (order by id rows between 2 preceding and current row) order by id"
 id |  item  | price | fv2 | lag2 
----+--------+-------+-----+------
  1 | hammer |    10 |  10 |     
  2 | saw    |    30 |  10 |     
  3 | drill  |    30 |  10 |   10
  4 | vise   |    70 |  30 |   30
  5 | basil  |     5 |  30 |   30
  6 | mint   |    15 |  70 |   70
  7 | sage   |    40 |   5 |    5
(7 rows)
```

From row 3 on they agree. Rows 1 and 2 are the difference, and it is the whole difference: a frame
is **clipped** at the edge of the partition, so `first_value` falls back on the oldest row there is,
while `lag` has nothing to return and gives null. Clipping or null — pick the one your calculation
can survive, and remember that `lag` has no frame at all, so a frame clause on a window shared with
`lag` changes nothing for it.

An exclusion can reach past the current row in the other direction:

```console runnable
$ psql -c "select item, price, first_value(price) over w as first, first_value(price) over (order by price rows between unbounded preceding and unbounded following exclude current row) as first_other from pr where cat = 'tools' window w as (order by price rows between unbounded preceding and unbounded following) order by price"
  item  | price | first | first_other 
--------+-------+-------+-------------
 hammer |    10 |    10 |          30
 saw    |    30 |    10 |          10
 drill  |    30 |    10 |          10
 vise   |    70 |    10 |          10
(4 rows)
```

`EXCLUDE CURRENT ROW` takes this row out of its own frame, so the cheapest row's `first_other` is
the second cheapest and everyone else's is the cheapest. The frames lesson has the four exclusion
forms measured.

## What it costs

The plan prints the frame, and these functions are the reason to read it:

```console runnable
$ psql -tAq -c "explain (costs off) select item, last_value(price) over (order by price rows between unbounded preceding and unbounded following) from pr"
WindowAgg
  Window: w1 AS (ORDER BY price ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
  ->  Sort
        Sort Key: price
        ->  Seq Scan on pr
```

A default frame is not printed at all, and a descending order shows up on the `Sort Key` rather than
in the `Window:` line, exactly as the ranking lesson found:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS tie CASCADE" \
    -c "CREATE TABLE tie (id int primary key, item text, price int)" \
    -c "INSERT INTO tie VALUES (1,'alpha',70),(2,'omega',70),(3,'mid',30)"
$ psql -tAq -c "explain (costs off) select first_value(item) over (order by price desc) from tie"
WindowAgg
  Window: w1 AS (ORDER BY price)
  ->  Sort
        Sort Key: price DESC
        ->  Seq Scan on tie
```

Now the memory. Twenty thousand rows, the same frame, the same table, one aggregate and one value
function:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, n int)" \
    -c "INSERT INTO big SELECT g, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id rows between unbounded preceding and current row) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select first_value(n) over (order by id rows between unbounded preceding and current row) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
        Storage: Memory  Maximum Storage: 882kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

Identical frames, identical plans, and the storage line is the headline: `17kB` for the running sum
and `882kB` for `first_value`. A sum can forget each row as it adds it; a value function might be
asked for any row of its frame, so the rows have to stay. With the frame opened to the whole
partition it is `882kB` either way:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select last_value(n) over (order by id rows between unbounded preceding and unbounded following) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING)
        Storage: Memory  Maximum Storage: 882kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

That is 44 bytes a row for a two-column table, which is fine at twenty thousand rows and is the
first thing to think about at twenty million. `PARTITION BY` is what keeps it small, because the
tuplestore only ever holds one partition at a time.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" -c "DROP TABLE IF EXISTS tie CASCADE"
```

## Three errors

No arguments at all, and the hint is the generic one for an unmatched function:

```console runnable
$ psql -c "select first_value() over (order by price) from pr"
ERROR:  function first_value() does not exist
LINE 1: select first_value() over (order by price) from pr
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

No `OVER`, and the message is specific — these three cannot be called as plain functions:

```console runnable
$ psql -c "select first_value(price) from pr"
ERROR:  window function first_value requires an OVER clause
LINE 1: select first_value(price) from pr
               ^
```

And `FILTER`, which works on `sum` over a window, is rejected here:

```console runnable
$ psql -c "select first_value(price) filter (where price > 10) over (order by price) from pr"
ERROR:  FILTER is not implemented for non-aggregate window functions
LINE 1: select first_value(price) filter (where price > 10) over (or...
               ^
```

`first_value` is not an aggregate, so there is nothing for `FILTER` to filter. To skip rows, filter
them in the query or move the window into a subquery that has already dropped them.

## The other engines

SQLite has all three, with the same default frame and therefore the same trap:

```console runnable
$ sqlite3 ":memory:" "create table p (item text, price int); insert into p values ('hammer',10),('saw',30),('drill',30),('vise',70); select item, price, first_value(price) over w, last_value(price) over w, nth_value(price,2) over w from p window w as (order by price);"
hammer|10|10|10|
saw|30|10|30|30
drill|30|10|30|30
vise|70|10|70|30
$ sqlite3 ":memory:" "create table p (item text, price int); insert into p values ('hammer',10),('saw',30),('drill',30),('vise',70); select item, last_value(price) over (order by price rows between unbounded preceding and unbounded following) from p;"
hammer|70
saw|70
drill|70
vise|70
```

MySQL too, printing its nulls as the word:

```console runnable
$ mysql learner -N -B -e "drop table if exists p; create table p (item varchar(20), price int); insert into p values ('hammer',10),('saw',30),('drill',30),('vise',70); select item, price, first_value(price) over w, last_value(price) over w, nth_value(price,2) over w from p window w as (order by price); drop table p;"
hammer	10	10	10	NULL
saw	30	10	30	30
drill	30	10	30	30
vise	70	10	70	30
```

MySQL parses the two standard clauses PostgreSQL rejects outright, and then refuses them with a
clearer message:

```console runnable
$ mysql learner -N -B -e "drop table if exists p; create table p (item varchar(20), price int); insert into p values ('hammer',10),('saw',30); select nth_value(price,1) from last over (order by price) from p; drop table p;"
ERROR 1235 (42000) at line 1: This version of MySQL doesn't yet support 'FROM LAST'
$ mysql learner -N -B -e "drop table if exists p; create table p (item varchar(20), price int); insert into p values ('hammer',10),('saw',30); select first_value(price) ignore nulls over (order by price) from p; drop table p;"
ERROR 1235 (42000) at line 1: This version of MySQL doesn't yet support 'IGNORE NULLS'
```

So neither engine gives you `FROM LAST` or `IGNORE NULLS`, and the portable answers are the same in
both: reverse the ORDER BY, and filter the nulls out yourself. [[other-engines]] has the wider
comparison.

```quiz
id: fv-last-default
question: "Why does last_value(price) over (order by price) return each row's own price?"
options:
  - text: "The default frame ends at the current row, so the frame's last row is the current row"
    correct: true
  - text: "last_value ignores the ORDER BY and reads the physical row order"
  - text: "last_value needs a PARTITION BY before it can see the other rows"
  - text: "The column being ordered by cannot also be the one fetched"
explain: "With no frame clause the window gets RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW. first_value is unaffected because the frame still starts at the partition's first row; last_value is wrong on every row but the last. Write ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING."
```

```quiz
id: fv-three-fixes
question: "Which of these does NOT give the dearest price on every row?"
options:
  - text: "last_value(price) over (order by price)"
    correct: true
  - text: "last_value(price) over (order by price rows between unbounded preceding and unbounded following)"
  - text: "first_value(price) over (order by price desc)"
  - text: "max(price) over ()"
explain: "The first has the default frame and returns the current row's price. The other three are the three standard fixes: open the frame, reverse the order and take the first value, or use an aggregate that does not care about order at all."
```

```quiz
id: fv-not-aggregate
question: "A column holds a null in its first row. What does first_value of that column over the full frame return?"
options:
  - text: "Null - it fetches the first row's value, whatever that value is"
    correct: true
  - text: "The first non-null value, like min does"
  - text: "An error, since a value function cannot return null"
  - text: "Null only if every row in the frame is null"
explain: "A value function answers where, not what. Aggregates such as min and max skip nulls; first_value, last_value and nth_value do not. PostgreSQL has no IGNORE NULLS, so the workarounds are an ORDER BY with NULLS LAST or filtering the nulls out first."
```

```quiz
id: fv-nth-bounds
question: "What does nth_value(price, 9) over a frame of four rows return, and what does nth_value(price, 0) do?"
options:
  - text: "Nine returns null; zero raises an error, because counting starts at one"
    correct: true
  - text: "Both return null"
  - text: "Both raise an error"
  - text: "Nine returns the last row; zero returns the first row"
explain: "A position past the end of the frame is simply absent, which is a null. A zero or negative position is not a position at all, and the message says the argument of nth_value must be greater than zero. nth_value(x, 1) is first_value(x)."
```

```quiz
id: fv-from-last
question: "You need the second newest row's value. PostgreSQL rejects nth_value(x, 2) FROM LAST. What is the portable fix?"
options:
  - text: "Reverse the window's ORDER BY and count from the start with nth_value(x, 2)"
    correct: true
  - text: "Use last_value with a frame of two following rows"
  - text: "Use nth_value(x, -2), which counts backwards"
  - text: "Add IGNORE NULLS, which makes the count run from the end"
explain: "FROM LAST is in the SQL standard and in neither PostgreSQL nor MySQL - PostgreSQL does not even parse it, reading from last as a FROM clause. Reversing the order is the standard workaround and works everywhere, including SQLite."
```

```quiz
id: fv-clip-vs-null
question: "first_value(x) over (order by id rows between 2 preceding and current row) against lag(x, 2) over (order by id): where do they differ?"
options:
  - text: "On the first two rows of each partition, where the frame is clipped and first_value returns the oldest row it has while lag returns null"
    correct: true
  - text: "Nowhere - they are two spellings of the same thing"
  - text: "On every row, because a frame counts values and lag counts rows"
  - text: "Only when the ordering column has ties"
explain: "A frame never reaches outside its partition; it is trimmed to what exists. lag has no frame and no row two back, so it gives null or its default. From the third row on the two agree, which is what makes the difference easy to miss in testing."
```

```quiz
id: fv-storage
question: "On the same table and the same frame, a running sum reports 17kB of window storage and first_value reports 882kB. Why?"
options:
  - text: "A sum can discard each row once it is added; a value function may be asked for any row of the frame, so the rows are kept"
    correct: true
  - text: "first_value sorts the partition a second time"
  - text: "The sum's frame was narrower than the value function's"
  - text: "first_value copies the whole table, not just the partition"
explain: "The tuplestore holds one partition at a time, which is why PARTITION BY keeps the figure small. It is the reason to notice a value function over an unpartitioned window on a large table, and the reason a spill to disk shows up in the Storage line as Disk rather than Memory."
```

```mistakes
- mistake: "Writing last_value without a frame clause"
  fix: "The default frame ends at the current row, so it returns the current row. Add ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING, every time."
- mistake: "Assuming first_value needs the same fix"
  fix: "It does not, as long as you want the partition's first row - the default frame already starts there. It needs the fix only when the frame start has been moved."
- mistake: "Reaching for max to get the dearest item rather than the dearest price"
  fix: "An aggregate returns a value from the column it was given. To fetch a different column from that row, use first_value with the ordering reversed, or DISTINCT ON."
- mistake: "Expecting first_value to skip nulls"
  fix: "Value functions have no null handling and PostgreSQL has no IGNORE NULLS. Order with NULLS LAST, or filter the nulls out before the window."
- mistake: "Using nth_value with a zero or a negative position"
  fix: "Positions start at one. Zero is an error; past the end is a null; counting from the end needs the ORDER BY reversed."
- mistake: "Leaving the window's ORDER BY without a tiebreaker when fetching another column"
  fix: "Tied rows are peers under a RANGE frame and interchangeable under a ROWS one, so the value you get is whichever row the sort chose. Add a unique column to the ORDER BY."
- mistake: "Putting FILTER on first_value"
  fix: "FILTER is implemented for aggregates only. Filter in the query, or wrap the rows you want in a subquery and window over that."
- mistake: "Opening the frame to the whole partition on a large unpartitioned window out of habit"
  fix: "A value function keeps every row of the frame in memory. Check the Storage line in an analysed plan, and partition if you can."
```

## Practice

```task
id: fv-default-and-fix
title: "The last_value trap, and three ways out"
goal: |
  In `/home/learner/lab/window/fv`, the setup has created `pr (id, cat, item, price)` - four tools
  with a tie at 30, and three seeds.

  Use `psql -tA -F '|'` for every file, and order the output by price then item.

  1. Write `bug.txt`: `item|price|first|last` for the tools category over a window ordered by price
     with no frame clause. The `last` column will be wrong; that is the point.
  2. Write `fixed.txt`: the same four columns with the frame opened to the whole partition.
  3. Write `three.txt`: `item|by_frame|by_desc|by_max` for the tools category - the dearest price
     three ways, from an opened frame, from a reversed order with the default frame, and from an
     aggregate over an empty OVER.
  4. Write `names.txt`: `item|price|own|dearest_name` for the tools category, where `own` is
     `last_value(item)` over a window ordered by price and item with no frame clause, and
     `dearest_name` is the same call over the whole partition.
folder: /home/learner/lab/window/fv
setup: |
  mkdir -p /home/learner/lab/window/fv
  rm -f /home/learner/lab/window/fv/*.txt
  psql -q -c "DROP TABLE IF EXISTS pr CASCADE" \
    -c "CREATE TABLE pr (id int primary key, cat text, item text, price int)" \
    -c "INSERT INTO pr VALUES (1,'tools','hammer',10),(2,'tools','saw',30),(3,'tools','drill',30),(4,'tools','vise',70),(5,'seeds','basil',5),(6,'seeds','mint',15),(7,'seeds','sage',40)" \
    -c "ANALYZE pr"
hints:
  - "A window with no frame clause gets RANGE BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW."
  - "max(price) over () needs no order at all."
  - "The name of the dearest item cannot come from an aggregate on price."
checks:
  - name: "The default frame returns the current row"
    run: cd /home/learner/lab/window/fv && test -s bug.txt && cat bug.txt
    expect: |
      hammer|10|10|10
      drill|30|10|30
      saw|30|10|30
      vise|70|10|70
  - name: "The opened frame returns the dearest"
    run: cd /home/learner/lab/window/fv && test -s fixed.txt && cat fixed.txt
    expect: |
      hammer|10|10|70
      drill|30|10|70
      saw|30|10|70
      vise|70|10|70
  - name: "Three routes to the same number"
    run: cd /home/learner/lab/window/fv && test -s three.txt && cat three.txt
    expect: |
      hammer|70|70|70
      drill|70|70|70
      saw|70|70|70
      vise|70|70|70
  - name: "Fetching a column an aggregate cannot give you"
    run: cd /home/learner/lab/window/fv && test -s names.txt && cat names.txt
    expect: |
      hammer|10|hammer|vise
      drill|30|drill|vise
      saw|30|saw|vise
      vise|70|vise|vise
solution: |
  cd ~/lab/window/fv
  psql -tA -F '|' -c "select item, price, first_value(price) over w, last_value(price) over w from pr where cat = 'tools' window w as (order by price) order by price, item" > bug.txt
  psql -tA -F '|' -c "select item, price, first_value(price) over w, last_value(price) over w from pr where cat = 'tools' window w as (order by price rows between unbounded preceding and unbounded following) order by price, item" > fixed.txt
  psql -tA -F '|' -c "select item, last_value(price) over (order by price rows between unbounded preceding and unbounded following), first_value(price) over (order by price desc), max(price) over () from pr where cat = 'tools' order by price, item" > three.txt
  psql -tA -F '|' -c "select item, price, last_value(item) over (order by price, item), last_value(item) over (order by price, item rows between unbounded preceding and unbounded following) from pr where cat = 'tools' order by price, item" > names.txt
  cat bug.txt fixed.txt three.txt names.txt
```

```task
id: fv-nth-and-nulls
title: "nth_value, and a column full of nulls"
goal: |
  Still in `/home/learner/lab/window/fv`, with `psql -tA -F '|'`.

  1. Write `second.txt`: `cat|item|price|second_dearest` for every row, where `second_dearest` is
     the name of the second dearest item in that row's category. Order the output by category, then
     price descending, then item, and give the window the same tiebreaker.
  2. Write `running.txt`: `cat|item|price|second_so_far` - the same thing over the default frame, so
     each row sees only the rows down to itself. The dearest row of each category has no answer.
  3. The setup has also created `q (id, v)`, whose first and third rows have a null `v`. Write
     `nulls.txt`: `id|v|fv|lv|mn` over the whole partition ordered by id, where `fv` and `lv` are
     the first and last values of `v` and `mn` is the minimum.
  4. Write `nonnull.txt`: `id|v|first_non_null`, where the window's own order puts the nulls last so
     that the first value of the frame is the smallest real number.
folder: /home/learner/lab/window/fv
setup: |
  mkdir -p /home/learner/lab/window/fv
  rm -f /home/learner/lab/window/fv/second.txt /home/learner/lab/window/fv/running.txt /home/learner/lab/window/fv/nulls.txt /home/learner/lab/window/fv/nonnull.txt
  psql -q -c "DROP TABLE IF EXISTS pr CASCADE" \
    -c "CREATE TABLE pr (id int primary key, cat text, item text, price int)" \
    -c "INSERT INTO pr VALUES (1,'tools','hammer',10),(2,'tools','saw',30),(3,'tools','drill',30),(4,'tools','vise',70),(5,'seeds','basil',5),(6,'seeds','mint',15),(7,'seeds','sage',40)" \
    -c "DROP TABLE IF EXISTS q CASCADE" \
    -c "CREATE TABLE q (id int primary key, v int)" \
    -c "INSERT INTO q VALUES (1,NULL),(2,20),(3,NULL),(4,40)" \
    -c "ANALYZE pr"
hints:
  - "Second dearest means ordering by price descending and taking position 2."
  - "A frame too short for the position asked for yields a null, not an error."
  - "An aggregate skips nulls; a value function does not."
checks:
  - name: "The second dearest per category"
    run: cd /home/learner/lab/window/fv && test -s second.txt && cat second.txt
    expect: |
      seeds|sage|40|mint
      seeds|mint|15|mint
      seeds|basil|5|mint
      tools|vise|70|drill
      tools|drill|30|drill
      tools|saw|30|drill
      tools|hammer|10|drill
  - name: "The second dearest so far"
    run: cd /home/learner/lab/window/fv && test -s running.txt && cat running.txt
    expect: |
      seeds|sage|40|
      seeds|mint|15|mint
      seeds|basil|5|mint
      tools|vise|70|
      tools|drill|30|drill
      tools|saw|30|drill
      tools|hammer|10|drill
  - name: "A value function fetches the null"
    run: cd /home/learner/lab/window/fv && test -s nulls.txt && cat nulls.txt
    expect: |
      1|||40|20
      2|20||40|20
      3|||40|20
      4|40||40|20
  - name: "Nulls last gives the first real value"
    run: cd /home/learner/lab/window/fv && test -s nonnull.txt && cat nonnull.txt
    expect: |
      1||20
      2|20|20
      3||20
      4|40|20
solution: |
  cd ~/lab/window/fv
  psql -tA -F '|' -c "select cat, item, price, nth_value(item, 2) over w from pr window w as (partition by cat order by price desc, item rows between unbounded preceding and unbounded following) order by cat, price desc, item" > second.txt
  psql -tA -F '|' -c "select cat, item, price, nth_value(item, 2) over (partition by cat order by price desc, item) from pr order by cat, price desc, item" > running.txt
  psql -tA -F '|' -c "select id, v, first_value(v) over w, last_value(v) over w, min(v) over w from q window w as (order by id rows between unbounded preceding and unbounded following) order by id" > nulls.txt
  psql -tA -F '|' -c "select id, v, first_value(v) over (order by v nulls last rows between unbounded preceding and unbounded following) from q order by id" > nonnull.txt
  cat second.txt running.txt nulls.txt nonnull.txt
```

```task
id: fv-group-and-reach
title: "Group facts on every row, and a frame that clips"
goal: |
  Still in `/home/learner/lab/window/fv`, with `psql -tA -F '|'`.

  1. Write `spread.txt`: `cat|item|price|cheapest|dearest|spread` for every row, ordered by category
     then price then item - the names of that category's cheapest and dearest items, and the
     difference between their prices.
  2. Write `distance.txt`: `cat|item|price|over_cheapest|under_dearest` in the same order - how far
     this price is above its category's cheapest and below its dearest. The second figure is zero
     or negative.
  3. Write `dearest.txt`: `cat|item`, one line per category, the dearest item, using a window
     function and a DISTINCT to collapse the duplicates.
  4. Write `agree.txt`: a single number - how many categories the window version and a correlated
     subquery version disagree about. It is zero. Use IS DISTINCT FROM for the comparison.
  5. Write `reach.txt`: `id|item|fv2|lag2` over the whole table ordered by id, where `fv2` is the
     first value of a frame reaching two rows back and `lag2` is the value two rows back. They
     differ on the first two rows.
folder: /home/learner/lab/window/fv
setup: |
  mkdir -p /home/learner/lab/window/fv
  rm -f /home/learner/lab/window/fv/spread.txt /home/learner/lab/window/fv/distance.txt /home/learner/lab/window/fv/dearest.txt /home/learner/lab/window/fv/agree.txt /home/learner/lab/window/fv/reach.txt
  psql -q -c "DROP TABLE IF EXISTS pr CASCADE" \
    -c "CREATE TABLE pr (id int primary key, cat text, item text, price int)" \
    -c "INSERT INTO pr VALUES (1,'tools','hammer',10),(2,'tools','saw',30),(3,'tools','drill',30),(4,'tools','vise',70),(5,'seeds','basil',5),(6,'seeds','mint',15),(7,'seeds','sage',40)" \
    -c "ANALYZE pr"
hints:
  - "One named window can serve both ends of the partition."
  - "A window runs before DISTINCT, so the duplicates it makes are collapsed afterwards."
  - "A frame is clipped at the partition edge; lag has no frame and returns null there."
checks:
  - name: "The ends of each category on every row"
    run: cd /home/learner/lab/window/fv && test -s spread.txt && cat spread.txt
    expect: |
      seeds|basil|5|basil|sage|35
      seeds|mint|15|basil|sage|35
      seeds|sage|40|basil|sage|35
      tools|hammer|10|hammer|vise|60
      tools|drill|30|hammer|vise|60
      tools|saw|30|hammer|vise|60
      tools|vise|70|hammer|vise|60
  - name: "The distance to each end"
    run: cd /home/learner/lab/window/fv && test -s distance.txt && cat distance.txt
    expect: |
      seeds|basil|5|0|-35
      seeds|mint|15|10|-25
      seeds|sage|40|35|0
      tools|hammer|10|0|-60
      tools|drill|30|20|-40
      tools|saw|30|20|-40
      tools|vise|70|60|0
  - name: "One row per category"
    run: cd /home/learner/lab/window/fv && test -s dearest.txt && cat dearest.txt
    expect: |
      seeds|sage
      tools|vise
  - name: "The two spellings agree"
    run: cd /home/learner/lab/window/fv && test -s agree.txt && cat agree.txt
    expect: |
      0
  - name: "A clipped frame against a null"
    run: cd /home/learner/lab/window/fv && test -s reach.txt && cat reach.txt
    expect: |
      1|hammer|10|
      2|saw|10|
      3|drill|10|10
      4|vise|30|30
      5|basil|30|30
      6|mint|70|70
      7|sage|5|5
solution: |
  cd ~/lab/window/fv
  psql -tA -F '|' -c "select cat, item, price, first_value(item) over w, last_value(item) over w, last_value(price) over w - first_value(price) over w from pr window w as (partition by cat order by price, item rows between unbounded preceding and unbounded following) order by cat, price, item" > spread.txt
  psql -tA -F '|' -c "select cat, item, price, price - first_value(price) over w, price - last_value(price) over w from pr window w as (partition by cat order by price, item rows between unbounded preceding and unbounded following) order by cat, price, item" > distance.txt
  psql -tA -F '|' -c "select distinct cat, first_value(item) over w from pr window w as (partition by cat order by price desc, item rows between unbounded preceding and unbounded following) order by cat" > dearest.txt
  psql -tA -c "select count(*) from (select distinct cat, first_value(item) over (partition by cat order by price desc, item rows between unbounded preceding and unbounded following) as a from pr) w join (select cat, (select p2.item from pr p2 where p2.cat = p1.cat order by p2.price desc, p2.item limit 1) as b from pr p1 group by cat) s on s.cat = w.cat where w.a is distinct from s.b" > agree.txt
  psql -tA -F '|' -c "select id, item, first_value(price) over (order by id rows between 2 preceding and current row), lag(price, 2) over (order by id) from pr order by id" > reach.txt
  cat spread.txt distance.txt dearest.txt agree.txt reach.txt
```
