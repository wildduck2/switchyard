---
id: the-aggregate-functions
title: "The aggregate functions"
summary: "The five everyone uses and the dozen nobody remembers: what count, sum, avg, min and max return, which of them skip the missing values and which cannot, the types they come back as and the integer division that catches a hand-rolled average, DISTINCT inside an aggregate, the boolean and bit aggregates, the sample and population forms of the standard deviation and the null one of them returns for a single row, the ordered-set aggregates that give you a median and a mode, and the one case where max reads a single index entry instead of the whole table."
minutes: 22
objectives:
  - Use count, sum, avg, min and max, and say which rows each one looks at
  - Read what every aggregate returns when its group is empty
  - Name the type each aggregate returns, and avoid the integer division that spoils a hand-rolled average
  - Apply DISTINCT inside an aggregate
  - Use the boolean, bit and statistical aggregates
  - Compute a median and a mode with an ordered-set aggregate
sources:
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
  - title: "PostgreSQL numeric types"
    url: https://www.postgresql.org/docs/18/datatype-numeric.html
resources:
  - title: "PostgreSQL ordered-set aggregates"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html#FUNCTIONS-ORDEREDSET-TABLE
    kind: reference
    note: "percentile_cont, percentile_disc and mode, with the WITHIN GROUP syntax they all take."
  - title: "PostgreSQL conditional expressions"
    url: https://www.postgresql.org/docs/18/functions-conditional.html
    kind: reference
    note: "coalesce, greatest and least, which are row-wise and are regularly confused with min and max."
---

The last lesson was about what a group is. This one is about what you can ask of one.

Six readings from three sites, with one missing temperature and one missing flag:

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS reading CASCADE" \
  -c "CREATE TABLE reading (id int PRIMARY KEY, site text, taken date, temp numeric(5,2), ok boolean, flags int)" \
  -c "INSERT INTO reading VALUES (1,'alpha','2026-03-01',12.50,true,1),(2,'alpha','2026-03-02',14.00,true,3),(3,'alpha','2026-03-03',NULL,false,2),(4,'beta','2026-03-01',8.25,true,5),(5,'beta','2026-03-02',9.75,NULL,4),(6,'gamma','2026-03-01',20.00,false,4)"
$ psql -q -c "ANALYZE reading"
$ psql -c "select * from reading order by id"
 id | site  |   taken    | temp  | ok | flags
----+-------+------------+-------+----+-------
  1 | alpha | 2026-03-01 | 12.50 | t  |     1
  2 | alpha | 2026-03-02 | 14.00 | t  |     3
  3 | alpha | 2026-03-03 |       | f  |     2
  4 | beta  | 2026-03-01 |  8.25 | t  |     5
  5 | beta  | 2026-03-02 |  9.75 |    |     4
  6 | gamma | 2026-03-01 | 20.00 | f  |     4
(6 rows)
```

## The five

```console runnable
$ psql -c "select count(*) as n, count(temp) as temps, sum(temp), avg(temp), min(temp), max(temp) from reading"
 n | temps |  sum  |         avg         | min  |  max
---+-------+-------+---------------------+------+-------
 6 |     5 | 64.50 | 12.9000000000000000 | 8.25 | 20.00
(1 row)
```

Six rows, five temperatures, and every one of the four value aggregates computed over those five. **Every aggregate except `count(*)` ignores rows where its argument is null.** That is not a special case bolted on; it is the defining behaviour, and it is what makes `avg` 12.9 rather than something divided by six.

`count` is the one with two faces. `count(*)` counts rows and takes no argument, so there is nothing for it to skip. `count(temp)` counts rows whose temperature is present. The next lesson is entirely about the gap between them.

`min` and `max` work on anything with an ordering, not only numbers:

```console runnable
$ psql -tA -F '|' -c "select min(site), max(site), min(taken), max(taken) from reading"
alpha|gamma|2026-03-01|2026-03-03
```

Text by collation, dates by date. They are not `greatest` and `least`, which compare several values *within one row* and are a different kind of function entirely:

```console runnable
$ psql -tA -F '|' -c "select greatest(1,5,3), least(1,5,3)"
5|1
```

Passing two columns to `max` says so plainly:

```console runnable
$ psql -c "select max(temp, flags) from reading"
ERROR:  function max(numeric, integer) does not exist
LINE 1: select max(temp, flags) from reading
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

## What they return for nothing

```console runnable
$ psql -c "select count(*), count(temp), sum(temp), avg(temp), min(temp), max(temp) from reading where site = 'delta'"
 count | count | sum | avg | min | max
-------+-------+-----+-----+-----+-----
     0 |     0 |     |     |     |
(1 row)
```

No site is called `delta`, so the group is empty, and that single row is the implicit group from the last lesson. **The two counts are zero; everything else is null.**

```console runnable
$ psql -tA -F '|' -c "select count(*) is null, sum(temp) is null, avg(temp) is null, min(temp) is null, max(temp) is null from reading where site = 'delta'"
f|t|t|t|t
```

A sum of no numbers being null rather than zero surprises people every time. The argument for it is that a sum of nothing is not a known quantity of nothing, and SQL declines to invent one. The argument against is every financial report ever written, which is why `coalesce` is standard equipment around a sum:

```console runnable
$ psql -tA -F '|' -c "select coalesce(sum(temp),0), count(*) from reading where site = 'delta'"
0|0
```

Note that this only rescues an *empty* group. A group that does not exist at all — the `GROUP BY` case from the last lesson — produces no row for `coalesce` to act on, and needs an outer join instead.

## Types, and the division that goes wrong

```console runnable
$ psql -c "select pg_typeof(count(*)) as c, pg_typeof(sum(flags)) as sum_int, pg_typeof(avg(flags)) as avg_int, pg_typeof(sum(temp)) as sum_num, pg_typeof(min(site)) as min_text, pg_typeof(max(taken)) as max_date from reading"
   c    | sum_int | avg_int | sum_num | min_text | max_date
--------+---------+---------+---------+----------+----------
 bigint | bigint  | numeric | numeric | text     | date
(1 row)
```

Three rules worth memorising. `count` always returns `bigint`, whatever it counts. `sum` of an integer type widens — `integer` to `bigint`, `bigint` to `numeric` — so that a large total cannot overflow. `avg` of any integer type returns `numeric`, because the true average of integers usually is not one. `min` and `max` return the type they were given.

The `bigint` from `count` is what breaks an average written by hand:

```console runnable
$ psql -tA -F '|' -c "select sum(flags), count(*), sum(flags)/count(*), round(sum(flags)::numeric/count(*),4) from reading"
19|6|3|3.1667
```

Nineteen over six is three, because both operands are `bigint` and integer division truncates. The fourth column casts first and gets 3.1667, and `avg(flags)` would have given the same thing without the cast. **If you find yourself dividing a sum by a count, use `avg`; if you cannot, cast one side to `numeric` first.** [[type-conversion]] has the general rule this is an instance of.

## The nulls again, concretely

Site `alpha` has three rows and two temperatures:

```console runnable
$ psql -tA -F '|' -c "select sum(temp), count(temp), count(*), round(avg(temp),4), round(sum(temp)/count(*),4) from reading where site = 'alpha'"
26.50|2|3|13.2500|8.8333
```

`avg` is 13.25, the sum over the rows that had a value. The last column divides by `count(*)` instead and gets 8.8333, which is the answer to a different question: the average treating the missing reading as a zero. Both are defensible positions about the data; only one of them is what `avg` means, and the difference is invisible until someone checks.

## DISTINCT inside an aggregate

```console runnable
$ psql -tA -F '|' -c "select sum(flags), sum(distinct flags), count(flags), count(distinct flags) from reading"
19|15|6|5
```

The flags are 1, 3, 2, 5, 4, 4. Summing them gives 19; summing the five distinct values gives 15. `DISTINCT` inside the parentheses applies to that aggregate alone, which is a different thing from the `SELECT DISTINCT` that deduplicates whole output rows. `count(DISTINCT …)` is the common one by a wide margin; `sum(DISTINCT …)` is almost always a mistake, as the fan-out lesson in [[joins]] showed.

## Booleans and bits

```console runnable
$ psql -c "select site, bool_and(ok), bool_or(ok), count(ok) from reading group by site order by site"
 site  | bool_and | bool_or | count
-------+----------+---------+-------
 alpha | f        | t       |     3
 beta  | t        | t       |     1
 gamma | f        | f       |     1
(3 rows)
```

`bool_and` is true when every non-null value in the group is true, `bool_or` when at least one is. `every` is a spelling of `bool_and` required by the standard, and does the same thing.

Look at `beta`: `bool_and` says true, and the count says it saw one value. The other `beta` row has no `ok` at all, and was skipped like any null. **A `bool_and` of true does not mean every row passed; it means every row that had an answer passed.** Compare the two counts when that distinction matters:

```console runnable
$ psql -tA -F '|' -c "select bool_and(ok), bool_or(ok), every(ok), count(ok), count(*) from reading"
f|t|f|5|6
```

The bit aggregates fold the group with the bitwise operators:

```console runnable
$ psql -tA -F '|' -c "select bit_and(flags), bit_or(flags), bit_xor(flags) from reading"
0|7|5
```

`bit_or` of 1, 3, 2, 5, 4, 4 is 7, which is the set of bits any row used. These matter when an integer column is a packed set of flags, and they are the fastest way to ask whether any row set a particular bit.

## Spread

```console runnable
$ psql -c "select round(stddev_samp(temp),4) as s_samp, round(stddev_pop(temp),4) as s_pop, round(var_samp(temp),4) as v_samp, round(var_pop(temp),4) as v_pop from reading"
 s_samp | s_pop  | v_samp  |  v_pop
--------+--------+---------+---------
 4.5641 | 4.0823 | 20.8313 | 16.6650
(1 row)
```

The `_samp` forms divide by n minus one and treat the rows as a sample of something larger; the `_pop` forms divide by n and treat them as the whole population. `stddev` and `variance` with no suffix are aliases for the sample forms, which is the right default for measurements and the wrong one if your table genuinely is the entire population.

The difference bites hardest at one row:

```console runnable
$ psql -tA -F '|' -c "select stddev_samp(temp) is null, stddev_pop(temp), var_samp(temp) is null from reading where site = 'gamma'"
t|0|t
```

A sample standard deviation of one observation is null, because dividing by n minus one divides by zero. The population form says zero. A report that shows a blank where a site has a single reading is almost always this, and `coalesce` around it is the fix.

## Median, quartiles and the commonest value

These take their ordering outside the parentheses, in a `WITHIN GROUP` clause, which is what makes them *ordered-set* aggregates:

```console runnable
$ psql -c "select percentile_cont(0.5) within group (order by temp) as med_cont, percentile_disc(0.5) within group (order by temp) as med_disc, mode() within group (order by site) as commonest from reading"
 med_cont | med_disc | commonest
----------+----------+-----------
     12.5 |    12.50 | alpha
(1 row)
```

`percentile_cont` interpolates between the two values either side of the position and may return something that is not in the data; `percentile_disc` returns an actual value from the column. Here the five temperatures put a real value at the midpoint, so the two agree apart from the type — `percentile_cont` returns `double precision` for a numeric input, which is why one prints 12.5 and the other 12.50.

`mode()` returns the most frequent value, and the `ORDER BY` inside it names the column rather than deciding anything; ties are broken arbitrarily.

Asking for several percentiles at once takes an array and returns one:

```console runnable
$ psql -tA -c "select percentile_cont(array[0.25,0.5,0.75]) within group (order by temp) from reading"
{9.75,12.5,14}
```

There is no `median` function in PostgreSQL. `percentile_cont(0.5) WITHIN GROUP (ORDER BY x)` is it, and writing a small SQL function to shorten that is a reasonable thing to do once per database.

## When max reads one row

An aggregate normally reads everything in the group. `min` and `max` over a single indexed column are the exception, because the answer is at one end of the index. The table here has six rows, so the planner correctly ignores the index; turning the alternative off shows the shape it would use:

```console runnable
$ psql -c "CREATE INDEX reading_temp_idx ON reading (temp)"
CREATE INDEX
$ psql -tAq -c "set enable_seqscan = off" -c "explain select max(temp) from reading"
Result  (cost=2.55..2.56 rows=1 width=32)
  InitPlan 1
    ->  Limit  (cost=0.13..2.55 rows=1 width=6)
          ->  Index Only Scan Backward using reading_temp_idx on reading  (cost=0.13..12.22 rows=5 width=6)
                Index Cond: (temp IS NOT NULL)
```

The `Limit` over a backward index scan is the whole computation: read the last entry and stop. On a large table that is the difference between milliseconds and minutes. It applies to `min` and `max` of a plain column only — not to an expression, not to two aggregates at once in some versions, and never to `sum`, `avg` or `count`, which have to see everything. The `Index Cond` excluding nulls is there because the aggregate skips them, and a null sorts to one end.

## When an aggregate does not exist

The error is the ordinary function-resolution one:

```console runnable
$ psql -c "select avg(taken) from reading"
ERROR:  function avg(date) does not exist
LINE 1: select avg(taken) from reading
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

There is no average of dates, though there is an average of the intervals between them once you subtract. `sum(text)` fails the same way. Read it as "no such function for that type" rather than "that aggregate is broken", and the fix is usually a cast or a different aggregate — [[functions-and-operators]] covers the resolution rules behind the message.

```quiz
id: ag-skip-nulls
question: "Which of these looks at rows whose argument is null?"
options:
  - text: "count(*), which has no argument to be null"
    correct: true
  - text: "sum, which treats a missing value as zero"
  - text: "avg, which divides by the row count"
  - text: "min, which returns null if any value is missing"
explain: "Every aggregate but count(*) skips the nulls. sum does not add a zero for them, avg does not count them in its divisor, and min and max ignore them rather than being poisoned by them."
```

```quiz
id: ag-empty-group
question: "A group turns out to be empty. What do count(*) and sum return?"
options:
  - text: "count(*) returns 0 and sum returns null"
    correct: true
  - text: "Both return 0"
  - text: "Both return null"
  - text: "count(*) returns null and sum returns 0"
explain: "A sum of no numbers is not a known zero, so SQL declines to invent one. coalesce around the sum is the usual fix, and it only helps when a row comes back at all: a GROUP BY over no rows produces no row to coalesce."
```

```quiz
id: ag-int-division
question: "`sum(flags)/count(*)` gives 3 where `avg(flags)` gives 3.1666. Why?"
options:
  - text: "sum of an integer column is bigint and count is bigint, so the division is integer division and truncates"
    correct: true
  - text: "avg rounds up and the division rounds down"
  - text: "count(*) counted a row that sum skipped"
  - text: "avg uses double precision and the division uses numeric"
explain: "count always returns bigint and sum of an integer widens to bigint. Cast one side to numeric, or just use avg, which returns numeric for any integer input precisely so this does not arise."
```

```quiz
id: ag-bool-and
question: "`bool_and(ok)` returns true for a group. What does that tell you?"
options:
  - text: "Every row that had a value for ok had true; rows with no value were skipped"
    correct: true
  - text: "Every row in the group had ok set to true"
  - text: "At least one row had ok set to true"
  - text: "No row in the group had ok set to false or null"
explain: "It is the same null-skipping rule as everywhere else. Compare count(ok) with count(*) when the difference between all rows and all answered rows matters."
```

```quiz
id: ag-stddev-one-row
question: "Why does stddev_samp return null for a group with one row, while stddev_pop returns 0?"
options:
  - text: "The sample form divides by n minus one, which is zero for one row; the population form divides by n"
    correct: true
  - text: "The sample form requires at least two distinct values, not two rows"
  - text: "stddev_pop is the only form defined for numeric columns"
  - text: "The sample form returns null whenever the variance is zero"
explain: "stddev and variance with no suffix are the sample forms, so a single-row group gives a blank in a report that looks like missing data. Decide which form your data calls for, and coalesce the result if a zero reads better than a blank."
```

```quiz
id: ag-percentile
question: "How does percentile_cont(0.5) differ from percentile_disc(0.5)?"
options:
  - text: "percentile_cont interpolates and may return a value not present in the column; percentile_disc returns an actual value from it"
    correct: true
  - text: "percentile_cont works on numbers only and percentile_disc on any ordered type, which is otherwise the same calculation"
  - text: "percentile_disc is the sample form and percentile_cont the population form"
  - text: "They differ only in the type returned"
explain: "Both take their ordering in a WITHIN GROUP clause, which is what an ordered-set aggregate is. There is no median function in PostgreSQL; percentile_cont(0.5) WITHIN GROUP (ORDER BY x) is how you write one."
```

```quiz
id: ag-max-index
question: "Why can `max(temp)` read a single index entry when `avg(temp)` cannot?"
options:
  - text: "The largest value sits at one end of an index on that column, so a backward scan with a limit of one answers it"
    correct: true
  - text: "max is computed from the table statistics rather than the data"
  - text: "avg is not allowed to use an index at all, by definition"
  - text: "max caches its result, and avg does not"
explain: "The plan shows a Limit over an Index Only Scan Backward inside an InitPlan. It applies to a plain column only, and an average has to see every value, so no index can shortcut it."
```

```mistakes
- **Expecting `sum` of an empty group to be zero.** It is null; wrap it in `coalesce` when a report needs a number.
- **Dividing a sum by a count by hand.** Both are `bigint`, so the division truncates. Use `avg`, or cast.
- **Reading `avg` as "total over rows".** It is total over rows *that had a value*, which is a different number whenever anything is missing.
- **Treating `bool_and` as "every row passed".** Rows with no value were skipped.
- **Using `stddev` on a one-row group and reporting the blank.** The sample form is undefined there; `stddev_pop` gives zero.
- **Confusing `min`/`max` with `least`/`greatest`.** One folds a column down a group, the other compares values across one row.
- **Reaching for `sum(DISTINCT …)`.** Almost always a patch over a join that duplicated rows.
- **Looking for a `median` function.** It is `percentile_cont(0.5) WITHIN GROUP (ORDER BY …)`.
- **Assuming an index helps every aggregate.** Only `min` and `max` of a plain column get the one-entry read.
```

## Practice

```task
id: ag-the-five
title: "The five, and what they say about nothing"
goal: |
  In `/home/learner/lab/grouping/aggregates`, the setup has created
  `reading (id, site, taken, temp, ok, flags)` with six rows, of which one has no temperature and
  one has no `ok` value.

  1. Write `five.txt`: one line, `rows|temps|sum|avg|min|max`, over the whole table — the row
     count, the number of rows with a temperature, the total, the average rounded to four decimal
     places, and the lowest and highest.
  2. Write `empty.txt`: one line, `a|b|c|d`, over the rows whose site is `delta`, of which there
     are none — the row count, and then whether the sum, the average and the minimum are each null.
  3. Write `types.txt`: one line, `a|b|c|d`, the type returned by `count(*)`, by the sum of the
     integer column, by the average of that same integer column, and by the sum of the numeric one.
  4. Write `alpha.txt`: one line, `sum|temps|rows|avg|over_rows`, for site `alpha` only — the total,
     the number of temperatures, the number of rows, the average rounded to four places, and the
     total divided by the row count rounded to four places. The last two disagree.
folder: /home/learner/lab/grouping/aggregates
setup: |
  mkdir -p /home/learner/lab/grouping/aggregates
  rm -f /home/learner/lab/grouping/aggregates/*.txt
  psql -q -c "DROP TABLE IF EXISTS reading CASCADE" \
    -c "CREATE TABLE reading (id int PRIMARY KEY, site text, taken date, temp numeric(5,2), ok boolean, flags int)" \
    -c "INSERT INTO reading VALUES (1,'alpha','2026-03-01',12.50,true,1),(2,'alpha','2026-03-02',14.00,true,3),(3,'alpha','2026-03-03',NULL,false,2),(4,'beta','2026-03-01',8.25,true,5),(5,'beta','2026-03-02',9.75,NULL,4),(6,'gamma','2026-03-01',20.00,false,4)"
  psql -q -c "ANALYZE reading"
hints:
  - "count(*) counts rows; everything else looks only at the rows where its argument has a value."
  - "A sum of nothing is null, and a count of nothing is zero."
  - "pg_typeof around an aggregate call names the type it returns."
checks:
  - name: "Six rows, five temperatures"
    run: cat /home/learner/lab/grouping/aggregates/five.txt
    expect: "6|5|64.50|12.9000|8.25|20.00"
  - name: "Zero and three nulls"
    run: cat /home/learner/lab/grouping/aggregates/empty.txt
    expect: "0|t|t|t"
  - name: "bigint, bigint, numeric, numeric"
    run: cat /home/learner/lab/grouping/aggregates/types.txt
    expect: "bigint|bigint|numeric|numeric"
  - name: "The average and the total over rows disagree"
    run: cat /home/learner/lab/grouping/aggregates/alpha.txt
    expect: "26.50|2|3|13.2500|8.8333"
solution: |
  cd /home/learner/lab/grouping/aggregates
  psql -tA -F '|' -c "select count(*), count(temp), sum(temp), round(avg(temp),4), min(temp), max(temp) from reading" > five.txt
  psql -tA -F '|' -c "select count(*), sum(temp) is null, avg(temp) is null, min(temp) is null from reading where site = 'delta'" > empty.txt
  psql -tA -F '|' -c "select pg_typeof(count(*)), pg_typeof(sum(flags)), pg_typeof(avg(flags)), pg_typeof(sum(temp)) from reading" > types.txt
  psql -tA -F '|' -c "select sum(temp), count(temp), count(*), round(avg(temp),4), round(sum(temp)/count(*),4) from reading where site = 'alpha'" > alpha.txt
  cat five.txt empty.txt types.txt alpha.txt
```

```task
id: ag-division-and-distinct
title: "Integer division, DISTINCT, and a report per site"
goal: |
  In `/home/learner/lab/grouping/division`, the setup has created the same `reading` table.

  1. Write `div.txt`: one line, `sum|rows|quotient|cast`, the total of the integer `flags` column,
     the row count, those two divided directly, and the same division with the numerator cast to
     numeric and rounded to four places. The third and fourth disagree.
  2. Write `dist.txt`: one line, `a|b|c|d`, the sum of `flags`, the sum of its distinct values, the
     count of its values and the count of its distinct values.
  3. Write `report.txt`: one line per site, `site|rows|temps|mean|low|high`, with the mean rounded
     to two places, in site order.
  4. Write `bools.txt`: one line per site, `site|all|any|answered`, being whether every answered
     row is true, whether any is, and how many rows had an answer, in site order.
folder: /home/learner/lab/grouping/division
setup: |
  mkdir -p /home/learner/lab/grouping/division
  rm -f /home/learner/lab/grouping/division/*.txt
  psql -q -c "DROP TABLE IF EXISTS reading CASCADE" \
    -c "CREATE TABLE reading (id int PRIMARY KEY, site text, taken date, temp numeric(5,2), ok boolean, flags int)" \
    -c "INSERT INTO reading VALUES (1,'alpha','2026-03-01',12.50,true,1),(2,'alpha','2026-03-02',14.00,true,3),(3,'alpha','2026-03-03',NULL,false,2),(4,'beta','2026-03-01',8.25,true,5),(5,'beta','2026-03-02',9.75,NULL,4),(6,'gamma','2026-03-01',20.00,false,4)"
  psql -q -c "ANALYZE reading"
hints:
  - "count returns bigint and the sum of an integer column widens to bigint, so the plain division truncates."
  - "DISTINCT inside the parentheses applies to that one aggregate."
  - "One site has three rows but only one answered boolean, which is why its two numbers differ."
checks:
  - name: "Three against 3.1667"
    run: cat /home/learner/lab/grouping/division/div.txt
    expect: "19|6|3|3.1667"
  - name: "One flag value appears twice"
    run: cat /home/learner/lab/grouping/division/dist.txt
    expect: "19|15|6|5"
  - name: "One line per site"
    run: cat /home/learner/lab/grouping/division/report.txt
    expect: |
      alpha|3|2|13.25|12.50|14.00
      beta|2|2|9.00|8.25|9.75
      gamma|1|1|20.00|20.00|20.00
  - name: "The site where all means all who answered"
    run: cat /home/learner/lab/grouping/division/bools.txt
    expect: |
      alpha|f|t|3
      beta|t|t|1
      gamma|f|f|1
solution: |
  cd /home/learner/lab/grouping/division
  psql -tA -F '|' -c "select sum(flags), count(*), sum(flags)/count(*), round(sum(flags)::numeric/count(*),4) from reading" > div.txt
  psql -tA -F '|' -c "select sum(flags), sum(distinct flags), count(flags), count(distinct flags) from reading" > dist.txt
  psql -tA -F '|' -c "select site, count(*), count(temp), round(avg(temp),2), min(temp), max(temp) from reading group by site order by site" > report.txt
  psql -tA -F '|' -c "select site, bool_and(ok), bool_or(ok), count(ok) from reading group by site order by site" > bools.txt
  cat div.txt dist.txt report.txt bools.txt
```

```task
id: ag-spread-and-position
title: "Spread, position, and the plan that reads one index entry"
goal: |
  In `/home/learner/lab/grouping/spread`, the setup has created the same `reading` table.

  1. Write `spread.txt`: one line, `s_samp|s_pop|v_samp|v_pop`, the sample and population standard
     deviations and variances of the temperature, each rounded to four places.
  2. Write `one.txt`: one line, `a|b|c`, for the site with a single reading — whether the sample
     standard deviation is null, what the population form returns, and whether the sample variance
     is null.
  3. Write `pos.txt`: one line, `cont|disc|mode`, the median by interpolation, the median taken
     from the data, and the commonest site name. Then write `quart.txt`: one line, the first,
     second and third quartiles of the temperature asked for in a single call.
  4. Create an index on the temperature, then write `plan.txt`: one line, the number of lines in
     the plan of a query for the highest temperature that mention a backward index-only scan, with
     sequential scans turned off for that one session so the planner has to show its alternative.
folder: /home/learner/lab/grouping/spread
setup: |
  mkdir -p /home/learner/lab/grouping/spread
  rm -f /home/learner/lab/grouping/spread/*.txt
  psql -q -c "DROP TABLE IF EXISTS reading CASCADE" \
    -c "CREATE TABLE reading (id int PRIMARY KEY, site text, taken date, temp numeric(5,2), ok boolean, flags int)" \
    -c "INSERT INTO reading VALUES (1,'alpha','2026-03-01',12.50,true,1),(2,'alpha','2026-03-02',14.00,true,3),(3,'alpha','2026-03-03',NULL,false,2),(4,'beta','2026-03-01',8.25,true,5),(5,'beta','2026-03-02',9.75,NULL,4),(6,'gamma','2026-03-01',20.00,false,4)"
  psql -q -c "ANALYZE reading"
hints:
  - "The sample forms divide by n minus one, which is zero when the group has one row."
  - "An ordered-set aggregate takes its ORDER BY in a WITHIN GROUP clause after the parentheses."
  - "Two -c flags share one session, so a SET in the first applies to the second."
checks:
  - name: "Sample and population differ"
    run: cat /home/learner/lab/grouping/spread/spread.txt
    expect: "4.5641|4.0823|20.8313|16.6650"
  - name: "One reading gives null and zero"
    run: cat /home/learner/lab/grouping/spread/one.txt
    expect: "t|0|t"
  - name: "Two medians and a mode"
    run: cat /home/learner/lab/grouping/spread/pos.txt
    expect: "12.5|12.50|alpha"
  - name: "Three quartiles from one call"
    run: cd /home/learner/lab/grouping/spread && test -s quart.txt && cat quart.txt && cat plan.txt
    expect: |
      {9.75,12.5,14}
      1
solution: |
  cd /home/learner/lab/grouping/spread
  psql -tA -F '|' -c "select round(stddev_samp(temp),4), round(stddev_pop(temp),4), round(var_samp(temp),4), round(var_pop(temp),4) from reading" > spread.txt
  psql -tA -F '|' -c "select stddev_samp(temp) is null, stddev_pop(temp), var_samp(temp) is null from reading where site = 'gamma'" > one.txt
  psql -tA -F '|' -c "select percentile_cont(0.5) within group (order by temp), percentile_disc(0.5) within group (order by temp), mode() within group (order by site) from reading" > pos.txt
  psql -tA -c "select percentile_cont(array[0.25,0.5,0.75]) within group (order by temp) from reading" > quart.txt
  psql -q -c "CREATE INDEX reading_temp_idx ON reading (temp)" -c "ANALYZE reading"
  psql -tAq -c "set enable_seqscan = off" -c "explain select max(temp) from reading" | grep -c 'Index Only Scan Backward' > plan.txt
  cat spread.txt one.txt pos.txt quart.txt plan.txt
```
