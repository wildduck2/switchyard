---
id: extended-statistics
title: "Extended statistics"
summary: "The fix for the worst estimate in the previous two lessons. This lesson creates a statistics object over two correlated columns, reads the functional dependency and the multivariate most common values list it collected, and shows which of the three kinds fixes an equality, which fixes a range, and which fixes a GROUP BY, then does the same for an expression."
minutes: 50
objectives:
  - Create a statistics object over two columns and measure what it fixed
  - Read the dependency degree and the multivariate most common values list
  - Tell the three kinds apart by which estimate each one corrects
  - Collect statistics for an expression with no index on it
  - Find the objects in the catalog, set their target and drop them
  - Explain how MySQL and SQLite answer the same problem
sources:
  - title: "PostgreSQL CREATE STATISTICS"
    url: https://www.postgresql.org/docs/18/sql-createstatistics.html
  - title: "PostgreSQL multivariate statistics examples"
    url: https://www.postgresql.org/docs/18/multivariate-statistics-examples.html
resources:
  - kind: reference
    title: "MySQL multiple-column indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/multiple-column-indexes.html
  - kind: reference
    title: "SQLite query planner statistics"
    url: https://www.sqlite.org/optoverview.html#the_sqlite_stat1_table
---

Two lessons ago the planner was wrong by a factor of five on a condition over two columns, and the reason was that it had a frequency for each column and nothing about the two together. This lesson is the fix: a statistics object, created by hand, over the columns that go together.

The reason it has to be created by hand is combinatorial. A table with thirty columns has four hundred and thirty-five pairs, and collecting joint statistics for all of them would cost more than the queries save. So PostgreSQL collects per-column statistics for everything automatically, and joint statistics only where you say.

There are three kinds of joint statistic and they fix different estimates. Most of this lesson is finding out which is which, because creating the wrong one looks exactly like creating nothing.

## The table

A hundred thousand rows, fifty customers, five regions, and each customer belongs to exactly one region. That is the dependency: knowing the customer tells you the region, and the planner has no idea.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists es_t" -c "create table es_t (id bigint generated always as identity primary key, cust int not null, region text not null, st int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into es_t (cust, region, st, note) select (g % 50) + 1, 'r' || ((((g % 50) + 1) - 1) / 10 + 1), g % 5, 'note for row ' || g from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) es_t" && psql -tAq -c "select count(*) || ' rows in ' || (pg_relation_size('es_t') / 8192) || ' pages, ' || count(distinct cust) || ' customers in ' || count(distinct region) || ' regions' from es_t" -c "select region || ' holds customers ' || min(cust) || ' to ' || max(cust) from es_t group by region order by region limit 2"
100000 rows in 834 pages, 50 customers in 5 regions
r1 holds customers 1 to 10
r2 holds customers 11 to 20
```

## The wrong estimate

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust = 7 and region = 'r1'"
Aggregate  (cost=2335.00..2335.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=400 width=0) (actual rows=2000.00 loops=1)
        Filter: ((cust = 7) AND (region = 'r1'::text))
        Rows Removed by Filter: 98000
```

Four hundred estimated, two thousand measured, and the arithmetic behind the four hundred is the frequency of that customer times the frequency of that region, one fiftieth times one fifth. Every row for customer seven is in region one, so the second condition removes nothing at all, and the real answer is the first condition alone.

## CREATE STATISTICS

The object names the kinds, the columns and the table.

```console runnable
$ psql -q -c "create statistics es_cr (ndistinct, dependencies, mcv) on cust, region from es_t" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust = 7 and region = 'r1'"
Aggregate  (cost=2335.00..2335.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=400 width=0) (actual rows=2000.00 loops=1)
        Filter: ((cust = 7) AND (region = 'r1'::text))
        Rows Removed by Filter: 98000
```

The estimate did not move, and that is not a bug. CREATE STATISTICS creates an empty object; the next ANALYZE fills it. This catches everybody once.

```console runnable
$ psql -q -c "set default_statistics_target = 10000" -c "analyze es_t" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust = 7 and region = 'r1'"
Aggregate  (cost=2339.00..2339.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Filter: ((cust = 7) AND (region = 'r1'::text))
        Rows Removed by Filter: 98000
```

Two thousand estimated against two thousand measured. One command, one ANALYZE, and the factor of five is gone.

## What it recorded

The object is readable, through a view that works like `pg_stats`.

```console runnable
$ psql -tAq -c "select 'kinds ' || kinds::text || ' | ndistinct ' || n_distinct::text || ' | mcv entries ' || coalesce(array_length(most_common_vals, 1), 0) from pg_stats_ext where statistics_name = 'es_cr'" -c "select 'dependencies ' || dependencies::text from pg_stats_ext where statistics_name = 'es_cr'" -c "select 'column ' || attnum || ' is ' || attname from pg_attribute where attrelid = 'es_t'::regclass and attnum in (2, 3) order by attnum"
kinds {d,f,m} | ndistinct {"2, 3": 50} | mcv entries 50
dependencies {"2 => 3": 1.000000}
column 2 is cust
column 3 is region
```

Three things came back, one per kind.

The distinct count says that the pair of columns has fifty distinct combinations, not the two hundred and fifty that multiplying fifty by five would predict. The numbers in its key are column positions in the table, which the last query spells out.

The dependencies say that column two determines column three with a degree of one. A degree is between zero and one and means the fraction of rows where knowing the first column is enough to know the second. One is a complete functional dependency. The reverse direction, region determining customer, is not in the list at all, because its degree was too low to be worth storing.

The most common values list has fifty entries, which is the list of combinations that actually occur.

## One entry of the list

The multivariate list stores two frequencies per entry, and the pair of them is the whole story.

```console runnable
$ psql -tAq -c "select values::text || ' | frequency ' || frequency || ' | base frequency ' || base_frequency from pg_statistic_ext_data d, pg_mcv_list_items(d.stxdmcv) where d.stxoid = (select oid from pg_statistic_ext where stxname = 'es_cr') and values[1] = '7'"
{7,r1} | frequency 0.02 | base frequency 0.004
```

The frequency is how often that combination really occurs, one fiftieth of the rows. The base frequency is what the planner would have calculated by multiplying the two columns' own frequencies, one two hundred and fiftieth. The ratio of the two is five, which is exactly the factor the estimate was wrong by.

That is the most useful thing in this lesson for diagnosing a live system: a multivariate most common values list with a frequency far from its base frequency is a measurement of how dependent two columns are.

## The grouping estimate

The same object fixes something else.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select cust, region, count(*) from es_t group by cust, region"
HashAggregate  (cost=2584.00..2584.50 rows=50 width=15) (actual rows=50.00 loops=1)
  Group Key: cust, region
  Batches: 1  Memory Usage: 32kB
  ->  Seq Scan on es_t  (cost=0.00..1834.00 rows=100000 width=7) (actual rows=100000.00 loops=1)
```

Fifty groups estimated and fifty produced. A GROUP BY over two columns is estimated by multiplying their distinct counts, which would have said two hundred and fifty, and a row estimate on a grouping node decides whether the planner chooses a hash aggregate and how much memory it reserves for it. [[grouping-and-aggregates]]

## Taking it away

```console runnable
$ psql -q -c "drop statistics es_cr" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust = 7 and region = 'r1'" -c "explain (analyze, timing off, summary off, buffers off) select cust, region, count(*) from es_t group by cust, region"
Aggregate  (cost=2335.00..2335.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=400 width=0) (actual rows=2000.00 loops=1)
        Filter: ((cust = 7) AND (region = 'r1'::text))
        Rows Removed by Filter: 98000
HashAggregate  (cost=2584.00..2586.50 rows=250 width=15) (actual rows=50.00 loops=1)
  Group Key: cust, region
  Batches: 1  Memory Usage: 48kB
  ->  Seq Scan on es_t  (cost=0.00..1834.00 rows=100000 width=7) (actual rows=100000.00 loops=1)
```

Both estimates go back to what they were, four hundred rows for the equality and two hundred and fifty groups for the grouping. The object was doing both jobs because it was created with all three kinds. The next three sections create them one at a time.

## Dependencies

```console runnable
$ psql -q -c "create statistics es_d (dependencies) on cust, region from es_t" -c "set default_statistics_target = 10000" -c "analyze es_t" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust = 7 and region = 'r1'" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust > 40 and region = 'r5'" -c "explain (analyze, timing off, summary off, buffers off) select cust, region, count(*) from es_t group by cust, region"
Aggregate  (cost=2339.00..2339.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Filter: ((cust = 7) AND (region = 'r1'::text))
        Rows Removed by Filter: 98000
Aggregate  (cost=2344.00..2344.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=4000 width=0) (actual rows=20000.00 loops=1)
        Filter: ((cust > 40) AND (region = 'r5'::text))
        Rows Removed by Filter: 80000
HashAggregate  (cost=2584.00..2586.50 rows=250 width=15) (actual rows=50.00 loops=1)
  Group Key: cust, region
  Batches: 1  Memory Usage: 48kB
  ->  Seq Scan on es_t  (cost=0.00..1834.00 rows=100000 width=7) (actual rows=100000.00 loops=1)
```

Three plans with a dependencies-only object. The equality is fixed, two thousand estimated against two thousand. The range with an equality is not: four thousand against twenty thousand, which is the same wrong answer as having no object at all. And the grouping is not fixed either, still two hundred and fifty against fifty.

That is the shape of this kind. A functional dependency is a statement about equality conditions, so it corrects equality conditions and nothing else. It is also the cheapest of the three, one number per pair of columns per direction, which is why it is the one to reach for when the columns have far too many combinations to list.

## Most common values

```console runnable
$ psql -q -c "drop statistics es_d" -c "create statistics es_m (mcv) on cust, region from es_t" -c "set default_statistics_target = 10000" -c "analyze es_t" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust = 7 and region = 'r1'" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust > 40 and region = 'r5'"
Aggregate  (cost=2339.00..2339.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Filter: ((cust = 7) AND (region = 'r1'::text))
        Rows Removed by Filter: 98000
Aggregate  (cost=2384.00..2384.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=20000 width=0) (actual rows=20000.00 loops=1)
        Filter: ((cust > 40) AND (region = 'r5'::text))
        Rows Removed by Filter: 80000
```

The same two queries with an mcv-only object. The equality is fixed, and so is the range: twenty thousand estimated against twenty thousand measured.

This kind is the most accurate and the most expensive. It stores the actual combinations with their actual frequencies, so any combination of conditions the planner can evaluate against that list gets an answer measured from the data, including ranges and inequalities. The cost is that the list is capped the same way a per-column list is, and a pair of columns with more combinations than the target can hold falls back to the per-column estimate for everything outside the list.

## Distinct counts

```console runnable
$ psql -q -c "drop statistics es_m" -c "create statistics es_n (ndistinct) on cust, region from es_t" -c "set default_statistics_target = 10000" -c "analyze es_t" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select cust, region, count(*) from es_t group by cust, region" -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where cust = 7 and region = 'r1'"
HashAggregate  (cost=2584.00..2584.50 rows=50 width=15) (actual rows=50.00 loops=1)
  Group Key: cust, region
  Batches: 1  Memory Usage: 32kB
  ->  Seq Scan on es_t  (cost=0.00..1834.00 rows=100000 width=7) (actual rows=100000.00 loops=1)
Aggregate  (cost=2335.00..2335.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=400 width=0) (actual rows=2000.00 loops=1)
        Filter: ((cust = 7) AND (region = 'r1'::text))
        Rows Removed by Filter: 98000
```

An ndistinct-only object fixes the grouping, fifty against fifty, and does nothing for the equality, which is back to four hundred.

This kind exists for grouping, and for the places the planner needs to know how many distinct combinations a set of columns has, which includes the number of groups in a hash aggregate and the divisor in a join estimate. It is the one to create when the plan that goes wrong is a GROUP BY rather than a WHERE clause.

In practice you usually create all three at once, as the first object in this lesson did, and let the planner use whichever applies. The reason to know them apart is diagnosis: when an object made no difference, the first question is whether you created the kind that covers the clause you care about.

## An expression

Statistics objects do one more thing, which has nothing to do with correlation. This is the function call estimate from two lessons ago.

```console runnable
$ psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where lower(note) = 'note for row 42'"
Aggregate  (cost=2335.25..2335.26 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=500 width=0) (actual rows=1.00 loops=1)
        Filter: (lower(note) = 'note for row 42'::text)
        Rows Removed by Filter: 99999
```

Five hundred estimated, one row found, because the statistics describe the column and the condition is about an expression over it.

A statistics object can be created on the expression itself.

```console runnable
$ psql -q -c "create statistics es_e on (lower(note)) from es_t" -c "set default_statistics_target = 10000" -c "analyze es_t" && psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from es_t where lower(note) = 'note for row 42'" -c "select 'distinct ' || n_distinct || ' | mcvs ' || coalesce(array_length(most_common_vals, 1), 0) || ' | buckets ' || coalesce(array_length(histogram_bounds, 1), 0) from pg_stats_ext_exprs where statistics_name = 'es_e'"
Aggregate  (cost=2334.00..2334.01 rows=1 width=8) (actual rows=1.00 loops=1)
  ->  Seq Scan on es_t  (cost=0.00..2334.00 rows=1 width=0) (actual rows=1.00 loops=1)
        Filter: (lower(note) = 'note for row 42'::text)
        Rows Removed by Filter: 99999
distinct -1 | mcvs 0 | buckets 10001
```

One row estimated and one found. The view for expression statistics is separate, and what it holds is an ordinary per-column statistic, a distinct count and a histogram, for a value that is not a column at all.

This is worth knowing because the alternative is an index on the expression, which also fixes the estimate but costs a write on every insert and update. When all you need is the estimate, a statistics object is free to maintain apart from the ANALYZE. [[indexes]]

## The catalog and the target

```console runnable
$ psql -tAq -c "select stxname || ' | kinds ' || stxkind::text || ' | target ' || coalesce(stxstattarget::text, 'null') from pg_statistic_ext where stxrelid = 'es_t'::regclass order by stxname" && psql -c "alter statistics es_n set statistics 500" && psql -tAq -c "select stxname || ' | target ' || coalesce(stxstattarget::text, 'null') from pg_statistic_ext where stxname = 'es_n'"
es_e | kinds {e} | target null
es_n | kinds {d} | target null
ALTER STATISTICS
es_n | target 500
```

The catalog spells the kinds as single letters: d for distinct counts, f for functional dependencies, m for the most common values list, and e for an expression.

The target works like a column's statistics target and caps the size of the multivariate list, with null meaning the server default. There is no separate ANALYZE for a statistics object; it is filled whenever the table is analyzed.

## The limits

```console runnable
$ psql -c "create statistics es_x (ndistinct) on cust, region, st, note, id, cust, region, st, note from es_t"
ERROR:  cannot have more than 8 columns in statistics
```

Eight columns is the maximum. The other limits do not raise an error, so they are worth stating plainly. A statistics object covers one table, so it cannot help a join condition. It is used for conditions the planner can match against the columns it was built on, which means a condition on one of the two columns and something else gains nothing. And it is never created automatically, no matter how dependent two columns turn out to be. [[the-planner-inside]]

```console runnable
$ psql -q -c "drop statistics es_n" -c "drop statistics es_e" && psql -tAq -c "select count(*) || ' extended statistics objects left on es_t' from pg_statistic_ext where stxrelid = 'es_t'::regclass"
0 extended statistics objects left on es_t
```

## MySQL

MySQL has no equivalent command. What it has is the statistics an index already carries.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists es_m; create table es_m (id int primary key auto_increment, cust int not null, region varchar(4) not null, note varchar(40) not null, index es_m_c (cust), index es_m_r (region)) engine = innodb; insert into es_m (cust, region, note) with recursive s (n) as (select 1 union all select n + 1 from s where n < 100000) select (n % 50) + 1, concat('r', (((n % 50) + 1) - 1) div 10 + 1), concat('note for row ', n) from s; analyze table es_m;" | tail -1 && mysql learner -N -B --raw -e "explain select count(*) from es_m where cust = 7 and region = 'r1'" | awk -F'\t' '{print "access type " $5 " | key " $7 " | extra " $12}'
learner.es_m	analyze	status	OK
access type index_merge | key es_m_c,es_m_r | extra Using intersect(es_m_c,es_m_r); Using where; Using index
```

With one index per column the optimizer intersects two index scans, and its estimate for the pair is the product of two independent guesses, exactly as PostgreSQL would do without a statistics object.

```console runnable
$ mysql learner -N -B --raw -e "create index es_m_cr on es_m (cust, region)" && mysql learner -N -B --raw -e "analyze table es_m" | tail -1 && mysql learner -N -B --raw -e "explain select count(*) from es_m where cust = 7 and region = 'r1'" | awk -F'\t' '{print "access type " $5 " | key " $7 " | ref " $9 " | rows " $10 " | extra " $12}'
learner.es_m	analyze	status	OK
access type ref | key es_m_cr | ref const,const | rows 2000 | extra Using index
```

With an index on both columns in order, the access type becomes a single lookup with two constants and the estimate is two thousand rows, which is right. It is right because it came from the index itself: the optimizer descends the two-column prefix and counts, rather than multiplying two column statistics.

So the answer in MySQL to a correlated pair of columns is a composite index, which is a heavier object than a statistics object but one you may well want anyway. There is no way to teach the MySQL optimizer about a dependency without one.

## SQLite

SQLite stores its statistics per index prefix, which means it gets this case right whenever the index exists.

```console runnable
$ rm -f /home/learner/lab/es.db && sqlite3 /home/learner/lab/es.db "create table t (id integer primary key, cust int, region text); insert into t select value, (value % 50) + 1, 'r' || (((value % 50) + 1) - 1) / 10 + 1 from generate_series(1, 100000); create index t_c on t (cust); create index t_cr on t (cust, region); analyze;" && sqlite3 /home/learner/lab/es.db "select tbl || ' | ' || idx || ' | ' || stat from sqlite_stat1 order by idx;" && sqlite3 /home/learner/lab/es.db "explain query plan select count(*) from t where cust = 7 and region = 'r1';"
t | t_c | 100000 2000
t | t_cr | 100000 2000 2000
QUERY PLAN
`--SEARCH t USING COVERING INDEX t_cr (cust=? AND region=?)
```

Read the second row. The three numbers are the rows in the table, the average rows per distinct value of the first column, and the average rows per distinct combination of the first two. Two thousand and two thousand: SQLite has measured that adding the region to the customer does not narrow anything, and it knows that because it counted pairs instead of multiplying.

The same plan the previous lessons showed, using the composite index, is what it chooses, and the estimate behind it is the one from the statistics row.

## What to take from this

A statistics object is how you tell PostgreSQL that two columns go together. Nothing creates one for you.

CREATE STATISTICS makes an empty object. The next ANALYZE fills it.

There are three kinds. Functional dependencies fix equality conditions and cost one number per direction. The multivariate most common values list fixes equality and ranges and costs a list of combinations. Distinct counts fix GROUP BY and anything else that needs the number of combinations.

Creating the wrong kind for the clause you care about looks exactly like creating nothing, so create all three unless you have a reason not to.

In the multivariate list, the frequency and the base frequency side by side are a measurement of how dependent the columns are, and their ratio is the factor the old estimate was wrong by.

A dependency degree of one means the first column completely determines the second.

A statistics object can also be created on an expression, which gives the expression a distinct count and a histogram without the cost of an expression index.

The catalog spells the kinds d, f, m and e, the target caps the list, and eight columns is the maximum.

An object covers one table, so it does nothing for a join condition.

MySQL has no such command: its answer to a correlated pair is a composite index, whose own statistics give the right estimate. SQLite stores one average per index prefix, which gets the same case right as soon as the index exists.

```quiz
id: es-q1
question: A statistics object has just been created with CREATE STATISTICS. Why does the estimate not change?
options:
  - text: The object is empty until the next ANALYZE fills it
    correct: true
  - text: The planner caches plans and needs a reconnection
    why: Nothing about a new connection would help; the object itself holds no data yet.
  - text: The object only applies to prepared statements
    why: It applies to any query that matches its columns, once it has been filled.
  - text: The table has to be vacuumed first
    why: VACUUM reclaims space and sets visibility bits. Statistics come from ANALYZE.
explain: CREATE STATISTICS records what to collect. The collection happens in ANALYZE, by hand or by autovacuum.
```

```quiz
id: es-q2
question: Which kind of statistics object fixes an estimate for a condition like cust above 40 and region equal to r5?
options:
  - text: The most common values kind
    correct: true
  - text: The dependencies kind
    why: A functional dependency is a statement about equality conditions and does nothing for a range.
  - text: The ndistinct kind
    why: Distinct counts answer how many combinations exist, which is a grouping question.
  - text: Any of the three, since all of them record the correlation
    why: They record different things and correct different clauses.
explain: The multivariate list holds the actual combinations with their actual frequencies, so the planner can evaluate a range against it.
```

```quiz
id: es-q3
question: A multivariate list entry shows a frequency of 0.02 and a base frequency of 0.004. What does the pair tell you?
options:
  - text: That combination is five times commoner than independent columns would predict
    correct: true
  - text: The statistics are stale by a factor of five
    why: Both numbers come from the same ANALYZE. The base frequency is a calculation, not an older measurement.
  - text: Two per cent of the rows are in that combination and four tenths of a per cent are null
    why: The base frequency has nothing to do with nulls; it is the product of the two column frequencies.
  - text: The planner will use the base frequency because it is the more conservative one
    why: It uses the measured frequency. The base frequency is stored for comparison.
explain: The base frequency is what multiplying the two per-column frequencies gives. The ratio of the two is the factor the old estimate was wrong by.
```

```quiz
id: es-q4
question: A GROUP BY over two columns estimates 250 groups and produces 50. Which kind fixes it?
options:
  - text: ndistinct
    correct: true
  - text: dependencies
    why: It corrects equality conditions in a WHERE clause, not the number of groups.
  - text: mcv
    why: The list helps conditions that filter rows. The number of distinct combinations is its own statistic.
  - text: None, because grouping estimates come from the per-column histograms
    why: They come from the per-column distinct counts, and a joint distinct count replaces the product.
explain: 250 is 50 times 5, the product of two per-column distinct counts. The ndistinct kind records that the pair has only 50 combinations.
```

```quiz
id: es-q5
question: A dependencies entry reads 2 => 3 with a degree of 1.000000. What are the twos and threes?
options:
  - text: Column positions in the table, with a degree of one meaning the first completely determines the second
    correct: true
  - text: Column positions, with the degree being how many rows were sampled
    why: The degree is a fraction between zero and one, not a row count.
  - text: Values of the two columns
    why: The dependency is about columns, not values. The values are in the multivariate list.
  - text: Statistics kinds, where 2 is dependencies and 3 is mcv
    why: Kinds are letters in the catalog, not numbers.
explain: The numbers are attnums, which pg_attribute maps to names, and the degree is the fraction of rows where the first column determines the second.
```

```quiz
id: es-q6
question: What does a statistics object on an expression give you that an index on the same expression does not?
options:
  - text: Nothing on the write path, because it costs no index maintenance
    correct: true
  - text: A faster lookup for the expression
    why: Only an index gives a lookup. A statistics object gives the planner numbers.
  - text: Uniqueness enforcement on the expression
    why: That is a unique index, and a statistics object constrains nothing.
  - text: Automatic collection with no ANALYZE
    why: Expression statistics are filled by ANALYZE like every other kind.
explain: Both fix the estimate. Only the index also pays a write on every insert and update, so when the estimate is all you need, the statistics object is the cheaper object.
```

```quiz
id: es-q7
question: You create a statistics object and the plan does not change at all. What is the first thing to check?
options:
  - text: Whether the kind you created covers the clause the plan got wrong
    correct: true
  - text: Whether the table has an index on both columns
    why: A statistics object needs no index and does not interact with one.
  - text: Whether the planner has joint statistics enabled
    why: There is no such switch. Joint statistics are used whenever an object supplies them.
  - text: Whether the two columns have the same data type
    why: The kinds work across types.
explain: Creating the wrong kind looks exactly like creating nothing. After that, check that ANALYZE has run.
```

```quiz
id: es-q8
question: Two large tables are joined and the join estimate is wrong by a factor of fifty. Can a statistics object fix it?
options:
  - text: No, because an object covers the columns of one table
    correct: true
  - text: Yes, by creating one on the join columns of both tables
    why: The syntax names one table, so there is no object spanning two.
  - text: Yes, with the dependencies kind, which records cross-table dependencies
    why: Dependencies are between columns of the same table.
  - text: Yes, but only for an inner join
    why: The join type makes no difference; no object covers two tables.
explain: CREATE STATISTICS takes one FROM table. A join estimate is driven by the distinct counts of the join columns, which are per-column statistics.
```

```quiz
id: es-q9
question: MySQL has a pair of correlated columns and a bad estimate. What is the equivalent fix?
options:
  - text: An index on both columns, whose own statistics give the right estimate
    correct: true
  - text: A histogram on each of the two columns
    why: Two per-column histograms are still multiplied together, which is the problem.
  - text: CREATE STATISTICS, which MySQL also supports
    why: It is a PostgreSQL command. MySQL has no equivalent.
  - text: Raising the number of sampled index pages
    why: A bigger sample of per-index statistics does not make the optimizer aware of the pair unless an index covers the pair.
explain: The MySQL optimizer gets a joint estimate by descending a multi-column index prefix, so a composite index is both the access path and the statistic.
```

```mistakes
- claim: CREATE STATISTICS changes estimates straight away.
  reality: It creates an empty object. The estimate moves after the next ANALYZE, by hand or by autovacuum.
- claim: One statistics object covers every kind of mistake the planner makes about those columns.
  reality: Dependencies fix equality, the multivariate list fixes equality and ranges, and distinct counts fix grouping. Create all three unless you have a reason not to.
- claim: PostgreSQL creates joint statistics for correlated columns automatically.
  reality: It never does. Pairs grow with the square of the column count, so joint statistics are opt-in and always will be.
- claim: A statistics object can fix a join estimate between two tables.
  reality: An object names one table in its FROM clause. A join estimate comes from the per-column distinct counts of the join columns.
- claim: The base frequency in the multivariate list is an old measurement.
  reality: It is the product of the two columns' own frequencies, computed from the same ANALYZE. The two side by side measure the dependency.
- claim: A dependency degree below one means the object is not working.
  reality: The degree is the fraction of rows where the first column determines the second, and the planner uses a partial degree as a partial correction.
- claim: Statistics on an expression need an index on that expression.
  reality: They are a separate object, and the reason to prefer one is that it costs nothing on insert and update.
- claim: Raising the statistics target on the two columns fixes a correlated pair.
  reality: It makes the per-column lists longer and more accurate. They are still multiplied together, which is where the error comes from.
- claim: An object on two columns helps a query that filters on one of them and something else.
  reality: It is used for conditions it can match against the columns it was built on. Other combinations fall back to the per-column statistics.
- claim: Dropping a statistics object needs an ANALYZE to take effect.
  reality: DROP STATISTICS removes the data with the object, and the next plan is built without it.
```

## Practice

```task
id: es-fix-the-estimate
title: Fix the estimate
folder: /home/learner/lab/es-lab/one
goal: |
  Create a statistics object over two correlated columns and record what it changed and what it recorded.

  Create a table xe_d with 100000 rows and two columns: cust holding the row number modulo 50 plus one, and region holding the letter r followed by the number of the ten-customer block the customer falls in, so that customers 1 to 10 are in r1, 11 to 20 in r2 and so on. Set parallel_workers to 0, switch autovacuum off on the table, collect statistics with a target of 10000, and prewarm the table.

  Measure a count of the rows where cust is 7 and region is r1 with explain (analyze, timing off, summary off, buffers off) and write the estimated row count from the scan node to est-before.txt.

  Then create a statistics object named xe_d_cr with all three kinds on the two columns, analyze the table with a target of 10000, and write the new estimated row count to est-after.txt.

  Finally write the kinds array the statistics view reports for the object, exactly as it prints it, to kinds.txt, and the dependency degree, the number after the colon in the dependencies field, to degree.txt.
setup: |
  rm -f est-before.txt est-after.txt kinds.txt degree.txt
hints:
  - The kinds go in brackets after the object name, before the word on.
  - The statistics view for these objects is pg_stats_ext, and its kinds column is an array.
checks:
  - name: the estimate before
    run: cd /home/learner/lab/es-lab/one && test -s est-before.txt && cat est-before.txt
    expect: |
      400
  - name: the estimate after
    run: cd /home/learner/lab/es-lab/one && test -s est-after.txt && cat est-after.txt
    expect: |
      2000
  - name: all three kinds were collected
    run: cd /home/learner/lab/es-lab/one && test -s kinds.txt && cat kinds.txt
    expect: |
      {d,f,m}
  - name: and the dependency is complete
    run: cd /home/learner/lab/es-lab/one && test -s degree.txt && cat degree.txt
    expect: |
      1.000000
solution: |
  cd /home/learner/lab/es-lab/one
  rm -f est-before.txt est-after.txt kinds.txt degree.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xe_d" -c "create table xe_d (id bigint generated always as identity primary key, cust int not null, region text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xe_d (cust, region) select (g % 50) + 1, 'r' || ((((g % 50) + 1) - 1) / 10 + 1) from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xe_d" -c "select pg_prewarm('xe_d')"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_d where cust = 7 and region = 'r1'" > p1.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > est-before.txt
  psql -q -c "create statistics xe_d_cr (ndistinct, dependencies, mcv) on cust, region from xe_d" -c "set default_statistics_target = 10000" -c "analyze xe_d"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_d where cust = 7 and region = 'r1'" > p2.txt
  grep "Seq Scan" p2.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > est-after.txt
  psql -tAq -c "select kinds::text from pg_stats_ext where statistics_name = 'xe_d_cr'" > kinds.txt
  psql -tAq -c "select dependencies::text from pg_stats_ext where statistics_name = 'xe_d_cr'" | sed -E 's/.*: ([0-9.]+)\}/\1/' > degree.txt
```

```task
id: es-which-kind
title: Which kind
folder: /home/learner/lab/es-lab/two
goal: |
  Find out which kind of statistics object fixes which estimate.

  Create a table xe_e with 100000 rows and the same two columns as the first task, cust holding the row number modulo 50 plus one and region holding r followed by the ten-customer block. Set parallel_workers to 0, switch autovacuum off on the table, collect statistics with a target of 10000, and prewarm the table.

  Create a statistics object with the dependencies kind only on the two columns and analyze with a target of 10000. Write the estimated row count for a count of the rows where cust is 7 and region is r1 to dep-eq.txt, and the estimated row count for a count of the rows where cust is above 40 and region is r5 to dep-range.txt.

  Drop it, create one with the mcv kind only, analyze again, and write the estimated row count for the second of those two queries to mcv-range.txt.

  Drop that, create one with the ndistinct kind only, analyze again, and write the estimated number of groups from the grouping node of a count per cust and region to nd-group.txt.
setup: |
  rm -f dep-eq.txt dep-range.txt mcv-range.txt nd-group.txt
hints:
  - A functional dependency is a statement about equality, so look at what it does to the range.
  - The grouping node is a HashAggregate and the estimate is on its own line.
checks:
  - name: dependencies fix the equality
    run: cd /home/learner/lab/es-lab/two && test -s dep-eq.txt && cat dep-eq.txt
    expect: |
      2000
  - name: but not the range
    run: cd /home/learner/lab/es-lab/two && test -s dep-range.txt && cat dep-range.txt
    expect: |
      4000
  - name: the list fixes the range
    run: cd /home/learner/lab/es-lab/two && test -s mcv-range.txt && cat mcv-range.txt
    expect: |
      20000
  - name: and the distinct counts fix the grouping
    run: cd /home/learner/lab/es-lab/two && test -s nd-group.txt && cat nd-group.txt
    expect: |
      50
solution: |
  cd /home/learner/lab/es-lab/two
  rm -f dep-eq.txt dep-range.txt mcv-range.txt nd-group.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xe_e" -c "create table xe_e (id bigint generated always as identity primary key, cust int not null, region text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xe_e (cust, region) select (g % 50) + 1, 'r' || ((((g % 50) + 1) - 1) / 10 + 1) from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xe_e" -c "select pg_prewarm('xe_e')"
  psql -q -c "create statistics xe_e_s (dependencies) on cust, region from xe_e" -c "set default_statistics_target = 10000" -c "analyze xe_e"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_e where cust = 7 and region = 'r1'" > p1.txt
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_e where cust > 40 and region = 'r5'" > p2.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > dep-eq.txt
  grep "Seq Scan" p2.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > dep-range.txt
  psql -q -c "drop statistics xe_e_s" -c "create statistics xe_e_s (mcv) on cust, region from xe_e" -c "set default_statistics_target = 10000" -c "analyze xe_e"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_e where cust > 40 and region = 'r5'" > p3.txt
  grep "Seq Scan" p3.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > mcv-range.txt
  psql -q -c "drop statistics xe_e_s" -c "create statistics xe_e_s (ndistinct) on cust, region from xe_e" -c "set default_statistics_target = 10000" -c "analyze xe_e"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select cust, region, count(*) from xe_e group by cust, region" > p4.txt
  grep "HashAggregate" p4.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > nd-group.txt
```

```task
id: es-statistics-on-an-expression
title: Statistics on an expression
folder: /home/learner/lab/es-lab/three
goal: |
  Give an expression its own statistics, with no index on it.

  Create a table xe_f with 100000 rows and one text column note holding the text note for row followed by the row number. Set parallel_workers to 0, switch autovacuum off on the table, collect statistics with a target of 10000, and prewarm the table.

  Measure a count of the rows where the lowercase of note equals note for row 42 with explain (analyze, timing off, summary off, buffers off) and write the estimated row count from the scan node to est-before.txt.

  Then create a statistics object named xe_f_l on the lowercase of note, analyze the table with a target of 10000, and write the new estimated row count to est-after.txt.

  Finally write the kinds array the statistics view reports for the object to kinds.txt, and the distinct count the expression statistics view reports for it to distinct.txt.
setup: |
  rm -f est-before.txt est-after.txt kinds.txt distinct.txt
hints:
  - An expression in a statistics object goes in its own brackets, and such an object needs no kind list.
  - Expression statistics have their own view, pg_stats_ext_exprs, with the same columns as pg_stats.
checks:
  - name: the estimate before
    run: cd /home/learner/lab/es-lab/three && test -s est-before.txt && cat est-before.txt
    expect: |
      500
  - name: the estimate after
    run: cd /home/learner/lab/es-lab/three && test -s est-after.txt && cat est-after.txt
    expect: |
      1
  - name: the kind is the expression kind
    run: cd /home/learner/lab/es-lab/three && test -s kinds.txt && cat kinds.txt
    expect: |
      {e}
  - name: and every value of the expression is distinct
    run: cd /home/learner/lab/es-lab/three && test -s distinct.txt && cat distinct.txt
    expect: |
      -1
solution: |
  cd /home/learner/lab/es-lab/three
  rm -f est-before.txt est-after.txt kinds.txt distinct.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xe_f" -c "create table xe_f (id bigint generated always as identity primary key, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xe_f (note) select 'note for row ' || g from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xe_f" -c "select pg_prewarm('xe_f')"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_f where lower(note) = 'note for row 42'" > p1.txt
  grep "Seq Scan" p1.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > est-before.txt
  psql -q -c "create statistics xe_f_l on (lower(note)) from xe_f" -c "set default_statistics_target = 10000" -c "analyze xe_f"
  psql -tAq -c "explain (analyze, timing off, summary off, buffers off) select count(*) from xe_f where lower(note) = 'note for row 42'" > p2.txt
  grep "Seq Scan" p2.txt | sed -E 's/.*rows=([0-9]+) width.*/\1/' > est-after.txt
  psql -tAq -c "select kinds::text from pg_stats_ext where statistics_name = 'xe_f_l'" > kinds.txt
  psql -tAq -c "select n_distinct::text from pg_stats_ext_exprs where statistics_name = 'xe_f_l'" > distinct.txt
```
