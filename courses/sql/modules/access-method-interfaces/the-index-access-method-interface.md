---
id: the-index-access-method-interface
title: "The index access method interface"
objective: "Walk the functions an index access method implements, from build through scan to vacuum."
objectives:
  - "Read what a method declares about itself, per method, per index and per column."
  - "Follow one condition through cost estimation, a scan and a vacuum in four different methods."
  - "Say what an operator class supplies and why a method without one cannot index anything."
  - "Compare index types in the other two engines with this interface."
---
An index access method is a set of callbacks too, and unlike the table interface of the previous lesson it has six implementations in this build. That makes it the better interface to read: you can see the same declaration answered six different ways, and the differences are not cosmetic. One method can order rows and five cannot. One can enforce uniqueness and five cannot. Two can return a row's value without visiting the table and four cannot.

The six methods themselves are the subject of [[the-other-index-types]]; this lesson is about the interface they answer, and the next one reads their internals. The interface has three parts, and this lesson walks all three. The first is the set of properties the method declares about itself, which the planner reads before it builds a path. The second is the functions the method implements: build an index, insert into it, open a scan, return the next row or a whole bitmap, remove dead entries during a vacuum, and estimate the cost of using it. The third is the part that is not in the method at all: the operator classes, which say which operators the method can answer and which support functions it may call for a given data type. A method with no operator classes cannot index anything, and the last section of this lesson registers one to prove it.

## The lab

A cluster of its own, with one table of twenty thousand rows and four columns indexed four different ways.

```console runnable
$ cd /home/learner/lab && rm -rf iam && mkdir -p iam && cd iam && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5605" "unix_socket_directories = '/home/learner/lab/iam'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/iam -p 5605 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select current_setting('port') as the_port, version() like 'PostgreSQL 18%' as eighteen"
5605|t
```

## Six handlers, one return type

The methods are catalogue rows, the same as the single table method, and the handler is a function.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select amname, amhandler::regproc as handler, pg_get_function_result(amhandler) as returns from pg_am where amtype = 'i' order by amname"
 amname |   handler   |     returns      
--------+-------------+------------------
 brin   | brinhandler | index_am_handler
 btree  | bthandler   | index_am_handler
 gin    | ginhandler  | index_am_handler
 gist   | gisthandler | index_am_handler
 hash   | hashhandler | index_am_handler
 spgist | spghandler  | index_am_handler
(6 rows)
```

Six rows, six handler functions, and all six return `index_am_handler`. That return type is the declaration: a C function that returns it is an index access method handler, and what it actually returns at run time is a structure of function pointers and flags. The flags are the properties the next section reads; the pointers are the callbacks the sections after that exercise.

## What a method says about itself

Before the planner can cost a path it has to know what the method is capable of. That is not documentation, it is data: one function per question, answered by the method's own flags.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select amname, pg_indexam_has_property(oid, 'can_order') as can_order, pg_indexam_has_property(oid, 'can_unique') as can_unique, pg_indexam_has_property(oid, 'can_multi_col') as can_multi_col, pg_indexam_has_property(oid, 'can_exclude') as can_exclude, pg_indexam_has_property(oid, 'can_include') as can_include from pg_am where amtype = 'i' order by amname"
 amname | can_order | can_unique | can_multi_col | can_exclude | can_include 
--------+-----------+------------+---------------+-------------+-------------
 brin   | f         | f          | t             | f           | f
 btree  | t         | t          | t             | t           | t
 gin    | f         | f          | t             | f           | f
 gist   | f         | f          | t             | t           | t
 hash   | f         | f          | f             | t           | f
 spgist | f         | f          | f             | t           | t
(6 rows)
```

Read the columns rather than the rows. `can_order` is whether a scan of the index returns rows in a useful order, and only the B-tree says yes. `can_unique` is whether the method can enforce a unique constraint, and again only the B-tree. `can_multi_col` is whether an index may have more than one column, which four of the six allow. `can_exclude` is whether the method can back an exclusion constraint, which needs a search for a conflicting row rather than an equal one. `can_include` is whether extra non-key columns may be carried in the index for the sake of index-only scans.

The B-tree is the only method with every property, which is why it is the default and why nearly every index in a real schema is one. The other five exist because each gives up something the B-tree has in exchange for something the B-tree cannot do: a hash index is smaller for equality on a wide key, GIN indexes the elements inside a value, BRIN indexes ranges of pages rather than rows, GiST and SP-GiST index things with no total order at all.

## Properties per index, and per column

The same questions get asked again at two finer grains, because the answer can depend on the index and on the column.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -q -c "create table t (id int primary key, v int, w int, b int, tags int[], body text)" -c "insert into t select i, i % 500, i % 500, i, array[i % 7, i % 11], 'row ' || i from generate_series(1, 20000) as i" -c "analyze t"
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select count(*) as rows_in_t, pg_relation_size('t') / 8192 as heap_pages, pg_relation_size('t_pkey') / 8192 as pkey_pages from t"
20000|207|57
```

Twenty thousand rows in 187 heap pages, with the primary key index at 57 pages.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select pg_index_has_property('t_pkey'::regclass, 'clusterable') as clusterable, pg_index_has_property('t_pkey'::regclass, 'index_scan') as index_scan, pg_index_has_property('t_pkey'::regclass, 'bitmap_scan') as bitmap_scan, pg_index_has_property('t_pkey'::regclass, 'backward_scan') as backward_scan"
 clusterable | index_scan | bitmap_scan | backward_scan 
-------------+------------+-------------+---------------
 t           | t          | t           | t
(1 row)
```

`clusterable` is whether `CLUSTER` can order the table by this index. `index_scan` is whether the method can hand back one row at a time, which is the callback an `Index Scan` node drives. `bitmap_scan` is whether it can hand back a whole bitmap of row addresses at once, which is what a `Bitmap Index Scan` node drives. `backward_scan` is whether a scan can be run in reverse, which is what lets a cursor fetch backwards and what lets a descending order be answered by an ascending index.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select p as property, pg_index_column_has_property('t_pkey'::regclass, 1, p) as pkey_column_1 from unnest(array['asc','desc','nulls_first','nulls_last','orderable','distance_orderable','returnable','search_array','search_nulls']) as p"
      property      | pkey_column_1 
--------------------+---------------
 asc                | t
 desc               | f
 nulls_first        | f
 nulls_last         | t
 orderable          | t
 distance_orderable | f
 returnable         | t
 search_array       | t
 search_nulls       | t
(9 rows)
```

The column-level questions are finer still. `asc` and `desc` say which direction this column is stored in, `nulls_first` and `nulls_last` where the nulls sit, and `orderable` whether the column can satisfy an `ORDER BY` at all. `distance_orderable` is the nearest-neighbour case, which only GiST and SP-GiST support. `returnable` is the one to remember: it says the method can give back the indexed value itself, which is what an index-only scan needs. `search_array` says a condition of the form `= ANY (array)` can be pushed into the index, and `search_nulls` that `IS NULL` can.

## Four methods on four columns

Four indexes, one per method, each on its own column so that no plan in this lesson is ambiguous about which method answered it.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -q -c "create index t_v_btree on t using btree (v)" -c "create index t_w_hash on t using hash (w)" -c "create index t_b_brin on t using brin (b)" -c "create index t_tags_gin on t using gin (tags)"
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select c.relname, a.amname, pg_relation_size(c.oid) / 8192 as pages from pg_class c join pg_am a on a.oid = c.relam where c.relname like 't\\_%' order by c.relname"
  relname   | amname | pages 
------------+--------+-------
 t_b_brin   | brin   |     3
 t_pkey     | btree  |    57
 t_tags_gin | gin    |    11
 t_v_btree  | btree  |    20
 t_w_hash   | hash   |   130
(5 rows)
```

The sizes are the first real difference between the methods. The same twenty thousand values take 20 pages as a B-tree, 130 as a hash index, and 3 as a BRIN index. BRIN is small because it stores one summary per range of pages rather than one entry per row; the hash index is large because it allocates buckets up front. The GIN index over the array column is 11 pages for 40000 array elements, because it stores each distinct element once with a list of the rows that contain it.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select c.relname, pg_index_has_property(c.oid, 'index_scan') as index_scan, pg_index_has_property(c.oid, 'bitmap_scan') as bitmap_scan, pg_index_has_property(c.oid, 'backward_scan') as backward_scan, pg_index_column_has_property(c.oid, 1, 'returnable') as returnable, pg_index_column_has_property(c.oid, 1, 'orderable') as orderable, pg_index_column_has_property(c.oid, 1, 'search_nulls') as search_nulls from pg_class c where c.relname in ('t_v_btree', 't_w_hash', 't_b_brin', 't_tags_gin') order by c.relname"
  relname   | index_scan | bitmap_scan | backward_scan | returnable | orderable | search_nulls 
------------+------------+-------------+---------------+------------+-----------+--------------
 t_b_brin   | f          | t           | f             | f          | f         | t
 t_tags_gin | f          | t           | f             | f          | f         | f
 t_v_btree  | t          | t           | t             | t          | t         | t
 t_w_hash   | t          | t           | t             | f          | f         | f
(4 rows)
```

Now the properties per index, and this is the table the rest of the lesson explains. Only the B-tree and the hash index can be driven one row at a time. All four can produce a bitmap. Only the B-tree can run backwards, only the B-tree is returnable and orderable, and the hash index cannot even search for nulls because it hashes a value and a null has no hash.

## The planner asks the method what it would cost

Each of the four conditions is answered by its own index, and the cost of each path came from a callback in that method.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tc "explain select count(*) from t where v = 42" | grep -vE "^$" | sed -E "s/^ //"
Aggregate  (cost=106.27..106.28 rows=1 width=8)
  ->  Bitmap Heap Scan on t  (cost=4.60..106.17 rows=40 width=0)
        Recheck Cond: (v = 42)
        ->  Bitmap Index Scan on t_v_btree  (cost=0.00..4.59 rows=40 width=0)
              Index Cond: (v = 42)
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tc "explain select count(*) from t where w = 42" | grep -vE "^$" | sed -E "s/^ //"
Aggregate  (cost=105.98..105.99 rows=1 width=8)
  ->  Bitmap Heap Scan on t  (cost=4.31..105.88 rows=40 width=0)
        Recheck Cond: (w = 42)
        ->  Bitmap Index Scan on t_w_hash  (cost=0.00..4.30 rows=40 width=0)
              Index Cond: (w = 42)
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tc "explain select count(*) from t where b between 100 and 200" | grep -vE "^$" | sed -E "s/^ //"
Aggregate  (cost=369.31..369.32 rows=1 width=8)
  ->  Bitmap Heap Scan on t  (cost=12.06..369.06 rows=101 width=0)
        Recheck Cond: ((b >= 100) AND (b <= 200))
        ->  Bitmap Index Scan on t_b_brin  (cost=0.00..12.03 rows=10000 width=0)
              Index Cond: ((b >= 100) AND (b <= 200))
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tc "explain select count(*) from t where tags @> array[3]" | grep -vE "^$" | sed -E "s/^ //"
Aggregate  (cost=309.05..309.06 rows=1 width=8)
  ->  Bitmap Heap Scan on t  (cost=35.83..298.01 rows=4415 width=0)
        Recheck Cond: (tags @> '{3}'::integer[])
        ->  Bitmap Index Scan on t_tags_gin  (cost=0.00..34.72 rows=4415 width=0)
              Index Cond: (tags @> '{3}'::integer[])
```

Three of the four are the same shape and the fourth is the interesting one. The B-tree and the hash index both estimate 40 rows for an equality on a column with 500 distinct values, which is 20000 divided by 500, and both price the index side at about 4.3. BRIN estimates 10000 rows at the index level and 101 after the recheck, and that gap is not a mistake: a BRIN scan returns every row in every page range that might contain a match, so the method's own estimator reports the pages it will hand up, and the recheck above it throws away the rest. GIN prices its side at 34.72 because it has to walk the posting list for the element.

Every one of those numbers came from the method's cost estimation callback. The planner does not know how a GIN index is laid out; it asks.

## One row at a time, or a bitmap

With costs off the plans are easier to compare, and the two equality conditions get the same node from two different methods.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tc "explain (costs off) select v from t where v = 42" | grep -vE "^$" | sed -E "s/^ //"
Bitmap Heap Scan on t
  Recheck Cond: (v = 42)
  ->  Bitmap Index Scan on t_v_btree
        Index Cond: (v = 42)
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tc "explain (costs off) select w from t where w = 42" | grep -vE "^$" | sed -E "s/^ //"
Bitmap Heap Scan on t
  Recheck Cond: (w = 42)
  ->  Bitmap Index Scan on t_w_hash
        Index Cond: (w = 42)
```

Both are bitmap scans here because a bitmap is cheaper when 40 rows are spread over the table. What changes between the methods is what they can do when asked for something else.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tc "explain (costs off) select v from t order by v limit 5" | grep -vE "^$" | sed -E "s/^ //"
Limit
  ->  Index Only Scan using t_v_btree on t
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tc "explain (costs off) select w from t order by w limit 5" | grep -vE "^$" | sed -E "s/^ //"
Limit
  ->  Sort
        Sort Key: w
        ->  Seq Scan on t
```

An ordered query over the B-tree column is an `Index Only Scan` with no sort at all: the method declared `can_order`, so the planner knows the scan arrives in order, and declared the column returnable, so the value never has to be fetched from the table. The same query over the hash column is a sequential scan and a sort, because a hash index has no order to offer and the planner will not pretend otherwise.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tA -c "set enable_bitmapscan = off" -c "set enable_seqscan = off" -c "explain select count(*) from t where tags @> array[3]" | grep -vE "^$|^SET"
Aggregate  (cost=309.05..309.06 rows=1 width=8)
  ->  Bitmap Heap Scan on t  (cost=35.83..298.01 rows=4415 width=0)
        Disabled: true
        Recheck Cond: (tags @> '{3}'::integer[])
        ->  Bitmap Index Scan on t_tags_gin  (cost=0.00..34.72 rows=4415 width=0)
              Index Cond: (tags @> '{3}'::integer[])
```

GIN cannot be driven one row at a time, so with bitmap scans switched off there is no other way to use it. The plan is the same bitmap scan with a `Disabled: true` line on it: the planner would rather use a disabled path than lose the index entirely.

## What the scan callbacks report

Running the four queries for real makes the methods report on their own work.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -q -c "select count(*) from t where v = 42" -c "select count(*) from t where w = 42" -c "select count(*) from t where b between 100 and 200" -c "select count(*) from t where tags @> array[3]"
 count 
-------
    40
(1 row)

 count 
-------
    40
(1 row)

 count 
-------
   101
(1 row)

 count 
-------
  4415
(1 row)
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select indexrelname, idx_scan, idx_tup_read, idx_tup_fetch from pg_stat_user_indexes where relname = 't' order by indexrelname"
t_b_brin|1|1280|0
t_pkey|0|0|0
t_tags_gin|1|4415|0
t_v_btree|1|40|0
t_w_hash|1|40|0
```

One scan each, and the tuples read are the method's own count. The B-tree and the hash index each read 40 index entries, which is exactly the number of matching rows. GIN read 4415, the number of rows containing the element. BRIN read 1280, which is the rows in the page ranges it handed up, not the rows that matched. The primary key index was never scanned, so its counters stay at zero; that is how an unused index is found.

## What a method refuses

The properties are enforced, not advisory. Each refusal below is the server reading a flag and declining.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create unique index t_w_uniq on t using hash (w)"
ERROR:  access method "hash" does not support unique indexes
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_w_inc on t using hash (w) include (id)"
ERROR:  access method "hash" does not support included columns
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_wid_hash on t using hash (w, id)"
ERROR:  access method "hash" does not support multicolumn indexes
```

Three statements, three errors, and each error names the method and the property. A hash index cannot be unique, cannot carry included columns, and cannot have more than one column. None of that is a hash index being unfinished: a hash index stores a 32-bit hash of one value, so there is nothing to compare for ordering, nothing to carry alongside, and no second column to hash.

## The options a method defines

An index can be created with options, and which options exist is the method's business too, through a callback that parses them.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_b_brin_32 on t using brin (b) with (pages_per_range = 32)"
CREATE INDEX
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select unnest(reloptions) as brin_options from pg_class where relname = 't_b_brin_32'"
pages_per_range=32
```

`pages_per_range` is BRIN's own option and means nothing to any other method. It is stored on the index as a `reloptions` entry.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_tags_gin_ff on t using gin (tags) with (fillfactor = 70)"
ERROR:  unrecognized parameter "fillfactor"
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_tags_gin_fu on t using gin (tags) with (fastupdate = off)"
CREATE INDEX
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select relname, unnest(reloptions) as gin_options from pg_class where relname = 't_tags_gin_fu'"
t_tags_gin_fu|fastupdate=off
```

`fillfactor` is not a GIN option, so GIN rejects it as unrecognised. `fastupdate` is a GIN option and is accepted. The error for the first one is worth reading twice: the server did not reject it, GIN's own option parser did.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_v_btree_ff on t using btree (v) with (fillfactor = 70)"
CREATE INDEX
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select pg_relation_size('t_v_btree') / 8192 as default_fillfactor_pages, pg_relation_size('t_v_btree_ff') / 8192 as fillfactor_70_pages"
20|25
```

The B-tree does take `fillfactor`, and setting it to 70 makes the index 25 pages instead of 20, because the method deliberately leaves a quarter of each page empty for later inserts.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select brin_summarize_new_values('t_b_brin') as ranges_summarized_now"
0
```

BRIN also exposes a maintenance function of its own, which summarizes page ranges that have been added since the last summary. It returns zero here because the index was built a moment ago and there is nothing unsummarized. No other method has such a function, because no other method has a notion of an unsummarized range.

## The part that is not in the method: operator classes

A method knows how to store and search a structure. It does not know what `<` means for an integer, or how to hash a string. That knowledge lives in operator classes, which are catalogue rows that tie a method, a data type, a set of operators and a set of support functions together.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select amname, count(*) as operator_classes from pg_opclass o join pg_am a on a.oid = o.opcmethod group by amname order by amname"
 amname | operator_classes 
--------+------------------
 brin   |               72
 btree  |               44
 gin    |                4
 gist   |                9
 hash   |               41
 spgist |                7
(6 rows)
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select a.amname, count(distinct amopstrategy) as strategies, count(*) as operators from pg_amop p join pg_am a on a.oid = p.amopmethod group by a.amname order by a.amname"
 amname | strategies | operators 
--------+------------+-----------
 brin   |         21 |       422
 btree  |          5 |       285
 gin    |         10 |        15
 gist   |         29 |       100
 hash   |          1 |        48
 spgist |         28 |        75
(6 rows)
```

Read the second table as the interface the method demands of a type. The B-tree has five strategies, which are the five ordering comparisons, and every B-tree operator class must supply all five. The hash method has exactly one strategy, equality. GiST has 29 and SP-GiST 28, because every geometric and containment relation is its own strategy. BRIN has 21 across its several opclass families.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select a.amname, count(distinct amprocnum) as support_numbers, count(*) as support_functions from pg_amproc p join pg_opfamily f on f.oid = p.amprocfamily join pg_am a on a.oid = f.opfmethod group by a.amname order by a.amname"
 amname | support_numbers | support_functions 
--------+-----------------+-------------------
 brin   |               9 |               382
 btree  |               5 |               132
 gin    |               6 |                20
 gist   |              12 |                68
 hash   |               2 |                76
 spgist |               6 |                36
(6 rows)
```

The support functions are the other half. A B-tree operator class needs a comparison function and may provide four more; a hash operator class needs a hashing function. The counts differ per method because the method decides what it needs to be told about a type.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select amopstrategy as strategy, amopopr::regoperator as operator from pg_amop p join pg_opfamily f on f.oid = p.amopfamily join pg_am a on a.oid = f.opfmethod where a.amname = 'btree' and f.opfname = 'integer_ops' and amoplefttype = 'int4'::regtype and amoprighttype = 'int4'::regtype order by amopstrategy"
 strategy |      operator       
----------+---------------------
        1 | <(integer,integer)
        2 | <=(integer,integer)
        3 | =(integer,integer)
        4 | >=(integer,integer)
        5 | >(integer,integer)
(5 rows)
```

Those are the five B-tree strategies for integers, in order, and the numbers are the interface: the method asks for "the operator for strategy 3" and gets `=`, without knowing anything about integers.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select amprocnum as support_number, amproc::regproc as function from pg_amproc p join pg_opfamily f on f.oid = p.amprocfamily join pg_am a on a.oid = f.opfmethod where a.amname = 'btree' and f.opfname = 'integer_ops' and amproclefttype = 'int4'::regtype and amprocrighttype = 'int4'::regtype order by amprocnum"
 support_number |      function       
----------------+---------------------
              1 | btint4cmp
              2 | btint4sortsupport
              3 | pg_catalog.in_range
              4 | btequalimage
              6 | btint4skipsupport
(5 rows)
```

And those are the support functions the integer B-tree opclass provides. Number 1 is the comparison function every B-tree needs, number 2 a sort support function, number 4 the one that says an equal pair is interchangeable, and number 6 a skip support function. The method calls them by number.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select amopstrategy as strategy, amopopr::regoperator as operator from pg_amop p join pg_opfamily f on f.oid = p.amopfamily join pg_am a on a.oid = f.opfmethod where a.amname = 'hash' and amoplefttype = 'int4'::regtype and amoprighttype = 'int4'::regtype order by amopstrategy"
 strategy |      operator      
----------+--------------------
        1 | =(integer,integer)
(1 row)
```

The hash method asks for one operator, equality, and that is the whole of its strategy set.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select amname, opcname, opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.opcintype = 'int4'::regtype order by amname, opcname"
brin|int4_bloom_ops|f
brin|int4_minmax_multi_ops|f
brin|int4_minmax_ops|t
btree|int4_ops|t
hash|int4_ops|t
```

Three BRIN operator classes for integers against one each for B-tree and hash, because BRIN has three ways to summarize a range: minimum and maximum, several minima and maxima, and a Bloom filter. The `opcdefault` column is which one you get when the statement does not name an operator class.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_v_nosuchops on t using btree (v int4_minmax_ops)"
ERROR:  operator class "int4_minmax_ops" does not exist for access method "btree"
```

An operator class belongs to one method, so naming BRIN's class in a B-tree index is not a type error, it is a missing object: that class does not exist for that method.

## Vacuum is a callback too

Dead index entries have to go, and the method is what removes them.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -q -c "update t set v = v + 1 where id % 100 = 0" -c "delete from t where id % 997 = 0"
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "vacuum (verbose) t" 2>&1 | grep -E "^(INFO|index)" | sed -E "s/^ +//"
INFO:  vacuuming "postgres.public.t"
INFO:  finished vacuuming "postgres.public.t": index scans: 1
index scan needed: 201 pages from table (96.17% of total) had 220 dead item identifiers removed
index "t_pkey": pages: 57 in total, 0 newly deleted, 0 currently deleted, 0 reusable
index "t_v_btree": pages: 20 in total, 0 newly deleted, 0 currently deleted, 0 reusable
index "t_w_hash": pages: 130 in total, 0 newly deleted, 0 currently deleted, 0 reusable
index "t_b_brin": pages: 3 in total, 0 newly deleted, 0 currently deleted, 0 reusable
index "t_tags_gin": pages: 12 in total, 0 newly deleted, 1 currently deleted, 1 reusable
index "t_b_brin_32": pages: 3 in total, 0 newly deleted, 0 currently deleted, 0 reusable
index "t_tags_gin_fu": pages: 11 in total, 0 newly deleted, 0 currently deleted, 0 reusable
index "t_v_btree_ff": pages: 25 in total, 0 newly deleted, 0 currently deleted, 0 reusable
INFO:  vacuuming "postgres.pg_toast.pg_toast_16384"
INFO:  finished vacuuming "postgres.pg_toast.pg_toast_16384": index scans: 0
index scan not needed: 0 pages from table (100.00% of total) had 0 dead item identifiers removed
```

The vacuum visited the table once and then called each index in turn, and every index reported in its own words: pages in total, newly deleted, currently deleted, reusable. Those four numbers are the method's own accounting of its pages, which is why the GIN line has a deleted page and a reusable one while the B-tree lines have none.

Two callbacks are behind this. The bulk-delete one is given the list of dead row addresses and removes the entries pointing at them. The cleanup one runs afterwards and returns the statistics printed above. A method that had no index entries to remove would still implement them, because vacuum calls them unconditionally.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select pg_relation_size('t_v_btree') / 8192 as pages_before_reindex"
20
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -q -c "reindex index t_v_btree"
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select pg_relation_size('t_v_btree') / 8192 as pages_after_reindex"
20
```

A reindex throws the index away and calls the build callback again from scratch, which is the same work [[mvcc-and-vacuum]] described from the outside. The size is unchanged here because 220 dead entries out of 20000 left nothing worth reclaiming; the point is that `REINDEX` is the build callback, the same one `CREATE INDEX` calls.

## A method from an extension

A seventh method can be installed, and it behaves like the six in the tree because it answers the same declaration.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create extension bloom"
CREATE EXTENSION
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select amname, pg_indexam_has_property(oid, 'can_order') as can_order, pg_indexam_has_property(oid, 'can_unique') as can_unique, pg_indexam_has_property(oid, 'can_multi_col') as can_multi_col, pg_indexam_has_property(oid, 'can_include') as can_include from pg_am where amname in ('bloom', 'btree') order by amname"
 amname | can_order | can_unique | can_multi_col | can_include 
--------+-----------+------------+---------------+-------------
 bloom  | f         | f          | t             | f
 btree  | t         | t          | t             | t
(2 rows)
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select count(*) as index_methods_now from pg_am where amtype = 'i'"
7
```

The Bloom method declares almost nothing: no order, no uniqueness, no included columns, but multiple columns yes. It is a Bloom filter over several columns at once, which can answer an equality on any combination of them and nothing else.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -q -c "create index t_bloom on t using bloom (v, w)"
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -c "select c.relname, pg_index_has_property(c.oid, 'index_scan') as index_scan, pg_index_has_property(c.oid, 'bitmap_scan') as bitmap_scan, pg_index_column_has_property(c.oid, 1, 'returnable') as returnable from pg_class c where c.relname = 't_bloom'"
 relname | index_scan | bitmap_scan | returnable 
---------+------------+-------------+------------
 t_bloom | f          | t           | f
(1 row)
```

Bitmap scans only, nothing returnable, which is the honest declaration for a filter that can produce false positives and does not store the values at all.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -q -c "drop index t_bloom" -c "drop extension bloom"
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select count(*) as index_methods_after from pg_am where amtype = 'i'"
6
```

Dropping the extension takes the method out of the catalogue, and the census is back to six.

## Registering a method by hand

An index method cannot be written in SQL, for the same reason a table method cannot: the handler has to return a C structure. But the catalogue will let you register a second name for a handler that already exists, and what happens next is instructive.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_v_nosuch on t using nosuchmethod (v)"
ERROR:  access method "nosuchmethod" does not exist
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create access method myix type index handler heap_tableam_handler"
ERROR:  function heap_tableam_handler must return type index_am_handler
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create access method myix type index handler bthandler"
CREATE ACCESS METHOD
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select amname, amtype, amhandler::regproc as handler from pg_am where amname = 'myix'"
myix|i|bthandler
```

A method that does not exist is a name that does not resolve. A handler of the wrong kind is refused by return type, in so many words: a table handler cannot be an index method. The B-tree's own handler is accepted, and the new method is a second name for the B-tree.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "create index t_v_myix on t using myix (v)"
ERROR:  data type integer has no default operator class for access method "myix"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select count(*) as operator_classes_for_myix from pg_opclass o join pg_am a on a.oid = o.opcmethod where a.amname = 'myix'"
0
```

And it cannot index anything at all. The method is complete, the handler is the B-tree's, the callbacks all work, and an index on an integer column is still impossible because there is no operator class that names this method. That is the cleanest demonstration in the lesson of where the interface ends: the method knows how to keep a tree of keys, and it knows nothing whatever about integers until an operator class tells it.

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "drop access method myix"
DROP ACCESS METHOD
```

```console runnable
$ psql -w -X -h /home/learner/lab/iam -p 5605 -d postgres -tAc "select count(*) as index_methods_left from pg_am where amtype = 'i'"
6
```

## MySQL: index types, not index methods

```console runnable
$ mysql learner -e "create table ix (id int primary key, v int, body text, fulltext (body)) engine = innodb; insert into ix values (1, 1, 'alpha beta'), (2, 2, 'gamma delta'); create index ix_v on ix (v) using btree; show index from ix" 2>&1
Table	Non_unique	Key_name	Seq_in_index	Column_name	Collation	Cardinality	Sub_part	Packed	Null	Index_type	Comment	Index_comment	Visible	Expression
ix	0	PRIMARY	1	id	A	2	NULL	NULL		BTREE			YES	NULL
ix	1	ix_v	1	v	A	2	NULL	NULL	YES	BTREE			YES	NULL
ix	1	body	1	body	NULL	2	NULL	NULL	YES	FULLTEXT			YES	NULL
```

That engine has index types rather than pluggable index methods, and the type is a column in the catalogue. The primary key and the secondary index are both `BTREE`; the full-text index is `FULLTEXT`, which is a different structure with its own syntax and its own operators.

```console runnable
$ mysql learner -e "create table ixh (id int primary key, v int) engine = memory; create index ixh_v on ixh (v) using hash; select index_name, index_type from information_schema.statistics where table_schema = 'learner' and table_name = 'ixh' order by index_name" 2>&1
INDEX_NAME	INDEX_TYPE
ixh_v	HASH
PRIMARY	HASH
```

The in-memory engine indexes by hash, and both of its indexes report `HASH`, including the primary key. The index type is a property of the engine here, not an independent choice.

```console runnable
$ mysql learner -e "create index ix_hash on ix (v) using hash; select index_name, index_type from information_schema.statistics where table_schema = 'learner' and table_name = 'ix' and index_name = 'ix_hash'" 2>&1
INDEX_NAME	INDEX_TYPE
ix_hash	BTREE
```

Asking InnoDB for a hash index is accepted and silently gives a B-tree. That is the difference from this server in one reading: there is no declaration to consult and no refusal to print, because the type keyword is a hint the engine may ignore.

```console runnable
$ mysql learner -N -e "create index ix_brin on ix (v) using brin" 2>&1
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'brin' at line 1
```

A type the parser does not know is a syntax error rather than a missing object, because the set of index types is in the grammar rather than in a catalogue.

```console runnable
$ mysql learner -N -e "select plugin_name, plugin_type from information_schema.plugins where plugin_name like '%parser%' or plugin_type = 'FTPARSER' order by plugin_name" 2>&1
ngram	FTPARSER
```

What that engine does make pluggable is the full-text parser, which is a plugin type of its own and the closest thing it has to half of an operator class. There is one such plugin here.

```console runnable
$ mysql learner -N -e "drop table ix; drop table ixh; select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'" 2>&1
0
```

## SQLite: one index structure, and virtual tables for the rest

```console runnable
$ cd /home/learner/lab/iam && rm -f ix.db && sqlite3 ix.db "create table t (id integer primary key, v int, body text); insert into t select value, value % 50, 'row ' || value from generate_series(1, 2000); create index t_v on t (v); analyze; select name, type from sqlite_master order by name"
sqlite_stat1|table
t|table
t_v|index
```

One file and one writer mean one index structure, which is a B-tree, and there is no catalogue of methods because there is nothing to choose.

```console runnable
$ cd /home/learner/lab/iam && sqlite3 ix.db ".mode list" "pragma index_list(t)" "select '--'" "pragma index_xinfo(t_v)"
0|t_v|0|c|0
--
0|1|v|0|BINARY|1
1|-1||0|BINARY|0
```

The index pragmas are the interface described in data: the list says which indexes a table has, and the extended info names the columns, the collation and whether each column is a key column. The second row of the extended info with a column number of -1 is the row id, which every index carries as its payload.

```console runnable
$ cd /home/learner/lab/iam && sqlite3 ix.db "explain query plan select id from t where v = 7" "select '--'" "explain query plan select id from t order by v"
QUERY PLAN
`--SEARCH t USING COVERING INDEX t_v (v=?)
--
QUERY PLAN
`--SCAN t USING COVERING INDEX t_v
```

The plan names the index and whether it is covering, which is that engine's equivalent of an index-only scan, and an ordered query over the indexed column uses the index rather than sorting. Those are the same two capabilities a B-tree declares here, reported without any declaration behind them.

```console runnable
$ cd /home/learner/lab/iam && sqlite3 ix.db "create virtual table ft using fts5(body); insert into ft select body from t limit 10; select count(*) as fts_objects from sqlite_master where name like 'ft%'; explain query plan select rowid from ft where ft match 'row'"
6
QUERY PLAN
`--SCAN ft VIRTUAL TABLE INDEX 0:M1
```

What that engine does instead of pluggable index methods is the virtual table. A full-text index is a virtual table created with its own module, stored in five ordinary tables, and queried with an operator the module defines; the plan names the module's chosen index number rather than an index. Five compiled-in modules of this kind exist in this build.

```console runnable
$ cd /home/learner/lab/iam && sqlite3 ix.db "create index t_bad on t using btree (v)" 2>&1; echo "[exit $?]"
Error: in prepare, near "using": syntax error
  create index t_bad on t using btree (v)
                          ^--- error here
[exit 1]
```

And an index cannot name a method, because the grammar has no place to put one.

```console runnable
$ cd /home/learner/lab/iam && sqlite3 ix.db "select count(*) as index_modules_compiled_in from pragma_compile_options where compile_options like '%FTS%' or compile_options like '%RTREE%'"
5
```

## The three engines side by side

All three let something other than the planner answer a search, and all three draw the line in a different place.

This server has an index access method with six implementations in the tree, a declaration of properties the planner reads before costing a path, callbacks for build, insert, scan, bitmap, vacuum and cost, and operator classes as a separate catalogue that tells a method what it may do with a type. A seventh method installs as an extension and a name for an existing handler registers in one statement.

MySQL has index types chosen from a fixed set, with the type sometimes decided by the engine rather than by the statement, no catalogue of handlers, and no refusal when an engine ignores the type asked for. The pluggable pieces nearby are storage engines and full-text parsers.

SQLite has one index structure and no method interface, and puts its extensibility in the virtual table module, which answers a scan with whatever structure it likes and reports the index it chose by number.

What is the same in all three: the method or engine decides how a search is answered, and never decides whether to use it. That is the planner's half, which is why six implementations here and one there make no difference to the shape of a plan.

## Clearing up

```console runnable
$ cd /home/learner/lab/iam && rm -f ix.db && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf iam && ls /home/learner/lab && pgrep -c postgres
interview
9
[exit 0]
```
```quiz
id: q-iam-handlers
question: What makes a function an index access method handler?
options:
  - text: Its return type is index_am_handler, and it returns a structure of callbacks and flags
    correct: true
    explain: All six handlers in the build return that type, and the catalogue checks the type when a method is created.
  - text: Its name ends in handler
    why: The name is a convention; the return type is the declaration.
  - text: It is listed in the operator class catalogue
    why: Operator classes name a method, they do not declare handlers.
  - text: It is written in SQL and registered with create function
    why: A handler returns a C structure of function pointers and cannot be written in SQL.
```
```quiz
id: q-iam-can-order
question: Which of the six built-in index methods declares can_order, and what does that buy?
options:
  - text: Only the B-tree, and it lets an ordered query be answered without a sort
    correct: true
    explain: An ordered query over the B-tree column was an index only scan, while the same query over a hash column was a sequential scan and a sort.
  - text: All six, because every index is sorted internally
    why: Five of the six answer f for can_order; a hash or GIN index has no useful row order.
  - text: The B-tree and the hash index, because both answer equality
    why: Equality is not order; the hash index answers f.
  - text: Only BRIN, because it stores ranges in page order
    why: BRIN answers f; its ranges are summaries, not an ordering of rows.
```
```quiz
id: q-iam-returnable
question: What does the column property returnable tell the planner?
options:
  - text: The method can hand back the indexed value itself, so an index only scan is possible
    correct: true
    explain: The B-tree column is returnable and got an Index Only Scan; the hash, BRIN and GIN columns are not.
  - text: The index can be scanned backwards
    why: That is backward_scan, a per index property.
  - text: The column can be used in an order by
    why: That is orderable; returnable is about fetching the value from the index.
  - text: The index returns rows in the order they were inserted
    why: No method promises insertion order.
```
```quiz
id: q-iam-brin-estimate
question: Why did the BRIN scan estimate 10000 rows at the index level and 101 above it?
options:
  - text: A BRIN scan returns every row in each page range that might match, and the recheck above it discards the rest
    correct: true
    explain: The method's own estimator reports what it will hand up, which is page ranges, not matching rows.
  - text: The statistics were stale
    why: The table had just been analyzed; the gap is what a range summary means.
  - text: BRIN counted the rows twice
    why: The two numbers are two different nodes, the index scan and the heap scan above it.
  - text: The planner ignores BRIN estimates
    why: The estimate came from a callback in BRIN itself.
```
```quiz
id: q-iam-hash-refusals
question: A hash index refuses to be unique, to carry included columns and to have two columns. What is that?
options:
  - text: The server reading the method's declared properties and declining
    correct: true
    explain: Each error names the method and the property, and the properties are the same flags pg_indexam_has_property reports.
  - text: A limitation of this version that an extension can lift
    why: A hash index stores a hash of one value; there is nothing to order, carry or hash a second column into.
  - text: A syntax error in the statement
    why: The statements parse; they are refused on the method's capabilities.
  - text: A missing operator class for the type
    why: The integer hash operator class exists; the refusals are about properties.
```
```quiz
id: q-iam-options
question: GIN rejected fillfactor and accepted fastupdate. Who made that decision?
options:
  - text: GIN's own option parsing callback, which defines the options that method has
    correct: true
    explain: Options are per method, which is why pages_per_range belongs to BRIN and fastupdate to GIN.
  - text: The server, from a fixed list of index options
    why: There is no fixed list; each method parses its own options.
  - text: The operator class for the indexed type
    why: Operator classes supply operators and support functions, not reloptions.
  - text: The planner, because fillfactor affects cost
    why: The statement failed at creation time, before any plan existed.
```
```quiz
id: q-iam-strategies
question: What is a strategy number?
options:
  - text: The method's own name for a kind of comparison, which an operator class maps to a real operator for a type
    correct: true
    explain: The B-tree asks for strategy 3 and gets =, and asks for strategy 1 and gets <, knowing nothing about the type.
  - text: The order in which the planner tries index paths
    why: It is a catalogue number in pg_amop, not a planner ordering.
  - text: The number of the support function the method calls
    why: Support functions are numbered separately, in pg_amproc.
  - text: A priority that decides which index wins
    why: Cost decides that; a strategy number names a comparison.
```
```quiz
id: q-iam-myix
question: A method registered with the B-tree's own handler could not index an integer column. Why not?
options:
  - text: No operator class names the new method, so nothing tells it what to do with an integer
    correct: true
    explain: The method and its callbacks were complete; the error was that the type has no default operator class for that method.
  - text: The handler was the wrong kind
    why: It was accepted, because bthandler returns index_am_handler.
  - text: A method must be created by an extension to be usable
    why: Registration succeeded and the catalogue row was correct.
  - text: Integers can only be indexed by the built-in B-tree
    why: Any method with an integer operator class can index one.
```
```quiz
id: q-iam-engines
question: InnoDB accepted a request for a hash index and produced a B-tree. What does that say about the interface?
options:
  - text: The index type there is a hint the engine may ignore, with no declaration to consult and no refusal to print
    correct: true
    explain: In this server the same mismatch is an error that names the method and the property.
  - text: InnoDB has a hash index but reports it as a B-tree
    why: The catalogue reports BTREE because that is what was built.
  - text: The statement was a syntax error
    why: It succeeded; an unknown type such as brin is the syntax error.
  - text: Index types are stored in a catalogue of handlers there too
    why: There is no such catalogue; the types are in the grammar.
```
## What to remember

- An index access method is a handler function returning `index_am_handler`, which hands back a structure of callbacks and flags. Six methods ship in this build: brin, btree, gin, gist, hash, spgist.
- `pg_indexam_has_property` reads the method's flags: `can_order`, `can_unique`, `can_multi_col`, `can_exclude`, `can_include`. Only the B-tree has all five.
- `pg_index_has_property` asks per index: `clusterable`, `index_scan`, `bitmap_scan`, `backward_scan`. GIN and BRIN answer `f` for `index_scan`, so they can only produce bitmaps.
- `pg_index_column_has_property` asks per column: `asc`, `desc`, `nulls_first`, `nulls_last`, `orderable`, `distance_orderable`, `returnable`, `search_array`, `search_nulls`. `returnable` is what an index-only scan needs.
- The same 20000 values are 20 pages as a B-tree, 130 as a hash index and 3 as BRIN. GIN over the array column is 11 pages because it stores each element once.
- Costs come from the method: B-tree and hash both price equality at about 4.3, GIN at 34.72, and BRIN reports 10000 rows at the index level against 101 after the recheck, because a BRIN scan hands up page ranges.
- An `ORDER BY` on the B-tree column is an `Index Only Scan`; the same query on the hash column is a sequential scan and a sort, because the method declared no order.
- `pg_stat_user_indexes` counts what the scan callbacks returned: 40 entries each for the B-tree and hash, 4415 for GIN, 1280 for BRIN.
- A hash index refuses uniqueness, included columns and a second column, and each error names the method and the property.
- Options are per method: `pages_per_range` is BRIN's, `fastupdate` is GIN's, `fillfactor` is the B-tree's and is rejected by GIN as unrecognised. A B-tree at `fillfactor = 70` is 25 pages instead of 20.
- An operator class ties a method, a type, a set of operators by strategy number and a set of support functions by number. The B-tree has 5 strategies, hash 1, GiST 29, SP-GiST 28, BRIN 21.
- Integers have three BRIN operator classes (minmax, minmax multi, bloom) and one each for B-tree and hash. An operator class belongs to one method, so naming BRIN's in a B-tree index is a missing object.
- Vacuum calls the method twice, to bulk-delete dead entries and to clean up, and each index reports its own pages, newly deleted, currently deleted and reusable counts. `REINDEX` is the build callback again.
- An extension can add a method: bloom makes seven, declares bitmap scans only and nothing returnable, and dropping the extension takes the method out of the catalogue.
- `create access method ... type index handler heap_tableam_handler` is refused by return type. Registering the B-tree's own handler under a new name succeeds, and the new method still cannot index an integer, because no operator class names it.
- MySQL has index types from a fixed set rather than methods: `BTREE`, `FULLTEXT`, `HASH` for the in-memory engine, no handler catalogue, and a request for a hash index on InnoDB silently gives a B-tree. An unknown type is a syntax error.
- SQLite has one index structure and no method interface. `pragma index_list` and `pragma index_xinfo` describe an index, a covering index is its index-only scan, and its extensibility is the virtual table module, with five compiled in here.

## Practical tasks

```task
id: p-iam-what-each-method-declares
title: "What each method declares, and what it refuses"
folder: /home/learner/lab/iam-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/iam-t1
  cd /home/learner/lab/iam-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f methods.txt indexes.txt refusals.txt options.txt plans.txt order.txt stats.txt vacuum.txt opclasses.txt extension.txt mysql.txt sqlite.txt initdb.log lab.log iam1.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5606 with its socket in this folder, no log line prefix and autovacuum off, start it, make `t` of twenty thousand rows with a primary key, two integer columns of five hundred values each, an integer column of twenty thousand values and an array column of two elements, analyze it, and stop the cluster and remove the directory at the end.
  2. Record in `methods.txt` the port and the rows, then how many index methods the build has, then every method with its handler and what that handler returns, and every method with its five declared properties in the order order, unique, multi column, exclude, include.
  3. Index the first integer column with a B-tree, the second with a hash index, the third with BRIN and the array column with GIN. Record in `indexes.txt` every index with its method and pages, then every one of the four with whether it can be scanned one row at a time, as a bitmap and backwards, then the same four with whether the first column is returnable, orderable and searchable for nulls, and the nine column properties of the primary key.
  4. Record in `refusals.txt` the refusal a method that does not exist gets, then the refusals a hash index gets when asked to be unique, to carry an included column and to have two columns, and how many indexes the table has afterwards. Record in `options.txt` a BRIN index created with a page range of 32 with the option the catalogue holds for it, then the refusal GIN gives a fillfactor, then a GIN index created with fast update off with its option, and the pages a B-tree has by default beside one created with a fillfactor of 70.
hints:
  - 'The five method properties are one function with a property name as its second argument, so one row per method is a select over the method catalogue'
  - 'The per index and per column questions are two more functions, and the column ones take a column number'
  - 'Each refusal is a statement that fails, so send them one at a time and keep the error text'
  - 'Options belong to the method that defines them, so expect one of the three to be refused'
solution: |
  cd /home/learner/lab/iam-t1
  W=/home/learner/lab/iam-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5606" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5606 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5606 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, w int, b int, tags int[])"
  $Q -q -c "insert into t select i, i % 500, i % 500, i, array[i % 7, i % 11] from generate_series(1, 20000) as i"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> methods.txt
  $Q -tAc "select count(*) as index_methods from pg_am where amtype = 'i'" >> methods.txt
  $Q -tAc "select amname, amhandler::regproc as handler, pg_get_function_result(amhandler) as returns from pg_am where amtype = 'i' order by amname" >> methods.txt
  $Q -tAc "select amname, pg_indexam_has_property(oid, 'can_order') as can_order, pg_indexam_has_property(oid, 'can_unique') as can_unique, pg_indexam_has_property(oid, 'can_multi_col') as can_multi_col, pg_indexam_has_property(oid, 'can_exclude') as can_exclude, pg_indexam_has_property(oid, 'can_include') as can_include from pg_am where amtype = 'i' order by amname" >> methods.txt
  $Q -q -c "create index t_v_btree on t using btree (v)" -c "create index t_w_hash on t using hash (w)" -c "create index t_b_brin on t using brin (b)" -c "create index t_tags_gin on t using gin (tags)"
  $Q -tAc "select c.relname, a.amname, pg_relation_size(c.oid) / 8192 as pages from pg_class c join pg_am a on a.oid = c.relam where c.relname like 't\\_%' order by c.relname" >> indexes.txt
  $Q -tAc "select c.relname, pg_index_has_property(c.oid, 'index_scan') as index_scan, pg_index_has_property(c.oid, 'bitmap_scan') as bitmap_scan, pg_index_has_property(c.oid, 'backward_scan') as backward_scan from pg_class c where c.relname in ('t_v_btree', 't_w_hash', 't_b_brin', 't_tags_gin') order by c.relname" >> indexes.txt
  $Q -tAc "select c.relname, pg_index_column_has_property(c.oid, 1, 'returnable') as returnable, pg_index_column_has_property(c.oid, 1, 'orderable') as orderable, pg_index_column_has_property(c.oid, 1, 'search_nulls') as search_nulls from pg_class c where c.relname in ('t_v_btree', 't_w_hash', 't_b_brin', 't_tags_gin') order by c.relname" >> indexes.txt
  $Q -tAc "select p as property, pg_index_column_has_property('t_pkey'::regclass, 1, p) as pkey_column_1 from unnest(array['asc','desc','nulls_first','nulls_last','orderable','distance_orderable','returnable','search_array','search_nulls']) as p" >> indexes.txt
  $Q -tAc "create index t_v_nosuch on t using nosuchmethod (v)" >> refusals.txt 2>&1
  $Q -tAc "create unique index t_w_uniq on t using hash (w)" >> refusals.txt 2>&1
  $Q -tAc "create index t_w_inc on t using hash (w) include (id)" >> refusals.txt 2>&1
  $Q -tAc "create index t_wid_hash on t using hash (w, id)" >> refusals.txt 2>&1
  $Q -tAc "select count(*) as indexes_on_t from pg_index where indrelid = 't'::regclass" >> refusals.txt
  $Q -tAc "create index t_b_brin_32 on t using brin (b) with (pages_per_range = 32)" >> options.txt 2>&1
  $Q -tAc "select unnest(reloptions) as brin_options from pg_class where relname = 't_b_brin_32'" >> options.txt
  $Q -tAc "create index t_tags_gin_ff on t using gin (tags) with (fillfactor = 70)" >> options.txt 2>&1
  $Q -tAc "create index t_tags_gin_fu on t using gin (tags) with (fastupdate = off)" >> options.txt 2>&1
  $Q -tAc "select unnest(reloptions) as gin_options from pg_class where relname = 't_tags_gin_fu'" >> options.txt
  $Q -q -c "create index t_v_btree_ff on t using btree (v) with (fillfactor = 70)"
  $Q -tAc "select pg_relation_size('t_v_btree') / 8192 as default_pages, pg_relation_size('t_v_btree_ff') / 8192 as fillfactor_70_pages" >> options.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "what each method declares"
    run: cd /home/learner/lab/iam-t1 && test -s methods.txt && cat methods.txt
    expect: |
      5606|20000
      6
      brin|brinhandler|index_am_handler
      btree|bthandler|index_am_handler
      gin|ginhandler|index_am_handler
      gist|gisthandler|index_am_handler
      hash|hashhandler|index_am_handler
      spgist|spghandler|index_am_handler
      brin|f|f|t|f|f
      btree|t|t|t|t|t
      gin|f|f|t|f|f
      gist|f|f|t|t|t
      hash|f|f|f|t|f
      spgist|f|f|f|t|t
  - name: "what each index declares"
    run: cd /home/learner/lab/iam-t1 && test -s indexes.txt && cat indexes.txt
    expect: |
      t_b_brin|brin|3
      t_pkey|btree|57
      t_tags_gin|gin|11
      t_v_btree|btree|20
      t_w_hash|hash|130
      t_b_brin|f|t|f
      t_tags_gin|f|t|f
      t_v_btree|t|t|t
      t_w_hash|t|t|t
      t_b_brin|f|f|t
      t_tags_gin|f|f|f
      t_v_btree|t|t|t
      t_w_hash|f|f|f
      asc|t
      desc|f
      nulls_first|f
      nulls_last|t
      orderable|t
      distance_orderable|f
      returnable|t
      search_array|t
      search_nulls|t
  - name: "what a method refuses"
    run: cd /home/learner/lab/iam-t1 && test -s refusals.txt && cat refusals.txt
    expect: |
      ERROR:  access method "nosuchmethod" does not exist
      ERROR:  access method "hash" does not support unique indexes
      ERROR:  access method "hash" does not support included columns
      ERROR:  access method "hash" does not support multicolumn indexes
      5
  - name: "the options a method defines"
    run: cd /home/learner/lab/iam-t1 && test -s options.txt && cat options.txt
    expect: |
      CREATE INDEX
      pages_per_range=32
      ERROR:  unrecognized parameter "fillfactor"
      CREATE INDEX
      fastupdate=off
      20|25
```
```task
id: p-iam-costs-scans-and-vacuum
title: "What the planner asks, and what the scan reports"
folder: /home/learner/lab/iam-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/iam-t2
  cd /home/learner/lab/iam-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f methods.txt indexes.txt refusals.txt options.txt plans.txt order.txt stats.txt vacuum.txt opclasses.txt extension.txt mysql.txt sqlite.txt initdb.log lab.log iam2.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5607 the same way, with the same table, index the same four columns the same four ways, and stop the cluster and remove the directory at the end.
  2. Record in `plans.txt` the port and the rows, then the plan a count with an equality on the B-tree column gets, then the same for the hash column, then a range over the BRIN column, then a containment on the GIN column, with costs left on so that each method's own estimate is visible.
  3. Record in `order.txt` the plan an ordered query over the B-tree column gets with a limit of five, then the plan the same query over the hash column gets, then the plan the GIN containment gets with bitmap scans and sequential scans both switched off.
  4. Run the four queries for real, then record in `stats.txt` every index with its scan count and the index entries it read. Record in `vacuum.txt` the index lines of a verbose vacuum after one update of every hundredth row and a delete of every nine hundred and ninety seventh, then the pages the B-tree has before and after a reindex, and the rows left.
hints:
  - 'Leave costs on in the first file: the estimates are the point, and one of the four methods estimates something very different from the others'
  - 'The ordered queries need a limit, and one of the two columns has no order to offer'
  - 'Switching both sequential and bitmap scans off leaves the planner with a disabled path rather than no path'
  - 'The scan counters only move when a query really runs, so run the four queries before reading the statistics view'
solution: |
  cd /home/learner/lab/iam-t2
  W=/home/learner/lab/iam-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5607" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5607 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5607 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, w int, b int, tags int[])"
  $Q -q -c "insert into t select i, i % 500, i % 500, i, array[i % 7, i % 11] from generate_series(1, 20000) as i"
  $Q -q -c "analyze t"
  $Q -q -c "create index t_v_btree on t using btree (v)" -c "create index t_w_hash on t using hash (w)" -c "create index t_b_brin on t using brin (b)" -c "create index t_tags_gin on t using gin (tags)"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> plans.txt
  $Q -tc "explain select count(*) from t where v = 42" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tc "explain select count(*) from t where w = 42" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tc "explain select count(*) from t where b between 100 and 200" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tc "explain select count(*) from t where tags @> array[3]" | grep -vE "^$" | sed -E "s/^ //" >> plans.txt
  $Q -tc "explain (costs off) select v from t order by v limit 5" | grep -vE "^$" | sed -E "s/^ //" >> order.txt
  $Q -tc "explain (costs off) select w from t order by w limit 5" | grep -vE "^$" | sed -E "s/^ //" >> order.txt
  $Q -tA -c "set enable_bitmapscan = off" -c "set enable_seqscan = off" -c "explain select count(*) from t where tags @> array[3]" | grep -vE "^$|^SET" >> order.txt
  $Q -tAc "select count(*) from t where v = 42" > /dev/null
  $Q -tAc "select count(*) from t where w = 42" > /dev/null
  $Q -tAc "select count(*) from t where b between 100 and 200" > /dev/null
  $Q -tAc "select count(*) from t where tags @> array[3]" > /dev/null
  $Q -tAc "select indexrelname, idx_scan, idx_tup_read from pg_stat_user_indexes where relname = 't' order by indexrelname" >> stats.txt
  $Q -q -c "update t set v = v + 1 where id % 100 = 0" -c "delete from t where id % 997 = 0"
  $Q -c "vacuum (verbose) t" 2>&1 | grep -E "^index \"" | sed -E "s/^ +//" >> vacuum.txt
  $Q -tAc "select pg_relation_size('t_v_btree') / 8192 as pages_before_reindex" >> vacuum.txt
  $Q -q -c "reindex index t_v_btree"
  $Q -tAc "select pg_relation_size('t_v_btree') / 8192 as pages_after_reindex" >> vacuum.txt
  $Q -tAc "select count(*) as rows_left from t" >> vacuum.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "what each method costs"
    run: cd /home/learner/lab/iam-t2 && test -s plans.txt && cat plans.txt
    expect: |
      5607|20000
      Aggregate  (cost=103.82..103.83 rows=1 width=8)
        ->  Bitmap Heap Scan on t  (cost=4.60..103.72 rows=40 width=0)
              Recheck Cond: (v = 42)
              ->  Bitmap Index Scan on t_v_btree  (cost=0.00..4.59 rows=40 width=0)
                    Index Cond: (v = 42)
      Aggregate  (cost=103.54..103.55 rows=1 width=8)
        ->  Bitmap Heap Scan on t  (cost=4.31..103.44 rows=40 width=0)
              Recheck Cond: (w = 42)
              ->  Bitmap Index Scan on t_w_hash  (cost=0.00..4.30 rows=40 width=0)
                    Index Cond: (w = 42)
      Aggregate  (cost=349.31..349.32 rows=1 width=8)
        ->  Bitmap Heap Scan on t  (cost=12.06..349.06 rows=101 width=0)
              Recheck Cond: ((b >= 100) AND (b <= 200))
              ->  Bitmap Index Scan on t_b_brin  (cost=0.00..12.03 rows=10000 width=0)
                    Index Cond: ((b >= 100) AND (b <= 200))
      Aggregate  (cost=289.05..289.06 rows=1 width=8)
        ->  Bitmap Heap Scan on t  (cost=35.83..278.01 rows=4415 width=0)
              Recheck Cond: (tags @> '{3}'::integer[])
              ->  Bitmap Index Scan on t_tags_gin  (cost=0.00..34.72 rows=4415 width=0)
                    Index Cond: (tags @> '{3}'::integer[])
  - name: "order, and a disabled path"
    run: cd /home/learner/lab/iam-t2 && test -s order.txt && cat order.txt
    expect: |
      Limit
        ->  Index Only Scan using t_v_btree on t
      Limit
        ->  Sort
              Sort Key: w
              ->  Seq Scan on t
      Aggregate  (cost=289.05..289.06 rows=1 width=8)
        ->  Bitmap Heap Scan on t  (cost=35.83..278.01 rows=4415 width=0)
              Disabled: true
              Recheck Cond: (tags @> '{3}'::integer[])
              ->  Bitmap Index Scan on t_tags_gin  (cost=0.00..34.72 rows=4415 width=0)
                    Index Cond: (tags @> '{3}'::integer[])
  - name: "what the scans reported"
    run: cd /home/learner/lab/iam-t2 && test -s stats.txt && cat stats.txt
    expect: |
      t_b_brin|1|1280
      t_pkey|0|0
      t_tags_gin|1|4415
      t_v_btree|1|40
      t_w_hash|1|40
  - name: "vacuum and a rebuild"
    run: cd /home/learner/lab/iam-t2 && test -s vacuum.txt && cat vacuum.txt
    expect: |
      index "t_pkey": pages: 57 in total, 0 newly deleted, 0 currently deleted, 0 reusable
      index "t_v_btree": pages: 20 in total, 0 newly deleted, 0 currently deleted, 0 reusable
      index "t_w_hash": pages: 130 in total, 0 newly deleted, 0 currently deleted, 0 reusable
      index "t_b_brin": pages: 3 in total, 0 newly deleted, 0 currently deleted, 0 reusable
      index "t_tags_gin": pages: 12 in total, 0 newly deleted, 1 currently deleted, 1 reusable
      20
      20
      19980
```
```task
id: p-iam-operator-classes-and-the-others
title: "Operator classes, an extension method, and the other engines"
folder: /home/learner/lab/iam-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/iam-t3
  cd /home/learner/lab/iam-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f methods.txt indexes.txt refusals.txt options.txt plans.txt order.txt stats.txt vacuum.txt opclasses.txt extension.txt mysql.txt sqlite.txt initdb.log lab.log iam3.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5608 the same way, with the same table, and stop it and remove the directory at the end.
  2. Record in `opclasses.txt` the port and the rows, then every method with how many operator classes it has, then every method with its distinct strategy numbers and its operators, then the strategies and operators of the integer B-tree family, then the support numbers and functions of the same family, then every integer operator class with its method and whether it is the default, and the refusal a B-tree index gets when it names a BRIN operator class.
  3. Record in `extension.txt` the bloom extension created with how many index methods there are afterwards and what bloom declares for order, uniqueness and multiple columns, then a bloom index on two columns with whether it can be scanned one row at a time, as a bitmap and returnably. Then the refusal a method of your own gets when handed a table handler, then one registered with the B-tree handler with its catalogue row, then the refusal an index on an integer column gets from it with how many operator classes name it, and how many index methods are left once it is dropped.
  4. Record in `mysql.txt` the indexes of a table in the other server engine with their types, then the indexes of an in memory table with theirs, then the type a request for a hash index on the default engine really gets, then the refusal a type the parser does not know gets, then the full text parser plugins, and the tables left once yours are dropped. Record in `sqlite.txt` a table of two thousand rows with an index and its schema, then the index list and the extended index info, then the plans an equality and an ordering get, then what one full text virtual table created with the plan a match gets, then the refusal an index naming a method gets, and how many index modules are compiled in.
hints:
  - 'The strategy and support numbers are two catalogues, joined to the method through the operator family'
  - 'The bloom method arrives with an extension and leaves with it, so read the census before and after'
  - 'A method registered with an existing handler is complete and still cannot index anything, which is the reading rather than a mistake'
  - 'Drop the tables you create in the other engine, and remove the SQLite file, so that running the task twice gives the same files'
solution: |
  cd /home/learner/lab/iam-t3
  W=/home/learner/lab/iam-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5608" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5608 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5608 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, w int, b int, tags int[])"
  $Q -q -c "insert into t select i, i % 500, i % 500, i, array[i % 7, i % 11] from generate_series(1, 20000) as i"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> opclasses.txt
  $Q -tAc "select amname, count(*) as operator_classes from pg_opclass o join pg_am a on a.oid = o.opcmethod group by amname order by amname" >> opclasses.txt
  $Q -tAc "select a.amname, count(distinct amopstrategy) as strategies, count(*) as operators from pg_amop p join pg_am a on a.oid = p.amopmethod group by a.amname order by a.amname" >> opclasses.txt
  $Q -tAc "select amopstrategy as strategy, amopopr::regoperator as operator from pg_amop p join pg_opfamily f on f.oid = p.amopfamily join pg_am a on a.oid = f.opfmethod where a.amname = 'btree' and f.opfname = 'integer_ops' and amoplefttype = 'int4'::regtype and amoprighttype = 'int4'::regtype order by amopstrategy" >> opclasses.txt
  $Q -tAc "select amprocnum as support_number, amproc::regproc as function from pg_amproc p join pg_opfamily f on f.oid = p.amprocfamily join pg_am a on a.oid = f.opfmethod where a.amname = 'btree' and f.opfname = 'integer_ops' and amproclefttype = 'int4'::regtype and amprocrighttype = 'int4'::regtype order by amprocnum" >> opclasses.txt
  $Q -tAc "select amname, opcname, opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.opcintype = 'int4'::regtype order by amname, opcname" >> opclasses.txt
  $Q -tAc "create index t_v_nosuchops on t using btree (v int4_minmax_ops)" >> opclasses.txt 2>&1
  $Q -tAc "create extension bloom" >> extension.txt 2>&1
  $Q -tAc "select count(*) as index_methods_with_bloom from pg_am where amtype = 'i'" >> extension.txt
  $Q -tAc "select amname, pg_indexam_has_property(oid, 'can_order') as can_order, pg_indexam_has_property(oid, 'can_unique') as can_unique, pg_indexam_has_property(oid, 'can_multi_col') as can_multi_col from pg_am where amname = 'bloom'" >> extension.txt
  $Q -q -c "create index t_bloom on t using bloom (v, w)"
  $Q -tAc "select c.relname, pg_index_has_property(c.oid, 'index_scan') as index_scan, pg_index_has_property(c.oid, 'bitmap_scan') as bitmap_scan, pg_index_column_has_property(c.oid, 1, 'returnable') as returnable from pg_class c where c.relname = 't_bloom'" >> extension.txt
  $Q -q -c "drop index t_bloom" -c "drop extension bloom"
  $Q -tAc "create access method myix type index handler heap_tableam_handler" >> extension.txt 2>&1
  $Q -tAc "create access method myix type index handler bthandler" >> extension.txt 2>&1
  $Q -tAc "select amname, amtype, amhandler::regproc as handler from pg_am where amname = 'myix'" >> extension.txt
  $Q -tAc "create index t_v_myix on t using myix (v)" >> extension.txt 2>&1
  $Q -tAc "select count(*) as operator_classes_for_myix from pg_opclass o join pg_am a on a.oid = o.opcmethod where a.amname = 'myix'" >> extension.txt
  $Q -q -c "drop access method myix"
  $Q -tAc "select count(*) as index_methods_left from pg_am where amtype = 'i'" >> extension.txt
  mysql learner -N -e "create table ix (id int primary key, v int, body text, fulltext (body)) engine = innodb; insert into ix values (1, 1, 'alpha beta'), (2, 2, 'gamma delta'); create index ix_v on ix (v) using btree; select index_name, index_type, non_unique from information_schema.statistics where table_schema = 'learner' and table_name = 'ix' order by index_name" >> mysql.txt 2>&1
  mysql learner -N -e "create table ixh (id int primary key, v int) engine = memory; create index ixh_v on ixh (v) using hash; select index_name, index_type from information_schema.statistics where table_schema = 'learner' and table_name = 'ixh' order by index_name" >> mysql.txt 2>&1
  mysql learner -N -e "create index ix_hash on ix (v) using hash; select index_name, index_type from information_schema.statistics where table_schema = 'learner' and table_name = 'ix' and index_name = 'ix_hash'" >> mysql.txt 2>&1
  mysql learner -N -e "create index ix_brin on ix (v) using brin" >> mysql.txt 2>&1
  mysql learner -N -e "select plugin_name, plugin_type from information_schema.plugins where plugin_type = 'FTPARSER' order by plugin_name" >> mysql.txt 2>&1
  mysql learner -N -e "drop table ix; drop table ixh; select count(*) as learner_tables_left from information_schema.tables where table_schema = 'learner'" >> mysql.txt 2>&1
  rm -f iam3.db
  sqlite3 iam3.db "create table s (id integer primary key, v int, body text); insert into s select value, value % 50, 'row ' || value from generate_series(1, 2000); create index s_v on s (v); analyze; select name, type from sqlite_master order by name" >> sqlite.txt
  sqlite3 iam3.db ".mode list" "pragma index_list(s)" "pragma index_xinfo(s_v)" >> sqlite.txt
  sqlite3 iam3.db "explain query plan select id from s where v = 7" "explain query plan select id from s order by v" >> sqlite.txt
  sqlite3 iam3.db "create virtual table ft using fts5(body); insert into ft select body from s limit 10; select count(*) as fts_objects from sqlite_master where name like 'ft%'; explain query plan select rowid from ft where ft match 'row'" >> sqlite.txt
  sqlite3 iam3.db "create index s_bad on s using btree (v)" >> sqlite.txt 2>&1
  sqlite3 iam3.db "select count(*) as index_modules_compiled_in from pragma_compile_options where compile_options like '%FTS%' or compile_options like '%RTREE%'" >> sqlite.txt
  rm -f iam3.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "operator classes and strategies"
    run: cd /home/learner/lab/iam-t3 && test -s opclasses.txt && cat opclasses.txt
    expect: |
      5608|20000
      brin|72
      btree|44
      gin|4
      gist|9
      hash|41
      spgist|7
      brin|21|422
      btree|5|285
      gin|10|15
      gist|29|100
      hash|1|48
      spgist|28|75
      1|<(integer,integer)
      2|<=(integer,integer)
      3|=(integer,integer)
      4|>=(integer,integer)
      5|>(integer,integer)
      1|btint4cmp
      2|btint4sortsupport
      3|pg_catalog.in_range
      4|btequalimage
      6|btint4skipsupport
      brin|int4_bloom_ops|f
      brin|int4_minmax_multi_ops|f
      brin|int4_minmax_ops|t
      btree|int4_ops|t
      hash|int4_ops|t
      ERROR:  operator class "int4_minmax_ops" does not exist for access method "btree"
  - name: "a method from an extension, and one of your own"
    run: cd /home/learner/lab/iam-t3 && test -s extension.txt && cat extension.txt
    expect: |
      CREATE EXTENSION
      7
      bloom|f|f|t
      t_bloom|f|t|f
      ERROR:  function heap_tableam_handler must return type index_am_handler
      CREATE ACCESS METHOD
      myix|i|bthandler
      ERROR:  data type integer has no default operator class for access method "myix"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
      0
      6
  - name: "index types in the other server"
    run: cd /home/learner/lab/iam-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      body	FULLTEXT	1
      ix_v	BTREE	1
      PRIMARY	BTREE	0
      ixh_v	HASH
      PRIMARY	HASH
      ix_hash	BTREE
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'brin' at line 1
      ngram	FTPARSER
      0
  - name: "one index structure and a module"
    run: cd /home/learner/lab/iam-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      s|table
      s_v|index
      sqlite_stat1|table
      0|s_v|0|c|0
      0|1|v|0|BINARY|1
      1|-1||0|BINARY|0
      QUERY PLAN
      `--SEARCH s USING COVERING INDEX s_v (v=?)
      QUERY PLAN
      `--SCAN s USING COVERING INDEX s_v
      6
      QUERY PLAN
      `--SCAN ft VIRTUAL TABLE INDEX 0:M1
      Error: in prepare, near "using": syntax error
        create index s_bad on s using btree (v)
                                ^--- error here
      5
```