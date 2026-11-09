---
id: crash-recovery
title: "Crash recovery"
summary: "Kill the server mid-write, start it again, and read the recovery it performed in the log."
minutes: 45
objectives:
  - "Name the one word in the control file that decides whether the next start recovers."
  - "Read the seven lines a recovering server writes, and say what each one means."
  - "Say what survives a crash, what is rolled back, and what is thrown away on purpose."
  - "Tell a crash of one backend apart from a crash of the whole cluster."
  - "Measure how much log a recovery had to replay, and name the settings that bound it."
---

The previous two lessons built the mechanism. The log is written before the data, and a commit waits for the log to be on disk. This lesson is the payoff, and it is the only lesson in the module where the right thing to do is kill the server.

What makes crash recovery worth a lesson of its own is that it is not a procedure. There is nothing to run. The server does it on the next start, without being asked, and the whole of the operator's job is to read what it wrote in the log afterwards and understand what it is telling you. So that is what this lesson does. Nine crashes, in a cluster of its own on port 5771 with autovacuum off and no log line prefix, and after each one a careful reading of the lines that came out.

## The word in the control file

Start with the question the server has to answer on every single start, which is whether the last shutdown was clean. The answer is one field in the control file.

```console runnable
$ pg_controldata -D pg | grep -E 'cluster state|Latest checkpoint location'
Database cluster state:               in production
Latest checkpoint location:           0/1765CD8
```

`in production` is what the field says while the server is running. The checkpoint location beside it is where recovery would begin if this server died right now, which is the connection between this lesson and the previous two.

Stop the server properly and look again.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_controldata -D pg | grep 'cluster state'
Database cluster state:               shut down
```

`shut down`. A clean shutdown performs one last checkpoint, writes everything out, and then writes that word into the control file as the last thing it does. The word is a promise that the data files are complete.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5771 -k /home/learner/lab/cr" start | tail -1
server started
```

```console runnable
$ grep -E 'was shut down at|ready to accept' pg.log | tail -2 | sed -E 's/shut down at .*/shut down at <timestamp>/'
LOG:  database system was shut down at <timestamp>
LOG:  database system is ready to accept connections
```

Two lines, and the first is the one that matters. The server read `shut down` out of the control file, said so, and went straight to accepting connections. No recovery, because the word said none was needed.

```console runnable
$ pg_controldata -D pg | grep 'cluster state'
Database cluster state:               in production
```

And the moment it is up, the word goes back to `in production`, which is the state it will be found in if the machine loses power in the next second. That is the whole design in two readings: the running server leaves a word behind that means the files cannot be trusted, and removes it only when it has made them trustworthy.

## Something to lose

Put data in, so that the crash has something to be about. An ordinary table, an unlogged one of the kind the first lesson introduced, a checkpoint, and then one row written after the checkpoint so that there is at least one row whose only copy on disk is in the log.

```console runnable
$ psql -w -q -c "create table t (i int, s text)"
```

```console runnable
$ psql -w -q -c "insert into t select g, repeat('x', 50) from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -q -c "create unlogged table u (i int)"
```

```console runnable
$ psql -w -q -c "insert into u select g from generate_series(1, 500) g"
```

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ psql -w -q -c "insert into t values (9999, 'written after the checkpoint')"
```

```console runnable
$ psql -w -tAq -c "select count(*) as rows_in_t from t"
2001
```

```console runnable
$ psql -w -tAq -c "select count(*) as rows_in_u from u"
500
```

Two thousand and one rows in the logged table, five hundred in the unlogged one. Remember both numbers.

## Killing it

Now kill the server the way a machine dies: no shutdown, no checkpoint, no chance to write anything. Signal 9 to the postmaster, which is the process whose pid is on the first line of the pid file.

```console runnable
$ P1=$(head -1 pg/postmaster.pid)
```

```console runnable
$ P2=$(wc -l < pg.log)
```

```console runnable
$ kill -9 $P1
```

The second variable is the length of the log file before the crash, so that the lines written after it can be read on their own later.

The children are not killed by that signal. They notice the postmaster has gone and exit by themselves, which takes a moment, so the honest way to wait is to wait for the cluster to stop answering rather than to sleep for a guessed number of seconds.

```console runnable
$ while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
```

```console runnable
$ psql -w -tAq -c "select 1" 2>&1 | head -1
psql: error: connection to server on socket "/home/learner/lab/cr/.s.PGSQL.5771" failed: Connection refused
```

Nothing is listening. The socket file is still sitting in the directory, because nothing removed it, which is why the error is a refused connection rather than a missing file.

```console runnable
$ pg_controldata -D pg | grep 'cluster state'
Database cluster state:               in production
```

And there is the word. `in production`, on a cluster with no processes at all. Nobody updated it, because updating it is the last act of a clean shutdown and there was no clean shutdown. That stale word is the entire mechanism by which a database knows it crashed. There is no flag written at the moment of death, because a process that is being killed cannot write anything. The decision is made by the absence of the word that says otherwise.

## What recovery writes in the log

Before starting it again, write out the substitutions that keep the log readable. Three things vary on every run and none of them is the point: the timestamp of the last known good moment, the log addresses, and the processor time recovery used.

```console runnable
$ printf '%s\n' 's/last known up at .*/last known up at <timestamp>/' 's|[0-9A-F]+/[0-9A-F]+|<lsn>|g' 's/user: [0-9.]+ s, system: [0-9.]+ s, elapsed: [0-9.]+ s/user: <t>, system: <t>, elapsed: <t>/' > mask.sed
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5771 -k /home/learner/lab/cr" start 2>&1 | grep -E 'another server|server started'
pg_ctl: another server might be running; trying to start server anyway
server started
```

The first line is `pg_ctl` being cautious. It found the pid file of the server that died, could not tell whether that server is still alive, and said so rather than refusing. On a real machine after a real crash this line is normal and means nothing is wrong.

Now the log.

```console runnable
$ tail -n +$((P2 + 1)) pg.log | grep -vE 'checkpoint complete|invalid' | sed -E -f mask.sed
LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
LOG:  listening on IPv6 address "::1", port 5771
LOG:  listening on IPv4 address "127.0.0.1", port 5771
LOG:  listening on Unix socket "/home/learner/lab/cr/.s.PGSQL.5771"
LOG:  database system was interrupted; last known up at <timestamp>
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo starts at <lsn>
LOG:  redo done at <lsn> system usage: CPU: user: <t>, system: <t>, elapsed: <t>
LOG:  checkpoint starting: end-of-recovery immediate wait
LOG:  database system is ready to accept connections
```

Seven lines after the three about listening, and each one is worth knowing.

`database system was interrupted` names the last moment the server is sure about, which is the time of the last checkpoint rather than the time of the crash. The gap between the two is the work that is about to be replayed.

`database system was not properly shut down; automatic recovery in progress` is the server having read `in production` and drawn the conclusion. This line is the one to search for when somebody asks whether a server crashed.

`redo starts at` is the address of the checkpoint's redo pointer, which is the oldest log record that might still be needed. Everything before it is already in the data files by definition.

`redo done at` is where replay stopped, and the system usage on the end is what recovery cost in processor time.

`checkpoint starting: end-of-recovery immediate wait` is the server making its own work durable before it lets anybody in. The pages it just rebuilt in memory go out to disk and a checkpoint record is written, so that a second crash a second later has nothing to replay.

`database system is ready to accept connections` means the cluster is open.

One line was held back, because it comes in two wordings and which one appears depends on where in a log page the last record happened to end. There is exactly one of it.

```console runnable
$ tail -n +$((P2 + 1)) pg.log | grep -cE 'LOG:  invalid (record length|magic number)'
1
```

In one form it reads `invalid record length at 0/17D28D0: expected at least 24, got 0`, and in the other `invalid magic number 0000 in WAL segment 000000010000000000000001`. Neither is an error, although both look like one and both are logged at the same level as the rest. The log is a stream of records in a file that was created at full size, so the only way to find the end of it is to read until the next record does not make sense. That line is the server reporting where the sense ran out. A recovery that did not print one of those would be a recovery that found a neat ending, which a crash does not leave.

## What survived

```console runnable
$ psql -w -tAq -c "select count(*) as rows_in_t from t"
2001
```

```console runnable
$ psql -w -tAq -c "select count(*) as rows_in_u from u"
0
```

Two thousand and one rows in the logged table, including the one that was written after the last checkpoint and whose only copy was in the log. That row is the lesson. It was never in the table file. It came back because its record was.

And zero in the unlogged table, which had five hundred rows a moment ago. Nothing went wrong there either. A table whose changes were never logged cannot be recovered, so the server does the only safe thing and empties it at the first start after a crash. That is the price of the speed the first lesson measured, and it is charged on every crash, not only the ones that touched the table.

```console runnable
$ psql -w -tAq -c "select pg_is_in_recovery() as still_recovering"
f
```

```console runnable
$ psql -w -tAq -c "select pg_last_wal_replay_lsn() is not null as replay_position_remembered"
t
```

Recovery is over, which is what the false means. The replay position is still remembered, which is the address the second line of the log reported, kept so that anything that asks where replay ended gets an answer.

```console runnable
$ pg_controldata -D pg | grep 'cluster state'
Database cluster state:               in production
```

And the word is back to `in production` for the next time.

## A transaction that never committed

A crash in the middle of real work does not find transactions neatly finished. Some are open, and what happens to those is the other half of recovery.

Checkpoint first, so the measurement starts from a known place.

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ printf '%s\n' "begin;" "insert into t values (-1, 'never committed');" "select pg_sleep(60);" > hold.sql
```

```console runnable
$ psql -w -f hold.sql > /dev/null 2>&1 < /dev/null &
```

That is a session in the background holding a transaction open: one row inserted, no commit, and a sleep so that it stays that way.

```console runnable
$ until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where query like 'select pg_sleep%'")" = "1" ]; do sleep 0.2; done
```

```console runnable
$ psql -w -tAq -c "select count(*) as visible_to_anyone_else from t where i = -1"
0
```

Invisible to everybody else, which is the ordinary rule from the module on [[transactions]] and has nothing to do with crashes yet.

Now the part that surprises people. Wait until the flush position has caught up with the insert position, which is to say until the log has been forced to disk.

```console runnable
$ until [ "$(psql -w -tAq -c "select pg_current_wal_flush_lsn() >= pg_current_wal_insert_lsn()")" = "t" ]; do sleep 0.2; done
```

Nobody committed anything, and the log record for that insert is on the platter anyway. The walwriter does not care about commits. It pushes out whatever has accumulated, every two hundred milliseconds, exactly as the previous lesson described. So the record of an uncommitted insert is as durable as any other record.

```console runnable
$ P1=$(head -1 pg/postmaster.pid)
```

```console runnable
$ P2=$(wc -l < pg.log)
```

```console runnable
$ kill -9 $P1
```

```console runnable
$ while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5771 -k /home/learner/lab/cr" start 2>&1 | grep -c 'server started'
1
```

```console runnable
$ tail -n +$((P2 + 1)) pg.log | grep -vE 'checkpoint complete' | grep -E 'not properly|redo starts|redo done|redo is not' | sed -E -f mask.sed
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo starts at <lsn>
LOG:  redo done at <lsn> system usage: CPU: user: <t>, system: <t>, elapsed: <t>
```

Recovery replayed it. The insert record was there, it was applied, and the row was physically written onto the page, because replay is mechanical and knows nothing about which transactions are going to commit.

```console runnable
$ psql -w -tAq -c "select count(*) as the_uncommitted_row from t where i = -1"
0
```

```console runnable
$ psql -w -tAq -c "select count(*) as rows_in_t from t"
2001
```

And the row is not there. Not rolled back, in the sense of being undone by anything, because nothing undid it. The row is on the page and it will sit there until a vacuum reclaims it. What is missing is a commit record for its transaction, and a row whose transaction never committed is invisible to every snapshot there will ever be. Postgres has no undo log and needs none, which is the difference worth carrying into the MySQL section at the end of this lesson, where undo is a real file and rolling back after a crash is real work.

## One process, not the whole cluster

The crash that actually happens in production is not usually the postmaster. It is one backend, killed by the kernel for using too much memory, and the shape of that event is different enough to be worth doing on purpose.

Two sessions this time, so that there is a bystander.

```console runnable
$ printf '%s\n' "select pg_sleep(60);" > a.sql
```

```console runnable
$ printf '%s\n' "select pg_sleep(61);" > b.sql
```

```console runnable
$ psql -w -f a.sql > /dev/null 2> a.err < /dev/null &
```

```console runnable
$ psql -w -f b.sql > /dev/null 2> b.err < /dev/null &
```

```console runnable
$ until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where query like 'select pg_sleep%'")" = "2" ]; do sleep 0.2; done
```

```console runnable
$ P1=$(head -1 pg/postmaster.pid)
```

```console runnable
$ P3=$(psql -w -tAq -c "select pid from pg_stat_activity where query = 'select pg_sleep(60);'")
```

```console runnable
$ P2=$(wc -l < pg.log)
```

```console runnable
$ kill -9 $P3
```

Kill one backend, and wait for the cluster to say it is open again rather than guessing how long that takes.

```console runnable
$ until [ "$(tail -n +$((P2 + 1)) pg.log | grep -c 'ready to accept')" = "1" ]; do sleep 0.2; done
```

```console runnable
$ tail -n +$((P2 + 1)) pg.log | grep -vE 'checkpoint complete|invalid' | sed -E 's/\(PID [0-9]+\)/(PID <pid>)/' | sed -E -f mask.sed
LOG:  client backend (PID <pid>) was terminated by signal 9: Killed
DETAIL:  Failed process was running: select pg_sleep(60);
LOG:  terminating any other active server processes
LOG:  all server processes terminated; reinitializing
LOG:  database system was interrupted; last known up at <timestamp>
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo is not required
LOG:  checkpoint starting: end-of-recovery immediate wait
LOG:  database system is ready to accept connections
```

Six lines, and the first two are the ones to look for in a real log. The server names the process, the signal, and, in a detail line, the statement it was running when it died, which is often the whole diagnosis.

Then `terminating any other active server processes`, which is the part people find hard to accept. One backend died, and the postmaster deliberately killed every other session in the cluster. It does that because a backend that was killed in the middle of modifying a shared buffer may have left that buffer half written, and shared memory is shared: there is no way to isolate the damage to the session that caused it. So the only safe move is to throw away all of shared memory and rebuild it, which means ending every session.

`all server processes terminated; reinitializing` is that rebuild, and from there the lines are the ones already read. Recovery runs exactly as it did after the postmaster was killed. This time it had nothing to replay, which is the `redo is not required` line, because the last record in the log was the end-of-recovery checkpoint from the previous section and nothing has been committed since.

```console runnable
$ cat b.err
psql:b.sql:1: WARNING:  terminating connection because of crash of another server process
DETAIL:  The postmaster has commanded this server process to roll back the current transaction and exit, because another server process exited abnormally and possibly corrupted shared memory.
HINT:  In a moment you should be able to reconnect to the database and repeat your command.
psql:b.sql:1: server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
psql:b.sql:1: error: connection to server was lost
```

That is what the session that did nothing wrong was told. A warning rather than an error, with a detail line that explains the reasoning and a hint that says to reconnect, and then the connection going away underneath it. An application that retries on a lost connection survives this with a stutter. An application that does not retry reports an outage.

```console runnable
$ test "$(head -1 pg/postmaster.pid)" = "$P1" && echo "the same postmaster is still running" || echo "a different postmaster"
the same postmaster is still running
```

The postmaster is the same process it was before. It never died, so there was no new one to start, and anything watching the pid file would have seen nothing change.

```console runnable
$ psql -w -tAq -c "select count(*) as rows_in_t from t"
2001
```

And the data is intact, because a crash of one backend is handled by exactly the same mechanism as a crash of the machine.

## The switch that turns the restart off

That automatic rebuild is a setting, and there are good reasons to turn it off.

```console runnable
$ psql -w -q -c "alter system set restart_after_crash = off"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ until [ "$(psql -w -tAq -c "show restart_after_crash")" = "off" ]; do sleep 0.2; done
```

A `sighup` setting, so a reload is enough, as the module on [[configuration]] established.

```console runnable
$ psql -w -f a.sql > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where query like 'select pg_sleep%'")" = "1" ]; do sleep 0.2; done
```

```console runnable
$ P3=$(psql -w -tAq -c "select pid from pg_stat_activity where query like 'select pg_sleep%'")
```

```console runnable
$ P2=$(wc -l < pg.log)
```

```console runnable
$ kill -9 $P3
```

```console runnable
$ while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
```

```console runnable
$ tail -n +$((P2 + 1)) pg.log | sed -E 's/\(PID [0-9]+\)/(PID <pid>)/'
LOG:  client backend (PID <pid>) was terminated by signal 9: Killed
DETAIL:  Failed process was running: select pg_sleep(60);
LOG:  terminating any other active server processes
LOG:  shutting down because "restart_after_crash" is off
LOG:  database system is shut down
```

Three of those lines are the same as before and the fourth is new. Instead of reinitializing, the postmaster shut the cluster down and said which setting told it to. Nothing is recovered, nothing is restarted, and the cluster is simply gone.

```console runnable
$ pg_controldata -D pg | grep 'cluster state'
Database cluster state:               in production
```

```console runnable
$ test -f pg/postmaster.pid && echo "the pid file is still there" || echo "the pid file is gone"
the pid file is gone
```

The pid file was removed, because this shutdown was orderly as far as the postmaster was concerned, and yet the control file still says `in production`, because no shutdown checkpoint was performed. The next start will recover. That is the point of the setting: a cluster under something that supervises processes, such as a container orchestrator or a high availability manager, should let that thing decide whether to restart, rather than coming back up by itself and possibly fighting with it over who is the primary.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5771 -k /home/learner/lab/cr" start 2>&1 | grep -c 'server started'
1
```

```console runnable
$ psql -w -q -c "alter system reset restart_after_crash"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

## How long recovery takes

Recovery replays the log from the last checkpoint's redo pointer to the end. So the time it takes is decided by one thing, which is how much log is in that range, and that is decided by how long ago the last checkpoint was.

Measure it twice. First with a checkpoint immediately before the crash.

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ P2=$(wc -l < pg.log)
```

```console runnable
$ kill -9 $(head -1 pg/postmaster.pid)
```

```console runnable
$ while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5771 -k /home/learner/lab/cr" start 2>&1 | grep -c 'server started'
1
```

```console runnable
$ P4=$(tail -n +$((P2 + 1)) pg.log | grep -o 'redo starts at [0-9A-F/]*' | awk '{print $4}')
```

```console runnable
$ P5=$(tail -n +$((P2 + 1)) pg.log | grep -o 'redo done at [0-9A-F/]*' | awk '{print $4}')
```

```console runnable
$ psql -w -tAq -c "select pg_size_pretty('$P5'::pg_lsn - '$P4'::pg_lsn) as replayed"
88 bytes
```

Eighty eight bytes, which is the size of the checkpoint record itself. There was nothing else in the range, so recovery read one record and stopped.

Now the other end of the scale: a checkpoint, then two million rows, then the crash.

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ psql -w -q -c "insert into t (i) select g from generate_series(1, 2000000) g"
```

```console runnable
$ P2=$(wc -l < pg.log)
```

```console runnable
$ kill -9 $(head -1 pg/postmaster.pid)
```

```console runnable
$ while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
```

While that one is recovering there is time to catch something the previous crashes went through too quickly to show. A connection during recovery is refused, with a message of its own.

```console runnable
$ printf '%s\n' 'R=""' 'C=0' 'until [ -n "$R" ] || [ "$C" -ge 400 ]; do R=$(psql -w -tAq -c "select 1" 2>&1 | grep -o "the database system is starting up"); C=$((C + 1)); done' 'echo "${R:-the window was too short to catch it}"' > catch.sh
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5771 -k /home/learner/lab/cr" -W start > /dev/null 2>&1
```

```console runnable
$ sh catch.sh
the database system is starting up
```

`the database system is starting up`, which is the sentence to recognise when an application reports a failure to connect in the minute after a crash. The cluster is not broken and it is not refusing on authentication grounds. It has not finished replaying and it will not let anybody in until it has, because a half replayed database is not a database.

```console runnable
$ until psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.2; done
```

```console runnable
$ P4=$(tail -n +$((P2 + 1)) pg.log | grep -o 'redo starts at [0-9A-F/]*' | awk '{print $4}')
```

```console runnable
$ P5=$(tail -n +$((P2 + 1)) pg.log | grep -o 'redo done at [0-9A-F/]*' | awk '{print $4}')
```

```console runnable
$ psql -w -tAq -c "select pg_size_pretty('$P5'::pg_lsn - '$P4'::pg_lsn) as replayed"
122 MB
```

```console runnable
$ psql -w -tAq -c "select count(*) as rows_in_t from t"
2002001
```

A hundred and twenty two megabytes replayed instead of eighty eight bytes, for the same two commands, and every row is there. The ratio between those two measurements is entirely a question of when the last checkpoint happened, which makes the shape of the trade clear: checkpointing often means short recoveries and more writing, as the previous lesson's full page images showed, and checkpointing rarely means less writing and a longer wait after a crash.

## The settings that bound it

```console runnable
$ psql -w -c "select name, setting, unit, context from pg_settings where name in ('checkpoint_timeout', 'max_wal_size', 'checkpoint_completion_target', 'full_page_writes', 'restart_after_crash', 'recovery_init_sync_method') order by name"
             name             | setting | unit | context 
------------------------------+---------+------+---------
 checkpoint_completion_target | 0.9     |      | sighup
 checkpoint_timeout           | 300     | s    | sighup
 full_page_writes             | on      |      | sighup
 max_wal_size                 | 1024    | MB   | sighup
 recovery_init_sync_method    | fsync   |      | sighup
 restart_after_crash          | on      |      | sighup
(6 rows)
```

Six settings, every one of them `sighup`.

`checkpoint_timeout` and `max_wal_size` are the two that bound recovery time, and they bound it from two directions: a checkpoint happens at the timeout or when that much log has been written since the last one, whichever comes first. Five minutes and a gigabyte are the defaults, so the worst case recovery on a default cluster is whichever of those two is reached sooner.

`checkpoint_completion_target` spreads the checkpoint's writes over that fraction of the interval, so that a checkpoint is a long gentle flush rather than a spike.

`full_page_writes` is what makes replay able to repair a page that was half written when the machine died, which the previous lesson measured the cost of. Turning it off makes crash recovery unsafe on any storage that can tear a page, which is nearly all of it.

`recovery_init_sync_method` decides how the server forces the whole data directory to disk before recovery begins, which it does because a crash may have left the operating system holding writes it claimed to have made. The default opens and syncs every file, and the alternative syncs whole filesystems, which is much faster on a cluster with a great many files and only available on Linux.

`restart_after_crash` is the switch from two sections ago.

## The button that is never the answer

There is one program that can make a crashed cluster start without recovering, and the reason to mention it here is to be clear about what it does.

```console runnable
$ pg_resetwal -n -D pg 2>&1 | head -2
pg_resetwal: error: lock file "postmaster.pid" exists
pg_resetwal: hint: Is a server running?  If not, delete the lock file and try again.
```

It refuses while the server is running, which is the first of several ways it tries not to be used by accident.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_resetwal -n -D pg | grep -E "pg_control version|full_page_writes|Database block size|Bytes per WAL segment|First log segment after reset"
pg_control version number:            1800
Latest checkpoint's full_page_writes: on
Database block size:                  8192
Bytes per WAL segment:                16777216
First log segment after reset:        000000010000000000000016
```

The `-n` flag means show the control values and change nothing, which is the only way this program should ever be run by somebody who is not certain. Without it, `pg_resetwal` writes a new control file saying the cluster is clean, and throws away the log. Every change described in the records it discards is gone, and the data files are left in whatever half updated state the crash left them in, which is to say that the result is not a database that lost some transactions but a database with no guarantees about anything in it.

It exists for one situation, which is a cluster whose log is damaged beyond reading, where the choice is between a server that will not start and a server that starts with corrupt contents that can be dumped table by table and inspected. Reaching for it because a start is slow, or because the log says something alarming, destroys a database that was going to recover perfectly well in another few seconds.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5771 -k /home/learner/lab/cr" start | tail -1
server started
```

## The same job in MySQL

InnoDB does all of this, with the same mechanism and a different vocabulary, and the lines it writes are more talkative than the Postgres ones.

The server this course has been using all along is not a thing to kill, so this section builds a second one of its own, in its own directory, on its own port, with its own error log. Initialising it is one command and takes a moment.

```console runnable
$ mkdir -p $HOME/lab/cr/my
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=$HOME/lab/cr/my/data --log-error=$HOME/lab/cr/my/init.log; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=$HOME/lab/cr/my/data --port=3307 --socket=$HOME/lab/cr/my/s --log-error=$HOME/lab/cr/my/err.log --pid-file=$HOME/lab/cr/my/pid --mysqlx=0 --log-error-verbosity=3 > /dev/null 2>&1 &
```

```console runnable
$ until mysql -S $HOME/lab/cr/my/s -u root -NB -e "select 1" > /dev/null 2>&1; do sleep 0.3; done
```

```console runnable
$ mysql -S $HOME/lab/cr/my/s -u root -NB -e "select @@port, @@log_error_verbosity, @@innodb_flush_log_at_trx_commit"
3307	3	1
```

Port 3307, verbosity three, which is what it takes to see the recovery notes, and the flush setting at one, which the previous lesson established means every commit is flushed.

```console runnable
$ mysql -S $HOME/lab/cr/my/s -u root -e "create database d; create table d.t (i int primary key) engine = innodb; insert into d.t values (1), (2), (3)"
```

```console runnable
$ mysql -S $HOME/lab/cr/my/s -u root -NB -e "select count(*) from d.t"
3
```

Three rows. Now an open transaction with five hundred rows in it, and then signal 9.

```console runnable
$ printf '%s\n' "start transaction;" "insert into t select 100 + seq from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 500) select seq from s) x;" "select sleep(60);" > $HOME/lab/cr/my/hold.sql
```

```console runnable
$ mysql -S $HOME/lab/cr/my/s -u root d < $HOME/lab/cr/my/hold.sql > /dev/null 2>&1 &
```

```console runnable
$ until [ "$(mysql -S $HOME/lab/cr/my/s -u root -NB -e "select count(*) from information_schema.processlist where info like 'select sleep%'")" = "1" ]; do sleep 0.3; done
```

```console runnable
$ P7=$(wc -l < $HOME/lab/cr/my/err.log)
```

```console runnable
$ kill -9 $(cat $HOME/lab/cr/my/pid)
```

```console runnable
$ while mysql -S $HOME/lab/cr/my/s -u root -NB -e "select 1" > /dev/null 2>&1; do sleep 0.2; done
```

```console runnable
$ tail -n +$((P7 + 1)) $HOME/lab/cr/my/err.log | wc -l
0
```

Zero lines. The error log has nothing whatever to say about the server dying, for the same reason the Postgres log had nothing: a process being killed does not get to write a farewell. Everything that is known about the crash will be written by the next server, on the way up.

The socket file has to go, because the dead server left it behind and the new one will not start over it.

```console runnable
$ rm -f $HOME/lab/cr/my/s
```

```console runnable
$ mysqld --no-defaults --datadir=$HOME/lab/cr/my/data --port=3307 --socket=$HOME/lab/cr/my/s --log-error=$HOME/lab/cr/my/err.log --pid-file=$HOME/lab/cr/my/pid --mysqlx=0 --log-error-verbosity=3 > /dev/null 2>&1 &
```

```console runnable
$ until mysql -S $HOME/lab/cr/my/s -u root -NB -e "select 1" > /dev/null 2>&1; do sleep 0.3; done
```

```console runnable
$ printf '%s\n' 's/lsn = [0-9]+/lsn = <lsn>/g' 's/sequence number [0-9]+/sequence number <lsn>/' 's/batch of [0-9]+ redo/batch of <n> redo/' 's/trx_no: [0-9]+/trx_no: <n>/' 's/trx with id [0-9]+/trx with id <id>/' 's/#ib_redo[0-9]+/#ib_redo<n>/' 's/^[0-9TZ:.+-]+ [0-9]+ //' > $HOME/lab/cr/my/mask.sed
```

```console runnable
$ tail -n +$((P7 + 1)) $HOME/lab/cr/my/err.log | grep -E 'found checkpoint|parse redo|not shutdown|Starting crash recovery|Doing recovery|batch|rolled back|Rolling back|Rollback of' | sed -E -f $HOME/lab/cr/my/mask.sed | cut -c 1-130
[Note] [MY-013883] [InnoDB] The latest found checkpoint is at lsn = <lsn> in redo log file ./#innodb_redo/#ib_redo<n>.
[Note] [MY-013086] [InnoDB] Starting to parse redo log at lsn = <lsn>, whereas checkpoint_lsn = <lsn> and start_lsn = <lsn>
[Note] [MY-012551] [InnoDB] Database was not shutdown normally!
[Note] [MY-012552] [InnoDB] Starting crash recovery.
[Note] [MY-012550] [InnoDB] Doing recovery: scanned up to log sequence number <lsn>
[Note] [MY-012532] [InnoDB] Applying a batch of <n> redo log records ...
[Note] [MY-012535] [InnoDB] Apply batch completed!
[Note] [MY-013023] [InnoDB] 1 transaction(s) which must be rolled back or cleaned up in total 500 row operations to undo
[Note] [MY-013011] [InnoDB] Rolling back trx with id <id>, 500 rows to undo
[Note] [MY-013012] [InnoDB] Rollback of trx with id <id> completed
[Note] [MY-013015] [InnoDB] Rollback of non-prepared transactions completed
```

Twelve lines, and they tell the story in order.

The latest checkpoint is found, in a named redo log file, and parsing starts from there. That is `redo starts at` under another name.

`Database was not shutdown normally!` is the equivalent of the Postgres line about an improper shutdown, and `Starting crash recovery.` is the announcement. InnoDB keeps its own flag for this inside the redo log rather than in a separate control file, but the logic is identical: a clean shutdown leaves a mark, and the absence of the mark is the decision.

`Doing recovery: scanned up to log sequence number` is the scan phase, which reads forward to find the end. Then a batch of redo records is applied and the batch completes, which is the replay itself.

Then the part Postgres does not have. `1 transaction(s) which must be rolled back or cleaned up in total 500 row operations to undo` is InnoDB counting real work to be done. Those five hundred rows were inserted by a transaction that never committed, and because InnoDB keeps old row versions in an undo tablespace rather than in the table, the rows now in the index have to be physically removed. `Rolling back trx with id` and `Rollback of trx with id ... completed` are that work being done, in the background, while the server is already accepting connections.

That is the clearest difference in the module. Postgres leaves the dead row in place and relies on visibility rules, so its recovery has no undo phase at all and the length of the rollback does not affect how long recovery takes. InnoDB must undo, so a crash during a transaction that changed a million rows is followed by the undo of a million rows.

```console runnable
$ mysql -S $HOME/lab/cr/my/s -u root -NB -e "select count(*) from d.t"
3
```

Three rows, as it should be: the committed data is there and the uncommitted five hundred are gone.

For comparison, a clean shutdown of the same server.

```console runnable
$ P7=$(wc -l < $HOME/lab/cr/my/err.log)
```

```console runnable
$ mysqladmin -S $HOME/lab/cr/my/s -u root shutdown
```

```console runnable
$ while [ -f $HOME/lab/cr/my/pid ]; do sleep 0.2; done
```

```console runnable
$ tail -n +$((P7 + 1)) $HOME/lab/cr/my/err.log | grep -E 'Shutting down mysqld|Starting shutdown|Shutdown completed|Shutdown complete' | sed -E -f $HOME/lab/cr/my/mask.sed | cut -c 1-130
[System] [MY-013172] [Server] Received SHUTDOWN from user root. Shutting down mysqld (Version: 8.4.11-0ubuntu0.26.04.1).
[Note] [MY-013072] [InnoDB] Starting shutdown...
[Note] [MY-012980] [InnoDB] Shutdown completed; log sequence number <lsn>
[System] [MY-010910] [Server] /usr/sbin/mysqld: Shutdown complete (mysqld 8.4.11-0ubuntu0.26.04.1)  (Ubuntu).
```

Four lines worth keeping out of the several dozen that a shutdown at this verbosity writes. The request is logged with the account that made it, InnoDB starts its own shutdown, and `Shutdown completed; log sequence number` records the position everything was flushed to, which is the mark the next start looks for.

```console runnable
$ P7=$(wc -l < $HOME/lab/cr/my/err.log)
```

```console runnable
$ mysqld --no-defaults --datadir=$HOME/lab/cr/my/data --port=3307 --socket=$HOME/lab/cr/my/s --log-error=$HOME/lab/cr/my/err.log --pid-file=$HOME/lab/cr/my/pid --mysqlx=0 --log-error-verbosity=3 > /dev/null 2>&1 &
```

```console runnable
$ until mysql -S $HOME/lab/cr/my/s -u root -NB -e "select 1" > /dev/null 2>&1; do sleep 0.3; done
```

```console runnable
$ tail -n +$((P7 + 1)) $HOME/lab/cr/my/err.log | grep -c -E 'not shutdown normally|Starting crash recovery'
0
```

Zero. Neither of the two sentences that mean a crash appears on a clean start, which makes them the two to search for.

And now the trap.

```console runnable
$ tail -n +$((P7 + 1)) $HOME/lab/cr/my/err.log | grep -i 'crash recovery' | sed -E -f $HOME/lab/cr/my/mask.sed | cut -c 1-130
[Note] [MY-013911] [Server] Crash recovery finished in binlog engine. No attempts to commit, rollback or prepare any transactions.
[Note] [MY-013911] [Server] Crash recovery finished in InnoDB engine. No attempts to commit, rollback or prepare any transactions.
```

Two lines containing the words crash recovery, on a start that followed a perfectly clean shutdown. They are about the two engines being asked whether they have any distributed transactions left half finished, and the answer being no. Searching a MySQL error log for the phrase crash recovery therefore finds something on every start ever made, which is how a tired administrator concludes that a server has been crashing nightly for a year. The sentence that means a crash is `Database was not shutdown normally!` and the one that means recovery actually ran is `Starting crash recovery.` with the full stop.

```console runnable
$ mysql -S $HOME/lab/cr/my/s -u root -e "show variables where variable_name in ('innodb_force_recovery', 'innodb_fast_shutdown', 'innodb_flush_log_at_trx_commit')"
Variable_name	Value
innodb_fast_shutdown	1
innodb_flush_log_at_trx_commit	1
innodb_force_recovery	0
```

The last of the three is the one to know about and never to touch casually. `innodb_force_recovery` is the MySQL equivalent of the program the previous section warned about, graded from one to six, where the lower numbers skip background work and the higher ones skip the redo and undo phases themselves. Anything above three is a last resort for getting a dump out of a cluster that will not start, and the documentation says so in as many words.

```console runnable
$ mysqladmin -S $HOME/lab/cr/my/s -u root shutdown
```

## And in SQLite

SQLite has the whole of this lesson twice, because it has two journalling modes and they recover in opposite directions. Both are worth a look, because the thing that recovers in SQLite is not a server. It is whichever process opens the file next.

Start in the default mode, where the journal holds the old version of every page the transaction is about to change.

```console runnable
$ mkdir -p $HOME/lab/cr/sq
```

```console runnable
$ cd $HOME/lab/cr/sq
```

```console runnable
$ sqlite3 app.db "create table t (i integer primary key, s text)"
```

```console runnable
$ sqlite3 app.db "insert into t select value, 'row ' || value from generate_series(1, 1000)"
```

```console runnable
$ stat -c '%s bytes' app.db
24576 bytes
```

A thousand rows in twenty four kilobytes. Now a transaction big enough that it cannot be held in memory, killed in the middle with no chance to clean up.

```console runnable
$ printf '%s\n' 'import sqlite3, os' 'c = sqlite3.connect("app.db", isolation_level=None)' 'c.execute("begin exclusive")' 'c.executemany("insert into t values (?, ?)", [(i + 10000, "x" * 60) for i in range(40000)])' 'os._exit(1)' > crash.py
```

```console runnable
$ python3 crash.py; echo "exit $?"
exit 1
```

The exit code is the process being killed by itself in the middle of the transaction, which is the closest a single file database gets to a power failure.

```console runnable
$ ls app.db*
app.db
app.db-journal
```

```console runnable
$ stat -c '%s bytes' app.db
1081344 bytes
```

```console runnable
$ test -s app.db-journal && echo "the journal is there and it is not empty"
the journal is there and it is not empty
```

Two things to see there. The journal is still on disk, and the database file has grown to a megabyte, which means the uncommitted rows physically reached the database file. The transaction was larger than the page cache, so pages spilled out of memory and into the file before the commit, which is exactly the state that makes a rollback journal necessary.

Now open the database. Nothing is run, nothing is repaired by hand, and the only command is a count.

```console runnable
$ sqlite3 app.db "select count(*) from t"
1000
```

```console runnable
$ ls app.db*
app.db
```

```console runnable
$ stat -c '%s bytes' app.db
24576 bytes
```

A thousand rows, no journal, and the file is twenty four kilobytes again. The connection that opened the file found a journal that no process holds, which is what a hot journal is, copied every old page out of it back into the database, deleted it, and only then answered the question it was asked. The file physically shrank back to what it was. That is recovery by undo, and it is the opposite of what Postgres does, because the journal holds what the pages used to be rather than what they became.

The other mode is the one the first lesson introduced, where the log holds the new versions instead.

```console runnable
$ rm -f app.db
```

```console runnable
$ sqlite3 app.db "pragma journal_mode = wal"
wal
```

```console runnable
$ sqlite3 app.db "create table t (i integer primary key, s text)"
```

```console runnable
$ sqlite3 app.db "insert into t select value, 'row' from generate_series(1, 10)"
```

```console runnable
$ stat -c '%s bytes' app.db
8192 bytes
```

```console runnable
$ printf '%s\n' 'import sqlite3, os' 'c = sqlite3.connect("app.db", isolation_level=None)' 'c.execute("pragma wal_autocheckpoint = 0")' 'c.executemany("insert into t values (?, ?)", [(i + 100, "y" * 60) for i in range(5000)])' 'print(c.execute("select count(*) from t").fetchone()[0], "rows committed", flush=True)' 'os._exit(1)' > crash2.py
```

```console runnable
$ python3 crash2.py; echo "exit $?"
5010 rows committed
exit 1
```

Five thousand rows committed, with the automatic checkpoint turned off so that nothing moves them into the database file, and then the process kills itself.

```console runnable
$ stat -c '%s bytes' app.db
8192 bytes
```

```console runnable
$ ls app.db*
app.db
app.db-shm
app.db-wal
```

```console runnable
$ test -s app.db-wal && echo "the log beside it is not empty"
the log beside it is not empty
```

The database file is exactly the size it was. Every one of those five thousand committed rows is in the log file beside it and nowhere else, which is the same sentence as the first lesson's section about the row that was not in the table.

```console runnable
$ sqlite3 app.db "select count(*) from t"
5010
```

```console runnable
$ stat -c '%s bytes' app.db
356352 bytes
```

```console runnable
$ ls app.db*
app.db
```

Five thousand and ten rows, from a file that did not contain them a command ago. The connection read the log, found committed frames past the end of the database file, and served them. Then, on closing, being the last connection open, it moved them into the database file and removed the log, which is why the file has grown and the extra files are gone.

So the two modes fail in opposite directions and both are safe. In the default mode a crash leaves work that must be undone, and in the log mode it leaves work that must be redone, and in both cases the next process to open the file does it before answering anything.

## What to remember

A server knows it crashed because a clean shutdown writes `shut down` into the control file as its last act, and a crash leaves the word `in production` there. There is no flag written at the moment of death.

Recovery is not a procedure. It happens on the next start, it is reported in the log, and the operator's whole job is to read it.

The line about an invalid record length, or an invalid magic number, is how the server reports where the log ends. It is not an error, and a recovery without one would be the surprise.

A row committed after the last checkpoint comes back from the log even though it was never in the table file. That is the whole point of the previous two lessons.

An unlogged table is emptied at the first start after any crash, whether or not the crash touched it.

An insert from a transaction that never committed is replayed onto the page anyway, because the walwriter flushes records without caring about commits, and it stays invisible for want of a commit record. Postgres has no undo phase. InnoDB does, and counts the rows it has to undo in the log.

One backend killed by the kernel takes every other session in the cluster with it, because shared memory cannot be partly trusted. The postmaster survives, rebuilds, and recovers in place, unless `restart_after_crash` is off, in which case it shuts the cluster down and leaves the restart to whatever is supervising it.

How long recovery takes is how much log lies between the last checkpoint's redo pointer and the end, which is bounded by `checkpoint_timeout` and `max_wal_size` and nothing else. Eighty eight bytes after a checkpoint, a hundred and twenty two megabytes after two million rows.

A connection during recovery is refused with `the database system is starting up`, which is not a fault.

`pg_resetwal` without `-n`, and `innodb_force_recovery` above three, both trade the guarantees of the database for a server that starts. They are for getting a dump out of something broken, never for making a slow start faster.

```quiz
id: cr-q1
question: How does the server decide, on a start, whether it needs to recover?
options:
  - text: It reads the cluster state in the control file, which a clean shutdown sets to shut down and a crash leaves at in production
    correct: true
  - text: It compares the last modification times of the data files against the log
    why: No timestamps are consulted. The decision is one field in the control file.
  - text: The dying postmaster writes a crash flag that the next start reads
    why: A process killed by signal 9 writes nothing at all. That is why the mark is left by the clean path instead.
  - text: It always recovers, and simply finds nothing to do after a clean shutdown
    why: A clean start says so in the log and goes straight to accepting connections, with no redo lines at all.
explain: The running server leaves behind a word meaning the files cannot be trusted, and removes it only once it has made them trustworthy.
```

```quiz
id: cr-q2
question: Recovery logged a line about an invalid record length. What does it mean?
options:
  - text: That is where the log ends, which is the only way to find the end of a stream of records in a file created at full size
    correct: true
  - text: The log is corrupt and the cluster needs pg_resetwal
    why: Reaching for pg_resetwal here destroys a database that was about to recover normally.
  - text: A record was damaged by the crash and was skipped
    why: Nothing is skipped. Replay stops at that address because there is no further valid record.
  - text: The segment size was changed after the cluster was created
    why: The segment size cannot be changed after initdb, and that line appears on every crash recovery.
explain: A recovery that found a neat ending would be the surprise, because a crash does not leave one.
```

```quiz
id: cr-q3
question: A cluster crashes. What is true of an unlogged table in it?
options:
  - text: It is emptied at the first start afterwards, whether or not the crash touched it
    correct: true
  - text: Its rows survive, because they were written to the table file directly
    why: Some of them may have been. The server cannot tell which, so it truncates the table.
  - text: It is restored to the state of the last checkpoint
    why: There is nothing in the log to restore it from, which is the whole point of the table being unlogged.
  - text: The table is dropped and has to be created again
    why: The table and its definition remain. Only the contents go.
explain: A table whose changes were never logged cannot be recovered, and truncating it is the only safe answer.
```

```quiz
id: cr-q4
question: A transaction inserted a row and never committed. The walwriter had already flushed the log, and then the machine died. After recovery, where is that row?
options:
  - text: Replayed onto the page and invisible, because no commit record for its transaction exists
    correct: true
  - text: Never written, because uncommitted log records are not flushed
    why: The walwriter pushes out whatever has accumulated every two hundred milliseconds and does not consult commits.
  - text: Undone during recovery by reading an undo log
    why: Postgres has no undo log. That is the InnoDB answer, and InnoDB counts the rows it must undo.
  - text: Visible, because replay applies every record it finds
    why: Replay does apply it. Visibility is decided separately, by whether the transaction committed.
explain: Replay is mechanical, and a row whose transaction never committed is invisible to every snapshot there will ever be.
```

```quiz
id: cr-q5
question: The kernel kills one backend with signal 9. What does the postmaster do?
options:
  - text: Terminates every other session, rebuilds shared memory, and recovers in place
    correct: true
  - text: Terminates only that session, since the others are unaffected
    why: A backend killed mid write may have left a shared buffer half written, and shared memory cannot be partly trusted.
  - text: Exits, so that the service manager starts a new cluster
    why: That is what restart_after_crash set to off does. On the default it reinitializes instead.
  - text: Marks the affected table as needing repair and carries on
    why: There is no such mark in Postgres. The whole of shared memory is thrown away and rebuilt.
explain: The bystander session is told the postmaster has commanded it to roll back and exit, and is hinted to reconnect.
```

```quiz
id: cr-q6
question: An application reports that it cannot connect, with a message saying the database system is starting up. What is happening?
options:
  - text: Recovery has not finished, and the cluster will not accept connections until it has
    correct: true
  - text: The authentication rules have not been loaded yet
    why: Authentication is not involved. The refusal comes before any rule is consulted.
  - text: The cluster is out of connection slots
    why: That failure names connections and slots, and is the subject of the previous module.
  - text: The server is waiting for a standby to connect
    why: That is a commit waiting on synchronous replication, which hangs a session rather than refusing one.
explain: A half replayed database is not a database, so the server refuses everybody until replay is done.
```

```quiz
id: cr-q7
question: What decides how long crash recovery takes?
options:
  - text: How much log lies between the last checkpoint's redo pointer and the end of the log
    correct: true
  - text: The size of the database
    why: A terabyte that has not changed since the last checkpoint recovers in milliseconds.
  - text: The number of transactions that were open at the moment of the crash
    why: That matters in InnoDB, which must undo them. In Postgres it costs nothing.
  - text: The setting for the flush method
    why: That decides which system call forces a file, and has nothing to do with the length of the replay.
explain: Which is why checkpoint_timeout and max_wal_size are the two settings that bound recovery time, from two directions.
```

```quiz
id: cr-q8
question: A cluster will not start after a power failure. What does running pg_resetwal without -n do?
options:
  - text: Writes a control file saying the cluster is clean and discards the log, leaving the data files in whatever state the crash left them
    correct: true
  - text: Replays the log more aggressively than a normal start
    why: It replays nothing. It throws the log away.
  - text: Repairs the damaged records in the log and then recovers
    why: Nothing in it repairs a record. It resets the control file and the log position.
  - text: Starts the cluster read only so the data can be dumped
    why: That is the goal people have when they reach for it, but the mechanism is destructive, not read only.
explain: It exists to get a dump out of a cluster whose log cannot be read, and is never the way to make a slow start faster.
```

```quiz
id: cr-q9
question: A MySQL error log contains the line about crash recovery finishing in the binlog engine. What does it tell you?
options:
  - text: Nothing about a crash, since that line is written on every start, clean or not
    correct: true
  - text: That InnoDB replayed its redo log on this start
    why: That would be the line saying crash recovery is starting, preceded by the one saying the database was not shut down normally.
  - text: That a transaction was rolled back during recovery
    why: Rollbacks are reported with their transaction id and the number of rows to undo.
  - text: That the binary log was damaged and had to be rebuilt
    why: The line is about asking each engine whether it has half finished distributed transactions, and being told no.
explain: Searching the log for the phrase crash recovery finds something on every start ever made, which is how a clean server gets a reputation for crashing nightly.
```

```task
id: cr-state
title: "The word that decides"
goal: |
  Build a cluster of your own on port 5772 in this folder, with autovacuum off and no log line prefix. Fill a table, stop the server cleanly, then start it and kill it the way a machine dies, and write four files.

  1. `clean.txt` -- the cluster state from the control file after the clean stop, the value only.
  2. `crash.txt` -- the cluster state after the postmaster has been killed with signal 9.
  3. `recovery.txt` -- the one line from the next start saying that recovery is in progress.
  4. `after.txt` -- how many rows the table holds once that start has finished.
folder: /home/learner/lab/cr-lab/state
setup: |
  mkdir -p /home/learner/lab/cr-lab/state
  rm -f /home/learner/lab/cr-lab/state/clean.txt /home/learner/lab/cr-lab/state/crash.txt /home/learner/lab/cr-lab/state/recovery.txt /home/learner/lab/cr-lab/state/after.txt
  if [ -f /home/learner/lab/cr-lab/state/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/cr-lab/state/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'pg_controldata prints the state as Database cluster state followed by the value, so cut the field after the colon and strip the spaces.'
  - 'The pid of the postmaster is the first line of postmaster.pid inside the data directory.'
  - 'After the kill, wait for the cluster to stop answering rather than sleeping, by looping while a one row query still succeeds.'
  - 'Record the length of the log file before the crash so that the lines from the next start can be read with tail starting at that line plus one.'
checks:
  - name: the word after a clean stop
    run: cd /home/learner/lab/cr-lab/state && test -s clean.txt && cat clean.txt
    expect: |
      shut down
  - name: and after a kill
    run: cd /home/learner/lab/cr-lab/state && test -s crash.txt && cat crash.txt
    expect: |
      in production
  - name: the line that says so
    run: cd /home/learner/lab/cr-lab/state && test -s recovery.txt && cat recovery.txt
    expect: |
      database system was not properly shut down; automatic recovery in progress
  - name: and the rows came back
    run: cd /home/learner/lab/cr-lab/state && test -s after.txt && cat after.txt
    expect: |
      10000
timeout: 300
solution: |
  cd /home/learner/lab/cr-lab/state
  rm -f clean.txt crash.txt recovery.txt after.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cr-lab/state
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5772 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5772 PGDATABASE=postgres
  psql -w -q -c "create table t as select g i from generate_series(1, 5000) g"
  pg_ctl -D pg -m fast stop > /dev/null
  pg_controldata -D pg | grep 'cluster state' | sed -E 's/^[^:]*: *//' > clean.txt
  pg_ctl -D pg -l pg.log -o "-p 5772 -k $T" start > /dev/null
  psql -w -q -c "insert into t select g from generate_series(1, 5000) g"
  P=$(wc -l < pg.log)
  kill -9 $(head -1 pg/postmaster.pid)
  while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
  pg_controldata -D pg | grep 'cluster state' | sed -E 's/^[^:]*: *//' > crash.txt
  pg_ctl -D pg -l pg.log -o "-p 5772 -k $T" start > /dev/null 2>&1
  tail -n +$((P + 1)) pg.log | grep -o 'database system was not properly shut down; automatic recovery in progress' > recovery.txt
  psql -w -tAq -c "select count(*) from t" > after.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cr-undo
title: "What survives and what does not"
goal: |
  Build a cluster of your own on port 5773 in this folder, with autovacuum off and no log line prefix. Give it an ordinary table and an unlogged one, leave a transaction open, crash it, and then crash it a second time as soon as it comes up, and write four files.

  1. `logged.txt` -- how many committed rows the ordinary table holds after recovery, counting only the positive ones.
  2. `unlogged.txt` -- how many rows the unlogged table holds after recovery.
  3. `open.txt` -- how many rows the abandoned transaction left visible.
  4. `twice.txt` -- the line from the second crash saying there was nothing to replay.
folder: /home/learner/lab/cr-lab/undo
setup: |
  mkdir -p /home/learner/lab/cr-lab/undo
  rm -f /home/learner/lab/cr-lab/undo/logged.txt /home/learner/lab/cr-lab/undo/unlogged.txt /home/learner/lab/cr-lab/undo/open.txt /home/learner/lab/cr-lab/undo/twice.txt
  if [ -f /home/learner/lab/cr-lab/undo/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/cr-lab/undo/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'A thousand rows in each table, a checkpoint, then five hundred more in the logged one so that some of its rows are only in the log.'
  - 'Hold a transaction open by writing begin, an insert and a sleep into a file and running psql on it in the background with its input taken from /dev/null.'
  - 'Wait for the flush position to catch up with the insert position before killing the server, or the record of the uncommitted insert may never reach the disk.'
  - 'The second crash has nothing to replay only if nothing happens between the first recovery finishing and the second kill, so read the counts at the very end.'
checks:
  - name: the committed rows
    run: cd /home/learner/lab/cr-lab/undo && test -s logged.txt && cat logged.txt
    expect: |
      1500
  - name: the unlogged ones
    run: cd /home/learner/lab/cr-lab/undo && test -s unlogged.txt && cat unlogged.txt
    expect: |
      0
  - name: the abandoned transaction
    run: cd /home/learner/lab/cr-lab/undo && test -s open.txt && cat open.txt
    expect: |
      0
  - name: nothing left to replay
    run: cd /home/learner/lab/cr-lab/undo && test -s twice.txt && cat twice.txt
    expect: |
      redo is not required
timeout: 300
solution: |
  cd /home/learner/lab/cr-lab/undo
  rm -f logged.txt unlogged.txt open.txt twice.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cr-lab/undo
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5773 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5773 PGDATABASE=postgres
  psql -w -q -c "create table t (i int)"
  psql -w -q -c "create unlogged table u (i int)"
  psql -w -q -c "insert into t select g from generate_series(1, 1000) g"
  psql -w -q -c "insert into u select g from generate_series(1, 1000) g"
  psql -w -q -c "checkpoint"
  psql -w -q -c "insert into t select g from generate_series(1, 500) g"
  printf '%s\n' "begin;" "insert into t values (-1);" "select pg_sleep(60);" > hold.sql
  psql -w -f hold.sql > /dev/null 2>&1 < /dev/null &
  until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where query like 'select pg_sleep%'")" = "1" ]; do sleep 0.2; done
  until [ "$(psql -w -tAq -c "select pg_current_wal_flush_lsn() >= pg_current_wal_insert_lsn()")" = "t" ]; do sleep 0.2; done
  kill -9 $(head -1 pg/postmaster.pid)
  while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
  pg_ctl -D pg -l pg.log -o "-p 5773 -k $T" start > /dev/null 2>&1
  P=$(wc -l < pg.log)
  kill -9 $(head -1 pg/postmaster.pid)
  while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
  pg_ctl -D pg -l pg.log -o "-p 5773 -k $T" start > /dev/null 2>&1
  tail -n +$((P + 1)) pg.log | grep -o 'redo is not required' > twice.txt
  psql -w -tAq -c "select count(*) from t where i > 0" > logged.txt
  psql -w -tAq -c "select count(*) from u" > unlogged.txt
  psql -w -tAq -c "select count(*) from t where i = -1" > open.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: cr-size
title: "How much there is to replay"
goal: |
  Build a cluster of your own on port 5774 in this folder, with autovacuum off and no log line prefix. Crash it twice, once straight after a checkpoint and once after a hundred thousand rows, compare the two replay distances, and then turn the automatic restart off and crash a backend. Write four files.

  1. `small.txt` -- the words under a kilobyte, if the replay after the checkpoint was smaller than 1024 bytes.
  2. `big.txt` -- the words over a megabyte, if the replay after the hundred thousand rows was larger than 1048576 bytes.
  3. `down.txt` -- the log line naming the setting that stopped the cluster coming back.
  4. `gone.txt` -- the word gone, if the pid file is no longer there.
folder: /home/learner/lab/cr-lab/size
setup: |
  mkdir -p /home/learner/lab/cr-lab/size
  rm -f /home/learner/lab/cr-lab/size/small.txt /home/learner/lab/cr-lab/size/big.txt /home/learner/lab/cr-lab/size/down.txt /home/learner/lab/cr-lab/size/gone.txt
  if [ -f /home/learner/lab/cr-lab/size/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/cr-lab/size/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The two addresses are in the lines saying where redo starts and where it is done, and the difference between two values of the pg_lsn type is a number of bytes.'
  - 'Take the length of the log file before each crash so that the right pair of lines is read afterwards.'
  - 'restart_after_crash is a sighup setting, so alter system and a reload are enough, and the reload is worth waiting for.'
  - 'Kill a backend rather than the postmaster for the last part, since the setting is about what the postmaster does when a child dies.'
checks:
  - name: a checkpoint and nothing else
    run: cd /home/learner/lab/cr-lab/size && test -s small.txt && cat small.txt
    expect: |
      under a kilobyte
  - name: a hundred thousand rows
    run: cd /home/learner/lab/cr-lab/size && test -s big.txt && cat big.txt
    expect: |
      over a megabyte
  - name: the setting that stopped it
    run: cd /home/learner/lab/cr-lab/size && test -s down.txt && cat down.txt
    expect: |
      shutting down because "restart_after_crash" is off
  - name: and the pid file
    run: cd /home/learner/lab/cr-lab/size && test -s gone.txt && cat gone.txt
    expect: |
      gone
timeout: 300
solution: |
  cd /home/learner/lab/cr-lab/size
  rm -f small.txt big.txt down.txt gone.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/cr-lab/size
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5774 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5774 PGDATABASE=postgres
  psql -w -q -c "create table t (i int)"
  psql -w -q -c "checkpoint"
  P=$(wc -l < pg.log)
  kill -9 $(head -1 pg/postmaster.pid)
  while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
  pg_ctl -D pg -l pg.log -o "-p 5774 -k $T" start > /dev/null 2>&1
  A=$(tail -n +$((P + 1)) pg.log | grep -o 'redo starts at [0-9A-F/]*' | awk '{print $4}')
  B=$(tail -n +$((P + 1)) pg.log | grep -o 'redo done at [0-9A-F/]*' | awk '{print $4}')
  N=$(psql -w -tAq -c "select '$B'::pg_lsn - '$A'::pg_lsn")
  test "$N" -lt 1024 && echo "under a kilobyte" > small.txt
  psql -w -q -c "checkpoint"
  psql -w -q -c "insert into t select g from generate_series(1, 100000) g"
  P=$(wc -l < pg.log)
  kill -9 $(head -1 pg/postmaster.pid)
  while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
  pg_ctl -D pg -l pg.log -o "-p 5774 -k $T" start > /dev/null 2>&1
  A=$(tail -n +$((P + 1)) pg.log | grep -o 'redo starts at [0-9A-F/]*' | awk '{print $4}')
  B=$(tail -n +$((P + 1)) pg.log | grep -o 'redo done at [0-9A-F/]*' | awk '{print $4}')
  N=$(psql -w -tAq -c "select '$B'::pg_lsn - '$A'::pg_lsn")
  test "$N" -gt 1048576 && echo "over a megabyte" > big.txt
  psql -w -q -c "alter system set restart_after_crash = off"
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  until [ "$(psql -w -tAq -c "show restart_after_crash")" = "off" ]; do sleep 0.2; done
  printf '%s\n' "select pg_sleep(60);" > hold.sql
  psql -w -f hold.sql > /dev/null 2>&1 < /dev/null &
  until [ "$(psql -w -tAq -c "select count(*) from pg_stat_activity where query like 'select pg_sleep%'")" = "1" ]; do sleep 0.2; done
  Q=$(psql -w -tAq -c "select pid from pg_stat_activity where query like 'select pg_sleep%'")
  P=$(wc -l < pg.log)
  kill -9 $Q
  while psql -w -tAq -c "select 1" > /dev/null 2>&1; do sleep 0.1; done
  tail -n +$((P + 1)) pg.log | grep -o 'shutting down because .*' > down.txt
  test -f pg/postmaster.pid && echo present > gone.txt || echo gone > gone.txt
```
