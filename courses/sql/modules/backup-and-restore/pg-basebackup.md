---
id: pg-basebackup
title: "pg_basebackup"
summary: "Take a physical copy of a running cluster, start it somewhere else, and say what it can and cannot give you that a dump cannot."
minutes: 55
objectives:
  - "Name the four settings and the one pg_hba line a base backup needs"
  - "Read a backup label and a backup manifest field by field"
  - "Start a copy as a cluster of its own, and say what the log reports while it does"
  - "Choose a format, a compression method and a write-ahead log method, and say what each one costs"
  - "Take an incremental backup and put it back together, and say what a physical backup cannot do at all"
---

The three lessons before this one described a database. This one copies it.

A dump is a description: statements that build the objects again and rows to put in them. A base backup is the files, the pages as they sit on the disk, every database in the cluster at once, plus enough write-ahead log to make them consistent. That difference decides everything else. A dump restores into a different major version on a different machine with a different page size and cannot give you a moment in the past. A copy of the files restores only into a server built the same way, and is the one thing a point in time recovery can start from, which is what [[durability-and-recovery]] spent a module on.

The program is `pg_basebackup`. It is a client. It connects to a running server over the replication protocol, asks for a copy of the whole data directory, and writes it where you say.

The cluster for the lesson is on port 5825, with autovacuum off and an empty log line prefix so that anything a server writes can be quoted as it comes.

## What it needs

```console runnable
$ pg_basebackup --version
pg_basebackup (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

Four settings decide whether a base backup is possible at all.

```console runnable
$ psql -w -tAq -c "select name, setting from pg_settings where name in ('wal_level','max_wal_senders','max_replication_slots','summarize_wal') order by name"
max_replication_slots|10
max_wal_senders|10
summarize_wal|off
wal_level|replica
```

`wal_level` at `replica` or above is required, because the backup streams the log while it copies. `max_wal_senders` above zero is required, because the copy itself runs through a walsender process, and so does the log stream beside it, so one base backup with its default log method uses two of those ten slots. `max_replication_slots` matters only if you ask for a slot. `summarize_wal` is off, and the incremental backups at the end of this lesson are the only thing that needs it.

The connection is a replication connection, which `pg_hba.conf` treats as its own database name.

```console runnable
$ grep -nE "^(local|host)[[:space:]]+replication" pg/pg_hba.conf
124:local   replication     all                                     trust
125:host    replication     all             127.0.0.1/32            trust
126:host    replication     all             ::1/128                 trust
```

Those three lines are what `initdb` writes. A replication connection matches a `replication` line and never an `all` line, so a cluster whose administrator deleted them has a `pg_basebackup` that cannot connect no matter what the password is. Authentication is the subject of [[client-authentication]]; here the only thing that matters is that the three lines exist and say `trust`.

The role also needs the attribute.

```console runnable
$ psql -w -tAq -c "select rolname, rolsuper, rolreplication from pg_roles where rolname = 'learner'"
learner|t|t
```

`rolreplication` is on, and a superuser would be allowed anyway. A dedicated backup role is the usual arrangement in production: login and replication and nothing else.

## A cluster worth copying

A tablespace first, because a tablespace is the thing that makes a base backup awkward, and it is better to meet that early than to discover it on the night.

```console runnable
$ mkdir ts1
```

```console runnable
$ psql -w -c "create tablespace fast location '/home/learner/lab/pb/ts1'"
CREATE TABLESPACE
```

A database, two tables with one in the tablespace, two thousand customers and twenty thousand orders, and an index that is not a constraint.

```console runnable
$ psql -w -c "create database shop"
CREATE DATABASE
```

```console runnable
$ psql -w -d shop -c "create table customer (id bigserial primary key, name text, city text) tablespace fast"
CREATE TABLE
```

```console runnable
$ psql -w -d shop -c "create table orders (id bigserial primary key, customer_id bigint references customer, day date, amount numeric(10,2))"
CREATE TABLE
```

```console runnable
$ psql -w -q -d shop -c "insert into customer (name, city) select 'customer ' || n, (array['Cairo','Lagos','Nairobi'])[1 + n % 3] from generate_series(1, 2000) as g(n)"
```

```console runnable
$ psql -w -q -d shop -c "insert into orders (customer_id, day, amount) select 1 + (n % 2000), date '2026-01-01' + (n % 300), (n % 500) + 0.5 from generate_series(1, 20000) as g(n)"
```

```console runnable
$ psql -w -d shop -c "create index orders_day_idx on orders (day)"
CREATE INDEX
```

A checkpoint, so that everything written so far is in the files rather than only in the log.

```console runnable
$ psql -w -d shop -c "checkpoint"
CHECKPOINT
```

What the database holds:

```console runnable
$ psql -w -d shop -tAq -c "select pg_size_pretty(pg_database_size('shop')), (select count(*) from customer), (select count(*) from orders)"
9806 kB|2000|20000
```

Nine and a half megabytes, two thousand rows in one table and twenty thousand in the other. Where those three objects live:

```console runnable
$ psql -w -d shop -tAq -c "select c.relname, pg_size_pretty(pg_total_relation_size(c.oid)), coalesce(t.spcname, 'the default') from pg_class c left join pg_tablespace t on t.oid = c.reltablespace where c.relname in ('customer','orders','orders_day_idx') order by 1"
customer|216 kB|fast
orders|1816 kB|the default
orders_day_idx|152 kB|the default
```

The customer table is in the tablespace called fast, which is a directory outside the data directory. The orders table and its index are in the default tablespace, which is inside it. Tablespaces are the subject of [[databases-and-tablespaces]]; what matters here is that one of the three files is somewhere a copy of the data directory will not reach.

And the size of the whole cluster, which is what the backup is about to copy:

```console runnable
$ du -sk pg
65944	pg
```

Sixty six megabytes, of which the nine and a half above are the data. The rest is the system catalogs that every cluster has, the write-ahead log, and the empty space in the files.

## The simplest backup, and why it fails

```console runnable
$ pg_basebackup -D bb1; echo "exit $?"
pg_basebackup: error: directory "/home/learner/lab/pb/ts1" exists but is not empty
pg_basebackup: removing data directory "bb1"
exit 1
```

The error is not about the data directory. It is about the tablespace. A plain format backup recreates the tablespace at the path it had on the source server, and on this machine that path is the live tablespace of the server being copied, which is not empty. So the program refuses, and then removes the directory it had already created.

```console runnable
$ ls bb1; echo "exit $?"
ls: cannot access 'bb1': No such file or directory
exit 2
```

Nothing was left behind. This is worth knowing: a failed `pg_basebackup` cleans up after itself, so there is no half backup to mistake for a good one.

The switch that fixes it maps one location to another.

```console runnable
$ pg_basebackup -D bb1 -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/bb1ts; echo "exit $?"
exit 0
```

`-T old=new` takes the tablespace's path on the source server and the path it should have in the copy. One `-T` per tablespace. On a restore to a different machine this is how a tablespace that lived on a fast disk there lands on whatever disk is right here, and on the same machine it is simply required.

What arrived:

```console runnable
$ ls bb1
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
pg_replslot
pg_serial
pg_snapshots
pg_stat
pg_stat_tmp
pg_subtrans
pg_tblspc
pg_twophase
pg_wal
pg_xact
postgresql.auto.conf
postgresql.conf
```

That is a data directory. Every file and every subdirectory a server needs, including `postgresql.conf` and `pg_hba.conf`, which means a copy of a cluster carries its configuration with it when the configuration lives in the data directory.

```console runnable
$ cat bb1/PG_VERSION
18
```

The version file says eighteen, which is the first thing a server checks before it will start on a directory.

The tablespace is in the copy as a link.

```console runnable
$ ls -l bb1/pg_tblspc | awk 'NR > 1 {print $9, $10, $11}'
16384 -> /home/learner/lab/pb/bb1ts
```

Inside `pg_tblspc` is one symbolic link named after the tablespace's OID, pointing at the directory the `-T` switch named. That is exactly how it looks in the source cluster, with a different target.

```console runnable
$ ls bb1ts
PG_18_202506291
```

```console runnable
$ ls bb1ts/PG_18_202506291
16385
```

The tablespace directory holds one directory named for the catalog version, and inside that one directory per database that has something in this tablespace. Two clusters of the same version cannot share one tablespace directory because they would both want that same name, which is the reason the first attempt failed.

## The label and the manifest

Two files in the copy are not copies of anything. The first is the backup label.

```console runnable
$ cat bb1/backup_label | sed -E "s/^(START TIME:).*/\1 <when>/"
START WAL LOCATION: 0/3000028 (file 000000010000000000000003)
CHECKPOINT LOCATION: 0/3000080
BACKUP METHOD: streamed
BACKUP FROM: primary
START TIME: <when>
LABEL: pg_basebackup base backup
START TIMELINE: 1
```

Seven lines, and every one of them is used by the server that starts this directory later. `START WAL LOCATION` is the position recovery has to begin at, with the segment file that holds it. `CHECKPOINT LOCATION` is the checkpoint record that position belongs to. `BACKUP METHOD: streamed` says this came from `pg_basebackup` rather than from the low level functions. `BACKUP FROM: primary` says it was not taken from a standby. `START TIME` is when the backup began, which is the one line here that is different in every backup. `LABEL` is a comment, and the next section replaces it with something useful. `START TIMELINE` is the timeline the cluster was on.

The presence of this file is what tells a starting server that it is a restored backup and not a cluster that crashed. Remove it and the server will start, replay nothing, and serve pages from the middle of a backup, which is the corrupt cluster the hint in the next section warns about.

The second file is the manifest.

```console runnable
$ stat -c '%s %n' bb1/backup_manifest
183157 bb1/backup_manifest
```

```console runnable
$ python3 -c "import json; d = json.load(open('bb1/backup_manifest')); print(' '.join(sorted(d.keys())))"
Files Manifest-Checksum PostgreSQL-Backup-Manifest-Version System-Identifier WAL-Ranges
```

Five keys. A version, a list of files, a list of write-ahead log ranges, the cluster's system identifier, and a checksum over the manifest itself.

```console runnable
$ python3 -c "import json; d = json.load(open('bb1/backup_manifest')); print('version', d['PostgreSQL-Backup-Manifest-Version'], 'files', len(d['Files']), 'wal ranges', len(d['WAL-Ranges']))"
version 2 files 1279 wal ranges 1
```

Manifest version two, one thousand two hundred and seventy nine files, and one range of log. The range is the span between the start and the end of the backup, and it is what proves which segments have to be present for this copy to be startable.

One entry, read field by field:

```console runnable
$ python3 -c "import json; d = json.load(open('bb1/backup_manifest')); f = [x for x in d['Files'] if x['Path'] == 'PG_VERSION'][0]; print(f['Path'], f['Size'], f['Checksum-Algorithm'], len(f['Checksum']))"
PG_VERSION 3 CRC32C 8
```

A path relative to the data directory, a size in bytes, the name of a checksum algorithm, and a checksum eight hex characters long because CRC32C is four bytes. CRC32C is the default because it is nearly free; the switch that changes it is in a later section.

```console runnable
$ python3 -c "import json; d = json.load(open('bb1/backup_manifest')); print(sorted(d['Files'][0].keys()))"
['Checksum', 'Checksum-Algorithm', 'Last-Modified', 'Path', 'Size']
```

Every entry has those five fields, and the last modified time is why two manifests of the same cluster are never identical.

The tablespace is in the manifest too, under the path it has inside the copy.

```console runnable
$ python3 -c "import json; d = json.load(open('bb1/backup_manifest')); print([f['Path'] for f in d['Files'] if f['Path'].startswith('pg_tblspc')][:2])"
['pg_tblspc/16384/PG_18_202506291/16385/16387', 'pg_tblspc/16384/PG_18_202506291/16385/16387_fsm']
```

A manifest is not needed to start a cluster. It is needed to check one, which is the whole of the next lesson.

## What it costs, against a dump

```console runnable
$ du -sk pg/base bb1/base
32440	pg/base
32116	bb1/base
```

The base directory is thirty two megabytes in the cluster and thirty two megabytes in the copy, because a base backup copies pages. A dump of the same rows:

```console runnable
$ pg_dump -d shop -F c -f shop.dump; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s %n' shop.dump
152660 shop.dump
```

One hundred and fifty kilobytes against thirty two megabytes. The dump describes nine and a half megabytes of data and compresses it; the backup copies every page of every catalog in every database, including the empty space inside the pages and the whole of the template databases.

That is the trade in one pair of numbers, and it goes the other way too. The dump cannot be rolled forward to a moment in time, cannot restore a cluster that will not start, and takes as long to restore as it takes to run every statement in it and build every index. The copy starts in seconds.

One more check on what a copy means:

```console runnable
$ md5sum pg/base/1/1247 bb1/base/1/1247 | awk '{print $1}' | sort -u | wc -l
1
```

The same catalog file in the live cluster and in the backup has one distinct checksum between the two of them, which is to say they are the same bytes. A base backup is not a description of the file, it is the file.

## The write-ahead log that comes with it

A copy of the files on its own is not consistent. The backup took several seconds, pages were written while it ran, and some of the pages it copied are older than others. The log is what fixes that, and the question is how it gets into the backup.

```console runnable
$ ls bb1/pg_wal
000000010000000000000003
archive_status
summaries
```

```console runnable
$ ls bb1/pg_wal | grep -c "^0000"
1
```

One segment, which is the default method at work. `-X stream`, which is the default, opens a second connection and streams the log into `pg_wal` while the copy runs, so the finished directory holds everything recovery needs. The `summaries` directory is empty here and belongs to the incremental backups later on.

The other two methods are worth seeing because one of them is a trap.

```console runnable
$ pg_basebackup -D nw -X none -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/nw-ts; echo "exit $?"
NOTICE:  WAL archiving is not enabled; you must ensure that all required WAL segments are copied through other means to complete the backup
exit 0
```

`-X none` copies no log at all, and the server says so in a NOTICE: you must get the required segments from somewhere else, which means an archive.

```console runnable
$ ls nw/pg_wal
archive_status
summaries
```

Empty. Now start it and watch what happens.

```console runnable
$ printf '%s\n' "port = 5829" "unix_socket_directories = '/home/learner/lab/pb'" >> nw/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D nw -l nw.log start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -E "invalid checkpoint record|could not locate required checkpoint|^HINT" nw.log
LOG:  invalid checkpoint record
FATAL:  could not locate required checkpoint record at 0/5000080
HINT:  If you are restoring from a backup, touch "/home/learner/lab/pb/nw/recovery.signal" or "/home/learner/lab/pb/nw/standby.signal" and add required recovery options.
```

The server found the backup label, read the checkpoint position out of it, went looking for that record, and could not find it, because the segment holding it is not in `pg_wal` and there is no archive configured to fetch it from. The hint is the important part: if you are restoring a backup, add a `recovery.signal` file and the settings that tell the server where the archive is, which is the restore of [[durability-and-recovery]]. And the second half of the hint, that removing the label will let the server start, is the one piece of advice in Postgres that comes with a warning attached, because it produces a cluster that starts and is wrong.

```console runnable
$ grep -c "database system is ready" nw.log
0
```

The log never reached the ready line. A backup taken with `-X none` and no archive is not a backup.

```console runnable
$ pg_basebackup -D fe -X fetch -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/fe-ts; echo "exit $?"
exit 0
```

```console runnable
$ ls fe/pg_wal | grep -c "^0000"
1
```

`-X fetch` collects the log at the end of the backup instead of streaming it during. It arrives with the one segment it needs, same as streaming, and it has one disadvantage that matters on a busy server: the segments have to still be there when the copy finishes. If the server recycled them while the copy was running, the backup fails at the last moment, after writing every byte of it. Streaming cannot lose that race, which is why it is the default.

```console runnable
$ rm -rf nw nw-ts fe fe-ts
```

## Starting the copy

Everything the copy needs to run as a cluster of its own is already in it. The only thing in the way is that it would try to use the same port and the same socket directory as the server it came from.

```console runnable
$ printf '%s\n' "port = 5826" "unix_socket_directories = '/home/learner/lab/pb'" >> bb1/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D bb1 -l bb1.log start | tail -1
server started
```

```console runnable
$ grep -E "starting backup recovery|redo starts|consistent recovery state|ready to accept connections" bb1.log
LOG:  starting backup recovery with redo LSN 0/3000028, checkpoint LSN 0/3000080, on timeline ID 1
LOG:  redo starts at 0/3000028
LOG:  consistent recovery state reached at 0/3000120
LOG:  database system is ready to accept connections
```

Four lines, in order. The server read the backup label and said where recovery would begin. Redo started there. The consistent recovery state was reached, which is the moment the pages stop being a mixture of ages. And then it was ready. Those four lines are the whole of a base backup restore when nothing is wrong with it.

```console runnable
$ psql -w -p 5826 -tAq -c "select datname from pg_database order by 1"
postgres
shop
template0
template1
```

Every database, because a base backup is the cluster. There is no switch to copy one database, and that is the first real difference from a dump.

```console runnable
$ psql -w -p 5826 -d shop -tAq -c "select (select count(*) from customer), (select count(*) from orders)"
2000|20000
```

```console runnable
$ psql -w -p 5826 -d shop -tAq -c "select spcname, pg_tablespace_location(oid) from pg_tablespace where spcname = 'fast'"
fast|/home/learner/lab/pb/bb1ts
```

The rows are all there, and the tablespace in the copy reports the mapped location rather than the original, because the `-T` switch rewrote the link and the catalog row is read from the copied catalog.

```console runnable
$ psql -w -p 5826 -tAq -c "select current_setting('port'), pg_is_in_recovery()"
5826|f
```

The port is the one that was appended, and recovery is over: this is a normal read write cluster, not a standby. A copy started this way is a fork of the original, and anything written to it from now on belongs only to it.

```console runnable
$ ls bb1 | grep backup_label
backup_label.old
```

The label is gone. The server renamed `backup_label` to `backup_label.old` once recovery finished, which is how a started copy stops looking like a backup. If you see a `backup_label` in a running cluster's directory, the server is in recovery right now.

```console runnable
$ pg_controldata bb1 | grep -E "Database cluster state|Data page checksum"
Database cluster state:               in production
Data page checksum version:           1
```

The control file says in production, which is the state a cluster is left in after a successful start, and the page checksum version is one, carried over from the source because the copy is the source's files. The next lesson is about the checks worth running at this point.

```console runnable
$ pg_ctl -D bb1 stop | tail -1
server stopped
```

## The tar format

Plain format writes a directory. Tar format writes one file per tablespace, which is what you want when the backup is going somewhere that is not a filesystem you can hand to a server.

```console runnable
$ pg_basebackup -D tar1 -F t; echo "exit $?"
exit 0
```

```console runnable
$ ls -1 tar1
16384.tar
backup_manifest
base.tar
pg_wal.tar
```

Four files, and no tablespace mapping switch was needed, because nothing is being created at the paths the tablespaces had. `base.tar` is the data directory. `16384.tar` is the tablespace, named by its OID. `pg_wal.tar` is the log the backup streamed. The manifest stays outside, as a plain file.

```console runnable
$ stat -c '%s %n' tar1/base.tar tar1/pg_wal.tar tar1/16384.tar
34102272 tar1/base.tar
16778752 tar1/pg_wal.tar
159744 tar1/16384.tar
```

Thirty four megabytes, sixteen megabytes and a hundred and sixty kilobytes. The log tar is one whole segment, because a segment is sixteen megabytes whether it is full or not.

```console runnable
$ tar -tf tar1/base.tar | head -4
backup_label
tablespace_map
pg_hba.conf
pg_snapshots/
```

```console runnable
$ tar -tf tar1/base.tar | wc -l
1303
```

One thousand three hundred and three members, and the first two are the two files the backup invents. The label is first so a program reading the stream knows what it has before it reaches any data.

```console runnable
$ tar -xOf tar1/base.tar tablespace_map
16384 /home/learner/lab/pb/ts1
```

That is the file that only exists in tar format. It maps the tablespace OID to its original location, which is the information the plain format put in a symbolic link. A restore from tar has to read this file and decide where each tablespace is going, which is work the plain format did for you.

```console runnable
$ tar -tf tar1/16384.tar | head -3
PG_18_202506291/
PG_18_202506291/16385/
PG_18_202506291/16385/16387
```

Inside the tablespace tar the paths start at the catalog version directory, which is the level below the tablespace location, so unpacking it needs a target directory chosen by whoever restores.

```console runnable
$ tar -xOf tar1/base.tar backup_label | sed -E "s/^(START TIME:).*/\1 <when>/" | head -4
START WAL LOCATION: 0/7000028 (file 000000010000000000000007)
CHECKPOINT LOCATION: 0/7000080
BACKUP METHOD: streamed
BACKUP FROM: primary
```

The label inside the tar is the same label, so a tar backup can be inspected without a server and without unpacking more than one member.

## Compression

```console runnable
$ pg_basebackup -D tz -F t -z; echo "exit $?"
exit 0
```

```console runnable
$ ls -1 tz
16384.tar.gz
backup_manifest
base.tar.gz
pg_wal.tar.gz
```

`-z` is gzip at the default level, applied by the client, to every member including the log.

```console runnable
$ pg_basebackup -D tg -F t -Z server-gzip:9; echo "exit $?"
exit 0
```

```console runnable
$ ls -1 tg
16384.tar.gz
backup_manifest
base.tar.gz
pg_wal.tar
```

`-Z server-gzip:9` asks the server to compress before sending, which is the form that saves network rather than only disk. Notice that `pg_wal.tar` is not compressed: the log stream is a separate connection and is written by the client whatever the server was asked to do.

```console runnable
$ pg_basebackup -D tzs -F t -Z zstd; echo "exit $?"
exit 0
```

```console runnable
$ ls -1 tzs
16384.tar.zst
backup_manifest
base.tar.zst
pg_wal.tar
```

zstd, which is the one to reach for on anything large: better than gzip at the same processor time, and the method is recorded in the file name so the restore knows what it is.

```console runnable
$ stat -c '%s %n' tz/base.tar.gz tg/base.tar.gz tzs/base.tar.zst | awk '{printf "%.1f MB %s\n", $1 / 1048576, $2}'
4.4 MB tz/base.tar.gz
4.3 MB tg/base.tar.gz
3.8 MB tzs/base.tar.zst
```

The data directory on its own, which is the part worth comparing. Thirty four megabytes becomes four and a half with gzip whether the client or the server does the work, and a little under four with zstd, which is the result that holds on real data too.

```console runnable
$ du -sk tar1 tz tg tzs
50032	tar1
4692	tz
21000	tg
20480	tzs
```

Fifty megabytes uncompressed, four and a half megabytes with client side gzip, twenty with server side gzip at level nine, twenty with zstd. The two totals that look wrong are the server side ones, and the reason is the uncompressed sixteen megabyte log tar sitting inside each of them, which the previous block is the proof of.

The practical reading of this table: compress on the server when the link is the bottleneck, compress on the client when the server's processor is, and if you are going to compress at all, use zstd.

```console runnable
$ rm -rf tz tg tzs
```

## Reading what it is doing

Two switches that matter on a backup that takes an hour rather than three seconds.

```console runnable
$ pg_basebackup -D pv -P -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/pv-ts 2>&1 | tail -1 | sed -E "s|[0-9]+/[0-9]+ kB \([0-9]+%\)|<copied>/<total> kB (<percent>%)|"
<copied>/<total> kB (<percent>%), 2/2 tablespaces
```

`-P` prints a progress line and rewrites it in place, so on a terminal you see one line counting up and here you see the last state it reached: how many kilobytes of how many, as a percentage, and how many tablespaces of how many are done. The totals are an estimate taken at the start, so the percentage can sit at a hundred for a while on a cluster that is being written to.

```console runnable
$ pg_basebackup -D vv -v -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/vv-ts 2>&1 | sed -E "s/pg_basebackup_[0-9]+/pg_basebackup_<pid>/"
pg_basebackup: initiating base backup, waiting for checkpoint to complete
pg_basebackup: checkpoint completed
pg_basebackup: write-ahead log start point: 0/C000028 on timeline 1
pg_basebackup: starting background WAL receiver
pg_basebackup: created temporary replication slot "pg_basebackup_<pid>"
pg_basebackup: write-ahead log end point: 0/C000120
pg_basebackup: waiting for background process to finish streaming ...
pg_basebackup: syncing data to disk ...
pg_basebackup: renaming backup_manifest.tmp to backup_manifest
pg_basebackup: base backup completed
```

`-v` prints the stages, and this is the list worth knowing by heart because it is where a stuck backup is diagnosed. It asked for a backup and waited for a checkpoint, which on a busy server with the default spread checkpoint is where the minutes go. The checkpoint completed. The log start point was recorded. A background process started receiving the log. A temporary replication slot was created, named after the process, which is how the stream holds the segments it needs. At the end the log end point was recorded, the background process was waited for, the files were synced to disk, and the manifest was renamed from its temporary name, which is the last thing to happen and is the proof that a backup is complete.

```console runnable
$ rm -rf pv pv-ts vv vv-ts
```

## A label of your own

```console runnable
$ pg_basebackup -D lb -l "nightly before the upgrade" -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/lb-ts; echo "exit $?"
exit 0
```

```console runnable
$ grep LABEL lb/backup_label
LABEL: nightly before the upgrade
```

The label is a comment and nothing reads it, which makes it the cheapest documentation available: what this backup was for, written where it cannot be separated from the backup.

```console runnable
$ rm -rf lb lb-ts
```

## The two switches that make a standby

```console runnable
$ pg_basebackup -D rr -R -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/rr-ts; echo "exit $?"
exit 0
```

```console runnable
$ cat rr/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
primary_conninfo = 'user=learner passfile=''/home/learner/.pgpass'' channel_binding=prefer host=''/home/learner/lab/pb'' port=5825 sslmode=prefer sslnegotiation=postgres sslcompression=0 sslcertmode=allow sslsni=1 ssl_min_protocol_version=TLSv1.2 gssencmode=prefer krbsrvname=postgres gssdelegation=0 target_session_attrs=any load_balance_hosts=disable dbname=postgres'
```

`-R` wrote a `primary_conninfo` into the copy, assembled from the connection this backup used, with every default spelled out. It names a password file rather than a password, which is the only safe thing it could have written. Replication is the subject of [[replication]]; the point here is that one switch turns a base backup into the first half of a standby, which is why `pg_basebackup` is the way a standby is built.

```console runnable
$ ls rr | grep signal
standby.signal
```

```console runnable
$ stat -c '%s %n' rr/standby.signal
0 rr/standby.signal
```

The other half is a file with nothing in it. `standby.signal` is zero bytes, and its presence is the whole instruction: start in recovery and stay there. Without it this directory would start as the fork of the previous section, which is the difference between a standby and a copy.

```console runnable
$ rm -rf rr rr-ts
```

A slot, for the backup that must not fail at the end.

```console runnable
$ pg_basebackup -D cs -C -S labslot -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/cs-ts; echo "exit $?"
exit 0
```

```console runnable
$ psql -w -tAq -c "select slot_name, slot_type, temporary, active from pg_replication_slots"
labslot|physical|f|f
```

`-C` creates the slot that `-S` names, and unlike the temporary slot the verbose output showed, this one is not temporary: it survives the backup and keeps the server from recycling log the standby has not read yet. That is also how it becomes a disk full incident when the standby is never built, which the lesson on replication slots goes into. For a backup, create it and drop it.

```console runnable
$ psql -w -q -c "select pg_drop_replication_slot('labslot')" > /dev/null
```

```console runnable
$ rm -rf cs cs-ts
```

## Rate and checkpoint

```console runnable
$ pg_basebackup -D mr --max-rate=1024 -c fast -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/mr-ts; echo "exit $?"
exit 0
```

Two switches for the night. `--max-rate=1024` limits the transfer to a megabyte a second, so a backup over a shared link does not starve everything else. `-c fast` asks for an immediate checkpoint instead of the spread one, which is the difference between the backup starting now and the backup starting in up to the whole checkpoint timeout, at the cost of a burst of writes on the source. On an idle server it makes no difference; on a busy one it is the difference between a backup that starts and a backup that looks hung.

The rate has a floor.

```console runnable
$ pg_basebackup -D zz --max-rate=16 -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/zz-ts; echo "exit $?"
pg_basebackup: error: transfer rate "16" is out of range
exit 1
```

Thirty two kilobytes a second is the minimum, and the maximum is a gigabyte. The error says out of range rather than too small, which is the message to recognise when a copied command line has the wrong units in it.

```console runnable
$ rm -rf mr mr-ts zz zz-ts
```

## The manifest switches

```console runnable
$ pg_basebackup -D nm --no-manifest -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/nm-ts; echo "exit $?"
exit 0
```

```console runnable
$ ls nm | grep -c backup_manifest; echo "exit $?"
0
exit 1
```

No manifest at all, which is a backup you cannot verify. It exists for the case where something downstream chokes on the extra file, and it is not a space saving: the manifest is two hundred kilobytes against thirty two megabytes.

```console runnable
$ pg_basebackup -D sha --manifest-checksums=SHA256 -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/sha-ts; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s %n' bb1/backup_manifest sha/backup_manifest
183157 bb1/backup_manifest
254783 sha/backup_manifest
```

```console runnable
$ python3 -c "import json; d = json.load(open('sha/backup_manifest')); f = [x for x in d['Files'] if x['Path'] == 'PG_VERSION'][0]; print(f['Checksum-Algorithm'], len(f['Checksum']))"
SHA256 64
```

SHA256 instead of CRC32C: seventy kilobytes more manifest for a sixty four character checksum per file. The reason to pay it is that CRC32C detects accidental damage and SHA256 detects deliberate damage, so a backup going somewhere you do not control gets the stronger one. The cost is processor time on the backup and again on every verification, which on a large cluster is not nothing.

```console runnable
$ pg_basebackup -D non --manifest-checksums=NONE -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/non-ts; echo "exit $?"
exit 0
```

```console runnable
$ python3 -c "import json; d = json.load(open('non/backup_manifest')); print(sorted(d['Files'][0].keys()))"
['Last-Modified', 'Path', 'Size']
```

With no checksums the entries keep their path, their size and their modification time, which is enough to notice a missing or truncated file and nothing else.

```console runnable
$ rm -rf nm nm-ts sha sha-ts non non-ts
```

## A log directory somewhere else

```console runnable
$ pg_basebackup -D wd --waldir=/home/learner/lab/pb/wdwal -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/wd-ts; echo "exit $?"
exit 0
```

```console runnable
$ ls -l wd | grep pg_wal | awk '{print $9, $10, $11}'
pg_wal -> /home/learner/lab/pb/wdwal
```

```console runnable
$ ls wdwal | grep -c "^0000"
1
```

```console runnable
$ ls wdwal | grep -v "^0000"
archive_status
summaries
```

`--waldir` puts the log outside the data directory and leaves a symbolic link behind, which is what `initdb` does with the same switch, and it is here for the same reason: the log is written to constantly and often belongs on a different disk from the data. The segment and the two directories arrived as usual; only the path changed.

```console runnable
$ rm -rf wd wd-ts wdwal
```

## Writing it on the server

The last format is not a format. A backup target tells the server to write the backup itself, so the bytes never come back over the connection.

```console runnable
$ mkdir srv
```

```console runnable
$ pg_basebackup -t server:/home/learner/lab/pb/srv -X none; echo "exit $?"
NOTICE:  WAL archiving is not enabled; you must ensure that all required WAL segments are copied through other means to complete the backup
exit 0
```

```console runnable
$ ls -1 srv
16384.tar
backup_manifest
base.tar
```

Three files in a directory on the server, the same three members tar format produces, written by the server process under its own account. This is the shape of a backup that goes straight onto storage the database machine can see and the client cannot.

It comes with two refusals, both of which are the design showing through.

```console runnable
$ pg_basebackup -t server:/home/learner/lab/pb/srv2 -X stream; echo "exit $?"
pg_basebackup: error: WAL cannot be streamed when a backup target is specified
pg_basebackup: hint: Try "pg_basebackup --help" for more information.
exit 1
```

The log stream is a second connection to the client, so there is nothing sensible for it to do when the backup is not going to the client. A target backup is a `-X none` or `-X fetch` backup, and `-X none` means you are relying on the archive.

```console runnable
$ pg_basebackup -t server:/home/learner/lab/pb/srv3 -X none -F p; echo "exit $?"
pg_basebackup: error: cannot specify both format and backup target
pg_basebackup: hint: Try "pg_basebackup --help" for more information.
exit 1
```

A target already decides the format, so naming one is a contradiction rather than a combination.

```console runnable
$ pg_basebackup -t blackhole -X none; echo "exit $?"
NOTICE:  WAL archiving is not enabled; you must ensure that all required WAL segments are copied through other means to complete the backup
exit 0
```

`blackhole` is the other target, and it reads the whole cluster and throws it away. It is a test: how long does a full read of this cluster take, and does every page come back without an error, without needing anywhere to put thirty two megabytes or three terabytes.

```console runnable
$ rm -rf srv
```

## Incremental backups

Everything so far copied the whole cluster. Postgres 17 added a backup that copies only the blocks that changed since another backup, and the first thing to know about it is that it has to be arranged in advance.

```console runnable
$ pg_basebackup -D inc0 -i bb1/backup_manifest -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/inc0-ts; echo "exit $?"
pg_basebackup: error: could not initiate base backup: ERROR:  incremental backups cannot be taken unless WAL summarization is enabled
pg_basebackup: removing data directory "inc0"
exit 1
```

```console runnable
$ ls inc0; echo "exit $?"
ls: cannot access 'inc0': No such file or directory
exit 2
```

The refusal is from the server, not the client, and it is the one mistake worth paying attention to in this section: the decision to allow incremental backups is made before the full backup is taken, not when the incremental one is asked for. Last night's backup cannot be the parent of tonight's incremental unless the setting was already on last night.

```console runnable
$ psql -w -tAq -c "show summarize_wal"
off
```

```console runnable
$ psql -w -c "alter system set summarize_wal = on"
ALTER SYSTEM
```

```console runnable
$ psql -w -q -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ psql -w -tAq -c "show summarize_wal"
on
```

`summarize_wal` can be reloaded, so turning it on costs no restart. What it starts is a background process, the walsummarizer, which reads the log as it is written and records which blocks of which files each segment touched.

```console runnable
$ ls pg/pg_wal/summaries | wc -l
0
```

Nothing yet, because the summaries are written per segment and this cluster has not finished one since the setting came on. Now the full backup that the incremental will be measured against.

```console runnable
$ pg_basebackup -D full -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/full-ts; echo "exit $?"
exit 0
```

Two hundred more orders, and a log switch so there is a finished segment for the summarizer to describe.

```console runnable
$ psql -w -q -d shop -c "insert into orders (customer_id, day, amount) select 1 + (n % 2000), date '2026-06-01', 9.99 from generate_series(1, 200) as g(n)"
```

```console runnable
$ psql -w -q -c "select pg_switch_wal()" > /dev/null
```

```console runnable
$ ls pg/pg_wal/summaries | wc -l
1
```

One summary file. That file, and the ones after it, are what make the next command possible.

```console runnable
$ pg_basebackup -D inc1 -i full/backup_manifest -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/inc1-ts; echo "exit $?"
exit 0
```

The incremental backup is taken by handing the previous backup's manifest to `-i`. The manifest is what records which cluster this was and how far it got, and the server reads the summaries from that position onwards to work out which blocks to send.

```console runnable
$ cat inc1/backup_label | sed -E "s/^(START TIME:).*/\1 <when>/; s|0/[0-9A-F]{7,8}|0/<position>|g; s|file [0-9A-F]{24}|file <segment>|"
START WAL LOCATION: 0/<position> (file <segment>)
CHECKPOINT LOCATION: 0/<position>
BACKUP METHOD: streamed
BACKUP FROM: primary
START TIME: <when>
LABEL: pg_basebackup base backup
START TIMELINE: 1
INCREMENTAL FROM LSN: 0/<position>
INCREMENTAL FROM TLI: 1
```

The same seven lines as before, and two new ones at the bottom. `INCREMENTAL FROM LSN` is where the parent backup ended, and `INCREMENTAL FROM TLI` is the timeline it was on. The positions are masked here because they move with every write the cluster has taken; the shape is the point.

```console runnable
$ du -sk full/base inc1/base
32116	full/base
7128	inc1/base
```

Thirty two megabytes against seven. That is the saving, and on a cluster where a small part of a large database changes each day it is the difference between a nightly backup that fits in the window and one that does not.

```console runnable
$ ls full/base/16385 | wc -l
307
```

```console runnable
$ ls inc1/base/16385 | wc -l
307
```

The same number of files in both, which is the part people find surprising. An incremental backup does not leave files out. Every file is present, and the ones with no changed blocks are present as a stub.

```console runnable
$ ls inc1/base/16385 | grep -c "^INCREMENTAL"
217
```

Two hundred and fourteen of the files are twelve bytes: a header saying this file is unchanged and nothing else. Three of them are larger.

```console runnable
$ ls -l inc1/base/16385/INCREMENTAL.* | awk '{print $5}' | sort -n | uniq -c | head -3
    214 12
      1 24576
      1 32768
```

Forty kilobytes is the largest.

```console runnable
$ ls -l inc1/base/16385/INCREMENTAL.* | awk '{print $5}' | sort -n | tail -1
40960
```

```console runnable
$ psql -w -d shop -tAq -c "select pg_relation_filepath('orders'), pg_relation_filepath('orders_day_idx')"
base/16385/16397|base/16385/16409
```

The orders table is one and a fifth megabytes in the full backup and twenty four kilobytes in the incremental, because the two hundred new rows landed in a handful of blocks and only those blocks were sent, with a header listing which blocks they are.

The ninety files that are not stubs at all are the ones the server will not or cannot describe incrementally, which includes anything small enough that a stub would not save anything.

## Putting them back together

An incremental backup is not a cluster. It is the difference between two clusters, and the program that resolves it is `pg_combinebackup`.

```console runnable
$ stat -c '%s %n' full/base/16385/16397 inc1/base/16385/INCREMENTAL.16397
1212416 full/base/16385/16397
24576 inc1/base/16385/INCREMENTAL.16397
```

```console runnable
$ pg_combinebackup -o merged -T /home/learner/lab/pb/inc1-ts=/home/learner/lab/pb/merged-ts full inc1; echo "exit $?"
exit 0
```

The output is thirty two megabytes again, which is the full size, because a combined backup is a complete backup: every stub has been replaced by the parent's copy of that file, and every changed block has been written over it.

```console runnable
$ du -sk merged/base
32140	merged/base
```

No stubs left. The combine takes the backups in order, oldest first, and its `-T` switch maps tablespaces exactly as `pg_basebackup` does, with the location it finds in the last backup on the left.

```console runnable
$ ls merged/base/16385 | grep -c "^INCREMENTAL"; echo "exit $?"
0
exit 1
```

```console runnable
$ printf '%s\n' "port = 5828" "unix_socket_directories = '/home/learner/lab/pb'" >> merged/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D merged -l merged.log start | tail -1
server started
```

```console runnable
$ psql -w -p 5828 -d shop -tAq -c "select (select count(*) from customer), (select count(*) from orders)"
2000|20200
```

Twenty thousand two hundred orders, and the two hundred that were inserted after the full backup are there, mixed in with the sixty seven the first load had already put on that date. The merged directory starts and recovers like any other base backup, because that is what it now is.

Two things about this that have to be said plainly. The combine needs every backup in the chain present at once, so a week of incrementals is a week of directories you cannot delete, and the restore reads all of them. And a chain is only as good as its weakest link: lose one incremental and everything after it is unusable, which is the argument for a fresh full backup on a schedule rather than an endless chain.

The last thing to try is the mistake.

```console runnable
$ psql -w -p 5828 -d shop -tAq -c "select count(*) from orders where day = date '2026-06-01'"
267
```

```console runnable
$ pg_ctl -D merged stop | tail -1
server stopped
```

```console runnable
$ printf '%s\n' "port = 5827" "unix_socket_directories = '/home/learner/lab/pb'" >> inc1/postgresql.auto.conf
```

```console runnable
$ pg_ctl -D inc1 -l inc1.log start > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep -E "FATAL" inc1.log
FATAL:  this is an incremental backup, not a data directory
```

One line, and no room for doubt. The server recognised the directory as an incremental backup and refused to start on it. There is no setting that lets it try, which is correct: a directory full of twelve byte stubs would otherwise look like a cluster where every table is empty.

```console runnable
$ rm -rf inc0 inc0-ts merged merged-ts
```

## What a physical backup cannot do

Three things, and the first one is the one people ask for.

```console runnable
$ pg_basebackup -D nope -d shop -T /home/learner/lab/pb/ts1=/home/learner/lab/pb/nope-ts; echo "exit $?"
pg_basebackup: error: missing "=" after "shop" in connection info string
exit 1
```

That error is not about databases. `-d` on this program is a connection string, not a database to back up, and the word shop is being read as a connection parameter.

```console runnable
$ pg_basebackup --help | grep -E "^ +-d,|^ +-D,"
  -D, --pgdata=DIRECTORY receive base backup into directory
  -d, --dbname=CONNSTR   connection string
```

The help text has no switch for a table, a schema or a database, because there is nothing it could mean. The files of one database can be copied in isolation, but they would be useless without the shared catalogs, the log and the control file, and so a base backup is all or nothing. If you want one table, you want `pg_dump`.

Second, the copy only runs on a server built the same way.

```console runnable
$ pg_controldata bb1 | grep -E "Catalog version|Database block size|Maximum data alignment|Float8|Data page checksum"
Catalog version number:               202506291
Maximum data alignment:               8
Database block size:                  8192
Float8 argument passing:              by value
Data page checksum version:           1
```

```console runnable
$ pg_controldata bb1 | grep -E "Database block size" | awk '{print $4}'
8192
```

The catalog version is the shape of the system tables, and it changes in every major release and sometimes between betas. The data alignment and the float argument passing are properties of the machine the cluster was built on. The block size is compiled into the server. A server whose numbers differ from the ones in the control file will refuse the directory outright, which is why a base backup cannot be used to upgrade, cannot move from one architecture to another, and cannot be restored by a server from a package built with different options. A dump can do all three.

Third, size.

```console runnable
$ du -sk pg bb1 tar1
115132	pg
66196	bb1
50032	tar1
```

```console runnable
$ stat -c '%s %n' shop.dump
152660 shop.dump
```

One hundred and fifteen megabytes of cluster, sixty six megabytes in the plain copy with its log, fifty in the tar, and one hundred and fifty kilobytes in the dump of the one database that holds all the data. Every number in that line is about the same rows.

The reason to take the physical backup anyway is the one thing on the list the dump cannot do: it is the starting point of a restore to a moment in time, and it restores a cluster that will not start. Those two are usually the reason you are reading a backup policy at three in the morning.

## The same job in MySQL

There is no `pg_basebackup` here, and the program most people mean when they say physical backup of MySQL is Percona XtraBackup, which is not installed on this machine and is not part of the server. What the server itself offers is the clone plugin, which does the same job for a local directory, and the oldest answer of all, which is a copy of the data directory while the server is off.

Both of those need a server that can be stopped and started without consequence, so everything in this section runs against a second instance with a data directory of its own, on port 3307, and the course server is not touched.

```console runnable
$ mkdir -p my
```

```console runnable
$ mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/pb/my/data --basedir=/usr --log-error=/home/learner/lab/pb/my/init.err; echo "exit $?"
exit 0
```

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pb/my/data --basedir=/usr --port=3307 --socket=/home/learner/lab/pb/my/s --pid-file=/home/learner/lab/pb/my/pid --log-error=/home/learner/lab/pb/my/err1.err --mysqlx=0 --log-error-verbosity=3 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ -S /home/learner/lab/pb/my/s ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -NB -e "select version(), @@port, @@datadir"
8.4.11-0ubuntu0.26.04.1	3307	/home/learner/lab/pb/my/data/
```

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -e "create database shop; create table shop.orders (id int primary key, amount decimal(10,2)); set session cte_max_recursion_depth = 5000; insert into shop.orders with recursive s(n) as (select 1 union all select n+1 from s where n < 2000) select n, n * 1.5 from s;"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -NB -e "select count(*), sum(amount) from shop.orders"
2000	3001500.00
```

Two thousand rows summing to a known total, which is what will be checked on the other side of each copy.

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -e "install plugin clone soname 'mysql_clone.so'"; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -t -e "select plugin_name, plugin_status, plugin_type from information_schema.plugins where plugin_name = 'clone'"
+-------------+---------------+-------------+
| plugin_name | plugin_status | plugin_type |
+-------------+---------------+-------------+
| clone       | ACTIVE        | CLONE       |
+-------------+---------------+-------------+
```

The clone plugin is not loaded by default. It is a plugin of type CLONE, and installing it is one statement that survives a restart because it goes in the plugin table.

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -e "clone local data directory = '/home/learner/lab/pb/my/clone'"; echo "exit $?"
exit 0
```

One statement, no client side program, and the server wrote a complete data directory somewhere else. `CLONE LOCAL DATA DIRECTORY` needs the BACKUP_ADMIN privilege, which the account here has because it is the instance's root.

```console runnable
$ ls -1 my/clone
#clone
#innodb_redo
ib_buffer_pool
ibdata1
mysql
mysql.ibd
shop
sys
undo_001
undo_002
```

That is a data directory: the system tablespace, the undo tablespaces, the redo log directory, the buffer pool dump, and a directory per schema. Plus one directory of its own.

```console runnable
$ du -sm my/data my/clone
203	my/data
76	my/clone
```

Two hundred and three megabytes copied as seventy six, and the difference is almost entirely one thing.

```console runnable
$ du -sm 'my/data/#innodb_redo' 'my/clone/#innodb_redo'
101	my/data/#innodb_redo
4	my/clone/#innodb_redo
```

A hundred megabytes of preallocated redo log in the source and four in the clone. The source keeps thirty two redo files at a fixed size whether it needs them or not; the clone writes only the redo the copy actually requires, which is the archived log of the Postgres backup under a different name.

The data is the same bytes.

```console runnable
$ stat -c '%s %n' my/data/shop/orders.ibd my/clone/shop/orders.ibd
180224 my/data/shop/orders.ibd
180224 my/clone/shop/orders.ibd
```

The table's file is identical in size, and like a base backup, this is the file rather than a description of it.

```console runnable
$ ls -1 'my/clone/#clone'
#replace_files
#status_fix
#view_progress
#view_status
```

The clone directory is the state machine. `#replace_files` and `#status_fix` are the instructions the next server to start on this directory will follow, which is the detail that makes a clone different from a plain copy: the copy is not finished until a server has started on it once.

Two tables report on the clone that was just taken.

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -t -e "select state, error_no, error_message, binlog_file from performance_schema.clone_status"
+-----------+----------+---------------+-------------+
| state     | error_no | error_message | binlog_file |
+-----------+----------+---------------+-------------+
| Completed |        0 |               |             |
+-----------+----------+---------------+-------------+
```

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -t -e "select stage, state from performance_schema.clone_progress"
+-----------+-------------+
| stage     | state       |
+-----------+-------------+
| DROP DATA | Completed   |
| FILE COPY | Completed   |
| PAGE COPY | Completed   |
| REDO COPY | Completed   |
| FILE SYNC | Completed   |
| RESTART   | Not Started |
| RECOVERY  | Not Started |
+-----------+-------------+
```

Five stages completed and two not started. Drop data is for the case where the clone replaces the current instance rather than writing a new directory. File copy, page copy and redo copy are the three passes: the files, then the pages that changed while the files were being read, then the redo for what changed during that. File sync is the flush. Restart and recovery are the two stages that happen on the cloned directory's first start, which is why they are not started here, and the binlog position column is empty only because this instance has no binary log.

Two refusals, both about the directory.

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -e "clone local data directory = '/home/learner/lab/pb/my/clone'"; echo "exit $?"
ERROR 1007 (HY000) at line 1: Can't create database '/home/learner/lab/pb/my/clone'; database exists
exit 1
```

The target directory must not exist, and the error calls it a database because the statement is implemented through the same path as a create. There is no force switch.

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s -u root -e "clone local data directory = 'relative/path'"; echo "exit $?"
ERROR 1525 (HY000) at line 1: Incorrect path value: 'relative/path'
exit 1
```

The path must be absolute. A relative path would be relative to the server's data directory, which is the one place a clone must not be written.

Now start a server on the clone.

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pb/my/clone --basedir=/usr --port=3308 --socket=/home/learner/lab/pb/my/s2 --pid-file=/home/learner/lab/pb/my/pid2 --log-error=/home/learner/lab/pb/my/err2.err --mysqlx=0 --log-error-verbosity=3 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ -S /home/learner/lab/pb/my/s2 ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s2 -u root -NB -e "select count(*), sum(amount) from shop.orders"
2000	3001500.00
```

The same two thousand rows and the same total, from a directory that was produced by one SQL statement against a running server.

```console runnable
$ grep -E "Opening cloned database|Clone Fixup: check and create schema|Clone Fixup: create empty MyIsam|Clone Fixup: replication configuration" my/err2.err | sed -E "s/^[^ ]+ [0-9]+ //"
[Note] [MY-012556] [InnoDB] Opening cloned database
[Note] [MY-011977] [InnoDB] Clone Fixup: check and create schema directory
[Note] [MY-011977] [InnoDB] Clone Fixup: create empty MyIsam and CSV tables
[Note] [MY-011977] [InnoDB] Clone Fixup: replication configuration tables
```

The log of that first start is where the two unfinished stages went. It opened a cloned database, created the schema directories, created the empty files for the table types InnoDB does not own, and fixed the replication tables. That last one matters: a clone carries the source's replication state, and a server that started on it without that fixup would try to be the source.

```console runnable
$ ls -1 'my/clone/#clone'
#status_recovery
#view_progress
#view_status
```

The two instruction files are gone and a recovery marker is in their place, which is what a finished clone looks like.

```console runnable
$ mysqladmin --socket=/home/learner/lab/pb/my/s2 -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ mysqladmin --socket=/home/learner/lab/pb/my/s -u root shutdown; echo "exit $?"
exit 0
```

```console runnable
$ timeout 30 sh -c 'while [ -S /home/learner/lab/pb/my/s ]; do sleep 1; done'; echo "exit $?"
exit 0
```

The other way, and the only way that needs no plugin at all.

```console runnable
$ cp -a my/data my/cold; echo "exit $?"
exit 0
```

```console runnable
$ du -sm my/cold
191	my/cold
```

A hundred and ninety one megabytes, which is the whole directory including the redo log, because `cp` does not know which parts are worth copying. The server was shut down first, cleanly, and that is the entire trick: a cold copy of a cleanly shut down InnoDB data directory is consistent, because a clean shutdown flushes everything and leaves nothing for recovery to do.

```console runnable
$ mysqld --no-defaults --datadir=/home/learner/lab/pb/my/cold --basedir=/usr --port=3309 --socket=/home/learner/lab/pb/my/s3 --pid-file=/home/learner/lab/pb/my/pid3 --log-error=/home/learner/lab/pb/my/err3.err --mysqlx=0 > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ -S /home/learner/lab/pb/my/s3 ]; do sleep 1; done'; echo "exit $?"
exit 0
```

```console runnable
$ mysql --socket=/home/learner/lab/pb/my/s3 -u root -NB -e "select count(*), sum(amount) from shop.orders"
2000	3001500.00
```

```console runnable
$ grep -cE "not shutdown normally|Starting crash recovery" my/err3.err
0
```

The rows are there and the log reports no crash recovery at all, which is the proof that the copy was taken at a quiet moment rather than from under a running server. Copy the same directory while the server is up and you get a directory that needs recovery from a redo log that was also being copied, which is how a cold copy becomes a corrupt database: not with an error, but with a server that starts.

```console runnable
$ mysqladmin --socket=/home/learner/lab/pb/my/s3 -u root shutdown; echo "exit $?"
exit 0
```

The honest summary of this section: the clone plugin is the closest thing MySQL has to `pg_basebackup`, it is a server side statement rather than a client program, it can also clone from a remote instance into the local one, and it cannot do incremental backups at all. For that, and for a physical backup of a running server without the plugin's restrictions, the answer outside this machine is XtraBackup.

## And in SQLite

The database is one file, so the physical backup is a copy of that file, and the whole of the difficulty is the one from the first lesson of [[durability-and-recovery]]: in write ahead log mode, the committed rows are not all in that file.

```console runnable
$ mkdir -p sq
```

Everything here has to happen in one connection, because the log is checkpointed and removed when the last connection closes, so a script that opens and closes the database cannot demonstrate the problem.

```console runnable
$ printf '%s\n' ".output /dev/null" "pragma journal_mode = wal;" "pragma wal_autocheckpoint = 0;" "create table t (id integer primary key, v text);" "insert into t select value, char(97 + value % 26) from generate_series(1, 500);" ".output stdout" ".shell wc -c sq/d.db sq/d.db-wal" ".shell cp sq/d.db sq/c.db" ".backup sq/b.db" ".shell wc -c sq/c.db sq/b.db" > sq/sq.sql
```

```console runnable
$ cat sq/sq.sql
.output /dev/null
pragma journal_mode = wal;
pragma wal_autocheckpoint = 0;
create table t (id integer primary key, v text);
insert into t select value, char(97 + value % 26) from generate_series(1, 500);
.output stdout
.shell wc -c sq/d.db sq/d.db-wal
.shell cp sq/d.db sq/c.db
.backup sq/b.db
.shell wc -c sq/c.db sq/b.db
```

Five hundred rows in write ahead log mode with the automatic checkpoint turned off, and then, while the connection is still open, two copies: one with `cp` and one with the client's own backup command.

```console runnable
$ sqlite3 sq/d.db < sq/sq.sql; echo "exit $?"
 4096 sq/d.db
24752 sq/d.db-wal
28848 total
 4096 sq/c.db
16384 sq/b.db
20480 total
exit 0
```

The main file is four kilobytes, which is one empty page, and the log beside it is twenty four kilobytes. Everything is in the log, including the table definition. The `cp` copy is four kilobytes, and the backup is sixteen.

```console runnable
$ ls -1 sq
b.db
c.db
d.db
sq.sql
```

Three files, and nothing to say which of them is any good.

```console runnable
$ sqlite3 sq/c.db "select count(*) from t"; echo "exit $?"
Error: in prepare, no such table: t
exit 1
```

```console runnable
$ sqlite3 sq/c.db ".tables"; echo "exit $?"
exit 0
```

```console runnable
$ sqlite3 sq/c.db "pragma integrity_check"
ok
```

That is the whole lesson of this section. The copy of the database file is a valid SQLite database, it passes an integrity check, it has no tables in it at all, and the only error is the one you get when you go looking for the data. Copying the file of a running SQLite database in write ahead log mode can lose every row ever committed to it, and the copy will not look damaged.

```console runnable
$ sqlite3 sq/b.db "select count(*) from t"
500
```

```console runnable
$ sqlite3 sq/b.db "pragma journal_mode"
wal
```

```console runnable
$ sqlite3 sq/b.db "pragma integrity_check"
ok
```

The backup command, run in the same connection at the same moment, has all five hundred rows, is in write ahead log mode like the original, and passes the same check. It is implemented through the backup API, which reads pages through the connection rather than off the disk, so it sees the log as part of the database.

```console runnable
$ sqlite3 sq/d.db "select count(*) from t"
500
```

```console runnable
$ wc -c sq/d.db sq/b.db sq/c.db
16384 sq/d.db
16384 sq/b.db
 4096 sq/c.db
36864 total
```

```console runnable
$ ls -1 sq
b.db
c.db
d.db
sq.sql
```

Once the connection closed, SQLite checkpointed the log into the main file and removed it, so the original is sixteen kilobytes now and has its rows. The four kilobyte file is the copy that was taken at the wrong moment, and it is still four kilobytes.

Three ways to take a physical backup of a SQLite database, then. The backup command, which works on a live database and is the one to use. A copy of the file plus the log plus the shared memory file, which works only if nothing writes between the three copies. And a copy of the file alone after a clean close, which is the cold copy of the MySQL section and has the same single condition attached to it.

## What to remember

A base backup is the files, so it restores the whole cluster into a server with the same catalog version, block size and architecture, and nothing less.

A dump is a description, so it restores one database into almost anything, and it cannot be rolled forward.

The backup label is what tells a starting server that it is a restored backup; the server renames it to backup_label.old when recovery finishes.

A backup taken with `-X none` and no archive cannot start, and the error is a checkpoint record it cannot find.

Plain format needs one `-T old=new` per tablespace, and tar format writes a tablespace_map file instead.

Incremental backups need `summarize_wal` on before the parent backup is taken, and `pg_combinebackup` needs every backup in the chain at once.

There is no way to back up one database or one table physically, because the catalogs, the log and the control file are shared.

In MySQL the clone plugin is the server side equivalent, and a cold copy of a cleanly shut down data directory is the one that needs no plugin.

In SQLite, copying the database file of a live connection in write ahead log mode can produce a valid database with no rows in it.

```quiz
id: pb-q1
question: "A plain format pg_basebackup of a cluster with one tablespace fails with a message that the tablespace directory exists but is not empty. Why?"
options:
  - text: "Plain format recreates each tablespace at the path it had on the source server, and on this machine that path is the live tablespace"
    correct: true
  - text: "The backup user cannot read the tablespace directory"
    why: "A permission problem says permission denied and names the file."
  - text: "The tablespace has to be dropped before a base backup can be taken"
    why: "Tablespaces are backed up like anything else. Only the destination path is the problem."
  - text: "Plain format does not support tablespaces at all"
    why: "It supports them, through one -T switch per tablespace."
explain: "The fix is -T old=new, which is required on the same machine and is how a tablespace lands on a different disk when restoring elsewhere."
```

```quiz
id: pb-q2
question: "What is the backup_label file in a base backup for?"
options:
  - text: "It tells a starting server that this is a restored backup and where in the log recovery has to begin"
    correct: true
  - text: "It records which files were copied, so a verification can check them"
    why: "That is the backup manifest. The label is seven lines about the backup as a whole."
  - text: "It is a comment for the operator and nothing reads it"
    why: "Only the LABEL line is a comment. The rest is read by the server on the next start."
  - text: "It holds the configuration settings the copy should start with"
    why: "The configuration arrives in postgresql.conf, copied like any other file."
explain: "A server renames it to backup_label.old once recovery finishes, so a backup_label in a running cluster's directory means recovery is happening now."
```

```quiz
id: pb-q3
question: "A base backup is taken with -X none, and the cluster it came from has no WAL archive. What happens when the copy is started?"
options:
  - text: "It fails with an error that it could not locate the required checkpoint record, and never reaches the ready line"
    correct: true
  - text: "It starts and the data is as of the moment the backup finished"
    why: "The pages are a mixture of ages until the log is replayed, which is why the server refuses to serve them."
  - text: "It starts in recovery and waits for the segments to appear"
    why: "Waiting needs a restore command and a recovery signal file. With neither, the startup process exits."
  - text: "It starts, with a warning that the backup had no write-ahead log"
    why: "There is no setting that downgrades this to a warning."
explain: "An -X none backup is only a backup if the segments it needs are reachable from an archive, and -X stream is the default precisely because it cannot lose that race."
```

```quiz
id: pb-q4
question: "Where does a tar format backup record the original location of a tablespace?"
options:
  - text: "In a file called tablespace_map inside base.tar"
    correct: true
  - text: "In a symbolic link inside pg_tblspc, as the plain format does"
    why: "A tar member cannot be a working symbolic link on the machine that has not unpacked it yet."
  - text: "In the backup manifest, beside the file entries"
    why: "The manifest records paths inside the backup, not where tablespaces used to be."
  - text: "Nowhere. The tar member is named after the OID and that is all"
    why: "The OID alone would not say which directory it came from."
explain: "The tablespace_map file is the information the plain format puts in a link, which is why a restore from tar has to decide where each tablespace goes."
```

```quiz
id: pb-q5
question: "What does --manifest-checksums=NONE leave in the manifest?"
options:
  - text: "The path, the size and the last modified time of every file"
    correct: true
  - text: "Nothing. The manifest is not written at all"
    why: "That is --no-manifest. NONE writes the manifest without checksums."
  - text: "Only the list of write-ahead log ranges"
    why: "The file list is still there, and it is most of the file."
  - text: "A CRC32C checksum, since it is nearly free"
    why: "CRC32C is the default, which is what NONE turns off."
explain: "Paths and sizes are enough to notice a missing or truncated file and nothing else, while SHA256 costs seventy kilobytes more here and detects deliberate damage."
```

```quiz
id: pb-q6
question: "A full base backup was taken last night. summarize_wal is turned on this morning. Can tonight's backup be incremental against last night's?"
options:
  - text: "No. The summaries for the period between the two backups do not exist, and the server refuses the request"
    correct: true
  - text: "Yes, because the incremental backup reads the log itself"
    why: "It reads the summaries, which are written as the log is produced. Nothing goes back and summarizes old segments."
  - text: "Yes, but only with --no-manifest on the parent"
    why: "The parent's manifest is what -i needs. Removing it makes an incremental backup impossible."
  - text: "Only if the cluster has not been restarted since"
    why: "A restart is irrelevant. The missing summaries are the problem."
explain: "The decision to allow incremental backups is made before the parent backup is taken, and the refusal comes from the server rather than the client."
```

```quiz
id: pb-q7
question: "What happens if a server is pointed straight at an incremental backup directory?"
options:
  - text: "It refuses with one fatal line saying this is an incremental backup and not a data directory"
    correct: true
  - text: "It starts, and the tables whose files are stubs look empty"
    why: "That is exactly the outcome the refusal exists to prevent."
  - text: "It starts and fetches the missing blocks from the parent backup"
    why: "Nothing in the directory says where the parent is, and a server does not combine backups."
  - text: "It starts in recovery and waits for pg_combinebackup to finish"
    why: "The combine is run before the start, by hand, and produces a separate directory."
explain: "pg_combinebackup resolves the chain into a complete backup, and it needs every backup in that chain present at once."
```

```quiz
id: pb-q8
question: "Why is there no switch to take a base backup of one database?"
options:
  - text: "The catalogs, the write-ahead log and the control file are shared by the whole cluster, so one database's files mean nothing on their own"
    correct: true
  - text: "There is one. It is -d, which takes a database name"
    why: "-d on this program is a connection string, and a bare database name in it is a syntax error."
  - text: "Because the files of a database are spread across every tablespace"
    why: "They can be, and the backup copies tablespaces anyway. Sharing is the real reason."
  - text: "Because it would break the backup manifest"
    why: "The manifest describes whatever was copied. It is not the obstacle."
explain: "A physical backup is all or nothing, and the tool for one database or one table is pg_dump."
```

```quiz
id: pb-q9
question: "A SQLite database in write ahead log mode has a connection open with five hundred committed rows and no checkpoint since. The database file is copied with cp. What does the copy hold?"
options:
  - text: "A valid database that passes an integrity check and has no tables in it"
    correct: true
  - text: "All five hundred rows, because they are committed"
    why: "Committed means written to the log. The main file still has the empty page it started with."
  - text: "A file that SQLite reports as malformed"
    why: "Nothing is wrong with the pages that were copied. There are just almost none of them."
  - text: "The rows, but with the table definition missing"
    why: "The definition went into the log along with everything else."
explain: "The backup command reads pages through the connection and sees the log, which is why it is the one to use on a live database, and a cold copy of the file is safe only after a clean close."
```

```task
id: pb-copy
title: "One cluster, one copy"
goal: |
  In this folder, build a cluster on port 5831 with autovacuum off, create a tablespace called t_fast whose location is a directory called ts inside this folder, a database called t_shop, and in it a table called reading with 500 rows in that tablespace. Take a plain format base backup into a directory called bb, mapping the tablespace into a directory called bbts inside this folder. Then write four files.

  1. `mapped.txt` -- the target of the one symbolic link in the copy's pg_tblspc directory, the path only.
  2. `label.txt` -- the number of lines in the copy's backup_label on the first line, and the value of its BACKUP METHOD line on the second.
  3. `files.txt` -- the manifest version on the first line, and the checksum algorithm of the PG_VERSION entry on the second.
  4. `copy.txt` -- start the copy on port 5832, and write the number of rows in reading on the first line and the name of the label file the copy has now on the second.
folder: /home/learner/lab/pb-lab/copy
setup: |
  mkdir -p /home/learner/lab/pb-lab/copy
  rm -f /home/learner/lab/pb-lab/copy/mapped.txt /home/learner/lab/pb-lab/copy/label.txt /home/learner/lab/pb-lab/copy/files.txt /home/learner/lab/pb-lab/copy/copy.txt
  if [ -f /home/learner/lab/pb-lab/copy/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pb-lab/copy/pg -m immediate stop > /dev/null 2>&1; fi
  if [ -f /home/learner/lab/pb-lab/copy/bb/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pb-lab/copy/bb -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The tablespace mapping switch is -T with the old location, an equals sign and the new one.'
  - 'ls -l on pg_tblspc shows the link and its target, and awk can take the last field.'
  - 'The copy needs its own port and its own socket directory before it will start, and postgresql.auto.conf is the place to put them.'
  - 'A started copy renames its label file, so ls with a grep for backup_label answers the second line.'
checks:
  - name: where the tablespace went
    run: cd /home/learner/lab/pb-lab/copy && test -s mapped.txt && cat mapped.txt
    expect: |
      /home/learner/lab/pb-lab/copy/bbts
  - name: the label
    run: cd /home/learner/lab/pb-lab/copy && test -s label.txt && cat label.txt
    expect: |
      7
      streamed
  - name: the manifest
    run: cd /home/learner/lab/pb-lab/copy && test -s files.txt && cat files.txt
    expect: |
      2
      CRC32C
  - name: and the copy, running
    run: cd /home/learner/lab/pb-lab/copy && test -s copy.txt && cat copy.txt
    expect: |
      500
      backup_label.old
solution: |
  cd /home/learner/lab/pb-lab/copy
  rm -f mapped.txt label.txt files.txt copy.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  if [ -f bb/postmaster.pid ]; then pg_ctl -D bb -m immediate stop > /dev/null; fi
  rm -rf pg bb ts bbts pg.log bb.log
  T=/home/learner/lab/pb-lab/copy
  mkdir -p ts
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5831 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5831 PGDATABASE=postgres
  psql -w -q -c "create tablespace t_fast location '$T/ts'"
  createdb t_shop
  psql -w -q -d t_shop -c "create table reading (id int primary key, v text) tablespace t_fast"
  psql -w -q -d t_shop -c "insert into reading select g, 'v' || g from generate_series(1, 500) g"
  psql -w -q -d t_shop -c "checkpoint"
  pg_basebackup -D bb -T $T/ts=$T/bbts
  ls -l bb/pg_tblspc | awk 'NR > 1 {print $NF}' > mapped.txt
  wc -l < bb/backup_label | tr -d ' ' > label.txt
  grep 'BACKUP METHOD' bb/backup_label | awk '{print $3}' >> label.txt
  python3 -c "import json; d = json.load(open('bb/backup_manifest')); print(d['PostgreSQL-Backup-Manifest-Version'])" > files.txt
  python3 -c "import json; d = json.load(open('bb/backup_manifest')); print([f['Checksum-Algorithm'] for f in d['Files'] if f['Path'] == 'PG_VERSION'][0])" >> files.txt
  printf '%s\n' "port = 5832" "unix_socket_directories = '$T'" >> bb/postgresql.auto.conf
  pg_ctl -D bb -l bb.log start > /dev/null
  psql -w -p 5832 -d t_shop -tAq -c "select count(*) from reading" > copy.txt
  ls bb | grep backup_label >> copy.txt
  pg_ctl -D bb -m fast stop > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pb-wal
title: "The log that comes with it"
goal: |
  In this folder, build a cluster on port 5833 with autovacuum off, create a database called t_shop and in it a table called reading with 300 rows. Take one base backup into a directory called none with -X none, and one into a directory called stream with the default log method. Then write four files.

  1. `empty.txt` -- how many write-ahead log segments are in the pg_wal directory of the none copy, the number only.
  2. `stream.txt` -- how many are in the pg_wal directory of the stream copy, the number only.
  3. `none.txt` -- try to start the none copy on port 5834 and write how many lines of its log say it could not locate the required checkpoint record on the first line, and how many say the database system is ready on the second.
  4. `started.txt` -- start the stream copy on port 5834 instead, and write the number of rows in reading on the first line and whether it is in recovery on the second.
folder: /home/learner/lab/pb-lab/wal
setup: |
  mkdir -p /home/learner/lab/pb-lab/wal
  rm -f /home/learner/lab/pb-lab/wal/empty.txt /home/learner/lab/pb-lab/wal/stream.txt /home/learner/lab/pb-lab/wal/none.txt /home/learner/lab/pb-lab/wal/started.txt
  if [ -f /home/learner/lab/pb-lab/wal/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pb-lab/wal/pg -m immediate stop > /dev/null 2>&1; fi
  if [ -f /home/learner/lab/pb-lab/wal/stream/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pb-lab/wal/stream -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'The segments are the files in pg_wal whose names are twenty four hex characters, so a grep for a leading 0000 counts them.'
  - 'A copy needs a port and a socket directory of its own, appended to postgresql.auto.conf.'
  - 'pg_ctl start exits non zero when the server fails to start, and the reason is in the log file given to -l.'
  - 'pg_is_in_recovery returns f on a copy that has finished recovering.'
checks:
  - name: no log at all
    run: cd /home/learner/lab/pb-lab/wal && test -s empty.txt && cat empty.txt
    expect: |
      0
  - name: one segment, streamed
    run: cd /home/learner/lab/pb-lab/wal && test -s stream.txt && cat stream.txt
    expect: |
      1
  - name: what the server says about the first one
    run: cd /home/learner/lab/pb-lab/wal && test -s none.txt && cat none.txt
    expect: |
      1
      0
  - name: and the second one, running
    run: cd /home/learner/lab/pb-lab/wal && test -s started.txt && cat started.txt
    expect: |
      300
      f
solution: |
  cd /home/learner/lab/pb-lab/wal
  rm -f empty.txt stream.txt none.txt started.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  if [ -f stream/postmaster.pid ]; then pg_ctl -D stream -m immediate stop > /dev/null; fi
  rm -rf pg none stream pg.log none.log stream.log
  T=/home/learner/lab/pb-lab/wal
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5833 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5833 PGDATABASE=postgres
  createdb t_shop
  psql -w -q -d t_shop -c "create table reading (id int primary key, v text)"
  psql -w -q -d t_shop -c "insert into reading select g, 'v' || g from generate_series(1, 300) g"
  psql -w -q -d t_shop -c "checkpoint"
  pg_basebackup -D none -X none 2> /dev/null
  pg_basebackup -D stream
  ls none/pg_wal | grep -c '^0000' > empty.txt
  ls stream/pg_wal | grep -c '^0000' > stream.txt
  printf '%s\n' "port = 5834" "unix_socket_directories = '$T'" >> none/postgresql.auto.conf
  pg_ctl -D none -l none.log start > /dev/null 2>&1
  grep -c 'could not locate required checkpoint record' none.log > none.txt
  grep -c 'database system is ready' none.log >> none.txt
  printf '%s\n' "port = 5834" "unix_socket_directories = '$T'" >> stream/postgresql.auto.conf
  pg_ctl -D stream -l stream.log start > /dev/null
  psql -w -p 5834 -d t_shop -tAq -c "select count(*) from reading" > started.txt
  psql -w -p 5834 -tAq -c "select pg_is_in_recovery()" >> started.txt
  pg_ctl -D stream -m fast stop > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: pb-inc
title: "The difference between two backups"
goal: |
  In this folder, build a cluster on port 5835 with autovacuum off, create a database called t_shop and in it a table called reading with 1000 rows. Then write four files.

  1. `off.txt` -- with summarize_wal still off, ask for an incremental backup against a full one and write how many lines of the error mention WAL summarization, the number only.
  2. `stubs.txt` -- turn summarize_wal on, take a full backup into a directory called full, insert 100 more rows, switch the log, take an incremental backup into a directory called inc against the full one, and write the size in bytes of the smallest INCREMENTAL file in the incremental copy's directory for the t_shop database, the number only.
  3. `sizes.txt` -- the word smaller if the base directory of the incremental copy is smaller than the base directory of the full one, and the word bigger otherwise.
  4. `merged.txt` -- combine the two into a directory called merged, start it on port 5836, and write the number of rows in reading on the first line and the number of INCREMENTAL files in the merged copy's t_shop directory on the second.
folder: /home/learner/lab/pb-lab/inc
setup: |
  mkdir -p /home/learner/lab/pb-lab/inc
  rm -f /home/learner/lab/pb-lab/inc/off.txt /home/learner/lab/pb-lab/inc/stubs.txt /home/learner/lab/pb-lab/inc/sizes.txt /home/learner/lab/pb-lab/inc/merged.txt
  if [ -f /home/learner/lab/pb-lab/inc/pg/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pb-lab/inc/pg -m immediate stop > /dev/null 2>&1; fi
  if [ -f /home/learner/lab/pb-lab/inc/merged/postmaster.pid ]; then pg_ctl -D /home/learner/lab/pb-lab/inc/merged -m immediate stop > /dev/null 2>&1; fi
hints:
  - 'An incremental backup is taken with -i and the path of the parent backup manifest.'
  - 'summarize_wal can be set with alter system and a reload, and a finished segment is needed before there is a summary to read.'
  - 'The database directory inside base is named after the OID of the database, which one query of pg_database gives.'
  - 'pg_combinebackup takes the backups oldest first and writes a complete backup into the directory named by -o.'
checks:
  - name: what it says with the setting off
    run: cd /home/learner/lab/pb-lab/inc && test -s off.txt && cat off.txt
    expect: |
      1
  - name: the size of an unchanged file
    run: cd /home/learner/lab/pb-lab/inc && test -s stubs.txt && cat stubs.txt
    expect: |
      12
  - name: which backup is smaller
    run: cd /home/learner/lab/pb-lab/inc && test -s sizes.txt && cat sizes.txt
    expect: |
      smaller
  - name: and the two of them put together
    run: cd /home/learner/lab/pb-lab/inc && test -s merged.txt && cat merged.txt
    expect: |
      1100
      0
solution: |
  cd /home/learner/lab/pb-lab/inc
  rm -f off.txt stubs.txt sizes.txt merged.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  if [ -f merged/postmaster.pid ]; then pg_ctl -D merged -m immediate stop > /dev/null; fi
  rm -rf pg base0 full inc merged pg.log merged.log e.out
  T=/home/learner/lab/pb-lab/inc
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "log_line_prefix = ''" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5835 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5835 PGDATABASE=postgres
  createdb t_shop
  psql -w -q -d t_shop -c "create table reading (id int primary key, v text)"
  psql -w -q -d t_shop -c "insert into reading select g, 'v' || g from generate_series(1, 1000) g"
  psql -w -q -d t_shop -c "checkpoint"
  pg_basebackup -D base0
  pg_basebackup -D inc -i base0/backup_manifest > e.out 2>&1
  grep -c 'WAL summarization' e.out > off.txt
  psql -w -q -c "alter system set summarize_wal = on"
  psql -w -q -c "select pg_reload_conf()" > /dev/null
  pg_basebackup -D full
  psql -w -q -d t_shop -c "insert into reading select 1000 + g, 'v' || g from generate_series(1, 100) g"
  psql -w -q -c "select pg_switch_wal()" > /dev/null
  pg_basebackup -D inc -i full/backup_manifest
  D=$(psql -w -tAq -c "select oid from pg_database where datname = 't_shop'")
  ls -l inc/base/$D/INCREMENTAL.* | awk '{print $5}' | sort -n | head -1 > stubs.txt
  F=$(du -sk full/base | awk '{print $1}')
  I=$(du -sk inc/base | awk '{print $1}')
  if [ "$I" -lt "$F" ]; then echo smaller > sizes.txt; else echo bigger > sizes.txt; fi
  pg_combinebackup -o merged full inc
  printf '%s\n' "port = 5836" "unix_socket_directories = '$T'" >> merged/postgresql.auto.conf
  pg_ctl -D merged -l merged.log start > /dev/null
  psql -w -p 5836 -d t_shop -tAq -c "select count(*) from reading" > merged.txt
  ls merged/base/$D | grep -c '^INCREMENTAL' >> merged.txt
  pg_ctl -D merged -m fast stop > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
```
