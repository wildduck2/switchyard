---
id: when-an-index-is-ignored
title: "When an index is ignored"
summary: "The index is there, the column is in the condition, and the plan reads the whole table anyway. This lesson reproduces the eight reasons that happens, most of which are the planner being right."
minutes: 50
objectives:
  - Find the fraction of a table at which a sequential scan wins
  - Explain why the same fraction gets two answers on two columns
  - Recognise a condition that is not about the indexed value
  - Spot stale statistics from the plan and fix them
  - Read physical correlation and the cost settings that depend on it
  - List the indexes nothing has ever used
sources:
  - title: "PostgreSQL planner cost constants"
    url: https://www.postgresql.org/docs/18/runtime-config-query.html#RUNTIME-CONFIG-QUERY-CONSTANTS
  - title: "PostgreSQL statistics used by the planner"
    url: https://www.postgresql.org/docs/18/planner-stats.html
resources:
  - kind: reference
    title: "PostgreSQL statistics views"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html
  - kind: reference
    title: "MySQL index hints"
    url: https://dev.mysql.com/doc/refman/8.4/en/index-hints.html
  - kind: reference
    title: "SQLite query planner"
    url: https://www.sqlite.org/optoverview.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The most common question about indexes is why the one you created is not being used. The answer is almost never that the server is broken, and it is often that the server is right.

This lesson reproduces the reasons on purpose. Three of them are the planner correctly deciding that reading the table is cheaper, three are the condition not being about the indexed value at all, and two are the planner working from information that is wrong.

```console runnable
$ psql -q -c "drop table if exists wi_t" -c "create table wi_t (id bigserial primary key, cat int not null, cat_name text not null, status text not null, big_id bigint not null, scatter int not null, flag boolean not null, note text) with (parallel_workers = 0)" -c "insert into wi_t (cat, cat_name, status, big_id, scatter, flag, note) select (g % 100) + 1, 'cat' || ((g % 100) + 1), case when g % 100 = 0 then 'pending' else 'done' end, g, ((g::bigint * 7919) % 500000)::int, g > 499900, 'n' || g from generate_series(1, 500000) g" -c "create index wi_cat on wi_t (cat)" -c "create index wi_status on wi_t (status)" -c "create index wi_big on wi_t (big_id)" -c "create index wi_sc on wi_t (scatter)" -c "analyze wi_t" && psql -tA -F'|' -c "select count(*), count(*) filter (where status = 'pending'), count(*) filter (where flag), count(distinct scatter) from wi_t" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('wi_t')), pg_size_pretty(pg_indexes_size('wi_t'))"
500000|5000|100|500000
37 MB|39 MB
```

Half a million rows with a column in insertion order, a column holding the same values shuffled, a category, a status that is nearly always the same, and a flag that is true for the last hundred rows.

```console runnable
$ psql -tAq -c "explain (costs off) select count(note) from wi_t where big_id = 400000" && psql -tAq -c "explain (costs off) select count(note) from wi_t where cat = 7"
Aggregate
  ->  Index Scan using wi_big on wi_t
        Index Cond: (big_id = 400000)
Aggregate
  ->  Bitmap Heap Scan on wi_t
        Recheck Cond: (cat = 7)
        ->  Bitmap Index Scan on wi_cat
              Index Cond: (cat = 7)
```

Both of these use their index, in the two shapes [[explain-and-the-planner]] describes. Nothing is wrong yet.

## Reason one: it would read most of the table

```console runnable
$ for n in 1000 10000 50000 100000 200000; do printf 'scatter <= %s -> ' "$n"; psql -tAq -c "explain (costs off) select count(note) from wi_t where scatter <= $n" | sed -n '2p' | sed 's/^ *//'; done
scatter <= 1000 -> ->  Bitmap Heap Scan on wi_t
scatter <= 10000 -> ->  Bitmap Heap Scan on wi_t
scatter <= 50000 -> ->  Bitmap Heap Scan on wi_t
scatter <= 100000 -> ->  Bitmap Heap Scan on wi_t
scatter <= 200000 -> ->  Seq Scan on wi_t
```

The same query five times with a wider range each time. The first four use the index and the last one does not.

Nothing changed except the number of rows the condition matches. An index scan costs one descent of the tree plus a visit to the table for each matching row, and those visits are scattered; a sequential scan reads every page once, in order. Past some fraction of the table the second is cheaper, and the planner's job is to work out where that line is.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(note) from wi_t where scatter <= 200000" && psql -tAq -c "set enable_seqscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(note) from wi_t where scatter <= 200000"
Aggregate (actual rows=1.00 loops=1)
  ->  Seq Scan on wi_t (actual rows=200001.00 loops=1)
        Filter: (scatter <= 200000)
        Rows Removed by Filter: 299999
Aggregate (actual rows=1.00 loops=1)
  ->  Bitmap Heap Scan on wi_t (actual rows=200001.00 loops=1)
        Recheck Cond: (scatter <= 200000)
        Heap Blocks: exact=4673
        ->  Bitmap Index Scan on wi_sc (actual rows=200001.00 loops=1)
              Index Cond: (scatter <= 200000)
              Index Searches: 1
```

Both plans for the query that crossed the line, the first as chosen and the second with sequential scans turned off so the rejected plan can be measured.

The second is the interesting one. The bitmap scan touched 4,673 pages of the table, and the table is thirty-seven megabytes, which is about 4,700 pages. So the index-based plan read essentially every page of the table and read the index as well. The planner was right.

`enable_seqscan` is a diagnostic rather than a setting to leave changed. It does not forbid the plan, it adds a large constant to its cost, and it is how you find out what the server would have done instead.

## Reason two: the rows are scattered

```console runnable
$ psql -tA -F'|' -c "select attname, round(correlation::numeric, 1) from pg_stats where tablename = 'wi_t' and attname in ('big_id', 'scatter') order by attname" && psql -tAq -c "explain (costs off) select count(note) from wi_t where big_id <= 200000" && psql -tAq -c "explain (costs off) select count(note) from wi_t where scatter <= 200000"
big_id|1.0
scatter|0.0
Aggregate
  ->  Index Scan using wi_big on wi_t
        Index Cond: (big_id <= 200000)
Aggregate
  ->  Seq Scan on wi_t
        Filter: (scatter <= 200000)
```

Two columns holding the same half a million values, the same condition, and two different plans.

The number above them is why. Physical correlation measures how closely the order of a column's values matches the order of the rows on disk; it is one for a column written in ascending order and zero for one shuffled. For the correlated column an index scan reads the table almost sequentially, so it stays cheaper far past the point where the scattered column has given up.

This is the reason that two tables with the same shape and the same query can disagree about the plan, and the reason a measurement on a freshly loaded table can mislead: data loaded in key order is perfectly correlated, and the correlation decays as the table is updated.

## Reason three: the statistics are wrong

```console runnable
$ psql -q -c "drop table if exists wi_s" -c "create table wi_s (id bigserial primary key, status text not null, note text) with (parallel_workers = 0)" -c "insert into wi_s (status, note) select case when g % 100 = 0 then 'pending' else 'done' end, 'n' || g from generate_series(1, 100000) g" -c "create index wi_s_status on wi_s (status)" -c "analyze wi_s" && psql -tAq -c "explain (costs off) select count(note) from wi_s where status = 'pending'" && psql -q -c "insert into wi_s (status, note) select 'pending', 'n' || g from generate_series(1, 400000) g" && psql -tA -F'|' -c "select (select count(*) from wi_s where status = 'pending'), (select reltuples::bigint from pg_class where relname = 'wi_s')" && psql -tAq -c "explain (costs off) select count(note) from wi_s where status = 'pending'" && psql -q -c "analyze wi_s" && psql -tAq -c "explain (costs off) select count(note) from wi_s where status = 'pending'"
Aggregate
  ->  Index Scan using wi_s_status on wi_s
        Index Cond: (status = 'pending'::text)
401000|100000
Aggregate
  ->  Index Scan using wi_s_status on wi_s
        Index Cond: (status = 'pending'::text)
Aggregate
  ->  Seq Scan on wi_s
        Filter: (status = 'pending'::text)
```

A table where one per cent of the rows are pending, and a query that uses the index. Then four hundred thousand more pending rows, which the planner is not told about: the row count it has is still the old one, the plan is unchanged, and it is now an index scan over eighty per cent of the table.

One `ANALYZE` and the plan is a sequential scan.

Nothing about the index changed. The planner's picture of the data changed. This is the most common cause of a plan that is obviously wrong on a table that is written to in bulk, and the first thing to try when a query that was fast yesterday is slow today. Autovacuum runs an analyze on its own schedule, which is why the problem usually goes away without anybody doing anything, and why it comes back on the next bulk load.

## Reason four: the condition is not about the indexed value

```console runnable
$ psql -tAq -c "explain (costs off) select count(note) from wi_t where big_id = 42" && psql -tAq -c "explain (costs off) select count(note) from wi_t where big_id::text = '42'" && psql -tAq -c "explain (costs off) select count(note) from wi_t where big_id = 42.0"
Aggregate
  ->  Index Scan using wi_big on wi_t
        Index Cond: (big_id = 42)
Aggregate
  ->  Seq Scan on wi_t
        Filter: ((big_id)::text = '42'::text)
Aggregate
  ->  Seq Scan on wi_t
        Filter: ((big_id)::numeric = 42.0)
```

Three queries against the same indexed column. The first uses the index.

The second applies a function to the column, so the condition is about the values of that function, which the index does not hold. This is the subject of the expression lesson and the answer is an expression index; what is worth noticing here is how it reads in the plan, as a cast wrapped around the column on the left of the condition.

The third looks like plain equality and is not. The literal is a decimal, so the comparison is between a numeric and the column, and the only way to make that comparison is to convert the column. The cast is written by the server and is easy to miss. A placeholder bound as the wrong type does exactly this, which is why the same query can use the index from a shell and not from an application.

The rule that covers all three: if the left side of the condition in the plan is anything other than the bare indexed column, the index on that column cannot serve it.

```console runnable
$ psql -tAq -c "explain (costs off) select count(note) from wi_t where big_id = id" && psql -tAq -c "explain (costs off) select count(note) from wi_t where cat = 7 and cat_name = 'cat7'"
Aggregate
  ->  Seq Scan on wi_t
        Filter: (big_id = id)
Aggregate
  ->  Bitmap Heap Scan on wi_t
        Recheck Cond: (cat = 7)
        Filter: (cat_name = 'cat7'::text)
        ->  Bitmap Index Scan on wi_cat
              Index Cond: (cat = 7)
```

A condition comparing two columns of the same row cannot be narrowed by an index either. An index tells you where a given value is; it has nothing to say about where two columns are equal, because that is a property of a row and not of a value.

The second plan is the ordinary case of a condition the index serves and one it does not: the indexed column narrows the scan and the other condition is applied afterwards as a filter.

```console runnable
$ psql -tAq -c "explain (costs off) select count(note) from wi_t where cat = 7 or status = 'pending'" && psql -tAq -c "explain (costs off) select count(note) from wi_t where cat = 7 or note = 'n42'"
Aggregate
  ->  Bitmap Heap Scan on wi_t
        Recheck Cond: ((cat = 7) OR (status = 'pending'::text))
        ->  BitmapOr
              ->  Bitmap Index Scan on wi_cat
                    Index Cond: (cat = 7)
              ->  Bitmap Index Scan on wi_status
                    Index Cond: (status = 'pending'::text)
Aggregate
  ->  Seq Scan on wi_t
        Filter: ((cat = 7) OR (note = 'n42'::text))
```

An `OR` is served only if every branch of it can be. With both columns indexed the server scans both indexes and combines the results; with one branch on an unindexed column there is nothing to combine and every row has to be examined.

This is worth knowing because the fix is often to index the other column, and sometimes to write the query as two queries combined with `UNION`.

## Reason five: the table is too small

```console runnable
$ psql -q -c "drop table if exists wi_x" -c "create table wi_x (id int primary key, v text)" -c "insert into wi_x select g, 'v' || g from generate_series(1, 50) g" -c "analyze wi_x" && psql -tAq -c "explain (costs off) select v from wi_x where id = 7" && psql -tAq -c "set enable_seqscan = off" -c "explain (costs off) select v from wi_x where id = 7"
Seq Scan on wi_x
  Filter: (id = 7)
Index Scan using wi_x_pkey on wi_x
  Index Cond: (id = 7)
```

Fifty rows in one page. Reading that page costs one read; using the index costs reading the index page and then the table page. The index is never worth it and never will be, and forcing it shows the plan the planner declined.

An index on a small lookup table is not useless, because the table may grow, and because a unique index on it may be enforcing a constraint. It is simply not going to appear in a plan.

## Reason six: the index it chose is the wrong one

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select id from wi_t where flag order by id limit 10" && psql -q -c "create index wi_flag on wi_t (id) where flag" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select id from wi_t where flag order by id limit 10"
Limit (actual rows=10.00 loops=1)
  ->  Index Scan using wi_t_pkey on wi_t (actual rows=10.00 loops=1)
        Filter: flag
        Rows Removed by Filter: 499900
        Index Searches: 1
Limit (actual rows=10.00 loops=1)
  ->  Index Only Scan using wi_flag on wi_t (actual rows=10.00 loops=1)
        Heap Fetches: 10
        Index Searches: 1
```

This one is not a sequential scan and is worse than one. The query asks for the ten lowest identifiers where the flag is set, and the flag is set on the last hundred rows of half a million. The planner has an index on the identifier that gives the ordering for free, and it expects to walk a little way along it before finding ten matching rows, so it picks that index and avoids the sort.

The measurement says what actually happened: it walked 499,900 rows and discarded every one of them. The estimate was wrong because the planner assumes the rows matching the filter are spread evenly through the index, and they are not.

The second plan is the fix, and it is the partial index from earlier in this module. With an index that contains only the flagged rows in identifier order, the first ten entries are the answer.

A plan whose node is an index scan with a large `Rows Removed by Filter` is this case. It is the one failure in this lesson that a sequential scan would have handled better.

## Reason seven: the cost settings do not match the hardware

```console runnable
$ for r in 4 1.1; do printf 'random_page_cost = %s -> ' "$r"; psql -tAq -c "set random_page_cost = $r" -c "explain (costs off) select count(note) from wi_t where scatter <= 200000" | sed -n '2p' | sed 's/^ *//'; done
random_page_cost = 4 -> ->  Seq Scan on wi_t
random_page_cost = 1.1 -> ->  Index Scan using wi_sc on wi_t
```

The same query with one setting changed. `random_page_cost` is what the planner believes a page read in a random position costs relative to one read in sequence, and its default of four describes a mechanical disk. On storage where a random read costs nearly the same as a sequential one, the true figure is closer to one, and every index plan in the database is being priced too high.

This is the one reason on the list that is worth changing globally, and the only one. Setting it is a statement about the hardware, not about a query.

## Finding the indexes nothing uses

```console runnable
$ psql -q -c "create index wi_note on wi_t (note)" && psql -tA -F'|' -c "select indexrelname, pg_size_pretty(pg_relation_size(indexrelid)), idx_scan from pg_stat_user_indexes where relname = 'wi_t' order by indexrelname" && psql -tA -F'|' -c "select count(*), pg_size_pretty(pg_indexes_size('wi_t')) from pg_stat_user_indexes where relname = 'wi_t'"
wi_big|11 MB|0
wi_cat|3424 kB|0
wi_flag|16 kB|1
wi_note|11 MB|0
wi_sc|11 MB|3
wi_status|3408 kB|0
wi_t_pkey|11 MB|1
7|50 MB
```

The counter in the last column is the number of times each index has been scanned since the statistics were reset. Four of the seven indexes on this table have never been used, because the lesson created them to be measured and most of its queries were planned rather than executed.

On a real database this is the query to run before deleting an index. A count of zero after a representative period means nothing has needed it, and the index is costing space and write time for nothing. Two cautions: the counter is per database and resets when the statistics are reset, and an index enforcing a unique constraint can show zero and still be doing its job.

## MySQL

```console runnable
$ mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; drop table if exists wi_m; create table wi_m (id bigint auto_increment primary key, cat int not null, code varchar(32) not null, status varchar(16) not null, note varchar(32) not null, key wi_m_cat (cat), key wi_m_code (code), key wi_m_status (status)) engine = innodb; insert into wi_m (cat, code, status, note) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select (n % 100) + 1, concat('', n), case when n % 100 = 0 then 'pending' else 'done' end, concat('n', n) from s; analyze table wi_m" > /dev/null && mysql learner -N -B -e "select count(*), count(distinct code) from wi_m" && mysql learner -B -e "explain select count(note) from wi_m where cat = 7" | cut -f5,6,7 && mysql learner -B -e "explain select count(note) from wi_m where status = 'done'" | cut -f5,6,7
200000	200000
type	possible_keys	key
ref	wi_m_cat	wi_m_cat
type	possible_keys	key
ref	wi_m_status	wi_m_status
```

Two columns of a MySQL plan matter here. `possible_keys` is what the optimiser considered and `key` is what it chose, and the interesting case is always a key that appears in the first and not the second.

Both of these were chosen, including the one matching ninety-nine per cent of the rows, which is a reminder that the optimisers do not draw the line in the same place.

```console runnable
$ mysql learner -B -e "explain select count(note) from wi_m where code = '42'" | cut -f5,6,7 ; mysql learner -B -e "explain select count(note) from wi_m where code = 42" | cut -f5,6,7 ; mysql learner -N -B -e "select count(*) from wi_m where code = 42" 2>&1 | head -3
type	possible_keys	key
ref	wi_m_code	wi_m_code
type	possible_keys	key
ALL	wi_m_code	NULL
1
```

The same column compared with a string and with a number. The second plan has the index in `possible_keys` and nothing in `key`, which is the clearest statement a plan can make: the index was available and was not used.

The reason is the comparison rule. A string column compared with a number is converted to a number, both sides, every row, and the index on the string column is ordered by string. This is the classic MySQL performance bug, it is produced by a weakly typed parameter rather than by anything in the schema, and the query still returns the right answer, which is why it survives review.

```console runnable
$ mysql learner -B -e "explain select count(note) from wi_m force index (wi_m_status) where status = 'done'" | cut -f5,6,7 ; mysql learner -B -e "explain select count(note) from wi_m ignore index (wi_m_cat) where cat = 7" | cut -f5,6,7
type	possible_keys	key
ref	wi_m_status	wi_m_status
type	possible_keys	key
ALL	NULL	NULL
```

MySQL will also take instructions. `FORCE INDEX` tells it to use a named index if it can, and `IGNORE INDEX` removes one from consideration, which is how you get the comparison that `enable_seqscan` gives in PostgreSQL.

Index hints are a last resort for the same reason as any hint: they are a decision frozen into the query, and the data they were right about will change.

## SQLite

```console runnable
$ mkdir -p /home/learner/lab/wi-lab && cd /home/learner/lab/wi-lab && rm -f wi.db && sqlite3 wi.db "create table ws_t (id integer primary key, cat int not null, status text not null, note text not null)" "insert into ws_t (cat, status, note) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select (n % 100) + 1, case when n % 100 = 0 then 'pending' else 'done' end, 'n' || n from s" "create index ws_cat on ws_t (cat)" "create index ws_status on ws_t (status)" && sqlite3 wi.db "explain query plan select count(note) from ws_t where cat = 7" && sqlite3 wi.db "explain query plan select count(note) from ws_t where status = 'done'" && sqlite3 wi.db "explain query plan select count(note) from ws_t where +cat = 7"
QUERY PLAN
`--SEARCH ws_t USING INDEX ws_cat (cat=?)
QUERY PLAN
`--SEARCH ws_t USING INDEX ws_status (status=?)
QUERY PLAN
`--SCAN ws_t
```

SQLite with no statistics at all uses an index for both conditions, including the one matching half the table. Its planner is much simpler than the other two, and in the absence of information it assumes an index is worth using.

The third plan is its index hint, and it is the opposite of MySQL's: a plus sign in front of a column name in the condition makes the term unusable as an index term, which is how you tell SQLite not to use an index without dropping it.

```console runnable
$ cd /home/learner/lab/wi-lab && sqlite3 wi.db "analyze" && sqlite3 wi.db "select tbl, idx, stat from sqlite_stat1 order by idx" && sqlite3 wi.db "explain query plan select count(note) from ws_t where status = 'done'" && sqlite3 wi.db "explain query plan select count(note) from ws_t where cat = 7"
ws_t|ws_cat|200000 2000
ws_t|ws_status|200000 100000
QUERY PLAN
`--SEARCH ws_t USING INDEX ws_status (status=?)
QUERY PLAN
`--SEARCH ws_t USING INDEX ws_cat (cat=?)
```

After an analyze there is one row per index in a table of statistics, holding the number of rows and the average number matching one value of the key. The second index says a hundred thousand rows per value, so SQLite knows the condition matches half the table.

It uses the index anyway. The cost model is simple enough that the scattered reads an index scan implies are not priced the way PostgreSQL prices them, and the conclusion to draw is about SQLite rather than about indexes: it is a library reading a local file, where the difference between a random read and a sequential one is much smaller than it is for a server with a disk.

## What to take from this

An index is ignored when a sequential scan is cheaper, which happens past some fraction of the table. Where that fraction falls depends on the data, not on a rule of thumb.

It falls much later for a column whose order matches the physical order of the rows. Correlation is in `pg_stats` and is the reason the same query on the same shape of data can get two plans.

Statistics that are out of date give the planner the wrong row count, and the plan that follows is wrong. `ANALYZE` is the first thing to try.

A condition applying anything to the indexed column is not a condition on the indexed value: a function, a cast written by the server because the literal has another type, or a comparison with another column.

An `OR` needs every branch to be indexable.

A small table is read in one go whatever indexes exist.

A plan can also use the wrong index: an index scan with a large `Rows Removed by Filter` is a planner expecting matches to be spread evenly when they are not.

`random_page_cost` prices index plans against sequential ones and its default assumes a mechanical disk.

`pg_stat_user_indexes` says how many times each index has been scanned, which is how you find the ones nothing needs.

MySQL shows a considered-but-unused index as a key in `possible_keys` and nothing in `key`, most often from comparing a string column with a number. SQLite will use an index for a condition matching half the table, and a plus sign in front of a column is how you stop it.

```quiz
id: wi-fraction
question: An index is used for a condition matching 1,000 rows and not for one matching 200,000 of the same table. Why?
options:
  - text: "Past some fraction of the table, reading every page in order is cheaper than visiting scattered rows through the index"
    correct: true
    explain: "Where that fraction falls depends on the data."
  - text: "The index cannot return more than a few thousand rows"
    explain: "There is no such limit."
  - text: "The wider range makes the condition non-sargable"
    explain: "Both are range conditions the index can serve; only the cost differs."
  - text: "The statistics are stale"
    explain: "They may be, but this behaviour is what correct statistics produce."
```

```quiz
id: wi-correlation
question: Two columns hold the same values, one in insertion order and one shuffled. The same range condition uses the index on the first and not the second. What explains it?
options:
  - text: "Physical correlation: the index scan on the ordered column reads the table almost sequentially, so it stays cheap much longer"
    correct: true
    explain: "`pg_stats.correlation` is one for the ordered column and about zero for the other."
  - text: "The shuffled column has more distinct values"
    explain: "Both hold the same set of values."
  - text: "The index on the shuffled column is larger"
    explain: "They are the same size."
  - text: "The shuffled column was analysed later"
    explain: "Both were analysed in the same pass."
```

```quiz
id: wi-stale
question: A bulk load adds four hundred thousand rows matching a condition that used to match one per cent. The plan does not change. Why?
options:
  - text: "The planner is still using the statistics from before the load, so it thinks the condition is still selective"
    correct: true
    explain: "An analyze corrects it, and autovacuum eventually runs one."
  - text: "Plans are cached per table and must be invalidated"
    explain: "Each statement is planned afresh."
  - text: "The index needs rebuilding after a bulk load"
    explain: "The index is current; the statistics are not."
  - text: "The new rows are not visible to the planner until a vacuum"
    explain: "They are visible to queries immediately; only the summary is out of date."
```

```quiz
id: wi-cast
question: A condition comparing an indexed bigint column with the literal 42.0 gets a sequential scan. What happened?
options:
  - text: "The literal is numeric, so the server casts the column to numeric and the condition is no longer about the indexed value"
    correct: true
    explain: "The plan shows the cast wrapped around the column."
  - text: "Decimal literals are not supported in conditions"
    explain: "The query runs correctly; only the plan is poor."
  - text: "The index is on the wrong type and should be rebuilt"
    explain: "The index matches the column; the query does not."
  - text: "The planner rounds the literal and gives up"
    explain: "Nothing is rounded."
```

```quiz
id: wi-two-columns
question: Why can an index not serve a condition comparing two columns of the same row, when both are indexed?
options:
  - text: "An index locates a given value; whether two columns of a row are equal is a property of the row, not of a value"
    correct: true
    explain: "There is no value to look up."
  - text: "Only one index can be used per query"
    explain: "Several can, as the OR case shows."
  - text: "It can, through a bitmap intersection"
    explain: "An intersection combines two conditions on known values."
  - text: "Because the columns have different types"
    explain: "The same is true when they match."
```

```quiz
id: wi-or
question: A condition on `a` or `b` gets a sequential scan although `a` is indexed. What is missing?
options:
  - text: "An index on `b`, because every branch of an OR has to be indexable for any of it to be"
    correct: true
    explain: "With both indexed the server combines two index scans with a bitmap OR."
  - text: "A composite index on `(a, b)`"
    explain: "A composite index serves conditions combined with AND, not OR."
  - text: "Nothing; OR conditions never use indexes"
    explain: "They do, when both branches can be."
  - text: "An ANALYZE"
    explain: "No row count would make an unindexable branch indexable."
```

```quiz
id: wi-wrong-index
question: A plan shows an index scan whose rows removed by filter line reads 499900. What is going on?
options:
  - text: "The planner used an index for the ordering and expected to find matching rows early, but they are all at the far end"
    correct: true
    explain: "A partial index on the filtered condition is the usual fix."
  - text: "The index is corrupt and the rows were rechecked"
    explain: "The filter is the query's own condition."
  - text: "The statistics overestimated the number of matches"
    explain: "The problem is where the matches are, not how many."
  - text: "The scan is reading an index that no longer matches the table"
    explain: "The plan is legitimate; its assumption about distribution is wrong."
```

```quiz
id: wi-rpc
question: What does `random_page_cost` say?
options:
  - text: "What a page read in a random position costs relative to one read in sequence, which prices every index plan"
    correct: true
    explain: "Its default of four describes a mechanical disk; on flash storage the true figure is closer to one."
  - text: "How many pages a random query is allowed to read"
    explain: "It is a cost factor, not a limit."
  - text: "The cost of a page that is not in the cache"
    explain: "That is what `effective_cache_size` informs, differently."
  - text: "How likely a page read is to be random"
    explain: "It is a price, not a probability."
```

```quiz
id: wi-unused
question: How do you find an index nothing uses?
options:
  - text: "`pg_stat_user_indexes.idx_scan`, read after a representative period, remembering that a unique constraint's index can show zero and still be working"
    correct: true
    explain: "The counter resets when the statistics are reset."
  - text: "Check which indexes appear in recent plans"
    explain: "Workable for one query and not for a database."
  - text: "Compare the index size with the table size"
    explain: "Size says nothing about use."
  - text: "`pg_stats`, which lists the indexes queries consulted"
    explain: "That view holds column statistics."
```

```mistakes
- mistake: "Assuming an unused index means the planner is wrong"
  why: "The index was created for that query and the query is not using it."
  fix: "Turn off sequential scans and measure the plan it declined. Most of the time it read more pages."
- mistake: "Testing a query on a freshly loaded table"
  why: "It is the easiest table to build."
  fix: "A freshly loaded table is perfectly correlated, so index plans look better on it than they will in production."
- mistake: "Adding an index when the problem is stale statistics"
  why: "The plan is bad and adding an index is the reflex."
  fix: "Run an analyze first. A plan that corrects itself afterwards never needed the index."
- mistake: "Comparing a string column with a number"
  why: "The query returns the right answer."
  fix: "In MySQL it disables the index and converts every row. Bind the parameter as the column's type."
- mistake: "Writing a condition around the column rather than on it"
  why: "A cast or a function reads naturally in the query."
  fix: "If the plan shows anything wrapped around the column, the index on the column cannot serve it."
- mistake: "Leaving `enable_seqscan` off after a diagnosis"
  why: "The plan looked better with it off."
  fix: "It is a diagnostic. It prices one plan out of reach and distorts every other query in the session."
- mistake: "Reading an index scan as good news"
  why: "An index appears in the plan, which is what you were after."
  fix: "Check `Rows Removed by Filter`. An index used for the ordering can read the whole table."
- mistake: "Setting `random_page_cost` per query"
  why: "It flips the plan you are looking at."
  fix: "It describes the hardware. Set it once for the server, or not at all."
- mistake: "Dropping an index because `idx_scan` is zero"
  why: "The counter is exactly what the question asks for."
  fix: "Check the period it covers and whether the index backs a constraint, and check every database if the index is on a shared schema."
- mistake: "Expecting the three engines to draw the line in the same place"
  why: "They all cost index scans against table scans."
  fix: "SQLite uses an index for half a table and PostgreSQL does not, because the cost of a random read differs enormously between a local file and a server."
```

## Practice

```task
id: wi-where-the-line-falls
title: "Where the line falls"
goal: |
  Find the point at which the planner stops using an index, and show that the point depends on the physical order of the rows.

  Work in `/home/learner/lab/wi-lab/one`. Create a table `xw_a` with a `bigserial` primary key `id`, an `int` column `ordered`, an `int` column `scattered` and a `text` column `note`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where `ordered` is the counter, `scattered` is the counter times 7919 modulo 200,000, and the note is the letter n and the counter. Index both columns and analyze the table.

  Take every plan with `explain (costs off)` through `psql -tAq`, select `count(note)` so the table has to be read, and strip the leading spaces and arrow from each line you keep.

  Write these four files:

  - `flip.txt`, two lines: the scan node for `scattered <= 2000`, then for `scattered <= 100000`.
  - `corr.txt`, one line: for the two columns in name order, the words `in order` if the absolute value of the column's correlation in `pg_stats` is above 0.9 and `scattered` otherwise, joined with a bar.
  - `same.txt`, the scan node for `ordered <= 100000`.
  - `force.txt`, the fourth line of the plan for `scattered <= 100000` with `enable_seqscan` set to off.
folder: /home/learner/lab/wi-lab/one
setup: |
  mkdir -p /home/learner/lab/wi-lab/one
  rm -f /home/learner/lab/wi-lab/one/flip.txt /home/learner/lab/wi-lab/one/corr.txt /home/learner/lab/wi-lab/one/same.txt /home/learner/lab/wi-lab/one/force.txt
  psql -q -c "drop table if exists xw_a" 2>/dev/null
  true
hints:
  - "The counter times 7919 overflows an integer, so multiply as a bigint and cast the result back."
  - "`sed 's/^ *//; s/^-> *//'` leaves the node name on its own."
  - "`string_agg` with a `case` expression gives the one line the second file wants."
checks:
  - name: "a narrow range uses the index and a wide one does not"
    run: tr '\n' ' ' < /home/learner/lab/wi-lab/one/flip.txt
    expect: "Bitmap Heap Scan on xw_a Seq Scan on xw_a"
  - name: "one column is in physical order and the other is not"
    run: cat /home/learner/lab/wi-lab/one/corr.txt
    expect: "in order|scattered"
  - name: "the same fraction of the ordered column keeps its index"
    run: cat /home/learner/lab/wi-lab/one/same.txt
    expect: "Index Scan using xw_a_o on xw_a"
  - name: "the rejected plan is available and uses the index"
    run: cat /home/learner/lab/wi-lab/one/force.txt
    expect: "Bitmap Index Scan on xw_a_s"
solution: |
  mkdir -p /home/learner/lab/wi-lab/one
  cd /home/learner/lab/wi-lab/one
  psql -q -c "create table xw_a (id bigserial primary key, ordered int not null, scattered int not null, note text not null) with (parallel_workers = 0)" -c "insert into xw_a (ordered, scattered, note) select g, ((g::bigint * 7919) % 200000)::int, 'n' || g from generate_series(1, 200000) g" -c "create index xw_a_o on xw_a (ordered)" -c "create index xw_a_s on xw_a (scattered)" -c "analyze xw_a"
  psql -tAq -c "explain (costs off) select count(note) from xw_a where scattered <= 2000" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > flip.txt
  psql -tAq -c "explain (costs off) select count(note) from xw_a where scattered <= 100000" | sed -n '2p' | sed 's/^ *//; s/^-> *//' >> flip.txt
  psql -tA -F'|' -c "select string_agg(case when abs(correlation) > 0.9 then 'in order' else 'scattered' end, '|' order by attname) from pg_stats where tablename = 'xw_a' and attname in ('ordered', 'scattered')" > corr.txt
  psql -tAq -c "explain (costs off) select count(note) from xw_a where ordered <= 100000" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > same.txt
  psql -tAq -c "set enable_seqscan = off" -c "explain (costs off) select count(note) from xw_a where scattered <= 100000" | sed -n '4p' | sed 's/^ *//; s/^-> *//' > force.txt
  cat flip.txt corr.txt same.txt force.txt
```

```task
id: wi-conditions-and-statistics
title: "Four conditions, two statistics and a small table"
goal: |
  Reproduce the reasons that have nothing to do with how many rows match.

  Work in `/home/learner/lab/wi-lab/two`. Take every plan with `explain (costs off)` through `psql -tAq`, select `count(note)` where the table has one, and strip the leading spaces and arrow.

  Create `xw_b` with a `bigserial` primary key `id`, a `bigint` column `big_id` and a `text` column `note`, 200,000 rows numbered from one with the note being the letter n and the counter, an index `xw_b_b` on the identifier column, and statistics. Write `conds.txt`, three lines: the scan node for `big_id = 42`, for `big_id::text = '42'`, and for `big_id = id`.

  Write `or.txt`, two lines: the scan node for `big_id = 42 or note = 'n7'`, then the same after creating an index `xw_b_n` on the note and re-analysing.

  Create `xw_c` with a `bigserial` primary key `id`, a `text` column `status` and a `text` column `note`, fill it with 100,000 rows of which every hundredth is pending and the rest are done, index the status and analyze. Then insert 400,000 more pending rows and write `stale.txt`, two lines: the scan node for a count of the pending rows before analysing again, and after.

  Create `xw_s` with an `int primary key` `id` and a `text` column `v`, 40 rows, analysed. Write `small.txt`, two lines: the first line of the plan for selecting `v` where the id is 7, and the same with `enable_seqscan` set to off.
folder: /home/learner/lab/wi-lab/two
setup: |
  mkdir -p /home/learner/lab/wi-lab/two
  rm -f /home/learner/lab/wi-lab/two/conds.txt /home/learner/lab/wi-lab/two/or.txt /home/learner/lab/wi-lab/two/stale.txt /home/learner/lab/wi-lab/two/small.txt
  psql -q -c "drop table if exists xw_b" -c "drop table if exists xw_c" -c "drop table if exists xw_s" 2>/dev/null
  true
hints:
  - "Write the first line of `or.txt` before creating the second index and the second line after."
  - "The stale plan has to be taken before the analyze, so order those three commands carefully."
  - "The small table's plan has no aggregate above it, so the node is on the first line."
checks:
  - name: "only the bare column is a condition the index serves"
    run: tr '\n' ' ' < /home/learner/lab/wi-lab/two/conds.txt
    expect: "Index Scan using xw_b_b on xw_b Seq Scan on xw_b Seq Scan on xw_b"
  - name: "an OR needs every branch indexed"
    run: tr '\n' ' ' < /home/learner/lab/wi-lab/two/or.txt
    expect: "Seq Scan on xw_b Bitmap Heap Scan on xw_b"
  - name: "stale statistics keep a plan that the row count no longer justifies"
    run: tr '\n' ' ' < /home/learner/lab/wi-lab/two/stale.txt
    expect: "Index Scan using xw_c_s on xw_c Seq Scan on xw_c"
  - name: "a small table is read whole whatever indexes exist"
    run: tr '\n' ' ' < /home/learner/lab/wi-lab/two/small.txt
    expect: "Seq Scan on xw_s Index Scan using xw_s_pkey on xw_s"
solution: |
  mkdir -p /home/learner/lab/wi-lab/two
  cd /home/learner/lab/wi-lab/two
  psql -q -c "create table xw_b (id bigserial primary key, big_id bigint not null, note text not null) with (parallel_workers = 0)" -c "insert into xw_b (big_id, note) select g, 'n' || g from generate_series(1, 200000) g" -c "create index xw_b_b on xw_b (big_id)" -c "analyze xw_b"
  psql -tAq -c "explain (costs off) select count(note) from xw_b where big_id = 42" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > conds.txt
  psql -tAq -c "explain (costs off) select count(note) from xw_b where big_id::text = '42'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' >> conds.txt
  psql -tAq -c "explain (costs off) select count(note) from xw_b where big_id = id" | sed -n '2p' | sed 's/^ *//; s/^-> *//' >> conds.txt
  psql -tAq -c "explain (costs off) select count(note) from xw_b where big_id = 42 or note = 'n7'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > or.txt
  psql -q -c "create index xw_b_n on xw_b (note)" -c "analyze xw_b"
  psql -tAq -c "explain (costs off) select count(note) from xw_b where big_id = 42 or note = 'n7'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' >> or.txt
  psql -q -c "create table xw_c (id bigserial primary key, status text not null, note text not null) with (parallel_workers = 0)" -c "insert into xw_c (status, note) select case when g % 100 = 0 then 'pending' else 'done' end, 'n' || g from generate_series(1, 100000) g" -c "create index xw_c_s on xw_c (status)" -c "analyze xw_c"
  psql -q -c "insert into xw_c (status, note) select 'pending', 'n' || g from generate_series(1, 400000) g"
  psql -tAq -c "explain (costs off) select count(note) from xw_c where status = 'pending'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > stale.txt
  psql -q -c "analyze xw_c"
  psql -tAq -c "explain (costs off) select count(note) from xw_c where status = 'pending'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' >> stale.txt
  psql -q -c "create table xw_s (id int primary key, v text)" -c "insert into xw_s select g, 'v' || g from generate_series(1, 40) g" -c "analyze xw_s"
  psql -tAq -c "explain (costs off) select v from xw_s where id = 7" | sed -n '1p' | sed 's/^ *//' > small.txt
  psql -tAq -c "set enable_seqscan = off" -c "explain (costs off) select v from xw_s where id = 7" | sed -n '1p' | sed 's/^ *//' >> small.txt
  cat conds.txt or.txt stale.txt small.txt
```

```task
id: wi-counters-and-hints
title: "The counter, the type mismatch and the hint"
goal: |
  Find an index nothing has used, reproduce the commonest MySQL cause, and tell SQLite not to use an index.

  Work in `/home/learner/lab/wi-lab/three`.

  In PostgreSQL, create `xw_d` with a `bigserial` primary key `id` and a `text` column `tag`, 10,000 rows whose tag is the letter t and the counter, an index `xw_d_u` on the tag, and statistics. Write `idx.txt`, two lines: the index's scan counter from `pg_stat_user_indexes`, then the same counter after running a query that counts the rows whose tag is `t42`.

  In MySQL, create `xw_m` with a `bigint auto_increment` primary key `id`, a `varchar(32)` column `code` that is not null, a `varchar(32)` column `note` that is not null, and an index `xw_m_code` on the code, engine InnoDB. Fill it with 100,000 rows whose code is the counter as a string and whose note is the letter n and the counter, and analyze it. Write `my.txt`, two lines: the access type and the chosen key, separated by a bar, for a count of the rows whose code is the string `42`, then for the rows whose code is the number 42. Write `ign.txt`, the same two fields for the first of those queries with `ignore index (xw_m_code)`.

  In SQLite, in a database `xw.db`, create `xs_w` with an `integer primary key` `id`, an `int` column `cat` that is not null and a `text` column `note` that is not null, 100,000 rows where the category is the counter modulo 100 plus one, and an index `xs_w_cat` on the category. Write `sq.txt`, two lines: the last line of the plan for counting the notes where the category is 7, then for the same condition written with a plus sign in front of the column, with everything up to and including the dashes removed from each.
folder: /home/learner/lab/wi-lab/three
setup: |
  mkdir -p /home/learner/lab/wi-lab/three
  rm -f /home/learner/lab/wi-lab/three/idx.txt /home/learner/lab/wi-lab/three/my.txt /home/learner/lab/wi-lab/three/ign.txt /home/learner/lab/wi-lab/three/sq.txt /home/learner/lab/wi-lab/three/xw.db
  psql -q -c "drop table if exists xw_d" 2>/dev/null
  mysql learner -N -B -e "drop table if exists xw_m" 2>/dev/null
  true
hints:
  - "The counter only moves when a query runs, so an `explain` leaves it where it was."
  - "The MySQL plan's access type is the fifth column and the chosen key is the seventh."
  - "A recursive insert of 100,000 rows needs `cte_max_recursion_depth` raised in the same session."
checks:
  - name: "the counter moves only when a query runs"
    run: tr '\n' ' ' < /home/learner/lab/wi-lab/three/idx.txt
    expect: "0 1"
  - name: "a string column compared with a number loses its index"
    run: tr '\n' ' ' < /home/learner/lab/wi-lab/three/my.txt
    expect: "ref|xw_m_code ALL|NULL"
  - name: "ignoring the index gives the plan the optimiser declined"
    run: cat /home/learner/lab/wi-lab/three/ign.txt
    expect: "ALL|NULL"
  - name: "a plus sign stops SQLite using the index"
    run: tr '\n' ' ' < /home/learner/lab/wi-lab/three/sq.txt
    expect: "SEARCH xs_w USING INDEX xs_w_cat (cat=?) SCAN xs_w"
solution: |
  mkdir -p /home/learner/lab/wi-lab/three
  cd /home/learner/lab/wi-lab/three
  psql -q -c "create table xw_d (id bigserial primary key, tag text not null)" -c "insert into xw_d (tag) select 't' || g from generate_series(1, 10000) g" -c "create index xw_d_u on xw_d (tag)" -c "analyze xw_d"
  psql -tA -c "select idx_scan from pg_stat_user_indexes where indexrelname = 'xw_d_u'" > idx.txt
  psql -tA -c "select count(*) from xw_d where tag = 't42'" > /dev/null
  psql -tA -c "select idx_scan from pg_stat_user_indexes where indexrelname = 'xw_d_u'" >> idx.txt
  mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table xw_m (id bigint auto_increment primary key, code varchar(32) not null, note varchar(32) not null, key xw_m_code (code)) engine = innodb; insert into xw_m (code, note) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select concat('', n), concat('n', n) from s; analyze table xw_m" > /dev/null
  mysql learner -B -e "explain select count(note) from xw_m where code = '42'" | tail -1 | cut -f5,7 | tr '\t' '|' > my.txt
  mysql learner -B -e "explain select count(note) from xw_m where code = 42" | tail -1 | cut -f5,7 | tr '\t' '|' >> my.txt
  mysql learner -B -e "explain select count(note) from xw_m ignore index (xw_m_code) where code = '42'" | tail -1 | cut -f5,7 | tr '\t' '|' > ign.txt
  sqlite3 xw.db "create table xs_w (id integer primary key, cat int not null, note text not null)" "insert into xs_w (cat, note) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select (n % 100) + 1, 'n' || n from s" "create index xs_w_cat on xs_w (cat)"
  sqlite3 xw.db "explain query plan select count(note) from xs_w where cat = 7" | tail -1 | sed 's/^.*--//' > sq.txt
  sqlite3 xw.db "explain query plan select count(note) from xs_w where +cat = 7" | tail -1 | sed 's/^.*--//' >> sq.txt
  cat idx.txt my.txt ign.txt sq.txt
```
