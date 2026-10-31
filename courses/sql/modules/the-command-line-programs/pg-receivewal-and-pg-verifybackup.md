---
id: pg-receivewal-and-pg-verifybackup
title: "pg_receivewal and pg_verifybackup"
summary: "One program that keeps a copy of the write-ahead log as the server writes it, and one that says whether a backup is still the backup the server made."
minutes: 45
objectives:
  - "Stream the write-ahead log into a directory with pg_receivewal, with and without a replication slot, and say what the partial file and the slot each guarantee."
  - "Read a backup manifest, and name the four kinds of difference pg_verifybackup can report between a manifest and a directory."
  - "Verify a backup whose log was never included, by pointing pg_verifybackup at a pg_receivewal archive."
  - "Compare with MySQL, where mysqlbinlog is the streaming client and nothing verifies a backup, and with SQLite, where the whole question is one pragma."
---

A base backup is a copy of a cluster at one moment plus the part of the
write-ahead log that covers the copying. Neither half is any use without
the other, and both halves can be wrong in ways nobody notices until a
restore. This lesson is the two programs that deal with exactly that:
one keeps the log safe as the server writes it, and one says whether a
backup directory is still what the server put there.

They are a pair in use and opposites in shape. `pg_receivewal` is a
long-running client that holds a replication connection open for days and
writes files nobody reads until something goes wrong. `pg_verifybackup`
is a one-shot program that reads a file the backup carries with it and
exits. The first one is infrastructure; the second one is a test. The
keystone of the lesson is the block where they meet, because a backup
taken without its log cannot be verified at all until the archive the
first program wrote is handed to the second one.

The lab is one cluster of our own on port 5907 under the home directory,
with the checkpoint timer turned off and the size limit raised so that no
background checkpoint moves a position while we are reading positions,
and with a table of a hundred rows to write log records about. Beside it
are six empty directories to receive into, an own MySQL server on port
3307 with its binary log turned on, and a SQLite database, for the two
comparisons at the end. The module on [[backup-and-restore]] is where the
backups themselves live; this lesson is about the two programs, not about
designing a backup strategy.

## Where the two programs live

`pg_receivewal` is in the client package, like every other program in
this module, and so are three more programs that deal with backups and
the log.

```console runnable
$ ls /usr/lib/postgresql/18/bin | grep -E "receive|verify|combine|summar"
pg_combinebackup
pg_receivewal
pg_verifybackup
pg_walsummary
```

The path they are reached through is not the same for all of them,
though, and the difference matters the first time an error message names
a program you did not type.

```console runnable
$ for P in pg_receivewal pg_verifybackup pg_basebackup; do echo "$P $(command -v $P)"; done
pg_receivewal /usr/bin/pg_receivewal
pg_verifybackup /usr/local/bin/pg_verifybackup
pg_basebackup /usr/bin/pg_basebackup
```

```console runnable
$ readlink -f /usr/local/bin/pg_verifybackup
/usr/lib/postgresql/18/bin/pg_verifybackup
```

`pg_receivewal` has a wrapper in the ordinary binary directory, the same
kind of wrapper `psql` and `pg_basebackup` have, which picks a version and
then runs the real program. `pg_verifybackup` has no wrapper: it is a
symbolic link straight into the version's own directory. Both work the
same way from the command line. The difference shows up in error text,
where the wrapper prints the full path of the real program and the
symbolic link prints the plain name, and in which of them a
multiple-version installation will route for you.

```console runnable
$ pg_receivewal --version
pg_receivewal (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

The help text is short, and every line of it is worth reading once
because the program has no subcommands and nothing hidden.

```console runnable
$ pg_receivewal --help
pg_receivewal receives PostgreSQL streaming write-ahead logs.

Usage:
  pg_receivewal [OPTION]...

Options:
  -D, --directory=DIR    receive write-ahead log files into this directory
  -E, --endpos=LSN       exit after receiving the specified LSN
      --if-not-exists    do not error if slot already exists when creating a slot
  -n, --no-loop          do not loop on connection lost
      --no-sync          do not wait for changes to be written safely to disk
  -s, --status-interval=SECS
                         time between status packets sent to server (default: 10)
  -S, --slot=SLOTNAME    replication slot to use
      --synchronous      flush write-ahead log immediately after writing
  -v, --verbose          output verbose messages
  -V, --version          output version information, then exit
  -Z, --compress=METHOD[:DETAIL]
                         compress as specified
  -?, --help             show this help, then exit

Connection options:
  -d, --dbname=CONNSTR   connection string
  -h, --host=HOSTNAME    database server host or socket directory
  -p, --port=PORT        database server port number
  -U, --username=NAME    connect as specified database user
  -w, --no-password      never prompt for password
  -W, --password         force password prompt (should happen automatically)

Optional actions:
      --create-slot      create a new replication slot (for the slot's name see --slot)
      --drop-slot        drop the replication slot (for the slot's name see --slot)

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Four of those options are the whole program. A directory to write into, a
position to stop at, a slot to use, and whether to loop when the
connection drops. The rest are a compression method, a status interval,
the usual connection options, and the two optional actions that create
and drop a slot. There is no option that tells it when to start, because
it does not get to choose: it starts where the directory it was given
already ends, or at the beginning of the current segment if the directory
is empty.

## One stream, with a position to stop at

The program is built to run for ever, which makes it awkward to
demonstrate. The option that makes it finishable is the end position,
which tells it to exit once it has received that position, and the
no-loop option, which tells it not to reconnect. Together they turn the
daemon into a one-shot command.

```console runnable
$ E1=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
```

```console runnable
$ pg_receivewal -D wal --endpos=$E1 --no-loop -v 2>&1 | sed -E 's|0/[0-9A-F]+|<a position>|'
pg_receivewal: starting log streaming at <a position> (timeline 1)
pg_receivewal: stopped log streaming at <a position> (timeline 1)
pg_receivewal: not renaming "000000010000000000000001.partial", segment is not complete
pg_receivewal: stopped log streaming at <a position> (timeline 1)
```

Three things in that output are the lesson. It started at a position it
chose, it stopped at the position we gave it, and it declined to rename a
file because the segment is not complete. The verbose option is what
prints all three; without it the program says nothing at all on a normal
run.

```console runnable
$ pg_receivewal -D wal --endpos=$E1 --no-loop > /dev/null 2>&1; echo "exit $?"
exit 0
```

The status is zero, so a script cannot tell from the status whether
anything arrived. What the directory holds is the more interesting half.

```console runnable
$ ls -l wal | awk 'NR > 1 {print $5, $9}'
16777216 000000010000000000000001.partial
```

The file is sixteen megabytes, which is a whole segment, and we only
streamed a few kilobytes into it. That is deliberate: the program creates
the file at its full size before it writes anything, so that the file
system has already found the space and a later write cannot fail for want
of it. The suffix says the rest. A file named like a segment with
`.partial` on the end is a segment that has not been filled yet, and the
program will rename it only when the last byte of that segment has
arrived. Nothing else in PostgreSQL will read a partial file, which is
the point: a half-received segment must not look like a segment.

## A slot, and what it is for

Streamed without a slot, the program is a best-effort copy. The server
does not know it exists, and will recycle a segment the program has not
received yet without a second thought. A replication slot is how the
program tells the server not to.

```console runnable
$ pg_receivewal --slot=rv1 --create-slot -v
pg_receivewal: creating replication slot "rv1"
```

```console runnable
$ psql -w -X -c "select slot_name, slot_type, active, restart_lsn is null as no_restart, coalesce(wal_status, 'none') as status from pg_replication_slots"
 slot_name | slot_type | active | no_restart | status 
-----------+-----------+--------+------------+--------
 rv1       | physical  | f      | t          | none
(1 row)
```

The slot is physical, because the log is physical, and it is inactive
because nothing is connected to it. Its restart position is null, which
is the state of a slot that has never been streamed from, and the status
column is empty for the same reason.

```console runnable
$ psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(101, 200) i"
```

```console runnable
$ E2=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
```

```console runnable
$ pg_receivewal -D wal -S rv1 --endpos=$E2 --no-loop -v 2>&1 | sed -E 's|0/[0-9A-F]+|<a position>|'
pg_receivewal: starting log streaming at <a position> (timeline 1)
pg_receivewal: stopped log streaming at <a position> (timeline 1)
pg_receivewal: not renaming "000000010000000000000001.partial", segment is not complete
pg_receivewal: stopped log streaming at <a position> (timeline 1)
```

```console runnable
$ psql -w -X -c "select slot_name, active, (pg_walfile_name_offset(restart_lsn)).file_offset as restart_offset from pg_replication_slots"
 slot_name | active | restart_offset 
-----------+--------+----------------
 rv1       | f      |              0
(1 row)
```

The slot now has a restart position and the offset into its segment is
zero, which is the fact to take away from this block. Without the
synchronous option the program acknowledges a position to the server only
when it has finished a segment, so between segments the slot sits at the
last segment boundary, not at the last byte received.

```console runnable
$ psql -w -X -tAc "select restart_lsn = '$E2' as caught_up from pg_replication_slots where slot_name = 'rv1'"
f
```

That is not caught up, and it is not meant to be. The slot is a promise
from the server to keep everything after the restart position, so a slot
that lags behind by less than a segment is a slot that is keeping one
more segment than it strictly needs. The cost of that lag is a segment of
disk on the server; the benefit is far fewer acknowledgement round trips.

## The synchronous option

There is one option that changes the trade, and it is the one to use when
the archive is the only copy of the log.

```console runnable
$ psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(201, 300) i"
```

```console runnable
$ E3=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
```

```console runnable
$ pg_receivewal -D wal -S rv1 --endpos=$E3 --no-loop --synchronous
pg_receivewal: not renaming "000000010000000000000001.partial", segment is not complete
```

```console runnable
$ psql -w -X -c "select restart_lsn = '$E3' as caught_up, (pg_walfile_name_offset(restart_lsn)).file_offset > 0 as inside_a_segment from pg_replication_slots where slot_name = 'rv1'"
 caught_up | inside_a_segment 
-----------+------------------
 t         | t
(1 row)
```

Now the slot is exactly caught up, and its restart position is inside a
segment rather than on a boundary. The option makes the program flush
each batch to disk as it arrives and acknowledge immediately, so the
server's idea of what the archive holds is never more than a fraction of
a second stale. That is what a synchronous standby needs and what an
archive that must not lose a transaction needs. It costs one flush per
batch, which on a busy server is the difference between a program that
costs nothing and a program that shows up in the disk statistics.

## A segment that completes

Everything so far produced partial files, because a stream that stops
mid-segment leaves a partial file behind. To see a segment be renamed we
need the stream to cross a boundary, so we aim the end position a
thousand bytes into the next segment and leave the program running in the
background while we push the server past it.

```console runnable
$ E4=$(psql -w -X -tAc "select ('0/0'::pg_lsn + (floor((pg_current_wal_insert_lsn() - '0/0') / 16777216) + 1) * 16777216 + 1000)")
```

```console runnable
$ pg_receivewal -D wal2 -S rv1 --endpos=$E4 --no-loop -v > r.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -X -tAc "select state from pg_stat_replication")" = "streaming" ]; do sleep 1; done'
```

The wait is for the state rather than for the row, because a receiver
appears in the server's view as soon as it connects and spends a moment
in a catch-up state before it is streaming, and a reading taken during
that moment would be a race rather than a fact.

While it runs, it is a replication client like any other, and the server
reports it in the same view it reports a standby in.

```console runnable
$ psql -w -X -c "select application_name, state, sync_state, sync_priority from pg_stat_replication"
 application_name |   state   | sync_state | sync_priority 
------------------+-----------+------------+---------------
 pg_receivewal    | streaming | async      |             0
(1 row)
```

The application name is the program's own name, which is how an archive
is told apart from a standby in that view, and the state is streaming.
The synchronisation state is async and the priority is zero because this
program cannot be a synchronous standby; it can flush synchronously, as
the block above showed, but it does not participate in the server's
commit wait.

```console runnable
$ psql -w -X -c "select active, active_pid is not null as has_a_pid from pg_replication_slots where slot_name = 'rv1'"
 active | has_a_pid 
--------+-----------
 t      | t
(1 row)
```

```console runnable
$ ls wal2
000000010000000000000001.partial
```

One partial file, as before. Now we end the current segment from the
server side.

```console runnable
$ psql -w -X -q -tAc "select pg_switch_wal()" > /dev/null
```

```console runnable
$ timeout 60 sh -c 'until [ "$(ls /home/learner/lab/rv/wal2 | wc -l)" = "2" ]; do sleep 1; done'
```

```console runnable
$ ls -l wal2 | awk 'NR > 1 {print $5, $9}'
16777216 000000010000000000000001
16777216 000000010000000000000002.partial
```

The first file has no suffix and is exactly a segment long, and a new
partial file was created behind it. That is the rename the verbose output
declined to do earlier, and it is the only event in the whole program that
matters to anything downstream: a file without the suffix is a segment
that is complete and safe to hand to a recovery.

```console runnable
$ psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(301, 500) i"
```

```console runnable
$ timeout 120 sh -c 'while pgrep -x pg_receivewal > /dev/null; do sleep 1; done'
```

```console runnable
$ sed -E 's|0/[0-9A-F]+|<a position>|' r.log
pg_receivewal: starting log streaming at <a position> (timeline 1)
pg_receivewal: finished segment at <a position> (timeline 1)
pg_receivewal: stopped log streaming at <a position> (timeline 1)
pg_receivewal: not renaming "000000010000000000000002.partial", segment is not complete
pg_receivewal: stopped log streaming at <a position> (timeline 1)
```

The finished-segment line is the rename, and the two stopped lines are
the program noticing the end position and then exiting. The order is
worth a second look, because the program reports stopping, then declines
to rename the partial file it is holding, then reports stopping again.
That second line is not a repeat: the first is the streaming loop
finishing and the second is the program's own exit path.

```console runnable
$ psql -w -X -tAc "select active from pg_replication_slots where slot_name = 'rv1'"
f
```

The slot is inactive again, and it still holds its restart position, which
is exactly what a slot is for. The server will keep every segment after
that position until something streams from the slot again or the slot is
dropped. That is also the danger of a slot: a receiver that is down and a
slot that is left behind will fill the server's log directory until the
disk is full. The module on [[replication]] is where
that failure and its monitoring live.

## Compression

A segment of log is mostly empty space, so it compresses well, and the
program can do it as it writes.

```console runnable
$ psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(501, 600) i"
```

```console runnable
$ E5=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
```

```console runnable
$ pg_receivewal -D wal3 -S rv1 --endpos=$E5 --no-loop --compress=gzip:1 2>&1
pg_receivewal: not renaming "000000010000000000000002.gz.partial", segment is not complete
```

```console runnable
$ pg_receivewal -D wal3 -S rv1 --endpos=$E5 --no-loop --compress=lz4 2>&1
pg_receivewal: not renaming "000000010000000000000002.lz4.partial", segment is not complete
```

Both of them still decline to rename, for the same reason as before, and
both of them produced a file. The sizes are the point.

```console runnable
$ stat -c '%s %n' wal/*.partial wal3/* | awk '{print $2, ($1 < 16777216 ? "smaller than a whole segment" : "a whole segment")}'
wal/000000010000000000000001.partial a whole segment
wal3/000000010000000000000002.gz.partial smaller than a whole segment
wal3/000000010000000000000002.lz4.partial smaller than a whole segment
```

The uncompressed partial file is a whole segment, because it was
preallocated at its full size. The two compressed ones are not, because a
compressed file cannot be preallocated: the program does not know how
large the compressed form will be, so it writes only what arrives. That
is the trade in one line. Compression saves most of the space a log
archive takes, and it gives up the guarantee that the space was already
there when the segment started.

The two methods differ in the usual way. The gzip method takes a level
after a colon and compresses harder; the lz4 method is faster and
compresses less. Anything else is refused before the program connects.

```console runnable
$ pg_receivewal -D wal3 -S rv1 --endpos=$E5 --no-loop --compress=nosuch 2>&1
pg_receivewal: error: unrecognized compression algorithm: "nosuch"
```

```console runnable
$ pg_receivewal -D wal3 -S rv1 --endpos=$E5 --no-loop --compress=nosuch > /dev/null 2>&1; echo "exit $?"
exit 1
```

## What pg_receivewal refuses

Five refusals, each of them a different stage of the program, and one
warning that is not a refusal at all.

```console runnable
$ pg_receivewal --endpos=$E5 --no-loop 2>&1
pg_receivewal: error: no target directory specified
pg_receivewal: hint: Try "pg_receivewal --help" for more information.
```

```console runnable
$ pg_receivewal --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ pg_receivewal -D nosuchdir --endpos=$E5 --no-loop 2>&1
pg_receivewal: error: could not open directory "nosuchdir": No such file or directory
```

```console runnable
$ pg_receivewal -D nosuchdir --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?"
exit 1
```

The directory has to exist. The program will not create it, which is
right for a program whose whole job is to write into a place somebody
chose on purpose.

```console runnable
$ pg_receivewal -D wal --nosuch 2>&1
/usr/lib/postgresql/18/bin/pg_receivewal: unrecognized option '--nosuch'
pg_receivewal: hint: Try "pg_receivewal --help" for more information.
```

```console runnable
$ pg_receivewal -D wal --nosuch > /dev/null 2>&1; echo "exit $?"
exit 1
```

That is the wrapper showing through, exactly as it does for the other
wrapped programs in this module: the message names the real program in
the version's own directory, not the name that was typed.

```console runnable
$ pg_receivewal --slot=rv1 --create-slot 2>&1
pg_receivewal: error: could not send replication command "CREATE_REPLICATION_SLOT "rv1" PHYSICAL": ERROR:  replication slot "rv1" already exists
```

```console runnable
$ pg_receivewal --slot=rv1 --create-slot > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ pg_receivewal --slot=rv1 --create-slot --if-not-exists -v
pg_receivewal: creating replication slot "rv1"
```

The creation of a slot that already exists is an error from the server,
not from the program, which is why the message carries the whole
replication command that was sent. The option that makes it harmless is
the one a startup script wants, since a script that creates a slot at
boot should not fail on the second boot.

```console runnable
$ pg_receivewal -D wal3 -S nosuch --endpos=$E5 --no-loop 2>&1
pg_receivewal: error: could not send replication command "START_REPLICATION": ERROR:  replication slot "nosuch" does not exist
pg_receivewal: error: disconnected
```

```console runnable
$ pg_receivewal -D wal3 -S nosuch --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?"
exit 1
```

A slot that does not exist is a different error from the same source, and
it comes with a second line saying the program was disconnected, because
the server closed the connection on the failed command.

Then the one that is a warning. A file in the target directory that is
named like a segment but is the wrong size is not an error.

```console runnable
$ ls wal4
000000010000000000000009
```

```console runnable
$ pg_receivewal -D wal4 -S rv1 --endpos=$E5 --no-loop 2>&1
pg_receivewal: warning: segment file "000000010000000000000009" has incorrect size 1, skipping
pg_receivewal: not renaming "000000010000000000000002.partial", segment is not complete
```

```console runnable
$ pg_receivewal -D wal4 -S rv1 --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ls wal4
000000010000000000000002.partial
000000010000000000000009
```

The status is zero, the program streamed normally, and the file it could
not understand is still there, untouched. That is deliberate, and it is
the behaviour to know about before writing a monitoring check: a
directory full of truncated segments from a crashed file system will be
reported one warning at a time and the program will carry on, so the
check has to read the warnings, not the status.

Finally, the server not being there at all.

```console runnable
$ pg_ctl -D p -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_receivewal -D wal -S rv1 --endpos=$E5 --no-loop 2>&1
pg_receivewal: error: connection to server on socket "/home/learner/lab/rv/.s.PGSQL.5907" failed: No such file or directory
	Is the server running locally and accepting connections on that socket?
```

```console runnable
$ pg_receivewal -D wal -S rv1 --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ pg_ctl -D p -l p.log start | tail -1
server started
```

```console runnable
$ pg_isready -h /home/learner/lab/rv -p 5907
/home/learner/lab/rv:5907 - accepting connections
```

With the no-loop option that is a status of one, which is what a one-shot
run should do. Without it, the program would print the same error and
then try again, for ever, which is what a daemon should do. That single
option is the difference between the two ways this program is used.

```console runnable
$ pg_receivewal --slot=rv1 --drop-slot -v
pg_receivewal: dropping replication slot "rv1"
```

```console runnable
$ psql -w -X -tAc "select count(*) from pg_replication_slots"
0
```

The slot is gone, and with it the server's promise to keep the log. A
drop is the right thing to do when an archive is being retired, and the
wrong thing to do by accident, since nothing warns that the log the slot
was holding is now free to be recycled.

## pg_verifybackup and what a manifest is

The second program answers a different question. Given a directory that
is supposed to be a base backup, is it still the backup the server made?

```console runnable
$ pg_verifybackup --help
pg_verifybackup verifies a backup against the backup manifest.

Usage:
  pg_verifybackup [OPTION]... BACKUPDIR

Options:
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

Report bugs to <pgsql-bugs@lists.postgresql.org>.
PostgreSQL home page: <https://www.postgresql.org/>
```

Nine options, and the one that is not an option is the one that matters
most: there is nothing here that names a server. The program never
connects to anything. Everything it needs is in the backup directory,
which is the whole reason the manifest exists.

```console runnable
$ pg_basebackup -D bk -X stream; echo "exit $?"
exit 0
```

```console runnable
$ ls bk | wc -l
24
```

```console runnable
$ ls bk | head -8
PG_VERSION
backup_label
backup_manifest
base
global
pg_commit_ts
pg_dynshmem
pg_hba.conf
```

The manifest is a file in the backup directory, beside the backup itself,
and it is ordinary JSON.

```console runnable
$ head -3 bk/backup_manifest | sed -E 's|("System-Identifier": )[0-9]+|\1<the identifier>|'
{ "PostgreSQL-Backup-Manifest-Version": 2,
"System-Identifier": <the identifier>,
"Files": [
```

```console runnable
$ python3 -c "import json; d = json.load(open('bk/backup_manifest')); print('top level', sorted(d)); print('version', d['PostgreSQL-Backup-Manifest-Version']); print('files over 900', len(d['Files']) > 900); print('per file', sorted(d['Files'][0])); print('algorithms', sorted(set(f['Checksum-Algorithm'] for f in d['Files']))); print('wal ranges', len(d['WAL-Ranges']), sorted(d['WAL-Ranges'][0])); print('checksum length', len(d['Manifest-Checksum']))"
top level ['Files', 'Manifest-Checksum', 'PostgreSQL-Backup-Manifest-Version', 'System-Identifier', 'WAL-Ranges']
version 2
files over 900 True
per file ['Checksum', 'Checksum-Algorithm', 'Last-Modified', 'Path', 'Size']
algorithms ['CRC32C']
wal ranges 1 ['End-LSN', 'Start-LSN', 'Timeline']
checksum length 64
```

That is the entire structure. A version, the system identifier of the
cluster the backup came from, one entry per file with its path and size
and modification time and a checksum, one entry per range of log the
backup needs, and a checksum over the whole manifest. The per-file
checksum algorithm here is CRC32C, which is cheap and catches the kind of
damage a storage layer causes; `pg_basebackup` can be told to use a
SHA variant instead if the manifest is also meant to resist somebody
editing the backup on purpose.

The last field is the one that makes the file trustworthy.

```console runnable
$ tail -1 bk/backup_manifest | sed -E 's|("Manifest-Checksum": ")[0-9a-f]+|\1<the checksum>|'
"Manifest-Checksum": "<the checksum>"}
```

Sixty-four hexadecimal characters, which is a SHA-256 of everything above
it. It means the manifest cannot be edited by hand to make a damaged
backup verify, and we will prove that below.

## A clean verify

```console runnable
$ pg_verifybackup bk
backup successfully verified
```

```console runnable
$ pg_verifybackup -q bk; echo "exit $?"
exit 0
```

One line on success, nothing at all with the quiet option, and a status of
zero. Like `pg_amcheck` in the lesson before this one, the useful signal
is the status, and the useful habit is to run it quietly from a script
and read only the status.

## The four kinds of difference

Everything the program can report is one of four differences between the
manifest and the directory. Each of them gets its own block, and each
block repairs the damage before the next one, so the readings do not
stack.

The first is a file whose contents changed.

```console runnable
$ cp bk/pg_hba.conf hba.orig; dd if=/dev/zero of=bk/pg_hba.conf bs=1 count=1 seek=0 conv=notrunc > /dev/null 2>&1; echo "one byte of pg_hba.conf zeroed"
one byte of pg_hba.conf zeroed
```

```console runnable
$ pg_verifybackup bk 2>&1
pg_verifybackup: error: checksum mismatch for file "pg_hba.conf"
```

```console runnable
$ pg_verifybackup bk > /dev/null 2>&1; echo "exit $?"
exit 1
```

The checksum in the manifest no longer matches the bytes on disk. This is
the one that catches silent damage, and it is the one that costs the most
to find, because it means reading every byte of every file in the backup.
There is an option that skips exactly that work.

```console runnable
$ pg_verifybackup -s bk; echo "exit $?"
backup successfully verified
exit 0
```

With checksums skipped the same damaged backup verifies successfully.
That is not a bug: the option exists so that a quick check of the shape
of a backup can be run in seconds on a backup of a terabyte. What it
means in practice is that a verification which skipped checksums has
proved that every file is present and the right size, and nothing else.

```console runnable
$ cp hba.orig bk/pg_hba.conf; pg_verifybackup bk
backup successfully verified
```

The second is a file whose size changed, which is caught without reading
any contents at all.

```console runnable
$ printf '' > bk/pg_hba.conf; pg_verifybackup bk 2>&1
pg_verifybackup: error: "pg_hba.conf" has size 0 on disk but size 5721 in the manifest
```

Both numbers are printed, which is more useful than it looks: a file that
is zero on disk and large in the manifest is a truncation, and a file
that is larger than the manifest says has had something appended to it.

The third is a file that is not there.

```console runnable
$ cp hba.orig bk/pg_hba.conf; mv bk/pg_hba.conf hba.moved; pg_verifybackup bk 2>&1
pg_verifybackup: error: "pg_hba.conf" is present in the manifest but not on disk
```

```console runnable
$ mv hba.moved bk/pg_hba.conf; pg_verifybackup bk
backup successfully verified
```

And the fourth is a file that is there and should not be.

```console runnable
$ printf 'hello\n' > bk/extra.txt; pg_verifybackup bk 2>&1
pg_verifybackup: error: "extra.txt" is present on disk but not in the manifest
```

That last one surprises people, because an extra file does not damage
anything. The program reports it because a base backup is supposed to be
exactly what the server wrote, and a file nobody can account for is
either a restore that was started and abandoned, or somebody's working
copy left in the backup directory, or a sign that two backups have been
written on top of each other. Any of those is worth knowing. When the
extra file is expected, there is an option to say so.

```console runnable
$ pg_verifybackup -i extra.txt bk; echo "exit $?"
backup successfully verified
exit 0
```

```console runnable
$ rm bk/extra.txt; pg_verifybackup bk
backup successfully verified
```

## Two differences at once, and stopping at the first

By default the program reports every difference it finds and then exits
with a status of one.

```console runnable
$ dd if=/dev/zero of=bk/pg_hba.conf bs=1 count=1 seek=0 conv=notrunc > /dev/null 2>&1; dd if=/dev/zero of=bk/pg_ident.conf bs=1 count=1 seek=0 conv=notrunc > /dev/null 2>&1; echo "two files damaged"
two files damaged
```

```console runnable
$ pg_verifybackup bk 2>&1 | sort
pg_verifybackup: error: checksum mismatch for file "pg_hba.conf"
pg_verifybackup: error: checksum mismatch for file "pg_ident.conf"
```

```console runnable
$ pg_verifybackup -e bk 2>&1 | wc -l
1
```

With the exit-on-error option it stops at the first one, which is the
right choice for a nightly check that only needs a yes or no, and the
wrong choice when somebody is standing in front of a damaged backup
trying to work out how much of it is damaged.

```console runnable
$ cp hba.orig bk/pg_hba.conf; cp p/pg_ident.conf bk/pg_ident.conf; pg_verifybackup bk
backup successfully verified
```

## The names the program ignores

Four kinds of file in a backup directory are deliberately not checked,
and knowing which four is the difference between trusting a clean result
and misreading one.

```console runnable
$ printf 'x' >> bk/postgresql.auto.conf; pg_verifybackup bk
backup successfully verified
```

```console runnable
$ printf '' > bk/standby.signal; printf 'x' > bk/pg_wal/junkfile; pg_verifybackup bk
backup successfully verified
```

The automatic configuration file, the two signal files that tell a
starting server it is a standby or is recovering, and anything at all
under the log directory, are all ignored. Every one of them is a file a
restore procedure is expected to write into the backup before starting
it, so checking them would make a prepared backup fail verification. The
ignore is by name, and the list is short, which is why the next one is
not on it.

```console runnable
$ printf 'x' > bk/pg_internal.init; pg_verifybackup bk 2>&1
pg_verifybackup: error: "pg_internal.init" is present on disk but not in the manifest
```

```console runnable
$ rm -f bk/standby.signal bk/pg_wal/junkfile bk/pg_internal.init; pg_verifybackup bk
backup successfully verified
```

A relation cache file is not on the list, even though the server writes
one and throws it away on every start, so an extra one in a backup
directory is reported like any other extra file.

## The log range, and the program behind it

The manifest's one range of log is checked too, and the way it is checked
is the detail worth remembering.

```console runnable
$ ls bk/pg_wal
000000010000000000000003
archive_status
summaries
```

```console runnable
$ S1=$(ls bk/pg_wal | grep -E '^[0-9A-F]{24}$' | head -1)
```

```console runnable
$ echo $S1
000000010000000000000003
```

```console runnable
$ mv bk/pg_wal/$S1 seg.keep; pg_verifybackup bk 2>&1
pg_waldump: error: could not find any WAL file
pg_verifybackup: error: WAL parsing failed for timeline 1
```

```console runnable
$ pg_verifybackup bk > /dev/null 2>&1; echo "exit $?"
exit 1
```

The error is printed by `pg_waldump`, which is the program from the
lesson before this one. `pg_verifybackup` does not parse the log itself:
it runs `pg_waldump` over the range the manifest asked for and reports a
failure if that program cannot read it. Which means the log check needs
`pg_waldump` to be installed and needs it to be a version that
understands the log it is given, and means the error text you will be
reading when a check fails is that program's error text, not this one's.

```console runnable
$ pg_verifybackup -n bk; echo "exit $?"
backup successfully verified
exit 0
```

```console runnable
$ mv seg.keep bk/pg_wal/$S1; pg_verifybackup bk
backup successfully verified
```

The option that skips the log check exists for two situations. One is a
tar-format backup, below, where the log cannot be read in place at all.
The other is a check of a backup whose log was archived separately and
has already been verified elsewhere.

## The manifest cannot be edited

The obvious way to make a damaged backup verify is to edit the manifest.
It does not work, and the reason is the checksum at the bottom.

```console runnable
$ cp bk/backup_manifest bm.orig; python3 -c 'd = open("bk/backup_manifest").read(); open("bk/backup_manifest", "w").write(d.replace("CRC32C", "NONE", 1))'; echo "one algorithm name changed"
one algorithm name changed
```

```console runnable
$ pg_verifybackup bk 2>&1
pg_verifybackup: error: manifest checksum mismatch
```

```console runnable
$ pg_verifybackup bk > /dev/null 2>&1; echo "exit $?"
exit 1
```

One word changed anywhere in the file, and the program refuses before it
looks at a single backup file. There is no option that skips this check.
That is the right design for the file a verification depends on, and it
is also the reason a manifest cannot be regenerated after the fact: the
manifest is produced by the server while it is making the backup, and
nothing else can make one.

```console runnable
$ cp bm.orig bk/backup_manifest; pg_verifybackup bk
backup successfully verified
```

The manifest can be kept somewhere else, though, which is a different
thing from editing it.

```console runnable
$ cp bk/backup_manifest elsewhere/m.json; mv bk/backup_manifest bm.moved; pg_verifybackup bk 2>&1
pg_verifybackup: error: could not open file "bk/backup_manifest": No such file or directory
```

```console runnable
$ pg_verifybackup -m elsewhere/m.json bk; echo "exit $?"
backup successfully verified
exit 0
```

```console runnable
$ mv bm.moved bk/backup_manifest; pg_verifybackup bk
backup successfully verified
```

A backup with no manifest cannot be verified at all, and the error says
so plainly. Pointing the program at a copy kept elsewhere works, which is
what to do when the backups themselves are on cheap storage and the
manifests are kept somewhere safer.

## The two programs together

This is the block the lesson exists for. A base backup can be taken
without any log at all, which is faster and smaller and is what you do
when the log is already being archived somewhere. Such a backup cannot be
verified on its own, and the archive the first program wrote is what
makes it verifiable.

We start the receiver first, because the archive has to contain the log
from before the backup began.

```console runnable
$ pg_receivewal --slot=rv2 --create-slot -v
pg_receivewal: creating replication slot "rv2"
```

```console runnable
$ E6=$(psql -w -X -tAc "select ('0/0'::pg_lsn + (floor((pg_current_wal_insert_lsn() - '0/0') / 16777216) + 1) * 16777216 + 1000)")
```

```console runnable
$ pg_receivewal -D arch -S rv2 --endpos=$E6 --no-loop > r2.log 2>&1 < /dev/null &
```

```console runnable
$ timeout 60 sh -c 'until [ "$(psql -w -X -tAc "select count(*) from pg_stat_replication")" = "1" ]; do sleep 1; done'
```

```console runnable
$ pg_basebackup -D bk2 -X none 2>&1
NOTICE:  WAL archiving is not enabled; you must ensure that all required WAL segments are copied through other means to complete the backup
```

The notice is the server telling us that nothing is archiving, which is
true, and that we are on our own for the log. The backup directory's log
directory is empty.

```console runnable
$ ls bk2/pg_wal
archive_status
summaries
```

```console runnable
$ pg_verifybackup bk2 2>&1
pg_waldump: error: could not find any WAL file
pg_verifybackup: error: WAL parsing failed for timeline 1
```

```console runnable
$ pg_verifybackup bk2 > /dev/null 2>&1; echo "exit $?"
exit 1
```

That is the same failure as the moved segment above, and for the same
reason: the manifest names a range of log and there is no log to read.
This backup is not damaged. It is incomplete by design, and no amount of
checking inside the directory can finish it.

Now we push the server past the end position so the receiver finishes and
exits, and look at what it left.

```console runnable
$ psql -w -X -q -tAc "select pg_switch_wal()" > /dev/null; psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(601, 800) i"
```

```console runnable
$ timeout 120 sh -c 'while pgrep -x pg_receivewal > /dev/null; do sleep 1; done'
```

```console runnable
$ ls arch
000000010000000000000004
000000010000000000000005.partial
```

One complete segment and one partial. The complete one is the segment
that covers the backup. The partial one is the segment the server is
still writing, and the program that is going to read this archive will
not touch a file with that suffix, so it has to be renamed first.

```console runnable
$ mkdir -p ready; for A1 in arch/*; do cp "$A1" "ready/$(basename $A1 .partial)"; done; ls ready
000000010000000000000004
000000010000000000000005
```

```console runnable
$ pg_verifybackup -w ready bk2; echo "exit $?"
backup successfully verified
exit 0
```

That is the whole point. The backup that could not be verified a moment
ago verifies successfully, because the option pointed the log check at a
directory where the log it needs actually is. The option takes a
directory, not a file, and it replaces the backup's own log directory for
the purpose of the check and nothing else.

Two things in that sequence are worth saying out loud. The receiver had
to be running before the backup started, because a backup needs the log
from its own start position and an archive that began later does not have
it. And the partial file had to be renamed, because the renaming is
exactly the promise that a segment is complete, and nothing downstream
will take a file that has not made that promise.

## A tar backup

A backup can be written as one archive per tablespace instead of a
directory tree, and the verification of such a backup is a different
piece of code with one visible restriction.

```console runnable
$ pg_basebackup -D bkt -F t -X fetch 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ ls bkt
backup_manifest
base.tar
```

```console runnable
$ pg_verifybackup -F t bkt 2>&1
pg_verifybackup: error: pg_waldump cannot read tar files
pg_verifybackup: hint: You must use -n/--no-parse-wal when verifying a tar-format backup.
```

```console runnable
$ pg_verifybackup -F t bkt > /dev/null 2>&1; echo "exit $?"
exit 1
```

The hint says what to do, and it is the one case where skipping the log
check is not a choice about cost. The log cannot be read inside a tar
archive, full stop.

```console runnable
$ pg_verifybackup -F t -n bkt; echo "exit $?"
backup successfully verified
exit 0
```

What is checked is every member of the archive against the manifest,
which is more than it sounds like. Appending to the archive file is not
detected, because a tar reader stops at the end of the last member it
understands. Changing a byte inside it is.

```console runnable
$ cp bkt/base.tar tar.orig; dd if=/dev/zero of=bkt/base.tar bs=1 count=1 seek=2048 conv=notrunc > /dev/null 2>&1; echo "one byte inside the archive zeroed"
one byte inside the archive zeroed
```

```console runnable
$ pg_verifybackup -F t -n bkt 2>&1
pg_verifybackup: error: checksum mismatch for file "pg_hba.conf" in archive "base.tar"
```

```console runnable
$ cp tar.orig bkt/base.tar; pg_verifybackup -F t -n bkt
backup successfully verified
```

The error names both the file and the archive it is in, which is the only
difference in the message between the two formats.

## What pg_verifybackup refuses

```console runnable
$ pg_verifybackup --nosuch bk 2>&1
pg_verifybackup: unrecognized option '--nosuch'
pg_verifybackup: hint: Try "pg_verifybackup --help" for more information.
```

```console runnable
$ pg_verifybackup --nosuch bk > /dev/null 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ pg_verifybackup /home/learner 2>&1
pg_verifybackup: error: could not open file "/home/learner/backup_manifest": No such file or directory
```

```console runnable
$ pg_verifybackup /home/learner > /dev/null 2>&1; echo "exit $?"
exit 1
```

A directory with no manifest is the commonest one, and the message is
good: it names the file it looked for, so the answer to what went wrong
is in the error.

```console runnable
$ pg_verifybackup 2>&1
pg_verifybackup: error: no backup directory specified
pg_verifybackup: hint: Try "pg_verifybackup --help" for more information.
```

```console runnable
$ pg_verifybackup > /dev/null 2>&1; echo "exit $?"
exit 1
```

## The same job in MySQL

The two halves of this lesson land in very different places in MySQL. The
streaming half has a direct equivalent that is more capable than
`pg_receivewal` in one way and less in another. The verification half has
no equivalent at all in what ships.

```console runnable
$ ls /usr/bin | grep -E "^mysql" | paste -sd ' ' -
mysql mysql_config_editor mysql_migrate_keyring mysql_secure_installation mysql_tzinfo_to_sql mysqladmin mysqlanalyze mysqlbinlog mysqlcheck mysqld_multi mysqld_safe mysqldump mysqldumpslow mysqlimport mysqloptimize mysqlrepair mysqlshow mysqlslap
```

The program is `mysqlbinlog`, which was the log reader in the module on
[[logical-decoding]]. The same program has a mode in which it connects to
a server as a replica and writes the binary log files as they arrive,
which is what `pg_receivewal` does.

```console runnable
$ mysql -u root -S my/s.sock -NB -e "show binary logs" | awk '{print $1, $3}'
binlog.000001 No
```

```console runnable
$ cd my/arch
```

```console runnable
$ MYSQL_PWD=labpass mysqlbinlog -R --host=127.0.0.1 --port=3307 --user=labrepl --get-server-public-key --raw --to-last-log binlog.000001; echo "exit $?"
exit 0
```

```console runnable
$ ls
binlog.000001
```

Two options make the difference. One says to read from a server rather
than from a file, and the other says to write the raw files instead of
printing SQL. The result is a copy of the server's binary log files in
the current directory, with the same names the server uses.

```console runnable
$ cd /home/learner/lab/rv
```

Those four bytes are the binary log's magic number, which is how a file
is recognised as one. The copy is byte for byte what the server has,
which means every tool that reads a binary log reads this copy too.

```console runnable
$ head -c 4 my/arch/binlog.000001 | od -An -t x1 | tr -s ' '
 fe 62 69 6e
```

```console runnable
$ mysqlbinlog --no-defaults my/arch/binlog.000001 | grep -c Table_map
1
```

That is the one capability `pg_receivewal` does not have, and it is a
real advantage. Because the streamed file is in the same format the
program already reads, the archive can be inspected without a server, and
the rows inside it can be printed as SQL at any time. A PostgreSQL log
archive is not readable that way by anything except `pg_waldump`.

The thing it does not have is a slot. The server is free to purge a
binary log file the moment it has rotated, whether or not any client has
copied it.

```console runnable
$ mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 select 2, md5('2')"; mysql -u root -S my/s.sock -NB -e "flush binary logs"; echo "a row and a rotation"
a row and a rotation
```

```console runnable
$ mysql -u root -S my/s.sock -NB -e "show binary logs" | awk '{print $1, $3}'
binlog.000001 No
binlog.000002 No
```

```console runnable
$ O1=$(mysql -u root -S my/s.sock -NB -e "show binary logs" | tail -1 | awk '{print $1}')
```

```console runnable
$ mysql -u root -S my/s.sock -NB -e "purge binary logs to '$O1'"; echo "exit $?"
exit 0
```

```console runnable
$ mysql -u root -S my/s.sock -NB -e "show binary logs" | wc -l
1
```

```console runnable
$ ls my/arch
binlog.000001
```

The server now has one binary log file and our archive still has the
other, which is the good case. The bad case is the same command run
before the copy finished, and there is nothing in the server that would
have stopped it. What the server has instead of a slot is an expiry
setting, which is a time, not a promise to any particular client.

```console runnable
$ mysql -u root -S my/s.sock -NB -e "select @@binlog_expire_logs_seconds"
2592000
```

Thirty days by default, which is generous, and still a time rather than a
guarantee. The lesson is that a MySQL log archive is a race the archive
usually wins, while a PostgreSQL log archive with a slot is not a race at
all.

For the verification half there is nothing.

```console runnable
$ ls /usr/lib/mysql/plugin | grep -E "clone|backup"
component_mysqlbackup.so
mysql_clone.so
```

Two plugin files, one of which is the clone plugin and one of which is
the enterprise backup component, and neither of them verifies a backup
directory against a manifest of checksums, because the community server
does not write one. A backup taken with the clone plugin can be started
and will complain if it is broken; a backup taken by copying files can be
checked for page checksums with the program from the lesson before this
one, one file at a time. There is no single command that answers whether
a backup directory is still what the server wrote.

## The same job in SQLite

A SQLite database is one file, so the backup is a copy of that file, and
the only question is how to take the copy while a connection is writing.

```console runnable
$ sqlite3 s.db ".backup out.db"; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%s %n' s.db out.db
8192 s.db
8192 out.db
```

```console runnable
$ sqlite3 out.db "pragma integrity_check"
ok
```

The dot command uses the library's own backup interface, which copies the
database page by page while holding a read lock, and restarts if a writer
changes a page under it. That is the safe way to copy a live database,
and it is what the equivalent of this whole lesson comes down to.

```console runnable
$ sqlite3 s.db "vacuum into 'out2.db'"; stat -c '%s %n' out2.db
8192 out2.db
```

The other form writes a new database that is the same content with the
free space removed, which is a backup and a compaction in one statement.

Verification is the two pragmas from the lesson before this one, and the
interesting part is which damage they see. Three flipped bytes in three
places, and three different answers.

```console runnable
$ cp s.db c.db; python3 -c 'd = bytearray(open("c.db", "rb").read()); d[4096] = d[4096] ^ 255; open("c.db", "wb").write(bytes(d))'; sqlite3 c.db "pragma integrity_check" 2>&1 | head -2
Error: stepping, database disk image is malformed (11)
*** in database main ***
```

```console runnable
$ sqlite3 c.db "select count(*) from t" 2>&1
Error: stepping, database disk image is malformed (11)
```

A byte at the start of a page is part of the page header, and corrupting
it makes the page unreadable, so both the check and an ordinary query
fail.

```console runnable
$ cp s.db c.db; python3 -c 'd = bytearray(open("c.db", "rb").read()); d[4101] = d[4101] ^ 255; open("c.db", "wb").write(bytes(d))'; sqlite3 c.db "pragma integrity_check"
*** in database main ***
Tree 2 page 2: free space corruption
```

```console runnable
$ sqlite3 c.db "select count(*) from t"
200
```

A byte a little further in lands in the page's own bookkeeping, and the
check reports it precisely, naming the tree and the page, while the query
still returns every row. That is the useful case: the file is damaged, the
damage has not reached any data yet, and there is time to copy the rows
out.

```console runnable
$ cp s.db c.db; python3 -c 'd = bytearray(open("c.db", "rb").read()); d[5000] = d[5000] ^ 255; open("c.db", "wb").write(bytes(d))'; sqlite3 c.db "pragma integrity_check"
ok
```

```console runnable
$ sqlite3 c.db "select count(*) from t"
200
```

And a byte in the middle of a page that happens to be unused space is not
noticed by anything, because there is no checksum anywhere in a SQLite
file to notice it with. That is the same conclusion the previous lesson
reached from the other direction, and it is why the integrity pragma is a
structural check and not a verification.

## What to remember

`pg_receivewal` streams the write-ahead log into a directory as the
server writes it, preallocating each segment to its full sixteen
megabytes and naming it with a partial suffix until the last byte of that
segment has arrived.

A file without the partial suffix is the program's promise that the
segment is complete, and nothing downstream will read a partial file, so
an archive handed to anything else needs its partial file renamed first.

A replication slot is what makes the archive reliable rather than
best-effort, because it is the server's promise to keep every segment
after the slot's restart position until the archive has it.

Without the synchronous option the restart position only advances at
segment boundaries, so the slot normally lags by less than one segment;
with it the position advances with every batch and the program flushes
each batch to disk.

A segment-sized file in the target directory that is the wrong size
produces a warning and is skipped, and the program exits zero, so a
monitoring check has to read the warnings rather than the status.

A backup manifest is JSON written by the server during the backup, with
one entry per file and one range of log, and a SHA-256 over the whole
file that makes it impossible to edit a manifest to make a damaged backup
verify.

`pg_verifybackup` reports four kinds of difference, which are a changed
checksum, a changed size, a file in the manifest that is missing, and a
file on disk that the manifest does not mention.

Skipping checksums turns the verification into a check of names and
sizes, which is seconds instead of hours and proves much less.

The log range is checked by running `pg_waldump`, so the errors you read
when that check fails are that program's errors, and a tar-format backup
cannot have its log checked at all.

A backup taken without its log cannot be verified until a log archive is
pointed at with the wal-directory option, which is where the two
programs in this lesson meet.

In MySQL the streaming half is `mysqlbinlog` in its remote raw mode,
which produces files the same program can read later but has no slot to
stop the server purging them, and the verification half has no
equivalent at all.

In SQLite the backup is the backup dot command or a vacuum into a new
file, and the verification is the integrity pragma, which finds
structural damage precisely and cannot find a flipped byte in unused
space because there is no checksum to find it with.
```quiz
id: rv-q1
question: pg_receivewal has been streaming into an empty directory for a few seconds. What is in that directory?
options:
  - text: One file of sixteen megabytes whose name ends in the partial suffix
    correct: true
    explain: The program creates the segment file at its full size before it writes anything into it, so the file system has already found the space and a later write cannot fail for want of it. The suffix stays on the name until the last byte of that segment has arrived, so a few seconds of streaming leaves one preallocated file with the suffix still on it.
  - text: One file as large as the log that has arrived so far, growing as it streams
    why: That is what a compressed stream produces, because a compressed file cannot be preallocated. An uncompressed segment is written at its full size first and then filled in place.
  - text: Nothing yet, because the program only writes a file once a segment is complete
    why: The file is created immediately. The rename is what waits for the segment to be complete, not the writing.
  - text: One file of sixteen megabytes with no suffix, since the name is fixed when the file is created
    why: The name without a suffix is the program's promise that the segment is complete. A file that is still being filled always carries the suffix.
```

```quiz
id: rv-q2
question: A recovery is handed a directory that pg_receivewal wrote. The last file in it is named like a segment with the partial suffix on the end. What happens to that file?
options:
  - text: Nothing reads it, so the log it contains is not replayed
    correct: true
    explain: The suffix exists precisely so that a half-received segment does not look like a segment. Nothing in PostgreSQL will read a file with it, so the records inside the partial file are invisible to a recovery until somebody renames the file, which is a decision a person makes and not something a program does for them.
  - text: It is replayed up to the last valid record, since the server stops at the first bad one anyway
    why: That is what happens to the segment a running server is writing, inside its own log directory. A file carrying the partial suffix is not opened at all.
  - text: The recovery refuses to start, because the directory contains a file it cannot understand
    why: An unknown name in the directory is ignored, not fatal.
  - text: It is renamed automatically when the recovery reaches it
    why: Nothing renames it for you. The rename is the promise that the segment is complete, and only the program that received it, or a person, can make that promise.
```

```quiz
id: rv-q3
question: pg_receivewal is streaming with a slot and without the synchronous option. The server has written half a segment since the last boundary. Where is the slot's restart position?
options:
  - text: At the last segment boundary, with an offset of zero into its segment
    correct: true
    explain: Without the synchronous option the program acknowledges a position to the server only when it has finished a segment, so between boundaries the slot sits at the last one. The consequence is that the server keeps one more segment than the archive strictly needs, which costs a segment of disk and saves a great many acknowledgement round trips.
  - text: At the last byte the program has written to disk
    why: That is what the synchronous option produces. Without it the acknowledgement waits for a segment boundary.
  - text: At the last byte the server has written, since the slot tracks the server
    why: A slot's restart position is what the client has acknowledged, not what the server has produced. If it tracked the server it would guarantee nothing.
  - text: There is no restart position until the stream ends
    why: A slot gets a restart position as soon as the first acknowledgement arrives. It is null only on a slot that has never been streamed from.
```

```quiz
id: rv-q4
question: A pg_receivewal target directory contains a file named like a segment that is only a few bytes long, left behind by a crashed file system. What does the program do?
options:
  - text: Prints a warning naming the file and its size, skips it, streams normally and exits zero
    correct: true
    explain: The program will not guess at a file it cannot understand and will not stop because of one, so the file is left untouched and the stream carries on. The practical consequence is that a monitoring check around this program has to read its warnings, because a directory full of truncated segments produces one warning each and a status of zero every time.
  - text: Deletes the file and recreates it at the full size
    why: The program never removes a file from the target directory. A file it cannot account for is left exactly as it found it.
  - text: Exits with a status of one, since a malformed segment makes the archive unusable
    why: The status is zero. That is the whole trap in this behaviour.
  - text: Renames the file with the partial suffix and continues filling it
    why: Nothing adopts a stray file. The program creates its own segment and leaves the other one alone.
```

```quiz
id: rv-q5
question: A backup manifest is edited by hand to change one checksum so that a damaged backup will verify. What does pg_verifybackup say?
options:
  - text: Manifest checksum mismatch, before it looks at any backup file
    correct: true
    explain: The last field of the manifest is a SHA-256 over everything above it, so any change anywhere in the file is caught by that one comparison. There is no option that skips the check, which is the right design for the file an entire verification depends on, and it is also why a manifest cannot be regenerated after the fact.
  - text: Backup successfully verified, because the edited checksum now matches the file
    why: The per-file checksum would match, but the manifest's own checksum would not, and that is tested first.
  - text: A checksum mismatch for the file whose entry was edited
    why: The program never gets as far as reading that file. It rejects the manifest itself.
  - text: Nothing, since the manifest is only used to list the files that should exist
    why: The manifest carries a size and a checksum per file as well as the path, and its own checksum over all of it.
```

```quiz
id: rv-q6
question: pg_verifybackup is run with the option that skips checksum verification, and reports that the backup verified successfully. What has been proved?
options:
  - text: That every file in the manifest is present at the right size and no file on disk is unaccounted for
    correct: true
    explain: Skipping checksums removes the only part of the verification that reads file contents, so what is left is the names and the sizes, plus the log range check. That is seconds instead of hours on a large backup, and it catches a truncation or a missing file, and it cannot catch a single flipped byte anywhere in the backup.
  - text: That the backup is byte for byte what the server wrote
    why: That is what the checksums prove, and they are exactly what was skipped.
  - text: Nothing at all, since the option turns the program into a no-op
    why: The presence, size and extra-file checks all still run, and so does the log range check.
  - text: That the manifest matches the backup but the log may be missing
    why: The log range is still checked unless the no-parse-wal option is also given.
```

```quiz
id: rv-q7
question: A base backup is taken with the option that includes no log at all. pg_verifybackup is run on the directory. What happens?
options:
  - text: It fails, because the manifest names a range of log and there is no log in the backup to read
    correct: true
    explain: The failure is not damage. A manifest always records the range of log the backup needs, and a backup taken without the log cannot satisfy that on its own. The fix is one of two options, either pointing the wal-directory option at an archive that holds the range, or skipping the log check entirely because it was verified elsewhere.
  - text: It verifies successfully, since the backup has no log files to check
    why: The absence of the files is the failure. The manifest still asks for the range.
  - text: It fails with a checksum mismatch on the manifest
    why: The manifest is intact. The failure is the log check.
  - text: It warns about the missing log and exits zero
    why: It is an error with a status of one, not a warning.
```

```quiz
id: rv-q8
question: pg_verifybackup is run on a backup whose log range cannot be read, and the error text names a program nobody typed. Which program, and why?
options:
  - text: pg_waldump, because pg_verifybackup runs it to check the log range rather than parsing the log itself
    correct: true
    explain: The log check is delegated, which has two consequences worth knowing. It needs pg_waldump to be installed and to be a version that understands the log it is given, and the error text you will be reading when a log check fails is that program's error text and not this one's.
  - text: pg_basebackup, because the manifest records which program wrote the backup
    why: The manifest records no such thing, and the backup program is not run during a verification.
  - text: pg_receivewal, because the log range is checked by streaming it again
    why: Nothing connects to a server during a verification. The check is entirely local.
  - text: postgres, because only the server can parse a log record
    why: The log is parsed by a client program, which is the whole point of pg_waldump existing.
```

```quiz
id: rv-q9
question: mysqlbinlog is copying a server's binary log files as they are written, in the mode that is the nearest thing to pg_receivewal. What does that client not get that a PostgreSQL archive with a slot does?
options:
  - text: Any promise from the server that a log file will survive until the client has copied it
    correct: true
    explain: There is no slot. The server will purge a rotated binary log file whenever it is told to or whenever the expiry time has passed, and nothing checks whether a connected client has the file yet. The nearest thing is an expiry setting measured in time, which is thirty days by default, and a time is not a promise to any particular client.
  - text: The ability to read the archived files later without a server
    why: That is the one thing this program has and pg_receivewal does not, since the files it writes are in the format the same program reads.
  - text: Files in the same format the server uses
    why: The raw mode writes the files byte for byte, magic number and all.
  - text: Compression of the archived files
    why: Neither program's archive is compressed by default, and compression is not the difference that matters here.
```
```task
id: rv-stream
title: A stream, a slot and a segment that completes
folder: /home/learner/lab/rv-stream
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rv-stream
  rm -f /home/learner/lab/rv-stream/stream.txt /home/learner/lab/rv-stream/slot.txt /home/learner/lab/rv-stream/segment.txt /home/learner/lab/rv-stream/refusals.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6093 whose socket lives in the task folder, with autovacuum off and an empty log prefix and nothing that would make a checkpoint happen behind your back, holding a table of a hundred rows, and checkpoint it. Make four empty directories beside it to receive into.

  Then produce four files:

  1. `stream.txt` -- the verbose output of one stream that stops at a position you read from the server, with every position masked, then the size and the name of the one file it left behind
  2. `slot.txt` -- the line the program prints when it creates a slot, then the slot's type and whether it is active and whether its restart position is null, then the offset into its segment and whether it is caught up after a stream without the synchronous option, then whether it is caught up and whether the position is inside a segment after a stream with it, then the line the program prints when it drops the slot, then the number of slots left
  3. `segment.txt` -- the application name and state and synchronisation state the server reports for a running receiver, then the sizes and names of the two files in the directory once the current segment has been ended from the server side, then the number of lines in the receiver's own output saying a segment was finished, then for the uncompressed partial file and for a compressed one whether each is a whole segment or smaller than one
  4. `refusals.txt` -- four refusals with the exit status of each behind the word exit, which are no target directory, a directory that does not exist, a slot that already exists and a slot that does not, then the warning a segment-sized file of the wrong size produces together with the exit status of that run
hints:
  - 'The program is built to run for ever, so the two options that make it finishable are an end position read from the server and the one that stops it reconnecting.'
  - 'Without the synchronous option the slot only advances at segment boundaries, so the offset into its segment is the reading that tells the two cases apart.'
  - 'A stream will only rename a segment if it crosses a boundary, so aim the end position a little way into the next segment and end the current one from the server while the program is running in the background.'
  - 'The verbose output goes to the error stream rather than the output stream, so a redirection that keeps only the output stream keeps nothing.'
solution: |
  cd /home/learner/lab/rv-stream
  rm -f stream.txt slot.txt segment.txt refusals.txt p.log r.log
  rm -rf w1 w2 w3 w4
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop > /dev/null 2>&1; fi
  rm -rf p
  mkdir -p w1 w2 w3 w4
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6093" "unix_socket_directories = '/home/learner/lab/rv-stream'" "listen_addresses = ''" "log_line_prefix = ''" "checkpoint_timeout = 1h" "max_wal_size = 4GB" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/rv-stream
  export PGPORT=6093
  export PGDATABASE=postgres
  psql -w -X -q -c "create table t1 (a int, b text)"
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 100) i"
  psql -w -X -q -c "checkpoint"
  E1=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
  pg_receivewal -D w1 --endpos=$E1 --no-loop -v 2>&1 | sed -E 's|0/[0-9A-F]+|<a position>|' >> stream.txt
  ls -l w1 | awk 'NR > 1 {print $5, $9}' >> stream.txt
  pg_receivewal --slot=q1 --create-slot -v >> slot.txt 2>&1
  psql -w -X -tAc "select slot_type, active, restart_lsn is null as no_restart from pg_replication_slots" >> slot.txt
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(101, 200) i"
  E2=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
  pg_receivewal -D w1 -S q1 --endpos=$E2 --no-loop > /dev/null 2>&1
  psql -w -X -tAc "select (pg_walfile_name_offset(restart_lsn)).file_offset as restart_offset, restart_lsn = '$E2' as caught_up from pg_replication_slots" >> slot.txt
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(201, 300) i"
  E3=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
  pg_receivewal -D w1 -S q1 --endpos=$E3 --no-loop --synchronous > /dev/null 2>&1
  psql -w -X -tAc "select restart_lsn = '$E3' as caught_up, (pg_walfile_name_offset(restart_lsn)).file_offset > 0 as inside_a_segment from pg_replication_slots" >> slot.txt
  E4=$(psql -w -X -tAc "select ('0/0'::pg_lsn + (floor((pg_current_wal_insert_lsn() - '0/0') / 16777216) + 1) * 16777216 + 1000)")
  pg_receivewal -D w2 -S q1 --endpos=$E4 --no-loop -v > r.log 2>&1 < /dev/null &
  timeout 60 sh -c 'until [ "$(psql -w -X -tAc "select state from pg_stat_replication")" = "streaming" ]; do sleep 1; done'
  psql -w -X -tAc "select application_name, state, sync_state from pg_stat_replication" >> segment.txt
  psql -w -X -q -tAc "select pg_switch_wal()" > /dev/null
  timeout 60 sh -c 'until [ "$(ls /home/learner/lab/rv-stream/w2 | wc -l)" = "2" ]; do sleep 1; done'
  ls -l w2 | awk 'NR > 1 {print $5, $9}' >> segment.txt
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(301, 500) i"
  timeout 120 sh -c 'while pgrep -x pg_receivewal > /dev/null; do sleep 1; done'
  grep -c "finished segment" r.log >> segment.txt
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(501, 600) i"
  E5=$(psql -w -X -tAc "select pg_current_wal_insert_lsn()")
  pg_receivewal -D w3 -S q1 --endpos=$E5 --no-loop --compress=gzip:1 > /dev/null 2>&1
  stat -c '%s %n' w1/*.partial w3/* | awk '{print $2, ($1 < 16777216 ? "smaller than a whole segment" : "a whole segment")}' >> segment.txt
  pg_receivewal --endpos=$E5 --no-loop >> refusals.txt 2>&1
  pg_receivewal --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  pg_receivewal -D nosuchdir --endpos=$E5 --no-loop >> refusals.txt 2>&1
  pg_receivewal -D nosuchdir --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  pg_receivewal --slot=q1 --create-slot >> refusals.txt 2>&1
  pg_receivewal --slot=q1 --create-slot > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  pg_receivewal -D w3 -S nosuch --endpos=$E5 --no-loop >> refusals.txt 2>&1
  pg_receivewal -D w3 -S nosuch --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  printf 'x' > w4/000000010000000000000009
  pg_receivewal -D w4 -S q1 --endpos=$E5 --no-loop >> refusals.txt 2>&1
  pg_receivewal -D w4 -S q1 --endpos=$E5 --no-loop > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  pg_receivewal --slot=q1 --drop-slot -v >> slot.txt 2>&1
  psql -w -X -tAc "select count(*) from pg_replication_slots" >> slot.txt
checks:
  - name: "One stream and its partial file"
    run: cd /home/learner/lab/rv-stream && test -s stream.txt && cat stream.txt
    expect: |
      pg_receivewal: starting log streaming at <a position> (timeline 1)
      pg_receivewal: stopped log streaming at <a position> (timeline 1)
      pg_receivewal: not renaming "000000010000000000000001.partial", segment is not complete
      pg_receivewal: stopped log streaming at <a position> (timeline 1)
      16777216 000000010000000000000001.partial
  - name: "A slot and what it promises"
    run: cd /home/learner/lab/rv-stream && test -s slot.txt && cat slot.txt
    expect: |
      pg_receivewal: creating replication slot "q1"
      physical|f|t
      0|f
      t|t
      pg_receivewal: dropping replication slot "q1"
      0
  - name: "A segment that completes"
    run: cd /home/learner/lab/rv-stream && test -s segment.txt && cat segment.txt
    expect: |
      pg_receivewal|streaming|async
      16777216 000000010000000000000001
      16777216 000000010000000000000002.partial
      1
      w1/000000010000000000000001.partial a whole segment
      w3/000000010000000000000002.gz.partial smaller than a whole segment
  - name: "Four refusals and one warning"
    run: cd /home/learner/lab/rv-stream && test -s refusals.txt && cat refusals.txt
    expect: |
      pg_receivewal: error: no target directory specified
      pg_receivewal: hint: Try "pg_receivewal --help" for more information.
      exit 1
      pg_receivewal: error: could not open directory "nosuchdir": No such file or directory
      exit 1
      pg_receivewal: error: could not send replication command "CREATE_REPLICATION_SLOT "q1" PHYSICAL": ERROR:  replication slot "q1" already exists
      exit 1
      pg_receivewal: error: could not send replication command "START_REPLICATION": ERROR:  replication slot "nosuch" does not exist
      pg_receivewal: error: disconnected
      exit 1
      pg_receivewal: warning: segment file "000000010000000000000009" has incorrect size 1, skipping
      pg_receivewal: not renaming "000000010000000000000002.partial", segment is not complete
      exit 0
```
```task
id: rv-verify
title: A manifest and the four kinds of difference
folder: /home/learner/lab/rv-verify
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rv-verify
  rm -f /home/learner/lab/rv-verify/manifest.txt /home/learner/lab/rv-verify/damage.txt /home/learner/lab/rv-verify/ignored.txt /home/learner/lab/rv-verify/refusals.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6094 whose socket lives in the task folder, with autovacuum off and an empty log prefix, holding a table of a hundred rows, and take a plain base backup of it with its log streamed into it.

  Then produce four files:

  1. `manifest.txt` -- the manifest's top level keys, its version, the keys of one file entry, the set of checksum algorithms it uses, the number of log ranges and the keys of one of them, and the length of the manifest's own checksum, then the line a clean verification prints, then the exit status of a quiet one behind the word exit
  2. `damage.txt` -- the error a changed byte produces and its exit status behind the word exit, then what a run that skips checksums says about the same damage, then the error a truncated file produces, then the error a file that has been moved away produces, then the error an extra file produces, then what a run told to ignore that name says, then the two errors two damaged files produce sorted, then the number of lines the exit-on-error form prints, then the line a clean run prints once everything is repaired
  3. `ignored.txt` -- the line a verification prints when the automatic configuration file and a signal file and a file under the log directory have all been changed, then the error a relation cache file produces, then the line once all of those are removed, then the two errors a missing log segment produces together with the exit status behind the word exit, then what the form that does not parse the log says, then the line once the segment is back
  4. `refusals.txt` -- the error one word changed in the manifest produces and its exit status behind the word exit, then the error a backup with no manifest produces, then what happens when a copy of the manifest kept elsewhere is named, then an option the program does not know and no backup directory at all, each with its exit status behind the word exit
hints:
  - 'The manifest is ordinary JSON, so one short Python line can print its shape without any guessing about which fields exist.'
  - 'Each kind of difference has to be repaired before the next one is produced, or the readings stack and the file stops being comparable.'
  - 'Four kinds of file in a backup directory are deliberately not checked, and the one that looks like it should be on that list is not.'
  - 'The log range is checked by a different program altogether, so the error text when that check fails is that program name and not this one.'
solution: |
  cd /home/learner/lab/rv-verify
  rm -f manifest.txt damage.txt ignored.txt refusals.txt p.log hba.orig bm.orig seg.keep
  rm -rf bk elsewhere
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop > /dev/null 2>&1; fi
  rm -rf p
  mkdir -p elsewhere
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6094" "unix_socket_directories = '/home/learner/lab/rv-verify'" "listen_addresses = ''" "log_line_prefix = ''" "checkpoint_timeout = 1h" "max_wal_size = 4GB" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/rv-verify
  export PGPORT=6094
  export PGDATABASE=postgres
  psql -w -X -q -c "create table t1 (a int, b text)"
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 100) i"
  pg_basebackup -D bk -X stream
  python3 -c "import json; d = json.load(open('bk/backup_manifest')); print('top level', sorted(d)); print('version', d['PostgreSQL-Backup-Manifest-Version']); print('per file', sorted(d['Files'][0])); print('algorithms', sorted(set(f['Checksum-Algorithm'] for f in d['Files']))); print('wal ranges', len(d['WAL-Ranges']), sorted(d['WAL-Ranges'][0])); print('checksum length', len(d['Manifest-Checksum']))" >> manifest.txt
  pg_verifybackup bk >> manifest.txt
  pg_verifybackup -q bk > /dev/null 2>&1; echo "exit $?" >> manifest.txt
  cp bk/pg_hba.conf hba.orig
  dd if=/dev/zero of=bk/pg_hba.conf bs=1 count=1 seek=0 conv=notrunc > /dev/null 2>&1
  pg_verifybackup bk >> damage.txt 2>&1
  pg_verifybackup bk > /dev/null 2>&1; echo "exit $?" >> damage.txt
  pg_verifybackup -s bk >> damage.txt 2>&1
  printf '' > bk/pg_hba.conf
  pg_verifybackup bk >> damage.txt 2>&1
  cp hba.orig bk/pg_hba.conf
  mv bk/pg_hba.conf hba.moved
  pg_verifybackup bk >> damage.txt 2>&1
  mv hba.moved bk/pg_hba.conf
  printf 'hello\n' > bk/extra.txt
  pg_verifybackup bk >> damage.txt 2>&1
  pg_verifybackup -i extra.txt bk >> damage.txt 2>&1
  rm bk/extra.txt
  dd if=/dev/zero of=bk/pg_hba.conf bs=1 count=1 seek=0 conv=notrunc > /dev/null 2>&1
  dd if=/dev/zero of=bk/pg_ident.conf bs=1 count=1 seek=0 conv=notrunc > /dev/null 2>&1
  pg_verifybackup bk 2>&1 | sort >> damage.txt
  pg_verifybackup -e bk 2>&1 | wc -l >> damage.txt
  cp hba.orig bk/pg_hba.conf
  cp p/pg_ident.conf bk/pg_ident.conf
  pg_verifybackup bk >> damage.txt
  printf 'x' >> bk/postgresql.auto.conf
  printf '' > bk/standby.signal
  printf 'x' > bk/pg_wal/junkfile
  pg_verifybackup bk >> ignored.txt 2>&1
  printf 'x' > bk/pg_internal.init
  pg_verifybackup bk >> ignored.txt 2>&1
  rm -f bk/standby.signal bk/pg_wal/junkfile bk/pg_internal.init
  pg_verifybackup bk >> ignored.txt
  S1=$(ls bk/pg_wal | grep -E '^[0-9A-F]{24}$' | head -1)
  mv bk/pg_wal/$S1 seg.keep
  pg_verifybackup bk >> ignored.txt 2>&1
  pg_verifybackup bk > /dev/null 2>&1; echo "exit $?" >> ignored.txt
  pg_verifybackup -n bk >> ignored.txt 2>&1
  mv seg.keep bk/pg_wal/$S1
  pg_verifybackup bk >> ignored.txt
  cp bk/backup_manifest bm.orig
  python3 -c 'd = open("bk/backup_manifest").read(); open("bk/backup_manifest", "w").write(d.replace("CRC32C", "NONE", 1))'
  pg_verifybackup bk >> refusals.txt 2>&1
  pg_verifybackup bk > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  cp bm.orig bk/backup_manifest
  cp bk/backup_manifest elsewhere/m.json
  mv bk/backup_manifest bm.moved
  pg_verifybackup bk >> refusals.txt 2>&1
  pg_verifybackup -m elsewhere/m.json bk >> refusals.txt 2>&1
  mv bm.moved bk/backup_manifest
  pg_verifybackup --nosuch bk >> refusals.txt 2>&1
  pg_verifybackup --nosuch bk > /dev/null 2>&1; echo "exit $?" >> refusals.txt
  pg_verifybackup >> refusals.txt 2>&1
  pg_verifybackup > /dev/null 2>&1; echo "exit $?" >> refusals.txt
checks:
  - name: "A manifest and a clean verification"
    run: cd /home/learner/lab/rv-verify && test -s manifest.txt && cat manifest.txt
    expect: |
      top level ['Files', 'Manifest-Checksum', 'PostgreSQL-Backup-Manifest-Version', 'System-Identifier', 'WAL-Ranges']
      version 2
      per file ['Checksum', 'Checksum-Algorithm', 'Last-Modified', 'Path', 'Size']
      algorithms ['CRC32C']
      wal ranges 1 ['End-LSN', 'Start-LSN', 'Timeline']
      checksum length 64
      backup successfully verified
      exit 0
  - name: "Four kinds of difference"
    run: cd /home/learner/lab/rv-verify && test -s damage.txt && cat damage.txt
    expect: |
      pg_verifybackup: error: checksum mismatch for file "pg_hba.conf"
      exit 1
      backup successfully verified
      pg_verifybackup: error: "pg_hba.conf" has size 0 on disk but size 5721 in the manifest
      pg_verifybackup: error: "pg_hba.conf" is present in the manifest but not on disk
      pg_verifybackup: error: "extra.txt" is present on disk but not in the manifest
      backup successfully verified
      pg_verifybackup: error: checksum mismatch for file "pg_hba.conf"
      pg_verifybackup: error: checksum mismatch for file "pg_ident.conf"
      1
      backup successfully verified
  - name: "The names it ignores and the log"
    run: cd /home/learner/lab/rv-verify && test -s ignored.txt && cat ignored.txt
    expect: |
      backup successfully verified
      pg_verifybackup: error: "pg_internal.init" is present on disk but not in the manifest
      backup successfully verified
      pg_waldump: error: could not find any WAL file
      pg_verifybackup: error: WAL parsing failed for timeline 1
      exit 1
      backup successfully verified
      backup successfully verified
  - name: "Four refusals"
    run: cd /home/learner/lab/rv-verify && test -s refusals.txt && cat refusals.txt
    expect: |
      pg_verifybackup: error: manifest checksum mismatch
      exit 1
      pg_verifybackup: error: could not open file "bk/backup_manifest": No such file or directory
      backup successfully verified
      pg_verifybackup: unrecognized option '--nosuch'
      pg_verifybackup: hint: Try "pg_verifybackup --help" for more information.
      exit 1
      pg_verifybackup: error: no backup directory specified
      pg_verifybackup: hint: Try "pg_verifybackup --help" for more information.
      exit 1
```
```task
id: rv-engines
title: A backup with no log, a tar backup and two other engines
folder: /home/learner/lab/rv-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/rv-engines
  rm -f /home/learner/lab/rv-engines/nolog.txt /home/learner/lab/rv-engines/tar.txt /home/learner/lab/rv-engines/engines.txt /home/learner/lab/rv-engines/sqlite.txt
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
goal: |
  Build a cluster of your own on port 6095 whose socket lives in the task folder, with autovacuum off and an empty log prefix and nothing that would make a checkpoint happen behind your back, holding a table of a hundred rows. Beside it initialize and start a MySQL server of your own on port 3308 with its own data directory under the task folder and its binary log turned on, holding a database with one small table and an account that may replicate, and make a SQLite database of two hundred rows.

  Then produce four files:

  1. `nolog.txt` -- the notice a backup taken with no log at all prints, then what is in that backup's log directory, then the two errors a verification of it produces and its exit status behind the word exit, then the two files the receiver left in its archive, then the two names once the partial one has been renamed, then the line a verification pointed at that archive prints together with its exit status behind the word exit
  2. `tar.txt` -- the two files a tar format backup leaves, then the error and the hint a verification of it produces with its exit status behind the word exit, then what the form that does not parse the log says, then the error a byte changed inside the archive produces, then the line once the archive is put back
  3. `engines.txt` -- the one binary log file the MySQL server has and whether it is encrypted, then the exit status of a copy of it taken from the server by the log reader in its remote raw mode behind the word exit, then the name of the file that copy produced, then the first four bytes of that copy, then the number of table map events in it, then the number of binary log files the server has after a rotation and a purge, then what is left in the archive, then the number of seconds a binary log file expires after
  4. `sqlite.txt` -- the exit status of a backup taken with the backup dot command behind the word exit, then the sizes of the database and its copy, then what the integrity pragma says about the copy, then the size of a database written with the vacuum into form, then what the integrity pragma says about a byte flipped at the start of the second page, then what it says about a byte flipped a little further into that page together with the number of rows the table still returns, then what it says about a byte flipped into the unused part of the page together with the row count again
hints:
  - 'A backup needs the log from its own start position, so the receiver has to be running before the backup begins rather than after.'
  - 'Nothing downstream will read a file with the partial suffix, so the archive has to be copied into a directory where the names have lost it.'
  - 'The log reader has a mode in which it connects to a server as a replica, and the account it uses needs one privilege and the connection needs the server public key.'
  - 'There is no checksum anywhere in a SQLite file, so one of the three flipped bytes is not noticed by anything at all.'
solution: |
  cd /home/learner/lab/rv-engines
  rm -f nolog.txt tar.txt engines.txt sqlite.txt p.log r.log tar.orig s.db out.db out2.db c.db
  rm -rf bk2 bkt arch ready
  rm -f /home/learner/.psqlrc /home/learner/.my.cnf /home/learner/.sqliterc
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop > /dev/null 2>&1; fi
  if [ -S my/s.sock ]; then mysqladmin -u root -S my/s.sock shutdown > /dev/null 2>&1; fi
  M1=$(cat my/m.pid 2>/dev/null)
  if [ -n "$M1" ] && grep -qa mysqld /proc/$M1/cmdline 2>/dev/null; then kill -TERM $M1; fi
  timeout 30 sh -c 'while [ -S my/s.sock ]; do sleep 1; done'
  rm -rf p my
  mkdir -p arch my/arch
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null 2>&1
  printf '%s\n' "autovacuum = off" "port = 6095" "unix_socket_directories = '/home/learner/lab/rv-engines'" "listen_addresses = ''" "log_line_prefix = ''" "checkpoint_timeout = 1h" "max_wal_size = 4GB" >> p/postgresql.conf
  pg_ctl -D p -l p.log start > /dev/null
  export PGHOST=/home/learner/lab/rv-engines
  export PGPORT=6095
  export PGDATABASE=postgres
  psql -w -X -q -c "create table t1 (a int, b text)"
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(1, 100) i"
  pg_receivewal --slot=q2 --create-slot > /dev/null 2>&1
  E6=$(psql -w -X -tAc "select ('0/0'::pg_lsn + (floor((pg_current_wal_insert_lsn() - '0/0') / 16777216) + 1) * 16777216 + 1000)")
  pg_receivewal -D arch -S q2 --endpos=$E6 --no-loop > r.log 2>&1 < /dev/null &
  timeout 60 sh -c 'until [ "$(psql -w -X -tAc "select count(*) from pg_stat_replication")" = "1" ]; do sleep 1; done'
  pg_basebackup -D bk2 -X none >> nolog.txt 2>&1
  ls bk2/pg_wal >> nolog.txt
  pg_verifybackup bk2 >> nolog.txt 2>&1
  pg_verifybackup bk2 > /dev/null 2>&1; echo "exit $?" >> nolog.txt
  psql -w -X -q -tAc "select pg_switch_wal()" > /dev/null
  psql -w -X -q -c "insert into t1 select i, md5(i::text) from generate_series(101, 300) i"
  timeout 120 sh -c 'while pgrep -x pg_receivewal > /dev/null; do sleep 1; done'
  ls arch >> nolog.txt
  mkdir -p ready
  for A1 in arch/*; do cp "$A1" "ready/$(basename $A1 .partial)"; done
  ls ready >> nolog.txt
  pg_verifybackup -w ready bk2 >> nolog.txt 2>&1
  pg_verifybackup -w ready bk2 > /dev/null 2>&1; echo "exit $?" >> nolog.txt
  pg_receivewal --slot=q2 --drop-slot > /dev/null 2>&1
  pg_basebackup -D bkt -F t -X fetch > /dev/null 2>&1
  ls bkt >> tar.txt
  pg_verifybackup -F t bkt >> tar.txt 2>&1
  pg_verifybackup -F t bkt > /dev/null 2>&1; echo "exit $?" >> tar.txt
  pg_verifybackup -F t -n bkt >> tar.txt 2>&1
  cp bkt/base.tar tar.orig
  dd if=/dev/zero of=bkt/base.tar bs=1 count=1 seek=2048 conv=notrunc > /dev/null 2>&1
  pg_verifybackup -F t -n bkt >> tar.txt 2>&1
  cp tar.orig bkt/base.tar
  pg_verifybackup -F t -n bkt >> tar.txt
  mysqld --no-defaults --initialize-insecure --datadir=/home/learner/lab/rv-engines/my/d --log-error=/home/learner/lab/rv-engines/my/e.log > /dev/null 2>&1
  mysqld --no-defaults --daemonize --datadir=/home/learner/lab/rv-engines/my/d --port=3308 --socket=/home/learner/lab/rv-engines/my/s.sock --pid-file=/home/learner/lab/rv-engines/my/m.pid --log-error=/home/learner/lab/rv-engines/my/e.log --log-bin=/home/learner/lab/rv-engines/my/d/binlog --server-id=1 --mysqlx=OFF > /dev/null 2>&1
  timeout 60 sh -c 'until [ -S my/s.sock ]; do sleep 1; done'
  mysql -u root -S my/s.sock -NB -e "create database lab1" > /dev/null
  mysql -u root -S my/s.sock lab1 -NB -e "create table t1 (a int primary key, b char(32))" > /dev/null
  mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 select 1, md5('1')" > /dev/null
  mysql -u root -S my/s.sock -NB -e "create user labrepl@'localhost' identified by 'labpass'" > /dev/null
  mysql -u root -S my/s.sock -NB -e "grant replication slave on *.* to labrepl@'localhost'" > /dev/null
  mysql -u root -S my/s.sock -NB -e "show binary logs" | awk '{print $1, $3}' >> engines.txt
  cd my/arch
  MYSQL_PWD=labpass mysqlbinlog -R --host=127.0.0.1 --port=3308 --user=labrepl --get-server-public-key --raw --to-last-log binlog.000001 > /dev/null 2>&1; echo "exit $?" >> ../../engines.txt
  cd /home/learner/lab/rv-engines
  ls my/arch >> engines.txt
  head -c 4 my/arch/binlog.000001 | od -An -t x1 | tr -s ' ' >> engines.txt
  mysqlbinlog --no-defaults my/arch/binlog.000001 | grep -c Table_map >> engines.txt
  mysql -u root -S my/s.sock lab1 -NB -e "insert into t1 select 2, md5('2')" > /dev/null
  mysql -u root -S my/s.sock -NB -e "flush binary logs" > /dev/null
  O1=$(mysql -u root -S my/s.sock -NB -e "show binary logs" | tail -1 | awk '{print $1}')
  mysql -u root -S my/s.sock -NB -e "purge binary logs to '$O1'" > /dev/null
  mysql -u root -S my/s.sock -NB -e "show binary logs" | wc -l >> engines.txt
  ls my/arch >> engines.txt
  mysql -u root -S my/s.sock -NB -e "select @@binlog_expire_logs_seconds" >> engines.txt
  mysqladmin -u root -S my/s.sock shutdown > /dev/null 2>&1
  timeout 30 sh -c 'while [ -S my/s.sock ]; do sleep 1; done'
  sqlite3 s.db "create table t (a int, b text)" "insert into t select value, hex(value) from generate_series(1, 200)" > /dev/null
  sqlite3 s.db ".backup out.db" > /dev/null 2>&1; echo "exit $?" >> sqlite.txt
  stat -c '%s %n' s.db out.db >> sqlite.txt
  sqlite3 out.db "pragma integrity_check" >> sqlite.txt
  sqlite3 s.db "vacuum into 'out2.db'" > /dev/null
  stat -c '%s %n' out2.db >> sqlite.txt
  cp s.db c.db
  python3 -c 'd = bytearray(open("c.db", "rb").read()); d[4096] = d[4096] ^ 255; open("c.db", "wb").write(bytes(d))'
  sqlite3 c.db "pragma integrity_check" >> sqlite.txt 2>&1
  cp s.db c.db
  python3 -c 'd = bytearray(open("c.db", "rb").read()); d[4101] = d[4101] ^ 255; open("c.db", "wb").write(bytes(d))'
  sqlite3 c.db "pragma integrity_check" >> sqlite.txt 2>&1
  sqlite3 c.db "select count(*) from t" >> sqlite.txt
  cp s.db c.db
  python3 -c 'd = bytearray(open("c.db", "rb").read()); d[5000] = d[5000] ^ 255; open("c.db", "wb").write(bytes(d))'
  sqlite3 c.db "pragma integrity_check" >> sqlite.txt 2>&1
  sqlite3 c.db "select count(*) from t" >> sqlite.txt
checks:
  - name: "A backup with no log of its own"
    run: cd /home/learner/lab/rv-engines && test -s nolog.txt && cat nolog.txt
    expect: |
      NOTICE:  WAL archiving is not enabled; you must ensure that all required WAL segments are copied through other means to complete the backup
      archive_status
      summaries
      pg_waldump: error: could not find any WAL file
      pg_verifybackup: error: WAL parsing failed for timeline 1
      exit 1
      000000010000000000000001
      000000010000000000000002.partial
      000000010000000000000001
      000000010000000000000002
      backup successfully verified
      exit 0
  - name: "A tar format backup"
    run: cd /home/learner/lab/rv-engines && test -s tar.txt && cat tar.txt
    expect: |
      backup_manifest
      base.tar
      pg_verifybackup: error: pg_waldump cannot read tar files
      pg_verifybackup: hint: You must use -n/--no-parse-wal when verifying a tar-format backup.
      exit 1
      backup successfully verified
      pg_verifybackup: error: checksum mismatch for file "pg_hba.conf" in archive "base.tar"
      backup successfully verified
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/rv-engines && test -s engines.txt && cat engines.txt
    expect: |
      binlog.000001 No
      exit 0
      binlog.000001
       fe 62 69 6e
      1
      1
      binlog.000001
      2592000
  - name: "And in SQLite"
    run: cd /home/learner/lab/rv-engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      exit 0
      8192 s.db
      8192 out.db
      ok
      8192 out2.db
      Error: stepping, database disk image is malformed (11)
      *** in database main ***
      Tree 2 page 2: btreeInitPage() returns error code 11
      *** in database main ***
      Tree 2 page 2: free space corruption
      200
      ok
      200
```
