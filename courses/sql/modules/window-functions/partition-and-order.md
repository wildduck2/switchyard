---
id: partition-and-order
title: "PARTITION BY and ORDER BY"
summary: "Restarting a window per group with PARTITION BY, what counts as one partition and where nulls go, how an ORDER BY inside the window turns a total into a running total, why tied rows share the same running value, the order of the result against the order of the window, and the sort or index scan the plan puts under the WindowAgg."
minutes: 25
objectives:
  - Restart a window per group with PARTITION BY and read the per-group aggregate on every row
  - Partition by several columns, by an expression and by a constant, and place the nulls
  - Explain why an ORDER BY inside the window turns a sum into a running total
  - Predict what tied rows get, and break the tie on purpose
  - Separate the window's order from the result's order
  - Read the Sort or Index Scan under a WindowAgg, and the storage it reports
sources:
  - title: "PostgreSQL window functions tutorial"
    url: https://www.postgresql.org/docs/18/tutorial-window.html
  - title: "PostgreSQL SELECT, WINDOW clause"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-WINDOW
resources:
  - title: "PostgreSQL window function processing"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-WINDOW
    kind: reference
  - title: "PostgreSQL window function calls"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-WINDOW-FUNCTIONS
    kind: reference
---

`OVER ()` made the window the whole result set. The parentheses take two clauses that cut that down:
`PARTITION BY` splits the rows into groups and restarts the window in each one, and `ORDER BY`
arranges the rows inside a partition so that the window can mean *the rows up to this one*.

They are independent. `PARTITION BY` alone gives you a per-group aggregate on every row — the
closest thing to `GROUP BY` that keeps your rows. `ORDER BY` alone turns an aggregate into a running
one. Together they give you a running aggregate that restarts per group, which is most of what
people reach for window functions to do.

The fixture is the same six sales, two per region, one with no amount.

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

## One total per group, on every row

```console runnable
$ psql -c "select id, region, amount, sum(amount) over (partition by region) as region_total from sale order by id"
 id | region | amount | region_total 
----+--------+--------+--------------
  1 | north  | 120.00 |       200.00
  2 | north  |  80.00 |       200.00
  3 | south  | 200.00 |       250.00
  4 | south  |  50.00 |       250.00
  5 | east   | 150.00 |       150.00
  6 | east   |        |       150.00
(6 rows)

$ psql -c "select region, sum(amount), count(*) from sale group by region order by region"
 region |  sum   | count 
--------+--------+-------
 east   | 150.00 |     2
 north  | 200.00 |     2
 south  | 250.00 |     2
(3 rows)
```

The same three numbers — `150.00`, `200.00`, `250.00` — appear in both results. The `GROUP BY`
version has three rows and nothing else; the window version has all six rows, each carrying its own
region's total. The two north rows both show `200.00`, which is `120 + 80`. The two east rows both
show `150.00`, because the null adds nothing.

Windows with different definitions can sit side by side in one select list:

```console runnable
$ psql -c "select id, region, amount, sum(amount) over () as all_rows, sum(amount) over (partition by region) as per_region, count(*) over (partition by region) as rows_in_region from sale order by id"
 id | region | amount | all_rows | per_region | rows_in_region 
----+--------+--------+----------+------------+----------------
  1 | north  | 120.00 |   600.00 |     200.00 |              2
  2 | north  |  80.00 |   600.00 |     200.00 |              2
  3 | south  | 200.00 |   600.00 |     250.00 |              2
  4 | south  |  50.00 |   600.00 |     250.00 |              2
  5 | east   | 150.00 |   600.00 |     150.00 |              2
  6 | east   |        |   600.00 |     150.00 |              2
(6 rows)
```

`all_rows` is the grand total, `per_region` the region's, `rows_in_region` the number of rows in the
region. Three columns, two windows, one statement — and the share of a region's total in its own
region is now `amount / per_region`, which no single `GROUP BY` can give you alongside the row.

## What counts as one partition

A partition is a set of rows that agree on the `PARTITION BY` expressions, compared the way
`GROUP BY` compares them. Several expressions narrow it:

```console runnable
$ psql -c "select id, region, rep, sum(amount) over (partition by region, rep) as pair_total from sale order by id"
 id | region | rep | pair_total 
----+--------+-----+------------
  1 | north  | ana |     120.00
  2 | north  | bo  |      80.00
  3 | south  | cy  |     200.00
  4 | south  | ana |      50.00
  5 | east   | bo  |     150.00
  6 | east   | cy  |           
(6 rows)
```

Every `(region, rep)` pair in this table is unique, so every partition holds one row and every
`pair_total` is just that row's own amount — `null` included, for row 6. A partition of one is not
an error; it is the normal case when you partition finely.

The expressions do not have to be columns:

```console runnable
$ psql -c "select id, amount, sum(amount) over (partition by amount > 100) as bucket_total from sale order by id"
 id | amount | bucket_total 
----+--------+--------------
  1 | 120.00 |       470.00
  2 |  80.00 |       130.00
  3 | 200.00 |       470.00
  4 |  50.00 |       130.00
  5 | 150.00 |       470.00
  6 |        |             
(6 rows)
```

`amount > 100` is a boolean, so there are three partitions: true (rows 1, 3 and 5, totalling
`470.00`), false (rows 2 and 4, totalling `130.00`), and null — because `null > 100` is null, and
row 6 is the only row in that partition. Its total is the sum of one null, which is null.

Nulls are not skipped and they do not join the others. They form a partition of their own, exactly
as they do in `GROUP BY`:

```console runnable
$ psql -c "select id, amount, count(*) over (partition by amount is null) as peers from sale order by id"
 id | amount | peers 
----+--------+-------
  1 | 120.00 |     5
  2 |  80.00 |     5
  3 | 200.00 |     5
  4 |  50.00 |     5
  5 | 150.00 |     5
  6 |        |     1
(6 rows)
```

Five rows have an amount and one does not, and `partition by amount is null` makes that split
explicit: `5` and `1`.

A constant makes one partition of everything, which is the long way to write `OVER ()`:

```console runnable
$ psql -c "select id, sum(amount) over (partition by 1) as total from sale order by id limit 2"
 id | total  
----+--------
  1 | 600.00
  2 | 600.00
(2 rows)
```

And the clause needs at least one expression:

```console runnable
$ psql -c "select id, sum(amount) over (partition by) from sale"
ERROR:  syntax error at or near ")"
LINE 1: select id, sum(amount) over (partition by) from sale
                                                 ^
```

## An ORDER BY inside the window

Put an order in the parentheses and the same `sum` stops being a total:

```console runnable
$ psql -c "select id, amount, sum(amount) over (order by id) as running from sale order by id"
 id | amount | running 
----+--------+---------
  1 | 120.00 |  120.00
  2 |  80.00 |  200.00
  3 | 200.00 |  400.00
  4 |  50.00 |  450.00
  5 | 150.00 |  600.00
  6 |        |  600.00
(6 rows)
```

That is a running total: `120`, then `120 + 80`, then `+ 200`, and so on, reaching the grand total
`600.00` at the last row with an amount. Row 6 has no amount, so it adds nothing and keeps the
`600.00` it inherited.

Why does adding an order change the value? Because of the *frame* — the part of the partition the
aggregate actually sees. With no `ORDER BY`, the default frame is the whole partition, so every row
gets the same number. With an `ORDER BY`, the default frame becomes everything from the start of the
partition up to the current row, so each row sees a little more than the one before it. That default
is the single most surprising thing about window functions and the next lesson is about nothing
else; here it is enough to know that an order in the parentheses means *so far*.

Reverse the order and *so far* runs the other way:

```console runnable
$ psql -c "select id, amount, sum(amount) over (order by id desc) as running from sale order by id"
 id | amount | running 
----+--------+---------
  1 | 120.00 |  600.00
  2 |  80.00 |  480.00
  3 | 200.00 |  400.00
  4 |  50.00 |  200.00
  5 | 150.00 |  150.00
  6 |        |        
(6 rows)
```

Read it from the bottom: row 6 is first in the window's order and has nothing but its own null, so
`running` is null. Row 5 sees rows 6 and 5, which is `150.00`. Row 1 is last in the window's order
and sees everything, so it shows `600.00`. The result is still printed by `id`, which is why the
column counts down.

## Tied rows share a value

The frame does not end at the current *row* by default — it ends at the end of the current row's
*peers*, the rows that compare equal under the window's `ORDER BY`. With a unique key like `id`
that is invisible. Order by something with duplicates and it is the whole story:

```console runnable
$ psql -c "select id, region, amount, sum(amount) over (order by region) as running from sale order by region, id"
 id | region | amount | running 
----+--------+--------+---------
  5 | east   | 150.00 |  150.00
  6 | east   |        |  150.00
  1 | north  | 120.00 |  350.00
  2 | north  |  80.00 |  350.00
  3 | south  | 200.00 |  600.00
  4 | south  |  50.00 |  600.00
(6 rows)
```

Six rows, three distinct values. Both east rows show `150.00`, both north rows show `350.00`
(`150 + 120 + 80`) and both south rows show `600.00`. Within a region the two rows are peers, so
each of them sees the whole region, and the running total only moves when the region changes.

That is correct behaviour and it is almost never what someone writing their first running total
expects. Add a tie-breaker and each row gets its own value:

```console runnable
$ psql -c "select id, region, amount, sum(amount) over (order by region, id) as running from sale order by region, id"
 id | region | amount | running 
----+--------+--------+---------
  5 | east   | 150.00 |  150.00
  6 | east   |        |  150.00
  1 | north  | 120.00 |  270.00
  2 | north  |  80.00 |  350.00
  3 | south  | 200.00 |  550.00
  4 | south  |  50.00 |  600.00
(6 rows)
```

Now `(region, id)` is unique, every row is its own peer group, and the total climbs row by row:
`150`, still `150` because row 6 adds a null, `270`, `350`, `550`, `600`. The rule to remember is
that a running total wants an order unique enough to put the rows in a line — or an explicit frame,
which the next lesson shows.

One trap in the same area: inside a window definition, `ORDER BY 1` is not the first output column.
The ordinal shorthand belongs to the statement's own `ORDER BY`, and in here `1` is the constant:

```console runnable
$ psql -c "select id, sum(amount) over (order by 1) from sale order by id limit 2"
 id |  sum   
----+--------
  1 | 600.00
  2 | 600.00
(2 rows)
```

Every row compares equal to every other under *order by the number one*, so all six rows are peers,
the frame is the whole partition, and the running total is the grand total on every row. Nothing
warns you. Name the column.

An output alias is not available in there either:

```console runnable
$ psql -c "select id, amount as a, sum(amount) over (order by a) from sale order by id limit 2"
ERROR:  column "a" does not exist
LINE 1: ...elect id, amount as a, sum(amount) over (order by a) from sa...
                                                             ^
```

The window is evaluated as part of the select list, so the select list's own names do not exist yet.
Repeat the expression, or define the window over the real column.

## Both clauses together

```console runnable
$ psql -c "select id, region, amount, sum(amount) over (partition by region order by id) as running_in_region from sale order by region, id"
 id | region | amount | running_in_region 
----+--------+--------+-------------------
  5 | east   | 150.00 |            150.00
  6 | east   |        |            150.00
  1 | north  | 120.00 |            120.00
  2 | north  |  80.00 |            200.00
  3 | south  | 200.00 |            200.00
  4 | south  |  50.00 |            250.00
(6 rows)
```

Each region starts again from nothing: east reaches `150.00`, north goes `120.00` then `200.00`,
south goes `200.00` then `250.00`. Compare that with the `order by region, id` result above, where
the total kept climbing to `600.00` — the partition is what resets it.

Every aggregate behaves the same way inside a partitioned, ordered window:

```console runnable
$ psql -c "select id, region, count(*) over (partition by region order by id) as nth, round(avg(amount) over (partition by region order by id), 2) as mean_so_far from sale order by region, id"
 id | region | nth | mean_so_far 
----+--------+-----+-------------
  5 | east   |   1 |      150.00
  6 | east   |   2 |      150.00
  1 | north  |   1 |      120.00
  2 | north  |   2 |      100.00
  3 | south  |   1 |      200.00
  4 | south  |   2 |      125.00
(6 rows)
```

`nth` is the row's position within its region, because counting the rows so far in an ordered window
is exactly a row number — the ranking functions in the next lesson but one do it properly, including
what happens at a tie. `mean_so_far` is the average of the amounts up to and including this row:
north's second row averages `120` and `80` to `100.00`, and east's second row ignores the null and
stays at `150.00`.

## The window's order is not the result's order

This is the mistake that survives longest, because the output usually looks sorted:

```console runnable
$ psql -c "select id, region, sum(amount) over (partition by region order by id) as running from sale"
 id | region | running 
----+--------+---------
  5 | east   |  150.00
  6 | east   |  150.00
  1 | north  |  120.00
  2 | north  |  200.00
  3 | south  |  200.00
  4 | south  |  250.00
(6 rows)
```

No `ORDER BY` on the statement, and yet the rows came back grouped by region. They did because the
planner sorted them for the window and then handed them on in that order — an accident of the plan,
not a promise. Add one join, one index or one parallel worker and the same statement may print them
in any order at all. The window's `ORDER BY` decides what the window *computes*; the statement's
`ORDER BY` decides what you *see*, and if you want both you write both.

## NULLS FIRST and NULLS LAST inside the window

A window's `ORDER BY` takes the same modifiers as any other: `ASC`, `DESC`, `NULLS FIRST`,
`NULLS LAST`, and a collation. Where the null sits changes the running value it contributes to:

```console runnable
$ psql -c "select id, amount, sum(amount) over (order by amount nulls first) as running from sale order by amount nulls first"
 id | amount | running 
----+--------+---------
  6 |        |        
  4 |  50.00 |   50.00
  2 |  80.00 |  130.00
  1 | 120.00 |  250.00
  5 | 150.00 |  400.00
  3 | 200.00 |  600.00
(6 rows)

$ psql -c "select id, amount, sum(amount) over (order by amount nulls last) as running from sale order by amount nulls last"
 id | amount | running 
----+--------+---------
  4 |  50.00 |   50.00
  2 |  80.00 |  130.00
  1 | 120.00 |  250.00
  5 | 150.00 |  400.00
  3 | 200.00 |  600.00
  6 |        |  600.00
(6 rows)
```

With the null first, row 6 is alone at the start of the window and its running total is null — the
sum of a single null. With the null last, it inherits `600.00`. Same six rows, same aggregate, and
the only difference is where the unknown amount was placed in the order.

## The plan

A window with a partition or an order needs its input in that order, so the plan grows a `Sort`:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(amount) over (partition by region order by id) from sale"
WindowAgg
  Window: w1 AS (PARTITION BY region ORDER BY id)
  ->  Sort
        Sort Key: region, id
        ->  Seq Scan on sale
```

The `Sort Key` is the partition columns followed by the order columns: `region, id`. That is how the
`WindowAgg` node can work in one pass — rows of the same partition arrive together, in order, so it
knows where each partition starts and ends.

With `analyze` the sort reports its method:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select id, sum(amount) over (partition by region order by id) from sale"
WindowAgg (actual rows=6.00 loops=1)
  Window: w1 AS (PARTITION BY region ORDER BY id)
  Storage: Memory  Maximum Storage: 17kB
  ->  Sort (actual rows=6.00 loops=1)
        Sort Key: region, id
        Sort Method: quicksort  Memory: 25kB
        ->  Seq Scan on sale (actual rows=6.00 loops=1)
```

Two window functions over the same window still share one node:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(amount) over (partition by region), count(*) over (partition by region) from sale"
WindowAgg
  Window: w1 AS (PARTITION BY region)
  ->  Sort
        Sort Key: region
        ->  Seq Scan on sale
```

Two windows that differ in anything at all cannot, and each gets its own node and its own sort:

```console runnable
$ psql -tAq -c "explain (costs off) select id, sum(amount) over (partition by region), sum(amount) over (partition by rep) from sale"
WindowAgg
  Window: w2 AS (PARTITION BY region)
  ->  Sort
        Sort Key: region
        ->  WindowAgg
              Window: w1 AS (PARTITION BY rep)
              ->  Sort
                    Sort Key: rep
                    ->  Seq Scan on sale
```

Two `WindowAgg` nodes, two `Sort` nodes, one scan. Every extra window definition is another sort of
the whole result, which is the cost of asking for a per-rep number and a per-region number in the
same statement — and the reason the `WINDOW` clause at the end of this module is worth knowing when
several functions can share one definition.

### Where the sort goes away

Twenty thousand rows and fifty groups make the sort visible:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, grp int, n int)" \
    -c "INSERT INTO big SELECT g, g % 50, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (partition by grp order by id) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (PARTITION BY big.grp ORDER BY big.id)
        Storage: Memory  Maximum Storage: 17kB
        ->  Sort (actual rows=20000.00 loops=1)
              Sort Key: big.grp, big.id
              Sort Method: quicksort  Memory: 1394kB
              ->  Seq Scan on big (actual rows=20000.00 loops=1)
```

A quicksort of all twenty thousand rows, `1394kB` of memory, before the window sees anything. An
index whose columns are the partition key followed by the order key can supply that order directly:

```console runnable
$ psql -q -c "CREATE INDEX big_grp_id ON big (grp, id)" -c "ANALYZE big"
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (partition by grp order by id) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (PARTITION BY big.grp ORDER BY big.id)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using big_grp_id on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

The `Sort` is gone. One index search walks the whole index in `(grp, id)` order, which is exactly
the order the window wanted. The same thing happens for an order that matches the primary key:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (order by id) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (ORDER BY big.id)
        Storage: Memory  Maximum Storage: 17kB
        ->  Index Scan using big_pkey on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

This is the one tuning lever for window functions that costs nothing to try: if a report always
partitions by the same column and orders by the same column inside it, an index on those two columns
in that order removes a sort of the whole table from every run of it. The indexes module
([[indexes]]) has the rest of the story.

### What the storage line is telling you

Look at the `Storage` line in the three plans above: `17kB` every time, for twenty thousand rows.
With an `ORDER BY` in the window the default frame ends at the current row, so `WindowAgg` can emit
each row as it goes and only holds a little. Drop the order and it cannot:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over () as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS ()
        Storage: Memory  Maximum Storage: 882kB
        ->  Seq Scan on big (actual rows=20000.00 loops=1)
```

`882kB` — the whole result in the tuplestore, because `OVER ()` has to read every row before it can
put the total on the first one. A partition without an order is the same shape, one partition at a
time:

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (partition by grp) as r from big) s"
Aggregate (actual rows=1.00 loops=1)
  ->  WindowAgg (actual rows=20000.00 loops=1)
        Window: w1 AS (PARTITION BY big.grp)
        Storage: Memory  Maximum Storage: 29kB
        ->  Index Scan using big_grp_id on big (actual rows=20000.00 loops=1)
              Index Searches: 1
```

`29kB`: four hundred rows of one group, not twenty thousand — and the index from a moment ago is
still there, supplying the partition order with no sort at all. That is the whole trade: an
unordered window buffers its current partition, and a large unpartitioned one buffers everything,
spilling to disk with a `Storage: Disk` line once it outgrows `work_mem`.

One last thing the plan will tell you, if you let it. A window function whose column nobody reads is
removed outright:

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from (select id, sum(n) over (partition by grp order by id) from big) s"
Aggregate
  ->  Seq Scan on big
```

No `WindowAgg`, no `Sort` — the planner noticed that `count(*)` does not need the window column and
dropped the whole computation. It is worth knowing when you are benchmarking: wrap the window in
something that actually consumes it, such as `max()` of the window column, or you will be timing a
sequential scan.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS big CASCADE"
```

## The other engines

Both of the other engines here take the same two clauses with the same meaning:

```console runnable
$ sqlite3 ":memory:" "create table s (id int, g text, n int); insert into s values (1,'a',10),(2,'a',20),(3,'b',30); select id, g, sum(n) over (partition by g order by id) from s order by id;"
1|a|10
2|a|30
3|b|30
$ mysql learner -N -B -e "drop table if exists s; create table s (id int, g varchar(4), n int); insert into s values (1,'a',10),(2,'a',20),(3,'b',30); select id, g, sum(n) over (partition by g order by id) from s order by id; drop table s;"
1	a	10
2	a	30
3	b	30
```

Group `a` runs `10` then `30`, group `b` starts over at `30`. The running total restarting per
partition, and the default frame that makes it a running total at all, are standard behaviour rather
than a PostgreSQL extension — [[other-engines]] covers where the engines do differ.

```quiz
id: pa-partition-vs-group
question: "What does sum(amount) over (partition by region) return for a six-row table with three regions?"
options:
  - text: "Six rows, each carrying its own region's total"
    correct: true
  - text: "Three rows, one per region"
  - text: "Six rows, each carrying the grand total"
  - text: "Three rows, each carrying the grand total"
explain: "PARTITION BY restarts the window per group without collapsing anything. GROUP BY is the one that returns one row per region."
```

```quiz
id: pa-order-makes-running
question: "Why does sum(amount) over (order by id) give a different number on every row?"
options:
  - text: "An ORDER BY in the window makes the default frame end at the current row, so each row sees the rows up to itself"
    correct: true
  - text: "Because ORDER BY sorts the result, and the sum follows the sort"
  - text: "Because an ordered window is computed once per row from scratch"
  - text: "It does not — the order only changes the output order"
explain: "With no ORDER BY the default frame is the whole partition and every row gets the same total. With one, the frame runs from the start of the partition to the end of the current row's peers."
```

```quiz
id: pa-ties
question: "A running total is ordered by region, and each region has two rows. What do the two rows of one region show?"
options:
  - text: "The same value, the total through the end of that region, because tied rows are peers and share a frame"
    correct: true
  - text: "Two different values, since the frame ends at the current row"
  - text: "The region's own subtotal, as if the window were partitioned"
  - text: "An error, because a window ORDER BY must be unique"
explain: "The default frame ends at the last peer of the current row, not at the row itself. Adding a unique tie-breaker to the window's ORDER BY gives each row its own value."
```

```quiz
id: pa-order-by-one
question: "What does ORDER BY 1 mean inside a window definition?"
options:
  - text: "The constant one, so every row is a peer and the aggregate covers the whole partition"
    correct: true
  - text: "The first output column, as it does in the statement's ORDER BY"
  - text: "The first column of the table"
  - text: "It is a syntax error inside OVER"
explain: "The ordinal shorthand belongs to the statement's own ORDER BY. Inside OVER the number is an expression, equal for every row, so nothing is ordered and the running total is the grand total."
```

```quiz
id: pa-result-order
question: "A statement selects a window ordered by id and has no ORDER BY of its own. What order do the rows come back in?"
options:
  - text: "No promised order — the window's ORDER BY decides what is computed, not what is returned"
    correct: true
  - text: "The window's order, since the rows have to be sorted for it anyway"
  - text: "The table's physical order"
  - text: "The primary key order"
explain: "The rows often do come back in the window's order, because the plan sorted them for the window and passed them on. That is an accident of the plan, not a guarantee. Write the statement's own ORDER BY."
```

```quiz
id: pa-plan-sort-key
question: "What is the Sort Key under a WindowAgg for a window that partitions by region and orders by id?"
options:
  - text: "region, id — the partition columns first, then the order columns"
    correct: true
  - text: "id, region — the order columns first"
  - text: "region only, since the order is applied by the window node"
  - text: "There is no sort; the window node sorts internally"
explain: "Sorting by the partition keys first makes each partition arrive as one contiguous run, in the required order, so the window can be computed in a single pass. An index on those columns in that order removes the sort entirely."
```

```quiz
id: pa-storage
question: "Two analysed plans over 20000 rows report Maximum Storage of 17kB for a window with an ORDER BY and 882kB for OVER (). Why?"
options:
  - text: "With an ORDER BY the default frame ends at the current row, so rows can be emitted as they are read; OVER () has to read everything before the first row can be answered"
    correct: true
  - text: "The ordered plan sorted on disk, so its tuplestore was smaller"
  - text: "The 882kB is the sort's memory, not the window's"
  - text: "OVER () keeps a copy of every row for the output, while an ordered window does not"
explain: "The frame decides what has to be buffered. An unordered partition buffers one partition at a time (29kB for 400 rows here), and an unordered whole-result window buffers the result, spilling to disk with a Storage: Disk line when it outgrows work_mem."
```

```mistakes
- mistake: "Reaching for PARTITION BY when you want fewer rows"
  fix: "PARTITION BY keeps every row and adds a per-group column. If the answer should have one row per group, that is GROUP BY, and the two can be combined in one statement when you want both."
- mistake: "Expecting a running total from an ORDER BY over a column with duplicates"
  fix: "Tied rows are peers and share the frame, so they share the value. Add a unique tie-breaker to the window's ORDER BY, or set the frame explicitly with ROWS."
- mistake: "Writing ORDER BY 1 inside OVER, expecting the first column"
  fix: "Inside a window that is the constant one. Every row becomes a peer, the frame becomes the whole partition, and the running total silently turns into the grand total. Name the column."
- mistake: "Using a select-list alias inside the window definition"
  fix: "The window is part of the select list, so its own output names do not exist yet. Repeat the expression, or wrap the query and use the alias outside."
- mistake: "Relying on the window's ORDER BY to order the result"
  fix: "It orders the computation. The rows come back in whatever order the plan produced, which happens to match today and need not match tomorrow. Write the statement's ORDER BY as well."
- mistake: "Adding a second, slightly different window without noticing the cost"
  fix: "Each distinct window definition is its own WindowAgg node with its own sort of the whole result. Share one definition where you can, with a WINDOW clause, and read the plan to count the nodes."
- mistake: "Benchmarking a window function whose column nothing reads"
  fix: "The planner removes it and you time a plain scan. Consume the column - max() of it, or write the rows out - so the WindowAgg actually appears in the plan."
- mistake: "Assuming nulls fall in with the other rows"
  fix: "A null partition key makes its own partition, and a null in the window's ORDER BY sits wherever NULLS FIRST or NULLS LAST puts it, which changes the running value it contributes to."
```

## Practice

```task
id: pa-per-group-beside-the-row
title: "A per-group total on every row"
goal: |
  In `/home/learner/lab/window/pa`, the setup has created `sale (id, region, rep, amount)` with six
  rows, two per region, one of them with no amount.

  1. Write `region.txt`: `id|region|amount|region_total|rows_in_region` for every row in id order,
     where the last two columns come from a window partitioned by region.
  2. Write `share.txt`: `id|share` for every row in id order, where `share` is the row's percentage
     of its own region's total, rounded to one decimal. The row with no amount has an empty share.
  3. Write `buckets.txt`: `id|bucket_total` for every row in id order, from a window partitioned by
     whether the amount is over 100.
  4. Write `nullsplit.txt`: one line, `a|b` — the number of rows in the partition of the rows that
     have an amount, and the number in the partition of those that do not, both read from a window
     partitioned by `amount is null`.
folder: /home/learner/lab/window/pa
setup: |
  mkdir -p /home/learner/lab/window/pa
  rm -f /home/learner/lab/window/pa/*.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int primary key, region text, rep text, amount numeric(8,2))" \
    -c "INSERT INTO sale VALUES (1,'north','ana',120.00),(2,'north','bo',80.00),(3,'south','cy',200.00),(4,'south','ana',50.00),(5,'east','bo',150.00),(6,'east','cy',null)" \
    -c "ANALYZE sale"
hints:
  - "PARTITION BY restarts the window per group and keeps every row."
  - "A boolean expression is a perfectly good partition key, and null is a group of its own."
  - "Two scalar subqueries over the same windowed query give the two counts on one line."
checks:
  - name: "Each region's total beside its rows"
    run: cd /home/learner/lab/window/pa && test -s region.txt && cat region.txt
    expect: |
      1|north|120.00|200.00|2
      2|north|80.00|200.00|2
      3|south|200.00|250.00|2
      4|south|50.00|250.00|2
      5|east|150.00|150.00|2
      6|east||150.00|2
  - name: "Each row's share of its own region"
    run: cd /home/learner/lab/window/pa && test -s share.txt && cat share.txt
    expect: |
      1|60.0
      2|40.0
      3|80.0
      4|20.0
      5|100.0
      6|
  - name: "The two sides of a boolean partition"
    run: cd /home/learner/lab/window/pa && test -s buckets.txt && cat buckets.txt
    expect: |
      1|470.00
      2|130.00
      3|470.00
      4|130.00
      5|470.00
      6|
  - name: "Where the null went"
    run: cd /home/learner/lab/window/pa && test -s nullsplit.txt && cat nullsplit.txt
    expect: "5|1"
solution: |
  cd ~/lab/window/pa
  psql -tA -F '|' -c "select id, region, amount, sum(amount) over (partition by region) as region_total, count(*) over (partition by region) as rows_in_region from sale order by id" > region.txt
  psql -tA -F '|' -c "select id, round(100 * amount / sum(amount) over (partition by region), 1) as share from sale order by id" > share.txt
  psql -tA -F '|' -c "select id, sum(amount) over (partition by amount > 100) as bucket_total from sale order by id" > buckets.txt
  psql -tA -F '|' -c "select (select max(peers) from (select count(*) over (partition by amount is null) as peers from sale where amount is not null) a), (select max(peers) from (select count(*) over (partition by amount is null) as peers from sale where amount is null) b)" > nullsplit.txt
  cat region.txt share.txt buckets.txt nullsplit.txt
```

```task
id: pa-running-and-ties
title: "A running total, and what a tie does to it"
goal: |
  Still in `/home/learner/lab/window/pa`, with the same `sale` table.

  1. Write `running.txt`: `id|running` for every row in id order, where `running` is the running
     total of `amount` ordered by `id`.
  2. Write `tied.txt`: `id|region|running` ordered by region then id, where `running` is ordered by
     `region` only — so the two rows of a region share a value.
  3. Write `broken.txt`: the same three columns in the same output order, with the tie broken by
     adding `id` to the window's order, so each row has its own value.
  4. Write `perregion.txt`: `id|region|running` ordered by region then id, where the running total
     restarts in each region.
folder: /home/learner/lab/window/pa
setup: |
  mkdir -p /home/learner/lab/window/pa
  rm -f /home/learner/lab/window/pa/running.txt /home/learner/lab/window/pa/tied.txt /home/learner/lab/window/pa/broken.txt /home/learner/lab/window/pa/perregion.txt
  psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
    -c "CREATE TABLE sale (id int primary key, region text, rep text, amount numeric(8,2))" \
    -c "INSERT INTO sale VALUES (1,'north','ana',120.00),(2,'north','bo',80.00),(3,'south','cy',200.00),(4,'south','ana',50.00),(5,'east','bo',150.00),(6,'east','cy',null)" \
    -c "ANALYZE sale"
hints:
  - "An ORDER BY inside the window makes the default frame end at the current row's last peer."
  - "Tied rows are peers, so a window ordered by a duplicated column gives them the same value."
  - "The statement's own ORDER BY is separate from the window's, and you need both here."
checks:
  - name: "The running total by id"
    run: cd /home/learner/lab/window/pa && test -s running.txt && cat running.txt
    expect: |
      1|120.00
      2|200.00
      3|400.00
      4|450.00
      5|600.00
      6|600.00
  - name: "Peers share a value"
    run: cd /home/learner/lab/window/pa && test -s tied.txt && cat tied.txt
    expect: |
      5|east|150.00
      6|east|150.00
      1|north|350.00
      2|north|350.00
      3|south|600.00
      4|south|600.00
  - name: "The tie broken"
    run: cd /home/learner/lab/window/pa && test -s broken.txt && cat broken.txt
    expect: |
      5|east|150.00
      6|east|150.00
      1|north|270.00
      2|north|350.00
      3|south|550.00
      4|south|600.00
  - name: "Restarting in each region"
    run: cd /home/learner/lab/window/pa && test -s perregion.txt && cat perregion.txt
    expect: |
      5|east|150.00
      6|east|150.00
      1|north|120.00
      2|north|200.00
      3|south|200.00
      4|south|250.00
solution: |
  cd ~/lab/window/pa
  psql -tA -F '|' -c "select id, sum(amount) over (order by id) as running from sale order by id" > running.txt
  psql -tA -F '|' -c "select id, region, sum(amount) over (order by region) as running from sale order by region, id" > tied.txt
  psql -tA -F '|' -c "select id, region, sum(amount) over (order by region, id) as running from sale order by region, id" > broken.txt
  psql -tA -F '|' -c "select id, region, sum(amount) over (partition by region order by id) as running from sale order by region, id" > perregion.txt
  cat running.txt tied.txt broken.txt perregion.txt
```

```task
id: pa-sort-or-index
title: "The sort under the window, and the index that removes it"
goal: |
  Work in `/home/learner/lab/window/pa-plan`. The setup has created `big (id, grp, n)` with twenty
  thousand rows in fifty groups, and no index beyond the primary key.

  1. Write `sortkey.txt`: one line, the `Sort Key` line from the plan of a query whose window is
     `partition by grp order by id`, with its leading whitespace removed. Wrap the window in
     `select max(r) from (...) s` so that it is not optimised away.
  2. Write `nosort.txt`: one line, the scan line from the plan of the same query after creating an
     index on `(grp, id)`, with its leading whitespace removed - it should name the index and there
     should be no sort above it.
  3. Write `storage.txt`: one line, `a|b` — the `Maximum Storage` figure reported for the window
     `partition by grp order by id` and the one reported for `over ()`, each as printed, over the
     same table.
  4. Write `removed.txt`: one line, the number of `WindowAgg` nodes in the plan of
     `select count(*) from (select id, sum(n) over (partition by grp order by id) from big) s`.
folder: /home/learner/lab/window/pa-plan
setup: |
  mkdir -p /home/learner/lab/window/pa-plan
  rm -f /home/learner/lab/window/pa-plan/*.txt
  psql -q -c "DROP TABLE IF EXISTS big CASCADE" \
    -c "CREATE TABLE big (id int primary key, grp int, n int)" \
    -c "INSERT INTO big SELECT g, g % 50, g FROM generate_series(1,20000) g" \
    -c "VACUUM ANALYZE big"
hints:
  - "The sort key for a window is the partition columns followed by the order columns."
  - "An index on the partition key then the order key can supply that order with no sort at all."
  - "The Maximum Storage figure is on the Storage line of the WindowAgg node in an analysed plan."
checks:
  - name: "The sort the window needed"
    run: cd /home/learner/lab/window/pa-plan && test -s sortkey.txt && cat sortkey.txt
    expect: "Sort Key: big.grp, big.id"
  - name: "The index that replaced it"
    run: cd /home/learner/lab/window/pa-plan && test -s nosort.txt && cat nosort.txt
    expect: "Index Scan using big_grp_id on big (actual rows=20000.00 loops=1)"
  - name: "What each window had to buffer"
    run: cd /home/learner/lab/window/pa-plan && test -s storage.txt && cat storage.txt
    expect: "17kB|882kB"
  - name: "The window nothing reads"
    run: cd /home/learner/lab/window/pa-plan && test -s removed.txt && cat removed.txt
    expect: "0"
solution: |
  cd ~/lab/window/pa-plan
  psql -tAq -c "explain (costs off) select max(r) from (select sum(n) over (partition by grp order by id) as r from big) s" | grep 'Sort Key' | sed 's/^ *//' > sortkey.txt
  psql -q -c "CREATE INDEX big_grp_id ON big (grp, id)" -c "ANALYZE big"
  psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (partition by grp order by id) as r from big) s" | grep 'Index Scan' | sed 's/^ *-> *//' > nosort.txt
  A=$(psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over (partition by grp order by id) as r from big) s" | grep 'Maximum Storage' | sed 's/.*Maximum Storage: //')
  B=$(psql -tAq -c "explain (analyze, timing off, summary off, costs off, buffers off) select max(r) from (select sum(n) over () as r from big) s" | grep 'Maximum Storage' | sed 's/.*Maximum Storage: //')
  printf '%s|%s\n' "$A" "$B" > storage.txt
  psql -tAq -c "explain (costs off) select count(*) from (select id, sum(n) over (partition by grp order by id) from big) s" | grep -c 'WindowAgg' > removed.txt || true
  cat sortkey.txt nosort.txt storage.txt removed.txt
```
