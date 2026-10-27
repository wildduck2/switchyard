---
id: brin-indexes
title: "BRIN indexes"
summary: "A B-tree, a hash index, a GIN index and a GiST index all have one thing in common: they hold an entry per row. BRIN holds an entry per range of pages, which makes it thousands of times smaller than the alternatives and useless for most columns. It works when the order of the values on disk matches the order of the values, and this lesson measures exactly how well, on a column that is in order, a column that is not, and one in between."
minutes: 55
objectives:
  - Build a BRIN index and compare its size with the B-tree on the same column
  - Read the lossy heap blocks count and explain why a BRIN scan always rechecks
  - Change pages per range and measure what it buys
  - Recognise the column shape BRIN cannot help with, and the one the bloom operator class can
  - Summarise the ranges a bulk load left behind
  - Name the four things BRIN will not do
sources:
  - title: "PostgreSQL BRIN indexes"
    url: https://www.postgresql.org/docs/18/brin.html
  - title: "PostgreSQL BRIN built-in operator classes"
    url: https://www.postgresql.org/docs/18/brin-builtin-opclasses.html
resources:
  - kind: reference
    title: "PostgreSQL index maintenance functions"
    url: https://www.postgresql.org/docs/18/functions-admin.html#FUNCTIONS-ADMIN-INDEX
  - kind: reference
    title: "PostgreSQL pageinspect BRIN functions"
    url: https://www.postgresql.org/docs/18/pageinspect.html#PAGEINSPECT-BRIN-FUNCS
---

Every index in this course so far has stored something per row. A B-tree stores the value and a pointer, a hash index stores a hash and a pointer, a GIN index stores one entry per distinct element with a list of rows behind it, a GiST index stores a summary per entry in the internal pages and the values in the leaves. The size of all four grows with the number of rows.

BRIN stores one summary per range of pages. The default range is a hundred and twenty-eight pages, which is a megabyte of table, and the summary for a numeric or date column is the smallest and largest value anywhere in those pages. An index over a table of fourteen thousand pages therefore has a hundred and fifteen entries, whatever the number of rows in them, and fits in a few kilobytes.

What you get for that is a filter rather than a lookup. The server reads the whole index, keeps the ranges whose summary could contain a match, and reads those pages of the table from end to end. The answer is correct because every row in every page it reads is checked again; the question is how many pages it has to read, and that depends entirely on whether rows written near each other in time hold values near each other in value. For a timestamp written as events arrive, they do. For an identifier generated at random, they do not, and the index is worse than useless because it costs a read and saves nothing.

The name is Block Range INdex, and the whole of it is in the name.

## The table

Two million readings: a timestamp written in order, a sensor identifier scattered across the whole table, an owner that changes every ten thousand rows, and a value.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists br_t" -c "create table br_t (id bigint generated always as identity primary key, created timestamptz not null, sensor int not null, owner int not null, reading numeric(6,2) not null)" -c "insert into br_t (created, sensor, owner, reading) select timestamptz '2026-01-01 00:00:00+00' + make_interval(secs => g), (g::bigint * 7919) % 5000, ((g / 10000)::bigint * 390001) % 1000003, 10 + (g % 900) / 10.0 from generate_series(1, 2000000) g" -c "analyze br_t" && psql -tAq -c "select count(*) || ' rows in ' || pg_size_pretty(pg_table_size('br_t')) || ', ' || (pg_table_size('br_t') / 8192) || ' pages' from br_t"
2000000 rows in 115 MB, 14712 pages
```

## Three columns, one of them in order

```console runnable
$ psql -tAq -F'|' -c "select attname, round(correlation::numeric, 1) as correlation from pg_stats where tablename = 'br_t' and attname in ('created', 'sensor', 'owner') order by attname" -c "select count(distinct sensor) || ' distinct sensors and ' || count(distinct owner) || ' distinct owners' from br_t"
created|1.0
owner|0.0
sensor|0.0
5000 distinct sensors and 201 distinct owners
```

Correlation is the statistic the [[indexes]] module ended on, and it is the single number that decides whether BRIN will work. One means the order of the column matches the order of the rows on disk exactly. Zero means there is no relationship. The two scattered columns differ in a way this number does not capture, which the lesson gets to below.

## Forty-three megabytes against twenty-four kilobytes

```console runnable
$ psql -q -c "create index br_b on br_t (created)" -c "create index br_n on br_t using brin (created)" && psql -tAq -F'|' -c "select c.relname, am.amname, pg_size_pretty(pg_relation_size(c.oid)) from pg_class c join pg_am am on am.oid = c.relam where c.relname in ('br_b', 'br_n') order by c.relname"
br_b|btree|43 MB
br_n|brin|24 kB
```

Both indexes describe the same two million timestamps. One of them is a third the size of the table and the other would fit in an email.

## What the B-tree does with it

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from br_t where created >= timestamptz '2026-01-15 00:00:00+00' and created < timestamptz '2026-01-15 01:00:00+00'" | sed 's/^ *//; s/^-> *//'
Aggregate
Index Only Scan using br_b on br_t
Index Cond: ((created >= '2026-01-15 00:00:00+00'::timestamp with time zone) AND (created < '2026-01-15 01:00:00+00'::timestamp with time zone))
```

An index-only scan: the B-tree holds the timestamps, so counting rows in an hour never touches the table.

## What the BRIN index does with it

```console runnable
$ psql -q -c "drop index br_b" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from br_t where created >= timestamptz '2026-01-15 00:00:00+00' and created < timestamptz '2026-01-15 01:00:00+00'" | sed 's/^ *//; s/^-> *//'
Aggregate (actual rows=1.00 loops=1)
Bitmap Heap Scan on br_t (actual rows=3600.00 loops=1)
Recheck Cond: ((created >= '2026-01-15 00:00:00+00'::timestamp with time zone) AND (created < '2026-01-15 01:00:00+00'::timestamp with time zone))
Rows Removed by Index Recheck: 13808
Heap Blocks: lossy=128
Bitmap Index Scan on br_n (actual rows=1280.00 loops=1)
Index Cond: ((created >= '2026-01-15 00:00:00+00'::timestamp with time zone) AND (created < '2026-01-15 01:00:00+00'::timestamp with time zone))
Index Searches: 1
```

Read this plan carefully, because every BRIN plan looks like it.

The bitmap index scan reports one thousand two hundred and eighty rows, which is a hundred and twenty-eight pages multiplied by the ten rows per page the planner assumes when a bitmap is lossy. BRIN never returns row pointers; it returns page numbers. The heap blocks line says every one of those one hundred and twenty-eight pages was lossy, which is always true of a BRIN scan and never a sign of memory pressure.

Then the recheck. The server read one megabyte of table, found seventeen thousand four hundred and eight rows in it, and threw away thirteen thousand eight hundred and eight of them because their timestamp was outside the hour. Three thousand six hundred survived. That is the trade in one plan: a twenty-four kilobyte index and one megabyte of reading, against a forty-three megabyte index and no reading at all.

## The one setting that matters

```console runnable
$ for pr in 8 128 1024; do psql -q -c "drop index if exists br_n" -c "create index br_n on br_t using brin (created) with (pages_per_range = $pr)"; printf '%s pages per range, %s, ' "$pr" "$(psql -tAq -c "select pg_size_pretty(pg_relation_size('br_n'))")"; psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from br_t where created >= timestamptz '2026-01-15 00:00:00+00' and created < timestamptz '2026-01-15 01:00:00+00'" | grep "Heap Blocks" | sed 's/^ *//'; done; psql -q -c "drop index br_n" -c "create index br_n on br_t using brin (created)"
8 pages per range, 80 kB, Heap Blocks: lossy=40
128 pages per range, 24 kB, Heap Blocks: lossy=128
1024 pages per range, 24 kB, Heap Blocks: lossy=1024
```

Eight pages per range makes the index three times larger and the scan three times smaller. A thousand and twenty-four makes the index no smaller than the default, because the default is already at the floor of what an index file costs, and makes the scan eight times larger.

That is the whole tuning story. Fewer pages per range is a finer filter and a bigger index; more is coarser and buys nothing below a few dozen entries. The default is a sensible place to stay unless the measurement says otherwise, and the measurement is the heap blocks line.

## The column it cannot help

```console runnable
$ psql -q -c "create index br_s on br_t using brin (sensor)" && psql -tAq -c "select 'brin on sensor is ' || pg_size_pretty(pg_relation_size('br_s'))" -c "select 'first heap block ' || blknum || ' summarised as ' || value from brin_page_items(get_raw_page('br_s', 2), 'br_s') where attnum = 1 order by blknum limit 3"
brin on sensor is 24 kB
first heap block 0 summarised as {0 .. 4999}
first heap block 128 summarised as {0 .. 4999}
first heap block 256 summarised as {0 .. 4999}
```

Every range of the table holds every sensor value, so every summary is the same, so the filter removes nothing.

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from br_t where sensor = 4242" | sed 's/^ *//; s/^-> *//'; psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_seqscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from br_t where sensor = 4242" | sed 's/^ *//; s/^-> *//' | grep -E "Bitmap|Heap Blocks|Rows Removed"
Finalize Aggregate
Gather
Workers Planned: 2
Partial Aggregate
Parallel Seq Scan on br_t
Filter: (sensor = 4242)
Bitmap Heap Scan on br_t (actual rows=400.00 loops=1)
Rows Removed by Index Recheck: 1999600
Heap Blocks: lossy=14706
Bitmap Index Scan on br_s (actual rows=147060.00 loops=1)
```

The planner declines the index and reads the table, which is the right call. Forced to use it, the scan reads fourteen thousand seven hundred and six of the table's fourteen thousand seven hundred and twelve pages, rechecks two million rows and keeps four hundred.

A BRIN index on a column like this is not a slow index. It is a wasted index: it costs space, it costs write time, and it can only ever ask the server to read the whole table with extra steps.

## Between the two

The sensor column is scattered row by row. The owner column changes every ten thousand rows, so each range holds only two or three distinct owners, yet those owners are nowhere near each other as numbers.

```console runnable
$ psql -q -c "drop index br_s" -c "create index br_o on br_t using brin (owner)" && psql -tAq -c "select 'minmax on owner is ' || pg_size_pretty(pg_relation_size('br_o'))" -c "select 'first heap block ' || blknum || ' summarised as ' || value from brin_page_items(get_raw_page('br_o', 2), 'br_o') where attnum = 1 order by blknum limit 3"; psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_seqscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from br_t where owner = 229991" | sed 's/^ *//; s/^-> *//' | grep -E "Bitmap|Heap Blocks|Rows Removed"
minmax on owner is 24 kB
first heap block 0 summarised as {0 .. 390001}
first heap block 128 summarised as {170000 .. 780002}
first heap block 256 summarised as {170000 .. 950002}
Bitmap Heap Scan on br_t (actual rows=10000.00 loops=1)
Rows Removed by Index Recheck: 1224048
Heap Blocks: lossy=9074
Bitmap Index Scan on br_o (actual rows=90740.00 loops=1)
```

The summaries say what went wrong. The first range holds two owners and its summary spans nearly four hundred thousand values; the next spans six hundred thousand. Any owner you ask for falls inside most of those spans, so the filter keeps nine thousand and seventy-four pages out of fourteen thousand seven hundred and twelve to find ten thousand rows.

A minmax summary is two numbers, and two numbers cannot say this range holds exactly these two owners. They can only say the range holds something between them.

## The bloom operator class

```console runnable
$ psql -q -c "drop index br_o" -c "create index br_ob on br_t using brin (owner int4_bloom_ops)" && psql -tAq -c "select 'bloom on owner is ' || pg_size_pretty(pg_relation_size('br_ob'))" -c "set max_parallel_workers_per_gather = 0" -c "set enable_seqscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from br_t where owner = 229991" | sed 's/^ *//; s/^-> *//'
bloom on owner is 40 kB
Aggregate (actual rows=1.00 loops=1)
Bitmap Heap Scan on br_t (actual rows=10000.00 loops=1)
Recheck Cond: (owner = 229991)
Rows Removed by Index Recheck: 24816
Heap Blocks: lossy=256
Bitmap Index Scan on br_ob (actual rows=2560.00 loops=1)
Index Cond: (owner = 229991)
Index Searches: 1
```

Same column, same query, same range size, a different summary. A bloom summary is a bit array with each value in the range hashed into it, which answers one question only: is this value definitely absent, or possibly present. That is the question equality asks, and it does not care whether the values are near each other.

Two hundred and fifty-six pages instead of nine thousand and seventy-four, for an index of forty kilobytes instead of twenty-four. The one caution is the one the plans do not show: both of these were measured with sequential scans turned off, because the planner priced the bloom scan above reading the table and would not have chosen it. BRIN cost estimation leans on the correlation statistic, and for a column with no correlation it does not know that the bloom filter is the thing that makes the index work.

## What it will not do

```console runnable
$ psql -tAq -F'|' -c "select p.name, pg_indexam_has_property(a.oid, p.name) from pg_am a cross join (values ('can_order'), ('can_unique'), ('can_multi_col'), ('can_include')) as p(name) where a.amname = 'brin' order by p.name"
can_include|f
can_multi_col|t
can_order|f
can_unique|f
```

```console runnable
$ psql -q -c "create unique index br_u on br_t using brin (created)" 2>&1 | head -1; psql -q -c "create index br_i on br_t using brin (created) include (sensor)" 2>&1 | head -1; psql -q -c "create index br_d on br_t using brin (created desc)" 2>&1 | head -1
ERROR:  access method "brin" does not support unique indexes
ERROR:  access method "brin" does not support included columns
ERROR:  access method "brin" does not support ASC/DESC options
```

Four capabilities, four refusals. No uniqueness, because a summary cannot tell two equal values apart. No included columns, because an entry describes a range of pages rather than a row and there is nowhere to hang a payload. No declared direction, because nothing is ordered. Several key columns are allowed, and each gets its own summary in the same entry.

## The ranges that are not summarised yet

A BRIN index is maintained on insert only for ranges that already have a summary. Rows written past the end of the last summarised range are not indexed at all until something summarises them, and until then every scan has to treat those pages as candidates.

```console runnable
$ psql -q -c "insert into br_t (created, sensor, owner, reading) select timestamptz '2026-01-24 03:33:20+00' + make_interval(secs => g), (g::bigint * 7919) % 5000, 999999, 10 + (g % 900) / 10.0 from generate_series(1, 300000) g" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from br_t where created >= timestamptz '2026-01-25 00:00:00+00' and created < timestamptz '2026-01-25 01:00:00+00'" | sed 's/^ *//; s/^-> *//'
Aggregate (actual rows=1.00 loops=1)
Bitmap Heap Scan on br_t (actual rows=3600.00 loops=1)
Recheck Cond: ((created >= '2026-01-25 00:00:00+00'::timestamp with time zone) AND (created < '2026-01-25 01:00:00+00'::timestamp with time zone))
Rows Removed by Index Recheck: 294480
Heap Blocks: lossy=2192
Bitmap Index Scan on br_n (actual rows=21920.00 loops=1)
Index Cond: ((created >= '2026-01-25 00:00:00+00'::timestamp with time zone) AND (created < '2026-01-25 01:00:00+00'::timestamp with time zone))
Index Searches: 1
```

Three hundred thousand new rows, and the scan that read a hundred and twenty-eight pages now reads two thousand one hundred and ninety-two: the hundred and twenty-eight that match plus every page written since the index was built.

```console runnable
$ psql -tAq -c "select brin_summarize_new_values('br_n') || ' ranges summarised'" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from br_t where created >= timestamptz '2026-01-25 00:00:00+00' and created < timestamptz '2026-01-25 01:00:00+00'" | sed 's/^ *//; s/^-> *//' | grep -E "Bitmap|Heap Blocks|Rows Removed"
18 ranges summarised
Bitmap Heap Scan on br_t (actual rows=3600.00 loops=1)
Rows Removed by Index Recheck: 13808
Heap Blocks: lossy=128
Bitmap Index Scan on br_n (actual rows=1280.00 loops=1)
```

Eighteen ranges summarised, and the scan is back to a hundred and twenty-eight pages. Autovacuum does this during a vacuum, and the function is for the case where a bulk load has just finished and the next query would rather not pay for it.

## Inside it

```console runnable
$ psql -tAq -F'|' -c "select pagesperrange, lastrevmappage from brin_metapage_info(get_raw_page('br_n', 0))" -c "select count(*) || ' summary tuples in the first regular page' from brin_page_items(get_raw_page('br_n', 2), 'br_n')" && psql -q -c "alter index br_n set (autosummarize = on)" && psql -tAq -c "select 'options: ' || array_to_string(reloptions, ', ') from pg_class where relname = 'br_n'"
128|1
133 summary tuples in the first regular page
options: autosummarize=on
```

A hundred and thirty-three summary tuples in one page, which is the whole index for this table. The autosummarize option asks autovacuum to summarise a range as soon as it fills, rather than waiting for a vacuum of the table, and is worth setting on a table that is appended to continuously.

## What is on the table now

```console runnable
$ psql -tAq -F'|' -c "select c.relname, am.amname, pg_size_pretty(pg_relation_size(c.oid)) from pg_class c join pg_am am on am.oid = c.relam where c.relname in ('br_n', 'br_ob', 'br_t_pkey') order by pg_relation_size(c.oid)" -c "select pg_size_pretty(pg_table_size('br_t')) || ' of table, ' || pg_size_pretty(pg_indexes_size('br_t')) || ' of indexes'"
br_n|brin|24 kB
br_ob|brin|40 kB
br_t_pkey|btree|49 MB
132 MB of table, 49 MB of indexes
```

The primary key is two thousand times the size of the BRIN index on a column of the same table, and that is the comparison to carry away.

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists br_m; create table br_m (id bigint auto_increment primary key, created datetime not null, sensor int not null); set session cte_max_recursion_depth = 2000000; insert into br_m (created, sensor) with recursive g(n) as (select 1 union all select n + 1 from g where n < 500000) select timestamp '2026-01-01 00:00:00' + interval n second, (n * 7919) % 5000 from g; create index br_m_c on br_m (created); select concat(count(*), ' rows') from br_m"; mysql learner -N -B -e "select concat(index_name, ' is a ', index_type) from information_schema.statistics where table_schema = database() and table_name = 'br_m' group by index_name, index_type order by index_name"
500000 rows
br_m_c is a BTREE
PRIMARY is a BTREE
```

```console runnable
$ mysql learner -N -B -e "create index br_m_b on br_m using brin (created)" 2>&1 | sed 's/;.*//' | head -1; mysql learner -N -B -e "analyze table br_m" > /dev/null; mysql learner -N -B -e "select concat(round(data_length / 1024 / 1024, 1), ' MB of table and ', round(index_length / 1024 / 1024, 1), ' MB of indexes') from information_schema.tables where table_schema = database() and table_name = 'br_m'"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax
18.5 MB of table and 10.5 MB of indexes
```

There is no BRIN in MySQL, no keyword for it and nothing equivalent. The index on the timestamp is a B-tree and is ten and a half megabytes against eighteen and a half megabytes of table: the same ratio PostgreSQL's B-tree showed, and the reason BRIN exists.

What MySQL offers for the same problem is partitioning by range, which divides the table into separate files the optimiser can skip whole. It is a heavier thing to set up, it changes how the table is stored, and it is the only tool in the box for this shape of query.

## SQLite

```console runnable
$ cd /home/learner/lab/gb-probe && rm -f br.db && sqlite3 br.db "create table t (id integer primary key, created text not null, sensor int not null); insert into t (created, sensor) with recursive g(n) as (select 1 union all select n + 1 from g where n < 500000) select datetime('2026-01-01 00:00:00', '+' || n || ' seconds'), (n * 7919) % 5000 from g; create index t_c on t (created);" && sqlite3 br.db "select count(*) || ' rows' from t;" "explain query plan select count(*) from t where created >= '2026-01-15 00:00:00' and created < '2026-01-15 01:00:00';" && sqlite3 br.db "create index t_b on t using brin (created);" 2>&1 | head -1; sqlite3 br.db "select count(*) || ' index types called brin in the module list' from pragma_module_list where name = 'brin';"
500000 rows
QUERY PLAN
`--SEARCH t USING COVERING INDEX t_c (created>? AND created<?)
Error: in prepare, near "using": syntax error
0 index types called brin in the module list
```

One index type, no clause to ask for another, and no module by that name. For a local file the argument for BRIN is weaker in any case: the thing BRIN saves is the memory the index occupies on a server holding many tables, and a library reading a file on the same machine has a different set of costs.

## What to take from this

A BRIN index stores one summary per range of pages rather than one entry per row, which makes it thousands of times smaller than a B-tree on the same column and makes its size depend on the number of pages rather than the number of rows.

It is a filter, not a lookup. The scan keeps the ranges whose summary could match, reads those pages of the table whole, and rechecks every row. The heap blocks line is always lossy and the rows removed by the index recheck line is always large; neither is a problem.

It works exactly as well as the column's correlation. One means a scan that reads only the matching pages; zero means a scan that reads the table.

Pages per range is the one option. Fewer is a finer filter and a larger index; more stops helping once the index is already a few pages.

A column with few distinct values per range but no correlation is served by the bloom operator class, which answers equality from a bit array and does not care about order. The planner will usually not choose it on its own.

No uniqueness, no included columns, no declared direction; several key columns are fine.

Rows written past the last summarised range are not indexed until a vacuum or the summarise function gets to them, and until then every scan reads them.

MySQL has nothing of the kind and offers range partitioning for the same problem; SQLite has one index type and no syntax for another.

```quiz
id: gb-q1
question: What does one entry in a BRIN index describe?
options:
  - text: "A range of pages of the table, summarised as the smallest and largest value in them for the default operator class"
    correct: true
    explain: "A hundred and twenty-eight pages by default, which is why the index size follows the page count rather than the row count."
  - text: "One row"
    explain: "That is every other access method in this course."
  - text: "One distinct value, with the rows holding it behind it"
    explain: "That is GIN."
  - text: "A bounding box around a set of values"
    explain: "That is GiST, and a bounding box is per entry rather than per range of pages."
```

```quiz
id: gb-q2
question: A BRIN plan reports a lossy heap blocks count and a large rows removed by the index recheck. What does that tell you?
options:
  - text: "Nothing is wrong: a BRIN bitmap is always lossy because the index returns page numbers, so every row on every page it keeps has to be checked"
    correct: true
    explain: "The number to read is how many pages were kept, which is the measure of how well the filter worked."
  - text: "The bitmap ran out of work memory"
    explain: "That is what a lossy bitmap means for a B-tree. For BRIN it is the only possible result."
  - text: "The index is corrupt"
    explain: "The recheck is how BRIN produces a correct answer from an approximate filter."
  - text: "The statistics are out of date"
    explain: "Statistics affect the plan choice, not whether the bitmap is lossy."
```

```quiz
id: gb-q3
question: Which single statistic decides whether a BRIN index on a column will be useful?
options:
  - text: "The correlation between the order of the column's values and the physical order of the rows"
    correct: true
    explain: "One means every range has a narrow summary. Zero means every range has the same summary and the filter removes nothing."
  - text: "The number of distinct values"
    explain: "It matters for the bloom operator class, but a column can have few distinct values and still be useless to minmax if they are scattered."
  - text: "The width of the column"
    explain: "BRIN stores two values per range whatever the width."
  - text: "The number of rows"
    explain: "The index size follows the page count, and usefulness follows the correlation."
```

```quiz
id: gb-q4
question: What does lowering pages per range from a hundred and twenty-eight to eight do?
options:
  - text: "Makes the index several times larger and the pages the scan reads several times fewer"
    correct: true
    explain: "A finer filter costs more entries. In the lesson the index goes from 24 kB to 80 kB and the scan from 128 pages to 40."
  - text: "Makes both the index and the scan smaller"
    explain: "There is no setting that improves both; the option trades one against the other."
  - text: "Makes no difference until the table grows"
    explain: "The measurement changes immediately."
  - text: "Changes the correlation of the column"
    explain: "Correlation is a property of the data, not of the index."
```

```quiz
id: gb-q5
question: Why is the bloom operator class useful on a column whose correlation is zero?
options:
  - text: "A bloom summary hashes every value in the range into a bit array, so it can say a value is definitely absent from a range without the values being near each other"
    correct: true
    explain: "It answers equality only, which is exactly what minmax cannot answer for scattered values."
  - text: "It stores the distinct values of the range"
    explain: "It stores a bit array, which is why it can give a false positive and never a false negative."
  - text: "It reorders the table"
    explain: "No index reorders the table."
  - text: "It serves ranges as well as equality"
    explain: "A hash says nothing about order, so a range condition falls back to a scan."
```

```quiz
id: gb-q6
question: Which of these does create index refuse for a BRIN index?
options:
  - text: "A unique index, an included column and a declared ascending or descending direction"
    correct: true
    explain: "Three refusals, each naming the access method. Several key columns are allowed."
  - text: "Several key columns"
    explain: "Allowed, and each column gets its own summary inside the same entry."
  - text: "A predicate"
    explain: "A partial BRIN index is accepted; the predicate is evaluated before the summary is updated."
  - text: "An expression"
    explain: "Accepted, for the same reason as a predicate."
```

```quiz
id: gb-q7
question: Three hundred thousand rows are appended to a table with a BRIN index. What happens to the next query?
options:
  - text: "It reads the matching pages plus every page written since the last summarised range, because unsummarised ranges have to be treated as candidates"
    correct: true
    explain: "In the lesson the scan goes from 128 pages to 2192 and back to 128 once the new ranges are summarised."
  - text: "It misses the new rows"
    explain: "The answer is always correct; the scan reads them rather than skipping them."
  - text: "Nothing: BRIN entries are maintained on insert like a B-tree"
    explain: "Only for ranges that already have a summary. Rows past the end of the last one are not indexed until something summarises them."
  - text: "The index is marked invalid"
    explain: "The index stays valid throughout."
```

```quiz
id: gb-q8
question: What brings an unsummarised range into a BRIN index?
options:
  - text: "A vacuum of the table, the summarise function, or autovacuum when the autosummarize option is set on the index"
    correct: true
    explain: "The function is for the case where a bulk load has just finished and you would rather pay now than on the next query."
  - text: "An analyze"
    explain: "Analyze updates statistics and never touches an index."
  - text: "A reindex only"
    explain: "A reindex would do it by rebuilding everything, but it is not the way to pick up new ranges."
  - text: "The next insert into that range"
    explain: "Inserts maintain summaries that exist; they do not create them."
```

```quiz
id: gb-q9
question: What does MySQL do with a create index statement naming brin?
options:
  - text: "Refuses it as a syntax error, because the access method does not exist and the using clause accepts only btree and hash"
    correct: true
    explain: "There is no equivalent feature; the nearest tool for the same problem is range partitioning, which divides the table into files the optimiser can skip."
  - text: "Creates a B-tree and reports it as such, the way it does for hash"
    explain: "The hash keyword is parsed and ignored; brin is not a keyword the grammar knows at all."
  - text: "Creates a spatial index"
    explain: "A different clause entirely."
  - text: "Creates it, with the same behaviour as PostgreSQL"
    explain: "MySQL has no block range index."
```

```mistakes
- mistake: "Adding a BRIN index to a column because the table is large"
  fix: "Size is not the criterion; correlation is. Read the correlation column of the statistics view first, and expect nothing from a column near zero."
- mistake: "Reading the lossy heap blocks line as a sign of memory pressure"
  fix: "A BRIN bitmap is always lossy because the index stores page numbers. The number is the measure of how well the filter worked, not a warning."
- mistake: "Being alarmed by a large rows removed by the index recheck"
  fix: "Every row on every page the filter kept is rechecked. A large number with a small page count means the filter worked and the pages were full."
- mistake: "Raising pages per range to make the index smaller"
  fix: "Below a few dozen entries the index is already at the floor of what a file costs, so raising it further only makes the scan read more. Lower it to make the filter finer, and measure the heap blocks line."
- mistake: "Expecting a BRIN index to help an equality on a scattered column"
  fix: "A minmax summary of a range that holds every value says nothing. If the values cluster but are not ordered, use the bloom operator class; if they do not cluster at all, use a B-tree."
- mistake: "Assuming the planner will choose a bloom BRIN index"
  fix: "BRIN costing leans on correlation, which is near zero for the columns bloom is for. Measure with sequential scans turned off before concluding the index does not work."
- mistake: "Bulk loading into a table with a BRIN index and measuring immediately"
  fix: "The new ranges are not summarised, so every scan reads all of them. Call the summarise function after the load, or set the autosummarize option on the index."
- mistake: "Trying to enforce a constraint with a BRIN index"
  fix: "It cannot be unique and cannot be referenced by a foreign key. It is a filter for scans and nothing else."
- mistake: "Adding an included column to a BRIN index to make a query covered"
  fix: "The clause is refused. An entry describes a range of pages, not a row, so there is nowhere to put a payload and no index-only scan to make."
- mistake: "Comparing BRIN and B-tree sizes and concluding BRIN is better"
  fix: "They answer different questions. The B-tree in this lesson gives an index-only scan that never touches the table; the BRIN index is two thousand times smaller and reads a megabyte. Which is right depends on how often the query runs and how much memory there is."
```

## Practice

```task
id: gb-two-indexes-on-one-column
title: "Two indexes on one column, and what each one costs"
goal: |
  Build a B-tree and a BRIN index on the same ordered timestamp column, compare their sizes, then drop the B-tree and measure what the BRIN scan does.

  Work in `/home/learner/lab/gb-lab/one`. Write the word `smaller` to `smaller.txt` if the BRIN index is less than one per cent of the size of the B-tree, the first scan node of the plan for the hour from `2026-01-03 00:00:00+00` with only the BRIN index present to `plan.txt`, with the measurement in brackets removed, the number of lines in the measured plan containing `lossy=` and then the number containing `exact=` to `lossy.txt` one per line, and the word `more` to `recheck.txt` if that plan removed more rows by the index recheck than it returned.

  Take the measurements with `set max_parallel_workers_per_gather = 0` and `set enable_seqscan = off` so the numbers describe one scan of the index rather than the planner's choice. Strip leading spaces and any arrow prefix from the plan line.
folder: /home/learner/lab/gb-lab/one
setup: |
  mkdir -p /home/learner/lab/gb-lab/one
  cd /home/learner/lab/gb-lab/one
  rm -f smaller.txt plan.txt lossy.txt recheck.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xb_a" -c "create table xb_a (id bigint generated always as identity primary key, created timestamptz not null, reading numeric(6,2) not null)" -c "insert into xb_a (created, reading) select timestamptz '2026-01-01 00:00:00+00' + make_interval(secs => g), 10 + (g % 900) / 10.0 from generate_series(1, 300000) g" -c "analyze xb_a"
hints:
  - "`create index xb_a_b on xb_a (created)` and `create index xb_a_n on xb_a using brin (created)` build the two."
  - "`pg_relation_size` returns bytes, so the comparison is one expression in SQL: `select case when pg_relation_size('xb_a_n') * 100 < pg_relation_size('xb_a_b') then 'smaller' end`."
  - "The measured plan is `explain (analyze, costs off, timing off, summary off, buffers off) ...`, and repeated psql options share one session so the settings apply."
  - '`grep -c lossy=` counts the matching lines and exits non-zero when there are none, so finish the command with `|| true` to keep the count.'
  - "The returned rows are on the bitmap heap scan line as `actual rows=`, and the discarded ones on the `Rows Removed by Index Recheck` line."
checks:
  - name: "Twenty-four kilobytes against six megabytes"
    run: cd /home/learner/lab/gb-lab/one && test -s smaller.txt && cat smaller.txt
    expect: |
      smaller
  - name: "The scan the BRIN index gives"
    run: cd /home/learner/lab/gb-lab/one && test -s plan.txt && cat plan.txt
    expect: |
      Bitmap Heap Scan on xb_a
  - name: "Every block lossy, none exact"
    run: cd /home/learner/lab/gb-lab/one && test -s lossy.txt && cat lossy.txt
    expect: |
      1
      0
  - name: "More rows thrown away than kept"
    run: cd /home/learner/lab/gb-lab/one && test -s recheck.txt && cat recheck.txt
    expect: |
      more
solution: |
  cd /home/learner/lab/gb-lab/one
  psql -q -c "create index xb_a_b on xb_a (created)" -c "create index xb_a_n on xb_a using brin (created)"
  psql -tAq -c "select case when pg_relation_size('xb_a_n') * 100 < pg_relation_size('xb_a_b') then 'smaller' end" > smaller.txt
  psql -q -c "drop index xb_a_b"
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_seqscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from xb_a where created >= timestamptz '2026-01-03 00:00:00+00' and created < timestamptz '2026-01-03 01:00:00+00'" > full.txt
  sed -n '2p' full.txt | sed 's/^ *//; s/^-> *//; s/ (actual.*//' > plan.txt
  grep -c "lossy=" full.txt > lossy.txt || true
  grep -c "exact=" full.txt >> lossy.txt || true
  KEPT=$(grep "Bitmap Heap Scan" full.txt | sed 's/.*actual rows=//; s/\..*//')
  GONE=$(grep "Rows Removed by Index Recheck" full.txt | sed 's/.*: //')
  if [ "$GONE" -gt "$KEPT" ]; then echo more > recheck.txt; fi
```

```task
id: gb-the-column-it-cannot-help
title: "The column it cannot help, and the four properties"
goal: |
  A BRIN index on a column whose values are scattered row by row is not a slow index, it is a useless one. Show why, and record what the access method refuses.

  Work in `/home/learner/lab/gb-lab/two`. Write the summary the index holds for the first range of the table to `summary.txt`, the first scan node of the plan for `tag = 42` with the index in place and nothing forced to `declined.txt`, the four capability rows of the access method to `props.txt` in name order one per line as `name|value`, and the first line of the error from each of the three refused statements to `refusals.txt` in the order unique, included column, descending.

  Take the plan with `set max_parallel_workers_per_gather = 0` so there is one scan rather than several, and strip leading spaces and any arrow prefix from it.
folder: /home/learner/lab/gb-lab/two
setup: |
  mkdir -p /home/learner/lab/gb-lab/two
  cd /home/learner/lab/gb-lab/two
  rm -f summary.txt declined.txt props.txt refusals.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xb_b" -c "create table xb_b (id bigint generated always as identity primary key, tag int not null)" -c "insert into xb_b (tag) select (g::bigint * 7919) % 1000 from generate_series(1, 300000) g" -c "analyze xb_b"
hints:
  - "`create index xb_b_n on xb_b using brin (tag)` is the index."
  - "`brin_page_items(get_raw_page('xb_b_n', 2), 'xb_b_n')` lists the summaries; block 0 of the index is the metapage, block 1 the range map, block 2 the first page of entries. The range starting at heap block 0 is the one wanted, and its summary is in the value column."
  - "`pg_indexam_has_property(a.oid, p.name)` over `pg_am` gives the four capabilities; the names are can_include, can_multi_col, can_order and can_unique."
  - "The three refused statements are a unique index, one with an include clause, and one with a direction after the column name."
checks:
  - name: "One summary, and it covers everything"
    run: cd /home/learner/lab/gb-lab/two && test -s summary.txt && cat summary.txt
    expect: |
      {0 .. 999}
  - name: "The planner leaves it alone"
    run: cd /home/learner/lab/gb-lab/two && test -s declined.txt && cat declined.txt
    expect: |
      Seq Scan on xb_b
  - name: "Four properties"
    run: cd /home/learner/lab/gb-lab/two && test -s props.txt && cat props.txt
    expect: |
      can_include|f
      can_multi_col|t
      can_order|f
      can_unique|f
  - name: "Three refusals"
    run: cd /home/learner/lab/gb-lab/two && test -s refusals.txt && cat refusals.txt
    expect: |
      ERROR:  access method "brin" does not support unique indexes
      ERROR:  access method "brin" does not support included columns
      ERROR:  access method "brin" does not support ASC/DESC options
solution: |
  cd /home/learner/lab/gb-lab/two
  psql -q -c "create index xb_b_n on xb_b using brin (tag)"
  psql -tAq -c "select value from brin_page_items(get_raw_page('xb_b_n', 2), 'xb_b_n') where attnum = 1 and blknum = 0" > summary.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from xb_b where tag = 42" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > declined.txt
  psql -tAq -F'|' -c "select p.name, pg_indexam_has_property(a.oid, p.name) from pg_am a cross join (values ('can_order'), ('can_unique'), ('can_multi_col'), ('can_include')) as p(name) where a.amname = 'brin' order by p.name" > props.txt
  psql -q -c "create unique index xb_b_u on xb_b using brin (tag)" 2>&1 | head -1 > refusals.txt
  psql -q -c "create index xb_b_i on xb_b using brin (tag) include (id)" 2>&1 | head -1 >> refusals.txt
  psql -q -c "create index xb_b_d on xb_b using brin (tag desc)" 2>&1 | head -1 >> refusals.txt
```

```task
id: gb-ranges-and-summaries
title: "Pages per range, and the rows nobody has summarised"
goal: |
  Build a BRIN index with a page range of your own choosing, append rows past the end of it, and measure what summarising them is worth.

  Work in `/home/learner/lab/gb-lab/three`. Build the index with thirty-two pages per range. Write the index options as the catalog reports them to `opts.txt`, the pages per range as the metapage reports it to `meta.txt`, the row count after appending two hundred thousand rows to `count.txt`, and the word `shrank` to `shrank.txt` if the pages the scan reads after summarising the new ranges is lower than before.

  Both measurements use the hour from `2026-01-05 00:00:00+00`, which lies inside the appended rows, with `set max_parallel_workers_per_gather = 0` and `set enable_seqscan = off`.
folder: /home/learner/lab/gb-lab/three
setup: |
  mkdir -p /home/learner/lab/gb-lab/three
  cd /home/learner/lab/gb-lab/three
  rm -f opts.txt meta.txt count.txt shrank.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xb_c" -c "create table xb_c (id bigint generated always as identity primary key, created timestamptz not null, reading numeric(6,2) not null)" -c "insert into xb_c (created, reading) select timestamptz '2026-01-01 00:00:00+00' + make_interval(secs => g), 10 + (g % 900) / 10.0 from generate_series(1, 300000) g" -c "analyze xb_c"
hints:
  - "`create index xb_c_n on xb_c using brin (created) with (pages_per_range = 32)` builds it."
  - "`array_to_string(reloptions, ', ')` from `pg_class` prints the options; `brin_metapage_info(get_raw_page('xb_c_n', 0))` has a pagesperrange column."
  - "The appended rows continue the series: the three hundred thousandth second after the first of January is `2026-01-04 11:20:00+00`, so start the new series there."
  - "`brin_summarize_new_values('xb_c_n')` summarises everything past the last summarised range and returns how many ranges it did."
  - "Pull the page count out of the plan with `grep -o 'lossy=[0-9]*'` and `cut -d= -f2`, and compare the two with `-lt`."
checks:
  - name: "The option is recorded"
    run: cd /home/learner/lab/gb-lab/three && test -s opts.txt && cat opts.txt
    expect: |
      pages_per_range=32
  - name: "And the metapage agrees"
    run: cd /home/learner/lab/gb-lab/three && test -s meta.txt && cat meta.txt
    expect: |
      32
  - name: "Half a million rows"
    run: cd /home/learner/lab/gb-lab/three && test -s count.txt && cat count.txt
    expect: |
      500000
  - name: "Summarising the new ranges shortens the scan"
    run: cd /home/learner/lab/gb-lab/three && test -s shrank.txt && cat shrank.txt
    expect: |
      shrank
solution: |
  cd /home/learner/lab/gb-lab/three
  psql -q -c "create index xb_c_n on xb_c using brin (created) with (pages_per_range = 32)"
  psql -tAq -c "select array_to_string(reloptions, ', ') from pg_class where relname = 'xb_c_n'" > opts.txt
  psql -tAq -c "select pagesperrange from brin_metapage_info(get_raw_page('xb_c_n', 0))" > meta.txt
  psql -q -c "insert into xb_c (created, reading) select timestamptz '2026-01-04 11:20:00+00' + make_interval(secs => g), 10 + (g % 900) / 10.0 from generate_series(1, 200000) g"
  psql -tAq -c "select count(*) from xb_c" > count.txt
  BEFORE=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_seqscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from xb_c where created >= timestamptz '2026-01-05 00:00:00+00' and created < timestamptz '2026-01-05 01:00:00+00'" | grep -o 'lossy=[0-9]*' | cut -d= -f2)
  psql -tAq -c "select brin_summarize_new_values('xb_c_n')" > /dev/null
  AFTER=$(psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "set enable_seqscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from xb_c where created >= timestamptz '2026-01-05 00:00:00+00' and created < timestamptz '2026-01-05 01:00:00+00'" | grep -o 'lossy=[0-9]*' | cut -d= -f2)
  if [ "$AFTER" -lt "$BEFORE" ]; then echo shrank > shrank.txt; fi
```
