---
id: generic-wal-for-extensions
title: "Generic WAL"
objective: "Say how an extension writes WAL without a record type of its own, and why it must write any at all."
objectives:
  - "Read the resource manager census and say what a resource manager is for."
  - "Read a generic record as a full page image and then as a thirty byte delta."
  - "Say what a generic record cannot carry, and what it gets in exchange."
  - "Say what crash recovery does to a relation whose changes were never written down."
---

Every index method in the previous lesson is compiled into the server. The one you can install is not, and that is the interesting case: a bloom index has to survive a crash, and surviving a crash means writing to the write ahead log, and the write ahead log is a list of record types the server's own code knows how to replay.

An extension cannot add a record type. The number that says which code replays a record is assigned in the source tree, and the routine that replays it has to be in the server. So an extension that wants durable pages gets one record type to share with every other extension, and it is called Generic.

This lesson reads what that record actually holds, with the `bloom` index method from the last lesson as the thing writing it. Nothing here is a description of the format from a manual: every reading is a record pulled out of a real log by `pg_walinspect`, which turns the write ahead log into rows the same way `[[the-supplied-modules]]` turns pages into rows.

The two questions the lesson is built around are the two halves of the objective. What can a record carry when the server does not know what it means? And what happens to an index whose changes were never written down at all?

## The lab

A cluster of its own, so the log holds nothing but this lesson's records.

```console runnable
$ cd /home/learner/lab && rm -rf gw && mkdir -p gw && cd gw && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5630" "unix_socket_directories = '/home/learner/lab/gw'" "log_line_prefix = ''" "autovacuum = off" "summarize_wal = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/gw -p 5630 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select current_setting('port') as the_port, version() like 'PostgreSQL 18%' as eighteen"
5630|t
```

## Twenty-two resource managers

A record in the log names the code that knows how to replay it. That name is a resource manager, and the census is a function in the server, not a catalogue table.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select count(*) as resource_managers, count(*) filter (where rm_builtin) as builtin, count(*) filter (where not rm_builtin) as custom from pg_get_wal_resource_managers()"
 resource_managers | builtin | custom 
-------------------+---------+--------
                22 |      22 |      0
(1 row)
```

Twenty-two of them, all built in, none custom. The column that says `rm_builtin` exists because the server will load a resource manager from a shared library at startup if one is registered there, and nothing in this build does.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select rm_id, rm_name, rm_builtin from pg_get_wal_resource_managers() order by rm_id"
 rm_id |      rm_name      | rm_builtin 
-------+-------------------+------------
     0 | XLOG              | t
     1 | Transaction       | t
     2 | Storage           | t
     3 | CLOG              | t
     4 | Database          | t
     5 | Tablespace        | t
     6 | MultiXact         | t
     7 | RelMap            | t
     8 | Standby           | t
     9 | Heap2             | t
    10 | Heap              | t
    11 | Btree             | t
    12 | Hash              | t
    13 | Gin               | t
    14 | Gist              | t
    15 | Sequence          | t
    16 | SPGist            | t
    17 | BRIN              | t
    18 | CommitTs          | t
    19 | ReplicationOrigin | t
    20 | Generic           | t
    21 | LogicalMessage    | t
(22 rows)
```

Read the list as a map of the server. Number zero is the log's own records, such as a checkpoint. Numbers one to eight cover transactions, relation files, the commit log, databases, tablespaces, multixacts, the relation map and the standby's own bookkeeping. Nine and ten are the heap, which has two because pruning and freezing arrived after the rest. Eleven to seventeen are the six index methods of the previous lesson and the sequence manager.

Then number twenty is `Generic`, and it is the only one that does not belong to a particular piece of the server. Number twenty-one, `LogicalMessage`, is the other odd one out, and the lesson comes back to it because the contrast is sharp.

The settings that decide how much of a page ends up in the log:

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select current_setting('wal_level') as wal_level, current_setting('full_page_writes') as full_page_writes, current_setting('wal_compression') as wal_compression, current_setting('data_checksums') as data_checksums"
 wal_level | full_page_writes | wal_compression | data_checksums 
-----------+------------------+-----------------+----------------
 replica   | on               | off             | on
(1 row)
```

`full_page_writes` on means the first change to a page after a checkpoint carries the whole page, so that a page torn by a power failure can be replaced rather than patched. `data_checksums` on is the default for a new cluster in this version. `wal_compression` off means a full page image goes in uncompressed, which is what makes the sizes below easy to read.

## The extension that writes them

Two modules are needed, one to write generic records and one to read them.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select name, default_version, comment from pg_available_extensions where name in ('bloom', 'pg_walinspect', 'pageinspect') order by name"
     name      | default_version |                           comment                           
---------------+-----------------+-------------------------------------------------------------
 bloom         | 1.0             | bloom access method - signature file based index
 pageinspect   | 1.13            | inspect the contents of database pages at a low level
 pg_walinspect | 1.1             | functions to inspect contents of PostgreSQL Write-Ahead Log
(3 rows)
```

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "create extension bloom" -c "create extension pg_walinspect" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select p.proname, pg_get_function_identity_arguments(p.oid) as arguments from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'pg_walinspect' order by p.proname"
         proname         |                                                                                                                                                                                                                                                                       arguments                                                                                                                                                                                                                                                                        
-------------------------+--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
 pg_get_wal_block_info   | start_lsn pg_lsn, end_lsn pg_lsn, show_data boolean, OUT start_lsn pg_lsn, OUT end_lsn pg_lsn, OUT prev_lsn pg_lsn, OUT block_id smallint, OUT reltablespace oid, OUT reldatabase oid, OUT relfilenode oid, OUT relforknumber smallint, OUT relblocknumber bigint, OUT xid xid, OUT resource_manager text, OUT record_type text, OUT record_length integer, OUT main_data_length integer, OUT block_data_length integer, OUT block_fpi_length integer, OUT block_fpi_info text[], OUT description text, OUT block_data bytea, OUT block_fpi_data bytea
 pg_get_wal_record_info  | in_lsn pg_lsn, OUT start_lsn pg_lsn, OUT end_lsn pg_lsn, OUT prev_lsn pg_lsn, OUT xid xid, OUT resource_manager text, OUT record_type text, OUT record_length integer, OUT main_data_length integer, OUT fpi_length integer, OUT description text, OUT block_ref text
 pg_get_wal_records_info | start_lsn pg_lsn, end_lsn pg_lsn, OUT start_lsn pg_lsn, OUT end_lsn pg_lsn, OUT prev_lsn pg_lsn, OUT xid xid, OUT resource_manager text, OUT record_type text, OUT record_length integer, OUT main_data_length integer, OUT fpi_length integer, OUT description text, OUT block_ref text
 pg_get_wal_stats        | start_lsn pg_lsn, end_lsn pg_lsn, per_record boolean, OUT "resource_manager/record_type" text, OUT count bigint, OUT count_percentage double precision, OUT record_size bigint, OUT record_size_percentage double precision, OUT fpi_size bigint, OUT fpi_size_percentage double precision, OUT combined_size bigint, OUT combined_size_percentage double precision
(4 rows)
```

Four functions, and the two that matter are the first and the third. `pg_get_wal_records_info` returns one row per record between two log positions. `pg_get_wal_block_info` returns one row per *block reference* in each record, which is where a generic record keeps everything it has to say.

`bloom` registers an index access method, exactly as the previous lesson described, and the catalogue says so.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select a.amname, a.amhandler::regproc as handler, a.amtype, e.extname from pg_am a join pg_depend d on d.objid = a.oid join pg_extension e on e.oid = d.refobjid where a.amname = 'bloom'"
 amname |  handler  | amtype | extname 
--------+-----------+--------+---------
 bloom  | blhandler | i      | bloom
(1 row)
```

A table with five thousand rows, indexed twice over, once by the method that writes generic records and once by the method that has thirteen record types of its own.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "create table t (id int, a int, b int)" -c "insert into t select i, i % 100, i % 7 from generate_series(1, 5000) as i" -c "create index t_bloom on t using bloom (a, b)" -c "create table s (id int, a int, b int)" -c "insert into s select i, i % 100, i % 7 from generate_series(1, 5000) as i" -c "create index s_btree on s (a)" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select c.relname, m.amname, c.relpages, pg_relation_size(c.oid) as bytes from pg_class c join pg_am m on m.oid = c.relam where c.relname in ('t_bloom', 's_btree') order by c.relname"
 relname | amname | relpages | bytes 
---------+--------+----------+-------
 s_btree | btree  |        7 | 57344
 t_bloom | bloom  |       11 | 90112
(2 rows)
```

The bloom index is eleven pages, the B-tree seven. The sizes are not the point; having both in one cluster is, because every reading from here on can be taken twice and compared.

## A whole page, then thirty bytes

Take the log position, insert one row, read the records that appeared. The checkpoint first is deliberate: it makes the next change to any page the first change since a checkpoint.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "checkpoint" && SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into t values (10001, 42, 3)" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, record_type, record_length, main_data_length, fpi_length from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic'"
 resource_manager | record_type | record_length | main_data_length | fpi_length 
------------------+-------------+---------------+------------------+------------
 Generic          | Generic     |          8302 |                0 |       8240
(1 row)
```

One record, 8302 bytes, of which 8240 is full page image and **zero is main data**. Now read the same window again, a row per block reference instead of a row per record.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select block_id, relforknumber, relblocknumber, block_data_length, block_fpi_length, block_fpi_info from pg_get_wal_block_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic' order by block_id"
 block_id | relforknumber | relblocknumber | block_data_length | block_fpi_length |  block_fpi_info  
----------+---------------+----------------+-------------------+------------------+------------------
        0 |             0 |              0 |                 0 |             8192 | {APPLY}
        1 |             0 |             11 |                 0 |               48 | {HAS_HOLE,APPLY}
(2 rows)
```

Two blocks. Block zero, which is the index's meta page, went in whole: 8192 bytes, flagged `APPLY`, which tells recovery to put this image back rather than patch what it finds. Block eleven is the signature page the new row hashed to, and only 48 bytes of it are in the record, because `HAS_HOLE` says the empty middle of the page was left out of the image. A full page image is a whole page minus whatever run of zeroes sits in the middle of it.

Insert a second row into the same page and the picture changes completely.

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into t values (10002, 42, 3)" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, record_type, record_length, main_data_length, fpi_length from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic'"
 resource_manager | record_type | record_length | main_data_length | fpi_length 
------------------+-------------+---------------+------------------+------------
 Generic          | Generic     |            74 |                0 |          0
(1 row)
```

Seventy-four bytes for the whole record, no full page image at all, because the pages had already been imaged once since the checkpoint and once is enough. What is left is the part that is actually interesting.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select block_id, relblocknumber, block_data_length, block_fpi_length, block_data from pg_get_wal_block_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic' order by block_id"
 block_id | relblocknumber | block_data_length | block_fpi_length |                           block_data                           
----------+----------------+-------------------+------------------+----------------------------------------------------------------
        0 |             11 |                30 |                0 | \x0c000100382800100000001b00070000840000010000000008f81f010002
(1 row)
```

Thirty bytes of block data, and that is a generic record with nothing else in it. The extension changed one page; the bytes above are a list of fragments saying *at this offset, these bytes*, built by comparing the page before and after, and at replay the server will copy them back in without having any idea what they mean. Read the same record whole and the shape is unmistakable.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -x -c "select * from pg_get_wal_record_info((select min(start_lsn) from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic'))" | grep -vE "^(start_lsn|end_lsn|prev_lsn|xid)"
-[ RECORD 1 ]----+---------------------------------------------
resource_manager | Generic
record_type      | Generic
record_length    | 74
main_data_length | 0
fpi_length       | 0
description      | 
block_ref        | blkref #0: rel 1663/5/16405 fork main blk 11
```

No main data, no description, one block reference. Everything a generic record says, it says about a page.

## What a record type would have bought

The same two inserts into the table with the B-tree, for contrast.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "checkpoint" && SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into s values (10001, 42, 3)" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, record_type, record_length, fpi_length, description from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Btree'"
 resource_manager | record_type | record_length | fpi_length | description 
------------------+-------------+---------------+------------+-------------
 Btree            | INSERT_LEAF |          7585 |       7532 | off: 22
(1 row)
```

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into s values (10002, 42, 3)" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, record_type, record_length, fpi_length, description from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Btree'"
 resource_manager | record_type | record_length | fpi_length | description 
------------------+-------------+---------------+------------+-------------
 Btree            | INSERT_LEAF |            64 |          0 | off: 23
(1 row)
```

A record type, `INSERT_LEAF`, and a description, `off: 22`, naming the slot on the leaf page the new entry went into. The second insert is 64 bytes against the generic method's 74 for the same work, and it carries two bytes of main data rather than a page delta, because the B-tree's replay routine knows how to insert an index tuple at an offset and does not need to be told which bytes moved.

Put the two in one window and the difference is one column.

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into t values (10006, 42, 3)" -c "insert into s values (10003, 42, 3)" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, record_type, description, description is null as description_is_null, main_data_length from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree') order by resource_manager"
 resource_manager | record_type | description | description_is_null | main_data_length 
------------------+-------------+-------------+---------------------+------------------
 Btree            | INSERT_LEAF | off: 24     | f                   |                2
 Generic          | Generic     |             | t                   |                0
(2 rows)
```

The B-tree record names what it did. The generic record's description is not empty text, it is null, and that is the honest answer: the routine that prints a description for a generic record prints nothing, because there is nothing to print that is not the page itself.

## A record the server can describe

The other odd resource manager in the census carries bytes the server does not understand either, and still describes them.

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "select pg_logical_emit_message(true, 'lab', 'ten bytes.')" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, record_type, record_length, main_data_length, description from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'LogicalMessage'"
 pg_logical_emit_message 
-------------------------
 0/18C6A98
(1 row)

 resource_manager | record_type | record_length | main_data_length |                                  description                                   
------------------+-------------+---------------+------------------+--------------------------------------------------------------------------------
 LogicalMessage   | MESSAGE     |            64 |               38 | transactional, prefix "lab"; payload (10 bytes): 74 65 6E 20 62 79 74 65 73 2E
(1 row)
```

A logical message is a note for logical decoding, read in `[[logical-decoding]]`, and the server knows its shape, which is a prefix, a length and a payload, so it prints the prefix and the payload in hex. It is never applied to a page, so knowing its shape costs nothing.

That is the whole difference. A generic record *is* page bytes. The server knows the shape of the fragment list and could print it, but printing it would be printing a page, and a page belongs to whoever wrote it.

## A hundred rows through each method

One statement, a hundred rows, each method in turn. Every census from here names the resource managers it is asking about, because the window also picks up the periodic records the server writes on its own.

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into t select 12000 + i, i % 100, i % 7 from generate_series(1, 100) as i" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, record_type, count(*) as records, sum(record_length) as bytes, sum(fpi_length) as fpi_bytes from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree', 'Heap', 'Transaction') group by 1, 2 order by 1, 2"
 resource_manager | record_type | records | bytes | fpi_bytes 
------------------+-------------+---------+-------+-----------
 Generic          | Generic     |     100 |  7406 |         0
 Heap             | INSERT      |     100 |  6700 |         0
 Transaction      | COMMIT      |       1 |    34 |         0
(3 rows)
```

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into s select 12000 + i, i % 100, i % 7 from generate_series(1, 100) as i" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, record_type, count(*) as records, sum(record_length) as bytes, sum(fpi_length) as fpi_bytes from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree', 'Heap', 'Transaction') group by 1, 2 order by 1, 2"
 resource_manager | record_type | records | bytes | fpi_bytes 
------------------+-------------+---------+-------+-----------
 Btree            | INSERT_LEAF |     100 | 31604 |     25248
 Heap             | INSERT      |     100 |  6700 |         0
 Transaction      | COMMIT      |       1 |    34 |         0
(3 rows)
```

A hundred generic records, 7406 bytes between them, no page images: seventy-four bytes a row, every row. The B-tree wrote a hundred records too but 31604 bytes, of which 25248 is full page images, because its hundred entries spread over leaf pages that had not been imaged since the checkpoint. A hundred heap inserts, 6700 bytes, are the same in both.

The same window, rolled up by resource manager, which is the shape `pg_get_wal_stats` returns.

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into t select 13000 + i, i % 100, i % 7 from generate_series(1, 100) as i" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select \"resource_manager/record_type\" as rmgr, count, record_size, fpi_size, combined_size from pg_get_wal_stats('$SL', pg_current_wal_lsn()) where count > 0 and \"resource_manager/record_type\" in ('Generic', 'Heap', 'Transaction') order by 1"
    rmgr     | count | record_size | fpi_size | combined_size 
-------------+-------+-------------+----------+---------------
 Generic     |   100 |        7406 |        0 |          7406
 Heap        |   100 |        6700 |        0 |          6700
 Transaction |     1 |          34 |        0 |            34
(3 rows)
```

And the executor will report its own statement's log usage if you ask for it.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "checkpoint" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "explain (analyze, costs off, timing off, summary off, wal) insert into t select 40000 + i, i % 100, i % 7 from generate_series(1, 10) as i"
                              QUERY PLAN                              
----------------------------------------------------------------------
 Insert on t (actual rows=0.00 loops=1)
   Buffers: shared hit=69 dirtied=2
   WAL: records=20 fpi=2 bytes=5749
   ->  Function Scan on generate_series i (actual rows=10.00 loops=1)
(4 rows)
```

Twenty records for ten rows is ten heap inserts and ten generic records, and `fpi=2` is the checkpoint one line earlier making the first touch of two pages carry an image. This is the number to watch when an index method starts costing more than it should.

## Vacuum writes them too

An index method does not only insert. The index is twelve pages after those inserts.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_relation_size('t_bloom') / 8192 as bloom_pages_now, pg_relation_size('t_bloom') as bytes"
12|98304
```

Delete every tenth row and let vacuum do the other half of the method's work.

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "delete from t where id % 10 = 0" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "vacuum (verbose) t" 2>&1 | grep -E "index scans:|^index \"t_bloom\"|^WAL usage"
DELETE 521
INFO:  finished vacuuming "postgres.public.t": index scans: 1
index "t_bloom": pages: 12 in total, 0 newly deleted, 0 currently deleted, 0 reusable
WAL usage: 104 records, 16 full page images, 125258 bytes, 0 buffers full
```

The index line is bloom's own accounting, and `WAL usage` is the vacuum reporting what it wrote: a hundred and four records and 125258 bytes for one pass over this table. Read the window to see who wrote what. The checkpoint is there because these functions read the log from the files, so the records have to have reached disk before the window can be read.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "checkpoint" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, count(*) as records, sum(fpi_length) as fpi_bytes from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Heap2') group by 1 order by 1"
 resource_manager | records | fpi_bytes 
------------------+---------+-----------
 Generic          |      12 |     80512
 Heap2            |      87 |      8192
(2 rows)
```

Twelve generic records, one for every page of the index, because a signature file cannot find the entries belonging to one row: a bloom vacuum reads every page and rewrites the ones that changed. The 80512 bytes of page images are those pages being touched for the first time since the checkpoint. The 87 `Heap2` records are the table's own pruning, which belongs to the heap method and not to the extension.

The point is the shape, not the size: an extension's vacuum callback writes through the same interface as its insert callback, and neither has a record type.

## What the dump shows

The log can also be read without a server running, which is how you read a cluster that will not start.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "checkpoint" && SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into t select 20000 + i, i % 100, i % 7 from generate_series(1, 5) as i" && pg_waldump -p pgd/pg_wal -r Generic -s "$SL" 2>/dev/null | sed -E "s|len \(rec/tot\): *[0-9]+/ *[0-9]+|len: N|; s|lsn: [0-9A-F]+/[0-9A-F]+|lsn: X|; s|prev [0-9A-F]+/[0-9A-F]+|prev X|" | head -3
rmgr: Generic     len: N, tx:        772, lsn: X, prev X, desc: Generic , blkref #0: rel 1663/5/16405 blk 1 FPW
rmgr: Generic     len: N, tx:        772, lsn: X, prev X, desc: Generic , blkref #0: rel 1663/5/16405 blk 1
rmgr: Generic     len: N, tx:        772, lsn: X, prev X, desc: Generic , blkref #0: rel 1663/5/16405 blk 1
```

`desc: Generic ,` with nothing after it is the same null description, printed by the same routine. `FPW` on the first of the three is the full page write, and the two after it are deltas on the same block. None of the row address, the table or the values is in the log, because none of it is in the record.

## The crash

The whole reason for writing any of this down. Ten rows match, and the index is the thing that finds them.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select (select count(*) from t) as rows_in_t, (select count(*) from t where a = 42 and b = 3) as matching_rows" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from t where a = 42 and b = 3"
4697|10
SET
                    QUERY PLAN                    
--------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on t
         Recheck Cond: ((a = 42) AND (b = 3))
         ->  Bitmap Index Scan on t_bloom
               Index Cond: ((a = 42) AND (b = 3))
(5 rows)
```

Pull the power out from under it and let recovery do its work.

```console runnable
$ pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; pg_ctl -D pgd -l recover.log start > /dev/null 2>&1; for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/gw -p 5630 -q && break; sleep 1; done; grep -E "not properly shut down|redo (starts|done)|ready to accept" recover.log | sed -E "s|at [0-9A-F]+/[0-9A-F]+|at LSN|; s| system usage.*$||"
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo starts at LSN
LOG:  redo done at LSN
LOG:  database system is ready to accept connections
```

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select (select count(*) from t) as rows_in_t, (select count(*) from t where a = 42 and b = 3) as matching_rows" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from t where a = 42 and b = 3"
4697|10
SET
                    QUERY PLAN                    
--------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on t
         Recheck Cond: ((a = 42) AND (b = 3))
         ->  Bitmap Index Scan on t_bloom
               Index Cond: ((a = 42) AND (b = 3))
(5 rows)
```

The same ten rows, the same plan, the same index. Everything the bloom method did since the last checkpoint was replayed out of records that no code in the server understands, by a routine that copied bytes onto pages.

## The index that wrote nothing

Now the other half of the objective. An unlogged relation is the one case where an index method is told not to bother.

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "create unlogged table u (id int, a int, b int)" -c "insert into u select i, i % 100, i % 7 from generate_series(1, 2100) as i" -c "create index u_bloom on u using bloom (a, b)" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, count(*) as records from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree', 'Heap', 'Storage') group by 1 order by 1"
 resource_manager | records 
------------------+---------
 Btree            |      46
 Heap             |       7
 Storage          |       2
(3 rows)
```

Not one generic record. The forty-six B-tree records and seven heap records are the catalogue writing itself down, which is `pg_class` and `pg_attribute` and their own indexes, all ordinary logged relations, and the two `Storage` records are the two new files being created. The relation's own contents went to disk without going through the log at all.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select relname, relpersistence, relkind, pg_relation_size(oid) as bytes from pg_class where relname in ('t', 't_bloom', 'u', 'u_bloom') order by relname"
 relname | relpersistence | relkind | bytes  
---------+----------------+---------+--------
 t       | p              | r       | 237568
 t_bloom | p              | i       |  98304
 u       | u              | r       |  98304
 u_bloom | u              | i       |  49152
(4 rows)
```

Two thousand one hundred rows, an index of six pages over them, and `relpersistence` of `u` on both.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select (select count(*) from u) as rows_in_u, (select count(*) from t) as rows_in_t"
2100|4697
```

Crash it again.

```console runnable
$ pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; pg_ctl -D pgd -l recover2.log start > /dev/null 2>&1; for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/gw -p 5630 -q && break; sleep 1; done; grep -E "not properly shut down|redo (starts|done)|ready to accept" recover2.log | sed -E "s|at [0-9A-F]+/[0-9A-F]+|at LSN|; s| system usage.*$||"
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo starts at LSN
LOG:  redo done at LSN
LOG:  database system is ready to accept connections
```

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select (select count(*) from u) as rows_in_u, (select count(*) from t) as rows_in_t" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select relname, pg_relation_size(oid) as bytes from pg_class where relname in ('u_bloom', 't_bloom') order by relname"
0|4697
 relname | bytes 
---------+-------
 t_bloom | 98304
 u_bloom |  8192
(2 rows)
```

The unlogged table is empty and its index is back to a single page, while the logged table and its index are untouched. Recovery cannot bring an unlogged relation forward, because there is nothing to bring it forward *with*, so it truncates it and leaves a valid empty relation behind.

That is the answer to why an index method must write generic records at all. Not because the server checks: because if it does not, the only safe thing recovery can do with its pages is throw them away.

## The one exemption

There is a second case where the records do not appear, and it is worth knowing so that a missing record is not mistaken for a bug.

```console runnable
$ printf '%s\n' "wal_level = minimal" "max_wal_senders = 0" >> pgd/postgresql.conf && pg_ctl -D pgd -m fast restart > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/gw -p 5630 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select current_setting('wal_level') as wal_level, current_setting('max_wal_senders') as max_wal_senders"
minimal|0
```

A table created, filled and indexed in one transaction, at that level:

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "begin; create table m (id int, a int, b int); insert into m select i, i % 100, i % 7 from generate_series(1, 5000) as i; create index m_bloom on m using bloom (a, b); commit" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, count(*) as records from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree', 'Heap', 'Storage') group by 1 order by 1"
 resource_manager | records 
------------------+---------
 Btree            |      46
 Heap             |       7
 Storage          |       2
(3 rows)
```

At `wal_level = minimal`, a relation created in the same transaction that fills it writes no log records for its own contents: nobody else can be reading it, and if the transaction aborts the file is simply discarded, so the server fsyncs the file at commit instead. The census is the same three resource managers as the unlogged case, for the same reason, which is that those records are the catalogue and not the relation.

```console runnable
$ SL=$(psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_current_wal_lsn()") && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -q -c "insert into t select 30000 + i, i % 100, i % 7 from generate_series(1, 100) as i" && psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -c "select resource_manager, count(*) as records from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Heap') group by 1 order by 1"
 resource_manager | records 
------------------+---------
 Generic          |     100
 Heap             |     100
(2 rows)
```

But an insert into a table that existed before the transaction writes its hundred generic records at `minimal` exactly as at `replica`. The exemption is about new files, not about the method.

```console runnable
$ psql -w -X -h /home/learner/lab/gw -p 5630 -d postgres -tAc "select pg_relation_size('m_bloom') as m_bloom_bytes, (select count(*) from m) as rows_in_m"
90112|5000
```

Five thousand rows and eleven pages of bloom index, built without a single generic record.

## MySQL: the log belongs to the engine

There is no generic log interface in that server, and the reason is one column in the engine census.

```console runnable
$ mysql learner -e "select engine, support, transactions, xa, savepoints from information_schema.engines order by engine"
engine	support	transactions	xa	savepoints
ARCHIVE	YES	NO	NO	NO
BLACKHOLE	YES	NO	NO	NO
CSV	YES	NO	NO	NO
FEDERATED	NO	NULL	NULL	NULL
InnoDB	DEFAULT	YES	YES	YES
MEMORY	YES	NO	NO	NO
MRG_MYISAM	YES	NO	NO	NO
MyISAM	YES	NO	NO	NO
ndbcluster	NO	NULL	NULL	NULL
ndbinfo	NO	NULL	NULL	NULL
PERFORMANCE_SCHEMA	YES	NO	NO	NO
```

`InnoDB` answers yes to transactions, to distributed transactions and to savepoints. Every other engine that is actually available answers no to all three. Durability there is not a service the server offers an engine; it is something each engine either implements or does not.

```console runnable
$ mysql learner -e "show variables where variable_name in ('innodb_redo_log_capacity', 'innodb_doublewrite', 'innodb_flush_log_at_trx_commit', 'innodb_log_write_ahead_size', 'log_bin')"
Variable_name	Value
innodb_doublewrite	ON
innodb_flush_log_at_trx_commit	1
innodb_log_write_ahead_size	8192
innodb_redo_log_capacity	33554432
log_bin	ON
```

Those settings are all `innodb_` prefixed except `log_bin`, which is the replication log and a different thing. A redo log of 32 MB, a doublewrite buffer for torn pages, which is the same problem full page writes solve here, and a flush at every commit.

What an engine without a log looks like:

```console runnable
$ mysql learner -e "create table ml (id int) engine=myisam" && mysql learner -e "start transaction; insert into ml values (1), (2); rollback; select count(*) as rows_after_a_rollback from ml" 2>&1
rows_after_a_rollback
2
```

```console runnable
$ mysql learner -e "create table il (id int) engine=innodb" && mysql learner -e "start transaction; insert into il values (1), (2); rollback; select count(*) as rows_after_a_rollback from il"
rows_after_a_rollback
0
```

Two rows survive a rollback on `MyISAM` and none on `InnoDB`. The statement was accepted in both cases; one engine simply has nothing to undo with. An extension here does not get a generic record, it gets the job of writing a log.

Fifty-three counters live under the engine's `log` subsystem, which is the other half of the same point: the log is InnoDB's, so the instrumentation for it is InnoDB's too.

```console runnable
$ mysql learner -N -e "select count(*) as log_metrics from information_schema.innodb_metrics where subsystem = 'log'" && mysql learner -e "select name, comment from information_schema.innodb_metrics where name in ('log_lsn_last_checkpoint', 'log_writes', 'log_padded') order by name"
53
name	comment
log_lsn_last_checkpoint	LSN at last checkpoint
log_padded	Bytes of log padded for log write ahead
log_writes	Number of log writes
```

```console runnable
$ mysql learner -e "drop table ml; drop table il" && mysql learner -N -e "select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'"
0
```

## SQLite: the journal belongs to the file

One file, one writer, and the log is a second file beside it.

```console runnable
$ cd /home/learner/lab/gw && rm -f j.db && sqlite3 j.db "create table a (id integer primary key, v text); insert into a values (1, 'one'); select * from pragma_journal_mode" && ls j.db*
delete
j.db
```

The default mode is a rollback journal, which exists only while a write is in progress.

```console runnable
$ cd /home/learner/lab/gw && printf '%s\n' "begin;" "insert into a values (2, 'two');" ".shell ls j.db*" "rollback;" "select count(*) as rows_after_a_rollback from a;" | sqlite3 j.db && ls j.db*
j.db
j.db-journal
1
j.db
```

The journal appears for the duration of the transaction and is gone after the rollback, which restored the single row. That is the opposite arrangement from a write ahead log: the journal holds the *old* pages so they can be put back, rather than the new ones so they can be reapplied.

The modes it will take:

```console runnable
$ cd /home/learner/lab/gw && for M in delete truncate persist memory wal off; do printf '%s -> ' "$M"; sqlite3 j.db "pragma journal_mode=$M"; done
delete -> delete
truncate -> truncate
persist -> persist
memory -> memory
wal -> wal
off -> wal
```

Five of the six take. The last line answers `wal` rather than `off`, because a journal pragma reports the mode you ended up in rather than whether it changed, and the mode before it was WAL, which is the one mode that is persistent. It is refused from a plain rollback journal as well, with no error either time.

```console runnable
$ cd /home/learner/lab/gw && sqlite3 j.db "pragma journal_mode=delete; pragma journal_mode=off; select * from pragma_journal_mode"
delete
delete
delete
```

In WAL mode there are two more files, and they exist only while a connection is open.

```console runnable
$ cd /home/learner/lab/gw && printf '%s\n' "pragma journal_mode=wal;" "insert into a values (3, 'three');" ".shell ls j.db*" "pragma wal_checkpoint(truncate);" "pragma integrity_check;" | sqlite3 j.db && ls j.db*
wal
j.db
j.db-shm
j.db-wal
0|0|0
ok
j.db
```

`wal_checkpoint(truncate)` reporting three zeroes means it had nothing left to move and the WAL file is now empty, and the integrity check is there because this is the moment a log would show if it had lied.

An extension in that engine does not get a journal interface either. A full text index is a virtual table whose data lives in ordinary tables in the same file:

```console runnable
$ cd /home/learner/lab/gw && sqlite3 j.db "create virtual table ft using fts5(body); insert into ft values ('a line of text'); select name, type from sqlite_master order by name" && sqlite3 j.db "select * from pragma_journal_mode"
a|table
ft|table
ft_config|table
ft_content|table
ft_data|table
ft_docsize|table
ft_idx|table
wal
```

Five shadow tables, journalled exactly like the table beside them, because they *are* tables. The module never writes to the file directly, so there is nothing for it to log.

```console runnable
$ cd /home/learner/lab/gw && sqlite3 j.db "select compile_options from pragma_compile_options where compile_options like '%WAL%' or compile_options like '%JOURNAL%' order by 1" && sqlite3 j.db "select sqlite_version()"
DEFAULT_JOURNAL_SIZE_LIMIT=-1
DEFAULT_WAL_AUTOCHECKPOINT=1000
DEFAULT_WAL_SYNCHRONOUS=2
3.46.1
```

Three compiled in defaults, and the one that matters is the autocheckpoint at a thousand pages: that engine moves its WAL back into the database when the file passes that size, which is the job a checkpoint does here.

## The three engines side by side

This server has a write ahead log with twenty-two resource managers, one of which exists for code that is not in the tree. A generic record is a list of page fragments with no record type, no main data and no description, replayed by one routine that copies bytes onto the pages the record names. An extension that uses it gets crash recovery, replication and point in time recovery for nothing, and gives up the ability to describe, compress or specialise its own records. An unlogged relation writes none of them and is truncated by recovery; a relation created and filled in one transaction at `wal_level = minimal` writes none either.

MySQL puts the log inside the storage engine. InnoDB has a redo log, a doublewrite buffer and its own sequence numbers; MyISAM has none and cannot undo a statement. There is no interface through which a new engine borrows InnoDB's log, which is why the engine census reads yes on one row and no on the rest.

SQLite puts the journal in the file format. A rollback journal or a WAL file sits beside the database, there is one writer, and an extension gets no journal interface at all, so a virtual table module that wants durability keeps its data in ordinary tables and inherits the journal those tables already have.

What is the same in all three is which half owns the decision. The extension says what changed; the server, the engine or the file format decides when that is durable. It is why one interface can serve an index method the server has never heard of, and why in the other two engines the question does not arise.

## Clearing up

```console runnable
$ cd /home/learner/lab/gw && rm -f j.db j.db-wal j.db-shm && pg_ctl -D /home/learner/lab/gw/pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf gw && echo dropped && pgrep -c postgres
dropped
9
```

```quiz
id: q-gw-why-one-shared-type
question: Why does an extension that writes pages have to use the Generic resource manager rather than one of its own?
options:
  - text: The number that says which code replays a record is assigned in the server's source tree, and the routine that replays it has to be compiled into the server
    correct: true
    explain: Recovery runs before any extension is loaded, so the replay routine cannot live in a shared library. One shared record type is the way out, and the census shows all twenty-two as built in.
  - text: Extensions are not allowed to write to the write ahead log at all
    why: They are; a bloom index wrote a hundred records for a hundred rows in this lesson.
  - text: The log has run out of resource manager numbers
    why: Twenty-two of two hundred and fifty-six are used, so there is no shortage.
  - text: A record type can only be added by a superuser at run time
    why: There is no statement that adds one; the list comes from the compiled server.
```
```quiz
id: q-gw-page-image-then-delta
question: The first insert after a checkpoint wrote a record of 8302 bytes with 8240 of page image. The next insert into the same page wrote 74 bytes with none. What changed?
options:
  - text: The pages had already been imaged once since the checkpoint, and full page images are only needed for the first change to a page after one
    correct: true
    explain: A torn page can only be repaired from an image, and after the first image every later change can be a delta against it, so the cost of a page image is paid once per page per checkpoint.
  - text: The second insert changed fewer rows
    why: Both statements inserted one row.
  - text: Compression was applied to the second record
    why: wal_compression is off in this cluster, and the second record has no image to compress.
  - text: The second row landed on a page that was already full
    why: Both rows hashed to the same signature page; nothing about fullness is involved.
```
```quiz
id: q-gw-main-data
question: Every generic record in this lesson reports a main data length of zero. What does that say about the format?
options:
  - text: A generic record says nothing except which blocks changed and which bytes in them changed
    correct: true
    explain: Main data is where a record type keeps its own fields, such as the B-tree's two byte offset. A generic record has no fields of its own, so everything it carries hangs off a block reference.
  - text: The record is empty and does nothing at replay
    why: It carried thirty bytes of block data, which is what replay copies onto the page.
  - text: The main data was moved into the page image
    why: The delta record has no page image at all and still reports zero main data.
  - text: Main data is only used by records that belong to a transaction
    why: The B-tree's insert record is in the same transaction and carries two bytes of main data.
```
```quiz
id: q-gw-null-description
question: In one window the B-tree record's description names a slot on a leaf page and the generic record's description is null. Why null rather than empty text?
options:
  - text: The routine that would print a description for a generic record prints nothing, because there is nothing to say about the bytes that is not the page itself
    correct: true
    explain: A description is written by the resource manager, and the one shared by every extension cannot describe what it does not understand. pg_waldump shows the same gap as desc with nothing after it.
  - text: The description is stored in the record and this one was truncated
    why: Descriptions are generated when the record is read, not stored in it.
  - text: pg_walinspect cannot describe records written by extensions
    why: It printed a description for the logical message, whose payload it understands no better.
  - text: The record was written before the extension was installed
    why: The record was written by the extension, in the window the reading covers.
```
```quiz
id: q-gw-vacuum-twelve
question: One vacuum of a table with a bloom index on it produced twelve generic records, and the index is twelve pages. What does that say about the method?
options:
  - text: A bloom vacuum has to read every page, because a signature file has no way to find the entries belonging to one row
    correct: true
    explain: The method has no ordering and no row addresses to look up, so removing dead entries means scanning the whole index and rewriting what changed, one generic record per page.
  - text: Vacuum always writes one record per page of every index
    why: A B-tree vacuum writes records only for the pages it changed, which is usually a small part of the index.
  - text: The twelve records are the table's own pruning
    why: The table's pruning is the eighty-seven Heap2 records in the same window.
  - text: The index was rebuilt from scratch
    why: A rebuild would have replaced the file; the pages were rewritten in place.
```
```quiz
id: q-gw-unlogged-after-crash
question: After a crash the unlogged table held no rows and its bloom index was back to a single page. Why is that the only thing recovery can do?
options:
  - text: Nothing about the relation's contents was ever written to the log, so there is no way to bring its pages to a consistent state
    correct: true
    explain: The pages on disk may be half written and there are no records to replay over them, so recovery truncates the relation and leaves a valid empty one behind.
  - text: Recovery dropped the relation because its index was damaged
    why: Both relations still exist, with their catalogue rows intact.
  - text: Unlogged relations are kept in memory and lost on shutdown
    why: They are ordinary files on disk; a clean shutdown keeps their contents.
  - text: The bloom method cannot be used on an unlogged table
    why: It was used, and the index held two thousand one hundred rows worth of signatures before the crash.
```
```quiz
id: q-gw-minimal-exemption
question: At wal_level minimal, a transaction that created a table, filled it and indexed it wrote no generic records, but a later insert into an existing table wrote a hundred. What is the rule?
options:
  - text: A relation created in the same transaction that fills it is not logged, because nobody else can read it and an abort discards the file
    correct: true
    explain: The server fsyncs the new file at commit instead of logging its contents. The exemption is about new files, which is why an insert into a table that existed before the transaction logs as usual.
  - text: At minimal, index methods do not write to the log at all
    why: The hundred generic records in the second reading were written at minimal.
  - text: The bloom index was built without rows in it
    why: It is ninety thousand bytes over five thousand rows.
  - text: Generic records are only written when a standby is connected
    why: No standby was ever connected in this lesson, and the earlier readings are full of generic records.
```
```quiz
id: q-gw-has-hole-apply
question: A block reference carries the flags HAS_HOLE and APPLY. What do they mean?
options:
  - text: The image left out the run of unused bytes in the middle of the page, and recovery should restore the image rather than patch what it finds
    correct: true
    explain: Every page has its free space in the middle, between the line pointers and the tuples, so leaving it out costs nothing and saves most of a nearly empty page.
  - text: The record has a hole in it and may be incomplete, so recovery should be careful
    why: The hole is in the page, not the record, and it is deliberate.
  - text: The page was removed from the relation and should be applied to the free space map
    why: Neither flag says anything about the free space map.
  - text: The block has to be read from disk before the record can be applied
    why: That is the opposite case, when a record carries a delta rather than an image.
```
```quiz
id: q-gw-myisam-rollback
question: On MySQL, a rollback left two rows in a MyISAM table and none in an InnoDB one. What does that say about where a log lives in that server?
options:
  - text: The log belongs to the storage engine, so an engine without one cannot undo anything and the server has nothing generic to offer it
    correct: true
    explain: InnoDB brings a redo log, a doublewrite buffer and its own sequence numbers; MyISAM brings none, and the engine census reports yes to transactions on one row and no on the rest.
  - text: The rollback failed with an error that was not shown
    why: The statement succeeded; there was simply nothing to undo.
  - text: MyISAM tables are always written outside transactions by design of the server
    why: The transaction was real, which is why the InnoDB table in the same test rolled back.
  - text: The server keeps one log and MyISAM is excluded from it by a setting
    why: There is no such setting; the only log the server owns is the replication log, which cannot roll anything back.
```

## What to remember

- A record in the write ahead log names the resource manager that knows how to replay it. `pg_get_wal_resource_managers()` lists twenty-two in this build, all of them built in, and the `rm_builtin` column exists because the server will load one from a shared library at startup if it finds one registered.
- An extension cannot have a resource manager of its own in practice: the number is assigned in the source tree and the replay routine has to be in the server, because recovery runs before any extension is loaded. Number twenty, `Generic`, is the one every extension shares.
- `pg_walinspect` is how you read the log as rows. `pg_get_wal_records_info(start, end)` gives a row per record, `pg_get_wal_block_info(start, end)` a row per block reference, `pg_get_wal_stats(start, end)` a roll-up per resource manager, and `pg_get_wal_record_info(lsn)` one record whole.
- These functions read the log from the files, so a window can only be read once its records have reached disk. A `checkpoint` before reading is the cheap way to be sure.
- `bloom` is the in-tree extension that writes generic records - an index access method with handler `blhandler` and `amtype` of `i`, the same method the previous lesson read from the outside.
- The first change to a page after a checkpoint carries a full page image, because a page torn by a power failure can only be repaired by replacing it. One insert produced a record of 8302 bytes, 8240 of it image, with `main_data_length` of zero.
- A block reference flagged `APPLY` tells recovery to put the image back rather than patch the page it finds. `HAS_HOLE` says the unused run in the middle of the page was left out of the image, which is why one of the two images in that record was 8192 bytes and the other 48.
- The next insert into the same page was 74 bytes with no image and thirty bytes of block data. That is a generic record with nothing else in it - a list of fragments saying at this offset, these bytes, built by comparing the page before and after and copied back at replay by code that does not know what they mean.
- `main_data_length` is zero for every generic record. Main data is where a record type keeps fields of its own, and this one has none, so everything it carries hangs off a block reference.
- For contrast, the B-tree's `INSERT_LEAF` record for the same work was 64 bytes with two bytes of main data and a description naming the slot on the leaf page. Its replay routine knows how to insert an index tuple, so it does not have to be told which bytes moved.
- A generic record's description is null, not empty text, and `pg_waldump` prints `desc: Generic ,` with nothing after it. The routine that would describe it prints nothing, because there is nothing to say that is not the page itself.
- `LogicalMessage`, number twenty-one, is the other record type carrying bytes the server does not understand, and it does have a description - `transactional, prefix "lab"` and the payload in hex - because its shape is known and it is never applied to a page.
- A hundred rows into a bloom index were a hundred generic records and 7406 bytes, with no page images. A hundred rows into a B-tree were a hundred records and 31604 bytes, of which 25248 was page images for leaf pages not yet imaged since the checkpoint.
- `explain (analyze, wal)` reports a statement's own usage. Ten rows gave `WAL: records=20 fpi=2 bytes=5749` - ten heap inserts, ten generic records, and two page images because a checkpoint had just run.
- Vacuum writes generic records too. One pass over a table with a bloom index on it produced twelve of them, one per page of a twelve page index, because a signature file cannot find the entries belonging to one row and the method has to read all of it. The vacuum's own `WAL usage` line reported 104 records and 125258 bytes.
- The reason for all of it is in the crash. After an immediate stop and recovery, the same ten rows matched and the same `Bitmap Index Scan on t_bloom` answered them. Everything the extension did since the last checkpoint was replayed by a routine that copied bytes onto pages.
- An unlogged relation writes no generic records at all. Creating one with 2100 rows and a bloom index wrote 46 B-tree, 7 heap and 2 `Storage` records, which are the catalogue and the two new files - nothing of the relation's contents.
- Recovery truncates an unlogged relation. After the second crash the table held no rows and its index was back to 8192 bytes, while the logged table and its index were untouched. That is why a method must write records at all - without them, the only safe thing recovery can do with its pages is throw them away.
- At `wal_level = minimal`, a relation created in the transaction that fills it writes no records for its contents either; the file is fsynced at commit instead. The census was the same three resource managers as the unlogged case, and an insert into a table that existed before the transaction still wrote its hundred generic records. The exemption is about new files, not about the method.
- MySQL has no generic log interface because the log belongs to the storage engine. `information_schema.engines` answers yes to transactions, XA and savepoints on the `InnoDB` row and no on every other available engine, and a rollback left two rows in a `MyISAM` table and none in an `InnoDB` one.
- That engine's durability settings are all InnoDB's - `innodb_redo_log_capacity` of 33554432, `innodb_doublewrite` on for torn pages, `innodb_flush_log_at_trx_commit` of 1 - and fifty-three of its metrics live under the `log` subsystem. `log_bin` is the replication log and cannot roll anything back.
- SQLite puts the journal in the file format. The default mode is a rollback journal holding the old pages, which appears beside the database for the duration of a write and is gone afterwards; WAL mode adds a `-wal` and a `-shm` file that exist while a connection is open. `journal_mode=off` is refused with the mode still in force as the answer, from WAL and from a plain journal alike.
- An extension there gets tables, not a journal. An `fts5` index is five shadow tables in the same file, journalled exactly like the table beside them, because they are tables - the module never writes to the file itself.
- The division is the same in all three. The extension says what changed; the server, the engine or the file format decides when that is durable.

## Practical tasks

```task
id: p-gw-the-resource-managers-and-the-first-write
title: "The resource managers, a whole page, and thirty bytes"
folder: /home/learner/lab/gw-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gw-t1
  cd /home/learner/lab/gw-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f rmgrs.txt firstwrite.txt delta.txt btree.txt initdb.log lab.log recover.log j.db j.db-journal j.db-wal j.db-shm
  mysql learner -N -e "drop table if exists ml" > /dev/null 2>&1 || true
  mysql learner -N -e "drop table if exists il" > /dev/null 2>&1 || true
goal: |
  1. Build a cluster of your own in `pgd` on port 5631 with its socket in this folder, no log line prefix, autovacuum off and WAL summarization off, start it, create `bloom` and `pg_walinspect`, then make `t (id int, a int, b int)` and `s (id int, a int, b int)` of five thousand rows each where `a` is the key modulo a hundred and `b` the key modulo seven, a bloom index `t_bloom` over `(a, b)` of `t`, and an ordinary index `s_btree` over `s (a)`. Stop the cluster and remove the directory at the end.
  2. Record in `rmgrs.txt` the port and whether this is PostgreSQL 18, then how many resource managers the build has with how many of them are built in and how many are not, then every one of them with its id and whether it is built in, then the WAL level, full page writes, WAL compression and data checksums, then the three extensions the lesson uses with their default version, then, once `bloom` and `pg_walinspect` exist, every function `pg_walinspect` ships with its identity arguments, then the bloom access method with its handler, its type and the extension it came from, then both indexes with their method, their pages and their bytes.
  3. Record in `firstwrite.txt`, after a checkpoint, the Generic record one inserted row writes with its length, its main data length and its FPI length, then every block reference of that window with its fork, its block, its data length, its FPI length and its FPI flags. Record in `delta.txt` the same two readings for a second inserted row, with the block data itself this time, then the whole record expanded with the three LSNs and the transaction id left out.
  4. Record in `btree.txt`, after a checkpoint, the B-tree records one row inserted into `s` writes with their length, their FPI length and their description, then the same for a second row, then one row inserted into each table with both descriptions, whether each is null, and the main data length, then the record a transactional logical message with the prefix `lab` and a payload of `ten bytes.` writes.
hints:
  - 'Every resource manager in this build is compiled in, so the third column of the first census is zero'
  - 'A Generic record carries no main data at all, which is why its description is empty'
  - 'The first write after a checkpoint pays for whole pages, and the second writes only what changed'
  - 'The B-tree record says which offset it inserted at, because it has a record type of its own to say it in'
solution: |
  cd /home/learner/lab/gw-t1
  W=/home/learner/lab/gw-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5631" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "summarize_wal = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5631 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5631 -d postgres"
  $Q -tAc "select current_setting('port') as the_port, version() like 'PostgreSQL 18%' as eighteen" >> rmgrs.txt
  $Q -tAc "select count(*) as resource_managers, count(*) filter (where rm_builtin) as builtin, count(*) filter (where not rm_builtin) as custom from pg_get_wal_resource_managers()" >> rmgrs.txt
  $Q -tAc "select rm_id, rm_name, rm_builtin from pg_get_wal_resource_managers() order by rm_id" >> rmgrs.txt
  $Q -tAc "select current_setting('wal_level') as wal_level, current_setting('full_page_writes') as full_page_writes, current_setting('wal_compression') as wal_compression, current_setting('data_checksums') as data_checksums" >> rmgrs.txt
  $Q -tAc "select name, default_version from pg_available_extensions where name in ('bloom', 'pg_walinspect', 'pageinspect') order by name" >> rmgrs.txt
  $Q -q -c "create extension bloom" -c "create extension pg_walinspect"
  $Q -tAc "select p.proname, pg_get_function_identity_arguments(p.oid) as arguments from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'pg_walinspect' order by p.proname" >> rmgrs.txt
  $Q -tAc "select a.amname, a.amhandler::regproc as handler, a.amtype, e.extname from pg_am a join pg_depend d on d.objid = a.oid join pg_extension e on e.oid = d.refobjid where a.amname = 'bloom'" >> rmgrs.txt
  $Q -q -c "create table t (id int, a int, b int)"
  $Q -q -c "insert into t select i, i % 100, i % 7 from generate_series(1, 5000) as i"
  $Q -q -c "create index t_bloom on t using bloom (a, b)"
  $Q -q -c "create table s (id int, a int, b int)"
  $Q -q -c "insert into s select i, i % 100, i % 7 from generate_series(1, 5000) as i"
  $Q -q -c "create index s_btree on s (a)"
  $Q -tAc "select c.relname, m.amname, pg_relation_size(c.oid) / 8192 as pages, pg_relation_size(c.oid) as bytes from pg_class c join pg_am m on m.oid = c.relam where c.relname in ('t_bloom', 's_btree') order by c.relname" >> rmgrs.txt
  $Q -q -c "checkpoint"
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into t values (10001, 42, 3)"
  $Q -tAc "select resource_manager, record_type, record_length, main_data_length, fpi_length from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic'" >> firstwrite.txt
  $Q -tAc "select block_id, relforknumber, relblocknumber, block_data_length, block_fpi_length, block_fpi_info from pg_get_wal_block_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic' order by block_id" >> firstwrite.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into t values (10002, 42, 3)"
  $Q -tAc "select resource_manager, record_type, record_length, main_data_length, fpi_length from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic'" >> delta.txt
  $Q -tAc "select block_id, relblocknumber, block_data_length, block_fpi_length, block_data from pg_get_wal_block_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic' order by block_id" >> delta.txt
  $Q -x -tc "select * from pg_get_wal_record_info((select min(start_lsn) from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Generic'))" | grep -vE "^(start_lsn|end_lsn|prev_lsn|xid)" | sed -E "s/ +$//" | grep -vE "^$" >> delta.txt
  $Q -q -c "checkpoint"
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into s values (10001, 42, 3)"
  $Q -tAc "select resource_manager, record_type, record_length, fpi_length, description from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Btree'" >> btree.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into s values (10002, 42, 3)"
  $Q -tAc "select resource_manager, record_type, record_length, fpi_length, description from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'Btree'" >> btree.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into t values (10006, 42, 3)" -c "insert into s values (10003, 42, 3)"
  $Q -tAc "select resource_manager, record_type, description, description is null as description_is_null, main_data_length from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree') order by resource_manager" >> btree.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "select pg_logical_emit_message(true, 'lab', 'ten bytes.')" > /dev/null
  $Q -tAc "select resource_manager, record_type, record_length, main_data_length, description from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager = 'LogicalMessage'" >> btree.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "Twenty-two resource managers and the extension that writes them"
    run: cd /home/learner/lab/gw-t1 && test -s rmgrs.txt && cat rmgrs.txt
    expect: |
      5631|t
      22|22|0
      0|XLOG|t
      1|Transaction|t
      2|Storage|t
      3|CLOG|t
      4|Database|t
      5|Tablespace|t
      6|MultiXact|t
      7|RelMap|t
      8|Standby|t
      9|Heap2|t
      10|Heap|t
      11|Btree|t
      12|Hash|t
      13|Gin|t
      14|Gist|t
      15|Sequence|t
      16|SPGist|t
      17|BRIN|t
      18|CommitTs|t
      19|ReplicationOrigin|t
      20|Generic|t
      21|LogicalMessage|t
      replica|on|off|on
      bloom|1.0
      pageinspect|1.13
      pg_walinspect|1.1
      pg_get_wal_block_info|start_lsn pg_lsn, end_lsn pg_lsn, show_data boolean, OUT start_lsn pg_lsn, OUT end_lsn pg_lsn, OUT prev_lsn pg_lsn, OUT block_id smallint, OUT reltablespace oid, OUT reldatabase oid, OUT relfilenode oid, OUT relforknumber smallint, OUT relblocknumber bigint, OUT xid xid, OUT resource_manager text, OUT record_type text, OUT record_length integer, OUT main_data_length integer, OUT block_data_length integer, OUT block_fpi_length integer, OUT block_fpi_info text[], OUT description text, OUT block_data bytea, OUT block_fpi_data bytea
      pg_get_wal_record_info|in_lsn pg_lsn, OUT start_lsn pg_lsn, OUT end_lsn pg_lsn, OUT prev_lsn pg_lsn, OUT xid xid, OUT resource_manager text, OUT record_type text, OUT record_length integer, OUT main_data_length integer, OUT fpi_length integer, OUT description text, OUT block_ref text
      pg_get_wal_records_info|start_lsn pg_lsn, end_lsn pg_lsn, OUT start_lsn pg_lsn, OUT end_lsn pg_lsn, OUT prev_lsn pg_lsn, OUT xid xid, OUT resource_manager text, OUT record_type text, OUT record_length integer, OUT main_data_length integer, OUT fpi_length integer, OUT description text, OUT block_ref text
      pg_get_wal_stats|start_lsn pg_lsn, end_lsn pg_lsn, per_record boolean, OUT "resource_manager/record_type" text, OUT count bigint, OUT count_percentage double precision, OUT record_size bigint, OUT record_size_percentage double precision, OUT fpi_size bigint, OUT fpi_size_percentage double precision, OUT combined_size bigint, OUT combined_size_percentage double precision
      bloom|blhandler|i|bloom
      s_btree|btree|7|57344
      t_bloom|bloom|11|90112
  - name: "A whole page"
    run: cd /home/learner/lab/gw-t1 && test -s firstwrite.txt && cat firstwrite.txt
    expect: |
      Generic|Generic|8302|0|8240
      0|0|0|0|8192|{APPLY}
      1|0|11|0|48|{HAS_HOLE,APPLY}
  - name: "Thirty bytes"
    run: cd /home/learner/lab/gw-t1 && test -s delta.txt && cat delta.txt
    expect: |
      Generic|Generic|74|0|0
      0|11|30|0|\x0c000100382800100000001b00070000840000010000000008f81f010002
      resource_manager | Generic
      record_type      | Generic
      record_length    | 74
      main_data_length | 0
      fpi_length       | 0
      description      |
      block_ref        | blkref #0: rel 1663/5/16405 fork main blk 11
  - name: "What a record type would have bought"
    run: cd /home/learner/lab/gw-t1 && test -s btree.txt && cat btree.txt
    expect: |
      Btree|INSERT_LEAF|7585|7532|off: 22
      Btree|INSERT_LEAF|64|0|off: 23
      Btree|INSERT_LEAF|off: 24|f|2
      Generic|Generic||t|0
      LogicalMessage|MESSAGE|64|38|transactional, prefix "lab"; payload (10 bytes): 74 65 6E 20 62 79 74 65 73 2E
```

```task
id: p-gw-a-hundred-rows-a-vacuum-and-the-crash
title: "A hundred rows, a vacuum, the dump and the crash"
folder: /home/learner/lab/gw-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gw-t2
  cd /home/learner/lab/gw-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f hundred.txt vacuum.txt dump.txt crash.txt initdb.log lab.log recover.log j.db j.db-journal j.db-wal j.db-shm
  mysql learner -N -e "drop table if exists ml" > /dev/null 2>&1 || true
  mysql learner -N -e "drop table if exists il" > /dev/null 2>&1 || true
goal: |
  1. Build a cluster of your own in `pgd` on port 5632 with its socket in this folder, no log line prefix, autovacuum off and WAL summarization off, start it, create `bloom` and `pg_walinspect`, then make `t (id int, a int, b int)` and `s (id int, a int, b int)` of five thousand rows each where `a` is the key modulo a hundred and `b` the key modulo seven, a bloom index `t_bloom` over `(a, b)` of `t`, and an ordinary index `s_btree` over `s (a)`. Stop the cluster and remove the directory at the end.
  2. Record in `hundred.txt` the port and the pages `t_bloom` holds, then, after a checkpoint, the records a hundred rows inserted into `t` write by resource manager and record type with their count, their bytes and their FPI bytes, then the same for a hundred rows inserted into `s`, then the roll-up `pg_get_wal_stats` gives for a third hundred rows into `t`, counting only the three resource managers that wrote anything, then the plan a ten row insert gets with `analyze` and `wal` on and costs, timing and summary off.
  3. Record in `vacuum.txt` the pages and bytes `t_bloom` holds now, then what a delete of every tenth row prints, then the three lines a verbose vacuum prints about its index scans, about the bloom index and about its own WAL usage, then, after a checkpoint, the records of that window by resource manager with their FPI bytes, counting only the two that wrote anything.
  4. Record in `dump.txt` the first three Generic records `pg_waldump` prints for a five row insert, with the lengths, the LSNs and the previous LSNs replaced. Record in `crash.txt` the rows in `t` and the rows matching both indexed columns, then the plan that count gets with sequential scans off, then the four lines recovery prints after an immediate stop, with the LSNs replaced and the usage line trimmed, then the same rows and the same plan again.
hints:
  - 'The second hundred rows go into a B-tree, so the resource manager changes while the heap records do not'
  - 'A vacuum reports its own WAL usage, and the line about the bloom index comes from the method rather than from vacuum'
  - 'pg_waldump wants the directory the cluster writes WAL into, and the first record of the window is the one carrying a page image'
  - 'The plan after recovery is the same plan, which is what writing the index pages down bought'
solution: |
  cd /home/learner/lab/gw-t2
  W=/home/learner/lab/gw-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5632" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "summarize_wal = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5632 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5632 -d postgres"
  $Q -q -c "create extension bloom" -c "create extension pg_walinspect"
  $Q -q -c "create table t (id int, a int, b int)"
  $Q -q -c "insert into t select i, i % 100, i % 7 from generate_series(1, 5000) as i"
  $Q -q -c "create index t_bloom on t using bloom (a, b)"
  $Q -q -c "create table s (id int, a int, b int)"
  $Q -q -c "insert into s select i, i % 100, i % 7 from generate_series(1, 5000) as i"
  $Q -q -c "create index s_btree on s (a)"
  $Q -tAc "select current_setting('port') as the_port, pg_relation_size('t_bloom') / 8192 as bloom_pages" >> hundred.txt
  $Q -q -c "checkpoint"
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into t select 12000 + i, i % 100, i % 7 from generate_series(1, 100) as i"
  $Q -tAc "select resource_manager, record_type, count(*) as records, sum(record_length) as bytes, sum(fpi_length) as fpi_bytes from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree', 'Heap', 'Transaction') group by 1, 2 order by 1, 2" >> hundred.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into s select 12000 + i, i % 100, i % 7 from generate_series(1, 100) as i"
  $Q -tAc "select resource_manager, record_type, count(*) as records, sum(record_length) as bytes, sum(fpi_length) as fpi_bytes from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree', 'Heap', 'Transaction') group by 1, 2 order by 1, 2" >> hundred.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into t select 13000 + i, i % 100, i % 7 from generate_series(1, 100) as i"
  $Q -tAc "select \"resource_manager/record_type\" as rmgr, count, record_size, fpi_size, combined_size from pg_get_wal_stats('$SL', pg_current_wal_lsn()) where count > 0 and \"resource_manager/record_type\" in ('Generic', 'Heap', 'Transaction') order by 1" >> hundred.txt
  $Q -q -c "checkpoint"
  $Q -tc "explain (analyze, costs off, timing off, summary off, wal) insert into t select 40000 + i, i % 100, i % 7 from generate_series(1, 10) as i" | grep -vE "^$" | sed -E "s/^ //" >> hundred.txt
  $Q -tAc "select pg_relation_size('t_bloom') / 8192 as bloom_pages_now, pg_relation_size('t_bloom') as bytes" >> vacuum.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -c "delete from t where id % 10 = 0" >> vacuum.txt
  $Q -c "vacuum (verbose) t" 2>&1 | grep -E "index scans:|^index \"t_bloom\"|^WAL usage" >> vacuum.txt
  $Q -q -c "checkpoint"
  $Q -tAc "select resource_manager, count(*) as records, sum(fpi_length) as fpi_bytes from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Heap2') group by 1 order by 1" >> vacuum.txt
  $Q -q -c "checkpoint"
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into t select 20000 + i, i % 100, i % 7 from generate_series(1, 5) as i"
  pg_waldump -p pgd/pg_wal -r Generic -s "$SL" 2>/dev/null | sed -E "s|len \(rec/tot\): *[0-9]+/ *[0-9]+|len: N|; s|lsn: [0-9A-F]+/[0-9A-F]+|lsn: X|; s|prev [0-9A-F]+/[0-9A-F]+|prev X|" | head -3 >> dump.txt
  $Q -tAc "select (select count(*) from t) as rows_in_t, (select count(*) from t where a = 42 and b = 3) as matching_rows" >> crash.txt
  $Q -tc "set enable_seqscan = off" -c "explain (costs off) select count(*) from t where a = 42 and b = 3" | grep -vE "^$" | sed -E "s/^ //" >> crash.txt
  pg_ctl -D pgd -m immediate stop > /dev/null 2>&1
  pg_ctl -D pgd -l recover.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5632 -q && break; sleep 1; done
  grep -E "not properly shut down|redo (starts|done)|ready to accept" recover.log | sed -E "s|at [0-9A-F]+/[0-9A-F]+|at LSN|; s| system usage.*$||" >> crash.txt
  $Q -tAc "select (select count(*) from t) as rows_in_t, (select count(*) from t where a = 42 and b = 3) as matching_rows" >> crash.txt
  $Q -tc "set enable_seqscan = off" -c "explain (costs off) select count(*) from t where a = 42 and b = 3" | grep -vE "^$" | sed -E "s/^ //" >> crash.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "A hundred rows through each method"
    run: cd /home/learner/lab/gw-t2 && test -s hundred.txt && cat hundred.txt
    expect: |
      5632|11
      Generic|Generic|100|15634|8240
      Heap|INSERT|100|6975|288
      Transaction|COMMIT|1|34|0
      Btree|INSERT_LEAF|100|39125|32780
      Heap|INSERT|100|6975|288
      Transaction|COMMIT|1|34|0
      Generic|100|7406|0|7406
      Heap|100|6700|0|6700
      Transaction|1|34|0|34
      Insert on t (actual rows=0.00 loops=1)
        Buffers: shared hit=69 dirtied=2
        WAL: records=20 fpi=2 bytes=5569
        ->  Function Scan on generate_series i (actual rows=10.00 loops=1)
  - name: "What a vacuum writes"
    run: cd /home/learner/lab/gw-t2 && test -s vacuum.txt && cat vacuum.txt
    expect: |
      12|98304
      DELETE 521
      INFO:  finished vacuuming "postgres.public.t": index scans: 1
      index "t_bloom": pages: 12 in total, 0 newly deleted, 0 currently deleted, 0 reusable
      WAL usage: 104 records, 17 full page images, 129783 bytes, 0 buffers full
      Generic|12|80512
      Heap2|87|8192
  - name: "What the dump shows"
    run: cd /home/learner/lab/gw-t2 && test -s dump.txt && cat dump.txt
    expect: |
      rmgr: Generic     len: N, tx:        765, lsn: X, prev X, desc: Generic , blkref #0: rel 1663/5/16405 blk 1 FPW
      rmgr: Generic     len: N, tx:        765, lsn: X, prev X, desc: Generic , blkref #0: rel 1663/5/16405 blk 1
      rmgr: Generic     len: N, tx:        765, lsn: X, prev X, desc: Generic , blkref #0: rel 1663/5/16405 blk 1
  - name: "The crash"
    run: cd /home/learner/lab/gw-t2 && test -s crash.txt && cat crash.txt
    expect: |
      4694|7
      SET
      Aggregate
        ->  Bitmap Heap Scan on t
              Recheck Cond: ((a = 42) AND (b = 3))
              ->  Bitmap Index Scan on t_bloom
                    Index Cond: ((a = 42) AND (b = 3))
      LOG:  database system was not properly shut down; automatic recovery in progress
      LOG:  redo starts at LSN
      LOG:  redo done at LSN
      LOG:  database system is ready to accept connections
      4694|7
      SET
      Aggregate
        ->  Bitmap Heap Scan on t
              Recheck Cond: ((a = 42) AND (b = 3))
              ->  Bitmap Index Scan on t_bloom
                    Index Cond: ((a = 42) AND (b = 3))
```

```task
id: p-gw-unlogged-minimal-and-the-other-engines
title: "An unlogged index, the one exemption, and the other two engines"
folder: /home/learner/lab/gw-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/gw-t3
  cd /home/learner/lab/gw-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f unlogged.txt minimal.txt mysql.txt sqlite.txt initdb.log lab.log recover.log j.db j.db-journal j.db-wal j.db-shm
  mysql learner -N -e "drop table if exists ml" > /dev/null 2>&1 || true
  mysql learner -N -e "drop table if exists il" > /dev/null 2>&1 || true
goal: |
  1. Build a cluster of your own in `pgd` on port 5633 with its socket in this folder, no log line prefix, autovacuum off and WAL summarization off, start it, create `bloom` and `pg_walinspect`, then make `t (id int, a int, b int)` and `s (id int, a int, b int)` of five thousand rows each where `a` is the key modulo a hundred and `b` the key modulo seven, a bloom index `t_bloom` over `(a, b)` of `t`, and an ordinary index `s_btree` over `s (a)`. Stop the cluster and remove the directory at the end.
  2. Record in `unlogged.txt` the port and the rows in `t`, then the records an unlogged table of 2100 rows with a bloom index of its own writes by resource manager, then all four relations with their persistence, their kind and their bytes, then the rows both tables hold, then the four lines recovery prints after an immediate stop, with the LSNs replaced and the usage line trimmed, then the rows both tables hold afterwards, and the bytes both bloom indexes hold.
  3. Record in `minimal.txt` the WAL level and the senders the cluster has once it is restarted at the minimal level with no senders, then the records a table of five thousand rows created, filled and indexed inside one transaction writes by resource manager, then the records a hundred rows inserted into the table that already existed write, then the bytes the new bloom index holds beside the rows its table has.
  4. Record in `mysql.txt` every engine of the other server with its support, transactions, XA and savepoints, then the five redo and binary log variables, then the rows a MyISAM table has after a rollback and the rows an InnoDB table has after the same, then how many log metrics the engine has and three of them with their comment, then the learner tables left once both are dropped. Record in `sqlite.txt` the journal mode a new file has with the files beside it, then the files during a transaction and the rows after a rollback, then what each of the six journal modes answers when it is set, then what `off` answers right after `delete`, then the files WAL mode makes with what a truncating checkpoint and an integrity check print, then every object a full text table creates and the journal mode afterwards, then the compile options about WAL and journals and the version.
hints:
  - 'An unlogged relation writes no Generic records at all, which is why its index comes back empty'
  - 'At the minimal level a relation created in the same transaction is written straight to its file instead of through WAL'
  - 'One of the two engines rolls the transaction back and the other has nothing to roll it back with'
  - 'Setting the journal mode to off does not take in this build, so the pragma answers with the mode still in force'
solution: |
  cd /home/learner/lab/gw-t3
  W=/home/learner/lab/gw-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5633" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "summarize_wal = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5633 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5633 -d postgres"
  $Q -q -c "create extension bloom" -c "create extension pg_walinspect"
  $Q -q -c "create table t (id int, a int, b int)"
  $Q -q -c "insert into t select i, i % 100, i % 7 from generate_series(1, 5000) as i"
  $Q -q -c "create index t_bloom on t using bloom (a, b)"
  $Q -q -c "create table s (id int, a int, b int)"
  $Q -q -c "insert into s select i, i % 100, i % 7 from generate_series(1, 5000) as i"
  $Q -q -c "create index s_btree on s (a)"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> unlogged.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "create unlogged table u (id int, a int, b int)" -c "insert into u select i, i % 100, i % 7 from generate_series(1, 2100) as i" -c "create index u_bloom on u using bloom (a, b)"
  $Q -tAc "select resource_manager, count(*) as records from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree', 'Heap', 'Storage') group by 1 order by 1" >> unlogged.txt
  $Q -tAc "select relname, relpersistence, relkind, pg_relation_size(oid) as bytes from pg_class where relname in ('t', 't_bloom', 'u', 'u_bloom') order by relname" >> unlogged.txt
  $Q -tAc "select (select count(*) from u) as rows_in_u, (select count(*) from t) as rows_in_t" >> unlogged.txt
  pg_ctl -D pgd -m immediate stop > /dev/null 2>&1
  pg_ctl -D pgd -l recover.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5633 -q && break; sleep 1; done
  grep -E "not properly shut down|redo (starts|done)|ready to accept" recover.log | sed -E "s|at [0-9A-F]+/[0-9A-F]+|at LSN|; s| system usage.*$||" >> unlogged.txt
  $Q -tAc "select (select count(*) from u) as rows_in_u, (select count(*) from t) as rows_in_t" >> unlogged.txt
  $Q -tAc "select relname, pg_relation_size(oid) as bytes from pg_class where relname in ('u_bloom', 't_bloom') order by relname" >> unlogged.txt
  printf '%s\n' "wal_level = minimal" "max_wal_senders = 0" >> pgd/postgresql.conf
  pg_ctl -D pgd -m fast restart > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5633 -q && break; sleep 1; done
  $Q -tAc "select current_setting('wal_level') as wal_level, current_setting('max_wal_senders') as max_wal_senders" >> minimal.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "begin; create table m (id int, a int, b int); insert into m select i, i % 100, i % 7 from generate_series(1, 5000) as i; create index m_bloom on m using bloom (a, b); commit"
  $Q -tAc "select resource_manager, count(*) as records from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Btree', 'Heap', 'Storage') group by 1 order by 1" >> minimal.txt
  SL=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into t select 30000 + i, i % 100, i % 7 from generate_series(1, 100) as i"
  $Q -tAc "select resource_manager, count(*) as records from pg_get_wal_records_info('$SL', pg_current_wal_lsn()) where resource_manager in ('Generic', 'Heap') group by 1 order by 1" >> minimal.txt
  $Q -tAc "select pg_relation_size('m_bloom') as m_bloom_bytes, (select count(*) from m) as rows_in_m" >> minimal.txt
  mysql learner -e "select engine, support, transactions, xa, savepoints from information_schema.engines order by engine" >> mysql.txt
  mysql learner -e "show variables where variable_name in ('innodb_redo_log_capacity', 'innodb_doublewrite', 'innodb_flush_log_at_trx_commit', 'innodb_log_write_ahead_size', 'log_bin')" >> mysql.txt
  mysql learner -e "create table ml (id int) engine=myisam"
  mysql learner -e "start transaction; insert into ml values (1), (2); rollback; select count(*) as rows_after_a_rollback from ml" >> mysql.txt 2>&1
  mysql learner -e "create table il (id int) engine=innodb"
  mysql learner -e "start transaction; insert into il values (1), (2); rollback; select count(*) as rows_after_a_rollback from il" >> mysql.txt
  mysql learner -N -e "select count(*) as log_metrics from information_schema.innodb_metrics where subsystem = 'log'" >> mysql.txt
  mysql learner -e "select name, comment from information_schema.innodb_metrics where name in ('log_lsn_last_checkpoint', 'log_writes', 'log_padded') order by name" >> mysql.txt
  mysql learner -e "drop table ml; drop table il"
  mysql learner -N -e "select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f j.db j.db-journal j.db-wal j.db-shm
  sqlite3 j.db "create table a (id integer primary key, v text); insert into a values (1, 'one'); select * from pragma_journal_mode" >> sqlite.txt
  ls j.db* >> sqlite.txt
  printf '%s\n' "begin;" "insert into a values (2, 'two');" ".shell ls j.db*" "rollback;" "select count(*) as rows_after_a_rollback from a;" | sqlite3 j.db >> sqlite.txt
  ls j.db* >> sqlite.txt
  for M in delete truncate persist memory wal off; do printf '%s -> ' "$M" >> sqlite.txt; sqlite3 j.db "pragma journal_mode=$M" >> sqlite.txt; done
  sqlite3 j.db "pragma journal_mode=delete; pragma journal_mode=off; select * from pragma_journal_mode" >> sqlite.txt
  printf '%s\n' "pragma journal_mode=wal;" "insert into a values (3, 'three');" ".shell ls j.db*" "pragma wal_checkpoint(truncate);" "pragma integrity_check;" | sqlite3 j.db >> sqlite.txt
  ls j.db* >> sqlite.txt
  sqlite3 j.db "create virtual table ft using fts5(body); insert into ft values ('a line of text'); select name, type from sqlite_master order by name" >> sqlite.txt
  sqlite3 j.db "select * from pragma_journal_mode" >> sqlite.txt
  sqlite3 j.db "select compile_options from pragma_compile_options where compile_options like '%WAL%' or compile_options like '%JOURNAL%' order by 1" >> sqlite.txt
  sqlite3 j.db "select sqlite_version()" >> sqlite.txt
  rm -f j.db j.db-journal j.db-wal j.db-shm
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "The index that wrote nothing"
    run: cd /home/learner/lab/gw-t3 && test -s unlogged.txt && cat unlogged.txt
    expect: |
      5633|5000
      Btree|46
      Heap|7
      Storage|2
      t|p|r|229376
      t_bloom|p|i|90112
      u|u|r|98304
      u_bloom|u|i|49152
      2100|5000
      LOG:  database system was not properly shut down; automatic recovery in progress
      LOG:  redo starts at LSN
      LOG:  redo done at LSN
      LOG:  database system is ready to accept connections
      0|5000
      t_bloom|90112
      u_bloom|8192
  - name: "The one exemption"
    run: cd /home/learner/lab/gw-t3 && test -s minimal.txt && cat minimal.txt
    expect: |
      minimal|0
      Btree|46
      Heap|7
      Storage|2
      Generic|100
      Heap|100
      90112|5000
  - name: "The log belongs to the engine"
    run: cd /home/learner/lab/gw-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      engine	support	transactions	xa	savepoints
      ARCHIVE	YES	NO	NO	NO
      BLACKHOLE	YES	NO	NO	NO
      CSV	YES	NO	NO	NO
      FEDERATED	NO	NULL	NULL	NULL
      InnoDB	DEFAULT	YES	YES	YES
      MEMORY	YES	NO	NO	NO
      MRG_MYISAM	YES	NO	NO	NO
      MyISAM	YES	NO	NO	NO
      ndbcluster	NO	NULL	NULL	NULL
      ndbinfo	NO	NULL	NULL	NULL
      PERFORMANCE_SCHEMA	YES	NO	NO	NO
      Variable_name	Value
      innodb_doublewrite	ON
      innodb_flush_log_at_trx_commit	1
      innodb_log_write_ahead_size	8192
      innodb_redo_log_capacity	33554432
      log_bin	ON
      rows_after_a_rollback
      2
      rows_after_a_rollback
      0
      53
      name	comment
      log_lsn_last_checkpoint	LSN at last checkpoint
      log_padded	Bytes of log padded for log write ahead
      log_writes	Number of log writes
      0
  - name: "The journal belongs to the file"
    run: cd /home/learner/lab/gw-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      delete
      j.db
      j.db
      j.db-journal
      1
      j.db
      delete -> delete
      truncate -> truncate
      persist -> persist
      memory -> memory
      wal -> wal
      off -> wal
      delete
      delete
      delete
      wal
      j.db
      j.db-shm
      j.db-wal
      0|0|0
      ok
      j.db
      a|table
      ft|table
      ft_config|table
      ft_content|table
      ft_data|table
      ft_docsize|table
      ft_idx|table
      wal
      DEFAULT_JOURNAL_SIZE_LIMIT=-1
      DEFAULT_WAL_AUTOCHECKPOINT=1000
      DEFAULT_WAL_SYNCHRONOUS=2
      3.46.1
```
