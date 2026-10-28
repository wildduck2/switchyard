---
id: logging-settings
title: "Logging settings"
summary: "The four categories of logging parameter, turning the collector on and writing three formats at once, the line prefix, rotation, what gets logged and when, and loading the csvlog into a table."
minutes: 60
objectives:
  - "Turn the collector on and say where each destination's file is, from SQL and from the data directory."
  - "Read one error out of the text, csv and json forms of the same record."
  - "Build a log_line_prefix that identifies a line, and explain what %q does."
  - "Choose between log_min_duration_statement, log_duration and log_statement, and know what each one prints."
  - "Load a csvlog into the documented table and answer questions about a server's day with SQL."
---

A server with no log is a server you cannot be asked a question about. Every other lesson in this module reads the log for its evidence, and so far we have done that with `tail` on a file the postmaster was started with. That is the arrangement a packaged cluster does not use, and it is not the arrangement to run anything on.

This lesson is about the other one. Postgres can collect its own output into files it names and rotates, in three formats at once, with a prefix on every line that says which session wrote it. Two of those formats are machine readable, which means the end of this lesson is a log loaded into a table and queried with SQL rather than read with `grep`.

The settings themselves are ordinary parameters and most of them take a reload, which [[configuration]] covers as a subject of its own. What a log line means when something has gone wrong belongs to [[monitoring]]. Here the question is narrower: what does the server write down, where does it put it, and how do you get it back.

The work happens on a cluster of our own in `/home/learner/lab/lg-lab`, started on port 5530 with the compiled in defaults everywhere else, a one row table called `lk` and a twenty thousand row table called `av` with half its rows deleted.

```console runnable
$ cd /home/learner/lab/lg-lab
```

```console runnable
$ export PGHOST=/home/learner/lab/lg-lab PGPORT=5530 PGDATABASE=postgres
```

## Four categories and forty-four settings

The parameter catalogue groups logging into four categories, and the names are the four questions.

```console runnable
$ psql -c "select category, count(*) from pg_settings where category like 'Reporting%' group by 1 order by 1"
               category                | count 
---------------------------------------+-------
 Reporting and Logging / Process Title |     2
 Reporting and Logging / What to Log   |    22
 Reporting and Logging / When to Log   |     7
 Reporting and Logging / Where to Log  |    13
(4 rows)
```

Where to log is thirteen settings, of which four are the syslog arrangement nobody on this machine will use and one is the Windows event log. The other eight are the subject of the next two sections: the collector itself, the destination list, the directory, the file name pattern, the file mode and the three rotation settings.

```console runnable
$ psql -c "select name, setting, context from pg_settings where category = 'Reporting and Logging / Where to Log' order by name"
           name           |            setting             |  context   
--------------------------+--------------------------------+------------
 event_source             | PostgreSQL                     | postmaster
 log_destination          | stderr                         | sighup
 log_directory            | log                            | sighup
 log_file_mode            | 0600                           | sighup
 log_filename             | postgresql-%Y-%m-%d_%H%M%S.log | sighup
 log_rotation_age         | 1440                           | sighup
 log_rotation_size        | 10240                          | sighup
 log_truncate_on_rotation | off                            | sighup
 logging_collector        | off                            | postmaster
 syslog_facility          | local0                         | sighup
 syslog_ident             | postgres                       | sighup
 syslog_sequence_numbers  | on                             | sighup
 syslog_split_messages    | on                             | sighup
(13 rows)
```

Read the context column. The collector is a postmaster setting, so turning it on is a restart. Everything else in this category is a reload, which means a file name pattern or a rotation trigger can be changed on a running server.

When to log is seven settings and is the smallest category, which is misleading, because two of its members decide how much log a busy server produces more than anything else in the other three categories put together.

```console runnable
$ psql -c "select name, setting, context from pg_settings where category = 'Reporting and Logging / When to Log' order by name"
             name              | setting |  context  
-------------------------------+---------+-----------
 log_min_duration_sample       | -1      | superuser
 log_min_duration_statement    | -1      | superuser
 log_min_error_statement       | error   | superuser
 log_min_messages              | warning | superuser
 log_startup_progress_interval | 10000   | sighup
 log_statement_sample_rate     | 1       | superuser
 log_transaction_sample_rate   | 0       | superuser
(7 rows)
```

What to log is twenty two settings and is the one to read in full, because it is where the useful switches are and because four of its members are the debug print settings that nobody turns on and one of them, the application name, is not a logging setting at all except through the line prefix.

```console runnable
$ psql -c "select name, setting, context from pg_settings where category = 'Reporting and Logging / What to Log' order by name"
               name                | setting  |      context      
-----------------------------------+----------+-------------------
 application_name                  | psql     | user
 debug_pretty_print                | on       | user
 debug_print_parse                 | off      | user
 debug_print_plan                  | off      | user
 debug_print_rewritten             | off      | user
 log_autovacuum_min_duration       | 600000   | sighup
 log_checkpoints                   | off      | sighup
 log_connections                   |          | superuser-backend
 log_disconnections                | off      | superuser-backend
 log_duration                      | off      | superuser
 log_error_verbosity               | default  | superuser
 log_hostname                      | off      | sighup
 log_line_prefix                   | %m [%p]  | sighup
 log_lock_failures                 | off      | superuser
 log_lock_waits                    | off      | superuser
 log_parameter_max_length          | -1       | superuser
 log_parameter_max_length_on_error | 0        | user
 log_recovery_conflict_waits       | off      | sighup
 log_replication_commands          | off      | superuser
 log_statement                     | none     | superuser
 log_temp_files                    | -1       | superuser
 log_timezone                      | Etc/UTC  | sighup
(22 rows)
```

Note the two contexts that are not sighup. `log_connections` and `log_disconnections` are backend settings, which means they are fixed as a connection is made and a session cannot change its own. The rest of the superuser ones can be set in a session, which is how you turn one statement's logging up without touching the server.

The fourth category is two settings about the process titles, which is what `ps` shows.

```console runnable
$ psql -c "select name, setting from pg_settings where category = 'Reporting and Logging / Process Title' order by name"
         name         | setting 
----------------------+---------
 cluster_name         | 
 update_process_title | on
(2 rows)
```

## Nothing is being collected yet

This cluster was started with `pg_ctl -l boot.log`, which means the postmaster's standard error went to a file the shell opened and the server knows nothing about it. Ask the server where its log is and it has no answer.

```console runnable
$ psql -tAq -c "select coalesce(pg_current_logfile(), '<null>') as current_logfile"
<null>
```

The function reads a file in the data directory, and that file does not exist either.

```console runnable
$ psql -c "select pg_read_file('current_logfiles')"; echo "exit $?"
ERROR:  could not open file "current_logfiles" for reading: No such file or directory
exit 1
```

The error itself went to standard error, which is the file the shell opened, so the last two lines of `boot.log` are the error we just made.

```console runnable
$ tail -2 boot.log | sed -E 's/^[^]]+\] //'
ERROR:  could not open file "current_logfiles" for reading: No such file or directory
STATEMENT:  select pg_read_file('current_logfiles')
```

## Turning the collector on

Three parameters do it. The collector itself, the list of destinations, and a file name. The name is a `strftime` pattern by default, which gives one file per start, and we are going to use a fixed name instead because a fixed name is much easier to follow in a lesson and is also what a lot of real installations do when something else is rotating the files for them.

```console runnable
$ psql -q -c "alter system set logging_collector = on" -c "alter system set log_destination = 'stderr,csvlog,jsonlog'" -c "alter system set log_filename = 'pg.log'"
```

The collector is a postmaster setting, so this is a restart. After it, the data directory has a file listing one line per destination.

```console runnable
$ pg_ctl -D dd -l boot.log -m fast restart > /dev/null; sleep 1; cat dd/current_logfiles
stderr log/pg.log
csvlog log/pg.csv
jsonlog log/pg.json
```

The same three lines are available from SQL, which is the form a monitoring script wants. The function takes the name of a destination and returns the path of that destination's current file, relative to the data directory.

```console runnable
$ psql -tAq -c "select pg_current_logfile()" -c "select pg_current_logfile('csvlog')" -c "select pg_current_logfile('jsonlog')"
log/pg.log
log/pg.csv
log/pg.json
```

Three files, all of them mode 0600, which is `log_file_mode` and is the default for a reason. A log line can contain a statement, and a statement can contain anything.

```console runnable
$ ls -l dd/log | awk 'NR > 1 {print $1, $3, $9}'
-rw------- learner pg.csv
-rw------- learner pg.json
-rw------- learner pg.log
```

The text file begins where the log always begins, with the socket it is listening on and the line that says it is ready.

```console runnable
$ grep -E "listening on Unix|ready to accept" dd/log/pg.log | sed -E 's/^[^]]+\] //'
LOG:  listening on Unix socket "/home/learner/lab/lg-lab/.s.PGSQL.5530"
LOG:  database system is ready to accept connections
```

## One error in three formats

One error, made on purpose, is the clearest way to see what the three destinations do with the same record.

```console runnable
$ psql -c "select 1/0"; echo "exit $?"
ERROR:  division by zero
exit 1
```

The text form is two lines, which is the point people miss when they write a line based parser. The statement that caused the error is a separate line with its own severity tag, and it is there because `log_min_error_statement` is `error` by default.

```console runnable
$ tail -2 dd/log/pg.log | sed -E 's/^[^]]+\] //'
ERROR:  division by zero
STATEMENT:  select 1/0
```

The csv form of the same record is one line of twenty six fields. The timestamp, the process id, the session id and the virtual transaction id are masked here because they change every run, and everything else is exactly what the server wrote.

```console runnable
$ tail -1 dd/log/pg.csv | sed -E 's/^[^,]+,/<time>,/; s/,[0-9]{5,},/,<pid>,/; s/[0-9a-f]{6,}\.[0-9a-f]+/<session>/; s/[0-9-]{10} [0-9:]{8} UTC/<time>/; s/,[0-9]+\/[0-9]+,/,<vxid>,/'
<time>,"learner","postgres",<pid>,"[local]",<session>,1,"SELECT",<time>,<vxid>,0,ERROR,22012,"division by zero",,,,,,"select 1/0",,,"psql","client backend",,0
```

Count the commas. Eight of the twenty six fields are empty, because this record has no detail, no hint, no internal query and position, no context, no query position, no location and no leader process. They are still there, as empty fields, which is what makes the line loadable into a table with a fixed column list.

The json form is the same information again, with the field names in it and the empty fields left out altogether.

```console runnable
$ tail -1 dd/log/pg.json | sed -E 's/"timestamp":"[^"]*"/"timestamp":"<time>"/; s/"pid":[0-9]+/"pid":<pid>/; s/"session_id":"[^"]*"/"session_id":"<session>"/; s/"session_start":"[^"]*"/"session_start":"<time>"/; s/"vxid":"[^"]*"/"vxid":"<vxid>"/'
{"timestamp":"<time>","user":"learner","dbname":"postgres","pid":<pid>,"remote_host":"[local]","session_id":"<session>","line_num":1,"ps":"SELECT","session_start":"<time>","vxid":"<vxid>","txid":0,"error_severity":"ERROR","state_code":"22012","message":"division by zero","statement":"select 1/0","application_name":"psql","backend_type":"client backend","query_id":0}
```

That is the real difference between the two machine readable formats. The csv line always has twenty six fields and you have to know what the ninth one means. The json object has only the fields that have a value, and names them. Twenty six fields less the eight empty ones is eighteen, which is exactly the number of keys the object has.

```console runnable
$ tail -1 dd/log/pg.json | python3 -c 'import json,sys;d=json.load(sys.stdin);print(len(d));print(", ".join(sorted(d)))'
18
application_name, backend_type, dbname, error_severity, line_num, message, pid, ps, query_id, remote_host, session_id, session_start, state_code, statement, timestamp, txid, user, vxid
```

## What reaches the client and what reaches the log

A message going to the client and the same message going to the log are two separate decisions made by two separate parameters, and the defaults are not the same. Creating a table that already exists raises a notice, which psql prints.

```console runnable
$ B=$(wc -l < dd/log/pg.log); psql -c "create table if not exists lk (a int)"; sleep 0.5; echo "new log lines: $(( $(wc -l < dd/log/pg.log) - B ))"
NOTICE:  relation "lk" already exists, skipping
CREATE TABLE
new log lines: 0
```

The log line count did not move. `log_min_messages` is `warning`, and a notice is below a warning, so nothing was written down. The client gets a message the server's own log has no record of, which is worth knowing before you spend an afternoon looking for one.

Turn the threshold down one step and the reload says so.

```console runnable
$ psql -q -c "alter system set log_min_messages = 'notice'"; B=$(wc -l < dd/log/pg.log); pg_ctl -D dd reload > /dev/null; until [ "$(wc -l < dd/log/pg.log)" -gt "$B" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "log_min_messages" changed to "notice"
```

Now the same statement is logged.

```console runnable
$ B=$(wc -l < dd/log/pg.log); psql -q -c "create table if not exists lk (a int)" > /dev/null 2>&1; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //'
NOTICE:  relation "lk" already exists, skipping
```

Put it back. The reason the default is `warning` rather than `notice` is that plenty of ordinary application code raises notices by the thousand, and a log full of them is a log nobody reads.

```console runnable
$ psql -q -c "alter system reset log_min_messages"; B=$(wc -l < dd/log/pg.log); pg_ctl -D dd reload > /dev/null; until [ "$(wc -l < dd/log/pg.log)" -gt "$B" ]; do sleep 0.1; done; sleep 0.4; echo "reloaded"
reloaded
```

## The line prefix

Every line so far has had a timestamp and a process id in front of it, because that is what the default prefix asks for.

```console runnable
$ psql -tAq -c "select quote_literal(setting) as log_line_prefix from pg_settings where name = 'log_line_prefix'"
'%m [%p] '
```

Two placeholders is not much to go on. A line that says a statement took nine seconds is only useful if you can tell which user, which database and which application sent it, and all of those are placeholders you can add. The ones worth having are `%u` for the user, `%d` for the database, `%a` for the application name, `%h` for the host, `%e` for the SQLSTATE and `%x` for the transaction id.

```console runnable
$ psql -q -c "alter system set log_line_prefix = '%m [%p] %q%u@%d %a %h %e %x '"; B=$(wc -l < dd/log/pg.log); pg_ctl -D dd reload > /dev/null; until [ "$(wc -l < dd/log/pg.log)" -gt "$B" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[0-9-]{10} [0-9:.]+ UTC \[[0-9]+\]/<time> [<pid>]/'
<time> [<pid>] LOG:  received SIGHUP, reloading configuration files
<time> [<pid>] LOG:  parameter "log_line_prefix" changed to "%m [%p] %q%u@%d %a %h %e %x "
```

The interesting one is `%q`. It means stop here if this is not a client session, and it is why the two lines above have nothing after the process id even though the prefix asks for six more things. They were written by the postmaster, which has no user and no database.

A client session fills all of it in.

```console runnable
$ B=$(wc -l < dd/log/pg.log); psql -q -c "select 1/0" > /dev/null 2>&1; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[0-9-]{10} [0-9:.]+ UTC \[[0-9]+\]/<time> [<pid>]/'
<time> [<pid>] learner@postgres psql [local] 22012 0 ERROR:  division by zero
<time> [<pid>] learner@postgres psql [local] 22012 0 STATEMENT:  select 1/0
```

Read the prefix off that line. The user is learner, the database is postgres, the application is psql, the host is `[local]` because the connection came in over the socket, the SQLSTATE is 22012 which is division by zero, and the transaction id is 0 because a read only transaction never gets one.

A background process still cuts the prefix at `%q`, which the checkpointer will demonstrate if we ask it to log.

```console runnable
$ psql -q -c "alter system set log_checkpoints = on"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "checkpoint"; until [ "$(wc -l < dd/log/pg.log)" -gt "$B" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((B + 1)) dd/log/pg.log | head -1 | sed -E 's/^[0-9-]{10} [0-9:.]+ UTC \[[0-9]+\]/<time> [<pid>]/'
<time> [<pid>] LOG:  checkpoint starting: immediate force wait
```

That is a line with no user, no database and no application name, on a server whose prefix asks for all three, and the reason is one two character placeholder. Put the default back.

```console runnable
$ psql -q -c "alter system reset log_line_prefix" -c "alter system set log_checkpoints = off"; B=$(wc -l < dd/log/pg.log); pg_ctl -D dd reload > /dev/null; until [ "$(wc -l < dd/log/pg.log)" -gt "$B" ]; do sleep 0.1; done; sleep 0.4; echo "reloaded"
reloaded
```

## Rotation

Six settings say where the files go and when a new one is started.

```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('log_rotation_age', 'log_rotation_size', 'log_truncate_on_rotation', 'log_filename', 'log_directory', 'log_file_mode') order by name"
           name           | setting | unit | context 
--------------------------+---------+------+---------
 log_directory            | log     |      | sighup
 log_file_mode            | 0600    |      | sighup
 log_filename             | pg.log  |      | sighup
 log_rotation_age         | 1440    | min  | sighup
 log_rotation_size        | 10240   | kB   | sighup
 log_truncate_on_rotation | off     |      | sighup
(6 rows)
```

Two triggers, one of age and one of size, and both are reloadable. The defaults are one day and ten megabytes, whichever comes first, and the default file name has the date and the time in it so that each new file gets a name of its own. We replaced that pattern with a fixed name, which makes the next three commands much more interesting than they look.

There is a function to rotate on demand.

```console runnable
$ psql -tAq -c "select pg_rotate_logfile() as rotated"; sleep 1.5; ls -1 dd/log
t
pg.csv
pg.json
pg.log
```

It returned true, and the directory has exactly the same three files it had before. There is a control program form of the same request.

```console runnable
$ pg_ctl -D dd logrotate; sleep 2; ls -1 dd/log; cat dd/current_logfiles
server signaled to rotate log file
pg.csv
pg.json
pg.log
stderr log/pg.log
csvlog log/pg.csv
jsonlog log/pg.json
```

Also the same three files, and `current_logfiles` still names them. Nothing appears to have happened at all.

```console runnable
$ wc -l < dd/log/pg.log
24
```

Twenty four lines, with everything in it that was in it before the two rotations. Something did happen. The collector closed its files and opened them again, and because the name it computed was the same name, it opened the same file in append mode and carried on. That is the whole behaviour of a rotation with a fixed file name, and it is why an external rotation tool that renames the file and signals the server works, while one that truncates it does not.

Give the name a time in it and no signal is needed at all, because a collector whose file name has changed rotates on the reload.

```console runnable
$ psql -q -c "alter system set log_filename = 'pg-%H%M%S.log'"; pg_ctl -D dd reload > /dev/null; sleep 2; ls -1 dd/log | sed -E 's/pg-[0-9]{6}\./pg-<time>./'; cat dd/current_logfiles | sed -E 's/pg-[0-9]{6}\./pg-<time>./'
pg-<time>.csv
pg-<time>.json
pg-<time>.log
pg.csv
pg.json
pg.log
stderr log/pg-<time>.log
csvlog log/pg-<time>.csv
jsonlog log/pg-<time>.json
```

Three new files beside the old three, and `current_logfiles` now points at the new ones. The old files are still on the disk under their old names, which is what rotation is for.

That leaves `log_truncate_on_rotation`, which is the setting most people set in the wrong situation. It means overwrite the file rather than append to it, and the server applies it only when the rotation was caused by elapsed time and the name it computed is not the name it is already using. With a fixed file name neither of those is true, so the setting does nothing at all. Its real use is a repeating pattern: a file name of `postgresql-%H.log` with a rotation age of sixty minutes gives twenty four files, one per hour of the day, each overwritten the next time that hour comes round, which is a day of logs with no cleanup job.

Putting the fixed name back rotates once more for the same reason, and the line count is the proof of what a rotation onto an existing name does.

```console runnable
$ psql -q -c "alter system set log_filename = 'pg.log'"; pg_ctl -D dd reload > /dev/null; sleep 2; cat dd/current_logfiles; wc -l < dd/log/pg.log
stderr log/pg.log
csvlog log/pg.csv
jsonlog log/pg.json
26
```

Twenty six lines, which is the twenty four from before plus the two the rotation itself wrote. It appended.

## When to log a statement

Three parameters log statements and they are not alternatives, they are three different questions. The first one is the only one most servers need.

```console runnable
$ psql -q -c "alter system set log_min_duration_statement = 0"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "select count(*) from generate_series(1, 100000)" > /dev/null; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/duration: [0-9.]+ ms/duration: <n> ms/'
LOG:  duration: <n> ms  statement: select count(*) from generate_series(1, 100000)
```

`log_min_duration_statement` is a threshold in milliseconds, and zero means log every statement with how long it took. On a production server it is set to something like 250 or 1000 and is the single most useful logging setting there is, because the log then contains exactly the statements worth looking at and nothing else. Minus one, the default, turns it off.

The second one looks similar and is not.

```console runnable
$ psql -q -c "alter system reset log_min_duration_statement" -c "alter system set log_duration = on"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "select count(*) from generate_series(1, 100000)" > /dev/null; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/duration: [0-9.]+ ms/duration: <n> ms/'
LOG:  duration: <n> ms
```

`log_duration` prints the duration and not the statement. That is almost never what anybody wants on its own, and it exists because the statement text is also printed by `log_statement`, so the pair of them together gives you both halves without printing the text twice.

The third one is about the kind of statement rather than its duration.

```console runnable
$ psql -q -c "alter system reset log_duration" -c "alter system set log_statement = 'ddl'"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "create table st (a int)" -c "insert into st values (1)" -c "select * from st" -c "drop table st" > /dev/null; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //'
LOG:  statement: create table st (a int)
LOG:  statement: drop table st
```

`ddl` logs anything that changes the schema. `mod` logs those and anything that changes data, which is the setting to reach for when the question is who deleted the rows.

```console runnable
$ psql -q -c "alter system set log_statement = 'mod'"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "create table st (a int)" -c "insert into st values (1)" -c "select * from st" -c "drop table st" > /dev/null; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //'
LOG:  statement: create table st (a int)
LOG:  statement: insert into st values (1)
LOG:  statement: drop table st
```

`all` logs everything, including every select, which on a busy server is a great deal of log and some real overhead.

```console runnable
$ psql -q -c "alter system set log_statement = 'all'"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "create table st (a int)" -c "insert into st values (1)" -c "select * from st" -c "drop table st" > /dev/null; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //'
LOG:  statement: create table st (a int)
LOG:  statement: insert into st values (1)
LOG:  statement: select * from st
LOG:  statement: drop table st
```

Put it back to `none`. The thing to notice about all three of those settings is that they log the statement before it runs, which is why the lines appear in the order the statements were sent and have no duration on them. `log_min_duration_statement` logs after it runs, which is why it has one.

```console runnable
$ psql -q -c "alter system reset log_statement"; pg_ctl -D dd reload > /dev/null; sleep 1; echo "reloaded"
reloaded
```

Two servers out of three are too busy to log every statement over the threshold, and the three sampling settings exist for that.

```console runnable
$ psql -c "select name, setting, short_desc from pg_settings where name in ('log_min_duration_sample', 'log_statement_sample_rate', 'log_transaction_sample_rate') order by name" -P expanded=on
-[ RECORD 1 ]-----------------------------------------------------------------------------------------------------------------------------------------
name       | log_min_duration_sample
setting    | -1
short_desc | Sets the minimum execution time above which a sample of statements will be logged. Sampling is determined by "log_statement_sample_rate".
-[ RECORD 2 ]-----------------------------------------------------------------------------------------------------------------------------------------
name       | log_statement_sample_rate
setting    | 1
short_desc | Fraction of statements exceeding "log_min_duration_sample" to be logged.
-[ RECORD 3 ]-----------------------------------------------------------------------------------------------------------------------------------------
name       | log_transaction_sample_rate
setting    | 0
short_desc | Sets the fraction of transactions from which to log all statements.
```

The pair to understand is the first two. `log_min_duration_sample` is a second, lower threshold, and `log_statement_sample_rate` is the fraction of the statements over that threshold that get logged. So a server can log every statement over a second and one in a hundred of the statements over ten milliseconds, which is enough to see the shape of the fast traffic without writing it all down. The third setting picks whole transactions rather than statements and is a sampling profiler for an application rather than a logging setting.

## How much of an error

An error has more to it than a message, and `log_error_verbosity` decides how much of it is written down. Here is the same division by zero at both ends of the scale.

```console runnable
$ B=$(wc -l < dd/log/pg.log); psql -q -c "set log_error_verbosity = terse" -c "select 1/0" > /dev/null 2>&1; psql -q -c "set log_error_verbosity = verbose" -c "select 1/0" > /dev/null 2>&1; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/int\.c:[0-9]+/int.c:<line>/'
ERROR:  division by zero
STATEMENT:  select 1/0
ERROR:  22012: division by zero
LOCATION:  int4div, int.c:<line>
STATEMENT:  select 1/0
```

Terse gives the message. Verbose adds the SQLSTATE in front of the message and a `LOCATION` line naming the C function and the line number in the server's own source that raised it, which is of no use at all when the error is yours and is exactly what a bug report to the mailing list needs.

The `STATEMENT` line under an error is not part of the verbosity setting. It comes from `log_min_error_statement`, which is a severity of its own, and setting it above `error` takes those lines away.

```console runnable
$ B=$(wc -l < dd/log/pg.log); psql -q -c "set log_min_error_statement = panic" -c "select 1/0" > /dev/null 2>&1; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //'
ERROR:  division by zero
```

One line, no statement. Somebody has done this to a server you are debugging, and the symptom is an error log full of messages with nothing to say which query produced them.

## What to log besides statements

Connections are the first thing to turn on and the one that changed most recently. In this version `log_connections` is not a boolean, it is a list of the stages you want, and the default is empty.

```console runnable
$ psql -q -c "alter system set log_connections = 'all'" -c "alter system set log_disconnections = on"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "select 1" > /dev/null; sleep 0.8; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/setup total=[0-9.]+ ms, fork=[0-9.]+ ms, authentication=[0-9.]+ ms/setup total=<n> ms, fork=<n> ms, authentication=<n> ms/; s/session time: [0-9:.]+/session time: <t>/'
LOG:  connection received: host=[local]
LOG:  connection authenticated: user="learner" method=trust (/home/learner/lab/lg-lab/dd/pg_hba.conf:117)
LOG:  connection authorized: user=learner database=postgres application_name=psql
LOG:  connection ready: setup total=<n> ms, fork=<n> ms, authentication=<n> ms
LOG:  disconnection: session time: <t> user=learner database=postgres host=[local]
```

Four lines for one connection, because we asked for all four stages. Received is the socket accept, authenticated names the method and the line of `pg_hba.conf` that matched, authorized names the user and the database and the application, and ready reports how long the whole thing took broken into forking and authenticating. The fifth line is `log_disconnections`, which is a separate setting and prints how long the session lasted.

Most servers want less than that.

```console runnable
$ psql -q -c "alter system set log_connections = 'receipt'"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "select 1" > /dev/null; sleep 0.8; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/session time: [0-9:.]+/session time: <t>/'
LOG:  connection received: host=[local]
LOG:  disconnection: session time: <t> user=learner database=postgres host=[local]
```

`receipt` alone is the cheapest useful setting, because a connection storm shows up in it and nothing else is written. The authentication line is the one to add when you are debugging `pg_hba.conf`, and `setup_durations` is the one to add when connections are slow and you want to know which half is slow.

A sort that does not fit in `work_mem` writes temporary files, and `log_temp_files` logs them by size.

```console runnable
$ psql -q -c "alter system reset log_connections" -c "alter system reset log_disconnections" -c "alter system set log_temp_files = 0"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "set work_mem = '64kB'" -c "select count(*) from (select md5(g::text) from generate_series(1, 100000) g order by 1) x" > /dev/null; sleep 0.8; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/pgsql_tmp[0-9]+\./pgsql_tmp<pid>./'
LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp<pid>.1", size 4087808
STATEMENT:  select count(*) from (select md5(g::text) from generate_series(1, 100000) g order by 1) x
LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp<pid>.0", size 1400000
STATEMENT:  select count(*) from (select md5(g::text) from generate_series(1, 100000) g order by 1) x
```

Zero means log every one. The path is inside the default tablespace's temporary directory and the size is in bytes, and the statement that caused it is on the next line because an error is not the only thing that gets a `STATEMENT` line. Two files for one sort, which is what a merge sort does.

A session waiting for a lock is invisible unless you ask. `log_lock_waits` logs a wait that lasted longer than `deadlock_timeout`, which is one second by default and is turned down here so the lesson does not have to wait that long.

```console runnable
$ psql -q -c "alter system reset log_temp_files" -c "alter system set log_lock_waits = on" -c "alter system set deadlock_timeout = '200ms'"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); (psql -q -c "begin" -c "update lk set a = 2" -c "select pg_sleep(1.5)" -c "rollback" > /dev/null 2>&1) & sleep 0.5; psql -q -c "update lk set a = 3" > /dev/null 2>&1; wait; sleep 0.8; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/process [0-9]+/process <pid>/g; s/transaction [0-9]+/transaction <xid>/; s/after [0-9.]+ ms/after <n> ms/; s/lock: [0-9]+/lock: <pid>/; s/queue: [0-9]+/queue: <pid>/'
LOG:  process <pid> still waiting for ShareLock on transaction <xid> after <n> ms
DETAIL:  Process holding the lock: <pid>. Wait queue: <pid>.
CONTEXT:  while updating tuple (0,1) in relation "lk"
STATEMENT:  update lk set a = 3
LOG:  process <pid> acquired ShareLock on transaction <xid> after <n> ms
CONTEXT:  while updating tuple (0,1) in relation "lk"
STATEMENT:  update lk set a = 3
```

Seven lines, of which two are the ones to read. The first says somebody is still waiting and names the process holding the lock, and the fifth says the wait ended and how long it took. The rest is the statement that was waiting and the tuple it wanted, repeated under each. A log with the first and not the second is a session that is still waiting now.

The setting next to it is new in this version and covers the other outcome.

```console runnable
$ psql -q -c "alter system reset log_lock_waits" -c "alter system set log_lock_failures = on"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); (psql -q -c "begin" -c "select * from lk for update" -c "select pg_sleep(1.5)" -c "rollback" > /dev/null 2>&1) & sleep 0.5; psql -q -c "select * from lk for update nowait" > /dev/null 2>&1; wait; sleep 0.8; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/process [0-9]+/process <pid>/g; s/transaction [0-9]+/transaction <xid>/; s/lock: [0-9]+/lock: <pid>/'
LOG:  process <pid> could not obtain ShareLock on transaction <xid>
DETAIL:  Process holding the lock: <pid>, Wait queue: .
STATEMENT:  select * from lk for update nowait
ERROR:  could not obtain lock on row in relation "lk"
STATEMENT:  select * from lk for update nowait
```

`log_lock_failures` logs a lock that was not taken rather than one that was waited for, which is what `nowait` does. The process holding the lock is named in the same way, and the error the client got is logged under it.

## The parameters of a prepared statement

A statement with parameters in it logs as the statement, with the parameters left out. That is a safety decision and it is the right default, and it is also the reason a logged error is sometimes impossible to reproduce.

```console runnable
$ psql -q -c "alter system reset log_lock_failures" -c "alter system reset deadlock_timeout" -c "alter system set log_parameter_max_length_on_error = 100"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); printf 'select 1 / $1::int \\bind 0 \\g\n' | psql -q > /dev/null 2>&1; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //'
ERROR:  division by zero
CONTEXT:  unnamed portal with parameters: $1 = '0'
STATEMENT:  select 1 / $1::int 
```

`log_parameter_max_length_on_error` is the number of bytes of each parameter to include when a statement fails, and zero, the default, means none. With it set, the error gains a `CONTEXT` line naming the portal and the value, and the division by zero becomes a thing you can repeat.

Without it, the same failure says only what the statement was.

```console runnable
$ psql -q -c "alter system reset log_parameter_max_length_on_error"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); printf 'select 1 / $1::int \\bind 0 \\g\n' | psql -q > /dev/null 2>&1; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //'
ERROR:  division by zero
STATEMENT:  select 1 / $1::int 
```

There is a second setting with almost the same name for the lines that are not errors.

```console runnable
$ psql -q -c "alter system set log_min_duration_statement = 0" -c "alter system set log_parameter_max_length = 100"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); printf 'select pg_sleep($1::float8) \\bind 0.01 \\g\n' | psql -q > /dev/null 2>&1; sleep 0.6; tail -n +$((B + 1)) dd/log/pg.log | sed -E 's/^[^]]+\] //; s/duration: [0-9.]+ ms/duration: <n> ms/'
LOG:  duration: <n> ms  parse <unnamed>: select pg_sleep($1::float8) 
LOG:  duration: <n> ms  bind <unnamed>: select pg_sleep($1::float8) 
DETAIL:  Parameters: $1 = '0.01'
LOG:  duration: <n> ms  execute <unnamed>: select pg_sleep($1::float8) 
DETAIL:  Parameters: $1 = '0.01'
```

`log_parameter_max_length` covers the duration lines, and with it set an extended protocol statement logs three lines rather than one, because the parse and the bind and the execute are three round trips and each of them is timed separately. The `DETAIL` under the bind and the execute is the parameter. This is what a logged statement from a real application driver looks like, and it is why a log from psql and a log from an application are so hard to compare.

## What autovacuum writes

Autovacuum logs nothing by default, because `log_autovacuum_min_duration` is ten minutes and almost no vacuum takes that long. Zero logs all of them, and the record is one line with a dozen indented continuation lines under it.

```console runnable
$ psql -q -c "alter system reset log_min_duration_statement" -c "alter system reset log_parameter_max_length" -c "alter system set log_autovacuum_min_duration = 0"; pg_ctl -D dd reload > /dev/null; sleep 1; B=$(wc -l < dd/log/pg.log); psql -q -c "alter table av set (autovacuum_enabled = on, autovacuum_vacuum_threshold = 10)" > /dev/null; I=0; while [ $I -lt 40 ]; do if grep -q "automatic vacuum" dd/log/pg.log; then break; fi; sleep 1; I=$((I + 1)); done; sleep 1; grep -A2 "automatic vacuum" dd/log/pg.log | sed -E 's/^[^]]+\] //'
LOG:  automatic vacuum of table "postgres.public.av": index scans: 0
	pages: 0 removed, 167 remain, 167 scanned (100.00% of total), 0 eagerly scanned
	tuples: 10000 removed, 10000 remain, 0 are dead but not yet removable
```

The first three lines are the ones to read. The table is named in full, the index scan count is the thing to watch because more than one means the dead tuple store filled up, and the tuples line says how much work it found to do. The rest of the record is rates and timings that depend on the machine.

```console runnable
$ psql -q -c "alter system reset log_autovacuum_min_duration"; pg_ctl -D dd reload > /dev/null; sleep 1; echo "reloaded"
reloaded
```

## The process titles

The two settings in the fourth category change what `ps` shows rather than what is logged, and one of them is worth setting on any machine with more than one cluster on it.

```console runnable
$ psql -q -c "alter system set cluster_name = 'lg'"; pg_ctl -D dd -l boot.log -m fast restart > /dev/null; sleep 1; ps -eo args | grep "^postgres: lg:" | head -8
postgres: lg: logger 
postgres: lg: io worker 0
postgres: lg: io worker 1
postgres: lg: io worker 2
postgres: lg: checkpointer 
postgres: lg: background writer 
postgres: lg: walwriter 
postgres: lg: autovacuum launcher 
```

`cluster_name` goes into every process title, which is how you tell two clusters apart in a process listing. It is a postmaster setting, so this was a restart, and it also goes into `%C` in the line prefix if you want it in the log as well. The other setting, `update_process_title`, is on by default and makes a backend rewrite its title with the command it is running, which is what makes `ps` a usable poor man's activity view.

## Reading the log with SQL

The csv format exists so that a log can be loaded into a table, and the documentation ships the `create table` statement for it. Everything from here on is one day of a server's log answered with queries rather than with `grep`.

A fresh set of files makes the exercise readable, so the file name changes and the server restarts into a log with nothing in it but the startup lines. Statement logging and connection receipts go on at the same time so that there is something to count.

```console runnable
$ psql -q -c "alter system reset cluster_name" -c "alter system set log_filename = 'read.log'" -c "alter system set log_min_duration_statement = 0" -c "alter system set log_connections = 'receipt'"; pg_ctl -D dd -l boot.log -m fast restart > /dev/null; sleep 1.5; cat dd/current_logfiles
stderr log/read.log
csvlog log/read.csv
jsonlog log/read.json
```

Three statements, one of which fails, is enough traffic.

```console runnable
$ psql -q -c "select count(*) from lk" > /dev/null; psql -q -c "select 1/0" > /dev/null 2>&1; psql -q -c "create table if not exists lk (a int)" > /dev/null 2>&1; sleep 0.8; wc -l < dd/log/read.csv
12
```

Twelve lines in the csv file. Now the table. This is the definition from the documentation, column for column, and the primary key on the session and the line number is in it because those two together identify a log line.

```console runnable
$ psql -q -c "create table postgres_log (log_time timestamp(3) with time zone, user_name text, database_name text, process_id integer, connection_from text, session_id text, session_line_num bigint, command_tag text, session_start_time timestamp with time zone, virtual_transaction_id text, transaction_id bigint, error_severity text, sql_state_code text, message text, detail text, hint text, internal_query text, internal_query_pos integer, context text, query text, query_pos integer, location text, application_name text, backend_type text, leader_pid integer, query_id bigint, primary key (session_id, session_line_num))"
```

The load is one `copy`.

```console runnable
$ psql -c "copy postgres_log from '/home/learner/lab/lg-lab/dd/log/read.csv' with csv"
COPY 15
```

Fifteen rows. Note that the number is not the twelve the file had a moment ago, because the server went on logging while we created the table, which is the first thing to know about reading a log on the server that is writing it.

Now the questions. How much of this log is a problem?

```console runnable
$ psql -c "select error_severity, count(*) from postgres_log group by 1 order by 2 desc, 1"
 error_severity | count 
----------------+-------
 LOG            |    14
 ERROR          |     1
(2 rows)
```

One error in fifteen lines. The error row has everything the text log had and more.

```console runnable
$ psql -c "select user_name, database_name, connection_from, command_tag, error_severity, sql_state_code, message, query, application_name, backend_type from postgres_log where sql_state_code <> '00000' order by session_line_num" -P expanded=on
-[ RECORD 1 ]----+-----------------
user_name        | learner
database_name    | postgres
connection_from  | [local]
command_tag      | SELECT
error_severity   | ERROR
sql_state_code   | 22012
message          | division by zero
query            | select 1/0
application_name | psql
backend_type     | client backend
```

That is the whole of a diagnosis in one row. The user, the database, the command tag, the SQLSTATE, the message, the statement that caused it, the application that sent it and the kind of backend it was. Finding the same information in a text log means reading two lines and knowing which session id they belong to.

The duration lines are in there too, which is how a slow statement report gets written.

```console runnable
$ psql -c "select session_line_num, left(message, 46) as message from postgres_log where message like 'duration:%' order by log_time limit 4" | sed -E 's/duration: [0-9.]+ ms/duration: <n> ms/'
 session_line_num |                    message                     
------------------+------------------------------------------------
                2 | duration: <n> ms  statement: select count(*)
                2 | duration: <n> ms  statement: create table if
                2 | duration: <n> ms  statement: create table po
(3 rows)
```

The session line number is 2 in all three of them because each of those statements came from its own psql, which is also a lesson about counting anything per session when every connection is short lived.

The rows with no user in them are the ones a text log makes hardest to pick out.

```console runnable
$ psql -c "select coalesce(user_name, '<none>') as user_name, coalesce(backend_type, '<none>') as backend_type, count(*) from postgres_log group by 1, 2 order by 3 desc, 1"
 user_name |  backend_type   | count 
-----------+-----------------+-------
 <none>    | postmaster      |     5
 <none>    | not initialized |     5
 learner   | client backend  |     4
 <none>    | startup         |     1
(4 rows)
```

Five lines from the postmaster, five from processes that had not finished starting up, one from the startup process, and four from an actual client. On a quiet server most of the log is the server talking to itself.

## The same log as json

The json file holds the same records with the fields named, which `jsonb` can load without a column list at all.

```console runnable
$ psql -q -c "create table jlog as select line::jsonb as j from regexp_split_to_table(pg_read_file('/home/learner/lab/lg-lab/dd/log/read.json'), e'\n') as line where line <> ''"; psql -tAq -c "select count(*) from jlog"
25
```

Twenty five objects where the csv had fifteen rows, for the same reason as before: the file kept growing while the earlier queries ran. The grouping is the same query with a different spelling.

```console runnable
$ psql -c "select j->>'error_severity' as error_severity, count(*) from jlog group by 1 order by 2 desc, 1"
 error_severity | count 
----------------+-------
 LOG            |    24
 ERROR          |     1
(2 rows)
```

And the error record is one object with its fields where you left them.

```console runnable
$ psql -c "select j->>'error_severity' as error_severity, j->>'state_code' as state_code, j->>'message' as message, j->>'statement' as statement, j->>'backend_type' as backend_type, (select count(*) from jsonb_object_keys(j) k) as keys from jlog where j->>'state_code' = '22012'" -P expanded=on
-[ RECORD 1 ]--+-----------------
error_severity | ERROR
state_code     | 22012
message        | division by zero
statement      | select 1/0
backend_type   | client backend
keys           | 18
```

That is the trade. The csv needs a twenty six column table and gives you a real timestamp, real integers and a primary key. The json needs nothing and gives you every field as text inside one column. For a log you are going to query more than once, load the csv. For a log somebody has sent you, the json is one statement away from being queryable.

## The same job in MySQL

MySQL draws the line in a completely different place. There is no single collector and no destination list. There are three separate logs with three separate switches, and the error log is not one of the things you turn on because it is always on.

```console runnable
$ mysql -e "show variables where variable_name in ('log_error','log_error_verbosity','log_error_services','log_error_suppression_list','log_output','log_timestamps','general_log','general_log_file','slow_query_log','slow_query_log_file','long_query_time','log_queries_not_using_indexes','log_throttle_queries_not_using_indexes','log_slow_admin_statements','log_slow_replica_statements','log_slow_extra','log_raw')"
Variable_name	Value
general_log	OFF
general_log_file	/var/lib/mysql/node1.log
log_error	/var/log/mysql/error.log
log_error_services	log_filter_internal; log_sink_internal
log_error_suppression_list	
log_error_verbosity	2
log_output	FILE
log_queries_not_using_indexes	OFF
log_raw	OFF
log_slow_admin_statements	OFF
log_slow_extra	OFF
log_slow_replica_statements	OFF
log_throttle_queries_not_using_indexes	0
log_timestamps	UTC
long_query_time	10.000000
slow_query_log	OFF
slow_query_log_file	/var/lib/mysql/node1-slow.log
```

Seventeen variables, and the first thing to notice is that two of the three logs are off. The error log, the third row, is a path rather than a switch, because it is always on. `log_output` is the destination for the other two and is `FILE` here, and the one value it can take that Postgres has no equivalent of is `TABLE`.

The error log has a plugin architecture under it, which is the part with no Postgres parallel at all.

```console runnable
$ mysql -e "select @@log_error_services as log_error_services, (select count(*) from mysql.component) as components, @@performance_schema as performance_schema, (select count(*) from performance_schema.error_log) as error_log_rows"
log_error_services	components	performance_schema	error_log_rows
log_filter_internal; log_sink_internal	0	0	0
```

Two components, a filter and a sink, in a pipeline. Swapping the sink for `log_sink_json` writes the error log as json, and adding a second sink writes it twice. The components table is empty because both of those are built in. The row count of nought from the error log table is the other half of the arrangement: the last few thousand error log entries are also readable as a table, but only while the performance schema is on, and on this server it is off.

```console runnable
$ mysql -e "select ordinal_position, column_name, data_type from information_schema.columns where table_schema = 'performance_schema' and table_name = 'error_log' order by 1"
ORDINAL_POSITION	COLUMN_NAME	DATA_TYPE
1	LOGGED	timestamp
2	THREAD_ID	bigint
3	PRIO	enum
4	ERROR_CODE	varchar
5	SUBSYSTEM	varchar
6	DATA	text
```

Six columns, and `DATA` is the message. When the performance schema is on, that table is the closest thing MySQL has to the csvlog, with the difference that it holds only the error log and only what is still in the ring buffer.

The general log is every statement, which is `log_statement = all` with no threshold and no sampling.

```console runnable
$ mysql -e "set global log_output = 'TABLE'; set global general_log = on" && mysql learner -e "select count(*) from information_schema.tables where table_schema = 'learner'" > /dev/null && mysql -e "set global general_log = off" && mysql -e "select command_type, left(argument, 52) as argument from mysql.general_log where command_type <> 'Quit' and argument not like '%general_log%' and argument not like '%version_comment%' order by event_time, thread_id"
command_type	argument
Connect	learner@localhost on learner using Socket
Query	select count(*) from information_schema.tables where
Connect	learner@localhost on  using Socket
```

With `log_output` set to `TABLE` the rows land in `mysql.general_log`, which is a table you can query, and that is genuinely nicer than loading a csv file. The price is that the general log is all or nothing, so on a busy server it is a tool you turn on for a minute at a time. Note the third row, a connection logged after the statement that turned the log off had already run, which is the same ordering problem as reading a Postgres log on a running server.

The slow log is the one that corresponds to `log_min_duration_statement`, with the threshold in seconds rather than milliseconds.

```console runnable
$ mysql -e "truncate table mysql.general_log; set global long_query_time = 0.2; set global slow_query_log = on" && mysql learner -e "select sleep(0.3)" > /dev/null && mysql -e "set global slow_query_log = off" && mysql -e "select user_host, query_time, rows_sent, rows_examined, sql_text from mysql.slow_log" | sed -E 's/00:00:[0-9]{2}\.[0-9]+/<duration>/'
user_host	query_time	rows_sent	rows_examined	sql_text
learner[learner] @ localhost []	<duration>	1	1	select sleep(0.3)
```

One row, with the query time, how many rows it sent and how many it examined. The last two are the useful part and Postgres does not log them, because this log line is the thing the MySQL tooling is built around.

The setting beside it has no Postgres equivalent either.

```console runnable
$ mysql -e "truncate table mysql.slow_log; set global long_query_time = 10; set global log_queries_not_using_indexes = on; set global slow_query_log = on" && mysql learner -e "create table lgx (a int); insert into lgx values (1), (2), (3); select count(*) from lgx where a = 2" > /dev/null && mysql -e "set global slow_query_log = off; set global log_queries_not_using_indexes = off" && mysql -e "select query_time, rows_examined, sql_text from mysql.slow_log" | sed -E 's/00:00:[0-9]{2}\.[0-9]+/<duration>/'
query_time	rows_examined	sql_text
<duration>	3	select count(*) from lgx where a = 2
```

`log_queries_not_using_indexes` puts a statement in the slow log for not using an index, whatever it took, which is why this row is in a log whose threshold is ten seconds and whose query took no time at all. On a server with small tables it fills the log with nothing, and `log_throttle_queries_not_using_indexes` exists to cap it.

Turn both off and put the destination back.

```console runnable
$ mysql -e "truncate table mysql.slow_log; set global log_output = 'FILE'" && mysql learner -e "drop table lgx" && mysql -e "select @@log_output as log_output, @@general_log as general_log, @@slow_query_log as slow_query_log, @@long_query_time as long_query_time, (select count(*) from mysql.general_log) as general_rows, (select count(*) from mysql.slow_log) as slow_rows"
log_output	general_log	slow_query_log	long_query_time	general_rows	slow_rows
FILE	0	0	10.000000	0	0
```

The error log itself is a file owned by the server account, which is why reading it needs a privilege that reading a Postgres log does not.

```console runnable
$ sudo -n stat -c '%a %U %n' /var/log/mysql/error.log; sudo -n grep 'ready for connections' /var/log/mysql/error.log | tail -1 | sed -E 's/^[0-9T:.+-]+Z? [0-9]+/<time> <pid>/; s/\[MY-[0-9]+\]/[MY-<n>]/; s/port: [0-9]+/port: <port>/'
640 mysql /var/log/mysql/error.log
<time> <pid> [System] [MY-<n>] [Server] /usr/sbin/mysqld: ready for connections. Version: '8.4.11-0ubuntu0.26.04.1'  socket: '/var/run/mysqld/mysqld.sock'  port: <port>  (Ubuntu).
```

The line to look for is that one. Postgres writes the equivalent as two lines, the socket and the ready line, and MySQL puts the version, the socket and the port into one.

## And in SQLite

There is no server, so there is no log. What there is instead is two things the shell can turn on for one session, and both of them are about what the library is doing rather than what it has done.

```console runnable
$ rm -f sq.db; sqlite3 sq.db "create table t (a int unique)" "insert into t values (1)" ".log stdout" "insert into t values (1)"; echo "exit $?"
(2067) abort at 10 in [insert into t values (1)]: UNIQUE constraint failed: t.a
Error: stepping, UNIQUE constraint failed: t.a (19)
exit 19
```

`.log stdout` sends the library's own error callback to the terminal, and the line it prints is more specific than the error the shell prints underneath it. It has the extended result code in brackets, which is the detail the ordinary code loses, the statement that failed, and where in the statement it gave up. For an application the same callback is a function you register, and it is the only logging an embedded database has.

The other one is a statement trace.

```console runnable
$ sqlite3 sq.db ".trace stdout" "insert into t values (2)" "select count(*) from t"
insert into t values (2);
select count(*) from t;
2
```

`.trace stdout` echoes every statement as it is prepared, which is the general log of this library. It also echoes the statements the shell itself runs, which is why a trace left on for a `.schema` is noisy.

The expanded form fills in the parameters.

```console runnable
$ sqlite3 sq.db ".param set :a 7" ".trace --expanded stdout" "insert into t values (:a)" "select a from t order by a"
SELECT value FROM temp.sqlite_parameters WHERE key=':a';
insert into t values (7);
select a from t order by a;
1
2
7
```

That is `log_parameter_max_length` with the safety taken off. The first line is the shell looking up its own parameter table, and the second is the statement with the seven in it rather than a placeholder, which is what makes a trace reproducible and also what makes it something you do not leave running where it can be read.

## What to remember

The collector is a postmaster setting and everything else about logging is a reload, so turning logging on is the one change in this lesson that costs a restart.

With the collector off the server does not know where its own output is going, and `pg_current_logfile()` returns null.

One destination is one file. Three destinations are three files with the same stem and three suffixes, all listed in `current_logfiles` and all readable from SQL.

A csv record always has twenty six fields and the json record of the same line has only the fields that are not empty, which is why the key count of a json record tells you what kind of record it is.

The client threshold and the log threshold are different parameters with different defaults, so a notice reaches the client and not the log.

`%q` in the line prefix cuts everything after it for a process with no session, which is why the checkpointer's lines look so bare on a server whose prefix asks for a user and a database.

A rotation with a fixed file name reopens the same file, and `log_truncate_on_rotation` only ever applies when elapsed time produced a name that is not the one in use.

`log_min_duration_statement` is the threshold worth setting on any server, `log_duration` is its time without its text, and `log_statement` is about the kind of statement rather than its cost.

An error loses its `STATEMENT` line to `log_min_error_statement` and gains a SQLSTATE and a source location to `log_error_verbosity`, and neither of those is the setting the other one looks like.

Parameters are left out of a logged statement unless you ask for them, with one setting for the failures and another for the durations.

The csvlog loads into a documented twenty six column table with one `copy`, and from there a day of a server's log is an ordinary query.

```quiz
id: lg-q1
question: The collector is off and the server was started with its output going to a file the shell opened. What does pg_current_logfile() return?
options:
  - text: Null, because the server does not know where its own output is going.
    correct: true
  - text: The path of the file the shell opened, which the postmaster can read from its own file descriptor.
    why: The server has no idea what is on the other end of its standard error. The function reads current_logfiles, which only the collector writes.
  - text: An error, because the function needs the collector.
    why: It returns null rather than failing. The error in the lesson came from reading the file directly, not from calling the function.
  - text: The string stderr, which is the value of log_destination.
    why: The function returns a path or nothing. The destination list is a separate setting.
explain: without the collector there is no current_logfiles file and the function has nothing to report
```

```quiz
id: lg-q2
question: log_destination is set to stderr,csvlog,jsonlog and the collector is on. How many files is the server writing?
options:
  - text: Three, one per destination, all in the log directory and all named from log_filename.
    correct: true
  - text: One, because the destinations are formats of the same file.
    why: Each destination gets its own file. The data directory's current_logfiles lists all three.
  - text: Two, because stderr is not a file.
    why: With the collector on, stderr is a file like the other two. Without the collector it would be whatever the shell gave the postmaster.
  - text: Three, but only the one named by log_filename can be read with pg_current_logfile.
    why: The function takes the destination name as an argument and returns the path of any of them.
explain: one file per destination, with the suffix changed, all listed in current_logfiles
```

```quiz
id: lg-q3
question: What does the %q placeholder do in log_line_prefix?
options:
  - text: Everything after it is left out when the line comes from a process with no session, such as the postmaster or the checkpointer.
    correct: true
  - text: It quotes the next placeholder so that a value containing a space does not break a parser.
    why: Nothing in the prefix is quoted. The csv and json destinations exist for the parsing problem.
  - text: It prints the query that produced the line.
    why: The statement is logged as a line of its own, controlled by log_min_error_statement, not by a prefix placeholder.
  - text: It escapes the percent sign so that a literal percent can appear in the prefix.
    why: A literal percent is written as two percent signs. %q is the cut for background processes.
explain: the %q placeholder is the dividing line between the part every process can fill in and the part only a session can
```

```quiz
id: lg-q4
question: At the default settings, where does the notice from a create table if not exists on a table that already exists go?
options:
  - text: To the client only, because log_min_messages is warning and a notice is below it.
    correct: true
  - text: To both, because notices are messages like any other.
    why: The client threshold and the log threshold are separate parameters with different defaults. The log one is warning.
  - text: To the log only, because psql hides notices unless they are errors.
    why: psql prints notices. It is the log that does not record them.
  - text: To neither, because a notice is suppressed at both ends by default.
    why: client_min_messages is notice, so the client sees it.
explain: two thresholds, two defaults, and the log's is the higher of them
```

```quiz
id: lg-q5
question: log_duration is on and log_min_duration_statement is minus one. What does a statement log?
options:
  - text: One line with the duration and no statement text.
    correct: true
  - text: One line with the duration and the statement, the same as log_min_duration_statement set to zero.
    why: That is what the other setting does. log_duration prints the time only.
  - text: Nothing, because log_duration needs a threshold to compare against.
    why: It has no threshold. It logs every statement's duration.
  - text: One line per statement that took longer than a second.
    why: There is no built in threshold anywhere in this setting.
explain: log_duration is the duration without the text, which is why it is usually paired with log_statement
```

```quiz
id: lg-q6
question: log_statement is set to mod. Which of these is not logged?
options:
  - text: A select.
    correct: true
  - text: An insert.
    why: mod means anything that modifies data, and an insert is the plainest case of it.
  - text: A create table.
    why: mod includes everything ddl logs, so schema changes are in it too.
  - text: A delete that matched no rows.
    why: The statement is logged before it runs, so how many rows it touched makes no difference.
explain: mod is ddl plus the statements that change data, and reads are the thing it leaves out
```

```quiz
id: lg-q7
question: An error with no detail, no hint and no context is written to the csvlog and the jsonlog. How do the two records differ?
options:
  - text: The csv line still has all twenty six fields with the unused ones empty, and the json object leaves those keys out altogether.
    correct: true
  - text: They do not differ in content, only in punctuation.
    why: The json form omits absent fields, so two json records of different kinds have different sets of keys.
  - text: The json object has all the keys with nulls in the unused ones.
    why: The key is absent rather than null, which is why the key count of a record is worth looking at.
  - text: The csv line drops the trailing empty fields.
    why: Every field is there, which is what makes the line loadable into a fixed column list.
explain: a fixed column list on one side and only the fields that have a value on the other
```

```quiz
id: lg-q8
question: Somebody has set log_min_error_statement to panic on a server. What do you lose?
options:
  - text: The STATEMENT line under every logged error, so the messages are there and the queries that caused them are not.
    correct: true
  - text: The errors themselves, which are no longer logged at all.
    why: The errors are logged by log_min_messages. This setting only controls whether the statement is logged with them.
  - text: The statements, which are still logged but without their parameters.
    why: Parameters are a separate pair of settings. This one removes the statement line entirely.
  - text: Nothing, because panic is the default.
    why: The default is error, which is why an error normally comes with its statement.
explain: log_min_error_statement decides which severities get their statement written down, and panic means almost none
```

```quiz
id: lg-q9
question: On MySQL, log_output is set to TABLE. Which logs move into tables?
options:
  - text: The general log and the slow query log, into mysql.general_log and mysql.slow_log. The error log is not affected.
    correct: true
  - text: All three, including the error log, which becomes performance_schema.error_log.
    why: The error log table is a ring buffer that exists whenever the performance schema is on, and has nothing to do with log_output.
  - text: Only the general log, because the slow log is always a file.
    why: Both of them follow log_output, and both tables are there to be queried.
  - text: None of them until the tables are created, because they are ordinary tables.
    why: Both tables ship with the server in the mysql schema.
explain: log_output covers the two statement logs and the error log is always a file plus an optional ring buffer
```

```task
id: lg-collector
title: "The collector and three destinations"
goal: |
  Make a cluster of your own on port 5531 whose collector is on from the first start, writing all three destinations into files called `q`. Then make one error and read the record it wrote. Write four files.

  1. `files.txt` -- three lines, the paths `pg_current_logfile` gives for the `stderr`, `csvlog` and `jsonlog` destinations, in that order.
  2. `mode.txt` -- one line, the octal mode of the csv file as `stat` reports it.
  3. `fields.txt` -- one number, how many comma separated fields the csv record of a failed `select 1/0` has.
  4. `keys.txt` -- one number, how many keys the json record of that same error has.
folder: /home/learner/lab/lg-lab/collector
setup: |
  mkdir -p /home/learner/lab/lg-lab/collector
  rm -f /home/learner/lab/lg-lab/collector/files.txt /home/learner/lab/lg-lab/collector/mode.txt /home/learner/lab/lg-lab/collector/fields.txt /home/learner/lab/lg-lab/collector/keys.txt
hints:
  - 'logging_collector is a postmaster setting, so put it in postgresql.conf before the first start rather than setting it afterwards.'
  - 'log_destination takes a list in one string, and log_filename = q.log gives the other two destinations their own suffixes.'
  - 'pg_current_logfile takes the destination name as an argument, and three -c flags in one psql give you three lines.'
  - 'awk -F, prints NF, and python3 -c with json.load prints the length of the object.'
checks:
  - name: one path per destination
    run: cd /home/learner/lab/lg-lab/collector && test -s files.txt && cat files.txt
    expect: |
      log/q.log
      log/q.csv
      log/q.json
  - name: readable by nobody else
    run: cd /home/learner/lab/lg-lab/collector && test -s mode.txt && cat mode.txt
    expect: |
      600
  - name: twenty six fields
    run: cd /home/learner/lab/lg-lab/collector && test -s fields.txt && cat fields.txt
    expect: |
      26
  - name: eighteen keys
    run: cd /home/learner/lab/lg-lab/collector && test -s keys.txt && cat keys.txt
    expect: |
      18
solution: |
  cd /home/learner/lab/lg-lab/collector
  rm -f files.txt mode.txt fields.txt keys.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "port = 5531\nunix_socket_directories = '/home/learner/lab/lg-lab/collector'\nlogging_collector = on\nlog_destination = 'stderr,csvlog,jsonlog'\nlog_filename = 'q.log'\n" >> c/postgresql.conf
  pg_ctl -D c -l c.log start > /dev/null
  export PGHOST=/home/learner/lab/lg-lab/collector PGPORT=5531 PGDATABASE=postgres
  psql -tAq -c "select pg_current_logfile('stderr')" -c "select pg_current_logfile('csvlog')" -c "select pg_current_logfile('jsonlog')" > files.txt
  stat -c '%a' c/log/q.csv > mode.txt
  psql -c "select 1/0" > /dev/null 2>&1
  sleep 1
  tail -1 c/log/q.csv | awk -F, '{print NF}' > fields.txt
  tail -1 c/log/q.json | python3 -c 'import json,sys;print(len(json.load(sys.stdin)))' > keys.txt
```

```task
id: lg-when
title: "What gets written down and what does not"
goal: |
  Make a cluster of your own on port 5532 with the collector on and a fixed file name, and use it to answer four questions about the when to log settings. Write four files.

  1. `notice.txt` -- two lines, how many log lines a `create table if not exists` on a table that already exists produces at the default `log_min_messages`, and how many it produces with that parameter set to `notice`.
  2. `duration.txt` -- one line, the line `log_duration` writes for one statement, with the prefix stripped and the number replaced by `<n>`.
  3. `statement.txt` -- the statements logged by `log_statement = mod` for a create, an insert, a select and a drop, one per line, with everything up to and including `statement: ` stripped off.
  4. `panic.txt` -- one number, how many lines a failing `select 1/0` logs with `log_min_error_statement` set to `panic`.
folder: /home/learner/lab/lg-lab/when
setup: |
  mkdir -p /home/learner/lab/lg-lab/when
  rm -f /home/learner/lab/lg-lab/when/notice.txt /home/learner/lab/lg-lab/when/duration.txt /home/learner/lab/lg-lab/when/statement.txt /home/learner/lab/lg-lab/when/panic.txt
hints:
  - 'Count the lines in the log file before and after, and subtract. The server writes a moment after the client returns, so give it a sleep.'
  - 'Strip the prefix with sed -E and the pattern for everything up to the first closing bracket and a space.'
  - 'A parameter can be set for one session with psql -c, or for one connection with PGOPTIONS, which keeps the SET itself out of the log.'
  - 'log_statement = mod logs the create, the insert and the drop, and leaves the select out.'
checks:
  - name: not logged, then logged
    run: cd /home/learner/lab/lg-lab/when && test -s notice.txt && cat notice.txt
    expect: |
      0
      1
  - name: the duration without the statement
    run: cd /home/learner/lab/lg-lab/when && test -s duration.txt && cat duration.txt
    expect: |
      LOG:  duration: <n> ms
  - name: three statements, not four
    run: cd /home/learner/lab/lg-lab/when && test -s statement.txt && cat statement.txt
    expect: |
      create table w (a int)
      insert into w values (1)
      drop table w
  - name: the error without its statement
    run: cd /home/learner/lab/lg-lab/when && test -s panic.txt && cat panic.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/lg-lab/when
  rm -f notice.txt duration.txt statement.txt panic.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "port = 5532\nunix_socket_directories = '/home/learner/lab/lg-lab/when'\nlogging_collector = on\nlog_filename = 'w.log'\n" >> c/postgresql.conf
  pg_ctl -D c -l c.log start > /dev/null
  export PGHOST=/home/learner/lab/lg-lab/when PGPORT=5532 PGDATABASE=postgres
  psql -q -c "create table w0 (a int)"
  B=$(wc -l < c/log/w.log)
  psql -q -c "create table if not exists w0 (a int)" > /dev/null 2>&1
  sleep 1
  echo $(( $(wc -l < c/log/w.log) - B )) > notice.txt
  B=$(wc -l < c/log/w.log)
  psql -q -c "set log_min_messages = notice" -c "create table if not exists w0 (a int)" > /dev/null 2>&1
  sleep 1
  echo $(( $(wc -l < c/log/w.log) - B )) >> notice.txt
  B=$(wc -l < c/log/w.log)
  PGOPTIONS="-c log_duration=on" psql -q -c "select count(*) from generate_series(1, 1000)" > /dev/null 2>&1
  sleep 1
  tail -n +$((B + 1)) c/log/w.log | sed -E 's/^[^]]+\] //; s/duration: [0-9.]+ ms/duration: <n> ms/' > duration.txt
  B=$(wc -l < c/log/w.log)
  psql -q -c "set log_statement = mod" -c "create table w (a int)" -c "insert into w values (1)" -c "select * from w" -c "drop table w" > /dev/null 2>&1
  sleep 1
  tail -n +$((B + 1)) c/log/w.log | sed -E 's/.*statement: //' > statement.txt
  B=$(wc -l < c/log/w.log)
  psql -q -c "set log_min_error_statement = panic" -c "select 1/0" > /dev/null 2>&1
  sleep 1
  echo $(( $(wc -l < c/log/w.log) - B )) > panic.txt
```

```task
id: lg-read
title: "A log in a table"
goal: |
  Make a cluster of your own on port 5533 writing a csvlog, make one error in it, and load the file into the table the documentation defines. Then answer three questions with SQL. Write four files.

  1. `columns.txt` -- one number, how many columns the `postgres_log` table has, read from `information_schema`.
  2. `error.txt` -- one line, the SQLSTATE and the message of the only `ERROR` row, separated by a space.
  3. `backend.txt` -- one line, the `backend_type` of that row.
  4. `errors.txt` -- one number, how many rows of the load have severity `ERROR`.
folder: /home/learner/lab/lg-lab/read
setup: |
  mkdir -p /home/learner/lab/lg-lab/read
  rm -f /home/learner/lab/lg-lab/read/columns.txt /home/learner/lab/lg-lab/read/error.txt /home/learner/lab/lg-lab/read/backend.txt /home/learner/lab/lg-lab/read/errors.txt
hints:
  - 'The create table statement for postgres_log is in this lesson, and the column list has to match the file exactly.'
  - 'copy postgres_log from with csv needs the absolute path of the file, which pg_current_logfile gives you relative to the data directory.'
  - 'Give the server a second after the failing statement so that the record is in the file before you load it.'
  - 'information_schema.columns has one row per column of the table.'
checks:
  - name: the documented column count
    run: cd /home/learner/lab/lg-lab/read && test -s columns.txt && cat columns.txt
    expect: |
      26
  - name: the error, from the table
    run: cd /home/learner/lab/lg-lab/read && test -s error.txt && cat error.txt
    expect: |
      22012 division by zero
  - name: written by a client backend
    run: cd /home/learner/lab/lg-lab/read && test -s backend.txt && cat backend.txt
    expect: |
      client backend
  - name: one error in the file
    run: cd /home/learner/lab/lg-lab/read && test -s errors.txt && cat errors.txt
    expect: |
      1
solution: |
  cd /home/learner/lab/lg-lab/read
  rm -f columns.txt error.txt backend.txt errors.txt
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c c.log
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "port = 5533\nunix_socket_directories = '/home/learner/lab/lg-lab/read'\nlogging_collector = on\nlog_destination = 'csvlog'\nlog_filename = 'r.log'\n" >> c/postgresql.conf
  pg_ctl -D c -l c.log start > /dev/null
  export PGHOST=/home/learner/lab/lg-lab/read PGPORT=5533 PGDATABASE=postgres
  psql -c "select 1/0" > /dev/null 2>&1
  sleep 1
  psql -q -c "create table postgres_log (log_time timestamp(3) with time zone, user_name text, database_name text, process_id integer, connection_from text, session_id text, session_line_num bigint, command_tag text, session_start_time timestamp with time zone, virtual_transaction_id text, transaction_id bigint, error_severity text, sql_state_code text, message text, detail text, hint text, internal_query text, internal_query_pos integer, context text, query text, query_pos integer, location text, application_name text, backend_type text, leader_pid integer, query_id bigint, primary key (session_id, session_line_num))"
  psql -q -c "copy postgres_log from '/home/learner/lab/lg-lab/read/c/log/r.csv' with csv"
  psql -tAq -c "select count(*) from information_schema.columns where table_name = 'postgres_log'" > columns.txt
  psql -tAq -c "select sql_state_code || ' ' || message from postgres_log where error_severity = 'ERROR'" > error.txt
  psql -tAq -c "select backend_type from postgres_log where error_severity = 'ERROR'" > backend.txt
  psql -tAq -c "select count(*) from postgres_log where error_severity = 'ERROR'" > errors.txt
```
