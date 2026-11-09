---
id: order-and-nulls-in-indexes
title: "Order and NULLs in indexes"
summary: "An index is sorted in one direction with the empty values at one end, and both facts are invisible until an ORDER BY disagrees with them. This lesson finds the four orderings a plain index serves for free, the ones it cannot serve at any price, and the two words you add to the index to get them back."
minutes: 45
objectives:
  - Explain why a single-column index serves both ascending and descending order
  - Recognise the plan for an ORDER BY whose directions do not match the index
  - Build an index with DESC on one column and prove the sort disappeared
  - Say where empty values sit by default in each direction
  - Add NULLS FIRST to an index and name the two orderings it buys
  - Read the direction and null placement of an index out of the catalog
sources:
  - title: "PostgreSQL indexes and ORDER BY"
    url: https://www.postgresql.org/docs/18/indexes-ordering.html
  - title: "PostgreSQL CREATE INDEX"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
resources:
  - kind: reference
    title: "PostgreSQL pg_index"
    url: https://www.postgresql.org/docs/18/catalog-pg-index.html
  - kind: reference
    title: "MySQL descending indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/descending-indexes.html
  - kind: reference
    title: "SQLite CREATE INDEX"
    url: https://www.sqlite.org/lang_createindex.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A B-tree is sorted, and sorted means two things that nobody writes down: a direction, and a place to put the rows whose value is missing. Both are decided when the index is created, both have defaults, and both are invisible until a query asks for an order that disagrees with them.

When that happens the server does not fail and does not warn. It sorts, which is correct and can be hundreds of times slower than not sorting. This lesson makes the disagreement visible and then fixes it.

Half a million rows, a score, a name, and a timestamp that is missing on one row in four.

```console runnable
$ mkdir -p /home/learner/lab/on-lab && cd /home/learner/lab/on-lab && psql -q -c "drop table if exists on_t" -c "create table on_t (id bigserial primary key, score int not null, name text not null, closed_at timestamp) with (parallel_workers = 0)" -c "insert into on_t (score, name, closed_at) select g % 1000, 'name' || g, case when g % 4 = 0 then null else timestamp '2026-01-01 00:00:00' + (g * interval '1 minute') end from generate_series(1, 500000) g" -c "create index on_a on on_t (score)" -c "vacuum analyze on_t" && psql -tA -F'|' -c "select count(*), count(closed_at), count(*) - count(closed_at), pg_size_pretty(pg_relation_size('on_a')) from on_t"
500000|375000|125000|3600 kB
```

```console runnable
$ psql -tA -c "select indexdef from pg_indexes where indexname = 'on_a'" && psql -tA -F'|' -c "select indoption, indnatts from pg_index where indexrelid = 'on_a'::regclass"
CREATE INDEX on_a ON public.on_t USING btree (score)
0|1
```

The definition says nothing about direction or empty values, because the statement that created it said nothing either. The catalog records the choice all the same, in one number per column, and that number is zero.

Two bits live in it. The first means descending, the second means empty values first. Zero is therefore ascending with the empty values last, which is what you get when you say nothing at all.

## One column needs no second index

```console runnable
$ psql -tAq -c "explain (costs off) select score from on_t order by score limit 10" && psql -tAq -c "explain (costs off) select score from on_t order by score desc limit 10"
Limit
  ->  Index Only Scan using on_a on on_t
Limit
  ->  Index Only Scan Backward using on_a on on_t
```

Ascending reads the index forwards and descending reads it backwards, and neither plan has a sort. A B-tree is a doubly linked list of leaf pages, so walking it from the far end costs the same as walking it from the near end.

This is the first thing to know about descending indexes, because it removes most of the reasons people create them. For a single column, an index built descending can answer exactly the same set of queries as one built ascending, at exactly the same cost. Creating both is creating one index too many.

## Two columns in the same direction

```console runnable
$ psql -q -c "create index on_b on on_t (score, name)" -c "analyze on_t" && psql -tAq -c "explain (costs off) select score, name from on_t order by score, name limit 10" && psql -tAq -c "explain (costs off) select score, name from on_t order by score desc, name desc limit 10"
Limit
  ->  Index Only Scan using on_b on on_t
Limit
  ->  Index Only Scan Backward using on_b on on_t
```

Still no sort, in either direction. An index on two columns ascending read backwards gives both columns descending, so a query that wants everything descending is served by the same index.

## Two columns in different directions

```console runnable
$ psql -tAq -c "explain (costs off) select score, name from on_t order by score, name desc limit 10"
Limit
  ->  Incremental Sort
        Sort Key: score, name DESC
        Presorted Key: score
        ->  Index Only Scan using on_b on on_t
```

Here is where it stops. The query wants score ascending and name descending, and no reading direction of this index produces that: forwards gives ascending and ascending, backwards gives descending and descending.

The plan is better than a plain sort, because the first column still matches. The server reads the index in order, which gives it the scores in ascending order, and sorts the names within each group of equal scores. That is the incremental sort from the previous lesson, and the presorted key line names the part the index supplied.

On this data it is a good plan. Change the first column to one with few distinct values and the groups get large, and an incremental sort over a thousand-row group is a sort.

## An index that matches

```console runnable
$ psql -q -c "create index on_c on on_t (score, name desc)" -c "analyze on_t" && psql -tAq -c "explain (costs off) select score, name from on_t order by score, name desc limit 10" && psql -tAq -c "explain (costs off) select score, name from on_t order by score desc, name limit 10"
Limit
  ->  Index Only Scan using on_c on on_t
Limit
  ->  Index Only Scan Backward using on_c on on_t
```

One index, built with the second column descending, and the sort is gone. The second plan is the mirror image: score descending with name ascending is this index read backwards, so that ordering is free too.

A pair of orderings, then, not one. Any index serves the ordering it was built for and the exact reverse of it, where reversing means flipping every column at once.

```console runnable
$ psql -tA -c "select indexdef from pg_indexes where indexname in ('on_b', 'on_c') order by indexname" && psql -tA -F'|' -c "select c.relname, i.indoption from pg_index i join pg_class c on c.oid = i.indexrelid where c.relname in ('on_b', 'on_c') order by c.relname"
CREATE INDEX on_b ON public.on_t USING btree (score, name)
CREATE INDEX on_c ON public.on_t USING btree (score, name DESC)
on_b|0 0
on_c|0 3
```

The definitions now differ by one word, and the catalog numbers differ by one column. The second index reports three for its second column, which is one plus two: descending, and empty values first.

That is worth pausing on. Writing `DESC` changed the null placement as well, because the default for a descending column is empty values first. The defaults are chosen so that reversing an ordering reverses everything about it, which is consistent and still surprises people who wrote `DESC` and expected nothing else to move.

## Where the empty values go

```console runnable
$ psql -tA -c "select coalesce(closed_at::text, 'null') from on_t order by closed_at limit 3" && echo -- && psql -tA -c "select coalesce(closed_at::text, 'null') from on_t order by closed_at desc limit 3" && echo -- && psql -tA -c "select coalesce(closed_at::text, 'null') from on_t order by closed_at nulls first limit 3"
2026-01-01 00:01:00
2026-01-01 00:02:00
2026-01-01 00:03:00
--
null
null
null
--
null
null
null
```

Ascending, the empty values are last, so the first row is the earliest timestamp. Descending, they are first. Asking for them first in ascending order is also allowed, and that third query is the one that costs something.

This is the ordering half of what [[querying-rows]] established about empty values. The placement is part of the sort order, not a property of the data.

## Two orderings served, two not

```console runnable
$ psql -q -c "create index on_d on on_t (closed_at)" -c "analyze on_t" && psql -tAq -c "explain (costs off) select closed_at from on_t order by closed_at limit 10" && psql -tAq -c "explain (costs off) select closed_at from on_t order by closed_at desc limit 10"
Limit
  ->  Index Only Scan using on_d on on_t
Limit
  ->  Index Only Scan Backward using on_d on on_t
```

An index on the timestamp, and the two default orderings are free as usual.

```console runnable
$ psql -tAq -c "explain (costs off) select closed_at from on_t order by closed_at nulls first limit 10" && psql -tAq -c "explain (costs off) select closed_at from on_t order by closed_at desc nulls last limit 10"
Limit
  ->  Sort
        Sort Key: closed_at NULLS FIRST
        ->  Seq Scan on on_t
Limit
  ->  Sort
        Sort Key: closed_at DESC NULLS LAST
        ->  Seq Scan on on_t
```

The other two are not, and the plans say so plainly: a sort over a sequential scan, with the sort key spelling out the exact ordering that nothing could supply. Ascending with empty values first, and descending with them last, are the two combinations no reading direction of this index produces.

## An index for the other two

```console runnable
$ psql -q -c "create index on_e on on_t (closed_at nulls first)" -c "analyze on_t" && psql -tAq -c "explain (costs off) select closed_at from on_t order by closed_at nulls first limit 10" && psql -tA -c "select indexdef from pg_indexes where indexname = 'on_e'"
Limit
  ->  Index Only Scan using on_e on on_t
CREATE INDEX on_e ON public.on_t USING btree (closed_at NULLS FIRST)
```

Two words in the definition, and the ordering that needed a sort of half a million rows is now ten rows read off the front of an index.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select indexrelname, pg_size_pretty(pg_relation_size(indexrelid)) from pg_stat_user_indexes where relname = 'on_t' order by indexrelname" && psql -tA -F'|' -c "select c.relname, i.indoption from pg_index i join pg_class c on c.oid = i.indexrelid where c.relnamespace = 'public'::regnamespace and c.relname like 'on#_%' escape '#' order by c.relname"
on_a|3600 kB
on_b|15 MB
on_c|15 MB
on_d|9096 kB
on_e|9096 kB
on_t_pkey|11 MB
on_a|0
on_b|0 0
on_c|0 3
on_d|0
on_e|2
on_t_pkey|0
```

Two pairs of indexes, and each pair is the same size to the kilobyte. A descending index is not bigger, not slower to build and not slower to read; it holds the same entries in the opposite order. It costs what any index costs, which is space and write time, and nothing more.

The numbers in the second listing are the catalog column from the start of the lesson, now with four different values across these indexes. Zero is ascending with empty values last. Two is ascending with them first. Three is descending with them first, which is what `DESC` alone gives you. One, which is not here, would be descending with them last.

```console runnable
$ for q in "order by closed_at" "order by closed_at desc" "order by closed_at nulls first" "order by closed_at desc nulls last"; do psql -tAq -c "explain (costs off) select closed_at from on_t $q limit 10" | sed -n '2p' | sed 's/^ *-> *//'; done
Index Only Scan using on_d on on_t
Index Only Scan Backward using on_d on on_t
Index Only Scan using on_e on on_t
Index Only Scan Backward using on_e on on_t
```

Four orderings, two indexes, and each index serving the ordering it was built for and its exact reverse. That table is the whole subject.

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists on_m" && mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table on_m (id bigint auto_increment primary key, score int not null, name varchar(32) not null, closed_at datetime) engine = innodb; insert into on_m (score, name, closed_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select n % 1000, concat('name', n), case when n % 4 = 0 then null else timestamp '2026-01-01 00:00:00' + interval n minute end from s; create index on_m_a on on_m (score, name desc); analyze table on_m" && mysql learner -B -e "select index_name, seq_in_index, column_name, collation from information_schema.statistics where table_schema = 'learner' and table_name = 'on_m' order by index_name, seq_in_index"
learner.on_m	analyze	status	OK
INDEX_NAME	SEQ_IN_INDEX	COLUMN_NAME	COLLATION
on_m_a	1	score	A
on_m_a	2	name	D
PRIMARY	1	id	A
```

The direction is recorded per column as a collation letter: `A` for ascending and `D` for descending. A descending index here is a real one, stored in that order, which has been true since 8.0; before that the syntax was accepted and silently ignored, which is worth knowing when you meet an old schema.

```console runnable
$ mysql learner -B -e "explain select score, name from on_m order by score, name desc limit 10" | cut -f5,7,12 && mysql learner -B -e "explain select score, name from on_m order by score, name limit 10" | cut -f5,7,12
type	key	Extra
index	on_m_a	Using index
type	key	Extra
index	on_m_a	Using index; Using filesort
```

The word to look for in the extra column is `filesort`, which is MySQL's name for sorting outside the index. The first query matches the index and has no filesort. The second asks for both columns ascending, which this index cannot give in either direction, and the server sorted.

```console runnable
$ mysql learner -B -e "explain select score, name from on_m order by score desc, name limit 10" | cut -f5,7,12 && mysql learner -N -B -e "select score, name from on_m order by score, name nulls last limit 1" 2>&1 | head -2
type	key	Extra
index	on_m_a	Backward index scan; Using index
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'nulls last limit 1' at line 1
```

Reading backwards is reported as a backward index scan, and the second command is the null placement story in one line: the syntax does not exist. MySQL has no `NULLS FIRST` or `NULLS LAST`, in an index or in an `ORDER BY`. Empty values sort first in ascending order and last in descending order, always, and the way to move them is to order by an expression that tests for them first.

## SQLite

```console runnable
$ cd /home/learner/lab/on-lab && rm -f on.db && sqlite3 on.db "create table on_s (id integer primary key, score int not null, name text not null, closed_at text)" && sqlite3 on.db "insert into on_s (score, name, closed_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select n % 1000, 'name' || n, case when n % 4 = 0 then null else datetime('2026-01-01 00:00:00', '+' || n || ' minutes') end from s" && sqlite3 on.db "create index on_s_a on on_s (score, name desc)" && sqlite3 on.db "analyze" && sqlite3 on.db "select sql from sqlite_master where name = 'on_s_a'"
CREATE INDEX on_s_a on on_s (score, name desc)
```

```console runnable
$ sqlite3 /home/learner/lab/on-lab/on.db "explain query plan select score, name from on_s order by score, name desc limit 10" && sqlite3 /home/learner/lab/on-lab/on.db "explain query plan select score, name from on_s order by score desc, name asc limit 10" && sqlite3 /home/learner/lab/on-lab/on.db "explain query plan select score, name from on_s order by score, name asc limit 10"
QUERY PLAN
`--SCAN on_s USING COVERING INDEX on_s_a
QUERY PLAN
`--SCAN on_s USING COVERING INDEX on_s_a
QUERY PLAN
|--SCAN on_s USING COVERING INDEX on_s_a
`--USE TEMP B-TREE FOR LAST TERM OF ORDER BY
```

Three plans. The first matches the index, the second is its exact reverse, and the third asks for both columns ascending. The phrase to look for is the temporary B-tree, which is SQLite's name for a sort, and notice that it says the last term of the order by: the index gave it the first column and it sorted only the second, which is the incremental sort idea under another name.

```console runnable
$ sqlite3 /home/learner/lab/on-lab/on.db "explain query plan select closed_at from on_s order by closed_at nulls last limit 10" && sqlite3 /home/learner/lab/on-lab/on.db "create index on_s_c on on_s (closed_at nulls last)" ; sqlite3 /home/learner/lab/on-lab/on.db "create index on_s_d on on_s (closed_at desc)" && sqlite3 /home/learner/lab/on-lab/on.db "explain query plan select closed_at from on_s order by closed_at desc limit 10"
QUERY PLAN
|--SCAN on_s
`--USE TEMP B-TREE FOR ORDER BY
Error: in prepare, unsupported use of NULLS LAST
QUERY PLAN
`--SCAN on_s USING COVERING INDEX on_s_d
```

And the null placement, which SQLite half supports. The ordering works in a query, as the temporary B-tree shows, but the index cannot be built that way: `NULLS LAST` in a `CREATE INDEX` is rejected. A descending index is accepted, as the last plan shows. So SQLite gives you direction in the index and null placement only in the query.

## What to take from this

An index has a direction and a null placement, both decided at creation and both with defaults, and the catalog records them as two bits per column.

A single-column index serves both directions, because a B-tree can be read backwards. Never create a descending copy of one.

A multicolumn index serves the ordering it was built for and the exact reverse of it, where reversing flips every column. Mixed directions need an index with the mixed directions written into it.

An ordering that does not match produces a sort, or an incremental sort when a leading prefix matches, and neither is reported as an error.

Ascending puts the empty values last and descending puts them first. Writing `DESC` moves the nulls as well, because the default follows the direction.

The two orderings a plain index cannot serve are ascending with empty values first and descending with them last. An index with `NULLS FIRST` serves exactly those two.

MySQL records direction as a collation letter and has no null placement syntax at all. SQLite takes direction in an index but rejects null placement there.

```quiz
id: on-single-column
question: Why does a single-column ascending index serve ORDER BY ... DESC with no sort?
options:
  - text: "The leaf pages are a doubly linked list, so the server can walk the index from the far end at the same cost"
    correct: true
    explain: "The plan says Index Scan Backward, and there is no sort node."
  - text: "The server keeps a second copy of the index in the reverse order"
    explain: "One index is one structure; nothing is duplicated."
  - text: "It sorts the rows, but the sort is too small to appear in the plan"
    explain: "Every sort appears in the plan, however small."
  - text: "Descending order is rewritten into ascending order by the parser"
    explain: "The ordering requested is the ordering returned; only the direction of the scan changed."
```

```quiz
id: on-mixed-directions
question: An index is built on (score, name) and a query asks for score ascending, name descending. What happens?
options:
  - text: "No reading direction gives that combination, so the server sorts, although the matching first column reduces it to an incremental sort"
    correct: true
    explain: "Forwards gives ascending and ascending; backwards gives descending and descending."
  - text: "The index serves it, because each column can be read in its own direction"
    explain: "The index is one sorted sequence of keys; the columns cannot be walked independently."
  - text: "The query fails, because the ordering does not match any index"
    explain: "A missing index is never an error; the server sorts instead."
  - text: "The server builds the matching index automatically"
    explain: "Nothing creates indexes during a query."
```

```quiz
id: on-reverse-pair
question: Which set of orderings does an index built on (a, b DESC) serve without sorting?
options:
  - text: "a ascending with b descending, and a descending with b ascending"
    correct: true
    explain: "An index serves the ordering it was built for and its exact reverse, where reversing flips every column."
  - text: "Only a ascending with b descending"
    explain: "Reading the index backwards gives the mirror image for free."
  - text: "All four combinations of directions over the two columns"
    explain: "The two same-direction combinations need a different index."
  - text: "Any ordering that mentions a or b"
    explain: "An ordering by b alone shares no prefix with the key."
```

```quiz
id: on-default-placement
question: Where do empty values sit in each direction by default?
options:
  - text: "Last in ascending order and first in descending order"
    correct: true
    explain: "The default follows the direction, so reversing an ordering reverses everything about it."
  - text: "First in both directions, because missing values compare as smallest"
    explain: "They are treated as larger than any value for ordering, which is why they come last ascending."
  - text: "Last in both directions, because they are not real values"
    explain: "Descending puts them first; the lesson shows it."
  - text: "Wherever the physical rows happen to put them"
    explain: "Placement is part of the sort order and is fully defined."
```

```quiz
id: on-desc-moves-nulls
question: An index column is declared DESC and nothing else. What is its null placement?
options:
  - text: "Empty values first, because the default placement follows the direction"
    correct: true
    explain: "The catalog records three for that column, which is the descending bit plus the nulls-first bit."
  - text: "Empty values last, because that is the default everywhere"
    explain: "Nulls last is the default for ascending only."
  - text: "Undefined until a query specifies it"
    explain: "The index is a physical order; it cannot be undefined."
  - text: "The same as the previous column in the index"
    explain: "Each column carries its own two bits."
```

```quiz
id: on-two-not-served
question: Which two orderings can a plain ascending index on one column never serve without a sort?
options:
  - text: "Ascending with empty values first, and descending with empty values last"
    correct: true
    explain: "Forwards gives ascending with them last; backwards gives descending with them first."
  - text: "Ascending and descending, when the column is nullable"
    explain: "Both of those are served; the lesson measures them."
  - text: "Any ordering, once the column contains an empty value"
    explain: "Empty values are in the index and do not stop it serving an order."
  - text: "Orderings with a LIMIT, because the limit is applied first"
    explain: "A limit above an index scan is what makes the scan stop early; it never prevents the ordering."
```

```quiz
id: on-indoption
question: A pg_index row reports an option of 2 for a column. What does that mean?
options:
  - text: "Ascending, with empty values first"
    correct: true
    explain: "Bit one is descending and bit two is nulls first, so 2 alone is ascending with nulls first."
  - text: "Descending, with empty values last"
    explain: "That combination is 1."
  - text: "Two columns are indexed"
    explain: "The column count is a separate field; this value is per column."
  - text: "The index was built with two passes"
    explain: "Nothing about the build is recorded there."
```

```quiz
id: on-mysql-filesort
question: What does `Using filesort` in a MySQL plan mean?
options:
  - text: "The server sorted the rows outside the index, because no index could supply the requested order"
    correct: true
    explain: "Its absence on the matching query is the proof that the index order was used."
  - text: "The sort spilled to disk"
    explain: "The name suggests it, but the sort may be entirely in memory; it only means a sort happened."
  - text: "The index was read from a file rather than from memory"
    explain: "All reads come from files through the buffer pool; that is not what the word reports."
  - text: "The query sorted a temporary table created for a join"
    explain: "A temporary table is reported separately as Using temporary."
```

```quiz
id: on-sqlite-nulls
question: What does SQLite accept in a CREATE INDEX?
options:
  - text: "A direction such as DESC, but not NULLS FIRST or NULLS LAST"
    correct: true
    explain: "The null placement is accepted in an ORDER BY and rejected in an index definition."
  - text: "Both direction and null placement, like PostgreSQL"
    explain: "The index statement with NULLS LAST is rejected in this lesson."
  - text: "Neither, because its indexes are always ascending"
    explain: "A descending index is created successfully and used by the matching query."
  - text: "Null placement, but not direction"
    explain: "The opposite of what the lesson measures."
```

```mistakes
- mistake: "Creating a descending copy of a single-column index"
  why: "A query orders by that column descending and the obvious fix is an index that matches. It is already matched: the server reads the existing index backwards."
  fix: "Check the plan first. If it says Index Scan Backward with no sort, the index you have is the index you need."
- mistake: "Expecting an index on (a, b) to serve a ascending with b descending"
  why: "Both columns are in the index and both appear in the ordering, so it looks covered."
  fix: "An index serves its own ordering and the exact reverse. Mixed directions need an index that spells them out."
- mistake: "Writing DESC on a column and not expecting the nulls to move"
  why: "The keyword looks like it is only about direction, and in an ORDER BY the null placement is usually left to the default without anybody noticing."
  fix: "Remember that the default placement follows the direction. Write the placement explicitly in the index when it matters."
- mistake: "Reading an Incremental Sort as a matched index"
  why: "The plan has an index scan in it and the result comes back ordered, so the index looks sufficient."
  fix: "The presorted key line names the part the index supplied. Everything after that is being sorted, and how expensive that is depends on how large the groups are."
- mistake: "Assuming a sort is reported as a problem"
  why: "Nothing warns, nothing errors, and the result is correct, so an ordering that cannot use an index can sit in production for years."
  fix: "Look for the sort node. A sort over a sequential scan under a small limit is the signature of an ordering nobody indexed."
- mistake: "Indexing a nullable column for ORDER BY without thinking about the empty values"
  why: "The index serves the two default orderings, which is usually what is wanted, and the other two fail silently."
  fix: "Decide where the empty rows should appear in the result, and build the index for that placement if it is not the default one."
- mistake: "Looking for NULLS LAST in MySQL"
  why: "Every other engine in this course has it, so it reads as a portable part of the language."
  fix: "MySQL has no such clause anywhere. Order by a test for the empty value first, and accept that this gives a sort unless you index that expression."
- mistake: "Putting NULLS LAST in a SQLite CREATE INDEX"
  why: "The clause works in an ORDER BY in the same database, so it looks supported."
  fix: "It is rejected in an index definition. Direction is available there; placement is not."
- mistake: "Treating a descending index as more expensive"
  why: "It sounds like extra work, and nothing in the documentation contradicts that impression directly."
  fix: "Compare the sizes. The two indexes in this lesson are identical to the kilobyte, and they build and read at the same speed."
- mistake: "Adding a DESC index for a query that has no LIMIT"
  why: "Matching the ordering looks like a win in every case."
  fix: "Without a limit the server reads the whole result anyway, and a sort of that result may be cheaper than reading every row through an index. The ordering indexes pay for themselves on top-N queries."
```

## Practice

```task
id: on-direction-in-the-key
title: "Two columns, two directions"
goal: |
  Show the three outcomes a two-column ordering can have, then build the index that removes the sort.

  Work in `/home/learner/lab/on-lab/one`. Create a table `xo_a` with a `bigserial` primary key `id`, an `int` column `a` and a `text` column `b`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where `a` is `g % 500` and `b` is `b` followed by `g`. Create `xo_a_i` on `(a, b)` and `vacuum analyze` the table.

  Write these four files in that folder. Take every plan with `explain (costs off)` through `psql -tAq`, and every query selects `a, b` with `limit 10`:

  - `same.txt`, two lines: the second line of the plan for `order by a, b` and for `order by a desc, b desc`, each with its arrow and leading spaces stripped.
  - `mixed.txt`, the sort key and presorted key lines of the plan for `order by a, b desc`, with leading spaces stripped.
  - `fixed.txt`, two lines: after creating `xo_a_j` on `(a, b desc)` and re-analysing, the second line of the plan for `order by a, b desc` stripped the same way, then the count of lines in that plan containing `Sort`.
  - `def.txt`, the `indexdef` of `xo_a_j` from `pg_indexes`.
folder: /home/learner/lab/on-lab/one
setup: |
  mkdir -p /home/learner/lab/on-lab/one
  rm -f /home/learner/lab/on-lab/one/same.txt /home/learner/lab/on-lab/one/mixed.txt /home/learner/lab/on-lab/one/fixed.txt /home/learner/lab/on-lab/one/def.txt
  psql -q -c "drop table if exists xo_a" 2>/dev/null
  true
hints:
  - "`sed 's/^ *-> *//'` strips both the arrow and the indentation from a child node line."
  - 'Both wanted lines come out of one plan with `grep -E "Sort Key|Presorted Key"`.'
  - "`grep -c` exits non-zero when it counts nothing, so finish that command with `|| true`."
checks:
  - name: "the same direction on both columns is served forwards and backwards"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/one/same.txt
    expect: "Index Only Scan using xo_a_i on xo_a Index Only Scan Backward using xo_a_i on xo_a"
  - name: "mixed directions sort the second column within each value of the first"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/one/mixed.txt
    expect: "Sort Key: a, b DESC Presorted Key: a"
  - name: "the matching index removes the sort"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/one/fixed.txt
    expect: "Index Only Scan using xo_a_j on xo_a 0"
  - name: "the definition records the direction"
    run: cat /home/learner/lab/on-lab/one/def.txt
    expect: "CREATE INDEX xo_a_j ON public.xo_a USING btree (a, b DESC)"
solution: |
  mkdir -p /home/learner/lab/on-lab/one
  cd /home/learner/lab/on-lab/one
  psql -q -c "create table xo_a (id bigserial primary key, a int not null, b text not null) with (parallel_workers = 0)" -c "insert into xo_a (a, b) select g % 500, 'b' || g from generate_series(1, 200000) g" -c "create index xo_a_i on xo_a (a, b)" -c "vacuum analyze xo_a"
  psql -tAq -c "explain (costs off) select a, b from xo_a order by a, b limit 10" | sed -n '2p' | sed 's/^ *-> *//' > same.txt
  psql -tAq -c "explain (costs off) select a, b from xo_a order by a desc, b desc limit 10" | sed -n '2p' | sed 's/^ *-> *//' >> same.txt
  psql -tAq -c "explain (costs off) select a, b from xo_a order by a, b desc limit 10" | grep -E "Sort Key|Presorted Key" | sed 's/^ *//' > mixed.txt
  psql -q -c "create index xo_a_j on xo_a (a, b desc)" -c "analyze xo_a"
  psql -tAq -c "explain (costs off) select a, b from xo_a order by a, b desc limit 10" | sed -n '2p' | sed 's/^ *-> *//' > fixed.txt
  psql -tAq -c "explain (costs off) select a, b from xo_a order by a, b desc limit 10" | grep -c "Sort" >> fixed.txt || true
  psql -tA -c "select indexdef from pg_indexes where indexname = 'xo_a_j'" > def.txt
  cat same.txt mixed.txt fixed.txt def.txt
```

```task
id: on-where-the-empty-rows-go
title: "The four orderings of a nullable column"
goal: |
  Find which of the four orderings of one nullable column a plain index serves, then add the index that serves the other two.

  Work in `/home/learner/lab/on-lab/two`. Create a table `xo_b` with a `bigserial` primary key `id` and a nullable `timestamp` column `closed_at`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where the timestamp is empty for every fourth row and `2026-01-01 00:00:00` plus `g` minutes otherwise. Create `xo_b_i` on `(closed_at)` and `vacuum analyze` the table.

  The four orderings are `order by closed_at`, the same with `desc`, the same with `nulls first`, and `desc nulls last`. Write these four files:

  - `ends.txt`, two lines: the first value of `coalesce(closed_at::text, 'null')` ordered ascending, then the same ordered descending.
  - `plans.txt`, four lines: for each of the four orderings in that order, the second line of the plan with its arrow and leading spaces stripped.
  - `after.txt`, the same four lines after creating `xo_b_j` on `(closed_at nulls first)` and re-analysing.
  - `opt.txt`, the `relname` and `indoption` of the two indexes from `pg_index` joined to `pg_class`, ordered by name, with `-tA -F'|'`.

  Take every plan with `explain (costs off)` through `psql -tAq`, selecting `closed_at` with `limit 10`.
folder: /home/learner/lab/on-lab/two
setup: |
  mkdir -p /home/learner/lab/on-lab/two
  rm -f /home/learner/lab/on-lab/two/ends.txt /home/learner/lab/on-lab/two/plans.txt /home/learner/lab/on-lab/two/after.txt /home/learner/lab/on-lab/two/opt.txt
  psql -q -c "drop table if exists xo_b" 2>/dev/null
  true
hints:
  - "A shell loop over the four ordering clauses keeps the four plans in one command."
  - "`indoption` is an array, so it prints with braces stripped as a space separated list."
  - "The index that serves the other two orderings is the one built with `nulls first`."
checks:
  - name: "ascending starts at a value and descending starts at an empty one"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/two/ends.txt
    expect: "2026-01-01 00:01:00 null"
  - name: "the plain index serves two of the four and sorts for the others"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/two/plans.txt
    expect: "Index Only Scan using xo_b_i on xo_b Index Only Scan Backward using xo_b_i on xo_b Sort Sort"
  - name: "the second index serves the other two"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/two/after.txt
    expect: "Index Only Scan using xo_b_i on xo_b Index Only Scan Backward using xo_b_i on xo_b Index Only Scan using xo_b_j on xo_b Index Only Scan Backward using xo_b_j on xo_b"
  - name: "the catalog records the null placement as a bit"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/two/opt.txt
    expect: "xo_b_i|0 xo_b_j|2"
solution: |
  mkdir -p /home/learner/lab/on-lab/two
  cd /home/learner/lab/on-lab/two
  psql -q -c "create table xo_b (id bigserial primary key, closed_at timestamp) with (parallel_workers = 0)" -c "insert into xo_b (closed_at) select case when g % 4 = 0 then null else timestamp '2026-01-01 00:00:00' + (g * interval '1 minute') end from generate_series(1, 200000) g" -c "create index xo_b_i on xo_b (closed_at)" -c "vacuum analyze xo_b"
  psql -tA -c "select coalesce(closed_at::text, 'null') from xo_b order by closed_at limit 1" > ends.txt
  psql -tA -c "select coalesce(closed_at::text, 'null') from xo_b order by closed_at desc limit 1" >> ends.txt
  for q in "order by closed_at" "order by closed_at desc" "order by closed_at nulls first" "order by closed_at desc nulls last"; do psql -tAq -c "explain (costs off) select closed_at from xo_b $q limit 10" | sed -n '2p' | sed 's/^ *-> *//' ; done > plans.txt
  psql -q -c "create index xo_b_j on xo_b (closed_at nulls first)" -c "analyze xo_b"
  for q in "order by closed_at" "order by closed_at desc" "order by closed_at nulls first" "order by closed_at desc nulls last"; do psql -tAq -c "explain (costs off) select closed_at from xo_b $q limit 10" | sed -n '2p' | sed 's/^ *-> *//' ; done > after.txt
  psql -tA -F'|' -c "select c.relname, i.indoption from pg_index i join pg_class c on c.oid = i.indexrelid where c.relname in ('xo_b_i', 'xo_b_j') order by c.relname" > opt.txt
  cat ends.txt plans.txt after.txt opt.txt
```

```task
id: on-the-other-two-engines
title: "Direction and placement in MySQL and SQLite"
goal: |
  Record how the other two engines answer the same two questions.

  Work in `/home/learner/lab/on-lab/three`.

  In MySQL, create `xo_m` with a `bigint auto_increment` primary key `id`, an `int` column `score` and a `varchar(32)` column `name`, engine InnoDB. Fill it with 100,000 rows where the score is `n % 500` and the name is `name` followed by `n`, create `xo_m_i` on `(score, name desc)` and analyze the table. Then write:

  - `coll.txt`, one line, the `collation` column of the two index rows in `information_schema.statistics` for that index in key order, joined by a single space.
  - `my.txt`, two lines: the extra column of the plan for `order by score, name desc limit 10`, then for `order by score, name limit 10`. Both queries select `score, name`.

  In SQLite, in a database `xo.db`, create `xo_s` with an `integer primary key` `id`, an `int` `score`, a `text` `name` and a nullable `text` `closed_at`. Fill it with 100,000 rows the same way, with the timestamp empty for every fourth row, create `xo_s_i` on `(score, name desc)` and analyze. Then write:

  - `sq.txt`, two lines: the count of lines containing `TEMP B-TREE` in the plan for `order by score, name desc limit 10`, then for `order by score, name asc limit 10`.
  - `err.txt`, the single word `accepted` or `rejected` according to whether `create index xo_s_n on xo_s (closed_at nulls last)` succeeds.
folder: /home/learner/lab/on-lab/three
setup: |
  mkdir -p /home/learner/lab/on-lab/three
  rm -f /home/learner/lab/on-lab/three/coll.txt /home/learner/lab/on-lab/three/my.txt /home/learner/lab/on-lab/three/sq.txt /home/learner/lab/on-lab/three/err.txt /home/learner/lab/on-lab/three/xo.db
  mysql learner -N -B -e "drop table if exists xo_m" 2>/dev/null
  true
hints:
  - "The extra column is the twelfth of a tab separated MySQL plan, and the first line of that output is a header."
  - "`paste -sd' ' -` joins lines with a space and leaves no space at the end."
  - "An `if` around the create statement with its output discarded gives you the accepted or rejected answer."
checks:
  - name: "MySQL records the direction of each column as a letter"
    run: cat /home/learner/lab/on-lab/three/coll.txt
    expect: "A D"
  - name: "the matching order avoids a filesort and the other one does not"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/three/my.txt
    expect: "Using index Using index; Using filesort"
  - name: "SQLite sorts only when the directions do not match"
    run: tr '\n' ' ' < /home/learner/lab/on-lab/three/sq.txt
    expect: "0 1"
  - name: "SQLite refuses a null placement in an index"
    run: cat /home/learner/lab/on-lab/three/err.txt
    expect: "rejected"
solution: |
  mkdir -p /home/learner/lab/on-lab/three
  cd /home/learner/lab/on-lab/three
  mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table xo_m (id bigint auto_increment primary key, score int not null, name varchar(32) not null) engine = innodb; insert into xo_m (score, name) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select n % 500, concat('name', n) from s; create index xo_m_i on xo_m (score, name desc); analyze table xo_m" > /dev/null
  mysql learner -N -B -e "select collation from information_schema.statistics where table_schema = 'learner' and table_name = 'xo_m' and index_name = 'xo_m_i' order by seq_in_index" | paste -sd' ' - > coll.txt
  mysql learner -B -e "explain select score, name from xo_m order by score, name desc limit 10" | cut -f12 | tail -1 > my.txt
  mysql learner -B -e "explain select score, name from xo_m order by score, name limit 10" | cut -f12 | tail -1 >> my.txt
  sqlite3 xo.db "create table xo_s (id integer primary key, score int not null, name text not null, closed_at text)"
  sqlite3 xo.db "insert into xo_s (score, name, closed_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select n % 500, 'name' || n, case when n % 4 = 0 then null else datetime('2026-01-01 00:00:00', '+' || n || ' minutes') end from s"
  sqlite3 xo.db "create index xo_s_i on xo_s (score, name desc)"
  sqlite3 xo.db "analyze"
  sqlite3 xo.db "explain query plan select score, name from xo_s order by score, name desc limit 10" | grep -c "TEMP B-TREE" > sq.txt || true
  sqlite3 xo.db "explain query plan select score, name from xo_s order by score, name asc limit 10" | grep -c "TEMP B-TREE" >> sq.txt || true
  if sqlite3 xo.db "create index xo_s_n on xo_s (closed_at nulls last)" 2>/dev/null; then echo accepted > err.txt; else echo rejected > err.txt; fi
  cat coll.txt my.txt sq.txt err.txt
```
