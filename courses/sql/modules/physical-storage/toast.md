---
id: toast
title: "TOAST"
objective: "Say when a value is compressed and moved out of line, read its TOAST table, and set a column's storage strategy."
objectives:
  - "Say what happens to a value that will not fit in a page, in the order it happens."
  - "Read the chunks of a toasted value out of its TOAST table and add them up."
  - "Decode the eighteen byte pointer a toasted value leaves in the row."
  - "Choose a storage strategy and a compression method per column, and say what each one costs."
---

A page is 8192 bytes and a tuple has to fit in one. A `text` column has no declared limit. Those two sentences cannot both be true of a row holding a megabyte of text, and the thing that makes them both true is called TOAST, which stands for The Oversized Attribute Storage Technique and is the reason you have never had to think about any of this.

What it does, in order, for every variable width value on its way into a row that is too large: compress the value, and if the row still does not fit, move the value out of the row into a table of its own, in chunks, leaving an eighteen byte pointer behind. Both halves are per column and both can be turned off. This lesson watches each step happen, reads the chunks, decodes the pointer, and then changes the strategy and watches the behaviour change with it.

It matters outside the internals because three things people hit in practice come straight out of this mechanism. A table whose size does not match the sum of its columns is one, and the module on [[large-tables]] measures it. A query that is slow only when it selects the big column is another, since the chunks are a separate table with a separate index and reading them is extra work the plan does not mention. And a `substring` of the first few bytes of a huge value being fast or slow depending on one `alter table` is the third, which the lesson proves with a counter.

## The lab

A cluster of our own, on a port of its own, with autovacuum off, since a vacuum of a TOAST table is one of the things the lesson wants to run on purpose.

```console runnable
$ mkdir -p /home/learner/lab/to && cd /home/learner/lab/to && echo "a folder of our own"
a folder of our own
```

```console runnable
$ W=/home/learner/lab/to && D=$W/pgd && initdb -D $D -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && echo "initdb exit $?"
initdb exit 0
```

```console runnable
$ pg_ctl -D $D -l $W/lab.log -o "-p 5497 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start
waiting for server to start.... done
server started
```

`pageinspect` again, because the pointer left behind in the row is only visible at the byte level.

```console runnable
$ Q="psql -w -X -h $W -p 5497 -d postgres" && $Q -c "create extension pageinspect" && $Q -tAc "select current_setting('port')"
CREATE EXTENSION
5497
```

## The two numbers that decide everything

The chunk size is in the control file, next to the page size and the segment size, because it is one of the constants the on disk format depends on. It is 1996 bytes.

```console runnable
$ pg_controldata -D $D | grep -i toast
Maximum size of a TOAST chunk:        1996
```

Those three numbers are the whole mechanism. The page is 8192 bytes. A tuple is toasted until it fits in 2032 bytes, which is a quarter of the page less the page header, so that four rows of the largest tolerated size still fit in one page. And a value that goes out of line is cut into pieces of 1996 bytes, which is chosen so that four chunks plus their headers fit in a page of the TOAST table.

```console runnable
$ $Q -tAc "select 8192 as block_size, 2032 as the_threshold_a_tuple_must_fit_in, 1996 as the_largest_chunk"
8192|2032|1996
```

The 2032 is the only one of the three you cannot read from the server: it is a compile time constant called `TOAST_TUPLE_THRESHOLD`. The 1996 is in the control file as the largest chunk, and the 8192 is `block_size`.

## Every variable width column gets a table of its own

Create an ordinary table with a `text` column and the server creates a second relation beside it without being asked.

```console runnable
$ $Q -c "create table to_t (id int primary key, note text) with (autovacuum_enabled = false)"
CREATE TABLE
```

`pg_class.reltoastrelid` is the link. It is zero for a table with no column that could ever need toasting, and the oid of a relation in the `pg_toast` schema for a table that has one.

```console runnable
$ $Q -tAc "select relname, reltoastrelid <> 0 as it_has_a_toast_table, (select relname from pg_class c2 where c2.oid = c1.reltoastrelid) as the_toast_table from pg_class c1 where c1.oid = 'to_t'::regclass"
to_t|t|pg_toast_16430
```

That relation is a real heap with a real file, which starts at zero pages because nothing has been toasted yet.

```console runnable
$ $Q -tAc "select relname, relkind, relpages, (select count(*) from pg_attribute where attrelid = c.oid and attnum > 0) as columns from pg_class c where oid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)"
pg_toast_16430|t|0|3
```

It has three columns, the same three for every TOAST table in every database. `chunk_id` is an oid that identifies one toasted value, `chunk_seq` numbers the pieces of that value from zero, and `chunk_data` is the piece itself as `bytea`. Note the storage of the three: all `p`, for plain. A TOAST table may not have a TOAST table.

```console runnable
$ $Q -c "select attname, atttypid::regtype as type, attlen, attstorage from pg_attribute where attrelid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass) and attnum > 0 order by attnum"
  attname   |  type   | attlen | attstorage 
------------+---------+--------+------------
 chunk_id   | oid     |      4 | p
 chunk_seq  | integer |      4 | p
 chunk_data | bytea   |     -1 | p
(3 rows)
```

And it has an index, on the first two columns, unique. That is how a chunk is found: given the value id out of the pointer and the sequence number you want, one index lookup. It is also why reading a toasted column is a second index scan that no plan line mentions.

```console runnable
$ $Q -c "select indexrelid::regclass as the_index, indisunique, indnatts from pg_index where indrelid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)"
           the_index           | indisunique | indnatts 
-------------------------------+-------------+----------
 pg_toast.pg_toast_16430_index | t           |        2
(1 row)
```

Back on our own table, the storage strategy is recorded per column in `pg_attribute.attstorage`, one letter. The integer is `p` because a four byte fixed width value is never toasted and never compressed. The text is `x`, extended, which is the default for every variable width type and means compress first, then move out of line if that was not enough.

```console runnable
$ $Q -c "select attname, atttypid::regtype as type, attstorage, case attstorage when 'p' then 'plain' when 'x' then 'extended' when 'e' then 'external' when 'm' then 'main' end as what_it_means from pg_attribute where attrelid = 'to_t'::regclass and attnum > 0 order by attnum"
 attname |  type   | attstorage | what_it_means 
---------+---------+------------+---------------
 id      | integer | p          | plain
 note    | text    | x          | extended
(2 rows)
```

The name of the TOAST table is the string `pg_toast_` and the oid of the table it belongs to, so it is different in your cluster. Keep it in a shell variable and the rest of the lesson can read it by name.

```console runnable
$ T=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)") && echo "the toast table is $T"
the toast table is pg_toast_16430
```

## A short value stays where it is

Five characters of text. The value takes six bytes in the row, which is the five plus a one byte length header, and the TOAST table is still empty.

```console runnable
$ $Q -c "insert into to_t values (1, 'hello')" && $Q -tAc "select octet_length(note) as the_value_is_bytes, pg_column_size(note) as what_it_takes_in_the_row, pg_column_size(note) - octet_length(note) as the_length_header from to_t where id = 1"
INSERT 0 1
5|6|1
```

```console runnable
$ $Q -tAc "select count(*) as chunks_in_the_toast_table from pg_toast.$T"
0
```

The one byte header is worth a note. A variable width value in Postgres carries its own length, and for a value shorter than 127 bytes that length is one byte rather than four, which is the single most effective size optimisation in the whole storage layer and the reason the module on [[data-types]] tells you to stop worrying about `varchar(10)` against `text`.

## A compressible value is squeezed first

Ten thousand identical characters. The value is ten thousand bytes long and it takes 125 bytes in the row.

```console runnable
$ $Q -c "insert into to_t values (2, repeat('a', 10000))" && $Q -tAc "select octet_length(note) as the_value_is_bytes, pg_column_size(note) as what_it_takes_in_the_row, round(pg_column_size(note)::numeric / octet_length(note), 4) as the_ratio from to_t where id = 2"
INSERT 0 1
10000|125|0.0125
```

`pg_column_size` reports what the value occupies where it is stored, and `octet_length` reports its real length, so the ratio between them is the compression ratio. One and a quarter percent, for text that is this repetitive.

`pg_column_compression` names the method that was used, or returns null for a value that was not compressed.

```console runnable
$ $Q -tAc "select pg_column_compression(note) as how_it_was_compressed from to_t where id = 2"
pglz
```

And the TOAST table is still empty. Nothing moved out of line, because after compression the row fits in 2032 bytes with room to spare. This is the step people forget: a value does not go out of line because it is large, it goes out of line because it is large after compression.

```console runnable
$ $Q -tAc "select count(*) as chunks_in_the_toast_table from pg_toast.$T"
0
```

## An incompressible value leaves the row

Four hundred md5 hashes glued together: 12800 characters of hexadecimal, which pglz cannot do anything with. `pg_column_size` reports 12800, equal to the length, and `pg_column_compression` returns null, which this reading prints as the words not compressed.

```console runnable
$ $Q -c "insert into to_t select 3, string_agg(md5(g::text), '') from generate_series(1, 400) g" && $Q -tAc "select octet_length(note) as the_value_is_bytes, pg_column_size(note) as what_it_takes_in_the_row, coalesce(pg_column_compression(note), 'not compressed') as compression from to_t where id = 3"
INSERT 0 1
12800|12800|not compressed
```

Now the TOAST table has rows. Seven of them, numbered zero to six, holding 12800 bytes between them.

```console runnable
$ $Q -tAc "select count(*) as chunks, min(chunk_seq) as first_chunk, max(chunk_seq) as last_chunk, sum(length(chunk_data)) as bytes_in_the_chunks from pg_toast.$T"
7|0|6|12800
```

Six chunks of exactly 1996 bytes and a seventh with the remainder.

```console runnable
$ $Q -c "select chunk_id, chunk_seq, length(chunk_data) as bytes from pg_toast.$T order by chunk_seq limit 4"
 chunk_id | chunk_seq | bytes 
----------+-----------+-------
    16438 |         0 |  1996
    16438 |         1 |  1996
    16438 |         2 |  1996
    16438 |         3 |  1996
(4 rows)
```

```console runnable
$ $Q -c "select chunk_id, chunk_seq, length(chunk_data) as bytes from pg_toast.$T order by chunk_seq desc limit 2"
 chunk_id | chunk_seq | bytes 
----------+-----------+-------
    16438 |         6 |   824
    16438 |         5 |  1996
(2 rows)
```

The chunks hold exactly what the row reports as the size of the value, which is the first thing to check when a TOAST table looks too large for the table above it.

```console runnable
$ $Q -tAc "select (select sum(length(chunk_data)) from pg_toast.$T) as the_chunks_hold, (select pg_column_size(note) from to_t where id = 3) as the_row_says, (select sum(length(chunk_data))::int from pg_toast.$T) = (select pg_column_size(note) from to_t where id = 3) as they_are_the_same_bytes"
12800|12800|t
```

And the number of chunks is the arithmetic you would expect: the stored size divided by 1996, rounded up.

```console runnable
$ $Q -tAc "select 1996 as the_chunk_size, ceil((select pg_column_size(note)::numeric from to_t where id = 3) / 1996) as chunks_that_needs, (select count(*) from pg_toast.$T) as chunks_there_are"
1996|7|7
```

## What is left behind in the row

Three rows in the page now. The first is the short one at 34 bytes, the second is the compressed one at 153 bytes, which is the 24 byte header plus 129 bytes of data for an integer and a 125 byte compressed value. The third is the toasted one, and it is 46 bytes.

```console runnable
$ $Q -c "select lp, lp_len, t_hoff, lp_len - t_hoff as data, t_infomask from heap_page_items(get_raw_page('to_t', 0)) order by lp"
 lp | lp_len | t_hoff | data | t_infomask 
----+--------+--------+------+------------
  1 |     34 |     24 |   10 |       2306
  2 |    153 |     24 |  129 |       2306
  3 |     46 |     24 |   22 |       2310
(3 rows)
```

The info mask of the third row is 2310 rather than 2306, and the extra four is the bit that says this tuple has a value stored out of line.

```console runnable
$ $Q -c "select lp, raw_flags from heap_page_items(get_raw_page('to_t', 0)) t, heap_tuple_infomask_flags(t.t_infomask, t.t_infomask2) f order by lp"
 lp |                                 raw_flags                                 
----+---------------------------------------------------------------------------
  1 | {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID}
  2 | {HEAP_HASVARWIDTH,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID}
  3 | {HEAP_HASVARWIDTH,HEAP_HASEXTERNAL,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID}
(3 rows)
```

`HEAP_HASEXTERNAL` is a hint to anything reading the tuple that at least one of its values is a pointer that has to be followed. The arithmetic of those 46 bytes is the 24 byte header, four bytes of integer and an eighteen byte pointer.

```console runnable
$ $Q -tAc "select 4 as the_integer, 18 as a_toast_pointer, 24 + 4 + 18 as that_makes_the_tuple, (select lp_len from heap_page_items(get_raw_page('to_t', 0)) where lp = 3) as what_the_page_says"
4|18|46|46
```

The pointer is readable as bytes. Twenty two bytes of data: four for the integer and eighteen for the pointer.

```console runnable
$ $Q -c "select t_data from heap_page_items(get_raw_page('to_t', 0)) where lp = 3"
                     t_data                     
------------------------------------------------
 \x03000000011204320000003200003640000032400000
(1 row)
```

`tuple_data_split` cuts the data at the column boundaries, which shows where the integer ends and the pointer begins.

```console runnable
$ $Q -c "select tuple_data_split('to_t'::regclass, t_data, t_infomask, t_infomask2, t_bits) from heap_page_items(get_raw_page('to_t', 0)) where lp = 3"
                     tuple_data_split                      
-----------------------------------------------------------
 {"\\x03000000","\\x011204320000003200003640000032400000"}
(1 row)
```

And the eighteen bytes are a struct called `varatt_external`, which is worth decoding by hand because every field of it is something the lesson has already shown you from the other side. The first byte is 1, which is the tag that says this is not an ordinary varlena at all. The second is 18, which says the kind of pointer: on disk, as opposed to the two kinds that point into memory. Then four numbers of four bytes each, read here two bytes at a time because these values are small enough: the raw size of the value including its own length header, the stored size, the value id, and the oid of the TOAST table it is in.

```console runnable
$ $Q -tAc "select get_byte(t_data, 4) as the_varlena_header, get_byte(t_data, 5) as the_tag, get_byte(t_data, 6) + get_byte(t_data, 7) * 256 as va_rawsize, get_byte(t_data, 10) + get_byte(t_data, 11) * 256 as va_extsize, get_byte(t_data, 14) + get_byte(t_data, 15) * 256 as va_valueid, get_byte(t_data, 18) + get_byte(t_data, 19) * 256 as va_toastrelid from heap_page_items(get_raw_page('to_t', 0)) where lp = 3"
1|18|12804|12800|16438|16434
```

The value id is the `chunk_id` of the rows in the TOAST table, and the relation oid is the oid of the TOAST table itself. That is the whole of detoasting: take those two numbers out of the row, look up the chunks with the index, concatenate them in sequence order, decompress if the raw size says to, and hand the result to the expression that asked for it.

```console runnable
$ $Q -tAc "select (select chunk_id from pg_toast.$T limit 1)::text as the_value_id_in_the_toast_table, (select oid from pg_class where relname = '$T')::text as the_toast_relation_oid"
16438|16434
```

## What it all costs on disk

Five relations are now involved in one table with one text column: the heap, the index on the primary key, the TOAST table, the index on the TOAST table, and the free space maps that a vacuum will add.

```console runnable
$ $Q -tAc "select pg_relation_size('to_t') as the_table, pg_relation_size('pg_toast.$T') as the_toast_table, pg_relation_size((select indexrelid from pg_index where indrelid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass))) as its_index, pg_total_relation_size('to_t') as the_total"
8192|16384|16384|81920
```

`pg_total_relation_size` is the sum of everything, and it splits in two: `pg_table_size`, which is the heap plus its forks plus the TOAST table and its index, and `pg_indexes_size`, which is the indexes on the table itself.

```console runnable
$ $Q -tAc "select pg_relation_size('to_t') as the_heap, pg_indexes_size('to_t') as its_index, pg_relation_size('pg_toast.$T') as the_toast_heap, pg_relation_size('pg_toast.${T}_index') as the_toast_index, pg_table_size('to_t') as pg_table_size, pg_total_relation_size('to_t') as the_total, pg_total_relation_size('to_t') = pg_table_size('to_t') + pg_indexes_size('to_t') as the_total_is_the_two_halves"
8192|16384|16384|16384|65536|81920|t
```

Two monitoring queries that disagree about the size of a table usually disagree because one of them used `pg_relation_size`, which is the main fork of the heap and nothing else: here 8192 bytes, out of 81920 that the table really occupies.

## The compression method

`default_toast_compression` is a setting, and in this build it is pglz, the algorithm that has been in the server since before it had a name for it.

```console runnable
$ $Q -tAc "select default_toast_compression from (select current_setting('default_toast_compression') as default_toast_compression) s"
pglz
```

If the server was built with lz4, a column can be told to use it instead. lz4 compresses less and much faster, which for a column you write constantly and read constantly is usually the better trade.

```console runnable
$ $Q -c "alter table to_t alter column note set compression lz4" 
ALTER TABLE
```

The setting is per column, recorded in `pg_attribute.attcompression`, and it applies to values written from now on. Values already in the table keep the method they were compressed with, which is why `pg_column_compression` is a per value reading rather than a per column one.

## Where the line is

The threshold is a statement about the tuple, not about the value, so the way to find it is to insert values of several sizes into the same table and look at what happened to each. Six rows, from 500 bytes to 3000, all of them incompressible.

```console runnable
$ $Q -c "create table to_s (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into to_s select n, substr((select string_agg(md5(g::text), '') from generate_series(1, 200) g), 1, n) from (values (500), (1000), (1900), (2000), (2100), (3000)) v(n)"
CREATE TABLE
INSERT 0 6
```

The first four are stored at their length plus four bytes of header. The last two are stored at their length with no header, which is the first sign that they are somewhere else: the length header of an out of line value lives in the pointer.

```console runnable
$ S=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to_s'::regclass)") && $Q -c "select id as value_bytes, pg_column_size(note) as in_the_row, coalesce(pg_column_compression(note), 'none') as compression from to_s order by id"
 value_bytes | in_the_row | compression 
-------------+------------+-------------
         500 |        504 | none
        1000 |       1004 | none
        1900 |       1904 | none
        2000 |       2004 | none
        2100 |       2100 | none
        3000 |       3000 | none
(6 rows)
```

The page says it plainly. The first four tuples are 532, 1032, 1932 and 2032 bytes, which is 24 bytes of header plus four bytes of integer plus the value and its header. The fifth and sixth are 46 bytes, the size of a tuple holding a pointer.

```console runnable
$ $Q -c "select lp, lp_len, lp_len - t_hoff as data, (t_infomask & 4) <> 0 as it_is_a_pointer from heap_page_items(get_raw_page('to_s', 0)) order by lp"
 lp | lp_len | data | it_is_a_pointer 
----+--------+------+-----------------
  1 |    532 |  508 | f
  2 |   1032 | 1008 | f
  3 |   1932 | 1908 | f
  4 |   2032 | 2008 | f
  5 |     46 |   22 | t
  6 |     46 |   22 | t
(6 rows)
```

Look at the fourth row: 2032 bytes exactly, the threshold to the byte. The 2000 byte value is the largest one that stays in the row, and the 2100 byte value is the smallest one that leaves, because 2132 is more than 2032.

```console runnable
$ $Q -tAc "select 2032 as a_tuple_must_fit_in, (select count(*) from heap_page_items(get_raw_page('to_s', 0)) where lp_len <= 2032) as tuples_that_do, (select count(*) from pg_toast.$S) as chunks_under_the_table, (select count(distinct chunk_id) from pg_toast.$S) as values_out_of_line"
2032|6|4|2
```

Every tuple in the table is at or under 2032 bytes, which is the invariant the whole mechanism exists to maintain. The server compresses and moves values out of line in order of size, largest first, until the tuple fits.

## The four strategies

`plain` means never compress and never move out of line, and is the only option for a fixed width type. `extended` means compress, then move out of line if needed, and is the default. `external` means do not compress, but move out of line if needed. `main` means compress, and try hard to keep the value in the row even so.

Set our column to `external` and insert the same 12800 byte value again.

```console runnable
$ $Q -c "alter table to_t alter column note set storage external" && $Q -c "select attname, attstorage, case attstorage when 'e' then 'external' end as what_it_means from pg_attribute where attrelid = 'to_t'::regclass and attname = 'note'"
ALTER TABLE
 attname | attstorage | what_it_means 
---------+------------+---------------
 note    | e          | external
(1 row)
```

```console runnable
$ $Q -c "insert into to_t select 4, string_agg(md5(g::text), '') from generate_series(1, 400) g" && $Q -tAc "select octet_length(note) as the_value_is_bytes, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression from to_t where id = 4"
INSERT 0 1
12800|12800|not compressed
```

The reading is the same as before, because that value could not be compressed anyway. What has changed is the table: two values out of line now, fourteen chunks, two distinct `chunk_id` values.

```console runnable
$ $Q -tAc "select count(*) as chunks_now, count(distinct chunk_id) as distinct_values from pg_toast.$T"
14|2
```

`main` is the interesting one. A table with `main` storage, one compressible value of 4000 bytes and one incompressible value of 12800.

```console runnable
$ $Q -c "create table to_m (id int primary key, note text) with (autovacuum_enabled = false)" -c "alter table to_m alter column note set storage main" -c "insert into to_m values (1, repeat('b', 4000))" -c "insert into to_m select 2, string_agg(md5(g::text), '') from generate_series(1, 400) g"
CREATE TABLE
ALTER TABLE
INSERT 0 1
INSERT 0 1
```

```console runnable
$ M=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to_m'::regclass)") && echo "the toast table of to_m is $M"
the toast table of to_m is pg_toast_16450
```

The compressible value is compressed to 56 bytes and stays in the row. The incompressible one is moved out of line, because `main` is a preference and not a guarantee: when compression is not enough, the value goes out of line like any other.

```console runnable
$ $Q -c "select id, octet_length(note) as the_value, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression from to_m order by id"
 id | the_value | what_it_takes |  compression   
----+-----------+---------------+----------------
  1 |      4000 |            56 | pglz
  2 |     12800 |         12800 | not compressed
(2 rows)
```

Seven chunks under that table, and exactly one of its two rows carries a pointer.

```console runnable
$ $Q -tAc "select (select count(*) from pg_toast.$M) as chunks_under_to_m, (select count(*) from heap_page_items(get_raw_page('to_m', 0)) where (t_infomask & 4) <> 0) as rows_with_a_pointer"
7|1
```

`plain` on a `text` column is the one that can fail. The column accepts it, and the letter is recorded.

```console runnable
$ $Q -c "create table to_p (id int primary key, note text) with (autovacuum_enabled = false)" -c "alter table to_p alter column note set storage plain" && $Q -tAc "select attstorage from pg_attribute where attrelid = 'to_p'::regclass and attname = 'note'"
CREATE TABLE
ALTER TABLE
p
```

A 20000 byte value in a column that may not be toasted has nowhere to go, and the insert is refused with the clearest error message in this part of the server.

```console runnable
$ $Q -c "insert into to_p values (1, repeat('c', 20000))"
ERROR:  row is too big: size 20032, maximum size 8160
```

The maximum size in that message is 8160, which is the page less its header and one line pointer. A value small enough to fit is accepted, uncompressed, at its own length plus four bytes, and the table still has a TOAST table that nothing will ever be written to, because the relation was created before the column was told it may not use it.

```console runnable
$ $Q -c "insert into to_p values (2, repeat('c', 4000))" && $Q -tAc "select octet_length(note) as the_value, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression, (select reltoastrelid from pg_class where oid = 'to_p'::regclass) as the_toast_relation from to_p where id = 2"
INSERT 0 1
4000|4004|not compressed|16463
```

The hard limit on a single value is one gigabyte, with or without TOAST, because a varlena length header is four bytes of which two bits are spent on the flags that distinguish the forms. That is the number behind every error message about a value being too large.

```console runnable
$ $Q -tAc "select 1073741823 as the_largest_a_value_may_be, 1024 * 1024 * 1024 - 1 as which_is_a_gigabyte_less_one"
1073741823|1073741823
```

## Fetching only the chunks you need

A vacuum first, so that the statistics below are the only counters moving. The TOAST table has fourteen rows in four pages.

```console runnable
$ $Q -c "vacuum analyze to_t" && $Q -tAc "select relname, reltuples::int as rows, relpages from pg_class where oid in ('to_t'::regclass, (select reltoastrelid from pg_class where oid = 'to_t'::regclass)) order by relname"
VACUUM
pg_toast_16430|14|4
to_t|4|1
```

The value reads back as a value: `substr` of the first ten characters, `length` of the whole thing.

```console runnable
$ $Q -tAc "select substr(note, 1, 10) as the_first_ten_characters, length(note) as the_whole_length from to_t where id = 4"
c4ca4238a0|12800
```

Those two readings cost different amounts, and the TOAST table's own statistics say how much. Take the index tuple counter before and after a `substr` of the first ten characters: one chunk was fetched.

```console runnable
$ A=$($Q -tAc "select idx_tup_fetch from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)") && $Q -tAc "select substr(note, 1, 10) as the_first_ten_characters from to_t where id = 4" && N=0 && while [ $N -lt 60 ]; do if [ "$($Q -tAc "select idx_tup_fetch from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)")" -gt "$A" ]; then break; fi; N=$((N+1)); done && $Q -tAc "select idx_tup_fetch - $A as chunks_the_substring_fetched from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)"
c4ca4238a0
1
```

Now the same measurement around a `length` of the same value: seven chunks.

```console runnable
$ A=$($Q -tAc "select idx_tup_fetch from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)") && $Q -tAc "select length(note) as the_whole_length from to_t where id = 4" && N=0 && while [ $N -lt 60 ]; do if [ "$($Q -tAc "select idx_tup_fetch from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)")" -gt "$A" ]; then break; fi; N=$((N+1)); done && $Q -tAc "select idx_tup_fetch - $A as chunks_the_length_fetched from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to_t'::regclass)"
12800
7
```

That is the point of `external` storage. A value stored out of line and uncompressed can be sliced: asking for a prefix or a range fetches only the chunks that range falls in, because the chunk size is fixed and the server can work out which sequence numbers it needs. A compressed value has to be decompressed from the beginning, so a slice out of the middle of one costs every chunk up to it. If you have a column holding large values and you read prefixes of it rather than the whole thing, `set storage external` is the one line that makes those reads proportional to what you asked for rather than to what is stored.

## A delete takes the chunks with it

Delete the row and the chunks of its value are deleted too, in the same transaction, by the same command. The count drops from fourteen to seven immediately, because the seven chunks of the deleted value are as invisible to a new snapshot as the row they belonged to.

```console runnable
$ $Q -c "delete from to_t where id = 4" && $Q -tAc "select count(*) as chunks_after_the_delete from pg_toast.$T"
DELETE 1
7
```

The vacuum then reclaims them. There is nothing special about it: a TOAST table is a heap, its dead tuples are dead tuples, and the autovacuum that the module on [[mvcc-and-vacuum]] describes treats it as a table in its own right with its own thresholds. One value, seven chunks, one `chunk_id`.

```console runnable
$ $Q -c "vacuum to_t" && $Q -tAc "select count(*) as chunks_after_the_vacuum, count(distinct chunk_id) as distinct_values from pg_toast.$T"
VACUUM
7|1
```

## MySQL

InnoDB has no TOAST table and no chunk table. What it has is overflow pages inside the same tablespace, and a row format that decides how much of a long value stays in the clustered index record. The page is four times ours and the row format is a property of the table.

```console runnable
$ mysql learner -N -e "select @@innodb_page_size as the_page_size, @@innodb_default_row_format as the_default_row_format, @@innodb_strict_mode as strict_mode"
16384	dynamic	1
```

A `longtext` column with a 20000 byte value in it, which is larger than the page.

```console runnable
$ mysql learner -e "drop table if exists to_m1" > /dev/null 2>&1 && mysql learner -e "create table to_m1 (id int primary key, note longtext) engine = innodb" && mysql learner -e "insert into to_m1 values (1, repeat('x', 20000))" && echo "one row of twenty thousand bytes"
one row of twenty thousand bytes
```

It reads back whole, and a prefix of it reads back as a prefix, exactly as here.

```console runnable
$ mysql learner -t -e "select id, length(note) as the_value_is_bytes, substr(note, 1, 8) as the_first_eight from to_m1"
+----+--------------------+-----------------+
| id | the_value_is_bytes | the_first_eight |
+----+--------------------+-----------------+
|  1 |              20000 | xxxxxxxx        |
+----+--------------------+-----------------+
```

The dictionary has one row for the table and no second relation beside it. The five columns are the two we declared plus the three the engine adds, which the lesson on the tuple header counted from the other side. There is nothing in that view, or in any other, that corresponds to `pg_toast`.

```console runnable
$ mysql learner -t -e "select name, n_cols, row_format, space_type from information_schema.innodb_tables where name like 'learner/to_m%' order by name"
+---------------+--------+------------+------------+
| name          | n_cols | row_format | space_type |
+---------------+--------+------------+------------+
| learner/to_m1 |      5 | Dynamic    | Single     |
+---------------+--------+------------+------------+
```

```console runnable
$ mysql learner -N -e "select count(*) as tables_of_mine_in_the_dictionary from information_schema.innodb_tables where name like 'learner/to_%'"
1
```

What the row format changes is the prefix. In `dynamic`, which has been the default since 5.7, a value that does not fit is stored entirely off page with a twenty byte pointer in the record. In `compact`, the first 768 bytes of each such value stay in the record and the rest goes off page. Two columns of 8000 characters each in a `compact` table are accepted and hold their values, because 768 plus twenty bytes twice is well under the record limit.

```console runnable
$ mysql learner -e "create table to_m2 (a varchar(8000), b varchar(8000)) engine = innodb row_format = compact" && mysql learner -e "insert into to_m2 values (repeat('x', 8000), repeat('y', 8000))" && mysql learner -t -e "select length(a) as the_first_column, length(b) as the_second from to_m2"
+------------------+------------+
| the_first_column | the_second |
+------------------+------------+
|             8000 |       8000 |
+------------------+------------+
```

Eleven fixed width columns of 200 characters are not accepted, and the error says why in terms of exactly those numbers: the record limit is 8126 bytes, which is a little under half the 16384 byte page, and in `compact` the inline prefix is 768 bytes per column.

```console runnable
$ mysql learner -e "create table to_m5 (a char(200), b char(200), c char(200), d char(200), e char(200), f char(200), g char(200), h char(200), i char(200), j char(200), k char(200)) engine = innodb row_format = compact"
ERROR 1118 (42000) at line 1: Row size too large (> 8126). Changing some columns to TEXT or BLOB or using ROW_FORMAT=DYNAMIC or ROW_FORMAT=COMPRESSED may help. In current row format, BLOB prefix of 768 bytes is stored inline.
```

The same two columns in `dynamic` are accepted without argument, which is the row format doing its job.

```console runnable
$ mysql learner -e "drop table if exists to_m3" > /dev/null 2>&1 && mysql learner -e "create table to_m3 (a varchar(8000), b varchar(8000)) engine = innodb row_format = dynamic" && echo "the same two columns in the other row format"
the same two columns in the other row format
```

```console runnable
$ mysql learner -t -e "select name, row_format from information_schema.innodb_tables where name like 'learner/to_m3'"
+---------------+------------+
| name          | row_format |
+---------------+------------+
| learner/to_m3 | Dynamic    |
+---------------+------------+
```

The declared width of a `varchar` has a limit of its own, counted in characters of the column's character set, and it is a metadata limit rather than a storage one.

```console runnable
$ mysql learner -e "create table to_m4 (a varchar(20000)) engine = innodb"
ERROR 1074 (42000) at line 1: Column length too big for column 'a' (max = 16383); use BLOB or TEXT instead
```

```console runnable
$ mysql learner -e "drop table to_m1" && mysql learner -e "drop table to_m2" && mysql learner -e "drop table to_m3" && mysql learner -N -e "select count(*) as tables_of_mine_left from information_schema.innodb_tables where name like 'learner/to_%'"
0
```

So the difference that matters is where the overflow lives and whether you can see it. Here the chunks are rows of a table you can select from, with an index you can measure, in a relation with its own statistics and its own vacuum. There the overflow pages are pages of the same tablespace, reachable only through the record that points at them, and the only thing you can ask about them from SQL is how many pages of type BLOB happen to be in the buffer pool.

## SQLite

A row in SQLite is a cell, and a cell that does not fit in a page spills into overflow pages chained one to the next. One file with a short value and one of 20000 characters is enough to see the whole arrangement.

```console runnable
$ cd /home/learner/lab/to && rm -f to.db && sqlite3 to.db "create table to_q (id integer primary key, note text)" "insert into to_q values (1, 'short')" "insert into to_q values (2, replace(hex(zeroblob(10000)), '00', 'ab'))" && echo "one short value and one of twenty thousand characters"
one short value and one of twenty thousand characters
```

```console runnable
$ sqlite3 -table to.db "select id, length(note) as the_value_is_bytes, substr(note, 1, 8) as the_first_eight from to_q order by id"
+----+--------------------+-----------------+
| id | the_value_is_bytes | the_first_eight |
+----+--------------------+-----------------+
| 1  | 5                  | short           |
| 2  | 20000              | abababab        |
+----+--------------------+-----------------+
```

Six pages of 4096 bytes.

```console runnable
$ sqlite3 -table to.db "select (select * from pragma_page_size) as page_size, (select * from pragma_page_count) as page_count"
+-----------+------------+
| page_size | page_count |
+-----------+------------+
| 4096      | 6          |
+-----------+------------+
```

Two of them are leaves and four are overflow.

```console runnable
$ sqlite3 -table to.db "select pagetype, count(*) as pages, sum(pgsize) as bytes from dbstat group by pagetype order by pagetype"
+----------+-------+-------+
| pagetype | pages | bytes |
+----------+-------+-------+
| leaf     | 2     | 8192  |
| overflow | 4     | 16384 |
+----------+-------+-------+
```

Page one is the schema, page two is the table's only leaf and holds both rows, and pages three to six are the overflow chain. Note the overflow pages: `ncell` is zero because they hold no cells, `payload` is 4092 because the other four bytes are the pointer to the next overflow page, and `unused` is zero because they are completely full.

```console runnable
$ sqlite3 -table to.db "select pageno, pagetype, ncell, payload, unused, pgsize from dbstat order by pageno"
+--------+----------+-------+---------+--------+--------+
| pageno | pagetype | ncell | payload | unused | pgsize |
+--------+----------+-------+---------+--------+--------+
| 1      | leaf     | 1     | 73      | 3911   | 4096   |
| 2      | leaf     | 2     | 3645    | 429    | 4096   |
| 3      | overflow | 0     | 4092    | 0      | 4096   |
| 4      | overflow | 0     | 4092    | 0      | 4096   |
| 5      | overflow | 0     | 4092    | 0      | 4096   |
| 6      | overflow | 0     | 4092    | 0      | 4096   |
+--------+----------+-------+---------+--------+--------+
```

The arithmetic is fixed by the format. A cell in a table leaf page may hold at most the usable page size less 35 bytes before it has to overflow, each overflow page holds the page size less four bytes of pointer, and the leaf keeps the first part of the payload rather than pushing all of it out.

```console runnable
$ sqlite3 -table to.db "select 4096 - 35 as the_most_a_leaf_cell_may_hold, 4096 - 4 as an_overflow_page_holds, (select count(*) from dbstat where pagetype = 'overflow') as overflow_pages, (select payload from dbstat where pagetype = 'leaf' and name = 'to_q') as the_leaf_payload"
+-------------------------------+------------------------+----------------+------------------+
| the_most_a_leaf_cell_may_hold | an_overflow_page_holds | overflow_pages | the_leaf_payload |
+-------------------------------+------------------------+----------------+------------------+
| 4061                          | 4092                   | 4              | 3645             |
+-------------------------------+------------------------+----------------+------------------+
```

And the file is still exactly its pages, overflow included.

```console runnable
$ sqlite3 -table to.db "select sum(pgsize) as dbstat_adds_up_to, (select * from pragma_page_size) * (select * from pragma_page_count) as page_size_times_count from dbstat"
+-------------------+-----------------------+
| dbstat_adds_up_to | page_size_times_count |
+-------------------+-----------------------+
| 24576             | 24576                 |
+-------------------+-----------------------+
```

```console runnable
$ sqlite3 to.db "pragma integrity_check" && rm -f to.db && echo "and the file is gone"
ok
and the file is gone
```

The three engines answer the same question three ways. This server moves the value into a separate relation in fixed size chunks addressed by a value id, which you can read, index, vacuum and measure. InnoDB moves it into overflow pages of the same tablespace, with the amount kept inline decided by the row format. SQLite chains overflow pages of the same file, with the split decided by three fractions in the file header. In all three the row keeps a pointer and the application sees a value.

## Clearing up

```console runnable
$ cd /home/learner/lab/to && pg_ctl -D $D -m fast stop && rm -rf $D initdb.log lab.log && cd /home/learner/lab && rmdir /home/learner/lab/to && echo "the cluster and the folder are gone"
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
id: q-to-order
question: "A 10000 byte value is on its way into a text column with the default storage. What does the server do with it?"
options:
  - text: "It compresses it first, and moves it out of line only if the tuple still does not fit"
    correct: true
    explain: "Ten thousand identical characters compress to 125 bytes, which fits in the row with room to spare, so nothing is moved out of line and the TOAST table stays empty. The same length of incompressible text goes out of line, because after compression it is still 12800 bytes."
  - text: "It moves it out of line, because anything over about two kilobytes is toasted"
    why: "Size alone does not decide. The question is whether the tuple fits in 2032 bytes after compression, which a very compressible value of any length does."
  - text: "It moves it out of line and compresses the chunks"
    why: "Compression happens to the whole value before it is cut up. The chunks are pieces of the already compressed datum, which is why their lengths add up to the stored size rather than to the real length."
  - text: "It stores it in the row, since a page is 8192 bytes and 10000 is only a little larger"
    why: "A tuple cannot cross a page boundary, so 10000 bytes of data could not be stored in the row whatever the server wanted."
```

```quiz
id: q-to-threshold
question: "What does the 2032 byte threshold apply to?"
options:
  - text: "The whole tuple, header and all other columns included"
    correct: true
    explain: "That is why a 2000 byte value stays in the row and a 2100 byte value does not: the first makes a tuple of exactly 2032 bytes, the second would make one of 2132. The server keeps compressing and moving values out of line, largest first, until the tuple is at or under 2032."
  - text: "The value being stored, before its length header is counted"
    why: "A row with two large columns shows the difference. Either value alone might fit; the tuple holding both does not, and the server deals with the larger one first."
  - text: "Each chunk in the TOAST table"
    why: "A chunk is 1996 bytes, which is in the control file as the largest TOAST chunk. The 2032 is a separate constant and applies to the tuple in the heap."
  - text: "The page, less its header"
    why: "That is 8160, which is the maximum in the error message a plain storage column gives. 2032 is roughly a quarter of it, chosen so four large tuples still fit in a page."
```

```quiz
id: q-to-pointer
question: "What does a toasted value leave behind in the row?"
options:
  - text: "Eighteen bytes: a tag, the raw size, the stored size, the value id and the oid of the TOAST table"
    correct: true
    explain: "The value id is the chunk_id of the rows in the TOAST table and the relation oid says which table to look in, so those two numbers plus the index are everything detoasting needs. The tuple also gains the HEAP_HASEXTERNAL bit in its info mask."
  - text: "A four byte oid pointing at a row of the TOAST table"
    why: "An oid alone would not say which relation to read, how long the value is, or whether it was compressed. All four numbers are in the pointer."
  - text: "The first 768 bytes of the value and a twenty byte pointer"
    why: "That is InnoDB's compact row format. Here nothing of the value stays in the row."
  - text: "Nothing: the column is stored as null in the row and the real value is in the TOAST table"
    why: "A null and a toasted value are completely different things. A null sets a bit in the null bitmap and takes no space at all; a toasted value takes eighteen bytes of pointer."
```

```quiz
id: q-to-table
question: "What does a TOAST table look like?"
options:
  - text: "A heap with chunk_id, chunk_seq and chunk_data, and a unique index on the first two"
    correct: true
    explain: "Those three columns are the same in every database. chunk_id identifies one toasted value, chunk_seq numbers its pieces from zero, and chunk_data is the piece as bytea. The index is how a chunk is found from the pointer, and it is why reading a toasted column is an extra index scan the plan does not mention."
  - text: "A table with one row per toasted value, holding the whole value as bytea"
    why: "A row of a TOAST table is a chunk of at most 1996 bytes, so a 12800 byte value is seven rows."
  - text: "An index with no heap, since the chunks are stored in the index itself"
    why: "It is an ordinary heap relation with an ordinary file, which starts at zero pages and grows as values are toasted."
  - text: "A view over the table's own pages"
    why: "It is a relation with a file of its own, a size of its own and a vacuum of its own. pg_total_relation_size counts it separately."
```

```quiz
id: q-to-external
question: "Why does set storage external make a substring of a large value cheaper?"
options:
  - text: "An uncompressed out of line value can be sliced, so a prefix or a range fetches only the chunks it falls in"
    correct: true
    explain: "The measurement in this lesson is one chunk fetched for the first ten characters against seven for the whole value. A compressed value has to be decompressed from the beginning, so a slice out of the middle of one costs every chunk up to it."
  - text: "It keeps the value in the row, so there is nothing to fetch"
    why: "external is the opposite: it turns compression off, which makes a value more likely to go out of line, not less."
  - text: "It makes the TOAST table smaller, so the index is shallower"
    why: "Turning compression off usually makes the TOAST table larger. The saving is in how much of it one query has to read."
  - text: "It stores the value in the index, so a prefix is an index only read"
    why: "There is no index on the value. The index on the TOAST table is on the value id and the sequence number."
```

```quiz
id: q-to-main
question: "A column has storage main and you insert a value that will not compress. What happens?"
options:
  - text: "It goes out of line, because main is a preference rather than a guarantee"
    correct: true
    explain: "main means compress and try hard to keep the value in the row even so. When compression is not enough to get the tuple under the threshold, the value is moved out of line like any other. In this lesson the 4000 byte compressible value stayed in the row at 56 bytes and the 12800 byte incompressible one went to seven chunks."
  - text: "The insert is refused, since main forbids moving the value out of line"
    why: "That is plain, and the refusal is a row is too big error. main never refuses."
  - text: "It is stored in the row uncompressed, and the tuple is allowed to exceed the threshold"
    why: "Nothing is allowed to exceed the threshold while the server has any option left. Every tuple in the table ends up at or under 2032 bytes."
  - text: "It is compressed with lz4 instead, since main implies a stronger method"
    why: "The method is a separate per column setting. main and the compression method are independent."
```

```quiz
id: q-to-plain
question: "A text column has storage plain. You insert a 20000 byte value. What happens?"
options:
  - text: "The insert is refused with a row is too big error naming 8160 as the maximum"
    correct: true
    explain: "plain means never compress and never move out of line, so the value has nowhere to go and the tuple would have to be 20032 bytes. The 8160 in the message is the page less its header and one line pointer."
  - text: "The value is truncated to what fits and a warning is printed"
    why: "Nothing in this server silently truncates a value. The statement fails and the transaction is left to be rolled back."
  - text: "The setting is ignored for a value this large and the value is toasted anyway"
    why: "The strategy is honoured. That is the whole point of being able to set it."
  - text: "The table is given a second page and the tuple spans both"
    why: "A tuple never crosses a page boundary. That constraint is why TOAST exists."
```

```quiz
id: q-to-sizes
question: "Which size function counts the TOAST table?"
options:
  - text: "pg_table_size and pg_total_relation_size, but not pg_relation_size"
    correct: true
    explain: "pg_relation_size is the main fork of the heap and nothing else, 8192 bytes for the table in this lesson. pg_table_size adds the forks, the TOAST table and its index. pg_total_relation_size adds the indexes on the table itself, reaching 81920."
  - text: "All three, since the TOAST table belongs to the table"
    why: "pg_relation_size takes a fork name and defaults to the main fork of the relation you named. It knows nothing about the TOAST table."
  - text: "Only pg_total_relation_size"
    why: "pg_table_size counts it too. The difference between the two is the indexes on the table itself."
  - text: "None of them: the TOAST table has to be measured by name"
    why: "You can measure it by name, and the sum agrees, which is a good way to see where the bytes went. But two of the three functions already include it."
```

```quiz
id: q-to-other-engines
question: "Where do the other two engines put a value that will not fit in a page?"
options:
  - text: "InnoDB uses overflow pages in the same tablespace, and SQLite chains overflow pages in the same file"
    correct: true
    explain: "Neither gives you a table of chunks to read. In InnoDB the row format decides how much stays inline, 768 bytes per column in compact and nothing in dynamic. In SQLite the leaf keeps the first part of the payload and each overflow page holds the page size less four bytes of pointer to the next one."
  - text: "Both use a separate table of chunks, as this server does"
    why: "Only this server does. It is the one design of the three you can query, index and vacuum directly."
  - text: "InnoDB refuses the value and SQLite stores it in a second file"
    why: "InnoDB stores values far larger than its page. SQLite's companion files are the write ahead log and its index, and they are not where long values live."
  - text: "Both compress the value first, as this server does"
    why: "Neither compresses by default. InnoDB has a compressed row format you have to ask for, and SQLite has none in core."
```

## What to remember

TOAST does two things in order: compress the value, then move it out of line if the tuple still does not fit. A value goes out of line because it is large after compression, not because it is large.

The tuple has to fit in 2032 bytes, which is a compile time constant. A chunk is 1996 bytes, which is in the control file. Both are there so that four of them fit in an 8192 byte page.

Every table with a variable width column has a TOAST table in the `pg_toast` schema, named after the table's oid, with three columns and a unique index on the first two.

A toasted value leaves eighteen bytes in the row: a tag, the raw size, the stored size, the value id and the oid of the TOAST table. The row's info mask gains the `HEAP_HASEXTERNAL` bit.

`pg_column_size` is what a value occupies where it is stored and `octet_length` is its real length, so the two together are the compression ratio. `pg_column_compression` names the method, per value.

The four strategies are `plain`, `extended`, `external` and `main`. The default for every variable width type is `extended`.

`external` turns compression off for the column, which makes a prefix or a range of a large value cost only the chunks it falls in.

`plain` on a variable width column means an insert too large for a page is refused with a row is too big error, naming 8160 bytes.

`pg_relation_size` is the main fork of the heap. `pg_table_size` adds the forks and the TOAST table and its index. `pg_total_relation_size` adds the indexes on the table.

Deleting a row deletes the chunks of its toasted values in the same transaction, and a vacuum of the table reclaims them.

InnoDB uses overflow pages in the same tablespace and keeps a 768 byte prefix inline in the `compact` row format and none in `dynamic`. SQLite chains overflow pages in the same file. Neither gives you a table of chunks to read.

## Practical tasks

```task
id: p-to-chunks
title: "A toasted value of your own, read chunk by chunk"
folder: /home/learner/lab/to-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/to-t1
  cd /home/learner/lab/to-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f toast.txt chunks.txt pointer.txt sizes.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5487 with its socket in the task folder, autovacuum off and an empty log line prefix, with the log going to lab.log.
  2. In toast.txt print the port, install pageinspect and print its name, create to1_t with an integer primary key and a text column with autovacuum disabled, then print a boolean that it has a TOAST table and that table's name with every digit replaced by NNNNN.
  3. Still in toast.txt print the kind, the page count and the column count of the TOAST relation, then its three columns with their types, lengths and storage, then its index with the digits masked, whether it is unique and how many columns it has, and finish with the storage letter of both columns of your own table and what each letter means.
  4. In chunks.txt print the block size, the threshold a tuple must fit in and the largest chunk, then insert a five character value and print its length, what it takes in the row and the difference, then the chunk count.
  5. Still in chunks.txt insert ten thousand identical characters and print the length, the stored size, the ratio and the compression method, then the chunk count again. Then insert four hundred md5 hashes glued together and print the length, the stored size and the compression.
  6. Finish chunks.txt with the chunk count, the first and last sequence numbers and the bytes they hold, the first two chunks and the last one with their lengths, and a boolean that the chunks are the stored size beside the chunk count the arithmetic predicts and the count there is.
  7. In pointer.txt print every tuple in the page with its length, t_hoff, its data size, its info mask and a boolean that it has a value out of line, then the flags of the toasted tuple by name, then the header, the integer and the pointer with a boolean that they are the tuple.
  8. Finish pointer.txt with the twenty two bytes of data and how many there are, the columns split out, then the tag byte, the pointer kind, the raw size and the stored size read out of those bytes, and two booleans that the value id in the pointer is the chunk id and the other oid is the TOAST table. Then in sizes.txt print the six sizes of the table, two booleans about how they relate, a second table with six values from five hundred to three thousand bytes, what each takes in the row, the page with a pointer boolean per tuple, and the threshold with how many tuples are under it, how many there are and how many values went out of line. Stop the cluster, note that in sizes.txt, and remove the data directory.
hints:
  - 'pg_class.reltoastrelid is the link, and regexp_replace is the way to print a name that contains an oid'
  - 'A value is toasted only if the tuple is still too large after compression, so a very compressible value of any length can stay in the row'
  - 'The eighteen bytes after the integer are a tag, a kind, the raw size, the stored size, the value id and the relation oid, four bytes each for the numbers'
  - 'pg_relation_size is the main fork of the heap, pg_table_size adds the TOAST table and its index, and pg_total_relation_size adds the indexes'
solution: |
  cd /home/learner/lab/to-t1
  W=/home/learner/lab/to-t1
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5487 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5487 -d postgres"
  $Q -tAc "select current_setting('port')" > toast.txt
  $Q -c "create extension pageinspect" > /dev/null
  $Q -tAc "select extname from pg_extension where extname = 'pageinspect'" >> toast.txt
  $Q -c "create table to1_t (id int primary key, note text) with (autovacuum_enabled = false)" >> toast.txt
  T=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to1_t'::regclass)")
  $Q -tAc "select reltoastrelid <> 0 as it_has_a_toast_table, regexp_replace('$T', '[0-9]+', 'NNNNN') as the_toast_table_is_named_after_the_oid from pg_class where oid = 'to1_t'::regclass" >> toast.txt
  $Q -tAc "select relkind as it_is_a_heap, relpages as pages_so_far, (select count(*) from pg_attribute where attrelid = c.oid and attnum > 0) as columns from pg_class c where oid = (select reltoastrelid from pg_class where oid = 'to1_t'::regclass)" >> toast.txt
  $Q -c "select attname, atttypid::regtype as type, attlen, attstorage from pg_attribute where attrelid = (select reltoastrelid from pg_class where oid = 'to1_t'::regclass) and attnum > 0 order by attnum" >> toast.txt
  $Q -tAc "select regexp_replace(indexrelid::regclass::text, '[0-9]+', 'NNNNN') as the_index, indisunique, indnatts from pg_index where indrelid = (select reltoastrelid from pg_class where oid = 'to1_t'::regclass)" >> toast.txt
  $Q -c "select attname, attstorage, case attstorage when 'p' then 'plain' when 'x' then 'extended' when 'e' then 'external' when 'm' then 'main' end as what_it_means from pg_attribute where attrelid = 'to1_t'::regclass and attnum > 0 order by attnum" >> toast.txt
  $Q -tAc "select 8192 as block_size, 2032 as a_tuple_must_fit_in, 1996 as the_largest_chunk" > chunks.txt
  $Q -c "insert into to1_t values (1, 'hello')" >> chunks.txt
  $Q -tAc "select octet_length(note) as the_value_is_bytes, pg_column_size(note) as what_it_takes, pg_column_size(note) - octet_length(note) as the_length_header from to1_t where id = 1" >> chunks.txt
  $Q -tAc "select count(*) as chunks_so_far from pg_toast.$T" >> chunks.txt
  $Q -c "insert into to1_t values (2, repeat('a', 10000))" >> chunks.txt
  $Q -tAc "select octet_length(note) as the_value_is_bytes, pg_column_size(note) as what_it_takes, round(pg_column_size(note)::numeric / octet_length(note), 4) as the_ratio, coalesce(pg_column_compression(note), 'not compressed') as compression from to1_t where id = 2" >> chunks.txt
  $Q -tAc "select count(*) as chunks_after_a_compressible_value from pg_toast.$T" >> chunks.txt
  $Q -c "insert into to1_t select 3, string_agg(md5(g::text), '') from generate_series(1, 400) g" >> chunks.txt
  $Q -tAc "select octet_length(note) as the_value_is_bytes, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression from to1_t where id = 3" >> chunks.txt
  $Q -tAc "select count(*) as chunks, min(chunk_seq) as first_chunk, max(chunk_seq) as last_chunk, sum(length(chunk_data)) as bytes_in_the_chunks from pg_toast.$T" >> chunks.txt
  $Q -c "select chunk_seq, length(chunk_data) as bytes from pg_toast.$T order by chunk_seq limit 2" >> chunks.txt
  $Q -c "select chunk_seq, length(chunk_data) as bytes from pg_toast.$T order by chunk_seq desc limit 1" >> chunks.txt
  $Q -tAc "select (select sum(length(chunk_data))::int from pg_toast.$T) = (select pg_column_size(note) from to1_t where id = 3) as the_chunks_are_the_stored_size, ceil((select pg_column_size(note)::numeric from to1_t where id = 3) / 1996) as chunks_that_needs, (select count(*) from pg_toast.$T) as chunks_there_are" >> chunks.txt
  $Q -tAc "select lp, lp_len, t_hoff, lp_len - t_hoff as data, t_infomask, (t_infomask & 4) <> 0 as it_has_a_value_out_of_line from heap_page_items(get_raw_page('to1_t', 0)) order by lp" > pointer.txt
  $Q -c "select raw_flags from heap_page_items(get_raw_page('to1_t', 0)) t, heap_tuple_infomask_flags(t.t_infomask, t.t_infomask2) f where lp = 3" >> pointer.txt
  $Q -tAc "select 24 as the_header, 4 as the_integer, 18 as the_pointer, 24 + 4 + 18 = (select lp_len from heap_page_items(get_raw_page('to1_t', 0)) where lp = 3) as they_are_the_tuple from to1_t limit 1" >> pointer.txt
  $Q -tAc "select t_data::text as the_twenty_two_bytes, octet_length(t_data) as how_many from heap_page_items(get_raw_page('to1_t', 0)) where lp = 3" >> pointer.txt
  $Q -c "select tuple_data_split('to1_t'::regclass, t_data, t_infomask, t_infomask2, t_bits) as the_columns_split_out from heap_page_items(get_raw_page('to1_t', 0)) where lp = 3" >> pointer.txt
  $Q -tAc "select get_byte(t_data, 4) as the_tag_byte, get_byte(t_data, 5) as the_pointer_kind, get_byte(t_data, 6) + get_byte(t_data, 7) * 256 + get_byte(t_data, 8) * 65536 + get_byte(t_data, 9) * 16777216 as va_rawsize, get_byte(t_data, 10) + get_byte(t_data, 11) * 256 + get_byte(t_data, 12) * 65536 + get_byte(t_data, 13) * 16777216 as va_extsize from heap_page_items(get_raw_page('to1_t', 0)) where lp = 3" >> pointer.txt
  $Q -tAc "select (get_byte(t_data, 14) + get_byte(t_data, 15) * 256 + get_byte(t_data, 16) * 65536 + get_byte(t_data, 17) * 16777216)::oid = (select chunk_id from pg_toast.$T limit 1) as the_value_id_is_the_chunk_id, (get_byte(t_data, 18) + get_byte(t_data, 19) * 256 + get_byte(t_data, 20) * 65536 + get_byte(t_data, 21) * 16777216)::oid = (select reltoastrelid from pg_class where oid = 'to1_t'::regclass) as the_other_oid_is_the_toast_table from heap_page_items(get_raw_page('to1_t', 0)) where lp = 3" >> pointer.txt
  $Q -tAc "select pg_relation_size('to1_t') as the_heap, pg_indexes_size('to1_t') as its_index, pg_relation_size('pg_toast.$T') as the_toast_heap, pg_relation_size('pg_toast.${T}_index') as the_toast_index, pg_table_size('to1_t') as the_table_size, pg_total_relation_size('to1_t') as the_total" > sizes.txt
  $Q -tAc "select pg_total_relation_size('to1_t') = pg_table_size('to1_t') + pg_indexes_size('to1_t') as the_total_is_the_two_halves, pg_relation_size('to1_t') < pg_total_relation_size('to1_t') as the_main_fork_is_not_the_whole_story" >> sizes.txt
  $Q -c "create table to1_s (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into to1_s select n, substr((select string_agg(md5(g::text), '') from generate_series(1, 200) g), 1, n) from (values (500), (1000), (1900), (2000), (2100), (3000)) v(n)" >> sizes.txt
  $Q -c "select id as value_bytes, pg_column_size(note) as in_the_row, coalesce(pg_column_compression(note), 'none') as compression from to1_s order by id" >> sizes.txt
  S=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to1_s'::regclass)")
  $Q -c "select lp, lp_len, lp_len - t_hoff as data, (t_infomask & 4) <> 0 as it_is_a_pointer from heap_page_items(get_raw_page('to1_s', 0)) order by lp" >> sizes.txt
  $Q -tAc "select 2032 as a_tuple_must_fit_in, (select count(*) from heap_page_items(get_raw_page('to1_s', 0)) where lp_len <= 2032) as tuples_that_do, (select count(*) from heap_page_items(get_raw_page('to1_s', 0))) as tuples_in_the_page, (select count(distinct chunk_id) from pg_toast.$S) as values_out_of_line" >> sizes.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> sizes.txt
  rm -rf pgd
checks:
  - name: "the toast table and its index"
    run: cd /home/learner/lab/to-t1 && test -s toast.txt && cat toast.txt
    expect: |
      5487
      pageinspect
      CREATE TABLE
      t|pg_toast_NNNNN
      t|0|3
        attname   |  type   | attlen | attstorage 
      ------------+---------+--------+------------
       chunk_id   | oid     |      4 | p
       chunk_seq  | integer |      4 | p
       chunk_data | bytea   |     -1 | p
      (3 rows)

      pg_toast.pg_toast_NNNNN_index|t|2
       attname | attstorage | what_it_means 
      ---------+------------+---------------
       id      | p          | plain
       note    | x          | extended
      (2 rows)
  - name: "the chunks of one value"
    run: cd /home/learner/lab/to-t1 && test -s chunks.txt && cat chunks.txt
    expect: |
      8192|2032|1996
      INSERT 0 1
      5|6|1
      0
      INSERT 0 1
      10000|125|0.0125|pglz
      0
      INSERT 0 1
      12800|12800|not compressed
      7|0|6|12800
       chunk_seq | bytes 
      -----------+-------
               0 |  1996
               1 |  1996
      (2 rows)

       chunk_seq | bytes 
      -----------+-------
               6 |   824
      (1 row)

      t|7|7
  - name: "the pointer left in the row"
    run: cd /home/learner/lab/to-t1 && test -s pointer.txt && cat pointer.txt
    expect: |
      1|34|24|10|2306|f
      2|153|24|129|2306|f
      3|46|24|22|2310|t
                                       raw_flags                                 
      ---------------------------------------------------------------------------
       {HEAP_HASVARWIDTH,HEAP_HASEXTERNAL,HEAP_XMIN_COMMITTED,HEAP_XMAX_INVALID}
      (1 row)

      24|4|18|t
      \x03000000011204320000003200003640000032400000|22
                         the_columns_split_out                   
      -----------------------------------------------------------
       {"\\x03000000","\\x011204320000003200003640000032400000"}
      (1 row)

      1|18|12804|12800
      t|t
  - name: "the sizes and the threshold"
    run: cd /home/learner/lab/to-t1 && test -s sizes.txt && cat sizes.txt
    expect: |
      8192|16384|16384|16384|65536|81920
      t|t
      CREATE TABLE
      INSERT 0 6
       value_bytes | in_the_row | compression 
      -------------+------------+-------------
               500 |        504 | none
              1000 |       1004 | none
              1900 |       1904 | none
              2000 |       2004 | none
              2100 |       2100 | none
              3000 |       3000 | none
      (6 rows)

       lp | lp_len | data | it_is_a_pointer 
      ----+--------+------+-----------------
        1 |    532 |  508 | f
        2 |   1032 | 1008 | f
        3 |   1932 | 1908 | f
        4 |   2032 | 2008 | f
        5 |     46 |   22 | t
        6 |     46 |   22 | t
      (6 rows)

      2032|6|6|2
      the cluster is stopped
```

```task
id: p-to-strategies
title: "Every storage strategy and what it costs"
folder: /home/learner/lab/to-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/to-t2
  cd /home/learner/lab/to-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f strategies.txt external.txt failures.txt slices.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5488 with its socket in the task folder, autovacuum off and an empty log line prefix, and install pageinspect.
  2. In strategies.txt print the port, create four tables each with an integer primary key and a text column and autovacuum disabled, set the storage of three of them to external, main and plain, and print the storage letter and its meaning for all four.
  3. Still in strategies.txt print how many tables and how many TOAST tables there are with a boolean that every one of them has one, insert the same four thousand identical characters into all four, and print for each table its name, the length of the value, what it takes and the compression method.
  4. Finish strategies.txt with the chunk count under each of the four TOAST tables, then how many rows carry a pointer in the external table and in the extended one, and the length of the tuple in the plain table.
  5. In external.txt insert four hundred md5 hashes glued together into the extended table and the external one, and print for each the stored size, the compression, the chunk count and how many values are out of line. Then print both rows of the external table with their lengths and compression, and the chunk size beside the chunks each of the two values needs and the chunks there are.
  6. Finish external.txt by setting the extended column to external, inserting the same long value again, and printing the storage letter with how many values are out of line and how many chunks there are now.
  7. In failures.txt print the storage letter of the plain column and what it means, try to insert twenty thousand characters into it and keep the error, print the row count, then the page size beside the maximum the message names and the difference. Then print the value that did fit with what it takes, its length header and its compression, a boolean that the table has a TOAST table anyway with how many rows will ever be in it, and the largest a value may be with the size of a length header and how many of its bits are flags.
  8. In slices.txt print the first ten characters of the long value in the external table and its whole length. Then read the TOAST table index tuple counter before and after a prefix read and print how many chunks the prefix fetched, do the same around a read of the whole value and print how many chunks that fetched with a boolean that it is every chunk of it. Then vacuum, print the pages and the chunk count the planner thinks, delete the long row and print the chunks right after the delete with the values left, vacuum again and print both again. Stop the cluster, note that in slices.txt, and remove the data directory.
hints:
  - 'external turns compression off, so a value that extended would have kept in the row goes out of line instead'
  - 'A plain column may not be toasted at all, so a value too large for a page is refused rather than moved'
  - 'The counters of a TOAST table are in pg_stat_all_tables under the oid in reltoastrelid, and a counter can lag a moment behind the statement'
  - 'A delete removes the chunks of the value in the same transaction, so the count drops before any vacuum runs'
solution: |
  cd /home/learner/lab/to-t2
  W=/home/learner/lab/to-t2
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5488 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5488 -d postgres"
  $Q -tAc "select current_setting('port')" > strategies.txt
  $Q -c "create extension pageinspect" > /dev/null
  $Q -c "create table to2_x (id int primary key, note text) with (autovacuum_enabled = false)" -c "create table to2_e (id int primary key, note text) with (autovacuum_enabled = false)" -c "create table to2_m (id int primary key, note text) with (autovacuum_enabled = false)" -c "create table to2_p (id int primary key, note text) with (autovacuum_enabled = false)" >> strategies.txt
  $Q -c "alter table to2_e alter column note set storage external" -c "alter table to2_m alter column note set storage main" -c "alter table to2_p alter column note set storage plain" >> strategies.txt
  $Q -c "select c.relname as tab, a.attstorage, case a.attstorage when 'p' then 'plain' when 'x' then 'extended' when 'e' then 'external' when 'm' then 'main' end as what_it_means from pg_attribute a join pg_class c on c.oid = a.attrelid where c.relname in ('to2_x', 'to2_e', 'to2_m', 'to2_p') and a.attname = 'note' order by c.relname" >> strategies.txt
  X=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to2_x'::regclass)")
  E=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to2_e'::regclass)")
  M=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to2_m'::regclass)")
  P=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to2_p'::regclass)")
  $Q -tAc "select 4 as tables, 4 as toast_tables_they_have, length('$X') > 0 and length('$E') > 0 and length('$M') > 0 and length('$P') > 0 as every_one_of_them_has_one" >> strategies.txt
  $Q -c "insert into to2_x values (1, repeat('b', 4000))" -c "insert into to2_e values (1, repeat('b', 4000))" -c "insert into to2_m values (1, repeat('b', 4000))" -c "insert into to2_p values (1, repeat('b', 4000))" >> strategies.txt
  $Q -tAc "select 'to2_x' as tab, octet_length(note) as the_value, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression from to2_x" >> strategies.txt
  $Q -tAc "select 'to2_e' as tab, octet_length(note) as the_value, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression from to2_e" >> strategies.txt
  $Q -tAc "select 'to2_m' as tab, octet_length(note) as the_value, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression from to2_m" >> strategies.txt
  $Q -tAc "select 'to2_p' as tab, octet_length(note) as the_value, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression from to2_p" >> strategies.txt
  $Q -tAc "select (select count(*) from pg_toast.$X) as chunks_under_extended, (select count(*) from pg_toast.$E) as chunks_under_external, (select count(*) from pg_toast.$M) as chunks_under_main, (select count(*) from pg_toast.$P) as chunks_under_plain" >> strategies.txt
  $Q -tAc "select (select count(*) from heap_page_items(get_raw_page('to2_e', 0)) where (t_infomask & 4) <> 0) as rows_with_a_pointer_in_to2_e, (select count(*) from heap_page_items(get_raw_page('to2_x', 0)) where (t_infomask & 4) <> 0) as rows_with_a_pointer_in_to2_x, (select lp_len from heap_page_items(get_raw_page('to2_p', 0)) where lp = 1) as the_plain_tuple_is_bytes" >> strategies.txt
  $Q -c "insert into to2_x select 2, string_agg(md5(g::text), '') from generate_series(1, 400) g" -c "insert into to2_e select 2, string_agg(md5(g::text), '') from generate_series(1, 400) g" > external.txt
  $Q -tAc "select 'to2_x' as tab, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression, (select count(*) from pg_toast.$X) as chunks, (select count(distinct chunk_id) from pg_toast.$X) as values_out_of_line from to2_x where id = 2" >> external.txt
  $Q -tAc "select 'to2_e' as tab, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression, (select count(*) from pg_toast.$E) as chunks, (select count(distinct chunk_id) from pg_toast.$E) as values_out_of_line from to2_e where id = 2" >> external.txt
  $Q -c "select id, octet_length(note) as the_value, pg_column_size(note) as what_it_takes, coalesce(pg_column_compression(note), 'not compressed') as compression from to2_e order by id" >> external.txt
  $Q -tAc "select 1996 as the_chunk_size, ceil(4004::numeric / 1996) as chunks_the_four_thousand_byte_value_needs, ceil(12800::numeric / 1996) as chunks_the_long_one_needs, (select count(*) from pg_toast.$E) as chunks_there_are" >> external.txt
  $Q -c "alter table to2_x alter column note set storage external" >> external.txt
  $Q -c "insert into to2_x select 3, string_agg(md5(g::text), '') from generate_series(1, 400) g" >> external.txt
  $Q -tAc "select attstorage as the_letter_now, (select count(distinct chunk_id) from pg_toast.$X) as values_out_of_line_under_to2_x, (select count(*) from pg_toast.$X) as chunks_under_to2_x from pg_attribute where attrelid = 'to2_x'::regclass and attname = 'note'" >> external.txt
  $Q -tAc "select attstorage as the_letter, case attstorage when 'p' then 'plain' end as what_it_means from pg_attribute where attrelid = 'to2_p'::regclass and attname = 'note'" > failures.txt
  $Q -c "insert into to2_p values (2, repeat('c', 20000))" >> failures.txt 2>&1
  $Q -tAc "select count(*) as rows_in_to2_p from to2_p" >> failures.txt
  $Q -tAc "select 8192 as the_page, 8160 as the_maximum_the_message_names, 8192 - 8160 as the_header_and_one_line_pointer" >> failures.txt
  $Q -tAc "select octet_length(note) as the_value_that_did_fit, pg_column_size(note) as what_it_takes, pg_column_size(note) - octet_length(note) as the_length_header, coalesce(pg_column_compression(note), 'not compressed') as compression from to2_p where id = 1" >> failures.txt
  $Q -tAc "select reltoastrelid <> 0 as it_has_a_toast_table_anyway, (select count(*) from pg_toast.$P) as rows_that_will_ever_be_in_it from pg_class where oid = 'to2_p'::regclass" >> failures.txt
  $Q -tAc "select 1073741823 as the_largest_a_value_may_be, 1024 * 1024 * 1024 - 1 as which_is_a_gigabyte_less_one, 4 as the_length_header_is_bytes, 2 as of_which_bits_are_flags" >> failures.txt
  $Q -tAc "select substr(note, 1, 10) as the_first_ten_characters, length(note) as the_whole_length from to2_e where id = 2" > slices.txt
  A=$($Q -tAc "select idx_tup_fetch from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to2_e'::regclass)")
  $Q -tAc "select substr(note, 1, 10) as read_again_as_a_prefix from to2_e where id = 2" > /dev/null
  N=0
  while [ $N -lt 60 ]; do if [ "$($Q -tAc "select idx_tup_fetch from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to2_e'::regclass)")" -gt "$A" ]; then break; fi; N=$((N+1)); done
  $Q -tAc "select idx_tup_fetch - $A as chunks_the_prefix_fetched from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to2_e'::regclass)" >> slices.txt
  B=$($Q -tAc "select idx_tup_fetch from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to2_e'::regclass)")
  $Q -tAc "select length(note) as the_whole_value from to2_e where id = 2" > /dev/null
  N=0
  while [ $N -lt 60 ]; do if [ "$($Q -tAc "select idx_tup_fetch from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to2_e'::regclass)")" -gt "$B" ]; then break; fi; N=$((N+1)); done
  $Q -tAc "select idx_tup_fetch - $B as chunks_the_whole_value_fetched, (idx_tup_fetch - $B) = ceil(12800::numeric / 1996) as which_is_every_chunk_of_it from pg_stat_all_tables where relid = (select reltoastrelid from pg_class where oid = 'to2_e'::regclass)" >> slices.txt
  $Q -c "vacuum analyze to2_e" >> slices.txt
  $Q -tAc "select relpages as pages_in_the_toast_table, reltuples::int as chunks_the_planner_thinks from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to2_e'::regclass)" >> slices.txt
  $Q -c "delete from to2_e where id = 2" >> slices.txt
  $Q -tAc "select count(*) as chunks_right_after_the_delete, count(distinct chunk_id) as values_left from pg_toast.$E" >> slices.txt
  $Q -c "vacuum to2_e" >> slices.txt
  $Q -tAc "select count(*) as chunks_after_the_vacuum, count(distinct chunk_id) as values_left from pg_toast.$E" >> slices.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> slices.txt
  rm -rf pgd
checks:
  - name: "the four strategies side by side"
    run: cd /home/learner/lab/to-t2 && test -s strategies.txt && cat strategies.txt
    expect: |
      5488
      CREATE TABLE
      CREATE TABLE
      CREATE TABLE
      CREATE TABLE
      ALTER TABLE
      ALTER TABLE
      ALTER TABLE
        tab  | attstorage | what_it_means 
      -------+------------+---------------
       to2_e | e          | external
       to2_m | m          | main
       to2_p | p          | plain
       to2_x | x          | extended
      (4 rows)

      4|4|t
      INSERT 0 1
      INSERT 0 1
      INSERT 0 1
      INSERT 0 1
      to2_x|4000|56|pglz
      to2_e|4000|4000|not compressed
      to2_m|4000|56|pglz
      to2_p|4000|4004|not compressed
      0|3|0|0
      1|0|4032
  - name: "what external changes"
    run: cd /home/learner/lab/to-t2 && test -s external.txt && cat external.txt
    expect: |
      INSERT 0 1
      INSERT 0 1
      to2_x|12800|not compressed|7|1
      to2_e|12800|not compressed|10|2
       id | the_value | what_it_takes |  compression   
      ----+-----------+---------------+----------------
        1 |      4000 |          4000 | not compressed
        2 |     12800 |         12800 | not compressed
      (2 rows)

      1996|3|7|10
      ALTER TABLE
      INSERT 0 1
      e|2|14
  - name: "what plain refuses"
    run: cd /home/learner/lab/to-t2 && test -s failures.txt && cat failures.txt
    expect: |
      p|plain
      ERROR:  row is too big: size 20032, maximum size 8160
      1
      8192|8160|32
      4000|4004|4|not compressed
      t|0
      1073741823|1073741823|4|2
  - name: "fetching only the chunks you need"
    run: cd /home/learner/lab/to-t2 && test -s slices.txt && cat slices.txt
    expect: |
      c4ca4238a0|12800
      1
      7|t
      VACUUM
      3|10
      DELETE 1
      3|1
      VACUUM
      3|1
      the cluster is stopped
```

```task
id: p-to-engines
title: "The same value in the other two engines"
folder: /home/learner/lab/to-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/to-t3
  cd /home/learner/lab/to-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f innodb.txt innodberr.txt sqlite.txt compare.txt to3.db initdb.log lab.log
  mysql learner -e "drop table if exists to3_m1" > /dev/null 2>&1
  mysql learner -e "drop table if exists to3_m2" > /dev/null 2>&1
  mysql learner -e "drop table if exists to3_m3" > /dev/null 2>&1
  mysql learner -e "drop table if exists to3_m4" > /dev/null 2>&1
  mysql learner -e "drop table if exists to3_m5" > /dev/null 2>&1
goal: |
  1. In innodb.txt print the InnoDB page size, the default row format and the strict mode setting, create to3_m1 with an integer primary key and a longtext column, and insert twenty thousand characters into it.
  2. Still in innodb.txt print the id, the length of the value and its first eight characters, then the name, the column count, the row format and the space type of the table from the dictionary, then how many tables of yours the dictionary holds and how many relations anywhere in it have the word toast in the name.
  3. In innodberr.txt print how many views of the information schema have the word page in the name, create to3_m2 with two varchar columns of eight thousand in the compact row format, insert eight thousand characters into each, and print both lengths.
  4. Still in innodberr.txt try to create a table of eleven fixed width columns of two hundred characters in the compact row format and keep the error, create the same two varchar columns in the dynamic row format, print the row format of both tables, then try a varchar of twenty thousand and keep that error too. Drop all three tables and print a count proving nothing of yours is left.
  5. In sqlite.txt make a file with a table of one short value and one of twenty thousand characters, and print the id, the length and the first eight characters of both rows, then the page size and the page count.
  6. Finish sqlite.txt with the pages grouped by type with their count and bytes, then every page with its type, cell count, payload, unused bytes and size, then the most a leaf cell may hold beside what an overflow page holds, the number of overflow pages and the payload of the leaf, then what dbstat adds up to against the page size times the page count with a boolean, and an integrity check.
  7. In compare.txt make a cluster of your own in pgd on port 5489 with its socket in the task folder, install pageinspect, create to3_t and insert six hundred and twenty five md5 hashes glued together, then print the length of the value, what is stored and the compression.
  8. Finish compare.txt with the chunk count, the smallest and largest chunk and the bytes they hold, then the tuple length, the header, the pointer and a boolean that the row has a value out of line, then a three row comparison naming each engine, where its overflow goes, what stays in the row and whether SQL can read it, then a chunk here beside an overflow page in each of the other two and the largest value here, and a boolean that this server keeps the overflow in relations with how many TOAST tables the database has. Then stop the cluster, remove the data directory and the SQLite file, and note both in compare.txt.
hints:
  - 'InnoDB has no second relation for long values, so a search of the dictionary for the word toast is the way to show it'
  - 'The row format decides how much of a long value stays in the record, and the error about a row being too large names both numbers'
  - 'dbstat has one row per page with its type, so the overflow pages of a long value are visible as rows with no cells'
  - 'An overflow page holds the page size less four bytes, because those four are the pointer to the next one'
solution: |
  cd /home/learner/lab/to-t3
  mysql learner -N -e "select @@innodb_page_size as the_page_size, @@innodb_default_row_format as the_default_row_format, @@innodb_strict_mode as strict_mode" > innodb.txt
  mysql learner -e "create table to3_m1 (id int primary key, note longtext) engine = innodb" >> innodb.txt
  mysql learner -e "insert into to3_m1 values (1, repeat('x', 20000))" >> innodb.txt
  mysql learner -t -e "select id, length(note) as the_value_is_bytes, substr(note, 1, 8) as the_first_eight from to3_m1" >> innodb.txt
  mysql learner -t -e "select name, n_cols, row_format, space_type from information_schema.innodb_tables where name like 'learner/to3_m%' order by name" >> innodb.txt
  mysql learner -N -e "select count(*) as tables_of_mine_in_the_dictionary from information_schema.innodb_tables where name like 'learner/to3_%'" >> innodb.txt
  mysql learner -N -e "select count(*) as relations_with_toast_in_the_name from information_schema.innodb_tables where name like '%toast%'" >> innodb.txt
  mysql learner -N -e "select count(*) as views_whose_name_mentions_a_page from information_schema.tables where table_schema = 'information_schema' and table_name like '%PAGE%'" > innodberr.txt
  mysql learner -e "create table to3_m2 (a varchar(8000), b varchar(8000)) engine = innodb row_format = compact" >> innodberr.txt
  mysql learner -e "insert into to3_m2 values (repeat('x', 8000), repeat('y', 8000))" >> innodberr.txt
  mysql learner -t -e "select length(a) as the_first_column, length(b) as the_second from to3_m2" >> innodberr.txt
  mysql learner -e "create table to3_m5 (a char(200), b char(200), c char(200), d char(200), e char(200), f char(200), g char(200), h char(200), i char(200), j char(200), k char(200)) engine = innodb row_format = compact" >> innodberr.txt 2>&1
  mysql learner -e "create table to3_m3 (a varchar(8000), b varchar(8000)) engine = innodb row_format = dynamic" >> innodberr.txt
  mysql learner -t -e "select name, row_format from information_schema.innodb_tables where name in ('learner/to3_m2', 'learner/to3_m3') order by name" >> innodberr.txt
  mysql learner -e "create table to3_m4 (a varchar(20000)) engine = innodb" >> innodberr.txt 2>&1
  mysql learner -e "drop table to3_m1" >> innodberr.txt
  mysql learner -e "drop table to3_m2" >> innodberr.txt
  mysql learner -e "drop table to3_m3" >> innodberr.txt
  mysql learner -N -e "select count(*) as tables_of_mine_left from information_schema.innodb_tables where name like 'learner/to3_%'" >> innodberr.txt
  rm -f to3.db
  sqlite3 to3.db "create table to3_q (id integer primary key, note text)" "insert into to3_q values (1, 'short')" "insert into to3_q values (2, replace(hex(zeroblob(10000)), '00', 'ab'))"
  sqlite3 to3.db "select id, length(note) as the_value_is_bytes, substr(note, 1, 8) as the_first_eight from to3_q order by id" > sqlite.txt
  sqlite3 -table to3.db "select (select * from pragma_page_size) as page_size, (select * from pragma_page_count) as page_count" >> sqlite.txt
  sqlite3 -table to3.db "select pagetype, count(*) as pages, sum(pgsize) as bytes from dbstat group by pagetype order by pagetype" >> sqlite.txt
  sqlite3 -table to3.db "select pageno, pagetype, ncell, payload, unused, pgsize from dbstat order by pageno" >> sqlite.txt
  sqlite3 -table to3.db "select 4096 - 35 as the_most_a_leaf_cell_may_hold, 4096 - 4 as an_overflow_page_holds, (select count(*) from dbstat where pagetype = 'overflow') as overflow_pages, (select payload from dbstat where pagetype = 'leaf' and name = 'to3_q') as the_leaf_payload" >> sqlite.txt
  sqlite3 -table to3.db "select sum(pgsize) as dbstat_adds_up_to, (select * from pragma_page_size) * (select * from pragma_page_count) as page_size_times_count, sum(pgsize) = (select * from pragma_page_size) * (select * from pragma_page_count) as the_file_is_its_pages from dbstat" >> sqlite.txt
  sqlite3 to3.db "pragma integrity_check" >> sqlite.txt
  W=/home/learner/lab/to-t3
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5489 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5489 -d postgres"
  $Q -tAc "select current_setting('port')" > compare.txt
  $Q -c "create extension pageinspect" > /dev/null
  $Q -c "create table to3_t (id int primary key, note text) with (autovacuum_enabled = false)" >> compare.txt
  $Q -c "insert into to3_t select 1, string_agg(md5(g::text), '') from generate_series(1, 625) g" >> compare.txt
  T=$($Q -tAc "select relname from pg_class where oid = (select reltoastrelid from pg_class where oid = 'to3_t'::regclass)")
  $Q -tAc "select octet_length(note) as the_value_is_bytes, pg_column_size(note) as what_is_stored, coalesce(pg_column_compression(note), 'not compressed') as compression from to3_t where id = 1" >> compare.txt
  $Q -tAc "select count(*) as chunks, min(length(chunk_data)) as the_smallest_chunk, max(length(chunk_data)) as the_largest_chunk, sum(length(chunk_data)) as the_bytes from pg_toast.$T" >> compare.txt
  $Q -tAc "select lp_len as the_tuple_is_bytes, t_hoff as the_header, lp_len - t_hoff - 4 as the_pointer, (t_infomask & 4) <> 0 as it_has_a_value_out_of_line from heap_page_items(get_raw_page('to3_t', 0)) where lp = 1" >> compare.txt
  $Q -c "select engine, where_the_overflow_goes, what_stays_in_the_row, readable_with_sql from (values ('mysql', 'overflow pages in the tablespace', '768 bytes in compact, nothing in dynamic', 'no'), ('postgres', 'a toast table of 1996 byte chunks', 'an 18 byte pointer', 'yes, it is a relation'), ('sqlite', 'overflow pages chained in the file', 'the first part of the payload', 'through dbstat')) v(engine, where_the_overflow_goes, what_stays_in_the_row, readable_with_sql) order by engine" >> compare.txt
  $Q -tAc "select 1996 as a_chunk_here, 4092 as an_overflow_page_in_sqlite, 16384 as a_page_in_innodb, 1073741823 as the_largest_value_here" >> compare.txt
  $Q -tAc "select (select count(*) from pg_class where relkind = 't') > 0 as this_server_keeps_the_overflow_in_relations, (select count(*) from pg_class where relnamespace = 'pg_toast'::regnamespace and relkind = 't') as toast_tables_in_this_database" >> compare.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  rm -rf pgd
  rm -f to3.db
  echo "the cluster is stopped and the sqlite file is gone" >> compare.txt
checks:
  - name: "a long value in InnoDB"
    run: cd /home/learner/lab/to-t3 && test -s innodb.txt && cat innodb.txt
    expect: |
      16384	dynamic	1
      +----+--------------------+-----------------+
      | id | the_value_is_bytes | the_first_eight |
      +----+--------------------+-----------------+
      |  1 |              20000 | xxxxxxxx        |
      +----+--------------------+-----------------+
      +----------------+--------+------------+------------+
      | name           | n_cols | row_format | space_type |
      +----------------+--------+------------+------------+
      | learner/to3_m1 |      5 | Dynamic    | Single     |
      +----------------+--------+------------+------------+
      1
      0
  - name: "what the row format refuses"
    run: cd /home/learner/lab/to-t3 && test -s innodberr.txt && cat innodberr.txt
    expect: |
      2
      +------------------+------------+
      | the_first_column | the_second |
      +------------------+------------+
      |             8000 |       8000 |
      +------------------+------------+
      ERROR 1118 (42000) at line 1: Row size too large (> 8126). Changing some columns to TEXT or BLOB or using ROW_FORMAT=DYNAMIC or ROW_FORMAT=COMPRESSED may help. In current row format, BLOB prefix of 768 bytes is stored inline.
      +----------------+------------+
      | name           | row_format |
      +----------------+------------+
      | learner/to3_m2 | Compact    |
      | learner/to3_m3 | Dynamic    |
      +----------------+------------+
      ERROR 1074 (42000) at line 1: Column length too big for column 'a' (max = 16383); use BLOB or TEXT instead
      0
  - name: "the overflow pages of a file"
    run: cd /home/learner/lab/to-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      1|5|short
      2|20000|abababab
      +-----------+------------+
      | page_size | page_count |
      +-----------+------------+
      | 4096      | 6          |
      +-----------+------------+
      +----------+-------+-------+
      | pagetype | pages | bytes |
      +----------+-------+-------+
      | leaf     | 2     | 8192  |
      | overflow | 4     | 16384 |
      +----------+-------+-------+
      +--------+----------+-------+---------+--------+--------+
      | pageno | pagetype | ncell | payload | unused | pgsize |
      +--------+----------+-------+---------+--------+--------+
      | 1      | leaf     | 1     | 76      | 3908   | 4096   |
      | 2      | leaf     | 2     | 3645    | 429    | 4096   |
      | 3      | overflow | 0     | 4092    | 0      | 4096   |
      | 4      | overflow | 0     | 4092    | 0      | 4096   |
      | 5      | overflow | 0     | 4092    | 0      | 4096   |
      | 6      | overflow | 0     | 4092    | 0      | 4096   |
      +--------+----------+-------+---------+--------+--------+
      +-------------------------------+------------------------+----------------+------------------+
      | the_most_a_leaf_cell_may_hold | an_overflow_page_holds | overflow_pages | the_leaf_payload |
      +-------------------------------+------------------------+----------------+------------------+
      | 4061                          | 4092                   | 4              | 3645             |
      +-------------------------------+------------------------+----------------+------------------+
      +-------------------+-----------------------+-----------------------+
      | dbstat_adds_up_to | page_size_times_count | the_file_is_its_pages |
      +-------------------+-----------------------+-----------------------+
      | 24576             | 24576                 | 1                     |
      +-------------------+-----------------------+-----------------------+
      ok
  - name: "the three engines side by side"
    run: cd /home/learner/lab/to-t3 && test -s compare.txt && cat compare.txt
    expect: |
      5489
      CREATE TABLE
      INSERT 0 1
      20000|20000|not compressed
      11|40|1996|20000
      46|24|18|t
        engine  |      where_the_overflow_goes       |          what_stays_in_the_row           |   readable_with_sql   
      ----------+------------------------------------+------------------------------------------+-----------------------
       mysql    | overflow pages in the tablespace   | 768 bytes in compact, nothing in dynamic | no
       postgres | a toast table of 1996 byte chunks  | an 18 byte pointer                       | yes, it is a relation
       sqlite   | overflow pages chained in the file | the first part of the payload            | through dbstat
      (3 rows)

      1996|4092|16384|1073741823
      t|40
      the cluster is stopped and the sqlite file is gone
```
