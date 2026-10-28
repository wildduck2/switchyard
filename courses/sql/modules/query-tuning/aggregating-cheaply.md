---
id: aggregating-cheaply
title: "Aggregating cheaply"
summary: "A count over two hundred thousand rows reads every page of the table. A partial index over the two thousand rows the count is about reads eight. A materialized view reads one and goes stale, and a summary table reads one and charges the write path instead. This is what each of the four costs, and how to tell which one a question deserves."
minutes: 45
objectives:
  - Say why a count or a total reads the whole table and what that costs in pages
  - Narrow a count to the rows it is about with a partial index and measure the difference
  - Cover the second predicate of a count by putting its column in the partial index
  - Read a materialized view as a snapshot and name what a refresh locks and costs
  - Maintain a summary table with a trigger and account for the cost on the write path
  - Choose between the four forms for a given question rather than by preference
---

A count is the cheapest-looking query in SQL and one of the more expensive ones to run. There is no join, no sort, no subquery, nothing to rewrite, and nothing in the plan that looks wrong. The work is in one line of it: to count the rows of a table, the server has to visit the rows of the table.

None of the previous lessons in this module helps. The predicate is already sargable, there is no subquery to flatten, no loop to collapse and no offset to replace. The only way to make a count cheaper is to count something smaller, and this lesson is the four things you can count instead: an index over the whole column, an index over only the rows you care about, a snapshot taken in advance, and a running total kept up to date by the write path.

They are in order of increasing commitment. The first two cost disk space and write time and nothing else. The third gives you a number that was right when it was taken. The fourth gives you a number that is always right and makes every insert pay for it. Indexes are the subject of [[indexes]], the snapshot is a materialized view from [[views]], the zeroes in the heap fetch lines come from [[mvcc-and-vacuum]], and every plan here is read with the tools of [[explain-and-the-planner]].

## The table

Two hundred thousand rows with a status, an amount and a timestamp. One row in a hundred is pending, which is the proportion that makes everything in this lesson interesting: it is small enough that an index is worth having and large enough that the rows are spread over every page of the table.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists ag_t" -c "create table ag_t (id bigint generated always as identity primary key, status text not null, amount numeric(10,2) not null, created_at timestamptz not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into ag_t (status, amount, created_at) select case when g % 100 = 0 then 'pending' else 'done' end, ((g % 1000) + 1) / 10.0, timestamptz '2024-01-01 00:00:00+00' + ((g / 2000) || ' days')::interval from generate_series(1, 200000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ag_t" -c "select pg_prewarm('ag_t'), pg_prewarm('ag_t_pkey')" > /dev/null && psql -tAq -c "select 'rows ' || count(*) || ', pages ' || (pg_relation_size('ag_t') / 8192) || ', pending ' || count(*) filter (where status = 'pending') || ', days ' || count(distinct created_at::date) from ag_t"
rows 200000, pages 1471, pending 2000, days 101
```

Fourteen hundred and seventy-one pages of eight kilobytes is about twelve megabytes of table. Two thousand of the rows are pending, and the timestamps spread over a hundred and one days at two thousand rows a day. The table is created with parallel workers and autovacuum turned off so that no plan in the lesson changes underneath us, analyzed at a statistics target of ten thousand so the estimates come from the whole table rather than a sample, and prewarmed so that every buffer number below is a hit rather than a read.

## Counting every row

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t" | sed '/^Planning/,$d'
Aggregate  (cost=3971.00..3971.01 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1471
  ->  Seq Scan on ag_t  (cost=0.00..3471.00 rows=200000 width=0) (actual rows=200000.00 loops=1)
        Buffers: shared hit=1471
```

Fourteen hundred and seventy-one buffers for one number, which is every page of the table. The cost is worth doing by hand once, because the rest of the lesson is a comparison against it: fourteen hundred and seventy-one pages at a sequential page cost of one, plus two hundred thousand rows at a CPU tuple cost of one hundredth, is three thousand four hundred and seventy-one, which is exactly the number on the scan node.

Notice the width of nothing on the scan. A count of all rows does not read any column, so the scan produces rows of zero width. It still has to produce them, and that is the whole cost.

## Counting some of them

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t where status = 'pending'" | sed '/^Planning/,$d'
Aggregate  (cost=3976.00..3976.01 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1471
  ->  Seq Scan on ag_t  (cost=0.00..3971.00 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Filter: (status = 'pending'::text)
        Rows Removed by Filter: 198000
        Buffers: shared hit=1471
```

The same fourteen hundred and seventy-one pages, for a hundredth of the answer. Two thousand rows came out and a hundred and ninety-eight thousand were produced and immediately discarded, which the plan says in the line about rows removed by filter. That line is the argument for an index, and in the previous lesson it was the argument for a sargable predicate; here the predicate is already as plain as it can be. The problem is not the condition, it is that the rows have to be visited to test it.

## An index over the whole column

```console runnable
$ psql -q -c "create index ag_t_status on ag_t (status)" -c "select pg_prewarm('ag_t_status')" > /dev/null && psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t where status = 'pending'" | sed '/^Planning/,$d'
Aggregate  (cost=48.30..48.30 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=5
  ->  Index Only Scan using ag_t_status on ag_t  (cost=0.29..43.30 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Index Cond: (status = 'pending'::text)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=5
```

Five buffers instead of fourteen hundred and seventy-one. The index is sorted by status, so the two thousand pending entries are next to each other, and the walk reads a root page, a couple of internal pages and the two leaves it needs.

The heap fetch count of zero is what makes this cheap, and it is conditional. An index-only scan may answer from the index alone only where the visibility map says the page an entry points at is all-visible, which is true here because the table was vacuumed when it was built and nothing has written to it since. We will break that later in the lesson on purpose.

## Why the full count still scans

The index over status has an entry for every row of the table, so in principle it can answer the unfiltered count too, and it is a ninth of the size. The planner will not use it:

```console runnable
$ psql -tAq -c "set enable_seqscan = off" -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t" | sed '/^Planning/,$d'
Aggregate  (cost=4184.30..4184.31 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=171
  ->  Index Only Scan using ag_t_status on ag_t  (cost=0.29..3684.30 rows=200000 width=0) (actual rows=200000.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=171
```

```console runnable
$ psql -tAq -c "set random_page_cost = 1.1" -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t" | sed '/^Planning/,$d'
Aggregate  (cost=3688.40..3688.41 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=171
  ->  Index Only Scan using ag_t_status on ag_t  (cost=0.29..3188.40 rows=200000 width=0) (actual rows=200000.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=171
```

Both plans read a hundred and seventy-one buffers, which is the whole index, against the table's fourteen hundred and seventy-one. The planner still preferred the table at the default settings, and the cost numbers say why without any guesswork. A hundred and seventy-one pages charged at the default random page cost of four is six hundred and eighty-four; the two hundred thousand index entries cost a CPU tuple cost of one hundredth plus an index tuple cost of one two-hundredth each, which is three thousand; the total is three thousand six hundred and eighty-four, and the scan's is three thousand four hundred and seventy-one. Lower the random page cost to one point one, the shape of a machine with solid state storage, and the same hundred and seventy-one pages cost a hundred and eighty-eight, the plan costs three thousand one hundred and eighty-eight, and the planner chooses it with nothing turned off.

So the index was reachable all along and the decision turned on one setting. This is the pattern from the cost settings lesson in the previous module arriving in a real query: the planner was not wrong either time, it was answering with the page costs it was given.

## An index over the rows you care about

A count of the pending rows does not need an index over all two hundred thousand rows. A partial index has a WHERE clause of its own and holds only the rows that match it.

```console runnable
$ psql -q -c "create index ag_t_pend on ag_t (id) where status = 'pending'" -c "select pg_prewarm('ag_t_pend')" > /dev/null && psql -tAq -c "select relname || ' is ' || (pg_relation_size(oid) / 8192) || ' pages' from pg_class where relname in ('ag_t', 'ag_t_pkey', 'ag_t_status', 'ag_t_pend') order by pg_relation_size(oid) desc"
ag_t is 1471 pages
ag_t_pkey is 551 pages
ag_t_status is 171 pages
ag_t_pend is 8 pages
```

Two thousand rows of index instead of two hundred thousand: eight pages where the index over the whole column was a hundred and seventy-one, and the primary key is five hundred and fifty-one. Partial indexes are the cheapest thing in this lesson by a distance, and the reason is in that list.

```console runnable
$ psql -q -c "drop index ag_t_status" > /dev/null && psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t where status = 'pending'" | sed '/^Planning/,$d'
Aggregate  (cost=67.28..67.29 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=8
  ->  Index Only Scan using ag_t_pend on ag_t  (cost=0.28..62.28 rows=2000 width=0) (actual rows=2000.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=8
```

Eight buffers, which is the entire index. Look at what the plan does not have: there is no index condition. The index contains nothing but pending rows, so there is nothing to search for; the server reads it end to end and every entry it finds is part of the answer. The planner is allowed to do this because it proved the index predicate implies the query predicate, which is the one thing a partial index asks of you: the condition in the query has to be recognisably implied by the condition in the index.

## The predicate the index does not hold

Add a second condition and the same index becomes a liability:

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t where status = 'pending' and amount > 50" | sed '/^Planning/,$d'
Aggregate  (cost=87.78..87.79 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1478
  ->  Index Scan using ag_t_pend on ag_t  (cost=0.28..85.28 rows=1000 width=0) (actual rows=1000.00 loops=1)
        Filter: (amount > '50'::numeric)
        Rows Removed by Filter: 1000
        Index Searches: 1
        Buffers: shared hit=1478
```

Fourteen hundred and seventy-eight buffers, which is worse than the sequential scan we were trying to avoid. The arithmetic is eight pages of index plus one thousand four hundred and seventy of table, and the plan says why in its filter line: the condition on amount is not an index condition, because this index holds the id column and not the amount. So the server descended the index, found two thousand row pointers, fetched two thousand rows from the table to look at their amounts, and threw half of them away.

Fetching two thousand rows scattered through a table of one thousand four hundred and seventy-one pages touches essentially every page, because one row in a hundred is pending and a page holds well over a hundred rows. A partial index narrows which rows, and if the query then needs a column the index does not carry, the lookup per row costs more than reading the table in order.

## Putting the column in the partial index

```console runnable
$ psql -q -c "create index ag_t_pend2 on ag_t (amount) where status = 'pending'" -c "select pg_prewarm('ag_t_pend2')" > /dev/null && psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t where status = 'pending' and amount > 50" | sed '/^Planning/,$d'
Aggregate  (cost=36.28..36.29 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=6
  ->  Index Only Scan using ag_t_pend2 on ag_t  (cost=0.28..33.78 rows=1000 width=0) (actual rows=1000.00 loops=1)
        Index Cond: (amount > '50'::numeric)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=6
```

Six buffers. The index is over amount and restricted to pending rows, so the condition on status is satisfied by the index predicate and the condition on amount is an index condition. Nothing is filtered and nothing is fetched. This is the shape to aim for with partial indexes: the predicate that selects the rows goes in the WHERE clause of the index, and the columns the query reads or compares go in the key.

## The rows the index does not hold

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t where status = 'done'" | sed '/^Planning/,$d'
Aggregate  (cost=4466.00..4466.01 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=1471
  ->  Seq Scan on ag_t  (cost=0.00..3971.00 rows=198000 width=0) (actual rows=198000.00 loops=1)
        Filter: (status = 'done'::text)
        Rows Removed by Filter: 2000
        Buffers: shared hit=1471
```

A partial index is an answer to one question. The count of the done rows is a sequential scan again, and that is the right plan: a hundred and ninety-eight thousand rows out of two hundred thousand match, so there is nothing for an index to narrow and reading the table in order is the cheapest way to visit every row. If both counts matter, the honest answer is the full index over the column, which costs a hundred and seventy-one pages instead of eight and serves either side.

## A total over a range

A sum is a count that needs the values, so the index has to carry the column being summed.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select sum(amount) from ag_t where created_at >= timestamptz '2024-03-01' and created_at < timestamptz '2024-04-01'" | sed '/^Planning/,$d'
Aggregate  (cost=4626.00..4626.01 rows=1 width=32) (actual rows=1.00 loops=1)
  Buffers: shared hit=1471
  ->  Seq Scan on ag_t  (cost=0.00..4471.00 rows=62000 width=6) (actual rows=62000.00 loops=1)
        Filter: ((created_at >= '2024-03-01 00:00:00+00'::timestamp with time zone) AND (created_at < '2024-04-01 00:00:00+00'::timestamp with time zone))
        Rows Removed by Filter: 138000
        Buffers: shared hit=1471
```

```console runnable
$ psql -q -c "create index ag_t_created on ag_t (created_at) include (amount)" -c "select pg_prewarm('ag_t_created')" > /dev/null && psql -tAq -c "explain (analyze, buffers, timing off, summary off) select sum(amount) from ag_t where created_at >= timestamptz '2024-03-01' and created_at < timestamptz '2024-04-01'" | sed '/^Planning/,$d'
Aggregate  (cost=2355.42..2355.43 rows=1 width=32) (actual rows=1.00 loops=1)
  Buffers: shared hit=242
  ->  Index Only Scan using ag_t_created on ag_t  (cost=0.42..2200.42 rows=62000 width=6) (actual rows=62000.00 loops=1)
        Index Cond: ((created_at >= '2024-03-01 00:00:00+00'::timestamp with time zone) AND (created_at < '2024-04-01 00:00:00+00'::timestamp with time zone))
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=242
```

Fourteen hundred and seventy-one buffers against two hundred and forty-two. The INCLUDE clause puts amount in the leaf pages of the index without making it part of the key, which is exactly what is wanted: the range is found by created_at, and amount is along for the ride so that the scan can stay index-only. Sixty-two thousand rows of answer came out of two hundred and forty-two pages, about two hundred and fifty rows per page, and the plan cost fell from four thousand six hundred and twenty-six to two thousand three hundred and fifty-five, so the planner took this one at the default page costs without any encouragement.

## One insert costs you the zero

Every index-only scan above said that heap fetches were zero. One row is enough to change that.

```console runnable
$ psql -q -c "insert into ag_t (status, amount, created_at) values ('pending', 99.00, timestamptz '2024-03-15')" > /dev/null && psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t where status = 'pending'" | sed '/^Planning/,$d'
Aggregate  (cost=67.28..67.29 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=9
  ->  Index Only Scan using ag_t_pend2 on ag_t  (cost=0.28..62.28 rows=2000 width=0) (actual rows=2001.00 loops=1)
        Heap Fetches: 2
        Index Searches: 1
        Buffers: shared hit=9
```

```console runnable
$ psql -q -c "set default_statistics_target = 10000" -c "vacuum (analyze) ag_t" > /dev/null && psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from ag_t where status = 'pending'" | sed '/^Planning/,$d'
Aggregate  (cost=67.30..67.31 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=8
  ->  Index Only Scan using ag_t_pend2 on ag_t  (cost=0.28..62.29 rows=2001 width=0) (actual rows=2001.00 loops=1)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=8
```

Two heap fetches, not one. The new row landed on the last page of the table, which already held a pending row of its own, and the insert cleared that page's bit in the visibility map, so both of the index entries pointing into it now have to be checked against the table. A vacuum sets the bit back and the count returns to eight buffers and zero fetches.

This is the maintenance clause attached to every number in the first half of the lesson. An index-only scan is cheap because of the visibility map, the visibility map is maintained by vacuum, and on a table taking a steady stream of writes some proportion of the pages is always marked not all-visible. The eight-buffer count is the best case, and the way to keep it near the best case is to let autovacuum do its work rather than turning it off, which this table did only to keep the lesson reproducible.

## A materialized view

The next two forms stop counting at read time altogether. A materialized view is a query whose result is stored, and the stored result is what you read.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop materialized view if exists ag_mv" -c "create materialized view ag_mv as select status, count(*) as n, sum(amount) as total from ag_t group by status" -c "vacuum (analyze) ag_mv" > /dev/null && psql -tAq -c "select status || ' ' || n || ' ' || total from ag_mv order by status" && psql -tAq -c "select 'ag_mv is ' || (pg_relation_size('ag_mv') / 8192) || ' page against ' || (pg_relation_size('ag_t') / 8192) || ' for the table'"
done 198000 9919800.00
pending 2001 90299.00
ag_mv is 1 page against 1471 for the table
```

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select n, total from ag_mv where status = 'pending'" | sed '/^Planning/,$d'
Seq Scan on ag_mv  (cost=0.00..1.02 rows=1 width=15) (actual rows=1.00 loops=1)
  Filter: (status = 'pending'::text)
  Rows Removed by Filter: 1
  Buffers: shared hit=1
```

One page against one thousand four hundred and seventy-one, and one buffer to read it. The plan is a sequential scan with a filter, and there is nothing wrong with that: the object is a single page holding two rows, and descending an index would cost more than reading the page. The filter discarded the one row that was not pending.

## A snapshot, not a view

```console runnable
$ psql -q -c "insert into ag_t (status, amount, created_at) select 'pending', 10.00, timestamptz '2024-03-20' from generate_series(1, 5)" > /dev/null && psql -tAq -c "select 'the view says ' || n || ' and the table says ' || (select count(*) from ag_t where status = 'pending') from ag_mv where status = 'pending'"
the view says 2001 and the table says 2006
```

The view is not a view. It is the answer to its query at the moment it was last populated, stored in something the server treats as a table, and nothing in the server updates it when the underlying rows change. A plain view would have re-run the aggregate and said two thousand and six, for one thousand four hundred and seventy-one pages of work. That is the trade in a sentence: a materialized view is cheap because it is a snapshot, and wrong because it is a snapshot.

## What a refresh locks

How wrong it is allowed to be is a question about how often you refresh it, and what a refresh costs the people reading. The lock modes here are the ones from [[locking]].

```console runnable
$ psql -tAq -c "begin; refresh materialized view ag_mv; select 'a refresh holds ' || string_agg(distinct mode, ', ' order by mode) from pg_locks where relation = 'ag_mv'::regclass and pid = pg_backend_pid(); rollback;"
a refresh holds AccessExclusiveLock, ExclusiveLock, ShareLock
```

```console runnable
$ psql -tAq -c "refresh materialized view concurrently ag_mv" 2>&1 | head -2
ERROR:  cannot refresh materialized view "public.ag_mv" concurrently
HINT:  Create a unique index with no WHERE clause on one or more columns of the materialized view.
```

```console runnable
$ psql -q -c "create unique index ag_mv_status on ag_mv (status)" > /dev/null && psql -tAq -c "begin; refresh materialized view concurrently ag_mv; select 'a concurrent refresh holds ' || string_agg(distinct mode, ', ' order by mode) from pg_locks where relation = 'ag_mv'::regclass and pid = pg_backend_pid(); rollback;"
a concurrent refresh holds AccessShareLock, ExclusiveLock, RowExclusiveLock
```

An ordinary refresh re-runs the query and swaps the contents in, and it takes an access exclusive lock on the view, which is the strongest lock in the server: while it runs, nobody can read the view at all. For a view that exists to make a number cheap, a refresh that blocks every reader is a poor bargain.

The concurrent form avoids it, at the price of a unique index with no WHERE clause, because to apply a difference rather than a replacement the server has to be able to tell which stored row corresponds to which new row. The error message says so outright, and the hint tells you what to build. With the index in place, the strongest lock the refresh takes on the view is an exclusive lock, which conflicts with everything except the access share lock that a SELECT takes. So a concurrent refresh blocks other refreshes and blocks writers and lets readers straight through, which is the whole content of the word.

## What a refresh costs

```console runnable
$ B1=$(psql -tAq -c "select heap_blks_hit + heap_blks_read from pg_statio_user_tables where relname = 'ag_t'") && psql -q -c "refresh materialized view concurrently ag_mv" > /dev/null && B2=$(psql -tAq -c "select heap_blks_hit + heap_blks_read from pg_statio_user_tables where relname = 'ag_t'") && echo "the refresh read $((B2 - B1)) blocks of the table, and the view now says $(psql -tAq -c "select n from ag_mv where status = 'pending'")"
the refresh read 1471 blocks of the table, and the view now says 2006
```

Fourteen hundred and seventy-one blocks of the table, which is every page, which is exactly what the original count cost. The concurrent form also writes the new contents to a temporary table and applies the difference, so it does more work than the plain form, not less; what it buys is that the work happens without holding readers out.

The work has not gone away. It has moved off the read path and onto a schedule. That is a win when the question is asked far more often than the answer has to change, and it is a loss when a refresh every minute replaces one count an hour.

## A summary table

If the staleness is what you cannot accept, keep the number yourself. A summary table is an ordinary table with one row per group, and a rule for keeping it current.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists ag_s" -c "create table ag_s (status text primary key, n bigint not null, total numeric(14,2) not null)" -c "insert into ag_s select status, count(*), sum(amount) from ag_t group by status" -c "vacuum (analyze) ag_s" > /dev/null && psql -tAq -c "select status || ' ' || n || ' ' || total from ag_s order by status" && psql -tAq -c "select 'ag_s is ' || (pg_relation_size('ag_s') / 8192) || ' page' from pg_class where relname = 'ag_s'"
done 198000 9919800.00
pending 2006 90349.00
ag_s is 1 page
```

```console runnable
$ psql -q -c "create or replace function ag_bump() returns trigger language plpgsql as \$\$ begin insert into ag_s (status, n, total) values (new.status, 1, new.amount) on conflict (status) do update set n = ag_s.n + 1, total = ag_s.total + new.amount; return null; end \$\$" -c "create trigger ag_t_bump after insert on ag_t for each row execute function ag_bump()" > /dev/null && psql -tAq -c "select 'the trigger is ' || tgname || ' on ' || tgrelid::regclass || ', ' || case when tgtype & 1 = 1 then 'for each row' else 'for each statement' end from pg_trigger where tgname = 'ag_t_bump'"
the trigger is ag_t_bump on ag_t, for each row
```

The rule here is an after-insert row trigger, which is the subject of [[triggers]]. The function adds one to the row for the status of the new row, with an ON CONFLICT clause so that the first insert for a status creates the row and every later one updates it. It returns null, which for an AFTER trigger is both allowed and ignored. A real one would also handle updates and deletes, and the lesson keeps to inserts to keep the cost visible.

## Reading the summary

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select n, total from ag_s where status = 'pending'" | sed '/^Planning/,$d'
Seq Scan on ag_s  (cost=0.00..1.02 rows=1 width=15) (actual rows=1.00 loops=1)
  Filter: (status = 'pending'::text)
  Rows Removed by Filter: 1
  Buffers: shared hit=1
```

One buffer, same as the materialized view, for the same reason: the object is one page. The difference between the two is not on the read path at all. It is that this number is current, and that currency was paid for somewhere else.

## What the trigger costs

```console runnable
$ U1=$(psql -tAq -c "select n_tup_upd from pg_stat_user_tables where relname = 'ag_s'") && P1=$(psql -tAq -c "select pg_relation_size('ag_s') / 8192") && psql -q -c "insert into ag_t (status, amount, created_at) select 'pending', 1.00, timestamptz '2024-03-22' from generate_series(1, 1000)" > /dev/null && U2=$(psql -tAq -c "select n_tup_upd from pg_stat_user_tables where relname = 'ag_s'") && P2=$(psql -tAq -c "select pg_relation_size('ag_s') / 8192") && echo "a thousand inserts made $((U2 - U1)) updates of one row, and ag_s went from $P1 to $P2 pages"
a thousand inserts made 1000 updates of one row, and ag_s went from 1 to 7 pages
```

```console runnable
$ psql -tAq -c "explain (analyze, buffers off, timing off) insert into ag_t (status, amount, created_at) select 'pending', 1.00, timestamptz '2024-03-21' from generate_series(1, 1000)" | awk '/^Planning/{s = 1} /^Trigger/{print; next} s == 0'
Insert on ag_t  (cost=0.00..12.50 rows=0 width=0) (actual rows=0.00 loops=1)
  ->  Function Scan on generate_series  (cost=0.00..12.50 rows=1000 width=64) (actual rows=1000.00 loops=1)
Trigger ag_t_bump: calls=1000
```

```console runnable
$ psql -tAq -c "select 'the summary says ' || n || ' and the table says ' || (select count(*) from ag_t where status = 'pending') from ag_s where status = 'pending'"
the summary says 4006 and the table says 4006
```

Here is the bill. A thousand inserts into the table made a thousand updates of a single row, and the table holding that row went from one page to seven. Every update writes a new version of the row and leaves the old version behind, so a summary row that every insert touches bloats its table quickly; with autovacuum off, as it is here, the one-page read becomes a seven-page read and keeps growing. On a real table autovacuum would be fighting that, and a hot summary row is one of the few places where you may have to tune it per table.

The second number is how the cost appears in a plan. The trigger line is printed only when the summary is on, which is why the filter used throughout this course would hide it, and it says the trigger ran a thousand times for one statement. A statement-level trigger that aggregated the new rows in one pass would have run once. For a bulk load, that is the difference between one update and a hundred thousand of them.

There is a cost the numbers do not show, too. A single row that every inserting transaction has to update is a serialization point: two concurrent inserts both want that row, and the second one waits for the first to commit. A summary table with one row per group behaves fine when the groups are many and badly when everything funnels into one row.

And the last line is the thing the materialized view could not say: the summary and the table agree.

## MySQL

The same four forms, with one of them missing and the measurement in the handler counters rather than in buffers.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists ag_m; create table ag_m (id int primary key auto_increment, status varchar(10) not null, amount decimal(10,2) not null, created_at datetime not null) engine = innodb; insert into ag_m (status, amount, created_at) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select if(n % 100 = 0, 'pending', 'done'), ((n % 1000) + 1) / 10, date_add('2024-01-01', interval (n div 2000) day) from s; analyze table ag_m;" > /dev/null && mysql learner -N -B --raw -e "select concat('rows ', count(*), ', pending ', sum(status = 'pending')) from ag_m"
rows 200000, pending 2000
```

```console runnable
$ mysql learner -N -B --raw -e "explain select count(*) from ag_m" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type index | key PRIMARY | extra Using index
```

InnoDB does not keep a row count for a table either, so a count of everything walks an index. The access type of index means a full index scan, the key is the primary key, and the note about using the index means the server never went to the row data, which for InnoDB is a slightly odd thing to say: the primary key is the row data, since the table is stored inside its own primary key index. This is a full scan under another name.

```console runnable
$ mysql learner -N -B --raw -e "select concat('the catalog estimate is within one per cent of the count: ', if(abs(cast(table_rows as signed) - 200000) <= 2000, 'yes', 'no')) from information_schema.tables where table_schema = 'learner' and table_name = 'ag_m'"
the catalog estimate is within one per cent of the count: yes
```

The catalog has an estimate for nothing, exactly as PostgreSQL does. The row count in the information schema comes from the index statistics and is not a count; it is within one per cent here and it drifts on a table taking writes. The block checks it as a tolerance rather than printing it, because the number moves between runs.

```console runnable
$ mysql learner -N -B --raw -e "create index ag_m_pend on ag_m (id) where status = 'pending'" 2>&1 | head -1 | sed -E "s/; check.*right syntax to use//"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax near 'where status = 'pending'' at line 1
```

MySQL has no partial indexes. There is no WHERE clause on CREATE INDEX, and the parser objects at exactly the word where. What it offers instead is the full index over the column, which is the next block, and functional key parts when the thing worth indexing is an expression rather than a subset of the rows.

```console runnable
$ mysql learner -N -B --raw -e "create index ag_m_status on ag_m (status); analyze table ag_m;" > /dev/null && mysql learner -N -B --raw -e "explain select count(*) from ag_m where status = 'pending'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type ref | key ag_m_status | extra Using index
```

```console runnable
$ mysql learner -N -B --raw -e "flush status; select count(*) from ag_m where status = 'pending'; show session status like 'Handler_read_%'" | awk -F'\t' '$1 ~ /^Handler_read_(key|next|rnd_next)$/ {print "the filtered count " $1 " " $2}'
the filtered count Handler_read_key 1
the filtered count Handler_read_next 2000
the filtered count Handler_read_rnd_next 0
```

The access type of ref is a lookup of equal values on a non-unique index, and the note about using the index is MySQL saying the answer came from the index alone. The counters are the clearest statement of it anywhere in this lesson: one descent into the index, two thousand entries read in order after it, and zero rows read from the table, which is the counter a table scan increments.

```console runnable
$ mysql learner -N -B --raw -e "drop table if exists ag_ms; create table ag_ms (status varchar(10) primary key, n bigint not null, total decimal(14,2) not null) engine = innodb; insert into ag_ms select status, count(*), sum(amount) from ag_m group by status; drop trigger if exists ag_m_bump; create trigger ag_m_bump after insert on ag_m for each row insert into ag_ms (status, n, total) values (new.status, 1, new.amount) on duplicate key update n = n + 1, total = total + new.amount;" > /dev/null && mysql learner -N -B --raw -e "insert into ag_m (status, amount, created_at) values ('pending', 5.00, '2024-04-01'); select concat('the summary says ', n, ' and the table says ', (select count(*) from ag_m where status = 'pending')) from ag_ms where status = 'pending'"
the summary says 2001 and the table says 2001
```

```console runnable
$ mysql learner -N -B --raw -e "explain select n, total from ag_ms where status = 'pending'" | awk -F'\t' '{print "type " $5 " | key " $7 " | rows " $10}' && mysql learner -N -B --raw -e "flush status; select n, total from ag_ms where status = 'pending'; show session status like 'Handler_read_%'" | awk -F'\t' '$1 ~ /^Handler_read_(key|next|rnd_next)$/ {print "the summary read " $1 " " $2}'
type const | key PRIMARY | rows 1
the summary read Handler_read_key 1
the summary read Handler_read_next 0
the summary read Handler_read_rnd_next 0
```

The summary table pattern is portable, and only the spelling changes. ON DUPLICATE KEY UPDATE is where PostgreSQL writes ON CONFLICT DO UPDATE, and the trigger body is a single statement so it needs no block around it. Reading one row by its primary key gives the access type const, which is the best one MySQL prints: the optimizer can see that a unique lookup against a constant matches at most one row, and it tells you so before the query runs. One handler call answers it.

## SQLite

```console runnable
$ rm -f ag.db && sqlite3 ag.db "create table t (id integer primary key, status text not null, amount real not null); insert into t (status, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select case when n % 100 = 0 then 'pending' else 'done' end, ((n % 1000) + 1) / 10.0 from s; analyze;" && sqlite3 ag.db "select 'rows ' || count(*) || ', pending ' || sum(status = 'pending') from t"
rows 200000, pending 2000
```

```console runnable
$ sqlite3 ag.db "explain query plan select count(*) from t" && printf '.stats vmstep\nselect count(*) from t;\n' | sqlite3 ag.db 2>&1 | tail -1
QUERY PLAN
`--SCAN t
VM-steps: 9
```

Nine steps. The step counter counts bytecode instructions, and one instruction counts the entries of a B-tree, so a plain count of everything is a single instruction wrapped in a loop that runs inside the engine rather than in the bytecode. The counter is blind to this particular query, which is worth knowing before reading the three that follow, where it measures exactly what we want.

```console runnable
$ sqlite3 ag.db "explain query plan select count(*) from t where status = 'pending'" && printf '.stats vmstep\nselect count(*) from t where status = '"'"'pending'"'"';\n' | sqlite3 ag.db 2>&1 | tail -1
QUERY PLAN
`--SCAN t
VM-steps: 602011
```

Six hundred and two thousand and eleven steps for the same table with a condition on it, because now there is bytecode per row: fetch the column, compare it, branch. About three steps a row for two hundred thousand rows.

```console runnable
$ sqlite3 ag.db "create index t_status on t (status); analyze;" && sqlite3 ag.db "explain query plan select count(*) from t where status = 'pending'" && printf '.stats vmstep\nselect count(*) from t where status = '"'"'pending'"'"';\n' | sqlite3 ag.db 2>&1 | tail -1
QUERY PLAN
`--SEARCH t USING COVERING INDEX t_status (status=?)
VM-steps: 6010
```

Six thousand and ten. A descent into the index and then three steps for each of the two thousand entries it finds, which is a hundredth of the work for the same answer. The plan calls it a search using a covering index, the covering part meaning the index held everything the query needed.

```console runnable
$ sqlite3 ag.db "drop index t_status; create index t_pend on t (id) where status = 'pending'; analyze;" && sqlite3 ag.db "explain query plan select count(*) from t where status = 'pending'" && printf '.stats vmstep\nselect count(*) from t where status = '"'"'pending'"'"';\n' | sqlite3 ag.db 2>&1 | tail -1
QUERY PLAN
`--SCAN t USING COVERING INDEX t_pend
VM-steps: 4010
```

SQLite has partial indexes, with the same syntax as PostgreSQL, and four thousand and ten steps against six thousand and ten. The plan says scan rather than search this time, for the same reason the PostgreSQL plan had no index condition: the whole index is the answer, so there is nothing to look for, and the two steps per entry are the two that remain once there is no key to compare.

```console runnable
$ sqlite3 ag.db "create index t_status on t (status); analyze;" && sqlite3 ag.db "explain query plan select count(*) from t" && printf '.stats vmstep\nselect count(*) from t;\n' | sqlite3 ag.db 2>&1 | tail -1
QUERY PLAN
`--SCAN t USING COVERING INDEX t_status
VM-steps: 9
```

The last block is a caution about the instrument rather than a fact about the engine. With a secondary index available, the plain count of everything uses the index instead of the table, because the index is the smaller object, and the plan says so. The step count is nine, exactly what it was over the table, because it is still that one instruction. The plan changed, the work changed, and the counter cannot see it. Every measurement in this course stands in for something, and part of using one is knowing where it stops standing for anything.

## What to remember

- A count or a total visits the rows it counts, so over a whole table it reads every page: fourteen hundred and seventy-one here, whether the predicate matched two thousand rows or none.
- An index over the column turns a filtered count into an index-only scan, five buffers against fourteen hundred and seventy-one, provided the visibility map lets it stay index-only.
- The same index will not serve the unfiltered count at the default page costs, because a hundred and seventy-one random pages plus two hundred thousand index tuples cost more than fourteen hundred and seventy-one sequential pages; at a random page cost of one point one the planner changes its mind on its own.
- A partial index holds only the rows that match its own WHERE clause, so the index over the two thousand pending rows is eight pages where the index over the column is a hundred and seventy-one, and the plan needs no index condition at all.
- A partial index whose key does not carry the second predicate is worse than the scan it replaced, because the server fetches one row per entry from a table where the matching rows are spread over every page: fourteen hundred and seventy-eight buffers. Put the compared column in the key.
- A partial index cannot answer a question about the rows it excludes, and for a predicate matching most of the table a sequential scan is the correct plan.
- A sum over a range stays index-only if the summed column is in the index, which is what INCLUDE is for: two hundred and forty-two buffers against fourteen hundred and seventy-one.
- One insert turned heap fetches from zero into two, because the page it landed on lost its all-visible bit and two index entries point into that page. Vacuum restores the zero.
- A materialized view is a stored result, not a view. It read one buffer and said two thousand and one while the table said two thousand and six.
- A plain refresh takes an access exclusive lock and blocks readers; a concurrent refresh needs a unique index with no WHERE clause and takes an exclusive lock, which lets readers through and blocks writers and other refreshes. Either way the refresh costs the original query: fourteen hundred and seventy-one blocks.
- A summary table maintained by a trigger is always current and charges the write path: a thousand inserts made a thousand updates of one row and grew its table from one page to seven, the plan reports the trigger as a thousand calls, and a single hot row serializes concurrent inserts.
- MySQL walks an index for a count, keeps a drifting estimate in the information schema, has no partial indexes at all, and tells you an index-only answer through the handler counters: one key read, two thousand next reads, no table reads.
- SQLite counts a whole B-tree in one bytecode instruction, so a plain count is nine steps whatever index it uses, while a filtered count goes from six hundred thousand steps to six thousand with an index and four thousand with a partial one.

```quiz
id: ag-q1
question: A count of the pending rows with no index read fourteen hundred and seventy-one buffers and threw away a hundred and ninety-eight thousand rows. What makes it expensive?
options:
  - text: The rows have to be visited to test the condition, and they are spread over every page of the table
    correct: true
  - text: The aggregate has to sort the rows before counting them
    why: A count needs no order. The plan has no sort node in it.
  - text: The condition on status is not sargable
    why: It is a bare column compared to a constant, which is as sargable as a predicate gets. There was simply no index to hand it to.
  - text: Counting is slower than summing because it counts nulls separately
    why: A count of all rows counts rows rather than values, and the scan produces rows of zero width. The cost is visiting them.
explain: Every page of the table was read to find two thousand rows. The rows removed by filter line is the measure of the waste and the argument for an index.
```
```quiz
id: ag-q2
question: The index over status answers the filtered count in five buffers, and reads a hundred and seventy-one buffers for the unfiltered count against the table's fourteen hundred and seventy-one. Why did the planner still choose the table?
options:
  - text: Because a hundred and seventy-one random pages plus the per-tuple cost of two hundred thousand index entries came to more than fourteen hundred and seventy-one sequential pages
    correct: true
  - text: Because an index-only scan cannot produce all the rows of a table
    why: It produced all two hundred thousand of them. The plan says so on its actual row count.
  - text: Because the index had not been analyzed
    why: Index statistics are not what this decision turns on. The costs are computed from the page counts and the row count.
  - text: Because a count of everything always uses a sequential scan in PostgreSQL
    why: Lowering the random page cost to one point one made the planner pick the index for the same query.
explain: Buffers are not the cost model. A ninth of the pages, read at four times the price, with a per-entry CPU charge on top, came out dearer than reading the table in order.
```
```quiz
id: ag-q3
question: The plan using the partial index for the pending count has no index condition line at all. What does that mean?
options:
  - text: The index holds only pending rows, so there is nothing to search for and the whole index is the answer
    correct: true
  - text: The condition was pushed into a filter instead, which is why the scan is cheap
    why: There is no filter line either. A filter would mean rows were produced and then tested.
  - text: The planner dropped the condition and the result is right by accident
    why: The planner proved the index predicate implies the query predicate. That is why it may use the index at all.
  - text: The index is unique, so a condition is unnecessary
    why: It is not unique. The absence of a condition is about which rows the index contains.
explain: A partial index whose predicate covers the query predicate needs no search argument. The server reads it end to end, which here is eight pages.
```
```quiz
id: ag-q4
question: With the partial index over the id column, a count of pending rows with amount above fifty read fourteen hundred and seventy-eight buffers, which is more than the sequential scan. Where did those pages come from?
options:
  - text: Eight pages of index plus a row fetched from the table for every entry, and the pending rows are spread over nearly every page
    correct: true
  - text: The index was read twice, once for each condition
    why: An index is descended once per scan, and the plan prints one index search.
  - text: The planner chose a bitmap scan and the bitmap went lossy
    why: The plan is an ordinary index scan. There is no bitmap and no recheck line.
  - text: The partial index had been bloated by the earlier inserts
    why: Nothing had been inserted at that point, and the index measured eight pages.
explain: The index narrowed the rows to two thousand and did not carry the amount column, so each row had to be fetched from the table to test it. One pending row in a hundred means nearly every page.
```
```quiz
id: ag-q5
question: After one row was inserted, the index-only scan reported two heap fetches rather than zero or one. Why two?
options:
  - text: The page the new row landed on also held an older pending row, and the insert cleared that page's all-visible bit for both entries
    correct: true
  - text: The insert wrote two index entries, one for the key and one for the table pointer
    why: One row produces one entry in that index. Fetches are counted per entry visited, not per entry written.
  - text: Two pages lost their all-visible bits, one of the table and one of the index
    why: The visibility map covers table pages. Index pages have no entry in it.
  - text: The row had to be fetched twice, once for the count and once for the condition
    why: A row is fetched at most once per visit. The two is a count of entries needing a fetch.
explain: Heap fetches are counted per index entry whose table page is not marked all-visible. Two pending entries pointed into the page the insert dirtied, so two had to be checked.
```
```quiz
id: ag-q6
question: The index over created_at was created with amount in an INCLUDE clause. What does that buy?
options:
  - text: The leaf pages carry the amount values, so the sum can be answered from the index without reading the table
    correct: true
  - text: The index is sorted by created_at and then by amount, which makes the range narrower
    why: An included column is not part of the key and takes no part in the ordering. For that you would add it to the key.
  - text: The planner can use the index for a condition on amount alone
    why: An included column cannot be searched. It can only be read once the key has found the entry.
  - text: Amount is stored once per page instead of once per row, which makes the index smaller
    why: Every entry carries its own included values, so the index is larger than one without them.
explain: INCLUDE exists to make a scan index-only. It read two hundred and forty-two pages for sixty-two thousand rows of answer, against fourteen hundred and seventy-one for the table.
```
```quiz
id: ag-q7
question: Five rows were inserted and the materialized view still said two thousand and one while the table said two thousand and six. What is the view?
options:
  - text: A stored result from the last time it was populated, which nothing in the server updates when the rows change
    correct: true
  - text: A view whose query is re-run on read against an older snapshot of the table
    why: Nothing was re-run. A plain view would have read the table and said two thousand and six.
  - text: A cache that expires after a configurable interval
    why: There is no interval. The contents change when a refresh runs and at no other time.
  - text: A view the server keeps current with triggers it creates for you
    why: No such triggers exist. Keeping a number current with a trigger is the separate summary table form.
explain: A materialized view is cheap because it is a snapshot and wrong because it is a snapshot. How wrong it may be is a decision about how often you refresh it.
```
```quiz
id: ag-q8
question: A plain refresh of the materialized view took an access exclusive lock. What does the concurrent form need, and what does it take instead?
options:
  - text: A unique index with no WHERE clause, and an exclusive lock, which lets readers through
    correct: true
  - text: Nothing extra, and a share lock, which lets readers and writers through
    why: Without a unique index the refresh fails with an error, and the lock it does take still blocks writers.
  - text: A primary key on the underlying table, and an access share lock
    why: The index has to be on the view rather than the table, and the strongest mode held was an exclusive lock.
  - text: Only that the view be empty, and no lock at all
    why: Every statement takes some lock. The concurrent refresh in the lesson held three different modes.
explain: To apply a difference rather than a replacement the server has to match stored rows against new rows, which is what the unique index is for. An exclusive lock conflicts with everything except the access share lock a SELECT takes.
```
```quiz
id: ag-q9
question: A thousand inserts into the table made a thousand updates of one row of the summary table, and that table grew from one page to seven. What is the general lesson?
options:
  - text: A summary row that every insert touches accumulates dead row versions and serializes the transactions that update it
    correct: true
  - text: The summary table needs an index, which would have kept it at one page
    why: It has a primary key already. The growth is dead versions of one row, which an index does not prevent.
  - text: The trigger should have been a BEFORE trigger, which does not write
    why: Either timing performs the same update. What changes the cost is per row against per statement.
  - text: The growth is the thousand new rows of the summary table
    why: There are two rows in it, one per status. The pages hold old versions of one of them.
explain: Every update writes a new version and leaves the old one behind, and a single hot row is also a point where concurrent inserts wait for each other. The read stays one page only while vacuum keeps up.
```
```mistakes
- claim: A count of all rows is cheap because it reads no columns.
  reality: It reads no columns and still visits every row. Fourteen hundred and seventy-one pages here, for one number.
- claim: An index on the column always makes a count cheaper.
  reality: It made the filtered count five buffers and left the unfiltered count on a sequential scan, because at the default random page cost the whole index was dearer than the whole table.
- claim: A partial index is a smaller index that serves the same queries.
  reality: It serves only queries whose predicate the planner can see is implied by the index predicate. The count of the done rows went back to a sequential scan.
- claim: Putting the selective column in the index WHERE clause is enough.
  reality: The columns the query compares or reads have to be in the key. The index over id with the predicate on amount cost more than the scan it replaced.
- claim: An index-only scan means no table access.
  reality: It means no table access for the entries whose pages the visibility map marks all-visible. One insert turned a zero into two heap fetches.
- claim: A materialized view keeps itself up to date.
  reality: Nothing updates it between refreshes. It said two thousand and one while the table said two thousand and six.
- claim: Refreshing concurrently is the cheap way to refresh.
  reality: It does more work, not less, because it computes the new contents and applies the difference. What it buys is that readers are not blocked.
- claim: A summary table makes the number free.
  reality: It makes the read one page and charges every insert for it, in dead row versions and in waiting on one hot row.
- claim: A row trigger and a statement trigger cost about the same.
  reality: The plan reported a thousand calls for one statement. A statement-level trigger that aggregated the new rows would have run once.
- claim: The row count in the MySQL information schema is a count.
  reality: It is an estimate from the index statistics. The block checks it as a tolerance because it drifts, exactly as the PostgreSQL catalog estimate does.
```

## Practice

```task
id: ag-count-the-rows-you-care-about
title: "Count the rows you care about"
goal: |
  A table `xa_a` is built with a hundred thousand rows, of which every fiftieth is pending, so two thousand of them match the count you are about to make cheap.

  Measure the count of the pending rows with no index, then build a partial index that can answer it on its own, and write four files.

  1. `removed.txt` -- the rows removed by filter line from the first plan, with leading spaces removed.
  2. `plan.txt` -- the scan node and the index name from the second plan, the words alone with no costs.
  3. `heap.txt` -- the heap fetches line from the second plan, with leading spaces removed.
  4. `cheaper.txt` -- the line `the index read fewer than a tenth of the buffers: yes` or the same line ending in `no`, decided by the buffer counts of the two plans.
folder: /home/learner/lab/ag-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_a" -c "create table xa_a (id bigint generated always as identity primary key, status text not null, amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xa_a (status, amount) select case when g % 50 = 0 then 'pending' else 'done' end, ((g % 1000) + 1) / 10.0 from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xa_a" -c "select pg_prewarm('xa_a')" > /dev/null
hints:
  - "The partial index needs the amount column in neither the key nor an include clause for this count, so an index on id restricted to the pending rows is enough."
  - "Prewarm the new index so that its pages are counted as hits rather than reads."
  - "The first Buffers line of a plan is the total for the whole statement, and grep -o on shared hit= plus a number pulls it out."
checks:
  - name: the scan threw away ninety-eight thousand rows
    run: cd /home/learner/lab/ag-lab/one && test -s removed.txt && cat removed.txt
    expect: |
      Rows Removed by Filter: 98000
  - name: the partial index answered the count on its own
    run: cd /home/learner/lab/ag-lab/one && test -s plan.txt && cat plan.txt
    expect: |
      Index Only Scan using xa_a_pend on xa_a
  - name: and it never went to the table
    run: cd /home/learner/lab/ag-lab/one && test -s heap.txt && cat heap.txt
    expect: |
      Heap Fetches: 0
  - name: the index read a fraction of the pages the scan did
    run: cd /home/learner/lab/ag-lab/one && test -s cheaper.txt && cat cheaper.txt
    expect: |
      the index read fewer than a tenth of the buffers: yes
solution: |
  cd /home/learner/lab/ag-lab/one
  rm -f removed.txt plan.txt heap.txt cheaper.txt p1.txt p2.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from xa_a where status = 'pending'" | sed '/^Planning/,$d' > p1.txt
  grep -o "Rows Removed by Filter: [0-9]*" p1.txt > removed.txt
  B1=$(grep -o "shared hit=[0-9]*" p1.txt | head -1 | cut -d= -f2)
  psql -q -c "create index xa_a_pend on xa_a (id) where status = 'pending'" -c "select pg_prewarm('xa_a_pend')" > /dev/null
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from xa_a where status = 'pending'" | sed '/^Planning/,$d' > p2.txt
  grep -o "Index Only Scan using [a-z_]* on [a-z_]*" p2.txt > plan.txt
  grep -o "Heap Fetches: [0-9]*" p2.txt > heap.txt
  B2=$(grep -o "shared hit=[0-9]*" p2.txt | head -1 | cut -d= -f2)
  if [ $((B2 * 10)) -lt $B1 ]; then echo "the index read fewer than a tenth of the buffers: yes" > cheaper.txt; else echo "the index read fewer than a tenth of the buffers: no" > cheaper.txt; fi
```

```task
id: ag-a-snapshot-and-a-running-total
title: "A snapshot and a running total"
goal: |
  A table `xa_b` is built with fifty thousand rows, of which every hundredth is pending, so five hundred of them are.

  Take a snapshot of the counts per status in a materialized view called `xa_mv`, see it go stale, refresh it without locking readers out, and then keep the same number current with a summary table instead. Write four files.

  1. `stale.txt` -- after five more pending rows are inserted, the line `the view says 500 and the table says 505`.
  2. `error.txt` -- the first line of the error a concurrent refresh gives before the view has a unique index.
  3. `locks.txt` -- the distinct lock modes a concurrent refresh holds on the view once it has one, in alphabetical order, separated by a comma and a space.
  4. `agree.txt` -- after ten more pending rows, the line `the summary says 515 and the table says 515`, from a summary table `xa_s` kept current by an after-insert row trigger.
folder: /home/learner/lab/ag-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop materialized view if exists xa_mv" -c "drop table if exists xa_s" -c "drop table if exists xa_b" -c "create table xa_b (id bigint generated always as identity primary key, status text not null, amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xa_b (status, amount) select case when g % 100 = 0 then 'pending' else 'done' end, ((g % 1000) + 1) / 10.0 from generate_series(1, 50000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xa_b" > /dev/null
hints:
  - "The lock modes are in pg_locks, matched on the view with the regclass cast and on your own backend with pg_backend_pid, and string_agg with distinct and an order by assembles them."
  - "A concurrent refresh may run inside a transaction, so the lock query and a rollback can follow it in the same psql call."
  - "The trigger function body needs no dollar quoting here because it contains no string literal, so a single-quoted body with language plpgsql after it is enough."
checks:
  - name: the view is a snapshot and the snapshot is stale
    run: cd /home/learner/lab/ag-lab/two && test -s stale.txt && cat stale.txt
    expect: |
      the view says 500 and the table says 505
  - name: a concurrent refresh needs something to identify rows by
    run: cd /home/learner/lab/ag-lab/two && test -s error.txt && cat error.txt
    match: 'ERROR: +cannot refresh materialized view .+ concurrently'
  - name: and with it the refresh lets readers through
    run: cd /home/learner/lab/ag-lab/two && test -s locks.txt && cat locks.txt
    expect: |
      AccessShareLock, ExclusiveLock, RowExclusiveLock
  - name: the summary table and the table agree
    run: cd /home/learner/lab/ag-lab/two && test -s agree.txt && cat agree.txt
    expect: |
      the summary says 515 and the table says 515
solution: |
  cd /home/learner/lab/ag-lab/two
  rm -f stale.txt error.txt locks.txt agree.txt
  psql -q -c "set client_min_messages = warning" -c "drop materialized view if exists xa_mv" -c "create materialized view xa_mv as select status, count(*) as n from xa_b group by status" -c "vacuum (analyze) xa_mv" > /dev/null
  psql -q -c "insert into xa_b (status, amount) select 'pending', 10.00 from generate_series(1, 5)" > /dev/null
  psql -tAq -c "select 'the view says ' || n || ' and the table says ' || (select count(*) from xa_b where status = 'pending') from xa_mv where status = 'pending'" > stale.txt
  psql -tAq -c "refresh materialized view concurrently xa_mv" 2>&1 | head -1 > error.txt
  psql -q -c "create unique index xa_mv_status on xa_mv (status)" > /dev/null
  psql -tAq -c "begin; refresh materialized view concurrently xa_mv; select string_agg(distinct mode, ', ' order by mode) from pg_locks where relation = 'xa_mv'::regclass and pid = pg_backend_pid(); rollback;" > locks.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_s" -c "create table xa_s (status text primary key, n bigint not null)" -c "insert into xa_s select status, count(*) from xa_b group by status" -c "create or replace function xa_bump() returns trigger language plpgsql as 'begin insert into xa_s (status, n) values (new.status, 1) on conflict (status) do update set n = xa_s.n + 1; return null; end'" -c "create trigger xa_b_bump after insert on xa_b for each row execute function xa_bump()" > /dev/null
  psql -q -c "insert into xa_b (status, amount) select 'pending', 10.00 from generate_series(1, 10)" > /dev/null
  psql -tAq -c "select 'the summary says ' || n || ' and the table says ' || (select count(*) from xa_b where status = 'pending') from xa_s where status = 'pending'" > agree.txt
```

```task
id: ag-the-other-engines
title: "The other engines"
goal: |
  The same idea in the two other engines, where one of them does not have it.

  In MySQL, build `xa_m` with twenty thousand rows of which every hundredth is pending, ask for a partial index and keep the refusal, then build the index MySQL does have and read the plan. In SQLite, build the same twenty thousand rows in `xa.db` and compare the step count of a filtered count against a partial index with the step count of the same query with no index. Write four files.

  1. `err.txt` -- the first line of the error MySQL gives for an index with a WHERE clause.
  2. `mplan.txt` -- the access type, key and extra column of the MySQL plan for the pending count, as the line `type ref | key xa_m_status | extra Using index`.
  3. `splan.txt` -- the last line of the SQLite query plan once the partial index exists.
  4. `cheaper.txt` -- the line `the partial index is cheaper: yes` or the same line ending in `no`, decided by the two step counts.
folder: /home/learner/lab/ag-lab/three
setup: |
  mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists xa_m; create table xa_m (id int primary key auto_increment, status varchar(10) not null, amount decimal(10,2) not null) engine = innodb; insert into xa_m (status, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select if(n % 100 = 0, 'pending', 'done'), ((n % 1000) + 1) / 10 from s; analyze table xa_m;" > /dev/null
hints:
  - "The MySQL plan fields come out of the tabular EXPLAIN with awk and a tab separator, where the access type is the fifth field, the key the seventh and the extra the twelfth."
  - "A step count comes from the dot stats vmstep setting piped into sqlite3 with the statement after it, and the count is the last line of the output."
  - "Build the SQLite table once and create the partial index after the first measurement, so the two numbers describe the same rows."
checks:
  - name: MySQL has no partial indexes
    run: cd /home/learner/lab/ag-lab/three && test -s err.txt && cat err.txt
    match: ERROR 1064 .*You have an error in your SQL syntax.*
  - name: the index it does have answers the count on its own
    run: cd /home/learner/lab/ag-lab/three && test -s mplan.txt && cat mplan.txt
    expect: |
      type ref | key xa_m_status | extra Using index
  - name: SQLite reads the whole partial index
    run: cd /home/learner/lab/ag-lab/three && test -s splan.txt && cat splan.txt
    match: .*SCAN t USING COVERING INDEX t_pend
  - name: and that costs it less than the scan
    run: cd /home/learner/lab/ag-lab/three && test -s cheaper.txt && cat cheaper.txt
    expect: |
      the partial index is cheaper: yes
solution: |
  cd /home/learner/lab/ag-lab/three
  rm -f err.txt mplan.txt splan.txt cheaper.txt xa.db
  mysql learner -N -B --raw -e "create index xa_m_pend on xa_m (id) where status = 'pending'" 2>&1 | head -1 > err.txt
  mysql learner -N -B --raw -e "create index xa_m_status on xa_m (status); analyze table xa_m;" > /dev/null
  mysql learner -N -B --raw -e "explain select count(*) from xa_m where status = 'pending'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}' > mplan.txt
  sqlite3 xa.db "create table t (id integer primary key, status text not null); insert into t (status) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select case when n % 100 = 0 then 'pending' else 'done' end from s; analyze;"
  P1=$(printf '.stats vmstep\nselect count(*) from t where status = @s;\n' | sed "s/@s/'pending'/" | sqlite3 xa.db 2>&1 | tail -1 | tr -dc '0-9')
  sqlite3 xa.db "create index t_pend on t (id) where status = 'pending'; analyze;"
  sqlite3 xa.db "explain query plan select count(*) from t where status = 'pending'" | tail -1 > splan.txt
  P2=$(printf '.stats vmstep\nselect count(*) from t where status = @s;\n' | sed "s/@s/'pending'/" | sqlite3 xa.db 2>&1 | tail -1 | tr -dc '0-9')
  if [ $P2 -lt $P1 ]; then echo "the partial index is cheaper: yes" > cheaper.txt; else echo "the partial index is cheaper: no" > cheaper.txt; fi
```
