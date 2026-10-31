---
id: incremental-backups
title: "Incremental backups"
summary: "A base backup that copies only the blocks that changed since the last one, the program that turns a chain of those back into a data directory, and the file that records which blocks changed."
minutes: 50
objectives:
  - "Turn on WAL summarization, find the summary files, and read one with pg_walsummary and with the two SQL functions."
  - "Take an incremental base backup, and say what an INCREMENTAL file holds and what it does not."
  - "Rebuild a full data directory from a chain with pg_combinebackup, and name the four ways a chain can be refused."
  - "Compare with MySQL, where the binary log is the whole incremental mechanism, and with SQLite, where there is no incremental backup at all."
---

A full base backup copies every block of every file. Take one every
night and most of what you copy is identical to what you copied the
night before. An incremental base backup copies only the blocks that
have changed since an earlier backup, and the earlier backup is named
by handing `pg_basebackup` that backup's manifest.

That trade is not free, and the price is the point of this lesson. The
server cannot know which blocks changed unless somebody has been keeping
track, so an incremental backup needs a background process that reads
the write-ahead log and writes down which blocks each range of it
touched. The result is a directory of summary files, a program that
prints them, and two functions that read the same thing over SQL. And
the backup you get out of it is not a data directory at all. It is a
directory of placeholder files that a second program has to turn back
into something a server can start, which means an incremental backup is
only as good as the whole chain behind it.

The lab is one cluster of our own on port 5908 under the home directory,
with summarization turned on, the checkpoint timer set to an hour and
the size limit raised so that nothing checkpoints unless we ask it to,
autovacuum off and an empty log prefix. It holds three tables. `t1` is
fifty thousand rows over four hundred and seventeen pages with a primary
key, `t2` is twenty thousand rows over a hundred and sixty seven pages
and is never touched after the first backup, and `t3` is another twenty
thousand rows which exists to be rewritten while we watch the summary
files. Beside the cluster there is a MySQL server of our own on port
3307 with its binary log turned on, and a SQLite database, for the two
comparisons at the end.

## Where the programs are

Two programs are new in this lesson, and like the programs in the last
two they are reached through symbolic links in the ordinary binary
directory that point into the version's own directory.

```console runnable
$ ls -l /usr/local/bin/pg_combinebackup /usr/local/bin/pg_walsummary | awk '{print $9, $10, $11}'
/usr/local/bin/pg_combinebackup -> /usr/lib/postgresql/18/bin/pg_combinebackup
/usr/local/bin/pg_walsummary -> /usr/lib/postgresql/18/bin/pg_walsummary
```

```console runnable
$ readlink -f /usr/local/bin/pg_combinebackup
/usr/lib/postgresql/18/bin/pg_combinebackup
```

```console runnable
$ readlink -f /usr/local/bin/pg_walsummary
/usr/lib/postgresql/18/bin/pg_walsummary
```

Both of them report the same server version as everything else in the
distribution, which matters more here than usual, because a summary file
and an incremental backup are both on-disk formats that only the matching
major version understands.

```console runnable
$ pg_combinebackup --version
pg_combinebackup (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ pg_walsummary --version
pg_walsummary (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

`pg_combinebackup` has the longer help text of the two, and every option
in it is either about how files get from the input directories to the
output directory or about what the output directory's manifest should
say.

```console runnable
$ pg_combinebackup --help
pg_combinebackup reconstructs full backups from incrementals.

Usage:
  pg_combinebackup [OPTION]... DIRECTORY...

Options:
  -d, --debug               generate lots of debugging output
  -k, --link                link files instead of copying
  -n, --dry-run             do not actually do anything
  -N, --no-sync             do not wait for changes to be written safely to disk
  -o, --output=DIRECTORY    output directory
  -T, --tablespace-mapping=OLDDIR=NEWDIR
                            relocate tablespace in OLDDIR to NEWDIR
      --clone               clone (reflink) files instead of copying
      --copy                copy files (default)
      --copy-file-range     copy using copy_file_range() system call
      --manifest-checksums=SHA{224,256,384,512}|CRC32C|NONE
                            use algorithm for manifest checksums
      --no-manifest         suppress generation of backup manifest
      --sync-method=METHOD  set method for syncing files to disk
  -V, --version             output version information, then exit
  -?, --help                show this help, then exit

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

The four copying options are worth separating now, because people reach
for the wrong one. The default copies bytes. `--clone` asks the file
system for a reflink, which is instant and shares storage until one copy
is written to. `--copy-file-range` asks the kernel to do the copy without
the bytes passing through this program. And `-k` makes a hard link
instead of a copy, which we measure later, because it is the one with a
consequence rather than a cost.

`pg_walsummary` is the smallest program in the distribution. It takes
files and prints what is in them, and it has exactly two options.

```console runnable
$ pg_walsummary --help
pg_walsummary prints the contents of a WAL summary file.

Usage:
  pg_walsummary [OPTION]... FILE...

Options:
  -i, --individual          list block numbers individually, not as ranges
  -q, --quiet               don't print anything, just parse the files
  -V, --version             output version information, then exit
  -?, --help                show this help, then exit

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

## The setting and the process

Nothing above works unless the server has been summarizing, and it is
off by default.

```console runnable
$ psql -w -X -c "select name, setting, unit, context from pg_settings where name in ('summarize_wal', 'wal_summary_keep_time')"
         name          | setting | unit | context 
-----------------------+---------+------+---------
 summarize_wal         | on      |      | sighup
 wal_summary_keep_time | 14400   | min  | sighup
(2 rows)
```

Both settings can be changed with a reload rather than a restart, which
is the whole reason a cluster can be put into a state where incremental
backups are possible without a window of downtime. The first one is a
switch. The second is how long a summary file is kept, and fourteen
thousand four hundred minutes is ten days, which is the real limit on how far
back an incremental backup can reach, because a backup whose summaries
have been removed cannot be used as the parent of a new incremental one.

With the switch on there is one more background process than a cluster
normally has.

```console runnable
$ psql -w -X -c "select backend_type, count(*) from pg_stat_activity where backend_type in ('walsummarizer', 'checkpointer') group by 1 order by 1"
 backend_type  | count 
---------------+-------
 checkpointer  |     1
 walsummarizer |     1
(2 rows)
```

That process writes into a directory under the write-ahead log.

```console runnable
$ ls -d p/pg_wal/summaries
p/pg_wal/summaries
```

Every name in it is the same length, and that length is the first thing
worth knowing about the format.

```console runnable
$ ls p/pg_wal/summaries | awk '{print length($0)}' | sort -u
48
```

Forty eight characters is eight for the timeline, sixteen for the
position the summary starts at, sixteen for the position it ends at, and
eight for the suffix. The name is the range. There is nothing else in a
summary file's identity, which is why the view that lists them has
exactly three columns.

```console runnable
$ psql -w -X -c "select count(*) > 0 as any_summaries from pg_available_wal_summaries()"
 any_summaries 
---------------
 t
(1 row)
```

## A summary of our own

A summary file is cut at a checkpoint. That is the fact that makes the
rest of this section possible, because it means a range of the log can
be isolated by checkpointing, doing some work, and checkpointing again.

```console runnable
$ psql -w -X -c "checkpoint"
CHECKPOINT
```

```console runnable
$ P1=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
```

The position is read for later, and a second file holds the query that
tells us when a summary covering it has appeared. Writing the query to
a file rather than repeating it inside a loop is worth doing whenever the
query carries a position, because a position inside nested quoting is a
mistake waiting to happen.

```console runnable
$ printf '%s\n' "select count(*) from pg_available_wal_summaries() where end_lsn > '$P1'" > window.sql
```

```console runnable
$ printf '%s\n' "select count(*) from pg_stat_activity where backend_type = 'walsummarizer'" > summarizer.sql
```

Now the work. Every row of `t3` is rewritten, which touches every page
it has and then some, because an update writes a new version of each row
rather than changing the old one in place, as the module on [[mvcc-and-vacuum]]
sets out.

```console runnable
$ psql -w -X -c "update t3 set b = upper(b)"
UPDATE 20000
```

```console runnable
$ psql -w -X -c "checkpoint"
CHECKPOINT
```

The second checkpoint is what cuts the summary. Until it happens there
is nothing to read, so the loop waits for the view to report one.

```console runnable
$ timeout 90 sh -c 'until [ "$(psql -w -X -tAf window.sql)" -ge 1 ]; do sleep 1; done'
```

```console runnable
$ psql -w -X -c "select count(*) as summaries from pg_available_wal_summaries() where end_lsn > '$P1'"
 summaries 
-----------
         1
(1 row)
```

One summary covers the range, and its two positions are what the file is
named after.

```console runnable
$ psql -w -X -c "select tli, start_lsn, end_lsn from pg_available_wal_summaries() where end_lsn > '$P1'" | sed -E 's|0/[0-9A-F]+|<a position>|g'
 tli | start_lsn |  end_lsn  
-----+-----------+-----------
   1 | <a position> | <a position>
(1 row)
```

The name can be built from those two positions, because the view prints
them in hexadecimal already and the file name is the same digits padded
to eight each.

```console runnable
$ N1=$(psql -w -X -tAc "select upper(lpad(to_hex(tli), 8, '0') || lpad(split_part(start_lsn::text, '/', 1), 8, '0') || lpad(split_part(start_lsn::text, '/', 2), 8, '0') || lpad(split_part(end_lsn::text, '/', 1), 8, '0') || lpad(split_part(end_lsn::text, '/', 2), 8, '0')) || '.summary' from pg_available_wal_summaries() where end_lsn > '$P1' order by end_lsn limit 1")
```

```console runnable
$ echo "$N1" | sed -E 's|[0-9A-F]{40}|<the timeline and the two positions>|'
<the timeline and the two positions>.summary
```

```console runnable
$ expr length "$N1"
48
```

```console runnable
$ ls p/pg_wal/summaries/$N1 > /dev/null; echo "exit $?"
exit 0
```

## Reading a summary file

Before reading one it is worth having the numbers in front of us, because
a summary file names relations by their file node and databases and
tablespaces by their object identifier, and nothing in it is a name.

```console runnable
$ psql -w -X -c "select relname, relfilenode, relpages from pg_class where relname in ('t1', 't2', 't3', 't3_pkey') order by relname"
 relname | relfilenode | relpages 
---------+-------------+----------
 t1      |       16384 |      417
 t2      |       16392 |      167
 t3      |       16400 |      167
 t3_pkey |       16406 |       57
(4 rows)
```

```console runnable
$ psql -w -X -c "select oid, spcname from pg_tablespace order by oid"
 oid  |  spcname   
------+------------
 1663 | pg_default
 1664 | pg_global
(2 rows)
```

```console runnable
$ psql -w -X -tAc "select oid from pg_database where datname = current_database()"
5
```

So in the lines below, 1663 is the default tablespace, 5 is this
database, 16400 is `t3` and 16406 is its primary key.

```console runnable
$ pg_walsummary p/pg_wal/summaries/$N1
TS 1663, DB 5, REL 2619, FORK main: block 19
TS 1663, DB 5, REL 16400, FORK main: blocks 0..333
TS 1663, DB 5, REL 16400, FORK vm: block 0
TS 1663, DB 5, REL 16406, FORK main: blocks 1..111
```

Four lines for a rewrite of one table. The main fork of `t3` has blocks
0 to 333 in it, which is twice the hundred and sixty seven pages the
table had, because every row got a new version and the old pages had no
room. The visibility map has one block. The index has blocks 1 to 111,
and block 0 is absent because the first page of a btree index is its
metapage and nothing wrote it. And there is a page of `pg_statistic` in
there as well, because a summary is a record of every relation the server
wrote in that range of the log, catalogs included, and not only of the
tables you were thinking about.

```console runnable
$ pg_walsummary p/pg_wal/summaries/$N1 | wc -l
4
```

The ranges are a presentation choice rather than the format, and the one
option that matters turns them back into the blocks they stand for.

```console runnable
$ pg_walsummary -i p/pg_wal/summaries/$N1 | head -3
TS 1663, DB 5, REL 2619, FORK main: block 19
TS 1663, DB 5, REL 16400, FORK main: block 0
TS 1663, DB 5, REL 16400, FORK main: block 1
```

```console runnable
$ pg_walsummary -i p/pg_wal/summaries/$N1 | wc -l
447
```

Four hundred and forty seven blocks, which is 334 plus 1 plus 111 plus 1.
That number is the real size of the change, and it is what an incremental
backup taken over this range would have to carry.

The other option prints nothing at all and exits zero, which is how a
script asks whether a file parses without wanting to read it.

```console runnable
$ pg_walsummary -q p/pg_wal/summaries/$N1; echo "exit $?"
exit 0
```

## The same thing over SQL

Everything above is also readable from inside the server, through one
function that lists the summaries and one that opens a summary and
returns a row per block. They are the version to reach for in a
monitoring query, because they do not need a shell on the machine holding
the files, as the module on [[monitoring]] would want.

```console runnable
$ psql -w -X -c "select c.relfilenode, c.relforknumber, count(*) as blocks from pg_available_wal_summaries() s, lateral pg_wal_summary_contents(s.tli, s.start_lsn, s.end_lsn) c where s.end_lsn > '$P1' group by 1, 2 order by 1, 2"
 relfilenode | relforknumber | blocks 
-------------+---------------+--------
        2619 |             0 |      1
       16400 |             0 |    334
       16400 |             2 |      1
       16406 |             0 |    111
(4 rows)
```

The second column is the fork number, where 0 is the main fork, 1 is the
free space map and 2 is the visibility map, so the single block the
program printed as FORK vm is the row with 2 in it. The counts are the
same counts, which they have to be, since the program and the function
read the same file.

Asking for the first and the last block of each relation gives the ranges
the program printed.

```console runnable
$ psql -w -X -c "select c.relfilenode, min(c.relblocknumber) as first, max(c.relblocknumber) as last from pg_available_wal_summaries() s, lateral pg_wal_summary_contents(s.tli, s.start_lsn, s.end_lsn) c where s.end_lsn > '$P1' and c.relforknumber = 0 group by 1 order by 1"
 relfilenode | first | last 
-------------+-------+------
        2619 |    19 |   19
       16400 |     0 |  333
       16406 |     1 |  111
(3 rows)
```

The function needs a range that an actual file covers, and the way it
tells you that it does not is worth seeing, because the error names the
file it tried to open.

```console runnable
$ P2=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
```

```console runnable
$ psql -w -X -c "select count(*) from pg_wal_summary_contents(1, '$P1', '$P2')" 2>&1 | sed -E 's|[0-9A-F]{40}|<the timeline and the two positions>|'
ERROR:  could not open file "pg_wal/summaries/<the timeline and the two positions>.summary": No such file or directory
```

That is the file name format spelled out by the server itself. The two
positions handed to the function were a position before the work and a
position after it, which is a perfectly sensible range and not one any
summary file happens to cover.

## What pg_walsummary refuses

Three refusals, all of them with a status of one. A file that is not a
summary file is caught by its first four bytes, and the error prints both
the number it wanted and the number it found.

```console runnable
$ pg_walsummary p/postgresql.conf 2>&1; echo "exit $?"
pg_walsummary: error: file "p/postgresql.conf" has wrong magic number: expected 1697321851, found 757932067
exit 1
```

A file that is not there is the ordinary error.

```console runnable
$ pg_walsummary p/pg_wal/summaries/nosuch.summary 2>&1; echo "exit $?"
pg_walsummary: error: could not open file "p/pg_wal/summaries/nosuch.summary": No such file or directory
exit 1
```

And no file at all is a refusal rather than a read of the standard input.

```console runnable
$ pg_walsummary 2>&1; echo "exit $?"
pg_walsummary: error: no input files specified
pg_walsummary: hint: Try "pg_walsummary --help" for more information.
exit 1
```

## A full backup first

An incremental backup is defined by the backup it comes after, so there
has to be a full one. This is the ordinary `pg_basebackup` of the module
on [[backup-and-restore]], with the log streamed alongside it.

```console runnable
$ pg_basebackup -D f1 -X stream; echo "exit $?"
exit 0
```

```console runnable
$ du -sk f1/base
32688	f1/base
```

```console runnable
$ du -sk f1/pg_wal
16396	f1/pg_wal
```

```console runnable
$ ls f1 | wc -l
24
```

The sixteen megabytes of log is one segment, and it is there because
`-X stream` opens a second connection and copies the log the server
writes while the backup runs. Keep that number in mind, because it is
the part of a backup that an incremental backup does not make smaller.

The label is the file that says what the backup is.

```console runnable
$ sed -E -e 's|0/[0-9A-F]+|<a position>|g' -e 's|[0-9A-F]{24}|<a segment>|' -e 's|(START TIME: ).*|\1<a time>|' -e 's|(LABEL: ).*|\1<the label>|' f1/backup_label
START WAL LOCATION: <a position> (file <a segment>)
CHECKPOINT LOCATION: <a position>
BACKUP METHOD: streamed
BACKUP FROM: primary
START TIME: <a time>
LABEL: <the label>
START TIMELINE: 1
```

And the manifest lists every file in it.

```console runnable
$ python3 -c 'import json; d = json.load(open("f1/backup_manifest")); print("files", len(d["Files"]))'
files 986
```

## An incremental backup

Two file nodes are read out of the catalog now, because every later
reading names files rather than tables.

```console runnable
$ R1=$(psql -w -X -tAc "select relfilenode from pg_class where relname = 't1'")
```

```console runnable
$ R2=$(psql -w -X -tAc "select relfilenode from pg_class where relname = 't2'")
```

Then fifty rows of `t1` are changed. Fifty rows out of fifty thousand,
all of them on the first page or two of the table, and `t2` and `t3` are
left alone.

```console runnable
$ psql -w -X -c "update t1 set b = 'x' where a <= 50"
UPDATE 50
```

```console runnable
$ psql -w -X -c "checkpoint"
CHECKPOINT
```

The checkpoint is not required, and it is here so that the readings below
are about the rows and not about when the server happened to write them.
Now the backup, which differs from the one above by one option naming the
previous backup's manifest.

```console runnable
$ pg_basebackup -D i1 -X stream --incremental=f1/backup_manifest; echo "exit $?"
exit 0
```

```console runnable
$ du -sk f1/base i1/base
32688	f1/base
5408	i1/base
```

Five megabytes against thirty two. That is the whole argument for the
feature in one reading, and the second half of the reading is the part
people forget.

```console runnable
$ du -sk f1/pg_wal i1/pg_wal
16396	f1/pg_wal
16396	i1/pg_wal
```

The log is exactly as big as it was, because the log is not a copy of
anything and cannot be made incremental. A nightly incremental backup of
this cluster would be twenty one megabytes, of which sixteen is log.

The directory has the same number of entries as the full backup.

```console runnable
$ ls i1 | wc -l
24
```

What is inside them is different.

```console runnable
$ find i1 -name 'INCREMENTAL.*' | wc -l
676
```

```console runnable
$ python3 -c 'import json; d = json.load(open("i1/backup_manifest")); print("files", len(d["Files"]), "incremental", sum(1 for e in d["Files"] if "INCREMENTAL." in e["Path"]))'
files 986 incremental 676
```

Six hundred and seventy six of the nine hundred and eighty six files in
the manifest have been replaced by a file whose name begins with
INCREMENTAL. Every one of those is a relation file, and the rest of the
backup, which is configuration files and the control file and the
transaction log directories and everything else that is not a relation,
was copied in full.

## What is in an INCREMENTAL file

The table we changed, in the full backup and in the incremental one.

```console runnable
$ stat -c '%s %n' f1/base/5/$R1
3416064 f1/base/5/16384
```

```console runnable
$ stat -c '%s %n' i1/base/5/INCREMENTAL.$R1
24576 i1/base/5/INCREMENTAL.16384
```

Three and a half megabytes against twenty four kilobytes. Twenty four
kilobytes is three pages, which is one page of header and two pages of
data, and two is the number of blocks that changed.

Now the table we did not touch.

```console runnable
$ stat -c '%s %n' f1/base/5/$R2
1368064 f1/base/5/16392
```

```console runnable
$ stat -c '%s %n' i1/base/5/INCREMENTAL.$R2
12 i1/base/5/INCREMENTAL.16392
```

Twelve bytes. That is the smallest a file in a backup can be, and it is
worth reading those twelve bytes, because they are the whole format.

```console runnable
$ od -A d -t x1 i1/base/5/INCREMENTAL.$R2
0000000 0d 1f ae d3 00 00 00 00 a7 00 00 00
0000012
```

The first four are a magic number. The next four are the number of
blocks in the file, which is zero. The last four are a length, and the
number is 0xa7, which is 167.

```console runnable
$ od -A d -t x1 -N 12 i1/base/5/INCREMENTAL.$R1
0000000 0d 1f ae d3 02 00 00 00 a1 01 00 00
0000012
```

```console runnable
$ psql -w -X -tAc "select relpages from pg_class where relname = 't2'"
167
```

The same header for the table that did change says two blocks and
0x1a1, which is 417. So the third field is the number of pages the
relation had when the backup was taken, and it is there because a
relation can get shorter as well as change. Without it, rebuilding a
file from a chain would have no way to know that a truncation happened,
and the result would be a file with pages in it that the server had
already thrown away.

The label of an incremental backup carries two lines a full backup's
label does not.

```console runnable
$ grep INCREMENTAL i1/backup_label | sed -E 's|0/[0-9A-F]+|<a position>|g'
INCREMENTAL FROM LSN: <a position>
INCREMENTAL FROM TLI: 1
```

```console runnable
$ wc -l < f1/backup_label
7
```

```console runnable
$ wc -l < i1/backup_label
9
```

Nine lines against seven. Those two lines are what makes the backup
incremental rather than merely small, and they are what the program that
rebuilds it checks before it reads anything.

## Verifying one, and starting one

An incremental backup has a manifest of its own and verifies like any
other backup, which is reassuring and slightly misleading.

```console runnable
$ pg_verifybackup i1; echo "exit $?"
backup successfully verified
exit 0
```

It says that the directory is the directory the server produced. It does
not say the directory is usable, and the proof of that is to try to start
it. The copy is so that the real backup is not disturbed by the attempt.

```console runnable
$ cp -a i1 i1try
```

```console runnable
$ pg_ctl -D i1try -o "-p 5911 -k /home/learner/lab/ib" -l i1try.log start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -E "FATAL|HINT" i1try.log
FATAL:  this is an incremental backup, not a data directory
HINT:  Use pg_combinebackup to reconstruct a valid data directory.
```

```console runnable
$ rm -rf i1try
```

That is the clearest error message in this whole module. The server reads
the label, sees the two extra lines, and refuses before it does anything
else, naming the program you were supposed to run.

## pg_combinebackup

The program takes a full backup, then every incremental backup in the
chain in order, and an output directory. It can be asked to say what it
would do without doing it.

```console runnable
$ pg_combinebackup -n -o c1 f1 i1; echo "exit $?"
exit 0
```

```console runnable
$ ls -d c1 2>&1
ls: cannot access 'c1': No such file or directory
```

Nothing printed and nothing created. The dry run is only worth running
with the debugging option, which turns the program into a plan.

```console runnable
$ pg_combinebackup -d -n -o c1 f1 i1 2>&1 | wc -l
1032
```

A thousand lines for a backup of a thousand files. The first four lines
are the checks it does before any of it.

```console runnable
$ pg_combinebackup -d -n -o c1 f1 i1 2>&1 | head -4 | sed -E 's|system identifier is [0-9]+|system identifier is <the identifier>|'
pg_combinebackup: read server version 18 from file "i1/PG_VERSION"
pg_combinebackup: reading "i1/global/pg_control"
pg_combinebackup: reading "f1/global/pg_control"
pg_combinebackup: system identifier is <the identifier>
```

It reads the version file of the last backup, then the control file of
each backup, and the first thing it establishes is that they all came
from the same cluster. A chain assembled out of two different clusters'
backups is the one mistake that would produce a plausible looking
directory full of nonsense, and it is caught here.

The rest of the plan is four kinds of line.

```console runnable
$ pg_combinebackup -d -n -o c1 f1 i1 2>&1 | sed -E 's|"[^"]*"|<a file>|g' | sort | uniq -c | sort -rn | head -4
    983 pg_combinebackup: would copy <a file> to <a file>
     27 pg_combinebackup: would create directory <a file>
      4 pg_combinebackup: reading <a file>
      2 pg_combinebackup: would have read 1 blocks from <a file>
```

Nine hundred and eighty three files would be copied verbatim, twenty
seven directories would be created, and three files would be built out
of pieces.

```console runnable
$ pg_combinebackup -d -n -o c1 f1 i1 2>&1 | grep "would reconstruct"
pg_combinebackup: would reconstruct "c1/base/5/16384" (417 blocks, checksum CRC32C)
pg_combinebackup: would reconstruct "c1/base/5/2619" (32 blocks, checksum CRC32C)
pg_combinebackup: would reconstruct "c1/base/5/16390" (139 blocks, checksum CRC32C)
```

Three, not six hundred and seventy six, because an INCREMENTAL file with
no blocks in it is not something to reconstruct. The output file is
simply the full backup's copy, and that is why the copy count is so
high. Only a relation that actually changed needs assembling, and the
plan says where each block of it comes from.

```console runnable
$ pg_combinebackup -d -n -o c1 f1 i1 2>&1 | grep "would have read" | sort
pg_combinebackup: would have read 1 blocks from "i1/base/5/INCREMENTAL.16390"
pg_combinebackup: would have read 1 blocks from "i1/base/5/INCREMENTAL.2619"
pg_combinebackup: would have read 138 blocks from "f1/base/5/16390"
pg_combinebackup: would have read 2 blocks from "i1/base/5/INCREMENTAL.16384"
pg_combinebackup: would have read 31 blocks from "f1/base/5/2619"
pg_combinebackup: would have read 415 blocks from "f1/base/5/16384"
```

Four hundred and fifteen blocks of `t1` from the full backup and two
from the incremental one. That is the mechanism of the entire lesson in
two lines.

## Doing it

```console runnable
$ pg_combinebackup -o c1 f1 i1; echo "exit $?"
exit 0
```

```console runnable
$ du -sk f1/base c1/base
32688	f1/base
32688	c1/base
```

```console runnable
$ ls c1 | wc -l
24
```

```console runnable
$ find c1 -name 'INCREMENTAL.*' | wc -l
0
```

```console runnable
$ stat -c '%s %n' c1/base/5/$R1
3416064 c1/base/5/16384
```

The output is the size of the full backup, has the same entries, has no
INCREMENTAL files anywhere in it, and the table file is the size it is in
the full backup. It also verifies.

```console runnable
$ pg_verifybackup c1; echo "exit $?"
backup successfully verified
exit 0
```

And it starts. Starting it needs a port of its own, which is given on the
command line rather than written into the configuration file, so that
nothing inside the directory is changed by us.

```console runnable
$ pg_ctl -D c1 -o "-p 5909 -k /home/learner/lab/ib" -l c1.log start > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ timeout 60 sh -c 'until pg_isready -q -p 5909; do sleep 1; done'
```

```console runnable
$ psql -w -X -p 5909 -c "select count(*) as rows, count(*) filter (where b = 'x') as changed from t1"
 rows  | changed 
-------+---------
 50000 |      50
(1 row)
```

```console runnable
$ psql -w -X -p 5909 -c "select count(*) as rows, count(*) filter (where b = upper(b)) as upper from t3"
 rows  | upper 
-------+-------
 20000 | 20000
(1 row)
```

Fifty thousand rows with the fifty changed ones changed, and `t3` as it
was left at the top of the lesson. The rebuilt directory is the cluster.

```console runnable
$ pg_ctl -D c1 -m fast stop > /dev/null; echo "exit $?"
exit 0
```

## A chain of three

The second incremental backup names the first one's manifest, not the
full backup's.

```console runnable
$ psql -w -X -c "update t1 set b = 'y' where a between 101 and 150"
UPDATE 50
```

```console runnable
$ psql -w -X -c "checkpoint"
CHECKPOINT
```

```console runnable
$ pg_basebackup -D i2 -X stream --incremental=i1/backup_manifest; echo "exit $?"
exit 0
```

```console runnable
$ du -sk i1/base i2/base
5408	i1/base
5412	i2/base
```

```console runnable
$ grep INCREMENTAL i2/backup_label | sed -E 's|0/[0-9A-F]+|<a position>|g'
INCREMENTAL FROM LSN: <a position>
INCREMENTAL FROM TLI: 1
```

Its label points at the position the first incremental backup started at,
which is what makes it the next link rather than a second branch. Both of
them are handed to the program in order.

```console runnable
$ pg_combinebackup -o c2 f1 i1 i2; echo "exit $?"
exit 0
```

```console runnable
$ du -sk f1/base c2/base
32688	f1/base
32696	c2/base
```

```console runnable
$ pg_verifybackup c2; echo "exit $?"
backup successfully verified
exit 0
```

```console runnable
$ psql -w -X -c "select count(*) filter (where b = 'x') as x, count(*) filter (where b = 'y') as y from t1"
 x  | y  
----+----
 50 | 50
(1 row)
```

Both changes are there. A chain can be as long as you like, and the cost
of a long one is paid when you restore rather than when you back up,
which is the opposite of the trade a full backup makes.

## Four ways a chain is wrong

The program checks the chain before it copies a byte, and the four
refusals are worth knowing by their text, because each one names a
different mistake. A full backup anywhere but first is the first.

```console runnable
$ pg_combinebackup -o cx i1 f1 2>&1 | head -2
pg_combinebackup: error: backup at "f1" is a full backup, but only the first backup should be a full backup
```

```console runnable
$ pg_combinebackup -o cx i1 f1 > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ rm -rf cx
```

An incremental backup first is the second, and it is the same check
reading the other way.

```console runnable
$ pg_combinebackup -o cx i1 2>&1 | head -2
pg_combinebackup: error: backup at "i1" is an incremental backup, but the first backup should be a full backup
```

```console runnable
$ rm -rf cx
```

A gap in the chain is the third, and it is the only one of the four that
needs the positions to catch. The first incremental backup was left out,
so the full backup does not start where the second incremental backup
says its parent should have started.

```console runnable
$ pg_combinebackup -o cx f1 i2 2>&1 | sed -E 's|0/[0-9A-F]+|<a position>|g'
pg_combinebackup: error: backup at "f1" starts at LSN <a position>, but expected <a position>
```

```console runnable
$ rm -rf cx
```

Those two positions are different numbers in the real output. A missing
link cannot be detected any other way, because a chain is not a list the
backups carry, it is a sequence of positions that have to meet.

Then the three ordinary refusals. An option it does not know.

```console runnable
$ pg_combinebackup --nosuch -o cx f1 i1 2>&1 | head -2
pg_combinebackup: unrecognized option '--nosuch'
pg_combinebackup: hint: Try "pg_combinebackup --help" for more information.
```

No output directory.

```console runnable
$ pg_combinebackup f1 i1 2>&1 | head -2
pg_combinebackup: error: no output directory specified
```

No input directories.

```console runnable
$ pg_combinebackup -o cx 2>&1 | head -2
pg_combinebackup: error: no input directories specified
pg_combinebackup: hint: Try "pg_combinebackup --help" for more information.
```

And an output directory that already has something in it, which it will
not write into.

```console runnable
$ pg_combinebackup -o c1 f1 i1 2>&1 | head -2
pg_combinebackup: error: directory "c1" exists but is not empty
```

```console runnable
$ pg_combinebackup -o c1 f1 i1 > /dev/null 2>&1; echo "exit $?"
exit 1
```

## One full backup on its own

A chain of one is allowed, and it is worth knowing because a script that
takes the newest chain and combines it should not need a special case for
the night the chain is just a full backup.

```console runnable
$ pg_combinebackup -o c7 f1; echo "exit $?"
exit 0
```

```console runnable
$ du -sk f1/base c7/base
32688	f1/base
32688	c7/base
```

```console runnable
$ find c7 -name 'INCREMENTAL.*' | wc -l
0
```

The output is a copy. Nothing was reconstructed because there was
nothing to reconstruct.

## The manifest of the output

The output directory gets a manifest of its own, written by this program
rather than by the server, and two options change it. One leaves it out
altogether.

```console runnable
$ pg_combinebackup -o c4 --no-manifest f1 i1; echo "exit $?"
exit 0
```

```console runnable
$ ls c4/backup_manifest 2>&1
ls: cannot access 'c4/backup_manifest': No such file or directory
```

That is a choice to give up the ability to verify the thing you just
built, and the only reason to make it is that computing the checksums is
most of the work. The other option keeps the manifest and drops the
checksums, which is the cheaper half of the same trade.

```console runnable
$ pg_combinebackup -o c5 --manifest-checksums=NONE f1 i1; echo "exit $?"
exit 0
```

```console runnable
$ python3 -c 'import json; d = json.load(open("c2/backup_manifest")); print("files", len(d["Files"]), "with a checksum", sum(1 for e in d["Files"] if "Checksum" in e))'
files 987 with a checksum 986
```

```console runnable
$ python3 -c 'import json; d = json.load(open("c5/backup_manifest")); print("files", len(d["Files"]), "with a checksum", sum(1 for e in d["Files"] if "Checksum" in e))'
files 987 with a checksum 0
```

The same number of files either way, and either nine hundred and eighty
six of them carry a checksum or none of them do. A manifest with no
checksums still catches a missing file and a file that should not be
there and a file of the wrong size, which is most of what goes wrong, and
it cannot catch a changed byte.

## Link mode

The option that makes hard links instead of copies is fast and almost
free, and it comes with a warning that is not boilerplate.

```console runnable
$ pg_combinebackup -k -o c6 f1 i1 2>&1
pg_combinebackup: warning: --link mode was used; any modifications to the output directory might destructively modify input directories
```

The warning is true, and the way to see why is to compare the link counts.
A file the program could take verbatim is not copied at all.

```console runnable
$ stat -c '%h %n' i1/PG_VERSION c6/PG_VERSION
2 i1/PG_VERSION
2 c6/PG_VERSION
```

```console runnable
$ test "$(stat -c %i i1/PG_VERSION)" = "$(stat -c %i c6/PG_VERSION)" && echo "the same file as the one in the incremental backup"
the same file as the one in the incremental backup
```

Two links, and they are the same file as the one inside the incremental
backup. Not the full backup, note, the last backup in the chain that has
the file in full, which is where the program looks first.

A file it had to rebuild is a new file.

```console runnable
$ stat -c '%h %n' f1/base/5/$R1 c6/base/5/$R1
1 f1/base/5/16384
1 c6/base/5/16384
```

```console runnable
$ test "$(stat -c %i f1/base/5/$R1)" = "$(stat -c %i c6/base/5/$R1)" || echo "a file of its own"
a file of its own
```

So after a combine in link mode, the output directory and the input
backups share most of their storage. Starting a server on that output
directory writes to pages that the backups are still pointing at, and the
backups are then no longer the backups. That is what the warning means,
and it is why link mode is for a restore you are about to promote and
never for a restore you want to keep the backups after.

The output verifies either way.

```console runnable
$ pg_verifybackup c6; echo "exit $?"
backup successfully verified
exit 0
```

## Verify before you start

The combined directory verified a moment ago. The same directory, after a
server has been started on it and stopped again, does not.

```console runnable
$ pg_verifybackup c1 > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ pg_verifybackup c1 2>&1 | grep -o '"[^"]*" is present on disk but not in the manifest' | sort
"backup_label.old" is present on disk but not in the manifest
"base/5/pg_internal.init" is present on disk but not in the manifest
"global/pg_internal.init" is present on disk but not in the manifest
"pg_stat/pgstat.stat" is present on disk but not in the manifest
"pg_subtrans/0000" is present on disk but not in the manifest
"postmaster.opts" is present on disk but not in the manifest
```

Six files the manifest does not know about, every one of them written by
the server during the start. The label was renamed, which is the
mechanism that stops a cluster recovering twice.

```console runnable
$ pg_verifybackup c1 2>&1 | grep -c "error:"
11
```

```console runnable
$ pg_verifybackup c1 2>&1 | grep -o '"backup_label" is present in the manifest but not on disk'
"backup_label" is present in the manifest but not on disk
```

Eleven errors, and none of them means anything is wrong. This is worth
being clear about because it is a trap: a verification of a restored
directory is only meaningful before the restore is started, and a
monitoring script that verifies a running server's data directory will
report a disaster every time it runs.

## Without summarization

Everything in this lesson needs the setting, and turning it off is a
reload.

```console runnable
$ psql -w -X -c "alter system set summarize_wal = off"
ALTER SYSTEM
```

```console runnable
$ psql -w -X -tAc "select pg_reload_conf()"
t
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -X -tAf summarizer.sql)" -eq 0 ]; do sleep 1; done'
```

```console runnable
$ psql -w -X -tAf summarizer.sql
0
```

The process is gone, and so is the feature.

```console runnable
$ pg_basebackup -D i3 -X stream --incremental=f1/backup_manifest 2>&1 | head -3
pg_basebackup: error: could not initiate base backup: ERROR:  incremental backups cannot be taken unless WAL summarization is enabled
pg_basebackup: removing data directory "i3"
```

```console runnable
$ pg_basebackup -D i3 -X stream --incremental=f1/backup_manifest > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ ls -d i3 2>&1
ls: cannot access 'i3': No such file or directory
```

The error comes from the server rather than from the program, which is
the right place for it, since the server is the one that would have to
produce the summary. And the program removes the directory it had already
created, which is the behaviour to know about before pointing a script at
a directory that has something else in it.

```console runnable
$ psql -w -X -c "alter system set summarize_wal = on"
ALTER SYSTEM
```

```console runnable
$ psql -w -X -tAc "select pg_reload_conf()"
t
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -X -tAf summarizer.sql)" -ge 1 ]; do sleep 1; done'
```

```console runnable
$ psql -w -X -tAf summarizer.sql
1
```

Two more refusals belong here, because both of them are about the file
named by the one option this lesson is built on. A file that is not a
manifest at all.

```console runnable
$ pg_basebackup -D i4 -X stream --incremental=p/postgresql.conf 2>&1 | head -3
pg_basebackup: error: could not upload manifest: ERROR:  could not parse backup manifest: Token "#" is invalid.
pg_basebackup: removing data directory "i4"
```

```console runnable
$ ls -d i4 2>&1
ls: cannot access 'i4': No such file or directory
```

And a file that is not there.

```console runnable
$ pg_basebackup -D i5 -X stream --incremental=nosuch 2>&1 | head -2
pg_basebackup: error: could not open file "nosuch": No such file or directory
pg_basebackup: removing data directory "i5"
```

```console runnable
$ pg_basebackup -D i5 -X stream --incremental=nosuch > /dev/null 2>&1; echo "exit $?"
exit 1
```

In both cases the manifest is uploaded to the server and parsed there,
which is why the first error is a server error naming the character it
choked on, and the second is a client error naming the file.

## The same job in MySQL

The community server has nothing that does this. There is no program in
the distribution that takes an incremental backup.

```console runnable
$ ls /usr/bin | grep -cE "mysqlbackup|xtrabackup|mysqlhotcopy"
0
```

Two files in the plugin directory have promising names, and neither is
a help.

```console runnable
$ ls /usr/lib/mysql/plugin | grep -iE "clone|backup"
component_mysqlbackup.so
mysql_clone.so
```

The first is an enterprise component. The second is the clone plugin,
which copies a whole data directory from one running server to another
and is not incremental in any sense, and it is not installed.

```console runnable
$ mysql -u root -S my/s.sock -NB -e "select count(*) as installed from information_schema.plugins where plugin_name like '%clone%'"
0
```

What MySQL has instead is the binary log, and the way to see that it is
the incremental mechanism is to use it as one. The lab server has it on.

```console runnable
$ mysql -u root -S my/s.sock -t -e "select @@log_bin as log_bin, @@binlog_expire_logs_seconds as expire_seconds"
+---------+----------------+
| log_bin | expire_seconds |
+---------+----------------+
|       1 |        2592000 |
+---------+----------------+
```

```console runnable
$ mysql -u root -S my/s.sock -NB -e "create database lab1"
```

```console runnable
$ mysql -u root -S my/s.sock lab1 -NB -e "create table t1 (a int primary key, b char(8))"
```

```console runnable
$ mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 select 1, 'one'"
```

```console runnable
$ mysql -u root -S my/s.sock -NB -e "show binary logs" | awk '{print $1}'
bl.000001
```

The full backup is a dump, and the option that matters is the one that
writes the log position the dump corresponds to into the dump itself.

```console runnable
$ mysqldump -u root -S my/s.sock --source-data=2 --single-transaction --databases lab1 > full.sql 2> dump.err; echo "exit $?"
exit 0
```

```console runnable
$ grep -o "SOURCE_LOG_FILE='[a-z.0-9]*', SOURCE_LOG_POS=[0-9]*" full.sql | sed -E 's|POS=[0-9]+|POS=<a position>|'
SOURCE_LOG_FILE='bl.000001', SOURCE_LOG_POS=<a position>
```

```console runnable
$ grep -c "^INSERT INTO" full.sql
1
```

One row dumped, and a line naming the log file and the position. That
line is the join between the two halves, and it is the equivalent of the
INCREMENTAL FROM LSN line in a Postgres incremental backup's label. The
position is read into a variable, along with the file name.

```console runnable
$ P3=$(grep -o "SOURCE_LOG_POS=[0-9]*" full.sql | head -1 | cut -d= -f2)
```

```console runnable
$ F3=$(grep -o "SOURCE_LOG_FILE='[a-z.0-9]*'" full.sql | head -1 | sed -E "s|.*'(.*)'|\1|")
```

```console runnable
$ echo "the log is $F3"
the log is bl.000001
```

Then two more rows arrive, after the dump was taken, and the log is
rotated so that the next part of the lesson has a boundary to point at.

```console runnable
$ mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 select 2, 'two'"
```

```console runnable
$ mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 select 3, 'three'"
```

```console runnable
$ mysql -u root -S my/s.sock -NB -e "flush binary logs"
```

```console runnable
$ mysql -u root -S my/s.sock -NB -e "show binary logs" | awk '{print $1}'
bl.000001
bl.000002
```

The two rows exist only in the log now, and the log can be asked what
they were.

```console runnable
$ mysqlbinlog --base64-output=DECODE-ROWS --verbose --start-position=$P3 my/$F3 2> /dev/null | grep -c "^### INSERT"
2
```

```console runnable
$ mysqlbinlog --base64-output=DECODE-ROWS --verbose --start-position=$P3 my/$F3 2> /dev/null | grep -E "^### (INSERT|  @)" | head -6
### INSERT INTO `lab1`.`t1`
###   @1=2
###   @2='two'
### INSERT INTO `lab1`.`t1`
###   @1=3
###   @2='three'
```

So the incremental part of a MySQL backup is the log from the recorded
position onwards. To prove it, throw the database away and restore the
dump.

```console runnable
$ mysql -u root -S my/s.sock -NB -e "drop database lab1"
```

```console runnable
$ mysql -u root -S my/s.sock -NB < full.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql -u root -S my/s.sock lab1 -t -e "select count(*) as n from t1"
+---+
| n |
+---+
| 1 |
+---+
```

One row, which is the state the dump was taken in. Then replay the log
from the position the dump recorded.

```console runnable
$ mysqlbinlog --start-position=$P3 my/$F3 2> /dev/null | mysql -u root -S my/s.sock; echo "exit $?"
exit 0
```

```console runnable
$ mysql -u root -S my/s.sock lab1 -t -e "select count(*) as n, min(a) as lowest, max(a) as highest from t1"
+---+--------+---------+
| n | lowest | highest |
+---+--------+---------+
| 3 |      1 |       3 |
+---+--------+---------+
```

Three rows. That is a full backup plus an incremental one, assembled by
two programs neither of which knows anything about blocks.

The difference between this and `pg_combinebackup` is not the result, it
is what has to be true for the result to be right. The log is a stream of
statements and row images, so replaying it is replaying history, and
history includes whatever you did to the database while restoring it.

```console runnable
$ L1=$(mysql -u root -S my/s.sock -NB -e "show binary logs" | awk '{print $1}' | tail -1)
```

```console runnable
$ mysqlbinlog --base64-output=DECODE-ROWS --verbose my/$L1 2> /dev/null | grep -c "^### INSERT"
3
```

```console runnable
$ mysqlbinlog --base64-output=DECODE-ROWS --verbose my/$L1 2> /dev/null | grep -c "^### DELETE"
0
```

Three row insertions in the newest log file, where only one of them came
from the application. The other two are the replay we just did, written
back into the log as it ran. Replay the newest file as well and you
replay your own restore. A Postgres incremental backup has no equivalent
of this problem, because it is a set of blocks and replaying a block
twice gives the same block.

## And in SQLite

There is no incremental backup in SQLite, and the shape of the library
is the reason. A database is a file, the backup interface copies pages
until it has copied all of them, and nothing anywhere records which
pages changed since a moment you name.

```console runnable
$ rm -f s.db s.db-wal s.db-shm s2.db
```

```console runnable
$ sqlite3 s.db "pragma journal_mode = wal" "create table t (a int primary key, b text)" "insert into t select value, hex(randomblob(16)) from generate_series(1, 2000)"
wal
```

```console runnable
$ sqlite3 s.db "pragma page_count" "pragma page_size"
30
4096
```

```console runnable
$ stat -c '%s %n' s.db
122880 s.db
```

The one thing in the file system that does know which pages changed is
the write-ahead log, and in write-ahead logging mode it is a separate
file. It is not there between connections.

```console runnable
$ ls s.db-wal 2>&1
ls: cannot access 's.db-wal': No such file or directory
```

Inside a connection, after changing five rows, it is.

```console runnable
$ sqlite3 s.db "update t set b = 'z' where a <= 5" ".shell stat -c '%s %n' s.db s.db-wal"
122880 s.db
4152 s.db-wal
```

One page. The database is thirty pages and the change is one page, and
that single frame of four thousand one hundred and fifty two bytes is as
close as SQLite comes to an incremental backup. It is not one, because it
is deleted the moment the last connection closes.

```console runnable
$ ls s.db-wal 2>&1
ls: cannot access 's.db-wal': No such file or directory
```

The backup command copies everything.

```console runnable
$ sqlite3 s.db ".backup s2.db"; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s %n' s.db s2.db
122880 s.db
122880 s2.db
```

Identical sizes, because a copy of a database is a copy of a database.
There is a separate program in the SQLite project that copies only the
changed pages over a network, and it is not in this distribution.

```console runnable
$ ls /usr/bin/sqlite3_rsync 2>&1
ls: cannot access '/usr/bin/sqlite3_rsync': No such file or directory
```

And the backup command's own options are about where the copy goes and
how, never about what to leave out.

```console runnable
$ sqlite3 s.db ".help backup"
.backup ?DB? FILE        Backup DB (default "main") to FILE
   Options:
       --append            Use the appendvfs
       --async             Write to FILE without journal and fsync()
```

```console runnable
$ sqlite3 s.db "select count(*) as n from pragma_function_list where name like '%backup%'"
0
```

The honest summary is that the three engines answer this question in
three different places. Postgres does it in the storage layer, with a
background process recording block numbers and a program that reassembles
files. MySQL does it in the replication layer, with a log of changes and
a client that replays them. SQLite does not do it at all, and the answer
for a SQLite database that is too big to copy every night is usually that
it should not have been a SQLite database.

## What to remember

An incremental base backup copies only the blocks that changed since an
earlier backup, and the earlier backup is named by handing
`pg_basebackup` that backup's manifest with the `--incremental` option.

The server cannot take one unless `summarize_wal` is on, because the list
of changed blocks comes from summary files that a background process
writes as it reads the log, and the attempt fails with a server error
rather than falling back to a full backup.

A summary file is cut at a checkpoint and is named after the timeline and
the two positions it covers, which is why every name is forty eight
characters long and why the view that lists them has three columns.

`pg_walsummary` prints a summary file as one line per relation and fork
with the block numbers as ranges, and `-i` prints them one block per
line, which is how you get the real count of changed blocks.

The two SQL functions read the same files from inside the server, and
`pg_wal_summary_contents` needs a range that an existing file covers,
which its error message proves by naming the file it tried to open.

An incremental backup is not a data directory. Its relation files are
replaced by files beginning with INCREMENTAL, its label carries an
INCREMENTAL FROM LSN line, and a server told to start on it refuses and
names `pg_combinebackup` in the hint.

An INCREMENTAL file for a relation nothing touched is twelve bytes, which
are a magic number, a block count of zero, and the number of pages the
relation had, so that a later truncation can be reproduced.

The part of a backup that an incremental backup does not shrink is the
write-ahead log that comes with it, so a twenty one megabyte incremental
backup of this lab is five megabytes of data and sixteen megabytes of log.

`pg_combinebackup` takes the full backup, then every incremental backup
in order, then an output directory, and its debugging dry run prints
exactly where each block of each reconstructed file would come from.

The four ways a chain is refused are a full backup that is not first, an
incremental backup that is first, a gap between two links, and an output
directory that is not empty, and a chain of one full backup is allowed
and simply copies.

Link mode hard links every file it can take verbatim, taking it from the
last backup in the chain that has the file in full, so writing to the
output directory afterwards writes into the backups.

A combined directory verifies against its manifest only until a server is
started on it, because starting renames the label and writes half a dozen
files the manifest has never heard of.

MySQL community has no incremental backup program, and the binary log
plus a dump that records its position is the whole mechanism, with the
catch that a replay is itself written to the log.

SQLite has no incremental backup at all, and the only artefact that knows
which pages changed is the write-ahead log file, which is removed when
the last connection closes.

```quiz
id: ib-q1
question: A cluster has been running for a month with the default settings, and somebody asks for an incremental base backup tonight. What happens?
options:
  - text: pg_basebackup fails with a server error saying incremental backups cannot be taken unless WAL summarization is enabled, and removes the directory it had created
    correct: true
    explain: summarize_wal is off by default, so no summary files exist and the server has no way to know which blocks changed. The refusal comes from the server rather than from the program, because the server is the side that would have to produce the list. pg_basebackup then deletes the data directory it had already made, which is why pointing it at a directory with something else in it is a bad idea.
  - text: It succeeds, because the server reads the write-ahead log directly to work out which blocks changed
    why: Reading a month of log at backup time is exactly the work the summarizer exists to avoid. Without summaries there is no fallback path at all.
  - text: It succeeds but silently takes a full backup instead
    why: There is no silent fallback. A request for an incremental backup that cannot be satisfied is refused, which is the right choice, since a full backup would be a surprise in both size and duration.
  - text: It fails with a client error from pg_basebackup before it connects
    why: The program cannot know the setting before it connects. The error arrives from the server when the backup is initiated.
```

```quiz
id: ib-q2
question: Every file in pg_wal/summaries has a name forty eight characters long. What do those characters hold?
options:
  - text: The timeline in eight digits, then the start and end positions in sixteen each, then the suffix
    correct: true
    explain: The name is the range, and nothing else. That is why pg_available_wal_summaries has exactly three columns, and why a file name can be built out of the view with string padding and no other information. The positions are written as hexadecimal with each half padded to eight digits, which is the same form pg_lsn prints.
  - text: A sequence number and a checksum of the contents
    why: There is no sequence number anywhere in the scheme. Summary files are identified by the range of log they cover, so two clusters at the same position produce the same name.
  - text: The timeline and a timestamp
    why: Nothing in the name is a time. Summaries are cut at checkpoints, and the boundaries are positions in the log.
  - text: The file node of the relation the summary is about
    why: One summary file covers every relation written in its range. A file per relation would be unbounded in number.
```

```quiz
id: ib-q3
question: You checkpoint, do some work, and want to read the summary that covers that work. What has to happen before the file exists?
options:
  - text: Another checkpoint, because a summary file is cut at a checkpoint
    correct: true
    explain: The summarizer ends a summary when it reaches a checkpoint record, which is what makes a range of the log isolatable by checkpointing before and after the work. On a cluster with the timer at an hour and the size limit raised, nothing checkpoints on its own, so the second checkpoint has to be asked for and the wait is for the view to report the new summary rather than for a fixed number of seconds.
  - text: A segment switch, because summaries are one per segment
    why: Summaries are not segment aligned. The first one in this lab starts part way into a segment, and others span two of them.
  - text: Nothing, the summarizer writes continuously as the log is written
    why: It reads continuously, but a file is only closed and named at a cut, and until then there is nothing to open.
  - text: wal_summary_keep_time has to elapse
    why: That setting is how long a finished summary is kept. It has nothing to do with when one is written.
```

```quiz
id: ib-q4
question: pg_walsummary prints a line reading FORK main with blocks 0..333 for a relation. What does pg_walsummary -i print for that relation?
options:
  - text: Three hundred and thirty four lines, one per block
    correct: true
    explain: The ranges are how the program presents a set of block numbers, not how the file stores them. The individual form is the one to use when you want the count of changed blocks, because a range tells you the extent of the change and not its size. In this lab the whole summary is four lines as ranges and four hundred and forty seven lines individually.
  - text: The same line, since -i only changes the order
    why: It changes ranges into individual numbers. There is no option that only reorders.
  - text: Two lines, one for the first block and one for the last
    why: That is what the range line already tells you. The individual form lists every block between them.
  - text: Three hundred and thirty four lines only if every block in the range was really modified, and fewer otherwise
    why: A range in a summary file means every block in it, so the two forms always agree on the count.
```

```quiz
id: ib-q5
question: An incremental backup contains a file called INCREMENTAL.16392 that is twelve bytes long. What are those twelve bytes, and what is the third field for?
options:
  - text: A magic number, a block count of zero, and the number of pages the relation had when the backup was taken, so that a truncation can be reproduced
    correct: true
    explain: Nothing in the relation changed, so there are no blocks to carry, and the file exists only to say so. The third field is the length of the relation at backup time. Without it, rebuilding the file from the chain would have no way to know that the relation had got shorter, and the result would contain pages the server had already thrown away.
  - text: A magic number, a block count of zero, and a checksum of the file in the previous backup
    why: Checksums live in the manifest, not in the file. The twelve bytes carry no checksum.
  - text: A magic number, the file node, and the modification time
    why: The file node is in the name and the time is in the manifest. The header holds a block count and a length.
  - text: A magic number, a block count of zero, and the position the backup started at
    why: The position is in the backup label, once, rather than in each of six hundred odd files.
```

```quiz
id: ib-q6
question: An incremental backup has six hundred and seventy six INCREMENTAL files in it, and the debugging dry run of pg_combinebackup says it would reconstruct three files. Why three?
options:
  - text: Because an INCREMENTAL file with no blocks in it is not reconstructed, the output file is simply copied from the full backup
    correct: true
    explain: Six hundred and seventy three of those relations did not change, so their INCREMENTAL files are twelve or so bytes of header saying nothing happened. There is nothing to assemble, so the output is the full backup's copy of the file, which is why the plan has nine hundred and eighty three copy lines. Only a relation whose blocks actually changed needs building out of pieces, and the plan says how many blocks come from each input.
  - text: Because the dry run only reports the first few files and the real run would do all six hundred and seventy six
    why: The dry run is the complete plan. Its line count is about a thousand, one per file.
  - text: Because only three relations are in the chain's last backup
    why: Every relation is in every backup of the chain. What differs is whether its file carries blocks.
  - text: Because the other six hundred and seventy three are reconstructed without being mentioned
    why: The debugging output names every file it touches, as a copy or as a reconstruction.
```

```quiz
id: ib-q7
question: Somebody points pg_ctl at an incremental backup directory and starts it. What do they get?
options:
  - text: A FATAL saying this is an incremental backup and not a data directory, with a hint naming pg_combinebackup
    correct: true
    explain: The server reads backup_label, sees the INCREMENTAL FROM LSN line, and refuses before it touches anything else. It is the clearest refusal in the module, because it names the program you were supposed to run. Note that pg_verifybackup is perfectly happy with the same directory, since verifying says the directory is what the server produced rather than that it is usable.
  - text: A server that starts and then errors on the first query touching a changed relation
    why: Nothing of the sort is possible, because the refusal happens before the files are read at all.
  - text: A server that starts after automatically combining the chain
    why: The server has no idea where the rest of the chain is. Only you know that, which is why combining is a separate program with the directories as arguments.
  - text: A refusal from pg_verifybackup, which runs first
    why: pg_ctl does not run pg_verifybackup, and in this case it would have said the backup was fine.
```

```quiz
id: ib-q8
question: A chain is combined with the link option and a server is started on the output directory. What has happened to the backups?
options:
  - text: They may no longer be the backups, because the output shares file system inodes with them and the running server writes through those links
    correct: true
    explain: Link mode hard links every file it can take verbatim, and the file is taken from the last backup in the chain that holds it in full. A hard link is not a copy, so writing to the output directory writes to the same blocks the backup is pointing at. The warning the program prints about destructively modifying the input directories is literal. Link mode is for a restore you are about to promote and never for one after which the backups still matter.
  - text: Nothing, because hard links are copied on write
    why: Copy on write is what the clone option asks the file system for. A hard link is two names for one file.
  - text: Only the full backup is at risk, since that is where unchanged files come from
    why: Unchanged files are taken from the newest backup in the chain that has them in full, so the incremental backups are at risk too.
  - text: Nothing, because the server only writes to the files it reconstructed
    why: A running server writes to the control file, the log, the clog and any relation that gets touched, and most of those are links.
```

```quiz
id: ib-q9
question: A nightly script verifies the data directory of a standby that was built by pg_combinebackup and has been running for a week. What does it report?
options:
  - text: A dozen errors every night, none of which means anything is wrong
    correct: true
    explain: Starting a cluster renames backup_label to backup_label.old and writes postmaster.opts, the cache files, the statistics file and more, so the directory stops matching its manifest at the first start. A combined directory can be verified, and the time to do it is before the first start. After that the verification is reporting the difference between a backup and a running cluster, which is a difference that is supposed to exist.
  - text: Nothing, because the manifest is updated as the server runs
    why: No server updates a backup manifest. It is written once by whatever produced the directory.
  - text: A checksum mismatch on every relation that has changed since the restore
    why: That happens too, but it is not the interesting part, and the first errors are the files the manifest has never heard of.
  - text: A refusal, because pg_verifybackup will not read a running cluster's directory
    why: It reads the directory happily. Nothing stops it, which is exactly why the script is a trap.
```

```task
id: ib-summaries
title: Summarization and the files it writes
folder: /home/learner/lab/ib-summaries
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ib-summaries
  rm -f /home/learner/lab/ib-summaries/summaries.txt /home/learner/lab/ib-summaries/window.txt /home/learner/lab/ib-summaries/contents.txt /home/learner/lab/ib-summaries/refusals.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6096 whose socket lives in the task folder, with autovacuum off and an empty log prefix and summarization on and the checkpoint timer turned off, holding a table of twenty thousand rows with one index on it, and checkpoint it.

  Then produce four files:

  1. `summaries.txt` -- the setting that turns summarization on and the one that says how long the files are kept, each with its unit and the context that says how it can be changed, then the number of background processes doing the work, then the directory the files land in, then the length of every name in that directory, then whether any summary exists at all
  2. `window.txt` -- the number of summaries whose end position is past a position read from the server before some work, then the length of the name of the first of them, then what the program prints for that file, then the number of lines that is, then the number of lines the one-block-per-line form prints, then the exit status of the quiet form behind the word exit
  3. `contents.txt` -- the name and filenode of the table and of its index, then the number of blocks the summary carries per relation and fork, then the first and last block number per relation in the main fork, then the error an arbitrary range of positions gives with the constructed name masked
  4. `refusals.txt` -- three refusals with the exit status of each behind the word exit, which are a file that is not a summary, a summary file that is not there, and no file at all
hints:
  - 'Both settings can be changed with a reload, so the way to read them is out of the settings view rather than out of a configuration file.'
  - 'A summary is cut at a checkpoint rather than at a log switch, so a window worth reading needs a checkpoint after the work as well as before it.'
  - 'The name of a summary file is a timeline and two positions padded to eight hex digits each, which the catalog view will assemble for you.'
  - 'One of the two ways to see what a summary carries is the program and the other is a function in the server, and they agree because they read the same file.'
solution: |
  cd /home/learner/lab/ib-summaries
  rm -f summaries.txt window.txt contents.txt refusals.txt p.log w.sql
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop > /dev/null 2>&1; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6096" "unix_socket_directories = '/home/learner/lab/ib-summaries'" "listen_addresses = ''" "log_line_prefix = ''" "summarize_wal = on" "checkpoint_timeout = 1h" "max_wal_size = 4GB" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ib-summaries
  export PGPORT=6096
  export PGDATABASE=postgres
  timeout 60 sh -c 'until pg_isready -q; do sleep 1; done'
  psql -w -X -q -c "create table t1 (a int primary key, b text)"
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 20000) i"
  psql -w -X -q -c "checkpoint"
  psql -w -X -tAc "select setting || ' ' || coalesce(unit, 'no unit') || ' ' || context from pg_settings where name = 'summarize_wal'" >> summaries.txt
  psql -w -X -tAc "select setting || ' ' || coalesce(unit, 'no unit') || ' ' || context from pg_settings where name = 'wal_summary_keep_time'" >> summaries.txt
  psql -w -X -tAc "select count(*) as walsummarizers from pg_stat_activity where backend_type = 'walsummarizer'" >> summaries.txt
  ls -d p/pg_wal/summaries >> summaries.txt
  ls p/pg_wal/summaries | awk '{print length($0)}' | sort -u >> summaries.txt
  psql -w -X -tAc "select count(*) > 0 from pg_available_wal_summaries()" >> summaries.txt
  P1=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
  printf '%s\n' "select count(*) from pg_available_wal_summaries() where end_lsn > '$P1'" > w.sql
  psql -w -X -q -c "update t1 set b = upper(b)"
  psql -w -X -q -c "checkpoint"
  timeout 90 sh -c 'until [ "$(psql -w -X -tAf w.sql)" -ge 1 ]; do sleep 1; done'
  psql -w -X -tAf w.sql >> window.txt
  N1=$(psql -w -X -tAc "select upper(lpad(to_hex(tli), 8, '0') || lpad(split_part(start_lsn::text, '/', 1), 8, '0') || lpad(split_part(start_lsn::text, '/', 2), 8, '0') || lpad(split_part(end_lsn::text, '/', 1), 8, '0') || lpad(split_part(end_lsn::text, '/', 2), 8, '0')) || '.summary' from pg_available_wal_summaries() where end_lsn > '$P1' order by end_lsn limit 1")
  expr length "$N1" >> window.txt
  pg_walsummary p/pg_wal/summaries/$N1 >> window.txt
  pg_walsummary p/pg_wal/summaries/$N1 | wc -l >> window.txt
  pg_walsummary -i p/pg_wal/summaries/$N1 | wc -l >> window.txt
  pg_walsummary -q p/pg_wal/summaries/$N1; echo "exit $?" >> window.txt
  psql -w -X -tAc "select relname || ' ' || relfilenode from pg_class where relname in ('t1', 't1_pkey') order by relname" >> contents.txt
  psql -w -X -c "select c.relfilenode, c.relforknumber, count(*) as blocks from pg_available_wal_summaries() s, lateral pg_wal_summary_contents(s.tli, s.start_lsn, s.end_lsn) c where s.end_lsn > '$P1' group by 1, 2 order by 1, 2" >> contents.txt
  psql -w -X -c "select c.relfilenode, min(c.relblocknumber) as first, max(c.relblocknumber) as last from pg_available_wal_summaries() s, lateral pg_wal_summary_contents(s.tli, s.start_lsn, s.end_lsn) c where s.end_lsn > '$P1' and c.relforknumber = 0 group by 1 order by 1" >> contents.txt
  P2=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
  psql -w -X -c "select count(*) from pg_wal_summary_contents(1, '$P1', '$P2')" 2>&1 | sed -E 's|[0-9A-F]{40}|<the timeline and the two positions>|' >> contents.txt
  pg_walsummary p/postgresql.conf >> refusals.txt 2>&1
  pg_walsummary p/postgresql.conf > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  pg_walsummary p/pg_wal/summaries/nosuch.summary >> refusals.txt 2>&1
  pg_walsummary p/pg_wal/summaries/nosuch.summary > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  pg_walsummary >> refusals.txt 2>&1
  pg_walsummary > /dev/null 2>&1; echo "exit $?" >> refusals.txt
checks:
  - name: "The two settings and the directory"
    run: cd /home/learner/lab/ib-summaries && test -s summaries.txt && cat summaries.txt
    expect: |
      on no unit sighup
      14400 min sighup
      1
      p/pg_wal/summaries
      48
      t
  - name: "One summary and what the program says"
    run: cd /home/learner/lab/ib-summaries && test -s window.txt && cat window.txt
    expect: |
      1
      48
      TS 1663, DB 5, REL 16384, FORK main: blocks 0..333
      TS 1663, DB 5, REL 16390, FORK main: blocks 1..111
      2
      445
      exit 0
  - name: "The same contents over SQL"
    run: cd /home/learner/lab/ib-summaries && test -s contents.txt && cat contents.txt
    expect: |
      t1 16384
      t1_pkey 16390
       relfilenode | relforknumber | blocks 
      -------------+---------------+--------
             16384 |             0 |    334
             16390 |             0 |    111
      (2 rows)

       relfilenode | first | last 
      -------------+-------+------
             16384 |     0 |  333
             16390 |     1 |  111
      (2 rows)

      ERROR:  could not open file "pg_wal/summaries/<the timeline and the two positions>.summary": No such file or directory
  - name: "Three refusals"
    run: cd /home/learner/lab/ib-summaries && test -s refusals.txt && cat refusals.txt
    expect: |
      pg_walsummary: error: file "p/postgresql.conf" has wrong magic number: expected 1697321851, found 757932067
      exit 1
      pg_walsummary: error: could not open file "p/pg_wal/summaries/nosuch.summary": No such file or directory
      exit 1
      pg_walsummary: error: no input files specified
      pg_walsummary: hint: Try "pg_walsummary --help" for more information.
      exit 1
```
```task
id: ib-incremental
title: A full backup and an incremental one
folder: /home/learner/lab/ib-incremental
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ib-incremental
  rm -f /home/learner/lab/ib-incremental/full.txt /home/learner/lab/ib-incremental/incremental.txt /home/learner/lab/ib-incremental/files.txt /home/learner/lab/ib-incremental/start.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6097 whose socket lives in the task folder, with autovacuum off and an empty log prefix and summarization on and the checkpoint timer turned off, holding one table of fifty thousand rows and a second of twenty thousand, both with a primary key, vacuumed and analyzed and checkpointed. Take a full backup of it, change fifty rows of the first table, and take an incremental backup measured against the full one.

  Then produce four files:

  1. `full.txt` -- the size of the data part and of the log part of the full backup, then the number of entries at its top level, then the number of files its manifest lists, then the number of lines its label has
  2. `incremental.txt` -- the same two sizes for the incremental backup, then the number of files in one database directory whose names begin with the word INCREMENTAL, then the number of manifest lines carrying that word, then the number of lines its label has, then the two lines of that label the full backup does not have with the position masked
  3. `files.txt` -- the name and filenode and page count of both tables, then the size of the changed table in the full backup and in the incremental one, then the same two sizes for the table nothing touched, then the first two lines of a byte dump of the changed table's incremental file, then the whole byte dump of the untouched table's incremental file
  4. `start.txt` -- what verifying the incremental backup says and its exit status behind the word exit, then the exit status of an attempt to start a copy of it as a cluster, then the two log lines that attempt leaves behind
hints:
  - 'An incremental backup needs the manifest of the backup it is measured against, and that manifest is a file inside the earlier backup directory.'
  - 'The log part of a backup is streamed rather than copied, so it comes out the same size whether the backup is full or incremental.'
  - 'A table nothing touched still gets a file in the incremental backup, and the size of that file is the whole point of the measurement.'
  - 'An incremental backup is not a data directory, so start a copy of it rather than the backup itself, since the attempt leaves a file behind.'
solution: |
  cd /home/learner/lab/ib-incremental
  rm -f full.txt incremental.txt files.txt start.txt p.log
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop > /dev/null 2>&1; fi
  if [ -f i1try/postmaster.pid ]; then pg_ctl -D i1try -m immediate stop > /dev/null 2>&1; fi
  rm -rf p f1 i1 i1try
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6097" "unix_socket_directories = '/home/learner/lab/ib-incremental'" "listen_addresses = ''" "log_line_prefix = ''" "summarize_wal = on" "checkpoint_timeout = 1h" "max_wal_size = 4GB" "max_wal_senders = 4" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ib-incremental
  export PGPORT=6097
  export PGDATABASE=postgres
  timeout 60 sh -c 'until pg_isready -q; do sleep 1; done'
  psql -w -X -q -c "create table t1 (a int primary key, b text)"
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 50000) i"
  psql -w -X -q -c "create table t2 (a int primary key, b text)"
  psql -w -X -q -c "insert into t2 select i, md5(i::text) from generate_series(1, 20000) i"
  psql -w -X -q -c "vacuum analyze"
  psql -w -X -q -c "checkpoint"
  pg_basebackup -h /home/learner/lab/ib-incremental -p 6097 -D f1 -X stream
  du -sk f1/base >> full.txt
  du -sk f1/pg_wal >> full.txt
  ls f1 | wc -l >> full.txt
  grep -c '"Path"' f1/backup_manifest >> full.txt
  wc -l < f1/backup_label >> full.txt
  psql -w -X -q -c "update t1 set b = 'changed' where a <= 50"
  psql -w -X -q -c "checkpoint"
  timeout 90 sh -c 'until [ "$(psql -w -X -tAc "select count(*) from pg_available_wal_summaries()")" -ge 2 ]; do sleep 1; done'
  pg_basebackup -h /home/learner/lab/ib-incremental -p 6097 -D i1 -X stream --incremental=f1/backup_manifest
  du -sk i1/base >> incremental.txt
  du -sk i1/pg_wal >> incremental.txt
  ls i1/base/5 | grep -c '^INCREMENTAL' >> incremental.txt
  grep -c 'INCREMENTAL' i1/backup_manifest >> incremental.txt
  wc -l < i1/backup_label >> incremental.txt
  grep INCREMENTAL i1/backup_label | sed -E 's|[0-9A-F]+/[0-9A-F]+|<a position>|' >> incremental.txt
  psql -w -X -tAc "select relname || ' ' || relfilenode || ' ' || relpages from pg_class where relname in ('t1', 't2') order by relname" >> files.txt
  F1=$(psql -w -X -tAc "select relfilenode from pg_class where relname = 't1'")
  F2=$(psql -w -X -tAc "select relfilenode from pg_class where relname = 't2'")
  stat -c '%s t1 in the full backup' f1/base/5/$F1 >> files.txt
  stat -c '%s t1 in the incremental backup' i1/base/5/INCREMENTAL.$F1 >> files.txt
  stat -c '%s t2 in the full backup' f1/base/5/$F2 >> files.txt
  stat -c '%s t2 in the incremental backup' i1/base/5/INCREMENTAL.$F2 >> files.txt
  od -A d -t x1 i1/base/5/INCREMENTAL.$F1 | head -2 >> files.txt
  od -A d -t x1 i1/base/5/INCREMENTAL.$F2 >> files.txt
  pg_verifybackup i1 >> start.txt 2>&1
  pg_verifybackup i1 > /dev/null 2>&1; echo "exit $?" >> start.txt
  cp -a i1 i1try
  pg_ctl -D i1try -l i1try.log -o "-p 5911 -k /home/learner/lab/ib-incremental" start > /dev/null 2>&1; echo "exit $?" >> start.txt
  grep -E "FATAL|HINT" i1try.log >> start.txt
  rm -rf i1try i1try.log
checks:
  - name: "A full backup"
    run: cd /home/learner/lab/ib-incremental && test -s full.txt && cat full.txt
    expect: |
      29072	f1/base
      16396	f1/pg_wal
      24
      980
      7
  - name: "An incremental backup"
    run: cd /home/learner/lab/ib-incremental && test -s incremental.txt && cat incremental.txt
    expect: |
      5364	i1/base
      16396	i1/pg_wal
      216
      672
      9
      INCREMENTAL FROM LSN: <a position>
      INCREMENTAL FROM TLI: 1
  - name: "Two files inside it"
    run: cd /home/learner/lab/ib-incremental && test -s files.txt && cat files.txt
    expect: |
      t1 16384 417
      t2 16392 167
      3416064 t1 in the full backup
      24576 t1 in the incremental backup
      1368064 t2 in the full backup
      12 t2 in the incremental backup
      0000000 0d 1f ae d3 02 00 00 00 a1 01 00 00 00 00 00 00
      0000016 a0 01 00 00 00 00 00 00 00 00 00 00 00 00 00 00
      0000000 0d 1f ae d3 00 00 00 00 a7 00 00 00
      0000012
  - name: "Verifying it and starting it"
    run: cd /home/learner/lab/ib-incremental && test -s start.txt && cat start.txt
    expect: |
      backup successfully verified
      exit 0
      exit 1
      FATAL:  this is an incremental backup, not a data directory
      HINT:  Use pg_combinebackup to reconstruct a valid data directory.
```
```task
id: ib-combine
title: Reconstruction, a chain and two other engines
folder: /home/learner/lab/ib-combine
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ib-combine
  rm -f /home/learner/lab/ib-combine/combine.txt /home/learner/lab/ib-combine/chain.txt /home/learner/lab/ib-combine/engines.txt /home/learner/lab/ib-combine/sqlite.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6098 whose socket lives in the task folder, with autovacuum off and an empty log prefix and summarization on and the checkpoint timer turned off, holding a table of fifty thousand rows with a primary key. Take a full backup, then two incremental backups one after the other with fifty rows changed before the first and sixty one before the second. Beside them initialize and start a MySQL server of your own on port 3308 with its own data directory and binary log under the task folder, and make a SQLite database of two thousand rows.

  Then produce four files:

  1. `combine.txt` -- the four kinds of line a dry run of the reconstruction prints with every file name masked and the count in front, then the three lines naming a file it would rebuild, then the six lines saying how many blocks it would read from where sorted, then the exit status of the real run behind the word exit, then the size of the data part of the full backup and of the combined one, then the number of entries at the top level of the combined one, then the number of files in one of its database directories whose names begin with the word INCREMENTAL, then what verifying it says
  2. `chain.txt` -- the exit status of combining a chain of three behind the word exit, then the size of its data part, then what verifying it says, then the number of rows in the table once it has been started and the number of them carrying a changed value, then four refusals with the exit status of each behind the word exit, which are an incremental backup given first, a full backup given second, a gap in the chain with the positions masked, and a target directory that is not empty
  3. `engines.txt` -- the number of incremental backup programs MySQL ships, then the two plugin files whose names suggest one, then the number of clone plugins installed, then the line a dump records about the position it was taken at with the position masked, then the number of row insert events the log file written after that dump holds, then the number of rows restoring the dump alone gives and the number after that log file has been replayed on top of it
  4. `sqlite.txt` -- the page size and page count of the database, then its size on disk and the size of a copy the backup command makes and what the integrity check says about that copy, then the journal mode it had, then the size of the log inside a connection once the mode is write-ahead logging, then what is left of that log once the connection has closed, then the number of programs that copy a database over a network and the number of SQL functions with backup in the name
hints:
  - 'The dry run form prints what it would do without doing it, which is how the plan becomes a reading rather than a claim.'
  - 'A chain is given in order from the full backup to the newest incremental one, and every link has to be the one the next was measured against.'
  - 'Starting the combined directory on a port of its own without editing anything inside it keeps the directory verifiable afterwards.'
  - 'MySQL has no program for this at all, so the nearest thing is a dump that records a position and the log file written after it.'
solution: |
  cd /home/learner/lab/ib-combine
  rm -f combine.txt chain.txt engines.txt sqlite.txt p.log c1.log
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop > /dev/null 2>&1; fi
  if [ -f c1/postmaster.pid ]; then pg_ctl -D c1 -m immediate stop > /dev/null 2>&1; fi
  if [ -S my/s.sock ]; then mysqladmin -u root -S my/s.sock shutdown > /dev/null 2>&1; fi
  M1=$(cat my/m.pid 2>/dev/null)
  if [ -n "$M1" ] && grep -qa mysqld /proc/$M1/cmdline 2>/dev/null; then kill -TERM $M1; fi
  timeout 30 sh -c 'while [ -S my/s.sock ]; do sleep 1; done'
  rm -rf p f1 i1 i2 c1 c2 c9 my s.db s.db-wal s.db-shm s2.db
  mkdir -p my
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6098" "unix_socket_directories = '/home/learner/lab/ib-combine'" "listen_addresses = ''" "log_line_prefix = ''" "summarize_wal = on" "checkpoint_timeout = 1h" "max_wal_size = 4GB" "max_wal_senders = 4" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/ib-combine
  export PGPORT=6098
  export PGDATABASE=postgres
  timeout 60 sh -c 'until pg_isready -q; do sleep 1; done'
  psql -w -X -q -c "create table t1 (a int primary key, b text)"
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 50000) i"
  psql -w -X -q -c "vacuum analyze"
  psql -w -X -q -c "checkpoint"
  pg_basebackup -h /home/learner/lab/ib-combine -p 6098 -D f1 -X stream
  psql -w -X -q -c "update t1 set b = 'changed' where a <= 50"
  psql -w -X -q -c "checkpoint"
  timeout 90 sh -c 'until [ "$(psql -w -X -tAc "select count(*) from pg_available_wal_summaries()")" -ge 2 ]; do sleep 1; done'
  pg_basebackup -h /home/learner/lab/ib-combine -p 6098 -D i1 -X stream --incremental=f1/backup_manifest
  psql -w -X -q -c "update t1 set b = 'again' where a between 100 and 160"
  psql -w -X -q -c "checkpoint"
  timeout 90 sh -c 'until [ "$(psql -w -X -tAc "select count(*) from pg_available_wal_summaries()")" -ge 3 ]; do sleep 1; done'
  pg_basebackup -h /home/learner/lab/ib-combine -p 6098 -D i2 -X stream --incremental=i1/backup_manifest
  pg_combinebackup -d -n f1 i1 -o c1 2>&1 | sed -E 's|"[^"]*"|<a file>|g' | sort | uniq -c | sort -rn | head -4 | sed -E 's|^ +||' >> combine.txt
  pg_combinebackup -d -n f1 i1 -o c1 2>&1 | grep "would reconstruct" | sort >> combine.txt
  pg_combinebackup -d -n f1 i1 -o c1 2>&1 | grep "would have read" | sort >> combine.txt
  pg_combinebackup f1 i1 -o c1; echo "exit $?" >> combine.txt
  du -sk f1/base >> combine.txt
  du -sk c1/base >> combine.txt
  ls c1 | wc -l >> combine.txt
  ls c1/base/5 | grep -c '^INCREMENTAL' >> combine.txt
  pg_verifybackup c1 >> combine.txt 2>&1
  pg_combinebackup f1 i1 i2 -o c2; echo "exit $?" >> chain.txt
  du -sk c2/base >> chain.txt
  pg_verifybackup c2 >> chain.txt 2>&1
  pg_ctl -D c2 -l c1.log -o "-p 5909 -k /home/learner/lab/ib-combine" start > /dev/null
  timeout 60 sh -c 'until pg_isready -q -p 5909; do sleep 1; done'
  psql -w -X -p 5909 -tAc "select count(*) as rows_in_t1 from t1" >> chain.txt
  psql -w -X -p 5909 -tAc "select count(*) as changed from t1 where b in ('changed', 'again')" >> chain.txt
  pg_ctl -D c2 -m fast stop > /dev/null
  pg_combinebackup i1 -o c9 >> chain.txt 2>&1
  pg_combinebackup i1 -o c9 > /dev/null 2>&1; echo "exit $?" >> chain.txt
  pg_combinebackup i1 f1 -o c9 2>&1 | sed -E 's|system identifier is [0-9]+|system identifier is <the identifier>|' >> chain.txt
  pg_combinebackup i1 f1 -o c9 > /dev/null 2>&1; echo "exit $?" >> chain.txt
  pg_combinebackup f1 i2 -o c9 2>&1 | sed -E 's|[0-9A-F]+/[0-9A-F]+|<a position>|g' >> chain.txt
  pg_combinebackup f1 i2 -o c9 > /dev/null 2>&1; echo "exit $?" >> chain.txt
  pg_combinebackup f1 i1 -o c1 >> chain.txt 2>&1
  pg_combinebackup f1 i1 -o c1 > /dev/null 2>&1; echo "exit $?" >> chain.txt
  mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/ib-combine/my/d --log-error=/home/learner/lab/ib-combine/my/e.log > /dev/null 2>&1
  mysqld --no-defaults --daemonize --datadir=/home/learner/lab/ib-combine/my/d --port=3308 --socket=/home/learner/lab/ib-combine/my/s.sock --pid-file=/home/learner/lab/ib-combine/my/m.pid --log-error=/home/learner/lab/ib-combine/my/e.log --log-bin=/home/learner/lab/ib-combine/my/bl --server-id=1 --mysqlx=OFF > /dev/null 2>&1
  timeout 60 sh -c 'until [ -S my/s.sock ]; do sleep 1; done'
  echo "incremental programs $(ls /usr/bin /usr/local/bin 2>/dev/null | grep -cE '^(mysqlbackup|xtrabackup|mysqlhotcopy)$')" >> engines.txt
  ls /usr/lib/mysql/plugin | grep -E "mysqlbackup|clone" >> engines.txt
  mysql -u root -S my/s.sock -NB -e "select count(*) as clone_plugins from information_schema.plugins where plugin_name like '%clone%'" >> engines.txt
  mysql -u root -S my/s.sock -NB -e "create database lab1" > /dev/null
  mysql -u root -S my/s.sock lab1 -NB -e "create table t1 (a int primary key, b char(32))" > /dev/null
  mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 values (1, md5('1')), (2, md5('2')), (3, md5('3'))" > /dev/null
  mysqldump -u root -S my/s.sock --source-data=2 --single-transaction --databases lab1 > my/d1.sql 2>/dev/null
  grep "SOURCE_LOG_FILE" my/d1.sql | sed -E 's|SOURCE_LOG_POS=[0-9]+|SOURCE_LOG_POS=<a position>|' >> engines.txt
  mysql -u root -S my/s.sock -NB -e "flush binary logs" > /dev/null
  L1=$(mysql -u root -S my/s.sock -NB -e "show binary logs" | tail -1 | awk '{print $1}')
  mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 values (4, md5('4')), (5, md5('5'))" > /dev/null
  mysql -u root -S my/s.sock -NB -e "flush binary logs" > /dev/null
  echo "insert events after the dump $(mysqlbinlog --base64-output=DECODE-ROWS --verbose my/$L1 | grep -c '^### INSERT')" >> engines.txt
  mysql -u root -S my/s.sock -NB -e "drop database lab1" > /dev/null
  mysql -u root -S my/s.sock < my/d1.sql
  mysql -u root -S my/s.sock lab1 -NB -e "select count(*) as rows_from_the_dump_alone from t1" >> engines.txt
  mysqlbinlog my/$L1 | mysql -u root -S my/s.sock
  mysql -u root -S my/s.sock lab1 -NB -e "select count(*) as rows_after_the_log from t1" >> engines.txt
  mysqladmin -u root -S my/s.sock shutdown
  timeout 30 sh -c 'while [ -S my/s.sock ]; do sleep 1; done'
  sqlite3 s.db "create table t (a int, b text)" "insert into t select value, hex(randomblob(16)) from generate_series(1, 2000)" > /dev/null
  sqlite3 s.db "pragma page_size" "pragma page_count" >> sqlite.txt
  stat -c '%s the database' s.db >> sqlite.txt
  sqlite3 s.db ".backup s2.db" > /dev/null
  stat -c '%s the copy' s2.db >> sqlite.txt
  sqlite3 s2.db "pragma integrity_check" >> sqlite.txt
  sqlite3 s.db "pragma journal_mode" >> sqlite.txt
  sqlite3 s.db "pragma journal_mode = wal" > /dev/null
  sqlite3 s.db "insert into t values (2002, 'y')" ".shell stat -c '%s the log inside a connection' s.db-wal" >> sqlite.txt 2>&1
  ls s.db-wal >> sqlite.txt 2>&1
  echo "rsync programs $(ls /usr/bin 2>/dev/null | grep -c '^sqlite3_rsync$')" >> sqlite.txt
  sqlite3 s.db "select count(*) as backup_functions from pragma_function_list where name like '%backup%'" >> sqlite.txt
checks:
  - name: "The plan and the reconstruction"
    run: cd /home/learner/lab/ib-combine && test -s combine.txt && cat combine.txt
    expect: |
      971 pg_combinebackup: would copy <a file> to <a file>
      27 pg_combinebackup: would create directory <a file>
      4 pg_combinebackup: reading <a file>
      2 pg_combinebackup: would have read 1 blocks from <a file>
      pg_combinebackup: would reconstruct "c1/base/5/16384" (417 blocks, checksum CRC32C)
      pg_combinebackup: would reconstruct "c1/base/5/16390" (139 blocks, checksum CRC32C)
      pg_combinebackup: would reconstruct "c1/base/5/2619" (30 blocks, checksum CRC32C)
      pg_combinebackup: would have read 1 blocks from "i1/base/5/INCREMENTAL.16390"
      pg_combinebackup: would have read 1 blocks from "i1/base/5/INCREMENTAL.2619"
      pg_combinebackup: would have read 138 blocks from "f1/base/5/16390"
      pg_combinebackup: would have read 2 blocks from "i1/base/5/INCREMENTAL.16384"
      pg_combinebackup: would have read 29 blocks from "f1/base/5/2619"
      pg_combinebackup: would have read 415 blocks from "f1/base/5/16384"
      exit 0
      27216	f1/base
      27216	c1/base
      24
      0
      backup successfully verified
  - name: "A chain of three and four refusals"
    run: cd /home/learner/lab/ib-combine && test -s chain.txt && cat chain.txt
    expect: |
      exit 0
      27224	c2/base
      backup successfully verified
      50000
      111
      pg_combinebackup: error: backup at "i1" is an incremental backup, but the first backup should be a full backup
      exit 1
      pg_combinebackup: error: backup at "f1" is a full backup, but only the first backup should be a full backup
      exit 1
      pg_combinebackup: error: backup at "f1" starts at LSN <a position>, but expected <a position>
      exit 1
      pg_combinebackup: error: directory "c1" exists but is not empty
      exit 1
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/ib-combine && test -s engines.txt && cat engines.txt
    expect: |
      incremental programs 0
      component_mysqlbackup.so
      mysql_clone.so
      0
      -- CHANGE REPLICATION SOURCE TO SOURCE_LOG_FILE='bl.000001', SOURCE_LOG_POS=<a position>;
      insert events after the dump 2
      3
      5
  - name: "And in SQLite"
    run: cd /home/learner/lab/ib-combine && test -s sqlite.txt && cat sqlite.txt
    expect: |
      4096
      23
      94208 the database
      94208 the copy
      ok
      delete
      4152 the log inside a connection
      ls: cannot access 's.db-wal': No such file or directory
      rsync programs 0
      0
```
