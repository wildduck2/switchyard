---
id: pg-rewind-and-pg-createsubscriber
title: "pg_rewind and pg_createsubscriber"
summary: "The program that resynchronizes a server that diverged from the one it should be following, and the program that turns a physical standby into a logical subscriber by changing its identity."
minutes: 55
objectives:
  - "Say what pg_rewind copies and what it leaves alone, and why data checksums are enough to make a rewind possible."
  - "Produce a real divergence, rewind the old primary onto the new one, and prove which rows went and which arrived."
  - "Recognize the configuration trap a rewind leaves behind, and fix it before the server will start."
  - "Convert a physical standby into a logical subscriber with pg_createsubscriber, and name the one-way step that makes it unrepeatable."
  - "Compare with MySQL, where a diverged replica is neither repaired nor reported, and with SQLite, where there is nothing to diverge."
---

The last four lessons were about copying a cluster and checking the
copy. This one is about the opposite problem. You already have two
clusters that came from the same place, they have both been written to
since, and they no longer agree. One of them is right and the other has
to be made to agree with it.

Throwing the wrong one away and taking a fresh base backup always works
and is often the right answer. On a cluster of any size it is also the
expensive answer, because almost every block in the two directories is
still identical. `pg_rewind` is the program that copies only the
difference. It finds the point where the two clusters parted company,
works out which blocks the losing side changed after that point, and
copies exactly those blocks from the winning side.

`pg_createsubscriber` solves a different problem with the same raw
material. You have a physical standby, which is a byte-for-byte copy
that can only replay, and you want a logical subscriber, which is an
independent writable cluster that receives changes through a
subscription. Taking a fresh logical copy means copying every table
over a subscription, which for a large database is hours. This program
takes the standby you already have and converts it in place, and the
module on [[replication]] is where the two kinds of replica are
introduced.

The two programs belong together because they are the two things you
can do to a cluster that is already nearly right, and because both of
them modify a data directory that you cannot get back if you are wrong
about which one was nearly right.

The lab is four clusters of our own under the home directory. The
primary `p` on port 6100 holds a table `t1` of a thousand rows, and the
standby `s` on port 6101 was taken from it with `pg_basebackup -R`. A
second, unrelated primary `q` on port 6102 holds its own `t1` of five
hundred rows and an empty `t2`, with its own standby `r` on port 6103.
All four have `wal_level = logical`, autovacuum off, an empty log line
prefix so every log line is exactly what the server wrote, a checkpoint
timeout of an hour and a raised size limit so no background checkpoint
moves a position while we are reading positions. Beside them are two
MySQL servers of our own on ports 3307 and 3308, both with their binary
logs on and global transaction identifiers enabled, and a SQLite file
for the last comparison.

## Where the two programs live

Neither program has a wrapper in the ordinary binary directory.

```console runnable
$ ls /usr/bin/pg_rewind /usr/bin/pg_createsubscriber 2>&1; echo "exit $?"
ls: cannot access '/usr/bin/pg_rewind': No such file or directory
ls: cannot access '/usr/bin/pg_createsubscriber': No such file or directory
exit 2
```

Both are reached through a symbolic link in `/usr/local/bin`, which is
on the path, so they are found by name even though the directory above
does not have them.

```console runnable
$ command -v pg_rewind; command -v pg_createsubscriber
/usr/local/bin/pg_rewind
/usr/local/bin/pg_createsubscriber
```

The link points straight into the version's own directory.

```console runnable
$ ls -l /usr/local/bin/pg_rewind | awk '{print $9, $10, $11}'
/usr/local/bin/pg_rewind -> /usr/lib/postgresql/18/bin/pg_rewind
```

That directory is where every version-specific program lives, and both
of ours are in it.

```console runnable
$ ls /usr/lib/postgresql/18/bin | grep -E "rewind|subscriber"
pg_createsubscriber
pg_rewind
```

Both report the server version they were built for, which is the
version of data directory they are willing to touch.

```console runnable
$ pg_rewind --version; pg_createsubscriber --version
pg_rewind (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
pg_createsubscriber (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

## What pg_rewind offers

The whole help text is worth reading once, because the program has
exactly one job and almost every option is about where it reads from.

```console runnable
$ pg_rewind --help
pg_rewind resynchronizes a PostgreSQL cluster with another copy of the cluster.

Usage:
  pg_rewind [OPTION]...

Options:
  -c, --restore-target-wal       use "restore_command" in target configuration to
                                 retrieve WAL files from archives
  -D, --target-pgdata=DIRECTORY  existing data directory to modify
      --source-pgdata=DIRECTORY  source data directory to synchronize with
      --source-server=CONNSTR    source server to synchronize with
  -n, --dry-run                  stop before modifying anything
  -N, --no-sync                  do not wait for changes to be written
                                 safely to disk
  -P, --progress                 write progress messages
  -R, --write-recovery-conf      write configuration for replication
                                 (requires --source-server)
      --config-file=FILENAME     use specified main server configuration
                                 file when running target cluster
      --debug                    write a lot of debug messages
      --no-ensure-shutdown       do not automatically fix unclean shutdown
      --sync-method=METHOD       set method for syncing files to disk
  -V, --version                  output version information, then exit
  -?, --help                     show this help, then exit

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

The target is named with `-D`, and it is described as an existing data
directory to modify, which is the only warning the help text gives that
this program writes into a directory you already have. The source can
be named two ways. `--source-pgdata` is another data directory on the
same machine, and it must be cleanly shut down. `--source-server` is a
connection string to a running server, which is the form you will
actually use, because the server that won the divergence is usually the
one that is up and serving.

`-n` stops before modifying anything, `-P` writes progress messages,
and `-R` writes the replication configuration into the target so that
it comes back as a standby of the source, exactly as `pg_basebackup -R`
does. `-R` requires `--source-server`, because a connection string is
the only form of source that can be written into a configuration file.

`-c` makes the program fetch missing log segments through the target's
own `restore_command`, which matters when the target has already
recycled the segments covering the divergence. `--config-file` names
the configuration file to use when the program has to start the target
cluster itself, which it does in the one case we come to next.
`--no-ensure-shutdown` switches that behaviour off.

## What makes a rewind possible

A rewind has to know which blocks the losing side changed. The log
records that, but only for changes the log describes, and the server is
allowed to make some changes to a page without logging them unless it
is told otherwise. There are two ways to close that gap, and this
cluster has the newer one.

```console runnable
$ pg_controldata p | grep -E "wal_log_hints|Data page checksum"
wal_log_hints setting:                off
Data page checksum version:           1
```

`wal_log_hints` is off, which in earlier releases would have been
enough to make this cluster unrewindable. The second line is the one
that saves it. Data page checksums are on, and a page cannot carry a
checksum unless every change to it is written out properly, which gives
the log everything it needs. The same two settings read from inside the
server agree.

```console runnable
$ psql -w -X -tAc "select name, setting from pg_settings where name in ('wal_log_hints', 'data_checksums') order by 1"
data_checksums|on
wal_log_hints|off
```

Checksums have been on by default since `initdb` in PostgreSQL 18, so a
cluster created by this release is rewindable without anybody having
decided anything. On a cluster created by an older release, check these
two lines before you need them, because neither can be turned on while
the server is running, and the module on [[installing-and-starting]] is
where that decision gets made.

## A target that is running

The first refusal is the one that explains the shape of the program.
The target `p` is up and serving.

```console runnable
$ pg_rewind -D p --source-server "port=6101 host=/home/learner/lab/rw dbname=postgres" > e1.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's|\(PID [0-9]+\)|(PID <a pid>)|' e1.txt
pg_rewind: executing "/usr/lib/postgresql/18/bin/postgres" for target server to complete crash recovery
FATAL:  lock file "postmaster.pid" already exists
HINT:  Is another postmaster (PID <a pid>) running in data directory "/home/learner/lab/rw/p"?
pg_rewind: error: postgres single-user mode in target cluster failed
pg_rewind: detail: Command was: /usr/lib/postgresql/18/bin/postgres --single -F -D p template1 < /dev/null
```

The control file of a running cluster says it is in production, which is
exactly what the control file of a crashed cluster also says. The
program cannot tell those two apart by reading, so it tries the one
thing that would fix the second case. It starts `postgres` in
single-user mode to finish the recovery, which fails on the lock file
because there is a live postmaster holding it. The last two lines are
the program giving up, and the detail line prints the whole command it
tried, which is how you find out that the recovery attempt is a real
`postgres --single` and not something internal.

So the rule is simpler than the error text. Stop the target first.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_controldata p | grep "cluster state"
Database cluster state:               shut down
```

## Nothing to rewind

With the target cleanly shut down, the same command now gets as far as
comparing the two clusters.

```console runnable
$ pg_rewind -D p --source-server "port=6101 host=/home/learner/lab/rw dbname=postgres" 2>&1; echo "exit $?"
pg_rewind: source and target cluster are on the same timeline
pg_rewind: no rewind required
exit 0
```

Both are still on timeline 1, because nothing has been promoted and
nothing has diverged. There is no common point to rewind to because the
two have never parted, and the program says so and exits zero. This is
the one refusal-shaped output in the program that is not a failure,
which matters for a script. A nightly repair job that treats any output
as an error will treat a healthy pair as broken.

## Five more refusals

A source data directory that belongs to a running server cannot be
read, for the same reason the target could not.

```console runnable
$ pg_rewind -D p --source-pgdata s 2>&1; echo "exit $?"
pg_rewind: error: source data directory must be shut down cleanly
exit 1
```

A source from a different cluster entirely is caught by the system
identifier, which is the field in the control file that says which
`initdb` a data directory came from. This check comes before the
shutdown check, which is why `q` is rejected for its identity rather
than for being up.

```console runnable
$ pg_rewind -D p --source-pgdata q 2>&1; echo "exit $?"
pg_rewind: error: source and target clusters are from different systems
exit 1
```

A target that is not there fails on permissions, because the first thing
the program does with the target is read the directory.

```console runnable
$ pg_rewind -D nosuch --source-pgdata s 2>&1; echo "exit $?"
pg_rewind: error: could not read permissions of directory "nosuch": No such file or directory
exit 1
```

No source at all is a usage error with a hint.

```console runnable
$ pg_rewind -D p 2>&1; echo "exit $?"
pg_rewind: error: no source specified (--source-pgdata or --source-server)
pg_rewind: hint: Try "pg_rewind --help" for more information.
exit 1
```

An option it does not know is the same, and names the program.

```console runnable
$ pg_rewind -D p --source-pgdata s --nosuchoption 2>&1; echo "exit $?"
pg_rewind: unrecognized option '--nosuchoption'
pg_rewind: hint: Try "pg_rewind --help" for more information.
exit 1
```

## A real divergence

Everything above was measured on a pair that agreed. Now we make them
disagree, in the way they actually disagree in production. The primary
`p` goes back up, and the standby `s` is still following it.

```console runnable
$ pg_ctl -D p -l p.log start > /dev/null; timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw -p 6100; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -p 6101 -tAc "select pg_is_in_recovery()"
t
```

Then the standby is promoted. This is what a failover does, whether it
is a person typing it or a cluster manager deciding it.

```console runnable
$ pg_ctl -D s promote | tail -1
server promoted
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -X -h /home/learner/lab/rw -p 6101 -d postgres -tAc "select pg_is_in_recovery()")" = "f" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The log of the newly promoted server records the whole event in four
lines.

```console runnable
$ grep -E "received promote request|redo done|selected new timeline|archive recovery complete" s.log | sed -E -e 's|0/[0-9A-F]+|<a position>|g' -e 's|system usage.*|system usage: <the usage>|'
LOG:  received promote request
LOG:  redo done at <a position> system usage: <the usage>
LOG:  selected new timeline ID: 2
LOG:  archive recovery complete
```

`received promote request` is the signal arriving, `redo done` is the
end of replay, `selected new timeline ID: 2` is the new server deciding
that everything it writes from now on belongs to a different history,
and `archive recovery complete` is it becoming a primary. That third
line is the mechanism this whole lesson rests on. A timeline is a
number the server stamps into the log, and two clusters on different
timelines have histories that agree up to a point and disagree after
it.

Now both servers take writes. The new primary gets a hundred rows.

```console runnable
$ psql -w -X -p 6101 -c "insert into t1 select i, md5(i::text) from generate_series(2001, 2100) i"
INSERT 0 100
```

And the old primary, which in a real failover is a machine that was
never actually dead, gets fifty rows of its own.

```console runnable
$ psql -w -X -c "insert into t1 select i, md5(i::text) from generate_series(3001, 3050) i"
INSERT 0 50
```

Those fifty rows are the divergence. They exist, they are committed,
and they are on a server that is no longer the one anybody is reading
from. The counts are not far apart, but a hundred and fifty rows now
exist on only one of the two servers.

```console runnable
$ psql -w -X -tAc "select count(*) as the_old_primary from t1"
1050
```

```console runnable
$ psql -w -X -p 6101 -tAc "select count(*) as the_new_primary from t1"
1100
```

A checkpoint on each side writes the timeline into the control file so
we can read it.

```console runnable
$ psql -w -X -c "checkpoint"
CHECKPOINT
```

```console runnable
$ psql -w -X -p 6101 -c "checkpoint"
CHECKPOINT
```

```console runnable
$ pg_controldata p | grep "TimeLineID"
Latest checkpoint's TimeLineID:       1
Latest checkpoint's PrevTimeLineID:   1
```

```console runnable
$ pg_controldata s | grep "TimeLineID"
Latest checkpoint's TimeLineID:       2
Latest checkpoint's PrevTimeLineID:   2
```

The old primary is on timeline 1 and the new one is on timeline 2.
Those two numbers are the entire difference between a cluster that can
be rewound and a cluster that has nothing to rewind to.

## A target that crashed

A failover usually happens because the old primary stopped answering,
so the realistic state of the target is not a clean shutdown. An
immediate stop is the closest thing to a crash we can arrange on
purpose.

```console runnable
$ pg_ctl -D p -m immediate stop | tail -1
server stopped
```

```console runnable
$ pg_controldata p | grep "cluster state"
Database cluster state:               in production
```

The state says in production, which is the stale value a crashed
cluster leaves behind, and the next start would recover from it. The
rewind refuses, and with `--no-ensure-shutdown` it refuses without
trying anything.

```console runnable
$ pg_rewind -D p --source-server "port=6101 host=/home/learner/lab/rw dbname=postgres" -n --no-ensure-shutdown 2>&1; echo "exit $?"
pg_rewind: error: target server must be shut down cleanly
exit 1
```

Without that option it announces the recovery it would run first, and
then refuses anyway.

```console runnable
$ pg_rewind -D p --source-server "port=6101 host=/home/learner/lab/rw dbname=postgres" -n 2>&1; echo "exit $?"
pg_rewind: executing "/usr/lib/postgresql/18/bin/postgres" for target server to complete crash recovery
pg_rewind: error: target server must be shut down cleanly
exit 1
```

That is worth a second look, because the two lines seem to contradict
each other. The run that printed them was a dry run, and a dry run does
not modify anything, so it cannot run the single-user recovery that
would make the target clean. A real run at this point would run that
recovery and carry on. Which means a dry run against a crashed target
is one of the few places where the dry run cannot tell you whether the
real run would succeed.

We will do it the explicit way instead, by starting the target and
stopping it cleanly, so that every later reading is about the rewind
and not about recovery.

```console runnable
$ pg_ctl -D p -l p.log start > /dev/null; timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw -p 6100; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_controldata p | grep "cluster state"
Database cluster state:               shut down
```

## The rewind

The dry run first. The source is the new primary on port 6101, named by
connection string so that `-R` becomes available later.

```console runnable
$ pg_rewind -D p --source-server "port=6101 host=/home/learner/lab/rw dbname=postgres" -n -P > d1.txt 2> d2.txt; echo "exit $?"
exit 0
```

The program writes nothing at all to standard output.

```console runnable
$ wc -c < d1.txt
0
```

Everything it says goes to standard error, which is the detail a script
around it has to get right. A pipeline that keeps only standard output
keeps nothing, including the diverged position.

```console runnable
$ grep -v "kB (" d2.txt | sed -E 's|0/[0-9A-F]+|<a position>|g'
pg_rewind: connected to server
pg_rewind: servers diverged at WAL location <a position> on timeline 1
pg_rewind: rewinding from last common checkpoint at <a position> on timeline 1
pg_rewind: reading source file list
pg_rewind: reading target file list
pg_rewind: reading WAL in target
pg_rewind: need to copy 51 MB (total source directory size is 71 MB)
pg_rewind: creating backup label and updating control file
pg_rewind: syncing target data directory
pg_rewind: Done!
```

Read that from the top. It connected to the source. It found that the
servers diverged at a position on timeline 1, which is the exact point
after which the fifty rows were written. It then rewinds not from the
divergence but from the last checkpoint both clusters share, because a
checkpoint is the only kind of position the server can safely start
replaying from.

The next three lines are the work. It reads the source file list, reads
the target file list, and then reads the log in the target to find every
block the target changed after the common checkpoint. That third read is
why the program needs the target's own log, and why `-c` exists for the
case where the target has already recycled it.

Then the number that is the whole argument for the program. It needs to
copy 51 MB out of a source directory of 71 MB. The 20 MB it does not
copy is every block that is still identical on both sides. On a cluster
of a hundred gigabytes with an afternoon of divergence, that ratio is
the difference between minutes and hours. With `-P` the program also
prints a running byte counter, which is left out here because the
numbers move while it runs.

The last three lines are the finish. It creates a backup label and
updates the control file, which together are what make the target start
in recovery rather than in production, and it syncs the directory.

The real run prints the same thing, because the dry run really does all
the reading and only skips the writing.

```console runnable
$ pg_rewind -D p --source-server "port=6101 host=/home/learner/lab/rw dbname=postgres" -P -R > d3.txt 2> d4.txt; echo "exit $?"
exit 0
```

```console runnable
$ grep -v "kB (" d4.txt | sed -E 's|0/[0-9A-F]+|<a position>|g'
pg_rewind: connected to server
pg_rewind: servers diverged at WAL location <a position> on timeline 1
pg_rewind: rewinding from last common checkpoint at <a position> on timeline 1
pg_rewind: reading source file list
pg_rewind: reading target file list
pg_rewind: reading WAL in target
pg_rewind: need to copy 51 MB (total source directory size is 71 MB)
pg_rewind: creating backup label and updating control file
pg_rewind: syncing target data directory
pg_rewind: Done!
```

## What the rewind left behind

The control file now says the cluster is in recovery, and carries a
minimum recovery ending location, which is the position it must replay
to before it is allowed to answer queries.

```console runnable
$ pg_controldata p | grep -E "cluster state|Minimum recovery ending location" | sed -E 's|0/[0-9A-F]+|<a position>|'
Database cluster state:               in archive recovery
Minimum recovery ending location:     <a position>
```

Two files appeared in the directory.

```console runnable
$ ls p/backup_label p/standby.signal
p/backup_label
p/standby.signal
```

`backup_label` is what a base backup leaves behind, and a rewind leaves
the same thing for the same reason, because the target is now in the
same position as a freshly restored backup. `standby.signal` is what
`-R` wrote, and it is what makes the cluster come up as a standby
rather than as a primary.

`-R` also wrote a connection string, and there are now two of them.

```console runnable
$ grep -c primary_conninfo p/postgresql.auto.conf
2
```

```console runnable
$ grep -oE "port=[0-9]+" p/postgresql.auto.conf
port=6100
port=6101
```

The first one points at port 6100 and the second at 6101. The first is
not something `-R` wrote. It is the line that was in the source
server's own automatic configuration file, because the source `s` was
itself made with `pg_basebackup -R` from `p`, and `pg_rewind` copied
that file across along with everything else. The last setting in the
file wins, so the target will follow 6101, which is correct. But the
stale line is there, and a person reading the file later will find two
answers to the question of what this server follows.

## The configuration trap

That copied file is a small instance of a much larger problem, and it
is the one thing about this program that catches people the first time.

```console runnable
$ grep -cE "^port" p/postgresql.conf
2
```

```console runnable
$ grep -E "^port" p/postgresql.conf
port = 6100
port = 6101
```

There are two port lines in the main configuration file now, and the
last one is the source's. `pg_rewind` copies the contents of the source
data directory, and in a default installation the configuration files
live inside the data directory. The target's own port, socket
directory, memory settings and log settings have all been replaced by
the source's.

The target will not start.

```console runnable
$ pg_ctl -D p -l p2.log start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -E "FATAL|HINT" p2.log | sed -E 's|\(PID [0-9]+\)|(PID <a pid>)|'
FATAL:  lock file "/home/learner/lab/rw/.s.PGSQL.6101.lock" already exists
HINT:  Is another postmaster (PID <a pid>) using socket file "/home/learner/lab/rw/.s.PGSQL.6101"?
```

It tried to listen on port 6101, which is the source's port, and the
source is still running and still holding that socket. The error is
about a lock file rather than about the port, because the Unix socket
file is what collides first.

Note what this is not. `--config-file` does not prevent the copy. That
option names the configuration file to use when the program starts the
target cluster itself for the single-user recovery, and nothing more.
There is no option that excludes configuration files from the copy.

The fix is to put the target's own settings back. Appending the right
port is enough here, because the last setting wins.

```console runnable
$ printf '%s\n' "port = 6100" >> p/postgresql.conf
```

```console runnable
$ grep -E "^port" p/postgresql.conf
port = 6100
port = 6101
port = 6100
```

The durable fix is not to keep configuration inside the data directory
at all. A packaged installation on Debian or Ubuntu already does that,
which the module on [[installing-and-starting]] goes into, and it is
the reason a rewind on a packaged cluster is less eventful than a
rewind on a cluster built with a bare `initdb`.

## Following the new primary

Now it starts.

```console runnable
$ pg_ctl -D p -l p3.log start > /dev/null; timeout 60 sh -c 'until grep -q "ready to accept read" p3.log; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ grep -E "entering standby mode|redo starts at|consistent recovery state|started streaming" p3.log | sed -E 's|0/[0-9A-F]+|<a position>|g'
LOG:  entering standby mode
LOG:  redo starts at <a position>
LOG:  consistent recovery state reached at <a position>
LOG:  started streaming WAL from primary at <a position> on timeline 2
```

Four lines tell the whole story. It entered standby mode because of
`standby.signal`. Redo started at the position in the backup label. It
reached a consistent recovery state, which is the moment it was allowed
to accept read-only connections. And it started streaming from the
primary on timeline 2, which is the new history it has now joined.

It is a standby.

```console runnable
$ psql -w -X -tAc "select pg_is_in_recovery()"
t
```

And the data is the new primary's data.

```console runnable
$ psql -w -X -tAc "select count(*) as rows_now from t1"
1100
```

```console runnable
$ psql -w -X -tAc "select count(*) as the_diverged_rows from t1 where a >= 3001"
0
```

```console runnable
$ psql -w -X -tAc "select count(*) as the_new_primary_rows from t1 where a >= 2001"
100
```

A thousand one hundred rows, none of the fifty that were written on
this server after the divergence, and all hundred that were written on
the other one. Those fifty rows were committed on this cluster and they
are gone. That is not a bug in the program, it is what the program is
for, and it is the reason the decision about which side to rewind is
not one you make twice.

The control file's latest checkpoint is still the one on timeline 1 that both clusters shared, even though the server now follows the new primary on timeline 2.

```console runnable
$ pg_controldata p | grep "TimeLineID"
Latest checkpoint's TimeLineID:       1
Latest checkpoint's PrevTimeLineID:   1
```

And the new primary sees the connection.

```console runnable
$ psql -w -X -p 6101 -tAc "select application_name, state, sync_state from pg_stat_replication"
walreceiver|streaming|async
```

New writes arrive the ordinary way.

```console runnable
$ psql -w -X -p 6101 -c "insert into t1 values (4001, 'written after the rewind')"
INSERT 0 1
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -X -h /home/learner/lab/rw -p 6100 -d postgres -tAc "select count(*) from t1 where a = 4001")" = "1" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The pair is healthy again, and nothing was copied except the 51 MB that
differed.

## What pg_createsubscriber offers

The second program starts from a standby that is working correctly and
produces something else entirely.

```console runnable
$ pg_createsubscriber --help
pg_createsubscriber creates a new logical replica from a standby server.

Usage:
  pg_createsubscriber [OPTION]...

Options:
  -a, --all                       create subscriptions for all databases except template
                                  databases and databases that don't allow connections
  -d, --database=DBNAME           database in which to create a subscription
  -D, --pgdata=DATADIR            location for the subscriber data directory
  -n, --dry-run                   dry run, just show what would be done
  -p, --subscriber-port=PORT      subscriber port number (default 50432)
  -P, --publisher-server=CONNSTR  publisher connection string
  -s, --socketdir=DIR             socket directory to use (default current dir.)
  -t, --recovery-timeout=SECS     seconds to wait for recovery to end
  -T, --enable-two-phase          enable two-phase commit for all subscriptions
  -U, --subscriber-username=NAME  user name for subscriber connection
  -v, --verbose                   output verbose messages
      --clean=OBJECTTYPE          drop all objects of the specified type from specified
                                  databases on the subscriber; accepts: "publications"
      --config-file=FILENAME      use specified main server configuration
                                  file when running target cluster
      --publication=NAME          publication name
      --replication-slot=NAME     replication slot name
      --subscription=NAME         subscription name
  -V, --version                   output version information, then exit
  -?, --help                      show this help, then exit

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

The target is named with `-D`, the publisher with `-P` as a connection
string, and the databases with `-d`, which may be repeated, or replaced
by `-a` for every database that allows connections. There is no option
anywhere that names a source data directory, and that absence is the
most important thing in the help text. This program does not copy
anything. The target must already be a physical copy of the publisher,
and all the program does is change what that copy is.

`-p` is the port it starts the target on while it works, defaulting to
50432, which is deliberately not a port anything else uses. `-s` is
where it puts the socket. `-t` bounds how long it will wait for
recovery to end. The three naming options matter more than they look,
because without them the program invents names, and `--clean` is how
you get rid of publications the standby inherited from the publisher.

## A standby that is running

The target `r` is a working standby of `q`.

```console runnable
$ psql -w -X -p 6103 -tAc "select pg_is_in_recovery()"
t
```

The program refuses to touch it while it is up, with a hint that is the
whole instruction.

```console runnable
$ pg_createsubscriber -D r -P "port=6102 host=/home/learner/lab/rw dbname=postgres" -d postgres -p 6103 2>&1; echo "exit $?"
pg_createsubscriber: error: standby server is running
pg_createsubscriber: hint: Stop the standby server and try again.
exit 1
```

```console runnable
$ pg_ctl -D r -m fast stop | tail -1
server stopped
```

## The whole algorithm in one dry run

With `-v` and `--dry-run` the program narrates every step it would
take, and the result is the best documentation of the conversion that
exists.

```console runnable
$ pg_createsubscriber -D r -P "port=6102 host=/home/learner/lab/rw dbname=postgres" -d postgres -p 6103 -v --dry-run 2>&1 | grep "^pg_createsubscriber" | sed -E -e 's|[0-9]{15,}|<an identifier>|g' -e 's|pg_createsubscriber_[0-9]+_[0-9a-f]+|<a generated name>|g'
pg_createsubscriber: validating publisher connection string
pg_createsubscriber: validating subscriber connection string
pg_createsubscriber: checking if directory "r" is a cluster data directory
pg_createsubscriber: getting system identifier from publisher
pg_createsubscriber: system identifier is <an identifier> on publisher
pg_createsubscriber: getting system identifier from subscriber
pg_createsubscriber: system identifier is <an identifier> on subscriber
pg_createsubscriber: starting the standby server with command-line options
pg_createsubscriber: server was started
pg_createsubscriber: checking settings on subscriber
pg_createsubscriber: checking settings on publisher
pg_createsubscriber: stopping the subscriber
pg_createsubscriber: server was stopped
pg_createsubscriber: dry-run: would create publication "<a generated name>" in database "postgres"
pg_createsubscriber: dry-run: would create the replication slot "<a generated name>" in database "postgres" on publisher
pg_createsubscriber: create replication slot "<a generated name>" on publisher
pg_createsubscriber: starting the subscriber
pg_createsubscriber: server was started
pg_createsubscriber: waiting for the target server to reach the consistent state
pg_createsubscriber: target server reached the consistent state
pg_createsubscriber: hint: If pg_createsubscriber fails after this point, you must recreate the physical replica before continuing.
pg_createsubscriber: dry-run: would drop publication "<a generated name>" in database "postgres"
pg_createsubscriber: dry-run: would create subscription "<a generated name>" in database "postgres"
pg_createsubscriber: dry-run: would set the replication progress (node name "pg_0", LSN 0/0) in database "postgres"
pg_createsubscriber: dry-run: would enable subscription "<a generated name>" in database "postgres"
pg_createsubscriber: stopping the subscriber
pg_createsubscriber: server was stopped
pg_createsubscriber: modifying system identifier of subscriber
pg_createsubscriber: dry-run: would set system identifier to <an identifier> on subscriber
pg_createsubscriber: dry-run: would run pg_resetwal on the subscriber
pg_createsubscriber: Done!
```

Read it as five phases.

It validates both connection strings and checks that the directory is
a cluster. Then it gets the system identifier from both ends and
compares them, and they are equal, which is the proof that the target
really is a copy of the publisher. That check is the only thing
standing between this program and a corrupted cluster.

Then it starts the standby with command-line options, checks the
settings on both sides, and stops it again. Starting it with
command-line options rather than from its configuration file is how it
keeps a half-converted cluster from being reachable by anything else.

Then the logical objects. It would create a publication on the
publisher, and the one line with no dry-run prefix says it created the
replication slot rather than pretending to, because a slot is the only
way to obtain the position the step after it needs. It starts the subscriber, waits for it to reach the
consistent state, and prints the hint that divides the whole run in
two. After that point a failure means the physical replica has to be
rebuilt from scratch, because what comes next cannot be undone.

Then the subscription. It would drop the publication it created, create
the subscription, set the replication progress to the position the
standby had already reached, and enable it. Setting the progress is the
step that makes the conversion cheap. A subscription normally copies
every table in full; this one is told it already has everything up to
that position, so it copies nothing.

And then the step that gives the program its one-way character. It
modifies the system identifier of the subscriber and runs `pg_resetwal`
on it. After that the target is no longer a copy of the publisher in
the only sense the program checks, which is why the conversion can be
done once and never again.

The generated names are masked above because they carry the database
object identifier and a per-run suffix. Pass `--publication`,
`--replication-slot` and `--subscription` and you get names you chose,
which is what the real run does next.

## The real run

Three names, so that nothing in the result is generated.

```console runnable
$ pg_createsubscriber -D r -P "port=6102 host=/home/learner/lab/rw dbname=postgres" -d postgres -p 6103 --publication labpub --replication-slot labslot --subscription labsub > c1.txt 2>&1; echo "exit $?"
exit 0
```

The program says nothing of its own.

```console runnable
$ grep -c "^pg_createsubscriber" c1.txt
0
```

What came out instead is the target server's log, because the program
starts and stops that server and lets its log go to the terminal.

```console runnable
$ grep -E "entering standby mode|recovery stopping before|selected new timeline|archive recovery complete|ready to accept connections|database system is shut down" c1.txt | sed -E 's|0/[0-9A-F]+|<a position>|g'
LOG:  entering standby mode
LOG:  database system is shut down
LOG:  entering standby mode
LOG:  recovery stopping before WAL location (LSN) "<a position>"
LOG:  selected new timeline ID: 2
LOG:  archive recovery complete
LOG:  database system is ready to accept connections
LOG:  database system is shut down
```

Two starts and two shutdowns, which matches the dry run exactly. The
first start is the settings check. The second start is the one that
matters, and the three lines in the middle of it are the conversion
itself. It stops recovery before a given position rather than at the
end of the log, selects timeline 2, and completes archive recovery,
which is the same promotion sequence we watched by hand earlier. Then
it is ready to accept connections, not read-only connections, because
it is no longer a standby.

And then it is shut down, which is the state the program leaves it in.

```console runnable
$ pg_isready -h /home/learner/lab/rw -p 6103; echo "exit $?"
/home/learner/lab/rw:6103 - no response
exit 2
```

```console runnable
$ ls r/standby.signal 2>&1; echo "exit $?"
ls: cannot access 'r/standby.signal': No such file or directory
exit 2
```

`standby.signal` is gone, which is the file-level proof that this is
not a standby any more. The two connection strings in the automatic
configuration file are still there and are now harmless, since nothing
reads them without that file.

```console runnable
$ grep -c primary_conninfo r/postgresql.auto.conf
2
```

On the publisher, the publication and the slot are the ones we named.

```console runnable
$ psql -w -X -p 6102 -tAc "select pubname, puballtables from pg_publication"
labpub|t
```

```console runnable
$ psql -w -X -p 6102 -tAc "select slot_name, slot_type, plugin, active from pg_replication_slots"
labslot|logical|pgoutput|f
```

The publication covers all tables, which is what this program always
creates, and the slot is logical with the `pgoutput` plugin, which is
the built-in output plugin the module on [[logical-decoding]] takes
apart. The slot is not active yet, because the subscriber is not
running.

## The subscriber

Start it the ordinary way.

```console runnable
$ pg_ctl -D r -l r2.log start > /dev/null; timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw -p 6103; do sleep 1; done'; echo "exit $?"
exit 0
```

It is not in recovery.

```console runnable
$ psql -w -X -p 6103 -tAc "select pg_is_in_recovery()"
f
```

It has a subscription, enabled, on the slot and publication we named.

```console runnable
$ psql -w -X -p 6103 -tAc "select subname, subenabled, subslotname, subpublications::text from pg_subscription"
labsub|t|labslot|{labpub}
```

Both tables are in state `r`, which is ready, with no copy ever having
happened.

```console runnable
$ psql -w -X -p 6103 -tAc "select count(*) filter (where srsubstate = 'r') as ready, count(*) as all_tables from pg_subscription_rel"
2|2
```

And the replication origin carries a position that is not zero, which
is the replication progress the program set.

```console runnable
$ psql -w -X -p 6103 -tAc "select external_id, remote_lsn <> '0/0' as has_progress from pg_replication_origin_status" | sed -E 's|pg_[0-9]+|pg_<an oid>|'
pg_<an oid>|t
```

That is the whole saving. The subscription is ready without having
copied a row.

```console runnable
$ psql -w -X -p 6103 -tAc "select count(*) as t1_rows from t1"
500
```

```console runnable
$ psql -w -X -p 6103 -tAc "select count(*) as t2_rows from t2"
0
```

Five hundred rows in `t1` and none in `t2`, which is exactly what the
publisher has. New changes flow.

```console runnable
$ psql -w -X -p 6102 -c "insert into t1 select i, md5(i::text) from generate_series(501, 520) i"
INSERT 0 20
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -X -h /home/learner/lab/rw -p 6103 -d postgres -tAc "select count(*) from t1")" = "520" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

And on the publisher the walsender now carries the subscription's name
as its application name, which is how you find a subscriber in
`pg_stat_replication`.

```console runnable
$ psql -w -X -p 6102 -tAc "select application_name, state from pg_stat_replication"
labsub|streaming
```

The last reading is the one that separates this from a standby. The
subscriber is writable.

```console runnable
$ psql -w -X -p 6103 -c "insert into t2 values (1)"
INSERT 0 1
```

```console runnable
$ psql -w -X -p 6102 -c "insert into t2 values (1)"
INSERT 0 1
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -X -h /home/learner/lab/rw -p 6103 -d postgres -tAc "select count(*) from t2")" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -X -p 6102 -tAc "select count(*) as on_the_publisher from t2"
1
```

```console runnable
$ psql -w -X -p 6103 -tAc "select count(*) as on_the_subscriber from t2"
2
```

One row on the publisher and two on the subscriber, because the
subscriber kept the row it wrote itself and also received the one the
publisher wrote. A physical standby cannot do that, and nothing in the
subscription will ever notice or complain. The module on [[replication]]
covers what happens when both sides write to the same key.

## What pg_createsubscriber refuses

Converting the same directory a second time is the refusal that
explains the one-way step.

```console runnable
$ pg_ctl -D r -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_createsubscriber -D r -P "port=6102 host=/home/learner/lab/rw dbname=postgres" -d postgres -p 6103 2>&1; echo "exit $?"
pg_createsubscriber: error: subscriber data directory is not a copy of the source database cluster
exit 1
```

The system identifier was changed by the first conversion, so the
target no longer looks like a copy of the publisher, and there is no
way to tell this message apart from the one a completely unrelated
directory gets. A fresh cluster that was never a standby gets exactly
the same text.

```console runnable
$ initdb -D n1 -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ pg_createsubscriber -D n1 -P "port=6102 host=/home/learner/lab/rw dbname=postgres" -d postgres -p 6104 2>&1; echo "exit $?"
pg_createsubscriber: error: subscriber data directory is not a copy of the source database cluster
exit 1
```

A directory that is not there is caught before anything connects.

```console runnable
$ pg_createsubscriber -D nosuch -P "port=6102 host=/home/learner/lab/rw dbname=postgres" -d postgres 2>&1; echo "exit $?"
pg_createsubscriber: error: data directory "nosuch" does not exist
exit 1
```

No publisher connection string is a usage error.

```console runnable
$ pg_createsubscriber -D r -d postgres 2>&1; echo "exit $?"
pg_createsubscriber: error: no publisher connection string specified
pg_createsubscriber: hint: Try "pg_createsubscriber --help" for more information.
exit 1
```

A database that does not exist fails in the connection, and the message
carries the server's own error.

```console runnable
$ pg_createsubscriber -D r -P "port=6102 host=/home/learner/lab/rw dbname=nosuchdb" -d nosuchdb -p 6103 2>&1; echo "exit $?"
pg_createsubscriber: error: connection to database failed: connection to server on socket "/home/learner/lab/rw/.s.PGSQL.6102" failed: FATAL:  database "nosuchdb" does not exist
exit 1
```

An unknown option names the program.

```console runnable
$ pg_createsubscriber -D r -P "port=6102 host=/home/learner/lab/rw dbname=postgres" --nosuchoption 2>&1; echo "exit $?"
pg_createsubscriber: unrecognized option '--nosuchoption'
pg_createsubscriber: hint: Try "pg_createsubscriber --help" for more information.
exit 1
```

## The same job in MySQL

Neither program has an equivalent. There is nothing in the distribution
with a name like either of them.

```console runnable
$ ls /usr/bin | grep -cE "^mysql.*rewind|^mysql.*subscriber"
0
```

The plugin directory holds two files that look like they might help.

```console runnable
$ ls /usr/lib/mysql/plugin | grep -E "clone|group_replication"
group_replication.so
mysql_clone.so
```

One is group replication and the other is the clone plugin, which can
provision a fresh replica from a donor, and it is the closest thing
MySQL has to the second program. It is not installed.

```console runnable
$ mysql -u root -S my/s.sock -NB -e "select count(*) as clone_plugins from information_schema.plugins where plugin_name = 'clone'"
0
```

So the comparison has to be made with ordinary replication, and what
there is to compare is not a repair tool but the absence of one. The
replica on port 3308 is pointed at the source on 3307 with automatic
positioning, which means it asks for transactions by identifier rather
than by file and offset.

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "change replication source to source_host='127.0.0.1', source_port=3307, source_user='labrepl', source_password='labpass', source_auto_position=1, get_source_public_key=1"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -u root -S /home/learner/lab/rw/my2/s.sock lab1 -NB -e "select count(*) from t1" 2>/dev/null)" = "2" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

Two rows arrive. Now we produce the same divergence we produced in
PostgreSQL. The replica stops, and a row is written on the replica
itself, which is exactly what happens when an application is pointed at
the wrong host.

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "stop replica"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -u root -S my2/s.sock lab1 -NB -e "insert into t1 values (99, md5('99'))"; echo "exit $?"
exit 0
```

Meanwhile the source gets a row of its own.

```console runnable
$ mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 values (3, md5('3'))"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -u root -S my/s.sock lab1 -NB -e "select count(*) as rows_on_the_source from t1"
3
```

```console runnable
$ mysql -u root -S my2/s.sock lab1 -NB -e "select count(*) as rows_on_the_replica from t1"
3
```

Both have three rows, but not the same three. The identifier sets say
so precisely.

```console runnable
$ G1=$(mysql -u root -S my/s.sock -NB -e "select @@global.gtid_executed")
```

```console runnable
$ G2=$(mysql -u root -S my2/s.sock -NB -e "select @@global.gtid_executed")
```

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "select gtid_subtract('$G2', '$G1') as only_on_the_replica" | sed -E 's|[0-9a-f]{8}-[0-9a-f-]{27}|<a server uuid>|g'
<a server uuid>:1
```

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "select gtid_subtract('$G1', '$G2') as only_on_the_source" | sed -E 's|[0-9a-f]{8}-[0-9a-f-]{27}|<a server uuid>|g'
<a server uuid>:6
```

One transaction exists only on the replica and one exists only on the
source. In PostgreSQL this is the state `pg_rewind` was written for.
Here, watch what happens when replication is simply started again.

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "start replica"; echo "exit $?"
exit 0
```

```console runnable
$ timeout 90 sh -c 'until [ "$(mysql -u root -S /home/learner/lab/rw/my2/s.sock lab1 -NB -e "select count(*) from t1" 2>/dev/null)" = "4" ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "select service_state from performance_schema.replication_connection_status"
ON
```

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "select count(*) as workers_with_an_error from performance_schema.replication_applier_status_by_worker where last_error_number <> 0"
0
```

The connection is on, no worker has an error, and the replica applied
the transaction it was missing. There is no complaint anywhere. And the
row counts have gone past each other.

```console runnable
$ mysql -u root -S my/s.sock lab1 -NB -e "select count(*) as rows_on_the_source from t1"
3
```

```console runnable
$ mysql -u root -S my2/s.sock lab1 -NB -e "select count(*) as rows_on_the_replica from t1"
4
```

Three rows on the source and four on the replica. The errant
transaction is still there, and still only there.

```console runnable
$ G3=$(mysql -u root -S my/s.sock -NB -e "select @@global.gtid_executed")
```

```console runnable
$ G4=$(mysql -u root -S my2/s.sock -NB -e "select @@global.gtid_executed")
```

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "select gtid_subtract('$G4', '$G3') as still_only_on_the_replica" | sed -E 's|[0-9a-f]{8}-[0-9a-f-]{27}|<a server uuid>|g'
<a server uuid>:1
```

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "select gtid_subtract('$G3', '$G4') = '' as the_replica_has_everything_the_source_has"
1
```

The replica has everything the source has, plus one transaction the
source has never seen and never will. Nothing reported it, nothing
repaired it, and the replica will serve that extra row to every reader
for the rest of its life. The only fix is to throw the replica away and
provision a new one, which is what the clone plugin would be for if it
were loaded.

```console runnable
$ mysql -u root -S my2/s.sock -NB -e "clone instance from labrepl@'127.0.0.1':3307 identified by 'labpass'" 2>&1; echo "exit $?"
ERROR 1524 (HY000) at line 1: Plugin 'clone' is not loaded
exit 1
```

That is the comparison. PostgreSQL ships a program that repairs a
diverged copy in place. MySQL ships a plugin that replaces one, and in
this distribution the plugin is not even loaded by default.

## The same job in SQLite

There is nothing to diverge. There is one process writing one file, so
there is no second copy to be wrong. The utility that comes closest is
not in this distribution.

```console runnable
$ ls /usr/bin/sqlite3_rsync 2>&1; echo "exit $?"
ls: cannot access '/usr/bin/sqlite3_rsync': No such file or directory
exit 2
```

```console runnable
$ sqlite3 r.db "create table t1 (a int primary key, b text)" "insert into t1 values (1, 'one')" "select count(*) as rows_in_it from t1"
1
```

```console runnable
$ sqlite3 r.db "select count(*) as replication_pragmas from pragma_pragma_list where name like '%replic%'"
0
```

No pragma mentions replication, because there is no replication. The
nearest thing in the shell is the session extension, which records the
changes made through one connection and writes them out as a changeset
that can be applied elsewhere.

```console runnable
$ sqlite3 r.db ".help session" | head -9
.session ?NAME? CMD ...  Create or control sessions
   Subcommands:
     attach TABLE             Attach TABLE
     changeset FILE           Write a changeset into FILE
     close                    Close one session
     enable ?BOOLEAN?         Set or query the enable bit
     filter GLOB...           Reject tables matching GLOBs
     indirect ?BOOLEAN?       Mark or query the indirect status
     isempty                  Query whether the session is empty
```

That is a change-shipping mechanism rather than a repair mechanism. It
can move a set of changes from one database to another, and it has
nothing at all to say about what to do when two databases have both
changed.

## What to remember

`pg_rewind` makes a cluster that diverged agree with one that did not,
by copying only the blocks the losing side changed after the point where
the two histories parted.

It needs the target cleanly shut down, and it finds out whether the
target is clean by trying to run `postgres` in single-user mode on it,
which is why a running target produces an error about a lock file.

A rewind is possible when the losing side either has `wal_log_hints` on
or has data page checksums on, and PostgreSQL 18 turns checksums on by
default, so a cluster created by this release is rewindable without
anybody deciding so.

Both clusters must be on different timelines for there to be anything
to do. Two clusters on the same timeline get a message and an exit
status of zero, which a script must not treat as a failure.

The program writes everything to standard error and nothing to standard
output, so a pipeline that keeps only standard output keeps nothing.

The rewind copies the source's configuration files along with
everything else, because in a bare installation they live inside the
data directory. The target comes back with the source's port, and will
not start until its own settings are put back.

Rows that were committed on the rewound side after the divergence are
gone afterwards. The choice of which side to rewind is made once.

`pg_createsubscriber` turns a physical standby into a logical
subscriber without copying any data, by setting the subscription's
replication progress to the position the standby had already reached.

It proves the target is a copy of the publisher by comparing system
identifiers, and then changes the target's identifier, which is what
makes the conversion unrepeatable and what makes a second attempt fail
with the same message an unrelated directory would get.

It leaves the converted cluster stopped, with `standby.signal` removed,
and it is the subscriber's writability that separates the result from
the standby it was made from.

MySQL has neither program. A diverged replica reconnects with no error,
applies what it was missing, and keeps its own extra transaction for
ever, which is why the only remedy is to replace it.

```quiz
id: rw-q1
question: A primary and its standby are both up and in sync, nothing has been promoted, and somebody runs pg_rewind against the primary with the standby as the source. What happens?
options:
  - text: It reports that source and target cluster are on the same timeline, says no rewind required, and exits zero
    correct: true
    why: A rewind needs a divergence, and a divergence means two timelines. Two clusters on the same timeline have never parted, so there is no common point to rewind to and nothing to copy. The important part is the exit status of zero, which makes this a success rather than an error. A nightly repair script that treats any output from the program as a failure will report a perfectly healthy pair as broken.
  - text: It copies every block from the source, because with no divergence point it has to assume the whole directory differs
    why: The program computes the difference from the divergence point, so with no divergence it has no work list at all, and it does not fall back to copying everything.
  - text: It fails with an error saying the two clusters are from different systems
    why: That error compares system identifiers, which are equal for a standby and the primary it came from. The timeline check is the one that fires here.
  - text: It refuses because the source is not shut down
    why: A source named with --source-server is expected to be running. Only --source-pgdata requires a cleanly shut down source.
```

```quiz
id: rw-q2
question: pg_rewind is run against a target whose postmaster is still up. What does the error actually say, and why?
options:
  - text: It announces that it is executing postgres for the target server to complete crash recovery, that attempt fails on the lock file, and the program reports that single-user mode in the target cluster failed
    correct: true
    why: The control file of a running cluster says it is in production, and so does the control file of a cluster that crashed. The program cannot tell those two apart by reading, so it tries the one thing that would fix the second case. It starts postgres in single-user mode, that start collides with the live postmaster holding postmaster.pid, and the program gives up. The detail line prints the whole command it tried, which is how you learn the recovery attempt is a real postgres --single.
  - text: It reports that the data directory is locked by another process and exits without trying anything
    why: There is no such check. The program finds out by attempting the recovery, which is why the lock file error comes from postgres rather than from pg_rewind.
  - text: It proceeds anyway and corrupts the running cluster
    why: The single-user start cannot succeed while the postmaster holds the lock file, so the program stops there.
  - text: It waits for the server to shut down and then continues
    why: The program never waits for anything. There is no retry and no timeout in this path.
```

```quiz
id: rw-q3
question: A cluster was created by an older release with wal_log_hints off and data checksums off. What does that mean for pg_rewind?
options:
  - text: It cannot be rewound, and neither setting can be turned on while the server is running, so the decision has to have been made earlier
    correct: true
    why: A rewind works out which blocks the losing side changed by reading that side's write-ahead log, and the log only describes a change if the change was logged. Some page changes, hint bits in particular, are not logged unless wal_log_hints is on or checksums are on, which force them to be written out properly. With both off the log is incomplete and the block list would be wrong. PostgreSQL 18 turns checksums on by default at initdb, which is why a cluster made by this release is rewindable without anybody deciding so.
  - text: It can still be rewound, but only with the --no-ensure-shutdown option
    why: That option is about whether the program runs crash recovery on the target. It has nothing to do with which page changes are logged.
  - text: It can be rewound as long as the target is cleanly shut down
    why: A clean shutdown is a separate requirement. It does not make unlogged page changes appear in the log.
  - text: It can be rewound because pg_rewind compares the files block by block rather than reading the log
    why: The program reads the target's log to build the list of changed blocks. The three reading lines in its output say so.
```

```quiz
id: rw-q4
question: A rewind of 51 MB out of a 71 MB source directory finishes and the target is restarted. It will not start, and the log says a lock file for a socket already exists. What happened?
options:
  - text: The rewind copied the source's postgresql.conf along with everything else, so the target now has the source's port, and the source is still running on it
    correct: true
    why: pg_rewind copies the contents of the source data directory, and in an installation built with a bare initdb the configuration files live inside that directory. The target comes back with two port lines, the source's being last and therefore winning, so it tries to listen where the source already is. The error names a lock file rather than a port because the Unix socket file is what collides first. Appending the target's own port fixes it, and keeping configuration outside the data directory avoids it.
  - text: The rewind left backup_label behind, and a cluster with a backup label cannot start until the label is removed
    why: backup_label is exactly what makes the target start in recovery, which is what is wanted. It is not an obstacle to starting.
  - text: The --config-file option was not passed, which is what tells the program to leave configuration files alone
    why: That option names the configuration file to use when the program starts the target itself for the single-user recovery. Nothing excludes configuration files from the copy.
  - text: standby.signal was written, and a standby cannot be started with pg_ctl
    why: A standby starts with pg_ctl like any other cluster. The failure is about the socket, which the log says plainly.
```

```quiz
id: rw-q5
question: After the rewind the old primary comes up as a standby. Fifty rows had been committed on it after the divergence, and a hundred had been committed on the new primary. What does the table hold?
options:
  - text: The hundred rows from the new primary and none of the fifty
    correct: true
    why: The rewind rolled the target back to the last checkpoint the two clusters shared and then replayed the new primary's history forward, so everything the target wrote after the divergence is gone and everything the source wrote is present. Those fifty rows were committed, acknowledged to whoever wrote them, and are now unrecoverable from this directory. That is not a defect, it is the definition of a rewind, and it is why the choice of which side to rewind is made once.
  - text: All hundred and fifty, since a rewind merges both sides
    why: There is no merge anywhere in the program. It has one source and one target, and the target is made to match.
  - text: The fifty rows from the old primary and none of the hundred
    why: That is backwards. The target is the side that gives up its changes.
  - text: Neither set, because the rewind returns the cluster to the common checkpoint and stops there
    why: The target comes back as a standby and replays forward from the common checkpoint, so it catches up with the source.
```

```quiz
id: rw-q6
question: pg_createsubscriber is pointed at a directory that is a fresh cluster from initdb rather than a standby. What does it say?
options:
  - text: That the subscriber data directory is not a copy of the source database cluster, which is the same message a cluster it has already converted gets
    correct: true
    why: The only thing the program checks is whether the two system identifiers match, because the identifier is what proves the target came from the same initdb as the publisher. A fresh cluster has its own identifier and fails. So does a cluster this program has already converted, because the last thing a successful conversion does is change the target's identifier. The two situations are indistinguishable from the message, and both mean the same thing in practice, which is that you need a physical standby and this is not one.
  - text: That the data directory does not exist
    why: That message is for a path that is not there. This one exists and is a valid cluster.
  - text: It converts it anyway and produces a subscriber with an empty copy of every table
    why: The program never copies data, so an unrelated cluster could not be made into a subscriber. The identifier check stops it.
  - text: That the standby server is running
    why: That refusal is about a postmaster holding the target. A fresh stopped cluster passes it and fails on the identifier.
```

```quiz
id: rw-q7
question: A subscription normally copies every table in full when it starts. A database converted by pg_createsubscriber has five hundred rows in it and copied nothing. Why?
options:
  - text: The program sets the subscription's replication progress to the position the standby had already replayed to, so the subscription believes it already has everything up to that point
    correct: true
    why: This is the step that makes the whole program worth having. The standby was already a byte-for-byte copy up to some position, so the data is on disk and the only thing missing is for the subscription to know it. The program writes that position into the replication origin, which is why the tables come up in state r for ready without an initial copy and why the origin's remote position is not zero. For a large database this turns hours of copying into seconds of bookkeeping.
  - text: The tables were created with copy_data set to false, so nothing is ever copied, including later changes
    why: Turning the copy off would leave the subscription ignorant of the existing rows and it would apply only new changes. Here the position is set so that the existing rows are accounted for.
  - text: The copy happened during the conversion, which is why the program takes as long as it does
    why: No copy happens. The program never moves table data at all, which is why the conversion is fast regardless of database size.
  - text: The publisher's publication was created with a filter that excludes the existing rows
    why: A publication cannot filter by age. It describes tables, and this one covers all of them.
```

```quiz
id: rw-q8
question: A MySQL replica with automatic positioning is stopped, a row is written directly on it, a different row is written on the source, and replication is started again. What happens?
options:
  - text: It reconnects with no error, applies the transaction it was missing, and keeps its own extra transaction for ever, so it ends up with more rows than the source
    correct: true
    why: The replica asks for everything in the source's identifier set that is not in its own, receives exactly that, and applies it. Its own extra transaction is in its set and in nobody else's, so nothing ever asks for it and nothing ever removes it. The connection state is on, no worker reports an error, and the replica now serves a row the source has never seen. There is no equivalent of pg_rewind, so the only remedy is to replace the replica, which is what the clone plugin would be for if it were loaded.
  - text: Replication stops with an errant transaction error naming the identifier that exists only on the replica
    why: Nothing checks for that. The identifier set on the replica is simply a superset, and the protocol has no objection to a superset.
  - text: The extra row is rolled back when the replica reconnects, because the source's history wins
    why: Nothing rolls anything back. The replica has no mechanism for discarding its own committed transactions.
  - text: The source refuses the connection because the replica's identifier set contains a transaction it does not recognise
    why: The source answers the request for what the replica is missing and does not examine what the replica has beyond that.
```

```quiz
id: rw-q9
question: A monitoring script runs pg_rewind, captures standard output, and reports it. What does the report contain?
options:
  - text: Nothing, because the program writes every message to standard error, and standard output is empty even on a successful rewind
    correct: true
    why: Measured directly, the standard output of a complete rewind is zero bytes. The divergence position, the common checkpoint, the amount to copy and the final line all go to standard error. A pipeline built around standard output keeps nothing at all, which is particularly unhelpful here because the diverged position is the one piece of information worth recording from a rewind.
  - text: The progress lines only, since those are the ones -P adds to standard output
    why: The progress counter goes to standard error with everything else. -P changes what is written, not where.
  - text: The whole report, since programs write their normal output to standard output and only errors to standard error
    why: That is the convention, but this program does not follow it. The measurement in the lesson is zero bytes on standard output.
  - text: The report when the rewind succeeds and nothing when it fails, since the error path writes to standard error
    why: Both paths write to standard error. A successful rewind leaves standard output empty too, which is what makes the measurement worth taking.
```

```task
id: p-rw-rewind
title: "A divergence and a rewind"
folder: /home/learner/lab/rw-rewind
setup: |
  mkdir -p /home/learner/lab/rw-rewind
  rm -f /home/learner/lab/rw-rewind/prereq.txt /home/learner/lab/rw-rewind/refuse.txt /home/learner/lab/rw-rewind/diverge.txt /home/learner/lab/rw-rewind/rewind.txt
goal: |
  Build a primary `p` on port 6104 with a table of a thousand rows, a
  standby `s` on port 6105 taken from it with `pg_basebackup -R`, and an
  unrelated cluster `q` on port 6106. Then produce a divergence and
  repair it. Write four files.

  1. `prereq.txt` -- the two lines of the control file that say whether a
     rewind is possible, the same two settings read from `pg_settings`,
     the cluster state after a clean stop, and what `pg_rewind` says
     about two clusters that have not diverged, with its exit status.
  2. `refuse.txt` -- five refusals with their exit statuses: a source
     data directory whose server is running, a source from an unrelated
     cluster, a target that is not there, no source at all, and an option
     the program does not know.
  3. `diverge.txt` -- the line `pg_ctl promote` prints, the last
     checkpoint timeline of each cluster, and the row count of each.
  4. `rewind.txt` -- the exit status of a dry run, the number of bytes it
     wrote to standard output, its messages with positions and sizes
     masked, the exit status of the real run, and the cluster state and
     the two files it left behind.
hints:
  - 'A rewind needs the target cleanly shut down, so stop `p` before every pg_rewind in this task and start it again when you need to write to it.'
  - 'Two clusters that have never diverged are still on the same timeline, and the program exits zero rather than failing.'
  - 'The source for a dry run is named with --source-server and a connection string of the form port=6105 host=<the socket directory> dbname=postgres.'
  - 'pg_rewind writes nothing to standard output, so redirect the two streams to separate files and measure the first with wc -c.'
solution: |
  cd /home/learner/lab/rw-rewind
  rm -f prereq.txt refuse.txt diverge.txt rewind.txt p.log s.log q.log d1.txt d2.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  for D in p s q; do if [ -f "$D/postmaster.pid" ]; then pg_ctl -D "$D" -m immediate stop > /dev/null 2>&1; fi; done
  rm -rf p s q
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6104" "unix_socket_directories = '/home/learner/lab/rw-rewind'" "listen_addresses = ''" "log_line_prefix = ''" "checkpoint_timeout = 1h" "max_wal_size = 4GB" "max_wal_senders = 10" "wal_keep_size = 512MB" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw-rewind -p 6104; do sleep 1; done'
  psql -w -X -h /home/learner/lab/rw-rewind -p 6104 -d postgres -q -c "create table t1 (a int primary key, b text)"
  psql -w -X -h /home/learner/lab/rw-rewind -p 6104 -d postgres -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 1000) i"
  psql -w -X -h /home/learner/lab/rw-rewind -p 6104 -d postgres -q -c "checkpoint"
  pg_basebackup -h /home/learner/lab/rw-rewind -p 6104 -D s -X stream -R > /dev/null
  printf '%s\n' "port = 6105" >> s/postgresql.conf
  pg_ctl -D s -l s.log start > /dev/null
  timeout 60 sh -c 'until grep -q "ready to accept read" s.log; do sleep 1; done'
  initdb -D q -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6106" "unix_socket_directories = '/home/learner/lab/rw-rewind'" "listen_addresses = ''" "log_line_prefix = ''" >> q/postgresql.conf
  pg_ctl -D q -l q.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw-rewind -p 6106; do sleep 1; done'
  pg_controldata p | grep -E "wal_log_hints|Data page checksum" >> prereq.txt
  psql -w -X -h /home/learner/lab/rw-rewind -p 6104 -d postgres -tAc "select name, setting from pg_settings where name in ('wal_log_hints', 'data_checksums') order by 1" >> prereq.txt
  pg_ctl -D p -m fast stop > /dev/null
  pg_controldata p | grep "cluster state" >> prereq.txt
  pg_rewind -D p --source-server "port=6105 host=/home/learner/lab/rw-rewind dbname=postgres" >> prereq.txt 2>&1; echo "exit $?" >> prereq.txt
  pg_rewind -D p --source-pgdata s >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  pg_rewind -D p --source-pgdata q >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  pg_rewind -D nosuch --source-pgdata s >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  pg_rewind -D p >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  pg_rewind -D p --source-pgdata s --nosuchoption >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  pg_ctl -D p -l p.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw-rewind -p 6104; do sleep 1; done'
  pg_ctl -D s promote | tail -1 >> diverge.txt
  timeout 60 sh -c 'until [ "$(psql -w -X -h /home/learner/lab/rw-rewind -p 6105 -d postgres -tAc "select pg_is_in_recovery()")" = "f" ]; do sleep 1; done'
  psql -w -X -h /home/learner/lab/rw-rewind -p 6105 -d postgres -q -c "insert into t1 select i, md5(i::text) from generate_series(2001, 2100) i"
  psql -w -X -h /home/learner/lab/rw-rewind -p 6104 -d postgres -q -c "insert into t1 select i, md5(i::text) from generate_series(3001, 3050) i"
  psql -w -X -h /home/learner/lab/rw-rewind -p 6104 -d postgres -q -c "checkpoint"
  psql -w -X -h /home/learner/lab/rw-rewind -p 6105 -d postgres -q -c "checkpoint"
  pg_controldata p | grep "Latest checkpoint's TimeLineID" >> diverge.txt
  pg_controldata s | grep "Latest checkpoint's TimeLineID" >> diverge.txt
  psql -w -X -h /home/learner/lab/rw-rewind -p 6104 -d postgres -tAc "select count(*) from t1" >> diverge.txt
  psql -w -X -h /home/learner/lab/rw-rewind -p 6105 -d postgres -tAc "select count(*) from t1" >> diverge.txt
  pg_ctl -D p -m fast stop > /dev/null
  pg_rewind -D p --source-server "port=6105 host=/home/learner/lab/rw-rewind dbname=postgres" -n -P > d1.txt 2> d2.txt; echo "exit $?" >> rewind.txt
  wc -c < d1.txt >> rewind.txt
  grep -v "kB (" d2.txt | sed -E -e 's|0/[0-9A-F]+|<a position>|g' -e 's|[0-9]+ MB|<a size> MB|g' >> rewind.txt
  pg_rewind -D p --source-server "port=6105 host=/home/learner/lab/rw-rewind dbname=postgres" -P -R > /dev/null 2>&1; echo "exit $?" >> rewind.txt
  pg_controldata p | grep "cluster state" >> rewind.txt
  ls p/backup_label p/standby.signal >> rewind.txt
checks:
  - name: "The rewind prerequisites and a pair that has not diverged"
    run: cd /home/learner/lab/rw-rewind && test -s prereq.txt && cat prereq.txt
    expect: |
      wal_log_hints setting:                off
      Data page checksum version:           1
      data_checksums|on
      wal_log_hints|off
      Database cluster state:               shut down
      pg_rewind: source and target cluster are on the same timeline
      pg_rewind: no rewind required
      exit 0
  - name: "Five refusals with their statuses"
    run: cd /home/learner/lab/rw-rewind && test -s refuse.txt && cat refuse.txt
    expect: |
      pg_rewind: error: source data directory must be shut down cleanly
      exit 1
      pg_rewind: error: source and target clusters are from different systems
      exit 1
      pg_rewind: error: could not read permissions of directory "nosuch": No such file or directory
      exit 1
      pg_rewind: error: no source specified (--source-pgdata or --source-server)
      pg_rewind: hint: Try "pg_rewind --help" for more information.
      exit 1
      pg_rewind: unrecognized option '--nosuchoption'
      pg_rewind: hint: Try "pg_rewind --help" for more information.
      exit 1
  - name: "The promotion, the two timelines and the two row counts"
    run: cd /home/learner/lab/rw-rewind && test -s diverge.txt && cat diverge.txt
    expect: |
      server promoted
      Latest checkpoint's TimeLineID:       1
      Latest checkpoint's TimeLineID:       2
      1050
      1100
  - name: "The dry run, the real run and what it left behind"
    run: cd /home/learner/lab/rw-rewind && test -s rewind.txt && cat rewind.txt
    expect: |
      exit 0
      0
      pg_rewind: connected to server
      pg_rewind: servers diverged at WAL location <a position> on timeline 1
      pg_rewind: rewinding from last common checkpoint at <a position> on timeline 1
      pg_rewind: reading source file list
      pg_rewind: reading target file list
      pg_rewind: reading WAL in target
      pg_rewind: need to copy <a size> MB (total source directory size is <a size> MB)
      pg_rewind: creating backup label and updating control file
      pg_rewind: syncing target data directory
      pg_rewind: Done!
      exit 0
      Database cluster state:               in archive recovery
      p/backup_label
      p/standby.signal
```

```task
id: p-rw-after
title: "What a rewind leaves behind"
folder: /home/learner/lab/rw-after
setup: |
  mkdir -p /home/learner/lab/rw-after
  rm -f /home/learner/lab/rw-after/left.txt /home/learner/lab/rw-after/trap.txt /home/learner/lab/rw-after/follow.txt /home/learner/lab/rw-after/stream.txt
goal: |
  Build a primary `p` on port 6107 and a standby `s` on port 6108, make
  them diverge, and rewind `p` onto `s` with `-R`. Then read what the
  rewind did to the target. Write four files.

  1. `left.txt` -- the two files the rewind created, the number of
     `primary_conninfo` lines in the automatic configuration file and the
     port of each one, and the cluster state and minimum recovery ending
     location with the position masked.
  2. `trap.txt` -- the number of `port` lines in the main configuration
     file and the lines themselves, the exit status of a start attempt,
     the two log lines explaining why it failed with the process
     identifier masked, and the line count again after the fix.
  3. `follow.txt` -- the exit status of the start that works, the four
     recovery log lines with positions masked, whether the cluster is in
     recovery, its row count, how many of the diverged rows survived, and
     how many of the new primary's rows arrived.
  4. `stream.txt` -- the `pg_stat_replication` row on the new primary,
     the exit status of a wait for a newly inserted row to arrive, the
     row count afterwards, and the last checkpoint timeline of the
     rewound cluster.
hints:
  - 'pg_rewind copies the source data directory, and in a cluster built with a bare initdb the configuration files are inside it.'
  - 'The last setting in postgresql.conf wins, so appending the target port is enough to undo the collision.'
  - 'A standby is ready when its log says it is ready to accept read-only connections, so wait for the string ready to accept read.'
  - 'The diverged rows were the ones numbered from 3001 and the new primary wrote the ones numbered from 2001.'
solution: |
  cd /home/learner/lab/rw-after
  rm -f left.txt trap.txt follow.txt stream.txt p.log p2.log p3.log s.log
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  for D in p s; do if [ -f "$D/postmaster.pid" ]; then pg_ctl -D "$D" -m immediate stop > /dev/null 2>&1; fi; done
  rm -rf p s
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6107" "unix_socket_directories = '/home/learner/lab/rw-after'" "listen_addresses = ''" "log_line_prefix = ''" "checkpoint_timeout = 1h" "max_wal_size = 4GB" "max_wal_senders = 10" "wal_keep_size = 512MB" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw-after -p 6107; do sleep 1; done'
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -q -c "create table t1 (a int primary key, b text)"
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 1000) i"
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -q -c "checkpoint"
  pg_basebackup -h /home/learner/lab/rw-after -p 6107 -D s -X stream -R > /dev/null
  printf '%s\n' "port = 6108" >> s/postgresql.conf
  pg_ctl -D s -l s.log start > /dev/null
  timeout 60 sh -c 'until grep -q "ready to accept read" s.log; do sleep 1; done'
  pg_ctl -D s promote > /dev/null
  timeout 60 sh -c 'until [ "$(psql -w -X -h /home/learner/lab/rw-after -p 6108 -d postgres -tAc "select pg_is_in_recovery()")" = "f" ]; do sleep 1; done'
  psql -w -X -h /home/learner/lab/rw-after -p 6108 -d postgres -q -c "insert into t1 select i, md5(i::text) from generate_series(2001, 2100) i"
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -q -c "insert into t1 select i, md5(i::text) from generate_series(3001, 3050) i"
  pg_ctl -D p -m fast stop > /dev/null
  pg_rewind -D p --source-server "port=6108 host=/home/learner/lab/rw-after dbname=postgres" -R > /dev/null 2>&1
  ls p/backup_label p/standby.signal >> left.txt
  grep -c primary_conninfo p/postgresql.auto.conf >> left.txt
  grep -oE "port=[0-9]+" p/postgresql.auto.conf >> left.txt
  pg_controldata p | grep -E "cluster state|Minimum recovery ending location" | sed -E 's|0/[0-9A-F]+|<a position>|' >> left.txt
  grep -cE "^port" p/postgresql.conf >> trap.txt
  grep -E "^port" p/postgresql.conf >> trap.txt
  pg_ctl -D p -l p2.log start > /dev/null 2>&1; echo "exit $?" >> trap.txt
  grep -E "FATAL|HINT" p2.log | sed -E 's|\(PID [0-9]+\)|(PID <a pid>)|' >> trap.txt
  printf '%s\n' "port = 6107" >> p/postgresql.conf
  grep -cE "^port" p/postgresql.conf >> trap.txt
  pg_ctl -D p -l p3.log start > /dev/null; echo "exit $?" >> follow.txt
  timeout 60 sh -c 'until grep -q "ready to accept read" p3.log; do sleep 1; done'
  grep -E "entering standby mode|redo starts at|consistent recovery state|started streaming" p3.log | sed -E 's|0/[0-9A-F]+|<a position>|g' >> follow.txt
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -tAc "select pg_is_in_recovery()" >> follow.txt
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -tAc "select count(*) from t1" >> follow.txt
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -tAc "select count(*) from t1 where a >= 3001" >> follow.txt
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -tAc "select count(*) from t1 where a >= 2001" >> follow.txt
  psql -w -X -h /home/learner/lab/rw-after -p 6108 -d postgres -tAc "select application_name, state, sync_state from pg_stat_replication" >> stream.txt
  psql -w -X -h /home/learner/lab/rw-after -p 6108 -d postgres -q -c "insert into t1 values (4001, 'after')"
  timeout 60 sh -c 'until [ "$(psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -tAc "select count(*) from t1 where a = 4001")" = "1" ]; do sleep 1; done'; echo "exit $?" >> stream.txt
  psql -w -X -h /home/learner/lab/rw-after -p 6107 -d postgres -tAc "select count(*) from t1" >> stream.txt
  pg_controldata p | grep "Latest checkpoint's TimeLineID" >> stream.txt
checks:
  - name: "The files, the connection strings and the control file"
    run: cd /home/learner/lab/rw-after && test -s left.txt && cat left.txt
    expect: |
      p/backup_label
      p/standby.signal
      2
      port=6107
      port=6108
      Database cluster state:               in archive recovery
      Minimum recovery ending location:     <a position>
  - name: "The copied configuration and the start it breaks"
    run: cd /home/learner/lab/rw-after && test -s trap.txt && cat trap.txt
    expect: |
      2
      port = 6107
      port = 6108
      exit 1
      FATAL:  lock file "/home/learner/lab/rw-after/.s.PGSQL.6108.lock" already exists
      HINT:  Is another postmaster (PID <a pid>) using socket file "/home/learner/lab/rw-after/.s.PGSQL.6108"?
      3
  - name: "Following the new primary and the rows that survived"
    run: cd /home/learner/lab/rw-after && test -s follow.txt && cat follow.txt
    expect: |
      exit 0
      LOG:  entering standby mode
      LOG:  redo starts at <a position>
      LOG:  consistent recovery state reached at <a position>
      LOG:  started streaming WAL from primary at <a position> on timeline 2
      t
      1100
      0
      100
  - name: "The streaming connection and a row arriving"
    run: cd /home/learner/lab/rw-after && test -s stream.txt && cat stream.txt
    expect: |
      walreceiver|streaming|async
      exit 0
      1101
      Latest checkpoint's TimeLineID:       1
```

```task
id: p-rw-subscriber
title: "Converting a standby into a subscriber"
folder: /home/learner/lab/rw-sub
setup: |
  mkdir -p /home/learner/lab/rw-sub
  rm -f /home/learner/lab/rw-sub/dryrun.txt /home/learner/lab/rw-sub/convert.txt /home/learner/lab/rw-sub/refuse.txt /home/learner/lab/rw-sub/engines.txt
goal: |
  Build a publisher `q` on port 6109 with five hundred rows in `t1` and
  an empty `t2`, and a standby `r` on port 6110. Convert the standby into
  a logical subscriber, then ask the other two engines for the same
  thing. Write four files.

  1. `dryrun.txt` -- the refusal and exit status of a conversion
     attempted while the standby is running, then the lines of a verbose
     dry run that mention a system identifier, say what the program would
     do, create a replication slot or modify the identifier, with the
     identifiers and the generated names masked.
  2. `convert.txt` -- the exit status of a real conversion naming the
     publication, slot and subscription, what `standby.signal` is now
     with its status, the publication and the slot on the publisher,
     whether the converted cluster is in recovery, its subscription row,
     how many of its tables are ready, its row count in `t1`, and the
     `t2` count on each side after both have inserted one row.
  3. `refuse.txt` -- five refusals with their exit statuses: converting
     the same directory twice, a cluster that was never a standby, a
     directory that does not exist, no publisher connection string, and
     an unknown option.
  4. `engines.txt` -- the number of MySQL programs whose names suggest
     either job, the two plugin files that come closest, the number of
     clone plugins installed, what a clone attempt says with its status,
     whether SQLite ships its copying utility, and the number of SQLite
     pragmas that mention replication.
hints:
  - 'The program refuses while the target is up, so stop the standby before converting it.'
  - 'Pass --publication, --replication-slot and --subscription so that nothing in the result carries a generated name.'
  - 'The conversion leaves the converted cluster stopped, so start it before reading anything out of it.'
  - 'A second conversion fails on the system identifier, which the first conversion changed, and a fresh cluster from initdb fails with the same message.'
solution: |
  cd /home/learner/lab/rw-sub
  rm -f dryrun.txt convert.txt refuse.txt engines.txt q.log r.log r2.txt s.db
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  for D in q r n1; do if [ -f "$D/postmaster.pid" ]; then pg_ctl -D "$D" -m immediate stop > /dev/null 2>&1; fi; done
  if [ -S my/s.sock ]; then mysqladmin -u root -S my/s.sock shutdown > /dev/null 2>&1; fi
  M1=$(cat my/m.pid 2>/dev/null)
  if [ -n "$M1" ] && grep -qa mysqld /proc/$M1/cmdline 2>/dev/null; then kill -TERM $M1; fi
  timeout 30 sh -c 'while [ -S /home/learner/lab/rw-sub/my/s.sock ]; do sleep 1; done'
  rm -rf q r n1 my
  mkdir -p my
  initdb -D q -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6109" "unix_socket_directories = '/home/learner/lab/rw-sub'" "listen_addresses = ''" "log_line_prefix = ''" "wal_level = logical" "checkpoint_timeout = 1h" "max_wal_size = 4GB" "max_wal_senders = 10" "max_replication_slots = 10" "wal_keep_size = 512MB" >> q/postgresql.conf
  pg_ctl -D q -l q.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw-sub -p 6109; do sleep 1; done'
  psql -w -X -h /home/learner/lab/rw-sub -p 6109 -d postgres -q -c "create table t1 (a int primary key, b text)"
  psql -w -X -h /home/learner/lab/rw-sub -p 6109 -d postgres -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 500) i"
  psql -w -X -h /home/learner/lab/rw-sub -p 6109 -d postgres -q -c "create table t2 (a int)"
  psql -w -X -h /home/learner/lab/rw-sub -p 6109 -d postgres -q -c "checkpoint"
  pg_basebackup -h /home/learner/lab/rw-sub -p 6109 -D r -X stream -R > /dev/null
  printf '%s\n' "port = 6110" >> r/postgresql.conf
  pg_ctl -D r -l r.log start > /dev/null
  timeout 60 sh -c 'until grep -q "ready to accept read" r.log; do sleep 1; done'
  pg_createsubscriber -D r -P "port=6109 host=/home/learner/lab/rw-sub dbname=postgres" -d postgres -p 6110 >> dryrun.txt 2>&1; echo "exit $?" >> dryrun.txt
  pg_ctl -D r -m fast stop > /dev/null
  pg_createsubscriber -D r -P "port=6109 host=/home/learner/lab/rw-sub dbname=postgres" -d postgres -p 6110 -v --dry-run 2>&1 | grep "^pg_createsubscriber" | grep -E "system identifier|would|create replication slot|modifying" | sed -E -e 's|[0-9]{15,}|<an identifier>|g' -e 's|pg_createsubscriber_[0-9]+_[0-9a-f]+|<a generated name>|g' >> dryrun.txt
  pg_createsubscriber -D r -P "port=6109 host=/home/learner/lab/rw-sub dbname=postgres" -d postgres -p 6110 --publication labpub --replication-slot labslot --subscription labsub > /dev/null 2>&1; echo "exit $?" >> convert.txt
  ls r/standby.signal >> convert.txt 2>&1; echo "exit $?" >> convert.txt
  psql -w -X -h /home/learner/lab/rw-sub -p 6109 -d postgres -tAc "select pubname, puballtables from pg_publication" >> convert.txt
  psql -w -X -h /home/learner/lab/rw-sub -p 6109 -d postgres -tAc "select slot_name, slot_type, plugin from pg_replication_slots" >> convert.txt
  pg_ctl -D r -l r.log start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -h /home/learner/lab/rw-sub -p 6110; do sleep 1; done'
  psql -w -X -h /home/learner/lab/rw-sub -p 6110 -d postgres -tAc "select pg_is_in_recovery()" >> convert.txt
  psql -w -X -h /home/learner/lab/rw-sub -p 6110 -d postgres -tAc "select subname, subenabled, subslotname, subpublications::text from pg_subscription" >> convert.txt
  psql -w -X -h /home/learner/lab/rw-sub -p 6110 -d postgres -tAc "select count(*) filter (where srsubstate = 'r') as ready, count(*) as all_tables from pg_subscription_rel" >> convert.txt
  psql -w -X -h /home/learner/lab/rw-sub -p 6110 -d postgres -tAc "select count(*) from t1" >> convert.txt
  psql -w -X -h /home/learner/lab/rw-sub -p 6110 -d postgres -q -c "insert into t2 values (1)"
  psql -w -X -h /home/learner/lab/rw-sub -p 6109 -d postgres -q -c "insert into t2 values (1)"
  timeout 60 sh -c 'until [ "$(psql -w -X -h /home/learner/lab/rw-sub -p 6110 -d postgres -tAc "select count(*) from t2")" = "2" ]; do sleep 1; done'
  psql -w -X -h /home/learner/lab/rw-sub -p 6109 -d postgres -tAc "select count(*) from t2" >> convert.txt
  psql -w -X -h /home/learner/lab/rw-sub -p 6110 -d postgres -tAc "select count(*) from t2" >> convert.txt
  pg_ctl -D r -m fast stop > /dev/null
  pg_createsubscriber -D r -P "port=6109 host=/home/learner/lab/rw-sub dbname=postgres" -d postgres -p 6110 >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  initdb -D n1 -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  pg_createsubscriber -D n1 -P "port=6109 host=/home/learner/lab/rw-sub dbname=postgres" -d postgres -p 6111 >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  pg_createsubscriber -D nosuch -P "port=6109 host=/home/learner/lab/rw-sub dbname=postgres" -d postgres >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  pg_createsubscriber -D r -d postgres >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  pg_createsubscriber -D r -P "port=6109 host=/home/learner/lab/rw-sub dbname=postgres" --nosuchoption >> refuse.txt 2>&1; echo "exit $?" >> refuse.txt
  ls /usr/bin | grep -cE "^mysql.*rewind|^mysql.*subscriber" >> engines.txt
  ls /usr/lib/mysql/plugin | grep -E "clone|group_replication" >> engines.txt
  mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/rw-sub/my/d --log-error=/home/learner/lab/rw-sub/my/e.log > /dev/null 2>&1
  mysqld --no-defaults --daemonize --datadir=/home/learner/lab/rw-sub/my/d --port=3309 --socket=/home/learner/lab/rw-sub/my/s.sock --pid-file=/home/learner/lab/rw-sub/my/m.pid --log-error=/home/learner/lab/rw-sub/my/e.log --mysqlx=OFF > /dev/null 2>&1
  timeout 60 sh -c 'until [ -S /home/learner/lab/rw-sub/my/s.sock ]; do sleep 1; done'
  mysql -u root -S my/s.sock -NB -e "select count(*) as clone_plugins from information_schema.plugins where plugin_name = 'clone'" >> engines.txt
  mysql -u root -S my/s.sock -NB -e "clone instance from labrepl@'127.0.0.1':3307 identified by 'labpass'" >> engines.txt 2>&1; echo "exit $?" >> engines.txt
  mysqladmin -u root -S my/s.sock shutdown > /dev/null 2>&1
  ls /usr/bin/sqlite3_rsync >> engines.txt 2>&1; echo "exit $?" >> engines.txt
  sqlite3 s.db "create table t1 (a int primary key)" "select count(*) as replication_pragmas from pragma_pragma_list where name like '%replic%'" >> engines.txt
checks:
  - name: "The refusal and the dry run"
    run: cd /home/learner/lab/rw-sub && test -s dryrun.txt && cat dryrun.txt
    expect: |
      pg_createsubscriber: error: standby server is running
      pg_createsubscriber: hint: Stop the standby server and try again.
      exit 1
      pg_createsubscriber: getting system identifier from publisher
      pg_createsubscriber: system identifier is <an identifier> on publisher
      pg_createsubscriber: getting system identifier from subscriber
      pg_createsubscriber: system identifier is <an identifier> on subscriber
      pg_createsubscriber: dry-run: would create publication "<a generated name>" in database "postgres"
      pg_createsubscriber: dry-run: would create the replication slot "<a generated name>" in database "postgres" on publisher
      pg_createsubscriber: create replication slot "<a generated name>" on publisher
      pg_createsubscriber: dry-run: would drop publication "<a generated name>" in database "postgres"
      pg_createsubscriber: dry-run: would create subscription "<a generated name>" in database "postgres"
      pg_createsubscriber: dry-run: would set the replication progress (node name "pg_0", LSN 0/0) in database "postgres"
      pg_createsubscriber: dry-run: would enable subscription "<a generated name>" in database "postgres"
      pg_createsubscriber: modifying system identifier of subscriber
      pg_createsubscriber: dry-run: would set system identifier to <an identifier> on subscriber
      pg_createsubscriber: dry-run: would run pg_resetwal on the subscriber
  - name: "The conversion and the subscriber it produced"
    run: cd /home/learner/lab/rw-sub && test -s convert.txt && cat convert.txt
    expect: |
      exit 0
      ls: cannot access 'r/standby.signal': No such file or directory
      exit 2
      labpub|t
      labslot|logical|pgoutput
      f
      labsub|t|labslot|{labpub}
      2|2
      500
      1
      2
  - name: "Five refusals with their statuses"
    run: cd /home/learner/lab/rw-sub && test -s refuse.txt && cat refuse.txt
    expect: |
      pg_createsubscriber: error: subscriber data directory is not a copy of the source database cluster
      exit 1
      pg_createsubscriber: error: subscriber data directory is not a copy of the source database cluster
      exit 1
      pg_createsubscriber: error: data directory "nosuch" does not exist
      exit 1
      pg_createsubscriber: error: no publisher connection string specified
      pg_createsubscriber: hint: Try "pg_createsubscriber --help" for more information.
      exit 1
      pg_createsubscriber: unrecognized option '--nosuchoption'
      pg_createsubscriber: hint: Try "pg_createsubscriber --help" for more information.
      exit 1
  - name: "What the other two engines offer"
    run: cd /home/learner/lab/rw-sub && test -s engines.txt && cat engines.txt
    expect: |
      0
      group_replication.so
      mysql_clone.so
      0
      ERROR 1524 (HY000) at line 1: Plugin 'clone' is not loaded
      exit 1
      ls: cannot access '/usr/bin/sqlite3_rsync': No such file or directory
      exit 2
      0
```
