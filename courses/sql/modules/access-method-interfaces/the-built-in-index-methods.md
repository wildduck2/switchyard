---
id: the-built-in-index-methods
title: "The built-in index methods"
objective: "Compare the internal structure of B-tree, hash, GiST, SP-GiST, GIN and BRIN as the manual describes them."
objectives:
  - "Read a real page of each method with the page inspection extension."
  - "Say what a B-tree metapage, a hash bucket, a GIN entry tree and a BRIN summary each hold."
  - "Explain why BRIN is worth having on one column and useless on another."
  - "Compare index structure in the other two engines with these six."
---
The previous lesson read the interface. This one opens the six implementations and looks at their pages.

That is possible because the server ships a module for exactly this. `pageinspect` turns a raw page into rows, with a set of functions per method, and what it reports is the structure itself: the level of a B-tree, the bucket of a hash index, the bounding boxes of a GiST page, the value range a BRIN page summarizes. Nothing in this lesson is a diagram or a description from the manual; every claim is a page read out of a real index.

Six methods and one honest gap: `pageinspect` has functions for five of the six and none for SP-GiST, so that one is read from the outside, through its operator classes, its size and the plans it wins.

## The lab

A cluster of its own, with one table of fifty thousand rows carrying an integer with a thousand distinct values, an array column, a point column, and a primary key.

```console runnable
$ cd /home/learner/lab && rm -rf bix && mkdir -p bix && cd bix && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5609" "unix_socket_directories = '/home/learner/lab/bix'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/bix -p 5609 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select current_setting('port') as the_port, version() like 'PostgreSQL 18%' as eighteen"
5609|t
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "create extension pageinspect"
CREATE EXTENSION
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select case when proname like 'bt%' then 'btree' when proname like 'hash%' then 'hash' when proname like 'gist%' then 'gist' when proname like 'gin%' then 'gin' when proname like 'brin%' then 'brin' when proname like 'heap%' or proname like 'tuple%' then 'heap' else 'generic' end as method, count(*) as functions from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'pageinspect' group by 1 order by 1"
 method  | functions 
---------+-----------
 brin    |         4
 btree   |         5
 generic |         5
 gin     |         3
 gist    |         3
 hash    |         5
 heap    |         6
(7 rows)
```

Thirty one functions in seven groups. The method groups are what this lesson uses; the heap ones belong to [[physical-storage]] and the generic ones are the raw page reader, the page header and the checksum.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -q -c "create table t (id int primary key, v int, tags int[], p point)" -c "insert into t select i, i % 1000, array[i % 7, i % 11], point(i % 300, i / 300) from generate_series(1, 50000) as i" -c "analyze t"
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select count(*) as rows_in_t, pg_relation_size('t') / 8192 as heap_pages from t"
50000|516
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -q -c "create index t_v_btree on t using btree (v)" -c "create index t_v_hash on t using hash (v)" -c "create index t_v_brin on t using brin (v)" -c "create index t_id_brin on t using brin (id)" -c "create index t_tags_gin on t using gin (tags)" -c "create index t_p_gist on t using gist (p)" -c "create index t_p_spgist on t using spgist (p)"
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select c.relname, a.amname, pg_relation_size(c.oid) / 8192 as pages from pg_class c join pg_am a on a.oid = c.relam where c.relname like 't\\_%' order by a.amname, c.relname"
  relname   | amname | pages 
------------+--------+-------
 t_id_brin  | brin   |     3
 t_v_brin   | brin   |     3
 t_pkey     | btree  |   139
 t_v_btree  | btree  |    46
 t_tags_gin | gin    |    27
 t_p_gist   | gist   |   396
 t_v_hash   | hash   |   262
 t_p_spgist | spgist |   303
(8 rows)
```

Eight indexes over four columns, and the sizes already say something: the same fifty thousand integers are 46 pages as a B-tree, 262 as a hash index and 3 as BRIN, while the point column is 396 pages as GiST and 303 as SP-GiST. The last section of the lesson comes back to that table; the sections between it open each one.

## The B-tree: a metapage, a root, and a chain of leaves

A B-tree has a page zero that is not part of the tree at all. It is the metapage, and it says where the tree starts.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select magic, version, root, level, fastroot, fastlevel, allequalimage from bt_metap('t_v_btree')"
 magic  | version | root | level | fastroot | fastlevel | allequalimage 
--------+---------+------+-------+----------+-----------+---------------
 340322 |       4 |    3 |     1 |        3 |         1 | t
(1 row)
```

The magic number and the version identify the layout, and version 4 is what this server writes. `root` is the block number of the root page and `level` is its height above the leaves, so this tree is two levels: a root and a row of leaves. `fastroot` and `fastlevel` are the same thing with wholly empty upper levels skipped, which matters after a lot of deletions. `allequalimage` says every column's operator class promises that equal values are interchangeable, which is what permits deduplication, and the leaf page below shows what that buys.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select type, live_items, dead_items, avg_item_size, page_size, free_size, btpo_prev, btpo_next, btpo_level from bt_page_stats('t_v_btree', 3)"
 type | live_items | dead_items | avg_item_size | page_size | free_size | btpo_prev | btpo_next | btpo_level 
------+------------+------------+---------------+-----------+-----------+-----------+-----------+------------
 r    |         44 |          0 |            15 |      8192 |      7276 |         0 |         0 |          1
(1 row)
```

The root is page 3, and its type is `r`. Forty four items on it, averaging 15 bytes, which is one entry per leaf page plus a little: the root holds a key and a downlink per child. `btpo_level` is 1 again, agreeing with the metapage.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select type, live_items, dead_items, avg_item_size, free_size, btpo_prev, btpo_next, btpo_level from bt_page_stats('t_v_btree', 1)"
 type | live_items | dead_items | avg_item_size | free_size | btpo_prev | btpo_next | btpo_level 
------+------------+------------+---------------+-----------+-----------+-----------+------------
 l    |         24 |          0 |           307 |       676 |         0 |         2 |          0
(1 row)
```

A leaf page is type `l` with a level of 0, and the two numbers that make a B-tree a B-tree are `btpo_prev` and `btpo_next`: every leaf points at its neighbours, which is what lets a scan walk the whole index in order without ever going back up to the root, and what lets it walk backwards. The average item on this leaf is 307 bytes, which is very large for a four-byte integer key, and the next reading explains why.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select itemoffset, ctid, itemlen, nulls, vars, data from bt_page_items('t_v_btree', 1) order by itemoffset limit 5"
 itemoffset |   ctid    | itemlen | nulls | vars |          data           
------------+-----------+---------+-------+------+-------------------------
          1 | (16,1)    |      16 | f     | f    | 17 00 00 00 00 00 00 00
          2 | (16,8242) |     320 | f     | f    | 00 00 00 00 00 00 00 00
          3 | (16,8242) |     320 | f     | f    | 01 00 00 00 00 00 00 00
          4 | (16,8242) |     320 | f     | f    | 02 00 00 00 00 00 00 00
          5 | (16,8242) |     320 | f     | f    | 03 00 00 00 00 00 00 00
(5 rows)
```

Two kinds of item on one page. The first is an ordinary index tuple: one key, 16 bytes, pointing at a heap row. The rest are 320 bytes each, with a line pointer of 8242 in the `ctid` column, which is not a row address at all but a flag saying this is a posting list: one key with a list of all the heap addresses that carry it. That is deduplication, and it is why fifty thousand rows with a thousand distinct values fit in 46 pages. It is also why `allequalimage` had to be true: a posting list only works if the server may treat equal keys as the same key.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select itemoffset, ctid, itemlen, data from bt_page_items('t_v_btree', 3) order by itemoffset limit 3"
 itemoffset | ctid  | itemlen |          data           
------------+-------+---------+-------------------------
          1 | (1,0) |       8 | 
          2 | (2,1) |      16 | 17 00 00 00 00 00 00 00
          3 | (4,1) |      16 | 2e 00 00 00 00 00 00 00
(3 rows)
```

The root looks different again. Its first item has a length of 8 and no data: that is the leftmost downlink, which needs no key because everything is to the right of nothing. Every other item is a key and a downlink.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select blkno, type, live_items, btpo_level from bt_multi_page_stats('t_v_btree', 1, 4) order by blkno"
1|l|24|0
2|l|24|0
3|r|44|1
4|l|24|0
```

Four pages in order, and the shape of the file is visible: pages 1, 2 and 4 are leaves and page 3 is the root. The root is not page 0 and not page 1; it is wherever it happened to be allocated when the tree grew a level.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -q -c "create table small (id int)" -c "insert into small select i from generate_series(1, 5) as i" -c "create index small_id on small using btree (id)"
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select level, root, (select pg_relation_size('small_id') / 8192) as pages from bt_metap('small_id')"
0|1|2
```

A five-row table has a one-level tree: the root is page 1 and it is also the only leaf, with level 0. The file is two pages, the metapage and that one. A B-tree starts flat and grows a level when a page split has nowhere to go.

## The hash index: buckets, overflow pages and a bitmap

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select version, ntuples, ffactor, bsize, bmsize, maxbucket, highmask, lowmask, ovflpoint, firstfree, nmaps from hash_metapage_info(get_raw_page('t_v_hash', 0))"
 version | ntuples | ffactor | bsize | bmsize | maxbucket | highmask | lowmask | ovflpoint | firstfree | nmaps 
---------+---------+---------+-------+--------+-----------+----------+---------+-----------+-----------+-------
       4 |   50000 |     307 |  8152 |   4096 |       255 |      511 |     255 |         8 |         5 |     1
(1 row)
```

A hash index has a metapage too, and its contents are the whole design. `ntuples` is every entry in the index. `ffactor` is how many entries the method aims to keep per bucket page. `maxbucket` is the highest bucket number in use, so there are 256 buckets. `highmask` and `lowmask` are the two masks that turn a hash value into a bucket number, and having two is what makes the growth incremental: when the index doubles, only the buckets above the old mask have to be split. `ovflpoint` and `firstfree` track the overflow pages, and `nmaps` how many bitmap pages are in use.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select blkno, hash_page_type(get_raw_page('t_v_hash', blkno)) as page_type from generate_series(0, 4) as blkno"
0|metapage
1|bucket
2|bucket
3|bucket
4|bucket
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select hash_page_type(get_raw_page('t_v_hash', blkno)) as page_type, count(*) as pages from generate_series(0, (pg_relation_size('t_v_hash') / 8192 - 1)::int) as blkno group by 1 order by 2 desc, 1"
bucket|256
overflow|4
bitmap|1
metapage|1
```

Four page types in one file. Page 0 is the metapage, then 256 bucket pages, 4 overflow pages for the buckets that did not fit, and one bitmap page that records which overflow pages are free. There is no tree and no ordering: a bucket is found by arithmetic on the hash, which is why a hash index answers equality in one page read and cannot answer anything else at all.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select live_items, dead_items, page_size, free_size, hasho_prevblkno, hasho_nextblkno, hasho_bucket, hasho_flag, hasho_page_id from hash_page_stats(get_raw_page('t_v_hash', 1))"
 live_items | dead_items | page_size | free_size | hasho_prevblkno | hasho_nextblkno | hasho_bucket | hasho_flag | hasho_page_id 
------------+------------+-----------+-----------+-----------------+-----------------+--------------+------------+---------------
        250 |          0 |      8192 |      3148 |             255 |      4294967295 |            0 |          2 |         65408
(1 row)
```

A bucket page carries 250 items, close to the fill factor of 307 the metapage named. `hasho_prevblkno` on the first bucket page holds 255, which is the method storing the bucket count rather than a real previous page, and `hasho_nextblkno` is the end-of-chain marker because this bucket needed no overflow page. `hasho_bucket` is which bucket this page belongs to and `hasho_page_id` is the constant that marks a page as a hash page.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select itemoffset, ctid, data from hash_page_items(get_raw_page('t_v_hash', 1)) order by itemoffset limit 3"
 itemoffset |   ctid   |    data    
------------+----------+------------
          1 | (507,72) | 1053474816
          2 | (497,42) | 1053474816
          3 | (487,12) | 1053474816
(3 rows)
```

The items are the point of the method: what is stored is the hash of the value, not the value. Three entries with the same hash sit together, and the index has no way to produce the integer they came from, which is why the previous lesson's census said a hash index is not returnable.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select * from hash_bitmap_info('t_v_hash', (select min(blkno) from generate_series(1, (pg_relation_size('t_v_hash') / 8192 - 1)::int) as blkno where hash_page_type(get_raw_page('t_v_hash', blkno)) = 'overflow'))"
 bitmapblkno | bitmapbit | bitstatus 
-------------+-----------+-----------
         257 |         1 | t
(1 row)
```

The bitmap is one bit per overflow page, and the first one is in use.

## GIN: an entry tree over a posting tree

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select version, pending_head, pending_tail, n_total_pages, n_entry_pages, n_data_pages, n_entries from gin_metapage_info(get_raw_page('t_tags_gin', 0))"
 version | pending_head | pending_tail | n_total_pages | n_entry_pages | n_data_pages | n_entries 
---------+--------------+--------------+---------------+---------------+--------------+-----------
       2 |   4294967295 |   4294967295 |            27 |             1 |           25 |        11
(1 row)
```

GIN is two structures in one file. The entry tree holds the distinct elements, which is the `n_entries` column: eleven, because the array column holds `i % 7` and `i % 11` and there are exactly eleven distinct values between them. For each element there is a posting list of the rows that contain it, and when a list is long it becomes a posting tree of its own, which is `n_data_pages`: 25 of the 27 pages in this index are posting data, and one is the entry tree.

`pending_head` and `pending_tail` are the fast-update list: with `fastupdate` on, inserts go to a temporary unordered list first and are merged into the tree later, which makes inserts cheap and the first query after them expensive. Both are the end-of-list marker here, so the pending list is empty.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select blkno, (gin_page_opaque_info(get_raw_page('t_tags_gin', blkno))).flags as flags from generate_series(0, 3) as blkno"
0|{meta}
1|{leaf}
2|{data}
3|{data,leaf,compressed}
```

The flags say which part of the structure each page belongs to: the metapage, the entry tree's leaf, and then data pages, with the compressed flag on the posting data.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select first_tid, nbytes from gin_leafpage_items(get_raw_page('t_tags_gin', 3)) limit 3"
 first_tid | nbytes 
-----------+--------
 (353,35)  |    248
 (364,46)  |    248
 (375,57)  |    248
(3 rows)
```

A posting data page holds segments, each with the first row address it covers and its size in bytes. This is what makes GIN small for repeated elements: the element is stored once and the rows that contain it are a compressed list of addresses.

## BRIN: a summary per range of pages

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select magic, version, pagesperrange, lastrevmappage from brin_metapage_info(get_raw_page('t_v_brin', 0))"
   magic    | version | pagesperrange | lastrevmappage 
------------+---------+---------------+----------------
 0xA8109CFA |       1 |           128 |              1
(1 row)
```

BRIN's metapage names the thing that defines the method: `pagesperrange`, 128 by default. The index stores one summary per 128 heap pages, which is why a 516-page table needs three index pages. `lastrevmappage` points at the range map, which is how a block number is turned into the summary that covers it.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select blkno, brin_page_type(get_raw_page('t_v_brin', blkno)) as page_type from generate_series(0, 2) as blkno"
0|meta
1|revmap
2|regular
```

Three page types: the metapage, the range map, and the regular pages holding the summaries.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select itemoffset, blknum, attnum, allnulls, hasnulls, placeholder, value from brin_page_items(get_raw_page('t_v_brin', 2), 't_v_brin') order by blknum limit 4"
 itemoffset | blknum | attnum | allnulls | hasnulls | placeholder |   value    
------------+--------+--------+----------+----------+-------------+------------
          1 |      0 |      1 | f        | f        | f           | {0 .. 999}
          2 |    128 |      1 | f        | f        | f           | {0 .. 999}
          3 |    256 |      1 | f        | f        | f           | {0 .. 999}
          4 |    384 |      1 | f        | f        | f           | {0 .. 999}
(4 rows)
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select count(*) as summarized_ranges from brin_page_items(get_raw_page('t_v_brin', 2), 't_v_brin')"
5
```

Five summaries, one per range of 128 pages, and every one of them says the same thing: this range contains values somewhere between 0 and 999. That is not a bug, it is what BRIN does with a column whose values cycle. The integer column is `i % 1000`, so every range of 128 pages contains all thousand values, and a query for one value cannot skip a single range. This index is useless for that column and it is three pages, so it costs almost nothing to have been wrong.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select itemoffset, blknum, value from brin_page_items(get_raw_page('t_id_brin', 2), 't_id_brin') order by blknum limit 4"
 itemoffset | blknum |      value       
------------+--------+------------------
          1 |      0 | {1 .. 12416}
          2 |    128 | {12417 .. 24832}
          3 |    256 | {24833 .. 37248}
          4 |    384 | {37249 .. 49664}
(4 rows)
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select count(*) as ranges_on_the_correlated_column from brin_page_items(get_raw_page('t_id_brin', 2), 't_id_brin')"
5
```

The same method on the primary key column, which increases with physical position, gives summaries that are worth having: the first range holds 1 to 12416, the second 12417 to 24832, and so on. A query for one value has to read one range and can skip the other four. That is the whole of BRIN in two readings: the method is only as good as the correlation between the column and the physical order of the table, and the correlation is the statistic the planner reads in [[explain-and-the-planner]].

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tc "explain (costs off) select count(*) from t where id between 20000 and 20100" | grep -vE "^$" | sed -E "s/^ //"
Aggregate
  ->  Index Only Scan using t_pkey on t
        Index Cond: ((id >= 20000) AND (id <= 20100))
```

The plan for a narrow range on that column is still an index-only scan on the primary key, because a B-tree on the same column is cheaper than a BRIN scan plus a recheck. BRIN earns its place where a B-tree would be too large to keep: a table of hundreds of millions of rows, append-ordered, where three pages of summary replace gigabytes of tree.

## GiST: a tree of bounding boxes

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select (gist_page_opaque_info(get_raw_page('t_p_gist', 0))).rightlink as rightlink, (gist_page_opaque_info(get_raw_page('t_p_gist', 0))).flags as flags"
 rightlink  | flags 
------------+-------
 4294967295 | {}
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select itemoffset, ctid, itemlen, dead, keys from gist_page_items(get_raw_page('t_p_gist', 0), 't_p_gist') order by itemoffset limit 4"
 itemoffset |    ctid     | itemlen | dead |            keys            
------------+-------------+---------+------+----------------------------
          1 | (393,65535) |      40 | f    | (p)=("(127,166),(0,0)")
          2 | (394,65535) |      40 | f    | (p)=("(299,63),(115,0)")
          3 | (395,65535) |      40 | f    | (p)=("(299,166),(115,64)")
(3 rows)
```

GiST is a tree whose keys are not values but summaries of values, and for a point column the summary is a box. The root here has three items, each 40 bytes, each a box and a downlink: the first child covers everything from the origin to (127,166), the second a band to the right of it, the third the rest. The line pointer in the `ctid` column is 65535, which marks a downlink rather than a heap address, exactly as a posting list in a B-tree is marked.

That structure is what makes GiST general. The method does not know what a point is; it asks the operator class for a key that contains two keys, for whether a key might contain a match, and for how to split a page of keys into two. Any type with those three answers can be indexed by it, which is why GiST backs geometry, ranges, full text and exclusion constraints.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select count(*) as spgist_functions from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'pageinspect' and p.proname like 'sp%'"
0
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select amname, opcname, opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.opcintype = 'point'::regtype order by amname, opcname"
gist|point_ops|t
spgist|kd_point_ops|f
spgist|quad_point_ops|t
```

SP-GiST is the one method `pageinspect` cannot open, so it is read from outside. For a point column it offers two operator classes, a quad tree and a k-d tree, with the quad tree as the default. Space-partitioned means the opposite of GiST's overlapping boxes: the space is divided into disjoint regions, so a search descends one branch instead of several.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tc "explain (costs off) select count(*) from t where p <@ box '((0,0),(10,10))'" | grep -vE "^$" | sed -E "s/^ //"
Aggregate
  ->  Bitmap Heap Scan on t
        Recheck Cond: (p <@ '(10,10),(0,0)'::box)
        ->  Bitmap Index Scan on t_p_spgist
              Index Cond: (p <@ '(10,10),(0,0)'::box)
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tA -c "set enable_bitmapscan = off" -c "explain (costs off) select count(*) from t where p <@ box '((0,0),(10,10))'" | grep -vE "^$|^SET"
Aggregate
  ->  Index Only Scan using t_p_spgist on t
        Index Cond: (p <@ '(10,10),(0,0)'::box)
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tAc "select count(*) as rows_in_the_box from t where p <@ box '((0,0),(10,10))'"
120
```

And it wins the query. Both methods can answer containment in a box, the planner costed both, and the SP-GiST index was cheaper; with bitmap scans off it can even answer as an index-only scan, returning the points from the index without touching the table. The box holds 120 of the fifty thousand rows.

## What each method is actually for

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tc "explain (costs off) select count(*) from t where v = 42" | grep -vE "^$" | sed -E "s/^ //"
Aggregate
  ->  Bitmap Heap Scan on t
        Recheck Cond: (v = 42)
        ->  Bitmap Index Scan on t_v_hash
              Index Cond: (v = 42)
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tc "explain (costs off) select min(v), max(v) from t" | grep -vE "^$" | sed -E "s/^ //"
Result
  InitPlan 1
    ->  Limit
          ->  Index Only Scan using t_v_btree on t
                Index Cond: (v IS NOT NULL)
  InitPlan 2
    ->  Limit
          ->  Index Only Scan Backward using t_v_btree on t t_1
                Index Cond: (v IS NOT NULL)
```

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -tc "explain (costs off) select count(*) from t where tags @> array[3]" | grep -vE "^$" | sed -E "s/^ //"
Aggregate
  ->  Bitmap Heap Scan on t
        Recheck Cond: (tags @> '{3}'::integer[])
        ->  Bitmap Index Scan on t_tags_gin
              Index Cond: (tags @> '{3}'::integer[])
```

Three plans, three methods, each doing the one thing it is good at: the hash index answers an equality, the B-tree answers the minimum and the maximum by reading one entry off each end of an ordered structure, and GIN answers a containment on an array.

```console runnable
$ psql -w -X -h /home/learner/lab/bix -p 5609 -d postgres -c "select a.amname, pg_size_pretty(pg_relation_size(c.oid)) as size, pg_relation_size(c.oid) / 8192 as pages from pg_class c join pg_am a on a.oid = c.relam where c.relname in ('t_v_btree', 't_v_hash', 't_v_brin', 't_tags_gin', 't_p_gist', 't_p_spgist') order by pages desc, amname"
 amname |  size   | pages 
--------+---------+-------
 gist   | 3168 kB |   396
 spgist | 2424 kB |   303
 hash   | 2096 kB |   262
 btree  | 368 kB  |    46
 gin    | 216 kB  |    27
 brin   | 24 kB   |     3
(6 rows)
```

And the sizes, in order. The two spatial methods are the largest because a box is bigger than a point and the tree stores both. The hash index is large because it allocates every bucket up front. The B-tree is small because it deduplicates. GIN is smaller still because there are only eleven distinct elements. BRIN is three pages because it stores five summaries.

There is no best method in that list. There is a question each one answers and a price it charges to answer it.

## MySQL: one structure, described in a catalogue

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 50000; create table ix (id int primary key, v int, body text) engine = innodb; insert into ix with recursive n as (select 1 as i union all select i + 1 from n where i < 20000) select i, i % 1000, concat('row ', i) from n; create index ix_v on ix (v); analyze table ix" 2>&1
Table	Op	Msg_type	Msg_text
learner.ix	analyze	status	OK
```

```console runnable
$ mysql learner -e "select index_name, stat_name, stat_value, stat_description from mysql.innodb_index_stats where database_name = 'learner' and table_name = 'ix' and stat_name in ('n_leaf_pages', 'size') order by index_name, stat_name" 2>&1
index_name	stat_name	stat_value	stat_description
PRIMARY	n_leaf_pages	50	Number of leaf pages in the index
PRIMARY	size	97	Number of pages in the index
ix_v	n_leaf_pages	18	Number of leaf pages in the index
ix_v	size	19	Number of pages in the index
```

That engine has one index structure for ordinary indexes, a B-tree, and no page inspection functions in the server. What it does have is statistics about the structure: the primary key is 97 pages of which 50 are leaves, and the secondary index is 19 pages of which 18 are leaves. The primary key is larger because in InnoDB the primary key *is* the table: the leaves of that tree hold the rows.

```console runnable
$ mysql learner -e "select engine, row_format, data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'ix'" 2>&1
ENGINE	ROW_FORMAT	DATA_LENGTH	INDEX_LENGTH
InnoDB	Dynamic	1589248	311296
```

Which is why the data length and the index length are reported separately and the data length is the clustered index.

```console runnable
$ mysql learner -N -e "select count(*) as innodb_index_rows_in_catalogue from information_schema.innodb_indexes i join information_schema.innodb_tables t on t.table_id = i.table_id where t.name = 'learner/ix'" 2>&1
2
```

```console runnable
$ mysql learner -e "select i.name, i.type, i.n_fields, i.page_no > 0 as has_a_root_page from information_schema.innodb_indexes i join information_schema.innodb_tables t on t.table_id = i.table_id where t.name = 'learner/ix' order by i.name" 2>&1
name	type	n_fields	has_a_root_page
ix_v	0	2	1
PRIMARY	3	5	1
```

The internal catalogue names the two indexes with a type number and a field count. Type 3 is the clustered index, which has five fields rather than two because the row's own columns and its transaction fields are in the leaf. Type 0 is an ordinary secondary index, holding its key and the primary key to look the row up by.

```console runnable
$ mysql learner -N -e "drop table ix; select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'" 2>&1
0
```

## SQLite: the same B-tree for tables and indexes

```console runnable
$ cd /home/learner/lab/bix && rm -f bix.db && sqlite3 bix.db "create table s (id integer primary key, v int, body text); insert into s select value, value % 50, 'row ' || value from generate_series(1, 5000); create index s_v on s (v); analyze; select name, type from sqlite_master where name not like 'sqlite_autoindex%' order by name"
s|table
s_v|index
sqlite_stat1|table
```

```console runnable
$ cd /home/learner/lab/bix && sqlite3 bix.db "select name, pagetype, count(*) as pages, sum(ncell) as cells, sum(payload) as payload_bytes from dbstat where name in ('s', 's_v') group by name, pagetype order by name, pagetype"
s|internal|1|21|0
s|leaf|22|5000|63693
s_v|internal|1|10|59
s_v|leaf|11|4990|29613
```

One file, one structure, and a virtual table that reports the shape of it page by page. The table is 23 pages: one internal page with 21 downlinks and 22 leaves holding all five thousand rows. The index is 12 pages: one internal page and 11 leaves. Both are B-trees, and the difference between them is only what the leaves carry, which is rows in the first case and keys with row ids in the second.

```console runnable
$ cd /home/learner/lab/bix && sqlite3 bix.db "select tbl, idx, stat from sqlite_stat1 order by idx"
s|s_v|5000 100
```

The statistics row is the one number that engine keeps per index: five thousand rows, a hundred rows per distinct value of the key.

```console runnable
$ cd /home/learner/lab/bix && sqlite3 bix.db "pragma page_size" "pragma page_count" "select count(*) as dbstat_rows from dbstat"
4096
37
37
```

Page size 4096, 37 pages in the file, and 37 rows in the page report, because the report covers every page in the database including the schema and the statistics table.

## The three engines side by side

This server has six index structures, each with its own page layout, its own metapage, and a set of inspection functions for five of the six. A B-tree is a chain of leaves under a root, with deduplicated posting lists. A hash index is a flat array of buckets with overflow pages and a bitmap. GIN is an entry tree over compressed posting data. BRIN is one summary per range of pages, worth having only when the column follows physical order. GiST is a tree of overlapping summaries. SP-GiST is a tree of disjoint regions.

MySQL has one structure for ordinary indexes, with the clustered index doubling as the table, and reports its shape through statistics rather than through page reads.

SQLite has one structure for both tables and indexes, and reports it page by page through a virtual table.

What is the same: all three store index entries in pages of a fixed size, and all three keep the structure's own bookkeeping in those pages rather than in the catalogue. The catalogue says which method an index uses; the pages say what the method did with it.

## Clearing up

```console runnable
$ cd /home/learner/lab/bix && rm -f bix.db && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf bix && ls /home/learner/lab && pgrep -c postgres
interview
9
[exit 0]
```
```quiz
id: q-bix-metapage
question: What is on page zero of a B-tree index?
options:
  - text: The metapage, which names the root block and the level of the tree
    correct: true
    explain: It also carries the magic number, the version and whether all the operator classes allow deduplication.
  - text: The root of the tree
    why: The root is wherever it was allocated; in the lesson it was page 3.
  - text: The leftmost leaf
    why: Leaves are linked to each other, and page zero is not one of them.
  - text: A free space map for the index
    why: The free space map is a separate fork, not page zero of the index.
```
```quiz
id: q-bix-leaf-links
question: Why does every B-tree leaf page store a previous and a next block number?
options:
  - text: So a scan can walk the whole index in order, forwards or backwards, without returning to the root
    correct: true
    explain: That is also what makes a B-tree the only built-in method with a backward scan.
  - text: So the index can be rebuilt without reading the table
    why: A rebuild reads the table; the links are for scanning.
  - text: So deleted entries can be found again
    why: Dead entries are marked on the page they are on.
  - text: Because the pages are stored out of order in the file
    why: They may be, but the links exist to make an ordered scan possible, not to repair order.
```
```quiz
id: q-bix-posting
question: A leaf item 320 bytes long with a line pointer of 8242 in its ctid is what?
options:
  - text: A posting list, which is one key with the list of heap addresses that carry it
    correct: true
    explain: Deduplication is why fifty thousand rows with a thousand distinct values fit in 46 pages, and it needs allequalimage to be true.
  - text: A toasted index entry
    why: Index entries are not toasted; a long key is handled differently.
  - text: A downlink to a child page
    why: Downlinks are on internal pages and are 8 or 16 bytes.
  - text: A corrupted item
    why: The length and the flag are both deliberate parts of the layout.
```
```quiz
id: q-bix-hash-masks
question: Why does a hash index keep two masks in its metapage?
options:
  - text: So growth can be incremental, since when the index doubles only the buckets above the old mask have to split
    correct: true
    explain: The high mask and the low mask between them say which bucket a hash value belongs to during and after a doubling.
  - text: One is for reads and one is for writes
    why: Both are used to locate a bucket, whatever the operation.
  - text: One masks the hash and one masks the row address
    why: Row addresses are not masked.
  - text: To support two hash functions
    why: There is one hash function per operator class.
```
```quiz
id: q-bix-hash-items
question: A hash index page item holds a row address and a number. What is the number?
options:
  - text: The hash of the value, not the value itself
    correct: true
    explain: That is why a hash index cannot be returnable and cannot answer anything but equality.
  - text: The value, stored as an integer
    why: The value is never stored, which is what keeps the entries a fixed size.
  - text: The bucket number
    why: The bucket is a property of the page, in hasho_bucket.
  - text: A count of duplicate entries
    why: Duplicates are separate entries in a hash index.
```
```quiz
id: q-bix-gin-parts
question: A GIN index over an array column reported eleven entries, one entry page and twenty five data pages. What are those?
options:
  - text: Eleven distinct elements in the entry tree, with the posting data for those elements in the data pages
    correct: true
    explain: The array column holds two values per row drawn from eleven in total, so eleven is the whole element vocabulary.
  - text: Eleven rows indexed, with the rest still pending
    why: The pending list was empty; eleven is the number of distinct elements.
  - text: Eleven pages of keys and twenty five of free space
    why: The data pages hold compressed lists of row addresses.
  - text: Eleven arrays stored verbatim
    why: GIN stores elements, not arrays.
```
```quiz
id: q-bix-brin-ranges
question: Every BRIN summary on the cycling integer column said the range contains values from 0 to 999. What follows?
options:
  - text: The index can skip no range at all for that column, which is what BRIN does when values do not follow physical order
    correct: true
    explain: The same method on the correlated primary key column gave ranges of 12416 values each, which a query can skip.
  - text: The index is corrupt and needs a rebuild
    why: The summaries are correct; the column simply cycles through every value in every range.
  - text: The summaries have not been built yet
    why: Unsummarized ranges are marked as placeholders; these were real summaries.
  - text: The page range is set too small
    why: A smaller range would still contain every value, because the column cycles every thousand rows.
```
```quiz
id: q-bix-gist-keys
question: A GiST root page over a point column holds boxes rather than points. Why?
options:
  - text: A GiST key is a summary that contains its children's keys, so an internal entry is a box covering a subtree
    correct: true
    explain: The method asks the operator class to union two keys, to test whether a key might contain a match, and to split a page, and knows nothing about points itself.
  - text: Points are stored as degenerate boxes everywhere in the index
    why: The leaves hold the points; the boxes are the internal summaries.
  - text: The index was created with the wrong operator class
    why: point_ops is the default and is what was used.
  - text: Boxes compress better than points
    why: The box is there to summarize a subtree, not to save space.
```
```quiz
id: q-bix-innodb-clustered
question: In MySQL the primary key index was 97 pages and the secondary index 19. Why is the primary key so much larger?
options:
  - text: In InnoDB the clustered index is the table, so its leaves hold the rows themselves
    correct: true
    explain: The catalogue agrees, since the clustered index has five fields rather than two, because the row and its transaction fields are in the leaf.
  - text: The primary key was created first and is more fragmented
    why: The table was built and analyzed in one go.
  - text: Primary keys are stored twice for durability
    why: Durability comes from the log, not from a second copy of the index.
  - text: The secondary index is compressed and the primary key is not
    why: Neither was compressed; the difference is what the leaves carry.
```
## What to remember

- `pageinspect` turns a raw index page into rows: 31 functions here, with 5 for the B-tree, 5 for hash, 4 for BRIN, 3 for GIN, 3 for GiST, and none at all for SP-GiST.
- A B-tree's page zero is the metapage: magic, version 4, the root block, the level of the root, the fast root, and `allequalimage`.
- The root of the 50000-row index was page 3 with 44 items at level 1; a leaf was page 1 with 24 items at level 0, linked to page 2 by `btpo_next`.
- The leaf links are why a B-tree can be scanned in order and backwards without returning to the root.
- A 320-byte leaf item with a line pointer of 8242 is a posting list: one key with every heap address that carries it. Deduplication is why 50000 rows of 1000 distinct values fit in 46 pages, and it requires `allequalimage`.
- The first item of an internal page is 8 bytes with no data: the leftmost downlink needs no key.
- A five-row table's B-tree is two pages, metapage and root, with level 0. A tree grows a level when a split has nowhere to go.
- A hash index metapage holds `ntuples`, a fill factor of 307, `maxbucket` 255, and two masks; two masks are what make growth incremental.
- The 262-page hash index was 1 metapage, 256 bucket pages, 4 overflow pages and 1 bitmap page. A bucket is found by arithmetic, so there is no order and no range search.
- A hash item stores the hash of the value, never the value, which is why a hash index is not returnable.
- GIN is two structures: an entry tree of distinct elements (11 here) and posting data for each element (25 of 27 pages). `pending_head` and `pending_tail` are the fast-update list.
- BRIN's metapage names `pagesperrange`, 128 by default, and the index was 1 meta, 1 revmap and 1 regular page: 5 summaries for a 516-page table.
- Every BRIN summary on the cycling column read `{0 .. 999}`, so no range could be skipped; on the correlated primary key column the ranges were `{1 .. 12416}` and so on. BRIN is only as good as the column's correlation with physical order.
- A GiST internal entry is a box covering a subtree, with a line pointer of 65535 marking a downlink. The method asks the operator class to union keys, test keys and split pages, and knows nothing about the type.
- SP-GiST partitions space into disjoint regions instead of overlapping boxes, offers a quad tree and a k-d tree for points, and won the box query here, including as an index-only scan.
- Sizes for the same data: GiST 396 pages, SP-GiST 303, hash 262, B-tree 46, GIN 27, BRIN 3.
- MySQL has one ordinary index structure and no page reader, but reports shape through `mysql.innodb_index_stats`: the clustered index was 97 pages with 50 leaves against 19 and 18 for the secondary index, because in InnoDB the clustered index is the table.
- SQLite uses the same B-tree for tables and indexes, and `dbstat` reports it page by page: the table was 1 internal page and 22 leaves, the index 1 internal page and 11 leaves.

## Practical tasks

```task
id: p-bix-inside-a-btree-and-a-hash-index
title: "Inside a B-tree and a hash index"
folder: /home/learner/lab/bix-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/bix-t1
  cd /home/learner/lab/bix-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f btree.txt leaves.txt hash.txt buckets.txt gin.txt brin.txt correlation.txt plans.txt gist.txt spgist.txt mysql.txt sqlite.txt initdb.log lab.log bix1.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5610 with its socket in this folder, no log line prefix and autovacuum off, start it, install the page inspection extension, make `t` of fifty thousand rows with a primary key, an integer column of a thousand distinct values, an array column of two elements and a point column, analyze it, and stop the cluster and remove the directory at the end.
  2. Index the integer column with a B-tree. Record in `btree.txt` the port and the rows and the heap pages, then how many functions the extension installed, then the metapage with its magic and version and root and level and fast root and fast level and whether all its images are equal, and the pages the index has.
  3. Record in `leaves.txt` the page statistics of the root and of page 1 with their type and items and average item size and free space and neighbours and level, then four pages in order with their type and items and level, then the first three items of page 1 and of the root with their addresses and lengths, and the level and root and pages of a B-tree over a table of five rows.
  4. Index the same column with a hash index. Record in `hash.txt` the metapage with its version and tuple count and fill factor and bucket size and highest bucket and both masks and overflow point and bitmap count, then the pages the index has, then every page type in the file with how many pages of each. Record in `buckets.txt` the statistics of page 1 with its items and free space and both neighbours and bucket and flag and page id, then its first three items with their addresses and data, then the bitmap information of the first overflow page, then the plan an equality on that column gets, and the plan the minimum and maximum get.
hints:
  - 'The extension has to be installed in the cluster you built, and it is the only way to read a page'
  - 'The root of a B-tree is not page 1: the metapage names it, so read the metapage first'
  - 'A page of five pages on a five row table is not a mistake, and neither is a level of zero'
  - 'The first overflow page has to be found rather than guessed, since the bucket pages come first'
solution: |
  cd /home/learner/lab/bix-t1
  W=/home/learner/lab/bix-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5610" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5610 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5610 -d postgres"
  $Q -q -c "create extension pageinspect"
  $Q -q -c "create table t (id int primary key, v int, tags int[], p point)"
  $Q -q -c "insert into t select i, i % 1000, array[i % 7, i % 11], point(i % 300, i / 300) from generate_series(1, 50000) as i"
  $Q -q -c "analyze t"
  $Q -q -c "create index t_v_btree on t using btree (v)"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t, pg_relation_size('t') / 8192 as heap_pages" >> btree.txt
  $Q -tAc "select count(*) as pageinspect_functions from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'pageinspect'" >> btree.txt
  $Q -tAc "select magic, version, root, level, fastroot, fastlevel, allequalimage from bt_metap('t_v_btree')" >> btree.txt
  $Q -tAc "select pg_relation_size('t_v_btree') / 8192 as btree_pages" >> btree.txt
  $Q -tAc "select type, live_items, dead_items, avg_item_size, free_size, btpo_prev, btpo_next, btpo_level from bt_page_stats('t_v_btree', 3)" >> leaves.txt
  $Q -tAc "select type, live_items, dead_items, avg_item_size, free_size, btpo_prev, btpo_next, btpo_level from bt_page_stats('t_v_btree', 1)" >> leaves.txt
  $Q -tAc "select blkno, type, live_items, btpo_level from bt_multi_page_stats('t_v_btree', 1, 4) order by blkno" >> leaves.txt
  $Q -tAc "select itemoffset, ctid, itemlen from bt_page_items('t_v_btree', 1) order by itemoffset limit 3" >> leaves.txt
  $Q -tAc "select itemoffset, ctid, itemlen from bt_page_items('t_v_btree', 3) order by itemoffset limit 3" >> leaves.txt
  $Q -q -c "create table small (id int)" -c "insert into small select i from generate_series(1, 5) as i" -c "create index small_id on small using btree (id)"
  $Q -tAc "select level, root, (select pg_relation_size('small_id') / 8192) as pages from bt_metap('small_id')" >> leaves.txt
  $Q -q -c "create index t_v_hash on t using hash (v)"
  $Q -tAc "select version, ntuples, ffactor, bsize, maxbucket, highmask, lowmask, ovflpoint, nmaps from hash_metapage_info(get_raw_page('t_v_hash', 0))" >> hash.txt
  $Q -tAc "select pg_relation_size('t_v_hash') / 8192 as hash_pages" >> hash.txt
  $Q -tAc "select hash_page_type(get_raw_page('t_v_hash', blkno)) as page_type, count(*) as pages from generate_series(0, (pg_relation_size('t_v_hash') / 8192 - 1)::int) as blkno group by 1 order by 2 desc, 1" >> hash.txt
  $Q -tAc "select live_items, dead_items, free_size, hasho_prevblkno, hasho_nextblkno, hasho_bucket, hasho_flag, hasho_page_id from hash_page_stats(get_raw_page('t_v_hash', 1))" >> buckets.txt
  $Q -tAc "select itemoffset, ctid, data from hash_page_items(get_raw_page('t_v_hash', 1)) order by itemoffset limit 3" >> buckets.txt
  $Q -tAc "select * from hash_bitmap_info('t_v_hash', (select min(blkno) from generate_series(1, (pg_relation_size('t_v_hash') / 8192 - 1)::int) as blkno where hash_page_type(get_raw_page('t_v_hash', blkno)) = 'overflow'))" >> buckets.txt
  $Q -tc "explain (costs off) select count(*) from t where v = 42" | grep -vE "^$" | sed -E "s/^ //" >> buckets.txt
  $Q -tc "explain (costs off) select min(v), max(v) from t" | grep -vE "^$" | sed -E "s/^ //" >> buckets.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the metapage of a B-tree"
    run: cd /home/learner/lab/bix-t1 && test -s btree.txt && cat btree.txt
    expect: |
      5610|50000|516
      31
      340322|4|3|1|3|1|t
      46
  - name: "its root, its leaves and a flat tree"
    run: cd /home/learner/lab/bix-t1 && test -s leaves.txt && cat leaves.txt
    expect: |
      r|44|0|15|7276|0|0|1
      l|24|0|307|676|0|2|0
      1|l|24|0
      2|l|24|0
      3|r|44|1
      4|l|24|0
      1|(16,1)|16
      2|(16,8242)|320
      3|(16,8242)|320
      1|(1,0)|8
      2|(2,1)|16
      3|(4,1)|16
      0|1|2
  - name: "the metapage of a hash index"
    run: cd /home/learner/lab/bix-t1 && test -s hash.txt && cat hash.txt
    expect: |
      4|50000|307|8152|255|511|255|8|1
      262
      bucket|256
      overflow|4
      bitmap|1
      metapage|1
  - name: "its buckets and what they hold"
    run: cd /home/learner/lab/bix-t1 && test -s buckets.txt && cat buckets.txt
    expect: |
      250|0|3148|255|4294967295|0|2|65408
      1|(507,72)|1053474816
      2|(497,42)|1053474816
      3|(487,12)|1053474816
      257|1|t
      Aggregate
        ->  Bitmap Heap Scan on t
              Recheck Cond: (v = 42)
              ->  Bitmap Index Scan on t_v_hash
                    Index Cond: (v = 42)
      Result
        InitPlan 1
          ->  Limit
                ->  Index Only Scan using t_v_btree on t
                      Index Cond: (v IS NOT NULL)
        InitPlan 2
          ->  Limit
                ->  Index Only Scan Backward using t_v_btree on t t_1
                      Index Cond: (v IS NOT NULL)
```
```task
id: p-bix-inside-gin-and-brin
title: "Inside GIN and BRIN"
folder: /home/learner/lab/bix-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/bix-t2
  cd /home/learner/lab/bix-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f btree.txt leaves.txt hash.txt buckets.txt gin.txt brin.txt correlation.txt plans.txt gist.txt spgist.txt mysql.txt sqlite.txt initdb.log lab.log bix2.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5611 the same way, with the same extension and the same table, and stop it and remove the directory at the end.
  2. Index the array column with GIN and the integer column and the primary key column with BRIN. Record in `gin.txt` the port and the rows, then the GIN metapage with its version and both pending pointers and its total and entry and data pages and its entries, then the flags of its first four pages, then the first three items of a posting data page with their first address and size, and how many distinct elements the array column really holds.
  3. Record in `brin.txt` the BRIN metapage with its magic and version and page range and last range map page, then the page types of its first three pages, then every summary of the index over the cycling column with its block and null flags and value range, and the pages the index has beside the pages of the table.
  4. Record in `correlation.txt` every summary of the index over the primary key column with its block and value range, then both columns with whether each follows physical order, and how many ranges a summarize call had left to do. Record in `plans.txt` the plan a containment on the array column gets, then the plan a narrow range on the primary key gets, then the same containment with bitmap scans and sequential scans both switched off, and the rows that really contain the element.
hints:
  - 'The GIN entry count is about distinct elements, so count them in the table too and compare'
  - 'The two BRIN indexes are the lesson: one column cycles and the other follows the physical order'
  - 'Ask whether each column follows physical order rather than printing the correlation itself, since a sampled number changes between runs'
  - 'The containment plan with both scan kinds off is a disabled path rather than no path'
solution: |
  cd /home/learner/lab/bix-t2
  W=/home/learner/lab/bix-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5611" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5611 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5611 -d postgres"
  $Q -q -c "create extension pageinspect"
  $Q -q -c "create table t (id int primary key, v int, tags int[], p point)"
  $Q -q -c "insert into t select i, i % 1000, array[i % 7, i % 11], point(i % 300, i / 300) from generate_series(1, 50000) as i"
  $Q -q -c "analyze t"
  $Q -q -c "create index t_tags_gin on t using gin (tags)" -c "create index t_v_brin on t using brin (v)" -c "create index t_id_brin on t using brin (id)"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> gin.txt
  $Q -tAc "select version, pending_head, pending_tail, n_total_pages, n_entry_pages, n_data_pages, n_entries from gin_metapage_info(get_raw_page('t_tags_gin', 0))" >> gin.txt
  $Q -tAc "select blkno, (gin_page_opaque_info(get_raw_page('t_tags_gin', blkno))).flags as flags from generate_series(0, 3) as blkno" >> gin.txt
  $Q -tAc "select first_tid, nbytes from gin_leafpage_items(get_raw_page('t_tags_gin', 3)) limit 3" >> gin.txt
  $Q -tAc "select count(distinct e) as distinct_elements from (select unnest(tags) as e from t) as u" >> gin.txt
  $Q -tAc "select magic, version, pagesperrange, lastrevmappage from brin_metapage_info(get_raw_page('t_v_brin', 0))" >> brin.txt
  $Q -tAc "select blkno, brin_page_type(get_raw_page('t_v_brin', blkno)) as page_type from generate_series(0, 2) as blkno" >> brin.txt
  $Q -tAc "select itemoffset, blknum, allnulls, hasnulls, placeholder, value from brin_page_items(get_raw_page('t_v_brin', 2), 't_v_brin') order by blknum" >> brin.txt
  $Q -tAc "select pg_relation_size('t_v_brin') / 8192 as brin_pages, pg_relation_size('t') / 8192 as heap_pages" >> brin.txt
  $Q -tAc "select itemoffset, blknum, value from brin_page_items(get_raw_page('t_id_brin', 2), 't_id_brin') order by blknum" >> correlation.txt
  $Q -tAc "select attname, correlation > 0.9 as follows_physical_order from pg_stats where tablename = 't' and attname in ('id', 'v') order by attname" >> correlation.txt
  $Q -tAc "select brin_summarize_new_values('t_id_brin') as ranges_summarized_now" >> correlation.txt
  $Q -tc "explain (costs off) select count(*) from t where tags @> array[3]" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tc "explain (costs off) select count(*) from t where id between 20000 and 20100" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tA -c "set enable_bitmapscan = off" -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from t where tags @> array[3]" | grep -vE "^$|^SET" >> plans.txt
  $Q -tAc "select count(*) as rows_with_the_element from t where tags @> array[3]" >> plans.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the two halves of a GIN index"
    run: cd /home/learner/lab/bix-t2 && test -s gin.txt && cat gin.txt
    expect: |
      5611|50000
      2|4294967295|4294967295|27|1|25|11
      0|{meta}
      1|{leaf}
      2|{data}
      3|{data,leaf,compressed}
      (353,35)|248
      (364,46)|248
      (375,57)|248
      11
  - name: "one summary per range of pages"
    run: cd /home/learner/lab/bix-t2 && test -s brin.txt && cat brin.txt
    expect: |
      0xA8109CFA|1|128|1
      0|meta
      1|revmap
      2|regular
      1|0|f|f|f|{0 .. 999}
      2|128|f|f|f|{0 .. 999}
      3|256|f|f|f|{0 .. 999}
      4|384|f|f|f|{0 .. 999}
      5|512|f|f|f|{0 .. 999}
      3|516
  - name: "what correlation does to a summary"
    run: cd /home/learner/lab/bix-t2 && test -s correlation.txt && cat correlation.txt
    expect: |
      1|0|{1 .. 12416}
      2|128|{12417 .. 24832}
      3|256|{24833 .. 37248}
      4|384|{37249 .. 49664}
      5|512|{49665 .. 50000}
      id|t
      v|f
      0
  - name: "the plans the two methods win"
    run: cd /home/learner/lab/bix-t2 && test -s plans.txt && cat plans.txt
    expect: |
      Aggregate
        ->  Bitmap Heap Scan on t
              Recheck Cond: (tags @> '{3}'::integer[])
              ->  Bitmap Index Scan on t_tags_gin
                    Index Cond: (tags @> '{3}'::integer[])
      Aggregate
        ->  Index Only Scan using t_pkey on t
              Index Cond: ((id >= 20000) AND (id <= 20100))
      Aggregate
        ->  Bitmap Heap Scan on t
              Disabled: true
              Recheck Cond: (tags @> '{3}'::integer[])
              ->  Bitmap Index Scan on t_tags_gin
                    Index Cond: (tags @> '{3}'::integer[])
      11039
```
```task
id: p-bix-the-spatial-methods-and-the-others
title: "The spatial methods, and the other engines"
folder: /home/learner/lab/bix-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/bix-t3
  cd /home/learner/lab/bix-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f btree.txt leaves.txt hash.txt buckets.txt gin.txt brin.txt correlation.txt plans.txt gist.txt spgist.txt mysql.txt sqlite.txt initdb.log lab.log bix3.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5612 the same way, with the same extension and the same table, and stop it and remove the directory at the end.
  2. Index the point column with GiST and with SP-GiST. Record in `gist.txt` the port and the rows, then the right link and flags of the GiST root page, then every item on that page with its address and length and dead flag and key, and how many of the extension's functions are for GiST.
  3. Record in `spgist.txt` how many of the extension's functions are for SP-GiST, then every operator class the point type has with its method and whether it is the default, then the plan a containment in a box gets, then the same plan with bitmap scans switched off, then the rows in the box, and the two spatial indexes with their pages.
  4. Record in `mysql.txt` a table of twenty thousand rows in the other server engine with a primary key and a secondary index analyzed, then both indexes with their leaf pages and total pages, then the table with its engine and row format and data and index lengths, then both indexes from the engine's own catalogue with their type number and field count and whether each has a root page, and the tables left once yours is dropped. Record in `sqlite.txt` a table of five thousand rows with an index and its schema, then both of them broken down by page type with the pages and cells and payload bytes of each, then the statistics row, and the page size and page count.
hints:
  - 'The GiST root holds one entry per child, and the keys are boxes rather than points'
  - 'There are no page functions for SP-GiST, so read it through its operator classes and its plans'
  - 'The other server engine needs a recursive insert for twenty thousand rows, and its recursion depth has to be raised for the session'
  - 'Drop the table you create in the other engine, and remove the SQLite file, so that running the task twice gives the same files'
solution: |
  cd /home/learner/lab/bix-t3
  W=/home/learner/lab/bix-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5612" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5612 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5612 -d postgres"
  $Q -q -c "create extension pageinspect"
  $Q -q -c "create table t (id int primary key, v int, tags int[], p point)"
  $Q -q -c "insert into t select i, i % 1000, array[i % 7, i % 11], point(i % 300, i / 300) from generate_series(1, 50000) as i"
  $Q -q -c "analyze t"
  $Q -q -c "create index t_p_gist on t using gist (p)" -c "create index t_p_spgist on t using spgist (p)"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> gist.txt
  $Q -tAc "select (gist_page_opaque_info(get_raw_page('t_p_gist', 0))).rightlink as rightlink, (gist_page_opaque_info(get_raw_page('t_p_gist', 0))).flags as flags" >> gist.txt
  $Q -tAc "select itemoffset, ctid, itemlen, dead, keys from gist_page_items(get_raw_page('t_p_gist', 0), 't_p_gist') order by itemoffset" >> gist.txt
  $Q -tAc "select count(*) as gist_functions from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'pageinspect' and p.proname like 'gist%'" >> gist.txt
  $Q -tAc "select count(*) as spgist_functions from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'pageinspect' and p.proname like 'sp%'" >> spgist.txt
  $Q -tAc "select amname, opcname, opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.opcintype = 'point'::regtype order by amname, opcname" >> spgist.txt
  $Q -tc "explain (costs off) select count(*) from t where p <@ box '((0,0),(10,10))'" | grep -vE "^$" | sed -E "s/^ //" >> spgist.txt
  $Q -tA -c "set enable_bitmapscan = off" -c "explain (costs off) select count(*) from t where p <@ box '((0,0),(10,10))'" | grep -vE "^$|^SET" >> spgist.txt
  $Q -tAc "select count(*) as rows_in_the_box from t where p <@ box '((0,0),(10,10))'" >> spgist.txt
  $Q -tAc "select a.amname, pg_relation_size(c.oid) / 8192 as pages from pg_class c join pg_am a on a.oid = c.relam where c.relname in ('t_p_gist', 't_p_spgist') order by pages desc" >> spgist.txt
  mysql learner -N -e "set session cte_max_recursion_depth = 50000; create table ix (id int primary key, v int, body text) engine = innodb; insert into ix with recursive n as (select 1 as i union all select i + 1 from n where i < 20000) select i, i % 1000, concat('row ', i) from n; create index ix_v on ix (v); analyze table ix" >> mysql.txt 2>&1
  mysql learner -N -e "select index_name, stat_name, stat_value from mysql.innodb_index_stats where database_name = 'learner' and table_name = 'ix' and stat_name in ('n_leaf_pages', 'size') order by index_name, stat_name" >> mysql.txt 2>&1
  mysql learner -N -e "select engine, row_format, data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'ix'" >> mysql.txt 2>&1
  mysql learner -N -e "select i.name, i.type, i.n_fields, i.page_no > 0 as has_a_root_page from information_schema.innodb_indexes i join information_schema.innodb_tables t on t.table_id = i.table_id where t.name = 'learner/ix' order by i.name" >> mysql.txt 2>&1
  mysql learner -N -e "drop table ix; select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'" >> mysql.txt 2>&1
  rm -f bix3.db
  sqlite3 bix3.db "create table s (id integer primary key, v int, body text); insert into s select value, value % 50, 'row ' || value from generate_series(1, 5000); create index s_v on s (v); analyze; select name, type from sqlite_master where name not like 'sqlite_autoindex%' order by name" >> sqlite.txt
  sqlite3 bix3.db "select name, pagetype, count(*) as pages, sum(ncell) as cells, sum(payload) as payload_bytes from dbstat where name in ('s', 's_v') group by name, pagetype order by name, pagetype" >> sqlite.txt
  sqlite3 bix3.db "select tbl, idx, stat from sqlite_stat1 order by idx" >> sqlite.txt
  sqlite3 bix3.db "pragma page_size" "pragma page_count" >> sqlite.txt
  rm -f bix3.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "a tree of bounding boxes"
    run: cd /home/learner/lab/bix-t3 && test -s gist.txt && cat gist.txt
    expect: |
      5612|50000
      4294967295|{}
      1|(393,65535)|40|f|(p)=("(127,166),(0,0)")
      2|(394,65535)|40|f|(p)=("(299,63),(115,0)")
      3|(395,65535)|40|f|(p)=("(299,166),(115,64)")
      3
  - name: "the method with no page functions"
    run: cd /home/learner/lab/bix-t3 && test -s spgist.txt && cat spgist.txt
    expect: |
      0
      gist|point_ops|t
      spgist|kd_point_ops|f
      spgist|quad_point_ops|t
      Aggregate
        ->  Bitmap Heap Scan on t
              Recheck Cond: (p <@ '(10,10),(0,0)'::box)
              ->  Bitmap Index Scan on t_p_spgist
                    Index Cond: (p <@ '(10,10),(0,0)'::box)
      Aggregate
        ->  Index Only Scan using t_p_spgist on t
              Index Cond: (p <@ '(10,10),(0,0)'::box)
      120
      gist|396
      spgist|303
  - name: "index shape in the other server"
    run: cd /home/learner/lab/bix-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      learner.ix	analyze	status	OK
      PRIMARY	n_leaf_pages	50
      PRIMARY	size	97
      ix_v	n_leaf_pages	18
      ix_v	size	19
      InnoDB	Dynamic	1589248	311296
      ix_v	0	2	1
      PRIMARY	3	5	1
      0
  - name: "one structure for tables and indexes"
    run: cd /home/learner/lab/bix-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      s|table
      s_v|index
      sqlite_stat1|table
      s|internal|1|21|0
      s|leaf|22|5000|63693
      s_v|internal|1|10|59
      s_v|leaf|11|4990|29613
      s|s_v|5000 100
      4096
      37
```