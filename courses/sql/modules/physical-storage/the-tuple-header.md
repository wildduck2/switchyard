---
id: the-tuple-header
title: "The tuple header"
objective: "Read a tuple header field by field, and say what xmin, xmax, the info mask and the null bitmap mean."
objectives:
  - "Name the fields of a heap tuple header and say how many bytes they take."
  - "Read xmin, xmax and the command id of a row, from the page and from SQL."
  - "Decode an info mask, including the hint bits, the lock bits and the frozen state."
  - "Say what the null bitmap costs and when it makes a row larger."
---

The last lesson read a page: a header, an array of line pointers, and tuples growing down from the end. It stopped at the edge of one tuple, where `heap_page_items` reported a header of 24 bytes and ten bytes of data. This lesson is that header.

It is worth the whole lesson because every one of its fields is a decision the server made about your row. Two of them are transaction ids, and they are the entire visibility rule: a row is yours to see because of what `xmin` and `xmax` say, not because of anything in the table definition. Two more are bit masks, and they carry the null bitmap flag, the lock state, the hint bits that save a reader a trip to the commit log, and the two flags that make a heap only tuple chain work. One is the command id inside the inserting transaction. One says where the data starts. And after them comes a bitmap with one bit per column, which is free for eight columns and costs eight bytes for nine.

The header is 23 bytes of fields padded to 24, which is larger than the row we are about to put in it. That number comes back in the module on [[large-tables]] every time somebody asks why a table of small rows is four times the size of its data.

## The lab

A cluster of our own again, on a port of its own, with autovacuum off. Every transaction id in this lesson is printed as the server assigned it, and in a cluster that has just been created by `initdb` the counter is at a known place, so the numbers below reproduce. In a cluster that has been used they will not: yours will be larger. What reproduces everywhere is the arithmetic between them.

```console runnable
$ mkdir -p /home/learner/lab/th && cd /home/learner/lab/th && echo "a folder of our own"
a folder of our own
```

```console runnable
$ W=/home/learner/lab/th && D=$W/pgd && initdb -D $D -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && echo "initdb exit $?"
initdb exit 0
```

```console runnable
$ pg_ctl -D $D -l $W/lab.log -o "-p 5496 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start
waiting for server to start.... done
server started
```

`pageinspect` again, since nothing in core SQL will show you a tuple header as bytes.

```console runnable
$ Q="psql -w -X -h $W -p 5496 -d postgres" && $Q -c "create extension pageinspect" && $Q -tAc "select current_setting('port')"
CREATE EXTENSION
5496
```

## The twenty three bytes

One table, two columns, one of them variable width.

```console runnable
$ $Q -c "create table th_t (id int primary key, note text) with (autovacuum_enabled = false)"
CREATE TABLE
```

Before the insert, the number the next transaction will be given.

```console runnable
$ $Q -tAc "select pg_current_xact_id() as the_next_transaction_id_to_be_assigned"
754
```

```console runnable
$ $Q -c "insert into th_t values (1, 'first'), (2, 'second')"
INSERT 0 2
```

And here is the whole header of both rows. These are all the columns `heap_page_items` has beyond the four line pointer columns the last lesson read.

```console runnable
$ $Q -c "select lp, lp_len, t_xmin, t_xmax, t_field3, t_ctid, t_infomask2, t_infomask, t_hoff, t_bits, t_oid from heap_page_items(get_raw_page('th_t', 0)) order by lp"
 lp | lp_len | t_xmin | t_xmax | t_field3 | t_ctid | t_infomask2 | t_infomask | t_hoff | t_bits | t_oid 
----+--------+--------+--------+----------+--------+-------------+------------+--------+--------+-------
  1 |     34 |    755 |      0 |        0 | (0,1)  |           2 |       2050 |     24 |        |      
  2 |     35 |    755 |      0 |        0 | (0,2)  |           2 |       2050 |     24 |        |      
(2 rows)
```

Field by field, in the order the C struct declares them:

`t_xmin` is the id of the transaction that inserted the tuple. It is 755 for both rows, one more than the 754 we read a moment ago, because the insert was a statement of its own and got the next id.

`t_xmax` is the id of the transaction that deleted it, or locked it, or 0 if neither has happened. Both rows say 0.

`t_field3` is a union in the C struct: for an ordinary tuple it is the command id within the inserting transaction, and for a tuple being moved by an old style vacuum full it was the vacuum's id. `heap_page_items` prints the raw four bytes and leaves the interpretation to you. Here it is the command id, and it is 0 for both rows because one statement inserted both.

`t_ctid` is the address of the next version of this row. For a row nobody has updated it points at the tuple itself, which is why row 1 says `(0,1)` and row 2 says `(0,2)`: block 0, slot 1 and block 0, slot 2. A self pointer is how the end of a chain is written.

`t_infomask2` holds the number of columns in the low eleven bits and three flags above them.

`t_infomask` is sixteen flag bits, and the rest of this lesson keeps coming back to it.

`t_hoff` is the offset of the data within the tuple, which is the size of the header including the null bitmap and any padding. It is 24 here.

`t_bits` is the null bitmap, printed as a string of ones and zeros. It is empty for both rows, because neither row has a null.

`t_oid` is empty and always will be. A tuple used to be able to carry a system `oid` column; the option was removed in version 12, and the column survives in the function's output as a reminder.

You do not need `pageinspect` to see the first three of those. Four of the header's fields are available as system columns on any table, in any session, as ordinary SQL.

```console runnable
$ $Q -c "select ctid, xmin, xmax, cmin, cmax, id, note from th_t order by id"
 ctid  | xmin | xmax | cmin | cmax | id |  note  
-------+------+------+------+------+----+--------
 (0,1) |  755 |    0 |    0 |    0 |  1 | first
 (0,2) |  755 |    0 |    0 |    0 |  2 | second
(2 rows)
```

`xmin` and `xmax` are the two transaction ids. `cmin` and `cmax` are both the command id, which is why they are both 0: they are two names for the same four bytes, and only one of them can be meaningful at a time. `ctid` is the address. Nothing in that query reads the page, and nothing in it needs an extension.

The types are worth noticing.

```console runnable
$ $Q -tAc "select pg_typeof(xmin) as what_the_system_column_is, pg_typeof(pg_current_xact_id()) as what_the_counter_is, pg_typeof(ctid) as and_the_address from th_t limit 1"
xid|xid8|tid
```

A transaction id in a tuple is `xid`, which is 32 bits. The counter function returns `xid8`, which is 64 bits and does not wrap. The 32 bit field in the tuple is why there is a freeze horizon and a wraparound vacuum at all, which is the subject of the module on [[mvcc-and-vacuum]]; the 64 bit counter exists so that SQL can talk about transaction ids without the ambiguity wrapping introduces. `ctid` is of type `tid`, a block number and a slot number.

The arithmetic of the header itself:

```console runnable
$ $Q -tAc "select 23 as the_header_is_bytes_of_fields, 24 as and_is_padded_to, t_hoff as which_is_what_t_hoff_says, lp_len - t_hoff as data_after_it from heap_page_items(get_raw_page('th_t', 0)) where lp = 1"
23|24|24|10
```

The fields add up to 23 bytes: four plus four plus four for the three numbers, six for the `t_ctid`, two plus two for the masks, one for `t_hoff`. The data has to start at a boundary the machine can read a four byte integer from, so 23 is padded to 24, and `t_hoff` reports 24. Ten bytes of data follow it, and 24 plus 10 is the 34 the line pointer reported.

## xmin, xmax and the command id

Three numbers, read alone.

```console runnable
$ $Q -tAc "select t_xmin as the_inserting_transaction, t_xmax as the_deleting_one, t_field3 as the_command_within_the_transaction from heap_page_items(get_raw_page('th_t', 0)) where lp = 1"
755|0|0
```

A row with `xmin` 755 and `xmax` 0 is a row inserted by transaction 755 and deleted by nobody. That is the whole of what the tuple says about visibility. Whether you can see it is a question about 755: did it commit, and had it committed before your snapshot was taken? The tuple does not know the answer. A snapshot does.

```console runnable
$ $Q -tAc "select pg_current_snapshot()::text as the_snapshot_of_this_statement, pg_snapshot_xmin(pg_current_snapshot()) as the_oldest_transaction_still_running, pg_snapshot_xmax(pg_current_snapshot()) as the_first_one_not_yet_started"
757:757:|757|757
```

A snapshot printed as text is three parts separated by colons: the oldest transaction still running, the first one not yet started, and the list of ids in between that are in progress. Here there is nothing in progress, so the list is empty and both numbers are the same. A tuple whose `xmin` is below that first number and whose transaction committed is visible; a tuple whose `xmin` is at or above the second is from the future and is not. The module on [[transaction-internals]] takes that rule apart.

Both of our rows were inserted by one statement, so both carry one id.

```console runnable
$ $Q -tAc "select (select t_xmin from heap_page_items(get_raw_page('th_t', 0)) where lp = 1) = (select t_xmin from heap_page_items(get_raw_page('th_t', 0)) where lp = 2) as both_rows_were_inserted_by_one_transaction"
t
```

The command id is what tells two statements of the same transaction apart.

```console runnable
$ $Q -c "begin; insert into th_t values (3, 'third'); insert into th_t values (4, 'fourth'); commit" > /dev/null && $Q -c "select lp, t_xmin, t_field3 from heap_page_items(get_raw_page('th_t', 0)) where lp in (3, 4) order by lp"
 lp | t_xmin | t_field3 
----+--------+----------
  3 |    757 |        0
  4 |    757 |        1
(2 rows)
```

Both rows have `t_xmin` 756 because they were inserted by one transaction, and `t_field3` 0 and 1 because they were inserted by its first and second commands. That counter is what makes a statement unable to see its own output: a sequential scan started by command 1 will not show a row stamped with command 1.

## The info mask

The second mask read as names rather than as a number.

```console runnable
$ $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_t', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th_t', 0)) where lp = 1))"
                        raw_flags                         | combined_flags 
----------------------------------------------------------+----------------
 {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID} | {}
(1 row)
```

Two bits are set. `HEAP_HASVARWIDTH` says at least one column in the tuple is variable width, which is true of the `text` column, and it tells the server it has to walk the data rather than jump to a fixed offset. `HEAP_XMAX_INVALID` says the `xmax` field is meaningless, which saves a reader from asking the commit log about transaction 0.

`combined_flags` is empty. The function reports there two states that are a combination of raw bits rather than one bit, and we will see one of them later.

The same mask as a number, with the three bits picked out by hand.

```console runnable
$ $Q -tAc "select t_infomask as the_number, 2 as hasvarwidth_is, 256 as xmin_committed_is, 2048 as xmax_invalid_is, (t_infomask & 2) <> 0 as it_has_a_variable_width_column, (t_infomask & 256) <> 0 as the_xmin_committed_bit, (t_infomask & 2048) <> 0 as and_the_xmax_invalid_bit from heap_page_items(get_raw_page('th_t', 0)) where lp = 1"
2306|2|256|2048|t|t|t
```

2050 is 2 plus 2048. The bit values are powers of two in the order the C header declares them: 1 is `HEAP_HASNULL`, 2 is `HEAP_HASVARWIDTH`, 4 is `HEAP_HASEXTERNAL` which means a value was moved out of line, 16 and 64 and 128 are the lock bits, 32 is the combo command id, 256 is `HEAP_XMIN_COMMITTED`, 512 is `HEAP_XMIN_INVALID`, 1024 is `HEAP_XMAX_COMMITTED`, 2048 is `HEAP_XMAX_INVALID`, 4096 says the `xmax` is a multixact rather than a transaction, and 8192 says the tuple is a version produced by an update.

The interesting one is the bit that is not set. `HEAP_XMIN_COMMITTED` is false, although transaction 755 committed long ago.

## The hint bits

Four of those bits are not facts about the row. They are notes a reader left for the next reader, and they are set lazily. A fresh table shows it best.

```console runnable
$ $Q -c "create table th_h (id int, note text) with (autovacuum_enabled = false)" -c "insert into th_h values (1, 'a')"
CREATE TABLE
INSERT 0 1
```

```console runnable
$ $Q -c "select t_xmin, t_infomask, raw_flags from heap_page_items(get_raw_page('th_h', 0)) t, heap_tuple_infomask_flags(t.t_infomask, t.t_infomask2) f where lp = 1"
 t_xmin | t_infomask |              raw_flags               
--------+------------+--------------------------------------
    759 |       2050 | {HEAP_HASVARWIDTH,HEAP_XMAX_INVALID}
(1 row)
```

2050 again, and no `HEAP_XMIN_COMMITTED`. The inserting transaction has committed, and the tuple does not say so, because nothing has had to ask yet. `heap_page_items` does not ask: it reads bytes and does not check visibility.

One ordinary select does ask.

```console runnable
$ $Q -tAc "select count(*) as rows_read from th_h"
1
```

```console runnable
$ $Q -c "select t_xmin, t_infomask, raw_flags from heap_page_items(get_raw_page('th_h', 0)) t, heap_tuple_infomask_flags(t.t_infomask, t.t_infomask2) f where lp = 1"
 t_xmin | t_infomask |                        raw_flags                         
--------+------------+----------------------------------------------------------
    759 |       2306 | {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID}
(1 row)
```

2306 is 2050 plus 256. The select had to decide whether the row was visible, so it looked transaction 758 up in the commit log, found it committed, and wrote that answer into the tuple so that the next reader would not have to look. The row did not change. Its header did.

That is why a select can dirty pages, and why the first read of a freshly loaded table is slower than the second, and why a read only workload on a standby cannot take that shortcut the same way. The four hint bits are `HEAP_XMIN_COMMITTED`, `HEAP_XMIN_INVALID`, `HEAP_XMAX_COMMITTED` and `HEAP_XMAX_INVALID`, and each of them means the commit log has already been consulted and this was the answer.

## The column count

The other mask is mostly a number.

```console runnable
$ $Q -tAc "select t_infomask2 as the_number, t_infomask2 & 2047 as the_low_eleven_bits_are_the_column_count, (select count(*) from pg_attribute where attrelid = 'th_t'::regclass and attnum > 0) as columns_in_the_table from heap_page_items(get_raw_page('th_t', 0)) where lp = 1"
2|2|2
```

The low eleven bits of `t_infomask2` are the number of columns present in the tuple, which is why a table may have at most 1600 columns and why the figure in the tuple can be smaller than the table's column count after a column is added with a default that did not rewrite the table. Here both are 2.

## The null bitmap

A null is not stored. What is stored is a bit saying that a column is null, in a bitmap that sits between the fixed fields and the data, and only when the tuple has at least one null.

Eight columns first.

```console runnable
$ $Q -c "create table th_n8 (c1 int, c2 int, c3 int, c4 int, c5 int, c6 int, c7 int, c8 int) with (autovacuum_enabled = false)" -c "insert into th_n8 values (1, 2, 3, 4, 5, 6, 7, 8)" -c "insert into th_n8 values (1, 2, 3, 4, 5, 6, 7, null)"
CREATE TABLE
INSERT 0 1
INSERT 0 1
```

```console runnable
$ $Q -c "select lp, lp_len, t_hoff, t_bits, t_infomask from heap_page_items(get_raw_page('th_n8', 0)) order by lp"
 lp | lp_len | t_hoff |  t_bits  | t_infomask 
----+--------+--------+----------+------------
  1 |     56 |     24 |          |       2048
  2 |     52 |     24 | 11111110 |       2049
(2 rows)
```

Row 1 has no null: no bitmap, `t_hoff` 24, and 56 bytes in all, which is 24 plus eight four byte integers. Row 2 has one null: a bitmap of eight bits printed as `11111110`, with a 1 for each column that is present and a 0 for the one that is not. The row is 52 bytes, four fewer than row 1, because the null column takes no space in the data at all. And `t_hoff` is still 24: the eight bits fit in one byte, and that byte fits in the padding that was already there.

Ten columns is a different story.

```console runnable
$ $Q -c "create table th_n10 (c1 int, c2 int, c3 int, c4 int, c5 int, c6 int, c7 int, c8 int, c9 int, c10 int) with (autovacuum_enabled = false)" -c "insert into th_n10 values (1, 2, 3, 4, 5, 6, 7, 8, 9, 10)" -c "insert into th_n10 values (1, 2, 3, 4, 5, 6, 7, 8, 9, null)" -c "insert into th_n10 values (null, null, null, null, null, null, null, null, null, null)"
CREATE TABLE
INSERT 0 1
INSERT 0 1
INSERT 0 1
```

```console runnable
$ $Q -c "select lp, lp_len, t_hoff, t_bits from heap_page_items(get_raw_page('th_n10', 0)) order by lp"
 lp | lp_len | t_hoff |      t_bits      
----+--------+--------+------------------
  1 |     64 |     24 | 
  2 |     68 |     32 | 1111111110000000
  3 |     32 |     32 | 0000000000000000
(3 rows)
```

Row 1 has no nulls and looks like before: 24 bytes of header, 40 of data. Row 2 has one null, and its `t_hoff` is 32. Ten bits need two bytes, 23 plus 2 is 25, and 25 rounds up to 32. The row is 68 bytes, which is four more than the row with no nulls at all: the null saved four bytes of data and the bitmap cost eight bytes of header. A null in a wide table can make the row larger.

Row 3 is all nulls: 32 bytes of header and nothing else.

```console runnable
$ $Q -tAc "select lp, length(t_bits) as bits_printed, lp_len - t_hoff as data_bytes from heap_page_items(get_raw_page('th_n10', 0)) order by lp"
1||40
2|16|36
3|16|0
```

The bitmap is printed as 16 bits in both cases, because the bitmap is bytes and the trailing bits are padding. The first row has no bitmap at all, so the length is null rather than zero.

The bit that says there is a bitmap is in the info mask.

```console runnable
$ $Q -c "select raw_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_n10', 0)) where lp = 2), (select t_infomask2 from heap_page_items(get_raw_page('th_n10', 0)) where lp = 2))"
            raw_flags             
----------------------------------
 {HEAP_HASNULL,HEAP_XMAX_INVALID}
(1 row)
```

`HEAP_HASNULL` is the 1 bit, and it is the whole reason a server reading a tuple knows whether the bytes after `t_hoff` minus the bitmap are data or not.

## A delete writes an xmax

A table of four rows, read once so that the hint bits are set, and the id the next transaction will get.

```console runnable
$ $Q -c "create table th_d (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into th_d select g, 'row ' || g from generate_series(1, 4) g" -c "select count(*) from th_d" > /dev/null && $Q -tAc "select pg_current_xact_id() as the_next_transaction_id"
769
```

```console runnable
$ $Q -c "delete from th_d where id = 1"
DELETE 1
```

```console runnable
$ $Q -c "select lp, t_xmin, t_xmax, t_ctid, t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp in (1, 2) order by lp"
 lp | t_xmin | t_xmax | t_ctid | t_infomask 
----+--------+--------+--------+------------
  1 |    768 |    770 | (0,1)  |        258
  2 |    768 |      0 | (0,2)  |       2306
(2 rows)
```

Row 1 is the deleted one. Its `xmax` is 769, which is the transaction that ran the delete. Nothing else about the tuple moved: the data is still there, the line pointer is still there, `t_ctid` still points at itself, and the row will stay in the page until a vacuum reclaims it, which is what the last lesson watched happen. A delete is a write of four bytes into a header.

769 is one more than the 768 we read before the delete, and row 2's `xmax` is still 0 with `HEAP_XMAX_INVALID` set, which is the 2306 of a row nobody has touched.

The flags of the deleted row:

```console runnable
$ $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th_d', 0)) where lp = 1))"
                        raw_flags                         | combined_flags 
----------------------------------------------------------+----------------
 {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED} | {}
(1 row)
```

258 is 2 plus 256: variable width, and the insert is known to have committed. There is no `HEAP_XMAX_COMMITTED` and no `HEAP_XMAX_INVALID`, because nobody has asked about 769 yet. And there is `HEAP_KEYS_UPDATED`, which lives in the second mask and says the `xmax` applies to the whole row rather than to some columns: a delete is the strongest form of that.

## A lock writes an xmax too

This is the trap. A non zero `xmax` does not mean the row is gone.

```console runnable
$ $Q -c "select id from th_d where id = 2 for update" > /dev/null && $Q -c "select lp, t_xmin, t_xmax, t_ctid, t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp = 2"
 lp | t_xmin | t_xmax | t_ctid | t_infomask 
----+--------+--------+--------+------------
  2 |    768 |    771 | (0,2)  |        450
(1 row)
```

The `select for update` ran in a transaction of its own and committed immediately, and it still left 770 in the tuple's `xmax`. The mask is 450 rather than 258.

```console runnable
$ $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp = 2), (select t_infomask2 from heap_page_items(get_raw_page('th_d', 0)) where lp = 2))"
                                            raw_flags                                             | combined_flags 
--------------------------------------------------------------------------------------------------+----------------
 {HEAP_HASVARWIDTH,HEAP_XMAX_EXCL_LOCK,HEAP_XMAX_LOCK_ONLY,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED} | {}
(1 row)
```

450 is 258 plus 64 plus 128. `HEAP_XMAX_EXCL_LOCK` says the lock was exclusive and `HEAP_XMAX_LOCK_ONLY` says the transaction in `xmax` only locked the row and did not delete it. Those two bits are the difference between a deleted row and a locked one, and a reader that looked only at `xmax` would get the wrong answer.

```console runnable
$ $Q -tAc "select count(*) as the_row_is_still_there from th_d where id = 2"
1
```

The row is still there, and will be after any number of locks. The module on [[locking]] is about which lock mode a statement takes; this is where the lock is written down when it is a row lock.

## An update, a chain, and the flags that make it work

An update of a non key column.

```console runnable
$ $Q -c "update th_d set note = 'changed' where id = 3" && $Q -c "select lp, t_xmin, t_xmax, t_ctid, t_infomask2, t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp in (3, 5) order by lp"
UPDATE 1
 lp | t_xmin | t_xmax | t_ctid | t_infomask2 | t_infomask 
----+--------+--------+--------+-------------+------------
  3 |    768 |    772 | (0,5)  |       16386 |        258
  5 |    772 |      0 | (0,5)  |       32770 |      10242
(2 rows)
```

Three things happened in one statement. The old version in slot 3 got `xmax` 771 and its `t_ctid` now says `(0,5)`, which is the address of the new version. The new version in slot 5 has `xmin` 771 and `xmax` 0. And both masks grew flags.

```console runnable
$ $Q -c "select 'the old version' as which, raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp = 3), (select t_infomask2 from heap_page_items(get_raw_page('th_d', 0)) where lp = 3))"
      which      |                        raw_flags                        | combined_flags 
-----------------+---------------------------------------------------------+----------------
 the old version | {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_HOT_UPDATED} | {}
(1 row)
```

```console runnable
$ $Q -c "select 'the new version' as which, raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp = 5), (select t_infomask2 from heap_page_items(get_raw_page('th_d', 0)) where lp = 5))"
      which      |                             raw_flags                             | combined_flags 
-----------------+-------------------------------------------------------------------+----------------
 the new version | {HEAP_HASVARWIDTH,HEAP_XMAX_INVALID,HEAP_UPDATED,HEAP_ONLY_TUPLE} | {}
(1 row)
```

The old version has `HEAP_HOT_UPDATED`, which is the 16384 bit of the second mask and says the forward pointer leads to a heap only tuple. The new version has `HEAP_UPDATED`, which says it was produced by an update rather than an insert, and `HEAP_ONLY_TUPLE`, which says no index points at it. No index entry was written, which is the whole point of a heap only tuple update; the old index entry still finds the old slot, and the chain in `t_ctid` leads from there to the version you actually want. The absence of `HEAP_KEYS_UPDATED` on the old version is what made it legal: no indexed column changed, so no index needs a new entry.

An update that does change the key is a different shape.

```console runnable
$ $Q -c "update th_d set id = 40 where id = 4" && $Q -c "select 'the old version of the key update' as which, raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp = 4), (select t_infomask2 from heap_page_items(get_raw_page('th_d', 0)) where lp = 4))"
UPDATE 1
               which               |                        raw_flags                         | combined_flags 
-----------------------------------+----------------------------------------------------------+----------------
 the old version of the key update | {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED} | {}
(1 row)
```

```console runnable
$ $Q -c "select 'the new version of the key update' as which, raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_d', 0)) where lp = 6), (select t_infomask2 from heap_page_items(get_raw_page('th_d', 0)) where lp = 6))"
               which               |                     raw_flags                     | combined_flags 
-----------------------------------+---------------------------------------------------+----------------
 the new version of the key update | {HEAP_HASVARWIDTH,HEAP_XMAX_INVALID,HEAP_UPDATED} | {}
(1 row)
```

The old version has `HEAP_KEYS_UPDATED` and no `HEAP_HOT_UPDATED`, and the new version has `HEAP_UPDATED` and no `HEAP_ONLY_TUPLE`. The key changed, so an index entry had to be written for the new version, so the new version is reachable from an index directly, so it is not heap only, so the old version's pointer is an ordinary chain rather than a heap only one. Every one of those flags follows from the one fact that the key moved.

The forward pointers of the whole page, in one reading:

```console runnable
$ $Q -tAc "select lp, t_ctid::text from heap_page_items(get_raw_page('th_d', 0)) order by lp"
1|(0,1)
2|(0,2)
3|(0,5)
4|(0,6)
5|(0,5)
6|(0,6)
```

Slots 1 and 2 point at themselves: a deleted row and a locked row are both at the end of their own chain. Slots 3 and 4 point at 5 and 6. Slots 5 and 6 point at themselves, because they are the current versions. Follow a `t_ctid` until it points at its own slot and you have found the live version, which is exactly what the server does.

## Freezing

A 32 bit transaction id wraps, and a tuple whose `xmin` is older than two billion transactions would start to look like the future. The answer is to mark old tuples as visible to everyone, which stops anybody from having to compare their `xmin` to anything.

A vacuum freezes a tuple whose `xmin` is older than this many transactions, and also freezes any tuple on a page it is rewriting anyway.

```console runnable
$ $Q -tAc "select setting from pg_settings where name = 'vacuum_freeze_min_age'"
50000000
```

`vacuum freeze` ignores the age and freezes everything it can.

```console runnable
$ $Q -c "vacuum freeze th_t" && $Q -c "select lp, t_xmin, t_xmax, t_infomask from heap_page_items(get_raw_page('th_t', 0)) where lp = 1"
VACUUM
 lp | t_xmin | t_xmax | t_infomask 
----+--------+--------+------------
  1 |    755 |      0 |       2818
(1 row)
```

The mask is 2818, up from the 2306 that the earlier read had left there. The id in `t_xmin` did not change.

```console runnable
$ $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_t', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th_t', 0)) where lp = 1))"
                                 raw_flags                                  |   combined_flags   
----------------------------------------------------------------------------+--------------------
 {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMIN_INVALID,HEAP_XMAX_INVALID} | {HEAP_XMIN_FROZEN}
(1 row)
```

2818 is 2 plus 256 plus 512 plus 2048. `HEAP_XMIN_COMMITTED` and `HEAP_XMIN_INVALID` are both set, which as a pair of raw bits is nonsense: a transaction cannot have both committed and been invalid. That is the point. The combination is reserved to mean frozen, and the function reports it in the second column as `HEAP_XMIN_FROZEN`. A tuple in that state is visible to every transaction, past or future, and nobody ever looks its `xmin` up again.

```console runnable
$ $Q -tAc "select 2 as the_frozen_transaction_id, (select t_xmin from heap_page_items(get_raw_page('th_t', 0)) where lp = 1) as what_xmin_still_says, (select relfrozenxid::text::bigint from pg_class where oid = 'th_t'::regclass) as the_relation_freeze_horizon"
2|755|774
```

Older versions of the server used to overwrite `xmin` with the number 2, the hard coded frozen transaction id. It has not done that since version 9.4, because the original id is useful for debugging and because the bits say it anyway, so `xmin` still says 755. What moved is the relation's freeze horizon in the catalogue, which is now 773: a promise that no tuple in this table has an unfrozen `xmin` older than that.

```console runnable
$ $Q -tAc "select age(relfrozenxid) as transactions_since_the_horizon, relminmxid::text as the_multixact_horizon from pg_class where oid = 'th_t'::regclass"
0|1
```

`age` of the horizon is how far behind the current counter it is, and a wraparound vacuum is triggered when that number crosses a setting. The multixact horizon is the same idea for the other counter, and it is 1 because nothing in this table has ever been locked by more than one transaction at once, which is the next section but one.

## The second mask in numbers

Every flag of the second mask over the page we have been changing.

```console runnable
$ $Q -tAc "select lp, t_infomask2 as the_number, t_infomask2 & 2047 as columns, (t_infomask2 & 8192) <> 0 as keys_updated, (t_infomask2 & 16384) <> 0 as hot_updated, (t_infomask2 & 32768) <> 0 as heap_only_tuple from heap_page_items(get_raw_page('th_d', 0)) order by lp"
1|8194|2|t|f|f
2|8194|2|t|f|f
3|16386|2|f|t|f
4|8194|2|t|f|f
5|32770|2|f|f|t
6|2|2|f|f|f
```

Slots 1, 2 and 4 have `HEAP_KEYS_UPDATED`: the delete, the lock and the key update. Slot 3 has `HEAP_HOT_UPDATED`. Slot 5 is the heap only tuple. Slot 6 has nothing but the column count, because it was produced by an update whose new version got its own index entry and has not been touched since. 8194 is 8192 plus 2, 16386 is 16384 plus 2, 32770 is 32768 plus 2, and the 2 at the bottom of all of them is the column count.

## The combo command id

A tuple inserted and deleted by the same transaction has a problem: `t_field3` is four bytes and it needs to hold two command ids, the one that created it and the one that destroyed it.

```console runnable
$ $Q -c "create table th_c (id int, note text) with (autovacuum_enabled = false)" -c "begin; insert into th_c values (1, 'gone'); delete from th_c where id = 1; commit" > /dev/null && $Q -c "select lp, t_xmin, t_xmax, t_field3, t_infomask from heap_page_items(get_raw_page('th_c', 0)) where lp = 1"
 lp | t_xmin | t_xmax | t_field3 | t_infomask 
----+--------+--------+----------+------------
  1 |    775 |    775 |        0 |         34
(1 row)
```

`xmin` and `xmax` are both 774, and `t_field3` is 0.

```console runnable
$ $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_c', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th_c', 0)) where lp = 1))"
                     raw_flags                      | combined_flags 
----------------------------------------------------+----------------
 {HEAP_HASVARWIDTH,HEAP_COMBOCID,HEAP_KEYS_UPDATED} | {}
(1 row)
```

`HEAP_COMBOCID` is the 32 bit, and it says that the number in `t_field3` is not a command id at all but an index into a per backend array that holds the pair. The array lives in the session's memory and is gone when the session ends, which is fine, because the only transaction that needs to tell those two command ids apart is the one that wrote them.

## What a row costs

The header is countable without an extension.

```console runnable
$ $Q -tAc "select pg_column_size(t.*) as what_sql_says_the_row_takes, (select lp_len from heap_page_items(get_raw_page('th_t', 0)) where lp = 1) as what_the_line_pointer_says from th_t t where id = 1"
34|34
```

`pg_column_size` of a whole row includes the tuple header, so it agrees with the line pointer's length to the byte. That is the cheapest way to measure what a row really costs.

```console runnable
$ $Q -tAc "select 'th_t' as tab, (select lp_len - t_hoff from heap_page_items(get_raw_page('th_t', 0)) where lp = 1) as data, (select t_hoff from heap_page_items(get_raw_page('th_t', 0)) where lp = 1) as header union all select 'th_n8', (select lp_len - t_hoff from heap_page_items(get_raw_page('th_n8', 0)) where lp = 1), (select t_hoff from heap_page_items(get_raw_page('th_n8', 0)) where lp = 1) union all select 'th_n10', (select lp_len - t_hoff from heap_page_items(get_raw_page('th_n10', 0)) where lp = 2), (select t_hoff from heap_page_items(get_raw_page('th_n10', 0)) where lp = 2)"
th_t|10|24
th_n8|32|24
th_n10|36|32
```

Ten bytes of data in a 34 byte tuple, 32 in a 56 byte one, 36 in a 68 byte one. The header is 24 bytes, or 32 if the tuple has a null and more than eight columns, and the line pointer in the page is another four. The module on [[large-tables]] comes back to this arithmetic whenever a table is larger than the sum of its values.

## Two lockers and a multixact

One transaction in `xmax` is four bytes. Two transactions holding a share lock on one row at the same time do not fit, so the server writes a different kind of number there.

```console runnable
$ $Q -c "create table th_m (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into th_m values (1, 'locked')" -c "select count(*) from th_m" > /dev/null && echo "a table for the two lockers"
a table for the two lockers
```

The first locker takes a share lock and holds its transaction open.

```console runnable
$ ($Q -c "begin; select id from th_m where id = 1 for share; select pg_sleep(12); commit" > /dev/null 2>&1 &) ; N=0 && while [ $N -lt 60 ]; do if [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid' and mode = 'ExclusiveLock'")" -gt 0 ]; then break; fi; N=$((N+1)); done && echo "the first locker is holding its transaction open"
the first locker is holding its transaction open
```

The second locker takes the same lock on the same row.

```console runnable
$ $Q -c "select id from th_m where id = 1 for share" > /dev/null && $Q -c "select lp, t_xmin, t_xmax, t_infomask from heap_page_items(get_raw_page('th_m', 0)) where lp = 1"
 lp | t_xmin | t_xmax | t_infomask 
----+--------+--------+------------
  1 |    777 |      1 |       4562
(1 row)
```

The `xmax` is 1, which is not a transaction id. 4562 is 4096 plus 466, and the 4096 is the bit that says so.

```console runnable
$ $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th_m', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th_m', 0)) where lp = 1))"
                                                        raw_flags                                                        |    combined_flags    
-------------------------------------------------------------------------------------------------------------------------+----------------------
 {HEAP_HASVARWIDTH,HEAP_XMAX_KEYSHR_LOCK,HEAP_XMAX_EXCL_LOCK,HEAP_XMAX_LOCK_ONLY,HEAP_XMIN_COMMITTED,HEAP_XMAX_IS_MULTI} | {HEAP_XMAX_SHR_LOCK}
(1 row)
```

`HEAP_XMAX_IS_MULTI` means the number in `xmax` is a multixact id, which is an entry in the `pg_multixact` directory the data directory lesson listed, holding a list of transactions and the lock mode each of them holds. `combined_flags` reports `HEAP_XMAX_SHR_LOCK` because a share lock is written as the key share bit and the exclusive bit together.

The members are readable.

```console runnable
$ $Q -c "select * from pg_get_multixact_members((select t_xmax from heap_page_items(get_raw_page('th_m', 0)) where lp = 1)::text::xid)"
 xid | mode 
-----+------
 778 | sh
 779 | sh
(2 rows)
```

Transactions 777 and 778, both `sh`. That is the first multixact this cluster has ever allocated, which is why the id is 1. And the row is alive throughout.

```console runnable
$ $Q -tAc "select count(*) as the_row_is_alive from th_m where id = 1"
1
```

```console runnable
$ N=0 && while [ $N -lt 120 ]; do if [ "$($Q -tAc "select count(*) from pg_stat_activity where query like 'begin; select id from th_m%'")" -eq 0 ]; then break; fi; N=$((N+1)); done && echo "the first locker has finished"
the first locker has finished
```

A multixact is what makes a foreign key check cheap, since the check takes a key share lock on the parent row and many children can do that at once, and it is also why a `pg_multixact` directory can grow and need a vacuum of its own. The module on [[isolation-levels]] is where the lock modes come from.

## MySQL

InnoDB has the same idea and keeps it somewhere else. Every record in a clustered index carries a transaction id and a pointer into the undo log, and those two fields are hidden columns of the table.

```console runnable
$ mysql learner -e "drop table if exists th_m1" > /dev/null 2>&1 && mysql learner -e "drop table if exists th_m2" > /dev/null 2>&1 && mysql learner -e "create table th_m1 (id int primary key, note varchar(40)) engine = innodb" && mysql learner -e "create table th_m2 (id int, note varchar(40)) engine = innodb" && echo "one table with a primary key and one without"
one table with a primary key and one without
```

```console runnable
$ mysql learner -t -e "select name, n_cols, row_format, instant_cols from information_schema.innodb_tables where name like 'learner/th_m%' order by name"
+---------------+--------+------------+--------------+
| name          | n_cols | row_format | instant_cols |
+---------------+--------+------------+--------------+
| learner/th_m1 |      5 | Dynamic    |            0 |
| learner/th_m2 |      5 | Dynamic    |            0 |
+---------------+--------+------------+--------------+
```

`n_cols` is 5 for both tables, and we declared two columns in each.

```console runnable
$ mysql learner -t -e "select t.name, t.n_cols, count(c.name) as columns_the_view_lists, t.n_cols - count(c.name) as hidden from information_schema.innodb_tables t join information_schema.innodb_columns c on c.table_id = t.table_id where t.name like 'learner/th_m%' group by t.name, t.n_cols order by t.name"
+---------------+--------+------------------------+--------+
| name          | n_cols | columns_the_view_lists | hidden |
+---------------+--------+------------------------+--------+
| learner/th_m1 |      5 |                      2 |      3 |
| learner/th_m2 |      5 |                      2 |      3 |
+---------------+--------+------------------------+--------+
```

The view that lists columns lists two, so the engine is counting three of its own. Their names in the engine's documentation are the row id, the transaction id and the rollback pointer; the row id is the one a table with a primary key of its own does not need, and this view counts three either way.

```console runnable
$ mysql learner -t -e "select name, pos, mtype, prtype, len from information_schema.innodb_columns where table_id = (select table_id from information_schema.innodb_tables where name = 'learner/th_m1') order by pos"
+------+-----+-------+----------+-----+
| name | pos | mtype | prtype   | len |
+------+-----+-------+----------+-----+
| id   |   0 |     6 |     1283 |   4 |
| note |   1 |    12 | 16711695 | 160 |
+------+-----+-------+----------+-----+
```

Only our two columns are addressable, with the engine's own type codes and lengths: 4 bytes for the integer and 160 for a `varchar(40)` in a four byte character set.

The difference that matters is not the names. Here the old version of an updated row stays in the page and the new one goes beside it, which is why a page fills up and why a vacuum exists. There the new version overwrites the old one in place and the old one is written into the undo log, which the rollback pointer in the record leads to. A reader that needs an older version follows that pointer backwards. So that engine has no `xmax` and no dead tuples in the page, and instead it has an undo log that grows while a long transaction is open and a purge thread whose job is the same as a vacuum's.

What you cannot do there is read the transaction id of a row with SQL. The hidden columns are not selectable, and the nearest view shows the transactions that are running now rather than the ones that wrote the rows.

```console runnable
$ mysql learner -N -e "select count(*) as live_transactions from information_schema.innodb_trx"
0
```

```console runnable
$ mysql learner -e "drop table th_m1" && mysql learner -e "drop table th_m2" && echo "and both are gone"
and both are gone
```

## SQLite

A row there is a cell, and a cell has a header of its own that is nothing like a fixed struct. One file with one row is enough to read it byte by byte.

```console runnable
$ cd /home/learner/lab/th && rm -f th.db && sqlite3 th.db "create table th_q (id integer primary key, note text)" "insert into th_q values (1, 'first')" && echo "one file with one row"
one file with one row
```

The first page of a table is at page 2, since page 1 holds the schema. Its first eight bytes are the page header.

```console runnable
$ sqlite3 th.db "select hex(substr(data, 1, 8)) as the_page_header from sqlite_dbpage where pgno = 2"
0D000000010FF600
```

`0D` says a leaf table page. The next two bytes are the first freeblock, zero because nothing has been freed. `0001` is the number of cells. `0FF6` is where the cell content area starts, 4086 in decimal. The last byte is the number of fragmented free bytes.

After the header comes the cell pointer array, and with one cell it is two bytes long.

```console runnable
$ sqlite3 th.db "select hex(substr(data, 9, 2)) as the_only_cell_pointer from sqlite_dbpage where pgno = 2"
0FF6
```

The same 4086. So the cell runs from byte 4087 to the end of the page, which is the last ten bytes.

```console runnable
$ sqlite3 th.db "select hex(substr(data, -16)) as the_last_sixteen_bytes_of_the_page from sqlite_dbpage where pgno = 2"
00000000000008010300176669727374
```

Sixteen bytes counted from the end of a page of 4096, which is the simplest way to reach the content area of a page with one cell in it. Six of them are the zero padding of the gap, and the cell is the last ten.

```console runnable
$ sqlite3 -table th.db "select length(hex(substr(data, -16))) / 2 as bytes, (select * from pragma_page_size) as page_size from sqlite_dbpage where pgno = 2"
+-------+-----------+
| bytes | page_size |
+-------+-----------+
| 16    | 4096      |
+-------+-----------+
```

```console runnable
$ sqlite3 th.db "select hex(substr(data, -10)) as the_cell_itself from sqlite_dbpage where pgno = 2"
08010300176669727374
```

Ten bytes, and every one of them is accounted for. `08` is the total length of the payload. `01` is the row id, which is the key of the cell and is not part of the payload at all. Then the payload: `03` is the length of the record header including itself, `00` and `17` are the two serial types, and `66 69 72 73 74` is the only value.

A serial type is the code that says what a value is and how long it is. 23 is odd and above 13, which means text of length 23 minus 13 over 2.

```console runnable
$ sqlite3 -table th.db "select 23 as the_serial_type_of_the_text, (23 - 13) / 2 as which_means_a_length_of, length(note) as what_the_value_is, hex(note) as the_bytes_at_the_end_of_the_cell from th_q where id = 1"
+-----------------------------+-------------------------+-------------------+----------------------------------+
| the_serial_type_of_the_text | which_means_a_length_of | what_the_value_is | the_bytes_at_the_end_of_the_cell |
+-----------------------------+-------------------------+-------------------+----------------------------------+
| 23                          | 5                       | 5                 | 6669727374                       |
+-----------------------------+-------------------------+-------------------+----------------------------------+
```

Five bytes, which is `first`. And the first column's serial type is 0.

```console runnable
$ sqlite3 -table th.db "select 0 as the_serial_type_of_the_key, 'null' as which_means, id as what_select_returns, (select count(*) from pragma_table_info('th_q') where name = 'id' and pk = 1) as because_it_is_the_primary_key from th_q where id = 1"
+----------------------------+-------------+---------------------+-------------------------------+
| the_serial_type_of_the_key | which_means | what_select_returns | because_it_is_the_primary_key |
+----------------------------+-------------+---------------------+-------------------------------+
| 0                          | null        | 1                   | 1                             |
+----------------------------+-------------+---------------------+-------------------------------+
```

0 means null, and the column is the primary key. An `integer primary key` in that engine is an alias for the row id, so the value is stored once, in the cell's key, and the record writes a null in its place. The id comes back as 1 from a select because the engine substitutes the row id when it reads that column.

That is the whole contrast. Here the header is a fixed 23 bytes of transaction ids and flags, and the types of the columns come from the catalogue. There the header is a list of serial types, one per value, with no transaction ids at all, and the type of a value is in the row.

The consequence is visible from SQL.

```console runnable
$ sqlite3 th.db "create table th_v (v)" "insert into th_v values (1), ('one'), (1.5), (null), (x'00')" && echo "a table whose one column has no type"
a table whose one column has no type
```

```console runnable
$ sqlite3 -table th.db "select rowid, typeof(v) as the_type_in_the_row, length(coalesce(v, '')) as value_length from th_v order by rowid"
+-------+---------------------+--------------+
| rowid | the_type_in_the_row | value_length |
+-------+---------------------+--------------+
| 1     | integer             | 1            |
| 2     | text                | 3            |
| 3     | real                | 3            |
| 4     | null                | 0            |
| 5     | blob                | 1            |
+-------+---------------------+--------------+
```

One column, five rows, five different types, because the type is written in each row's own header. The column's declared type is empty.

```console runnable
$ sqlite3 -table th.db "select name, type from pragma_table_info('th_v')"
+------+------+
| name | type |
+------+------+
| v    |      |
+------+------+
```

And there are no hidden columns to find.

```console runnable
$ sqlite3 -table th.db "select name, type, hidden from pragma_table_xinfo('th_q')"
+------+---------+--------+
| name |  type   | hidden |
+------+---------+--------+
| id   | INTEGER | 0      |
| note | TEXT    | 0      |
+------+---------+--------+
```

The concurrency information that this server keeps in `xmin` and `xmax`, and that MySQL keeps in two hidden columns, that engine keeps outside the row entirely: in the rollback journal or the write ahead log, which hold whole pages rather than row versions. A reader there does not reconstruct a row version from a header; it reads a different copy of the page.

```console runnable
$ sqlite3 th.db "pragma integrity_check" && rm -f th.db && echo "and the file is gone"
ok
and the file is gone
```

## Clearing up

```console runnable
$ cd /home/learner/lab/th && pg_ctl -D $D -m fast stop && rm -rf $D initdb.log lab.log && cd /home/learner/lab && rmdir /home/learner/lab/th && echo "the cluster and the folder are gone"
waiting for server to shut down.... done
server stopped
the cluster and the folder are gone
```

```console runnable
$ pgrep -c postgres
9
[exit 0]
```

```quiz
id: q-th-xmin-xmax
question: "A tuple has t_xmin 755 and t_xmax 0. What does that say about the row?"
options:
  - text: "Transaction 755 inserted it and nobody has deleted or locked it, and whether you can see it depends on whether 755 committed before your snapshot"
    correct: true
    explain: "Those two fields are the whole visibility rule for the tuple. The tuple itself does not know whether 755 committed; a snapshot and the commit log answer that."
  - text: "It is visible to everybody, because xmax is zero"
    why: "An xmax of zero only says nothing has deleted or locked it. If 755 is still running or rolled back, the row is not visible to you."
  - text: "It was inserted 755 transactions ago"
    why: "xmin is an absolute transaction id, not an age. age(xmin) is the function that turns it into a distance from the current counter."
  - text: "It is the 755th row inserted into the table"
    why: "Nothing in the header counts rows. The row's position is its ctid, and the slot number in it is not a creation order either."
```

```quiz
id: q-th-lock-only
question: "A row's xmax is 770 and the row still comes back from a select. How is that possible?"
options:
  - text: "HEAP_XMAX_LOCK_ONLY is set, so transaction 770 only locked the row rather than deleting it"
    correct: true
    explain: "A select for update writes its transaction id into xmax and sets the lock bits. A reader that looked only at xmax, without the mask, would treat a locked row as deleted."
  - text: "Transaction 770 rolled back, so the delete did not happen"
    why: "That is also a reason a row with a non zero xmax is still visible, but the mask in this lesson's reading says HEAP_XMAX_EXCL_LOCK and HEAP_XMAX_LOCK_ONLY, which is a lock."
  - text: "The select is in a snapshot older than 770"
    why: "Possible in general, but the lesson's select ran after the lock committed and still returned the row. The bits are what make that correct."
  - text: "xmax is the number of the transaction that last read the row"
    why: "A read does not write xmax. Only a delete, an update or a row lock does."
```

```quiz
id: q-th-hint-bits
question: "Reading a freshly inserted and committed row with a plain select changes its info mask from 2050 to 2306. Why?"
options:
  - text: "The select had to consult the commit log to decide visibility, and it wrote the answer into the tuple as HEAP_XMIN_COMMITTED so the next reader would not have to"
    correct: true
    explain: "Those four bits are hint bits. They are facts about a transaction, cached in the tuple, set lazily by the first reader that needs them. That is why a select can dirty a page."
  - text: "The select took a lock on the row and recorded it"
    why: "A plain select takes no row lock and writes nothing to xmax. The bit that changed is about xmin."
  - text: "The row was rewritten at a new offset"
    why: "Nothing moved. heap_page_items reports the same slot, the same offset and the same length; only two bytes of the header changed."
  - text: "pageinspect sets the bit when it reads the page"
    why: "heap_page_items reads bytes and does no visibility checking, which is exactly why the bit was still unset before the ordinary select ran."
```

```quiz
id: q-th-null-bitmap
question: "A table has ten integer columns. Inserting a row with one null makes the row four bytes larger than a row with no nulls. Why?"
options:
  - text: "The null saves four bytes of data, and the bitmap needs two bytes, which pushes t_hoff from 24 to 32"
    correct: true
    explain: "Ten bits do not fit in one byte, so the header becomes 23 plus 2 rounded up to 32. Up to eight columns the bitmap fits in the padding that was already there and costs nothing."
  - text: "A null is stored as a four byte sentinel value"
    why: "A null occupies no space in the data at all. That is why the row with a null has four bytes less data."
  - text: "The bitmap is one byte per column"
    why: "It is one bit per column, rounded up to whole bytes, which is why ten columns need two bytes."
  - text: "The row was padded so that every row in the table is the same length"
    why: "Heap tuples are not padded to a common length. The three rows in the lesson's ten column table are 64, 68 and 32 bytes."
```

```quiz
id: q-th-hot-flags
question: "Which pair of flags marks a heap only tuple update?"
options:
  - text: "HEAP_HOT_UPDATED on the old version and HEAP_ONLY_TUPLE on the new one, both in t_infomask2"
    correct: true
    explain: "The old version's forward pointer leads to a tuple no index points at. The old index entry still finds the old slot, and the chain leads from there to the version you want, which is why no index entry had to be written."
  - text: "HEAP_UPDATED on both versions"
    why: "HEAP_UPDATED is in the first mask and is set on the new version of any update, heap only or not. It does not say whether an index entry was written."
  - text: "HEAP_KEYS_UPDATED on the old version and HEAP_UPDATED on the new one"
    why: "That is the shape of an update that changed an indexed column: no HOT chain, a new index entry, and the new version is not heap only."
  - text: "HEAP_XMAX_INVALID on the old version and HEAP_XMIN_COMMITTED on the new one"
    why: "Those are hint bits about the two transaction ids and say nothing about chains."
```

```quiz
id: q-th-hoff
question: "What does t_hoff report?"
options:
  - text: "Where the data starts within the tuple, which is the fixed fields plus the null bitmap, rounded up to an alignment boundary"
    correct: true
    explain: "The fixed fields are 23 bytes. With no bitmap that rounds to 24; with a bitmap of two bytes it rounds to 32. Subtract it from lp_len and you have the size of the data."
  - text: "The offset of the tuple within the page"
    why: "That is lp_off in the line pointer. t_hoff is an offset inside the tuple, not inside the page."
  - text: "The number of bytes the header would take if the tuple had no nulls"
    why: "It reports the actual header of this tuple, bitmap included, which is how a row with a null in a wide table ends up with 32."
  - text: "The size of the whole tuple"
    why: "That is lp_len. For the lesson's two column row they are 24 and 34."
```

```quiz
id: q-th-frozen
question: "A tuple's raw flags include both HEAP_XMIN_COMMITTED and HEAP_XMIN_INVALID. What does that mean?"
options:
  - text: "The tuple is frozen: the two bits together are reserved to mean visible to every transaction, and the function reports HEAP_XMIN_FROZEN as a combined flag"
    correct: true
    explain: "A transaction cannot have both committed and been invalid, so the pair is free to mean something else. A frozen tuple's xmin is never looked up again, which is what makes wraparound survivable."
  - text: "The page is corrupt"
    why: "It is the documented encoding of the frozen state, and vacuum freeze produces it deliberately."
  - text: "The tuple was inserted by a transaction that rolled back and the slot is reusable"
    why: "HEAP_XMIN_INVALID alone means that. The pair means frozen."
  - text: "xmin has been overwritten with the frozen transaction id 2"
    why: "The server did that before version 9.4. Now it sets the bits and leaves the original id in place, which the lesson's reading shows as 755."
```

```quiz
id: q-th-multixact
question: "Two transactions hold a share lock on the same row at the same time. What is in the tuple's xmax?"
options:
  - text: "A multixact id, with HEAP_XMAX_IS_MULTI set, naming a list of transactions and their lock modes in pg_multixact"
    correct: true
    explain: "The field is four bytes and cannot hold two transaction ids, so the server allocates a multixact and puts its id there. pg_get_multixact_members reads the list back."
  - text: "The id of the second locker, overwriting the first"
    why: "That would lose the first lock. The multixact exists exactly so that both are recorded."
  - text: "Zero, because a share lock does not write xmax"
    why: "Any row lock writes xmax. A single share locker writes its own transaction id there with the lock only bit set."
  - text: "The id of the oldest of the two, since that is the one a conflict has to wait for"
    why: "A waiter has to wait for whichever member conflicts with it, which is why the whole list has to be recorded rather than one id."
```

```quiz
id: q-th-other-engines
question: "Where do the other two engines keep what this server keeps in xmin and xmax?"
options:
  - text: "InnoDB keeps a transaction id and a rollback pointer as hidden columns of every record and the old versions in an undo log, and SQLite keeps nothing of the sort in the row at all"
    correct: true
    explain: "There an update overwrites the record in place and writes the old version to the undo log, which the rollback pointer leads to, so there are no dead tuples in the page and a purge thread does the vacuum's job. SQLite's cell header is a list of serial types with no transaction information, and its concurrency control works on whole pages in the journal or the write ahead log."
  - text: "Both keep two transaction ids in the row, as this server does"
    why: "SQLite's row header holds types and lengths only. InnoDB keeps one transaction id, not two, plus a pointer to the previous version."
  - text: "InnoDB keeps them in the secondary indexes and SQLite in its schema table"
    why: "The hidden fields are in the clustered index record. Nothing about versions is in the schema table."
  - text: "Both expose them as system columns the way this server does"
    why: "InnoDB's hidden columns are not selectable; the lesson's reading finds them only as a difference between two counts. SQLite has no hidden columns at all for an ordinary table."
```

## What to remember

A heap tuple header is 23 bytes of fields padded to 24, which is larger than many rows' data.

`t_xmin` is the transaction that inserted the tuple and `t_xmax` is the one that deleted or locked it, both 32 bit, and together they are the whole visibility rule.

`xmin`, `xmax`, `cmin`, `cmax` and `ctid` are system columns on every table, so you can read five of the header's fields without an extension.

A non zero `xmax` does not mean the row is deleted: `HEAP_XMAX_LOCK_ONLY` says the transaction only locked it.

The four hint bits are set lazily by the first reader that has to consult the commit log, which is why a select can dirty a page.

`t_infomask2` holds the column count in its low eleven bits, plus `HEAP_KEYS_UPDATED`, `HEAP_HOT_UPDATED` and `HEAP_ONLY_TUPLE`.

A heap only tuple update writes `HEAP_HOT_UPDATED` on the old version and `HEAP_ONLY_TUPLE` on the new one, and no index entry.

The null bitmap costs nothing up to eight columns and eight bytes above that, so one null in a wide table can make the row larger.

Frozen is not a bit: it is `HEAP_XMIN_COMMITTED` and `HEAP_XMIN_INVALID` together, and the original `xmin` is left in place.

An `xmax` with `HEAP_XMAX_IS_MULTI` is a multixact id, which is a list of transactions and their lock modes in `pg_multixact`.

InnoDB keeps the same information in two hidden columns and the old versions in an undo log, and SQLite keeps none of it in the row at all.

## Practical tasks

```task
id: p-th-header
title: "A tuple header of your own, read field by field"
folder: /home/learner/lab/th-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/th-t1
  cd /home/learner/lab/th-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f header.txt masks.txt nulls.txt cost.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5484 with its socket in the task folder, autovacuum off and an empty log line prefix, with the log going to lab.log.
  2. In header.txt print the port, install pageinspect and print its name, create th1_t with an integer primary key and a text column with autovacuum disabled, read the id the next transaction will get into a shell variable, and insert the rows 1 first and 2 second.
  3. Still in header.txt print the whole header of the first tuple: its length, how far past the counter its xmin is, its xmax, its command id, its forward pointer, both masks, t_hoff, its null bitmap and its oid, with the word none in place of the empty ones. Then a boolean that one transaction inserted both rows and a boolean that the forward pointer is the tuple itself.
  4. Finish header.txt with the same row read through the system columns, which are the address, the transaction past the counter, the deleter, cmin and cmax, then the types of xmin and of the counter function and of ctid, then the header arithmetic with a boolean that it adds up, then two booleans about the shape of the current snapshot.
  5. In masks.txt print the info mask as a number with the hasvarwidth, xmin committed, xmax invalid and hasnull bits picked out, and then the flags by name.
  6. Still in masks.txt create th1_h and insert one row, capture its info mask into a shell variable, print it with a boolean saying whether the commit is hinted yet, run one ordinary count, then print the mask again with the difference and a boolean that the difference is 256. Finish with the column count out of the second mask and a boolean that it matches the table.
  7. In nulls.txt print the two column counts you are about to use, create an eight column table and insert a row with no nulls and a row with one, print lp, the length, t_hoff, the bitmap and the hasnull bit for both, and print how many bytes the null saved with a boolean that t_hoff did not grow. Then do the same with a ten column table and three rows, printing the data size as well, and print how much larger the row with a null is and how much of that was the header, then its flags by name.
  8. In cost.txt print pg_column_size of the row against the line pointer length with a boolean that they agree, a header and data split for all three tables, and the tuple length plus the four bytes of its line pointer. Then stop the cluster, note that in cost.txt, and remove the data directory.
hints:
  - 'heap_page_items prints the header fields raw, and coalesce is the way to turn an empty bitmap or oid into a word'
  - 'Capture a transaction id into a shell variable before the insert and subtract it afterwards, so the reading does not depend on the age of the cluster'
  - 'The hint bit is set only by a statement that has to decide visibility, and heap_page_items is not one of those'
  - 'Eight bits of bitmap fit in the padding that was already there, and nine do not'
solution: |
  cd /home/learner/lab/th-t1
  W=/home/learner/lab/th-t1
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5484 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5484 -d postgres"
  $Q -tAc "select current_setting('port')" > header.txt
  $Q -c "create extension pageinspect" > /dev/null
  $Q -tAc "select extname from pg_extension where extname = 'pageinspect'" >> header.txt
  $Q -c "create table th1_t (id int primary key, note text) with (autovacuum_enabled = false)" >> header.txt
  X=$($Q -tAc "select pg_current_xact_id()")
  $Q -c "insert into th1_t values (1, 'first'), (2, 'second')" >> header.txt
  $Q -tAc "select lp_len, t_xmin::text::bigint - $X as the_insert_is_this_far_past_the_counter, t_xmax as the_deleting_transaction, t_field3 as the_command_id, t_ctid::text as the_forward_pointer, t_infomask2, t_infomask, t_hoff, coalesce(t_bits, 'none') as the_null_bitmap, coalesce(t_oid::text, 'none') as the_oid from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1" >> header.txt
  $Q -tAc "select (select t_xmin from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1) = (select t_xmin from heap_page_items(get_raw_page('th1_t', 0)) where lp = 2) as one_transaction_inserted_both, (select t_ctid from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1)::text = '(0,1)' as the_forward_pointer_is_the_tuple_itself" >> header.txt
  $Q -tAc "select ctid::text as the_address, xmin::text::bigint - $X as the_transaction_past_the_counter, xmax::text as the_deleter, cmin, cmax from th1_t where id = 1" >> header.txt
  $Q -tAc "select pg_typeof(xmin) as the_system_column, pg_typeof(pg_current_xact_id()) as the_counter, pg_typeof(ctid) as the_address from th1_t limit 1" >> header.txt
  $Q -tAc "select 23 as the_fields_are_bytes, 24 as padded_to, t_hoff as what_t_hoff_says, lp_len - t_hoff as the_data, t_hoff + (lp_len - t_hoff) = lp_len as they_add_up from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1" >> header.txt
  $Q -tAc "select pg_current_snapshot()::text ~ '^[0-9]+:[0-9]+:$' as the_snapshot_is_two_numbers_and_an_empty_list, pg_snapshot_xmin(pg_current_snapshot()) = pg_snapshot_xmax(pg_current_snapshot()) as nothing_is_in_progress" >> header.txt
  $Q -tAc "select t_infomask as the_number, (t_infomask & 2) <> 0 as hasvarwidth, (t_infomask & 256) <> 0 as xmin_committed, (t_infomask & 2048) <> 0 as xmax_invalid, (t_infomask & 1) <> 0 as hasnull from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1" > masks.txt
  $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1))" >> masks.txt
  $Q -c "create table th1_h (id int, note text) with (autovacuum_enabled = false)" -c "insert into th1_h values (1, 'a')" >> masks.txt
  M=$($Q -tAc "select t_infomask from heap_page_items(get_raw_page('th1_h', 0)) where lp = 1")
  $Q -tAc "select $M as the_mask_before_any_read, ($M & 256) <> 0 as the_commit_is_hinted_yet" >> masks.txt
  $Q -tAc "select count(*) as rows_read from th1_h" >> masks.txt
  $Q -tAc "select t_infomask as the_mask_after_one_select, t_infomask - $M as the_bits_the_read_added, t_infomask - $M = 256 as which_is_xmin_committed from heap_page_items(get_raw_page('th1_h', 0)) where lp = 1" >> masks.txt
  $Q -tAc "select t_infomask2 as the_second_mask, t_infomask2 & 2047 as the_column_count, t_infomask2 & 2047 = (select count(*) from pg_attribute where attrelid = 'th1_t'::regclass and attnum > 0) as it_matches_the_table from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1" >> masks.txt
  $Q -tAc "select 8 as columns_in_the_narrow_table, 10 as columns_in_the_wide_one" > nulls.txt
  $Q -c "create table th1_n8 (c1 int, c2 int, c3 int, c4 int, c5 int, c6 int, c7 int, c8 int) with (autovacuum_enabled = false)" -c "insert into th1_n8 values (1, 2, 3, 4, 5, 6, 7, 8)" -c "insert into th1_n8 values (1, 2, 3, 4, 5, 6, 7, null)" >> nulls.txt
  $Q -tAc "select lp, lp_len, t_hoff, coalesce(t_bits, 'none') as the_bitmap, (t_infomask & 1) <> 0 as hasnull from heap_page_items(get_raw_page('th1_n8', 0)) order by lp" >> nulls.txt
  $Q -tAc "select (select lp_len from heap_page_items(get_raw_page('th1_n8', 0)) where lp = 1) - (select lp_len from heap_page_items(get_raw_page('th1_n8', 0)) where lp = 2) as the_null_saved_this_many_bytes, (select t_hoff from heap_page_items(get_raw_page('th1_n8', 0)) where lp = 2) = 24 as the_bitmap_was_free" >> nulls.txt
  $Q -c "create table th1_n10 (c1 int, c2 int, c3 int, c4 int, c5 int, c6 int, c7 int, c8 int, c9 int, c10 int) with (autovacuum_enabled = false)" -c "insert into th1_n10 values (1, 2, 3, 4, 5, 6, 7, 8, 9, 10)" -c "insert into th1_n10 values (1, 2, 3, 4, 5, 6, 7, 8, 9, null)" -c "insert into th1_n10 values (null, null, null, null, null, null, null, null, null, null)" >> nulls.txt
  $Q -tAc "select lp, lp_len, t_hoff, coalesce(t_bits, 'none') as the_bitmap, coalesce(length(t_bits)::text, 'none') as bits_printed, lp_len - t_hoff as the_data from heap_page_items(get_raw_page('th1_n10', 0)) order by lp" >> nulls.txt
  $Q -tAc "select (select lp_len from heap_page_items(get_raw_page('th1_n10', 0)) where lp = 2) - (select lp_len from heap_page_items(get_raw_page('th1_n10', 0)) where lp = 1) as the_row_with_a_null_is_larger_by, (select t_hoff from heap_page_items(get_raw_page('th1_n10', 0)) where lp = 2) - (select t_hoff from heap_page_items(get_raw_page('th1_n10', 0)) where lp = 1) as because_the_header_grew_by" >> nulls.txt
  $Q -c "select raw_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th1_n10', 0)) where lp = 2), (select t_infomask2 from heap_page_items(get_raw_page('th1_n10', 0)) where lp = 2))" >> nulls.txt
  $Q -tAc "select pg_column_size(t.*) as what_sql_says_the_row_takes, (select lp_len from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1) as what_the_line_pointer_says, pg_column_size(t.*) = (select lp_len from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1) as they_agree from th1_t t where id = 1" > cost.txt
  $Q -tAc "select 'th1_t' as tab, (select t_hoff from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1) as header, (select lp_len - t_hoff from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1) as data union all select 'th1_n8', (select t_hoff from heap_page_items(get_raw_page('th1_n8', 0)) where lp = 1), (select lp_len - t_hoff from heap_page_items(get_raw_page('th1_n8', 0)) where lp = 1) union all select 'th1_n10', (select t_hoff from heap_page_items(get_raw_page('th1_n10', 0)) where lp = 2), (select lp_len - t_hoff from heap_page_items(get_raw_page('th1_n10', 0)) where lp = 2)" >> cost.txt
  $Q -tAc "select lp_len as the_tuple, 4 as the_line_pointer, lp_len + 4 as what_one_row_costs_in_the_page from heap_page_items(get_raw_page('th1_t', 0)) where lp = 1" >> cost.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> cost.txt
  rm -rf pgd
checks:
  - name: "the header field by field"
    run: cd /home/learner/lab/th-t1 && test -s header.txt && cat header.txt
    expect: |
      5484
      pageinspect
      CREATE TABLE
      INSERT 0 2
      34|1|0|0|(0,1)|2|2050|24|none|none
      t|t
      (0,1)|1|0|0|0
      xid|xid8|tid
      23|24|24|10|t
      t|t
  - name: "the masks and the hint bits"
    run: cd /home/learner/lab/th-t1 && test -s masks.txt && cat masks.txt
    expect: |
      2306|t|t|t|f
                              raw_flags                         | combined_flags 
      ----------------------------------------------------------+----------------
       {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID} | {}
      (1 row)

      CREATE TABLE
      INSERT 0 1
      2050|f
      1
      2306|256|t
      2|2|t
  - name: "the null bitmap"
    run: cd /home/learner/lab/th-t1 && test -s nulls.txt && cat nulls.txt
    expect: |
      8|10
      CREATE TABLE
      INSERT 0 1
      INSERT 0 1
      1|56|24|none|f
      2|52|24|11111110|t
      4|t
      CREATE TABLE
      INSERT 0 1
      INSERT 0 1
      INSERT 0 1
      1|64|24|none|none|40
      2|68|32|1111111110000000|16|36
      3|32|32|0000000000000000|16|0
      4|8
                  raw_flags             
      ----------------------------------
       {HEAP_HASNULL,HEAP_XMAX_INVALID}
      (1 row)
  - name: "what a row costs"
    run: cd /home/learner/lab/th-t1 && test -s cost.txt && cat cost.txt
    expect: |
      34|34|t
      th1_t|24|10
      th1_n8|24|32
      th1_n10|32|36
      34|4|38
      the cluster is stopped
```

```task
id: p-th-flags
title: "Every flag a row can carry"
folder: /home/learner/lab/th-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/th-t2
  cd /home/learner/lab/th-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f delete.txt chain.txt freeze.txt multi.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5485 with its socket in the task folder, autovacuum off and an empty log line prefix, and install pageinspect.
  2. In delete.txt print the port and the extension name, create th2_d with four rows and read it once so that the hint bits are set, print the row count, then delete the row with id 1 and print for the first two slots the slot number, a boolean that the xmax is set, how far after the inserter the writer is or the words no writer, the forward pointer, the mask and the length.
  3. Still in delete.txt print the flags of the deleted tuple by name, then lock the row with id 2 for update and print its mask with the exclusive lock and lock only bits picked out, its flags by name, a count proving the row is still there, and the lock only bit of both slots side by side.
  4. In chain.txt update the note of the row with id 3 and print the forward pointer and both masks of the old and the new version, then both sets of flags by name with a label saying which is which.
  5. Still in chain.txt update the id of the row with id 4 and do the same for that pair, then print the forward pointer of every slot with a boolean saying whether it points at itself, and finish with every flag of the second mask over the whole page.
  6. In freeze.txt print vacuum_freeze_min_age, create th2_f with one row and read it once, capture its mask and its xmin into shell variables, and print the mask with the two xmin bits picked out.
  7. Still in freeze.txt run vacuum freeze, print the mask with the bit the freeze added and a boolean that both bits are set now, print the flags by name so that the combined one shows, print two booleans about whether xmin was left alone or overwritten with 2, and finish with the age of the relation freeze horizon, the multixact horizon and a boolean that the horizon is past our tuple.
  8. In multi.txt create th2_m with one row, send a transaction into the background that takes a share lock on it and holds it, wait until a transaction id lock appears and print the count, take a second share lock in the foreground, and print the xmax with the multi and lock only bits, the flags by name, the members of the multixact with how many modes they hold, and a count proving the row is alive. Then wait for the first locker to finish, insert and delete a row in one transaction in th2_c, print a boolean that one transaction did both with the combo index and the combocid bit, print its flags by name, stop the cluster and remove the data directory.
hints:
  - 'A reading that subtracts one transaction id from another has to say something else when the field is zero'
  - 'The second mask is the one with the keys updated, hot updated and heap only tuple bits in it'
  - 'Frozen is two raw bits together, so it shows in the combined flags column rather than as a flag of its own'
  - 'Two share locks on one row need both transactions recorded, and pg_get_multixact_members reads the list back'
solution: |
  cd /home/learner/lab/th-t2
  W=/home/learner/lab/th-t2
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5485 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5485 -d postgres"
  $Q -tAc "select current_setting('port')" > delete.txt
  $Q -c "create extension pageinspect" > /dev/null
  $Q -tAc "select extname from pg_extension where extname = 'pageinspect'" >> delete.txt
  $Q -c "create table th2_d (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into th2_d select g, 'row ' || g from generate_series(1, 4) g" -c "select count(*) from th2_d" > /dev/null
  $Q -tAc "select count(*) as rows_inserted_and_read_once from th2_d" >> delete.txt
  $Q -c "delete from th2_d where id = 1" >> delete.txt
  $Q -tAc "select lp, t_xmax <> 0 as the_xmax_is_set, case when t_xmax <> 0 then (t_xmax::text::bigint - t_xmin::text::bigint)::text else 'no writer' end as the_writer_is_this_far_after_the_inserter, t_ctid::text as the_forward_pointer, t_infomask, lp_len from heap_page_items(get_raw_page('th2_d', 0)) where lp in (1, 2) order by lp" >> delete.txt
  $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_d', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th2_d', 0)) where lp = 1))" >> delete.txt
  $Q -c "select id from th2_d where id = 2 for update" > /dev/null
  $Q -tAc "select lp, t_xmax <> 0 as the_xmax_is_set, t_infomask as the_mask, (t_infomask & 64) <> 0 as excl_lock, (t_infomask & 128) <> 0 as lock_only from heap_page_items(get_raw_page('th2_d', 0)) where lp = 2" >> delete.txt
  $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_d', 0)) where lp = 2), (select t_infomask2 from heap_page_items(get_raw_page('th2_d', 0)) where lp = 2))" >> delete.txt
  $Q -tAc "select count(*) as the_locked_row_is_still_there from th2_d where id = 2" >> delete.txt
  $Q -tAc "select (select (t_infomask & 128) <> 0 from heap_page_items(get_raw_page('th2_d', 0)) where lp = 1) as the_deleted_row_has_lock_only, (select (t_infomask & 128) <> 0 from heap_page_items(get_raw_page('th2_d', 0)) where lp = 2) as and_the_locked_one_does" >> delete.txt
  $Q -c "update th2_d set note = 'changed' where id = 3" > /dev/null
  $Q -tAc "select lp, t_ctid::text as the_forward_pointer, t_infomask2, t_infomask from heap_page_items(get_raw_page('th2_d', 0)) where lp in (3, 5) order by lp" > chain.txt
  $Q -c "select 'the old version' as which, raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_d', 0)) where lp = 3), (select t_infomask2 from heap_page_items(get_raw_page('th2_d', 0)) where lp = 3))" >> chain.txt
  $Q -c "select 'the new version' as which, raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_d', 0)) where lp = 5), (select t_infomask2 from heap_page_items(get_raw_page('th2_d', 0)) where lp = 5))" >> chain.txt
  $Q -c "update th2_d set id = 40 where id = 4" > /dev/null
  $Q -tAc "select lp, t_ctid::text as the_forward_pointer, t_infomask2, t_infomask from heap_page_items(get_raw_page('th2_d', 0)) where lp in (4, 6) order by lp" >> chain.txt
  $Q -c "select 'the old version of the key update' as which, raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_d', 0)) where lp = 4), (select t_infomask2 from heap_page_items(get_raw_page('th2_d', 0)) where lp = 4))" >> chain.txt
  $Q -c "select 'the new version of the key update' as which, raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_d', 0)) where lp = 6), (select t_infomask2 from heap_page_items(get_raw_page('th2_d', 0)) where lp = 6))" >> chain.txt
  $Q -tAc "select lp, t_ctid::text as the_forward_pointer, t_ctid = ('(0,' || lp || ')')::tid as it_points_at_itself from heap_page_items(get_raw_page('th2_d', 0)) order by lp" >> chain.txt
  $Q -tAc "select lp, t_infomask2 as the_number, t_infomask2 & 2047 as columns, (t_infomask2 & 8192) <> 0 as keys_updated, (t_infomask2 & 16384) <> 0 as hot_updated, (t_infomask2 & 32768) <> 0 as heap_only from heap_page_items(get_raw_page('th2_d', 0)) order by lp" >> chain.txt
  $Q -tAc "select setting as vacuum_freeze_min_age from pg_settings where name = 'vacuum_freeze_min_age'" > freeze.txt
  $Q -c "create table th2_f (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into th2_f values (1, 'first')" -c "select count(*) from th2_f" > /dev/null
  G=$($Q -tAc "select t_infomask from heap_page_items(get_raw_page('th2_f', 0)) where lp = 1")
  V=$($Q -tAc "select t_xmin from heap_page_items(get_raw_page('th2_f', 0)) where lp = 1")
  $Q -tAc "select $G as the_mask_before_the_freeze, ($G & 256) <> 0 as xmin_committed, ($G & 512) <> 0 as xmin_invalid" >> freeze.txt
  $Q -c "vacuum freeze th2_f" >> freeze.txt
  $Q -tAc "select t_infomask as the_mask_after_the_freeze, t_infomask - $G as the_bit_the_freeze_added, (t_infomask & 256) <> 0 and (t_infomask & 512) <> 0 as both_bits_are_set_now from heap_page_items(get_raw_page('th2_f', 0)) where lp = 1" >> freeze.txt
  $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_f', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th2_f', 0)) where lp = 1))" >> freeze.txt
  $Q -tAc "select t_xmin::text::bigint = $V as xmin_was_left_alone, t_xmin::text::bigint = 2 as or_overwritten_with_the_frozen_id from heap_page_items(get_raw_page('th2_f', 0)) where lp = 1" >> freeze.txt
  $Q -tAc "select age(relfrozenxid) as transactions_since_the_horizon, relminmxid::text as the_multixact_horizon, relfrozenxid::text::bigint > $V as the_horizon_is_past_our_tuple from pg_class where oid = 'th2_f'::regclass" >> freeze.txt
  $Q -c "create table th2_m (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into th2_m values (1, 'locked')" -c "select count(*) from th2_m" > /dev/null
  $Q -tAc "select count(*) as one_row_to_lock_twice from th2_m" > multi.txt
  ($Q -c "begin; select id from th2_m where id = 1 for share; select pg_sleep(12); commit" > /dev/null 2>&1 &)
  N=0; while [ $N -lt 60 ]; do if [ "$($Q -tAc "select count(*) from pg_locks where locktype = 'transactionid' and mode = 'ExclusiveLock'")" -gt 0 ]; then break; fi; N=$((N+1)); done
  $Q -tAc "select count(*) as the_first_locker_is_holding_its_transaction from pg_locks where locktype = 'transactionid' and mode = 'ExclusiveLock'" >> multi.txt
  $Q -c "select id from th2_m where id = 1 for share" > /dev/null
  $Q -tAc "select t_xmax::text as the_xmax, t_infomask as the_mask, (t_infomask & 4096) <> 0 as xmax_is_multi, (t_infomask & 128) <> 0 as lock_only from heap_page_items(get_raw_page('th2_m', 0)) where lp = 1" >> multi.txt
  $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_m', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th2_m', 0)) where lp = 1))" >> multi.txt
  $Q -tAc "select count(*) as members, count(distinct mode) as modes, min(mode) as the_mode from pg_get_multixact_members((select t_xmax from heap_page_items(get_raw_page('th2_m', 0)) where lp = 1)::text::xid)" >> multi.txt
  $Q -tAc "select count(*) as the_row_is_alive from th2_m where id = 1" >> multi.txt
  N=0; while [ $N -lt 120 ]; do if [ "$($Q -tAc "select count(*) from pg_stat_activity where query like 'begin; select id from th2_m%'")" -eq 0 ]; then break; fi; N=$((N+1)); done
  $Q -c "create table th2_c (id int, note text) with (autovacuum_enabled = false)" -c "begin; insert into th2_c values (1, 'gone'); delete from th2_c where id = 1; commit" > /dev/null
  $Q -tAc "select t_xmin = t_xmax as one_transaction_did_both, t_field3 as the_combo_index, (t_infomask & 32) <> 0 as combocid from heap_page_items(get_raw_page('th2_c', 0)) where lp = 1" >> multi.txt
  $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('th2_c', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('th2_c', 0)) where lp = 1))" >> multi.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> multi.txt
  rm -rf pgd
checks:
  - name: "a delete and a lock"
    run: cd /home/learner/lab/th-t2 && test -s delete.txt && cat delete.txt
    expect: |
      5485
      pageinspect
      4
      DELETE 1
      1|t|1|(0,1)|258|34
      2|f|no writer|(0,2)|2306|34
                              raw_flags                         | combined_flags 
      ----------------------------------------------------------+----------------
       {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED} | {}
      (1 row)

      2|t|450|t|t
                                                  raw_flags                                             | combined_flags 
      --------------------------------------------------------------------------------------------------+----------------
       {HEAP_HASVARWIDTH,HEAP_XMAX_EXCL_LOCK,HEAP_XMAX_LOCK_ONLY,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED} | {}
      (1 row)

      1
      f|t
  - name: "the chain flags"
    run: cd /home/learner/lab/th-t2 && test -s chain.txt && cat chain.txt
    expect: |
      3|(0,5)|16386|258
      5|(0,5)|32770|10242
            which      |                        raw_flags                        | combined_flags 
      -----------------+---------------------------------------------------------+----------------
       the old version | {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_HOT_UPDATED} | {}
      (1 row)

            which      |                             raw_flags                             | combined_flags 
      -----------------+-------------------------------------------------------------------+----------------
       the new version | {HEAP_HASVARWIDTH,HEAP_XMAX_INVALID,HEAP_UPDATED,HEAP_ONLY_TUPLE} | {}
      (1 row)

      4|(0,6)|8194|258
      6|(0,6)|2|10242
                     which               |                        raw_flags                         | combined_flags 
      -----------------------------------+----------------------------------------------------------+----------------
       the old version of the key update | {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_KEYS_UPDATED} | {}
      (1 row)

                     which               |                     raw_flags                     | combined_flags 
      -----------------------------------+---------------------------------------------------+----------------
       the new version of the key update | {HEAP_HASVARWIDTH,HEAP_XMAX_INVALID,HEAP_UPDATED} | {}
      (1 row)

      1|(0,1)|t
      2|(0,2)|t
      3|(0,5)|f
      4|(0,6)|f
      5|(0,5)|t
      6|(0,6)|t
      1|8194|2|t|f|f
      2|8194|2|t|f|f
      3|16386|2|f|t|f
      4|8194|2|t|f|f
      5|32770|2|f|f|t
      6|2|2|f|f|f
  - name: "freezing"
    run: cd /home/learner/lab/th-t2 && test -s freeze.txt && cat freeze.txt
    expect: |
      50000000
      2306|t|f
      VACUUM
      2818|512|t
                                       raw_flags                                  |   combined_flags   
      ----------------------------------------------------------------------------+--------------------
       {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMIN_INVALID,HEAP_XMAX_INVALID} | {HEAP_XMIN_FROZEN}
      (1 row)

      t|f
      0|1|t
  - name: "a multixact and a combo command id"
    run: cd /home/learner/lab/th-t2 && test -s multi.txt && cat multi.txt
    expect: |
      1
      1
      1|4562|t|t
                                                              raw_flags                                                        |    combined_flags    
      -------------------------------------------------------------------------------------------------------------------------+----------------------
       {HEAP_HASVARWIDTH,HEAP_XMAX_KEYSHR_LOCK,HEAP_XMAX_EXCL_LOCK,HEAP_XMAX_LOCK_ONLY,HEAP_XMIN_COMMITTED,HEAP_XMAX_IS_MULTI} | {HEAP_XMAX_SHR_LOCK}
      (1 row)

      2|1|sh
      1
      t|0|t
                           raw_flags                      | combined_flags 
      ----------------------------------------------------+----------------
       {HEAP_HASVARWIDTH,HEAP_COMBOCID,HEAP_KEYS_UPDATED} | {}
      (1 row)

      the cluster is stopped
```

```task
id: p-th-engines
title: "The other two engines and the bytes of a row"
folder: /home/learner/lab/th-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/th-t3
  cd /home/learner/lab/th-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f mysqlcols.txt cell.txt types.txt compare.txt initdb.log lab.log th3.db
  mysql learner -e "drop table if exists th3_m1" > /dev/null 2>&1
  mysql learner -e "drop table if exists th3_m2" > /dev/null 2>&1
goal: |
  1. In mysqlcols.txt print the InnoDB page size, create th3_m1 with an integer primary key and a varchar of forty and th3_m2 with the same two columns and no key, both InnoDB, and print the name, the column count, the row format and the instant column count of both.
  2. Still in mysqlcols.txt join the tables view to the columns view to print how many columns each table declares and how many the engine adds, print the engine's own type codes and lengths for the table with the key, print the live transaction count and the number of columns whose name mentions a transaction, then drop both tables and print a count proving that nothing of yours is left.
  3. In cell.txt make an SQLite file with a table of one row, and print the first eight bytes of page two, the two bytes of the cell pointer, the last sixteen bytes of the page and the last ten.
  4. Finish cell.txt with the size of the cell against the page size and the page count, then the serial type of the text with the length it means and the value and its bytes, then the serial type of the key with what it means and what a select returns and a count proving it is the primary key, then the three parts of the payload with the byte the cell starts with.
  5. In types.txt insert five values of five different types into one column with no declared type and print the row id, the type in each row and the length of each value, then the number of distinct types in that one column.
  6. Finish types.txt with the declared type of that column, the column list of the first table with its hidden flag, a count of hidden columns and an integrity check.
  7. In compare.txt make a cluster of your own in pgd on port 5486 with its socket in the task folder, install pageinspect, create th3_t with one row and print the header size, the data size and the tuple size.
  8. Finish compare.txt with a two row comparison naming each engine, its row header size and what is in it, then a boolean that the fixed header is the larger with what a ten byte row costs beyond its data, then a count of the system columns that carry version information. Then stop the cluster, remove the data directory and the SQLite file, and note both in compare.txt.
hints:
  - 'The tables view counts the hidden columns and the columns view does not list them, so the difference is the answer'
  - 'A negative start in substr counts from the end of the blob, which is where the cells of a page are'
  - 'A serial type that is odd and above 13 is text, and the length is the code minus 13 over 2'
  - 'An integer primary key in that engine is an alias for the row id, so the record stores a null in its place'
solution: |
  cd /home/learner/lab/th-t3
  mysql learner -N -e "select @@innodb_page_size as the_page_size" > mysqlcols.txt
  mysql learner -e "create table th3_m1 (id int primary key, note varchar(40)) engine = innodb" >> mysqlcols.txt
  mysql learner -e "create table th3_m2 (id int, note varchar(40)) engine = innodb" >> mysqlcols.txt
  mysql learner -t -e "select name, n_cols, row_format, instant_cols from information_schema.innodb_tables where name like 'learner/th3_m%' order by name" >> mysqlcols.txt
  mysql learner -t -e "select t.name, t.n_cols, count(c.name) as columns_the_view_lists, t.n_cols - count(c.name) as hidden from information_schema.innodb_tables t join information_schema.innodb_columns c on c.table_id = t.table_id where t.name like 'learner/th3_m%' group by t.name, t.n_cols order by t.name" >> mysqlcols.txt
  mysql learner -t -e "select name, pos, mtype, len from information_schema.innodb_columns where table_id = (select table_id from information_schema.innodb_tables where name = 'learner/th3_m1') order by pos" >> mysqlcols.txt
  mysql learner -t -e "select count(*) as live_transactions from information_schema.innodb_trx" >> mysqlcols.txt
  mysql learner -t -e "select count(*) as columns_whose_name_mentions_a_transaction from information_schema.columns where table_schema = 'learner' and table_name like 'th3_m%' and column_name like '%trx%'" >> mysqlcols.txt
  mysql learner -e "drop table th3_m1" >> mysqlcols.txt
  mysql learner -e "drop table th3_m2" >> mysqlcols.txt
  mysql learner -t -e "select count(*) as tables_of_mine_left from information_schema.tables where table_schema = 'learner' and table_name like 'th3_m%'" >> mysqlcols.txt
  rm -f th3.db
  sqlite3 th3.db "create table th3_q (id integer primary key, note text)" "insert into th3_q values (1, 'first')"
  sqlite3 th3.db "select hex(substr(data, 1, 8)) as the_page_header from sqlite_dbpage where pgno = 2" > cell.txt
  sqlite3 th3.db "select hex(substr(data, 9, 2)) as the_cell_pointer from sqlite_dbpage where pgno = 2" >> cell.txt
  sqlite3 th3.db "select hex(substr(data, -16)) as the_last_sixteen_bytes from sqlite_dbpage where pgno = 2" >> cell.txt
  sqlite3 th3.db "select hex(substr(data, -10)) as the_cell_itself from sqlite_dbpage where pgno = 2" >> cell.txt
  sqlite3 -table th3.db "select length(hex(substr(data, -10))) / 2 as the_cell_is_bytes, (select * from pragma_page_size) as the_page_is_bytes, (select * from pragma_page_count) as pages from sqlite_dbpage where pgno = 2" >> cell.txt
  sqlite3 -table th3.db "select 23 as the_serial_type_of_the_text, (23 - 13) / 2 as which_means_a_length_of, length(note) as what_the_value_is, hex(note) as the_bytes_at_the_end from th3_q where id = 1" >> cell.txt
  sqlite3 -table th3.db "select 0 as the_serial_type_of_the_key, 'null' as which_means, id as what_select_returns, (select count(*) from pragma_table_info('th3_q') where name = 'id' and pk = 1) as because_it_is_the_primary_key from th3_q where id = 1" >> cell.txt
  sqlite3 -table th3.db "select 3 as the_record_header_is_bytes, 5 as the_values_are_bytes, 3 + 5 as the_payload_is, (select hex(substr(data, -10, 1)) from sqlite_dbpage where pgno = 2) as what_the_cell_starts_with" >> cell.txt
  sqlite3 th3.db "create table th3_v (v)" "insert into th3_v values (1), ('one'), (1.5), (null), (x'00')"
  sqlite3 -table th3.db "select rowid, typeof(v) as the_type_in_the_row, length(coalesce(v, '')) as value_length from th3_v order by rowid" > types.txt
  sqlite3 -table th3.db "select count(distinct typeof(v)) as distinct_types_in_one_column from th3_v" >> types.txt
  sqlite3 -table th3.db "select name, type as the_declared_type from pragma_table_info('th3_v')" >> types.txt
  sqlite3 -table th3.db "select name, type, hidden from pragma_table_xinfo('th3_q')" >> types.txt
  sqlite3 -table th3.db "select count(*) as hidden_columns from pragma_table_xinfo('th3_q') where hidden <> 0" >> types.txt
  sqlite3 th3.db "pragma integrity_check" >> types.txt
  W=/home/learner/lab/th-t3
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5486 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5486 -d postgres"
  $Q -tAc "select current_setting('port')" > compare.txt
  $Q -c "create extension pageinspect" > /dev/null
  $Q -c "create table th3_t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into th3_t values (1, 'first')" > /dev/null
  $Q -tAc "select t_hoff as the_header_is_bytes, lp_len - t_hoff as the_data_is_bytes, lp_len as the_tuple_is_bytes from heap_page_items(get_raw_page('th3_t', 0)) where lp = 1" >> compare.txt
  $Q -tAc "select 'postgres' as engine, (select t_hoff from heap_page_items(get_raw_page('th3_t', 0)) where lp = 1) as row_header_bytes, 'two transaction ids, two masks, a forward pointer, an offset' as what_is_in_it union all select 'sqlite', 3, 'a length and one serial type per value'" >> compare.txt
  $Q -tAc "select (select t_hoff from heap_page_items(get_raw_page('th3_t', 0)) where lp = 1) > 3 as the_fixed_header_is_larger, (select lp_len from heap_page_items(get_raw_page('th3_t', 0)) where lp = 1) - 10 as and_a_ten_byte_row_costs_this_much_more_than_its_data" >> compare.txt
  $Q -tAc "select count(*) as system_columns_that_carry_version_information from pg_attribute where attrelid = 'th3_t'::regclass and attname in ('xmin', 'xmax', 'cmin', 'cmax')" >> compare.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> compare.txt
  rm -rf pgd
  rm -f th3.db
  echo "and the sqlite file is gone" >> compare.txt
checks:
  - name: "the hidden columns"
    run: cd /home/learner/lab/th-t3 && test -s mysqlcols.txt && cat mysqlcols.txt
    expect: |
      16384
      +----------------+--------+------------+--------------+
      | name           | n_cols | row_format | instant_cols |
      +----------------+--------+------------+--------------+
      | learner/th3_m1 |      5 | Dynamic    |            0 |
      | learner/th3_m2 |      5 | Dynamic    |            0 |
      +----------------+--------+------------+--------------+
      +----------------+--------+------------------------+--------+
      | name           | n_cols | columns_the_view_lists | hidden |
      +----------------+--------+------------------------+--------+
      | learner/th3_m1 |      5 |                      2 |      3 |
      | learner/th3_m2 |      5 |                      2 |      3 |
      +----------------+--------+------------------------+--------+
      +------+-----+-------+-----+
      | name | pos | mtype | len |
      +------+-----+-------+-----+
      | id   |   0 |     6 |   4 |
      | note |   1 |    12 | 160 |
      +------+-----+-------+-----+
      +-------------------+
      | live_transactions |
      +-------------------+
      |                 0 |
      +-------------------+
      +-------------------------------------------+
      | columns_whose_name_mentions_a_transaction |
      +-------------------------------------------+
      |                                         0 |
      +-------------------------------------------+
      +---------------------+
      | tables_of_mine_left |
      +---------------------+
      |                   0 |
      +---------------------+
  - name: "one cell byte by byte"
    run: cd /home/learner/lab/th-t3 && test -s cell.txt && cat cell.txt
    expect: |
      0D000000010FF600
      0FF6
      00000000000008010300176669727374
      08010300176669727374
      +-------------------+-------------------+-------+
      | the_cell_is_bytes | the_page_is_bytes | pages |
      +-------------------+-------------------+-------+
      | 10                | 4096              | 2     |
      +-------------------+-------------------+-------+
      +-----------------------------+-------------------------+-------------------+----------------------+
      | the_serial_type_of_the_text | which_means_a_length_of | what_the_value_is | the_bytes_at_the_end |
      +-----------------------------+-------------------------+-------------------+----------------------+
      | 23                          | 5                       | 5                 | 6669727374           |
      +-----------------------------+-------------------------+-------------------+----------------------+
      +----------------------------+-------------+---------------------+-------------------------------+
      | the_serial_type_of_the_key | which_means | what_select_returns | because_it_is_the_primary_key |
      +----------------------------+-------------+---------------------+-------------------------------+
      | 0                          | null        | 1                   | 1                             |
      +----------------------------+-------------+---------------------+-------------------------------+
      +----------------------------+----------------------+----------------+---------------------------+
      | the_record_header_is_bytes | the_values_are_bytes | the_payload_is | what_the_cell_starts_with |
      +----------------------------+----------------------+----------------+---------------------------+
      | 3                          | 5                    | 8              | 08                        |
      +----------------------------+----------------------+----------------+---------------------------+
  - name: "a type per row"
    run: cd /home/learner/lab/th-t3 && test -s types.txt && cat types.txt
    expect: |
      +-------+---------------------+--------------+
      | rowid | the_type_in_the_row | value_length |
      +-------+---------------------+--------------+
      | 1     | integer             | 1            |
      | 2     | text                | 3            |
      | 3     | real                | 3            |
      | 4     | null                | 0            |
      | 5     | blob                | 1            |
      +-------+---------------------+--------------+
      +------------------------------+
      | distinct_types_in_one_column |
      +------------------------------+
      | 5                            |
      +------------------------------+
      +------+-------------------+
      | name | the_declared_type |
      +------+-------------------+
      | v    |                   |
      +------+-------------------+
      +------+---------+--------+
      | name |  type   | hidden |
      +------+---------+--------+
      | id   | INTEGER | 0      |
      | note | TEXT    | 0      |
      +------+---------+--------+
      +----------------+
      | hidden_columns |
      +----------------+
      | 0              |
      +----------------+
      ok
  - name: "the two headers side by side"
    run: cd /home/learner/lab/th-t3 && test -s compare.txt && cat compare.txt
    expect: |
      5486
      24|10|34
      postgres|24|two transaction ids, two masks, a forward pointer, an offset
      sqlite|3|a length and one serial type per value
      t|24
      4
      the cluster is stopped
      and the sqlite file is gone
```
