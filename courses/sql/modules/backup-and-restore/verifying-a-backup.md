---
id: verifying-a-backup
title: "Verifying a backup"
summary: "Check that a backup is complete and unaltered, then check the three things that check cannot tell you."
minutes: 50
objectives:
  - "Run pg_verifybackup and read every kind of complaint it makes"
  - "Choose between ignoring a path, skipping checksums and skipping the log, and say what each one stops checking"
  - "Verify a tar backup, an incremental backup and a combined one"
  - "Name the three questions a manifest check cannot answer, and the program that answers each"
  - "Verify a copy in MySQL and in SQLite, where there is no manifest at all"
---

A backup that has never been checked is a belief. The lesson before this one took copies; this one asks what is in them.

There are three separate questions, and they are usually confused with each other. Is every file that the backup should contain present, and nothing else. Do the bytes in those files match the bytes the server handed over when the backup was taken. Does the data in them mean anything, which is to say will a server start on it and will the rows read back. The first two are what `pg_verifybackup` answers, from the manifest the backup wrote. The third is a restore, and no manifest can stand in for it.

The cluster for the lesson is on port 5845 with autovacuum off and an empty log line prefix, so that anything a server writes can be quoted as it comes.

## The program and what it reads

```console runnable
$ pg_verifybackup --version
pg_verifybackup (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The switches are few, and three quarters of this lesson is in them.

```console runnable
$ pg_verifybackup --help | grep -E "^  -"
  -e, --exit-on-error         exit immediately on error
  -F, --format=p|t            backup format (plain, tar)
  -i, --ignore=RELATIVE_PATH  ignore indicated path
  -m, --manifest-path=PATH    use specified path for manifest
  -n, --no-parse-wal          do not try to parse WAL files
  -P, --progress              show progress information
  -q, --quiet                 do not print any output, except for errors
  -s, --skip-checksums        skip checksum verification
  -w, --wal-directory=PATH    use specified path for WAL files
  -V, --version               output version information, then exit
  -?, --help                  show this help, then exit
```

Everything here works from the backup manifest, which is the file `pg_basebackup` wrote at the end of the backup. No server is involved. The backup can be on a different machine, on a disk that has been offline for a month, and the program still has an opinion about it.

## A cluster and a backup

The lab is two tables in one database. The large one is twenty thousand orders with an index that is not a constraint, and there is a small one called `bad` whose five hundred rows will be damaged later on, when the lesson gets to the questions a manifest cannot answer.

```console runnable
$ psql -w -tAq -d shop -c "select count(*) from orders"
20000
```

```console runnable
$ psql -w -tAq -d shop -c "select pg_size_pretty(pg_database_size('shop'))"
9342 kB
```

```console runnable
$ pg_basebackup -D bb1 -X stream -P 2>&1 | tail -1
32991/32991 kB (100%), 1/1 tablespace
```

Two files in that directory are not copies of anything. [[durability-and-recovery]] has the label; this lesson is about the other one.

```console runnable
$ ls bb1/backup_label bb1/backup_manifest
bb1/backup_label
bb1/backup_manifest
```

The manifest is JSON, and four of its fields decide what a verification can and cannot do.

```console runnable
$ python3 -c "import json; d = json.load(open('bb1/backup_manifest')); print(d['PostgreSQL-Backup-Manifest-Version'], 'version'); print(len(d['Files']), 'files'); print(len(d['WAL-Ranges']), 'wal range'); print(d['Files'][0]['Checksum-Algorithm'], 'checksums')"
2 version
1278 files
1 wal range
CRC32C checksums
```

The version is the format version, not the server's. The file list is every file the backup contains, with a size and a checksum for each. The log range is the span of write-ahead log the backup needs to be consistent, which is what lets the program say whether the segments are present. The algorithm is the one used for the per-file checksums, and it is `CRC32C` unless the backup was taken with a switch that says otherwise.

## Verifying a good one

```console runnable
$ pg_verifybackup bb1; echo "exit $?"
backup successfully verified
exit 0
```

One line and a zero status. That is the whole of the happy path, and it is worth running after every backup, because it costs a read of the backup and nothing else.

The quiet switch prints nothing at all when there is nothing wrong, which is what a scheduled job wants, since a job that prints a line every night teaches whoever reads the mail to stop reading it.

```console runnable
$ pg_verifybackup -q bb1; echo "exit $?"
exit 0
```

The progress switch is the one to reach for by hand on a large backup, because a verification of a terabyte is a read of a terabyte and silence for an hour looks the same as a hang.

```console runnable
$ pg_verifybackup -P bb1 2>&1 | tail -2
32330/32330 kB (100%) verified
backup successfully verified
```

## A file that changed

Take a copy of the backup and write sixteen bytes over one block of one file. The file is `base/1/1259`, which is the `pg_class` catalog of the `template1` database, chosen here because it is a real file with real contents and nothing in the lab depends on it.

```console runnable
$ cp -a bb1 bb2
```

```console runnable
$ python3 -c "f = open('bb2/base/1/1259', 'r+b'); f.seek(4096); f.write(b'ZZZZZZZZZZZZZZZZ'); f.close(); print('sixteen bytes written over block 0 of base/1/1259')"
sixteen bytes written over block 0 of base/1/1259
```

The length is the same as it was. Damage is not a change in length.

```console runnable
$ stat -c '%s' bb2/base/1/1259
114688
```

```console runnable
$ pg_verifybackup bb2; echo "exit $?"
pg_verifybackup: error: checksum mismatch for file "base/1/1259"
exit 1
```

The status is one, and the message names the file and says what is wrong with it. A checksum mismatch means the bytes on disk now are not the bytes the manifest recorded, and the manifest was written from what the server handed over, so this is the whole of what a backup verification can tell you about damage. It does not say which block, because the manifest's checksum is over the whole file.

Under the quiet switch the errors are still printed, because quiet means do not say anything when there is nothing to say.

```console runnable
$ pg_verifybackup -q bb2; echo "exit $?"
pg_verifybackup: error: checksum mismatch for file "base/1/1259"
exit 1
```

## A file that is not there

```console runnable
$ cp -a bb1 bb3
```

```console runnable
$ rm -f bb3/base/1/1259
```

```console runnable
$ pg_verifybackup bb3; echo "exit $?"
pg_verifybackup: error: "base/1/1259" is present in the manifest but not on disk
exit 1
```

The wording is worth reading twice. The file is present in the manifest but not on disk. This is the failure that matters most in practice, because it is the one that a copy, a transfer or a tidying script produces, and it is the one that an archive with no manifest cannot detect at all.

## A file that should not be there

```console runnable
$ cp -a bb1 bb4
```

```console runnable
$ touch bb4/base/1/999999
```

```console runnable
$ pg_verifybackup bb4; echo "exit $?"
pg_verifybackup: error: "base/1/999999" is present on disk but not in the manifest
exit 1
```

The same check works in the other direction, and it is not pedantry. A file in a data directory that the backup did not put there is a file some other process wrote, and a server that starts on this directory will read it. An empty file named like a relation file is enough to confuse a restore.

## Three problems at once

```console runnable
$ cp -a bb1 bb5
```

```console runnable
$ python3 -c "f = open('bb5/base/1/1259', 'r+b'); f.seek(4096); f.write(b'ZZZZZZZZZZZZZZZZ'); f.close(); f = open('bb5/base/1/1249', 'r+b'); f.seek(4096); f.write(b'ZZZZZZZZZZZZZZZZ'); f.close(); print('two files damaged')"
two files damaged
```

```console runnable
$ rm -f bb5/base/1/1255
```

```console runnable
$ pg_verifybackup bb5 > v5.txt 2>&1; echo "exit $?"
exit 1
```

The status is one whatever the number of problems. The three lines are sorted here, because the order the files are read in is not something to depend on.

```console runnable
$ sort v5.txt
pg_verifybackup: error: "base/1/1255" is present in the manifest but not on disk
pg_verifybackup: error: checksum mismatch for file "base/1/1249"
pg_verifybackup: error: checksum mismatch for file "base/1/1259"
```

Which problem comes first is not fixed, so a verification that stops at the first one tells you less than it looks.

```console runnable
$ pg_verifybackup -e bb5 2>&1 | grep -c "^pg_verifybackup: error"
1
```

The switch exists for a verification of something enormous where the first problem is enough to abandon the backup, and for nothing else. On a nightly check, the full list is the point.

## Ignoring a path

Some files in a data directory are not worth complaining about. A monitoring agent that drops a socket in there, a `postgresql.auto.conf` that the restore edited, an operator's note to themselves. The ignore switch takes a path relative to the root of the backup and drops it from both sides of the comparison.

```console runnable
$ pg_verifybackup -i base/1/999999 bb4; echo "exit $?"
backup successfully verified
exit 0
```

It can be given more than once, and it works in both directions, so the same switch silences a file that is missing and a file that is extra.

```console runnable
$ pg_verifybackup --ignore=base/1/999999 --ignore=base/1/1259 bb3; echo "exit $?"
backup successfully verified
exit 0
```

A directory can be ignored, and then everything under it is ignored too, which is the form to reach for when a tool of your own writes into the data directory.

```console runnable
$ cp -a bb1 bb6
```

```console runnable
$ mkdir -p bb6/extra
```

```console runnable
$ touch bb6/extra/one bb6/extra/two
```

```console runnable
$ pg_verifybackup bb6 2>&1 | sort
pg_verifybackup: error: "extra/one" is present on disk but not in the manifest
pg_verifybackup: error: "extra/two" is present on disk but not in the manifest
```

```console runnable
$ pg_verifybackup -i extra bb6; echo "exit $?"
backup successfully verified
exit 0
```

The thing to be careful about is obvious once it is written down. Every ignore is a part of the backup that is no longer checked, and an ignore added to a script to make a nightly error go away is a hole in the verification that nobody will remember.

## Skipping the checksums

The checksums are where the time goes, because computing them is a read of every byte of the backup. The skip switch reads the directory listing and the file sizes and stops there.

```console runnable
$ pg_verifybackup -s bb2; echo "exit $?"
backup successfully verified
exit 0
```

That is a verification that passes on a backup with sixteen bytes written over it, so it is not a substitute for the real thing. What it still catches is everything about presence and length.

```console runnable
$ cp -a bb1 bb7
```

```console runnable
$ truncate -s -8192 bb7/base/1/1259
```

```console runnable
$ pg_verifybackup -s bb7; echo "exit $?"
pg_verifybackup: error: "base/1/1259" has size 106496 on disk but size 114688 in the manifest
exit 1
```

A file whose size does not match the manifest is reported with both numbers, and a truncated file is the most common shape of damage from a transfer that was interrupted, so the fast check is not worthless. It is the check to run on a backup that was just copied somewhere, with the full one run once where the backup lands.

## No manifest, or someone else's

With no manifest there is nothing to verify against, and the program says so in the only way it can.

```console runnable
$ cp -a bb1 bb8
```

```console runnable
$ rm -f bb8/backup_manifest
```

```console runnable
$ pg_verifybackup bb8 2>&1; echo "exit $?"
pg_verifybackup: error: could not open file "bb8/backup_manifest": No such file or directory
exit 1
```

A backup taken with the switch that writes no manifest is a backup that cannot be verified, which is the price of the handful of kilobytes it saves.

The manifest can be given separately, which matters when the manifest was kept somewhere safer than the backup, and is also how a backup is checked against a manifest it is supposed to match.

```console runnable
$ pg_verifybackup -m bb1/backup_manifest -n bb8; echo "exit $?"
backup successfully verified
exit 0
```

Pointing the program at a data directory rather than a backup gives the same complaint, because a data directory has no manifest in it.

```console runnable
$ pg_verifybackup pg 2>&1; echo "exit $?"
pg_verifybackup: error: could not open file "pg/backup_manifest": No such file or directory
exit 1
```

## The log it reads as well

The manifest records which log the backup needs, as a start and an end position on a timeline.

```console runnable
$ python3 -c "import json; d = json.load(open('bb1/backup_manifest')); print(json.dumps(d['WAL-Ranges'], indent=1))"
[
 {
  "Timeline": 1,
  "Start-LSN": "0/2000028",
  "End-LSN": "0/2000120"
 }
]
```

By default the program finds that log in the backup's own `pg_wal`, reads the records in that span with `pg_waldump`, and confirms the range is complete. That is why a verification of a backup taken with the streaming method needs nothing extra.

```console runnable
$ ls bb1/pg_wal | grep -v archive_status
000000010000000000000002
summaries
```

```console runnable
$ pg_verifybackup -n bb1; echo "exit $?"
backup successfully verified
exit 0
```

The switch that turns the log parsing off is the one to use when the log is somewhere else and you only want the file check, and it is required for a tar backup, which the next section gets to.

Empty the log directory of a copy and the parsing has nothing to read.

```console runnable
$ cp -a bb1 bb9
```

```console runnable
$ rm -f bb9/pg_wal/00000001*
```

```console runnable
$ pg_verifybackup bb9 2>&1; echo "exit $?"
pg_waldump: error: could not find any WAL file
pg_verifybackup: error: WAL parsing failed for timeline 1
exit 1
```

The error is about the log and not about a file, because the files are all present and correct; it is the segments that are gone.

```console runnable
$ pg_verifybackup -w bb1/pg_wal bb9; echo "exit $?"
backup successfully verified
exit 0
```

A directory full of segments can be handed to the program directly, which is the shape of a real backup whose log lives in an archive rather than inside the backup. Turn archiving on for the rest of the lesson.

```console runnable
$ psql -w -q -c "alter system set archive_mode = on"
```

```console runnable
$ psql -w -q -c "alter system set archive_command = 'cp %p /home/learner/lab/pv/arch/%f'"
```

```console runnable
$ mkdir -p arch
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5845 -k /home/learner/lab/pv" restart -m fast > /dev/null 2>&1; echo "restart exit $?"
restart exit 0
```

```console runnable
$ timeout 60 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

Now take a backup with no log in it at all, and archive the segment it needs.

```console runnable
$ pg_basebackup -D bbn -X none 2>&1 | tail -1
NOTICE:  all required WAL segments have been archived
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal() is not null"
t
```

```console runnable
$ timeout 60 sh -c 'until [ -n "$(psql -w -tAq -c "select last_archived_wal from pg_stat_archiver")" ]; do sleep 1; done'; echo "archived"
archived
```

```console runnable
$ test "$(ls arch | wc -l)" -gt 0 && echo "the archive has at least one segment in it"
the archive has at least one segment in it
```

Without the switch, the verification of that backup fails on the log alone.

```console runnable
$ pg_verifybackup bbn 2>&1; echo "exit $?"
pg_waldump: error: could not find any WAL file
pg_verifybackup: error: WAL parsing failed for timeline 1
exit 1
```

With the archive named, the same backup verifies.

```console runnable
$ pg_verifybackup -w arch bbn; echo "exit $?"
backup successfully verified
exit 0
```

This is the pattern for a real installation. The backup holds the files, the archive holds the log, and a verification that does not know about the archive reports a failure that is not one.

## A tar backup

A tar backup is the same backup with every file inside an archive member, and the manifest sitting outside it as a plain file. The verification reads the members as a stream, which is why it can check a tar backup at all, and also why one switch becomes compulsory.

```console runnable
$ mkdir -p tt
```

```console runnable
$ pg_basebackup -D tt -F t -X stream; echo "exit $?"
exit 0
```

```console runnable
$ ls tt
backup_manifest
base.tar
pg_wal.tar
```

```console runnable
$ pg_verifybackup tt 2>&1; echo "exit $?"
pg_verifybackup: error: pg_waldump cannot read tar files
pg_verifybackup: hint: You must use -n/--no-parse-wal when verifying a tar-format backup.
exit 1
```

The error and the hint together are the whole explanation. The log parsing is done by `pg_waldump`, which opens segment files by name, and a segment inside a tar is not a file it can open. So a tar backup is verified with the log parsing turned off, and whether the log is complete is a question for a restore rather than for this program.

```console runnable
$ pg_verifybackup -n tt; echo "exit $?"
backup successfully verified
exit 0
```

Damage inside a member is found, and the message names the file and the archive it is in, which is more than the plain format can say, because here the checksum is computed as the member is unpacked.

```console runnable
$ cp -a tt tt2
```

```console runnable
$ python3 -c "f = open('tt2/base.tar', 'r+b'); f.seek(200000); f.write(b'ZZZZZZZZZZZZZZZZ'); f.close(); print('sixteen bytes into the tar')"
sixteen bytes into the tar
```

```console runnable
$ pg_verifybackup -n tt2 > vt.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ sed -E 's|base/[0-9]+/[0-9]+|base/<db>/<file>|' vt.txt
pg_verifybackup: error: checksum mismatch for file "base/<db>/<file>" in archive "base.tar"
```

A member that was cut short is a different complaint, and the wording comes from the code that reads the stream rather than from the code that compares checksums.

```console runnable
$ cp -a tt tt3
```

```console runnable
$ truncate -s -4096 tt3/base.tar
```

```console runnable
$ pg_verifybackup -n tt3 2>&1; echo "exit $?"
pg_verifybackup: error: COPY stream ended before last file was finished
exit 1
```

The stream ended before the last file was finished, which is exactly what a truncated archive is.

## A verification that cannot fail

The backup program can be told to write no checksums into the manifest.

```console runnable
$ pg_basebackup -D bbz -X stream --manifest-checksums=NONE; echo "exit $?"
exit 0
```

```console runnable
$ python3 -c "import json; a = json.load(open('bb1/backup_manifest'))['Files'][5]; b = json.load(open('bbz/backup_manifest'))['Files'][5]; print('with checksums ', sorted(a.keys())); print('without      ', sorted(b.keys()))"
with checksums  ['Checksum', 'Checksum-Algorithm', 'Last-Modified', 'Path', 'Size']
without       ['Last-Modified', 'Path', 'Size']
```

An entry in that manifest has a path, a size and a modification time, where an ordinary one has a checksum and the name of the algorithm as well.

```console runnable
$ python3 -c "f = open('bbz/base/1/1259', 'r+b'); f.seek(4096); f.write(b'ZZZZZZZZZZZZZZZZ'); f.close(); print('the same sixteen bytes')"
the same sixteen bytes
```

```console runnable
$ pg_verifybackup bbz; echo "exit $?"
backup successfully verified
exit 0
```

Sixteen bytes over a file, and the verification says the backup is fine, because nothing in the manifest describes the contents of a file.

```console runnable
$ truncate -s -8192 bbz/base/1/1249
```

```console runnable
$ pg_verifybackup bbz 2>&1; echo "exit $?"
pg_verifybackup: error: "base/1/1249" has size 442368 on disk but size 450560 in the manifest
exit 1
```

Length is still checked, so a truncated file is still caught. That is the exact value of a manifest with no checksums, and it is not nothing, but a backup verified that way has been checked for presence and length and for nothing else.

The other end of the same scale is no manifest at all.

```console runnable
$ pg_basebackup -D bby -X stream --no-manifest; echo "exit $?"
exit 0
```

```console runnable
$ ls bby/backup_manifest 2>&1; echo "exit $?"
ls: cannot access 'bby/backup_manifest': No such file or directory
exit 2
```

```console runnable
$ pg_verifybackup bby 2>&1; echo "exit $?"
pg_verifybackup: error: could not open file "bby/backup_manifest": No such file or directory
exit 1
```

There is no manifest to point at, so there is nothing to verify. A backup taken that way is checked by restoring it, which is the subject of the next section, and which you should be doing anyway.

## The three questions a manifest cannot answer

A verified backup is a faithful copy of what the server handed over. That is all it is, and there are three separate things it does not tell you.

The first is whether the pages inside those files are sound. The manifest's checksum is over a whole file, and it says the file is unchanged since the backup; it says nothing about whether the pages in it were valid when they were read. The program for that is `pg_checksums`, and it has a condition attached that catches people out. Look at the control file of the backup.

```console runnable
$ pg_controldata -D bb1 | grep -E "Database cluster state"
Database cluster state:               in production
```

A backup is a copy of a running cluster, so its control file says the cluster is in production, and `pg_checksums` refuses to touch a cluster that was not shut down.

```console runnable
$ pg_checksums --check -D bb1 2>&1; echo "exit $?"
pg_checksums: error: cluster must be shut down
exit 1
```

So the page check cannot be run on a backup directly. It can be run after the backup has been started once and stopped cleanly, which means the second thing a manifest cannot tell you comes first anyway.

That second thing is whether a server will start on it. The only way to know is to start one. Give the copy a port and a socket directory of its own and start it.

```console runnable
$ printf '%s\n' "port = 5846" "unix_socket_directories = '/home/learner/lab/pv'" >> bb1/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D bb1 -l bb1.log start | tail -1
server started
```

```console runnable
$ timeout 60 sh -c 'until psql -h /home/learner/lab/pv -p 5846 -d postgres -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

```console runnable
$ grep -E "redo starts at|consistent recovery state reached|ready to accept connections" bb1.log | sed -E 's|0/[0-9A-F]{7,8}|0/<position>|'
LOG:  redo starts at 0/<position>
LOG:  consistent recovery state reached at 0/<position>
LOG:  database system is ready to accept connections
```

Those three lines are a restore working. Redo begins at the position the label named, the cluster becomes consistent, and the server accepts connections.

```console runnable
$ psql -p 5846 -d shop -w -tAq -c "select count(*), sum(cents) from orders"
20000|202010000
```

```console runnable
$ psql -d shop -w -tAq -c "select count(*), sum(cents) from orders"
20000|202010000
```

The same count and the same total as the original, which is the third question answered for one table by hand.

Doing it for everything is what the supplied checking functions are for; [[the-supplied-modules]] has them, and here they are enough to make the point.

```console runnable
$ psql -p 5846 -d shop -w -c "create extension amcheck"
CREATE EXTENSION
```

```console runnable
$ psql -p 5846 -d shop -w -tAq -c "select 'consistent' as verdict from (select bt_index_check('orders_pkey')) t"
consistent
```

```console runnable
$ psql -p 5846 -d shop -w -tAq -c "select 'consistent' as verdict from (select bt_index_check('orders_day_idx')) t"
consistent
```

Both indexes are internally consistent, which is a different claim from the checksum one. A checksum says the bytes did not change. An index check walks the tree and says the structure makes sense.

```console runnable
$ psql -p 5846 -d shop -w -tAq -c "select count(*) as problems from verify_heapam('orders')"
0
```

No problems in the heap of the large table, which reads every row and every tuple header.

The cheapest whole-cluster read of all is a dump, which has to read every row of every table to write it out, and can be thrown away.

```console runnable
$ pg_dump -p 5846 -d shop | wc -c
450304
```

```console runnable
$ pg_dump -p 5846 -d shop -F c | wc -c
121713
```

If that command finishes with a zero status, every page of every table in that database was read and every row was decoded. It is not a check of the indexes and it is not a check of the other databases, but as a single line in a verification script it is hard to beat.

Now stop the copy cleanly, and the page check becomes possible.

```console runnable
$ pg_ctl -D bb1 stop -m fast | tail -1
server stopped
```

```console runnable
$ pg_controldata -D bb1 | grep -E "Database cluster state"
Database cluster state:               shut down
```

```console runnable
$ pg_checksums --check -D bb1 > v6.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -vE "Files scanned|Blocks scanned" v6.txt
Checksum operation completed
Bad checksums:  0
Data checksum version: 1
```

Zero bad checksums over the whole cluster. That is the first question finally answered, and it took a restore to get there.

## A backup of a damaged cluster

The third thing a manifest cannot tell you is whether what was copied was already wrong. A backup of a corrupt page is a faithful copy of a corrupt page, and every checksum in the manifest agrees with it.

To show it, damage the source. The small table is the target, the server has to be stopped first so that a checkpoint cannot write its own copy of the page back over the damage, and the file is named by the function that gives a relation's path.

```console runnable
$ psql -w -tAq -d shop -c "select pg_relation_filepath('bad')" > bad.path; cat bad.path
base/16384/16396
```

```console runnable
$ pg_ctl -D pg stop -m fast | tail -1
server stopped
```

```console runnable
$ python3 -c "import sys; f = open('pg/' + sys.argv[1], 'r+b'); f.seek(5000); f.write(b'ZZZZZZZZZZZZZZZZ'); f.close(); print('sixteen bytes over block 0 of', sys.argv[1])" "$(cat bad.path)"
sixteen bytes over block 0 of base/16384/16396
```

```console runnable
$ pg_checksums --check -D pg > v7.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -vE "Files scanned|Blocks scanned" v7.txt
pg_checksums: error: checksum verification failed in file "pg/base/16384/16396", block 0: calculated checksum 7227 but block contains AE6C
Checksum operation completed
Bad checksums:  1
Data checksum version: 1
```

The page check on the source finds it, naming the file and the block and both checksums, the one it calculated and the one the block claims. Start the server again and a query that has to read the heap fails.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5845 -k /home/learner/lab/pv" start | tail -1
server started
```

```console runnable
$ timeout 60 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

```console runnable
$ psql -w -d shop -c "set enable_indexonlyscan = off" -c "select sum(length(body)) from bad" 2>&1; echo "exit $?"
SET
ERROR:  invalid page in block 0 of relation "base/16384/16396"
exit 1
```

That is the state of the cluster. Now ask for a backup of it.

```console runnable
$ pg_basebackup -D bbd -X stream 2>&1; echo "exit $?"
WARNING:  checksum verification failed in file "./base/16384/16396", block 0: calculated 7227 but expected AE6C
pg_basebackup: error: checksum error occurred
exit 1
```

```console runnable
$ ls -d bbd; ls bbd/backup_manifest 2>&1; echo "exit $?"
bbd
ls: cannot access 'bbd/backup_manifest': No such file or directory
exit 2
```

This is the part worth remembering. `pg_basebackup` verifies page checksums as it reads, warns about the page, and then refuses, with a status of one and no backup directory left behind. A corrupt cluster does not quietly become a corrupt backup.

The switch that overrides it exists, because a cluster with one bad page in a table nobody needs may still be worth backing up.

```console runnable
$ pg_basebackup --help | grep -A1 -- "--no-verify-checksums"
      --no-verify-checksums
                         do not verify checksums
```

```console runnable
$ pg_basebackup -D bbf -X stream --no-verify-checksums 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ pg_verifybackup bbf; echo "exit $?"
backup successfully verified
exit 0
```

The backup was taken, and it verifies, because the manifest records the bytes that were read and those are the bytes on disk. A perfectly verified backup of a broken database.

```console runnable
$ printf '%s\n' "port = 5847" "unix_socket_directories = '/home/learner/lab/pv'" >> bbf/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D bbf -l bbf.log start | tail -1
server started
```

```console runnable
$ timeout 60 sh -c 'until psql -p 5847 -d postgres -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

```console runnable
$ psql -p 5847 -d shop -w -tAq -c "select count(*) from orders"
20000
```

The large table is fine, as it was on the source.

```console runnable
$ psql -p 5847 -d shop -w -c "set enable_indexonlyscan = off" -c "select sum(length(body)) from bad" 2>&1; echo "exit $?"
SET
ERROR:  invalid page in block 0 of relation "base/16384/16396"
exit 1
```

The small one is not, and the error is the same one the source gave, naming the same block of the same file.

```console runnable
$ psql -p 5847 -d shop -w -c "create extension amcheck" | tail -1
CREATE EXTENSION
```

```console runnable
$ psql -p 5847 -d shop -w -tAq -c "select count(*) from verify_heapam('bad')" 2>&1; echo "exit $?"
ERROR:  invalid page in block 0 of relation "base/16384/16396"
exit 1
```

The heap verifier cannot even report on it, because it reads pages through the buffer manager like everything else and the page fails its checksum before the verifier sees it. [[durability-and-recovery]] has the settings that read past a page like this one.

```console runnable
$ pg_ctl -D bbf stop -m fast | tail -1
server stopped
```

```console runnable
$ pg_checksums --check -D bbf > v8.txt 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -vE "Files scanned|Blocks scanned" v8.txt
pg_checksums: error: checksum verification failed in file "bbf/base/16384/16396", block 0: calculated checksum 7227 but block contains AE6C
Checksum operation completed
Bad checksums:  1
Data checksum version: 1
```

One bad checksum in the backup, in the same file, with the same two values. The backup is exactly as good as the cluster it came from, and that is the sentence the whole section exists for.

## Verifying an incremental backup

Drop the damaged table so the cluster is sound again, and notice what the statistics still say.

```console runnable
$ psql -w -q -d shop -c "drop table bad"
```

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ psql -w -tAq -c "select coalesce(sum(checksum_failures), 0) > 0 from pg_stat_database"
t
```

The file is gone and the failure is still counted, because the counter counts failed verifications since the statistics were last reset and nothing clears it. A monitoring check on that number tells you something happened, not that something is wrong now, which is worth knowing before an alert at three in the morning.

Incremental backups need the write-ahead log summarizer, which [[durability-and-recovery]] covers; here it only has to be on before the parent backup is taken.

```console runnable
$ psql -w -q -c "alter system set summarize_wal = on"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()"
t
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -tAq -c "show summarize_wal")" = "on" ]; do sleep 1; done'; echo "on"
on
```

```console runnable
$ pg_basebackup -D full -X stream; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -q -d shop -c "insert into orders (day, cents) select date '2026-02-01', 500 + i from generate_series(1, 200) as g(i)"
```

```console runnable
$ psql -w -tAq -c "select pg_switch_wal() is not null"
t
```

```console runnable
$ pg_basebackup -D inc1 -X stream -i full/backup_manifest; echo "exit $?"
exit 0
```

```console runnable
$ du -sk full/base inc1/base | awk '{print $1 " kB " $2}'
31708 kB full/base
7116 kB inc1/base
```

Seven megabytes against thirty two, which is the whole point of an incremental backup.

Each one verifies on its own, and this is the part that surprises people.

```console runnable
$ pg_verifybackup full; echo "exit $?"
backup successfully verified
exit 0
```

```console runnable
$ pg_verifybackup inc1; echo "exit $?"
backup successfully verified
exit 0
```

An incremental backup has a manifest of its own, describing the files it actually contains, which includes the stubs that stand in for the unchanged ones.

```console runnable
$ find inc1/base -name 'INCREMENTAL.*' | wc -l
841
```

So a verification of an incremental backup proves that this difference is intact. It proves nothing whatsoever about the parent, and nothing about whether the chain can be combined. Those are separate reads.

```console runnable
$ pg_combinebackup -o merged full inc1 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ls merged/backup_manifest
merged/backup_manifest
```

```console runnable
$ pg_verifybackup merged; echo "exit $?"
backup successfully verified
exit 0
```

```console runnable
$ find merged/base -name 'INCREMENTAL.*' | wc -l
0
```

The combined backup is a complete backup with a manifest of its own, no stubs left in it, and it verifies like any other. That verification is the one that means the chain was good.

```console runnable
$ rm -rf inc1
```

```console runnable
$ pg_verifybackup merged; echo "exit $?"
backup successfully verified
exit 0
```

And once a chain has been combined the result stands on its own, which the last command makes plain by deleting the incremental backup and verifying the combined one again. The chain is needed to build it, not to keep it.

## The same job in MySQL

There is no manifest. That one sentence is most of the difference, and everything in this section is a way of working around it.

A cold copy of a data directory is the backup of the previous lesson, and the server has to be stopped to take it, so everything here runs against a second instance of its own on another port. The course server is not touched.

```console runnable
$ mkdir -p my
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/pv/my/data --basedir=/usr > my/init.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pv/my/data --port=3307 --socket=/home/learner/lab/pv/my/s --pid-file=/home/learner/lab/pv/my/pid --mysqlx=0 --log-error=/home/learner/lab/pv/my/err1.err --log-error-verbosity=3 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until mysqladmin --socket=/home/learner/lab/pv/my/s -u root ping > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

```console runnable
$ mysql --socket=my/s -u root -e "create database shop" < /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=my/s -u root shop -e "create table orders (id bigint unsigned not null auto_increment primary key, day date not null, cents int not null) engine=innodb" < /dev/null
```

```console runnable
$ mysql --socket=my/s -u root shop -e "set session cte_max_recursion_depth = 5000; insert into orders (day, cents) with recursive s(i) as (select 1 union all select i + 1 from s where i < 500) select date '2026-01-01' + interval (i % 90) day, 100 + i from s" < /dev/null
```

```console runnable
$ mysql --socket=my/s -u root shop -NB -e "select count(*), sum(cents) from orders" < /dev/null
500	175250
```

Shut it down cleanly and copy the directory.

```console runnable
$ mysqladmin --socket=my/s -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'while [ -f /home/learner/lab/pv/my/pid ]; do sleep 1; done'; echo "down"
down
```

```console runnable
$ cp -a my/data my/cold
```

```console runnable
$ du -sm my/data my/cold | awk '{print $1 " MB " $2}'
190 MB my/data
190 MB my/cold
```

The copy is the same size as the original, because a cold copy is every byte of it.

Now look for anything that describes what the copy should contain.

```console runnable
$ find my/cold -iname '*manifest*' -o -iname '*.md5' -o -iname '*checksum*' | wc -l
0
```

Nothing. No file list, no checksums, no size records. A file deleted from this copy will be noticed by the next server that opens that table, and by nothing else before then.

What the copy does have is page checksums inside the files themselves, which [[durability-and-recovery]] covered, and the program that reads them without a server.

```console runnable
$ find my/cold -name '*.ibd' | sort
my/cold/mysql.ibd
my/cold/shop/orders.ibd
my/cold/sys/sys_config.ibd
```

```console runnable
$ innochecksum my/cold/shop/orders.ibd; echo "exit $?"
exit 0
```

Silence and a zero status is a clean file. There are three of them in this instance, and a verification of the whole copy means running the program over each one.

```console runnable
$ for P1 in $(find my/cold -name '*.ibd' | sort); do innochecksum $P1 || echo "BAD $P1"; done; echo "all three exit $?"
all three exit 0
```

That loop is the nearest thing to `pg_verifybackup` available here, and notice what it does not do. It says nothing about files that should be present and are not, nothing about files that are present and should not be, and nothing about the log. It reads the files it is handed.

```console runnable
$ cp -a my/cold my/cold2
```

```console runnable
$ python3 -c "f = open('my/cold2/shop/orders.ibd', 'r+b'); f.seek(17384); f.write(b'ZZZZZZZZZZZZZZZZ'); f.close(); print('sixteen bytes into page 1 of the copy')"
sixteen bytes into page 1 of the copy
```

```console runnable
$ stat -c '%s' my/cold/shop/orders.ibd my/cold2/shop/orders.ibd
131072
131072
```

```console runnable
$ innochecksum my/cold2/shop/orders.ibd 2>&1; echo "exit $?"
Fail: page 1 invalid
Exceeded the maximum allowed checksum mismatch count::0
exit 1
```

The same length, sixteen bytes different, and the program names the page and stops. The second line is about an option that raises the number of mismatches it tolerates, which exists for people checking a file they expect to be partly damaged.

## The restore test is the verification

Since nothing describes the copy, the test is to start a server on it. Start one on the good copy.

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pv/my/cold --port=3308 --socket=/home/learner/lab/pv/my/s2 --pid-file=/home/learner/lab/pv/my/pid2 --mysqlx=0 --log-error=/home/learner/lab/pv/my/err2.err --log-error-verbosity=3 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until mysqladmin --socket=/home/learner/lab/pv/my/s2 -u root ping > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

```console runnable
$ mysql --socket=my/s2 -u root shop -NB -e "select count(*), sum(cents) from orders" < /dev/null
500	175250
```

The rows are there and the total matches. The command that checks a table the way the engine understands it is the one people reach for, and on a healthy table it is one line.

```console runnable
$ mysql --socket=my/s2 -u root -t -e "check table shop.orders" < /dev/null
+-------------+-------+----------+----------+
| Table       | Op    | Msg_type | Msg_text |
+-------------+-------+----------+----------+
| shop.orders | check | status   | OK       |
+-------------+-------+----------+----------+
```

Over a whole server, the client that loops it over every table is `mysqlcheck`, which is the closest thing to a whole-cluster verification in this family.

```console runnable
$ mysqlcheck --socket=my/s2 -u root --all-databases > my/mc.txt 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c "OK$" my/mc.txt
40
```

```console runnable
$ grep -vE "OK$" my/mc.txt | head -3
```

Every table in every schema, each one a line, and the status is zero. That is a real check: it opens each table and walks its indexes. It is also a check that needs a running server on the copy, which is the restore test again.

One line of the error log is worth reading, because it says whether the copy needed recovery.

```console runnable
$ grep -cE "not shutdown normally|Starting crash recovery" my/err2.err
0
```

Zero, because the copy was taken from a cleanly shut down server. A copy taken while the server was running would have reported crash recovery here, and that is the signal that a cold copy was not cold.

```console runnable
$ mysqladmin --socket=my/s2 -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'while [ -f /home/learner/lab/pv/my/pid2 ]; do sleep 1; done'; echo "down"
down
```

## A file that is simply not there

```console runnable
$ cp -a my/cold my/cold3
```

```console runnable
$ rm -f my/cold3/shop/orders.ibd
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pv/my/cold3 --port=3309 --socket=/home/learner/lab/pv/my/s3 --pid-file=/home/learner/lab/pv/my/pid3 --mysqlx=0 --log-error=/home/learner/lab/pv/my/err3.err --log-error-verbosity=3 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until mysqladmin --socket=/home/learner/lab/pv/my/s3 -u root ping > /dev/null 2>&1; do sleep 1; done'; echo "up"
up
```

The server started. That is the thing to notice, and it is why the missing file is dangerous rather than merely broken. The table is still in the dictionary.

```console runnable
$ mysql --socket=my/s3 -u root -NB -e "select count(*) from information_schema.tables where table_schema = 'shop'" < /dev/null
1
```

It is only a query against it that fails, with the error naming the tablespace rather than the file.

```console runnable
$ mysql --socket=my/s3 -u root shop -NB -e "select count(*) from orders" < /dev/null 2>&1; echo "exit $?"
ERROR 1812 (HY000) at line 1: Tablespace is missing for table `shop`.`orders`.
exit 1
```

```console runnable
$ mysql --socket=my/s3 -u root -t -e "check table shop.orders" < /dev/null
+-------------+-------+----------+------------------------------------------------------+
| Table       | Op    | Msg_type | Msg_text                                             |
+-------------+-------+----------+------------------------------------------------------+
| shop.orders | check | Warning  | InnoDB: Tablespace is missing for table shop/orders. |
| shop.orders | check | Error    | Tablespace is missing for table `shop`.`orders`.     |
| shop.orders | check | error    | Corrupt                                              |
+-------------+-------+----------+------------------------------------------------------+
```

The check command reports the same thing three times over, as a warning, an error and a verdict of corrupt.

The server did notice at startup, and said so in its log, where nobody was looking.

```console runnable
$ grep -oE "Scanned [0-9]+ tablespaces. Validated [0-9]+. Found [0-9]+ missing." my/err3.err
Scanned 7 tablespaces. Validated 6. Found 1 missing.
```

```console runnable
$ grep -oE "name .shop/orders., file ...shop/orders.ibd. is missing" my/err3.err
name 'shop/orders', file './shop/orders.ibd' is missing
```

```console runnable
$ grep -cE "Cannot open datafile for read-only" my/err3.err
1
```

A scan of the tablespaces at startup, six validated and one missing, and a warning naming the file. So the information exists; it is a line in a log file rather than a program that exits non-zero. A verification of a MySQL copy that is worth the name greps the error log of the restored copy for those words, runs `mysqlcheck` over it, and runs `innochecksum` over the files before any of that.

```console runnable
$ mysqladmin --socket=my/s3 -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'while [ -f /home/learner/lab/pv/my/pid3 ]; do sleep 1; done'; echo "down"
down
```

## And in SQLite

There is no manifest here either, and no second file to lose, because the database is one file. What there is instead is a check built into the engine, and a hash of the contents that is the most useful verification tool in this lesson.

```console runnable
$ mkdir -p sq
```

```console runnable
$ python3 -c "import sqlite3; c = sqlite3.connect('sq/d.db'); c.execute('pragma journal_mode = wal'); c.execute('create table t (id integer primary key, body text)'); c.executemany('insert into t (body) values (?)', [('row ' + str(i),) for i in range(1, 501)]); c.commit(); c.close(); print('500 rows in a database in write ahead log mode')"
500 rows in a database in write ahead log mode
```

```console runnable
$ stat -c '%s %n' sq/d.db
16384 sq/d.db
```

```console runnable
$ sqlite3 sq/d.db "select count(*) from t"
500
```

Two copies, one with the operating system and one with the client's own backup command, both taken while nothing was writing.

```console runnable
$ cp sq/d.db sq/c.db
```

```console runnable
$ sqlite3 sq/d.db ".backup sq/b.db"
```

```console runnable
$ stat -c '%s %n' sq/c.db sq/b.db
16384 sq/c.db
16384 sq/b.db
```

The engine offers two checks. The full one reads every page, walks every tree, and compares every index against the rows it points at. The quick one skips the row by row index work and is the one to use on something large.

```console runnable
$ sqlite3 sq/c.db "pragma integrity_check"; echo "exit $?"
ok
exit 0
```

```console runnable
$ sqlite3 sq/c.db "pragma quick_check"
ok
```

```console runnable
$ sqlite3 sq/b.db "pragma integrity_check"
ok
```

Both copies pass, as they should, because nothing was writing when they were taken.

Now the part that has no equivalent in the other two engines. The client can hash the contents of a database rather than the bytes of the file.

```console runnable
$ sqlite3 sq/d.db ".sha3sum"
7c72f059b6c57e55f7884965f9454d651b040dc5f7df1cce1c927349
```

```console runnable
$ sqlite3 sq/c.db ".sha3sum"
7c72f059b6c57e55f7884965f9454d651b040dc5f7df1cce1c927349
```

```console runnable
$ sqlite3 sq/b.db ".sha3sum"
7c72f059b6c57e55f7884965f9454d651b040dc5f7df1cce1c927349
```

The same twenty eight bytes for all three, and that is the verification. Two SQLite files that hold the same tables and the same rows hash the same whatever their page size, their free space, their journal mode or their physical layout, so comparing the hash of a backup against the hash of the source is a content comparison and not a file comparison. It is the one command in this lesson that answers do these two databases hold the same data.

## What the checks catch, and what they do not

A copy that was cut short is caught at once, and not by the integrity check but by the code that opens the file.

```console runnable
$ cp sq/c.db sq/trunc.db
```

```console runnable
$ truncate -s -4096 sq/trunc.db
```

```console runnable
$ sqlite3 sq/trunc.db "pragma integrity_check" 2>&1; echo "exit $?"
Error: in prepare, database disk image is malformed (11)
exit 11
```

```console runnable
$ sqlite3 sq/trunc.db "select count(*) from t" 2>&1; echo "exit $?"
Error: in prepare, database disk image is malformed (11)
exit 11
```

The status of eleven is the corruption code, and an application can test for it rather than matching words in a message.

Damage inside a page is different, and the findings are worth reading.

```console runnable
$ cp sq/c.db sq/bad.db
```

```console runnable
$ python3 -c "f = open('sq/bad.db', 'r+b'); f.seek(12000); f.write(b'ZZZZZZZZZZZZZZZZ'); f.close(); print('sixteen bytes at offset 12000, inside page 3')"
sixteen bytes at offset 12000, inside page 3
```

```console runnable
$ sqlite3 sq/bad.db "pragma integrity_check"; echo "exit $?"
*** in database main ***
Tree 2 page 3 cell 26: Rowid 90 out of order
Tree 2 page 3 cell 25: Rowid 90 out of order
Multiple uses for byte 3819 of page 3
database disk image is malformed
exit 0
```

Four lines of findings, naming the tree, the page and the cells, and then the sentence that the engine uses for every kind of corruption. The quick check reports the same thing here, because this damage is in the structure of a leaf page rather than in an index entry.

```console runnable
$ sqlite3 sq/bad.db "pragma quick_check" | head -1
*** in database main ***
```

Here is the trap, and it is the same shape as the one in the SQLite section of every lesson in this module.

```console runnable
$ sqlite3 sq/bad.db "select count(*) from t"; echo "exit $?"
500
exit 0
```

The exit status is zero. The pragma reported corruption as a result set, not as an error, so a script that runs the integrity check and tests only the status reports a healthy database. The status is only non-zero when a statement fails, which is what the next command does.

```console runnable
$ sqlite3 sq/bad.db "select count(*) from t where body like 'row%'" 2>&1; echo "exit $?"
Error: stepping, database disk image is malformed (11)
exit 11
```

A count that could be answered from the index succeeded; a query that had to read the row data failed. So even a damaged database answers some questions, which is how corruption survives for weeks in something that is only ever queried one way.

```console runnable
$ sqlite3 sq/bad.db ".sha3sum"
e203701194e4900e0c1adbc9602a2f95ce8fb1124f134666bbe0104d
```

The hash is different, which is the detection the integrity check status did not give you.

```console runnable
$ sqlite3 sq/bad.db ".dump" > sq/bad.sql 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ wc -l < sq/bad.sql
503
```

```console runnable
$ tail -1 sq/bad.sql
ROLLBACK; -- due to errors
```

A dump is the read of everything, and it ends in a rollback rather than a commit when it hit an error, with one row fewer than the good copy. Reading the last line of a dump is a perfectly reasonable verification.

```console runnable
$ sqlite3 sq/b.db ".dump" | wc -l
504
```

## The copy that passes every check and holds nothing

One more, because it is the failure this family of engines is famous for. In write ahead log mode the committed rows are in the log file beside the database until something checkpoints them, so a copy of the database file alone can be a valid database with nothing in it. Everything has to happen inside one session, because the log is checkpointed and removed when the last connection closes.

```console runnable
$ printf '%s\n' "pragma journal_mode = wal;" "pragma wal_autocheckpoint = 0;" "create table t (id integer primary key, body text);" "insert into t (body) select 'row ' || value from generate_series(1, 500);" > sq/load.sql
```

```console runnable
$ printf '%s\n' ".output /dev/null" ".read sq/load.sql" ".output stdout" ".shell cp sq/open.db sq/mid.db" ".backup sq/mid2.db" ".shell stat -c '%s %n' sq/open.db sq/open.db-wal sq/mid.db sq/mid2.db" > sq/session.sql
```

```console runnable
$ sqlite3 sq/open.db ".read sq/session.sql"
4096 sq/open.db
24752 sq/open.db-wal
4096 sq/mid.db
16384 sq/mid2.db
```

Four kilobytes for the database and twenty four for its log, the copy taken with the operating system is four kilobytes, and the one taken with the backup command is sixteen.

```console runnable
$ sqlite3 sq/mid.db "pragma integrity_check"; echo "exit $?"
ok
exit 0
```

```console runnable
$ sqlite3 sq/mid.db "select count(*) from t" 2>&1; echo "exit $?"
Error: in prepare, no such table: t
exit 1
```

```console runnable
$ sqlite3 sq/mid.db ".sha3sum" 2>&1; echo "exit $?"
.sha3sum failed.
exit 1
```

The integrity check says the copy is fine. It is fine. It is an empty database, there is no table in it to be inconsistent, and the hash cannot even be computed because there is nothing to hash. Every check except a row count agrees that this backup is healthy.

```console runnable
$ sqlite3 sq/mid2.db "pragma integrity_check"
ok
```

```console runnable
$ sqlite3 sq/mid2.db "select count(*) from t"
500
```

```console runnable
$ sqlite3 sq/mid2.db ".sha3sum"
7c72f059b6c57e55f7884965f9454d651b040dc5f7df1cce1c927349
```

```console runnable
$ sqlite3 sq/open.db ".sha3sum"
7c72f059b6c57e55f7884965f9454d651b040dc5f7df1cce1c927349
```

The backup command's copy has the rows and hashes the same as the live database, because it read the pages through the connection and therefore saw the log as part of the database. That is the difference between a copy of a file and a backup, and the hash is what tells them apart.

## What to remember

A verification against a manifest answers two questions, which are whether every file is present and nothing else is, and whether the bytes match what the server handed over. It cannot answer whether the data means anything.

`pg_verifybackup` exits one on any problem and prints a line per problem. The quiet switch prints the problems and nothing else, which is what a scheduled job wants.

Every ignore is a part of the backup that stops being checked. Skipping the checksums turns a read of every byte into a read of the directory, and still catches a missing file and a wrong size.

A tar backup must be verified with the log parsing turned off, because the program that reads the log opens segments by name.

A manifest with no checksums produces a verification that cannot fail on damage. A backup with no manifest cannot be verified at all.

`pg_checksums` refuses to read a backup directly, because the control file copied from a running server says the cluster is in production. The page check comes after the restore test, not before it.

A backup of a corrupt cluster is a faithful copy of the corruption, and it verifies. `pg_basebackup` refuses to take one unless it is told not to check, which is the only thing standing between a bad page and a backup that looks perfect.

An incremental backup verifies on its own and says nothing about its parent. The verification that matters is of the combined backup.

In MySQL there is no manifest, so a missing file is noticed by a warning in the error log of the next server that starts, and by `check table` when something touches it. The verification is `innochecksum` over the files, a restore test, and `mysqlcheck` over the copy.

In SQLite the integrity check reports corruption as a result set and exits zero, so a script must read the output rather than the status. The content hash is the one command that compares a backup against its source.

```quiz
id: pv-q1
question: "What does a verification against a backup manifest prove?"
options:
  - text: "That every file the server sent is present, that nothing else is, and that the bytes match the checksums the server recorded"
    correct: true
  - text: "That the backup will start as a server"
    why: "Nothing in a manifest describes a startable cluster. That is what a restore test is for."
  - text: "That the pages in the backup are not corrupt"
    why: "A checksum over a file proves the file arrived unaltered, including an already corrupt page."
  - text: "That the data in the backup is correct"
    why: "A manifest has no idea what the rows mean. It knows paths, sizes and checksums."
explain: "A manifest check answers two questions, which are whether the file list is right and whether the bytes are unaltered. Everything else needs another tool."
```

```quiz
id: pv-q2
question: "A verification reports that a file is present on disk but not in the manifest. What happened?"
options:
  - text: "Something was added to the backup directory after the backup was taken"
    correct: true
  - text: "The file was skipped during the backup"
    why: "A file the backup missed would be in the manifest and not on disk, which is the other message."
  - text: "The manifest is for a different cluster"
    why: "That shows up as a system identifier mismatch when the backup is used, not as one extra file."
  - text: "The file is corrupt"
    why: "A corrupt file that is in the manifest gives a checksum mismatch. This file is not in the manifest at all."
explain: "An extra file is reported because a backup directory with something extra in it is not the directory the server handed over, and the extra thing is often a stray editor file or an unpacked archive."
```

```quiz
id: pv-q3
question: "What does a verification with the checksums skipped still catch?"
options:
  - text: "A file that is missing, a file that should not be there, and a file whose size does not match the manifest"
    correct: true
  - text: "Nothing, it only reads the manifest"
    why: "It reads the directory and the size of every file, which is why a truncated file is still reported."
  - text: "Everything a full verification catches, only faster"
    why: "It never reads the contents, so damage that keeps the size is invisible to it."
  - text: "Only a missing file"
    why: "The size comes from a directory read as well, and a wrong size is reported."
explain: "Skipping the checksums turns a read of every byte into a read of the directory, which is cheap and still notices anything that changed a file's presence or length."
```

```quiz
id: pv-q4
question: "Why does a tar format backup have to be verified with the log parsing turned off?"
options:
  - text: "The program that reads the log opens segments by name, and in a tar backup they are members of an archive"
    correct: true
  - text: "A tar backup has no manifest"
    why: "The manifest is written beside the archives as an ordinary file and is read normally."
  - text: "The checksums in a tar backup are over the archive and not the files"
    why: "They are over the files, which is why damage inside a member names the file and the archive it is in."
  - text: "Tar backups cannot be verified"
    why: "They verify completely once the log check is turned off."
explain: "The hint in the error says exactly which switch to use, and without it the verification fails on the log while the files themselves were fine."
```

```quiz
id: pv-q5
question: "A backup was taken with the manifest checksum algorithm set to none. What does verifying it prove?"
options:
  - text: "That every file is present with the right size, and nothing about the contents"
    correct: true
  - text: "The same as any other verification"
    why: "There are no checksums to compare, so damage inside a file of the right size is invisible."
  - text: "Nothing at all, because there is no manifest"
    why: "There is a manifest. Its entries carry a path, a size and a modification time."
  - text: "That the backup is startable"
    why: "No verification answers that. Only a restore test does."
explain: "A manifest with no checksums produces a verification that cannot fail on damage, which is worse than no verification at all because it still prints the line saying the backup was verified."
```

```quiz
id: pv-q6
question: "Why does pg_checksums refuse to check a backup directory that was just taken?"
options:
  - text: "The control file copied from a running server says the cluster is in production, and the program will not read pages out from under a server that might be writing them"
    correct: true
  - text: "A backup has no control file"
    why: "It has one, copied from the source, which is exactly where the refusal comes from."
  - text: "The pages in a backup have no checksums"
    why: "They have whatever checksums the source had, and the version is recorded in the control file."
  - text: "The backup has to be verified against its manifest first"
    why: "The two programs know nothing about each other."
explain: "The page check comes after the restore test, because starting the copy once and stopping it cleanly is what leaves the control file saying shut down."
```

```quiz
id: pv-q7
question: "A base backup is taken of a cluster that has one corrupt page. What happens?"
options:
  - text: "The backup fails, because the program checks page checksums as it reads and refuses to write a backup containing a bad page"
    correct: true
  - text: "The backup succeeds and the verification afterwards reports the bad page"
    why: "A verification compares the backup against its own manifest, so a faithful copy of a bad page verifies perfectly."
  - text: "The backup succeeds and the bad page is repaired on the way"
    why: "Nothing in a base backup rewrites a page."
  - text: "The backup succeeds and the copy will not start"
    why: "The copy starts. The error arrives when something reads that block."
explain: "The switch that turns the check off exists for the cluster that has to be backed up anyway, and the backup it produces verifies clean while holding a page that errors on every read."
```

```quiz
id: pv-q8
question: "An incremental backup verifies successfully. What does that tell you about the backup chain?"
options:
  - text: "Only that the incremental backup itself is intact, since its manifest describes its own stubs and changed blocks"
    correct: true
  - text: "That the whole chain can be restored"
    why: "Nothing in the incremental manifest refers to the files of its parent."
  - text: "That the parent backup is intact"
    why: "The parent is a separate directory with a separate manifest and has to be verified separately."
  - text: "That the incremental backup can be started as a server"
    why: "An incremental directory can never be started. A server pointed at one says so and refuses."
explain: "The verification that matters is of the combined backup, which is a complete backup with its own manifest and no stubs left in it."
```

```quiz
id: pv-q9
question: "A script copies a live SQLite database in write-ahead log mode with cp, then runs an integrity check on the copy and checks the exit status. What does it report?"
options:
  - text: "A healthy database, because the integrity check passes and exits zero on a file whose tables are all in the log that was not copied"
    correct: true
  - text: "A malformed database"
    why: "The copy is not damaged. It is a valid database that is missing everything committed since the last checkpoint."
  - text: "A non-zero exit status, which the script catches"
    why: "The check passes, so the status is zero. The only error comes from looking for the data."
  - text: "Nothing, because cp refuses to copy an open database"
    why: "Nothing stops the copy. That is the whole problem."
explain: "The backup command taken at the same moment reads pages through the connection and sees the log as part of the database, which is why its copy has every row and the same content hash as the original."
```

```task
id: pv-three
title: "Three ways a backup goes wrong"
goal: |
  In this folder, build a cluster on port 5861 with autovacuum off, create a database called v_shop and in it a table called reading with 400 rows. Take a base backup into a directory called bb and verify it. Then make three copies of that backup, break each one a different way, and write four files.

  1. `good.txt` -- the output of verifying bb on the first line, and the word exit followed by its exit status on the second.
  2. `changed.txt` -- copy bb to bc, write the two characters 19 and a newline over its PG_VERSION file, and write the output of verifying bc on the first line and the word exit followed by its exit status on the second.
  3. `missing.txt` -- copy bb to bm, delete its postgresql.conf file, and write the same two lines for bm.
  4. `extra.txt` -- copy bb to be, create a directory called extra inside it with a file called one in it, and write the output of verifying be on the first line and the output of verifying it again while ignoring the extra directory on the second.
folder: /home/learner/lab/pv-lab/three
setup: |
  mkdir -p /home/learner/lab/pv-lab/three
  rm -f /home/learner/lab/pv-lab/three/good.txt /home/learner/lab/pv-lab/three/changed.txt /home/learner/lab/pv-lab/three/missing.txt /home/learner/lab/pv-lab/three/extra.txt
  if [ -f /home/learner/lab/pv-lab/three/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pv-lab/three/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'A verification prints to standard error as well as standard output, so send both into the file.'
  - 'The exit status has to be read on the line right after the command that produced it.'
  - 'cp -a copies a backup directory with its modes and times intact, and deleting the version file out of a copy makes the program decide the backup is in tar format, so delete something else.'
  - 'The ignore switch takes a path relative to the top of the backup, and a directory name covers everything under it.'
checks:
  - name: a good one
    run: cd /home/learner/lab/pv-lab/three && test -s good.txt && cat good.txt
    expect: |
      backup successfully verified
      exit 0
  - name: a file that changed
    run: cd /home/learner/lab/pv-lab/three && test -s changed.txt && cat changed.txt
    expect: |
      pg_verifybackup: error: checksum mismatch for file "PG_VERSION"
      exit 1
  - name: a file that is not there
    run: cd /home/learner/lab/pv-lab/three && test -s missing.txt && cat missing.txt
    expect: |
      pg_verifybackup: error: "postgresql.conf" is present in the manifest but not on disk
      exit 1
  - name: a file that should not be there
    run: cd /home/learner/lab/pv-lab/three && test -s extra.txt && cat extra.txt
    expect: |
      pg_verifybackup: error: "extra/one" is present on disk but not in the manifest
      backup successfully verified
solution: |
  cd /home/learner/lab/pv-lab/three
  rm -f good.txt changed.txt missing.txt extra.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg bb bc bm be pg.log
  T=/home/learner/lab/pv-lab/three
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5861 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5861 PGDATABASE=postgres
  createdb v_shop
  psql -w -q -d v_shop -c "create table reading (id int primary key, v text)"
  psql -w -q -d v_shop -c "insert into reading select g, 'v' || g from generate_series(1, 400) g"
  psql -w -q -d v_shop -c "checkpoint"
  pg_basebackup -D bb
  pg_verifybackup bb > good.txt 2>&1
  echo "exit $?" >> good.txt
  cp -a bb bc
  printf '19\n' > bc/PG_VERSION
  pg_verifybackup bc > changed.txt 2>&1
  echo "exit $?" >> changed.txt
  cp -a bb bm
  rm bm/postgresql.conf
  pg_verifybackup bm > missing.txt 2>&1
  echo "exit $?" >> missing.txt
  cp -a bb be
  mkdir -p be/extra
  printf 'x\n' > be/extra/one
  pg_verifybackup be > extra.txt 2>&1
  pg_verifybackup -i extra be >> extra.txt 2>&1
  pg_ctl -D pg -m fast stop > /dev/null
timeout: 300
```

```task
id: pv-weaker
title: "The switches that weaken it"
goal: |
  In this folder, build a cluster on port 5862 with autovacuum off. Take a plain base backup into a directory called bd, a tar format backup into a directory called tt, and a plain backup with the manifest checksum algorithm set to none into a directory called tn. Then write four files.

  1. `skip.txt` -- write the two characters 19 and a newline over the PG_VERSION file in bd, then write four lines, which are the output of verifying bd, the word exit and its status, the output of verifying bd again with the checksums skipped, and the word exit and that status.
  2. `size.txt` -- copy bd to bs, truncate its PG_VERSION file to one byte, and write the output of verifying bs with the checksums skipped on the first line and the word exit followed by its status on the second.
  3. `tar.txt` -- the two lines verifying tt prints, followed on a third line by the output of verifying it again with the log parsing turned off.
  4. `none.txt` -- write the same two characters and a newline over the PG_VERSION file in tn, then write the output of verifying tn on the first line and the word exit followed by its status on the second.
folder: /home/learner/lab/pv-lab/weaker
setup: |
  mkdir -p /home/learner/lab/pv-lab/weaker
  rm -f /home/learner/lab/pv-lab/weaker/skip.txt /home/learner/lab/pv-lab/weaker/size.txt /home/learner/lab/pv-lab/weaker/tar.txt /home/learner/lab/pv-lab/weaker/none.txt
  if [ -f /home/learner/lab/pv-lab/weaker/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pv-lab/weaker/pg -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The switch that skips the checksums is one letter, and the one that turns off the log parsing is another.'
  - 'truncate -s 1 on a file leaves its first byte and nothing else.'
  - 'A tar format backup is taken with the format switch and the letter t.'
  - 'The manifest checksum algorithm is a long switch whose value for no checksums at all is the word none.'
checks:
  - name: damage the checksums cannot see
    run: cd /home/learner/lab/pv-lab/weaker && test -s skip.txt && cat skip.txt
    expect: |
      pg_verifybackup: error: checksum mismatch for file "PG_VERSION"
      exit 1
      backup successfully verified
      exit 0
  - name: the size it still reads
    run: cd /home/learner/lab/pv-lab/weaker && test -s size.txt && cat size.txt
    expect: |
      pg_verifybackup: error: "PG_VERSION" has size 1 on disk but size 3 in the manifest
      exit 1
  - name: the archive and its hint
    run: cd /home/learner/lab/pv-lab/weaker && test -s tar.txt && cat tar.txt
    expect: |
      pg_verifybackup: error: pg_waldump cannot read tar files
      pg_verifybackup: hint: You must use -n/--no-parse-wal when verifying a tar-format backup.
      backup successfully verified
  - name: a verification that cannot fail
    run: cd /home/learner/lab/pv-lab/weaker && test -s none.txt && cat none.txt
    expect: |
      backup successfully verified
      exit 0
solution: |
  cd /home/learner/lab/pv-lab/weaker
  rm -f skip.txt size.txt tar.txt none.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg bd bs tt tn pg.log
  T=/home/learner/lab/pv-lab/weaker
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5862 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5862 PGDATABASE=postgres
  pg_basebackup -D bd
  printf '19\n' > bd/PG_VERSION
  pg_verifybackup bd > skip.txt 2>&1
  echo "exit $?" >> skip.txt
  pg_verifybackup -s bd >> skip.txt 2>&1
  echo "exit $?" >> skip.txt
  cp -a bd bs
  truncate -s 1 bs/PG_VERSION
  pg_verifybackup -s bs > size.txt 2>&1
  echo "exit $?" >> size.txt
  mkdir -p tt
  pg_basebackup -D tt -F t
  pg_verifybackup tt > tar.txt 2>&1
  pg_verifybackup -n tt >> tar.txt 2>&1
  pg_basebackup -D tn --manifest-checksums=NONE
  printf '19\n' > tn/PG_VERSION
  pg_verifybackup tn > none.txt 2>&1
  echo "exit $?" >> none.txt
  pg_ctl -D pg -m fast stop > /dev/null
timeout: 300
```

```task
id: pv-restore
title: "The questions a manifest cannot answer"
goal: |
  In this folder, build a cluster on port 5863 with autovacuum off, create a database called v_shop and in it a table called reading with 400 rows. Take a base backup into a directory called bb. Then do the three checks a manifest cannot do and write four files.

  1. `before.txt` -- try to check the page checksums of bb before it has ever been started, and write the one line of output on the first line and the word exit followed by its exit status on the second.
  2. `start.txt` -- start the copy on port 5864 and write the number of rows in reading on the first line and whether the copy is in recovery on the second.
  3. `heap.txt` -- in the running copy, write the number of problems verify_heapam reports for reading on the first line, and the word consistent on the second if the index check of its primary key passes.
  4. `pages.txt` -- stop the copy cleanly, check the page checksums again, and write the output with the scanned counts filtered out.
folder: /home/learner/lab/pv-lab/restore
setup: |
  mkdir -p /home/learner/lab/pv-lab/restore
  rm -f /home/learner/lab/pv-lab/restore/before.txt /home/learner/lab/pv-lab/restore/start.txt /home/learner/lab/pv-lab/restore/heap.txt /home/learner/lab/pv-lab/restore/pages.txt
  if [ -f /home/learner/lab/pv-lab/restore/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pv-lab/restore/pg -m immediate stop > /dev/null 2>&1; fi
  if [ -f /home/learner/lab/pv-lab/restore/bb/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pv-lab/restore/bb -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The copy needs its own port and its own socket directory before it will start, and postgresql.auto.conf is the place to put them.'
  - 'The heap and index checks live in an extension that has to be created in the database being checked.'
  - 'The index check prints nothing when it passes, so wrap it in a select that has a word in it.'
  - 'The counts that vary between runs are the two lines about files and blocks scanned, and grep with -v removes them.'
checks:
  - name: before it has been started
    run: cd /home/learner/lab/pv-lab/restore && test -s before.txt && cat before.txt
    expect: |
      pg_checksums: error: cluster must be shut down
      exit 1
  - name: the copy, running
    run: cd /home/learner/lab/pv-lab/restore && test -s start.txt && cat start.txt
    expect: |
      400
      f
  - name: the rows and the index
    run: cd /home/learner/lab/pv-lab/restore && test -s heap.txt && cat heap.txt
    expect: |
      0
      consistent
  - name: and the pages, once it is shut down
    run: cd /home/learner/lab/pv-lab/restore && test -s pages.txt && cat pages.txt
    expect: |
      Checksum operation completed
      Bad checksums:  0
      Data checksum version: 1
solution: |
  cd /home/learner/lab/pv-lab/restore
  rm -f before.txt start.txt heap.txt pages.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  if [ -f bb/postmaster.pid ]; then pg_ctl -D bb -m immediate stop > /dev/null; fi
  rm -rf pg bb pg.log bb.log v.txt
  T=/home/learner/lab/pv-lab/restore
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5863 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5863 PGDATABASE=postgres
  createdb v_shop
  psql -w -q -d v_shop -c "create table reading (id int primary key, v text)"
  psql -w -q -d v_shop -c "insert into reading select g, 'v' || g from generate_series(1, 400) g"
  psql -w -q -d v_shop -c "checkpoint"
  pg_basebackup -D bb
  pg_verifybackup bb > /dev/null
  pg_checksums --check -D bb > before.txt 2>&1
  echo "exit $?" >> before.txt
  printf '%s\n' "port = 5864" "unix_socket_directories = '$T'" >> bb/postgresql.auto.conf
  pg_ctl -D bb -l bb.log start > /dev/null
  timeout 60 sh -c 'until psql -p 5864 -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -p 5864 -d v_shop -w -tAq -c "select count(*) from reading" > start.txt
  psql -p 5864 -d v_shop -w -tAq -c "select pg_is_in_recovery()" >> start.txt
  psql -p 5864 -d v_shop -w -q -c "create extension amcheck"
  psql -p 5864 -d v_shop -w -tAq -c "select count(*) as problems from verify_heapam('reading')" > heap.txt
  psql -p 5864 -d v_shop -w -tAq -c "select 'consistent' as verdict from (select bt_index_check('reading_pkey')) t" >> heap.txt
  pg_ctl -D bb -m fast stop > /dev/null
  pg_checksums --check -D bb > v.txt 2>&1
  grep -vE "Files scanned|Blocks scanned" v.txt > pages.txt
  pg_ctl -D pg -m fast stop > /dev/null
timeout: 300
```
