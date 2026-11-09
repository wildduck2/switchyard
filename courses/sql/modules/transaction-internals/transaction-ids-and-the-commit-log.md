---
id: transaction-ids-and-the-commit-log
title: "Transaction ids and the commit log"
objective: "Follow a transaction id into the commit log, and say what a commit record makes durable."
objectives:
  - "Say which statements get a transaction id, and read the id out of a row."
  - "Ask the commit log what happened to a transaction, and find the two bits it answered from."
  - "Say what a commit writes to the log and to the clog, and what a checkpoint moves to disk."
  - "Kill a server in the middle of a transaction, and account for every id afterwards."
---

The module on physical storage read a transaction id out of every row it looked at. A tuple header carries two of them, `xmin` for the transaction that created the version and `xmax` for the transaction that deleted it, and the whole of visibility is a comparison between those two numbers and what the reading transaction is allowed to see. That left one question open, and it is the question this module starts with: given the number 758 in a row, how does the server find out whether transaction 758 committed?

The answer is a second structure, one byte of which answers for four transactions. It is a directory of fixed size files called `pg_xact`, usually called the commit log or the clog, and it stores two bits per transaction id: in progress, committed, aborted, or sub committed. Nothing else. No timestamps unless you ask for them, no statement text, no user name. Two bits.

That is enough because of how the rest of the design is arranged. A row version does not record whether it is visible; it records who made it. A reader takes the id, asks the clog, and caches the answer in the row itself as a hint bit so the next reader does not have to ask. A commit is therefore not a rewrite of the rows a transaction touched. It is one record in the write ahead log and two bits in the clog, which is why committing a transaction that inserted a million rows costs the same as committing one that inserted one.

This lesson follows one id all the way through. Where the counter lives and who gets an id out of it, what the two types are and why a row carries the narrow one, what the clog says about a committed transaction and an aborted one, which byte of which file those two bits are in, what a commit writes to the write ahead log, how to make the server remember when a transaction committed, and what happens to an id that was handed out to a transaction the server then lost in a crash. The `[[transactions]]` module is this from the outside, and the `[[mvcc-and-vacuum]]` module is the visibility rules these numbers feed. Here we read the numbers.

## The lab

A cluster of our own, on a port of its own, with autovacuum off, because a vacuum changes transaction ids in rows and this lesson measures them. The interesting thing about a freshly made cluster is that `pg_xact` already holds one file of 8192 bytes, so the first page of the commit log exists before you have run a single statement.

```console runnable
$ cd /home/learner/lab && rm -rf /home/learner/lab/tx && mkdir -p /home/learner/lab/tx && cd /home/learner/lab/tx && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && echo "the cluster is made" && ls -1 pgd/pg_xact && ls -l pgd/pg_xact/0000 | awk '{print $5, $9}'
the cluster is made
0000
8192 pgd/pg_xact/0000
```

```console runnable
$ cd /home/learner/lab/tx && printf '%s\n' "port = 5501" "unix_socket_directories = '/home/learner/lab/tx'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && tail -4 pgd/postgresql.conf
port = 5501
unix_socket_directories = '/home/learner/lab/tx'
log_line_prefix = ''
autovacuum = off
```

```console runnable
$ cd /home/learner/lab/tx && pg_ctl -D pgd -l lab.log start > /dev/null && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/tx -p 5501 -q && break; sleep 1; done; pg_isready -h /home/learner/lab/tx -p 5501
/home/learner/lab/tx:5501 - accepting connections
```

Two extensions. `pageinspect` to read the tuple headers the clog answers about, and `pg_walinspect` to read the commit record itself. Both are in the `[[the-supplied-modules]]` module.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -q -c "create extension pageinspect" -c "create extension pg_walinspect" && $Q -tAc "select string_agg(extname, ' ' order by extname) as the_extensions from pg_extension where extname <> 'plpgsql'"
pageinspect pg_walinspect
```

## The counter and who gets an id

There is one counter per cluster, and `pg_current_xact_id` reads it and assigns the next value to the transaction calling it. On a cluster this young the number is small enough to read, which is the main reason this lesson runs in a cluster of its own. The type is `xid8`.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select pg_current_xact_id() as the_id_this_statement_got, pg_typeof(pg_current_xact_id()) as its_type"
 the_id_this_statement_got | its_type 
---------------------------+----------
                       754 | xid8
(1 row)
```

The important thing about the counter is who gets a value out of it. A transaction that only reads does not get an id at all, because an id exists so that other transactions can decide whether to believe your writes, and a transaction that writes nothing has nothing for them to disbelieve. The function that reads the id without assigning one returns null.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select pg_current_xact_id_if_assigned() is null as a_read_only_transaction_has_no_id"
 a_read_only_transaction_has_no_id 
-----------------------------------
 t
(1 row)
```

The same thing inside one transaction. The read gets no id, and the first statement that writes anything, in this case a `create table`, assigns one.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "begin" -c "select 1 as a_read" -c "select pg_current_xact_id_if_assigned() is null as still_no_id" -c "create table tx_t (id int, note text) with (autovacuum_enabled = false)" -c "select pg_current_xact_id_if_assigned() as the_write_assigned_one" -c "commit"
BEGIN
 a_read 
--------
      1
(1 row)

 still_no_id 
-------------
 t
(1 row)

CREATE TABLE
 the_write_assigned_one 
------------------------
                    755
(1 row)

COMMIT
```

One id per transaction, not one per statement. Two calls in the same transaction return the same number, which is what makes a transaction a unit at all: every row either of those statements wrote carries the same `xmin`, so every reader makes one decision about both of them.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "begin" -c "select pg_current_xact_id() as the_first_statement" -c "select pg_current_xact_id() as the_second_statement" -c "commit"
BEGIN
 the_first_statement 
---------------------
                 756
(1 row)

 the_second_statement 
----------------------
                  756
(1 row)

COMMIT
```

## Thirty two bits in the row and sixty four outside it

The counter in a tuple header is 32 bits, because a tuple header is 23 bytes and four of them are expensive. Thirty two bits is four billion ids, which a busy cluster uses in days, so the counter wraps, and the wraparound machinery in the `[[mvcc-and-vacuum]]` module exists for that reason. Every function that reports an id to you, though, reports a 64 bit value: the low 32 bits are the id a row would carry, and the high 32 bits are an epoch counting how many times the counter has wrapped. On this cluster the epoch is 0.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select pg_current_xact_id() as the_counter, pg_current_xact_id()::text::bigint / 4294967296 as the_epoch, pg_current_xact_id()::text::bigint % 4294967296 as the_low_thirty_two_bits, pg_current_xact_id()::xid as what_a_tuple_would_hold"
757|0|757|757
```

The two types side by side. `xid` is the four byte one in the tuple header, `xid8` is the eight byte one the functions return, and the catalogue reports both lengths.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select pg_column_size('1'::xid) as an_xid_is, pg_column_size('1'::xid8) as an_xid8_is, (select typlen from pg_type where typname = 'xid') as the_catalogue_says, (select typlen from pg_type where typname = 'xid8') as and_for_the_wide_one"
4|8|4|8
```

## The id in the row

Two inserts in two transactions, read back with the system columns the `[[the-catalogs]]` module introduced. Each row carries the id of the transaction that inserted it as `xmin`, a zero `xmax` because nothing has deleted it, a `cmin` of 0 because it was the first command of its transaction, and a `ctid` naming the page and the slot.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "insert into tx_t values (1, 'one')" -c "insert into tx_t values (2, 'two')" -c "select id, note, xmin, xmax, cmin, ctid from tx_t order by id"
INSERT 0 1
INSERT 0 1
 id | note | xmin | xmax | cmin | ctid  
----+------+------+------+------+-------
  1 | one  |  758 |    0 |    0 | (0,1)
  2 | two  |  759 |    0 |    0 | (0,2)
(2 rows)
```

The distance between the newest row and the counter. One transaction has happened since that insert, and it is the transaction doing the reading, which got an id because `pg_current_xact_id` assigned one.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select (select max(xmin::text::bigint) from tx_t) as the_newer_row, pg_current_xact_id()::text::bigint as the_counter_now, pg_current_xact_id()::text::bigint - (select max(xmin::text::bigint) from tx_t) as transactions_since"
759|760|1
```

The same number from the other side. Every relation records the id below which all of its rows are known to be frozen, as `relfrozenxid`, and `age` is the distance from that id to the current counter. A table created in this session has a young `relfrozenxid` and an age of a handful; the catalogue tables were created by `initdb` and theirs is older. That age is the number autovacuum watches, and the `[[mvcc-and-vacuum]]` module is what it does when it gets large.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select relname, relfrozenxid, age(relfrozenxid) as the_age from pg_class where relname in ('tx_t', 'pg_class', 'pg_type') order by 1"
 relname  | relfrozenxid | the_age 
----------+--------------+---------
 pg_class |          744 |      17
 pg_type  |          744 |      17
 tx_t     |          755 |       6
(3 rows)
```

## Four ids that are not transactions

Three values are reserved and never belong to a real transaction. Zero is the invalid id, which is what an `xmax` of 0 in the last reading means: not deleted, rather than deleted by transaction zero. One is the bootstrap id, which the rows `initdb` wrote carry. Two is the frozen id, which a vacuum writes in place of an old id to say that this row is visible to everybody and the clog no longer needs to be consulted about it. The first id a real transaction can get is 3.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select 0 as invalid, 1 as bootstrap, 2 as frozen, 3 as the_first_normal_id, '2'::xid::text = '2' as the_frozen_id_is_a_real_value"
0|1|2|3|t
```

## The commit log answers one question

`pg_xact_status` takes an `xid8` and returns one of four strings. It is the clog read out loud, and it is the whole of what the commit log knows. Both of our rows were inserted by transactions that committed.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select xmin, pg_xact_status(xmin::text::xid8) as what_the_commit_log_says from tx_t order by id"
 xmin | what_the_commit_log_says 
------+--------------------------
  758 | committed
  759 | committed
(2 rows)
```

A transaction asking about itself gets `in progress`, which is correct and worth thinking about: the clog is written at commit, so a transaction that has not finished has nothing recorded. That is also why the function is not a complete answer on its own; a reader that finds `in progress` has to go on to ask whether that transaction is in its own snapshot, which is the next lesson.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "begin" -c "insert into tx_t values (3, 'three')" -c "select pg_current_xact_id() as the_id_it_got" -c "select pg_xact_status(pg_current_xact_id()) as its_own_status" -c "rollback"
BEGIN
INSERT 0 1
 the_id_it_got 
---------------
           761
(1 row)

 its_own_status 
----------------
 in progress
(1 row)

ROLLBACK
```

The rollback left a row on the page. This is the first reading where the three structures line up. The page has three line pointers, because the aborted insert really did write its row before the rollback; the clog says the transaction that wrote the third one aborted; and the tuple header carries the answer as a hint bit, 256 for the two committed rows and 512 for the aborted one. A reader that finds 512 set does not consult the clog at all. The row is dead and only a vacuum will remove it, which is why a rolled back insert costs space until one runs.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select count(*) as rows_a_reader_sees from tx_t" && $Q -c "select lp, t_xmin, t_xmax, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed, t_infomask & 512 as xmin_invalid from heap_page_items(get_raw_page('tx_t', 0))"
2
 lp | t_xmin | t_xmax | the_commit_log | xmin_committed | xmin_invalid 
----+--------+--------+----------------+----------------+--------------
  1 |    758 |      0 | committed      |            256 |            0
  2 |    759 |      0 | committed      |            256 |            0
  3 |    761 |      0 | aborted        |              0 |          512
(3 rows)
```

## Two ids that are always committed, and one that is in the future

The bootstrap and frozen ids both report `committed`, which is how the rows `initdb` wrote and the rows a vacuum froze are visible without a clog lookup that would have to reach back past the oldest file the cluster still keeps.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select pg_xact_status('1'::xid8) as the_bootstrap_id, pg_xact_status('2'::xid8) as the_frozen_id"
 the_bootstrap_id | the_frozen_id 
------------------+---------------
 committed        | committed
(1 row)
```

An id past the counter is an error rather than a value, because the clog has no page for it yet and inventing an answer would be worse than refusing. The message names the id.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select pg_xact_status((pg_current_xact_id()::text::bigint + 1000)::text::xid8) as a_transaction_that_has_not_happened"
ERROR:  transaction ID 1762 is in the future
```

## The log on disk

The arithmetic is fixed by the format and worth doing once. Two bits a transaction, so four transactions a byte, so 32768 transactions in an 8192 byte page. A clog segment is 32 pages, which is 1048576 transactions in a file of 256 kB. The file names are hexadecimal, which is why the first one is `0000` rather than `0`.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select 2 as bits_a_transaction, 4 as transactions_a_byte, 8192 * 4 as transactions_a_page, 32 as pages_a_segment, 8192 * 4 * 32 as transactions_a_segment, pg_size_pretty((8192 * 32)::bigint) as a_segment_is"
2|4|32768|32|1048576|256 kB
```

A checkpoint and the first sixteen bytes of that file. The file is 8192 bytes, one page, and the bytes are readable once you know the layout: every pair of bits is one transaction, four to a byte, lowest id first. `0x40` is `01000000` in binary, which from the low end is transactions 0 and 1 and 2 with no bits set and transaction 3 committed. `0x55` is `01010101`, four committed transactions. Those are the transactions `initdb` ran.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -q -c "checkpoint" && ls -l pgd/pg_xact/0000 | awk '{print "the file is", $5, "bytes"}' && od -An -tx1 -N 16 pgd/pg_xact/0000
the file is 8192 bytes
 40 55 55 55 55 55 55 55 55 55 55 55 55 55 55 55
```

Finding one transaction in the file by hand. The byte is the id divided by four and the shift inside the byte is the remainder times two. Transaction 759 is in byte 189 at shift 6, and `od` prints that byte as a decimal number.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && X=$($Q -tAc "select max(xmin::text::bigint) from tx_t") && echo "the transaction is $X, its byte is $((X / 4)) and its shift is $(((X % 4) * 2))" && od -An -tu1 -j $((X / 4)) -N 1 pgd/pg_xact/0000
the transaction is 759, its byte is 189 and its shift is 6
  85
```

Decoding it. Shift the byte right by six and mask off two bits, and the answer is 1, which is committed, which is what `pg_xact_status` said. Nothing is hidden here: the function reads this byte.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && X=$($Q -tAc "select max(xmin::text::bigint) from tx_t") && S=$(((X % 4) * 2)) && B=$(od -An -tu1 -j $((X / 4)) -N 1 pgd/pg_xact/0000 | tr -d ' ') && $Q -tAc "select $B as the_byte, $B >> $S & 3 as the_two_bits_of_this_transaction, case $B >> $S & 3 when 0 then 'in progress' when 1 then 'committed' when 2 then 'aborted' when 3 then 'sub committed' end as what_they_mean"
85|1|committed
```

When the bits get to the file is a separate question from when they are true. The clog lives in a cache in shared memory and reaches the file at a checkpoint, so immediately after a rollback the byte on disk still has zeros where that transaction sits, and after one checkpoint it has 2. The function said `aborted` the whole time, because it reads the cache.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "begin" -c "insert into tx_t values (4, 'four')" -c "rollback" > /dev/null && Y=$($Q -tAc "select pg_current_xact_id()::text::bigint - 1") && S=$(((Y % 4) * 2)) && B1=$(od -An -tu1 -j $((Y / 4)) -N 1 pgd/pg_xact/0000 | tr -d ' ') && $Q -q -c "checkpoint" && B2=$(od -An -tu1 -j $((Y / 4)) -N 1 pgd/pg_xact/0000 | tr -d ' ') && $Q -tAc "select $Y as the_transaction, $B1 as the_byte_before_the_checkpoint, $B1 >> $S & 3 as the_bits_before, $B2 as the_byte_after_it, $B2 >> $S & 3 as the_bits_after, pg_xact_status('$Y'::xid8) as what_the_function_said_all_along"
763|41|0|169|2|aborted
```

## The settings and the cache

Six settings around the commit. `synchronous_commit` on is the default and means a commit waits for its record to reach the disk, which is the setting the `[[durability-and-recovery]]` module trades away. `commit_delay` and `commit_siblings` are a group commit knob that is off. `track_commit_timestamp` is off and we turn it on later in this lesson. `wal_level` is `replica`. `transaction_buffers` is the size of the clog cache in 8 kB blocks, 32 of them, which is 256 kB of shared memory holding the hottest clog pages.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select name, setting, unit from pg_settings where name in ('synchronous_commit', 'commit_delay', 'commit_siblings', 'track_commit_timestamp', 'wal_level', 'transaction_buffers') order by 1"
          name          | setting | unit 
------------------------+---------+------
 commit_delay           | 0       | 
 commit_siblings        | 5       | 
 synchronous_commit     | on      | 
 track_commit_timestamp | off     | 
 transaction_buffers    | 32      | 8kB
 wal_level              | replica | 
(6 rows)
```

That setting is one of seven of the same shape, and the list is a map of this part of the server. Each one sizes the cache for a numbered structure that is read and written by transaction id or by multixact id: the clog, the subtransaction parent map, the two multixact files, the commit timestamps, the serializable conflict tracking, and the `listen` and `notify` queue. Every structure the next four lessons of this module take apart has a line here.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select name, setting, unit from pg_settings where name like '%_buffers' and name not in ('shared_buffers', 'temp_buffers', 'wal_buffers') order by 1"
           name           | setting | unit 
--------------------------+---------+------
 commit_timestamp_buffers | 32      | 8kB
 multixact_member_buffers | 32      | 8kB
 multixact_offset_buffers | 16      | 8kB
 notify_buffers           | 16      | 8kB
 serializable_buffers     | 32      | 8kB
 subtransaction_buffers   | 32      | 8kB
 transaction_buffers      | 32      | 8kB
(7 rows)
```

The same seven as counters, plus a row for everything else. These are the simple least recently used caches the server calls SLRUs, and the view says how many blocks were zeroed when a new page was needed, how many reads were answered from the cache, how many had to come from the file, how many were written out, and how many flushes and truncations the structure has had. The `transaction` row answering 3909 hits with two reads is the shape you want: a clog lookup almost never touches the disk.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select name, blks_zeroed, blks_hit, blks_read, blks_written, flushes, truncates from pg_stat_slru order by name"
       name       | blks_zeroed | blks_hit | blks_read | blks_written | flushes | truncates 
------------------+-------------+----------+-----------+--------------+---------+-----------
 commit_timestamp |           0 |        0 |         0 |            0 |       6 |         0
 multixact_member |           1 |        0 |         0 |            1 |       6 |         0
 multixact_offset |           1 |        1 |         2 |            3 |       6 |         0
 notify           |           0 |        0 |         0 |            0 |       0 |         0
 other            |           0 |        0 |         0 |            0 |       0 |         0
 serializable     |           0 |        0 |         0 |            0 |       0 |         0
 subtransaction   |           5 |        0 |         0 |            3 |       6 |         6
 transaction      |           2 |     3909 |         2 |            5 |       6 |         0
(8 rows)
```

Eight caches, named.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select count(*) as caches_the_view_reports from pg_stat_slru" && $Q -tAc "select string_agg(name, ' ' order by name) as their_names from pg_stat_slru"
8
commit_timestamp multixact_member multixact_offset notify other serializable subtransaction transaction
```

## What a commit writes

One insert, measured in the log. Two records: the heap insert, which carries the new row, and the transaction commit, which is 34 bytes. That commit record is the durable fact. Once it is flushed the transaction has committed, whatever happens next, because a recovery replaying the log will find it and set the clog bits again. The clog write itself is not in this reading because it is not a logged change; it is derived from the commit record. The `[[durability-and-recovery]]` module is what that means for a crash, and the physical storage module read the same records from the other end.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && A=$($Q -tAc "select pg_current_wal_lsn()") && $Q -q -c "insert into tx_t values (5, 'five')" && B=$($Q -tAc "select pg_current_wal_lsn()") && $Q -c "select resource_manager, record_type, record_length from pg_get_wal_records_info('$A', '$B') where resource_manager in ('Heap', 'Transaction') order by resource_manager"
 resource_manager | record_type | record_length 
------------------+-------------+---------------
 Heap             | INSERT      |           282
 Transaction      | COMMIT      |            34
(2 rows)
```

## When it committed

The clog holds no timestamps, so this function fails by default and the hint says why.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select pg_xact_commit_timestamp(xmin) as when_it_committed from tx_t where id = 1"
ERROR:  could not get commit timestamp data
HINT:  Make sure the configuration parameter "track_commit_timestamp" is set.
```

Turning it on needs a restart, because the commit timestamp cache is sized and attached at startup.

```console runnable
$ cd /home/learner/lab/tx && printf '%s\n' "track_commit_timestamp = on" >> pgd/postgresql.conf && pg_ctl -D pgd -m fast restart -l lab.log > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/tx -p 5501 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres -tAc "show track_commit_timestamp"
on
```

Now a new commit has a timestamp and an old one does not, which is the practical shape of the setting: it starts recording at the restart and knows nothing about what came before. The cost is a second structure written on every commit, which is why it is off by default.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -q -c "insert into tx_t values (6, 'six')" && $Q -tAc "select pg_xact_commit_timestamp((select xmin from tx_t where id = 1)) is null as the_old_row_has_none, pg_xact_commit_timestamp((select xmin from tx_t where id = 6)) is not null as the_new_row_has_one, now() - pg_xact_commit_timestamp((select xmin from tx_t where id = 6)) < interval '1 minute' as and_it_is_recent"
t|t|t
```

The last commit in the cluster, which is our insert.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select xid, timestamp is not null as it_has_a_timestamp from pg_last_committed_xact()" && $Q -tAc "select (select xid::text::bigint from pg_last_committed_xact()) = (select xmin::text::bigint from tx_t where id = 6) as the_last_commit_is_our_insert"
 xid | it_has_a_timestamp 
-----+--------------------
 766 | t
(1 row)

t
```

And the cache it went to. `commit_timestamp` has a page now where it had nothing before.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select name, blks_zeroed, blks_hit, blks_read, blks_written from pg_stat_slru where name in ('commit_timestamp', 'transaction') order by name"
       name       | blks_zeroed | blks_hit | blks_read | blks_written 
------------------+-------------+----------+-----------+--------------
 commit_timestamp |           1 |        1 |         0 |            1
 transaction      |           2 |     3917 |         3 |            8
(2 rows)
```

## Virtual ids

A read only transaction has no transaction id, but it still has to be lockable, because a reader holding a snapshot is something a vacuum needs to know about. So every backend has a virtual id made of a backend number and a counter, and a transaction gets a real id only when it writes. The lock table shows both: a read holds an exclusive lock on its virtual id and nothing else, and after the insert there is a second row for the real id. The `[[locking]]` module is the rest of that table.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "begin" -c "select 1 as a_read" -c "select locktype, mode, virtualxid is not null as it_names_a_virtual_id, transactionid is not null as it_names_a_real_one from pg_locks where locktype in ('virtualxid', 'transactionid') and pid = pg_backend_pid()" -c "insert into tx_t values (8, 'eight')" -c "select locktype, mode, virtualxid is not null as it_names_a_virtual_id, transactionid is not null as it_names_a_real_one from pg_locks where locktype in ('virtualxid', 'transactionid') and pid = pg_backend_pid() order by locktype" -c "rollback"
BEGIN
 a_read 
--------
      1
(1 row)

  locktype  |     mode      | it_names_a_virtual_id | it_names_a_real_one 
------------+---------------+-----------------------+---------------------
 virtualxid | ExclusiveLock | t                     | f
(1 row)

INSERT 0 1
   locktype    |     mode      | it_names_a_virtual_id | it_names_a_real_one 
---------------+---------------+-----------------------+---------------------
 transactionid | ExclusiveLock | f                     | t
 virtualxid    | ExclusiveLock | t                     | f
(2 rows)

ROLLBACK
```

## A crash in the middle of a transaction

The rest of the lesson is one experiment. A transaction inserts a row and holds its transaction open, something else commits, the server is killed with the mode that skips the shutdown entirely, and then we account for every id.

First the open transaction, started in a background session so that it is still there when the server dies. The view that reports it is `pg_stat_activity`, whose `backend_xid` column is exactly the id this lesson has been reading out of rows, assigned when the insert wrote and null for a session that has only read.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && (psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres -c "begin" -c "insert into tx_t values (7, 'seven')" -c "select pg_sleep(40)" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done; X=$($Q -tAc "select backend_xid::text::bigint from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()") && echo "the open transaction is $X" && $Q -c "select backend_xid, state, xact_start is not null as it_has_a_start_time, query like '%pg_sleep%' as it_is_sitting_in_a_sleep from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()"
the open transaction is 768
 backend_xid | state  | it_has_a_start_time | it_is_sitting_in_a_sleep 
-------------+--------+---------------------+--------------------------
         768 | active | t                   | t
(1 row)
```

Then the flush. A commit flushes the log up to its own record, and the log is one stream for the whole cluster, so a commit by anybody makes every earlier record durable, including the insert of a transaction that has not committed. Four rows are visible before that commit and five after it, and the open transaction's row is not one of them.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select count(*) as rows_a_reader_sees from tx_t" && $Q -q -c "insert into tx_t values (9, 'nine')" && $Q -tAc "select pg_current_wal_flush_lsn() = pg_current_wal_lsn() as the_log_is_flushed_to_the_last_byte_written, (select count(*) from tx_t) as rows_a_reader_sees_now"
4
t|5
```

The kill and the restart. The counter is 770 before the crash and 770 after it, because everything that had been written had also been flushed, and five rows are visible, exactly as before. The server came back where it left off.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as the_next_id_before_the_crash" && pg_ctl -D pgd -m immediate stop > /dev/null 2>&1 && echo "the server was killed" && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/tx -p 5501 -q && break; sleep 1; done; $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as the_next_id_now, (select count(*) from tx_t) as rows_after_the_crash"
770
the server was killed
770|5
```

And the transaction that was open is recorded as aborted. Nothing in that session wrote it; the recovery did. The last thing a recovery does before accepting connections is mark every transaction that was in flight at the crash as aborted, because none of them can ever commit now. The rollback in the lock reading just above is aborted too, by the ordinary route, and the two are indistinguishable afterwards, which is the point of there being only four states: nothing is ever half committed.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select pg_xact_status('$X'::xid8) as the_transaction_that_was_open, pg_xact_status('$((X - 1))'::xid8) as the_rollback_just_before_it"
 the_transaction_that_was_open | the_rollback_just_before_it 
-------------------------------+-----------------------------
 aborted                       | aborted
(1 row)
```

The recovery itself, from the log. The server noticed it had not been shut down properly, replayed from the last checkpoint, and reached the end.

```console runnable
$ cd /home/learner/lab/tx && grep -E "database system was (interrupted|not properly)|redo starts|redo done|database system is ready" lab.log | tail -4
LOG:  database system was not properly shut down; automatic recovery in progress
LOG:  redo starts at 0/1814E98
LOG:  redo done at 0/18196B0 system usage: CPU: user: 0.00 s, system: 0.00 s, elapsed: 0.00 s
LOG:  database system is ready to accept connections
```

The page is the whole lesson in one reading. Nine line pointers for the nine transactions that wrote a row here, four of them aborted and five committed, every one of them answered by the clog and hinted in the header. The row from the crashed transaction is on the page and stays there until a vacuum runs, which is worth remembering for a long insert that gets interrupted: the rows are already written, and clearing them up is a vacuum's job rather than the rollback's.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -c "select lp, t_xmin, t_xmax, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed, t_infomask & 512 as xmin_invalid from heap_page_items(get_raw_page('tx_t', 0)) order by lp"
 lp | t_xmin | t_xmax | the_commit_log | xmin_committed | xmin_invalid 
----+--------+--------+----------------+----------------+--------------
  1 |    758 |      0 | committed      |            256 |            0
  2 |    759 |      0 | committed      |            256 |            0
  3 |    761 |      0 | aborted        |              0 |          512
  4 |    763 |      0 | aborted        |              0 |          512
  5 |    765 |      0 | committed      |            256 |            0
  6 |    766 |      0 | committed      |            256 |            0
  7 |    767 |      0 | aborted        |              0 |          512
  8 |    768 |      0 | aborted        |              0 |          512
  9 |    769 |      0 | committed      |            256 |            0
(9 rows)
```

## What a vacuum does with the ids

One vacuum, and the four dead line pointers become empty slots with a zero offset and a zero length. The clog answered for those rows one last time to prove they were dead, and now nothing refers to those four transaction ids.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -q -c "vacuum tx_t" && $Q -c "select lp, lp_off, lp_flags, lp_len, t_xmin from heap_page_items(get_raw_page('tx_t', 0)) order by lp"
 lp | lp_off | lp_flags | lp_len | t_xmin 
----+--------+----------+--------+--------
  1 |   8160 |        1 |     32 |    758
  2 |   8128 |        1 |     32 |    759
  3 |      0 |        0 |      0 |       
  4 |      0 |        0 |      0 |       
  5 |   8088 |        1 |     33 |    765
  6 |   8056 |        1 |     32 |    766
  7 |      0 |        0 |      0 |       
  8 |      0 |        0 |      0 |       
  9 |   8016 |        1 |     33 |    769
(9 rows)
```

And the table's frozen horizon is the oldest id still in a live row. That is the number the whole wraparound mechanism is built around, and when it gets far enough behind the counter, a vacuum rewrites those ids as frozen so the clog pages holding them can be deleted. The `[[mvcc-and-vacuum]]` module is that process in full.

```console runnable
$ cd /home/learner/lab/tx && Q="psql -w -X -h /home/learner/lab/tx -p 5501 -d postgres" && $Q -tAc "select relfrozenxid, age(relfrozenxid) as the_age_after_the_vacuum, (select count(*) from tx_t) as rows_left from pg_class where relname = 'tx_t'"
758|12|5
```

## MySQL

The same question has a different answer in that engine, and the difference starts with where old versions of a row live. This server keeps them in the heap and asks the clog whether each one is visible. InnoDB overwrites the row in place and writes the old version into an undo log, so a reader that needs an older version reconstructs it by applying undo records backwards. There is still a transaction id on every record, but there is no two bit per transaction file to consult, because a record that is in the clustered index is the current one by construction.

```console runnable
$ mysql learner -e "drop table if exists tx_m" && mysql learner -e "create table tx_m (id int primary key, note varchar(20)) engine = innodb" && mysql learner -e "insert into tx_m values (1, 'one'), (2, 'two')" && mysql learner -N -e "select @@autocommit, @@transaction_isolation, @@innodb_undo_tablespaces, @@innodb_max_undo_log_size"
1	REPEATABLE-READ	2	1073741824
```

An open transaction, read from the one view that reports them. There is an id, a state, a start time, an isolation level, and a count of rows modified. The id is masked here because it moves on every run, which is itself the point: that number is a server lifetime counter and there is no file you can read it out of.

```console runnable
$ (mysql learner -e "start transaction; update tx_m set note = 'held' where id = 1; select sleep(9); commit" > /dev/null 2>&1 &) ; for I in 1 2 3 4 5 6 7 8 9; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx")" -gt 0 ] && break; sleep 1; done; mysql learner -e "select trx_id > 0 as it_has_an_id, length(trx_id) > 0 as and_it_is_a_number, trx_state, trx_started is not null as it_has_a_start_time, trx_isolation_level, trx_rows_modified from information_schema.innodb_trx"
it_has_an_id	and_it_is_a_number	trx_state	it_has_a_start_time	trx_isolation_level	trx_rows_modified
1	1	RUNNING	1	REPEATABLE READ	1
```

The `TRANSACTIONS` section of the engine status is the nearest thing to this lesson's clog reading, and it reports the counter, how far purge has got, and the length of the history list, which is how many old versions are still needed. The digits are masked because every one of them moves.

```console runnable
$ mysql learner -e "show engine innodb status\G" | grep -A 6 "^TRANSACTIONS$" | sed -E "s/[0-9]{3,}/NNNNN/g"
TRANSACTIONS
------------
Trx id counter NNNNN
Purge done for trx's n:o < NNNNN undo n:o < 0 state: running but idle
History list length 2
LIST OF TRANSACTIONS FOR EACH SESSION:
---TRANSACTION NNNNN, not started
```

What is not there is a way to ask whether transaction N committed. Nine tables anywhere in the server have a name mentioning transactions and every one of them is in the performance schema, recording events rather than outcomes.

```console runnable
$ mysql learner -N -e "select count(*) as tables_anywhere_named_after_a_transaction from information_schema.tables where table_name like '%trx%' or table_name like '%transaction%'" && mysql learner -N -e "select table_schema, table_name from information_schema.tables where table_name like '%trx%' or table_name like '%transaction%' order by table_schema, table_name"
9
performance_schema	binary_log_transaction_compression_stats
performance_schema	events_transactions_current
performance_schema	events_transactions_history
performance_schema	events_transactions_history_long
performance_schema	events_transactions_summary_by_account_by_event_name
performance_schema	events_transactions_summary_by_host_by_event_name
performance_schema	events_transactions_summary_by_thread_by_event_name
performance_schema	events_transactions_summary_by_user_by_event_name
performance_schema	events_transactions_summary_global_by_event_name
```

The undo log itself is two tablespaces, and there is no function that reads it.

```console runnable
$ mysql learner -N -e "select count(*) as undo_tablespaces from information_schema.innodb_tablespaces where name like '%undo%'" && mysql learner -N -e "select name from information_schema.innodb_tablespaces where name like '%undo%' order by name" && mysql learner -N -e "select count(*) as a_function_that_asks_whether_a_transaction_committed from information_schema.routines where routine_name like '%xact%' or routine_name like '%commit%'"
2
innodb_undo_001
innodb_undo_002
0
```

The transaction finishes, the update it was holding is visible, and the table goes away.

```console runnable
$ for I in 1 2 3 4 5 6 7 8 9 10 11 12; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx")" -eq 0 ] && break; sleep 1; done; mysql learner -N -e "select note from tx_m where id = 1" && mysql learner -e "drop table tx_m" && mysql learner -N -e "select count(*) as tables_of_mine_left from information_schema.tables where table_schema = 'learner' and table_name like 'tx_%'"
held
0
```

## SQLite

One file and one writer, so there is no transaction id at all: a reader either sees the file as it was before a write or as it is after, and no row needs to carry who wrote it. The journal mode here is `delete`, which copies the old contents of changed pages into a side file and deletes it at commit, and `data_version` is a counter a connection can read to find out whether anybody else has written.

```console runnable
$ cd /home/learner/lab/tx && rm -f s.db && stdbuf -oL sqlite3 s.db "create table s (id integer primary key, note text)" "insert into s values (1, 'one'), (2, 'two')" "select count(*) as rows_in_it from s" "pragma journal_mode" "pragma data_version" && ls -1 s.db*
2
delete
1
s.db
```

And there are no hidden columns to find. The table has the two columns it was declared with and nothing else, where the same table in this server carries six system columns and in InnoDB carries three.

```console runnable
$ cd /home/learner/lab/tx && stdbuf -oL sqlite3 s.db "select name, type, pk, hidden from pragma_table_xinfo('s')" && stdbuf -oL sqlite3 s.db "select count(*) as columns_that_are_hidden from pragma_table_xinfo('s') where hidden <> 0"
id|INTEGER|1|0
note|TEXT|0|0
0
```

The side file during a transaction. One connection, a `begin`, an insert, and a listing in the middle shows the journal, which disappears at the commit. That file is the old pages, which is the opposite of the write ahead log this module read: a rollback copies them back, and a commit throws them away.

```console runnable
$ cd /home/learner/lab/tx && stdbuf -oL sqlite3 s.db "begin" "insert into s values (3, 'three')" ".shell ls -1 s.db*" "commit" ".shell ls -1 s.db*"
s.db
s.db-journal
s.db
```

Two counters instead of a commit log. The file change counter in the header moves on every commit in this mode, and `data_version` is what a long lived reader watches to find out its cache is stale.

```console runnable
$ cd /home/learner/lab/tx && od -An -tx1 -j 24 -N 4 s.db && stdbuf -oL sqlite3 s.db "insert into s values (4, 'four')" && od -An -tx1 -j 24 -N 4 s.db && stdbuf -oL sqlite3 s.db "pragma data_version" "pragma integrity_check"
 00 00 00 03
 00 00 00 04
1
ok
```

## Clearing up

The cluster is stopped, the folder is gone, and the node is back to the nine processes the course cluster started with.

```console runnable
$ cd /home/learner/lab/tx && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf /home/learner/lab/tx && echo "the cluster is gone and so is the folder" && pgrep -c -x postgres
the cluster is gone and so is the folder
9
[exit 0]
```

```quiz
id: q-tx-who-gets-an-id
question: "A transaction runs three selects and nothing else, then commits. What id did it get?"
options:
  - text: "None, because a transaction that writes nothing has nothing other transactions need to decide about"
    correct: true
    explain: "pg_current_xact_id_if_assigned returned null for a read only transaction in the lesson, and the first write in the next reading assigned one. An id exists so that readers can judge your writes."
  - text: "One id, assigned when the transaction began"
    why: "BEGIN assigns nothing. In the lesson a BEGIN followed by a select still reported no id, and the id appeared at the create table."
  - text: "Three ids, one per statement"
    why: "An id belongs to a transaction, not a statement. Two calls to pg_current_xact_id in one transaction returned the same number."
  - text: "The frozen id 2, which is what read only work uses"
    why: "The frozen id is written into rows by a vacuum to mean visible to everybody. It is never assigned to a transaction."
```

```quiz
id: q-tx-two-types
question: "Why does a tuple header carry a four byte id while every function reports an eight byte one?"
options:
  - text: "The header is 23 bytes and the extra four would be paid on every row, so the row keeps 32 bits and the eight byte form adds an epoch for the functions"
    correct: true
    explain: "The lesson read 4 and 8 from pg_column_size and from pg_type. The high 32 bits of an xid8 count how many times the 32 bit counter has wrapped, which was 0 on this young cluster."
  - text: "The functions return a different kind of id that has nothing to do with the one in the row"
    why: "The low 32 bits of the xid8 are exactly the value a row carries. Casting pg_current_xact_id to xid in the lesson gave the same number."
  - text: "The eight byte form is a newer type and the row will use it in a later release"
    why: "The width of the header field is why wraparound exists, and changing it would change the on disk format of every table. Nothing in the lesson suggests it is going away."
  - text: "Rows store the id compressed and the functions decompress it"
    why: "There is no compression here. One field is 32 bits wide and the other is 64 bits wide, and the catalogue reports both lengths."
```

```quiz
id: q-tx-clog-contents
question: "What does the commit log store for one transaction?"
options:
  - text: "Two bits: in progress, committed, aborted, or sub committed"
    correct: true
    explain: "Two bits a transaction, four to a byte, 32768 to a page. The lesson decoded one transaction's bits out of byte 189 of pg_xact/0000 and got the same answer pg_xact_status gave."
  - text: "The transaction id, its start time and its commit time"
    why: "Commit timestamps are a separate structure that is off by default. Turning track_commit_timestamp on in the lesson needed a restart and created a page in a different cache."
  - text: "A row per statement the transaction ran"
    why: "Nothing about statements reaches the clog. The commit record in the write ahead log is 34 bytes however much the transaction wrote."
  - text: "The pages the transaction modified, so recovery knows what to replay"
    why: "That is the write ahead log, which the physical storage module read. The clog is the outcome, not the changes."
```

```quiz
id: q-tx-aborted-row
question: "An insert is rolled back. What is on the page afterwards?"
options:
  - text: "The row, with a line pointer, an xmin whose clog entry says aborted, and the invalid hint bit set in its header"
    correct: true
    explain: "The lesson read three line pointers after one rollback: two with infomask 256 and one with 512. A rollback writes nothing to the page, so the row stays until a vacuum removes it."
  - text: "Nothing, because the rollback removed the row"
    why: "A rollback does not revisit the pages the transaction touched. That is what makes it cheap, and it is why a rolled back bulk insert costs space until a vacuum runs."
  - text: "The row with its xmax set to the rolling back transaction"
    why: "xmax records a delete. The row was never deleted; the transaction that created it aborted, which is recorded in the clog and hinted in the header."
  - text: "An empty line pointer with a zero offset"
    why: "That is what the slot looks like after a vacuum. The lesson showed both states, the dead row first and the empty slot after the vacuum."
```

```quiz
id: q-tx-hint-bits
question: "Why does the server write a hint bit into a tuple header after reading the clog?"
options:
  - text: "So the next reader of that row does not have to look the transaction up again"
    correct: true
    explain: "A header with 256 set means xmin committed and the clog is not consulted. It is the reason a clog lookup almost never reaches the disk, which the SLRU view showed as 3909 hits against two reads."
  - text: "Because the clog pages are deleted after a checkpoint and the answer would be lost"
    why: "Clog pages are removed only when a vacuum has frozen every id they cover. A checkpoint writes them out rather than deleting them."
  - text: "To record the time the row became visible"
    why: "No timestamp is involved. The hint is one bit saying the transaction in xmin committed, and a second bit for aborted."
  - text: "Because the clog cannot answer for a transaction older than the current page"
    why: "It can, as long as the page still exists. The two reserved ids 1 and 2 are the case where no lookup happens at all, and both report committed."
```

```quiz
id: q-tx-byte-and-shift
question: "Transaction 759 is recorded in which byte of pg_xact/0000, and where in that byte?"
options:
  - text: "Byte 189, shifted left by six bits, because four transactions share a byte"
    correct: true
    explain: "759 divided by 4 is 189 and the remainder 3 times 2 is 6. The lesson read byte 189 as 85, shifted it right by six, masked two bits and got 1, which is committed."
  - text: "Byte 759, one byte per transaction"
    why: "A byte holds four transactions, which is why a page of 8192 bytes covers 32768 of them and a 256 kB segment covers 1048576."
  - text: "Byte 95, because eight transactions share a byte"
    why: "Eight would need one bit each, and one bit cannot hold four states. The four states are why the entry is two bits."
  - text: "It is not in a file at all until the transaction is frozen"
    why: "It is in the cache immediately and in the file at the next checkpoint. The lesson watched a byte change from 41 to 169 across one checkpoint."
```

```quiz
id: q-tx-commit-record
question: "What makes a transaction committed, in the sense that a crash cannot undo it?"
options:
  - text: "Its commit record reaching the disk, after which a recovery can set the clog bits again"
    correct: true
    explain: "The commit record in the lesson was 34 bytes whatever the transaction wrote. The clog bits are derived from it, which is why they are not themselves logged."
  - text: "The two clog bits being written to pg_xact"
    why: "Those bits are in shared memory until a checkpoint, and a crash before that checkpoint loses them. The recovery rebuilds them from the commit record."
  - text: "The rows it wrote reaching their pages on disk"
    why: "Those pages may not be written for minutes. The whole point of the write ahead log is that the commit does not wait for them."
  - text: "The hint bits being set in the rows it wrote"
    why: "Hint bits are a cache of the clog answer, written by whichever reader asks first. They are not durable in themselves and a crash can lose them."
```

```quiz
id: q-tx-crash-id
question: "A transaction has inserted a row and not committed when the server is killed with the immediate mode. After recovery, what does the commit log say about it?"
options:
  - text: "Aborted, because a recovery marks every transaction that was in flight as aborted before it accepts connections"
    correct: true
    explain: "The lesson read aborted for the crashed transaction and aborted for an ordinary rollback in the same row. Afterwards the two are indistinguishable, which is what having four states rather than five means."
  - text: "In progress, because the transaction never finished"
    why: "That is what the function says about a live transaction asking about itself. After the restart there is no such transaction, and leaving the entry at in progress would stall every reader of its rows."
  - text: "Nothing, because the id is in the future after the counter came back"
    why: "The counter was 770 before the crash and 770 after it, because everything written had also been flushed. An id in the future is what you get for an id past the counter, which this is not."
  - text: "Committed, because its insert record reached the disk"
    why: "The insert record did reach the disk, which is why the row is on the page. A commit is a separate record, and that one was never written."
```

```quiz
id: q-tx-engines
question: "Where do the other two engines keep the answer to whether a row is visible?"
options:
  - text: "InnoDB overwrites the row and keeps old versions in an undo log, and SQLite has one writer so a row needs no id at all"
    correct: true
    explain: "The lesson found no table anywhere in MySQL that answers whether transaction N committed, two undo tablespaces, and a SQLite table with no hidden columns beside the two it declared."
  - text: "Both keep a two bit per transaction file like this one, under a different name"
    why: "Nine MySQL tables mention transactions and all nine are performance schema event tables. SQLite has no transaction ids to record."
  - text: "InnoDB keeps old versions in the page like this server, and SQLite uses a commit log in its header"
    why: "InnoDB updates in place and puts the old version in undo, which is why its history list length is the number to watch. SQLite's header counters say that something changed, not who changed it."
  - text: "Both ask the client, which holds the snapshot"
    why: "No engine trusts a client with visibility. In each of the three the decision is made in the server from state the server keeps."
```

## What to remember

A transaction id is a 32 bit number in the tuple header and a 64 bit number everywhere else, the extra bits being an epoch that counts wraparounds.

A transaction gets an id the first time it writes. A read only transaction has a virtual id and no real one.

Zero is invalid, one is the bootstrap id, two is the frozen id, and the first id a real transaction can get is three.

The commit log stores two bits per transaction: in progress, committed, aborted, or sub committed. Four transactions a byte, 32768 a page, 1048576 in a segment of 256 kB.

Find a transaction in the file by dividing its id by four for the byte and doubling the remainder for the shift.

The bits live in a shared memory cache and reach the file at a checkpoint. `pg_xact_status` reads the cache, so the file can be behind and the answer still correct.

A commit is one 34 byte record in the write ahead log, whatever the transaction wrote. Once that record is flushed the transaction has committed, and the clog bits can be rebuilt from it.

A reader that consults the clog writes the answer back into the tuple header as a hint bit, which is why clog lookups almost never read the disk.

A rolled back insert leaves its row on the page with the invalid hint bit set. Only a vacuum removes it.

Commit timestamps are a separate structure, off by default, needing a restart, and knowing nothing about commits that happened before it was turned on.

A transaction that was in flight when the server died is marked aborted by the recovery, and the rows it wrote stay on the page until a vacuum runs.

InnoDB keeps old row versions in an undo log and has no equivalent file to ask. SQLite has one writer and no transaction ids at all.

## Practical tasks

```task
id: p-tx-counter
title: "The counter and the ids in your rows"
folder: /home/learner/lab/tx-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tx-t1
  cd /home/learner/lab/tx-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f counter.txt rows.txt status.txt page.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5502 with autovacuum off, and write counter.txt with the port and the counter and its type, the two id types with their sizes and the lengths the catalogue reports, whether a read only transaction has an id, the epoch with two booleans about the low half and the two types, one transaction reporting whether it has an id before and after its first write, how many distinct ids two statements of one transaction report, and the four reserved values with what the commit log says about one and two.
  2. Create a table and insert two rows in two transactions, then write rows.txt with every row and its xmin and xmax and cmin and ctid, the distinct inserting transactions with the rows nothing has deleted and the rows written by a first command, the transactions since the newer row, and the frozen horizon and age of your table beside pg_class.
  3. Write status.txt with the commit log answer for both rows, a transaction asking about itself inside a rolled back insert, the rows a reader sees afterwards, the bootstrap and frozen ids, and what the function says about an id a thousand past the counter.
  4. Write page.txt with every line pointer and its xmin and the commit log answer and both hint bits, the counts of committed and aborted rows on the page, the same line pointers after one vacuum, and the frozen horizon with the rows left.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the settings to pgd/postgresql.conf'
  - 'pg_xact_status takes an xid8, so a row id needs xmin::text::xid8 to get there'
  - 'max(xid) does not exist, so cast to text and then to bigint before any arithmetic'
  - 'create extension pageinspect and read heap_page_items(get_raw_page(your_table, 0))'
solution: |
  cd /home/learner/lab/tx-t1
  W=/home/learner/lab/tx-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5502" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5502 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5502 -d postgres"
  $Q -tAc "select current_setting('port') as the_port, pg_current_xact_id() as the_counter, pg_typeof(pg_current_xact_id()) as its_type" > counter.txt
  $Q -tAc "select pg_column_size('1'::xid) as an_xid_is, pg_column_size('1'::xid8) as an_xid8_is, (select typlen from pg_type where typname = 'xid') as the_catalogue_says, (select typlen from pg_type where typname = 'xid8') as and_for_the_wide_one" >> counter.txt
  $Q -tAc "select pg_current_xact_id_if_assigned() is null as a_read_only_transaction_has_no_id" >> counter.txt
  $Q -tAc "select pg_current_xact_id()::text::bigint / 4294967296 as the_epoch, pg_current_xact_id()::text::bigint % 4294967296 > 0 as the_low_half_is_the_whole_number, pg_current_xact_id()::xid::text = pg_current_xact_id()::text as the_two_types_agree_here" >> counter.txt
  $Q -tA -c "begin" -c "select 'before the write' as w, pg_current_xact_id_if_assigned() is null as it_has_no_id" -c "create table t1_t (id int, note text) with (autovacuum_enabled = false)" -c "select 'after the write' as w, pg_current_xact_id_if_assigned() is not null as it_has_one" -c "commit" | grep "the write" >> counter.txt
  echo "two statements in one transaction report $($Q -tAc "begin; select pg_current_xact_id(); select pg_current_xact_id(); commit" | grep -E '^[0-9]+$' | sort -u | wc -l) distinct id" >> counter.txt
  $Q -tAc "select 0 as invalid, 1 as bootstrap, 2 as frozen, 3 as the_first_normal_id, pg_xact_status('1'::xid8) as what_one_says, pg_xact_status('2'::xid8) as and_two" >> counter.txt
  $Q -q -c "insert into t1_t values (1, 'one')" > /dev/null 2>&1
  $Q -q -c "insert into t1_t values (2, 'two')" > /dev/null 2>&1
  $Q -tAc "select id, note, xmin, xmax, cmin, ctid from t1_t order by id" > rows.txt
  $Q -tAc "select count(distinct xmin::text) as distinct_inserting_transactions, count(*) filter (where xmax::text = '0') as rows_nothing_has_deleted, count(*) filter (where cmin::text = '0') as rows_written_by_a_first_command from t1_t" >> rows.txt
  $Q -tAc "select pg_current_xact_id()::text::bigint - (select max(xmin::text::bigint) from t1_t) as transactions_since_the_newer_row" >> rows.txt
  $Q -tAc "select relname, relfrozenxid, age(relfrozenxid) as the_age from pg_class where relname in ('t1_t', 'pg_class') order by 1" >> rows.txt
  $Q -tAc "select xmin, pg_xact_status(xmin::text::xid8) as what_the_commit_log_says from t1_t order by id" > status.txt
  $Q -tA -c "begin" -c "insert into t1_t values (3, 'three')" -c "select pg_xact_status(pg_current_xact_id()) as its_own_status" -c "rollback" | grep "progress" >> status.txt
  $Q -tAc "select count(*) as rows_a_reader_sees from t1_t" >> status.txt
  $Q -tAc "select pg_xact_status('1'::xid8) as the_bootstrap_id, pg_xact_status('2'::xid8) as the_frozen_id" >> status.txt
  $Q -c "select pg_xact_status((pg_current_xact_id()::text::bigint + 1000)::text::xid8) as a_transaction_that_has_not_happened" >> status.txt 2>&1
  $Q -q -c "create extension pageinspect" > /dev/null 2>&1
  $Q -tAc "select lp, t_xmin, t_xmax, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed, t_infomask & 512 as xmin_invalid from heap_page_items(get_raw_page('t1_t', 0)) order by lp" > page.txt
  $Q -tAc "select count(*) as line_pointers, count(*) filter (where t_infomask & 512 = 512) as from_a_transaction_that_aborted, count(*) filter (where t_infomask & 256 = 256) as from_transactions_that_committed from heap_page_items(get_raw_page('t1_t', 0))" >> page.txt
  $Q -q -c "vacuum t1_t" > /dev/null 2>&1
  $Q -tAc "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('t1_t', 0)) order by lp" >> page.txt
  $Q -tAc "select relfrozenxid, age(relfrozenxid) as the_age, (select count(*) from t1_t) as rows_left from pg_class where relname = 't1_t'" >> page.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "counter.txt has the counter and who gets an id"
    run: cd /home/learner/lab/tx-t1 && test -s counter.txt && cat counter.txt
    expect: |
      5502|752|xid8
      4|8|4|8
      t
      0|t|t
      before the write|t
      after the write|t
      two statements in one transaction report 1 distinct id
      0|1|2|3|committed|committed
  - name: "rows.txt has the ids in the rows and the frozen horizon"
    run: cd /home/learner/lab/tx-t1 && test -s rows.txt && cat rows.txt
    expect: |
      1|one|756|0|0|(0,1)
      2|two|757|0|0|(0,2)
      2|2|2
      1
      pg_class|744|15
      t1_t|754|5
  - name: "status.txt has the commit log answers and the future id"
    run: cd /home/learner/lab/tx-t1 && test -s status.txt && cat status.txt
    expect: |
      756|committed
      757|committed
      in progress
      2
      committed|committed
      ERROR:  transaction ID 1760 is in the future
  - name: "page.txt has the hint bits and the vacuum"
    run: cd /home/learner/lab/tx-t1 && test -s page.txt && cat page.txt
    expect: |
      1|756|0|committed|256|0
      2|757|0|committed|256|0
      3|759|0|aborted|0|512
      3|1|2
      1|8160|1|32
      2|8128|1|32
      756|6|2
```
```task
id: p-tx-clog
title: "The commit log on disk, byte by byte"
folder: /home/learner/lab/tx-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tx-t2
  cd /home/learner/lab/tx-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f clog.txt bytes.txt cache.txt stamps.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5503 with pg_walinspect, and write clog.txt with the port and the arithmetic of the commit log as bits a transaction and transactions a byte and a page and pages a segment and transactions a segment and what a segment is in units, the file pg_xact holds with its size, the size again after a checkpoint, the first sixteen bytes of it, and two of those bytes decoded as a number and a pair of bits.
  2. Insert two rows, then write bytes.txt with the newer transaction and its byte and its shift, that byte read out of the file, the byte with its two bits and what they mean beside what the function says, and then a rolled back insert with its byte before a checkpoint and the bits before and the byte after and the bits after and what the function said all along.
  3. Write cache.txt with six settings around the commit, the count and the names of every setting of the same shape, the count and the names of the caches the statistics view reports, and three booleans about the commit log cache.
  4. Write stamps.txt with the timestamp setting before a restart, the error the timestamp function gives, the setting after a restart with it on, three booleans about an old row and a new one, two booleans about the last committed transaction, two booleans about the timestamp cache, and the two records one insert wrote.
hints:
  - 'the byte of a transaction is its id divided by four and the shift is the remainder times two'
  - 'od -An -tu1 -j <byte> -N 1 pgd/pg_xact/0000 prints one byte as a decimal number, and tr -d removes the padding'
  - 'track_commit_timestamp needs a restart, so append it to postgresql.conf and use pg_ctl restart'
  - 'filter pg_get_wal_records_info to resource_manager in (Heap, Transaction) so nothing else crowds the reading'
solution: |
  cd /home/learner/lab/tx-t2
  W=/home/learner/lab/tx-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5503" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5503 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5503 -d postgres"
  $Q -q -c "create extension pg_walinspect" > /dev/null 2>&1
  $Q -tAc "select current_setting('port') as the_port, 2 as bits_a_transaction, 4 as transactions_a_byte, 8192 * 4 as transactions_a_page, 32 as pages_a_segment, 8192 * 4 * 32 as transactions_a_segment, pg_size_pretty((8192 * 32)::bigint) as a_segment_is" > clog.txt
  echo "pg_xact holds $(ls -1 pgd/pg_xact) of $(ls -l pgd/pg_xact/0000 | awk '{print $5}') bytes" >> clog.txt
  $Q -q -c "create table t2_t (id int, note text) with (autovacuum_enabled = false)" -c "insert into t2_t values (1, 'one')" > /dev/null 2>&1
  $Q -q -c "insert into t2_t values (2, 'two')" > /dev/null 2>&1
  $Q -q -c "checkpoint" > /dev/null 2>&1
  echo "after a checkpoint it is $(ls -l pgd/pg_xact/0000 | awk '{print $5}') bytes" >> clog.txt
  od -An -tx1 -N 16 pgd/pg_xact/0000 >> clog.txt
  $Q -tAc "select x'40'::int as the_first_byte, (x'40'::int >> 6) & 3 as the_bits_of_transaction_three, x'55'::int as the_second_byte, (x'55'::int >> 0) & 3 as the_lowest_pair_of_that_one" >> clog.txt
  X=$($Q -tAc "select max(xmin::text::bigint) from t2_t")
  $Q -tAc "select $X as the_transaction, $X / 4 as its_byte, ($X % 4) * 2 as its_shift" > bytes.txt
  od -An -tu1 -j $((X / 4)) -N 1 pgd/pg_xact/0000 >> bytes.txt
  B=$(od -An -tu1 -j $((X / 4)) -N 1 pgd/pg_xact/0000 | tr -d ' ')
  S=$(((X % 4) * 2))
  $Q -tAc "select $B as the_byte, ($B >> $S) & 3 as the_two_bits, case ($B >> $S) & 3 when 0 then 'in progress' when 1 then 'committed' when 2 then 'aborted' when 3 then 'sub committed' end as what_they_mean, pg_xact_status('$X'::xid8) as what_the_function_says" >> bytes.txt
  $Q -tA -c "begin" -c "insert into t2_t values (3, 'three')" -c "rollback" > /dev/null 2>&1
  Y=$($Q -tAc "select pg_current_xact_id()::text::bigint - 1")
  S2=$(((Y % 4) * 2))
  B1=$(od -An -tu1 -j $((Y / 4)) -N 1 pgd/pg_xact/0000 | tr -d ' ')
  $Q -q -c "checkpoint" > /dev/null 2>&1
  B2=$(od -An -tu1 -j $((Y / 4)) -N 1 pgd/pg_xact/0000 | tr -d ' ')
  $Q -tAc "select $Y as the_rolled_back_transaction, $B1 as the_byte_before_the_checkpoint, ($B1 >> $S2) & 3 as the_bits_before, $B2 as the_byte_after_it, ($B2 >> $S2) & 3 as the_bits_after, pg_xact_status('$Y'::xid8) as what_the_function_said_all_along" >> bytes.txt
  $Q -tAc "select name, setting, coalesce(unit, 'no unit') as unit from pg_settings where name in ('synchronous_commit', 'commit_delay', 'commit_siblings', 'track_commit_timestamp', 'wal_level', 'transaction_buffers') order by 1" > cache.txt
  $Q -tAc "select count(*) as settings_of_this_shape, string_agg(name, ' ' order by name) as their_names from pg_settings where name like '%_buffers' and name not in ('shared_buffers', 'temp_buffers', 'wal_buffers')" >> cache.txt
  $Q -tAc "select count(*) as caches_the_view_reports, string_agg(name, ' ' order by name) as their_names from pg_stat_slru" >> cache.txt
  $Q -tAc "select name, blks_hit > 0 as it_answers_from_the_cache, blks_read < 20 as and_rarely_from_the_file, blks_zeroed > 0 as it_has_zeroed_a_page from pg_stat_slru where name = 'transaction'" >> cache.txt
  $Q -tAc "select current_setting('track_commit_timestamp') as before_the_restart" > stamps.txt
  $Q -c "select pg_xact_commit_timestamp(xmin) as when_it_committed from t2_t where id = 1" >> stamps.txt 2>&1
  printf '%s\n' "track_commit_timestamp = on" >> pgd/postgresql.conf
  pg_ctl -D pgd -m fast restart -l lab.log > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5503 -q && break; sleep 1; done
  $Q -tAc "select current_setting('track_commit_timestamp') as after_the_restart" >> stamps.txt
  $Q -q -c "insert into t2_t values (4, 'four')" > /dev/null 2>&1
  $Q -tAc "select pg_xact_commit_timestamp((select xmin from t2_t where id = 1)) is null as the_old_row_has_none, pg_xact_commit_timestamp((select xmin from t2_t where id = 4)) is not null as the_new_row_has_one, now() - pg_xact_commit_timestamp((select xmin from t2_t where id = 4)) < interval '1 minute' as and_it_is_recent" >> stamps.txt
  $Q -tAc "select (select xid::text::bigint from pg_last_committed_xact()) = (select xmin::text::bigint from t2_t where id = 4) as the_last_commit_is_our_insert, (select timestamp is not null from pg_last_committed_xact()) as it_has_a_timestamp" >> stamps.txt
  $Q -tAc "select name, blks_zeroed > 0 as it_has_a_page_now, blks_written > 0 as and_it_has_been_written from pg_stat_slru where name = 'commit_timestamp'" >> stamps.txt
  A=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -q -c "insert into t2_t values (5, 'five')" > /dev/null 2>&1
  C=$($Q -tAc "select pg_current_wal_lsn()")
  $Q -tAc "select resource_manager, record_type, record_length from pg_get_wal_records_info('$A', '$C') where resource_manager in ('Heap', 'Transaction') order by resource_manager" >> stamps.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "clog.txt has the arithmetic and the first bytes"
    run: cd /home/learner/lab/tx-t2 && test -s clog.txt && cat clog.txt
    expect: |
      5503|2|4|32768|32|1048576|256 kB
      pg_xact holds 0000 of 8192 bytes
      after a checkpoint it is 8192 bytes
       40 55 55 55 55 55 55 55 55 55 55 55 55 55 55 55
      64|1|85|1
  - name: "bytes.txt has the byte and shift of two transactions"
    run: cd /home/learner/lab/tx-t2 && test -s bytes.txt && cat bytes.txt
    expect: |
      755|188|6
        85
      85|1|committed|committed
      756|0|0|6|2|aborted
  - name: "cache.txt has the settings and the eight caches"
    run: cd /home/learner/lab/tx-t2 && test -s cache.txt && cat cache.txt
    expect: |
      commit_delay|0|no unit
      commit_siblings|5|no unit
      synchronous_commit|on|no unit
      track_commit_timestamp|off|no unit
      transaction_buffers|32|8kB
      wal_level|replica|no unit
      7|commit_timestamp_buffers multixact_member_buffers multixact_offset_buffers notify_buffers serializable_buffers subtransaction_buffers transaction_buffers
      8|commit_timestamp multixact_member multixact_offset notify other serializable subtransaction transaction
      transaction|t|t|t
  - name: "stamps.txt has the timestamps and the commit record"
    run: cd /home/learner/lab/tx-t2 && test -s stamps.txt && cat stamps.txt
    expect: |
      off
      ERROR:  could not get commit timestamp data
      HINT:  Make sure the configuration parameter "track_commit_timestamp" is set.
      on
      t|t|t
      t|t
      commit_timestamp|t|t
      Heap|INSERT|64
      Transaction|COMMIT|34
```
```task
id: p-tx-crash
title: "A crash of your own, and the other two engines"
folder: /home/learner/lab/tx-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tx-t3
  cd /home/learner/lab/tx-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f crash.txt recover.txt mysql.txt compare.txt s.db s.db-journal initdb.log lab.log
  mysql learner -e "drop table if exists t3_m" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own on port 5504 with pageinspect, insert three rows and roll one insert back, then write crash.txt with the port and the rows and the line pointers, a background transaction that inserts a fifth row and holds its transaction open with its id and state and two booleans, then a commit by another session with the flush and the next id and the rows a reader sees, a line saying the server was killed, the next id and the rows after an immediate stop and a restart, and what the commit log says about the transaction that was open with a boolean placing it on the page.
  2. Write recover.txt with how many times the log says it recovered, the four recovery lines with the positions and the timings masked, every line pointer with the commit log answer and both hint bits, the counts of aborted and committed rows, the line pointers after one vacuum, and the frozen horizon with the rows left.
  3. Write mysql.txt with the undo tablespaces and the autocommit and isolation settings, an open transaction read from the one view that reports them, the transactions section of the engine status with the counter and the history list masked, the tables anywhere named after a transaction with the schemas they are in, the undo tablespaces with their names, the routines that could ask whether a transaction committed, what the held update left, and a count proving your table is gone.
  4. Write compare.txt with a SQLite database of two rows and its journal mode and data version, the one file on disk, the hidden columns it has, the journal appearing during a transaction and gone after the commit, the file change counter before and after a write, the data version and an integrity check, and a three row table naming each engine with where it keeps the outcome and what the row carries and whether SQL can ask about an id.
hints:
  - 'hold a transaction open in a background psql with pg_sleep, and read its id from the backend_xid column of pg_stat_activity'
  - 'a commit by any session flushes the log past every earlier record, which is what makes the crash reading the same every time'
  - 'poll information_schema.innodb_trx until a row appears, and mask the moving numbers of the engine status with sed -E'
  - 'every sqlite3 call that mixes SQL with a shell dot command should run under stdbuf -oL so the order matches a terminal'
solution: |
  cd /home/learner/lab/tx-t3
  W=/home/learner/lab/tx-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5504" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5504 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5504 -d postgres"
  $Q -q -c "create extension pageinspect" -c "create table t3_t (id int, note text) with (autovacuum_enabled = false)" > /dev/null 2>&1
  $Q -q -c "insert into t3_t values (1, 'one')" > /dev/null 2>&1
  $Q -q -c "insert into t3_t values (2, 'two')" > /dev/null 2>&1
  $Q -tA -c "begin" -c "insert into t3_t values (3, 'three')" -c "rollback" > /dev/null 2>&1
  $Q -q -c "insert into t3_t values (4, 'four')" > /dev/null 2>&1
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t3_t) as rows_before_the_crash, (select count(*) from heap_page_items(get_raw_page('t3_t', 0))) as line_pointers_on_the_page" > crash.txt
  (psql -w -X -h $W -p 5504 -d postgres -c "begin" -c "insert into t3_t values (5, 'five')" -c "select pg_sleep(40)" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9 10; do [ "$($Q -tAc "select count(*) from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")" = "1" ] && break; sleep 1; done
  $Q -tAc "select backend_xid as the_open_transaction, state, xact_start is not null as it_has_a_start_time, query like '%pg_sleep%' as it_is_sitting_in_a_sleep from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()" >> crash.txt
  X=$($Q -tAc "select backend_xid::text::bigint from pg_stat_activity where backend_xid is not null and pid <> pg_backend_pid()")
  $Q -q -c "insert into t3_t values (6, 'six')" > /dev/null 2>&1
  $Q -tAc "select pg_current_wal_flush_lsn() = pg_current_wal_lsn() as the_log_is_flushed_to_the_last_byte_written, pg_snapshot_xmax(pg_current_snapshot()) as the_next_id_before_the_crash, (select count(*) from t3_t) as rows_a_reader_sees" >> crash.txt
  pg_ctl -D pgd -m immediate stop > /dev/null 2>&1
  echo "the server was killed" >> crash.txt
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5504 -q && break; sleep 1; done
  $Q -tAc "select pg_snapshot_xmax(pg_current_snapshot()) as the_next_id_now, (select count(*) from t3_t) as rows_after_the_crash" >> crash.txt
  $Q -tAc "select pg_xact_status('$X'::xid8) as what_the_commit_log_says_about_the_open_one, '$X' = (select max(t_xmin::text::bigint)::text from heap_page_items(get_raw_page('t3_t', 0)) where t_infomask & 512 = 512) as it_is_the_newest_aborted_row_on_the_page" >> crash.txt
  echo "the log says it recovered $(grep -c 'redo done' lab.log) time" > recover.txt
  grep -E "database system was not properly|redo starts|redo done|database system is ready" lab.log | tail -4 | sed -E "s/at [0-9A-F]+\/[0-9A-F]+/at <lsn>/; s/ system usage.*//" >> recover.txt
  $Q -tAc "select lp, t_xmin, t_xmax, pg_xact_status(t_xmin::text::xid8) as the_commit_log, t_infomask & 256 as xmin_committed, t_infomask & 512 as xmin_invalid from heap_page_items(get_raw_page('t3_t', 0)) order by lp" >> recover.txt
  $Q -tAc "select count(*) as line_pointers_after_the_crash, count(*) filter (where t_infomask & 512 = 512) as from_transactions_that_aborted, count(*) filter (where t_infomask & 256 = 256) as from_transactions_that_committed from heap_page_items(get_raw_page('t3_t', 0))" >> recover.txt
  $Q -q -c "vacuum t3_t" > /dev/null 2>&1
  $Q -tAc "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('t3_t', 0)) order by lp" >> recover.txt
  $Q -tAc "select relfrozenxid, age(relfrozenxid) as the_age, (select count(*) from t3_t) as rows_left from pg_class where relname = 't3_t'" >> recover.txt
  mysql learner -e "drop table if exists t3_m" > /dev/null 2>&1
  mysql learner -e "create table t3_m (id int primary key, note varchar(20)) engine = innodb" > /dev/null 2>&1
  mysql learner -e "insert into t3_m values (1, 'one'), (2, 'two')" > /dev/null 2>&1
  mysql learner -N -e "select @@innodb_undo_tablespaces as undo_tablespaces, @@autocommit as autocommit, @@transaction_isolation as isolation" > mysql.txt
  (mysql learner -e "start transaction; update t3_m set note = 'held' where id = 1; select sleep(9); commit" > /dev/null 2>&1 &)
  for I in 1 2 3 4 5 6 7 8 9; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx")" -gt 0 ] && break; sleep 1; done
  mysql learner -N -e "select trx_id > 0 as it_has_an_id, trx_state, trx_started is not null as it_has_a_start_time, trx_isolation_level, trx_rows_modified from information_schema.innodb_trx" >> mysql.txt
  echo "the engine status has $(mysql learner -e "show engine innodb status\G" | grep -c "^TRANSACTIONS$") transactions section" >> mysql.txt
  mysql learner -e "show engine innodb status\G" | grep -E "^Trx id counter|^History list length" | sed -E "s/[0-9]+/N/g" >> mysql.txt
  mysql learner -N -e "select count(*) as tables_named_after_a_transaction, count(distinct table_schema) as schemas_they_are_in from information_schema.tables where table_name like '%trx%' or table_name like '%transaction%'" >> mysql.txt
  mysql learner -N -e "select count(*) as undo_tablespaces, group_concat(name order by name) as their_names from information_schema.innodb_tablespaces where name like '%undo%'" >> mysql.txt
  mysql learner -N -e "select count(*) as a_routine_that_asks_whether_a_transaction_committed from information_schema.routines where routine_name like '%xact%' or routine_name like '%commit%'" >> mysql.txt
  for I in 1 2 3 4 5 6 7 8 9 10 11 12; do [ "$(mysql learner -N -e "select count(*) from information_schema.innodb_trx")" -eq 0 ] && break; sleep 1; done
  mysql learner -N -e "select note as what_the_update_left from t3_m where id = 1" >> mysql.txt
  mysql learner -e "drop table t3_m" > /dev/null 2>&1
  mysql learner -N -e "select count(*) as tables_of_mine_left from information_schema.tables where table_schema = 'learner' and table_name like 't3_%'" >> mysql.txt
  rm -f s.db s.db-journal
  stdbuf -oL sqlite3 s.db "create table s (id integer primary key, note text)" "insert into s values (1, 'one'), (2, 'two')" "select count(*) as rows_in_it from s" "pragma journal_mode" "pragma data_version" > compare.txt
  ls -1 s.db >> compare.txt
  stdbuf -oL sqlite3 s.db "select count(*) as columns_that_are_hidden from pragma_table_xinfo('s') where hidden <> 0" >> compare.txt
  stdbuf -oL sqlite3 s.db "begin" "insert into s values (3, 'three')" ".shell ls -1 s.db-journal" "commit" >> compare.txt
  test -f s.db-journal || echo "the journal is gone after the commit" >> compare.txt
  od -An -tx1 -j 24 -N 4 s.db >> compare.txt
  stdbuf -oL sqlite3 s.db "insert into s values (4, 'four')" > /dev/null 2>&1
  od -An -tx1 -j 24 -N 4 s.db >> compare.txt
  stdbuf -oL sqlite3 s.db "pragma data_version" "pragma integrity_check" >> compare.txt
  rm -f s.db
  $Q -tAc "select * from (values ('this server', 'the clog, two bits a transaction', 'xmin and xmax in the row', 'yes, pg_xact_status'), ('MySQL', 'the undo log in the tablespace', 'a transaction id on the record', 'no'), ('SQLite', 'a rollback journal or a log', 'nothing, there is one writer', 'no')) as t(the_engine, where_the_outcome_is_kept, what_the_row_carries, can_sql_ask_about_an_id)" >> compare.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "crash.txt has the aborted id and the rows after the crash"
    run: cd /home/learner/lab/tx-t3 && test -s crash.txt && cat crash.txt
    expect: |
      5504|3|4
      758|active|t|t
      t|760|4
      the server was killed
      760|4
      aborted|t
  - name: "recover.txt has the recovery lines and the vacuum"
    run: cd /home/learner/lab/tx-t3 && test -s recover.txt && cat recover.txt
    expect: |
      the log says it recovered 1 time
      LOG:  database system was not properly shut down; automatic recovery in progress
      LOG:  redo starts at <lsn>
      LOG:  redo done at <lsn>
      LOG:  database system is ready to accept connections
      1|754|0|committed|256|0
      2|755|0|committed|256|0
      3|756|0|aborted|0|512
      4|757|0|committed|256|0
      5|758|0|aborted|0|512
      6|759|0|committed|256|0
      6|2|4
      1|8160|1|32
      2|8128|1|32
      3|0|0|0
      4|8088|1|33
      5|0|0|0
      6|8056|1|32
      754|6|4
  - name: "mysql.txt has the open transaction and the undo tablespaces"
    run: cd /home/learner/lab/tx-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      2	1	REPEATABLE-READ
      1	RUNNING	1	REPEATABLE READ	1
      the engine status has 1 transactions section
      Trx id counter N
      History list length N
      9	1
      2	innodb_undo_001,innodb_undo_002
      0
      held
      0
  - name: "compare.txt has the journal and the three engines"
    run: cd /home/learner/lab/tx-t3 && test -s compare.txt && cat compare.txt
    expect: |
      2
      delete
      1
      s.db
      0
      s.db-journal
      the journal is gone after the commit
       00 00 00 03
       00 00 00 04
      1
      ok
      this server|the clog, two bits a transaction|xmin and xmax in the row|yes, pg_xact_status
      MySQL|the undo log in the tablespace|a transaction id on the record|no
      SQLite|a rollback journal or a log|nothing, there is one writer|no
```
