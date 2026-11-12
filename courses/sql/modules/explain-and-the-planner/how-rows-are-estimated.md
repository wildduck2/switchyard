---
id: how-rows-are-estimated
title: "How rows are estimated"
summary: "Every row count in a plan comes from a row in pg_stats. This lesson reads the most common values, the histogram, the null fraction and the correlation, works out each estimate by hand, and then shows the four cases where the arithmetic goes wrong: a pattern, a function call, two columns that are not independent, and statistics that are out of date."
minutes: 50
objectives:
  - Read a column's entry in pg_stats and name each field the planner uses
  - Work out an equality estimate from the most common values and their frequencies
  - Work out a range estimate from the histogram bounds
  - Explain the estimate for a pattern, a function call and a join
  - Recognise the two common causes of a bad estimate, correlated columns and stale statistics
  - Find the same statistics in MySQL and SQLite
sources:
  - title: "PostgreSQL row estimation examples"
    url: https://www.postgresql.org/docs/18/row-estimation-examples.html
  - title: "PostgreSQL pg_stats"
    url: https://www.postgresql.org/docs/18/view-pg-stats.html
resources:
  - kind: reference
    title: "MySQL optimizer statistics and histograms"
    url: https://dev.mysql.com/doc/refman/8.4/en/optimizer-statistics.html
  - kind: reference
    title: "SQLite ANALYZE"
    url: https://www.sqlite.org/lang_analyze.html
---

The previous lessons read the two numbers a measured plan puts on every node and said that the gap between them is what you are looking for. This lesson is about where the first of those numbers comes from.

Every row count the planner prints is arithmetic over a handful of statistics it collected when the table was last analyzed. The statistics live in one view, `pg_stats`, one row per column, and once you can read that row you can do the planner's arithmetic yourself. That is the whole skill: a bad estimate stops being a mystery and becomes a wrong number in a table you can look at.

The lesson works through the cases in order of how often they bite. Equality on a value the planner knows about is exact. Ranges are nearly exact. A pattern, a function call and a join are assumptions. Two columns the planner thinks are independent and a table whose statistics are out of date are where the factor of a hundred comes from.

## The table

One hundred thousand rows, and a column for each case the lesson needs. `cust` has fifty values spread evenly, `grp7` has seven, `skew` has four with very different frequencies, `amount` has ten thousand, `note` is unique, and `maybe` is null in three rows out of ten. Statistics are collected with a target of ten thousand so that every estimate below is exact rather than sampled, and autovacuum is switched off on the table so that nothing re-analyzes it behind the lesson.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists he_t" -c "create table he_t (id bigint generated always as identity primary key, cust int not null, grp7 int not null, skew int not null, amount numeric(10,2) not null, note text not null, maybe text) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into he_t (cust, grp7, skew, amount, note, maybe) select (g % 50) + 1, g % 7, case when g % 10 < 5 then 1 when g % 10 < 8 then 2 when g % 10 < 9 then 3 else 4 end, ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g, case when g % 10 < 7 then 'set' else null end from generate_series(1, 100000) g" -c "create index he_t_cu on he_t (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) he_t" && psql -tAq -c "select count(*) || ' rows in ' || (pg_relation_size('he_t') / 8192) || ' pages' from he_t"
100000 rows in 999 pages
```

## What the statistics look like

One row per column, with the fields the planner actually uses. The real view is wider than this; these seven fields are the ones every estimate in the lesson comes out of.

```console runnable
$ psql -tAq -c "select attname || ' | nulls ' || null_frac || ' | width ' || avg_width || ' | distinct ' || n_distinct || ' | mcvs ' || coalesce(array_length(most_common_vals, 1), 0) || ' | buckets ' || coalesce(array_length(histogram_bounds, 1), 0) || ' | correlation ' || correlation from pg_stats where tablename = 'he_t' order by attname"
amount | nulls 0 | width 6 | distinct 10000 | mcvs 10000 | buckets 0 | correlation 0.100039005
cust | nulls 0 | width 4 | distinct 50 | mcvs 50 | buckets 0 | correlation 0.020440996
grp7 | nulls 0 | width 4 | distinct 7 | mcvs 7 | buckets 0 | correlation 0.14287429
id | nulls 0 | width 8 | distinct -1 | mcvs 0 | buckets 10001 | correlation 1
maybe | nulls 0.3 | width 4 | distinct 1 | mcvs 1 | buckets 0 | correlation 1
note | nulls 0 | width 18 | distinct -1 | mcvs 0 | buckets 10001 | correlation 0.818259
skew | nulls 0 | width 4 | distinct 4 | mcvs 4 | buckets 0 | correlation 0.3600546
```

Read it field by field.

The null fraction is how many of the rows are null, as a fraction. Only `maybe` has any.

The average width is the column's size in bytes, which is what the planner multiplies to get the width figures in a plan.

The distinct count is the number of distinct values, and a negative number means something different: it is the ratio of distinct values to rows, so `-1` means every row is distinct. The planner stores it that way for unique columns because the ratio survives the table growing and a count does not.

The most common values and their frequencies are a list of the values that repeat, longest first; the buckets are a histogram of everything that is not in that list. A column gets one or the other, or both, depending on how its values are distributed. `skew` has four values, so all four fit in the list and the histogram is empty. `cust` has fifty, also all in the list. `amount` has ten thousand distinct values and the statistics target is ten thousand, so they all fit too and again there is no histogram. `id` and `note` are unique, so no value is common enough to list and the whole distribution goes into the histogram instead.

The correlation is how closely the physical order of the rows follows the sorted order of the column, between minus one and one. `id` is exactly `1` because the rows were inserted in that order. `cust` is `0.02`, which is as good as random. It has nothing to do with row counts, and everything to do with cost, which is the last section before the stale statistics.

## Two more numbers, from the catalog

The statistics above describe the columns. Two numbers about the table itself live on `pg_class`, and the planner needs both.

```console runnable
$ psql -tAq -c "select reltuples || ' rows and ' || relpages || ' pages recorded in the catalog' from pg_class where relname = 'he_t'"
100000 rows and 999 pages recorded in the catalog
```

The row count and the page count are what every selectivity gets multiplied by. They are recorded by the same ANALYZE run as `pg_stats`, and the stale statistics section at the end of the lesson is about what happens when they stop being true.

## The most common values

The list for `skew`, with its frequencies beside it.

```console runnable
$ psql -tAq -c "select most_common_vals from pg_stats where tablename = 'he_t' and attname = 'skew'" -c "select most_common_freqs from pg_stats where tablename = 'he_t' and attname = 'skew'"
{1,2,3,4}
{0.5,0.3,0.1,0.1}
```

Four values, and half the table is the first of them. Those two arrays are the whole statistic. Half the rows hold value one, three tenths hold value two, and a tenth each hold values three and four. The frequencies add up to one because these four values are all there is.

## Equality on a value in the list

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where skew = 1"
Aggregate  (cost=2374.00..2374.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..2249.00 rows=50000 width=0) (actual rows=50000.00 loops=1)
        Filter: (skew = 1)
        Rows Removed by Filter: 50000
```

The estimate is fifty thousand and the measurement is fifty thousand. The arithmetic is the frequency times the row count, `0.5 * 100000`, and nothing was approximated: the planner was asked about a value it has a recorded frequency for, so it answered exactly.

This is the case to hold in your head as the baseline. An equality on a column whose values are all in the most common list is as good as an estimate gets.

## A rarer value, and one that is not there

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where skew = 4" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where skew = 9"
Aggregate  (cost=2274.00..2274.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..2249.00 rows=10000 width=0) (actual rows=10000.00 loops=1)
        Filter: (skew = 4)
        Rows Removed by Filter: 90000
Aggregate  (cost=2249.00..2249.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..2249.00 rows=1 width=0) (actual rows=0.00 loops=1)
        Filter: (skew = 9)
        Rows Removed by Filter: 100000
```

The first is the same arithmetic with a different frequency, `0.1 * 100000`, and it is exact again.

The second asks for a value the column does not have. The planner looked in the list, did not find it, and estimated one row rather than zero. That is deliberate and worth knowing: the planner never estimates zero rows, because a plan built on zero would make every node above it look free. One row is the floor.

## Equality on a unique column

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where note = 'note for row 42'"
Aggregate  (cost=2249.00..2249.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..2249.00 rows=1 width=0) (actual rows=1.00 loops=1)
        Filter: (note = 'note for row 42'::text)
        Rows Removed by Filter: 99999
```

One estimated, one found. There is no most common values list for `note`, so the planner used the distinct count instead: with a distinct count of `-1`, every row has its own value, so an equality on one of them returns `100000 / 100000`, which is one row.

## Null

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where maybe is null"
Aggregate  (cost=2074.00..2074.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..1999.00 rows=30000 width=0) (actual rows=30000.00 loops=1)
        Filter: (maybe IS NULL)
        Rows Removed by Filter: 70000
```

Thirty thousand estimated and thirty thousand found. An IS NULL has its own statistic, the null fraction, and it is exact for the same reason the frequencies are: it is a count of the rows, not an assumption about them.

## The histogram

`id` has no common values, so what it has instead is a list of bounds.

```console runnable
$ psql -tAq -c "select (histogram_bounds::text::bigint[])[1:6] from pg_stats where tablename = 'he_t' and attname = 'id'" -c "select array_length(histogram_bounds::text::bigint[], 1) || ' bounds' from pg_stats where tablename = 'he_t' and attname = 'id'"
{1,10,20,30,40,50}
10001 bounds
```

Ten thousand and one bounds, which is the statistics target plus one, because that many bounds mark out that many buckets. Every bucket holds the same number of rows, so with a hundred thousand rows and ten thousand buckets each bucket holds ten. The first six bounds say so directly: rows one to ten, then ten to twenty, then twenty to thirty.

A range condition is answered by counting buckets.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where id between 1000 and 2000"
Aggregate  (cost=34.81..34.82 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Index Only Scan using he_t_pkey on he_t  (cost=0.29..32.31 rows=1001 width=0) (actual rows=1001.00 loops=1)
        Index Cond: ((id >= 1000) AND (id <= 2000))
        Heap Fetches: 0
        Index Searches: 1
```

One thousand and one estimated, one thousand and one found. The range covers a hundred buckets of ten rows, and the planner interpolates inside the buckets at each end, which is where the extra row comes from. Ranges over a histogram are the second most accurate estimate the planner makes, and a wrong one usually means the statistics are old rather than that the method failed.

## Two conditions the planner thinks are independent

Two conditions on one table are multiplied together.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where cust = 7 and grp7 = 3"
Aggregate  (cost=1053.08..1053.09 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Bitmap Heap Scan on he_t  (cost=23.36..1052.36 rows=286 width=0) (actual rows=286.00 loops=1)
        Recheck Cond: (cust = 7)
        Filter: (grp7 = 3)
        Rows Removed by Filter: 1714
        Heap Blocks: exact=999
        ->  Bitmap Index Scan on he_t_cu  (cost=0.00..23.29 rows=2000 width=0) (actual rows=2000.00 loops=1)
              Index Cond: (cust = 7)
              Index Searches: 1
```

Two hundred and eighty-six estimated, two hundred and eighty-six found. The arithmetic is `100000 * 0.02 * 0.14286`, the frequency of that customer times the frequency of that group. The planner assumed the two columns were independent, and in this table they are, because one is the row number modulo fifty and the other is the row number modulo seven.

## Two conditions that are not

The same shape, a different second column.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where cust = 7 and skew = 1"
Aggregate  (cost=1055.04..1055.05 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Bitmap Heap Scan on he_t  (cost=23.54..1052.54 rows=1000 width=0) (actual rows=0.00 loops=1)
        Recheck Cond: (cust = 7)
        Filter: (skew = 1)
        Rows Removed by Filter: 2000
        Heap Blocks: exact=999
        ->  Bitmap Index Scan on he_t_cu  (cost=0.00..23.29 rows=2000 width=0) (actual rows=2000.00 loops=1)
              Index Cond: (cust = 7)
              Index Searches: 1
```

One thousand estimated. Zero found.

The arithmetic was the same, `2000 * 0.5`, and it was wrong because the assumption underneath it was wrong. In this table `skew` is a function of the row number in a way that lines up with `cust`, so customer seven has no rows at all with that status. The planner has no statistic that could tell it so: it has a frequency for each column separately and nothing about the two together.

This is the single most common cause of a badly wrong estimate in a real schema. Any two columns that describe the same thing from different angles will do it, a city and a postal code, a product and a category, a status and a date. The fix is the next lesson but one, which creates a statistics object over both columns, and the switches lesson later in this module has what to do when you cannot.

Notice also what the mistake would cost here if the scan were the inner side of a join. The planner thinks a thousand rows come out; the shape it chooses for everything above it is chosen for a thousand rows.

## A pattern

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where note like '%777%'" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where note like '%row%'"
Aggregate  (cost=2249.70..2249.71 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..2249.00 rows=280 width=0) (actual rows=280.00 loops=1)
        Filter: (note ~~ '%777%'::text)
        Rows Removed by Filter: 99720
Aggregate  (cost=2498.97..2498.99 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..2249.00 rows=99990 width=0) (actual rows=100000.00 loops=1)
        Filter: (note ~~ '%row%'::text)
```

Two hundred and eighty estimated, two hundred and eighty found, which looks like the planner knows something about substrings. It does not. There is no statistic about how many values contain a given run of characters, so the planner applies a fixed guess per pattern, and the guess happened to land.

The second pattern shows the guess from the other side. Every row in the table contains that substring and the estimate is ninety-nine thousand nine hundred and ninety against a hundred thousand, which is close, but for the same reason: a pattern with nothing selective in it gets an assumption that happens to be near one.

The practical reading is that an estimate behind a pattern is never evidence. When a plan with a pattern in it goes wrong, the pattern is the first thing to suspect, and the trigram index in the text search module is usually what you want instead of a better estimate.

## A function call

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where lower(note) = 'note for row 42'"
Aggregate  (cost=2500.25..2500.26 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..2499.00 rows=500 width=0) (actual rows=1.00 loops=1)
        Filter: (lower(note) = 'note for row 42'::text)
        Rows Removed by Filter: 99999
```

Five hundred estimated, one row found.

Wrapping the column in a function throws away the statistics completely. The planner has frequencies and a histogram for `note`; it has nothing at all for the lowercase of `note`, so it fell back to a fixed selectivity of one in two hundred, which is where the five hundred comes from. The result is both a bad estimate and an unindexable condition. An expression index on the same expression fixes both at once, because ANALYZE then collects statistics for the expression as if it were a column, and the indexes module has the mechanics. For now the point is only that a function call around a column is a place estimates go to die. [[indexes]]

## A join

Joins get their own arithmetic.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t a join he_t b on b.cust = a.cust where a.id < 100"
Aggregate  (cost=4673.98..4673.99 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Nested Loop  (cost=0.59..4178.98 rows=198000 width=0) (actual rows=198000.00 loops=1)
        ->  Index Scan using he_t_pkey on he_t a  (cost=0.29..10.03 rows=99 width=4) (actual rows=99.00 loops=1)
              Index Cond: (id < 100)
              Index Searches: 1
        ->  Memoize  (cost=0.30..38.98 rows=2000 width=4) (actual rows=2000.00 loops=99)
              Cache Key: a.cust
              Cache Mode: logical
              Hits: 49  Misses: 50  Evictions: 0  Overflows: 0  Memory Usage: 3519kB
              ->  Index Only Scan using he_t_cu on he_t b  (cost=0.29..38.97 rows=2000 width=4) (actual rows=2000.00 loops=50)
                    Index Cond: (cust = a.cust)
                    Heap Fetches: 0
                    Index Searches: 50
```

A hundred and ninety-eight thousand estimated, a hundred and ninety-eight thousand found. The outer side produced ninety-nine rows and each of them matches two thousand rows on the other side, so the join estimate is `99 * 100000 / 50`, the product of the two inputs divided by the number of distinct values in the join column. That divisor is the distinct count from `pg_stats`, which is why a wrong distinct count on a join column is worse than a wrong one anywhere else: it multiplies.

The memoize node is doing what the join nodes lesson described, caching the inner lookup per customer, and its hit and miss counts show the ninety-nine outer rows only needed fifty distinct lookups.

## Correlation

One statistic in that list has nothing to do with row counts. These two queries return the same number of rows from the same table.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select * from he_t where id between 1 and 2000" -c "explain (analyze, timing off, summary off, buffers off) select * from he_t where cust = 7"
Index Scan using he_t_pkey on he_t  (cost=0.29..87.29 rows=2000 width=48) (actual rows=2000.00 loops=1)
  Index Cond: ((id >= 1) AND (id <= 2000))
  Index Searches: 1
Bitmap Heap Scan on he_t  (cost=23.79..1047.79 rows=2000 width=48) (actual rows=2000.00 loops=1)
  Recheck Cond: (cust = 7)
  Heap Blocks: exact=999
  ->  Bitmap Index Scan on he_t_cu  (cost=0.00..23.29 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Index Cond: (cust = 7)
        Index Searches: 1
```

Two thousand rows each, and the estimates are both exactly right. The plans are not the same, and the costs are not close: eighty-seven against a thousand and forty-seven.

The difference is the correlation field. The two thousand rows with those identities sit in twenty consecutive pages, because the correlation on `id` is one; the two thousand rows for that customer are spread across all nine hundred and ninety-nine pages, because the correlation on `cust` is `0.02`. Same row count, same index, fifty times the pages to read. A plan can have a perfect row estimate and still be expensive, and this is the field that says why. [[the-planner-inside]]

## Statistics that are out of date

Everything above assumed the statistics describe the table. Here is what the planner does when they do not: a hundred thousand rows are added, every one of them with `skew` set to one, and nothing is analyzed.

```console runnable
$ psql -q -c "insert into he_t (cust, grp7, skew, amount, note, maybe) select (g % 50) + 1, 0, 1, 1.00, 'extra row ' || g, null from generate_series(1, 100000) g" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where skew = 1" -c "select reltuples || ' rows recorded against ' || relpages || ' pages, and ' || (pg_relation_size('he_t') / 8192) || ' pages on disk now' from pg_class where relname = 'he_t'"
Aggregate  (cost=4572.15..4572.16 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..4331.41 rows=96296 width=0) (actual rows=150000.00 loops=1)
        Filter: (skew = 1)
        Rows Removed by Filter: 50000
100000 rows recorded against 999 pages, and 1924 pages on disk now
```

The estimate is ninety-six thousand two hundred and ninety-six and the measurement is a hundred and fifty thousand.

The arithmetic is worth following, because it is not what most people expect. The catalog still records the old hundred thousand rows, but the planner does not use that number directly. It divides the recorded rows by the recorded pages for a density of a hundred and a tenth rows per page, multiplies by the one thousand nine hundred and twenty-four pages the table now occupies, and gets a hundred and ninety-two thousand rows. Then it applies the old frequency of one half, giving ninety-six thousand. So the planner noticed the table had doubled in size and still got the answer wrong by a third, because the rows that were added were not like the rows that were there.

That is the shape of a stale statistics problem. The size is usually tracked; the distribution is not. A table that is loaded in batches, or whose newest rows all have today's date and a status of pending, will have exactly this error on exactly the columns people filter on.

ANALYZE fixes it in one command.

```console runnable
$ psql -q -c "set default_statistics_target = 10000" -c "analyze he_t" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from he_t where skew = 1" -c "select most_common_freqs from pg_stats where tablename = 'he_t' and attname = 'skew'"
Aggregate  (cost=4799.00..4799.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on he_t  (cost=0.00..4424.00 rows=150000 width=0) (actual rows=150000.00 loops=1)
        Filter: (skew = 1)
        Rows Removed by Filter: 50000
{0.75,0.15,0.05,0.05}
```

A hundred and fifty thousand estimated, a hundred and fifty thousand found, and the frequency for that value has gone from one half to three quarters, which is the real distribution of the table as it now stands.

In production you do not run that by hand; autovacuum runs ANALYZE for you when enough of a table has changed, which is why this lesson had to switch it off to get a stale table at all. What the automatic version does not cover is the gap right after a bulk load, and the ANALYZE lesson that follows this one is about both. [[mvcc-and-vacuum]]

## MySQL

MySQL keeps index statistics for every index and histograms only for the columns you ask about.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists he_m; create table he_m (id int primary key auto_increment, cust int not null, skew int not null, note varchar(40) not null, index he_m_cu (cust)) engine = innodb; insert into he_m (cust, skew, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 100000) select (n % 50) + 1, case when n % 10 < 5 then 1 when n % 10 < 8 then 2 when n % 10 < 9 then 3 else 4 end, concat('note for row ', n) from s; analyze table he_m; analyze table he_m update histogram on skew with 16 buckets;" | tail -1
learner.he_m	histogram	status	Histogram statistics created for column 'skew'.
```

A histogram has to be requested, per column, with the number of buckets you want.

```console runnable
$ mysql learner -N -B -e "select json_extract(histogram, '\$.\"histogram-type\"') as kind, json_extract(histogram, '\$.\"sampling-rate\"') as rate, json_extract(histogram, '\$.buckets') as buckets from information_schema.column_statistics where table_name = 'he_m'"
"singleton"	1.0	[[1, 0.5], [2, 0.8], [3, 0.9], [4, 1.0]]
```

Three fields are worth reading. The type is a singleton histogram, which is the kind MySQL builds when the column has fewer distinct values than buckets: one bucket per value, like a most common values list. The sampling rate of one means it read every row rather than a sample. The buckets are pairs of a value and a cumulative frequency, so the first says half the rows are value one, and the second says eight tenths are value one or two, which is three tenths for value two on its own.

The estimate then appears in the plan the way the previous lessons showed.

```console runnable
$ mysql learner -N -B --raw -e "explain format=tree select count(*) from he_m where skew = 1" | sed -E 's/ +[(]cost=[^)]*[)]//'
-> Aggregate: count(0)
    -> Filter: (he_m.skew = 1)
        -> Table scan on he_m
```

The costs and row counts are left out of this lesson's MySQL plans, as they were in the join lesson, because the optimizer derives them from sampled index statistics that move slightly between runs. What matters is where they come from: the filter's estimate comes from the histogram, and the table scan's comes from the index statistics, which are themselves a sample. There is no equivalent of `pg_stats` with a histogram for every column collected by default, and `information_schema.column_statistics` holds only the histograms you created yourself.

## SQLite

SQLite collects one table of statistics and it is two numbers wide.

```console runnable
$ rm -f /home/learner/lab/he.db && sqlite3 /home/learner/lab/he.db "create table t (id integer primary key, cust int, skew int); insert into t select value, (value % 50) + 1, value % 4 from generate_series(1, 100000); create index t_cu on t (cust); create index t_sk on t (skew); analyze;" && sqlite3 /home/learner/lab/he.db "select tbl || ' | ' || idx || ' | ' || stat from sqlite_stat1 order by idx;" && sqlite3 /home/learner/lab/he.db "select count(*) || ' compile options mentioning the sample statistics module' from pragma_compile_options where compile_options like '%STAT4%';"
t | t_cu | 100000 2000
t | t_sk | 100000 25000
0 compile options mentioning the sample statistics module
```

Each row is an index, and the statistic is the number of rows in the table followed by the average number of rows for each distinct value of the index's first column. Fifty customers over a hundred thousand rows gives two thousand per customer; four values of the skew column gives twenty-five thousand. That average is the whole of the equality estimate: there is no frequency per value, so a value that appears once and a value that appears half the time get the same answer.

A compile-time option adds per-value samples, and this build does not have it, which is the common case. SQLite is also the engine where ANALYZE is most often simply never run, and a database with no `sqlite_stat1` table at all falls back to guesses built into the planner.

## What to take from this

Every estimate in a plan is arithmetic over `pg_stats`, and the arithmetic is short enough to do by hand.

An equality on a value in the most common list is the frequency times the row count, and it is exact.

An equality on a value that is in the column but not in the list uses the distinct count, and an equality on a value that is not in the column at all estimates one row, never zero.

An IS NULL uses the null fraction and is exact.

A range counts histogram buckets and interpolates at the ends, and is nearly exact.

Two conditions on one table are multiplied, which assumes the columns are independent. When they are not, the estimate is wrong by whatever the dependency is worth, and that is the most common cause of a badly wrong plan.

A pattern and a function call around a column get fixed assumptions rather than statistics. The numbers they produce are not evidence of anything.

A join divides the product of its two inputs by the distinct count of the join column, so a wrong distinct count there multiplies out.

The correlation field is not about row counts at all. It is how the planner knows whether a thousand rows are in ten pages or a thousand.

Statistics that are out of date are the other common cause of a bad estimate. The planner scales the recorded row count by how much the table has grown on disk, so it tracks the size and not the distribution.

MySQL has index cardinalities for every index and histograms only where you asked for them, and SQLite has one average rows per value per index and nothing else.

```quiz
id: he-q1
question: A plan estimates 50000 rows for an equality on a column whose most common frequencies start with 0.5, over a table of 100000 rows. Where did the estimate come from?
options:
  - text: The frequency multiplied by the recorded row count
    correct: true
    why: That is the whole arithmetic for an equality on a value in the most common list.
  - text: A sample taken while the query ran
    why: Nothing is sampled at plan time. The statistics were collected by the last ANALYZE.
  - text: The histogram bounds
    why: A column with all its values in the most common list has no histogram.
  - text: The number of index entries for that value
    why: The planner does not descend the index to count rows while planning.
explain: Equality on a listed value is the one estimate that is exact, because the frequency is a count rather than an assumption.
```
```quiz
id: he-q2
question: A condition asks for a value the column does not contain anywhere. What does the planner estimate?
options:
  - text: One row
    correct: true
    why: One is the floor. The planner never estimates zero, because a zero would make every node above it look free.
  - text: Zero rows
    why: It avoids zero on purpose.
  - text: The average rows per distinct value
    why: That is the estimate for a value in the column but absent from the most common list.
  - text: The whole table
    why: An equality is never estimated as the whole table.
explain: An estimate of exactly one row beside a measurement of zero is normal, and tells you the value was not in the statistics.
```
```quiz
id: he-q3
question: In pg_stats a column shows a distinct count of minus one. What does that mean?
options:
  - text: Every row has its own value, expressed as a ratio of distinct values to rows
    correct: true
    why: A negative distinct count is a ratio, and minus one is the whole table, so the column is unique.
  - text: The statistics are missing for that column
    why: A missing statistic means no row in pg_stats at all.
  - text: The column is entirely null
    why: That would show in the null fraction instead.
  - text: The planner could not count the values
    why: The ratio is stored deliberately, because it survives the table growing.
explain: Counts are stored as ratios for columns where the number of distinct values grows with the table.
```
```quiz
id: he-q4
question: A column has 10001 histogram bounds and the table has 100000 rows. How many rows does one bucket hold?
options:
  - text: Ten
    correct: true
    why: Ten thousand and one bounds mark ten thousand buckets, and the buckets hold equal numbers of rows.
  - text: Ten thousand
    why: That is the number of buckets, not the rows in one.
  - text: It depends on the values
    why: The bounds move so that every bucket holds the same number of rows.
  - text: One
    why: That would need a hundred thousand buckets.
explain: Histogram buckets are equal in rows and unequal in width, which is what makes counting them a good range estimate.
```
```quiz
id: he-q5
question: Two conditions on one table are each estimated correctly on their own, but together the estimate is twenty times the measurement. What is the most likely cause?
options:
  - text: The two columns are not independent, and the planner multiplied their selectivities
    correct: true
    why: Multiplying is the assumption, and a dependency between the columns is what breaks it.
  - text: The statistics target is too low
    why: Each condition was estimated correctly, so the per-column statistics are fine.
  - text: The table has not been vacuumed
    why: That affects heap fetches and page counts, not the product of two selectivities.
  - text: The planner ignored the second condition
    why: Then the estimate would match the first condition alone.
explain: Correlated columns are the most common cause of a badly wrong estimate, and extended statistics are the fix.
```
```quiz
id: he-q6
question: What statistic does the planner use for a condition that wraps the column in the lower function?
options:
  - text: None, so it falls back to a fixed selectivity
    correct: true
    why: The statistics describe the column, not the expression, so the estimate is an assumption until an expression index exists.
  - text: The most common values of the column
    why: They are values of the column, not of the lowercased column.
  - text: The histogram of the column
    why: Same problem. The expression has its own distribution and no statistics describe it.
  - text: The null fraction
    why: That answers an IS NULL and nothing else.
explain: An expression index makes ANALYZE collect statistics for the expression, which fixes the estimate as well as the access path.
```
```quiz
id: he-q7
question: A join on a column with 50 distinct values joins 99 rows to a table of 100000. What does the planner estimate?
options:
  - text: 198000 rows, the product of the inputs divided by the distinct count
    correct: true
    why: That is the join arithmetic, and the distinct count comes from pg_stats.
  - text: 99 rows, one per outer row
    why: That would be a semi join or a unique inner side.
  - text: 100000 rows
    why: The outer side multiplies, so the answer is larger than either input.
  - text: 2000 rows
    why: That is the inner rows per value, before multiplying by the outer rows.
explain: A wrong distinct count on a join column is worse than a wrong one anywhere else, because it multiplies.
```
```quiz
id: he-q8
question: Two queries return 2000 rows each with perfect estimates, and one costs twelve times the other. Which pg_stats field explains it?
options:
  - text: The correlation
    correct: true
    why: It says whether those rows are in a few consecutive pages or spread over the whole table.
  - text: The average width
    why: Width affects the row size, not how the rows are laid out.
  - text: The distinct count
    why: Both estimates were right, so the distinct counts did their job.
  - text: The null fraction
    why: Neither query is about nulls.
explain: Correlation is the one field in pg_stats that is about cost rather than row counts.
```
```quiz
id: he-q9
question: A hundred thousand rows are added to a table and nothing is analyzed. What does the planner do with the row count?
options:
  - text: It scales the recorded row count by how much the table has grown on disk, and keeps the old frequencies
    correct: true
    why: The size is tracked from the current page count, which is why a stale estimate is usually wrong by the distribution rather than by the size.
  - text: It uses the recorded row count unchanged
    why: The recorded count is only the density input. The current page count is read at plan time.
  - text: It counts the rows
    why: Counting rows at plan time would cost more than the query.
  - text: It refuses to plan until ANALYZE is run
    why: A plan is always produced, with whatever statistics exist.
explain: Stale statistics usually fail on distribution rather than size, which is why the bulk load that all lands in one status is the classic case.
```
```mistakes
- text: Reading an estimate of 1 row beside a measurement of 0 as a planner bug.
  fix: One is the floor on purpose. It means the value was not in the statistics, and nothing more.
- text: Trusting an estimate behind a LIKE pattern.
  fix: There is no statistic for substrings. The number is a fixed assumption per pattern and is never evidence.
- text: Raising the statistics target to fix an estimate on two correlated columns.
  fix: Each column is already exact. The error is in multiplying them, and extended statistics over both columns is what fixes it.
- text: Expecting statistics on a column to help a condition that wraps it in a function.
  fix: The expression has its own distribution. An expression index is what makes ANALYZE collect statistics for it.
- text: Taking a negative distinct count in pg_stats as an error value.
  fix: A negative number is a ratio of distinct values to rows. Minus one means the column is unique.
- text: Expecting a histogram on every column.
  fix: A column whose values all fit in the most common list has no histogram, and a unique column has no most common list.
- text: Assuming a stale row estimate is always too low.
  fix: It is wrong in whichever direction the new rows differ. Deletes and a changing distribution can both push it the other way.
- text: Reading reltuples as the number the planner used.
  fix: It is divided by the recorded page count to get a density, which is then multiplied by the pages the table has now.
- text: Comparing estimates between sessions after changing the statistics target.
  fix: The target only takes effect at the next ANALYZE. Setting it changes nothing until the table is analyzed again.
- text: Treating a perfect row estimate as proof the plan is cheap.
  fix: Row counts and page counts are different questions. The correlation field is where the second one is answered.
```

## Practice

```task
id: he-read-the-statistics
title: Read the statistics
folder: /home/learner/lab/he-lab/one
goal: |
  Find the statistic behind an estimate, and check the estimate against it.

  Create a table xe_a with 100000 rows and two columns: st holding the text new for the first six rows in every ten, open for the next two and a half, and done for the rest, so that the three values appear in six tenths, a quarter and fifteen hundredths of the rows; and note holding the text note for row followed by the row number. Set parallel_workers to 0, collect statistics with a target of 10000, and prewarm the table.

  Write the most common values array for st, exactly as pg_stats prints it, to mcvs.txt.

  Write the frequency of the commonest value, the first number in the most common frequencies array, to freq.txt.

  Then measure a count of the rows whose st is new with explain (analyze, timing off, summary off, buffers off), and from the scan node write the estimated row count to est.txt and the actual row count, as the plan prints it, to act.txt.
setup: |
  rm -f mcvs.txt freq.txt est.txt act.txt
hints:
  - The most common values are ordered by frequency, commonest first.
  - The scan line carries both numbers, the estimate before the first closing bracket and the measurement after the word actual.
checks:
  - name: the values in frequency order
    run: cd /home/learner/lab/he-lab/one && test -s mcvs.txt && cat mcvs.txt
    expect: |
      {new,open,done}
  - name: the frequency of the commonest
    run: cd /home/learner/lab/he-lab/one && test -s freq.txt && cat freq.txt
    expect: |
      0.6
  - name: the estimate it produced
    run: cd /home/learner/lab/he-lab/one && test -s est.txt && cat est.txt
    expect: |
      60000
  - name: and the measurement
    run: cd /home/learner/lab/he-lab/one && test -s act.txt && cat act.txt
    expect: |
      60000.00
solution: |
  cd /home/learner/lab/he-lab/one
  rm -f mcvs.txt freq.txt est.txt act.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xe_a" -c "create table xe_a (id bigint generated always as identity primary key, st text not null, note text not null) with (parallel_workers = 0)" -c "insert into xe_a (st, note) select case when g % 20 < 12 then 'new' when g % 20 < 17 then 'open' else 'done' end, 'note for row ' || g from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xe_a" -c "select pg_prewarm('xe_a')"
  psql -tAq -c "select most_common_vals from pg_stats where tablename = 'xe_a' and attname = 'st'" > mcvs.txt
  psql -tAq -c "select (most_common_freqs)[1] from pg_stats where tablename = 'xe_a' and attname = 'st'" > freq.txt
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_a where st = 'new'" > p1.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > est.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*actual rows=([0-9.]+) loops.*/\1/' > act.txt
```

```task
id: he-two-conditions
title: Two conditions
folder: /home/learner/lab/he-lab/two
goal: |
  Show the independence assumption working, and then failing, on one table.

  Create a table xe_b with 100000 rows and three columns: cust holding the row number modulo 50 plus one, grp holding the row number modulo 7, and st holding one of new, open, held, done and void chosen by the remainder of cust divided by five, so that the status is decided by the customer. Set parallel_workers to 0, no indexes, collect statistics with a target of 10000, and prewarm the table.

  Measure two counts with explain (analyze, timing off, summary off, buffers off), and for each take the estimated row count and the actual row count from the scan node.

  For the rows where cust is 7 and grp is 3, write the estimate to ind-est.txt and the measurement, as the plan prints it, to ind-act.txt.

  For the rows where cust is 7 and st is held, write the estimate to cor-est.txt and the measurement to cor-act.txt.
setup: |
  rm -f ind-est.txt ind-act.txt cor-est.txt cor-act.txt
hints:
  - Customer seven leaves a remainder of two when divided by five, which is the third of the five statuses.
  - With no index on either column both plans are a single sequential scan with a filter.
checks:
  - name: the independent pair, estimated
    run: cd /home/learner/lab/he-lab/two && test -s ind-est.txt && cat ind-est.txt
    expect: |
      286
  - name: the independent pair, measured
    run: cd /home/learner/lab/he-lab/two && test -s ind-act.txt && cat ind-act.txt
    expect: |
      286.00
  - name: the correlated pair, estimated
    run: cd /home/learner/lab/he-lab/two && test -s cor-est.txt && cat cor-est.txt
    expect: |
      400
  - name: the correlated pair, measured
    run: cd /home/learner/lab/he-lab/two && test -s cor-act.txt && cat cor-act.txt
    expect: |
      2000.00
solution: |
  cd /home/learner/lab/he-lab/two
  rm -f ind-est.txt ind-act.txt cor-est.txt cor-act.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xe_b" -c "create table xe_b (id bigint generated always as identity primary key, cust int not null, grp int not null, st text not null) with (parallel_workers = 0)" -c "insert into xe_b (cust, grp, st) select (g % 50) + 1, g % 7, (array['new','open','held','done','void'])[(((g % 50) + 1) % 5) + 1] from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xe_b" -c "select pg_prewarm('xe_b')"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_b where cust = 7 and grp = 3" > p1.txt
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_b where cust = 7 and st = 'held'" > p2.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > ind-est.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*actual rows=([0-9.]+) loops.*/\1/' > ind-act.txt
  grep "Seq Scan" p2.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > cor-est.txt
  grep "Seq Scan" p2.txt | sed -E 's/.*actual rows=([0-9.]+) loops.*/\1/' > cor-act.txt
```

```task
id: he-statistics-that-are-stale
title: Statistics that are stale
folder: /home/learner/lab/he-lab/three
goal: |
  Make a good estimate go stale, and then fix it.

  Create a table xe_c with 50000 rows and two columns: skew holding 1 for even row numbers and 2 for odd ones, so that half the rows hold each; and note holding the text note for row followed by the row number. Set parallel_workers to 0, switch autovacuum off on the table so that nothing re-analyzes it, collect statistics with a target of 10000, and prewarm the table.

  Measure a count of the rows whose skew is 1 with explain (analyze, timing off, summary off, buffers off) and write the estimated row count from the scan node to before.txt.

  Then insert 50000 more rows, every one of them with skew set to 1, and do not analyze. Measure the same count again. Write the word under to stale.txt if the new estimate is below the measurement and the word over if it is above, and write the row count the catalog still records for the table to recorded.txt.

  Finally analyze the table with a target of 10000 and measure the same count once more, writing the estimated row count to after.txt.
setup: |
  rm -f before.txt stale.txt recorded.txt after.txt
hints:
  - The recorded row count is the reltuples column of pg_class, and it prints without decimals.
  - Switching autovacuum off for a table is a storage parameter, set in the create or with alter table.
checks:
  - name: the estimate while the statistics were true
    run: cd /home/learner/lab/he-lab/three && test -s before.txt && cat before.txt
    expect: |
      25000
  - name: the stale estimate was too low
    run: cd /home/learner/lab/he-lab/three && test -s stale.txt && cat stale.txt
    expect: |
      under
  - name: the catalog had not noticed
    run: cd /home/learner/lab/he-lab/three && test -s recorded.txt && cat recorded.txt
    expect: |
      50000
  - name: and ANALYZE made it exact again
    run: cd /home/learner/lab/he-lab/three && test -s after.txt && cat after.txt
    expect: |
      75000
solution: |
  cd /home/learner/lab/he-lab/three
  rm -f before.txt stale.txt recorded.txt after.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xe_c" -c "create table xe_c (id bigint generated always as identity primary key, skew int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xe_c (skew, note) select case when g % 2 = 0 then 1 else 2 end, 'note for row ' || g from generate_series(1, 50000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xe_c" -c "select pg_prewarm('xe_c')"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_c where skew = 1" > p1.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > before.txt
  psql -q -c "insert into xe_c (skew, note) select 1, 'extra row ' || g from generate_series(1, 50000) g"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_c where skew = 1" > p2.txt
  E=$(grep "Seq Scan" p2.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/')
  A=$(grep "Seq Scan" p2.txt | sed -E 's/.*actual rows=([0-9]+)\..* loops.*/\1/')
  if [ "$E" -lt "$A" ]; then echo under > stale.txt; else echo over > stale.txt; fi
  psql -tAq -c "select reltuples::bigint from pg_class where relname = 'xe_c'" > recorded.txt
  psql -q -c "set default_statistics_target = 10000" -c "analyze xe_c"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_c where skew = 1" > p3.txt
  grep "Seq Scan" p3.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > after.txt
```
