---
id: analyze-and-statistics-targets
title: "ANALYZE and statistics targets"
summary: "The statistics in the previous lesson came from somewhere. This lesson runs ANALYZE at a low target and a high one against the same table, watches the most common values list grow and the estimate go from wrong to exact, reads how many rows the sample took, and covers the per-column target, the distinct count override and what a table with no statistics at all looks like."
minutes: 50
objectives:
  - Run ANALYZE on a table, on one column, and with VERBOSE, and read what it reports
  - Change a column's statistics target and measure what the estimate did
  - Work out how many rows a given target makes ANALYZE read
  - Find the target and the distinct count override in the catalog
  - Recognise a table that has never been analyzed from its plan
  - Collect the same statistics in MySQL and SQLite
sources:
  - title: "PostgreSQL ANALYZE"
    url: https://www.postgresql.org/docs/18/sql-analyze.html
  - title: "PostgreSQL planner statistics and ALTER TABLE SET STATISTICS"
    url: https://www.postgresql.org/docs/18/planner-stats.html
resources:
  - kind: reference
    title: "MySQL ANALYZE TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/analyze-table.html
  - kind: reference
    title: "SQLite PRAGMA optimize"
    url: https://www.sqlite.org/pragma.html#pragma_optimize
---

The previous lesson read the statistics and did the planner's arithmetic over them. It never asked how good those statistics are, because every table in it was analyzed at a target of ten thousand, which on a table that size reads every row.

That is not the default. The default target is a hundred, which samples thirty thousand rows and keeps at most a hundred values per column in the most common values list. Both of those numbers matter: the sample is why statistics on a large table are approximate, and the list length is why a column with more than a hundred interesting values gets estimates that are wrong in a particular, recognisable way.

This lesson is one table analyzed at two targets. Everything else in it, the per-column target, the single-column ANALYZE, the distinct count override and the empty statistics of a table nobody analyzed, follows from the same two commands.

## The table

Two thousand five hundred and fifty rows and fifty tags, where the tag number is also how common it is: tag one appears twice, tag fifty appears a hundred times, and every tag in between appears twice its number. The table is small on purpose, so that both of the targets below read all of it and nothing in the lesson depends on which rows a sample happened to pick.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists at_s" -c "create table at_s (id bigint generated always as identity primary key, tag text not null, amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into at_s (tag, amount) select 'tag' || lpad(k::text, 2, '0'), ((k * 1000 + s) / 100.0)::numeric(10,2) from generate_series(1, 50) k, generate_series(1, 2 * k) s" && psql -tAq -c "select count(*) || ' rows in ' || (pg_relation_size('at_s') / 8192) || ' pages, ' || count(distinct tag) || ' tags, ' || count(distinct amount) || ' amounts' from at_s" -c "select 'tag' || lpad(k::text, 2, '0') || ' appears ' || (2 * k) || ' times' from generate_series(1, 50, 49) k"
2550 rows in 17 pages, 50 tags, 2550 amounts
tag01 appears 2 times
tag50 appears 100 times
```

## The target, and where it lives

There is a server-wide default, and a per-column override that is empty until you set it.

```console runnable
$ psql -tAq -c "select attname || ' | target ' || coalesce(attstattarget::text, 'null') || ' | options ' || coalesce(attoptions::text, 'none') from pg_attribute where attrelid = 'at_s'::regclass and attnum > 0 order by attnum" -c "show default_statistics_target"
id | target null | options none
tag | target null | options none
amount | target null | options none
100
```

A null target on a column means use the server default, which is a hundred. The default is a normal configuration setting and can be changed for the server or for one session, and the configuration module has where. The per-column value is the one worth knowing, because raising the target for a whole server makes every ANALYZE of every table slower and a column that needs it rarely comes alone. [[configuration]]

## A target of ten

Low enough to see the limit working.

```console runnable
$ psql -q -c "alter table at_s alter column tag set statistics 10" -c "analyze at_s" && psql -tAq -c "select 'distinct ' || n_distinct || ' | mcvs ' || coalesce(array_length(most_common_vals, 1), 0) || ' | buckets ' || coalesce(array_length(histogram_bounds, 1), 0) from pg_stats where tablename = 'at_s' and attname = 'tag'" -c "select most_common_vals from pg_stats where tablename = 'at_s' and attname = 'tag'"
distinct 50 | mcvs 10 | buckets 11
{tag50,tag49,tag48,tag47,tag46,tag45,tag44,tag43,tag42,tag41}
```

Three numbers came out of that ANALYZE. The distinct count is fifty, which is right: a sample that reads every row sees every value. The most common values list holds ten, which is the target. And the histogram has eleven bounds, which is the target plus one, built over the values that did not make the list.

The list holds the ten commonest, which here is tags forty-one to fifty, printed with the commonest first.

## What that costs

Two equality conditions, one on a tag just outside the list and one on a tag near the bottom.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from at_s where tag = 'tag40'" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from at_s where tag = 'tag05'"
Aggregate  (cost=48.98..48.99 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on at_s  (cost=0.00..48.88 rows=41 width=0) (actual rows=80.00 loops=1)
        Filter: (tag = 'tag40'::text)
        Rows Removed by Filter: 2470
Aggregate  (cost=48.98..48.99 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on at_s  (cost=0.00..48.88 rows=41 width=0) (actual rows=10.00 loops=1)
        Filter: (tag = 'tag05'::text)
        Rows Removed by Filter: 2540
```

The same estimate for both, forty-one rows, against eighty rows and ten rows measured.

The arithmetic is the one the previous lesson ended on. The ten listed tags account for nine hundred and ten of the two thousand five hundred and fifty rows, so the leftover frequency is one thousand six hundred and forty rows spread over the forty values the planner has no numbers for, which is forty-one each. Every value outside the list gets that same answer, whether it appears twice or eighty times.

That flat answer is the signature of a statistics target that is too low for the column. It is not a wrong frequency; it is no frequency at all, replaced by an average.

## A target of ten thousand

```console runnable
$ psql -q -c "alter table at_s alter column tag set statistics 10000" -c "analyze at_s" && psql -tAq -c "select 'distinct ' || n_distinct || ' | mcvs ' || coalesce(array_length(most_common_vals, 1), 0) || ' | buckets ' || coalesce(array_length(histogram_bounds, 1), 0) from pg_stats where tablename = 'at_s' and attname = 'tag'"
distinct 50 | mcvs 50 | buckets 0
```

Fifty values in the list and no histogram, because once every value is listed there is nothing left for a histogram to describe.

## The same two queries

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from at_s where tag = 'tag40'" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from at_s where tag = 'tag05'"
Aggregate  (cost=49.08..49.09 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on at_s  (cost=0.00..48.88 rows=80 width=0) (actual rows=80.00 loops=1)
        Filter: (tag = 'tag40'::text)
        Rows Removed by Filter: 2470
Aggregate  (cost=48.90..48.91 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on at_s  (cost=0.00..48.88 rows=10 width=0) (actual rows=10.00 loops=1)
        Filter: (tag = 'tag05'::text)
        Rows Removed by Filter: 2540
```

Eighty estimated against eighty measured, and ten against ten. Nothing changed about the table, the query or the index. The planner was given a frequency per value instead of an average, and the estimates became exact.

This is the whole case for raising a target, and it is also the limit of what raising a target can do. It buys you a longer list of values and a finer histogram. It cannot help with a pattern, a function call around a column, or two columns that are not independent, which are the other three cases from the previous lesson.

## How many rows ANALYZE reads

VERBOSE reports the sample.

```console runnable
$ psql -c "analyze verbose at_s" 2>&1 | grep "^INFO"
INFO:  analyzing "public.at_s"
INFO:  "at_s": scanned 17 of 17 pages, containing 2550 live rows and 0 dead rows; 2550 rows in sample, 2550 estimated total rows
INFO:  finished analyzing table "learner.public.at_s"
```

The rule is three hundred rows per unit of target, so the target of ten thousand this column now carries asks for three million rows, and the table has two and a half thousand, so every row was read. The three numbers to read on that line are the pages it scanned out of the pages the table has, the live rows it found, and the rows it kept in the sample.

## The sample on a bigger table

The same command against a hundred thousand rows, at the default target.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists at_t" -c "create table at_t (id bigint generated always as identity primary key, cust int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into at_t (cust, note) select (g % 50) + 1, 'note for row ' || g from generate_series(1, 100000) g" && psql -c "analyze verbose at_t" 2>&1 | grep "scanned"
INFO:  "at_t": scanned 736 of 736 pages, containing 100000 live rows and 0 dead rows; 30000 rows in sample, 100000 estimated total rows
```

Thirty thousand rows in the sample, which is three hundred times the default target of a hundred. The page count is the whole table even so, because the sampler has to visit a page to take rows from it and thirty thousand rows are spread over all of them. The estimated total rows is exact for the same reason.

Raise one column's target and the whole table is read.

```console runnable
$ psql -q -c "alter table at_t alter column cust set statistics 10000" && psql -c "analyze verbose at_t" 2>&1 | grep "scanned"
INFO:  "at_t": scanned 736 of 736 pages, containing 100000 live rows and 0 dead rows; 100000 rows in sample, 100000 estimated total rows
```

A hundred thousand rows in the sample. The sample size is three hundred times the largest target among the columns being analyzed, so one column at ten thousand makes ANALYZE read everything, for every column. On a table of ten million rows that is the difference between reading three hundred thousand rows and reading all ten million, and it is the real cost of a high target: not the size of the statistics, but the time ANALYZE spends and the pages it pulls through the cache.

## A target per column

Targets are set per column because columns differ.

```console runnable
$ psql -q -c "alter table at_s alter column amount set statistics 10" -c "alter table at_s alter column tag set statistics 1000" -c "analyze at_s" && psql -tAq -c "select attname || ' | mcvs ' || coalesce(array_length(most_common_vals, 1), 0) || ' | buckets ' || coalesce(array_length(histogram_bounds, 1), 0) from pg_stats where tablename = 'at_s' and attname in ('tag','amount') order by attname"
amount | mcvs 0 | buckets 11
tag | mcvs 50 | buckets 0
```

One ANALYZE, two columns, two different amounts of detail. The amount column got a target of ten, so eleven histogram bounds; the tag column got a thousand, so all fifty of its values in the list.

That is how a real table is tuned. The columns in the WHERE clauses that matter get a high target, and the rest keep the default.

## One column at a time

ANALYZE can be told which columns to look at.

```console runnable
$ psql -q -c "alter table at_s alter column amount set statistics 200" -c "analyze at_s (amount)" && psql -tAq -c "select attname || ' | mcvs ' || coalesce(array_length(most_common_vals, 1), 0) || ' | buckets ' || coalesce(array_length(histogram_bounds, 1), 0) from pg_stats where tablename = 'at_s' and attname in ('tag','amount') order by attname"
amount | mcvs 0 | buckets 201
tag | mcvs 50 | buckets 0
```

The amount column went from eleven bounds to two hundred and one, and the tag column was left exactly as it was. On a wide table this is the difference between re-reading everything and re-reading one column, and it is what you want after changing one column's target.

## Back to the default

```console runnable
$ psql -tAq -c "select attname || ' | target ' || coalesce(attstattarget::text, 'null') from pg_attribute where attrelid = 'at_s'::regclass and attnum > 0 order by attnum" && psql -q -c "alter table at_s alter column tag set statistics default" -c "alter table at_s alter column amount set statistics -1" && psql -tAq -c "select attname || ' | target ' || coalesce(attstattarget::text, 'null') from pg_attribute where attrelid = 'at_s'::regclass and attnum > 0 order by attnum"
id | target null
tag | target 1000
amount | target 200
id | target null
tag | target null
amount | target null
```

Both forms do the same thing. The word default is the modern spelling and minus one is the old one, and both put the column back to the server default, which the catalog shows as null.

One thing that command did not do is change any statistics. The target is only read by ANALYZE, so until the next ANALYZE runs the column keeps whatever it had, at whatever target produced it.

## The ceiling

```console runnable
$ psql -c "alter table at_s alter column tag set statistics 10001"
WARNING:  lowering statistics target to 10000
ALTER TABLE
```

Ten thousand is the maximum, and asking for more is a warning rather than an error: the value is silently lowered and the command succeeds. There is no way to keep more than ten thousand values in the list.

## Overriding the distinct count

One statistic can be set by hand instead of measured. It is the one the sample is worst at.

```console runnable
$ psql -q -c "alter table at_s alter column tag set statistics 10" -c "alter table at_s alter column tag set (n_distinct = 100)" -c "analyze at_s" && psql -tAq -c "select 'distinct ' || n_distinct || ' | mcvs ' || coalesce(array_length(most_common_vals, 1), 0) from pg_stats where tablename = 'at_s' and attname = 'tag'" -c "select attoptions from pg_attribute where attrelid = 'at_s'::regclass and attname = 'tag'" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from at_s where tag = 'tag05'"
distinct 100 | mcvs 10
{n_distinct=100}
Aggregate  (cost=48.92..48.93 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on at_s  (cost=0.00..48.88 rows=18 width=0) (actual rows=10.00 loops=1)
        Filter: (tag = 'tag05'::text)
        Rows Removed by Filter: 2540
```

The distinct count in `pg_stats` now says a hundred, which is a lie, and the plan shows what the lie costs: the leftover frequency is divided by ninety values instead of forty, so the estimate for a non-listed tag drops from forty-one to eighteen.

The reason the override exists is the opposite case. On a large table the distinct count comes from a sample, and sampling is bad at counting distinct values: a column with a million distinct values in a billion rows can look like it has a few thousand, which makes every equality estimate on it far too large. When raising the target does not fix it, you can state the number, and a negative value states it as a fraction of the row count so it keeps up as the table grows.

It is an override, not a hint, so it survives every ANALYZE until you remove it.

```console runnable
$ psql -q -c "alter table at_s alter column tag reset (n_distinct)" -c "analyze at_s" && psql -tAq -c "select 'distinct ' || n_distinct || ' | mcvs ' || coalesce(array_length(most_common_vals, 1), 0) from pg_stats where tablename = 'at_s' and attname = 'tag'"
distinct 50 | mcvs 10
```

## When the table was last analyzed

```console runnable
$ psql -tAq -c "select relname || ' | analyzed ' || analyze_count || ' times | last_analyze recorded ' || (last_analyze is not null) from pg_stat_user_tables where relname = 'at_s'"
at_s | analyzed 7 times | last_analyze recorded true
```

Two columns of the statistics views answer the question you will ask first about any bad estimate. The count is how many times ANALYZE has run on the table, by hand or by autovacuum, and the timestamp is when it last finished. A table with no timestamp has never been analyzed, and a timestamp from last month on a table that is written to every minute is its own answer. The monitoring module has the rest of these views. [[monitoring]]

Autovacuum runs ANALYZE for you when a table has changed enough, which for a growing table means roughly every ten per cent. It uses the same targets. What it will not do is react instantly after a bulk load, and it skips tables where autovacuum is switched off, which is how this lesson keeps its tables still. [[mvcc-and-vacuum]]

## A table that was never analyzed

The last case is the one you meet on a freshly restored database.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists at_u" -c "create table at_u (id bigint generated always as identity primary key, tag text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into at_u (tag) select 'tag' || lpad(((g % 50) + 1)::text, 2, '0') from generate_series(1, 2550) g" && psql -tAq -c "select count(*) || ' rows in pg_stats for at_u' from pg_stats where tablename = 'at_u'" -c "select reltuples || ' rows and ' || relpages || ' pages recorded, ' || (pg_relation_size('at_u') / 8192) || ' pages on disk' from pg_class where relname = 'at_u'" -c "explain select * from at_u" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from at_u where tag = 'tag05'"
0 rows in pg_stats for at_u
-1 rows and 0 pages recorded, 14 pages on disk
Seq Scan on at_u  (cost=0.00..30.80 rows=1680 width=40)
Aggregate  (cost=35.02..35.03 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on at_u  (cost=0.00..35.00 rows=8 width=0) (actual rows=51.00 loops=1)
        Filter: (tag = 'tag05'::text)
        Rows Removed by Filter: 2499
```

No rows in `pg_stats` at all, and the catalog row count is minus one, which is the value PostgreSQL uses for not known rather than for zero.

The planner still produced a plan, and the numbers in it are worth following. It asked the file how big it is, got fourteen pages, divided the page size by the estimated width of a row, and arrived at one thousand six hundred and eighty rows. Then for the equality it applied its last-resort selectivity of one in two hundred, giving eight rows against the fifty-one that are there.

So a never-analyzed table does not get a wrong row count because of its size, which is measured. It gets wrong estimates for every condition, because there are no statistics to apply and every condition falls back to a constant.

## MySQL

MySQL collects index statistics automatically and histograms only on request.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists at_m; create table at_m (id int primary key auto_increment, tag varchar(10) not null, amount decimal(10,2) not null, index at_m_tag (tag)) engine = innodb; insert into at_m (tag, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2550) select concat('tag', lpad(((n % 50) + 1), 2, '0')), n / 100 from s;" && mysql learner -N -B -e "select @@innodb_stats_persistent as persistent, @@innodb_stats_persistent_sample_pages as sample_pages, @@innodb_stats_auto_recalc as auto_recalc, @@histogram_generation_max_mem_size as histogram_memory"
1	20	1	20000000
```

The four settings say how. The persistent flag means index statistics are stored on disk rather than recomputed at startup. The sample pages setting is the equivalent of the statistics target for index statistics, and it is twenty pages per index, which is a much smaller sample than PostgreSQL takes. The auto recalculate flag is autovacuum's ANALYZE, running when a tenth of the rows have changed. The memory setting is the ceiling for building a histogram, and a column whose data does not fit in it is sampled instead of read whole.

```console runnable
$ mysql learner -N -B --raw -e "analyze table at_m" && mysql learner -N -B --raw -e "analyze table at_m update histogram on tag with 8 buckets" && mysql learner -N -B -e "select column_name, json_extract(histogram, '\$.\"histogram-type\"') as kind, json_length(json_extract(histogram, '\$.buckets')) as buckets, json_extract(histogram, '\$.\"sampling-rate\"') as rate from information_schema.column_statistics where table_name = 'at_m'"
learner.at_m	analyze	status	OK
learner.at_m	histogram	status	Histogram statistics created for column 'tag'.
tag	"equi-height"	8	1.0
```

ANALYZE TABLE recomputes the index statistics and reports a status line per table. The histogram form takes the column and the number of buckets, and the three fields that come back are the ones to read: the type, the number of buckets it actually built, and the sampling rate, where one means it read every row.

The type depends on the data.

```console runnable
$ mysql learner -N -B --raw -e "analyze table at_m update histogram on tag with 64 buckets" && mysql learner -N -B -e "select column_name, json_extract(histogram, '\$.\"histogram-type\"') as kind, json_length(json_extract(histogram, '\$.buckets')) as buckets from information_schema.column_statistics where table_name = 'at_m'"
learner.at_m	histogram	status	Histogram statistics created for column 'tag'.
tag	"singleton"	50
```

Sixty-four buckets were asked for and fifty were built, one per distinct value, and the type changed from equal height to singleton. That is MySQL's version of a most common values list, and asking for more buckets than the column has distinct values is how you get it.

Histograms are dropped explicitly, and the index sample size is a table option.

```console runnable
$ mysql learner -N -B --raw -e "analyze table at_m drop histogram on tag" && mysql learner -N -B -e "select count(*) as histograms_left from information_schema.column_statistics where table_name = 'at_m'" && mysql learner -N -B --raw -e "alter table at_m stats_sample_pages = 32" && mysql learner -N -B -e "select table_name, create_options from information_schema.tables where table_name = 'at_m'"
learner.at_m	histogram	status	Histogram statistics removed for column 'tag'.
0
at_m	stats_sample_pages=32
```

There is no per-column equivalent of the statistics target for index statistics; the sample pages setting is per table. And unlike PostgreSQL, a histogram once created is never refreshed by the automatic statistics collection, so a column with a histogram on a changing table needs its own schedule.

## SQLite

SQLite has one command and no targets.

```console runnable
$ rm -f /home/learner/lab/at.db && sqlite3 /home/learner/lab/at.db "create table t (id integer primary key, tag text); insert into t select value, 'tag' || substr('0' || ((value % 50) + 1), -2) from generate_series(1, 2550); create index t_tag on t (tag);" && sqlite3 /home/learner/lab/at.db "select count(*) || ' statistics tables before analyze' from sqlite_master where name like 'sqlite_stat%';" && sqlite3 /home/learner/lab/at.db "analyze; select tbl || ' | ' || idx || ' | ' || stat from sqlite_stat1;"
0 statistics tables before analyze
t | t_tag | 2550 51
```

Before ANALYZE there is no statistics table at all, which is the normal state of a SQLite database, and the planner works from built-in guesses. ANALYZE creates the table and fills it with one row per index.

There is one knob, for very large databases.

```console runnable
$ sqlite3 /home/learner/lab/at.db "pragma analysis_limit = 100; analyze; select tbl || ' | ' || idx || ' | ' || stat from sqlite_stat1;" && sqlite3 /home/learner/lab/at.db "pragma optimize; select count(*) || ' row in the statistics table' from sqlite_stat1;"
100
t | t_tag | 2550 51
1 row in the statistics table
```

The analysis limit stops ANALYZE after that many index entries per index and estimates the rest, which turns a full scan of every index into something bounded. The pragma prints the value it was set to. Setting it to zero means no limit, and a few hundred is the usual recommendation.

The second command is the one to remember. PRAGMA optimize looks at which tables have changed enough since their last ANALYZE and analyzes only those, which makes it safe to run on connection close in an application. It is the closest thing SQLite has to autovacuum's ANALYZE.

## What to take from this

ANALYZE collects the statistics the planner uses, and nothing else collects them.

The statistics target controls two things: how many values the most common list can hold, and how many rows ANALYZE reads, at three hundred rows per unit of target.

The default is a hundred, so thirty thousand rows and at most a hundred values.

A column whose interesting values outnumber the list gets one flat estimate for every value outside it, the leftover frequency divided by the number of unlisted values. That flat number is what a too-low target looks like in a plan.

Raising the target to cover every value makes those estimates exact, and buys nothing at all for patterns, function calls or correlated columns.

Targets are set per column, and the sample size is driven by the largest target among the columns being analyzed, so one column at ten thousand makes ANALYZE read the whole table.

ANALYZE takes a column list, which is what you want after changing one column's target.

The ceiling is ten thousand and asking for more is a warning, not an error.

Setting a target changes nothing until the next ANALYZE.

The distinct count can be overridden by hand, which exists because sampling is worst at counting distinct values, and the override survives every later ANALYZE.

A table that has never been analyzed has no rows in the statistics view, a recorded row count of minus one, and a plan built from the file size and a default selectivity of one in two hundred.

MySQL recomputes index statistics with ANALYZE TABLE from a twenty page sample and builds histograms only where you ask, with the bucket count as its target, and SQLite has one ANALYZE, an analysis limit for large databases, and PRAGMA optimize to analyze only what has changed.

```quiz
id: at-q1
question: A column has a statistics target of 10. How many rows does ANALYZE read for it, and how many values can its most common list hold?
options:
  - text: Three thousand rows, and ten values
    correct: true
    why: The sample is three hundred rows per unit of target, and the list is capped at the target.
  - text: Ten rows, and ten values
    why: The target is not a row count. It is multiplied by three hundred.
  - text: Three thousand rows, and three thousand values
    why: The list is capped at the target itself.
  - text: Every row, and ten values
    why: Every row is read only when the sample is larger than the table.
explain: Both of the things a target controls come from the same number, which is why raising it costs time as well as space.
```
```quiz
id: at-q2
question: Every value of a column outside its most common list gets the same estimate. What is that estimate?
options:
  - text: The frequency left over after the listed values, divided by the number of unlisted distinct values
    correct: true
    why: It is an average over everything the planner has no numbers for.
  - text: One row
    why: One row is the estimate for a value that is not in the column at all.
  - text: Zero rows
    why: The planner never estimates zero.
  - text: The average of the listed frequencies
    why: The listed values are exactly the ones excluded from this average.
explain: One flat number repeated for several different values is the signature of a target that is too low for the column.
```
```quiz
id: at-q3
question: What does a null attstattarget on a column mean?
options:
  - text: Use the server default, which is 100 unless it has been changed
    correct: true
    why: The per-column value is an override, and null means there is none.
  - text: Do not collect statistics for that column
    why: That is what a target of zero does.
  - text: The column has never been analyzed
    why: Whether it has been analyzed is a separate question, answered by the statistics view.
  - text: The target is unlimited
    why: The maximum is ten thousand and nothing makes it unlimited.
explain: Setting a target to default, or to minus one, is how you get back to null.
```
```quiz
id: at-q4
question: You raise one column's statistics target to 10000 on a table with thirty columns and run ANALYZE. What happens?
options:
  - text: Every row of the table is read, and the other columns are analyzed from the same large sample
    correct: true
    why: The sample size comes from the largest target among the columns being analyzed, and the sample is shared.
  - text: Only that column is read
    why: ANALYZE reads rows, not columns. A row it samples is sampled for every column.
  - text: Only that column gets a larger sample
    why: There is one sample per ANALYZE, sized by the largest target.
  - text: The other columns are skipped
    why: They are analyzed too, unless you name a column list.
explain: This is why a high target on one column of a very large table is a real cost, and why the column list form of ANALYZE exists.
```
```quiz
id: at-q5
question: You raise a column's statistics target and the plan does not change. What is the first thing to check?
options:
  - text: Whether ANALYZE has run since the change
    correct: true
    why: The target is only read by ANALYZE. Until it runs the column keeps the statistics it had.
  - text: Whether the server was restarted
    why: The target is stored in the catalog and needs no restart.
  - text: Whether the session was reconnected
    why: It is a table property, not a session setting.
  - text: Whether the index was rebuilt
    why: Statistics and indexes are unrelated here.
explain: Set the target, then analyze, then look at the plan, in that order.
```
```quiz
id: at-q6
question: Why does an override for the distinct count exist when ANALYZE measures everything else?
options:
  - text: Because a sample is poor at counting distinct values, and on a large table the measured number can be far too small
    correct: true
    why: Distinct counts do not scale from a sample the way frequencies do, which makes every equality estimate on the column too large.
  - text: Because the distinct count is expensive to collect
    why: It comes out of the same pass as everything else.
  - text: Because the planner ignores the measured value
    why: It uses the measured value unless an override is set.
  - text: Because unique columns have no distinct count
    why: They do, stored as a ratio.
explain: The override is a last resort after raising the target, and it survives every later ANALYZE.
```
```quiz
id: at-q7
question: A plan on a table shows a recorded row count of minus one and no rows in the statistics view. What is going on?
options:
  - text: The table has never been analyzed or vacuumed, so minus one means not known
    correct: true
    why: The planner then derives a row count from the file size and uses default selectivities for every condition.
  - text: The table is empty
    why: An empty analyzed table records zero, not minus one.
  - text: The statistics were corrupted
    why: Minus one is a normal sentinel for not known.
  - text: The table is a view
    why: A view has no storage and no row in that catalog at all.
explain: A freshly restored database is full of tables in this state, which is why a restore is followed by ANALYZE.
```
```quiz
id: at-q8
question: In MySQL, what plays the part of the statistics target for index statistics?
options:
  - text: The sample pages setting, twenty pages per index by default
    correct: true
    why: It is a page count per index rather than a row count per column, and it can be set per table.
  - text: The histogram bucket count
    why: That is the target for a histogram, which is a separate thing you request per column.
  - text: The default statistics target
    why: That setting does not exist in MySQL.
  - text: The histogram memory limit
    why: That caps how much memory building a histogram may use.
explain: MySQL has two separate statistics systems, index cardinalities and histograms, with a different knob for each.
```
```quiz
id: at-q9
question: What does PRAGMA optimize do in SQLite?
options:
  - text: Analyzes the tables that have changed enough since their last ANALYZE, and leaves the rest alone
    correct: true
    why: That makes it cheap enough to run when a connection closes, which is the recommended use.
  - text: Rewrites the query plan cache
    why: There is no such cache to rewrite.
  - text: Rebuilds every index
    why: ANALYZE and PRAGMA optimize collect statistics; neither rebuilds anything.
  - text: Runs a full ANALYZE every time
    why: A full ANALYZE is what it avoids.
explain: It is the closest thing SQLite has to automatic statistics collection, and it does nothing on a database that is already current.
```
```mistakes
- text: Raising default_statistics_target on the server to fix one column.
  fix: Every ANALYZE of every table then reads more rows. Set the target on the column that needs it.
- text: Expecting a target change to take effect on its own.
  fix: The target is only read by ANALYZE. Set it, then analyze, then look at the plan.
- text: Reading a flat estimate repeated across several values as a planner bug.
  fix: It is the leftover frequency divided by the unlisted values, which is what a too-low target produces.
- text: Assuming a high target on one column only slows down that column.
  fix: The sample is shared, so the largest target among the analyzed columns decides how many rows ANALYZE reads.
- text: Setting a target above ten thousand.
  fix: It is silently lowered, with a warning. Ten thousand is the ceiling.
- text: Using the distinct count override as a first resort.
  fix: Raise the target first. The override is a fixed number that no later ANALYZE will correct.
- text: Treating a restored or newly loaded database as ready to query.
  fix: Nothing has been analyzed, so every estimate comes from a default. Run ANALYZE after a restore and after a bulk load.
- text: Running ANALYZE inside a transaction you then roll back.
  fix: The statistics go back with it. ANALYZE has to commit to be useful.
- text: Expecting MySQL to refresh a histogram the way it refreshes index cardinalities.
  fix: Automatic recalculation covers index statistics only. A histogram is refreshed when you run the command again.
- text: Leaving a SQLite database with no statistics at all.
  fix: There is no automatic collection. ANALYZE once after the data is loaded, and PRAGMA optimize on connection close.
```

## Practice

```task
id: at-raise-the-target
title: Raise the target
folder: /home/learner/lab/at-lab/one
goal: |
  Make a low statistics target produce a flat estimate, then raise it and measure the difference.

  Create a table xa_a with 2550 rows and one text column tag, where the tag is the word tag followed by the number k padded to two digits with a leading zero, and the tag for each k from 1 to 50 appears 2 times k. Set parallel_workers to 0 and switch autovacuum off on the table.

  Set the statistics target on tag to 10, analyze the table, and write the number of entries in the most common values array to mcvs-low.txt. Measure a count of the rows whose tag is tag40 with explain (analyze, timing off, summary off, buffers off) and write the estimated row count from the scan node to est-low.txt.

  Then set the target on tag to 10000, analyze again, and write the same two numbers to mcvs-high.txt and est-high.txt.
setup: |
  rm -f mcvs-low.txt est-low.txt mcvs-high.txt est-high.txt
hints:
  - Two nested generate_series calls will build the distribution, the second one running from 1 to twice the first.
  - The array length of most_common_vals is in pg_stats, and a column with no entries at all gives null rather than zero.
checks:
  - name: the list was capped by the target
    run: cd /home/learner/lab/at-lab/one && test -s mcvs-low.txt && cat mcvs-low.txt
    expect: |
      10
  - name: and every unlisted tag got the same estimate
    run: cd /home/learner/lab/at-lab/one && test -s est-low.txt && cat est-low.txt
    expect: |
      41
  - name: the high target listed every value
    run: cd /home/learner/lab/at-lab/one && test -s mcvs-high.txt && cat mcvs-high.txt
    expect: |
      50
  - name: and the estimate became exact
    run: cd /home/learner/lab/at-lab/one && test -s est-high.txt && cat est-high.txt
    expect: |
      80
solution: |
  cd /home/learner/lab/at-lab/one
  rm -f mcvs-low.txt est-low.txt mcvs-high.txt est-high.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_a" -c "create table xa_a (id bigint generated always as identity primary key, tag text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xa_a (tag) select 'tag' || lpad(k::text, 2, '0') from generate_series(1, 50) k, generate_series(1, 2 * k) s"
  psql -q -c "alter table xa_a alter column tag set statistics 10" -c "analyze xa_a"
  psql -tAq -c "select coalesce(array_length(most_common_vals, 1), 0) from pg_stats where tablename = 'xa_a' and attname = 'tag'" > mcvs-low.txt
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xa_a where tag = 'tag40'" > p1.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > est-low.txt
  psql -q -c "alter table xa_a alter column tag set statistics 10000" -c "analyze xa_a"
  psql -tAq -c "select coalesce(array_length(most_common_vals, 1), 0) from pg_stats where tablename = 'xa_a' and attname = 'tag'" > mcvs-high.txt
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xa_a where tag = 'tag40'" > p2.txt
  grep "Seq Scan" p2.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > est-high.txt
```

```task
id: at-how-many-rows-it-reads
title: How many rows it reads
folder: /home/learner/lab/at-lab/two
goal: |
  Measure the sample ANALYZE takes at two targets.

  Create a table xa_b with 100000 rows and two columns: cust holding the row number modulo 50 plus one, and note holding the text note for row followed by the row number. Set parallel_workers to 0 and switch autovacuum off on the table.

  Run analyze verbose on the table at the default target and keep only the line that reports the scan. From it, write the number of rows in the sample to sample-default.txt and the estimated total rows to total.txt.

  Then set the statistics target on cust to 10000, run analyze verbose again, and write the number of rows in the sample to sample-high.txt.

  Finally write the target the catalog now records for cust to target.txt.
setup: |
  rm -f sample-default.txt total.txt sample-high.txt target.txt
hints:
  - The scan line is an INFO message, so it arrives on the error stream rather than the output stream.
  - The sample is three hundred rows per unit of target.
checks:
  - name: the sample at the default target
    run: cd /home/learner/lab/at-lab/two && test -s sample-default.txt && cat sample-default.txt
    expect: |
      30000
  - name: the estimated total was exact anyway
    run: cd /home/learner/lab/at-lab/two && test -s total.txt && cat total.txt
    expect: |
      100000
  - name: the sample at the high target
    run: cd /home/learner/lab/at-lab/two && test -s sample-high.txt && cat sample-high.txt
    expect: |
      100000
  - name: and the target in the catalog
    run: cd /home/learner/lab/at-lab/two && test -s target.txt && cat target.txt
    expect: |
      10000
solution: |
  cd /home/learner/lab/at-lab/two
  rm -f sample-default.txt total.txt sample-high.txt target.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_b" -c "create table xa_b (id bigint generated always as identity primary key, cust int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xa_b (cust, note) select (g % 50) + 1, 'note for row ' || g from generate_series(1, 100000) g"
  psql -c "analyze verbose xa_b" 2>&1 | grep "scanned" > v1.txt
  sed -E 's/.*; ([0-9]+) rows in sample.*/\1/' v1.txt > sample-default.txt
  sed -E 's/.*sample, ([0-9]+) estimated total rows.*/\1/' v1.txt > total.txt
  psql -q -c "alter table xa_b alter column cust set statistics 10000"
  psql -c "analyze verbose xa_b" 2>&1 | grep "scanned" > v2.txt
  sed -E 's/.*; ([0-9]+) rows in sample.*/\1/' v2.txt > sample-high.txt
  psql -tAq -c "select attstattarget from pg_attribute where attrelid = 'xa_b'::regclass and attname = 'cust'" > target.txt
```

```task
id: at-a-table-with-no-statistics
title: A table with no statistics
folder: /home/learner/lab/at-lab/three
goal: |
  Show what a table that has never been analyzed looks like, and then analyze it.

  Create a table xa_c with 2550 rows and exactly two columns: an identity primary key id, and a text column tag holding the word tag followed by the row number modulo 50 plus one, padded to two digits with a leading zero. Set parallel_workers to 0 and switch autovacuum off on the table. Do not analyze it.

  Write the number of rows the statistics view holds for the table to rows-before.txt, and the row count the catalog records for it to reltuples-before.txt.

  Then analyze the table and write the same two numbers to rows-after.txt and reltuples-after.txt.
setup: |
  rm -f rows-before.txt reltuples-before.txt rows-after.txt reltuples-after.txt
hints:
  - The statistics view has one row per column, and the catalog row count is reltuples on pg_class.
  - A recorded row count of minus one means not known, which is not the same as zero.
checks:
  - name: no statistics before
    run: cd /home/learner/lab/at-lab/three && test -s rows-before.txt && cat rows-before.txt
    expect: |
      0
  - name: and a row count of not known
    run: cd /home/learner/lab/at-lab/three && test -s reltuples-before.txt && cat reltuples-before.txt
    expect: |
      -1
  - name: one statistics row per column after
    run: cd /home/learner/lab/at-lab/three && test -s rows-after.txt && cat rows-after.txt
    expect: |
      2
  - name: and the real row count
    run: cd /home/learner/lab/at-lab/three && test -s reltuples-after.txt && cat reltuples-after.txt
    expect: |
      2550
solution: |
  cd /home/learner/lab/at-lab/three
  rm -f rows-before.txt reltuples-before.txt rows-after.txt reltuples-after.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_c" -c "create table xa_c (id bigint generated always as identity primary key, tag text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xa_c (tag) select 'tag' || lpad(((g % 50) + 1)::text, 2, '0') from generate_series(1, 2550) g"
  psql -tAq -c "select count(*) from pg_stats where tablename = 'xa_c'" > rows-before.txt
  psql -tAq -c "select reltuples::bigint from pg_class where relname = 'xa_c'" > reltuples-before.txt
  psql -q -c "analyze xa_c"
  psql -tAq -c "select count(*) from pg_stats where tablename = 'xa_c'" > rows-after.txt
  psql -tAq -c "select reltuples::bigint from pg_class where relname = 'xa_c'" > reltuples-after.txt
```
