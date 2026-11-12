---
id: a-tuning-session
title: "A tuning session"
summary: "The whole module in order, on one workload. Turn on the statement store, find the statement that costs the most, get its plan with the real values from auto_explain, change one thing, and measure the same number again. With the statement store in MySQL and the index adviser in SQLite."
minutes: 55
objectives:
  - Install pg_stat_statements and understand why it needs a restart
  - Read the statement store and pick the statement that matters, not the one that looks worst
  - Get the plan of a statement you did not write, with its real parameter values
  - Make one change and measure the same number again
  - Know what the statement store does not record
---

The seven lessons before this one were each a technique. This one is the order you apply them in, because the order is where most tuning goes wrong: somebody reads the code, finds a query that looks expensive, indexes it, and the application is exactly as slow as it was.

The order is: measure, then look, then change one thing, then measure the same thing again. Four steps, and the first one is the one people skip. You cannot pick the statement to fix by reading code, because the cost of a statement is how long it takes multiplied by how often it runs, and the code only shows you the first half.

Everything below runs on one small workload, built to be wrong in two of the ways the earlier lessons describe. You will not be told which two.

## The instrument

```console runnable
$ psql -tAq -c "select name || ' ' || default_version || ' | installed ' || coalesce(installed_version, 'no') from pg_available_extensions where name = 'pg_stat_statements'"
pg_stat_statements 1.12 | installed no
```

The statement store is an extension, available on every normal PostgreSQL installation and not installed by default. [[extensions]] covers the mechanism; this is the one extension worth installing on every server you own.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "create extension pg_stat_statements" && psql -tAq -c "select extname || ' ' || extversion from pg_extension where extname = 'pg_stat_statements'" && psql -tAq -c "select count(*) from pg_stat_statements" 2>&1 | tail -1
pg_stat_statements 1.12
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

And the first thing it teaches is about extensions in general. Creating it worked, because an extension is a set of SQL objects and creating them is ordinary DDL. Reading it failed, because the view is a window onto a counter table that lives in shared memory, and shared memory is allocated when the server starts. A library that needs shared memory has to be listed before any of that happens.

```console runnable
$ psql -q -c "alter system set shared_preload_libraries = 'pg_stat_statements'" -c "select pg_reload_conf()" > /dev/null && psql -tAq -c "select coalesce(nullif(setting, ''), 'still empty') || ' | pending_restart ' || pending_restart from pg_settings where name = 'shared_preload_libraries'"
still empty | pending_restart true
```

So you set it, and nothing happens. Reloading the configuration is not enough: the setting is marked as needing a restart, which is what the catalog says in a column written for exactly this question, and the running value is still empty.

```console runnable
$ sudo pg_ctlcluster 18 main restart && psql -tAq -c "show shared_preload_libraries" && psql -tAq -c "select 'it is recording: ' || (count(*) > 0) from pg_stat_statements"
pg_stat_statements
it is recording: true
```

A restart, and the library is loaded and already recording. Everything from here on is a question asked of a table the server has been filling in since that moment.

## One row per shape, not one row per statement

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -c "select 1" -c "select 2" -c "select 3" > /dev/null && psql -tAq -c "select calls || ' calls of one shape | ' || query from pg_stat_statements where query = 'select \$1'"
3 calls of one shape | select $1
```

Three statements with three different literals became one row with three calls, because the store normalises: it replaces every constant with a parameter marker and keys the row on the result. This is the single thing that makes it useful. The lesson on the N plus one problem earlier in this module counted shapes by stripping the literals out of log lines with a shell pipeline; this is that same operation done by the server, continuously, for nothing.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists ts_o" -c "create table ts_o (id bigint generated always as identity primary key, cust int not null, status text not null, note text not null, created_at timestamptz not null, amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into ts_o (cust, status, note, created_at, amount) select 1 + (g % 200), case when g % 100 = 0 then 'pending' else 'done' end, 'n' || g, timestamptz '2026-01-01' + (g % 101) * interval '1 day', (g % 1000) / 10.0 from generate_series(1, 200000) g" -c "create index ts_o_cust on ts_o (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ts_o" -c "select pg_prewarm('ts_o'), pg_prewarm('ts_o_cust'), pg_prewarm('ts_o_pkey')" > /dev/null && psql -tAq -c "select 'orders ' || count(*) || ' | pending ' || count(*) filter (where status = 'pending') || ' | pages ' || pg_relation_size('ts_o') / 8192 from ts_o"
orders 200000 | pending 2000 | pages 1770
```

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -c "select count(*) from ts_o where cust in (1, 2, 3)" -c "select count(*) from ts_o where cust in (4, 5, 6, 7, 8)" -c "select count(*) from ts_o where cust in (9)" > /dev/null && psql -tAq -c "select calls || ' calls | ' || query from pg_stat_statements where query like '%cust in%' and query not like '%pg_stat_statements%' order by calls desc"
2 calls | select count(*) from ts_o where cust in ($1 /*, ... */)
1 calls | select count(*) from ts_o where cust in ($1)
```

A list of values is normalised further than you might expect. The three-element list and the five-element list became one row with two calls, printed with a marker that says the rest of the list was folded away, while the single-element list stayed its own row. Which means that code building an IN list of whatever length is not going to spray your statement store with thousands of one-call rows, as it would have on an older server.

## The workload

```console runnable
$ { psql -tAq -c "select 'select count(*) from ts_o where upper(status) = ''PENDING'';' from generate_series(1, 20) g"; psql -tAq -c "select 'select sum(amount) from ts_o where cust = ' || g || ';' from generate_series(1, 200) g"; echo "select count(distinct note) from ts_o;"; psql -tAq -c "select 'select note from ts_o where id = ' || g || ';' from generate_series(1, 50) g"; } > work.sql && echo "statements in the workload: $(wc -l < work.sql)" && awk '{gsub(/[0-9]+/, "N"); print}' work.sql | sort | uniq -c | sort -rn | sed -E 's/^ +([0-9]+) /\1 x /'
statements in the workload: 271
200 x select sum(amount) from ts_o where cust = N;
50 x select note from ts_o where id = N;
20 x select count(*) from ts_o where upper(status) = 'PENDING';
1 x select count(distinct note) from ts_o;
```

Four shapes, two hundred and seventy-one statements, and the counts are the shape of a real application: the thing that runs two hundred times, the thing that runs fifty times, the thing that runs twenty times, and the report that runs once. The shell pipeline that produced that summary is the same trick as the normalisation above, done crudely with a substitution of digits.

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work.sql > /dev/null && echo "the workload has run once"
the workload has run once
```

## Which statement is costing you

```console runnable
$ psql -tAq -c "select row_number() over (order by total_exec_time desc) || ' | ' || calls || ' calls | ' || rows || ' rows | ' || query from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%' order by total_exec_time desc"
1 | 20 calls | 20 rows | select count(*) from ts_o where upper(status) = $1
2 | 1 calls | 1 rows | select count(distinct note) from ts_o
3 | 200 calls | 200 rows | select sum(amount) from ts_o where cust = $1
4 | 50 calls | 50 rows | select note from ts_o where id = $1
```

Ordered by total time, which is the only ordering that answers the question you actually have. The statement at the top runs twenty times out of two hundred and seventy-one, which is less than eight per cent of the statements in the workload, and it is where the time went.

```console runnable
$ psql -tAq -c "select row_number() over (order by mean_exec_time desc) || ' | ' || calls || ' calls | ' || query from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%' order by mean_exec_time desc"
1 | 1 calls | select count(distinct note) from ts_o
2 | 20 calls | select count(*) from ts_o where upper(status) = $1
3 | 200 calls | select sum(amount) from ts_o where cust = $1
4 | 50 calls | select note from ts_o where id = $1
```

Ordered by the average instead, the answer is different. The report that runs once has the worst average in the workload and the second place by total time.

```console runnable
$ psql -tAq -c "select 'most total time | ' || query from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%' order by total_exec_time desc limit 1" && psql -tAq -c "select 'worst average | ' || query from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%' order by mean_exec_time desc limit 1"
most total time | select count(*) from ts_o where upper(status) = $1
worst average | select count(distinct note) from ts_o
```

Side by side, because this is the distinction the whole lesson rests on. Both numbers are true and they answer different questions. The average answers how bad is this statement when it runs, which is the right question when a user is waiting for it. The total answers where is the server time going, which is the right question when you have a server that is too busy and a list of things you could change. If you tune the worst average here, you will make the right change to the wrong statement.

The honest caveat on both numbers is that an average over a statement that behaves differently for different values tells you very little, and the store has a standard deviation column and minimum and maximum columns for exactly that reason. A statement whose maximum is a thousand times its minimum is a statement whose average is a story about a mixture.

## And what it is spending

```console runnable
$ psql -tAq -c "select calls || ' calls | ' || shared_blks_hit || ' blocks | ' || shared_blks_hit / calls || ' blocks a call | ' || query from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%' order by total_exec_time desc"
20 calls | 35400 blocks | 1770 blocks a call | select count(*) from ts_o where upper(status) = $1
1 calls | 1773 blocks | 1773 blocks a call | select count(distinct note) from ts_o
200 calls | 200546 blocks | 1002 blocks a call | select sum(amount) from ts_o where cust = $1
50 calls | 203 blocks | 4 blocks a call | select note from ts_o where id = $1
```

The same four rows ordered the same way, with the blocks each one touched. Three things are worth reading off this.

The first is that the statement at the top reads the whole table every time it runs, because the table is one thousand seven hundred and seventy pages and so is every one of its twenty calls. The second is that the statement in third place read two hundred thousand blocks, which is more than everything else in the workload put together, at a thousand blocks a call. It is third by time and first by blocks, because every one of those blocks was already in the cache and a cached block hit is cheap. The third is the last row, where fifty primary key lookups cost four blocks each.

That disagreement between the time ordering and the block ordering is not a problem with either number. It is why the store records both.

```console runnable
$ psql -tAq -c "select 'plans ' || plans || ' | calls ' || calls || ' | total_plan_time ' || total_plan_time || ' | track_planning ' || current_setting('pg_stat_statements.track_planning') from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'"
plans 0 | calls 20 | total_plan_time 0 | track_planning off
```

One thing the store is not recording here. Planning is counted in its own columns, and they are zero, because counting it is off by default -- it costs a little on every statement. [[explain-and-the-planner]] showed how much planning can cost on a statement that is hard to plan; if you suspect that, this is the switch, and it needs no restart.

## From a statement to its plan

The store has given us a statement. It has not given us a plan, and it cannot: it holds no plan and it holds no parameter values, so you cannot take the row and run it. What you have is a shape with a parameter marker where the interesting value was.

```console runnable
$ OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_analyze = on" -c "set auto_explain.log_buffers = on" -c "set auto_explain.log_timing = off" -c "select count(*) from ts_o where upper(status) = 'PENDING'" > /dev/null && sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a -A 7 "plan:" | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\]/TIME [PID]/; s/duration: [0-9.]+ ms/duration: D ms/'
TIME [PID] learner@learner LOG:  duration: D ms  plan:
	Query Text: select count(*) from ts_o where upper(status) = 'PENDING'
	Aggregate  (cost=4772.50..4772.51 rows=1 width=8) (actual rows=1.00 loops=1)
	  Buffers: shared hit=1770
	  ->  Seq Scan on ts_o  (cost=0.00..4770.00 rows=1000 width=0) (actual rows=2000.00 loops=1)
	        Filter: (upper(status) = 'PENDING'::text)
	        Rows Removed by Filter: 198000
	        Buffers: shared hit=1770
```

So you ask the server to log the plan of the statements it runs, which is what auto_explain does. It is a module rather than an extension -- there is nothing to create, and it loads into one session without a restart -- and with the duration threshold at zero and analyze turned on, every statement in that session leaves its plan in the log.

Read what it logged. The query text is the real statement with the real literal in it, not the normalised shape. The plan underneath is the one the server really used, with actual row counts and buffer counts, and it says what the problem is in one line: a sequential scan whose filter threw away one hundred and ninety-eight thousand of the two hundred thousand rows it read. The predicate is the one from the first lesson of this module, with the column buried inside a function call.

On a real server you would not set the threshold to zero; you would set it to something like a hundred milliseconds and let the slow statements log their own plans, which is how you get the plan of a statement that was slow at three in the morning. [[monitoring]] has the rest of the logging settings.

## The first change

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "create index ts_o_upper_status on ts_o (upper(status))" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ts_o" -c "select pg_prewarm('ts_o_upper_status')" > /dev/null && psql -tAq -c "select 'ts_o_upper_status ' || pg_relation_size('ts_o_upper_status') / 8192 || ' pages against the table ' || pg_relation_size('ts_o') / 8192"
ts_o_upper_status 171 pages against the table 1770
```

An index on the expression, which is the fix the first lesson of this module arrived at. It is one hundred and seventy-one pages against the table's one thousand seven hundred and seventy, so it costs about a tenth of the table in disk and the write path pays for maintaining it.

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work.sql > /dev/null && psql -tAq -c "select row_number() over (order by total_exec_time desc) || ' | ' || calls || ' calls | ' || query from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%' order by total_exec_time desc"
1 | 1 calls | select count(distinct note) from ts_o
2 | 200 calls | select sum(amount) from ts_o where cust = $1
3 | 20 calls | select count(*) from ts_o where upper(status) = $1
4 | 50 calls | select note from ts_o where id = $1
```

Re-run the same workload, read the same list, and the order has changed. The statement that was first is now third, and the report nobody touched is first. That reordering is the measurement: not that the plan got better, but that the thing you were trying to make cheaper stopped being the most expensive thing in the workload.

```console runnable
$ psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work.sql > /dev/null && B1=$(psql -tAq -c "select round(total_exec_time::numeric) from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'") && psql -q -c "drop index ts_o_upper_status" -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work.sql > /dev/null && B2=$(psql -tAq -c "select round(total_exec_time::numeric) from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'") && if [ $((B1 * 20)) -lt $B2 ]; then echo "the twenty counts with the index were more than twenty times cheaper"; elif [ $((B1 * 10)) -lt $B2 ]; then echo "the twenty counts with the index were more than ten times cheaper"; elif [ $((B1 * 2)) -lt $B2 ]; then echo "the twenty counts with the index were more than twice as cheap"; else echo "the twenty counts with the index were no cheaper"; fi
the twenty counts with the index were more than twenty times cheaper
```

And the size of it, measured by running the same twenty statements with the index and then without it, and comparing the totals the store recorded for that one shape.

## What the block counts could not tell you

```console runnable
$ psql -tAq -c "select 'without the index | ' || calls || ' calls | ' || shared_blks_hit / calls || ' blocks a call' from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'" && psql -q -c "set client_min_messages = warning" -c "create index ts_o_upper_status on ts_o (upper(status))" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ts_o" -c "select pg_prewarm('ts_o_upper_status')" -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work.sql > /dev/null && psql -tAq -c "select 'with the index    | ' || calls || ' calls | ' || shared_blks_hit / calls || ' blocks a call' from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'"
without the index | 20 calls | 1770 blocks a call
with the index    | 20 calls | 1774 blocks a call
```

This is the most interesting number in the lesson. The blocks a call did not change. The statement got more than twenty times cheaper and it is reading as many pages as it was before, give or take four.

```console runnable
$ OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_analyze = on" -c "set auto_explain.log_buffers = on" -c "set auto_explain.log_timing = off" -c "select count(*) from ts_o where upper(status) = 'PENDING'" > /dev/null && sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a -A 6 "plan:" | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\]/TIME [PID]/; s/duration: [0-9.]+ ms/duration: D ms/'
TIME [PID] learner@learner LOG:  duration: D ms  plan:
	Query Text: select count(*) from ts_o where upper(status) = 'PENDING'
	Aggregate  (cost=268.75..268.76 rows=1 width=8) (actual rows=1.00 loops=1)
	  Buffers: shared hit=1774
	  ->  Index Scan using ts_o_upper_status on ts_o  (cost=0.29..263.75 rows=2000 width=0) (actual rows=2000.00 loops=1)
	        Index Cond: (upper(status) = 'PENDING'::text)
	        Index Searches: 1
```

The plan says why. The index scan found the two thousand matching rows by descending the index, but it still has to fetch those rows from the table, and the fifth lesson of this module established what that costs on this data: one row in a hundred is pending, a page holds well over a hundred rows, so two thousand rows scattered through one thousand seven hundred and seventy pages touch essentially every page. The pages are the same pages. What went away is the work, which was two hundred thousand calls of a function and two hundred thousand comparisons, and the planner's cost estimate fell from four thousand seven hundred to two hundred and sixty-nine to say so.

Every measurement in this course until this module was a block count, and here is a change worth having that a block count cannot see. That is the argument for having a clock in your instrument, and it is the reason the statement store is the tool this lesson is built on.

## The second change

```console runnable
$ psql -tAq -c "select 'the loop | ' || calls || ' calls | ' || rows || ' rows | ' || shared_blks_hit || ' blocks' from pg_stat_statements where query like '%sum(amount)%' and query not like '%pg_stat_statements%'" && psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -c "select cust, sum(amount) from ts_o group by cust" > /dev/null && psql -tAq -c "select 'one statement | ' || calls || ' calls | ' || rows || ' rows | ' || shared_blks_hit || ' blocks' from pg_stat_statements where query like '%sum(amount)%' and query not like '%pg_stat_statements%'"
the loop | 200 calls | 200 rows | 200546 blocks
one statement | 1 calls | 200 rows | 1770 blocks
```

The second thing wrong with the workload is the shape the fourth lesson of this module is about: two hundred statements that are each a tenth of a millisecond, which the store shows as two hundred calls and two hundred thousand blocks. One grouped statement answers all two hundred questions, and it reads the table once.

Note that this one is cheaper on both counts, blocks as well as statements, which is not what the N plus one lesson measured. There, the loop was index-only and the join read more. Here each lookup in the loop fetches a thousand rows from the heap, so the loop reads the whole table two hundred times over and one sequential scan is a bargain. Same pathology, different arithmetic, and the only way to know which one you have is to look.

```console runnable
$ { psql -tAq -c "select 'select count(*) from ts_o where upper(status) = ''PENDING'';' from generate_series(1, 20) g"; echo "select cust, sum(amount) from ts_o group by cust;"; echo "select count(distinct note) from ts_o;"; psql -tAq -c "select 'select note from ts_o where id = ' || g || ';' from generate_series(1, 50) g"; } > work2.sql && psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work2.sql > /dev/null && psql -tAq -c "select row_number() over (order by total_exec_time desc) || ' | ' || calls || ' calls | ' || query from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%' order by total_exec_time desc"
1 | 1 calls | select count(distinct note) from ts_o
2 | 1 calls | select cust, sum(amount) from ts_o group by cust
3 | 20 calls | select count(*) from ts_o where upper(status) = $1
4 | 50 calls | select note from ts_o where id = $1
```

The workload with both changes in it. The top of the list is now the report that runs once, which has been second or first all the way through and which nothing in this lesson has touched.

That is the normal end of a tuning session. The list is a queue, not a verdict: you take the top item, you fix it, and the thing that was second becomes the thing that is first. You stop when the top of the list is something you are willing to pay for, which here it is -- a report that runs once and reads the table once has nothing wrong with it.

## The measurement that counts

```console runnable
$ psql -q -c "drop index ts_o_upper_status" -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work.sql > /dev/null && W1=$(psql -tAq -c "select round(sum(total_exec_time)::numeric) from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%'") && psql -q -c "set client_min_messages = warning" -c "create index ts_o_upper_status on ts_o (upper(status))" -c "set default_statistics_target = 10000" -c "vacuum (analyze) ts_o" -c "select pg_prewarm('ts_o_upper_status')" -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work2.sql > /dev/null && W2=$(psql -tAq -c "select round(sum(total_exec_time)::numeric) from pg_stat_statements where query like '%ts_o%' and query not like '%pg_stat_statements%'") && if [ $((W2 * 10)) -lt $W1 ]; then echo "the whole workload after both changes was more than ten times cheaper"; elif [ $((W2 * 3)) -lt $W1 ]; then echo "the whole workload after both changes was more than three times cheaper"; elif [ $((W2 * 2)) -lt $W1 ]; then echo "the whole workload after both changes was more than twice as cheap"; else echo "the whole workload after both changes was no cheaper"; fi
the whole workload after both changes was more than three times cheaper
```

The number that matters, measured last: the whole workload, before and after, as the sum of the time the server spent on it. More than three times cheaper for two changes, one of them an index and one of them a rewrite.

Three disciplines are worth stating plainly, because they are what separates this from guessing.

Change one thing at a time. If you had made both changes at once you would have this number and no idea which change earned it, and no way to notice that one of them made something else worse.

Measure the same number you measured first. A plan that looks nicer is not a measurement, and neither is a faster statement in isolation: the workload is what the server runs.

Reset the counters when you want a window. Everything above compared like with like because every run started with a reset, so each reading covered exactly one run of the workload. Without that, the counters are cumulative since the server started and you are comparing a before that includes the after.

## What the instrument costs

```console runnable
$ psql -tAq -c "select 'max ' || current_setting('pg_stat_statements.max') || ' | dealloc ' || dealloc || ' | track ' || current_setting('pg_stat_statements.track') from pg_stat_statements_info" && psql -tAq -c "select 'shapes tracked right now: ' || count(*) from pg_stat_statements"
max 5000 | dealloc 0 | track top
shapes tracked right now: 7
```

It is not free. The store keeps a fixed number of rows in shared memory -- five thousand by default -- and when a workload has more distinct shapes than that, the least used rows are evicted and a counter records each eviction. A nonzero eviction count means you are losing information, and it usually means something in the application is building statements that do not normalise, which is itself worth finding. The track setting says whether statements inside functions are counted separately or folded into the statement that called them.

```console runnable
$ psql -q -c "alter system reset shared_preload_libraries" > /dev/null && sudo pg_ctlcluster 18 main restart && psql -tAq -c "show shared_preload_libraries" | sed 's/^$/(it is empty again)/' && psql -tAq -c "select count(*) from pg_stat_statements" 2>&1 | tail -1
(it is empty again)
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

And taking it off is the two steps in reverse, which is worth doing here so the server is left as it was found. In production you would leave it on: a few hundred bytes a shape and a counter update per statement is one of the best trades available in a database server. [[configuration]] has the rest of what `alter system` can do.

## MySQL

```console runnable
$ mysql learner -N -B --raw -e "select concat('performance_schema ', @@performance_schema, ' | rows in the digest table ', (select count(*) from performance_schema.events_statements_summary_by_digest))"
performance_schema 0 | rows in the digest table 0
```

MySQL's equivalent is better in one way: it is built in, needs no restart, and normalises statements into a digest table exactly as PostgreSQL does. On this server it is off, which the first number says, and with it off the digest table exists and is empty. Turning the performance schema on is a configuration change and a restart, which is the same trade PostgreSQL asked for.

```console runnable
$ mysql learner -N -B --raw -e "drop table if exists ts_m; create table ts_m (id int primary key auto_increment, cust int not null, status varchar(10) not null, amount decimal(10,2) not null) engine = innodb;" && mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 60000; insert into ts_m (cust, status, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 50000) select 1 + (n % 200), if(n % 100 = 0, 'pending', 'done'), (n % 1000) / 10.0 from s; create index ts_m_cust on ts_m (cust); analyze table ts_m;" > /dev/null && mysql learner -N -B --raw -e "select concat('rows ', count(*), ' | pending ', sum(status = 'pending')) from ts_m"
rows 50000 | pending 500
```

So the measurement here uses the other instrument MySQL has, which is the slow query log. It is a log of statements with a duration threshold, and it can write to a table.

```console runnable
$ mysql learner -N -B --raw -e "set global log_output = 'TABLE'; set global long_query_time = 0; set global slow_query_log = 'ON'; truncate table mysql.slow_log;" && { seq 1 20 | awk '{print "select count(*) from ts_m where upper(status) = \047PENDING\047;"}'; seq 1 100 | awk '{print "select sum(amount) from ts_m where cust = " $1 ";"}'; } > my_w.sql && mysql learner -N -B --raw < my_w.sql > /dev/null && mysql learner -N -B --raw -e "select concat('rows in the slow log for the workload: ', count(*)) from mysql.slow_log where convert(sql_text using utf8mb4) like 'select%from ts_m%' and convert(sql_text using utf8mb4) not like '%slow_log%'"
rows in the slow log for the workload: 120
```

With the threshold at zero it logs everything, which turns it into a statement store you have to aggregate yourself -- the same position the N plus one lesson was in with the PostgreSQL log.

```console runnable
$ mysql learner -N -B --raw -e "select concat(c, ' x ', q, ' | examined ', e) from (select count(*) c, regexp_replace(convert(sql_text using utf8mb4), '[0-9]+', 'N') q, sum(rows_examined) e from mysql.slow_log where convert(sql_text using utf8mb4) like 'select%from ts_m%' and convert(sql_text using utf8mb4) not like '%slow_log%' group by q) t order by c desc"
100 x select sum(amount) from ts_m where cust = N | examined 25000
20 x select count(*) from ts_m where upper(status) = 'PENDING' | examined 1000000
```

And the aggregation is ordinary SQL: normalise the statement text with a regular expression, group by the result, and sum. Two shapes, with the rows each one examined. The second is the interesting one: twenty calls examining a million rows between them.

Rows examined is MySQL's own measure of work and the closest thing it has to the block counts above. It counts rows handed from the storage engine to the optimizer, so unlike a block count it does not care whether the rows were in the buffer pool.

```console runnable
$ mysql learner -N -B --raw -e "select concat(q, ' | examined a call ', e div c) from (select count(*) c, regexp_replace(convert(sql_text using utf8mb4), '[0-9]+', 'N') q, sum(rows_examined) e, sum(time_to_sec(query_time)) s from mysql.slow_log where convert(sql_text using utf8mb4) like 'select%from ts_m%' and convert(sql_text using utf8mb4) not like '%slow_log%' group by q) t order by s desc limit 1"
select count(*) from ts_m where upper(status) = 'PENDING' | examined a call 50000
```

Ordered by summed time, the worst shape is the one examining fifty thousand rows a call, which is every row in the table. It is the same non-sargable predicate as the PostgreSQL side, in the same workload, and the slow log has found it the same way.

```console runnable
$ mysql learner -N -B --raw -e "create index ts_m_us on ts_m ((upper(status))); analyze table ts_m;" > /dev/null && mysql learner -N -B --raw -e "explain select count(*) from ts_m where upper(status) = 'PENDING'" | awk -F'\t' '{print "type " $5 " | key " $7 " | rows " $10 " | extra " $12}'
type ref | key ts_m_us | rows 500 | extra NULL
```

MySQL has had functional key parts since 8.0.13, so the fix is spelled almost the same. The plan says ref, which is a lookup of equal values on a non-unique index, and it names the new index and estimates five hundred rows instead of fifty thousand.

```console runnable
$ mysql learner -N -B --raw -e "truncate table mysql.slow_log" && mysql learner -N -B --raw < my_w.sql > /dev/null && mysql learner -N -B --raw -e "select concat(c, ' x ', q, ' | examined ', e) from (select count(*) c, regexp_replace(convert(sql_text using utf8mb4), '[0-9]+', 'N') q, sum(rows_examined) e from mysql.slow_log where convert(sql_text using utf8mb4) like 'select%from ts_m%' and convert(sql_text using utf8mb4) not like '%slow_log%' group by q) t order by c desc"
100 x select sum(amount) from ts_m where cust = N | examined 25000
20 x select count(*) from ts_m where upper(status) = 'PENDING' | examined 10000
```

And the same aggregation over a fresh log says five hundred rows a call rather than fifty thousand, a hundred-fold drop in the work the engine was asked to do.

Which is a sharper result than the PostgreSQL side showed for the same change, and the difference is the unit. MySQL counts rows, and the rows went from fifty thousand to five hundred. PostgreSQL counts pages, and the pages did not change, because the five hundred rows it wanted live in the same pages as the forty-nine thousand five hundred it did not. The work fell by the same proportion on both engines. One instrument could see it and the other could not.

```console runnable
$ mysql learner -N -B --raw -e "set global slow_query_log = 'OFF'; set global log_output = 'FILE'; set global long_query_time = 10;" && mysql learner -N -B --raw -e "select concat('slow_query_log ', @@slow_query_log, ' | long_query_time ', @@long_query_time, ' | log_output ', @@log_output)"
slow_query_log 0 | long_query_time 10.000000 | log_output FILE
```

The settings are global, so the log goes back off at the end. A slow query log with a zero threshold logs every statement the server runs, which is a fine way to fill a disk.

## SQLite

```console runnable
$ rm -f ts.db && sqlite3 ts.db "create table t (cust int not null, status text not null, amount real not null)" && sqlite3 ts.db "insert into t select 1 + (value % 200), case when value % 100 = 0 then 'pending' else 'done' end, (value % 1000) / 10.0 from generate_series(1, 50000)" && sqlite3 ts.db "select 'rows ' || count(*) || ' | pending ' || sum(status = 'pending') from t"
rows 50000 | pending 500
```

SQLite has no statement store, because it has no server to keep one in: statements run inside your process, and anything you want counted you count yourself. What it does have, in the shell, is something neither of the others offers.

```console runnable
$ printf '.expert\nselect sum(amount) from t where cust = 42;\n' | sqlite3 ts.db 2>&1
CREATE INDEX t_idx_0001436f ON t(cust);

SEARCH t USING INDEX t_idx_0001436f (cust=?)
```

The index adviser reads a statement, works out what index would serve it, and prints both the index and the plan it would get. No measurement is involved -- it never ran the statement -- and no index was created.

```console runnable
$ printf '.stats vmstep\nselect sum(amount) from t where cust = 42;\n' | sqlite3 ts.db 2>&1 | tail -1 | sed 's/^/without the index | /' && sqlite3 ts.db "create index t_cust on t (cust)" && printf '.stats vmstep\nselect sum(amount) from t where cust = 42;\n' | sqlite3 ts.db 2>&1 | tail -1 | sed 's/^/with it           | /'
without the index | VM-steps: 150761
with it           | VM-steps: 1512
```

Taking its advice, measured in the only unit the shell offers. A hundred and fifty thousand bytecode steps to scan fifty thousand rows, and fifteen hundred to search the index for the two hundred and fifty that match.

```console runnable
$ sqlite3 ts.db "explain query plan select sum(amount) from t where cust = 42"
QUERY PLAN
`--SEARCH t USING INDEX t_cust (cust=?)
```

And the plan confirms it is using the index, this time the real one rather than the adviser's imaginary one.

```console runnable
$ printf '.expert\nselect count(*) from t where upper(status) = \047PENDING\047;\n' | sqlite3 ts.db 2>&1
(no new indexes)

SCAN t
```

The last block is the honest limit of an adviser. Given the non-sargable predicate -- the same shape both servers found expensive -- it has nothing to say and the plan stays a scan, because the adviser reasons about indexes on columns and the fix needs an index on an expression, which SQLite supports and the adviser will not suggest.

That is the difference between an adviser and a measurement in one block. An adviser tells you what it can see about one statement. A measurement tells you which statement to look at, which is the step that this whole lesson exists to make.

## What to remember

- The order is measure, look, change one thing, measure the same thing again. Picking the statement by reading code skips the only step that knows how often it runs.
- `pg_stat_statements` is an extension that needs to be in `shared_preload_libraries` and therefore needs a restart: creating it succeeds without that, and reading it fails.
- `alter system` plus a reload is not enough for a setting like that, and the catalog has a column that tells you a restart is pending.
- The store keeps one row per statement shape, with constants replaced by parameter markers, and lists of different lengths fold into one row.
- Order by total time to find out where the server time goes, and by the average to find out what is bad when it runs. In this workload those were different statements, and tuning the worst average would have been the right change to the wrong statement.
- The store records blocks as well as time, and they disagreed here: the statement that read the most blocks was only third by time, because its blocks were all cache hits.
- Planning is not counted unless you turn that on.
- The store has no plans and no parameter values, so to see a plan you use `auto_explain`, which loads into one session without a restart and logs the real statement with the real values and actual row counts.
- The twenty-fold saving from the expression index did not change the block count at all, because the matching rows are spread over every page. A block count could not have found this change, and a clock could.
- The two hundred single-row lookups were cheaper to replace than the N plus one lesson's example, because each one fetched a thousand rows from the heap rather than answering from an index.
- The list is a queue, not a verdict: after both changes the top of it was the report nobody had touched, which was the right place to stop.
- Reset the counters before each run so a reading covers one window, and compare the workload total rather than one statement.
- The store costs a fixed number of rows in shared memory, and a nonzero eviction count means statements that are not normalising.
- MySQL's digest table is the same idea and is off on this server, so the slow query log with a zero threshold plus a regular expression and a group by does the same job.
- MySQL counts rows examined and saw the same change as a hundred-fold drop, where PostgreSQL's page counts did not move. Same change, different unit, and only one of them could see it.
- SQLite has no statement store and an index adviser instead, which suggests an index for a plain predicate, says nothing about an expression, and never measures anything.
```quiz
id: ts-q1
question: CREATE EXTENSION pg_stat_statements succeeded, and the next statement, a select from the view it created, failed. What was wrong?
options:
  - text: The library that collects the statistics has to be loaded at server start, and creating the extension only creates the view that reads it
    correct: true
  - text: The extension was created in the wrong database
    why: It was created in the database the next statement read from. The error names the preload setting, not the database.
  - text: The view was empty, and selecting from an empty view is an error
    why: Selecting from an empty view returns no rows. This was an error raised before any rows were considered.
  - text: The role lacked permission on the view
    why: The error says the module must be loaded via shared_preload_libraries. A permission failure says so.
explain: The extension is the SQL side of the module. The counting happens in a library that has to be in the server's address space from the moment it starts, which is what shared_preload_libraries is for.
```
```quiz
id: ts-q2
question: After ALTER SYSTEM and a configuration reload, the running value of the setting was still empty and pending_restart read true. What does that tell you?
options:
  - text: The new value is on disk and will take effect at the next server start, and a reload cannot apply it
    correct: true
  - text: The ALTER SYSTEM was rejected and nothing was written
    why: Nothing was rejected. The setting was written to the automatic configuration file, which is why the server knows a restart is pending.
  - text: The reload failed and has to be repeated
    why: The reload succeeded. It applied every setting that can be applied without a restart, and this is not one of them.
  - text: Another session holds the old value and the server is waiting for it to end
    why: Sessions do not hold this setting. It belongs to the whole server and is fixed for the life of the process.
explain: A preloaded library has to be mapped before the postmaster forks any backend. A reload cannot do that, so the value waits on disk and the server marks itself as needing a restart.
```
```quiz
id: ts-q3
question: Three statements selecting three different constants produced one row in the store, reading three calls and a query text of select dollar one. What has the server done?
options:
  - text: Normalised the statements by replacing their constants with parameter placeholders, so statements of the same shape share one row
    correct: true
  - text: Kept only the last of the three statements and counted the other two against it
    why: The text in the row is not any of the three statements. It is a form with the constant removed, which is what all three share.
  - text: Prepared the statement, which is why the text has a dollar sign in it
    why: Nothing was prepared. The dollar sign comes from the store folding the literal away so the three can be counted together.
  - text: Grouped them because they ran in the same session
    why: Grouping is by statement shape, not by session. Two sessions running the same shape also share a row.
explain: A store with one row per statement text would be a log, not a summary. Folding the literals away is what turns a million statements into a handful of rows you can rank.
```
```quiz
id: ts-q4
question: Ordered by total time the worst statement was the count that ran twenty times, and ordered by mean time it was the report that ran once. Which ordering do you start from?
options:
  - text: Total time, because it is the statement your server is actually spending its time on
    correct: true
  - text: Mean time, because the slowest single statement is the one users notice
    why: It may be, but it ran once. Fixing it returns the time it took once, while the other shape is charging you on every call.
  - text: Either, because the two orderings always agree once the workload is large enough
    why: They disagreed here and they disagree in most real workloads. One is cost, the other is cost per call.
  - text: Neither, because the number of calls is the only thing that matters
    why: A shape with a million cheap calls can cost less than one with twenty expensive ones. Calls without a time beside them say nothing.
explain: Total time is the bill. Mean time tells you whether a shape is expensive per call or merely frequent, which is what you need next, but the ranking you tune from is the total.
```
```quiz
id: ts-q5
question: One shape read two hundred thousand blocks across its calls, far more than any other, and it came third by total time. How?
options:
  - text: Every one of those blocks was already in the cache, and a cached block is cheap compared with the work the top statements did
    correct: true
  - text: The block counter in the store is an estimate
    why: It is a count of buffer accesses, and it is exact. What it does not measure is what each access cost.
  - text: Those blocks were read by the planner rather than by the executor
    why: Planner reads are separate and were not counted here. These were pages of the table, read two hundred times over.
  - text: The ordering by total time was wrong because the server had not finished recording
    why: The run was complete before the ranking was read. The two measurements simply do not say the same thing.
explain: Blocks and time answer different questions. Two hundred calls reading a cached table cost less than twenty calls doing a lot of CPU work, which is exactly what the ranking showed.
```
```quiz
id: ts-q6
question: The top statement had twenty calls and a planning count of zero. Why zero?
options:
  - text: Plan tracking is off by default, so the planning columns stay at zero until it is turned on
    correct: true
  - text: The statement was planned once and the column counts only the plannings after the first
    why: It counts all of them when it counts at all. The setting beside it says it is counting none.
  - text: The statement is prepared, so it is no longer planned
    why: Nothing was prepared, and a prepared statement is still planned at least once.
  - text: Planning is free for a sequential scan and the server does not record free work
    why: Planning is never free and the server has no such rule. The column is zero because the tracking is off.
explain: Collecting planning times costs something on every statement, so it ships off. Turn it on when you suspect planning is the problem, and remember that until you do, those columns say nothing.
```
```quiz
id: ts-q7
question: The store gave you a normalised statement with its constants replaced. How did you get a plan with the real values in it?
options:
  - text: By loading auto_explain for the session and setting its duration threshold to zero, which writes the plan and the real statement text to the log
    correct: true
  - text: By explaining the normalised text, since the placeholders stand for the values
    why: Explaining a text with placeholders gives you a plan made without values, which is a different plan from the one that ran.
  - text: By reading the plan out of a column of the store
    why: The store keeps counters and a statement text. It keeps no plans.
  - text: By preparing the statement and explaining an execution of it
    why: That gives you a plan for a value you chose. auto_explain gives you the plan of the statement that actually ran.
explain: The store tells you which shape to look at. Getting from a shape to a plan and a real value takes a second instrument, and auto_explain needs no restart because it loads into one session.
```
```quiz
id: ts-q8
question: After the functional index, the twenty counts were more than twenty times cheaper and the blocks a call barely moved. Where did the saving come from?
options:
  - text: The CPU work of evaluating the expression on every row, which the index removed by having the values already computed
    correct: true
  - text: Fewer pages read, which the counter failed to report
    why: The counter is exact. The plan explains it, since the index scan fetched rows spread over every page of the table.
  - text: The index being smaller than the table, so reading it took less time
    why: The index was read, but the rows still had to be fetched from the table, which is why the block count did not fall.
  - text: Caching, since the second run found the pages already loaded
    why: Both runs were over a prewarmed table and both read the same blocks. The difference was in the work done per row.
explain: Before the index the server evaluated a function on two hundred thousand rows and discarded almost all of them. After it, it descended to two thousand entries. The pages are the same pages, and the work is not the same work.
```
```quiz
id: ts-q9
question: In MySQL the same fix cut rows_examined for that shape a hundredfold, while in PostgreSQL the pages a call hardly changed. Why the difference?
options:
  - text: The two instruments count different things, rows handed to the storage engine against pages touched in the buffer cache
    correct: true
  - text: MySQL's index is better than PostgreSQL's for this predicate
    why: Both are indexes over the same expression and both turned a scan of every row into a lookup. What differs is what the counters measure.
  - text: PostgreSQL did not actually use its index
    why: The plan says it did, by name. The pages stayed because the matching rows are spread across all of them.
  - text: MySQL cached the result of the count
    why: It ran the statement every time. The counter fell because it stopped handing a hundred times as many rows up from the engine.
explain: Choose the instrument before you draw the conclusion. Rows examined falls as soon as the engine stops looking at rows it will discard. Pages touched falls only when there are fewer pages to touch.
```
```mistakes
- claim: Creating the extension turns the statement store on.
  reality: It creates the view. The library has to be named in shared_preload_libraries and the server has to be restarted, or reading the view is an error.
- claim: ALTER SYSTEM plus a reload applies any setting.
  reality: Not one that has to be in place before the server forks a backend. The running value stayed empty and pending_restart read true until the restart.
- claim: The statement with the highest mean time is the one to fix.
  reality: It ran once here. The statement charging the server most was a different one, which ran twenty times.
- claim: The statement reading the most blocks is the most expensive.
  reality: It read two hundred thousand and came third by time. Cached blocks are cheap, and the counter cannot tell you what an access cost.
- claim: A planning count of zero means the statement was not planned.
  reality: It means plan tracking is off, which is the default. Turn it on before reading anything into those columns.
- claim: The store will show you the plan.
  reality: It keeps counters and a normalised statement text. Getting a plan with the real values takes auto_explain or an explain you write yourself.
- claim: A twentyfold saving must show up in the block counts.
  reality: It did not. The index removed CPU work per row while the rows it fetched were still spread over every page of the table.
- claim: Normalisation loses information you need.
  reality: It is what makes ranking possible. When you need the literal back, the log has it, which is what auto_explain was for.
- claim: The store is free.
  reality: It holds a bounded number of shapes, discards the least used when it fills, and the discard count is published so you can see when that is happening.
- claim: What you measured on one engine transfers to another.
  reality: MySQL's rows examined fell a hundredfold for the same fix that left PostgreSQL's pages where they were. The fix was the same, the instrument was not.
```
## Practice

```task
id: ts-read-the-store
title: "Read the store"
goal: |
  A table `yc_a` is built with a hundred thousand rows, of which one in a hundred is pending, and a workload file `work.sql` holds three shapes -- ten counts over a non-sargable predicate, a hundred per-customer sums, and one report.

  Make sure the statement store is recording, then run the workload once and ask it four questions. Write four files.

  1. `shape.txt` -- the line `N calls | <query>` for the shape three statements with three different literals produce.
  2. `top.txt` -- the query text of the statement with the most total time.
  3. `mean.txt` -- the query text of the statement with the worst average time.
  4. `whole.txt` -- the line `the top statement reads the whole table every call: yes` or the same line ending in `no`, decided by comparing the blocks a call against the size of the table in pages.
folder: /home/learner/lab/ts-lab/one
setup: |
  P=$(psql -tAq -c "show shared_preload_libraries")
  if [ "$P" = "pg_stat_statements" ]; then :; else psql -q -c "alter system set shared_preload_libraries = 'pg_stat_statements'" > /dev/null; sudo pg_ctlcluster 18 main restart > /dev/null; fi
  psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_stat_statements" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yc_a" -c "create table yc_a (id bigint generated always as identity primary key, cust int not null, status text not null, note text not null, amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into yc_a (cust, status, note, amount) select 1 + (g % 100), case when g % 100 = 0 then 'pending' else 'done' end, 'n' || g, (g % 1000) / 10.0 from generate_series(1, 100000) g" -c "create index yc_a_cust on yc_a (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yc_a" -c "select pg_prewarm('yc_a'), pg_prewarm('yc_a_cust'), pg_prewarm('yc_a_pkey')" > /dev/null
  { psql -tAq -c "select 'select count(*) from yc_a where upper(status) = ''PENDING'';' from generate_series(1, 10) g"; psql -tAq -c "select 'select sum(amount) from yc_a where cust = ' || g || ';' from generate_series(1, 100) g"; echo "select count(distinct note) from yc_a;"; } > work.sql
hints:
  - "Reset the counters immediately before each run, so one reading covers one run and nothing else."
  - "A query that reads the store mentions the store, so filter it out with a condition that excludes the name of the view, or it will appear in its own answer."
  - "The size of a table in pages is its byte size divided by eight thousand one hundred and ninety-two."
checks:
  - name: three literals are one shape
    run: cd /home/learner/lab/ts-lab/one && test -s shape.txt && cat shape.txt
    expect: |
      3 calls | select $1
  - name: the most total time is the shape that runs ten times
    run: cd /home/learner/lab/ts-lab/one && test -s top.txt && cat top.txt
    expect: |
      select count(*) from yc_a where upper(status) = $1
  - name: the worst average is the report that runs once
    run: cd /home/learner/lab/ts-lab/one && test -s mean.txt && cat mean.txt
    expect: |
      select count(distinct note) from yc_a
  - name: and the top statement reads every page every time
    run: cd /home/learner/lab/ts-lab/one && test -s whole.txt && cat whole.txt
    expect: |
      the top statement reads the whole table every call: yes
solution: |
  cd /home/learner/lab/ts-lab/one
  rm -f shape.txt top.txt mean.txt whole.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -c "select 10" -c "select 20" -c "select 30" > /dev/null
  psql -tAq -c "select calls || ' calls | ' || query from pg_stat_statements where query = 'select \$1'" > shape.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null
  psql -q -f work.sql > /dev/null
  psql -tAq -c "select query from pg_stat_statements where query like '%yc_a%' and query not like '%pg_stat_statements%' order by total_exec_time desc limit 1" > top.txt
  psql -tAq -c "select query from pg_stat_statements where query like '%yc_a%' and query not like '%pg_stat_statements%' order by mean_exec_time desc limit 1" > mean.txt
  psql -tAq -c "select case when (shared_blks_hit / calls) >= (pg_relation_size('yc_a') / 8192) then 'the top statement reads the whole table every call: yes' else 'the top statement reads the whole table every call: no' end from pg_stat_statements where query like '%yc_a%' and query not like '%pg_stat_statements%' order by total_exec_time desc limit 1" > whole.txt
```

```task
id: ts-the-plan-and-the-change
title: "The plan and the change"
goal: |
  A table `yc_b` is built with a hundred thousand rows and no index beyond its primary key, and `work.sql` holds ten copies of a count over a non-sargable predicate.

  Get the plan of that statement with its real value, make one change, and measure the same statement again. Write four files.

  1. `removed.txt` -- the line reporting how many rows the filter threw away, taken from the plan auto_explain logged, with leading spaces removed.
  2. `cheaper.txt` -- the line `the ten counts with the index were more than twenty times cheaper`, or the same sentence ending in ten times, twice as cheap, or no cheaper, decided by the totals the store recorded for that one shape before and after.
  3. `node.txt` -- two lines from the plan after the change, the scan node and its index condition, each with leading spaces removed.
  4. `blocks.txt` -- the line `the blocks a call barely changed: yes` or the same line ending in `no`, where barely means the two numbers are within ten of each other.
folder: /home/learner/lab/ts-lab/two
setup: |
  P=$(psql -tAq -c "show shared_preload_libraries")
  if [ "$P" = "pg_stat_statements" ]; then :; else psql -q -c "alter system set shared_preload_libraries = 'pg_stat_statements'" > /dev/null; sudo pg_ctlcluster 18 main restart > /dev/null; fi
  psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_stat_statements" > /dev/null
  psql -q -c "set client_min_messages = warning" -c "drop table if exists yc_b" -c "create table yc_b (id bigint generated always as identity primary key, status text not null, amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into yc_b (status, amount) select case when g % 100 = 0 then 'pending' else 'done' end, (g % 1000) / 10.0 from generate_series(1, 100000) g" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yc_b" -c "select pg_prewarm('yc_b')" > /dev/null
  psql -tAq -c "select 'select count(*) from yc_b where upper(status) = ''PENDING'';' from generate_series(1, 10) g" > work.sql
hints:
  - "auto_explain is a module rather than an extension, so a session loads it with the load command and sets its duration threshold and its analyze option as ordinary settings."
  - "The log is readable only as root, so take its size with sudo stat before the statement runs and read the new part with sudo tail -c plus one more byte."
  - "An index on an expression is created by putting the expression in parentheses where a column name would go, and the statistics have to be rebuilt afterwards for the planner to estimate it."
checks:
  - name: the filter threw away almost every row
    run: cd /home/learner/lab/ts-lab/two && test -s removed.txt && cat removed.txt
    expect: |
      Rows Removed by Filter: 99000
  - name: the index made the shape far cheaper
    run: cd /home/learner/lab/ts-lab/two && test -s cheaper.txt && cat cheaper.txt
    expect: |
      the ten counts with the index were more than twenty times cheaper
  - name: and the plan now reaches it through the index
    run: cd /home/learner/lab/ts-lab/two && test -s node.txt && cat node.txt
    expect: |
      ->  Index Scan using yc_b_us on yc_b
      Index Cond: (upper(status) = 'PENDING'::text)
  - name: while the blocks a call stayed where they were
    run: cd /home/learner/lab/ts-lab/two && test -s blocks.txt && cat blocks.txt
    expect: |
      the blocks a call barely changed: yes
solution: |
  cd /home/learner/lab/ts-lab/two
  rm -f removed.txt cheaper.txt node.txt blocks.txt
  L=/var/log/postgresql/postgresql-18-main.log
  OFF=$(sudo stat -c %s $L)
  psql -q -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_analyze = on" -c "set auto_explain.log_timing = off" -c "select count(*) from yc_b where upper(status) = 'PENDING'" > /dev/null
  sudo tail -c +$((OFF + 1)) $L | grep -a "Rows Removed by Filter" | sed 's/^[[:space:]]*//' | head -1 > removed.txt
  psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work.sql > /dev/null
  T1=$(psql -tAq -c "select round(total_exec_time::numeric) from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'")
  B1=$(psql -tAq -c "select shared_blks_hit / calls from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'")
  psql -q -c "set client_min_messages = warning" -c "create index yc_b_us on yc_b (upper(status))" -c "set default_statistics_target = 10000" -c "vacuum (analyze) yc_b" -c "select pg_prewarm('yc_b_us')" > /dev/null
  psql -q -c "select pg_stat_statements_reset()" > /dev/null && psql -q -f work.sql > /dev/null
  T2=$(psql -tAq -c "select round(total_exec_time::numeric) from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'")
  B2=$(psql -tAq -c "select shared_blks_hit / calls from pg_stat_statements where query like '%upper(status)%' and query not like '%pg_stat_statements%'")
  if [ $((T2 * 20)) -lt $T1 ]; then echo "the ten counts with the index were more than twenty times cheaper" > cheaper.txt; elif [ $((T2 * 10)) -lt $T1 ]; then echo "the ten counts with the index were more than ten times cheaper" > cheaper.txt; elif [ $((T2 * 2)) -lt $T1 ]; then echo "the ten counts with the index were more than twice as cheap" > cheaper.txt; else echo "the ten counts with the index were no cheaper" > cheaper.txt; fi
  psql -tAq -c "explain (costs off) select count(*) from yc_b where upper(status) = 'PENDING'" | grep "Index" | sed 's/^[[:space:]]*//' > node.txt
  D=$((B2 - B1))
  if [ $D -lt 0 ]; then D=$((0 - D)); fi
  if [ $D -le 10 ]; then echo "the blocks a call barely changed: yes" > blocks.txt; else echo "the blocks a call barely changed: no" > blocks.txt; fi
```

```task
id: ts-the-other-engines
title: "The other engines"
goal: |
  A MySQL table `yc_m` is built with fifty thousand rows and a SQLite database `yc.db` holds the same data, and `my_w.sql` holds a MySQL workload of ten counts over a non-sargable predicate and fifty per-customer sums.

  Aggregate MySQL's slow query log the way the statement store would have, fix the shape it finds, and then ask SQLite's index adviser what it thinks and check its advice against the step counter. Write four files.

  1. `mys.txt` -- two lines of the form `N x <normalised statement> | examined N`, ordered by the number of calls, highest first.
  2. `myfix.txt` -- the line `type <access type> | key <index> | rows <estimate>` from the plan after the fix.
  3. `sexp.txt` -- the two non-empty lines the SQLite index adviser prints for a per-customer sum, with any generated index name replaced by the three letters IDX.
  4. `ssteps.txt` -- two lines reporting the step count for that statement without the index it suggested and with it.
folder: /home/learner/lab/ts-lab/three
setup: |
  mysql learner -N -B --raw -e "drop table if exists yc_m; create table yc_m (id int primary key auto_increment, cust int not null, status varchar(10) not null, amount decimal(10,2) not null) engine = innodb;" > /dev/null
  mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 60000; insert into yc_m (cust, status, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 50000) select 1 + (n % 100), if(n % 100 = 0, 'pending', 'done'), (n % 1000) / 10.0 from s; create index yc_m_cust on yc_m (cust); analyze table yc_m;" > /dev/null
  { seq 1 10 | awk '{print "select count(*) from yc_m where upper(status) = \047PENDING\047;"}'; seq 1 50 | awk '{print "select sum(amount) from yc_m where cust = " $1 ";"}'; } > my_w.sql
  rm -f yc.db
  sqlite3 yc.db "create table t (cust int not null, status text not null, amount real not null)"
  sqlite3 yc.db "insert into t select 1 + (value % 100), case when value % 100 = 0 then 'pending' else 'done' end, (value % 1000) / 10.0 from generate_series(1, 50000)"
hints:
  - "The slow query log records every statement once its threshold is zero, and it can be written to a table, which makes the aggregation an ordinary group by over a normalised statement text."
  - "The aggregating query mentions the log table, so exclude that name or it will count itself."
  - "MySQL indexes an expression by wrapping it in a second pair of parentheses, and the sqlite3 shell has a dot command that reads a statement and suggests an index without running it."
checks:
  - name: the log aggregates into two shapes
    run: cd /home/learner/lab/ts-lab/three && test -s mys.txt && cat mys.txt
    expect: |
      50 x select sum(amount) from yc_m where cust = N | examined 25000
      10 x select count(*) from yc_m where upper(status) = 'PENDING' | examined 500000
  - name: and the functional index answers the worst of them
    run: cd /home/learner/lab/ts-lab/three && test -s myfix.txt && cat myfix.txt
    expect: |
      type ref | key yc_m_us | rows 500
  - name: SQLite suggests the index and the plan it would get
    run: cd /home/learner/lab/ts-lab/three && test -s sexp.txt && cat sexp.txt
    expect: |
      CREATE INDEX IDX ON t(cust);
      SEARCH t USING INDEX IDX (cust=?)
  - name: and the steps say the advice was good
    run: cd /home/learner/lab/ts-lab/three && test -s ssteps.txt && cat ssteps.txt
    expect: |
      without the index | VM-steps: 151511
      with it           | VM-steps: 3012
solution: |
  cd /home/learner/lab/ts-lab/three
  rm -f mys.txt myfix.txt sexp.txt ssteps.txt
  mysql learner -N -B --raw -e "set global log_output = 'TABLE'; set global long_query_time = 0; set global slow_query_log = 'ON'; truncate table mysql.slow_log;"
  mysql learner -N -B --raw < my_w.sql > /dev/null
  mysql learner -N -B --raw -e "select concat(c, ' x ', q, ' | examined ', e) from (select count(*) c, regexp_replace(convert(sql_text using utf8mb4), '[0-9]+', 'N') q, sum(rows_examined) e from mysql.slow_log where convert(sql_text using utf8mb4) like 'select%from yc_m%' and convert(sql_text using utf8mb4) not like '%slow_log%' group by q) t order by c desc" > mys.txt
  mysql learner -N -B --raw -e "create index yc_m_us on yc_m ((upper(status))); analyze table yc_m;" > /dev/null
  mysql learner -N -B --raw -e "explain select count(*) from yc_m where upper(status) = 'PENDING'" | awk -F'\t' '{print "type " $5 " | key " $7 " | rows " $10}' > myfix.txt
  mysql learner -N -B --raw -e "set global slow_query_log = 'OFF'; set global log_output = 'FILE'; set global long_query_time = 10;"
  printf '.expert\nselect sum(amount) from t where cust = 7;\n' | sqlite3 yc.db 2>&1 | sed -E 's/t_idx_[0-9a-f]+/IDX/g' | sed '/^$/d' > sexp.txt
  printf '.stats vmstep\nselect sum(amount) from t where cust = 7;\n' | sqlite3 yc.db 2>&1 | tail -1 | sed 's/^/without the index | /' > ssteps.txt
  sqlite3 yc.db "create index t_cust on t (cust)"
  printf '.stats vmstep\nselect sum(amount) from t where cust = 7;\n' | sqlite3 yc.db 2>&1 | tail -1 | sed 's/^/with it           | /' >> ssteps.txt
```
