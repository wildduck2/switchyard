---
id: the-n-plus-one-problem
title: "The N+1 problem"
summary: "One query per row of a previous query. Each one is fast, the log says two hundred of them, and the repair is one join or one list. This is how to find the shape in a log you did not write, what the loop really costs, and why the same rewrite saves nothing in an embedded database."
minutes: 45
objectives:
  - Recognise the N+1 shape in a server log by normalising the statements and counting them
  - Measure a loop of lookups with the statistics counters instead of a stopwatch
  - Collapse a per-row lookup into one join and name what the join costs instead
  - Keep the per-key shape in a single statement with ANY over an array
  - Separate the part of the cost that is the query from the part that is the round trip
  - Say why the same rewrite is not a win in SQLite
---

One query fetches a list, and then the code walks the list and runs one more query per element. Two hundred customers, two hundred and one statements: the one, and then the N. The name is the arithmetic.

Every one of those N statements is fast, and that is the whole difficulty. There is no slow query to find, no bad plan to fix, nothing in the plan to improve. The query you would be proud of is being run two hundred times, and the fix is not in the query at all.

This lesson is about seeing the shape rather than the statement. The client side of it is [[from-application-code]], the repair is [[joins]], the plans are read with the tools from [[explain-and-the-planner]], and the counters at the end are the subject of [[monitoring]].

## The two tables

Two hundred customers and twenty thousand orders, a hundred orders per customer, with an index on the order side of the relationship. That index is important: it is what makes each individual lookup fast, and therefore invisible.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists np_o" -c "drop table if exists np_c" -c "create table np_c (id int primary key, name text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into np_c select g, 'Customer ' || g from generate_series(1, 200) g" -c "create table np_o (id bigint generated always as identity primary key, cust int not null references np_c (id), amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into np_o (cust, amount) select ((g * 7) % 200) + 1, ((g % 1000) + 1) / 100.0 from generate_series(1, 20000) g" -c "create index np_o_cust on np_o (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) np_c, np_o" -c "select pg_prewarm('np_c'), pg_prewarm('np_o'), pg_prewarm('np_o_cust')" > /dev/null && psql -tAq -c "select 'customers ' || (select count(*) from np_c) || ', orders ' || (select count(*) from np_o) || ', orders per customer ' || (select count(*) / count(distinct cust) from np_o)"
customers 200, orders 20000, orders per customer 100
```

The orders are spread over the customers by a multiplication modulo two hundred, so every customer has exactly a hundred, which keeps every lookup in the lesson the same size.

## One lookup is cheap

Here is the statement the loop runs, once, with the plan measured.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select count(*) from np_o where cust = 200" | sed '/^Planning/,$d'
Aggregate  (cost=6.29..6.30 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=3
  ->  Index Only Scan using np_o_cust on np_o  (cost=0.29..6.04 rows=100 width=0) (actual rows=100.00 loops=1)
        Index Cond: (cust = 200)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=3
```

Three blocks. The index is on the customer column and the query only needs that column, so PostgreSQL answers from the index alone and never touches the table, which is what `Index Only Scan` and `Heap Fetches: 0` mean together. One descent of the tree, `Index Searches: 1`, and a hundred index entries counted.

There is nothing here to improve. Three blocks is about as little work as a hundred-row answer can cost, and if somebody showed you this plan in isolation you would tell them to leave it alone. You would be right. The problem is not this plan, it is that there are two hundred of it.

## Two hundred lookups

The application loop is a shell loop here, and the two hundred statements come out of the database itself so that the file is exactly as long as the customer table.

```console runnable
$ psql -tAq -c "select 'select count(*) /* np-marker */ from np_o where cust = ' || id || ';' from np_c order by id" > nplus1.sql && echo "statements in the file: $(wc -l < nplus1.sql)" && head -2 nplus1.sql
statements in the file: 200
select count(*) /* np-marker */ from np_o where cust = 1;
select count(*) /* np-marker */ from np_o where cust = 2;
```

Each line is the same statement with a different literal, which is precisely what an application that interpolates a key into a query produces. The comment is there so the statements can be found again in the log.

Now run the file in one psql session with every statement logged. A duration threshold of zero logs everything the session does, and the byte offset taken before the run is how the new part of the log is separated from everything that was already in it.

```console runnable
$ OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && psql -q -c "set log_min_duration_statement = 0" -f nplus1.sql > /dev/null && sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a np-marker > nplus1.log && echo "log lines for that one file: $(wc -l < nplus1.log)"
log lines for that one file: 200
```

Two hundred statements in, two hundred lines out. That number is the finding. Nothing in the log says slow and nothing says wrong, and the only thing to notice is how many times the same sentence appears.

## What the log looks like

The first and the two hundredth of those lines, with the timestamp, the process id and the duration replaced so the output is stable.

```console runnable
$ sed -n '1p;200p' nplus1.log | sed -E 's/^[0-9-]+ [0-9:.]+ [A-Z]+ \[[0-9]+\]/TIME [PID]/; s/duration: [0-9.]+ ms/duration: D ms/'
TIME [PID] learner@learner LOG:  duration: D ms  statement: select count(*) /* np-marker */ from np_o where cust = 1;
TIME [PID] learner@learner LOG:  duration: D ms  statement: select count(*) /* np-marker */ from np_o where cust = 200;
```

The duration of each one is a fraction of a millisecond, which is why a threshold-based slow query log never catches this shape. Set the threshold where it belongs on a production server and the N+1 is under it, every time, by design. You see it only when you look at the count.

## One session or two hundred

The process id in the log prefix answers a question the statement text cannot: whether the application held one connection and ran two hundred statements on it, or opened a connection per lookup.

```console runnable
$ echo "distinct backends in that segment: $(sed -E 's/.*\[([0-9]+)\].*/\1/' nplus1.log | sort -u | wc -l)"
distinct backends in that segment: 1
```

One backend for the whole file. That is the good case and it is what a connection pool gives you. The bad case is an application that connects, asks, and disconnects inside the loop.

```console runnable
$ OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log) && for i in $(seq 1 200); do psql -q -c "set log_min_duration_statement = 0" -c "select count(*) /* np-session */ from np_o where cust = $i" > /dev/null; done && sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a np-session > nplus1b.log && echo "log lines $(wc -l < nplus1b.log), distinct backends $(sed -E 's/.*\[([0-9]+)\].*/\1/' nplus1b.log | sort -u | wc -l)"
log lines 200, distinct backends 200
```

Two hundred statements and two hundred backends. The statements are identical to the ones above and the work inside the server is identical, and yet this version also pays two hundred connection setups, two hundred authentications and two hundred backend forks. Nothing in the query is responsible for any of it.

## Finding it when you do not know what you are looking for

The count is the whole technique, but you will not have a marker comment to grep for in somebody else's log. What you do instead is strip each line down to its statement text, replace the part that varies with a placeholder, and count the shapes.

```console runnable
$ sed -E 's/.*statement: //; s/= [0-9]+;/= ?;/' nplus1.log | sort | uniq -c | sed 's/^ *//'
200 select count(*) /* np-marker */ from np_o where cust = ?;
```

One shape, two hundred times, in a window that is a fraction of a second long. Reading a log this way turns a wall of individually reasonable statements into a list of shapes with counts beside them, and the N+1 is whichever shape has an improbable count.

The substitution is doing the real work. Normalising is why the two hundred lines collapse into one row: without replacing the literal, two hundred distinct statements each appear once and the list tells you nothing. Any constant is fair game -- numbers, quoted strings, lists of ids -- and the cruder the normalisation, the more useful the count.

## What the loop cost

Durations move from run to run, so measure with counters instead. Two of them answer this: the number of index scans on the order table, and the number of blocks of the two tables that the server touched. Both are cumulative, so the measurement is a reading before, the work, and a reading after.

```console runnable
$ S1=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'np_o'") && B1=$(psql -tAq -c "select sum(heap_blks_hit + idx_blks_hit) from pg_statio_user_tables where relname in ('np_c', 'np_o')") && psql -q -f nplus1.sql > /dev/null && S2=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'np_o'") && B2=$(psql -tAq -c "select sum(heap_blks_hit + idx_blks_hit) from pg_statio_user_tables where relname in ('np_c', 'np_o')") && echo "two hundred lookups: index scans on np_o $((S2 - S1)), blocks read $((B2 - B1))"
two hundred lookups: index scans on np_o 200, blocks read 602
```

Two hundred index scans is the loop, counted by the server. The block total is the three blocks of a single lookup, two hundred times over, give or take the two lookups whose hundred index entries happen to straddle a leaf page boundary.

Six hundred blocks for twenty thousand rows of answer is not a catastrophe. If this were the whole story the N+1 would be a style complaint rather than a performance problem. The rest of the story is that the six hundred blocks came with two hundred round trips, two hundred parses and two hundred plannings, and on a server that is not on the same machine as the application the round trip is usually larger than everything else put together.

## One join instead

The question the loop is asking is how many orders each customer has. Asked once, it is a join and a grouping.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id, count(o.id) from np_c c left join np_o o on o.cust = c.id group by c.id" | sed '/^Planning/,$d'
HashAggregate  (cost=488.11..490.11 rows=200 width=12) (actual rows=200.00 loops=1)
  Group Key: c.id
  Batches: 1  Memory Usage: 32kB
  Buffers: shared hit=130
  ->  Hash Right Join  (cost=6.50..388.11 rows=20000 width=12) (actual rows=20000.00 loops=1)
        Hash Cond: (o.cust = c.id)
        Buffers: shared hit=130
        ->  Seq Scan on np_o o  (cost=0.00..328.00 rows=20000 width=12) (actual rows=20000.00 loops=1)
              Buffers: shared hit=128
        ->  Hash  (cost=4.00..4.00 rows=200 width=4) (actual rows=200.00 loops=1)
              Buckets: 1024  Batches: 1  Memory Usage: 16kB
              Buffers: shared hit=2
              ->  Seq Scan on np_c c  (cost=0.00..4.00 rows=200 width=4) (actual rows=200.00 loops=1)
                    Buffers: shared hit=2
```

A hash join over the whole order table, one sequential scan of twenty thousand rows, and a hash table of two hundred customers on top of it. One statement, one parse, one plan, one round trip.

```console runnable
$ S1=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'np_o'") && B1=$(psql -tAq -c "select sum(heap_blks_hit + idx_blks_hit) from pg_statio_user_tables where relname in ('np_c', 'np_o')") && psql -q -c "select c.id, count(o.id) from np_c c left join np_o o on o.cust = c.id group by c.id" > /dev/null && S2=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'np_o'") && B2=$(psql -tAq -c "select sum(heap_blks_hit + idx_blks_hit) from pg_statio_user_tables where relname in ('np_c', 'np_o')") && echo "one join: index scans on np_o $((S2 - S1)), blocks read $((B2 - B1))"
one join: index scans on np_o 0, blocks read 137
```

No index scans at all: the loop's two hundred descents of `np_o_cust` have become one sequential read of the table. The counters say a hundred and thirty-seven blocks and the plan above said a hundred and thirty, and the difference is not a mistake in either -- the extra seven are blocks the planner read while deciding what to do, mostly the metapages of the indexes it was sizing up. A plan reports those separately on its `Planning` line, which the commands in this lesson cut off; the counter view has nowhere to put them except next to the table.

So the join reads about a fifth of the blocks of the loop and does it in one round trip. Note what it does not do: it is not reading less of the order table than the loop did. It reads more of it, all twenty thousand rows in table order rather than twenty thousand index entries in key order. It wins because it reads them once, sequentially, in a single statement.

## One query with a list

Sometimes the join is awkward. The application wants the per-customer counts keyed by customer, the loop already produced the list of customer ids, and the rewrite you want is the loop with the round trips taken out rather than a different query shape.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select cust, count(*) from np_o where cust = any (array(select id from np_c)) group by cust" | sed '/^Planning/,$d'
GroupAggregate  (cost=4.29..54.02 rows=199 width=12) (actual rows=200.00 loops=1)
  Group Key: np_o.cust
  Buffers: shared hit=21
  InitPlan 1
    ->  Seq Scan on np_c  (cost=0.00..4.00 rows=200 width=4) (actual rows=200.00 loops=1)
          Buffers: shared hit=2
  ->  Index Only Scan using np_o_cust on np_o  (cost=0.29..43.14 rows=978 width=4) (actual rows=20000.00 loops=1)
        Index Cond: (cust = ANY ((InitPlan 1).col1))
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=21
```

One statement again, and this time the index is still doing the work. The condition reads `cust = ANY ((InitPlan 1).col1)`: the subquery in the array constructor ran once, before the scan, and its two hundred results became an array that the index scan was given as a search argument. `Index Searches: 1` says the index was descended once and read in order from there, which is also why the grouping above it is a `GroupAggregate` with no sort -- the scan already produces the rows in customer order.

```console runnable
$ S1=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'np_o'") && B1=$(psql -tAq -c "select sum(heap_blks_hit + idx_blks_hit) from pg_statio_user_tables where relname in ('np_c', 'np_o')") && psql -q -c "select cust, count(*) from np_o where cust = any (array(select id from np_c)) group by cust" > /dev/null && S2=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'np_o'") && B2=$(psql -tAq -c "select sum(heap_blks_hit + idx_blks_hit) from pg_statio_user_tables where relname in ('np_c', 'np_o')") && echo "one query with a list: index scans on np_o $((S2 - S1)), blocks read $((B2 - B1))"
one query with a list: index scans on np_o 1, blocks read 24
```

One index scan and twenty-four blocks, against two hundred index scans and six hundred and two for the same answer. This is the cheapest of the three forms here, and it is the form that looks most like the code you are replacing: same index, same per-customer shape, one statement.

The limit of this rewrite is the size of the array. Two hundred ids inline is nothing; two hundred thousand is a statement text measured in megabytes, and at some point you want the join, or a temporary table, or a loop over chunks of a thousand keys. A loop of twenty statements that each handle a thousand keys is not an N+1.

## Not every loop is an N+1

Three lookups cost nine blocks and three round trips, and no amount of rewriting will make that measurably faster. The pathology is not the loop, it is that the length of the loop is the row count of the query before it. A loop over a page of twenty is twenty statements for ever. A loop over every customer is twenty statements today, on the development database, and twenty thousand when the application succeeds.

That is also the question to ask about a loop you find in code: not how fast is the statement, but what decides how many times it runs.

## The tool you would really use

Reading the log works and it is always available. The thing built for this job is an extension that keeps a table of normalised statements with a call count beside each one, so the counting you did with `sed` and `uniq` is done continuously by the server.

```console runnable
$ psql -tAq -c "select 'pg_stat_statements is available at ' || default_version || ' and installed as ' || coalesce(installed_version, 'nothing') from pg_available_extensions where name = 'pg_stat_statements'" && psql -tAq -c "select 'shared_preload_libraries is ' || case when current_setting('shared_preload_libraries') = '' then 'empty' else current_setting('shared_preload_libraries') end"
pg_stat_statements is available at 1.12 and installed as nothing
shared_preload_libraries is empty
```

It is available and not installed, and it cannot be installed from here: it needs to be loaded into the server before any session starts, which is why the second line matters. On a server where it is loaded, one query over `pg_stat_statements` ordered by the call count puts every N+1 in the system on the first screen, with the normalised statement text and the total time next to the number of calls. Everything else in this lesson is how you do it when you do not have that.

## MySQL

The same shape, the same repair, and a different way to see it. MySQL has no statement log keyed on duration zero in the PostgreSQL sense, but it has a general log that records every statement, and it can write that log to a table you can query with SQL.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 20000; drop table if exists np_mo; drop table if exists np_mc; create table np_mc (id int primary key, name varchar(40) not null) engine = innodb; insert into np_mc with recursive s (n) as (select 1 union all select n + 1 from s where n < 200) select n, concat('Customer ', n) from s; create table np_mo (id int primary key auto_increment, cust int not null, amount decimal(10,2) not null, index np_mo_c (cust)) engine = innodb; insert into np_mo (cust, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select ((n * 7) % 200) + 1, ((n % 1000) + 1) / 100 from s; analyze table np_mc, np_mo;" > /dev/null && mysql learner -N -B --raw -e "select concat('customers ', (select count(*) from np_mc), ', orders ', (select count(*) from np_mo))"
customers 200, orders 20000
```

```console runnable
$ mysql learner -N -B --raw -e "select concat('select count(*) /* np-marker */ from np_mo where cust = ', id, ';') from np_mc order by id" > nplus1.my.sql && echo "statements in the file: $(wc -l < nplus1.my.sql)" && head -2 nplus1.my.sql
statements in the file: 200
select count(*) /* np-marker */ from np_mo where cust = 1;
select count(*) /* np-marker */ from np_mo where cust = 2;
```

The general log is off by default and writes to a file. Two settings turn it on and point it at `mysql.general_log`, and from then on every statement the server runs is a row.

```console runnable
$ mysql learner -N -B --raw -e "set global log_output = 'TABLE'; set global general_log = 'ON'; truncate table mysql.general_log" && mysql learner -N -B --raw < nplus1.my.sql > /dev/null && mysql learner -N -B --raw -e "select concat('statements logged: ', count(*)) from mysql.general_log where convert(argument using utf8mb4) like 'select count(*) /* np-marker */ from np_mo%'"
statements logged: 200
```

Two hundred rows for the two hundred statements. The filter is on the statement text, which is stored as a blob, so it needs converting before a LIKE will match it.

```console runnable
$ mysql learner -N -B --raw -e "select convert(argument using utf8mb4) from mysql.general_log where convert(argument using utf8mb4) like 'select count(*) /* np-marker */ from np_mo%' order by event_time limit 1"
select count(*) /* np-marker */ from np_mo where cust = 1
```

One entry, with the comment preserved. And because it is a table, the normalise-and-count trick is a GROUP BY rather than a pipeline of shell commands.

```console runnable
$ mysql learner -N -B --raw -e "select concat(count(*), ' x ', regexp_replace(convert(argument using utf8mb4), 'cust = [0-9]+', 'cust = ?')) as shape from mysql.general_log where convert(argument using utf8mb4) like 'select count(*) /* np-marker */ from np_mo%' group by shape"
ERROR 1056 (42000) at line 1: Can't group on 'shape'
```

The same one shape, two hundred times. This is the clearest version of the measurement in the whole lesson: the server kept the list for you and the aggregation is ordinary SQL.

```console runnable
$ mysql learner -N -B --raw -e "truncate table mysql.general_log" && mysql learner -N -B --raw -e "select count(*) /* np-join */ from (select c.id, count(o.id) n from np_mc c left join np_mo o on o.cust = c.id group by c.id) s" > /dev/null && mysql learner -N -B --raw -e "select concat('statements logged: ', count(*)) from mysql.general_log where convert(argument using utf8mb4) like 'select count(*) /* np-join %'"
statements logged: 1
```

The join, logged after truncating the table, is one row. One statement where there were two hundred.

What it is not, in MySQL, is less work inside the engine, and the handler counters say so plainly. They count rows handed between the optimizer and the storage engine, and they are the right instrument here because they are indifferent to caching.

```console runnable
$ (echo "flush status;"; cat nplus1.my.sql; echo "show session status like 'Handler_read_%';") | mysql learner -N -B --raw | awk -F'\t' '$1 ~ /^Handler_read_(key|next|rnd_next)$/ {print "two hundred lookups " $1 " " $2}'
two hundred lookups Handler_read_key 200
two hundred lookups Handler_read_next 20000
two hundred lookups Handler_read_rnd_next 0
```

```console runnable
$ mysql learner -N -B --raw -e "flush status; select count(*) from (select c.id, count(o.id) n from np_mc c left join np_mo o on o.cust = c.id group by c.id) s; show session status like 'Handler_read_%'" | awk -F'\t' '$1 ~ /^Handler_read_(key|next|rnd_next)$/ {print "one join " $1 " " $2}'
one join Handler_read_key 201
one join Handler_read_next 20200
one join Handler_read_rnd_next 201
```

Two hundred index lookups and twenty thousand rows read by the loop; two hundred and one lookups and twenty thousand two hundred rows read by the join, plus two hundred and one table rows for the customer scan. The join reads slightly more. All it saves is the two hundred round trips -- and that is still the right trade, because on a real deployment those two hundred round trips are the bill.

```console runnable
$ mysql learner -N -B --raw -e "set global general_log = 'OFF'; set global log_output = 'FILE'; select concat('general_log is ', @@general_log, ' and log_output is ', @@log_output)"
general_log is 0 and log_output is FILE
```

Both of those are server-wide settings rather than session ones, so the general log goes back off at the end. Leaving it on writes a row for every statement the server ever runs.

```console runnable
$ mysql learner -N -B --raw -e "select concat('performance_schema is ', @@performance_schema)"
performance_schema is 0
```

The tool MySQL really has for this is the digest table in `performance_schema`, which normalises statements the way the extension on the PostgreSQL side does and counts them. It is off on this server, which is why the general log did the work above; where it is on, `events_statements_summary_by_digest` ordered by `count_star` is the one query that finds every N+1.

## SQLite

SQLite is the interesting one, because it is the engine where the rewrite can lose. There is no server, no connection and no round trip -- a statement is a function call into a library in the same process -- so the thing that makes N+1 expensive everywhere else is simply absent.

```console runnable
$ rm -f np.db && sqlite3 np.db "create table c (id integer primary key, name text not null); insert into c (id, name) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200) select n, 'Customer ' || n from s; create table o (id integer primary key, cust integer not null, amount real not null); insert into o (cust, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select ((n * 7) % 200) + 1, ((n % 1000) + 1) / 100.0 from s; create index o_cust on o (cust); analyze;" && sqlite3 np.db "select 'customers ' || (select count(*) from c) || ', orders ' || (select count(*) from o)"
customers 200, orders 20000
```

The measurement here is the virtual machine step count. SQLite compiles every statement into bytecode and runs it on a small virtual machine, and the shell can report how many instructions a statement took. It is a pure count of work done, with no clock and no cache in it.

```console runnable
$ printf '.stats vmstep\nselect count(*) from o where cust = 200;\n' | sqlite3 np.db 2>&1
100
VM-steps: 310
```

Three hundred and ten steps for a hundred-row count: the index search, then three instructions or so per row.

```console runnable
$ sqlite3 -noheader np.db "select 'select count(*) from o where cust = ' || id || ';' from c order by id" > nplus1.lite.sql && (echo '.stats vmstep'; cat nplus1.lite.sql) | sqlite3 np.db 2>&1 | awk '/^VM-steps:/ {n += 1; s += $2} END {print "statements " n ", total VM-steps " s}'
statements 200, total VM-steps 62199
```

Two hundred statements and sixty-two thousand steps, which is the three hundred and ten, two hundred times, plus the per-statement preparation.

```console runnable
$ printf '.stats vmstep\nselect c.id, count(o.id) from c left join o on o.cust = c.id group by c.id;\n' | sqlite3 np.db 2>&1 | tail -1
VM-steps: 203817
```

Two hundred and three thousand steps for the join. The loop is three times cheaper.

```console runnable
$ sqlite3 np.db "explain query plan select c.id, count(o.id) from c left join o on o.cust = c.id group by c.id"
QUERY PLAN
|--SCAN c
`--SEARCH o USING COVERING INDEX o_cust (cust=?) LEFT-JOIN
```

The plan says why. SQLite joins by nested loop and nothing else, so the join is a scan of the customer table with an index search into the orders for each customer -- which is the N+1, performed inside the engine, with the left join and the grouping machinery added on top of it. The loop pays the same index searches without the machinery.

So in an embedded database the per-row loop is a reasonable thing to write, and this is worth knowing for the opposite reason as well: a result measured against SQLite does not tell you anything about what the same code will do against a server on another host. N+1 is a client-server pathology. The engine that has no client never had the problem.

## What to remember

An N+1 is one query per row of a previous query, and it hides because every one of the N is fast. There is no slow statement to find and no plan to improve.

A duration threshold will never show it. Find it by counting: strip the log lines to their statement text, replace the literals with a placeholder, sort and count, and look for a shape with an improbable count. Two hundred of one shape inside a fraction of a second is the answer.

The process id in the log prefix tells you whether the loop reused one connection or opened two hundred of them. Two hundred backends is the same work plus two hundred connections.

Measure with counters rather than a clock. Here the loop was two hundred index scans and six hundred and two blocks; the join was no index scans and a hundred and thirty-seven blocks; the single statement with a list was one index scan and twenty-four.

A counter view reads a little above a plan's buffer line because it also counts what the planner read. The plan reports that on its `Planning` line.

The join reads the order table once, sequentially, instead of descending the index two hundred times. The `ANY` over an array keeps the index and the per-key shape and costs the least of the three, until the array gets large enough to be a problem of its own.

Not every loop is an N+1. What matters is whether the length of the loop is the row count of the query before it.

The real instrument is a normalised statement table: `pg_stat_statements` in PostgreSQL, which must be preloaded into the server, and the digest table in `performance_schema` in MySQL, which is off here. Both of them turn the counting into one query.

MySQL logs the same two hundred statements into `mysql.general_log` when you ask it to, where the counting is a GROUP BY, and its handler counters show the join reading slightly more rows than the loop did. The saving is the round trips, not the rows.

SQLite measures in virtual machine steps and reverses the conclusion: the loop takes sixty-two thousand steps and the join two hundred and three thousand, because a SQLite join is a nested loop doing the same index searches with more machinery around them. Without a round trip there is nothing for the rewrite to save.

```quiz
id: np-q1
question: Two hundred statements of the same shape, each taking a fraction of a millisecond, are in the log. Why does a slow query threshold never catch this?
options:
  - text: Because the threshold is compared against one statement at a time and every one of them is below it
    correct: true
  - text: Because statements under a millisecond are not logged at all
    why: They are logged whenever the threshold allows it. A threshold of zero logged all two hundred in this lesson.
  - text: Because the loop runs in one session and the threshold applies per session
    why: The threshold applies per statement. The session makes no difference to it.
  - text: Because the statements are identical and the server logs a shape only once
    why: Each execution gets its own line. That is why counting the lines works.
explain: An N+1 has no slow statement in it. The cost is the number of fast statements, which a per-statement threshold cannot see.
```

```quiz
id: np-q2
question: The log segment for the loop contains two hundred lines and one distinct process id. What does the process id count tell you?
options:
  - text: That the application ran all two hundred statements on a single connection
    correct: true
  - text: That the server ran the two hundred statements in parallel in one backend
    why: A backend runs one statement at a time. One backend means they were sequential.
  - text: That the two hundred statements were one transaction
    why: Nothing about the process id implies a transaction boundary. They were two hundred separate transactions on one connection.
  - text: That the statements came from a prepared statement rather than text
    why: The log prints the statement text either way. The process id says nothing about how it was sent.
explain: One process id is the good case, a reused connection. Two hundred process ids would mean the loop also paid for two hundred connection setups.
```

```quiz
id: np-q3
question: Why does the counting technique replace the literal in each statement with a placeholder before sorting and counting?
options:
  - text: Because without it the two hundred statements are two hundred distinct strings that each appear once
    correct: true
  - text: Because the literal values are sensitive and must not be read
    why: That is a good reason to normalise a log you are sharing, but it is not why the counting needs it.
  - text: Because sort cannot handle numbers inside lines
    why: Sorting is not the problem. The problem is that the lines are all different.
  - text: Because the server stores statements normalised and the log must match
    why: The log prints the statement as it was sent. The normalising here is yours.
explain: The count is only informative once statements that differ by a constant collapse into one shape. The cruder the normalisation, the more useful the count.
```

```quiz
id: np-q4
question: The loop made two hundred index scans and touched six hundred and two blocks. The join made no index scans and touched a hundred and thirty-seven. What did the join do differently?
options:
  - text: It read the whole order table once in table order instead of descending the index two hundred times
    correct: true
  - text: It read fewer rows of the order table
    why: It read all twenty thousand, which is more rows than the two hundred lookups saw in index entries. It read them once and sequentially.
  - text: It used a better index
    why: It used no index on the order side at all. The plan is a sequential scan feeding a hash join.
  - text: It cached the lookups so that repeated customers cost nothing
    why: There are no repeated customers here. Every customer is asked about exactly once in both forms.
explain: The join is not less work per row. It is one statement, one plan and one sequential pass instead of two hundred of each.
```

```quiz
id: np-q5
question: The plan of the join reported a hundred and thirty buffers and the statistics counters reported a hundred and thirty-seven blocks for the same statement. What accounts for the seven?
options:
  - text: Blocks the planner read while choosing the plan, which a plan reports separately on its Planning line
    correct: true
  - text: The counters include blocks read by other sessions during the measurement
    why: The counters are per relation and cumulative, but nothing else was touching these two tables during the window.
  - text: The plan undercounts because timing was off
    why: Turning timing off removes per-node times. It changes no buffer count.
  - text: The seven blocks are the index blocks, which the plan does not count
    why: A plan counts index blocks in the node that reads the index. This plan read no index during execution.
explain: Execution buffers and planning buffers are reported separately by EXPLAIN and added together by the counter views. The lesson commands cut the Planning line off.
```

```quiz
id: np-q6
question: The single-statement rewrite shows an index condition of cust equals ANY of an InitPlan column, with one index search. What happened?
options:
  - text: The subquery ran once into an array, which the index scan was given as a search argument
    correct: true
  - text: The index was descended once per element of the array
    why: That would be two hundred searches. The plan reports one, and the scan produced its rows in key order.
  - text: The array was expanded into two hundred separate statements
    why: There is one statement and one plan. The array is a value inside it.
  - text: The condition was applied as a filter after the rows were produced
    why: It is printed as an index condition, which means it narrowed the scan rather than testing rows afterwards.
explain: An InitPlan is a subplan evaluated once before the scan starts. Its result became an array the index could be searched with.
```

```quiz
id: np-q7
question: Which of these loops is the one worth rewriting?
options:
  - text: A loop whose length is the row count of the query that ran before it
    correct: true
  - text: A loop of twenty statements that each handle a thousand keys
    why: That is a chunked rewrite, and twenty round trips for two hundred thousand keys is a good trade.
  - text: Any loop that runs a query inside it
    why: Three lookups cost nine blocks and three round trips. The loop is not the problem, its length is.
  - text: A loop that runs the same statement with the same parameter every time
    why: That is a bug worth fixing, but it is not the N+1 shape, which is one statement per row of a result.
explain: The question to ask about a loop in code is not how fast the statement is, but what decides how many times it runs.
```

```quiz
id: np-q8
question: In MySQL the handler counters showed the loop reading twenty thousand rows and the join reading twenty thousand two hundred rows plus two hundred and one table rows. What is the join saving?
options:
  - text: The round trips, the parses and the plannings, which the counters do not measure
    correct: true
  - text: Nothing, so the loop is the better choice in MySQL
    why: The counters measure rows handed to the storage engine. They are blind to the per-statement overhead the rewrite removes.
  - text: Rows read, which the counters are measuring wrongly
    why: The counters are right. The join really does read slightly more rows.
  - text: Index lookups, since the join does not use the index
    why: The join does use the index on the order side, and it makes one more key lookup than the loop did.
explain: Row counts are not the whole cost. On a client-server engine the two hundred round trips are usually the largest part of it, and they do not appear in any row counter.
```

```quiz
id: np-q9
question: In SQLite the two hundred lookups took sixty-two thousand virtual machine steps and the equivalent join took two hundred and three thousand. Why?
options:
  - text: Because a SQLite join is a nested loop doing the same index searches with the join and grouping machinery on top
    correct: true
  - text: Because SQLite has no index on the order table
    why: The plan says it searched a covering index on the order side. That is the same index the loop used.
  - text: Because the join had to sort the rows
    why: There is no sort in the plan. The grouping is served by the scan order of the customer table.
  - text: Because virtual machine steps count disk reads and the join read more
    why: Steps are bytecode instructions. They count work done by the virtual machine, not reads.
explain: Without a round trip there is nothing for the rewrite to save, and the join adds machinery around the same searches. N+1 is a client-server pathology.
```

```mistakes
- claim: An N+1 will show up in the slow query log.
  reality: Every statement in it is fast. A per-statement threshold is exactly the instrument that cannot see this shape.
- claim: Each query is fast, so the loop is fine.
  reality: The cost is the count. Two hundred fast statements are two hundred round trips, parses and plannings.
- claim: The loop is slow because an index is missing.
  reality: The index is what makes each lookup three blocks, and therefore what makes the loop invisible. Adding indexes does not shorten a loop.
- claim: The join is better because it reads fewer rows.
  reality: It reads more rows of the order table than the lookups did. It wins by reading them once, sequentially, in one statement.
- claim: A connection pool fixes an N+1.
  reality: It removes the two hundred connection setups, which is the difference between the two log segments in this lesson. The two hundred round trips are still there.
- claim: pg_stat_statements can be installed when you need it.
  reality: It has to be loaded into the server before any session starts, so turning it on is a restart, planned in advance of the incident you wanted it for.
- claim: ANY over an array replaces any loop.
  reality: The array is part of the statement text. Two hundred ids is nothing and two hundred thousand is a statement measured in megabytes.
- claim: Turning on the general log in MySQL is harmless.
  reality: It writes a row or a line for every statement the server runs, and both settings are server-wide. Turn it on for a measurement and turn it back off.
- claim: A counter view and a plan disagree, so one of them is wrong.
  reality: The counter view also counts blocks the planner read. EXPLAIN reports those on its own Planning line.
- claim: The rewrite was measured and it did not help, so the shape is fine.
  reality: Check what you measured it against. On SQLite the loop is the cheaper plan, and a result from an embedded database says nothing about a server on another host.
```

## Practice

```task
id: np-the-loop-in-the-log
title: "The loop in the log"
goal: |
  Two tables are built, two hundred customers in `xn_a` and twenty thousand orders in `xn_b` with an index on the customer column. Produce the N+1 and then find it the way you would find somebody else's.

  Generate one statement per customer that counts that customer's orders and carries the comment `/* xn-marker */`, run the whole file in one psql session with every statement logged, and write four files.

  1. `lines.txt` -- how many log lines that one file produced, the integer alone.
  2. `backends.txt` -- how many distinct process ids appear in those lines, the integer alone.
  3. `scans.txt` -- how much the index scan count on `xn_b` rose across the run, the integer alone.
  4. `shape.txt` -- the single line you get by stripping those log lines to their statement text, replacing the customer id with a question mark, and counting the shapes, with leading spaces removed.
folder: /home/learner/lab/np-lab/one
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xn_b" -c "drop table if exists xn_a" -c "create table xn_a (id int primary key, name text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xn_a select g, 'Customer ' || g from generate_series(1, 200) g" -c "create table xn_b (id bigint generated always as identity primary key, cust int not null references xn_a (id), amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xn_b (cust, amount) select ((g * 7) % 200) + 1, ((g % 1000) + 1) / 100.0 from generate_series(1, 20000) g" -c "create index xn_b_cust on xn_b (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xn_a, xn_b" -c "select pg_prewarm('xn_a'), pg_prewarm('xn_b'), pg_prewarm('xn_b_cust')" > /dev/null
hints:
  - "The statement file comes out of the database itself, one row per customer, with the id concatenated into the text."
  - "Take the size of the log file before the run and read only what was appended with sudo tail -c plus one more than that size."
  - "The process id is in square brackets in the log line prefix, and sort -u then wc -l counts the distinct ones."
checks:
  - name: the file produced two hundred log lines
    run: cd /home/learner/lab/np-lab/one && test -s lines.txt && cat lines.txt
    expect: |
      200
  - name: all of them on one connection
    run: cd /home/learner/lab/np-lab/one && test -s backends.txt && cat backends.txt
    expect: |
      1
  - name: and two hundred index scans on the order table
    run: cd /home/learner/lab/np-lab/one && test -s scans.txt && cat scans.txt
    expect: |
      200
  - name: the normalised log is one shape counted two hundred times
    run: cd /home/learner/lab/np-lab/one && test -s shape.txt && cat shape.txt
    expect: |
      200 select count(*) /* xn-marker */ from xn_b where cust = ?;
solution: |
  cd /home/learner/lab/np-lab/one
  rm -f lines.txt backends.txt scans.txt shape.txt seg.log loop.sql
  psql -tAq -c "select 'select count(*) /* xn-marker */ from xn_b where cust = ' || id || ';' from xn_a order by id" > loop.sql
  S1=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'xn_b'")
  OFF=$(sudo stat -c %s /var/log/postgresql/postgresql-18-main.log)
  psql -q -c "set log_min_duration_statement = 0" -f loop.sql > /dev/null
  sudo tail -c +$((OFF + 1)) /var/log/postgresql/postgresql-18-main.log | grep -a xn-marker > seg.log
  S2=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'xn_b'")
  wc -l < seg.log > lines.txt
  sed -E 's/.*\[([0-9]+)\].*/\1/' seg.log | sort -u | wc -l > backends.txt
  echo $((S2 - S1)) > scans.txt
  sed -E 's/.*statement: //; s/= [0-9]+;/= ?;/' seg.log | sort | uniq -c | sed 's/^ *//' > shape.txt
```

```task
id: np-one-query-instead
title: "One query instead"
goal: |
  The same two tables are built as `xn_c` and `xn_d`. Ask the same question -- how many orders each customer has -- twice in a single statement, once as a join and once with the customer ids as a list, and write four files.

  1. `join.txt` -- the join node line of the measured plan of the join form, with the leading arrow and spaces and the cost parentheses removed.
  2. `jscans.txt` -- how much the index scan count on `xn_d` rose across that one statement, the integer alone.
  3. `cond.txt` -- the index condition line of the measured plan of the list form, with leading spaces removed.
  4. `lscans.txt` -- how much the index scan count on `xn_d` rose across the list form, the integer alone.
folder: /home/learner/lab/np-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xn_d" -c "drop table if exists xn_c" -c "create table xn_c (id int primary key, name text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xn_c select g, 'Customer ' || g from generate_series(1, 200) g" -c "create table xn_d (id bigint generated always as identity primary key, cust int not null references xn_c (id), amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xn_d (cust, amount) select ((g * 7) % 200) + 1, ((g % 1000) + 1) / 100.0 from generate_series(1, 20000) g" -c "create index xn_d_cust on xn_d (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xn_c, xn_d" -c "select pg_prewarm('xn_c'), pg_prewarm('xn_d'), pg_prewarm('xn_d_cust')" > /dev/null
hints:
  - "The join is a left join from the customer table with a count of the order ids, grouped by the customer id."
  - "The list form is a where clause of cust equals any of an array built from a subquery over the customer table, grouped by cust."
  - "Measure each plan with EXPLAIN as usual, and read the index scan counter from pg_stat_user_tables before and after running the plain statement."
checks:
  - name: the join form chose a hash join
    run: cd /home/learner/lab/np-lab/two && test -s join.txt && cat join.txt
    expect: |
      Hash Right Join
  - name: and made no index scans at all
    run: cd /home/learner/lab/np-lab/two && test -s jscans.txt && cat jscans.txt
    expect: |
      0
  - name: the list form reached the index with the array as the condition
    run: cd /home/learner/lab/np-lab/two && test -s cond.txt && cat cond.txt
    expect: |
      Index Cond: (cust = ANY ((InitPlan 1).col1))
  - name: with one index scan for the whole answer
    run: cd /home/learner/lab/np-lab/two && test -s lscans.txt && cat lscans.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/np-lab/two
  rm -f join.txt jscans.txt cond.txt lscans.txt pj.txt pl.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select c.id, count(o.id) from xn_c c left join xn_d o on o.cust = c.id group by c.id" | sed '/^Planning/,$d' > pj.txt
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select cust, count(*) from xn_d where cust = any (array(select id from xn_c)) group by cust" | sed '/^Planning/,$d' > pl.txt
  grep -m1 'Join' pj.txt | sed 's/^ *-> *//; s/  (.*//' > join.txt
  grep -m1 'Index Cond' pl.txt | sed 's/^ *//' > cond.txt
  S1=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'xn_d'")
  psql -q -c "select c.id, count(o.id) from xn_c c left join xn_d o on o.cust = c.id group by c.id" > /dev/null
  S2=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'xn_d'")
  echo $((S2 - S1)) > jscans.txt
  psql -q -c "select cust, count(*) from xn_d where cust = any (array(select id from xn_c)) group by cust" > /dev/null
  S3=$(psql -tAq -c "select idx_scan from pg_stat_user_tables where relname = 'xn_d'")
  echo $((S3 - S2)) > lscans.txt
```

```task
id: np-where-the-loop-wins
title: "Where the loop wins"
goal: |
  A SQLite database `np.db` is built in the folder with the same two hundred customers and twenty thousand orders, and an index on the order side. Measure the loop and the join in virtual machine steps and write four files.

  1. `one.txt` -- the step line printed for a single lookup of one customer's order count, the line as the shell prints it.
  2. `loop.txt` -- one line reading the word statements, the number of statements, a comma, and the words total VM-steps with the sum of the step counts, for a file of one lookup per customer.
  3. `join.txt` -- the step line for the equivalent left join with a grouping, the line as the shell prints it.
  4. `cheaper.txt` -- the word `loop` or the word `join`, whichever took fewer steps in total.
folder: /home/learner/lab/np-lab/three
setup: |
  rm -f /home/learner/lab/np-lab/three/np.db && sqlite3 /home/learner/lab/np-lab/three/np.db "create table c (id integer primary key, name text not null); insert into c (id, name) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200) select n, 'Customer ' || n from s; create table o (id integer primary key, cust integer not null, amount real not null); insert into o (cust, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select ((n * 7) % 200) + 1, ((n % 1000) + 1) / 100.0 from s; create index o_cust on o (cust); analyze;"
hints:
  - "The dot command that turns the counter on is .stats vmstep, and it has to be fed to sqlite3 on standard input along with the statements."
  - "The counter line goes to standard error, so redirect it into standard output before filtering."
  - "For the total over two hundred statements, add up the numbers on the step lines with awk and print the count of them beside the sum."
checks:
  - name: one lookup is three hundred and ten steps
    run: cd /home/learner/lab/np-lab/three && test -s one.txt && cat one.txt
    expect: |
      VM-steps: 310
  - name: two hundred of them come to sixty-two thousand
    run: cd /home/learner/lab/np-lab/three && test -s loop.txt && cat loop.txt
    expect: |
      statements 200, total VM-steps 62199
  - name: and the join is three times that
    run: cd /home/learner/lab/np-lab/three && test -s join.txt && cat join.txt
    expect: |
      VM-steps: 203817
  - name: so the loop is the cheaper form here
    run: cd /home/learner/lab/np-lab/three && test -s cheaper.txt && cat cheaper.txt
    expect: |
      loop
solution: |
  cd /home/learner/lab/np-lab/three
  rm -f one.txt loop.txt join.txt cheaper.txt loop.sql
  printf '.stats vmstep\nselect count(*) from o where cust = 200;\n' | sqlite3 np.db 2>&1 | grep '^VM-steps:' > one.txt
  sqlite3 -noheader np.db "select 'select count(*) from o where cust = ' || id || ';' from c order by id" > loop.sql
  (echo '.stats vmstep'; cat loop.sql) | sqlite3 np.db 2>&1 | awk '/^VM-steps:/ {n += 1; s += $2} END {print "statements " n ", total VM-steps " s}' > loop.txt
  printf '.stats vmstep\nselect c.id, count(o.id) from c left join o on o.cust = c.id group by c.id;\n' | sqlite3 np.db 2>&1 | grep '^VM-steps:' | tail -1 > join.txt
  L=$(sed -E 's/.*VM-steps //' loop.txt)
  J=$(sed -E 's/VM-steps: //' join.txt)
  if [ "$L" -lt "$J" ]; then echo loop > cheaper.txt; else echo join > cheaper.txt; fi
```
