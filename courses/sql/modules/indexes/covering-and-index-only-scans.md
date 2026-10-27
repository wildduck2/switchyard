---
id: covering-and-index-only-scans
title: "Covering indexes and index-only scans"
summary: "When every column a query needs is in the index, the server can answer without touching the table at all. This lesson gets that plan, adds columns to an index with INCLUDE to get it for more queries, and explains the one line that decides whether it was actually free."
minutes: 50
objectives:
  - Recognise an index-only scan and read its heap fetches
  - Explain the visibility map and why a vacuum changes the plan
  - Add INCLUDE columns to an index and get a wider query covered
  - State the three things an included column cannot do
  - Compare an INCLUDE column with the same column in the key
  - Find a covered query in a MySQL or SQLite plan
sources:
  - title: "PostgreSQL index-only scans and covering indexes"
    url: https://www.postgresql.org/docs/18/indexes-index-only-scans.html
  - title: "PostgreSQL CREATE INDEX"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
resources:
  - kind: reference
    title: "PostgreSQL visibility map"
    url: https://www.postgresql.org/docs/18/storage-vm.html
  - kind: reference
    title: "MySQL EXPLAIN extra information"
    url: https://dev.mysql.com/doc/refman/8.4/en/explain-output.html
  - kind: reference
    title: "SQLite covering indexes"
    url: https://www.sqlite.org/queryplanner.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every index scan so far has done two things: find the entries, then fetch the rows they point at. The second half is usually the expensive one, because the rows are scattered across the table in whatever order they were written.

If every column the query asks for is already in the index, the second half is unnecessary. The server can build the result out of the index entries and never open the table. That plan has a name, and getting it is sometimes a matter of adding one column to an index.

There is a catch, and it is specific to PostgreSQL, and it is the reason this lesson spends as long on a vacuum as on the index.

```console runnable
$ psql -q -c "drop table if exists co_t" -c "create table co_t (id bigserial primary key, customer_id int not null, status text not null, amount numeric(10,2) not null, created_at timestamp not null, note text) with (parallel_workers = 0)" -c "insert into co_t (customer_id, status, amount, created_at, note) select (g % 5000) + 1, case when g % 10 = 0 then 'open' else 'closed' end, ((g % 1000) + 0.5)::numeric(10,2), timestamp '2026-01-01 00:00:00' + (g * interval '1 minute'), 'note ' || g from generate_series(1, 500000) g" -c "analyze co_t" && psql -tA -F'|' -c "select customer_id, status, amount, created_at from co_t where id = 7" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('co_t')), (select relpages from pg_class where relname = 'co_t'), (select relallvisible from pg_class where relname = 'co_t')"
8|closed|7.50|2026-01-01 00:07:00
40 MB|5102|0
```

Half a million rows in five thousand pages, and one number to notice at the end: the count of pages known to contain only rows visible to everybody is zero.

## The plan without the catch

```console runnable
$ psql -q -c "create index co_c on co_t (customer_id)" -c "analyze co_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select customer_id from co_t where customer_id = 42"
Bitmap Heap Scan on co_t (actual rows=100.00 loops=1)
  Recheck Cond: (customer_id = 42)
  Heap Blocks: exact=100
  ->  Bitmap Index Scan on co_c (actual rows=100.00 loops=1)
        Index Cond: (customer_id = 42)
        Index Searches: 1
```

An index on the customer, a query that asks for nothing but the customer, and the plan still reads the table. This is the catch, and it is worth understanding before the feature.

An index entry says a row exists at a given place. It does not say whether that row is visible to the current transaction, because [[mvcc-and-vacuum]] keeps that information in the row itself, not in the index. A scan that never opened the table would therefore return rows that have been deleted and rows inserted by transactions that have not committed.

The way out is the visibility map, which holds two bits per page of the table, one of them saying every row on this page is visible to every transaction. If the entry points at such a page, the scan can trust it and skip the fetch. Nothing sets that bit except a vacuum, and this table has never been vacuumed, so the planner knows the scan would have to fetch every row and chooses the ordinary plan instead.

```console runnable
$ psql -q -c "vacuum co_t" && psql -tA -F'|' -c "select relpages, relallvisible from pg_class where relname = 'co_t'" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select customer_id from co_t where customer_id = 42"
5102|5102
Index Only Scan using co_c on co_t (actual rows=100.00 loops=1)
  Index Cond: (customer_id = 42)
  Heap Fetches: 0
  Index Searches: 1
```

One vacuum, every page marked, and the plan changes shape. The node is an index-only scan and the last line is the one that matters: zero heap fetches, so the table was not opened at all.

That line is the honest measure of this feature. A plan that says index-only scan with a large number of heap fetches is doing the same work as an index scan plus the bookkeeping of checking the map, and the number tells you the map is out of date rather than the index being wrong.

## When the index does not have the column

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select customer_id, amount from co_t where customer_id = 42"
Bitmap Heap Scan on co_t (actual rows=100.00 loops=1)
  Recheck Cond: (customer_id = 42)
  Heap Blocks: exact=100
  ->  Bitmap Index Scan on co_c (actual rows=100.00 loops=1)
        Index Cond: (customer_id = 42)
        Index Searches: 1
```

Add one column to the select list and the plan goes back to reading the table, because the amount is not in the index. This is the ordinary case and the reason the feature needs help.

## Carrying a column that is not part of the key

```console runnable
$ psql -q -c "create index co_ci on co_t (customer_id) include (amount)" -c "analyze co_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select customer_id, amount from co_t where customer_id = 42" && psql -tA -F'|' -c "select relname, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname in ('co_c', 'co_ci') order by relname"
Index Only Scan using co_ci on co_t (actual rows=100.00 loops=1)
  Index Cond: (customer_id = 42)
  Heap Fetches: 0
  Index Searches: 1
co_c|3368 kB
co_ci|15 MB
```

The same query, after adding the amount to the index as an included column, is an index-only scan with no heap fetches.

An included column is stored in the leaf entries and nowhere else. It is not part of the key, so the index is not sorted by it and no part of the tree above the leaves knows about it. It is there to be read out, and that is all it is there for.

The size is the price. Three and a half megabytes became fifteen, because every entry now carries a numeric value as well as an integer and a row pointer. An index that covers a wide query can easily be larger than the table.

## What an included column cannot do

```console runnable
$ psql -tAq -c "explain (costs off) select customer_id, amount from co_t where customer_id = 42 and amount > 500"
Index Only Scan using co_ci on co_t
  Index Cond: (customer_id = 42)
  Filter: (amount > '500'::numeric)
```

The condition on the amount is a filter, not an index condition. The scan still reads every entry for customer 42 and discards the ones that fail, which is cheap here because there are a hundred of them, and would not be cheap if there were a million.

```console runnable
$ psql -q -c "create index co_ck on co_t (customer_id, amount)" -c "analyze co_t" && psql -tA -F'|' -c "select relname, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname in ('co_ci', 'co_ck') order by relname" && psql -tAq -c "explain (costs off) select customer_id, amount from co_t where customer_id = 42 and amount > 500"
co_ci|15 MB
co_ck|15 MB
Index Only Scan using co_ck on co_t
  Index Cond: ((customer_id = 42) AND (amount > '500'::numeric))
```

The same two columns in the key instead, the same size to the kilobyte, and the condition on the amount is now part of the index condition. The scan starts at the first entry for that customer with an amount above five hundred, rather than reading them all and filtering.

```console runnable
$ psql -tAq -c "explain (costs off) select customer_id, amount from co_t where customer_id = 42 order by amount limit 5" && psql -q -c "drop index co_ck" && psql -tAq -c "explain (costs off) select customer_id, amount from co_t where customer_id = 42 order by amount limit 5"
Limit
  ->  Index Only Scan using co_ck on co_t
        Index Cond: (customer_id = 42)
Limit
  ->  Sort
        Sort Key: amount
        ->  Index Only Scan using co_ci on co_t
              Index Cond: (customer_id = 42)
```

And the same difference again for ordering. With the amount in the key the entries for one customer are in amount order, so the five cheapest are the first five entries. With the amount merely included there is no order to use and the server sorts.

So three things an included column cannot do: narrow a scan, supply an ordering, and enforce uniqueness. If a column can do those jobs and you want it in the index anyway, it belongs in the key.

The reasons to use `INCLUDE` are the ones that remain. A key column must have a `B-tree` operator class and an included column need not, which the next section shows. A unique index can carry extra columns without them becoming part of the uniqueness, which the section after that shows. And a key that is only as wide as the queries need stays narrower in the internal pages, which keeps the tree shallow; the included values live only in the leaves.

```console runnable
$ psql -tA -F'|' -c "select c.relname, i.indnatts, i.indnkeyatts from pg_index i join pg_class c on c.oid = i.indexrelid where i.indrelid = 'co_t'::regclass order by c.relname" && psql -tA -c "select indexdef from pg_indexes where indexname = 'co_ci'"
co_c|1|1
co_ci|2|1
co_t_pkey|1|1
CREATE INDEX co_ci ON public.co_t USING btree (customer_id) INCLUDE (amount)
```

The catalog counts both, and the difference between the two numbers is how many columns are along for the ride. The definition prints the included list after the key.

## A column that could not be a key

```console runnable
$ psql -q -c "alter table co_t add column doc json" -c "update co_t set doc = ('{\"n\": ' || id || '}')::json where id <= 1000" -c "vacuum analyze co_t" && psql -c "create index co_jk on co_t (doc)" ; psql -q -c "create index co_j on co_t (customer_id) include (doc)" && psql -tA -c "select indexdef from pg_indexes where indexname = 'co_j'"
ERROR:  data type json has no default operator class for access method "btree"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
CREATE INDEX co_j ON public.co_t USING btree (customer_id) INCLUDE (doc)
```

The document type has no default ordering, so it cannot be a key column of a B-tree: there is no operator class that says how to compare two of them. It can be included, because an included column is never compared.

This is the cleanest use of the feature. A query that looks up by one column and returns a document can be covered, and before `INCLUDE` existed there was no way to do it at all.

## Uniqueness with passengers

```console runnable
$ psql -q -c "create unique index co_u on co_t (created_at) include (amount)" && psql -tA -F'|' -c "select indnatts, indnkeyatts from pg_index where indexrelid = 'co_u'::regclass" && psql -tA -c "insert into co_t (customer_id, status, amount, created_at) values (1, 'open', 1.00, timestamp '2026-01-01 00:07:00')"
2|1
ERROR:  duplicate key value violates unique constraint "co_u"
DETAIL:  Key (created_at)=(2026-01-01 00:07:00) already exists.
```

A unique index with an included column enforces uniqueness on the key and nothing else. The catalog shows two columns of which one is a key, and an insert that repeats the key is rejected although the included value differs.

This is the second reason to reach for `INCLUDE`, and in practice the commonest. A unique index on an identifier that also carries the two columns the lookup returns gives a covered lookup and a constraint from one structure.

## The number to watch

```console runnable
$ psql -tA -F'|' -c "select relpages, relallvisible, relpages - relallvisible from pg_class where relname = 'co_t'" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from co_t"
5114|5103|11
Aggregate (actual rows=1.00 loops=1)
  ->  Index Only Scan using co_c on co_t (actual rows=500000.00 loops=1)
        Heap Fetches: 1177
        Index Searches: 1
```

Eleven pages out of five thousand are not marked, because the rows the lesson wrote a few commands ago have not been vacuumed yet, and those eleven pages hold one thousand one hundred and seventy-seven rows.

The count read the index rather than the table, which is why a count on a large table is usually a scan of the smallest index on it rather than of the table, and it still opened the table once for each of those rows. On a table that is written to constantly the map is never fully current, and an index-only scan on it is partly an index scan. That is not a reason to avoid the feature; it is the reason to read the heap fetches line before believing a measurement taken on a freshly vacuumed table.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select c.relname, pg_size_pretty(pg_relation_size(c.oid)) from pg_index i join pg_class c on c.oid = i.indexrelid where i.indrelid = 'co_t'::regclass order by c.relname" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('co_t')), pg_size_pretty(pg_indexes_size('co_t'))"
co_c|3368 kB
co_ci|15 MB
co_j|15 MB
co_t_pkey|11 MB
co_u|15 MB
40 MB|59 MB
```

Fifty-nine megabytes of indexes on a forty megabyte table, and three of those indexes are fifteen megabytes because each of them carries a value as well as a key. Covering is not free, and the right question is which queries run often enough to pay for it.

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists co_m" && mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table co_m (id bigint auto_increment primary key, customer_id int not null, amount decimal(10,2) not null, note varchar(64) not null) engine = innodb; insert into co_m (customer_id, amount, note) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select (n % 2000) + 1, ((n % 1000) + 0.5), concat('note ', n) from s; create index co_m_c on co_m (customer_id); analyze table co_m" > /dev/null && mysql learner -B -e "explain select customer_id from co_m where customer_id = 42" | cut -f5,7,12 && mysql learner -B -e "explain select customer_id, id from co_m where customer_id = 42" | cut -f5,7,12
type	key	Extra
ref	co_m_c	Using index
type	key	Extra
ref	co_m_c	Using index
```

MySQL reports a covered query in the extra column as using the index, and the first plan is the same case the lesson opened with.

The second plan is the structural difference worth knowing. InnoDB stores the rows inside the primary key's tree, so a secondary index entry holds the indexed columns and the primary key value rather than a pointer to a location. The primary key is therefore in every secondary index for free, and a query that asks for the indexed column and the identity is covered without anybody adding anything.

There is also no visibility map to worry about, because a secondary index entry carries enough information to decide the matter in most cases, and the rest is resolved through the undo log. The practical effect is that a covered query in MySQL stays covered without maintenance.

```console runnable
$ mysql learner -B -e "explain select customer_id, amount from co_m where customer_id = 42" | cut -f5,7,12 && mysql learner -N -B -e "create index co_m_i on co_m (customer_id) include (amount)"
type	key	Extra
ref	co_m_c	NULL
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'include (amount)' at line 1
```

A third column is not covered, and the clause to add it does not exist. MySQL has no `INCLUDE`.

```console runnable
$ mysql learner -N -B -e "create index co_m_k on co_m (customer_id, amount); analyze table co_m" > /dev/null && mysql learner -B -e "explain select customer_id, amount from co_m where customer_id = 42" | cut -f5,7,12 && mysql learner -B -e "explain select customer_id, note from co_m where customer_id = 42" | cut -f5,7,12
type	key	Extra
ref	co_m_k	Using index
type	key	Extra
ref	co_m_c	NULL
```

What it has instead is the key, which works and costs what it costs: the column is part of the sort order whether that is useful or not, and it is compared on every descent of the tree. For a column that would have been included this is a slightly worse index than PostgreSQL's, and for a column that could never be a key, such as a document, there is no index at all.

## SQLite

```console runnable
$ rm -rf /home/learner/lab/co-lab && mkdir -p /home/learner/lab/co-lab && sqlite3 /home/learner/lab/co-lab/co.db "create table cs_t (id integer primary key, customer_id int not null, amount real not null, note text not null)" "insert into cs_t (customer_id, amount, note) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select (n % 2000) + 1, (n % 1000) + 0.5, 'note ' || n from s" "create index cs_t_c on cs_t (customer_id)" "analyze" && sqlite3 /home/learner/lab/co-lab/co.db "explain query plan select customer_id from cs_t where customer_id = 42" && sqlite3 /home/learner/lab/co-lab/co.db "explain query plan select customer_id, amount from cs_t where customer_id = 42"
QUERY PLAN
`--SEARCH cs_t USING COVERING INDEX cs_t_c (customer_id=?)
QUERY PLAN
`--SEARCH cs_t USING INDEX cs_t_c (customer_id=?)
```

SQLite says it in the plan text. A covering index is a scan or search that never consults the table, and the word appears exactly when that is true.

```console runnable
$ sqlite3 /home/learner/lab/co-lab/co.db "create index cs_t_i on cs_t (customer_id) include (amount)" ; sqlite3 /home/learner/lab/co-lab/co.db "create index cs_t_k on cs_t (customer_id, amount)" "analyze" && sqlite3 /home/learner/lab/co-lab/co.db "explain query plan select customer_id, amount from cs_t where customer_id = 42" && sqlite3 /home/learner/lab/co-lab/co.db "explain query plan select customer_id, note from cs_t where customer_id = 42"
Error: in prepare, near "include": syntax error
  create index cs_t_i on cs_t (customer_id) include (amount)
                              error here ---^
QUERY PLAN
`--SEARCH cs_t USING COVERING INDEX cs_t_k (customer_id=?)
QUERY PLAN
`--SEARCH cs_t USING INDEX cs_t_k (customer_id=?)
```

The clause does not exist here either, and the answer is the same as MySQL's: put the column in the key. The last plan is the uncovered case, which looks identical apart from the missing word.

## What to take from this

An index-only scan answers a query out of the index without reading the table. Every column in the select list and in the conditions has to be in the index.

In PostgreSQL the plan is only possible where the visibility map says a page holds nothing but rows visible to everybody. A vacuum sets those bits, so the same query can be an ordinary index scan before a vacuum and an index-only scan after one.

The heap fetches line is the measure of how well that worked. Zero means the table was never opened; a large number means the map is out of date.

`INCLUDE` adds columns to the leaf entries without adding them to the key. They cannot narrow a scan, supply an ordering or take part in uniqueness.

Use `INCLUDE` for a column that has no ordering at all, for extra columns on a unique index, and to keep a key narrow. Use the key for a column the queries filter or sort on.

A covering index is bigger than the index it grew from, often several times bigger, and is maintained on every write to any of its columns.

MySQL puts the primary key in every secondary index, so a query returning the indexed column and the identity is covered already; it has no `INCLUDE` and no visibility problem. SQLite names a covering index in the plan and also has no `INCLUDE`.

```quiz
id: co-what-it-is
question: What makes an index-only scan possible?
options:
  - text: "Every column the query needs is in the index, so the table never has to be opened"
    correct: true
    explain: "Columns in the conditions count as well as those in the select list."
  - text: "The index is smaller than the table"
    explain: "Nearly every index is, and most queries still read the table."
  - text: "The query returns few rows"
    explain: "The number of rows does not decide it; the set of columns does."
  - text: "The index was built with a unique constraint"
    explain: "Uniqueness is unrelated."
```

```quiz
id: co-visibility
question: Why does PostgreSQL need the visibility map for this plan?
options:
  - text: "An index entry does not record whether its row is visible to the current transaction, and the map says which pages hold only rows visible to everybody"
    correct: true
    explain: "Without that assurance the scan would have to open the row to check."
  - text: "The map stores the column values the index does not have"
    explain: "It stores two bits per page and no values at all."
  - text: "The map is how the planner finds the index"
    explain: "Indexes are found in the catalog."
  - text: "It prevents two sessions scanning the same index at once"
    explain: "Nothing about locking is involved."
```

```quiz
id: co-vacuum
question: A query is an ordinary index scan today and an index-only scan tomorrow, with nothing changed in the schema. What happened?
options:
  - text: "A vacuum ran and marked pages all-visible, which made the index-only plan cheap enough to choose"
    correct: true
    explain: "Nothing else sets those bits."
  - text: "The statistics were refreshed"
    explain: "An analyze alone does not touch the visibility map."
  - text: "The table grew past a threshold"
    explain: "Size does not enable the plan."
  - text: "The index was rebuilt automatically"
    explain: "Nothing rebuilds indexes on its own."
```

```quiz
id: co-heap-fetches
question: A plan says index-only scan with a heap fetches count in the thousands. What does that mean?
options:
  - text: "The scan opened the table for those rows, because their pages are not marked all-visible"
    correct: true
    explain: "The saving is proportional to how current the map is."
  - text: "The index is corrupt and is being rechecked"
    explain: "Nothing about corruption is implied."
  - text: "Those rows were not in the index"
    explain: "Every row matched was found through the index."
  - text: "The plan was a mistake and an ordinary index scan would be faster"
    explain: "It may well be close, but the plan is legitimate; the map is simply behind."
```

```quiz
id: co-include-cannot
question: Which of these can an included column NOT do?
options:
  - text: "Narrow the scan through an index condition"
    correct: true
    explain: "It also cannot supply an ordering or take part in uniqueness."
  - text: "Be returned without reading the table"
    explain: "That is exactly what it is for."
  - text: "Hold a type with no ordering"
    explain: "That is one of the reasons to use the feature."
  - text: "Appear in the index definition"
    explain: "It appears there, after the key, in its own list."
```

```quiz
id: co-include-vs-key
question: When should a column go in the key rather than in INCLUDE?
options:
  - text: "When queries filter or sort on it, or it must take part in uniqueness"
    correct: true
    explain: "Those are the three jobs an included column cannot do."
  - text: "Always; INCLUDE is a legacy spelling"
    explain: "INCLUDE serves cases a key cannot, such as a type with no ordering."
  - text: "When the column is wide, to keep it out of the leaves"
    explain: "A key column is in the leaves as well, and in the internal pages too."
  - text: "When the index is unique"
    explain: "A unique index is the clearest case for INCLUDE, not against it."
```

```quiz
id: co-no-opclass
question: Why can a column of a type with no B-tree operator class still be included?
options:
  - text: "An included column is never compared, so no ordering for its type is needed"
    correct: true
    explain: "A key column has to be comparable; a passenger does not."
  - text: "The server converts it to text first"
    explain: "The value is stored as it is."
  - text: "It cannot; such a column is rejected in both positions"
    explain: "The lesson creates exactly that index."
  - text: "Only if the index is unique"
    explain: "Uniqueness is unrelated."
```

```quiz
id: co-mysql-pk
question: Why is `SELECT customer_id, id` covered by an InnoDB index on `customer_id` alone?
options:
  - text: "A secondary index entry holds the indexed columns and the primary key value, so the primary key is in every secondary index"
    correct: true
    explain: "That is also why a wide primary key makes every secondary index wider."
  - text: "MySQL adds the identity to the select list automatically"
    explain: "Nothing is added to the query."
  - text: "The identity is stored in the table header rather than the row"
    explain: "It is stored in the row, inside the primary key's tree."
  - text: "The optimiser rewrote it into a primary key lookup"
    explain: "The plan is a ref lookup on the secondary index."
```

```quiz
id: co-cost
question: What does a covering index cost?
options:
  - text: "Space in proportion to the extra columns, and maintenance on every write to any of them"
    correct: true
    explain: "The index in the lesson grew from three and a half megabytes to fifteen for one numeric column."
  - text: "Nothing; included columns are stored only once"
    explain: "They are stored once in the index and once in the table."
  - text: "A slower lookup, because entries are wider"
    explain: "Wider entries mean more leaf pages, but the tree depth barely moves; the real cost is space and write work."
  - text: "The loss of the ordinary index scan as an option"
    explain: "The same index serves both plans."
```

```mistakes
- mistake: "Measuring an index-only scan on a freshly vacuumed table and assuming production will match"
  why: "The test table is vacuumed, quiet and all-visible, so the heap fetches are zero."
  fix: "Read the heap fetches line on a table that is being written to. On a busy table the saving is real but smaller."
- mistake: "Expecting the plan before anything has vacuumed the table"
  why: "The index exists, the columns are right, and nothing says what is missing."
  fix: "Vacuum the table. Until the visibility map has bits set, the planner will not choose the plan."
- mistake: "Putting a column in INCLUDE and then filtering on it"
  why: "The column is in the index and the query is covered, so it feels like it should narrow the scan."
  fix: "It appears as a filter and every entry is still read. If the query filters on it, it belongs in the key."
- mistake: "Putting a column in INCLUDE and then ordering by it"
  why: "The same reasoning, and the plan still looks good because the scan is index-only."
  fix: "Look for the sort node. An included column has no order."
- mistake: "Adding columns to INCLUDE until every query is covered"
  why: "Each addition fixes one plan and the index is still one index."
  fix: "Every column is stored again and maintained on every update of it. Cover the queries that run constantly, not the ones that run nightly."
- mistake: "Forgetting that the conditions count too"
  why: "The select list is what the plan obviously needs."
  fix: "A column in the WHERE clause that is not in the index forces the table to be read as surely as one in the select list."
- mistake: "Expecting a count of all rows to be free"
  why: "An index-only scan on the smallest index is a good plan and it is what the server picks."
  fix: "It still reads every entry in that index, and one heap fetch for every row on a page that is not all-visible."
- mistake: "Treating MySQL's `Using index` as the same thing"
  why: "The wording suggests merely that an index was used."
  fix: "It means the query was answered from the index. An index that was used but not covering shows nothing in that column."
- mistake: "Looking for INCLUDE in MySQL or SQLite"
  why: "The clause is standard enough to look portable."
  fix: "Neither has it. Add the column to the key, and accept that a type with no ordering cannot be carried at all."
- mistake: "Assuming a covering index removes the need for the table"
  why: "The query never touches it."
  fix: "Every other query does, the rows live there, and the index is a copy that has to be kept in step."
```

## Practice

```task
id: co-the-visibility-map
title: "The vacuum that changes the plan"
goal: |
  Show that the same query gets two different plans either side of a vacuum, and that the table is still read when a column is missing.

  Work in `/home/learner/lab/co-lab/one`. Create a table `xc_a` with a `bigserial` primary key `id`, an `int` column `customer_id` and a `numeric(10,2)` column `amount`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where the customer is `g % 2000` plus one and the amount is `g % 1000` plus a half. Create `xc_a_c` on `(customer_id)` and run `analyze` on the table, with no vacuum.

  Write these four files in that folder:

  - `before.txt`, the first line of the plan for selecting the customer where the customer is 42, with leading spaces stripped.
  - `after.txt`, two lines: after a `vacuum`, the scan line and the heap fetches line of the same query measured with `explain (analyze, costs off, timing off, summary off, buffers off)`, with leading spaces stripped and the parenthesised actual figures removed from the scan line.
  - `vm.txt`, the word `covered` if `relallvisible` equals `relpages` for the table in `pg_class` and `not covered` otherwise.
  - `wide.txt`, the first line of the plan for selecting the customer and the amount where the customer is 42, with leading spaces stripped.

  Take the plans in `before.txt` and `wide.txt` with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/co-lab/one
setup: |
  mkdir -p /home/learner/lab/co-lab/one
  rm -f /home/learner/lab/co-lab/one/before.txt /home/learner/lab/co-lab/one/after.txt /home/learner/lab/co-lab/one/vm.txt /home/learner/lab/co-lab/one/wide.txt
  psql -q -c "drop table if exists xc_a" 2>/dev/null
  true
hints:
  - "Create the index and run analyze in the same command as the insert, and keep the vacuum for later."
  - "`sed 's/ (actual.*//'` removes the measured figures from a node line."
  - "Both wanted lines of the measured plan come out of one `grep -E`."
checks:
  - name: "without a visibility map the table is read"
    run: cat /home/learner/lab/co-lab/one/before.txt
    expect: "Bitmap Heap Scan on xc_a"
  - name: "after the vacuum the table is not opened at all"
    run: tr '\n' ' ' < /home/learner/lab/co-lab/one/after.txt
    expect: "Index Only Scan using xc_a_c on xc_a Heap Fetches: 0"
  - name: "the vacuum marked every page"
    run: cat /home/learner/lab/co-lab/one/vm.txt
    expect: "covered"
  - name: "a column outside the index brings the table back"
    run: cat /home/learner/lab/co-lab/one/wide.txt
    expect: "Bitmap Heap Scan on xc_a"
solution: |
  mkdir -p /home/learner/lab/co-lab/one
  cd /home/learner/lab/co-lab/one
  psql -q -c "create table xc_a (id bigserial primary key, customer_id int not null, amount numeric(10,2) not null) with (parallel_workers = 0)" -c "insert into xc_a (customer_id, amount) select (g % 2000) + 1, ((g % 1000) + 0.5)::numeric(10,2) from generate_series(1, 200000) g" -c "create index xc_a_c on xc_a (customer_id)" -c "analyze xc_a"
  psql -tAq -c "explain (costs off) select customer_id from xc_a where customer_id = 42" | sed -n '1p' | sed 's/^ *//' > before.txt
  psql -q -c "vacuum xc_a"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select customer_id from xc_a where customer_id = 42" | grep -E "Index Only Scan|Heap Fetches" | sed 's/^ *//' | sed 's/ (actual.*//' > after.txt
  psql -tA -c "select case when relallvisible = relpages then 'covered' else 'not covered' end from pg_class where relname = 'xc_a'" > vm.txt
  psql -tAq -c "explain (costs off) select customer_id, amount from xc_a where customer_id = 42" | sed -n '1p' | sed 's/^ *//' > wide.txt
  cat before.txt after.txt vm.txt wide.txt
```

```task
id: co-include-against-the-key
title: "A passenger and a key column"
goal: |
  Put the same column in an index twice, once as a passenger and once as part of the key, and measure the difference.

  Work in `/home/learner/lab/co-lab/two`. Create a table `xc_b` with a `bigserial` primary key `id`, an `int` column `customer_id` and a `numeric(10,2)` column `amount`, created `with (parallel_workers = 0)`, and fill it with 200,000 rows the same way as the first task. Create `xc_b_i` on `(customer_id) include (amount)` and `vacuum analyze` the table.

  Write these four files:

  - `cover.txt`, the first line of the plan for selecting the customer and the amount where the customer is 42, with leading spaces stripped.
  - `filter.txt`, two lines: the count of lines containing `Filter` in the plan for that query with `and amount > 500` added, first with only `xc_b_i`, then after creating `xc_b_k` on `(customer_id, amount)` and re-analysing.
  - `sort.txt`, two lines: the count of lines containing `Sort Key` in the plan for that query ordered by the amount with a limit of five, in the same two states and the same order.
  - `cat.txt`, the `indnatts` and `indnkeyatts` of `xc_b_i` from `pg_index`, separated by a bar.

  Take every plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/co-lab/two
setup: |
  mkdir -p /home/learner/lab/co-lab/two
  rm -f /home/learner/lab/co-lab/two/cover.txt /home/learner/lab/co-lab/two/filter.txt /home/learner/lab/co-lab/two/sort.txt /home/learner/lab/co-lab/two/cat.txt
  psql -q -c "drop table if exists xc_b" 2>/dev/null
  true
hints:
  - "Write the two counts for the first state before creating the second index, and the two for the second state after."
  - "`grep -c` exits non-zero when it counts nothing, so finish those commands with `|| true`."
  - "`pg_index` takes the index by its name cast to `regclass`."
checks:
  - name: "the passenger covers the query"
    run: cat /home/learner/lab/co-lab/two/cover.txt
    expect: "Index Only Scan using xc_b_i on xc_b"
  - name: "a passenger is filtered and a key column is a condition"
    run: tr '\n' ' ' < /home/learner/lab/co-lab/two/filter.txt
    expect: "1 0"
  - name: "a passenger cannot supply an ordering"
    run: tr '\n' ' ' < /home/learner/lab/co-lab/two/sort.txt
    expect: "1 0"
  - name: "the catalog counts the key columns separately"
    run: cat /home/learner/lab/co-lab/two/cat.txt
    expect: "2|1"
solution: |
  mkdir -p /home/learner/lab/co-lab/two
  cd /home/learner/lab/co-lab/two
  psql -q -c "create table xc_b (id bigserial primary key, customer_id int not null, amount numeric(10,2) not null) with (parallel_workers = 0)" -c "insert into xc_b (customer_id, amount) select (g % 2000) + 1, ((g % 1000) + 0.5)::numeric(10,2) from generate_series(1, 200000) g" -c "create index xc_b_i on xc_b (customer_id) include (amount)" -c "vacuum analyze xc_b"
  psql -tAq -c "explain (costs off) select customer_id, amount from xc_b where customer_id = 42" | sed -n '1p' | sed 's/^ *//' > cover.txt
  psql -tAq -c "explain (costs off) select customer_id, amount from xc_b where customer_id = 42 and amount > 500" | grep -c "Filter" > filter.txt || true
  psql -tAq -c "explain (costs off) select customer_id, amount from xc_b where customer_id = 42 order by amount limit 5" | grep -c "Sort Key" > sort.txt || true
  psql -q -c "create index xc_b_k on xc_b (customer_id, amount)" -c "analyze xc_b"
  psql -tAq -c "explain (costs off) select customer_id, amount from xc_b where customer_id = 42 and amount > 500" | grep -c "Filter" >> filter.txt || true
  psql -tAq -c "explain (costs off) select customer_id, amount from xc_b where customer_id = 42 order by amount limit 5" | grep -c "Sort Key" >> sort.txt || true
  psql -tA -F'|' -c "select indnatts, indnkeyatts from pg_index where indexrelid = 'xc_b_i'::regclass" > cat.txt
  cat cover.txt filter.txt sort.txt cat.txt
```

```task
id: co-covering-elsewhere
title: "The passenger that cannot be a key, and the engines without one"
goal: |
  Record the one case only INCLUDE can serve, and how the other two engines report a covered query.

  Work in `/home/learner/lab/co-lab/three`.

  In PostgreSQL, create `xc_c` with a `bigserial` primary key `id`, an `int` column `customer_id` and a `json` column `doc`, and fill it with 100 rows numbered from one whose document is empty. Write `pg.txt`, two lines: the word `accepted` or `rejected` for an index on `(doc)`, then for an index on `(customer_id) include (doc)`.

  In MySQL, create `xc_m` with a `bigint auto_increment` primary key `id`, an `int` column `customer_id` and a `decimal(10,2)` column `amount`, engine InnoDB, fill it with 100,000 rows where the customer is `n % 2000` plus one and the amount is `n % 1000` plus a half, create `xc_m_c` on `(customer_id)` and analyze the table. Write `my.txt`, three lines: the extra column of the plan for selecting the customer, then the customer and the identity, then the customer and the amount, each where the customer is 42 and each taken as the twelfth column of a tab separated plan. Write `myerr.txt`, the word `accepted` or `rejected` for an index on `(customer_id) include (amount)`.

  In SQLite, in a database `xc.db`, create `xs_c` with an `integer primary key` `id`, an `int` `customer_id` and a `real` `amount`, fill it with 100,000 rows the same way, create `xs_c_c` on `(customer_id)` and analyze. Write `sq.txt`, two lines: the count of lines containing `COVERING` in the plan for selecting the customer, then for the customer and the amount.
folder: /home/learner/lab/co-lab/three
setup: |
  mkdir -p /home/learner/lab/co-lab/three
  rm -f /home/learner/lab/co-lab/three/pg.txt /home/learner/lab/co-lab/three/my.txt /home/learner/lab/co-lab/three/myerr.txt /home/learner/lab/co-lab/three/sq.txt /home/learner/lab/co-lab/three/xc.db
  psql -q -c "drop table if exists xc_c" 2>/dev/null
  mysql learner -N -B -e "drop table if exists xc_m" 2>/dev/null
  true
hints:
  - "An `if` around each statement with its error discarded gives you the accepted or rejected answer."
  - "A shell loop over the three select lists keeps the three MySQL plans in one command."
  - "`grep -c` exits non-zero when it counts nothing, so finish those commands with `|| true`."
checks:
  - name: "a document cannot be a key and can be a passenger"
    run: tr '\n' ' ' < /home/learner/lab/co-lab/three/pg.txt
    expect: "rejected accepted"
  - name: "MySQL covers the indexed column and the identity"
    run: tr '\n' ' ' < /home/learner/lab/co-lab/three/my.txt
    expect: "Using index Using index NULL"
  - name: "MySQL has no INCLUDE"
    run: cat /home/learner/lab/co-lab/three/myerr.txt
    expect: "rejected"
  - name: "SQLite names a covering index in the plan"
    run: tr '\n' ' ' < /home/learner/lab/co-lab/three/sq.txt
    expect: "1 0"
solution: |
  mkdir -p /home/learner/lab/co-lab/three
  cd /home/learner/lab/co-lab/three
  psql -q -c "create table xc_c (id bigserial primary key, customer_id int not null, doc json not null)" -c "insert into xc_c (customer_id, doc) select g, ('{}')::json from generate_series(1, 100) g"
  if psql -q -c "create index xc_c_d on xc_c (doc)" 2>/dev/null; then echo accepted > pg.txt; else echo rejected > pg.txt; fi
  if psql -q -c "create index xc_c_i on xc_c (customer_id) include (doc)" 2>/dev/null; then echo accepted >> pg.txt; else echo rejected >> pg.txt; fi
  mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table xc_m (id bigint auto_increment primary key, customer_id int not null, amount decimal(10,2) not null) engine = innodb; insert into xc_m (customer_id, amount) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select (n % 2000) + 1, ((n % 1000) + 0.5) from s; create index xc_m_c on xc_m (customer_id); analyze table xc_m" > /dev/null
  for q in "customer_id" "customer_id, id" "customer_id, amount"; do mysql learner -B -e "explain select $q from xc_m where customer_id = 42" | cut -f12 | tail -1; done > my.txt
  if mysql learner -N -B -e "create index xc_m_i on xc_m (customer_id) include (amount)" 2>/dev/null; then echo accepted > myerr.txt; else echo rejected > myerr.txt; fi
  sqlite3 xc.db "create table xs_c (id integer primary key, customer_id int not null, amount real not null)" "insert into xs_c (customer_id, amount) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select (n % 2000) + 1, (n % 1000) + 0.5 from s" "create index xs_c_c on xs_c (customer_id)" "analyze"
  sqlite3 xc.db "explain query plan select customer_id from xs_c where customer_id = 42" | grep -c "COVERING" > sq.txt || true
  sqlite3 xc.db "explain query plan select customer_id, amount from xs_c where customer_id = 42" | grep -c "COVERING" >> sq.txt || true
  cat pg.txt my.txt myerr.txt sq.txt
```
