---
id: the-diagnostic-modules
title: "The diagnostic modules"
summary: "Load auto_explain into a session and read the plan it writes to the log, give pg_stat_statements the preloaded library it needs by starting a cluster of your own, and read records out of the write ahead log with pg_walinspect."
minutes: 46
objectives:
  - "Load a library into one session and say which of the three preload settings a module needs, and why"
  - "Capture a plan with auto_explain and read the entry it writes to the server log"
  - "Start a cluster with pg_stat_statements preloaded and read what the view records"
  - "Read records, blocks and a summary out of the write ahead log with pg_walinspect"
---

The previous three lessons installed modules that answer a question you asked. This one is about the three that answer a question you did not ask, because they are watching while something else runs. auto_explain writes the plan of every statement that took longer than you said you cared about. pg_stat_statements keeps one row per statement shape with the counts and the time behind it. pg_walinspect reads back the write ahead log the server has already written, record by record.

They are the group that costs something while nothing is wrong, which is why none of them is on by default, and they are also the group that cannot be turned on by a single install statement. One of the three is not an extension at all. Another installs cleanly and then refuses to work until the server is restarted. The third is an ordinary extension that works the moment it is installed, and is the one of the three that is restricted hardest. Three modules, three different answers to the question of what it takes to switch a module on, and that is most of what this lesson is about.

The lab is the course database beside the course MySQL and a SQLite file. One cluster of your own is started on a port of its own along the way, because there is no other honest way to see what a preloaded library does, and it is stopped and removed before the end.

## Three modules, and one that is not a module you install

The catalogue of what is on the shelf knows two of the three.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select name, default_version, installed_version is not null as installed, comment from pg_available_extensions where name in ('auto_explain', 'pg_stat_statements', 'pg_walinspect') order by 1"
pg_stat_statements|1.12|f|track planning and execution statistics of all SQL statements executed
pg_walinspect|1.1|f|functions to inspect contents of PostgreSQL Write-Ahead Log
```

auto_explain is not in the answer, and it is not a typing mistake. Both rows carry a version and a comment and the installed column says no for each, which is the reading from the module on [[extensions]] applied to this group. The versions each module ships are worth a look next, because the two numbers differ by a lot.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select name, count(*) as installable_versions, count(*) filter (where trusted) as trusted, count(*) filter (where superuser) as superuser from pg_available_extension_versions where name in ('pg_stat_statements', 'pg_walinspect') group by 1 order by 1"
pg_stat_statements|9|0|9
pg_walinspect|2|0|2
```

Nine installable versions of one and two of the other, none of them trusted, every one of them wanting a superuser. Nine versions is nine rounds of changes somebody wrote an upgrade script for, which is what you would expect of a module everybody runs, and two is what you would expect of one added recently.

The reason auto_explain is missing is on disk rather than in the catalogue.

```console runnable
$ for M in auto_explain pg_stat_statements pg_walinspect; do printf '%s library=%s control=%s\n' "$M" "$(test -f /usr/lib/postgresql/18/lib/$M.so && echo yes || echo no)" "$(test -f /usr/share/postgresql/18/extension/$M.control && echo yes || echo no)"; done
auto_explain library=yes control=no
pg_stat_statements library=yes control=yes
pg_walinspect library=yes control=yes
```

All three have a library. Only two have a control file. The control file is what the install statement reads, so a module with none cannot be installed, and asking anyway produces an error with no detail line because there is nothing to describe.

```console runnable
$ psql -w -X -d learner -c "create extension auto_explain" 2>&1 | head -4
ERROR:  extension "auto_explain" is not available
HINT:  The extension must first be installed on the system where PostgreSQL is running.
```

The server is not saying there is no such module. It is saying it looked for a control file under that name and found none, which is the same message you would get for a name nobody has ever shipped. What auto_explain has instead of a control file is the only thing it needs, which is a library, because it creates no functions and no types and no views. There is nothing for an install statement to do. The way to use it is to get the library loaded into a backend and set the settings it registers, and that is the whole interface.

## The three ways to get a library loaded

Three settings load libraries, and the differences between them are the whole reason this lesson has a cluster of its own in it.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select name, setting = '' as empty, context from pg_settings where name in ('shared_preload_libraries', 'session_preload_libraries', 'local_preload_libraries') order by 1"
local_preload_libraries|t|user
session_preload_libraries|t|superuser
shared_preload_libraries|t|postmaster
```

All three are empty here, which is the default. The contexts are the interesting column. The first can be set by any role in their own session, which is why it is the one with a name saying local. The second needs a superuser and takes effect for sessions that start after it is set. The third says postmaster, and a setting with that context cannot be changed by any statement at all. It is read once when the server starts, and the libraries it names are loaded into the postmaster before the first backend exists.

That last one is not an inconvenience somebody failed to remove. A module that allocates shared memory has to do it before the shared memory segment is carved up, and a module that registers a background worker has to do it before the postmaster starts forking them. If a module needs either of those things, there is no mechanism that could let a running server pick it up, and the setting's context is the server telling you so in advance.

There is a fourth way, which is the bare load statement from the lesson on [[extensions]], taking a file name and mapping the library into the backend you are sitting in. It is the right tool for the module that needs neither shared memory nor a worker, and auto_explain is that module.

## Thirteen settings that arrive with a library

Before anything is loaded, the settings do not exist.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'"
0
```

Not zero rows because the module is off. Zero rows because nothing has registered them. A setting exists when the code that defines it has been loaded, and until then the server has never heard the name. Loading the library in this session changes that.

```console runnable
$ psql -w -X -d learner -q -tAc "load 'auto_explain'" -c "select count(*) from pg_settings where name like 'auto_explain.%'"
13
```

Thirteen settings appeared, and they appeared in this backend only. That is the whole of what the load statement did, since the module has no functions to create and no catalogue to write to. Here they all are.

```console runnable
$ psql -w -X -d learner -q -tA -F '|' -c "load 'auto_explain'" -c "select name, setting, context, vartype from pg_settings where name like 'auto_explain.%' order by name"
auto_explain.log_analyze|off|superuser|bool
auto_explain.log_buffers|off|superuser|bool
auto_explain.log_format|text|superuser|enum
auto_explain.log_level|log|superuser|enum
auto_explain.log_min_duration|-1|superuser|integer
auto_explain.log_nested_statements|off|superuser|bool
auto_explain.log_parameter_max_length|-1|superuser|integer
auto_explain.log_settings|off|superuser|bool
auto_explain.log_timing|on|superuser|bool
auto_explain.log_triggers|off|superuser|bool
auto_explain.log_verbose|off|superuser|bool
auto_explain.log_wal|off|superuser|bool
auto_explain.sample_rate|1|superuser|real
```

Every one of them is a superuser setting, so an ordinary role cannot turn plan logging on for themselves even in a session where the library is somehow loaded. The defaults are worth reading as a group, because they say the module does nothing at all. log_min_duration is minus one, which means never log, and the twelve settings beside it only describe what an entry would contain if one were ever written. Loading the library is therefore free in the sense that matters, and the decision to spend something is a separate one you make by setting that number.

The next session proves the first point again.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'"
0
```

Zero, in a brand new backend, with the library gone with the one that loaded it. That is what makes the bare load statement the right way to try a module out and the wrong way to deploy one. For every session to have it, the name goes in session_preload_libraries and a superuser sets it, or it goes in the configuration file, and either way the sessions that already exist are unaffected.

## Where the entries go

An entry has to be written somewhere, and on this machine that somewhere takes a little finding.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select current_setting('log_destination'), current_setting('logging_collector'), coalesce(pg_current_logfile(), 'nothing')"
stderr|off|nothing
```

The destination is the standard error stream, the collector that would manage a log directory for the server is off, and the function that reports the current log file has nothing to report, because with the collector off the server does not own a log file at all. Its standard error goes wherever the thing that started it sent it, which here is a file the service manager keeps.

```console runnable
$ stat -c '%a %U:%G %n' /var/log/postgresql/postgresql-18-main.log
640 postgres:adm /var/log/postgresql/postgresql-18-main.log
```

Mode six four zero, owned by the postgres account and readable by the adm group. The learner account is in neither.

```console runnable
$ test -r /var/log/postgresql/postgresql-18-main.log && echo readable || echo not_readable
not_readable
```

Not readable, which is correct and is the reason every reading of the log below goes through sudo. On a machine you administer this is the normal arrangement, and the practical consequence is that turning auto_explain on is only half the job, because somebody has to be able to read what it writes.

## A table to watch

Two hundred rows with a primary key, analyzed so the plans below are the ones the planner really picks.

```console runnable
$ psql -w -X -q -d learner -c "drop table if exists dg_t" -c "create table dg_t (id int primary key, tag text not null)" -c "insert into dg_t select i, 'tag' || i from generate_series(1, 200) i" -c "vacuum analyze dg_t"
NOTICE:  table "dg_t" does not exist, skipping
```

## The module loaded and doing nothing

Loading the library and running a statement, counting the lines the log gained as a difference between two readings taken a moment apart.

```console runnable
$ B=$(sudo grep -ac . /var/log/postgresql/postgresql-18-main.log); psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "select count(*) from dg_t where id = 5" > /dev/null; A=$(sudo grep -ac . /var/log/postgresql/postgresql-18-main.log); echo "lines added $((A - B))"
lines added 0
```

Nothing. The library is in the backend, the thirteen settings are registered, the statement ran, and the log did not grow, because log_min_duration is still minus one. This is the reading to take before believing that a module with a log in its name is going to be expensive. The cost of having it loaded is one library's worth of memory and a branch per statement.

## One plan in the log

The same thing again with the one setting that turns it on.

```console runnable
$ B=$(sudo grep -ac . /var/log/postgresql/postgresql-18-main.log); psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "select count(*) from dg_t where id = 7 /* dgm1 */" > /dev/null; A=$(sudo grep -ac . /var/log/postgresql/postgresql-18-main.log); echo "lines added $((A - B))"
lines added 5
```

Five lines. One is the module's own header and four are the plan.

```console runnable
$ sudo grep -a -B 1 -A 3 "dgm1" /var/log/postgresql/postgresql-18-main.log | tail -n 5 | sed -E 's/^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+ [A-Z]+ \[[0-9]+\]/TIME [PID]/; s/duration: [0-9.]+ ms/duration: D ms/; s/^\t//'
TIME [PID] learner@learner LOG:  duration: D ms  plan:
Query Text: select count(*) from dg_t where id = 7 /* dgm1 */
Aggregate  (cost=4.17..4.17 rows=1 width=8)
  ->  Index Only Scan using dg_t_pkey on dg_t  (cost=0.14..4.16 rows=1 width=0)
        Index Cond: (id = 7)
```

The timestamp and the process number are masked here because they change every run, and so is the duration, which is the one number in the entry that is genuinely yours rather than the planner's. Everything else is exactly what an explain of that statement would have printed. The level is LOG, the account and database are in the line prefix, the text of the statement is on its own line because log_min_duration implies it, and the plan is indented under it with a tab the mask strips.

Read the plan and you have the answer to a question nobody was in a position to ask, because the statement is already over. That is the thing this module does that explain cannot. An explain runs a statement you chose, at a moment you chose, with a plan the planner picks for the conditions at that moment. auto_explain prints the plan that actually ran, in production, at three in the morning, for the statement somebody complained about.

## The same plan with the numbers it really did

log_analyze makes the module run the statement the way explain analyze would, which means the counts beside each node are measured rather than estimated. log_buffers adds the pages. log_timing is turned off here on purpose.

```console runnable
$ psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_analyze = on" -c "set auto_explain.log_timing = off" -c "set auto_explain.log_buffers = on" -c "select count(*) from dg_t where id = 9 /* dgm2 */" > /dev/null
```

```console runnable
$ sudo grep -a -A 5 "dgm2" /var/log/postgresql/postgresql-18-main.log | tail -n 5 | sed -E 's/^\t//'
Aggregate  (cost=4.17..4.17 rows=1 width=8) (actual rows=1.00 loops=1)
  Buffers: shared hit=2
  ->  Index Only Scan using dg_t_pkey on dg_t  (cost=0.14..4.16 rows=1 width=0) (actual rows=1.00 loops=1)
        Index Cond: (id = 9)
        Heap Fetches: 0
```

The actual row count and loop count are now beside every estimate, the buffer line says two pages were found in cache and none read from disk, and the index only scan reports no heap fetches because the visibility map said it did not need any, which is the reading from the lesson on [[mvcc-and-vacuum]] arriving here through a module rather than through a statement you typed.

Turning log_timing off is the part to notice. With it on, the module reads the clock twice for every row of every node, and on a machine where reading a clock is slow that is the dominant cost of the whole feature. With it off you keep the row counts, which are usually the numbers that tell you the planner was wrong, and you pay almost nothing. The lesson on [[explain-and-the-planner]] measured what a clock read costs on this machine, and the setting here is the knob that decides whether you pay it.

## What a write cost

log_wal adds a line to every node that wrote anything.

```console runnable
$ psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_analyze = on" -c "set auto_explain.log_timing = off" -c "set auto_explain.log_wal = on" -c "insert into dg_t values (9001, 'tag9001') /* dgm3 */" > /dev/null
```

```console runnable
$ sudo grep -a -A 3 "dgm3" /var/log/postgresql/postgresql-18-main.log | tail -n 3 | sed -E 's/^\t//; s/bytes=[0-9]+/bytes=B/'
Insert on dg_t  (cost=0.00..0.01 rows=0 width=0) (actual rows=0.00 loops=1)
  WAL: records=2 bytes=B
  ->  Result  (cost=0.00..0.01 rows=1 width=36) (actual rows=1.00 loops=1)
```

One insert, two records, and a byte count that is masked here because it depends on whether the page the row landed on needed a full page image attached, which depends on how recently a checkpoint ran. Two records for one row is the heap record and the index leaf record, and the next section reads both of them back out of the log by hand.

This is the cheapest honest answer to a question that otherwise needs two readings and a subtraction, which is how much of the write ahead log a statement is responsible for. The module on [[durability-and-recovery]] measured it from the outside with two position readings. This measures it from the inside, per statement, for every statement over the threshold.

## The same entry as JSON

```console runnable
$ psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_format = json" -c "select 1 /* dgm4 */" > /dev/null
```

```console runnable
$ sudo grep -a -A 4 "dgm4" /var/log/postgresql/postgresql-18-main.log | tail -n 4 | sed -E 's/^\t//'
  "Plan": {
    "Node Type": "Result",
    "Parallel Aware": false,
    "Async Capable": false,
```

The format setting takes text, xml, json or yaml, and what changes is only the shape. The entry is now the beginning of a JSON object with a Query Text key and a Plan object under it, and every field of every node is a named key rather than a position in an indented line. It is harder to read and much easier to parse, which is the entire argument, and the choice depends on whether a person or a program is going to be reading the log.

## Four settings to read before turning it on anywhere real

```console runnable
$ psql -w -X -q -d learner -tA -F '|' -c "load 'auto_explain'" -c "select name, setting from pg_settings where name in ('auto_explain.sample_rate', 'auto_explain.log_nested_statements', 'auto_explain.log_level', 'auto_explain.log_parameter_max_length') order by 1"
auto_explain.log_level|log
auto_explain.log_nested_statements|off
auto_explain.log_parameter_max_length|-1
auto_explain.sample_rate|1
```

The level decides whether the entry goes in as LOG, which is above the usual threshold and therefore kept, or as something quieter you would also have to lower a threshold to see. Nested statements are off, which means the statements inside a function body are not logged, so a slow function shows up as one slow statement with a plan that explains nothing, and turning this on is how you find out which statement inside it was the slow one. The parameter length is minus one, which means a prepared statement's parameter values are logged in full, and on a table of long text values that is a lot of log and possibly a lot of data you did not mean to write down. The sample rate is one, meaning every statement over the threshold, and lowering it is how a busy server gets plans for a readable fraction of its traffic instead of a log that is bigger than the data.

## The module that installs and then refuses

The statement module is an extension, and installing it works.

```console runnable
$ psql -w -X -q -d learner -c "create extension pg_stat_statements"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select extname, extversion, extnamespace::regnamespace from pg_extension where extname = 'pg_stat_statements'"
pg_stat_statements|1.12|public
```

Version one point twelve in the public schema, which is as ordinary as an install gets. The footprint is small.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select case d.classid::regclass::text when 'pg_proc' then 'function' when 'pg_class' then 'relation' when 'pg_type' then 'type' else d.classid::regclass::text end as kind, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname = 'pg_stat_statements' group by 1 order by 1"
function|3
relation|2
type|4
```

Three functions, two relations and four types, which is what you get when two of those relations are views, since a view brings a composite type and an array type of its own. The three functions are the reset function, the view's backing function and the information function. And then reading the view fails.

```console runnable
$ psql -w -X -d learner -c "select count(*) from pg_stat_statements" 2>&1 | head -3
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

Nothing is broken and nothing was installed wrongly. The SQL half of this module is a view over a function, and the function expects a block of shared memory that is only allocated if the library was loaded by the postmaster at startup. It was not, so the function has nowhere to read from, and the error names the setting that would have fixed it. The reset function says the same thing.

```console runnable
$ psql -w -X -d learner -c "select pg_stat_statements_reset()" 2>&1 | head -3
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

So does the settings list, in its own way.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as settings_the_module_registered from pg_settings where name like 'pg_stat_statements.%'"
0
```

Zero settings, where auto_explain registered thirteen from a single load statement in a single session. The difference is not that one module has settings and the other does not. It is that the code which registers them has not run in this backend, and for this module it is not allowed to run anywhere except in the postmaster, because of the shared memory. There is no load statement that will help.

```console runnable
$ psql -w -X -q -d learner -c "drop extension pg_stat_statements"
```

Dropping it again costs nothing, which makes the sequence above a reasonable thing to do on a server you are evaluating. You learn exactly what the install would cost and exactly what it would not give you, and you leave nothing behind.

## A cluster of your own

The fix is one configuration line and a restart. Restarting the server everything else on this machine is using would be a poor way to learn that, so what follows starts a second cluster beside it, on a port of its own, with the library preloaded from the command line.

```console runnable
$ rm -rf /home/learner/disc/dg1/pgd /home/learner/disc/dg1/pg.log /home/learner/disc/dg1/initdb.log
```

```console runnable
$ /usr/lib/postgresql/18/bin/initdb -D /home/learner/disc/dg1/pgd -U learner --auth=trust -E UTF8 > /home/learner/disc/dg1/initdb.log 2>&1; echo "initdb exit $?"
initdb exit 0
```

A new data directory, with the learner account as its superuser and trust as its authentication method, which is safe only because the socket lives in a directory nobody else can reach and the port is not listening anywhere else. The configuration file it wrote mentions the module nowhere.

```console runnable
$ grep -c 'pg_stat_statements' /home/learner/disc/dg1/pgd/postgresql.conf
0
```

Zero, because the preload is going to be passed on the command line instead. Both routes set the same setting and the command line one leaves the file alone, which is what you want for a cluster that exists for ten minutes.

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D /home/learner/disc/dg1/pgd -l /home/learner/disc/dg1/pg.log -o "-p 5440 -c unix_socket_directories=/home/learner/disc/dg1 -c shared_buffers=16MB -c shared_preload_libraries=pg_stat_statements -c logging_collector=off" start > /dev/null 2>&1; echo "start exit $?"
start exit 0
```

## What the preload bought

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tA -F '|' -c "select current_setting('shared_preload_libraries'), current_setting('port'), current_setting('shared_buffers')"
pg_stat_statements|5440|16MB
```

The setting that was empty on the other cluster now names the module, the port is the one asked for, and the shared buffers are deliberately small because this cluster is going to hold a hundred rows. And now the settings exist.

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tA -F '|' -c "select name, setting, context from pg_settings where name like 'pg_stat_statements.%' order by 1"
pg_stat_statements.max|5000|postmaster
pg_stat_statements.save|on|sighup
pg_stat_statements.track|top|superuser
pg_stat_statements.track_planning|off|superuser
pg_stat_statements.track_utility|on|superuser
```

Five of them, and the contexts are the lesson. The maximum number of statements the module will remember is a postmaster setting, so changing it means another restart, which is the thing to get right before the first one. Saving the statistics across a restart is a sighup setting, so that one can be changed by reloading the configuration. The three that decide what gets tracked are superuser settings and can be changed in a session, which means you can turn tracking of nested statements on for one connection and leave the rest of the server alone.

The default for track is top, meaning only the statements a client sent, not the ones a function body ran. track_planning is off, so the planning time columns stay at zero until somebody asks for them. track_utility is on, so create table and vacuum get rows of their own alongside the selects.

The database, meanwhile, knows nothing about any of this.

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tAc "select count(*) from pg_extension where extname = 'pg_stat_statements'"
0
```

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -c "select count(*) from pg_stat_statements" 2>&1 | head -4
ERROR:  relation "pg_stat_statements" does not exist
LINE 1: select count(*) from pg_stat_statements
                             ^
```

A different error from the one before, and the difference matters. On the other cluster the view existed and the function behind it refused to work. Here the library is loaded and working and the view does not exist, because loading a library is a server wide act and creating a view is a per database one. The library has no idea which databases want a view over it.

## Installing it where it works

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -q -c "create extension pg_stat_statements" -c "create table dgs_t (id int primary key, tag text not null)" -c "insert into dgs_t select i, 'tag' || i from generate_series(1, 100) i"
```

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tA -F '|' -c "select count(*) as views_and_functions from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname = 'pg_stat_statements'"
9
```

Nine objects, the same nine as before, and this time the view works. Resetting first, so what follows is only the statements run after the reset.

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tAc "select pg_stat_statements_reset() is not null"
t
```

The reset function returns a timestamp, and the reading above is a comparison against null rather than the value, because the value is the current time and would differ on every run. Four statements, three of them the same shape with different constants.

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -q -c "select count(*) from dgs_t where id = 1" -c "select count(*) from dgs_t where id = 2" -c "select count(*) from dgs_t where id = 3" -c "select tag from dgs_t where id = 4" > /dev/null
```

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tA -F '|' -c "select query, calls, rows from pg_stat_statements order by query"
select count(*) from dgs_t where id = $1|3|3
select pg_stat_statements_reset() is not null|1|1
select tag from dgs_t where id = $1|1|1
```

Three rows for four statements, which is the whole idea. The three counts of the same shape collapsed into one row with calls of three, because the constant was replaced by a placeholder before the statement was identified. The fourth statement has a different shape and got its own row. The third row is the reset call itself, recorded because it finished after the reset it performed, and because track_utility is on.

That normalisation is what makes this module different from a log. A log of every statement grows with your traffic and tells you nothing until somebody aggregates it. This aggregates as it goes, into one row per shape, and the row is the shape with its constants removed, which is almost always the unit you actually want to reason about.

## What else is in the row

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tA -F '|' -c "select calls, total_exec_time > 0 as took_time, shared_blks_hit > 0 as hit_the_cache, queryid is not null as has_an_id from pg_stat_statements where query like 'select count%'"
3|t|t|t
```

The row carries a time total, a cache hit count and an identifier, read here as booleans because the time and the counts depend on the machine. The identifier is the hash of the normalised statement with the database and user folded in, and it is the thing to record if you want to follow one statement shape across resets or across servers. There are more than forty columns in total, covering rows, shared and local and temporary blocks read and written and dirtied, WAL bytes, and the planning counters that are off by default. The information view holds the module's own accounting.

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tA -F '|' -c "select dealloc, stats_reset is not null as has_a_reset_time from pg_stat_statements_info"
0|t
```

Nothing has been thrown away and the reset time is set. The deallocation count is the number to watch on a real server, because the module remembers at most pg_stat_statements.max shapes and evicts the least used when it runs out. A count that climbs means the statistics are a moving window over your busiest statements rather than a record of everything, and the fix is a bigger maximum and a restart.

## Statements that are not selects

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -q -c "insert into dgs_t values (101, 'tag101')" -c "update dgs_t set tag = 'changed' where id = 101" -c "delete from dgs_t where id = 101" > /dev/null
```

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tA -F '|' -c "select left(query, 34) as statement, calls, rows from pg_stat_statements where query like '%dgs_t%' and query not like 'select%' order by query"
delete from dgs_t where id = $1|1|1
insert into dgs_t values ($1, $2)|1|1
update dgs_t set tag = $1 where id|1|1
```

An insert, an update and a delete, each with its constants replaced, each with one call and one row. The rows column for a write is the number of rows the statement affected, which makes it directly comparable with the rows column for a select, and the statement text is cut to thirty four characters here only to keep the lines short.

```console runnable
$ psql -w -X -h /home/learner/disc/dg1 -p 5440 -d postgres -tAc "select count(*) from pg_stat_statements"
10
```

Ten rows after all of it, which is three selects worth of shapes, three writes, the reset call, and the utility statements that created the table and the extension. Every one of them was recorded by a module that no statement in this session mentioned.

## Where it is kept

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D /home/learner/disc/dg1/pgd -m fast stop > /dev/null 2>&1; echo "stop exit $?"
stop exit 0
```

```console runnable
$ ls -1 /home/learner/disc/dg1/pgd/pg_stat/
pg_stat_statements.stat
pgstat.stat
```

A clean shutdown wrote the statistics out to a file beside the ordinary statistics file, because the save setting is on. The next start reads it back, so the counts survive a restart but not a crash, which is the right trade for something that is an aid to the person running the server rather than part of the data.

```console runnable
$ rm -rf /home/learner/disc/dg1/pgd /home/learner/disc/dg1/pg.log /home/learner/disc/dg1/initdb.log
```

The cluster is gone. Everything from here on is back on the course database.

## The module that reads the log the server writes for itself

```console runnable
$ psql -w -X -q -d learner -c "create extension pg_walinspect"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select extname, extversion from pg_extension where extname = 'pg_walinspect'"
pg_walinspect|1.1
```

Version one point one, and no restart, no preload and no shared memory. This one is an ordinary extension, because what it reads is already on disk.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select p.proname, p.pronargs, p.proretset from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname = 'pg_walinspect' order by 1"
pg_get_wal_block_info|3|t
pg_get_wal_record_info|1|f
pg_get_wal_records_info|2|t
pg_get_wal_stats|3|t
```

Four functions. Three of them return sets and one returns a single row, and the argument counts are the first hint of the shapes. One LSN in and one record out, two LSNs in and many records out, two LSNs and a flag for the summary, and two LSNs and a flag for the block level reading. The single record function's signature shows the shape of what comes back.

```console runnable
$ psql -w -X -d learner -tAc "select pg_get_function_arguments(oid) from pg_proc where proname = 'pg_get_wal_record_info'" | tr ',' '\n' | sed -n '1,6p'
in_lsn pg_lsn
 OUT start_lsn pg_lsn
 OUT end_lsn pg_lsn
 OUT prev_lsn pg_lsn
 OUT xid xid
 OUT resource_manager text
```

One argument in and a column per field of a record header out, which is the same arrangement as the page reading functions from the previous lessons. The privileges, though, are not the same arrangement at all.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select p.proname, has_function_privilege('public', p.oid, 'execute') as public, has_function_privilege('pg_monitor', p.oid, 'execute') as monitor, has_function_privilege('pg_read_server_files', p.oid, 'execute') as read_server_files from pg_proc p where p.proname like 'pg_get_wal%' order by 1"
pg_get_wal_block_info|f|f|t
pg_get_wal_record_info|f|f|t
pg_get_wal_records_info|f|f|t
pg_get_wal_replay_pause_state|t|t|t
pg_get_wal_resource_managers|t|t|t
pg_get_wal_stats|f|f|t
pg_get_wal_summarizer_state|t|t|t
```

The four functions of the module are not executable by the public and not executable by the monitoring role, and are executable by the role whose name says reading server files. The three functions at the bottom of that list are built into the server and are readable by everybody, which is what makes the comparison worth printing. Asking where the log has got to is public information. Reading what is in it is not.

```console runnable
$ psql -w -X -d learner -tAc "select array_to_string(proacl, ' ') from pg_proc where proname = 'pg_get_wal_stats'"
learner=X/learner pg_read_server_files=X/learner
```

The access control list says the same thing twice over. The owner may execute, and one predefined role may execute, and that role is not the monitoring role the previous two lessons kept meeting. The reasoning is in the name. A record in the write ahead log contains the bytes of the rows that changed, so a function that reads records is a function that reads table data without consulting any privilege on the table, and the right role to hand that to is the one you already trust with the contents of the server's files.

What is in the log depends on four settings.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select current_setting('wal_level'), current_setting('wal_segment_size'), current_setting('wal_compression'), current_setting('full_page_writes')"
replica|16MB|off|on
```

The level is replica, which is enough for the log to be used by a standby and therefore enough for everything in this lesson. Segments are sixteen megabytes, which is the size of each file. Compression is off, so full page images are stored as they are. Full page writes is on, which means the first change to a page after a checkpoint carries a copy of the whole page, and that is the single biggest reason a byte count in this log is not a simple function of how much data you changed.

## Two LSNs that will not work

The set returning functions take a start and an end, and the obvious guesses for both fail.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_get_wal_records_info('0/0', pg_current_wal_lsn())" 2>&1 | head -3
ERROR:  could not read WAL at LSN 0/0
```

Zero is not a position, it is the value a log position has when there is no position, and the function says it cannot read there rather than pretending the log starts at the beginning of time. The log began at whatever position this cluster was initialised at, and the files before the oldest one it still keeps are gone.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_get_wal_records_info(pg_current_wal_lsn(), pg_current_wal_lsn())" 2>&1 | head -3 | sed -E 's#after [0-9A-F]+/[0-9A-F]+#after <wherever the server has got to>#'
ERROR:  could not find a valid record after <wherever the server has got to>
```

The current position is where the next record will go, so there is nothing at or after it yet, and the function says so in the way that is most useful, which is by naming the position it looked after. Both messages are the same lesson. A reading of this log is a reading of a range you have to have decided on before the thing you want to read about happened.

## A mark, and some work

So the position is taken first and kept.

```console runnable
$ psql -w -X -q -d learner -c "drop table if exists dg_mark" -c "create table dg_mark (l pg_lsn)" -c "insert into dg_mark values ('0/0')"
NOTICE:  table "dg_mark" does not exist, skipping
```

```console runnable
$ psql -w -X -q -d learner -c "update dg_mark set l = pg_current_wal_lsn()" -c "insert into dg_t select i, 'row' || i from generate_series(10001, 10200) i"
```

One table with one row holding one position, updated to the current position and then two hundred rows inserted. The mark is now behind the log rather than at the end of it.

```console runnable
$ psql -w -X -d learner -tAc "select l = pg_current_wal_lsn() as mark_is_the_current_position from dg_mark"
f
```

False, which is the condition the previous section's error was complaining about, now satisfied.

## What the records are

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select resource_manager, record_type, count(*) from pg_get_wal_records_info((select l from dg_mark), pg_current_wal_lsn()) where resource_manager in ('Heap', 'Btree', 'Transaction') group by 1, 2 order by 1, 2"
Btree|INSERT_LEAF|200
Heap|HOT_UPDATE|1
Heap|INSERT|199
Heap|INSERT+INIT|1
Transaction|COMMIT|2
```

Five kinds of record, and every one of them is accounted for. Two hundred heap inserts, of which one is marked as having initialised the page it went on, two hundred index leaf inserts, one heap update which is the update that stored the mark, and two commits, which are the mark's transaction and the insert's. The reading is filtered to three resource managers on purpose, because a range of this log also contains whatever else the server happened to be doing, including the pruning records a page gets when somebody reads it after an update, and those come and go depending on what ran before.

The first three records of the table are readable one by one.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select record_type, description from pg_get_wal_records_info((select l from dg_mark), pg_current_wal_lsn()) where block_ref like '%/' || pg_relation_filenode('dg_t') || ' fork main%' order by start_lsn limit 3"
INSERT|off: 17, flags: 0x00
INSERT|off: 18, flags: 0x00
INSERT|off: 19, flags: 0x00
```

Each one names the offset within the page where the row went, and they count up, which is what you would expect, and they start at seventeen rather than one, which is what tells you the page they landed on already held sixteen rows. The filter in that query matches on the block reference text containing the table's file number, which is the only way to be sure a record belongs to your table rather than to something else with the same resource manager.

## One record in full

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select resource_manager, record_type, main_data_length, xid, description from pg_get_wal_record_info((select l from dg_mark))" | sed -E 's/\|[0-9]+\|old_xmax: [0-9]+/|<the transaction>|old_xmax: <the same transaction>/'
Heap|HOT_UPDATE|14|<the transaction>|old_xmax: <the same transaction>, old_off: 1, old_infobits: [], flags: 0x40, new_xmax: 0, new_off: 2
```

The transaction number is masked twice because it changes every run, and what is left is a complete record header. A heap update, fourteen bytes of main data, and a description that is the module's rendering of those fourteen bytes, naming the old row's offset on the page, the flags, and the offset the new version went to. The two values it does not have to store are the ones recovery can work out for itself, which is most of what makes these records as small as they are.

The block reference is the other half.

```console runnable
$ psql -w -X -d learner -tAc "select block_ref from pg_get_wal_record_info((select l from dg_mark))" | sed -E 's#rel [0-9]+/[0-9]+/[0-9]+#rel <tablespace>/<database>/<the file for dg_mark>#'
blkref #0: rel <tablespace>/<database>/<the file for dg_mark> fork main blk 0
```

One block reference, naming the tablespace and the database and the file, the fork within that file, and the block number. The three numbers are masked because they differ on every run. That triple is the identity of a file on disk, which is the reading from the module on [[physical-storage]], and this is where recovery gets the answer to the only question it has, which is which eight kilobytes to apply this record to.

## The same question block by block

The record level reading above has one row per record. The block level function has one row per block a record refers to.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select resource_manager, record_type, count(*) from pg_get_wal_block_info((select l from dg_mark), pg_current_wal_lsn(), false) where relfilenode in (pg_relation_filenode('dg_t'), pg_relation_filenode('dg_t_pkey')) group by 1, 2 order by 1, 2"
Btree|INSERT_LEAF|200
Heap|INSERT|199
Heap|INSERT+INIT|1
```

The same two hundred heap inserts and two hundred index inserts, now with a column saying which file and which block each one touched, which is what let that query filter on the table and its index by file number instead of by text matching. A record that refers to two blocks appears twice here and once in the record level reading, which is worth knowing before comparing a count from one with a count from the other.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select relforknumber, count(distinct relblocknumber) as blocks, count(*) as block_references from pg_get_wal_block_info((select l from dg_mark), pg_current_wal_lsn(), false) where relfilenode = pg_relation_filenode('dg_t') group by 1 order by 1"
0|2|200
```

Fork zero is the main fork, and the two hundred records touched exactly two blocks of it, which is the page that had room and the page that had to be created. Nothing touched the free space map or the visibility map, because an insert into a page it already knows about does not need to.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) as with_a_full_page_image from pg_get_wal_block_info((select l from dg_mark), pg_current_wal_lsn(), false) where relfilenode = pg_relation_filenode('dg_t') and block_fpi_length > 0"
0
```

No full page images among them, which is the statement the earlier byte count could not make. These rows went into pages that had already been written since the last checkpoint, so each record carries only the row. Had a checkpoint happened in the middle of that insert, the first record to touch each page afterwards would have carried eight kilobytes.

## The summary, and its awkward column

The summary function groups a range by resource manager, and its first output column has the most inconvenient name in the whole of this part of the course.

```console runnable
$ psql -w -X -d learner -tAc "select pg_get_function_arguments(oid) from pg_proc where proname = 'pg_get_wal_stats'" | tr ',' '\n' | sed -n '4p'
 OUT "resource_manager/record_type" text
```

A quoted name with a slash in it, because the same column holds a resource manager when the function is called one way and a resource manager with a record type when it is called the other. A name like that has to be quoted in every query that mentions it, which is why both readings below give the function an alias list and use names of their own.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select rm, calls from pg_get_wal_stats((select l from dg_mark), pg_current_wal_lsn()) as s(rm, calls, cp, rs, rsp, fs, fsp, cs, csp) where rm in ('Heap', 'Btree', 'Transaction') order by rm"
Btree|200
Heap|201
Transaction|2
```

Two hundred and one heap records, which is the two hundred inserts and the one update, two hundred index records, and two commits. Those are the same numbers the record level grouping gave, arrived at without a group by, and the columns this reading leaves out are the ones that make the function worth having, which are the byte totals and the percentages, including the share of the whole range that is full page images.

With the flag set, the grouping is finer.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select rm, calls from pg_get_wal_stats((select l from dg_mark), pg_current_wal_lsn(), true) as s(rm, calls, cp, rs, rsp, fs, fsp, cs, csp) where rm like 'Heap/%' or rm like 'Btree/%' or rm like 'Transaction/%' order by rm"
Btree/INSERT_LEAF|200
Heap/HOT_UPDATE|1
Heap/INSERT|199
Heap/INSERT+INIT|1
Transaction/COMMIT|2
```

Resource manager and record type in one string, and the five rows match the five the group by produced. The per record form is what you reach for when a log is growing faster than you expected and you want to know what kind of record is doing it, and the record level function is what you reach for once you know.

```console runnable
$ psql -w -X -d learner -tAc "select count(distinct xid::text) as transactions from pg_get_wal_records_info((select l from dg_mark), pg_current_wal_lsn()) where resource_manager = 'Transaction'"
2
```

Two transactions, counted as distinct transaction numbers among the commit records, and the cast to text is there because the transaction type has no sort order of its own. Two is right. One transaction stored the mark and one did the insert.

```console runnable
$ psql -w -X -q -d learner -c "drop table dg_mark" -c "drop extension pg_walinspect" -c "drop table dg_t"
```

## The same question in MySQL

The equivalent of a statement statistics view here is the performance schema, and on this server it is compiled in and switched off.

```console runnable
$ mysql learner -e "show variables like 'performance_schema'"
Variable_name	Value
performance_schema	OFF
```

```console runnable
$ mysql learner -e "set global performance_schema = on" 2>&1 | head -2
ERROR 1238 (HY000) at line 1: Variable 'performance_schema' is a read only variable
```

Off, and not something you can turn on from a session, because the variable is read only. That is the same conclusion as the postmaster context on the Postgres side, reached by a different route and stated more bluntly. The performance schema allocates its memory at startup, so whether it exists is decided before the first connection, and the way to change the answer is to edit the configuration file and restart.

With it off, the tables are still there and they are empty.

```console runnable
$ mysql learner -e "select count(*) as digests from performance_schema.events_statements_summary_by_digest; select count(*) as instruments from performance_schema.setup_instruments; select count(*) as history from performance_schema.events_statements_history"
digests
0
instruments
0
history
0
```

Zero digests, zero instruments and zero history rows. The first of those three tables is the one that corresponds most closely to the statement statistics view, since a digest is MySQL's name for a normalised statement, and the collapsing of constants into placeholders is the same idea under a different word. The difference worth remembering is that one of these two is on by default on most installations and the other is not, and this particular server has them the other way round.

What you have instead, when the performance schema is off, is the status counters.

```console runnable
$ mysql learner -e "drop table if exists dg_m; create table dg_m (id int primary key, tag varchar(20)); insert into dg_m select 1, 'a' union all select 2, 'b' union all select 3, 'c'"
```

```console runnable
$ mysql learner -e "flush status; select count(*) as n from dg_m where id < 3; select tag from dg_m where id = 1; show session status like 'Com_select'"
n
2
tag
a
Variable_name	Value
Com_select	2
```

Two selects in this session, counted by a variable the server maintains per connection. The flush resets the counters first so the number means something.

```console runnable
$ mysql learner -e "flush status; select count(*) as n from dg_m where id < 3; show session status like 'Handler_read_key'"
n
2
Variable_name	Value
Handler_read_key	1
```

One index read by key, for a statement that read two rows through a primary key. The handler counters are a level below the command counters and say how the storage engine was asked for rows rather than what kind of statement asked, which makes them the closest thing here to the buffer counts in a plan. They are per session and they are free, and between them and the command counters you can answer a surprising amount without any of the performance schema being on.

The slow log is the other half of the toolbox.

```console runnable
$ mysql learner -e "show variables like 'slow_query_log'; show variables like 'long_query_time'; show variables like 'log_output'; show variables like 'slow_query_log_file'"
Variable_name	Value
slow_query_log	OFF
Variable_name	Value
long_query_time	10.000000
Variable_name	Value
log_output	FILE
Variable_name	Value
slow_query_log_file	/var/lib/mysql/node1-slow.log
```

Off, with a threshold of ten seconds and a file to write to, and the file is in the data directory rather than anywhere a non administrator is going to read it, which is the same arrangement as the Postgres log on this machine. Unlike the performance schema, this one can be turned on without a restart, and the threshold can be lowered per session, which makes it the nearest equivalent of auto_explain on this side. The equivalent of the plan in the entry is an explain you run yourself afterwards, because the slow log records the statement and its timing and not the plan it used.

Then there is the log this server writes for itself.

```console runnable
$ mysql learner -e "select @@log_bin as log_bin, @@binlog_format as format, @@sync_binlog as sync_binlog"
log_bin	format	sync_binlog
1	ROW	1
```

Binary logging is on, in row format, and synchronised on every commit. The format matters for the comparison, because a row format binary log contains the before and after images of changed rows, which makes it the closest thing MySQL has to the write ahead log records read above.

```console runnable
$ mysql learner -e "show binary log status" | sed -E 's/binlog\.[0-9]+/binlog.<the newest file>/; s/\t[0-9]+\t/\t<the position>\t/'
File	Position	Binlog_Do_DB	Binlog_Ignore_DB	Executed_Gtid_Set
binlog.<the newest file>	<the position>			
```

The newest file and the position within it, both masked because they move with every write. There is no equivalent of the record reading functions available through SQL here. The way to read that log is a program, mysqlbinlog, which reads the file rather than asking the server, which means it needs access to the data directory and does not need a connection. Reading this log is an operating system privilege rather than a database one, which is the same conclusion the Postgres side reached by granting its functions to the role that reads server files.

```console runnable
$ mysql learner -e "select count(*) as performance_schema_tables from information_schema.tables where table_schema = 'performance_schema'"
performance_schema_tables
114
```

A hundred and fourteen tables in the performance schema, all of them present and all of them empty. The schema is not optional in the way an extension is. It is part of the server, it has a shape whether or not it is collecting anything, and the only question is whether the instruments behind it were turned on at startup.

```console runnable
$ mysql learner -e "drop table dg_m"
```

## The same question in SQLite

There is no server, so there is nothing that accumulates statistics across connections. What there is instead is a virtual table listing the prepared statements of the connection you are in, and whether the build has it is a compile time decision.

```console runnable
$ rm -f /home/learner/disc/dg1/dg.db /home/learner/disc/dg1/dg.db-wal /home/learner/disc/dg1/dg.db-shm
```

```console runnable
$ sqlite3 :memory: "select count(*) as stmtvtab from pragma_compile_options where compile_options like '%STMTVTAB%'"
1
```

```console runnable
$ sqlite3 :memory: "select group_concat(name, ' ') from pragma_table_info('sqlite_stmt')"
sql ncol ro busy nscan nsort naidx nstep reprep run mem
```

Eleven columns, and the names are the fields of a prepared statement's own counters. The SQL text, how many columns it returns, whether it only reads, whether it is currently running, how many full scan steps and sort operations and automatic indexes it caused, how many virtual machine steps it ran, how many times it had to be reprepared, how many times it has been run, and how much memory it is holding.

```console runnable
$ sqlite3 /home/learner/disc/dg1/dg.db "create table t (id integer primary key, name text)" "insert into t select value, 'row' || value from generate_series(1, 200)" "select count(*) from t where id < 50" "select sql, ro, nscan, nstep, run from sqlite_stmt"
49
select sql, ro, nscan, nstep, run from sqlite_stmt|1|0|0|1
```

One row, and it is the reading itself. That is not a mistake either. The command line program prepares one statement at a time and finalises it before the next, so by the time this statement runs there is nothing else prepared, and its own counters are nearly all zero because it has only just started. The counters are real and they are what a program with several long lived statements would read to find out which of them is doing the work, and the thing the reading proves is where they live, which is in the connection. Close it and they are gone. There is nothing to reset, nothing to save across a restart, and nothing to grant, because there is no second user to protect them from.

The write ahead log, on the other hand, is a real file with a real reading.

```console runnable
$ sqlite3 /home/learner/disc/dg1/dg.db "pragma journal_mode" "pragma journal_mode = wal" "pragma journal_mode"
delete
wal
wal
```

The journal mode starts as delete, which is the rollback journal, and setting it to write ahead logging is answered with the new value and is remembered in the database header, so the next connection opens in that mode without being told.

```console runnable
$ sqlite3 /home/learner/disc/dg1/dg.db "pragma journal_mode" "pragma wal_autocheckpoint" "insert into t values (999, 'extra')" "pragma wal_checkpoint" "pragma page_count"
wal
1000
0|1|1
2
```

Already in write ahead logging mode, with an automatic checkpoint every thousand pages, and a checkpoint after one insert reports three numbers. The first is whether it was blocked, and zero means it was not. The second is how many pages were in the log, and the third is how many of them were moved into the database file, and the two being equal is what a complete checkpoint looks like. The page count afterwards is the size of the database file in pages, which is small because the whole table fits in one page beside the schema page.

```console runnable
$ ls -1 /home/learner/disc/dg1/dg.db /home/learner/disc/dg1/dg.db-wal /home/learner/disc/dg1/dg.db-shm 2>&1 | head -4
ls: cannot access '/home/learner/disc/dg1/dg.db-wal': No such file or directory
ls: cannot access '/home/learner/disc/dg1/dg.db-shm': No such file or directory
/home/learner/disc/dg1/dg.db
```

The log file and its shared memory file are not there. In this mode they exist while a connection is open and are deleted when the last one closes cleanly, which is the opposite of the Postgres arrangement where the log files are the durable part and outlive every backend. The reason is the same reason there is nothing to grant. There is no server to own them.

```console runnable
$ sqlite3 /home/learner/disc/dg1/dg.db "pragma journal_mode = delete" "pragma journal_mode" "select count(*) from t"
delete
delete
201
```

Back to the rollback journal, with the two hundred and one rows intact, because changing journal mode rewrites the header and nothing else.

## Clearing up

```console runnable
$ rm -f /home/learner/disc/dg1/dg.db
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace) as relations_in_public, (select count(*) from pg_settings where name like 'auto_explain.%') as auto_explain_settings"
1|0|0
```

One extension, which is the procedural language the template brought, nothing in public, and no auto_explain settings in a fresh session.

```console runnable
$ mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'dg%'"
tables_left
0
```

```console runnable
$ ls /home/learner/disc/dg1/dg.db 2>&1 | head -1; ls -d /home/learner/disc/dg1/pgd 2>&1 | head -1
ls: cannot access '/home/learner/disc/dg1/dg.db': No such file or directory
ls: cannot access '/home/learner/disc/dg1/pgd': No such file or directory
```

No table in the other engine, no SQLite file, and no cluster of my own.

## What to remember

A module with a library and no control file is not an extension and cannot be installed. The way to use one is to get its library loaded, and auto_explain is the clearest example on the shelf.

Three settings load libraries, and the one that says postmaster in its context column cannot be changed by any statement, because the libraries it names are loaded before the first backend exists. A module needs that one if it allocates shared memory or registers a background worker.

A bare load statement maps a library into the backend you are sitting in, registers its settings, and is undone by opening a new session. It is the right way to try a module out and the wrong way to deploy one.

auto_explain's thirteen settings default to doing nothing, because log_min_duration is minus one. Loading the library costs almost nothing, and the decision to spend something is the separate one you make by setting that number.

An auto_explain entry is the plan that actually ran, for a statement that is already over, which is the one thing explain cannot give you. log_analyze adds the measured counts, log_buffers the pages, log_wal the records written, and log_timing off keeps the counts while dropping the per row clock reads that dominate the cost.

pg_stat_statements installs cleanly and then refuses to work, because its view is a view over a function that needs shared memory the postmaster did not allocate. The error names the setting that fixes it and there is no load statement that will help.

Loading a library is a server wide act and creating a view is a per database one, which is why a cluster with the library preloaded still answers that the relation does not exist until somebody installs the extension in that database.

pg_stat_statements keeps one row per statement shape with the constants replaced by placeholders, which is what makes it an aggregate rather than a log. Its maximum is a postmaster setting, so the number to get right before the restart is how many shapes you want remembered.

pg_walinspect needs no preload and no restart, because what it reads is already on disk, and it is granted to the role that reads server files rather than to the monitoring role, because a record contains the bytes of the rows that changed.

A reading of the write ahead log is a reading of a range, and both obvious guesses for the ends fail. Zero is not a position and the current position has nothing after it, so the start has to be taken and kept before the work you want to read about.

The record level function has one row per record and the block level one has one row per block a record refers to, so a record that touches two blocks is counted once by the first and twice by the second.

A full page image is attached to the first record that touches a page after a checkpoint, which is why a byte count in this log is not a simple function of how much data you changed, and why the block level reading has a column for it.

MySQL's performance schema is the nearest equivalent of the statement statistics view and is a read only variable on this server, so turning it on means a restart. With it off, the per session command and handler counters answer a surprising amount for nothing.

SQLite's statement counters live in the connection and die with it, and its write ahead log files exist only while a connection is open, which are both the same fact about there being no server.
```quiz
id: dg-q1
question: Three modules each have a library in the library directory, and one of them has no control file beside it. What does the missing file mean?
options:
  - text: That the module is not an extension and cannot be installed, because the install statement has nothing to read and nothing to create
    correct: true
    explain: A control file is what the install statement reads. Without one there is no default version, no script to run and no list of objects, so there is nothing for an install to do. That module creates no functions, types or views at all; all it has is code that registers settings and hooks when the library is loaded. The way to use it is to get the library loaded, and the way to stop using it is to not load it.
  - text: That the module is broken and the package should be reinstalled
    why: The arrangement is deliberate and the package owns the library exactly as it owns the other two. Several modules on the shelf work this way, including the password checker, the authentication delay and the archive modules.
  - text: That the module is installed already, which is why the file has gone
    why: Installing an extension never removes its control file. The file stays on disk for every database on the machine to read, and installation is a row in one database's catalogue.
  - text: That the module is only available to a superuser
    why: Every module in this group needs a superuser, including the two with control files. The flag that decides who may install is in the control file, so a module without one is not making a claim about privileges at all.
```
```quiz
id: dg-q2
question: One of the three settings that load libraries has postmaster in its context column. Why would a module require that one rather than the setting a session can change?
options:
  - text: Because it needs shared memory or a background worker, and both have to be arranged before the first backend exists
    correct: true
    explain: A context of postmaster means the setting is read once at startup and cannot be changed by any statement. The libraries it names are loaded into the postmaster before it forks anything, which is the only moment at which a module can claim a piece of the shared memory segment or register a worker for the postmaster to start. If a module needs either, no mechanism could let a running server pick it up, and the context is the server saying so in advance.
  - text: Because its settings are superuser settings and a session cannot set those
    why: Every setting in both modules here is a superuser setting, including the thirteen the session load registered. Who may change a setting and when it is read are different questions.
  - text: Because the module writes to the server log and only the postmaster has the log open
    why: Every backend writes to the same destination, and the module that writes plans to the log needs nothing more than a session load to do it.
  - text: Because loading a library twice would crash the server, so it has to be done once centrally
    why: Loading the same library in many backends is the normal case and is what the session and per user settings do. Nothing is shared between those copies, which is exactly the problem for a module that needs something shared.
```
```quiz
id: dg-q3
question: A bare load statement registered thirteen settings, and a count in the next session found none. What does that pair of readings tell you about deploying the module?
options:
  - text: That the statement is right for trying it out and wrong for deploying it, because what it did lives only in the backend that ran it
    correct: true
    explain: The load mapped the library into one backend and ran its initialisation, which is what registered the settings. Nothing was written down anywhere, so the next connection knows none of it. To have it in every session the name goes in the per session preload setting and a superuser sets it, or into the configuration file, and either way sessions that already exist are unaffected.
  - text: That the load failed and the settings came from somewhere else
    why: The count went from zero to thirteen in the session that ran the load, which is the load working. The second count is a different backend.
  - text: That the settings were reset to their defaults by the new session
    why: A setting that exists at its default value still appears in the settings view. Zero rows means the names are unknown to that backend, not that the values went back to the defaults.
  - text: That the module needs to be installed as an extension before its settings persist
    why: It has no control file, so it cannot be installed at all. Persistence across sessions comes from a preload setting, not from an install.
```
```quiz
id: dg-q4
question: An auto_explain entry was captured with log_analyze on and log_timing off. What is in the entry and what has been given up?
options:
  - text: The measured row and loop counts for every node, without the per node timings, which is what removes almost all of the cost
    correct: true
    explain: With analyze on, the module runs the statement instrumented, so each node reports the rows it really produced beside the estimate the planner made, and that comparison is usually the thing that tells you the planner was wrong. The timings are what require two clock reads per row per node, and on a machine where a clock read is slow that is the dominant cost of the whole feature. Turning them off keeps the counts and drops the price.
  - text: The estimates only, since without timing the module cannot run the statement instrumented
    why: The entry in the lesson shows actual row counts and loop counts beside the estimates. Instrumentation and timing are separate things.
  - text: The plan without the buffer counts, because buffers depend on timing
    why: The buffer line is controlled by its own setting and appeared in that entry. The lesson's entry has both the actual counts and the buffer line.
  - text: Nothing, because log_analyze requires log_timing
    why: The combination is supported and is the recommended one for a busy server, which is the reason the setting exists separately.
```
```quiz
id: dg-q5
question: The statement statistics module installed with no complaint, recording nine objects, and then a select from its view failed saying it must be loaded via shared_preload_libraries. What is actually wrong?
options:
  - text: Nothing is wrong with the install. Its view is a view over a function that reads shared memory which is only allocated when the postmaster loads the library at startup
    correct: true
    explain: The module has two halves. The SQL half is the view, the functions and the types the install statement created, and all of that is present and correct. The other half is the counters, which live in a block of shared memory the module claims at startup. The library was never loaded by the postmaster, so there is no block to read and the function says so. The fix is a configuration line and a restart, and nothing about the install needs changing.
  - text: The install is incomplete and the extension should be dropped and created again
    why: Creating it again would produce exactly the same nine objects and exactly the same error. The install is one transaction and it committed.
  - text: The extension was installed into the wrong schema
    why: The error names a setting, not a schema, and the view is reachable by name. A schema problem produces a message saying the relation does not exist.
  - text: The current role lacks the privilege to read the view
    why: A privilege failure says permission denied and names the object. This message names the library loading setting, which is a different kind of problem entirely.
```
```quiz
id: dg-q6
question: A second cluster was started with the library named in shared_preload_libraries, and a select from the view there failed saying the relation does not exist. Why is that a different problem from the first one?
options:
  - text: Because loading a library is a server wide act and creating a view is a per database one, so the library is working and nothing has installed the view in that database
    correct: true
    explain: The two errors are the two halves failing separately. On the first cluster the view existed and the function behind it had no shared memory. Here the shared memory is there, the settings the module registers exist, and the database has never run the install statement, so the name is unknown. The library has no way to know which databases want a view over it, which is why both steps are needed and why they are independent.
  - text: Because the preload setting was passed on the command line rather than written in the configuration file
    why: Both routes set the same setting, and the reading of the setting inside that cluster shows the module's name. The command line was used only to leave the file untouched.
  - text: Because the extension has to be installed before the library can be preloaded
    why: The order does not matter. The install needs only the control file on disk, and this cluster shows the library loaded with no extension installed anywhere.
  - text: Because the new cluster has a different superuser and the view belongs to the other one
    why: The cluster was initialised with the same account as its superuser, and a missing relation is not a privilege message in any case.
```
```quiz
id: dg-q7
question: The four functions of the log reading module are granted to the predefined role whose name is about reading server files, and not to the monitoring role the other inspection modules use. What is the reasoning?
options:
  - text: That a log record contains the bytes of the rows that changed, so reading records is reading table data with no privilege on the table consulted
    correct: true
    explain: These functions hand back the contents of records, including descriptions of the rows a statement wrote, for every table in the cluster, and nothing in the path consults a privilege on any of those tables. That is the same power as reading the data files directly, so the role it is granted to is the one you already trust with the server's files. The monitoring role exists for counters and sizes and plans, which say how busy something is without saying what is in it.
  - text: That the functions read files from disk, and the monitoring role may not open files
    why: The monitoring role's restriction is not about opening files; several functions granted to it read files. The distinction being drawn here is about what is inside the file.
  - text: That the log is owned by the operating system account and only that role maps to it
    why: A predefined role is a database role and maps to no operating system account. Every backend already runs as the server's account whichever role is connected.
  - text: That the monitoring role is for counters that reset, and these functions return durable values
    why: Whether a reading resets has nothing to do with who may take it. The pages read by the page inspection module are durable too and that module's restriction is in its C code rather than in a role.
```
```quiz
id: dg-q8
question: A range reading of the write ahead log was tried with zero as the start and failed, and then with the current position as both ends and failed again with a message naming that position. What do the two failures say about how the function is used?
options:
  - text: That the range has to be decided before the work you want to read about happens, so the start position is taken and kept first
    correct: true
    explain: Zero is not a position, it is the value a position has when there is no position, and the log begins wherever this cluster was initialised and only reaches back as far as the oldest file still kept. The current position is where the next record will go, so there is nothing at or after it yet. Between them the two messages say that a reading of this log is a reading of a range whose start you must already have, which in practice means storing the position before you run the statements you are investigating.
  - text: That the functions only work on a standby, where the range is known
    why: Both readings ran on an ordinary primary and the successful ones in the lesson did too. Nothing about these functions requires replication.
  - text: That the log had been removed by a checkpoint and the range was gone
    why: The second message names the current position and says there is no valid record after it, which is a statement about the end of the log rather than about anything having been removed.
  - text: That a range must be given as two positions in the same segment file
    why: The ranges that worked spanned whatever the insert needed, and the function reads across files as required. Neither message mentions a file.
```
```quiz
id: dg-q9
question: The record level reading counted two hundred heap inserts, and the block level reading of the same range returned two hundred rows covering two blocks, with none of them carrying a full page image. What would change that last number?
options:
  - text: A checkpoint during the insert, because the first record to touch a page after one carries a copy of the whole page
    correct: true
    explain: With full page writes on, the first change to a page after a checkpoint attaches the entire eight kilobytes to the record, so that recovery can start from a known good copy rather than from a page it may have caught half written. These rows went into pages that had already been written since the last checkpoint, so each record carries only the row. A checkpoint in the middle of the insert would have put one full page image on each of the two blocks, which is also why a byte count from this log is not a simple function of how much data you changed.
  - text: Turning compression on, which stores a full page image for every record
    why: Compression changes how an image is stored, not whether one is attached. With it off the images are stored as they are.
  - text: Inserting more rows, since an image is attached once a page is full
    why: Filling a page makes the next insert go to a new page. Neither event has anything to do with full page images, which are about the first write after a checkpoint.
  - text: Reading the range with the block data flag set, which is what fetches the images
    why: That flag decides whether the bytes are returned to you, not whether they are in the log. The length column reports what is there either way, and it was zero.
```

```task
id: p-dg-autoexplain
title: "A library you load and the plan it writes"
folder: /home/learner/lab/diag-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/diag-1
  cd /home/learner/lab/diag-1
  rm -f modules.txt settings.txt entry.txt richer.txt
  psql -w -X -q -d learner -c "drop table if exists dg1_t" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table dg1_t (id int primary key, tag text not null)" -c "insert into dg1_t select i, 'tag' || i from generate_series(1, 200) i" -c "vacuum analyze dg1_t" > /dev/null 2>&1
goal: |
  Read the three diagnostic modules off the shelf, load the one that is not an extension into a session, and capture the plans it writes, writing four files in /home/learner/lab/diag-1. The table dg1_t of two hundred rows is already in the database. Clear out anything left from an earlier run first, and leave the table dropped at the end.

  1. `modules.txt` -- the three names with their default version and whether they are installed, then the installable version count and the trusted count for the two that have one, then each of the three with whether it has a library and whether it has a control file, then the two lines installing the one with no control file produces, then the three settings that load libraries with whether each is empty and its context.
  2. `settings.txt` -- the number of settings whose name starts with the module before any load, the number after a load in the same session, all of them with their value and context, and the number in a session that did not load it.
  3. `entry.txt` -- the log destination, the collector and what the current log file function reports, then the mode and owner of the log file and whether this account can read it, then the number of entries a marker of your own gained with the threshold left alone and the number it gained with the threshold at zero, then the entry itself with the time, the process number and the duration masked and the leading tab stripped.
  4. `richer.txt` -- the same entry with the measured counts and the buffers and the timings off, then one for a write with the write ahead log line and its byte count masked, then four settings to read before turning the module on anywhere real, then the number of tables left once dg1_t is dropped.
hints:
  - 'The install statement reads a control file, so a module without one cannot be installed and the error has no detail line'
  - 'load takes a file name in quotes and only affects the session that runs it, so the settings reading has to be in the same psql call'
  - 'Counting entries for a marker as a difference between a reading before and a reading after is what makes the number independent of what is already in the log'
  - 'The log is not readable by this account, so every reading of it goes through sudo grep with the a flag'
solution: |
  cd /home/learner/lab/diag-1
  rm -f modules.txt settings.txt entry.txt richer.txt
  echo "on the shelf:" > modules.txt
  psql -w -X -d learner -tA -F '|' -c "select name, default_version, installed_version is not null as installed from pg_available_extensions where name in ('auto_explain', 'pg_stat_statements', 'pg_walinspect') order by 1" >> modules.txt
  echo "versions each one ships:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select name, count(*) as installable_versions, count(*) filter (where trusted) as trusted from pg_available_extension_versions where name in ('pg_stat_statements', 'pg_walinspect') group by 1 order by 1" >> modules.txt
  echo "on disk:" >> modules.txt
  for M in auto_explain pg_stat_statements pg_walinspect; do printf '%s library=%s control=%s\n' "$M" "$(test -f /usr/lib/postgresql/18/lib/$M.so && echo yes || echo no)" "$(test -f /usr/share/postgresql/18/extension/$M.control && echo yes || echo no)"; done >> modules.txt
  echo "installing the one with no control file:" >> modules.txt
  psql -w -X -d learner -c "create extension auto_explain" 2>&1 | head -2 >> modules.txt
  echo "the three settings that load libraries:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select name, setting = '' as empty, context from pg_settings where name in ('shared_preload_libraries', 'session_preload_libraries', 'local_preload_libraries') order by 1" >> modules.txt
  echo "settings before any load:" > settings.txt
  psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'" >> settings.txt
  echo "after a load in the same session:" >> settings.txt
  psql -w -X -d learner -q -tAc "load 'auto_explain'" -c "select count(*) from pg_settings where name like 'auto_explain.%'" >> settings.txt
  echo "all of them:" >> settings.txt
  psql -w -X -d learner -q -tA -F '|' -c "load 'auto_explain'" -c "select name, setting, context from pg_settings where name like 'auto_explain.%' order by name" >> settings.txt
  echo "in a session that did not load it:" >> settings.txt
  psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'auto_explain.%'" >> settings.txt
  echo "where the entries go:" > entry.txt
  psql -w -X -d learner -tA -F '|' -c "select current_setting('log_destination'), current_setting('logging_collector'), coalesce(pg_current_logfile(), 'nothing')" >> entry.txt
  echo "the file itself:" >> entry.txt
  stat -c '%a %U:%G %n' /var/log/postgresql/postgresql-18-main.log >> entry.txt
  test -r /var/log/postgresql/postgresql-18-main.log && echo readable >> entry.txt || echo not_readable >> entry.txt
  echo "entries for a marker with the threshold left alone:" >> entry.txt
  B=$(sudo grep -ac 'dgt1a' /var/log/postgresql/postgresql-18-main.log); psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "select count(*) from dg1_t where id = 5 /* dgt1a */" > /dev/null; A=$(sudo grep -ac 'dgt1a' /var/log/postgresql/postgresql-18-main.log); echo "added $((A - B))" >> entry.txt
  echo "entries for a marker with the threshold at zero:" >> entry.txt
  B=$(sudo grep -ac 'dgt1b' /var/log/postgresql/postgresql-18-main.log); psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "select count(*) from dg1_t where id = 7 /* dgt1b */" > /dev/null; A=$(sudo grep -ac 'dgt1b' /var/log/postgresql/postgresql-18-main.log); echo "added $((A - B))" >> entry.txt
  echo "the entry:" >> entry.txt
  sudo grep -a -B 1 -A 3 "dgt1b" /var/log/postgresql/postgresql-18-main.log | tail -n 5 | sed -E 's/^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+ [A-Z]+ \[[0-9]+\]/TIME [PID]/; s/duration: [0-9.]+ ms/duration: D ms/; s/^\t//' >> entry.txt
  psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_analyze = on" -c "set auto_explain.log_timing = off" -c "set auto_explain.log_buffers = on" -c "select count(*) from dg1_t where id = 9 /* dgt1c */" > /dev/null
  echo "with the measured counts and the buffers:" > richer.txt
  sudo grep -a -A 5 "dgt1c" /var/log/postgresql/postgresql-18-main.log | tail -n 5 | sed -E 's/^\t//' >> richer.txt
  psql -w -X -q -d learner -tAc "load 'auto_explain'" -c "set auto_explain.log_min_duration = 0" -c "set auto_explain.log_analyze = on" -c "set auto_explain.log_timing = off" -c "set auto_explain.log_wal = on" -c "insert into dg1_t values (9001, 'tag9001') /* dgt1d */" > /dev/null
  echo "with the write ahead log line:" >> richer.txt
  sudo grep -a -A 3 "dgt1d" /var/log/postgresql/postgresql-18-main.log | tail -n 3 | sed -E 's/^\t//; s/bytes=[0-9]+/bytes=B/' >> richer.txt
  echo "four settings to read before turning it on:" >> richer.txt
  psql -w -X -d learner -q -tA -F '|' -c "load 'auto_explain'" -c "select name, setting from pg_settings where name in ('auto_explain.sample_rate', 'auto_explain.log_nested_statements', 'auto_explain.log_level', 'auto_explain.log_parameter_max_length') order by 1" >> richer.txt
  psql -w -X -q -d learner -c "drop table dg1_t"
  echo "tables left:" >> richer.txt
  psql -w -X -d learner -tAc "select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'dg1%'" >> richer.txt
checks:
  - name: "three modules and what each one is"
    run: cd /home/learner/lab/diag-1 && test -s modules.txt && cat modules.txt
    expect: |
      on the shelf:
      pg_stat_statements|1.12|f
      pg_walinspect|1.1|f
      versions each one ships:
      pg_stat_statements|9|0
      pg_walinspect|2|0
      on disk:
      auto_explain library=yes control=no
      pg_stat_statements library=yes control=yes
      pg_walinspect library=yes control=yes
      installing the one with no control file:
      ERROR:  extension "auto_explain" is not available
      HINT:  The extension must first be installed on the system where PostgreSQL is running.
      the three settings that load libraries:
      local_preload_libraries|t|user
      session_preload_libraries|t|superuser
      shared_preload_libraries|t|postmaster
  - name: "thirteen settings that come and go with the session"
    run: cd /home/learner/lab/diag-1 && test -s settings.txt && cat settings.txt
    expect: |
      settings before any load:
      0
      after a load in the same session:
      13
      all of them:
      auto_explain.log_analyze|off|superuser
      auto_explain.log_buffers|off|superuser
      auto_explain.log_format|text|superuser
      auto_explain.log_level|log|superuser
      auto_explain.log_min_duration|-1|superuser
      auto_explain.log_nested_statements|off|superuser
      auto_explain.log_parameter_max_length|-1|superuser
      auto_explain.log_settings|off|superuser
      auto_explain.log_timing|on|superuser
      auto_explain.log_triggers|off|superuser
      auto_explain.log_verbose|off|superuser
      auto_explain.log_wal|off|superuser
      auto_explain.sample_rate|1|superuser
      in a session that did not load it:
      0
  - name: "one plan in the log"
    run: cd /home/learner/lab/diag-1 && test -s entry.txt && cat entry.txt
    expect: |
      where the entries go:
      stderr|off|nothing
      the file itself:
      640 postgres:adm /var/log/postgresql/postgresql-18-main.log
      not_readable
      entries for a marker with the threshold left alone:
      added 0
      entries for a marker with the threshold at zero:
      added 1
      the entry:
      TIME [PID] learner@learner LOG:  duration: D ms  plan:
      Query Text: select count(*) from dg1_t where id = 7 /* dgt1b */
      Aggregate  (cost=4.17..4.17 rows=1 width=8)
        ->  Index Only Scan using dg1_t_pkey on dg1_t  (cost=0.14..4.16 rows=1 width=0)
              Index Cond: (id = 7)
  - name: "the same plan with more in it"
    run: cd /home/learner/lab/diag-1 && test -s richer.txt && cat richer.txt
    expect: |
      with the measured counts and the buffers:
      Aggregate  (cost=4.17..4.17 rows=1 width=8) (actual rows=1.00 loops=1)
        Buffers: shared hit=2
        ->  Index Only Scan using dg1_t_pkey on dg1_t  (cost=0.14..4.16 rows=1 width=0) (actual rows=1.00 loops=1)
              Index Cond: (id = 9)
              Heap Fetches: 0
      with the write ahead log line:
      Insert on dg1_t  (cost=0.00..0.01 rows=0 width=0) (actual rows=0.00 loops=1)
        WAL: records=2 bytes=B
        ->  Result  (cost=0.00..0.01 rows=1 width=36) (actual rows=1.00 loops=1)
      four settings to read before turning it on:
      auto_explain.log_level|log
      auto_explain.log_nested_statements|off
      auto_explain.log_parameter_max_length|-1
      auto_explain.sample_rate|1
      tables left:
      0
```

```task
id: p-dg-statements
title: "A cluster of your own with the statistics module preloaded"
folder: /home/learner/lab/diag-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/diag-2
  cd /home/learner/lab/diag-2
  rm -f refused.txt cluster.txt view.txt kept.txt
  if [ -d /home/learner/lab/diag-2/pgd ]; then /usr/lib/postgresql/18/bin/pg_ctl -D /home/learner/lab/diag-2/pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf /home/learner/lab/diag-2/pgd /home/learner/lab/diag-2/pg.log /home/learner/lab/diag-2/initdb.log
  rm -f /home/learner/lab/diag-2/.s.PGSQL.5441 /home/learner/lab/diag-2/.s.PGSQL.5441.lock
  psql -w -X -q -d learner -c "drop extension if exists pg_stat_statements" > /dev/null 2>&1
goal: |
  Install the statement statistics module here and watch it refuse to work, then start a cluster of your own with the library preloaded and read what the view records, writing four files in /home/learner/lab/diag-2. Use port 5441 and a socket in the task folder, and give the cluster sixteen megabytes of shared buffers. Clear out anything left from an earlier run first, and leave nothing running and nothing installed at the end.

  1. `refused.txt` -- the installed name, version and schema here, then what it created grouped by kind, then the first line of the error reading the view gives and the first line of the error the reset gives, then the number of settings it registered here, then the number of extensions of that name left once it is dropped.
  2. `cluster.txt` -- the exit status of initdb, the number of mentions of the module in the configuration file the new cluster wrote, the exit status of the start, the preload setting and port and shared buffers the new cluster reports, the five settings it registered there with their context, the number of extensions of that name installed there, and the first two lines of the error reading the view gives before anything is installed.
  3. `view.txt` -- the number of objects the install created there, whether the reset returned something, then after three statements of one shape and one of another the statement, calls and rows of every row in the view, then the calls and three booleans for the one with three calls, then the deallocation count and whether the reset time is set.
  4. `kept.txt` -- the statement cut to thirty four characters with its calls and rows for the three writes, the number of rows in the view, the exit status of the stop, what the clean stop left in the statistics directory, and then the extension count and relation count and the missing data directory that prove nothing is left.
hints:
  - 'The error the view gives here names the setting that would fix it, and the error the new cluster gives before the install is a different one'
  - 'pg_ctl takes server options with o in quotes, and the ones that matter are the port, the socket directory, the shared buffers and the preloaded library'
  - 'A reset returns a timestamp, so compare it against null rather than printing it'
  - 'A clean stop writes the statistics out beside the ordinary statistics file in the pg_stat directory of the data directory'
solution: |
  cd /home/learner/lab/diag-2
  rm -f refused.txt cluster.txt view.txt kept.txt
  echo "installing it here:" > refused.txt
  psql -w -X -q -d learner -c "create extension pg_stat_statements"
  psql -w -X -d learner -tA -F '|' -c "select extname, extversion, extnamespace::regnamespace from pg_extension where extname = 'pg_stat_statements'" >> refused.txt
  echo "what it created:" >> refused.txt
  psql -w -X -d learner -tA -F '|' -c "select case d.classid::regclass::text when 'pg_proc' then 'function' when 'pg_class' then 'relation' when 'pg_type' then 'type' else d.classid::regclass::text end as kind, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname = 'pg_stat_statements' group by 1 order by 1" >> refused.txt
  echo "reading the view:" >> refused.txt
  psql -w -X -d learner -c "select count(*) from pg_stat_statements" 2>&1 | head -2 >> refused.txt
  echo "resetting it:" >> refused.txt
  psql -w -X -d learner -c "select pg_stat_statements_reset()" 2>&1 | head -2 >> refused.txt
  echo "settings it registered here:" >> refused.txt
  psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'pg_stat_statements.%'" >> refused.txt
  psql -w -X -q -d learner -c "drop extension pg_stat_statements"
  echo "extensions left here:" >> refused.txt
  psql -w -X -d learner -tAc "select count(*) from pg_extension where extname = 'pg_stat_statements'" >> refused.txt
  /usr/lib/postgresql/18/bin/initdb -D /home/learner/lab/diag-2/pgd -U learner --auth=trust -E UTF8 > /home/learner/lab/diag-2/initdb.log 2>&1
  echo "initdb exit $?" > cluster.txt
  echo "mentions of the module in the configuration file:" >> cluster.txt
  grep -c 'pg_stat_statements' /home/learner/lab/diag-2/pgd/postgresql.conf >> cluster.txt
  /usr/lib/postgresql/18/bin/pg_ctl -D /home/learner/lab/diag-2/pgd -l /home/learner/lab/diag-2/pg.log -o "-p 5441 -c unix_socket_directories=/home/learner/lab/diag-2 -c shared_buffers=16MB -c shared_preload_libraries=pg_stat_statements -c logging_collector=off" start > /dev/null 2>&1
  echo "start exit $?" >> cluster.txt
  echo "what the new cluster has:" >> cluster.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tA -F '|' -c "select current_setting('shared_preload_libraries'), current_setting('port'), current_setting('shared_buffers')" >> cluster.txt
  echo "the settings it registered there:" >> cluster.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tA -F '|' -c "select name, setting, context from pg_settings where name like 'pg_stat_statements.%' order by 1" >> cluster.txt
  echo "extensions installed there:" >> cluster.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tAc "select count(*) from pg_extension where extname = 'pg_stat_statements'" >> cluster.txt
  echo "reading the view before installing it:" >> cluster.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -c "select count(*) from pg_stat_statements" 2>&1 | head -2 >> cluster.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -q -c "create extension pg_stat_statements" -c "create table dgs2_t (id int primary key, tag text not null)" -c "insert into dgs2_t select i, 'tag' || i from generate_series(1, 100) i"
  echo "objects the install created:" > view.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tAc "select count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname = 'pg_stat_statements'" >> view.txt
  echo "the reset returned something:" >> view.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tAc "select pg_stat_statements_reset() is not null" >> view.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -q -c "select count(*) from dgs2_t where id = 1" -c "select count(*) from dgs2_t where id = 2" -c "select count(*) from dgs2_t where id = 3" -c "select tag from dgs2_t where id = 4" > /dev/null
  echo "four statements, three rows:" >> view.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tA -F '|' -c "select query, calls, rows from pg_stat_statements order by query" >> view.txt
  echo "what else the row carries:" >> view.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tA -F '|' -c "select calls, total_exec_time > 0 as took_time, shared_blks_hit > 0 as hit_the_cache, queryid is not null as has_an_id from pg_stat_statements where query like 'select count%'" >> view.txt
  echo "the module's own accounting:" >> view.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tA -F '|' -c "select dealloc, stats_reset is not null as has_a_reset_time from pg_stat_statements_info" >> view.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -q -c "insert into dgs2_t values (101, 'tag101')" -c "update dgs2_t set tag = 'changed' where id = 101" -c "delete from dgs2_t where id = 101" > /dev/null
  echo "statements that are not selects:" > kept.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tA -F '|' -c "select left(query, 34) as statement, calls, rows from pg_stat_statements where query like '%dgs2_t%' and query not like 'select%' order by query" >> kept.txt
  echo "rows in the view now:" >> kept.txt
  psql -w -X -h /home/learner/lab/diag-2 -p 5441 -d postgres -tAc "select count(*) from pg_stat_statements" >> kept.txt
  /usr/lib/postgresql/18/bin/pg_ctl -D /home/learner/lab/diag-2/pgd -m fast stop > /dev/null 2>&1
  echo "stop exit $?" >> kept.txt
  echo "what a clean stop wrote:" >> kept.txt
  ls -1 /home/learner/lab/diag-2/pgd/pg_stat/ >> kept.txt
  rm -rf /home/learner/lab/diag-2/pgd /home/learner/lab/diag-2/pg.log /home/learner/lab/diag-2/initdb.log
  echo "left behind:" >> kept.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'dgs2%') as relations" >> kept.txt
  ls -d /home/learner/lab/diag-2/pgd >> kept.txt 2>&1
checks:
  - name: "the module that installs and then refuses"
    run: cd /home/learner/lab/diag-2 && test -s refused.txt && cat refused.txt
    expect: |
      installing it here:
      pg_stat_statements|1.12|public
      what it created:
      function|3
      relation|2
      type|4
      reading the view:
      ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
      resetting it:
      ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
      settings it registered here:
      0
      extensions left here:
      0
  - name: "a cluster with the library preloaded"
    run: cd /home/learner/lab/diag-2 && test -s cluster.txt && cat cluster.txt
    expect: |
      initdb exit 0
      mentions of the module in the configuration file:
      0
      start exit 0
      what the new cluster has:
      pg_stat_statements|5441|16MB
      the settings it registered there:
      pg_stat_statements.max|5000|postmaster
      pg_stat_statements.save|on|sighup
      pg_stat_statements.track|top|superuser
      pg_stat_statements.track_planning|off|superuser
      pg_stat_statements.track_utility|on|superuser
      extensions installed there:
      0
      reading the view before installing it:
      ERROR:  relation "pg_stat_statements" does not exist
      LINE 1: select count(*) from pg_stat_statements
  - name: "what the view records"
    run: cd /home/learner/lab/diag-2 && test -s view.txt && cat view.txt
    expect: |
      objects the install created:
      9
      the reset returned something:
      t
      four statements, three rows:
      select count(*) from dgs2_t where id = $1|3|3
      select pg_stat_statements_reset() is not null|1|1
      select tag from dgs2_t where id = $1|1|1
      what else the row carries:
      3|t|t|t
      the module's own accounting:
      0|t
  - name: "what it costs and where it is kept"
    run: cd /home/learner/lab/diag-2 && test -s kept.txt && cat kept.txt
    expect: |
      statements that are not selects:
      delete from dgs2_t where id = $1|1|1
      insert into dgs2_t values ($1, $2)|1|1
      update dgs2_t set tag = $1 where i|1|1
      rows in the view now:
      10
      stop exit 0
      what a clean stop wrote:
      pg_stat_statements.stat
      pgstat.stat
      left behind:
      1|0
      ls: cannot access '/home/learner/lab/diag-2/pgd': No such file or directory
```

```task
id: p-dg-wal
title: "Reading the log the server writes for itself"
folder: /home/learner/lab/diag-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/diag-3
  cd /home/learner/lab/diag-3
  rm -f walinspect.txt records.txt blocks.txt others.txt dg3.db dg3.db-wal dg3.db-shm
  psql -w -X -q -d learner -c "drop table if exists dg3_t" -c "drop table if exists dg3_mark" -c "drop extension if exists pg_walinspect" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table dg3_t (id int primary key, tag text not null)" -c "insert into dg3_t select i, 'tag' || i from generate_series(1, 200) i" -c "vacuum analyze dg3_t" -c "insert into dg3_t values (999, 'extra')" > /dev/null 2>&1
  mysql learner -e "drop table if exists dg3_m" > /dev/null 2>&1
  mysql learner -e "create table dg3_m (id int primary key, tag varchar(20)); insert into dg3_m select 1, 'a' union all select 2, 'b' union all select 3, 'c'" > /dev/null 2>&1
goal: |
  Install the log reading module, read a range of the write ahead log record by record and block by block, then ask the same questions of the other two engines, writing four files in /home/learner/lab/diag-3. The table dg3_t of two hundred rows and the MySQL table dg3_m of three are already there. Use a SQLite file named dg3.db in the same folder. Clear out anything left from an earlier run first, and leave nothing in any of the three engines at the end.

  1. `walinspect.txt` -- the installed name and version, the four functions with their argument count and whether they return a set, the first six columns of the single record function, then every function whose name starts with the same prefix with whether the public and the monitoring role and the server file reading role may run it, then one access control list, then the four settings that decide what is in the log.
  2. `records.txt` -- the error a start of zero gives and the error a start at the current position gives with the position masked, then whether the mark is the current position once the work is done, then the record types and counts for the three resource managers your statements produce, then the record type and description of the first three records of the table, then one record with its resource manager, record type, main data length, transaction and description with the transaction masked, then the block it names with the three numbers masked.
  3. `blocks.txt` -- the same range grouped by resource manager and record type from the block level function for the table and its index, then the fork with the number of blocks and the number of block references, then the number of block references carrying a full page image, then the first output column name of the summary function, then the summary by resource manager and the summary per record type, then the number of distinct transactions among the commit records.
  4. `others.txt` -- the performance schema variable and the refusal to change it, the digest and instrument counts, the number of tables in that schema, the command and handler counters for a session of your own, the three slow log variables, the three binary log variables and the status with the file and position masked, then the SQLite compile option and the eleven column names and the one row the statement table holds, then the journal mode before and after and the automatic checkpoint setting and a checkpoint and the page count, the two files that are not there, the mode back again with the row count, and then the counts and the missing file that prove nothing is left in any of the three engines.
hints:
  - 'A range needs a start you took before the work, so keep it in a one row table and update it in the statement before the insert'
  - 'The record level function has no file number column, so filter on the block reference text containing the number pg_relation_filenode returns'
  - 'The summary function has a quoted first output column, so give the function an alias list of nine names and use your own'
  - 'The transaction number and the file numbers change every run, so mask them with sed rather than printing them'
solution: |
  cd /home/learner/lab/diag-3
  rm -f walinspect.txt records.txt blocks.txt others.txt dg3.db
  echo "installing it:" > walinspect.txt
  psql -w -X -q -d learner -c "create extension pg_walinspect"
  psql -w -X -d learner -tA -F '|' -c "select extname, extversion from pg_extension where extname = 'pg_walinspect'" >> walinspect.txt
  echo "the four functions:" >> walinspect.txt
  psql -w -X -d learner -tA -F '|' -c "select p.proname, p.pronargs, p.proretset from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname = 'pg_walinspect' order by 1" >> walinspect.txt
  echo "the first six columns of one of them:" >> walinspect.txt
  psql -w -X -d learner -tAc "select pg_get_function_arguments(oid) from pg_proc where proname = 'pg_get_wal_record_info'" | tr ',' '\n' | sed -n '1,6p' >> walinspect.txt
  echo "who may run them:" >> walinspect.txt
  psql -w -X -d learner -tA -F '|' -c "select p.proname, has_function_privilege('public', p.oid, 'execute') as public, has_function_privilege('pg_monitor', p.oid, 'execute') as monitor, has_function_privilege('pg_read_server_files', p.oid, 'execute') as read_server_files from pg_proc p where p.proname like 'pg_get_wal%' order by 1" >> walinspect.txt
  echo "one access control list:" >> walinspect.txt
  psql -w -X -d learner -tAc "select array_to_string(proacl, ' ') from pg_proc where proname = 'pg_get_wal_stats'" >> walinspect.txt
  echo "what is in the log depends on:" >> walinspect.txt
  psql -w -X -d learner -tA -F '|' -c "select current_setting('wal_level'), current_setting('wal_segment_size'), current_setting('wal_compression'), current_setting('full_page_writes')" >> walinspect.txt
  echo "a start of zero:" > records.txt
  psql -w -X -d learner -tAc "select count(*) from pg_get_wal_records_info('0/0', pg_current_wal_lsn())" 2>&1 | head -1 >> records.txt
  echo "a start at the current position:" >> records.txt
  psql -w -X -d learner -tAc "select count(*) from pg_get_wal_records_info(pg_current_wal_lsn(), pg_current_wal_lsn())" 2>&1 | head -1 | sed -E 's#after [0-9A-F]+/[0-9A-F]+#after <wherever the server has got to>#' >> records.txt
  psql -w -X -q -d learner -c "create table dg3_mark (l pg_lsn)" -c "insert into dg3_mark values ('0/0')"
  psql -w -X -q -d learner -c "update dg3_mark set l = pg_current_wal_lsn()" -c "insert into dg3_t select i, 'tag' || i from generate_series(201, 400) i"
  echo "the mark is behind the end:" >> records.txt
  psql -w -X -d learner -tAc "select l = pg_current_wal_lsn() as mark_is_the_current_position from dg3_mark" >> records.txt
  echo "what the records are:" >> records.txt
  psql -w -X -d learner -tA -F '|' -c "select resource_manager, record_type, count(*) from pg_get_wal_records_info((select l from dg3_mark), pg_current_wal_lsn()) where resource_manager in ('Heap', 'Btree', 'Transaction') group by 1, 2 order by 1, 2" >> records.txt
  echo "the first three records of the table:" >> records.txt
  psql -w -X -d learner -tA -F '|' -c "select record_type, description from pg_get_wal_records_info((select l from dg3_mark), pg_current_wal_lsn()) where block_ref like '%/' || pg_relation_filenode('dg3_t') || ' fork main%' order by start_lsn limit 3" >> records.txt
  echo "one record in full:" >> records.txt
  psql -w -X -d learner -tA -F '|' -c "select resource_manager, record_type, main_data_length, xid, description from pg_get_wal_record_info((select l from dg3_mark))" | sed -E 's/\|[0-9]+\|old_xmax: [0-9]+/|<the transaction>|old_xmax: <the same transaction>/' >> records.txt
  echo "the block it names:" >> records.txt
  psql -w -X -d learner -tAc "select block_ref from pg_get_wal_record_info((select l from dg3_mark))" | sed -E 's#rel [0-9]+/[0-9]+/[0-9]+#rel <tablespace>/<database>/<the file for dg3_mark>#' >> records.txt
  echo "the same range block by block:" > blocks.txt
  psql -w -X -d learner -tA -F '|' -c "select resource_manager, record_type, count(*) from pg_get_wal_block_info((select l from dg3_mark), pg_current_wal_lsn(), false) where relfilenode in (pg_relation_filenode('dg3_t'), pg_relation_filenode('dg3_t_pkey')) group by 1, 2 order by 1, 2" >> blocks.txt
  echo "the fork and the blocks of the table:" >> blocks.txt
  psql -w -X -d learner -tA -F '|' -c "select relforknumber, count(distinct relblocknumber) as blocks, count(*) as block_references from pg_get_wal_block_info((select l from dg3_mark), pg_current_wal_lsn(), false) where relfilenode = pg_relation_filenode('dg3_t') group by 1 order by 1" >> blocks.txt
  echo "records carrying a full page image:" >> blocks.txt
  psql -w -X -d learner -tAc "select count(*) from pg_get_wal_block_info((select l from dg3_mark), pg_current_wal_lsn(), false) where relfilenode = pg_relation_filenode('dg3_t') and block_fpi_length > 0" >> blocks.txt
  echo "the summary's first column:" >> blocks.txt
  psql -w -X -d learner -tAc "select pg_get_function_arguments(oid) from pg_proc where proname = 'pg_get_wal_stats'" | tr ',' '\n' | sed -n '4p' >> blocks.txt
  echo "the summary by resource manager:" >> blocks.txt
  psql -w -X -d learner -tA -F '|' -c "select rm, calls from pg_get_wal_stats((select l from dg3_mark), pg_current_wal_lsn()) as s(rm, calls, cp, rs, rsp, fs, fsp, cs, csp) where rm in ('Heap', 'Btree', 'Transaction') order by rm" >> blocks.txt
  echo "and per record type:" >> blocks.txt
  psql -w -X -d learner -tA -F '|' -c "select rm, calls from pg_get_wal_stats((select l from dg3_mark), pg_current_wal_lsn(), true) as s(rm, calls, cp, rs, rsp, fs, fsp, cs, csp) where rm like 'Heap/%' or rm like 'Btree/%' or rm like 'Transaction/%' order by rm" >> blocks.txt
  echo "transactions among the commits:" >> blocks.txt
  psql -w -X -d learner -tAc "select count(distinct xid::text) from pg_get_wal_records_info((select l from dg3_mark), pg_current_wal_lsn()) where resource_manager = 'Transaction'" >> blocks.txt
  echo "the performance schema here:" > others.txt
  mysql learner -e "show variables like 'performance_schema'" >> others.txt
  mysql learner -e "set global performance_schema = on" >> others.txt 2>&1
  echo "what the tables hold:" >> others.txt
  mysql learner -e "select count(*) as digests from performance_schema.events_statements_summary_by_digest; select count(*) as instruments from performance_schema.setup_instruments" >> others.txt
  echo "tables in the schema:" >> others.txt
  mysql learner -e "select count(*) as performance_schema_tables from information_schema.tables where table_schema = 'performance_schema'" >> others.txt
  echo "the counters instead:" >> others.txt
  mysql learner -e "flush status; select count(*) as n from dg3_m where id < 3; select tag from dg3_m where id = 1; show session status like 'Com_select'" >> others.txt
  mysql learner -e "flush status; select count(*) as n from dg3_m where id < 3; show session status like 'Handler_read_key'" >> others.txt
  echo "the slow log:" >> others.txt
  mysql learner -e "show variables like 'slow_query_log'; show variables like 'long_query_time'; show variables like 'log_output'" >> others.txt
  echo "the log it writes for itself:" >> others.txt
  mysql learner -e "select @@log_bin as log_bin, @@binlog_format as format, @@sync_binlog as sync_binlog" >> others.txt
  mysql learner -e "show binary log status" | sed -E 's/binlog\.[0-9]+/binlog.<the newest file>/; s/\t[0-9]+\t/\t<the position>\t/' >> others.txt
  echo "statement counters in SQLite:" >> others.txt
  sqlite3 :memory: "select count(*) as stmtvtab from pragma_compile_options where compile_options like '%STMTVTAB%'" >> others.txt
  sqlite3 :memory: "select group_concat(name, ' ') from pragma_table_info('sqlite_stmt')" >> others.txt
  sqlite3 /home/learner/lab/diag-3/dg3.db "create table t (id integer primary key, name text)" "insert into t select value, 'row' || value from generate_series(1, 200)" "select count(*) from t where id < 50" "select sql, ro, nscan, nstep, run from sqlite_stmt" >> others.txt
  echo "its write ahead log:" >> others.txt
  sqlite3 /home/learner/lab/diag-3/dg3.db "pragma journal_mode" "pragma journal_mode = wal" "pragma journal_mode" >> others.txt
  sqlite3 /home/learner/lab/diag-3/dg3.db "pragma wal_autocheckpoint" "insert into t values (999, 'extra')" "pragma wal_checkpoint" "pragma page_count" >> others.txt
  ls -1 /home/learner/lab/diag-3/dg3.db-wal /home/learner/lab/diag-3/dg3.db-shm >> others.txt 2>&1
  sqlite3 /home/learner/lab/diag-3/dg3.db "pragma journal_mode = delete" "pragma journal_mode" "select count(*) from t" >> others.txt
  psql -w -X -q -d learner -c "drop table dg3_mark" -c "drop table dg3_t" -c "drop extension pg_walinspect"
  mysql learner -e "drop table dg3_m"
  rm -f /home/learner/lab/diag-3/dg3.db
  echo "left behind:" >> others.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'dg3%') as relations" >> others.txt
  mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'dg3%'" >> others.txt
  ls /home/learner/lab/diag-3/dg3.db >> others.txt 2>&1
checks:
  - name: "the module and who may run it"
    run: cd /home/learner/lab/diag-3 && test -s walinspect.txt && cat walinspect.txt
    expect: |
      installing it:
      pg_walinspect|1.1
      the four functions:
      pg_get_wal_block_info|3|t
      pg_get_wal_record_info|1|f
      pg_get_wal_records_info|2|t
      pg_get_wal_stats|3|t
      the first six columns of one of them:
      in_lsn pg_lsn
       OUT start_lsn pg_lsn
       OUT end_lsn pg_lsn
       OUT prev_lsn pg_lsn
       OUT xid xid
       OUT resource_manager text
      who may run them:
      pg_get_wal_block_info|f|f|t
      pg_get_wal_record_info|f|f|t
      pg_get_wal_records_info|f|f|t
      pg_get_wal_replay_pause_state|t|t|t
      pg_get_wal_resource_managers|t|t|t
      pg_get_wal_stats|f|f|t
      pg_get_wal_summarizer_state|t|t|t
      one access control list:
      learner=X/learner pg_read_server_files=X/learner
      what is in the log depends on:
      replica|16MB|off|on
  - name: "a range of the log record by record"
    run: cd /home/learner/lab/diag-3 && test -s records.txt && cat records.txt
    expect: |
      a start of zero:
      ERROR:  could not read WAL at LSN 0/0
      a start at the current position:
      ERROR:  could not find a valid record after <wherever the server has got to>
      the mark is behind the end:
      f
      what the records are:
      Btree|INSERT_LEAF|200
      Heap|HOT_UPDATE|1
      Heap|INSERT|199
      Heap|INSERT+INIT|1
      Transaction|COMMIT|2
      the first three records of the table:
      INSERT|off: 17, flags: 0x00
      INSERT|off: 18, flags: 0x00
      INSERT|off: 19, flags: 0x00
      one record in full:
      Heap|HOT_UPDATE|14|<the transaction>|old_xmax: <the same transaction>, old_off: 1, old_infobits: [], flags: 0x40, new_xmax: 0, new_off: 2
      the block it names:
      blkref #0: rel <tablespace>/<database>/<the file for dg3_mark> fork main blk 0
  - name: "the same range block by block"
    run: cd /home/learner/lab/diag-3 && test -s blocks.txt && cat blocks.txt
    expect: |
      the same range block by block:
      Btree|INSERT_LEAF|200
      Heap|INSERT|199
      Heap|INSERT+INIT|1
      the fork and the blocks of the table:
      0|2|200
      records carrying a full page image:
      0
      the summary's first column:
       OUT "resource_manager/record_type" text
      the summary by resource manager:
      Btree|200
      Heap|201
      Transaction|2
      and per record type:
      Btree/INSERT_LEAF|200
      Heap/HOT_UPDATE|1
      Heap/INSERT|199
      Heap/INSERT+INIT|1
      Transaction/COMMIT|2
      transactions among the commits:
      2
  - name: "the same question in the other engines"
    run: cd /home/learner/lab/diag-3 && test -s others.txt && cat others.txt
    expect: |
      the performance schema here:
      Variable_name	Value
      performance_schema	OFF
      ERROR 1238 (HY000) at line 1: Variable 'performance_schema' is a read only variable
      what the tables hold:
      digests
      0
      instruments
      0
      tables in the schema:
      performance_schema_tables
      114
      the counters instead:
      n
      2
      tag
      a
      Variable_name	Value
      Com_select	2
      n
      2
      Variable_name	Value
      Handler_read_key	1
      the slow log:
      Variable_name	Value
      slow_query_log	OFF
      Variable_name	Value
      long_query_time	10.000000
      Variable_name	Value
      log_output	FILE
      the log it writes for itself:
      log_bin	format	sync_binlog
      1	ROW	1
      File	Position	Binlog_Do_DB	Binlog_Ignore_DB	Executed_Gtid_Set
      binlog.<the newest file>	<the position>			
      statement counters in SQLite:
      1
      sql ncol ro busy nscan nsort naidx nstep reprep run mem
      49
      select sql, ro, nscan, nstep, run from sqlite_stmt|1|0|0|1
      its write ahead log:
      delete
      wal
      wal
      1000
      0|1|1
      2
      ls: cannot access '/home/learner/lab/diag-3/dg3.db-wal': No such file or directory
      ls: cannot access '/home/learner/lab/diag-3/dg3.db-shm': No such file or directory
      delete
      delete
      201
      left behind:
      1|0
      tables_left
      0
      ls: cannot access '/home/learner/lab/diag-3/dg3.db': No such file or directory
```
