---
id: point-in-time-recovery
title: "Point-in-time recovery"
summary: "Restore a base backup, replay the archive to a chosen moment, and prove which transactions you landed on."
minutes: 50
objectives:
  - "Name the three things a point-in-time restore needs and the file that turns recovery on"
  - "Restore a base backup to a chosen time and read the recovery in the log line by line"
  - "Choose between the five kinds of recovery target and say what inclusive does"
  - "Decide what the server should do when it reaches the target"
  - "Recognise the four ways a restore fails before it has recovered anything"
---

The previous lesson copied finished segments out of a cluster. This one spends them.

A point-in-time restore is three things and no more: a copy of the data directory from some moment in the past, every segment of WAL written since that moment, and a statement of where to stop. The server does the rest. It reads the copy, replays the log forward through it, and stops exactly where it was told, which can be a timestamp, a transaction, a position in the log, or a name somebody wrote down before doing something dangerous.

What makes this worth a lesson of its own is that the stopping is the interesting part. Replaying to the end of the log is what the previous lesson's crash recovery did and needs no configuration at all. Stopping two hours ago, at the statement before the one that deleted the table, is a decision, and the server will only make it if you say which of five kinds of target you mean, what to do on arrival, and whether the target itself is included.

## What a restore is made of

```console runnable
$ psql -w -c "select name, setting, context, vartype from pg_settings where name like 'recovery%' or name = 'restore_command' order by name"
           name            | setting |  context   | vartype 
---------------------------+---------+------------+---------
 recovery_end_command      |         | sighup     | string
 recovery_init_sync_method | fsync   | sighup     | enum
 recovery_min_apply_delay  | 0       | sighup     | integer
 recovery_prefetch         | try     | sighup     | enum
 recovery_target           |         | postmaster | string
 recovery_target_action    | pause   | postmaster | enum
 recovery_target_inclusive | on      | postmaster | bool
 recovery_target_lsn       |         | postmaster | string
 recovery_target_name      |         | postmaster | string
 recovery_target_time      |         | postmaster | string
 recovery_target_timeline  | latest  | postmaster | string
 recovery_target_xid       |         | postmaster | string
 restore_command           |         | sighup     | string
(13 rows)
```

Thirteen settings, and the shape of the group is the first thing to read.

Nine of them begin with `recovery_target` and are `postmaster` context, which from the module on [[configuration]] means they are read once when the server starts and cannot be changed afterwards. That is not an oversight. A recovery target is a decision about which history the cluster is going to have, and a cluster cannot be asked to change its mind halfway through replaying one.

`restore_command` and `recovery_end_command` are `sighup`, so they can be fixed by a reload while recovery is running, which matters because a wrong `restore_command` is the most common reason a restore stalls.

`recovery_target` itself is a string rather than a time or a position, and the only value it takes is the word `immediate`. The other four kinds have a setting each.

`recovery_target_action` defaults to `pause`, `recovery_target_inclusive` defaults to on, and `recovery_target_timeline` defaults to `latest`. All three defaults are chosen so that the common case needs no thought, and all three are worth knowing because the uncommon cases are where restores go wrong.

The last two are not about targets at all. `recovery_prefetch` decides whether the startup process reads ahead of itself to warm the pages replay is about to need, and `recovery_init_sync_method` decides how the data directory is synced before recovery begins. Both are performance settings and both can be left alone.

```console runnable
$ ls -A pg | grep -cE 'signal'
0
```

No file in a running cluster's data directory ends in `signal`, and that count is the switch this whole lesson turns on. A data directory with no signal file is a cluster that starts normally. A data directory with a file named `recovery.signal` in it is a cluster that will do archive recovery instead, read every setting above, and refuse to be written to until it is finished.

## The backup

```console runnable
$ pg_basebackup -h /home/learner/lab/pr -p 5779 -U learner -D bk/b1 -X stream -c fast; echo "exit $?"
exit 0
```

`pg_basebackup` copies a running cluster's data directory through an ordinary connection. The module on [[backup-and-restore]] is where its options live; here it is used in its simplest form with two of them. `-X stream` opens a second connection and streams the WAL written during the copy into the backup's own `pg_wal`, which makes the backup able to start on its own. `-c fast` asks for an immediate checkpoint rather than waiting for the next scheduled one, which is what you want in a lab and usually not what you want on a busy production cluster, because an immediate checkpoint writes every dirty page at once.

```console runnable
$ ls -1 bk/b1 | head -12
PG_VERSION
backup_label
backup_manifest
base
global
pg_commit_ts
pg_dynshmem
pg_hba.conf
pg_ident.conf
pg_logical
pg_multixact
pg_notify
```

The first twelve entries of what came back, and it is a data directory: the version file, the catalog in `base`, the cluster-wide tables in `global`, and the usual subdirectories. Two entries are new.

```console runnable
$ cat bk/b1/backup_label | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+ UTC/<timestamp>/'
START WAL LOCATION: 0/2000028 (file 000000010000000000000002)
CHECKPOINT LOCATION: 0/2000080
BACKUP METHOD: streamed
BACKUP FROM: primary
START TIME: <timestamp>
LABEL: pg_basebackup base backup
START TIMELINE: 1
```

`backup_label` is the file that makes this a backup rather than a copy. Seven lines, and five of them matter.

The start location is the position in the log where the backup began, and the file name beside it is the segment that holds it. This is where replay has to start from, and it is the reason a backup is useless without the WAL from that point on.

The checkpoint location is the checkpoint record the backup was taken against, which is a few bytes after the start location in this cluster and is the record recovery reads first.

The method says the WAL was streamed rather than fetched at the end. The source says this came from a primary and not from a standby. The timeline is 1, which is the only timeline this cluster has ever had.

As long as this file is in the data directory, the server will not treat the directory as a crashed cluster. It will treat it as a backup that needs recovery, and it will start by reading that start location.

```console runnable
$ ls -1 arch
000000010000000000000001
000000010000000000000002
000000010000000000000002.00000028.backup
```

```console runnable
$ cat arch/000000010000000000000002.00000028.backup | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+ UTC/<timestamp>/'
START WAL LOCATION: 0/2000028 (file 000000010000000000000002)
STOP WAL LOCATION: 0/2000120 (file 000000010000000000000002)
CHECKPOINT LOCATION: 0/2000080
BACKUP METHOD: streamed
BACKUP FROM: primary
START TIME: <timestamp>
LABEL: pg_basebackup base backup
START TIMELINE: 1
STOP TIME: <timestamp>
STOP TIMELINE: 1
```

The archive has three files, and the third one is new. A file whose name is a segment name, a plus sign of hexadecimal offset, and the suffix `.backup` is a backup history file, written by the server into the archive when the backup finishes. It is the same seven lines as `backup_label` with three more: the stop location, the stop time, and the stop timeline.

Nothing reads this file automatically. It is there so that a human holding a directory of five hundred segments can tell which segment a given backup begins in and which one it ends in, which is exactly the question you have when choosing which backup to restore. Keeping these is close to free, since each is a few hundred bytes.

## The history to go back to

Now something to recover from. The script below is the shape of a bad afternoon: some good work, a moment somebody thought to mark, more good work, and then one statement that should not have run.

```console runnable
$ psql -w -c "create table t (i int primary key, tag text)"
CREATE TABLE
```

```console runnable
$ psql -w -c "insert into t values (1, 'first')"
INSERT 0 1
```

```console runnable
$ X=$(psql -w -tAq -c "insert into t values (2, 'second'); select pg_current_xact_id()")
```

```console runnable
$ echo "the transaction that inserted the second row was $X"
the transaction that inserted the second row was 754
```

The insert and the call that reports the transaction id are in one `psql` command, which means they are one implicit transaction, which means the number that came back is the id of the transaction that wrote the second row. That number is going to be a recovery target later, and this is the honest way to get one: ask the transaction itself. A number read off a log line afterwards is the same thing, and a number guessed is not.

```console runnable
$ P1=$(psql -w -tAq -c "select pg_create_restore_point('r1')")
```

```console runnable
$ echo "the restore point r1 is at $P1"
the restore point r1 is at 0/3033A78
```

A named restore point is a record with a label in it and nothing else. The function returns the position where it was written, the name can be any string up to sixty-three characters, and the only thing the name is for is to be given back to `recovery_target_name` later. There is no catalog of restore points, nothing to list them, and nothing that stops two of them having the same name, in which case recovery stops at the first one it reaches.

This is the cheapest insurance in Postgres. One function call before a release, a schema migration, or a bulk delete, and the moment before it has a name.

```console runnable
$ psql -w -c "insert into t values (3, 'third')"
INSERT 0 1
```

```console runnable
$ P2=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ echo "the log is now at $P2"
the log is now at 0/3033B28
```

The current write position, which is the other kind of target and the most precise one. It is a position in the log rather than a moment in the day, so there is no question about clocks or time zones.

```console runnable
$ TS=$(psql -w -tAq -c "select now()")
```

```console runnable
$ echo "$TS" | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.+]+/<timestamp>/'
<timestamp>
```

The time, masked here because it is different in every run. This is the target the next section uses, and the reason to take it now rather than reading it off a clock later is that the server's clock is the one that matters: the timestamps recovery compares against are the ones in the commit records, written by the server, in the server's own time zone handling.

```console runnable
$ psql -w -c "delete from t"
DELETE 3
```

```console runnable
$ psql -w -c "insert into t values (4, 'after the mistake')"
INSERT 0 1
```

```console runnable
$ psql -w -c "select i, tag from t order by i"
 i |        tag        
---+-------------------
 4 | after the mistake
(1 row)
```

There is the afternoon. Three rows deleted by a statement with no `where` clause, one row written afterwards by somebody who had not noticed yet, and a table that now contains one row that should not be there and is missing three that should.

Nothing in the cluster is broken. The log contains every one of those changes, in order, with the commit records between them. The only thing wrong with this database is that it is in the state it is in, and recovery is the mechanism for choosing a different one.

```console runnable
$ P3=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
```

```console runnable
$ timeout 30 sh -c "until [ \"\$(psql -w -tAq -c 'select last_archived_wal from pg_stat_archiver')\" = $P3 ]; do sleep 0.2; done"; echo "archived $?"
archived 0
```

```console runnable
$ ls -1 arch
000000010000000000000001
000000010000000000000002
000000010000000000000002.00000028.backup
000000010000000000000003
```

A switch and a wait, so that the segment holding the whole story is in the archive rather than half-written in `pg_wal`. The archive now has the two segments from before the backup, the backup history file, and the segment with the afternoon in it.

That wait matters more here than it did in the previous lesson. A restore can only replay what the archive holds, so a segment that has not been archived yet is a segment of work that is not recoverable, and the last thing to do before restoring is to make sure the thing you are restoring to is actually there.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

The cluster stops. From here on it is a museum piece: everything the restore needs is in the backup and the archive, and nothing in this section touches the original data directory again. That is also how a real restore goes, because the usual reason for doing one is that the original is gone.

## Finding the moment

The target has to come from somewhere. In the exercise above the timestamp was recorded at the right moment, which never happens outside a lesson. What actually happens is that somebody notices the table is empty, and the question is when it happened.

```console runnable
$ pg_waldump arch/000000010000000000000003 2>/dev/null | grep 'desc: COMMIT' | sed -E 's/ len \(rec\/tot\): *[0-9]+\/ *[0-9]+,//; s/, prev [0-9A-F\/]+//; s/; inval msgs.*//; s/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+ UTC/<timestamp>/'
rmgr: Transaction tx:        752, lsn: 0/030332E8, desc: COMMIT <timestamp>
rmgr: Transaction tx:        753, lsn: 0/03033938, desc: COMMIT <timestamp>
rmgr: Transaction tx:        754, lsn: 0/030339E8, desc: COMMIT <timestamp>
rmgr: Transaction tx:        755, lsn: 0/03033B00, desc: COMMIT <timestamp>
rmgr: Transaction tx:        756, lsn: 0/03033BD0, desc: COMMIT <timestamp>
rmgr: Transaction tx:        757, lsn: 0/03033C88, desc: COMMIT <timestamp>
```

Six commit records, each with the transaction id that committed, the position of the record, and the moment it committed. The program is `pg_waldump` from the module on [[the-command-line-programs]], and it reads segments straight off the disk without a server, which is what you need when the server is the thing that has gone.

Those six transactions are the whole afternoon: the create table, the three inserts, the delete, and the insert after it. Reading down the list, the delete is one of the last two, and its commit record carries the moment it committed and the position it committed at. Either one can be copied straight into a recovery target, and the one to prefer is the position, because a timestamp has to be compared against the server's clock and a position is a position.

```console runnable
$ pg_waldump arch/000000010000000000000003 2>/dev/null | grep -c 'rmgr:'
150
```

A hundred and fifty records in the segment, of which six are commits. The rest are the rows themselves, the index entries, the restore point, and the log's own housekeeping, which is the arrangement the first lesson of this module measured.

## The restore, one step at a time

The next twenty commands are one restore. Nothing here is automated, because every one of these steps is a decision, and a restore script that hides them is a script nobody can debug at three in the morning.

```console runnable
$ cp -a bk/b1 rs1
```

A copy of the backup. The original backup is left alone, because a restore is the one operation where you may well want a second attempt at a different target, and a backup you have recovered into place is a backup you have spent.

```console runnable
$ printf "port = 5780\nunix_socket_directories = '/home/learner/lab/pr'\narchive_mode = off\nrestore_command = 'cp /home/learner/lab/pr/arch/%%f %%p'\nrecovery_target_time = '$TS'\n" >> rs1/postgresql.auto.conf
```

```console runnable
$ tail -5 rs1/postgresql.auto.conf | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.+]+/<timestamp>/'
port = 5780
unix_socket_directories = '/home/learner/lab/pr'
archive_mode = off
restore_command = 'cp /home/learner/lab/pr/arch/%f %p'
recovery_target_time = '<timestamp>'
```

Five settings appended to the copy's `postgresql.auto.conf`, which is the file `alter system` writes and is read last, so anything in it wins. Writing recovery settings here rather than into `postgresql.conf` keeps them separate from the configuration the cluster had before, and the module on [[configuration]] is where that precedence is worked out.

The port and the socket directory are only here because the original cluster is on this machine too. The `archive_mode = off` is more than housekeeping: a restored cluster that inherits the original's archive command will start archiving into the same directory the moment it is promoted, which is how two clusters come to be writing different histories into one archive. Turn it off, restore, and decide about archiving afterwards.

The `restore_command` is the mirror image of the archive command from the previous lesson. It is given `%f`, the name of the segment the server wants, and `%p`, the path it wants it at, and its job is to put the file there and return zero. A command that returns nonzero is not a failure in the way a failing archive command is; it is how recovery discovers that the archive has run out, so it has to be able to fail for a missing file and succeed for a present one, which `cp` does for free.

The target is the timestamp taken before the delete.

```console runnable
$ touch rs1/recovery.signal
```

```console runnable
$ ls -A rs1 | grep -E 'signal|backup_label'
backup_label
recovery.signal
```

An empty file called `recovery.signal`, and now the directory holds both of the files that change how a start behaves: the backup label that says where to begin, and the signal file that says to use the archive and the targets. Creating that file is the single step that turns a data directory into a restore.

```console runnable
$ pg_ctl -D rs1 -l rs1.log start | tail -1
server started
```

```console runnable
$ timeout 30 sh -c "until grep -q 'pausing at the end' rs1.log; do sleep 0.2; done"; echo "paused $?"
paused 0
```

```console runnable
$ grep -E 'interrupted|starting backup recovery|starting point-in-time|redo starts|restored log file|consistent recovery|stopping|pausing|HINT|ready to accept' rs1.log | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+( UTC|\+00)/<timestamp>/'
LOG:  database system was interrupted; last known up at <timestamp>
LOG:  starting backup recovery with redo LSN 0/2000028, checkpoint LSN 0/2000080, on timeline ID 1
LOG:  restored log file "000000010000000000000002" from archive
LOG:  starting point-in-time recovery to <timestamp>
LOG:  redo starts at 0/2000028
LOG:  restored log file "000000010000000000000003" from archive
LOG:  consistent recovery state reached at 0/2000120
LOG:  database system is ready to accept read-only connections
LOG:  recovery stopping before commit of transaction 756, time <timestamp>
LOG:  pausing at the end of recovery
HINT:  Execute pg_wal_replay_resume() to promote.
```

That is the whole of a point-in-time recovery, in eleven lines, and every one of them is worth reading.

The first says the cluster was interrupted and names the last time it was known to be up, which is the backup's start time. This is the same line a crashed cluster writes, because as far as the startup process is concerned a backup is a cluster that stopped without warning.

The second says backup recovery is starting and names the redo location, the checkpoint location, and the timeline, all three read out of `backup_label`.

The third is the `restore_command` working. The server asked for the segment holding the redo location, the command copied it in, and the server said so. There will be one of these lines per segment, and on a real restore of a hundred gigabytes of WAL there will be thousands.

The fourth is the line that says this is not an ordinary recovery: point-in-time recovery to a timestamp. A restore that does not log this line has no target, which means it is going to replay to the end of the archive, which means the signal file is there but the target is not.

Then redo starts, the second segment arrives, and the log says consistent recovery state reached. That sentence has a precise meaning: replay has passed the end of the backup, so every page in the cluster is now at least as new as the backup's stop location, and the database can be read without showing a torn state. Until that point the cluster is a pile of pages copied at different moments. After it, it is a database.

The line after it is the consequence: the server is ready to accept read-only connections. Recovery is still running and will keep running, and in the meantime anybody can connect and look.

Then recovery stops, before the commit of a transaction, naming it and the time it committed. This is the most useful line in the entire restore, because it says exactly which transaction was excluded. With a time target the server replays until it meets a commit record whose timestamp is past the target, and stops before applying it.

And then it pauses, with a hint naming the function that ends the pause. That is `recovery_target_action` at its default.

```console runnable
$ grep 'cannot stat' rs1.log | sed -E 's|/home/learner/lab/pr/arch/||'
cp: cannot stat '00000002.history': No such file or directory
cp: cannot stat '000000010000000000000004': No such file or directory
```

Two lines of stderr from `cp`, mixed into the log, and neither is a problem.

The first is the server asking for a timeline history file for timeline 2, which is the timeline it would be creating if it were promoted. There is no such file, because no cluster has ever created a timeline 2 in this archive, and the missing file is the answer to the question.

The second is the server asking for segment 4. There are only three. That failure is how recovery learns the archive has ended, and it is why a `restore_command` must return nonzero for a file it cannot produce. A command that returned zero and left the file missing, or that waited forever for a segment that is never coming, would turn the end of the archive into a hang.

This is the exact opposite of the rule for an archive command. An archive command must never lie about success. A restore command must be honest about failure.

```console runnable
$ psql -w -p 5780 -c "select pg_is_in_recovery() as in_recovery, pg_get_wal_replay_pause_state() as pause_state, pg_last_wal_replay_lsn() as replayed"
 in_recovery | pause_state | replayed  
-------------+-------------+-----------
 t           | paused      | 0/3033BD0
(1 row)
```

Three facts about a paused restore. The cluster is in recovery. The pause state is `paused`, which is one of three values the other two being `not paused` and `pause requested`. And the replay position is the last record applied, which is the commit before the delete.

```console runnable
$ psql -w -p 5780 -c "select i, tag from t order by i"
 i |  tag   
---+--------
 1 | first
 2 | second
 3 | third
(3 rows)
```

The three rows, as they were before the delete, in a cluster that is still in recovery and has not been promoted. This is the part of the mechanism people are most often surprised by: you can inspect the result of a restore before committing to it. If the target was wrong, nothing has happened yet that cannot be thrown away by stopping the server, deleting the directory, and copying the backup again.

```console runnable
$ psql -w -p 5780 -c "insert into t values (9, 'nope')"
ERROR:  cannot execute INSERT in a read-only transaction
```

And it is read-only, which is not a permission check but a property of the cluster. A cluster in recovery cannot be written to by anybody, including a superuser, because replay owns every page.

```console runnable
$ psql -w -p 5780 -tAq -c "select pg_wal_replay_resume()"
```

```console runnable
$ timeout 30 sh -c "until grep -q 'archive recovery complete' rs1.log; do sleep 0.2; done"; echo "promoted $?"
promoted 0
```

```console runnable
$ grep -E 'redo done|last completed transaction|new timeline|archive recovery complete|ready to accept connections' rs1.log | sed -E 's/ system usage.*//; s/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+( UTC|\+00)/<timestamp>/'
LOG:  redo done at 0/3033BD0
LOG:  last completed transaction was at log time <timestamp>
LOG:  selected new timeline ID: 2
LOG:  archive recovery complete
LOG:  database system is ready to accept connections
```

Resuming the pause promotes the cluster, and five lines say what that means.

Redo is done, at the position replay stopped at. The last completed transaction is named by its log time, which is the clock reading to quote when somebody asks how much was lost.

Then a new timeline is selected, with the number 2. This is the step that makes a restore a fork rather than a continuation: the cluster has chosen a point in the past and is about to write a history that diverges there. Timeline 1 still exists in the archive, in full, including the delete. Nothing has been erased.

Then archive recovery is complete and the cluster is ready for ordinary connections.

```console runnable
$ psql -w -p 5780 -c "select pg_is_in_recovery() as in_recovery"
 in_recovery 
-------------
 f
(1 row)
```

```console runnable
$ psql -w -p 5780 -c "select i, tag from t order by i"
 i |  tag   
---+--------
 1 | first
 2 | second
 3 | third
(3 rows)
```

```console runnable
$ ls -A rs1 | grep -E 'signal|backup_label'
backup_label.old
```

Out of recovery, three rows, and the signal file is gone. The server deleted it, which is what stops the next start doing all of this again, and renamed `backup_label` to `backup_label.old`, which is what stops the next start reading the backup's start location. Those two renames are the end of the restore.

```console runnable
$ cat rs1/pg_wal/00000002.history | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.+]+/<timestamp>/'
1	0/3033BD0	before <timestamp>
```

The timeline history file, which is one line per branch and is the cluster's own record of where it came from. It says that timeline 1 ran up to that position and that the branch happened before that timestamp. A cluster five restores deep has five lines here, and reading them backwards is how you work out which history a given data directory is living in.

```console runnable
$ ls -1 rs1/pg_wal
000000010000000000000003
00000002.history
000000020000000000000003
000000020000000000000004
archive_status
summaries
```

The restored cluster's `pg_wal`, which is worth a look because it has segments from two timelines in it. The segment from timeline 1 is the one recovery was replaying when it stopped. The two beginning with `00000002` are the new timeline, created at promotion. Any new WAL this cluster writes will be on timeline 2, with names nothing in timeline 1 can collide with, which is the whole reason timelines exist.

```console runnable
$ pg_controldata rs1 | grep -E 'Database cluster state|TimeLineID'
Database cluster state:               in production
Latest checkpoint's TimeLineID:       2
Latest checkpoint's PrevTimeLineID:   1
```

And the control file, read with the program from the module on [[the-command-line-programs]], agrees: in production, on timeline 2.

```console runnable
$ pg_ctl -D rs1 -m fast stop | tail -1
server stopped
```

## A helper for the rest of this lesson

Four more restores follow, and each needs the same four lines of setup. Rather than repeat them, the common part goes in a file.

```console runnable
$ printf "port = 5780\nunix_socket_directories = '/home/learner/lab/pr'\narchive_mode = off\nrestore_command = 'cp /home/learner/lab/pr/arch/%%f %%p'\n" > common.conf
```

```console runnable
$ cat common.conf
port = 5780
unix_socket_directories = '/home/learner/lab/pr'
archive_mode = off
restore_command = 'cp /home/learner/lab/pr/arch/%f %p'
```

```console runnable
$ printf '%s\n' '#!/bin/sh' 'D=$1; shift' 'rm -rf $D' 'cp -a /home/learner/lab/pr/bk/b1 $D' 'cat /home/learner/lab/pr/common.conf >> $D/postgresql.auto.conf' 'for V in "$@"; do echo "$V" >> $D/postgresql.auto.conf; done' 'touch $D/recovery.signal' 'pg_ctl -D $D -l $D.log -W start > /dev/null 2>&1' 'N=0' 'until grep -qE "pausing at the end|ready to accept connections|FATAL|shutdown at recovery" $D.log || [ $N -ge 90 ]; do sleep 0.5; N=$((N + 1)); done' > restore.sh
```

```console runnable
$ cat restore.sh
#!/bin/sh
D=$1; shift
rm -rf $D
cp -a /home/learner/lab/pr/bk/b1 $D
cat /home/learner/lab/pr/common.conf >> $D/postgresql.auto.conf
for V in "$@"; do echo "$V" >> $D/postgresql.auto.conf; done
touch $D/recovery.signal
pg_ctl -D $D -l $D.log -W start > /dev/null 2>&1
N=0
until grep -qE "pausing at the end|ready to accept connections|FATAL|shutdown at recovery" $D.log || [ $N -ge 90 ]; do sleep 0.5; N=$((N + 1)); done
```

A ten line script. It copies the backup, appends the common settings, appends whatever extra settings it was given as arguments, creates the signal file, starts the server without waiting, and then waits for the log to say one of four things: that it paused at the target, that it is accepting connections, that it failed, or that it shut down on purpose. Those four are every way a restore can end, which is why the wait has to look for all of them, and a wait that looked only for the server coming up would hang on three of the four.

## The five kinds of target

There are five, they are mutually exclusive, and each answers a different question.

A time answers when. A transaction id answers which statement. A log position answers exactly where. A name answers what somebody wrote down. And `immediate` answers neither, meaning stop as soon as the database is consistent and do not replay anything beyond the backup.

```console runnable
$ sh restore.sh rs2 "recovery_target = 'immediate'"
```

```console runnable
$ grep -E 'starting point-in-time|stopping|pausing|ready to accept' rs2.log
LOG:  starting point-in-time recovery to earliest consistent point
LOG:  recovery stopping after reaching consistency
LOG:  pausing at the end of recovery
LOG:  database system is ready to accept read-only connections
```

The log says recovery to the earliest consistent point, and then stopping after reaching consistency. No segment past the backup's own was needed, nothing from the afternoon was replayed, and the result is the cluster exactly as it was when the backup finished.

```console runnable
$ psql -w -p 5780 -c "select count(*) as tables_named_t from pg_class where relname = 't'"
 tables_named_t 
----------------
              0
(1 row)
```

Which is why there is no table. The backup was taken before the create, so a restore to `immediate` is a restore to a moment before this table existed at all.

This is the target to reach for when the question is whether the backup is any good. It is the cheapest possible restore, it reads no archive beyond the segments the backup already carries, and a backup that cannot reach consistency is a backup that cannot be used for anything, which is a thing worth learning on a Tuesday rather than during an incident.

```console runnable
$ pg_controldata rs2 | grep -E 'Database cluster state'
Database cluster state:               in archive recovery
```

The control file of a cluster in this state says `in archive recovery`, which is the third of the three values the module on crash recovery read out of this field. `in production` is a running cluster, `shut down` is a stopped one, and this is the one that means a restore is in progress.

```console runnable
$ pg_ctl -D rs2 -m fast stop | tail -1
server stopped
```

```console runnable
$ sh restore.sh rs3 "recovery_target_name = 'r1'" "recovery_target_action = 'promote'"
```

```console runnable
$ grep -E 'starting point-in-time|stopping|new timeline|archive recovery complete' rs3.log | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+(\+00| UTC)/<timestamp>/'
LOG:  starting point-in-time recovery to "r1"
LOG:  recovery stopping at restore point "r1", time <timestamp>
LOG:  selected new timeline ID: 2
LOG:  archive recovery complete
```

The name target, and the log quotes the name back. Recovery stopped at the restore point, which is a record in the log rather than a commit, so the wording is different from the time target: it stopped at the point, not before a transaction.

```console runnable
$ psql -w -p 5780 -c "select i, tag from t order by i"
 i |  tag   
---+--------
 1 | first
 2 | second
(2 rows)
```

Two rows, which is what the table held when the restore point was created. The third row was inserted after it.

This is the argument for restore points in one screen. Nobody had to find a timestamp, compare clocks, or read the log with `pg_waldump`. Somebody called a function before the dangerous thing, and the recovery target is the string they passed it.

```console runnable
$ cat rs3/pg_wal/00000002.history
1	0/3033A78	at restore point "r1"
```

The history file of this restore, which names the position and says the branch is at the restore point rather than before a timestamp. The cluster records what it was told.

```console runnable
$ pg_ctl -D rs3 -m fast stop | tail -1
server stopped
```

```console runnable
$ sh restore.sh rs4 "recovery_target_xid = '$X'" "recovery_target_inclusive = off" "recovery_target_action = 'promote'"
```

```console runnable
$ grep -E 'starting point-in-time|stopping' rs4.log | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+(\+00| UTC)/<timestamp>/'
LOG:  starting point-in-time recovery to XID 754
LOG:  recovery stopping before commit of transaction 754, time <timestamp>
```

```console runnable
$ psql -w -p 5780 -c "select i, tag from t order by i"
 i |  tag  
---+-------
 1 | first
(1 row)
```

A transaction id as the target, with `recovery_target_inclusive` turned off. The log says it stopped before the commit of that transaction, and the table holds one row: the transaction that wrote the second row was excluded.

```console runnable
$ pg_ctl -D rs4 -m fast stop | tail -1
server stopped
```

```console runnable
$ sh restore.sh rs5 "recovery_target_xid = '$X'" "recovery_target_action = 'promote'"
```

```console runnable
$ grep -E 'stopping' rs5.log | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+(\+00| UTC)/<timestamp>/'
LOG:  recovery stopping after commit of transaction 754, time <timestamp>
```

```console runnable
$ psql -w -p 5780 -c "select i, tag from t order by i"
 i |  tag   
---+--------
 1 | first
 2 | second
(2 rows)
```

The same target with the setting left at its default, and the log says after rather than before. Two rows, because the transaction that wrote the second one was applied.

That one word is the whole of `recovery_target_inclusive`, and it applies to the time, the log position and the transaction id. On means include the transaction at the target. Off means stop just short of it. For a time target the distinction is usually academic, since a timestamp rarely falls exactly on a commit. For a transaction id it decides whether the statement you identified as the problem is in the database you just restored, which makes off the value to use when the target is the bad transaction itself.

```console runnable
$ pg_ctl -D rs5 -m fast stop | tail -1
server stopped
```

## What the server does when it gets there

Recovery has reached the target. There are three things it can do, and `recovery_target_action` chooses.

The default is `pause`, which the first restore did: replay stops, the cluster stays in recovery, read-only connections keep working, and nothing is final until somebody calls the resume function. That is the right default because it makes the target reviewable.

The second is `promote`, which the last four restores used: finish, pick a new timeline, come up writable. It is what you want when you already know the target is correct, which in practice means the second attempt.

The third is `shutdown`, and it deserves a demonstration because its consequence catches people.

```console runnable
$ sh restore.sh rs6 "recovery_target_lsn = '$P2'" "recovery_target_action = 'shutdown'"
```

```console runnable
$ grep -E 'starting point-in-time|stopping|shutdown at recovery' rs6.log
LOG:  starting point-in-time recovery to WAL location (LSN) "0/3033B28"
LOG:  recovery stopping after WAL location (LSN) "0/3033B28"
LOG:  shutdown at recovery target
```

A log position as the target this time, and the server stopped after it and shut itself down. No promotion, no new timeline, no connections.

```console runnable
$ ls -A rs6 | grep -E 'signal|postmaster.pid'
recovery.signal
```

```console runnable
$ pg_ctl -D rs6 status; echo "exit $?"
pg_ctl: no server running
exit 3
```

And here is the catch. The signal file is still there, because the server never finished recovery and so never deleted it. `pg_ctl status` reports no server running and exits with 3.

A cluster in this state will do the entire recovery again the next time it is started, and shut down again at the same place, every time, for ever. That is not a bug: the point of `shutdown` is to leave a data directory that has been recovered to a target and not yet promoted, so that somebody can copy it, inspect it, or hand it to a tool before deciding. The way out is to say what should happen instead.

```console runnable
$ printf "recovery_target_action = 'promote'\n" >> rs6/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D rs6 -l rs6.log start | tail -1
server started
```

```console runnable
$ grep -E 'stopping|new timeline|archive recovery complete|ready to accept connections' rs6.log | tail -4
LOG:  recovery stopping after WAL location (LSN) "0/3033B28"
LOG:  selected new timeline ID: 2
LOG:  archive recovery complete
LOG:  database system is ready to accept connections
```

```console runnable
$ psql -w -p 5780 -c "select i, tag from t order by i"
 i |  tag   
---+--------
 1 | first
 2 | second
 3 | third
(3 rows)
```

```console runnable
$ ls -A rs6 | grep -cE 'recovery.signal'
0
```

```console runnable
$ pg_ctl -D rs6 -m fast stop | tail -1
server stopped
```

A second setting appended, a second start, and this time the target produced a promotion: the same stopping line as before, a new timeline, archive recovery complete, and a writable cluster with three rows. The signal file is gone, so the next start is an ordinary one.

Worth noticing is that the recovery ran twice, in full. With a hundred gigabytes of archive the `shutdown` action means paying for the replay once per attempt, which is the practical argument for using `pause` instead when the only thing you want is a look at the result.

## Four ways a restore goes wrong

Every failure below happens before the cluster has recovered anything, and all four are a `FATAL` in the log and a server that is not running. None of them can corrupt a backup, which is the one comforting thing about this section.

```console runnable
$ sh restore.sh rs7 "recovery_target_name = 'r1'" "recovery_target_xid = '$X'"
```

```console runnable
$ grep -E 'FATAL|DETAIL' rs7.log
FATAL:  multiple recovery targets specified
DETAIL:  At most one of "recovery_target", "recovery_target_lsn", "recovery_target_name", "recovery_target_time", "recovery_target_xid" may be set.
```

Two targets, and the server will not choose between them. The detail line lists all five settings it means, which makes it the best documentation of the group in the product. The reason this is an error rather than a precedence rule is that a cluster recovering to the wrong one of two targets looks exactly like a cluster recovering to the right one.

The trap it comes from is `postgresql.auto.conf`, since `alter system` appends, and a restore that has been attempted twice can easily have two different targets in that file with the second one silently winning in an ordinary setting and failing loudly here. Loudly is better.

```console runnable
$ sh restore.sh rs8 "recovery_target_lsn = '0/2000000'"
```

```console runnable
$ grep -E 'starting point-in-time|stopping|FATAL' rs8.log
LOG:  starting point-in-time recovery to WAL location (LSN) "0/2000000"
LOG:  recovery stopping after WAL location (LSN) "0/2000028"
FATAL:  requested recovery stop point is before consistent recovery point
```

A target before the backup even begins. The server replays, stops at the first position it can, and then says the requested stop point is before the consistent recovery point, which means the cluster never became a database and therefore nothing can be done with it.

The fix is never to adjust the target. It is to restore an older backup, which is the only thing that can reach a moment that old. A timestamp from last Tuesday restored onto a backup taken on Wednesday produces this message, and the sentence to remember is that a backup can only recover forwards.

```console runnable
$ sh restore.sh rs9 "recovery_target_time = '2030-01-01 00:00:00+00'"
```

```console runnable
$ grep -E 'starting point-in-time|consistent recovery|ready to accept|FATAL' rs9.log
LOG:  starting point-in-time recovery to 2030-01-01 00:00:00+00
LOG:  consistent recovery state reached at 0/2000120
LOG:  database system is ready to accept read-only connections
FATAL:  recovery ended before configured recovery target was reached
```

The other direction, and a different ending. The target is years in the future, so recovery replays everything it can find, reaches consistency, opens for read-only connections, runs out of archive, and only then reports that recovery ended before the configured target was reached.

The important detail is that this is a `FATAL` and not a warning. The server refuses to come up at a target it did not reach, because a cluster that stopped early is not the cluster that was asked for, and promoting it would create a timeline branching at a position nobody chose. The usual cause is not a date in 2030 but a target that is a few minutes past the last segment that actually made it to the archive, which is the same thing on a smaller scale.

```console runnable
$ sh restore.sh rsa "recovery_target_timeline = '2'"
```

```console runnable
$ grep -E 'FATAL' rsa.log
FATAL:  recovery target timeline 2 does not exist
```

A timeline that does not exist in this archive. The default for `recovery_target_timeline` is `latest`, which means the server reads the archive for history files and follows the highest-numbered branch it can find, and that default is almost always right. Setting the value by hand is for restoring from an archive that holds several branches, where the module on [[replication]] explains how more than one comes to be there, and an explicit number that nothing in the archive has heard of fails immediately, before any replay at all.

```console runnable
$ rm -rf rsb; cp -a bk/b1 rsb
```

```console runnable
$ cat common.conf >> rsb/postgresql.auto.conf
```

```console runnable
$ printf "recovery_target_name = 'r1'\n" >> rsb/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D rsb -l rsb.log start | tail -1
server started
```

```console runnable
$ grep -E 'starting backup recovery|starting point-in-time|restored log file|consistent recovery|ready to accept' rsb.log | sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.]+(\+00| UTC)/<timestamp>/'
LOG:  starting backup recovery with redo LSN 0/2000028, checkpoint LSN 0/2000080, on timeline ID 1
LOG:  consistent recovery state reached at 0/2000120
LOG:  database system is ready to accept connections
```

The fourth failure is the one that is not an error, which is what makes it the worst of them. Everything is in place except the signal file: the backup is there, the restore command is there, the target names a real restore point, and the server started without complaint.

Three log lines and the missing one is the point. Backup recovery started, consistency was reached, and the cluster came up. There is no line about point-in-time recovery, no line about a restored log file, and no mention of the target, because without `recovery.signal` the server never enters archive recovery: it replays only the WAL already present in the backup's own `pg_wal`, which with a streamed backup is just enough to reach consistency, and then it opens for business.

```console runnable
$ psql -w -p 5780 -c "select count(*) as tables_named_t from pg_class where relname = 't'"
 tables_named_t 
----------------
              0
(1 row)
```

```console runnable
$ ls -A rsb | grep -E 'signal|backup_label'
backup_label.old
```

So the result is a running, writable cluster at the moment the backup ended, with no table and no error anywhere, which somebody will promote to production before noticing that it has none of the last three weeks in it. The settings were all read and all ignored. Check for that file first.

## One command at the end

```console runnable
$ pg_ctl -D rsb -m fast stop | tail -1
server stopped
```

```console runnable
$ sh restore.sh rsc "recovery_target_name = 'r1'" "recovery_target_action = 'promote'" "recovery_end_command = 'echo done > /home/learner/lab/pr/end.txt'"
```

```console runnable
$ cat end.txt
done
```

```console runnable
$ ls -A rsc | grep -cE 'recovery.signal'
0
```

`recovery_end_command` is a single shell command run once, after recovery finishes and before the cluster is promoted. It gets no arguments and its exit status is logged and otherwise ignored.

It exists for cleanup: removing the restore directory a `restore_command` was copying out of, deleting a lock somebody else is waiting on, telling a monitoring system the restore is over. It is not a place to do anything the correctness of the restore depends on, both because a nonzero exit status does not stop the promotion and because it does not run at all if recovery ends in one of the four failures above.

```console runnable
$ pg_ctl -D rsc -m fast stop | tail -1
server stopped
```

## The same job in MySQL

MySQL does point-in-time recovery with the log from the previous lesson, and the shape of the job is the same: a backup, the log since it, and a stopping point. Everything else is different, including which log.

The redo log is not involved. It is recycled in place and can only ever roll a crashed server forward to its last commit. The log that can rebuild a database is the binary log, and the tool that replays it is a program that turns binary log files into SQL text.

A second server of its own, since the one this course has been using must not be reconfigured.

```console runnable
$ mkdir -p my
```

```console runnable
$ M=/home/learner/lab/pr/my
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=$M/data --log-error=$M/err.log > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=$M/data --port=3307 --socket=$M/s.sock --mysqlx=0 --pid-file=$M/pid --log-error=$M/err.log --log-bin=$M/binlog --server-id=7 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c "until [ -S $M/s.sock ]; do sleep 0.5; done"; echo "up $?"
up 0
```

```console runnable
$ mysql --socket=$M/s.sock -u root -t -e "select @@log_bin as log_bin, @@server_id as id"
+---------+------+
| log_bin | id   |
+---------+------+
|       1 |    7 |
+---------+------+
```

An initialised data directory, a server on port 3307 with its own socket, its own error log, and binary logging on with a server id. Binary logging is on by default in modern MySQL, so the flag here only moves the files somewhere this lab can read them.

```console runnable
$ mysql --socket=$M/s.sock -u root -e "create database shop"
```

```console runnable
$ mysql --socket=$M/s.sock -u root shop -e "create table t (i int primary key, tag varchar(20)); insert into t values (1, 'first'), (2, 'second')"
```

A database and a table with two rows, which is the state the backup is going to capture.

```console runnable
$ mysqldump --socket=$M/s.sock -u root --single-transaction --source-data=2 --databases shop > $M/dump.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -i 'CHANGE REPLICATION SOURCE' $M/dump.sql
-- CHANGE REPLICATION SOURCE TO SOURCE_LOG_FILE='binlog.000001', SOURCE_LOG_POS=857;
```

The backup is a dump rather than a copy of the files, and the two options on it are what make it usable for a restore to a point in time. The single transaction option takes the dump inside one consistent snapshot, and the source data option writes the binary log file name and position at that snapshot into the dump as a comment.

That commented line is the equivalent of `backup_label`: it says where in the log this backup sits, which is where replay has to start. Postgres puts it in a file inside the backup and the server reads it automatically. MySQL puts it in a comment and a human reads it.

```console runnable
$ mysql --socket=$M/s.sock -u root shop -e "insert into t values (3, 'third')"
```

```console runnable
$ mysql --socket=$M/s.sock -u root shop -e "insert into t values (4, 'fourth')"
```

```console runnable
$ mysql --socket=$M/s.sock -u root shop -e "drop table t"
```

More work, and then the mistake. Two rows inserted and then the table dropped.

```console runnable
$ mysql --socket=$M/s.sock -u root -t -e "show binary log status"
+---------------+----------+--------------+------------------+-------------------+
| File          | Position | Binlog_Do_DB | Binlog_Ignore_DB | Executed_Gtid_Set |
+---------------+----------+--------------+------------------+-------------------+
| binlog.000001 |     1633 |              |                  |                   |
+---------------+----------+--------------+------------------+-------------------+
```

```console runnable
$ mysql --socket=$M/s.sock -u root -e "show binlog events in 'binlog.000001'" | tail -12 | sed -E 's| /\* xid=[0-9]+ \*/||; s/table_id: [0-9]+/table_id: <id>/'
binlog.000001	857	Anonymous_Gtid	7	936	SET @@SESSION.GTID_NEXT= 'ANONYMOUS'
binlog.000001	936	Query	7	1011	BEGIN
binlog.000001	1011	Table_map	7	1066	table_id: <id> (shop.t)
binlog.000001	1066	Write_rows	7	1112	table_id: <id> flags: STMT_END_F
binlog.000001	1112	Xid	7	1143	COMMIT
binlog.000001	1143	Anonymous_Gtid	7	1222	SET @@SESSION.GTID_NEXT= 'ANONYMOUS'
binlog.000001	1222	Query	7	1297	BEGIN
binlog.000001	1297	Table_map	7	1352	table_id: <id> (shop.t)
binlog.000001	1352	Write_rows	7	1399	table_id: <id> flags: STMT_END_F
binlog.000001	1399	Xid	7	1430	COMMIT
binlog.000001	1430	Anonymous_Gtid	7	1507	SET @@SESSION.GTID_NEXT= 'ANONYMOUS'
binlog.000001	1507	Query	7	1633	use `shop`; DROP TABLE `t` /* generated by server */
```

The log's current position, and then the last twelve events in it, which is the clearest view of a binary log anybody gets. Each event has the file it is in, the position it starts at, its type, the server that wrote it, the position it ends at, and a description.

Reading up from the bottom: the drop is a query event at a position, preceded by an anonymous transaction marker. Before it, two groups that are each a begin, a table map saying which table the following rows belong to, a write rows event carrying the row images, and a commit. Those two groups are the two inserts.

The table map and write rows pair is what the row format means. The log does not say `insert into t values (3, 'third')`; it says these bytes, in this table. That is what makes replay safe when a statement would not be, since a statement containing `now()` or a random number would produce different rows on replay and a row image cannot.

```console runnable
$ Y1=$(grep -i 'CHANGE REPLICATION SOURCE' $M/dump.sql | sed -E "s/.*SOURCE_LOG_POS=([0-9]+).*/\1/")
```

```console runnable
$ Y2=$(mysql --socket=$M/s.sock -u root -NB -e "show binlog events in 'binlog.000001'" | grep -i 'drop table' | awk '{print $2}')
```

```console runnable
$ echo "the dump was taken at position $Y1 and the mistake begins at position $Y2"
the dump was taken at position 857 and the mistake begins at position 1507
```

Two positions pulled out mechanically: the dump's own position from the comment in the dump, and the position where the drop begins, taken from the event list by matching on the statement text. Those two numbers are the start and the end of what needs replaying, and the second one is exactly the kind of number the Postgres restore used as a log position target.

```console runnable
$ mysql --socket=$M/s.sock -u root -e "drop database shop"
```

```console runnable
$ mysql --socket=$M/s.sock -u root < $M/dump.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=$M/s.sock -u root shop -t -e "select * from t order by i"
+---+--------+
| i | tag    |
+---+--------+
| 1 | first  |
| 2 | second |
+---+--------+
```

The database dropped and the dump loaded back, which is the restore of the backup. Two rows, and the two good inserts are still missing, because a dump knows nothing about what happened after it was taken.

```console runnable
$ mysqlbinlog --start-position=$Y1 --stop-position=$Y2 --base64-output=DECODE-ROWS --verbose $M/binlog.000001 | grep -E '^### (INSERT|DELETE|UPDATE)|^###   @'
### INSERT INTO `shop`.`t`
###   @1=3
###   @2='third'
### INSERT INTO `shop`.`t`
###   @1=4
###   @2='fourth'
```

What the log holds between the two positions, decoded. Two inserts, with each column's value printed, and no sign of the drop because the range stops before it. Reading this before replaying it is the habit worth having: it is the only chance to see what is about to be applied.

```console runnable
$ mysqlbinlog --start-position=$Y1 --stop-position=$Y2 $M/binlog.000001 | mysql --socket=$M/s.sock -u root; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=$M/s.sock -u root shop -t -e "select * from t order by i"
+---+--------+
| i | tag    |
+---+--------+
| 1 | first  |
| 2 | second |
| 3 | third  |
| 4 | fourth |
+---+--------+
```

The same range piped into the client, and the table is whole again. Four rows, the drop never applied, and a recovery that was precise to one event.

The differences from Postgres are worth naming. The replay is a client applying SQL, not the server replaying its own log, so it goes through the parser, the permission checks and the triggers, and it can fail halfway and leave a partly applied state. There is no consistency point, no pause, no promotion, and no timeline, so nothing records that this database is a fork of another history. And the stopping point is a byte offset in a file or a timestamp, with a positional option on each end and a datetime option as the alternative, so the choice of target is coarser than the five kinds Postgres offers.

What MySQL gives in exchange is that the whole thing is text you can read and edit before applying, which is occasionally exactly what is needed, and that the unit of recovery can be one database or one table from a dump rather than the whole cluster.

```console runnable
$ mysqladmin --socket=$M/s.sock -u root shutdown; echo "exit $?"
exit 0
```

## And in SQLite

SQLite has no archive, no replay, and no recovery target. A database is a file, the log beside it is not a history, and the only point in time you can return to is a point at which somebody took a copy.

```console runnable
$ sqlite3 sl.db "pragma journal_mode = wal"
wal
```

```console runnable
$ sqlite3 sl.db "create table t (i integer primary key, tag text)"
```

```console runnable
$ python3 -c "import sqlite3; c = sqlite3.connect('sl.db'); c.executemany('insert into t values (?, ?)', [(i, 'row ' + str(i)) for i in range(1, 1001)]); c.commit(); print(c.execute('select count(*) from t').fetchone()[0])"
1000
```

```console runnable
$ sqlite3 sl.db ".backup b1.db"
```

```console runnable
$ python3 -c "import sqlite3; c = sqlite3.connect('sl.db'); c.executemany('insert into t values (?, ?)', [(i, 'row ' + str(i)) for i in range(1001, 1501)]); c.commit(); print(c.execute('select count(*) from t').fetchone()[0])"
1500
```

```console runnable
$ sqlite3 sl.db ".backup b2.db"
```

```console runnable
$ sqlite3 sl.db "delete from t"
```

A thousand rows, a copy, five hundred more rows, a second copy, and then the mistake.

```console runnable
$ sqlite3 sl.db "select count(*) from t"
0
```

```console runnable
$ sqlite3 b1.db "select count(*) from t"
1000
```

```console runnable
$ sqlite3 b2.db "select count(*) from t"
1500
```

Zero rows in the database, a thousand in the first copy, fifteen hundred in the second. Those are the three states that exist, and nothing can produce a fourth. There is no way to ask for the state at twelve hundred rows, because the only record of the rows between the copies was the database file itself, and it has moved on.

That is the whole difference. Postgres and MySQL both keep a log of changes that can be replayed to any point between two moments, so the granularity of recovery is one transaction. SQLite keeps no such log, so the granularity of recovery is however often you took a copy.

```console runnable
$ stat -c '%s %n' sl.db b1.db b2.db
32768 sl.db
24576 b1.db
32768 b2.db
```

```console runnable
$ sqlite3 b2.db "pragma journal_mode"
wal
```

```console runnable
$ sqlite3 b2.db "pragma integrity_check"
ok
```

The sizes, the journal mode of the copy, and an integrity check on it. The backup command produces a copy in the same journal mode as the original, through the engine rather than through the filesystem, and the check at the end is the one thing worth doing to any copy before trusting it.

The thing to carry out of this section is what it costs to want better. Continuous recovery for SQLite is not a setting; it is a process that watches the log file and ships its frames somewhere, and several exist as third-party tools. They work by doing what Postgres does, from the outside.

## What to remember

A point-in-time restore is a copy of the data directory, the WAL since it, and a target. Nothing else.

An empty file called `recovery.signal` in the data directory is what turns a start into a restore. Without it, every recovery setting is read and ignored, and the cluster comes up writable at the moment the backup ended with nothing in the log to say so.

The nine target settings are `postmaster` context, so a target is chosen before the server starts and cannot be changed while it recovers. `restore_command` and `recovery_end_command` are `sighup` and can be fixed mid-flight.

An archive command must never lie about success. A restore command must be honest about failure, because a nonzero exit status for a missing file is how recovery finds the end of the archive.

Five kinds of target and only one at a time: a timestamp, a transaction id, a log position, a restore point by name, and `immediate`. Two of them at once is a `FATAL` that names all five.

`recovery_target_inclusive` decides whether the transaction at the target is applied. Off is the value to use when the target is the bad transaction itself.

`pg_create_restore_point` before anything dangerous is the cheapest insurance in the product: it turns finding a target from an exercise in forensics into typing a name.

The target action decides the ending. `pause` keeps the cluster in recovery and read-only so the result can be inspected, `promote` finishes and takes a new timeline, and `shutdown` leaves the signal file in place so that every later start replays the whole archive again and shuts down again.

Promotion forks: a new timeline is selected, a history file records where the branch happened, and the old timeline stays in the archive in full. Nothing is erased by a restore.

A target before the backup's consistency point can never be reached, and the fix is an older backup rather than a different target. A target past the end of the archive is a `FATAL` at the end of the replay, not a cluster that comes up a bit early.

```quiz
id: pr-q1
question: A data directory copied from a base backup is started with a correct restore_command and recovery_target_name set, but no recovery.signal file. What happens?
options:
  - text: The cluster replays only the WAL inside the backup, comes up writable at the moment the backup ended, and ignores both settings
    correct: true
  - text: The server refuses to start, because a backup_label with no signal file is an error
    why: The label alone is a valid state. It means do backup recovery with whatever WAL is present.
  - text: The restore runs normally, since the signal file is only needed for a timeline change
    why: Without it the server never enters archive recovery at all, so the restore_command is never called.
  - text: The server logs a warning that the recovery settings have no effect
    why: There is no such warning. The absence of a point-in-time recovery line in the log is the only sign.
explain: Which makes a missing signal file the most dangerous failure in the lesson, because it is the only one that produces a running cluster.
```

```quiz
id: pr-q2
question: A restore_command is written as a script that waits until the requested segment appears, so that it never fails. What breaks?
options:
  - text: Recovery can no longer find the end of the archive, so it waits for ever at the last segment
    correct: true
  - text: Nothing, and it is more robust than a plain copy
    why: It is robust against a slow archive and fatal against a finished one. Recovery needs the failure.
  - text: The server treats the wait as a failure after a timeout and promotes
    why: There is no timeout on a restore command. The server waits as long as the command does.
  - text: The target is reached but the cluster cannot be promoted
    why: The target is only reached if replay gets there, and replay is blocked behind the command.
explain: A nonzero exit status for a segment the archive does not hold is the only way recovery learns there is no more log.
```

```quiz
id: pr-q3
question: Recovery is to be stopped just before the transaction that emptied a table, whose id is known. Which settings?
options:
  - text: recovery_target_xid set to that id, with recovery_target_inclusive off
    correct: true
  - text: recovery_target_xid set to that id, with the defaults
    why: The default is inclusive on, which applies the transaction at the target. The table would still be empty.
  - text: recovery_target_xid set to the id before it
    why: Transaction ids are assigned in order of start, not commit, so the previous number is not the previous commit.
  - text: recovery_target set to that id
    why: That setting takes only the word immediate. The id goes in recovery_target_xid.
explain: Which is why inclusive exists, since the target is usually the thing you want to exclude.
```

```quiz
id: pr-q4
question: What does the log line about a consistent recovery state being reached mean?
options:
  - text: Replay has passed the end of the backup, so no page is older than the backup's stop location and the database can be read
    correct: true
  - text: The recovery target has been reached
    why: That is a different line, and it names the target. Consistency usually comes long before it.
  - text: The cluster has been promoted and is writable
    why: It opens for read-only connections at that point. Promotion is later and logs its own lines.
  - text: Every segment in the archive has been restored
    why: It is the end of the backup, not the end of the archive.
explain: Before that point the data directory is pages copied at different moments; after it, it is a database.
```

```quiz
id: pr-q5
question: recovery_target_action is left at shutdown and the server reaches its target. What does the next start do?
options:
  - text: The whole recovery again, from the backup's redo point, ending in the same shutdown
    correct: true
  - text: Comes up writable, since recovery already finished once
    why: Recovery did not finish. It stopped at the target without promoting, so the signal file is still there.
  - text: Fails, because the signal file was deleted at the shutdown
    why: The file is deleted at the end of a completed recovery. A shutdown at the target is not one.
  - text: Resumes from where it shut down, applying nothing
    why: There is no saved position for a restore to resume from. The replay starts at the backup's redo point.
explain: Which is why pause is the better choice for inspecting a target, since it costs one replay rather than one per attempt.
```

```quiz
id: pr-q6
question: A restore is attempted with a recovery_target_time from three days before the base backup was taken. How does it fail?
options:
  - text: FATAL, saying the requested stop point is before the consistent recovery point
    correct: true
  - text: It succeeds, restoring the oldest state the backup can produce
    why: A cluster that never reached consistency is not a database, so the server will not open it.
  - text: FATAL, saying recovery ended before the target was reached
    why: That is the message for a target past the end of the archive, which is the opposite mistake.
  - text: The server ignores the target and replays to the end of the archive
    why: A target the server cannot honour is a refusal, never a different target.
explain: A backup can only recover forwards, so the answer is an older backup and never a different target.
```

```quiz
id: pr-q7
question: What does promotion at the end of a restore do to the archive the restore read from?
options:
  - text: Nothing, and the old timeline stays in it in full, including the transactions the restore excluded
    correct: true
  - text: Removes the segments past the recovery target, since they are now unreachable
    why: Recovery never writes to the archive. The segments stay exactly as they were.
  - text: Rewrites them under the new timeline's names
    why: The new timeline gets new segments for new work. Nothing is renamed.
  - text: Marks them as belonging to an abandoned branch
    why: There is no such mark. The history file in the restored cluster records the branch.
explain: Which is why a restore can be attempted again, at a different target, from the same archive.
```

```quiz
id: pr-q8
question: Where does a base backup record the position replay must start from?
options:
  - text: In backup_label inside the backup, which the server reads automatically on the first start
    correct: true
  - text: In the control file, which is updated when the backup finishes
    why: The control file in a backup is a copy of the original's and describes the original cluster.
  - text: Nowhere; the server starts from the oldest segment in the archive
    why: Starting earlier than the backup would mean replaying into pages that are already newer.
  - text: In the backup history file in the archive, which the server reads through the restore command
    why: That file is written for people to read. Nothing consults it automatically.
explain: Which is also why the first thing a completed restore does is rename that file, so the next start does not read it again.
```

```quiz
id: pr-q9
question: A MySQL point-in-time recovery replays a range of the binary log into the restored server. How does it differ from a Postgres restore of the same incident?
options:
  - text: The replay is a client applying SQL through the parser, so it can fail partway and nothing records that the database is a fork
    correct: true
  - text: It is the same mechanism with different file names
    why: Postgres replays its own log inside the server, below SQL, with a consistency point and a timeline.
  - text: It cannot exclude a single statement, only whole files
    why: Both ends of the range are a position or a timestamp, so one event is excludable.
  - text: It replays the redo log, which is MySQL's equivalent of WAL
    why: The redo log is recycled in place and only rolls a crashed server forward. The binary log is the one replayed.
explain: Which cuts both ways, since SQL text can be read and edited before it is applied.
```

```task
id: pr-point
title: "Back to the restore point"
goal: |
  In this folder, build a cluster on port 5781 with autovacuum off, archiving on into an arch directory, and a log prefix of nothing. Take a base backup into bk, write three rows, name a restore point, then write a fourth row and delete everything. Archive the segment, stop the cluster, and restore the backup into rs on port 5782 with that restore point as the target and promote as the action. Write four files.

  1. `before.txt` -- how many rows the restored cluster holds, the number only.
  2. `stopped.txt` -- the part of the log line that says where recovery stopped, from the word recovery to the closing quote of the name.
  3. `state.txt` -- the cluster state the control file reports for the restored cluster afterwards.
  4. `signal.txt` -- how many files in the restored data directory are named recovery.signal afterwards.
folder: /home/learner/lab/pr-lab/point
setup: |
  mkdir -p /home/learner/lab/pr-lab/point
  rm -f /home/learner/lab/pr-lab/point/before.txt /home/learner/lab/pr-lab/point/stopped.txt /home/learner/lab/pr-lab/point/state.txt /home/learner/lab/pr-lab/point/signal.txt
  for D in pg rs; do if [ -f /home/learner/lab/pr-lab/point/$D/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pr-lab/point/$D -m immediate stop > /dev/null 2>&1; fi; done
hints:
  - 'pg_basebackup needs the host, the port and -X stream, and the backup directory must not exist yet.'
  - 'pg_create_restore_point takes the name and returns the position it was written at.'
  - 'The restored cluster needs its own port and socket directory, archive_mode off, a restore_command that copies out of arch, the target and the action, all appended to postgresql.auto.conf before the first start.'
  - 'An empty file called recovery.signal in the copy is what makes the start a restore, and grep -o on the log is the clean way to take one phrase out of a line.'
checks:
  - name: what came back
    run: cd /home/learner/lab/pr-lab/point && test -s before.txt && cat before.txt
    expect: |
      3
  - name: where it stopped
    run: cd /home/learner/lab/pr-lab/point && test -s stopped.txt && cat stopped.txt
    expect: |
      recovery stopping at restore point "good"
  - name: and what it is now
    run: cd /home/learner/lab/pr-lab/point && test -s state.txt && cat state.txt
    expect: |
      in production
  - name: the file that is gone
    run: cd /home/learner/lab/pr-lab/point && test -s signal.txt && cat signal.txt
    expect: |
      0
timeout: 300
solution: |
  cd /home/learner/lab/pr-lab/point
  rm -f before.txt stopped.txt state.txt signal.txt
  for D in pg rs; do if [ -f $D/postmaster.pid ]; then pg_ctl -D $D -m immediate stop > /dev/null; fi; done
  rm -rf pg rs bk arch pg.log rs.log
  T=/home/learner/lab/pr-lab/point
  mkdir -p arch
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" "archive_mode = on" "archive_command = 'test ! -f $T/arch/%f && cp %p $T/arch/%f'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5781 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5781 PGDATABASE=postgres
  pg_basebackup -h $T -p 5781 -U learner -D bk -X stream -c fast
  psql -w -q -c "create table t (i int primary key, tag text)"
  psql -w -q -c "insert into t values (1, 'a'), (2, 'b'), (3, 'c')"
  psql -w -tAq -c "select pg_create_restore_point('good')" > /dev/null
  psql -w -q -c "insert into t values (4, 'd')"
  psql -w -q -c "delete from t"
  W=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
  timeout 60 sh -c "until [ \"\$(psql -w -tAq -c 'select last_archived_wal from pg_stat_archiver')\" = $W ]; do sleep 0.2; done"
  pg_ctl -D pg -m fast stop > /dev/null
  cp -a bk rs
  printf '%s\n' "port = 5782" "unix_socket_directories = '$T'" "archive_mode = off" "restore_command = 'cp $T/arch/%f %p'" "recovery_target_name = 'good'" "recovery_target_action = 'promote'" >> rs/postgresql.auto.conf
  touch rs/recovery.signal
  pg_ctl -D rs -l rs.log -W start > /dev/null 2>&1
  timeout 120 sh -c "until grep -q 'archive recovery complete' rs.log; do sleep 0.3; done"
  timeout 60 sh -c "until psql -w -p 5782 -tAq -c 'select 1' > /dev/null 2>&1; do sleep 0.3; done"
  psql -w -p 5782 -tAq -c "select count(*) from t" > before.txt
  grep -o 'recovery stopping at restore point "good"' rs.log | head -1 > stopped.txt
  pg_controldata rs | grep -o 'in production' > state.txt
  ls -A rs | grep -c 'recovery.signal' > signal.txt
  pg_ctl -D rs -m fast stop > /dev/null
```

```task
id: pr-kinds
title: "Three targets from one backup"
goal: |
  In this folder, build a cluster on port 5783 with autovacuum off, archiving on into arch, and a log prefix of nothing. Back it up into bk, then write one row, write a second row in a transaction whose id you capture, write a third row, archive the segment and stop. Restore the same backup three times on port 5784, one restore at a time: once to immediate and left at the default action, once to that transaction id with inclusive off and promote, and once to the same id with inclusive at its default and promote. Write four files.

  1. `immediate.txt` -- the log line from the first restore saying where it stopped, from the word recovery onwards.
  2. `paused.txt` -- what the first restore reports as its replay pause state.
  3. `without.txt` -- how many rows the inclusive off restore holds, the number only.
  4. `with.txt` -- how many rows the inclusive on restore holds, the number only.
folder: /home/learner/lab/pr-lab/kinds
setup: |
  mkdir -p /home/learner/lab/pr-lab/kinds
  rm -f /home/learner/lab/pr-lab/kinds/immediate.txt /home/learner/lab/pr-lab/kinds/paused.txt /home/learner/lab/pr-lab/kinds/without.txt /home/learner/lab/pr-lab/kinds/with.txt
  for D in pg r1 r2 r3; do if [ -f /home/learner/lab/pr-lab/kinds/$D/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pr-lab/kinds/$D -m immediate stop > /dev/null 2>&1; fi; done
hints:
  - 'An insert and a call to pg_current_xact_id in one psql command are one transaction, so the number that comes back is the id that wrote the row.'
  - 'The immediate target is the only one that goes in recovery_target itself, and at the default action the cluster stays in recovery.'
  - 'pg_get_wal_replay_pause_state answers while the cluster is still recovering, and errors once it has been promoted.'
  - 'Only one of the three restores can hold the port at a time, so stop each one before starting the next.'
checks:
  - name: the cheapest restore
    run: cd /home/learner/lab/pr-lab/kinds && test -s immediate.txt && cat immediate.txt
    expect: |
      recovery stopping after reaching consistency
  - name: and what it is doing
    run: cd /home/learner/lab/pr-lab/kinds && test -s paused.txt && cat paused.txt
    expect: |
      paused
  - name: short of the transaction
    run: cd /home/learner/lab/pr-lab/kinds && test -s without.txt && cat without.txt
    expect: |
      1
  - name: and including it
    run: cd /home/learner/lab/pr-lab/kinds && test -s with.txt && cat with.txt
    expect: |
      2
timeout: 300
solution: |
  cd /home/learner/lab/pr-lab/kinds
  rm -f immediate.txt paused.txt without.txt with.txt
  for D in pg r1 r2 r3; do if [ -f $D/postmaster.pid ]; then pg_ctl -D $D -m immediate stop > /dev/null; fi; done
  rm -rf pg r1 r2 r3 bk arch pg.log r1.log r2.log r3.log
  T=/home/learner/lab/pr-lab/kinds
  mkdir -p arch
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" "archive_mode = on" "archive_command = 'test ! -f $T/arch/%f && cp %p $T/arch/%f'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5783 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5783 PGDATABASE=postgres
  pg_basebackup -h $T -p 5783 -U learner -D bk -X stream -c fast
  psql -w -q -c "create table t (i int primary key, tag text)"
  psql -w -q -c "insert into t values (1, 'a')"
  X=$(psql -w -tAq -c "insert into t values (2, 'b'); select pg_current_xact_id()")
  psql -w -q -c "insert into t values (3, 'c')"
  W=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
  timeout 60 sh -c "until [ \"\$(psql -w -tAq -c 'select last_archived_wal from pg_stat_archiver')\" = $W ]; do sleep 0.2; done"
  pg_ctl -D pg -m fast stop > /dev/null
  printf '%s\n' "port = 5784" "unix_socket_directories = '$T'" "archive_mode = off" "restore_command = 'cp $T/arch/%f %p'" > common.conf
  cp -a bk r1
  cat common.conf >> r1/postgresql.auto.conf
  printf '%s\n' "recovery_target = 'immediate'" >> r1/postgresql.auto.conf
  touch r1/recovery.signal
  pg_ctl -D r1 -l r1.log -W start > /dev/null 2>&1
  timeout 120 sh -c "until grep -q 'pausing at the end' r1.log; do sleep 0.3; done"
  grep -o 'recovery stopping after reaching consistency' r1.log | head -1 > immediate.txt
  psql -w -p 5784 -tAq -c "select pg_get_wal_replay_pause_state()" > paused.txt
  pg_ctl -D r1 -m fast stop > /dev/null
  cp -a bk r2
  cat common.conf >> r2/postgresql.auto.conf
  printf '%s\n' "recovery_target_xid = '$X'" "recovery_target_inclusive = off" "recovery_target_action = 'promote'" >> r2/postgresql.auto.conf
  touch r2/recovery.signal
  pg_ctl -D r2 -l r2.log -W start > /dev/null 2>&1
  timeout 120 sh -c "until grep -q 'archive recovery complete' r2.log; do sleep 0.3; done"
  timeout 60 sh -c "until psql -w -p 5784 -tAq -c 'select 1' > /dev/null 2>&1; do sleep 0.3; done"
  psql -w -p 5784 -tAq -c "select count(*) from t" > without.txt
  pg_ctl -D r2 -m fast stop > /dev/null
  cp -a bk r3
  cat common.conf >> r3/postgresql.auto.conf
  printf '%s\n' "recovery_target_xid = '$X'" "recovery_target_action = 'promote'" >> r3/postgresql.auto.conf
  touch r3/recovery.signal
  pg_ctl -D r3 -l r3.log -W start > /dev/null 2>&1
  timeout 120 sh -c "until grep -q 'archive recovery complete' r3.log; do sleep 0.3; done"
  timeout 60 sh -c "until psql -w -p 5784 -tAq -c 'select 1' > /dev/null 2>&1; do sleep 0.3; done"
  psql -w -p 5784 -tAq -c "select count(*) from t" > with.txt
  pg_ctl -D r3 -m fast stop > /dev/null
```

```task
id: pr-wrong
title: "Four refusals"
goal: |
  In this folder, build a cluster on port 5785 with autovacuum off, archiving on into arch, and a log prefix of nothing. Back it up into bk, write a few rows, name a restore point, archive the segment and stop. Then make four restore attempts on port 5786 from that one backup, one at a time, and write the one line each leaves behind.

  1. `two.txt` -- the refusal when two different kinds of target are set at once, the sentence only.
  2. `early.txt` -- the refusal when the target is a log position before the backup, the sentence only.
  3. `late.txt` -- the refusal when the target is a time the archive never reaches, the sentence only.
  4. `nosignal.txt` -- how many lines about a restored log file appear in the log of a start with every setting in place except the signal file.
folder: /home/learner/lab/pr-lab/wrong
setup: |
  mkdir -p /home/learner/lab/pr-lab/wrong
  rm -f /home/learner/lab/pr-lab/wrong/two.txt /home/learner/lab/pr-lab/wrong/early.txt /home/learner/lab/pr-lab/wrong/late.txt /home/learner/lab/pr-lab/wrong/nosignal.txt
  for D in pg r1 r2 r3 r4; do if [ -f /home/learner/lab/pr-lab/wrong/$D/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pr-lab/wrong/$D -m immediate stop > /dev/null 2>&1; fi; done
hints:
  - 'All three refusals are FATAL lines, so grep -o on the part after the level gives the sentence on its own.'
  - 'A log position of 0/2000000 is before the redo point of a backup taken on a fresh cluster.'
  - 'A target time in 2030 is one the archive will never reach, and the refusal comes after the replay rather than before it.'
  - 'The fourth attempt is the same as a working restore with the touch left out, and grep -c counts the lines that are missing.'
checks:
  - name: two targets
    run: cd /home/learner/lab/pr-lab/wrong && test -s two.txt && cat two.txt
    expect: |
      multiple recovery targets specified
  - name: too far back
    run: cd /home/learner/lab/pr-lab/wrong && test -s early.txt && cat early.txt
    expect: |
      requested recovery stop point is before consistent recovery point
  - name: too far forward
    run: cd /home/learner/lab/pr-lab/wrong && test -s late.txt && cat late.txt
    expect: |
      recovery ended before configured recovery target was reached
  - name: and the one that said nothing
    run: cd /home/learner/lab/pr-lab/wrong && test -s nosignal.txt && cat nosignal.txt
    expect: |
      0
timeout: 300
solution: |
  cd /home/learner/lab/pr-lab/wrong
  rm -f two.txt early.txt late.txt nosignal.txt
  for D in pg r1 r2 r3 r4; do if [ -f $D/postmaster.pid ]; then pg_ctl -D $D -m immediate stop > /dev/null; fi; done
  rm -rf pg r1 r2 r3 r4 bk arch pg.log r1.log r2.log r3.log r4.log
  T=/home/learner/lab/pr-lab/wrong
  mkdir -p arch
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" "archive_mode = on" "archive_command = 'test ! -f $T/arch/%f && cp %p $T/arch/%f'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5785 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5785 PGDATABASE=postgres
  pg_basebackup -h $T -p 5785 -U learner -D bk -X stream -c fast
  psql -w -q -c "create table t (i int primary key, tag text)"
  psql -w -q -c "insert into t values (1, 'a'), (2, 'b')"
  psql -w -tAq -c "select pg_create_restore_point('good')" > /dev/null
  W=$(psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())")
  timeout 60 sh -c "until [ \"\$(psql -w -tAq -c 'select last_archived_wal from pg_stat_archiver')\" = $W ]; do sleep 0.2; done"
  pg_ctl -D pg -m fast stop > /dev/null
  printf '%s\n' "port = 5786" "unix_socket_directories = '$T'" "archive_mode = off" "restore_command = 'cp $T/arch/%f %p'" > common.conf
  cp -a bk r1
  cat common.conf >> r1/postgresql.auto.conf
  printf '%s\n' "recovery_target_name = 'good'" "recovery_target_lsn = '0/3000000'" >> r1/postgresql.auto.conf
  touch r1/recovery.signal
  pg_ctl -D r1 -l r1.log -W start > /dev/null 2>&1
  timeout 60 sh -c "until grep -q FATAL r1.log; do sleep 0.3; done"
  grep -o 'multiple recovery targets specified' r1.log | head -1 > two.txt
  cp -a bk r2
  cat common.conf >> r2/postgresql.auto.conf
  printf '%s\n' "recovery_target_lsn = '0/2000000'" >> r2/postgresql.auto.conf
  touch r2/recovery.signal
  pg_ctl -D r2 -l r2.log -W start > /dev/null 2>&1
  timeout 60 sh -c "until grep -q FATAL r2.log; do sleep 0.3; done"
  grep -o 'requested recovery stop point is before consistent recovery point' r2.log | head -1 > early.txt
  cp -a bk r3
  cat common.conf >> r3/postgresql.auto.conf
  printf '%s\n' "recovery_target_time = '2030-01-01 00:00:00+00'" >> r3/postgresql.auto.conf
  touch r3/recovery.signal
  pg_ctl -D r3 -l r3.log -W start > /dev/null 2>&1
  timeout 60 sh -c "until grep -q FATAL r3.log; do sleep 0.3; done"
  grep -o 'recovery ended before configured recovery target was reached' r3.log | head -1 > late.txt
  cp -a bk r4
  cat common.conf >> r4/postgresql.auto.conf
  printf '%s\n' "recovery_target_name = 'good'" >> r4/postgresql.auto.conf
  pg_ctl -D r4 -l r4.log -W start > /dev/null 2>&1
  timeout 60 sh -c "until grep -q 'ready to accept connections' r4.log; do sleep 0.3; done"
  grep -c 'restored log file' r4.log > nosignal.txt
  pg_ctl -D r4 -m fast stop > /dev/null
```
