---
id: wal-segments-and-lsns
title: "WAL segments, LSNs and timelines"
objective: "Read the control file, and say how segment names, LSNs and timeline numbers relate to each other."
objectives:
  - "Read the three write positions and say what an LSN counts."
  - "Turn an LSN into a segment name and an offset by hand, and check it against the function."
  - "Read the records one statement wrote, and say why the first write to a page after a checkpoint is larger."
  - "Recover a copy of a cluster to a chosen transaction, and say what the new timeline number changes."
---

Every lesson in this module so far has read something that is already on disk: a directory, a page, a tuple header, a chunk of a toasted value, a bit in a map. All of it got there the same way. Before a change reaches the file holding your rows, it is written and flushed as a record in the write ahead log, and the page itself may not be written for minutes.

That log is a single stream of bytes per cluster, cut into files of a fixed size. A position in the stream is an LSN, which is a byte offset and nothing more exotic than that. A file is a segment, and its name is three eight digit hexadecimal numbers glued together, one of which is a timeline. Every number this lesson reads is one of those three things, or arithmetic on them.

The reason to learn the arithmetic rather than just the function names is that these numbers are the vocabulary of every operational conversation about this server. A standby reports a position in bytes behind the primary. A backup names the segment it starts in. A recovery stops at a position or a transaction and then writes a new timeline number into every file it produces afterwards. A monitoring query that reports replication lag in megabytes is subtracting two LSNs. This lesson is the pointer arithmetic under all of it, read with the server in front of you.

## The lab

A cluster of our own, on a port of its own, with archiving on into a folder of our own, because half of this lesson is about files leaving `pg_wal` and coming back.

```console runnable
$ cd /home/learner/lab && rm -rf /home/learner/lab/wl && mkdir -p /home/learner/lab/wl/arch && cd /home/learner/lab/wl && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && echo "the cluster is made" && ls pgd/pg_wal | sort
the cluster is made
000000010000000000000001
archive_status
summaries
```

```console runnable
$ cd /home/learner/lab/wl && printf '%s\n' "port = 5496" "unix_socket_directories = '/home/learner/lab/wl'" "log_line_prefix = ''" "autovacuum = off" "checkpoint_timeout = '1h'" "archive_mode = on" "archive_command = 'cp %p /home/learner/lab/wl/arch/%f'" >> pgd/postgresql.conf && tail -7 pgd/postgresql.conf
port = 5496
unix_socket_directories = '/home/learner/lab/wl'
log_line_prefix = ''
autovacuum = off
checkpoint_timeout = '1h'
archive_mode = on
archive_command = 'cp %p /home/learner/lab/wl/arch/%f'
```

```console runnable
$ cd /home/learner/lab/wl && pg_ctl -D pgd -l lab.log start > /dev/null && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/wl -p 5496 -q && break; sleep 1; done; pg_isready -h /home/learner/lab/wl -p 5496
/home/learner/lab/wl:5496 - accepting connections
```

The settings that matter here, read from the running server. Archiving is on, full page writes are on, the segment size is fixed at 16 MB, and `wal_level` is the default. The `[[configuration]]` module has the list of what each one costs.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select name, setting, unit from pg_settings where name in ('wal_level','wal_segment_size','archive_mode','full_page_writes','wal_compression','wal_log_hints','summarize_wal') order by 1"
       name       | setting  | unit 
------------------+----------+------
 archive_mode     | on       | 
 full_page_writes | on       | 
 summarize_wal    | off      | 
 wal_compression  | off      | 
 wal_level        | replica  | 
 wal_log_hints    | off      | 
 wal_segment_size | 16777216 | B
(7 rows)
```

Two of the background processes exist only for this log. The walwriter flushes it, and the archiver copies finished segments out. The checkpointer is the third member of the family, and the rest of the lesson explains why it matters.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select backend_type, count(*) from pg_stat_activity group by 1 order by 1"
         backend_type         | count 
------------------------------+-------
 archiver                     |     1
 background writer            |     1
 checkpointer                 |     1
 client backend               |     1
 io worker                    |     3
 logical replication launcher |     1
 walwriter                    |     1
(7 rows)
```

## The three positions

Three functions report a position, and a healthy cluster with nothing happening reports the same number from all three. They are the point the server has written out to, the point it has assigned up to, and the point it has flushed to disk. The one you care about in a monitoring query is usually the third, because that is the one a commit waits for.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select pg_current_wal_lsn() as written, pg_current_wal_insert_lsn() as inserted, pg_current_wal_flush_lsn() as flushed, pg_typeof(pg_current_wal_lsn()) as the_type"
  written  | inserted  |  flushed  | the_type 
-----------+-----------+-----------+----------
 0/1765D90 | 0/1765D90 | 0/1765D90 | pg_lsn
(1 row)
```

The type is `pg_lsn`, and its text form is two hexadecimal numbers with a slash between them. The halves are the high and low 32 bits of a 64 bit byte offset, and the low half is printed without leading zeros, which is why the second number here has seven digits rather than eight.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "select split_part(pg_current_wal_lsn()::text, '/', 1) as before_the_slash, split_part(pg_current_wal_lsn()::text, '/', 2) as after_the_slash, length(split_part(pg_current_wal_lsn()::text, '/', 2)) as hex_digits_it_printed"
0|1765D90|7
```

## An LSN is a byte offset

Subtract one `pg_lsn` from another and you get a count of bytes as a `numeric`. Subtract the zero position and you get the distance from the start of the log, which on a cluster this young is the size of everything `initdb` and our own statements have written so far.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select (pg_current_wal_lsn() - '0/0'::pg_lsn)::bigint as bytes_from_the_start, pg_typeof(pg_current_wal_lsn() - '0/0'::pg_lsn) as the_difference_type, pg_size_pretty((pg_current_wal_lsn() - '0/0'::pg_lsn)::bigint) as the_same_in_units"
 bytes_from_the_start | the_difference_type | the_same_in_units 
----------------------+---------------------+-------------------
             24534416 | numeric             | 23 MB
(1 row)
```

The type supports what you would expect of a number: it orders, you can add an integer number of bytes to it, and there is a function that subtracts two of them and keeps the sign. A replication lag in bytes is that function with two positions in it, and nothing more.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select '0/1000000'::pg_lsn < '0/2000000'::pg_lsn as it_orders, '0/1000000'::pg_lsn + 4096 as you_can_add, pg_wal_lsn_diff('0/2000000', '0/1000000') as the_distance, pg_wal_lsn_diff('0/1000000', '0/2000000') as the_other_way"
 it_orders | you_can_add | the_distance | the_other_way 
-----------+-------------+--------------+---------------
 t         | 0/1001000   |     16777216 |     -16777216
(1 row)
```

The cheapest way to feel what the number counts is to read it before and after one statement. A table, a warm up row so the first row's page allocation is not in the measurement, and then one insert.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "create table wl_t(id int primary key, note text) with (autovacuum_enabled = false)" && $Q -tAc "insert into wl_t values (1, 'warm up')" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "insert into wl_t values (2, 'one row')" && A2=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "select '$A1' as before, '$A2' as after, '$A2'::pg_lsn - '$A1'::pg_lsn as bytes_one_row_cost"
CREATE TABLE
INSERT 0 1
INSERT 0 1
0/1799778|0/1799828|176
```

That is the whole of the units question. The distance between two LSNs is the number of bytes of log the server wrote between them, headers and all.

## A segment name is three numbers

The file an LSN falls in has a name made of three eight digit hexadecimal numbers, and there are functions that give you the name and the offset inside it.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select pg_walfile_name(pg_current_wal_lsn()) as the_file, (pg_walfile_name_offset(pg_current_wal_lsn())).*"
         the_file         |        file_name         | file_offset 
--------------------------+--------------------------+-------------
 000000010000000000000001 | 000000010000000000000001 |     7968808
(1 row)
```

Cut the name into its three parts and the first is the timeline, which starts at 1 and goes up by one every time a recovery promotes a new history. The second is the high half of the LSN, and the third is which 16 MB segment inside that half. Twenty four characters, three numbers, no separators.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "select substr(pg_walfile_name(pg_current_wal_lsn()), 1, 8) as the_timeline, substr(pg_walfile_name(pg_current_wal_lsn()), 9, 8) as the_log, substr(pg_walfile_name(pg_current_wal_lsn()), 17, 8) as the_segment, length(pg_walfile_name(pg_current_wal_lsn())) as hex_digits"
00000001|00000000|00000001|24
```

The same name by arithmetic. Divide the byte offset by the segment size and you have how many segments the cluster has used; the remainder is the offset inside the current one, which is exactly what the offset function returned above.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select b::bigint as bytes, (b / 16777216)::bigint as segments_from_the_start, (b % 16777216)::bigint as offset_in_the_segment from (select pg_current_wal_lsn() - '0/0'::pg_lsn as b) s"
  bytes   | segments_from_the_start | offset_in_the_segment 
----------+-------------------------+-----------------------
 24746024 |                       1 |               7968808
(1 row)
```

Built by hand from the three numbers, using the fact that the high half advances every 4294967296 bytes and the segment number is the rest divided by 16777216. It agrees with the function, which is the point of doing it once.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select lpad(to_hex(1), 8, '0') || lpad(to_hex((b / 4294967296)::bigint), 8, '0') || lpad(to_hex(((b % 4294967296) / 16777216)::bigint), 8, '0') as built_by_hand, pg_walfile_name(l) as the_function from (select pg_current_wal_lsn() as l, pg_current_wal_lsn() - '0/0'::pg_lsn as b) s"
      built_by_hand       |       the_function       
--------------------------+--------------------------
 000000010000000000000001 | 000000010000000000000001
(1 row)
```

## Which segment an LSN falls in

Six positions chosen to show the edges. The first segment of a log is `00`, the last is `FF`, and the next byte after `0/FFFFFFFF` starts a new high half rather than a new segment of the old one.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select l as the_position, pg_walfile_name(l) as the_segment_it_falls_in from (values ('0/0'::pg_lsn), ('0/1000000'), ('0/FF000000'), ('0/FFFFFFFF'), ('1/0'), ('1/1000000')) v(l)"
 the_position | the_segment_it_falls_in  
--------------+--------------------------
 0/0          | 000000010000000000000000
 0/1000000    | 000000010000000000000001
 0/FF000000   | 0000000100000000000000FF
 0/FFFFFFFF   | 0000000100000000000000FF
 1/0          | 000000010000000100000000
 1/1000000    | 000000010000000100000001
(6 rows)
```

That is why there are 256 segments in one log: 4 GB of log divided by 16 MB of segment. The second number in a segment name therefore moves once every four gigabytes of writing, and the third counts 0 to 255 inside it.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "select 4294967296 / 16777216 as segments_in_one_log, pg_size_pretty(16777216::bigint) as one_segment, pg_size_pretty(4294967296::bigint) as one_log, current_setting('wal_segment_size') as the_setting"
256|16 MB|4096 MB|16MB
```

## The directory

`pg_wal` holds the segments, one subdirectory for the archiver's marker files, and one for the incremental backup summaries the `[[backup-and-restore]]` module uses. One segment, 16777216 bytes, pre allocated in full.

```console runnable
$ cd /home/learner/lab/wl && ls pgd/pg_wal | sort && echo "---" && ls -l pgd/pg_wal | awk 'NR>1 {print $5, $9}' | sort -k2
000000010000000000000001
archive_status
summaries
---
16777216 000000010000000000000001
4096 archive_status
4096 summaries
```

Nothing is waiting to be archived and nothing has been archived, because the server has not finished a segment yet. The directory is 17 MB for a cluster holding two rows, which is the floor rather than a leak.

```console runnable
$ cd /home/learner/lab/wl && echo "waiting to be archived: $(ls pgd/pg_wal/archive_status | wc -l)" && echo "archived so far: $(ls arch | wc -l)" && du -sh pgd/pg_wal | cut -f1
waiting to be archived: 0
archived so far: 0
17M
```

## A switch and a checkpoint

`pg_switch_wal()` closes the current segment early and returns the position where it stopped. The next write goes to the next name, the archiver copies the closed file out, and a marker file with `.done` in its name records that it got there. An archive command that fails leaves a `.ready` marker instead, and segments pile up until it succeeds, which is the usual cause of a full `pg_wal`.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select pg_switch_wal() as the_end_of_the_old_segment" && $Q -tAc "select pg_walfile_name(pg_current_wal_lsn()) as the_segment_it_writes_now" && for I in 1 2 3 4 5 6 7 8 9 10; do test -z "$(ls pgd/pg_wal/archive_status | grep ready)" && break; sleep 1; done; ls arch | sort && ls pgd/pg_wal/archive_status | sort
 the_end_of_the_old_segment 
----------------------------
 0/1799840
(1 row)

000000010000000000000002
000000010000000000000001
000000010000000000000001.done
```

The segments themselves are recycled rather than deleted. Immediately after the switch there is still one file, because the server renamed the old one to a future name and is writing into it. One checkpoint later there are two, held ready for the writing to come. A quiet cluster therefore keeps a steady number of files rather than growing one per switch.

```console runnable
$ cd /home/learner/lab/wl && ls pgd/pg_wal | grep -v "archive_status\|summaries" | sort && echo "--- one checkpoint later ---" && psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres -tAc "checkpoint" && ls pgd/pg_wal | grep -v "archive_status\|summaries" | sort
000000010000000000000001
--- one checkpoint later ---
CHECKPOINT
000000010000000000000002
000000010000000000000003
```

## Reading the records

`pg_walinspect` is a contrib extension with four functions: one record by position, every record in a range, statistics for a range, and the blocks those records refer to. Two of them are the whole lesson from here on.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "create extension pg_walinspect" && $Q -c "select proname, pg_get_function_result(oid) like 'SETOF%' as set_returning, array_length(string_to_array(pg_get_function_arguments(oid), ','), 1) as arguments from pg_proc where pronamespace = 'public'::regnamespace order by 1"
CREATE EXTENSION
         proname         | set_returning | arguments 
-------------------------+---------------+-----------
 pg_get_wal_block_info   | t             |        23
 pg_get_wal_record_info  | f             |        12
 pg_get_wal_records_info | t             |        13
 pg_get_wal_stats        | t             |        12
(4 rows)
```

One insert is three records. The heap gets the row, the index gets the key, and the transaction gets a commit record of 34 bytes. The `description` of a commit record carries a timestamp, so the reading masks it.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "insert into wl_t values (3, 'warm up again')" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "insert into wl_t values (4, 'four')" && A2=$($Q -tAc "select pg_current_wal_lsn()") && $Q -c "select start_lsn, end_lsn, xid, resource_manager, record_type, record_length, main_data_length, fpi_length, regexp_replace(description, '[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.+]*', 'TTTTT') as description from pg_get_wal_records_info('$A1', '$A2')"
INSERT 0 1
INSERT 0 1
 start_lsn |  end_lsn  | xid | resource_manager | record_type | record_length | main_data_length | fpi_length |     description     
-----------+-----------+-----+------------------+-------------+---------------+------------------+------------+---------------------
 0/203D810 | 0/203D850 | 757 | Heap             | INSERT      |            64 |                3 |          0 | off: 4, flags: 0x00
 0/203D850 | 0/203D890 | 757 | Btree            | INSERT_LEAF |            64 |                2 |          0 | off: 4
 0/203D890 | 0/203D8B8 | 757 | Transaction      | COMMIT      |            34 |                8 |          0 | TTTTT
(3 rows)
```

The single record form takes one position and reports the block it refers to as a database, a relation file number and a block number. That is the same triple the data directory lesson used to find a file, which is how recovery knows which page to apply a record to without knowing any table name.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "insert into wl_t values (5, 'five')" && $Q -c "select start_lsn, end_lsn, prev_lsn, xid, resource_manager, record_type, record_length, block_ref from pg_get_wal_record_info('$A1')"
INSERT 0 1
 start_lsn |  end_lsn  | prev_lsn  | xid | resource_manager | record_type | record_length |                  block_ref                  
-----------+-----------+-----------+-----+------------------+-------------+---------------+---------------------------------------------
 0/203D8B8 | 0/203D8F8 | 0/203D890 | 758 | Heap             | INSERT      |            64 | blkref #0: rel 1663/5/16384 fork main blk 0
(1 row)
```

## What a statement writes

A hundred rows in one statement, grouped by what wrote them. Every row is a record of its own in the heap and another in the index, and the whole statement is one commit record. The bytes the statement cost, measured as the distance between the two positions, is slightly more than the sum of the record lengths because of record headers and page boundaries inside the log.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "insert into wl_t select g, 'batch' from generate_series(6,105) g" && A2=$($Q -tAc "select pg_current_wal_lsn()") && $Q -c "select resource_manager, record_type, count(*) as records, sum(record_length) as bytes, sum(fpi_length) as of_that_in_full_pages from pg_get_wal_records_info('$A1', '$A2') group by 1, 2 order by 3 desc" && $Q -tAc "select '$A2'::pg_lsn - '$A1'::pg_lsn as bytes_the_statement_wrote"
INSERT 0 100
 resource_manager | record_type | records | bytes | of_that_in_full_pages 
------------------+-------------+---------+-------+-----------------------
 Heap             | INSERT      |     100 |  6500 |                     0
 Btree            | INSERT_LEAF |     100 |  6400 |                     0
 Transaction      | COMMIT      |       1 |    34 |                     0
(3 rows)

13688
```

The block form of the same range says which pages those records touch, and the two file numbers are the table and its index. The block data is the bytes recovery would copy into the page.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "insert into wl_t values (206, 'block info')" && A2=$($Q -tAc "select pg_current_wal_lsn()") && $Q -c "select block_id, reldatabase, relfilenode, relforknumber, relblocknumber, resource_manager, record_type, block_data_length, block_fpi_length, description from pg_get_wal_block_info('$A1', '$A2')" && $Q -tAc "select pg_relation_filenode('wl_t') as the_table_file_number, pg_relation_filenode('wl_t_pkey') as the_index_file_number, oid::int as the_database_oid from pg_database where datname = current_database()"
INSERT 0 1
 block_id | reldatabase | relfilenode | relforknumber | relblocknumber | resource_manager | record_type | block_data_length | block_fpi_length |      description      
----------+-------------+-------------+---------------+----------------+------------------+-------------+-------------------+------------------+-----------------------
        0 |           5 |       16384 |             0 |              0 | Heap             | INSERT      |                21 |                0 | off: 106, flags: 0x00
        0 |           5 |       16390 |             0 |              1 | Btree            | INSERT_LEAF |                16 |                0 | off: 106
(2 rows)

16384|16390|5
```

The same record read as bytes and as text. The row we inserted is in there in plain sight, which is worth seeing once: the log holds the new version of the data, not a description of the statement that made it.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "insert into wl_t values (207, 'readable')" && A2=$($Q -tAc "select pg_current_wal_lsn()") && $Q -c "select record_type, block_data_length, encode(block_data, 'hex') as the_bytes, encode(block_data, 'escape') as the_same_as_text from pg_get_wal_block_info('$A1', '$A2') where resource_manager = 'Heap'"
INSERT 0 1
 record_type | block_data_length |               the_bytes                |                   the_same_as_text                   
-------------+-------------------+----------------------------------------+------------------------------------------------------
 INSERT      |                19 | 020002081800cf000000137265616461626c65 | \x02\000\x02\x08\x18\000\317\000\000\000\x13readable
(1 row)
```

## The first write to a page after a checkpoint

Here is the number that surprises people. A checkpoint, then one update of one row, and the log takes 4944 bytes for a change of 81.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "checkpoint" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "update wl_t set note = 'changed once' where id = 1" && A2=$($Q -tAc "select pg_current_wal_lsn()") && $Q -c "select resource_manager, record_type, record_length, fpi_length from pg_get_wal_records_info('$A1', '$A2')" && $Q -tAc "select '$A2'::pg_lsn - '$A1'::pg_lsn as bytes_one_update_cost"
CHECKPOINT
UPDATE 1
 resource_manager | record_type  | record_length | fpi_length 
------------------+--------------+---------------+------------
 XLOG             | FPI_FOR_HINT |          4789 |       4740
 Heap             | HOT_UPDATE   |            81 |          0
 Transaction      | COMMIT       |            34 |          0
(3 rows)

4944
```

The large record is a whole page. With page checksums on, a page cannot be written out in a half torn state and trusted again, so the first time a page is modified after a checkpoint the server logs the entire 8192 bytes of it, minus the unused hole in the middle. Recovery can then put the page back from the log rather than trusting whatever a crash left on disk. In this reading the image arrives as its own record, `FPI_FOR_HINT`, because the thing that touched the page first was the hint bit write the read performed, and the update that followed found the page already covered.

The same statement again, with no checkpoint in between, is 128 bytes.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "update wl_t set note = 'changed twice' where id = 1" && A2=$($Q -tAc "select pg_current_wal_lsn()") && $Q -c "select resource_manager, record_type, record_length, fpi_length from pg_get_wal_records_info('$A1', '$A2')" && $Q -tAc "select '$A2'::pg_lsn - '$A1'::pg_lsn as bytes_the_second_update_cost"
UPDATE 1
 resource_manager | record_type | record_length | fpi_length 
------------------+-------------+---------------+------------
 Heap             | HOT_UPDATE  |            82 |          0
 Transaction      | COMMIT      |            34 |          0
(2 rows)

128
```

That is the shape of every write heavy workload on this server. Immediately after a checkpoint the log is full of page images, and the further you get from the checkpoint the cheaper each change becomes. It is also why `checkpoint_timeout` is a trade rather than a tuning knob: checkpoint more often and you pay for more images, checkpoint less often and recovery has more to replay.

The three settings behind it. Full page writes are on, hint bit logging is off, and page checksums are on, which is the default in this version and is why the hint bit write had to be logged at all.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select current_setting('full_page_writes') as full_page_writes, current_setting('wal_log_hints') as wal_log_hints, data_page_checksum_version as checksums, database_block_size as page_size from pg_control_init()"
 full_page_writes | wal_log_hints | checksums | page_size 
------------------+---------------+-----------+-----------
 on               | off           |         1 |      8192
(1 row)
```

## The same range by resource manager

`pg_get_wal_stats` is the summary view of a range: how many records each resource manager wrote, how many bytes of records, how many bytes of page images, and what share of each it is. The column to watch in a real cluster is `fpi_size`, because a large share there means the range you measured sat right after a checkpoint.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && A1=$($Q -tAc "select pg_current_wal_lsn()") && $Q -tAc "checkpoint" && $Q -tAc "update wl_t set note = 'changed again' where id = 2" && A2=$($Q -tAc "select pg_current_wal_lsn()") && $Q -c "select \"resource_manager/record_type\" as what, count, round(count_percentage::numeric, 1) as count_pct, record_size, fpi_size, round(fpi_size_percentage::numeric, 1) as fpi_pct, combined_size from pg_get_wal_stats('$A1', '$A2') where count > 0 order by combined_size desc"
CHECKPOINT
UPDATE 1
    what     | count | count_pct | record_size | fpi_size | fpi_pct | combined_size 
-------------+-------+-----------+-------------+----------+---------+---------------
 XLOG        |     3 |      50.0 |         193 |     4844 |   100.0 |          5037
 Heap        |     1 |      16.7 |          82 |        0 |     0.0 |            82
 Standby     |     1 |      16.7 |          50 |        0 |     0.0 |            50
 Transaction |     1 |      16.7 |          34 |        0 |     0.0 |            34
(4 rows)
```

A third argument of `true` splits the same reading by record type rather than by resource manager, which is how you find out that a range was mostly index leaf inserts, or mostly page images, or mostly commits.

## The checkpoint and the replay distance

A checkpoint writes every dirty page out and then records one position: the point from which recovery would have to start. That position is the redo location, and it is older than the checkpoint record itself because the checkpoint had to begin somewhere.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select checkpoint_lsn, redo_lsn, redo_wal_file, timeline_id, prev_timeline_id, full_page_writes, next_xid from pg_control_checkpoint()"
 checkpoint_lsn | redo_lsn  |      redo_wal_file       | timeline_id | prev_timeline_id | full_page_writes | next_xid 
----------------+-----------+--------------------------+-------------+------------------+------------------+----------
 0/2042530      | 0/20424D8 | 000000010000000000000002 |           1 |                1 | t                | 0:764
(1 row)
```

The distance from the redo location to the current position is how much log a crash would have to replay. Insert some rows and it grows; run a checkpoint and it collapses to almost nothing. That subtraction is the honest answer to how long a crash recovery would take, and it is the reason `max_wal_size` exists: it is a budget for that distance. The `[[durability-and-recovery]]` module is the whole story.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select redo_lsn, pg_current_wal_lsn() as now_at, pg_current_wal_lsn() - redo_lsn as bytes_recovery_would_replay from pg_control_checkpoint()" && $Q -tAc "checkpoint" && $Q -c "select redo_lsn, pg_current_wal_lsn() as now_at, pg_current_wal_lsn() - redo_lsn as bytes_recovery_would_replay from pg_control_checkpoint()"
 redo_lsn  |  now_at   | bytes_recovery_would_replay 
-----------+-----------+-----------------------------
 0/20424D8 | 0/2043948 |                        5232
(1 row)

CHECKPOINT
 redo_lsn  |  now_at   | bytes_recovery_would_replay 
-----------+-----------+-----------------------------
 0/2044AA0 | 0/2044B70 |                         208
(1 row)
```

## The control file

`pg_controldata` prints the one page file that recovery reads first. Fifty one lines, of which six are about this log: where recovery would start, the level, the hint setting, the sender limit, the block size and the segment size.

```console runnable
$ cd /home/learner/lab/wl && pg_controldata -D pgd | wc -l && pg_controldata -D pgd | grep -E "WAL|wal"
51
Latest checkpoint's REDO WAL file:    000000010000000000000002
wal_level setting:                    replica
wal_log_hints setting:                off
max_wal_senders setting:              10
WAL block size:                       8192
Bytes per WAL segment:                16777216
```

The lines that move. The cluster state is what recovery reads to decide whether it needs to do anything, and the three positions are the same ones the function reported, written down where a server that is not running can still find them.

```console runnable
$ cd /home/learner/lab/wl && pg_controldata -D pgd | grep -E "state|checkpoint location|REDO location|TimeLineID|Time of latest checkpoint|NextXID" | sed -E 's/(Time of latest checkpoint:).*/\1 <masked>/'
Database cluster state:               in production
Latest checkpoint location:           0/2044AF8
Latest checkpoint's REDO location:    0/2044AA0
Latest checkpoint's TimeLineID:       1
Latest checkpoint's PrevTimeLineID:   1
Latest checkpoint's NextXID:          0:765
Time of latest checkpoint: <masked>
```

The same file from SQL, in four functions. The system one carries the two version numbers and the system identifier, which is a random number a standby compares against to prove it is a copy of this cluster and not a different one.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select * from pg_control_system()" | sed -E 's/[0-9]{15,}/NNNNNNNNNNNNNNNNNNN/g; s/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:+]+/<masked>/g'
 pg_control_version | catalog_version_no |  system_identifier  | pg_control_last_modified 
--------------------+--------------------+---------------------+--------------------------
               1800 |          202506291 | NNNNNNNNNNNNNNNNNNN | <masked>
(1 row)
```

The init one carries the constants the on disk format depends on, which the data directory lesson used for the segment size and the TOAST chunk size. Two of them are the arithmetic of this lesson: 8192 bytes per log block and 16777216 bytes per segment.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select max_data_alignment, database_block_size, blocks_per_segment, wal_block_size, bytes_per_wal_segment, max_toast_chunk_size from pg_control_init()"
 max_data_alignment | database_block_size | blocks_per_segment | wal_block_size | bytes_per_wal_segment | max_toast_chunk_size 
--------------------+---------------------+--------------------+----------------+-----------------------+----------------------
                  8 |                8192 |             131072 |           8192 |              16777216 |                 1996
(1 row)
```

The recovery one is all zeros on a cluster that has never recovered, and the timeline is 1 with no history files in `pg_wal`. Both change in the next section.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -c "select * from pg_control_recovery()" && $Q -tAc "select timeline_id as the_timeline_now from pg_control_checkpoint()" && echo "history files in pg_wal: $(ls pgd/pg_wal | grep -c history)"
 min_recovery_end_lsn | min_recovery_end_timeline | backup_start_lsn | backup_end_lsn | end_of_backup_record_required 
----------------------+---------------------------+------------------+----------------+-------------------------------
 0/0                  |                         0 | 0/0              | 0/0            | f
(1 row)

1
history files in pg_wal: 0
```

## A backup and a point in time

The rest of the lesson is one exercise: take a copy of this cluster, keep writing to the original, and then bring the copy up at a chosen transaction rather than at the end. Three batches of rows, each in a transaction of its own, so there is something to aim at.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "create table wl_batches(id int, batch text) with (autovacuum_enabled = false)" && $Q -tAc "insert into wl_batches select g, 'before the backup' from generate_series(1,100) g" && $Q -tAc "select count(*) as rows_before_the_backup from wl_batches"
CREATE TABLE
INSERT 0 100
100
```

`pg_basebackup` copies the data directory while the server is running. The file it leaves behind, `backup_label`, names the position recovery must start from and the segment that position is in, which is the first thing to read when a restore refuses to start.

```console runnable
$ cd /home/learner/lab/wl && pg_basebackup -h /home/learner/lab/wl -p 5496 -U learner -D copy -X stream > /dev/null 2>&1 && echo "the backup is taken, $(ls copy | wc -l) entries in it" && cat copy/backup_label | sed -E 's/(START TIME:|LABEL:).*/\1 <masked>/'
the backup is taken, 24 entries in it
START WAL LOCATION: 0/3000028 (file 000000010000000000000003)
CHECKPOINT LOCATION: 0/3000080
BACKUP METHOD: streamed
BACKUP FROM: primary
START TIME: <masked>
LABEL: <masked>
START TIMELINE: 1
```

Two more batches after the backup. Each one reports the transaction that wrote it, and the middle one is the target: we want the copy to hold the first two batches and not the third.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "insert into wl_batches select g, 'after the backup' from generate_series(101,200) g" && $Q -tAc "insert into wl_batches select g, 'later still' from generate_series(201,300) g" && $Q -c "select batch, count(*), min(xmin::text::bigint) as the_transaction_that_wrote_it from wl_batches group by batch order by 3"
INSERT 0 100
INSERT 0 100
       batch       | count | the_transaction_that_wrote_it 
-------------------+-------+-------------------------------
 before the backup |   100 |                           766
 after the backup  |   100 |                           767
 later still       |   100 |                           768
(3 rows)
```

A switch, so that every segment the target needs is closed and archived. The archive now holds four segments and one `.backup` file, whose name is the segment the backup started in plus the offset inside it.

```console runnable
$ cd /home/learner/lab/wl && Q="psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres" && $Q -tAc "select pg_switch_wal() as the_switch" && for I in 1 2 3 4 5 6 7 8 9 10; do test -z "$(ls pgd/pg_wal/archive_status | grep ready)" && break; sleep 1; done; ls arch | sort && echo "still waiting: $(ls pgd/pg_wal/archive_status | grep -c ready)"
0/40059B8
000000010000000000000001
000000010000000000000002
000000010000000000000003
000000010000000000000003.00000028.backup
000000010000000000000004
still waiting: 0
```

That file is the backup's own record: where it started, where it stopped, which checkpoint it used, and which timeline it was taken on. A restore reads `backup_label` from the copy and this file is the archived twin of it.

```console runnable
$ cd /home/learner/lab/wl && cat arch/*.backup | sed -E 's/(START TIME:|LABEL:|STOP TIME:).*/\1 <masked>/'
START WAL LOCATION: 0/3000028 (file 000000010000000000000003)
STOP WAL LOCATION: 0/3000120 (file 000000010000000000000003)
CHECKPOINT LOCATION: 0/3000080
BACKUP METHOD: streamed
BACKUP FROM: primary
START TIME: <masked>
LABEL: <masked>
START TIMELINE: 1
STOP TIME: <masked>
STOP TIMELINE: 1
```

Now the recovery itself. Read the target transaction out of the table, stop the original server so that only one cluster is archiving into our folder, and write four settings into the copy: how to fetch a segment from the archive, which transaction to stop after, whether to include it, and what to do when it gets there. The signal file is what makes the server start in recovery at all.

```console runnable
$ cd /home/learner/lab/wl && XT=$(psql -w -X -h /home/learner/lab/wl -p 5496 -d postgres -tAc "select min(xmin::text::bigint) from wl_batches where batch = 'after the backup'") && echo "the target transaction is $XT" && pg_ctl -D pgd -m fast stop > /dev/null && printf '%s\n' "port = 5497" "restore_command = 'cp /home/learner/lab/wl/arch/%f %p'" "recovery_target_xid = '$XT'" "recovery_target_inclusive = on" "recovery_target_action = 'promote'" >> copy/postgresql.conf && touch copy/recovery.signal && tail -5 copy/postgresql.conf
the target transaction is 767
port = 5497
restore_command = 'cp /home/learner/lab/wl/arch/%f %p'
recovery_target_xid = '767'
recovery_target_inclusive = on
recovery_target_action = 'promote'
```

Before it starts, the copy's control file still says `in production` with the backup's checkpoint location in it. That is expected: what makes this directory recover is the two files beside it, not the state in the control file.

```console runnable
$ cd /home/learner/lab/wl && pg_controldata -D copy | grep -E "Database cluster state|Latest checkpoint location" && ls copy/backup_label copy/recovery.signal && grep CHECKPOINT copy/backup_label
Database cluster state:               in production
Latest checkpoint location:           0/3000080
copy/backup_label
copy/recovery.signal
CHECKPOINT LOCATION: 0/3000080
```

## The recovery and the new timeline

It starts, replays, stops at the transaction we asked for, promotes itself and begins accepting connections.

```console runnable
$ cd /home/learner/lab/wl && pg_ctl -D copy -l copy.log start > /dev/null 2>&1; for I in 1 2 3 4 5 6 7 8 9 10 11 12; do pg_isready -h /home/learner/lab/wl -p 5497 -q && break; sleep 1; done; pg_isready -h /home/learner/lab/wl -p 5497
/home/learner/lab/wl:5497 - accepting connections
```

The table holds the first two batches and not the third, and the server is no longer in recovery. That is a point in time restore, and the point was a transaction id rather than a clock reading because a transaction id is exact.

```console runnable
$ cd /home/learner/lab/wl && psql -w -X -h /home/learner/lab/wl -p 5497 -d postgres -c "select batch, count(*) from wl_batches group by batch order by 1" && psql -w -X -h /home/learner/lab/wl -p 5497 -d postgres -tAc "select count(*) as rows_recovered, pg_is_in_recovery() as still_recovering from wl_batches"
       batch       | count 
-------------------+-------
 after the backup  |   100
 before the backup |   100
(2 rows)

200|f
```

Here is the part that catches people out. The restored cluster is on timeline 2, its previous timeline was 1, and every segment it writes from now on has `00000002` as the first eight characters of its name. The timeline exists so that the log the copy writes after promotion cannot be confused with the log the original wrote after the same position, because those are two different futures from one past.

```console runnable
$ cd /home/learner/lab/wl && psql -w -X -h /home/learner/lab/wl -p 5497 -d postgres -c "select timeline_id, prev_timeline_id, redo_wal_file from pg_control_checkpoint()" && psql -w -X -h /home/learner/lab/wl -p 5497 -d postgres -tAc "select pg_walfile_name(pg_current_wal_lsn()) as the_segment_it_writes_now, pg_current_wal_lsn() as at"
 timeline_id | prev_timeline_id |      redo_wal_file       
-------------+------------------+--------------------------
           2 |                1 | 000000020000000000000004
(1 row)

000000020000000000000004|0/40034A8
```

Its `pg_wal` shows both: one segment of timeline 1, restored from the archive to be replayed, and the segments of timeline 2 it is writing itself. The history file is three fields, and it says where timeline 2 branched off and why.

```console runnable
$ cd /home/learner/lab/wl && ls copy/pg_wal | grep -v "archive_status\|summaries" | sort && echo "--- the history file, tabs shown as spaces ---" && tr '\011' ' ' < copy/pg_wal/00000002.history
000000010000000000000004
00000002.history
000000020000000000000004
000000020000000000000005
--- the history file, tabs shown as spaces ---
1 0/4003430 after transaction 767
```

The log of the recovery, line by line, is the clearest account of the mechanism anywhere in this server. It names the redo LSN from the backup label, the segments it fetched from the archive, the target, the point at which the copy became consistent, the commit it stopped after, and the new timeline it chose.

```console runnable
$ cd /home/learner/lab/wl && grep -E "starting backup recovery|restored log file|starting point-in-time|redo starts|consistent recovery|recovery stopping|redo done|selected new timeline|archive recovery complete" copy.log | sed -E 's/time [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:.+]+/time <masked>/; s/system usage.*/system usage <masked>/'
LOG:  starting backup recovery with redo LSN 0/3000028, checkpoint LSN 0/3000080, on timeline ID 1
LOG:  restored log file "000000010000000000000003" from archive
LOG:  starting point-in-time recovery to XID 767
LOG:  redo starts at 0/3000028
LOG:  restored log file "000000010000000000000004" from archive
LOG:  consistent recovery state reached at 0/3000120
LOG:  recovery stopping after commit of transaction 767, time <masked>
LOG:  redo done at 0/4003408 system usage <masked>
LOG:  selected new timeline ID: 2
LOG:  archive recovery complete
```

The archive now holds the history file too, which is how a second restore from the same archive would learn that timeline 2 exists and where it starts.

```console runnable
$ cd /home/learner/lab/wl && for I in 1 2 3 4 5; do test -f arch/00000002.history && break; sleep 1; done; ls arch | sort && echo "files of the new timeline: $(ls arch | grep -c '^00000002')"
000000010000000000000001
000000010000000000000002
000000010000000000000003
000000010000000000000003.00000028.backup
000000010000000000000004
00000002.history
files of the new timeline: 1
```

And a switch on the restored cluster puts a timeline 2 segment into the archive beside the timeline 1 ones. Two futures, one folder, told apart by the first eight characters of a file name. The `[[replication]]` module is the same mechanism with a standby following the stream instead of a recovery reading it from a folder.

```console runnable
$ cd /home/learner/lab/wl && psql -w -X -h /home/learner/lab/wl -p 5497 -d postgres -tAc "select pg_switch_wal() as the_switch" && for I in 1 2 3 4 5 6 7 8 9 10; do test -z "$(ls copy/pg_wal/archive_status | grep ready)" && break; sleep 1; done; ls arch | grep "^00000002" | sort
0/400DC38
00000002.history
000000020000000000000004
```

## Clearing up

Stop the restored cluster, remove the folder, and leave the node with the nine processes the course cluster started with.

```console runnable
$ cd /home/learner/lab/wl && pg_ctl -D copy -m fast stop > /dev/null && echo "the restored cluster is stopped" && rm -rf pgd copy arch initdb.log lab.log copy.log && cd /home/learner/lab && rmdir /home/learner/lab/wl && echo "both clusters and the folder are gone" && pgrep -c postgres
the restored cluster is stopped
both clusters and the folder are gone
9
```

## MySQL

That engine has two logs and they do different jobs. The redo log is the crash recovery one, and it is a fixed capacity ring inside the data directory rather than a growing series of segments: 32 MB here, and when it fills, the oldest end is overwritten once the pages it describes have been written out. The binary log is the other one, and it is the replication and point in time one, written as numbered files whose contents are statements or row changes rather than page images.

```console runnable
$ mysql learner -N -e "select @@innodb_redo_log_capacity as redo_capacity, @@innodb_redo_log_capacity div 1024 div 1024 as redo_megabytes, @@innodb_page_size as page_size, @@log_bin as the_binary_log_is_on, @@log_bin_basename as binary_log_basename"
33554432	32	16384	1	/var/lib/mysql/binlog
```

The settings beside them. Row format, a flush per commit on both logs, no global transaction ids, and a thirty day expiry on the binary log. The first two are the durability trade that `innodb_flush_log_at_trx_commit` and `sync_binlog` name, and the `[[durability-and-recovery]]` module compares them with the setting here.

```console runnable
$ mysql learner -N -e "select @@binlog_format, @@sync_binlog, @@innodb_flush_log_at_trx_commit, @@gtid_mode, @@binlog_expire_logs_seconds"
ROW	1	1	OFF	2592000
```

The nearest thing to an LSN reading. `show engine innodb status` has a LOG section with the capacity, how much of it is in use, the log sequence number, and four positions that are this engine's equivalent of our three. Every number in it moves on every run, so the reading masks the digits and keeps the labels, which are the part worth knowing.

```console runnable
$ mysql learner -e "show engine innodb status\G" 2>&1 | grep -A 11 "^LOG$" | sed -E 's/[0-9]{4,}/NNNNNNN/g'
LOG
---
Log capacity                 NNNNNNN
Log capacity used            NNNNNNN
Log sequence number          NNNNNNN
Log buffer assigned up to    NNNNNNN
Log buffer completed up to   NNNNNNN
Log written up to            NNNNNNN
Log flushed up to            NNNNNNN
Added dirty pages up to      NNNNNNN
Pages flushed up to          NNNNNNN
Last checkpoint at           NNNNNNN
```

The binary log has a status statement whose field names are the useful part: a file, a position inside it, two filter lists, and the executed transaction set. The values move with every write.

```console runnable
$ mysql learner -e "show binary log status\G" 2>&1 | sed -E 's/:.*/:/' | tr -d ' '
***************************1.row***************************
File:
Position:
Binlog_Do_DB:
Binlog_Ignore_DB:
Executed_Gtid_Set:
```

The files themselves are numbered rather than named after a position, which is the first real difference: a name here does not tell you where in the stream you are, and you need the position column for that.

```console runnable
$ mysql learner -N -e "show binary logs" 2>&1 | awk '{print $1}' | sort
binlog.000001
binlog.000002
```

And there is no catalogue to read either of them from. Seventy eight tables in the information schema and not one with the word log in its name, and the files view lists tablespaces with no row for the redo log at all. One table in the whole server describes the redo log files, and it lives in the performance schema.

```console runnable
$ mysql learner -N -e "select count(*) as tables_in_information_schema, sum(table_name like '%log%') as mentioning_a_log from information_schema.tables where table_schema = 'information_schema'" && mysql learner -N -e "select file_name, file_type from information_schema.files order by 1" | head -3
78	0
./ibdata1	TABLESPACE
./ibtmp1	TEMPORARY
./mysql.ibd	TABLESPACE
```

The tooling is outside SQL. `mysqlbinlog` prints a binary log file as statements, the data directory is mode 700 owned by the server account, and the redo log directory inside it is not readable by anyone else, which is the practical difference from our `pg_waldump` and `pg_walinspect`: there the log is a file you parse, here part of it is a set of rows you can query.

```console runnable
$ which mysqlbinlog && mysqlbinlog --version && stat -c "%a %U %n" /var/lib/mysql && ls -d /var/lib/mysql/#innodb_redo 2>&1 | head -1
/usr/bin/mysqlbinlog
mysqlbinlog  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
700 mysql /var/lib/mysql
ls: cannot access '/var/lib/mysql/#innodb_redo': Permission denied
```

## SQLite

One file, one writer, and the choice between two completely different ways of being crash safe. The default is a rollback journal: the old contents of the pages a transaction changes are copied into a side file, the pages are changed in place, and the side file is deleted on commit. The other is a write ahead log, which is the shape this lesson has been reading all along.

Four hundred rows in the default mode, and there is one file on disk.

```console runnable
$ rm -rf /home/learner/lab/wq && mkdir -p /home/learner/lab/wq && cd /home/learner/lab/wq && stdbuf -oL sqlite3 wl.db "create table wl_q(id integer primary key, note text)" "insert into wl_q select value, 'row ' || value from generate_series(1,400)" "pragma journal_mode" "pragma page_count" ".shell ls"
delete
4
wl.db
```

Switch the journal mode to `wal` and write some more, and there are three. The main database, a `-wal` file holding frames of changed pages, and a `-shm` file which is the shared index into the log that lets several readers find the newest version of a page.

```console runnable
$ cd /home/learner/lab/wq && stdbuf -oL sqlite3 wl.db "pragma journal_mode = wal" "insert into wl_q select value, 'more ' || value from generate_series(401,800)" "pragma page_count" ".shell ls" ".shell stat -c '%s %n' wl.db wl.db-wal wl.db-shm"
wal
5
wl.db
wl.db-shm
wl.db-wal
16384 wl.db
16512 wl.db-wal
32768 wl.db-shm
```

The mode is recorded in the file itself: bytes 18 and 19 are the write and read format versions, and both become 2 when the database is in write ahead log mode. That is why the mode survives closing the connection, unlike almost every other pragma.

```console runnable
$ cd /home/learner/lab/wq && stdbuf -oL sqlite3 wl.db "pragma journal_mode" "pragma page_size" ".shell od -An -tx1 -N 2 -j 18 wl.db" ".shell ls"
wal
4096
 02 02
wl.db
wl.db-shm
wl.db-wal
```

The `-wal` file has a 32 byte header and then one frame per changed page, each frame being a 24 byte header and a page. The first sixteen bytes of the file header are the magic number, the format version, the page size and the checkpoint sequence; the eight after them are random salts. Divide what is left by page size plus 24 and you have the frame count.

```console runnable
$ cd /home/learner/lab/wq && stdbuf -oL sqlite3 wl.db "insert into wl_q select value, 'third ' || value from generate_series(801,1200)" ".shell od -An -tx1 -N 16 wl.db-wal" ".shell stat -c '%s %n' wl.db-wal wl.db" '.shell sh -c "echo $(( ($(stat -c %s wl.db-wal) - 32) / (4096 + 24) )) frames of one page and a 24 byte header"'
 37 7f 06 82 00 2d e2 18 00 00 10 00 00 00 00 00
20632 wl.db-wal
20480 wl.db
5 frames of one page and a 24 byte header
```

A checkpoint moves the frames back into the main database and, with `truncate`, leaves the log at zero bytes. The database file grows by what the log held, and the page count is the real one again. This is the same word as ours and the same idea: the log is ahead of the data file, and a checkpoint is what closes the gap.

```console runnable
$ cd /home/learner/lab/wq && stdbuf -oL sqlite3 wl.db "insert into wl_q select value, 'fourth ' || value from generate_series(1201,1600)" ".shell stat -c '%s %n' wl.db-wal wl.db" "pragma wal_checkpoint(truncate)" ".shell stat -c '%s %n' wl.db-wal wl.db" "pragma page_count"
20632 wl.db-wal
28672 wl.db
0|0|0
0 wl.db-wal
36864 wl.db
9
```

Two counters worth knowing. `data_version` changes when another connection has written, which is how a long lived reader finds out its cache is stale. The file change counter at bytes 24 to 27 does not move on a write ahead log commit, because in that mode the change is in the log rather than in the file.

```console runnable
$ cd /home/learner/lab/wq && stdbuf -oL sqlite3 wl.db "select count(*) as rows_in_the_table from wl_q" "pragma data_version" ".shell od -An -tx1 -N 4 -j 24 wl.db" ".shell ls"
1600
2
 00 00 00 06
wl.db
wl.db-shm
wl.db-wal
```

The journal mode has five file based values and the pragma reports what it actually set, which is not always what you asked for. `delete` removes the journal on commit, `truncate` shortens it to zero instead, `persist` leaves the header in place, and `memory` keeps it in memory and gives up crash safety for speed.

```console runnable
$ cd /home/learner/lab/wq && stdbuf -oL sqlite3 wl.db "pragma journal_mode = delete" "pragma journal_mode = truncate" "pragma journal_mode = persist" "pragma journal_mode = memory" "pragma journal_mode = delete" "pragma integrity_check" ".shell ls"
delete
truncate
persist
memory
delete
ok
wl.db
```

Three engines, three answers to the same question. This server writes one growing stream cut into 16 MB files, names a position by a byte offset, and keeps old files for archiving and replication. That engine writes a fixed size ring for recovery and a separate numbered series for replication, and exposes neither as rows. SQLite writes a side file per database, either the old pages or the new ones depending on the mode, and deletes it when the last connection closes cleanly.

```console runnable
$ cd /home/learner/lab && rm -rf /home/learner/lab/wq && echo "the sqlite folder is gone, folders of ours left: $(ls /home/learner/lab | grep "^w" | wc -l)" && pgrep -c postgres
the sqlite folder is gone, folders of ours left: 0
9
[exit 0]
```

```quiz
id: q-wl-what-an-lsn-counts
question: "Two LSNs are subtracted and the answer is 13688. What does that number count?"
options:
  - text: "Bytes of write ahead log written between the two positions, headers and all"
    correct: true
    explain: "An LSN is a byte offset into one continuous log stream. Subtracting two of them gives the distance in bytes, which is why a replication lag in megabytes is one subtraction and a cast."
  - text: "Records written between the two positions"
    why: "Records are counted by pg_get_wal_records_info, and in the lesson 201 records accounted for those 13688 bytes. The subtraction is in bytes."
  - text: "Pages of the table that changed"
    why: "Nothing in an LSN refers to a table. The number is a position in the log, and the log holds records for every relation in the cluster."
  - text: "Transactions committed between the two positions"
    why: "One commit record is 34 bytes. A distance of 13688 bytes covered one transaction in the lesson, so the two numbers are not related."
```
```quiz
id: q-wl-segment-name
question: "A segment is named 000000020000000000000004. What are the three parts?"
options:
  - text: "Timeline 2, the high half of the LSN 0, and segment 4 inside that half"
    correct: true
    explain: "Twenty four hexadecimal characters in three groups of eight: the timeline first, then the high 32 bits of the position, then which 16 MB segment inside it. The lesson built the same name by hand from the byte offset."
  - text: "Version 2, database 0, file 4"
    why: "Nothing in the name refers to a version or a database. The log is one stream for the whole cluster, with no per database division."
  - text: "Timeline 2, segment 0, offset 4"
    why: "The order is timeline, log, segment. The offset inside a segment is not in the name at all, which is why pg_walfile_name_offset returns it as a second column."
  - text: "The two halves of the LSN with a timeline appended"
    why: "The timeline is first, not last. The first eight characters are the part that changes after a promotion, which is what makes two futures distinguishable."
```
```quiz
id: q-wl-segments-per-log
question: "Why are there 256 segments with the same middle number before it increments?"
options:
  - text: "The middle number is the high 32 bits of the position, so it covers 4 GB, and 4 GB divided by 16 MB is 256"
    correct: true
    explain: "The segment size is a compile time constant recorded in the control file. With the default of 16777216 bytes, 4294967296 divided by 16777216 is 256, which is why the last segment of a log is FF."
  - text: "The segment number is one byte, so it stops at 255"
    why: "It is printed as eight hexadecimal characters like the others. The limit comes from the arithmetic of the position, not from the width of the field."
  - text: "A directory holds 256 files before the server opens another"
    why: "pg_wal holds as many files as the retention settings call for, and the lesson's cluster held one or two. File names are not assigned by directory capacity."
  - text: "256 is the number of segments a checkpoint covers"
    why: "A checkpoint covers whatever was written since the last one. The 256 is fixed arithmetic between the log size and the segment size."
```
```quiz
id: q-wl-switch
question: "What does pg_switch_wal() do, and what shows up afterwards?"
options:
  - text: "It closes the current segment early, so the next write goes to the next name and the archiver copies the closed file out"
    correct: true
    explain: "The function returns the position where the old segment stopped. In the lesson the archive then held the closed segment and archive_status held a marker with .done in its name."
  - text: "It flushes the log to disk and returns the flush position"
    why: "That is what a commit does, and pg_current_wal_flush_lsn reports it. A switch is about which file the writing goes into."
  - text: "It deletes the finished segment once it has been archived"
    why: "Finished segments are recycled rather than deleted: the server renames one to a future name and writes into it again, which is why a quiet cluster keeps a steady file count."
  - text: "It starts a new timeline"
    why: "A new timeline comes from a promotion, and it changes the first eight characters of every later name. A switch only moves to the next segment on the same timeline."
```
```quiz
id: q-wl-first-write-after-checkpoint
question: "One update of one row logged 4944 bytes, and the same update again logged 128. What happened?"
options:
  - text: "The first write to a page after a checkpoint logs the whole page, so recovery can restore it without trusting what a crash left on disk"
    correct: true
    explain: "That is a full page image. With full page writes on, the first modification of a page in each checkpoint interval carries the page minus its unused hole, and later changes to the same page carry only the change."
  - text: "The first update had to extend the file and the second did not"
    why: "Both updates fit in the page that was already there, and the table was one page before and after. The 4860 byte difference is one page image."
  - text: "The first update was a non HOT update and wrote an index entry"
    why: "Both were HOT updates, visible as HOT_UPDATE in both readings, and neither wrote an index record."
  - text: "The second update was not flushed yet, so its bytes had not been counted"
    why: "The position read after the statement is the write position, and the commit had already flushed. Both measurements are of the same kind."
```
```quiz
id: q-wl-replay-distance
question: "What is the distance between the redo location in the control file and the current write position?"
options:
  - text: "How much log a crash recovery would have to replay"
    correct: true
    explain: "The redo location is the point a checkpoint recorded as the place recovery must start from. In the lesson the distance grew with inserts and collapsed to 208 bytes after a checkpoint, which is what max_wal_size budgets."
  - text: "How much log is waiting to be archived"
    why: "That is the count of .ready markers in archive_status, and it moves in whole segments rather than bytes."
  - text: "How far behind a standby is"
    why: "That is the difference between the primary's position and the standby's, and it has nothing to do with the local checkpoint."
  - text: "How much space pg_wal will need before the next checkpoint"
    why: "It is a measure of what has already been written since the last checkpoint, not a forecast. The files themselves are recycled, so the directory size does not follow it."
```
```quiz
id: q-wl-control-file
question: "A server is not running. Which of these can you still read, and how?"
options:
  - text: "The cluster state, the redo location and the segment size, with pg_controldata on the data directory"
    correct: true
    explain: "The control file is one page that a starting server reads first, and pg_controldata prints it without starting anything. It is fifty one lines, and six of them are about the log."
  - text: "Nothing, because every one of those readings is a function call"
    why: "The functions read the same file, but the file is readable on its own. That is the whole point of keeping those numbers outside the catalogue."
  - text: "Only the version numbers, since the rest is in the catalogue"
    why: "The catalogue is inside a database that a stopped server cannot open. The positions, the state, the timeline and the format constants are all in the control file."
  - text: "All of it, with pg_waldump on the first segment"
    why: "pg_waldump reads log records. The control file is a different file with a different format, and the two are read by different tools."
```
```quiz
id: q-wl-timeline
question: "A copy of a cluster is recovered to a chosen transaction and promoted. What changes about the files it writes next?"
options:
  - text: "The first eight characters of every segment name become 00000002, and a history file records where it branched"
    correct: true
    explain: "A promotion increments the timeline so that the log the copy writes after the branch point cannot be confused with the log the original wrote from the same position. The history file names the previous timeline, the position and the reason."
  - text: "Nothing changes, since the copy continues the same stream"
    why: "Two servers writing different records at the same positions is exactly the confusion a timeline exists to prevent. The lesson's archive ended with both timelines side by side."
  - text: "The segment numbers restart at 1"
    why: "They continue from where recovery stopped. In the lesson the new timeline's first segment was number 4, the one the recovery ended in."
  - text: "The system identifier changes, so the copy is a different cluster"
    why: "The system identifier is kept, which is how a standby proves it is a copy of this cluster. The timeline is the part that moves."
```
```quiz
id: q-wl-other-engines
question: "Where do the other two engines keep what this server keeps in pg_wal?"
options:
  - text: "MySQL has a fixed size redo ring plus a separate numbered binary log; SQLite has a side file per database, deleted when the last connection closes cleanly"
    correct: true
    explain: "The redo log is 32 MB of overwritten ring for crash recovery, the binary log is the replication and point in time one, and neither is readable as rows. SQLite writes either the old pages into a rollback journal or the new ones into a -wal file, depending on the mode."
  - text: "Both have a directory of segments with the same three part names"
    why: "Only this server names files after a position and a timeline. MySQL numbers its binary logs, and SQLite names its journal after the database file."
  - text: "MySQL keeps it in the information schema, and SQLite in a system table"
    why: "Seventy eight information schema tables and not one with log in the name; the only table describing the redo files is in the performance schema. SQLite exposes the journal as a file, not a table."
  - text: "Neither has one, because both write pages in place"
    why: "Both are crash safe and both have a log to prove it. What differs is the shape of the log and whether SQL can read it."
```
## What to remember

An LSN is a byte offset into one continuous log stream for the whole cluster. Subtract two of them and you have a number of bytes.

A segment is 16 MB, fixed when initdb runs and recorded in the control file. Its name is three eight digit hexadecimal numbers: the timeline, the high half of the position, and which segment inside that half.

There are 256 segments in one log, because 4 GB divided by 16 MB is 256. The last one ends in FF.

A switch closes the current segment early so the archiver can copy it. Finished segments are recycled under future names rather than deleted.

The first change to a page after a checkpoint logs the whole page, minus its unused hole. Later changes to the same page log only the change, which is why one update cost 4944 bytes and the next cost 128.

A checkpoint records the position recovery would have to start from. The distance from there to the current position is how much log a crash would replay, and max_wal_size is the budget for it.

pg_controldata reads the control file without starting a server. It holds the cluster state, the positions, the timeline and the format constants, and the same numbers are available from four functions.

A point in time recovery needs the backup, the archive, a restore command and a target. The copy's control file still says in production until the signal file makes it recover.

Promoting increments the timeline, which changes the first eight characters of every later segment name and writes a history file saying where the branch was.

MySQL has a fixed size redo ring for recovery and a separate numbered binary log for replication, and exposes neither as rows. SQLite has one side file per database, holding the old pages or the new ones depending on the journal mode.

## Practical tasks

```task
id: p-wl-positions
title: "An LSN, a segment name and a switch of your own"
folder: /home/learner/lab/wl-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wl-t1
  cd /home/learner/lab/wl-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd arch
  rm -f positions.txt names.txt segments.txt records.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5492 with archiving on into arch, and write positions.txt with the port and the segment size, the three write positions with their type, the two halves of one LSN with the digit count, the distance from the zero position with its type and in units, the ordering and addition and both signed distances, and what one single row insert cost in bytes.
  2. Write names.txt with the segment name and offset for the current position, the three parts of the name and its length, the byte offset split into whole segments and a remainder, the name built by hand beside the function, the segment six chosen positions fall in, and the segments in one log with both sizes.
  3. Write segments.txt with the pg_wal listing and the sizes, the archive counts, a switch and the segment written after it, the archive and the marker file, and the segment listing before and after one checkpoint.
  4. Write records.txt with pg_walinspect and its version, the four functions with their shape, the records one insert wrote, one record with its block reference, a hundred rows grouped by type with the bytes the statement cost, the blocks one insert touched with the block data as text, and the two file numbers with the database oid.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the settings to pgd/postgresql.conf'
  - 'pg_walfile_name_offset returns a record, so write (pg_walfile_name_offset(x)).file_offset to get one column'
  - 'the high half advances every 4294967296 bytes and the segment number is the rest divided by 16777216'
  - 'create extension pg_walinspect first, then read pg_get_wal_records_info between two positions you captured'
solution: |
  cd /home/learner/lab/wl-t1
  W=/home/learner/lab/wl-t1
  mkdir -p $W/arch
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5492" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "checkpoint_timeout = '1h'" "archive_mode = on" "archive_command = 'cp %p $W/arch/%f'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5492 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5492 -d postgres"
  $Q -tAc "select current_setting('port') as the_port, current_setting('wal_segment_size') as the_segment_size" > positions.txt
  $Q -tAc "select pg_current_wal_lsn() as written, pg_current_wal_insert_lsn() as inserted, pg_current_wal_flush_lsn() as flushed, pg_typeof(pg_current_wal_lsn()) as the_type" >> positions.txt
  $Q -tAc "select split_part(pg_current_wal_lsn()::text, '/', 1) as before_the_slash, split_part(pg_current_wal_lsn()::text, '/', 2) as after_the_slash, length(split_part(pg_current_wal_lsn()::text, '/', 2)) as hex_digits_it_printed" >> positions.txt
  $Q -c "select (pg_current_wal_lsn() - '0/0'::pg_lsn)::bigint as bytes_from_the_start, pg_typeof(pg_current_wal_lsn() - '0/0'::pg_lsn) as the_difference_type, pg_size_pretty((pg_current_wal_lsn() - '0/0'::pg_lsn)::bigint) as the_same_in_units" >> positions.txt
  $Q -c "select '0/1000000'::pg_lsn < '0/2000000'::pg_lsn as it_orders, '0/1000000'::pg_lsn + 8192 as you_can_add, pg_wal_lsn_diff('0/2000000', '0/1000000') as the_distance, pg_wal_lsn_diff('0/1000000', '0/2000000') as the_other_way" >> positions.txt
  $Q -c "create table wl1_t(id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into wl1_t values (1, 'warm up')" > /dev/null
  A1=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "insert into wl1_t values (2, 'one row')" > /dev/null
  A2=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -tAc "select '$A1' as before, '$A2' as after, '$A2'::pg_lsn - '$A1'::pg_lsn as bytes_one_row_cost" >> positions.txt
  $Q -tAc "select pg_walfile_name(pg_current_wal_lsn()) as the_file, (pg_walfile_name_offset(pg_current_wal_lsn())).file_offset as the_offset" > names.txt
  $Q -tAc "select substr(pg_walfile_name(pg_current_wal_lsn()), 1, 8) as the_timeline, substr(pg_walfile_name(pg_current_wal_lsn()), 9, 8) as the_log, substr(pg_walfile_name(pg_current_wal_lsn()), 17, 8) as the_segment, length(pg_walfile_name(pg_current_wal_lsn())) as hex_digits" >> names.txt
  $Q -c "select b::bigint as bytes, (b / 16777216)::bigint as segments_from_the_start, (b % 16777216)::bigint as offset_in_the_segment from (select pg_current_wal_lsn() - '0/0'::pg_lsn as b) s" >> names.txt
  $Q -c "select lpad(to_hex(1), 8, '0') || lpad(to_hex((b / 4294967296)::bigint), 8, '0') || lpad(to_hex(((b % 4294967296) / 16777216)::bigint), 8, '0') as built_by_hand, pg_walfile_name(l) as the_function from (select pg_current_wal_lsn() as l, pg_current_wal_lsn() - '0/0'::pg_lsn as b) s" >> names.txt
  $Q -c "select l as the_position, pg_walfile_name(l) as the_segment_it_falls_in from (values ('0/0'::pg_lsn), ('0/800000'), ('0/FF000000'), ('0/FFFFFFFF'), ('1/0'), ('2/1000000')) v(l)" >> names.txt
  $Q -tAc "select 4294967296 / 16777216 as segments_in_one_log, pg_size_pretty(16777216::bigint) as one_segment, pg_size_pretty(4294967296::bigint) as one_log" >> names.txt
  ls pgd/pg_wal | sort > segments.txt
  ls -l pgd/pg_wal | awk 'NR>1 {print $5, $9}' | sort -k2 >> segments.txt
  echo "waiting to be archived: $(ls pgd/pg_wal/archive_status | wc -l)" >> segments.txt
  echo "archived so far: $(ls arch | wc -l)" >> segments.txt
  $Q -tAc "select pg_switch_wal() as the_end_of_the_old_segment" >> segments.txt
  $Q -tAc "select pg_walfile_name(pg_current_wal_lsn()) as the_segment_it_writes_now" >> segments.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do test -z "$(ls pgd/pg_wal/archive_status | grep ready)" && break; sleep 1; done
  ls arch | sort >> segments.txt
  ls pgd/pg_wal/archive_status | sort >> segments.txt
  ls pgd/pg_wal | grep -v -E "archive_status|summaries" | sort >> segments.txt
  $Q -tAc "checkpoint" >> segments.txt
  ls pgd/pg_wal | grep -v -E "archive_status|summaries" | sort >> segments.txt
  $Q -c "create extension pg_walinspect" > /dev/null
  $Q -tAc "select extname, extversion from pg_extension where extname = 'pg_walinspect'" > records.txt
  $Q -c "select proname, pg_get_function_result(oid) like 'SETOF%' as set_returning, array_length(string_to_array(pg_get_function_arguments(oid), ','), 1) as arguments from pg_proc where pronamespace = 'public'::regnamespace order by 1" >> records.txt
  $Q -c "insert into wl1_t values (3, 'warm up again')" > /dev/null
  A1=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "insert into wl1_t values (4, 'four')" > /dev/null
  A2=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "select start_lsn, end_lsn, xid, resource_manager, record_type, record_length, main_data_length, fpi_length from pg_get_wal_records_info('$A1', '$A2')" >> records.txt
  A1=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "insert into wl1_t values (5, 'five')" > /dev/null
  $Q -c "select start_lsn, end_lsn, prev_lsn, xid, resource_manager, record_type, record_length, block_ref from pg_get_wal_record_info('$A1')" >> records.txt
  A1=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "insert into wl1_t select g, 'batch' from generate_series(6, 105) g" > /dev/null
  A2=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "select resource_manager, record_type, count(*) as records, sum(record_length) as bytes from pg_get_wal_records_info('$A1', '$A2') group by 1, 2 order by 3 desc" >> records.txt
  $Q -tAc "select '$A2'::pg_lsn - '$A1'::pg_lsn as bytes_the_statement_wrote" >> records.txt
  A1=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "insert into wl1_t values (106, 'block info')" > /dev/null
  A2=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "select block_id, reldatabase, relfilenode, relforknumber, relblocknumber, resource_manager, record_type, block_data_length, encode(block_data, 'escape') as the_block_data_as_text from pg_get_wal_block_info('$A1', '$A2')" >> records.txt
  $Q -tAc "select pg_relation_filenode('wl1_t') as the_table_file_number, pg_relation_filenode('wl1_t_pkey') as the_index_file_number, oid::int as the_database_oid from pg_database where datname = current_database()" >> records.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> records.txt
  rm -rf pgd arch
checks:
  - name: "positions.txt has the three positions and what one row cost"
    run: cd /home/learner/lab/wl-t1 && test -s positions.txt && cat positions.txt
    expect: |
      5492|16MB
      0/1765D90|0/1765D90|0/1765D90|pg_lsn
      0|1765D90|7
       bytes_from_the_start | the_difference_type | the_same_in_units 
      ----------------------+---------------------+-------------------
                   24534416 | numeric             | 23 MB
      (1 row)

       it_orders | you_can_add | the_distance | the_other_way 
      -----------+-------------+--------------+---------------
       t         | 0/1002000   |     16777216 |     -16777216
      (1 row)

      0/1799778|0/1799828|176
  - name: "names.txt has the name built by hand and the six positions"
    run: cd /home/learner/lab/wl-t1 && test -s names.txt && cat names.txt
    expect: |
      000000010000000000000001|7968808
      00000001|00000000|00000001|24
        bytes   | segments_from_the_start | offset_in_the_segment 
      ----------+-------------------------+-----------------------
       24746024 |                       1 |               7968808
      (1 row)

            built_by_hand       |       the_function       
      --------------------------+--------------------------
       000000010000000000000001 | 000000010000000000000001
      (1 row)

       the_position | the_segment_it_falls_in  
      --------------+--------------------------
       0/0          | 000000010000000000000000
       0/800000     | 000000010000000000000000
       0/FF000000   | 0000000100000000000000FF
       0/FFFFFFFF   | 0000000100000000000000FF
       1/0          | 000000010000000100000000
       2/1000000    | 000000010000000200000001
      (6 rows)

      256|16 MB|4096 MB
  - name: "segments.txt has the switch and the archived segment"
    run: cd /home/learner/lab/wl-t1 && test -s segments.txt && cat segments.txt
    expect: |
      000000010000000000000001
      archive_status
      summaries
      16777216 000000010000000000000001
      4096 archive_status
      4096 summaries
      waiting to be archived: 0
      archived so far: 0
      0/1799840
      000000010000000000000002
      000000010000000000000001
      000000010000000000000001.done
      000000010000000000000001
      CHECKPOINT
      000000010000000000000002
      000000010000000000000003
  - name: "records.txt has the records one statement wrote"
    run: cd /home/learner/lab/wl-t1 && test -s records.txt && cat records.txt
    expect: |
      pg_walinspect|1.1
               proname         | set_returning | arguments 
      -------------------------+---------------+-----------
       pg_get_wal_block_info   | t             |        23
       pg_get_wal_record_info  | f             |        12
       pg_get_wal_records_info | t             |        13
       pg_get_wal_stats        | t             |        12
      (4 rows)

       start_lsn |  end_lsn  | xid | resource_manager | record_type | record_length | main_data_length | fpi_length 
      -----------+-----------+-----+------------------+-------------+---------------+------------------+------------
       0/203D810 | 0/203D850 | 757 | Heap             | INSERT      |            64 |                3 |          0
       0/203D850 | 0/203D890 | 757 | Btree            | INSERT_LEAF |            64 |                2 |          0
       0/203D890 | 0/203D8B8 | 757 | Transaction      | COMMIT      |            34 |                8 |          0
      (3 rows)

       start_lsn |  end_lsn  | prev_lsn  | xid | resource_manager | record_type | record_length |                  block_ref                  
      -----------+-----------+-----------+-----+------------------+-------------+---------------+---------------------------------------------
       0/203D8B8 | 0/203D8F8 | 0/203D890 | 758 | Heap             | INSERT      |            64 | blkref #0: rel 1663/5/16384 fork main blk 0
      (1 row)

       resource_manager | record_type | records | bytes 
      ------------------+-------------+---------+-------
       Heap             | INSERT      |     100 |  6500
       Btree            | INSERT_LEAF |     100 |  6400
       Transaction      | COMMIT      |       1 |    34
      (3 rows)

      13688
       block_id | reldatabase | relfilenode | relforknumber | relblocknumber | resource_manager | record_type | block_data_length |                   the_block_data_as_text                   
      ----------+-------------+-------------+---------------+----------------+------------------+-------------+-------------------+------------------------------------------------------------
              0 |           5 |       16384 |             0 |              0 | Heap             | INSERT      |                21 | \x02\000\x02\x08\x18\000j\000\000\000\x17block info
              0 |           5 |       16390 |             0 |              1 | Btree            | INSERT_LEAF |                16 | \000\000\000\000j\000\x10\000j\000\000\000\000\000\000\000
      (2 rows)

      16384|16390|5
      the cluster is stopped
```
```task
id: p-wl-images
title: "Full page images, the checkpoint and the control file"
folder: /home/learner/lab/wl-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wl-t2
  cd /home/learner/lab/wl-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f images.txt distance.txt control.txt stats.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5493 with pg_walinspect, a table of 200 rows and a table of 20 rows with fillfactor 70, and write images.txt with the port and the small table in pages and rows, a read that sets the hint bits, an unmeasured write, a checkpoint, the heap and commit records of the first update after it, the page image size with the hole it left out and the bytes the change took, the same records for a second update of the same row, the bytes each update logged, and the four settings behind it.
  2. Write distance.txt with the checkpoint columns of the control file, the redo location and the current position with the distance between them, the same after two hundred inserts, a checkpoint, the same again, and the segment recovery would start in beside the segment being written.
  3. Write control.txt with the line count of pg_controldata, its log lines, its state and position lines, pg_control_system with the identifier and timestamp masked, six columns of pg_control_init, pg_control_recovery, and the gigabytes in one relation segment.
  4. Write stats.txt with two hundred inserts measured three ways: the record count and the bytes of records they wrote, the same range by record type over six types, and the same range by resource manager over three.
hints:
  - 'read the table once before the checkpoint so the hint bits are already set when the measured update runs'
  - 'filter pg_get_wal_records_info to resource_manager in (Heap, Transaction) so the catalogue images do not crowd the reading'
  - 'pg_get_wal_stats takes a third argument, and true splits the reading by record type rather than by resource manager'
  - 'pg_controldata -D pgd needs no server running, and the four pg_control functions read the same file'
solution: |
  cd /home/learner/lab/wl-t2
  W=/home/learner/lab/wl-t2
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5493" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "checkpoint_timeout = '1h'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5493 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5493 -d postgres"
  $Q -c "create extension pg_walinspect" -c "create table wl2_t(id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into wl2_t select g, 'row ' || g from generate_series(1, 200) g" > /dev/null
  $Q -c "create table wl2_one(id int primary key, note text) with (autovacuum_enabled = false, fillfactor = 70)" -c "insert into wl2_one select g, 'row ' || g from generate_series(1, 20) g" > /dev/null
  $Q -tAc "select current_setting('port') as the_port, pg_relation_size('wl2_one') / 8192 as pages_in_the_small_table, count(*) as rows_in_it from wl2_one" > images.txt
  $Q -tAc "select count(*) as a_read_that_sets_the_hint_bits from wl2_one" >> images.txt
  $Q -tAc "update wl2_t set note = 'a write that is not measured' where id = 1" >> images.txt
  $Q -tAc "checkpoint" >> images.txt
  B1=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "update wl2_one set note = 'changed once' where id = 7" > /dev/null
  B2=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "select resource_manager, record_type, record_length, fpi_length from pg_get_wal_records_info('$B1', '$B2') where resource_manager in ('Heap', 'Transaction')" >> images.txt
  $Q -c "select fpi_length as bytes_of_the_page_image, 8192 - fpi_length as bytes_of_hole_it_left_out, record_length - fpi_length as bytes_the_change_itself_took from pg_get_wal_records_info('$B1', '$B2') where record_type = 'HOT_UPDATE'" >> images.txt
  A1=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "update wl2_one set note = 'changed twice' where id = 7" > /dev/null
  A2=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "select resource_manager, record_type, record_length, fpi_length from pg_get_wal_records_info('$A1', '$A2') where resource_manager in ('Heap', 'Transaction')" >> images.txt
  $Q -tAc "select (select sum(record_length) from pg_get_wal_records_info('$B1', '$B2') where resource_manager in ('Heap', 'Transaction')) as bytes_the_first_update_logged, (select sum(record_length) from pg_get_wal_records_info('$A1', '$A2') where resource_manager in ('Heap', 'Transaction')) as bytes_the_second_update_logged" >> images.txt
  $Q -c "select current_setting('full_page_writes') as full_page_writes, current_setting('wal_log_hints') as wal_log_hints, data_page_checksum_version as checksums, database_block_size as page_size from pg_control_init()" >> images.txt
  $Q -tAc "select timeline_id as the_timeline, redo_wal_file as the_segment_recovery_would_start_in from pg_control_checkpoint()" > distance.txt
  $Q -c "select checkpoint_lsn, redo_lsn, redo_wal_file, timeline_id, prev_timeline_id, full_page_writes, next_xid from pg_control_checkpoint()" >> distance.txt
  $Q -c "select redo_lsn, pg_current_wal_lsn() as now_at, pg_current_wal_lsn() - redo_lsn as bytes_recovery_would_replay from pg_control_checkpoint()" >> distance.txt
  $Q -c "insert into wl2_t select g, 'more ' || g from generate_series(201, 400) g" > /dev/null
  $Q -c "select redo_lsn, pg_current_wal_lsn() as now_at, pg_current_wal_lsn() - redo_lsn as bytes_recovery_would_replay from pg_control_checkpoint()" >> distance.txt
  $Q -tAc "checkpoint" >> distance.txt
  $Q -c "select redo_lsn, pg_current_wal_lsn() as now_at, pg_current_wal_lsn() - redo_lsn as bytes_recovery_would_replay from pg_control_checkpoint()" >> distance.txt
  $Q -tAc "select redo_wal_file as the_segment_recovery_would_start_in, pg_walfile_name(pg_current_wal_lsn()) as the_segment_being_written from pg_control_checkpoint()" >> distance.txt
  pg_controldata -D pgd | wc -l > control.txt
  pg_controldata -D pgd | grep -E "WAL|wal" >> control.txt
  pg_controldata -D pgd | grep -E "Database cluster state|checkpoint location|REDO location|TimeLineID|NextXID" >> control.txt
  $Q -c "select * from pg_control_system()" | sed -E 's/[0-9]{15,}/NNNNNNNNNNNNNNNNNNN/g; s/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:+]+/<masked>/g' >> control.txt
  $Q -c "select max_data_alignment, database_block_size, blocks_per_segment, wal_block_size, bytes_per_wal_segment, max_toast_chunk_size from pg_control_init()" >> control.txt
  $Q -c "select * from pg_control_recovery()" >> control.txt
  $Q -tAc "select 131072 * 8192 / 1024 / 1024 / 1024 as gigabytes_in_one_relation_segment" >> control.txt
  A1=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "insert into wl2_t select g, 'last ' || g from generate_series(401, 600) g" > /dev/null
  A2=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -tAc "select count(*) as records_the_statement_wrote, sum(record_length - fpi_length) as bytes_of_records from pg_get_wal_records_info('$A1', '$A2') where resource_manager in ('Heap', 'Btree', 'Transaction')" > stats.txt
  $Q -c "select \"resource_manager/record_type\" as what, count, record_size from pg_get_wal_stats('$A1', '$A2', true) where \"resource_manager/record_type\" in ('Heap/INSERT', 'Heap/INSERT+INIT', 'Btree/INSERT_LEAF', 'Btree/SPLIT_R', 'Btree/NEWROOT', 'Transaction/COMMIT') order by 1" >> stats.txt
  $Q -c "select \"resource_manager/record_type\" as what, count, record_size from pg_get_wal_stats('$A1', '$A2') where \"resource_manager/record_type\" in ('Heap', 'Btree', 'Transaction') order by 1" >> stats.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> stats.txt
  rm -rf pgd
checks:
  - name: "images.txt has the page image and the two costs"
    run: cd /home/learner/lab/wl-t2 && test -s images.txt && cat images.txt
    expect: |
      5493|1|20
      20
      UPDATE 1
      CHECKPOINT
       resource_manager | record_type | record_length | fpi_length 
      ------------------+-------------+---------------+------------
       Heap             | HOT_UPDATE  |          1021 |        956
       Transaction      | COMMIT      |            34 |          0
      (2 rows)

       bytes_of_the_page_image | bytes_of_hole_it_left_out | bytes_the_change_itself_took 
      -------------------------+---------------------------+------------------------------
                           956 |                      7236 |                           65
      (1 row)

       resource_manager | record_type | record_length | fpi_length 
      ------------------+-------------+---------------+------------
       Heap             | HOT_UPDATE  |            82 |          0
       Transaction      | COMMIT      |            34 |          0
      (2 rows)

      1055|116
       full_page_writes | wal_log_hints | checksums | page_size 
      ------------------+---------------+-----------+-----------
       on               | off           |         1 |      8192
      (1 row)
  - name: "distance.txt has the replay distance either side of a checkpoint"
    run: cd /home/learner/lab/wl-t2 && test -s distance.txt && cat distance.txt
    expect: |
      1|000000010000000000000001
       checkpoint_lsn | redo_lsn  |      redo_wal_file       | timeline_id | prev_timeline_id | full_page_writes | next_xid 
      ----------------+-----------+--------------------------+-------------+------------------+------------------+----------
       0/17E7D30      | 0/17E7CD8 | 000000010000000000000001 |           1 |                1 | t                | 0:758
      (1 row)

       redo_lsn  |  now_at   | bytes_recovery_would_replay 
      -----------+-----------+-----------------------------
       0/17E7CD8 | 0/17EDDA8 |                       24784
      (1 row)

       redo_lsn  |  now_at   | bytes_recovery_would_replay 
      -----------+-----------+-----------------------------
       0/17E7CD8 | 0/17F5B68 |                       56976
      (1 row)

      CHECKPOINT
       redo_lsn  |  now_at   | bytes_recovery_would_replay 
      -----------+-----------+-----------------------------
       0/17F5B68 | 0/17F5C38 |                         208
      (1 row)

      000000010000000000000001|000000010000000000000001
  - name: "control.txt has the control file four ways"
    run: cd /home/learner/lab/wl-t2 && test -s control.txt && cat control.txt
    expect: |
      51
      Latest checkpoint's REDO WAL file:    000000010000000000000001
      wal_level setting:                    replica
      wal_log_hints setting:                off
      max_wal_senders setting:              10
      WAL block size:                       8192
      Bytes per WAL segment:                16777216
      Database cluster state:               in production
      Latest checkpoint location:           0/17F5BC0
      Latest checkpoint's REDO location:    0/17F5B68
      Latest checkpoint's TimeLineID:       1
      Latest checkpoint's PrevTimeLineID:   1
      Latest checkpoint's NextXID:          0:761
       pg_control_version | catalog_version_no |  system_identifier  | pg_control_last_modified 
      --------------------+--------------------+---------------------+--------------------------
                     1800 |          202506291 | NNNNNNNNNNNNNNNNNNN | <masked>
      (1 row)

       max_data_alignment | database_block_size | blocks_per_segment | wal_block_size | bytes_per_wal_segment | max_toast_chunk_size 
      --------------------+---------------------+--------------------+----------------+-----------------------+----------------------
                        8 |                8192 |             131072 |           8192 |              16777216 |                 1996
      (1 row)

       min_recovery_end_lsn | min_recovery_end_timeline | backup_start_lsn | backup_end_lsn | end_of_backup_record_required 
      ----------------------+---------------------------+------------------+----------------+-------------------------------
       0/0                  |                         0 | 0/0              | 0/0            | f
      (1 row)

      1
  - name: "stats.txt has the range by resource manager and by record type"
    run: cd /home/learner/lab/wl-t2 && test -s stats.txt && cat stats.txt
    expect: |
      402|27219
              what        | count | record_size 
      --------------------+-------+-------------
       Btree/INSERT_LEAF  |   199 |       12725
       Btree/NEWROOT      |     1 |         122
       Btree/SPLIT_R      |     1 |         752
       Heap/INSERT        |   199 |       13518
       Heap/INSERT+INIT   |     1 |          68
       Transaction/COMMIT |     1 |          34
      (6 rows)

          what     | count | record_size 
      -------------+-------+-------------
       Btree       |   201 |       13599
       Heap        |   200 |       13586
       Transaction |     1 |          34
      (3 rows)

      the cluster is stopped
```
```task
id: p-wl-timeline
title: "A recovery to a point of your own, and the other two engines"
folder: /home/learner/lab/wl-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/wl-t3
  cd /home/learner/lab/wl-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  if [ -d copy ]; then pg_ctl -D copy -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd copy arch wq
  rm -f timeline.txt history.txt mysql.txt sqlite.txt initdb.log lab.log copy.log
  mysql learner -e "drop table if exists wl3_big" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own on port 5494 with archiving into arch, 50 rows before a basebackup and two batches of 50 after it, and write timeline.txt with the port and the rows before the backup, five lines of the backup label, the three batches with the transaction that wrote each, a switch and the archive listing, the stop location and timeline from the backup file, the target transaction, the state and checkpoint location of the copy, and the two files that make it recover.
  2. Start the copy on port 5495 with a restore command and a target, and write history.txt with its port and the rows it recovered, the rows per batch, whether it is still recovering with the two timeline numbers and the redo file, the segment it writes now, its pg_wal listing, the history file, six lines of its recovery log, a switch on the new timeline, the archive listing, and a line saying both clusters are stopped.
  3. Write mysql.txt with the redo capacity in bytes and megabytes with the page size and the commit flush, five binary log settings, eight lines of the InnoDB LOG section with the digits masked, the field names of the binary log status, the binary log file names, the information schema counts, the one table that describes the redo files with its columns, the files view, mysqlbinlog with its version, the data directory mode, and whether the learner can read a binary log.
  4. Write sqlite.txt with a database of 300 rows in the default journal mode with its page count and the files, 300 more rows in write ahead log mode with the three file sizes, the mode byte and the page size, the log header and the frame count, a truncating checkpoint with the sizes either side, the row count, the mode set back, and the integrity check.
hints:
  - 'take the basebackup first, then read the target transaction out of the batch you inserted after it'
  - 'the recovery settings go into copy/postgresql.conf and the signal file is copy/recovery.signal'
  - 'show engine innodb status needs the vertical terminator so the LOG section prints on its own lines'
  - 'every sqlite3 call that mixes SQL with a shell dot command should run under stdbuf -oL so the order matches a terminal'
solution: |
  cd /home/learner/lab/wl-t3
  W=/home/learner/lab/wl-t3
  mkdir -p $W/arch
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5494" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "archive_mode = on" "archive_command = 'cp %p $W/arch/%f'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5494 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5494 -d postgres"
  $Q -c "create table wl3_batches(id int, batch text) with (autovacuum_enabled = false)" -c "insert into wl3_batches select g, 'before the backup' from generate_series(1, 50) g" > /dev/null
  $Q -tAc "select current_setting('port') as the_port, count(*) as rows_before_the_backup from wl3_batches" > timeline.txt
  pg_basebackup -h $W -p 5494 -U learner -D copy -X stream > /dev/null 2>&1
  grep -E "START WAL LOCATION|CHECKPOINT LOCATION|BACKUP METHOD|BACKUP FROM|START TIMELINE" copy/backup_label >> timeline.txt
  $Q -c "insert into wl3_batches select g, 'after the backup' from generate_series(51, 100) g" > /dev/null
  $Q -c "insert into wl3_batches select g, 'after the target' from generate_series(101, 150) g" > /dev/null
  $Q -c "select batch, count(*) as rows, min(xmin::text::bigint) as the_transaction_that_wrote_them from wl3_batches group by batch order by 3" >> timeline.txt
  $Q -tAc "select pg_switch_wal() as the_end_of_the_segment" >> timeline.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do test -z "$(ls pgd/pg_wal/archive_status | grep ready)" && break; sleep 1; done
  ls arch | sort >> timeline.txt
  grep -E "STOP WAL LOCATION|STOP TIMELINE" arch/*.backup >> timeline.txt
  XT=$($Q -tAc "select min(xmin::text::bigint) from wl3_batches where batch = 'after the backup'")
  echo "the transaction we will stop after: $XT" >> timeline.txt
  printf '%s\n' "port = 5495" "unix_socket_directories = '$W'" "restore_command = 'cp $W/arch/%f %p'" "recovery_target_xid = '$XT'" "recovery_target_inclusive = on" "recovery_target_action = 'promote'" >> copy/postgresql.conf
  touch copy/recovery.signal
  pg_controldata -D copy | grep -E "Database cluster state|Latest checkpoint location" >> timeline.txt
  ls copy/backup_label copy/recovery.signal >> timeline.txt
  pg_ctl -D copy -l copy.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5495 -q && break; sleep 1; done
  R="psql -w -X -h $W -p 5495 -d postgres"
  $R -tAc "select current_setting('port') as the_restored_port, count(*) as rows_it_recovered from wl3_batches" > history.txt
  $R -c "select batch, count(*) as rows from wl3_batches group by batch order by 1" >> history.txt
  $R -tAc "select pg_is_in_recovery() as still_recovering, timeline_id, prev_timeline_id, redo_wal_file from pg_control_checkpoint()" >> history.txt
  $R -tAc "select pg_walfile_name(pg_current_wal_lsn()) as the_segment_it_writes_now" >> history.txt
  ls copy/pg_wal | grep -v -E "archive_status|summaries" | sort >> history.txt
  tr '\011' ' ' < copy/pg_wal/00000002.history >> history.txt
  grep -E "starting point-in-time recovery|redo starts at|consistent recovery state|recovery stopping after|selected new timeline|archive recovery complete" copy.log | sed -E 's/, time [0-9: .+-]+/, time <masked>/' >> history.txt
  $R -tAc "select pg_switch_wal() as a_switch_on_the_new_timeline" >> history.txt
  for I in 1 2 3 4 5 6 7 8 9 10; do test -z "$(ls copy/pg_wal/archive_status | grep ready)" && break; sleep 1; done
  ls arch | sort >> history.txt
  pg_ctl -D copy -m fast stop > /dev/null 2>&1
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  echo "both clusters are stopped" >> history.txt
  rm -rf pgd copy arch
  mysql learner -N -e "select @@innodb_redo_log_capacity as the_redo_capacity, @@innodb_redo_log_capacity div 1024 div 1024 as megabytes, @@innodb_page_size as page_size, @@innodb_flush_log_at_trx_commit as flush_at_commit" > mysql.txt
  mysql learner -N -e "select @@log_bin as binary_log_on, @@binlog_format as format, @@sync_binlog as sync_binlog, @@gtid_mode as gtid_mode" >> mysql.txt
  mysql learner -e "show engine innodb status\G" | grep -A 7 "^LOG$" | sed -E 's/[0-9]{4,}/NNNNNNN/g' >> mysql.txt
  mysql learner -e "show binary log status" | head -1 | tr '\011' ' ' >> mysql.txt
  mysql learner -e "show binary logs" | tr '\011' ' ' | awk '{print $1}' >> mysql.txt
  mysql learner -N -e "select count(*) as tables_in_information_schema, sum(table_name like '%log%') as named_after_a_log from information_schema.tables where table_schema = 'information_schema'" >> mysql.txt
  mysql learner -e "select table_schema, table_name from information_schema.tables where table_name like '%redo%'" | tr '\011' ' ' >> mysql.txt
  mysql learner -N -e "select group_concat(column_name order by ordinal_position) as what_that_one_table_tells_you from information_schema.columns where table_name = 'innodb_redo_log_files'" >> mysql.txt
  mysql learner -e "select file_name, file_type, total_extents, extent_size from information_schema.files order by file_name" | tr '\011' ' ' >> mysql.txt
  ls -1 /usr/bin/mysqlbinlog >> mysql.txt
  mysqlbinlog --version >> mysql.txt
  stat -c "%a %U %n" /var/lib/mysql >> mysql.txt
  test -r /var/lib/mysql/binlog.000001 && echo "the learner can read the binary log: yes" >> mysql.txt || echo "the learner can read the binary log: no" >> mysql.txt
  mkdir -p $W/wq
  cd $W/wq
  stdbuf -oL sqlite3 wl3.db "create table wl3_q(id integer primary key, note text)" "insert into wl3_q select value, 'row ' || value from generate_series(1,300)" "pragma journal_mode" "pragma page_count" ".shell ls" > ../sqlite.txt
  stdbuf -oL sqlite3 wl3.db "pragma journal_mode = wal" "insert into wl3_q select value, 'more ' || value from generate_series(301,600)" "pragma page_count" ".shell stat -c '%s %n' wl3.db wl3.db-wal wl3.db-shm" >> ../sqlite.txt
  stdbuf -oL sqlite3 wl3.db "pragma journal_mode" "pragma page_size" ".shell od -An -tx1 -N 2 -j 18 wl3.db" >> ../sqlite.txt
  stdbuf -oL sqlite3 wl3.db "insert into wl3_q select value, 'third ' || value from generate_series(601,900)" ".shell od -An -tx1 -N 16 wl3.db-wal" ".shell stat -c '%s %n' wl3.db-wal" '.shell sh -c "echo $(( ($(stat -c %s wl3.db-wal) - 32) / (4096 + 24) )) frames of one page and a 24 byte header"' >> ../sqlite.txt
  stdbuf -oL sqlite3 wl3.db "pragma wal_checkpoint(truncate)" ".shell stat -c '%s %n' wl3.db-wal wl3.db" "pragma page_count" "select count(*) as rows_in_the_table from wl3_q" >> ../sqlite.txt
  stdbuf -oL sqlite3 wl3.db "pragma journal_mode = delete" "pragma integrity_check" ".shell ls" >> ../sqlite.txt
  cd $W
  rm -rf $W/wq
  echo "the sqlite folder is gone" >> sqlite.txt
checks:
  - name: "timeline.txt has the backup label and the target transaction"
    run: cd /home/learner/lab/wl-t3 && test -s timeline.txt && cat timeline.txt
    expect: |
      5494|50
      START WAL LOCATION: 0/2000028 (file 000000010000000000000002)
      CHECKPOINT LOCATION: 0/2000080
      BACKUP METHOD: streamed
      BACKUP FROM: primary
      START TIMELINE: 1
             batch       | rows | the_transaction_that_wrote_them 
      -------------------+------+---------------------------------
       before the backup |   50 |                             753
       after the backup  |   50 |                             754
       after the target  |   50 |                             755
      (3 rows)

      0/3004A68
      000000010000000000000001
      000000010000000000000002
      000000010000000000000002.00000028.backup
      000000010000000000000003
      STOP WAL LOCATION: 0/2000120 (file 000000010000000000000002)
      STOP TIMELINE: 1
      the transaction we will stop after: 754
      Database cluster state:               in production
      Latest checkpoint location:           0/2000080
      copy/backup_label
      copy/recovery.signal
  - name: "history.txt has the new timeline and the history file"
    run: cd /home/learner/lab/wl-t3 && test -s history.txt && cat history.txt
    expect: |
      5495|100
             batch       | rows 
      -------------------+------
       after the backup  |   50
       before the backup |   50
      (2 rows)

      f|2|1|000000020000000000000003
      000000020000000000000003
      000000010000000000000003
      00000002.history
      000000020000000000000003
      000000020000000000000004
      1 0/3001A50 after transaction 754
      LOG:  starting point-in-time recovery to XID 754
      LOG:  redo starts at 0/2000028
      LOG:  consistent recovery state reached at 0/2000120
      LOG:  recovery stopping after commit of transaction 754, time <masked>
      LOG:  selected new timeline ID: 2
      LOG:  archive recovery complete
      0/3007518
      000000010000000000000001
      000000010000000000000002
      000000010000000000000002.00000028.backup
      000000010000000000000003
      00000002.history
      000000020000000000000003
      both clusters are stopped
  - name: "mysql.txt has the redo capacity and the binary logs"
    run: cd /home/learner/lab/wl-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      33554432	32	16384	1
      1	ROW	1	OFF
      LOG
      ---
      Log capacity                 NNNNNNN
      Log capacity used            NNNNNNN
      Log sequence number          NNNNNNN
      Log buffer assigned up to    NNNNNNN
      Log buffer completed up to   NNNNNNN
      Log written up to            NNNNNNN
      File Position Binlog_Do_DB Binlog_Ignore_DB Executed_Gtid_Set
      Log_name
      binlog.000001
      binlog.000002
      78	0
      TABLE_SCHEMA TABLE_NAME
      performance_schema innodb_redo_log_files
      FILE_ID,FILE_NAME,START_LSN,END_LSN,SIZE_IN_BYTES,IS_FULL,CONSUMER_LEVEL
      FILE_NAME FILE_TYPE TOTAL_EXTENTS EXTENT_SIZE
      ./ibdata1 TABLESPACE 12 1048576
      ./ibtmp1 TEMPORARY 12 1048576
      ./mysql.ibd TABLESPACE 28 1048576
      ./sys/sys_config.ibd TABLESPACE 0 1048576
      ./undo_001 UNDO LOG 16 1048576
      ./undo_002 UNDO LOG 16 1048576
      /usr/bin/mysqlbinlog
      mysqlbinlog  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
      700 mysql /var/lib/mysql
      the learner can read the binary log: no
  - name: "sqlite.txt has the log header and the checkpoint"
    run: cd /home/learner/lab/wl-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      delete
      4
      wl3.db
      wal
      5
      16384 wl3.db
      16512 wl3.db-wal
      32768 wl3.db-shm
      wal
      4096
       02 02
       37 7f 06 82 00 2d e2 18 00 00 10 00 00 00 00 00
      16512 wl3.db-wal
      4 frames of one page and a 24 byte header
      0|0|0
      0 wl3.db-wal
      24576 wl3.db
      6
      900
      delete
      ok
      wl3.db
      the sqlite folder is gone
```
