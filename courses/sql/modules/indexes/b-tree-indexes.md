---
id: b-tree-indexes
title: "B-tree indexes"
summary: "The index type you get when you do not ask for one, and the only one most databases ever need. This lesson reads its height and its pages out of the catalog, lists the five operators it can serve and the three queries it cannot, and shows what an operator class is by fixing a prefix search with a second index on the same column."
minutes: 45
objectives:
  - Create a B-tree index and read its size, height and page counts from the catalog
  - List the five operators a B-tree operator family contains
  - Recognise the plans for equality, a range and a BETWEEN on an indexed column
  - Explain why an ORDER BY and a MIN or MAX need no sort when an index covers them
  - Name three conditions a B-tree on the column cannot serve
  - Use a non-default operator class to make a prefix search use an index
sources:
  - title: "PostgreSQL B-tree indexes"
    url: https://www.postgresql.org/docs/18/btree.html
  - title: "PostgreSQL operator classes and families"
    url: https://www.postgresql.org/docs/18/indexes-opclass.html
resources:
  - kind: reference
    title: "PostgreSQL pgstattuple"
    url: https://www.postgresql.org/docs/18/pgstattuple.html
  - kind: reference
    title: "MySQL comparison of B-tree and hash indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/index-btree-hash.html
  - kind: reference
    title: "SQLite ANALYZE"
    url: https://www.sqlite.org/lang_analyze.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The previous lesson built an index and measured what it saved. It never said what kind of index it was, because it did not have to: every statement that creates an index without naming a type creates a B-tree, and nearly every index in every database you will ever work on is one.

This lesson is about what that type can do. A B-tree is a sorted structure, so everything it serves comes from one property, which is that it knows the order of the values. Equality, ranges, sorting, the smallest value and the largest value all fall out of being sorted. Everything it refuses falls out of the same place: if a condition does not reduce to a position in that order, the index cannot help, however obviously related to the column it looks.

The table for this lesson is half a million rows with an email, a score and a note that is sometimes empty.

```console runnable
$ mkdir -p /home/learner/lab/bt-lab && cd /home/learner/lab/bt-lab && psql -q -c "drop table if exists bt_t" -c "create table bt_t (id bigserial primary key, email text not null, score int not null, note text) with (parallel_workers = 0)" -c "insert into bt_t (email, score, note) select 'user' || g || '@example.test', g % 1000, case when g % 7 = 0 then null else 'note ' || g end from generate_series(1, 500000) g" -c "create index bt_email on bt_t (email)" -c "vacuum analyze bt_t" && psql -tA -F'|' -c "select (select count(*) from bt_t), pg_size_pretty(pg_table_size('bt_t')), pg_size_pretty(pg_relation_size('bt_email'))"
500000|36 MB|19 MB
```

Thirty-six megabytes of table and nineteen of index for one text column. Nobody asked for a B-tree and one was created anyway, which the catalog will say out loud.

```console runnable
$ psql -tA -c "select indexdef from pg_indexes where indexname = 'bt_email'"
CREATE INDEX bt_email ON public.bt_t USING btree (email)
```

The statement that made this index said nothing after the column name. The definition the server stores says `USING btree`, because that is the default and the server writes defaults down. It is worth reading the definition of an index you did not create yourself for exactly this reason: the type, the operator class and any condition are all in that one line.

## The types there are

```console runnable
$ psql -tA -F'|' -c "select amname, amtype from pg_am order by amname"
brin|i
btree|i
gin|i
gist|i
hash|i
heap|t
spgist|i
```

Six index types and one table type. The `t` is the heap, which is how ordinary tables are stored and not an index at all. The other six are the index access methods, and [[the-other-index-types]] covers the five that are not B-tree. The reason B-tree is the default is not that it is the oldest but that it is the only one of the six that serves ordering, which is what most queries want most of the time.

## Height, and the pages at each level

```console runnable
$ psql -q -c "drop extension if exists pgstattuple" 2>/dev/null; psql -q -c "create extension pgstattuple" && psql -tA -F'|' -c "select version, tree_level, index_size, root_block_no, internal_pages, leaf_pages, avg_leaf_density from pgstatindex('bt_email')"
4|2|20332544|164|17|2464|90.05
```

Seven numbers, and five of them say something. The version is the on-disk format of the index and changes about once a decade. The tree level is two, which means the root, one level of internal pages, and the leaves: a lookup reads three index pages and then the row. Twenty megabytes in two and a half thousand pages, of which seventeen are internal and 2,464 are leaves, which is the shape the previous lesson described in general terms and this is the same shape measured directly rather than through `pageinspect`.

The last number is the one people ignore and should not. An average leaf density of ninety per cent means the leaf pages are ninety per cent full, which is what a freshly built index on ascending data looks like. A heavily updated index drifts down from there, and a density in the forties on a large index is the signal that it is carrying far more pages than it needs and should be rebuilt.

## The five operators

```console runnable
$ psql -tA -F'|' -c "select amopstrategy, amopopr::regoperator from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'text_ops' and opcmethod = (select oid from pg_am where amname = 'btree')) and amoplefttype = 'text'::regtype and amoprighttype = 'text'::regtype order by amopstrategy"
1|<(text,text)
2|<=(text,text)
3|=(text,text)
4|>=(text,text)
5|>(text,text)
```

That is the whole contract. A B-tree operator family on text contains five operators, numbered one to five, and an index of this type can answer a condition built from one of them and nothing else. Less than, less than or equal, equal, greater than or equal, greater than. There is no sixth entry for `like`, none for `<>`, none for a function call.

Every surprise later in this lesson is this list. When a query uses the index, its condition is one of these five. When it does not, the condition is something else and the server has no entry in this table that would let it use the structure.

## Equality, a range and a BETWEEN

```console runnable
$ psql -tAq -c "explain (costs off) select id from bt_t where email = 'user250000@example.test'" && psql -tAq -c "explain (costs off) select id from bt_t where email > 'user99998@example.test'" && psql -tAq -c "explain (costs off) select id from bt_t where email between 'user250000@example.test' and 'user250003@example.test'"
Index Scan using bt_email on bt_t
  Index Cond: (email = 'user250000@example.test'::text)
Bitmap Heap Scan on bt_t
  Recheck Cond: (email > 'user99998@example.test'::text)
  ->  Bitmap Index Scan on bt_email
        Index Cond: (email > 'user99998@example.test'::text)
Index Scan using bt_email on bt_t
  Index Cond: ((email >= 'user250000@example.test'::text) AND (email <= 'user250003@example.test'::text))
```

Three plans and three shapes. Equality on a unique-looking value gives an index scan, and the condition is an index condition rather than a filter, which is the distinction the previous lesson drew.

The open-ended range gives a bitmap heap scan, which is a different way of using the same index: the server reads the index entries first, builds a bitmap of the pages they point at, and then reads those pages in physical order. It chooses this when the number of matching rows is large enough that jumping to rows one at a time in index order would read the same page several times, a decision [[explain-and-the-planner]] goes into. The index is still being used; only the way the rows are fetched is different.

The `between` goes back to a plain index scan, and the condition shows what `between` is: two of the five operators, greater than or equal and less than or equal, which is why the index serves it at all.

## Ordering comes free

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select email from bt_t order by email limit 5"
Limit (actual rows=5.00 loops=1)
  ->  Index Only Scan using bt_email on bt_t (actual rows=5.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
```

There is no sort in that plan. The query asked for the five smallest emails, and the server walked the first few entries of the index and stopped. An index is sorted, so a query whose `ORDER BY` matches the index order does not need to sort anything, and a limit on top of it reads only as many entries as it returns.

That is a bigger saving than it looks. Sorting half a million rows to return five of them means reading the whole table and ordering all of it; this plan read five index entries. The heap fetches line reading zero means it did not even need the table, because the only column asked for is in the index, which is the subject of a later lesson in this module.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select min(email), max(email) from bt_t"
Result (actual rows=1.00 loops=1)
  InitPlan 1
    ->  Limit (actual rows=1.00 loops=1)
          ->  Index Only Scan using bt_email on bt_t (actual rows=1.00 loops=1)
                Heap Fetches: 0
                Index Searches: 1
  InitPlan 2
    ->  Limit (actual rows=1.00 loops=1)
          ->  Index Only Scan Backward using bt_email on bt_t bt_t_1 (actual rows=1.00 loops=1)
                Heap Fetches: 0
                Index Searches: 1
```

The smallest value and the largest value are the first and the last entries of the index, so the server rewrote the aggregate into two one-row lookups. The forward scan finds the minimum; the backward scan finds the maximum, because a B-tree can be walked in either direction at the same cost. Both are index-only scans with a limit of one above them.

This rewrite applies only to `min` and `max` over an indexed expression with no grouping. It is worth knowing because it makes two aggregates that look expensive essentially free, and because its absence is a signal: a `min` over a column in a plan that scans the table means there is no index on that column.

## NULL is in there too

```console runnable
$ psql -q -c "create index bt_note on bt_t (note)" -c "analyze bt_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from bt_t where note is null"
Aggregate (actual rows=1.00 loops=1)
  ->  Index Only Scan using bt_note on bt_t (actual rows=71428.00 loops=1)
        Index Cond: (note IS NULL)
        Heap Fetches: 0
        Index Searches: 1
```

An index entry exists for a row whose indexed column is empty, and `is null` is a condition the index can answer. This surprises people who have read that indexes do not store nulls, which is true of some other database systems and false here.

It matters in practice because a nullable column with few empty values and a query that looks for them is exactly the case an index serves well. Here the empty notes are one row in seven, so seventy-one thousand of them, and the server still chose the index.

## Three things it will not serve

```console runnable
$ psql -tAq -c "explain (costs off) select id from bt_t where email <> 'user1@example.test'" && psql -tAq -c "explain (costs off) select id from bt_t where email like '%@example.test'" && psql -tAq -c "explain (costs off) select id from bt_t where lower(email) = 'user7@example.test'"
Seq Scan on bt_t
  Filter: (email <> 'user1@example.test'::text)
Seq Scan on bt_t
  Filter: (email ~~ '%@example.test'::text)
Seq Scan on bt_t
  Filter: (lower(email) = 'user7@example.test'::text)
```

Three sequential scans over the whole table, with an index sitting on the column in every one.

The first is not equal. There is no entry for that operator in the family, and there could not usefully be: a condition that excludes one value matches nearly everything, so even if the index could be walked for it the server would read almost every row through it.

The second is a leading wildcard. A sorted structure can find everything that starts with a given string, because that is a range; it can do nothing at all with everything that ends with one, because the ending of a value says nothing about its position in the order.

The third is a function call. The index holds the values of `email`. The condition is about the values of `lower(email)`, which is a different set of values that the index knows nothing about. The fix is an index on the expression, and that is a lesson of its own later in this module.

## The operator class

The second case above, the one about wildcards, has a wrinkle worth meeting here because it explains a piece of vocabulary you will otherwise hit cold.

```console runnable
$ psql -tA -F'|' -c "select opcname, opcdefault from pg_opclass where opcmethod = (select oid from pg_am where amname = 'btree') and opcintype = 'text'::regtype order by opcname"
text_ops|t
text_pattern_ops|f
varchar_ops|f
varchar_pattern_ops|f
```

Four operator classes for text, and only one of them is the default. An operator class is the answer to a question the index type does not answer by itself, which is how two values of this type are ordered. The default class for text orders values the way the database's collation does, which is the ordering a person would expect for their language and the subject of [[localization]].

That ordering is not the one a prefix comparison needs. Under a human-language collation, punctuation and case can sort in ways that break the simple rule that everything starting with a given string forms a contiguous range. So a prefix search cannot use an index built with the default class, which is what the previous section measured.

The pattern classes exist for exactly this. They order values byte by byte, which is not a sensible ordering for people but is exactly the ordering a prefix search needs.

```console runnable
$ psql -q -c "create index bt_email_pat on bt_t (email text_pattern_ops)" -c "analyze bt_t" && psql -tAq -c "explain (costs off) select id from bt_t where email like 'user2500%'"
Index Scan using bt_email_pat on bt_t
  Index Cond: ((email ~>=~ 'user2500'::text) AND (email ~<~ 'user2501'::text))
  Filter: (email ~~ 'user2500%'::text)
```

The same column, a second index, and the prefix search is now an index scan. The index condition is the interesting part: the server turned `like 'user2500%'` into a range with two operators you have probably never seen, which are the byte-wise less-than and greater-than-or-equal of the pattern class. Everything from `user2500` up to but not including `user2501` is the range of values that can start with `user2500`.

The filter line below it is the original condition, kept because the range is slightly wider than the pattern in general and the server rechecks each row it fetches.

```console runnable
$ psql -tAq -c "explain (costs off) select id from bt_t where email = 'user250000@example.test'" && psql -tA -F'|' -c "select indexrelname, pg_size_pretty(pg_relation_size(indexrelid)) from pg_stat_user_indexes where relname = 'bt_t' order by indexrelname"
Index Scan using bt_email_pat on bt_t
  Index Cond: (email = 'user250000@example.test'::text)
bt_email|19 MB
bt_email_pat|19 MB
bt_note|13 MB
bt_t_pkey|11 MB
```

Two things in that output. The first is that plain equality now uses the pattern index rather than the original one. Both can answer equality, they are the same size, and the planner picked one; nothing is wrong, and this is a good reminder that two indexes on the same column are usually one index too many.

The second is the sizes. Four indexes, sixty-two megabytes between them, on a table of thirty-six. The pattern index exists to serve one query shape, and if the application never runs that shape, it is nineteen megabytes and a write cost for nothing.

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists bt_m" && mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table bt_m (id bigint auto_increment primary key, email varchar(64) not null, score int not null) engine = innodb; insert into bt_m (email, score) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select concat('user', n, '@example.test'), n % 1000 from s; create index bt_m_email on bt_m (email); analyze table bt_m" && mysql learner -B -e "select index_name, index_type, seq_in_index, column_name from information_schema.statistics where table_schema = 'learner' and table_name = 'bt_m' order by index_name, seq_in_index"
learner.bt_m	analyze	status	OK
INDEX_NAME	INDEX_TYPE	SEQ_IN_INDEX	COLUMN_NAME
bt_m_email	BTREE	1	email
PRIMARY	BTREE	1	id
```

The catalog says `BTREE` for both indexes, which is the only index type InnoDB offers for a normal table. The engine has no hash, no GIN and no equivalent of the others, so the question of which index type to use does not arise.

```console runnable
$ mysql learner -B -e "explain select id from bt_m where email between 'user100000@example.test' and 'user100003@example.test'" | cut -f5,6,7 && mysql learner -N -B -e "flush status; select id from bt_m where email between 'user100000@example.test' and 'user100003@example.test'; show session status where variable_name in ('Handler_read_key', 'Handler_read_next', 'Handler_read_rnd_next')"
type	possible_keys	key
range	bt_m_email	bt_m_email
100000
100001
100002
100003
Handler_read_key	1
Handler_read_next	4
Handler_read_rnd_next	0
```

The access type is `range`, which is MySQL's word for the shape PostgreSQL called an index scan with a range condition, and the counters underneath say exactly what happened: one key lookup to find the start of the range, four reads forward along the leaves, and nothing read from the table in row order. Those handler counters are the most direct answer MySQL gives to the question of what an index actually did.

```console runnable
$ mysql learner -B -e "explain select id from bt_m where email like 'user1000%'" | cut -f5,6,7 && mysql learner -B -e "explain select id from bt_m where lower(email) = 'user7@example.test'" | cut -f5,6,7
type	possible_keys	key
range	bt_m_email	bt_m_email
type	possible_keys	key
index	NULL	bt_m_email
```

The prefix search uses the index here with no special operator class, because MySQL's default collation for this column sorts in a way that keeps prefixes contiguous. That is the same mechanism as PostgreSQL's pattern class rather than a different capability; the difference is which behaviour is the default.

The function call is the more interesting line. The access type is `index` and the key is the index, which looks like the index is being used and is not: `index` means a full scan of the index from end to end rather than of the table. Every row is still examined; the server simply chose to read them through the smaller structure. An access type of `index` in a plan is usually a problem wearing the costume of a solution.

## SQLite

```console runnable
$ cd /home/learner/lab/bt-lab && rm -f bt.db && sqlite3 bt.db "create table bt_s (id integer primary key, email text not null, score int not null)" && sqlite3 bt.db "insert into bt_s (email, score) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select 'user' || n || '@example.test', n % 1000 from s" && sqlite3 bt.db "create index bt_s_email on bt_s (email)" && sqlite3 bt.db "analyze" && sqlite3 bt.db "select * from sqlite_stat1 order by idx"
bt_s|bt_s_email|200000 1
```

The statistics table after an analyze says the index exists and that a lookup through it finds about one row, which is the entire extent of what SQLite stores about an index's selectivity.

```console runnable
$ sqlite3 /home/learner/lab/bt-lab/bt.db "explain query plan select id from bt_s where email between 'user100000@example.test' and 'user100003@example.test'" && sqlite3 /home/learner/lab/bt-lab/bt.db "explain query plan select id from bt_s where email like 'user1000%'" && sqlite3 /home/learner/lab/bt-lab/bt.db "explain query plan select id from bt_s order by email limit 5"
QUERY PLAN
`--SEARCH bt_s USING COVERING INDEX bt_s_email (email>? AND email<?)
QUERY PLAN
`--SCAN bt_s USING COVERING INDEX bt_s_email
QUERY PLAN
`--SCAN bt_s USING COVERING INDEX bt_s_email
```

Three plans, two words. `SEARCH` is a lookup or a range through the index; `SCAN` is reading it from end to end. The range gives a search, as it does everywhere. The prefix search gives a scan, and the ordered query gives a scan too, although in that case the scan is the right plan because the query wants the whole index in order anyway.

```console runnable
$ sqlite3 /home/learner/lab/bt-lab/bt.db "pragma case_sensitive_like = on; explain query plan select id from bt_s where email like 'user1000%'"
QUERY PLAN
`--SEARCH bt_s USING COVERING INDEX bt_s_email (email>? AND email<?)
```

The prefix search becomes a search when case-insensitive matching is turned off. This is the same trade as the operator class above, arrived at from the other direction: SQLite's `like` ignores case by default, and a case-insensitive comparison cannot use an index whose order is case-sensitive. Setting the pragma makes `like` case-sensitive, and then the prefix is a range again.

```console runnable
$ sqlite3 /home/learner/lab/bt-lab/bt.db "pragma index_list(bt_s)" && sqlite3 /home/learner/lab/bt-lab/bt.db "pragma index_info(bt_s_email)"
0|bt_s_email|0|c|0
0|1|email
```

Two pragmas for what the queries against [[the-catalogs]] did elsewhere. The index list names the index and says it is not unique and was created by a statement rather than by a constraint; the index info names its one column. There is no height, no page count and no density, because SQLite does not expose them.

## What to take from this

A B-tree is the index you get when you do not ask for a type, and it is the right answer almost always.

Its height is small and grows slowly: two levels over half a million rows, which means three index pages read before the row.

It serves five operators and nothing else. Less than, less than or equal, equal, greater than or equal, greater than. A condition that is not one of those five on the indexed value is a condition the index cannot answer, whatever it looks like.

Being sorted, it also serves `ORDER BY` without a sort, and `min` and `max` as one-row lookups at either end.

Empty values are in the index and `is null` can use it.

An operator class decides how two values are ordered, and for text the default class follows the collation while the pattern classes compare byte by byte. A prefix search needs the second kind, which is why it sometimes takes a second index on the same column; MySQL and SQLite reach the same place through the default collation and a pragma.

```quiz
id: bt-default-type
question: A statement creates an index on one text column and names no index type. What type is created?
options:
  - text: "A B-tree, which is the default and is written into the stored definition"
    correct: true
    explain: "The definition the catalog stores reads USING btree even though the statement did not say so."
  - text: "No type is chosen until the first query, when the planner decides"
    explain: "The structure is built at creation time and cannot change afterwards."
  - text: "A hash index, because the column is text"
    explain: "Hash is never the default and must be asked for by name."
  - text: "Whichever type the column's data type declares as its preferred one"
    explain: "A data type has operator classes rather than a preferred index type."
```

```quiz
id: bt-tree-level
question: A B-tree on half a million rows reports a tree level of 2. How many index pages does a single-value lookup read before it reaches the row?
options:
  - text: "Three, the root and one internal page and one leaf"
    correct: true
    explain: "The tree level counts the levels below the root, so a level of 2 is three pages of descent."
  - text: "Two, because the tree level is the number of pages read"
    explain: "The tree level excludes the root, which is also read."
  - text: "One, because the root holds pointers straight to the leaves"
    explain: "That is only true of a tree one level deep."
  - text: "It depends on the value, since common values are higher in the tree"
    explain: "A B-tree stores values only in the leaves and every lookup descends the full height."
```

```quiz
id: bt-five-operators
question: How many operators does a B-tree operator family on text contain, and which are they?
options:
  - text: "Five: less than, less than or equal, equal, greater than or equal, greater than"
    correct: true
    explain: "Those five are the whole contract, and a condition built from anything else cannot use the index."
  - text: "Six, the five comparisons plus the prefix form of LIKE"
    explain: "LIKE is never in the family; a prefix search is rewritten into two comparisons when the operator class allows it."
  - text: "Three: less than, equal and greater than, with the others derived"
    explain: "The family lists five strategy numbers and the catalog shows all five."
  - text: "As many as the data type defines operators for, including inequality"
    explain: "Inequality is specifically absent, because it matches nearly every row."
```

```quiz
id: bt-bitmap-range
question: An open-ended range on an indexed column gives a Bitmap Heap Scan rather than an Index Scan. What does that mean?
options:
  - text: "The index was used, and the matching rows are fetched in physical order rather than index order"
    correct: true
    explain: "The server builds a bitmap of pages from the index entries and then reads those pages once each."
  - text: "The index was ignored and the table was read end to end"
    explain: "A sequential scan would say so; the bitmap index scan under it names the index."
  - text: "A second index was built in memory for this query"
    explain: "The bitmap is a set of page numbers, not an index."
  - text: "The range was too wide, so the server returned an approximate answer"
    explain: "The result is exact; the recheck condition under the node is what makes it exact."
```

```quiz
id: bt-order-by
question: A query reads five rows ordered by an indexed column and the plan has no Sort node. Why not?
options:
  - text: "The index is already in that order, so the server reads the first five entries and stops"
    correct: true
    explain: "Sortedness is the property the whole index type is built on, and an ORDER BY that matches it is free."
  - text: "Five rows is below the threshold at which the server bothers to sort"
    explain: "There is no such threshold; a sort of five rows from an unindexed column still appears in the plan."
  - text: "The rows happened to be inserted in that order"
    explain: "Physical order in the heap is never relied on by the planner."
  - text: "The limit was applied before the sort, so the sort had nothing to do"
    explain: "A limit above a sort still requires the sort to run over all candidate rows."
```

```quiz
id: bt-min-max
question: Why does MIN and MAX over an indexed column produce two InitPlans with Index Only Scans rather than an aggregate over the table?
options:
  - text: "The smallest and largest values are the first and last entries of a sorted index, so each is a one-row lookup"
    correct: true
    explain: "One scan runs forward and one backward, each with a limit of one above it."
  - text: "The server caches the extremes of every indexed column"
    explain: "Nothing of the sort is cached; the values are read from the index at query time."
  - text: "Aggregates are always rewritten into InitPlans"
    explain: "Only MIN and MAX over an indexed expression with no grouping are rewritten this way."
  - text: "The planner estimated that two scans are cheaper than one"
    explain: "The point is that each scan reads a single entry, not that two scans beat one."
```

```quiz
id: bt-nulls
question: A query counts rows where a nullable indexed column IS NULL, and the plan uses the index. What does that show?
options:
  - text: "A B-tree stores an entry for a row whose indexed value is empty, and IS NULL is a condition it can answer"
    correct: true
    explain: "Some other database systems leave empty values out of the index; PostgreSQL does not."
  - text: "The index was rebuilt to include the empty values when the query ran"
    explain: "Indexes are not rebuilt by queries."
  - text: "The planner fell back to the index because the table has no other access path"
    explain: "A sequential scan is always available and was not chosen."
  - text: "The column must have a NOT NULL constraint for this to happen"
    explain: "The column is nullable; that is the point of the query."
```

```quiz
id: bt-not-equal
question: Why can a B-tree not serve a not-equal condition?
options:
  - text: "The operator is not in the family, and a condition that excludes one value matches nearly every row anyway"
    correct: true
    explain: "Both halves matter: there is no strategy number for it, and reading almost the whole table through an index is worse than scanning it."
  - text: "Not-equal is rewritten into two range conditions, which the planner refuses"
    explain: "No such rewrite happens; the condition stays as a filter on a sequential scan."
  - text: "It would require scanning the index backwards and forwards at once"
    explain: "A B-tree can be walked in either direction; direction is not the obstacle."
  - text: "The index would have to store a second copy of the column"
    explain: "Nothing about not-equal needs a second copy."
```

```quiz
id: bt-opclass
question: What does an operator class decide?
options:
  - text: "How two values of the column's type are ordered, and therefore which comparisons the index can answer"
    correct: true
    explain: "The default class for text follows the collation while the pattern classes compare byte by byte."
  - text: "Which index type is used for the column"
    explain: "The index type is chosen separately, and each type has its own set of classes."
  - text: "How much of the column is stored in the index"
    explain: "The whole value is stored regardless of the class."
  - text: "Whether the index is allowed to contain duplicate values"
    explain: "That is what the unique keyword decides."
```

```mistakes
- mistake: "Assuming an index on the column means the query can use it"
  why: "An index serves five operators on the indexed value. A not-equal, a leading wildcard or a function call on that column is a different condition, and the plan falls back to a sequential scan with the index untouched."
  fix: "Read the plan. If the condition appears as a filter under a sequential scan rather than as an index condition, the index cannot serve it, and the fix is a different index rather than a bigger machine."
- mistake: "Reading a Bitmap Heap Scan as the index being ignored"
  why: "It looks unlike the index scan everybody recognises, so people conclude the planner gave up. It did not: the bitmap index scan node underneath names the index."
  fix: "Look one line down. A bitmap plan uses the index to find the pages and then reads those pages in physical order, which is the better choice when many rows match."
- mistake: "Treating an access type of index in MySQL as a success"
  why: "The word index appears and the key column names the index, so the plan reads as though the index did its job. It means a full scan of the index from end to end."
  fix: "Compare it with range or ref, which are the lookup shapes. An access type of index examines every entry and is only better than ALL because the index is smaller than the table."
- mistake: "Expecting a prefix search to use an ordinary text index"
  why: "A prefix looks like a range, and in a byte-wise ordering it is one. The default operator class follows the database's collation, in which it is not."
  fix: "Create a second index with the pattern operator class for the column type, or accept the scan. Check first whether the query is worth a second index on the same column."
- mistake: "Believing a B-tree leaves empty values out"
  why: "It is true of some other database systems and gets repeated as a general rule, so people add a dummy value to avoid nulls or write a query that cannot use the index."
  fix: "Measure it. An IS NULL condition on an indexed column here produces an index scan, and the entries are in the index like any others."
- mistake: "Adding a second index on a column that already has one"
  why: "The second index serves one query shape the first could not, which is a real reason, but it also doubles the write cost on that column and takes as much space again."
  fix: "Decide whether the query that needs it runs often enough to pay for it, and expect the planner to start using the new index for queries the old one was serving."
- mistake: "Ignoring the leaf density of a long-lived index"
  why: "Nothing reports it unless you ask, and a half-empty index gives correct answers at twice the page reads."
  fix: "Read the average leaf density for large indexes that see heavy updates. A fresh index is around ninety per cent; a figure in the forties means it should be rebuilt."
- mistake: "Expecting the tree to get much deeper as the table grows"
  why: "People reason from binary trees, where height grows with the logarithm base two, and conclude that a hundred times more rows is a much deeper tree."
  fix: "Each level multiplies capacity by a few hundred, so the height moves by one every few hundredfold. Two levels over half a million is three levels over a hundred million."
- mistake: "Looking for an index type to choose in MySQL"
  why: "The syntax accepts a using clause, which suggests there is a decision to make."
  fix: "InnoDB has one index type for ordinary tables and the catalog reports BTREE for all of them. The decision there is which columns to index, not which structure to use."
- mistake: "Reading SQLite's SCAN USING INDEX as a lookup"
  why: "The index name appears in the line, so it reads as though the index located something."
  fix: "SEARCH is the lookup and SCAN is the end-to-end read. A SCAN through the index is right for an ordered query and wrong for a filtered one."
```

## Practice

```task
id: bt-shape-of-a-tree
title: "Read the shape of an index out of the catalog"
goal: |
  Build a table and a B-tree on one text column, then record what the catalog says about the index: its stored definition, its height and page counts, the index types this server offers, and the operators the B-tree family on text contains.

  Work in `/home/learner/lab/bt-lab/one`. Create a table `xb_a` with a `bigserial` primary key `id` and a `text` column `email`, created `with (parallel_workers = 0)`, and fill it with 300,000 rows whose emails run from `user1@example.test` to `user300000@example.test`. Create an index `xb_a_email` on `email` and then `vacuum analyze` the table.

  Write these four files in that folder:

  - `shape.txt` from `pgstatindex('xb_a_email')`, one line, `tree_level|internal_pages|leaf_pages` with `-tA -F'|'`.
  - `def.txt`, the `indexdef` of `xb_a_email` from `pg_indexes`, one line, with `-tA`.
  - `ams.txt`, the `amname` of every row in `pg_am` whose `amtype` is `i`, ordered by name, with `-tA`.
  - `ops.txt`, the operators of the B-tree family for `text_ops` where both sides are `text`, as `amopopr::regoperator`, ordered by `amopstrategy`, with `-tA`.
folder: /home/learner/lab/bt-lab/one
setup: |
  mkdir -p /home/learner/lab/bt-lab/one
  rm -f /home/learner/lab/bt-lab/one/shape.txt /home/learner/lab/bt-lab/one/def.txt /home/learner/lab/bt-lab/one/ams.txt /home/learner/lab/bt-lab/one/ops.txt
  psql -q -c "drop table if exists xb_a" 2>/dev/null
  psql -q -c "create extension if not exists pgstattuple" 2>/dev/null
  true
hints:
  - "`pgstatindex` comes from the `pgstattuple` extension, which the setup has already created."
  - "The family for an operator class is its `opcfamily`, and the method is the `oid` of the `btree` row in `pg_am`."
  - "`amtype` is a single character: `i` for an index method and `t` for a table method."
checks:
  - name: "the index is two levels with 11 internal pages and 1478 leaves"
    run: cat /home/learner/lab/bt-lab/one/shape.txt
    expect: "2|11|1478"
  - name: "the stored definition names the btree method"
    run: cat /home/learner/lab/bt-lab/one/def.txt
    expect: "CREATE INDEX xb_a_email ON public.xb_a USING btree (email)"
  - name: "six index access methods are listed"
    run: tr '\n' ' ' < /home/learner/lab/bt-lab/one/ams.txt
    expect: "brin btree gin gist hash spgist"
  - name: "the family holds the five comparison operators"
    run: tr '\n' ' ' < /home/learner/lab/bt-lab/one/ops.txt
    expect: "<(text,text) <=(text,text) =(text,text) >=(text,text) >(text,text)"
solution: |
  mkdir -p /home/learner/lab/bt-lab/one
  cd /home/learner/lab/bt-lab/one
  psql -q -c "create table xb_a (id bigserial primary key, email text not null) with (parallel_workers = 0)" -c "insert into xb_a (email) select 'user' || g || '@example.test' from generate_series(1, 300000) g" -c "create index xb_a_email on xb_a (email)" -c "vacuum analyze xb_a"
  psql -tA -F'|' -c "select tree_level, internal_pages, leaf_pages from pgstatindex('xb_a_email')" > shape.txt
  psql -tA -c "select indexdef from pg_indexes where indexname = 'xb_a_email'" > def.txt
  psql -tA -c "select amname from pg_am where amtype = 'i' order by amname" > ams.txt
  psql -tA -c "select amopopr::regoperator from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'text_ops' and opcmethod = (select oid from pg_am where amname = 'btree')) and amoplefttype = 'text'::regtype and amoprighttype = 'text'::regtype order by amopstrategy" > ops.txt
  cat shape.txt def.txt ams.txt ops.txt
```

```task
id: bt-what-it-serves
title: "Four queries the index serves"
goal: |
  Show the four shapes a B-tree answers: equality, a range, an ordered read with no sort, and the extremes of the column. Then show that an empty value is in the index too.

  Work in `/home/learner/lab/bt-lab/two`. Create a table `xb_b` with a `bigserial` primary key `id`, a `text` column `email` and a nullable `text` column `note`, created `with (parallel_workers = 0)`. Fill it with 300,000 rows: the emails run from `user1@example.test` upward, and the note is empty for every seventh row and `note <n>` otherwise. Create `xb_b_email` on `email` and `xb_b_note` on `note`, then `vacuum analyze` the table.

  Write these five files in that folder, all plans taken with `explain (costs off)` through `psql -tAq`:

  - `eq.txt`, the first line of the plan for selecting `id` where `email` equals `user150000@example.test`.
  - `range.txt`, the first line of the plan for the same column `between` `user150000@example.test` and `user150003@example.test`.
  - `sort.txt`, two lines: the second line of the plan for `select email from xb_b order by email limit 5` with its leading arrow and spaces stripped, then the count of lines in that plan containing `Sort`.
  - `extreme.txt`, the count of lines containing `Index Only Scan` in the plan for `select min(email), max(email) from xb_b`.
  - `null.txt`, the second line of the plan for `select count(*) from xb_b where note is null`, with its leading arrow and spaces stripped.
folder: /home/learner/lab/bt-lab/two
setup: |
  mkdir -p /home/learner/lab/bt-lab/two
  rm -f /home/learner/lab/bt-lab/two/eq.txt /home/learner/lab/bt-lab/two/range.txt /home/learner/lab/bt-lab/two/sort.txt /home/learner/lab/bt-lab/two/extreme.txt /home/learner/lab/bt-lab/two/null.txt
  psql -q -c "drop table if exists xb_b" 2>/dev/null
  true
hints:
  - "`sed 's/^ *-> *//'` strips the arrow and indentation from a child node line."
  - "`grep -c` counts matching lines, and returns a non-zero status when the count is zero, so append `|| true` where that matters."
  - "The empty note is `case when g % 7 = 0 then null else 'note ' || g end`."
checks:
  - name: "equality uses the email index"
    run: cat /home/learner/lab/bt-lab/two/eq.txt
    expect: "Index Scan using xb_b_email on xb_b"
  - name: "the range uses the same index"
    run: cat /home/learner/lab/bt-lab/two/range.txt
    expect: "Index Scan using xb_b_email on xb_b"
  - name: "the ordered read is an index only scan with no sort"
    run: tr '\n' ' ' < /home/learner/lab/bt-lab/two/sort.txt
    expect: "Index Only Scan using xb_b_email on xb_b 0"
  - name: "min and max become two index only scans, and IS NULL uses the note index"
    run: cat /home/learner/lab/bt-lab/two/extreme.txt /home/learner/lab/bt-lab/two/null.txt | tr '\n' ' '
    expect: "2 Index Only Scan using xb_b_note on xb_b"
solution: |
  mkdir -p /home/learner/lab/bt-lab/two
  cd /home/learner/lab/bt-lab/two
  psql -q -c "create table xb_b (id bigserial primary key, email text not null, note text) with (parallel_workers = 0)" -c "insert into xb_b (email, note) select 'user' || g || '@example.test', case when g % 7 = 0 then null else 'note ' || g end from generate_series(1, 300000) g" -c "create index xb_b_email on xb_b (email)" -c "create index xb_b_note on xb_b (note)" -c "vacuum analyze xb_b"
  psql -tAq -c "explain (costs off) select id from xb_b where email = 'user150000@example.test'" | head -1 > eq.txt
  psql -tAq -c "explain (costs off) select id from xb_b where email between 'user150000@example.test' and 'user150003@example.test'" | head -1 > range.txt
  psql -tAq -c "explain (costs off) select email from xb_b order by email limit 5" | sed -n '2p' | sed 's/^ *-> *//' > sort.txt
  psql -tAq -c "explain (costs off) select email from xb_b order by email limit 5" | grep -c "Sort" >> sort.txt || true
  psql -tAq -c "explain (costs off) select min(email), max(email) from xb_b" | grep -c "Index Only Scan" > extreme.txt
  psql -tAq -c "explain (costs off) select count(*) from xb_b where note is null" | sed -n '2p' | sed 's/^ *-> *//' > null.txt
  cat eq.txt range.txt sort.txt extreme.txt null.txt
```

```task
id: bt-what-it-refuses
title: "Three it refuses, and the operator class that fixes one"
goal: |
  Show the three conditions a plain text index cannot serve, list the operator classes the type offers, and then fix the prefix search with a second index built on the pattern class.

  Work in `/home/learner/lab/bt-lab/three`. Create a table `xb_c` with a `bigserial` primary key `id` and a `text` column `email`, created `with (parallel_workers = 0)`, fill it with 300,000 rows whose emails run from `user1@example.test` upward, create `xb_c_email` on `email` and `vacuum analyze` the table.

  Write these four files in that folder, all plans taken with `explain (costs off)` through `psql -tAq`:

  - `no.txt`, three lines, the first line of the plan for each of: `email` not equal to `user1@example.test`, `email like '%@example.test'`, and `lower(email) = 'user7@example.test'`.
  - `classes.txt`, the `opcname` and `opcdefault` of every btree operator class whose `opcintype` is `text`, ordered by name, with `-tA -F'|'`.
  - `yes.txt`, after creating an index `xb_c_pat` on `email text_pattern_ops` and running `analyze`, the first line of the plan for `email like 'user1500%'`.
  - `cond.txt`, the second line of that same plan with its leading spaces stripped.
folder: /home/learner/lab/bt-lab/three
setup: |
  mkdir -p /home/learner/lab/bt-lab/three
  rm -f /home/learner/lab/bt-lab/three/no.txt /home/learner/lab/bt-lab/three/classes.txt /home/learner/lab/bt-lab/three/yes.txt /home/learner/lab/bt-lab/three/cond.txt
  psql -q -c "drop table if exists xb_c" 2>/dev/null
  true
hints:
  - "`opcintype` takes a type name cast with `::regtype`, and `opcmethod` is the `oid` of the `btree` row in `pg_am`."
  - "The operator class goes after the column name inside the parentheses of the create statement."
  - "`sed 's/^ *//'` strips leading spaces from the index condition line."
checks:
  - name: "all three conditions give a sequential scan"
    run: sort -u /home/learner/lab/bt-lab/three/no.txt | tr '\n' ' '
    expect: "Seq Scan on xb_c"
  - name: "three lines were recorded, not one"
    run: wc -l < /home/learner/lab/bt-lab/three/no.txt | tr -d ' '
    expect: "3"
  - name: "four operator classes with one default"
    run: tr '\n' ' ' < /home/learner/lab/bt-lab/three/classes.txt
    expect: "text_ops|t text_pattern_ops|f varchar_ops|f varchar_pattern_ops|f"
  - name: "the pattern index turns the prefix into a range scan"
    run: cat /home/learner/lab/bt-lab/three/yes.txt /home/learner/lab/bt-lab/three/cond.txt | tr '\n' ' '
    expect: "Index Scan using xb_c_pat on xb_c Index Cond: ((email ~>=~ 'user1500'::text) AND (email ~<~ 'user1501'::text))"
solution: |
  mkdir -p /home/learner/lab/bt-lab/three
  cd /home/learner/lab/bt-lab/three
  psql -q -c "create table xb_c (id bigserial primary key, email text not null) with (parallel_workers = 0)" -c "insert into xb_c (email) select 'user' || g || '@example.test' from generate_series(1, 300000) g" -c "create index xb_c_email on xb_c (email)" -c "vacuum analyze xb_c"
  psql -tAq -c "explain (costs off) select id from xb_c where email <> 'user1@example.test'" | head -1 > no.txt
  psql -tAq -c "explain (costs off) select id from xb_c where email like '%@example.test'" | head -1 >> no.txt
  psql -tAq -c "explain (costs off) select id from xb_c where lower(email) = 'user7@example.test'" | head -1 >> no.txt
  psql -tA -F'|' -c "select opcname, opcdefault from pg_opclass where opcmethod = (select oid from pg_am where amname = 'btree') and opcintype = 'text'::regtype order by opcname" > classes.txt
  psql -q -c "create index xb_c_pat on xb_c (email text_pattern_ops)" -c "analyze xb_c"
  psql -tAq -c "explain (costs off) select id from xb_c where email like 'user1500%'" | head -1 > yes.txt
  psql -tAq -c "explain (costs off) select id from xb_c where email like 'user1500%'" | sed -n '2p' | sed 's/^ *//' > cond.txt
  cat no.txt classes.txt yes.txt cond.txt
```
