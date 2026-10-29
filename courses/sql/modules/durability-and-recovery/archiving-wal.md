---
id: archiving-wal
title: "Archiving WAL"
summary: "Turn archiving on, watch the segments arrive, and read what a failing archive command does to the server."
minutes: 45
objectives:
  - "Name the five archive settings and say which one needs a restart."
  - "Archive a segment and verify it arrived, using the archiver's own report rather than the file appearing."
  - "State the three things an archive command promises by returning zero, and show what a command that lies about them destroys."
  - "Use an archive library instead of a command, and read the two failures that configuration has."
  - "Measure what a failing archiver does to pg_wal, and name the number to monitor."
---

The previous two lessons were about a log that is written so a crash can be undone. The log is also the only complete description of every change the database has ever made, and if a copy of it is kept somewhere else, it becomes something more useful than a crash safety net. It becomes a way to rebuild the database at any moment covered by the copies.

Keeping that copy is archiving, and it is one command you write yourself. That is unusual: almost everything else in this course is a setting with a value, and this is a setting whose value is a program, run by the server, once per finished segment, with the server trusting whatever it returns. Most of the trouble people have with archiving comes from the fact that the trust is total.

This lesson turns it on, watches a segment arrive, breaks it in the two ways that matter, and measures what a broken archive does to the cluster. What to do with an archive once it exists is the next lesson, and it needs a base backup as well, which is the module on [[backup-and-restore]].

## The five settings

```console runnable
$ psql -w -c "select name, setting, unit, context, vartype from pg_settings where name like 'archive%' order by name"
          name           |  setting   | unit |  context   | vartype 
-------------------------+------------+------+------------+---------
 archive_cleanup_command |            |      | sighup     | string
 archive_command         | (disabled) |      | sighup     | string
 archive_library         |            |      | sighup     | string
 archive_mode            | off        |      | postmaster | enum
 archive_timeout         | 0          | s    | sighup     | integer
(5 rows)
```

Five settings, and one of them is not about archiving at all: `archive_cleanup_command` runs on a server that is reading an archive during recovery, so it belongs to the next lesson and to the module on [[replication]].

The other four are the whole feature. `archive_mode` says whether to archive, `archive_command` says how, `archive_library` is an alternative to the command, and `archive_timeout` bounds how long a segment may wait.

```console runnable
$ psql -w -tAq -c "select unnest(enumvals) from pg_settings where name = 'archive_mode'"
always
on
off
```

Three values rather than two. `on` archives on a server doing its own writing, and `always` also archives on a standby replaying somebody else's log, which is a question for the module on [[replication]]. `off` is the state of this cluster.

```console runnable
$ psql -w -tAq -c "show archive_command"
(disabled)
```

The default value is worth seeing, because it is not an empty string. It is the word in brackets, which the server prints to mean that no command has been configured, and which is not a command it would ever try to run. A cluster with `archive_mode` on and this value logs a complaint rather than silently archiving nothing.

```console runnable
$ ps -eo args | grep -c '[a]rchiver'
0
```

```console runnable
$ psql -w -tAq -c "select count(*) from pg_stat_activity where backend_type = 'archiver'"
0
```

No archiver process and no archiver row, because `archive_mode` is off. The archiving is done by a process of its own, and it does not exist unless archiving is on.

## Turning it on

```console runnable
$ printf "archive_mode = on\narchive_command = 'test ! -f /home/learner/lab/aw/arch/%%f && cp %%p /home/learner/lab/aw/arch/%%f'\n" >> pg/postgresql.conf
```

```console runnable
$ tail -2 pg/postgresql.conf
archive_mode = on
archive_command = 'test ! -f /home/learner/lab/aw/arch/%f && cp %p /home/learner/lab/aw/arch/%f'
```

Two lines. The command is the interesting one, and it has two substitutions: `%p` is the path of the segment the server wants archived, relative to the data directory, and `%f` is just its name. The `test` in front refuses to overwrite a file that is already there, which is the first of three promises this lesson will take apart.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5775 -k /home/learner/lab/aw" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

A restart, not a reload, because `archive_mode` is `postmaster` context. The command itself is `sighup` and can be changed at any time, which the rest of the lesson relies on, but turning archiving on or off takes the cluster down.

```console runnable
$ ps -eo args | grep '[a]rchiver'
postgres: archiver 
```

```console runnable
$ psql -w -c "select backend_type, wait_event_type, wait_event, backend_start is not null as started from pg_stat_activity where backend_type = 'archiver'"
 backend_type | wait_event_type |  wait_event  | started 
--------------+-----------------+--------------+---------
 archiver     | Activity        | ArchiverMain | t
(1 row)
```

There it is, in two places. The operating system shows a process whose title says what it is, and the server shows a row in the activity view with no database and no query, waiting on an event called `ArchiverMain`, which is the archiver asleep with nothing to do.

## One segment, start to finish

```console runnable
$ psql -w -c "create table t (i int, s text)"
CREATE TABLE
```

```console runnable
$ psql -w -c "insert into t select g, repeat('a', 40) from generate_series(1, 200) g"
INSERT 0 200
```

```console runnable
$ P1=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
```

```console runnable
$ echo "$P1"
000000010000000000000001
```

A segment is archived when it is finished, and the quickest way to finish one is to switch. The function returns the position the switch happened at, and the name function turns that into the name of the file that was closed.

```console runnable
$ timeout 30 sh -c "until [ -f arch/$P1 ]; do sleep 0.2; done"; echo "appeared $?"
appeared 0
```

Waiting for the file to exist, and it exists. That looks like the archive is done, and it is not.

```console runnable
$ timeout 30 sh -c "until [ \"\$(psql -w -tAq -c 'select last_archived_wal from pg_stat_archiver')\" = $P1 ]; do sleep 0.2; done"; echo "archived $?"
archived 0
```

```console runnable
$ stat -c '%s' arch/$P1
16777216
```

This is the first trap of the lesson, and it is a small one with a large lesson inside it. The destination file appeared the moment `cp` created it, with nothing in it yet, and a script that waits for the file and then reads it will read a partial segment. Waiting for the server to say it archived the segment is a different thing, and it is the thing to wait for: the size after that wait is a whole segment, sixteen megabytes, every byte of it.

A segment file is its full size from the moment it is created, so an archived segment is always sixteen megabytes whether it held one transaction or thousands.

```console runnable
$ ls -1 arch
000000010000000000000001
```

```console runnable
$ psql -w -xc "select * from pg_stat_archiver" | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.+]+/<timestamp>/'
-[ RECORD 1 ]------+------------------------------
archived_count     | 1
last_archived_wal  | 000000010000000000000001
last_archived_time | <timestamp>
failed_count       | 0
last_failed_wal    | 
last_failed_time   | 
stats_reset        | <timestamp>
```

Seven columns, and three of them are the three questions anybody asks about an archive. How many segments have been archived, what was the last one, and when. The other three are the same questions about failures, and they are empty on a cluster where nothing has failed. The two timestamps are masked here because they are different every run.

```console runnable
$ ls -1 pg/pg_wal/archive_status
000000010000000000000001.done
```

The marker file is the mechanism. When a segment is finished, the server writes an empty file in `archive_status` named after the segment with the suffix `.ready`. The archiver looks in that directory, archives what it finds, and renames the marker to `.done`. Nothing else coordinates the two, which means the state of an archive is readable from a directory listing at any time.

```console runnable
$ ps -eo args | grep '[a]rchiver'
postgres: archiver last was 000000010000000000000001
```

And the process title changed. It now says which segment it archived last, which makes `ps` a usable monitoring tool for archiving on a machine where you have a shell and nothing else.

## What a zero means

The server runs the command and looks at one thing: the exit status. Zero means the segment is safely stored somewhere that will survive the loss of this machine, and the server is entitled to reuse the file. There is no other check. Nothing reads the destination, nothing compares sizes, nothing verifies anything.

So the interesting failure is not a command that fails. It is a command that succeeds without doing the work.

```console runnable
$ psql -w -c "alter system set archive_command = 'true'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -w -tAq -c 'show archive_command')" = "true" ]; do sleep 0.2; done; echo "in force"
in force
```

The command is now the shell builtin that does nothing and returns zero. It is the shortest possible lie.

```console runnable
$ psql -w -c "insert into t select g, repeat('b', 40) from generate_series(1, 200) g"
INSERT 0 200
```

```console runnable
$ P2=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
```

```console runnable
$ echo "$P2"
000000010000000000000002
```

```console runnable
$ timeout 30 sh -c "until [ \"\$(psql -w -tAq -c 'select archived_count from pg_stat_archiver')\" = 2 ]; do sleep 0.2; done"; echo "counted $?"
counted 0
```

```console runnable
$ psql -w -tAq -c "select archived_count, failed_count, last_archived_wal from pg_stat_archiver"
2|0|000000010000000000000002
```

Two archived, none failed, and the last archived segment is the one that was just switched. From the server's point of view the archive now holds two segments.

```console runnable
$ ls -1 arch | wc -l
1
```

It holds one.

```console runnable
$ ls -1 pg/pg_wal/archive_status
000000010000000000000001.done
000000010000000000000002.done
```

```console runnable
$ psql -w -c "checkpoint"
CHECKPOINT
```

```console runnable
$ ls -1 pg/pg_wal | grep '^0000'
000000010000000000000003
000000010000000000000004
000000010000000000000005
```

```console runnable
$ [ -f arch/$P2 ] || echo "$P2 is not in the archive"
000000010000000000000002 is not in the archive
```

Follow what happened to the segment the server believes it archived. The marker was renamed to `.done`, so the archiver is satisfied. The checkpoint then found a segment that was checkpointed and archived and therefore not needed for anything, and recycled it, which means renaming it to a future name and overwriting it as the log moves on. Three segments are in `pg_wal` and the second is not one of them, because the second is now one of those future names.

The segment is not in the archive and it is no longer in the cluster. Nothing in the server will ever mention it again. A base backup taken before it, plus the archive, now covers everything except a hole in the middle, and the hole will be discovered during a restore that stops dead at it.

That is the whole argument for being careful about the exit status, and it is why the recipe below is longer than one `cp`.

## The three promises

```console runnable
$ printf '%s\n' '#!/bin/sh' 'set -e' 'D=/home/learner/lab/aw/arch/$2' 'test ! -f "$D"' 'cp "$1" "$D.tmp"' 'sync "$D.tmp"' 'mv "$D.tmp" "$D"' 'sync /home/learner/lab/aw/arch' > archive.sh
```

```console runnable
$ cat archive.sh
#!/bin/sh
set -e
D=/home/learner/lab/aw/arch/$2
test ! -f "$D"
cp "$1" "$D.tmp"
sync "$D.tmp"
mv "$D.tmp" "$D"
sync /home/learner/lab/aw/arch
```

```console runnable
$ chmod 755 archive.sh; ls -l archive.sh | awk '{print $1, $9}'
-rwxr-xr-x archive.sh
```

Four lines of work and one line of refusal, and each one is there for a reason.

`set -e` is the first promise: the script exits nonzero as soon as anything in it fails. A script that ends with a successful `echo` after a failed `cp` returns zero, and the previous section is what that costs.

`test ! -f` is the second promise: it refuses to touch a name that is already in the archive. Archiving can be retried, and a retry must not overwrite a segment that was already stored, because the file the server is offering now may be a recycled file with different contents under an old name.

The copy to a temporary name and the rename are the third promise: nothing appears in the archive under the real name of a segment until it is complete. The rename is atomic, so a reader of the archive directory sees either no file or the whole file, never a partial one. This is also the fix for the trap earlier in the lesson, from the other side.

The two `sync` calls are the promise underneath all of them: the data is on the disk of the archive, and the directory entry that names it is on the disk too, before the script returns zero. Without them the script is promising that the operating system has the bytes, which is not what the server was asking.

A real archive command does all of this to a different machine, which is the only version of this that is any use, and the shape is the same.

```console runnable
$ psql -w -c "alter system set archive_command = '/home/learner/lab/aw/archive.sh %p %f'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -w -tAq -c 'show archive_command')" != "true" ]; do sleep 0.2; done; echo "in force"
in force
```

```console runnable
$ psql -w -c "insert into t select g, repeat('c', 40) from generate_series(1, 200) g"
INSERT 0 200
```

```console runnable
$ P3=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
```

```console runnable
$ timeout 30 sh -c "until [ \"\$(psql -w -tAq -c 'select last_archived_wal from pg_stat_archiver')\" = $P3 ]; do sleep 0.2; done"; echo "archived $?"
archived 0
```

```console runnable
$ stat -c '%s' arch/$P3
16777216
```

```console runnable
$ ls -1 arch
000000010000000000000001
000000010000000000000003
```

```console runnable
$ psql -w -tAq -c "select archived_count, failed_count from pg_stat_archiver"
3|0
```

Three archived and one file missing, in a directory listing: the first segment, the third segment, and the hole where the second used to be. The archive is correct from here on, and nothing will ever repair the gap. The cure for a gap is a new base backup, which is the next lesson.

## A library instead of a command

```console runnable
$ psql -w -tAq -c "select name, setting, context from pg_settings where name = 'archive_library'"
archive_library||sighup
```

A command means a shell process for every segment, which on a busy cluster is a process every few seconds. The alternative is a library loaded into the archiver, which does the same job in C and without a fork. The setting is `sighup`, so it can be changed with a reload.

The server ships the header a library must be built against and exactly one implementation, `basic_archive`, which is a contrib module that copies segments into a directory. It is a working archive module and a reference for people writing their own.

```console runnable
$ psql -w -c "alter system set archive_library = 'basic_archive'"
ALTER SYSTEM
```

```console runnable
$ psql -w -c "alter system set basic_archive.archive_directory = '/home/learner/lab/aw/arch2'"
ALTER SYSTEM
```

```console runnable
$ P4=$(wc -l < pg.log)
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ timeout 20 sh -c "until grep -q 'FATAL:  both' pg.log; do sleep 0.2; done"; echo "found $?"
found 0
```

```console runnable
$ tail -n +$((P4 + 1)) pg.log | grep -v 'changed to' | head -3
LOG:  received SIGHUP, reloading configuration files
FATAL:  both "archive_command" and "archive_library" set
DETAIL:  Only one of "archive_command", "archive_library" may be set.
```

The configuration was accepted, the reload happened, and then the archiver refused to start. The sentence says both are set and the detail says only one of them may be, which is a refusal to guess which one was meant.

The important part is where that FATAL comes from. It is not the postmaster and it is not a backend. It is the archiver process, which reads these settings when it starts, and the two words at the front of the line are the only sign in the log that archiving stopped working.

```console runnable
$ psql -w -tAq -c "select 1"
1
```

```console runnable
$ ls -1 arch2 | wc -l
0
```

The server is entirely unbothered, and nothing is being archived. That combination is the shape of every archiving failure in this lesson: a cluster taking writes, answering queries, and quietly not archiving. The postmaster keeps starting a new archiver, which reads the same configuration and dies the same way, so the log grows a FATAL and a DETAIL every few seconds while everything else looks perfect.

```console runnable
$ psql -w -c "alter system set archive_command = ''"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5775 -k /home/learner/lab/aw" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

Clearing the command leaves the library alone, and the restart is here for a reason the next section will measure: an archiver that has just failed does not try again immediately, and a restart is the quickest way to make it try now.

```console runnable
$ psql -w -c "insert into t select g, repeat('d', 40) from generate_series(1, 200) g"
INSERT 0 200
```

```console runnable
$ P5=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
```

```console runnable
$ timeout 60 sh -c "until [ -f arch2/$P5 ]; do sleep 0.2; done"; echo "arrived $?"
arrived 0
```

```console runnable
$ ls -1 arch2
000000010000000000000004
```

```console runnable
$ stat -c '%s' arch2/$P5
16777216
```

A whole segment in the library's directory, with no shell involved anywhere.

```console runnable
$ psql -w -tAq -c "select count(*) from pg_settings where name like 'basic_archive%'"
0
```

```console runnable
$ psql -w -c "select name, setting, error from pg_file_settings where name like 'basic%' or name = 'archive_library'"
              name               |          setting           | error 
---------------------------------+----------------------------+-------
 archive_library                 | basic_archive              | 
 basic_archive.archive_directory | /home/learner/lab/aw/arch2 | 
(2 rows)
```

The library's own setting is in the file and not in `pg_settings`. That is not a bug and it is worth understanding, because it catches people. A library's settings are registered when the library is loaded, and this library is loaded only in the archiver process. A backend has never loaded it, so a backend has no idea that the setting exists. The view that reads the configuration files does know, because it reads files rather than registered settings.

So a setting that belongs to an archive library is checked by reading `pg_file_settings`, or the file, and never by `show`.

```console runnable
$ psql -w -c "alter system set basic_archive.archive_directory = '/home/learner/lab/aw/nope'"
ALTER SYSTEM
```

```console runnable
$ P6=$(wc -l < pg.log)
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ psql -w -c "insert into t select g, repeat('e', 40) from generate_series(1, 200) g"
INSERT 0 200
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal()" > /dev/null; echo "switched"
switched
```

```console runnable
$ timeout 60 sh -c "until [ \"\$(psql -w -tAq -c 'select failed_count > 0 from pg_stat_archiver')\" = t ]; do sleep 0.3; done"; echo "failed $?"
failed 0
```

```console runnable
$ tail -n +$((P6 + 1)) pg.log | grep -m1 ERROR | sed -E 's/archtemp\.[0-9A-F]+\.[0-9]+\.[0-9]+/archtemp.<segment>.<pid>.<timestamp>/'
ERROR:  could not create file "/home/learner/lab/aw/nope/archtemp.<segment>.<pid>.<timestamp>": No such file or directory
```

The library reports a failure the way a library can, with an ERROR rather than an exit status, and the message gives away how it works. It was creating a file whose name is the word for a temporary archive, the segment name, the process id and a timestamp, in the destination directory. That is the temp name and rename recipe from the previous section, implemented in C by the people who wrote the server.

```console runnable
$ P7=$(psql -w -tAq -c "select last_failed_wal from pg_stat_archiver")
```

```console runnable
$ psql -w -c "alter system set basic_archive.archive_directory = '/home/learner/lab/aw/arch2'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5775 -k /home/learner/lab/aw" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c "until [ -f arch2/$P7 ]; do sleep 0.3; done"; echo "arrived $?"
arrived 0
```

```console runnable
$ ls -1 arch2
000000010000000000000004
000000010000000000000005
```

Both segments are there. The one that failed was retried after the directory was put back, because a failed segment keeps its `.ready` marker and stays on the list.

## When it fails

```console runnable
$ psql -w -c "alter system set archive_library = ''"
ALTER SYSTEM
```

```console runnable
$ psql -w -c "alter system set archive_command = 'false'"
ALTER SYSTEM
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5775 -k /home/learner/lab/aw" restart > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -tAq -c "show archive_command"
false
```

```console runnable
$ psql -w -tAq -c "select pg_stat_reset_shared('archiver')"
```

```console runnable
$ psql -w -tAq -c "select archived_count, failed_count from pg_stat_archiver"
0|0
```

Back to a command, and this time one that fails every time. The restart is deliberate: the archiver keeps a count of consecutive failures in its own memory, and that count is not in the statistics view and is not reset by resetting the statistics. A fresh archiver starts from zero, which is what makes the next measurement repeatable.

```console runnable
$ psql -w -c "insert into t select g, repeat('f', 40) from generate_series(1, 200) g"
INSERT 0 200
```

```console runnable
$ P8=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
```

```console runnable
$ timeout 60 sh -c "until grep -q 'too many times' pg.log; do sleep 0.3; done"; echo "gave up $?"
gave up 0
```

```console runnable
$ psql -w -tAq -c "select failed_count, last_failed_wal from pg_stat_archiver"
3|000000010000000000000007
```

Three. Not one, and not thousands. The archiver tries, fails, waits a second, tries again, and after the third failure it gives up on that segment for now.

```console runnable
$ grep -A1 -m1 'archive command failed' pg.log
LOG:  archive command failed with exit code 1
DETAIL:  The failed archive command was: false
```

```console runnable
$ grep -m1 'too many times' pg.log
WARNING:  archiving write-ahead log file "000000010000000000000007" failed too many times, will try again later
```

Two messages for one event. The LOG line and its DETAIL are written on every failure and name the exit code and the command, which is the pair to look for when somebody says archiving is broken and the command is three lines of shell. The WARNING is written once, after the third failure, and says in as many words that it will try again later.

Later is up to a minute away, and that is the detail worth carrying out of this section. A failing archive command is not a busy loop: it is three attempts and a pause, over and over. So after fixing a broken archive command, the cluster may sit still for a minute before it notices, and a reload or a restart is what makes it try at once.

```console runnable
$ ls -1 pg/pg_wal/archive_status
000000010000000000000006.done
000000010000000000000007.ready
```

```console runnable
$ psql -w -xc "select archived_count, failed_count, last_archived_wal, pg_walfile_name(pg_current_wal_lsn()) as current_segment, (select count(*) from pg_ls_dir('pg_wal/archive_status') f where f like '%.ready') as backlog from pg_stat_archiver"
-[ RECORD 1 ]-----+-------------------------
archived_count    | 0
failed_count      | 3
last_archived_wal | 
current_segment   | 000000010000000000000008
backlog           | 1
```

The listing is the state of the archive in one line per segment, and the query is the four numbers worth putting on a dashboard. Archived and failed are the counters, the last archived segment against the current segment says how far behind the archiver is in segments, and the count of `.ready` markers is the backlog.

That last number is the one to alert on. It is normally zero or one. It is never large on a healthy cluster, and what it does when the archiver is stuck is the next section.

## The disk the archive is holding

A segment cannot be recycled until it has been archived. That is the right behaviour, and it means a cluster whose archive command fails keeps every segment since the failure started. The ceiling on WAL is the setting from the module on [[configuration]], and this is the measurement that shows what kind of ceiling it is.

```console runnable
$ psql -w -c "alter system set max_wal_size = '48MB'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ psql -w -c "insert into t select g, repeat('g', 200) from generate_series(1, 400000) g"
INSERT 0 400000
```

```console runnable
$ psql -w -c "checkpoint"
CHECKPOINT
```

```console runnable
$ psql -w -c "checkpoint"
CHECKPOINT
```

```console runnable
$ ls -1 pg/pg_wal | grep -c '^0000'
8
```

```console runnable
$ du -sm pg/pg_wal | cut -f1
129
```

```console runnable
$ ls -1 pg/pg_wal/archive_status | grep -c ready
7
```

Forty eight megabytes of ceiling and a hundred and twenty nine megabytes on the disk, after two checkpoints that were free to remove anything they wanted. Eight segments, seven of them with a `.ready` marker, which is the backlog.

`max_wal_size` is a target the checkpointer aims at, not a limit the server enforces. There are four reasons a segment survives a checkpoint, and an unarchived segment is one of them. The others are a replication slot, `wal_keep_size`, and simply being newer than the last checkpoint. When one of those holds, the directory grows, and the only thing that happens is that the checkpointer starts trying harder.

A cluster with a broken archive command and a steady write rate will fill its disk. Not quickly, and not with any complaint beyond the archiving lines, and when the disk is full the server will stop being able to write WAL at all, which stops the database. That path from one failing shell command to a cluster that cannot accept writes is the reason the backlog is the number to monitor.

```console runnable
$ psql -w -c "alter system set archive_command = '/home/learner/lab/aw/archive.sh %p %f'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ timeout 180 sh -c "until [ \"\$(ls -1 pg/pg_wal/archive_status | grep -c ready)\" = 0 ]; do sleep 0.5; done"; echo "drained $?"
drained 0
```

```console runnable
$ ls -1 arch | wc -l
9
```

```console runnable
$ psql -w -c "checkpoint"
CHECKPOINT
```

```console runnable
$ ls -1 pg/pg_wal | grep -c '^0000'
3
```

```console runnable
$ du -sm pg/pg_wal | cut -f1
49
```

Fixing the command drained the backlog without help: the markers were still there, so the archiver worked through them in order. Nine files in the archive, and then the next checkpoint had nothing holding it back and brought the directory from a hundred and twenty nine megabytes to forty nine, which is the ceiling doing its job again.

## archive_timeout and what it costs

Archiving happens when a segment is finished. On a cluster writing sixteen megabytes a minute that is once a minute, and on a cluster writing a megabyte an hour it is once every sixteen hours, which means the most recent sixteen hours of transactions exist in exactly one place. `archive_timeout` is the answer to that, and it is not free.

```console runnable
$ psql -w -c "alter system set archive_timeout = '5s'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ psql -w -c "checkpoint"
CHECKPOINT
```

```console runnable
$ P9=$(ls -1 arch | wc -l)
```

```console runnable
$ sleep 9
```

```console runnable
$ P10=$(ls -1 arch | wc -l)
```

```console runnable
$ echo "$((P10 - P9)) more"
1 more
```

One more segment in the archive, because the setting forces a switch when a segment has been open for that long. The segment was nowhere near full.

```console runnable
$ sleep 12
```

```console runnable
$ P11=$(ls -1 arch | wc -l)
```

```console runnable
$ [ "$P10" = "$P11" ] && echo "nothing switched while the cluster was idle"
nothing switched while the cluster was idle
```

Nothing switched while nothing was happening. This is the part people get wrong when they reason about the cost: the timeout only forces a switch if something has been written since the last one. A genuinely idle cluster archives nothing, however small the timeout.

```console runnable
$ psql -w -c "insert into t values (1, 'one')"
INSERT 0 1
```

```console runnable
$ timeout 30 sh -c "until [ \"\$(ls -1 arch | wc -l)\" -gt $P11 ]; do sleep 0.3; done"; echo "switched $?"
switched 0
```

```console runnable
$ P12=$(ls -1 arch | wc -l)
```

```console runnable
$ echo "$((P12 - P11)) more for one row"
1 more for one row
```

One row, and one more segment in the archive at the next timeout.

```console runnable
$ stat -c '%s' arch/* | sort -u
16777216
```

Every file in the archive is the same size, and it is the full size of a segment. That is the cost in one number. A cluster with any write activity at all and a five second timeout archives sixteen megabytes every five seconds, which is a hundred and ninety gigabytes a day, for however many rows happened to be written in each period.

So the setting is a direct trade between how much work can be lost and how much is spent storing it. A minute is a common choice. Five seconds is a choice somebody makes without doing this arithmetic.

## The segment that is never archived

```console runnable
$ psql -w -c "alter system set archive_timeout = 0"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ psql -w -c "alter system set archive_command = 'false'"
ALTER SYSTEM
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ until [ "$(psql -w -tAq -c 'show archive_command')" = "false" ]; do sleep 0.2; done; echo "in force"
in force
```

```console runnable
$ psql -w -c "insert into t select g, repeat('h', 40) from generate_series(1, 200) g"
INSERT 0 200
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal()" > /dev/null; echo "switched"
switched
```

```console runnable
$ psql -w -c "insert into t select g, repeat('i', 40) from generate_series(1, 200) g"
INSERT 0 200
```

```console runnable
$ P13=$(date +%s)
```

```console runnable
$ pg_ctl -D pg -m fast stop > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ P14=$(date +%s)
```

```console runnable
$ [ $((P14 - P13)) -lt 30 ] && echo "the shutdown did not wait for the archive"
the shutdown did not wait for the archive
```

```console runnable
$ ls -1 pg/pg_wal/archive_status | grep -c ready
2
```

```console runnable
$ grep -E 'too many times|is shut down' pg.log | tail -2 | sed -E 's/"[0-9A-F]{24}"/"<segment>"/'
WARNING:  archiving write-ahead log file "<segment>" failed too many times, will try again later
LOG:  database system is shut down
```

Two things in that sequence are worth being exact about.

The shutdown did not wait. A fast shutdown stops the archiver along with everything else, and the two segments with `.ready` markers are still waiting. The log's last two lines are the warning about one of them and then the line saying the system is shut down, in that order, which is a cluster going down with an archive that is behind and saying so in a line most people skip.

And the current segment is never archived at all, whether the shutdown was clean or not. Archiving works on finished segments, so whatever has been written into the segment the server is using now exists only in `pg_wal`. If the machine is lost, those transactions are lost, even with a perfect archive. That gap is what `archive_timeout` bounds, and it is why a cluster that cannot afford to lose a minute of work streams its WAL to another machine as it is written instead, with the program from the module on [[the-command-line-programs]] or a standby from the module on [[replication]].

## The level it needs

```console runnable
$ printf "wal_level = minimal\nmax_wal_senders = 0\n" >> pg/postgresql.conf
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5775 -k /home/learner/lab/aw" start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ tail -1 pg.log
FATAL:  WAL archival cannot be enabled when "wal_level" is "minimal"
```

```console runnable
$ sed -i '/wal_level = minimal/d;/max_wal_senders = 0/d' pg/postgresql.conf; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5775 -k /home/learner/lab/aw" start > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -tAq -c "show wal_level"
replica
```

A refusal at startup rather than a warning, and the server does not come up at all. The log line is the whole explanation: at the minimal level the log does not contain enough to replay anything on another copy of the cluster, so archiving it would produce an archive that cannot be used, and the server would rather not start than produce one.

The default level is the one above it, which is what every cluster in this course has been running, and it is enough for archiving and for a standby.

## The same job in MySQL

MySQL has this feature and does not call it archiving, because the file it keeps for this purpose is not its crash recovery log. InnoDB's redo log is recycled in a fixed set of files and is never archived. The log that can rebuild a database is the binary log, which records every change as a statement or a row image, and which exists for replication and for recovery.

```console runnable
$ mysql -NB -e "select @@log_bin, @@binlog_format, @@max_binlog_size, @@binlog_expire_logs_seconds, @@binlog_expire_logs_auto_purge"
1	ROW	104857600	2592000	1
```

```console runnable
$ mysql -t -e "show variables like 'log_bin%'"
+---------------------------------+-----------------------------+
| Variable_name                   | Value                       |
+---------------------------------+-----------------------------+
| log_bin                         | ON                          |
| log_bin_basename                | /var/lib/mysql/binlog       |
| log_bin_index                   | /var/lib/mysql/binlog.index |
| log_bin_trust_function_creators | OFF                         |
+---------------------------------+-----------------------------+
```

The first number is the whole difference in approach. Binary logging is on by default, so a MySQL server has been keeping its archive since it was installed, in its own data directory, with no command to write and no archiver process to watch. The format is one of two, and the row format is a description of the rows that changed rather than the statement that changed them, which is the one that can be replayed safely.

```console runnable
$ [ "$(mysql -NB -e 'show binary logs' | wc -l)" -ge 1 ] && echo "at least one binary log"
at least one binary log
```

```console runnable
$ mysql -e "show binary logs" | head -1
Log_name	File_size	Encrypted
```

Three columns. A name, a size, and whether it is encrypted, which is what archiving looks like when the server does it itself.

```console runnable
$ mysql -t -e "show variables like 'binlog_expire%'"
+-------------------------------+---------+
| Variable_name                 | Value   |
+-------------------------------+---------+
| binlog_expire_logs_auto_purge | ON      |
| binlog_expire_logs_seconds    | 2592000 |
+-------------------------------+---------+
```

And this is where the two designs really part company. MySQL keeps its logs for a number of seconds, thirty days here, and purges them on its own. Postgres copies segments away and keeps them until something else deletes them.

The consequence is a different failure in each. A MySQL server will delete a binary log you still needed, on schedule, quietly, and the way to prevent that is to copy the logs somewhere before the retention expires. A Postgres server will never delete an unarchived segment, and will fill its disk rather than lose one. Each of those has woken somebody up at three in the morning, and they are not the same conversation.

```console runnable
$ mysql -t -e "show variables like 'sync_binlog'"
+---------------+-------+
| Variable_name | Value |
+---------------+-------+
| sync_binlog   | 1     |
+---------------+-------+
```

The setting from the previous lesson is still worth seeing beside them, because the binary log has its own flush setting and a fully durable MySQL commit flushes two logs.

## And in SQLite

SQLite has no archiving and nothing resembling it. There is no process, no command, no retention. There is a file, and the thing you copy is the file.

What it does have is a right way and a wrong way to take that copy while something is writing to it, which is the same problem the archive command had with its temporary name.

```console runnable
$ mkdir -p sq && cd sq && echo "in $(pwd)"
in /home/learner/lab/aw/sq
```

```console runnable
$ sqlite3 app.db "pragma journal_mode = wal; create table t (i int); insert into t select value from generate_series(1, 2000);"
wal
```

```console runnable
$ ls -1
app.db
```

Two thousand rows in a database in log mode. The log and the shared memory file are gone, because the connection that made them closed cleanly and moved everything into the database file on the way out.

```console runnable
$ sqlite3 app.db ".backup b.db"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 b.db "select count(*) from t"
2000
```

The backup command is the engine's own copy routine. It reads the database through the same locking every other reader uses, so it produces a consistent file even while another process is writing, and it copies the pages rather than the bytes of the file. A `cp` of a database being written to can capture a file that is torn between two versions of a page, exactly as a `cp` of a WAL segment can capture half a segment.

```console runnable
$ sqlite3 app.db "vacuum into 'c.db'"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 c.db "select count(*) from t"
2000
```

The other way is a vacuum that writes its output to a new file. It also goes through the engine, so it is also safe, and it rebuilds the database as it goes, which means the copy is defragmented and often smaller.

```console runnable
$ stat -c '%s %n' app.db b.db c.db
28672 app.db
28672 b.db
28672 c.db
```

```console runnable
$ sqlite3 c.db "pragma journal_mode"
delete
```

```console runnable
$ sqlite3 b.db "pragma journal_mode"
wal
```

Three files with the same contents, and one difference that catches people. The backup is a copy of the database, so it is in the same journal mode. The vacuum built a new database, so it is in the default mode, and an application that relied on the log mode being set will find it is not. The mode is stored in the file, so this difference survives.

```console runnable
$ sqlite3 b.db "pragma integrity_check"
ok
```

```console runnable
$ ls -1
app.db
b.db
c.db
```

An integrity check on the copy, which is the one thing worth doing to any backup before trusting it, and the three files side by side.

## What to remember

Archiving is a command you write, run once per finished segment, and the server believes its exit status completely. Zero means the segment is stored somewhere that will survive this machine.

A command that returns zero without storing the segment causes the server to mark it archived and the next checkpoint to recycle it. The segment then exists nowhere. Nothing will ever report it, and the gap is found during a restore.

So an archive command makes three promises: it fails loudly, it refuses to overwrite a name that is already there, and nothing appears under a segment's real name until it is complete. Copy to a temporary name, sync, rename.

Waiting for the destination file to exist is not waiting for the archive. Wait for `last_archived_wal`.

`archive_mode` is `postmaster` context, so turning archiving on or off is a restart. Everything else about archiving is `sighup`.

The state of the archive is a directory of marker files: `.ready` when a segment is finished, renamed to `.done` when it is archived. The number of `.ready` files is the backlog, and it is the number to monitor.

An unarchived segment cannot be recycled, so a failing archive command makes `pg_wal` grow past `max_wal_size`, which is a target and not a limit. A hundred and twenty nine megabytes under a forty eight megabyte ceiling here, and eventually a full disk and a cluster that cannot write.

A failing command is retried three times a second apart, then left for up to a minute. After fixing one, a reload or a restart makes the archiver try at once instead of waiting out the pause.

The segment currently being written is never archived. `archive_timeout` bounds how long that lasts, and costs a full sixteen megabyte segment per period on any cluster with activity, and nothing at all on an idle one.

An archive library is an alternative to a command, loaded into the archiver process. Setting both is a FATAL in the archiver while the rest of the server carries on, and a library's own settings are visible in `pg_file_settings` and not in `pg_settings`.

```quiz
id: aw-q1
question: An archive command copies the segment to a full disk, the copy fails, and the command returns zero anyway. What happens?
options:
  - text: The server marks the segment archived and the next checkpoint recycles it, so the segment exists nowhere
    correct: true
  - text: The server notices the destination is smaller than the segment and retries
    why: Nothing reads the destination. The exit status is the only thing the server looks at.
  - text: The segment stays in pg_wal until a later archive attempt succeeds
    why: That is what a nonzero exit status would have produced. A zero releases the segment.
  - text: The archiver logs a warning about a suspicious archive
    why: There is no such check. The log says nothing at all, which is what makes this failure expensive.
explain: The exit status is a promise about durability, and the one thing a command must never do is make it falsely.
```

```quiz
id: aw-q2
question: A script needs to know that a segment has reached the archive. What should it wait for?
options:
  - text: last_archived_wal in pg_stat_archiver to name that segment
    correct: true
  - text: The file to exist in the archive directory
    why: The file exists the moment the copy starts. A script that then reads it can read a partial segment.
  - text: The .ready marker to appear in archive_status
    why: That marker means the segment is finished and waiting. It says nothing about the archive.
  - text: The next checkpoint to complete
    why: A checkpoint recycles archived segments, but it is not a report about archiving and may be minutes away.
explain: Which is also why a correct command copies to a temporary name and renames, so that a file under the real name is always complete.
```

```quiz
id: aw-q3
question: Archiving is off on a running cluster and needs to be on. What does that take?
options:
  - text: A restart, because archive_mode is postmaster context
    correct: true
  - text: A reload, like every other archive setting
    why: The command, the library and the timeout are all sighup. The mode is the exception.
  - text: A restart for both archive_mode and archive_command
    why: The command is sighup and can be changed on a running cluster, which is how a broken one is fixed.
  - text: Nothing, because setting archive_command starts the archiver
    why: With archive_mode off there is no archiver process at all, whatever the command says.
explain: Which is why the mode is turned on during the window that creates the cluster, and the command is tuned afterwards.
```

```quiz
id: aw-q4
question: What is in pg_wal/archive_status?
options:
  - text: One empty marker file per segment, suffixed .ready while it waits and .done once it is archived
    correct: true
  - text: A copy of each segment waiting to be archived
    why: The segments stay in pg_wal. The markers are empty files that name them.
  - text: A log of archive attempts and their exit codes
    why: Those are in the server log and counted in pg_stat_archiver.
  - text: The archive command's temporary files
    why: A temporary file belongs in the destination directory, so that the rename into place is atomic.
explain: Which makes the backlog a thing you can count with ls, on a cluster you cannot connect to.
```

```quiz
id: aw-q5
question: A cluster has max_wal_size set to 1 GB and its archive command has been failing for a week. How large can pg_wal be?
options:
  - text: As large as the disk allows, because an unarchived segment cannot be recycled and the setting is a target rather than a limit
    correct: true
  - text: 1 GB, because the setting is a hard ceiling
    why: It is the point at which the checkpointer tries harder. Four different things can hold a segment past it.
  - text: 2 GB, which is the documented worst case
    why: There is no such bound. The directory grows until the archive drains or the disk fills.
  - text: 1 GB, with the oldest unarchived segments deleted to stay under it
    why: The server never deletes an unarchived segment. It would rather stop writing.
explain: Which turns one failing shell command into a cluster that cannot accept writes, with nothing in the log but the archiving lines.
```

```quiz
id: aw-q6
question: archive_timeout is set to 60 seconds on a cluster that writes a few rows an hour. What does it cost?
options:
  - text: A full sixteen megabyte segment for each minute in which something was written, and nothing for the minutes in which nothing was
    correct: true
  - text: A full segment every minute, whatever happens
    why: The forced switch only happens if WAL has been written since the last switch. An idle cluster archives nothing.
  - text: Only the bytes actually written, since a partly filled segment is archived at its real size
    why: A segment file is its full size from creation, and the archive gets the whole file.
  - text: Nothing, because the setting only takes effect when a segment is already nearly full
    why: The point of the setting is to switch segments that are nowhere near full.
explain: Which makes it a direct trade between how much work can be lost and how much is spent storing nearly empty segments.
```

```quiz
id: aw-q7
question: A machine is lost. Its archive is perfect and its last shutdown was clean. What is not in the archive?
options:
  - text: Everything written into the segment that was current, because archiving only ever works on finished segments
    correct: true
  - text: Nothing, because a clean shutdown archives everything
    why: A clean shutdown stops the archiver. It does not finish and archive the current segment.
  - text: Nothing, because the shutdown checkpoint flushes the current segment to the archive
    why: A checkpoint writes data pages and a checkpoint record. It does not archive.
  - text: The last few transactions only if synchronous_commit was off
    why: That setting decides whether a commit waited for the local flush, and has nothing to do with the archive.
explain: Which is the gap archive_timeout bounds, and the reason a cluster that cannot lose a minute streams its WAL as it is written instead.
```

```quiz
id: aw-q8
question: archive_library is set to a module with a setting of its own, and show on that setting reports that it does not exist. Why?
options:
  - text: The library is loaded in the archiver process, so a backend has never registered its settings
    correct: true
  - text: The setting name is misspelled, which is why nothing recognises it
    why: A misspelled name in the file would be reported as an error by the view that reads the files.
  - text: Library settings can only be read by a superuser
    why: Permission would produce a refusal, not a claim that the setting does not exist.
  - text: The library failed to load and took its settings with it
    why: Even a loaded library's settings are invisible to a process that has not loaded it.
explain: So a library's configuration is checked by reading pg_file_settings or the file, never with show.
```

```quiz
id: aw-q9
question: An archive command has been failing. It is fixed and the configuration is reloaded. How soon does the backlog start draining?
options:
  - text: At once, because the reload wakes the archiver, which would otherwise wait up to a minute after its third consecutive failure
    correct: true
  - text: At once, because the archiver retries continuously until it succeeds
    why: It makes three attempts a second apart and then pauses. It is not a busy loop.
  - text: At the next checkpoint, which is what triggers archiving
    why: A finished segment triggers archiving. A checkpoint only recycles what has already been archived.
  - text: Only after a restart, since the archiver caches the command it was started with
    why: The command is sighup, and the running archiver picks up the new value.
explain: The pause is also why a cluster that has just been fixed can look unfixed for a minute, and why a restart is the quickest way to make it try now.
```

```task
id: aw-on
title: "One segment into an archive"
goal: |
  Build a cluster of your own on port 5776 in this folder, with autovacuum off, archiving on, and an archive command that copies finished segments into the arch directory beside it. Write some rows, finish a segment, and write four files.

  1. `context.txt` -- the context of the archive_mode setting, the value only.
  2. `arrived.txt` -- the name of the segment the server reports as the last one archived.
  3. `size.txt` -- the size in bytes of that file in the archive directory.
  4. `marker.txt` -- the one entry in the archive_status directory.
folder: /home/learner/lab/aw-lab/on
setup: |
  mkdir -p /home/learner/lab/aw-lab/on
  rm -f /home/learner/lab/aw-lab/on/context.txt /home/learner/lab/aw-lab/on/arrived.txt /home/learner/lab/aw-lab/on/size.txt /home/learner/lab/aw-lab/on/marker.txt
  if [ -f /home/learner/lab/aw-lab/on/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/aw-lab/on/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'Append the two archive lines to postgresql.conf before the first start, and archive_mode needs no restart if it was never on.'
  - 'The command needs %p for the path of the segment and %f for its name, and it is worth refusing to overwrite a name that is already there.'
  - 'Finish a segment with pg_switch_wal, and pg_walfile_name of what it returns is the file that was closed.'
  - 'Wait for last_archived_wal to name the segment rather than for the file to exist, or the size you read will be a partly copied file.'
checks:
  - name: what it takes to turn on
    run: cd /home/learner/lab/aw-lab/on && test -s context.txt && cat context.txt
    expect: |
      postmaster
  - name: the segment the server reports
    run: cd /home/learner/lab/aw-lab/on && test -s arrived.txt && cat arrived.txt
    expect: |
      000000010000000000000001
  - name: a whole segment
    run: cd /home/learner/lab/aw-lab/on && test -s size.txt && cat size.txt
    expect: |
      16777216
  - name: and the marker
    run: cd /home/learner/lab/aw-lab/on && test -s marker.txt && cat marker.txt
    expect: |
      000000010000000000000001.done
timeout: 300
solution: |
  cd /home/learner/lab/aw-lab/on
  rm -f context.txt arrived.txt size.txt marker.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log arch
  T=/home/learner/lab/aw-lab/on
  mkdir -p arch
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  printf '%s\n' "archive_mode = on" "archive_command = 'test ! -f $T/arch/%f && cp %p $T/arch/%f'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5776 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5776 PGDATABASE=postgres
  psql -w -tAq -c "select context from pg_settings where name = 'archive_mode'" > context.txt
  psql -w -q -c "create table t as select g i from generate_series(1, 5000) g"
  W=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
  timeout 60 sh -c "until [ \"\$(psql -w -tAq -c 'select last_archived_wal from pg_stat_archiver')\" = $W ]; do sleep 0.2; done"
  psql -w -tAq -c "select last_archived_wal from pg_stat_archiver" > arrived.txt
  stat -c '%s' arch/$W > size.txt
  ls -1 pg/pg_wal/archive_status > marker.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: aw-lie
title: "A command that lies"
goal: |
  Build a cluster of your own on port 5777 in this folder, with autovacuum off, archiving on, and an archive command that does nothing and returns zero. Finish a segment, then fix the command and finish another, and write four files.

  1. `count.txt` -- how many segments the server believes it has archived after the first switch.
  2. `files.txt` -- how many files are in the arch directory at that moment.
  3. `marker.txt` -- the entry in archive_status for that segment, name and suffix.
  4. `fixed.txt` -- how many files are in the arch directory after a real command has archived a second segment.
folder: /home/learner/lab/aw-lab/lie
setup: |
  mkdir -p /home/learner/lab/aw-lab/lie
  rm -f /home/learner/lab/aw-lab/lie/count.txt /home/learner/lab/aw-lab/lie/files.txt /home/learner/lab/aw-lab/lie/marker.txt /home/learner/lab/aw-lab/lie/fixed.txt
  if [ -f /home/learner/lab/aw-lab/lie/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/aw-lab/lie/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The shell builtin that does nothing and returns zero is the shortest archive command that lies.'
  - 'Wait for archived_count to reach one rather than sleeping, since nothing will ever appear in the directory to wait for.'
  - 'archive_command is sighup, so the fix is an alter system and a reload, with no restart.'
  - 'Wait until show reports the new command before switching again, or the switch may be archived by the old one.'
checks:
  - name: what the server believes
    run: cd /home/learner/lab/aw-lab/lie && test -s count.txt && cat count.txt
    expect: |
      1
  - name: what is actually there
    run: cd /home/learner/lab/aw-lab/lie && test -s files.txt && cat files.txt
    expect: |
      0
  - name: the marker it wrote anyway
    run: cd /home/learner/lab/aw-lab/lie && test -s marker.txt && cat marker.txt
    expect: |
      000000010000000000000001.done
  - name: and one real segment after the fix
    run: cd /home/learner/lab/aw-lab/lie && test -s fixed.txt && cat fixed.txt
    expect: |
      1
timeout: 300
solution: |
  cd /home/learner/lab/aw-lab/lie
  rm -f count.txt files.txt marker.txt fixed.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log arch
  T=/home/learner/lab/aw-lab/lie
  mkdir -p arch
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  printf '%s\n' "archive_mode = on" "archive_command = 'true'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5777 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5777 PGDATABASE=postgres
  psql -w -q -c "create table t as select g i from generate_series(1, 5000) g"
  W=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
  timeout 60 sh -c "until [ \"\$(psql -w -tAq -c 'select archived_count from pg_stat_archiver')\" = 1 ]; do sleep 0.2; done"
  psql -w -tAq -c "select archived_count from pg_stat_archiver" > count.txt
  ls -1 arch | wc -l > files.txt
  ls -1 pg/pg_wal/archive_status | grep "^$W" > marker.txt
  psql -w -tAq -c "alter system set archive_command = 'test ! -f $T/arch/%f && cp %p $T/arch/%f'" > /dev/null
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  until [ "$(psql -w -tAq -c 'show archive_command')" != "true" ]; do sleep 0.2; done
  psql -w -q -c "insert into t select g from generate_series(1, 5000) g"
  W2=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
  timeout 60 sh -c "until [ -f arch/$W2 ] && [ \"\$(psql -w -tAq -c 'select last_archived_wal from pg_stat_archiver')\" = $W2 ]; do sleep 0.2; done"
  ls -1 arch | wc -l > fixed.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: aw-fail
title: "Three strikes"
goal: |
  Build a cluster of your own on port 5778 in this folder, with autovacuum off, archiving on, and an archive command that always fails. Finish a segment, let the archiver give up, then fix the command and let it drain. Write four files.

  1. `failed.txt` -- the failure count once the archiver has given up on that segment.
  2. `detail.txt` -- the server's detail line about the command, starting at the word The.
  3. `ready.txt` -- how many markers in archive_status end in ready at that moment.
  4. `drained.txt` -- how many end in ready after a working command has caught up.
folder: /home/learner/lab/aw-lab/fail
setup: |
  mkdir -p /home/learner/lab/aw-lab/fail
  rm -f /home/learner/lab/aw-lab/fail/failed.txt /home/learner/lab/aw-lab/fail/detail.txt /home/learner/lab/aw-lab/fail/ready.txt /home/learner/lab/aw-lab/fail/drained.txt
  if [ -f /home/learner/lab/aw-lab/fail/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/aw-lab/fail/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The shell builtin that does nothing and returns one is the shortest archive command that fails.'
  - 'Setting log_line_prefix to an empty string makes the log lines quotable, which the detail line needs.'
  - 'Wait for the warning about failing too many times to appear in the log, which is written after the third attempt.'
  - 'After fixing the command, a restart makes the archiver try at once rather than waiting out its pause.'
checks:
  - name: how many attempts
    run: cd /home/learner/lab/aw-lab/fail && test -s failed.txt && cat failed.txt
    expect: |
      3
  - name: what it says about the command
    run: cd /home/learner/lab/aw-lab/fail && test -s detail.txt && cat detail.txt
    expect: |
      The failed archive command was: false
  - name: the backlog
    run: cd /home/learner/lab/aw-lab/fail && test -s ready.txt && cat ready.txt
    expect: |
      1
  - name: and the backlog after the fix
    run: cd /home/learner/lab/aw-lab/fail && test -s drained.txt && cat drained.txt
    expect: |
      0
timeout: 300
solution: |
  cd /home/learner/lab/aw-lab/fail
  rm -f failed.txt detail.txt ready.txt drained.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log arch
  T=/home/learner/lab/aw-lab/fail
  mkdir -p arch
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  printf '%s\n' "archive_mode = on" "archive_command = 'false'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5778 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5778 PGDATABASE=postgres
  psql -w -q -c "create table t as select g i from generate_series(1, 5000) g"
  psql -w -tAq -c "select pg_switch_wal()" > /dev/null
  timeout 60 sh -c "until grep -q 'too many times' pg.log; do sleep 0.3; done"
  psql -w -tAq -c "select failed_count from pg_stat_archiver" > failed.txt
  grep -o 'The failed archive command was: false' pg.log | head -1 > detail.txt
  ls -1 pg/pg_wal/archive_status | grep -c ready > ready.txt
  psql -w -tAq -c "alter system set archive_command = 'test ! -f $T/arch/%f && cp %p $T/arch/%f'" > /dev/null
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  pg_ctl -D pg -l pg.log -o "-p 5778 -k $T" restart > /dev/null 2>&1
  timeout 120 sh -c "until [ \"\$(ls -1 pg/pg_wal/archive_status | grep -c ready)\" = 0 ]; do sleep 0.5; done"
  ls -1 pg/pg_wal/archive_status | grep -c ready > drained.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
