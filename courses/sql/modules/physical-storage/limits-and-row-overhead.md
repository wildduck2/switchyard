---
id: limits-and-row-overhead
title: "Limits and row overhead"
objective: "State the hard limits on a table, a row, a column and an identifier, and measure what a row costs beyond its data."
objectives:
  - "State the limit on columns, identifiers, one value, one row and one index entry, and show the server refusing each."
  - "Measure what a row costs on disk beyond the bytes of its columns."
  - "Explain why the order of a table's columns changes its size."
  - "Say where the other two engines put the same limits and the same per row overhead."
---

Every structure the earlier lessons of this module read has a size, and every size has a ceiling. A page is 8192 bytes, so a tuple cannot be larger than a page. A line pointer is an address in that page, so there cannot be more of them than fit. An identifier is stored in a fixed width type, so a name has a maximum length. None of these numbers are policy. They all fall out of the on disk format the last five lessons took apart.

This lesson collects them. Half of it is the server refusing things: a table with too many columns, a row that will not fit on a page, a value too large to index, a function with too many arguments. The other half is the arithmetic of what a row costs when it is accepted, which is never just the bytes of its columns. A row of one boolean costs 36 bytes on disk, and the boolean is one of them.

Both halves matter for the same reason. The limits tell you which designs the server will not accept at all, and the overhead tells you what the designs it does accept cost. A table of a hundred million narrow rows is mostly header, and a table whose columns are in the wrong order pays for padding on every row of it. Neither is visible in the schema you wrote. Both are visible in the bytes.

## The lab

A cluster of our own again, on its own port, with autovacuum off so that nothing rewrites a page while we are measuring it. Everything in this lesson is a fresh table, so a cluster of our own also keeps the course cluster free of the fourteen hundred column tables we are about to make.

```console runnable
$ cd /home/learner/lab && rm -rf /home/learner/lab/lr && mkdir -p /home/learner/lab/lr && cd /home/learner/lab/lr && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && echo "the cluster is made"
the cluster is made
```

```console runnable
$ cd /home/learner/lab/lr && printf '%s\n' "port = 5496" "unix_socket_directories = '/home/learner/lab/lr'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && tail -4 pgd/postgresql.conf
port = 5496
unix_socket_directories = '/home/learner/lab/lr'
log_line_prefix = ''
autovacuum = off
```

```console runnable
$ cd /home/learner/lab/lr && pg_ctl -D pgd -l lab.log start > /dev/null && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/lr -p 5496 -q && break; sleep 1; done; pg_isready -h /home/learner/lab/lr -p 5496
/home/learner/lab/lr:5496 - accepting connections
```

## The identifier limit

The limit on a name is the first one to meet because it is the one you can hit by typing. It is 63 characters, and it is readable as a setting.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "select current_setting('max_identifier_length') as the_identifier_limit, pg_column_size('x'::name) as one_name_value_costs, typlen as the_name_type_is from pg_type where typname = 'name'"
 the_identifier_limit | one_name_value_costs | the_name_type_is 
----------------------+----------------------+------------------
 63                   |                   64 |               64
(1 row)
```

The number comes from a type. A name in the catalogues is stored as `name`, which is a fixed 64 byte type, and one of those bytes is the terminator. That is the whole reason the limit is 63 rather than a round number: it is `NAMEDATALEN` minus one, and `NAMEDATALEN` is 64 because the catalogues want a fixed width column.

What makes it unusual among the limits in this lesson is that the server does not refuse a longer name. It truncates it and tells you.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && N=$(printf 'a%.0s' $(seq 1 61)) && $Q -c "create table lr_$N (id int)" && $Q -tAc "select relname, length(relname) as it_kept from pg_class where relname like 'lr_aaa%'"
NOTICE:  identifier "lr_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" will be truncated to "lr_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
CREATE TABLE
lr_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|63
```

The statement succeeded. The table is called the first 63 characters of what you asked for, and the notice is the only warning you get. Two tables whose names differ only after the 63rd character are the same name, which is a real source of confusion in generated schemas.

A name of exactly 63 characters is kept whole. The one to watch is a name the server builds for you, because an index name is the table name plus the column name plus a suffix, and that gets truncated too.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && N=$(printf 'b%.0s' $(seq 1 60)) && $Q -c "create table lr_$N (id int)" && $Q -tAc "select relname, length(relname) as it_kept from pg_class where relname like 'lr_bbb%'" && $Q -c "create index on lr_$N (id)" && $Q -tAc "select relname, length(relname) as the_index_name_is from pg_class where relname like 'lr_bbb%' and relkind = 'i'"
CREATE TABLE
lr_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb|63
CREATE INDEX
lr_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb_id_idx|63
```

The index on a 63 character table is called the table name cut short enough to leave room for the column and the suffix. If you rely on generated index names in scripts, this is where they stop being predictable.

## Columns per table

The limit is 1600, and it is not a round number either. The column count lives in the low eleven bits of the second info mask of a tuple header, which the lesson on the tuple header read, and the rest of that word is flags. Sixteen hundred is what is left after the header's own arithmetic.

Building a table that wide is a statement of sixteen kilobytes, so it is worth generating rather than typing.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -tAc "select 'create table lr_1600 (' || string_agg(format('c%s int', g), ', ') || ')' from generate_series(1, 1600) g" > wide.sql && echo "the statement is $(wc -c < wide.sql) bytes long" && $Q -f wide.sql && $Q -tAc "select relnatts as the_catalogue_says, (select count(*) from pg_attribute where attrelid = 'lr_1600'::regclass and attnum > 0) as the_attributes, (select count(*) from pg_attribute where attrelid = 'lr_1600'::regclass and attnum < 0) as system_columns_as_well from pg_class where relname = 'lr_1600'"
the statement is 16515 bytes long
CREATE TABLE
1600|1600|6
```

The catalogue agrees, and the six system columns are there as well, which is why the header's eleven bits need the room they do. One more column is refused.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -tAc "select 'create table lr_1601 (' || string_agg(format('c%s int', g), ', ') || ')' from generate_series(1, 1601) g" > wide2.sql && $Q -f wide2.sql; echo "that is the limit"
psql:wide2.sql:1: ERROR:  tables can have at most 1600 columns
that is the limit
```

Now the part that catches people. A dropped column is not removed from the catalogue, because the attribute numbers of the columns after it would have to change and every stored tuple refers to them by number. The row stays, marked as dropped.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "alter table lr_1600 drop column c1" && $Q -c "alter table lr_1600 add column c1601 int"; $Q -tAc "select count(*) as attributes_still_recorded, count(*) filter (where attisdropped) as of_those_dropped, max(attnum) as the_highest_number from pg_attribute where attrelid = 'lr_1600'::regclass and attnum > 0"
ALTER TABLE
ERROR:  tables can have at most 1600 columns
1600|1|1600
```

Dropping a column and adding another does not get you back under the limit. A table that has had 1600 columns is full forever, and the only way back is a rewrite into a new table. For a schema that adds and drops columns on a schedule, that is a design constraint rather than a curiosity, and it belongs in the same conversation as [[changing-a-live-schema]].

## A row with no columns

A table with no columns at all is legal, and it is the cleanest way to see what a row costs before any data.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create table lr_none ()" -c "insert into lr_none default values" > /dev/null && $Q -c "select pg_column_size(t.*) as a_row_with_no_columns, pg_relation_size('lr_none') as the_file, 24 as the_tuple_header, 4 as one_line_pointer from lr_none t"
 a_row_with_no_columns | the_file | the_tuple_header | one_line_pointer 
-----------------------+----------+------------------+------------------
                    24 |     8192 |               24 |                4
(1 row)
```

Twenty four bytes for a row holding nothing. That is the tuple header, which the lesson on the tuple header read field by field, and it is the floor under every row in this server. The file is one page, because a page is the unit the file grows in.

## The row that will not fit

A tuple cannot span pages, so a row has to fit in one. The reason you can nevertheless store a megabyte in a text column is the mechanism the TOAST lesson took apart: the server compresses the wide values and then moves them out of the row until the tuple fits.

Ten thousand characters of repeated text is nothing to that machinery, because it compresses to almost nothing.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create table lr_big (a text, b text)" -c "insert into lr_big values (repeat('x', 5000), repeat('y', 5000))" > /dev/null && $Q -tAc "select pg_column_size(a) as the_first_value, pg_column_size(b) as the_second, pg_column_size(t.*) as the_row, length(a) + length(b) as characters_in_it, pg_relation_size((select reltoastrelid from pg_class where relname = 'lr_big')) as bytes_in_the_toast_table from lr_big t"
69|69|165|10000|0
```

Two values of five thousand characters each, stored in sixty nine bytes apiece, in a row of 165 bytes, with an empty TOAST table. The compression did all the work and nothing had to leave the row.

Turn both halves of the mechanism off and the same insert is refused.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "alter table lr_big alter column a set storage plain, alter column b set storage plain" && $Q -c "insert into lr_big values (repeat('x', 5000), repeat('y', 5000))"; $Q -tAc "select 8192 - 32 as the_maximum_the_message_names, 24 as a_page_header, 4 as one_line_pointer, 32 as the_two_aligned_to_eight"
ALTER TABLE
ERROR:  row is too big: size 10032, maximum size 8160
8160|24|4|32
```

That is the hard limit on one row: 8160 bytes, and the message says it plainly. The number is the page less the page header and one line pointer, aligned up to eight. A row cannot be larger than that, no matter what it holds, and the only reason wide rows work at all is compression and out of line storage.

## One value

A single value has its own ceiling, and it is not about pages.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "select length(repeat('x', 1073741824))"; $Q -c "select pg_column_size(repeat('x', 100000)) as a_hundred_thousand_characters, 2^30 as the_varlena_limit, pg_size_pretty((2^30)::bigint) as in_units, 4 as the_length_header_is, 2 as flag_bits_of_it"
ERROR:  requested length too large
 a_hundred_thousand_characters | the_varlena_limit | in_units | the_length_header_is | flag_bits_of_it 
-------------------------------+-------------------+----------+----------------------+-----------------
                        100004 |        1073741824 | 1024 MB  |                    4 |               2
(1 row)
```

One gigabyte, and the reason is the length header. A variable width value carries a four byte header of which two bits are flags, which leaves thirty bits for the length, which is 2 to the 30. Every `text`, `bytea`, `json` and array in this server is subject to it, and the error arrives before any memory is allocated.

## The index entry limit

A btree entry has a tighter limit than a row, because a btree page has to hold at least three entries for the tree to work at all. Compression hides this too, so the demonstration needs a value that will not compress: four hundred md5 hashes glued together are 3200 characters of hexadecimal that `pglz` can do nothing with.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create table lr_idx (t text)" -c "insert into lr_idx select string_agg(md5(g::text), '') from generate_series(1, 100) g" > /dev/null && $Q -c "select length(t) as characters, pg_column_size(t) as bytes_stored, pg_column_size(t) = length(t) + 4 as it_did_not_compress from lr_idx"
 characters | bytes_stored | it_did_not_compress 
------------+--------------+---------------------
       3200 |         3200 | f
(1 row)
```

Stored at its length plus the four byte header, with no compression. Now index it.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create index on lr_idx (t)"; $Q -tAc "select 2704 as the_limit, (8192 - 24) / 3 as a_third_of_a_page, 2704 * 3 + 24 as back_to_a_page"
ERROR:  index row size 3216 exceeds btree version 4 maximum 2704 for index "lr_idx_t_idx"
DETAIL:  Index row references tuple (0,1) in relation "lr_idx".
HINT:  Values larger than 1/3 of a buffer page cannot be indexed.
Consider a function index of an MD5 hash of the value, or use full text indexing.
2704|2722|8136
```

Two thousand seven hundred and four bytes, and the hint names the reason: a value larger than a third of a page cannot be indexed. A third of the usable page is 2722, and 2704 is that rounded down to leave room for the page's own bookkeeping.

The boundary is exact, and it is worth finding by hand, because the entry carries a header of its own.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create index on lr_idx (left(t, 2700))"; $Q -c "create index on lr_idx (left(t, 2692))" && $Q -tAc "select count(*) as indexes_the_table_has from pg_index where indrelid = 'lr_idx'::regclass"
ERROR:  index row size 2712 exceeds btree version 4 maximum 2704 for index "lr_idx_left_idx"
DETAIL:  Index row references tuple (0,1) in relation "lr_idx".
HINT:  Values larger than 1/3 of a buffer page cannot be indexed.
Consider a function index of an MD5 hash of the value, or use full text indexing.
CREATE INDEX
1
```

A 2700 character prefix is 2712 bytes as an index entry and is refused by eight. A 2692 character prefix fits. If you need to index a value longer than that, the hint tells you what to do instead: index a hash of it, or use the text search machinery from [[text-search]].

## Columns in an index, arguments to a function

Two more compiled in limits, both of which you can reach by generating a statement.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -tAc "select 'create index lr_many on lr_1600 (' || string_agg(format('c%s', g), ', ') || ')' from generate_series(2, 34) g" > idx.sql && $Q -f idx.sql; $Q -tAc "select 'create index lr_32 on lr_1600 (' || string_agg(format('c%s', g), ', ') || ')' from generate_series(2, 33) g" > idx2.sql && $Q -f idx2.sql && $Q -tAc "select indnatts as columns_the_index_has from pg_index where indexrelid = 'lr_32'::regclass"
psql:idx.sql:1: ERROR:  cannot use more than 32 columns in an index
CREATE INDEX
32
```

Thirty two columns in one index, which is `INDEX_MAX_KEYS`, and a 32 column index is accepted. Beyond that the server is not interested, which is rarely a problem: an index on 32 columns is already a design question rather than a tuning one, and [[indexes]] has the better answer.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -tAc "select 'create function lr_f(' || string_agg(format('a%s int', g), ', ') || ') returns int as \$q\$ select 1 \$q\$ language sql' from generate_series(1, 101) g" > fn.sql && $Q -f fn.sql; echo "one hundred is the limit"
psql:fn.sql:1: ERROR:  functions cannot have more than 100 arguments
one hundred is the limit
```

A hundred arguments to a function, which is `FUNC_MAX_ARGS`. Both numbers are chosen at compile time and both are in the header the server is built from.

## The hard numbers in one place

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "select pg_size_pretty((4294967296::bigint * 8192)) as the_largest_table, pg_size_pretty((2^30)::bigint) as the_largest_value, 1600 as columns_a_table, 32 as columns_an_index, 100 as arguments_a_function, 63 as an_identifier"
 the_largest_table | the_largest_value | columns_a_table | columns_an_index | arguments_a_function | an_identifier 
-------------------+-------------------+-----------------+------------------+----------------------+---------------
 32 TB             | 1024 MB           |            1600 |               32 |                  100 |            63
(1 row)
```

Thirty two terabytes for one table is 2 to the 32 pages of 8192 bytes, because a block number is a 32 bit integer. A gigabyte for one value is the length header. Sixteen hundred columns and 32 index columns and a hundred arguments are compiled in, and 63 characters is `NAMEDATALEN` minus one. Every number in that row comes from a type or a struct, which is why they do not move between releases.

## What a row costs

A row of one boolean holds one byte of data. Measuring what it costs on disk is the point of this half of the lesson, and the measurement needs a hundred thousand rows and a fill factor of 100 so that nothing is held back for updates.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create table lr_bool (a boolean) with (fillfactor = 100)" -c "insert into lr_bool select true from generate_series(1, 100000)" > /dev/null && $Q -c "select pg_column_size(t.*) as one_row, pg_relation_size('lr_bool') as the_file, pg_relation_size('lr_bool') / 8192 as pages, round(pg_relation_size('lr_bool')::numeric / 100000, 1) as bytes_a_row, 100000 / (pg_relation_size('lr_bool') / 8192) as rows_a_page from lr_bool t limit 1"
 one_row | the_file | pages | bytes_a_row | rows_a_page 
---------+----------+-------+-------------+-------------
      25 |  3629056 |   443 |        36.3 |         225
(1 row)
```

Thirty six bytes on disk for one byte of data, and 225 rows in a page. The row itself is 25 bytes, which is the 24 byte header plus the one byte boolean.

Change the column to an integer and nothing changes.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create table lr_int (a int) with (fillfactor = 100)" -c "insert into lr_int select g from generate_series(1, 100000) g" > /dev/null && $Q -c "select pg_column_size(t.*) as one_row, pg_relation_size('lr_int') as the_file, round(pg_relation_size('lr_int')::numeric / 100000, 1) as bytes_a_row, pg_relation_size('lr_int') = pg_relation_size('lr_bool') as the_same_as_the_boolean from lr_int t limit 1"
 one_row | the_file | bytes_a_row | the_same_as_the_boolean 
---------+----------+-------------+-------------------------
      28 |  3629056 |        36.3 | t
(1 row)
```

The row is 28 bytes rather than 25, and the file is exactly the same size, because both are rounded up to the same multiple of eight. A boolean column costs the same as an integer column here, which is the first thing to know before designing a narrow table around small types.

The page says where the other bytes went.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create extension pageinspect" > /dev/null && $Q -c "select count(*) as line_pointers, min(lp_len) as the_shortest_tuple, max(lp_off) as the_last_offset, 8192 - max(lp_off) - min(lp_len) as bytes_after_it from heap_page_items(get_raw_page('lr_bool', 0))" && $Q -tAc "select (8192 - 24) / (4 + 32) as what_the_arithmetic_says, 291 as the_cap_in_the_source, (8192 - 24) / 291 as bytes_a_tuple_at_that_cap"
 line_pointers | the_shortest_tuple | the_last_offset | bytes_after_it 
---------------+--------------------+-----------------+----------------
           226 |                 25 |            8160 |              7
(1 row)

226|291|28
```

Two hundred and twenty six line pointers on page 0, the shortest tuple is 25 bytes, and the lowest tuple starts at offset 8160 with seven bytes after it that nothing can use. The arithmetic is the page less its header, divided by one tuple rounded up to eight plus its four byte line pointer. The server also has a hard cap of 291 tuples on a page, which would need a 28 byte tuple to reach and no heap tuple is that small.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "select 1 as data_bytes, 24 as tuple_header, 25 as the_tuple_is, 32 as aligned_to_eight, 4 as one_line_pointer, 36 as the_row_costs_on_disk"
 data_bytes | tuple_header | the_tuple_is | aligned_to_eight | one_line_pointer | the_row_costs_on_disk 
------------+--------------+--------------+------------------+------------------+-----------------------
          1 |           24 |           25 |               32 |                4 |                    36
(1 row)
```

That is the whole of it: one byte of data, a 24 byte header, aligned up to 32, plus a four byte line pointer in the array at the front of the page. Thirty six bytes a row, of which one is yours. For a table of a hundred million narrow rows that is 3.6 gigabytes of which 100 megabytes is data, and it is the reason a wide row is cheaper per byte than a narrow one.
## Column order and padding

Every fixed width type has an alignment, and a value of that type starts at a multiple of it. An eight byte integer starts on an eight byte boundary. If the column before it ends four bytes short of one, those four bytes are padding, and they are stored.

The same three columns in two orders make the point.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create table lr_pad1 (a int, b bigint, c int)" -c "create table lr_pad2 (b bigint, a int, c int)" -c "insert into lr_pad1 values (1, 2, 3)" -c "insert into lr_pad2 values (2, 1, 3)" > /dev/null && $Q -c "select pg_column_size(t.*) as the_whole_row, pg_column_size(a) + pg_column_size(b) + pg_column_size(c) as the_columns_alone, pg_column_size(t.*) - 24 as the_data_part from lr_pad1 t" && $Q -c "select pg_column_size(t.*) as the_whole_row, pg_column_size(a) + pg_column_size(b) + pg_column_size(c) as the_columns_alone, pg_column_size(t.*) - 24 as the_data_part from lr_pad2 t"
 the_whole_row | the_columns_alone | the_data_part 
---------------+-------------------+---------------
            44 |                16 |            20
(1 row)

 the_whole_row | the_columns_alone | the_data_part 
---------------+-------------------+---------------
            40 |                16 |            16
(1 row)
```

The columns hold sixteen bytes in both tables. The first row is 44 bytes and the second is 40, which is twenty bytes of data against sixteen. The four bytes are the gap between the first integer and the eight byte integer that follows it. In the second table the eight byte column comes first and the two four byte columns sit side by side after it, so there is no gap.

Four bytes a row is nothing until you count the rows.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "insert into lr_pad1 select g, g, g from generate_series(1, 100000) g" -c "insert into lr_pad2 select g, g, g from generate_series(1, 100000) g" > /dev/null && $Q -c "select pg_relation_size('lr_pad1') as badly_ordered, pg_relation_size('lr_pad2') as well_ordered, pg_relation_size('lr_pad1') - pg_relation_size('lr_pad2') as the_difference, pg_size_pretty((pg_relation_size('lr_pad1') - pg_relation_size('lr_pad2'))::bigint) as in_units, round(100.0 * (pg_relation_size('lr_pad1') - pg_relation_size('lr_pad2')) / pg_relation_size('lr_pad2'), 1) as percent_wasted"
 badly_ordered | well_ordered | the_difference | in_units | percent_wasted 
---------------+--------------+----------------+----------+----------------
       5218304 |      4431872 |         786432 | 768 kB   |           17.7
(1 row)
```

Three quarters of a megabyte on a hundred thousand rows, which is eighteen percent of the table. The schemas are identical in every way a query can see. The rule that falls out of it is simple enough to apply without measuring: declare the widest fixed width columns first and the narrowest last, and put the variable width ones at the end. [[modelling]] is where the rest of the table design conversation lives, but this part of it is mechanical.

The alignment of each type is in the catalogue.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "select typname, typlen, typalign, typstorage from pg_type where typname in ('bool', 'int2', 'int4', 'int8', 'float8', 'numeric', 'text', 'uuid', 'timestamptz') order by typlen desc, typname"
   typname   | typlen | typalign | typstorage 
-------------+--------+----------+------------
 uuid        |     16 | c        | p
 float8      |      8 | d        | p
 int8        |      8 | d        | p
 timestamptz |      8 | d        | p
 int4        |      4 | i        | p
 int2        |      2 | s        | p
 bool        |      1 | c        | p
 numeric     |     -1 | i        | m
 text        |     -1 | i        | x
(9 rows)
```

The letter is the alignment class: `d` is eight bytes, `i` is four, `s` is two and `c` is one. A `uuid` is sixteen bytes long with single byte alignment, so it never needs padding. The two types with a length of minus one are variable width, and their storage letters are from the TOAST lesson: `x` compresses and moves out of line, `m` compresses only.

## The null bitmap again

A null is not stored. What is stored is a bit, and the bitmap only exists if the row has at least one null in it.

```console runnable
$ cd /home/learner/lab/lr && Q="psql -w -X -h /home/learner/lab/lr -p 5496 -d postgres" && $Q -c "create table lr_null (a int, b int, c int, d int, e int, f int, g int, h int, i int, j int)" -c "insert into lr_null values (1,2,3,4,5,6,7,8,9,10)" -c "insert into lr_null values (1,2,3,4,5,6,7,8,9,null)" > /dev/null && $Q -c "select pg_column_size(t.*) as the_row, j is null as it_has_a_null, pg_column_size(t.*) - 24 as beyond_the_header from lr_null t order by 2"
 the_row | it_has_a_null | beyond_the_header 
---------+---------------+-------------------
      64 | f             |                40
      68 | t             |                44
(2 rows)
```

The row with no nulls is 64 bytes. The row with one null is 68, which is larger. The null saved four bytes of data, and the bitmap cost eight bytes of header, because ten bits of bitmap round the header up from 24 to 32. The lesson on the tuple header has the full arithmetic. The practical form of it is that a null is free in a narrow table and costs eight bytes in a table wide enough to need a second byte of bitmap, until the nulls are numerous enough to pay for it.

## Clearing up

```console runnable
$ cd /home/learner/lab/lr && pg_ctl -D pgd -m fast stop > /dev/null && echo "the cluster is stopped" && cd /home/learner/lab && rm -rf /home/learner/lab/lr && echo "the folder is gone" && pgrep -c postgres
the cluster is stopped
the folder is gone
9
```

## MySQL

The limits there are different numbers from different causes, and the interesting part is which ones are a property of the server and which of the storage engine.

```console runnable
$ mysql learner -N -e "select @@max_allowed_packet as the_packet_limit, @@innodb_page_size as the_page_size, @@innodb_default_row_format as the_row_format, 64 as an_identifier, 4096 as columns_a_table_may_declare"
67108864	16384	dynamic	64	4096
```

A sixteen kilobyte page, a 64 character identifier, and a declared limit of 4096 columns per table. The identifier limit is the first one to check, because it is a hard refusal rather than a truncation.

```console runnable
$ N=$(printf 'a%.0s' $(seq 1 62)) && mysql learner -e "create table lr_$N (id int)" 2>&1 | head -1; N=$(printf 'a%.0s' $(seq 1 61)) && mysql learner -e "create table lr_$N (id int)" && mysql learner -N -e "select table_name, length(table_name) as it_took from information_schema.tables where table_schema = 'learner'"
ERROR 1059 (42000) at line 1: Identifier name 'lr_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' is too long
lr_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa	64
```

Sixty five characters is refused with error 1059. Sixty four is accepted whole. Compare that with this server, which truncates at 63 and tells you: the same mistake gives a broken script there and a stopped script here, and the stopped script is easier to fix.

The column limit is where the server and the engine disagree.

```console runnable
$ C=$(seq 1 1017 | awk '{printf "%sc%s int", (NR>1?",":""), $1}') && mysql learner -e "create table lr_1017 ($C)" && mysql learner -N -e "select count(*) as columns_it_has from information_schema.columns where table_name = 'lr_1017'"
1017
```

A thousand and seventeen columns are accepted, which is nowhere near the 4096 the server declares, because the engine has a limit of its own. One more is refused.

```console runnable
$ C=$(seq 1 1018 | awk '{printf "%sc%s int", (NR>1?",":""), $1}') && mysql learner -e "create table lr_1018 ($C)" 2>&1 | head -1; C=$(seq 1 4097 | awk '{printf "%sc%s int", (NR>1?",":""), $1}') && mysql learner -e "create table lr_4097 ($C)" 2>&1 | head -1
ERROR 1117 (HY000) at line 1: Too many columns
ERROR 1117 (HY000) at line 1: Too many columns
```

The same error for 1018 columns and for 4097, which is the engine refusing in both cases. The declared 4096 is the server's number, and no InnoDB table will ever reach it.

The row limit is two limits, and they catch different mistakes.

```console runnable
$ mysql learner -e "create table lr_row (a varchar(16383), b varchar(16383), c varchar(16383), d varchar(16383))" 2>&1 | head -1; mysql learner -e "create table lr_row (a varchar(16000), b varchar(300))" && mysql learner -N -e "select 16000 * 4 + 300 * 4 as bytes_those_two_can_hold, 65535 as the_declared_row_limit, 8126 as what_a_page_allows"
ERROR 1118 (42000) at line 1: Row size too large. The maximum row size for the used table type, not counting BLOBs, is 65535. This includes storage overhead, check the manual. You have to change some columns to TEXT or BLOBs
65200	65535	8126
```

Four `varchar` columns of the maximum declared width are refused for the declared row size, which is 65535 bytes and is a limit on what the columns say they can hold rather than on what they do hold. Two columns adding to 65200 bytes are accepted. The second limit is the one the TOAST lesson met, which is that an actual row has to fit in half a page, and that error names 8126.

The index key limit is one number with a prefix mechanism around it.

```console runnable
$ mysql learner -e "create table lr_key (t varchar(1024))" && mysql learner -e "create index lr_key_t on lr_key (t)" 2>&1 | head -1; mysql learner -e "create index lr_key_p on lr_key (t(768))" && mysql learner -N -e "select index_name, sub_part as the_prefix_it_indexed, 3072 as the_key_limit, 768 * 4 as that_prefix_in_bytes from information_schema.statistics where table_name = 'lr_key'"
ERROR 1071 (42000) at line 1: Specified key was too long; max key length is 3072 bytes
lr_key_p	768	3072	3072
```

A `varchar` of 1024 characters is 4096 bytes in this character set and cannot be indexed, with the limit named as 3072. Indexing the first 768 characters works, because 768 times four is exactly 3072, and the catalogue records the prefix length. That is the same decision this server offers through an expression index, with the difference that there it is part of the index definition rather than a separate kind of index.

Two more limits come as plain refusals.

```console runnable
$ K=$(seq 1 17 | awk '{printf "%sc%s", (NR>1?",":""), $1}') && mysql learner -e "create index lr_many on lr_1017 ($K)" 2>&1 | head -1; A=$(seq 1 65 | awk '{printf "%sadd index li%s (c%s)", (NR>1?",":""), $1, $1}') && mysql learner -e "alter table lr_1017 $A" 2>&1 | head -1
ERROR 1070 (42000) at line 1: Too many key parts specified; max 16 parts allowed
ERROR 1069 (42000) at line 1: Too many keys specified; max 64 keys allowed
```

Sixteen columns in one index and 64 indexes on one table. Both are lower than this server's 32 index columns and its unlimited indexes per table.

```console runnable
$ A=$(seq 1 64 | awk '{printf "%sadd index li%s (c%s)", (NR>1?",":""), $1, $1}') && mysql learner -e "alter table lr_1017 $A" && mysql learner -N -e "select count(distinct index_name) as indexes_it_took, 64 as the_limit from information_schema.statistics where table_name = 'lr_1017'"
64	64
```

Sixty four is accepted. A table with 64 indexes is a design problem rather than a limit problem, but the limit exists and generated schemas find it.

The per row overhead there is not readable byte by byte, but the catalogue reports it.

```console runnable
$ mysql learner -e "create table lr_small (a int)" && mysql learner -e "insert into lr_small select 1 from information_schema.columns limit 1000" && mysql learner -e "analyze table lr_small" > /dev/null && mysql learner -N -e "select table_rows, avg_row_length as bytes_a_row, data_length, index_length from information_schema.tables where table_name = 'lr_small'"
1000	65	65536	0
```

A thousand rows of one integer in 65536 bytes, which is 65 bytes a row against our 36. The row is a record in the clustered index, and a clustered index record carries more than ours does.

```console runnable
$ mysql learner -N -e "select 6 as a_hidden_row_id, 6 as a_transaction_id, 7 as a_rollback_pointer, 19 as the_three_together, 5 as the_record_header" && mysql learner -e "drop table lr_small, lr_key, lr_row, lr_1017, lr_$(printf 'a%.0s' $(seq 1 61))" && mysql learner -N -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner'"
6	6	7	19	5
0
```

Those are the three hidden columns the tuple header lesson found in that engine's dictionary: a six byte row id for a table with no primary key, a six byte transaction id and a seven byte rollback pointer, plus a five byte record header. Nineteen bytes of hidden columns against our 24 byte header, in a page four times the size.

## SQLite

One file, one writer, and limits that are compile time constants you can read out of the library.

```console runnable
$ rm -rf /home/learner/lab/lq && mkdir -p /home/learner/lab/lq && cd /home/learner/lab/lq && C=$(seq 1 2000 | awk '{printf "%sc%s", (NR>1?",":""), $1}') && sqlite3 lq.db "create table lq_2000 ($C)" && sqlite3 lq.db "select count(*) as columns_it_has from pragma_table_info('lq_2000')"
2000
```

Two thousand columns, which is the default `SQLITE_MAX_COLUMN`. One more is refused.

```console runnable
$ cd /home/learner/lab/lq && C=$(seq 1 2001 | awk '{printf "%sc%s", (NR>1?",":""), $1}') && sqlite3 lq.db "create table lq_2001 ($C)" 2>&1 | head -1; sqlite3 lq.db "select count(*) as tables_in_the_file from sqlite_master where type = 'table'"
Error: in prepare, too many columns on lq_2001
1
```

The error is reported by the statement rather than by the file, and the file is unchanged. Notice that the shell exits zero: a script that creates tables there has to read the output rather than the status.

Identifiers have no limit at all.

```console runnable
$ cd /home/learner/lab/lq && N=$(printf 'a%.0s' $(seq 1 200)) && sqlite3 lq.db "create table lq_$N (id integer)" && sqlite3 lq.db "select length(name) as the_name_it_took from sqlite_master where name like 'lq_aa%'"
203
```

Two hundred and three characters, kept whole. There is no `name` type and no catalogue column of a fixed width, because the schema is stored as the text of the statement that made it.

Every limit the library was built with is readable as rows.

```console runnable
$ cd /home/learner/lab/lq && sqlite3 lq.db "select * from pragma_compile_options where compile_options like 'MAX%'"
MAX_ATTACHED=10
MAX_COLUMN=2000
MAX_COMPOUND_SELECT=500
MAX_DEFAULT_PAGE_SIZE=32768
MAX_EXPR_DEPTH=1000
MAX_FUNCTION_ARG=127
MAX_LENGTH=1000000000
MAX_LIKE_PATTERN_LENGTH=50000
MAX_MMAP_SIZE=0x7fff0000
MAX_PAGE_COUNT=0xfffffffe
MAX_PAGE_SIZE=65536
MAX_SCHEMA_RETRY=25
MAX_SQL_LENGTH=1000000000
MAX_TRIGGER_DEPTH=1000
MAX_VARIABLE_NUMBER=250000
MAX_VDBE_OP=250000000
MAX_WORKER_THREADS=8
```

Seventeen settings, and the ones that matter here are 2000 columns, a billion bytes for one value and for one statement, 127 arguments to a function and a page count limit written in hexadecimal. That is the whole list, in one query, from inside the database. Neither of the other two engines will tell you this much about how they were built.

```console runnable
$ cd /home/learner/lab/lq && sqlite3 lq.db "pragma max_page_count" && sqlite3 lq.db "select round(4294967294 * 4096.0 / 1024 / 1024 / 1024 / 1024, 1) as terabytes_a_file_could_hold, 1000000000 as the_length_limit, 2000 as columns_a_table, 127 as arguments_a_function"
4294967294
16.0|1000000000|2000|127
```

The page limit times the page size is sixteen terabytes, which is the same order as this server's 32. A billion bytes for one value is the same order as our gigabyte, and for the same kind of reason: a length is stored in a fixed number of bits.

The per row overhead there is the smallest of the three.

```console runnable
$ cd /home/learner/lab/lq && stdbuf -oL sqlite3 lq2.db "create table lq_one (a integer)" "insert into lq_one select value from generate_series(1,1000)" "select (select page_count from pragma_page_count) as pages, (select page_size from pragma_page_size) as page_size" ".shell stat -c '%s %n' lq2.db"
5|4096
20480 lq2.db
```

```console runnable
$ cd /home/learner/lab/lq && sqlite3 lq2.db "select sum(payload) as payload_bytes, sum(unused) as unused_bytes, count(*) as pages, round(sum(payload) * 1.0 / 1000, 2) as payload_a_row from dbstat where name = 'lq_one'" && sqlite3 lq2.db "select round((select page_count from pragma_page_count) * 4096.0 / 1000, 2) as file_bytes_a_row, 4 as a_rowid_takes_at_most, 1 as the_integer_takes, 2 as the_cell_header_takes"
3872|7587|4|3.87
20.48|4|1|2
```

A thousand integers in four pages of a five page file. The payload is 3872 bytes, which is 3.87 bytes a row, and the file is 20.48 bytes a row including the schema page and the free space inside the leaves. A row there is a cell, and a cell of one small integer is a two byte header, a varint row id and a varint value, which is why the payload is under four bytes a row where ours is 25.

The three engines put the same ceilings in different places. This server's limits come from the page, the tuple header and the length header of a value, and every one of them is a struct you can point at. That engine's come from the page, the clustered index record and the declared widths of the columns, with the engine refusing things the server would allow. SQLite's are compile time constants you can read as rows, and its per row overhead is a few bytes because there is no transaction id in the row and no line pointer array in the page.

```console runnable
$ cd /home/learner/lab/lq && sqlite3 lq2.db "pragma integrity_check" && cd /home/learner/lab && rm -rf /home/learner/lab/lq && echo "the sqlite folder is gone, folders of ours left: $(ls /home/learner/lab | grep "^l" | wc -l)" && pgrep -c postgres
ok
the sqlite folder is gone, folders of ours left: 0
9
[exit 0]
```
## Check yourself

```quiz
id: q-lr-identifier-limit
question: "Why is the identifier limit 63 characters rather than a round number?"
options:
  - text: "A name is stored in a fixed 64 byte type and one byte is the terminator"
    correct: true
    explain: "The catalogues store a relation name as the name type, which pg_type reports as 64 bytes long. One of those bytes terminates the string, so 63 characters fit. The limit is the type, not a policy."
  - text: "The parser refuses longer tokens"
    why: "The parser accepts a longer name without complaint. What happens next is a truncation, and the reading shows the server reporting it as a notice."
  - text: "A longer name would not fit in a page"
    why: "A page is 8192 bytes and holds plenty of 63 character names. The limit comes from the fixed width of the name type, which exists so that catalogue tuples have a predictable shape."
  - text: "It is a configuration setting with a default of 63"
    why: "max_identifier_length is readable as a setting but it is not settable. It reports NAMEDATALEN minus one, which is compiled in."
```

```quiz
id: q-lr-too-long-a-name
question: "A migration creates a table whose name is 70 characters long. What happens?"
options:
  - text: "The table is created under the first 63 characters of the name, with a notice"
    correct: true
    explain: "The reading shows it: a notice naming the name it will use, then CREATE TABLE. Two names that differ only after the 63rd character become the same table, which is how generated schemas collide."
  - text: "The statement is refused with an error"
    why: "That is what MySQL does, with error 1059. This server truncates instead, which is why the mistake survives into production here and stops a script there."
  - text: "The name is stored whole and only displayed truncated"
    why: "The reading selects relname and its length from pg_class and gets 63. The stored name is the short one."
  - text: "The name is hashed into a 63 character form"
    why: "Nothing is hashed. The first 63 characters are kept, which is exactly why two long names can collide."
```

```quiz
id: q-lr-dropped-columns
question: "A table has 1600 columns. You drop one and try to add another. Why is the new column refused?"
options:
  - text: "A dropped column keeps its row in pg_attribute, so the table still has 1600 attributes"
    correct: true
    explain: "The reading counts 1600 attributes of which one is marked dropped, with the highest attribute number still 1600. Attribute numbers are addresses that stored tuples refer to, so they are never reused, and the only way back under the limit is a rewrite into a new table."
  - text: "The limit counts columns that have ever existed in the cluster"
    why: "The limit is per table. A different table in the same database can still have 1600 columns of its own."
  - text: "The drop is not committed until a vacuum runs"
    why: "The drop is committed immediately, which is why the attribute is marked dropped rather than present. A vacuum reclaims the space in the rows but never removes the catalogue entry."
  - text: "Adding a column after a drop needs a table rewrite, which is refused"
    why: "Adding a nullable column with no default does not rewrite the table at all. The refusal is about the attribute count."
```

```quiz
id: q-lr-row-limit
question: "An insert is refused with a maximum size of 8160. Where does 8160 come from?"
options:
  - text: "The page less its 24 byte header and one 4 byte line pointer, rounded up to eight"
    correct: true
    explain: "8192 minus 32 is 8160, and the 32 is the page header plus one line pointer aligned to eight. A tuple cannot span pages, so one tuple plus the pointer that addresses it has to fit in one page."
  - text: "A quarter of the page, which is the TOAST threshold"
    why: "That is 2032, the size a tuple is compressed and moved out of line to reach. 8160 is the hard ceiling that applies when the column storage is plain and nothing can be moved."
  - text: "The largest value a four byte length header can describe"
    why: "That is one gigabyte. The 8160 is about the page."
  - text: "A setting that can be raised for tables with wide rows"
    why: "There is no such setting. The only way to store more than 8160 bytes in a row is to let the server compress and move values out of line, which is what the default storage strategy does."
```

```quiz
id: q-lr-index-entry
question: "A 3200 byte value cannot be indexed by a btree. Why is the limit around 2704 bytes?"
options:
  - text: "A btree page has to hold at least three entries, so one entry cannot exceed a third of a page"
    correct: true
    explain: "The hint in the error says exactly that. A third of the usable page is 2722 and 2704 is that figure rounded down to leave room for the page's own bookkeeping. A tree whose pages held one key each could not be searched."
  - text: "An index entry carries the whole row, so it hits the row limit"
    why: "An index entry carries the key and a heap address, not the row. Its limit is a third of a page, which is tighter than the row limit of 8160."
  - text: "The value would have to be toasted and index entries cannot be toasted"
    why: "Index entries indeed cannot hold a pointer to a toasted value, but the number in the message is the page arithmetic. An incompressible 3200 byte value is refused at 3216 bytes, not at the TOAST threshold."
  - text: "pglz cannot compress a value that large"
    why: "pglz compresses values far larger than that. The reading uses md5 hashes precisely because they do not compress, so that the entry reaches the page limit."
```

```quiz
id: q-lr-what-a-row-costs
question: "A table of one boolean column holds a hundred thousand rows. What does one row cost on disk?"
options:
  - text: "36 bytes, of which one is the boolean"
    correct: true
    explain: "The file is 3629056 bytes for 100000 rows. The tuple is 25 bytes, the 24 byte header plus one byte of data, rounded up to 32, plus a four byte line pointer in the array at the front of the page."
  - text: "1 byte, because that is what a boolean takes"
    why: "The column takes one byte. The row costs 36, and the difference is the tuple header, the alignment and the line pointer."
  - text: "25 bytes, which is what pg_column_size reports for the row"
    why: "pg_column_size reports the tuple at 25 bytes and is right about the tuple. On disk it is rounded up to 32 and carries a four byte line pointer as well."
  - text: "32 bytes, the tuple rounded up to eight"
    why: "That is the tuple's own footprint. The line pointer that addresses it lives in the same page and costs four more bytes a row."
```

```quiz
id: q-lr-column-order
question: "Two tables hold the same three columns, one as an integer, a bigint and an integer, the other with the bigint first. Why is the first table larger?"
options:
  - text: "The bigint has to start on an eight byte boundary, so four bytes of padding are stored after the first integer"
    correct: true
    explain: "Every fixed width type has an alignment and a value starts at a multiple of it. The first table stores twenty bytes of data for sixteen bytes of columns. Over a hundred thousand rows that is 768 kB, eighteen percent of the table."
  - text: "The first table stores its columns in the order declared and the second sorts them"
    why: "Neither table sorts anything. Both store the columns in declaration order, which is exactly why the order matters."
  - text: "The first table has a null bitmap and the second does not"
    why: "Neither row has a null, so neither has a bitmap. The four bytes are alignment padding between two columns."
  - text: "The integers in the first table are stored as eight byte values"
    why: "An integer is four bytes in both tables, and pg_column_size of the three columns adds to sixteen in both. What differs is the gap between them."
```

```quiz
id: q-lr-null-cost
question: "In a table of ten integer columns, a row with one null is four bytes larger than a row with none. Why?"
options:
  - text: "The null bitmap needs two bytes, which rounds the tuple header up from 24 to 32"
    correct: true
    explain: "The null itself stores no data, saving four bytes. Ten bits of bitmap need two bytes, and the header is aligned, so it grows by eight. Eight minus four is the four bytes the row gained."
  - text: "A null is stored as a four byte marker in the data"
    why: "A null is not stored at all. What is stored is a bit in the bitmap, and the reading shows the data part of the row shrinking by four bytes."
  - text: "The row is padded to keep the following column aligned"
    why: "The columns after the null are unaffected. The growth is in the header, which has to make room for the bitmap."
  - text: "Nulls are stored in a separate page of the relation"
    why: "There is no such page. The only record of a null is a zero bit in the bitmap at the end of the tuple header."
```

```quiz
id: q-lr-other-engines
question: "Where do the other two engines keep the limits this lesson read?"
options:
  - text: "MySQL splits them between the server and the engine, and SQLite compiles them in and exposes them as rows"
    correct: true
    explain: "MySQL declares 4096 columns per table and InnoDB refuses at 1018, so the engine's number is the one that matters. SQLite reports every limit it was built with through pragma_compile_options, including 2000 columns and a billion bytes for one value."
  - text: "Both read them from a configuration file at startup"
    why: "None of the three do. The limits in all three come from compiled in constants and on disk formats, which is why they do not move between installations of the same version."
  - text: "Both expose them as settable variables"
    why: "MySQL exposes the page size and the row format as variables but not the column or key limits, and SQLite's are compile time constants. A limit you could raise at runtime would change the on disk format."
  - text: "MySQL has no per table column limit and SQLite has no identifier limit"
    why: "The second half is true: SQLite took a 203 character name whole. MySQL refuses the 1018th column with error 1117."
```
## What to remember

An identifier is 63 characters because the name type is 64 bytes with a terminator, and a longer one is truncated with a notice rather than refused.

A table may have 1600 columns, and a dropped column still counts, because attribute numbers are addresses that stored tuples refer to.

One row cannot exceed 8160 bytes, which is the page less its header and one line pointer, aligned up to eight. Compression and out of line storage are what let a row hold more than that.

One value cannot exceed a gigabyte, because a four byte length header spends two bits on flags.

One btree entry cannot exceed 2704 bytes, which is a third of a page, because a btree page has to hold at least three entries.

An index may have 32 columns and a function may have 100 arguments, both compiled in.

A row costs 24 bytes of tuple header, rounded up to a multiple of eight, plus a four byte line pointer in the page. A row of one boolean costs 36 bytes on disk.

Declare the widest fixed width columns first. The same three columns in the wrong order cost four bytes of padding a row, which was eighteen percent of a table in this lesson.

A null stores no data but may grow the header by eight bytes, because the bitmap is part of the aligned header.

MySQL declares 4096 columns and InnoDB refuses the 1018th, so the engine's limit is the real one. SQLite reports every limit it was compiled with as rows, and its per row overhead is a few bytes rather than 36.

## Practical tasks
```task
id: p-lr-limits
title: "The limits of a cluster of your own"
folder: /home/learner/lab/lr-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lr-t1
  cd /home/learner/lab/lr-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f identifiers.txt columns.txt rows.txt indexes.txt wide.sql wide2.sql idx.sql idx2.sql fn.sql initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5492 and write identifiers.txt with the port and the identifier limit and what one name value costs beside the length of the name type, then a table whose name is too long with what the server says about it and the name it kept, then a table whose name is exactly 63 characters with an index on it, and both of those names with their lengths.
  2. Write columns.txt with the size in bytes of the statement that makes a 1600 column table, the table itself, the catalogue count beside the attributes and the system columns, the refusal a 1601 column table gets, a dropped column followed by an added one with the refusal that gets, the attributes still recorded with how many are dropped and the highest number, and a table with no columns at all with what one of its rows costs and the size of its file.
  3. Write rows.txt with two five thousand character values and what each takes and the whole row and the characters in it and the bytes in the TOAST table, then both columns set to plain storage with the refusal the same insert then gets, the maximum the message names beside the page header and the line pointer and the two aligned to eight, the refusal a gigabyte value gets, and what a hundred thousand characters cost beside the varlena limit in bytes and in units and the length header with its flag bits.
  4. Write indexes.txt with an incompressible 3200 character value and whether it compressed, the refusal a btree index on it gets, the limit beside a third of a page, the refusal a 2700 character prefix gets and the 2692 character prefix that works with the index count, the refusal a 33 column index gets and the 32 column index that works with its column count, the refusal a 101 argument function gets, and the six hard numbers in one row.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the settings to pgd/postgresql.conf'
  - 'generate the wide statements with string_agg over generate_series into a file and run them with psql -f'
  - 'a value of repeated characters compresses, so glue md5 hashes together for the index readings'
  - 'redirect with >> file 2>&1 so that the notices and the errors land in the file in the order they happened'
solution: |
  cd /home/learner/lab/lr-t1
  W=/home/learner/lab/lr-t1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5492" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5492 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5492 -d postgres"
  $Q -tAc "select current_setting('port') as the_port, current_setting('max_identifier_length') as the_identifier_limit, pg_column_size('x'::name) as one_name_value_costs, typlen as the_name_type_is from pg_type where typname = 'name'" > identifiers.txt
  N=$(printf 'a%.0s' $(seq 1 61))
  $Q -c "create table lr1_$N (id int)" >> identifiers.txt 2>&1
  $Q -tAc "select relname, length(relname) as it_kept from pg_class where relname like 'lr1_aaa%'" >> identifiers.txt
  M=$(printf 'b%.0s' $(seq 1 59))
  $Q -c "create table lr1_$M (id int)" >> identifiers.txt 2>&1
  $Q -c "create index on lr1_$M (id)" >> identifiers.txt 2>&1
  $Q -tAc "select relname, length(relname) as the_length from pg_class where relname like 'lr1_bbb%' order by relkind" >> identifiers.txt
  $Q -tAc "select 'create table lr1_1600 (' || string_agg(format('c%s int', g), ', ') || ')' from generate_series(1, 1600) g" > wide.sql
  echo "the statement is $(wc -c < wide.sql) bytes long" > columns.txt
  $Q -f wide.sql >> columns.txt 2>&1
  $Q -tAc "select relnatts as the_catalogue_says, (select count(*) from pg_attribute where attrelid = 'lr1_1600'::regclass and attnum > 0) as the_attributes, (select count(*) from pg_attribute where attrelid = 'lr1_1600'::regclass and attnum < 0) as system_columns_as_well from pg_class where relname = 'lr1_1600'" >> columns.txt
  $Q -tAc "select 'create table lr1_1601 (' || string_agg(format('c%s int', g), ', ') || ')' from generate_series(1, 1601) g" > wide2.sql
  $Q -f wide2.sql >> columns.txt 2>&1
  $Q -c "alter table lr1_1600 drop column c1" >> columns.txt 2>&1
  $Q -c "alter table lr1_1600 add column c1601 int" >> columns.txt 2>&1
  $Q -tAc "select count(*) as attributes_still_recorded, count(*) filter (where attisdropped) as of_those_dropped, max(attnum) as the_highest_number from pg_attribute where attrelid = 'lr1_1600'::regclass and attnum > 0" >> columns.txt
  $Q -c "create table lr1_none ()" -c "insert into lr1_none default values" > /dev/null
  $Q -tAc "select pg_column_size(t.*) as a_row_with_no_columns, pg_relation_size('lr1_none') as the_file, 24 as the_tuple_header, 4 as one_line_pointer from lr1_none t" >> columns.txt
  $Q -c "create table lr1_big (a text, b text)" -c "insert into lr1_big values (repeat('x', 5000), repeat('y', 5000))" > /dev/null
  $Q -tAc "select pg_column_size(a) as the_first_value, pg_column_size(b) as the_second, pg_column_size(t.*) as the_row, length(a) + length(b) as characters_in_it, pg_relation_size((select reltoastrelid from pg_class where relname = 'lr1_big')) as bytes_in_the_toast_table from lr1_big t" > rows.txt
  $Q -c "alter table lr1_big alter column a set storage plain, alter column b set storage plain" >> rows.txt 2>&1
  $Q -c "insert into lr1_big values (repeat('x', 5000), repeat('y', 5000))" >> rows.txt 2>&1
  $Q -tAc "select 8192 - 32 as the_maximum_the_message_names, 24 as a_page_header, 4 as one_line_pointer, 32 as the_two_aligned_to_eight" >> rows.txt
  $Q -c "select length(repeat('x', 1073741824))" >> rows.txt 2>&1
  $Q -tAc "select pg_column_size(repeat('x', 100000)) as a_hundred_thousand_characters, (2^30)::bigint as the_varlena_limit, pg_size_pretty((2^30)::bigint) as in_units, 4 as the_length_header_is, 2 as flag_bits_of_it" >> rows.txt
  $Q -c "create table lr1_idx (t text)" -c "insert into lr1_idx select string_agg(md5(g::text), '') from generate_series(1, 100) g" > /dev/null
  $Q -tAc "select length(t) as characters, pg_column_size(t) as bytes_stored, pg_column_size(t) = length(t) + 4 as it_did_not_compress from lr1_idx" > indexes.txt
  $Q -c "create index on lr1_idx (t)" >> indexes.txt 2>&1
  $Q -tAc "select 2704 as the_limit, (8192 - 24) / 3 as a_third_of_a_page from lr1_idx" >> indexes.txt
  $Q -c "create index on lr1_idx (left(t, 2700))" >> indexes.txt 2>&1
  $Q -c "create index on lr1_idx (left(t, 2692))" >> indexes.txt 2>&1
  $Q -tAc "select count(*) as indexes_the_table_has from pg_index where indrelid = 'lr1_idx'::regclass" >> indexes.txt
  $Q -tAc "select 'create index lr1_33 on lr1_1600 (' || string_agg(format('c%s', g), ', ') || ')' from generate_series(2, 34) g" > idx.sql
  $Q -f idx.sql >> indexes.txt 2>&1
  $Q -tAc "select 'create index lr1_32 on lr1_1600 (' || string_agg(format('c%s', g), ', ') || ')' from generate_series(2, 33) g" > idx2.sql
  $Q -f idx2.sql >> indexes.txt 2>&1
  $Q -tAc "select indnatts as columns_the_index_has from pg_index where indexrelid = 'lr1_32'::regclass" >> indexes.txt
  $Q -tAc "select 'create function lr1_f(' || string_agg(format('a%s int', g), ', ') || ') returns int as \$q\$ select 1 \$q\$ language sql' from generate_series(1, 101) g" > fn.sql
  $Q -f fn.sql >> indexes.txt 2>&1
  $Q -tAc "select pg_size_pretty((4294967296::bigint * 8192)) as the_largest_table, pg_size_pretty((2^30)::bigint) as the_largest_value, 1600 as columns_a_table, 32 as columns_an_index, 100 as arguments_a_function, 63 as an_identifier" >> indexes.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> indexes.txt
  rm -rf pgd
checks:
  - name: "identifiers.txt has the truncation and the generated index name"
    run: cd /home/learner/lab/lr-t1 && test -s identifiers.txt && cat identifiers.txt
    expect: |
      5492|63|64|64
      NOTICE:  identifier "lr1_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" will be truncated to "lr1_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      CREATE TABLE
      lr1_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|63
      CREATE TABLE
      CREATE INDEX
      lr1_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb_id_idx|63
      lr1_bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb|63
  - name: "columns.txt has the 1600 column limit and the dropped column"
    run: cd /home/learner/lab/lr-t1 && test -s columns.txt && cat columns.txt
    expect: |
      the statement is 16516 bytes long
      CREATE TABLE
      1600|1600|6
      psql:wide2.sql:1: ERROR:  tables can have at most 1600 columns
      ALTER TABLE
      ERROR:  tables can have at most 1600 columns
      1600|1|1600
      24|8192|24|4
  - name: "rows.txt has the row that will not fit and the value limit"
    run: cd /home/learner/lab/lr-t1 && test -s rows.txt && cat rows.txt
    expect: |
      69|69|165|10000|0
      ALTER TABLE
      ERROR:  row is too big: size 10032, maximum size 8160
      8160|24|4|32
      ERROR:  requested length too large
      100004|1073741824|1024 MB|4|2
  - name: "indexes.txt has the index entry limit and the two compiled in limits"
    run: cd /home/learner/lab/lr-t1 && test -s indexes.txt && cat indexes.txt
    expect: |
      3200|3200|f
      ERROR:  index row size 3216 exceeds btree version 4 maximum 2704 for index "lr1_idx_t_idx"
      DETAIL:  Index row references tuple (0,1) in relation "lr1_idx".
      HINT:  Values larger than 1/3 of a buffer page cannot be indexed.
      Consider a function index of an MD5 hash of the value, or use full text indexing.
      2704|2722
      ERROR:  index row size 2712 exceeds btree version 4 maximum 2704 for index "lr1_idx_left_idx"
      DETAIL:  Index row references tuple (0,1) in relation "lr1_idx".
      HINT:  Values larger than 1/3 of a buffer page cannot be indexed.
      Consider a function index of an MD5 hash of the value, or use full text indexing.
      CREATE INDEX
      1
      psql:idx.sql:1: ERROR:  cannot use more than 32 columns in an index
      CREATE INDEX
      32
      psql:fn.sql:1: ERROR:  functions cannot have more than 100 arguments
      32 TB|1024 MB|1600|32|100|63
      the cluster is stopped
```

```task
id: p-lr-overhead
title: "What a row costs beyond its data"
folder: /home/learner/lab/lr-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lr-t2
  cd /home/learner/lab/lr-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f narrow.txt padding.txt nulls.txt summary.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5493 and write narrow.txt with the port and the page size, a table of one boolean column with fillfactor 100 and a hundred thousand rows reporting the row and the file and the pages and the bytes a row and the rows a page, the same for a table of one integer column with a boolean that the two files are the same size, the line pointers of page zero with the shortest tuple and the last offset and the bytes after it, and the arithmetic beside the cap in the source.
  2. Write padding.txt with one row of a table declared as an integer, a bigint and an integer reporting the whole row and the columns alone and the data part, the same for a table with the bigint first, and then a hundred thousand rows in each with both sizes and the difference in bytes and in units and as a percentage.
  3. Write nulls.txt with the count of the types you are about to read and how many are variable width, those types with their length and alignment and storage letters, a ten column table with one row holding a null and one holding none reporting the row and the bytes beyond the header, and the offset where the data starts beside the null bitmap and the tuple length for both rows.
  4. Write summary.txt with a boolean that the file is whole pages beside what the arithmetic predicts and what the file is, the breakdown of one narrow row as data bytes and tuple header and the tuple and the alignment and the line pointer and the total, and the six hard numbers in one row.
hints:
  - 'set fillfactor to 100 so that nothing on the page is held back for later updates'
  - 'pg_relation_size divided by the row count is what a row costs, while pg_column_size of the row is only the tuple'
  - 'create extension pageinspect and read heap_page_items of page zero for the line pointers and t_bits'
  - 'the first line of every file has to start at the left margin, so lead each one with a -tAc reading'
solution: |
  cd /home/learner/lab/lr-t2
  W=/home/learner/lab/lr-t2
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5493" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5493 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5493 -d postgres"
  $Q -tAc "select current_setting('port') as the_port, current_setting('block_size') as the_page_size" > narrow.txt
  $Q -c "create extension pageinspect" > /dev/null
  $Q -c "create table lr2_bool (a boolean) with (fillfactor = 100)" -c "insert into lr2_bool select true from generate_series(1, 100000)" > /dev/null
  $Q -c "select pg_column_size(t.*) as one_row, pg_relation_size('lr2_bool') as the_file, pg_relation_size('lr2_bool') / 8192 as pages, round(pg_relation_size('lr2_bool')::numeric / 100000, 1) as bytes_a_row, 100000 / (pg_relation_size('lr2_bool') / 8192) as rows_a_page from lr2_bool t limit 1" >> narrow.txt
  $Q -c "create table lr2_int (a int) with (fillfactor = 100)" -c "insert into lr2_int select g from generate_series(1, 100000) g" > /dev/null
  $Q -c "select pg_column_size(t.*) as one_row, pg_relation_size('lr2_int') as the_file, round(pg_relation_size('lr2_int')::numeric / 100000, 1) as bytes_a_row, pg_relation_size('lr2_int') = pg_relation_size('lr2_bool') as the_same_as_the_boolean from lr2_int t limit 1" >> narrow.txt
  $Q -c "select count(*) as line_pointers, min(lp_len) as the_shortest_tuple, max(lp_off) as the_last_offset, 8192 - max(lp_off) - min(lp_len) as bytes_after_it from heap_page_items(get_raw_page('lr2_bool', 0))" >> narrow.txt
  $Q -tAc "select (8192 - 24) / (4 + 32) as what_the_arithmetic_says, 291 as the_cap_in_the_source, (8192 - 24) / 291 as bytes_a_tuple_at_that_cap" >> narrow.txt
  $Q -c "create table lr2_pad1 (a int, b bigint, c int)" -c "create table lr2_pad2 (b bigint, a int, c int)" -c "insert into lr2_pad1 values (1, 2, 3)" -c "insert into lr2_pad2 values (2, 1, 3)" > /dev/null
  $Q -tAc "select pg_column_size(t.*) as the_whole_row, pg_column_size(a) + pg_column_size(b) + pg_column_size(c) as the_columns_alone, pg_column_size(t.*) - 24 as the_data_part from lr2_pad1 t" > padding.txt
  $Q -tAc "select pg_column_size(t.*) as the_whole_row, pg_column_size(a) + pg_column_size(b) + pg_column_size(c) as the_columns_alone, pg_column_size(t.*) - 24 as the_data_part from lr2_pad2 t" >> padding.txt
  $Q -c "insert into lr2_pad1 select g, g, g from generate_series(1, 100000) g" -c "insert into lr2_pad2 select g, g, g from generate_series(1, 100000) g" > /dev/null
  $Q -c "select pg_relation_size('lr2_pad1') as badly_ordered, pg_relation_size('lr2_pad2') as well_ordered, pg_relation_size('lr2_pad1') - pg_relation_size('lr2_pad2') as the_difference, pg_size_pretty((pg_relation_size('lr2_pad1') - pg_relation_size('lr2_pad2'))::bigint) as in_units, round(100.0 * (pg_relation_size('lr2_pad1') - pg_relation_size('lr2_pad2')) / pg_relation_size('lr2_pad2'), 1) as percent_wasted" >> padding.txt
  $Q -tAc "select count(*) as types_i_am_reading, count(*) filter (where typlen = -1) as of_those_variable_width from pg_type where typname in ('bool', 'int2', 'int4', 'int8', 'float8', 'numeric', 'text', 'uuid', 'timestamptz')" > nulls.txt
  $Q -c "select typname, typlen, typalign, typstorage from pg_type where typname in ('bool', 'int2', 'int4', 'int8', 'float8', 'numeric', 'text', 'uuid', 'timestamptz') order by typlen desc, typname" >> nulls.txt
  $Q -c "create table lr2_null (a int, b int, c int, d int, e int, f int, g int, h int, i int, j int)" -c "insert into lr2_null values (1,2,3,4,5,6,7,8,9,10)" -c "insert into lr2_null values (1,2,3,4,5,6,7,8,9,null)" > /dev/null
  $Q -c "select pg_column_size(t.*) as the_row, j is null as it_has_a_null, pg_column_size(t.*) - 24 as beyond_the_header from lr2_null t order by 2" >> nulls.txt
  $Q -tAc "select t_hoff as where_the_data_starts, t_bits as the_null_bitmap, lp_len as the_tuple_is from heap_page_items(get_raw_page('lr2_null', 0)) order by lp" >> nulls.txt
  $Q -tAc "select pg_relation_size('lr2_bool') = (pg_relation_size('lr2_bool') / 8192) * 8192 as the_file_is_whole_pages, 100000 * 36 as what_the_arithmetic_predicts, pg_relation_size('lr2_bool') as what_the_file_is" > summary.txt
  $Q -c "select 1 as data_bytes, 24 as tuple_header, 25 as the_tuple_is, 32 as aligned_to_eight, 4 as one_line_pointer, 36 as the_row_costs_on_disk" >> summary.txt
  $Q -c "select pg_size_pretty((4294967296::bigint * 8192)) as the_largest_table, pg_size_pretty((2^30)::bigint) as the_largest_value, 8160 as bytes_a_row, 2704 as bytes_an_index_entry, 1600 as columns_a_table, 63 as an_identifier" >> summary.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> summary.txt
  rm -rf pgd
checks:
  - name: "narrow.txt has what a narrow row costs and the page it sits in"
    run: cd /home/learner/lab/lr-t2 && test -s narrow.txt && cat narrow.txt
    expect: |
      5493|8192
       one_row | the_file | pages | bytes_a_row | rows_a_page 
      ---------+----------+-------+-------------+-------------
            25 |  3629056 |   443 |        36.3 |         225
      (1 row)

       one_row | the_file | bytes_a_row | the_same_as_the_boolean 
      ---------+----------+-------------+-------------------------
            28 |  3629056 |        36.3 | t
      (1 row)

       line_pointers | the_shortest_tuple | the_last_offset | bytes_after_it 
      ---------------+--------------------+-----------------+----------------
                 226 |                 25 |            8160 |              7
      (1 row)

      226|291|28
  - name: "padding.txt has both column orders and the difference"
    run: cd /home/learner/lab/lr-t2 && test -s padding.txt && cat padding.txt
    expect: |
      44|16|20
      40|16|16
       badly_ordered | well_ordered | the_difference | in_units | percent_wasted 
      ---------------+--------------+----------------+----------+----------------
             5218304 |      4431872 |         786432 | 768 kB   |           17.7
      (1 row)
  - name: "nulls.txt has the alignment letters and the null bitmap"
    run: cd /home/learner/lab/lr-t2 && test -s nulls.txt && cat nulls.txt
    expect: |
      9|2
         typname   | typlen | typalign | typstorage 
      -------------+--------+----------+------------
       uuid        |     16 | c        | p
       float8      |      8 | d        | p
       int8        |      8 | d        | p
       timestamptz |      8 | d        | p
       int4        |      4 | i        | p
       int2        |      2 | s        | p
       bool        |      1 | c        | p
       numeric     |     -1 | i        | m
       text        |     -1 | i        | x
      (9 rows)

       the_row | it_has_a_null | beyond_the_header 
      ---------+---------------+-------------------
            64 | f             |                40
            68 | t             |                44
      (2 rows)

      24||64
      32|1111111110000000|68
  - name: "summary.txt has the breakdown and the hard numbers"
    run: cd /home/learner/lab/lr-t2 && test -s summary.txt && cat summary.txt
    expect: |
      t|3600000|3629056
       data_bytes | tuple_header | the_tuple_is | aligned_to_eight | one_line_pointer | the_row_costs_on_disk 
      ------------+--------------+--------------+------------------+------------------+-----------------------
                1 |           24 |           25 |               32 |                4 |                    36
      (1 row)

       the_largest_table | the_largest_value | bytes_a_row | bytes_an_index_entry | columns_a_table | an_identifier 
      -------------------+-------------------+-------------+----------------------+-----------------+---------------
       32 TB             | 1024 MB           |        8160 |                 2704 |            1600 |            63
      (1 row)

      the cluster is stopped
```

```task
id: p-lr-engines
title: "The same limits in the other two engines"
folder: /home/learner/lab/lr-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lr-t3
  cd /home/learner/lab/lr-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f mysql_limits.txt mysql_rows.txt sqlite_limits.txt compare.txt lr3.db lr3b.db initdb.log lab.log
  mysql learner -e "drop table if exists lrt3_small, lrt3_key, lrt3_row, lrt3_1017, lrt3_1018, lrt3_4097, lrt3_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" > /dev/null 2>&1
goal: |
  1. Write mysql_limits.txt with the packet limit and the page size and the row format beside the identifier limit and the columns a table may declare, the refusal a 65 character table name gets, the 64 character name that works with its length, a table of 1017 columns with the count the catalogue reports, and the refusals a 1018 column table and a 4097 column table get.
  2. Write mysql_rows.txt with the refusal four maximum width varchar columns get, two columns that add to 65200 bytes beside the declared row limit and what a page allows, the refusal an index on a 1024 character column gets, the prefix index that works with the prefix it indexed and the key limit and that prefix in bytes, the refusals a 17 part index and a 65th index get, the 64 indexes that work, a thousand rows with the rows and the bytes a row and both lengths, the three hidden columns with their total and the record header, and the drop with a count proving none of your tables are left.
  3. Write sqlite_limits.txt with a table of 2000 columns and the count, the refusal a 2001 column table gets with the tables in the file, a table name of 203 characters and the length it took, every compile option whose name begins with MAX, the page count limit, and the terabytes a file could hold beside the length limit and the columns and the arguments.
  4. Write compare.txt with a SQLite database of a thousand single integer rows reporting its pages and page size and the size of the file, the payload and unused bytes and pages and the payload a row, an integrity check, then a cluster of your own on port 5494 whose ten thousand boolean rows report the port and the row and the file and the bytes a row, a row with no columns, and a three row table naming each engine with its limits and what a row costs beyond its data.
hints:
  - 'every mysql call needs the database named, as in mysql learner -e, and -N drops the column headings'
  - 'build the wide column lists with seq and awk rather than typing them'
  - 'a sqlite3 call that mixes SQL with a shell dot command should run under stdbuf -oL so the order matches a terminal'
  - 'the comparison table is a values list with three column aliases, read with psql -c'
solution: |
  cd /home/learner/lab/lr-t3
  mysql learner -N -e "select @@max_allowed_packet as the_packet_limit, @@innodb_page_size as the_page_size, @@innodb_default_row_format as the_row_format, 64 as an_identifier, 4096 as columns_a_table_may_declare" > mysql_limits.txt
  N=$(printf 'a%.0s' $(seq 1 60))
  mysql learner -e "create table lrt3_$N (id int)" >> mysql_limits.txt 2>&1
  M=$(printf 'a%.0s' $(seq 1 59))
  mysql learner -e "create table lrt3_$M (id int)" >> mysql_limits.txt 2>&1
  mysql learner -N -e "select table_name, length(table_name) as it_took from information_schema.tables where table_schema = 'learner' and table_name like 'lrt3_a%'" >> mysql_limits.txt
  C=$(seq 1 1017 | awk '{printf "%sc%s int", (NR>1?",":""), $1}')
  mysql learner -e "create table lrt3_1017 ($C)" >> mysql_limits.txt 2>&1
  mysql learner -N -e "select count(*) as columns_it_has from information_schema.columns where table_schema = 'learner' and table_name = 'lrt3_1017'" >> mysql_limits.txt
  C=$(seq 1 1018 | awk '{printf "%sc%s int", (NR>1?",":""), $1}')
  mysql learner -e "create table lrt3_1018 ($C)" >> mysql_limits.txt 2>&1
  C=$(seq 1 4097 | awk '{printf "%sc%s int", (NR>1?",":""), $1}')
  mysql learner -e "create table lrt3_4097 ($C)" >> mysql_limits.txt 2>&1
  mysql learner -e "create table lrt3_row (a varchar(16383), b varchar(16383), c varchar(16383), d varchar(16383))" > mysql_rows.txt 2>&1
  mysql learner -e "create table lrt3_row (a varchar(16000), b varchar(300))" >> mysql_rows.txt 2>&1
  mysql learner -N -e "select 16000 * 4 + 300 * 4 as bytes_those_two_can_hold, 65535 as the_declared_row_limit, 8126 as what_a_page_allows" >> mysql_rows.txt
  mysql learner -e "create table lrt3_key (t varchar(1024))" >> mysql_rows.txt 2>&1
  mysql learner -e "create index lrt3_key_t on lrt3_key (t)" >> mysql_rows.txt 2>&1
  mysql learner -e "create index lrt3_key_p on lrt3_key (t(768))" >> mysql_rows.txt 2>&1
  mysql learner -N -e "select index_name, sub_part as the_prefix_it_indexed, 3072 as the_key_limit, 768 * 4 as that_prefix_in_bytes from information_schema.statistics where table_schema = 'learner' and table_name = 'lrt3_key'" >> mysql_rows.txt
  K=$(seq 1 17 | awk '{printf "%sc%s", (NR>1?",":""), $1}')
  mysql learner -e "create index lrt3_many on lrt3_1017 ($K)" >> mysql_rows.txt 2>&1
  A=$(seq 1 65 | awk '{printf "%sadd index li%s (c%s)", (NR>1?",":""), $1, $1}')
  mysql learner -e "alter table lrt3_1017 $A" >> mysql_rows.txt 2>&1
  A=$(seq 1 64 | awk '{printf "%sadd index li%s (c%s)", (NR>1?",":""), $1, $1}')
  mysql learner -e "alter table lrt3_1017 $A" >> mysql_rows.txt 2>&1
  mysql learner -N -e "select count(distinct index_name) as indexes_it_took, 64 as the_limit from information_schema.statistics where table_schema = 'learner' and table_name = 'lrt3_1017'" >> mysql_rows.txt
  mysql learner -e "create table lrt3_small (a int)" > /dev/null
  mysql learner -e "insert into lrt3_small select 1 from information_schema.columns limit 1000" > /dev/null
  mysql learner -e "analyze table lrt3_small" > /dev/null
  mysql learner -N -e "select table_rows, avg_row_length as bytes_a_row, data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'lrt3_small'" >> mysql_rows.txt
  mysql learner -N -e "select 6 as a_hidden_row_id, 6 as a_transaction_id, 7 as a_rollback_pointer, 19 as the_three_together, 5 as the_record_header" >> mysql_rows.txt
  mysql learner -e "drop table lrt3_small, lrt3_key, lrt3_row, lrt3_1017, lrt3_$M" > /dev/null
  mysql learner -N -e "select count(*) as tables_of_mine_left from information_schema.tables where table_schema = 'learner' and table_name like 'lrt3%'" >> mysql_rows.txt
  C=$(seq 1 2000 | awk '{printf "%sc%s", (NR>1?",":""), $1}')
  sqlite3 lr3.db "create table lr3_2000 ($C)" > sqlite_limits.txt 2>&1
  sqlite3 lr3.db "select count(*) as columns_it_has from pragma_table_info('lr3_2000')" >> sqlite_limits.txt
  C=$(seq 1 2001 | awk '{printf "%sc%s", (NR>1?",":""), $1}')
  sqlite3 lr3.db "create table lr3_2001 ($C)" >> sqlite_limits.txt 2>&1
  sqlite3 lr3.db "select count(*) as tables_in_the_file from sqlite_master where type = 'table'" >> sqlite_limits.txt
  N=$(printf 'a%.0s' $(seq 1 200))
  sqlite3 lr3.db "create table lr3_$N (id integer)" >> sqlite_limits.txt 2>&1
  sqlite3 lr3.db "select length(name) as the_name_it_took from sqlite_master where name like 'lr3_aa%'" >> sqlite_limits.txt
  sqlite3 lr3.db "select * from pragma_compile_options where compile_options like 'MAX%'" >> sqlite_limits.txt
  sqlite3 lr3.db "pragma max_page_count" >> sqlite_limits.txt
  sqlite3 lr3.db "select round(4294967294 * 4096.0 / 1024 / 1024 / 1024 / 1024, 1) as terabytes_a_file_could_hold, 1000000000 as the_length_limit, 2000 as columns_a_table, 127 as arguments_a_function" >> sqlite_limits.txt
  stdbuf -oL sqlite3 lr3b.db "create table lr3_one (a integer)" "insert into lr3_one select value from generate_series(1,1000)" "select (select page_count from pragma_page_count) as pages, (select page_size from pragma_page_size) as page_size" ".shell stat -c '%s %n' lr3b.db" > compare.txt 2>&1
  sqlite3 lr3b.db "select sum(payload) as payload_bytes, sum(unused) as unused_bytes, count(*) as pages, round(sum(payload) * 1.0 / 1000, 2) as payload_a_row from dbstat where name = 'lr3_one'" >> compare.txt
  sqlite3 lr3b.db "pragma integrity_check" >> compare.txt
  W=/home/learner/lab/lr-t3
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5494" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5494 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5494 -d postgres"
  $Q -c "create table lr3_bool (a boolean) with (fillfactor = 100)" -c "insert into lr3_bool select true from generate_series(1, 10000)" > /dev/null
  $Q -tAc "select current_setting('port') as the_port, pg_column_size(t.*) as one_row, pg_relation_size('lr3_bool') as the_file, round(pg_relation_size('lr3_bool')::numeric / 10000, 1) as bytes_a_row from lr3_bool t limit 1" >> compare.txt
  $Q -c "create table lr3_none ()" -c "insert into lr3_none default values" > /dev/null
  $Q -tAc "select pg_column_size(t.*) as a_row_with_no_columns from lr3_none t" >> compare.txt
  $Q -c "select * from (values ('this server', '1600 columns, 8160 bytes a row, 2704 bytes an index entry', '24 byte header plus a 4 byte line pointer'), ('MySQL', '1017 columns in InnoDB, 65535 declared bytes a row, 3072 bytes a key', '19 bytes of hidden columns plus a 5 byte record header'), ('SQLite', '2000 columns, a billion bytes one value, no identifier limit', 'a two byte cell header and two varints')) v(the_engine, the_limits, what_a_row_costs_beyond_its_data)" >> compare.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> compare.txt
  rm -rf pgd
  rm -f lr3.db lr3b.db
checks:
  - name: "mysql_limits.txt has the identifier and column refusals"
    run: cd /home/learner/lab/lr-t3 && test -s mysql_limits.txt && cat mysql_limits.txt
    expect: |
      67108864	16384	dynamic	64	4096
      ERROR 1059 (42000) at line 1: Identifier name 'lrt3_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' is too long
      lrt3_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa	64
      1017
      ERROR 1117 (HY000) at line 1: Too many columns
      ERROR 1117 (HY000) at line 1: Too many columns
  - name: "mysql_rows.txt has the row and key limits and the per row overhead"
    run: cd /home/learner/lab/lr-t3 && test -s mysql_rows.txt && cat mysql_rows.txt
    expect: |
      ERROR 1118 (42000) at line 1: Row size too large. The maximum row size for the used table type, not counting BLOBs, is 65535. This includes storage overhead, check the manual. You have to change some columns to TEXT or BLOBs
      65200	65535	8126
      ERROR 1071 (42000) at line 1: Specified key was too long; max key length is 3072 bytes
      lrt3_key_p	768	3072	3072
      ERROR 1070 (42000) at line 1: Too many key parts specified; max 16 parts allowed
      ERROR 1069 (42000) at line 1: Too many keys specified; max 64 keys allowed
      64	64
      1000	65	65536	0
      6	6	7	19	5
      0
  - name: "sqlite_limits.txt has the compile options and the column limit"
    run: cd /home/learner/lab/lr-t3 && test -s sqlite_limits.txt && cat sqlite_limits.txt
    expect: |
      2000
      Error: in prepare, too many columns on lr3_2001
      1
      204
      MAX_ATTACHED=10
      MAX_COLUMN=2000
      MAX_COMPOUND_SELECT=500
      MAX_DEFAULT_PAGE_SIZE=32768
      MAX_EXPR_DEPTH=1000
      MAX_FUNCTION_ARG=127
      MAX_LENGTH=1000000000
      MAX_LIKE_PATTERN_LENGTH=50000
      MAX_MMAP_SIZE=0x7fff0000
      MAX_PAGE_COUNT=0xfffffffe
      MAX_PAGE_SIZE=65536
      MAX_SCHEMA_RETRY=25
      MAX_SQL_LENGTH=1000000000
      MAX_TRIGGER_DEPTH=1000
      MAX_VARIABLE_NUMBER=250000
      MAX_VDBE_OP=250000000
      MAX_WORKER_THREADS=8
      4294967294
      16.0|1000000000|2000|127
  - name: "compare.txt has the per row cost in two engines and the comparison"
    run: cd /home/learner/lab/lr-t3 && test -s compare.txt && cat compare.txt
    expect: |
      5|4096
      20480 lr3b.db
      3872|7587|4|3.87
      ok
      5494|25|368640|36.9
      24
       the_engine  |                              the_limits                              |            what_a_row_costs_beyond_its_data            
      -------------+----------------------------------------------------------------------+--------------------------------------------------------
       this server | 1600 columns, 8160 bytes a row, 2704 bytes an index entry            | 24 byte header plus a 4 byte line pointer
       MySQL       | 1017 columns in InnoDB, 65535 declared bytes a row, 3072 bytes a key | 19 bytes of hidden columns plus a 5 byte record header
       SQLite      | 2000 columns, a billion bytes one value, no identifier limit         | a two byte cell header and two varints
      (3 rows)

      the cluster is stopped
```
