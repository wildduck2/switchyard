---
id: auto-explain
title: "auto_explain"
summary: "The module has been explaining queries you already suspected. This is the module that catches the ones you do not know about, by logging the plan of every statement slower than a threshold you set. Every setting it has, where the plan ends up, and how to read one back out of the log."
minutes: 45
objectives:
  - Load auto_explain in a session and set its threshold
  - Read a logged plan, with and without the measurements
  - Send a plan to the client instead of the log while you experiment
  - Find the server log and extract one plan entry from it
  - Say what the module costs and how to reduce it with sampling
  - Explain what MySQL and SQLite offer instead
sources:
  - title: "PostgreSQL auto_explain"
    url: https://www.postgresql.org/docs/18/auto-explain.html
  - title: "PostgreSQL error reporting and logging"
    url: https://www.postgresql.org/docs/18/runtime-config-logging.html
resources:
  - kind: reference
    title: "MySQL the slow query log"
    url: https://dev.mysql.com/doc/refman/8.4/en/slow-query-log.html
  - kind: reference
    title: "SQLite command line shell"
    url: https://www.sqlite.org/cli.html
---

Every lesson in this module has explained a query you already had in your hand. In production you do not have it in your hand. Something was slow at four in the morning, the connection is gone, the parameter values are gone, and running EXPLAIN now gives you the plan for the table as it is today rather than the plan that was slow.

auto_explain is the answer. It is a module shipped with the server that runs EXPLAIN on statements as they finish and writes the plan to the log if the statement took longer than a threshold you set. It is the only way to see the plan of a statement that has already happened.

It is one of the supplied modules from [[the-supplied-modules]], it writes to the server log described in [[configuration]], and what you do with the result belongs to [[monitoring]]. This lesson is the module itself.

## The table

A table with a cheap query and an expensive one on it, which is all this lesson needs. There is also a small function on it, for the section on nested statements.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists ae_t" -c "create table ae_t (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into ae_t (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index ae_t_cust on ae_t (cust)" -c 'create or replace function ae_f() returns bigint language plpgsql as $$ begin return (select count(*) from ae_t where cust = 7); end $$' -c "set default_statistics_target = 10000" -c "vacuum (analyze) ae_t" -c "select 'prewarmed ' || (pg_prewarm('ae_t') + pg_prewarm('ae_t_cust')) || ' pages'"
prewarmed 1639 pages
```

## Loading it

auto_explain is a library rather than an extension, so there is no CREATE EXTENSION for it. LOAD pulls it into the session, and its settings appear.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "select name || ' = ' || setting || coalesce(' ' || unit, '') from pg_settings where name like 'auto_explain%' order by name"
auto_explain.log_analyze = off
auto_explain.log_buffers = off
auto_explain.log_format = text
auto_explain.log_level = log
auto_explain.log_min_duration = -1 ms
auto_explain.log_nested_statements = off
auto_explain.log_parameter_max_length = -1 B
auto_explain.log_settings = off
auto_explain.log_timing = on
auto_explain.log_triggers = off
auto_explain.log_verbose = off
auto_explain.log_wal = off
auto_explain.sample_rate = 1
```

Thirteen settings, and the only one that has to change is the first. The threshold is in milliseconds, minus one means log nothing, and zero means log everything.

## The plan in a notice

The module writes to the server log, which is where you want it in production and not where you want it while you are learning what it does. One setting fixes that: the level it logs at can be a client-visible level instead, and a notice arrives in psql.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "select count(*) from ae_t where cust = 7" 2>&1 | sed -E 's/duration: [0-9.]+ ms/duration: D ms/'
NOTICE:  duration: D ms  plan:
Query Text: select count(*) from ae_t where cust = 7
Aggregate  (cost=12.29..12.30 rows=1 width=8)
  ->  Index Only Scan using ae_t_cust on ae_t  (cost=0.29..11.29 rows=400 width=0)
        Index Cond: (cust = 7)
400
```

That is a complete auto_explain entry. The duration, the word plan, the statement text, and the plan exactly as EXPLAIN would print it.

One thing about these blocks before going further: every command in this lesson ends with a sed that replaces the measured duration with the letter D, because that number is different on every run. Everything else in the output is as the server printed it.

## With the measurements

The plan above has estimates and no measurements, because EXPLAIN without ANALYZE is all the module does by default. Two more settings turn it into the measured form from earlier in this module.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "set auto_explain.log_analyze = on" -c "set auto_explain.log_buffers = on" -c "set auto_explain.log_timing = off" -c "select count(*) from ae_t where cust = 7" 2>&1 | sed -E 's/duration: [0-9.]+ ms/duration: D ms/'
NOTICE:  duration: D ms  plan:
Query Text: select count(*) from ae_t where cust = 7
Aggregate  (cost=12.29..12.30 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=3
  ->  Index Only Scan using ae_t_cust on ae_t  (cost=0.29..11.29 rows=400 width=0) (actual rows=400.00 loops=1)
        Index Cond: (cust = 7)
        Heap Fetches: 0
        Index Searches: 1
        Buffers: shared hit=3
400
```

Now there are actual row counts, loop counts and buffer numbers, which is what makes a logged plan worth having. The timing setting is off here on purpose: per-node timing is the expensive part, and without it you still get rows, loops and buffers.

## The threshold

Logging everything is a way to fill a disk. The threshold is the whole point of the module, and here it is between the two queries.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 20" -c "set auto_explain.log_level = notice" -c "select count(*) from ae_t where cust = 7" -c "select count(distinct note) from ae_t" 2>&1 | sed -E 's/duration: [0-9.]+ ms/duration: D ms/'
400
NOTICE:  duration: D ms  plan:
Query Text: select count(distinct note) from ae_t
Aggregate  (cost=25499.14..25499.15 rows=1 width=8)
  ->  Sort  (cost=24499.14..24999.14 rows=200000 width=10)
        Sort Key: note
        ->  Seq Scan on ae_t  (cost=0.00..3470.00 rows=200000 width=10)
200000
```

The cheap query produced its four hundred and was not logged. The expensive one, which sorts two hundred thousand text values, was over twenty milliseconds and was. That is the module doing its job: you set a number that means slow on your system and you get the plans of the statements that crossed it.

## Other formats

The plan can be logged as JSON, XML or YAML instead of text, which matters when something other than a person reads the log.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "set auto_explain.log_format = json" -c "select count(*) from ae_t where cust = 7" 2>&1 | sed -E 's/duration: [0-9.]+ ms/duration: D ms/' | head -14
NOTICE:  duration: D ms  plan:
{
  "Query Text": "select count(*) from ae_t where cust = 7",
  "Plan": {
    "Node Type": "Aggregate",
    "Strategy": "Plain",
    "Partial Mode": "Simple",
    "Parallel Aware": false,
    "Async Capable": false,
    "Startup Cost": 12.29,
    "Total Cost": 12.30,
    "Plan Rows": 1,
    "Plan Width": 8,
    "Disabled": false,
```

The first fourteen lines, because the JSON form of this four-line plan is about forty. That is the trade: a log line a program can parse without guessing, at several times the size. Shippers that index plans want this, and so does anything that stores plans to compare them later.

## Verbose and settings

Two more settings add to the entry rather than changing its shape.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "set auto_explain.log_verbose = on" -c "set auto_explain.log_settings = on" -c "set enable_seqscan = off" -c "select count(*) from ae_t where cust = 7" 2>&1 | sed -E 's/duration: [0-9.]+ ms/duration: D ms/'
NOTICE:  duration: D ms  plan:
Query Text: select count(*) from ae_t where cust = 7
Aggregate  (cost=12.29..12.30 rows=1 width=8)
  Output: count(*)
  ->  Index Only Scan using ae_t_cust on public.ae_t  (cost=0.29..11.29 rows=400 width=0)
        Output: cust
        Index Cond: (ae_t.cust = 7)
Settings: enable_seqscan = 'off'
400
```

Verbose adds the output column lists and the schema-qualified table names, the same as EXPLAIN VERBOSE. The settings line is the more interesting one: it lists any planner setting that is not at its default, which answers the question of whether the plan you are looking at was produced by a session with something unusual set. Here it was, because a switch from the previous lesson was turned off to make the point.

## Parameters

A prepared statement logs its parameter values, which is the thing you most want and cannot reconstruct afterwards.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c 'prepare ap (int) as select count(*) from ae_t where cust = $1' -c 'execute ap (7)' 2>&1 | sed -E 's/duration: [0-9.]+ ms/duration: D ms/'
NOTICE:  duration: D ms  plan:
Query Text: prepare ap (int) as select count(*) from ae_t where cust = $1
Query Parameters: $1 = '7'
Aggregate  (cost=12.29..12.30 rows=1 width=8)
  ->  Index Only Scan using ae_t_cust on ae_t  (cost=0.29..11.29 rows=400 width=0)
        Index Cond: (cust = 7)
400
```

The query text has the parameter in it and the values are on their own line. That line is controlled by the parameter length setting, which truncates values longer than it; minus one, the default, logs them whole. If your parameters carry anything you would rather not have in a log file, set it to zero and the line disappears.

## Nested statements

A query inside a function is not the statement the server was asked to run, so by default it is not logged.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "select ae_f()" 2>&1 | sed -E 's/duration: [0-9.]+ ms/duration: D ms/'
NOTICE:  duration: D ms  plan:
Query Text: select ae_f()
Result  (cost=0.00..0.26 rows=1 width=8)
400
```

One line of plan for a function call that read four hundred rows. The function body is invisible, which is exactly the problem when the slow thing is inside a function.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "set auto_explain.log_nested_statements = on" -c "select ae_f()" 2>&1 | sed -E 's/duration: [0-9.]+ ms/duration: D ms/'
NOTICE:  duration: D ms  plan:
Query Text: (select count(*) from ae_t where cust = 7)
Result  (cost=12.30..12.31 rows=1 width=8)
  InitPlan 1
    ->  Aggregate  (cost=12.29..12.30 rows=1 width=8)
          ->  Index Only Scan using ae_t_cust on ae_t  (cost=0.29..11.29 rows=400 width=0)
                Index Cond: (cust = 7)
NOTICE:  duration: D ms  plan:
Query Text: select ae_f()
Result  (cost=0.00..0.26 rows=1 width=8)
400
```

With nested statements on, the inner query is logged too, with its own duration and its own plan. Two entries for one statement, the inner one first because it finished first.

This is the setting to turn on when the plans you are logging are all one-line calls into functions, and the setting to leave off when the functions are called a million times an hour, because every call is now at least two log entries. The functions themselves are in [[functions-and-procedures]].

## Sampling

On a busy server even a sensible threshold can produce more entries than you want. The sample rate logs a fraction of the sessions rather than all of them.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "set auto_explain.sample_rate = 0" -c "select count(*) from ae_t where cust = 7" 2>&1
400
```

The threshold was zero, the level was a notice, and nothing was logged, because the rate was zero. A rate of one in a hundred on a statement that runs ten thousand times an hour still gives you a hundred plans an hour, which is plenty to find a pattern, at one per cent of the log volume. The rate is decided per session rather than per statement, so a sampled session logs everything over the threshold or nothing at all.

## Where the log actually goes

Everything above went to a notice because the level was changed. At the default level it goes wherever the server sends its log, and that is worth knowing before you start.

```console runnable
$ psql -tAq -c "select name || ' = ' || quote_literal(setting) from pg_settings where name in ('log_destination', 'logging_collector', 'log_directory', 'log_line_prefix', 'log_min_duration_statement') order by name" -c "select 'pg_current_logfile says ' || coalesce(pg_current_logfile(), 'nothing, because the collector is off')"
log_destination = 'stderr'
log_directory = 'log'
log_line_prefix = '%m [%p] %q%u@%d '
log_min_duration_statement = '-1'
logging_collector = 'off'
pg_current_logfile says nothing, because the collector is off
```

Five settings to read. The destination is stderr, so the log is whatever file the server's error output was pointed at when it started. The collector is off, which is why the function that reports the current log file has nothing to say: that function only knows about files the collector itself opened. The directory and the name pattern are what the collector would use if it were on. The prefix is what every line starts with, here a timestamp, a process id, and the user and database when there is one.

The last setting is not part of auto_explain at all and is worth knowing anyway. It logs the duration and text of slow statements without any plan, it needs no module loaded, and on a server where you cannot install anything it is the first thing to turn on.

## Reading one out of the log

Here is the whole point of the module. A statement runs at the default log level, with a comment in it so it can be found again, and then the entry comes back out of the file.

```console runnable
$ psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "select count(*) from ae_t where cust = 7 /* ae-marker */" && sudo grep -a -B 1 -A 3 "ae-marker" /var/log/postgresql/postgresql-18-main.log | tail -n 5 | sed -E 's/^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+ [A-Z]+ \[[0-9]+\]/TIME [PID]/; s/duration: [0-9.]+ ms/duration: D ms/; s/^\t//'
400
TIME [PID] learner@learner LOG:  duration: D ms  plan:
Query Text: select count(*) from ae_t where cust = 7 /* ae-marker */
Aggregate  (cost=12.29..12.30 rows=1 width=8)
  ->  Index Only Scan using ae_t_cust on ae_t  (cost=0.29..11.29 rows=400 width=0)
        Index Cond: (cust = 7)
```

The first line is the log line proper, with the timestamp and process id replaced so this page stays the same on every run, and the user and database that ran it. The four lines after it are the entry's own, indented with a tab in the file and stripped here. The grep finds the comment, the lines around it are the rest of the entry, and the last match is the most recent run.

That is the loop you will actually use on a live system: find the slow statement in the log, read its plan, and if the plan is not enough, take the statement text and the parameter values and explain it by hand with everything this module has taught you.

## How you turn it on for real

LOAD works for one session, which is no use for catching something at four in the morning. The library has to be loaded by every session that might log, and there are two settings for that.

```console runnable
$ psql -tAq -c "select count(*) || ' auto_explain settings in a session that did not load it' from pg_settings where name like 'auto_explain%'" && psql -tAq -c "alter database learner set session_preload_libraries = 'auto_explain'" && psql -tAq -c "select count(*) || ' auto_explain settings with no LOAD at all' from pg_settings where name like 'auto_explain%'" && psql -tAq -c "alter database learner reset session_preload_libraries"
0 auto_explain settings in a session that did not load it
13 auto_explain settings with no LOAD at all
```

A session that did not load it has no auto_explain settings at all; set the library on the database and a new session has all thirteen without a LOAD. The same setting exists per role and per server, and a related one loads libraries into the postmaster before any session starts, which is required for modules that need shared memory and is not required for this one.

So the production shape is the library in the session preload list, the threshold set to something that means slow on your system, the analyze and buffers settings on, timing off, and a sample rate if the volume is too high. Set the threshold per database or per role rather than server wide if only part of the workload is interesting.

## What it costs

Nothing measurable with the defaults, because an unlogged statement pays only a comparison against the threshold.

With the analyze setting on, every statement is instrumented whether or not it ends up logged, and that is a real cost: the server has to count rows at every node for all of them. Turning the timing setting off removes most of it, because reading the clock twice per node is the expensive half. The documented advice is to measure it on your own workload, and the sample rate is there for when you have.

## MySQL

MySQL has no equivalent. There is no way to log a plan, and the nearest thing is the slow query log, which records that a statement was slow and leaves the plan to you.

```console runnable
$ mysql learner -N -B -e "drop table if exists ae_m; create table ae_m (id int primary key, cust int not null, amount int not null, note varchar(40) not null, key ae_m_cust (cust)) engine = innodb; set session cte_max_recursion_depth = 200000; insert into ae_m (id, cust, amount, note) with recursive s (g) as (select 1 union all select g + 1 from s where g < 200000) select g, ((g * 7919) % 500) + 1, (g % 1000) + 1, concat('row ', g) from s; analyze table ae_m"
learner.ae_m	analyze	status	OK
```

```console runnable
$ mysql learner -N -B -e "show variables like 'slow_query_log'; show variables like 'slow_query_log_file'; show variables like 'long_query_time'; show variables like 'log_output'"
slow_query_log	OFF
slow_query_log_file	/var/lib/mysql/node1-slow.log
long_query_time	10.000000
log_output	FILE
```

Off by default, with a ten second threshold and a file as the destination. Those are the three settings that matter, and unlike the PostgreSQL threshold this one is in seconds and can be fractional.

Turning it on with a threshold of zero logs everything, and the destination can be a table instead of a file, which makes it readable with SQL.

```console runnable
$ mysql learner -N -B -e "set global log_output = 'TABLE'; set global slow_query_log = on; truncate table mysql.slow_log; set session long_query_time = 0; select count(*) from ae_m where cust = 7; select count(distinct note) from ae_m"
400
200000
```

```console runnable
$ mysql learner -N -B -e "select concat(rows_sent, ' rows sent, ', rows_examined, ' examined, in ', db, ': ', sql_text) from mysql.slow_log where sql_text like 'select%' order by start_time"
1 rows sent, 400 examined, in learner: select count(*) from ae_m where cust = 7
1 rows sent, 200000 examined, in learner: select count(distinct note) from ae_m
```

Rows sent and rows examined per statement, which is MySQL's own version of the estimate against the measurement: a statement that examined two hundred thousand rows to send one is a statement worth explaining. What you do not get is a plan, so the next step is always to take the text and run EXPLAIN ANALYZE on it yourself.

Putting it back as it was, since both of those are server-wide settings rather than session ones.

```console runnable
$ mysql learner -N -B -e "set global slow_query_log = off; set global log_output = 'FILE'; show variables like 'slow_query_log'; show variables like 'log_output'"
slow_query_log	OFF
log_output	FILE
```

## SQLite

SQLite has no log and no threshold, because there is no server to log anything. What it has is a switch in the command line shell that prints the plan of every statement before running it, which is the same idea for a session you are sitting in front of.

```console runnable
$ sqlite3 ae.db "drop table if exists ae_s" "create table ae_s (id integer primary key, cust int not null, amount int not null, note text not null)" "insert into ae_s (id, cust, amount, note) with recursive s (g) as (select 1 union all select g + 1 from s where g < 200000) select g, ((g * 7919) % 500) + 1, (g % 1000) + 1, 'row ' || g from s" "create index ae_s_cust on ae_s (cust)" "analyze" "select 'rows ' || count(*) || ', and sqlite_stat1 has ' || (select count(*) from sqlite_stat1) || ' row' from ae_s"
rows 200000, and sqlite_stat1 has 1 row
```

```console runnable
$ sqlite3 ae.db ".eqp on" "select count(*) from ae_s where cust = 7" "select count(distinct note) from ae_s"
QUERY PLAN
`--SEARCH ae_s USING COVERING INDEX ae_s_cust (cust=?)
400
QUERY PLAN
|--USE TEMP B-TREE FOR count(DISTINCT)
`--SCAN ae_s
200000
```

Two statements, two plans, printed without being asked. The first is a search on the covering index and the second scans the table and builds a temporary B-tree for the distinct count, which the lesson on sorts and aggregates explained.

There is a fuller form of the same switch that prints the bytecode under the plan, and an application that wants this at runtime registers a trace callback rather than setting anything.

## What to take from this

auto_explain is how you see the plan of a statement that has already run. Nothing else does that.

It is a library, not an extension, so LOAD in a session and a session preload setting in production, not CREATE EXTENSION.

The threshold is in milliseconds, minus one logs nothing and zero logs everything.

The log level can be set to a client-visible one, which sends the plan to your session instead of the log and is the right way to learn what the settings do.

The analyze and buffers settings are what make a logged plan worth having, and the timing setting is the expensive one to leave on.

A prepared statement logs its parameter values, which is the thing you cannot reconstruct afterwards. The parameter length setting truncates them, and zero removes the line.

Nested statements are off by default, so a slow query inside a function is invisible until you turn them on.

The sample rate is per session and is how you keep the volume down on a busy server.

At the default level the plan goes to the server log, so find out where that is first. The log line prefix tells you how to read the entry, the body is indented, and a comment in the statement makes it findable.

MySQL cannot log a plan at all. Its slow query log gives you the statement, the rows sent and the rows examined, and can write to a table you can query. SQLite has a shell switch that prints every plan as it goes.

```quiz
id: ae-q1
question: Why can auto_explain answer a question that running EXPLAIN by hand cannot?
options:
  - text: It explains statements as they finish, so you get the plan of a statement that has already run
    correct: true
  - text: It is more accurate than EXPLAIN because it runs inside the server
    why: It is EXPLAIN. The same code produces the same plan. What differs is when it runs.
  - text: It keeps a history of every plan the server has ever used
    why: It writes to the log and keeps nothing itself. Any history is whatever your log retention gives you.
  - text: It can explain a statement without executing it
    why: That is plain EXPLAIN. auto_explain only sees statements that executed.
explain: EXPLAIN by hand gives you the plan for the table as it is now, with values you chose. auto_explain gives you the plan that was actually used, with the values that were actually passed.
```
```quiz
id: ae-q2
question: You have loaded auto_explain in a session and changed nothing else. You run a query that takes two seconds. What is logged?
options:
  - text: Nothing, because the default threshold logs nothing at all
    correct: true
  - text: The plan, because two seconds is slow by any measure
    why: The module has no opinion about what slow means. The threshold starts at minus one, which logs nothing.
  - text: The plan with its measurements, because loading the module turns everything on
    why: Loading only makes the settings exist. Every one of them is at a default that does nothing.
  - text: A warning that the threshold has not been set
    why: There is no such warning. A module that logs nothing is a perfectly normal configuration.
explain: The threshold defaults to minus one, which means log nothing. Loading the module is step one of two, and setting the threshold is step two.
```
```quiz
id: ae-q3
question: What does setting auto_explain.log_level to notice do?
options:
  - text: It sends the plan to the client session instead of the server log
    correct: true
  - text: It only logs plans for statements that produced a notice
    why: The setting is the level the entry is written at, not a filter on what gets logged.
  - text: It reduces the amount of detail in the logged plan
    why: The detail is controlled by the analyze, buffers, verbose and format settings. The level only changes where the entry goes.
  - text: It logs the plan twice, once to the client and once to the log
    why: One entry, at one level. A notice goes to the client and not to the log.
explain: A notice is a client-visible level, so psql prints it. This is the setting that makes the module usable while you are learning it, and the setting you leave alone in production.
```
```quiz
id: ae-q4
question: Which auto_explain setting is the one the documentation warns can cost real time on a busy server?
options:
  - text: log_timing, because per-node timing reads the clock twice for every node
    correct: true
  - text: log_min_duration, because every statement is compared against it
    why: A comparison against a number is free. That is why an unlogged statement costs nothing measurable.
  - text: log_format, because JSON is larger than text
    why: The format only affects statements that are actually logged, and only the size of the entry.
  - text: log_nested_statements, because it logs more entries
    why: It does log more entries, but the cost is log volume rather than instrumentation of every statement.
explain: The analyze setting instruments every statement whether or not it is logged, and the timing part of that instrumentation is the expensive half. Turning timing off keeps rows, loops and buffers.
```
```quiz
id: ae-q5
question: A slow query lives inside a plpgsql function. Your logged entry shows one line of plan for the function call and nothing else. What is wrong?
options:
  - text: log_nested_statements is off, which is the default
    correct: true
  - text: The function is too fast to be logged
    why: The function call was logged, which means it crossed the threshold. The inner query is missing for a different reason.
  - text: plpgsql functions do not have plans
    why: Every query inside a function is planned. It is simply not the statement the server was asked to run.
  - text: log_verbose needs to be on to see inside a function
    why: Verbose adds output columns and schema names to a plan. It does not add plans.
explain: Only top-level statements are logged by default. The inner query is a nested statement, and turning that setting on gives it its own entry with its own duration.
```
```quiz
id: ae-q6
question: What does auto_explain.sample_rate control?
options:
  - text: The fraction of sessions whose statements are considered for logging
    correct: true
  - text: The fraction of rows the module samples when it measures a plan
    why: Nothing is sampled when a plan is measured. ANALYZE counts every row at every node.
  - text: The fraction of statements in a session that are logged
    why: The decision is made per session rather than per statement, so a chosen session logs everything over the threshold.
  - text: How often the module writes its buffered entries to the log
    why: There is no buffering. An entry is written when the statement finishes.
explain: It is a per-session decision, which is how you cut log volume on a busy server without changing the threshold. A sampled session logs all of its slow statements or none of them.
```
```quiz
id: ae-q7
question: Which of these makes auto_explain available to a session that did not run LOAD?
options:
  - text: Setting session_preload_libraries to include it, on the database, the role or the server
    correct: true
  - text: Running CREATE EXTENSION auto_explain
    why: It is a library rather than an extension. There is no extension to create.
  - text: Granting the pg_read_all_stats role to the user
    why: That role is about reading statistics views. It has nothing to do with loading a library.
  - text: Setting auto_explain.log_min_duration on the database
    why: Setting a parameter of a library that is not loaded fails, because the parameter does not exist yet.
explain: A preload setting loads the library into every new session that it applies to, which is how the module catches something at four in the morning. The LOAD form is for one session you are sitting in front of.
```
```quiz
id: ae-q8
question: At the default log level, where does a logged plan end up on a server whose logging collector is off?
options:
  - text: In whatever file the server's standard error was pointed at when it started
    correct: true
  - text: In the file that pg_current_logfile reports
    why: That function only knows about files the collector opened. With the collector off it reports nothing.
  - text: In a table in the pg_catalog schema
    why: PostgreSQL has no log table. That is the MySQL slow query log with its table destination.
  - text: Nowhere, because the collector has to be on for anything to be logged
    why: The server logs to standard error whether or not the collector is on. The collector only manages the files itself.
explain: The destination setting says stderr, and with the collector off that is inherited from whatever started the server. Find out where that goes before you rely on the module.
```
```quiz
id: ae-q9
question: What is the nearest thing MySQL offers to auto_explain?
options:
  - text: The slow query log, which records the statement and its row counts but no plan
    correct: true
  - text: EXPLAIN FOR CONNECTION, which gives the plan of a statement that has finished
    why: That form explains a statement that is still running on another connection, not one that has finished.
  - text: The performance schema statement digest tables, which store the plan per digest
    why: Those tables store counts and timings per statement shape. There is no plan in them.
  - text: There is no equivalent of any kind
    why: There is no plan logging, but the slow query log is a real and useful part of the answer.
explain: MySQL logs that a statement was slow, with rows sent and rows examined, and leaves the plan to you. The destination can be a table, which makes it readable with SQL, and the threshold is in seconds rather than milliseconds.
```

```mistakes
- claim: auto_explain is an extension, so CREATE EXTENSION turns it on.
  reality: It is a library. LOAD for one session, or a preload setting for every session. There is no extension to create.
- claim: Loading the module starts logging plans.
  reality: The threshold defaults to minus one, which logs nothing. Loading and setting the threshold are two separate steps.
- claim: A logged plan has the measurements on it.
  reality: Not unless log_analyze is on. By default it is plain EXPLAIN output, with estimates and no row counts.
- claim: Leaving log_timing on is harmless because only slow statements are logged.
  reality: The analyze setting instruments every statement, logged or not, and the timing part is the expensive half. Turn it off and keep rows, loops and buffers.
- claim: A slow query inside a function will appear in the log.
  reality: Only the function call appears, as one line of plan, until log_nested_statements is on.
- claim: The parameter values of a prepared statement are not recoverable from the log.
  reality: They are on their own line in the entry, unless log_parameter_max_length has truncated or removed them.
- claim: Setting log_level to notice is how you configure the module in production.
  reality: It sends the plan to the client instead of the log, which is a learning and debugging setting. In production you leave the level alone.
- claim: A sample rate of one tenth logs one in ten slow statements.
  reality: It chooses one session in ten. A chosen session logs every statement over the threshold and the others log none.
- claim: pg_current_logfile tells you where the log is.
  reality: Only when the logging collector is on. With the collector off the log is wherever the server's standard error was pointed, and that function has nothing to say.
- claim: MySQL can log a plan the way auto_explain does.
  reality: It cannot. The slow query log gives you the statement text with rows sent and rows examined, and you explain it yourself afterwards.
```

## Practice

```task
id: ae-the-first-plan
title: The first plan
folder: /home/learner/lab/ae-lab/one
goal: |
  Get auto_explain to hand you a plan.

  Create a table xa_a with 200000 rows and four columns, an identity primary key, a cust column holding the row number times 7919 modulo 500 plus one, an amount column holding the row number modulo 1000 plus one, and a note column holding the word row and the row number. Set parallel_workers to 0, switch autovacuum off on the table, index the cust column, collect statistics with a target of 10000, and prewarm the table and the index.

  In one session, load auto_explain, set its threshold to 0 and its log level to notice, and run a count of the rows where cust is 7, keeping the standard error of that command.

  From what the module printed, write the notice's first line to header.txt with the measured duration replaced by the single letter D, the query text line to query.txt as it stands, the scan node's name without the index or table name to node.txt, and the scan node's total cost to cost.txt.
setup: |
  rm -f header.txt query.txt node.txt cost.txt
hints:
  - A notice goes to standard error, so redirect that to a file and leave standard output alone.
  - The duration is the only part of the output that changes between runs, which is why the check wants it replaced.
checks:
  - name: the first line of the entry
    run: cd /home/learner/lab/ae-lab/one && test -s header.txt && cat header.txt
    expect: |
      NOTICE:  duration: D ms  plan:
  - name: the statement it was logged for
    run: cd /home/learner/lab/ae-lab/one && test -s query.txt && cat query.txt
    expect: |
      Query Text: select count(*) from xa_a where cust = 7
  - name: the scan the plan used
    run: cd /home/learner/lab/ae-lab/one && test -s node.txt && cat node.txt
    expect: |
      Index Only Scan
  - name: and what it cost
    run: cd /home/learner/lab/ae-lab/one && test -s cost.txt && cat cost.txt
    expect: |
      11.29
solution: |
  cd /home/learner/lab/ae-lab/one
  rm -f header.txt query.txt node.txt cost.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_a" -c "create table xa_a (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xa_a (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index xa_a_cust on xa_a (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xa_a" -c "select pg_prewarm('xa_a'), pg_prewarm('xa_a_cust')" > /dev/null
  psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "select count(*) from xa_a where cust = 7" > /dev/null 2> notice.txt
  grep "^NOTICE" notice.txt | sed -E 's/duration: [0-9.]+ ms/duration: D ms/' > header.txt
  grep "^Query Text" notice.txt > query.txt
  grep "Index Only Scan" notice.txt | sed -E 's/^ *-> +//; s/ using .*//' > node.txt
  grep "Index Only Scan" notice.txt | sed -E 's/.*\.\.([0-9.]+) rows.*/\1/' > cost.txt
```

```task
id: ae-the-threshold
title: The threshold
folder: /home/learner/lab/ae-lab/two
goal: |
  Prove the threshold decides which statements are logged.

  Create a table xa_b with 200000 rows and four columns, an identity primary key, a cust column holding the row number times 7919 modulo 500 plus one, an amount column holding the row number modulo 1000 plus one, and a note column holding the word row and the row number. Set parallel_workers to 0, switch autovacuum off on the table, index the cust column, collect statistics with a target of 10000, and prewarm the table and the index.

  Three times over, in three separate sessions, load auto_explain with its log level set to notice, run a count of the rows where cust is 7 followed by a count of the distinct values of note, and keep the standard error. Use a threshold of 20 the first time, minus one the second, and 0 the third.

  Write the number of plans logged at a threshold of 20 to count-20.txt, the statement text of the one that was logged, without the words Query Text, to logged.txt, the number logged at minus one to count-off.txt, and the number logged at 0 to count-all.txt.
setup: |
  rm -f count-20.txt logged.txt count-off.txt count-all.txt
hints:
  - Counting the lines that begin with the word NOTICE counts the entries, because the rest of an entry is indented or plain.
  - The counting command reports a count of zero even when it finds nothing, which is what the second file wants.
checks:
  - name: one of the two was slow enough
    run: cd /home/learner/lab/ae-lab/two && test -s count-20.txt && cat count-20.txt
    expect: |
      1
  - name: and it was the expensive one
    run: cd /home/learner/lab/ae-lab/two && test -s logged.txt && cat logged.txt
    expect: |
      select count(distinct note) from xa_b
  - name: minus one logs nothing
    run: cd /home/learner/lab/ae-lab/two && test -s count-off.txt && cat count-off.txt
    expect: |
      0
  - name: and zero logs both
    run: cd /home/learner/lab/ae-lab/two && test -s count-all.txt && cat count-all.txt
    expect: |
      2
solution: |
  cd /home/learner/lab/ae-lab/two
  rm -f count-20.txt logged.txt count-off.txt count-all.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_b" -c "create table xa_b (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xa_b (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index xa_b_cust on xa_b (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xa_b" -c "select pg_prewarm('xa_b'), pg_prewarm('xa_b_cust')" > /dev/null
  psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 20" -c "set auto_explain.log_level = notice" -c "select count(*) from xa_b where cust = 7" -c "select count(distinct note) from xa_b" > /dev/null 2> at20.txt
  psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = -1" -c "set auto_explain.log_level = notice" -c "select count(*) from xa_b where cust = 7" -c "select count(distinct note) from xa_b" > /dev/null 2> atoff.txt
  psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_level = notice" -c "select count(*) from xa_b where cust = 7" -c "select count(distinct note) from xa_b" > /dev/null 2> at0.txt
  grep -c "^NOTICE" at20.txt > count-20.txt
  grep "^Query Text" at20.txt | sed 's/^Query Text: //' > logged.txt
  grep -c "^NOTICE" atoff.txt > count-off.txt
  grep -c "^NOTICE" at0.txt > count-all.txt
```

```task
id: ae-read-it-from-the-log
title: Read it from the log
folder: /home/learner/lab/ae-lab/three
goal: |
  Take a plan back out of the server log.

  Create a table xa_c with 200000 rows and four columns, an identity primary key, a cust column holding the row number times 7919 modulo 500 plus one, an amount column holding the row number modulo 1000 plus one, and a note column holding the word row and the row number. Set parallel_workers to 0, switch autovacuum off on the table, index the cust column, collect statistics with a target of 10000, and prewarm the table and the index.

  Load auto_explain, leave its log level alone, set its threshold to 0, and run a count of the rows where cust is 7 with the comment xa-marker in the statement.

  Then find that entry in the server log at /var/log/postgresql/postgresql-18-main.log, which takes sudo, and keep the four lines of the entry body with their leading tab stripped in entry.txt. If the statement has been run before, keep the last entry rather than the first.

  From entry.txt, write the query text line to query.txt, the scan node's name without the index or table name to node.txt, the index condition without the words Index Cond to cond.txt, and the number of lines in the entry body to lines.txt.
setup: |
  rm -f entry.txt query.txt node.txt cond.txt lines.txt
hints:
  - The log file holds some bytes that make grep call it binary, so tell grep to treat it as text.
  - The matching line is the query text line, so the three lines after it are the plan.
checks:
  - name: the statement came back out of the log
    run: cd /home/learner/lab/ae-lab/three && test -s query.txt && cat query.txt
    expect: |
      Query Text: select count(*) from xa_c where cust = 7 /* xa-marker */
  - name: and so did its plan
    run: cd /home/learner/lab/ae-lab/three && test -s node.txt && cat node.txt
    expect: |
      Index Only Scan
  - name: with the condition on it
    run: cd /home/learner/lab/ae-lab/three && test -s cond.txt && cat cond.txt
    expect: |
      (cust = 7)
  - name: four lines of entry body
    run: cd /home/learner/lab/ae-lab/three && test -s lines.txt && cat lines.txt
    expect: |
      4
solution: |
  cd /home/learner/lab/ae-lab/three
  rm -f entry.txt query.txt node.txt cond.txt lines.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xa_c" -c "create table xa_c (id bigint generated always as identity primary key, cust int not null, amount int not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xa_c (cust, amount, note) select ((g * 7919) % 500) + 1, (g % 1000) + 1, 'row ' || g from generate_series(1, 200000) g" -c "create index xa_c_cust on xa_c (cust)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xa_c" -c "select pg_prewarm('xa_c'), pg_prewarm('xa_c_cust')" > /dev/null
  psql -tAq -c "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "select count(*) from xa_c where cust = 7 /* xa-marker */" > /dev/null
  sudo grep -a -A 3 "xa-marker" /var/log/postgresql/postgresql-18-main.log | tail -n 4 | sed 's/^\t//' > entry.txt
  grep "Query Text" entry.txt > query.txt
  grep "Index Only Scan" entry.txt | sed -E 's/^ *-> +//; s/ using .*//' > node.txt
  grep "Index Cond" entry.txt | sed 's/^ *Index Cond: //' > cond.txt
  grep -c '' entry.txt > lines.txt
```
