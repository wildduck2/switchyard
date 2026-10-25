---
id: the-over-clause
title: "The OVER clause"
summary: "Turning an aggregate into a window function by adding OVER (), how that differs from GROUP BY, where in the statement the window runs and why WHERE and HAVING refuse it, the null and the empty-set cases, FILTER beside a window aggregate, the four places a window function is not allowed, and the WindowAgg node the plan shows."
minutes: 25
objectives:
  - Add an aggregate over every row of a result with OVER ()
  - Explain how a window differs from a GROUP BY that collapses rows
  - Place the window in the order a statement is evaluated, and read the refusals from WHERE and HAVING
  - Filter on a window result through a subquery or a CTE
  - Predict what a window aggregate does with nulls and with no rows at all
  - Name the four clauses a window function may not appear in
  - Recognise the WindowAgg node and the window it names
sources:
  - title: "PostgreSQL window functions tutorial"
    url: https://www.postgresql.org/docs/18/tutorial-window.html
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
resources:
  - title: "PostgreSQL SELECT, WINDOW clause"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-WINDOW
    kind: reference
  - title: "PostgreSQL window function processing"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-WINDOW
    kind: reference
---

An aggregate answers a question about a group of rows and gives you one row back. `sum(amount)`
over a six-row table is a single number, and the six rows are gone. That is the whole point of
`GROUP BY`, and it is the problem whenever you want the total *and* the rows.

A window function keeps the rows. You write the same aggregate, add the word `OVER` and a pair of
parentheses, and every row comes back with the aggregate computed over a set of rows around it —
its *window*. `OVER ()`, with nothing inside the parentheses, says the window is the whole result
set, so every row gets the same total sitting beside it.

That is the smallest window function there is, and it already shows the three things that confuse
people later: a window function is computed *after* `WHERE`, it is computed *before* `ORDER BY` and
`LIMIT`, and it may not appear in a clause that runs before it. This lesson is only `OVER ()`. The
rest of the module fills the parentheses in.

## One total, every row

The fixture is six sales across three regions. One of them has no amount recorded, which matters
later.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int primary key, region text, rep text, amount numeric(8,2))" \
    -c "INSERT INTO sale VALUES (1,'north','ana',120.00),(2,'north','bo',80.00),(3,'south','cy',200.00),(4,'south','ana',50.00),(5,'east','bo',150.00),(6,'east','cy',null)" \
    -c "ANALYZE sale"
$ psql -c "select * from sale order by id"
 id | region | rep | amount 
----+--------+-----+--------
  1 | north  | ana | 120.00
  2 | north  | bo  |  80.00
  3 | south  | cy  | 200.00
  4 | south  | ana |  50.00
  5 | east   | bo  | 150.00
  6 | east   | cy  |       
(6 rows)
```

Six rows. The `amount` of row 6 is empty, which is how `psql` prints a null.

Now the aggregate on its own:

```console runnable
$ psql -c "select sum(amount) from sale"
  sum   
--------
 600.00
(1 row)
```

One row, one number: `600.00`, which is `120 + 80 + 200 + 50 + 150` — the null contributes nothing.
The six rows are not in the result at all.

Add `OVER ()` to exactly the same aggregate:

```console runnable
$ psql -c "select id, rep, amount, sum(amount) over () as total from sale order by id"
 id | rep | amount | total  
----+-----+--------+--------
  1 | ana | 120.00 | 600.00
  2 | bo  |  80.00 | 600.00
  3 | cy  | 200.00 | 600.00
  4 | ana |  50.00 | 600.00
  5 | bo  | 150.00 | 600.00
  6 | cy  |        | 600.00
(6 rows)
```

Six rows, each with its own `id`, `rep` and `amount`, and each with the same `600.00` in `total`.
Nothing was grouped and nothing was collapsed. The empty parentheses after `OVER` are not an
oversight: they say *the window is every row of this result*, so the sum is the same for all six.

There is no `GROUP BY` in that statement, and there could not be. `sum(amount) over ()` is not an
aggregate call as far as the rest of the query is concerned — it is a window function call, and it
puts no restriction at all on the other columns in the select list.

## What GROUP BY does instead

`GROUP BY region` answers a different question, and the shape of the answer is different:

```console runnable
$ psql -c "select region, sum(amount) from sale group by region order by region"
 region |  sum   
--------+--------
 east   | 150.00
 north  | 200.00
 south  | 250.00
(3 rows)
```

Three rows for three regions, and `id`, `rep` and `amount` are no longer available — asking for
them is the familiar error about a column having to appear in the `GROUP BY` clause. Grouping trades
rows for summaries.

The window version trades nothing. Here it is with the row count beside the total:

```console runnable
$ psql -c "select id, region, amount, sum(amount) over () as total, count(*) over () as rows from sale order by id"
 id | region | amount | total  | rows 
----+--------+--------+--------+------
  1 | north  | 120.00 | 600.00 |    6
  2 | north  |  80.00 | 600.00 |    6
  3 | south  | 200.00 | 600.00 |    6
  4 | south  |  50.00 | 600.00 |    6
  5 | east   | 150.00 | 600.00 |    6
  6 | east   |        | 600.00 |    6
(6 rows)
```

`count(*) over ()` is `6` on every row: the number of rows the window covers. Two window functions
over the same window cost one pass, which the plan section shows.

The two tools are not alternatives. `GROUP BY` is for *fewer rows*; a window is for *more columns*.
The module on [[grouping-and-aggregates]] is about the first; this one is about the second, and the
section further down shows them working together in one statement.

## Share of the total

Once the total sits in the same row as the amount, arithmetic between them is ordinary arithmetic:

```console runnable
$ psql -c "select id, amount, round(100 * amount / sum(amount) over (), 1) as pct from sale order by id"
 id | amount | pct  
----+--------+------
  1 | 120.00 | 20.0
  2 |  80.00 | 13.3
  3 | 200.00 | 33.3
  4 |  50.00 |  8.3
  5 | 150.00 | 25.0
  6 |        |     
(6 rows)
```

Each `pct` is that row's share of `600.00`, rounded to one decimal: `120/600` is `20.0`, `80/600`
is `13.3`, and the four percentages of the rows that have an amount add up to a hundred. Row 6 has
no amount, so `null / 600` is null and `round` of null is null — the column is empty, not zero.

This is the shape people reach for window functions for in the first place. Without one you need
the total twice: once in a subquery for the division and once more if you also want to show it. With
`OVER ()` the server computes it once and hands it to every row.

## Nulls, and the three counts

A window aggregate treats nulls exactly as the plain aggregate does, because it *is* the plain
aggregate with a different scope:

```console runnable
$ psql -c "select count(*) over () as rows, count(amount) over () as with_amount, avg(amount) over () as mean from sale limit 1"
 rows | with_amount |         mean         
------+-------------+----------------------
    6 |           5 | 120.0000000000000000
(1 row)
```

`count(*) over ()` counts rows and says `6`. `count(amount) over ()` counts non-null amounts and
says `5`. `avg(amount) over ()` divides the `600.00` by those five rows, not by six, and gives
`120.0000000000000000` — the long tail of zeros is `numeric` division, not a window artefact.
`round(avg(amount) over (), 2)` gives the `120.00` you probably want:

```console runnable
$ psql -c "select id, amount, round(avg(amount) over (), 2) as mean from sale order by id"
 id | amount |  mean  
----+--------+--------
  1 | 120.00 | 120.00
  2 |  80.00 | 120.00
  3 | 200.00 | 120.00
  4 |  50.00 | 120.00
  5 | 150.00 | 120.00
  6 |        | 120.00
(6 rows)
```

Note the `limit 1` in the first of those two queries. Every row carries the same three numbers, so
one row is enough to read them — and `LIMIT` does not change them, which is the subject of the next
section.

## Where the window runs in the statement

A statement is evaluated in a fixed order, and a window function sits at one specific point in it:
after `FROM`, `WHERE`, `GROUP BY` and `HAVING` have decided which rows exist, and before `DISTINCT`,
`ORDER BY`, `LIMIT` and `OFFSET` decide which of those rows you see and in what order.

Everything surprising about `OVER ()` follows from that one sentence.

`WHERE` runs first, so the window only ever sees the rows that survived it:

```console runnable
$ psql -c "select id, amount, sum(amount) over () as total from sale where region = 'north' order by id"
 id | amount | total  
----+--------+--------
  1 | 120.00 | 200.00
  2 |  80.00 | 200.00
(2 rows)
```

The total is `200.00`, not `600.00`. The window is *the result set*, and the result set is two rows
by the time the window function runs. If you wanted the share of the company-wide total for the
north rows only, the filter has to happen somewhere else — in a subquery under the window, or after
it.

Because `WHERE` runs first, it cannot see the window result, and saying so is an error rather than
a silent zero:

```console runnable
$ psql -c "select id, amount from sale where sum(amount) over () > 100"
ERROR:  window functions are not allowed in WHERE
LINE 1: select id, amount from sale where sum(amount) over () > 100
                                          ^
```

`HAVING` runs before the window too, and refuses in the same words:

```console runnable
$ psql -c "select region from sale group by region having sum(amount) over () > 1"
ERROR:  window functions are not allowed in HAVING
LINE 1: select region from sale group by region having sum(amount) o...
                                                       ^
```

The fix for both is to compute the window in an inner query and filter the outer one. A subquery in
`FROM` does it:

```console runnable
$ psql -c "select id, amount from (select id, amount, sum(amount) over () as total from sale) s where total > 100 order by id limit 3"
 id | amount 
----+--------
  1 | 120.00
  2 |  80.00
  3 | 200.00
(3 rows)
```

The inner query computes `total` for all six rows; the outer `WHERE` then tests it. A `WITH` clause
from [[subqueries-ctes-and-sets]] reads better when the inner query is long, and plans the same way
when it is referenced once.

`ORDER BY` runs after the window, so a window result is a perfectly good sort key:

```console runnable
$ psql -c "select id, amount, amount - avg(amount) over () as diff from sale order by diff nulls last"
 id | amount |         diff         
----+--------+----------------------
  4 |  50.00 | -70.0000000000000000
  2 |  80.00 | -40.0000000000000000
  1 | 120.00 |   0.0000000000000000
  5 | 150.00 |  30.0000000000000000
  3 | 200.00 |  80.0000000000000000
  6 |        |                     
(6 rows)
```

Each `diff` is the row's distance from the mean of `120`: row 4 is `70` below it, row 3 is `80`
above it, row 1 sits exactly on it. Row 6 has no amount, so its `diff` is null and `nulls last`
puts it at the bottom.

`DISTINCT` also runs after the window, which is occasionally useful and occasionally a trap:

```console runnable
$ psql -c "select distinct region, sum(amount) over () as total from sale order by region"
 region | total  
--------+--------
 east   | 600.00
 north  | 600.00
 south  | 600.00
(3 rows)
```

Three rows out of six, because the six `(region, total)` pairs contain three distinct values. The
window still summed all six rows — `600.00`, not a per-region number. `DISTINCT` removed rows the
window had already seen.

`LIMIT` is last of all, so it cannot change a window result either:

```console runnable
$ psql -c "select id, sum(amount) over () as total from sale order by id limit 2"
 id | total  
----+--------
  1 | 600.00
  2 | 600.00
(2 rows)
```

Two rows shown, `600.00` on both. The window summed all six and then two of the six were printed.
This is the one people get wrong in the other direction: a `LIMIT 10` on a page of results does not
make the `OVER ()` total a total of ten rows.

## A window over a grouped query

`GROUP BY` and a window are not exclusive. The window runs *after* the grouping, so its input is
the grouped rows, and it can aggregate the aggregates:

```console runnable
$ psql -c "select region, sum(amount) as region_total, sum(sum(amount)) over () as all_regions from sale group by region order by region"
 region | region_total | all_regions 
--------+--------------+-------------
 east   |       150.00 |      600.00
 north  |       200.00 |      600.00
 south  |       250.00 |      600.00
(3 rows)
```

`sum(sum(amount)) over ()` is the one piece of syntax in this lesson worth reading twice. The inner
`sum(amount)` is an ordinary aggregate, evaluated per group — it is the same `150.00`, `200.00`,
`250.00` as the column beside it. The outer `sum(…) over ()` is a window function whose window is
the three grouped rows, so it adds those three subtotals and gives `600.00` on every one of them.
It is not a nested window function, and it is not an aggregate of an aggregate: it is a window
function whose *argument* happens to be an aggregate.

Because the window runs after the grouping, its argument obeys the grouping rules like any other
expression at that level. A bare column does not:

```console runnable
$ psql -c "select region, sum(amount) over () from sale group by region"
ERROR:  column "sale.amount" must appear in the GROUP BY clause or be used in an aggregate function
LINE 1: select region, sum(amount) over () from sale group by region
                           ^
```

Read the error carefully: it is not complaining about the window. It is complaining that `amount`,
inside the window function's argument, is neither grouped nor aggregated — exactly what it would
say about a bare `amount` in the select list. Wrapping it in an aggregate, as above, is the fix.

## Two empty cases worth knowing

A plain aggregate over zero rows still returns one row:

```console runnable
$ psql -c "select sum(amount), count(*) from sale where region = 'west'"
 sum | count 
-----+-------
     |     0
(1 row)
```

There is no `west` region, so the sum is null and the count is `0` — but there is a row, because an
aggregate with no `GROUP BY` always produces exactly one.

The window version produces nothing at all:

```console runnable
$ psql -c "select id, sum(amount) over () as total from sale where region = 'west'"
 id | total 
----+-------
(0 rows)
```

Zero rows in, zero rows out. A window function decorates rows; with no rows to decorate there is
nothing to return. This is the difference that breaks a dashboard query the day its filter matches
nothing: the aggregate version shows a null, the window version shows an empty table.

The other end of the scale is a one-row window:

```console runnable
$ psql -c "select sum(amount) over () from sale where id = 3"
  sum   
--------
 200.00
(1 row)
```

One row, and the window over it sums that one row. Nothing special happens; it is only worth seeing
so that the `(0 rows)` above does not look like an off-by-one.

## FILTER beside a window aggregate

The `FILTER` clause from [[grouping-and-aggregates]] works on a window aggregate too, and it goes
before `OVER`:

```console runnable
$ psql -c "select id, amount, count(*) filter (where amount > 100) over () as big from sale order by id"
 id | amount | big 
----+--------+-----
  1 | 120.00 |   3
  2 |  80.00 |   3
  3 | 200.00 |   3
  4 |  50.00 |   3
  5 | 150.00 |   3
  6 |        |   3
(6 rows)
```

`big` is `3` on every row: rows 1, 3 and 5 have an amount over `100`. Note what `FILTER` did and did
not do. It restricted which rows the *aggregate* counted; it did not remove any row from the
result, and it did not remove them from the window either — a second window aggregate in the same
query would still see all six. That is the difference between `FILTER` and `WHERE`, and the reason
`FILTER` is allowed here at all.

`DISTINCT` inside a window aggregate, on the other hand, is not implemented:

```console runnable
$ psql -c "select id, rep, count(distinct rep) over () as reps from sale"
ERROR:  DISTINCT is not implemented for window functions
LINE 1: select id, rep, count(distinct rep) over () as reps from sal...
                        ^
```

The workaround is to count the distinct values in a subquery, or to count them with a plain
aggregate in a `WITH` clause and join the single number back.

## The four places a window function may not go

`WHERE` and `HAVING` refuse because they run first. Two more clauses refuse for the same reason — a
row is being written, not read:

```console runnable
$ psql -c "update sale set amount = amount where id = 1 returning id, sum(amount) over ()"
ERROR:  window functions are not allowed in RETURNING
LINE 1: ...le set amount = amount where id = 1 returning id, sum(amount...
                                                             ^
$ psql -c "update sale set amount = sum(amount) over () where id = 1"
ERROR:  window functions are not allowed in UPDATE
LINE 1: update sale set amount = sum(amount) over () where id = 1
                                 ^
```

So `WHERE`, `HAVING`, `RETURNING` and the `SET` list of an `UPDATE`. What is left is the select list
and `ORDER BY`, which is where every window function in this module appears. To write a window
result into a table, compute it in a subquery or a CTE and update from that.

Two more refusals come from the shape of the call rather than its position. A window function may
not be nested inside another:

```console runnable
$ psql -c "select sum(sum(amount) over ()) over () from sale"
ERROR:  window function calls cannot be nested
LINE 1: select sum(sum(amount) over ()) over () from sale
                   ^
```

And it may not appear inside an aggregate's argument, which is the mirror image of the legal
`sum(sum(amount)) over ()` from earlier:

```console runnable
$ psql -c "select sum(sum(amount) over ()) from sale"
ERROR:  aggregate function calls cannot contain window function calls
LINE 1: select sum(sum(amount) over ()) from sale
                   ^
```

An aggregate inside a window is fine; a window inside an aggregate is not. The order is the reason:
aggregates are computed before windows, so by the time the window runs the aggregate is long
finished, and asking for the opposite is asking the server to run the two stages backwards.

Finally, the alias you give a window function is not available to the rest of the same select list:

```console runnable
$ psql -c "select sum(amount) over () as total, total / 2 from sale limit 1"
ERROR:  column "total" does not exist
LINE 1: select sum(amount) over () as total, total / 2 from sale lim...
                                             ^
```

That is not a window rule — it is true of any output name in any select list — but it bites here
more than elsewhere, because a window expression is long enough that you really want to name it
once. The fix is the same subquery or CTE as before.

## The syntax, exactly

`OVER` needs either parentheses or the name of a window. Nothing else parses:

```console runnable
$ psql -c "select id, sum(amount) over from sale"
ERROR:  syntax error at or near "from"
LINE 1: select id, sum(amount) over from sale
                                    ^
$ psql -c "select id, sum(amount) over all from sale"
ERROR:  syntax error at or near "all"
LINE 1: select id, sum(amount) over all from sale
                                    ^
```

The named form puts the definition in a `WINDOW` clause after `HAVING` and refers to it by name:

```console runnable
$ psql -c "select id, sum(amount) over w as total from sale window w as () order by id limit 2"
 id | total  
----+--------
  1 | 600.00
  2 | 600.00
(2 rows)
```

`window w as ()` defines an empty window called `w`, and `over w` uses it. With one window function
that is pure typing; with five of them over the same window it is the difference between a
statement you can read and one you cannot, and the last lesson of this module is about exactly that.

## The plan

`explain` shows a window as its own node:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(amount) over () from sale"
WindowAgg
  Window: w1 AS ()
  ->  Seq Scan on sale
```

`WindowAgg` is the node that computes window functions. The `Window:` line names the window it is
computing — `w1` is a name the planner made up, and `AS ()` is the definition you wrote. The scan
below it produces the rows; `WindowAgg` passes each one through, adding the columns.

With `analyze` it reports what it had to keep:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select id, sum(amount) over () from sale"
WindowAgg (actual rows=6.00 loops=1)
  Window: w1 AS ()
  Storage: Memory  Maximum Storage: 17kB
  ->  Seq Scan on sale (actual rows=6.00 loops=1)
```

Six rows in, six rows out — a window node never changes the row count. The `Storage` line is the
tuplestore `WindowAgg` uses to hold the rows of the current window while it computes over them:
`Memory` with a `Maximum Storage` of `17kB` here, and `Disk` with a larger figure once a window
outgrows `work_mem`. For `OVER ()` the window is the whole result, so that store holds everything —
which is worth remembering before putting `OVER ()` on a query that returns a million rows.

Two window functions over the *same* window share the node:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(amount) over (), avg(amount) over () from sale"
WindowAgg
  Window: w1 AS ()
  ->  Seq Scan on sale
```

One `WindowAgg`, one pass, both columns. Two *different* windows cannot share, and the plan stacks
them:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(amount) over (), sum(amount) over (order by id) from sale"
WindowAgg
  Window: w2 AS ()
  ->  WindowAgg
        Window: w1 AS (ORDER BY id)
        ->  Sort
              Sort Key: id
              ->  Seq Scan on sale
```

Two `WindowAgg` nodes, and a `Sort` under the lower one because that window has an `ORDER BY` and
the rows have to arrive in that order. Counting the `WindowAgg` nodes in a plan is the quickest way
to see how many distinct windows a statement really has — the next lesson is about what goes in
those parentheses, and [[explain-and-the-planner]] about reading the rest of the plan.

Sorting by a window result adds a sort *above* the window, since the values do not exist until it
has run:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(amount) over () as total from sale order by total, id"
Sort
  Sort Key: (sum(amount) OVER w1), id
  ->  WindowAgg
        Window: w1 AS ()
        ->  Seq Scan on sale
```

The `Sort Key` even spells the expression back as `sum(amount) OVER w1`, naming the planner's
window. That is the evaluation order of the statement, drawn as a tree: scan, window, sort.

## The other engines

Window functions are in the SQL standard and all three engines here have them. SQLite grew them in
3.25, MySQL in 8.0, and the simplest form is spelled the same everywhere:

```console runnable
$ sqlite3 ":memory:" "create table s (id int, amount int); insert into s values (1,10),(2,20),(3,30); select id, amount, sum(amount) over () from s;"
1|10|60
2|20|60
3|30|60
$ mysql learner -N -B -e "drop table if exists s; create table s (id int, amount int); insert into s values (1,10),(2,20),(3,30); select id, amount, sum(amount) over () from s; drop table s;"
1	10	60
2	20	60
3	30	60
```

Same three rows, same total on each. The differences start further in — frame syntax, which
functions exist, and what happens with `RANGE` — and [[other-engines]] collects them. For `OVER ()`
there is nothing to port.

```quiz
id: ov-what-over-does
question: "What does adding OVER () to sum(amount) change?"
options:
  - text: "Every row of the result comes back, each with the sum over all of those rows beside it"
    correct: true
  - text: "The result is grouped by every column in the select list"
  - text: "The sum is computed faster, over the same single output row"
  - text: "Nothing — OVER () is optional syntax for the same aggregate"
explain: "The aggregate collapses the rows; the window function keeps them. OVER () says the window is the whole result set, so the same total appears on every row."
```

```quiz
id: ov-where-refusal
question: "Why does PostgreSQL refuse a window function in WHERE?"
options:
  - text: "WHERE decides which rows exist, and the window is computed afterwards over the rows that survived"
    correct: true
  - text: "Because a window function has no value until ORDER BY has run"
  - text: "Because WHERE may only contain columns, not function calls"
  - text: "It does not refuse — it silently evaluates the window over the whole table"
explain: "A window function would have to know the result set to be computed, and WHERE is what decides the result set. Compute it in a subquery or a CTE and filter outside."
```

```quiz
id: ov-after-where
question: "A query filters to one region of a six-row table and selects sum(amount) over (). What total does it show?"
options:
  - text: "The total of the rows that passed the filter"
    correct: true
  - text: "The total of all six rows, since OVER () means the whole table"
  - text: "Null, because the filter removed rows the window needed"
  - text: "One total per region"
explain: "The window is the result set, and WHERE has already shrunk it. OVER () never looks at rows the statement has discarded."
```

```quiz
id: ov-limit-after
question: "A query ends with ORDER BY id LIMIT 2 and selects count(*) over () from a six-row table. What does the count say?"
options:
  - text: "6, because LIMIT runs after the window"
    correct: true
  - text: "2, because only two rows are returned"
  - text: "2 on the first row and 6 on the second"
  - text: "It is an error to combine LIMIT with a window function"
explain: "LIMIT is the last step of the statement. The window had already counted all six rows by the time two of them were printed — which is why a page count needs its own subquery."
```

```quiz
id: ov-empty-result
question: "A window query filters to a value that matches no rows. What comes back?"
options:
  - text: "No rows at all, unlike a plain aggregate, which still returns one row with a null sum"
    correct: true
  - text: "One row, with a null in the window column"
  - text: "One row, with zero in the window column"
  - text: "An error about an empty window"
explain: "A window function decorates rows. With no rows there is nothing to decorate, so the result is empty — while sum(amount) with no GROUP BY always returns exactly one row."
```

```quiz
id: ov-grouped-window
question: "What does sum(sum(amount)) over () compute in a query that groups by region?"
options:
  - text: "The sum of the per-region subtotals, repeated on every grouped row"
    correct: true
  - text: "Nothing — a window function may not be used with GROUP BY"
  - text: "The same per-region subtotal as the inner sum"
  - text: "An error, because window function calls cannot be nested"
explain: "The window runs after the grouping, so its input is the three grouped rows and its argument is the ordinary aggregate computed for each one. A window inside an aggregate is the illegal direction, not this one."
```

```quiz
id: ov-plan-node
question: "What does the Window line under a WindowAgg node tell you?"
options:
  - text: "The planner's name for the window and the definition it was given, so two WindowAgg nodes mean two distinct windows"
    correct: true
  - text: "How many rows the window covered"
  - text: "Whether the window spilled to disk"
  - text: "The name of the WINDOW clause in the query, which is required for the plan to show it"
explain: "The name like w1 is the planner's; the part after AS is what you wrote. The Storage line is what reports memory or disk, and window names appear in the plan whether or not you wrote a WINDOW clause."
```

```mistakes
- mistake: "Expecting OVER () to ignore the WHERE clause"
  fix: "The window is the result set after filtering. For a total over everything, compute it in a subquery or CTE that is not filtered, and join or cross join it in."
- mistake: "Filtering on a window result in WHERE or HAVING"
  fix: "Both run before the window and both refuse with an error naming the clause. Put the window in an inner query and filter the outer one."
- mistake: "Assuming LIMIT shrinks the window"
  fix: "LIMIT is the last step. count(*) over () on a limited page still counts the whole filtered result, which is usually what a page-count query wants but never what people expect the first time."
- mistake: "Reusing the window function's alias elsewhere in the same select list"
  fix: "Output names do not exist until the select list is finished. Wrap the query and use the alias in the outer one."
- mistake: "Writing a window function inside an aggregate"
  fix: "Only the other direction is legal. sum(sum(amount)) over () aggregates then windows; sum(sum(amount) over ()) asks for the stages in the wrong order and is rejected."
- mistake: "Putting a window function in RETURNING or in an UPDATE SET list"
  fix: "Both are refused. Compute the values in a CTE or subquery that selects, then UPDATE ... FROM that."
- mistake: "Treating an empty window result as a zero"
  fix: "A plain aggregate over no rows gives one row with a null; a window over no rows gives no rows. Decide which of the two your caller is expecting before the filter matches nothing in production."
- mistake: "Putting OVER () on a query that returns a very large result"
  fix: "The WindowAgg tuplestore holds the whole window. The Storage line in an analysed plan says Memory or Disk and how much, and for OVER () the window is everything the query returned."
```

## Practice

```task
id: ov-total-beside-every-row
title: "One total, every row, and the share of it"
goal: |
  In `/home/learner/lab/window/ov`, the setup has created `sale (id, region, rep, amount)` with six
  rows, one of which has no amount.

  1. Write `total.txt`: `id|amount|total` for every row in id order, where `total` is the sum of all
     six amounts, computed with a window function rather than a subquery.
  2. Write `pct.txt`: `id|pct` for every row in id order, where `pct` is that row's percentage of
     the total rounded to one decimal. The row with no amount has an empty `pct`.
  3. Write `counts.txt`: one line, `rows|with_amount|mean` — the number of rows the window covers,
     the number of them with an amount, and the average amount rounded to two decimals.
  4. Write `collapsed.txt`: `region|sum` for the same table grouped by region, in region order, to
     show what the window version did not do.
folder: /home/learner/lab/window/ov
setup: |
  mkdir -p /home/learner/lab/window/ov
  rm -f /home/learner/lab/window/ov/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int primary key, region text, rep text, amount numeric(8,2))" \
    -c "INSERT INTO sale VALUES (1,'north','ana',120.00),(2,'north','bo',80.00),(3,'south','cy',200.00),(4,'south','ana',50.00),(5,'east','bo',150.00),(6,'east','cy',null)" \
    -c "ANALYZE sale"
hints:
  - "OVER () with nothing in the parentheses makes the window the whole result set."
  - "round(100 * amount / sum(amount) over (), 1) gives the share; null divided by anything is null."
  - "count(*) counts rows and count(amount) counts non-null amounts; both take OVER ()."
checks:
  - name: "The total beside every row"
    run: cd /home/learner/lab/window/ov && test -s total.txt && cat total.txt
    expect: |
      1|120.00|600.00
      2|80.00|600.00
      3|200.00|600.00
      4|50.00|600.00
      5|150.00|600.00
      6||600.00
  - name: "Each row's share of it"
    run: cd /home/learner/lab/window/ov && test -s pct.txt && cat pct.txt
    expect: |
      1|20.0
      2|13.3
      3|33.3
      4|8.3
      5|25.0
      6|
  - name: "The three numbers the window reports"
    run: cd /home/learner/lab/window/ov && test -s counts.txt && cat counts.txt
    expect: "6|5|120.00"
  - name: "What GROUP BY does to the same table"
    run: cd /home/learner/lab/window/ov && test -s collapsed.txt && cat collapsed.txt
    expect: |
      east|150.00
      north|200.00
      south|250.00
solution: |
  cd ~/lab/window/ov
  psql -tA -F '|' -c "select id, amount, sum(amount) over () as total from sale order by id" > total.txt
  psql -tA -F '|' -c "select id, round(100 * amount / sum(amount) over (), 1) as pct from sale order by id" > pct.txt
  psql -tA -F '|' -c "select count(*) over (), count(amount) over (), round(avg(amount) over (), 2) from sale limit 1" > counts.txt
  psql -tA -F '|' -c "select region, sum(amount) from sale group by region order by region" > collapsed.txt
  cat total.txt pct.txt counts.txt collapsed.txt
```

```task
id: ov-where-the-window-runs
title: "Prove where the window runs"
goal: |
  Still in `/home/learner/lab/window/ov`, with the same `sale` table.

  1. Write `filtered.txt`: `id|total` for the two `north` rows in id order, where `total` is
     `sum(amount) over ()` in a query whose `WHERE` keeps only that region. The number should show
     that the window ran after the filter.
  2. Write `limited.txt`: one line, `id|rows` for the first row only, where `rows` is
     `count(*) over ()` in a query that ends with `order by id limit 1`.
  3. Write `refusals.txt`: two lines, the error PostgreSQL prints for a window function in `WHERE`
     and the one it prints for a window function in `HAVING`, each as the single line starting with
     the word `ERROR`.
  4. Write `empty.txt`: one line, `a|b` — the number of rows a plain `sum(amount)` query returns
     when its `WHERE` matches nothing, and the number a `sum(amount) over ()` query returns for the
     same filter.
folder: /home/learner/lab/window/ov
setup: |
  mkdir -p /home/learner/lab/window/ov
  rm -f /home/learner/lab/window/ov/filtered.txt /home/learner/lab/window/ov/limited.txt /home/learner/lab/window/ov/refusals.txt /home/learner/lab/window/ov/empty.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int primary key, region text, rep text, amount numeric(8,2))" \
    -c "INSERT INTO sale VALUES (1,'north','ana',120.00),(2,'north','bo',80.00),(3,'south','cy',200.00),(4,'south','ana',50.00),(5,'east','bo',150.00),(6,'east','cy',null)" \
    -c "ANALYZE sale"
hints:
  - "The window sees the rows WHERE left behind, so the north total is not the whole total."
  - "psql writes errors to stderr; redirect with 2>&1 and keep the line that starts with ERROR."
  - "Counting the rows a query returns is a job for a subquery in FROM and count(*)."
checks:
  - name: "The window ran after the filter"
    run: cd /home/learner/lab/window/ov && test -s filtered.txt && cat filtered.txt
    expect: |
      1|200.00
      2|200.00
  - name: "LIMIT did not shrink the window"
    run: cd /home/learner/lab/window/ov && test -s limited.txt && cat limited.txt
    expect: "1|6"
  - name: "The two refusals, in the server's words"
    run: cd /home/learner/lab/window/ov && test -s refusals.txt && cat refusals.txt
    expect: |
      ERROR:  window functions are not allowed in WHERE
      ERROR:  window functions are not allowed in HAVING
  - name: "One row against no rows"
    run: cd /home/learner/lab/window/ov && test -s empty.txt && cat empty.txt
    expect: "1|0"
solution: |
  cd ~/lab/window/ov
  psql -tA -F '|' -c "select id, sum(amount) over () as total from sale where region = 'north' order by id" > filtered.txt
  psql -tA -F '|' -c "select id, count(*) over () as rows from sale order by id limit 1" > limited.txt
  psql -c "select id from sale where sum(amount) over () > 100" 2>&1 | grep '^ERROR' > refusals.txt
  psql -c "select region from sale group by region having sum(amount) over () > 1" 2>&1 | grep '^ERROR' >> refusals.txt
  psql -tA -F '|' -c "select (select count(*) from (select sum(amount) from sale where region = 'west') a), (select count(*) from (select id, sum(amount) over () from sale where region = 'west') b)" > empty.txt
  cat filtered.txt limited.txt refusals.txt empty.txt
```

```task
id: ov-grouped-and-planned
title: "A window over groups, and the node that computes it"
goal: |
  Still in `/home/learner/lab/window/ov`, with the same `sale` table.

  1. Write `grouped.txt`: `region|region_total|all_regions` in region order, where the second column
     is that region's sum and the third is the sum of all three subtotals, computed by a window
     function over the grouped rows.
  2. Write `filterclause.txt`: one line, the number a `count(*) filter (where amount > 100) over ()`
     reports, read from any one row.
  3. Write `nodes.txt`: one line, `a|b` — the number of `WindowAgg` nodes in the plan of a query
     with two identical `OVER ()` windows, and the number in the plan of a query with one `OVER ()`
     and one `OVER (ORDER BY id)`. Use `explain` with costs off.
  4. Write `sortkey.txt`: one line, the `Sort Key` line of the plan of
     `select id, sum(amount) over () as total from sale order by total, id`, with its leading
     whitespace removed.
folder: /home/learner/lab/window/ov
setup: |
  mkdir -p /home/learner/lab/window/ov
  rm -f /home/learner/lab/window/ov/grouped.txt /home/learner/lab/window/ov/filterclause.txt /home/learner/lab/window/ov/nodes.txt /home/learner/lab/window/ov/sortkey.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int primary key, region text, rep text, amount numeric(8,2))" \
    -c "INSERT INTO sale VALUES (1,'north','ana',120.00),(2,'north','bo',80.00),(3,'south','cy',200.00),(4,'south','ana',50.00),(5,'east','bo',150.00),(6,'east','cy',null)" \
    -c "ANALYZE sale"
hints:
  - "The window runs after the grouping, so its argument has to be an aggregate or a grouped column."
  - "FILTER goes before OVER, as count(*) filter (where ...) over ()."
  - "grep -c counts matching lines, and sed can strip leading spaces from one."
checks:
  - name: "Subtotals and their total on every grouped row"
    run: cd /home/learner/lab/window/ov && test -s grouped.txt && cat grouped.txt
    expect: |
      east|150.00|600.00
      north|200.00|600.00
      south|250.00|600.00
  - name: "What FILTER counted"
    run: cd /home/learner/lab/window/ov && test -s filterclause.txt && cat filterclause.txt
    expect: "3"
  - name: "One window node against two"
    run: cd /home/learner/lab/window/ov && test -s nodes.txt && cat nodes.txt
    expect: "1|2"
  - name: "The sort above the window"
    run: cd /home/learner/lab/window/ov && test -s sortkey.txt && cat sortkey.txt
    expect: "Sort Key: (sum(amount) OVER w1), id"
solution: |
  cd ~/lab/window/ov
  psql -tA -F '|' -c "select region, sum(amount) as region_total, sum(sum(amount)) over () as all_regions from sale group by region order by region" > grouped.txt
  psql -tAc "select count(*) filter (where amount > 100) over () from sale limit 1" > filterclause.txt
  A=$(psql -tAq -c "explain (costs off) select id, sum(amount) over (), avg(amount) over () from sale" | grep -c 'WindowAgg')
  B=$(psql -tAq -c "explain (costs off) select id, sum(amount) over (), sum(amount) over (order by id) from sale" | grep -c 'WindowAgg')
  printf '%s|%s\n' "$A" "$B" > nodes.txt
  psql -tAq -c "explain (costs off) select id, sum(amount) over () as total from sale order by total, id" | grep 'Sort Key' | sed 's/^ *//' > sortkey.txt
  cat grouped.txt filterclause.txt nodes.txt sortkey.txt
```
