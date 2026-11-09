---
id: the-postgres-executable
title: "The postgres executable"
summary: "The server program itself, run in the foreground with its own options, asked for one setting without starting, put into single user mode, and the one program that throws the log away."
minutes: 55
objectives:
  - "Find the server executable, and say why there is no longer a program called postmaster."
  - "Run the server in the foreground with options on the line, and prove which settings the line won."
  - "Read one setting out of a stopped cluster without starting it, and say which settings refuse while it runs."
  - "Drive a cluster through single user mode, and say how its input differs from psql."
  - "Reset the write-ahead log with pg_resetwal, and measure what the reset cost."
  - "Compare with mysqld, whose recovery modes are invisible except in what they refuse, and with SQLite, which has no server at all."
---

Every lesson so far has started the server with a wrapper. The module on
[[installing-and-starting]] used `pg_ctlcluster`, which is Debian's own
script, and almost every other lesson has used `pg_ctl`, which is the
upstream one. Both of them end up running the same program, and this
lesson is about that program.

It is worth knowing for three reasons. The first is that options on its
command line beat the configuration file, which is how you start a
cluster whose configuration file is wrong. The second is that it has a
mode with no network, no background workers and one client, which is the
only way into a cluster that will not accept connections. The third is
that reading its help text is the fastest way to find out what the
server can be told to do, because the help text is generated from the
same table the documentation is.

The lab is two clusters of our own under the home directory, a working
one named `p` on port 6112 and a throwaway named `q` on port 6113, each
holding a table `t1` of a thousand rows. Both have autovacuum off, an
empty log line prefix so every log line is exactly what the server
wrote, a checkpoint timer of an hour and a raised size limit, so nothing
checkpoints unless we ask. Beside them is a mysqld of our own on port
3310 and a SQLite file for the last two comparisons.

## Where the program is

The first surprise is that the server is not in the ordinary binary
directory at all.

```console runnable
$ ls /usr/bin/postgres /usr/bin/postmaster 2>&1
ls: cannot access '/usr/bin/postgres': No such file or directory
ls: cannot access '/usr/bin/postmaster': No such file or directory
```

Neither name is there. The error names the file twice because `ls` was
given two arguments and could not find either.

```console runnable
$ command -v postgres
/usr/local/bin/postgres
```

It is reached through a symbolic link in the local binary directory,
which is the same arrangement the last four lessons found for
`pg_waldump`, `pg_verifybackup`, `pg_combinebackup` and `pg_rewind`:
programs that belong to one major version are kept in that version's own
directory, and only one of them at a time is linked onto the path.

```console runnable
$ command -v postmaster || echo "not on the path"
not on the path
```

That is the second surprise and it is worth a sentence of its own. For
twenty years the program that listened for connections was called
`postmaster`, and the name survives in the lock file, in the options
file, in half the error messages and in every piece of folklore about
Postgres. The program is gone. It was a second name for the same
executable, it was removed in version 16, and a script that still calls
it gets nothing at all back: the shell cannot find the file, so there is
nothing to print and the failure status is whichever one the shell uses
for a command it could not find.

```console runnable
$ ls -l /usr/local/bin/postgres | awk '{print $9, $10, $11}'
/usr/local/bin/postgres -> /usr/lib/postgresql/18/bin/postgres
```

The link points into the version's own directory, so the one name on the
path follows whichever version the package manager last linked.

```console runnable
$ ls /usr/lib/postgresql/18/bin | grep -E "^postgres|^postmaster|resetwal"
pg_resetwal
postgres
```

The version directory holds the server and `pg_resetwal`, which is the
other program this lesson is about, and no `postmaster`.

```console runnable
$ postgres --version
postgres (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The version string is the one the server reports in its first log line
and in `select version()`, and it is the number that has to match the
data directory before the server will touch it.

## The help text

```console runnable
$ postgres --help | wc -l
54
```

Fifty four lines, which is short for a program with several hundred
settings, because almost every setting is reached through one option
rather than having an option of its own.

```console runnable
$ postgres --help
postgres is the PostgreSQL server.

Usage:
  postgres [OPTION]...

Options:
  -B NBUFFERS        number of shared buffers
  -c NAME=VALUE      set run-time parameter
  -C NAME            print value of run-time parameter, then exit
  -d 1-5             debugging level
  -D DATADIR         database directory
  -e                 use European date input format (DMY)
  -F                 turn fsync off
  -h HOSTNAME        host name or IP address to listen on
  -i                 enable TCP/IP connections (deprecated)
  -k DIRECTORY       Unix-domain socket location
  -l                 enable SSL connections
  -N MAX-CONNECT     maximum number of allowed connections
  -p PORT            port number to listen on
  -s                 show statistics after each query
  -S WORK-MEM        set amount of memory for sorts (in kB)
  -V, --version      output version information, then exit
  --NAME=VALUE       set run-time parameter
  --describe-config  describe configuration parameters, then exit
  -?, --help         show this help, then exit

Developer options:
  -f s|i|o|b|t|n|m|h forbid use of some plan types
  -O                 allow system table structure changes
  -P                 disable system indexes
  -t pa|pl|ex        show timings after each query
  -T                 send SIGABRT to all backend processes if one dies
  -W NUM             wait NUM seconds to allow attach from a debugger

Options for single-user mode:
  --single           selects single-user mode (must be first argument)
  DBNAME             database name (defaults to user name)
  -d 0-5             override debugging level
  -E                 echo statement before execution
  -j                 do not use newline as interactive query delimiter
  -r FILENAME        send stdout and stderr to given file

Options for bootstrapping mode:
  --boot             selects bootstrapping mode (must be first argument)
  --check            selects check mode (must be first argument)
  DBNAME             database name (mandatory argument in bootstrapping mode)
  -r FILENAME        send stdout and stderr to given file

Please read the documentation for the complete list of run-time
configuration settings and how to set them on the command line or in
the configuration file.

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Read it in four groups. The first group is the one that matters: `-D`
names the data directory, `-p` the port, `-k` the socket directory, `-h`
the addresses to listen on, `-c` sets any run-time parameter by name and
`-C` prints one and exits. The spelling `--NAME=VALUE` does the same job
as `-c NAME=VALUE`, so `-c port=6114` and `--port=6114` are the same
instruction. The handful of single letter options for particular
settings are older shorthand: `-B` is shared buffers in blocks, `-N` is
the maximum connections, `-S` is the sort memory in kilobytes, `-F` turns
fsync off and `-l` enables SSL.

The second group is marked for developers and should be read as a
warning rather than a menu. `-f` forbids a plan type, `-O` allows the
system tables to be changed, `-P` disables the system indexes and `-T`
sends an abort signal to every backend if one of them dies. They exist
for people debugging the server itself.

The third group is single user mode, which is the second half of this
lesson. The fourth is bootstrapping mode, which is what `initdb` uses to
build a cluster in the first place: `--boot` runs the bootstrap backend
and `--check` runs it in check mode. No ordinary operator ever types
either, but it is useful to know that `initdb` is a thin program that
runs this one twice.

## Asking for one setting without starting

The option `-C` prints one setting and exits. It is the only way to read
a cluster's configuration when the cluster is not running, and it is the
right tool inside a startup script that has to know a value before it
decides what to do.

```console runnable
$ postgres -C shared_buffers -D p
16384
```

The value is in blocks of eight kilobytes, which is 128 MB, and it comes
out as the plain number with no unit because this is a program printing a
value rather than a session formatting one.

```console runnable
$ postgres -C data_directory -D p
/home/learner/lab/pe/p
```

A path comes out as a path.

```console runnable
$ postgres -C data_checksums -D p > c1.txt 2>&1; echo "exit $?"
exit 1
```

And here is the trap. Two settings that look no different from the first
two are refused while the server is running.

```console runnable
$ sed -E 's|\(PID [0-9]+\)|(PID <a pid>)|' c1.txt
FATAL:  lock file "postmaster.pid" already exists
HINT:  Is another postmaster (PID <a pid>) running in data directory "/home/learner/lab/pe/p"?
```

The reason is in the message. Some settings are not in the configuration
file at all: they are computed from the data directory, and
`data_checksums` and `wal_segment_size` are both read out of the control
file. To read them the program has to go far enough into startup to open
that file, which means taking the lock, and the lock is held. The
refusal is the ordinary one a second postmaster would get, with the
running server's process identifier in the hint.

Stop the server and the same two commands work.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

```console runnable
$ postgres -C data_checksums -D p
on
```

```console runnable
$ postgres -C wal_segment_size -D p
16777216
```

So `-C` has two behaviours rather than one: anything that comes from the
configuration file can be read at any time, and anything that comes from
the data directory can be read only while the cluster is stopped. A
monitoring script that reads `shared_buffers` this way will work; one
that reads `data_checksums` this way will work in testing and fail the
first time it runs against a live cluster.

## The whole settings table

```console runnable
$ postgres --describe-config | wc -l
348
```

The option `--describe-config` prints every setting the server knows,
one per line, tab separated, and exits. Three hundred and forty eight
lines on this build.

```console runnable
$ postgres --describe-config | awk -F'\t' '{print $1, $2, $3, $4}' | head -3
allow_alter_system sighup Version and Platform Compatibility / Other Platforms and Clients BOOLEAN
archive_cleanup_command sighup Write-Ahead Log / Archive Recovery STRING
archive_command sighup Write-Ahead Log / Archiving STRING
```

The columns are the name, the context, the group and the type, followed
by the short description and, where there is one, a longer one. The
context is the one to read first, because it says when the setting can be
changed.

```console runnable
$ postgres --describe-config | awk -F'\t' '{print $2}' | sort | uniq -c | sed -E 's|^ +||'
65 postmaster
100 sighup
41 superuser
2 superuser-backend
140 user
```

Sixty five of them are postmaster settings, which can only be changed by
restarting; a hundred are reload settings; forty one need a superuser and
two need a superuser at connection time; and a hundred and forty can be
set by anybody in their own session. That tally is the shape of the whole
configuration system in five numbers, and it is the reason the module on
[[configuration]] spent a lesson on contexts.

```console runnable
$ postgres --describe-config | awk -F'\t' '{print $3}' | sort | uniq -c | sort -rn | head -6 | sed -E 's|^ +||'
24 Query Tuning / Planner Method Configuration
23 Client Connection Defaults / Statement Behavior
22 Resource Usage / Memory
21 Reporting and Logging / What to Log
15 Write-Ahead Log / Settings
15 Vacuuming / Automatic Vacuuming
```

The group column is the heading the documentation uses, and the tally
says where the settings are concentrated: the planner's method switches,
statement behaviour, memory, what to log, the write-ahead log and
automatic vacuuming. Forty four groups in all.

## Running the server in the foreground

Now run it. The cluster is stopped from the previous block, so the
program is free to take the lock. Giving it a port and a socket
directory on the line is enough to start a cluster whose configuration
file says something else.

```console runnable
$ postgres -D p -p 6114 -k /home/learner/lab/pe > fg.log 2>&1 < /dev/null &
```

The command is backgrounded here only because this page is a transcript.
In a terminal you would simply type it and watch, which is the whole
point of the foreground: the log goes to the terminal, there is no log
file to find, and stopping the server is a matter of pressing the
interrupt key. That is how the server was meant to be run for the first
ten minutes of its life on a new machine, and it is how it is still run
inside a container, where the process has to stay in the foreground for
the supervisor to see it.

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6114; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep "^LOG:" fg.log | sed -E 's|shut down at .*|shut down at <a time>|'
LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
LOG:  listening on Unix socket "/home/learner/lab/pe/.s.PGSQL.6114"
LOG:  database system was shut down at <a time>
LOG:  database system is ready to accept connections
```

Four lines, which is the shortest healthy start a Postgres server
produces. The first names the version and the compiler. The second names
the socket it is listening on, and the number in the socket name is the
port, because the Unix socket file is named after the port rather than
after the cluster. The third is the state the control file was in, which
is the clean case: the server was shut down properly, so there is nothing
to replay. The fourth is the line every health check waits for.

Notice what is not there. There is no `listening on IPv4 address` line,
because the configuration file says to listen on no addresses at all, and
the port we gave on the line did not change that. A port is not an
address.

```console runnable
$ psql -w -X -p 6114 -tAc "select current_setting('port'), count(*) from t1"
6114|1000
```

The port we asked for is the port the session reports, and the thousand
rows are the ones the lab put there.

```console runnable
$ cat p/postmaster.opts
/usr/lib/postgresql/18/bin/postgres "-D" "p" "-p" "6114" "-k" "/home/learner/lab/pe"
```

The server writes its own command line into `postmaster.opts` in the data
directory. The quoting is the server's, one quoted word per argument, and
the file is written on every start. It is a record rather than a
replayable command: `pg_ctl start` does not read it, and nothing else
does either, so a cluster that was started with options on the line will
come back without them unless whoever restarts it knows.

```console runnable
$ psql -w -X -p 6114 -tAc "select backend_type from pg_stat_activity where backend_type <> 'client backend' order by 1"
background writer
checkpointer
io worker
io worker
io worker
logical replication launcher
walwriter
```

The background processes are the same ones a wrapper start produces,
which is the point. Running in the foreground changes nothing about the
server's shape: there is a background writer, a checkpointer, three io
workers, the logical replication launcher and the walwriter, exactly as
the module on [[the-server]] described them.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

```console runnable
$ grep "^LOG:" fg.log | grep -v "checkpoint complete" | sed -E 's|shut down at .*|shut down at <a time>|; s|\(PID [0-9]+\)|(PID <a pid>)|'
LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
LOG:  listening on Unix socket "/home/learner/lab/pe/.s.PGSQL.6114"
LOG:  database system was shut down at <a time>
LOG:  database system is ready to accept connections
LOG:  received fast shutdown request
LOG:  aborting any active transactions
LOG:  background worker "logical replication launcher" (PID <a pid>) exited with exit code 1
LOG:  shutting down
LOG:  checkpoint starting: shutdown immediate
LOG:  database system is shut down
```

The whole log of that server's life, with the varying checkpoint summary
line left out. The shutdown half is worth reading because it is the same
sequence a wrapper stop produces: the request, the abort of anything
still running, the background worker exiting, the announcement that it is
shutting down, the final checkpoint, and the last line. The exit code 1
on the launcher line is not an error; it is how a background worker says
it was asked to stop.

## Options on the line beat the configuration file

```console runnable
$ postgres -D p -p 6114 -k /home/learner/lab/pe -N 10 -B 2048 -F > fg2.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6114; do sleep 1; done'; echo "exit $?"
exit 0
```

Three settings given on the line, two of them by their old single letter
spellings.

```console runnable
$ psql -w -X -p 6114 -tAc "select name, setting, unit, source from pg_settings where name in ('max_connections', 'shared_buffers', 'fsync') order by 1"
fsync|off||command line
max_connections|10||command line
shared_buffers|2048|8kB|command line
```

The readings are the proof. `max_connections` is ten because `-N 10` set
it; `shared_buffers` is 2048 blocks, which is 16 MB, because `-B 2048`
set it, and the unit column says the number is in blocks of eight
kilobytes; and `fsync` is off because `-F` turned it off. The source
column is the one that matters: `command line` is a source of its own,
and it sits above the configuration file in the order the server
resolves.

```console runnable
$ psql -w -X -p 6114 -tAc "select count(*) from pg_settings where source = 'command line'"
5
```

Five settings came from the line, not three, because the port and the
socket directory were on it too. That count is the cheapest way to see
what a running server was told on its command line, and it is more
reliable than `postmaster.opts`, which records what the last start was
given rather than what the server is using.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

## The option that lets anything connect over TCP

The configuration file for this cluster says to listen on no addresses,
so there is no TCP listener at all.

```console runnable
$ postgres -D p -p 6114 -k /home/learner/lab/pe > fg3.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6114; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6114 -tAc "select 1" > t1.txt 2>&1; echo "exit $?"
exit 2
```

```console runnable
$ cat t1.txt
psql: error: connection to server at "127.0.0.1", port 6114 failed: Connection refused
	Is the server running on that host and accepting TCP/IP connections?
```

The refusal comes from the operating system, not from Postgres: nothing
is listening on that port on that address, so the connection is refused
before any server code runs. The status is 2, which is psql's status for
a connection that could not be made.

```console runnable
$ psql -w -X -p 6114 -tAc "select '[' || current_setting('listen_addresses') || ']'"
[]
```

The value is the empty string, which is why the brackets are in the
query: an empty setting and a missing row look the same in a plain
reading. Over the socket the same server answers happily, which is the
whole point of a socket-only cluster.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

```console runnable
$ postgres -D p -p 6114 -k /home/learner/lab/pe -i > fg4.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6114; do sleep 1; done'; echo "exit $?"
exit 0
```

The option `-i` is the old spelling for allowing TCP connections, and the
help text marks it deprecated because it is a blunt instrument.

```console runnable
$ psql -w -X -h 127.0.0.1 -p 6114 -tAc "select 1"
1
```

```console runnable
$ psql -w -X -p 6114 -tAc "show listen_addresses"
*
```

```console runnable
$ grep "listening on IP" fg4.log
LOG:  listening on IPv4 address "0.0.0.0", port 6114
LOG:  listening on IPv6 address "::", port 6114
```

It did not add one address. It set `listen_addresses` to the wildcard,
which means every address the machine has, and the log proves it with two
lines: the IPv4 wildcard and the IPv6 one. That is why the option is
deprecated and why the modern advice is to name the addresses you mean
with `-h` or in the file. A single letter that turns a socket-only
cluster into one listening on every interface is the kind of option you
want to type on purpose.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

## A configuration file outside the data directory

The last lesson ended on a trap: `pg_rewind` copies the source's
configuration files into the target, because in a cluster built by a bare
`initdb` the configuration files live inside the data directory. The
cure is to keep them somewhere else, and this is the option that does it.

```console runnable
$ sed 's|^port = 6112|port = 6114|' p/postgresql.conf > alt.conf
```

```console runnable
$ grep -c . alt.conf
748
```

A copy of the cluster's configuration file, seven hundred and forty eight
non-empty lines of it, with the port changed.

```console runnable
$ postgres -D p -c config_file=/home/learner/lab/pe/alt.conf > fg5.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6114; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -p 6114 -tAc "select current_setting('config_file'), current_setting('data_directory'), current_setting('port')"
/home/learner/lab/pe/alt.conf|/home/learner/lab/pe/p|6114
```

The server started from a file outside the data directory, and the three
readings say so: `config_file` is the file we named, `data_directory` is
still the directory `-D` named, and the port is the one inside the file
we named. This is the arrangement Debian's packaging uses, which is why
the module on [[installing-and-starting]] found the configuration under
`/etc/postgresql` rather than in the data directory.

```console runnable
$ psql -w -X -p 6114 -tAc "select name, source from pg_settings where name in ('config_file', 'hba_file', 'port') order by 1"
config_file|override
hba_file|override
port|configuration file
```

Now the precise reading. The port's source is `configuration file`,
because that is where the value came from. The two file names have the
source `override`, which is the server's name for a value fixed before
the configuration file was read and not changeable by it.

```console runnable
$ psql -w -X -p 6114 -tAc "select count(*) from pg_settings where source = 'command line'"
0
```

And nothing at all has the source `command line`, even though we typed
`-c config_file=` on the command line. The reason is that `config_file`
is not an ordinary setting being set early: it is the question of which
file to read, which has to be answered before there is a configuration
to have sources in. So the count of command line settings is zero, and a
script that looks for the file name in that count will not find it.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

## What pg_ctl adds

```console runnable
$ pg_ctl -D p -l pp.log start > /dev/null
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6112; do sleep 1; done'; echo "exit $?"
exit 0
```

Back to a normal start, through the wrapper, so that the difference is
visible.

```console runnable
$ pg_ctl --help | wc -l
45
```

```console runnable
$ pg_ctl --help | sed -n '3,14p'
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
```

Nine subcommands, and that list is the answer to what the wrapper is
for. The server program can only be started; it cannot be stopped,
reloaded, promoted or asked whether it is running, because all four of
those are signals sent to a process whose identifier has to be found
first. `pg_ctl` reads the lock file, finds the identifier, sends the
signal and waits for the result.

Three of its common options are the reason scripts use it rather than the
server directly. `-w` waits until the operation is actually finished and
is the default, `-t` says how long to wait, and `-l` sends the server's
log to a file, which is what turns a foreground server into a background
one. The option `-o` passes a string straight through to the server
program, which is how any option from the first half of this lesson is
used without giving up the wrapper. And `-m` chooses the shutdown mode:
smart waits for clients, fast disconnects them and shuts down properly,
and immediate stops without a shutdown and leaves a cluster that will
recover on its next start.

```console runnable
$ pg_ctl status -D p > s1.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -E 's|\(PID: [0-9]+\)|(PID: <a pid>)|' s1.txt
pg_ctl: server is running (PID: <a pid>)
/usr/lib/postgresql/18/bin/postgres "-D" "p"
```

The status subcommand prints two lines: whether a server is running,
with its process identifier, and the contents of `postmaster.opts`. That
second line is the one worth knowing about, because it is where a
confused operator finds out that the running server was started with
options nobody wrote down.

```console runnable
$ pg_ctl -D p reload | tail -1
server signaled
```

A reload is a signal, and the wrapper says so: `server signaled` rather
than anything about the reload having worked. The module on
[[configuration]] measured the consequence, which is that the function
that reloads returns before the server has acted.

```console runnable
$ pg_ctl kill HUP $(head -1 p/postmaster.pid); echo "exit $?"
exit 0
```

```console runnable
$ timeout 30 sh -c 'until grep -q "received SIGHUP" pp.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -c "received SIGHUP" pp.log
2
```

The `kill` subcommand sends a named signal to a process identifier, and
this is the proof that a reload is exactly that signal: the count is two,
one line for the reload and one for the signal we sent by hand, and the
server could not tell them apart. The list of names the subcommand
accepts is at the end of its help text, and `kill` is the only `pg_ctl`
subcommand that does not take a data directory, because a signal goes to
a process rather than to a cluster.

```console runnable
$ pg_ctl -D p -l pp2.log -o "-c work_mem=55MB" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6112; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -p 6112 -tAc "select name, setting, source from pg_settings where source = 'command line' order by 1"
work_mem|56320|command line
```

A restart with an option passed through, and the setting arrived with the
source `command line`, exactly as if we had typed the server command
ourselves. Fifty five megabytes is 56320 kilobytes, which is the number
the setting is stored in.

```console runnable
$ cat p/postmaster.opts
/usr/lib/postgresql/18/bin/postgres "-c" "work_mem=55MB"
```

```console runnable
$ psql -w -X -p 6112 -tAc "show data_directory"
/home/learner/lab/pe/p
```

And here is a small asymmetry worth noticing. The options file now holds
only the option that was passed through, with no `-D` in it, yet the
server plainly knows its data directory. So the file is not the command
that was run: it is the options the wrapper handed over, and the data
directory reached the server another way. Two consequences follow. A
person reading `postmaster.opts` to find out how a server was started
gets a partial answer, and a person who copies that line and runs it will
start a server with no data directory at all.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_ctl status -D p > s2.txt 2>&1; echo "exit $?"
exit 3
```

```console runnable
$ cat s2.txt
pg_ctl: no server running
```

With no server running the status subcommand says so and exits 3. That
number is the useful part: 0 means running, 3 means not running, and a
monitoring script can tell the difference between a stopped cluster and a
broken command without parsing any text.

## Single user mode

Single user mode is the server with everything removed except one
client. There is no listener, so nothing can connect; there are no
background workers, so no autovacuum and no replication; and the one
client is the program's own standard input. It exists for the situations
where a cluster cannot be reached the ordinary way, and the textbook one
is a transaction identifier wraparound that makes the server refuse new
connections until somebody vacuums.

The cluster is stopped. Hand it a statement on standard input.

```console runnable
$ printf 'select count(*) from t1;\n' | postgres --single -D p postgres > u1.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -v "^LOG:  checkpoint complete" u1.txt

PostgreSQL stand-alone backend 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
backend> 	 1: count	(typeid = 20, len = 8, typmod = -1, byval = t)
	----
	 1: count = "1000"	(typeid = 20, len = 8, typmod = -1, byval = t)
	----
backend> LOG:  checkpoint starting: shutdown immediate
```

Read the output carefully, because it is not psql and it does not try to
be. There is a blank line, then a banner naming the mode and the
version, then a prompt, and then the result of the query printed in the
server's internal debug format: one line per column naming the column,
its type identifier, its length, its type modifier and whether it is
passed by value, a rule of dashes, the row itself with the value in
quotes, and another rule. The number we asked for, a thousand, is in
there as a quoted string.

That format is not a presentation choice. It is the format the backend
uses when there is no client library on the other end to format
anything, which is exactly the situation. Nobody should be reading
reports through this mode, and the output makes that clear.

The last line is the start of the shutdown checkpoint, which the backend
writes on its way out, on the same line as the final prompt because
nothing printed a newline between them.

```console runnable
$ printf 'select 1\n' | postgres --single -D p postgres > u2.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -v "^LOG:  checkpoint complete" u2.txt | tail -4
	----
	 1: ?column? = "1"	(typeid = 23, len = 4, typmod = -1, byval = t)
	----
backend> LOG:  checkpoint starting: shutdown immediate
```

The statement had no semicolon and it ran anyway. In this mode the
delimiter is the newline, not the semicolon, which is the opposite of
every other way of talking to Postgres. The help text's option `-j` turns
that off, for the case where a statement really does have to span lines.

```console runnable
$ printf 'select count(*) from t1;\nselect 1+1;\n' | postgres --single -D p postgres > u3.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -o "backend>" u3.txt | wc -l
3
```

Two statements, three prompts. The count is the clean way to measure
them: one prompt before each statement and one more at the end when the
input runs out, so the number of prompts is always one more than the
number of statements, and a prompt with nothing after it is the signal
that the input is finished rather than an invitation.

```console runnable
$ printf 'select\n1;\n' | postgres --single -D p postgres > u4.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -v "^LOG:  checkpoint complete" u4.txt

PostgreSQL stand-alone backend 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
backend> 	----
	----
backend> ERROR:  syntax error at or near "1" at character 1
STATEMENT:  1;
	
backend> LOG:  checkpoint starting: shutdown immediate
```

This is the consequence of a newline delimiter, and it is the thing that
catches people. The statement was split across two lines, so the first
line, the bare word select, was sent on its own and produced an empty
result with two rules and nothing between them, and the second line was
sent as a statement of its own and is a syntax error. The error names the
offending character position in the line it was given, and the statement
it echoes is the fragment, not the whole thing. A file of pretty
formatted SQL piped into this mode will not run.

```console runnable
$ printf 'select 1;\n' | postgres --single -D p -E postgres > u5.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -v "^LOG:  checkpoint complete" u5.txt | head -4

PostgreSQL stand-alone backend 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
backend> statement: select 1;
```

The option `-E` echoes each statement before running it, which is how
you find out which line of a long input the error belongs to.

```console runnable
$ printf 'create table t9 (a int);\ninsert into t9 values (1);\n' | postgres --single -D p postgres > u6.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -o "backend>" u6.txt | wc -l
3
```

Two statements again, three prompts, and no output at all between them
because neither statement returns rows. The prompts in that case all land
on one line, which is why the count is taken with a matcher rather than a
line count.

```console runnable
$ pg_ctl -D p -l pp3.log start > /dev/null
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6112; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -p 6112 -tAc "select count(*) from t9"
1
```

The table is there with its row in it. Single user mode is not a dry run
or a read-only inspection: it is the real server writing to the real
data directory, with the only difference being who can talk to it. That
is what makes it the right tool for an emergency vacuum and the wrong
tool for a look around.

## What single user mode refuses

```console runnable
$ printf 'select 1;\n' | postgres --single -D p postgres > e1.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's|\(PID [0-9]+\)|(PID <a pid>)|' e1.txt
FATAL:  lock file "postmaster.pid" already exists
HINT:  Is another postmaster (PID <a pid>) running in data directory "/home/learner/lab/pe/p"?
```

With the server up, the same refusal as a second postmaster, because that
is what this is. Single user mode is not a side door into a running
cluster: it needs the lock, so the cluster has to be stopped, which in
turn means the whole cluster is unavailable while the repair runs.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

```console runnable
$ printf 'select 1;\n' | postgres --single -D p nosuchdb > e2.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -v "^LOG:  checkpoint complete" e2.txt
FATAL:  database "nosuchdb" does not exist
LOG:  checkpoint starting: shutdown immediate
```

A database name that does not exist, which is the second argument and
defaults to the user name if it is left out. Status 1, and the checkpoint
line after it, because the backend still shuts down tidily after
refusing.

```console runnable
$ printf 'select 1;\n' | postgres -D p --single postgres > e3.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's|^[0-9-]+ [0-9:.]+ GMT \[[0-9]+\] ||' e3.txt
FATAL:  --single must be first argument
```

The option has to be the first argument, and the help text says so.
The refusal here is printed with the default log line prefix, a
timestamp and the process identifier, rather than with this cluster's
empty prefix, because the argument was rejected before the configuration
file was read. Reading that line is a small lesson in itself: anything
the server complains about with a timestamp in front of it happened
before it read your settings.

```console runnable
$ printf 'select 1;\n' | postgres --single > e4.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ tail -2 e4.txt
postgres does not know where to find the server configuration file.
You must specify the --config-file or -D invocation option or set the PGDATA environment variable.
```

With no data directory at all the program does not guess. It names the
three ways it could have been told, which are the two options and the
environment variable, and the message is worth remembering because every
program in this module shares it.

```console runnable
$ postgres --check -D p > e5.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ wc -c < e5.txt
0
```

Check mode, which is the bootstrapping option, prints nothing and exits
zero. It is doing something real: it starts the bootstrap backend far
enough to prove that shared memory and semaphores can be obtained with
this cluster's settings, and then stops. `initdb` runs it before it does
anything else, which is why a cluster with impossible memory settings
fails at creation rather than at first start.

```console runnable
$ sudo /usr/local/bin/postgres -D /home/learner/lab/pe/p > e6.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat e6.txt
"root" execution of the PostgreSQL server is not permitted.
The server must be started under an unprivileged user ID to prevent
possible system security compromise.  See the documentation for
more information on how to properly start the server.
```

And the last refusal is the one every packaging system is built around.
The server will not run as root at all, with a four line explanation and
status 1. This is why the data directory is owned by an unprivileged
account, why Debian's wrapper changes user before it starts anything, and
why a container image for Postgres always has a line that drops
privileges. The server is refusing to be the program that owns every
file on the machine.

## pg_resetwal

The last program in this module is the one with the worst reputation,
and the reputation is deserved. `pg_resetwal` writes a new control file
and throws the write-ahead log away. Everything the log was holding and
the data files were not is gone, and nothing afterwards will tell you
what that was. The rest of this lesson uses the throwaway cluster.

```console runnable
$ pg_ctl -D q -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_resetwal --help | wc -l
29
```

```console runnable
$ pg_resetwal --help | sed -n '6,12p'
Options:
 [-D, --pgdata=]DATADIR  data directory
  -f, --force            force update to be done even after unclean shutdown or
                         if pg_control values had to be guessed
  -n, --dry-run          no update, just show what would be done
  -V, --version          output version information, then exit
  -?, --help             show this help, then exit
```

Three options and that is the whole program's ordinary interface: force,
dry run, and the data directory. The dry run is the one to type first
every time.

```console runnable
$ pg_resetwal --help | sed -n '14,29p'
Options to override control file values:
  -c, --commit-timestamp-ids=XID,XID
                                   set oldest and newest transactions bearing
                                   commit timestamp (zero means no change)
  -e, --epoch=XIDEPOCH             set next transaction ID epoch
  -l, --next-wal-file=WALFILE      set minimum starting location for new WAL
  -m, --multixact-ids=MXID,MXID    set next and oldest multitransaction ID
  -o, --next-oid=OID               set next OID
  -O, --multixact-offset=OFFSET    set next multitransaction offset
  -u, --oldest-transaction-id=XID  set oldest transaction ID
  -x, --next-transaction-id=XID    set next transaction ID
      --char-signedness=OPTION     set char signedness to "signed" or "unsigned"
      --wal-segsize=SIZE           size of WAL segments, in megabytes

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

The second group is the one that explains why the program exists at all.
Every value in the control file that recovery depends on can be
overridden by hand: the next transaction identifier, the next object
identifier, the multitransaction counters, the commit timestamp range,
the oldest transaction, the transaction epoch, the first log file name,
the character signedness and even the log segment size. Those options are
not for a routine repair. They are for the case where the control file
itself is unreadable and somebody has to guess the numbers, and the help
text's phrase for that case is in the description of `-f`: values that
had to be guessed.

```console runnable
$ pg_resetwal -n -D q > n1.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ wc -l < n1.txt
36
```

```console runnable
$ sed -E 's|[0-9]{15,}|<an identifier>|' n1.txt | head -12
Current pg_control values:

pg_control version number:            1800
Catalog version number:               202506291
Database system identifier:           <an identifier>
Latest checkpoint's TimeLineID:       1
Latest checkpoint's full_page_writes: on
Latest checkpoint's NextXID:          0:754
Latest checkpoint's NextOID:          16392
Latest checkpoint's NextMultiXactId:  1
Latest checkpoint's NextMultiOffset:  0
Latest checkpoint's oldestXID:        744
```

The dry run prints the current control file in full, thirty six lines of
it, which is a shorter version of what `pg_controldata` printed in the
lesson earlier in this module on pg_waldump and pg_controldata. The system identifier is
masked here because it is new on every run. The fields to notice are the
transaction counters, because those are the ones a reset can be asked to
change, and `full_page_writes`, because it says whether the log that is
about to be thrown away could have been replayed at all.

```console runnable
$ tail -3 n1.txt
Values to be changed:

First log segment after reset:        000000010000000000000002
```

Then the part that says what would change, and on a cleanly stopped
cluster there is exactly one thing: the first log segment after the
reset. The name is the forty eight character segment name, one past the
one the cluster was using, which is the program choosing a starting point
that cannot collide with anything that already exists.

```console runnable
$ pg_resetwal -n -D q -x 5000 > n2.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ diff n1.txt n2.txt
36a37
> NextXID:                              5000
```

Add an override and the difference is one line. That is the cleanest way
to see what any of the second group of options does: run the dry run
twice and difference it, because the program prints the overrides it was
given under the heading of values to be changed, and nothing else moves.

```console runnable
$ pg_resetwal -D q > r1.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ cat r1.txt
Write-ahead log reset
```

The real run says four words. No counts, no sizes, no summary of what was
discarded, nothing about the log files it removed. That silence is the
honest description of the operation, because the program does not know
what was in the log either.

```console runnable
$ pg_controldata q | grep -E "Database cluster state|TimeLineID|NextXID|NextOID"
Database cluster state:               shut down
Latest checkpoint's TimeLineID:       1
Latest checkpoint's PrevTimeLineID:   1
Latest checkpoint's NextXID:          0:754
Latest checkpoint's NextOID:          16392
```

```console runnable
$ ls q/pg_wal | sort
000000010000000000000002
archive_status
summaries
```

Two readings taken straight afterwards. The cluster state is now
`shut down`, which is the lie at the centre of this program: the control
file says the cluster was shut down cleanly whether it was or not, and
that is precisely what makes the next start skip recovery. The checkpoint
counters are unchanged, because a clean reset had nothing to guess. And
the log directory holds exactly one segment, the one the dry run named,
beside the two directories that always live there.

```console runnable
$ pg_ctl -D q -l qq.log start > /dev/null
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6113; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -p 6113 -tAc "select count(*) from t1"
1000
```

```console runnable
$ grep -c "was not properly shut down" qq.log
0
```

```console runnable
$ grep "^LOG:" qq.log | sed -E 's|shut down at .*|shut down at <a time>|'
LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
LOG:  listening on Unix socket "/home/learner/lab/pe/.s.PGSQL.6113"
LOG:  database system was shut down at <a time>
LOG:  database system is ready to accept connections
```

The cluster starts, the thousand rows are there, and the log does not
contain the line about the system not having been properly shut down.
That last reading is the one to hold on to: after a reset there is never
any recovery, by construction. The four log lines are the same clean
start as before.

The rows survived because the lab checkpointed after loading them, so
they were in the data files and not only in the log. Now do it the other
way.

## What the reset costs

```console runnable
$ psql -w -X -p 6113 -q -c "insert into t1 select i, md5(i::text) from generate_series(1001, 1100) i"
```

```console runnable
$ psql -w -X -p 6113 -tAc "select count(*) from t1"
1100
```

A hundred more rows, committed, acknowledged, and not checkpointed,
because this cluster's checkpoint timer is an hour and nothing asked for
one. They exist in the write-ahead log and in memory, and the only thing
that would put them in the data files is a checkpoint.

```console runnable
$ pg_resetwal -D q > r2.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat r2.txt
pg_resetwal: error: lock file "postmaster.pid" exists
pg_resetwal: hint: Is a server running?  If not, delete the lock file and try again.
```

First, the refusal while the server runs. The wording is different from
the server's own: the program says the lock file exists and asks whether
a server is running, and it suggests deleting the lock file, which is
advice that is correct after a crash and catastrophic while a server is
up. Status 1.

```console runnable
$ pg_ctl -D q -m immediate stop | tail -1
server stopped
```

```console runnable
$ pg_controldata q | grep "Database cluster state"
Database cluster state:               in production
```

An immediate stop, which is the shutdown mode that does not shut down.
The control file still says `in production`, which is the state a crashed
cluster is in, because the field is only updated on a clean shutdown.
This is the realistic situation: nobody runs this program on a cluster
that stopped properly.

```console runnable
$ pg_resetwal -D q > r3.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat r3.txt
pg_resetwal: error: database server was not shut down cleanly
pg_resetwal: detail: Resetting the write-ahead log might cause data to be lost.
pg_resetwal: hint: If you want to proceed anyway, use -f to force reset.
```

And the program refuses, which is the best thing it does. The error says
the server was not shut down cleanly, the detail says resetting might
cause data to be lost, and the hint names the option that proceeds
anyway. Three lines, one for the fact, one for the consequence, one for
the override, which is the right shape for a message in front of an
irreversible operation.

```console runnable
$ pg_resetwal -f -D q > r4.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ cat r4.txt
Write-ahead log reset
```

```console runnable
$ pg_controldata q | grep "Database cluster state"
Database cluster state:               shut down
```

With `-f` it proceeds and says the same four words, and the state is
`shut down` again.

```console runnable
$ pg_ctl -D q -l qq2.log start > /dev/null
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe -p 6113; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -p 6113 -tAc "select count(*) from t1"
1000
```

```console runnable
$ grep -c "was not properly shut down" qq2.log
0
```

```console runnable
$ grep "^LOG:" qq2.log | sed -E 's|shut down at .*|shut down at <a time>|'
LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
LOG:  listening on Unix socket "/home/learner/lab/pe/.s.PGSQL.6113"
LOG:  database system was shut down at <a time>
LOG:  database system is ready to accept connections
```

There is the price. The cluster starts, with no recovery and no
complaint, and it has a thousand rows. The hundred rows that were
inserted, committed and acknowledged are gone. No log line mentions
them, no error was raised, and nothing in the cluster records that
anything was lost. An application that was told those hundred inserts
succeeded has no way to find out otherwise.

That is the whole argument about this program in one measurement. It does
not repair anything. What it does is make a cluster startable by
discarding the part of it that could not be replayed, which means the
cluster that comes back is a cluster whose contents nobody can describe.
The standard advice after a forced reset is to dump everything, rebuild
the cluster with `initdb` and reload, because a reset can leave indexes
pointing at rows that are not there and constraints that no longer hold,
and the two checking programs from earlier in this module are the way to
find out how bad it is, with the damage the module on
[[durability-and-recovery]] described.
The reason to use it at all is that a cluster you can dump is worth more
than a cluster that will not start.

## The same job in MySQL

MySQL's server program is reached the ordinary way, and there are two
names rather than one.

```console runnable
$ command -v mysqld; command -v mysqld_safe
/usr/sbin/mysqld
/usr/bin/mysqld_safe
```

The first is the server. The second is a shell script that starts the
server and restarts it if it dies, which is the job Postgres leaves to
whatever supervises the machine. It is the historical answer to the
problem `pg_ctl` solves differently, and it is deprecated in favour of
the system's own service manager, but it is still installed.

```console runnable
$ mysqld --version
/usr/sbin/mysqld  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
```

The version line is printed by the program rather than by a wrapper, and
it names the path it was run from.

```console runnable
$ mysqld --verbose --help > mh.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ wc -l < mh.txt
3212
```

```console runnable
$ grep -c "^  --" mh.txt
715
```

And there is the difference in philosophy, in two numbers. The Postgres
server's help text is fifty four lines because its settings are reached
through one option; the MySQL server's verbose help is three thousand two
hundred and twelve lines, with seven hundred and fifteen options, because
every setting is an option of its own. Both programs have several hundred
settings. One of them puts them all on the command line.

```console runnable
$ sed -n '9,11p' mh.txt
Starts the MySQL database server.

Usage: mysqld [OPTIONS]
```

The usage line is three words, because with that many options there is
nothing useful to summarize.

```console runnable
$ printf '%s\n' "[mysqld]" "port = 3311" "log-error = /home/learner/lab/pe/my/e2.log" > my.cnf
```

```console runnable
$ mysqld --defaults-file=/home/learner/lab/pe/my.cnf --print-defaults
/usr/sbin/mysqld would have been started with the following arguments:
--port=3311 --log-error=/home/learner/lab/pe/my/e2.log 
```

The option `--print-defaults` reads the option files and prints what the
server would have been started with, without starting anything. It is the
closest thing MySQL has to `postgres -C`, and it is the right first
command when a server is picking up a setting nobody can find, because
the output is exactly the set of arguments the files contributed, in the
order they will be applied.

```console runnable
$ mysqld --no-defaults --validate-config --datadir=/home/learner/lab/pe/my/d > v1.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ wc -c < v1.txt
0
```

The option `--validate-config` goes one step further: it starts the
server far enough to check every option, prints nothing if they are all
valid, and exits zero. Zero bytes of output is the success case, which
makes it usable in a deployment script as a gate before a restart. There
is no equivalent in Postgres, where a bad setting is found at startup and
reported in the log.

Now run the server in the foreground the same way we ran the other one.
First give it something to lose.

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock -NB -e "create database lab1"
```

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock lab1 -NB -e "create table t1 (a int primary key, b char(4))"
```

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock lab1 -NB -e "insert into t1 values (1, 'one'), (2, 'two')"
```

```console runnable
$ mysqladmin -u root -S /home/learner/lab/pe/my/s.sock shutdown
```

```console runnable
$ timeout 30 sh -c 'while [ -S /home/learner/lab/pe/my/s.sock ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pe/my/d --port=3310 --socket=/home/learner/lab/pe/my/s.sock --pid-file=/home/learner/lab/pe/my/m.pid --mysqlx=OFF > fgm.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ -S /home/learner/lab/pe/my/s.sock ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -c "ready for connections" fgm.log
1
```

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock -NB -e "select @@port, @@datadir, @@log_error"
3310	/home/learner/lab/pe/my/d/	stderr
```

The reading that matters is the last one. With no error log option given,
the error log is the terminal, which the server reports as the literal
value `stderr`. That is the same arrangement as the Postgres foreground
run, and it is the arrangement a container image uses, for the same
reason.

```console runnable
$ mysqladmin -u root -S /home/learner/lab/pe/my/s.sock shutdown
```

```console runnable
$ timeout 30 sh -c 'while [ -S /home/learner/lab/pe/my/s.sock ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -c "Shutdown complete" fgm.log
1
```

Shut down from a second terminal with `mysqladmin`, which is the
`pg_ctl stop` of this world, and the foreground log has one line for the
start and one for the finish.

## The MySQL modes that look like single user mode

MySQL has nothing shaped like `postgres --single`. What it has instead is
two options that change what the running server will allow, and the
interesting thing about both of them is how little they say for
themselves.

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pe/my/d --port=3310 --socket=/home/learner/lab/pe/my/s.sock --pid-file=/home/learner/lab/pe/my/m.pid --mysqlx=OFF --skip-grant-tables --skip-networking > fgm2.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ -S /home/learner/lab/pe/my/s.sock ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -ic "grant" fgm2.log
0
```

The server starts with the grant tables skipped, which is the mode for an
administrator locked out of their own server, and the error log does not
mention it. Not one line, in either case.

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock -NB -e "show variables like 'skip_grant_tables'" | wc -l
0
```

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock lab1 -NB -e "select count(*) from t1"
2
```

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock -NB -e "create user labx@localhost" > g1.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat g1.txt
ERROR 1290 (HY000) at line 1: The MySQL server is running with the --skip-grant-tables option so it cannot execute this statement
```

So the mode is invisible from two directions. It is not a system variable
that can be read back, and it is not in the log. The only way a client
finds out is by trying something the mode forbids, and the refusal is
explicit: account management statements are disabled, named in the error
along with the option that disabled them. Ordinary queries work
normally, which is the reading above it.

That is worth comparing with Postgres directly. Single user mode is
impossible to be in by accident, because it has no listener and the
server you are talking to cannot be in it. MySQL's nearest equivalent is
a running server on a socket that behaves almost normally, and the
difference is in what it refuses.

```console runnable
$ mysqladmin -u root -S /home/learner/lab/pe/my/s.sock shutdown
```

```console runnable
$ timeout 30 sh -c 'while [ -S /home/learner/lab/pe/my/s.sock ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pe/my/d --port=3310 --socket=/home/learner/lab/pe/my/s.sock --pid-file=/home/learner/lab/pe/my/m.pid --mysqlx=OFF --innodb-force-recovery=1 > fgm3.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ -S /home/learner/lab/pe/my/s.sock ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -ic "force" fgm3.log
0
```

The same thing again with the recovery option. `innodb_force_recovery` is
the storage engine's ladder of desperation, from 1, which tells it to
carry on past corrupt pages, up to 6, which tells it not to look at the
log at all. The log says nothing about being in that mode either.

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock -NB -e "select @@innodb_force_recovery, @@innodb_read_only"
1	0
```

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock lab1 -NB -e "select count(*) from t1"
2
```

```console runnable
$ mysql -u root -S /home/learner/lab/pe/my/s.sock lab1 -NB -e "insert into t1 values (3, 'thr')" > w1.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat w1.txt
ERROR 1881 (HY000) at line 1: Operation not allowed when innodb_force_recovery > 0.
```

But this one is readable as a variable, and the pair of values is the
precise reading. The recovery level is 1 and the read-only flag is 0, so
by the server's own account this is a writable instance, and yet the
insert is refused with an error that names the real reason. Reads work
and return the two rows. So a monitoring check that looks at
`innodb_read_only` to decide whether an instance can take writes will get
the wrong answer on an instance in recovery mode, and the only reliable
test is the one that writes.

```console runnable
$ mysqladmin -u root -S /home/learner/lab/pe/my/s.sock shutdown
```

```console runnable
$ timeout 30 sh -c 'while [ -S /home/learner/lab/pe/my/s.sock ]; do sleep 1; done'; echo "exit $?"
exit 0
```

## And in SQLite

```console runnable
$ command -v sqlite3; command -v sqlite3d; echo "exit $?"
/usr/bin/sqlite3
exit 127
```

There is one executable and it is the shell. There is no server, so
there is nothing to run in the foreground, no options to beat a
configuration file, no single user mode because every mode is single
user, and no `pg_resetwal` because the log is a file that is deleted when
the last connection closes.

What it does have is a repair command, and it is worth a measurement
because it is the only thing in this lesson that genuinely reconstructs
something.

```console runnable
$ sqlite3 s.db "create table t1 (a int primary key, b text)"
```

```console runnable
$ sqlite3 s.db "insert into t1 select value, printf('%d', value) from generate_series(1, 100)"
```

```console runnable
$ sqlite3 s.db ".recover" > rec.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ wc -l < rec.txt
110
```

```console runnable
$ head -8 rec.txt
BEGIN;
PRAGMA writable_schema = on;
PRAGMA encoding = 'UTF-8';
PRAGMA page_size = '4096';
PRAGMA auto_vacuum = '0';
PRAGMA user_version = '0';
PRAGMA application_id = '0';
CREATE TABLE t1 (a int primary key, b text);
```

```console runnable
$ sqlite3 s.db ".dump" > dmp.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ wc -l < dmp.txt
104
```

```console runnable
$ head -4 dmp.txt
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE t1 (a int primary key, b text);
INSERT INTO t1 VALUES(1,'1');
```

The two commands look similar and are not. `.dump` reads the schema and
then selects from each table, which means it needs the schema to be
readable and the b-trees to be walkable; its output is ordinary SQL in a
transaction. `.recover` ignores the schema tables where it can and walks
the pages looking for anything that looks like a record, which is why its
output opens by turning on the writable schema pragma and restates the
page size, the encoding, the auto-vacuum mode, the user version and the
application identifier: it is rebuilding a database, not replaying a
dump.

```console runnable
$ diff rec.txt dmp.txt | grep -c "^[<>]"
210
```

```console runnable
$ sed -n '9p' rec.txt; sed -n '4p' dmp.txt
INSERT OR IGNORE INTO 't1'(_rowid_, 'a', 'b') VALUES (1, 1, '1');
INSERT INTO t1 VALUES(1,'1');
```

Two hundred and ten lines differ out of a hundred and ten and a hundred
and four, which is to say almost every line, and the two sample rows
explain why. The recovered form names the table and every column in
quotes, carries the row identifier explicitly, and uses insert or ignore
so that a row recovered twice does not stop the load. The dumped form is
the statement a person would write.

```console runnable
$ tail -2 rec.txt
PRAGMA writable_schema = off;
COMMIT;
```

On an intact database the recovered output has every one of the hundred
rows, so the two forms carry the same data. The difference only matters
when the database is damaged, and then it is the whole difference: `.dump`
stops at the first page it cannot read, and `.recover` keeps going and
tells you afterwards what it could not place.

## What to remember

The server program is `postgres`, it lives in the version's own directory
with a symbolic link onto the path, and there is no program called
`postmaster` any more: the name survives only in the lock file, the
options file and the error messages.

Options on the server's command line have their own source, which is
named `command line` and beats the configuration file, so a cluster whose
configuration file is wrong can still be started by naming the port and
the socket directory on the line.

The option `-C` prints one setting and exits, which works at any time for
anything that comes from the configuration file and only on a stopped
cluster for anything computed from the data directory, because reading
the control file needs the lock.

`--describe-config` prints all three hundred and forty eight settings with
their contexts, which is sixty five that need a restart, a hundred that
need a reload, forty three that need privileges and a hundred and forty
that anybody can set in their own session.

The server writes its command line into `postmaster.opts` on every start,
and nothing ever reads it back: a cluster started with options on the line
comes back without them, and with `pg_ctl -o` the file does not even hold
the data directory.

`pg_ctl` exists because stopping, reloading, promoting and asking about a
server are all signals to a process whose identifier has to be found
first; `pg_ctl reload` and `pg_ctl kill HUP` are provably the same thing,
and `pg_ctl status` exits 0 when a server is running and 3 when none is.

Single user mode is the real server writing to the real data directory
with one client and no listener, it needs the lock so the cluster has to
be stopped, its delimiter is the newline rather than the semicolon, and a
statement split across two lines is sent as two statements.

`pg_resetwal` writes a control file that says the cluster was shut down
cleanly, which is what makes the next start skip recovery; on a clean
cluster it changes one thing, and after a crash it refuses until it is
forced.

What a forced reset costs is exactly the committed work that was in the
log and not in the data files, and nothing anywhere reports it: the
hundred rows this lesson lost left no error, no log line and no trace.

MySQL puts every setting on the command line, which is why its verbose
help is three thousand two hundred and twelve lines with seven hundred
and fifteen options, and `--print-defaults` and `--validate-config` are
the two ways to ask about them without starting a server.

MySQL's two recovery modes announce themselves nowhere: the grant tables
mode is in no variable and no log line and is only visible in the
refusal of account management, and a server with the recovery level set
reports itself as writable while refusing every write.

SQLite has no server to run, and its repair command walks pages rather
than reading the schema, which is why its output restates the page size
and uses insert or ignore for every row.

```quiz
id: pe-q1
question: A startup script written years ago runs postmaster -D /var/lib/postgresql/18/main. On this release, what does it do?
options:
  - text: Nothing at all, because there is no such program any more, so the shell cannot find it and reports a failure
    correct: true
    explain: The second name for the server executable was removed in version 16. Only postgres is installed, as a symbolic link in the local binary directory pointing into the version's own directory. The name survives in the lock file postmaster.pid, in the options file postmaster.opts and in most of the error messages, which is why people still think the program exists. A script calling it gets no output and the shell's status for a command that was not found.
  - text: It starts the server, because postmaster is still installed as a second link to the same executable
    why: That was true for twenty years and stopped being true in version 16. A listing of the version's own binary directory shows postgres and no postmaster.
  - text: It starts the server but warns that the name is deprecated
    why: There is nothing left to print the warning. The file is simply not there.
  - text: It fails with a message from Postgres saying the program was renamed
    why: Postgres never runs. The shell cannot find the file, so the only thing that reports anything is the shell.
```

```quiz
id: pe-q2
question: A monitoring script runs postgres -C shared_buffers -D dir and postgres -C data_checksums -D dir against a live cluster. What happens?
options:
  - text: The first prints its value and the second refuses, because the checksum setting is read from the control file and that needs the lock a running server holds
    correct: true
    explain: The option -C has two behaviours. Anything that comes from the configuration file can be read at any time, because reading the file needs nothing. Anything computed from the data directory, such as data_checksums and wal_segment_size, needs the program to go far enough into startup to open the control file, which means taking the lock in postmaster.pid. The refusal is the ordinary one a second server would get, with the running server's process identifier in the hint. The same command works once the cluster is stopped.
  - text: Both print their values, because -C never starts anything
    why: It starts enough of the server to read the data directory when the setting requires it, and that is what collides with the running server.
  - text: Both refuse, because -C always needs the lock
    why: A setting that comes from the configuration file is printed without touching the data directory at all.
  - text: Both print their values but the second one is a guess from the configuration file default
    why: There is no default to fall back on. The program refuses rather than inventing a value.
```

```quiz
id: pe-q3
question: A server is started with postgres -D d -p 6114 -k /sock -N 10 -B 2048 -F. How many rows does pg_settings show with the source command line?
options:
  - text: Five, because the port and the socket directory count too
    correct: true
    explain: Every option that sets a run-time parameter is recorded with the source command line, and the port and the socket directory are run-time parameters like any other. So the count is five rather than the three that look like settings, and reading that count is the cheapest way to find out what a running server was told on its line. It is also more reliable than postmaster.opts, which records what the last start was given rather than what the server is using.
  - text: Three, because only -N, -B and -F set parameters
    why: The port and the socket directory are parameters as well, named port and unix_socket_directories, and they are recorded the same way.
  - text: Zero, because command line options are not recorded as a source
    why: command line is a source of its own, and it sits above the configuration file in the order the server resolves.
  - text: One, because the server records the whole line as a single entry
    why: There is one row per setting, not one row per invocation.
```

```quiz
id: pe-q4
question: A cluster whose configuration file says to listen on no addresses is started with the extra option -i. What is the result?
options:
  - text: It listens on every address the machine has, because -i sets the address list to the wildcard
    correct: true
    explain: The option does not add one address, it sets listen_addresses to the wildcard, and the log proves it with two lines, one for the IPv4 wildcard and one for the IPv6 one. A reading of the setting afterwards returns a single asterisk. That is why the help text marks the option deprecated and why the modern advice is to name the addresses you mean, either with -h on the line or in the file. One letter is enough to turn a socket-only cluster into one reachable from anywhere the network allows.
  - text: It listens on the loopback address only
    why: That would be the effect of naming the loopback address with -h. The bare option is the wildcard.
  - text: It has no effect, because the configuration file wins over the command line
    why: The order is the other way round. A command line option beats the file.
  - text: It refuses to start, because the two instructions contradict each other
    why: There is no contradiction to detect. The later source simply replaces the earlier value.
```

```quiz
id: pe-q5
question: A server is started with postgres -D d -c config_file=/etc/pg/alt.conf. What does pg_settings say about the source of the settings?
options:
  - text: The settings from the file have the source configuration file, the two file name settings have the source override, and nothing at all has the source command line
    correct: true
    explain: The count of command line settings is zero even though an option was typed on the command line, because config_file is not an ordinary parameter being set early. It is the question of which file to read, which has to be answered before there is a configuration to have sources in. The server records it, and the derived hba_file, as override, its name for a value fixed before the file was read and not changeable by it. A script that looks for the file name among the command line settings will not find it.
  - text: config_file has the source command line, like any other option on the line
    why: The reading shows override rather than command line, because the setting was resolved before the configuration file was read.
  - text: Every setting in the named file has the source command line, because the file was named there
    why: The file is still a configuration file, and the values in it are recorded as coming from one.
  - text: The server refuses, because a configuration file outside the data directory needs the data directory to be named inside it
    why: That arrangement is exactly what Debian's packaging uses, and it works. The data directory came from -D.
```

```quiz
id: pe-q6
question: A cluster was started by hand with a port and a socket directory on the command line. A colleague later restarts it with pg_ctl start. What happens to those options?
options:
  - text: They are lost, because nothing reads postmaster.opts back, even though the server wrote the whole line into it
    correct: true
    explain: The server writes its own command line into postmaster.opts in the data directory on every start, with one quoted word per argument, and nothing ever reads it back. pg_ctl start does not consult it and neither does anything else, so the cluster comes back with whatever the configuration file says. The file is a record for a person, not a command to replay, and with pg_ctl -o it does not even contain the data directory, so copying the line out of it and running that would start a server with nowhere to live.
  - text: pg_ctl replays them, because that is what postmaster.opts is for
    why: The file is written for a person to read. No program reads it back.
  - text: They are kept, because the server copied them into postgresql.auto.conf
    why: That file holds what ALTER SYSTEM wrote. Command line options never reach it.
  - text: pg_ctl refuses to start until it is given the same options
    why: It has no way to know what the last start was given, and it does not look.
```

```quiz
id: pe-q7
question: A file of formatted SQL, with statements broken across several lines for readability, is piped into postgres --single. What happens?
options:
  - text: Each line is treated as a complete statement, so the fragments are sent one at a time and the first one that is not valid SQL on its own is a syntax error
    correct: true
    explain: In single user mode the delimiter is the newline, not the semicolon, which is the opposite of every other way of talking to Postgres. A statement ending in a semicolon on one line runs, a statement with no semicolon at all runs just the same, and a statement split over two lines is sent as two statements. The error names a character position in the fragment it was given and echoes the fragment rather than the whole statement. The option -j turns the behaviour off for the case where a statement really has to span lines.
  - text: It works, because the parser accumulates lines until it sees a semicolon
    why: That is what psql does. This mode ends the statement at the newline.
  - text: It works, because single user mode ignores whitespace including newlines
    why: The newline is not whitespace here, it is the delimiter.
  - text: It refuses the whole input, because single user mode only accepts one statement
    why: It accepts as many as you send. The count of prompts in the output is one more than the number of statements.
```

```quiz
id: pe-q8
question: A cluster crashed with a hundred committed rows in the log and not yet in the data files. Somebody runs pg_resetwal -f and starts it. What does the server report?
options:
  - text: Nothing at all, because the control file now says the cluster was shut down cleanly, so the start does no recovery and the hundred rows are simply gone
    correct: true
    explain: That is the whole cost of the program in one sentence. The reset writes a control file saying the cluster was shut down, which is what makes the next start skip recovery, and there is no recovery line in the log and no error anywhere. The rows were committed and acknowledged and nothing records their loss. The program refuses on an unclean cluster until it is forced, and that refusal with its three lines of fact, consequence and override is the last warning anybody gets. After a forced reset the right move is to dump everything, rebuild with initdb and reload, because a reset can leave indexes pointing at rows that are not there.
  - text: It replays the log on the next start, because a reset only renames the segments
    why: There is no log left to replay. The segments are gone and the control file points at a new one.
  - text: It logs that the system was not properly shut down and recovers what it can
    why: The reset removed the evidence of the crash. A count of that line in the log after a reset is zero.
  - text: It refuses to start, because the control file and the data files disagree
    why: Nothing checks for that disagreement. The cluster starts normally, which is the dangerous part.
```

```quiz
id: pe-q9
question: A MySQL instance is started with --innodb-force-recovery=1. A health check reads innodb_read_only and decides the instance can take writes. What goes wrong?
options:
  - text: The flag reads zero while every write is refused, because the recovery level blocks writes without setting the read-only flag
    correct: true
    explain: The pair of readings is the measurement. The recovery level is 1 and the read-only flag is 0, so by the server's own account this is a writable instance, and yet an insert is refused with an error naming the real reason. Reads work normally. The same invisibility applies to the grant tables mode, which is in no variable and no log line and is only detectable from the refusal of account management statements. So the only reliable test of whether a MySQL instance in a recovery mode can take writes is to write.
  - text: Nothing, because the read-only flag is set whenever the recovery level is above zero
    why: The reading is zero, which is exactly why the check is wrong.
  - text: The server refuses connections, so the check fails for a different reason
    why: It accepts connections and serves reads normally.
  - text: The error log says the instance is in recovery, so the check should read the log instead
    why: A search of the error log for the word finds nothing. Neither recovery mode announces itself there.
```

```task
id: p-pe-run
title: "Where the program is and what the line records"
folder: /home/learner/lab/pe-run
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pe-run
  rm -f /home/learner/lab/pe-run/where.txt /home/learner/lab/pe-run/cfield.txt /home/learner/lab/pe-run/fg.txt /home/learner/lab/pe-run/line.txt
goal: |
  Build a cluster `d` on port 6115 under this folder, then find the
  server executable, ask it two questions with `-C`, and start it in the
  foreground on a different port. Write four files.

  1. `where.txt` -- the path `command -v postgres` prints, what a listing
     of `/usr/bin/postmaster` says, and what `command -v postmaster`
     leaves behind when it finds nothing.
  2. `cfield.txt` -- the port read with `-C` while the server runs, the
     refusal `-C data_checksums` gives at the same moment with the
     process identifier masked and its exit status, and the same reading
     taken again once the cluster is stopped.
  3. `fg.txt` -- the four `LOG:` lines a foreground start writes with the
     shut-down time masked, followed by the contents of
     `postmaster.opts`.
  4. `line.txt` -- every setting whose source is the command line, as
     name, value and source, and the count of them.
hints:
  - 'The status command -v returns for a name it cannot find differs between shells, so append a message of your own with || rather than the status.'
  - 'The option -C takes the setting name before -D, as in postgres -C port -D d.'
  - 'A setting that comes from the configuration file is printed at any time, while one computed from the data directory needs the lock a running server holds.'
  - 'Start the foreground server with a redirection to a log file, a redirection of standard input from /dev/null and a trailing ampersand, then wait for pg_isready before reading anything.'
solution: |
  cd /home/learner/lab/pe-run
  rm -f where.txt cfield.txt fg.txt line.txt e1.txt st.txt fg.log s.log
  if [ -f d/postmaster.pid ]; then pg_ctl -D d -m immediate stop > /dev/null 2>&1; fi
  rm -rf d
  initdb -D d -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6115" "unix_socket_directories = '/home/learner/lab/pe-run'" "listen_addresses = ''" "log_line_prefix = ''" "checkpoint_timeout = 1h" >> d/postgresql.conf
  command -v postgres > where.txt
  ls /usr/bin/postmaster >> where.txt 2>&1
  command -v postmaster >> where.txt 2>&1 || echo "not on the path" >> where.txt
  pg_ctl -D d -l s.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe-run -p 6115; do sleep 1; done'
  postgres -C port -D d > cfield.txt
  postgres -C data_checksums -D d > e1.txt 2>&1; echo "exit $?" > st.txt
  sed -E 's|\(PID [0-9]+\)|(PID <a pid>)|' e1.txt >> cfield.txt
  cat st.txt >> cfield.txt
  pg_ctl -D d -m fast stop > /dev/null
  postgres -C data_checksums -D d >> cfield.txt
  postgres -D d -p 6118 -k /home/learner/lab/pe-run -N 25 > fg.log 2>&1 < /dev/null &
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe-run -p 6118; do sleep 1; done'
  grep "^LOG:" fg.log | sed -E 's|shut down at .*|shut down at <a time>|' > fg.txt
  cat d/postmaster.opts >> fg.txt
  psql -w -X -h /home/learner/lab/pe-run -p 6118 -d postgres -tAc "select name, setting, source from pg_settings where source = 'command line' order by 1" > line.txt
  psql -w -X -h /home/learner/lab/pe-run -p 6118 -d postgres -tAc "select count(*) from pg_settings where source = 'command line'" >> line.txt
  pg_ctl -D d -m fast stop > /dev/null
checks:
  - name: "Where the server executable is and what the other name does"
    run: cd /home/learner/lab/pe-run && test -s where.txt && cat where.txt
    expect: |
      /usr/local/bin/postgres
      ls: cannot access '/usr/bin/postmaster': No such file or directory
      not on the path
  - name: "A control file setting read with the server up and down"
    run: cd /home/learner/lab/pe-run && test -s cfield.txt && cat cfield.txt
    expect: |
      6115
      FATAL:  lock file "postmaster.pid" already exists
      HINT:  Is another postmaster (PID <a pid>) running in data directory "/home/learner/lab/pe-run/d"?
      exit 1
      on
  - name: "A foreground start and the options file it wrote"
    run: cd /home/learner/lab/pe-run && test -s fg.txt && cat fg.txt
    expect: |
      LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
      LOG:  listening on Unix socket "/home/learner/lab/pe-run/.s.PGSQL.6118"
      LOG:  database system was shut down at <a time>
      LOG:  database system is ready to accept connections
      /usr/lib/postgresql/18/bin/postgres "-D" "d" "-p" "6118" "-k" "/home/learner/lab/pe-run" "-N" "25"
  - name: "Every setting that came from the command line"
    run: cd /home/learner/lab/pe-run && test -s line.txt && cat line.txt
    expect: |
      max_connections|25|command line
      port|6118|command line
      unix_socket_directories|/home/learner/lab/pe-run|command line
      3
```

```task
id: p-pe-single
title: "Single user mode and its delimiter"
folder: /home/learner/lab/pe-single
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pe-single
  rm -f /home/learner/lab/pe-single/refuse.txt /home/learner/lab/pe-single/one.txt /home/learner/lab/pe-single/split.txt /home/learner/lab/pe-single/wrote.txt
goal: |
  Build a cluster `d` on port 6116 under this folder with a table `t1`
  of five rows, then drive it through `postgres --single`. Write four
  files.

  1. `refuse.txt` -- the refusal a single user start gives while the
     server is up, with the process identifier masked, and its exit
     status.
  2. `one.txt` -- the output of one statement typed into single user
     mode with the cluster stopped, with the leading blank line dropped
     and the checkpoint completion line filtered out.
  3. `split.txt` -- what happens to a statement broken across two lines,
     as the error line with the prompt stripped from the front, the
     statement line, and the number of prompts the session printed.
  4. `wrote.txt` -- proof that a write made in single user mode
     persisted, as the value of the row created there read back from an
     ordinary connection, and the number of recovery lines in the log of
     the start that followed.
hints:
  - 'The mode reads from standard input, so pipe a printf into it rather than typing into it.'
  - 'The banner line is preceded by a blank line, which tail -n +2 removes.'
  - 'In this mode the delimiter is the newline rather than the semicolon, so a statement split over two lines arrives as two statements.'
  - 'Count the prompts with grep -o backend> piped into wc -l rather than counting lines, because the prompt shares its line with whatever follows it.'
solution: |
  cd /home/learner/lab/pe-single
  rm -f refuse.txt one.txt split.txt wrote.txt e1.txt st.txt u1.txt u2.txt u3.txt s.log s2.log
  if [ -f d/postmaster.pid ]; then pg_ctl -D d -m immediate stop > /dev/null 2>&1; fi
  rm -rf d
  initdb -D d -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6116" "unix_socket_directories = '/home/learner/lab/pe-single'" "listen_addresses = ''" "log_line_prefix = ''" "checkpoint_timeout = 1h" >> d/postgresql.conf
  pg_ctl -D d -l s.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe-single -p 6116; do sleep 1; done'
  psql -w -X -h /home/learner/lab/pe-single -p 6116 -d postgres -q -c "create table t1 (a int)"
  psql -w -X -h /home/learner/lab/pe-single -p 6116 -d postgres -q -c "insert into t1 select generate_series(1, 5)"
  printf 'select count(*) from t1;\n' | postgres --single -D d postgres > e1.txt 2>&1; echo "exit $?" > st.txt
  sed -E 's|\(PID [0-9]+\)|(PID <a pid>)|' e1.txt > refuse.txt
  cat st.txt >> refuse.txt
  pg_ctl -D d -m fast stop > /dev/null
  printf 'select count(*) from t1;\n' | postgres --single -D d postgres > u1.txt 2>&1
  tail -n +2 u1.txt | grep -v "^LOG:  checkpoint complete" > one.txt
  printf 'select\ncount(*) from t1;\n' | postgres --single -D d postgres > u2.txt 2>&1
  grep "ERROR:" u2.txt | sed -E 's|^backend> ||' > split.txt
  grep "^STATEMENT" u2.txt >> split.txt
  grep -o "backend>" u2.txt | wc -l >> split.txt
  printf 'create table t9 (a int);\ninsert into t9 values (7);\n' | postgres --single -D d postgres > u3.txt 2>&1
  pg_ctl -D d -l s2.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe-single -p 6116; do sleep 1; done'
  psql -w -X -h /home/learner/lab/pe-single -p 6116 -d postgres -tAc "select a from t9" > wrote.txt
  grep -c "was not properly shut down" s2.log >> wrote.txt
  pg_ctl -D d -m fast stop > /dev/null
checks:
  - name: "The refusal while the server is running"
    run: cd /home/learner/lab/pe-single && test -s refuse.txt && cat refuse.txt
    expect: |
      FATAL:  lock file "postmaster.pid" already exists
      HINT:  Is another postmaster (PID <a pid>) running in data directory "/home/learner/lab/pe-single/d"?
      exit 1
  - name: "One statement typed into single user mode"
    run: cd /home/learner/lab/pe-single && test -s one.txt && cat one.txt
    expect: |
      PostgreSQL stand-alone backend 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      backend> 	 1: count	(typeid = 20, len = 8, typmod = -1, byval = t)
      	----
      	 1: count = "5"	(typeid = 20, len = 8, typmod = -1, byval = t)
      	----
      backend> LOG:  checkpoint starting: shutdown immediate
  - name: "A statement split across two lines"
    run: cd /home/learner/lab/pe-single && test -s split.txt && cat split.txt
    expect: |
      ERROR:  syntax error at or near "count" at character 1
      STATEMENT:  count(*) from t1;
      3
  - name: "A write made in single user mode and the start after it"
    run: cd /home/learner/lab/pe-single && test -s wrote.txt && cat wrote.txt
    expect: |
      7
      0
```

```task
id: p-pe-reset
title: "Resetting the log and the other two engines"
folder: /home/learner/lab/pe-reset
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pe-reset
  rm -f /home/learner/lab/pe-reset/dry.txt /home/learner/lab/pe-reset/refuse.txt /home/learner/lab/pe-reset/cost.txt /home/learner/lab/pe-reset/my.txt
goal: |
  Build a cluster `d` on port 6117 under this folder with ten rows in
  `t1`, read `pg_resetwal` without letting it write, then measure what a
  forced reset costs, and ask MySQL for its nearest equivalent on an
  instance of your own on port 3311. Write four files.

  1. `dry.txt` -- the last three lines of a dry run, then the difference
     between that dry run and one given `-x 7000`.
  2. `refuse.txt` -- the two lines and exit status of a reset refused
     because the server is running, the cluster state line after an
     immediate stop, and the three lines and exit status of the reset
     refused because the cluster was not shut down cleanly.
  3. `cost.txt` -- the row count before the crash, what the forced reset
     prints with its exit status, the row count after the restart, and
     the number of recovery lines in the log of that restart.
  4. `my.txt` -- the recovery level and the read-only flag of a MySQL
     instance started with `--innodb-force-recovery=1`, its row count,
     and what an insert says with its exit status.
hints:
  - 'Run the dry runs while the cluster is cleanly stopped, since the dry run reads the control file like the real one.'
  - 'Compare the two dry runs with diff, which reports the single added line rather than the whole file.'
  - 'An immediate stop leaves the state saying in production, which is what makes the next reset refuse.'
  - 'A MySQL instance of your own needs its own data directory, port, socket, pid file and error log, and is initialised with mysqld --no-defaults --initialize-insecure before it can be started.'
solution: |
  cd /home/learner/lab/pe-reset
  rm -f dry.txt refuse.txt cost.txt my.txt n1.txt n2.txt e1.txt e2.txt e3.txt w1.txt st.txt st2.txt st3.txt st4.txt s.log s2.log
  if [ -f d/postmaster.pid ]; then pg_ctl -D d -m immediate stop > /dev/null 2>&1; fi
  if [ -S my/s.sock ]; then mysqladmin -u root -S /home/learner/lab/pe-reset/my/s.sock shutdown > /dev/null 2>&1; fi
  timeout 30 sh -c 'while [ -S /home/learner/lab/pe-reset/my/s.sock ]; do sleep 1; done'
  rm -rf d my
  initdb -D d -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6117" "unix_socket_directories = '/home/learner/lab/pe-reset'" "listen_addresses = ''" "log_line_prefix = ''" "checkpoint_timeout = 1h" "max_wal_size = 4GB" >> d/postgresql.conf
  pg_ctl -D d -l s.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe-reset -p 6117; do sleep 1; done'
  psql -w -X -h /home/learner/lab/pe-reset -p 6117 -d postgres -q -c "create table t1 (a int)"
  psql -w -X -h /home/learner/lab/pe-reset -p 6117 -d postgres -q -c "insert into t1 select generate_series(1, 10)"
  psql -w -X -h /home/learner/lab/pe-reset -p 6117 -d postgres -q -c "checkpoint"
  pg_ctl -D d -m fast stop > /dev/null
  pg_resetwal -n -D d > n1.txt 2>&1
  tail -3 n1.txt > dry.txt
  pg_resetwal -n -D d -x 7000 > n2.txt 2>&1
  diff n1.txt n2.txt >> dry.txt
  pg_ctl -D d -l s.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe-reset -p 6117; do sleep 1; done'
  psql -w -X -h /home/learner/lab/pe-reset -p 6117 -d postgres -q -c "insert into t1 select generate_series(11, 110)"
  psql -w -X -h /home/learner/lab/pe-reset -p 6117 -d postgres -tAc "select count(*) from t1" > cost.txt
  pg_resetwal -D d > e1.txt 2>&1; echo "exit $?" > st.txt
  cat e1.txt > refuse.txt
  cat st.txt >> refuse.txt
  pg_ctl -D d -m immediate stop > /dev/null
  pg_controldata d | grep "Database cluster state" >> refuse.txt
  pg_resetwal -D d > e2.txt 2>&1; echo "exit $?" > st2.txt
  cat e2.txt >> refuse.txt
  cat st2.txt >> refuse.txt
  pg_resetwal -f -D d > e3.txt 2>&1; echo "exit $?" > st3.txt
  cat e3.txt >> cost.txt
  cat st3.txt >> cost.txt
  pg_ctl -D d -l s2.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/pe-reset -p 6117; do sleep 1; done'
  psql -w -X -h /home/learner/lab/pe-reset -p 6117 -d postgres -tAc "select count(*) from t1" >> cost.txt
  grep -c "was not properly shut down" s2.log >> cost.txt
  pg_ctl -D d -m fast stop > /dev/null
  mkdir -p my
  mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/pe-reset/my/d --log-error=/home/learner/lab/pe-reset/my/e.log > /dev/null 2>&1
  mysqld --no-defaults --daemonize --datadir=/home/learner/lab/pe-reset/my/d --port=3311 --socket=/home/learner/lab/pe-reset/my/s.sock --pid-file=/home/learner/lab/pe-reset/my/m.pid --log-error=/home/learner/lab/pe-reset/my/e.log --mysqlx=OFF > /dev/null 2>&1
  timeout 60 sh -c 'until [ -S /home/learner/lab/pe-reset/my/s.sock ]; do sleep 1; done'
  mysql -u root -S /home/learner/lab/pe-reset/my/s.sock -NB -e "create database lab1"
  mysql -u root -S /home/learner/lab/pe-reset/my/s.sock lab1 -NB -e "create table t1 (a int primary key)"
  mysql -u root -S /home/learner/lab/pe-reset/my/s.sock lab1 -NB -e "insert into t1 values (1), (2)"
  mysqladmin -u root -S /home/learner/lab/pe-reset/my/s.sock shutdown
  timeout 30 sh -c 'while [ -S /home/learner/lab/pe-reset/my/s.sock ]; do sleep 1; done'
  mysqld --no-defaults --daemonize --datadir=/home/learner/lab/pe-reset/my/d --port=3311 --socket=/home/learner/lab/pe-reset/my/s.sock --pid-file=/home/learner/lab/pe-reset/my/m.pid --log-error=/home/learner/lab/pe-reset/my/e.log --mysqlx=OFF --innodb-force-recovery=1 > /dev/null 2>&1
  timeout 60 sh -c 'until [ -S /home/learner/lab/pe-reset/my/s.sock ]; do sleep 1; done'
  mysql -u root -S /home/learner/lab/pe-reset/my/s.sock -NB -e "select @@innodb_force_recovery, @@innodb_read_only" > my.txt
  mysql -u root -S /home/learner/lab/pe-reset/my/s.sock lab1 -NB -e "select count(*) from t1" >> my.txt
  mysql -u root -S /home/learner/lab/pe-reset/my/s.sock lab1 -NB -e "insert into t1 values (3)" > w1.txt 2>&1; echo "exit $?" > st4.txt
  cat w1.txt >> my.txt
  cat st4.txt >> my.txt
  mysqladmin -u root -S /home/learner/lab/pe-reset/my/s.sock shutdown
  timeout 30 sh -c 'while [ -S /home/learner/lab/pe-reset/my/s.sock ]; do sleep 1; done'
checks:
  - name: "A dry run and the line one option adds"
    run: cd /home/learner/lab/pe-reset && test -s dry.txt && cat dry.txt
    expect: |
      Values to be changed:

      First log segment after reset:        000000010000000000000002
      36a37
      > NextXID:                              7000
  - name: "Two refusals and the state between them"
    run: cd /home/learner/lab/pe-reset && test -s refuse.txt && cat refuse.txt
    expect: |
      pg_resetwal: error: lock file "postmaster.pid" exists
      pg_resetwal: hint: Is a server running?  If not, delete the lock file and try again.
      exit 1
      Database cluster state:               in production
      pg_resetwal: error: database server was not shut down cleanly
      pg_resetwal: detail: Resetting the write-ahead log might cause data to be lost.
      pg_resetwal: hint: If you want to proceed anyway, use -f to force reset.
      exit 1
  - name: "The rows a forced reset costs"
    run: cd /home/learner/lab/pe-reset && test -s cost.txt && cat cost.txt
    expect: |
      110
      Write-ahead log reset
      exit 0
      10
      0
  - name: "A MySQL instance in a recovery mode"
    run: cd /home/learner/lab/pe-reset && test -s my.txt && cat my.txt
    expect: |
      1	0
      2
      ERROR 1881 (HY000) at line 1: Operation not allowed when innodb_force_recovery > 0.
      exit 1
```
