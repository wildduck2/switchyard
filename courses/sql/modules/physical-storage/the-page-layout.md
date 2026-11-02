---
id: the-page-layout
title: "The page layout"
summary: "Read a page header, its line pointer array and its tuples with pageinspect, and watch a delete, a vacuum and a HOT update change them."
minutes: 45
objectives:
  - "Read the nine fields of a heap page header and account for all 8192 bytes."
  - "Read the line pointer array, and say what each lp_flags value means."
  - "Say what a vacuum, a prune and a redirect do to a page."
  - "Read a btree page and a free space map page, and say what the other two engines put in a page."
---

The last lesson found the file. This one opens it.

A relation file is nothing but pages laid end to end, every page exactly `block_size` bytes, every page self describing. The server never reads less than a page and never writes less than a page. A row lives inside one page, an index entry lives inside one page, and the address the whole system uses to find a row is a page number and a slot number inside that page.

That is the shape worth holding on to, because it explains things you have already met from the outside. It is why a sequential scan counts blocks rather than rows, why `ctid` prints as a pair, why a row that grows can stop fitting where it was, and why free space inside a page is not the same thing as free space in the file. [[explain-and-the-planner]] counts these pages, [[mvcc-and-vacuum]] cleans them, and this lesson reads one.

## The lab

The pages we read belong to a cluster of our own, so nothing anybody else does can move a byte under us.

```console runnable
$ mkdir -p /home/learner/lab/pl && cd /home/learner/lab/pl && echo "a folder of our own"
a folder of our own
```

```console runnable
$ W=/home/learner/lab/pl && D=$W/pgd && initdb -D $D -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && echo "initdb exit $?"
initdb exit 0
```

```console runnable
$ pg_ctl -D $D -l $W/lab.log -o "-p 5494 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start
waiting for server to start.... done
server started
```

```console runnable
$ Q="psql -w -X -h $W -p 5494 -d postgres" && $Q -tAc "select current_setting('port')"
5494
```

Autovacuum is off in this cluster. That matters more here than anywhere else in the course: a vacuum rewrites the inside of a page, and a reading taken while autovacuum was working would not be reproducible.

## pageinspect

Nothing in core SQL will show you a page. The function that does is in `pageinspect`, one of the modules shipped with the server and described in [[the-supplied-modules]]. We install it and `pgstattuple` and `pg_freespacemap` in the same statement list.

```console runnable
$ $Q -c "create extension pageinspect" -c "create extension pgstattuple" -c "create extension pg_freespacemap"
CREATE EXTENSION
CREATE EXTENSION
CREATE EXTENSION
```

```console runnable
$ $Q -tAc "select extname, extversion from pg_extension order by 1"
pageinspect|1.13
pg_freespacemap|1.3
pgstattuple|1.5
plpgsql|1.0
```

Three extensions and `plpgsql`, which `initdb` installs in every database. `pageinspect` is at version 1.13, which is the version shipped with the server we are running.

```console runnable
$ $Q -tAc "select count(*) from pg_proc where pronamespace = 'public'::regnamespace and oid in (select objid from pg_depend where refobjid = (select oid from pg_extension where extname = 'pageinspect') and classid = 'pg_proc'::regclass)"
31
```

Thirty one functions, all created in `public` because that is the schema we were in. They divide by access method: a handful for a heap page, a dozen for btree, and a few each for GIN, GiST, BRIN, hash and the free space map. Four of them do all the work in this lesson.

```console runnable
$ $Q -c "select p.proname, pg_get_function_result(p.oid) as returns from pg_proc p join pg_depend d on d.objid = p.oid and d.classid = 'pg_proc'::regclass join pg_extension e on e.oid = d.refobjid where e.extname = 'pageinspect' and p.proname in ('get_raw_page', 'page_header', 'heap_page_items', 'page_checksum') order by 1"
     proname     |   returns    
-----------------+--------------
 get_raw_page    | bytea
 get_raw_page    | bytea
 heap_page_items | SETOF record
 page_checksum   | smallint
 page_header     | record
(5 rows)
```

`get_raw_page` has two forms and returns `bytea`, which is the page copied out of the buffer cache byte for byte. Everything else takes that `bytea` and interprets it: `page_header` returns one record of nine fields, `heap_page_items` returns one row per line pointer, and `page_checksum` returns the checksum the server would write for that page at that block number. Reading a page needs superuser rights or a grant, because a raw page has no row level filtering of any kind in it.

## A page is eight kilobytes

```console runnable
$ $Q -tAc "select name, setting, unit from pg_settings where name = 'block_size'"
block_size|8192|
```

`block_size` is a read only setting with no unit, compiled into the server as `BLCKSZ` and written into the control file when `initdb` runs. The last lesson read it there. Changing it means recompiling the server and recreating every cluster, which is why the number is the same on almost every installation you will meet.

A table to read:

```console runnable
$ $Q -c "create table pl_t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into pl_t select g, 'row ' || g from generate_series(1, 400) g"
CREATE TABLE
INSERT 0 400
```

```console runnable
$ $Q -tAc "select pg_relation_size('pl_t') as bytes, pg_relation_size('pl_t') / 8192 as pages"
24576|3
```

Four hundred rows of two columns come to 24576 bytes, which is three pages exactly. A relation file is always a whole number of pages.

```console runnable
$ $Q -tAc "select octet_length(get_raw_page('pl_t', 0)) as bytes_in_one_page"
8192
```

`get_raw_page` returns 8192 bytes for block zero, as it will for every block in the file. There are no short pages and no partial pages.

## The page header

```console runnable
$ $Q -c "select * from page_header(get_raw_page('pl_t', 0))"
    lsn    | checksum | flags | lower | upper | special | pagesize | version | prune_xid 
-----------+----------+-------+-------+-------+---------+----------+---------+-----------
 0/1825740 |        0 |     0 |   764 |   792 |    8192 |     8192 |       4 |         0
(1 row)
```

The same nine fields, named:

```console runnable
$ $Q -c "select lsn, checksum, flags, lower, upper, special, pagesize, version, prune_xid from page_header(get_raw_page('pl_t', 0))"
    lsn    | checksum | flags | lower | upper | special | pagesize | version | prune_xid 
-----------+----------+-------+-------+-------+---------+----------+---------+-----------
 0/1825740 |        0 |     0 |   764 |   792 |    8192 |     8192 |       4 |         0
(1 row)
```

Field by field.

`lsn` is the log sequence number of the last write ahead log record that changed this page. It is the one field here that differs on every run, because it is a position in the log and your cluster has written a different amount of log than mine. Recovery compares this number with the log record it is replaying to decide whether the change is already in the page. [[durability-and-recovery]] is the lesson that uses it.

`checksum` is zero here, and the next section explains why.

`flags` is three bits. One means the page has unused line pointers, two means the page is considered full, four means every tuple on the page is visible to every transaction. All three are zero on a page nobody has deleted from.

`lower`, `upper` and `special` are the three offsets that divide the page, and they are the whole layout in three numbers.

`pagesize` is 8192 and `version` is 4. The version is the on disk page layout version, which has not changed since 8.3. A server refuses a page whose version it does not know.

`prune_xid` is a hint rather than a fact. When a transaction leaves dead row versions on a page it records its own id here so that a later reader knows a prune might be worth doing. Zero means nothing has suggested one.

Those of the fields that do not move are worth reading on their own, because the rest of the lesson is arithmetic on them:

```console runnable
$ $Q -tAc "select lower, upper, special, pagesize, version, prune_xid from page_header(get_raw_page('pl_t', 0))"
764|792|8192|8192|4|0
```

And the one that does move is worth proving is a log position rather than a number:

```console runnable
$ $Q -tAc "select lsn::text ~ '^[0-9A-F]+/[0-9A-F]+$' as the_lsn_is_the_last_change_to_this_page from page_header(get_raw_page('pl_t', 0))"
t
```

## Where the 8192 bytes went

```console runnable
$ $Q -tAc "select 24 as the_header_is_bytes, lower - 24 as the_line_pointer_array_is, (lower - 24) / 4 as which_is_pointers, upper - lower as free_space_in_the_middle, 8192 - upper as the_tuples_take from page_header(get_raw_page('pl_t', 0))"
24|740|185|28|7400
```

Read that line as a map of the page from both ends:

The header is 24 bytes and is always 24 bytes.

From byte 24 up to `lower` is the line pointer array. It is 740 bytes, and since a line pointer is 4 bytes, that is 185 of them.

From `lower` to `upper` is free space, 28 bytes of it. This is the only free space on the page: whatever is below `lower` is pointers and whatever is above `upper` is tuples.

From `upper` to the end of the page are the tuples themselves, 7400 bytes.

24 plus 740 plus 28 plus 7400 is 8192. Every byte is accounted for.

The shape this describes has a name outside this server as well. The array grows up from the front of the page, the tuples grow down from the back of it, and the free space is the gap they are closing on each other. When the gap is too small for one more tuple and one more pointer, the page is full and the next insert goes elsewhere.

## The line pointer array

```console runnable
$ $Q -tAc "select count(*) as line_pointers_on_page_zero from heap_page_items(get_raw_page('pl_t', 0))"
185
```

```console runnable
$ $Q -tAc "select (lower - 24) / 4 = (select count(*) from heap_page_items(get_raw_page('pl_t', 0))) as the_array_length_is_the_pointer_count from page_header(get_raw_page('pl_t', 0))"
t
```

`heap_page_items` returns one row per line pointer, so the count is not the number of rows on the page but the length of the array, and `lower` says the same thing in bytes.

```console runnable
$ $Q -c "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('pl_t', 0)) order by lp limit 4"
 lp | lp_off | lp_flags | lp_len 
----+--------+----------+--------
  1 |   8152 |        1 |     34
  2 |   8112 |        1 |     34
  3 |   8072 |        1 |     34
  4 |   8032 |        1 |     34
(4 rows)
```

Four facts in that reading. `lp` is the slot number, counted from one, and it is the second half of a `ctid`: the first row of this table is at `(0,1)`, meaning page zero, slot one. `lp_off` is where in the page that tuple starts. `lp_flags` is 1, which means a normal tuple. `lp_len` is the length of the tuple in bytes.

The offsets descend as the slot numbers rise, which is the point of the two ended layout.

```console runnable
$ $Q -c "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('pl_t', 0)) order by lp desc limit 4"
 lp  | lp_off | lp_flags | lp_len 
-----+--------+----------+--------
 185 |    792 |        1 |     36
 184 |    832 |        1 |     36
 183 |    872 |        1 |     36
 182 |    912 |        1 |     36
(4 rows)
```

Slot 185 is the last one, 36 bytes long, starting at 792, which is exactly `upper`. The tuples at the high slot numbers were inserted last and sit lowest in the page.

```console runnable
$ $Q -tAc "select min(lp_off) as the_lowest_offset, max(lp_off + lp_len) as the_highest_byte_used, count(distinct lp_len) as distinct_lengths from heap_page_items(get_raw_page('pl_t', 0))"
792|8186|3
```

Three distinct lengths because the text column is not a fixed width: the rows numbered 1 to 9 are a byte shorter than the rows numbered 10 to 99, which are a byte shorter again than the rows after that.

```console runnable
$ $Q -tAc "select upper = (select min(lp_off) from heap_page_items(get_raw_page('pl_t', 0))) as upper_is_where_the_tuples_begin from page_header(get_raw_page('pl_t', 0))"
t
```

`upper` is not a separate fact: it is where the lowest tuple starts.

```console runnable
$ $Q -tAc "select max(lp_off + lp_len) as the_highest_byte_any_tuple_uses, 8192 - max(lp_off + lp_len) as and_the_padding_after_it from heap_page_items(get_raw_page('pl_t', 0))"
8186|6
```

The highest byte any tuple uses is 8186, not 8192, so six bytes at the very end of the page are never used. Tuples are aligned, and the first tuple was placed at the last aligned address that left room for it.

```console runnable
$ $Q -tAc "select min(lp_off) as the_last_tuple_starts_at, (select lp_off from heap_page_items(get_raw_page('pl_t', 0)) where lp = 1) - (select lp_off from heap_page_items(get_raw_page('pl_t', 0)) where lp = 2) as bytes_between_two_tuples from heap_page_items(get_raw_page('pl_t', 0))"
792|40
```

Forty bytes between the start of one tuple and the start of the next, for tuples whose own length is 34. A tuple starts at an eight byte boundary, so a 34 byte tuple occupies 40. Six bytes of every one of those tuples is padding. That is the price of alignment, and the lesson on row overhead comes back to it.

```console runnable
$ $Q -c "select lp_flags, count(*) from heap_page_items(get_raw_page('pl_t', 0)) group by lp_flags order by lp_flags"
 lp_flags | count 
----------+-------
        1 |   185
(1 row)
```

`lp_flags` has four values and all 185 pointers here have the same one.

0 is unused: the slot is free and can be given to a new tuple.

1 is normal: the slot points at a tuple at `lp_off` of length `lp_len`.

2 is a redirect: there is no tuple, and `lp_off` holds the number of another slot to follow instead.

3 is dead: there is no tuple and nothing to follow, but the slot cannot be reused yet because an index may still point at it.

The rest of this lesson produces three of the four.

## Inside one tuple

The next lesson is about the tuple header, so this is a first look rather than the full story.

```console runnable
$ $Q -c "select t_ctid, t_infomask2, t_infomask, t_hoff, octet_length(t_data) as data_bytes from heap_page_items(get_raw_page('pl_t', 0)) where lp = 1"
 t_ctid | t_infomask2 | t_infomask | t_hoff | data_bytes 
--------+-------------+------------+--------+------------
 (0,1)  |           2 |       2050 |     24 |         10
(1 row)
```

`t_ctid` is `(0,1)`, which points at the tuple itself. That is what the end of an update chain looks like, and the chain is the subject of a section further down. `t_hoff` is 24, the offset at which the tuple's own data starts, so the tuple header is 24 bytes. `t_infomask2` is 2, whose low eleven bits are the number of columns. `t_infomask` is a bit field the next lesson takes apart. The data after the header is 10 bytes.

```console runnable
$ $Q -c "select tuple_data_split('pl_t'::regclass, t_data, t_infomask, t_infomask2, t_bits) as the_columns from heap_page_items(get_raw_page('pl_t', 0)) where lp = 1"
            the_columns            
-----------------------------------
 {"\\x01000000","\\x0d726f772031"}
(1 row)
```

`tuple_data_split` cuts the data at the column boundaries using the table's definition, and gives one `bytea` per column. The first is four bytes, little endian, the integer 1. The second is six bytes: a one byte length header of `0d` and then `726f772031`, which is `row 1` in ASCII. A short text value carries a single byte of length rather than four, which is where some of the per row overhead goes that people expect to be larger than it is.

```console runnable
$ $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('pl_t', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('pl_t', 0)) where lp = 1))"
              raw_flags               | combined_flags 
--------------------------------------+----------------
 {HEAP_HASVARWIDTH,HEAP_XMAX_INVALID} | {}
(1 row)
```

`heap_tuple_infomask_flags` names the bits. `HEAP_HASVARWIDTH` says the tuple contains a variable width column, which the text column is. `HEAP_XMAX_INVALID` says the `xmax` field is not a real transaction id, which is the normal state of a row nobody has deleted or updated. The combined flags list is empty because no multi-bit combination applies.

```console runnable
$ $Q -tAc "select t_hoff as the_tuple_header_is_bytes, lp_len - t_hoff as and_the_data_is, lp_len as which_comes_to from heap_page_items(get_raw_page('pl_t', 0)) where lp = 1"
24|10|34
```

24 bytes of header plus 10 bytes of data is the 34 that `lp_len` reported. The header is bigger than the data for a row this small, and on a table of two small columns that is a ratio worth knowing before you design one.

## A delete does not free anything

```console runnable
$ $Q -c "delete from pl_t where id = 1" && $Q -c "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('pl_t', 0)) order by lp limit 2"
DELETE 1
 lp | lp_off | lp_flags | lp_len 
----+--------+----------+--------
  1 |   8152 |        1 |     34
  2 |   8112 |        1 |     34
(2 rows)
```

The delete committed, and the slot is untouched: still normal, still 34 bytes, still at 8152. All the delete did was write a transaction id into the tuple's `xmax`, which is inside the tuple and not in the line pointer. The row is gone for every new query and the bytes are exactly where they were. [[mvcc-and-vacuum]] is the lesson about why.

```console runnable
$ $Q -c "vacuum pl_t" && $Q -c "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('pl_t', 0)) order by lp limit 2"
VACUUM
 lp | lp_off | lp_flags | lp_len 
----+--------+----------+--------
  1 |      0 |        0 |      0
  2 |   8152 |        1 |     34
(2 rows)
```

Now slot one is zeroed: offset 0, flags 0, length 0, which is the unused state. And slot two has moved: its tuple used to start at 8112 and now starts at 8152, where the dead one was. The vacuum removed the dead tuple and then compacted the tuples to the end of the page, which moves every tuple below the hole and rewrites every offset.

```console runnable
$ $Q -c "select lp_flags, count(*) from heap_page_items(get_raw_page('pl_t', 0)) group by lp_flags order by lp_flags"
 lp_flags | count 
----------+-------
        0 |     1
        1 |   184
(2 rows)
```

One unused slot and 184 normal ones.

```console runnable
$ $Q -tAc "select lower, upper, upper - lower as free_space_after_the_vacuum, flags as and_the_flags from page_header(get_raw_page('pl_t', 0))"
764|832|68|5
```

`lower` did not change. The array keeps its 185 slots because slot numbers are addresses that indexes point at, and renumbering them would mean rewriting every index. `upper` went from 792 to 832, forty bytes of tuple space recovered, and the free space in the middle is now 68 bytes.

The flags are 5, which is 1 plus 4: the page has unused line pointers, and every tuple on it is visible to everyone. The second of those is the bit that lets an index only scan skip the heap, which is why [[query-tuning]] cares about it.

## An update, a chain and a redirect

```console runnable
$ $Q -c "update pl_t set note = 'changed' where id = 2" && $Q -c "select lp, lp_off, lp_flags, lp_len, t_ctid from heap_page_items(get_raw_page('pl_t', 0)) where lp in (2, 1) order by lp"
UPDATE 1
 lp | lp_off | lp_flags | lp_len | t_ctid 
----+--------+----------+--------+--------
  1 |    792 |        1 |     36 | (0,1)
  2 |   8152 |        1 |     34 | (0,1)
(2 rows)
```

The update wrote a new version of the row and left the old one in place, which is how every update works here. Two things are worth reading closely.

The new version went into slot one, the slot the vacuum had freed, and it was placed at offset 792, the lowest free address. It is 36 bytes rather than 34 because the new text is longer.

Slot two still holds the old version, and its `t_ctid` is now `(0,1)`: it points forward at the new version. That forward pointer is the update chain. The index entry for this row still points at `(0,2)`, so a reader arriving through the index lands on the old version and follows the chain to the new one.

This is a heap only tuple update: the indexed column did not change, so no index entry was written. The chain exists so the old index entry keeps working.

```console runnable
$ $Q -c "vacuum pl_t" && $Q -c "select lp, lp_off, lp_flags, lp_len, t_ctid from heap_page_items(get_raw_page('pl_t', 0)) where lp in (1, 2) order by lp"
VACUUM
 lp | lp_off | lp_flags | lp_len | t_ctid 
----+--------+----------+--------+--------
  1 |   8152 |        1 |     36 | (0,1)
  2 |      1 |        2 |      0 | 
(2 rows)
```

The vacuum pruned the chain. The old version is gone, the live version was compacted back up to 8152, and slot two is now `lp_flags` 2, a redirect, with `lp_len` 0, no tuple of its own, and no `t_ctid` to print. The slot it redirects to is in the offset field, and the value there is 1.

So an index entry pointing at `(0,2)` still resolves: slot two says follow slot one, and slot one has the tuple. A redirect is how a page can clean a chain without touching an index.

```console runnable
$ $Q -c "create table pl_f (id int, note text) with (fillfactor = 50, autovacuum_enabled = false)" -c "insert into pl_f select g, 'row ' || g from generate_series(1, 400) g"
CREATE TABLE
INSERT 0 400
```

```console runnable
$ $Q -tAc "select relname, reloptions from pg_class where relname in ('pl_t', 'pl_f') order by relname"
pl_f|{fillfactor=50,autovacuum_enabled=false}
pl_t|{autovacuum_enabled=false}
```

```console runnable
$ $Q -tAc "select (select count(*) from heap_page_items(get_raw_page('pl_t', 0)) where lp_flags = 1) as rows_per_page_at_100, (select count(*) from heap_page_items(get_raw_page('pl_f', 0)) where lp_flags = 1) as rows_per_page_at_50"
184|92
```

```console runnable
$ $Q -tAc "select pg_relation_size('pl_t') / 8192 as pages_at_100, pg_relation_size('pl_f') / 8192 as pages_at_50"
3|5
```

```console runnable
$ $Q -c "select upper - lower as free_space_left from page_header(get_raw_page('pl_f', 0))"
 free_space_left 
-----------------
            4120
(1 row)
```

`fillfactor` is a storage parameter rather than a setting, recorded in `reloptions` beside the autovacuum switch, and the default for a heap is 100. At 100 an insert fills the page until the next tuple will not fit. At 50 the page is declared full at half, so 92 rows go in instead of 184, the same 400 rows take five pages rather than three, and the first page keeps 4120 bytes free for the updates to come. The reason to pay for that is the section above: an update that fits on the same page can be a heap only tuple, and one that does not has to write to every index. [[indexes]] and [[large-tables]] are where it is worth setting.

## An index page

A btree index is pages too, with a header of the same nine fields and a different idea of what goes between them.

```console runnable
$ $Q -tAc "select pg_relation_size('pl_t_pkey') as bytes, pg_relation_size('pl_t_pkey') / 8192 as pages_in_the_index"
16384|2
```

Two pages. The first of them is not an index page at all.

```console runnable
$ $Q -c "select * from bt_metap('pl_t_pkey')"
 magic  | version | root | level | fastroot | fastlevel | last_cleanup_num_delpages | last_cleanup_num_tuples | allequalimage 
--------+---------+------+-------+----------+-----------+---------------------------+-------------------------+---------------
 340322 |       4 |    1 |     0 |        1 |         0 |                         0 |                      -1 | t
(1 row)
```

Block zero of every btree is the metapage. `magic` is the number that identifies the file as a btree, `version` 4 is the on disk btree version, and `root` and `level` say where the tree starts and how tall it is: the root is block one and it is at level zero, which means the root is also the only leaf. `fastroot` and `fastlevel` are the same thing after a tree has shrunk. `last_cleanup_num_delpages` and `last_cleanup_num_tuples` are what the last vacuum recorded, with -1 meaning no vacuum has ever recorded a figure. `allequalimage` says every column of this key can be compared by image alone, which is what lets the server deduplicate equal entries.

```console runnable
$ $Q -c "select type, live_items, dead_items, avg_item_size, page_size, free_size, btpo_prev, btpo_next, btpo_level from bt_page_stats('pl_t_pkey', 1)"
 type | live_items | dead_items | avg_item_size | page_size | free_size | btpo_prev | btpo_next | btpo_level 
------+------------+------------+---------------+-----------+-----------+-----------+-----------+------------
 l    |        399 |          0 |            16 |      8192 |       168 |         0 |         0 |          0
(1 row)
```

Block one, the one real page. `type` is `l` for leaf. `live_items` is 399, one per row still in the table: the deleted row's entry was removed by the vacuum. `avg_item_size` is 16 bytes, which is an eight byte integer key, a six byte item pointer and the item header, rounded up to alignment. `btpo_prev` and `btpo_next` are the leaf's neighbours, both zero because there are no others, and those two fields are what makes an ordered index scan cheap. `btpo_level` is zero: leaves are level zero and the levels count upwards toward the root.

```console runnable
$ $Q -tAc "select lower, upper, special, 8192 - special as the_special_space_is_bytes from page_header(get_raw_page('pl_t_pkey', 1))"
1620|1792|8176|16
```

Here is what an index page does differently. `special` is 8176 rather than 8192, so the last 16 bytes of the page are special space, which belongs to the access method and not to the page machinery. For a btree those 16 bytes hold exactly the fields above: the two neighbour pointers, the level, and a flags word.

```console runnable
$ $Q -tAc "select special = 8192 as a_heap_page_has_no_special_space from page_header(get_raw_page('pl_t', 0))"
t
```

A heap page has no access method of its own and so no special space, which is why `special` equals the page size.

```console runnable
$ $Q -c "select itemoffset, ctid, itemlen, nulls, vars, data from bt_page_items('pl_t_pkey', 1) order by itemoffset limit 4"
 itemoffset | ctid  | itemlen | nulls | vars |          data           
------------+-------+---------+-------+------+-------------------------
          1 | (0,2) |      16 | f     | f    | 02 00 00 00 00 00 00 00
          2 | (0,3) |      16 | f     | f    | 03 00 00 00 00 00 00 00
          3 | (0,4) |      16 | f     | f    | 04 00 00 00 00 00 00 00
          4 | (0,5) |      16 | f     | f    | 05 00 00 00 00 00 00 00
(4 rows)
```

An index item is a key and a pointer. `ctid` is the heap address it points at, `itemlen` 16 is the whole item, `nulls` and `vars` say the key has no nulls and no variable width columns, and `data` is the key itself, eight bytes, little endian. The first item points at `(0,2)`, which is the redirect: the index entry for the row we updated still names slot two and still gets there.

```console runnable
$ $Q -tAc "select count(*) as items_on_the_index_page from bt_page_items('pl_t_pkey', 1)"
399
```

399 items on the page against the 399 rows in the table.

One number to reconcile before leaving. `bt_page_stats` said the free size is 168 and the header arithmetic gives 1792 minus 1620, which is 172. The difference is four bytes: the index function reports usable free space, and anything new on the page needs its own item pointer as well as its bytes.

## A free space map page

The other fork with pages of its own is the free space map, and `pageinspect` can read it too.

```console runnable
$ $Q -tAc "select fsm_page_contents(get_raw_page('pl_t', 'fsm', 0))" | head -6
0: 213
1: 213
3: 213
7: 213
15: 213
31: 213
```

```console runnable
$ $Q -tAc "select count(*) as lines_in_that_value from regexp_split_to_table(fsm_page_contents(get_raw_page('pl_t', 'fsm', 0)), '\n') as t where t <> ''"
14
```

A free space map page is not a list, it is a binary tree stored in an array. Every slot holds one byte, which is the free space on a page divided by 32, and every parent holds the largest value of its children, so a search for a page with enough room starts at the root and never looks at more than one node per level. The printed form skips the zero slots, which is why fourteen lines describe a three page table.

```console runnable
$ $Q -tAc "select pg_relation_size('pl_t', 'fsm') / 8192 as pages_in_the_free_space_map"
3
```

```console runnable
$ $Q -c "select blkno, avail from pg_freespace('pl_t'::regclass) order by blkno"
 blkno | avail 
-------+-------
     0 |    64
     1 |     0
     2 |  6816
(3 rows)
```

`pg_freespacemap` reads the same fork as a table of pages. Page zero has 64 bytes free, page one has none, and page two has 6816. 6816 divided by 32 is 213, which is the number in every line of the root path above: the root of the tree carries the most free space on any page in the table. The lesson on the two maps later in this module reads the rest of it.

## The checksum

```console runnable
$ $Q -tAc "select setting from pg_settings where name = 'data_checksums'"
on
```

```console runnable
$ $Q -tAc "select checksum = 0 as the_field_is_zero_in_the_copy_we_are_reading from page_header(get_raw_page('pl_t', 0))"
t
```

Checksums are on, and the field is zero. Both are true and they are not in conflict. The checksum is computed when the page is written out and verified when it is read in from disk. The copy `get_raw_page` gave us came from the buffer cache, where the page has been changed since it was last written and the field is left at zero until the write happens.

```console runnable
$ $Q -tAc "select page_checksum(get_raw_page('pl_t', 0), 0) <> 0 as computing_one_gives_a_number, page_checksum(get_raw_page('pl_t', 0), 0) = page_checksum(get_raw_page('pl_t', 0), 0) as and_the_same_one_twice"
t|t
```

`page_checksum` computes what the checksum for that page at that block number would be. It takes the block number as an argument because the number is part of the input, which is what makes a page moved to the wrong offset detectable rather than merely wrong. Two calls give the same answer, as they must.

## Adding it up

```console runnable
$ $Q -c "select table_len, tuple_count, tuple_len, tuple_percent, dead_tuple_count, dead_tuple_len, free_space, free_percent from pgstattuple('pl_t')"
 table_len | tuple_count | tuple_len | tuple_percent | dead_tuple_count | dead_tuple_len | free_space | free_percent 
-----------+-------------+-----------+---------------+------------------+----------------+------------+--------------
     24576 |         399 |     14260 |         58.02 |                0 |              0 |       6944 |        28.26
(1 row)
```

`pgstattuple` reads every page of the relation and adds up what this lesson read one page at a time. `table_len` is the file. `tuple_count` and `tuple_len` are the live tuples and their bytes, and 14260 bytes in 24576 is the 58.02 percent. `dead_tuple_count` is zero because we vacuumed. `free_space` is 6944 bytes, 28.26 percent.

```console runnable
$ $Q -tAc "select (select sum(lp_len) from heap_page_items(get_raw_page('pl_t', 0)) where lp_flags = 1) as tuple_bytes_on_page_zero"
6520
```

Page zero alone holds 6520 bytes of live tuples.

The two percentages do not add to 100, and the missing 14 percent is this lesson's subject: three page headers, three line pointer arrays, and the alignment padding on every tuple. That is what people are measuring when they say a table is bigger than its data.

```console runnable
$ $Q -c "select * from pgstatindex('pl_t_pkey')" 2>&1 | head -4
 version | tree_level | index_size | root_block_no | internal_pages | leaf_pages | empty_pages | deleted_pages | avg_leaf_density | leaf_fragmentation 
---------+------------+------------+---------------+----------------+------------+-------------+---------------+------------------+--------------------
       4 |          0 |      16384 |             1 |              0 |          1 |           0 |             0 |            97.89 |                  0
(1 row)
```

`pgstatindex` is the same idea for a btree. One leaf page, no internal pages, a tree of height zero, and an average leaf density of 97.89 percent, which is how full the leaves are. A density that falls while the index grows is the usual sign that a reindex would help.

```console runnable
$ $Q -c "select g as blkno, (select count(*) from heap_page_items(get_raw_page('pl_t', g)) where lp_flags = 1) as live_tuples, (select upper - lower from page_header(get_raw_page('pl_t', g))) as free_bytes from generate_series(0, pg_relation_size('pl_t') / 8192 - 1) g order by g"
 blkno | live_tuples | free_bytes 
-------+-------------+------------
     0 |         184 |         68
     1 |         185 |         28
     2 |          30 |       6848
(3 rows)
```

```console runnable
$ $Q -tAc "select sum((select count(*) from heap_page_items(get_raw_page('pl_t', g)) where lp_flags = 1)) as live_tuples_in_every_page, (select count(*) from pl_t) as rows_the_server_reports from generate_series(0, pg_relation_size('pl_t') / 8192 - 1) g"
399|399
```

The per page reading is the last of the arithmetic. Page zero has 184 live tuples and 68 bytes free, page one has 185 and 28 bytes, and page two is the one still being filled: 30 tuples and 6848 bytes free. The free bytes are the same numbers `pg_freespacemap` reported, and 68 plus 28 plus 6848 is the 6944 that `pgstattuple` added up. The live tuples across the three pages come to 399, which is what the server says the table holds.

```console runnable
$ $Q -c "drop table pl_f" -c "drop table pl_t" -c "drop extension pgstattuple" -c "drop extension pg_freespacemap" -c "drop extension pageinspect"
DROP TABLE
DROP TABLE
DROP EXTENSION
DROP EXTENSION
DROP EXTENSION
```

## MySQL

Every engine in this course stores rows in fixed size pages. The three differences worth knowing are the size, what sits between the ends of the page, and whether SQL will show you the bytes.

```console runnable
$ mysql learner -N -e "select @@innodb_page_size, @@innodb_page_size / 1024 as kilobytes"
16384	16.0000
```

16384 bytes, four times ours. The size is fixed when the instance is initialized and is a property of a tablespace rather than of the server, so the catalogue reports it per tablespace.

```console runnable
$ mysql learner -t -e "select name, page_size, zip_page_size, space_type from information_schema.innodb_tablespaces where name = 'mysql'"
+-------+-----------+---------------+------------+
| name  | page_size | zip_page_size | space_type |
+-------+-----------+---------------+------------+
| mysql |     16384 |             0 | General    |
+-------+-----------+---------------+------------+
```

A table of our own in the course server:

```console runnable
$ mysql learner -e "drop table if exists pl_m" > /dev/null 2>&1 && mysql learner -e "create table pl_m (id int primary key, note varchar(40)) engine = innodb" && echo "a table of our own in the course server"
a table of our own in the course server
```

```console runnable
$ mysql learner -e "insert into pl_m select seq, concat('row ', seq) from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 400) select seq from s) x" && echo "four hundred rows"
four hundred rows
```

```console runnable
$ mysql learner -N -e "select count(*) from pl_m"
400
```

```console runnable
$ mysql learner -t -e "select page_type, count(*) > 0 as there_are_some_in_the_buffer_pool from information_schema.innodb_buffer_page where page_type in ('INDEX', 'SYSTEM', 'UNDO_LOG', 'ALLOCATED') group by page_type order by page_type"
+-----------+-----------------------------------+
| page_type | there_are_some_in_the_buffer_pool |
+-----------+-----------------------------------+
| INDEX     |                                 1 |
| SYSTEM    |                                 1 |
| UNDO_LOG  |                                 1 |
+-----------+-----------------------------------+
```

This is as close as this engine comes to `pageinspect`, and it is a different thing. The buffer pool views describe the pages that happen to be in memory, by kind: `INDEX` pages are the ones holding rows, because a table here is its clustered index, `SYSTEM` pages are the dictionary and the internal structures, and `UNDO_LOG` pages are the old row versions. Whether a given page is in the list depends on what the server has touched recently, so a count is not a property of the table.

```console runnable
$ mysql learner -t -e "select count(*) > 0 as our_pages_are_in_the_pool, count(distinct index_name) as indexes_they_belong_to from information_schema.innodb_buffer_page where table_name like '%pl_m%' and page_type = 'INDEX'"
+---------------------------+------------------------+
| our_pages_are_in_the_pool | indexes_they_belong_to |
+---------------------------+------------------------+
|                         1 |                      1 |
+---------------------------+------------------------+
```

```console runnable
$ mysql learner -N -e "select count(*) from pl_m" > /dev/null && mysql learner -t -e "select index_name, page_type, number_records, data_size from information_schema.innodb_buffer_page where table_name like '%pl_m%' order by number_records desc"
+------------+-----------+----------------+-----------+
| index_name | page_type | number_records | data_size |
+------------+-----------+----------------+-----------+
| PRIMARY    | INDEX     |            400 |     12292 |
+------------+-----------+----------------+-----------+
```

Our table is one page with one index on it, and the index is called `PRIMARY` because the clustered index is the table. The row says 400 records and 12292 bytes of data on that single page, which is the same reading as 400 line pointers and 7400 bytes of tuples, taken from the other side: this engine reports what is in the page, not where in the page it is.

```console runnable
$ mysql learner -t -e "select count(*) as pages_of_ours, sum(number_records) as records_on_them, max(data_size) <= @@innodb_page_size as inside_one_page from information_schema.innodb_buffer_page where table_name like '%pl_m%' and page_type = 'INDEX'"
+---------------+-----------------+-----------------+
| pages_of_ours | records_on_them | inside_one_page |
+---------------+-----------------+-----------------+
|             1 |             400 |               1 |
+---------------+-----------------+-----------------+
```

```console runnable
$ mysql learner -N -e "select count(*) from information_schema.tables where table_schema = 'information_schema' and table_name like '%PAGE%'"
2
```

```console runnable
$ mysql learner -N -e "select table_name from information_schema.tables where table_schema = 'information_schema' and table_name like '%PAGE%' order by 1"
INNODB_BUFFER_PAGE
INNODB_BUFFER_PAGE_LRU
```

Two views in the whole schema have the word page in the name, and both are about the buffer pool. There is no supported way to read the bytes of a page with SQL here. The tools that do it are outside the server: a dictionary dumper for the metadata, and a page reader shipped as a separate program for the rest. The trade is the same one as the previous lesson's: this engine's internals are reachable through views it defines, and where it has not defined one, there is nothing to ask.

```console runnable
$ mysql learner -e "drop table pl_m" && echo "and it is gone"
and it is gone
```

## SQLite

```console runnable
$ cd /home/learner/lab/pl && rm -f pl.db && sqlite3 pl.db "create table pl_q (id integer primary key, note text)" "insert into pl_q select value, 'row ' || value from generate_series(1, 400)" && echo "one file"
one file
```

```console runnable
$ sqlite3 pl.db "pragma page_size" "pragma page_count"
4096
4
```

Four kilobytes a page and four pages for the same four hundred rows. The page size here is a property of the file, chosen before the first table is created, and the default has been 4096 since version 3.12.

The file says so itself in its first bytes.

```console runnable
$ od -An -tx1 -N 16 pl.db
 53 51 4c 69 74 65 20 66 6f 72 6d 61 74 20 33 00
```

Sixteen bytes of ASCII and a terminating zero: this is the format name, and it has not changed since 2004.

```console runnable
$ od -An -tx1 -j 16 -N 8 pl.db
 10 00 01 01 00 40 20 20
```

The eight bytes after it are the header fields this lesson is about. Decoded:

```console runnable
$ sqlite3 -table pl.db "select 'page size' as field, (select * from pragma_page_size) as value union all select 'write format version', 1 union all select 'read format version', 1 union all select 'reserved bytes per page', 0 union all select 'max embedded payload fraction', 64 union all select 'min embedded payload fraction', 32 union all select 'leaf payload fraction', 32"
+-------------------------------+-------+
|             field             | value |
+-------------------------------+-------+
| page size                     | 4096  |
| write format version          | 1     |
| read format version           | 1     |
| reserved bytes per page       | 0     |
| max embedded payload fraction | 64    |
| min embedded payload fraction | 32    |
| leaf payload fraction         | 32    |
+-------------------------------+-------+
```

`10 00` is 4096, the page size, held in two bytes which is why the maximum page size needs a special case. The two format version bytes are 1 and 1, meaning the rollback journal rather than write ahead logging. The reserved byte is 0, which is how many bytes at the end of every page are held back for an extension to use. The three payload fractions are the rules for when a cell is moved to an overflow page, and they have had those values in every file ever written by this library.

```console runnable
$ sqlite3 -table pl.db "select name, path, pageno, pagetype, ncell, payload, unused, pgsize from dbstat order by pageno limit 6"
+---------------+-------+--------+----------+-------+---------+--------+--------+
|     name      | path  | pageno | pagetype | ncell | payload | unused | pgsize |
+---------------+-------+--------+----------+-------+---------+--------+--------+
| sqlite_schema | /     | 1      | leaf     | 1     | 73      | 3911   | 4096   |
| pl_q          | /     | 2      | internal | 1     | 0       | 4076   | 4096   |
| pl_q          | /000/ | 3      | leaf     | 288   | 2772    | 3      | 4096   |
| pl_q          | /001/ | 4      | leaf     | 112   | 1120    | 2408   | 4096   |
+---------------+-------+--------+----------+-------+---------+--------+--------+
```

`dbstat` is a virtual table with one row per page, and it is the closest thing in this engine to the readings in the first half of this lesson. Page one is the schema, which is a table like any other, with one row in it describing `pl_q`. Page two is the root of our table and it is an internal page, holding one cell which is a pointer to a child. Pages three and four are the leaves holding the rows, 288 cells in the first and 112 in the second. `payload` is the bytes of cells and `unused` is the free space, and the split is lopsided because the rows went in in ascending key order and this engine fills a page before opening the next rather than splitting it in half.

A page here has the same two ended shape as ours: a header, then an array of cell pointers growing up, then the cells themselves growing down from the end, and the free space in the middle. The word for a row is a cell, the word for a line pointer is a cell pointer, and the arithmetic is the same arithmetic.

```console runnable
$ sqlite3 -table pl.db "select pagetype, count(*) as pages, sum(ncell) as cells, sum(payload) as payload_bytes, sum(unused) as unused_bytes from dbstat group by pagetype order by pagetype"
+----------+-------+-------+---------------+--------------+
| pagetype | pages | cells | payload_bytes | unused_bytes |
+----------+-------+-------+---------------+--------------+
| internal | 1     | 1     | 0             | 4076         |
| leaf     | 3     | 401   | 3965          | 6322         |
+----------+-------+-------+---------------+--------------+
```

One internal page and three leaves, 401 cells between them, which is our 400 rows plus the one schema row.

```console runnable
$ sqlite3 pl.db "select count(*) as pages_in_the_file from sqlite_dbpage"
4
```

```console runnable
$ sqlite3 pl.db "select length(data) as bytes_in_one_page from sqlite_dbpage where pgno = 2"
4096
```

`sqlite_dbpage` is the other virtual table, and it hands back the raw bytes of a page the way `get_raw_page` does. There are four of them and each is the page size.

```console runnable
$ sqlite3 -table pl.db "select sum(pgsize) as what_dbstat_adds_up_to, (select * from pragma_page_size) * (select * from pragma_page_count) as what_the_file_is from dbstat"
+------------------------+------------------+
| what_dbstat_adds_up_to | what_the_file_is |
+------------------------+------------------+
| 16384                  | 16384            |
+------------------------+------------------+
```

The page size times the page count is the file, exactly. There is no header outside the pages and no segment boundary: the file is its pages and nothing else.

```console runnable
$ sqlite3 pl.db "pragma integrity_check"
ok
```

## Clearing up

```console runnable
$ cd /home/learner/lab/pl && pg_ctl -D $D -m fast stop && rm -rf $D pl.db initdb.log lab.log && cd /home/learner/lab && rmdir /home/learner/lab/pl && echo "the cluster and the folder are gone"
waiting for server to shut down.... done
server stopped
the cluster and the folder are gone
```

```console runnable
$ pgrep -c postgres
9
[exit 0]
```

Nothing of ours is left in the course server, the lab cluster and its directory are gone, and the nine processes the course cluster started with are the nine still running.

```quiz
id: q-pl-the-three-offsets
question: "A heap page header says lower is 764 and upper is 792. How many line pointers are on the page and how much free space does it have?"
options:
  - text: "185 line pointers and 28 bytes free"
    correct: true
    explain: "The array starts at byte 24, so 764 minus 24 is 740 bytes of pointers, and a line pointer is 4 bytes: 185 of them. The free space is the gap between the two offsets, 792 minus 764."
  - text: "191 line pointers and 28 bytes free"
    why: "764 divided by 4 is 191, but the array does not start at byte zero. The first 24 bytes are the page header."
  - text: "185 line pointers and 7400 bytes free"
    why: "7400 is 8192 minus upper, which is the space the tuples occupy, not the free space. The free space is between lower and upper."
  - text: "185 line pointers, and the free space cannot be worked out from those two numbers"
    why: "It can, and it is the only free space on the page: below lower is pointers and above upper is tuples."
```

```quiz
id: q-pl-lp-flags
question: "A line pointer has lp_flags 2 and lp_len 0. What is it and where does the reader go next?"
options:
  - text: "A redirect: there is no tuple here, and the slot number to follow is in the lp_off field"
    correct: true
    explain: "A prune replaces the first version of a heap only tuple chain with a redirect so that index entries pointing at that slot still resolve. The offset field holds a line pointer number rather than a byte offset."
  - text: "A dead pointer: the reader stops, because the tuple is gone and nothing replaces it"
    why: "That is lp_flags 3. A dead pointer is kept only until the indexes have been cleaned of it."
  - text: "An unused slot: the reader skips it and it can be given to the next insert"
    why: "That is lp_flags 0, with lp_off 0 as well. A redirect has a target in lp_off."
  - text: "A tuple whose data is in the TOAST table, so lp_len is 0 here"
    why: "A tuple with out of line values still has its own header and length in this page. TOAST changes what is in the data, not whether there is a tuple."
```

```quiz
id: q-pl-delete
question: "You delete one row from a page and read the page again immediately. What has changed?"
options:
  - text: "Nothing in the line pointer: the delete wrote a transaction id into the tuple's xmax, and the bytes are where they were"
    correct: true
    explain: "A delete is a write inside the tuple header. The slot is still normal, the length is unchanged and the offset is unchanged. Only a vacuum or a prune frees anything."
  - text: "The slot became unused and the free space grew"
    why: "That is what a vacuum does afterwards. The delete itself does not touch the line pointer."
  - text: "The slot became a redirect pointing at nothing"
    why: "A redirect is the result of pruning an update chain, and it always has a target slot."
  - text: "The tuple was overwritten with zeroes and the page checksum changed"
    why: "Nothing is overwritten. The old version has to stay readable for transactions that can still see it."
```

```quiz
id: q-pl-vacuum-compacts
question: "A vacuum removed one dead tuple from a page. Why did the offsets of other tuples change while the number of line pointers did not?"
options:
  - text: "The tuples are compacted toward the end of the page, but slot numbers are addresses that indexes point at, so the array keeps its length"
    correct: true
    explain: "Renumbering slots would mean rewriting every index entry for the page. The tuple area is defragmented instead, which rewrites the offsets inside the line pointers."
  - text: "The array did shrink, but lower is not updated until the next insert"
    why: "lower is the end of the array and it is exact. It did not move because the array did not."
  - text: "The tuples were not moved, and the offsets changed because the page was rewritten by the write ahead log"
    why: "They were moved. The vacuum compacts the page and records the new page in the log, not the other way round."
  - text: "The offsets are relative to upper, so they all change when upper changes"
    why: "lp_off is an offset from the start of the page. Comparing it with upper is how you know which tuple is lowest."
```

```quiz
id: q-pl-hot-chain
question: "An update changed a column that no index covers, and the new version fit on the same page. What does the page look like before any vacuum?"
options:
  - text: "Two normal tuples, with the old version's t_ctid pointing at the new version's slot, and no new index entry"
    correct: true
    explain: "That is a heap only tuple update. The index entry still names the old slot, so the chain is what gets the reader to the current version."
  - text: "One tuple, because the new version overwrote the old one in place"
    why: "Nothing is updated in place here. Every update writes a new version and leaves the old one for transactions that can still see it."
  - text: "Two normal tuples and a new index entry pointing at the new slot"
    why: "The point of a heap only tuple update is that no index entry is written. That is what makes it cheap and what fillfactor buys room for."
  - text: "A redirect in the old slot and the new version in another"
    why: "The redirect appears when the chain is pruned, not when the update runs."
```

```quiz
id: q-pl-fillfactor
question: "You set fillfactor to 50 on a table of 400 small rows. What happens to its pages?"
options:
  - text: "Each page is declared full at about half, so the table takes more pages, and the room left over lets later updates stay on the same page"
    correct: true
    explain: "In the lesson the same 400 rows went from 184 rows a page over three pages to 92 rows a page over five, with 4120 bytes left free on the first page. The room is for new versions of rows already there."
  - text: "The pages are half the size, so the file is the same and the reads are cheaper"
    why: "A page is always block_size bytes. fillfactor changes how much of it an insert may use, not how big it is."
  - text: "Nothing until the table is rewritten, because fillfactor is only read by cluster and vacuum full"
    why: "It applies to inserts from the moment it is set. An existing page that is already fuller than the factor is left alone."
  - text: "Every update becomes a heap only tuple update"
    why: "Only updates that leave the indexed columns alone and find room on the page. fillfactor makes the second condition likelier, not certain."
```

```quiz
id: q-pl-special-space
question: "A page header from a btree index says special is 8176, and one from a heap table says 8192. What is the difference?"
options:
  - text: "The last 16 bytes of the index page belong to the access method, and a heap page has no access method data, so its special space is empty"
    correct: true
    explain: "For a btree those 16 bytes hold the two neighbour block numbers, the level and a flags word, which is what makes an ordered scan able to walk the leaves without going back up the tree."
  - text: "The index page is 16 bytes smaller, which is why its page size field differs"
    why: "Both pages are 8192 bytes and both say so. special is an offset inside the page, not a size."
  - text: "The heap page has not been written yet, so its special offset is still the default"
    why: "A heap page never has special space. The value is the page size for every heap page in every table."
  - text: "The 16 bytes hold the index's own checksum, which a heap page does not have"
    why: "The checksum is a header field and both kinds of page have it. The special space is access method private data."
```

```quiz
id: q-pl-checksum-zero
question: "data_checksums is on, but the checksum field of a page read with get_raw_page is 0. Why?"
options:
  - text: "The checksum is computed on the way to disk, and this copy came from the buffer cache where the page has changed since it was last written"
    correct: true
    explain: "The field is filled in by the write, and verified by the read from disk. page_checksum will compute what the value would be for a given block number, and that is the right way to see it."
  - text: "Checksums are only written for index pages, and this is a heap page"
    why: "Every page of every relation is checksummed when the setting is on. The kind of page does not come into it."
  - text: "The setting was turned on after the cluster was created, so old pages have no checksum"
    why: "In this cluster initdb turned it on. A page is checksummed the next time it is written in either case."
  - text: "get_raw_page strips the checksum so that a page cannot be forged from its output"
    why: "It copies the page byte for byte. Nothing in it is removed or masked."
```

```quiz
id: q-pl-other-engines
question: "What does the equivalent reading look like in MySQL and in SQLite?"
options:
  - text: "MySQL has 16 KB pages and views that say what is in a page in the buffer pool but not its bytes, and SQLite has 4 KB pages with the size in the file header and two virtual tables giving a row per page and the raw bytes"
    correct: true
    explain: "InnoDB's buffer pool views report the kind of page, the record count and the data size for pages that happen to be in memory. SQLite's dbstat gives one row per page and sqlite_dbpage hands back the page itself."
  - text: "Both have a page inspection module like this one, installed the same way"
    why: "Only this server has pageinspect. MySQL's page reader is a separate program outside the server, and SQLite's readings are built in rather than installed."
  - text: "All three use 8 KB pages, since that is the usual unit of a filesystem read"
    why: "The sizes in the lesson are 8192 here, 16384 in MySQL and 4096 in SQLite, and none of them is read from the filesystem."
  - text: "Neither of them stores rows in fixed size pages, which is why their files are smaller"
    why: "Both do. The page size times the page count is exactly the file in SQLite, and InnoDB reports the page size of every tablespace."
```

## What to remember

A relation file is a whole number of pages of `block_size` bytes, and 8192 is compiled into the server rather than configured.

A heap page is 24 bytes of header, then a line pointer array growing up from byte 24 to `lower`, then free space to `upper`, then the tuples growing down from the end of the page.

`lower` minus 24, divided by 4, is the number of line pointers, and `upper` is where the lowest tuple starts.

A `ctid` is a page number and a line pointer number, which is why the second half of it is a slot in the array and not a byte offset.

`lp_flags` is 0 for unused, 1 for a normal tuple, 2 for a redirect whose target slot number is in the offset field, and 3 for dead.

A delete changes nothing in the line pointer: it writes a transaction id inside the tuple.

A vacuum frees the slot, removes the tuple and compacts the rest toward the end of the page, which moves offsets but never renumbers slots.

An update whose indexed columns did not change writes the new version into the same page and points the old version's `t_ctid` at it, and a prune replaces the old version with a redirect so the index entry still resolves.

`fillfactor` declares a page full early so that later updates have room to stay on the page.

An index page is the same header with special space at the end, 16 bytes of it for a btree, holding the leaf's neighbours and its level.

The `checksum` field is zero in a page read from the buffer cache, because it is computed on the way to disk.

A free space map page is a binary tree of one byte per page, each byte the free space divided by 32 and each parent the largest of its children.

MySQL uses 16 KB pages and will tell you what is in a page through the buffer pool views, but will not show you its bytes with SQL.

SQLite uses 4 KB pages with the same slotted layout, declares the size in the file header, and exposes a row per page and the raw bytes of a page as two virtual tables.

## Practical tasks

```task
id: p-pl-header
title: "A page of your own, read field by field"
folder: /home/learner/lab/pl-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-t1
  cd /home/learner/lab/pl-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f header.txt pointers.txt tuple.txt vacuum.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5481 with its socket in the task folder, autovacuum off and an empty log line prefix, with the log going to lab.log.
  2. In header.txt, print the port, then install pageinspect and print its name and version, and print block_size as a number.
  3. Still in header.txt, create pl1_t with an integer primary key and a text column, with autovacuum disabled, insert four hundred rows of the form row 1, and print the size of the table in bytes and in pages and the length of one raw page.
  4. Finish header.txt with the page header of block zero, with the lsn replaced by the words the lsn is a log position, then the four parts of the page in one row with a boolean saying they account for 8192 bytes, and the number of line pointers worked out from lower with a boolean saying it matches what heap_page_items returns.
  5. In pointers.txt, print the lowest and highest tuple offsets and the number of distinct tuple lengths, then the first three line pointers and the last three.
  6. Still in pointers.txt, print a boolean that upper is where the tuples begin, the highest byte any tuple uses with the padding after it, the distance between the starts of the first two tuples, and the line pointers grouped by lp_flags.
  7. In tuple.txt, print the tuple header size, the data size, the tuple length and a boolean that they add up, then the forward pointer and the column count and the header offset and the data length of the first tuple, then its columns split out, then its info mask flags by name.
  8. In vacuum.txt, delete the row with id 1 and print the first two line pointers, vacuum and print them again, print the pointers grouped by lp_flags and the three offsets with the page flags. Then update the row with id 2, print the two line pointers with their forward pointers, vacuum again, print them once more, and print the slot number the redirect points at. Then stop the cluster and remove the data directory.
hints:
  - 'The page header is 24 bytes, a line pointer is 4, and lower and upper are the two offsets that divide the rest'
  - 'A literal string in the select list is the simplest way to mask a field that differs on every run'
  - 'heap_page_items returns one row per line pointer whatever the pointer holds, so count the rows for the array length'
  - 'A redirect has no tuple, so its target slot number is in the offset field rather than in t_ctid'
solution: |
  cd /home/learner/lab/pl-t1
  W=/home/learner/lab/pl-t1
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5481 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5481 -d postgres"
  $Q -tAc "select current_setting('port')" > header.txt
  $Q -c "create extension pageinspect" > /dev/null
  $Q -tAc "select extname, extversion from pg_extension where extname = 'pageinspect'" >> header.txt
  $Q -tAc "select setting::int as block_size from pg_settings where name = 'block_size'" >> header.txt
  $Q -c "create table pl1_t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into pl1_t select g, 'row ' || g from generate_series(1, 400) g" >> header.txt
  $Q -tAc "select pg_relation_size('pl1_t') as bytes, pg_relation_size('pl1_t') / 8192 as pages" >> header.txt
  $Q -tAc "select octet_length(get_raw_page('pl1_t', 0)) as bytes_in_one_page" >> header.txt
  $Q -tAc "select 'the lsn is a log position' as lsn, checksum, flags, lower, upper, special, pagesize, version, prune_xid from page_header(get_raw_page('pl1_t', 0))" >> header.txt
  $Q -tAc "select 24 as header, lower - 24 as pointers, upper - lower as free_space, 8192 - upper as tuples, 24 + (lower - 24) + (upper - lower) + (8192 - upper) = 8192 as they_account_for_the_page from page_header(get_raw_page('pl1_t', 0))" >> header.txt
  $Q -tAc "select (lower - 24) / 4 as line_pointers, (lower - 24) / 4 = (select count(*) from heap_page_items(get_raw_page('pl1_t', 0))) as the_array_length_is_the_pointer_count from page_header(get_raw_page('pl1_t', 0))" >> header.txt
  $Q -tAc "select min(lp_off) as the_lowest_offset, max(lp_off) as the_highest_offset, count(distinct lp_len) as distinct_lengths from heap_page_items(get_raw_page('pl1_t', 0))" > pointers.txt
  $Q -c "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('pl1_t', 0)) order by lp limit 3" >> pointers.txt
  $Q -c "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('pl1_t', 0)) order by lp desc limit 3" >> pointers.txt
  $Q -tAc "select upper = (select min(lp_off) from heap_page_items(get_raw_page('pl1_t', 0))) as upper_is_where_the_tuples_begin from page_header(get_raw_page('pl1_t', 0))" >> pointers.txt
  $Q -tAc "select max(lp_off + lp_len) as the_highest_byte_used, 8192 - max(lp_off + lp_len) as padding_at_the_end from heap_page_items(get_raw_page('pl1_t', 0))" >> pointers.txt
  $Q -tAc "select (select lp_off from heap_page_items(get_raw_page('pl1_t', 0)) where lp = 1) - (select lp_off from heap_page_items(get_raw_page('pl1_t', 0)) where lp = 2) as bytes_between_two_tuples" >> pointers.txt
  $Q -c "select lp_flags, count(*) from heap_page_items(get_raw_page('pl1_t', 0)) group by lp_flags order by lp_flags" >> pointers.txt
  $Q -tAc "select t_hoff as the_header, lp_len - t_hoff as the_data, lp_len as which_is_the_tuple, t_hoff + (lp_len - t_hoff) = lp_len as and_they_add_up from heap_page_items(get_raw_page('pl1_t', 0)) where lp = 1" > tuple.txt
  $Q -c "select t_ctid, t_infomask2, t_hoff, octet_length(t_data) as data_bytes from heap_page_items(get_raw_page('pl1_t', 0)) where lp = 1" >> tuple.txt
  $Q -c "select tuple_data_split('pl1_t'::regclass, t_data, t_infomask, t_infomask2, t_bits) as the_columns from heap_page_items(get_raw_page('pl1_t', 0)) where lp = 1" >> tuple.txt
  $Q -c "select raw_flags, combined_flags from heap_tuple_infomask_flags((select t_infomask from heap_page_items(get_raw_page('pl1_t', 0)) where lp = 1), (select t_infomask2 from heap_page_items(get_raw_page('pl1_t', 0)) where lp = 1))" >> tuple.txt
  $Q -c "delete from pl1_t where id = 1" > vacuum.txt
  $Q -c "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('pl1_t', 0)) order by lp limit 2" >> vacuum.txt
  $Q -c "vacuum pl1_t" >> vacuum.txt
  $Q -c "select lp, lp_off, lp_flags, lp_len from heap_page_items(get_raw_page('pl1_t', 0)) order by lp limit 2" >> vacuum.txt
  $Q -c "select lp_flags, count(*) from heap_page_items(get_raw_page('pl1_t', 0)) group by lp_flags order by lp_flags" >> vacuum.txt
  $Q -tAc "select lower, upper, upper - lower as free_space, flags from page_header(get_raw_page('pl1_t', 0))" >> vacuum.txt
  $Q -c "update pl1_t set note = 'changed' where id = 2" >> vacuum.txt
  $Q -c "select lp, lp_off, lp_flags, lp_len, t_ctid from heap_page_items(get_raw_page('pl1_t', 0)) where lp in (1, 2) order by lp" >> vacuum.txt
  $Q -c "vacuum pl1_t" >> vacuum.txt
  $Q -c "select lp, lp_off, lp_flags, lp_len, t_ctid from heap_page_items(get_raw_page('pl1_t', 0)) where lp in (1, 2) order by lp" >> vacuum.txt
  $Q -tAc "select lp_off as the_slot_it_redirects_to from heap_page_items(get_raw_page('pl1_t', 0)) where lp_flags = 2" >> vacuum.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  rm -rf "$D"
checks:
  - name: "the page header and its arithmetic"
    run: cd /home/learner/lab/pl-t1 && test -s header.txt && cat header.txt
    expect: |
      5481
      pageinspect|1.13
      8192
      CREATE TABLE
      INSERT 0 400
      24576|3
      8192
      the lsn is a log position|0|0|764|792|8192|8192|4|0
      24|740|28|7400|t
      185|t
  - name: "the line pointer array"
    run: cd /home/learner/lab/pl-t1 && test -s pointers.txt && cat pointers.txt
    expect: |
      792|8152|3
       lp | lp_off | lp_flags | lp_len 
      ----+--------+----------+--------
        1 |   8152 |        1 |     34
        2 |   8112 |        1 |     34
        3 |   8072 |        1 |     34
      (3 rows)

       lp  | lp_off | lp_flags | lp_len 
      -----+--------+----------+--------
       185 |    792 |        1 |     36
       184 |    832 |        1 |     36
       183 |    872 |        1 |     36
      (3 rows)

      t
      8186|6
      40
       lp_flags | count 
      ----------+-------
              1 |   185
      (1 row)
  - name: "one tuple"
    run: cd /home/learner/lab/pl-t1 && test -s tuple.txt && cat tuple.txt
    expect: |
      24|10|34|t
       t_ctid | t_infomask2 | t_hoff | data_bytes 
      --------+-------------+--------+------------
       (0,1)  |           2 |     24 |         10
      (1 row)

                  the_columns            
      -----------------------------------
       {"\\x01000000","\\x0d726f772031"}
      (1 row)

                    raw_flags               | combined_flags 
      --------------------------------------+----------------
       {HEAP_HASVARWIDTH,HEAP_XMAX_INVALID} | {}
      (1 row)
  - name: "a delete, a vacuum, an update and a redirect"
    run: cd /home/learner/lab/pl-t1 && test -s vacuum.txt && cat vacuum.txt
    expect: |
      DELETE 1
       lp | lp_off | lp_flags | lp_len 
      ----+--------+----------+--------
        1 |   8152 |        1 |     34
        2 |   8112 |        1 |     34
      (2 rows)

      VACUUM
       lp | lp_off | lp_flags | lp_len 
      ----+--------+----------+--------
        1 |      0 |        0 |      0
        2 |   8152 |        1 |     34
      (2 rows)

       lp_flags | count 
      ----------+-------
              0 |     1
              1 |   184
      (2 rows)

      764|832|68|5
      UPDATE 1
       lp | lp_off | lp_flags | lp_len | t_ctid 
      ----+--------+----------+--------+--------
        1 |    792 |        1 |     36 | (0,1)
        2 |   8152 |        1 |     34 | (0,1)
      (2 rows)

      VACUUM
       lp | lp_off | lp_flags | lp_len | t_ctid 
      ----+--------+----------+--------+--------
        1 |   8152 |        1 |     36 | (0,1)
        2 |      1 |        2 |      0 | 
      (2 rows)

      1
```

```task
id: p-pl-index
title: "An index page, a free space map page and the sums"
folder: /home/learner/lab/pl-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-t2
  cd /home/learner/lab/pl-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f index.txt fsm.txt checksum.txt sums.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5482 with its socket in the task folder, autovacuum off and an empty log line prefix. Install pageinspect, pgstattuple and pg_freespacemap.
  2. Create pl2_t with an integer primary key and a text column, with autovacuum disabled, insert four hundred rows, then delete the row with id 1, vacuum, update the row with id 2, and vacuum again, so that the readings below have a history behind them.
  3. In index.txt, print the size of the primary key index in bytes and pages, then the whole metapage, then the statistics of block one with its type and item counts and its neighbours and its level.
  4. Still in index.txt, print the three offsets of the index page with the size of its special space, a boolean that a heap page has none, the first three items of the index page, the item count with a boolean that there is one per row, and the gap in the page against what the index calls free space with the difference between them.
  5. In fsm.txt, print the first six lines of the free space map page and the number of its non zero slots, and the size of the map in pages.
  6. Finish fsm.txt with the free space of every page from pg_freespace, then the first byte of the map page with a boolean saying that byte times thirty two is the largest free space in the table.
  7. In checksum.txt, print the data_checksums setting, a boolean that the checksum field of the page we read is zero, and three booleans about page_checksum: that it returns a number, that it returns the same number twice, and that a different block number gives a different answer.
  8. In sums.txt, print the bytes of live tuples on page zero, then pgstattuple for the table and pgstatindex for the index. Then print one row per page with its live tuples and its free bytes, and finish with the live tuples across all the pages, the rows the table holds, and a boolean that the free space of the pages is the free space pgstattuple reports. Then stop the cluster and remove the data directory.
hints:
  - 'bt_metap and bt_page_stats and bt_page_items all take the index name, and block zero of a btree is the metapage rather than a page of entries'
  - 'The index reports usable free space, which is one item pointer less than the gap between lower and upper'
  - 'A free space map byte is the free space divided by 32, so multiply it back to compare it with pg_freespace'
  - 'page_checksum takes a block number because the number is part of what is checksummed'
solution: |
  cd /home/learner/lab/pl-t2
  W=/home/learner/lab/pl-t2
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5482 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5482 -d postgres"
  $Q -c "create extension pageinspect" -c "create extension pgstattuple" -c "create extension pg_freespacemap" > /dev/null
  $Q -c "create table pl2_t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into pl2_t select g, 'row ' || g from generate_series(1, 400) g" > /dev/null
  $Q -c "delete from pl2_t where id = 1" -c "vacuum pl2_t" -c "update pl2_t set note = 'changed' where id = 2" -c "vacuum pl2_t" > /dev/null
  $Q -tAc "select pg_relation_size('pl2_t_pkey') as bytes, pg_relation_size('pl2_t_pkey') / 8192 as pages" > index.txt
  $Q -c "select magic, version, root, level, fastroot, fastlevel, last_cleanup_num_delpages, last_cleanup_num_tuples, allequalimage from bt_metap('pl2_t_pkey')" >> index.txt
  $Q -c "select type, live_items, dead_items, avg_item_size, page_size, free_size, btpo_prev, btpo_next, btpo_level from bt_page_stats('pl2_t_pkey', 1)" >> index.txt
  $Q -tAc "select lower, upper, special, 8192 - special as the_special_space from page_header(get_raw_page('pl2_t_pkey', 1))" >> index.txt
  $Q -tAc "select special = 8192 as a_heap_page_has_no_special_space from page_header(get_raw_page('pl2_t', 0))" >> index.txt
  $Q -c "select itemoffset, ctid, itemlen, nulls, vars, data from bt_page_items('pl2_t_pkey', 1) order by itemoffset limit 3" >> index.txt
  $Q -tAc "select count(*) as items_on_the_page, count(*) = (select count(*) from pl2_t) as one_per_row from bt_page_items('pl2_t_pkey', 1)" >> index.txt
  $Q -tAc "select (select upper - lower from page_header(get_raw_page('pl2_t_pkey', 1))) as the_gap_in_the_page, (select free_size from bt_page_stats('pl2_t_pkey', 1)) as what_the_index_calls_free, (select upper - lower from page_header(get_raw_page('pl2_t_pkey', 1))) - (select free_size from bt_page_stats('pl2_t_pkey', 1)) as the_difference_is_one_item_pointer" >> index.txt
  $Q -tAc "select fsm_page_contents(get_raw_page('pl2_t', 'fsm', 0))" | head -6 > fsm.txt
  $Q -tAc "select count(*) as non_zero_slots from regexp_split_to_table(fsm_page_contents(get_raw_page('pl2_t', 'fsm', 0)), '\n') as s where s <> ''" >> fsm.txt
  $Q -tAc "select pg_relation_size('pl2_t', 'fsm') / 8192 as pages_in_the_map" >> fsm.txt
  $Q -c "select blkno, avail from pg_freespace('pl2_t'::regclass) order by blkno" >> fsm.txt
  $Q -tAc "select split_part(split_part(fsm_page_contents(get_raw_page('pl2_t', 'fsm', 0)), E'\n', 1), ': ', 2)::int as the_root_byte, split_part(split_part(fsm_page_contents(get_raw_page('pl2_t', 'fsm', 0)), E'\n', 1), ': ', 2)::int * 32 = (select max(avail) from pg_freespace('pl2_t'::regclass)) as times_thirty_two_is_the_largest_free_space" >> fsm.txt
  $Q -tAc "select setting as data_checksums from pg_settings where name = 'data_checksums'" > checksum.txt
  $Q -tAc "select checksum = 0 as the_field_is_zero_in_this_copy from page_header(get_raw_page('pl2_t', 0))" >> checksum.txt
  $Q -tAc "select page_checksum(get_raw_page('pl2_t', 0), 0) <> 0 as computing_one_gives_a_number, page_checksum(get_raw_page('pl2_t', 0), 0) = page_checksum(get_raw_page('pl2_t', 0), 0) as the_same_one_twice, page_checksum(get_raw_page('pl2_t', 0), 0) <> page_checksum(get_raw_page('pl2_t', 0), 1) as and_the_block_number_is_an_input" >> checksum.txt
  $Q -tAc "select sum(lp_len) as tuple_bytes_on_page_zero from heap_page_items(get_raw_page('pl2_t', 0)) where lp_flags = 1" > sums.txt
  $Q -c "select table_len, tuple_count, tuple_len, tuple_percent, dead_tuple_count, dead_tuple_len, free_space, free_percent from pgstattuple('pl2_t')" >> sums.txt
  $Q -c "select version, tree_level, index_size, root_block_no, internal_pages, leaf_pages, empty_pages, deleted_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('pl2_t_pkey')" >> sums.txt
  $Q -c "select g as blkno, (select count(*) from heap_page_items(get_raw_page('pl2_t', g)) where lp_flags = 1) as live_tuples, (select upper - lower from page_header(get_raw_page('pl2_t', g))) as free_bytes from generate_series(0, pg_relation_size('pl2_t') / 8192 - 1) g order by g" >> sums.txt
  $Q -tAc "select sum((select count(*) from heap_page_items(get_raw_page('pl2_t', g)) where lp_flags = 1)) as live_tuples_in_the_pages, (select count(*) from pl2_t) as rows_in_the_table, sum((select upper - lower from page_header(get_raw_page('pl2_t', g)))) = (select free_space from pgstattuple('pl2_t')) as the_free_space_adds_up from generate_series(0, pg_relation_size('pl2_t') / 8192 - 1) g" >> sums.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  rm -rf "$D"
checks:
  - name: "an index page"
    run: cd /home/learner/lab/pl-t2 && test -s index.txt && cat index.txt
    expect: |
      16384|2
       magic  | version | root | level | fastroot | fastlevel | last_cleanup_num_delpages | last_cleanup_num_tuples | allequalimage 
      --------+---------+------+-------+----------+-----------+---------------------------+-------------------------+---------------
       340322 |       4 |    1 |     0 |        1 |         0 |                         0 |                      -1 | t
      (1 row)

       type | live_items | dead_items | avg_item_size | page_size | free_size | btpo_prev | btpo_next | btpo_level 
      ------+------------+------------+---------------+-----------+-----------+-----------+-----------+------------
       l    |        399 |          0 |            16 |      8192 |       168 |         0 |         0 |          0
      (1 row)

      1620|1792|8176|16
      t
       itemoffset | ctid  | itemlen | nulls | vars |          data           
      ------------+-------+---------+-------+------+-------------------------
                1 | (0,2) |      16 | f     | f    | 02 00 00 00 00 00 00 00
                2 | (0,3) |      16 | f     | f    | 03 00 00 00 00 00 00 00
                3 | (0,4) |      16 | f     | f    | 04 00 00 00 00 00 00 00
      (3 rows)

      399|t
      172|168|4
  - name: "a free space map page"
    run: cd /home/learner/lab/pl-t2 && test -s fsm.txt && cat fsm.txt
    expect: |
      0: 213
      1: 213
      3: 213
      7: 213
      15: 213
      31: 213
      14
      3
       blkno | avail 
      -------+-------
           0 |    64
           1 |     0
           2 |  6816
      (3 rows)

      213|t
  - name: "the checksum field"
    run: cd /home/learner/lab/pl-t2 && test -s checksum.txt && cat checksum.txt
    expect: |
      on
      t
      t|t|t
  - name: "the sums over the whole relation"
    run: cd /home/learner/lab/pl-t2 && test -s sums.txt && cat sums.txt
    expect: |
      6520
       table_len | tuple_count | tuple_len | tuple_percent | dead_tuple_count | dead_tuple_len | free_space | free_percent 
      -----------+-------------+-----------+---------------+------------------+----------------+------------+--------------
           24576 |         399 |     14260 |         58.02 |                0 |              0 |       6944 |        28.26
      (1 row)

       version | tree_level | index_size | root_block_no | internal_pages | leaf_pages | empty_pages | deleted_pages | avg_leaf_density | leaf_fragmentation 
      ---------+------------+------------+---------------+----------------+------------+-------------+---------------+------------------+--------------------
             4 |          0 |      16384 |             1 |              0 |          1 |           0 |             0 |            97.89 |                  0
      (1 row)

       blkno | live_tuples | free_bytes 
      -------+-------------+------------
           0 |         184 |         68
           1 |         185 |         28
           2 |          30 |       6848
      (3 rows)

      399|399|t
```

```task
id: p-pl-engines
title: "fillfactor, an update that does not fit, and the other engines"
folder: /home/learner/lab/pl-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pl-t3
  cd /home/learner/lab/pl-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f fill.txt update.txt mysql.txt sqlite.txt pl3.db initdb.log lab.log
  mysql learner -e "drop table if exists pl3_m" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5483 with its socket in the task folder, autovacuum off and an empty log line prefix, and install pageinspect.
  2. Create two tables with the same two columns and an integer primary key, pl3_t with autovacuum disabled and pl3_f with autovacuum disabled and fillfactor 50, and insert the same four hundred rows into each.
  3. In fill.txt, print the storage parameters of both tables, the live tuples on page zero of each, the pages each table takes, and the free space on page zero of each with a boolean saying the second is about half a page.
  4. In update.txt, update the row with id 1 in both tables, then print the first line pointer of page zero of each with its forward pointer, then a boolean per table saying whether the new version stayed on page zero, and the page counts after the update.
  5. Finish update.txt by dropping both tables and the extension, stopping the cluster cleanly, saying the pid file is gone, and removing the data directory.
  6. In mysql.txt, print the InnoDB page size in bytes and in kilobytes and the page size of the mysql tablespace. Then create pl3_m as an InnoDB table with an integer primary key and a short string column, insert four hundred rows, and print the row count.
  7. Finish mysql.txt with the page kinds of the buffer pool that are present, then for the pages of your own table the count and the records on them and a boolean that the data of a page fits in a page and the number of indexes they belong to, then the views of the information schema whose name mentions a page, then drop the table.
  8. In sqlite.txt, make pl3.db with pl3_q and four hundred rows, print the page size and the page count, the first sixteen bytes of the file and the eight after them as hexadecimal, then a row per page from dbstat and the same grouped by page type, then the page count and the length of one page from sqlite_dbpage, then what dbstat adds up to against the page size times the page count with the size of the file beside it, and the integrity check.
hints:
  - 'fillfactor is a storage parameter, so it shows up in reloptions beside the autovacuum switch'
  - 'A new version that does not fit on the page goes to another page, and t_ctid in the old version says which'
  - 'The buffer pool view names a table with its schema, so match it with like rather than with equality'
  - 'od with a skip and a count prints any window of a file, and the SQLite header fields are in the first twenty four bytes'
solution: |
  cd /home/learner/lab/pl-t3
  W=/home/learner/lab/pl-t3
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5483 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5483 -d postgres"
  $Q -c "create extension pageinspect" > /dev/null
  $Q -c "create table pl3_t (id int primary key, note text) with (autovacuum_enabled = false)" -c "create table pl3_f (id int primary key, note text) with (fillfactor = 50, autovacuum_enabled = false)" > /dev/null
  $Q -c "insert into pl3_t select g, 'row ' || g from generate_series(1, 400) g" -c "insert into pl3_f select g, 'row ' || g from generate_series(1, 400) g" > /dev/null
  $Q -tAc "select relname, reloptions from pg_class where relname in ('pl3_t', 'pl3_f') order by relname" > fill.txt
  $Q -tAc "select (select count(*) from heap_page_items(get_raw_page('pl3_t', 0)) where lp_flags = 1) as rows_per_page_at_100, (select count(*) from heap_page_items(get_raw_page('pl3_f', 0)) where lp_flags = 1) as rows_per_page_at_50" >> fill.txt
  $Q -tAc "select pg_relation_size('pl3_t') / 8192 as pages_at_100, pg_relation_size('pl3_f') / 8192 as pages_at_50" >> fill.txt
  $Q -tAc "select (select upper - lower from page_header(get_raw_page('pl3_t', 0))) as free_at_100, (select upper - lower from page_header(get_raw_page('pl3_f', 0))) as free_at_50, (select upper - lower from page_header(get_raw_page('pl3_f', 0))) > 4096 - 256 as which_is_about_half_the_page" >> fill.txt
  $Q -c "update pl3_t set note = 'changed' where id = 1" -c "update pl3_f set note = 'changed' where id = 1" > update.txt
  $Q -c "select 'pl3_t' as which, lp, lp_off, lp_flags, lp_len, t_ctid from heap_page_items(get_raw_page('pl3_t', 0)) where lp = 1" >> update.txt
  $Q -c "select 'pl3_f' as which, lp, lp_off, lp_flags, lp_len, t_ctid from heap_page_items(get_raw_page('pl3_f', 0)) where lp = 1" >> update.txt
  $Q -tAc "select (select t_ctid::text from heap_page_items(get_raw_page('pl3_t', 0)) where lp = 1) like '(0,%' as the_new_version_stayed_on_page_zero_at_100, (select t_ctid::text from heap_page_items(get_raw_page('pl3_f', 0)) where lp = 1) like '(0,%' as and_at_50" >> update.txt
  $Q -tAc "select pg_relation_size('pl3_t') / 8192 as pages_at_100_after_the_update, pg_relation_size('pl3_f') / 8192 as pages_at_50_after_the_update" >> update.txt
  $Q -c "drop table pl3_t" -c "drop table pl3_f" -c "drop extension pageinspect" > /dev/null
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  test -f "$D"/postmaster.pid || echo "the pid file is gone" >> update.txt
  rm -rf "$D"
  mysql learner -N -e "select @@innodb_page_size as bytes, @@innodb_page_size / 1024 as kilobytes" > mysql.txt
  mysql learner -t -e "select name, page_size, zip_page_size, space_type from information_schema.innodb_tablespaces where name = 'mysql'" >> mysql.txt
  mysql learner -e "create table pl3_m (id int primary key, note varchar(40)) engine = innodb"
  mysql learner -e "insert into pl3_m select seq, concat('row ', seq) from (with recursive s (seq) as (select 1 union all select seq + 1 from s where seq < 400) select seq from s) x"
  mysql learner -N -e "select count(*) as rows_in_the_table from pl3_m" >> mysql.txt
  mysql learner -t -e "select page_type, count(*) > 0 as in_the_buffer_pool from information_schema.innodb_buffer_page where page_type in ('INDEX', 'SYSTEM', 'UNDO_LOG') group by page_type order by page_type" >> mysql.txt
  mysql learner -t -e "select count(*) as pages_of_ours, sum(number_records) as records_on_them, max(data_size) <= @@innodb_page_size as inside_one_page, count(distinct index_name) as indexes_they_belong_to from information_schema.innodb_buffer_page where table_name like '%pl3_m%' and page_type = 'INDEX'" >> mysql.txt
  mysql learner -N -e "select table_name from information_schema.tables where table_schema = 'information_schema' and table_name like '%PAGE%' order by 1" >> mysql.txt
  mysql learner -e "drop table pl3_m"
  sqlite3 pl3.db "create table pl3_q (id integer primary key, note text)" "insert into pl3_q select value, 'row ' || value from generate_series(1, 400)"
  sqlite3 pl3.db "pragma page_size" "pragma page_count" > sqlite.txt
  od -An -tx1 -N 16 pl3.db >> sqlite.txt
  od -An -tx1 -j 16 -N 8 pl3.db >> sqlite.txt
  sqlite3 -table pl3.db "select name, path, pageno, pagetype, ncell, payload, unused, pgsize from dbstat order by pageno" >> sqlite.txt
  sqlite3 -table pl3.db "select pagetype, count(*) as pages, sum(ncell) as cells, sum(payload) as payload_bytes, sum(unused) as unused_bytes from dbstat group by pagetype order by pagetype" >> sqlite.txt
  sqlite3 pl3.db "select count(*) as pages_in_the_file from sqlite_dbpage" >> sqlite.txt
  sqlite3 pl3.db "select length(data) as bytes_in_one_page from sqlite_dbpage where pgno = 2" >> sqlite.txt
  sqlite3 -table pl3.db "select sum(pgsize) as what_dbstat_adds_up_to, (select * from pragma_page_size) * (select * from pragma_page_count) as page_size_times_page_count from dbstat" >> sqlite.txt
  ls -l pl3.db | awk '{print $5, "bytes in the file"}' >> sqlite.txt
  sqlite3 pl3.db "pragma integrity_check" >> sqlite.txt
  rm -f pl3.db
checks:
  - name: "what fillfactor does to a page"
    run: cd /home/learner/lab/pl-t3 && test -s fill.txt && cat fill.txt
    expect: |
      pl3_f|{fillfactor=50,autovacuum_enabled=false}
      pl3_t|{autovacuum_enabled=false}
      185|92
      3|5
      28|4120|t
  - name: "an update with and without room"
    run: cd /home/learner/lab/pl-t3 && test -s update.txt && cat update.txt
    expect: |
      UPDATE 1
      UPDATE 1
       which | lp | lp_off | lp_flags | lp_len | t_ctid 
      -------+----+--------+----------+--------+--------
       pl3_t |  1 |   8152 |        1 |     34 | (2,31)
      (1 row)

       which | lp | lp_off | lp_flags | lp_len | t_ctid 
      -------+----+--------+----------+--------+--------
       pl3_f |  1 |   8152 |        1 |     34 | (0,93)
      (1 row)

      f|t
      3|5
      the pid file is gone
  - name: "pages in MySQL"
    run: cd /home/learner/lab/pl-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      16384	16.0000
      +-------+-----------+---------------+------------+
      | name  | page_size | zip_page_size | space_type |
      +-------+-----------+---------------+------------+
      | mysql |     16384 |             0 | General    |
      +-------+-----------+---------------+------------+
      400
      +-----------+--------------------+
      | page_type | in_the_buffer_pool |
      +-----------+--------------------+
      | INDEX     |                  1 |
      | SYSTEM    |                  1 |
      | UNDO_LOG  |                  1 |
      +-----------+--------------------+
      +---------------+-----------------+-----------------+------------------------+
      | pages_of_ours | records_on_them | inside_one_page | indexes_they_belong_to |
      +---------------+-----------------+-----------------+------------------------+
      |             1 |             400 |               1 |                      1 |
      +---------------+-----------------+-----------------+------------------------+
      INNODB_BUFFER_PAGE
      INNODB_BUFFER_PAGE_LRU
  - name: "pages in SQLite"
    run: cd /home/learner/lab/pl-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      4096
      4
       53 51 4c 69 74 65 20 66 6f 72 6d 61 74 20 33 00
       10 00 01 01 00 40 20 20
      +---------------+-------+--------+----------+-------+---------+--------+--------+
      |     name      | path  | pageno | pagetype | ncell | payload | unused | pgsize |
      +---------------+-------+--------+----------+-------+---------+--------+--------+
      | sqlite_schema | /     | 1      | leaf     | 1     | 76      | 3908   | 4096   |
      | pl3_q         | /     | 2      | internal | 1     | 0       | 4076   | 4096   |
      | pl3_q         | /000/ | 3      | leaf     | 288   | 2772    | 3      | 4096   |
      | pl3_q         | /001/ | 4      | leaf     | 112   | 1120    | 2408   | 4096   |
      +---------------+-------+--------+----------+-------+---------+--------+--------+
      +----------+-------+-------+---------------+--------------+
      | pagetype | pages | cells | payload_bytes | unused_bytes |
      +----------+-------+-------+---------------+--------------+
      | internal | 1     | 1     | 0             | 4076         |
      | leaf     | 3     | 401   | 3968          | 6319         |
      +----------+-------+-------+---------------+--------------+
      4
      4096
      +------------------------+----------------------------+
      | what_dbstat_adds_up_to | page_size_times_page_count |
      +------------------------+----------------------------+
      | 16384                  | 16384                      |
      +------------------------+----------------------------+
      16384 bytes in the file
      ok
```
