---
id: the-write-ahead-log
title: "The write-ahead log"
summary: "The log the server writes before it writes anything else, read record by record with the tools that take it apart."
minutes: 50
objectives:
  - "Say what a segment is, what an LSN is, and which file holds a given LSN."
  - "Measure what a statement costs in WAL, and read the records it wrote."
  - "Explain why the table file does not change when a row is inserted, and when it does."
  - "Say what a full page image is, when one is written, and what wal_compression does to it."
  - "Find the same mechanism in MySQL's redo log and in a SQLite journal."
---

A committed transaction survives a crash. That is the promise, and this module is about how it is kept and what it costs. The whole of the mechanism is one idea, stated in four words: the log goes first.

When you insert a row the server does not write the row into the table file. It writes a description of the change into a sequential file, flushes that file to disk, and tells you the transaction committed. The table file is written later, by a different process, at a time nobody asked about. If the machine loses power in between, the row is in the log and not in the table, and the server reads the log at startup and puts it back. That file is the write-ahead log, almost always called WAL, and it is the reason a database can be both fast and honest.

This lesson is about the log itself. The next one is about the flush, and the one after that is about the replay. The cluster here is its own, created by `initdb` in this folder and started on port 5751, with autovacuum off so that nothing writes to the log behind our backs and with no log line prefix so that anything quoted from the server log is exactly what the server wrote.

## The shape of the thing

WAL is not one file. It is a directory of fixed size files called segments, and the size is decided when the cluster is created and cannot be changed afterwards without making a new cluster. `pg_controldata` reports both the segment size and the size of a page inside it.

```console runnable
$ pg_controldata -D pg | grep -E 'WAL block size|Bytes per WAL segment'
WAL block size:                       8192
Bytes per WAL segment:                16777216
```

Sixteen megabytes per segment, eight kilobytes per page, and that page size is the same eight kilobytes a table page uses, which is not a coincidence, since one of the things the log carries is a copy of a table page.

A cluster that has just been created and has done nothing holds one segment.

```console runnable
$ ls -A pg/pg_wal
000000010000000000000001
archive_status
summaries
```

The file is sixteen megabytes from the moment it appears. It is not grown as records are added. It is created at full size and filled in, which is why the directory never fragments and why a segment file tells you nothing about how much of it is in use.

```console runnable
$ stat -c '%s %n' pg/pg_wal/000000010000000000000001
16777216 pg/pg_wal/000000010000000000000001
```

Both sizes are also readable as settings, where their context is `internal`, the context from the module on [[configuration]] that means the value was fixed when the cluster was made.

```console runnable
$ psql -w -c "select name, setting, unit, context from pg_settings where name in ('wal_segment_size', 'wal_block_size')"
       name       | setting  | unit | context  
------------------+----------+------+----------
 wal_block_size   | 8192     |      | internal
 wal_segment_size | 16777216 | B    | internal
(2 rows)
```

The only place the segment size can be chosen is at `initdb`, and the switch names it in megabytes.

```console runnable
$ initdb --help | grep -A 1 'wal-segsize'
      --wal-segsize=SIZE    size of WAL segments, in megabytes
```

Two subdirectories sit beside the segments. `archive_status` belongs to the lesson on archiving and is empty here. `summaries` belongs to the block level incremental backup feature and is filled in only when the summarizer is on, which it is not.

```console runnable
$ psql -w -tAq -c "show summarize_wal"
off
```

```console runnable
$ ls -A pg/pg_wal/archive_status | wc -l
0
```

## An LSN, and the file that holds it

Every byte of WAL that has ever been written on a cluster has an address, and the address is called an LSN, for log sequence number. It is a sixty four bit offset into one imaginary file that begins when the cluster is created and never ends, and it is printed as two hexadecimal halves with a slash between them.

The segments are that imaginary file cut into sixteen megabyte pieces, and the file name is arithmetic on the LSN, nothing more. The name is twenty four hexadecimal characters in three groups of eight: the timeline, then the high half of the LSN, then the segment number within it.

```console runnable
$ psql -w -c "select * from pg_split_walfile_name('000000010000000000000001')"
 segment_number | timeline_id 
----------------+-------------
              1 |           1
(1 row)
```

So the first file of the first timeline is segment one, and the function that takes a name apart is the one to reach for when a log line or an error names a file and you want to know where in the sequence it sits.

Going the other way, the function that turns an LSN into a file name is the one worth knowing by heart, because every message about WAL names one or the other and the two are constantly being compared.

```console runnable
$ psql -w -c "select l, pg_walfile_name(l) from (values ('0/0'::pg_lsn), ('0/FFFFFF'), ('0/1000000'), ('0/FF000000'), ('1/0')) v(l)"
     l      |     pg_walfile_name      
------------+--------------------------
 0/0        | 000000010000000000000000
 0/FFFFFF   | 000000010000000000000000
 0/1000000  | 000000010000000000000001
 0/FF000000 | 0000000100000000000000FF
 1/0        | 000000010000000100000000
(5 rows)
```

Read that table slowly, because it is the whole naming scheme. The address zero is in segment zero. One byte less than sixteen megabytes is still in segment zero. Sixteen megabytes exactly is the first byte of segment one. And the address one slash zero, which is the moment the high half increments, is segment zero of the next group, because the low half of an LSN holds exactly two hundred and fifty six segments of sixteen megabytes.

```console runnable
$ psql -w -c "select pg_size_pretty(pg_wal_lsn_diff('0/2000000', '0/1000000')) as one_segment, pg_size_pretty(pg_wal_lsn_diff('1/0', '0/0')) as one_logical_file"
 one_segment | one_logical_file 
-------------+------------------
 16 MB       | 4096 MB
(1 row)
```

Two hundred and fifty six segments of sixteen megabytes is four gigabytes, which is what one logical file of the name holds, and it is why the middle group of eight characters changes once per four gigabytes of WAL.

If you need the offset inside the file as well as the file, there is a function that gives both at once.

```console runnable
$ psql -w -c "select * from pg_walfile_name_offset('0/1234567')"
        file_name         | file_offset 
--------------------------+-------------
 000000010000000000000001 |     2311527
(1 row)
```

An LSN is a number, so it supports arithmetic, and adding the page size to it moves it along by one page. Its type has a name of its own.

```console runnable
$ psql -w -tAq -c "select '0/1000000'::pg_lsn + 8192, pg_typeof(pg_current_wal_lsn())"
0/1002000|pg_lsn
```

The current end of the log is three functions rather than one, because there are three different ends. The insert position is where the next record will go, the write position is how far the log has been handed to the operating system, and the flush position is how far it has been forced to disk. They are equal on an idle cluster and they are never out of order.

```console runnable
$ psql -w -tAq -c "select pg_walfile_name(pg_current_wal_lsn())"
000000010000000000000001
```

```console runnable
$ psql -w -c "select pg_current_wal_insert_lsn() >= pg_current_wal_lsn() as insert_at_or_past_write, pg_current_wal_lsn() >= pg_current_wal_flush_lsn() as write_at_or_past_flush"
 insert_at_or_past_write | write_at_or_past_flush 
-------------------------+------------------------
 t                       | t
(1 row)
```

That ordering is the whole of durability in one line. A transaction is committed when the flush position has passed its commit record, which is why the next lesson is about that one number.

## Who writes it

Several processes write WAL and the list is worth seeing, because people assume their own backend is the only writer.

```console runnable
$ psql -w -c "select backend_type from pg_stat_activity order by 1"
         backend_type         
------------------------------
 background writer
 checkpointer
 client backend
 io worker
 io worker
 io worker
 logical replication launcher
 walwriter
(8 rows)
```

The walwriter exists to push the log out while backends are busy, so that a commit often finds the work already done. Its two settings are how often it wakes and how much it will write before forcing a flush.

```console runnable
$ psql -w -c "select name, setting, unit, context from pg_settings where name in ('wal_buffers', 'wal_writer_delay', 'wal_writer_flush_after')"
          name          | setting | unit |  context   
------------------------+---------+------+------------
 wal_buffers            | 512     | 8kB  | postmaster
 wal_writer_delay       | 200     | ms   | sighup
 wal_writer_flush_after | 128     | 8kB  | sighup
(3 rows)
```

The counters that say who actually wrote are in `pg_stat_io`, from the module on [[monitoring]], filtered to the WAL object. On a cluster this young the only writer on record is the standalone backend that `initdb` ran, in two contexts, one of them the initialisation of the first segment.

```console runnable
$ psql -w -c "select backend_type, context from pg_stat_io where object = 'wal' and writes > 0 order by 1, 2"
    backend_type    | context 
--------------------+---------
 standalone backend | init
 standalone backend | normal
(2 rows)
```

## Reading the log

The log is a binary file and there are two ways to read it. The first is an extension that reads it through SQL on a running server.

```console runnable
$ psql -w -c "create extension pg_walinspect"
CREATE EXTENSION
```

```console runnable
$ psql -w -q -c "create extension pg_buffercache"
```

The functions it adds come in two shapes, one record at a time and statistics over a range.

```console runnable
$ psql -w -tAq -c "select proname from pg_proc where proname like 'pg_get_wal%' order by 1"
pg_get_wal_block_info
pg_get_wal_record_info
pg_get_wal_records_info
pg_get_wal_replay_pause_state
pg_get_wal_resource_managers
pg_get_wal_stats
pg_get_wal_summarizer_state
```

The second way is a program that reads the files directly, which works on a server that is not running and is the tool for a cluster that will not start. It groups records by resource manager, and the list of them is the list of things in a cluster that can be changed.

```console runnable
$ pg_waldump --rmgr=list
XLOG
Transaction
Storage
CLOG
Database
Tablespace
MultiXact
RelMap
Standby
Heap2
Heap
Btree
Hash
Gin
Gist
Sequence
SPGist
BRIN
CommitTs
ReplicationOrigin
Generic
LogicalMessage
```

Twenty two resource managers. The ones you will actually read are `Heap` for table rows, `Btree` for index entries, `Transaction` for commits and aborts, and `XLOG` for the log's own housekeeping.

## What five rows cost

Here is the measurement this lesson is built around. Take the current LSN, do something, take it again, and ask the extension what lies between the two.

```console runnable
$ psql -w -q -c "create table t (i int primary key, s text)"
```

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ P1=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "insert into t select g, 'row ' || g from generate_series(1, 5) g"
```

```console runnable
$ P2=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -c "select resource_manager, record_type, count(*), sum(record_length) from pg_get_wal_records_info('$P1', '$P2') group by 1, 2 order by 1, 2"
 resource_manager | record_type  | count |  sum  
------------------+--------------+-------+-------
 Btree            | INSERT_LEAF  |     5 |   320
 Btree            | NEWROOT      |     1 |    90
 Heap             | INSERT       |     4 |   260
 Heap             | INSERT+INIT  |     1 |    65
 Transaction      | COMMIT       |     1 |    34
 XLOG             | FPI_FOR_HINT |     5 | 26397
(6 rows)
```

Five rows went in and the log holds twelve records. Five of them are the rows themselves, where the first is `INSERT+INIT` because it also had to initialise the first page of a new table, and four are plain `INSERT`. Five more are the index entries for the primary key, plus one `NEWROOT` for the index's first page. One is the commit.

And then there are five records nobody asked for, of a type that has nothing to do with this table, and they are twenty six thousand bytes of the twenty seven thousand written.

```console runnable
$ psql -w -c "select record_type, count(*), sum(fpi_length) as image_bytes from pg_get_wal_records_info('$P1', '$P2') where fpi_length > 0 group by 1"
 record_type  | count | image_bytes 
--------------+-------+-------------
 FPI_FOR_HINT |     5 |       26152
(1 row)
```

That is the lesson's first trap. `FPI_FOR_HINT` means full page image for a hint bit, and what happened is this. The cluster has data checksums on, which is the default since version 18. Reading a row sets a hint bit on the page saying the transaction that wrote it is known to have committed, which is a write to the page, and on a cluster with checksums a page cannot be written without the log carrying a copy of it. The pages here are the catalog pages the insert had to read to plan itself, which had never been read before.

The practical rule is the one from the module on [[query-tuning]] in a different form: the first measurement after a fresh start measures the fresh start. Checkpoint, do it again, and read the second one.

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ P3=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "insert into t select g, 'row ' || g from generate_series(6, 10) g"
```

```console runnable
$ P4=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -c "select resource_manager, record_type, count(*), sum(record_length) from pg_get_wal_records_info('$P3', '$P4') group by 1, 2 order by 1, 2"
 resource_manager | record_type | count | sum 
------------------+-------------+-------+-----
 Btree            | INSERT_LEAF |     5 | 469
 Heap             | INSERT      |     5 | 603
 Transaction      | COMMIT      |     1 |  34
(3 rows)
```

Now it is clean. Five heap inserts, five index inserts, one commit, and nothing else. The log is an honest description of what the statement did.

```console runnable
$ psql -w -tAq -c "select pg_wal_lsn_diff('$P4', '$P3') as bytes_for_five_rows"
1144
```

Eleven hundred and forty four bytes for five rows of about twenty bytes each, which is the overhead of the arrangement and the reason WAL volume is always larger than data volume. The record counts and sizes are also available grouped, where the third argument asks for one row per record type rather than one per resource manager.

```console runnable
$ psql -w -c "select \"resource_manager/record_type\" as kind, count, record_size, fpi_size from pg_get_wal_stats('$P3', '$P4', true) where count > 0 order by 1"
        kind        | count | record_size | fpi_size 
--------------------+-------+-------------+----------
 Btree/INSERT_LEAF  |     5 |         309 |      160
 Heap/INSERT        |     5 |         315 |      288
 Transaction/COMMIT |     1 |          34 |        0
(3 rows)
```

Note that the record size and the image size are reported separately, which matters later in this lesson.

The same range read by the program that reads the files is the most direct view there is of what the server wrote. The LSNs, the transaction id and the relation numbers vary from run to run and are masked here.

```console runnable
$ pg_waldump -p pg/pg_wal -s "$P3" -e "$P4" 2>&1 | sed -E 's|[0-9A-F]+/[0-9A-F]{8}|<lsn>|g; s/tx: *[0-9]+/tx: <xid>/; s|rel [0-9]+/[0-9]+/[0-9]+|rel <rel>|g; s/COMMIT .*/COMMIT <when>/'
rmgr: Heap        len (rec/tot):     54/   342, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT off: 6, flags: 0x00, blkref #0: rel <rel> blk 0 FPW
rmgr: Btree       len (rec/tot):     53/   213, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT_LEAF off: 6, blkref #0: rel <rel> blk 1 FPW
rmgr: Heap        len (rec/tot):     65/    65, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT off: 7, flags: 0x00, blkref #0: rel <rel> blk 0
rmgr: Btree       len (rec/tot):     64/    64, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT_LEAF off: 7, blkref #0: rel <rel> blk 1
rmgr: Heap        len (rec/tot):     65/    65, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT off: 8, flags: 0x00, blkref #0: rel <rel> blk 0
rmgr: Btree       len (rec/tot):     64/    64, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT_LEAF off: 8, blkref #0: rel <rel> blk 1
rmgr: Heap        len (rec/tot):     65/    65, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT off: 9, flags: 0x00, blkref #0: rel <rel> blk 0
rmgr: Btree       len (rec/tot):     64/    64, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT_LEAF off: 9, blkref #0: rel <rel> blk 1
rmgr: Heap        len (rec/tot):     66/    66, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT off: 10, flags: 0x00, blkref #0: rel <rel> blk 0
rmgr: Btree       len (rec/tot):     64/    64, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: INSERT_LEAF off: 10, blkref #0: rel <rel> blk 1
rmgr: Transaction len (rec/tot):     34/    34, tx: <xid>, lsn: <lsn>, prev <lsn>, desc: COMMIT <when>
```

The first heap insert and the first index insert carry `FPW` on the end of their block reference, meaning this record contains a full copy of that page, which is the full page write mechanism we come back to below. The others are a few dozen bytes each.

## One transaction, one commit record

Five rows in one statement wrote one commit record. Two statements in one explicit transaction write one commit record too, because the commit record belongs to the transaction and not to the statement, which is the module on [[transactions]] seen from underneath.

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ P5=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "begin" -c "insert into t values (101, 'a')" -c "insert into t values (102, 'b')" -c "commit"
```

```console runnable
$ P6=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -c "select resource_manager, record_type, count(*) from pg_get_wal_records_info('$P5', '$P6') group by 1, 2 order by 1, 2"
 resource_manager | record_type | count 
------------------+-------------+-------
 Btree            | INSERT_LEAF |     2
 Heap             | INSERT      |     2
 Transaction      | COMMIT      |     1
(3 rows)
```

Two inserts, two index entries, one commit. A transaction that touches a thousand tables still ends with one of those.

## What is not logged

A transaction that only reads writes nothing at all, which is obvious and worth proving, because it is the reason a read only replica can replay a log that a read only workload never adds to.

```console runnable
$ P7=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "begin" -c "select count(*) from t" -c "commit" > /dev/null
```

```console runnable
$ P8=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -tAq -c "select pg_wal_lsn_diff('$P8', '$P7') as a_read_only_transaction"
0
```

An unlogged table, from the module on [[creating-tables]], is the one place a server writes rows and skips the log on purpose.

```console runnable
$ psql -w -q -c "create unlogged table u (i int, s text)"
```

```console runnable
$ P9=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "insert into u select g, repeat('x', 80) from generate_series(1, 500) g"
```

```console runnable
$ P10=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -tAq -c "select pg_wal_lsn_diff('$P10', '$P9') as five_hundred_unlogged_rows"
96
```

Ninety six bytes for five hundred rows, and those ninety six bytes are the transaction's own bookkeeping rather than any part of the data. The same five hundred rows in an ordinary table are a different order of magnitude.

```console runnable
$ psql -w -q -c "create table l (i int, s text)"
```

```console runnable
$ P11=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "insert into l select g, repeat('x', 80) from generate_series(1, 500) g"
```

```console runnable
$ P12=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -tAq -c "select pg_wal_lsn_diff('$P12', '$P11') as five_hundred_logged_rows"
80528
```

Eighty thousand bytes against ninety six. That is what durability costs on a bulk insert, and it is also what an unlogged table gives up, since a table whose contents were never logged cannot be recovered and is truncated at startup after a crash.

## The table file does not change

This is the part that makes the name make sense. Write a row, and look at the file the table lives in.

```console runnable
$ psql -w -q -c "create table h (i int, s text)"
```

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ RP=$(psql -w -tAq -c "select pg_relation_filepath('h')")
```

```console runnable
$ echo "$RP" | sed -E 's|[0-9]+$|<relfilenode>|'
base/5/<relfilenode>
```

The path is relative to the data directory and its last component is a number that varies, so it is masked here. A table that has never held a row has no pages at all.

```console runnable
$ stat -c '%s' pg/$RP
0
```

Now insert one row and look for its text in the file.

```console runnable
$ psql -w -q -c "insert into h values (1, 'walonlyrow')"
```

```console runnable
$ grep -c walonlyrow pg/$RP
0
```

The row is not there. The server has told the client the transaction committed and the table file does not contain the data. What it does contain is one page of zeroes, because the page was allocated.

```console runnable
$ stat -c '%s' pg/$RP
8192
```

The row is in a buffer in shared memory, and that buffer is marked dirty, which the module on [[physical-storage]] met as the thing the background writer and the checkpointer exist to deal with.

```console runnable
$ psql -w -tAq -c "select count(*) as buffers, bool_or(isdirty) as dirty from pg_buffercache where relfilenode = pg_relation_filenode('h')"
1|t
```

And the log is already on disk, which is the whole trade.

```console runnable
$ psql -w -tAq -c "select pg_current_wal_flush_lsn() > '$P12' as the_log_is_already_on_disk"
t
```

So the data is safe in a sequential file and not yet in the table. A checkpoint is what moves it.

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ grep -c walonlyrow pg/$RP
1
```

```console runnable
$ psql -w -tAq -c "select count(*) as buffers, bool_or(isdirty) as dirty from pg_buffercache where relfilenode = pg_relation_filenode('h')"
1|f
```

Now the row is in the table file and the buffer is clean. Nothing about the row changed between those two commands. What changed is that the page was written out, and that is the only thing a checkpoint does to a dirty data page.

The lesson in two lines: the log is written at commit time because it is sequential and small, and the table is written later because it is random and large. Everything in this module follows from that.

## Full page writes

Four settings govern how paranoid the log is.

```console runnable
$ psql -w -c "select name, setting, context from pg_settings where name in ('fsync', 'full_page_writes', 'wal_log_hints', 'wal_compression')"
       name       | setting |  context   
------------------+---------+------------
 fsync            | on      | sighup
 full_page_writes | on      | sighup
 wal_compression  | off     | superuser
 wal_log_hints    | off     | postmaster
(4 rows)
```

`fsync` is the one that decides whether the log is forced to disk at all, and turning it off is the only setting in Postgres that can lose a committed transaction on a power failure. `full_page_writes` is the subject of this section. `wal_log_hints` forces an image for a hint bit change even without checksums. `wal_compression` is the next section. Note the contexts, because two of the four cannot be changed without a restart.

A full page write is the log carrying a copy of a whole eight kilobyte page rather than a description of the change to it. The server writes one the first time a page is modified after a checkpoint, and the reason is torn pages: if the machine dies while the operating system is halfway through writing an eight kilobyte page, the page on disk is part old and part new, and no description of a change can be applied to a page in that state. A whole copy can simply replace it.

So the cost of a modification depends on when it happens. Fill a table, checkpoint, and update one row.

```console runnable
$ psql -w -q -c "insert into h select g, repeat('a', 80) from generate_series(2, 2001) g"
```

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ P13=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "update h set s = repeat('b', 80) where i = 1"
```

```console runnable
$ P14=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -c "select record_type, record_length, fpi_length from pg_get_wal_records_info('$P13', '$P14') where resource_manager = 'Heap'"
 record_type | record_length | fpi_length 
-------------+---------------+------------
 LOCK        |            54 |          0
 UPDATE      |          4853 |       4780
(2 rows)
```

Two records. One of them is a lock record, four dozen bytes, and the other is the update, and the update carries four thousand seven hundred and eighty bytes of image. That is a page, minus the free space in the middle of it, because an image leaves out the hole between the row pointers and the rows themselves.

Now do the same update again without a checkpoint in between.

```console runnable
$ P15=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "update h set s = repeat('c', 80) where i = 1"
```

```console runnable
$ P16=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -c "select record_type, record_length, fpi_length from pg_get_wal_records_info('$P15', '$P16') where resource_manager = 'Heap'"
 record_type | record_length | fpi_length 
-------------+---------------+------------
 HOT_UPDATE  |           148 |          0
(1 row)
```

A hundred and forty eight bytes, no image, and a different record type because the second update could stay on the page it was already on. The page had already been imaged in this checkpoint cycle and the log does not need another copy.

This is the single most useful fact about WAL volume. The same statement costs a page or costs a row depending on whether a checkpoint happened recently, which is why a cluster that checkpoints often writes much more WAL than the same cluster checkpointing rarely, and why the lesson on crash recovery has to balance the two.

## Compressing the images

If most of WAL is page images, and a page is mostly empty space and repeated bytes, then the images compress. One setting decides whether they are compressed and with which algorithm.

Two tables, identical, each updated whole after its own checkpoint, so that the only difference between the two measurements is the setting.

```console runnable
$ psql -w -q -c "create table c1 (i int primary key, s text)"
```

```console runnable
$ psql -w -q -c "create table c2 (i int primary key, s text)"
```

```console runnable
$ psql -w -q -c "insert into c1 select g, repeat('a', 80) from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -q -c "insert into c2 select g, repeat('a', 80) from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ P17=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "update c1 set s = repeat('b', 80)"
```

```console runnable
$ P18=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -c "select count(*) as records_with_an_image, pg_size_pretty(sum(fpi_length)) as image_bytes from pg_get_wal_records_info('$P17', '$P18') where fpi_length > 0"
 records_with_an_image | image_bytes 
-----------------------+-------------
                    37 | 275 kB
(1 row)
```

Thirty seven records carried an image and the images are two hundred and seventy five kilobytes. Now the same thing with the cheapest compression method on.

```console runnable
$ psql -w -q -c "alter system set wal_compression = 'pglz'"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

```console runnable
$ timeout 30 sh -c 'until [ "$(psql -w -tAq -c "show wal_compression")" = pglz ]; do sleep 0.2; done'
```

```console runnable
$ psql -w -tAq -c "show wal_compression"
pglz
```

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ P19=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -q -c "update c2 set s = repeat('b', 80)"
```

```console runnable
$ P20=$(psql -w -tAq -c "select pg_current_wal_lsn()")
```

```console runnable
$ psql -w -c "select count(*) as records_with_an_image, pg_size_pretty(sum(fpi_length)) as image_bytes from pg_get_wal_records_info('$P19', '$P20') where fpi_length > 0"
 records_with_an_image | image_bytes 
-----------------------+-------------
                    37 | 46 kB
(1 row)
```

The same thirty seven images, and forty six kilobytes instead of two hundred and seventy five. Compression costs processor time on every page image written and on every one replayed, and it is paid by whoever is writing. On a cluster whose problem is WAL volume, which includes any cluster shipping WAL over a network, it is close to free money. On a cluster whose problem is processor time it is not.

The setting is `superuser` context, so it changes with a reload and takes effect for records written afterwards. Records already written are not touched, so a log file can hold both compressed and uncompressed images, and the replay side works out which is which from the record itself.

```console runnable
$ psql -w -q -c "alter system reset wal_compression"
```

```console runnable
$ psql -w -tAq -c "select pg_reload_conf()" > /dev/null
```

## What the cluster counts

Everything measured so far has been a before and after of the LSN. The server also keeps running totals, in a view with five columns.

```console runnable
$ psql -w -tAq -c "select pg_stat_reset_shared('wal')" > /dev/null
```

```console runnable
$ psql -w -q -c "create table m (i int, s text)"
```

```console runnable
$ psql -w -q -c "insert into m select g, repeat('x', 100) from generate_series(1, 10000) g"
```

```console runnable
$ psql -w -c "select wal_records > 10000 as more_records_than_rows, round(wal_bytes / 1024.0 / 1024, 1) || ' MB' as bytes, wal_fpi > 0 as some_images, wal_buffers_full from pg_stat_wal"
 more_records_than_rows | bytes  | some_images | wal_buffers_full 
------------------------+--------+-------------+------------------
 t                      | 1.7 MB | t           |                0
(1 row)
```

Ten thousand rows wrote more than ten thousand records, because each row is an insert and the index gets one too, and the whole thing came to under two megabytes. The last column is the one to watch on a busy cluster: it counts the times a backend wanted space in the WAL buffers and had to write some out first to get it, and a number climbing there is the argument for a larger `wal_buffers`.

## Switching and recycling

A segment can be ended early on purpose. The function that does it returns the name of the file that was closed.

```console runnable
$ psql -w -tAq -c "select pg_walfile_name(pg_switch_wal())"
000000010000000000000001
```

```console runnable
$ ls -A pg/pg_wal
000000010000000000000001
archive_status
summaries
```

The interesting part is that the directory has not grown. The switch filled out the rest of the current segment and moved the insert position into the next one, and the file for the next one has not been created yet, because nothing has been written into it.

```console runnable
$ psql -w -q -c "insert into m values (0, 'after the switch')"
```

```console runnable
$ psql -w -q -c "checkpoint"
```

```console runnable
$ ls -A pg/pg_wal
000000010000000000000002
000000010000000000000003
archive_status
summaries
```

Now there are two segments and neither is the one we started with. Segment one has been renamed to segment three, which is what recycling means: a segment the cluster no longer needs for recovery is not deleted, it is renamed to a future name and overwritten in place, which saves creating and zeroing sixteen megabytes of file. Segment two is the one being written now.

How many segments a cluster keeps is three settings, and the two that matter are a floor and a soft ceiling rather than a limit.

```console runnable
$ psql -w -c "select name, setting, unit, context from pg_settings where name in ('min_wal_size', 'max_wal_size', 'checkpoint_timeout', 'wal_init_zero', 'wal_recycle')"
        name        | setting | unit |  context  
--------------------+---------+------+-----------
 checkpoint_timeout | 300     | s    | sighup
 max_wal_size       | 1024    | MB   | sighup
 min_wal_size       | 80      | MB   | sighup
 wal_init_zero      | on      |      | superuser
 wal_recycle        | on      |      | superuser
(5 rows)
```

The ceiling is soft because WAL cannot be thrown away while it is still needed for recovery or for a replica, so a cluster can exceed it and the only thing that happens is the checkpointer trying harder. The floor is how much it keeps around to recycle rather than delete.

## The same job in MySQL

InnoDB has exactly this mechanism and calls it the redo log. The vocabulary is different and the shape is the same: a sequential log, written before the pages, with an address that only goes up.

```console runnable
$ mysql -NB -e "select @@innodb_redo_log_capacity, @@innodb_log_buffer_size, @@innodb_log_write_ahead_size"
33554432	67108864	8192
```

The capacity is one number rather than a segment size and a count, which is the modern arrangement, and underneath it the directory holds a fixed set of files whose names say which are in use.

```console runnable
$ sudo ls /var/lib/mysql/'#innodb_redo' | wc -l
32
```

```console runnable
$ sudo ls /var/lib/mysql/'#innodb_redo' | grep -c '_tmp$'
30
```

Thirty two files of which thirty one are spares, named with a suffix saying so. InnoDB keeps the spare files so that growing the active set never means creating a file.

The log's own positions are in the engine status, under a section of its own. The numbers vary by the microsecond so they are masked here, but the labels are the interesting part.

```console runnable
$ mysql -NB -e "show engine innodb status" | sed 's/\\n/\n/g' | grep -A 9 '^LOG$' | sed -E 's/[0-9]+$/<n>/'
LOG
---
Log capacity                 <n>
Log capacity used            <n>
Log sequence number          <n>
Log buffer assigned up to    <n>
Log buffer completed up to   <n>
Log written up to            <n>
Log flushed up to            <n>
Added dirty pages up to      <n>
```

Log sequence number is the LSN, written up to is the write position, flushed up to is the flush position, and added dirty pages up to is the checkpoint position. They are the same four numbers Postgres reports through three functions and a control file, in one place.

The number moves when you write, which is the one thing worth proving.

```console runnable
$ M1=$(mysql -NB -e "show engine innodb status" | sed 's/\\n/\n/g' | grep '^Log sequence number' | awk '{print $4}')
```

```console runnable
$ mysql learner -e "create table wa_t (i int primary key, s varchar(80))"
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 4000; insert into wa_t select seq, repeat('x', 80) from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 2000) select seq from s) q"
```

```console runnable
$ M2=$(mysql -NB -e "show engine innodb status" | sed 's/\\n/\n/g' | grep '^Log sequence number' | awk '{print $4}')
```

```console runnable
$ test "$M2" -gt "$M1" && echo "the log sequence number moved on"
the log sequence number moved on
```

```console runnable
$ mysql learner -e "drop table wa_t"
```

And the setting that corresponds to the next lesson's subject is a number rather than a word, where one means flush at every commit.

```console runnable
$ mysql -NB -e "select @@innodb_flush_log_at_trx_commit"
1
```

## And in SQLite

SQLite has the whole idea twice, because it has two ways of being crash safe and they are opposites.

```console runnable
$ sqlite3 s.db "create table t (x int)"
```

The default is called `delete`, and it is not write ahead logging at all. It is the reverse: before a page is changed, the old version of the page is copied into a journal file beside the database, and then the database file itself is modified in place. If the process dies, the next connection finds the journal and uses it to put the old pages back. It is a rollback journal rather than a redo log, and the recovery it performs is undo rather than replay.

The journal exists only while a transaction is open, and the mode name says what happens to it at the end.

```console runnable
$ sqlite3 s.db "pragma journal_mode; pragma synchronous; pragma journal_size_limit;"
delete
2
-1
```

```console runnable
$ printf '%s\n' "begin;" "insert into t values (1);" ".output /dev/null" "select 1;" ".output stdout" ".shell ls s.db*" "rollback;" > /var/tmp/wa-s1.sql
```

```console runnable
$ sqlite3 s.db < /var/tmp/wa-s1.sql
s.db
s.db-journal
```

```console runnable
$ ls s.db*
s.db
```

```console runnable
$ sqlite3 s.db "select count(*) from t"
0
```

The file was there during the transaction and gone after it, and the rollback used it, which is the whole mechanism in three commands.

The other mode is the one named after the thing this lesson is about.

```console runnable
$ sqlite3 s.db "pragma journal_mode = wal"
wal
```

```console runnable
$ printf '%s\n' "insert into t values (2);" ".output /dev/null" "select 1;" ".output stdout" ".shell ls s.db*" "pragma wal_checkpoint;" ".shell stat -c '%s %n' s.db-wal" > /var/tmp/wa-s2.sql
```

```console runnable
$ sqlite3 s.db < /var/tmp/wa-s2.sql
s.db
s.db-shm
s.db-wal
0|1|1
4152 s.db-wal
```

Now there are two extra files. The one ending `-wal` is the log, which holds the new versions of the pages and is appended to, and the database file is not touched until a checkpoint moves the pages across. The one ending `-shm` is shared memory for the readers, which is how a reader knows which version of a page to use. The checkpoint call reports three numbers, where the second is how many pages the log held and the third is how many were moved.

```console runnable
$ ls s.db*
s.db
```

```console runnable
$ sqlite3 s.db "pragma journal_mode"
wal
```

The mode is a property of the database file rather than of the connection, which is why it survives the connection that set it, and it is the one pragma in SQLite that is worth setting on almost every database that more than one process touches, because in this mode a writer does not block the readers.

## What to remember

The log goes first. A commit means the description of the change is on disk in a sequential file, and the table file is written later by somebody else.

WAL is a directory of fixed size segments, sixteen megabytes by default, chosen at `initdb` and unchangeable afterwards. A segment file is created at full size and filled in.

An LSN is a byte offset into one imaginary file that never ends. `pg_walfile_name` turns one into the segment that holds it, and the name is twenty four hexadecimal characters of timeline, high half and segment number.

There are three current positions, not one: insert, write and flush, in that order. Durability is the flush position having passed your commit record.

To measure what a statement costs, take `pg_current_wal_lsn` before and after and ask `pg_walinspect` what lies between. To read the files on a server that will not start, use `pg_waldump`.

Measure twice. The first write after a fresh start or a checkpoint carries page images that the second one does not, and on a cluster with checksums even a read can write a hint bit image.

A transaction writes one commit record however many statements it had. A read only transaction writes nothing. An unlogged table writes nothing but its transaction's bookkeeping, and cannot survive a crash.

A row that has been committed is in the log and in a dirty buffer, and is not in the table file. A checkpoint is what puts it there, and nothing else about the row changes when it does.

A full page write is the log carrying a whole page, written the first time a page is touched after a checkpoint, and it exists because a half written page cannot be repaired by a description of a change.

The same statement costs a page or a row depending on when it runs, which is why checkpointing more often writes more WAL.

`wal_compression` compresses the images and nothing else, and on a cluster shipping WAL anywhere it is usually worth the processor time.

MySQL has all of this as the InnoDB redo log, with a capacity rather than a segment size, spare files kept ready, and the four positions in one status section.

SQLite's default journal is the opposite arrangement, a rollback journal that undoes, and its WAL mode is this arrangement, a redo log that is checkpointed into the database file.

```quiz
id: wa-q1
question: A row is inserted and the transaction commits. Where is the row immediately afterwards?
options:
  - text: In the WAL file on disk and in a dirty buffer in shared memory
    correct: true
  - text: In the table file on disk, since the transaction committed
    why: Searching the table file for the row text finds nothing until a checkpoint runs.
  - text: In the WAL file only, until somebody reads the row back
    why: It is in a buffer too, which is where every reader gets it from.
  - text: In a dirty buffer only, with the WAL record still in the WAL buffers
    why: The commit did not return until the flush position passed the commit record.
explain: The log is flushed at commit and the table page is written later, which is what write-ahead means.
```
```quiz
id: wa-q2
question: What does pg_walfile_name of the LSN 0/1000000 return on a cluster with the default segment size?
options:
  - text: Segment one, because sixteen megabytes is the first byte of the second segment
    correct: true
  - text: Segment zero, because the address is still below the first boundary
    why: Sixteen megabytes exactly is the boundary, so it is the first byte of the next segment.
  - text: Segment sixteen, one per megabyte
    why: The name counts segments, not megabytes.
  - text: It depends on the timeline, which the LSN does not carry
    why: The timeline appears in the name, but the segment number comes from the LSN alone.
explain: The low half of the LSN divided by the segment size is the segment number, and 0x1000000 is exactly one segment in.
```
```quiz
id: wa-q3
question: A five row insert into a fresh table reports five records of type FPI_FOR_HINT, twenty six kilobytes of the twenty seven written. What should you conclude?
options:
  - text: Nothing about the insert, because those are catalog pages being hint bitted on first read
    correct: true
  - text: That the insert wrote twenty six kilobytes of row data
    why: Five rows of twenty bytes cannot be twenty six kilobytes. The images are of other pages entirely.
  - text: That full_page_writes should be turned off
    why: These are hint bit images, which come from checksums, and turning off page writes would not make them go away safely.
  - text: That the table needs a checkpoint before it can be written to efficiently
    why: The table is fine. What was cold was the catalog, and the fix is to measure a second time.
explain: The first measurement after a fresh start measures the fresh start, so checkpoint and measure the second one.
```
```quiz
id: wa-q4
question: Two statements run inside one explicit transaction. How many commit records does the log hold?
options:
  - text: One, because the commit record belongs to the transaction
    correct: true
  - text: Two, one per statement
    why: A statement inside a transaction writes its changes and no commit record of its own.
  - text: None, because the records are only written at checkpoint time
    why: The commit record is flushed before the commit returns, long before any checkpoint.
  - text: Three, one per statement and one for the transaction
    why: There is exactly one, which is what the record counts over the range show.
explain: A transaction that touches a thousand tables still ends with one commit record.
```
```quiz
id: wa-q5
question: Five hundred rows into an unlogged table moved the LSN by ninety six bytes, and the same rows into an ordinary table moved it by eighty thousand. What are those ninety six bytes?
options:
  - text: The transaction's own bookkeeping, with no part of the data in it
    correct: true
  - text: A compressed copy of the five hundred rows
    why: Nothing was compressed, and the rows are not in the log in any form.
  - text: The first page image of the unlogged table
    why: An unlogged table's pages are not imaged. That is the point of it.
  - text: The index entries, which are logged even when the table is not
    why: There is no index here, and an unlogged table's indexes are unlogged too.
explain: An unlogged table writes no row records, so what remains is the transaction record and nothing else.
```
```quiz
id: wa-q6
question: A table is filled, a checkpoint runs, and one row is updated. The update record carries four thousand seven hundred and eighty bytes. Why?
options:
  - text: It is the first change to that page since the checkpoint, so the log carries a copy of the page
    correct: true
  - text: The row is four thousand seven hundred and eighty bytes long
    why: The row is eighty characters. The size is a page with its free space removed.
  - text: wal_compression expanded the record
    why: Compression is off here, and it would never make a record larger.
  - text: The update moved the row to another page, so both pages were logged
    why: One image was written, of one page, because it was that page's first change since the checkpoint.
explain: A full page write protects against a torn page, and it is written once per page per checkpoint cycle.
```
```quiz
id: wa-q7
question: Turning wal_compression on changed the image total from two hundred and seventy five kilobytes to forty six, with the number of images unchanged. What did it not change?
options:
  - text: How many pages had to be imaged, which is decided by the checkpoint cycle
    correct: true
  - text: The processor time spent writing WAL, which is unaffected
    why: Compression costs processor time on every image written and on every one replayed.
  - text: The ability to replay records written before the setting changed
    why: Replay works out which records are compressed from the records themselves, so both kinds coexist.
  - text: Whether a restart is needed, since the setting is postmaster context
    why: Its context is superuser, so a reload is enough.
explain: Compression makes each image smaller and does nothing about how many images the cluster needs.
```
```quiz
id: wa-q8
question: pg_switch_wal returned a file name and the pg_wal directory did not grow. Is something wrong?
options:
  - text: No, the next segment's file is not created until something is written into it
    correct: true
  - text: Yes, the switch failed and the function returned the old name
    why: The returned name is the file that was closed, which is what the function is documented to give.
  - text: Yes, the directory should always hold min_wal_size worth of segments
    why: The floor applies to what is kept for recycling after a checkpoint, not to an empty cluster.
  - text: No, because a switch deletes the old segment immediately
    why: The old segment is still there. It is recycled later under a future name.
explain: A switch moves the insert position into the next segment, and the file appears when the first record lands in it.
```
```quiz
id: wa-q9
question: What is the difference between a SQLite journal in the default mode and the same database in WAL mode?
options:
  - text: The default copies old pages out and changes the file in place, while WAL mode appends new pages and checkpoints them in later
    correct: true
  - text: The default is not crash safe and WAL mode is
    why: Both are crash safe. They recover in opposite directions, by undo and by replay.
  - text: WAL mode keeps the journal in memory rather than in a file
    why: It writes two files beside the database, one of them the log itself.
  - text: The default mode is per connection and WAL mode is per database
    why: The mode is a property of the database file either way, which is why it survives the connection that set it.
explain: One is a rollback journal that undoes and the other is a redo log that replays, which is the whole difference.
```
```task
id: wa-cost
title: "What a statement costs"
goal: |
  Build a cluster of your own on port 5752 in this folder, with autovacuum off, and measure what writing costs it. Install `pg_walinspect`, and write four files.

  1. `name.txt` -- what `pg_walfile_name` returns for the LSN 0/1000000.
  2. `rec.txt` -- the resource manager, record type and count of every record written by an insert of five rows into a table with a primary key, measured after a checkpoint and after an earlier insert into the same table, one row per line separated by pipes and ordered by the first two columns.
  3. `ro.txt` -- how far the LSN moved across a transaction that only ran a select, on a reading of the table that is not the first one.
  4. `un.txt` -- the single word that comes back when you ask whether five hundred rows into an unlogged table moved the LSN less than the same rows into an ordinary one.
folder: /home/learner/lab/wa-lab/cost
setup: |
  mkdir -p /home/learner/lab/wa-lab/cost
  rm -f /home/learner/lab/wa-lab/cost/name.txt /home/learner/lab/wa-lab/cost/rec.txt /home/learner/lab/wa-lab/cost/ro.txt /home/learner/lab/wa-lab/cost/un.txt
hints:
  - 'The measurement is pg_current_wal_lsn before, the statement, pg_current_wal_lsn after, and pg_get_wal_records_info between the two.'
  - 'Measure the second insert and the second read, not the first of either. A first write carries page images of the catalog, and a first read sets hint bits, which is itself a write.'
  - 'Put a checkpoint between the warm up insert and the one you measure, so the range holds nothing else.'
  - 'Use psql -tAq so the rows come back as pipe separated lines with no header.'
checks:
  - name: the file that holds an LSN
    run: cd /home/learner/lab/wa-lab/cost && test -s name.txt && cat name.txt
    expect: |
      000000010000000000000001
  - name: what five rows wrote
    run: cd /home/learner/lab/wa-lab/cost && test -s rec.txt && cat rec.txt
    expect: |
      Btree|INSERT_LEAF|5
      Heap|INSERT|5
      Transaction|COMMIT|1
  - name: what a read wrote
    run: cd /home/learner/lab/wa-lab/cost && test -s ro.txt && cat ro.txt
    expect: |
      0
  - name: logged against unlogged
    run: cd /home/learner/lab/wa-lab/cost && test -s un.txt && cat un.txt
    expect: |
      t
timeout: 300
solution: |
  cd /home/learner/lab/wa-lab/cost
  rm -f name.txt rec.txt ro.txt un.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/wa-lab/cost
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5752 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5752 PGDATABASE=postgres
  psql -w -q -c "create extension pg_walinspect"
  psql -w -tAq -c "select pg_walfile_name('0/1000000')" > name.txt
  psql -w -q -c "create table t (i int primary key, s text)"
  psql -w -q -c "insert into t select g, 'row ' || g from generate_series(1, 5) g"
  psql -w -q -c "checkpoint"
  A=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -q -c "insert into t select g, 'row ' || g from generate_series(6, 10) g"
  B=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -tAq -c "select resource_manager, record_type, count(*) from pg_get_wal_records_info('$A', '$B') group by 1, 2 order by 1, 2" > rec.txt
  psql -w -tAq -c "select count(*) from t" > /dev/null
  C=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -q -c "begin" -c "select count(*) from t" -c "commit" > /dev/null
  D=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -tAq -c "select pg_wal_lsn_diff('$D', '$C')" > ro.txt
  psql -w -q -c "create unlogged table u (i int, s text)"
  psql -w -q -c "create table l (i int, s text)"
  E=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -q -c "insert into u select g, repeat('x', 80) from generate_series(1, 500) g"
  F=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -q -c "insert into l select g, repeat('x', 80) from generate_series(1, 500) g"
  G=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -tAq -c "select pg_wal_lsn_diff('$F', '$E') < pg_wal_lsn_diff('$G', '$F')" > un.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
```task
id: wa-file
title: "The row that is not in the table"
goal: |
  Build a cluster of your own on port 5753 in this folder, with autovacuum off, install `pg_buffercache`, make a table, checkpoint, and insert one row whose text is the word taskonlyrow. Then write four files.

  1. `before.txt` -- how many lines of the table's file contain that word, before any checkpoint.
  2. `dirty.txt` -- the number of buffers the table occupies and whether any of them is dirty, separated by a pipe.
  3. `after.txt` -- the same count of lines in the file, after a checkpoint.
  4. `clean.txt` -- the same two values from the buffer cache, after the checkpoint.
folder: /home/learner/lab/wa-lab/file
setup: |
  mkdir -p /home/learner/lab/wa-lab/file
  rm -f /home/learner/lab/wa-lab/file/before.txt /home/learner/lab/wa-lab/file/dirty.txt /home/learner/lab/wa-lab/file/after.txt /home/learner/lab/wa-lab/file/clean.txt
hints:
  - 'pg_relation_filepath gives the path of the file relative to the data directory, so prefix it with the data directory to read it.'
  - 'grep -c on a binary file counts matching lines and is enough here, since the word either appears or it does not.'
  - 'Join the buffer cache columns with a pipe by selecting them side by side and using psql -tAq.'
  - 'Match the buffer rows on relfilenode against pg_relation_filenode of the table, not on the table name.'
checks:
  - name: the file before the checkpoint
    run: cd /home/learner/lab/wa-lab/file && test -s before.txt && cat before.txt
    expect: |
      0
  - name: the buffer that holds it
    run: cd /home/learner/lab/wa-lab/file && test -s dirty.txt && cat dirty.txt
    expect: |
      1|t
  - name: the file after the checkpoint
    run: cd /home/learner/lab/wa-lab/file && test -s after.txt && cat after.txt
    expect: |
      1
  - name: the buffer after the checkpoint
    run: cd /home/learner/lab/wa-lab/file && test -s clean.txt && cat clean.txt
    expect: |
      1|f
timeout: 300
solution: |
  cd /home/learner/lab/wa-lab/file
  rm -f before.txt dirty.txt after.txt clean.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/wa-lab/file
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5753 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5753 PGDATABASE=postgres
  psql -w -q -c "create extension pg_buffercache"
  psql -w -q -c "create table h (i int, s text)"
  psql -w -q -c "checkpoint"
  P=$(psql -w -tAq -c "select pg_relation_filepath('h')")
  psql -w -q -c "insert into h values (1, 'taskonlyrow')"
  grep -c taskonlyrow pg/$P > before.txt
  psql -w -tAq -c "select count(*), bool_or(isdirty) from pg_buffercache where relfilenode = pg_relation_filenode('h')" > dirty.txt
  psql -w -q -c "checkpoint"
  grep -c taskonlyrow pg/$P > after.txt
  psql -w -tAq -c "select count(*), bool_or(isdirty) from pg_buffercache where relfilenode = pg_relation_filenode('h')" > clean.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
```task
id: wa-fpi
title: "The page in the record"
goal: |
  Build a cluster of your own on port 5754 in this folder, with autovacuum off, and install `pg_walinspect`. Make two tables shaped `i int primary key, s text`, put two thousand rows of eighty characters in each, and show what a full page image costs. Write four files.

  1. `first.txt` -- the record type of every Heap record written by updating one row right after a checkpoint, and whether each one carries an image, separated by a pipe.
  2. `second.txt` -- the same two columns for a second update of the same row with no checkpoint in between.
  3. `count.txt` -- how many records carried an image when the whole of the first table was updated after a checkpoint.
  4. `comp.txt` -- the single word that comes back when you ask whether the image bytes for the same update of the second table, with `wal_compression` set to pglz, came to less than a quarter of the first.
folder: /home/learner/lab/wa-lab/fpi
setup: |
  mkdir -p /home/learner/lab/wa-lab/fpi
  rm -f /home/learner/lab/wa-lab/fpi/first.txt /home/learner/lab/wa-lab/fpi/second.txt /home/learner/lab/wa-lab/fpi/count.txt /home/learner/lab/wa-lab/fpi/comp.txt
hints:
  - 'The column that says how large the image is is fpi_length, and a boolean comparison of it against zero is what the first two files want.'
  - 'Checkpoint before the update you measure, and do not checkpoint before the second one.'
  - 'wal_compression is superuser context, so alter system and a reload are enough, but wait for show to report the new value before writing anything.'
  - 'Keep the two whole table updates in separate ranges, each after its own checkpoint, so the only difference between them is the setting.'
checks:
  - name: the first update after a checkpoint
    run: cd /home/learner/lab/wa-lab/fpi && test -s first.txt && cat first.txt
    expect: |
      LOCK|f
      UPDATE|t
  - name: the second update
    run: cd /home/learner/lab/wa-lab/fpi && test -s second.txt && cat second.txt
    expect: |
      HOT_UPDATE|f
  - name: how many pages were imaged
    run: cd /home/learner/lab/wa-lab/fpi && test -s count.txt && cat count.txt
    expect: |
      37
  - name: what compression did
    run: cd /home/learner/lab/wa-lab/fpi && test -s comp.txt && cat comp.txt
    expect: |
      t
timeout: 300
solution: |
  cd /home/learner/lab/wa-lab/fpi
  rm -f first.txt second.txt count.txt comp.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/wa-lab/fpi
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  printf "autovacuum = off\nlog_line_prefix = ''\n" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5754 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5754 PGDATABASE=postgres
  psql -w -q -c "create extension pg_walinspect"
  psql -w -q -c "create table c1 (i int primary key, s text)"
  psql -w -q -c "create table c2 (i int primary key, s text)"
  psql -w -q -c "insert into c1 select g, repeat('a', 80) from generate_series(1, 2000) g"
  psql -w -q -c "insert into c2 select g, repeat('a', 80) from generate_series(1, 2000) g"
  psql -w -q -c "checkpoint"
  A=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -q -c "update c1 set s = repeat('b', 80) where i = 1"
  B=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -tAq -c "select record_type, fpi_length > 0 from pg_get_wal_records_info('$A', '$B') where resource_manager = 'Heap'" > first.txt
  C=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -q -c "update c1 set s = repeat('c', 80) where i = 1"
  D=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -tAq -c "select record_type, fpi_length > 0 from pg_get_wal_records_info('$C', '$D') where resource_manager = 'Heap'" > second.txt
  psql -w -q -c "checkpoint"
  E=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -q -c "update c1 set s = repeat('d', 80)"
  F=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -tAq -c "select count(*) from pg_get_wal_records_info('$E', '$F') where fpi_length > 0" > count.txt
  U=$(psql -w -tAq -c "select sum(fpi_length) from pg_get_wal_records_info('$E', '$F') where fpi_length > 0")
  psql -w -q -c "alter system set wal_compression = 'pglz'"
  psql -w -tAq -c "select pg_reload_conf()" > /dev/null
  timeout 30 sh -c 'until [ "$(psql -w -tAq -c "show wal_compression")" = pglz ]; do sleep 0.2; done'
  psql -w -q -c "checkpoint"
  G=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -q -c "update c2 set s = repeat('d', 80)"
  H=$(psql -w -tAq -c "select pg_current_wal_lsn()")
  psql -w -tAq -c "select sum(fpi_length) < $U / 4 from pg_get_wal_records_info('$G', '$H') where fpi_length > 0" > comp.txt
  pg_ctl -D pg -m fast stop > /dev/null
```
