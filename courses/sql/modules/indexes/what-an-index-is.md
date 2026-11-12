---
id: what-an-index-is
title: "What an index is"
summary: "A million rows and one question. Without an index the server reads all nine thousand pages of the table and throws away 999,999 rows to find one. With an index it reads four pages. This lesson builds the index, takes it apart page by page to show why four, and then shows the three cases where the planner looks at the index you built and walks past it."
minutes: 50
objectives:
  - Measure the same lookup with and without an index on a million rows
  - Read the pages a query touched out of a plan
  - Describe a B-tree as levels, fanout and leaf entries, from the catalog
  - Explain why a three level tree finds one row among a million in four page reads
  - Name what an index costs in space and on every write
  - Recognise three queries that will not use the index you just built
sources:
  - title: "PostgreSQL indexes"
    url: https://www.postgresql.org/docs/18/indexes-intro.html
  - title: "PostgreSQL CREATE INDEX"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
resources:
  - kind: reference
    title: "PostgreSQL pageinspect B-tree functions"
    url: https://www.postgresql.org/docs/18/pageinspect.html#PAGEINSPECT-B-TREE-FUNCS
  - kind: reference
    title: "MySQL EXPLAIN output format"
    url: https://dev.mysql.com/doc/refman/8.4/en/explain-output.html
  - kind: reference
    title: "SQLite query planner"
    url: https://www.sqlite.org/queryplanner.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Everything in this module is one idea with ten variations, and the idea is worth stating before the first command. A table is a heap of rows in no order. A question like which row has this email has exactly one honest answer when the rows are in no order, which is to look at all of them.

An index is a second structure, kept beside the table and updated by the server whenever the table changes, whose only purpose is to turn that question into a small number of page reads. It is not a cache, not a hint and not a setting. It is a copy of one column, sorted, with a pointer back to the row.

This lesson measures the difference on a million rows, then takes the index apart to show where the speed comes from, and finishes with the three queries that will not use it. One thing is turned off on the table throughout so the plans stay readable, which is the server's ability to split a scan over several processes; that is [[explain-and-the-planner]] material and it would put two extra lines on every plan here.

```console runnable
$ mkdir -p /home/learner/lab/ix-lab && cd /home/learner/lab/ix-lab && psql -q -c "drop table if exists ix_t" -c "create table ix_t (id bigserial primary key, email text not null, status text not null, created timestamptz not null) with (parallel_workers = 0)" -c "insert into ix_t (email, status, created) select 'user' || g || '@example.test', case when g % 100 = 0 then 'cancelled' else 'active' end, timestamptz '2025-01-01' + (g || ' seconds')::interval from generate_series(1, 1000000) g" -c "vacuum analyze ix_t" && psql -tA -F'|' -c "select (select count(*) from ix_t), pg_size_pretty(pg_table_size('ix_t')), (select relpages from pg_class where relname = 'ix_t')"
1000000|73 MB|9346
```

A million rows, seventy-three megabytes, nine thousand three hundred and forty-six pages. A page is eight kilobytes, so the server stores about a hundred and seven rows per page.

## One question, and what it costs to answer

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select id, status from ix_t where email = 'user500000@example.test'"
Seq Scan on ix_t (actual rows=1.00 loops=1)
  Filter: (email = 'user500000@example.test'::text)
  Rows Removed by Filter: 999999
```

Read that plan from the inside out, because every plan in this course is read that way. There is one node. It is a sequential scan, which means start at the first page and keep going. It returned one row and threw away 999,999, which is the line that matters.

The server did not know the row was unique. It did not know the row was in page four thousand. It had no way to know anything about where a value is, because nothing in a heap is ordered, so it looked at every row and tested each one against the condition.

## What that actually cost

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers) select id, status from ix_t where email = 'user500000@example.test'"
Seq Scan on ix_t (actual rows=1.00 loops=1)
  Filter: (email = 'user500000@example.test'::text)
  Rows Removed by Filter: 999999
  Buffers: shared hit=9346
Planning:
  Buffers: shared hit=70
```

The same query with the page counter switched on. Nine thousand three hundred and forty-six buffers, which is exactly the page count of the table, and the word hit means every one of them was already in memory. On a table too large for memory those would be reads from disk instead, and the number would be the same.

That is the honest unit for the rest of this module. Not seconds, which depend on what else the machine is doing, but pages touched, which depend only on the plan. A query that touches nine thousand pages to return one row is doing nine thousand times the necessary work, and it will do a hundred thousand times the necessary work when the table is a hundred times bigger.

## The index

```console runnable
$ psql -q -c "create index ix_t_email on ix_t (email)" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('ix_t_email')), (select relpages from pg_class where relname = 'ix_t_email')"
39 MB|4961
```

One statement, and thirty-nine megabytes. That is the first thing to notice about indexes and the thing most often forgotten when people add their fifth one: the index is a real structure on disk, here a bit over half the size of the table it indexes, because it holds a copy of every email and a pointer to every row.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select id, status from ix_t where email = 'user500000@example.test'" > /dev/null && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers) select id, status from ix_t where email = 'user500000@example.test'"
Index Scan using ix_t_email on ix_t (actual rows=1.00 loops=1)
  Index Cond: (email = 'user500000@example.test'::text)
  Index Searches: 1
  Buffers: shared hit=4
Planning:
  Buffers: shared hit=92
```

Four pages. Same question, same answer, same server, and the work went from 9,346 pages to 4.

Three other things changed in that plan. The node is an index scan rather than a sequential scan, and it names the index it used. The condition moved from a filter to an index condition, which is the difference between testing rows after reading them and using the condition to decide what to read at all. And there is no line about rows removed, because no row was read and rejected; the server went to the one row that matched.

## What the index actually is

The number four is not arbitrary and it is not magic. It is the height of a tree plus one, and this server will show you the tree.

```console runnable
$ psql -q -c "drop extension if exists pageinspect" 2>/dev/null; psql -q -c "create extension pageinspect" && psql -tA -F'|' -c "select level + 1, root, fastroot from bt_metap('ix_t_email')"
3|164|164
```

Three levels. The root page is page 164 of the index.

A B-tree is a sorted structure where every page holds many entries and every entry on a non-leaf page points at a page one level down. The server starts at the root, finds which child page covers the value it is looking for, reads that page, repeats, and the page at the bottom holds the actual entries. Three levels means three page reads to arrive at the entry, plus one more to fetch the row from the table, which is the four.

```console runnable
$ psql -tA -F'|' -c "select type, live_items, avg_item_size, free_size from bt_page_stats('ix_t_email', (select root from bt_metap('ix_t_email'))::int)" && psql -tA -F'|' -c "select type, live_items, avg_item_size, free_size from bt_page_stats('ix_t_email', 1)"
r|32|31|7020
l|204|32|796
```

The root page holds thirty-two entries, one per child, and is nearly empty at seven kilobytes free. A leaf page holds two hundred and four entries of about thirty-two bytes each, and is nearly full.

That is the whole mechanism. Two hundred entries per leaf, thirty-two children per internal page: the number of rows a tree of a given height can hold grows by a factor of a few hundred per level, which is why the height barely moves as tables grow. Three levels is enough for this million rows; it would be enough for a hundred million.

```console runnable
$ psql -tA -F'|' -c "select type, count(*), sum(live_items) from bt_multi_page_stats('ix_t_email', 1, (select relpages - 1 from pg_class where relname = 'ix_t_email')::int) group by type order by type"
i|32|4958
l|4927|1004926
r|1|32
```

The same index counted by page type. One root, thirty-two internal pages, four thousand nine hundred and twenty-seven leaves holding 1,004,926 entries between them. There are more entries than rows because a few leaves have been split and hold their high key as well, which is bookkeeping rather than data.

The shape is worth remembering as a sentence: nearly all of an index is leaves, and the handful of pages above them is what turns a million-row lookup into three reads.

## The same column, a different operator

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers) select count(*) from ix_t where email like 'user5000%'" > /dev/null && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers) select count(*) from ix_t where email like 'user5000%'"
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=9346
  ->  Seq Scan on ix_t (actual rows=111.00 loops=1)
        Filter: (email ~~ 'user5000%'::text)
        Rows Removed by Filter: 999889
        Buffers: shared hit=9346
Planning:
  Buffers: shared hit=87
```

The index is on email. The condition is on email. The plan is a sequential scan over all 9,346 pages again.

An index serves a set of operators and no others. A B-tree on a text column in this database's collation can answer equality and range questions about whole values; it cannot answer a question about what a value starts with, because in a locale-aware collation the sort order of the index is not the order a prefix comparison would need. There is a way to make this exact query use an index and it is in [[the-other-index-types]]. The point here is smaller and more important: having an index on the column in the query is not the same as having an index the query can use.

## An index the planner looks at and walks past

```console runnable
$ psql -q -c "create index ix_t_status on ix_t (status)" -c "analyze ix_t" && psql -tAq -c "explain (costs off) select id from ix_t where status = 'active'"
Seq Scan on ix_t
  Filter: (status = 'active'::text)
```

A second index, this time on status, and a query that filters on status. Sequential scan.

Nothing is broken. The value active matches 990,000 of the million rows, and reading 990,000 rows through an index means reading the index entry and then jumping to the row it points at, nine hundred and ninety thousand times, in whatever order the index happens to be in. That is far more work than reading the table from end to end. The planner knows this because it has statistics about how common each value is, and it chose correctly.

```console runnable
$ psql -tAq -c "explain (costs off) select id from ix_t where status = 'cancelled'"
Index Scan using ix_t_status on ix_t
  Index Cond: (status = 'cancelled'::text)
```

The same index, the same column, a rarer value, and now it is used. The index did not change and the query did not change in shape. What changed is how many rows match, and that is the single most common reason a newly created index is quietly ignored.

The rule to carry forward is that an index earns its keep when it eliminates most of the table, and a condition that keeps most of the table is better served by reading the table. [[query-tuning]] is where this gets measured properly.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select indexrelname, idx_scan, pg_size_pretty(pg_relation_size(indexrelid)) from pg_stat_user_indexes where relname = 'ix_t' order by indexrelname"
ix_t_email|2|39 MB
ix_t_pkey|0|21 MB
ix_t_status|0|6792 kB
```

Three indexes. The scan counter says which ones have been used since the counters were last reset, and the two with zero are doing nothing for any query so far while still costing space and still being updated on every write. A query of this shape, run against a real database, is the first thing to look at when somebody asks which indexes can be dropped.

```console runnable
$ psql -tA -F'|' -c "select pg_size_pretty(pg_table_size('ix_t')), pg_size_pretty(pg_indexes_size('ix_t')), pg_size_pretty(pg_total_relation_size('ix_t'))"
73 MB|67 MB|140 MB
```

Seventy-three megabytes of table, sixty-seven of indexes, a hundred and forty in total. The indexes on this table nearly weigh as much as the table itself, and that is normal rather than a warning sign.

## The primary key already made one

```console runnable
$ psql -tAq -c "explain (costs off) select email from ix_t where id = 500000"
Index Scan using ix_t_pkey on ix_t
  Index Cond: (id = 500000)
```

Nobody created an index on id, and yet there is one, and the lookup by id uses it. Declaring a primary key creates a unique index to enforce it, which is why a lookup by primary key is fast from the first row the table ever held. [[creating-tables]] made that index without mentioning it.

## What it costs to write

```console runnable
$ psql -tA -F'|' -c "select pg_size_pretty(pg_indexes_size('ix_t'))" && psql -q -c "insert into ix_t (email, status, created) select 'later' || g || '@example.test', 'active', timestamptz '2026-01-01' from generate_series(1, 100000) g" && psql -tA -F'|' -c "select pg_size_pretty(pg_indexes_size('ix_t')), (select count(*) from ix_t)"
67 MB
76 MB|1100000
```

A hundred thousand rows inserted, and the indexes grew by nine megabytes. Space is the measurable part, but it is not the expensive part. Every one of those inserts had to add an entry to three separate trees, find the right leaf page in each, and split a page whenever one filled up. A table with eight indexes does eight times that work on every insert, every update of an indexed column, and every delete.

This is the trade the whole module is about. An index makes one kind of question cheap and makes every write more expensive, so the right number of indexes is the smallest number that makes the queries you actually run fast enough.

## MySQL asks the same question a different way

```console runnable
$ mysql learner -N -B -e "drop table if exists ix_m" && mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table ix_m (id bigint auto_increment primary key, email varchar(64) not null, status varchar(16) not null) engine = innodb; insert into ix_m (email, status) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select concat('user', n, '@example.test'), if(n % 100 = 0, 'cancelled', 'active') from s; select count(*) from ix_m"
200000
```

Two hundred thousand rows in InnoDB.

```console runnable
$ mysql learner -B -e "explain select id, status from ix_m where email = 'user100000@example.test'" | cut -f5,6,7 && mysql learner -N -B -e "flush status; select id, status from ix_m where email = 'user100000@example.test'; show session status where variable_name in ('Handler_read_key', 'Handler_read_next', 'Handler_read_rnd_next')"
type	possible_keys	key
ALL	NULL	NULL
100000	cancelled
Handler_read_key	1
Handler_read_next	0
Handler_read_rnd_next	200001
```

Three columns of the plan, and then the counters that say what the server really did. The access type reads ALL, which is MySQL's word for a full table scan, and there is no candidate index and no index used. The handler counters are the honest measurement: a counter that reports reading the next row in a scan stands at 200,001, which is every row in the table plus the read that found the end.

```console runnable
$ mysql learner -N -B -e "create index ix_m_email on ix_m (email)" && mysql learner -B -e "explain select id, status from ix_m where email = 'user100000@example.test'" | cut -f5,6,7 && mysql learner -N -B -e "flush status; select id, status from ix_m where email = 'user100000@example.test'; show session status where variable_name in ('Handler_read_key', 'Handler_read_next', 'Handler_read_rnd_next')"
type	possible_keys	key
ref	ix_m_email	ix_m_email
100000	cancelled
Handler_read_key	1
Handler_read_next	1
Handler_read_rnd_next	0
```

The access type becomes ref, the index is named twice as a candidate and as the choice, and the counters collapse to one key lookup and one row read after it. Same arithmetic as PostgreSQL, different vocabulary.

There is one structural difference worth knowing now rather than later. InnoDB stores the rows themselves in the primary key's tree, so the table is the primary key index, and a secondary index holds the indexed column and the primary key value rather than a pointer to a location. A lookup through a secondary index therefore walks two trees, and a secondary index on a table with a wide primary key is wider than it looks.

```console runnable
$ mysql learner -B -e "select index_name, seq_in_index, column_name from information_schema.statistics where table_schema = 'learner' and table_name = 'ix_m' order by index_name, seq_in_index"
INDEX_NAME	SEQ_IN_INDEX	COLUMN_NAME
ix_m_email	1	email
PRIMARY	1	id
```

The catalog lists the primary key under the name PRIMARY, which is a name MySQL reserves and the reason you never name an index that yourself.

## SQLite does it too, in fewer words

```console runnable
$ cd /home/learner/lab/ix-lab && rm -f ix.db && sqlite3 ix.db "create table ix_s (id integer primary key, email text not null, status text not null)" && sqlite3 ix.db "insert into ix_s (email, status) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select 'user' || n || '@example.test', case when n % 100 = 0 then 'cancelled' else 'active' end from s" && sqlite3 ix.db "select count(*) from ix_s"
200000
```

```console runnable
$ sqlite3 /home/learner/lab/ix-lab/ix.db "explain query plan select id, status from ix_s where email = 'user100000@example.test'"
QUERY PLAN
`--SCAN ix_s
```

SCAN with no index named is SQLite saying it will read the whole table.

```console runnable
$ sqlite3 /home/learner/lab/ix-lab/ix.db "create index ix_s_email on ix_s (email)" && sqlite3 /home/learner/lab/ix-lab/ix.db "explain query plan select id, status from ix_s where email = 'user100000@example.test'"
QUERY PLAN
`--SEARCH ix_s USING INDEX ix_s_email (email=?)
```

SEARCH, the index name, and the condition it will use it for. The vocabulary is two words but the distinction is the same one, and the plan command is the single most useful thing in the SQLite shell.

One SQLite specific worth carrying: a column declared as INTEGER PRIMARY KEY is the row identifier itself rather than an indexed copy, so a lookup by it needs no separate index and SQLite will say SEARCH using the table rather than an index.

## What to take from this

An index is a sorted copy of a column with a pointer back to the row, stored beside the table and maintained by the server on every write.

Measure in pages, not seconds. The sequential scan touched 9,346 pages to return one row, the index scan touched four, and that ratio is what an index is for.

The four is the height of the tree plus the row. Levels grow roughly by one every few hundred times the table size, which is why the same index shape serves a million rows and a hundred million.

An index costs space in the same order of magnitude as the table, and costs work on every insert, update of an indexed column, and delete.

Having an index on a column is not the same as having an index a query can use. The operator has to be one the index serves, and the condition has to eliminate most of the table, or the planner will read the table instead and be right to.

```quiz
id: ix-what-a-seq-scan-does
question: A lookup by an unindexed column on a million row table returns one row. How many rows did the server examine?
options:
  - text: A million, and it threw away 999,999 of them
    correct: true
  - text: One, because the server stops at the first match
  - text: About half a million on average
  - text: As many as fit in one page, then it stopped
explain: Nothing in a heap is ordered, so there is no way to know where a value is or whether another copy of it exists further on. The plan says so outright in the line about rows removed by the filter.
```

```quiz
id: ix-the-honest-unit
question: Why does this module measure work in pages rather than milliseconds?
options:
  - text: Because pages depend only on the plan, while seconds depend on what else the machine is doing
    correct: true
  - text: Because pages are always read from disk and seconds are not
  - text: Because the server cannot measure time accurately
  - text: Because pages include the planning cost and seconds do not
explain: A page count is a property of the plan and is reproducible. The same query on a busy machine or a cold cache takes a different number of milliseconds and the same number of pages.
```

```quiz
id: ix-four-pages
question: An index scan on a three level B-tree reported four pages. What is the fourth?
options:
  - text: The table page holding the row the index pointed at
    correct: true
  - text: The index metapage, read before the root
  - text: A second leaf page, in case the value spans two
  - text: The free space map page for the table
explain: Three pages walk the tree from root to leaf, and one more fetches the row itself. An index entry holds the indexed value and a pointer, not the rest of the row, so the heap read is the price of every index scan that needs columns the index does not carry.
```

```quiz
id: ix-levels-and-growth
question: A three level B-tree indexes a million rows. Roughly how many rows would need four levels?
options:
  - text: A few hundred million, because each level multiplies capacity by the fanout
    correct: true
  - text: Two million, because each level doubles capacity
  - text: Ten million, because each level adds one digit
  - text: It depends only on the index size, not the row count
explain: With two hundred entries per leaf and thirty-two children per internal page measured here, capacity grows by a factor of hundreds per level. That is why index height barely moves as tables grow and why lookup cost is nearly flat.
```

```quiz
id: ix-index-size
question: The index on one text column of a million row table came out at thirty-nine megabytes against seventy-three for the table. Is that a problem?
options:
  - text: No, an index holding a copy of one column plus a pointer per row is normally this size
    correct: true
  - text: Yes, an index should be a small fraction of the table
  - text: Yes, it means the index needs rebuilding
  - text: No, because the index is held in memory rather than on disk
explain: An index stores every value of the column it indexes, so its size is proportional to the number of rows times the width of the key. Total index size approaching table size is ordinary and is the cost side of the trade.
```

```quiz
id: ix-prefix-operator
question: There is a B-tree index on email, and a query asks for emails starting with a prefix. Why is the plan a sequential scan?
options:
  - text: A B-tree in a locale-aware collation serves equality and ranges on whole values, not prefix matching
    correct: true
  - text: The index is too large to be useful
  - text: The planner needs statistics refreshed before it will consider it
  - text: Pattern matching never uses an index in any database
explain: An index serves a set of operators and no others. Having an index on the column in the query is not the same as having an index the query can use, and the fix for this case is a different operator class.
```

```quiz
id: ix-selectivity
question: An index on status is ignored for the value matching 99 per cent of rows and used for the value matching 1 per cent. Why?
options:
  - text: Reading most of a table through an index is more work than reading the table in order
    correct: true
  - text: The planner only uses an index when the value is unique
  - text: The index does not contain common values
  - text: The statistics are stale for the common value
explain: Each index entry for a matching row means a jump to that row in whatever order the index is in. For most of the table that is far more work than a sequential pass, and the planner knows the distribution from its statistics.
```

```quiz
id: ix-unused
question: Which column of the index statistics view tells you an index is not earning its keep?
options:
  - text: The scan counter, which stays at zero for an index no query has used
    correct: true
  - text: The size, which stays small for an unused index
  - text: The number of leaf pages, which stays at one
  - text: The last analyze time, which is never set
explain: An index with no scans still costs space and is still maintained on every write. The counter is cumulative since the statistics were last reset, which is what makes it the first thing to look at when deciding what to drop.
```

```quiz
id: ix-write-cost
question: What does an extra index cost a table that takes a thousand inserts a second?
options:
  - text: One more tree to find a leaf in and write to, on every one of those inserts
    correct: true
  - text: Nothing, because index maintenance happens in the background
  - text: Nothing until the index is used by a query
  - text: One extra page read per insert, and no write
explain: Every insert adds an entry to every index on the table, splitting pages as they fill. Updates of an indexed column and deletes pay too. The right number of indexes is the smallest number that makes the queries you run fast enough.
```

```mistakes
- text: Adding an index because a query is slow, without reading the plan first.
  fix: Read the plan. If the slow node is a sequential scan with most rows removed by a filter, an index may help. If it is a sort, a join or an aggregate, an index on the filtered column changes nothing.
- text: Assuming an index on the column means the query will use it.
  fix: The operator has to be one the index serves and the condition has to eliminate most of the table. Check with the plan command rather than with hope.
- text: Measuring an index in milliseconds on a warm cache.
  fix: Measure in pages. Seconds move with the machine, the cache and the neighbours, and the page count is the part of the measurement that belongs to the query.
- text: Treating the planner skipping an index as a bug.
  fix: A condition that keeps most of the table is cheaper to answer by reading the table. The planner has the distribution statistics and is usually right; prove it wrong before working around it.
- text: Creating an index on every column that appears in a WHERE clause.
  fix: Every index is paid for on every write and in storage. Index the queries that matter, then look at the scan counters and drop what nothing uses.
- text: Forgetting that the primary key already created an index.
  fix: A primary key is enforced by a unique index. A second index on the same column in the same order is pure cost.
- text: Judging index size as excessive because it approaches the table size.
  fix: An index holds every value of its column plus a pointer per row. Half the table size for one text column is ordinary.
- text: Running a lookup on an indexed text column and expecting prefix matching to work.
  fix: In a locale-aware collation a plain B-tree cannot answer a prefix question. That needs a different operator class, which is a later lesson.
- text: Dropping an index because its scan counter is zero without checking when the counters were reset.
  fix: The counter is cumulative since the last reset or since the server was first started. A zero after a restart an hour ago means nothing at all.
- text: Benchmarking with a table small enough to fit in a few pages.
  fix: Below a few hundred rows a sequential scan is the right plan and the index will be ignored. Measure on a table the size of the one you have.
```

## Practice

Three tasks, each in its own folder.

```task
id: xi-the-same-question-twice
title: The same question, twice
goal: |
  Work in `/home/learner/lab/ix-lab/one`. The table `xi_a (id bigserial primary key, email text,
  status text)` holds two hundred thousand rows with emails of the form user1@example.test, and has
  been vacuumed and analyzed. Parallel scans are turned off on it so the plans stay to one node.

  Record in `before.txt` the first line of the plan for selecting the id and status of the row whose
  email is user100000@example.test, and in `rows.txt` the number of rows that query's filter threw
  away when it actually ran.

  Then create an index called `xi_a_email` on the email column.

  Record in `after.txt` the first line of the plan for the same query now, and append to `rows.txt`
  how many lines of the new plan report rows removed by a filter, which is a count of lines rather
  than a number of rows.

  Finally record in `size.txt` whether the index is smaller than the table.
folder: /home/learner/lab/ix-lab/one
setup: |
  mkdir -p /home/learner/lab/ix-lab/one
  rm -f /home/learner/lab/ix-lab/one/*.txt
  psql -q -c "drop table if exists xi_a" 2>/dev/null
  psql -q -c "create table xi_a (id bigserial primary key, email text not null, status text not null) with (parallel_workers = 0)" -c "insert into xi_a (email, status) select 'user' || g || '@example.test', case when g % 100 = 0 then 'cancelled' else 'active' end from generate_series(1, 200000) g" -c "vacuum analyze xi_a"
hints:
  - 'A plan with costs turned off and its first line kept is the node and nothing else, which is what head is for.'
  - 'The rows thrown away appear only when the plan is run rather than estimated, so the analyze option is needed, and the number is at the end of the line that names the filter.'
  - 'Counting lines that match nothing gives zero, which is the answer wanted for the second line of the file.'
checks:
  - name: Without an index it reads the table
    run: cd /home/learner/lab/ix-lab/one && test -s before.txt && cat before.txt
    expect: |
      Seq Scan on xi_a
  - name: With one it walks the tree
    run: cd /home/learner/lab/ix-lab/one && test -s after.txt && cat after.txt
    expect: |
      Index Scan using xi_a_email on xi_a
  - name: A row short of two hundred thousand thrown away, then none
    run: cd /home/learner/lab/ix-lab/one && test -s rows.txt && cat rows.txt
    expect: |
      199999
      0
  - name: The index is smaller than the table it indexes
    run: cd /home/learner/lab/ix-lab/one && test -s size.txt && cat size.txt
    expect: |
      t
solution: |
  cd /home/learner/lab/ix-lab/one
  psql -tAq -c "explain (costs off) select id, status from xi_a where email = 'user100000@example.test'" | head -1 > before.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select id, status from xi_a where email = 'user100000@example.test'" | sed -n 's/^ *Rows Removed by Filter: //p' > rows.txt
  psql -q -c "create index xi_a_email on xi_a (email)"
  psql -tAq -c "explain (costs off) select id, status from xi_a where email = 'user100000@example.test'" | head -1 > after.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select id, status from xi_a where email = 'user100000@example.test'" | sed -n 's/^ *Rows Removed by Filter: //p' | wc -l | tr -d ' ' >> rows.txt
  psql -tAc "select pg_relation_size('xi_a_email') < pg_relation_size('xi_a')" > size.txt
```

```task
id: xi-take-the-tree-apart
title: Take the tree apart
goal: |
  Work in `/home/learner/lab/ix-lab/two`. The table `xi_b` holds five hundred thousand rows with an
  index called `xi_b_email` on its email column, and the extension for reading raw pages is
  installed.

  Record in `levels.txt` how many levels that index has, counting the leaves as a level, which is
  one more than the number the metapage reports.

  Record in `types.txt` one line of `type|pages` per kind of page in the index, ordered by the type,
  reading every page of the index except the metapage.

  Record in `fan.txt` one line of `root_entries|leaf_entries`, being how many live entries the root
  page holds and how many the index's first page holds.

  Finally record in `search.txt` the buffers line of the plan for a lookup of the row whose email is
  user250000@example.test, run rather than estimated, keeping only the first such line and trimming
  the spaces in front of it. Run the query once before measuring, so the pages are in memory and the
  line reports hits rather than reads.
folder: /home/learner/lab/ix-lab/two
setup: |
  mkdir -p /home/learner/lab/ix-lab/two
  rm -f /home/learner/lab/ix-lab/two/*.txt
  psql -q -c "drop table if exists xi_b" 2>/dev/null
  psql -q -c "create table xi_b (id bigserial primary key, email text not null) with (parallel_workers = 0)" -c "insert into xi_b (email) select 'user' || g || '@example.test' from generate_series(1, 500000) g" -c "create index xi_b_email on xi_b (email)" -c "vacuum analyze xi_b"
  psql -q -c "drop extension if exists pageinspect" 2>/dev/null
  psql -q -c "create extension pageinspect" > /dev/null
hints:
  - 'The metapage function reports the level of the root, where the leaves are level zero.'
  - 'There is a function that returns the statistics of a range of pages at once, and the page count of the index is in the catalog beside its name.'
  - 'The metapage is page zero, so a range starting at page one and one page shorter than the index covers everything else.'
checks:
  - name: Three levels for half a million rows
    run: cd /home/learner/lab/ix-lab/two && test -s levels.txt && cat levels.txt
    expect: |
      3
  - name: One root, sixteen internal pages, the rest leaves
    run: cd /home/learner/lab/ix-lab/two && test -s types.txt && cat types.txt
    expect: |
      i|16
      l|2464
      r|1
  - name: Sixteen children at the root, two hundred and four entries on a leaf
    run: cd /home/learner/lab/ix-lab/two && test -s fan.txt && cat fan.txt
    expect: |
      16|204
  - name: Three index pages and one table page
    run: cd /home/learner/lab/ix-lab/two && test -s search.txt && cat search.txt
    expect: |
      Buffers: shared hit=4
solution: |
  cd /home/learner/lab/ix-lab/two
  psql -tAc "select level + 1 from bt_metap('xi_b_email')" > levels.txt
  psql -tA -F'|' -c "select type, count(*) from bt_multi_page_stats('xi_b_email', 1, (select relpages - 1 from pg_class where relname = 'xi_b_email')::int) group by type order by type" > types.txt
  psql -tA -F'|' -c "select (select live_items from bt_page_stats('xi_b_email', (select root from bt_metap('xi_b_email'))::int)), (select live_items from bt_page_stats('xi_b_email', 1))" > fan.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers) select id from xi_b where email = 'user250000@example.test'" > /dev/null
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers) select id from xi_b where email = 'user250000@example.test'" | grep -m1 "Buffers" | sed 's/^ *//' > search.txt
```

```task
id: xi-three-indexes-and-what-uses-them
title: Three indexes, and what uses them
goal: |
  Work in `/home/learner/lab/ix-lab/three`. The table `xi_c` holds two hundred thousand rows and has
  three indexes on it already, on email, on status and on created. One row in a hundred has the
  status cancelled and the rest are active.

  Record in `wide.txt` the first line of the plan for selecting the ids of the active rows, and in
  `narrow.txt` the first line of the plan for selecting the ids of the cancelled ones. The two
  queries differ only in the value.

  Record in `like.txt` the first line of the plan for selecting the ids of the rows whose email
  starts with user5.

  Then run one real lookup by a whole email address, wait for the index statistics to catch up
  rather than sleeping, and record in `used.txt` one line of `index|scans` for every index on the
  table, ordered by the index name, so the file shows which of the four have been used and which
  have not.
folder: /home/learner/lab/ix-lab/three
setup: |
  mkdir -p /home/learner/lab/ix-lab/three
  rm -f /home/learner/lab/ix-lab/three/*.txt
  psql -q -c "drop table if exists xi_c" 2>/dev/null
  psql -q -c "create table xi_c (id bigserial primary key, email text not null, status text not null, created timestamptz not null) with (parallel_workers = 0)" -c "insert into xi_c (email, status, created) select 'user' || g || '@example.test', case when g % 100 = 0 then 'cancelled' else 'active' end, timestamptz '2025-01-01' + (g || ' seconds')::interval from generate_series(1, 200000) g" -c "create index xi_c_email on xi_c (email)" -c "create index xi_c_status on xi_c (status)" -c "create index xi_c_created on xi_c (created)" -c "vacuum analyze xi_c"
hints:
  - 'The plan command with costs turned off does not run the query, so none of the three plans move any counter.'
  - 'A lookup by a whole email address with an equality condition is what moves the counter for the index on that column.'
  - 'The statistics view for indexes has one row per index including the one behind the primary key, and its counter arrives a moment after the query.'
checks:
  - name: The value that keeps the table is read from the table
    run: cd /home/learner/lab/ix-lab/three && test -s wide.txt && cat wide.txt
    expect: |
      Seq Scan on xi_c
  - name: The rare value goes through the index
    run: cd /home/learner/lab/ix-lab/three && test -s narrow.txt && cat narrow.txt
    expect: |
      Index Scan using xi_c_status on xi_c
  - name: A prefix is not a question this index answers
    run: cd /home/learner/lab/ix-lab/three && test -s like.txt && cat like.txt
    expect: |
      Seq Scan on xi_c
  - name: One index used, three carried for nothing so far
    run: cd /home/learner/lab/ix-lab/three && test -s used.txt && cat used.txt
    expect: |
      xi_c_created|0
      xi_c_email|1
      xi_c_pkey|0
      xi_c_status|0
solution: |
  cd /home/learner/lab/ix-lab/three
  psql -tAq -c "explain (costs off) select id from xi_c where status = 'active'" | head -1 > wide.txt
  psql -tAq -c "explain (costs off) select id from xi_c where status = 'cancelled'" | head -1 > narrow.txt
  psql -tAq -c "explain (costs off) select id from xi_c where email like 'user5%'" | head -1 > like.txt
  psql -q -c "select count(*) from xi_c where email = 'user100000@example.test'" > /dev/null
  until [ "$(psql -tAc "select idx_scan from pg_stat_user_indexes where indexrelname = 'xi_c_email'")" = "1" ]; do sleep 0.2; done
  psql -tA -F'|' -c "select indexrelname, idx_scan from pg_stat_user_indexes where relname = 'xi_c' order by indexrelname" > used.txt
```
