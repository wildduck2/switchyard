---
id: slow-query-logging
title: "Slow query logging"
summary: "The server's own log file: the duration threshold, the line prefix, what a statement looks like when it is logged, the parameters, the sampling, and the events worth logging besides statements."
minutes: 55
objectives:
  - "Find the log file on this machine and say why it is where it is."
  - "Turn on a duration threshold and read every part of the line it writes."
  - "Tell log_min_duration_statement, log_duration and log_statement apart, and say what each one costs."
  - "Get the parameter values of a statement into the log, and know when they will not be there."
  - "Log a lock wait, a temporary file and a connection, and put the settings back."
---

The two previous lessons were views. A view is read by somebody who is already connected and already asking, which makes both of them useless for the thing you most often want: what was slow at three in the morning. The log file is the other half. It is written as things happen, it survives a restart, and it is the only one of the three that can tell you which parameter values made a statement slow.

It is also the one that costs the most if you get it wrong, because a threshold set too low on a busy server writes a line per statement and fills a disk.

This lesson is the threshold, the line, the parameters, the sampling, and the events worth logging besides statements. Start with where the log actually is, which on this machine is not where the settings say.
```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

The cluster tool answers it directly. One cluster of version eighteen, running, data in one place and the log in another, and the log is a single file with the version and the cluster name in it rather than a directory of dated files.
```console runnable
$ sudo stat -c '%n is %U:%G mode %a' /var/log/postgresql/postgresql-18-main.log
/var/log/postgresql/postgresql-18-main.log is postgres:adm mode 640
```

It belongs to the user the server runs as, and its group is the group for reading system logs. The mode is six four zero, so the owner can write it, the group can read it, and nobody else can do either.
```console runnable
$ head -1 /var/log/postgresql/postgresql-18-main.log
head: cannot open '/var/log/postgresql/postgresql-18-main.log' for reading: Permission denied
```

Which is what you get as `learner`. The file is not yours and reading it needs `sudo`, so every read of the log in this lesson has that in front of it. That is the normal arrangement on a packaged server and it is worth knowing before you go looking for a log you cannot open.
```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('logging_collector','log_destination','log_directory','log_filename','log_line_prefix','log_timezone') order by name"
       name        |            setting             |  context   
-------------------+--------------------------------+------------
 log_destination   | stderr                         | sighup
 log_directory     | log                            | sighup
 log_filename      | postgresql-%Y-%m-%d_%H%M%S.log | sighup
 log_line_prefix   | %m [%p] %q%u@%d                | sighup
 log_timezone      | Etc/UTC                        | sighup
 logging_collector | off                            | postmaster
(6 rows)
```

Now the settings, and the first surprise. The collector is off. Three of these settings exist only to tell the collector what to do, so on this machine `log_directory` and `log_filename` are not used at all: there is no `log` directory inside the data directory and nothing is writing files named after the time they were opened.

What is happening instead is that the server was started by the packaging with its standard error redirected into that one file, and `log_destination` is `stderr`, so everything the server has to say goes down that pipe and into the file somebody else opened. That is why the file has the cluster's name rather than a timestamp, and why rotating it is somebody else's job.

The one setting here that matters for reading the lines is the prefix, and it is the subject of its own section below.
```console runnable
$ psql -c "select count(*) as settings_beginning_with_log from pg_settings where name like 'log%'"
 settings_beginning_with_log 
-----------------------------
                          37
(1 row)
```

Thirty-seven settings whose names begin with those three letters. Most of this lesson is about four of them.
```console runnable
$ psql -c "select name, setting, unit, context from pg_settings where name in ('log_min_duration_statement','log_min_duration_sample','log_statement_sample_rate','log_transaction_sample_rate','log_statement','log_duration','log_min_error_statement','log_parameter_max_length') order by name"
            name             | setting | unit |  context  
-----------------------------+---------+------+-----------
 log_duration                | off     |      | superuser
 log_min_duration_sample     | -1      | ms   | superuser
 log_min_duration_statement  | -1      | ms   | superuser
 log_min_error_statement     | error   |      | superuser
 log_parameter_max_length    | -1      | B    | superuser
 log_statement               | none    |      | superuser
 log_statement_sample_rate   | 1       |      | superuser
 log_transaction_sample_rate | 0       |      | superuser
(8 rows)
```

The eight that decide what gets written. Three are off by a sentinel of minus one rather than by a word, which is the convention for a threshold: a duration setting of minus one means never, zero means always, and anything else is a number of milliseconds. Two are rates between zero and one. One is an enum of four values and one is a level. All of them are in the `superuser` context, so an ordinary user cannot turn logging on for their own session and cannot turn it off either.

The first of them is the one everybody means by slow query logging.

## A threshold, and the line it writes

Reading the log needs the file and a way to see only what is new, so the two things worth putting in a variable are the path and a way to make the lines comparable.
```console runnable
$ LOG=/var/log/postgresql/postgresql-18-main.log; echo $LOG
/var/log/postgresql/postgresql-18-main.log
```

```console runnable
$ NORM='s/^.{23} UTC \[[0-9]+\]/TS [PID]/; s/[0-9]+\.[0-9]+ ms/N ms/g'; echo "$NORM"
s/^.{23} UTC \[[0-9]+\]/TS [PID]/; s/[0-9]+\.[0-9]+ ms/N ms/g
```

That is a `sed` program in a variable, and it is only there so that the output in this lesson is stable: it replaces the twenty-three characters of the timestamp and the process id in brackets with fixed text, and every duration with the letter `N`. Nothing in it changes what the server wrote. When you read a real log you want the timestamps and the process ids, and this lesson takes them out so that two runs of the same command produce the same page.

The other half of reading a log is seeing only the new lines. Count the lines first, run the thing, then print from the line after the count. Note that the counting is `sudo wc -l $LOG` and not `sudo wc -l < $LOG`: the redirection is done by your shell, which cannot open the file, so the second form fails before `sudo` is involved.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_min_duration_statement = 0" -c "select count(*) from pg_class" -c "select 1 + 1" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner LOG:  duration: N ms  statement: set log_min_duration_statement = 0
TS [PID] learner@learner LOG:  duration: N ms  statement: select count(*) from pg_class
TS [PID] learner@learner LOG:  duration: N ms  statement: select 1 + 1
```

A threshold of zero means every statement, and three statements produced three lines. Read the last of them from the left.

The timestamp is first, in the log's own time zone, which is `Etc/UTC` here and is a separate setting from the server's. Then the process id in brackets, which is the backend that ran the statement and the number that joins this line to the previous lesson's view. Then the user and the database, joined by an at sign. Then the severity, which is `LOG` because this is not a problem. Then the duration in milliseconds with three decimal places, then two spaces, then the word `statement` and the text as the client sent it.

The `set` is in there as well, which is the thing to notice. A threshold of zero logs everything, including the statement that turned it on.
```console runnable
$ psql -c "show log_line_prefix"
 log_line_prefix  
------------------
 %m [%p] %q%u@%d 
(1 row)
```

That is the prefix those first four fields came from, and it is worth reading one escape at a time. `%m` is the timestamp with milliseconds. `%p` is the process id. `%u` is the user, `%d` is the database, and `%q` in front of them is the interesting one: it means that everything after it is omitted for a process that has no session.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "checkpoint" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM" | grep 'checkpoint starting'
TS [PID] LOG:  checkpoint starting: immediate force wait
```

Which is why that line has no user and no database. A checkpoint is written by the checkpointer, which is not connected to anything, so the prefix stops at `%q`. The same is true of the autovacuum worker and of the startup lines. If you write a log parser, it has to cope with both shapes, and `%q` is why.

The prefix is a `sighup` setting, so changing it means writing it to the configuration and telling the server to re-read it rather than setting it for a session, in the way [[configuration]] covers in full.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "alter system set log_line_prefix = '%m [%p] %q%u@%d %a %x '" -c "select pg_reload_conf()" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] LOG:  received SIGHUP, reloading configuration files
TS [PID] LOG:  parameter "log_line_prefix" changed to "%m [%p] %q%u@%d %a %x "
```

The reload says what it did, and it says it twice: once that a signal arrived, and once per parameter that actually changed. Those two lines are how you confirm from the log that a configuration change landed, and they are worth knowing because the alternative is reading the setting back from a session and wondering whether you are looking at the old value.

Now the same statements with two escapes added.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); PGAPPNAME=sq-report psql -q -c "set log_min_duration_statement = 0" -c "begin" -c "select 1" -c "update sq_l set n = n + 1 where id = 1" -c "commit" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM; s/ [0-9]{3,} LOG/ X LOG/"
TS [PID] learner@learner sq-report 0 LOG:  duration: N ms  statement: set log_min_duration_statement = 0
TS [PID] learner@learner sq-report 0 LOG:  duration: N ms  statement: begin
TS [PID] learner@learner sq-report 0 LOG:  duration: N ms  statement: select 1
TS [PID] learner@learner sq-report X LOG:  duration: N ms  statement: update sq_l set n = n + 1 where id = 1
TS [PID] learner@learner sq-report 0 LOG:  duration: N ms  statement: commit
```

`%a` is the application name, which here is `sq-report` because the client was started with it in the environment, and it is the single most useful thing to add to a prefix: it is the only field in the line that says which part of your system sent the statement. `%x` is the transaction id, which is zero for the three statements that did not write and a real number for the update, for the same reason the previous lesson gave: a transaction has no id until it writes one. The `commit` is back to zero.

A log with the application name in the prefix can be grouped by application. A log without it cannot, and no amount of reading the statements will tell you which service sent them.
```console runnable
$ psql -q -c "alter system reset log_line_prefix" -c "select pg_reload_conf()" > /dev/null; psql -c "show log_line_prefix"
 log_line_prefix  
------------------
 %m [%p] %q%u@%d 
(1 row)
```

Put it back.

## The three settings that look like the same setting

There are three ways to get statements into the log and they are not alternatives.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_duration = on" -c "select 1 + 1" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner LOG:  duration: N ms
TS [PID] learner@learner LOG:  duration: N ms
```

`log_duration` on its own writes the duration and nothing else. Two statements, two lines, no text, and nothing in the file that says what was slow. On its own it is close to useless; what it is for is a server where you want to know how long things take without writing the statements anywhere, which is a privacy answer rather than a performance one.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_duration = on" -c "set log_min_duration_statement = 0" -c "select 1 + 1" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner LOG:  duration: N ms
TS [PID] learner@learner LOG:  duration: N ms  statement: set log_min_duration_statement = 0
TS [PID] learner@learner LOG:  duration: N ms  statement: select 1 + 1
```

Both of them together is not two lines per statement. The duration-only line from `log_duration` appears for the statement that ran before the threshold was set, and after that each statement gets one line with both numbers in it, because the threshold's line already contains the duration and the server does not write it twice.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_statement = 'all'" -c "set log_min_duration_statement = 0" -c "select 1 + 1" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner LOG:  statement: set log_min_duration_statement = 0
TS [PID] learner@learner LOG:  duration: N ms
TS [PID] learner@learner LOG:  statement: select 1 + 1
TS [PID] learner@learner LOG:  duration: N ms
```

`log_statement` is the different one. It writes the statement when it starts, before it has run, so there is no duration to print. Then the threshold's line arrives when the statement finishes, and because the text has already been written once, that line is the duration alone.

Those two lines per statement are the price of `log_statement = all`, and the reason to accept it is the thing the threshold cannot do: a statement that never finishes, because it hung or because the connection was killed, has no duration and therefore no line at all. With `log_statement` on it is in the log before it does anything. That is an audit setting rather than a performance one.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_statement = 'mod'" -c "create table sq_t (id int)" -c "select 1" -c "insert into sq_t values (1)" -c "drop table sq_t" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner LOG:  statement: create table sq_t (id int)
TS [PID] learner@learner LOG:  statement: insert into sq_t values (1)
TS [PID] learner@learner LOG:  statement: drop table sq_t
```

`mod` is the middle setting: the writes and the schema changes, not the reads. Three statements out of four, with the `select` left out. The fourth value is `ddl`, which would have logged the create and the drop and not the insert.

## When it goes wrong

Errors are logged by a completely separate setting, and it is on by default.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "select 1 / 0" > /dev/null 2>&1; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner ERROR:  division by zero
TS [PID] learner@learner STATEMENT:  select 1 / 0
```

Two lines rather than one. The first is the error exactly as the client saw it, and the second is the statement that caused it, tagged `STATEMENT` rather than `LOG`. That second line is `log_min_error_statement`, whose default is `error`, meaning any message at that level or worse brings its statement with it.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_min_error_statement = panic" -c "select 1 / 0" > /dev/null 2>&1; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner ERROR:  division by zero
```

Raise it to `panic` and the statement is gone. The error is still there, because that is `log_min_messages` doing its job, but there is nothing in the file to say what produced it. Anyone who has looked at a log full of errors with no statements has met a server configured like that.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_error_verbosity = verbose" -c "select 1 / 0" > /dev/null 2>&1; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner ERROR:  22012: division by zero
TS [PID] learner@learner LOCATION:  int4div, int.c:870
TS [PID] learner@learner STATEMENT:  select 1 / 0
```

The third level of detail. `verbose` adds the five-character SQLSTATE in front of the message and a `LOCATION` line naming the function and the line in the server's own source that raised it. The first is genuinely useful, because the SQLSTATE is the thing an application should branch on rather than the English text. The second is for people debugging PostgreSQL itself, and on a busy server it is a lot of bytes.

## The parameters

A statement with the values pasted into it logs the values, because the text is the statement. Anything that uses parameters does not, and almost everything that is not `psql` uses parameters, for the reasons [[from-application-code]] goes into.

`psql` can be made to send one, which is the only way to see this from the command line.
```console runnable
$ printf 'set log_min_duration_statement = 0;\nselect $1::int + 1 \\bind 41 \\g\n' > bind.sql; cat bind.sql
set log_min_duration_statement = 0;
select $1::int + 1 \bind 41 \g
```

Two lines in a file: the threshold, and a statement with a placeholder in it followed by a backslash command that supplies the value and another that runs it. This has to be in a file rather than in a `-c` argument, because a backslash command inside `-c` is sent to the server as part of the statement and comes back as a syntax error; [[psql-in-depth]] has the rest of those commands.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -f bind.sql > /dev/null 2>&1; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner LOG:  duration: N ms  statement: set log_min_duration_statement = 0;
TS [PID] learner@learner LOG:  duration: N ms  parse <unnamed>: select $1::int + 1 
TS [PID] learner@learner LOG:  duration: N ms  bind <unnamed>: select $1::int + 1 
TS [PID] learner@learner DETAIL:  Parameters: $1 = '41'
TS [PID] learner@learner LOG:  duration: N ms  execute <unnamed>: select $1::int + 1 
TS [PID] learner@learner DETAIL:  Parameters: $1 = '41'
```

One statement, three lines, and every one of them worth reading.

`parse` is the server being handed the text and working out what it means. `bind` is the parameter values arriving and being attached to that parsed statement. `execute` is it running. Each gets its own duration, because each is a separate message in the protocol, and a statement whose parsing is slow looks completely different here from one whose execution is slow.

Under the `bind` and the `execute` lines is the thing this section is about: a `DETAIL` line with the parameter values, one per placeholder, quoted as text. That is what `log_min_duration_statement` gives you and the previous lesson's view does not. The view normalizes the constants away and keeps a placeholder; the log keeps the value.

It is also the reason to be careful with this setting, because the values are the data. A log with the parameters in it has customer email addresses in it.
```console runnable
$ printf 'set log_min_duration_statement = 0;\nset log_parameter_max_length = 10;\nselect length($1::text) \\bind %s \\g\n' "$(printf 'z%.0s' $(seq 1 40))" > bindlong.sql; tail -1 bindlong.sql
select length($1::text) \bind zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz \g
```

```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -f bindlong.sql > /dev/null 2>&1; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM" | grep -i param
TS [PID] learner@learner LOG:  duration: N ms  statement: set log_parameter_max_length = 10;
TS [PID] learner@learner DETAIL:  Parameters: $1 = 'zzzzzzzzzz...'
TS [PID] learner@learner DETAIL:  Parameters: $1 = 'zzzzzzzzzz...'
```

Which is what `log_parameter_max_length` is for. Ten bytes, and the value is cut at ten with three dots to say that it was. The default is minus one, meaning no limit, and zero means no parameters at all. A server that must not write personal data into its log sets this to zero and keeps the durations.

Note that there are two `DETAIL` lines, one under the `bind` and one under the `execute`, both truncated. The setting applies to both.

One more thing about the text, as a contrast with the previous lesson.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_min_duration_statement = 0" -c "select 1 as c /* $(printf 'y%.0s' $(seq 1 1200)) */" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM" | tail -1 | wc -c
1279
```

```console runnable
$ psql -c "select setting as track_activity_query_size from pg_settings where name = 'track_activity_query_size'"
 track_activity_query_size 
---------------------------
 1024
(1 row)
```

That statement carried a twelve-hundred-character comment and the log line is over thirteen hundred bytes long, which is the whole thing plus the prefix. The log does not truncate statements. The view does, at one byte less than its setting of 1024, which is why a statement that looks cut off in `pg_stat_activity` is complete in the log. Two places to read the same statement, two different limits.

## Logging less than everything

A threshold of zero on a server doing ten thousand statements a second is a way to lose a disk. The settings for that problem are a pair.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_min_duration_sample = 0" -c "set log_min_duration_statement = 10000" -c "set log_statement_sample_rate = 0" -c "select 1" -c "select 2" -c "select 3" > /dev/null; sudo tail -n +$((N + 1)) $LOG | grep -c 'statement: select'
0
```

Nothing. The arrangement is a high threshold at ten seconds, a low one at zero, and a rate of zero per cent for everything between them. A statement that takes less than ten seconds now has to win a lottery to be logged, and the lottery is rigged to never pay out.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_min_duration_sample = 0" -c "set log_min_duration_statement = 10000" -c "set log_statement_sample_rate = 1" -c "select 1" -c "select 2" -c "select 3" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM" | grep 'statement: select'
TS [PID] learner@learner LOG:  duration: N ms  statement: select 1
TS [PID] learner@learner LOG:  duration: N ms  statement: select 2
TS [PID] learner@learner LOG:  duration: N ms  statement: select 3
```

The same thing with the rate at one, which is a hundred per cent, and all three statements are logged. The useful settings are in between: a tenth means a tenth of the statements under the main threshold get a line, the slow ones over ten seconds are always logged whatever the rate, and the volume drops by a factor of ten while the shape of the workload is still visible.

The rate is per statement, which means a transaction's statements are sampled independently and you can get the third statement of a transaction without the first two.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_transaction_sample_rate = 1" -c "select 11" -c "select 12" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] learner@learner LOG:  duration: N ms  statement: select 11
TS [PID] learner@learner LOG:  duration: N ms  statement: select 12
```

The other sampling setting fixes exactly that. A rate of one here logged both statements with no duration threshold set at all: the decision is made once per transaction, and if it wins, everything in that transaction is logged whatever it costs. On a server where the problem is a slow transaction rather than a slow statement, this is the setting that shows you the sequence.

## Things worth logging that are not statements

The log is not only for statements, and four of the settings are about events.
```console runnable
$ psql -c "select name, setting, unit from pg_settings where name in ('log_lock_waits','deadlock_timeout','log_temp_files','log_checkpoints','log_autovacuum_min_duration') order by name"
            name             | setting | unit 
-----------------------------+---------+------
 deadlock_timeout            | 1000    | ms
 log_autovacuum_min_duration | 600000  | ms
 log_checkpoints             | on      | 
 log_lock_waits              | off     | 
 log_temp_files              | -1      | kB
(5 rows)
```

The checkpoint one is already on, which is why the checkpoint line appeared earlier without anybody asking for it. The other three are off. `deadlock_timeout` is in the list because it is not a logging setting at all: it is how long a process waits before looking for a deadlock, and `log_lock_waits` writes a line for any wait that lasts longer than it. One second, here.
```console runnable
$ ( (printf 'begin;\nupdate sq_l set n = n + 1 where id = 1;\n'; sleep 3; printf 'commit;\n') | PGAPPNAME=sq-hold psql -q > /dev/null 2>&1 &) ; for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'sq-hold' and state = 'idle in transaction'" | grep -qx 1 && break; sleep 0.1; done; echo "the holder is sitting in its transaction"
the holder is sitting in its transaction
```

A session holding a row lock, made the same way as in the previous lesson, with the lock itself being the subject of [[locking]].
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_lock_waits = on" -c "update sq_l set n = n + 1 where id = 1" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM; s/process [0-9]+/process P/g; s/transaction [0-9]+/transaction X/g; s/lock: [0-9]+/lock: P/; s/queue: [0-9]+/queue: P/"
TS [PID] learner@learner LOG:  process P still waiting for ShareLock on transaction X after N ms
TS [PID] learner@learner DETAIL:  Process holding the lock: P. Wait queue: P.
TS [PID] learner@learner CONTEXT:  while updating tuple (0,2) in relation "sq_l"
TS [PID] learner@learner STATEMENT:  update sq_l set n = n + 1 where id = 1
TS [PID] learner@learner LOG:  process P acquired ShareLock on transaction X after N ms
TS [PID] learner@learner CONTEXT:  while updating tuple (0,2) in relation "sq_l"
TS [PID] learner@learner STATEMENT:  update sq_l set n = n + 1 where id = 1
```

Four lines and then two more. The first says that a process is waiting, names the lock as a `ShareLock` on a transaction id, and says how long it has been waiting, which is the `deadlock_timeout` of a second and not a timeout of its own. The `DETAIL` names the process holding the lock and the queue behind it, which is the log's version of the previous lesson's blocking function. The `CONTEXT` names the row, and the `STATEMENT` is the update that is stuck.

Then the holder committed, and the last line is the one that is easy to miss: the same process `acquired` the lock, after how long. A pair of lines like that in a log is a wait that resolved. A `still waiting` with no `acquired` after it is a wait that did not.
```console runnable
$ ( (printf 'begin;\nupdate sq_l set n = n + 1 where id = 1;\n'; sleep 20) | PGAPPNAME=sq-hold psql -q > /dev/null 2>&1 &) ; for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'sq-hold' and state = 'idle in transaction'" | grep -qx 1 && break; sleep 0.1; done; N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_lock_waits = on" -c "set lock_timeout = 2500" -c "update sq_l set n = n + 1 where id = 1" > /dev/null 2>&1; psql -tAq -c "select count(pg_terminate_backend(pid)) from pg_stat_activity where application_name = 'sq-hold'" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM; s/process [0-9]+/process P/g; s/transaction [0-9]+/transaction X/g; s/lock: [0-9]+/lock: P/; s/queue: [0-9]+/queue: P/" | grep -v 'administrator command'
TS [PID] learner@learner LOG:  process P still waiting for ShareLock on transaction X after N ms
TS [PID] learner@learner DETAIL:  Process holding the lock: P. Wait queue: P.
TS [PID] learner@learner CONTEXT:  while updating tuple (0,4) in relation "sq_l"
TS [PID] learner@learner STATEMENT:  update sq_l set n = n + 1 where id = 1
TS [PID] learner@learner ERROR:  canceling statement due to lock timeout
TS [PID] learner@learner CONTEXT:  while updating tuple (0,4) in relation "sq_l"
TS [PID] learner@learner STATEMENT:  update sq_l set n = n + 1 where id = 1
```

The same wait with a two and a half second lock timeout on it instead, which is the shape you get when the waiting is also being stopped. The `still waiting` line arrives at one second from `log_lock_waits`, and the cancellation arrives at two and a half from the timeout, and the two settings are independent: one writes a line, the other ends the statement.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "set log_temp_files = 0" -c "set work_mem = '64kB'" -c "select count(*) from (select i from generate_series(1, 200000) i order by i) s" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM; s/pgsql_tmp[0-9.]+/pgsql_tmpF/; s/size [0-9]+/size Z/"
TS [PID] learner@learner LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmpF", size Z
TS [PID] learner@learner STATEMENT:  select count(*) from (select i from generate_series(1, 200000) i order by i) s
TS [PID] learner@learner LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmpF", size Z
TS [PID] learner@learner STATEMENT:  select count(*) from (select i from generate_series(1, 200000) i order by i) s
```

Temporary files. The threshold is in kilobytes and zero means log every one of them, and a sort that does not fit in `work_mem` wrote two of them. The `size` is in bytes and the `path` is inside the data directory. This is the setting that answers whether your `work_mem` is too small, which is a question [[query-tuning]] asks from the other end, and like the lock one it comes with the statement attached.
```console runnable
$ psql -q -c "set log_connections = 'all'" 2>&1 | head -2
ERROR:  parameter "log_connections" cannot be set after connection start
```

Connections are a different kind of setting, and this is the trap. `log_connections` is `superuser-backend`, which means it can only be set at connection time, and by the time a session is running the connection has already happened. Setting it for your own session is refused.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "alter system set log_connections = 'all'" -c "alter system set log_disconnections = on" -c "select pg_reload_conf()" > /dev/null; psql -q -c "select 1" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM; s/session time: [0-9:.]+/session time: T/" | grep -i 'connect'
TS [PID] LOG:  parameter "log_connections" changed to "all"
TS [PID] LOG:  parameter "log_disconnections" changed to "on"
TS [PID] [unknown]@[unknown] LOG:  connection received: host=[local]
TS [PID] learner@learner LOG:  connection authenticated: identity="learner" method=peer (/etc/postgresql/18/main/pg_hba.conf:123)
TS [PID] learner@learner LOG:  connection authorized: user=learner database=learner application_name=psql
TS [PID] learner@learner LOG:  connection ready: setup total=N ms, fork=N ms, authentication=N ms
TS [PID] learner@learner LOG:  disconnection: session time: T user=learner database=learner host=[local]
```

Server-wide it works, and in version eighteen it is a list of aspects rather than a boolean. Four lines for one connection: the socket accepted, the authentication method and the line of the authentication file that matched, which is the file [[client-authentication]] is about, the user and database and application name that were authorized, and a timing breakdown of the whole setup. Then one more line when the client went away, with the session's duration.

That is the audit trail for who connected, and the forking time is the only place the server tells you what a connection costs to make, which is the subject of a later lesson in this module.
```console runnable
$ psql -q -c "alter system set log_connections = 'receipt,authorization'" -c "select pg_reload_conf()" > /dev/null; N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "select 1" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM; s/session time: [0-9:.]+/session time: T/" | grep -i 'connect'
TS [PID] [unknown]@[unknown] LOG:  connection received: host=[local]
TS [PID] learner@learner LOG:  connection authorized: user=learner database=learner application_name=psql
TS [PID] learner@learner LOG:  disconnection: session time: T user=learner database=learner host=[local]
```

Because it is a list, you can ask for two of the four. The receipt and the authorization, no authentication line and no timing line. The values are `receipt`, `authentication`, `authorization`, `setup_durations` and `all`.
```console runnable
$ psql -q -c "alter system reset log_connections" -c "alter system reset log_disconnections" -c "select pg_reload_conf()" > /dev/null; psql -c "select name, setting, context from pg_settings where name in ('log_connections','log_disconnections') order by name"
        name        | setting |      context      
--------------------+---------+-------------------
 log_connections    |         | superuser-backend
 log_disconnections | off     | superuser-backend
(2 rows)
```

Put both back, and note what the empty string means: no aspects, which is this setting's version of off.

## Where the log does not go

Two of the settings in the first table look like they would change the format of the file, and on this machine neither of them can.
```console runnable
$ N=$(sudo wc -l $LOG | cut -d' ' -f1); psql -q -c "alter system set log_destination = 'csvlog'" -c "select pg_reload_conf()" > /dev/null; psql -q -c "set log_min_duration_statement = 0" -c "select 'after the change' as t" > /dev/null; sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM"
TS [PID] LOG:  received SIGHUP, reloading configuration files
TS [PID] LOG:  parameter "log_destination" changed to "csvlog"
TS [PID] learner@learner LOG:  duration: N ms  statement: set log_min_duration_statement = 0
TS [PID] learner@learner LOG:  duration: N ms  statement: select 'after the change' as t
```

The reload accepted `csvlog` and said so, and then the next statement was written in exactly the same text format as before. Nothing is broken and nothing warned. `csvlog` and `jsonlog` are written by the collector, and the collector is off.
```console runnable
$ psql -q -c "alter system reset log_destination" -c "select pg_reload_conf()" > /dev/null; psql -c "select name, setting, context, pending_restart from pg_settings where name in ('log_destination','logging_collector') order by name"
       name        | setting |  context   | pending_restart 
-------------------+---------+------------+-----------------
 log_destination   | stderr  | sighup     | f
 logging_collector | off     | postmaster | f
(2 rows)
```

Which is the setting with the `postmaster` context. Turning the collector on is a restart, which [[the-server]] is the lesson for, and after the restart the server would open its own files in `log_directory` using `log_filename`, rotate them itself, and write a comma-separated or a JSON line per message, with the fields the prefix would otherwise have squeezed into a string. That is the right arrangement for a server whose logs are being parsed by something, and it is a different arrangement from this one, not an addition to it.
```console runnable
$ sudo ls /var/lib/postgresql/18/main/ | grep -c '^log$'
0
```

No `log` directory in the data directory, because nothing is collecting.
```console runnable
$ sudo cat /etc/logrotate.d/postgresql-common
/var/log/postgresql/*.log {
       weekly
       rotate 10
       copytruncate
       delaycompress
       compress
       notifempty
       missingok
       su root root
}
```

And the file is rotated by the system's own log rotation, weekly, keeping ten of them, compressed, with `copytruncate` because the server has the file open and will not be told to reopen it. That last detail is the reason the collector exists: a server that opens its own log files can be told to start a new one. A server whose output is being redirected into a file cannot, so the file gets copied and then emptied in place, and anything written in the gap is lost.

## MySQL

MySQL has had a slow query log for twenty years and it works the way you would expect.
```console runnable
$ mysql learner -e "select variable_name, variable_value from performance_schema.global_variables where variable_name in ('slow_query_log','slow_query_log_file','long_query_time','log_output','min_examined_row_limit','log_queries_not_using_indexes','log_slow_admin_statements','log_slow_extra','log_throttle_queries_not_using_indexes','general_log') order by variable_name"
variable_name	variable_value
general_log	OFF
log_output	FILE
log_queries_not_using_indexes	OFF
log_slow_admin_statements	OFF
log_slow_extra	OFF
log_throttle_queries_not_using_indexes	0
long_query_time	10.000000
min_examined_row_limit	0
slow_query_log	OFF
slow_query_log_file	/var/lib/mysql/node1-slow.log
```

Ten variables, and four of them matter. `slow_query_log` is the switch, `long_query_time` is the threshold in seconds rather than milliseconds, `slow_query_log_file` is the file, and `log_output` decides whether entries go to a file or into a table. The threshold is ten seconds here and the log is off, which is the default and means a fresh MySQL records nothing.

The two that have no PostgreSQL equivalent are `min_examined_row_limit`, which ignores statements that looked at fewer rows than that whatever they cost, and `log_queries_not_using_indexes`, which logs on a completely different criterion from duration.
```console runnable
$ SL=/var/lib/mysql/node1-slow.log; MNORM='s/^# Time: .*/# Time: TS/; s/Id: *[0-9]+/Id: N/; s/[0-9]+\.[0-9]+ /T /g; s/SET timestamp=[0-9]+/SET timestamp=TS/'; echo "$SL"
/var/lib/mysql/node1-slow.log
```

The same two variables as before, for the file and for making its lines comparable.
```console runnable
$ mysql learner -e "set global slow_query_log = on; set global long_query_time = 0; select @@global.slow_query_log as log_on, @@global.long_query_time as threshold"
log_on	threshold
1	0.000000
```

Both of these are dynamic and global, which is the first difference from PostgreSQL worth noticing: the switch and the threshold can be changed for a running server from a client, with no file to edit and no signal to send, and the change applies to every session. A threshold of zero means log everything, the same as in PostgreSQL.
```console runnable
$ M=$(sudo wc -l $SL | cut -d' ' -f1); mysql learner -e "select count(*) from sq_m where amount = 7" > /dev/null; sudo tail -n +$((M + 1)) $SL | sed -E "$MNORM"
# Time: TS
# User@Host: learner[learner] @ localhost []  Id: N
# Query_time: T  Lock_time: T Rows_sent: 1  Rows_examined: 1
use learner;
SET timestamp=TS;
select @@version_comment limit 1;
# Time: TS
# User@Host: learner[learner] @ localhost []  Id: N
# Query_time: T  Lock_time: T Rows_sent: 1  Rows_examined: 200000
SET timestamp=TS;
select count(*) from sq_m where amount = 7;
```

One statement, and the entry is five lines rather than one. A `# Time` header, a `# User@Host` line with the connection's id, a `# Query_time` line with four numbers, a `use` line naming the database when it changed, a `SET timestamp` line, and then the statement with a semicolon.

The four numbers are the interesting part. `Query_time` and `Lock_time` split the duration into the work and the waiting, which PostgreSQL does not do at all. `Rows_sent` and `Rows_examined` are the pair that makes this log worth reading: one row sent and two hundred thousand examined is a full scan, and you can see that from the log without an `EXPLAIN` and without the statement view. PostgreSQL's log has nothing like it.

There are two other entries in there as well. The client's own version query, logged because the threshold is zero, and a `# administrator command: Quit` for the disconnection, with a row count left over from the statement before it.
```console runnable
$ M=$(sudo wc -l $SL | cut -d' ' -f1); mysql learner -e "set global log_slow_extra = on"; mysql learner -e "select count(*) from sq_m where amount = 8" > /dev/null; sudo tail -n +$((M + 1)) $SL | sed -E "$MNORM; s/Thread_id: [0-9]+/Thread_id: N/; s/Bytes_received: [0-9]+/Bytes_received: B/; s/Bytes_sent: [0-9]+/Bytes_sent: B/; s/Start: [^ ]+ End: [^ ]+/Start: TS End: TS/" | grep 'Rows_sent: 1  Rows_examined: 200000'
# Query_time: T  Lock_time: T Rows_sent: 1  Rows_examined: 200000 Thread_id: N Errno: 0 Killed: 0 Bytes_received: B Bytes_sent: B Read_first: 1 Read_last: 0 Read_key: 1 Read_next: 0 Read_prev: 0 Read_rnd: 0 Read_rnd_next: 200001 Sort_merge_passes: 0 Sort_range_count: 0 Sort_rows: 0 Sort_scan_count: 0 Created_tmp_disk_tables: 0 Created_tmp_tables: 0 Start: TS End: TS
```

With `log_slow_extra` on, that one line becomes twenty-four fields. A thread id, an error number, a kill flag, bytes in and out, seven `Read_` counters, four `Sort_` counters, two for temporary tables, and the start and end timestamps. `Read_rnd_next` at two hundred thousand and one is the full scan again, counted by the storage engine. This is more per-statement information than PostgreSQL's log gives for any statement, and it is one variable away.
```console runnable
$ mysql learner -e "set global log_slow_extra = off; set global log_output = 'TABLE'" ; mysql learner -e "select count(*) from sq_m where amount = 9" > /dev/null; mysql learner -e "select query_time, rows_sent, rows_examined, db, convert(sql_text using utf8mb4) as sql_text from mysql.slow_log where sql_text like '%amount = 9%'" | sed -E 's/00:00:00\.[0-9]+/T/'
query_time	rows_sent	rows_examined	db	sql_text
T	1	200000	learner	select count(*) from sq_m where amount = 9
```

And then the thing PostgreSQL cannot do at all. With `log_output` set to `TABLE` the entries go into a table in the `mysql` database, and reading the slow log becomes a query. One row for the statement, with the duration as a `TIME` value and the two row counts as integers.
```console runnable
$ mysql learner -e "select count(*) as columns_in_slow_log from information_schema.columns where table_schema = 'mysql' and table_name = 'slow_log'"
columns_in_slow_log
12
```

```console runnable
$ mysql learner -B -e "select column_name from information_schema.columns where table_schema = 'mysql' and table_name = 'slow_log' order by ordinal_position" | tr '\n' ' '; echo ""
COLUMN_NAME start_time user_host query_time lock_time rows_sent rows_examined db last_insert_id insert_id server_id sql_text thread_id 
```

Twelve columns, and no index on any of them, which is the catch: the table is a `CSV` table by default, so a query over a busy server's slow log is a scan. It is still a table, and a `where` clause on it beats a shell pipeline over a file.
```console runnable
$ mysql learner -e "set global log_output = 'FILE'; set global long_query_time = 10; set global log_queries_not_using_indexes = on"; M=$(sudo wc -l $SL | cut -d' ' -f1); mysql learner -e "select count(*) from sq_m where amount = 7" > /dev/null; sudo tail -n +$((M + 1)) $SL | sed -E "$MNORM"
# Time: TS
# User@Host: learner[learner] @ localhost []  Id: N
# Query_time: T  Lock_time: T Rows_sent: 1  Rows_examined: 200000
SET timestamp=TS;
select count(*) from sq_m where amount = 7;
```

The other criterion. The threshold is back at ten seconds, so nothing should be logged, and the statement was logged anyway because it did not use an index. That is a setting with no PostgreSQL equivalent and it is a sharp instrument: on a server with small tables it logs constantly, which is what `log_throttle_queries_not_using_indexes` is for.
```console runnable
$ mysql learner -e "set global log_queries_not_using_indexes = off; set global slow_query_log = off; truncate table mysql.slow_log"; mysql learner -e "select @@global.slow_query_log as log_on, @@global.long_query_time as threshold, @@global.log_output as output, @@global.log_slow_extra as extra, (select count(*) from mysql.slow_log) as table_rows"
log_on	threshold	output	extra	table_rows
0	10.000000	FILE	0	0
```

Everything back off, the table emptied, and the threshold back to ten seconds, which is where this machine's MySQL started.

## SQLite

There is nothing to log, for the same reason there was nothing to list in the previous lesson. No server, no server log.
```console runnable
$ sqlite3 sq.db "select count(*) as pragmas_with_log_in_the_name from pragma_pragma_list where name like '%log%'"
0
```

Not one of its pragmas has `log` in the name. What it has instead belongs to whoever is running the statements.
```console runnable
$ sqlite3 sq.db -cmd ".trace stdout" "select count(*) from t where amount = 7"
select count(*) from t where amount = 7;
2000
```

The shell can trace. Every statement it runs is printed before it runs, which is the shape of `log_statement = all` with a readership of one. There is no duration, because tracing is about what ran rather than what it cost.
```console runnable
$ printf '.timer on\nselect count(*) from t where amount = 7;\n' | sqlite3 sq.db | sed -E 's/[0-9]+\.[0-9]+/T/g'
2000
Run Time: real T user T sys T
```

The timer is the other half, and it is per statement rather than per file: real, user and system time, printed after the answer. The three numbers together are the only timing SQLite offers, and the distinction between real and user time is the one that matters on a database that is a file, because the difference is how long it waited for a disk.
```console runnable
$ printf '.trace tr.txt\nselect count(*) from t where amount = 7;\nselect count(*) from t where amount = 8;\n' | sqlite3 sq.db > /dev/null 2>&1; cat tr.txt
select count(*) from t where amount = 7;
select count(*) from t where amount = 8;
```

The trace can be redirected to a file, which makes it the closest thing to a log file in this lesson: two statements, two lines, nothing else. It lasts as long as the process does.

A program using the library has the same two facilities through a trace callback that can be asked for a statement's text when it starts and its elapsed nanoseconds when it ends, which is enough to build a slow query log inside the application. That is the honest summary of SQLite monitoring, and it is the same answer as the previous lesson gave: the instrumentation goes in the program, because there is nowhere else to put it.

## What to remember

The log file on a packaged server is not where `log_directory` says, because the collector is off and the server's standard error was redirected into one file by the packaging; `pg_lsclusters` names it.

The file belongs to the server's user with the system log group and mode six four zero, so reading it needs `sudo`, and `sudo wc -l < file` does not work because the redirection is your shell's.

`log_min_duration_statement` is a number of milliseconds, with minus one meaning never and zero meaning every statement, including the `set` that turned it on.

A line is the prefix, then the severity, then `duration: N ms  statement:` and the text, and the prefix's `%q` means everything after it is omitted for a process with no session, which is why checkpoint lines have no user.

`%a` and `%x` are worth adding to a prefix: the application name is the only field that says which part of your system sent the statement, and the transaction id is zero until a transaction writes.

The prefix is a `sighup` setting, so it is `alter system` plus a reload, and the reload writes two lines of its own saying which parameters changed.

`log_duration` writes a duration with no text, `log_statement` writes the text before the statement runs with no duration, and the threshold writes both after it finishes.

With `log_statement = all` the threshold's line is the duration alone, because the text has already been written; two lines per statement is the price of logging statements that never finish.

Errors are a separate setting: `log_min_error_statement` at its default of `error` adds a `STATEMENT` line under the message, and raising it leaves errors with nothing to blame.

`log_error_verbosity = verbose` adds the SQLSTATE, which an application should branch on, and a `LOCATION` line from the server's own source, which you do not need.

Parameter values reach the log only through the extended protocol, as a `DETAIL` line under the `bind` and the `execute`, which is the one thing the statement view cannot give you.

The same statement is logged in three parts, `parse` and `bind` and `execute`, each with its own duration, so slow parsing and slow execution look different.

`log_parameter_max_length` cuts the values with three dots, and zero means log none of them, which is how to keep durations without writing customer data into a file.

The log does not truncate statements; `pg_stat_activity` cuts them at one byte less than `track_activity_query_size`, so the complete statement is in the log.

`log_min_duration_sample` plus `log_statement_sample_rate` log a fraction of the statements under the main threshold, and the rate is per statement, so a transaction can be logged in pieces.

`log_transaction_sample_rate` decides once per transaction and then logs all of it regardless of duration, which is the setting for a slow sequence rather than a slow statement.

`log_lock_waits` writes a line for a wait longer than `deadlock_timeout` with the holder and the queue in its `DETAIL`, and a second line when the lock is acquired; a wait with no second line never finished.

`log_temp_files` in kilobytes with zero for all of them, and the line carries the statement, which is how you find out that `work_mem` is too small.

`log_connections` is `superuser-backend`, so it cannot be set for a running session; server-wide it is a list of aspects in version eighteen and an empty value means off.

`csvlog` and `jsonlog` need the collector, which is a `postmaster` setting, so asking for them with a reload changes nothing and warns about nothing.

MySQL's slow log is global and dynamic with a threshold in seconds, and its entry carries `Lock_time` and `Rows_sent` and `Rows_examined`, which PostgreSQL's log does not have; `log_slow_extra` turns one line into twenty-four fields.

MySQL can write the slow log into a table, so reading it is a query, and it can log on a criterion PostgreSQL has none of: statements that used no index.

SQLite has no log and no pragma for one, only the shell's `.trace` and `.timer`, or a trace callback in the program using it.

```quiz
id: sq-q1
question: On this machine `logging_collector` is off and `log_destination` is `stderr`. What is `log_filename` doing?
options:
  - text: Nothing, because it is only used by the collector, which is not running.
    correct: true
  - text: Naming the file in /var/log/postgresql, which is why it has the cluster name in it.
    why: That name comes from the packaging's redirection of the server's standard error, not from this setting; the setting's value contains a timestamp pattern and the real file does not.
  - text: Naming the file the server opens after each rotation.
    why: Nothing in this arrangement opens a new file. The system's log rotation copies the file and truncates it in place, precisely because the server cannot be told to reopen it.
  - text: Naming the file only for csvlog output.
    why: It names the file for every destination the collector writes, but the collector is off, so it names nothing at all here.
explain: With the collector off the server writes to its standard error and somebody else decided where that goes. `log_directory` and `log_filename` are instructions to a process that is not running.
```

```quiz
id: sq-q2
question: A session sets `log_min_duration_statement = 0` and runs one `select`. How many lines appear in the log?
options:
  - text: Two, because the `set` is a statement and is logged as well.
    correct: true
  - text: One, for the `select`.
    why: The threshold is in force by the time the `set` itself finishes, so the `set` gets a line too. This is the first thing people notice when they turn it on.
  - text: One, because a `set` is a utility statement and the threshold only covers queries.
    why: The threshold covers every statement the backend runs, utility statements included. There is no setting that separates them here.
  - text: Three, one for the `set` and two for the `select`.
    why: Two lines for one statement happens with `log_statement` and the threshold together, not with the threshold alone.
explain: A threshold of zero means everything, and the statement that sets it is a statement.
```

```quiz
id: sq-q3
question: Why does a checkpoint line in this log have no `user@database` in its prefix?
options:
  - text: Because of `%q`, which omits everything after it for a process with no session.
    correct: true
  - text: Because the checkpointer connects as a user with no name.
    why: The checkpointer does not connect at all. It is a background process with no database and no user, which is exactly the case `%q` exists for.
  - text: Because checkpoint lines are written before the prefix is applied.
    why: Every message goes through the same prefix. The difference is what the escapes have to print.
  - text: Because `log_checkpoints` writes its own format.
    why: It only decides whether the message is written. The prefix is the same for all messages.
explain: The prefix is one string for every message, and `%q` is the escape that makes the session fields optional.
```

```quiz
id: sq-q4
question: With `log_statement = all` and `log_min_duration_statement = 0`, what do the two lines per statement contain?
options:
  - text: The first has the text and no duration, the second has the duration and no text.
    correct: true
  - text: Both have the text and the duration.
    why: The server does not write the text twice. Once `log_statement` has logged it, the threshold's line is the duration alone.
  - text: The first has the duration, the second has the text.
    why: The order is the other way round, for a good reason, since `log_statement` writes before the statement runs, when there is no duration to write.
  - text: The first has the text, the second has the text and the duration.
    why: That would be the text twice, which is what the server avoids.
explain: One line when it starts, one when it finishes, and the text is in the first because the second would be repeating it.
```

```quiz
id: sq-q5
question: An application sends its statements with parameters. Where do the parameter values appear in the log?
options:
  - text: In a `DETAIL` line under the `bind` and the `execute` lines.
    correct: true
  - text: Inside the statement text, where the placeholders are.
    why: The text is logged as the client sent it, placeholders and all. The values arrive in a separate protocol message and are logged separately.
  - text: Nowhere, because parameters are never logged.
    why: They are, under `bind` and `execute`, and `log_parameter_max_length` is the setting that limits them. Turning that to zero is how you get the behavior this answer describes.
  - text: In the `parse` line, which is where the statement is given to the server.
    why: Parsing happens before any value is supplied. That is why `parse` and `bind` are separate steps with separate durations.
explain: Parse takes the text, bind takes the values, execute runs it, and the values are logged with the two steps that have them.
```

```quiz
id: sq-q6
question: With `log_min_duration_sample` at 0, `log_min_duration_statement` at 10000 and `log_statement_sample_rate` at 0.1, which statements are logged?
options:
  - text: Everything over ten seconds, and a tenth of everything under it.
    correct: true
  - text: A tenth of everything, including the statements over ten seconds.
    why: The main threshold is not sampled. Anything over it is always logged, which is the point of having two thresholds.
  - text: A tenth of the statements between zero and ten seconds, and nothing else.
    why: The statements over the main threshold are still logged in full. Only the band between the two thresholds is sampled.
  - text: Nothing, because a rate below one turns sampling off.
    why: The rate is a probability. Zero turns it off, one logs the whole band, and a tenth logs a tenth of it.
explain: Two thresholds and a rate, which means always log the slow ones, sample the rest, and the rate is the fraction of the band that gets a line.
```

```quiz
id: sq-q7
question: A log has a `still waiting for ShareLock on transaction` line and no `acquired` line for the same process. What happened?
options:
  - text: The wait never finished, so the statement was cancelled or the connection went away.
    correct: true
  - text: The lock was acquired, and the second line is only written when `log_lock_waits` is set to a higher level.
    why: There is no level. The pair of lines comes from one setting, and the second one is written when the wait ends successfully.
  - text: The wait was shorter than `deadlock_timeout`, so only the first line was written.
    why: A wait shorter than `deadlock_timeout` produces no lines at all. The first line is itself the evidence that the wait passed that threshold.
  - text: There was a deadlock, which is reported separately.
    why: A deadlock is reported, with its own `ERROR` and a `DETAIL` naming the processes. This answer is about a missing line rather than an extra one.
explain: One line when the wait becomes interesting, one when it ends. A missing second line is a wait that did not end.
```

```quiz
id: sq-q8
question: Why can `log_connections` not be set with `set` inside a session?
options:
  - text: Its context is `superuser-backend`, and the connection it would log has already happened.
    correct: true
  - text: Because only the postmaster can write connection lines.
    why: The backend writes them, like every other message. The restriction is about when the value can be set, not about who writes.
  - text: Because it needs a restart.
    why: A reload is enough, which is what `sighup` and `superuser-backend` settings have in common. What it cannot do is take effect in the middle of a session.
  - text: Because it is a list rather than a boolean in version eighteen.
    why: Being a list changes what you can ask for, not when you can ask. The `superuser-backend` context is the reason for the refusal.
explain: There is nothing left to log by the time a session can run a statement, so the setting is only accepted at connection time.
```

```quiz
id: sq-q9
question: What does MySQL's slow log entry have that a PostgreSQL log line does not?
options:
  - text: The three fields `Lock_time` and `Rows_sent` and `Rows_examined`, for every logged statement.
    correct: true
  - text: The parameter values of a prepared statement.
    why: Both log the statement; PostgreSQL also logs the parameter values of the extended protocol, which is one of the few places it gives more than MySQL here.
  - text: A duration, which PostgreSQL only has in its statement view.
    why: The duration is the whole point of `log_min_duration_statement`. Both logs have one.
  - text: The application name.
    why: MySQL's entry has the user and the host and the connection id. PostgreSQL can put the application name in the prefix, which MySQL's slow log has no field for.
explain: Splitting the duration into work and waiting, and counting rows sent against rows examined, are the two things in MySQL's entry that PostgreSQL's log has no equivalent of.
```

```mistakes
- claim: The log file is where `log_directory` says it is.
  fix: On a packaged server with the collector off, that setting is unused. Ask `pg_lsclusters`, or look at the service's redirection, and expect /var/log.
- claim: `sudo wc -l < /var/log/postgresql/postgresql-18-main.log` counts the lines.
  fix: The redirection is performed by your shell before `sudo` runs. Pass the file as an argument instead.
- claim: A threshold of zero is a good way to find out what a server is doing.
  fix: On a busy server it writes a line per statement and can fill the disk in minutes. Use a real threshold, or the sampling settings, and watch the file size.
- claim: `log_duration` is a cheaper version of `log_min_duration_statement`.
  fix: It writes a duration with no statement, so there is nothing to act on. The threshold is the setting you want.
- claim: An error in the log always comes with the statement that caused it.
  fix: That second line is `log_min_error_statement`, and raising it above `error` leaves the message with nothing attached.
- claim: The log has the values an application passed to a statement.
  fix: Only through the extended protocol, and only as a `DETAIL` line under `bind` and `execute`. A statement built by pasting the values into the text logs them because they are the text.
- claim: A statement that looks truncated in the log was too long for it.
  fix: The log does not truncate statements. `pg_stat_activity` does, at `track_activity_query_size`. If you are looking at a cut-off statement, you are looking at the view.
- claim: Setting `log_destination` to `jsonlog` and reloading gives you JSON logs.
  fix: Both `jsonlog` and `csvlog` are written by the collector, and turning the collector on is a restart. The reload accepts the value and changes nothing.
- claim: `log_lock_waits` logs every lock wait.
  fix: Only waits longer than `deadlock_timeout`, which is a second by default. Shorter waits leave no trace anywhere.
- claim: MySQL's `long_query_time` is in milliseconds like PostgreSQL's threshold.
  fix: It is in seconds, and it takes a fraction. Ten is the default and means ten seconds, not ten milliseconds.
```

```task
id: sq-find-the-log
title: "Find the log, and read one line"
goal: |
  Nothing is built for you here. The log file already exists.

  Find out where the server's log actually is, prove that two of the settings that look like they decide that are not being used, and then put one statement in it and read the line back. Write four files.

  1. `where.txt` -- the line `the log is PATH owned by USER:GROUP mode MODE`, with the path from the cluster tool and the rest from the file itself.
  2. `unused.txt` -- the line `logging_collector is S and the data directory holds N log directories`.
  3. `line.txt` -- the one line that `select 42 as answer` writes with the threshold at zero, with the timestamp and process id and duration replaced the way this lesson replaces them.
  4. `prefix.txt` -- the default line prefix, exactly as the server reports it.
folder: /home/learner/lab/sq-lab/one
hints:
  - 'The cluster tool prints a table with the log file in its last column; the file metadata is easier to get from stat than from ls.'
  - 'Reading the file needs sudo, and the line count has to be taken with the file as an argument rather than through a redirection.'
  - 'The replacement is the same sed program the lesson used: twenty-three characters of timestamp and a bracketed number, and a decimal number followed by ms.'
checks:
  - name: where it is and who owns it
    run: cd /home/learner/lab/sq-lab/one && test -s where.txt && cat where.txt
    expect: |
      the log is /var/log/postgresql/postgresql-18-main.log owned by postgres:adm mode 640
  - name: and what is not being used
    run: cd /home/learner/lab/sq-lab/one && test -s unused.txt && cat unused.txt
    expect: |
      logging_collector is off and the data directory holds 0 log directories
  - name: one statement, one line
    run: cd /home/learner/lab/sq-lab/one && test -s line.txt && cat line.txt
    expect: |
      TS [PID] learner@learner LOG:  duration: N ms  statement: select 42 as answer
  - name: the prefix those fields came from
    run: cd /home/learner/lab/sq-lab/one && test -s prefix.txt && cat prefix.txt
    expect: |
      %m [%p] %q%u@%d
solution: |
  cd /home/learner/lab/sq-lab/one
  rm -f where.txt unused.txt line.txt prefix.txt
  LOG=$(pg_lsclusters | awk 'NR == 2 { print $7 }')
  echo "the log is $LOG owned by $(sudo stat -c '%U:%G' $LOG) mode $(sudo stat -c '%a' $LOG)" > where.txt
  echo "logging_collector is $(psql -tAq -c "show logging_collector") and the data directory holds $(sudo ls /var/lib/postgresql/18/main/ | grep -c '^log$') log directories" > unused.txt
  NORM='s/^.{23} UTC \[[0-9]+\]/TS [PID]/; s/[0-9]+\.[0-9]+ ms/N ms/g'
  N=$(sudo wc -l $LOG | cut -d' ' -f1)
  psql -q -c "set log_min_duration_statement = 0" -c "select 42 as answer" > /dev/null
  sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM" | grep 'statement: select 42' > line.txt
  psql -tAq -c "show log_line_prefix" > prefix.txt
```

```task
id: sq-three-ways
title: "Three settings, three shapes of line"
goal: |
  Nothing is built for you here either.

  The same `select 7 as n` logged four different ways. Use a fresh `psql` for each one so the settings do not carry over, keep only the lines that are about that statement, and replace the timestamp and process id and duration as before. Write four files.

  1. `threshold.txt` -- the line it writes with `log_min_duration_statement` at zero.
  2. `duration.txt` -- the line it writes with `log_duration` on and no threshold.
  3. `both.txt` -- the two lines it writes with `log_statement` set to `all` and the threshold at zero, in the order the server wrote them.
  4. `mod.txt` -- with `log_statement` set to `mod`, the statements logged out of a create, a select, an insert and a drop, one per line, as the text after `statement: `.
folder: /home/learner/lab/sq-lab/two
setup: |
  psql -q -c "set client_min_messages = warning" -c "drop table if exists sqt_a" > /dev/null 2>&1
hints:
  - 'Everything a psql with several -c arguments runs is one session, so a setting made in the first one is still in force in the last.'
  - 'The two-line file is the last two lines of what that session added, since the set it begins with contributes a pair of its own.'
  - 'The fourth file wants the statement text only, which is what grep with -o and a pattern ending in .* gives you.'
checks:
  - name: the threshold writes one line with both
    run: cd /home/learner/lab/sq-lab/two && test -s threshold.txt && cat threshold.txt
    expect: |
      TS [PID] learner@learner LOG:  duration: N ms  statement: select 7 as n
  - name: log_duration writes one line with no statement
    run: cd /home/learner/lab/sq-lab/two && test -s duration.txt && cat duration.txt
    expect: |
      TS [PID] learner@learner LOG:  duration: N ms
  - name: together it is text first, duration second
    run: cd /home/learner/lab/sq-lab/two && test -s both.txt && cat both.txt
    expect: |
      TS [PID] learner@learner LOG:  statement: select 7 as n
      TS [PID] learner@learner LOG:  duration: N ms
  - name: and mod leaves the read out
    run: cd /home/learner/lab/sq-lab/two && test -s mod.txt && cat mod.txt
    expect: |
      statement: create table sqt_a (id int)
      statement: insert into sqt_a values (1)
      statement: drop table sqt_a
solution: |
  cd /home/learner/lab/sq-lab/two
  rm -f threshold.txt duration.txt both.txt mod.txt
  LOG=/var/log/postgresql/postgresql-18-main.log
  NORM='s/^.{23} UTC \[[0-9]+\]/TS [PID]/; s/[0-9]+\.[0-9]+ ms/N ms/g'
  N=$(sudo wc -l $LOG | cut -d' ' -f1)
  psql -q -c "set log_min_duration_statement = 0" -c "select 7 as n" > /dev/null
  sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM" | grep 'statement: select 7' > threshold.txt
  N=$(sudo wc -l $LOG | cut -d' ' -f1)
  psql -q -c "set log_duration = on" -c "select 7 as n" > /dev/null
  sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM" | tail -1 > duration.txt
  N=$(sudo wc -l $LOG | cut -d' ' -f1)
  psql -q -c "set log_statement = 'all'" -c "set log_min_duration_statement = 0" -c "select 7 as n" > /dev/null
  sudo tail -n +$((N + 1)) $LOG | sed -E "$NORM" | tail -2 > both.txt
  N=$(sudo wc -l $LOG | cut -d' ' -f1)
  psql -q -c "set log_statement = 'mod'" -c "create table sqt_a (id int)" -c "select 7 as n" -c "insert into sqt_a values (1)" -c "drop table sqt_a" > /dev/null
  sudo tail -n +$((N + 1)) $LOG | grep -o 'statement: .*' > mod.txt
```

```task
id: sq-the-other-things
title: "Parameters, a lock wait, and the other engine"
goal: |
  A PostgreSQL table `sqt_l` with one row and a MySQL table `sqt_m` with fifty thousand rows are built for you.

  Four things that are in a log and are not a plain statement. Write four files.

  1. `params.txt` -- the parameter line a statement sending one value writes, as the text from `Parameters:` onwards, once rather than twice.
  2. `truncated.txt` -- the same thing with `log_parameter_max_length` at five and a value of twenty letters, again as the text from `Parameters:` onwards and once.
  3. `lock.txt` -- the line `the wait was logged twice as S and A`, where the two values are the two verbs the lock lines use, from a session that waits for a row another session is holding and then gets it.
  4. `mysql.txt` -- the line `rows_sent S and rows_examined E` from MySQL's own slow log, for a count over `sqt_m` logged with the threshold on the floor, read from the table rather than from the file.
folder: /home/learner/lab/sq-lab/three
setup: |
  psql -tAq -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name like 'sqt-%'" > /dev/null 2>&1
  psql -q -c "set client_min_messages = warning" -c "drop table if exists sqt_l" -c "create table sqt_l (id int primary key, n int)" -c "insert into sqt_l values (1, 1)" > /dev/null
  mysql learner -e "set global slow_query_log = off; set global long_query_time = 10; set global log_output = 'FILE'; truncate table mysql.slow_log" > /dev/null 2>&1
  mysql learner -e "drop table if exists sqt_m; create table sqt_m (id int primary key, amount int not null) engine = innodb; set session cte_max_recursion_depth = 1000000; insert into sqt_m select seq, seq % 1000 from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 50000) select seq from s) g" > /dev/null 2>&1
hints:
  - 'A parameter needs the extended protocol, which psql reaches with a backslash command, which has to be in a file rather than in a -c argument.'
  - 'Both parameter lines are written twice, once under bind and once under execute, so sort them and keep one.'
  - 'For the MySQL part, three globals have to change and then change back: the switch, the threshold, and where the entries go.'
checks:
  - name: the value reaches the log
    run: cd /home/learner/lab/sq-lab/three && test -s params.txt && cat params.txt
    expect: |
      Parameters: $1 = '7'
  - name: and can be cut short
    run: cd /home/learner/lab/sq-lab/three && test -s truncated.txt && cat truncated.txt
    expect: |
      Parameters: $1 = 'zzzzz...'
  - name: a wait that ended
    run: cd /home/learner/lab/sq-lab/three && test -s lock.txt && cat lock.txt
    expect: |
      the wait was logged twice as still waiting and acquired
  - name: and what mysql puts in its own
    run: cd /home/learner/lab/sq-lab/three && test -s mysql.txt && cat mysql.txt
    expect: |
      rows_sent 1 and rows_examined 50000
solution: |
  cd /home/learner/lab/sq-lab/three
  rm -f params.txt truncated.txt lock.txt mysql.txt bind.sql bindlong.sql
  LOG=/var/log/postgresql/postgresql-18-main.log
  printf 'set log_min_duration_statement = 0;\nselect $1::int + 1 \\bind 7 \\g\n' > bind.sql
  N=$(sudo wc -l $LOG | cut -d' ' -f1)
  psql -q -f bind.sql > /dev/null 2>&1
  sudo tail -n +$((N + 1)) $LOG | grep -o 'Parameters: .*' | sort -u > params.txt
  printf 'set log_min_duration_statement = 0;\nset log_parameter_max_length = 5;\nselect length($1::text) \\bind zzzzzzzzzzzzzzzzzzzz \\g\n' > bindlong.sql
  N=$(sudo wc -l $LOG | cut -d' ' -f1)
  psql -q -f bindlong.sql > /dev/null 2>&1
  sudo tail -n +$((N + 1)) $LOG | grep -o 'Parameters: .*' | sort -u > truncated.txt
  ( (printf 'begin;\nupdate sqt_l set n = n + 1 where id = 1;\n'; sleep 3; printf 'commit;\n') | PGAPPNAME=sqt-hold psql -q > /dev/null 2>&1 &)
  for i in $(seq 1 200); do psql -tAq -c "select count(*) from pg_stat_activity where application_name = 'sqt-hold' and state = 'idle in transaction'" | grep -qx 1 && break; sleep 0.1; done
  N=$(sudo wc -l $LOG | cut -d' ' -f1)
  psql -q -c "set log_lock_waits = on" -c "update sqt_l set n = n + 1 where id = 1" > /dev/null
  S=$(sudo tail -n +$((N + 1)) $LOG | grep -o 'still waiting' | head -1)
  A=$(sudo tail -n +$((N + 1)) $LOG | grep -o 'acquired' | head -1)
  echo "the wait was logged twice as $S and $A" > lock.txt
  mysql learner -e "set global slow_query_log = on; set global long_query_time = 0; set global log_output = 'TABLE'; truncate table mysql.slow_log" > /dev/null
  mysql learner -e "select count(*) from sqt_m where amount = 7" > /dev/null
  mysql learner -B -N -e "select concat('rows_sent ', rows_sent, ' and rows_examined ', rows_examined) from mysql.slow_log where sql_text like '%sqt_m where amount = 7%' limit 1" > mysql.txt
  mysql learner -e "set global log_output = 'FILE'; set global long_query_time = 10; set global slow_query_log = off; truncate table mysql.slow_log" > /dev/null
```
