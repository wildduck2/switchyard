---
id: counters-and-contention
title: "Counters and contention"
summary: "A counter is the simplest thing anybody ever puts in a database and the first thing that stops scaling. One row, one column, add one. The statement is correct and it is also a queue, because a row can be changed by one transaction at a time, and the queue is as long as the number of writers. This lesson measures that queue, then takes it apart three ways - spread the row, use a sequence, or stop updating anything and count the events instead."
minutes: 50
objectives:
  - Write an increment that cannot lose an update
  - Measure the queue that forms behind a single counter row
  - Spread a counter across buckets and show the queue disappear
  - Say what spreading does not make cheaper
  - Use a sequence where gaps are acceptable, and say why they happen
  - Replace a counter with an insert-only ledger and a rollup row
  - Recognise the same contention in MySQL and its absence in SQLite
sources:
  - title: "PostgreSQL UPDATE"
    url: https://www.postgresql.org/docs/18/sql-update.html
  - title: "PostgreSQL sequence functions"
    url: https://www.postgresql.org/docs/18/functions-sequence.html
resources:
  - kind: reference
    title: "PostgreSQL pg_stat_all_tables"
    url: https://www.postgresql.org/docs/18/monitoring-stats.html#MONITORING-PG-STAT-ALL-TABLES-VIEW
  - kind: reference
    title: "MySQL InnoDB status variables"
    url: https://dev.mysql.com/doc/refman/8.4/en/server-status-variables.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A counter is the simplest thing anybody ever puts in a database. One row, one column, and a statement that adds one to it. It is also the first thing that stops scaling, and it stops for a reason this module has already explained in full: a row can be changed by one transaction at a time, and every other transaction that wants it waits.

So a counter row is a queue, and the queue is as long as the number of writers. Nothing is broken while that queue is short. The trouble is that it is invisible until it is long, and by then the symptom is an application that is slow everywhere, because every page view is behind the same row.

This lesson measures the queue rather than describing it, and then takes it apart three ways.

## The two shapes

Everything below uses two tables. One is a counter in the shape everybody writes first, a single row that every writer updates. The other is the same counter spread over eight rows, which is the first fix. Two procedures do the bumping, each one looping and committing so that every increment is its own transaction, exactly as it would be from an application.

```console runnable
$ mkdir -p /home/learner/lab/cc-lab; cd /home/learner/lab/cc-lab; pwd
/home/learner/lab/cc-lab
```

```console runnable
$ psql -q -c "drop table if exists cc_hot" -c "drop table if exists cc_spread" -c "drop procedure if exists cc_bump_hot(int)" -c "drop procedure if exists cc_bump_spread(int, int)" -c "drop function if exists cc_sample(int)" -c "drop procedure if exists cc_seqbump(int)" -c "drop procedure if exists cc_log(int)" 2>/dev/null; psql -q -c "create table cc_hot (id int primary key, n bigint not null default 0) with (autovacuum_enabled = off)" -c "insert into cc_hot values (1, 0)" -c "create table cc_spread (bucket int primary key, n bigint not null default 0) with (autovacuum_enabled = off)" -c "insert into cc_spread select g, 0 from generate_series(0, 7) g" -c "create procedure cc_bump_hot(times int) language plpgsql as 'begin for i in 1..times loop update cc_hot set n = n + 1 where id = 1; commit; end loop; end'" -c "create procedure cc_bump_spread(times int, which int) language plpgsql as 'begin for i in 1..times loop update cc_spread set n = n + 1 where bucket = which; commit; end loop; end'"; psql -tA -F'|' -c "select relname, reloptions from pg_class where relname in ('cc_hot', 'cc_spread') order by relname"; psql -tAc "select proname from pg_proc where proname like 'cc\_%' order by proname"
cc_hot|{autovacuum_enabled=off}
cc_spread|{autovacuum_enabled=off}
cc_bump_hot
cc_bump_spread
```

The one unusual thing is switching autovacuum off on both tables. That is for the measurement, not for production: the counters in this lesson need to show what the updates left behind, and an autovacuum that fires in the middle of a run would tidy some of it away before it could be read. For a real counter table you want the opposite, and [[mvcc-and-vacuum]] is where the settings that make it more eager live.

## The increment that is not an increment

Before any measurement, the statement itself. There are two ways to add one to a counter, they look equally reasonable, and only one of them is correct.

```console runnable
$ cd /home/learner/lab/cc-lab; psql -q -c "drop table if exists cc_lu" 2>/dev/null; psql -q -c "create table cc_lu (id int primary key, n int not null)" -c "insert into cc_lu values (1, 0)"; ( { printf "begin;\nselect n as first_session_read from cc_lu where id = 1;\n"; sleep 2; printf "update cc_lu set n = 1 where id = 1;\ncommit;\n"; } | psql -q -tA > lu1.out 2>&1 ) & ( { sleep 1; printf "begin;\nselect n as second_session_read from cc_lu where id = 1;\n"; sleep 2; printf "update cc_lu set n = 1 where id = 1;\ncommit;\n"; } | psql -q -tA > lu2.out 2>&1 ) & wait; echo "-- what each session read before writing:"; cat lu1.out lu2.out; echo "-- two increments, and the counter says:"; psql -tAc "select n from cc_lu where id = 1"; echo "-- and the same two sessions, writing the increment as an increment:"; psql -q -c "update cc_lu set n = 0"; ( psql -q -c "update cc_lu set n = n + 1 where id = 1" > /dev/null 2>&1 ) & ( psql -q -c "update cc_lu set n = n + 1 where id = 1" > /dev/null 2>&1 ) & wait; psql -tAc "select n from cc_lu where id = 1"
-- what each session read before writing:
0
0
-- two increments, and the counter says:
1
-- and the same two sessions, writing the increment as an increment:
2
```

Both sessions read zero, because both read before either wrote. Then both wrote one. Two increments went in, the counter says one, and nothing anywhere reports an error: the first write was simply overwritten by the second, which had been computed from a value that was already stale. This is the lost update, and the reason it is worth seeing once is that the code which produces it is the code most people write, a select to find the current value followed by an update to set the new one.

The second pair is the same two sessions doing the same work with the arithmetic moved into the statement. Both increments land. The difference is that the value is read by the server at the moment it writes, under the row lock it already holds, with no window in between for anybody else. An increment written as an increment cannot lose one.

Nothing in the rest of this lesson will fix the first form. Isolation levels will not fix it either, as [[isolation-levels]] showed with the same table in the same shape: at the default level, this is not an anomaly the server is required to prevent. The fix is to write the statement so the server does the addition.

## What one row does to four writers

Now the queue. The measurement is the one this module has used throughout, with two pieces of care in it. One session holds the row in an open transaction, and the script waits until that session is confirmed to be sitting in its transaction before anything else starts, because a writer that got its connection first would take the row itself and the holder would be the one waiting. Then writers arrive one at a time, each one added only after the previous one is confirmed to be in the queue.

```console runnable
$ cd /home/learner/lab/cc-lab; rm -f release; psql -q -c "update cc_hot set n = 0"; ( { printf "begin;\nupdate cc_hot set n = n + 1 where id = 1;\n"; while [ ! -f release ]; do sleep 0.1; done; printf "rollback;\n"; } | PGAPPNAME=holder psql -q > /dev/null 2>&1 ) & for i in $(seq 1 100); do [ "$(psql -tAc "select count(*) from pg_stat_activity where application_name = 'holder' and state = 'idle in transaction'")" = "1" ] && break; sleep 0.1; done; echo "-- one more writer each time, and the number of sessions waiting:"; for W in 1 2 3 4; do ( PGAPPNAME=w$W psql -q -c "update cc_hot set n = n + 1 where id = 1" > /dev/null 2>&1 ) & for i in $(seq 1 100); do B=$(psql -tAc "select count(*) from pg_stat_activity where application_name like 'w%' and cardinality(pg_blocking_pids(pid)) > 0"); [ "$B" = "$W" ] && break; sleep 0.1; done; echo "$B"; done; echo "-- what each of them is waiting on:"; psql -tA -F'|' -c "select application_name, wait_event_type, wait_event from pg_stat_activity where application_name like 'w%' and cardinality(pg_blocking_pids(pid)) > 0 order by application_name"; touch release; wait; echo "-- the holder let go, and all four increments landed:"; psql -tAc "select n from cc_hot where id = 1"
-- one more writer each time, and the number of sessions waiting:
1
2
3
4
-- what each of them is waiting on:
w1|Lock|transactionid
w2|Lock|tuple
w3|Lock|tuple
w4|Lock|tuple
-- the holder let go, and all four increments landed:
4
```

The count goes up by one for every writer, which is the whole lesson in four lines. The row is held by one session, and nothing about four writers makes them share it: each of them wants the same row, so each of them joins the same queue.

The second query says what kind of queue it is, and it is worth comparing with the first lesson of this module. The first writer is waiting on a transaction identifier, which is the holder's transaction: it got there first, found the row locked, and is now waiting for the transaction that locked it to end. The other three are waiting on a tuple lock, which is the queue position. They are not waiting for the holder directly but for the writer in front of them, because only one session at a time is allowed to be the next one to get the row. That is why the order writers arrive in is the order they are served in, and why no writer can be starved by a steady stream of newcomers.

Then the holder lets go and all four increments land. Nothing was lost. The counter is correct. It just took four turns to get there.

## The same writers on eight rows

Here is the first fix, which is to stop having one row. The counter becomes eight rows, each writer adds to one of them, and the total is their sum. The measurement is the same, with bucket zero held and the other seven buckets written by seven separate sessions.

```console runnable
$ cd /home/learner/lab/cc-lab; rm -f release; psql -q -c "update cc_spread set n = 0"; ( { printf "begin;\nupdate cc_spread set n = n + 1 where bucket = 0;\n"; while [ ! -f release ]; do sleep 0.1; done; printf "rollback;\n"; } | PGAPPNAME=holder psql -q > /dev/null 2>&1 ) & for i in $(seq 1 100); do [ "$(psql -tAc "select count(*) from pg_stat_activity where application_name = 'holder' and state = 'idle in transaction'")" = "1" ] && break; sleep 0.1; done; for W in 1 2 3 4 5 6 7; do ( PGAPPNAME=w$W psql -q -c "update cc_spread set n = n + 1 where bucket = $W" > /dev/null 2>&1 ) & for i in $(seq 1 100); do [ "$(psql -tAc "select count(*) from cc_spread where n = 1")" = "$W" ] && break; sleep 0.1; done; done; echo "-- seven writers on the seven other buckets, with bucket zero held:"; psql -tA -F'|' -c "select (select count(*) from cc_spread where n = 1) as finished, (select count(*) from pg_stat_activity where application_name like 'w%' and cardinality(pg_blocking_pids(pid)) > 0) as waiting"; ( PGAPPNAME=w0 psql -q -c "update cc_spread set n = n + 1 where bucket = 0" > /dev/null 2>&1 ) & for i in $(seq 1 100); do [ "$(psql -tAc "select count(*) from pg_stat_activity where application_name like 'w%' and cardinality(pg_blocking_pids(pid)) > 0")" = "1" ] && break; sleep 0.1; done; echo "-- and the eighth writer, which wants the bucket that is held:"; psql -tA -F'|' -c "select (select count(*) from cc_spread where n = 1) as finished, (select count(*) from pg_stat_activity where application_name like 'w%' and cardinality(pg_blocking_pids(pid)) > 0) as waiting"; touch release; wait; echo "-- after the holder let go:"; psql -tA -F'|' -c "select sum(n) as total, count(*) filter (where n = 1) as buckets_with_one from cc_spread"
-- seven writers on the seven other buckets, with bucket zero held:
7|0
-- and the eighth writer, which wants the bucket that is held:
7|1
-- after the holder let go:
8|8
```

Seven writers, seven finished, nobody waiting. They were never in a queue because they were never after the same row, and the one row that is held does not concern them in the slightest.

The eighth writer is the control. It wants bucket zero, which is the held one, and it waits exactly as every writer did in the previous section. So the queue has not been abolished: it has been divided by eight. With eight buckets and writers distributed evenly across them, a writer waits behind one eighth of the traffic instead of all of it, and the obvious extension holds, which is that sixty-four buckets divide it by sixty-four.

What you give up is in the last line. The counter is no longer a value you can read with a primary key lookup. It is a sum.

## The work does not get smaller

It is easy to come away from the previous section believing that spreading a counter makes it cheaper. It does not. It makes it concurrent, which is a different thing, and the number that proves it is the count of row versions the table was asked to write.

```console runnable
$ cd /home/learner/lab/cc-lab; psql -q -c "update cc_hot set n = 0" > /dev/null; psql -q -c "select pg_stat_reset_single_table_counters('cc_hot'::regclass)" > /dev/null; for B in 1 2 3 4 5 6 7 8; do ( psql -q -c "call cc_bump_hot(400)" > /dev/null 2>&1 ) & done; wait; echo "-- eight sessions, four hundred increments each, onto one row:"; psql -tA -F'|' -c "select (select n from cc_hot where id = 1) as counter, (select n_tup_upd from pg_stat_user_tables where relname = 'cc_hot') as row_versions_written"; psql -q -c "update cc_spread set n = 0" > /dev/null; psql -q -c "select pg_stat_reset_single_table_counters('cc_spread'::regclass)" > /dev/null; for B in 0 1 2 3 4 5 6 7; do ( psql -q -c "call cc_bump_spread(400, $B)" > /dev/null 2>&1 ) & done; wait; echo "-- and the same three thousand two hundred, onto eight rows:"; psql -tA -F'|' -c "select (select sum(n) from cc_spread) as total, (select min(n) = max(n) from cc_spread) as every_bucket_the_same, (select n_tup_upd from pg_stat_user_tables where relname = 'cc_spread') as row_versions_written"
-- eight sessions, four hundred increments each, onto one row:
3200|3200
-- and the same three thousand two hundred, onto eight rows:
3200|t|3200
```

Three thousand two hundred increments, three thousand two hundred row versions, both times. The spread version did not write less; it wrote the same amount with nobody queueing. That number comes from the statistics view, where the update count for a table is the cheapest way to see how much write traffic a table is actually taking, and [[monitoring]] has the rest of that view.

This matters because it tells you which problem spreading solves. If the application is slow because writers are waiting for each other, spreading fixes it. If the disk is the limit, or the replication stream, or the vacuum, spreading changes nothing at all, because the write volume is identical.

## What the updates left behind

Three thousand two hundred updates of one row leave three thousand two hundred old versions of that row, and this is where a counter stops being a toy problem.

```console runnable
$ psql -tA -F'|' -c "select tuple_count, dead_tuple_count > 0 as has_dead_versions, pg_relation_size('cc_hot') > current_setting('block_size')::int as more_than_one_page from pgstattuple('cc_hot')"; echo "-- and after a vacuum of that one row:"; psql -q -c "vacuum cc_hot"; psql -tA -F'|' -c "select tuple_count, dead_tuple_count from pgstattuple('cc_hot')"
1|t|t
-- and after a vacuum of that one row:
1|0
```

One live row. Dead versions present. And more than one page of storage for a table whose entire contents is a single row with a single number in it, because every update wrote a new version into the file and none of the old ones can be removed until no transaction can still see them. That is [[mvcc-and-vacuum]] in a nutshell, and a counter row is the worst case for it: the smallest possible table with the highest possible update rate.

The vacuum puts it back, as the second line shows, which is why a hot counter needs an aggressive autovacuum setting on that table specifically rather than the server default. A counter left to the default thresholds will be vacuumed often enough by count, since the thresholds scale with the row count and the row count is one, but the pages it has already grown do not shrink, and a counter table of several hundred pages holding one row is a thing you will meet in a system that has been running for a year.

## Reading a spread counter

The cost of eight buckets is on the read side, and it is small but it is not nothing.

```console runnable
$ psql -tAc "select sum(n) from cc_spread"; psql -q -tAc "explain (costs off) select sum(n) from cc_spread"; echo "-- and the two ways of choosing which bucket to add to:"; psql -tA -F'|' -c "select abs(hashtext('customer-4218')) % 8 as by_key, trunc(random() * 8)::int between 0 and 7 as by_chance"
3200
Aggregate
  ->  Seq Scan on cc_spread
-- and the two ways of choosing which bucket to add to:
3|t
```

The total is a sum over the whole table and the plan says so. With eight rows that is free. With a bucket per writer on a busy system, say a thousand, it is still nearly free, and it is still a scan rather than a lookup, which means the read gets slower as the write concurrency grows. That is a trade people make happily and should make deliberately.

The second line is the decision nobody writes down, which is how a writer picks its bucket. Hashing a key puts every increment for the same customer in the same bucket, so a per-customer counter stays a single row per customer and the spread is across customers; it is the right choice when the counter is really many counters. Choosing at random spreads a single global counter as evenly as possible, which is the right choice when there is genuinely one number. Picking by process identifier or by connection is the version to avoid, because a pool with four connections gives you four buckets however many you created.

## A sequence is not a row

There is a counter in this server that has none of these problems, and most people meet it without realising it is a counter.

```console runnable
$ cd /home/learner/lab/cc-lab; psql -q -c "drop table if exists cc_seen" -c "drop sequence if exists cc_s" -c "drop procedure if exists cc_seqbump(int)" 2>/dev/null; psql -q -c "create sequence cc_s" -c "create table cc_seen (v bigint primary key)" -c "create procedure cc_seqbump(times int) language plpgsql as 'begin for i in 1..times loop insert into cc_seen (v) values (nextval(''cc_s'')); commit; end loop; end'"; for B in 1 2 3 4 5 6 7 8; do ( psql -q -c "call cc_seqbump(50)" > /dev/null 2>&1 ) & done; wait; echo "-- four hundred numbers taken by eight sessions:"; psql -tA -F'|' -c "select count(*) as taken, count(distinct v) as distinct_values, max(v) - min(v) + 1 as span from cc_seen"
-- four hundred numbers taken by eight sessions:
400|400|400
```

Four hundred numbers, four hundred distinct values, and a span of exactly four hundred, taken by eight sessions at the same time. Nobody waited, because a sequence is not a row in a table: it is an object the server increments under a lock it holds for the length of the increment and not for the length of your transaction. That is also why it needs no fix from this lesson.

The price is in the next three lines, and it is a real price.

```console runnable
$ cd /home/learner/lab/cc-lab; rm -f s1.out s2.out; ( { printf "begin;\nselect nextval('cc_s');\n"; sleep 2; printf "rollback;\n"; } | psql -q -tA > s1.out 2>&1 ) & ( sleep 1; psql -q -tAc "select nextval('cc_s')" > s2.out 2>&1 ) & wait; echo "-- the number the first session took inside a transaction:"; cat s1.out; echo "-- and the number the second session got while that transaction was still open:"; cat s2.out; echo "-- the first session rolled back, and its number is not given out again:"; psql -tAc "select nextval('cc_s')"
-- the number the first session took inside a transaction:
401
-- and the number the second session got while that transaction was still open:
402
-- the first session rolled back, and its number is not given out again:
403
```

The first session took a number inside a transaction and then rolled that transaction back. The second session, while the first was still open, was given the next number immediately, which is the no-waiting property restated. And after the rollback the sequence carried on from where it was, so the number the first session took is gone: it was never used and it will never be given out again.

This is deliberate and it cannot be configured away. A sequence that rolled its value back would have to hold a lock until the transaction ended, which is the contention it exists to avoid. So a sequence is a counter you may use when the numbers must be distinct and must never go backwards, and may not use when they must be contiguous or must answer the question of how many. An identity column is a sequence, which is why an invoice table with an identity primary key is a table with gaps in it, and why the row count and the highest identifier are different numbers. There is more on both in [[writing-data]].

## Count the events, not the total

The last fix is the one to reach for when the counter matters, and it works by not having a counter at all.

```console runnable
$ cd /home/learner/lab/cc-lab; psql -q -c "drop table if exists cc_events" -c "drop table if exists cc_rollup" -c "drop procedure if exists cc_log(int)" 2>/dev/null; psql -q -c "create table cc_events (id bigint generated always as identity primary key, at timestamptz not null default clock_timestamp(), delta int not null)" -c "create table cc_rollup (name text primary key, total bigint not null)" -c "create procedure cc_log(times int) language plpgsql as 'begin for i in 1..times loop insert into cc_events (delta) values (1); commit; end loop; end'"; for B in 1 2 3 4 5 6 7 8; do ( psql -q -c "call cc_log(50)" > /dev/null 2>&1 ) & done; wait; echo "-- four hundred events, the total they add up to, and the row versions it took:"; psql -tA -F'|' -c "select (select count(*) from cc_events) as events, (select sum(delta) from cc_events) as total, (select n_tup_upd from pg_stat_user_tables where relname = 'cc_events') as row_versions_updated"; echo "-- the rollup, which is what makes reading the total cheap again:"; psql -q -tA -F'|' -c "insert into cc_rollup (name, total) select 'signups', sum(delta) from cc_events on conflict (name) do update set total = excluded.total returning name, total"; echo "-- and the two ways of reading the same number:"; psql -q -tAc "explain (costs off) select sum(delta) from cc_events"; psql -q -tAc "explain (costs off) select total from cc_rollup where name = 'signups'"
-- four hundred events, the total they add up to, and the row versions it took:
400|400|0
-- the rollup, which is what makes reading the total cheap again:
signups|400
-- and the two ways of reading the same number:
Aggregate
  ->  Seq Scan on cc_events
Index Scan using cc_rollup_pkey on cc_rollup
  Index Cond: (name = 'signups'::text)
```

Four hundred events as four hundred rows, inserted by eight sessions. The number to look at is the last one: zero updated row versions. Nobody updated anything, so nobody could be waiting for anybody, and there is no hot row because there is no shared row. An insert is the one write that does not contend, because every writer gets its own place in the file.

What it costs is the read, which is now an aggregate over every event ever recorded, and the plan says so. That is fine for a day and not fine for a year, which is what the rollup row is for: one statement computes the total and stores it, and the application reads one row by its key. The two plans at the end are the whole argument, an aggregate over a growing table against an index lookup of a single row.

The combination is what most systems that count things at scale actually do. Writers insert. A job rolls up on a schedule. Readers read the rollup, and anything that needs the exact live number sums the events since the last rollup, which is a small range rather than the whole table. [[from-application-code]] is where the write path belongs, and the shape of it is three lines.

## MySQL

Everything above transfers, in the same words, with different names for the views.

```console runnable
$ mysql learner -N -B -e "drop table if exists cc_m"; mysql learner -N -B -e "create table cc_m (id int primary key, n bigint not null) engine=innodb; insert into cc_m values (1, 0); select n from cc_m"
0
```

```console runnable
$ cd /home/learner/lab/cc-lab; W0=$(mysql learner -N -B -e "show global status like 'Innodb_row_lock_waits'" | awk '{print $2}'); for B in 1 2 3 4 5 6 7 8; do ( { for i in $(seq 1 50); do printf "update cc_m set n = n + 1 where id = 1;\n"; done; } | mysql learner -N -B > /dev/null 2>&1 ) & done; wait; echo "-- the counter, after eight connections added fifty each:"; mysql learner -N -B -e "select n from cc_m where id = 1"; W1=$(mysql learner -N -B -e "show global status like 'Innodb_row_lock_waits'" | awk '{print $2}'); [ "$W1" -gt "$W0" ] && echo "-- and the engine recorded more row lock waits than before it started"
-- the counter, after eight connections added fifty each:
400
-- and the engine recorded more row lock waits than before it started
```

The counter lands on four hundred, and the status variable confirms what happened on the way. InnoDB keeps a cumulative count of how many times a transaction had to wait for a row lock, which makes it the simplest possible monitoring check for this whole subject: read it twice and look at the difference, exactly as the deadlock counter was read in that lesson. A number that climbs steadily is an application queueing on rows, and a counter row is the commonest reason.

The lost update is identical, because it is a property of how the two statements are written rather than of the engine.

```console runnable
$ mysql learner -N -B -e "update cc_m set n = 0"; ( { printf "begin;\nselect n as first_connection_read from cc_m where id = 1;\n"; sleep 2; printf "update cc_m set n = 1 where id = 1;\ncommit;\n"; } | mysql learner -N -B > mlu1.out 2>&1 ) & ( { sleep 1; printf "begin;\nselect n as second_connection_read from cc_m where id = 1;\n"; sleep 2; printf "update cc_m set n = 1 where id = 1;\ncommit;\n"; } | mysql learner -N -B > mlu2.out 2>&1 ) & wait; echo "-- what each connection read before writing:"; cat mlu1.out mlu2.out; echo "-- two increments, and the counter says:"; mysql learner -N -B -e "select n from cc_m where id = 1"
-- what each connection read before writing:
0
0
-- two increments, and the counter says:
1
```

Both connections read zero, both wrote one, and the counter says one. The advice is the same and so is the fix. MySQL also has the spread and the ledger, both unchanged, since neither of them depends on anything PostgreSQL specific. The one difference worth noting is in the sequence section, because MySQL has no sequence object by default: an auto increment column is the equivalent, it has the same no-waiting property, and it has the same gaps for the same reason.

## SQLite

In SQLite the contention question answers itself.

```console runnable
$ cd /home/learner/lab/cc-lab; rm -f cc.db w1.out w2.out; sqlite3 cc.db "create table cc_q (id integer primary key, n int not null); insert into cc_q values (1, 0);"; for W in 1 2; do ( { printf ".timeout 5000\n"; for i in $(seq 1 50); do printf "update cc_q set n = n + 1 where id = 1;\n"; done; } | sqlite3 cc.db > /dev/null 2>&1 ) & done; wait; echo "-- two writers, fifty increments each, with a retry period:"; sqlite3 cc.db "select n from cc_q where id = 1"; echo "-- and the same thing with no retry period at all:"; sqlite3 cc.db "update cc_q set n = 0"; for W in 1 2; do ( { for i in $(seq 1 50); do printf "update cc_q set n = n + 1 where id = 1;\n"; done; } | sqlite3 cc.db > w$W.out 2>&1 ) & done; wait; sqlite3 -separator '|' cc.db "select n < 100 as some_were_lost, n > 0 as some_landed from cc_q where id = 1"; cat w1.out w2.out | grep -q "database is locked" && echo "-- and at least one statement was refused outright"
-- two writers, fifty increments each, with a retry period:
100
-- and the same thing with no retry period at all:
1|1
-- and at least one statement was refused outright
```

One writer at a time, which the module has said in several ways by now, so two writers incrementing a counter are not in a queue for the row but for the whole database. With a retry period they take turns and all hundred increments land. With no retry period the second writer is refused the moment it collides, and the result shows it: some increments landed, not all of them did, and at least one statement came back with the file locked.

So a counter in SQLite is never a contention problem and always a retry problem, and the fix is the one from the row locks lesson, which is to set a busy timeout on every connection and to retry the statement that still fails. Spreading a counter over buckets does nothing here at all, since the lock is the file. The ledger shape still helps, though, for a different reason: an insert is a shorter write than a read followed by an update, so the window in which the file is held is smaller.

## What to take from this

- Write an increment as an increment. A select followed by an update loses writes, silently, at the default isolation level, and no setting prevents it.
- A counter row is a queue as long as the number of writers. The measurement is one holder and writers added one at a time, and the count of waiting sessions goes up by one each time.
- Spreading a counter over buckets divides the queue by the number of buckets. It does not reduce the write volume by one row version, and it turns a lookup into a sum.
- A hot counter is the worst case for row versions. One live row, thousands of dead ones, and a table that grows pages it will not give back. Set a more eager autovacuum on that table by name.
- A sequence is the one counter with no contention, and it pays for it in gaps. Distinct and increasing, never contiguous, never a count of anything.
- The fix that scales furthest is to stop updating. Insert an event per change, roll it up into one row on a schedule, and read the rollup.

```quiz
id: cc-lost-update
question: Two sessions each read a counter and then write the value plus one. Both commit with no error. What is the counter worth more than it was?
options:
  - text: One
    correct: true
  - text: Two
  - text: Zero, because the second write is rejected
  - text: It depends on the isolation level
explain: Both sessions read the same value, both computed the same new value, and the second write overwrote the first. Nothing conflicts and nothing errors, because the server was never asked to add anything - it was told what to store. At the default isolation level this is not an anomaly the server prevents.
```

```quiz
id: cc-increment-form
question: Why can an update written as set n = n + 1 not lose an increment?
options:
  - text: The server reads the current value at the moment it writes, under the row lock it is already holding
    correct: true
  - text: The statement takes a stronger lock than an ordinary update
  - text: The server retries the statement if the value changed
  - text: Arithmetic in a statement is atomic across all rows
explain: The value is read as part of the write, by the session that holds the row lock, so there is no window between reading and writing for anybody else to use. The lock is an ordinary row lock and there is no retry.
```

```quiz
id: cc-queue-length
question: One session holds a counter row in an open transaction, and four more sessions each try to increment it. How many sessions are waiting?
options:
  - text: Four
    correct: true
  - text: One, and the other three fail
  - text: One, because they share the wait
  - text: None, because an increment does not need the row lock
explain: Each of the four wants the same row, so each of them joins the queue. The count of sessions with a non-empty blocking list goes up by one for every writer added.
```

```quiz
id: cc-wait-events
question: Of those four waiting writers, the first is waiting on a transaction identifier and the other three on a tuple lock. What does the tuple lock represent?
options:
  - text: The position in the queue, because only one session may be the next to take the row
    correct: true
  - text: A weaker lock that will be upgraded later
  - text: A lock on the page the row lives in
  - text: A deadlock that has not been detected yet
explain: The first waiter is waiting for the holder's transaction to end. The others are waiting for the writer in front of them, because the right to be next is itself a lock. That is what makes the service order the arrival order.
```

```quiz
id: cc-spread-cost
question: A counter spread over eight buckets takes the same three thousand two hundred increments as a single row. What is the same in both cases?
options:
  - text: The number of row versions written
    correct: true
  - text: The number of sessions waiting
  - text: The cost of reading the total
  - text: The size of the index
explain: The update count in the statistics view is identical, because the same number of updates happened. Spreading removes the queueing, not the writes, so it fixes a contention problem and not a volume problem.
```

```quiz
id: cc-dead-versions
question: After three thousand two hundred updates of one counter row, what does pgstattuple report for that table?
options:
  - text: One live row, dead versions present, and more than one page of storage
    correct: true
  - text: One live row and no dead versions, because updates replace in place
  - text: Three thousand two hundred live rows
  - text: One live row and exactly one page, because the row is tiny
explain: Every update wrote a new version and left the old one behind, so the table grew well past a single page to hold one number. A vacuum removes the dead versions but does not give the pages back.
```

```quiz
id: cc-bucket-choice
question: An application spreads a counter over sixty-four buckets and picks the bucket from the connection identifier. What happens?
options:
  - text: It gets as many buckets as the pool has connections, however many were created
    correct: true
  - text: It gets sixty-four buckets, evenly used
  - text: It gets one bucket, because the identifier is stable
  - text: The buckets drift as connections are recycled, evening out over time
explain: The number of distinct values the expression can produce is the number of buckets in use. A pool of four connections yields four. Hash a key when the counter is really many counters, and choose at random when there is one global number.
```

```quiz
id: cc-sequence-gaps
question: A session takes a number from a sequence inside a transaction and rolls the transaction back. What happens to that number?
options:
  - text: It is gone, and the sequence carries on from where it was
    correct: true
  - text: It is returned to the sequence and given out again
  - text: The rollback fails, because the sequence was changed
  - text: It is reused after the next checkpoint
explain: A sequence is not transactional. Rolling the value back would mean holding a lock for the length of the transaction, which is exactly the contention a sequence exists to avoid. Distinct and increasing, never contiguous.
```

```quiz
id: cc-ledger
question: Eight sessions insert four hundred event rows instead of updating a counter. What does the update count for that table read?
options:
  - text: Zero, so no writer could have been waiting for another
    correct: true
  - text: Four hundred, one per row
  - text: Zero, but the inserts still queue on the last page
  - text: Zero, and the total is therefore free to read
explain: Nobody updated anything, so there is no shared row to wait for. What it costs is the read, which becomes an aggregate over every event, and that is what a rollup row is for.
```

```mistakes
- text: Reading a counter, adding one in the application, and writing the result back.
  fix: Write the arithmetic into the statement. The read-then-write form loses increments with no error at the default isolation level.
- text: Raising the isolation level to fix a lost update on a counter.
  fix: Repeatable read turns it into a serialization failure you must retry, and serializable does the same. Writing the increment as an increment needs no retry at all.
- text: Concluding from a fast counter in testing that there is no contention.
  fix: The queue is invisible until it is long. One holder and writers added one at a time measures it at any traffic level, and the waiting count is the answer.
- text: Spreading a counter over buckets to reduce write volume.
  fix: It writes exactly the same number of row versions. Spreading divides the queue, not the work, so it does nothing for a disk, a replica or a vacuum that is the real limit.
- text: Picking the bucket from the process or connection identifier.
  fix: That gives one bucket per connection in the pool. Hash the key for a per-key counter, or choose at random for a single global one.
- text: Leaving a hot counter table on the default autovacuum settings.
  fix: Set more eager thresholds on that table by name. The table is one row and thousands of dead versions, which is the worst case for the defaults and the best case for a per-table setting.
- text: Expecting a vacuum to shrink a counter table back to one page.
  fix: It removes the dead versions and leaves the pages. Reclaiming the space needs a rewrite of the table, which takes a lock the whole application will notice.
- text: Using a sequence or an identity column to count how many rows there are.
  fix: Every rolled back transaction leaves a gap, and so does every crash. The highest value and the row count are different numbers and always will be.
- text: Reading the total of an event table with an aggregate on every page view.
  fix: That is a scan that grows for ever. Roll the total into one row on a schedule and read the rollup by its key, summing only the events since the rollup if the live number is needed.
- text: Treating a growing InnoDB row lock wait counter as something other than contention.
  fix: It is the cumulative number of times a transaction waited for a row lock. Read it twice and take the difference. A steady climb is an application queueing on rows, and a counter row is the commonest reason.
```

## Practice

Three tasks, each in its own folder with its own tables.

```task
id: xc-a-counter-and-its-queue
title: A counter and the queue behind it
goal: |
  Work in `/home/learner/lab/cc-lab/one`. The table `ct1_t` holds one row, with `id` 1 and `n` zero.

  First show the lost update. Run two sessions that each open a transaction, read `n`, wait, write the
  value one, and commit, so that both read before either writes. Record the counter afterwards in
  `lost.txt`.

  Then set `n` back to zero and run two sessions that each add one to `n` in a single statement.
  Record the counter afterwards in `inc.txt`.

  Finally, measure the queue. Hold the row in an open transaction, start one other session that tries
  to increment it, wait until that session is blocked, and record in `wait.txt` what it is waiting on,
  as `wait_event_type|wait_event`. Then let the holder roll its transaction back, and let the waiter
  finish.
folder: /home/learner/lab/cc-lab/one
setup: |
  mkdir -p /home/learner/lab/cc-lab/one
  rm -f /home/learner/lab/cc-lab/one/*.txt /home/learner/lab/cc-lab/one/release
  psql -q -c "drop table if exists ct1_t" 2>/dev/null
  psql -q -c "create table ct1_t (id int primary key, n bigint not null default 0)" -c "insert into ct1_t values (1, 0)"
hints:
  - 'Two sessions read before either writes if the first sleeps between its select and its update and the second starts a moment later.'
  - 'A holder that keeps a transaction open until a file appears is easier to release than one that sleeps for a fixed time, and naming the sessions through the environment variable psql reads for an application name makes each of them findable.'
  - 'Start the other session only once the holder is confirmed to be sitting in its transaction, or the race may go the other way and the holder will be the one waiting.'
  - 'A session is waiting when its blocking list is not empty, and the two wait columns say what for.'
solution: |
  cd /home/learner/lab/cc-lab/one
  ( { printf "begin;\nselect n from ct1_t where id = 1;\n"; sleep 2; printf "update ct1_t set n = 1 where id = 1;\ncommit;\n"; } | psql -q > /dev/null 2>&1 ) &
  ( { sleep 1; printf "begin;\nselect n from ct1_t where id = 1;\n"; sleep 2; printf "update ct1_t set n = 1 where id = 1;\ncommit;\n"; } | psql -q > /dev/null 2>&1 ) &
  wait
  psql -tAc "select n from ct1_t where id = 1" > lost.txt
  psql -q -c "update ct1_t set n = 0"
  ( psql -q -c "update ct1_t set n = n + 1 where id = 1" > /dev/null 2>&1 ) &
  ( psql -q -c "update ct1_t set n = n + 1 where id = 1" > /dev/null 2>&1 ) &
  wait
  psql -tAc "select n from ct1_t where id = 1" > inc.txt
  rm -f release
  ( { printf "begin;\nupdate ct1_t set n = n + 1 where id = 1;\n"; while [ ! -f release ]; do sleep 0.1; done; printf "rollback;\n"; } | PGAPPNAME=holder psql -q > /dev/null 2>&1 ) &
  for i in $(seq 1 100); do [ "$(psql -tAc "select count(*) from pg_stat_activity where application_name = 'holder' and state = 'idle in transaction'")" = "1" ] && break; sleep 0.1; done
  ( PGAPPNAME=waiter psql -q -c "update ct1_t set n = n + 1 where id = 1" > /dev/null 2>&1 ) &
  for i in $(seq 1 100); do [ "$(psql -tAc "select count(*) from pg_stat_activity where application_name = 'waiter' and cardinality(pg_blocking_pids(pid)) > 0")" = "1" ] && break; sleep 0.1; done
  psql -tA -F'|' -c "select wait_event_type, wait_event from pg_stat_activity where application_name = 'waiter'" > wait.txt
  touch release
  wait
checks:
  - name: The holder's increment rolled back and the waiter's landed
    run: psql -tA -F'|' -c "select count(*) as rows, (select n from ct1_t where id = 1) as n from ct1_t"
    expect: |
      1|3
  - name: Two read-then-write sessions produced one increment
    run: cd /home/learner/lab/cc-lab/one && test -s lost.txt && cat lost.txt
    expect: |
      1
  - name: Two increments written as increments both landed
    run: cd /home/learner/lab/cc-lab/one && test -s inc.txt && cat inc.txt
    expect: |
      2
  - name: The blocked writer was waiting for the holder's transaction
    run: cd /home/learner/lab/cc-lab/one && test -s wait.txt && cat wait.txt
    expect: |
      Lock|transactionid
```

```task
id: xc-spreading-it
title: Spreading it over four buckets
goal: |
  Work in `/home/learner/lab/cc-lab/two`. The table `ct2_t` holds four buckets numbered zero to
  three, each with `n` zero.

  Write a procedure `ct2_bump(times int, which int)` that adds one to the named bucket that many
  times, committing after each increment.

  First show that the buckets do not queue on each other. Hold bucket zero in an open transaction,
  start three sessions that each add one to bucket one, two and three, wait until all three have
  landed, and record in `spread.txt` how many buckets have a one in them and how many sessions are
  waiting, as `finished|waiting`. Let the holder go afterwards.

  Then set every bucket back to zero and run four sessions at the same time, each calling the
  procedure a hundred times on its own bucket.

  Record in `plan.txt` the first line of the plan for reading the total as a sum over the table.
folder: /home/learner/lab/cc-lab/two
setup: |
  mkdir -p /home/learner/lab/cc-lab/two
  rm -f /home/learner/lab/cc-lab/two/*.txt /home/learner/lab/cc-lab/two/release
  psql -q -c "drop table if exists ct2_t" -c "drop procedure if exists ct2_bump(int, int)" 2>/dev/null
  psql -q -c "create table ct2_t (bucket int primary key, n bigint not null default 0)" -c "insert into ct2_t select g, 0 from generate_series(0, 3) g"
hints:
  - 'A procedure body written as a single quoted string needs its inner quotes doubled, and a loop that commits must be a procedure rather than a function.'
  - 'Call a procedure from the shell with the keyword that invokes one, not with a select.'
  - 'The first line of a plan is what head gives you.'
solution: |
  cd /home/learner/lab/cc-lab/two
  psql -q -c "create procedure ct2_bump(times int, which int) language plpgsql as 'begin for i in 1..times loop update ct2_t set n = n + 1 where bucket = which; commit; end loop; end'"
  rm -f release
  ( { printf "begin;\nupdate ct2_t set n = n + 1 where bucket = 0;\n"; while [ ! -f release ]; do sleep 0.1; done; printf "rollback;\n"; } | PGAPPNAME=holder psql -q > /dev/null 2>&1 ) &
  for i in $(seq 1 100); do [ "$(psql -tAc "select count(*) from pg_stat_activity where application_name = 'holder' and state = 'idle in transaction'")" = "1" ] && break; sleep 0.1; done
  for W in 1 2 3; do ( PGAPPNAME=w$W psql -q -c "update ct2_t set n = n + 1 where bucket = $W" > /dev/null 2>&1 ) & done
  for i in $(seq 1 100); do [ "$(psql -tAc "select count(*) from ct2_t where n = 1")" = "3" ] && break; sleep 0.1; done
  psql -tA -F'|' -c "select (select count(*) from ct2_t where n = 1) as finished, (select count(*) from pg_stat_activity where application_name like 'w%' and cardinality(pg_blocking_pids(pid)) > 0) as waiting" > spread.txt
  touch release
  wait
  psql -q -c "update ct2_t set n = 0"
  for B in 0 1 2 3; do ( psql -q -c "call ct2_bump(100, $B)" > /dev/null 2>&1 ) & done
  wait
  psql -q -tAc "explain (costs off) select sum(n) from ct2_t" | head -1 > plan.txt
checks:
  - name: The procedure exists
    run: psql -tAc "select count(*) from pg_proc where proname = 'ct2_bump' and prokind = 'p'"
    expect: |
      1
  - name: Three writers on three other buckets finished with nobody waiting
    run: cd /home/learner/lab/cc-lab/two && test -s spread.txt && cat spread.txt
    expect: |
      3|0
  - name: Four hundred increments landed, a hundred in every bucket
    run: psql -tA -F'|' -c "select sum(n) as total, count(*) as buckets, min(n) = max(n) as even from ct2_t"
    expect: |
      400|4|t
  - name: Reading the total is an aggregate over the table
    run: cd /home/learner/lab/cc-lab/two && test -s plan.txt && cat plan.txt
    expect: |
      Aggregate
```

```task
id: xc-the-ledger-and-the-rollup
title: The ledger and the rollup
goal: |
  Work in `/home/learner/lab/cc-lab/three`. The table `ct3_e` records events, with an identity `id`,
  an `at` timestamp defaulting to the clock, and an integer `delta`. The table `ct3_r` holds a rollup,
  with a text `name` as its primary key and a `total`.

  Write a procedure `ct3_log(times int)` that inserts that many events with a delta of one,
  committing after each insert, and run four sessions at the same time calling it fifty times each.

  Record in `counts.txt` the number of events, their total, and the number of updated row versions the
  events table has taken, as `events|total|updated`.

  Then compute the rollup in one statement that inserts the sum under the name `signups` and updates
  the row if it is already there, returning the name and the total. Record that returned line in
  `roll.txt`.

  Record in `plan.txt` the one line of the rollup read's plan that names the index, by keeping just
  the index scan and the index name from the explain output.
folder: /home/learner/lab/cc-lab/three
setup: |
  mkdir -p /home/learner/lab/cc-lab/three
  rm -f /home/learner/lab/cc-lab/three/*.txt
  psql -q -c "drop table if exists ct3_e" -c "drop table if exists ct3_r" -c "drop procedure if exists ct3_log(int)" 2>/dev/null
  psql -q -c "create table ct3_e (id bigint generated always as identity primary key, at timestamptz not null default clock_timestamp(), delta int not null)" -c "create table ct3_r (name text primary key, total bigint not null)"
  psql -q -c "select pg_stat_reset_single_table_counters('ct3_e'::regclass)" > /dev/null
hints:
  - 'The statistics view reports updated row versions per table in a column whose name begins with the word for tuple.'
  - 'An insert that updates the row when the key is already there is the conflict clause from the writing data module, with the excluded row supplying the new total.'
  - 'Keeping one phrase out of a plan is a job for grep with the switch that prints only the matching part.'
solution: |
  cd /home/learner/lab/cc-lab/three
  psql -q -c "create procedure ct3_log(times int) language plpgsql as 'begin for i in 1..times loop insert into ct3_e (delta) values (1); commit; end loop; end'"
  for B in 1 2 3 4; do ( psql -q -c "call ct3_log(50)" > /dev/null 2>&1 ) & done
  wait
  psql -tA -F'|' -c "select (select count(*) from ct3_e) as events, (select sum(delta) from ct3_e) as total, (select n_tup_upd from pg_stat_user_tables where relname = 'ct3_e') as updated" > counts.txt
  psql -q -tA -F'|' -c "insert into ct3_r (name, total) select 'signups', sum(delta) from ct3_e on conflict (name) do update set total = excluded.total returning name, total" > roll.txt
  psql -q -tAc "explain (costs off) select total from ct3_r where name = 'signups'" | grep -o "Index Scan using ct3_r_pkey" > plan.txt
checks:
  - name: Two hundred events, totalling two hundred, with nothing updated
    run: cd /home/learner/lab/cc-lab/three && test -s counts.txt && cat counts.txt
    expect: |
      200|200|0
  - name: The rollup holds the total under its name
    run: cd /home/learner/lab/cc-lab/three && test -s roll.txt && cat roll.txt
    expect: |
      signups|200
  - name: Reading the rollup is a single index lookup
    run: cd /home/learner/lab/cc-lab/three && test -s plan.txt && cat plan.txt
    expect: |
      Index Scan using ct3_r_pkey
  - name: The rollup is one row and the events are still all there
    run: psql -tA -F'|' -c "select (select count(*) from ct3_r) as rollup_rows, (select count(*) from ct3_e) as events"
    expect: |
      1|200
```
