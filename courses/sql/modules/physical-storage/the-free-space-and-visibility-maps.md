---
id: the-free-space-and-visibility-maps
title: "The free space and visibility maps"
objective: "Read both maps for a table, and say which plans and which vacuums depend on them."
objectives:
  - "Read the free space map of a table and say what its numbers are rounded to."
  - "Read the visibility map and say what each of its two bits per page means."
  - "Show an index only scan going from heap fetches to none, and say what changed."
  - "Show a vacuum skipping almost every page of a table, and say what it read to decide."
---

The data directory lesson found three files for one table: the relation, then the same number with `_fsm` and `_vm` after it. The page lesson read the first of them to the byte. This lesson is the other two.

They are small, they are derived, and you could delete both without losing a row. They exist because two very common operations would otherwise have to read the whole table to answer a question about one page. An insert needs a page with room in it, and the free space map answers that in three reads instead of a scan. An index only scan needs to know whether the rows it found in the index are visible to everyone, and the visibility map answers that in one bit instead of a trip to the heap. The second of them is also what makes a vacuum of a large, mostly unchanged table cheap, and what makes a freeze horizon survivable at all.

Both are forks of the relation, which means they are files beside it with the same file number and a suffix, and both are maintained by the same command: `vacuum`. That is the single most useful thing to know about them. Everything in this lesson is a consequence of it.

## The lab

A cluster of our own, on a port of its own, with autovacuum off, because every reading here is about what a particular `vacuum` did and an autovacuum arriving in the middle would set bits we did not ask for.

```console runnable
$ mkdir -p /home/learner/lab/fv && cd /home/learner/lab/fv && echo "a folder of our own"
a folder of our own
```

```console runnable
$ W=/home/learner/lab/fv && D=$W/pgd && initdb -D $D -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && echo "initdb exit $?"
initdb exit 0
```

```console runnable
$ pg_ctl -D $D -l $W/lab.log -o "-p 5491 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start
waiting for server to start.... done
server started
```

Three extensions, because nothing in core SQL will show you either map. `pg_freespacemap` reads the first, `pg_visibility` reads the second, and `pageinspect` is here for the page header flag that the second one mirrors.

```console runnable
$ Q="psql -w -X -h $W -p 5491 -d postgres" && $Q -c "create extension pageinspect" -c "create extension pg_freespacemap" -c "create extension pg_visibility" && $Q -tAc "select current_setting('port')"
CREATE EXTENSION
CREATE EXTENSION
CREATE EXTENSION
5491
```

## The functions that read them

`pg_freespacemap` is two functions and `pageinspect` contributes a third.

```console runnable
$ $Q -c "select proname, pg_get_function_arguments(oid) as arguments, pg_get_function_result(oid) as returns from pg_proc where pronamespace = 'public'::regnamespace and (proname like 'pg_freespace%' or proname like 'fsm_%') order by proname, arguments"
      proname      |                     arguments                      |   returns    
-------------------+----------------------------------------------------+--------------
 fsm_page_contents | page bytea                                         | text
 pg_freespace      | regclass, bigint                                   | smallint
 pg_freespace      | rel regclass, OUT blkno bigint, OUT avail smallint | SETOF record
(3 rows)
```

`pg_freespace` has two forms. Given a relation it returns a row per page with the free space on it; given a relation and a block number it returns one number for that page. `fsm_page_contents` belongs to `pageinspect` and prints the raw contents of one page of the map, which is where the structure of the thing becomes visible.

`pg_visibility` is eight functions.

```console runnable
$ $Q -c "select proname, pg_get_function_arguments(oid) as arguments from pg_proc where pronamespace = 'public'::regnamespace and (proname like 'pg_visibility%' or proname like 'pg_check_%' or proname like 'pg_truncate_%') order by proname, arguments"
          proname           |                                                arguments                                                
----------------------------+---------------------------------------------------------------------------------------------------------
 pg_check_frozen            | regclass, OUT t_ctid tid
 pg_check_visible           | regclass, OUT t_ctid tid
 pg_truncate_visibility_map | regclass
 pg_visibility              | regclass, OUT blkno bigint, OUT all_visible boolean, OUT all_frozen boolean, OUT pd_all_visible boolean
 pg_visibility              | regclass, blkno bigint, OUT all_visible boolean, OUT all_frozen boolean, OUT pd_all_visible boolean
 pg_visibility_map          | regclass, OUT blkno bigint, OUT all_visible boolean, OUT all_frozen boolean
 pg_visibility_map          | regclass, blkno bigint, OUT all_visible boolean, OUT all_frozen boolean
 pg_visibility_map_summary  | regclass, OUT all_visible bigint, OUT all_frozen bigint
(8 rows)
```

The same pattern again: a set returning form and a one page form, then a summary that counts the bits, then two functions that check the map against the heap and return the tuples it is wrong about, then one that throws the map away. Note what the set returning form gives you: the two bits from the map, and `pd_all_visible`, which is the same claim stored a second time in the page header itself.

## A table of one page has neither

Both maps exist to save work on a table with many pages. A table with one page gets neither.

```console runnable
$ $Q -c "create table fv_one (id int, note text) with (autovacuum_enabled = false)" -c "insert into fv_one values (1, 'the only row')" && $Q -tAc "select pg_relation_size('fv_one', 'main') as the_main_fork, pg_relation_size('fv_one', 'fsm') as the_free_space_map, pg_relation_size('fv_one', 'vm') as the_visibility_map"
CREATE TABLE
INSERT 0 1
8192|0|0
```

Three numbers: the main fork is one page, and both maps are zero bytes, which means those two files do not exist at all. `pg_relation_size` of a fork that has never been created is zero rather than an error.

## Three pages, and when each fork appears

Four hundred rows of an integer and a short text value, with `fillfactor` at 100 so the pages fill completely.

```console runnable
$ $Q -c "create table fv_t (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into fv_t select g, 'row ' || g from generate_series(1, 400) g"
CREATE TABLE
INSERT 0 400
```

```console runnable
$ $Q -tAc "select pg_relation_size('fv_t', 'main') as the_main_fork, pg_relation_size('fv_t', 'fsm') as the_free_space_map, pg_relation_size('fv_t', 'vm') as the_visibility_map"
24576|24576|0
```

The table is three pages and the free space map is already there, three pages of it, before any `vacuum` has run. The visibility map is still nothing. That difference is the first real finding of the lesson: the free space map is created by the insert path, because an insert that has to look for a page is the thing that needs it, while the visibility map is created only by a `vacuum`, because a `vacuum` is the only thing that can honestly set a bit in it.

On disk that is two files.

```console runnable
$ R=$($Q -tAc "select relfilenode from pg_class where oid = 'fv_t'::regclass") && ls $D/base/5 | grep "^$R" | sed "s/^$R/NNNNN/" && echo "the forks on disk so far"
NNNNN
NNNNN_fsm
the forks on disk so far
```

One `vacuum` later it is three.

```console runnable
$ $Q -c "vacuum fv_t" && $Q -tAc "select pg_relation_size('fv_t', 'main') as the_main_fork, pg_relation_size('fv_t', 'fsm') as the_free_space_map, pg_relation_size('fv_t', 'vm') as the_visibility_map"
VACUUM
24576|24576|8192
```

```console runnable
$ ls $D/base/5 | grep "^$R" | sed "s/^$R/NNNNN/" && echo "the forks on disk after the vacuum"
NNNNN
NNNNN_fsm
NNNNN_vm
the forks on disk after the vacuum
```

The main fork did not move, the free space map did not move, and the visibility map is now one page.

```console runnable
$ $Q -tAc "select 8192 as a_page, pg_relation_size('fv_t', 'main') / 8192 as pages_of_table, pg_relation_size('fv_t', 'fsm') / 8192 as pages_of_free_space_map, pg_relation_size('fv_t', 'vm') / 8192 as pages_of_visibility_map"
8192|3|3|1
```

A page is 8192 bytes everywhere in this lesson. The table is three pages, the free space map is three pages for a table of three pages, which looks absurd until you see its structure, and the visibility map is one page, which will stay one page until the table passes 32768 pages.

## What the free space map says

```console runnable
$ $Q -c "select blkno, avail from pg_freespace('fv_t') order by blkno"
 blkno | avail 
-------+-------
     0 |     0
     1 |     0
     2 |  6816
(3 rows)
```

One row per page, and `avail` is the free space on that page in bytes. The first two pages have nothing free, which is what `fillfactor` at 100 and an insert of exactly four hundred rows produced, and the last page has 6816 bytes free because the rows ran out before it filled.

The one page form answers the same question for one block.

```console runnable
$ $Q -tAc "select pg_freespace('fv_t', 0) as page_zero, pg_freespace('fv_t', 2) as page_two, pg_typeof(pg_freespace('fv_t', 2)) as the_type"
0|6816|smallint
```

Its return type is `smallint`, and that is the whole story of this map. Two bytes could not hold 8192 either, and in fact the map stores one byte per page, not two: the value is the free space divided by 32, so the map can describe a page in one byte with a resolution of 32 bytes.

```console runnable
$ $Q -tAc "select 32 as the_granularity, 8192 / 256 as which_is_a_page_over_256, (select count(*) from pg_freespace('fv_t') where avail % 32 <> 0) as values_that_are_not_a_multiple_of_32"
32|32|0
```

8192 divided by 256 is 32, which is where the granularity comes from: one byte has 256 values, a page has 8192 bytes, so each step is 32 bytes. Every number this map reports is a multiple of 32, and none of the three pages breaks that. The practical consequence is that the map never promises more room than there is, because the value is rounded down.

## The map is a tree of bytes

A map that was a flat array of bytes would be read linearly, and finding a page with 200 bytes free in a million page table would mean reading a million bytes. It is a tree instead.

```console runnable
$ $Q -c "select * from fsm_page_contents(get_raw_page('fv_t', 'fsm', 2))"
 fsm_page_contents 
-------------------
 0: 213           +
 1: 213           +
 3: 213           +
 7: 213           +
 15: 213          +
 31: 213          +
 63: 213          +
 127: 213         +
 255: 213         +
 511: 213         +
 1023: 213        +
 2048: 213        +
 4097: 213        +
 fp_next_slot: 0  +
 
(1 row)
```

That is one page of the map, the leaf page for our three pages. Each line is a slot number and the byte in it. Every parent slot holds the largest of its children, so slot 0 is the maximum of the whole page, and a search for a page with at least some amount free walks down from slot 0 and looks at no more than one node per level. The printed form skips every slot holding zero, which is why fourteen lines describe a three page table: the path from the root to the one leaf slot that is not zero, plus `fp_next_slot`, which is where the next search will start.

```console runnable
$ $Q -tAc "select (select count(*) from regexp_split_to_table(fsm_page_contents(get_raw_page('fv_t', 'fsm', 2)), chr(10)) t where t <> '') as lines_it_prints, 4096 as leaf_slots_in_a_page, 213 as the_byte_on_every_line, 213 * 32 as which_in_bytes_is, (select avail from pg_freespace('fv_t') where blkno = 2) as what_page_two_has_free"
14|4096|213|6816|6816
```

Fourteen lines, and the byte on every one of them is 213. A leaf of this page covers 4096 pages of table, so a map page is a tree of 4096 leaves. And 213 times 32 is 6816, which is exactly what `pg_freespace` reported for page 2. The root of the page holds the largest free space on any page it covers, rounded down to 32 bytes.

Three map pages for three table pages is the price of the shape. The map has an upper level too, and its root page looks like this.

```console runnable
$ $Q -c "select * from fsm_page_contents(get_raw_page('fv_t', 'fsm', 0))"
 fsm_page_contents 
-------------------
 0: 213           +
 1: 213           +
 3: 213           +
 7: 213           +
 15: 213          +
 31: 213          +
 63: 213          +
 127: 213         +
 255: 213         +
 511: 213         +
 1023: 213        +
 2047: 213        +
 4095: 213        +
 fp_next_slot: 0  +
 
(1 row)
```

The same path, with the leaf slots one lower: this is the page that points at the other map pages rather than at table pages. For any table you are likely to meet the map is three pages, because two levels of 4096 cover sixteen million pages, which is 128 gigabytes of table.

## A delete frees nothing until a vacuum

```console runnable
$ $Q -c "delete from fv_t where id % 4 = 0" && $Q -tAc "select count(*) as rows_left from fv_t"
DELETE 100
300
```

A hundred rows gone from the middle of every page.

```console runnable
$ $Q -c "select blkno, avail from pg_freespace('fv_t') order by blkno"
 blkno | avail 
-------+-------
     0 |     0
     1 |     0
     2 |  6816
(3 rows)
```

The map has not moved. Nothing in the delete touched it, because a delete only wrote an `xmax` into a hundred tuples and that space is not free: the rows are still visible to any transaction with an older snapshot. Free space in a page is created by the `vacuum` that removes the dead tuples, and the map is updated by the same command.

```console runnable
$ $Q -c "vacuum fv_t" && $Q -c "select blkno, avail from pg_freespace('fv_t') order by blkno"
VACUUM
 blkno | avail 
-------+-------
     0 |  1856
     1 |  1856
     2 |  7168
(3 rows)
```

Now the first two pages have 1856 bytes each, and the last page has gained 352 bytes. This is the mechanism behind the sentence in [[mvcc-and-vacuum]] that a delete does not make a table smaller: the file is still three pages, and what changed is that the server now knows where to put the next row.

## An insert asks the map

```console runnable
$ $Q -c "insert into fv_t values (1001, 'a row looking for a page')" && $Q -tAc "select ctid::text as where_it_landed, (select count(*) from fv_t) as rows_now from fv_t where id = 1001"
INSERT 0 1
(0,4)|301
```

The new row landed in page 0, slot 4, which is one of the slots a deleted row used to occupy. The insert did not scan the table to find that page. It asked the map for a page with at least 40 bytes free, the map answered page 0, and the row went into the first free line pointer there.

```console runnable
$ $Q -c "select blkno, avail from pg_freespace('fv_t') order by blkno"
 blkno | avail 
-------+-------
     0 |  1856
     1 |  1856
     2 |  7168
(3 rows)
```

And here is the second real finding: the map still says 1856 bytes are free on page 0, which is no longer true, because we just put a row there. The map is not an accounting of the heap. It is a hint, maintained lazily: a `vacuum` writes accurate values into it, and an insert only corrects it when it finds a page that cannot take the row after all.

```console runnable
$ $Q -tAc "select pg_relation_size('fv_t', 'main') / 8192 as pages_the_table_still_has, (select count(*) from pg_freespace('fv_t')) as pages_the_map_knows_about, (select avail from pg_freespace('fv_t') where blkno = 0) as what_the_map_says_about_page_zero, (select upper - lower from page_header(get_raw_page('fv_t', 0))) as the_real_gap_in_page_zero"
3|3|1856|1812
```

The page header says the real gap in page 0 is 1812 bytes, and the map still says 1856. The difference is the 44 bytes our row took, and the boolean says what that means: the map is behind. A query that reports free space from `pg_freespace` is reporting what the last `vacuum` saw, which is the right thing for choosing a page and the wrong thing for measuring bloat. For measuring, [[large-tables]] uses `pgstattuple`, which reads every page.

## The visibility map is two bits a page

```console runnable
$ $Q -c "select * from pg_visibility_map_summary('fv_t')"
 all_visible | all_frozen 
-------------+------------
           2 |          0
(1 row)
```

Two of the three pages are marked all visible, and none is marked all frozen. The two pages are 1 and 2, because the `vacuum` in the last section set all three and then our insert cleared the bit for page 0.

```console runnable
$ $Q -c "select blkno, all_visible, all_frozen, pd_all_visible from pg_visibility('fv_t') order by blkno"
 blkno | all_visible | all_frozen | pd_all_visible 
-------+-------------+------------+----------------
     0 | f           | f          | f
     1 | t           | f          | t
     2 | t           | f          | t
(3 rows)
```

Page by page: page 0 lost the bit when we inserted into it, and pages 1 and 2 still have it. The first bit, `all_visible`, says every tuple on that page is visible to every transaction, which means a reader does not need to look at the page to know that what an index says about it is true. The second bit, `all_frozen`, says every tuple on it is frozen, which means a wraparound vacuum does not need to look at it either. The third column is not from the map at all.

```console runnable
$ $Q -c "select flags from page_header(get_raw_page('fv_t', 0))"
 flags 
-------
     1
(1 row)
```

That is the page header of page 0, and the flags are 1.

```console runnable
$ $Q -tAc "select 1 as pd_has_free_lines, 2 as pd_page_full, 4 as pd_all_visible, (select flags from page_header(get_raw_page('fv_t', 0))) as what_page_zero_has, (select flags & 4 from page_header(get_raw_page('fv_t', 0))) as the_all_visible_bit"
1|2|4|1|0
```

The page header has three flag bits, and the third of them is the same claim as the first bit of the visibility map, kept in the page so that a backend holding the page does not have to read the map to know. Page 0 has flags 1, which is the free lines bit the last vacuum left, and the all visible bit is not set, which agrees with `pg_visibility`. The two copies are kept in step by the same code, and `pg_check_visible` exists because a bug or a damaged page could put them out of step.

## A vacuum sets the bits

```console runnable
$ $Q -c "vacuum fv_t" && $Q -c "select * from pg_visibility_map_summary('fv_t')"
VACUUM
 all_visible | all_frozen 
-------------+------------
           3 |          0
(1 row)
```

```console runnable
$ $Q -c "select blkno, all_visible, all_frozen, pd_all_visible from pg_visibility('fv_t') order by blkno"
 blkno | all_visible | all_frozen | pd_all_visible 
-------+-------------+------------+----------------
     0 | t           | f          | t
     1 | t           | f          | t
     2 | t           | f          | t
(3 rows)
```

All three pages are all visible now, and the one `vacuum` did it. Nothing else can: the server cannot mark a page all visible without checking every tuple on it, and checking every tuple on it is what a vacuum does anyway.

```console runnable
$ $Q -tAc "select (select flags from page_header(get_raw_page('fv_t', 0))) as the_page_flags_now, (select flags & 4 from page_header(get_raw_page('fv_t', 0))) as the_all_visible_bit, (select flags & 1 from page_header(get_raw_page('fv_t', 0))) as the_free_lines_bit"
5|4|1
```

The page flags went from 1 to 5, which is the free lines bit plus 4, and 4 is the all visible bit. A page's own header and the map now agree.

## The plan that depends on it

This is why the map is worth a lesson. An index scan finds a row in the index and then has to visit the heap to check whether that row is visible to you, because the index does not carry transaction ids. An index only scan is the plan that skips the heap visit, and the only thing that makes it legal is a set bit in the visibility map.

```console runnable
$ $Q -c "create index fv_i on fv_t (id)" && $Q -tAc "select relname, relpages from pg_class where oid = 'fv_i'::regclass"
CREATE INDEX
fv_i|2
```

```console runnable
$ $Q -c "explain (analyze on, timing off, costs off, buffers off, summary off) select id from fv_t where id between 100 and 120"
                           QUERY PLAN                           
----------------------------------------------------------------
 Index Only Scan using fv_i on fv_t (actual rows=15.00 loops=1)
   Index Cond: ((id >= 100) AND (id <= 120))
   Heap Fetches: 0
   Index Searches: 1
(4 rows)
```

`Heap Fetches: 0`, which is the line to read in any index only scan. Fifteen rows came back from the index and the heap was not touched once, because the pages those rows live on are all marked all visible.

Now one update.

```console runnable
$ $Q -c "update fv_t set note = 'changed' where id = 101" && $Q -c "select blkno, all_visible, all_frozen, pd_all_visible from pg_visibility('fv_t') order by blkno"
UPDATE 1
 blkno | all_visible | all_frozen | pd_all_visible 
-------+-------------+------------+----------------
     0 | f           | f          | f
     1 | t           | f          | t
     2 | t           | f          | t
(3 rows)
```

Page 0 lost both bits, and so did the page header, because an update writes a new tuple and that tuple is not yet visible to everyone.

```console runnable
$ $Q -c "select * from pg_visibility_map_summary('fv_t')"
 all_visible | all_frozen 
-------------+------------
           2 |          0
(1 row)
```

```console runnable
$ $Q -c "explain (analyze on, timing off, costs off, buffers off, summary off) select id from fv_t where id between 100 and 120"
                           QUERY PLAN                           
----------------------------------------------------------------
 Index Only Scan using fv_i on fv_t (actual rows=15.00 loops=1)
   Index Cond: ((id >= 100) AND (id <= 120))
   Heap Fetches: 15
   Index Searches: 1
(4 rows)
```

The same plan, and `Heap Fetches: 15`. Nothing about the index changed and nothing about the query changed. One row on page 0 was updated, the bit for page 0 was cleared, and now every one of the fifteen rows in our range, all of which live on page 0, needs a heap visit to check visibility. This is the shape of the complaint that an index only scan "stopped working": it did not stop, it is fetching from the heap, and the reason is in the visibility map.

```console runnable
$ $Q -c "vacuum fv_t" && $Q -c "explain (analyze on, timing off, costs off, buffers off, summary off) select id from fv_t where id between 100 and 120"
VACUUM
                           QUERY PLAN                           
----------------------------------------------------------------
 Index Only Scan using fv_i on fv_t (actual rows=15.00 loops=1)
   Index Cond: ((id >= 100) AND (id <= 120))
   Heap Fetches: 0
   Index Searches: 1
(4 rows)
```

One `vacuum` and it is back to zero. In a table with autovacuum on, this is what autovacuum is doing for your index only scans, and it is why [[explain-and-the-planner]] treats a high heap fetch count on an index only scan as a sign that the table needs vacuuming more often rather than as a sign that the plan is wrong.

## Freezing sets the second bit

```console runnable
$ $Q -c "vacuum freeze fv_t" && $Q -c "select * from pg_visibility_map_summary('fv_t')"
VACUUM
 all_visible | all_frozen 
-------------+------------
           3 |          3
(1 row)
```

```console runnable
$ $Q -c "select blkno, all_visible, all_frozen from pg_visibility('fv_t') order by blkno"
 blkno | all_visible | all_frozen 
-------+-------------+------------
     0 | t           | t
     1 | t           | t
     2 | t           | t
(3 rows)
```

`vacuum freeze` ignores the age setting and freezes everything it can, and now both bits are set on all three pages. The second bit is the one a wraparound vacuum reads: a page that is all frozen contains no transaction id that could ever need rewriting, so an aggressive vacuum can skip it even though an aggressive vacuum is exactly the thing that cannot skip an ordinary all visible page.

```console runnable
$ $Q -tAc "select (select count(*) from pg_check_visible('fv_t')) as pages_wrongly_marked_visible, (select count(*) from pg_check_frozen('fv_t')) as pages_wrongly_marked_frozen"
0|0
```

Both check functions return the tuples the map is wrong about, and both return nothing, which is the answer you want. They are not cheap, because they read the whole table, and they exist for the case where you suspect the map rather than for routine monitoring.

## What a vacuum does with three pages

A `vacuum` reads the visibility map before it reads the table, and skips the pages it is allowed to skip. With three pages, all of them marked, you would expect it to read nothing.

```console runnable
$ $Q -c "vacuum (verbose) fv_t" 2>&1 | grep -v -E "avg read rate|buffer usage|WAL usage|system usage|removable cutoff|new relfrozenxid|index scan" | head -5
INFO:  vacuuming "postgres.public.fv_t"
pages: 0 removed, 3 remain, 3 scanned (100.00% of total), 0 eagerly scanned
tuples: 0 removed, 301 remain, 0 are dead but not yet removable
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
visibility map: 0 pages set all-visible, 0 pages set all-frozen (0 were all-visible)
```

It read all three. The reason is a threshold: the server skips a run of all visible pages only when the run is at least 32 pages long, because reading 31 pages in one sequential request is cheaper than seeking past them. Below that it reads everything. The rest of the report is worth reading too: no pages removed, 301 tuples remaining, none dead, nothing frozen because everything already was, and no bits set because they were all set.

The option that turns the skipping off entirely is there for the case where you do not trust the map.

```console runnable
$ $Q -c "vacuum (verbose, disable_page_skipping) fv_t" 2>&1 | grep -v -E "avg read rate|buffer usage|WAL usage|system usage|removable cutoff|new relfrozenxid|index scan" | head -5
INFO:  aggressively vacuuming "postgres.public.fv_t"
pages: 0 removed, 3 remain, 3 scanned (100.00% of total), 0 eagerly scanned
tuples: 0 removed, 301 remain, 0 are dead but not yet removable
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
visibility map: 0 pages set all-visible, 0 pages set all-frozen (0 were all-visible)
```

The word in the first line changed from vacuuming to aggressively vacuuming, which is the same mode a wraparound vacuum runs in, and the page count is the same because there was nothing to skip anyway.

## Throwing the map away

```console runnable
$ $Q -tAc "select pg_relation_size('fv_t', 'vm') as the_map_is_bytes" && $Q -c "select pg_truncate_visibility_map('fv_t')" && $Q -tAc "select pg_relation_size('fv_t', 'vm') as the_map_is_bytes_now"
8192
 pg_truncate_visibility_map 
----------------------------
 
(1 row)

0
```

`pg_truncate_visibility_map` returns nothing, which is why the cell is empty, and the fork is gone: zero bytes.

```console runnable
$ $Q -c "select * from pg_visibility_map_summary('fv_t')"
 all_visible | all_frozen 
-------------+------------
           0 |          0
(1 row)
```

The map now claims nothing about any page, which is the honest answer for a map that does not exist.

```console runnable
$ $Q -c "explain (analyze on, timing off, costs off, buffers off, summary off) select id from fv_t where id between 100 and 120"
                           QUERY PLAN                           
----------------------------------------------------------------
 Index Only Scan using fv_i on fv_t (actual rows=15.00 loops=1)
   Index Cond: ((id >= 100) AND (id <= 120))
   Heap Fetches: 15
   Index Searches: 1
(4 rows)
```

And the index only scan is back to fetching from the heap for every row. No data changed. The only thing we removed was a derived file of 8192 bytes.

```console runnable
$ $Q -c "vacuum fv_t" && $Q -c "select * from pg_visibility_map_summary('fv_t')"
VACUUM
 all_visible | all_frozen 
-------------+------------
           3 |          3
(1 row)
```

One `vacuum` rebuilt it, and it set both bits, because the tuples were already frozen from the earlier `vacuum freeze` and the vacuum checked them again. Throwing the map away costs you one full table scan and nothing else, which is also what the recovery procedure for a corrupt visibility map looks like.

```console runnable
$ $Q -tAc "select pg_relation_size('fv_t', 'vm') as the_map_is_back_to_bytes, 2 as bits_per_page, 8192 * 8 / 2 as pages_one_map_page_covers, 8192 * 8 / 2 * 8192 / 1024 / 1024 as megabytes_of_table_that_is"
8192|2|32768|256
```

The map holds two bits per page, so one page of it describes 32768 pages of table, which is 256 megabytes. A table under a quarter of a gigabyte has a one page visibility map, and reading that one page is how a vacuum decides what to read next.

## A table worth skipping

Three pages was too small for any of the skipping to show. Forty thousand rows is 217 pages.

```console runnable
$ $Q -c "create table fv_big (id int, note text) with (autovacuum_enabled = false)" -c "insert into fv_big select g, 'row ' || g from generate_series(1, 40000) g"
CREATE TABLE
INSERT 0 40000
```

```console runnable
$ $Q -tAc "select pg_relation_size('fv_big', 'main') / 8192 as pages_of_table, pg_relation_size('fv_big', 'fsm') / 8192 as pages_of_free_space_map, pg_relation_size('fv_big', 'vm') as bytes_of_visibility_map"
217|3|0
```

217 pages, a free space map of three pages again, and no visibility map because no `vacuum` has run.

```console runnable
$ $Q -c "vacuum freeze fv_big" && $Q -c "select * from pg_visibility_map_summary('fv_big')"
VACUUM
 all_visible | all_frozen 
-------------+------------
         217 |        217
(1 row)
```

Every page all visible and all frozen.

```console runnable
$ $Q -c "vacuum (verbose) fv_big" 2>&1 | grep -v -E "avg read rate|buffer usage|WAL usage|system usage|removable cutoff|new relfrozenxid|index scan" | head -5
INFO:  vacuuming "postgres.public.fv_big"
pages: 0 removed, 217 remain, 1 scanned (0.46% of total), 0 eagerly scanned
tuples: 0 removed, 40000 remain, 0 are dead but not yet removable
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
visibility map: 0 pages set all-visible, 0 pages set all-frozen (0 were all-visible)
```

One page scanned out of 217. That is the number this whole lesson has been walking towards: a `vacuum` of a 217 page table read one page, because the map told it the other 216 were all visible and none of them could contain anything a vacuum needs to do. The one page it did read is the last one, which a vacuum always visits because that is where truncation would start.

```console runnable
$ $Q -c "update fv_big set note = 'changed' where id = 1" && $Q -tAc "select (select count(*) from pg_visibility('fv_big') where not all_visible) as pages_no_longer_all_visible, (select count(*) from pg_visibility('fv_big') where not all_frozen) as pages_no_longer_all_frozen, (select count(*) from pg_visibility('fv_big')) as pages_in_all"
UPDATE 1
2|2|217
```

One update, and two pages lost both bits: the page the old version is on and the page the new version went to.

```console runnable
$ $Q -c "vacuum (verbose) fv_big" 2>&1 | grep -v -E "avg read rate|buffer usage|WAL usage|system usage|removable cutoff|new relfrozenxid|index scan" | head -5
INFO:  vacuuming "postgres.public.fv_big"
pages: 0 removed, 217 remain, 2 scanned (0.92% of total), 0 eagerly scanned
tuples: 1 removed, 40000 remain, 0 are dead but not yet removable
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
visibility map: 2 pages set all-visible, 1 pages set all-frozen (0 were all-visible)
```

Two pages scanned. The vacuum read exactly the pages whose bits were clear, found the dead tuple, removed it, and set the bits again on the way out.

```console runnable
$ $Q -c "vacuum (verbose, disable_page_skipping) fv_big" 2>&1 | grep -v -E "avg read rate|buffer usage|WAL usage|system usage|removable cutoff|new relfrozenxid|index scan" | head -5
INFO:  aggressively vacuuming "postgres.public.fv_big"
pages: 0 removed, 217 remain, 217 scanned (100.00% of total), 0 eagerly scanned
tuples: 0 removed, 40000 remain, 0 are dead but not yet removable
frozen: 0 pages from table (0.00% of total) had 0 tuples frozen
visibility map: 0 pages set all-visible, 0 pages set all-frozen (0 were all-visible)
```

With skipping disabled it reads all 217. On a table of this size the difference is nothing; on a table of fifty million pages that have not changed since last month, it is the difference between a vacuum that finishes and one that does not.

```console runnable
$ $Q -tAc "select 32 as the_run_of_pages_a_vacuum_will_skip, (select count(*) from pg_freespace('fv_t')) as pages_of_the_small_table, (select count(*) from pg_freespace('fv_big')) as pages_of_the_big_one"
32|3|217
```

The two tables side by side: the three page table could not benefit because of the 32 page threshold, and the 217 page table skipped 99.5 percent of itself.

The free space map of the big table has a tree with something in it.

```console runnable
$ $Q -c "select * from fsm_page_contents(get_raw_page('fv_big', 'fsm', 2))" | head -10
 fsm_page_contents 
-------------------
 0: 198           +
 1: 198           +
 3: 198           +
 7: 198           +
 15: 198          +
 31: 2            +
 32: 198          +
 63: 2            +
```

The path from the root slot down to the leaf slot for the last page, with 200 in every node, and 200 times 32 is 6400.

```console runnable
$ $Q -tAc "select (select count(*) from pg_freespace('fv_big') where avail = 0) as pages_with_nothing_free, (select count(*) from pg_freespace('fv_big') where avail > 0) as pages_with_something_free, (select max(avail) from pg_freespace('fv_big')) as the_most_any_page_has_free"
215|2|6336
```

215 pages have nothing free, two have something, and the largest free space is 6400 bytes. One of those two is the last page, where the rows ran out; the other is the page whose dead tuple the vacuum removed two sections ago.

## MySQL

InnoDB has neither of these files, and the reasons are different for each.

There is no free space map because free space is recorded inside the tablespace itself. Every tablespace has a header page and extent descriptor pages, and each extent descriptor carries a bitmap of its pages plus a list that threads partly free extents together, so the engine finds a page with room by walking structures that live in the same file as the data. None of it is exposed as rows.

```console runnable
$ mysql learner -e "drop table if exists fv_m1" > /dev/null 2>&1 && mysql learner -e "create table fv_m1 (id int primary key, note varchar(40)) engine = innodb" && mysql learner -e "insert into fv_m1 select g, concat('row ', g) from (with recursive s(g) as (select 1 union all select g + 1 from s where g < 400) select g from s) t" && echo "the same four hundred rows"
the same four hundred rows
```

```console runnable
$ mysql learner -t -e "select @@innodb_page_size as the_page_size, @@innodb_file_per_table as file_per_table, @@innodb_fill_factor as the_fill_factor"
+---------------+----------------+-----------------+
| the_page_size | file_per_table | the_fill_factor |
+---------------+----------------+-----------------+
|         16384 |              1 |             100 |
+---------------+----------------+-----------------+
```

The page size is 16384 and `innodb_fill_factor` is the same idea as `fillfactor` here, applied to index pages, with 100 meaning fill them.

```console runnable
$ mysql learner -e "analyze table fv_m1" > /dev/null && mysql learner -t -e "select table_name, data_length, index_length, data_free, table_rows from information_schema.tables where table_schema = 'learner' and table_name = 'fv_m1'"
+------------+-------------+--------------+-----------+------------+
| TABLE_NAME | DATA_LENGTH | INDEX_LENGTH | DATA_FREE | TABLE_ROWS |
+------------+-------------+--------------+-----------+------------+
| fv_m1      |       16384 |            0 |         0 |        400 |
+------------+-------------+--------------+-----------+------------+
```

`data_free` is the closest thing the engine will tell you, and for a small table in its own tablespace it is zero: it reports whole free extents, not free bytes inside pages.

```console runnable
$ mysql learner -e "delete from fv_m1 where id % 4 = 0" && mysql learner -e "analyze table fv_m1" > /dev/null && mysql learner -t -e "select data_length, data_free, table_rows from information_schema.tables where table_schema = 'learner' and table_name = 'fv_m1'"
+-------------+-----------+------------+
| DATA_LENGTH | DATA_FREE | TABLE_ROWS |
+-------------+-----------+------------+
|       16384 |         0 |        300 |
+-------------+-----------+------------+
```

A hundred rows deleted, an `analyze` run, and `data_free` is still zero while the data length has not moved either. There is nothing wrong with the reading. It is simply not a free space map: the space those hundred rows used is reusable and the view does not know it, because the view counts extents and the engine tracks the space inside a page in the page.

At the tablespace level there is a count, and the unit is an extent of a megabyte.

```console runnable
$ mysql learner -t -e "select file_type, extent_size, total_extents > 0 as it_counts_extents, free_extents <= total_extents as some_may_be_free from information_schema.files where file_name like '%ibdata1%'"
+------------+-------------+-------------------+------------------+
| FILE_TYPE  | EXTENT_SIZE | it_counts_extents | some_may_be_free |
+------------+-------------+-------------------+------------------+
| TABLESPACE |     1048576 |                 1 |                1 |
+------------+-------------+-------------------+------------------+
```

That is the system tablespace, with an extent size of 1048576 bytes, a positive number of extents and some of them free. Those are the only free space numbers in the engine that SQL can read, and they are per file rather than per page.

There is no visibility map either, and that is the deeper difference. This server keeps old row versions in the heap, so a page can be in a state where every version on it is visible to everyone, which is a fact worth recording. InnoDB overwrites the row in place and puts the old version in the undo log, so a page does not have that state to record. What it has instead is a transaction id on the record and, for a secondary index page, a maximum transaction id, which lets a covering index scan decide per page whether it can trust the index without visiting the clustered index.

```console runnable
$ mysql learner -t -e "select count(*) as tables_of_the_schema, (select count(*) from information_schema.tables where table_schema = 'information_schema' and (table_name like '%VISIB%' or table_name like '%FREE%')) as named_after_either_map from information_schema.tables where table_schema = 'information_schema'"
+----------------------+------------------------+
| tables_of_the_schema | named_after_either_map |
+----------------------+------------------------+
|                   78 |                      0 |
+----------------------+------------------------+
```

Seventy eight tables in the schema and not one with either map in its name.

The decision that corresponds to our heap fetch count is visible in `explain`, in the last column.

```console runnable
$ mysql learner -e "create index fv_m1_note on fv_m1 (note)" && mysql learner -N -e "explain select note from fv_m1 where note between 'row 100' and 'row 120'" | cut -f 5,7,12
range	fv_m1_note	Using where; Using index
```

`Using index` on a secondary index is the engine saying it answered from the index alone, which is exactly what an index only scan with no heap fetches is. There is no counter for how often it had to go to the clustered index anyway, and no map to look at when it does.

```console runnable
$ mysql learner -N -e "explain select id, note from fv_m1 where id between 100 and 120" | cut -f 5,7,12
range	PRIMARY	Using where
```

The same query shape on the primary key does not say `Using index`, because the primary key in InnoDB is the table: reading the clustered index is reading the row, so there is nothing to skip.

```console runnable
$ mysql learner -e "drop table fv_m1" && mysql learner -N -e "select count(*) as tables_of_mine_left from information_schema.innodb_tables where name like 'learner/fv_%'"
0
```

## SQLite

One file, one writer at a time, and both of our questions answered differently again.

```console runnable
$ cd /home/learner/lab/fv && rm -f fv.db && sqlite3 fv.db "create table fv_q (id integer primary key, note text)" "insert into fv_q select value, 'row ' || value from generate_series(1, 400)" && echo "the same four hundred rows again"
the same four hundred rows again
```

```console runnable
$ sqlite3 -table fv.db "select (select * from pragma_page_size) as page_size, (select * from pragma_page_count) as page_count, (select * from pragma_freelist_count) as freelist_count, (select * from pragma_auto_vacuum) as auto_vacuum"
+-----------+------------+----------------+-------------+
| page_size | page_count | freelist_count | auto_vacuum |
+-----------+------------+----------------+-------------+
| 4096      | 4          | 0              | 0           |
+-----------+------------+----------------+-------------+
```

Four pages, no free pages, and `auto_vacuum` off, which is the default.

```console runnable
$ sqlite3 -table fv.db "select pagetype, count(*) as pages, sum(pgsize) as bytes, sum(unused) as unused_bytes from dbstat group by pagetype order by pagetype"
+----------+-------+-------+--------------+
| pagetype | pages | bytes | unused_bytes |
+----------+-------+-------+--------------+
| internal | 1     | 4096  | 4076         |
| leaf     | 3     | 12288 | 6322         |
+----------+-------+-------+--------------+
```

`dbstat` reports one internal page and three leaves, with the unused bytes inside them. That is free space inside pages, and the only way the engine uses it is that an insert into a page with room puts the row there.

```console runnable
$ sqlite3 fv.db "delete from fv_q where id % 4 = 0" && sqlite3 -table fv.db "select (select * from pragma_page_count) as page_count, (select * from pragma_freelist_count) as freelist_count, (select sum(unused) from dbstat) as unused_bytes_in_the_schema"
+------------+----------------+----------------------------+
| page_count | freelist_count | unused_bytes_in_the_schema |
+------------+----------------+----------------------------+
| 4          | 0              | 11841                      |
+------------+----------------+----------------------------+
```

A quarter of the rows deleted and the page count has not changed and the free list is still empty. The unused bytes inside the pages went up by about 5500, which is the space those rows used, and it is reusable by an insert into the same page.

A page joins the free list only when it empties completely.

```console runnable
$ sqlite3 fv.db "delete from fv_q" && sqlite3 -table fv.db "select (select * from pragma_page_count) as page_count, (select * from pragma_freelist_count) as freelist_count, (select count(*) from dbstat) as pages_dbstat_can_see"
+------------+----------------+----------------------+
| page_count | freelist_count | pages_dbstat_can_see |
+------------+----------------+----------------------+
| 4          | 2              | 2                    |
+------------+----------------+----------------------+
```

Every row deleted, and now two pages are on the free list. Note the last column: `dbstat` can see two pages out of four, because it walks the schema and a free page belongs to no table. The free list is not a map of the file; it is a chain, and the head of it is in the file header.

```console runnable
$ od -An -tx1 -j 32 -N 8 fv.db && echo "bytes 32 to 39 of the file header"
 00 00 00 03 00 00 00 02
bytes 32 to 39 of the file header
```

Bytes 32 to 35 are the page number of the first free list trunk page, which is 3, and bytes 36 to 39 are the number of free pages, which is 2. That second number is exactly what `pragma freelist_count` returned. A free list page holds the numbers of the free pages after it and a pointer to the next trunk, so finding a free page is reading one page and taking a number off it.

The free list is reused by the next insert, and `vacuum` is what gives the space back to the file system.

```console runnable
$ sqlite3 fv.db "vacuum" && sqlite3 -table fv.db "select (select * from pragma_page_count) as page_count, (select * from pragma_freelist_count) as freelist_count"
+------------+----------------+
| page_count | freelist_count |
+------------+----------------+
| 2          | 0              |
+------------+----------------+
```

Four pages to two, and no free list, because `vacuum` in this engine rewrites the whole database into a new file with no free pages in it. That is `vacuum full` here, not `vacuum`, and the difference in name between the two engines is a reliable source of accidents.

For the other question, the engine's answer to "can I answer from the index alone" is in the query plan.

```console runnable
$ sqlite3 fv.db "insert into fv_q select value, 'row ' || value from generate_series(1, 400)" && sqlite3 fv.db "create index fv_i on fv_q (note)" && sqlite3 fv.db "explain query plan select note from fv_q where note between 'row 100' and 'row 120'"
QUERY PLAN
`--SEARCH fv_q USING COVERING INDEX fv_i (note>? AND note<?)
```

`USING COVERING INDEX` is the same claim as `Using index` in MySQL and as `Heap Fetches: 0` here, and it is decided purely by which columns the index holds. There is no visibility to check, because there is one writer and a reader sees a consistent snapshot of whole pages through the journal, so an index entry cannot be visible to one reader and not another.

```console runnable
$ sqlite3 fv.db "explain query plan select id, note from fv_q where id between 100 and 120"
QUERY PLAN
`--SEARCH fv_q USING INTEGER PRIMARY KEY (rowid>? AND rowid<?)
```

And a lookup by the integer primary key does not use the index at all, because in this engine the integer primary key is the row id and the table is sorted by it.

```console runnable
$ sqlite3 fv.db "pragma integrity_check" && rm -f fv.db && echo "and the file is gone"
ok
and the file is gone
```

## Clearing up

```console runnable
$ cd /home/learner/lab/fv && pg_ctl -D $D -m fast stop && rm -rf $D initdb.log lab.log && cd /home/learner/lab && rmdir /home/learner/lab/fv && echo "the cluster and the folder are gone"
waiting for server to shut down.... done
server stopped
the cluster and the folder are gone
```

```console runnable
$ pgrep -c postgres
9
[exit 0]
```

The nine processes the course cluster started with.

```quiz
id: q-fv-which-fork-when
question: "A table has just been loaded with four hundred rows and no vacuum has run. Which of the two maps exists?"
options:
  - text: "The free space map, because the insert path creates it; the visibility map waits for a vacuum"
    correct: true
    explain: "An insert that has to find a page is the thing that needs the free space map, so it is created while the rows go in. Nothing but a vacuum can set a bit in the visibility map, because setting one means checking every tuple on a page, so the _vm file does not exist until the first vacuum."
  - text: "Both, since initdb creates every fork of every relation"
    why: "A fork is created when something writes to it. pg_relation_size of a fork that has never been written is zero, and the file is not on disk."
  - text: "Neither, since both are maintained by vacuum"
    why: "Both are maintained by vacuum, but only one of them is created by it. The free space map was already three pages before the first vacuum in the lesson."
  - text: "The visibility map, because the rows are all visible as soon as the transaction commits"
    why: "They are, but nothing has recorded that. The bit says every tuple on the page is visible to everyone, and only a command that reads the page can claim it."
```

```quiz
id: q-fv-granularity
question: "pg_freespace reports 6816 bytes free on a page. Why is that number always a multiple of 32?"
options:
  - text: "The map stores one byte per page, and the byte is the free space divided by 32"
    correct: true
    explain: "A byte has 256 values and a page has 8192 bytes, so each step is 32 bytes. The value is rounded down, which is why the map never promises more room than there is."
  - text: "Tuples are aligned to 32 bytes, so free space comes in units of 32"
    why: "Tuples are aligned to 8 bytes, which is visible in the page lesson as the gap between the starts of two 34 byte tuples. The 32 here comes from the size of the map entry."
  - text: "The map rounds up to the next multiple of 32 to save space"
    why: "It rounds down. Rounding up would make the map promise room that is not there, and an insert would be sent to a page that cannot take the row."
  - text: "Postgres stores free space in units of the smallest possible tuple"
    why: "The smallest tuple is 24 bytes of header plus data, and nothing in the map refers to it. The unit is 8192 divided by 256."
```

```quiz
id: q-fv-tree
question: "What shape does one page of the free space map have?"
options:
  - text: "A binary tree of one byte entries where every parent holds the largest of its children, with 4096 leaves"
    correct: true
    explain: "A search for a page with a given amount of free space walks down from slot 0 and looks at one node per level, so the map answers in a few reads rather than in one read per page. fsm_page_contents prints the slots that are not zero, which is the path from the root to the leaves that have something."
  - text: "A flat array of one byte per page, read from the start until a page with enough room is found"
    why: "That is the obvious design and it would be linear in the size of the table. The entries are arranged as a tree precisely to avoid that."
  - text: "A list of the pages that have free space, in descending order of how much"
    why: "Keeping it sorted would mean rewriting it on every change. The tree gives the same answer without an ordering to maintain."
  - text: "One row per page in a system catalog, loaded into shared memory at startup"
    why: "It is a file beside the relation, read through the buffer cache like any other page. No catalog is involved, which is why pg_freespace needs an extension to read it."
```

```quiz
id: q-fv-stale
question: "A vacuum set page 0 to 1856 bytes free. One row of 44 bytes was then inserted into page 0. What does pg_freespace say about page 0?"
options:
  - text: "1856, because the map is a hint that an insert corrects only when a page turns out not to fit the row"
    correct: true
    explain: "A vacuum writes accurate values into the map. The insert path reads it, takes a page, and updates the entry only on failure. So pg_freespace tells you what the last vacuum saw, which is the right answer for choosing a page and the wrong one for measuring bloat."
  - text: "1812, since the insert updates the map as part of writing the row"
    why: "The page header says 1812, which is the real gap. The map was not touched, and the two disagree by exactly the size of the row."
  - text: "0, because any write to a page invalidates its entry"
    why: "Nothing invalidates an entry. A stale entry that is too large is corrected the next time an insert is sent there and the row does not fit."
  - text: "It errors, because the map and the page no longer agree"
    why: "Disagreement is the normal state. The map is allowed to be behind, and no reader checks it against the page."
```

```quiz
id: q-fv-two-bits
question: "What do the two bits of the visibility map say about a page?"
options:
  - text: "That every tuple on it is visible to every transaction, and that every tuple on it is frozen"
    correct: true
    explain: "The first bit is what lets a reader skip the heap, which is the whole basis of an index only scan. The second is what lets an aggressive vacuum skip the page, because a frozen page holds no transaction id that could ever need rewriting."
  - text: "That the page has free space, and that the page is full"
    why: "Those are two of the three page header flags, and they are about space rather than visibility. The free space question is the other map."
  - text: "That the page has been written since the last checkpoint, and since the last backup"
    why: "Neither is tracked per page. The log position in the page header is what recovery compares, and backups use the summaries directory."
  - text: "That the page is in the buffer cache, and that it is dirty"
    why: "Both are properties of a buffer rather than of a page on disk, and both live in shared memory. The map is a file."
```

```quiz
id: q-fv-heap-fetches
question: "An index only scan reported Heap Fetches: 0 yesterday and Heap Fetches: 15 today, with the same query and the same index. What changed?"
options:
  - text: "A page holding those rows was written to, which cleared its visibility map bit, so each row now needs a heap visit"
    correct: true
    explain: "One update is enough. The bit is per page, so updating one row on a page makes every index only scan over any row on that page fetch from the heap. A vacuum sets the bit again and the count goes back to zero."
  - text: "The index became bloated, so the scan has to check more entries"
    why: "The count of heap fetches is not about the index. It counts the rows whose page was not marked all visible."
  - text: "The planner switched to a different plan"
    why: "The plan line is the same in both readings: an index only scan on the same index. Only the heap fetch count moved."
  - text: "The statistics went stale, so the row estimate is wrong"
    why: "The estimate and the actual row count are unchanged. Heap fetches are counted at run time and have nothing to do with the estimate."
```

```quiz
id: q-fv-skipping
question: "A vacuum of a three page table whose every page is marked all visible scanned all three pages. Why?"
options:
  - text: "A vacuum skips a run of all visible pages only when the run is at least 32 pages long"
    correct: true
    explain: "Reading 31 pages in one sequential request is cheaper than seeking past them, so below the threshold the vacuum reads everything. The 217 page table in the same lesson scanned one page out of 217."
  - text: "An ordinary vacuum never skips pages; only an aggressive one does"
    why: "It is the other way round for the second bit. An ordinary vacuum skips all visible pages, and an aggressive one skips only all frozen ones."
  - text: "The bits were not really set, because pg_visibility reads the heap rather than the map"
    why: "pg_visibility reads the map, the summary counted three, and pg_check_visible found nothing wrong. The bits were set."
  - text: "The table has a toast table, so the vacuum had to read the main table anyway"
    why: "The toast table is vacuumed as a relation of its own, which is the second report in the verbose output. It does not change what the main table's vacuum reads."
```

```quiz
id: q-fv-truncate
question: "What happens when you run pg_truncate_visibility_map on a busy table?"
options:
  - text: "The fork is removed, every index only scan starts fetching from the heap, and the next vacuum rebuilds it with one full scan"
    correct: true
    explain: "Nothing is lost, because the map holds nothing that is not derivable from the heap. What it costs is the scan to rebuild it, plus the heap fetches in between. It is the recovery step for a map you suspect, not a tuning knob."
  - text: "The rows become invisible until the next vacuum"
    why: "Visibility is decided by the transaction ids in each tuple header. The map only says when a reader can avoid looking at them."
  - text: "It is refused while the table has an index, since an index only scan depends on the map"
    why: "It is allowed at any time. The scan keeps working and simply fetches from the heap for every row."
  - text: "The free space map goes with it, since both forks are rebuilt together"
    why: "Only the visibility map is removed. The free space map is a separate fork and the function names the one it touches."
```

```quiz
id: q-fv-other-engines
question: "Where do the other two engines keep the same two pieces of information?"
options:
  - text: "InnoDB keeps free space in extent descriptors inside the tablespace and has no visibility map, and SQLite chains whole free pages from the file header and has no visibility question"
    correct: true
    explain: "InnoDB's only SQL reading is a free extent count per file, with an extent of a megabyte, and a page cannot be all visible there because the old version of a row is in the undo log rather than in the page. SQLite puts a page on the free list only when it empties, with the trunk page number and the count in bytes 32 to 39 of the header, and has one writer, so an index entry cannot be visible to one reader and not another."
  - text: "Both keep a free space map per table, and neither tracks visibility"
    why: "Neither has a per table free space file. InnoDB's structures are inside the tablespace and SQLite's free list is one chain for the whole file."
  - text: "InnoDB keeps both in the buffer pool views, and SQLite keeps both in dbstat"
    why: "The buffer pool views describe the pages that happen to be in memory, and dbstat cannot even see a free page: it walks the schema, and a free page belongs to no table."
  - text: "Both answer the visibility question with a map, which is why a covering index scan works in all three"
    why: "A covering scan works in all three for different reasons. In InnoDB the index page carries a maximum transaction id, and in SQLite there is nothing to check."
```

## What to remember

Both maps are forks of the relation: files beside the main one with the same file number and `_fsm` or `_vm` after it, both derived, both maintained by `vacuum`.

The free space map is created by the insert path and exists as soon as a table has more than one page. The visibility map is created by the first `vacuum`, because nothing else can honestly set a bit in it.

The free space map holds one byte per page, which is the free space divided by 32, so every number it reports is a multiple of 32 and is rounded down.

It is a tree: parents hold the largest of their children, each page of it has 4096 leaves, and a search looks at one node per level rather than one byte per page.

The map is a hint, not an accounting. A `vacuum` writes accurate values; an insert corrects a value only when it finds the page cannot take the row. `pg_freespace` tells you what the last vacuum saw.

The visibility map holds two bits per page: all visible, which lets a reader skip the heap, and all frozen, which lets an aggressive vacuum skip the page. The first bit is also kept in the page header, as flag 4.

`Heap Fetches` on an index only scan is a reading of the visibility map. A table that is not vacuumed often enough has heap fetches on every index only scan, and the plan looks the same either way.

One page of the visibility map covers 32768 pages, which is 256 megabytes of table, so a vacuum reads one page to decide what to read next.

A vacuum skips a run of all visible pages only when the run is at least 32 pages long, which is why a three page table is always read whole.

`pg_truncate_visibility_map` throws the map away and costs one full table scan to rebuild. Nothing else is lost.

InnoDB has neither file: free space lives in extent descriptors inside the tablespace and the only SQL reading is a free extent count, and there is no visibility map because the old version of a row is in the undo log rather than in the page.

SQLite has a free list of whole pages chained from bytes 32 to 39 of the file header, no per page free space structure beyond the unused bytes `dbstat` reports, and no visibility question to answer because there is one writer.

## Practical tasks

```task
id: p-fv-freespace
title: "The free space map of a table of your own"
folder: /home/learner/lab/fv-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fv-t1
  cd /home/learner/lab/fv-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f forks.txt freespace.txt reuse.txt sums.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5492 with its socket in the task folder, autovacuum off and an empty log line prefix, with the log going to lab.log.
  2. In forks.txt print the port, install pg_freespacemap and pageinspect and print both names on one line, then create fv1_one with an integer and a text column with autovacuum disabled, insert one row, and print the size of its main fork, its free space map and its visibility map.
  3. Still in forks.txt create fv1_t the same way with fillfactor at 100, insert four hundred rows of an integer and a short text value, print the three fork sizes, then list the files in the database directory whose name starts with the relation file number with that number replaced by NNNNN.
  4. Finish forks.txt with a vacuum, the three fork sizes again, the file list again, and the three forks as page counts.
  5. In freespace.txt print how many pages the map knows about, the most any page has free and how many have nothing free, then a row per page with its free space, then the one page form for page 2 with its type, the granularity, a page over 256 and how many values are not a multiple of 32.
  6. Finish freespace.txt with how many lines the tree prints, the byte every line holds and how many leaf slots a map page has, then the whole contents of map page 2.
  7. In reuse.txt print the row count, delete every fourth row, print the map, vacuum, print the map again, insert one more row, then print where it landed and the row count. Finish with what the map still says about page 0, the real gap from the page header and a boolean that the map is behind.
  8. In sums.txt create fv1_big with autovacuum disabled, insert forty thousand rows, and print its pages, its map pages and how many pages one leaf covers. Then print how many pages have nothing free, how many have something and the most any page has, vacuum, print the same three again, print the byte the root holds, and finish with the first eight lines of map page 2. Stop the cluster, note that in sums.txt, and remove the data directory.
hints:
  - 'pg_relation_size takes a second argument naming the fork: main, fsm or vm'
  - 'The free space map is created by the insert path and the visibility map by the first vacuum, so one of them exists before you vacuum anything'
  - 'Every value the map reports is the stored byte times 32, so divide by 32 to get back the byte'
  - 'fsm_page_contents needs a raw page, and get_raw_page takes the fork name as its second argument'
solution: |
  cd /home/learner/lab/fv-t1
  W=/home/learner/lab/fv-t1
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5492 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5492 -d postgres"
  $Q -tAc "select current_setting('port')" > forks.txt
  $Q -c "create extension pg_freespacemap" -c "create extension pageinspect" > /dev/null
  $Q -tAc "select string_agg(extname, ' ' order by extname) as the_extensions from pg_extension where extname in ('pageinspect', 'pg_freespacemap')" >> forks.txt
  $Q -c "create table fv1_one (id int, note text) with (autovacuum_enabled = false)" -c "insert into fv1_one values (1, 'the only row')" >> forks.txt
  $Q -tAc "select pg_relation_size('fv1_one', 'main') as the_main_fork, pg_relation_size('fv1_one', 'fsm') as the_free_space_map, pg_relation_size('fv1_one', 'vm') as the_visibility_map" >> forks.txt
  $Q -c "create table fv1_t (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into fv1_t select g, 'row ' || g from generate_series(1, 400) g" >> forks.txt
  $Q -tAc "select pg_relation_size('fv1_t', 'main') as the_main_fork, pg_relation_size('fv1_t', 'fsm') as the_free_space_map, pg_relation_size('fv1_t', 'vm') as the_visibility_map" >> forks.txt
  R=$($Q -tAc "select relfilenode from pg_class where oid = 'fv1_t'::regclass")
  ls "$D/base/5" | grep "^$R" | sed "s/^$R/NNNNN/" >> forks.txt
  $Q -c "vacuum fv1_t" >> forks.txt
  $Q -tAc "select pg_relation_size('fv1_t', 'main') as the_main_fork, pg_relation_size('fv1_t', 'fsm') as the_free_space_map, pg_relation_size('fv1_t', 'vm') as the_visibility_map" >> forks.txt
  ls "$D/base/5" | grep "^$R" | sed "s/^$R/NNNNN/" >> forks.txt
  $Q -tAc "select pg_relation_size('fv1_t', 'main') / 8192 as pages_of_table, pg_relation_size('fv1_t', 'fsm') / 8192 as pages_of_free_space_map, pg_relation_size('fv1_t', 'vm') / 8192 as pages_of_visibility_map" >> forks.txt
  $Q -tAc "select count(*) as pages_the_map_knows_about, max(avail) as the_most_any_page_has_free, (select count(*) from pg_freespace('fv1_t') where avail = 0) as pages_with_nothing_free from pg_freespace('fv1_t')" > freespace.txt
  $Q -c "select blkno, avail from pg_freespace('fv1_t') order by blkno" >> freespace.txt
  $Q -tAc "select pg_freespace('fv1_t', 2) as the_one_page_form, pg_typeof(pg_freespace('fv1_t', 2)) as its_type, 32 as the_granularity, 8192 / 256 as which_is_a_page_over_256, (select count(*) from pg_freespace('fv1_t') where avail % 32 <> 0) as values_that_are_not_a_multiple_of_32" >> freespace.txt
  $Q -tAc "select (select count(*) from regexp_split_to_table(fsm_page_contents(get_raw_page('fv1_t', 'fsm', 2)), chr(10)) t where t <> '') as lines_the_tree_prints, (select avail / 32 from pg_freespace('fv1_t') where blkno = 2) as the_byte_every_line_holds, 4096 as leaf_slots_in_a_map_page" >> freespace.txt
  $Q -c "select * from fsm_page_contents(get_raw_page('fv1_t', 'fsm', 2))" >> freespace.txt
  $Q -tAc "select count(*) as rows_before from fv1_t" > reuse.txt
  $Q -c "delete from fv1_t where id % 4 = 0" >> reuse.txt
  $Q -c "select blkno, avail from pg_freespace('fv1_t') order by blkno" >> reuse.txt
  $Q -c "vacuum fv1_t" >> reuse.txt
  $Q -c "select blkno, avail from pg_freespace('fv1_t') order by blkno" >> reuse.txt
  $Q -c "insert into fv1_t values (1001, 'a row looking for a page')" >> reuse.txt
  $Q -tAc "select ctid::text as where_it_landed, (select count(*) from fv1_t) as rows_now from fv1_t where id = 1001" >> reuse.txt
  $Q -tAc "select (select avail from pg_freespace('fv1_t') where blkno = 0) as what_the_map_still_says, (select upper - lower from page_header(get_raw_page('fv1_t', 0))) as the_real_gap_in_the_page, (select avail from pg_freespace('fv1_t') where blkno = 0) > (select upper - lower from page_header(get_raw_page('fv1_t', 0))) as the_map_is_behind" >> reuse.txt
  $Q -c "create table fv1_big (id int, note text) with (autovacuum_enabled = false)" -c "insert into fv1_big select g, 'row ' || g from generate_series(1, 40000) g" > sums.txt
  $Q -tAc "select pg_relation_size('fv1_big', 'main') / 8192 as pages_of_table, pg_relation_size('fv1_big', 'fsm') / 8192 as pages_of_free_space_map, 4096 as pages_one_leaf_covers" >> sums.txt
  $Q -tAc "select (select count(*) from pg_freespace('fv1_big') where avail = 0) as pages_with_nothing_free, (select count(*) from pg_freespace('fv1_big') where avail > 0) as pages_with_something_free, (select max(avail) from pg_freespace('fv1_big')) as the_most_any_page_has_free" >> sums.txt
  $Q -c "vacuum fv1_big" >> sums.txt
  $Q -tAc "select (select count(*) from pg_freespace('fv1_big') where avail = 0) as pages_with_nothing_free_now, (select count(*) from pg_freespace('fv1_big') where avail > 0) as pages_with_something_free_now, (select max(avail) from pg_freespace('fv1_big')) as the_most_any_page_has_free_now" >> sums.txt
  $Q -tAc "select (select max(avail) from pg_freespace('fv1_big')) / 32 as the_byte_the_root_holds" >> sums.txt
  $Q -c "select * from fsm_page_contents(get_raw_page('fv1_big', 'fsm', 2))" | head -8 >> sums.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> sums.txt
  rm -rf pgd
checks:
  - name: "the three forks of a table"
    run: cd /home/learner/lab/fv-t1 && test -s forks.txt && cat forks.txt
    expect: |
      5492
      pageinspect pg_freespacemap
      CREATE TABLE
      INSERT 0 1
      8192|0|0
      CREATE TABLE
      INSERT 0 400
      24576|24576|0
      NNNNN
      NNNNN_fsm
      VACUUM
      24576|24576|8192
      NNNNN
      NNNNN_fsm
      NNNNN_vm
      3|3|1
  - name: "the free space map read two ways"
    run: cd /home/learner/lab/fv-t1 && test -s freespace.txt && cat freespace.txt
    expect: |
      3|6816|2
       blkno | avail 
      -------+-------
           0 |     0
           1 |     0
           2 |  6816
      (3 rows)

      6816|smallint|32|32|0
      14|213|4096
       fsm_page_contents 
      -------------------
       0: 213           +
       1: 213           +
       3: 213           +
       7: 213           +
       15: 213          +
       31: 213          +
       63: 213          +
       127: 213         +
       255: 213         +
       511: 213         +
       1023: 213        +
       2048: 213        +
       4097: 213        +
       fp_next_slot: 0  +

      (1 row)
  - name: "the space a vacuum gave back"
    run: cd /home/learner/lab/fv-t1 && test -s reuse.txt && cat reuse.txt
    expect: |
      400
      DELETE 100
       blkno | avail 
      -------+-------
           0 |     0
           1 |     0
           2 |  6816
      (3 rows)

      VACUUM
       blkno | avail 
      -------+-------
           0 |  1856
           1 |  1856
           2 |  7168
      (3 rows)

      INSERT 0 1
      (0,4)|301
      1856|1812|t
  - name: "the map of a table worth mapping"
    run: cd /home/learner/lab/fv-t1 && test -s sums.txt && cat sums.txt
    expect: |
      CREATE TABLE
      INSERT 0 40000
      217|3|4096
      217|0|0
      VACUUM
      216|1|6400
      200
       fsm_page_contents 
      -------------------
       0: 200           +
       1: 200           +
       3: 200           +
       7: 200           +
       15: 200          +
       32: 200          +
      the cluster is stopped
```

```task
id: p-fv-visibility
title: "The visibility map and what depends on it"
folder: /home/learner/lab/fv-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fv-t2
  cd /home/learner/lab/fv-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f bits.txt plans.txt frozen.txt skipping.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5493 with its socket in the task folder, autovacuum off and an empty log line prefix, with the log going to lab.log.
  2. In bits.txt print the port, install pg_visibility and pageinspect, and print how many functions the first one brought. Then create fv2_t with an integer and a text column, autovacuum disabled and fillfactor at 100, insert four hundred rows, and print its page count and the size of its visibility map.
  3. Still in bits.txt print the map summary before any vacuum, vacuum, print the map size and the summary again, then a row per page with both bits and the page header copy, and finish with the three page header flag values, what page 0 has and a boolean that the all visible bit is set.
  4. In plans.txt create an index on the integer column, then print an analyzed plan for a range of twenty one rows with timing, costs, buffers and the summary off.
  5. Still in plans.txt update one row in that range, print how many pages are no longer all visible and how many there are, print the same plan again, vacuum, and print the plan a third time.
  6. In frozen.txt run a freezing vacuum, print the summary and a row per page with both bits, then the counts of pages the two check functions disagree with.
  7. Finish frozen.txt with the size of the map, throw the map away, print the size again, print the summary, print the plan once more, vacuum, and print the summary a last time.
  8. In skipping.txt create fv2_big with autovacuum disabled, insert forty thousand rows, print its page count and the size of its visibility map, run a freezing vacuum and print the summary. Then print the page line of a verbose vacuum, of a verbose vacuum with page skipping disabled, and of a verbose vacuum of the small table. Finish with the run of pages a vacuum will skip beside the page counts of both tables, then how many pages one map page covers, how many megabytes of table that is and the size of the big table map. Stop the cluster, note that in skipping.txt, and remove the data directory.
hints:
  - 'pg_visibility_map_summary counts the two bits over the whole table, and pg_visibility gives a row per page'
  - 'The heap fetch count of an index only scan is the reading of the visibility map, so it moves when a bit is cleared'
  - 'A verbose vacuum writes its report as INFO lines, so merge standard error and keep the line starting with the word pages'
  - 'The page skipping threshold means a table of three pages is always read whole while a table of two hundred is not'
solution: |
  cd /home/learner/lab/fv-t2
  W=/home/learner/lab/fv-t2
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5493 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5493 -d postgres"
  $Q -tAc "select current_setting('port')" > bits.txt
  $Q -c "create extension pg_visibility" -c "create extension pageinspect" > /dev/null
  $Q -tAc "select count(*) as functions_of_the_extension from pg_proc where pronamespace = 'public'::regnamespace and (proname like 'pg_visibility%' or proname like 'pg_check_%' or proname like 'pg_truncate_%')" >> bits.txt
  $Q -c "create table fv2_t (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into fv2_t select g, 'row ' || g from generate_series(1, 400) g" >> bits.txt
  $Q -tAc "select pg_relation_size('fv2_t', 'main') / 8192 as pages_of_table, pg_relation_size('fv2_t', 'vm') as bytes_of_visibility_map" >> bits.txt
  $Q -c "select * from pg_visibility_map_summary('fv2_t')" >> bits.txt
  $Q -c "vacuum fv2_t" >> bits.txt
  $Q -tAc "select pg_relation_size('fv2_t', 'vm') as bytes_of_visibility_map_now" >> bits.txt
  $Q -c "select * from pg_visibility_map_summary('fv2_t')" >> bits.txt
  $Q -c "select blkno, all_visible, all_frozen, pd_all_visible from pg_visibility('fv2_t') order by blkno" >> bits.txt
  $Q -tAc "select 1 as pd_has_free_lines, 2 as pd_page_full, 4 as pd_all_visible, (select flags from page_header(get_raw_page('fv2_t', 0))) as what_page_zero_has, (select (flags & 4) <> 0 from page_header(get_raw_page('fv2_t', 0))) as the_bit_is_set" >> bits.txt
  $Q -c "create index fv2_i on fv2_t (id)" > plans.txt
  $Q -c "explain (analyze on, timing off, costs off, buffers off, summary off) select id from fv2_t where id between 100 and 120" >> plans.txt
  $Q -c "update fv2_t set note = 'changed' where id = 101" >> plans.txt
  $Q -tAc "select (select count(*) from pg_visibility('fv2_t') where not all_visible) as pages_no_longer_all_visible, (select count(*) from pg_visibility('fv2_t')) as pages_in_all" >> plans.txt
  $Q -c "explain (analyze on, timing off, costs off, buffers off, summary off) select id from fv2_t where id between 100 and 120" >> plans.txt
  $Q -c "vacuum fv2_t" >> plans.txt
  $Q -c "explain (analyze on, timing off, costs off, buffers off, summary off) select id from fv2_t where id between 100 and 120" >> plans.txt
  $Q -c "vacuum freeze fv2_t" > frozen.txt
  $Q -c "select * from pg_visibility_map_summary('fv2_t')" >> frozen.txt
  $Q -c "select blkno, all_visible, all_frozen from pg_visibility('fv2_t') order by blkno" >> frozen.txt
  $Q -tAc "select (select count(*) from pg_check_visible('fv2_t')) as pages_wrongly_marked_visible, (select count(*) from pg_check_frozen('fv2_t')) as pages_wrongly_marked_frozen" >> frozen.txt
  $Q -tAc "select pg_relation_size('fv2_t', 'vm') as the_map_is_bytes" >> frozen.txt
  $Q -c "select pg_truncate_visibility_map('fv2_t')" >> frozen.txt
  $Q -tAc "select pg_relation_size('fv2_t', 'vm') as the_map_is_bytes_now" >> frozen.txt
  $Q -c "select * from pg_visibility_map_summary('fv2_t')" >> frozen.txt
  $Q -c "explain (analyze on, timing off, costs off, buffers off, summary off) select id from fv2_t where id between 100 and 120" >> frozen.txt
  $Q -c "vacuum fv2_t" >> frozen.txt
  $Q -c "select * from pg_visibility_map_summary('fv2_t')" >> frozen.txt
  $Q -c "create table fv2_big (id int, note text) with (autovacuum_enabled = false)" -c "insert into fv2_big select g, 'row ' || g from generate_series(1, 40000) g" > skipping.txt
  $Q -tAc "select pg_relation_size('fv2_big', 'main') / 8192 as pages_of_table, pg_relation_size('fv2_big', 'vm') as bytes_of_visibility_map" >> skipping.txt
  $Q -c "vacuum freeze fv2_big" >> skipping.txt
  $Q -c "select * from pg_visibility_map_summary('fv2_big')" >> skipping.txt
  $Q -c "vacuum (verbose) fv2_big" 2>&1 | grep -E "^pages:" >> skipping.txt
  $Q -c "vacuum (verbose, disable_page_skipping) fv2_big" 2>&1 | grep -E "^pages:" >> skipping.txt
  $Q -c "vacuum (verbose) fv2_t" 2>&1 | grep -E "^pages:" >> skipping.txt
  $Q -tAc "select 32 as the_run_of_pages_a_vacuum_will_skip, (select count(*) from pg_visibility('fv2_t')) as pages_of_the_small_table, (select count(*) from pg_visibility('fv2_big')) as pages_of_the_big_one" >> skipping.txt
  $Q -tAc "select 8192 * 8 / 2 as pages_one_map_page_covers, 8192 * 8 / 2 * 8192 / 1024 / 1024 as megabytes_of_table_that_is, pg_relation_size('fv2_big', 'vm') as the_map_of_the_big_table_is_bytes" >> skipping.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> skipping.txt
  rm -rf pgd
checks:
  - name: "the two bits of every page"
    run: cd /home/learner/lab/fv-t2 && test -s bits.txt && cat bits.txt
    expect: |
      5493
      8
      CREATE TABLE
      INSERT 0 400
      3|0
       all_visible | all_frozen 
      -------------+------------
                 0 |          0
      (1 row)

      VACUUM
      8192
       all_visible | all_frozen 
      -------------+------------
                 3 |          0
      (1 row)

       blkno | all_visible | all_frozen | pd_all_visible 
      -------+-------------+------------+----------------
           0 | t           | f          | t
           1 | t           | f          | t
           2 | t           | f          | t
      (3 rows)

      1|2|4|4|t
  - name: "the plan that depends on them"
    run: cd /home/learner/lab/fv-t2 && test -s plans.txt && cat plans.txt
    expect: |
      CREATE INDEX
                                  QUERY PLAN                            
      ------------------------------------------------------------------
       Index Only Scan using fv2_i on fv2_t (actual rows=21.00 loops=1)
         Index Cond: ((id >= 100) AND (id <= 120))
         Heap Fetches: 0
         Index Searches: 1
      (4 rows)

      UPDATE 1
      2|3
                                  QUERY PLAN                            
      ------------------------------------------------------------------
       Index Only Scan using fv2_i on fv2_t (actual rows=21.00 loops=1)
         Index Cond: ((id >= 100) AND (id <= 120))
         Heap Fetches: 22
         Index Searches: 1
      (4 rows)

      VACUUM
                                  QUERY PLAN                            
      ------------------------------------------------------------------
       Index Only Scan using fv2_i on fv2_t (actual rows=21.00 loops=1)
         Index Cond: ((id >= 100) AND (id <= 120))
         Heap Fetches: 0
         Index Searches: 1
      (4 rows)
  - name: "freezing and throwing the map away"
    run: cd /home/learner/lab/fv-t2 && test -s frozen.txt && cat frozen.txt
    expect: |
      VACUUM
       all_visible | all_frozen 
      -------------+------------
                 3 |          3
      (1 row)

       blkno | all_visible | all_frozen 
      -------+-------------+------------
           0 | t           | t
           1 | t           | t
           2 | t           | t
      (3 rows)

      0|0
      8192
       pg_truncate_visibility_map 
      ----------------------------

      (1 row)

      0
       all_visible | all_frozen 
      -------------+------------
                 0 |          0
      (1 row)

                                  QUERY PLAN                            
      ------------------------------------------------------------------
       Index Only Scan using fv2_i on fv2_t (actual rows=21.00 loops=1)
         Index Cond: ((id >= 100) AND (id <= 120))
         Heap Fetches: 21
         Index Searches: 1
      (4 rows)

      VACUUM
       all_visible | all_frozen 
      -------------+------------
                 3 |          3
      (1 row)
  - name: "what a vacuum skipped"
    run: cd /home/learner/lab/fv-t2 && test -s skipping.txt && cat skipping.txt
    expect: |
      CREATE TABLE
      INSERT 0 40000
      217|0
      VACUUM
       all_visible | all_frozen 
      -------------+------------
               217 |        217
      (1 row)

      pages: 0 removed, 217 remain, 1 scanned (0.46% of total), 0 eagerly scanned
      pages: 0 removed, 0 remain, 0 scanned (100.00% of total), 0 eagerly scanned
      pages: 0 removed, 217 remain, 217 scanned (100.00% of total), 0 eagerly scanned
      pages: 0 removed, 0 remain, 0 scanned (100.00% of total), 0 eagerly scanned
      pages: 0 removed, 3 remain, 3 scanned (100.00% of total), 0 eagerly scanned
      pages: 0 removed, 0 remain, 0 scanned (100.00% of total), 0 eagerly scanned
      32|3|217
      32768|256|8192
      the cluster is stopped
```

```task
id: p-fv-engines
title: "The same two questions in the other two engines"
folder: /home/learner/lab/fv-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fv-t3
  cd /home/learner/lab/fv-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f innodb.txt sqlite.txt covering.txt compare.txt initdb.log lab.log fv3.db
  mysql learner -e "drop table if exists fv3_m1" > /dev/null 2>&1
goal: |
  1. In innodb.txt print the InnoDB page size, the fill factor and whether tables get a tablespace of their own, then create fv3_m1 with an integer primary key and a short string column in InnoDB and insert four hundred rows.
  2. Still in innodb.txt analyze the table and print its name, data length, index length, free space and row count from the information schema, then delete every fourth row, analyze again, and print the data length, the free space and the row count.
  3. Finish innodb.txt with the file type, the extent size and two booleans about the extents of the system tablespace, then the number of tables in the information schema beside how many of them are named after either map, then the access type, the key and the extra column of a plan over the string column and of a plan over the primary key, then drop the table and print a count proving nothing of yours is left.
  4. In sqlite.txt create fv3.db with a table of an integer primary key and a text column, insert four hundred rows, and print the page size, the page count, the free list count and the auto vacuum setting.
  5. Still in sqlite.txt print a row per page type with the page count, the bytes and the unused bytes, then delete every fourth row and print the page count, the free list count and the unused bytes in the schema.
  6. Finish sqlite.txt by deleting every row and printing the page count, the free list count and how many pages dbstat can see, then bytes 32 to 39 of the file in hexadecimal, then vacuum and print the page count and the free list count again.
  7. In covering.txt insert the four hundred rows again, create an index on the text column, and print the query plan of a range over that column and of a range over the primary key. Then print the page size times the page count beside the free list count, the size of the file in bytes, the integrity check, and a line proving the file is gone after you remove it.
  8. In compare.txt make a cluster of your own on port 5494 the same way as before, install pg_freespacemap and pg_visibility, create fv3_t with four hundred rows and run a freezing vacuum. Print the size of both maps, how many pages the first covers and how many the second calls frozen, then how many pages one visibility map page covers, how many megabytes that is, how many pages one free space leaf covers and the free space granularity. Finish with a three row table naming each engine, where its free space is recorded, what says a page is visible and what SQL can read. Stop the cluster, note that in compare.txt, and remove the data directory.
hints:
  - 'The MySQL client needs a database argument, and cut on the explain output keeps the columns you want without the rest'
  - 'A page joins the SQLite free list only when it empties completely, so deleting a quarter of the rows changes nothing but the unused bytes'
  - 'Bytes 32 to 35 of a SQLite file are the first free list trunk page and bytes 36 to 39 are the number of free pages'
  - 'Use the values keyword to build the comparison table so that every row is one line of the statement'
solution: |
  cd /home/learner/lab/fv-t3
  mysql learner -N -e "select @@innodb_page_size as the_page_size, @@innodb_fill_factor as the_fill_factor, @@innodb_file_per_table as file_per_table" > innodb.txt
  mysql learner -e "create table fv3_m1 (id int primary key, note varchar(40)) engine = innodb"
  mysql learner -e "insert into fv3_m1 select g, concat('row ', g) from (with recursive s(g) as (select 1 union all select g + 1 from s where g < 400) select g from s) t"
  mysql learner -e "analyze table fv3_m1" > /dev/null
  mysql learner -t -e "select table_name, data_length, index_length, data_free, table_rows from information_schema.tables where table_schema = 'learner' and table_name = 'fv3_m1'" >> innodb.txt
  mysql learner -e "delete from fv3_m1 where id % 4 = 0"
  mysql learner -e "analyze table fv3_m1" > /dev/null
  mysql learner -t -e "select data_length, data_free, table_rows from information_schema.tables where table_schema = 'learner' and table_name = 'fv3_m1'" >> innodb.txt
  mysql learner -t -e "select file_type, extent_size, total_extents > 0 as it_counts_extents, free_extents <= total_extents as some_may_be_free from information_schema.files where file_name like '%ibdata1%'" >> innodb.txt
  mysql learner -N -e "select count(*) as tables_of_the_schema, (select count(*) from information_schema.tables where table_schema = 'information_schema' and (table_name like '%VISIB%' or table_name like '%FREE%')) as named_after_either_map from information_schema.tables where table_schema = 'information_schema'" >> innodb.txt
  mysql learner -e "create index fv3_m1_note on fv3_m1 (note)"
  mysql learner -N -e "explain select note from fv3_m1 where note between 'row 100' and 'row 120'" | cut -f 5,7,12 >> innodb.txt
  mysql learner -N -e "explain select id, note from fv3_m1 where id between 100 and 120" | cut -f 5,7,12 >> innodb.txt
  mysql learner -e "drop table fv3_m1"
  mysql learner -N -e "select count(*) as tables_of_mine_left from information_schema.innodb_tables where name like 'learner/fv3_%'" >> innodb.txt
  sqlite3 fv3.db "create table fv3_q (id integer primary key, note text)" "insert into fv3_q select value, 'row ' || value from generate_series(1, 400)"
  sqlite3 -table fv3.db "select (select * from pragma_page_size) as page_size, (select * from pragma_page_count) as page_count, (select * from pragma_freelist_count) as freelist_count, (select * from pragma_auto_vacuum) as auto_vacuum" > sqlite.txt
  sqlite3 -table fv3.db "select pagetype, count(*) as pages, sum(pgsize) as bytes, sum(unused) as unused_bytes from dbstat group by pagetype order by pagetype" >> sqlite.txt
  sqlite3 fv3.db "delete from fv3_q where id % 4 = 0"
  sqlite3 -table fv3.db "select (select * from pragma_page_count) as page_count, (select * from pragma_freelist_count) as freelist_count, (select sum(unused) from dbstat) as unused_bytes_in_the_schema" >> sqlite.txt
  sqlite3 fv3.db "delete from fv3_q"
  sqlite3 -table fv3.db "select (select * from pragma_page_count) as page_count, (select * from pragma_freelist_count) as freelist_count, (select count(*) from dbstat) as pages_dbstat_can_see" >> sqlite.txt
  od -An -tx1 -j 32 -N 8 fv3.db >> sqlite.txt
  sqlite3 fv3.db "vacuum"
  sqlite3 -table fv3.db "select (select * from pragma_page_count) as page_count, (select * from pragma_freelist_count) as freelist_count" >> sqlite.txt
  sqlite3 fv3.db "insert into fv3_q select value, 'row ' || value from generate_series(1, 400)"
  sqlite3 fv3.db "create index fv3_i on fv3_q (note)"
  sqlite3 fv3.db "explain query plan select note from fv3_q where note between 'row 100' and 'row 120'" > covering.txt
  sqlite3 fv3.db "explain query plan select id, note from fv3_q where id between 100 and 120" >> covering.txt
  sqlite3 -table fv3.db "select (select * from pragma_page_size) * (select * from pragma_page_count) as the_pages_come_to, (select * from pragma_freelist_count) as freelist_count" >> covering.txt
  stat -c "%s the file is bytes" fv3.db >> covering.txt
  sqlite3 fv3.db "pragma integrity_check" >> covering.txt
  rm -f fv3.db
  if [ -f fv3.db ]; then echo "still here" >> covering.txt; else echo "and the file is gone" >> covering.txt; fi
  W=/home/learner/lab/fv-t3
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5494 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5494 -d postgres"
  $Q -tAc "select current_setting('port')" > compare.txt
  $Q -c "create extension pg_freespacemap" -c "create extension pg_visibility" > /dev/null
  $Q -c "create table fv3_t (id int, note text) with (autovacuum_enabled = false, fillfactor = 100)" -c "insert into fv3_t select g, 'row ' || g from generate_series(1, 400) g" >> compare.txt
  $Q -c "vacuum freeze fv3_t" >> compare.txt
  $Q -tAc "select pg_relation_size('fv3_t', 'fsm') as the_free_space_map, pg_relation_size('fv3_t', 'vm') as the_visibility_map, (select count(*) from pg_freespace('fv3_t')) as pages_the_first_map_covers, (select all_frozen from pg_visibility_map_summary('fv3_t')) as pages_the_second_calls_frozen" >> compare.txt
  $Q -tAc "select 32768 as pages_one_visibility_map_page_covers, 32768 * 8192 / 1024 / 1024 as megabytes_of_table_that_is, 4096 as pages_one_free_space_leaf_covers, 32 as the_free_space_granularity" >> compare.txt
  $Q -c "select * from (values ('postgres', 'a map fork per table', 'two bits per page', 'pg_freespace and pg_visibility'), ('mysql', 'extent descriptors in the tablespace', 'nothing, the record has the xid', 'a free extent count only'), ('sqlite', 'a freelist chained in the file', 'nothing, one writer at a time', 'pragma freelist_count')) t(engine, where_the_free_space_is, what_says_a_page_is_visible, readable_with_sql)" >> compare.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  echo "the cluster is stopped" >> compare.txt
  rm -rf pgd
checks:
  - name: "where InnoDB keeps the same answers"
    run: cd /home/learner/lab/fv-t3 && test -s innodb.txt && cat innodb.txt
    expect: |
      16384	100	1
      +------------+-------------+--------------+-----------+------------+
      | TABLE_NAME | DATA_LENGTH | INDEX_LENGTH | DATA_FREE | TABLE_ROWS |
      +------------+-------------+--------------+-----------+------------+
      | fv3_m1     |       16384 |            0 |         0 |        400 |
      +------------+-------------+--------------+-----------+------------+
      +-------------+-----------+------------+
      | DATA_LENGTH | DATA_FREE | TABLE_ROWS |
      +-------------+-----------+------------+
      |       16384 |         0 |        300 |
      +-------------+-----------+------------+
      +------------+-------------+-------------------+------------------+
      | FILE_TYPE  | EXTENT_SIZE | it_counts_extents | some_may_be_free |
      +------------+-------------+-------------------+------------------+
      | TABLESPACE |     1048576 |                 1 |                1 |
      +------------+-------------+-------------------+------------------+
      78	0
      range	fv3_m1_note	Using where; Using index
      range	PRIMARY	Using where
      0
  - name: "the free list of a SQLite file"
    run: cd /home/learner/lab/fv-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      +-----------+------------+----------------+-------------+
      | page_size | page_count | freelist_count | auto_vacuum |
      +-----------+------------+----------------+-------------+
      | 4096      | 4          | 0              | 0           |
      +-----------+------------+----------------+-------------+
      +----------+-------+-------+--------------+
      | pagetype | pages | bytes | unused_bytes |
      +----------+-------+-------+--------------+
      | internal | 1     | 4096  | 4076         |
      | leaf     | 3     | 12288 | 6319         |
      +----------+-------+-------+--------------+
      +------------+----------------+----------------------------+
      | page_count | freelist_count | unused_bytes_in_the_schema |
      +------------+----------------+----------------------------+
      | 4          | 0              | 11838                      |
      +------------+----------------+----------------------------+
      +------------+----------------+----------------------+
      | page_count | freelist_count | pages_dbstat_can_see |
      +------------+----------------+----------------------+
      | 4          | 2              | 2                    |
      +------------+----------------+----------------------+
       00 00 00 03 00 00 00 02
      +------------+----------------+
      | page_count | freelist_count |
      +------------+----------------+
      | 2          | 0              |
      +------------+----------------+
  - name: "a covering scan in the other engine"
    run: cd /home/learner/lab/fv-t3 && test -s covering.txt && cat covering.txt
    expect: |
      QUERY PLAN
      `--SEARCH fv3_q USING COVERING INDEX fv3_i (note>? AND note<?)
      QUERY PLAN
      `--SEARCH fv3_q USING INTEGER PRIMARY KEY (rowid>? AND rowid<?)
      +-------------------+----------------+
      | the_pages_come_to | freelist_count |
      +-------------------+----------------+
      | 28672             | 0              |
      +-------------------+----------------+
      28672 the file is bytes
      ok
      and the file is gone
  - name: "the three engines side by side"
    run: cd /home/learner/lab/fv-t3 && test -s compare.txt && cat compare.txt
    expect: |
      5494
      CREATE TABLE
      INSERT 0 400
      VACUUM
      24576|8192|3|3
      32768|256|4096|32
        engine  |       where_the_free_space_is        |   what_says_a_page_is_visible   |       readable_with_sql        
      ----------+--------------------------------------+---------------------------------+--------------------------------
       postgres | a map fork per table                 | two bits per page               | pg_freespace and pg_visibility
       mysql    | extent descriptors in the tablespace | nothing, the record has the xid | a free extent count only
       sqlite   | a freelist chained in the file       | nothing, one writer at a time   | pragma freelist_count
      (3 rows)

      the cluster is stopped
```
