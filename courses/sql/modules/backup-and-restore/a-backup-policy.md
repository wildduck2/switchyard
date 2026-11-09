---
id: a-backup-policy
title: "A backup policy"
summary: "Start from two numbers, measure what each kind of backup costs on your own database, and write down the schedule, the retention and the proof."
minutes: 50
objectives:
  - "State a recovery point and a recovery time objective, and name what decides each one"
  - "Measure what a dump, a full copy, an incremental and a day of log cost on one database"
  - "Write a nightly script that takes a backup, verifies it and leaves a record behind"
  - "Prune backups by age and the archive by position, and say why those are different operations"
  - "Name the things a backup policy does not cover, and what to do about each"
---

Every lesson in this module so far has been a program. This one is the decision the programs serve, and it starts with two numbers rather than a command.

The first is how much work you may lose, which is the recovery point. The second is how long you may be down, which is the recovery time. Neither is a technical question and neither has a right answer, but until somebody states them out loud, every argument about backups is an argument about taste.

On this server, four settings decide the first number.

```console runnable
$ psql -w -c "select name, setting, unit from pg_settings where name in ('wal_level', 'archive_mode', 'archive_timeout', 'synchronous_commit') order by name"
        name        | setting | unit 
--------------------+---------+------
 archive_mode       | on      | 
 archive_timeout    | 60      | s
 synchronous_commit | on      | 
 wal_level          | replica | 
(4 rows)
```

Four decisions in four rows. The log level has to be replica or above, or the log does not describe enough to replay. Archiving has to be on, or every segment is recycled where it lies and nothing leaves the machine. The timeout is the longest a commit can sit in a segment that has not filled. And the commit setting decides whether a commit has reached the disk before the client is told it happened, which is the one of the four that is about losing a transaction to a crash rather than to a lost machine.

```console runnable
$ psql -w -tAq -c "select current_setting('archive_timeout') || ' is the longest a commit can sit in a segment that is not full'"
1min is the longest a commit can sit in a segment that is not full
```

The archive timeout is the one to read twice. A segment is archived when it fills, and if it does not fill, it is archived anyway when that long has passed. So the worst case loss on this cluster is a minute of commits plus whatever is in flight, and if the number in your policy is smaller than that, the setting is where you change it and not the schedule. What that log is then replayed into, and how a moment in the past is chosen, is the subject of [[durability-and-recovery]]; this lesson is about keeping enough of it, for long enough, to have the choice.

The second number, the recovery time, is decided by what you took and how big it is, which is the rest of this lesson.

## A database to measure

Nothing about a policy can be decided from somebody else's numbers, so the first thing to do is measure your own. This lab is half a million orders.

```console runnable
$ psql -w -c "select count(*) as rows, pg_size_pretty(pg_database_size('shop')) as database_size from orders" -d shop
  rows  | database_size 
--------+---------------
 500000 | 54 MB
(1 row)
```

```console runnable
$ du -sk pg | awk '{printf "%.0f MB the whole cluster on disk\n", $1 / 1024}'
189 MB the whole cluster on disk
```

The cluster is three and a half times the size of the database, which is the catalogs and the log and the free space, and it is the number that matters for a physical copy.

```console runnable
$ psql -w -tAq -c "select current_setting('wal_segment_size')"
16MB
```

A segment is sixteen megabytes, which is the unit the archive is counted in and the number to multiply by later.

## What one night costs

Four measurements, taken on the same database within a minute of each other. A dump first.

```console runnable
$ mkdir -p m dumps
```

```console runnable
$ pg_dump -d shop -F c -f dumps/night.dump; echo "exit $?"
exit 0
```

```console runnable
$ ls -l dumps/night.dump | awk '{printf "%.1f MB a custom format dump of the whole database\n", $5 / 1048576}'
3.8 MB a custom format dump of the whole database
```

Four megabytes, because a dump is a description of the rows and the rows compress.

```console runnable
$ pg_basebackup -c fast -D m/full > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ du -sk m/full | awk '{printf "%.0f MB a full physical copy\n", $1 / 1024}'
93 MB a full physical copy
```

Ninety three megabytes for the same data, because a copy is the pages and the catalogs and the empty space and the whole of every other database in the cluster. That is twenty five times the dump, for the same rows.

```console runnable
$ psql -w -q -d shop -c "insert into orders (day, cents, note) select current_date, g, 'new note ' || g from generate_series(1, 5000) g"
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal()" > /dev/null
```

```console runnable
$ pg_basebackup -c fast -D m/inc1 --incremental=m/full/backup_manifest > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ du -sk m/inc1 | awk '{printf "%.0f MB an incremental taken after five thousand rows\n", $1 / 1024}'
24 MB an incremental taken after five thousand rows
```

An incremental taken after five thousand new rows is twenty four megabytes, which looks like a lot for five thousand rows and is not about the rows at all. Every unchanged file is present as a twelve byte stub, and the files that did change were sent whole blocks at a time, and the catalogs of a freshly loaded cluster move more than you would think. On a real database that is mostly idle between nights, this is the number that makes a nightly physical backup affordable.

Then the log, which is the part nobody measures until the disk fills.

```console runnable
$ psql -w -tAq -c "select pg_current_wal_lsn()" > p1.txt
```

```console runnable
$ psql -w -q -d shop -c "do 'begin for i in 1..1000 loop update orders set cents = cents + 1 where id = i; commit; end loop; end'"
```

```console runnable
$ psql -w -tAq -c "select pg_current_wal_lsn()" > p2.txt
```

```console runnable
$ psql -w -tAq -c "select round(pg_wal_lsn_diff('$(cat p2.txt)', '$(cat p1.txt)') / 1000.0 / 1024, 1) || ' kB of log for every commit'"
0.8 kB of log for every commit
```

A thousand single row transactions, and the log is not quite a kilobyte for each of them. That number is worth measuring on your own server, because it is the one that decides the archive, and it is the one that varies most between applications.

```console runnable
$ psql -w -tAq -c "select round(0.8 * 10 * 86400 / 1024) || ' MB of log in a day at ten commits a second'"
675 MB of log in a day at ten commits a second
```

```console runnable
$ psql -w -tAq -c "select round(0.8 * 10 * 86400 / 1024 / 16) || ' segments of sixteen megabytes in that day'"
42 segments of sixteen megabytes in that day
```

```console runnable
$ psql -w -c "with p (policy, mb) as (values ('fourteen nightly dumps', 3.8 * 14), ('two weekly fulls', 93.0 * 2), ('twelve nightly incrementals', 26.0 * 12), ('fourteen days of log', 675.0 * 14)) select policy, round(mb) as mb, round(mb / 1024.0, 1) as gb from p"
           policy            |  mb  | gb  
-----------------------------+------+-----
 fourteen nightly dumps      |   53 | 0.1
 two weekly fulls            |  186 | 0.2
 twelve nightly incrementals |  312 | 0.3
 fourteen days of log        | 9450 | 9.2
(4 rows)
```

```console runnable
$ psql -w -tAq -c "select round((93.0 * 2 + 26.0 * 12 + 675.0 * 14) / 1024.0, 1) || ' GB for the whole of the second policy, of which the log is ' || round(675.0 * 14 / (93.0 * 2 + 26.0 * 12 + 675.0 * 14) * 100) || ' per cent'"
9.7 GB for the whole of the second policy, of which the log is 95 per cent
```

That table is the whole argument about retention in four lines. Fourteen nights of dumps is fifty three megabytes, and cannot give you a moment in the past. Two weekly fulls and twelve nightly incrementals is half a gigabyte. Fourteen days of log, at a rate most people would call modest, is nine gigabytes, and is ninety five per cent of the bill.

Which is why the archive almost always has a shorter retention than the backups. Keeping a month of backups and a week of log is a perfectly ordinary policy, and it means the oldest thing you can restore to is the oldest backup, while the moment in the past you can choose only goes back a week.

## The archive is already running

The loss window is the archive, and the archive on this cluster has been running since the load.

```console runnable
$ test "$(ls arch | wc -l)" -gt 0 && echo "the archive has segments in it already, written by the load"
the archive has segments in it already, written by the load
```

```console runnable
$ psql -w -t -c "select archived_count > 0 as archiving, failed_count, last_archived_wal is not null as has_a_last from pg_stat_archiver"
 t         |            0 | t
```

```console runnable
$ psql -w -tAq -c "select now() - last_archived_time < interval '5 minutes' as archived_recently from pg_stat_archiver"
t
```

Three things to look at in that row, and they are the three things a monitoring check looks at. The archived count is above zero, so archiving has happened at all. The failed count is zero, so it is not failing. And the last archived segment is not null, so there is something to compare against the clock, which is the next line and the one that answers the only question that matters, which is whether the archive is keeping up right now.

Each of the backups taken so far left something in the archive besides segments.

```console runnable
$ timeout 90 sh -c 'until [ "$(ls /home/learner/lab/bp/arch | grep -c ".backup$")" -ge 2 ]; do sleep 1; done'; echo "both of them are in the archive"
both of them are in the archive
```

```console runnable
$ ls arch | grep -c '.backup$'
2
```

```console runnable
$ grep 'START WAL LOCATION' m/full/backup_label
START WAL LOCATION: 0/7000028 (file 000000010000000000000007)
```

```console runnable
$ cat "arch/$(ls arch | grep '.backup$' | sort | head -1)" | sed -E 's/(TIME: ).*/\1<when>/' | sed -E 's|0/[0-9A-F]+|0/<position>|g'
START WAL LOCATION: 0/<position> (file 000000010000000000000007)
STOP WAL LOCATION: 0/<position> (file 000000010000000000000007)
CHECKPOINT LOCATION: 0/<position>
BACKUP METHOD: streamed
BACKUP FROM: primary
START TIME: <when>
LABEL: pg_basebackup base backup
START TIMELINE: 1
STOP TIME: <when>
STOP TIMELINE: 1
```

That is the backup history file, and it is the one file in the archive that is worth reading by hand. It is written when a backup finishes, it is named after the position the backup started at, and its ten lines are the same seven the label held plus the stop position, the stop time and the stop timeline. On a server where somebody takes backups without telling anybody, these files are the record of who took what and when, and they are the thing to list when you want to know whether last Tuesday's backup really happened.

## A schedule you can read

A policy that lives in somebody's head is not a policy. This is the whole of a nightly backup, in eight lines.

```console runnable
$ printf '%s\n' '#!/bin/sh' 'set -e' 'N=$1' 'B=/home/learner/lab/bp/backups' 'if [ -d $B/latest ]; then pg_basebackup -c fast -D $B/night$N --incremental=$B/latest/backup_manifest; else pg_basebackup -c fast -D $B/night$N; fi' 'pg_verifybackup $B/night$N' 'rm -f $B/latest' 'ln -s $B/night$N $B/latest' 'echo "night $N done"' > nightly.sh
```

```console runnable
$ cat nightly.sh
#!/bin/sh
set -e
N=$1
B=/home/learner/lab/bp/backups
if [ -d $B/latest ]; then pg_basebackup -c fast -D $B/night$N --incremental=$B/latest/backup_manifest; else pg_basebackup -c fast -D $B/night$N; fi
pg_verifybackup $B/night$N
rm -f $B/latest
ln -s $B/night$N $B/latest
echo "night $N done"
```

Read it as four decisions rather than eight lines. The first backup of the chain is a full one and every later one is incremental against whatever the link points at, which is how one script covers both cases. The checkpoint is immediate, because a spread checkpoint means the backup starts some minutes from now and a nightly job has no reason to wait. Every backup is verified before it is called a backup, which is the step people leave out and the reason the previous lesson exists. And the link is moved only after the verification passed, so a failed night leaves the link pointing at the last good backup and tomorrow's incremental is taken against something that is known to be sound.

```console runnable
$ sh nightly.sh 1; echo "exit $?"
backup successfully verified
night 1 done
exit 0
```

Three nights, with a day of work between them.

```console runnable
$ psql -w -q -d shop -c "insert into orders (day, cents, note) select current_date, g, 'tuesday ' || g from generate_series(1, 5000) g"
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal()" > /dev/null
```

```console runnable
$ sh nightly.sh 2; echo "exit $?"
backup successfully verified
night 2 done
exit 0
```

```console runnable
$ psql -w -q -d shop -c "insert into orders (day, cents, note) select current_date, g, 'wednesday ' || g from generate_series(1, 5000) g"
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal()" > /dev/null
```

```console runnable
$ sh nightly.sh 3; echo "exit $?"
backup successfully verified
night 3 done
exit 0
```

```console runnable
$ du -sk backups/night1 backups/night2 backups/night3 | awk '{printf "%.0f MB %s\n", $1 / 1024, $2}'
93 MB backups/night1
24 MB backups/night2
24 MB backups/night3
```

```console runnable
$ ls -l backups/latest | awk '{print $9, $10, $11}'
backups/latest -> /home/learner/lab/bp/backups/night3
```

Ninety three megabytes and then twenty four and twenty four. That is the shape every incremental policy has, and the ratio on a real database is usually far better than this one, because this lab changed five thousand rows out of half a million between nights and most databases change less.

```console runnable
$ find backups/night3 -name 'INCREMENTAL*' | wc -l
880
```

```console runnable
$ find backups/night1 -name 'INCREMENTAL*' | wc -l
0
```

Eight hundred and eighty stub files in the third night and none in the first, which is the difference between an incremental backup and a full one stated as a count. Every one of those stubs is a file that was not sent, and every one of them is a file that the combine will have to find in an earlier backup.

## The weekly restore test

A backup nobody has restored is a hypothesis. The verification in the nightly script answers whether the bytes are the bytes the server wrote, which is worth having and is not the same question as whether a server will start on them.

So once a week, the chain gets put back together and started.

```console runnable
$ pg_combinebackup -o rs backups/night1 backups/night2 backups/night3 > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ du -sk rs | awk '{printf "%.0f MB the three of them put together\n", $1 / 1024}'
94 MB the three of them put together
```

```console runnable
$ find rs -name 'INCREMENTAL*' | wc -l
0
```

Ninety four megabytes and no stubs left, which is a complete backup again and not an incremental of anything. Note what that command needed, because it is the cost of the whole arrangement: every night of the chain present on disk at once, and read in order.

```console runnable
$ printf '%s\n' "port = 5882" "unix_socket_directories = '/home/learner/lab/bp'" "archive_mode = off" >> rs/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D rs -l rs.log start | tail -1
server started
```

```console runnable
$ timeout 90 sh -c 'until psql -w -p 5882 -c "select 1" > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

```console runnable
$ grep -E "redo starts at|consistent recovery state reached|ready to accept connections" rs.log | sed -E 's|0/[0-9A-F]{7,8}|0/<position>|'
LOG:  redo starts at 0/<position>
LOG:  consistent recovery state reached at 0/<position>
LOG:  database system is ready to accept connections
```

Those three lines are the restore. Redo starts where the label said it would, the pages stop being a mixture of ages at the consistent recovery point, and the server is ready. A restore test that ends with those three lines in a log and a port that answers has established more than any amount of reading the backup directory.

```console runnable
$ psql -w -p 5882 -d shop -c "select count(*) as rows, sum(cents) as total from orders"
  rows  |   total   
--------+-----------
 515000 | 312159000
(1 row)
```

Five hundred and fifteen thousand rows, which is the five hundred thousand the load made plus the ten thousand the two nights of work added, and a total that can be compared against the source.

```console runnable
$ psql -w -p 5882 -d shop -tAq -c "select 'restore test passed, ' || count(*) || ' rows, ' || pg_size_pretty(pg_database_size('shop')) from orders" > backups/restore-test.txt
```

```console runnable
$ cat backups/restore-test.txt
restore test passed, 515000 rows, 55 MB
```

That file is the part of a restore test that outlives the restore. The copy is going to be thrown away in a minute, and what is left behind is one line with a date on it saying what was restored and how much of it came back. A directory of those lines is the answer to the question an auditor asks and the question you ask yourself at two in the morning, which is when this last worked.

While the copy is running, it is also the only safe place to run the expensive checks.

```console runnable
$ psql -w -p 5882 -d shop -q -c "create extension amcheck"
```

```console runnable
$ psql -w -p 5882 -d shop -tAq -c "select 'consistent' as verdict from (select bt_index_check('orders_pkey')) t"
consistent
```

```console runnable
$ psql -w -p 5882 -d shop -tAq -c "select count(*) as problems from verify_heapam('orders')"
0
```

```console runnable
$ pg_ctl -D rs -m fast stop | tail -1
server stopped
```

```console runnable
$ rm -rf rs
```

The recovery time, the second of the two numbers at the top of this lesson, is what that section measured. It was seconds here because the database is small, and on a large one the part that takes the time is not the copy at all.

```console runnable
$ pg_restore -l dumps/night.dump | grep -cE '(INDEX|CONSTRAINT) '
2
```

Two index and constraint entries in the dump of this database. On a large one that number is in the hundreds, and a restore from a logical dump has to build every one of them, which is the difference between a physical restore that starts in a minute and a logical restore that starts tomorrow afternoon. If your recovery time objective is an hour, a nightly dump of a large database does not meet it, whatever its retention says.

```console runnable
$ pg_verifybackup backups/night2 > /dev/null 2>&1; echo "exit $?"
exit 0
```

And the last thing the weekly test does is verify a backup in the middle of the chain, because the chain is only as good as its weakest link, and a damaged night two makes night three worthless whatever its own manifest says.

## Retention, and the chain

Retention of the backups is the easy half, because a backup is a directory and a directory has an age.

```console runnable
$ touch -d '2026-09-28' backups/night1
```

```console runnable
$ find backups -maxdepth 1 -name 'night*' -mtime +14
backups/night1
```

```console runnable
$ find backups -maxdepth 1 -name 'night*' -mtime -14 | sort
backups/night2
backups/night3
```

That is the whole of a retention rule, and the two directions are worth having side by side, because the first is what the nightly script deletes and the second is what a monitoring check counts. A policy of fourteen days is a find with that number in it, and the only decision in it is the number.

The chain is the hard half, and it has two failure modes which are both worth seeing once.

```console runnable
$ pg_combinebackup -o bad1 backups/night1 backups/night3 > c1.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's|0/[0-9A-F]+|0/<position>|g' c1.txt
pg_combinebackup: error: backup at "backups/night1" starts at LSN 0/<position>, but expected 0/<position>
```

That is what skipping a link looks like. The combine checks that each backup starts where the previous one ended, and night three does not start where night one ended, so it refuses before writing anything.

```console runnable
$ rm -rf bad1
```

```console runnable
$ mv backups/night1 backups/night1.away
```

```console runnable
$ pg_combinebackup -o bad2 backups/night1 backups/night2 backups/night3 > c2.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat c2.txt
pg_combinebackup: error: could not open file "backups/night1/global/pg_control" for reading: No such file or directory
```

And that is what losing a link looks like. The first thing the program reads out of every backup in the chain is its control file, so a full backup that has been deleted or moved or never copied to the other machine stops the restore at the first step.

```console runnable
$ mv backups/night1.away backups/night1
```

```console runnable
$ rm -rf bad2
```

Both errors say the same thing in two ways. A chain of incrementals is one object, not a series of them. Deleting any member of it destroys every backup after that member, which means retention cannot be applied to a chain one directory at a time. The rule that works is to delete whole chains, oldest chain first, and the reason a policy takes a fresh full backup every week is to keep the chains short enough that losing one is survivable.

## Retention of the archive

The archive cannot be pruned by age, because what makes a segment worth keeping is not how old it is but whether any backup you still have needs it. The program for this takes a position rather than a date, and it is one of the small programs [[the-command-line-programs]] goes through.

```console runnable
$ mkdir -p ac
```

```console runnable
$ touch ac/000000010000000000000001 ac/000000010000000000000002 ac/000000010000000000000003 ac/000000010000000000000004 ac/000000010000000000000005 ac/000000010000000000000006
```

```console runnable
$ touch ac/000000010000000000000002.00000028.backup
```

```console runnable
$ ls ac | wc -l
7
```

Six segments and one backup history file. The argument is the oldest segment you still need, which in practice comes from the label of the oldest backup you are keeping.

```console runnable
$ pg_archivecleanup -n ac 000000010000000000000005 | sort
ac/000000010000000000000001
ac/000000010000000000000002
ac/000000010000000000000003
ac/000000010000000000000004
```

```console runnable
$ pg_archivecleanup ac 000000010000000000000005; echo "exit $?"
exit 0
```

```console runnable
$ ls ac
000000010000000000000002.00000028.backup
000000010000000000000005
000000010000000000000006
```

The dry run lists what it would delete and nothing else, which is the form to run first and the form to put in a script somebody else reads. Then the real run removes the four segments older than the one named, keeps the named one, and keeps the backup history file, because the history file is not a segment and the program leaves it alone by default.

```console runnable
$ pg_archivecleanup -b ac 000000010000000000000006; echo "exit $?"
exit 0
```

```console runnable
$ ls ac
000000010000000000000006
```

The switch that includes the history files is the one to use when the backup those files describe has itself been deleted. A history file is tiny, so there is no space argument for removing them, and the only reason to is tidiness.

```console runnable
$ mkdir -p ac2
```

```console runnable
$ touch ac2/000000010000000000000006.gz ac2/000000010000000000000007.gz
```

```console runnable
$ pg_archivecleanup -n ac2 000000010000000000000007; echo "exit $?"
exit 0
```

```console runnable
$ pg_archivecleanup -n -x .gz ac2 000000010000000000000007; echo "exit $?"
ac2/000000010000000000000006.gz
exit 0
```

That pair is the mistake to know about. If your archive command compresses, every file in the archive has an extension, and the program that knows nothing about your extension finds nothing to delete and says nothing about it. A silent prune of zero files is how an archive fills a disk while a cron job reports success every night.

```console runnable
$ pg_archivecleanup --help | sed -n '/archive_cleanup_command/,$p' | head -5
For use as "archive_cleanup_command" in postgresql.conf:
  archive_cleanup_command = 'pg_archivecleanup [OPTION]... ARCHIVELOCATION %r'
e.g.
  archive_cleanup_command = 'pg_archivecleanup /mnt/server/archiverdir %r'
```

The help text ends with the setting this program was written for. On a standby that is replaying an archive, that command runs after each segment is restored and is handed the oldest segment the standby still needs, which prunes the archive without anybody scheduling anything. On a primary there is no such hook, so it is a cron job of your own, and the position it is given comes from the oldest backup you intend to keep.

## The schedule, as a crontab

Everything above is four lines.

```console runnable
$ printf '%s\n' '# m h dom mon dow  command' '0 1 * * 1-6  /home/learner/lab/bp/nightly.sh $(date +%u)' '0 1 * * 0    /home/learner/lab/bp/weekly.sh' '0 3 * * 0    /home/learner/lab/bp/restore-test.sh' '*/5 * * * *  /home/learner/lab/bp/check-archiver.sh' > crontab.txt
```

```console runnable
$ cat crontab.txt
# m h dom mon dow  command
0 1 * * 1-6  /home/learner/lab/bp/nightly.sh $(date +%u)
0 1 * * 0    /home/learner/lab/bp/weekly.sh
0 3 * * 0    /home/learner/lab/bp/restore-test.sh
*/5 * * * *  /home/learner/lab/bp/check-archiver.sh
```

Six nights an incremental, one night a full, one restore test a week, and a check of the archive every five minutes. The last of those four is the one that notices, and it is the only one of the four that runs often enough to.

## Monitoring, and testing the monitor

A backup job that fails silently is worse than no backup job, because it produces a directory with yesterday's date on it and nobody looks inside. So the check is its own script, and the check gets tested like anything else. The view it reads is one of the statistics views [[monitoring]] covers in general, and two of its columns are the whole of this section.

```console runnable
$ printf '%s\n' '#!/bin/sh' 'export PGHOST=/home/learner/lab/bp PGPORT=5881' 'F=$(psql -w -tAq -c "select failed_count from pg_stat_archiver")' 'if [ "$F" != "0" ]; then echo "the archiver has failed $F times in a row"; exit 1; fi' 'R=$(psql -w -tAq -c "select extract(epoch from now() - last_archived_time) < 600 from pg_stat_archiver")' 'if [ "$R" != "t" ]; then echo "nothing has reached the archive for ten minutes"; exit 1; fi' 'echo "the archive is current"' > check-archiver.sh
```

```console runnable
$ cat check-archiver.sh
#!/bin/sh
export PGHOST=/home/learner/lab/bp PGPORT=5881
F=$(psql -w -tAq -c "select failed_count from pg_stat_archiver")
if [ "$F" != "0" ]; then echo "the archiver has failed $F times in a row"; exit 1; fi
R=$(psql -w -tAq -c "select extract(epoch from now() - last_archived_time) < 600 from pg_stat_archiver")
if [ "$R" != "t" ]; then echo "nothing has reached the archive for ten minutes"; exit 1; fi
echo "the archive is current"
```

```console runnable
$ sh check-archiver.sh; echo "exit $?"
the archive is current
exit 0
```

```console runnable
$ test -n "$(find backups/night3 -maxdepth 0 -newermt '-1 day')" && echo "the newest backup is less than a day old"
the newest backup is less than a day old
```

Two questions, which are the two questions worth asking of an archive. Has anything failed, and is anything current. The second is the one that catches a stopped archiver, and the first is the one that catches a broken command.

Now break it on purpose, because a monitoring script that has never reported a problem is a script that has never been tested.

```console runnable
$ psql -w -q -c "alter system set archive_command = 'false'"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 90 sh -c 'until psql -w -tAq -c "show archive_command" | grep -q false; do sleep 1; done'; echo "the broken command is in force"
the broken command is in force
```

```console runnable
$ psql -w -q -d shop -c "insert into orders (day, cents, note) values (current_date, 1, 'one row, so that the next switch has something to switch')"
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal()" > /dev/null
```

The insert is not decoration. A switch of the log does nothing at all when nothing has been written since the last switch, so without it the archiver has no new segment to try, and a test that breaks the archive command without producing a segment proves nothing except that the test was badly written.

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select failed_count from pg_stat_archiver")" -gt 0 ]; do sleep 2; done'; psql -w -tAq -c "select failed_count > 0 as the_archiver_is_failing from pg_stat_archiver"
t
```

```console runnable
$ sh check-archiver.sh > ca.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's/failed [0-9]+ times/failed <n> times/' ca.txt
the archiver has failed <n> times in a row
```

There it is, a non zero status and a line a human can read, and the number of failures left out of the quoted text because it depends entirely on how long the command sat there failing. The archiver retries the same segment about once a second, so that count is a measure of how long you took to read the alert.

```console runnable
$ psql -w -c "select last_failed_wal, last_failed_time > last_archived_time as the_failure_is_newer_than_the_success from pg_stat_archiver"
     last_failed_wal      | the_failure_is_newer_than_the_success 
--------------------------+---------------------------------------
 000000010000000000000010 | t
(1 row)
```

Two things in that row, and the second is the one to build the check on. The failing segment is named, which is how you know which one is stuck, and the failure is newer than the last success, which is what failing now actually means.

Put the real command back.

```console runnable
$ psql -w -q -c "alter system set archive_command = 'cp %p /home/learner/lab/bp/arch/%f'"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select last_archived_wal >= last_failed_wal from pg_stat_archiver")" = "t" ]; do sleep 2; done'; psql -w -tAq -c "select last_archived_wal = last_failed_wal as the_stuck_segment_is_in_the_archive_now from pg_stat_archiver"
t
```

The stuck segment went into the archive as soon as the command worked, which is the behaviour to expect and the reason a brief archive failure is not an incident. Nothing was lost, nothing needs replaying by hand, and the segment that could not be copied for ten minutes was copied on the next attempt.

So the incident is over. Run the check again.

```console runnable
$ sh check-archiver.sh > ca2.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's/failed [0-9]+ times/failed <n> times/' ca2.txt
the archiver has failed <n> times in a row
```

```console runnable
$ psql -w -c "select failed_count > 0 as still_counted, last_failed_time < last_archived_time as but_the_last_attempt_worked from pg_stat_archiver"
 still_counted | but_the_last_attempt_worked 
---------------+-----------------------------
 t             | t
(1 row)
```

And the monitor is still alarming. This is the bug in the first version, and it is the most common bug in this kind of script. The failure count is cumulative for the life of the server, so a check written against it reports a failure forever after one transient failure, and the usual consequence is that somebody turns the check off.

The row underneath says what the check should have asked. The count is still non zero and will stay non zero, and the last attempt succeeded, which is the only thing that was ever being asked.

```console runnable
$ printf '%s\n' '#!/bin/sh' 'export PGHOST=/home/learner/lab/bp PGPORT=5881' 'V=$(psql -w -tAq -c "select case when last_failed_time is not null and (last_archived_time is null or last_failed_time > last_archived_time) then 0 when last_archived_time is null then 1 when extract(epoch from now() - last_archived_time) > 600 then 2 else 3 end from pg_stat_archiver")' 'case $V in' '0) echo "the last archive attempt failed"; exit 1;;' '1) echo "nothing has reached the archive at all"; exit 1;;' '2) echo "nothing has reached the archive for ten minutes"; exit 1;;' '*) echo "the archive is current"; exit 0;;' 'esac' > check2.sh
```

```console runnable
$ cat check2.sh
#!/bin/sh
export PGHOST=/home/learner/lab/bp PGPORT=5881
V=$(psql -w -tAq -c "select case when last_failed_time is not null and (last_archived_time is null or last_failed_time > last_archived_time) then 0 when last_archived_time is null then 1 when extract(epoch from now() - last_archived_time) > 600 then 2 else 3 end from pg_stat_archiver")
case $V in
0) echo "the last archive attempt failed"; exit 1;;
1) echo "nothing has reached the archive at all"; exit 1;;
2) echo "nothing has reached the archive for ten minutes"; exit 1;;
*) echo "the archive is current"; exit 0;;
esac
```

```console runnable
$ sh check2.sh; echo "exit $?"
the archive is current
exit 0
```

Four states instead of two, and the difference between them is a comparison of two timestamps rather than a count. The last attempt failed, so this is failing now. Nothing has ever reached the archive, which on a server that is supposed to be archiving is its own alarm. Nothing has reached it recently, which is the stopped archiver. Or it is current.

One more thing to know about that view, because it is the other way people get caught.

```console runnable
$ psql -w -tAq -c "select pg_stat_reset_shared('archiver')" > /dev/null
```

```console runnable
$ psql -w -c "select archived_count, failed_count, last_archived_wal is null as nothing_recorded from pg_stat_archiver"
 archived_count | failed_count | nothing_recorded 
----------------+--------------+------------------
              0 |            0 | t
(1 row)
```

```console runnable
$ sh check2.sh; echo "exit $?"
nothing has reached the archive at all
exit 1
```

The counters can be reset, which is how you clear an incident out of a dashboard, and a reset leaves the view with nothing in it at all. That is the state the third version of this check reports as nothing has reached the archive, correctly, since a view with no last archived time cannot prove that anything is working. It stays that way until the next segment is archived.

```console runnable
$ psql -w -q -d shop -c "insert into orders (day, cents, note) values (current_date, 2, 'one more row')"
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal()" > /dev/null
```

```console runnable
$ timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select archived_count from pg_stat_archiver")" -gt 0 ]; do sleep 2; done'; sh check2.sh; echo "exit $?"
the archive is current
exit 0
```

Which is one insert and one switch away.

## What a policy does not cover

Everything so far is arithmetic and scripts. What is left is the list of things that go wrong anyway, and every one of them has bitten somebody who had a backup policy and followed it.

The first is damage nobody noticed in time.

```console runnable
$ psql -w -c "with w (retention_days, noticed_after_days) as (values (7, 3), (14, 10), (14, 30), (30, 45)) select retention_days, noticed_after_days, case when noticed_after_days < retention_days then 'the backup is still there' else 'the backup that had it is gone' end as outcome from w"
 retention_days | noticed_after_days |            outcome             
----------------+--------------------+--------------------------------
              7 |                  3 | the backup is still there
             14 |                 10 | the backup is still there
             14 |                 30 | the backup that had it is gone
             30 |                 45 | the backup that had it is gone
(4 rows)
```

Retention is not only a bill, it is a horizon. A row deleted by a bad migration on the first of the month and noticed on the fifteenth is recoverable under a thirty day policy and gone under a fourteen day one, and the only variable that moved is how long it took somebody to look. Which means the question behind a retention number is not how much disk you have, it is how long your worst mistake can hide, and in a reporting database that nobody reads daily, that is months.

The second is damage the backups copy faithfully.

```console runnable
$ psql -w -tAq -c "select sum(checksum_failures) as failures from pg_stat_database"
0
```

A backup of a corrupt page is a corrupt page. The previous lesson showed the one place this is caught early, which is that a base backup verifies page checksums as it reads them and refuses, and the counter above is the cheap daily version of the same question. Zero is the only acceptable answer and it is worth a line in the same monitoring script as the archive, because the day it stops being zero, the number that matters is how far back your backups go.

The third is where the backups are.

```console runnable
$ test "$(df --output=source /home/learner | tail -1)" = "$(df --output=source /home/learner/lab/bp/backups | tail -1)" && echo "the backups are on the same filesystem as the database they are backups of"
the backups are on the same filesystem as the database they are backups of
```

```console runnable
$ df --output=source,target,avail -h /home/learner | tail -1
overlay        /           199G
```

A backup on the same filesystem as the database it protects is a copy, not a backup, and it survives exactly the failures that do not involve that filesystem. On this lab it is unavoidable and on a real server it is a question somebody has to answer out loud, because nothing in any of these programs will ever mention it. The same goes for the archive, which on this cluster sits in a directory beside the data it describes.

The fourth is everything that is not in a database.

```console runnable
$ psql -w -q -c "create role app_read login password 'labpass'"
```

```console runnable
$ psql -w -q -d shop -c "grant select on orders to app_read"
```

```console runnable
$ pg_dump -d shop | grep -c 'CREATE ROLE'
0
```

```console runnable
$ pg_dump -d shop | grep -c 'GRANT SELECT ON TABLE'
1
```

A dump of a database refers to a role it cannot create, which is the whole of the globals lesson in two greps and the reason [[roles-and-security]] is worth reading before a restore, and a policy that only runs per database backups restores into a cluster where no application can log in.

```console runnable
$ pg_dumpall -g > globals.sql; echo "exit $?"
exit 0
```

```console runnable
$ wc -c < globals.sql
793
```

```console runnable
$ grep -c '^CREATE ROLE' globals.sql
2
```

Eight hundred bytes, taken in a second, and it is the difference between a restore that finishes and a restore that finishes and then needs somebody who remembers what the roles were. There is no excuse for a nightly job that does not include it.

The fifth is the configuration, which is the one thing on this list a physical backup gets right for free. A base backup carries both configuration files inside it, and a dump carries neither, so a policy built on dumps needs the configuration files in version control or in the same archive as the dumps, and a policy built on base backups needs nothing.

And the sixth is the one no program can help with, which is that a backup policy covers the database and not the application. The schema in the dump is the schema the application ran against on the night of the dump, and restoring a two week old database under this afternoon's code is its own kind of outage. Which is why the restore test at the top of this lesson is a restore test and not a copy test, and why the record it leaves behind has a date on it.

So at any moment, three questions have answers.

```console runnable
$ pg_verifybackup backups/night3 > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ls backups/restore-test.txt > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ cat backups/restore-test.txt
restore test passed, 515000 rows, 55 MB
```

Is the newest backup sound, which the verification answers. Has a restore been done, which the record answers. And how much work is at risk right now, which the archive check answers. A policy is those three answers, written down, plus the schedule that keeps them true.

## The same job in MySQL

The shape of the policy is identical, and two of the pieces have different names. The log that decides the loss window is the binary log, and the retention of it is a server variable rather than a cron job.

Everything in this section runs against a second server of its own, so the course server is left alone.

```console runnable
$ mkdir -p my
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/bp/my/data --log-error=/home/learner/lab/bp/my/init.err > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/bp/my/data --port=3307 --socket=/home/learner/lab/bp/my/s --pid-file=/home/learner/lab/bp/my/pid --mysqlx=0 --log-error=/home/learner/lab/bp/my/err.log --log-bin=/home/learner/lab/bp/my/binlog --server-id=7 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 90 sh -c 'until mysqladmin --socket=/home/learner/lab/bp/my/s -u root ping > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -t -e "select @@log_bin as log_bin, @@binlog_expire_logs_seconds as expire_seconds, @@binlog_expire_logs_seconds / 86400 as days"
+---------+----------------+---------+
| log_bin | expire_seconds | days    |
+---------+----------------+---------+
|       1 |        2592000 | 30.0000 |
+---------+----------------+---------+
```

Three numbers in one row. The binary log is on, which it is by default in this version and is the thing a point in time recovery reads. Its retention is in seconds, and the default is thirty days.

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -e "create database shop"
```

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -e "create table shop.orders (id int primary key, cents int)"
```

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -e "set session cte_max_recursion_depth = 30000; insert into shop.orders with recursive s (g) as (select 1 union all select g + 1 from s where g < 20000) select g, g * 10 from s"
```

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -NB -e "select count(*) from shop.orders"
20000
```

Twenty thousand rows, and a dump of them taken the way a nightly job should take it.

```console runnable
$ mysqldump --socket=/home/learner/lab/bp/my/s -u root --single-transaction --source-data=2 shop > my-night.sql; echo "exit $?"
exit 0
```

```console runnable
$ grep -c '' my-night.sql
57
```

```console runnable
$ grep -i 'CHANGE REPLICATION SOURCE' my-night.sql | sed -E 's/SOURCE_LOG_POS=[0-9]+/SOURCE_LOG_POS=<position>/'
-- CHANGE REPLICATION SOURCE TO SOURCE_LOG_FILE='binlog.000001', SOURCE_LOG_POS=<position>;
```

That comment line is the equivalent of the backup label, and it is the reason the switch is worth knowing. It records which binary log file and which position in it the dump corresponds to, so a recovery is this dump followed by the binary log replayed from that position forwards. Without it, the dump is a moment with no coordinate, and every binary log you kept is unusable, because nothing says where to start.

The two forms of the switch differ in one character. One writes the line as a comment, which is what a backup wants, and the other writes it as a statement, which is what building a replica wants and is a surprise in a file somebody reloads by hand.

```console runnable
$ grep -c 'Dump completed on' my-night.sql
1
```

```console runnable
$ mysqldump --socket=/home/learner/lab/bp/my/s -u root --skip-dump-date shop > c.sql; grep -c 'Dump completed on' c.sql; echo "exit $?"
0
exit 1
```

One line of every MySQL dump is the date it was taken, which is useful in a file and is also the reason two dumps of unchanged data are never identical. The switch that removes it is the one to use when the dumps are compared or stored in version control.

Then retention of the log, which is where MySQL and Postgres really differ.

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -e "flush binary logs"
```

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -NB -e "show binary logs" | awk '{print $1}'
binlog.000001
binlog.000002
```

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -e "purge binary logs to 'binlog.000002'"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -NB -e "show binary logs" | awk '{print $1}'
binlog.000002
```

```console runnable
$ mysql --socket=/home/learner/lab/bp/my/s -u root -t -e "show variables like 'binlog_expire_logs_seconds'"
+----------------------------+---------+
| Variable_name              | Value   |
+----------------------------+---------+
| binlog_expire_logs_seconds | 2592000 |
+----------------------------+---------+
```

The purge takes a file name and removes everything before it, which is the same shape as the Postgres program taking a position, and the variable above does the same thing on a timer with no cron job in it at all. Thirty days of binary log is the default retention on this server, and the number to think about is the same one as before, which is that the log is the loss window and the log is almost all of the disk.

The one thing missing is the equivalent of the archive command. MySQL does not push the binary log anywhere, it keeps it in the data directory until it expires, so a policy that wants the log to survive the machine has to copy it somewhere, and the program for that is not part of the server.

```console runnable
$ mysqladmin --socket=/home/learner/lab/bp/my/s -u root shutdown; echo "exit $?"
exit 0
```

## And in SQLite

There is no cluster, no archive and no chain, so the policy is three lines long. The one decision left is which of the two copies to take.

```console runnable
$ sqlite3 s.db "create table t (id integer primary key, body text)"
```

```console runnable
$ sqlite3 s.db "insert into t select value, 'row ' || value from generate_series(1, 20000)"
```

```console runnable
$ sqlite3 s.db "delete from t where id % 2 = 0"
```

```console runnable
$ ls -l s.db | awk '{print $5, "bytes the live database, half of them deleted"}'
344064 bytes the live database, half of them deleted
```

Ten thousand rows left in a file still sized for twenty thousand, which is the ordinary state of any database that has been in use.

```console runnable
$ sqlite3 s.db ".backup backups/s-night1.db"
```

```console runnable
$ sqlite3 s.db "vacuum into 'backups/s-night1-small.db'"
```

```console runnable
$ ls -l backups/s-night1.db backups/s-night1-small.db | awk '{print $5, $9}'
176128 backups/s-night1-small.db
344064 backups/s-night1.db
```

Two backups of the same ten thousand rows, one of them half the size of the other. The first is a page for page copy taken through the connection, which is the one that is safe on a live database and the one that keeps the free space. The second rebuilds the database into a new file as it copies, which is smaller and tidier and takes as long as a vacuum takes, because it is one.

```console runnable
$ sqlite3 backups/s-night1.db "pragma integrity_check"
ok
```

```console runnable
$ sqlite3 backups/s-night1.db "select count(*) from t"
10000
```

```console runnable
$ sqlite3 backups/s-night1-small.db "select count(*) from t"
10000
```

```console runnable
$ sqlite3 backups/s-night1-small.db "pragma page_count"
43
```

Both of them hold the rows and both of them pass the integrity check, so the choice between them is not about correctness. The rebuilt one is smaller and will be slower to take on a large database and will defragment the indexes as a side effect. For a nightly job on a file of a few hundred megabytes, either is fine, and the smaller one is the one to keep if the backups go off the machine over a link somebody pays for.

```console runnable
$ printf '%s\n' '#!/bin/sh' 'set -e' 'D=$(date +%Y%m%d)' 'B=/home/learner/lab/bp/backups' 'sqlite3 /home/learner/lab/bp/s.db ".backup $B/s-$D.db"' 'sqlite3 $B/s-$D.db "pragma integrity_check" | grep -qx ok' 'find $B -name "s-2*.db" -mtime +14 -delete' 'echo "sqlite backup $D verified"' > s-nightly.sh
```

```console runnable
$ cat s-nightly.sh
#!/bin/sh
set -e
D=$(date +%Y%m%d)
B=/home/learner/lab/bp/backups
sqlite3 /home/learner/lab/bp/s.db ".backup $B/s-$D.db"
sqlite3 $B/s-$D.db "pragma integrity_check" | grep -qx ok
find $B -name "s-2*.db" -mtime +14 -delete
echo "sqlite backup $D verified"
```

```console runnable
$ sh s-nightly.sh > sn.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -E 's/backup [0-9]+ verified/backup <today> verified/' sn.txt
sqlite backup <today> verified
```

```console runnable
$ ls backups | grep -c '^s-'
3
```

Eight lines, and every part of the Postgres policy is in there except the chain and the archive. A copy taken through the connection, an integrity check that the script refuses to pass without, a retention rule as one find, and a line of output a cron mail can carry. The thing it does not have, and cannot have, is a point in time recovery, because there is nothing between the nightly copies. If the file matters more than that, the answer is to take the copy more often, and that is the whole of the trade.

## What the schedule looks like

```console runnable
$ psql -w -c "with policy (runs, does) as (values ('every commit', 'the log is written, and archived when a segment fills or the timeout fires'), ('every night', 'an incremental copy, verified the moment it is taken'), ('every week', 'a full copy, and a restore test that is recorded'), ('every month', 'a restore onto a machine that is not this one')) select runs, does from policy"
     runs     |                                    does                                    
--------------+----------------------------------------------------------------------------
 every commit | the log is written, and archived when a segment fills or the timeout fires
 every night  | an incremental copy, verified the moment it is taken
 every week   | a full copy, and a restore test that is recorded
 every month  | a restore onto a machine that is not this one
(4 rows)
```

Read that table from the top down and it is the lesson. The log is continuous and decides how much you lose. The nightly copy is cheap and decides how far back you can go. The weekly full keeps the chain short, and the weekly restore test is the only one of the four that proves any of the others worked. And the monthly restore onto another machine is the one that catches the things this lesson listed as not covered, because a restore onto the machine the backups were taken on quietly assumes the machine.

## What to remember

A policy starts with two numbers somebody states out loud, which are how much work may be lost and how long you may be down. Everything else in this lesson is a consequence of those two.

The first number is decided by the log, not by the backup schedule. On this cluster the longest a commit can sit outside the archive is the archive timeout, so if the policy says less than that, the setting is where it changes.

The second number is decided by what you restore from. A physical copy starts in seconds and a logical dump has to run every statement and build every index, which on a large database is the difference between an hour and a day.

Measure the four costs on your own database before choosing anything, because a dump of this lab is four megabytes, a full physical copy is ninety three, an incremental after five thousand rows is twenty four, and a day of log at ten commits a second is six hundred and seventy five.

In a fourteen day policy the log is about ninety five per cent of the bill, which is why the archive usually has a shorter retention than the backups, and why the oldest moment you can recover to is usually nearer than the oldest backup you hold.

A nightly script takes the backup, verifies it, and only then moves the pointer that tomorrow's incremental will be taken against, so that a failed night leaves yesterday's good backup in place.

The backup history file in the archive is the record of which backups were taken and when, written by the server, and it is the first thing to list when somebody asks whether last Tuesday's backup really happened.

Retention of the backups is an age and retention of the archive is a position, and the two are pruned by different programs for that reason. A compressed archive needs the extension named, or the prune silently deletes nothing.

A chain of incrementals is one object. Deleting any member destroys every backup after it, which is why retention deletes whole chains and why a weekly full backup is worth the space it costs.

Test the monitoring script by breaking the thing it watches. A check written against a cumulative failure count alarms forever after one transient failure, which is how monitoring gets switched off, and the question it should ask is whether the last attempt failed.

A restore test leaves a record behind. The copy is thrown away and the line with the date on it is the only thing that can answer the question of when this last worked.

And the list of what a policy does not cover is worth keeping beside the policy itself, because every item on it has to be decided by a person. How long a mistake can hide, whether the pages are sound, where the backups live, the globals that no database dump carries, the configuration, and the application that the schema belongs to.

```quiz
id: bp-q1
question: "On a cluster with archive_mode on and archive_timeout set to one minute, what is the longest a committed transaction can sit outside the archive?"
options:
  - text: "About one minute, because a segment that does not fill is archived anyway when the timeout fires"
    correct: true
  - text: "Until the segment fills, however long that takes"
    why: "That is what happens with no timeout set. The timeout exists exactly so that a quiet server still ships its log."
  - text: "Until the next nightly backup"
    why: "The archive has nothing to do with the backup schedule. It is written continuously."
  - text: "No time at all, because a commit is archived as it happens"
    why: "Archiving works a whole segment at a time, which is why the loss window is never zero."
explain: "The recovery point objective is decided by the archive, not by the backup schedule, and on this cluster the setting that decides it is archive_timeout."
```
```quiz
id: bp-q2
question: "In a fourteen day policy of two weekly full copies, twelve nightly incrementals and fourteen days of archived log, which part is most of the disk?"
options:
  - text: "The log, which was about ninety five per cent of the total"
    correct: true
  - text: "The full copies, because they are the largest single files"
    why: "Two full copies were a fifth of a gigabyte against nine gigabytes of log."
  - text: "The incrementals, because there are twelve of them"
    why: "Twelve incrementals were three hundred megabytes, which is three per cent of the bill."
  - text: "They are all about the same"
    why: "They were not close. The measurement is the point of taking it."
explain: "Because the log dominates, the archive usually gets a shorter retention than the backups, which means the oldest moment you can recover to is nearer than the oldest backup you hold."
```
```quiz
id: bp-q3
question: "Why does the nightly script move the latest link only after the verification has passed?"
options:
  - text: "So that a failed night leaves the link on the last good backup, and tomorrow's incremental is taken against something sound"
    correct: true
  - text: "Because the link has to exist before the backup can be verified"
    why: "The verification reads the backup directory and the link plays no part in it."
  - text: "Because moving the link is what deletes the old backup"
    why: "Nothing is deleted by moving a symbolic link. Retention is a separate step."
  - text: "To make the backup smaller"
    why: "The order of two commands has no effect on size."
explain: "The link is the chain's parent pointer, so it must only ever point at a backup that has been checked."
```
```quiz
id: bp-q4
question: "A restore combines three nightly backups, but the full backup at the front of the chain has been deleted by a retention job. What happens?"
options:
  - text: "The combine refuses at once, because the first thing it reads from every backup in the chain is its control file"
    correct: true
  - text: "The two remaining incrementals combine into a smaller but usable backup"
    why: "An incremental is the difference between two clusters. Without the parent there is nothing to apply the difference to."
  - text: "The combine succeeds and the missing files are reported as empty"
    why: "The stub files name blocks that must come from somewhere. There is no partial result."
  - text: "The newest incremental can still be restored on its own"
    why: "A directory of twelve byte stubs is not a data directory, and a server pointed at one says so."
explain: "A chain is one object, so retention has to delete whole chains, and a weekly full backup is what keeps a chain short enough that losing one is survivable."
```
```quiz
id: bp-q5
question: "An archive command compresses each segment, so every file in the archive ends in .gz. A nightly prune runs pg_archivecleanup against that directory and reports success every night. What is happening?"
options:
  - text: "Nothing is being deleted, because the program does not recognise the files as segments unless the extension is named"
    correct: true
  - text: "The segments are being deleted but the compressed copies remain"
    why: "There is only one file per segment, and it is the compressed one."
  - text: "The prune is deleting too much, including segments that are still needed"
    why: "The program is conservative by design and keeps the segment it is given along with everything after it."
  - text: "The success is real and the archive is being pruned correctly"
    why: "A prune of zero files also exits zero, which is exactly how this goes unnoticed until the disk fills."
explain: "The switch that names the extension is what makes a compressed archive prunable, and a silent prune of nothing is the usual way an archive fills a disk."
```
```quiz
id: bp-q6
question: "A monitoring script alarms when the archiver failure count is not zero. The archive command was broken for ten minutes last Tuesday and has worked ever since. What does the script report today?"
options:
  - text: "A failure, and it will keep reporting one until the counters are reset or the server restarts"
    correct: true
  - text: "Nothing, because the count went back to zero when archiving succeeded"
    why: "The count is cumulative for the life of the server's statistics. A success does not clear it."
  - text: "A failure for ten minutes and then nothing"
    why: "That is what the author of the script expected. It is not what the counter does."
  - text: "It depends on whether the segment was eventually archived"
    why: "The segment was archived on the next attempt. The count still remembers the attempts that failed."
explain: "The question the check should ask is whether the last attempt failed, which is a comparison of the last failed time against the last archived time."
```
```quiz
id: bp-q7
question: "Straight after the archiver statistics have been reset, what should a monitoring check report?"
options:
  - text: "That nothing has reached the archive at all, since the view has no last archived time to compare against the clock"
    correct: true
  - text: "That the archive is current, because a reset clears the problem"
    why: "A reset clears the record of the problem. It proves nothing about whether archiving works."
  - text: "That the last attempt failed"
    why: "After a reset there is no last failed time either. There is nothing in the view at all."
  - text: "Nothing at all, because a reset view cannot be queried"
    why: "The view is there with zeroes and nulls in it, which is a state the check has to handle."
explain: "A reset leaves the view empty until the next segment is archived, so a check with no case for that reports either a false alarm or, worse, a false all clear."
```
```quiz
id: bp-q8
question: "A nightly policy dumps each database and nothing else. What is missing from the restore?"
options:
  - text: "The roles, their memberships and their settings, which live in the shared catalogs and appear in no database dump"
    correct: true
  - text: "Nothing, because a dump of every database is the whole cluster"
    why: "A dump of a database refers to roles it cannot create, which is why a restore into an empty cluster leaves objects owned by whoever ran it."
  - text: "The table data, which needs a separate switch"
    why: "The rows are in the dump. It is everything outside the databases that is not."
  - text: "The indexes, which a dump does not describe"
    why: "The index definitions are in the dump and are built at the end of the restore."
explain: "The globals dump is eight hundred bytes and takes a second, and leaving it out is the difference between a restore that finishes and a restore that finishes with nothing able to log in."
```
```quiz
id: bp-q9
question: "Two SQLite backups of the same database, one taken with the backup command and one with vacuum into, differ in size by half. What is the difference between them?"
options:
  - text: "The backup command copies the pages as they are, and vacuum into rebuilds the database as it writes, leaving the free space behind"
    correct: true
  - text: "The smaller one is missing rows"
    why: "Both held the same ten thousand rows and both passed an integrity check."
  - text: "The smaller one is compressed"
    why: "Neither of them compresses anything. One of them is simply a rebuild."
  - text: "The larger one includes the log file and the smaller one does not"
    why: "Both read through the connection, so both see the committed rows wherever they are."
explain: "Either is a correct backup, so the choice is about size and time, and the rebuild costs as long as a vacuum because it is one."
```

```task
id: bp-cost
title: "What a night costs"
goal: |
  In this folder, build a cluster on port 5871 with autovacuum off and the log summariser on, create a database called c_shop and in it a table called orders with fifty thousand rows. Take a custom format dump into a file called dumps/n.dump, a full base backup into a directory called m/full, then insert two thousand more rows and take an incremental backup into a directory called m/inc. Then write four files.

  1. `dump.txt` -- one line reading the dump is smaller than the full copy, written only if it is.
  2. `inc.txt` -- one line reading the incremental is smaller, written only if it is, and on the second line and it has stubs in it, written only if the incremental holds at least one file whose name starts with INCREMENTAL.
  3. `wal.txt` -- run two hundred single row transactions in one session, measure the log they produced, and write one line reading between 100 and 5000 bytes of log for every commit if the average is in that range.
  4. `segment.txt` -- the size of one log segment as the server reports it.
folder: /home/learner/lab/bp-lab/cost
setup: |
  mkdir -p /home/learner/lab/bp-lab/cost
  rm -f /home/learner/lab/bp-lab/cost/dump.txt /home/learner/lab/bp-lab/cost/inc.txt /home/learner/lab/bp-lab/cost/wal.txt /home/learner/lab/bp-lab/cost/segment.txt
  if [ -f /home/learner/lab/bp-lab/cost/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/bp-lab/cost/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'An incremental backup needs summarize_wal on in the cluster before the parent backup is taken, not before the incremental.'
  - 'du -sk prints kilobytes and a path, so pipe it through awk to get the number on its own.'
  - 'A thousand commits in one session is a loop in a plpgsql block with a commit inside it, written as do followed by a single quoted body.'
  - 'pg_wal_lsn_diff takes two positions and returns bytes, and current_setting on the segment size prints it the way the server does.'
checks:
  - name: the dump against the copy
    run: cd /home/learner/lab/bp-lab/cost && test -s dump.txt && cat dump.txt
    expect: |
      the dump is smaller than the full copy
  - name: the incremental against the full
    run: cd /home/learner/lab/bp-lab/cost && test -s inc.txt && cat inc.txt
    expect: |
      the incremental is smaller
      and it has stubs in it
  - name: the log one commit costs
    run: cd /home/learner/lab/bp-lab/cost && test -s wal.txt && cat wal.txt
    expect: |
      between 100 and 5000 bytes of log for every commit
  - name: the unit the archive is counted in
    run: cd /home/learner/lab/bp-lab/cost && test -s segment.txt && cat segment.txt
    expect: |
      16MB
solution: |
  cd /home/learner/lab/bp-lab/cost
  rm -f dump.txt inc.txt wal.txt segment.txt p1.txt p2.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg m dumps pg.log
  T=/home/learner/lab/bp-lab/cost
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" "summarize_wal = on" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5871 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5871 PGDATABASE=postgres
  mkdir -p m dumps
  createdb c_shop
  psql -w -q -d c_shop -c "create table orders (id bigserial primary key, cents int, note text)"
  psql -w -q -d c_shop -c "insert into orders (cents, note) select g, 'note ' || g from generate_series(1, 50000) g"
  psql -w -q -d c_shop -c "checkpoint"
  pg_dump -d c_shop -F c -f dumps/n.dump
  pg_basebackup -c fast -D m/full
  psql -w -q -d c_shop -c "insert into orders (cents, note) select g, 'more ' || g from generate_series(1, 2000) g"
  psql -w -tAq -c "select pg_switch_wal()" > /dev/null
  pg_basebackup -c fast -D m/inc --incremental=m/full/backup_manifest
  D=$(stat -c %s dumps/n.dump)
  F=$(du -sk m/full | awk '{print $1 * 1024}')
  test "$D" -lt "$F" && echo "the dump is smaller than the full copy" > dump.txt
  A=$(du -sk m/full | awk '{print $1}')
  B=$(du -sk m/inc | awk '{print $1}')
  test "$B" -lt "$A" && echo "the incremental is smaller" > inc.txt
  find m/inc -name 'INCREMENTAL*' | wc -l | awk '{print ($1 > 0) ? "and it has stubs in it" : "and it has none"}' >> inc.txt
  psql -w -tAq -c "select pg_current_wal_lsn()" > p1.txt
  psql -w -q -d c_shop -c "do 'begin for i in 1..200 loop insert into orders (cents, note) values (i, 999); commit; end loop; end'"
  psql -w -tAq -c "select pg_current_wal_lsn()" > p2.txt
  psql -w -tAq -c "select case when pg_wal_lsn_diff('$(cat p2.txt)', '$(cat p1.txt)') / 200 between 100 and 5000 then 'between 100 and 5000 bytes of log for every commit' else 'outside that range' end" > wal.txt
  psql -w -tAq -c "select current_setting('wal_segment_size')" > segment.txt
  pg_ctl -D pg -m fast stop > /dev/null
timeout: 300
```

```task
id: bp-chain
title: "A chain of two nights"
goal: |
  In this folder, build a cluster on port 5872 with autovacuum off and the log summariser on, create a database called h_shop and in it a table called orders with two thousand rows. Take a full base backup into a directory called n1, insert five hundred rows, switch the log, and take an incremental into a directory called n2. Then write four files.

  1. `nights.txt` -- one line reading the full backup has N stub files with the real count in place of N, and on the second line and the incremental has some if it holds at least one.
  2. `combined.txt` -- combine the two nights into a directory called cb, then one line reading the combined backup has N stub files with the real count in place of N, and the output of verifying cb underneath it.
  3. `broken.txt` -- move n1 out of the way to a name ending in .away, try the same combine into a directory called bad, and write its output on the first line and the word exit followed by its exit status on the second.
  4. `rows.txt` -- put n1 back, start the combined backup as a server of its own on port 5873 with archiving off, and write one line reading N rows came back with the row count in place of N.
folder: /home/learner/lab/bp-lab/chain
setup: |
  mkdir -p /home/learner/lab/bp-lab/chain
  rm -f /home/learner/lab/bp-lab/chain/nights.txt /home/learner/lab/bp-lab/chain/combined.txt /home/learner/lab/bp-lab/chain/broken.txt /home/learner/lab/bp-lab/chain/rows.txt
  if [ -f /home/learner/lab/bp-lab/chain/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/bp-lab/chain/pg -m immediate stop > /dev/null 2>&1; fi
  if [ -f /home/learner/lab/bp-lab/chain/cb/postmaster.pid ]; then pg_ctl -D /home/learner/lab/bp-lab/chain/cb -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The incremental is taken by handing the previous backup manifest to the switch that asks for a parent.'
  - 'pg_combinebackup takes the backups oldest first and writes a complete backup, so the combined directory has no stubs left in it at all.'
  - 'A restored copy inherits the port and the archive settings of the cluster it came from, so both have to be appended to its automatic configuration file before it is started.'
  - 'A combined backup is an ordinary base backup, so it starts with pg_ctl and recovers from its label like any other.'
checks:
  - name: a full and an incremental
    run: cd /home/learner/lab/bp-lab/chain && test -s nights.txt && cat nights.txt
    expect: |
      the full backup has 0 stub files
      and the incremental has some
  - name: the two of them put together
    run: cd /home/learner/lab/bp-lab/chain && test -s combined.txt && cat combined.txt
    expect: |
      the combined backup has 0 stub files
      backup successfully verified
  - name: the chain with a link missing
    run: cd /home/learner/lab/bp-lab/chain && test -s broken.txt && cat broken.txt
    expect: |
      pg_combinebackup: error: could not open file "n1/global/pg_control" for reading: No such file or directory
      exit 1
  - name: the restore itself
    run: cd /home/learner/lab/bp-lab/chain && test -s rows.txt && cat rows.txt
    expect: |
      2500 rows came back
solution: |
  cd /home/learner/lab/bp-lab/chain
  rm -f nights.txt combined.txt broken.txt rows.txt
  if [ -f cb/postmaster.pid ]; then pg_ctl -D cb -m immediate stop > /dev/null; fi
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg n1 n2 n1.away cb bad pg.log cb.log
  T=/home/learner/lab/bp-lab/chain
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" "summarize_wal = on" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5872 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5872 PGDATABASE=postgres
  createdb h_shop
  psql -w -q -d h_shop -c "create table orders (id bigserial primary key, cents int)"
  psql -w -q -d h_shop -c "insert into orders (cents) select g from generate_series(1, 2000) g"
  psql -w -q -d h_shop -c "checkpoint"
  pg_basebackup -c fast -D n1
  psql -w -q -d h_shop -c "insert into orders (cents) select g from generate_series(1, 500) g"
  psql -w -tAq -c "select pg_switch_wal()" > /dev/null
  pg_basebackup -c fast -D n2 --incremental=n1/backup_manifest
  find n1 -name 'INCREMENTAL*' | wc -l | awk '{print "the full backup has " $1 " stub files"}' > nights.txt
  find n2 -name 'INCREMENTAL*' | wc -l | awk '{print ($1 > 0) ? "and the incremental has some" : "and the incremental has none"}' >> nights.txt
  pg_combinebackup -o cb n1 n2
  find cb -name 'INCREMENTAL*' | wc -l | awk '{print "the combined backup has " $1 " stub files"}' > combined.txt
  pg_verifybackup cb >> combined.txt 2>&1
  mv n1 n1.away
  pg_combinebackup -o bad n1 n2 > broken.txt 2>&1
  echo "exit $?" >> broken.txt
  mv n1.away n1
  rm -rf bad
  printf '%s\n' "port = 5873" "unix_socket_directories = '$T'" "archive_mode = off" >> cb/postgresql.auto.conf
  pg_ctl -D cb -l cb.log start > /dev/null
  timeout 90 sh -c 'until psql -w -p 5873 -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -p 5873 -d h_shop -tAq -c "select count(*) || ' rows came back' from orders" > rows.txt
  pg_ctl -D cb -m fast stop > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
timeout: 300
```

```task
id: bp-policy
title: "Retention, and a monitor that is tested"
goal: |
  In this folder, build a cluster on port 5874 with autovacuum off, archiving on, and an archive command that copies each segment into a directory called arch. Then prune two fake archives and break the real one on purpose, and write four files.

  1. `prune.txt` -- make a directory called ac holding six segment files named 000000010000000000000001 through 000000010000000000000006 and one backup history file named 000000010000000000000002.00000028.backup, then one line reading the dry run names N files for a prune up to the fifth segment, and on the second line and N files are left after the same prune for real.
  2. `gz.txt` -- make a directory called ac2 holding 000000010000000000000006.gz and 000000010000000000000007.gz, then one line reading without the extension it names N files for a dry run up to the seventh segment, and on the second line and with it, N for the same dry run with the extension given.
  3. `failing.txt` -- set the archive command to false, reload, insert a row, switch the log, wait for the failure count to rise above zero, and write one line reading the last attempt failed if the last failed time is newer than the last archived time.
  4. `fixed.txt` -- put the real command back, reload, wait until the stuck segment has been archived, and write one line reading the count is still above zero and the last attempt worked if both of those are true.
folder: /home/learner/lab/bp-lab/policy
setup: |
  mkdir -p /home/learner/lab/bp-lab/policy
  rm -f /home/learner/lab/bp-lab/policy/prune.txt /home/learner/lab/bp-lab/policy/gz.txt /home/learner/lab/bp-lab/policy/failing.txt /home/learner/lab/bp-lab/policy/fixed.txt
  if [ -f /home/learner/lab/bp-lab/policy/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/bp-lab/policy/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The prune takes the oldest segment you still need and keeps it, so a prune up to the fifth segment removes the four before it and leaves the history file alone.'
  - 'A compressed archive needs its extension named with the switch for it, or the program finds nothing it recognises and says nothing.'
  - 'A switch of the log does nothing when nothing has been written since the last switch, so insert a row before switching or the archiver has nothing to fail on.'
  - 'Both waits are a bounded loop around one query, and the second one waits for the last archived segment to reach the last failed one.'
checks:
  - name: a prune by position
    run: cd /home/learner/lab/bp-lab/policy && test -s prune.txt && cat prune.txt
    expect: |
      the dry run names 4 files
      and 3 files are left
  - name: the archive that is compressed
    run: cd /home/learner/lab/bp-lab/policy && test -s gz.txt && cat gz.txt
    expect: |
      without the extension it names 0 files
      and with it, 1
  - name: the archive, failing
    run: cd /home/learner/lab/bp-lab/policy && test -s failing.txt && cat failing.txt
    expect: |
      the last attempt failed
  - name: and afterwards
    run: cd /home/learner/lab/bp-lab/policy && test -s fixed.txt && cat fixed.txt
    expect: |
      the count is still above zero and the last attempt worked
solution: |
  cd /home/learner/lab/bp-lab/policy
  rm -f prune.txt gz.txt failing.txt fixed.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg arch ac ac2 pg.log
  T=/home/learner/lab/bp-lab/policy
  mkdir -p arch ac ac2
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" "archive_mode = on" "archive_command = 'cp %p $T/arch/%f'" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5874 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5874 PGDATABASE=postgres
  createdb p_shop
  psql -w -q -d p_shop -c "create table orders (id bigserial primary key, cents int)"
  touch ac/000000010000000000000001 ac/000000010000000000000002 ac/000000010000000000000003 ac/000000010000000000000004 ac/000000010000000000000005 ac/000000010000000000000006
  touch ac/000000010000000000000002.00000028.backup
  pg_archivecleanup -n ac 000000010000000000000005 | wc -l | awk '{print "the dry run names " $1 " files"}' > prune.txt
  pg_archivecleanup ac 000000010000000000000005
  ls ac | wc -l | awk '{print "and " $1 " files are left"}' >> prune.txt
  touch ac2/000000010000000000000006.gz ac2/000000010000000000000007.gz
  pg_archivecleanup -n ac2 000000010000000000000007 | wc -l | awk '{print "without the extension it names " $1 " files"}' > gz.txt
  pg_archivecleanup -n -x .gz ac2 000000010000000000000007 | wc -l | awk '{print "and with it, " $1}' >> gz.txt
  psql -w -q -d p_shop -c "insert into orders (cents) select g from generate_series(1, 100) g"
  psql -w -tAq -c "select pg_switch_wal()" > /dev/null
  timeout 90 sh -c 'until [ "$(psql -w -tAq -c "select archived_count from pg_stat_archiver")" -gt 0 ]; do sleep 2; done'
  psql -w -q -c "alter system set archive_command = 'false'"
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 90 sh -c 'until psql -w -tAq -c "show archive_command" | grep -q false; do sleep 1; done'
  psql -w -q -d p_shop -c "insert into orders (cents) values (1)"
  psql -w -tAq -c "select pg_switch_wal()" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select failed_count from pg_stat_archiver")" -gt 0 ]; do sleep 2; done'
  psql -w -tAq -c "select case when last_failed_time > last_archived_time then 'the last attempt failed' else 'the last attempt worked' end from pg_stat_archiver" > failing.txt
  psql -w -q -c "alter system set archive_command = 'cp %p $T/arch/%f'"
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 120 sh -c 'until [ "$(psql -w -tAq -c "select last_archived_wal >= last_failed_wal from pg_stat_archiver")" = "t" ]; do sleep 2; done'
  psql -w -tAq -c "select case when failed_count > 0 and last_failed_time < last_archived_time then 'the count is still above zero and the last attempt worked' else 'something else' end from pg_stat_archiver" > fixed.txt
  pg_ctl -D pg -m fast stop > /dev/null
timeout: 300
```
