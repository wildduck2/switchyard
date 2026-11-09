---
id: starting-and-stopping
title: "Starting and stopping"
summary: "Start, stop, reload and interrogate a server with pg_ctl, read the three shutdown modes and the signals underneath them, and watch what the control file says after each one."
minutes: 45
objectives:
  - "Start a server with its own port and socket directory and account for every line of its first log."
  - "Read a running server's paperwork from the outside with status, postmaster.pid and postmaster.opts."
  - "Choose between the smart, fast and immediate shutdown modes and say what each one costs."
  - "Reload a configuration without a restart and recognise a setting that cannot be reloaded."
  - "Map the three modes onto the three signals, and say what the same job looks like in MySQL and in SQLite."
---

The last lesson ended with a cluster of our own and one line about starting it. That line passed a port and a socket directory through to the server, waited for it to come up, and printed two words. This lesson is about that program, because starting a server is the easy half: stopping one is where the decisions are, and the difference between the three ways to stop a Postgres server is the difference between a clean afternoon and an hour of recovery you did not plan.

Everything here happens in `/home/learner/lab/ss-lab`, where a cluster named `mine` has already been created by `initdb` with the `C.UTF-8` locale and the `UTF8` encoding, exactly as the previous lesson did it. Nothing has started it yet.

## The program

```console runnable
$ readlink /usr/local/bin/pg_ctl
/usr/lib/postgresql/18/bin/pg_ctl
```

```console runnable
$ pg_ctl --version
pg_ctl (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

`pg_ctl` lives in the versioned binary directory with the rest of the server programs, and the sandbox has linked it onto the path. On a plain Debian or Ubuntu machine it is not on your path at all, for the same reason `initdb` is not, and the wrapper the packaging wants you to use instead is the subject of the next lesson.

```console runnable
$ pg_ctl --help | grep -c .
38
```

Thirty eight lines of help, which makes this the smallest interface of any program in the module. Nine of those lines are the subcommands.

```console runnable
$ pg_ctl --help | sed -n '3,16p'
Usage:
  pg_ctl init[db]   [-D DATADIR] [-s] [-o OPTIONS]
  pg_ctl start      [-D DATADIR] [-l FILENAME] [-W] [-t SECS] [-s]
                    [-o OPTIONS] [-p PATH] [-c]
  pg_ctl stop       [-D DATADIR] [-m SHUTDOWN-MODE] [-W] [-t SECS] [-s]
  pg_ctl restart    [-D DATADIR] [-m SHUTDOWN-MODE] [-W] [-t SECS] [-s]
                    [-o OPTIONS] [-c]
  pg_ctl reload     [-D DATADIR] [-s]
  pg_ctl status     [-D DATADIR]
  pg_ctl promote    [-D DATADIR] [-W] [-t SECS] [-s]
  pg_ctl logrotate  [-D DATADIR] [-s]
  pg_ctl kill       SIGNALNAME PID

Common options:
```

Nine things it can do, and the shape of the list is worth a moment. `init` is `initdb` under another name, which is why the last lesson could have been written with this program instead. `start`, `stop` and `restart` are the three everybody knows. `reload` and `status` ask the running server for something rather than changing its life. `promote` belongs to a standby and will come back in the module on [[replication]]. `logrotate` is for one specific configuration which we will set up at the end. And `kill` is the escape hatch, a way to send one of eight named signals to a process, which exists because the three shutdown modes are three signals and sometimes you want to say so directly.

Two of the blocks further down the help text are the whole lesson in miniature.

```console runnable
$ pg_ctl --help | sed -n '/Shutdown modes/,/^$/p'
Shutdown modes are:
  smart       quit after all clients have disconnected
  fast        quit directly, with proper shutdown (default)
  immediate   quit without complete shutdown; will lead to recovery on restart
```

```console runnable
$ pg_ctl --help | sed -n '/Allowed signal names/,/^$/p'
Allowed signal names for kill:
  ABRT HUP INT KILL QUIT TERM USR1 USR2
```

Three modes, with the middle one named as the default, and a sentence each that is more precise than it looks. Smart waits for clients. Fast does not wait but shuts down properly. Immediate does not shut down properly at all and says out loud that the next start will have to recover. The eight signal names are the standard ones, and the three that matter here map one to one onto the three modes.

## Starting one

```console runnable
$ ls mine | wc -l
22
```

```console runnable
$ pg_controldata -D mine | grep 'cluster state'
Database cluster state:               shut down
```

Twenty two entries, which is what `initdb` leaves behind, and a control file that says the cluster is shut down. That state is the server's own record of how it last stopped, and by the end of this lesson it will have said three different things.

```console runnable
$ pg_ctl -D mine status; echo "exit $?"
pg_ctl: no server running
exit 3
```

The first useful fact about `pg_ctl` is that it answers questions with exit codes as well as with words. Three means no server is running here. Zero will mean one is. Four, which the last lesson met by accident, means the directory is not a data directory at all. A script that cares about the difference reads the exit code, and a person reads the line above it.

```console runnable
$ pg_ctl -D mine -l mine/server.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix=" start
waiting for server to start.... done
server started
```

Four things are happening on that command line. `-D` names the data directory. `-l` names a file to send the server's own output to, which matters because without it the server writes to whatever `pg_ctl` inherited and you lose it the moment the terminal closes. `-o` passes options through to the server itself rather than to `pg_ctl`, which is how the port and the socket directory get set, and the socket directory is the one the last lesson had to override because the compiled in default belongs to the `postgres` user. The fourth thing is invisible: `pg_ctl` waited. It polls the server until it can connect, and only then prints `server started`. The flag for that is `-w` and it has been the default since version ten, which is why you never see it written down.

The dots are one poll each. Four of them here means the server was answering in under half a second.

```console runnable
$ wc -l < mine/server.log
6
```

```console runnable
$ grep -E 'starting PostgreSQL|listening on' mine/server.log | fold -s -w 92
LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, 
compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
LOG:  listening on IPv6 address "::1", port 5441
LOG:  listening on IPv4 address "127.0.0.1", port 5441
LOG:  listening on Unix socket "/home/learner/lab/ss-lab/mine/.s.PGSQL.5441"
```

```console runnable
$ grep -E 'was shut down at|ready to accept' mine/server.log | sed 's/ at .*/ at <timestamp>/'
LOG:  database system was shut down at <timestamp>
LOG:  database system is ready to accept connections
```

Six lines, and every one of them is worth being able to read. The first names the version, the platform triple and the compiler, which is the same string `select version()` returns and the reason a bug report always starts with it. The next three are one per address the server is listening on, and they are the proof that `-o` arrived: both loopback addresses carry port 5441, and the Unix socket is in the directory we named rather than in `/var/run/postgresql`. Then a line saying when the cluster was last shut down, which is read out of the control file and is how the server decided no recovery was needed. And then the line every start is waiting for.

That last line is also the one a health check greps for, and the module on [[monitoring]] built one around the fact that nothing else in the log means the server is open for business.

```console runnable
$ pg_ctl -D mine status | sed 's/PID: [0-9]*/PID: NNN/' | fold -s -w 92
pg_ctl: server is running (PID: NNN)
/usr/lib/postgresql/18/bin/postgres "-D" "mine" "-p" "5441" "-k" 
"/home/learner/lab/ss-lab/mine" "-c" "log_line_prefix="
```

```console runnable
$ pg_ctl -D mine status > /dev/null; echo "exit $?"
exit 0
```

Now `status` has something to say, and what it says is the whole command line the server was started with. That is not a guess: `pg_ctl` reads it out of a file.

```console runnable
$ fold -s -w 92 mine/postmaster.opts
/usr/lib/postgresql/18/bin/postgres "-D" "mine" "-p" "5441" "-k" 
"/home/learner/lab/ss-lab/mine" "-c" "log_line_prefix="
```

`postmaster.opts` is written by the server at startup and holds the exact argument vector, each argument quoted separately. One command uses it: `restart`, which re-runs it so that a restarted server keeps the options the original was given. It is also the only place a machine you inherited will tell you what somebody typed six months ago, assuming nobody has restarted the cluster through a wrapper since.

```console runnable
$ wc -l < mine/postmaster.pid
8
```

```console runnable
$ awk 'NR == 2 || NR == 4 || NR == 5 || NR == 6 {print NR, $0}' mine/postmaster.pid
2 /home/learner/lab/ss-lab/mine
4 5441
5 /home/learner/lab/ss-lab/mine
6 localhost
```

```console runnable
$ awk 'NR == 8 {print NR, $1}' mine/postmaster.pid
8 ready
```

Eight lines in the other file, and five of them are stable enough to read as a table. Line one is the postmaster's process id, line three is the start time as seconds since the epoch, and line seven is the shared memory key and identifier, so those three change on every start and are left out above. What is left says the data directory, the port, the socket directory, the first listening address, and the word `ready`.

That last line is the interesting one, because it is not a file somebody writes once. The postmaster rewrites line eight as its own state changes, so a server that is still starting up says `starting`, one that is in recovery says something else again, and the line that says `ready` is the quickest answer to whether a server is open without connecting to it. The whole file is also the lock that stops two servers using one data directory, which is the error at the end of this lesson.

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -tAq -d postgres -c "select current_setting('port'), pg_is_in_recovery()"
5441|f
```

And from the inside, the same two facts: the port is the one we asked for, and the server is not in recovery, which it will be able to say something different about shortly.

## Smart, when there is nobody there

```console runnable
$ pg_ctl -D mine -m smart stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ pg_controldata -D mine | grep 'cluster state'
Database cluster state:               shut down
```

```console runnable
$ grep -E 'shutdown request|shutting down|is shut down' mine/server.log
LOG:  received smart shutdown request
LOG:  shutting down
LOG:  database system is shut down
```

With no clients connected the smart mode is indistinguishable from the other two from the outside, and the three log lines are the whole story of a clean shutdown. The server received the request, it shut down, and it is now shut down. Between the second line and the third it ran a checkpoint, which is the part that takes the time on a busy server and the part the immediate mode skips. The control file agrees, and that word `shut down` is what the next start reads to decide it has nothing to recover.

Three lines of log and one word in the control file. Remember both, because the next two modes change one of them each.

## The client that will not go away

```console runnable
$ pg_ctl -D mine -l mine/r2.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix=" start > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -d postgres -c "begin" -c "select pg_sleep(120)" > hold.log 2>&1 & until psql -h /home/learner/lab/ss-lab/mine -p 5441 -tAq -d postgres -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep'" | grep -qx 1; do :; done; echo "one session is holding a transaction open"
one session is holding a transaction open
```

That command does three things on one line. It starts a `psql` in the background which opens a transaction and then sits in `pg_sleep` for two minutes, it waits until the server can see that session sleeping, and then it says so. The waiting matters: a session takes a few milliseconds to appear and every measurement after this depends on it being there.

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -d postgres -c "select pid <> pg_backend_pid() as other, state, wait_event from pg_stat_activity where backend_type = 'client backend' order by 1"
 other | state  | wait_event 
-------+--------+------------
 f     | active | 
 t     | active | PgSleep
(2 rows)
```

Two client backends, which is one more than you might expect, because the `psql` asking the question is also a client. The one that is not us is active and waiting on `PgSleep`, which is the server telling us it is inside a function that is deliberately doing nothing. It also holds an open transaction, which is the part the smart mode cares about.

```console runnable
$ pg_ctl -D mine -m smart -t 5 stop; echo "exit $?"
waiting for server to shut down........ failed
pg_ctl: server does not shut down
HINT: The "-m fast" option immediately disconnects sessions rather than
waiting for session-initiated disconnection.
exit 1
```

This is the mode's whole character in one reading. Smart means wait for every client to disconnect of its own accord, and this client has no intention of doing so for another two minutes. The `-t 5` gave it five seconds, the dots are the polls, and `failed` is `pg_ctl` giving up rather than the server failing. The exit code is one, and the hint is unusually direct about what to do instead.

What `-t` does not do is cancel the shutdown. It only stops `pg_ctl` waiting.

```console runnable
$ pg_ctl -D mine status | sed 's/PID: [0-9]*/PID: NNN/' | fold -s -w 92
pg_ctl: server is running (PID: NNN)
/usr/lib/postgresql/18/bin/postgres "-D" "mine" "-p" "5441" "-k" 
"/home/learner/lab/ss-lab/mine" "-c" "log_line_prefix="
```

```console runnable
$ grep 'shutdown request' mine/r2.log
LOG:  received smart shutdown request
```

The server is still running, and it has already received the smart shutdown request. It is now in a state with no name in the documentation and an obvious meaning: it will not take new work, and it will exit the moment the last session leaves. Which is exactly what a new client discovers.

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -d postgres -c "select 1" 2>&1 | sed 's|socket "[^"]*"|socket "<dir>/.s.PGSQL.5441"|' | fold -s -w 92
psql: error: connection to server on socket "<dir>/.s.PGSQL.5441" failed: FATAL:  the 
database system is shutting down
```

A refusal, as a `FATAL` from the server rather than a connection error from the client. This is the shape of the mistake the smart mode is famous for: somebody runs it before lunch, one application connection is sitting idle in a transaction, and the server spends an hour turning away every new connection while never actually stopping. The deployment is broken in both directions at once and the log says nothing except this line, once per attempt.

So the smart mode is for a server you know is idle, and the knowledge has to come from somewhere other than hope. The module on [[monitoring]] has the query for it.

```console runnable
$ pg_ctl -D mine -m fast stop; echo "exit $?"
waiting for server to shut down.... done
server stopped
exit 0
```

```console runnable
$ cat hold.log
BEGIN
FATAL:  terminating connection due to administrator command
server closed the connection unexpectedly
	This probably means the server terminated abnormally
	before or while processing the request.
connection to server was lost
```

Fast, which is the default, and the difference is in the client's output rather than ours. The session was terminated by the server with a message that names the reason as an administrator command, which is the same message a `pg_terminate_backend` produces, and then `psql` noticed its connection had gone. Any transaction that session had open was rolled back, which is the honest half of the mode: nothing is lost that was committed, and nothing is kept that was not.

```console runnable
$ grep -E 'shutdown request|is shut down' mine/r2.log
LOG:  received smart shutdown request
LOG:  received fast shutdown request
LOG:  database system is shut down
```

```console runnable
$ pg_controldata -D mine | grep 'cluster state'
Database cluster state:               shut down
```

Both requests in the log now, in the order they arrived, and the cluster state is `shut down` again. That is the point worth holding on to: a fast shutdown is a clean shutdown. It disconnects people, which is rude, but it checkpoints and it writes the state, and the next start has nothing to do. The two modes differ in who waits, not in what the files look like afterwards.

## Immediate, and the recovery that follows

```console runnable
$ pg_ctl -D mine -l mine/r3.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix=" start > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -d postgres -c "create table survivor (note text)" -c "insert into survivor values ('written before the crash')"
CREATE TABLE
INSERT 0 1
```

One table and one committed row, so that there is something to lose.

```console runnable
$ pg_ctl -D mine -m immediate stop; echo "exit $?"
waiting for server to shut down.... done
server stopped
exit 0
```

```console runnable
$ grep -E 'shutdown request|is shut down' mine/r3.log
LOG:  received immediate shutdown request
LOG:  database system is shut down
```

From the outside that looked exactly like the fast shutdown, and `pg_ctl` even says `server stopped`, which is true. The log has one line fewer than the clean shutdowns did: there is no `shutting down` and no checkpoint, because the postmaster did not ask its children to finish, it killed them. The last line still says the system is shut down, which is the log being more cheerful than the facts warrant.

```console runnable
$ pg_controldata -D mine | grep 'cluster state'
Database cluster state:               in production
```

There is the difference, and it is one word in one file. The cluster state says `in production`, which is what it said the whole time the server was up, because that is the only thing the field ever says while a server is running. The state is not a verdict written at the end: it is set to `in production` when the server starts and set to `shut down` only by a clean exit. An immediate shutdown never gets to the second part, so the file is left saying what it said a second earlier, and that is precisely the signal the next start needs.

This is the same mechanism as a power cut, a kernel panic, a container killed by its runtime, or an out of memory kill of the postmaster. None of those get to write the file either, so all of them look identical to this.

```console runnable
$ pg_ctl -D mine -l mine/r4.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix=" start
waiting for server to start.... done
server started
```

```console runnable
$ grep -E 'not properly shut down|redo starts at|ready to accept' mine/r4.log | sed 's|0/[0-9A-F]*|0/LSN|'
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo starts at 0/LSN
LOG:  database system is ready to accept connections
```

The start took exactly as long as the others and the server came up, but the log is three lines longer and those lines are the whole of crash recovery. The first announces what the control file told it. The second names the write ahead log position it is replaying from, which is the last checkpoint rather than the last write, and which the command above masks because the number is different every time. The line after it, trimmed here, reports how long the replay took and is the one worth looking at on a real server, because a server that crashed with a lot of dirty data can spend minutes there. Then the system is ready.

```console runnable
$ pg_controldata -D mine | grep 'cluster state'
Database cluster state:               in production
```

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -tAq -d postgres -c "select count(*), max(note) from survivor"
1|written before the crash
```

The state is back to `in production` because the server is running again, and the committed row is there. That is the contract: an immediate shutdown loses nothing that was committed, because a commit means the write ahead log record reached the disk, and recovery replays it. What it loses is the time, and on a server with a large `shared_buffers` and a long interval since the last checkpoint, the time is not small. The mechanics of that replay, and the settings that decide how much of it there can be, are the module on [[durability-and-recovery]].

So the three modes are a choice between three costs. Smart costs you an unbounded wait on other people's sessions. Fast costs those sessions their open transactions. Immediate costs you a recovery on the way back up. Nobody should be typing `-m immediate` on a database they care about unless the alternative is worse, and the honest case for it is a server that will not shut down any other way.

## Reload, which is not a restart

```console runnable
$ pg_ctl -D mine reload; echo "exit $?"
server signaled
exit 0
```

```console runnable
$ until grep -q 'received SIGHUP' mine/r4.log; do :; done; grep -c 'received SIGHUP' mine/r4.log
1
```

`server signaled` rather than `done`, because there is nothing to wait for. A reload is one signal and `pg_ctl` has no way to know when the server has finished acting on it, so it returns immediately and the proof arrives in the log a moment later. The command above waits for that line before counting it, which is the only honest way to measure something asynchronous.

Three things do exactly this and nothing else: this subcommand, a `SIGHUP` sent by hand, and `select pg_reload_conf()` from a client. All three re-read the configuration files and apply what can be applied.

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -d postgres -c "alter system set log_min_duration_statement = '250ms'" -c "alter system set max_connections = 120"
ALTER SYSTEM
ALTER SYSTEM
```

```console runnable
$ cat mine/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
log_min_duration_statement = '250ms'
max_connections = '120'
```

Two settings changed through SQL, which is the way the module on [[configuration]] recommends for a server you cannot easily edit files on, and both landed in the same generated file. `postgresql.auto.conf` is read after `postgresql.conf`, so whatever is in it wins, and the two comment lines at the top are the server telling you not to edit it because it rewrites the file wholesale.

Neither setting has taken effect yet. That is the point of the next two commands.

```console runnable
$ pg_ctl -D mine reload > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ until grep -q 'cannot be changed without restarting' mine/r4.log; do :; done; grep -E 'parameter|received SIGHUP' mine/r4.log | tail -4
LOG:  received SIGHUP, reloading configuration files
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "log_min_duration_statement" changed to "250ms"
LOG:  parameter "max_connections" cannot be changed without restarting the server
```

Four lines, and the last two are the lesson. One setting changed and the server says so, naming it and its new value. The other cannot be changed without restarting the server, and the server says that too, in the same place, at the same severity. Both lines are `LOG`, which means a server whose log level hides `LOG` messages will apply one of your two changes in silence and ignore the other in silence.

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -d postgres -c "select name, setting, unit, pending_restart from pg_settings where name in ('log_min_duration_statement','max_connections')"
            name            | setting | unit | pending_restart 
----------------------------+---------+------+-----------------
 log_min_duration_statement | 250     | ms   | f
 max_connections            | 100     |      | t
(2 rows)
```

The same two facts from the catalog, which is where you look when you did not read the log. `log_min_duration_statement` is now 250 with a unit of milliseconds, which is the value we asked for. `max_connections` is still 100, which is not, and its `pending_restart` is true. That column means exactly one thing: the value in the files is different from the value this server is using, and only a restart will close the gap. The module on [[configuration]] has the full table of contexts behind this, and the short version is that anything the postmaster allocates shared memory for cannot move while the postmaster is alive.

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -tAq -d postgres -c "alter system reset all"; pg_ctl -D mine reload > /dev/null; echo "exit $?"
exit 0
```

Put it back, so that the rest of the lesson is not reading a server with half an experiment in it. `alter system reset all` empties the generated file, and the reload makes the server forget it ever saw it.

## The signals underneath

```console runnable
$ pg_ctl kill HUP $(head -1 mine/postmaster.pid); echo "exit $?"
exit 0
```

```console runnable
$ until [ "$(grep -c 'received SIGHUP' mine/r4.log)" = 4 ]; do :; done; grep -c 'received SIGHUP' mine/r4.log
4
```

That is the same reload again, sent by hand to the process id from the first line of `postmaster.pid`, and the count proves it arrived: four `SIGHUP` lines for four reloads, three through `pg_ctl` and one through `kill`. There is no difference between them at all, because `pg_ctl reload` is a signal and nothing more.

```console runnable
$ pg_ctl kill BOGUS 1; echo "exit $?"
pg_ctl: unrecognized signal name "BOGUS"
Try "pg_ctl --help" for more information.
exit 1
```

The signal name is checked by `pg_ctl` against the eight the help lists, not by the kernel, which is why a typo gets a readable error and an exit code of one rather than a process somewhere receiving something unexpected.

The other three signals are the three shutdown modes, and the easiest way to believe it is to send them.

```console runnable
$ psql -h /home/learner/lab/ss-lab/mine -p 5441 -d postgres -c "begin" -c "select pg_sleep(120)" > hold2.log 2>&1 & until psql -h /home/learner/lab/ss-lab/mine -p 5441 -tAq -d postgres -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep'" | grep -qx 1; do :; done; echo "a session is holding it open again"
a session is holding it open again
```

```console runnable
$ pg_ctl kill TERM $(head -1 mine/postmaster.pid); until grep -q 'smart shutdown request' mine/r4.log; do :; done; grep 'shutdown request' mine/r4.log
LOG:  received smart shutdown request
```

`SIGTERM` to the postmaster is the smart mode. Not a mode that resembles it: the same code path, the same log line, the same waiting for the sleeping session that is still sitting there.

```console runnable
$ pg_ctl -D mine status > /dev/null; echo "exit $?"
exit 0
```

Still running, for the same reason as before.

```console runnable
$ pg_ctl kill INT $(head -1 mine/postmaster.pid); until grep -q 'is shut down' mine/r4.log; do :; done; grep -E 'shutdown request|is shut down' mine/r4.log
LOG:  received smart shutdown request
LOG:  received fast shutdown request
LOG:  database system is shut down
```

```console runnable
$ head -2 hold2.log
BEGIN
FATAL:  terminating connection due to administrator command
```

```console runnable
$ pg_controldata -D mine | grep 'cluster state'
Database cluster state:               shut down
```

`SIGINT` is the fast mode, and sending it to a server already in a smart shutdown is how you change your mind, which is the useful version of this knowledge. The sleeping client got the same termination message as before, the log holds both requests in order, and the control file says `shut down`, so this was a clean exit.

```console runnable
$ pg_ctl -D mine -l mine/r5.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix=" start > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl kill QUIT $(head -1 mine/postmaster.pid); until [ ! -f mine/postmaster.pid ]; do :; done; grep -E 'shutdown request|is shut down' mine/r5.log
LOG:  received immediate shutdown request
LOG:  database system is shut down
```

```console runnable
$ pg_controldata -D mine | grep 'cluster state'
Database cluster state:               in production
```

And `SIGQUIT` is the immediate mode, with the same two log lines and the same `in production` left in the control file. The command waited for the process id file to disappear rather than for a log line, because after a `SIGQUIT` there is nothing more to be written.

So the mapping is `SIGTERM` smart, `SIGINT` fast, `SIGQUIT` immediate, and the fourth one worth knowing is the one not to use. `SIGKILL` cannot be caught, so the postmaster dies without removing `postmaster.pid` and without killing its children, leaving a data directory with a stale lock file and a handful of orphaned backends still writing to it. That is strictly worse than `SIGQUIT`, which at least takes the children with it. There is a reason the documentation says never to use it on the postmaster.

The signal names also explain a surprise people hit once each: pressing Ctrl-C in a terminal where a server is running in the foreground sends `SIGINT`, which is a fast shutdown, and closing the terminal sends `SIGHUP`, which is a reload. Neither is what the reflex expects.

## Restart keeps the options

```console runnable
$ pg_ctl -D mine -l mine/r6.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix=" start > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ fold -s -w 92 mine/postmaster.opts
/usr/lib/postgresql/18/bin/postgres "-D" "mine" "-p" "5441" "-k" 
"/home/learner/lab/ss-lab/mine" "-c" "log_line_prefix="
```

```console runnable
$ pg_ctl -D mine -l mine/r6.log restart
waiting for server to shut down.... done
server stopped
waiting for server to start.... done
server started
```

```console runnable
$ fold -s -w 92 mine/postmaster.opts
/usr/lib/postgresql/18/bin/postgres "-D" "mine" "-p" "5441" "-k" 
"/home/learner/lab/ss-lab/mine" "-c" "log_line_prefix="
```

A restart is a stop and a start, in that order, with the same waiting on both halves and one difference worth the subcommand existing: the second half re-reads `postmaster.opts` and passes the same options to the new server. We gave `restart` a log file and nothing else, and the port and the socket directory and the empty log prefix all survived. The file is unchanged afterwards because the new server wrote the same thing back into it.

The caveat is the mirror image: if you want a restarted server to be given different options, `-o` on `restart` replaces the old set rather than adding to it, and `pg_ctl` prints no warning about the ones you forgot to repeat.

## Not waiting

```console runnable
$ pg_ctl -D mine -W -m fast stop; echo "exit $?"
server shutting down
exit 0
```

```console runnable
$ until pg_ctl -D mine status > /dev/null 2>&1; [ $? = 3 ]; do :; done; echo "now it is really down"
now it is really down
```

`-W` turns the waiting off, which turns `pg_ctl` into a program that sends a signal and leaves. The message changes from `server stopped` to `server shutting down`, which is the honest present tense, and the exit code is zero whether or not the shutdown eventually works. That is the trap: a script that runs `pg_ctl -W stop` and then immediately starts the server again will race its own shutdown and get the lock file error from the end of this lesson. The loop above is what a careful script does instead, polling `status` until it reports three.

The one place `-W` is right is a shutdown you deliberately do not want to block on, and even then somebody has to check afterwards.

## Four refusals

```console runnable
$ pg_ctl -D mine status; echo "exit $?"
pg_ctl: no server running
exit 3
```

```console runnable
$ pg_ctl -D mine stop; echo "exit $?"
pg_ctl: PID file "mine/postmaster.pid" does not exist
Is server running?
exit 1
```

```console runnable
$ pg_ctl -D mine promote; echo "exit $?"
pg_ctl: PID file "mine/postmaster.pid" does not exist
Is server running?
exit 1
```

Three different questions and two different answers, all from the absence of one file. `status` has a code of its own for this case and a short sentence. `stop` and `promote` share a message that names the missing file and then asks the only question that matters. Both exit one. Neither is a failure in any interesting sense, and a deployment script that treats a `stop` on an already stopped server as an error will wake somebody up for no reason.

```console runnable
$ pg_ctl -D mine -l mine/r7.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix=" start > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D mine promote; echo "exit $?"
pg_ctl: cannot promote server; server is not in standby mode
exit 1
```

With the server up, `promote` gets to the real check and refuses for the real reason. A promotion is the operation that turns a standby into a primary, and this server was never a standby, so there is nothing to promote. The module on [[replication]] is where that command becomes the most important one in this program.

```console runnable
$ pg_ctl -D mine -l mine/r7.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix=" start; echo "exit $?"
pg_ctl: another server might be running; trying to start server anyway
waiting for server to start.... stopped waiting
pg_ctl: could not start server
Examine the log output.
exit 1
```

```console runnable
$ grep -A1 'lock file' mine/r7.log | sed 's/PID [0-9]*/PID NNN/' | fold -s -w 92
FATAL:  lock file "postmaster.pid" already exists
HINT:  Is another postmaster (PID NNN) running in data directory 
"/home/learner/lab/ss-lab/mine"?
```

And the fourth refusal, which is the one people actually meet. `pg_ctl` looked at `postmaster.pid`, decided it might be stale, said so, and tried anyway. The server it started got as far as the lock file, found a live process id in it, and refused with a `FATAL` and a hint naming the process and the directory. Then `pg_ctl` stopped waiting, reported that it could not start the server, and told you where to look. Four lines of output, exit code one, and nothing broken.

The reason `pg_ctl` tries anyway is that a stale file is common after a machine loses power, and the server can tell the difference safely: if the process id in the file is alive and is a postmaster on this data directory, it refuses, and if it is not, it takes the file over. The one case where you have to intervene is a process id that has been reused by something else entirely, and the fix is to check with `ps` and then remove the file by hand, never the other way around.

## Rotating the log

```console runnable
$ pg_ctl -D mine logrotate; echo "exit $?"
server signaled to rotate log file
exit 0
```

```console runnable
$ grep -c 'rotat' mine/r7.log
0
```

A perfectly cheerful lie. `pg_ctl` sent the signal, the exit code is zero, and the server did absolutely nothing, because rotation is the logging collector's job and the collector is not running: our server writes to the file `-l` gave it, through its inherited standard error, and nothing in that arrangement can rename anything. Not one line about rotation appears in the log.

This is the first lesson in the course where a tool reports success for an operation that did not happen, and it is worth sitting with, because it is a class. Many of these programs report that they sent a signal rather than that something was achieved.

```console runnable
$ pg_ctl -D mine -m fast stop > /dev/null; pg_ctl -D mine -l mine/r8.log -o "-p 5441 -k /home/learner/lab/ss-lab/mine -c log_line_prefix= -c logging_collector=on -c log_directory=log" start > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ ls mine/log | wc -l
1
```

```console runnable
$ sleep 1; pg_ctl -D mine logrotate; until [ "$(ls mine/log | wc -l)" = 2 ]; do :; done; ls mine/log | sed 's/-[0-9][-0-9_]*\.log/-<stamp>.log/'
server signaled to rotate log file
postgresql-<stamp>.log
postgresql-<stamp>.log
```

```console runnable
$ pg_ctl -D mine -m fast stop
waiting for server to shut down.... done
server stopped
```

With `logging_collector` on, the server starts a separate process whose only job is to read the other processes' output and write it to files it names itself, and now the subcommand has somebody to talk to. One file became two. The names come from `log_filename`, whose default pattern ends in the time to the second, which is why the command waits a second before asking: rotating twice inside the same second produces the same name and therefore no new file, and nothing anywhere reports that. The module on [[monitoring]] has the rest of the collector's settings, including the ones that make it rotate on its own.

## The same job in MySQL

```console runnable
$ mysqladmin ping; echo "exit $?"
mysqld is alive
exit 0
```

```console runnable
$ mysql -e "select @@innodb_fast_shutdown"
@@innodb_fast_shutdown
1
```

MySQL has no `pg_ctl`. Starting a server is running `mysqld`, stopping it is `mysqladmin shutdown` or a signal, and asking whether it is alive is `mysqladmin ping`, which answers in three words and an exit code and is the closest thing it has to `pg_isready`.

What it does not have is three shutdown modes. It has one shutdown and one dial, and the dial is about how much work the storage engine does on the way out rather than about who waits for whom. At the default of one, InnoDB skips the full purge and the change buffer merge and leaves them for the next startup. At zero it does all of that before exiting, which can take a long time and makes the next start fast. At two it flushes the log and stops, which is deliberately close to a crash and means the next start recovers. So two is roughly the immediate mode, one is roughly the fast mode, and there is nothing at all resembling the smart mode: a MySQL shutdown always disconnects its clients.

```console runnable
$ mkdir -p my2; mysqld --initialize-insecure --datadir=/home/learner/lab/ss-lab/my2/data --log-error=/home/learner/lab/ss-lab/my2/err.log > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --datadir=/home/learner/lab/ss-lab/my2/data --port=3308 --socket=/home/learner/lab/ss-lab/my2/s.sock --mysqlx=0 --log-error=/home/learner/lab/ss-lab/my2/err.log --pid-file=/home/learner/lab/ss-lab/my2/mysqld.pid --innodb-buffer-pool-size=48M > /dev/null 2>&1 & until mysqladmin -u root --socket=/home/learner/lab/ss-lab/my2/s.sock ping > /dev/null 2>&1; do :; done; echo "a second server of our own is up"
a second server of our own is up
```

```console runnable
$ grep -oE '\[MY-[0-9]+\] \[Server\] .*' my2/err.log | tail -1 | fold -s -w 92
[MY-010931] [Server] /usr/sbin/mysqld: ready for connections. Version: 
'8.4.11-0ubuntu0.26.04.1'  socket: '/home/learner/lab/ss-lab/my2/s.sock'  port: 3308  
(Ubuntu).
```

A second server of our own on port 3308, initialised as the last lesson did it, with its own socket and its own error log and a small buffer pool so that it fits beside everything else. The log line that means it is open names the version, the socket and the port, and is the line a start script waits for when it cannot use `ping`.

```console runnable
$ mysqladmin -u root --socket=/home/learner/lab/ss-lab/my2/s.sock shutdown; echo "exit $?"
exit 0
```

```console runnable
$ until [ ! -f my2/mysqld.pid ]; do :; done; grep -oE '\[MY-[0-9]+\] \[Server\] .*' my2/err.log | tail -3 | fold -s -w 92
[MY-013172] [Server] Received SHUTDOWN from user root. Shutting down mysqld (Version: 
8.4.11-0ubuntu0.26.04.1).
[MY-010910] [Server] /usr/sbin/mysqld: Shutdown complete (mysqld 8.4.11-0ubuntu0.26.04.1)  
(Ubuntu).
[MY-015016] [Server] MySQL Server - end.
```

Three lines for a clean shutdown, and the first is the one Postgres has no equivalent of: the server records who asked. That is more useful than it sounds during an incident, because the alternative explanation for a server that went away is that something killed it, and this line distinguishes the two. Then the engine says it finished, and the last line is the server's way of saying the process is about to exit.

```console runnable
$ mysqld --datadir=/home/learner/lab/ss-lab/my2/data --port=3308 --socket=/home/learner/lab/ss-lab/my2/s.sock --mysqlx=0 --log-error=/home/learner/lab/ss-lab/my2/err.log --pid-file=/home/learner/lab/ss-lab/my2/mysqld.pid --innodb-buffer-pool-size=48M > /dev/null 2>&1 & until mysqladmin -u root --socket=/home/learner/lab/ss-lab/my2/s.sock ping > /dev/null 2>&1; do :; done; echo "and up again"
and up again
```

```console runnable
$ kill -TERM $(cat my2/mysqld.pid); until [ ! -f my2/mysqld.pid ]; do :; done; grep -oE '\[MY-[0-9]+\] \[Server\] Received SHUTDOWN.*' my2/err.log | tail -1 | fold -s -w 92
[MY-013172] [Server] Received SHUTDOWN from user <via user signal>. Shutting down mysqld 
(Version: 8.4.11-0ubuntu0.26.04.1).
```

The same shutdown asked for with a signal instead, and the only difference in the log is the name of who asked. `SIGTERM` to `mysqld` is a normal shutdown, which is not where Postgres puts it, and MySQL offers no signal that means a crash. If you want the crash-like behaviour you set the dial to two first and then shut down normally.

## And in SQLite

```console runnable
$ sqlite3 w.db "pragma journal_mode = wal; create table t (a int); insert into t values (1)" > /dev/null; ls -l w.db* | awk '{print $5, $9}'
8192 w.db
```

A database in write ahead log mode with one row in it, and one file on disk. There is nothing running, so there is nothing to stop. Whatever `pg_ctl` is for, SQLite does not need it: the equivalent of stopping a server is closing a connection, and the equivalent of starting one is opening a file.

Which leaves exactly one question from this lesson that still means something, and it is the interesting one. What happens when a writer dies in the middle?

```console runnable
$ (printf 'begin immediate;\ninsert into t values (2);\n'; sleep 3) | timeout 1 sqlite3 w.db; echo "exit $?"
exit 124
```

```console runnable
$ ls -l w.db* | awk '{print $5, $9}'
8192 w.db
32768 w.db-shm
0 w.db-wal
```

A process that opened a transaction, inserted a row, and was killed one second later before it could commit. The exit code of 124 is the timeout reporting that it had to kill its child. Two extra files are left behind: the write ahead log, which is empty here because the transaction never committed, and the shared memory index that coordinates the readers of that log.

```console runnable
$ sqlite3 w.db "select count(*) from t; pragma integrity_check"
1
ok
```

```console runnable
$ ls -l w.db* | awk '{print $5, $9}'
8192 w.db
```

The next connection to open the file does the recovery, silently, as part of opening it. The row count is one, which is the committed state, so the uncommitted insert is gone exactly as a rolled back transaction should be. The integrity check walks every page and every index and says `ok`. And when that connection closed cleanly it tidied up after the dead one, because the last connection out of a write ahead log database checkpoints it and removes both extra files.

That is the whole of SQLite's crash recovery, and the thing to notice is who performed it: not a background process, not a daemon, but the next program to open the file, in your own process.

```console runnable
$ sqlite3 d.db "create table t (a int); insert into t values (1)" > /dev/null; (printf 'begin immediate;\ninsert into t values (2);\n'; sleep 3) | timeout 1 sqlite3 d.db > /dev/null 2>&1; ls -l d.db* | awk '{print $5, $9}'
8192 d.db
4616 d.db-journal
```

```console runnable
$ sqlite3 d.db "select count(*) from t"
1
```

```console runnable
$ ls -l d.db* | awk '{print $5, $9}'
8192 d.db
4616 d.db-journal
```

The same experiment in the default journal mode leaves a different mess. The rollback journal holds the original pages, a few kilobytes of them, and it is still there after the read. The data is right either way, and the reason the file survives is worth knowing: a journal from a transaction that never committed has no commit record in its header, so SQLite does not consider it hot, does not need to roll anything back, and leaves the file alone rather than touching a database it has no reason to write to.

```console runnable
$ sqlite3 d.db "insert into t values (3)"; ls -l d.db* | awk '{print $5, $9}'
8192 d.db
```

The next writer clears it, as part of starting its own transaction. So a stray journal file beside a database is not a sign of damage and not something to delete by hand, which is exactly the wrong reflex to have: a journal that *is* hot is the only copy of the data needed to make the file consistent, and deleting it turns a recoverable database into a corrupt one. Copy a SQLite database with its journal or its write ahead log, or do not copy it while anybody is writing.

```console runnable
$ ls mine/*.log | wc -l
8
```

Eight server logs for one lesson, which is roughly the number of times it is worth starting and stopping a server before you trust yourself to do it on something that matters.

## What to remember

`pg_ctl` answers with exit codes as well as words, and the three worth knowing are 0 for running, 3 for not running and 4 for a directory that is not a cluster.

`-l` names the file the server's own output goes to, and without it the log goes wherever `pg_ctl` was pointing and is lost when the terminal closes.

`-o` passes options to the server rather than to `pg_ctl`, which is how a cluster you own gets a port and a socket directory it can write to.

Waiting is the default for `start`, `stop` and `restart`, so `server started` means the server answered, and `-W` turns that into a signal and a hopeful message.

`postmaster.opts` holds the exact argument vector the server was started with, and `restart` re-runs it, which is why a restarted server keeps options nobody typed again.

Line eight of `postmaster.pid` is the server's own state, rewritten as it changes, so `ready` there is the cheapest proof of a working server short of connecting.

Smart waits for every client to disconnect on its own, and in the meantime refuses new connections with a `FATAL`, which is how a quiet maintenance window becomes an outage.

`-t` only limits how long `pg_ctl` waits, never what the server does, so a smart shutdown that timed out is still a smart shutdown in progress.

Fast is the default and is a clean shutdown: it terminates sessions, rolls back their open transactions, checkpoints, and leaves the control file saying `shut down`.

Immediate skips the checkpoint and leaves the control file saying `in production`, which is exactly what a power cut leaves, and is the signal the next start uses to run recovery.

A commit survives an immediate shutdown because the write ahead log record reached the disk, so what an immediate shutdown costs is recovery time rather than data.

`reload` is one `SIGHUP` and nothing more, identical to `kill -HUP` and to `pg_reload_conf()`, and it returns before the server has acted on it.

A reload applies what it can and logs what it cannot at the same severity, so read the log or read `pending_restart`, because neither failure is loud.

`SIGTERM` is smart, `SIGINT` is fast, `SIGQUIT` is immediate, and `SIGKILL` on the postmaster leaves a stale lock file and orphaned backends, so it is never the right answer.

A start against a live cluster fails at the lock file with a hint naming the live process, and `pg_ctl` tries anyway only because a stale file after a power cut is common and safe to take over.

`logrotate` reports that it signalled the server whether or not anything can act on it, and nothing rotates unless `logging_collector` is on.

MySQL has one shutdown rather than three, with `innodb_fast_shutdown` deciding how much the engine does on the way out, and its log records who asked for the shutdown.

SQLite has nothing to start or stop, its recovery is done by the next process to open the file, and a leftover journal or write ahead log is part of the database rather than litter.

```quiz
id: ss-q1
question: What does the -o option do on pg_ctl start?
options:
  - text: It passes its argument through to the server process as command line options, which is how the port and the socket directory are set for this cluster.
    correct: true
  - text: It names the output file for the server's log, which is otherwise inherited from the shell.
    why: That is -l. The two are often used together, which is how they get confused.
  - text: It overrides the options recorded in postmaster.opts for every future start of this cluster.
    why: It sets the options for this start, and the server then records them in postmaster.opts. A later start with no -o gets nothing from that file; only restart re-reads it.
  - text: It tells pg_ctl not to wait for the server to become ready.
    why: That is -W. Waiting has been the default since version ten.
explain: Every option that belongs to the server rather than to the control program has to travel through -o, and forgetting it is how a learner-owned cluster ends up trying to write its socket into a directory owned by postgres.
```

```quiz
id: ss-q2
question: A smart shutdown with -t 5 printed failed and exited with 1. What is the state of the server?
options:
  - text: Still running, with the shutdown request accepted, so it refuses new connections and will exit when the last session disconnects.
    correct: true
  - text: Still running normally, because the failed timeout cancelled the shutdown request.
    why: Nothing cancels it. The timeout governs pg_ctl, not the server, and the server has already logged that it received the request.
  - text: Stopped, since the exit code of one refers to the timeout rather than to the shutdown.
    why: A status check right afterwards reports it running, and a new client gets a FATAL rather than a connection.
  - text: In recovery, because an interrupted shutdown leaves the cluster inconsistent.
    why: Nothing was interrupted and no files were touched. The server is simply waiting for its last client.
explain: This is the state that turns a maintenance window into an outage, because the server is neither up for new work nor down, and the only thing that moves it is the session nobody is watching.
```

```quiz
id: ss-q3
question: Why does the control file say in production after an immediate shutdown?
options:
  - text: The field is set to in production when the server starts and to shut down only by a clean exit, and an immediate shutdown never reaches the second part.
    correct: true
  - text: The immediate shutdown deliberately writes in production so that the next start knows to recover.
    why: It writes nothing at all. The value is left over from the start, which is what makes it a reliable signal.
  - text: The field describes whether the cluster has ever been used in production rather than how it stopped.
    why: There is no such flag. The field is the current state of this cluster as the last writer of the file left it.
  - text: pg_controldata was reading a stale copy, since the real state is in postmaster.pid.
    why: The control file is the authority and pg_controldata reads it directly. postmaster.pid is gone once the server exits.
explain: A crash, a power cut and an immediate shutdown are indistinguishable to the next start precisely because none of them gets to update this field, which is cheaper and more reliable than trying to write something while dying.
```

```quiz
id: ss-q4
question: A row was committed, then the server was stopped with -m immediate. What happens to the row?
options:
  - text: It is there after the next start, because the commit put a write ahead log record on disk and recovery replays it.
    correct: true
  - text: It is lost, because the immediate mode skips the checkpoint that would have written it to the table files.
    why: The checkpoint is skipped, which is why recovery is needed, but the WAL record is what makes the row durable and it was written at commit time.
  - text: It is there only if the table had been checkpointed since the insert.
    why: That decides how much replay is needed, not whether the row survives. A commit is durable with or without a later checkpoint.
  - text: It depends on synchronous_commit having been on for that session.
    why: With the default setting the commit does not return until its record is flushed. That setting is a real way to trade durability for speed, but it is not the default and not what this mode changes.
explain: The whole point of the write ahead log is that the cheap sequential write at commit time is what makes the row durable, and the expensive scattered writes can happen whenever the server gets round to them.
```

```quiz
id: ss-q5
question: After an alter system and a reload, pg_settings shows max_connections still at 100 with pending_restart true. What does that mean?
options:
  - text: The value in the configuration files differs from the value this server is running with, and only a restart will close the gap.
    correct: true
  - text: The reload has not finished yet and the column will clear itself in a moment.
    why: A reload is asynchronous but fast, and this column is not about timing. The setting has the postmaster context and cannot change while the postmaster lives.
  - text: The alter system was rejected and nothing was written to the file.
    why: The generated file holds the new value. The server read it, decided it could not apply it, and said so in the log.
  - text: The setting will apply to connections made from now on but not to existing ones.
    why: Some settings work that way, but not this one. It sizes shared memory the postmaster allocated at startup.
explain: Two places tell you this, the log line at reload time and this column afterwards, and both are easy to miss, which is why a configuration change nobody verified is a configuration change that may not have happened.
```

```quiz
id: ss-q6
question: Which signal to the postmaster is a fast shutdown?
options:
  - text: SIGINT, with SIGTERM being the smart mode and SIGQUIT the immediate one.
    correct: true
  - text: SIGTERM, since that is the signal most daemons treat as a polite stop.
    why: Most daemons do, which is exactly the trap. For the Postgres postmaster SIGTERM is the smart mode, and it may wait forever.
  - text: SIGQUIT, with SIGINT being the immediate one.
    why: The two are the other way round. SIGQUIT skips the checkpoint and leads to recovery.
  - text: SIGKILL, since fast means the server should not be given the chance to wait.
    why: SIGKILL cannot be caught, so the postmaster dies leaving a stale lock file and its backends still running, which is worse than any of the three modes.
explain: This matters because service managers and container runtimes send SIGTERM by default, so a Postgres server stopped that way will sit in a smart shutdown until something times out and sends something harsher.
```

```quiz
id: ss-q7
question: pg_ctl start against a cluster that is already running prints that another server might be running and then tries anyway. Why?
options:
  - text: A lock file left behind by a machine that lost power is common, and the server can tell a live postmaster from a stale file safely, so pg_ctl lets it decide.
    correct: true
  - text: pg_ctl cannot read postmaster.pid, so it has no way to know whether the process id in it is alive.
    why: It reads the file, which is how it produced the warning. The check it cannot do safely is deciding whether the process is this cluster's postmaster, which the server does.
  - text: It is a bug that survives for compatibility with scripts that expect a zero exit code.
    why: The exit code is one when the start fails, and the behaviour is documented and deliberate.
  - text: The second server will share the first one's shared memory and run as a second postmaster on another port.
    why: Two postmasters on one data directory is exactly what the lock file exists to prevent, and the attempt fails with a FATAL.
explain: The division of labour is the lesson, since pg_ctl warns and defers, the server refuses with a hint naming the live process, and the only case needing a human is a process id that has been reused by something unrelated.
```

```quiz
id: ss-q8
question: pg_ctl logrotate printed that the server was signalled to rotate the log file and exited zero, but no new file appeared. Why?
options:
  - text: Rotation is the logging collector's job, and with logging_collector off the server writes to an inherited file descriptor that nothing can rename.
    correct: true
  - text: The rotation happened but the new file has the same name, because log_filename has no timestamp in it.
    why: That failure exists and is why the lesson waits a second before rotating with the collector on, but here there is no collector at all and no file was written.
  - text: The signal was sent to pg_ctl rather than to the server, so the server never saw it.
    why: The signal reached the postmaster. There was simply nothing in the configuration that could act on it.
  - text: Rotation needs log_directory to be set, and the default is empty.
    why: The default is a directory under the data directory. The missing piece is the collector process itself.
explain: The exit code reports that a signal was sent, not that anything was achieved, and several of these programs work that way, which is why the measurement after the command is the part that matters.
```

```quiz
id: ss-q9
question: A SQLite writer was killed mid transaction and left a -journal file beside the database. What should you do with it?
options:
  - text: Leave it alone, because the next connection either rolls it back or ignores it and the next writer clears it, while deleting a hot journal by hand can corrupt the database.
    correct: true
  - text: Delete it, since a journal from an uncommitted transaction holds nothing useful.
    why: You cannot tell from the outside whether it is hot. A journal from a transaction that did commit is the only copy of the pages needed to make the file consistent.
  - text: Run a checkpoint to fold it into the main file.
    why: Checkpointing applies to a write ahead log, not to a rollback journal, whose job is the opposite, since it holds the original pages so a transaction can be undone.
  - text: Open the database and run vacuum, which is the only way to clear it.
    why: Any writer clears it as part of starting its own transaction. A vacuum would work because it writes, not because it is a vacuum.
explain: SQLite has no process to do this for you, so recovery is whatever the next program to open the file does, and the one way to turn a recoverable database into a broken one is to tidy up its journal yourself.
```

```task
id: ss-start
title: "Start one and read it back"
goal: |
  Create a cluster in a directory you own, start it on port 5451 with its socket inside the data directory and its output in `mine/server.log`, and then read back four things about the running server. Write four files.

  1. `up.txt` -- one line with two fields, the database cluster state from the control file while the server is running, and the exit code of `pg_ctl status`.
  2. `pid.txt` -- one line with three fields from `postmaster.pid`, how many lines it has, its fourth line, and the first word of its eighth line.
  3. `log.txt` -- one line with two fields, how many lines the server wrote to its log file, and `yes` or `no` for whether that log says the system is ready to accept connections.
  4. `opts.txt` -- one line with two fields, the basename of the first field of `postmaster.opts`, and how many fields in that file are quoted.

  Create the cluster with the `C.UTF-8` locale and the `UTF8` encoding, and stop the server with the default mode when you are done.
folder: /home/learner/lab/ss-lab/start
setup: |
  mkdir -p /home/learner/lab/ss-lab/start
  pg_ctl -D /home/learner/lab/ss-lab/start/mine -m immediate stop > /dev/null 2>&1 || true
  rm -rf /home/learner/lab/ss-lab/start/mine
  rm -f /home/learner/lab/ss-lab/start/up.txt /home/learner/lab/ss-lab/start/pid.txt /home/learner/lab/ss-lab/start/log.txt /home/learner/lab/ss-lab/start/opts.txt
hints:
  - 'pg_ctl start takes the log file with -l, and everything the server itself needs goes through -o as one quoted string.'
  - 'The socket directory has to be one you own, and the data directory itself will do.'
  - 'The exit code of the command you just ran is in the question mark variable, and it has to be captured before you run anything else.'
  - 'sed -n with a line number and p prints one line, and awk with NR equal to a number and a field prints one field of one line.'
checks:
  - name: running, and the control file says so
    run: cd /home/learner/lab/ss-lab/start && test -s up.txt && cat up.txt
    expect: |
      in production 0
  - name: eight lines, the port and the state word
    run: cd /home/learner/lab/ss-lab/start && test -s pid.txt && cat pid.txt
    expect: |
      8 5451 ready
  - name: six lines ending in ready to accept
    run: cd /home/learner/lab/ss-lab/start && test -s log.txt && cat log.txt
    expect: |
      6 yes
  - name: the argument vector the server was given
    run: cd /home/learner/lab/ss-lab/start && test -s opts.txt && cat opts.txt
    expect: |
      postgres 6
solution: |
  cd /home/learner/lab/ss-lab/start
  rm -f up.txt pid.txt log.txt opts.txt
  rm -rf mine
  initdb -D mine --locale=C.UTF-8 --encoding=UTF8 > initdb.log 2>&1
  pg_ctl -D mine -l mine/server.log -o "-p 5451 -k /home/learner/lab/ss-lab/start/mine" start > start.log 2>&1
  pg_ctl -D mine status > /dev/null 2>&1; RC=$?
  echo "$(pg_controldata -D mine | sed -n 's/^Database cluster state: *//p') $RC" > up.txt
  echo "$(wc -l < mine/postmaster.pid) $(sed -n '4p' mine/postmaster.pid) $(awk 'NR == 8 {print $1}' mine/postmaster.pid)" > pid.txt
  echo "$(wc -l < mine/server.log) $(grep -q 'ready to accept' mine/server.log && echo yes || echo no)" > log.txt
  echo "$(basename $(awk '{print $1}' mine/postmaster.opts)) $(tr ' ' '\n' < mine/postmaster.opts | grep -c '^\"')" > opts.txt
  pg_ctl -D mine -m fast stop > /dev/null 2>&1
```

```task
id: ss-modes
title: "The three modes, and what each one leaves behind"
goal: |
  Make a cluster on port 5452 with a table holding one row, then stop it three ways and record what each one did. Write four files.

  1. `smart.txt` -- one line with two fields, the exit code of a smart shutdown given five seconds to finish while a session sits inside an open transaction, and the exit code of `pg_ctl status` straight afterwards.
  2. `fast.txt` -- one line with two fields, the exit code of a fast shutdown of that same server, and the database cluster state from the control file once it is down.
  3. `imm.txt` -- one line with two fields, the database cluster state after an immediate shutdown, and how many lines of the next start's log say the system was not properly shut down.
  4. `row.txt` -- one line with two fields, the count of rows in the table and the one value in it, read from the server that came back after the immediate shutdown.

  Start the server with `-c log_line_prefix=` so the log lines carry no timestamp, and give each start its own log file.
folder: /home/learner/lab/ss-lab/modes
setup: |
  mkdir -p /home/learner/lab/ss-lab/modes
  pg_ctl -D /home/learner/lab/ss-lab/modes/mine -m immediate stop > /dev/null 2>&1 || true
  rm -rf /home/learner/lab/ss-lab/modes/mine
  rm -f /home/learner/lab/ss-lab/modes/smart.txt /home/learner/lab/ss-lab/modes/fast.txt /home/learner/lab/ss-lab/modes/imm.txt /home/learner/lab/ss-lab/modes/row.txt
hints:
  - 'A session that holds a transaction open can be a psql in the background running begin and then a long pg_sleep.'
  - 'Wait for that session to arrive rather than sleeping, by counting the rows in pg_stat_activity whose wait event is PgSleep.'
  - 'The smart shutdown needs -t to put a limit on how long pg_ctl waits, and the limit changes nothing about what the server does.'
  - 'The state has to be read out of the control file after the immediate stop and before the next start, because the start overwrites it.'
checks:
  - name: smart gives up and the server is still there
    run: cd /home/learner/lab/ss-lab/modes && test -s smart.txt && cat smart.txt
    expect: |
      1 0
  - name: fast succeeds and leaves a clean control file
    run: cd /home/learner/lab/ss-lab/modes && test -s fast.txt && cat fast.txt
    expect: |
      0 shut down
  - name: immediate leaves the state that triggers recovery
    run: cd /home/learner/lab/ss-lab/modes && test -s imm.txt && cat imm.txt
    expect: |
      in production 1
  - name: the committed row is still there
    run: cd /home/learner/lab/ss-lab/modes && test -s row.txt && cat row.txt
    expect: |
      1 survived
solution: |
  cd /home/learner/lab/ss-lab/modes
  rm -f smart.txt fast.txt imm.txt row.txt
  rm -rf mine
  initdb -D mine --locale=C.UTF-8 --encoding=UTF8 > initdb.log 2>&1
  H=/home/learner/lab/ss-lab/modes/mine
  pg_ctl -D mine -l mine/r1.log -o "-p 5452 -k $H -c log_line_prefix=" start > /dev/null 2>&1
  psql -h $H -p 5452 -d postgres -c "create table survivor (note text)" -c "insert into survivor values ('survived')" > /dev/null
  psql -h $H -p 5452 -d postgres -c "begin" -c "select pg_sleep(60)" > /dev/null 2>&1 &
  until psql -h $H -p 5452 -tAq -d postgres -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep'" | grep -qx 1; do :; done
  pg_ctl -D mine -m smart -t 5 stop > /dev/null 2>&1; RC=$?
  pg_ctl -D mine status > /dev/null 2>&1; RC2=$?
  echo "$RC $RC2" > smart.txt
  pg_ctl -D mine -m fast stop > /dev/null 2>&1; RC=$?
  echo "$RC $(pg_controldata -D mine | sed -n 's/^Database cluster state: *//p')" > fast.txt
  pg_ctl -D mine -l mine/r2.log -o "-p 5452 -k $H -c log_line_prefix=" start > /dev/null 2>&1
  pg_ctl -D mine -m immediate stop > /dev/null 2>&1
  STATE=$(pg_controldata -D mine | sed -n 's/^Database cluster state: *//p')
  pg_ctl -D mine -l mine/r3.log -o "-p 5452 -k $H -c log_line_prefix=" start > /dev/null 2>&1
  echo "$STATE $(grep -c 'not properly shut down' mine/r3.log)" > imm.txt
  psql -h $H -p 5452 -tAq -d postgres -c "select count(*), max(note) from survivor" | tr '|' ' ' > row.txt
  pg_ctl -D mine -m fast stop > /dev/null 2>&1
```

```task
id: ss-others
title: "Signals, refusals and the other two"
goal: |
  Prove which shutdown mode each signal asks for, collect the exit codes a stopped cluster gives, and then do the same job in the other two engines. Write four files.

  1. `sig.txt` -- one line with three words, the mode the server names in its log when it is sent `TERM`, then `INT`, then `QUIT`, in that order. Use a cluster on port 5453 started with `-c log_line_prefix=`, and start it again between signals.
  2. `err.txt` -- one line with three fields, the exit codes of `status`, then `stop`, then `promote`, all run against that cluster once it is down.
  3. `my.txt` -- one line with two fields, how many lines of a second MySQL server's error log say the shutdown is complete, and the word `there` or `gone` for whether its pid file still exists. Initialise it without a password into `my2/data`, run it on port 3309 with its own socket, and shut it down through `mysqladmin`.
  4. `sq.txt` -- one line with two numbers, how many files match `w.db*` after a writer is killed inside a transaction in a database that is in write ahead log mode, and how many match after the next reader has opened the database and closed again.
folder: /home/learner/lab/ss-lab/others
setup: |
  mkdir -p /home/learner/lab/ss-lab/others
  pg_ctl -D /home/learner/lab/ss-lab/others/mine -m immediate stop > /dev/null 2>&1 || true
  mysqladmin -u root --socket=/home/learner/lab/ss-lab/others/my2/s.sock shutdown > /dev/null 2>&1 || true
  rm -rf /home/learner/lab/ss-lab/others/mine /home/learner/lab/ss-lab/others/my2
  rm -f /home/learner/lab/ss-lab/others/sig.txt /home/learner/lab/ss-lab/others/err.txt /home/learner/lab/ss-lab/others/my.txt /home/learner/lab/ss-lab/others/sq.txt
  rm -f /home/learner/lab/ss-lab/others/w.db /home/learner/lab/ss-lab/others/w.db-wal /home/learner/lab/ss-lab/others/w.db-shm
hints:
  - 'pg_ctl kill takes a signal name without the SIG and a process id, and the process id is the first line of postmaster.pid.'
  - 'Wait for the log to carry the words shutdown request before reading it, and wait for postmaster.pid to go before starting again.'
  - 'A second MySQL server needs its data directory initialised first, and its own socket, pid file and error log afterwards, and mysqladmin needs -u root on a server that has just been made.'
  - 'A writer can be killed by feeding it a transaction it never gets to finish and giving the whole thing a one second limit.'
checks:
  - name: the three signals name the three modes
    run: cd /home/learner/lab/ss-lab/others && test -s sig.txt && cat sig.txt
    expect: |
      smart fast immediate
  - name: three different refusals from a cluster that is down
    run: cd /home/learner/lab/ss-lab/others && test -s err.txt && cat err.txt
    expect: |
      3 1 1
  - name: MySQL says the shutdown is complete and clears its pid file
    run: cd /home/learner/lab/ss-lab/others && test -s my.txt && cat my.txt
    expect: |
      1 gone
  - name: the next reader tidies up after the killed writer
    run: cd /home/learner/lab/ss-lab/others && test -s sq.txt && cat sq.txt
    expect: |
      3 1
solution: |
  cd /home/learner/lab/ss-lab/others
  rm -f sig.txt err.txt my.txt sq.txt w.db w.db-wal w.db-shm
  rm -rf mine my2
  initdb -D mine --locale=C.UTF-8 --encoding=UTF8 > initdb.log 2>&1
  H=/home/learner/lab/ss-lab/others/mine
  pg_ctl -D mine -l mine/s1.log -o "-p 5453 -k $H -c log_line_prefix=" start > /dev/null 2>&1
  pg_ctl kill TERM $(head -1 mine/postmaster.pid)
  until grep -q 'shutdown request' mine/s1.log; do :; done
  A=$(sed -n 's/^LOG: *received \([a-z]*\) shutdown request/\1/p' mine/s1.log | head -1)
  until [ ! -f mine/postmaster.pid ]; do :; done
  pg_ctl -D mine -l mine/s2.log -o "-p 5453 -k $H -c log_line_prefix=" start > /dev/null 2>&1
  pg_ctl kill INT $(head -1 mine/postmaster.pid)
  until grep -q 'shutdown request' mine/s2.log; do :; done
  B=$(sed -n 's/^LOG: *received \([a-z]*\) shutdown request/\1/p' mine/s2.log | head -1)
  until [ ! -f mine/postmaster.pid ]; do :; done
  pg_ctl -D mine -l mine/s3.log -o "-p 5453 -k $H -c log_line_prefix=" start > /dev/null 2>&1
  pg_ctl kill QUIT $(head -1 mine/postmaster.pid)
  until grep -q 'shutdown request' mine/s3.log; do :; done
  C=$(sed -n 's/^LOG: *received \([a-z]*\) shutdown request/\1/p' mine/s3.log | head -1)
  until [ ! -f mine/postmaster.pid ]; do :; done
  echo "$A $B $C" > sig.txt
  pg_ctl -D mine status > /dev/null 2>&1; R1=$?
  pg_ctl -D mine stop > /dev/null 2>&1; R2=$?
  pg_ctl -D mine promote > /dev/null 2>&1; R3=$?
  echo "$R1 $R2 $R3" > err.txt
  mkdir -p my2
  mysqld --initialize-insecure --datadir=/home/learner/lab/ss-lab/others/my2/data --log-error=/home/learner/lab/ss-lab/others/my2/err.log > /dev/null 2>&1
  mysqld --datadir=/home/learner/lab/ss-lab/others/my2/data --port=3309 --socket=/home/learner/lab/ss-lab/others/my2/s.sock --mysqlx=0 --log-error=/home/learner/lab/ss-lab/others/my2/err.log --pid-file=/home/learner/lab/ss-lab/others/my2/mysqld.pid --innodb-buffer-pool-size=48M > /dev/null 2>&1 &
  until mysqladmin -u root --socket=/home/learner/lab/ss-lab/others/my2/s.sock ping > /dev/null 2>&1; do :; done
  mysqladmin -u root --socket=/home/learner/lab/ss-lab/others/my2/s.sock shutdown
  until [ ! -f my2/mysqld.pid ]; do :; done
  echo "$(grep -c 'Shutdown complete' my2/err.log) $(test -f my2/mysqld.pid && echo there || echo gone)" > my.txt
  sqlite3 w.db "pragma journal_mode = wal; create table t (a int); insert into t values (1)" > /dev/null
  (printf 'begin immediate;\ninsert into t values (2);\n'; sleep 3) | timeout 1 sqlite3 w.db > /dev/null 2>&1
  BEFORE=$(ls w.db* | wc -l)
  sqlite3 w.db "select count(*) from t" > /dev/null
  echo "$BEFORE $(ls w.db* | wc -l)" > sq.txt
```
