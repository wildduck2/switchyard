---
id: pagination-done-right
title: "Pagination done right"
summary: "OFFSET does not skip rows, it produces them and throws them away, so page ten thousand costs ten thousand pages of work. Keyset paging asks the index where to start instead, and costs the same at every page. This is the rewrite, the two ways of getting it subtly wrong, and what MySQL and SQLite do with the same cursor."
minutes: 45
objectives:
  - Read an offset page plan and name the rows that were produced and discarded
  - Write a keyset page with a row comparison and prove the index answers it
  - Say why a single-column cursor skips rows and a row comparison does not
  - Explain why the OR spelling of the same cursor is correct and slow in PostgreSQL
  - Choose between an exact count, an estimate and no count at all
  - Page backwards, and say when OFFSET is still the right tool
---

Paging with LIMIT and OFFSET reads beautifully and is the first thing everybody writes. It also has one property that nobody notices until a table gets large: OFFSET does not skip rows. The server produces every row up to the offset, in order, and then discards them. Page one costs twenty rows of work and page ten thousand costs two hundred thousand, for the same twenty rows of output.

Keyset paging replaces the offset with a condition on the sort key, so the index is told where to start instead of being walked to it. The page costs the same whether it is the first or the last, and the whole lesson is that rewrite plus the two ways of getting it subtly wrong.

The ordering machinery is from [[indexes]], the clause itself from [[querying-rows]], the count trick at the end from [[window-functions]], and the client side of a cursor from [[from-application-code]].

## The table

Two hundred thousand rows, a timestamp to sort by, and a hundred rows sharing every timestamp. The ties are on purpose and they are what the second half of the lesson is about.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists pd_t" -c "create table pd_t (id bigint generated always as identity primary key, created_at timestamptz not null, title text not null, bucket int not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into pd_t (created_at, title, bucket) select timestamptz '2024-01-01 00:00:00+00' + ((g / 100) || ' minutes')::interval, 'Item ' || g, (g % 7) + 1 from generate_series(1, 200000) g" -c "create index pd_t_created on pd_t (created_at desc, id desc)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) pd_t" -c "select pg_prewarm('pd_t'), pg_prewarm('pd_t_created')" > /dev/null && psql -tAq -c "select 'rows ' || count(*) || ', pages ' || (pg_relation_size('pd_t') / 8192) || ', distinct timestamps ' || count(distinct created_at) || ', rows per timestamp ' || (count(*) / count(distinct created_at)) from pd_t"
rows 200000, pages 1471, distinct timestamps 2001, rows per timestamp 99
```

The index is on the timestamp descending and the id descending, which is the exact order every query below asks for.

## Page one

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t order by created_at desc, id desc limit 20 offset 0" | sed '/^Planning/,$d'
Limit  (cost=0.42..1.37 rows=20 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=4
  ->  Index Scan using pd_t_created on pd_t  (cost=0.42..9495.80 rows=200000 width=27) (actual rows=20.00 loops=1)
        Index Searches: 1
        Buffers: shared hit=4
```

Four buffers. The Limit node asked the index scan for twenty rows, the index scan produced twenty rows, and the index was descended once. This is what a page should cost.

Page three is barely different.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t order by created_at desc, id desc limit 20 offset 40" | sed '/^Planning/,$d'
Limit  (cost=2.32..3.27 rows=20 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=4
  ->  Index Scan using pd_t_created on pd_t  (cost=0.42..9495.80 rows=200000 width=27) (actual rows=60.00 loops=1)
        Index Searches: 1
        Buffers: shared hit=4
```

Sixty rows produced for twenty rows of output, still four buffers. A small offset is nothing to worry about, which is worth saying now because the point of this lesson is not that OFFSET is forbidden.

## Page five thousand and one

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t order by created_at desc, id desc limit 20 offset 100000" | sed '/^Planning/,$d'
Limit  (cost=4748.11..4749.06 rows=20 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=1122
  ->  Index Scan using pd_t_created on pd_t  (cost=0.42..9495.80 rows=200000 width=27) (actual rows=100020.00 loops=1)
        Index Searches: 1
        Buffers: shared hit=1122
```

A thousand one hundred and twenty-two buffers, and the number that matters is on the index scan line: a hundred thousand and twenty actual rows. The server walked the index a hundred thousand rows deep, handed every one of them up to the Limit node, and the Limit node discarded all but the last twenty. The cost estimate on the Limit node rose from one point three seven to four thousand seven hundred and forty-nine, so the planner knows exactly what this costs; there is nothing to fix in the plan.

The last page is the worst case.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t order by created_at desc, id desc limit 20 offset 199980" | sed '/^Planning/,$d'
Limit  (cost=9494.85..9495.80 rows=20 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=2240
  ->  Index Scan using pd_t_created on pd_t  (cost=0.42..9495.80 rows=200000 width=27) (actual rows=200000.00 loops=1)
        Index Searches: 1
        Buffers: shared hit=2240
```

Two thousand two hundred and forty buffers and two hundred thousand rows produced for twenty rows of output. Every page the user clicks through costs a little more than the one before, and the deepest page costs a full scan of the index.

## The key of the last row you showed

Keyset paging needs one thing from the previous page: the sort key of its last row. Here is page five thousand's last row.

```console runnable
$ psql -tAq -c "select 'the last row of page 5000 is ' || created_at || ' / ' || id from (select created_at, id from pd_t order by created_at desc, id desc offset 99999 limit 1) s"
the last row of page 5000 is 2024-01-01 16:40:00+00 / 100001
```

Now ask for the twenty rows that come after it, in the same order, without an offset.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t where (created_at, id) < (timestamptz '2024-01-01 16:40:00+00', 100001) order by created_at desc, id desc limit 20" | sed '/^Planning/,$d'
Limit  (cost=0.42..1.68 rows=20 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=4
  ->  Index Scan using pd_t_created on pd_t  (cost=0.42..6288.34 rows=99999 width=27) (actual rows=20.00 loops=1)
        Index Cond: (ROW(created_at, id) < ROW('2024-01-01 16:40:00+00'::timestamp with time zone, 100001))
        Index Searches: 1
        Buffers: shared hit=4
```

Four buffers. The same four as page one. The condition became an index condition, so the index was descended straight to the cursor position and read twenty rows from there, and the actual row count on the index scan is twenty rather than a hundred thousand and twenty.

The row comparison is the key piece of syntax. A parenthesised list of columns compared to a parenthesised list of values is a single comparison on the tuple, defined lexicographically, exactly the way the index is sorted. PostgreSQL recognises it and turns it into an index condition over a composite index.

## And at the end of the table

```console runnable
$ psql -tAq -c "select 'the last row of page 9999 is ' || created_at || ' / ' || id from (select created_at, id from pd_t order by created_at desc, id desc offset 199979 limit 1) s"
the last row of page 9999 is 2024-01-01 00:00:00+00 / 21
```

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t where (created_at, id) < (timestamptz '2024-01-01 00:00:00+00', 21) order by created_at desc, id desc limit 20" | sed '/^Planning/,$d'
Limit  (cost=0.42..8.44 rows=1 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=4
  ->  Index Scan using pd_t_created on pd_t  (cost=0.42..8.44 rows=1 width=27) (actual rows=20.00 loops=1)
        Index Cond: (ROW(created_at, id) < ROW('2024-01-01 00:00:00+00'::timestamp with time zone, 21))
        Index Searches: 1
        Buffers: shared hit=4
```

Still four buffers. The cost of a keyset page does not depend on how deep the page is, which is the whole point. The row estimate went down to one because the planner knows there is almost nothing left below this cursor, and the page still returned its twenty rows.

## Why the comparison is a row and not a column

The obvious simplification is to compare only the timestamp, and it looks like it works.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t where created_at < timestamptz '2024-01-01 16:40:00+00' order by created_at desc, id desc limit 20" | sed '/^Planning/,$d'
Limit  (cost=0.42..1.68 rows=20 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=4
  ->  Index Scan using pd_t_created on pd_t  (cost=0.42..6288.34 rows=99999 width=27) (actual rows=20.00 loops=1)
        Index Cond: (created_at < '2024-01-01 16:40:00+00'::timestamp with time zone)
        Index Searches: 1
        Buffers: shared hit=4
```

Four buffers, an index condition, twenty rows. It is also wrong, and the data is built to show why.

```console runnable
$ psql -tAq -c "select 'the cursor row is id 100001 and its timestamp holds ids ' || min(id) || ' to ' || max(id) from pd_t where created_at = timestamptz '2024-01-01 16:40:00+00'" -c "select 'row comparison ' || string_agg(id::text, ',') from (select id from pd_t where (created_at, id) < (timestamptz '2024-01-01 16:40:00+00', 100001) order by created_at desc, id desc limit 3) s" -c "select 'single column  ' || string_agg(id::text, ',') from (select id from pd_t where created_at < timestamptz '2024-01-01 16:40:00+00' order by created_at desc, id desc limit 3) s" -c "select 'or form        ' || string_agg(id::text, ',') from (select id from pd_t where created_at < timestamptz '2024-01-01 16:40:00+00' or (created_at = timestamptz '2024-01-01 16:40:00+00' and id < 100001) order by created_at desc, id desc limit 3) s"
the cursor row is id 100001 and its timestamp holds ids 100000 to 100099
row comparison 100000,99999,99998
single column  99999,99998,99997
or form        100000,99999,99998
```

The cursor row is id 100001, and its timestamp is shared by a hundred rows, ids 100000 to 100099. The row comparison continues correctly from 100000. The single-column cursor jumps past the whole tied group and starts at 99999: id 100000 is never shown to the user on any page. Change the comparison to less-than-or-equal and you get the opposite bug, where the whole tied group is shown again on the next page.

This is the rule that matters more than any plan in this lesson. The cursor must be unique. Either sort by something unique, or add a unique tiebreaker to both the ORDER BY and the comparison, and compare them as one row.

## The OR form is correct and slow

The expanded spelling of the same cursor gives the same rows, as the previous section showed, and it is the form most people write because the row comparison is unfamiliar.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t where created_at < timestamptz '2024-01-01 16:40:00+00' or (created_at = timestamptz '2024-01-01 16:40:00+00' and id < 100001) order by created_at desc, id desc limit 20" | sed '/^Planning/,$d'
Limit  (cost=0.42..2.62 rows=20 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=1122
  ->  Index Scan using pd_t_created on pd_t  (cost=0.42..10995.80 rows=100025 width=27) (actual rows=20.00 loops=1)
        Filter: ((created_at < '2024-01-01 16:40:00+00'::timestamp with time zone) OR ((created_at = '2024-01-01 16:40:00+00'::timestamp with time zone) AND (id < 100001)))
        Rows Removed by Filter: 100000
        Index Searches: 1
        Buffers: shared hit=1122
```

A thousand one hundred and twenty-two buffers, and the reason is on the plan: the condition is a Filter, not an Index Cond, and a hundred thousand rows were removed by it. The index could not use the OR as a starting position, so it started at the top and tested every row on the way down. This costs exactly what the offset cost.

So in PostgreSQL the two spellings are not interchangeable. The row comparison is an index condition. The OR is a filter.

## The index has to match the order

Keyset paging works because the index can be descended to a position and read forward. Break the match between the index and the ORDER BY and that stops being true.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from pd_t order by created_at desc, id asc limit 20" | sed '/^Planning/,$d'
Limit  (cost=7.82..9.56 rows=20 width=27) (actual rows=20.00 loops=1)
  Buffers: shared hit=15
  ->  Incremental Sort  (cost=7.82..17357.74 rows=200000 width=27) (actual rows=20.00 loops=1)
        Sort Key: created_at DESC, id
        Presorted Key: created_at
        Full-sort Groups: 1  Sort Method: top-N heapsort  Average Memory: 27kB  Peak Memory: 27kB
        Pre-sorted Groups: 2  Sort Methods: top-N heapsort, quicksort  Average Memory: 25kB  Peak Memory: 25kB
        Buffers: shared hit=15
        ->  Index Scan using pd_t_created on pd_t  (cost=0.42..9495.80 rows=200000 width=27) (actual rows=102.00 loops=1)
              Index Searches: 1
              Buffers: shared hit=5
```

Flipping one direction turned the plan into an incremental sort. The index still provides the timestamp order, which is what the presorted key line says, so the sort only has to reorder within each group of tied timestamps, and the limit keeps it cheap here. On a wider sort key or a page deeper in the table it would not be cheap, and the row comparison would no longer be usable at all, because a tuple comparison is lexicographic in one direction.

The index, the ORDER BY and the cursor comparison must agree on the columns and on every direction.

## The total count

A page needs a page count, and the page count needs a total. An exact one is not cheap.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from pd_t" | sed '/^Planning/,$d'
Aggregate  (cost=3971.00..3971.01 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1471
  ->  Seq Scan on pd_t  (cost=0.00..3471.00 rows=200000 width=0) (actual rows=200000.00 loops=1)
        Buffers: shared hit=1471
```

A thousand four hundred and seventy-one buffers, every page of the table, to produce one number. That is more than the page itself costs by a factor of three hundred, and it does not get cheaper as the user pages: it costs the same on every request.

The catalog has an estimate for free.

```console runnable
$ psql -tAq -c "select 'reltuples ' || reltuples::bigint || ', relpages ' || relpages from pg_class where relname = 'pd_t'"
reltuples 200000, relpages 1471
```

Two hundred thousand, which happens to be exact here because the table was just analyzed and nothing has changed since. It is an estimate, and on a table taking writes it drifts between analyzes. A user interface that says about two hundred thousand results is honest and costs nothing.

The trick of putting the count in the same query is worse than either.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title, count(*) over () as total from pd_t order by created_at desc, id desc limit 20" | sed '/^Planning/,$d'
Limit  (cost=11292.93..11292.98 rows=20 width=35) (actual rows=20.00 loops=1)
  Buffers: shared hit=1477, temp read=1717 written=1026
  ->  Sort  (cost=11292.93..11792.93 rows=200000 width=35) (actual rows=20.00 loops=1)
        Sort Key: created_at DESC, id DESC
        Sort Method: top-N heapsort  Memory: 27kB
        Buffers: shared hit=1477, temp read=1717 written=1026
        ->  WindowAgg  (cost=5970.97..5971.00 rows=200000 width=35) (actual rows=200000.00 loops=1)
              Window: w1 AS ()
              Storage: Disk  Maximum Storage: 8203kB
              Buffers: shared hit=1471, temp read=1717 written=1026
              ->  Seq Scan on pd_t  (cost=0.00..3471.00 rows=200000 width=27) (actual rows=200000.00 loops=1)
                    Buffers: shared hit=1471
```

A thousand four hundred and seventy-seven shared buffers plus seventeen hundred temporary pages read and a thousand written, because the window over the empty frame has to materialise all two hundred thousand rows before the Limit can be applied, and it spills to disk doing so. The plan also lost the index scan: the ordering now happens in a Sort node above the window. One number cost more than the entire rest of the query.

The honest options are an exact count on the first request only, an estimate, or no count at all with a next link that is present when the page came back full.

## Going backwards

A previous link reverses both the comparison and the order, and then reverses the rows back.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select * from (select id, title, created_at from pd_t where (created_at, id) > (timestamptz '2024-01-01 16:40:00+00', 100000) order by created_at asc, id asc limit 20) p order by created_at desc, id desc" | sed '/^Planning/,$d'
Sort  (cost=2.11..2.16 rows=20 width=27) (actual rows=20.00 loops=1)
  Sort Key: pd_t.created_at DESC, pd_t.id DESC
  Sort Method: quicksort  Memory: 25kB
  Buffers: shared hit=10
  ->  Limit  (cost=0.42..1.68 rows=20 width=27) (actual rows=20.00 loops=1)
        Buffers: shared hit=4
        ->  Index Scan Backward using pd_t_created on pd_t  (cost=0.42..6286.05 rows=99900 width=27) (actual rows=20.00 loops=1)
              Index Cond: (ROW(created_at, id) > ROW('2024-01-01 16:40:00+00'::timestamp with time zone, 100000))
              Index Searches: 1
              Buffers: shared hit=4
```

Four buffers for the page and ten for the whole statement. The inner query reads the index backwards from the cursor, which the plan calls an index scan backward, and the outer ORDER BY puts the twenty rows into the order the user expects. The outer sort is over twenty rows, so it costs nothing.

## The standard spelling

LIMIT and OFFSET are not in the SQL standard. The standard spelling is FETCH FIRST n ROWS ONLY, with OFFSET n ROWS before it, and PostgreSQL accepts both.

```console runnable
$ psql -tAq -c "explain (costs off) select id from pd_t order by created_at desc, id desc fetch first 20 rows only"
Limit
  ->  Index Only Scan using pd_t_created on pd_t
```

The same plan. Use whichever your team reads more easily; LIMIT is understood by PostgreSQL, MySQL and SQLite alike, while FETCH FIRST is understood by PostgreSQL and the two big commercial engines.

## When OFFSET is the right answer

Keyset paging cannot jump. There is no cursor for page five thousand and one until the user has been through page five thousand, so a numbered page selector is not implementable with it. If the product requires page numbers, OFFSET is the only answer and the deep pages are simply expensive, which is survivable when the table is small or the deep pages are rare.

The shape to avoid is the one in the middle: infinite scroll or a next button, implemented with a growing offset. That is the case keyset paging is for, and it is also the commonest case.

## MySQL

MySQL has the same problem and a different set of answers. The same two hundred thousand rows and the same index.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; create table pd_m (id int primary key auto_increment, created_at datetime not null, title varchar(40) not null, index pd_m_created (created_at desc, id desc)) engine = innodb; insert into pd_m (created_at, title) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select timestamp '2024-01-01 00:00:00' + interval (n div 100) minute, concat('Item ', n) from s; analyze table pd_m;" | tail -1
learner.pd_m	analyze	status	OK
```

The handler counters are the measurement to use here, because they count rows read rather than pages touched.

```console runnable
$ mysql learner -N -B --raw -e "flush status; select id from pd_m order by created_at desc, id desc limit 20; show session status like 'Handler_read_next'" | grep -E "^Handler" | awk '{print $1 " " $2}'
Handler_read_next 19
```

Page one reads nineteen rows after the first.

```console runnable
$ mysql learner -N -B --raw -e "flush status; select id from pd_m order by created_at desc, id desc limit 20 offset 100000; show session status like 'Handler_read_next'" | grep -E "^Handler" | awk '{print $1 " " $2}'
Handler_read_next 100019
```

A deep offset reads a hundred thousand and nineteen. The counter is the clearest possible statement of what OFFSET does.

There is a second problem in MySQL that PostgreSQL does not have.

```console runnable
$ mysql learner -N -B --raw -e "explain select id, title from pd_m order by created_at desc, id desc limit 20 offset 100000" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type ALL | key NULL | extra Using filesort
```

A full table scan and a filesort, for a query with an index that provides the exact order. The index is on the timestamp and the id, the query selects the title, and MySQL decided that walking the index and looking up a hundred thousand rows in the table was worse than reading the whole table and sorting it. For the same query selecting only indexed columns it uses the index.

Now the cursor. The row comparison is the PostgreSQL answer, and MySQL does not optimise it.

```console runnable
$ mysql learner -N -B --raw -e "explain select id, title from pd_m where (created_at, id) < (timestamp '2024-01-01 16:40:00', 100001) order by created_at desc, id desc limit 20" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}' && mysql learner -N -B --raw -e "flush status; select id from pd_m where (created_at, id) < (timestamp '2024-01-01 16:40:00', 100001) order by created_at desc, id desc limit 20; show session status like 'Handler_read_next'" | grep -E "^Handler" | awk '{print $1 " " $2}'
type index | key pd_m_created | extra Using where
Handler_read_next 100019
```

An index scan rather than a range, the condition applied as a where clause, and a hundred thousand and nineteen rows read. The row comparison in MySQL is a filter.

The OR form, which is the slow one in PostgreSQL, is the fast one here.

```console runnable
$ mysql learner -N -B --raw -e "explain select id, title from pd_m where created_at < timestamp '2024-01-01 16:40:00' or (created_at = timestamp '2024-01-01 16:40:00' and id < 100001) order by created_at desc, id desc limit 20" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}' && mysql learner -N -B --raw -e "flush status; select id from pd_m where created_at < timestamp '2024-01-01 16:40:00' or (created_at = timestamp '2024-01-01 16:40:00' and id < 100001) order by created_at desc, id desc limit 20; show session status like 'Handler_read_next'" | grep -E "^Handler" | awk '{print $1 " " $2}'
type range | key pd_m_created | extra Using index condition
Handler_read_next 19
```

A range on the index with the condition pushed into the storage engine, and nineteen rows read. MySQL turns the OR into a range scan.

And it is correct, which the first ids confirm.

```console runnable
$ mysql learner -N -B --raw -e "select concat('or form        ', group_concat(id order by created_at desc, id desc)) from (select created_at, id from pd_m where created_at < timestamp '2024-01-01 16:40:00' or (created_at = timestamp '2024-01-01 16:40:00' and id < 100001) order by created_at desc, id desc limit 3) s; select concat('single column  ', group_concat(id order by created_at desc, id desc)) from (select created_at, id from pd_m where created_at < timestamp '2024-01-01 16:40:00' order by created_at desc, id desc limit 3) s;"
or form        100000,99999,99998
single column  99999,99998,99997
```

So the portable keyset predicate is the expanded OR form, which is a range in MySQL and a filter in PostgreSQL, or the row comparison, which is the opposite. If you support both engines, write the OR form and add an index hint or accept the filter cost on PostgreSQL, or keep two spellings.

For the cases that really need a numbered page, MySQL has one more trick: push the offset into a subquery that selects only the key, then join back for the columns.

```console runnable
$ mysql learner -N -B --raw -e "flush status; select p.id, p.title from pd_m p join (select id from pd_m order by created_at desc, id desc limit 20 offset 100000) k on k.id = p.id; show session status like 'Handler_read_%'" | awk -F'\t' '$1 ~ /^Handler_read_(key|next)$/ {print $1 " " $2}'
Handler_read_key 21
Handler_read_next 100019
```

The derived table still walks a hundred thousand rows of the index, so the walk is not avoided, but only twenty-one primary key lookups happen instead of a hundred thousand row reads. On a table where the index is narrow and the row is wide, that is the difference between a slow page and an impossible one.

## SQLite

```console runnable
$ sqlite3 pd.db "create table pd_s (id integer primary key, created_at text not null, title text not null); insert into pd_s (created_at, title) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select datetime('2024-01-01 00:00:00', '+' || (n / 100) || ' minutes'), 'Item ' || n from s; create index pd_s_created on pd_s (created_at desc, id desc); analyze;" && sqlite3 pd.db "select 'rows ' || count(*) || ', distinct timestamps ' || count(distinct created_at) from pd_s"
rows 200000, distinct timestamps 2001
```

OFFSET in SQLite is what it is everywhere.

```console runnable
$ sqlite3 pd.db "explain query plan select id, title from pd_s order by created_at desc, id desc limit 20 offset 100000"
QUERY PLAN
`--SCAN pd_s USING INDEX pd_s_created
```

A scan of the index, which is the whole index walked to the offset.

The row comparison is accepted and partly optimised.

```console runnable
$ sqlite3 pd.db "explain query plan select id, title from pd_s where (created_at, id) < ('2024-01-01 16:40:00', 100001) order by created_at desc, id desc limit 20"
QUERY PLAN
`--SEARCH pd_s USING INDEX pd_s_created (created_at<?)
```

A search rather than a scan, with the first column of the tuple as the bound. SQLite uses the leading column to find the starting position and then applies the rest of the comparison as it goes, which is enough to make the page cheap.

And the correctness is the same as everywhere.

```console runnable
$ sqlite3 pd.db "select 'row comparison ' || group_concat(id) from (select id from pd_s where (created_at, id) < ('2024-01-01 16:40:00', 100001) order by created_at desc, id desc limit 3)" "select 'single column  ' || group_concat(id) from (select id from pd_s where created_at < '2024-01-01 16:40:00' order by created_at desc, id desc limit 3)" "select 'bounded form   ' || group_concat(id) from (select id from pd_s where created_at <= '2024-01-01 16:40:00' and (created_at < '2024-01-01 16:40:00' or id < 100001) order by created_at desc, id desc limit 3)"
row comparison 100000,99999,99998
single column  99999,99998,99997
bounded form   100000,99999,99998
```

The row comparison and the bounded form both continue from 100000, and the single-column cursor skips it.

## What to remember

OFFSET does not skip rows. It produces them in order and discards them, so the plan shows the full count on the inner node and twenty on the Limit. Page one cost four buffers, page five thousand and one cost one thousand one hundred and twenty-two, and the last page cost two thousand two hundred and forty.

Keyset paging replaces the offset with a comparison against the sort key of the last row shown. It costs four buffers at every depth, because the comparison becomes an index condition and the index is descended straight to the cursor.

The cursor must be unique. With a hundred rows per timestamp, a single-column cursor skipped a row at every page boundary and the less-than-or-equal version would repeat a hundred. Add a unique tiebreaker to the ORDER BY and to the comparison.

In PostgreSQL write the tiebreaker as a row comparison. The OR spelling returns the same rows and becomes a Filter instead of an Index Cond, which costs exactly what the offset cost.

The index, the ORDER BY and the comparison must agree on columns and directions. One flipped direction turned the plan into an incremental sort and makes the tuple comparison unusable.

An exact count costs a full scan on every request. The catalog estimate costs nothing and is honest if you label it. A count over an empty window in the same query is the worst of the three, because it materialises every row and spills to disk.

Going backwards reverses the comparison and the order, then reverses the twenty rows back in an outer ORDER BY.

OFFSET is still the answer when the product needs numbered pages, because a keyset cursor cannot jump to a page it has never visited.

MySQL counts the damage in Handler_read_next, does not optimise the row comparison into a range, does optimise the OR form into one, and may abandon the index entirely for a deep offset over non-indexed columns. The deferred join keeps the walk but reduces the row lookups to the page size. SQLite scans the index for an offset and uses the leading column of a row comparison as a search bound.

```quiz
id: pd-q1
question: A page plan at offset 100000 shows actual rows=20 on the Limit node and actual rows=100020 on the index scan under it. What does that mean?
options:
  - text: The index scan produced a hundred thousand and twenty rows and the Limit discarded all but the last twenty
    correct: true
  - text: The index scan was told to skip a hundred thousand rows and did so without reading them
    why: There is no skip operation. The rows were produced, counted and thrown away, which is what the row count on the scan says.
  - text: The row count on the scan is an estimate and the real work was twenty rows
    why: Under ANALYZE both numbers are measurements. The estimate is the one in the cost parentheses.
  - text: The Limit node asked for twenty rows and the scan overshot by a hundred thousand
    why: The scan produced exactly what the Limit asked for. The Limit has to consume the offset before it can start returning rows.
explain: OFFSET is implemented by the Limit node consuming and dropping rows. The deeper the page, the more rows are produced to be dropped.
```
```quiz
id: pd-q2
question: Why does a keyset page cost the same at page one and page ten thousand?
options:
  - text: The comparison becomes an index condition, so the index is descended to the cursor instead of walked to it
    correct: true
  - text: The cursor value is cached by the planner between requests
    why: Nothing is cached between statements. Each page is a fresh descent of the index.
  - text: The index is small enough that any position is one page away
    why: The index has thousands of pages. A descent costs the height of the tree, which is why the cost is flat.
  - text: The limit stops the scan early, which the offset version could not do
    why: Both versions stop early. The difference is where they start.
explain: A B-tree descent costs the height of the tree whatever the key. That is why a cursor comparison is flat and an offset is linear.
```
```quiz
id: pd-q3
question: A hundred rows share each timestamp. Paging with a cursor on the timestamp alone, using a strict less-than, does what?
options:
  - text: Skips the rest of the tied group, so some rows are never shown on any page
    correct: true
  - text: Repeats the tied group on the next page
    why: That is what less-than-or-equal does. Strict less-than jumps past the group entirely.
  - text: Works correctly because the ORDER BY includes the id
    why: The ORDER BY decides the order within the page. The cursor decides where the page starts, and it has no id in it.
  - text: Returns the rows in the wrong order
    why: The order is fine. The problem is which rows are in the page at all.
explain: One page ended inside a tied group and the next page started after it. Everything between was dropped silently, which is the worst kind of bug.
```
```quiz
id: pd-q4
question: In PostgreSQL, what is the difference between a row comparison cursor and the OR spelling of the same condition?
options:
  - text: The row comparison is an index condition and the OR is a filter, so the OR costs what the offset cost
    correct: true
  - text: They return different rows
    why: They return the same rows. The lesson shows the same first three ids from both.
  - text: The OR is an index condition and the row comparison needs a special operator class
    why: It is the other way round, and no operator class is involved.
  - text: The row comparison only works on two columns
    why: It works on as many leading index columns as you give it, in one direction.
explain: Both are correct and only one is sargable. The plan line to look at is Index Cond against Filter, with the removed row count beside it.
```
```quiz
id: pd-q5
question: The ORDER BY is created_at DESC, id ASC and the index is on created_at DESC, id DESC. What happens?
options:
  - text: The index provides the timestamp order and a sort reorders within each tied group
    correct: true
  - text: The index cannot be used at all and the whole table is sorted
    why: The plan shows an index scan feeding an incremental sort, with the timestamp as the presorted key.
  - text: The plan is the same because the planner can read an index in either direction
    why: It can read the whole index backwards. It cannot flip one column of a composite index.
  - text: The query returns the wrong rows
    why: The rows are right. The plan gained a sort node.
explain: A composite index serves an ORDER BY only when every direction matches, or every direction is flipped. One flipped column leaves an incremental sort.
```
```quiz
id: pd-q6
question: Which of these gives you a total row count for a paginated list at the lowest cost?
options:
  - text: The reltuples estimate from the catalog, labelled as approximate
    correct: true
  - text: COUNT(*) over the table on every request
    why: A full scan, one thousand four hundred and seventy-one buffers, on every page the user clicks.
  - text: COUNT(*) OVER () in the same query as the page
    why: The worst of the three. It materialises every row, spills to disk, and loses the index scan to a sort.
  - text: COUNT(*) with the same WHERE clause as the page
    why: Still a scan of everything the WHERE clause matches, which for an unfiltered list is the whole table.
explain: An exact count is a scan. The catalog estimate is free and is honest if the interface says about. The third option is to show no total at all.
```
```quiz
id: pd-q7
question: What does the window-function count add to the plan?
options:
  - text: A window node that materialises all two hundred thousand rows, spilling to disk, and a sort above it
    correct: true
  - text: One extra buffer read, because the count comes from the index
    why: The plan shows the count forcing a sequential scan, a disk spill and a sort. The index scan is gone.
  - text: Nothing measurable, since the window is computed over the twenty rows of the page
    why: The window frame is the whole result, not the page. It has to see every row before the Limit applies.
  - text: A second scan of the table after the page is produced
    why: One scan, but every row of it passes through a window node that stores them all.
explain: An empty OVER clause means the whole result set, so the window cannot be computed until every row exists. The Limit then throws them away.
```
```quiz
id: pd-q8
question: In MySQL, which spelling of the cursor becomes a range scan on the index?
options:
  - text: The OR form, which MySQL turns into a range with the condition pushed into the storage engine
    correct: true
  - text: The row comparison, exactly as in PostgreSQL
    why: MySQL leaves the row comparison as a where clause over an index scan, and reads a hundred thousand and nineteen rows.
  - text: Both, because the optimiser normalises them to the same thing
    why: They produce different access types in the plan, which is the point of that section.
  - text: Neither, so MySQL needs the deferred join for every page
    why: The OR form is a range and reads nineteen rows. The deferred join is for numbered pages, not for cursors.
explain: The sargable spelling is engine-specific and the two main engines disagree, which is worth knowing before you write one cursor for both.
```
```quiz
id: pd-q9
question: When is OFFSET still the right choice?
options:
  - text: When the product needs numbered pages the user can jump to, since a cursor cannot be invented for an unvisited page
    correct: true
  - text: When the table is indexed on the sort key, because then the offset is cheap
    why: The index is what makes a keyset page cheap. The offset still produces and discards every row before it.
  - text: When the page size is small, because the offset grows with the page size
    why: The offset grows with the page number, not the page size. A small page deep in the table is the expensive case.
  - text: Never, since keyset paging covers every case
    why: Keyset paging cannot jump to page five thousand. That is a real product requirement and OFFSET is the only answer to it.
explain: The case keyset paging is for is a next button or infinite scroll with a growing offset. Numbered pages are the case it cannot serve.
```
```mistakes
- claim: OFFSET skips rows without reading them.
  reality: The Limit node produces every row up to the offset and discards it. The plan prints the full count on the node below.
- claim: Deep pages are slow because the table is big.
  reality: They are slow in proportion to the page number. The same table serves page one in four buffers.
- claim: An index on the sort key makes OFFSET fast.
  reality: The index is what makes the walk ordered, not short. The walk is still as long as the offset.
- claim: A cursor on the sort column is enough.
  reality: It is enough only if that column is unique. With ties, a strict comparison skips rows and a non-strict one repeats them.
- claim: The OR form and the row comparison are the same thing, so use whichever reads better.
  reality: In PostgreSQL one is an index condition and the other is a filter. In MySQL it is the other way round.
- claim: The ORDER BY direction does not matter as long as the columns are in the index.
  reality: One flipped direction cost an incremental sort here, and makes a tuple comparison unusable as a cursor.
- claim: Adding COUNT(*) OVER () is a cheap way to get the total.
  reality: It materialises the whole result before the Limit, spills to disk and replaces the index scan with a sort.
- claim: A paginated list must show a total page count.
  reality: Three options are honest. An exact count once, an approximate count from the catalog, or a next link that exists when the page came back full.
- claim: Keyset paging can replace OFFSET everywhere.
  reality: It cannot jump to a page the user has not visited, so numbered page selectors still need OFFSET.
- claim: The deferred join in MySQL makes a deep offset cheap.
  reality: It keeps the index walk and only saves the row lookups. It makes a deep page survivable, not cheap.
```

## Practice

```task
id: pd-what-the-offset-costs
title: "What the offset costs"
goal: |
  The table is built, two hundred thousand rows with an index on the timestamp descending and the id descending. Measure three pages of twenty rows ordered by `created_at desc, id desc`, and write four files.

  1. `one.txt` -- the actual row count of the index scan for the page at offset 0, the integer alone.
  2. `deep.txt` -- the same for the page at offset 100000.
  3. `last.txt` -- the same for the page at offset 199980.
  4. `node.txt` -- the line of the first plan that names the node under the Limit, with the leading arrow and spaces and the cost parentheses removed.
folder: /home/learner/lab/pd-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xd_a" -c "create table xd_a (id bigint generated always as identity primary key, created_at timestamptz not null, title text not null, bucket int not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xd_a (created_at, title, bucket) select timestamptz '2024-01-01 00:00:00+00' + ((g / 100) || ' minutes')::interval, 'Item ' || g, (g % 7) + 1 from generate_series(1, 200000) g" -c "create index xd_a_created on xd_a (created_at desc, id desc)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xd_a" -c "select pg_prewarm('xd_a'), pg_prewarm('xd_a_created')" > /dev/null
hints:
  - "Each plan is one measured EXPLAIN; send each to its own file."
  - "The index scan is the second line of the plan, and `sed -E 's/.*actual rows=([0-9]+).*/\\1/'` takes the integer part of its row count."
  - "For the node line, `sed -n 3p` gives the line under the Limit and `sed 's/^ *-> *//; s/  (.*//'` cleans it."
checks:
  - name: page one produced twenty rows
    run: cd /home/learner/lab/pd-lab/one && test -s one.txt && cat one.txt
    expect: |
      20
  - name: the deep page produced a hundred thousand and twenty
    run: cd /home/learner/lab/pd-lab/one && test -s deep.txt && cat deep.txt
    expect: |
      100020
  - name: and the last page produced all of them
    run: cd /home/learner/lab/pd-lab/one && test -s last.txt && cat last.txt
    expect: |
      200000
  - name: every page used the same index scan
    run: cd /home/learner/lab/pd-lab/one && test -s node.txt && cat node.txt
    expect: |
      Index Scan using xd_a_created on xd_a
solution: |
  cd /home/learner/lab/pd-lab/one
  rm -f one.txt deep.txt last.txt node.txt p1.txt p2.txt p3.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from xd_a order by created_at desc, id desc limit 20 offset 0" | sed '/^Planning/,$d' > p1.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from xd_a order by created_at desc, id desc limit 20 offset 100000" | sed '/^Planning/,$d' > p2.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from xd_a order by created_at desc, id desc limit 20 offset 199980" | sed '/^Planning/,$d' > p3.txt
  grep -m1 'Index Scan' p1.txt | sed -E 's/.*actual rows=([0-9]+).*/\1/' > one.txt
  grep -m1 'Index Scan' p2.txt | sed -E 's/.*actual rows=([0-9]+).*/\1/' > deep.txt
  grep -m1 'Index Scan' p3.txt | sed -E 's/.*actual rows=([0-9]+).*/\1/' > last.txt
  sed -n 3p p1.txt | sed 's/^ *-> *//; s/  (.*//' > node.txt
```

```task
id: pd-the-keyset-page
title: "The keyset page"
goal: |
  The table is built the same way. Page five thousand of twenty rows ends somewhere in the middle of the table; find its last row and then fetch the next page without an offset.

  Write four files.

  1. `cursor.txt` -- the timestamp and id of the last row of page five thousand, formatted as the timestamp, a space, a slash, a space and the id, on one line.
  2. `cond.txt` -- the index condition line of the plan of the keyset page, leading spaces removed.
  3. `rows.txt` -- the actual row count of that plan's index scan, the integer alone.
  4. `page.txt` -- the first three ids of the keyset page, comma separated on one line.
folder: /home/learner/lab/pd-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xd_b" -c "create table xd_b (id bigint generated always as identity primary key, created_at timestamptz not null, title text not null, bucket int not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xd_b (created_at, title, bucket) select timestamptz '2024-01-01 00:00:00+00' + ((g / 100) || ' minutes')::interval, 'Item ' || g, (g % 7) + 1 from generate_series(1, 200000) g" -c "create index xd_b_created on xd_b (created_at desc, id desc)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xd_b" -c "select pg_prewarm('xd_b'), pg_prewarm('xd_b_created')" > /dev/null
hints:
  - "Page five thousand ends at row one hundred thousand, which is the row at offset 99999."
  - "The keyset condition is a row comparison, a parenthesised pair of columns less than a parenthesised pair of values."
  - "`string_agg(id::text, ',')` over a subquery with a limit of three gives the last file in one line."
checks:
  - name: the cursor is the last row of page five thousand
    run: cd /home/learner/lab/pd-lab/two && test -s cursor.txt && cat cursor.txt
    expect: |
      2024-01-01 16:40:00+00 / 100001
  - name: the row comparison became an index condition
    run: cd /home/learner/lab/pd-lab/two && test -s cond.txt && cat cond.txt
    expect: |
      Index Cond: (ROW(created_at, id) < ROW('2024-01-01 16:40:00+00'::timestamp with time zone, 100001))
  - name: and the index scan read exactly one page of rows
    run: cd /home/learner/lab/pd-lab/two && test -s rows.txt && cat rows.txt
    expect: |
      20
  - name: the page continues where the previous one stopped
    run: cd /home/learner/lab/pd-lab/two && test -s page.txt && cat page.txt
    expect: |
      100000,99999,99998
solution: |
  cd /home/learner/lab/pd-lab/two
  rm -f cursor.txt cond.txt rows.txt page.txt p1.txt
  psql -tAq -c "select created_at || ' / ' || id from (select created_at, id from xd_b order by created_at desc, id desc offset 99999 limit 1) s" > cursor.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from xd_b where (created_at, id) < (timestamptz '2024-01-01 16:40:00+00', 100001) order by created_at desc, id desc limit 20" | sed '/^Planning/,$d' > p1.txt
  grep 'Index Cond' p1.txt | sed 's/^ *//' > cond.txt
  grep -m1 'Index Scan' p1.txt | sed -E 's/.*actual rows=([0-9]+).*/\1/' > rows.txt
  psql -tAq -c "select string_agg(id::text, ',') from (select id from xd_b where (created_at, id) < (timestamptz '2024-01-01 16:40:00+00', 100001) order by created_at desc, id desc limit 3) s" > page.txt
```

```task
id: pd-the-cursor-that-skips
title: "The cursor that skips a row"
goal: |
  The table is built the same way, with a hundred rows sharing every timestamp. The cursor is the row with id 100001, whose timestamp is 2024-01-01 16:40:00+00.

  Write four files.

  1. `good.txt` -- the first three ids after that cursor using a row comparison on the timestamp and the id, comma separated on one line.
  2. `bad.txt` -- the first three ids after the same cursor comparing only the timestamp, comma separated on one line.
  3. `filter.txt` -- the filter line of the plan of the same cursor written as an OR of a timestamp comparison and a timestamp equality with an id comparison, leading spaces removed.
  4. `removed.txt` -- the number of rows that filter removed, the integer alone.
folder: /home/learner/lab/pd-lab/three
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xd_c" -c "create table xd_c (id bigint generated always as identity primary key, created_at timestamptz not null, title text not null, bucket int not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xd_c (created_at, title, bucket) select timestamptz '2024-01-01 00:00:00+00' + ((g / 100) || ' minutes')::interval, 'Item ' || g, (g % 7) + 1 from generate_series(1, 200000) g" -c "create index xd_c_created on xd_c (created_at desc, id desc)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xd_c" -c "select pg_prewarm('xd_c'), pg_prewarm('xd_c_created')" > /dev/null
hints:
  - "Both id lists are three rows of one column; `string_agg(id::text, ',')` over a subquery with a limit of three gives the line."
  - "The OR form needs the measured EXPLAIN, because the removed count only appears under ANALYZE."
  - "`grep 'Rows Removed'` finds the count line and `sed -E 's/.*: //'` leaves the number."
checks:
  - name: the row comparison continues correctly
    run: cd /home/learner/lab/pd-lab/three && test -s good.txt && cat good.txt
    expect: |
      100000,99999,99998
  - name: the single column cursor skipped a row
    run: cd /home/learner/lab/pd-lab/three && test -s bad.txt && cat bad.txt
    expect: |
      99999,99998,99997
  - name: the or form landed in a filter
    run: cd /home/learner/lab/pd-lab/three && test -s filter.txt && cat filter.txt
    expect: |
      Filter: ((created_at < '2024-01-01 16:40:00+00'::timestamp with time zone) OR ((created_at = '2024-01-01 16:40:00+00'::timestamp with time zone) AND (id < 100001)))
  - name: and threw away a hundred thousand rows
    run: cd /home/learner/lab/pd-lab/three && test -s removed.txt && cat removed.txt
    expect: |
      100000
solution: |
  cd /home/learner/lab/pd-lab/three
  rm -f good.txt bad.txt filter.txt removed.txt p1.txt
  psql -tAq -c "select string_agg(id::text, ',') from (select id from xd_c where (created_at, id) < (timestamptz '2024-01-01 16:40:00+00', 100001) order by created_at desc, id desc limit 3) s" > good.txt
  psql -tAq -c "select string_agg(id::text, ',') from (select id from xd_c where created_at < timestamptz '2024-01-01 16:40:00+00' order by created_at desc, id desc limit 3) s" > bad.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id, title from xd_c where created_at < timestamptz '2024-01-01 16:40:00+00' or (created_at = timestamptz '2024-01-01 16:40:00+00' and id < 100001) order by created_at desc, id desc limit 20" | sed '/^Planning/,$d' > p1.txt
  grep -m1 'Filter:' p1.txt | sed 's/^ *//' > filter.txt
  grep 'Rows Removed' p1.txt | sed -E 's/.*: //' > removed.txt
```
