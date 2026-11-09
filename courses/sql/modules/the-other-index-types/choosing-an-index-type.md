---
id: choosing-an-index-type
title: "Choosing an index type"
summary: "Five queries against one table, and five different answers. The access method is decided by the operator in the condition, not by the data type of the column, and the plan tells you whether you got a lookup or a cheaper way of reading everything. This lesson runs all six candidates against all five questions and reads the sizes, the plans and the usage counters that follow."
minutes: 55
objectives:
  - Pick an access method from the operator in the condition rather than from the column type
  - Tell an index condition apart from a filter in a plan, and say why the difference matters
  - Compare the size of every candidate index against the table it serves
  - Say when a B-tree beats a smaller specialised index
  - Read the four capability properties of all six access methods from the catalog
  - Compare what MySQL and SQLite give you to choose from
sources:
  - title: "PostgreSQL index types"
    url: https://www.postgresql.org/docs/18/indexes-types.html
  - title: "PostgreSQL index access method interface"
    url: https://www.postgresql.org/docs/18/indexam.html
resources:
  - kind: reference
    title: "MySQL CREATE INDEX"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-index.html
  - kind: reference
    title: "SQLite CREATE INDEX"
    url: https://www.sqlite.org/lang_createindex.html
---

Five lessons, five access methods, each measured on the data it was built for. This lesson puts all of them against one table and asks five questions of it, which is the situation you are actually in when a schema lands on your desk.

The rule the whole lesson turns on is short. The access method is decided by the operator in the condition, not by the data type of the column. A `timestamptz` column can take a B-tree or a BRIN index and the choice between them depends on whether anything orders by it. A `text` column can take a B-tree, a hash index or a trigram index, and the choice depends on whether the condition is an equality, a prefix or a pattern. Nothing about the type narrows it.

The second rule is how to check your work, and it is the habit the [[indexes]] module spent ten lessons building. A plan that names an index has not necessarily looked anything up in it. Read the line under the scan node, not the scan node.

## The table

Three hundred thousand rows with six columns, each of which the previous five lessons would answer differently.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists ci_t" -c "create table ci_t (id bigint generated always as identity primary key, sku text not null, created timestamptz not null, tags text[] not null, period tstzrange not null, name text not null)" -c "insert into ci_t (sku, created, tags, period, name) select md5(g::text) || md5((g * 7)::text) || md5((g * 13)::text), timestamptz '2026-01-01 00:00:00+00' + (g || ' seconds')::interval, array['tag-' || (g % 500), 'tag-' || (g % 97), 'tag-' || (g % 13)], tstzrange(timestamptz '2026-01-01 00:00:00+00' + (g || ' minutes')::interval, timestamptz '2026-01-01 00:00:00+00' + (g || ' minutes')::interval + interval '90 minutes'), 'part-' || g || case when g % 750 = 0 then '-zyzzyva' else '' end from generate_series(1, 300000) g" -c "vacuum (analyze) ci_t" && psql -tAq -c "select count(*) || ' rows in ' || pg_size_pretty(pg_table_size('ci_t')) || ' over ' || (pg_relation_size('ci_t') / 8192) || ' pages' from ci_t" -c "select 'the sku of row 42 is ' || sku from ci_t where id = 42"
300000 rows in 71 MB over 9091 pages
the sku of row 42 is a1d0c6e83f027327d8461063f4ac58a66883966fd8f918a4aa29be29d2c386fbed265bc903a5a097f61d3ec064d96d2e
```

A wide opaque token, a timestamp written in order, an array of tags, a period, and a name with a rare word in a few of them.

## Five questions, and nothing to answer them with

```console runnable
$ psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from ci_t where created >= timestamptz '2026-01-02 00:00:00+00' and created < timestamptz '2026-01-02 01:00:00+00'" -c "explain (costs off) select id from ci_t where sku = 'a1d0c6e83f027327d8461063f4ac58a66883966fd8f918a4aa29be29d2c386fbed265bc903a5a097f61d3ec064d96d2e'" -c "explain (costs off) select count(*) from ci_t where tags @> array['tag-307']" -c "explain (costs off) select count(*) from ci_t where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" -c "explain (costs off) select count(*) from ci_t where name like '%zyzzyva%'" | grep 'Scan' | sed 's/^ *//; s/^-> *//'; psql -tAq -c "select 'an hour of the range column: ' || count(*) || ' rows' from ci_t where created >= timestamptz '2026-01-02 00:00:00+00' and created < timestamptz '2026-01-02 01:00:00+00'" -c "select 'one sku: ' || count(*) || ' rows' from ci_t where sku = 'a1d0c6e83f027327d8461063f4ac58a66883966fd8f918a4aa29be29d2c386fbed265bc903a5a097f61d3ec064d96d2e'" -c "select 'one tag: ' || count(*) || ' rows' from ci_t where tags @> array['tag-307']" -c "select 'one half hour of overlap: ' || count(*) || ' rows' from ci_t where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" -c "select 'one word inside a name: ' || count(*) || ' rows' from ci_t where name like '%zyzzyva%'"
Seq Scan on ci_t
Seq Scan on ci_t
Seq Scan on ci_t
Seq Scan on ci_t
Seq Scan on ci_t
an hour of the range column: 3600 rows
one sku: 1 rows
one tag: 600 rows
one half hour of overlap: 119 rows
one word inside a name: 400 rows
```

Five sequential scans, and five answers small enough that an index would pay for itself in every case. Each of the next five sections takes one of them, builds the obvious B-tree and the specialised alternative, and reads the size and the plan.

## Question one, a range over a column written in order

```console runnable
$ psql -q -c "create index ci_dt_b on ci_t (created)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'btree is ' || pg_size_pretty(pg_relation_size('ci_dt_b'))" -c "explain (costs off) select count(*) from ci_t where created >= timestamptz '2026-01-02 00:00:00+00' and created < timestamptz '2026-01-02 01:00:00+00'" | sed 's/^ *//; s/^-> *//'; psql -q -c "drop index ci_dt_b" -c "create index ci_dt_n on ci_t using brin (created)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'brin is ' || pg_size_pretty(pg_relation_size('ci_dt_n'))" -c "explain (costs off) select count(*) from ci_t where created >= timestamptz '2026-01-02 00:00:00+00' and created < timestamptz '2026-01-02 01:00:00+00'" | sed 's/^ *//; s/^-> *//'
btree is 6600 kB
Aggregate
Index Only Scan using ci_dt_b on ci_t
Index Cond: ((created >= '2026-01-02 00:00:00+00'::timestamp with time zone) AND (created < '2026-01-02 01:00:00+00'::timestamp with time zone))
brin is 24 kB
Aggregate
Bitmap Heap Scan on ci_t
Recheck Cond: ((created >= '2026-01-02 00:00:00+00'::timestamp with time zone) AND (created < '2026-01-02 01:00:00+00'::timestamp with time zone))
Bitmap Index Scan on ci_dt_n
Index Cond: ((created >= '2026-01-02 00:00:00+00'::timestamp with time zone) AND (created < '2026-01-02 01:00:00+00'::timestamp with time zone))
```

Two hundred and seventy-five times the difference in size, and both answer the question. The B-tree holds the timestamps so it can answer a count without opening the table at all, which is the index-only scan. The BRIN index holds one summary per range of pages, finds the pages that could match, and reads them, which is the bitmap heap scan.

On size alone this is not a contest. The next section is why it is not decided on size.

## What changes the answer for question one

```console runnable
$ psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select id from ci_t order by created limit 10" | sed 's/^ *//; s/^-> *//'; psql -q -c "create index ci_dt_b on ci_t (created)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select id from ci_t order by created limit 10" | sed 's/^ *//; s/^-> *//'; psql -q -c "drop index ci_dt_b"
Limit
Sort
Sort Key: created
Seq Scan on ci_t
Limit
Index Scan using ci_dt_b on ci_t
```

Ten rows in order of the indexed column. Without the B-tree the server sorts three hundred thousand rows to produce them, because a BRIN index has no order in it to walk. With the B-tree it walks ten entries and stops.

So the answer to question one is a B-tree if anything in the workload orders or limits by that column, and a BRIN index if the only thing asked of it is a range over a table too large for the B-tree to be worth its space. Both are correct answers to different workloads, which is the only question in this lesson where that is true.

## Question two, equality on a wide column

```console runnable
$ psql -q -c "create index ci_sk_b on ci_t (sku)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'btree is ' || pg_size_pretty(pg_relation_size('ci_sk_b'))" -c "explain (costs off) select id from ci_t where sku = 'a1d0c6e83f027327d8461063f4ac58a66883966fd8f918a4aa29be29d2c386fbed265bc903a5a097f61d3ec064d96d2e'" | grep 'Scan\|btree' | sed 's/^ *//; s/^-> *//'; psql -q -c "drop index ci_sk_b" -c "create index ci_sk_h on ci_t using hash (sku)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'hash is ' || pg_size_pretty(pg_relation_size('ci_sk_h'))" -c "explain (costs off) select id from ci_t where sku = 'a1d0c6e83f027327d8461063f4ac58a66883966fd8f918a4aa29be29d2c386fbed265bc903a5a097f61d3ec064d96d2e'" | grep 'Scan\|hash' | sed 's/^ *//; s/^-> *//'
btree is 38 MB
Index Scan using ci_sk_b on ci_t
hash is 8208 kB
Index Scan using ci_sk_h on ci_t
```

Both serve the equality with the same plan shape. The B-tree is more than half the size of the table because it stores the token, twice over at every level it appears in. The hash index stores a four byte hash whatever the column holds.

The answer is the hash index unless something else in the workload needs a range, an ordering or a uniqueness constraint on the same column, in which case the B-tree is already doing a job the hash index cannot do and a second index would be waste.

## Question three, one element of an array

```console runnable
$ psql -q -c "create index ci_tg_b on ci_t (tags)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'btree is ' || pg_size_pretty(pg_relation_size('ci_tg_b'))" -c "explain (costs off) select count(*) from ci_t where tags @> array['tag-307']" | sed 's/^ *//; s/^-> *//'; psql -q -c "drop index ci_tg_b" -c "create index ci_tg_g on ci_t using gin (tags)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'gin is ' || pg_size_pretty(pg_relation_size('ci_tg_g'))" -c "explain (costs off) select count(*) from ci_t where tags @> array['tag-307']" | sed 's/^ *//; s/^-> *//'
btree is 25 MB
Aggregate
Seq Scan on ci_t
Filter: (tags @> '{tag-307}'::text[])
gin is 2392 kB
Aggregate
Bitmap Heap Scan on ci_t
Recheck Cond: (tags @> '{tag-307}'::text[])
Bitmap Index Scan on ci_tg_g
Index Cond: (tags @> '{tag-307}'::text[])
```

The B-tree on the array column is twenty-five megabytes and the planner did not read it, because a B-tree over arrays is sorted by whole arrays and the condition asks about one element. The GIN index is ten times smaller and answers it.

There is no trade here. The B-tree is a cost with no benefit, and it is the single most common wasted index in a schema with an array or a document column in it.

## Question four, an overlap

```console runnable
$ psql -q -c "create index ci_pd_b on ci_t (period)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'btree is ' || pg_size_pretty(pg_relation_size('ci_pd_b'))" -c "explain (costs off) select count(*) from ci_t where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" | sed 's/^ *//; s/^-> *//'; psql -q -c "drop index ci_pd_b" -c "create index ci_pd_g on ci_t using gist (period)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'gist is about ' || round(pg_relation_size('ci_pd_g')::numeric / 1048576) || ' MB'" -c "explain (costs off) select count(*) from ci_t where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" | sed 's/^ *//; s/^-> *//'
btree is 12 MB
Aggregate
Index Only Scan using ci_pd_b on ci_t
Filter: (period && '["2026-01-01 05:00:00+00","2026-01-01 05:30:00+00")'::tstzrange)
gist is about 10 MB
Aggregate
Index Only Scan using ci_pd_g on ci_t
Index Cond: (period && '["2026-01-01 05:00:00+00","2026-01-01 05:30:00+00")'::tstzrange)
```

This is the pair worth reading closely, because the B-tree plan does name an index. Look at the line under the scan node. The B-tree plan has a filter, which means the server read the whole index from end to end and tested every entry. It chose the index because twelve megabytes is cheaper to read than seventy-one, not because it could look anything up. The GiST plan has an index condition, which means it descended.

A filter under an index scan is a sequential scan with a smaller input. If the index is on the only column the query touches it can still be the fastest plan available, and it is never a lookup.

## Question five, a word inside a name

```console runnable
$ psql -q -c "create index ci_nm_b on ci_t (name)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'btree is ' || pg_size_pretty(pg_relation_size('ci_nm_b'))" -c "explain (costs off) select count(*) from ci_t where name like '%zyzzyva%'" | sed 's/^ *//; s/^-> *//'; psql -q -c "drop index ci_nm_b" -c "create index ci_nm_g on ci_t using gin (name gin_trgm_ops)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'gin is ' || pg_size_pretty(pg_relation_size('ci_nm_g'))" -c "explain (costs off) select count(*) from ci_t where name like '%zyzzyva%'" | sed 's/^ *//; s/^-> *//'
btree is 9264 kB
Aggregate
Index Only Scan using ci_nm_b on ci_t
Filter: (name ~~ '%zyzzyva%'::text)
gin is 6016 kB
Aggregate
Bitmap Heap Scan on ci_t
Recheck Cond: (name ~~ '%zyzzyva%'::text)
Bitmap Index Scan on ci_nm_g
Index Cond: (name ~~ '%zyzzyva%'::text)
```

The same shape again. The B-tree on the name column is read end to end with a filter, and the trigram index descends to the three-character runs the pattern contains and comes back with four hundred candidates.

## Five B-trees, and the two words that matter

```console runnable
$ psql -q -c "drop index ci_dt_n" -c "drop index ci_sk_h" -c "drop index ci_tg_g" -c "drop index ci_pd_g" -c "drop index ci_nm_g" -c "create index ci_dt_b on ci_t (created)" -c "create index ci_sk_b on ci_t (sku)" -c "create index ci_tg_b on ci_t (tags)" -c "create index ci_pd_b on ci_t (period)" -c "create index ci_nm_b on ci_t (name)" && psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "select 'five btrees come to ' || pg_size_pretty(sum(pg_relation_size(indexrelid))) from pg_index where indrelid = 'ci_t'::regclass and indexrelid::regclass::text <> 'ci_t_pkey'" -c "explain (costs off) select count(*) from ci_t where created >= timestamptz '2026-01-02 00:00:00+00' and created < timestamptz '2026-01-02 01:00:00+00'" -c "explain (costs off) select id from ci_t where sku = 'a1d0c6e83f027327d8461063f4ac58a66883966fd8f918a4aa29be29d2c386fbed265bc903a5a097f61d3ec064d96d2e'" -c "explain (costs off) select count(*) from ci_t where tags @> array['tag-307']" -c "explain (costs off) select count(*) from ci_t where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" -c "explain (costs off) select count(*) from ci_t where name like '%zyzzyva%'" | grep 'Scan\|btrees\|Index Cond\|Filter' | sed 's/^ *//; s/^-> *//; s/Index Cond:.*/Index Cond/; s/Filter:.*/Filter/'
five btrees come to 90 MB
Index Only Scan using ci_dt_b on ci_t
Index Cond
Index Scan using ci_sk_b on ci_t
Index Cond
Seq Scan on ci_t
Filter
Index Only Scan using ci_pd_b on ci_t
Filter
Index Only Scan using ci_nm_b on ci_t
Filter
```

Ninety megabytes of index over a seventy-one megabyte table, and the counting is the point. Four of the five plans name an index. Two of them have an index condition. The other two have a filter, which is the server making the best of a structure that cannot answer the question.

If you take one habit from this lesson, take this one. When someone says the query uses the index, ask which line of the plan says so.

## The ten indexes

```console runnable
$ psql -q -c "create index ci_dt_n on ci_t using brin (created)" -c "create index ci_sk_h on ci_t using hash (sku)" -c "create index ci_tg_g on ci_t using gin (tags)" -c "create index ci_pd_g on ci_t using gist (period)" -c "create index ci_nm_g on ci_t using gin (name gin_trgm_ops)" && psql -tA -F'|' -c "select c.relname, a.amname, case when a.amname = 'gist' then 'about ' || round(pg_relation_size(c.oid)::numeric / 1048576) || ' MB' else pg_size_pretty(pg_relation_size(c.oid)) end from pg_class c join pg_am a on a.oid = c.relam where c.oid in (select indexrelid from pg_index where indrelid = 'ci_t'::regclass) order by c.relname"
ci_dt_b|btree|6600 kB
ci_dt_n|brin|24 kB
ci_nm_b|btree|9264 kB
ci_nm_g|gin|6016 kB
ci_pd_b|btree|12 MB
ci_pd_g|gist|about 10 MB
ci_sk_b|btree|38 MB
ci_sk_h|hash|8208 kB
ci_t_pkey|btree|6600 kB
ci_tg_b|btree|25 MB
ci_tg_g|gin|2392 kB
```

Every candidate from the five sections, side by side with the access method the catalog records for it. The five specialised ones come to about twenty-six megabytes against ninety for the five B-trees, over a table of seventy-one.

## Which of them the five questions used

```console runnable
$ psql -q -c "select pg_stat_reset_single_table_counters(indexrelid) from pg_index where indrelid = 'ci_t'::regclass" -c "select pg_stat_reset_single_table_counters('ci_t'::regclass)" > /dev/null && psql -q -c "set max_parallel_workers_per_gather = 0" -c "select count(*) from ci_t where created >= timestamptz '2026-01-02 00:00:00+00' and created < timestamptz '2026-01-02 01:00:00+00'" -c "select id from ci_t where sku = 'a1d0c6e83f027327d8461063f4ac58a66883966fd8f918a4aa29be29d2c386fbed265bc903a5a097f61d3ec064d96d2e'" -c "select count(*) from ci_t where tags @> array['tag-307']" -c "select count(*) from ci_t where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" -c "select count(*) from ci_t where name like '%zyzzyva%'" > /dev/null && psql -q -c "select pg_stat_force_next_flush()" > /dev/null && psql -tA -F'|' -c "select indexrelname, idx_scan from pg_stat_user_indexes where relname = 'ci_t' order by indexrelname"
ci_dt_b|1
ci_dt_n|0
ci_nm_b|0
ci_nm_g|1
ci_pd_b|0
ci_pd_g|1
ci_sk_b|0
ci_sk_h|1
ci_t_pkey|0
ci_tg_b|0
ci_tg_g|1
```

The counters were reset, the five queries were run once each, and the statistics were flushed.

Five of the eleven indexes were read. The primary key was not, which is expected since none of the five questions asks about the identity. The one worth stopping on is the BRIN index, which has a scan count of zero although it is the smallest thing on the table and answers question one perfectly well. The B-tree on the same column was there too, and an index-only scan over six and a half megabytes costs less than a bitmap scan that reads a megabyte of the table.

That is the honest rule for BRIN. It earns its place where the B-tree is not affordable, and it is dead weight beside one.

## The four capabilities in one table

```console runnable
$ psql -tA -F'|' -c "select amname, pg_indexam_has_property(oid, 'can_order'), pg_indexam_has_property(oid, 'can_unique'), pg_indexam_has_property(oid, 'can_multi_col'), pg_indexam_has_property(oid, 'can_include') from pg_am where amtype = 'i' order by amname"
brin|f|f|t|f
btree|t|t|t|t
gin|f|f|t|f
gist|f|f|t|t
hash|f|f|f|f
spgist|f|f|f|t
```

The same four questions the previous lessons asked one access method at a time. Reading down the columns is the shortest summary of the module there is.

The B-tree is the only one that can be walked in order, the only one that can enforce uniqueness, and the only one that can do all four. The hash index can do none of them. GiST and SPGiST can carry included columns. BRIN, GIN and GiST can take several key columns, which is how a condition on a tag and a condition on an owner become one index scan.

## How general each access method is

```console runnable
$ psql -tA -F'|' -c "select a.amname, count(*) from pg_opclass o join pg_am a on a.oid = o.opcmethod group by 1 order by 2 desc, 1"
brin|72
btree|44
hash|41
gist|36
gin|34
spgist|7
```

One operator class per data type the method knows how to index, counted over every type in this installation including the ones the extensions added.

BRIN leads, which surprises people. It is not a statement about how useful BRIN is. A BRIN index needs only a summary for a range of values, so the method ships a minmax class, a multi-range minmax class and a bloom class for almost every scalar type in the server, and three classes for forty types is a large number. SPGiST at seven is the honest end of the scale. The number measures how many types a method can be pointed at, and nothing else.

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists ci_m; create table ci_m (id int primary key auto_increment, sku varchar(96) not null, created datetime not null, tags json not null, pt point not null srid 0, name text not null, index ci_m_dt (created), index ci_m_sk (sku) using hash, index ci_m_tg ((cast(tags as char(16) array))), spatial index ci_m_pt (pt), fulltext index ci_m_nm (name) with parser ngram) engine = innodb; select index_name, index_type from information_schema.statistics where table_schema = 'learner' and table_name = 'ci_m' order by index_name;"
ci_m_dt	BTREE
ci_m_nm	FULLTEXT
ci_m_pt	SPATIAL
ci_m_sk	BTREE
ci_m_tg	BTREE
PRIMARY	BTREE
```

One table with five index declarations, and three distinct index types in the answer. The ordinary index is a B-tree. The index declared with the hash keyword is a B-tree, because InnoDB parses the keyword and ignores it. The multi-valued index over the array in the document column is a B-tree too, with one entry per element. The spatial index is an R-tree and the full-text index is an inverted index, and neither is reachable by an ordinary comparison operator, so a query has to be written for them specifically.

The practical effect is that four of the five decisions in this lesson do not exist in MySQL. There is no hash index to choose for the wide column, no BRIN index to choose for the ordered one, no trigram index for the pattern, and nothing like a GiST index for the overlap. The choice is between a B-tree, a spatial index for geometry, and a full-text index for a match expression.

## SQLite

```console runnable
$ cd /home/learner/lab/ci-probe && rm -f ci.db && sqlite3 ci.db "create table ci_s (id integer primary key, created text, tags text, name text); create index ci_s_dt on ci_s (created); create index ci_s_nm on ci_s (name);" && sqlite3 ci.db "select 'index ' || name || ' is a b-tree' from sqlite_master where type = 'index'" "select 'modules that are not index types: ' || (select group_concat(name, ', ') from (select name from pragma_module_list where name in ('fts5', 'rtree') order by name))"; sqlite3 ci.db "create index ci_s_x on ci_s (created) using brin" 2>&1 | head -1
index ci_s_dt is a b-tree
index ci_s_nm is a b-tree
modules that are not index types: fts5, rtree
Error: in prepare, near "using": syntax error
```

Both indexes are B-trees because there is nothing else, and the create index grammar has no clause to ask for anything else. The two module names are the full-text engine and the R-tree, which exist as virtual tables you create and maintain rather than index types you attach to a column.

## What to take from this

Five questions, five answers, and a procedure that produces them.

Write down the operator first. Equality on a wide column suggests a hash index, a range suggests a B-tree or BRIN, containment suggests GIN, overlap or distance suggests GiST, a pattern with a wildcard at the front suggests a trigram index. The column type narrows nothing.

Then ask whether anything orders. An order by or a limit on the indexed column takes BRIN off the table, and takes the hash index off the table, because neither can produce rows in order.

Then build the candidates and compare sizes against the table. A B-tree on a wide column can be half the size of the table. A GIN index on the same data is usually a fraction of a B-tree on it, and a BRIN index is usually a rounding error.

Then read the plan, and read the line under the scan node. An index condition is a lookup. A filter is the whole index read end to end, which is sometimes the best plan available and is never what you meant by indexing the column.

Then drop the loser. Two indexes on one column where one is strictly better is two sets of writes for one set of reads, and the usage counters will tell you which one the planner actually picks.

```quiz
id: ci-q1
question: What decides which access method a query needs?
options:
  - text: "The operator in the condition"
    correct: true
    explain: "Equality, range, containment, overlap, distance and pattern each point at a different method, whatever the column holds."
  - text: "The data type of the column"
    explain: "A timestamptz column can take four of the six, and a text column can take three. The type narrows nothing."
  - text: "The number of rows in the table"
    explain: "Size affects whether an index is worth building, not which kind answers the question."
  - text: "The number of distinct values in the column"
    explain: "It affects selectivity and hash index size, but not which method can serve the operator."
```

```quiz
id: ci-q2
question: A plan reads `Index Only Scan using t_b on t` with a `Filter` line under it. What happened?
options:
  - text: "The server read the whole index from end to end and tested every entry, because the condition is not one the index can look up"
    correct: true
    explain: "It chose the index because it is smaller than the table, not because it could descend."
  - text: "The index was used for a lookup and then the rows were filtered further"
    explain: "That would show an index condition as well as the filter. A filter alone means nothing was looked up."
  - text: "The visibility map was not set"
    explain: "That would show heap fetches, not a filter."
  - text: "The statistics were stale"
    explain: "Stale statistics change which plan is chosen, not whether a condition can be an index condition."
```

```quiz
id: ci-q3
question: Why was the BRIN index never used, although it was the smallest index on the table and answers the query?
options:
  - text: "A B-tree on the same column was present, and an index-only scan over it costs less than a bitmap scan that reads a megabyte of the table"
    correct: true
    explain: "BRIN earns its place where the B-tree is not affordable. Beside one it is dead weight."
  - text: "BRIN indexes have to be summarised before the planner will consider them"
    explain: "Unsummarised ranges make the scan read more pages; they do not stop the planner considering the index."
  - text: "The planner never costs BRIN indexes against B-trees"
    explain: "It costs every candidate; the B-tree simply won."
  - text: "The range was too narrow for BRIN"
    explain: "A narrow range is the case BRIN is best at."
```

```quiz
id: ci-q4
question: When is a B-tree the right answer for a column that is written in timestamp order?
options:
  - text: "When anything in the workload orders or limits by that column, since a BRIN index cannot produce rows in order"
    correct: true
    explain: "Without it, ten rows in order cost a sort of the whole table."
  - text: "Always, since BRIN is approximate"
    explain: "A BRIN scan rechecks every row, so the answer is exact. The approximation is in which pages it reads."
  - text: "When the table is small"
    explain: "On a small table neither index matters much; the ordering question is what decides."
  - text: "When the column is unique"
    explain: "Uniqueness is a reason for a unique B-tree, but it is not what this comparison turned on."
```

```quiz
id: ci-q5
question: Why is an ordinary B-tree on an array column almost always waste?
options:
  - text: "It is sorted by whole arrays, so it answers equality and ordering of whole arrays and nothing about the elements inside them"
    correct: true
    explain: "The planner walks past it for a containment query, and the writes still cost."
  - text: "Arrays cannot be indexed by a B-tree at all"
    explain: "They can; there is a default operator class. It just does not answer the question anyone asks."
  - text: "It is always larger than a GIN index"
    explain: "It usually is, but size is not the reason it fails to serve the query."
  - text: "The planner cannot estimate array selectivity"
    explain: "It can; the index simply has nothing to offer for a containment condition."
```

```quiz
id: ci-q6
question: Which access method is the only one of the six that can enforce uniqueness and be walked in order?
options:
  - text: "The B-tree"
    correct: true
    explain: "It is also the only one that can do all four of the capabilities at once, which is why it is the default."
  - text: "GiST"
    explain: "GiST can carry included columns and several key columns, and can do neither of these two. An exclusion constraint is how it enforces a rule."
  - text: "The hash index"
    explain: "It can do none of the four."
  - text: "BRIN"
    explain: "It can take several key columns and nothing else of the four."
```

```quiz
id: ci-q7
question: BRIN has the most operator classes of any access method in the server. What does that number mean?
options:
  - text: "How many data types the method can be pointed at, and nothing else"
    correct: true
    explain: "BRIN ships three classes for nearly every scalar type, which adds up fast and says nothing about usefulness."
  - text: "How many operators it can serve"
    explain: "That is the strategy count, which is a different measure."
  - text: "How widely it is used"
    explain: "The catalog does not record that; the usage counters do."
  - text: "How many columns an index of that method may have"
    explain: "That is a capability property, and it is thirty-two for every method that allows more than one."
```

```quiz
id: ci-q8
question: Four of the five decisions in this lesson do not exist in MySQL. Why?
options:
  - text: "InnoDB has one general index type, plus a spatial index and a full-text index that ordinary operators cannot reach"
    correct: true
    explain: "No hash index, no BRIN, no trigram index and nothing like GiST for an overlap."
  - text: "MySQL chooses the index type automatically from the column"
    explain: "There is nothing to choose between for an ordinary column; the engine has one type."
  - text: "MySQL has the same types under different names"
    explain: "The spatial index is an R-tree and the full-text index is inverted, and that is the whole list."
  - text: "The index type is set per table rather than per index"
    explain: "It is declared per index; the declaration is simply ignored where the engine has nothing to offer."
```

```quiz
id: ci-q9
question: You find two indexes on one column, a B-tree and a hash index, and the usage counters say only the B-tree is ever read. What should you do?
options:
  - text: "Drop the hash index, since it is paying write cost on every insert for reads that never come"
    correct: true
    explain: "Two indexes on one column where one is strictly better is two sets of writes for one set of reads."
  - text: "Drop the B-tree, since the hash index is smaller"
    explain: "The B-tree is the one being used, and it serves ranges and ordering the hash index cannot."
  - text: "Leave both, since the planner may want the hash one later"
    explain: "If the workload changes you can build it again in a minute. Until then it costs on every write."
  - text: "Force the hash index with a planner setting"
    explain: "Forcing a plan that costs more is not a fix for anything."
```

```mistakes
- mistake: "Choosing the access method from the column type"
  fix: "Choose it from the operator in the condition. One timestamp column can want a B-tree or a BRIN index depending on whether anything orders by it."
- mistake: "Reading the word index in a plan as proof the index is being looked up"
  fix: "Read the line under the scan node. An index condition is a descent. A filter is the whole index read end to end."
- mistake: "Building a B-tree on an array or a document column"
  fix: "It is sorted by whole values and answers nothing anyone asks of such a column. Build a GIN index."
- mistake: "Building a BRIN index beside a B-tree on the same column"
  fix: "The planner will pick the B-tree. BRIN is the answer when the B-tree is too large to keep, not an addition to it."
- mistake: "Choosing BRIN for a column that something orders by"
  fix: "It cannot produce rows in order, so the ordering costs a sort of the whole table. Check the whole workload, not the one query in front of you."
- mistake: "Choosing a hash index for a narrow column"
  fix: "On an integer column a hash index is a worse B-tree. The case for it is a wide value looked up only by equality."
- mistake: "Comparing index sizes without comparing them to the table"
  fix: "A B-tree that is half the size of the table is the number that should stop you, and it only appears when you put the two beside each other."
- mistake: "Keeping every candidate index after the comparison"
  fix: "Reset the usage counters, run the workload, and drop the ones with no scans. Every one of them is paying write cost."
- mistake: "Assuming the plan will change the moment the better index exists"
  fix: "The planner costs what is there. A specialised index beside a B-tree that can already answer the query cheaply will sit unused, and the counters are how you find out."
- mistake: "Expecting the same choices in MySQL or SQLite"
  fix: "MySQL offers a B-tree, a spatial index and a full-text index. SQLite offers a B-tree. The questions are the same and the answers are not."
```

## Practice

```task
id: ci-the-operator-decides
title: "The operator decides"
goal: |
  One column, two candidate indexes, and only one of them answers the question.

  Work in `/home/learner/lab/ci-lab/one`. Build a B-tree on the array column and write the first scan node of the plan for `tags @> array['tag-307']` to `btree.txt`. Then build a GIN index on the same column and write the first scan node of the new plan to `gin.txt`. With both present, write the name of the smaller of the two to `smaller.txt`, and the number of matching rows to `count.txt`.

  Strip leading spaces and any arrow prefix from every plan line.
folder: /home/learner/lab/ci-lab/one
setup: |
  mkdir -p /home/learner/lab/ci-lab/one
  cd /home/learner/lab/ci-lab/one
  rm -f btree.txt gin.txt smaller.txt count.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xc_a" -c "create table xc_a (id bigint generated always as identity primary key, tags text[] not null)" -c "insert into xc_a (tags) select array['tag-' || (g % 500), 'tag-' || (g % 97)] from generate_series(1, 100000) g" -c "vacuum (analyze) xc_a"
hints:
  - "`create index xc_a_b on xc_a (tags)` is the B-tree and `create index xc_a_g on xc_a using gin (tags)` is the GIN index."
  - "The scan node is the second line of each plan, because counting puts an aggregate above it."
  - "`pg_relation_size` takes an index name, so ordering the two by it and taking the first gives the smaller."
  - "Do not drop the B-tree before the second plan; with both present the planner picks the one that can answer the condition."
checks:
  - name: "The B-tree is walked past"
    run: cd /home/learner/lab/ci-lab/one && test -s btree.txt && cat btree.txt
    expect: |
      Seq Scan on xc_a
  - name: "The GIN index is not"
    run: cd /home/learner/lab/ci-lab/one && test -s gin.txt && cat gin.txt
    expect: |
      Bitmap Heap Scan on xc_a
  - name: "And it is the smaller of the two"
    run: cd /home/learner/lab/ci-lab/one && test -s smaller.txt && cat smaller.txt
    expect: |
      xc_a_g
  - name: "Two hundred rows"
    run: cd /home/learner/lab/ci-lab/one && test -s count.txt && cat count.txt
    expect: |
      200
solution: |
  cd /home/learner/lab/ci-lab/one
  psql -q -c "create index xc_a_b on xc_a (tags)"
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from xc_a where tags @> array['tag-307']" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > btree.txt
  psql -q -c "create index xc_a_g on xc_a using gin (tags)"
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from xc_a where tags @> array['tag-307']" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > gin.txt
  psql -tAq -c "select relname from pg_class where relname in ('xc_a_b', 'xc_a_g') order by pg_relation_size(oid) limit 1" > smaller.txt
  psql -tAq -c "select count(*) from xc_a where tags @> array['tag-307']" > count.txt
```

```task
id: ci-a-condition-or-a-filter
title: "A condition, or a filter"
goal: |
  Both plans name an index. Only one of them looks anything up.

  Work in `/home/learner/lab/ci-lab/two`. Build a B-tree on the range column, then a GiST index on the same column. For each of the two plans for the overlap condition, write the word the plan uses to introduce the condition, which is either `Index Cond` or `Filter`, to `kinds.txt`, the B-tree one first and the GiST one second. Write the full condition line from the GiST plan to `cond.txt`, the number of matching rows to `rows.txt`, and the name of the smaller of the two indexes to `smaller.txt`.

  Strip leading spaces and any arrow prefix from the condition line.
folder: /home/learner/lab/ci-lab/two
setup: |
  mkdir -p /home/learner/lab/ci-lab/two
  cd /home/learner/lab/ci-lab/two
  rm -f kinds.txt cond.txt rows.txt smaller.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xc_b" -c "create table xc_b (id bigint generated always as identity primary key, period tstzrange not null, filler text not null)" -c "insert into xc_b (period, filler) select tstzrange(timestamptz '2026-01-01 00:00:00+00' + (g || ' minutes')::interval, timestamptz '2026-01-01 00:00:00+00' + (g || ' minutes')::interval + interval '90 minutes'), repeat('x', 120) from generate_series(1, 100000) g" -c "vacuum (analyze) xc_b"
hints:
  - "The condition is `period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')`."
  - "`create index xc_b_b on xc_b (period)` is the B-tree and `create index xc_b_g on xc_b using gist (period)` is the GiST index. Build the B-tree, take its plan, then build the GiST one and take the second plan."
  - "`grep -oE 'Index Cond|Filter'` over a plan prints the keyword on its own; take the first one."
  - "A GiST index over ranges stores a summary per entry in the internal pages, which is why it is the smaller of the two."
checks:
  - name: "One of each"
    run: cd /home/learner/lab/ci-lab/two && test -s kinds.txt && cat kinds.txt
    expect: |
      Filter
      Index Cond
  - name: "The condition the GiST index descended on"
    run: cd /home/learner/lab/ci-lab/two && test -s cond.txt && cat cond.txt
    expect: |
      Index Cond: (period && '["2026-01-01 05:00:00+00","2026-01-01 05:30:00+00")'::tstzrange)
  - name: "A hundred and nineteen rows"
    run: cd /home/learner/lab/ci-lab/two && test -s rows.txt && cat rows.txt
    expect: |
      119
  - name: "And the smaller index"
    run: cd /home/learner/lab/ci-lab/two && test -s smaller.txt && cat smaller.txt
    expect: |
      xc_b_g
solution: |
  cd /home/learner/lab/ci-lab/two
  psql -q -c "create index xc_b_b on xc_b (period)"
  : > kinds.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from xc_b where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" | grep -oE 'Index Cond|Filter' | head -1 >> kinds.txt
  psql -q -c "create index xc_b_g on xc_b using gist (period)"
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from xc_b where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" | grep -oE 'Index Cond|Filter' | head -1 >> kinds.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from xc_b where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" | grep 'Index Cond' | sed 's/^ *//; s/^-> *//' > cond.txt
  psql -tAq -c "select count(*) from xc_b where period && tstzrange(timestamptz '2026-01-01 05:00:00+00', timestamptz '2026-01-01 05:30:00+00')" > rows.txt
  psql -tAq -c "select relname from pg_class where relname in ('xc_b_b', 'xc_b_g') order by pg_relation_size(oid) limit 1" > smaller.txt
```

```task
id: ci-the-one-the-planner-picks
title: "The one the planner picks"
goal: |
  The smallest index is not always the one that gets read.

  Work in `/home/learner/lab/ci-lab/three`. Build a B-tree and a BRIN index on the timestamp column. Write the name of the smaller of the two to `smaller.txt`. Then reset the index usage counters for the table, run the one hour range query once, flush the statistics, and write the name of the index that was actually read to `used.txt`. Write the scan node from the plan for the five earliest rows to `order.txt`, and the value of the `can_order` property for the BRIN access method to `props.txt`.

  Strip leading spaces and any arrow prefix from the plan line.
folder: /home/learner/lab/ci-lab/three
setup: |
  mkdir -p /home/learner/lab/ci-lab/three
  cd /home/learner/lab/ci-lab/three
  rm -f smaller.txt used.txt order.txt props.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xc_c" -c "create table xc_c (id bigint generated always as identity primary key, ts timestamptz not null, filler text not null)" -c "insert into xc_c (ts, filler) select timestamptz '2026-01-01 00:00:00+00' + (g || ' seconds')::interval, repeat('x', 120) from generate_series(1, 200000) g" -c "vacuum (analyze) xc_c"
hints:
  - "`create index xc_c_b on xc_c (ts)` and `create index xc_c_n on xc_c using brin (ts)` are the two."
  - "The range query is `select count(*) from xc_c where ts >= timestamptz '2026-01-02 00:00:00+00' and ts < timestamptz '2026-01-02 01:00:00+00'`."
  - "Reset with `select pg_stat_reset_single_table_counters(indexrelid) from pg_index where indrelid = 'xc_c'::regclass`, then run the query, then `select pg_stat_force_next_flush()`, then read `idx_scan` from `pg_stat_user_indexes`."
  - "`pg_indexam_has_property` takes the access method oid from `pg_am` and the name of the property as text."
checks:
  - name: "The smaller index"
    run: cd /home/learner/lab/ci-lab/three && test -s smaller.txt && cat smaller.txt
    expect: |
      xc_c_n
  - name: "Is not the one that was read"
    run: cd /home/learner/lab/ci-lab/three && test -s used.txt && cat used.txt
    expect: |
      xc_c_b
  - name: "And the ordering needs it"
    run: cd /home/learner/lab/ci-lab/three && test -s order.txt && cat order.txt
    expect: |
      Index Scan using xc_c_b on xc_c
  - name: "Because the other one cannot order"
    run: cd /home/learner/lab/ci-lab/three && test -s props.txt && cat props.txt
    expect: |
      f
solution: |
  cd /home/learner/lab/ci-lab/three
  psql -q -c "create index xc_c_b on xc_c (ts)" -c "create index xc_c_n on xc_c using brin (ts)"
  psql -tAq -c "select relname from pg_class where relname in ('xc_c_b', 'xc_c_n') order by pg_relation_size(oid) limit 1" > smaller.txt
  psql -q -c "select pg_stat_reset_single_table_counters(indexrelid) from pg_index where indrelid = 'xc_c'::regclass" > /dev/null
  psql -q -c "set max_parallel_workers_per_gather = 0" -c "select count(*) from xc_c where ts >= timestamptz '2026-01-02 00:00:00+00' and ts < timestamptz '2026-01-02 01:00:00+00'" > /dev/null
  psql -q -c "select pg_stat_force_next_flush()" > /dev/null
  psql -tAq -c "select indexrelname from pg_stat_user_indexes where relname = 'xc_c' and idx_scan > 0" > used.txt
  psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select id from xc_c order by ts limit 5" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > order.txt
  psql -tAq -c "select pg_indexam_has_property(oid, 'can_order') from pg_am where amname = 'brin'" > props.txt
```
