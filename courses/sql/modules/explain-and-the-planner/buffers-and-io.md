---
id: buffers-and-io
title: "BUFFERS and I/O"
summary: "Every node in a measured plan reports how many 8 kB pages it touched and where it found them. This lesson reads those counts: hits against reads, the dirtied and written pages a write leaves behind, the temp blocks a sort spills, the local blocks a temporary table uses, and what a read actually means, which is not what most people assume."
minutes: 50
objectives:
  - Read shared hit, read, dirtied and written out of a measured plan
  - Say what a read means and what it does not mean
  - Empty the cache for one table and compare a cold run with a warm one
  - Tell shared, local and temp buffers apart
  - Use buffer counts rather than times to compare two plans
  - Find the buffer accounting MySQL and SQLite offer in place of this
sources:
  - title: "PostgreSQL EXPLAIN"
    url: https://www.postgresql.org/docs/18/sql-explain.html
  - title: "PostgreSQL pg_buffercache"
    url: https://www.postgresql.org/docs/18/pgbuffercache.html
resources:
  - kind: reference
    title: "PostgreSQL pg_prewarm"
    url: https://www.postgresql.org/docs/18/pgprewarm.html
  - kind: reference
    title: "MySQL InnoDB buffer pool"
    url: https://dev.mysql.com/doc/refman/8.4/en/innodb-buffer-pool.html
---

The previous lesson switched `BUFFERS` off on every plan it printed. This one switches it back on, because the buffer counts are the most useful measurement in the whole plan: they are the only numbers that describe the work done rather than how fast the machine did it, which makes them the only numbers you can compare between two runs, two machines, or two plans.

PostgreSQL reads and writes in pages of eight kilobytes, and it keeps recently used pages in a cache of its own called the shared buffers. Every node in a measured plan reports how many pages it touched and whether each one was already in that cache.

One correction before the numbers, because it is the mistake nearly everybody makes. A page reported as `read` was not in the shared buffers. It does not follow that it came off a disk: the operating system keeps its own cache, and most of the pages PostgreSQL thinks it is reading come from there in microseconds. `read` means a miss in PostgreSQL's cache, nothing more.

## The table and the cache

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists bf_t" -c "create table bf_t (id bigint generated always as identity primary key, cust int not null, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into bf_t (cust, amount, note) select (g % 50) + 1, ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 100000) g" -c "create index bf_t_cu on bf_t (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) bf_t" && psql -tAq -c "select pg_size_pretty(pg_table_size('bf_t')) || ' of table in ' || (pg_relation_size('bf_t') / 8192) || ' pages, index ' || pg_size_pretty(pg_relation_size('bf_t_cu')) || ' in ' || (pg_relation_size('bf_t_cu') / 8192) || ' pages'"
6712 kB of table in 834 pages, index 728 kB in 91 pages
```

Eight hundred and thirty-four pages of table and ninety-one of index, in a cache of a hundred and twenty-eight megabytes.

```console runnable
$ psql -tAq -c "show shared_buffers" -c "select buffers_evicted || ' evicted, ' || buffers_flushed || ' flushed, ' || buffers_skipped || ' skipped' from pg_buffercache_evict_relation('bf_t')"
128MB
838 evicted, 838 flushed, 0 skipped
```

That cache holds sixteen thousand three hundred and eighty-four buffers of eight kilobytes each, so this table fits in it nearly twenty times over. How large it should be is a server setting and belongs to the [[configuration]] module; what matters here is that it is a cache and that a plan tells you whether it was any use. The second command is from the `pg_buffercache` extension and it is what makes the rest of this lesson reproducible: it throws every page of one table out of the cache. Eight hundred and thirty-eight is four more pages than the table has, because a table has two small companion files, the free space map and the visibility map, and their pages live in the same cache.

Evicting pages by hand is a measurement tool, not something you do to a running system.

## A cold run

Now a query against a table with nothing of it cached, with the index evicted too.

```console runnable
$ psql -tAq -c "select buffers_evicted || ' table buffers evicted' from pg_buffercache_evict_relation('bf_t')" -c "select buffers_evicted || ' index buffers evicted' from pg_buffercache_evict_relation('bf_t_cu')" -c "explain (analyze, costs off, timing off, summary off) select count(*) from bf_t where cust = 7" | sed '/^Planning:/,$d'
0 table buffers evicted
1 index buffers evicted
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared read=5
  ->  Index Only Scan using bf_t_cu on bf_t (actual rows=2000.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared read=5
```

`Buffers: shared read=5` says the index-only scan found none of the five pages it needed in the cache. The five are a descent of the B-tree and the leaf pages holding two thousand entries.

Notice what the count is not. It is not five pages of a seven megabyte table, because an index-only scan over two thousand consecutive index entries never looks at the table at all. `Heap Fetches: 0` is the same fact from the other direction.

## The same query again

Nothing has changed except that the pages are now in the cache.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from bf_t where cust = 7" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=5
  ->  Index Only Scan using bf_t_cu on bf_t (actual rows=2000.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=5
```

Five hits instead of five reads. Same plan, same rows, same work, and the only difference in the whole measurement is which side of the cache the pages were on.

This is why a query that is slow once and fast afterwards is not a query problem. It is the first run paying for the pages and every run after it reading them out of memory.

## A sequential scan, cold

The same comparison over the whole table.

```console runnable
$ psql -tAq -c "select buffers_evicted || ' table buffers evicted' from pg_buffercache_evict_relation('bf_t')" -c "explain (analyze, costs off, timing off, summary off) select count(*) from bf_t where amount > 99" | sed '/^Planning:/,$d'
1 table buffers evicted
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared read=834
  ->  Seq Scan on bf_t (actual rows=990.00 loops=1)
        Filter: (amount > '99'::numeric)
        Rows Removed by Filter: 99010
        Buffers: shared read=834
```

Eight hundred and thirty-four reads for eight hundred and thirty-four pages, which is what a sequential scan is: every page of the table, once.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from bf_t where amount > 99" | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: shared hit=834
  ->  Seq Scan on bf_t (actual rows=990.00 loops=1)
        Filter: (amount > '99'::numeric)
        Rows Removed by Filter: 99010
        Buffers: shared hit=834
```

And warm, the same eight hundred and thirty-four as hits.

Put the two plans side by side and you have the real difference between them: five pages against eight hundred and thirty-four, a factor of a hundred and sixty-six, measured in work rather than in milliseconds. That number is the same on a laptop and on a server, which is why it is the one to quote.

## What is in the cache right now

The extension can also tell you what the cache currently holds.

```console runnable
$ psql -tAq -c "select count(*) || ' of the 16384 buffers hold pages of bf_t' from pg_buffercache where relfilenode = pg_relation_filenode('bf_t')" -c "select buffers_evicted || ' evicted' from pg_buffercache_evict_relation('bf_t')" -c "select count(*) || ' after the eviction' from pg_buffercache where relfilenode = pg_relation_filenode('bf_t')" -c "select pg_prewarm('bf_t') || ' pages prewarmed'" -c "select count(*) || ' after the prewarm' from pg_buffercache where relfilenode = pg_relation_filenode('bf_t')"
834 of the 16384 buffers hold pages of bf_t
834 evicted
0 after the eviction
834 pages prewarmed
834 after the prewarm
```

Eight hundred and thirty-four buffers hold pages of this table, which is all of it. Evicting leaves nothing, and `pg_prewarm` from the extension of the same name puts it back in one call, which is the polite way to warm a cache before a measurement instead of running the query twice.

## Buffers that are not shared

Two of the four kinds of buffer in a plan are not the shared cache at all. The first appears when something spills.

```console runnable
$ psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from bf_t order by amount" | sed '/^Planning:/,$d' | grep -E "Sort|Buffers"
Sort (actual rows=100000.00 loops=1)
  Sort Key: amount
  Sort Method: external merge  Disk: 4696kB
  Buffers: shared hit=837, temp read=587 written=588
        Buffers: shared hit=834
```

The sort could not fit a hundred thousand rows in `work_mem`, so it wrote them to temporary files. `temp read=587 written=588` counts those blocks, and the arithmetic ties up exactly: four thousand six hundred and ninety-six kilobytes divided by eight is five hundred and eighty-seven. Temp blocks are the hash and sort spill traffic, and they are the one count that always means real disk activity.

The second kind belongs to temporary tables.

```console runnable
$ psql -q -c "create temp table bf_tmp as select * from bf_t where cust < 6" -c "analyze bf_tmp" -c "explain (analyze, costs off, timing off, summary off) select count(*) from bf_tmp" -t -A | sed '/^Planning:/,$d'
Aggregate (actual rows=1.00 loops=1)
  Buffers: local hit=128
  ->  Seq Scan on bf_tmp (actual rows=10000.00 loops=1)
        Buffers: local hit=128
```

A temporary table lives in the session's own buffers, not in the shared cache, so its pages are counted as `local`. Everything you know about hits and reads applies to them unchanged.

## How long the reads took

If you want to know how much of the time went on reading pages rather than on processing them, there is a setting for it.

```console runnable
$ psql -tAq -c "set track_io_timing = on" -c "select buffers_evicted || ' table buffers evicted' from pg_buffercache_evict_relation('bf_t')" -c "explain (analyze, costs off, timing off, summary off) select count(*) from bf_t where amount > 99" | sed '/^Planning:/,$d' | grep -E "I/O|Buffers"
  Buffers: shared read=834
  I/O Timings: shared read=0.310
        Buffers: shared read=834
        I/O Timings: shared read=0.310
```

`track_io_timing` makes the server time every read and write. The plan then carries an `I/O Timings` line beside the buffer counts, and the number here says that reading those eight hundred and thirty-four pages took a fraction of a millisecond, which tells you they came out of the operating system's cache rather than off a disk.

That number is a measurement, so it will be different every time you run it. The setting costs something on a machine with a slow clock, which is why it is off by default, and it is worth turning on for a session when you are trying to decide whether a statement is slow because of I/O.

## A statement that writes

A read-only query can only hit or read. A write has two more counters.

```console runnable
$ psql -tAq -c "begin" -c "explain (analyze, costs off, timing off, summary off) update bf_t set amount = amount + 1 where cust = 7" -c "rollback" | sed '/^Planning:/,$d'
Update on bf_t (actual rows=0.00 loops=1)
  Buffers: shared hit=17747 read=5 dirtied=859 written=18
  ->  Bitmap Heap Scan on bf_t (actual rows=2000.00 loops=1)
        Recheck Cond: (cust = 7)
        Heap Blocks: exact=833
        Buffers: shared hit=837
        ->  Bitmap Index Scan on bf_t_cu (actual rows=2000.00 loops=1)
              Index Cond: (cust = 7)
              Index Searches: 1
              Buffers: shared hit=4
```

`dirtied=859` is the number of pages this statement modified for the first time, and it is larger than the eight hundred and thirty-four pages of the table because the index was modified too. `written=18` is the number of pages the backend had to write out itself to make room, which is a small number here and a sign of trouble when it is large: it means the cache was full of modified pages and your query had to do the housekeeping.

Then there is `hit=17747` against a table of eight hundred and thirty-four pages, which is the other thing to understand about these counts. They count accesses, not distinct pages. Updating two thousand rows means descending the index two thousand times, and every one of those descents touches the root page again.

## Turning it off

`BUFFERS` has been on by default with `ANALYZE` since PostgreSQL 18. The option to switch it off is the one this course has been using.

```console runnable
$ psql -q -c "vacuum (analyze) bf_t" && psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from bf_t where cust = 7"
Aggregate (actual rows=1.00 loops=1)
  ->  Index Only Scan using bf_t_cu on bf_t (actual rows=2000.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
```

## The planner reads pages too

Since PostgreSQL 16 the option works without `ANALYZE`, and then it reports one thing only.

```console runnable
$ psql -tAq -c "explain (buffers, costs off) select count(*) from bf_t where cust = 7"
Aggregate
  ->  Index Only Scan using bf_t_cu on bf_t
        Index Cond: (cust = 7)
Planning:
  Buffers: shared hit=91
```

Those are the pages the planner read while choosing the plan, almost all of them catalog pages. The count depends on what the session has already looked at, so it falls as a session warms up and is not a number to compare between sessions. It is worth knowing it exists: a statement with a very large planning buffer count is usually a statement against a great many partitions.

## MySQL

InnoDB has a buffer pool that does the same job as the shared buffers, but the optimizer does not report it per node, or at all.

```console runnable
$ mysql learner -N -B -e "show global status like 'Innodb_buffer_pool_read%'" | awk '{print $1}'
Innodb_buffer_pool_read_ahead_rnd
Innodb_buffer_pool_read_ahead
Innodb_buffer_pool_read_ahead_evicted
Innodb_buffer_pool_read_requests
Innodb_buffer_pool_reads
```

Those are server-wide counters, readable before and after a statement if you want a difference, and they are the whole of what is on offer: `read_requests` is every page access and `reads` is the subset that had to come from the file, so the ratio of the two is the buffer pool hit rate for the entire server since it started.

```console runnable
$ mysql learner -N -B --raw -e "explain analyze select count(*) from ea_m where cust = 7;" | sed -E 's/actual time=[0-9.]+\.\.[0-9.]+/actual time=../'
-> Aggregate: count(0)  (cost=200 rows=1) (actual time=.. rows=1 loops=1)
    -> Covering index lookup on ea_m using ea_m_cu (cust=7)  (cost=100 rows=1000) (actual time=.. rows=1000 loops=1)
```

The measured plan has the time, the rows and the loops, and nothing about pages. There is no per-statement page accounting in MySQL without the performance schema, and there is nothing per node at all.

## SQLite

SQLite is a library reading a file, and its cache is a page cache inside the process. The shell reports it per statement.

```console runnable
$ cd /home/learner/lab/ea-probe && sqlite3 ea.db ".stats on" "select count(*) from ea_s where cust = 7" | grep -E "Page cache (hits|misses)|^[0-9]"
400
Page cache hits:                     3
Page cache misses:                   5
```

Three hits and five misses for the indexed query, which is this lesson's cold run in miniature: a fresh process has an empty cache, so almost everything is a miss.

```console runnable
$ cd /home/learner/lab/ea-probe && sqlite3 ea.db ".stats on" "select count(*) from ea_s where note like '%99%'" | grep -E "Page cache (hits|misses)|^[0-9]"
560
Page cache hits:                     3
Page cache misses:                   139
```

The same query shape over a column with no index misses a hundred and thirty-nine pages instead of five. The counters are for the statement rather than for a node, but the comparison they support is exactly the one the buffer counts support in PostgreSQL.

## What to take from this

A buffer is an eight kilobyte page. `hit` means the page was in PostgreSQL's cache and `read` means it was not, which is not the same as saying it came from a disk.

The counts are accesses, not distinct pages. A node can report far more hits than the relation has pages.

`shared` is the main cache, `local` is a temporary table, and `temp` is the spill traffic of a sort or a hash. Temp blocks always mean real file activity, and they point at `work_mem`.

`dirtied` is pages modified for the first time by this statement. `written` is pages the backend had to write out itself, and a large value means the cache was under pressure.

Buffer counts are the fairest way to compare two plans, because they measure work rather than the speed of the machine. Time depends on what else was running; five pages against eight hundred and thirty-four does not.

`pg_buffercache` can show you what is cached and throw a relation out of the cache, and `pg_prewarm` can put it back. Together they are how you measure a cold run and a warm one on purpose instead of by accident.

`track_io_timing` adds an `I/O Timings` line that tells you how much of the time went on reading pages.

MySQL has buffer pool counters for the whole server and nothing per node, and SQLite reports page cache hits and misses per statement in its shell.

```quiz
id: bf-q1
question: A plan node reports Buffers shared read=834. What does that tell you?
options:
  - text: Eight hundred and thirty-four page accesses did not find the page in PostgreSQL's cache
    correct: true
    why: A read is a miss in the shared buffers, and the page may still have come from the operating system's cache.
  - text: Eight hundred and thirty-four pages were read from the disk
    why: The operating system cache sits underneath and usually serves them.
  - text: The table has eight hundred and thirty-four pages
    why: It may, but the count is of accesses, not of distinct pages.
  - text: Eight hundred and thirty-four rows were read
    why: Pages, not rows. A page holds many rows.
explain: Read means not found in shared_buffers. Whether it cost a disk seek is a separate question that I/O timings can answer.
```

```quiz
id: bf-q2
question: An UPDATE reports hit=17747 on a table of 834 pages. How?
options:
  - text: The counts are accesses, so pages touched repeatedly are counted every time
    correct: true
    why: Two thousand index descents touch the root page two thousand times.
  - text: The plan is wrong
    why: It is a measurement, not an estimate.
  - text: The table grew during the statement
    why: Not by a factor of twenty.
  - text: Other sessions' accesses are included
    why: The counts belong to this statement.
explain: Buffer counts are page accesses. Distinct pages touched is a different number that the plan does not print.
```

```quiz
id: bf-q3
question: Which count always means real file activity?
options:
  - text: temp read and temp written
    correct: true
    why: Temp blocks are the spill files of a sort or a hash, and they are written and read from the filesystem.
  - text: shared read
    why: The operating system cache usually serves it.
  - text: shared hit
    why: A hit is memory by definition.
  - text: local hit
    why: Local buffers are the session's own memory.
explain: Temp traffic is the one that is always real, and it is the one that points at work_mem.
```

```quiz
id: bf-q4
question: What does local hit=128 under a scan mean?
options:
  - text: The scan read a temporary table, whose pages live in the session's own buffers
    correct: true
    why: Temporary tables are private to the session and are not cached in the shared buffers.
  - text: The pages came from a local disk rather than a network one
    why: The buffer counts say nothing about the storage.
  - text: The scan was local to one parallel worker
    why: Workers report their own counts, but they are still shared buffers.
  - text: The pages were in the operating system cache
    why: That distinction is not visible in these counts at all.
explain: Shared for ordinary relations, local for temporary ones, temp for spill files.
```

```quiz
id: bf-q5
question: Why compare two plans by their buffer counts rather than their execution times?
options:
  - text: Because the buffer counts measure the work and do not change with the machine or the cache
    correct: true
    why: Time depends on what else is running; the number of pages a plan touches does not.
  - text: Because times are not printed by default
    why: They are, with ANALYZE.
  - text: Because buffer counts are estimates and so are comparable
    why: They are measurements, which is exactly why they are useful.
  - text: Because the time includes the planning
    why: Planning is reported separately.
explain: The same plan on a cold cache and a warm one has the same buffer count and very different times.
```

```quiz
id: bf-q6
question: What does written mean on a node?
options:
  - text: Pages the backend had to write out itself to free space in the cache
    correct: true
    why: Normally the background writer and the checkpointer do that work.
  - text: Pages the statement modified
    why: That is dirtied.
  - text: Pages written to the write-ahead log
    why: The log is accounted separately, under WAL.
  - text: Pages written to a temporary file
    why: Those are counted as temp written.
explain: A large written count means your query did the housekeeping, which usually means the cache is too small or the checkpoints are too far apart.
```

```quiz
id: bf-q7
question: After evicting a relation from the cache with pg_buffercache_evict_relation, the next scan reports reads rather than hits. What has that proved?
options:
  - text: Nothing about the disk; only that the pages were not in PostgreSQL's cache
    correct: true
    why: The eviction empties one cache. The operating system still has its own.
  - text: That the disk is slow
    why: No timing was taken.
  - text: That the table is larger than the shared buffers
    why: It is not; the eviction is what emptied them.
  - text: That the statistics are stale
    why: Nothing here touches statistics.
explain: Eviction gives you a reproducible cold run from PostgreSQL's point of view, which is what the counts measure.
```

```quiz
id: bf-q8
question: What does EXPLAIN (BUFFERS) without ANALYZE report?
options:
  - text: Only the pages the planner read while choosing the plan
    correct: true
    why: Nothing was executed, so there is nothing else to count.
  - text: An estimate of the pages the plan would touch
    why: The planner does not publish that as a buffer count.
  - text: Nothing at all
    why: It reports the planning buffers.
  - text: The same counts as with ANALYZE
    why: Those are measurements of a run that did not happen.
explain: The planning counts are mostly catalog pages, and they fall as a session warms up.
```

```quiz
id: bf-q9
question: Which of these does MySQL offer in place of per-node buffer counts?
options:
  - text: Server-wide buffer pool counters that you read before and after a statement
    correct: true
    why: Innodb_buffer_pool_read_requests and Innodb_buffer_pool_reads are totals for the server.
  - text: A BUFFERS option on EXPLAIN ANALYZE
    why: There is no such option.
  - text: Page counts in the tree format
    why: The tree format carries cost, rows, time and loops only.
  - text: Nothing at all
    why: The counters exist; they are simply not per statement.
explain: The ratio of the two counters is the buffer pool hit rate for the whole server since it started.
```

```mistakes
- text: Reading shared read as a disk read.
  fix: It is a miss in PostgreSQL's cache. The operating system cache usually serves it in microseconds. Turn on track_io_timing if you want to know.
- text: Taking the hit count for the number of distinct pages a node touched.
  fix: The counts are accesses. A node can report twenty times the relation's page count.
- text: Comparing two plans by their execution times on different cache states.
  fix: Compare the buffer counts. They do not move when the cache does.
- text: Ignoring a temp written line because the sort was fast.
  fix: Temp traffic is real file activity and the only thing that removes it is more work_mem or fewer rows.
- text: Treating a large written count as normal.
  fix: It means the backend had to flush dirty pages itself. Look at the cache size and the checkpoint settings.
- text: Evicting buffers on a production server to get a cold measurement.
  fix: The eviction functions are for a test machine. On a live one you have just slowed down everything else.
- text: Expecting local buffers for an ordinary table.
  fix: Local buffers are temporary tables only. Everything else is shared.
- text: Comparing planning buffer counts between two sessions.
  fix: They fall as a session's catalog cache warms. They are only comparable within one session.
- text: Assuming BUFFERS has to be asked for.
  fix: Since PostgreSQL 18 it comes with ANALYZE by default. The option you need is the one that turns it off.
- text: Looking for the same accounting in MySQL.
  fix: There is none per node. The buffer pool counters are server-wide totals, and the difference across a statement is the closest thing available.
```

## Practice

```task
id: bf-cold-and-warm
title: Cold and warm
folder: /home/learner/lab/bf-lab/one
goal: |
  Measure the same query against an empty cache and a full one, and prove that only the words change.

  Create a table xf_a with 40000 rows: a column cust holding the row number modulo 40 plus one, and a column note holding the text note for row followed by the row number. Set the storage parameter parallel_workers to 0 so the plan has one worker. Index cust, and collect statistics with a target of 10000.

  Write the number of pages in the table to pages.txt.

  Then evict the table from the cache with the function pg_buffercache_evict_relation, measure a count of the rows whose note is like a pattern matching 777 anywhere with explain (analyze, costs off, timing off, summary off), and write the read count from the buffers line of the sequential scan to cold.txt. Measure the same statement again and write the hit count to warm.txt.

  Finally evict both the table and its index, measure a count of the rows where cust is 9, and write to index.txt the number of pages that plan touched.
setup: |
  rm -f pages.txt cold.txt warm.txt index.txt
hints:
  - The extension is already installed in this sandbox; the function returns a row with three columns and the first is the one you want.
  - Both the cold and the warm plan print one buffers line per node, and the numbers on them are the same.
checks:
  - name: the table is 295 pages
    run: cd /home/learner/lab/bf-lab/one && test -s pages.txt && cat pages.txt
    expect: |
      295
  - name: a cold scan reads every page
    run: cd /home/learner/lab/bf-lab/one && test -s cold.txt && cat cold.txt
    expect: |
      295
  - name: a warm scan hits every page
    run: cd /home/learner/lab/bf-lab/one && test -s warm.txt && cat warm.txt
    expect: |
      295
  - name: the index-only scan touches three pages
    run: cd /home/learner/lab/bf-lab/one && test -s index.txt && cat index.txt
    expect: |
      3
solution: |
  cd /home/learner/lab/bf-lab/one
  rm -f pages.txt cold.txt warm.txt index.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xf_a" -c "create table xf_a (id bigint generated always as identity primary key, cust int not null, note text not null) with (parallel_workers = 0)" -c "insert into xf_a (cust, note) select (g % 40) + 1, 'note for row ' || g from generate_series(1, 40000) g" -c "create index xf_a_cu on xf_a (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xf_a"
  psql -tAq -c "select pg_relation_size('xf_a') / 8192" > pages.txt
  psql -tAq -c "select buffers_evicted from pg_buffercache_evict_relation('xf_a')" -c "explain (analyze, costs off, timing off, summary off) select count(*) from xf_a where note like '%777%'" | grep "Seq Scan" -A 3 | grep Buffers | sed -E 's/.*read=([0-9]+).*/\1/' > cold.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select count(*) from xf_a where note like '%777%'" | grep "Seq Scan" -A 3 | grep Buffers | sed -E 's/.*hit=([0-9]+).*/\1/' > warm.txt
  psql -tAq -c "select buffers_evicted from pg_buffercache_evict_relation('xf_a')" -c "select buffers_evicted from pg_buffercache_evict_relation('xf_a_cu')" -c "explain (analyze, costs off, timing off, summary off) select count(*) from xf_a where cust = 9" | grep "Index Only Scan" -A 4 | grep Buffers | sed -E 's/.*=([0-9]+).*/\1/' > index.txt
```

```task
id: bf-not-the-shared-cache
title: Not the shared cache
folder: /home/learner/lab/bf-lab/two
goal: |
  Produce the two kinds of buffer that are not the shared cache, and tie one of them to a number you already know.

  Create a table xf_b with 80000 rows: a column amount holding the row number modulo 10000 divided by 100 as a numeric with two decimal places, and a column note holding the text note for row followed by the row number. Set parallel_workers to 0, and collect statistics with a target of 10000.

  Measure a select of every column ordered by amount with explain (analyze, costs off, timing off, summary off). Write the sort method line to method.txt with no leading spaces, and the temp read and written counts to temp.txt, one per line, read first.

  Then write to calc.txt the word yes if the disk figure on the sort method line, divided by eight, equals the temp read count, and no otherwise.

  Finally create a temporary table xf_tmp holding the rows of xf_b whose amount is below 10, measure a count of its rows in the same session, and write the buffers line of the scan node to local.txt with no leading spaces.
setup: |
  rm -f method.txt temp.txt calc.txt local.txt
hints:
  - A temporary table only exists for the session that made it, so the create and the explain have to be options of one psql command.
  - The disk figure is in kilobytes and a page is eight of them.
checks:
  - name: the sort spilled
    run: cd /home/learner/lab/bf-lab/two && test -s method.txt && cat method.txt
    expect: |
      Sort Method: external merge  Disk: 3440kB
  - name: the temp blocks are counted
    run: cd /home/learner/lab/bf-lab/two && test -s temp.txt && cat temp.txt
    expect: |
      430
      431
  - name: the disk figure and the temp read agree
    run: cd /home/learner/lab/bf-lab/two && test -s calc.txt && cat calc.txt
    expect: |
      yes
  - name: a temporary table uses local buffers
    run: cd /home/learner/lab/bf-lab/two && test -s local.txt && cat local.txt
    expect: |
      Buffers: local hit=128
solution: |
  cd /home/learner/lab/bf-lab/two
  rm -f method.txt temp.txt calc.txt local.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xf_b" -c "create table xf_b (id bigint generated always as identity primary key, amount numeric(10,2) not null, note text not null) with (parallel_workers = 0)" -c "insert into xf_b (amount, note) select ((g % 10000) / 100.0)::numeric(10,2), 'note for row ' || g from generate_series(1, 80000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xf_b"
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select * from xf_b order by amount" > p1.txt
  grep "Sort Method" p1.txt | sed 's/^ *//' > method.txt
  grep -o "temp read=[0-9]*" p1.txt | sed -E 's/.*=//' > temp.txt
  grep -o "written=[0-9]*" p1.txt | sed -E 's/.*=//' >> temp.txt
  D=$(sed -E 's/.*Disk: ([0-9]+)kB/\1/' method.txt); R=$(head -1 temp.txt)
  psql -tAq -c "select case when $D / 8 = $R then 'yes' else 'no' end" > calc.txt
  psql -q -c "create temp table xf_tmp as select * from xf_b where amount < 10" -c "analyze xf_tmp" -c "explain (analyze, costs off, timing off, summary off) select count(*) from xf_tmp" -t -A | grep "Seq Scan" -A 1 | grep Buffers | sed 's/^ *//' > local.txt
```

```task
id: bf-what-a-write-costs
title: What a write costs
folder: /home/learner/lab/bf-lab/three
goal: |
  Find the two counters that only a writing statement has, and switch the whole accounting off.

  Create a table xf_c with 20000 rows: a column cust holding the row number modulo 20 plus one, and a column amount holding the row number modulo 100 as a numeric with two decimal places. Set parallel_workers to 0, index cust, and collect statistics with a target of 10000.

  Open a transaction, measure an update that adds one to the amount of every row whose cust is 4 with explain (analyze, costs off, timing off, summary off), and roll back. From the buffers line of the top node, write to dirty.txt the name of the counter that says how many pages the statement modified for the first time, and to flush.txt the name of the counter that says how many pages the backend wrote out itself.

  Measure the same count of rows twice more. First a select of the rows where cust is 4, and write to clean.txt the word yes if its buffers line has neither of those two counters on it, and no otherwise. Then the same select with buffers off, and write the number of buffers lines in that plan to none.txt.

  Finally write the number of rows in the table to rows.txt, which the rollback should have left alone.
setup: |
  rm -f dirty.txt flush.txt clean.txt none.txt rows.txt
hints:
  - The counter names are words on the buffers line, so grep -o can pull them out without their numbers.
  - grep -c prints a count even when it is zero.
checks:
  - name: the counter for pages modified
    run: cd /home/learner/lab/bf-lab/three && test -s dirty.txt && cat dirty.txt
    expect: |
      dirtied
  - name: the counter for pages the backend flushed
    run: cd /home/learner/lab/bf-lab/three && test -s flush.txt && cat flush.txt
    expect: |
      written
  - name: a read-only statement has neither
    run: cd /home/learner/lab/bf-lab/three && test -s clean.txt && cat clean.txt
    expect: |
      yes
  - name: buffers off leaves no buffers lines and the rollback left the rows
    run: cd /home/learner/lab/bf-lab/three && test -s none.txt && test -s rows.txt && cat none.txt rows.txt
    expect: |
      0
      20000
solution: |
  cd /home/learner/lab/bf-lab/three
  rm -f dirty.txt flush.txt clean.txt none.txt rows.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xf_c" -c "create table xf_c (id bigint generated always as identity primary key, cust int not null, amount numeric(10,2) not null) with (parallel_workers = 0)" -c "insert into xf_c (cust, amount) select (g % 20) + 1, (g % 100)::numeric(10,2) from generate_series(1, 20000) g" -c "create index xf_c_cu on xf_c (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xf_c"
  psql -tAq -c "begin" -c "explain (analyze, costs off, timing off, summary off) update xf_c set amount = amount + 1 where cust = 4" -c "rollback" | grep Buffers | head -1 > u.txt
  grep -o "dirtied" u.txt > dirty.txt
  grep -o "written" u.txt > flush.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off) select amount from xf_c where cust = 4" | grep Buffers | head -1 > s.txt
  grep -qE "dirtied|written" s.txt && echo no > clean.txt || echo yes > clean.txt
  psql -tAq -c "explain (analyze, costs off, timing off, summary off, buffers off) select amount from xf_c where cust = 4" | grep -c Buffers > none.txt
  psql -tAq -c "select count(*) from xf_c" > rows.txt
```
