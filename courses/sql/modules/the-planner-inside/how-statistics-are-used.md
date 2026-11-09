---
id: how-statistics-are-used
title: "How statistics are used"
objective: "Read the numbers ANALYZE wrote down, and compute the planner's row estimate from them by hand."
objectives:
  - "Read every column of pg_stats and say which part of an estimate each one feeds."
  - "Compute an equality, a range, a null and a join estimate by hand and match it against EXPLAIN."
  - "Recognise the four ways an estimate goes wrong, and fix the two that have a fix."
  - "Find the same numbers in the other two engines, or say why they are not there."
---

The previous lesson followed a statement through four stages and stopped at the point where the planner turns a query into a plan. This lesson is about the one input that decides which plan that is.

A planner has to choose between plans without running them, which means it has to guess how many rows every step will produce. Those guesses are not guesses in the sense of being arbitrary. They are arithmetic over a small table of numbers that ANALYZE wrote down the last time it looked at your data, and the arithmetic is simple enough that you can do it with a calculator. That is the whole of this lesson: read the numbers, do the arithmetic, and check your answer against what the planner says.

Doing it by hand matters because the four ways an estimate goes wrong all look the same from the outside. A plan is slow, and the row counts in it are nonsense. The cause is either that the numbers are stale, or that there are no numbers at all, or that the numbers are fine but the arithmetic assumes two columns are independent when they are not, or that the sample was too small to see what you are asking about. Three of those have a fix and one of them has a workaround, and you cannot tell them apart without reading the numbers.

[[explain-and-the-planner]] showed the estimates in the output of EXPLAIN from the outside. [[query-tuning]] used them to find bad plans. This lesson is where they come from.

## The lab

A cluster of our own, autovacuum off so that nothing analyzes anything behind our backs, and one table whose contents we know exactly.

```console runnable
$ cd /home/learner/lab && rm -rf st && mkdir -p st && cd /home/learner/lab/st && W=/home/learner/lab/st && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5575" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5575 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5575 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('default_statistics_target') as default_statistics_target"
5575|100
```

```console runnable
$ $Q -q -c "create table s (id int primary key, cat text, cat_copy text, m int, flag boolean, note text, val numeric) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into s select i, case when i <= 5000 then 'a' when i <= 8000 then 'b' when i <= 9500 then 'c' else 'd' end, case when i <= 5000 then 'a' when i <= 8000 then 'b' when i <= 9500 then 'c' else 'd' end, i % 500, (i % 10 = 0), case when i % 50 = 0 then null else 'note ' || i end, i from generate_series(1, 10000) as i" -c "analyze s" && $Q -tAc "select count(*) as the_rows, count(distinct cat) as values_in_cat, count(distinct m) as values_in_m, count(*) filter (where note is null) as rows_with_no_note from s"
10000|4|500|200
```

Four distinct values in the text column, five hundred in the integer one, and two hundred rows with a null. The frequencies were chosen so that the arithmetic later is arithmetic you can check in your head: five thousand rows are 'a', three thousand are 'b', fifteen hundred are 'c' and five hundred are 'd'.

ANALYZE wrote two numbers into the catalogue row for the table itself before it wrote anything about the columns.

```console runnable
$ $Q -tAc "select relname, reltuples::bigint as reltuples, relpages from pg_class where relname in ('s', 's_pkey') order by relname"
s|10000|74
s_pkey|10000|30
```

The row count and the page count. Both are estimates in general, because ANALYZE reads a sample rather than the whole table, but with ten thousand rows they are exact here. The index has the same row count and fewer pages, which is what you expect from an index that stores four bytes a row rather than a whole row.

Those two numbers matter more than they look. The planner does not use reltuples directly when it can help it. It asks the file how many pages it has now, multiplies by the rows per page that reltuples and relpages imply, and uses that. A table that has grown since the last ANALYZE gets a corrected row count out of this even though nobody told the planner anything, which is a detail that comes back later in the lesson.

The per-column numbers live in a view.

```console runnable
$ $Q -tAc "select count(*) as columns_in_pg_stats from information_schema.columns where table_name = 'pg_stats'"
17
```

Seventeen columns, and they are worth going through one at a time, because every one of them is an input to a formula.

## What ANALYZE wrote down

Three of the seventeen apply to every column.

```console runnable
$ $Q -tAc "select attname, null_frac, avg_width, n_distinct from pg_stats where tablename = 's' order by attname"
cat|0|2|4
cat_copy|0|2|4
flag|0|1|2
id|0|4|-1
m|0|4|500
note|0.02|9|-0.98
val|0|5|-1
```

The fraction of rows where the column is null, the average width in bytes, and the number of distinct values. The last one has a convention worth knowing: a positive number is a count, and a negative number is a fraction of the table. Minus one means every value is distinct, which is what the primary key and the numeric column report, and the note column reports minus 0.98 because two per cent of its rows are null and the rest are unique. The planner stores it that way so that the number stays correct when the table grows. A column with ten thousand distinct values in a ten thousand row table almost certainly has a million distinct values in a million row table, while a column with four distinct values has four either way.

## The most common values

For a column with few distinct values, ANALYZE keeps the values themselves and how often each one appears.

```console runnable
$ $Q -tAc "select most_common_vals::text as most_common_vals, most_common_freqs::text as most_common_freqs from pg_stats where tablename = 's' and attname = 'cat'"
{a,b,c,d}|{0.5,0.3,0.15,0.05}
```

Two arrays, lined up with each other. The first is the values it decided were common enough to be worth remembering, sorted by frequency, and the second is the fraction of the table each one covers.

```console runnable
$ $Q -tAc "select array_length(most_common_vals, 1) as values_in_the_list, (select sum(f) from unnest(most_common_freqs) as f) as they_add_up_to from pg_stats where tablename = 's' and attname = 'cat'"
4|1
```

All four values are in the list and their frequencies add up to one, which means this column is completely described. There is no part of it the planner has to guess about.

So an equality estimate against a value in that list is a lookup and a multiplication.

```console runnable
$ $Q -tAc "select (10000 * (select most_common_freqs[array_position(most_common_vals::text::text[], 'a')] from pg_stats where tablename = 's' and attname = 'cat'))::int as rows_by_hand"
5000
```

```console runnable
$ $Q -c "explain select * from s where cat = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=5000
```

```console runnable
$ $Q -tAc "select count(*) as rows_really from s where cat = 'a'"
5000
```

Five thousand by hand, five thousand from the planner, five thousand really there. The same for the rarest value.

```console runnable
$ $Q -c "explain select * from s where cat = 'd'" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=500
```

```console runnable
$ $Q -tAc "select (10000 * (select most_common_freqs[array_position(most_common_vals::text::text[], 'd')] from pg_stats where tablename = 's' and attname = 'cat'))::int as rows_by_hand, (select count(*) from s where cat = 'd') as rows_really"
500|500
```

A value that is not in the table at all is the interesting case, because the arithmetic has nothing to work with.

```console runnable
$ $Q -c "explain select * from s where cat = 'zzz'" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=1
```

One row. Not zero. The planner clamps every estimate to at least one row, deliberately, because an estimate of zero rows makes the cost of everything above it zero too, and a plan chosen on the strength of a zero cost is a plan chosen for the wrong reason. One row is the floor you see whenever the planner is sure the answer is empty.

## Everything else

A column with more distinct values than the list can hold is described in two parts.

```console runnable
$ $Q -tAc "select array_length(most_common_vals, 1) as values_in_the_list, n_distinct from pg_stats where tablename = 's' and attname = 'm'"
100|500
```

A hundred values in the list and five hundred distinct values in the column. The hundred is the statistics target, which is a setting we come back to later, and it means the list holds the hundred most common values and the other four hundred are not named anywhere.

The estimate for one of those four hundred is what is left over after the named ones are accounted for.

```console runnable
$ $Q -tAc "with st as (select n_distinct, coalesce((select sum(f) from unnest(most_common_freqs) as f), 0) as mcf, coalesce(array_length(most_common_vals, 1), 0) as nmcv from pg_stats where tablename = 's' and attname = 'm') select round(((1 - mcf) / (n_distinct - nmcv))::numeric, 6) as selectivity_by_hand, (10000 * (1 - mcf) / (n_distinct - nmcv))::int as rows_by_hand from st"
0.002000|20
```

One minus the frequencies the list accounts for, divided by the number of values the list does not name. Here every value appears exactly twenty times, so nothing is more common than anything else, the list is a hundred arbitrary values each at 0.002, and the leftover arithmetic gives 0.002 as well.

```console runnable
$ $Q -c "explain select * from s where m = 42" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=20
```

```console runnable
$ $Q -tAc "select count(*) as rows_really from s where m = 42"
20
```

Twenty by hand, twenty from the planner, twenty really there. The formula is the same one the planner uses for a column with no most common values list at all, with the frequency sum at zero and the count of named values at zero, which reduces it to one over the number of distinct values. That is the estimate everybody knows, and the most common values list is the correction that makes it right for skewed data.

## The histogram

Equality is one question. A range is another, and a list of common values cannot answer it.

```console runnable
$ $Q -tAc "select array_length(histogram_bounds, 1) as bounds_in_the_histogram, (histogram_bounds::text::numeric[])[1] as the_first_bound, (histogram_bounds::text::numeric[])[2] as the_second_bound, (histogram_bounds::text::numeric[])[101] as the_last_bound from pg_stats where tablename = 's' and attname = 'val'"
101|1|100|10000
```

A hundred and one boundaries, which is a hundred buckets, each holding one per cent of the rows. The first boundary is the smallest value, the last is the largest, and the ones between are chosen so that the same number of rows falls in every bucket. This is an equi-depth histogram: the buckets are equal in rows, not equal in width.

So a range estimate is counting buckets.

```console runnable
$ $Q -tAc "select (select count(*) from unnest(histogram_bounds::text::numeric[]) as b where b < 2500) as buckets_entirely_below, (10000 * 25.0 / 100)::int as rows_by_hand from pg_stats where tablename = 's' and attname = 'val'"
25|2500
```

Twenty five whole buckets below the value, each worth one per cent, is twenty five per cent of ten thousand rows.

```console runnable
$ $Q -c "explain select * from s where val < 2500" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=2499
```

```console runnable
$ $Q -tAc "select count(*) as rows_really from s where val < 2500"
2499
```

Two thousand four hundred and ninety nine, because the planner does not stop at whole buckets. It finds the bucket the value falls into and interpolates inside it, which is why the estimate is one row away from the exact answer rather than fifty rows away. The histogram and the most common values list never overlap: a value that is in the list is excluded from the histogram, so that the two can be added together without counting anything twice.

## Correlation

One more number per column, and it is not about how many rows match.

```console runnable
$ $Q -tAc "select attname, correlation from pg_stats where tablename = 's' and attname in ('id', 'm', 'val') order by attname"
id|1
m|0.051396
val|1
```

The correlation between the order of the values and the order of the rows on disk. One means a scan in index order reads the pages front to back, zero means it jumps about. The primary key and the numeric column are perfectly correlated because the rows were inserted in that order. The modulo column is not, because its values cycle.

This number does not change any row estimate. It changes the cost of an index scan, because reading a thousand rows in physical order is one sequential read and reading a thousand rows scattered across every page of the table is a thousand random ones. It is the one statistic in the view that is about cost rather than about rows, and it is why an index on a correlated column gets used for ranges that an index on an uncorrelated column would lose.

## Booleans and nulls

A boolean column has two values, so it is entirely described by the most common values list.

```console runnable
$ $Q -tAc "select attname, most_common_vals::text as most_common_vals, most_common_freqs::text as most_common_freqs from pg_stats where tablename = 's' and attname = 'flag'"
flag|{f,t}|{0.9,0.1}
```

```console runnable
$ $Q -c "explain select * from s where flag" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=1000
```

Ten per cent of ten thousand rows. A condition that is just the column name is an equality against true as far as the arithmetic is concerned.

Nulls are not in any of the arrays. They have a column of their own.

```console runnable
$ $Q -tAc "select attname, null_frac, (10000 * null_frac)::int as rows_with_a_null_by_hand from pg_stats where tablename = 's' and attname = 'note'"
note|0.02|200
```

```console runnable
$ $Q -c "explain select * from s where note is null" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=200
```

Two hundred rows, from null_frac alone. Which is also why every other estimate on that column is computed over the rows that are not null: a frequency in the most common values list is a fraction of all the rows, and the planner subtracts the null fraction before it divides by the distinct count.

## The catalogue underneath

The view is a readable presentation of one catalogue table, and the table is worth one look because it explains why the view has the shape it does.

```console runnable
$ $Q -tAc "select stakind1, stakind2, stakind3, stakind4, stakind5 from pg_statistic where starelid = 's'::regclass and staattnum = (select attnum from pg_attribute where attrelid = 's'::regclass and attname = 'cat')"
1|3|0|0|0
```

Five slot pairs, and a small integer in each one saying what kind of statistic that slot holds. One is the most common values, two is the histogram, three is the correlation, four is the most common elements of an array, five is the distinct count of the elements. The text column uses slots one and three, which is to say it has a most common values list and a correlation and no histogram, because all four of its values are in the list and there is nothing left to put in a histogram.

```console runnable
$ $Q -tAc "select stakind1, stakind2, stakind3 from pg_statistic where starelid = 's'::regclass and staattnum = (select attnum from pg_attribute where attrelid = 's'::regclass and attname = 'val')"
2|3|0
```

The numeric column uses slots two and three: a histogram and a correlation, no most common values list, because every value is distinct and nothing is common. The view hides this by having a column per kind and leaving the ones that are absent null, which is friendlier, but the slots are why there are exactly five kinds of thing a column can have.

```console runnable
$ $Q -tAc "select stanullfrac, stawidth, stadistinct from pg_statistic where starelid = 's'::regclass and staattnum = (select attnum from pg_attribute where attrelid = 's'::regclass and attname = 'cat')"
0|2|4
```

The three that are not in slots are plain columns of the catalogue table, which is why they are always there.

## Two conditions at once

The arithmetic so far has been one condition at a time. Two conditions are handled by multiplying their selectivities, which is correct when they are independent.

```console runnable
$ $Q -c "explain select * from s where cat = 'a' and m = 42" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=10
```

```console runnable
$ $Q -tAc "select (10000 * 0.5 * (1.0 / 500))::int as rows_by_hand, (select count(*) from s where cat = 'a' and m = 42) as rows_really"
10|10
```

Half the table for the first condition, one five hundredth for the second, ten rows, and ten rows really. The multiplication was right because the two columns genuinely have nothing to do with each other.

Now the same arithmetic on two columns that are copies of each other.

```console runnable
$ $Q -c "explain select * from s where cat = 'a' and cat_copy = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=2500
```

```console runnable
$ $Q -tAc "select count(*) as rows_really from s where cat = 'a' and cat_copy = 'a'"
5000
```

Two thousand five hundred against five thousand. The planner was wrong by a factor of two, and it was wrong for a reason it could not possibly have detected from per-column statistics: knowing the first column is 'a' tells you the second one is 'a' as well, so the second condition removes nothing. Multiplying two correct selectivities gave a wrong answer because the assumption between them was wrong.

This is the single most common cause of bad estimates in real schemas, because real schemas are full of correlated columns. A city and a postcode. A product and a category. A status and a closed date. Every one of them makes the planner underestimate a conjunction, and an underestimate is the dangerous direction, because it is what makes the planner choose a nested loop for what turns out to be a million rows.

## Extended statistics

The fix is to tell the server that two columns belong together, so that ANALYZE collects statistics about the pair.

```console runnable
$ $Q -q -c "create statistics st_cat (dependencies, ndistinct) on cat, cat_copy from s" -c "analyze s" && $Q -tAc "select statistics_name, attnames::text as attnames, kinds::text as kinds from pg_stats_ext where tablename = 's'"
st_cat|{cat,cat_copy}|{d,f}
```

One object over two columns with two kinds collected: d for functional dependencies and f for the distinct count of the combination.

```console runnable
$ $Q -tAc "select dependencies::text as the_dependencies from pg_stats_ext where statistics_name = 'st_cat'"
{"2 => 3": 1.000000, "3 => 2": 1.000000}
```

A dependency of one means the first column completely determines the second and the other way round. The numbers are attribute numbers rather than names, because the object is stored in the catalogue against the table and the names are in another table.

```console runnable
$ $Q -c "explain select * from s where cat = 'a' and cat_copy = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=5000
```

Five thousand, which is the right answer. The planner now knows that once the first condition has been applied, the second one is implied, and applies the second selectivity only as far as the dependency says it needs to.

```console runnable
$ $Q -tAc "select n_distinct::text as the_combination from pg_stats_ext where statistics_name = 'st_cat'"
{"2, 3": 4}
```

The other kind answers a different question: how many distinct combinations of the two columns exist. Four, not sixteen, which is what a GROUP BY on both columns needs to know. The independent guess for a grouping over both would be four times four.

Extended statistics are not free and not automatic. You create them on the pairs you know are correlated, and ANALYZE collects them from then on. There is a third kind for most common value lists over several columns, which handles the case where the correlation holds for some values and not others.

## The statistics target

The size of the most common values list and the histogram is a setting, and it can be set per column.

```console runnable
$ $Q -q -c "alter table s alter column m set statistics 10" -c "analyze s" && $Q -tAc "select attname, attstattarget from pg_attribute where attrelid = 's'::regclass and attname = 'm'"
m|10
```

```console runnable
$ $Q -tAc "select array_length(histogram_bounds, 1) as bounds_now, n_distinct from pg_stats where tablename = 's' and attname = 'm'"
11|500
```

Ten instead of a hundred, which gives eleven histogram boundaries instead of a hundred and one. The distinct count did not change, because it is computed from the sample rather than stored as a list.

```console runnable
$ $Q -c "explain select * from s where m = 42" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=20
```

The estimate for our modulo column is unaffected, because that column is perfectly uniform and a coarse histogram describes it as well as a fine one. A column with a long tail would be a different story, which is the reason the setting exists: raising it for a skewed column buys a better estimate at the cost of a larger sample, a slower ANALYZE and a larger catalogue row that every plan has to read.

```console runnable
$ $Q -q -c "alter table s alter column m set statistics -1" -c "analyze s" && $Q -tAc "select array_length(histogram_bounds, 1) as bounds_again from pg_stats where tablename = 's' and attname = 'm'" && $Q -tAc "select attstattarget is null as the_target_is_null_again from pg_attribute where attrelid = 's'::regclass and attname = 'm'"
101
t
```

Minus one means use the default, and the catalogue stores that as a null in this version, which is a change worth knowing if you have a monitoring query that looks for minus one.

## Statistics that have gone stale

Everything so far was measured immediately after an ANALYZE. Here is what happens when the data moves and nobody tells the planner.

```console runnable
$ $Q -q -c "insert into s select 10000 + i, 'a', 'a', i % 500, false, 'note', 20000 + i from generate_series(1, 10000) as i" && $Q -tAc "select (select count(*) from s) as rows_really, (select reltuples::bigint from pg_class where relname = 's') as reltuples_the_planner_sees"
20000|10000
```

Twenty thousand rows now, and the catalogue still says ten thousand, because autovacuum is off in this lab and nothing else updates that number.

```console runnable
$ $Q -c "explain select * from s where cat = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=10000
```

Ten thousand rather than five thousand. The frequency it used is the stale one, a half, but the row count it multiplied it by was not ten thousand. The planner asked the file how many pages the table has now, scaled the stale rows-per-page up to the current size, and got about twenty thousand rows, then applied the stale frequency to that. Half the estimate being wrong by a factor of two is better than the whole estimate being wrong by a factor of two, and it is the reason a growing table degrades gracefully rather than falling off a cliff.

The server does know the table has changed.

```console runnable
$ $Q -tAc "select n_live_tup, n_mod_since_analyze, last_analyze is not null as it_has_been_analyzed from pg_stat_user_tables where relname = 's'"
20000|10000|t
```

Ten thousand modifications since the last ANALYZE, which is the counter autovacuum watches. With autovacuum on, this table would have been analyzed again within a minute, because the threshold is a tenth of the table plus fifty rows. [[mvcc-and-vacuum]] is where that machinery lives.

```console runnable
$ $Q -q -c "analyze s" && $Q -tAc "select (select reltuples::bigint from pg_class where relname = 's') as reltuples_now, (select most_common_freqs[array_position(most_common_vals::text::text[], 'a')] from pg_stats where tablename = 's' and attname = 'cat') as frequency_of_a_now"
20000|0.75
```

```console runnable
$ $Q -c "explain select * from s where cat = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=15000
```

```console runnable
$ $Q -tAc "select count(*) as rows_really from s where cat = 'a'"
15000
```

Three quarters, fifteen thousand, fifteen thousand. The frequency is right because the data really is three quarters 'a' now, and the estimate is exact again.

## A join

A join estimate is the same arithmetic with one more term.

```console runnable
$ $Q -q -c "create table c2 (sid int, extra text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into c2 select i * 5, 'x' from generate_series(1, 2000) as i" -c "analyze c2" && $Q -tAc "select (select count(*) from c2) as rows_in_c2, (select n_distinct from pg_stats where tablename = 'c2' and attname = 'sid') as distinct_sids"
2000|-1
```

```console runnable
$ $Q -c "explain select * from s join c2 on c2.sid = s.id" 2>&1 | grep -oE "rows=[0-9]+" | head -3
rows=2000
rows=20000
rows=2000
```

```console runnable
$ $Q -tAc "select (20000 * 2000 * (1.0 / 20000))::int as rows_by_hand, (select count(*) from s join c2 on c2.sid = s.id) as rows_really"
2000|2000
```

Two thousand, and two thousand really. The join selectivity for an equality between two columns is one over the larger of the two distinct counts, so the estimate is the product of the two row counts divided by twenty thousand. The second number in the plan is the twenty thousand rows the planner expects to read from the big table, and the third is the two thousand from the small one, which is how a plan reports the two inputs and the output of a join separately.

Both columns here are unique, which is the easy case. A join on a column with duplicates on both sides uses the same formula with the real distinct counts, and that is where join estimates start to drift, because the formula assumes every value on one side has a match on the other.

## The estimate against the truth

EXPLAIN prints the estimate. ANALYZE prints both.

```console runnable
$ $Q -c "explain (analyze, timing off, buffers off) select * from s where cat = 'd'" 2>&1 | grep -oE "rows=[0-9.]+" | head -2
rows=500
rows=500.00
```

```console runnable
$ $Q -c "explain (analyze, timing off, buffers off) select * from s where m = 42" 2>&1 | grep -oE "rows=[0-9.]+" | head -2
rows=40
rows=40.00
```

Estimate then actual, twice, and they agree in both cases. The second one reads forty rather than twenty because this is the table after the insert, where every value of the modulo column appears forty times.

This is the only number that tells you whether a plan was chosen on good information. A plan whose estimates match its actuals is a plan the planner had the facts for, whether or not it was fast. A plan where the two are a thousand times apart is a plan chosen for the wrong reason, and the fix is upstream of the plan, in the statistics.

## The settings

```console runnable
$ $Q -tAc "select name, setting, context from pg_settings where name like '%statistics%' order by name"
default_statistics_target|100|user
```

One setting, the default size of the list and the histogram, changeable per session and overridable per column by the statement earlier in the lesson. Everything else about statistics collection is either in the autovacuum settings, which decide when ANALYZE runs, or in the extended statistics objects, which are schema rather than configuration. [[configuration]] has the rest of the server's settings.

## A table nobody has analyzed

The lesson has been about reading statistics. This is what the planner does without any.

```console runnable
$ $Q -q -c "create table fresh (x int) with (autovacuum_enabled = false)" -c "insert into fresh select i % 50 from generate_series(1, 1000) as i" && $Q -tAc "select (select reltuples::bigint from pg_class where relname = 'fresh') as reltuples, (select relpages from pg_class where relname = 'fresh') as relpages, (select count(*) from pg_stats where tablename = 'fresh') as rows_in_pg_stats"
-1|0|0
```

Minus one rows, zero pages, nothing in the view. The table has a thousand rows in it, and the catalogue has never been told.

```console runnable
$ $Q -c "explain select * from fresh where x = 5" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=13
```

Thirteen. The planner has no statistics and no page count to scale, so it falls back on two defaults: a table of unknown size is assumed to be ten pages of rows, and an equality against a column with no statistics is assumed to match half a per cent of them. Thirteen is the product, and it is wrong by a factor of eighty.

```console runnable
$ $Q -q -c "analyze fresh" && $Q -tAc "select (select reltuples::bigint from pg_class where relname = 'fresh') as reltuples_now, (select relpages from pg_class where relname = 'fresh') as relpages_now" && $Q -c "explain select * from fresh where x = 5" 2>&1 | grep -oE "rows=[0-9]+" | head -1
1000|5
rows=20
```

A thousand rows in five pages, and twenty, which is right. One ANALYZE moved the estimate from eighty times too small to exact.

This is the state a table is in immediately after a bulk load, and the reason a load script that does not end with an ANALYZE leaves the planner guessing for as long as it takes autovacuum to notice. [[large-tables]] has the rest of the load story.

## An expression

One last place statistics come from. A condition on an expression has no column to look up.

```console runnable
$ $Q -q -c "create index s_lower_cat on s ((lower(cat)))" -c "analyze s" && $Q -tAc "select tablename, attname, n_distinct, most_common_vals::text as most_common_vals from pg_stats where tablename = 's_lower_cat'"
s_lower_cat|lower|4|{a,b,c,d}
```

Creating an index on an expression gives ANALYZE somewhere to put statistics about that expression, and it files them under the index rather than under the table, with the attribute named after the function. Four distinct values with a most common values list, exactly as if the expression were a column.

```console runnable
$ $Q -c "explain select * from s where lower(cat) = 'b'" 2>&1 | grep -oE "rows=[0-9]+" | head -1
rows=3000
```

```console runnable
$ $Q -tAc "select count(*) as rows_really from s where lower(cat) = 'b'"
3000
```

Three thousand, and three thousand. Without the index the planner would have applied its default guess for an unknown expression and estimated a tenth of the table. This is why an index on an expression sometimes improves a plan that does not use the index at all: the statistics it carries are enough to change the estimate, and the estimate is enough to change the plan.

## MySQL

The same problem exists in every engine that chooses a plan, and the engine on this machine solves it with less of it on show.

```console runnable
$ mysql learner -e "drop table if exists xs" && mysql learner -e "create table xs (id int primary key, cat varchar(10), n int, key (cat)) engine = innodb" && mysql learner -e "insert into xs select seq, case when seq <= 50 then 'a' when seq <= 80 then 'b' else 'c' end, seq % 10 from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 100) select seq from r) as g" && mysql learner -N -e "select concat('rows in xs ', count(*)) from xs"
rows in xs 100
```

A hundred rows, a column with three values and a column with ten. The first place that engine keeps statistics is the index catalogue.

```console runnable
$ mysql learner -e "select index_name, seq_in_index, column_name, nullable, index_type from information_schema.statistics where table_schema = 'learner' and table_name = 'xs' order by index_name, seq_in_index"
INDEX_NAME	SEQ_IN_INDEX	COLUMN_NAME	NULLABLE	INDEX_TYPE
cat	1	cat	YES	BTREE
PRIMARY	1	id		BTREE
```

One row per part of every index, with the column and whether it can be null and the structure. The cardinality column is in that table too, and it is the estimated number of distinct values in the index, maintained by the engine from its own sampling rather than by a statement you run. It moves on its own, which is why it is not printed here.

```console runnable
$ mysql learner -e "analyze table xs"
Table	Op	Msg_type	Msg_text
learner.xs	analyze	status	OK
```

ANALYZE TABLE in that engine recomputes the index statistics and says so in a result set rather than silently. By default that is all it does, and the estimate it gives a condition on a column with no index is a constant.

```console runnable
$ mysql learner -e "explain select * from xs where n < 3" | tail -1 | awk '{print "rows " $10 " filtered " $11}'
rows 100 filtered 33.33
```

A hundred rows read and a third of them expected to match. A third is not an answer about our data. It is the hardcoded guess that engine uses for a range condition it knows nothing about, exactly as the default half a per cent is the guess this server uses for an equality it knows nothing about. The two columns of the output are worth separating: rows is how many the engine expects to read from the table, and filtered is the percentage of them it expects the WHERE clause to keep.

Since version 8.0 that engine can collect a histogram for a column, and it only does it when you ask.

```console runnable
$ mysql learner -e "analyze table xs update histogram on n with 8 buckets"
Table	Op	Msg_type	Msg_text
learner.xs	histogram	status	Histogram statistics created for column 'n'.
```

```console runnable
$ mysql learner -e "select schema_name, table_name, column_name from information_schema.column_statistics where table_name = 'xs'"
SCHEMA_NAME	TABLE_NAME	COLUMN_NAME
learner	xs	n
```

```console runnable
$ mysql learner -e "select json_unquote(json_extract(histogram, '\$.\"histogram-type\"')) as the_histogram_type, json_extract(histogram, '\$.\"number-of-buckets-specified\"') as the_buckets_asked_for, json_length(json_extract(histogram, '\$.buckets')) as the_buckets_it_built, json_extract(histogram, '\$.\"sampling-rate\"') as the_sampling_rate from information_schema.column_statistics where table_name = 'xs'"
the_histogram_type	the_buckets_asked_for	the_buckets_it_built	the_sampling_rate
equi-height	8	8	1.0
```

An equi-height histogram, which is the same idea as the equi-depth one earlier, with the number of buckets you asked for and the number it managed to build. A sampling rate of one means it read the whole table, which it does when the table fits in the memory limit for histogram collection.

```console runnable
$ mysql learner -e "select json_extract(histogram, '\$.buckets[0]') as the_first_bucket, json_extract(histogram, '\$.buckets[7]') as the_last_bucket from information_schema.column_statistics where table_name = 'xs'"
the_first_bucket	the_last_bucket
[0, 1, 0.2, 2]	[9, 9, 1.0, 1]
```

A bucket is an array of four values rather than a boundary: the lower value, the upper value, the cumulative fraction of rows up to and including it, and the number of distinct values inside it. The first bucket says that values from zero to one cover twenty per cent of the table with two distinct values in the range, and the last says the cumulative fraction reaches one at value nine. Reading the fraction for a range is subtraction rather than counting.

```console runnable
$ mysql learner -e "explain select * from xs where n = 3" 2>&1 | head -2
id	select_type	table	partitions	type	possible_keys	key	key_len	ref	rows	filtered	Extra
1	SIMPLE	xs	NULL	ALL	NULL	NULL	NULL	NULL	100	10.00	Using where
```

The plain EXPLAIN of an equality shows the same shape with a hundred rows and ten per cent kept, which happens to be right for this column.

```console runnable
$ mysql learner -e "explain select * from xs where n < 3" | tail -1 | awk '{print "rows " $10 " filtered " $11}'
rows 100 filtered 30.00
```

```console runnable
$ mysql learner -e "analyze table xs drop histogram on n" && mysql learner -N -e "select concat('histograms left ', count(*)) from information_schema.column_statistics where table_name = 'xs'"
Table	Op	Msg_type	Msg_text
learner.xs	histogram	status	Histogram statistics removed for column 'n'.
histograms left 0
```

Thirty per cent rather than a third, which is the exact answer, and the rows column did not change because the histogram is about how many rows survive the filter rather than how many are read. Dropping the histogram is the same statement with a different verb, and the column statistics table is empty again afterwards.

```console runnable
$ mysql learner -e "drop table xs" && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'"
tables of mine left 0
```

The practical differences from this server are three. The statistics are per index by default and a histogram is opt-in per column, where this server collects a histogram for every column automatically. There is no notion of extended statistics over several columns, so correlated columns there are underestimated with no fix. And the row estimate and the filter percentage are reported separately, which makes it easy to see which of the two the engine was wrong about.

## SQLite

One file, one writer, and a planner that is deliberately small.

```console runnable
$ rm -f st1.db && stdbuf -oL sqlite3 st1.db "create table ss (id integer primary key, cat text)" "insert into ss select value, case when value <= 500 then 'a' when value <= 800 then 'b' else 'c' end from generate_series(1, 1000)" "create index ss_cat on ss (cat)" "select count(*) as the_rows from ss"
1000
```

A thousand rows, three values in the text column, an index on it.

```console runnable
$ stdbuf -oL sqlite3 st1.db "select count(*) as tables_named_after_statistics from sqlite_master where name like 'sqlite_stat%'"
0
```

Nothing. That engine keeps no statistics at all until you ask for them, and the way you ask is the same statement.

```console runnable
$ stdbuf -oL sqlite3 st1.db "analyze" "select count(*) as tables_named_after_statistics from sqlite_master where name like 'sqlite_stat%'"
1
```

```console runnable
$ stdbuf -oL sqlite3 -table st1.db "select tbl, idx, stat from sqlite_stat1 order by idx"
+-----+--------+----------+
| tbl |  idx   |   stat   |
+-----+--------+----------+
| ss  | ss_cat | 1000 334 |
+-----+--------+----------+
```

One table, one row, and the row is a string. The first field is how many rows the table has and the second is the average number of rows per distinct value of the index, which for three values over a thousand rows is three hundred and thirty four. That is the whole of it. There is no histogram, no most common values, no null fraction and no correlation, because the planner those numbers would feed does not have enough plan shapes to need them.

```console runnable
$ stdbuf -oL sqlite3 -table st1.db "explain query plan select * from ss where cat = 'b'"
QUERY PLAN
`--SEARCH ss USING COVERING INDEX ss_cat (cat=?)
```

```console runnable
$ stdbuf -oL sqlite3 st1.db "select count(*) as compile_options_about_statistics from pragma_compile_options where compile_options like '%STAT%'"
1
```

The plan names the index and the search term and says nothing about rows, which is the honest presentation of a planner that is choosing between a scan and an index lookup rather than between join orders. A build of that engine can be compiled with a richer statistics table that does hold a sample of values per index, which is what the one compile option mentioning statistics is about, and this build does not have it.

```console runnable
$ stdbuf -oL sqlite3 st1.db "select count(*) as pragmas_about_statistics from pragma_pragma_list where name like '%stat%'"
0
```

No pragma is about statistics either, because the statement is the interface and the table is the storage.

## The three engines

This server collects a histogram and a most common values list for every column every time ANALYZE runs, keeps them in a catalogue you can read with SQL, and lets you add statistics about combinations of columns. The engine on port 3306 keeps index cardinality automatically, builds a histogram only when told to and only for one column at a time, and reports the row count and the filter percentage separately. The file-based engine keeps one row per index saying how many rows there are and how many share a value, and nothing else.

What is the same in all three is the shape of the failure. An estimate that is far from the truth means the numbers behind it are stale, missing, or describing a column as if it were independent of another one when it is not. The engine decides how much you can read and how much you can fix, not whether the problem happens.

## Clearing up

```console runnable
$ rm -f st1.db && cd /home/learner/lab/st && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf st && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" && pgrep -c postgres
tables of mine left 0
9
[exit 0]
```

The course cluster is the only thing still running.

```quiz
id: q-st-n-distinct-negative
question: "The n_distinct column for the primary key reads minus one. What is the server saying?"
options:
  - text: "Every value in the column is distinct, expressed as a fraction of the row count rather than a count"
    correct: true
    explain: "A negative n_distinct is a multiplier on the row count, so minus one means the distinct count equals the row count. Storing it as a fraction keeps it correct as the table grows."
  - text: "The column has no statistics, so the server stored a sentinel value"
    why: "A column with no statistics has no row in the view at all, as the never-analyzed table later in the lesson shows."
  - text: "The column is unique because of a constraint, and the minus one records the constraint"
    why: "ANALYZE does not read constraints. It counts distinct values in its sample and reports a fraction when the count tracks the row count."
  - text: "The sample was too small to estimate a distinct count"
    why: "A sample too small to estimate anything still produces a positive count. The sign is a unit marker, not an error code."
```

```quiz
id: q-st-nonexistent-value
question: "An equality against a value that does not appear anywhere in the table estimates one row rather than zero. Why?"
options:
  - text: "The planner clamps every estimate to one row, because a zero makes the cost of everything above it zero"
    correct: true
    explain: "An estimate of zero rows propagates a zero cost up the plan, and the planner would then pick that branch for a reason that has nothing to do with the data. One row is the floor."
  - text: "The planner cannot tell that the value is absent, because the value is not in the most common values list"
    why: "In this table all four values are in the list and their frequencies add to one, so the planner can tell exactly that the value is absent. It still reports one."
  - text: "One row is the real answer, because the row header counts as a row"
    why: "The real answer is zero rows, which the count in the lesson confirms. One is the planner's floor, not the truth."
  - text: "The estimate is rounded up from a fraction of a row"
    why: "The arithmetic gives zero here, not a fraction. The clamp is explicit in the planner rather than a rounding artefact."
```

```quiz
id: q-st-leftover-selectivity
question: "A column has five hundred distinct values and a most common values list holding a hundred of them. How does the planner estimate an equality against one of the other four hundred?"
options:
  - text: "One minus the frequencies the list accounts for, divided by the number of distinct values the list does not name"
    correct: true
    explain: "The list describes the rows it names exactly, so what is left is the rest of the table spread evenly over the values the list does not name."
  - text: "One divided by the number of distinct values, ignoring the list"
    why: "That is the formula for a column with no list at all. Ignoring the list would count the rows the list accounts for twice."
  - text: "The frequency of the least common value in the list, as an upper bound"
    why: "The planner has no reason to use a bound when it can compute the leftover exactly from two numbers it already stores."
  - text: "The histogram, by finding the bucket the value falls into"
    why: "The histogram answers ranges. An equality on an unlisted value uses the leftover arithmetic, and values in the list are excluded from the histogram entirely."
```

```quiz
id: q-st-histogram-buckets
question: "The histogram for the numeric column has a hundred and one boundaries. What is equal about its hundred buckets?"
options:
  - text: "The number of rows in each one, which is one per cent of the table"
    correct: true
    explain: "It is an equi-depth histogram. The boundaries are placed so that every bucket holds the same number of rows, which makes a range estimate a count of buckets."
  - text: "The width of each one, which is the range of the column divided by a hundred"
    why: "Equal widths would make the buckets useless on skewed data, because one bucket would hold most of the table. The boundaries move instead."
  - text: "The number of distinct values in each one"
    why: "Nothing in the histogram records distinct values per bucket. That is what a bucket in the other engine's histogram carries as its fourth field."
  - text: "Nothing is equal; the boundaries are the hundred and one values the sample happened to contain"
    why: "The boundaries are chosen from the sorted sample at even row intervals, which is exactly what makes the buckets equal in rows."
```

```quiz
id: q-st-correlation
question: "The correlation column reads one for the primary key and 0.05 for the modulo column. What does that number change?"
options:
  - text: "The cost of an index scan, because it says whether reading rows in index order reads the pages in order too"
    correct: true
    explain: "Correlation is the one statistic in the view that is about cost rather than rows. A correlated column makes an index scan a near sequential read, and an uncorrelated one makes it a random read per row."
  - text: "The row estimate for a range condition, by correcting the histogram"
    why: "The histogram answers the range on its own. Correlation does not appear in any row estimate."
  - text: "Whether the planner trusts the most common values list"
    why: "The list is trusted as collected. Correlation says nothing about the accuracy of anything."
  - text: "The order the rows come back in, which lets the planner skip a sort"
    why: "Skipping a sort depends on the plan producing sorted output, which is a property of the path rather than a statistic. A correlation of one does not make a sequential scan sorted."
```

```quiz
id: q-st-independence
question: "Two columns hold identical values. A condition on both estimates two and a half thousand rows where five thousand match. What went wrong?"
options:
  - text: "The planner multiplied two correct selectivities, which is only right when the columns are independent"
    correct: true
    explain: "Each selectivity was exactly right on its own. The assumption between them was wrong, because the second condition removes nothing once the first has been applied."
  - text: "The statistics for the second column were stale"
    why: "Both columns were analyzed in the same ANALYZE and both describe the data exactly. The lesson shows their per-column numbers are identical and correct."
  - text: "The most common values list was too short to hold both columns"
    why: "Each list holds all four values of its own column. A per-column list cannot describe a pair however long it is."
  - text: "The planner used the histogram instead of the list for one of the two conditions"
    why: "Neither column has a histogram, because all of their values are in the list. The error is the multiplication, not the source."
```

```quiz
id: q-st-dependencies
question: "An extended statistics object reports a dependency of 1.000000 in both directions between two columns. What does the planner do with that?"
options:
  - text: "It stops applying the second condition's selectivity in full, because the first condition already implies it"
    correct: true
    explain: "A dependency of one means the value of one column determines the other, so once one condition has been applied the other removes nothing, and the estimate becomes the single-column estimate."
  - text: "It replaces both single-column estimates with the distinct count of the combination"
    why: "The combination count is the other kind of extended statistic, and it answers how many groups a GROUP BY over both columns produces."
  - text: "It builds a combined most common values list over the pair"
    why: "That is a third kind of extended statistic, created by naming mcv in the statement. The dependency kind stores a number per direction."
  - text: "It rewrites the query to drop the redundant condition"
    why: "The condition is still evaluated on every row. Only the estimate changes, because dropping it would be wrong if the dependency were less than one."
```

```quiz
id: q-st-stale
question: "A table doubles in size with no ANALYZE. reltuples still says ten thousand. What estimate does an equality on a value covering half the table get?"
options:
  - text: "About ten thousand, because the planner scales the stale rows per page up to the current page count"
    correct: true
    explain: "The planner reads the current page count from the file and multiplies by the rows per page that reltuples and relpages imply, then applies the stale frequency to that corrected row count."
  - text: "Five thousand, because the planner multiplies the stale frequency by the stale row count"
    why: "That is what it would do if it used reltuples directly. It does not, which is why a growing table degrades gracefully."
  - text: "Fifteen thousand, because the frequency of that value really is three quarters now"
    why: "The frequency the planner has is the stale one. It gets the right answer only after the next ANALYZE."
  - text: "Twenty thousand, because the planner falls back to the whole table when it detects stale statistics"
    why: "The planner has no notion of detecting staleness. It applies the frequencies it has to the row count it can compute."
```

```quiz
id: q-st-no-statistics
question: "A table has a thousand rows, has never been analyzed, and reports minus one in reltuples and zero in relpages. What estimate does an equality get?"
options:
  - text: "Thirteen, from two defaults, because the planner assumes ten pages of rows and half a per cent selectivity"
    correct: true
    explain: "With no statistics and no page count to scale, the planner uses a default table size and a default equality selectivity, and the product is wrong by a factor of eighty here."
  - text: "One row, because the clamp applies when there are no statistics"
    why: "The clamp is a floor on an estimate that came out below one. The default arithmetic here produces thirteen, which is above it."
  - text: "A thousand rows, because the planner counts the rows when it has nothing else"
    why: "Counting rows is as expensive as running the query. The planner never does it during planning."
  - text: "Five hundred rows, which is half the table"
    why: "Half the table is the default for an inequality in some planners, not for an equality here, and the planner does not know the table has a thousand rows."
```

## What to remember

The planner guesses row counts from a small table of numbers ANALYZE wrote down, and the arithmetic over them is simple enough to do by hand.

n_distinct is a count when positive and a fraction of the row count when negative, so that it stays correct as the table grows.

An equality against a value in the most common values list is that value's frequency times the row count.

An equality against a value the list does not name is the leftover frequency divided by the number of distinct values the list does not name.

An estimate is clamped to one row, so a plan saying one row often means the planner is sure the answer is empty.

The histogram holds the same number of rows in every bucket, the list and the histogram never overlap, and the planner interpolates inside a bucket.

Correlation changes the cost of an index scan, not any row estimate.

Two conditions are multiplied, which is wrong exactly when the columns are correlated, and the error is always an underestimate.

An extended statistics object over the correlated pair fixes it, and a functional dependency of one means the second condition removes nothing.

A table that has grown without an ANALYZE still gets a scaled row count from the current page count, so the estimate degrades gradually rather than suddenly.

A table that has never been analyzed gets two defaults, which here are wrong by a factor of eighty, and one ANALYZE makes the estimate exact.

An index on an expression gives ANALYZE somewhere to store statistics about that expression, which can change a plan that never uses the index.

EXPLAIN ANALYZE is the only output that shows the estimate and the truth side by side, and a large gap between them means the fix is in the statistics rather than in the plan.

The other server engine keeps index cardinality automatically and a per-column histogram only on request, and the file-based engine keeps one row per index with the row count and the rows per value.

## Practical tasks
```task
id: p-st-selectivity-by-hand
title: "Selectivity by hand"
folder: /home/learner/lab/st-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-t1
  cd /home/learner/lab/st-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt mcv.txt hist.txt other.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5576 with autovacuum off and a table of ten thousand rows whose text column holds four values and whose integer column holds five hundred, analyze it, then write facts.txt with the port and the rows and the distinct counts of both columns, the row count and the page count of the table and its index, how many columns the statistics view has, and the null fraction and the average width and the distinct count of every column.
  2. Write mcv.txt with the most common values and their frequencies for the text column, how many values the list holds and what they add up to, then the rows by hand and really and from the planner for the commonest value, the same three for the rarest, and the estimate a value that is not in the table at all gets.
  3. Write hist.txt with how many boundaries the histogram of the numeric column has and its first two and its last, then how many whole buckets fall below a value with the rows that implies by hand and really and what the planner estimates, and the correlation of three of the columns.
  4. Write other.txt with how many values the list holds for the integer column beside its distinct count, the leftover selectivity by hand with the rows it implies and the rows really there and the planner's estimate, then the most common values of the boolean column with the estimate a condition on it gets, the null fraction of the text column with the rows by hand and really and the estimate, and the statistic kinds the catalogue holds for a column with a list and for one with a histogram.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'array_position over the most common values cast to a text array is how you find the frequency of one value'
  - 'histogram_bounds cannot be subscripted until it has been cast, so write the cast to a numeric array first'
  - 'the five stakind columns of pg_statistic say what each slot holds, where 1 is the list and 2 is the histogram and 3 is the correlation'
solution: |
  cd /home/learner/lab/st-t1
  W=/home/learner/lab/st-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5576" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5576 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5576 -d postgres"
  $Q -q -c "create table s (id int primary key, cat text, m int, flag boolean, note text, val numeric) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into s select i, case when i <= 5000 then 'a' when i <= 8000 then 'b' when i <= 9500 then 'c' else 'd' end, i % 500, (i % 10 = 0), case when i % 50 = 0 then null else 'note ' || i end, i from generate_series(1, 10000) as i" -c "analyze s"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from s) as the_rows, (select count(distinct cat) from s) as values_in_cat, (select count(distinct m) from s) as values_in_m" > facts.txt
  $Q -tAc "select relname, reltuples::bigint as reltuples, relpages from pg_class where relname in ('s', 's_pkey') order by relname" >> facts.txt
  $Q -tAc "select count(*) as columns_in_pg_stats from information_schema.columns where table_name = 'pg_stats'" >> facts.txt
  $Q -tAc "select attname, null_frac, avg_width, n_distinct from pg_stats where tablename = 's' order by attname" >> facts.txt
  $Q -tAc "select most_common_vals::text as most_common_vals, most_common_freqs::text as most_common_freqs from pg_stats where tablename = 's' and attname = 'cat'" > mcv.txt
  $Q -tAc "select array_length(most_common_vals, 1) as values_in_the_list, (select sum(f) from unnest(most_common_freqs) as f) as they_add_up_to from pg_stats where tablename = 's' and attname = 'cat'" >> mcv.txt
  $Q -tAc "select (10000 * (select most_common_freqs[array_position(most_common_vals::text::text[], 'a')] from pg_stats where tablename = 's' and attname = 'cat'))::int as rows_by_hand, (select count(*) from s where cat = 'a') as rows_really" >> mcv.txt
  $Q -c "explain select * from s where cat = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> mcv.txt
  $Q -tAc "select (10000 * (select most_common_freqs[array_position(most_common_vals::text::text[], 'd')] from pg_stats where tablename = 's' and attname = 'cat'))::int as rows_by_hand, (select count(*) from s where cat = 'd') as rows_really" >> mcv.txt
  $Q -c "explain select * from s where cat = 'd'" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> mcv.txt
  $Q -c "explain select * from s where cat = 'zzz'" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> mcv.txt
  $Q -tAc "select array_length(histogram_bounds, 1) as bounds_in_the_histogram, (histogram_bounds::text::numeric[])[1] as the_first_bound, (histogram_bounds::text::numeric[])[2] as the_second_bound, (histogram_bounds::text::numeric[])[101] as the_last_bound from pg_stats where tablename = 's' and attname = 'val'" > hist.txt
  $Q -tAc "select (select count(*) from unnest(histogram_bounds::text::numeric[]) as b where b < 2500) as buckets_entirely_below, (10000 * 25.0 / 100)::int as rows_by_hand, (select count(*) from s where val < 2500) as rows_really from pg_stats where tablename = 's' and attname = 'val'" >> hist.txt
  $Q -c "explain select * from s where val < 2500" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> hist.txt
  $Q -tAc "select attname, correlation from pg_stats where tablename = 's' and attname in ('id', 'm', 'val') order by attname" >> hist.txt
  $Q -tAc "select array_length(most_common_vals, 1) as values_in_the_list, n_distinct from pg_stats where tablename = 's' and attname = 'm'" > other.txt
  $Q -tAc "with st as (select n_distinct, coalesce((select sum(f) from unnest(most_common_freqs) as f), 0) as mcf, coalesce(array_length(most_common_vals, 1), 0) as nmcv from pg_stats where tablename = 's' and attname = 'm') select round(((1 - mcf) / (n_distinct - nmcv))::numeric, 6) as selectivity_by_hand, (10000 * (1 - mcf) / (n_distinct - nmcv))::int as rows_by_hand, (select count(*) from s where m = 42) as rows_really from st" >> other.txt
  $Q -c "explain select * from s where m = 42" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> other.txt
  $Q -tAc "select most_common_vals::text as most_common_vals, most_common_freqs::text as most_common_freqs from pg_stats where tablename = 's' and attname = 'flag'" >> other.txt
  $Q -c "explain select * from s where flag" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> other.txt
  $Q -tAc "select null_frac, (10000 * null_frac)::int as rows_with_a_null_by_hand, (select count(*) from s where note is null) as rows_really from pg_stats where tablename = 's' and attname = 'note'" >> other.txt
  $Q -c "explain select * from s where note is null" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> other.txt
  $Q -tAc "select stakind1, stakind2, stakind3, stakind4, stakind5 from pg_statistic where starelid = 's'::regclass and staattnum = (select attnum from pg_attribute where attrelid = 's'::regclass and attname = 'cat')" >> other.txt
  $Q -tAc "select stakind1, stakind2, stakind3 from pg_statistic where starelid = 's'::regclass and staattnum = (select attnum from pg_attribute where attrelid = 's'::regclass and attname = 'val')" >> other.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has what analyze wrote down"
    run: cd /home/learner/lab/st-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5576|10000|4|500
      s|10000|74
      s_pkey|10000|30
      17
      cat|0|2|4
      flag|0|1|2
      id|0|4|-1
      m|0|4|500
      note|0.02|9|-0.98
      val|0|5|-1
  - name: "mcv.txt has the frequencies and the estimates"
    run: cd /home/learner/lab/st-t1 && test -s mcv.txt && cat mcv.txt
    expect: |
      {a,b,c,d}|{0.5,0.3,0.15,0.05}
      4|1
      5000|5000
      rows=5000
      500|500
      rows=500
      rows=1
  - name: "hist.txt has the histogram and the correlation"
    run: cd /home/learner/lab/st-t1 && test -s hist.txt && cat hist.txt
    expect: |
      101|1|100|10000
      25|2500|2499
      rows=2499
      id|1
      m|0.051396
      val|1
  - name: "other.txt has the leftover arithmetic"
    run: cd /home/learner/lab/st-t1 && test -s other.txt && cat other.txt
    expect: |
      100|500
      0.002000|20|20
      rows=20
      {f,t}|{0.9,0.1}
      rows=1000
      0.02|200|200
      rows=200
      1|3|0|0|0
      2|3|0
```
```task
id: p-st-when-the-estimate-is-wrong
title: "When the estimate is wrong"
folder: /home/learner/lab/st-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-t2
  cd /home/learner/lab/st-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt ext.txt stale.txt fresh.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5577 with autovacuum off and a table of ten thousand rows with two text columns holding identical values, analyze it, then write facts.txt with the port and the rows, the rows a condition on two independent columns gives by hand and really and from the planner, and the same three for a condition on the two identical columns.
  2. Write ext.txt with an extended statistics object of your own over the two identical columns collecting dependencies and the distinct count, with its name and its columns and its kinds, then the dependencies it found, the distinct count of the combination, and the estimate and the real count once it exists.
  3. Write stale.txt with the real rows and the rows the planner sees after ten thousand more rows have been inserted without an analyze, the estimate a condition on the text column gets, the live tuples and the modifications since the last analyze and whether it has ever been analyzed, then the row count and the frequency after an analyze with the new estimate and the real count.
  4. Write fresh.txt with the row count and the page count and the rows in the statistics view for a table of a thousand rows that has never been analyzed with the estimate it gets, then the same three and the real count after an analyze with the new estimate, and the statistics target of one column set to ten with the boundaries that gives and the estimate, then whether the target reads null once it has been set back.
hints:
  - 'create statistics takes the kinds in brackets before the columns, and the object is empty until the next analyze'
  - 'pg_stats_ext is the readable view over the object, with one row per object rather than per column'
  - 'n_mod_since_analyze in pg_stat_user_tables is the counter autovacuum watches, and a statistics reading can lag a second'
  - 'alter table alter column set statistics takes a number or minus one, and minus one is stored as a null in this version'
solution: |
  cd /home/learner/lab/st-t2
  W=/home/learner/lab/st-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5577" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5577 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5577 -d postgres"
  $Q -q -c "create table s (id int primary key, cat text, cat_copy text, m int) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into s select i, case when i <= 5000 then 'a' when i <= 8000 then 'b' when i <= 9500 then 'c' else 'd' end, case when i <= 5000 then 'a' when i <= 8000 then 'b' when i <= 9500 then 'c' else 'd' end, i % 500 from generate_series(1, 10000) as i" -c "analyze s"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from s) as the_rows" > facts.txt
  $Q -tAc "select (10000 * 0.5 * (1.0 / 500))::int as rows_by_hand, (select count(*) from s where cat = 'a' and m = 42) as rows_really" >> facts.txt
  $Q -c "explain select * from s where cat = 'a' and m = 42" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> facts.txt
  $Q -tAc "select (10000 * 0.5 * 0.5)::int as rows_by_hand, (select count(*) from s where cat = 'a' and cat_copy = 'a') as rows_really" >> facts.txt
  $Q -c "explain select * from s where cat = 'a' and cat_copy = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> facts.txt
  $Q -q -c "create statistics st_cat (dependencies, ndistinct) on cat, cat_copy from s" -c "analyze s"
  $Q -tAc "select statistics_name, attnames::text as attnames, kinds::text as kinds from pg_stats_ext where tablename = 's'" > ext.txt
  $Q -tAc "select dependencies::text as the_dependencies from pg_stats_ext where statistics_name = 'st_cat'" >> ext.txt
  $Q -tAc "select n_distinct::text as the_combination from pg_stats_ext where statistics_name = 'st_cat'" >> ext.txt
  $Q -c "explain select * from s where cat = 'a' and cat_copy = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> ext.txt
  $Q -tAc "select count(*) as rows_really from s where cat = 'a' and cat_copy = 'a'" >> ext.txt
  $Q -q -c "insert into s select 10000 + i, 'a', 'a', i % 500 from generate_series(1, 10000) as i"
  $Q -tAc "select (select count(*) from s) as rows_really, (select reltuples::bigint from pg_class where relname = 's') as reltuples_the_planner_sees" > stale.txt
  $Q -c "explain select * from s where cat = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> stale.txt
  $Q -tAc "select n_live_tup, n_mod_since_analyze, last_analyze is not null as it_has_been_analyzed from pg_stat_user_tables where relname = 's'" >> stale.txt
  $Q -q -c "analyze s"
  $Q -tAc "select (select reltuples::bigint from pg_class where relname = 's') as reltuples_now, (select most_common_freqs[array_position(most_common_vals::text::text[], 'a')] from pg_stats where tablename = 's' and attname = 'cat') as frequency_of_a_now" >> stale.txt
  $Q -c "explain select * from s where cat = 'a'" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> stale.txt
  $Q -tAc "select count(*) as rows_really from s where cat = 'a'" >> stale.txt
  $Q -q -c "create table fresh (x int) with (autovacuum_enabled = false)" -c "insert into fresh select i % 50 from generate_series(1, 1000) as i"
  $Q -tAc "select (select reltuples::bigint from pg_class where relname = 'fresh') as reltuples, (select relpages from pg_class where relname = 'fresh') as relpages, (select count(*) from pg_stats where tablename = 'fresh') as rows_in_pg_stats" > fresh.txt
  $Q -c "explain select * from fresh where x = 5" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> fresh.txt
  $Q -q -c "analyze fresh"
  $Q -tAc "select (select reltuples::bigint from pg_class where relname = 'fresh') as reltuples_now, (select relpages from pg_class where relname = 'fresh') as relpages_now, (select count(*) from fresh where x = 5) as rows_really" >> fresh.txt
  $Q -c "explain select * from fresh where x = 5" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> fresh.txt
  $Q -q -c "alter table s alter column m set statistics 10" -c "analyze s"
  $Q -tAc "select attstattarget as the_target from pg_attribute where attrelid = 's'::regclass and attname = 'm'" >> fresh.txt
  $Q -tAc "select array_length(histogram_bounds, 1) as bounds_now, n_distinct from pg_stats where tablename = 's' and attname = 'm'" >> fresh.txt
  $Q -c "explain select * from s where m = 42" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> fresh.txt
  $Q -q -c "alter table s alter column m set statistics -1" -c "analyze s"
  $Q -tAc "select attstattarget is null as the_target_is_null_again from pg_attribute where attrelid = 's'::regclass and attname = 'm'" >> fresh.txt
  $Q -tAc "select array_length(histogram_bounds, 1) as bounds_again from pg_stats where tablename = 's' and attname = 'm'" >> fresh.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the underestimate"
    run: cd /home/learner/lab/st-t2 && test -s facts.txt && cat facts.txt
    expect: |
      5577|10000
      10|10
      rows=10
      2500|5000
      rows=2500
  - name: "ext.txt has the extended statistics"
    run: cd /home/learner/lab/st-t2 && test -s ext.txt && cat ext.txt
    expect: |
      st_cat|{cat,cat_copy}|{d,f}
      {"2 => 3": 1.000000, "3 => 2": 1.000000}
      {"2, 3": 4}
      rows=5000
      5000
  - name: "stale.txt has the stale row count"
    run: cd /home/learner/lab/st-t2 && test -s stale.txt && cat stale.txt
    expect: |
      20000|10000
      rows=9909
      20000|10000|t
      20000|0.75
      rows=15000
      15000
  - name: "fresh.txt has the table with no statistics"
    run: cd /home/learner/lab/st-t2 && test -s fresh.txt && cat fresh.txt
    expect: |
      -1|0|0
      rows=13
      1000|5|20
      rows=20
      10
      11|500
      rows=40
      t
      101
```
```task
id: p-st-estimates-across-the-engines
title: "Estimates across the engines"
folder: /home/learner/lab/st-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/st-t3
  cd /home/learner/lab/st-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt actual.txt mysql.txt sqlite.txt initdb.log lab.log st1.db
  mysql learner -e "drop table if exists xs"
goal: |
  1. Make a cluster of your own on port 5578 with autovacuum off and two tables, one of ten thousand rows and one of two thousand whose values are a fifth of the first, analyze both, then write facts.txt with the port and the rows of each, the distinct counts of the two join columns, the rows a join gives by hand and really, the three row counts the plan reports, and every setting whose name mentions statistics.
  2. Write actual.txt with the estimate and the actual row count for three conditions read out of explain analyze, then an index on an expression with the statistics row it gives and its distinct count and its most common values, and the estimate and the real count for a condition on that expression.
  3. Write mysql.txt with a table of a hundred rows of your own in the other server engine, the parts of its indexes from the statistics catalogue, what analyze reports, the rows and the filter percentage a range condition gets before any histogram, then the histogram on eight buckets with its type and the buckets asked for and built and the sampling rate, its first and last bucket, the rows and the filter percentage afterwards, the real count, the histograms left once it is dropped, and the tables of yours left.
  4. Write sqlite.txt with a SQLite table of a thousand rows with an index, how many tables are named after statistics before and after an analyze, the statistics row with its three fields, the plan a condition on the indexed column gets, the real count, how many compile options mention statistics, and a three row table naming where the numbers live in each engine and what each one keeps.
hints:
  - 'the join estimate is the product of the two row counts over the larger distinct count, and a distinct count of minus one means every value is distinct'
  - 'explain with analyze on and timing off and buffers off prints the estimate and the actual on the same line, and grep -oE on rows= takes both'
  - 'analyze table in the other engine takes update histogram on a column with a bucket count, and the json lives in information_schema.column_statistics'
  - 'the tenth and eleventh fields of the last line of that engine explain output are the rows and the filter percentage, which awk prints'
solution: |
  cd /home/learner/lab/st-t3
  W=/home/learner/lab/st-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5578" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5578 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5578 -d postgres"
  $Q -q -c "create table s (id int primary key, cat text, m int) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into s select i, case when i <= 5000 then 'a' when i <= 8000 then 'b' when i <= 9500 then 'c' else 'd' end, i % 500 from generate_series(1, 10000) as i" -c "create table c2 (sid int, extra text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into c2 select i * 5, 'x' from generate_series(1, 2000) as i" -c "analyze s" -c "analyze c2"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from s) as rows_in_s, (select count(*) from c2) as rows_in_c2" > facts.txt
  $Q -tAc "select (select n_distinct from pg_stats where tablename = 's' and attname = 'id') as distinct_ids, (select n_distinct from pg_stats where tablename = 'c2' and attname = 'sid') as distinct_sids" >> facts.txt
  $Q -tAc "select (10000 * 2000 * (1.0 / 10000))::int as rows_by_hand, (select count(*) from s join c2 on c2.sid = s.id) as rows_really" >> facts.txt
  $Q -c "explain select * from s join c2 on c2.sid = s.id" 2>&1 | grep -oE "rows=[0-9]+" | head -3 >> facts.txt
  $Q -tAc "select name, setting, context from pg_settings where name like '%statistics%' order by name" >> facts.txt
  $Q -c "explain (analyze, timing off, buffers off) select * from s where cat = 'd'" 2>&1 | grep -oE "rows=[0-9.]+" | head -2 > actual.txt
  $Q -c "explain (analyze, timing off, buffers off) select * from s where m = 42" 2>&1 | grep -oE "rows=[0-9.]+" | head -2 >> actual.txt
  $Q -c "explain (analyze, timing off, buffers off) select * from s where cat = 'a' and m = 42" 2>&1 | grep -oE "rows=[0-9.]+" | head -2 >> actual.txt
  $Q -q -c "create index s_lower_cat on s ((lower(cat)))" -c "analyze s"
  $Q -tAc "select tablename, attname, n_distinct, most_common_vals::text as most_common_vals from pg_stats where tablename = 's_lower_cat'" >> actual.txt
  $Q -c "explain select * from s where lower(cat) = 'b'" 2>&1 | grep -oE "rows=[0-9]+" | head -1 >> actual.txt
  $Q -tAc "select count(*) as rows_really from s where lower(cat) = 'b'" >> actual.txt
  mysql learner -e "create table xs (id int primary key, cat varchar(10), n int, key (cat)) engine = innodb"
  mysql learner -e "insert into xs select seq, case when seq <= 50 then 'a' when seq <= 80 then 'b' else 'c' end, seq % 10 from (with recursive r (seq) as (select 1 union all select seq + 1 from r where seq < 100) select seq from r) as g"
  mysql learner -N -e "select concat('rows in xs ', count(*)) from xs" > mysql.txt
  mysql learner -e "select index_name, seq_in_index, column_name, nullable, index_type from information_schema.statistics where table_schema = 'learner' and table_name = 'xs' order by index_name, seq_in_index" >> mysql.txt
  mysql learner -e "analyze table xs" >> mysql.txt
  mysql learner -e "explain select * from xs where n < 3" | tail -1 | awk '{print "rows " $10 " filtered " $11}' >> mysql.txt
  mysql learner -e "analyze table xs update histogram on n with 8 buckets" >> mysql.txt
  mysql learner -e "select json_unquote(json_extract(histogram, '\$.\"histogram-type\"')) as the_histogram_type, json_extract(histogram, '\$.\"number-of-buckets-specified\"') as the_buckets_asked_for, json_length(json_extract(histogram, '\$.buckets')) as the_buckets_it_built, json_extract(histogram, '\$.\"sampling-rate\"') as the_sampling_rate from information_schema.column_statistics where table_name = 'xs'" >> mysql.txt
  mysql learner -e "select json_extract(histogram, '\$.buckets[0]') as the_first_bucket, json_extract(histogram, '\$.buckets[7]') as the_last_bucket from information_schema.column_statistics where table_name = 'xs'" >> mysql.txt
  mysql learner -e "explain select * from xs where n < 3" | tail -1 | awk '{print "rows " $10 " filtered " $11}' >> mysql.txt
  mysql learner -N -e "select concat('rows really ', count(*)) from xs where n < 3" >> mysql.txt
  mysql learner -e "analyze table xs drop histogram on n" > /dev/null
  mysql learner -N -e "select concat('histograms left ', count(*)) from information_schema.column_statistics where table_name = 'xs'" >> mysql.txt
  mysql learner -e "drop table xs"
  mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f st1.db
  stdbuf -oL sqlite3 st1.db "create table ss (id integer primary key, cat text)" "insert into ss select value, case when value <= 500 then 'a' when value <= 800 then 'b' else 'c' end from generate_series(1, 1000)" "create index ss_cat on ss (cat)" "select count(*) as the_rows from ss" > sqlite.txt
  stdbuf -oL sqlite3 st1.db "select count(*) as tables_named_after_statistics from sqlite_master where name like 'sqlite_stat%'" >> sqlite.txt
  stdbuf -oL sqlite3 st1.db "analyze" "select count(*) as tables_named_after_statistics_now from sqlite_master where name like 'sqlite_stat%'" >> sqlite.txt
  stdbuf -oL sqlite3 -table st1.db "select tbl, idx, stat from sqlite_stat1 order by idx" >> sqlite.txt
  stdbuf -oL sqlite3 -table st1.db "explain query plan select * from ss where cat = 'b'" >> sqlite.txt
  stdbuf -oL sqlite3 st1.db "select count(*) as rows_really from ss where cat = 'b'" >> sqlite.txt
  stdbuf -oL sqlite3 st1.db "select count(*) as compile_options_about_statistics from pragma_compile_options where compile_options like '%STAT%'" >> sqlite.txt
  stdbuf -oL sqlite3 -table st1.db "select 'postgres' as the_engine, 'pg_stats per column' as where_the_numbers_are, 'frequencies and a histogram' as what_it_keeps union all select 'mysql', 'information_schema.column_statistics', 'an equi height histogram as json' union all select 'sqlite', 'sqlite_stat1', 'rows and rows per key'" >> sqlite.txt
  rm -f st1.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the join estimate"
    run: cd /home/learner/lab/st-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5578|10000|2000
      -1|-1
      2000|2000
      rows=2000
      rows=10000
      rows=2000
      default_statistics_target|100|user
  - name: "actual.txt has the estimate against the actual"
    run: cd /home/learner/lab/st-t3 && test -s actual.txt && cat actual.txt
    expect: |
      rows=500
      rows=500.00
      rows=20
      rows=20.00
      rows=10
      rows=10.00
      s_lower_cat|lower|4|{a,b,c,d}
      rows=3000
      3000
  - name: "mysql.txt has the histogram as json"
    run: cd /home/learner/lab/st-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      rows in xs 100
      INDEX_NAME	SEQ_IN_INDEX	COLUMN_NAME	NULLABLE	INDEX_TYPE
      cat	1	cat	YES	BTREE
      PRIMARY	1	id		BTREE
      Table	Op	Msg_type	Msg_text
      learner.xs	analyze	status	OK
      rows 100 filtered 33.33
      Table	Op	Msg_type	Msg_text
      learner.xs	histogram	status	Histogram statistics created for column 'n'.
      the_histogram_type	the_buckets_asked_for	the_buckets_it_built	the_sampling_rate
      equi-height	8	8	1.0
      the_first_bucket	the_last_bucket
      [0, 1, 0.2, 2]	[9, 9, 1.0, 1]
      rows 100 filtered 30.00
      rows really 30
      histograms left 0
      tables of mine left 0
  - name: "sqlite.txt has the one statistics row"
    run: cd /home/learner/lab/st-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      1000
      0
      1
      +-----+--------+----------+
      | tbl |  idx   |   stat   |
      +-----+--------+----------+
      | ss  | ss_cat | 1000 334 |
      +-----+--------+----------+
      QUERY PLAN
      `--SEARCH ss USING COVERING INDEX ss_cat (cat=?)
      300
      1
      +------------+--------------------------------------+----------------------------------+
      | the_engine |        where_the_numbers_are         |          what_it_keeps           |
      +------------+--------------------------------------+----------------------------------+
      | postgres   | pg_stats per column                  | frequencies and a histogram      |
      | mysql      | information_schema.column_statistics | an equi height histogram as json |
      | sqlite     | sqlite_stat1                         | rows and rows per key            |
      +------------+--------------------------------------+----------------------------------+
```
