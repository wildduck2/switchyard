---
id: the-index-and-sampling-modules
title: The index and sampling modules
summary: Install bloom, btree_gin and btree_gist, read what each one adds to the catalogue, index five columns with a signature index and watch the recheck throw away its false positives, then sample a fixed number of rows with tsm_system_rows and a fixed amount of time with tsm_system_time.
minutes: 50
objectives:
  - Install bloom, btree_gin, btree_gist, tsm_system_rows and tsm_system_time and read the objects each one adds
  - Read a new access method out of pg_am and its capabilities out of pg_indexam_has_property
  - Build a bloom index over five columns and compare it against a B-tree over the same five
  - Read Rows Removed by Index Recheck as the false positive count of a signature index
  - Set the signature length and the bits per column, and know the bounds of both
  - Index a plain integer with GIN and with GiST, and find the nearest value to a number
  - Sample exactly a hundred rows with system_rows and a bounded amount of work with system_time
---

Five of the modules on the shelf are about indexes and sampling. Three of them add a way to index something the server already knows how to compare, and two of them add a way to read part of a table instead of all of it. They are in one lesson because they are all the same kind of thing: a plug into an interface the server defines, delivered as a shared library and a handful of catalogue rows, with no new SQL syntax and no new types to store.

The three index modules do not all plug in at the same place. Two of them, `btree_gin` and `btree_gist`, add operator classes to access methods that are already there, so the only thing that changes is which column types GIN and GiST will accept. The third, `bloom`, adds a whole access method of its own, which is why it is the one that is not trusted and the one with a row in `pg_am`. The two sampling modules add a sampling method, which is a smaller interface again: one function returning a handler, and a name you may write after the word `tablesample`.

The lab is the course database. One table of two hundred thousand rows is built and dropped on the way through, beside the course MySQL and a SQLite file. Nothing here changes the server.

## The five on the shelf

Their versions, their comments, and the flag that decides who may install them.

```console runnable
$ psql -w -X -d learner -c "select name, default_version, trusted, requires::text as requires, a.comment from pg_available_extensions a join pg_available_extension_versions v using (name) where name in ('bloom', 'btree_gin', 'btree_gist', 'tsm_system_rows', 'tsm_system_time') and v.version = a.default_version order by 1"
      name       | default_version | trusted | requires |                             comment                              
-----------------+-----------------+---------+----------+------------------------------------------------------------------
 bloom           | 1.0             | f       |          | bloom access method - signature file based index
 btree_gin       | 1.3             | t       |          | support for indexing common datatypes in GIN
 btree_gist      | 1.8             | t       |          | support for indexing common datatypes in GiST
 tsm_system_rows | 1.0             | t       |          | TABLESAMPLE method which accepts number of rows as a limit
 tsm_system_time | 1.0             | t       |          | TABLESAMPLE method which accepts time in milliseconds as a limit
(5 rows)
```

Four of the five are trusted and `bloom` is not. The control files say why, or rather the absence in one of them does.

```console runnable
$ cat /usr/share/postgresql/18/extension/bloom.control
# bloom extension
comment = 'bloom access method - signature file based index'
default_version = '1.0'
module_pathname = '$libdir/bloom'
relocatable = true
```

```console runnable
$ cat /usr/share/postgresql/18/extension/btree_gin.control
# btree_gin extension
comment = 'support for indexing common datatypes in GIN'
default_version = '1.3'
module_pathname = '$libdir/btree_gin'
relocatable = true
trusted = true
```

There is no `trusted` line in the bloom control file at all, and a missing line means false. The module whose install statement creates an access method is the one the server will not let a non-superuser install, because an access method is server wide machinery and the other four only teach an existing method about more types. Both files name a library under `$libdir`, so all five are C modules, and `relocatable = true` on both means you may put their objects in any schema and move them later.

Install all five. Nothing is printed.

```console runnable
$ psql -w -X -q -d learner -c "create extension bloom" -c "create extension btree_gin" -c "create extension btree_gist" -c "create extension tsm_system_rows" -c "create extension tsm_system_time"
```

## What five statements added

The bill, per catalogue, for the five of them.

```console runnable
$ psql -w -X -d learner -c "select e.extname, c.relname as catalog, count(*) as objects from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_class c on c.oid = d.classid where e.extname in ('bloom', 'btree_gin', 'btree_gist', 'tsm_system_rows', 'tsm_system_time') group by 1, 2 order by 1, 2"
     extname     |   catalog   | objects 
-----------------+-------------+---------
 bloom           | pg_am       |       1
 bloom           | pg_opclass  |       2
 bloom           | pg_opfamily |       2
 bloom           | pg_proc     |       1
 btree_gin       | pg_opclass  |      29
 btree_gin       | pg_opfamily |      29
 btree_gin       | pg_proc     |      87
 btree_gist      | pg_opclass  |      26
 btree_gist      | pg_operator |      12
 btree_gist      | pg_opfamily |      26
 btree_gist      | pg_proc     |     212
 btree_gist      | pg_type     |      12
 tsm_system_rows | pg_proc     |       1
 tsm_system_time | pg_proc     |       1
(14 rows)
```

The shapes are wildly different. `tsm_system_rows` and `tsm_system_time` are one function each and nothing else, which is the whole module. `bloom` is four rows: an access method, two operator classes, the two families behind them, and one function. `btree_gin` is twenty nine operator classes with twenty nine families and eighty seven support functions, with no operators and no types, because every operator it needs already exists. `btree_gist` is the largest at two hundred and twelve functions, and it is the only one of the five that brings types and operators of its own.

The three functions that are not support functions are the handlers.

```console runnable
$ psql -w -X -d learner -c "select proname, pg_get_function_result(p.oid) as result from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname in ('bloom', 'tsm_system_rows', 'tsm_system_time') order by 1"
   proname   |      result      
-------------+------------------
 blhandler   | index_am_handler
 system_rows | tsm_handler
 system_time | tsm_handler
(3 rows)
```

A handler is the single entry point of a plug in. The server calls it once and gets back a structure full of function pointers; everything else the module does is reached through that structure. `blhandler` returns `index_am_handler` and the two sampling functions return `tsm_handler`, which is the difference between the two interfaces in one column. There is more about what is inside those structures in [[access-method-interfaces]].

## A new access method

`bloom` put a row in `pg_am` beside the six that come with the server.

```console runnable
$ psql -w -X -d learner -c "select amname, amtype, amhandler::text as handler from pg_am where amname in ('bloom', 'btree', 'gin', 'gist', 'brin', 'hash', 'spgist') order by 1"
 amname | amtype |   handler   
--------+--------+-------------
 bloom  | i      | blhandler
 brin   | i      | brinhandler
 btree  | i      | bthandler
 gin    | i      | ginhandler
 gist   | i      | gisthandler
 hash   | i      | hashhandler
 spgist | i      | spghandler
(7 rows)
```

The `amtype` of `i` means an index access method, and the handler name is the function from the previous reading. As far as the rest of the server is concerned, `bloom` is now exactly as real as `btree`: you may write `using bloom` in a create index statement, the planner will consider it, and `\d` will print it.

What the server knows about each method is not in that row. It is in a function that asks the handler.

```console runnable
$ psql -w -X -d learner -c "select a.amname, pg_indexam_has_property(a.oid, 'can_order') as can_order, pg_indexam_has_property(a.oid, 'can_unique') as can_unique, pg_indexam_has_property(a.oid, 'can_multi_col') as can_multi_col, pg_indexam_has_property(a.oid, 'can_exclude') as can_exclude, pg_indexam_has_property(a.oid, 'can_include') as can_include from pg_am a where a.amtype = 'i' order by 1"
 amname | can_order | can_unique | can_multi_col | can_exclude | can_include 
--------+-----------+------------+---------------+-------------+-------------
 bloom  | f         | f          | t             | f           | f
 brin   | f         | f          | t             | f           | f
 btree  | t         | t          | t             | t           | t
 gin    | f         | f          | t             | f           | f
 gist   | f         | f          | t             | t           | t
 hash   | f         | f          | f             | t           | f
 spgist | f         | f          | f             | t           | t
(7 rows)
```

Five questions, seven methods, and no two rows alike. `btree` is the only method that can order rows and the only one that can enforce uniqueness, which is the catalogue reason a primary key is always a B-tree. `bloom` can do exactly one of the five: several columns in one index. It cannot order, cannot be unique, cannot back an exclusion constraint and cannot carry included columns. That single `t` is the module's entire reason to exist, and the four `f` values are the price. [[indexes]] has the same table read the other way round, from the point of view of the index you are choosing.

## One operator class per type, one operator in it

An access method with no operator classes can index nothing. Bloom ships two.

```console runnable
$ psql -w -X -d learner -c "select opcname, opcintype::regtype::text as type, opcdefault from pg_opclass o join pg_am am on am.oid = o.opcmethod join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'bloom' order by 1"
 opcname  |  type   | opcdefault 
----------+---------+------------
 int4_ops | integer | t
 text_ops | text    | t
(2 rows)
```

Integer and text, both marked default, and that is the complete list. There is no class for `bigint`, none for `date`, none for `numeric`. The module is not refusing to support them out of spite: a signature index hashes a value into bits, so any type with a hash function could in principle be indexed, and the module simply ships the two classes its authors wrote.

Inside the integer class, the operators the index can answer.

```console runnable
$ psql -w -X -d learner -c "select amopstrategy, amopopr::regoperator::text as operator from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am a on a.oid = o.opcmethod where a.amname = 'bloom' and o.opcname = 'int4_ops') order by 1"
 amopstrategy |      operator      
--------------+--------------------
            1 | =(integer,integer)
(1 row)
```

One strategy, which is equality. That is the second half of the bloom story and the half people forget: the index answers `=` and nothing else. No ranges, no ordering, no prefix matching, no inequality. Everything the module does is built on asking several equality questions at once.

## A table with five columns to ask about

Two hundred thousand rows, five columns worth asking about, a `bigint` column that is not indexable by bloom, and a fixed width padding column so the heap is big enough for an index to be worth reading. Autovacuum is turned off on the table and a vacuum is run by hand, so the visibility map is in a known state and nothing moves under the plans that follow.

```console runnable
$ psql -w -X -q -d learner -c "create table ix_t (id int primary key, a int not null, b int not null, c int not null, d text not null, e text not null, f bigint not null, pad char(200) not null) with (parallel_workers = 0, autovacuum_enabled = false)" -c "insert into ix_t select i, i % 100, (i / 100) % 100, (i / 10000) % 100, 'd' || ((i / 20) % 100), 'e' || ((i / 200) % 100), i, 'x' from generate_series(1, 200000) i" -c "vacuum analyze ix_t"
```

```console runnable
$ psql -w -X -d learner -c "select count(*) as rows, pg_size_pretty(pg_relation_size('ix_t')) as heap, pg_relation_size('ix_t') / 8192 as pages, count(distinct a) as a_values, count(distinct c) as c_values, count(distinct d) as d_values from ix_t"
  rows  | heap  | pages | a_values | c_values | d_values 
--------+-------+-------+----------+----------+----------
 200000 | 52 MB |  6667 |      100 |       21 |      100
(1 row)
```

Fifty two megabytes in six thousand six hundred and sixty seven pages. The five columns have a hundred distinct values each, except `c` which has twenty one, and they are built out of different digits of the row number so that a query on two of them is selective in a way a query on one of them is not.

The three queries this section is about, and how many rows each one matches.

```console runnable
$ psql -w -X -d learner -c "select (select count(*) from ix_t where a = 5 and c = 1) as a_and_c, (select count(*) from ix_t where d = 'd10') as d_alone, (select count(*) from ix_t where c = 1 and e = 'e50') as c_and_e"
 a_and_c | d_alone | c_and_e 
---------+---------+---------
     100 |    2000 |     200
(1 row)
```

A hundred rows, two thousand rows, two hundred rows: a twentieth of a percent, one percent, a tenth of a percent. All three are selective enough that an index should beat reading fifty two megabytes, if there is an index that can answer them.

## Two indexes over the same five columns

A B-tree over the five columns and a bloom index over the same five.

```console runnable
$ psql -w -X -q -d learner -c "create index ix_bt on ix_t using btree (a, b, c, d, e)" -c "create index ix_bl on ix_t using bloom (a, b, c, d, e)"
```

```console runnable
$ psql -w -X -d learner -c "select indexrelid::regclass::text as index, pg_size_pretty(pg_relation_size(indexrelid)) as size, pg_relation_size(indexrelid) / 8192 as pages from pg_index where indrelid = 'ix_t'::regclass order by 1"
   index   |  size   | pages 
-----------+---------+-------
 ix_bl     | 3152 kB |   394
 ix_bt     | 7944 kB |   993
 ix_t_pkey | 4408 kB |   551
(3 rows)
```

The B-tree is seven thousand nine hundred and forty four kilobytes and the bloom index is three thousand one hundred and fifty two, two and a half times smaller over the same data. The reason is that the bloom index does not store the data. It stores a fixed number of bits per row, with each column's value hashed into a few of them, and a fixed size per row means the index size is a function of the row count alone. Nothing about the values, their length or their number of distinct values changes it.

The definition reads back with no parameters.

```console runnable
$ psql -w -X -d learner -c "select indexdef from pg_indexes where indexname = 'ix_bl'"
                           indexdef                            
---------------------------------------------------------------
 CREATE INDEX ix_bl ON public.ix_t USING bloom (a, b, c, d, e)
(1 row)
```

## The queries the B-tree answers

The first query names the first column of the B-tree and the third.

```console runnable
$ psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(f) from ix_t where a = 5 and c = 1"
                             QUERY PLAN                              
---------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Bitmap Heap Scan on ix_t (actual rows=100.00 loops=1)
         Recheck Cond: ((a = 5) AND (c = 1))
         Heap Blocks: exact=100
         ->  Bitmap Index Scan on ix_bt (actual rows=100.00 loops=1)
               Index Cond: ((a = 5) AND (c = 1))
               Index Searches: 1
(7 rows)
```

The B-tree wins, and the shape is the ordinary one: a bitmap index scan that finds a hundred rows, then a bitmap heap scan that visits a hundred pages. There is no line about rows removed, because a B-tree index entry either satisfies the condition or is never returned.

All five columns, with the exact row.

```console runnable
$ psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(f) from ix_t where a = 5 and b = 1 and c = 1 and d = 'd5' and e = 'e50'"
                                            QUERY PLAN                                            
--------------------------------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Index Scan using ix_bt on ix_t (actual rows=1.00 loops=1)
         Index Cond: ((a = 5) AND (b = 1) AND (c = 1) AND (d = 'd5'::text) AND (e = 'e50'::text))
         Index Searches: 1
(4 rows)
```

An index scan with the whole condition inside it, one row, no recheck. This is the case a multicolumn B-tree is for, and no signature index will ever beat it.

## The queries it does not

The third query names only `d`, the fourth column of the index. A B-tree cannot start a search in the middle of its key, so the five column B-tree is no use to it. Both indexes are still there, and the planner picks.

```console runnable
$ psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(f) from ix_t where d = 'd10'"
                              QUERY PLAN                              
----------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Bitmap Heap Scan on ix_t (actual rows=2000.00 loops=1)
         Recheck Cond: (d = 'd10'::text)
         Rows Removed by Index Recheck: 2426
         Heap Blocks: exact=566
         ->  Bitmap Index Scan on ix_bl (actual rows=4426.00 loops=1)
               Index Cond: (d = 'd10'::text)
               Index Searches: 1
(8 rows)
```

This is the whole point of the module. The bloom index returned four thousand four hundred and twenty six rows, the recheck threw away two thousand four hundred and twenty six of them, and two thousand were the real answer. The discarded rows are the false positives: rows whose five hashed values happened to set the same bits as the value being looked for. The `Recheck Cond` line is not a formality here as it is for a bitmap scan over a B-tree, it is what makes the answer correct, because a signature match is a maybe and the only way to turn a maybe into a yes is to look at the row.

The fourth query names the third and fifth columns, two of the five, with neither of them first.

```console runnable
$ psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(f) from ix_t where c = 1 and e = 'e50'"
                             QUERY PLAN                              
---------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Bitmap Heap Scan on ix_t (actual rows=200.00 loops=1)
         Recheck Cond: ((c = 1) AND (e = 'e50'::text))
         Rows Removed by Index Recheck: 104
         Heap Blocks: exact=50
         ->  Bitmap Index Scan on ix_bl (actual rows=304.00 loops=1)
               Index Cond: ((c = 1) AND (e = 'e50'::text))
               Index Searches: 1
(8 rows)
```

Three hundred and four rows from the index, a hundred and four thrown away, two hundred kept. Nothing about the index changed between these two queries: the same three hundred and ninety four pages of signatures answer any subset of the five columns, which is the one thing a B-tree over the same five columns cannot do.

Without the bloom index the planner has nothing left.

```console runnable
$ psql -w -X -q -d learner -c "drop index ix_bl"
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(f) from ix_t where d = 'd10'"
            QUERY PLAN             
-----------------------------------
 Aggregate
   ->  Seq Scan on ix_t
         Filter: (d = 'd10'::text)
(3 rows)
```

A sequential scan over fifty two megabytes to find two thousand rows. That is the alternative the bloom index was beating, and it is why reading nine hundred and sixty pages and discarding half of what they pointed at was the cheaper plan.

## A longer signature

The signature length is a storage parameter, in bits, and raising it means fewer collisions.

```console runnable
$ psql -w -X -q -d learner -c "create index ix_bl on ix_t using bloom (a, b, c, d, e) with (length = 256)"
```

```console runnable
$ psql -w -X -d learner -c "select indexdef from pg_indexes where indexname = 'ix_bl'" -c "select reloptions from pg_class where relname = 'ix_bl'"
                                     indexdef                                      
-----------------------------------------------------------------------------------
 CREATE INDEX ix_bl ON public.ix_t USING bloom (a, b, c, d, e) WITH (length='256')
(1 row)

  reloptions  
--------------
 {length=256}
(1 row)
```

The parameter is echoed back in the definition and sits in `reloptions` like any other storage parameter.

```console runnable
$ psql -w -X -d learner -c "select pg_size_pretty(pg_relation_size('ix_bl')) as longer_signature, pg_relation_size('ix_bl') / 8192 as pages"
 longer_signature | pages 
------------------+-------
 7488 kB          |   936
(1 row)
```

Two hundred and fifty six bits instead of eighty, and the index is nine hundred and thirty six pages instead of three hundred and ninety four, which is slightly larger than the whole five column B-tree. The planner notices.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(f) from ix_t where d = 'd10'"
            QUERY PLAN             
-----------------------------------
 Aggregate
   ->  Seq Scan on ix_t
         Filter: (d = 'd10'::text)
(3 rows)
```

The sequential scan is back. A longer signature would have thrown away fewer false positives, but the index it has to read first grew faster than the heap visits it saves, and at that size reading the table beats reading the index. The number to tune is not the one that makes the index most accurate, it is the one that makes the total cheapest, and on this table that number is the default.

## Bits per column, and the bounds of both

Each column gets its own number of bits in the signature, and the default is two.

```console runnable
$ psql -w -X -q -d learner -c "drop index ix_bl" -c "create index ix_bl on ix_t using bloom (a, b, c, d, e) with (length = 128, col1 = 3, col2 = 3, col3 = 3, col4 = 3, col5 = 3)"
```

```console runnable
$ psql -w -X -d learner -c "select indexdef from pg_indexes where indexname = 'ix_bl'"
                                                              indexdef                                                               
-------------------------------------------------------------------------------------------------------------------------------------
 CREATE INDEX ix_bl ON public.ix_t USING bloom (a, b, c, d, e) WITH (length='128', col1='3', col2='3', col3='3', col4='3', col5='3')
(1 row)
```

Six parameters, all echoed back. The arithmetic to keep in mind is that the sum of the per column bits is how many bits one row sets, so five columns at three bits each set fifteen of a hundred and twenty eight, and a row whose fifteen bits are all set by chance is a false positive. More bits per column means a more distinctive signature and more of the signature used up by every row.

Both parameters have bounds, and the error says what they are.

```console runnable
$ psql -w -X -d learner -c "create index ix_len on ix_t using bloom (a) with (length = 4097)" 2>&1 | head -2
ERROR:  value 4097 out of bounds for option "length"
DETAIL:  Valid values are between "1" and "4096".
```

```console runnable
$ psql -w -X -d learner -c "create index ix_col on ix_t using bloom (a) with (col1 = 4096)" 2>&1 | head -2
ERROR:  value 4096 out of bounds for option "col1"
DETAIL:  Valid values are between "1" and "4095".
```

One to four thousand and ninety six bits of signature, and one to four thousand and ninety five bits for a single column, which is one less because a column cannot use the whole thing.

## What bloom will not do

Back to the default index, and then four statements that fail.

```console runnable
$ psql -w -X -q -d learner -c "drop index ix_bl" -c "create index ix_bl on ix_t using bloom (a, b, c, d, e)"
```

```console runnable
$ psql -w -X -d learner -c "create unique index ix_u on ix_t using bloom (a)" 2>&1 | head -1
ERROR:  access method "bloom" does not support unique indexes
```

```console runnable
$ psql -w -X -d learner -c "create index ix_i on ix_t using bloom (a) include (b)" 2>&1 | head -1
ERROR:  access method "bloom" does not support included columns
```

```console runnable
$ psql -w -X -d learner -c "create index ix_o on ix_t using bloom (a desc)" 2>&1 | head -1
ERROR:  access method "bloom" does not support ASC/DESC options
```

Three refusals that are the three `f` values from the capability table, said out loud by the create index statement. The fourth refusal is about types.

```console runnable
$ psql -w -X -d learner -c "create index ix_f on ix_t using bloom (f)" 2>&1 | head -2
ERROR:  data type bigint has no default operator class for access method "bloom"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

The `bigint` column has no bloom operator class, and the hint is the generic one about naming a class yourself, which is no help at all when the module ships none for the type.

The last refusal is not a refusal, it is a plan.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select id from ix_t where a > 5 limit 1"
       QUERY PLAN        
-------------------------
 Limit
   ->  Seq Scan on ix_t
         Filter: (a > 5)
(3 rows)
```

An inequality on an indexed column, and a sequential scan. The index exists, it covers `a`, and the planner will not use it, because the operator class holds one strategy and it is equality. A bloom index is invisible to every query that is not a conjunction of equality tests.

```console runnable
$ psql -w -X -q -d learner -c "drop index ix_bl" -c "drop index ix_bt"
```

## Twenty nine types in GIN and twenty six in GiST

The other two modules add no access method. They add operator classes to GIN and to GiST, which is a list of types.

```console runnable
$ psql -w -X -d learner -c "select count(distinct opcintype) as types, string_agg(distinct opcintype::regtype::text, ', ' order by opcintype::regtype::text) as list from pg_opclass o join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'btree_gin'"
 types |                                                                                                                                                             list                                                                                                                                                             
-------+------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
    29 | "char", anyenum, bigint, bit, bit varying, boolean, bytea, character, character varying, cidr, date, double precision, inet, integer, interval, macaddr, macaddr8, money, name, numeric, oid, real, smallint, text, time with time zone, time without time zone, timestamp with time zone, timestamp without time zone, uuid
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "select count(distinct opcintype) as types, string_agg(distinct opcintype::regtype::text, ', ' order by opcintype::regtype::text) as list from pg_opclass o join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'btree_gist'"
 types |                                                                                                                                            list                                                                                                                                             
-------+---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
    26 | anyenum, bigint, bit, bit varying, boolean, bytea, character, cidr, date, double precision, inet, integer, interval, macaddr, macaddr8, money, numeric, oid, real, smallint, text, time with time zone, time without time zone, timestamp with time zone, timestamp without time zone, uuid
(1 row)
```

Twenty nine and twenty six, and the two lists are nearly the same: everything a B-tree can order, which is the point of both module names. `btree_gin` has three the other does not, `character varying`, `name` and the one character internal type, and both have `anyenum`, which is a pseudo type standing in for every enum you have ever created.

Neither list is what either module is usually installed for. A GIN index on a plain integer, taken on its own, is a worse B-tree. These classes exist so that a scalar column can sit in the same index as an array, a `jsonb` document or a range, which is covered in [[the-other-index-types]]. What this lesson does instead is look at the scalar case on its own, because what it costs is worth knowing before you put a scalar in a GIN index for the other reason.

## A GIN index on a plain integer

A GIN index and a B-tree index on the same integer column.

```console runnable
$ psql -w -X -q -d learner -c "create index ix_gin_a on ix_t using gin (a)" -c "create index ix_bt_a on ix_t using btree (a)"
```

```console runnable
$ psql -w -X -d learner -c "select indexrelid::regclass::text as index, pg_size_pretty(pg_relation_size(indexrelid)) as size from pg_index where indrelid = 'ix_t'::regclass order by 1"
   index   |  size   
-----------+---------
 ix_bt_a   | 1440 kB
 ix_gin_a  | 816 kB
 ix_t_pkey | 4408 kB
(3 rows)
```

The GIN index is eight hundred and sixteen kilobytes and the B-tree is one thousand four hundred and forty. GIN is smaller because it stores each distinct value once with a compressed list of row pointers behind it, and this column has a hundred distinct values over two hundred thousand rows. The more repetition in the column, the bigger that advantage gets.

With both indexes present the planner chooses.

```console runnable
$ psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(*) from ix_t where a = 5"
                                QUERY PLAN                                 
---------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Index Only Scan using ix_bt_a on ix_t (actual rows=2000.00 loops=1)
         Index Cond: (a = 5)
         Heap Fetches: 0
         Index Searches: 1
(5 rows)
```

It took the B-tree, and the reason is in the plan: an index only scan with no heap fetches at all. The query counts rows matching a value, the B-tree holds that value, and after the vacuum every page is marked all visible, so the answer comes out of the index without touching the table.

Drop the B-tree and ask again.

```console runnable
$ psql -w -X -q -d learner -c "drop index ix_bt_a"
```

```console runnable
$ psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(*) from ix_t where a = 5"
                               QUERY PLAN                                
-------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Bitmap Heap Scan on ix_t (actual rows=2000.00 loops=1)
         Recheck Cond: (a = 5)
         Heap Blocks: exact=2000
         ->  Bitmap Index Scan on ix_gin_a (actual rows=2000.00 loops=1)
               Index Cond: (a = 5)
               Index Searches: 1
(7 rows)
```

The same two thousand rows, from the GIN index, at the cost of visiting two thousand heap blocks. A GIN index cannot do an index only scan, because its entries do not hold a copy of the indexed value in a form the executor can return. That is the cost of the smaller index, and on a count that reads nothing else it is the difference between zero page visits and two thousand.

## The range operators GIN inherited

A GIN index on a scalar can do something it could not do before version fourteen.

```console runnable
$ psql -w -X -d learner -c "select count(*) as above from ix_t where a > 97"
 above 
-------
  4000
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from ix_t where a > 97"
                QUERY PLAN                 
-------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ix_t
         Recheck Cond: (a > 97)
         ->  Bitmap Index Scan on ix_gin_a
               Index Cond: (a > 97)
(5 rows)
```

An inequality, answered from the GIN index. The strategies in the family say why.

```console runnable
$ psql -w -X -d learner -c "select amopstrategy, amopopr::regoperator::text as operator from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am a on a.oid = o.opcmethod where a.amname = 'gin' and o.opcname = 'int4_ops') order by 1"
 amopstrategy |      operator       
--------------+---------------------
            1 | <(integer,integer)
            2 | <=(integer,integer)
            3 | =(integer,integer)
            4 | >=(integer,integer)
            5 | >(integer,integer)
(5 rows)
```

Five strategy numbers, which are the five B-tree strategies: less than, less than or equal, equal, greater than or equal, greater than. The `btree_gin` class is not a hash of the value, it is the value, stored in GIN's structure in sort order, so a range of keys is a range of entries. This is the sense in which the module name is literal, and it is also the clearest contrast with bloom's single strategy in the same position.

```console runnable
$ psql -w -X -q -d learner -c "drop index ix_gin_a"
```

## The key types and the distance operators

`btree_gist` was the module with types and operators of its own. The types first.

```console runnable
$ psql -w -X -d learner -c "select t.typname, t.typlen from pg_type t join pg_depend d on d.objid = t.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'btree_gist' and t.typlen > 0 order by 2"
   typname   | typlen 
-------------+--------
 gbtreekey2  |      2
 gbtreekey4  |      4
 gbtreekey8  |      8
 gbtreekey16 |     16
 gbtreekey32 |     32
(5 rows)
```

Five fixed width types of two, four, eight, sixteen and thirty two bytes, plus a variable width one and the six array types the catalogue creates alongside them. These are the keys GiST stores in its inner pages: not your value, but a two value summary of a whole subtree of values, which is how a method built for boxes and polygons ends up able to index an integer. The size is chosen by the type being indexed, which is why there are five of them.

The operators.

```console runnable
$ psql -w -X -d learner -c "select count(*) as operators, string_agg(distinct oprname, ' ') as name, string_agg(oprleft::regtype::text, ', ' order by oprleft::regtype::text) as left_types from pg_operator o join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'btree_gist'"
 operators | name |                                                                          left_types                                                                          
-----------+------+--------------------------------------------------------------------------------------------------------------------------------------------------------------
        12 | <->  | bigint, date, double precision, integer, interval, money, oid, real, smallint, time without time zone, timestamp with time zone, timestamp without time zone
(1 row)
```

Twelve operators, all of them spelled the same way, one per orderable type. A distance operator is what makes a nearest neighbour search possible, and these twelve are the reason to put a scalar column in a GiST index when a B-tree would otherwise be better.

## The nearest neighbour an integer can have

A GiST index on the same integer column.

```console runnable
$ psql -w -X -q -d learner -c "create index ix_gist_a on ix_t using gist (a)"
```

```console runnable
$ psql -w -X -d learner -c "select pg_size_pretty(pg_relation_size('ix_gist_a')) as gist_on_an_integer"
 gist_on_an_integer 
--------------------
 3960 kB
(1 row)
```

Three thousand nine hundred and sixty kilobytes, which is two and a half times the B-tree, for a column a B-tree indexes perfectly well. Here is what it buys.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select id, a from ix_t order by a <-> 50 limit 5"
                QUERY PLAN                
------------------------------------------
 Limit
   ->  Index Scan using ix_gist_a on ix_t
         Order By: (a <-> 50)
(3 rows)
```

An index scan with the ordering inside it, and no sort node above it. The server is walking the GiST tree in order of distance from fifty, pulling rows out nearest first, and stopping when the limit is satisfied. A B-tree cannot produce this plan for any value: it can walk its keys in order, but the order asked for here is by distance from a number, and that order is not the key order. [[explain-and-the-planner]] has more on reading an ordering that sits inside a scan rather than above it.

The rows, with a second ordering key so the ties come out in a fixed order.

```console runnable
$ psql -w -X -d learner -c "select id, a, a <-> 50 as distance from ix_t order by a <-> 50, id limit 5"
 id  | a  | distance 
-----+----+----------
  50 | 50 |        0
 150 | 50 |        0
 250 | 50 |        0
 350 | 50 |        0
 450 | 50 |        0
(5 rows)
```

Five rows at distance zero, because two thousand rows hold the value fifty. Excluding the value itself shows the next ring out.

```console runnable
$ psql -w -X -d learner -c "select id, a, a <-> 50 as distance from ix_t where a <> 50 order by a <-> 50, id limit 4"
 id  | a  | distance 
-----+----+----------
  49 | 49 |        1
  51 | 51 |        1
 149 | 49 |        1
 151 | 51 |        1
(4 rows)
```

Distance one, from both directions, which is what a nearest neighbour search is for. The same question with a B-tree needs two queries and a union, one walking up from fifty and one walking down, and then a merge by distance in the client.

Equality still works through the GiST index.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from ix_t where a = 5"
                  QUERY PLAN                   
-----------------------------------------------
 Aggregate
   ->  Index Only Scan using ix_gist_a on ix_t
         Index Cond: (a = 5)
(3 rows)
```

An index only scan, which GiST can do and GIN cannot, because a GiST leaf entry holds the value itself.

```console runnable
$ psql -w -X -q -d learner -c "drop index ix_gist_a"
```

## Exactly a hundred rows

The two sampling modules add methods, not functions you call. Their names go where `system` and `bernoulli` go.

```console runnable
$ psql -w -X -d learner -c "select count(*) as exactly_a_hundred from ix_t tablesample system_rows(100)"
 exactly_a_hundred 
-------------------
               100
(1 row)
```

A hundred rows, exactly. That is the whole module: the built in `system` method takes a percentage of pages and gives you however many rows those pages happen to hold, and `system_rows` takes a row count and keeps reading pages until it has that many.

```console runnable
$ psql -w -X -d learner -c "select count(*) as one from ix_t tablesample system_rows(1)"
 one 
-----
   1
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "select count(*) as more_than_the_table from ix_t tablesample system_rows(500000)"
 more_than_the_table 
---------------------
              200000
(1 row)
```

One row for a sample of one, and the whole table for a sample larger than the table. Neither is an error, which makes the method safe to point at a table whose size you do not know.

A negative count is an error.

```console runnable
$ psql -w -X -d learner -c "select count(*) from ix_t tablesample system_rows(-1)" 2>&1 | head -1
ERROR:  sample size must not be negative
```

And the method does not take a seed.

```console runnable
$ psql -w -X -d learner -c "select count(*) from ix_t tablesample system_rows(100) repeatable (42)" 2>&1 | head -1
ERROR:  tablesample method system_rows does not support REPEATABLE
```

That refusal is worth reading twice. `repeatable` is the clause that makes a sample reproducible, and the two built in methods accept it. This one does not, so there is no way to ask it for the same hundred rows again. If you need a repeatable sample of a fixed size, the way to get it is a repeatable percentage sample with a limit on top, not this method.

The plan names the method and its argument.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from ix_t tablesample system_rows(100)"
                  QUERY PLAN                   
-----------------------------------------------
 Aggregate
   ->  Sample Scan on ix_t
         Sampling: system_rows ('100'::bigint)
(3 rows)
```

A sample scan, with the method and the argument it was given. There is no index involved and there never is: a sampling method is handed pages by the executor and decides which rows to return.

## Fifty milliseconds of pages

The other method takes a time instead of a count.

```console runnable
$ psql -w -X -d learner -c "select count(*) > 0 as got_rows, count(*) <= 200000 as no_more_than_the_table from ix_t tablesample system_time(50)"
 got_rows | no_more_than_the_table 
----------+------------------------
 t        | t
(1 row)
```

The count is not printed, because it cannot be: the method reads pages until the clock runs out, so the answer depends on how fast the machine is and what is in cache. What can be checked is that it returned something and no more than the table holds. This is the method for a dashboard query that must come back inside a budget and may be approximate, and it is a poor choice for anything that has to agree with itself twice.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from ix_t tablesample system_time(50)"
                       QUERY PLAN                       
--------------------------------------------------------
 Aggregate
   ->  Sample Scan on ix_t
         Sampling: system_time ('50'::double precision)
(3 rows)
```

The argument is a double, in milliseconds.

## What the built in methods do instead

The two methods that need no module, both with a seed so they are reproducible.

```console runnable
$ psql -w -X -d learner -c "select (select count(*) from ix_t tablesample system(1) repeatable (42)) as system_one_percent, (select count(*) from ix_t tablesample bernoulli(1) repeatable (42)) as bernoulli_one_percent"
 system_one_percent | bernoulli_one_percent 
--------------------+-----------------------
               1650 |                  1949
(1 row)
```

One percent of two hundred thousand rows is two thousand. `bernoulli` returned one thousand nine hundred and forty nine, because it considers every row independently with a one in a hundred chance and the answer wobbles around two thousand. `system` returned one thousand six hundred and fifty, because it considers every page independently and then takes all thirty rows on each page it chose, so its answer wobbles a great deal more while being far cheaper to produce. Neither returns two thousand, and neither is wrong. There is more about generating and sampling data in [[loading-and-unloading-data]].

## Where a sample cannot go

The clause is part of the from list, and it attaches to a table.

```console runnable
$ psql -w -X -d learner -c "select count(*) from (select id from ix_t) s tablesample system_rows(10)" 2>&1 | head -2
ERROR:  syntax error at or near "tablesample"
LINE 1: select count(*) from (select id from ix_t) s tablesample sys...
```

A subquery is a syntax error: the grammar does not allow the clause there at all.

```console runnable
$ psql -w -X -q -d learner -c "create view ix_v as select * from ix_t"
```

```console runnable
$ psql -w -X -d learner -c "select count(*) from ix_v tablesample system_rows(10)" 2>&1 | head -2
ERROR:  TABLESAMPLE clause can only be applied to tables and materialized views
LINE 1: select count(*) from ix_v tablesample system_rows(10)
```

A view is a different refusal, from later in the parse, and the message names what is allowed. A view has no pages, so there is nothing to sample; a materialized view does have pages and is accepted.

```console runnable
$ psql -w -X -q -d learner -c "drop view ix_v"
```

A sampled table is still a table, so it joins.

```console runnable
$ psql -w -X -d learner -c "select count(*) as sampled_rows_joined from ix_t tablesample system_rows(50) join generate_series(1, 200000) g on g = ix_t.id"
 sampled_rows_joined 
---------------------
                  50
(1 row)
```

Fifty rows sampled, fifty rows joined. The sample happens first and the join sees only what came out of it, which is the useful shape for trying a query on a slice of a large table without waiting for the whole of it.

## The same questions in MySQL

A table of the same shape, twenty thousand rows of it.

```console runnable
$ mysql learner -e "drop table if exists ix_m_t; create table ix_m_t (id int primary key, a int not null, b int not null, c int not null, d varchar(20) not null) engine=innodb"
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 25000; insert into ix_m_t with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select n, n % 100, (n div 100) % 100, (n div 10000) % 100, concat('d', (n div 20) % 100) from s"
```

```console runnable
$ mysql learner -e "select count(*) as n, count(distinct a) as a_values, count(distinct c) as c_values, count(distinct d) as d_values from ix_m_t"
n	a_values	c_values	d_values
20000	100	3	100
```

Two indexes, one on the first column and one over four columns, and statistics.

```console runnable
$ mysql learner -e "create index ix_m_a on ix_m_t (a); create index ix_m_abcd on ix_m_t (a, b, c, d); analyze table ix_m_t"
Table	Op	Msg_type	Msg_text
learner.ix_m_t	analyze	status	OK
```

```console runnable
$ mysql learner -e "select (select count(*) from ix_m_t where a = 5 and c = 1) as a_and_c, (select count(*) from ix_m_t where d = 'd10') as d_alone"
a_and_c	d_alone
100	200
```

The query that names the first column and the third.

```console runnable
$ mysql learner -e "explain select count(*) from ix_m_t where a = 5 and c = 1" | cut -f5,6,7,12
type	possible_keys	key	Extra
ref	ix_m_a,ix_m_abcd	ix_m_abcd	Using where; Using index
```

The composite index, used as a `ref` lookup on its first column with the rest of the condition applied as a filter, and `Using index` because every column the query needs is in the index. This is the same answer Postgres gave for the same query.

The query that names only the fourth column.

```console runnable
$ mysql learner -e "explain select count(*) from ix_m_t where d = 'd10'" | cut -f5,6,7,12
type	possible_keys	key	Extra
index	ix_m_abcd	ix_m_abcd	Using where; Using index
```

The type is `index`, which in this plan output means a full scan of the index rather than a lookup in it. MySQL will read every entry of the four column index from end to end, apply the condition to each one, and never touch the table. That is cheaper than scanning the table, and it is linear in the size of the index, which is the thing a signature index is for and the thing InnoDB has no answer to. There is no bloom index, no signature index and no equivalent of one in any engine shipped with the server, so the arrangement to reach for instead is one index per column and the index merge the optimizer can build out of two of them.

Sampling, where the syntax exists and the implementation does not.

```console runnable
$ mysql learner -e "explain select count(*) from ix_m_t tablesample system (1)" 2>&1 | head -1
ERROR 3889 (HY000) at line 1: Secondary engine operation failed. Reason: "No secondary engine defined for at least one of the query tables".
```

```console runnable
$ mysql learner -e "select count(*) from ix_m_t tablesample bernoulli (1)" 2>&1 | head -1
ERROR 3889 (HY000) at line 1: Secondary engine operation failed. Reason: "No secondary engine defined for at least one of the query tables".
```

The clause parses, which means the grammar has it, and then the server says there is no secondary engine, because `tablesample` in MySQL is a feature of the column store the clause is routed to and not of InnoDB. On this server the answer is that the syntax is present and the capability is absent, which is worse than a plain syntax error because you have to read the message to find out.

What is left is sorting the whole table by a random number.

```console runnable
$ mysql learner -e "explain select * from ix_m_t order by rand() limit 5" | cut -f5,6,7,12
type	possible_keys	key	Extra
index	NULL	ix_m_abcd	Using index; Using temporary; Using filesort
```

```console runnable
$ mysql learner -e "select count(*) as five from (select * from ix_m_t order by rand() limit 5) s"
five
5
```

A full index scan, a temporary table and a filesort, to return five rows. That is the cost of a random sample in an engine with no sampling method: the server generates a random number for every row in the table and sorts twenty thousand of them to find the five smallest. On a large table this is the query that gets killed.

```console runnable
$ mysql learner -e "select count(*) as index_rows from information_schema.statistics where table_schema = 'learner' and table_name = 'ix_m_t'"
index_rows
6
```

```console runnable
$ mysql learner -e "drop table ix_m_t"
```

## The same questions in SQLite

Twenty thousand rows in one file, with a small second table to join to, and statistics.

```console runnable
$ sqlite3 /home/learner/disc/ix1/ix.db "create table t (id integer primary key, a int, b int, c int, d text)" "insert into t (id, a, b, c, d) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select n, n % 100, (n / 100) % 100, (n / 10000) % 100, 'd' || ((n / 20) % 100) from s" "create table dim (a int primary key, label text)" "insert into dim select distinct a, 'l' || a from t" "analyze" "select count(*) as rows from t"
20000
```

SQLite has nothing to install, no access methods to add and no sampling clause. It does have a bloom filter, in a place nobody expects.

```console runnable
$ sqlite3 /home/learner/disc/ix1/ix.db "explain query plan select count(*) from t cross join dim on dim.a = t.a where dim.label = 'l5'"
QUERY PLAN
|--SCAN t
|--BLOOM FILTER ON dim (a=?)
`--SEARCH dim USING INDEX sqlite_autoindex_dim_1 (a=?)
```

The `BLOOM FILTER ON dim (a=?)` line is a bloom filter built at run time, during this query, and thrown away when it finishes. The planner is about to look up twenty thousand values in a small table, so it first builds a filter of the keys that table holds and tests each value against it, which skips the real lookup for every value that is certainly absent. It is the same data structure as the Postgres module and the opposite arrangement: not an index you create and maintain, but a decision the planner makes for one join of one query.

```console runnable
$ sqlite3 /home/learner/disc/ix1/ix.db "select count(*) as joined from t cross join dim on dim.a = t.a where dim.label = 'l5'"
200
```

A query on two columns with no index gets no filter and no index, because there is nothing to filter against.

```console runnable
$ sqlite3 /home/learner/disc/ix1/ix.db "explain query plan select count(*) from t where c = 1 and d = 'd10'"
QUERY PLAN
`--SCAN t
```

Sampling does not exist, and the clause is not in the grammar.

```console runnable
$ sqlite3 /home/learner/disc/ix1/ix.db "select count(*) from t tablesample system (1)" 2>&1 | head -2
Error: in prepare, near "system": syntax error
  select count(*) from t tablesample system (1)
```

```console runnable
$ sqlite3 /home/learner/disc/ix1/ix.db "explain query plan select * from t order by random() limit 5"
QUERY PLAN
|--SCAN t
`--USE TEMP B-TREE FOR ORDER BY
```

```console runnable
$ sqlite3 /home/learner/disc/ix1/ix.db "select count(*) as five from (select * from t order by random() limit 5)"
5
```

The same temporary B-tree for the same reason as MySQL, and the same advice: on a large table, sort a cheap column and not the whole row, or pick row identifiers by arithmetic and fetch those.

```console runnable
$ sqlite3 /home/learner/disc/ix1/ix.db "select count(*) as modules from pragma_module_list() where name in ('rtree', 'fts5', 'csv', 'bloom')"
2
```

Two of the four module names are present, which are `rtree` and `fts5`. There is no bloom module to load and nothing to install, because the filter is inside the query planner and not a thing a user can ask for.

## Clearing up

Drop the table and the five extensions.

```console runnable
$ psql -w -X -q -d learner -c "drop table ix_t" -c "drop extension bloom" -c "drop extension btree_gin" -c "drop extension btree_gist" -c "drop extension tsm_system_rows" -c "drop extension tsm_system_time"
```

```console runnable
$ psql -w -X -d learner -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace) as public_relations, (select count(*) from pg_am where amname = 'bloom') as bloom_methods"
 extensions | public_relations | bloom_methods 
------------+------------------+---------------
          1 |                0 |             0
(1 row)
```

One extension left, which is plpgsql, nothing in public, and no bloom row in `pg_am` because dropping the extension took the access method with it.

```console runnable
$ mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'ix_m%'"
tables_left
0
```

```console runnable
$ rm -f /home/learner/disc/ix1/ix.db
```

```console runnable
$ ls /home/learner/disc/ix1/ix.db || true
ls: cannot access '/home/learner/disc/ix1/ix.db': No such file or directory
```

## What to remember

A module that adds an operator class teaches an existing access method about more types, and a module that adds an access method is server wide machinery, which is why `bloom` is the only one of these five that is not trusted.

The capability table from `pg_indexam_has_property` is worth reading once per method. A bloom index can do exactly one thing a B-tree cannot and four things a B-tree can do that it cannot.

A bloom operator class holds one strategy, which is equality. Every query with an inequality, an ordering or a prefix is invisible to the index, whatever columns it names.

The index size of a bloom index is the row count times the signature length. Nothing about the data changes it, which makes it the one index whose size you can calculate before you build it.

Rows Removed by Index Recheck under a bloom index scan is the false positive count. The recheck is not bookkeeping there, it is what makes the answer correct, because a signature match is a maybe.

A multicolumn B-tree answers a query that starts at its first column, and a bloom index over the same columns answers any subset of them. Choosing between them is choosing which queries you can predict.

A longer signature throws away fewer false positives and makes the index bigger. There is a length past which reading the index costs more than the heap visits it saves, and the planner goes back to a sequential scan without telling you why.

A GIN index on a scalar is smaller than a B-tree and cannot do an index only scan. A GiST index on a scalar is larger than a B-tree and can produce a nearest neighbour plan, which no B-tree can.

`system_rows` returns exactly the number of rows you asked for and does not accept a seed, so a repeatable sample of a fixed size has to be built out of a repeatable percentage and a limit.

`system_time` returns however many rows fit in the time you gave it, so its answer is different every run by design.
```quiz
id: q-ix-trusted
question: Of the five modules in this lesson, bloom is the only one that is not trusted. What is it about bloom that makes the difference?
options:
  - text: Its install statement creates an access method, which is server wide machinery, while the other four only add operator classes to methods that already exist.
    correct: true
    explain: A trusted module may be installed by any role with create on the database. Adding types to GIN and GiST changes nothing outside the database, and adding an access method puts a row in pg_am and a handler in the server, so the control file leaves the trusted line out and the install needs a superuser.
  - text: It reads a file from the data directory, so a role that may install it may read any file there.
    why: That is the reason the extended synonym dictionary template is untrusted. Bloom reads no files.
  - text: It is the only one of the five with a shared library, so it is the only one the dynamic loader has to map.
    why: Both control files in the lesson name a library under $libdir, and so do the other three. All five are C modules.
  - text: It has no default version, so the install statement has to be given one explicitly.
    why: Its control file sets default_version to 1.0 and the catalogue reading shows that version.
```
```quiz
id: q-ix-strategy
question: The bloom operator class for integer holds one strategy, which is the equality operator. What does that single row rule out?
options:
  - text: Every query whose condition on an indexed column is anything other than equality, including ranges, orderings and prefix matches.
    correct: true
    explain: An index can only answer a condition whose operator is in the class. One strategy means one operator, so the inequality in the lesson got a sequential scan even though the column was indexed, and no amount of tuning changes that.
  - text: Indexing more than one column in a single bloom index.
    why: The capability table shows can_multi_col is true for bloom, and the lesson's index covers five columns. Several columns is the one thing the module is for.
  - text: Using the index when the query names only some of the indexed columns.
    why: Any subset works, which is the point. The restriction is on the operator, not on which columns appear.
  - text: Storing text columns, since the single strategy is written for integers.
    why: There are two classes, one for integer and one for text, each with its own equality operator. The lesson indexes three integer columns and two text ones in the same index.
```
```quiz
id: q-ix-size
question: A bloom index on two hundred thousand rows came out at three thousand one hundred and fifty two kilobytes. What would make that number change?
options:
  - text: The row count and the signature length, and nothing else.
    correct: true
    explain: Every row contributes a fixed number of bits, so the size is rows times length. Raising length from eighty to two hundred and fifty six took the index from three hundred and ninety four pages to nine hundred and thirty six, and that is the only lever there is.
  - text: The number of distinct values in the indexed columns.
    why: A B-tree or a GIN index gets smaller when values repeat. A signature index stores one fixed size signature per row whatever the values are.
  - text: The width of the text columns in the index.
    why: The values are hashed into bits and never stored, so a long string and a short one contribute the same number of bits.
  - text: Whether the table has been vacuumed since the index was built.
    why: A vacuum can remove dead entries, but nothing in this lab deleted a row. The size came out the same on both probe runs.
```
```quiz
id: q-ix-recheck
question: A bloom index scan reported four thousand four hundred and twenty six rows, with two thousand four hundred and twenty six removed by the index recheck and two thousand left. What are the removed rows?
options:
  - text: They are false positives, rows whose hashed values set the same signature bits as the value being looked for, so the index could not rule them out.
    correct: true
    explain: A signature match says maybe, never yes. The recheck visits each candidate row and applies the real condition, and the rows it discards are the price of a small index. Raising the signature length lowers that count and raises the size.
  - text: Rows that were deleted but whose index entries had not been cleaned up yet.
    why: That shows up as a difference between index entries and live rows after a delete. Nothing was deleted here, and the removed rows are live rows that simply do not match.
  - text: Rows the bitmap had to recheck because it ran out of memory and became lossy.
    why: A lossy bitmap reports Heap Blocks as lossy rather than exact. This plan says exact, and the recheck is happening because bloom always needs one.
  - text: Rows that matched the condition but were not visible to this transaction.
    why: Invisible rows are filtered by the visibility check, not reported as removed by the recheck. The table was vacuumed and nothing else was writing.
```
```quiz
id: q-ix-subset
question: The lesson's B-tree and bloom index cover the same five columns. Which queries went to which?
options:
  - text: The B-tree answered the queries whose conditions started at its first column, and the bloom index answered the ones that named a subset not including it.
    correct: true
    explain: A B-tree search starts at the leading key column, so a condition on the fourth column alone leaves it with nothing to do but read every entry. A bloom signature has no first column, so any subset of the five is the same amount of work.
  - text: The B-tree answered everything, because it holds the values and the bloom index only holds hashes.
    why: It answered two of the four queries. For the other two the planner chose the bloom index, and after that index was dropped it fell back to a sequential scan.
  - text: The bloom index answered everything selective and the B-tree only the exact five column lookup.
    why: The B-tree also answered the query on the first and third columns, as a bitmap scan over a hundred rows.
  - text: The planner alternated, since the two indexes have the same cost over the same columns.
    why: The costs are not the same and the choice was not arbitrary. Each plan in the lesson names one index for a reason the condition explains.
```
```quiz
id: q-ix-longer
question: Raising the signature length to two hundred and fifty six bits made the planner go back to a sequential scan for a query the shorter index had answered. Why?
options:
  - text: The index grew to nine hundred and thirty six pages, and reading it plus the heap visits it saves came to more than reading the table.
    correct: true
    explain: A bloom scan reads the whole index. At eighty bits that is three hundred and ninety four pages against six thousand six hundred and sixty seven in the heap, which is worth it; at two hundred and fifty six it is nine hundred and thirty six, and the arithmetic turns over. The best length is the cheapest total, not the fewest false positives.
  - text: The longer signature made the index lossier, so the recheck would have discarded more rows.
    why: It is the other way round. More bits per row means fewer collisions and fewer false positives. The index got better at its job and too expensive to read.
  - text: The length parameter is only honoured up to a hundred and twenty eight bits, so the index was built wrong.
    why: The bound is four thousand and ninety six, and the definition and reloptions both echoed two hundred and fifty six back. The index is exactly what was asked for.
  - text: Changing a storage parameter invalidates the statistics, so the planner had no estimate for the column.
    why: Statistics belong to the table, not the index, and nothing in the lesson re-analyzed anything between the two plans.
```
```quiz
id: q-ix-gin-scalar
question: A GIN index on an integer column was smaller than a B-tree on the same column, and the planner still preferred the B-tree. What did the B-tree do that GIN could not?
options:
  - text: An index only scan, with no heap fetches, because a B-tree entry holds a copy of the value the query needs.
    correct: true
    explain: GIN entries do not hold the indexed value in a form the executor can return, so a GIN plan is always a bitmap scan followed by heap visits. Here that was two thousand heap blocks against none, which is why the larger index won.
  - text: Answer the equality condition at all, since GIN needs an array or a document on the left.
    why: After the B-tree was dropped the GIN index answered the same query and found the same two thousand rows. That is exactly what btree_gin is for.
  - text: Use fewer index pages, because the B-tree is more compact for repeated values.
    why: The sizes were eight hundred and sixteen kilobytes for GIN against one thousand four hundred and forty for the B-tree. GIN is the smaller one, because it stores each distinct value once.
  - text: Answer the condition without a recheck, which GIN always needs.
    why: The GIN plan's recheck is the ordinary bitmap recheck and discarded nothing. The difference the plan shows is the two thousand heap blocks.
```
```quiz
id: q-ix-gist-order
question: With a GiST index on an integer column, ordering by the distance from fifty produced an index scan with the ordering inside it. Why can a B-tree never produce that plan?
options:
  - text: A B-tree can walk its keys in key order, and the order asked for is by distance from a value, which is not the key order.
    correct: true
    explain: GiST holds a summary of a subtree in each inner entry, so it can compute a lower bound on the distance to anything below that entry and visit subtrees nearest first. A B-tree has no such bound, so the same question needs two walks, one in each direction, and a merge.
  - text: A B-tree has no operator class for integer, so the distance operator cannot be resolved.
    why: The integer B-tree class is the oldest one there is. What it lacks is the distance operator, which arrived with btree_gist, and the ordered scan that uses it.
  - text: The ordering operator is only defined for the gbtreekey types, which a B-tree cannot store.
    why: The twelve operators take ordinary types on both sides, including integer. The gbtreekey types are what GiST stores internally, not what the operator takes.
  - text: A B-tree index scan cannot return rows in any order unless the index was created with an explicit sort direction.
    why: An ordinary B-tree scan is ordered by definition, which is why can_order is the one property only btree has. The problem is which order was asked for.
```
```quiz
id: q-ix-sample
question: You need a sample of exactly five hundred rows, and you need the same five hundred rows again tomorrow. What do the two sampling modules give you?
options:
  - text: Neither of them on its own, because system_rows gives the exact count but refuses the repeatable clause, so a reproducible fixed size sample has to be a repeatable percentage with a limit on top.
    correct: true
    explain: The refusal in the lesson is explicit, and system_time is worse for this because its count depends on the clock. A repeatable bernoulli or system sample with a seed gives the same rows every time, and a limit cuts it to the size you want.
  - text: system_rows with a repeatable clause, which is what the clause is for.
    why: The lesson's attempt returned an error saying the method does not support repeatable. Only the two built in methods accept a seed.
  - text: system_time with a long enough budget, which reads the table in a fixed order.
    why: It reads until the clock runs out, so its answer depends on machine speed and cache state. It is the least reproducible of the four.
  - text: system_rows alone, since a sampling method with no seed still visits pages in file order and is therefore stable.
    why: The method starts from a random page and the count is the only thing it guarantees. The error about repeatable is the server saying so.
```

```task
id: p-ix-modules
title: "Five modules and a new access method"
folder: /home/learner/lab/index-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/index-1
  cd /home/learner/lab/index-1
  rm -f modules.txt method.txt classes.txt done.txt
  for E in bloom btree_gin btree_gist tsm_system_rows tsm_system_time; do psql -w -X -q -d learner -c "drop extension if exists $E cascade" > /dev/null 2>&1; done
goal: |
  Read the five index and sampling modules off the shelf, install them, and find out what each one put in the catalogue, writing four files in /home/learner/lab/index-1. Nothing is installed to begin with. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `modules.txt` -- the five modules with their default version, trusted flag and comment, then the count of trusted lines in the bloom control file and the trusted line of the btree_gin one, then the catalogue bill of all five after installing them.
  2. `method.txt` -- the three handler functions with the type each one returns, then the access method row one of the modules added with its type and handler, then the five capabilities of every index access method the server now has.
  3. `classes.txt` -- the operator classes bloom added with their input type and default flag, then the strategies in its integer operator family, then the strategies in the GIN integer family for comparison, then the number of input types the two support modules cover, then the fixed width key types one of them brings with their lengths.
  4. `done.txt` -- the counts of extensions, of relations in public, of bloom access methods and of key types after all five modules have been dropped.
hints:
  - 'The trusted flag lives on pg_available_extension_versions, which has a row per version, so join it to pg_available_extensions and keep only the row whose version is the default one.'
  - 'A control file with no trusted line at all is an untrusted module, so the reading that proves it is a count of matching lines rather than the line itself.'
  - 'The capabilities are not columns of pg_am. They come from pg_indexam_has_property, which takes the method oid and a property name.'
  - 'An operator family holds the strategies, and the family behind a class is its opcfamily, so read pg_amop with that oid.'
solution: |
  cd /home/learner/lab/index-1
  rm -f modules.txt method.txt classes.txt done.txt
  echo "on the shelf:" > modules.txt
  psql -w -X -d learner -tA -F '|' -c "select a.name, a.default_version, v.trusted, a.comment from pg_available_extensions a join pg_available_extension_versions v using (name) where v.version = a.default_version and a.name in ('bloom', 'btree_gin', 'btree_gist', 'tsm_system_rows', 'tsm_system_time') order by 1" >> modules.txt
  echo "the trusted lines in the control files:" >> modules.txt
  grep -c trusted /usr/share/postgresql/18/extension/bloom.control >> modules.txt
  grep -h trusted /usr/share/postgresql/18/extension/btree_gin.control >> modules.txt
  psql -w -X -q -d learner -c "create extension bloom" -c "create extension btree_gin" -c "create extension btree_gist" -c "create extension tsm_system_rows" -c "create extension tsm_system_time"
  echo "the bill:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, d.classid::regclass::text, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname in ('bloom', 'btree_gin', 'btree_gist', 'tsm_system_rows', 'tsm_system_time') group by 1, 2 order by 1, 2" >> modules.txt
  echo "the handlers:" > method.txt
  psql -w -X -d learner -tA -F '|' -c "select proname, pg_get_function_result(p.oid) from pg_proc p join pg_depend d on d.objid = p.oid join pg_extension e on e.oid = d.refobjid where e.extname in ('bloom', 'tsm_system_rows', 'tsm_system_time') order by 1" >> method.txt
  echo "the new access method:" >> method.txt
  psql -w -X -d learner -tA -F '|' -c "select amname, amtype, amhandler::text from pg_am where amname = 'bloom'" >> method.txt
  echo "what every index method can do:" >> method.txt
  psql -w -X -d learner -tA -F '|' -c "select a.amname, pg_indexam_has_property(a.oid, 'can_order'), pg_indexam_has_property(a.oid, 'can_unique'), pg_indexam_has_property(a.oid, 'can_multi_col'), pg_indexam_has_property(a.oid, 'can_exclude'), pg_indexam_has_property(a.oid, 'can_include') from pg_am a where a.amtype = 'i' order by 1" >> method.txt
  echo "the bloom operator classes:" > classes.txt
  psql -w -X -d learner -tA -F '|' -c "select o.opcname, o.opcintype::regtype::text, o.opcdefault from pg_opclass o join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'bloom' order by 1" >> classes.txt
  echo "the strategies in the bloom integer family:" >> classes.txt
  psql -w -X -d learner -tA -F '|' -c "select amopstrategy, amopopr::regoperator::text from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am a on a.oid = o.opcmethod where a.amname = 'bloom' and o.opcname = 'int4_ops') order by 1" >> classes.txt
  echo "the strategies in the gin integer family:" >> classes.txt
  psql -w -X -d learner -tA -F '|' -c "select amopstrategy, amopopr::regoperator::text from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am a on a.oid = o.opcmethod where a.amname = 'gin' and o.opcname = 'int4_ops') order by 1" >> classes.txt
  echo "the types the two support modules cover:" >> classes.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, count(distinct o.opcintype) from pg_opclass o join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where e.extname in ('btree_gin', 'btree_gist') group by 1 order by 1" >> classes.txt
  echo "the key types btree_gist stores:" >> classes.txt
  psql -w -X -d learner -tA -F '|' -c "select t.typname, t.typlen from pg_type t join pg_depend d on d.objid = t.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'btree_gist' and t.typlen > 0 order by 2" >> classes.txt
  psql -w -X -q -d learner -c "drop extension bloom" -c "drop extension btree_gin" -c "drop extension btree_gist" -c "drop extension tsm_system_rows" -c "drop extension tsm_system_time"
  echo "nothing left:" > done.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace) as public_relations, (select count(*) from pg_am where amname = 'bloom') as bloom_methods, (select count(*) from pg_type where typname like 'gbtreekey%') as key_types" >> done.txt
checks:
  - name: "the five modules and their catalogue bill"
    run: cd /home/learner/lab/index-1 && test -s modules.txt && cat modules.txt
    expect: |
      on the shelf:
      bloom|1.0|f|bloom access method - signature file based index
      btree_gin|1.3|t|support for indexing common datatypes in GIN
      btree_gist|1.8|t|support for indexing common datatypes in GiST
      tsm_system_rows|1.0|t|TABLESAMPLE method which accepts number of rows as a limit
      tsm_system_time|1.0|t|TABLESAMPLE method which accepts time in milliseconds as a limit
      the trusted lines in the control files:
      0
      trusted = true
      the bill:
      bloom|pg_am|1
      bloom|pg_opclass|2
      bloom|pg_opfamily|2
      bloom|pg_proc|1
      btree_gin|pg_opclass|29
      btree_gin|pg_opfamily|29
      btree_gin|pg_proc|87
      btree_gist|pg_opclass|26
      btree_gist|pg_operator|12
      btree_gist|pg_opfamily|26
      btree_gist|pg_proc|212
      btree_gist|pg_type|12
      tsm_system_rows|pg_proc|1
      tsm_system_time|pg_proc|1
  - name: "the handlers, the method and what it can do"
    run: cd /home/learner/lab/index-1 && test -s method.txt && cat method.txt
    expect: |
      the handlers:
      blhandler|index_am_handler
      system_rows|tsm_handler
      system_time|tsm_handler
      the new access method:
      bloom|i|blhandler
      what every index method can do:
      bloom|f|f|t|f|f
      brin|f|f|t|f|f
      btree|t|t|t|t|t
      gin|f|f|t|f|f
      gist|f|f|t|t|t
      hash|f|f|f|t|f
      spgist|f|f|f|t|t
  - name: "two operator classes and one strategy"
    run: cd /home/learner/lab/index-1 && test -s classes.txt && cat classes.txt
    expect: |
      the bloom operator classes:
      int4_ops|integer|t
      text_ops|text|t
      the strategies in the bloom integer family:
      1|=(integer,integer)
      the strategies in the gin integer family:
      1|<(integer,integer)
      2|<=(integer,integer)
      3|=(integer,integer)
      4|>=(integer,integer)
      5|>(integer,integer)
      the types the two support modules cover:
      btree_gin|29
      btree_gist|26
      the key types btree_gist stores:
      gbtreekey2|2
      gbtreekey4|4
      gbtreekey8|8
      gbtreekey16|16
      gbtreekey32|32
  - name: "nothing left behind"
    run: cd /home/learner/lab/index-1 && test -s done.txt && cat done.txt
    expect: |
      nothing left:
      1|0|0|0
```

```task
id: p-ix-bloom
title: "A signature index over five columns"
folder: /home/learner/lab/index-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/index-2
  cd /home/learner/lab/index-2
  rm -f sizes.txt plans.txt length.txt done.txt
  for E in bloom btree_gin btree_gist tsm_system_rows tsm_system_time; do psql -w -X -q -d learner -c "drop extension if exists $E cascade" > /dev/null 2>&1; done
  psql -w -X -q -d learner -c "drop table if exists ix2_t" -c "create extension bloom" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table ix2_t (id int primary key, a int not null, b int not null, c int not null, d text not null, e text not null, f bigint not null, pad char(200) not null) with (parallel_workers = 0, autovacuum_enabled = false)" -c "insert into ix2_t select i, i % 100, (i / 100) % 100, (i / 10000) % 100, 'd' || ((i / 20) % 100), 'e' || ((i / 200) % 100), i, 'x' from generate_series(1, 200000) i" -c "vacuum analyze ix2_t" > /dev/null 2>&1
goal: |
  Build a bloom index over five columns beside a B-tree over the same five, find out which queries go to which, and read what the signature length costs, writing four files in /home/learner/lab/index-2. The table ix2_t of two hundred thousand rows is already there, vacuumed, with the module installed. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `sizes.txt` -- the table with its row count, heap size, page count and the distinct values in two of its columns, then how many rows each of the three queries matches, then the two indexes with their size and page count after you build them, then the definition of the signature index.
  2. `plans.txt` -- four plans measured with analyze and no timings or buffers: the query on the first and third columns, the query on all five, the query on the fourth column alone and the query on the third and fifth, then the plan for the fourth column alone once the signature index has been dropped.
  3. `length.txt` -- a signature index built with a length of two hundred and fifty six with its definition, its storage parameters, its size and page count and the plan that query now gets, then the definition of one built with a length of a hundred and twenty eight and three bits for each of the five columns, then the two errors a length of four thousand and ninety seven and a column width of four thousand and ninety six give.
  4. `done.txt` -- the four statements bloom refuses, which are a unique index, an index with an included column, an index with a sort direction and an index on the bigint column, then the plan an inequality on an indexed column gets, then the counts of extensions, of this task's relations and of bloom access methods after the table and the module have been dropped.
hints:
  - 'The queries in the plans file have to read a column that is not in either index, otherwise both indexes can answer them without touching the table and the comparison says nothing.'
  - 'Turn buffers off explicitly in the explain options. From version eighteen they are on whenever analyze is, and the numbers depend on what is in cache.'
  - 'The line that says how many rows the recheck discarded only appears under analyze, and it is the number the whole task is about.'
  - 'The length and the per column widths are storage parameters, so they go in a with clause on the create index statement and come back in pg_indexes and in reloptions.'
solution: |
  cd /home/learner/lab/index-2
  rm -f sizes.txt plans.txt length.txt done.txt
  echo "the table:" > sizes.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) as rows, pg_size_pretty(pg_relation_size('ix2_t')) as heap, pg_relation_size('ix2_t') / 8192 as pages, count(distinct a) as a_values, count(distinct d) as d_values from ix2_t" >> sizes.txt
  echo "what the three queries match:" >> sizes.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from ix2_t where a = 5 and c = 1) as a_and_c, (select count(*) from ix2_t where d = 'd10') as d_alone, (select count(*) from ix2_t where c = 1 and e = 'e50') as c_and_e" >> sizes.txt
  psql -w -X -q -d learner -c "create index ix2_bt on ix2_t using btree (a, b, c, d, e)" -c "create index ix2_bl on ix2_t using bloom (a, b, c, d, e)"
  echo "the two indexes:" >> sizes.txt
  psql -w -X -d learner -tA -F '|' -c "select indexrelid::regclass::text, pg_size_pretty(pg_relation_size(indexrelid)), pg_relation_size(indexrelid) / 8192 as pages from pg_index where indrelid = 'ix2_t'::regclass order by 1" >> sizes.txt
  echo "the bloom definition:" >> sizes.txt
  psql -w -X -d learner -tAc "select indexdef from pg_indexes where indexname = 'ix2_bl'" >> sizes.txt
  echo "the first column and the third:" > plans.txt
  psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(f) from ix2_t where a = 5 and c = 1" >> plans.txt
  echo "all five columns:" >> plans.txt
  psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(f) from ix2_t where a = 5 and b = 1 and c = 1 and d = 'd5' and e = 'e50'" >> plans.txt
  echo "the fourth column alone:" >> plans.txt
  psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(f) from ix2_t where d = 'd10'" >> plans.txt
  echo "the third and the fifth:" >> plans.txt
  psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(f) from ix2_t where c = 1 and e = 'e50'" >> plans.txt
  psql -w -X -q -d learner -c "drop index ix2_bl"
  echo "with no signature index at all:" >> plans.txt
  psql -w -X -d learner -c "explain (costs off) select count(f) from ix2_t where d = 'd10'" >> plans.txt
  psql -w -X -q -d learner -c "create index ix2_bl on ix2_t using bloom (a, b, c, d, e) with (length = 256)"
  echo "a longer signature:" > length.txt
  psql -w -X -d learner -tAc "select indexdef from pg_indexes where indexname = 'ix2_bl'" >> length.txt
  psql -w -X -d learner -tAc "select reloptions::text from pg_class where relname = 'ix2_bl'" >> length.txt
  psql -w -X -d learner -tA -F '|' -c "select pg_size_pretty(pg_relation_size('ix2_bl')), pg_relation_size('ix2_bl') / 8192 as pages" >> length.txt
  psql -w -X -d learner -c "explain (costs off) select count(f) from ix2_t where d = 'd10'" >> length.txt
  psql -w -X -q -d learner -c "drop index ix2_bl" -c "create index ix2_bl on ix2_t using bloom (a, b, c, d, e) with (length = 128, col1 = 3, col2 = 3, col3 = 3, col4 = 3, col5 = 3)"
  echo "bits per column:" >> length.txt
  psql -w -X -d learner -tAc "select indexdef from pg_indexes where indexname = 'ix2_bl'" >> length.txt
  echo "the bounds:" >> length.txt
  psql -w -X -d learner -c "create index ix2_len on ix2_t using bloom (a) with (length = 4097)" >> length.txt 2>&1
  psql -w -X -d learner -c "create index ix2_col on ix2_t using bloom (a) with (col1 = 4096)" >> length.txt 2>&1
  psql -w -X -q -d learner -c "drop index ix2_bl" -c "create index ix2_bl on ix2_t using bloom (a, b, c, d, e)"
  echo "four refusals:" > done.txt
  psql -w -X -d learner -c "create unique index ix2_u on ix2_t using bloom (a)" >> done.txt 2>&1
  psql -w -X -d learner -c "create index ix2_i on ix2_t using bloom (a) include (b)" >> done.txt 2>&1
  psql -w -X -d learner -c "create index ix2_o on ix2_t using bloom (a desc)" >> done.txt 2>&1
  psql -w -X -d learner -c "create index ix2_f on ix2_t using bloom (f)" >> done.txt 2>&1
  echo "an inequality on an indexed column:" >> done.txt
  psql -w -X -d learner -c "explain (costs off) select id from ix2_t where a > 5 limit 1" >> done.txt
  psql -w -X -q -d learner -c "drop table ix2_t" -c "drop extension bloom"
  echo "nothing left:" >> done.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relname like 'ix2%') as this_tasks_relations, (select count(*) from pg_am where amname = 'bloom') as bloom_methods" >> done.txt
checks:
  - name: "the table and the two indexes"
    run: cd /home/learner/lab/index-2 && test -s sizes.txt && cat sizes.txt
    expect: |
      the table:
      200000|52 MB|6667|100|100
      what the three queries match:
      100|2000|200
      the two indexes:
      ix2_bl|3152 kB|394
      ix2_bt|7944 kB|993
      ix2_t_pkey|4408 kB|551
      the bloom definition:
      CREATE INDEX ix2_bl ON public.ix2_t USING bloom (a, b, c, d, e)
  - name: "five plans over the same five columns"
    run: cd /home/learner/lab/index-2 && test -s plans.txt && cat plans.txt
    expect: |
      the first column and the third:
                                    QUERY PLAN                              
      ----------------------------------------------------------------------
       Aggregate (actual rows=1.00 loops=1)
         ->  Bitmap Heap Scan on ix2_t (actual rows=100.00 loops=1)
               Recheck Cond: ((a = 5) AND (c = 1))
               Heap Blocks: exact=100
               ->  Bitmap Index Scan on ix2_bt (actual rows=100.00 loops=1)
                     Index Cond: ((a = 5) AND (c = 1))
                     Index Searches: 1
      (7 rows)

      all five columns:
                                                  QUERY PLAN                                            
      --------------------------------------------------------------------------------------------------
       Aggregate (actual rows=1.00 loops=1)
         ->  Index Scan using ix2_bt on ix2_t (actual rows=1.00 loops=1)
               Index Cond: ((a = 5) AND (b = 1) AND (c = 1) AND (d = 'd5'::text) AND (e = 'e50'::text))
               Index Searches: 1
      (4 rows)

      the fourth column alone:
                                    QUERY PLAN                               
      -----------------------------------------------------------------------
       Aggregate (actual rows=1.00 loops=1)
         ->  Bitmap Heap Scan on ix2_t (actual rows=2000.00 loops=1)
               Recheck Cond: (d = 'd10'::text)
               Rows Removed by Index Recheck: 2426
               Heap Blocks: exact=566
               ->  Bitmap Index Scan on ix2_bl (actual rows=4426.00 loops=1)
                     Index Cond: (d = 'd10'::text)
                     Index Searches: 1
      (8 rows)

      the third and the fifth:
                                    QUERY PLAN                              
      ----------------------------------------------------------------------
       Aggregate (actual rows=1.00 loops=1)
         ->  Bitmap Heap Scan on ix2_t (actual rows=200.00 loops=1)
               Recheck Cond: ((c = 1) AND (e = 'e50'::text))
               Rows Removed by Index Recheck: 104
               Heap Blocks: exact=50
               ->  Bitmap Index Scan on ix2_bl (actual rows=304.00 loops=1)
                     Index Cond: ((c = 1) AND (e = 'e50'::text))
                     Index Searches: 1
      (8 rows)

      with no signature index at all:
                  QUERY PLAN             
      -----------------------------------
       Aggregate
         ->  Seq Scan on ix2_t
               Filter: (d = 'd10'::text)
      (3 rows)
  - name: "the signature length and its bounds"
    run: cd /home/learner/lab/index-2 && test -s length.txt && cat length.txt
    expect: |
      a longer signature:
      CREATE INDEX ix2_bl ON public.ix2_t USING bloom (a, b, c, d, e) WITH (length='256')
      {length=256}
      7488 kB|936
                  QUERY PLAN             
      -----------------------------------
       Aggregate
         ->  Seq Scan on ix2_t
               Filter: (d = 'd10'::text)
      (3 rows)

      bits per column:
      CREATE INDEX ix2_bl ON public.ix2_t USING bloom (a, b, c, d, e) WITH (length='128', col1='3', col2='3', col3='3', col4='3', col5='3')
      the bounds:
      ERROR:  value 4097 out of bounds for option "length"
      DETAIL:  Valid values are between "1" and "4096".
      ERROR:  value 4096 out of bounds for option "col1"
      DETAIL:  Valid values are between "1" and "4095".
  - name: "four refusals and nothing left behind"
    run: cd /home/learner/lab/index-2 && test -s done.txt && cat done.txt
    expect: |
      four refusals:
      ERROR:  access method "bloom" does not support unique indexes
      ERROR:  access method "bloom" does not support included columns
      ERROR:  access method "bloom" does not support ASC/DESC options
      ERROR:  data type bigint has no default operator class for access method "bloom"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
      an inequality on an indexed column:
             QUERY PLAN        
      -------------------------
       Limit
         ->  Seq Scan on ix2_t
               Filter: (a > 5)
      (3 rows)

      nothing left:
      1|0|0
```

```task
id: p-ix-sample
title: "Two methods taught new types, and two ways to sample"
folder: /home/learner/lab/index-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/index-3
  cd /home/learner/lab/index-3
  rm -f gin.txt gist.txt sample.txt engines.txt ix3.db
  for E in bloom btree_gin btree_gist tsm_system_rows tsm_system_time; do psql -w -X -q -d learner -c "drop extension if exists $E cascade" > /dev/null 2>&1; done
  psql -w -X -q -d learner -c "drop table if exists ix3_t" -c "drop view if exists ix3_v" -c "create extension btree_gin" -c "create extension btree_gist" -c "create extension tsm_system_rows" -c "create extension tsm_system_time" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table ix3_t (id int primary key, a int not null, b int not null, c int not null, d text not null, e text not null, f bigint not null, pad char(200) not null) with (parallel_workers = 0, autovacuum_enabled = false)" -c "insert into ix3_t select i, i % 100, (i / 100) % 100, (i / 10000) % 100, 'd' || ((i / 20) % 100), 'e' || ((i / 200) % 100), i, 'x' from generate_series(1, 200000) i" -c "vacuum analyze ix3_t" > /dev/null 2>&1
  mysql learner -e "drop table if exists ix3_m_t; create table ix3_m_t (id int primary key, a int not null, b int not null, c int not null, d varchar(20) not null) engine=innodb" > /dev/null 2>&1
  mysql learner -e "set session cte_max_recursion_depth = 25000; insert into ix3_m_t with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select n, n % 100, (n div 100) % 100, (n div 10000) % 100, concat('d', (n div 20) % 100) from s" > /dev/null 2>&1
  mysql learner -e "create index ix3_m_a on ix3_m_t (a); create index ix3_m_abcd on ix3_m_t (a, b, c, d); analyze table ix3_m_t" > /dev/null 2>&1
goal: |
  Index a plain integer with GIN and with GiST, sample a fixed number of rows and a fixed amount of time, and ask the other two engines the same questions, writing four files in /home/learner/lab/index-3. The table ix3_t of two hundred thousand rows is already there, vacuumed, with four of the modules installed and a MySQL table ix3_m_t of twenty thousand rows beside it. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `gin.txt` -- the number of input types btree_gin covers, then a GIN index and a B-tree on the same integer column with their sizes, then the plan a count of one value gets with both of them there, then the plan it gets with only the GIN index, then the number of rows above a value with the plan that finds them, then the strategies in the GIN integer family that made that plan possible.
  2. `gist.txt` -- the count of operators btree_gist added and the one name they share, then a GiST index on the same column with its size, then the plan for the five nearest values to fifty, then the three nearest values that are not fifty with their distances, then the plan equality gets through the same index.
  3. `sample.txt` -- a sample of a hundred rows, of one row and of more rows than the table holds, then the errors a negative count and a repeatable clause give, then the plan a row sample gets, then whether a fifty millisecond sample returned something and no more than the table, with its plan, then the two built in methods asked for one percent with a seed, then the two refusals a subquery and a view give, then the row count of a sampled table joined to a series.
  4. `engines.txt` -- the MySQL plan for the first and third columns and for the fourth column alone, both cut down to the type, the candidate keys, the key chosen and the extra column, then what a sampling clause gives there and the plan for ordering the whole table by a random number, then a SQLite file with a table and a small one to join to, the plan for that join and the row count it returns, then what a sampling clause gives in SQLite and how many of four module names that build has, then the counts of extensions and of this task's relations, the count of tables left in the other engine and the listing that proves the file is gone.
hints:
  - 'A count of one value can be answered from a B-tree without touching the table once every page is marked all visible, which is the whole difference between the two plans in the first file.'
  - 'The distance operator is spelled with a hyphen between two angle brackets, and the plan you are after has the ordering inside the index scan rather than a sort above it.'
  - 'Two thousand rows share the nearest value, so order by the distance and then by the key to make the rows that come back the same every run.'
  - 'The MySQL plan output is tab separated under plain batch mode, so cut the columns you want out of it rather than asking for a different format.'
solution: |
  cd /home/learner/lab/index-3
  rm -f gin.txt gist.txt sample.txt engines.txt ix3.db
  echo "the types btree_gin covers:" > gin.txt
  psql -w -X -d learner -tAc "select count(distinct o.opcintype) from pg_opclass o join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'btree_gin'" >> gin.txt
  psql -w -X -q -d learner -c "create index ix3_gin on ix3_t using gin (a)" -c "create index ix3_bt on ix3_t using btree (a)"
  echo "the two indexes on one integer column:" >> gin.txt
  psql -w -X -d learner -tA -F '|' -c "select indexrelid::regclass::text, pg_size_pretty(pg_relation_size(indexrelid)) from pg_index where indrelid = 'ix3_t'::regclass order by 1" >> gin.txt
  echo "with both of them there:" >> gin.txt
  psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(*) from ix3_t where a = 5" >> gin.txt
  psql -w -X -q -d learner -c "drop index ix3_bt"
  echo "with only the gin index:" >> gin.txt
  psql -w -X -d learner -c "explain (analyze on, costs off, timing off, summary off, buffers off) select count(*) from ix3_t where a = 5" >> gin.txt
  echo "a range through gin:" >> gin.txt
  psql -w -X -d learner -tAc "select count(*) from ix3_t where a > 97" >> gin.txt
  psql -w -X -d learner -c "explain (costs off) select count(*) from ix3_t where a > 97" >> gin.txt
  echo "the strategies that made it possible:" >> gin.txt
  psql -w -X -d learner -tA -F '|' -c "select amopstrategy, amopopr::regoperator::text from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am a on a.oid = o.opcmethod where a.amname = 'gin' and o.opcname = 'int4_ops') order by 1" >> gin.txt
  psql -w -X -q -d learner -c "drop index ix3_gin"
  echo "the distance operators:" > gist.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) as operators, string_agg(distinct oprname, ' ') as name from pg_operator o join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where e.extname = 'btree_gist'" >> gist.txt
  psql -w -X -q -d learner -c "create index ix3_gist on ix3_t using gist (a)"
  echo "the gist index on the same column:" >> gist.txt
  psql -w -X -d learner -tAc "select pg_size_pretty(pg_relation_size('ix3_gist'))" >> gist.txt
  echo "the nearest neighbour plan:" >> gist.txt
  psql -w -X -d learner -c "explain (costs off) select id, a from ix3_t order by a <-> 50 limit 5" >> gist.txt
  echo "the three nearest values that are not fifty:" >> gist.txt
  psql -w -X -d learner -tA -F '|' -c "select id, a, a <-> 50 as distance from ix3_t where a <> 50 order by a <-> 50, id limit 3" >> gist.txt
  echo "equality through the same index:" >> gist.txt
  psql -w -X -d learner -c "explain (costs off) select count(*) from ix3_t where a = 5" >> gist.txt
  psql -w -X -q -d learner -c "drop index ix3_gist"
  echo "a fixed number of rows:" > sample.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from ix3_t tablesample system_rows(100)) as hundred, (select count(*) from ix3_t tablesample system_rows(1)) as one, (select count(*) from ix3_t tablesample system_rows(500000)) as more_than_the_table" >> sample.txt
  echo "two refusals:" >> sample.txt
  psql -w -X -d learner -c "select count(*) from ix3_t tablesample system_rows(-1)" >> sample.txt 2>&1
  psql -w -X -d learner -c "select count(*) from ix3_t tablesample system_rows(100) repeatable (42)" >> sample.txt 2>&1
  psql -w -X -d learner -c "explain (costs off) select count(*) from ix3_t tablesample system_rows(100)" >> sample.txt
  echo "a fixed amount of time:" >> sample.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) > 0 as got_rows, count(*) <= 200000 as no_more_than_the_table from ix3_t tablesample system_time(50)" >> sample.txt
  psql -w -X -d learner -c "explain (costs off) select count(*) from ix3_t tablesample system_time(50)" >> sample.txt
  echo "the two built in methods with a seed:" >> sample.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from ix3_t tablesample system(1) repeatable (42)) as system, (select count(*) from ix3_t tablesample bernoulli(1) repeatable (42)) as bernoulli" >> sample.txt
  echo "where a sample cannot go:" >> sample.txt
  psql -w -X -d learner -c "select count(*) from (select id from ix3_t) s tablesample system_rows(10)" >> sample.txt 2>&1
  psql -w -X -q -d learner -c "create view ix3_v as select * from ix3_t"
  psql -w -X -d learner -c "select count(*) from ix3_v tablesample system_rows(10)" >> sample.txt 2>&1
  psql -w -X -q -d learner -c "drop view ix3_v"
  echo "a sampled table joined:" >> sample.txt
  psql -w -X -d learner -tAc "select count(*) from ix3_t tablesample system_rows(50) join generate_series(1, 200000) g on g = ix3_t.id" >> sample.txt
  echo "the first column and the third in mysql:" > engines.txt
  mysql learner -e "explain select count(*) from ix3_m_t where a = 5 and c = 1" | cut -f5,6,7,12 >> engines.txt
  echo "the fourth column alone:" >> engines.txt
  mysql learner -e "explain select count(*) from ix3_m_t where d = 'd10'" | cut -f5,6,7,12 >> engines.txt
  echo "sampling in mysql:" >> engines.txt
  mysql learner -e "select count(*) from ix3_m_t tablesample system (1)" >> engines.txt 2>&1
  mysql learner -e "explain select * from ix3_m_t order by rand() limit 5" | cut -f5,6,7,12 >> engines.txt
  echo "a bloom filter in sqlite:" >> engines.txt
  sqlite3 /home/learner/lab/index-3/ix3.db "create table t (id integer primary key, a int, b int, c int, d text)" "insert into t (id, a, b, c, d) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select n, n % 100, (n / 100) % 100, (n / 10000) % 100, 'd' || ((n / 20) % 100) from s" "create table dim (a int primary key, label text)" "insert into dim select distinct a, 'l' || a from t" "analyze" "select count(*) from t" >> engines.txt
  sqlite3 /home/learner/lab/index-3/ix3.db "explain query plan select count(*) from t cross join dim on dim.a = t.a where dim.label = 'l5'" >> engines.txt
  sqlite3 /home/learner/lab/index-3/ix3.db "select count(*) from t cross join dim on dim.a = t.a where dim.label = 'l5'" >> engines.txt
  echo "sampling in sqlite:" >> engines.txt
  sqlite3 /home/learner/lab/index-3/ix3.db "select count(*) from t tablesample system (1)" >> engines.txt 2>&1
  sqlite3 /home/learner/lab/index-3/ix3.db "select count(*) from pragma_module_list() where name in ('rtree', 'fts5', 'csv', 'bloom')" >> engines.txt
  psql -w -X -q -d learner -c "drop table ix3_t" -c "drop extension btree_gin" -c "drop extension btree_gist" -c "drop extension tsm_system_rows" -c "drop extension tsm_system_time"
  mysql learner -e "drop table ix3_m_t"
  rm -f /home/learner/lab/index-3/ix3.db
  echo "nothing left:" >> engines.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relname like 'ix3%') as this_tasks_relations" >> engines.txt
  mysql learner -N -e "select count(*) from information_schema.tables where table_schema = 'learner' and table_name like 'ix3%'" >> engines.txt
  ls /home/learner/lab/index-3/ix3.db >> engines.txt 2>&1 || true
checks:
  - name: "an integer in a GIN index"
    run: cd /home/learner/lab/index-3 && test -s gin.txt && cat gin.txt
    expect: |
      the types btree_gin covers:
      29
      the two indexes on one integer column:
      ix3_bt|1440 kB
      ix3_gin|816 kB
      ix3_t_pkey|4408 kB
      with both of them there:
                                      QUERY PLAN                                 
      ---------------------------------------------------------------------------
       Aggregate (actual rows=1.00 loops=1)
         ->  Index Only Scan using ix3_bt on ix3_t (actual rows=2000.00 loops=1)
               Index Cond: (a = 5)
               Heap Fetches: 0
               Index Searches: 1
      (5 rows)

      with only the gin index:
                                     QUERY PLAN                               
      ------------------------------------------------------------------------
       Aggregate (actual rows=1.00 loops=1)
         ->  Bitmap Heap Scan on ix3_t (actual rows=2000.00 loops=1)
               Recheck Cond: (a = 5)
               Heap Blocks: exact=2000
               ->  Bitmap Index Scan on ix3_gin (actual rows=2000.00 loops=1)
                     Index Cond: (a = 5)
                     Index Searches: 1
      (7 rows)

      a range through gin:
      4000
                      QUERY PLAN                
      ------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ix3_t
               Recheck Cond: (a > 97)
               ->  Bitmap Index Scan on ix3_gin
                     Index Cond: (a > 97)
      (5 rows)

      the strategies that made it possible:
      1|<(integer,integer)
      2|<=(integer,integer)
      3|=(integer,integer)
      4|>=(integer,integer)
      5|>(integer,integer)
  - name: "an integer in a GiST index and its nearest neighbours"
    run: cd /home/learner/lab/index-3 && test -s gist.txt && cat gist.txt
    expect: |
      the distance operators:
      12|<->
      the gist index on the same column:
      3960 kB
      the nearest neighbour plan:
                      QUERY PLAN                
      ------------------------------------------
       Limit
         ->  Index Scan using ix3_gist on ix3_t
               Order By: (a <-> 50)
      (3 rows)

      the three nearest values that are not fifty:
      49|49|1
      51|51|1
      149|49|1
      equality through the same index:
                        QUERY PLAN                   
      -----------------------------------------------
       Aggregate
         ->  Index Only Scan using ix3_gist on ix3_t
               Index Cond: (a = 5)
      (3 rows)
  - name: "two sampling methods and where they cannot go"
    run: cd /home/learner/lab/index-3 && test -s sample.txt && cat sample.txt
    expect: |
      a fixed number of rows:
      100|1|200000
      two refusals:
      ERROR:  sample size must not be negative
      ERROR:  tablesample method system_rows does not support REPEATABLE
      LINE 1: select count(*) from ix3_t tablesample system_rows(100) repe...
                                                     ^
                        QUERY PLAN                   
      -----------------------------------------------
       Aggregate
         ->  Sample Scan on ix3_t
               Sampling: system_rows ('100'::bigint)
      (3 rows)

      a fixed amount of time:
      t|t
                             QUERY PLAN                       
      --------------------------------------------------------
       Aggregate
         ->  Sample Scan on ix3_t
               Sampling: system_time ('50'::double precision)
      (3 rows)

      the two built in methods with a seed:
      1650|1949
      where a sample cannot go:
      ERROR:  syntax error at or near "tablesample"
      LINE 1: select count(*) from (select id from ix3_t) s tablesample sy...
                                                            ^
      ERROR:  TABLESAMPLE clause can only be applied to tables and materialized views
      LINE 1: select count(*) from ix3_v tablesample system_rows(10)
                                   ^
      a sampled table joined:
      50
  - name: "the other two engines and nothing left"
    run: cd /home/learner/lab/index-3 && test -s engines.txt && cat engines.txt
    expect: |
      the first column and the third in mysql:
      type	possible_keys	key	Extra
      ref	ix3_m_a,ix3_m_abcd	ix3_m_abcd	Using where; Using index
      the fourth column alone:
      type	possible_keys	key	Extra
      index	ix3_m_abcd	ix3_m_abcd	Using where; Using index
      sampling in mysql:
      ERROR 3889 (HY000) at line 1: Secondary engine operation failed. Reason: "No secondary engine defined for at least one of the query tables".
      type	possible_keys	key	Extra
      index	NULL	ix3_m_abcd	Using index; Using temporary; Using filesort
      a bloom filter in sqlite:
      20000
      QUERY PLAN
      |--SCAN t
      |--BLOOM FILTER ON dim (a=?)
      `--SEARCH dim USING INDEX sqlite_autoindex_dim_1 (a=?)
      200
      sampling in sqlite:
      Error: in prepare, near "system": syntax error
        select count(*) from t tablesample system (1)
                             error here ---^
      2
      nothing left:
      1|0
      0
      ls: cannot access '/home/learner/lab/index-3/ix3.db': No such file or directory
```
