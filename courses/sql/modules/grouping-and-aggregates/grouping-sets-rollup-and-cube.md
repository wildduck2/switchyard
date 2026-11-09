---
id: grouping-sets-rollup-and-cube
title: "GROUPING SETS, ROLLUP and CUBE"
summary: "How to get the detail rows, the subtotals and the grand total out of a single pass over the table: GROUPING SETS and the two shorthands ROLLUP and CUBE, the one scan that replaces a UNION ALL of three queries, the subtotal row that is indistinguishable from a row whose value is genuinely null, the GROUPING function that tells them apart, and how to order and label a report built this way."
minutes: 25
objectives:
  - Write several groupings in one query with GROUPING SETS
  - Produce a hierarchy of subtotals with ROLLUP and every combination with CUBE
  - Show that this is one scan where the UNION ALL equivalent is several
  - Explain why a subtotal row and a null value look identical in the output
  - Tell them apart with GROUPING, and read the integer that GROUPING of several columns returns
  - Order and label a report so the totals are identifiable
  - Filter to the subtotal rows with HAVING, and read the error GROUPING gives on the wrong argument
sources:
  - title: "PostgreSQL GROUPING SETS, CUBE and ROLLUP"
    url: https://www.postgresql.org/docs/18/queries-table-expressions.html#QUERIES-GROUPING-SETS
  - title: "PostgreSQL grouping operations"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html#FUNCTIONS-GROUPING-TABLE
resources:
  - title: "PostgreSQL SELECT, the GROUP BY clause"
    url: https://www.postgresql.org/docs/18/sql-select.html#SQL-GROUPBY
    kind: reference
---

A `GROUP BY` produces one level of detail. `GROUP BY region, channel` gives you a row per
region-and-channel pair, and nothing else — no per-region line, no total at the bottom. A report
usually wants all three, and the obvious way to get them is to run the query once per level and
staple the results together.

`GROUPING SETS` is the clause that says *group these rows several different ways in one pass*.
`ROLLUP` and `CUBE` are shorthands for the two set collections people ask for most. Together they
turn three queries into one, and they do it in one scan of the table rather than three.

The price is a genuine ambiguity in the output, which is what the `GROUPING` function exists to
resolve, and which is most of this lesson.

## The table

Seven sales across three regions and two channels, and one row whose channel was never recorded.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS sale CASCADE" \
  -c "CREATE TABLE sale (id int PRIMARY KEY, region text, channel text, amount int)" \
  -c "INSERT INTO sale VALUES (1,'north','web',100),(2,'north','web',50),(3,'north','shop',30),(4,'south','web',70),(5,'south','shop',20),(6,'south','shop',10),(7,'east',NULL,40)"
$ psql -q -c "ANALYZE sale"
$ psql -c "select * from sale order by id"
 id | region | channel | amount 
----+--------+---------+--------
  1 | north  | web     |    100
  2 | north  | web     |     50
  3 | north  | shop    |     30
  4 | south  | web     |     70
  5 | south  | shop    |     20
  6 | south  | shop    |     10
  7 | east   |         |     40
(7 rows)
```

Row 7 is the interesting one. Its channel is null — not unknown as a label, actually null — and that
single row is going to make a point later that no amount of careful reading of the output can
rescue.

The ordinary grouping, for reference:

```console runnable
$ psql -c "select region, channel, sum(amount) from sale group by region, channel order by region, channel"
 region | channel | sum 
--------+---------+-----
 east   |         |  40
 north  | shop    |  30
 north  | web     | 150
 south  | shop    |  30
 south  | web     |  70
(5 rows)
```

Five rows, one per pair that exists. No regional subtotals and no grand total.

## The way you would write it without this clause

Three queries at three levels of detail, stapled together with `UNION ALL`, with nulls padding the
columns each level does not group by:

```console runnable
$ psql -tA -F '|' -c "select region, channel, sum(amount) from sale group by region, channel union all select region, null, sum(amount) from sale group by region union all select null, null, sum(amount) from sale order by 1, 2"
east||40
east||40
north|shop|30
north|web|150
north||180
south|shop|30
south|web|70
south||100
||320
```

That is the report. It is also three separate aggregations over the same table:

```console runnable
$ psql -tAq -c "explain (costs off) select region, channel, sum(amount) from sale group by region, channel union all select region, null, sum(amount) from sale group by region union all select null, null, sum(amount) from sale"
Append
  ->  HashAggregate
        Group Key: sale.region, sale.channel
        ->  Seq Scan on sale
  ->  HashAggregate
        Group Key: sale_1.region
        ->  Seq Scan on sale sale_1
  ->  Aggregate
        ->  Seq Scan on sale sale_2
```

Three `Seq Scan` nodes. On seven rows that costs nothing; on a hundred million rows it is three
times the work, and a report with five levels is five times. Hold that plan in mind — the whole
point of the clause below is that it collapses to one.

## GROUPING SETS

`GROUP BY GROUPING SETS (...)` takes a list of groupings, each one written as a parenthesised list
of columns, and produces the union of grouping by each of them in turn:

```console runnable
$ psql -c "select region, channel, sum(amount) from sale group by grouping sets ((region, channel), (region), ()) order by region, channel"
 region | channel | sum 
--------+---------+-----
 east   |         |  40
 east   |         |  40
 north  | shop    |  30
 north  | web     | 150
 north  |         | 180
 south  | shop    |  30
 south  | web     |  70
 south  |         | 100
        |         | 320
(9 rows)
```

Three sets, so three levels of detail in one result. `(region, channel)` is the detail, `(region)`
is the per-region subtotal, and `()` — the empty set, grouping by nothing at all — is the grand
total. The columns a given set does not group by come back null in that set's rows, which is how
the three shapes fit into one result set.

Nine rows against the five of the plain grouping. The extra four are three regional subtotals and
one grand total.

## ROLLUP

A hierarchy of subtotals is the common case, so it has a shorthand. `ROLLUP (a, b, c)` means the
grouping sets `(a, b, c)`, `(a, b)`, `(a)` and `()` — drop one column from the right each time,
down to the empty set. With two columns it is exactly the three sets written out above:

```console runnable
$ psql -tA -F '|' -c "select region, channel, sum(amount) from sale group by rollup (region, channel) order by region, channel"
east||40
east||40
north|shop|30
north|web|150
north||180
south|shop|30
south|web|70
south||100
||320
```

Same nine rows. `ROLLUP` over *n* columns always gives *n + 1* grouping sets, and the order of the
columns matters — rolling up region then channel gives regional subtotals, and rolling up channel
then region would give per-channel ones instead.

## CUBE

`CUBE (a, b)` gives *every* combination of the columns, present or absent — the sets `(a, b)`,
`(a)`, `(b)` and `()`. Over *n* columns that is 2 to the power of *n* sets:

```console runnable
$ psql -tA -F '|' -c "select region, channel, sum(amount) from sale group by cube (region, channel) order by region, channel"
east||40
east||40
north|shop|30
north|web|150
north||180
south|shop|30
south|web|70
south||100
|shop|60
|web|220
||40
||320
```

Twelve rows. The three extra lines over the rollup are the per-channel totals — `shop` across all
regions is 60, `web` is 220 — and `||40`, which is the total for the rows whose channel is null,
also across all regions. The one row in that set is row 7, so the total is its own amount.

The row counts line up with the arithmetic:

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from (select region, channel from sale group by region, channel) a), (select count(*) from (select region, channel from sale group by rollup (region, channel)) b), (select count(*) from (select region, channel from sale group by cube (region, channel)) c)"
5|9|12
```

Five, nine, twelve. The cube over three columns would be eight sets, and over six columns
sixty-four — `CUBE` grows fast enough that it is worth counting before you run it on a wide table.

## One scan

Here is the payoff, in the plan:

```console runnable
$ psql -tAq -c "explain (costs off) select region, channel, sum(amount) from sale group by rollup (region, channel)"
MixedAggregate
  Hash Key: region, channel
  Hash Key: region
  Group Key: ()
  ->  Seq Scan on sale
```

One `Seq Scan`, feeding one aggregate node that maintains all three groupings at once. The node is
called `MixedAggregate` because it is doing some of the sets by hashing and some by sorted grouping
in the same pass; which sets go which way is the planner's decision, and with a different table or
different settings you may see a plain `GroupAggregate` or `HashAggregate` instead. What does not
change is the scan count, and that is the number that matters. More on reading these nodes in
[[explain-and-the-planner]].

The cube reads the same way, with one more hashed set:

```console runnable
$ psql -tAq -c "explain (costs off) select region, channel, sum(amount) from sale group by cube (region, channel)"
MixedAggregate
  Hash Key: region, channel
  Hash Key: region
  Hash Key: channel
  Group Key: ()
  ->  Seq Scan on sale
```

## The ambiguity

Look again at the first two rows of the rollup output:

```console
east||40
east||40
```

Two identical lines. One of them is the detail row for `(east, channel is null)` — row 7, whose
channel was never recorded. The other is the east subtotal, where the channel column is null
*because this grouping set does not group by channel at all*. They mean completely different things
and the output cannot tell you which is which. Their relative order is not even defined, since
`order by region, channel` sees the same two values in both.

This is not a quirk of the printing. The two rows really do both contain null in that column. Null
is the value the standard chose to mean "this set does not group by this column", and it collides
with a null that was in the data all along.

## GROUPING

`GROUPING(column)` returns 1 when the current grouping set does **not** include that column, and 0
when it does. It is the only thing that resolves the collision:

```console runnable
$ psql -tA -F '|' -c "select region, channel, grouping(region), grouping(channel), grouping(region, channel), sum(amount) from sale group by rollup (region, channel) order by region, channel"
east||0|1|1|40
east||0|0|0|40
north|shop|0|0|0|30
north|web|0|0|0|150
north||0|1|1|180
south|shop|0|0|0|30
south|web|0|0|0|70
south||0|1|1|100
||1|1|3|320
```

Now the two east rows are distinguishable. The first has `grouping(channel)` of 1, so it is the
subtotal. The second has 0, so it is a real group whose channel value is null. Everything else
follows the same rule — a `north` subtotal is `0|1`, and the grand total is `1|1`.

The third flag column is `GROUPING` given several arguments, which returns one integer whose bits
are the individual flags, leftmost argument in the most significant bit. With two arguments there
are four possible values, and three of them appear above: 0 for a detail row, 1 for a row that
groups region but not channel, and 3 for the grand total which groups neither. The value 2 would
mean channel but not region, which a rollup never produces but a cube does.

Isolate the one region to see the collision and its resolution side by side:

```console runnable
$ psql -tA -F '|' -c "select region, channel, grouping(channel), sum(amount) from sale where region = 'east' group by rollup (region, channel) order by grouping(region), grouping(channel)"
east||0|40
east||1|40
||1|40
```

Three rows, all summing to 40, all with a null channel, and only the flag column says what each one
is. The first is the east detail row, the second is the east subtotal, and the third is the grand
total, which has a null region as well.

`GROUPING` insists on being given something the query actually groups by. Hand it a measure and it
refuses:

```console runnable
$ psql -c "select region, grouping(amount), sum(amount) from sale group by rollup (region)"
ERROR:  arguments to GROUPING must be grouping expressions of the associated query level
LINE 1: select region, grouping(amount), sum(amount) from sale group...
                                ^
```

In a query with a plain `GROUP BY` and no grouping sets it is legal but pointless, because every
column named is always grouped:

```console runnable
$ psql -tA -F '|' -c "select region, grouping(region), sum(amount) from sale group by region order by region"
east|0|40
north|0|180
south|0|100
```

## Ordering a report

Sorting by the grouped columns puts the subtotals in arbitrary places, because their nulls sort
with whatever other nulls are there. Sort by the grouping flags first and the structure comes out
right:

```console runnable
$ psql -tA -F '|' -c "select region, channel, sum(amount) from sale group by rollup (region, channel) order by grouping(region), region, grouping(channel), channel"
east||40
east||40
north|shop|30
north|web|150
north||180
south|shop|30
south|web|70
south||100
||320
```

Read the `ORDER BY` as a sentence: real regions before the grand total, then regions
alphabetically, then within a region the real channels before that region's subtotal, then channels
alphabetically. The east detail row now provably precedes the east subtotal, even though the two
lines print identically.

The same ordering over the cube gives a report with the per-channel block in the middle:

```console runnable
$ psql -tA -F '|' -c "select region, channel, sum(amount) from sale group by cube (region, channel) order by grouping(region), region, grouping(channel), channel"
east||40
east||40
north|shop|30
north|web|150
north||180
south|shop|30
south|web|70
south||100
|shop|60
|web|220
||40
||320
```

## Labelling

A report that a person reads should not print a bare null for either meaning. `CASE` over the
grouping flag handles the subtotals, and `coalesce` handles the genuine nulls:

```console runnable
$ psql -tA -F '|' -c "select case when grouping(region) = 1 then 'ALL' else region end, case when grouping(channel) = 1 then 'ALL' else coalesce(channel, 'unknown') end, sum(amount) from sale group by rollup (region, channel) order by grouping(region), region, grouping(channel), channel"
east|unknown|40
east|ALL|40
north|shop|30
north|web|150
north|ALL|180
south|shop|30
south|web|70
south|ALL|100
ALL|ALL|320
```

Nine rows and not one of them ambiguous. Note the order of the two tests: the grouping flag is
checked first, because a subtotal row's null is not a missing value and must not be labelled
`unknown`.

There is a second approach, which is to remove the null from the data before it is grouped by
putting the `coalesce` in the `GROUP BY` itself:

```console runnable
$ psql -tA -F '|' -c "select region, coalesce(channel,'unknown'), sum(amount) from sale group by rollup (region, coalesce(channel,'unknown')) order by grouping(region), region, grouping(coalesce(channel,'unknown')), 2"
east|unknown|40
east||40
north|shop|30
north|web|150
north||180
south|shop|30
south|web|70
south||100
||320
```

Now a null in the output can only ever mean a subtotal, because the grouped expression cannot
produce one. The expression has to be repeated identically in `GROUP BY` and in `GROUPING`, which is
the cost of doing it this way, and the subtotals are still bare nulls unless you label them too.

## Selecting the subtotals

`HAVING` sees the grouping flags, so a query can keep only the rows from certain sets:

```console runnable
$ psql -tA -F '|' -c "select region, channel, sum(amount) from sale group by cube (region, channel) having grouping(region) = 1 order by grouping(channel), channel"
|shop|60
|web|220
||40
||320
```

Four rows, all of them from the sets that do not group by region — the three per-channel totals
including the null channel, and the grand total. That is a different and cheaper thing than running
a second query, because the aggregation already computed these rows; `HAVING` just discards the
rest.

## Three edges worth knowing

A grouping set element can itself be a parenthesised group, which makes `ROLLUP` treat several
columns as one atom that drops out together:

```console runnable
$ psql -tA -F '|' -c "select region, channel, sum(amount) from sale group by rollup ((region, channel)) order by grouping(region), region, grouping(channel), channel"
east||40
north|shop|30
north|web|150
south|shop|30
south|web|70
||320
```

Two sets, not three — the detail and the grand total, with no regional subtotal, because the inner
parentheses made `(region, channel)` a single element of the rollup.

Repeating a set repeats its rows. Nothing deduplicates:

```console runnable
$ psql -tA -F '|' -c "select region, sum(amount) from sale group by grouping sets ((region), (region)) order by region"
east|40
east|40
north|180
north|180
south|100
south|100
```

And ordinary grouping columns can sit beside a grouping set, which multiplies out — this is a
rollup of channel performed separately within each region, with no grand total, because `region` is
grouped by unconditionally:

```console runnable
$ psql -tA -F '|' -c "select region, channel, sum(amount) from sale group by region, rollup (channel) order by region, grouping(channel), channel"
east||40
east||40
north|shop|30
north|web|150
north||180
south|shop|30
south|web|70
south||100
```

Eight rows, which is the nine of the full rollup minus the grand total.

```quiz
id: gs-what-empty-set-means
question: "In `GROUP BY GROUPING SETS ((region, channel), (region), ())`, what does the empty set produce?"
options:
  - text: "One row for the whole table, the grand total, grouped by nothing"
    correct: true
  - text: "No rows, since it names no columns"
  - text: "One row per region, the same as the second set"
  - text: "An error, because a grouping set must name at least one column"
explain: "Grouping by nothing puts every row in a single group, which is exactly what an aggregate query with no GROUP BY does. Written as a grouping set it contributes that one row to the same result as the other sets."
```

```quiz
id: gs-rollup-vs-cube
question: "How many grouping sets does `ROLLUP (a, b, c)` produce, and how many does `CUBE (a, b, c)`?"
options:
  - text: "Four and eight — rollup drops one column from the right at a time, cube takes every combination"
    correct: true
  - text: "Three and six, one per column in each case"
  - text: "Eight and eight, since both enumerate all the combinations"
  - text: "Four and four, cube being a synonym for rollup with reordered output"
explain: "Rollup over n columns gives n + 1 sets, a hierarchy. Cube over n columns gives 2 to the power of n sets, every subset. The difference is why cube is worth counting before running it on a wide table."
```

```quiz
id: gs-the-ambiguity
question: "Why can a subtotal row be indistinguishable from a detail row in the output?"
options:
  - text: "A column the grouping set does not include comes back null, which collides with a null that was in the data"
    correct: true
  - text: "Because subtotal rows are printed in a different order each time"
  - text: "Because the sum column holds the same value in both"
  - text: "Because psql cannot print subtotal rows differently from detail rows"
explain: "The placeholder for a column this set does not group by is null, and a column whose value is genuinely null produces the same output. Both rows can even carry the same total, as the east rows in this lesson do."
```

```quiz
id: gs-grouping-meaning
question: "What does `GROUPING(channel)` return for a row that comes from a grouping set which does not include channel?"
options:
  - text: "1 — the flag is 1 when the column is absent from the set, and 0 when it is present"
    correct: true
  - text: "0, since the column's value is null in that row"
  - text: "null, matching the column"
  - text: "The number of distinct channels that were collapsed into the row"
explain: "It is a flag about the grouping set, not about the data. One means this row is a subtotal with respect to that column, zero means the row really is grouped by it and the null you see is a value."
```

```quiz
id: gs-bitmask
question: "In a cube over `(region, channel)`, `GROUPING(region, channel)` returns 2 for a row. What kind of row is it?"
options:
  - text: "A per-channel total — channel is grouped and region is not, so only the high bit is set"
    correct: true
  - text: "A per-region total, since the high bit belongs to the leftmost column and that column is region"
  - text: "The grand total, where both columns are absent"
  - text: "A detail row, since 2 is the number of columns being grouped"
explain: "The leftmost argument takes the most significant bit, so 2 is binary 10 — region absent, channel present. That makes it one of the per-channel rows that a cube produces and a rollup of the same two columns never does."
```

```quiz
id: gs-ordering
question: "Why does a report built with ROLLUP usually sort by `grouping(col)` before sorting by `col`?"
options:
  - text: "Because a subtotal's null would otherwise sort with the data's own nulls, scattering the totals"
    correct: true
  - text: "Because ORDER BY cannot name a column that appears in a grouping set"
  - text: "Because grouping() is cheaper to sort on than the column itself"
  - text: "Because the subtotal rows are produced last and must be moved to the front"
explain: "Sorting on the flag first separates the levels, and sorting on the column second orders within a level. It is also the only ordering that puts a region's detail rows reliably before that region's subtotal when the data itself contains nulls."
```

```quiz
id: gs-one-scan
question: "What is the operational argument for GROUPING SETS over a UNION ALL of one query per level?"
options:
  - text: "The table is scanned once and all the sets are maintained in a single aggregate node"
    correct: true
  - text: "The result rows come out in a guaranteed order, which UNION ALL does not give"
  - text: "It avoids the null padding that UNION ALL needs in the columns each level omits"
  - text: "It is the only one of the two that can produce a grand total"
explain: "The plan is the argument. The UNION ALL form shows one Seq Scan per branch; the grouping sets form shows one scan feeding a MixedAggregate that keeps every set at once. On a large table that is the difference between n passes and one."
```

```mistakes
- mistake: "Reading a null in a grouped column as a subtotal marker"
  fix: "It means either a subtotal or a null in the data, and nothing in the row distinguishes them. Use grouping(col), which returns 1 only for the subtotal case."
- mistake: "Ordering a rollup report by the grouped columns alone"
  fix: "Sort by grouping(col) first, then by col. Otherwise the subtotals sort among the data's own nulls and the report comes out shuffled, in an order that can change between runs."
- mistake: "Labelling with coalesce alone, so that every subtotal reads as the missing-value label"
  fix: "Test the grouping flag first and only fall back to coalesce for rows where that flag is 0. A subtotal is not a missing value and should not share its label."
- mistake: "Writing CUBE over many columns without counting the sets"
  fix: "Cube over n columns is 2 to the power of n groupings, so six columns is sixty-four. Use rollup, or an explicit GROUPING SETS list of the handful of levels the report actually shows."
- mistake: "Expecting GROUPING SETS to deduplicate overlapping sets"
  fix: "It does not. Listing the same set twice returns its rows twice, and two shorthands that overlap will both contribute. Write out the sets you want when a rollup and a cube would double something up."
- mistake: "Passing a measure to GROUPING"
  fix: "The argument has to be an expression the query groups by, otherwise the server raises an error about grouping expressions of the associated query level. Grouping flags describe the grouping, not the aggregated values."
- mistake: "Putting coalesce in the SELECT list but not in the GROUP BY when grouping by an expression"
  fix: "The expression you group by and the expression you print must be the same text, and so must the one you hand to GROUPING. Grouping by the raw column while printing coalesce of it silently groups the nulls separately from whatever you substituted."
```

## Practice

```task
id: gs-levels
title: "Three levels from one scan"
goal: |
  In `/home/learner/lab/grouping/sets`, the setup has created `trip (id, depot, mode, miles)` with
  seven rows across three depots and two modes. One trip has no mode recorded.

  Every file in this task is ordered the same way — by `grouping(depot)`, then `depot`, then
  `grouping(mode)`, then `mode` — except the first, which uses the plain column order.

  1. Write `plain.txt`: one line per depot and mode pair, `depot|mode|miles`, ordered by depot then
     mode.
  2. Write `roll.txt`: the detail rows, the per-depot subtotals and the grand total, in one query,
     in the order described above.
  3. Write `cube.txt`: every combination of the two columns, in the same order.
  4. Write `counts.txt`: one line, `plain|roll|cube`, the number of rows each of those three
     groupings produces.
folder: /home/learner/lab/grouping/sets
setup: |
  mkdir -p /home/learner/lab/grouping/sets
  rm -f /home/learner/lab/grouping/sets/*.txt
  psql -q -c "DROP TABLE IF EXISTS trip CASCADE" \
    -c "CREATE TABLE trip (id int PRIMARY KEY, depot text, mode text, miles int)" \
    -c "INSERT INTO trip VALUES (1,'alpha','van',12),(2,'alpha','van',8),(3,'alpha','bike',5),(4,'beta','van',20),(5,'beta','bike',3),(6,'beta','bike',7),(7,'gamma',NULL,15)"
  psql -q -c "ANALYZE trip"
hints:
  - "ROLLUP of two columns is three grouping sets, and CUBE of two columns is four."
  - "A subquery in the FROM list can be counted without repeating the aggregate, since only the grouped columns are needed."
  - "Two of the output lines are identical on purpose, and the ordering is what makes which is which well defined."
checks:
  - name: "The pairs that exist"
    run: cat /home/learner/lab/grouping/sets/plain.txt
    expect: |
      alpha|bike|5
      alpha|van|20
      beta|bike|10
      beta|van|20
      gamma||15
  - name: "Detail, subtotals and the total"
    run: cat /home/learner/lab/grouping/sets/roll.txt
    expect: |
      alpha|bike|5
      alpha|van|20
      alpha||25
      beta|bike|10
      beta|van|20
      beta||30
      gamma||15
      gamma||15
      ||70
  - name: "Every combination"
    run: cat /home/learner/lab/grouping/sets/cube.txt
    expect: |
      alpha|bike|5
      alpha|van|20
      alpha||25
      beta|bike|10
      beta|van|20
      beta||30
      gamma||15
      gamma||15
      |bike|15
      |van|40
      ||15
      ||70
  - name: "Five, nine, twelve"
    run: cat /home/learner/lab/grouping/sets/counts.txt
    expect: "5|9|12"
solution: |
  cd /home/learner/lab/grouping/sets
  psql -tA -F '|' -c "select depot, mode, sum(miles) from trip group by depot, mode order by depot, mode" > plain.txt
  psql -tA -F '|' -c "select depot, mode, sum(miles) from trip group by rollup (depot, mode) order by grouping(depot), depot, grouping(mode), mode" > roll.txt
  psql -tA -F '|' -c "select depot, mode, sum(miles) from trip group by cube (depot, mode) order by grouping(depot), depot, grouping(mode), mode" > cube.txt
  psql -tA -F '|' -c "select (select count(*) from (select depot, mode from trip group by depot, mode) a), (select count(*) from (select depot, mode from trip group by rollup (depot, mode)) b), (select count(*) from (select depot, mode from trip group by cube (depot, mode)) c)" > counts.txt
  cat plain.txt roll.txt cube.txt counts.txt
```

```task
id: gs-telling-them-apart
title: "Which row is a subtotal"
goal: |
  In `/home/learner/lab/grouping/flags`, the setup has created the same `trip` table. The gamma
  depot's one trip has no mode, so a rollup produces two gamma lines that print identically.

  1. Write `flags.txt`: the rollup of depot and mode with three extra columns between the mode and
     the total — `grouping(depot)`, `grouping(mode)`, and `grouping` of both together as one
     integer. Order by `grouping(depot)`, `depot`, `grouping(mode)`, `mode`.
  2. Write `amb.txt`: the gamma depot only, `depot|mode|flag|miles`, where the flag is
     `grouping(mode)`, ordered by `grouping(depot)` then `grouping(mode)`. Three lines, all
     totalling the same number, all with an empty mode.
  3. Write `label.txt`: the same rollup as the first file, but with no bare nulls — a column the
     grouping set left out reads `ALL`, and a mode that is genuinely missing reads `unknown`.
     Same ordering, three columns only.
  4. Write `err.txt`: run a rollup that asks for `grouping(miles)`, send both streams to the file
     through a counter, and leave the count of lines mentioning that the arguments must be grouping
     expressions. The file should contain `1`.
folder: /home/learner/lab/grouping/flags
setup: |
  mkdir -p /home/learner/lab/grouping/flags
  rm -f /home/learner/lab/grouping/flags/*.txt
  psql -q -c "DROP TABLE IF EXISTS trip CASCADE" \
    -c "CREATE TABLE trip (id int PRIMARY KEY, depot text, mode text, miles int)" \
    -c "INSERT INTO trip VALUES (1,'alpha','van',12),(2,'alpha','van',8),(3,'alpha','bike',5),(4,'beta','van',20),(5,'beta','bike',3),(6,'beta','bike',7),(7,'gamma',NULL,15)"
  psql -q -c "ANALYZE trip"
hints:
  - "GROUPING takes one or more arguments; with several it returns one integer whose bits are the individual flags, leftmost argument highest."
  - "Test the grouping flag before falling back to coalesce, or every subtotal will be labelled as a missing value."
  - "An error goes to the standard error stream, so redirect it with 2>&1 before the pipe that counts the lines."
checks:
  - name: "A flag column per grouped column"
    run: cat /home/learner/lab/grouping/flags/flags.txt
    expect: |
      alpha|bike|0|0|0|5
      alpha|van|0|0|0|20
      alpha||0|1|1|25
      beta|bike|0|0|0|10
      beta|van|0|0|0|20
      beta||0|1|1|30
      gamma||0|0|0|15
      gamma||0|1|1|15
      ||1|1|3|70
  - name: "Three rows that print the same"
    run: cat /home/learner/lab/grouping/flags/amb.txt
    expect: |
      gamma||0|15
      gamma||1|15
      ||1|15
  - name: "Nothing left ambiguous"
    run: cat /home/learner/lab/grouping/flags/label.txt
    expect: |
      alpha|bike|5
      alpha|van|20
      alpha|ALL|25
      beta|bike|10
      beta|van|20
      beta|ALL|30
      gamma|unknown|15
      gamma|ALL|15
      ALL|ALL|70
  - name: "GROUPING refuses a measure"
    run: cat /home/learner/lab/grouping/flags/err.txt
    expect: "1"
solution: |
  cd /home/learner/lab/grouping/flags
  psql -tA -F '|' -c "select depot, mode, grouping(depot), grouping(mode), grouping(depot, mode), sum(miles) from trip group by rollup (depot, mode) order by grouping(depot), depot, grouping(mode), mode" > flags.txt
  psql -tA -F '|' -c "select depot, mode, grouping(mode), sum(miles) from trip where depot = 'gamma' group by rollup (depot, mode) order by grouping(depot), grouping(mode)" > amb.txt
  psql -tA -F '|' -c "select case when grouping(depot) = 1 then 'ALL' else depot end, case when grouping(mode) = 1 then 'ALL' else coalesce(mode, 'unknown') end, sum(miles) from trip group by rollup (depot, mode) order by grouping(depot), depot, grouping(mode), mode" > label.txt
  psql -c "select depot, grouping(miles), sum(miles) from trip group by rollup (depot)" 2>&1 | grep -c 'must be grouping expressions' > err.txt
  cat flags.txt amb.txt label.txt err.txt
```

```task
id: gs-shaping-a-report
title: "Only the lines the report wants"
goal: |
  In `/home/learner/lab/grouping/report`, the setup has created the same `trip` table.

  1. Write `subs.txt`: from a cube of depot and mode, keep only the rows whose grouping set leaves
     depot out. Three columns, ordered by `grouping(mode)` then `mode`. Four lines.
  2. Write `partial.txt`: group by depot unconditionally and roll up mode inside it, so that each
     depot gets its own subtotal and there is no grand total. Order by `depot`, then
     `grouping(mode)`, then `mode`.
  3. Write `coal.txt`: the full rollup again, but grouping by the mode with the missing one already
     replaced by `unknown`, so that a null in the output can only mean a subtotal. Order by
     `grouping(depot)`, `depot`, the grouping flag of the replaced expression, and then the second
     output column by its position.
  4. Write `sets.txt`: one query producing exactly the per-depot totals, the per-mode totals and the
     grand total, with no detail rows at all. Order by `grouping(depot)`, `depot`,
     `grouping(mode)`, `mode`. Seven lines.
folder: /home/learner/lab/grouping/report
setup: |
  mkdir -p /home/learner/lab/grouping/report
  rm -f /home/learner/lab/grouping/report/*.txt
  psql -q -c "DROP TABLE IF EXISTS trip CASCADE" \
    -c "CREATE TABLE trip (id int PRIMARY KEY, depot text, mode text, miles int)" \
    -c "INSERT INTO trip VALUES (1,'alpha','van',12),(2,'alpha','van',8),(3,'alpha','bike',5),(4,'beta','van',20),(5,'beta','bike',3),(6,'beta','bike',7),(7,'gamma',NULL,15)"
  psql -q -c "ANALYZE trip"
hints:
  - "HAVING can test a grouping flag, which selects whole grouping sets rather than individual rows."
  - "An ordinary grouping column written beside a ROLLUP applies to every set the rollup produces."
  - "When you group by an expression, the same expression has to appear in GROUP BY, in GROUPING and in the select list."
checks:
  - name: "The sets that ignore the depot"
    run: cat /home/learner/lab/grouping/report/subs.txt
    expect: |
      |bike|15
      |van|40
      ||15
      ||70
  - name: "A rollup inside each depot"
    run: cat /home/learner/lab/grouping/report/partial.txt
    expect: |
      alpha|bike|5
      alpha|van|20
      alpha||25
      beta|bike|10
      beta|van|20
      beta||30
      gamma||15
      gamma||15
  - name: "Null now means subtotal and nothing else"
    run: cat /home/learner/lab/grouping/report/coal.txt
    expect: |
      alpha|bike|5
      alpha|van|20
      alpha||25
      beta|bike|10
      beta|van|20
      beta||30
      gamma|unknown|15
      gamma||15
      ||70
  - name: "Two summaries and a total, no detail"
    run: cat /home/learner/lab/grouping/report/sets.txt
    expect: |
      alpha||25
      beta||30
      gamma||15
      |bike|15
      |van|40
      ||15
      ||70
solution: |
  cd /home/learner/lab/grouping/report
  psql -tA -F '|' -c "select depot, mode, sum(miles) from trip group by cube (depot, mode) having grouping(depot) = 1 order by grouping(mode), mode" > subs.txt
  psql -tA -F '|' -c "select depot, mode, sum(miles) from trip group by depot, rollup (mode) order by depot, grouping(mode), mode" > partial.txt
  psql -tA -F '|' -c "select depot, coalesce(mode,'unknown'), sum(miles) from trip group by rollup (depot, coalesce(mode,'unknown')) order by grouping(depot), depot, grouping(coalesce(mode,'unknown')), 2" > coal.txt
  psql -tA -F '|' -c "select depot, mode, sum(miles) from trip group by grouping sets ((depot), (mode), ()) order by grouping(depot), depot, grouping(mode), mode" > sets.txt
  cat subs.txt partial.txt coal.txt sets.txt
```
