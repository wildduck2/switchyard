---
id: multicolumn-indexes
title: "Multicolumn indexes"
summary: "An index on three columns is not three indexes. It is one sorted list of three-column keys, and the order you wrote them in decides which queries it can answer. This lesson reads that order out of five plans, measures what putting a range column first costs, and shows where PostgreSQL 18 now bends the leftmost-prefix rule it used to enforce."
minutes: 50
objectives:
  - State which prefixes of a composite index a query can use
  - Read the growing index condition in a plan as the prefix the query matched
  - Recognise a skip scan and the one property of the leading column that allows it
  - Match an ORDER BY to the index key order, and read an incremental sort
  - Order the columns of a composite index by putting equality before range
  - Compare one composite index against two single-column indexes on the same query
sources:
  - title: "PostgreSQL multicolumn indexes"
    url: https://www.postgresql.org/docs/18/indexes-multicolumn.html
  - title: "PostgreSQL indexes and ORDER BY"
    url: https://www.postgresql.org/docs/18/indexes-ordering.html
resources:
  - kind: reference
    title: "PostgreSQL combining multiple indexes"
    url: https://www.postgresql.org/docs/18/indexes-bitmap-scans.html
  - kind: reference
    title: "MySQL multiple-column indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/multiple-column-indexes.html
  - kind: reference
    title: "SQLite query planner and multi-column indexes"
    url: https://www.sqlite.org/optoverview.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

An index on three columns is one structure, not three. It holds a sorted list of keys, and each key is the three values stuck together in the order you named them. Everything in this lesson follows from that one sentence.

The usual picture is a phone book sorted by surname and then first name. You can find everybody called Okafor, and you can find Amara Okafor, because both questions start at the left of the key. You cannot find everybody called Amara, because the book is not sorted by first name and the Amaras are scattered through it from the first page to the last.

That is the leftmost prefix rule, and until recently it was the whole story. PostgreSQL 18 bends it in one specific case, which this lesson measures rather than skips, because somebody reading an older article will tell you it cannot happen.

Half a million orders, five thousand customers, four statuses.

```console runnable
$ mkdir -p /home/learner/lab/mc-lab && cd /home/learner/lab/mc-lab && psql -q -c "drop table if exists mc_t" -c "create table mc_t (id bigserial primary key, customer_id int not null, status text not null, created_at timestamp not null, amount numeric(10,2) not null) with (parallel_workers = 0)" -c "insert into mc_t (customer_id, status, created_at, amount) select (g % 5000) + 1, case when g % 1000 = 0 then 'refunded' when g % 10 = 0 then 'cancelled' when g % 3 = 0 then 'pending' else 'paid' end, timestamp '2026-01-01 00:00:00' + ((g % 100000) * interval '1 minute'), ((g % 9999)::numeric / 100) from generate_series(1, 500000) g" -c "create index mc_a on mc_t (customer_id, status, created_at)" -c "vacuum analyze mc_t" && psql -tA -F'|' -c "select (select count(*) from mc_t), (select count(distinct customer_id) from mc_t), (select count(distinct status) from mc_t), pg_size_pretty(pg_table_size('mc_t')), pg_size_pretty(pg_relation_size('mc_a'))"
500000|5000|4|33 MB|11 MB
```

Thirty-three megabytes of table and eleven of index. The index is a single object with three columns in it, and the catalog will show them in order.

```console runnable
$ psql -tA -c "select indexdef from pg_indexes where indexname = 'mc_a'" && psql -tA -F'|' -c "select attnum, attname, format_type(atttypid, atttypmod) from pg_attribute where attrelid = 'mc_a'::regclass and attnum > 0 order by attnum"
CREATE INDEX mc_a ON public.mc_t USING btree (customer_id, status, created_at)
1|customer_id|integer
2|status|text
3|created_at|timestamp without time zone
```

The column numbers are the key order: customer first, then status, then the timestamp. Changing that order produces a different index with different abilities and exactly the same size, which is why the order is the only interesting decision when you create one.

## The prefixes it serves

```console runnable
$ psql -tAq -c "explain (costs off) select id from mc_t where customer_id = 777" && psql -tAq -c "explain (costs off) select id from mc_t where customer_id = 777 and status = 'paid'" && psql -tAq -c "explain (costs off) select id from mc_t where customer_id = 777 and status = 'paid' and created_at >= timestamp '2026-02-01 00:00:00'"
Bitmap Heap Scan on mc_t
  Recheck Cond: (customer_id = 777)
  ->  Bitmap Index Scan on mc_a
        Index Cond: (customer_id = 777)
Bitmap Heap Scan on mc_t
  Recheck Cond: ((customer_id = 777) AND (status = 'paid'::text))
  ->  Bitmap Index Scan on mc_a
        Index Cond: ((customer_id = 777) AND (status = 'paid'::text))
Bitmap Heap Scan on mc_t
  Recheck Cond: ((customer_id = 777) AND (status = 'paid'::text) AND (created_at >= '2026-02-01 00:00:00'::timestamp without time zone))
  ->  Bitmap Index Scan on mc_a
        Index Cond: ((customer_id = 777) AND (status = 'paid'::text) AND (created_at >= '2026-02-01 00:00:00'::timestamp without time zone))
```

Three queries, three plans, and the line to read is the index condition. The first query constrained the leading column and the condition has one clause. The second constrained two and the condition has two. The third constrained all three and the condition has three.

That growth is the whole mechanism. Each clause narrows the range of keys the server has to look at, because the keys are sorted by those columns in that order. A query that constrains the first two columns is looking at one contiguous stretch of the index; a query that constrains all three is looking at a smaller stretch inside it.

The node here is a bitmap heap scan rather than a plain index scan because a customer has a hundred orders scattered across the table, and reading a hundred rows is cheaper page by page than one at a time. That choice belongs to [[explain-and-the-planner]]; the index condition is the same either way.

## And the ones it does not

```console runnable
$ psql -tAq -c "explain (costs off) select id from mc_t where status = 'refunded'" && psql -tAq -c "explain (costs off) select id from mc_t where created_at >= timestamp '2026-03-10 00:00:00'"
Seq Scan on mc_t
  Filter: (status = 'refunded'::text)
Seq Scan on mc_t
  Filter: (created_at >= '2026-03-10 00:00:00'::timestamp without time zone)
```

Two sequential scans. The first query constrained the second column with nothing on the first, the second constrained the third column with nothing on the first two, and neither can start anywhere useful in a structure sorted by customer.

This is the rule to carry: a query uses a leading prefix of the key, or it does not use the index. An index on three columns serves queries on the first column, on the first two, and on all three. It does not serve the second column alone, or the third alone, or the second and third together.

## A gap in the middle

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select id from mc_t where customer_id = 777 and created_at >= timestamp '2026-02-01 00:00:00'"
Bitmap Heap Scan on mc_t (actual rows=55.00 loops=1)
  Recheck Cond: ((customer_id = 777) AND (created_at >= '2026-02-01 00:00:00'::timestamp without time zone))
  Heap Blocks: exact=55
  ->  Bitmap Index Scan on mc_a (actual rows=55.00 loops=1)
        Index Cond: ((customer_id = 777) AND (created_at >= '2026-02-01 00:00:00'::timestamp without time zone))
        Index Searches: 2
```

This one constrained the first and third columns and skipped the middle one, and the index was used with both of them in the condition.

Nothing is contradicting the rule. The leading column is pinned to one value, so the server knows exactly where that customer's keys begin and end. Inside that stretch the keys are sorted by status and then by timestamp, so the timestamp condition cannot define the boundaries of the scan, but it can still be checked against each index entry without going near the table.

The line that says how it was done is the search count. Two searches means the server descended the tree twice rather than once, stepping over the statuses it did not need. That is the same machinery as the next section, used on a small scale.

## When the leading column has few values

```console runnable
$ psql -q -c "create index mc_g on mc_t (status, created_at)" -c "analyze mc_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select id from mc_t where created_at >= timestamp '2026-03-10 00:00:00'"
Bitmap Heap Scan on mc_t (actual rows=10400.00 loops=1)
  Recheck Cond: (created_at >= '2026-03-10 00:00:00'::timestamp without time zone)
  Heap Blocks: exact=92
  ->  Bitmap Index Scan on mc_g (actual rows=10400.00 loops=1)
        Index Cond: (created_at >= '2026-03-10 00:00:00'::timestamp without time zone)
        Index Searches: 4
```

Here is the case that breaks the old rule. A new index leads with status, the query says nothing at all about status, and the index was used anyway.

The search count says four, which is the number of distinct statuses in the table. The server enumerated the values of the leading column and ran one range search per value, stitching the results together. This is a skip scan, and PostgreSQL 18 is the first version that does it.

It did not happen for the first index in this lesson, and that is the part worth remembering. Skipping costs one descent of the tree per distinct value of the leading column. Four descents to answer a query is a bargain; five thousand descents, which is what the customer column would need, is more work than reading the table from end to end, and the planner knows the distinct count from its statistics.

So the rule for a modern PostgreSQL is a little longer than the old one. A query uses a leading prefix of the key; or it leaves a leading column unconstrained and that column has few enough distinct values for the server to enumerate them. Design for the first and treat the second as a rescue.

## Ordering

```console runnable
$ psql -q -c "drop index mc_g" -c "analyze mc_t" && psql -tAq -c "explain (costs off) select id, status, created_at from mc_t order by customer_id, status, created_at limit 10"
Limit
  ->  Index Scan using mc_a on mc_t
```

No sort node. The query asked for the whole table ordered by the three key columns in key order, and the index is already in that order, so the server walked it and stopped after ten rows.

```console runnable
$ psql -tAq -c "explain (costs off) select id, status, created_at from mc_t order by customer_id, created_at limit 10" && psql -tAq -c "explain (costs off) select id, status, created_at from mc_t order by status, created_at limit 10"
Limit
  ->  Incremental Sort
        Sort Key: customer_id, created_at
        Presorted Key: customer_id
        ->  Index Scan using mc_a on mc_t
Limit
  ->  Sort
        Sort Key: status, created_at
        ->  Seq Scan on mc_t
```

Two plans, and the first is the more interesting one. Ordering by the first and third columns is not the index order, but the first column is, so the server used the index for that part and sorted only within each group of equal customers. That is what the incremental sort node is, and the presorted key line names the part it got for free. It is a genuinely good plan: it never has to hold more than one customer's rows in memory.

The second plan has none of that. Ordering by the second and third columns shares no prefix with the key, so the index offers nothing, and the server read the whole table and sorted it.

## Equality first, then the range

The order of the columns is the design, and there is one rule that decides most of it. Here is the measurement behind it. The query pins one customer and asks for a range of timestamps; the two candidate indexes hold the same two columns in opposite orders.

```console runnable
$ psql -q -c "create index mc_d on mc_t (created_at, customer_id)" -c "analyze mc_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from mc_t where customer_id = 777 and created_at >= timestamp '2026-02-01 00:00:00'" > /dev/null && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from mc_t where customer_id = 777 and created_at >= timestamp '2026-02-01 00:00:00'" | sed '/^Planning:/,$d'
Bitmap Heap Scan on mc_t (actual rows=55.00 loops=1)
  Recheck Cond: ((customer_id = 777) AND (created_at >= '2026-02-01 00:00:00'::timestamp without time zone))
  Heap Blocks: exact=55
  Buffers: shared hit=69
  ->  Bitmap Index Scan on mc_a (actual rows=55.00 loops=1)
        Index Cond: ((customer_id = 777) AND (created_at >= '2026-02-01 00:00:00'::timestamp without time zone))
        Index Searches: 2
        Buffers: shared hit=14
```

The planner chose the index that leads with the equality column. Fourteen buffers in the index, and the rows came back.

```console runnable
$ psql -q -c "drop index mc_a" -c "analyze mc_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from mc_t where customer_id = 777 and created_at >= timestamp '2026-02-01 00:00:00'" > /dev/null && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from mc_t where customer_id = 777 and created_at >= timestamp '2026-02-01 00:00:00'" | sed '/^Planning:/,$d'
Index Scan using mc_d on mc_t (actual rows=55.00 loops=1)
  Index Cond: ((created_at >= '2026-02-01 00:00:00'::timestamp without time zone) AND (customer_id = 777))
  Index Searches: 1
  Buffers: shared hit=521
```

The same query with only the other index available. Five hundred and twenty-one buffers, and all of the extra work is in the index.

The reason is the sort order. In the index that leads with the timestamp, the entries for one customer are scattered through every timestamp in the range, so the server has to walk the whole range from the start date onward and check the customer on each entry. In the index that leads with the customer, the customer's entries are one contiguous run, and the timestamp condition narrows it further.

The rule: put the columns you compare with equality first, in any order among themselves, and put the column you compare with a range last. Once a range opens on a column, nothing after it is usable for narrowing the scan, so a range column in the middle of a key wastes every column after it.

The rule people quote instead, which is to put the most selective column first, is wrong often enough to be dangerous. Selectivity matters for how much of the index a scan reads; the equality-before-range rule decides whether the scan can be narrow at all.

## Two indexes or one

A reasonable objection at this point is that one index per column would cover every combination. The server can in fact combine two indexes, so it is worth seeing what that costs.

```console runnable
$ psql -q -c "drop index mc_d" -c "create index mc_e on mc_t (customer_id)" -c "create index mc_f on mc_t (status)" -c "analyze mc_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from mc_t where customer_id between 1 and 500 and status = 'refunded'" > /dev/null && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from mc_t where customer_id between 1 and 500 and status = 'refunded'" | sed '/^Planning:/,$d'
Bitmap Heap Scan on mc_t (actual rows=100.00 loops=1)
  Recheck Cond: ((status = 'refunded'::text) AND (customer_id >= 1) AND (customer_id <= 500))
  Heap Blocks: exact=100
  Buffers: shared hit=147
  ->  BitmapAnd (actual rows=0.00 loops=1)
        Buffers: shared hit=47
        ->  Bitmap Index Scan on mc_f (actual rows=500.00 loops=1)
              Index Cond: (status = 'refunded'::text)
              Index Searches: 1
              Buffers: shared hit=3
        ->  Bitmap Index Scan on mc_e (actual rows=50000.00 loops=1)
              Index Cond: ((customer_id >= 1) AND (customer_id <= 500))
              Index Searches: 1
              Buffers: shared hit=44
```

Two single-column indexes, a query that constrains both, and the plan combines them. Each index is scanned separately, each produces a bitmap of the rows it matched, and the bitmaps are intersected. Note the row counts on the two scans: one returned five hundred entries, the other fifty thousand, and the intersection is a hundred rows. All fifty thousand of those entries were read to be thrown away.

```console runnable
$ psql -q -c "create index mc_h on mc_t (status, customer_id)" -c "analyze mc_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from mc_t where customer_id between 1 and 500 and status = 'refunded'" > /dev/null && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from mc_t where customer_id between 1 and 500 and status = 'refunded'" | sed '/^Planning:/,$d'
Index Scan using mc_h on mc_t (actual rows=100.00 loops=1)
  Index Cond: ((status = 'refunded'::text) AND (customer_id >= 1) AND (customer_id <= 500))
  Index Searches: 1
  Buffers: shared hit=103
```

One composite index with the same two columns, equality first and range second, and the work drops to a single scan. No second index read, no bitmap, no intersection.

The combination is a fallback, not a design. It also cannot do two of the things the composite does: it cannot serve an ordering, and it cannot narrow a range inside an equality.

## What is on the table now

```console runnable
$ psql -q -c "create index mc_a on mc_t (customer_id, status, created_at)" -c "analyze mc_t" && psql -tA -F'|' -c "select indexrelname, pg_size_pretty(pg_relation_size(indexrelid)) from pg_stat_user_indexes where relname = 'mc_t' order by indexrelname" && psql -tA -c "select pg_size_pretty(sum(pg_relation_size(indexrelid))) from pg_stat_user_indexes where relname = 'mc_t'"
mc_a|11 MB
mc_e|3368 kB
mc_f|3416 kB
mc_h|3648 kB
mc_t_pkey|11 MB
32 MB
```

Five indexes on one table, thirty-two megabytes of them against thirty-three megabytes of table. Three of them exist only because this lesson built them to compare; on a real table that is the shape of a problem, and finding it is the subject of [[query-tuning]].

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists mc_m" && mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table mc_m (id bigint auto_increment primary key, customer_id int not null, status varchar(16) not null, created_at datetime not null) engine = innodb; insert into mc_m (customer_id, status, created_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select (n % 20000) + 1, case when n % 10 = 0 then 'cancelled' when n % 3 = 0 then 'pending' else 'paid' end, timestamp '2026-01-01 00:00:00' + interval (n % 100000) minute from s; create index mc_m_i on mc_m (customer_id, status, created_at); analyze table mc_m" && mysql learner -B -e "select index_name, seq_in_index, column_name from information_schema.statistics where table_schema = 'learner' and table_name = 'mc_m' order by index_name, seq_in_index"
learner.mc_m	analyze	status	OK
INDEX_NAME	SEQ_IN_INDEX	COLUMN_NAME
mc_m_i	1	customer_id
mc_m_i	2	status
mc_m_i	3	created_at
PRIMARY	1	id
```

The catalog reports a composite index as one row per column, with the position in the key, which is the same picture from the other side.

```console runnable
$ mysql learner -B -e "explain select id from mc_m where customer_id = 777" | cut -f5,6,7,8 && mysql learner -B -e "explain select id from mc_m where customer_id = 777 and status = 'paid'" | cut -f5,6,7,8 && mysql learner -B -e "explain select id from mc_m where customer_id = 777 and status = 'paid' and created_at >= timestamp '2026-02-01 00:00:00'" | cut -f5,6,7,8
type	possible_keys	key	key_len
ref	mc_m_i	mc_m_i	4
type	possible_keys	key	key_len
ref	mc_m_i	mc_m_i	70
type	possible_keys	key	key_len
range	mc_m_i	mc_m_i	75
```

The access type and the key are there as usual, and the fourth column is the one that matters for a composite index. The key length is how many bytes of the key the server could actually use: four for the integer alone, seventy once the string column joins it, seventy-five with the timestamp as well.

That number is the most useful thing in a MySQL plan for a composite index. A query that you expect to use all three columns and reports a key length of four is using one, and the other two conditions are being checked against rows the server already fetched.

```console runnable
$ mysql learner -B -e "explain select id from mc_m where status = 'paid'" | cut -f5,6,7,8 && mysql learner -B -e "explain select id from mc_m where customer_id = 777 and created_at >= timestamp '2026-02-01 00:00:00'" | cut -f5,6,7,8
type	possible_keys	key	key_len
index	mc_m_i	mc_m_i	75
type	possible_keys	key	key_len
ref	mc_m_i	mc_m_i	4
```

The first is the leftmost prefix rule in MySQL's vocabulary. The access type is `index`, which is a full scan of the index rather than a lookup, so the server read every entry rather than finding a range. There is no skip scan here: MySQL has one, but it applies to a narrower set of cases than the PostgreSQL feature above and did not apply to this query.

The second is the gap query, and the key length says four. MySQL used the leading column from the index and checked the timestamp afterwards, which is the same answer PostgreSQL gave before version 18.

## SQLite

```console runnable
$ cd /home/learner/lab/mc-lab && rm -f mc.db && sqlite3 mc.db "create table mc_s (id integer primary key, customer_id int not null, status text not null, created_at text not null)" && sqlite3 mc.db "insert into mc_s (customer_id, status, created_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select (n % 20000) + 1, case when n % 10 = 0 then 'cancelled' when n % 3 = 0 then 'pending' else 'paid' end, datetime('2026-01-01 00:00:00', '+' || (n % 100000) || ' minutes') from s" && sqlite3 mc.db "create index mc_s_i on mc_s (customer_id, status, created_at)" && sqlite3 mc.db "analyze" && sqlite3 mc.db "select * from sqlite_stat1 where idx = 'mc_s_i'"
mc_s|mc_s_i|200000 10 6 2
```

One line, and it is denser than it looks. After the row count come the average number of rows matching each prefix of the key: ten rows for a given customer, six for a given customer and status, two for all three columns. That is exactly the picture a composite index is for, and it is also how the planner decides whether to use it.

```console runnable
$ sqlite3 /home/learner/lab/mc-lab/mc.db "explain query plan select id from mc_s where customer_id = 777" && sqlite3 /home/learner/lab/mc-lab/mc.db "explain query plan select id from mc_s where customer_id = 777 and status = 'paid'" && sqlite3 /home/learner/lab/mc-lab/mc.db "explain query plan select id from mc_s where customer_id = 777 and status = 'paid' and created_at >= '2026-02-01 00:00:00'"
QUERY PLAN
`--SEARCH mc_s USING COVERING INDEX mc_s_i (customer_id=?)
QUERY PLAN
`--SEARCH mc_s USING COVERING INDEX mc_s_i (customer_id=? AND status=?)
QUERY PLAN
`--SEARCH mc_s USING COVERING INDEX mc_s_i (customer_id=? AND status=? AND created_at>?)
```

The parenthesis is the best plan output of the three engines for this subject, because it lists the columns the index actually used. One equality, then two, then two equalities and a range.

```console runnable
$ sqlite3 /home/learner/lab/mc-lab/mc.db "explain query plan select id from mc_s where status = 'paid'" && sqlite3 /home/learner/lab/mc-lab/mc.db "explain query plan select id from mc_s where customer_id = 777 and created_at >= '2026-02-01 00:00:00'"
QUERY PLAN
`--SCAN mc_s
QUERY PLAN
`--SEARCH mc_s USING COVERING INDEX mc_s_i (customer_id=?)
```

And the two cases that do not work. A query on the second column alone scans the table, without even reading the index. The gap query uses the leading column and nothing else, exactly as the parenthesis says.

## What to take from this

A composite index is one sorted list of combined keys, and the column order is its design.

A query uses a leading prefix of the key. Constrain the first column, or the first two, or all three; the second alone and the third alone get nothing.

PostgreSQL 18 relaxes that in one case: it will enumerate the values of an unconstrained leading column if there are few of them, which the plan reports as several index searches. Four values is worth it; five thousand is not.

An ORDER BY that matches the key order needs no sort, and one that matches a prefix of it gets an incremental sort, which is still much better than sorting the lot.

Put equality columns first and the range column last. A range in the middle of the key makes every column after it useless for narrowing the scan.

Two single-column indexes can be combined with a bitmap intersection, but the combination reads entries it will throw away, and it cannot serve an ordering.

In MySQL the key length tells you how many bytes of the composite key the query could use, and in SQLite the plan lists the columns in parentheses.

```quiz
id: mc-prefix-rule
question: An index is created on (customer_id, status, created_at). Which of these queries can use it?
options:
  - text: "One filtering on customer_id, one on customer_id and status, and one on all three"
    correct: true
    explain: "A query uses a leading prefix of the key; those three are the prefixes."
  - text: "Any query that mentions at least one of the three columns"
    explain: "A query on status alone has nothing to narrow the scan with, because the keys are sorted by customer first."
  - text: "Only the query that constrains all three columns"
    explain: "Shorter prefixes work; they just leave more of the index in range."
  - text: "Any combination, because the server can read the columns in any order"
    explain: "The key is one sorted value made of three parts; the order it was built in cannot be changed at query time."
```

```quiz
id: mc-index-cond-growth
question: Three plans over the same composite index show index conditions with one, two and three clauses. What does the growth mean?
options:
  - text: "Each extra clause narrows the stretch of the index the scan has to read"
    correct: true
    explain: "The keys are sorted by those columns in that order, so each constrained column cuts the range further."
  - text: "The server built three different indexes, one per query"
    explain: "All three plans name the same index."
  - text: "The extra clauses are checked after the rows are fetched"
    explain: "A condition checked after fetching appears as a filter, not as an index condition."
  - text: "Only the first clause is used and the rest are decoration"
    explain: "All of them appear in the index condition, which is where the index applies them."
```

```quiz
id: mc-skip-scan
question: A query constrains only the second column of a two-column index, and the plan uses the index with Index Searches reading 4. What happened?
options:
  - text: "The server enumerated the four distinct values of the leading column and ran one range search per value"
    correct: true
    explain: "That is a skip scan, which PostgreSQL 18 added; the search count is the number of descents it made."
  - text: "The query was run four times"
    explain: "Loops reports repeated execution; Index Searches counts descents of the tree within one execution."
  - text: "Four pages of the index were read"
    explain: "Pages read appear in the buffers line, not in the search count."
  - text: "The index was rebuilt with the columns in the other order"
    explain: "Nothing rebuilds an index during a query."
```

```quiz
id: mc-skip-condition
question: Why does a skip scan work on an index leading with a status column but not on one leading with a customer column?
options:
  - text: "Skipping costs one tree descent per distinct value of the leading column, and there are four statuses against five thousand customers"
    correct: true
    explain: "Five thousand descents is more work than reading the table, and the planner knows the distinct count from statistics."
  - text: "Text columns can be skipped and integer columns cannot"
    explain: "The data type is irrelevant; the number of distinct values is what decides."
  - text: "The customer column is the primary key of the index"
    explain: "Neither index has a primary key; both are ordinary indexes."
  - text: "The customer index was created first, and only the newest index can skip"
    explain: "Creation order has no effect on how an index can be scanned."
```

```quiz
id: mc-incremental-sort
question: A plan shows an Incremental Sort with a Presorted Key naming one column. What is it doing?
options:
  - text: "Taking the first column's order from the index and sorting only within each group of equal values"
    correct: true
    explain: "It never holds more than one group in memory, which is why it beats sorting the whole result."
  - text: "Sorting the result twice, once per column"
    explain: "The presorted part is not sorted at all; it comes out of the index in order."
  - text: "Sorting a sample of the rows and extrapolating"
    explain: "No sort node approximates; the output is fully ordered."
  - text: "Falling back to a sequential scan because the index order was wrong"
    explain: "The node under it is an index scan, which is where the presorted order comes from."
```

```quiz
id: mc-equality-first
question: Two indexes hold the same two columns in opposite orders, and a query pins one with equality and ranges over the other. Which order should the index use?
options:
  - text: "The equality column first and the range column last"
    correct: true
    explain: "The equality makes one contiguous run of keys, inside which the range narrows further."
  - text: "The range column first, so the scan can start at the range boundary"
    explain: "That makes the equality column scattered through the whole range, which is the measurement in this lesson."
  - text: "The more selective column first, whichever it is"
    explain: "Selectivity decides how much of the index is read; equality before range decides whether the scan can be narrow at all."
  - text: "It makes no difference, because both indexes contain the same values"
    explain: "They contain the same values in a different order, and the order is what the scan uses."
```

```quiz
id: mc-two-singles
question: What does a plan with a BitmapAnd over two single-column indexes do that a composite index avoids?
options:
  - text: "It scans each index separately and intersects the results, reading entries that the intersection throws away"
    correct: true
    explain: "In this lesson one side read fifty thousand entries to contribute to a hundred-row answer."
  - text: "Nothing, it is the same work arranged differently"
    explain: "The measurement shows more buffers and a second index read."
  - text: "It produces approximate results that the recheck condition corrects"
    explain: "The recheck exists for lossy bitmaps, not for the intersection, and the result is exact either way."
  - text: "It can serve an ORDER BY that the composite cannot"
    explain: "The opposite: a bitmap plan produces rows in physical order and serves no ordering at all."
```

```quiz
id: mc-mysql-keylen
question: In a MySQL plan over a three-column index, what does the key length column tell you?
options:
  - text: "How many bytes of the composite key the query was able to use"
    correct: true
    explain: "Four bytes is the leading integer alone; a larger figure means further columns joined the lookup."
  - text: "The size of the index in kilobytes"
    explain: "Index size is in the information schema, not in a plan."
  - text: "The number of rows the lookup is expected to return"
    explain: "That is the rows column."
  - text: "The length of the longest value stored in the index"
    explain: "It is a property of the lookup, not of the data."
```

```quiz
id: mc-sqlite-stat1
question: SQLite records a stat1 row of 200000 10 6 2 for a three-column index. What are the last three numbers?
options:
  - text: "The average number of rows matching each prefix of the key: the first column, the first two, then all three"
    correct: true
    explain: "Ten rows per customer, six per customer and status, two for the full key."
  - text: "The number of pages at each level of the tree"
    explain: "SQLite exposes no page counts for an index."
  - text: "The number of distinct values in each column"
    explain: "They are rows per value, which is the reciprocal picture."
  - text: "The three columns' widths in bytes"
    explain: "Nothing in stat1 describes storage."
```

```mistakes
- mistake: "Creating one index per column and expecting them to cover combinations"
  why: "Each column has an index, so every query looks covered. The server can intersect two of them, but it reads entries from both sides that the intersection discards, and it can serve no ordering at all."
  fix: "Index the combination the queries actually use. Keep single-column indexes for the queries that really do constrain one column."
- mistake: "Putting the range column before the equality columns"
  why: "The range column feels like the important one, especially when it is a timestamp everybody filters on. Leading with it scatters the equality values through the whole range."
  fix: "Equality columns first, range column last. The measurement in this lesson is a factor of thirty-seven in pages read for the same answer."
- mistake: "Ordering the columns by selectivity"
  why: "It is the advice in most articles and it is right often enough to survive. It breaks as soon as one of the conditions is a range."
  fix: "Decide the order by how each column is compared first, and only then use selectivity to break ties among the equality columns."
- mistake: "Assuming a query on the second column alone can never use the index"
  why: "It was true before PostgreSQL 18 and is still true in most other engines, so it is repeated as a law."
  fix: "Check the plan on your version. When the leading column has few distinct values the server can enumerate them, and the search count in the plan tells you it did."
- mistake: "Relying on a skip scan instead of designing the index"
  why: "It works in a test where the leading column has four values, so the index looks adequate."
  fix: "A skip scan costs one tree descent per distinct value of the leading column. Treat it as a rescue for a query you did not plan for, not as a reason to skip the design."
- mistake: "Reading an Incremental Sort as a failure"
  why: "The word sort appears, so the plan looks like the index did nothing."
  fix: "Read the presorted key line. The index supplied that part of the order, and the sort runs separately within each group, which bounds its memory."
- mistake: "Treating a MySQL key length as decoration"
  why: "The plan already names the index in the key column, so the query looks served."
  fix: "Compare the key length against what the full key would be. A length that covers only the first column means the other conditions are being checked after the rows are fetched."
- mistake: "Adding a column to a composite index without checking what it already serves"
  why: "A new query needs one more column, and extending the existing index looks free."
  fix: "Adding a column at the end is usually safe and adding one in the middle is not, because it moves every column after it and can break the prefixes other queries rely on."
- mistake: "Creating two indexes that differ only in column order"
  why: "Each serves a query the other does not, so both look necessary."
  fix: "Sometimes both are necessary. Check first whether one of the two queries is rare enough to live with a scan, because the pair costs twice the space and twice the write work."
- mistake: "Forgetting that the index condition and the filter are different lines"
  why: "Both appear under the scan node and both name columns from the query."
  fix: "An index condition narrows what is read; a filter discards what was read. A composite index that leaves half the conditions in the filter has the wrong columns or the wrong order."
```

## Practice

```task
id: mc-the-prefixes
title: "Which prefixes the index serves"
goal: |
  Build a composite index and record the condition each query was able to push into it.

  Work in `/home/learner/lab/mc-lab/one`. Create a table `xm_a` with a `bigserial` primary key `id`, an `int` column `customer_id`, a `text` column `status` and a `timestamp` column `created_at`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows: the customer is `(g % 2000) + 1`, the status is `cancelled` for every tenth row, `pending` for every third of the rest and `paid` otherwise, and the timestamp is `2026-01-01 00:00:00` plus `(g % 50000)` minutes. Create `xm_a_i` on `(customer_id, status, created_at)` and then `vacuum analyze` the table.

  Write these three files in that folder:

  - `cols.txt`, the `attnum` and `attname` of the index's own columns from `pg_attribute`, ordered by `attnum`, with `-tA -F'|'`.
  - `pre.txt`, three lines, the index condition line of the plan for each of these, with leading spaces stripped: `customer_id = 777`; the same plus `status = 'paid'`; the same plus `created_at >= timestamp '2026-01-15 00:00:00'`.
  - `no.txt`, the first line of the plan for `created_at >= timestamp '2026-01-15 00:00:00'` on its own.

  Take every plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/mc-lab/one
setup: |
  mkdir -p /home/learner/lab/mc-lab/one
  rm -f /home/learner/lab/mc-lab/one/cols.txt /home/learner/lab/mc-lab/one/pre.txt /home/learner/lab/mc-lab/one/no.txt
  psql -q -c "drop table if exists xm_a" 2>/dev/null
  true
hints:
  - "An index has its own entry in `pg_attribute`, reached with `'xm_a_i'::regclass`."
  - '`grep "Index Cond"` picks the line out of a plan whatever shape the node is.'
  - "`sed 's/^ *//'` strips the indentation the plan puts in front of child lines."
checks:
  - name: "the index columns are in key order"
    run: tr '\n' ' ' < /home/learner/lab/mc-lab/one/cols.txt
    expect: "1|customer_id 2|status 3|created_at"
  - name: "two columns give two clauses"
    run: head -2 /home/learner/lab/mc-lab/one/pre.txt | tr '\n' ' '
    expect: "Index Cond: (customer_id = 777) Index Cond: ((customer_id = 777) AND (status = 'paid'::text))"
  - name: "all three columns reach the index condition"
    run: sed -n 3p /home/learner/lab/mc-lab/one/pre.txt
    expect: "Index Cond: ((customer_id = 777) AND (status = 'paid'::text) AND (created_at >= '2026-01-15 00:00:00'::timestamp without time zone))"
  - name: "the last column on its own gives a sequential scan"
    run: cat /home/learner/lab/mc-lab/one/no.txt
    expect: "Seq Scan on xm_a"
solution: |
  mkdir -p /home/learner/lab/mc-lab/one
  cd /home/learner/lab/mc-lab/one
  psql -q -c "create table xm_a (id bigserial primary key, customer_id int not null, status text not null, created_at timestamp not null) with (parallel_workers = 0)" -c "insert into xm_a (customer_id, status, created_at) select (g % 2000) + 1, case when g % 10 = 0 then 'cancelled' when g % 3 = 0 then 'pending' else 'paid' end, timestamp '2026-01-01 00:00:00' + ((g % 50000) * interval '1 minute') from generate_series(1, 200000) g" -c "create index xm_a_i on xm_a (customer_id, status, created_at)" -c "vacuum analyze xm_a"
  psql -tA -F'|' -c "select attnum, attname from pg_attribute where attrelid = 'xm_a_i'::regclass and attnum > 0 order by attnum" > cols.txt
  psql -tAq -c "explain (costs off) select id from xm_a where customer_id = 777" | grep "Index Cond" | sed 's/^ *//' > pre.txt
  psql -tAq -c "explain (costs off) select id from xm_a where customer_id = 777 and status = 'paid'" | grep "Index Cond" | sed 's/^ *//' >> pre.txt
  psql -tAq -c "explain (costs off) select id from xm_a where customer_id = 777 and status = 'paid' and created_at >= timestamp '2026-01-15 00:00:00'" | grep "Index Cond" | sed 's/^ *//' >> pre.txt
  psql -tAq -c "explain (costs off) select id from xm_a where created_at >= timestamp '2026-01-15 00:00:00'" | head -1 > no.txt
  cat cols.txt pre.txt no.txt
```

```task
id: mc-the-order-it-gives-you
title: "What the key order gives an ORDER BY"
goal: |
  Show the three outcomes an ordering can have against a composite index: free, partly free, and nothing.

  Work in `/home/learner/lab/mc-lab/two`. Create a table `xm_b` with the same columns and the same 200,000 rows as the first task, an index `xm_b_i` on `(customer_id, status, created_at)`, and `vacuum analyze` it.

  Write these three files in that folder, all plans taken with `explain (costs off)` through `psql -tAq` and all three queries selecting `id, status, created_at` with `limit 10`:

  - `ord1.txt`, two lines: the second line of the plan for `order by customer_id, status, created_at` with its arrow and leading spaces stripped, then the count of lines in that plan containing `Sort`.
  - `ord2.txt`, the presorted key line of the plan for `order by customer_id, created_at`, with leading spaces stripped.
  - `ord3.txt`, two lines: the second and fourth lines of the plan for `order by status, created_at`, each with its arrow and leading spaces stripped.
folder: /home/learner/lab/mc-lab/two
setup: |
  mkdir -p /home/learner/lab/mc-lab/two
  rm -f /home/learner/lab/mc-lab/two/ord1.txt /home/learner/lab/mc-lab/two/ord2.txt /home/learner/lab/mc-lab/two/ord3.txt
  psql -q -c "drop table if exists xm_b" 2>/dev/null
  true
hints:
  - "`sed 's/^ *-> *//'` strips both the arrow and the indentation from a child node line."
  - "`grep -c` exits non-zero when it counts nothing, so finish that command with `|| true`."
  - "The presorted key line appears only under an incremental sort."
checks:
  - name: "the full key order needs no sort"
    run: tr '\n' ' ' < /home/learner/lab/mc-lab/two/ord1.txt
    expect: "Index Scan using xm_b_i on xm_b 0"
  - name: "a prefix of the ordering comes from the index"
    run: cat /home/learner/lab/mc-lab/two/ord2.txt
    expect: "Presorted Key: customer_id"
  - name: "an ordering with no common prefix sorts the whole table"
    run: tr '\n' ' ' < /home/learner/lab/mc-lab/two/ord3.txt
    expect: "Sort Seq Scan on xm_b"
  - name: "three files were written, one per ordering"
    run: cat /home/learner/lab/mc-lab/two/ord1.txt /home/learner/lab/mc-lab/two/ord2.txt /home/learner/lab/mc-lab/two/ord3.txt | wc -l | tr -d ' '
    expect: "5"
solution: |
  mkdir -p /home/learner/lab/mc-lab/two
  cd /home/learner/lab/mc-lab/two
  psql -q -c "create table xm_b (id bigserial primary key, customer_id int not null, status text not null, created_at timestamp not null) with (parallel_workers = 0)" -c "insert into xm_b (customer_id, status, created_at) select (g % 2000) + 1, case when g % 10 = 0 then 'cancelled' when g % 3 = 0 then 'pending' else 'paid' end, timestamp '2026-01-01 00:00:00' + ((g % 50000) * interval '1 minute') from generate_series(1, 200000) g" -c "create index xm_b_i on xm_b (customer_id, status, created_at)" -c "vacuum analyze xm_b"
  psql -tAq -c "explain (costs off) select id, status, created_at from xm_b order by customer_id, status, created_at limit 10" | sed -n '2p' | sed 's/^ *-> *//' > ord1.txt
  psql -tAq -c "explain (costs off) select id, status, created_at from xm_b order by customer_id, status, created_at limit 10" | grep -c "Sort" >> ord1.txt || true
  psql -tAq -c "explain (costs off) select id, status, created_at from xm_b order by customer_id, created_at limit 10" | grep "Presorted Key" | sed 's/^ *//' > ord2.txt
  psql -tAq -c "explain (costs off) select id, status, created_at from xm_b order by status, created_at limit 10" | sed -n '2p' | sed 's/^ *-> *//' > ord3.txt
  psql -tAq -c "explain (costs off) select id, status, created_at from xm_b order by status, created_at limit 10" | sed -n '4p' | sed 's/^ *-> *//' >> ord3.txt
  cat ord1.txt ord2.txt ord3.txt
```

```task
id: mc-the-column-order-decides
title: "Column order, and the price of two indexes instead of one"
goal: |
  Measure the same query against the same two columns indexed in opposite orders, then against two single-column indexes and the composite that replaces them.

  Work in `/home/learner/lab/mc-lab/three`. Create a table `xm_c` with the same columns as the first task, filled with 200,000 rows where the customer is `(g % 2000) + 1`, the status is `refunded` for every four hundredth row, `cancelled` for every tenth, `pending` for every third of the rest and `paid` otherwise, and the timestamp is `2026-01-01 00:00:00` plus `(g % 50000)` minutes. Create `xm_c_eq` on `(customer_id, created_at)` and `xm_c_rg` on `(created_at, customer_id)`, then `vacuum analyze`.

  The query for the first half is `select id from xm_c where customer_id = 777 and created_at >= timestamp '2026-01-15 00:00:00'`. Run every measured plan twice and keep the second, so the pages are all already in memory.

  Write these four files in that folder:

  - `which.txt`, the name of the index the planner chose while both exist, taken from the plan.
  - `cmp.txt`, the single word `eq-cheaper` if the plan with only `xm_c_rg` left reads more than three times as many buffers as the plan with `xm_c_eq`. Take each figure from the first `shared hit=` in a plan run with `explain (analyze, costs off, timing off, summary off, buffers on)`. Drop `xm_c_eq` and re-analyze between the two measurements.
  - `band.txt`, after dropping `xm_c_rg` and creating `xm_c_cu` on `(customer_id)` and `xm_c_st` on `(status)` and re-analysing, the count of lines containing `BitmapAnd` in the plan for `select id from xm_c where customer_id between 1 and 200 and status = 'refunded'`.
  - `comp.txt`, two lines: after also creating `xm_c_both` on `(status, customer_id)` and re-analysing, the name of the index the same query now uses, then the count of `BitmapAnd` lines in that plan.
folder: /home/learner/lab/mc-lab/three
setup: |
  mkdir -p /home/learner/lab/mc-lab/three
  rm -f /home/learner/lab/mc-lab/three/which.txt /home/learner/lab/mc-lab/three/cmp.txt /home/learner/lab/mc-lab/three/band.txt /home/learner/lab/mc-lab/three/comp.txt
  psql -q -c "drop table if exists xm_c" 2>/dev/null
  true
hints:
  - '`grep -o "xm_c_[a-z]*" | head -1` pulls the index name out of whichever node named it.'
  - '`grep -m1 -o "shared hit=[0-9]*" | cut -d= -f2` gives the buffer count from the top node as a bare number.'
  - 'Shell arithmetic for the comparison: `[ "$B2" -gt $((B1 * 3)) ]`.'
checks:
  - name: "the planner prefers the index that leads with the equality column"
    run: cat /home/learner/lab/mc-lab/three/which.txt
    expect: "xm_c_eq"
  - name: "leading with the range column costs several times the pages"
    run: cat /home/learner/lab/mc-lab/three/cmp.txt
    expect: "eq-cheaper"
  - name: "two single column indexes are combined with a bitmap intersection"
    run: cat /home/learner/lab/mc-lab/three/band.txt
    expect: "1"
  - name: "the composite replaces the pair and the intersection disappears"
    run: tr '\n' ' ' < /home/learner/lab/mc-lab/three/comp.txt
    expect: "xm_c_both 0"
solution: |
  mkdir -p /home/learner/lab/mc-lab/three
  cd /home/learner/lab/mc-lab/three
  psql -q -c "create table xm_c (id bigserial primary key, customer_id int not null, status text not null, created_at timestamp not null) with (parallel_workers = 0)" -c "insert into xm_c (customer_id, status, created_at) select (g % 2000) + 1, case when g % 400 = 0 then 'refunded' when g % 10 = 0 then 'cancelled' when g % 3 = 0 then 'pending' else 'paid' end, timestamp '2026-01-01 00:00:00' + ((g % 50000) * interval '1 minute') from generate_series(1, 200000) g" -c "create index xm_c_eq on xm_c (customer_id, created_at)" -c "create index xm_c_rg on xm_c (created_at, customer_id)" -c "vacuum analyze xm_c"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from xm_c where customer_id = 777 and created_at >= timestamp '2026-01-15 00:00:00'" > /dev/null
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from xm_c where customer_id = 777 and created_at >= timestamp '2026-01-15 00:00:00'" | grep -o "xm_c_[a-z]*" | head -1 > which.txt
  B1=$(psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from xm_c where customer_id = 777 and created_at >= timestamp '2026-01-15 00:00:00'" | grep -m1 -o "shared hit=[0-9]*" | cut -d= -f2)
  psql -q -c "drop index xm_c_eq" -c "analyze xm_c"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from xm_c where customer_id = 777 and created_at >= timestamp '2026-01-15 00:00:00'" > /dev/null
  B2=$(psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers on) select id from xm_c where customer_id = 777 and created_at >= timestamp '2026-01-15 00:00:00'" | grep -m1 -o "shared hit=[0-9]*" | cut -d= -f2)
  if [ "$B2" -gt $((B1 * 3)) ]; then echo eq-cheaper > cmp.txt; else echo "no $B1 $B2" > cmp.txt; fi
  psql -q -c "drop index xm_c_rg" -c "create index xm_c_cu on xm_c (customer_id)" -c "create index xm_c_st on xm_c (status)" -c "analyze xm_c"
  psql -tAq -c "explain (costs off) select id from xm_c where customer_id between 1 and 200 and status = 'refunded'" | grep -c "BitmapAnd" > band.txt || true
  psql -q -c "create index xm_c_both on xm_c (status, customer_id)" -c "analyze xm_c"
  psql -tAq -c "explain (costs off) select id from xm_c where customer_id between 1 and 200 and status = 'refunded'" | grep -o "xm_c_[a-z]*" | head -1 > comp.txt
  psql -tAq -c "explain (costs off) select id from xm_c where customer_id between 1 and 200 and status = 'refunded'" | grep -c "BitmapAnd" >> comp.txt || true
  cat which.txt cmp.txt band.txt comp.txt
```
