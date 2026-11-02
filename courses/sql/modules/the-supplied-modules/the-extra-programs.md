---
id: the-extra-programs
title: "The extra programs"
summary: "Measure the storage with pg_test_fsync and the clock with pg_test_timing, clean an archive with pg_archivecleanup, map a file to a table with oid2name, and remove orphaned large objects with vacuumlo."
minutes: 50
objectives:
  - "Read a pg_test_fsync run as an answer about which wal_sync_method to set, and the last line of it as the price of durability."
  - "Read a pg_test_timing run as an answer about whether a measurement can afford to measure itself."
  - "Clean an archive directory with pg_archivecleanup, both by hand and as the command a standby runs for itself."
  - "Map a file on disk to a table with oid2name, and say why a filenode is not an OID."
  - "Find large objects nothing references with vacuumlo, and say which column types it looks at."
---

Every other lesson in this module began with a `create extension` statement. This one has none in it.

The modules on the shelf are halves of things: a library in the server's package directory and a script that tells the catalogue what the library contains. The programs in this lesson are whole. They came in the same package, they sit in the same install tree, and most of them never speak to a server at all. Four of them measure or repair something a database administrator has to know about and cannot ask the server for, and the fifth cleans up a kind of leak the server will not clean up for itself.

Three of them are in the server's own source tree under the same directory as `psql` and `pg_dump`, which the module on [[the-command-line-programs]] covered. Two of them are contrib, in the same source directory as every module in this lesson's eight predecessors. Nothing in their behaviour tells you which is which, and the only reason to know is that the two contrib ones are the two that were nearly dropped from the distribution more than once.

The lab is the course database with three tables and a directory of pretend archive files built and dropped on the way through, beside the course MySQL and a SQLite file.

## The programs beside the modules

The install directory holds thirty eight programs.

```console runnable
$ /bin/ls /usr/lib/postgresql/18/bin | tr '\n' ' '
clusterdb createdb createuser dropdb dropuser initdb oid2name pg_amcheck pg_archivecleanup pg_basebackup pg_bsd_indent pg_checksums pg_combinebackup pg_config pg_controldata pg_createsubscriber pg_ctl pg_dump pg_dumpall pg_isready pg_receivewal pg_recvlogical pg_resetwal pg_restore pg_rewind pg_test_fsync pg_test_timing pg_upgrade pg_verifybackup pg_waldump pg_walsummary pgbench pgindent postgres psql reindexdb vacuumdb vacuumlo 
```

```console runnable
$ /bin/ls /usr/lib/postgresql/18/bin | wc -l
38
```

Five of them are this lesson. They report the same version as the server, which they are built alongside.

```console runnable
$ pg_test_fsync --version; pg_test_timing --version; pg_archivecleanup --version; oid2name --version; vacuumlo --version
pg_test_fsync (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
pg_test_timing (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
pg_archivecleanup (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
oid2name (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
vacuumlo (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The package they came from is the one the server came from.

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/pg_test_fsync /usr/lib/postgresql/18/bin/oid2name /usr/lib/postgresql/18/bin/vacuumlo
postgresql-18: /usr/lib/postgresql/18/bin/pg_test_fsync
postgresql-18: /usr/lib/postgresql/18/bin/oid2name
postgresql-18: /usr/lib/postgresql/18/bin/vacuumlo
```

The two names `which` finds are reached by two different routes, and the difference is a Debian arrangement rather than anything about the programs. One is a symlink straight into the versioned directory. The other is a symlink to a wrapper script that reads your cluster configuration, works out which version you mean, and then runs the program from that version's directory.

```console runnable
$ /bin/ls -l /usr/local/bin/pg_test_fsync /usr/bin/pg_archivecleanup | sed -E 's/^(.{10}) +[0-9]+ +([a-z]+) +([a-z]+) +[0-9]+ +.{12}/\1 \2 \3/'
lrwxrwxrwx root root /usr/bin/pg_archivecleanup -> ../share/postgresql-common/pg_wrapper
lrwxrwxrwx root root /usr/local/bin/pg_test_fsync -> /usr/lib/postgresql/18/bin/pg_test_fsync
```

The practical consequence is that a program reached through the wrapper takes cluster arguments the program itself has never heard of, and a program reached directly does not. On a machine with one cluster this never matters. On a machine with three it is the only thing that matters.

## Which of them needs a server

The help text is where you read it. Two of the five print one line and have no options at all beyond the two they need.

```console runnable
$ pg_test_fsync --help
Usage: pg_test_fsync [-f FILENAME] [-s SECS-PER-TEST]
```

```console runnable
$ pg_test_timing --help
Usage: pg_test_timing [-d DURATION]
```

The other two have a block of connection options, which is the sign that they are going to open a connection and ask the catalogue something.

```console runnable
$ oid2name --help | sed -n '19,27p'
  -d, --dbname=DBNAME        database to connect to
  -h, --host=HOSTNAME        database server host or socket directory
  -H                         (same as -h, deprecated)
  -p, --port=PORT            database server port number
  -U, --username=USERNAME    connect as specified database user

The default action is to show all database OIDs.

Report bugs to <pgsql-bugs@lists.postgresql.org>.
```

```console runnable
$ vacuumlo --help | sed -n '11,17p'
  -?, --help                show this help, then exit

Connection options:
  -h, --host=HOSTNAME       database server host or socket directory
  -p, --port=PORT           database server port
  -U, --username=USERNAME   user name to connect as
  -w, --no-password         never prompt for password
```

That is the whole division. A program with a `dbname` option in its help is a program that needs a running server and a database to connect to. A program without one works on files.

```console runnable
$ pg_test_fsync --help | grep -c dbname; oid2name --help | grep -c dbname
0
1
```

So `pg_test_fsync` can be run on a machine with no PostgreSQL cluster on it at all, before `initdb`, to find out whether the storage you have just been given is fast enough to put a database on. That is what it is for.

## What the storage costs

The program writes a file, syncs it a great many times in several different ways, and reports how many it managed per second. Run with one second per test it takes about a dozen seconds and writes thirty six lines.

```console runnable
$ pg_test_fsync -s 1 > fsync.out 2>&1; echo "exit $?"; wc -l fsync.out
exit 0
36 fsync.out
```

Here is the whole of it, with the rates and times taken out, because they are a property of this machine's storage on this afternoon and will be different on yours and different again on the next run.

```console runnable
$ sed -E 's/ +[0-9]+\.[0-9]+ ops\/sec +[0-9]+ usecs\/op/  <the rate and the time>/' fsync.out
1 second per test
O_DIRECT supported on this platform for open_datasync and open_sync.

Compare file sync methods using one 8kB write:
(in "wal_sync_method" preference order, except fdatasync is Linux's default)
        open_datasync  <the rate and the time>
        fdatasync  <the rate and the time>
        fsync  <the rate and the time>
        fsync_writethrough                              n/a
        open_sync  <the rate and the time>

Compare file sync methods using two 8kB writes:
(in "wal_sync_method" preference order, except fdatasync is Linux's default)
        open_datasync  <the rate and the time>
        fdatasync  <the rate and the time>
        fsync  <the rate and the time>
        fsync_writethrough                              n/a
        open_sync  <the rate and the time>

Compare open_sync with different write sizes:
(This is designed to compare the cost of writing 16kB in different write
open_sync sizes.)
         1 * 16kB open_sync write  <the rate and the time>
         2 *  8kB open_sync writes  <the rate and the time>
         4 *  4kB open_sync writes  <the rate and the time>
         8 *  2kB open_sync writes  <the rate and the time>
        16 *  1kB open_sync writes  <the rate and the time>

Test if fsync on non-write file descriptor is honored:
(If the times are similar, fsync() can sync data written on a different
descriptor.)
        write, fsync, close  <the rate and the time>
        write, close, fsync  <the rate and the time>

Non-sync'ed 8kB writes:
        write  <the rate and the time>
```

What is not a property of the afternoon is the five names in the first column. Four of them are the four values the setting that chooses a sync method will accept.

```console runnable
$ psql -w -X -d learner -tAc "select name, setting, boot_val, context from pg_settings where name = 'wal_sync_method'"
wal_sync_method|fdatasync|fdatasync|sighup
```

```console runnable
$ psql -w -X -d learner -tAc "select enumvals from pg_settings where name = 'wal_sync_method'"
{fsync,fdatasync,open_sync,open_datasync}
```

The fifth, `fsync_writethrough`, is `n/a` on every Linux machine because the call behind it does not exist there. The setting is `sighup`, so changing it needs a configuration reload and not a restart, and the value here is the one the server starts with. The module on [[durability-and-recovery]] is where that choice belongs; this program is how you make it with a number rather than a guess.

## Reading the five sections

The first section syncs one eight kilobyte write, which is the shape of a small transaction commit.

```console runnable
$ sed -n '4,10p' fsync.out | sed -E 's/ +[0-9]+\.[0-9]+ ops\/sec +[0-9]+ usecs\/op/  <the rate and the time>/'
Compare file sync methods using one 8kB write:
(in "wal_sync_method" preference order, except fdatasync is Linux's default)
        open_datasync  <the rate and the time>
        fdatasync  <the rate and the time>
        fsync  <the rate and the time>
        fsync_writethrough                              n/a
        open_sync  <the rate and the time>
```

The second does the same with two writes before the sync, which is the shape of a commit that touched two pages, and the interesting thing about it on most storage is that the ordering of the methods changes. The third compares one sixteen kilobyte write against two eights, four fours, eight twos and sixteen ones, all synced, which is the cost of the same amount of data in smaller pieces.

```console runnable
$ sed -n '18,25p' fsync.out | sed -E 's/ +[0-9]+\.[0-9]+ ops\/sec +[0-9]+ usecs\/op/  <the rate and the time>/'
        open_sync  <the rate and the time>

Compare open_sync with different write sizes:
(This is designed to compare the cost of writing 16kB in different write
open_sync sizes.)
         1 * 16kB open_sync write  <the rate and the time>
         2 *  8kB open_sync writes  <the rate and the time>
         4 *  4kB open_sync writes  <the rate and the time>
```

The last two sections are a correctness test and a ceiling. The correctness test writes with one file descriptor and syncs with another, and if the two rates are similar then the kernel honoured the second descriptor's sync, which is an assumption the server makes. The ceiling is the same eight kilobyte write with no sync at all.

```console runnable
$ tail -5 fsync.out | sed -E 's/ +[0-9]+\.[0-9]+ ops\/sec +[0-9]+ usecs\/op/  <the rate and the time>/'
        write, fsync, close  <the rate and the time>
        write, close, fsync  <the rate and the time>

Non-sync'ed 8kB writes:
        write  <the rate and the time>
```

That last line is the one to remember. The rate with no sync is two orders of magnitude above every rate above it. The whole distance between that number and the ones above it is what durability costs, and the program exists so that you know the size of it on your own disk before somebody asks you to turn `fsync` off.

## The file it writes and when it refuses

The file it writes is called `pg_test_fsync.out` and it goes in the current directory, and by the time the program has finished it has removed it again.

```console runnable
$ /bin/ls pg_test_fsync.out 2>&1
ls: cannot access 'pg_test_fsync.out': No such file or directory
```

A different path is the `-f` option, and the point of it is that the measurement is only about the filesystem the file is on, so to learn anything about where the write ahead log will live you have to name a path on that filesystem.

```console runnable
$ pg_test_fsync -s 1 -f /home/learner/disc/ep1/fsync.tmp > /dev/null 2>&1; echo "exit $?"; /bin/ls fsync.tmp 2>&1
exit 0
ls: cannot access 'fsync.tmp': No such file or directory
```

A path that cannot be opened is an error, and the two header lines arrive before it because the program prints them before it opens anything.

```console runnable
$ pg_test_fsync -f /no/such/dir/x 2>&1; echo "exit $?"
5 seconds per test
O_DIRECT supported on this platform for open_datasync and open_sync.
pg_test_fsync: error: could not open output file: No such file or directory
exit 1
```

A duration of zero is refused with the whole range.

```console runnable
$ pg_test_fsync -s 0 2>&1; echo "exit $?"
pg_test_fsync: error: --secs-per-test must be in range 1..4294967295
exit 1
```

## What the clock costs

The other measuring program reads the clock in a tight loop for as long as you say and reports what one reading costs.

```console runnable
$ pg_test_timing -d 1 > timing.out 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ head -4 timing.out | sed -E 's/[0-9]+\.[0-9]+ ns/<the loop time>/'
Testing timing overhead for 1 second.
Per loop time including overhead: <the loop time>
Histogram of timing durations:
  < us   % of total      count
```

The histogram that follows is one line per power of two microseconds, and the first five boundaries are the only part of it that is the same every run.

```console runnable
$ sed -n '5,9p' timing.out | awk '{print $1}' | tr '\n' ' '
1 2 4 8 16 
```

What matters is the shape rather than the rows. On this machine almost every reading landed in the first bucket, under one microsecond.

```console runnable
$ awk 'NR == 5 {printf "first bucket over ninety per cent: %d\n", ($2 > 90)}' timing.out
first bucket over ninety per cent: 1
```

```console runnable
$ awk 'NR > 4 {n++; s += $3} END {printf "buckets: more than five: %d\ncalls: more than a million: %d\n", (n > 5), (s > 1000000)}' timing.out
buckets: more than five: 1
calls: more than a million: 1
```

## Why that number matters

A reading that costs tens of nanoseconds comes from a clock the kernel can read without leaving user space. The file that says which one it chose is where you check.

```console runnable
$ cat /sys/devices/system/clocksource/clocksource0/current_clocksource
arch_sys_counter
```

```console runnable
$ cat /sys/devices/system/clocksource/clocksource0/available_clocksource
arch_sys_counter 
```

On a machine where that file says something else, a clock reading can cost a microsecond or more, and the number this program prints goes up by two orders of magnitude. That is not an abstract concern. `explain (analyze on)` reads the clock twice for every node for every loop, so a plan with a nested loop over a hundred thousand rows reads it two hundred thousand times, and on a slow clock the measurement becomes most of the query. That is the whole reason the `timing off` option exists, and the reason the setting that times every block read is off by default.

```console runnable
$ pg_test_timing -d 0 2>&1; echo "exit $?"
pg_test_timing: --duration must be in range 1..4294967295
exit 1
```

```console runnable
$ psql -w -X -d learner -tAc "select name, setting, context from pg_settings where name in ('track_io_timing', 'track_functions') order by name"
track_functions|none|superuser
track_io_timing|off|superuser
```

Run this program before you turn either of them on. It is the only way to know whether the instrument you are about to use will disturb the thing you are measuring.

## An archive to clean

The third program needs no server either, and what it works on is a directory of files the server put there. A real archive is filled by the command in the archive setting; here eleven files with the right names will do, since the program reads nothing but their names.

```console runnable
$ mkdir -p arch && for N in 1 2 3 4 5 6 7 8; do printf 'x' > arch/00000001000000000000000$N; done && printf 'x' > arch/000000010000000000000003.00000028.backup && printf 'x' > arch/000000010000000000000006.00000028.backup && printf 'x' > arch/00000002.history && /bin/ls arch
000000010000000000000001
000000010000000000000002
000000010000000000000003
000000010000000000000003.00000028.backup
000000010000000000000004
000000010000000000000005
000000010000000000000006
000000010000000000000006.00000028.backup
000000010000000000000007
000000010000000000000008
00000002.history
```

```console runnable
$ /bin/ls arch | wc -l
11
```

Eight of them are segments, two are backup history files, and one is a timeline history file. The program takes a directory and the oldest file you want to keep, and with `-n` it tells you what it would remove without removing it. Its own output is in directory order rather than sorted, so it is worth sorting.

```console runnable
$ pg_archivecleanup -n arch 000000010000000000000005 | sort
arch/000000010000000000000001
arch/000000010000000000000002
arch/000000010000000000000003
arch/000000010000000000000004
```

The reasoning is one line with `-d`.

```console runnable
$ pg_archivecleanup -d -n arch 000000010000000000000005 2>&1 | grep keeping
pg_archivecleanup: keeping WAL file "arch/000000010000000000000005" and later
```

```console runnable
$ pg_archivecleanup -d -n arch 000000010000000000000005 2>&1 | grep 'would be removed' | sort
pg_archivecleanup: file "arch/000000010000000000000001" would be removed
pg_archivecleanup: file "arch/000000010000000000000002" would be removed
pg_archivecleanup: file "arch/000000010000000000000003" would be removed
pg_archivecleanup: file "arch/000000010000000000000004" would be removed
```

## The backup history file

A backup history file is not a segment. It records where a base backup started and ended, and the program leaves it alone unless you ask.

```console runnable
$ pg_archivecleanup -b -n arch 000000010000000000000005 | sort
arch/000000010000000000000001
arch/000000010000000000000002
arch/000000010000000000000003
arch/000000010000000000000003.00000028.backup
arch/000000010000000000000004
```

Without `-n` the program says nothing at all and the directory is the answer.

```console runnable
$ pg_archivecleanup arch 000000010000000000000005; echo "exit $?"
exit 0
```

```console runnable
$ /bin/ls arch
000000010000000000000003.00000028.backup
000000010000000000000005
000000010000000000000006
000000010000000000000006.00000028.backup
000000010000000000000007
000000010000000000000008
00000002.history
```

Asked again with the flag that includes history files, the one belonging to the segment older than the cutoff goes too.

```console runnable
$ pg_archivecleanup -b arch 000000010000000000000005; echo "exit $?"
exit 0
```

```console runnable
$ /bin/ls arch
000000010000000000000005
000000010000000000000006
000000010000000000000006.00000028.backup
000000010000000000000007
000000010000000000000008
00000002.history
```

The timeline history file, the one whose name is a timeline number and nothing else, is never removed by any combination of options. It is tiny, there is one per timeline switch, and recovery needs them.

```console runnable
$ pg_archivecleanup -n arch 000000010000000000000008 | sort
arch/000000010000000000000005
arch/000000010000000000000006
arch/000000010000000000000007
```

## Three refusals

A missing second argument is a usage error with exit status two.

```console runnable
$ pg_archivecleanup arch 2>&1; echo "exit $?"
pg_archivecleanup: error: must specify oldest kept WAL file
pg_archivecleanup: hint: Try "pg_archivecleanup --help" for more information.
exit 2
```

A directory that does not exist is the same status, which matters because this program is usually run by a server rather than by you, and a status of two in the log is how you find out the path in the configuration was wrong.

```console runnable
$ pg_archivecleanup nosuch 000000010000000000000005 2>&1; echo "exit $?"
pg_archivecleanup: error: archive location "nosuch" does not exist
exit 2
```

A second argument that is not a WAL file name is refused without looking in the directory at all.

```console runnable
$ pg_archivecleanup arch notawalfile 2>&1; echo "exit $?"
pg_archivecleanup: error: invalid file name argument
pg_archivecleanup: hint: Try "pg_archivecleanup --help" for more information.
exit 2
```

## The command a standby runs

The help text ends with the arrangement the program was written for.

```console runnable
$ pg_archivecleanup --help | sed -n '17,24p'
  archive_cleanup_command = 'pg_archivecleanup [OPTION]... ARCHIVELOCATION %r'
e.g.
  archive_cleanup_command = 'pg_archivecleanup /mnt/server/archiverdir %r'

Or for use as a standalone archive cleaner:
e.g.
  pg_archivecleanup /mnt/server/archiverdir 000000010000000000000010.00000020.backup
```

A standby applying the log knows which segment it has got to, and substitutes that name for the placeholder. So the standby cleans its own archive as it goes, and nobody has to run anything. The setting is `sighup` like the others, and on this server it is empty and archiving is off, which is the normal state for a database that is not part of a backup arrangement. The module on [[backup-and-restore]] is where the other half of this lives.

```console runnable
$ psql -w -X -d learner -tAc "select name, setting, context from pg_settings where name in ('archive_mode', 'archive_cleanup_command', 'restore_command') order by name"
archive_cleanup_command||sighup
archive_mode|off|postmaster
restore_command||sighup
```

## Which file is which table

The fourth program is the first one that opens a connection. The question it answers is the one you have when you are looking at a directory listing of the data directory and one file is enormous.

Something to look at first.

```console runnable
$ psql -w -X -q -d learner -c "create table ep_t (id int primary key, body text)" -c "insert into ep_t select i, repeat(chr(120), 100) from generate_series(1, 5000) i" -c "create index ep_t_body on ep_t (body)" -c "analyze ep_t"
```

The default output is a two column table with a heading.

```console runnable
$ oid2name -d learner -t ep_t | sed -E 's/^ *[0-9]+/<the filenode>/'
From database "learner":
  Filenode  Table Name
----------------------
<the filenode>        ep_t
```

The number is a filenode and the heading says so. It is masked here because it is different every time the table is created, which is the first thing to know about it.

```console runnable
$ oid2name -d learner -t ep_t -q | awk '{print $2}'
ep_t
```

```console runnable
$ oid2name -d learner -t ep_t -q | awk '{print NF}'
2
```

The extended form adds three more columns, and the second number is the one that makes the first one interesting.

```console runnable
$ oid2name -d learner -t ep_t -x -q | sed -E 's/^ *[0-9]+ +([a-z_]+) +[0-9]+/<the filenode> \1 <the oid>/'
<the filenode> ep_t <the oid>  public  pg_default
```

A filenode and an OID, side by side, for the same table. Before anything has happened to the table they are the same number, which is why the program can be used carelessly for a long time without anybody noticing the difference.

```console runnable
$ test "$(oid2name -d learner -t ep_t -q | awk '{print $1}')" = "$(psql -w -X -d learner -tAc 'select pg_relation_filenode(chr(101) || chr(112) || chr(95) || chr(116))')" && echo "the number oid2name printed is the filenode"
the number oid2name printed is the filenode
```

## More than one at a time

The table argument is a pattern rather than a name, so the percent sign does what it does in a `like` comparison.

```console runnable
$ oid2name -d learner -t 'ep_%' -q | awk '{print $2}' | sort | tr '\n' ' '
ep_t ep_t_body ep_t_pkey 
```

The tablespace listing is a different question with the same shape, and the two OIDs in it are fixed numbers that are the same on every PostgreSQL installation that has ever existed.

```console runnable
$ oid2name -d learner -s
All tablespaces:
   Oid  Tablespace Name
-----------------------
  1663       pg_default
  1664        pg_global
```

With no database named at all the program lists the databases instead, which is what you need when the file you are looking at is a directory rather than a file, because the directories under `base` are named after database OIDs.

```console runnable
$ oid2name | sed -E 's/^ *[0-9]+/<the oid>/'
All databases:
    Oid  Database Name  Tablespace
----------------------------------
<the oid>        learner  pg_default
<the oid>       postgres  pg_default
<the oid>      template0  pg_default
<the oid>      template1  pg_default
```

```console runnable
$ oid2name -d learner -q | awk '{print $2}' | sort | tr '\n' ' '
ep_t 
```

## A filenode is not an OID

Here are the two numbers compared directly.

```console runnable
$ psql -w -X -d learner -tAc "select pg_relation_filenode(chr(101) || chr(112) || chr(95) || chr(116)) = (chr(101) || chr(112) || chr(95) || chr(116))::regclass::oid as filenode_is_the_oid"
t
```

And here is the path the server would use for the file, which is the directory name from the listing above and the filenode.

```console runnable
$ test "$(psql -w -X -d learner -tAc 'select pg_relation_filepath(chr(101) || chr(112) || chr(95) || chr(116))')" = "base/$(psql -w -X -d learner -tAc 'select oid from pg_database where datname = current_database()')/$(psql -w -X -d learner -tAc 'select pg_relation_filenode(chr(101) || chr(112) || chr(95) || chr(116))')" && echo "the path is base, the database oid and the filenode"
the path is base, the database oid and the filenode
```

```console runnable
$ sudo /bin/ls /var/lib/postgresql/18/main/base | sort | tr '\n' ' '
1 16385 4 5 
```

Now rewrite the table. A `vacuum full` does not move rows about inside the existing file; it writes a whole new file and swaps it in, which is why it needs as much free space as the table is big. The module on [[large-tables]] is where that cost belongs.

```console runnable
$ psql -w -X -q -d learner -c "vacuum full ep_t"
```

```console runnable
$ psql -w -X -d learner -tAc "select pg_relation_filenode(chr(101) || chr(112) || chr(95) || chr(116)) = (chr(101) || chr(112) || chr(95) || chr(116))::regclass::oid as filenode_is_the_oid"
f
```

The OID did not move, because the OID is the catalogue's name for the table and nothing about a rewrite changes which table it is. The filenode did move, because the filenode is the name of the file. The program follows the move without being told.

```console runnable
$ test "$(oid2name -d learner -t ep_t -q | awk '{print $1}')" = "$(psql -w -X -d learner -tAc 'select pg_relation_filenode(chr(101) || chr(112) || chr(95) || chr(116))')" && echo "oid2name is reading the new file"
oid2name is reading the new file
```

Both lookups work in both directions, and you have to know which number you are holding.

```console runnable
$ F=$(psql -w -X -d learner -tAc "select pg_relation_filenode(chr(101) || chr(112) || chr(95) || chr(116))"); oid2name -d learner -f $F -q | awk '{print $2}'
ep_t
```

```console runnable
$ O=$(psql -w -X -d learner -tAc "select (chr(101) || chr(112) || chr(95) || chr(116))::regclass::oid"); oid2name -d learner -o $O -q | awk '{print $2}'
ep_t
```

The one in a directory listing is always a filenode, which is the fact the module on [[physical-storage]] is built on. Every `reindex`, every `vacuum full`, every `alter table` that changes a column type, and every `cluster` gives the relation a new one, so a note saying which file was the big one is worth nothing a week later. That is what this program is for and it is the whole of what it is for.

## What the listing leaves out

With no table argument the program lists the tables, and only the tables.

```console runnable
$ oid2name -d learner -q | awk '{print $2}' | sort | tr '\n' ' '
ep_t 
```

```console runnable
$ oid2name -d learner -i -q | awk '{print $2}' | sort | tr '\n' ' '
ep_t ep_t_body ep_t_pkey 
```

```console runnable
$ oid2name -d learner -q | wc -l; oid2name -d learner -i -q | wc -l
1
3
```

The system objects are the rest of the catalogue, and there are a great many of them, which is why they are not in the default listing.

```console runnable
$ printf 'system objects add more than a hundred: %d\n' "$(test "$(oid2name -d learner -S -q | wc -l)" -gt 100 && echo 1 || echo 0)"
system objects add more than a hundred: 1
```

A system table asked for by name is found without that flag, because the flag only affects the unfiltered listing.

```console runnable
$ oid2name -d learner -t pg_class -q | awk '{print $1, $2}'
1259 pg_class
```

## Three ways to find nothing

A table that does not exist prints nothing and exits zero.

```console runnable
$ oid2name -d learner -t nosuch -q; echo "exit $?"
exit 0
```

A filenode that does not exist is the same.

```console runnable
$ oid2name -d learner -f 999999 -q; echo "exit $?"
exit 0
```

So this program cannot be used in a script that needs to know whether the thing was there, unless the script counts the lines. The one thing that is an error is the connection.

```console runnable
$ oid2name -d nosuchdb -t ep_t -q 2>&1 | sed -E 's/socket "[^"]*"/socket <the socket>/'; oid2name -d nosuchdb -t ep_t -q > /dev/null 2>&1; echo "exit $?"
oid2name: error: connection to server on socket <the socket> failed: FATAL:  database "nosuchdb" does not exist
exit 1
```

## Large objects nobody references

The last program is about a kind of value the course has mostly left alone. A large object is not a column; it lives in a catalogue of its own, and what goes in your column is the number that identifies it. Here are six of them, with a table holding all six numbers.

```console runnable
$ psql -w -X -q -d learner -c "create table ep_doc (id int primary key, body oid)" -c "insert into ep_doc select i, lo_from_bytea(0, (chr(120) || repeat(chr(97), 20))::bytea) from generate_series(1, 6) i"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as large_objects from pg_largeobject_metadata"
6
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as referenced from ep_doc"
6
```

The column is the ordinary `oid` type, and that is the only thing marking it as a reference to anything.

```console runnable
$ psql -w -X -d learner -tAc "select a.attname, t.typname from pg_attribute a join pg_type t on t.oid = a.atttypid where a.attrelid = (chr(101) || chr(112) || chr(95) || chr(100) || chr(111) || chr(99))::regclass and a.attnum > 0 order by a.attnum"
id|int4
body|oid
```

Now delete two of the rows.

```console runnable
$ psql -w -X -q -d learner -c "delete from ep_doc where id > 4"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_largeobject_metadata"
6
```

The objects are still there. There is no foreign key from an `oid` column to the large object catalogue, no trigger, and nothing in the server that will ever notice. A `delete` has leaked two objects, and the only reason this does not fill the disk in an afternoon is that most applications never delete anything.

## The test run and the real one

The program's job is to find them. It connects, works out which columns could hold a reference, reads every value in them, and removes every object whose number does not appear.

```console runnable
$ vacuumlo -n -v learner 2>&1 | sed -E 's/Removing lo +[0-9]+/Removing lo <the object>/g'
Connected to database "learner"
Test run: no large objects will be removed!
Checking body in public.ep_doc

Removing lo <the object>   
Removing lo <the object>   
Would remove 2 large objects from database "learner".
```

The second line is the one to read first: it says the run is a test. The third line names the column it looked at, which is the whole of what it checked. Without the verbose flag the output is the same because the removal lines come out either way.

```console runnable
$ vacuumlo -n learner 2>&1 | sed -E 's/Removing lo +[0-9]+/Removing lo <the object>/g'
Connected to database "learner"
Test run: no large objects will be removed!
Checking body in public.ep_doc

Removing lo <the object>   
Removing lo <the object>   
Would remove 2 large objects from database "learner".
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_largeobject_metadata"
6
```

Without the test flag it does the removal.

```console runnable
$ vacuumlo -v learner 2>&1 | sed -E 's/Removing lo +[0-9]+/Removing lo <the object>/g'
Connected to database "learner"
Checking body in public.ep_doc

Removing lo <the object>   
Removing lo <the object>   
Successfully removed 2 large objects from database "learner".
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_largeobject_metadata"
4
```

Run again it finds nothing, which is what a clean database looks like.

```console runnable
$ vacuumlo -v learner 2>&1
Connected to database "learner"
Checking body in public.ep_doc

Successfully removed 0 large objects from database "learner".
```

The commit batch option changes nothing visible. It exists because the removal of a hundred thousand objects in one transaction is a long transaction, and a long transaction on a busy server holds back the cleanup of everything else.

```console runnable
$ vacuumlo -v -l 1 learner 2>&1
Connected to database "learner"
Checking body in public.ep_doc

Successfully removed 0 large objects from database "learner".
```

## The column type is the whole contract

Here is the trap. Put the same numbers in a column of a different type.

```console runnable
$ psql -w -X -q -d learner -c "create table ep_int (id int primary key, body bigint)" -c "insert into ep_int select id, body from ep_doc"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from ep_int"
4
```

```console runnable
$ psql -w -X -q -d learner -c "drop table ep_doc"
```

The table that held them as `oid` is gone, so every remaining object is unreferenced as far as the program is concerned.

```console runnable
$ vacuumlo -v learner 2>&1 | sed -E 's/Removing lo +[0-9]+/Removing lo <the object>/g'
Connected to database "learner"

Removing lo <the object>   
Removing lo <the object>   
Removing lo <the object>   
Removing lo <the object>   
Successfully removed 4 large objects from database "learner".
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as large_objects from pg_largeobject_metadata"
0
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as rows_still_there from ep_int"
4
```

The four numbers are still sitting in the integer column and the objects they named are gone. The program considered only columns whose type is `oid`, which is the documented contract, and a column of the wrong type is invisible to it. The same arithmetic runs the other way too, and worse: a column of type `oid` holding numbers that are not large object references at all, which is a thing an older application might well do, protects whatever objects those numbers happen to collide with.

A database name is required, since there is nothing sensible to default to.

```console runnable
$ vacuumlo 2>&1; echo "exit $?"
vacuumlo: error: missing required argument: database name
vacuumlo: hint: Try "vacuumlo --help" for more information.
exit 1
```

```console runnable
$ vacuumlo -v nosuchdb 2>&1 | sed -E 's/socket "[^"]*"/socket <the socket>/'
vacuumlo: error: connection to server on socket <the socket> failed: FATAL:  database "nosuchdb" does not exist
```

## The same questions in MySQL

Five programs, five questions, and the answers here are different in a consistent way.

The sync cost is a setting with no measuring program behind it. The method is chosen by name, the durability level by a number, and nothing in the distribution will tell you what either costs on your disk.

```console runnable
$ mysql learner -e "show variables like 'innodb_flush_method'; show variables like 'innodb_flush_log_at_trx_commit'; show variables like 'innodb_flush_log_at_timeout'"
Variable_name	Value
innodb_flush_method	O_DIRECT
Variable_name	Value
innodb_flush_log_at_trx_commit	1
Variable_name	Value
innodb_flush_log_at_timeout	1
```

There are two dozen programs with the client in their name and one that is not.

```console runnable
$ /bin/ls /usr/bin | grep -c '^mysql\|^ibd2sdi\|^myisam\|^my_print'
24
```

```console runnable
$ mysqlslap --version; ibd2sdi --version
mysqlslap  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
ibd2sdi  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
```

What the first of those does is generate query load, which is a different measurement entirely: it tells you how many of your statements the server can run, not what one sync costs. There is no equivalent of the clock measurement either, and the instrumentation that would do it is off on this server.

```console runnable
$ mysql learner -e "show variables like 'performance_schema'"
Variable_name	Value
performance_schema	OFF
```

```console runnable
$ mysql learner -e "select count(*) as instruments from performance_schema.setup_instruments where name like 'wait/io/file/innodb%'"
instruments
0
```

Cleaning an archive of logs is a server setting rather than a program. The binary log is the file the server writes for itself, and it expires its own files after a month without anybody running anything.

```console runnable
$ mysql learner -e "show variables like 'log_bin'; show variables like 'binlog_expire_logs_seconds'; show variables like 'binlog_expire_logs_auto_purge'"
Variable_name	Value
log_bin	ON
Variable_name	Value
binlog_expire_logs_seconds	2592000
Variable_name	Value
binlog_expire_logs_auto_purge	ON
```

```console runnable
$ mysql learner -e "show binary logs" | wc -l
3
```

Mapping a file to a table is answered by a naming convention rather than a lookup, since each table gets a file named after it in a directory named after the database.

```console runnable
$ mysql learner -e "drop table if exists ep_m_t; create table ep_m_t (id int primary key, body varchar(100)) engine=innodb; insert into ep_m_t values (1, 'a'), (2, 'b')"
```

```console runnable
$ mysql learner -e "select @@datadir as datadir"
datadir
/var/lib/mysql/
```

```console runnable
$ mysql learner -e "select name, space_type, state, row_format, page_size from information_schema.innodb_tablespaces where name = 'learner/ep_m_t'"
name	space_type	state	row_format	page_size
learner/ep_m_t	Single	normal	Dynamic	16384
```

```console runnable
$ sudo stat -c '%a %U:%G %n' /var/lib/mysql/learner/ep_m_t.ibd
640 mysql:mysql /var/lib/mysql/learner/ep_m_t.ibd
```

The one program here that reads a tablespace file with no server running tells you what is inside it rather than which table it belongs to, which is the opposite direction from the Postgres one. Asked about a file the server has only just created, it fails, because the dictionary pages have not been written out yet.

```console runnable
$ sudo ibd2sdi /var/lib/mysql/learner/ep_m_t.ibd 2>&1
[WARNING] ibd2sdi: Unexpected SDI version. Expected: 1 Got: 0.
[ERROR] ibd2sdi: Couldn't find valid root page number.
[ERROR] ibd2sdi: SDI doesn't exist for this tablespace or the SDI root page numbers couldn't be determined.
```

A flush for export writes them.

```console runnable
$ mysql learner -e "flush tables ep_m_t for export; unlock tables"
```

```console runnable
$ sudo ibd2sdi /var/lib/mysql/learner/ep_m_t.ibd 2>&1 | sed -n '1,20p' | sed -E 's/"id": [0-9]+/"id": <the object>/; s/: 202[0-9]+,/: <a timestamp>,/'
["ibd2sdi"
,
{
	"type": 1,
	"id": <the object>,
	"object":
		{
    "mysqld_version_id": 80411,
    "dd_version": 80300,
    "sdi_version": 80019,
    "dd_object_type": "Table",
    "dd_object": {
        "name": "ep_m_t",
        "mysql_version_id": 80411,
        "created": <a timestamp>,
        "last_altered": <a timestamp>,
        "hidden": 1,
        "options": "avg_row_length=0;encrypt_type=N;key_block_size=0;keys_disabled=0;pack_record=1;stats_auto_recalc=0;stats_sample_pages=0;",
        "columns": [
            {
```

```console runnable
$ sudo ibd2sdi /var/lib/mysql/learner/ep_m_t.ibd 2>&1 | grep '"name"' | sed 's/^ *//'
"name": "ep_m_t",
"name": "id",
"name": "body",
"name": "DB_TRX_ID",
"name": "DB_ROLL_PTR",
"name": "PRIMARY",
"name": "learner/ep_m_t",
```

So the file carries its own description, including the names of the two hidden columns the engine adds, which means the mapping question answers itself and no program is needed for it. And there is nothing at all to clean up after a deleted row, because a large value here is a column value and goes when the row goes.

## The same questions in SQLite

There is no server, so three of the five questions do not arise. What remains is a header to read and a file to measure.

```console runnable
$ sqlite3 ep.db "create table t (a int primary key, b text)" "insert into t select value, replace(hex(zeroblob(25)), char(48), char(97)) from generate_series(1, 400)" "create index t_b on t (b)" "select count(*) from t"
400
```

The header is read by a dot command with no query behind it, which is the nearest thing in the whole engine to a program that works on a file.

```console runnable
$ sqlite3 ep.db ".dbinfo" | sed -n '1,8p'
database page size:  4096
write format:        1
read format:         1
reserved bytes:      0
file change counter: 3
database page count: 16
freelist page count: 0
schema cookie:       2
```

```console runnable
$ sqlite3 ep.db ".dbinfo" | sed -n '17,22p'
number of tables:    1
number of indexes:   2
number of triggers:  0
number of views:     0
schema size:         67
data version         1
```

```console runnable
$ sqlite3 ep.db ".dbinfo" | wc -l
22
```

The same numbers are available as pragmas, along with the two settings that are the durability choice.

```console runnable
$ sqlite3 ep.db "pragma page_size" "pragma page_count" "pragma freelist_count" "pragma journal_mode" "pragma synchronous"
4096
16
0
delete
2
```

A delete frees pages inside the file without making the file smaller, which is the same thing a Postgres `delete` does and the reason both engines have a command to rewrite.

```console runnable
$ sqlite3 ep.db "delete from t where a > 100" "pragma page_count" "pragma freelist_count"
16
8
```

```console runnable
$ sqlite3 ep.db "vacuum" "pragma page_count" "pragma freelist_count"
8
0
```

Timing is a dot command rather than a program, and because its output is written at a different moment from the query's it has to go in a script rather than on the command line.

```console runnable
$ printf '.timer on\nselect count(*) from t;\n' > t.sql && sqlite3 ep.db < t.sql | sed -E 's/real [0-9]+\.[0-9]+ user [0-9]+\.[0-9]+ sys [0-9]+\.[0-9]+/<three times>/'
100
Run Time: <three times>
```

Checking the file is a pragma, and it reads the pages rather than the header.

```console runnable
$ sqlite3 ep.db "pragma integrity_check"
ok
```

And the analyzer program that would report the space each table takes is not in this build, which leaves the pragmas above as the whole toolbox.

```console runnable
$ /usr/bin/which sqlite3_analyzer sqldiff; echo "exit $?"
exit 1
```

## Clearing up

```console runnable
$ psql -w -X -q -d learner -c "drop table ep_t" -c "drop table ep_int"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as extensions from pg_extension; select count(*) as relations from pg_class where relnamespace = 2200::oid and relkind in (chr(114), chr(105)); select count(*) as large_objects from pg_largeobject_metadata"
1
0
0
```

```console runnable
$ mysql learner -e "drop table ep_m_t"
```

```console runnable
$ mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'"
n
0
```

```console runnable
$ rm -f ep.db t.sql fsync.out timing.out; rm -rf arch; /bin/ls arch 2>&1; /bin/ls ep.db 2>&1
ls: cannot access 'arch': No such file or directory
ls: cannot access 'ep.db': No such file or directory
```

## What to remember

A program with a `dbname` option in its help needs a server; one without it works on files. That single line divides the five programs in this lesson into the three you can run before `initdb` and the two you cannot.

The rates `pg_test_fsync` prints belong to the afternoon you ran it. The names in the first column do not: four of them are the four values `wal_sync_method` takes, and the program exists so that you choose between them with a number instead of a guess.

The last line of a `pg_test_fsync` run is the rate with no sync at all, two orders of magnitude above everything above it. That distance is the price of durability on your disk, and knowing it is what lets you refuse to turn `fsync` off.

`pg_test_timing` answers whether a measurement can afford to measure itself. On a clock the kernel reads in user space a reading costs tens of nanoseconds and `explain (analyze on)` is almost free; on a slower clock the two readings per node per loop become most of the query, which is why `timing off` exists.

`pg_archivecleanup` reads file names and nothing else. It removes segments older than the one you name, leaves backup history files unless you pass `-b`, and never touches a timeline history file.

The program was written to be run by a standby through `archive_cleanup_command`, with the placeholder standing for the segment that standby has reached. Running it by hand is the other, documented use, and an exit status of two means the path was wrong.

A filenode is the name of a file and an OID is the catalogue's name for a table. They start out equal, and every rewrite makes them different. Any number in a directory listing under `base` is a filenode, which is why a note about which file was the big one is worthless a week later.

`oid2name` prints nothing and exits zero for a table that does not exist, a filenode that does not exist, and a pattern that matches nothing. Only the connection failing is an error.

`vacuumlo` looks at columns whose type is `oid` and removes every large object whose number it did not find in one. A column of another type holding the same numbers protects nothing, and a column of type `oid` holding numbers that are not references protects whatever they collide with.
```quiz
id: q-ep-connection
question: "You are handed a program from the PostgreSQL install directory and told to run it on a machine where no cluster has been created yet. What in its help text tells you whether that will work?"
options:
  - text: Whether the help lists a dbname option, which is the sign that the program is going to open a connection and ask the catalogue something
    correct: true
    explain: "Of the five in this lesson, pg_test_fsync and pg_test_timing print a single usage line with no options beyond their own, and pg_archivecleanup has none either. oid2name and vacuumlo both carry a Connection options block with dbname, host, port and username in it. That block is the whole division: the three without it work on files and can run before initdb, the two with it cannot run at all until there is a server to talk to."
  - text: Whether the program name begins with pg_, since the pg_ prefix is reserved for programs that talk to a server
    why: "The prefix is a naming convention and nothing more. pg_test_fsync begins with it and needs no server; oid2name and vacuumlo do not begin with it and both need one."
  - text: Whether dpkg reports it as part of the server package rather than a contrib package
    why: "On this install every one of the five reports postgresql-18, so the package tells you nothing about them. Three come from the server's own source tree and two from contrib, and that distinction does not line up with which ones need a connection either."
  - text: Whether the program is reached through the versioned directory or through the cluster wrapper
    why: "That is a Debian packaging detail about which version of the program you get on a machine with several clusters installed. It says nothing about whether the program will connect to anything."
```
```quiz
id: q-ep-fsync-names
question: "A pg_test_fsync run prints five method names in its first column and a rate beside four of them. What are those names?"
options:
  - text: Four of them are the four values the wal_sync_method setting accepts, and the fifth is a method that does not exist on Linux
    correct: true
    explain: "The setting's enumvals are fsync, fdatasync, open_sync and open_datasync, and those four are exactly the names with rates beside them. fsync_writethrough prints n/a because the call behind it is not a Linux call. That correspondence is the point of the program: it measures each of the choices you are actually allowed to make and leaves you to set the fastest one, with a reload rather than a restart since the setting is sighup."
  - text: The five system calls the server uses to write the write ahead log, in the order it tries them
    why: "They are names of sync strategies rather than calls, and the server does not try them in order. It uses the one single method named in the setting. The order in the output is the preference order the documentation suggests, which is a different thing."
  - text: The five filesystems the program detected, with the sync rate each one managed
    why: "The program writes one file in one directory on one filesystem. Nothing in its output varies by filesystem, which is exactly why you have to point it at the path where the log will live with the -f option to learn anything useful."
  - text: Four methods that are safe on this storage and one that was found to be unsafe
    why: "The n/a is the method not existing on this platform, not a safety verdict. The one section that does test a correctness assumption is the one that writes with one descriptor and syncs with another, and it reports two rates rather than a verdict."
```
```quiz
id: q-ep-fsync-last
question: "The last section of a pg_test_fsync run reports non-synced eight kilobyte writes, two orders of magnitude faster than any rate above it. What is that number for?"
options:
  - text: It is the ceiling, so the distance between it and the synced rates is what durability costs on this disk
    correct: true
    explain: "Every rate above it is a write plus a sync. That last line is the same write with the sync left out, which is what the server would do with fsync off. The gap is the price of the guarantee, measured rather than assumed, and the reason to run the program before anybody proposes turning the setting off to make a benchmark look better."
  - text: It is the rate the server will achieve once the write ahead log is on a battery backed controller
    why: "A controller with a battery makes the synced rates approach the unsynced one, which is a reasonable thing to infer, but the last line is not a prediction about hardware you do not have. It is this machine's write rate with no sync, today."
  - text: It is a calibration run the program uses to normalise the rates in the sections above it
    why: "Nothing in the output is normalised. Every section reports its own measured rate, and the sections are independent of each other."
  - text: It is the rate the operating system page cache can absorb, which is unrelated to the database
    why: "It is a cache absorption rate in that sense, but it is far from unrelated. It is precisely what the database would run at if the durability guarantee were removed, which is what makes it the right thing to compare the other rates against."
```
```quiz
id: q-ep-timing
question: "pg_test_timing reports a per loop time of tens of nanoseconds on this machine. Why does that number decide anything?"
options:
  - text: Because explain with analyze reads the clock twice per node per loop, so a slow clock makes the measurement most of the query
    correct: true
    explain: "A nested loop over a hundred thousand rows means two hundred thousand clock readings. At tens of nanoseconds that is a few milliseconds and the timings can be trusted. On a clock that costs a microsecond it is a fifth of a second of pure instrument, which both inflates the total and distorts which node looks expensive. That is the whole reason the timing off option exists and the reason the setting that times every block read is off by default."
  - text: Because the server uses that clock to order transactions, so a slow clock limits the commit rate
    why: "Transaction ordering uses transaction ids and log positions, not the wall clock. The clock the program measures is the one used for timing measurements and for the now function, neither of which limits a commit rate."
  - text: Because the number is the resolution of the clock, so anything shorter cannot be measured at all
    why: "The per loop time is the cost of taking a reading, not the granularity of what comes back. The histogram that follows shows the distribution of observed durations, and on a good clock almost all of them land in the first bucket because the readings are both cheap and fine grained."
  - text: Because autovacuum uses it to decide how long it may run before yielding
    why: "The cost based delay autovacuum uses is counted in page accesses rather than measured in time, so the clock cost does not enter into it."
```
```quiz
id: q-ep-archive-history
question: "An archive directory holds eight WAL segments, two backup history files and one timeline history file. You run pg_archivecleanup with the fifth segment as the oldest to keep, with no options. What is left?"
options:
  - text: The fifth segment and later, both backup history files, and the timeline history file
    correct: true
    explain: "Four segments older than the cutoff go. A backup history file is left alone unless you pass -b, so both of them survive this run, and passing -b afterwards removes only the one belonging to a segment older than the cutoff. The timeline history file, whose name is a timeline number and nothing else, is removed by no combination of options at all: there is one per timeline switch, they are tiny, and recovery needs them."
  - text: The fifth segment and later and nothing else, since the cutoff applies to every file in the directory
    why: "The cutoff is compared against segment names. A backup history file has a segment name with a suffix on it and is treated as a separate class, and the timeline history file has no segment name in it at all."
  - text: Only the files newer than the cutoff, because the named file is itself removed as the boundary
    why: "The file you name is the oldest kept, and the debug output says so in as many words: it keeps that file and later. Naming the file you still need is the normal way to use the program."
  - text: Everything, since without -n the program only reports and does not remove
    why: "It is the other way around. -n is the dry run that reports and removes nothing; a run with no options is silent and the directory listing afterwards is the only evidence."
```
```quiz
id: q-ep-archive-standby
question: "The pg_archivecleanup help ends with a line showing the program in archive_cleanup_command with a percent r placeholder. What does that arrangement do?"
options:
  - text: A standby replaces the placeholder with the segment it has replayed up to and runs the program itself, so the archive is trimmed as recovery proceeds
    correct: true
    explain: "The server in recovery knows how far it has got, and that is exactly the oldest file it could still need. Substituting it into the command makes the cleanup self maintaining with nobody logged in. The setting is sighup, so it can be changed with a reload, and a non zero exit status in the server log is how you find out the path was wrong."
  - text: The primary replaces the placeholder with the current log position and cleans the archive after each successful archive command
    why: "The setting is applied by a server in recovery, which means a standby or a cluster replaying a restore. The primary's side of the arrangement is the archive command that puts files there in the first place."
  - text: The placeholder is expanded by the shell from an environment variable the server exports before running the command
    why: "There is no environment variable. The server does the substitution itself when it builds the command string, which is why the placeholder is a percent letter rather than a dollar name."
  - text: It schedules the program to run periodically, with the placeholder standing for the interval
    why: "Nothing here is scheduled. The command runs at each restart point during recovery, and the placeholder is a file name rather than a time."
```
```quiz
id: q-ep-filenode
question: "You note that the big file in a base directory is the one oid2name says is a particular table. A week later the number in that note matches nothing. What happened?"
options:
  - text: The number was a filenode, and a rewrite of the table gave it a new one while the catalogue OID stayed the same
    correct: true
    explain: "A filenode is the name of the file on disk; an OID is the catalogue's name for the table. They start out equal, which is why the difference goes unnoticed for a long time, and then a vacuum full, a reindex, a cluster or an alter that changes a column type writes a new file and swaps it in. Every number in a directory listing under base is a filenode, so a note of one is only good until the next rewrite."
  - text: The table was dropped and recreated, which is the only thing that changes the number
    why: "A drop and recreate would change it, but so does any rewrite of the existing table, and a rewrite leaves the OID alone while a recreate does not. That is the distinction the lesson turns on."
  - text: The database was dumped and restored, so every OID in it is new
    why: "A restore would renumber everything, but no restore is needed. A plain vacuum full on the one table is enough, and the OID would survive even that."
  - text: oid2name reports the OID rather than the filenode, and OIDs are reused after a wraparound
    why: "The default output column is headed Filenode and holds the filenode. The extended form shows both side by side, and the OID is the one that does not move."
```
```quiz
id: q-ep-oid2name-nothing
question: "A script runs oid2name with a table name to check whether that table exists. What does it get for a table that is not there?"
options:
  - text: No output and an exit status of zero, which is the same thing it gets for a filenode that does not exist
    correct: true
    explain: "The program treats the table argument as a pattern and prints a row per match, so no matches is an empty result rather than an error. A filenode that matches nothing behaves the same way. The only thing that makes it exit non zero is the connection failing, so a script that wants to know whether something was found has to count lines."
  - text: An error on standard error and an exit status of one, like every other program in this group
    why: "That is what a bad database name gives. A missing table is not an error at all, which is the trap: the two cases look completely different from a script's point of view."
  - text: A row with the name and an empty filenode column
    why: "There is no placeholder row. The output is simply empty, headings included when the quiet flag is set."
  - text: The whole table listing, since an unmatched pattern falls back to the default action
    why: "There is no fallback. An unmatched pattern matches nothing, and the default listing only happens when no table argument is given at all."
```
```quiz
id: q-ep-vacuumlo
question: "A table stores large object numbers in a bigint column. You run vacuumlo on the database. What happens?"
options:
  - text: It removes those objects, because it only reads columns whose type is oid and a bigint column is invisible to it
    correct: true
    explain: "The program works out which columns could hold a reference by looking at their type, reads every value in those columns, and removes every object whose number it did not see. A column of another type is never read, so the numbers in it protect nothing and the rows are left pointing at objects that no longer exist. The same arithmetic runs the other way: a column of type oid holding numbers that are not large object references protects whatever objects they collide with."
  - text: It leaves them alone, because it reads every integer column in every table and finds the numbers there
    why: "That would be an expensive and dangerous way to work, since any integer anywhere could collide with an object number. The documented contract is the oid type, and the verbose output names each column it decided to check."
  - text: It refuses to run, reporting that the database contains a column type it cannot interpret
    why: "There is nothing to refuse. The program has no way to know the bigint column was meant as a reference, and it reports only the columns it did check."
  - text: It removes the rows in the bigint column rather than the objects, since the objects are the authority
    why: "The program never writes to a user table. It unlinks large objects and nothing else, which is why the rows survive with numbers that now name nothing."
```

```task
id: p-ep-measure
title: "Five programs, and the two things they measure"
folder: /home/learner/lab/programs-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/programs-1
  cd /home/learner/lab/programs-1
  rm -f shelf.txt storage.txt clock.txt done.txt fsync.out timing.out pg_test_fsync.out
goal: |
  Read the five extra programs off the shelf, measure this machine's storage and its clock, and write four files in /home/learner/lab/programs-1. Nothing needs installing and nothing needs a server except the readings from pg_settings. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `shelf.txt` -- the count of programs in the install directory, then the version line of each of the five, then the package the first and the two contrib ones came from, then the whole help text of the two that print one line, then each of the five with the number of times a connection options heading appears in its help.
  2. `storage.txt` -- a one second sync measurement saved to a file, its line count, and the whole of it with the rates and times replaced by a fixed phrase, then the sync method setting with its boot value and context and the four values it accepts, then the count of lines in the measurement that say the method is not available, then the listing that shows the program removed its own file, then the error a path that cannot be opened gives with its exit status, then the error a duration of zero gives with its exit status.
  3. `clock.txt` -- a one second clock measurement saved to a file, its first four lines with the loop time replaced by a fixed phrase, then the first five histogram boundaries on one line, then whether the first bucket holds more than ninety per cent and whether there are more than five buckets and more than a million readings, then the clock source the kernel chose, then the error a duration of zero gives with its exit status, then the two tracking settings with their contexts.
  4. `done.txt` -- the count of measurement files left in the folder after you remove them, and the count of files you wrote.
hints:
  - 'The rates and times in a sync measurement are different every run, so save the run to a file and read it twice rather than running the program twice, and replace each rate with a phrase before writing it down.'
  - 'The sed pattern that masks a rate has to swallow the spaces in front of the number as well, because the number of spaces depends on how many digits the rate has.'
  - 'The histogram under the clock measurement has a different number of rows every run, so write down its boundaries and some comparisons rather than the rows themselves.'
  - 'Both programs refuse a duration of zero with the whole valid range in the message, and both exit one.'
solution: |
  cd /home/learner/lab/programs-1
  rm -f shelf.txt storage.txt clock.txt done.txt
  /bin/ls /usr/lib/postgresql/18/bin | wc -l >> shelf.txt
  pg_test_fsync --version >> shelf.txt
  pg_test_timing --version >> shelf.txt
  pg_archivecleanup --version >> shelf.txt
  oid2name --version >> shelf.txt
  vacuumlo --version >> shelf.txt
  dpkg -S /usr/lib/postgresql/18/bin/pg_test_fsync /usr/lib/postgresql/18/bin/oid2name /usr/lib/postgresql/18/bin/vacuumlo >> shelf.txt
  pg_test_fsync --help >> shelf.txt
  pg_test_timing --help >> shelf.txt
  for P in pg_test_fsync pg_test_timing pg_archivecleanup oid2name vacuumlo; do printf '%s %s\n' "$P" "$($P --help | grep -ci 'connection options')" >> shelf.txt; done
  pg_test_fsync -s 1 > fsync.out 2>&1
  wc -l < fsync.out >> storage.txt
  sed -E 's/ +[0-9]+\.[0-9]+ ops\/sec +[0-9]+ usecs\/op/  <the rate and the time>/' fsync.out >> storage.txt
  psql -w -X -d learner -tAc "select name, setting, boot_val, context from pg_settings where name = 'wal_sync_method'" >> storage.txt
  psql -w -X -d learner -tAc "select enumvals from pg_settings where name = 'wal_sync_method'" >> storage.txt
  grep -c 'n/a' fsync.out >> storage.txt
  /bin/ls pg_test_fsync.out >> storage.txt 2>&1
  pg_test_fsync -f /no/such/dir/x >> storage.txt 2>&1
  echo "exit $?" >> storage.txt
  pg_test_fsync -s 0 >> storage.txt 2>&1
  echo "exit $?" >> storage.txt
  pg_test_timing -d 1 > timing.out 2>&1
  head -4 timing.out | sed -E 's/[0-9]+\.[0-9]+ ns/<the loop time>/' >> clock.txt
  sed -n '5,9p' timing.out | awk '{print $1}' | tr '\n' ' ' >> clock.txt
  echo "" >> clock.txt
  awk 'NR == 5 {printf "first bucket over ninety per cent: %d\n", ($2 > 90)}' timing.out >> clock.txt
  awk 'NR > 4 {n++; s += $3} END {printf "buckets: more than five: %d\ncalls: more than a million: %d\n", (n > 5), (s > 1000000)}' timing.out >> clock.txt
  cat /sys/devices/system/clocksource/clocksource0/current_clocksource >> clock.txt
  pg_test_timing -d 0 >> clock.txt 2>&1
  echo "exit $?" >> clock.txt
  psql -w -X -d learner -tAc "select name, setting, context from pg_settings where name in ('track_io_timing', 'track_functions') order by name" >> clock.txt
  rm -f fsync.out timing.out
  printf 'left behind: %s\n' "$(/bin/ls | grep -c 'fsync.out\|timing.out\|pg_test_fsync.out')" >> done.txt
  printf 'files written: %s\n' "$(/bin/ls *.txt | wc -l)" >> done.txt
checks:
  - name: "five programs and what their help says"
    run: cd /home/learner/lab/programs-1 && test -s shelf.txt && cat shelf.txt
    expect: |
      38
      pg_test_fsync (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      pg_test_timing (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      pg_archivecleanup (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      oid2name (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      vacuumlo (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      postgresql-18: /usr/lib/postgresql/18/bin/pg_test_fsync
      postgresql-18: /usr/lib/postgresql/18/bin/oid2name
      postgresql-18: /usr/lib/postgresql/18/bin/vacuumlo
      Usage: pg_test_fsync [-f FILENAME] [-s SECS-PER-TEST]
      Usage: pg_test_timing [-d DURATION]
      pg_test_fsync 0
      pg_test_timing 0
      pg_archivecleanup 0
      oid2name 1
      vacuumlo 1
  - name: "what a sync costs on this disk"
    run: cd /home/learner/lab/programs-1 && test -s storage.txt && cat storage.txt
    expect: |
      36
      1 second per test
      O_DIRECT supported on this platform for open_datasync and open_sync.

      Compare file sync methods using one 8kB write:
      (in "wal_sync_method" preference order, except fdatasync is Linux's default)
              open_datasync  <the rate and the time>
              fdatasync  <the rate and the time>
              fsync  <the rate and the time>
              fsync_writethrough                              n/a
              open_sync  <the rate and the time>

      Compare file sync methods using two 8kB writes:
      (in "wal_sync_method" preference order, except fdatasync is Linux's default)
              open_datasync  <the rate and the time>
              fdatasync  <the rate and the time>
              fsync  <the rate and the time>
              fsync_writethrough                              n/a
              open_sync  <the rate and the time>

      Compare open_sync with different write sizes:
      (This is designed to compare the cost of writing 16kB in different write
      open_sync sizes.)
               1 * 16kB open_sync write  <the rate and the time>
               2 *  8kB open_sync writes  <the rate and the time>
               4 *  4kB open_sync writes  <the rate and the time>
               8 *  2kB open_sync writes  <the rate and the time>
              16 *  1kB open_sync writes  <the rate and the time>

      Test if fsync on non-write file descriptor is honored:
      (If the times are similar, fsync() can sync data written on a different
      descriptor.)
              write, fsync, close  <the rate and the time>
              write, close, fsync  <the rate and the time>

      Non-sync'ed 8kB writes:
              write  <the rate and the time>
      wal_sync_method|fdatasync|fdatasync|sighup
      {fsync,fdatasync,open_sync,open_datasync}
      2
      ls: cannot access 'pg_test_fsync.out': No such file or directory
      5 seconds per test
      O_DIRECT supported on this platform for open_datasync and open_sync.
      pg_test_fsync: error: could not open output file: No such file or directory
      exit 1
      pg_test_fsync: error: --secs-per-test must be in range 1..4294967295
      exit 1
  - name: "what a clock reading costs"
    run: cd /home/learner/lab/programs-1 && test -s clock.txt && cat clock.txt
    expect: |
      Testing timing overhead for 1 second.
      Per loop time including overhead: <the loop time>
      Histogram of timing durations:
        < us   % of total      count
      1 2 4 8 16 
      first bucket over ninety per cent: 1
      buckets: more than five: 1
      calls: more than a million: 1
      arch_sys_counter
      pg_test_timing: --duration must be in range 1..4294967295
      exit 1
      track_functions|none|superuser
      track_io_timing|off|superuser
  - name: "nothing left behind"
    run: cd /home/learner/lab/programs-1 && test -s done.txt && cat done.txt
    expect: |
      left behind: 0
      files written: 4
```

```task
id: p-ep-archive
title: "An archive of pretend files, cleaned"
folder: /home/learner/lab/programs-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/programs-2
  cd /home/learner/lab/programs-2
  rm -f built.txt dry.txt real.txt done.txt
  rm -rf /home/learner/lab/programs-2/arch
goal: |
  Build a directory of archive files, clean it with pg_archivecleanup both ways round, and read what it refuses, writing four files in /home/learner/lab/programs-2. The program reads nothing but file names, so the files can hold one byte each. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `built.txt` -- the listing of an archive directory holding eight segments on timeline one, two backup history files belonging to the third and sixth of them, and one timeline history file, then the count of them.
  2. `dry.txt` -- the dry run with the fifth segment as the oldest kept, sorted, then the line of the debug output that says what it is keeping, then the lines of the debug output that say what would go, sorted, then the dry run again with history files included, sorted, then the count of files still there.
  3. `real.txt` -- the real run with its exit status and the listing afterwards, then the same run with history files included with its exit status and the listing afterwards, then the dry run for a later cutoff.
  4. `done.txt` -- the three errors a missing second argument, a directory that does not exist and a second argument that is not a file name give, each with its exit status, then the three help lines that show the setting the program was written for, then the three archive settings with their contexts, then a line proving the directory is gone.
hints:
  - 'The program prints the files it would remove in directory order rather than sorted order, so sort its output or the file will not be the same twice.'
  - 'A backup history file has a segment name with a suffix on it, and it survives a plain run. The flag that includes it is the one whose long form mentions backup history.'
  - 'All three refusals exit with status two rather than one, which is what a server logs when the path in the setting is wrong.'
  - 'The timeline history file is removed by no combination of options, so expect it in every listing.'
solution: |
  cd /home/learner/lab/programs-2
  rm -f built.txt dry.txt real.txt done.txt
  rm -rf arch
  mkdir -p arch
  for N in 1 2 3 4 5 6 7 8; do printf 'x' > arch/00000001000000000000000$N; done
  printf 'x' > arch/000000010000000000000003.00000028.backup
  printf 'x' > arch/000000010000000000000006.00000028.backup
  printf 'x' > arch/00000002.history
  /bin/ls arch >> built.txt
  /bin/ls arch | wc -l >> built.txt
  pg_archivecleanup -n arch 000000010000000000000005 | sort >> dry.txt
  pg_archivecleanup -d -n arch 000000010000000000000005 2>&1 | grep keeping >> dry.txt
  pg_archivecleanup -d -n arch 000000010000000000000005 2>&1 | grep 'would be removed' | sort >> dry.txt
  pg_archivecleanup -b -n arch 000000010000000000000005 | sort >> dry.txt
  /bin/ls arch | wc -l >> dry.txt
  pg_archivecleanup arch 000000010000000000000005 >> real.txt 2>&1
  echo "exit $?" >> real.txt
  /bin/ls arch >> real.txt
  pg_archivecleanup -b arch 000000010000000000000005 >> real.txt 2>&1
  echo "exit $?" >> real.txt
  /bin/ls arch >> real.txt
  pg_archivecleanup -n arch 000000010000000000000008 | sort >> real.txt
  pg_archivecleanup arch >> done.txt 2>&1
  echo "exit $?" >> done.txt
  pg_archivecleanup nosuch 000000010000000000000005 >> done.txt 2>&1
  echo "exit $?" >> done.txt
  pg_archivecleanup arch notawalfile >> done.txt 2>&1
  echo "exit $?" >> done.txt
  pg_archivecleanup --help | sed -n '17,19p' >> done.txt
  psql -w -X -d learner -tAc "select name, setting, context from pg_settings where name in ('archive_mode', 'archive_cleanup_command', 'restore_command') order by name" >> done.txt
  rm -rf arch
  printf 'archive gone: %s\n' "$(test -d arch && echo 0 || echo 1)" >> done.txt
checks:
  - name: "eleven files with the right names"
    run: cd /home/learner/lab/programs-2 && test -s built.txt && cat built.txt
    expect: |
      000000010000000000000001
      000000010000000000000002
      000000010000000000000003
      000000010000000000000003.00000028.backup
      000000010000000000000004
      000000010000000000000005
      000000010000000000000006
      000000010000000000000006.00000028.backup
      000000010000000000000007
      000000010000000000000008
      00000002.history
      11
  - name: "what two dry runs would remove"
    run: cd /home/learner/lab/programs-2 && test -s dry.txt && cat dry.txt
    expect: |
      arch/000000010000000000000001
      arch/000000010000000000000002
      arch/000000010000000000000003
      arch/000000010000000000000004
      pg_archivecleanup: keeping WAL file "arch/000000010000000000000005" and later
      pg_archivecleanup: file "arch/000000010000000000000001" would be removed
      pg_archivecleanup: file "arch/000000010000000000000002" would be removed
      pg_archivecleanup: file "arch/000000010000000000000003" would be removed
      pg_archivecleanup: file "arch/000000010000000000000004" would be removed
      arch/000000010000000000000001
      arch/000000010000000000000002
      arch/000000010000000000000003
      arch/000000010000000000000003.00000028.backup
      arch/000000010000000000000004
      11
  - name: "what two real runs did remove"
    run: cd /home/learner/lab/programs-2 && test -s real.txt && cat real.txt
    expect: |
      exit 0
      000000010000000000000003.00000028.backup
      000000010000000000000005
      000000010000000000000006
      000000010000000000000006.00000028.backup
      000000010000000000000007
      000000010000000000000008
      00000002.history
      exit 0
      000000010000000000000005
      000000010000000000000006
      000000010000000000000006.00000028.backup
      000000010000000000000007
      000000010000000000000008
      00000002.history
      arch/000000010000000000000005
      arch/000000010000000000000006
      arch/000000010000000000000007
  - name: "three refusals and nothing left behind"
    run: cd /home/learner/lab/programs-2 && test -s done.txt && cat done.txt
    expect: |
      pg_archivecleanup: error: must specify oldest kept WAL file
      pg_archivecleanup: hint: Try "pg_archivecleanup --help" for more information.
      exit 2
      pg_archivecleanup: error: archive location "nosuch" does not exist
      exit 2
      pg_archivecleanup: error: invalid file name argument
      pg_archivecleanup: hint: Try "pg_archivecleanup --help" for more information.
      exit 2
        archive_cleanup_command = 'pg_archivecleanup [OPTION]... ARCHIVELOCATION %r'
      e.g.
        archive_cleanup_command = 'pg_archivecleanup /mnt/server/archiverdir %r'
      archive_cleanup_command||sighup
      archive_mode|off|postmaster
      restore_command||sighup
      archive gone: 1
```

```task
id: p-ep-files
title: "A file mapped to a table, and objects nobody references"
folder: /home/learner/lab/programs-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/programs-3
  cd /home/learner/lab/programs-3
  rm -f files.txt rewrite.txt objects.txt engines.txt ep3.db t3.sql
  psql -w -X -q -d learner -c "drop table if exists ep3_t cascade" -c "drop table if exists ep3_doc cascade" -c "drop table if exists ep3_int cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "select lo_unlink(oid) from pg_largeobject_metadata" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table ep3_t (id int primary key, body text)" -c "insert into ep3_t select i, repeat(chr(120), 100) from generate_series(1, 5000) i" -c "create index ep3_t_body on ep3_t (body)" -c "analyze ep3_t" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table ep3_doc (id int primary key, body oid)" -c "insert into ep3_doc select i, lo_from_bytea(0, (chr(120) || repeat(chr(97), 20))::bytea) from generate_series(1, 6) i" > /dev/null 2>&1
  mysql learner -e "drop table if exists ep3_m_t; create table ep3_m_t (id int primary key, body varchar(100)) engine=innodb; insert into ep3_m_t values (1, 'a'), (2, 'b')" > /dev/null 2>&1
goal: |
  Map a file on disk to a table with oid2name, watch a rewrite change the answer, remove large objects nothing references with vacuumlo, and ask the other two engines the same questions, writing four files in /home/learner/lab/programs-3. The table ep3_t of five thousand rows with an index, the table ep3_doc holding six large object numbers, and a MySQL table ep3_m_t are already there. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `files.txt` -- the default two column output for the table with the number masked, then its name and field count from the quiet form, then the extended form with both numbers masked, then a line proving the number is the filenode, then every name matching a pattern, then the tablespace listing, then the database listing with the oids masked.
  2. `rewrite.txt` -- whether the filenode is the oid and whether the file path is made of the directory and the filenode, then the same filenode question and a line proving the program follows the move, both after a full vacuum, then the plain listing and the listing with indexes and sequences and the count of each, then whether system objects add more than a hundred, then a system table found by name, then what a missing table and a missing filenode print with their exit statuses, then the error a missing database gives with its status.
  3. `objects.txt` -- the object count and the referenced count and the two columns with their types, then the count after deleting two rows, then a test run, then the count again, then the real run and the count again, then two runs that find nothing, then the run after the numbers have been moved to a column of another type and the table dropped, then the object count and the row count, then the error with no database named and its status.
  4. `engines.txt` -- the MySQL flush method and durability level, the instrumentation that is off and the count it gives, the two log expiry settings and the data directory, the tablespace row and the file mode and every name in the file read with no server, then a SQLite file with four hundred rows and an index, eight header lines and four object counts, four pragmas, the page and free page counts after a delete and after a rewrite, a timed query, the integrity check, the two programs that are not in this build with the exit status, and the counts and the missing file that prove nothing is left in any of the three engines.
hints:
  - 'The filenode is different every time the table is created, so mask it and prove it with a comparison against pg_relation_filenode rather than writing the number down.'
  - 'A full vacuum writes a new file and swaps it in, so run the filenode comparison before it and after it and keep both answers.'
  - 'The program that reads a tablespace file with no server fails on a table the server has only just written, and the statement that flushes a table for export is what makes it work.'
  - 'The timing dot command in the other engine writes its line at a different moment from the query output, so put both in a script file and feed that in rather than passing them on the command line.'
solution: |
  cd /home/learner/lab/programs-3
  rm -f files.txt rewrite.txt objects.txt engines.txt ep3.db t3.sql
  oid2name -d learner -t ep3_t | sed -E 's/^ *[0-9]+/<the filenode>/' >> files.txt
  oid2name -d learner -t ep3_t -q | awk '{print $2, NF}' >> files.txt
  oid2name -d learner -t ep3_t -x -q | sed -E 's/^ *[0-9]+ +([a-z0-9_]+) +[0-9]+/<the filenode> \1 <the oid>/' >> files.txt
  test "$(oid2name -d learner -t ep3_t -q | awk '{print $1}')" = "$(psql -w -X -d learner -tAc 'select pg_relation_filenode(chr(101) || chr(112) || chr(51) || chr(95) || chr(116))')" && echo "the number is the filenode" >> files.txt
  oid2name -d learner -t 'ep3_%' -q | awk '{print $2}' | sort | tr '\n' ' ' >> files.txt
  echo "" >> files.txt
  oid2name -d learner -s >> files.txt
  oid2name | sed -E 's/^ *[0-9]+/<the oid>/' >> files.txt
  psql -w -X -d learner -tAc "select pg_relation_filenode(chr(101) || chr(112) || chr(51) || chr(95) || chr(116)) = (chr(101) || chr(112) || chr(51) || chr(95) || chr(116))::regclass::oid as filenode_is_the_oid" >> rewrite.txt
  test "$(psql -w -X -d learner -tAc 'select pg_relation_filepath(chr(101) || chr(112) || chr(51) || chr(95) || chr(116))')" = "base/$(psql -w -X -d learner -tAc 'select oid from pg_database where datname = current_database()')/$(psql -w -X -d learner -tAc 'select pg_relation_filenode(chr(101) || chr(112) || chr(51) || chr(95) || chr(116))')" && echo "the path is base, the database oid and the filenode" >> rewrite.txt
  psql -w -X -q -d learner -c "vacuum full ep3_t"
  psql -w -X -d learner -tAc "select pg_relation_filenode(chr(101) || chr(112) || chr(51) || chr(95) || chr(116)) = (chr(101) || chr(112) || chr(51) || chr(95) || chr(116))::regclass::oid as filenode_is_the_oid" >> rewrite.txt
  test "$(oid2name -d learner -t ep3_t -q | awk '{print $1}')" = "$(psql -w -X -d learner -tAc 'select pg_relation_filenode(chr(101) || chr(112) || chr(51) || chr(95) || chr(116))')" && echo "oid2name is reading the new file" >> rewrite.txt
  oid2name -d learner -q | awk '{print $2}' | sort | tr '\n' ' ' >> rewrite.txt
  echo "" >> rewrite.txt
  oid2name -d learner -i -q | awk '{print $2}' | sort | tr '\n' ' ' >> rewrite.txt
  echo "" >> rewrite.txt
  oid2name -d learner -q | wc -l >> rewrite.txt
  oid2name -d learner -i -q | wc -l >> rewrite.txt
  printf 'system objects add more than a hundred: %d\n' "$(test "$(oid2name -d learner -S -q | wc -l)" -gt 100 && echo 1 || echo 0)" >> rewrite.txt
  oid2name -d learner -t pg_class -q | awk '{print $1, $2}' >> rewrite.txt
  oid2name -d learner -t nosuch -q >> rewrite.txt
  echo "exit $?" >> rewrite.txt
  oid2name -d learner -f 999999 -q >> rewrite.txt
  echo "exit $?" >> rewrite.txt
  oid2name -d nosuchdb -t ep3_t -q 2>&1 | sed -E 's/socket "[^"]*"/socket <the socket>/' >> rewrite.txt
  oid2name -d nosuchdb -t ep3_t -q > /dev/null 2>&1
  echo "exit $?" >> rewrite.txt
  psql -w -X -d learner -tAc "select count(*) as large_objects from pg_largeobject_metadata" >> objects.txt
  psql -w -X -d learner -tAc "select count(*) as referenced from ep3_doc" >> objects.txt
  psql -w -X -d learner -tAc "select a.attname, t.typname from pg_attribute a join pg_type t on t.oid = a.atttypid where a.attrelid = (chr(101) || chr(112) || chr(51) || chr(95) || chr(100) || chr(111) || chr(99))::regclass and a.attnum > 0 order by a.attnum" >> objects.txt
  psql -w -X -q -d learner -c "delete from ep3_doc where id > 4"
  psql -w -X -d learner -tAc "select count(*) from pg_largeobject_metadata" >> objects.txt
  vacuumlo -n -v learner 2>&1 | sed -E 's/Removing lo +[0-9]+/Removing lo <the object>/g' >> objects.txt
  psql -w -X -d learner -tAc "select count(*) from pg_largeobject_metadata" >> objects.txt
  vacuumlo -v learner 2>&1 | sed -E 's/Removing lo +[0-9]+/Removing lo <the object>/g' >> objects.txt
  psql -w -X -d learner -tAc "select count(*) from pg_largeobject_metadata" >> objects.txt
  vacuumlo -v learner 2>&1 >> objects.txt
  vacuumlo -v -l 1 learner 2>&1 >> objects.txt
  psql -w -X -q -d learner -c "create table ep3_int (id int primary key, body bigint)" -c "insert into ep3_int select id, body from ep3_doc" -c "drop table ep3_doc"
  vacuumlo -v learner 2>&1 | sed -E 's/Removing lo +[0-9]+/Removing lo <the object>/g' >> objects.txt
  psql -w -X -d learner -tAc "select count(*) as large_objects from pg_largeobject_metadata" >> objects.txt
  psql -w -X -d learner -tAc "select count(*) as rows_still_there from ep3_int" >> objects.txt
  vacuumlo >> objects.txt 2>&1
  echo "exit $?" >> objects.txt
  mysql learner -e "show variables like 'innodb_flush_method'; show variables like 'innodb_flush_log_at_trx_commit'" >> engines.txt
  mysql learner -e "show variables like 'performance_schema'" >> engines.txt
  mysql learner -e "select count(*) as instruments from performance_schema.setup_instruments where name like 'wait/io/file/innodb%'" >> engines.txt
  mysql learner -e "show variables like 'binlog_expire_logs_seconds'; show variables like 'binlog_expire_logs_auto_purge'" >> engines.txt
  mysql learner -e "select @@datadir as datadir" >> engines.txt
  mysql learner -e "select name, space_type, state, row_format, page_size from information_schema.innodb_tablespaces where name = 'learner/ep3_m_t'" >> engines.txt
  sudo stat -c '%a %U:%G %n' /var/lib/mysql/learner/ep3_m_t.ibd >> engines.txt
  mysql learner -e "flush tables ep3_m_t for export; unlock tables"
  sudo ibd2sdi /var/lib/mysql/learner/ep3_m_t.ibd 2>&1 | grep '"name"' | sed 's/^ *//' >> engines.txt
  sqlite3 ep3.db "create table t (a int primary key, b text)" "insert into t select value, replace(hex(zeroblob(25)), char(48), char(97)) from generate_series(1, 400)" "create index t_b on t (b)" "select count(*) from t" >> engines.txt
  sqlite3 ep3.db ".dbinfo" | sed -n '1,8p' >> engines.txt
  sqlite3 ep3.db ".dbinfo" | sed -n '17,20p' >> engines.txt
  sqlite3 ep3.db "pragma page_count" "pragma freelist_count" "pragma journal_mode" "pragma synchronous" >> engines.txt
  sqlite3 ep3.db "delete from t where a > 100" "pragma page_count" "pragma freelist_count" >> engines.txt
  sqlite3 ep3.db "vacuum" "pragma page_count" "pragma freelist_count" >> engines.txt
  printf '.timer on\nselect count(*) from t;\n' > t3.sql
  sqlite3 ep3.db < t3.sql | sed -E 's/real [0-9]+\.[0-9]+ user [0-9]+\.[0-9]+ sys [0-9]+\.[0-9]+/<three times>/' >> engines.txt
  sqlite3 ep3.db "pragma integrity_check" >> engines.txt
  /usr/bin/which sqlite3_analyzer sqldiff >> engines.txt 2>&1
  echo "exit $?" >> engines.txt
  psql -w -X -q -d learner -c "drop table ep3_t" -c "drop table ep3_int"
  psql -w -X -d learner -tAc "select count(*) as extensions from pg_extension; select count(*) as relations from pg_class where relnamespace = 2200::oid and relkind in (chr(114), chr(105)); select count(*) as large_objects from pg_largeobject_metadata" >> engines.txt
  mysql learner -e "drop table ep3_m_t"
  mysql learner -e "select count(*) as n from information_schema.tables where table_schema = 'learner'" >> engines.txt
  rm -f ep3.db t3.sql
  /bin/ls ep3.db >> engines.txt 2>&1 || true
checks:
  - name: "which file is which table"
    run: cd /home/learner/lab/programs-3 && test -s files.txt && cat files.txt
    expect: |
      From database "learner":
        Filenode  Table Name
      ----------------------
      <the filenode>       ep3_t
      ep3_t 2
      <the filenode> ep3_t <the oid>  public  pg_default
      the number is the filenode
      ep3_doc ep3_doc_pkey ep3_t ep3_t_body ep3_t_pkey 
      All tablespaces:
         Oid  Tablespace Name
      -----------------------
        1663       pg_default
        1664        pg_global
      All databases:
          Oid  Database Name  Tablespace
      ----------------------------------
      <the oid>        learner  pg_default
      <the oid>       postgres  pg_default
      <the oid>      template0  pg_default
      <the oid>      template1  pg_default
  - name: "a filenode that moved"
    run: cd /home/learner/lab/programs-3 && test -s rewrite.txt && cat rewrite.txt
    expect: |
      t
      the path is base, the database oid and the filenode
      f
      oid2name is reading the new file
      ep3_doc ep3_t 
      ep3_doc ep3_doc_pkey ep3_t ep3_t_body ep3_t_pkey 
      2
      5
      system objects add more than a hundred: 1
      1259 pg_class
      exit 0
      exit 0
      oid2name: error: connection to server on socket <the socket> failed: FATAL:  database "nosuchdb" does not exist
      exit 1
  - name: "large objects nobody references"
    run: cd /home/learner/lab/programs-3 && test -s objects.txt && cat objects.txt
    expect: |
      6
      6
      id|int4
      body|oid
      6
      Connected to database "learner"
      Test run: no large objects will be removed!
      Checking body in public.ep3_doc

      Removing lo <the object>   
      Removing lo <the object>   
      Would remove 2 large objects from database "learner".
      6
      Connected to database "learner"
      Checking body in public.ep3_doc

      Removing lo <the object>   
      Removing lo <the object>   
      Successfully removed 2 large objects from database "learner".
      4
      Connected to database "learner"
      Checking body in public.ep3_doc

      Successfully removed 0 large objects from database "learner".
      Connected to database "learner"
      Checking body in public.ep3_doc

      Successfully removed 0 large objects from database "learner".
      Connected to database "learner"

      Removing lo <the object>   
      Removing lo <the object>   
      Removing lo <the object>   
      Removing lo <the object>   
      Successfully removed 4 large objects from database "learner".
      0
      4
      vacuumlo: error: missing required argument: database name
      vacuumlo: hint: Try "vacuumlo --help" for more information.
      exit 1
  - name: "the other two engines and nothing left"
    run: cd /home/learner/lab/programs-3 && test -s engines.txt && cat engines.txt
    expect: |
      Variable_name	Value
      innodb_flush_method	O_DIRECT
      Variable_name	Value
      innodb_flush_log_at_trx_commit	1
      Variable_name	Value
      performance_schema	OFF
      instruments
      0
      Variable_name	Value
      binlog_expire_logs_seconds	2592000
      Variable_name	Value
      binlog_expire_logs_auto_purge	ON
      datadir
      /var/lib/mysql/
      name	space_type	state	row_format	page_size
      learner/ep3_m_t	Single	normal	Dynamic	16384
      640 mysql:mysql /var/lib/mysql/learner/ep3_m_t.ibd
      "name": "ep3_m_t",
      "name": "id",
      "name": "body",
      "name": "DB_TRX_ID",
      "name": "DB_ROLL_PTR",
      "name": "PRIMARY",
      "name": "learner/ep3_m_t",
      400
      database page size:  4096
      write format:        1
      read format:         1
      reserved bytes:      0
      file change counter: 3
      database page count: 16
      freelist page count: 0
      schema cookie:       2
      number of tables:    1
      number of indexes:   2
      number of triggers:  0
      number of views:     0
      16
      0
      delete
      2
      16
      8
      8
      0
      100
      Run Time: <three times>
      ok
      exit 1
      1
      0
      0
      n
      0
      ls: cannot access 'ep3.db': No such file or directory
```
