---
id: indexing-jsonb
title: "Indexing jsonb"
summary: "The two GIN operator classes and the operators each one serves, the expression index for the arrow spellings, which questions no document index can answer, and what the whole set costs to keep."
minutes: 55
objectives:
  - "Choose between jsonb_ops and jsonb_path_ops from the operators a query uses"
  - "Say which jsonpath questions a GIN index can serve and which it cannot"
  - "Index a value read with the arrow operators, and sort by it"
  - "Read the estimate a document filter gets and compare it with the truth"
  - "Say what a document index costs in bytes and on every insert"
---

Every filter in the four lessons before this one was a sequential scan. The
plans said so: the server read all two thousand rows and threw away the ones
that did not match, whether the question was containment or a path or an arrow
with a cast. That is the right thing for a lab table and the wrong thing for a
real one, and the difference is an index.

A document column cannot be indexed the way an ordinary column is. A btree
index over a whole document can answer whether a document equals this document
and nothing else, which is almost never the question. What makes a document
column searchable is an inverted index, which indexes the pieces inside each
document rather than the document itself, and the access method for that is
GIN. There are two operator classes for it, they index different things, and
the choice between them is a choice about which operators your queries use.

The lesson is both of them over the same two thousand documents, with the
expression index that handles everything they do not, and three measurements
that decide real schemas: which operators each class serves, how far off the
planner's estimate for a document filter can be, and what the whole set of
indexes costs in bytes beside the table.

The lab is two thousand generated documents and one more with a key none of
the others have, because an index is only interesting when the answer is a
small part of the table.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as documents, pg_relation_size('ij_t1') as table_bytes from ij_t1"
2001|319488
```

```console runnable
$ psql -w -d learner -tAc "select doc from ij_t1 where id = 2001"
{"n": 999, "meta": {"ok": true, "level": 9}, "name": "target", "sale": true, "tags": ["rare"]}
```

## The four operator classes

An index needs an operator class: the thing that tells an access method how to
compare the values in a column. The module on [[the-other-index-types]] builds
GIN indexes over arrays and text; here the question is what the server ships
for the document type.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select opc.opcname, am.amname, opc.opcdefault from pg_opclass opc join pg_am am on am.oid = opc.opcmethod where opc.opcintype = 'jsonb'::regtype order by am.amname, opc.opcname"
jsonb_ops|btree|t
jsonb_ops|gin|t
jsonb_path_ops|gin|f
jsonb_ops|hash|t
```

Four rows, and three of them are the same name. One class called jsonb_ops is
the default for btree, for GIN and for hash, and that is three different
implementations sharing a name rather than one class used three ways. The
fourth row is the one worth knowing about: jsonb_path_ops is a second GIN class
and it is not the default, so an index that wants it has to name it.

The difference between the two GIN classes is in what each one puts in the
index. jsonb_ops makes an entry for every key and every value in the document,
separately. jsonb_path_ops makes one entry per value, hashed together with the
path that leads to it. The consequence is visible in the operators each one can
answer.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select opc.opcname, amop.amopstrategy, op.oprname from pg_opclass opc join pg_am am on am.oid = opc.opcmethod join pg_amop amop on amop.amopfamily = opc.opcfamily join pg_operator op on op.oid = amop.amopopr where am.amname = 'gin' and opc.opcintype = 'jsonb'::regtype and amop.amoplefttype = 'jsonb'::regtype order by opc.opcname, amop.amopstrategy"
jsonb_ops|7|@>
jsonb_ops|9|?
jsonb_ops|10|?|
jsonb_ops|11|?&
jsonb_ops|15|@?
jsonb_ops|16|@@
jsonb_path_ops|7|@>
jsonb_path_ops|15|@?
jsonb_path_ops|16|@@
```

Six strategies against three. Both classes implement containment and both
implement the two jsonpath operators, and the three that only jsonb_ops has are
the three existence operators: one key, any of several keys, all of several
keys. That is the whole of the choice. A question about whether a key is
present cannot be answered from an index that only stored hashes of paths and
values, because the path a key leads to is mixed into the hash and cannot be
asked about on its own.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create index ij_gin on ij_t1 using gin (doc)" -c "create index ij_path on ij_t1 using gin (doc jsonb_path_ops)" -c "analyze ij_t1" -c "select pg_relation_size('ij_gin') as jsonb_ops_bytes, pg_relation_size('ij_path') as jsonb_path_ops_bytes, pg_relation_size('ij_t1') as table_bytes"
172032|155648|319488
```

Both indexes built over the same two thousand documents, and the path class is
a little smaller. The gap is small here and it grows with the depth of the
documents, because the per key entries that jsonb_ops stores are what a deep
document has many of.

## Which index each operator picks

Both classes are present now, so the planner may choose either, and what it
chooses says which operators each one supports.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @> '{\"name\": \"target\"}'"
                           QUERY PLAN                           
----------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc @> '{"name": "target"}'::jsonb)
         ->  Bitmap Index Scan on ij_path
               Index Cond: (doc @> '{"name": "target"}'::jsonb)
(5 rows)
```

Containment goes to the smaller of the two, which is the path class. Nothing
about the query asked for it; the planner costed both and took the cheaper.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @? '$.sale'"
                  QUERY PLAN                   
-----------------------------------------------
 Aggregate
   ->  Seq Scan on ij_t1
         Filter: (doc @? '$."sale"'::jsonpath)
(3 rows)
```

A path expression with no comparison in it is a sequential scan, with both
indexes sitting there unused. This is the first surprise of the lesson. The
catalogue said both classes implement the operator, and they do, but the
implementation can only extract a search key from a path that compares
something to something. A path that merely asks whether a key exists gives GIN
nothing to look up, so the operator falls back to reading every row.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @? '$.name ? (@ == \"target\")'"
                               QUERY PLAN                                
-------------------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc @? '$."name"?(@ == "target")'::jsonpath)
         ->  Bitmap Index Scan on ij_path
               Index Cond: (doc @? '$."name"?(@ == "target")'::jsonpath)
(5 rows)
```

The same question with a filter and an equality inside it uses the index. So
the jsonpath operators are indexable when the path contains a comparison and
not otherwise, which is a rule about how the question is written rather than
about what it asks.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @@ '$.name == \"target\"'"
                              QUERY PLAN                               
-----------------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc @@ '($."name" == "target")'::jsonpath)
         ->  Bitmap Index Scan on ij_path
               Index Cond: (doc @@ '($."name" == "target")'::jsonpath)
(5 rows)
```

The predicate operator with an equality in it is indexable for the same reason.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc ? 'sale'"
                   QUERY PLAN                   
------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc ? 'sale'::text)
         ->  Bitmap Index Scan on ij_gin
               Index Cond: (doc ? 'sale'::text)
(5 rows)
```

And the existence operator goes to jsonb_ops, because that is the only class
that implements it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc @> '{\"name\": \"target\"}') as containment, count(*) filter (where doc @? '$.sale') as a_path, count(*) filter (where doc @@ '$.name == \"target\"') as a_predicate, count(*) filter (where doc ? 'sale') as existence from ij_t1"
1|1|1|1
```

One document matches each of the four questions, which is what makes them worth
indexing at all.

Now the proof that the existence operators really are the dividing line: drop
the jsonb_ops index and ask the same question again.

```console runnable
$ psql -w -q -d learner -c "drop index ij_gin" -c "explain (costs off) select count(*) from ij_t1 where doc ? 'sale'"
              QUERY PLAN              
--------------------------------------
 Aggregate
   ->  Seq Scan on ij_t1
         Filter: (doc ? 'sale'::text)
(3 rows)
```

A sequential scan. The path class is still there and it is still being used for
containment, as the next reading shows, but it cannot serve a question about a
key.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @> '{\"name\": \"target\"}'"
                           QUERY PLAN                           
----------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc @> '{"name": "target"}'::jsonb)
         ->  Bitmap Index Scan on ij_path
               Index Cond: (doc @> '{"name": "target"}'::jsonb)
(5 rows)
```

So a schema whose queries ask about keys needs jsonb_ops, and a schema whose
queries only use containment and paths with comparisons can have the smaller
one. Put the default class back and drop the other, because everything that
follows is about the default.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create index ij_gin on ij_t1 using gin (doc)" -c "drop index ij_path" -c "select count(*) as indexes_on_the_table from pg_index where indrelid = 'ij_t1'::regclass"
2
```

## The index is not the whole story

An index on the right operator is not enough on its own. The planner uses an
index when it believes the index will be cheaper, and for a document filter
that belief comes from a statistic about the whole column.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc ? 'name'"
              QUERY PLAN              
--------------------------------------
 Aggregate
   ->  Seq Scan on ij_t1
         Filter: (doc ? 'name'::text)
(3 rows)
```

The same operator as before, the same index, and a sequential scan, because
every document in the table has a name key. Reading the index would mean
fetching every row through a bitmap and then reading every row anyway, which is
more work than reading the table.

```console runnable
$ psql -w -d learner -c "explain select count(*) from ij_t1 where doc ? 'sale'" | grep -o 'rows=[0-9]*' | head -2
rows=1
rows=1
```

```console runnable
$ psql -w -d learner -c "explain select count(*) from ij_t1 where doc ? 'name'" | grep -o 'rows=[0-9]*' | head -2
rows=1
rows=2001
```

There is the reason in one number. The planner expects one row for the key that
one document has and two thousand and one rows for the key every document has,
and those estimates are right.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ? 'sale') as documents_with_sale, count(*) filter (where doc ? 'name') as documents_with_name from ij_t1"
1|2001
```

So the index serves the selective question and is correctly ignored for the
unselective one. An index that is never used is not a sign that the index is
wrong; it can be a sign that the question is not selective enough to want it.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc ?| array['sale', 'nope']"
                        QUERY PLAN                        
----------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc ?| '{sale,nope}'::text[])
         ->  Bitmap Index Scan on ij_gin
               Index Cond: (doc ?| '{sale,nope}'::text[])
(5 rows)
```

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc ?& array['sale', 'meta']"
                        QUERY PLAN                        
----------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc ?& '{sale,meta}'::text[])
         ->  Bitmap Index Scan on ij_gin
               Index Cond: (doc ?& '{sale,meta}'::text[])
(5 rows)
```

Any of several keys and all of several keys both use the index, on the same
terms.

## The comparison that cannot be indexed

The jsonpath operators are indexable when the path has a comparison in it, and
now the fine print on that: not every comparison.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @? '$.n ? (@ == 99)'"
                           QUERY PLAN                           
----------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc @? '$."n"?(@ == 99)'::jsonpath)
         ->  Bitmap Index Scan on ij_gin
               Index Cond: (doc @? '$."n"?(@ == 99)'::jsonpath)
(5 rows)
```

Equality inside a filter, indexed.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @? '$.n ? (@ > 95)'"
                     QUERY PLAN                      
-----------------------------------------------------
 Aggregate
   ->  Seq Scan on ij_t1
         Filter: (doc @? '$."n"?(@ > 95)'::jsonpath)
(3 rows)
```

Greater than inside a filter, sequential scan. The reason is the same as the
reason a path with no comparison cannot be indexed: GIN looks values up by
equality, and a range has no single value to look up. An inverted index over
documents can find the documents that hold a value and cannot find the
documents that hold a value larger than one.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc @? '$.n ? (@ == 99)') as exactly_99, count(*) filter (where doc @? '$.n ? (@ > 95)') as over_95 from ij_t1"
20|81
```

Twenty documents against eighty one, both selective, and only one of them has
an index that can be used. A range question about a value inside a document
needs the expression index later in this lesson, not a document index.

## The estimate and the truth

A document filter gets an estimate like any other filter, and the estimate for
containment is where a document column most often misleads the planner.

```console runnable
$ psql -w -d learner -c "explain select count(*) from ij_t1 where doc @> '{\"name\": \"target\"}'" | grep -o 'rows=[0-9]*' | head -2
rows=1
rows=1
```

One row expected and one row found, for the pair that one document has.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @> '{\"meta\": {\"ok\": true}}'"
                        QUERY PLAN                        
----------------------------------------------------------
 Aggregate
   ->  Seq Scan on ij_t1
         Filter: (doc @> '{"meta": {"ok": true}}'::jsonb)
(3 rows)
```

```console runnable
$ psql -w -d learner -c "explain select count(*) from ij_t1 where doc @> '{\"meta\": {\"ok\": true}}'" | grep -o 'rows=[0-9]*' | head -2
rows=1
rows=990
```

A sequential scan, and the estimate explains it: nine hundred and ninety rows.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc @> '{\"name\": \"target\"}') as the_name, count(*) filter (where doc @> '{\"meta\": {\"ok\": true}}') as the_nested_pair from ij_t1"
1|1001
```

One thousand and one is the truth, so the estimate was close and the plan was
right. That is worth saying plainly, because the folklore says document
estimates are hopeless. They are not hopeless; the server keeps statistics on
the column and uses them. What they cannot do is see inside a value they have
no entry for, and the further a question gets from the frequent pairs in the
sample the worse the estimate gets.

## What a GIN index cannot do at all

Two catalogue readings settle the rest of the questions people ask of a
document index. The first asks what this index can produce.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select i.relname, a.amname, pg_index_column_has_property(i.oid, 1, 'returnable') as returnable, pg_index_column_has_property(i.oid, 1, 'orderable') as orderable, pg_index_has_property(i.oid, 'bitmap_scan') as bitmap_scan, pg_index_has_property(i.oid, 'index_scan') as plain_index_scan from pg_class i join pg_am a on a.oid = i.relam where i.relname in ('ij_gin', 'ij_t1_pkey') order by i.relname"
ij_gin|gin|f|f|t|f
ij_t1_pkey|btree|t|t|t|t
```

The primary key can return the values it indexed, can produce rows in order,
and can be read either as a bitmap or as a plain index scan. The GIN index can
do none of that. It cannot return a value, it has no order, and it can only
produce a bitmap. That is why every plan in this lesson that used it was a
bitmap heap scan: a GIN index can only ever hand the executor a set of row
locations, and the rows themselves always come from the table.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select amname, pg_indexam_has_property(oid, 'can_order') as can_order, pg_indexam_has_property(oid, 'can_unique') as can_unique, pg_indexam_has_property(oid, 'can_multi_col') as can_multi_col, pg_indexam_has_property(oid, 'can_include') as can_include from pg_am where amname in ('btree', 'gin', 'hash') order by amname"
btree|t|t|t|t
gin|f|f|t|f
hash|f|f|f|f
```

The same three properties one level up, as facts about the access methods
rather than about one index. GIN cannot order and cannot be unique and cannot
carry included columns, and hash can do even less. The module on
[[explain-and-the-planner]] reads these properties from the other side, as the
reason a plan node exists.

```console runnable
$ psql -w -d learner -c "explain (costs off) select id from ij_t1 order by doc limit 3"
          QUERY PLAN           
-------------------------------
 Limit
   ->  Sort
         Sort Key: doc
         ->  Seq Scan on ij_t1
(4 rows)
```

So an order by on a document column is a sort, whatever indexes exist on it.

## Indexing one value out of the document

Everything so far was about the document as a whole. The other half of the
subject is indexing one value inside it, which is an ordinary index on an
expression and has nothing to do with GIN.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc ->> 'name' = 'target'"
                        QUERY PLAN                         
-----------------------------------------------------------
 Aggregate
   ->  Seq Scan on ij_t1
         Filter: ((doc ->> 'name'::text) = 'target'::text)
(3 rows)
```

The arrow spelling with a text comparison, unindexed, is a sequential scan.
There is no operator class in the world that would help, because the filter is
not an operator on the document column at all: it is an equality between two
pieces of text, one of which happens to be computed from the column.

```console runnable
$ psql -w -q -d learner -c "create index ij_name on ij_t1 ((doc ->> 'name'))" -c "explain (costs off) select count(*) from ij_t1 where doc ->> 'name' = 'target'"
                             QUERY PLAN                              
---------------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: ((doc ->> 'name'::text) = 'target'::text)
         ->  Bitmap Index Scan on ij_name
               Index Cond: ((doc ->> 'name'::text) = 'target'::text)
(5 rows)
```

An index on the expression, and the same filter uses it. The expression in the
index and the expression in the query have to be written the same way for this
to happen, which is the whole cost of the technique.

```console runnable
$ psql -w -d learner -c "explain (costs off) select id from ij_t1 order by doc ->> 'name' limit 3"
               QUERY PLAN                
-----------------------------------------
 Limit
   ->  Index Scan using ij_name on ij_t1
(2 rows)
```

And because this is an ordinary btree index, it answers the question a GIN
index cannot: rows in order, from the index, with no sort.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc -> 'name' = '\"target\"'"
                         QUERY PLAN                          
-------------------------------------------------------------
 Aggregate
   ->  Seq Scan on ij_t1
         Filter: ((doc -> 'name'::text) = '"target"'::jsonb)
(3 rows)
```

The other arrow is not the same expression. One index on the text form of a key
does nothing for a filter on the document form of the same key, and nothing in
the plan hints at why.

```console runnable
$ psql -w -d learner -c "explain select count(*) from ij_t1 where (doc ->> 'n')::int = 5" | grep -o 'rows=[0-9]*' | head -2
rows=1
rows=10
```

Before any index on it, a filter on a cast arrow gets a flat estimate: ten
rows out of two thousand, which is the half a per cent the server assumes when
it knows nothing about an expression.

```console runnable
$ psql -w -q -d learner -c "create index ij_n on ij_t1 (((doc ->> 'n')::int))" -c "explain select count(*) from ij_t1 where (doc ->> 'n')::int = 5" | grep -o 'rows=[0-9]*' | head -2
rows=1
rows=10
```

Creating the index does not change the estimate. This is the reading that
catches people: an expression index is a source of statistics as well as a
search structure, but only after the statistics are gathered.

```console runnable
$ psql -w -q -d learner -c "analyze ij_t1" -c "explain select count(*) from ij_t1 where (doc ->> 'n')::int = 5" | grep -o 'rows=[0-9]*' | head -2
rows=1
rows=20
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as the_truth from ij_t1 where (doc ->> 'n')::int = 5"
20
```

Twenty expected and twenty found. The analyze gave the server a histogram for
the expression, which it keeps against the index rather than against the table.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select attname, n_distinct, null_frac from pg_stats where tablename = 'ij_n'"
int4|101|0
```

A column called int4 belonging to a table called ij_n, which is the index. One
hundred and one distinct values, which is the hundred remainders plus the one
document with a different number, and no nulls.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where (doc ->> 'n')::int between 10 and 12"
                                                  QUERY PLAN                                                   
---------------------------------------------------------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: ((((doc ->> 'n'::text))::integer >= 10) AND (((doc ->> 'n'::text))::integer <= 12))
         ->  Bitmap Index Scan on ij_n
               Index Cond: ((((doc ->> 'n'::text))::integer >= 10) AND (((doc ->> 'n'::text))::integer <= 12))
(5 rows)
```

And the range question that no document index could answer is a bitmap index
scan on the expression index, because a btree over integers knows how to walk a
range.

```console runnable
$ psql -w -d learner -c "create index ij_two on ij_t1 using gin (doc, (doc ->> 'name'))"
ERROR:  data type text has no default operator class for access method "gin"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

One refusal worth seeing, because the fix is not obvious: a GIN index can have
several columns, but every column needs a GIN operator class, and text has no
default one. The supplied module btree_gin adds those classes, which is the
subject of the module on [[the-supplied-modules]]; without it a multicolumn GIN
index over a document and a piece of text cannot be created.

## The two indexes that index the document as a value

For completeness, the two access methods that will accept a whole document
column, and what each is good for.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create index ij_btree on ij_t1 (doc)" -c "create index ij_hash on ij_t1 using hash (doc)" -c "select pg_relation_size('ij_btree') as btree_bytes, pg_relation_size('ij_hash') as hash_bytes, pg_relation_size('ij_gin') as gin_bytes"
327680|81920|172032
```

Nearly twice the GIN index for the btree one, because a btree stores the whole
document in the index, and half of it for the hash one, which stores a
thirty-two bit hash.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc = '{\"n\": 7, \"name\": \"n7\", \"meta\": {\"ok\": false, \"level\": 2}, \"tags\": [\"blue\", \"green\"]}'"
                                                        QUERY PLAN                                                         
---------------------------------------------------------------------------------------------------------------------------
 Aggregate
   ->  Index Scan using ij_hash on ij_t1
         Index Cond: (doc = '{"n": 7, "meta": {"ok": false, "level": 2}, "name": "n7", "tags": ["blue", "green"]}'::jsonb)
(3 rows)
```

Equality on the whole document goes to the hash index, which is the one thing a
hash index does.

```console runnable
$ psql -w -d learner -c "explain (costs off) select id from ij_t1 order by doc limit 3"
                QUERY PLAN                
------------------------------------------
 Limit
   ->  Index Scan using ij_btree on ij_t1
(2 rows)
```

Ordering goes to the btree index, and this is the only way to get an order by
on a document column served from an index.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @> '{\"name\": \"target\"}'"
                           QUERY PLAN                           
----------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc @> '{"name": "target"}'::jsonb)
         ->  Bitmap Index Scan on ij_gin
               Index Cond: (doc @> '{"name": "target"}'::jsonb)
(5 rows)
```

And neither of them helps containment, which still goes to GIN. So the two are
not alternatives to a document index; they answer different questions, and
outside of a unique constraint on a whole document there is rarely a reason to
have either.

## One key rather than the whole document

A GIN index can be built on an expression too, and the usual reason is that the
queries only ever search inside one key.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "drop index ij_btree" -c "drop index ij_hash" -c "create index ij_tags on ij_t1 using gin ((doc -> 'tags') jsonb_path_ops)" -c "select pg_relation_size('ij_tags') as one_key_only_bytes, pg_relation_size('ij_gin') as whole_document_bytes"
16384|172032
```

Sixteen kilobytes against a hundred and sixty eight, because the index holds
the tags of each document and nothing else.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc -> 'tags' @> '[\"rare\"]'"
                               QUERY PLAN                               
------------------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: ((doc -> 'tags'::text) @> '["rare"]'::jsonb)
         ->  Bitmap Index Scan on ij_tags
               Index Cond: ((doc -> 'tags'::text) @> '["rare"]'::jsonb)
(5 rows)
```

The question written against that expression uses it.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc -> 'tags' ? 'rare'"
                       QUERY PLAN                       
--------------------------------------------------------
 Aggregate
   ->  Seq Scan on ij_t1
         Filter: ((doc -> 'tags'::text) ? 'rare'::text)
(3 rows)
```

The same question written with the existence operator does not, because the
index was built with the path class and the path class has no existence
strategy. The class matters on an expression index exactly as it does on a
whole document one.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @> '{\"tags\": [\"rare\"]}'"
                           QUERY PLAN                           
----------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc @> '{"tags": ["rare"]}'::jsonb)
         ->  Bitmap Index Scan on ij_gin
               Index Cond: (doc @> '{"tags": ["rare"]}'::jsonb)
(5 rows)
```

And the same question written against the whole document goes to the whole
document index. Two spellings that mean the same thing reach two different
indexes, and neither index helps the other spelling.

## A partial index

The other way to make a document index smaller is to index fewer rows.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create index ij_part on ij_t1 using gin (doc jsonb_path_ops) where doc -> 'meta' ->> 'level' = '9'" -c "select pg_relation_size('ij_part') as partial_bytes, pg_relation_size('ij_gin') as whole_table_bytes"
16384|172032
```

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc -> 'meta' ->> 'level' = '9' and doc @> '{\"name\": \"target\"}'"
                                                        QUERY PLAN                                                        
--------------------------------------------------------------------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: ((doc @> '{"name": "target"}'::jsonb) AND (((doc -> 'meta'::text) ->> 'level'::text) = '9'::text))
         ->  Bitmap Index Scan on ij_part
               Index Cond: (doc @> '{"name": "target"}'::jsonb)
(5 rows)
```

The index holds the documents whose level is nine, and a query that says so in
its where clause can use it. The index condition is the containment and the
predicate appears in the recheck, which is how a partial index always looks.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from ij_t1 where doc @> '{\"name\": \"n7\"}'"
                         QUERY PLAN                         
------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on ij_t1
         Recheck Cond: (doc @> '{"name": "n7"}'::jsonb)
         ->  Bitmap Index Scan on ij_gin
               Index Cond: (doc @> '{"name": "n7"}'::jsonb)
(5 rows)
```

A query without that predicate cannot use it, and falls back to the full index.
A partial index on a document column is the cheapest document index there is,
and it only answers queries that repeat its predicate.

## What it costs to keep

Three readings on the price. The first is bytes.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create index ij_path on ij_t1 using gin (doc jsonb_path_ops)" -c "create index ij_btree on ij_t1 (doc)" -c "create index ij_hash on ij_t1 using hash (doc)" -c "select c.relname, a.amname, pg_relation_size(c.oid) as bytes from pg_class c join pg_am a on a.oid = c.relam where c.relname like 'ij#_%' escape '#' and c.relkind = 'i' order by pg_relation_size(c.oid) desc, c.relname"
ij_btree|btree|327680
ij_gin|gin|172032
ij_path|gin|155648
ij_hash|hash|81920
ij_name|btree|65536
ij_t1_pkey|btree|65536
ij_n|btree|32768
ij_part|gin|16384
ij_tags|gin|16384
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pg_relation_size('ij_t1') as table_bytes, pg_indexes_size('ij_t1') as all_index_bytes, count(*) as indexes from pg_index where indrelid = 'ij_t1'::regclass"
319488|933888|9
```

Nine indexes against one table, and the indexes are nearly three times the
size of the data. Nobody would build all nine, but two or three on a document
column is ordinary, and the ratio is the thing to carry away: a document index
is not a footnote on the table size.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "drop index ij_path, ij_btree, ij_hash, ij_tags, ij_name, ij_n, ij_part" -c "select count(*) as indexes_left from pg_index where indrelid = 'ij_t1'::regclass"
2
```

The second price is paid on every insert, and GIN has a mechanism for it that
is worth knowing about because it makes the index look like it is leaking.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select reloptions is null as no_options_set from pg_class where relname = 'ij_gin'"
t
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select name, setting, unit from pg_settings where name like 'gin%' order by name"
gin_fuzzy_search_limit|0|
gin_pending_list_limit|4096|kB
```

No storage options set, and two settings. The second one is the interesting
one: a GIN index collects new entries in an unsorted pending list and only
merges them into the tree when the list passes that limit or a vacuum happens.
The reason is that one inserted document can mean dozens of index entries
scattered across the tree, and buffering them makes the insert cheap.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pg_relation_size('ij_gin') as before_the_inserts"
172032
```

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "insert into ij_t1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tags', '[\"red\"]'::jsonb, 'meta', jsonb_build_object('ok', true, 'level', 1)) from generate_series(2002, 4001) g" -c "select pg_relation_size('ij_gin') as after_two_thousand_more"
622592
```

Two thousand documents inserted and the index nearly quadrupled, which is far
more than the entries themselves need. Most of that is the pending list, which
stores entries one per document rather than merged by key.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "select gin_clean_pending_list('ij_gin') as pages_moved" -c "select pg_relation_size('ij_gin') as after_the_move"
55
794624
```

Fifty five pages moved into the tree, and the file did not shrink. It got
bigger, because merging allocates in the tree while the pending pages are only
marked free for reuse. A GIN index does not give space back to the operating
system any more than a table does.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "alter index ij_gin set (fastupdate = off)" -c "select reloptions from pg_class where relname = 'ij_gin'"
{fastupdate=off}
```

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "insert into ij_t1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tags', '[\"red\"]'::jsonb, 'meta', jsonb_build_object('ok', true, 'level', 1)) from generate_series(4002, 6001) g" -c "select pg_relation_size('ij_gin') as with_fastupdate_off" -c "select gin_clean_pending_list('ij_gin') as pages_moved"
794624
0
```

With the buffering switched off the next two thousand documents went straight
into the tree, the file did not grow at all because the freed pending pages
were reused, and there was nothing left to clean. That is the trade in one
reading: fastupdate on makes inserts cheap and the index larger and searches
slightly slower, since every search has to scan the pending list as well as the
tree. Off is the right answer for an index that is searched far more than it is
written, and the default is on.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "alter index ij_gin reset (fastupdate)" -c "select count(*) as documents, pg_relation_size('ij_gin') as gin_bytes, pg_relation_size('ij_t1') as table_bytes from ij_t1"
6001|794624|917504
```

## The same question in MySQL

MySQL has no inverted index for documents at all. A document column cannot be
indexed directly, which the first lesson of this module measured, and the
refusal names the only route.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "create index ij_m_doc on ij_m1 (doc)"
ERROR 3152 (42000) at line 1: JSON column 'doc' supports indexing only via generated columns on a specified JSON path.
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table ij_m1 add column nm varchar(30) generated always as (doc ->> '$.name') stored, add index ij_m_nm (nm); select count(*) as rows_with_a_name from ij_m1 where nm is not null"
rows_with_a_name
2001
```

A generated column on a path, indexed as the ordinary column it is. The column
is stored, so it occupies space in every row. The character set is pinned on
every statement in this section, because the server records the client
character set beside each string literal inside an expression, prints it back
in the text of the stored expression, and compares the expression in a query
against the stored one including that character set. Pin it on the statement
that creates the expression and not on the query, and the two are not the same
expression any more and the index is quietly not used.

```console runnable
$ mysql --default-character-set=utf8mb4 --raw learner -e "select column_name, generation_expression from information_schema.columns where table_schema = 'learner' and table_name = 'ij_m1' and column_name = 'nm'"
COLUMN_NAME	GENERATION_EXPRESSION
nm	json_unquote(json_extract(`doc`,_utf8mb4\'$.name\'))
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ij_m1 where doc ->> '$.name' = 'target'" | cut -f5,7,12
type	key	Extra
ref	ij_m_nm	NULL
```

The generation expression as the server rewrote it, and the plan that matters:
a filter written with the arrow operator on the document uses the index on the
generated column. The optimizer recognised that the expression in the query is
the expression that defines the column, which is the feature that makes this
route usable at all.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "create index ij_m_n on ij_m1 ((cast(doc -> '$.n' as unsigned))); analyze table ij_m1" | tail -1
learner.ij_m1	analyze	status	OK
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ij_m1 where cast(doc -> '$.n' as unsigned) = 7" | cut -f5,7,12
type	key	Extra
ref	ij_m_n	NULL
```

A functional index, which is the same idea without the stored column, and a
filter written the same way uses it.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ij_m1 where doc ->> '$.n' = 7" | cut -f5,7,12
type	key	Extra
ALL	NULL	Using where
```

Written differently, it does not. The arrow and the cast are not the same
expression, so the index does not apply, exactly as in Postgres.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "create index ij_m_tags on ij_m1 ((cast(doc -> '$.tags' as char(10) array))); analyze table ij_m1" | tail -1
learner.ij_m1	analyze	status	OK
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ij_m1 where 'rare' member of (doc -> '$.tags')" | cut -f5,7,12
type	key	Extra
ref	ij_m_tags	Using where
```

The third kind is the one with no Postgres equivalent: a multi-valued index,
which stores one index entry per element of an array. The membership operator
finds the document through it.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ij_m1 where json_contains(doc -> '$.tags', '[\"rare\"]')" | cut -f5,7,12
type	key	Extra
range	ij_m_tags	Using where
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ij_m1 where json_overlaps(doc -> '$.tags', '[\"rare\"]')" | cut -f5,7,12
type	key	Extra
range	ij_m_tags	Using where
```

So does a containment test and so does an overlap test, as a range rather than
a single lookup. Those three operators are the whole of what a multi-valued
index can serve, and between them they cover the tag search that a GIN index
answers with containment.

```console runnable
$ mysql --default-character-set=utf8mb4 --raw learner -e "select index_name, column_name, expression from information_schema.statistics where table_schema = 'learner' and table_name = 'ij_m1' order by index_name"
INDEX_NAME	COLUMN_NAME	EXPRESSION
ij_m_n	NULL	cast(json_extract(`doc`,_utf8mb4\'$.n\') as unsigned)
ij_m_nm	nm	NULL
ij_m_tags	NULL	cast(json_extract(`doc`,_utf8mb4\'$.tags\') as char(10) array)
PRIMARY	id	NULL
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "select data_length as table_bytes, index_length as index_bytes from information_schema.tables where table_schema = 'learner' and table_name = 'ij_m1'"
table_bytes	index_bytes
229376	212992
```

Three indexes, two of them on expressions and one on a column, and the index
space is nearly the data space. The difference from Postgres is not the cost;
it is that every path has to be declared in advance. A GIN index over a whole
document will serve a question about a key nobody thought of when the schema
was written, and a generated column will not.

## And in SQLite

SQLite has no document type and no document index, so the only route is an
index on an expression, and that works because the document functions are
deterministic.

```console runnable
$ sqlite3 ij.db "create table ij_s1 (id integer primary key, doc text)" "insert into ij_s1 (id, doc) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, json_object('name', 'n' || n, 'n', n % 100, 'tags', case when n % 3 = 0 then json_array('red') else json_array('blue', 'green') end) from s" "insert into ij_s1 values (2001, json_object('name', 'target', 'n', 999, 'tags', json_array('rare')))" "select count(*) as documents from ij_s1"
2001
```

```console runnable
$ sqlite3 ij.db "explain query plan select count(*) from ij_s1 where json_extract(doc, '$.name') = 'target'"
QUERY PLAN
`--SCAN ij_s1
```

A scan, as expected.

```console runnable
$ sqlite3 ij.db "create index ij_s_name on ij_s1 (json_extract(doc, '$.name'))" "analyze" "explain query plan select count(*) from ij_s1 where json_extract(doc, '$.name') = 'target'"
QUERY PLAN
`--SEARCH ij_s1 USING INDEX ij_s_name (<expr>=?)
```

An index on the extraction function, and the plan says it is being used,
printing the expression as a placeholder because an index on an expression has
no column name to print.

```console runnable
$ sqlite3 ij.db "explain query plan select count(*) from ij_s1 where doc ->> '$.name' = 'target'"
QUERY PLAN
`--SCAN ij_s1
```

```console runnable
$ sqlite3 ij.db "create index ij_s_arrow on ij_s1 (doc ->> '$.name')" "explain query plan select count(*) from ij_s1 where doc ->> '$.name' = 'target'"
QUERY PLAN
`--SEARCH ij_s1 USING INDEX ij_s_arrow (<expr>=?)
```

The operator spelling needs its own index, for the same reason the two arrows
needed their own in Postgres: the index matches the expression as written.

```console runnable
$ sqlite3 ij.db "create index ij_s_doc on ij_s1 (doc)" "explain query plan select count(*) from ij_s1 where doc like '%rare%'"
QUERY PLAN
`--SCAN ij_s1
```

And an index on the whole column does nothing for a question about what is
inside a document. It indexes the text of each document as a string, which
answers equality and prefix questions about the whole document and nothing
about its contents.

```console runnable
$ sqlite3 ij.db -table "select name, sum(pgsize) as bytes from dbstat where name like 'ij#_s%' escape '#' group by name order by name"
+------------+--------+
|    name    | bytes  |
+------------+--------+
| ij_s1      | 110592 |
| ij_s_arrow | 32768  |
| ij_s_doc   | 106496 |
| ij_s_name  | 32768  |
+------------+--------+
```

The whole column index is almost the size of the table and useless, and the two
expression indexes are a third of the size and serve the queries. That is the
summary of indexing documents in SQLite: index the paths you query, one index
each.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "drop table ij_t1" -c "select count(*) as lab_relations from pg_class where relname like 'ij#_%' escape '#'"
0
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "drop table ij_m1; select count(*) as mysql_tables from information_schema.tables where table_schema = 'learner' and table_name like 'ij#_%' escape '#'"
mysql_tables
0
```

```console runnable
$ find /home/learner/lab/ij -maxdepth 1 -name 'ij.db' -delete; find /home/learner/lab/ij -type f | wc -l
0
```

The table goes, the MySQL table goes, the database file goes, and nothing is
left behind in any of the three engines.

## What to remember

A GIN index is the only index that can search inside a document, and there are
two operator classes for it: jsonb_ops indexes every key and every value and
serves containment, both jsonpath operators and the three existence operators,
while jsonb_path_ops indexes one hash per path and value, is smaller, and
cannot answer a question about a key.

The jsonpath operators are only indexable when the path contains an equality.
A path with no comparison and a path with a greater than are both sequential
scans, because GIN looks values up by equality and has nothing to look up
otherwise.

A GIN index can only produce a bitmap. It cannot return a value and it has no
order, so every plan that uses one is a bitmap heap scan and an order by on a
document column is a sort unless a btree index on the whole column exists.

A filter on an arrow expression is not an operator on the document column and
no document index helps it. It needs an index on that exact expression, written
the same way in the index and in the query, and that index also serves ordering
and ranges.

An expression index is a source of statistics as well as a search structure,
and the statistics only arrive with an analyze. Before it the server assumes
half a per cent of the table.

GIN buffers new entries in a pending list, so inserts are cheap and the index
grows faster than its contents. Switching fastupdate off makes the inserts do
the work instead, and is right for an index that is read far more than it is
written.

MySQL has no document index: the routes are a stored generated column, a
functional index, or a multi-valued index over an array, and all three mean
declaring the path in advance. SQLite has only an index on an expression, one
per path queried.
```quiz
id: ij-q1
question: A GIN index with the default operator class serves a question about whether a key is present. The same index built with jsonb_path_ops does not. Why?
options:
  - text: jsonb_path_ops stores one hashed entry per path and value, so the key is mixed into the hash and cannot be looked up on its own
    correct: true
    explain: The catalogue says it in three rows against six, since both classes implement containment and the two jsonpath operators while only the default class implements the three existence operators. So the choice between the classes is a choice about which operators the queries use, and a schema that asks whether a key is present needs the default one.
  - text: jsonb_path_ops is not the default, so the planner never considers it
    why: The planner considers any index whose operator class covers the operator in the query, and it chose the path index for containment in the lesson.
  - text: The existence operators are not indexable by any access method
    why: They are indexable, by the default GIN class, which has a strategy for each of the three.
  - text: An existence test has to read the document, so no index can serve it
    why: The index serves it and the recheck confirms it against the heap, which is how every GIN plan works.
```
```quiz
id: ij-q2
question: A filter written as a path expression with no comparison in it was a sequential scan, although the catalogue says both GIN classes implement that operator. What is going on?
options:
  - text: GIN looks values up by equality, and a path with nothing compared in it gives the implementation no search key to extract
    correct: true
    explain: The same rule explains the other half of the measurement, where a filter with an equality inside it used the index and a filter with a greater than did not. Being able to use the operator and being able to extract a key from the particular path are two different things, and only the second decides the plan.
  - text: The operator is only indexable when the index is built with the default class
    why: Both classes have a strategy for it. The lesson measured the path class serving it once the path contained an equality.
  - text: The path had to be cast to the jsonpath type first
    why: The server parses the string into that type on its own, and the lesson before this one measured it doing so.
  - text: Only the predicate operator is indexable
    why: Both of the jsonpath operators are indexable on the same terms, and both were measured doing it.
```
```quiz
id: ij-q3
question: A question about one key used the index when one document had that key, and was a sequential scan when every document had it. Which reading explains the second plan?
options:
  - text: The estimate was two thousand and one rows, so reading the index and then the whole table would be more work than reading the table once
    correct: true
    explain: An index that is never used is not automatically a wrong index. It can be a correct index for a question that is not selective enough to want it, and the estimate is where that decision is made. The same operator, the same index, two different plans, and the only difference is how many rows the server expects to come back.
  - text: The index had not been analyzed
    why: A GIN index needs no statistics of its own, and the estimate came from the column statistics, which were gathered.
  - text: The key appears too often for the operator to work
    why: The operator works for every row. The question was what it cost to answer.
  - text: The planner cannot estimate an existence test
    why: It estimated both of them, and both estimates were exactly right.
```
```quiz
id: ij-q4
question: Every plan in the lesson that used the GIN index was a bitmap heap scan, and never a plain index scan or an index only scan. Which property says why?
options:
  - text: GIN cannot return the values it indexed and supports only a bitmap scan, so the rows always come from the table
    correct: true
    explain: The access method properties say it in one row, which is no ordering and no uniqueness and no included columns and a bitmap scan but not a plain index scan. That is also why an order by on a document column is a sort whatever GIN indexes exist on it, and why the only way to serve that order from an index is a btree index on the whole column.
  - text: The table had not been vacuumed, so the visibility map was empty
    why: The visibility map decides whether an index only scan is allowed for an access method that can return values. GIN cannot return values at all.
  - text: A bitmap scan is what the planner always chooses for a document column
    why: It chose a plain index scan on the expression index and on the hash index over the same column.
  - text: The index was too large for a plain index scan
    why: Size changes the cost, not the kind of scan an access method can perform.
```
```quiz
id: ij-q5
question: A filter on a value read with the double arrow was a sequential scan with a GIN index on the document column. What does it need?
options:
  - text: An index on that exact expression, written the same way in the index as in the query
    correct: true
    explain: The filter is not an operator on the document column at all, since it is an equality between two pieces of text, one of which happens to be computed from the column, so no operator class on the column can help. The lesson also measured the other half of this, where an index on the text form of a key does nothing for a filter on the document form of the same key and nothing in the plan hints at why.
  - text: The jsonb_path_ops class instead of the default
    why: Neither class indexes the result of an arrow operator. They index the document.
  - text: A cast on the right hand side of the comparison
    why: The types already matched. The problem was that no index covered the expression.
  - text: A containment test rewritten as a path expression
    why: Rewriting the question is a reasonable answer for some filters, but the question asked what this filter needs, and it is an expression index.
```
```quiz
id: ij-q6
question: Creating an index on a cast arrow expression left the row estimate at ten out of two thousand. What changed it to the exact number?
options:
  - text: An analyze, which gathered statistics for the expression and kept them against the index
    correct: true
    explain: An expression index is a source of statistics as well as a search structure, and the statistics arrive with the analyze rather than with the index. Before it the server falls back to a fixed guess of half a per cent, which is how a filter on a document value can get a wildly wrong estimate even when the index that would fix it already exists.
  - text: A vacuum of the table
    why: A vacuum maintains the heap and the visibility map. The estimate came from statistics, which an analyze gathers.
  - text: Nothing, the estimate is always a fixed fraction for an expression
    why: It is fixed only until an analyze gathers real statistics for the expression, and the lesson measured both.
  - text: Rewriting the filter without the cast
    why: The cast is part of the indexed expression. Removing it would stop the index applying at all.
```
```quiz
id: ij-q7
question: Two thousand inserts nearly quadrupled a GIN index, and moving the pending list into the tree made the file larger rather than smaller. What is the mechanism?
options:
  - text: New entries are buffered in an unsorted pending list, and merging them allocates in the tree while the pending pages are only marked free for reuse
    correct: true
    explain: With the buffering switched off the next two thousand documents went straight into the tree, the file did not grow at all because the freed pages were reused, and there was nothing left to clean. That is the trade, since fastupdate on makes inserts cheap and the index larger and searches slightly slower, because a search scans the pending list as well as the tree.
  - text: The index was corrupted by the inserts and rebuilt itself
    why: Nothing was corrupted. Both sizes are the normal behaviour of a GIN index.
  - text: Every insert rewrites the whole index
    why: An insert writes its own entries. The buffering exists precisely so that one document does not scatter writes across the tree.
  - text: The file shrinks on the next checkpoint
    why: Neither an index nor a table gives space back to the operating system that way. The space is reused.
```
```quiz
id: ij-q8
question: A GIN index on one key of the document served a containment test written against that key and not an existence test written against the same key. Why?
options:
  - text: The expression index was built with jsonb_path_ops, which has no existence strategy, and the class matters on an expression index exactly as on a whole document one
    correct: true
    explain: The lesson measured the third spelling too, where the same question written against the whole document went to the whole document index. Two spellings that mean the same thing reach two different indexes, and neither index helps the other spelling, which is the real cost of indexing one key rather than the document.
  - text: An expression index cannot serve the existence operators at all
    why: It can, when it is built with the class that implements them.
  - text: The key held an array, and existence tests do not work on arrays
    why: An existence test on an array asks whether it holds that string, which the first lessons of the module measured working.
  - text: The index was too small to be chosen
    why: Size affects the cost of using an index, not whether the operator is covered.
```
```quiz
id: ij-q9
question: MySQL refuses an index on a document column. Which of the three routes it offers stores one index entry per element of an array?
options:
  - text: A multi-valued index, which the membership operator, a containment test and an overlap test can all use
    correct: true
    explain: It is the one of the three with no Postgres equivalent, and between those three operators it covers the tag search that a GIN index answers with containment. The other two routes are a stored generated column on a path and a functional index on a path, and both of them index one value per row.
  - text: A stored generated column on the array path
    why: That stores one value per row, which for an array is the printed array rather than its elements.
  - text: A functional index on the extraction of the array
    why: Also one entry per row. The array form is what the cast to an array type adds.
  - text: A full text index on the document
    why: That is a different feature for text, and it is not one of the routes the refusal names.
```

```task
id: p-ij-classes
title: "The two operator classes, and which questions each one serves"
folder: /home/learner/lab/jsonb-index-classes
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jsonb-index-classes
  cd /home/learner/lab/jsonb-index-classes
  rm -f classes.txt picks.txt selectivity.txt paths.txt
  psql -w -q -d learner -c "drop table if exists ia_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table ia_t1 (id int primary key, doc jsonb)" -c "insert into ia_t1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tags', case when g % 3 = 0 then '[\"red\"]'::jsonb else '[\"blue\", \"green\"]'::jsonb end, 'meta', jsonb_build_object('ok', g % 2 = 0, 'level', g % 5)) from generate_series(1, 2000) g" -c "insert into ia_t1 values (2001, '{\"name\": \"target\", \"n\": 999, \"sale\": true, \"tags\": [\"rare\"], \"meta\": {\"ok\": true, \"level\": 9}}')" -c "analyze ia_t1" > /dev/null
goal: |
  Two thousand documents are already in the database, with one more that has
  a key none of the others have. Read what the server ships for the document type,
  build both GIN classes over the same documents, and prove which operators each
  one can answer and when the planner declines to use either.

  1. `classes.txt` -- the operator classes for the document type, and the
     strategies each GIN class implements
  2. `picks.txt` -- both indexes with what they cost, which one serves containment
     and which serves a question about a key, and the same question with only the
     path class left
  3. `selectivity.txt` -- the plan for a key one document has and for a key every
     document has, the two estimates and the two truths
  4. `paths.txt` -- a path with nothing compared in it, one with an equality, one
     with a greater than, the predicate operator with an equality, what each of
     them found, and nothing left behind
hints:
  - 'One of the two classes is not the default, so an index that wants it has to name it.'
  - 'The three existence operators are the whole difference between the classes.'
  - 'An index that is never used can be a correct index for a question that is not selective enough.'
  - 'GIN looks values up by equality, so a path needs an equality in it to be indexable.'
solution: |
  cd /home/learner/lab/jsonb-index-classes
  rm -f classes.txt picks.txt selectivity.txt paths.txt
  echo "the operator classes for the document type:" >> classes.txt
  psql -w -d learner -tA -F '|' -c "select opc.opcname, am.amname, opc.opcdefault from pg_opclass opc join pg_am am on am.oid = opc.opcmethod where opc.opcintype = 'jsonb'::regtype order by am.amname, opc.opcname" >> classes.txt
  echo "what each gin class can answer:" >> classes.txt
  psql -w -d learner -tA -F '|' -c "select opc.opcname, amop.amopstrategy, op.oprname from pg_opclass opc join pg_am am on am.oid = opc.opcmethod join pg_amop amop on amop.amopfamily = opc.opcfamily join pg_operator op on op.oid = amop.amopopr where am.amname = 'gin' and opc.opcintype = 'jsonb'::regtype and amop.amoplefttype = 'jsonb'::regtype order by opc.opcname, amop.amopstrategy" >> classes.txt
  echo "both indexes, and what they cost:" >> picks.txt
  psql -w -q -d learner -tA -F '|' -c "create index ia_gin on ia_t1 using gin (doc)" -c "create index ia_path on ia_t1 using gin (doc jsonb_path_ops)" -c "analyze ia_t1" -c "select pg_relation_size('ia_gin') as jsonb_ops_bytes, pg_relation_size('ia_path') as jsonb_path_ops_bytes" >> picks.txt
  echo "which one serves containment:" >> picks.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ia_t1 where doc @> '{\"name\": \"target\"}'" >> picks.txt
  echo "and which one serves a question about a key:" >> picks.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ia_t1 where doc ? 'sale'" >> picks.txt
  echo "the same question with only the path class:" >> picks.txt
  psql -w -q -d learner -c "drop index ia_gin" -c "explain (costs off) select count(*) from ia_t1 where doc ? 'sale'" >> picks.txt
  psql -w -q -d learner -c "create index ia_gin on ia_t1 using gin (doc)" -c "drop index ia_path" > /dev/null
  echo "a key one document has:" >> selectivity.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ia_t1 where doc ? 'sale'" >> selectivity.txt
  echo "a key every document has:" >> selectivity.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ia_t1 where doc ? 'name'" >> selectivity.txt
  echo "the two estimates:" >> selectivity.txt
  psql -w -d learner -c "explain select count(*) from ia_t1 where doc ? 'sale'" | grep -o 'rows=[0-9]*' | head -2 >> selectivity.txt
  psql -w -d learner -c "explain select count(*) from ia_t1 where doc ? 'name'" | grep -o 'rows=[0-9]*' | head -2 >> selectivity.txt
  echo "and the two truths:" >> selectivity.txt
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ? 'sale') as documents_with_sale, count(*) filter (where doc ? 'name') as documents_with_name from ia_t1" >> selectivity.txt
  echo "a path with nothing compared in it:" >> paths.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ia_t1 where doc @? '$.sale'" >> paths.txt
  echo "a path with an equality in it:" >> paths.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ia_t1 where doc @? '$.n ? (@ == 99)'" >> paths.txt
  echo "a path with a greater than in it:" >> paths.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ia_t1 where doc @? '$.n ? (@ > 95)'" >> paths.txt
  echo "and the predicate operator with an equality:" >> paths.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ia_t1 where doc @@ '$.name == \"target\"'" >> paths.txt
  echo "what each of them found:" >> paths.txt
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc @? '$.sale') as a_bare_path, count(*) filter (where doc @? '$.n ? (@ == 99)') as an_equality, count(*) filter (where doc @? '$.n ? (@ > 95)') as a_range, count(*) filter (where doc @@ '$.name == \"target\"') as a_predicate from ia_t1" >> paths.txt
  psql -w -q -d learner -c "drop table ia_t1" > /dev/null
  echo "what is left:" >> paths.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ia#_%' escape '#'" >> paths.txt
checks:
  - name: "the operator classes"
    run: cd /home/learner/lab/jsonb-index-classes && test -s classes.txt && cat classes.txt
    expect: |
      the operator classes for the document type:
      jsonb_ops|btree|t
      jsonb_ops|gin|t
      jsonb_path_ops|gin|f
      jsonb_ops|hash|t
      what each gin class can answer:
      jsonb_ops|7|@>
      jsonb_ops|9|?
      jsonb_ops|10|?|
      jsonb_ops|11|?&
      jsonb_ops|15|@?
      jsonb_ops|16|@@
      jsonb_path_ops|7|@>
      jsonb_path_ops|15|@?
      jsonb_path_ops|16|@@
  - name: "which index each operator picks"
    run: cd /home/learner/lab/jsonb-index-classes && test -s picks.txt && cat picks.txt
    expect: |
      both indexes, and what they cost:
      172032|155648
      which one serves containment:
                                 QUERY PLAN                           
      ----------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ia_t1
               Recheck Cond: (doc @> '{"name": "target"}'::jsonb)
               ->  Bitmap Index Scan on ia_path
                     Index Cond: (doc @> '{"name": "target"}'::jsonb)
      (5 rows)

      and which one serves a question about a key:
                         QUERY PLAN                   
      ------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ia_t1
               Recheck Cond: (doc ? 'sale'::text)
               ->  Bitmap Index Scan on ia_gin
                     Index Cond: (doc ? 'sale'::text)
      (5 rows)

      the same question with only the path class:
                    QUERY PLAN              
      --------------------------------------
       Aggregate
         ->  Seq Scan on ia_t1
               Filter: (doc ? 'sale'::text)
      (3 rows)
  - name: "selective and unselective"
    run: cd /home/learner/lab/jsonb-index-classes && test -s selectivity.txt && cat selectivity.txt
    expect: |
      a key one document has:
                         QUERY PLAN                   
      ------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ia_t1
               Recheck Cond: (doc ? 'sale'::text)
               ->  Bitmap Index Scan on ia_gin
                     Index Cond: (doc ? 'sale'::text)
      (5 rows)

      a key every document has:
                    QUERY PLAN              
      --------------------------------------
       Aggregate
         ->  Seq Scan on ia_t1
               Filter: (doc ? 'name'::text)
      (3 rows)

      the two estimates:
      rows=1
      rows=1
      rows=1
      rows=2001
      and the two truths:
      1|2001
  - name: "which paths are indexable"
    run: cd /home/learner/lab/jsonb-index-classes && test -s paths.txt && cat paths.txt
    expect: |
      a path with nothing compared in it:
                        QUERY PLAN                   
      -----------------------------------------------
       Aggregate
         ->  Seq Scan on ia_t1
               Filter: (doc @? '$."sale"'::jsonpath)
      (3 rows)

      a path with an equality in it:
                                 QUERY PLAN                           
      ----------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ia_t1
               Recheck Cond: (doc @? '$."n"?(@ == 99)'::jsonpath)
               ->  Bitmap Index Scan on ia_gin
                     Index Cond: (doc @? '$."n"?(@ == 99)'::jsonpath)
      (5 rows)

      a path with a greater than in it:
                           QUERY PLAN                      
      -----------------------------------------------------
       Aggregate
         ->  Seq Scan on ia_t1
               Filter: (doc @? '$."n"?(@ > 95)'::jsonpath)
      (3 rows)

      and the predicate operator with an equality:
                                    QUERY PLAN                               
      -----------------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ia_t1
               Recheck Cond: (doc @@ '($."name" == "target")'::jsonpath)
               ->  Bitmap Index Scan on ia_gin
                     Index Cond: (doc @@ '($."name" == "target")'::jsonpath)
      (5 rows)

      what each of them found:
      1|20|81|1
      what is left:
      0
```

```task
id: p-ij-expressions
title: "Indexing one value out of the document"
folder: /home/learner/lab/jsonb-index-expressions
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jsonb-index-expressions
  cd /home/learner/lab/jsonb-index-expressions
  rm -f arrows.txt stats.txt others.txt shape.txt
  psql -w -q -d learner -c "drop table if exists ib_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table ib_t1 (id int primary key, doc jsonb)" -c "insert into ib_t1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tags', case when g % 3 = 0 then '[\"red\"]'::jsonb else '[\"blue\", \"green\"]'::jsonb end, 'meta', jsonb_build_object('ok', g % 2 = 0, 'level', g % 5)) from generate_series(1, 2000) g" -c "insert into ib_t1 values (2001, '{\"name\": \"target\", \"n\": 999, \"sale\": true, \"tags\": [\"rare\"], \"meta\": {\"ok\": true, \"level\": 9}}')" -c "create index ib_gin on ib_t1 using gin (doc)" -c "analyze ib_t1" > /dev/null
goal: |
  The same documents are in the database with a GIN index already on the
  column. Index the values the arrow operators read, find out when the planner
  starts estimating them properly, then measure what the other two access methods
  over a whole document column are good for.

  1. `arrows.txt` -- the arrow filter with only the document index, the same filter
     with an index on the expression, the order that index also serves, and the
     other arrow
  2. `stats.txt` -- the estimate with no index on the expression, once the index
     exists and after an analyze, the truth, where the statistics live, and the
     range it can answer
  3. `others.txt` -- a btree and a hash index on the whole column with their sizes,
     which one serves equality and which serves an order by, which one still serves
     containment, and the refusal for a second column in a GIN index
  4. `shape.txt` -- a GIN index on one key only, containment and existence against
     that key, the same question against the whole document, a partial index with
     what it costs and the plan that uses it, and nothing left behind
hints:
  - 'The filter is not an operator on the document column, so no document index applies to it.'
  - 'An expression index is a source of statistics as well as a search structure.'
  - 'A hash index answers equality and a btree index answers an order.'
  - 'The operator class matters on an expression index exactly as it does on a whole document one.'
solution: |
  cd /home/learner/lab/jsonb-index-expressions
  rm -f arrows.txt stats.txt others.txt shape.txt
  echo "the arrow filter with a document index on the column:" >> arrows.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where doc ->> 'name' = 'target'" >> arrows.txt
  echo "the same filter with an index on the expression:" >> arrows.txt
  psql -w -q -d learner -c "create index ib_name on ib_t1 ((doc ->> 'name'))" -c "explain (costs off) select count(*) from ib_t1 where doc ->> 'name' = 'target'" >> arrows.txt
  echo "the order it can also serve:" >> arrows.txt
  psql -w -d learner -c "explain (costs off) select id from ib_t1 order by doc ->> 'name' limit 3" >> arrows.txt
  echo "and the other arrow, which is not the same expression:" >> arrows.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where doc -> 'name' = '\"target\"'" >> arrows.txt
  echo "the estimate with no index on the expression:" >> stats.txt
  psql -w -d learner -c "explain select count(*) from ib_t1 where (doc ->> 'n')::int = 5" | grep -o 'rows=[0-9]*' | head -2 >> stats.txt
  echo "the estimate once the index exists:" >> stats.txt
  psql -w -q -d learner -c "create index ib_n on ib_t1 (((doc ->> 'n')::int))" -c "explain select count(*) from ib_t1 where (doc ->> 'n')::int = 5" | grep -o 'rows=[0-9]*' | head -2 >> stats.txt
  echo "and after an analyze:" >> stats.txt
  psql -w -q -d learner -c "analyze ib_t1" -c "explain select count(*) from ib_t1 where (doc ->> 'n')::int = 5" | grep -o 'rows=[0-9]*' | head -2 >> stats.txt
  echo "the truth, and where the statistics live:" >> stats.txt
  psql -w -d learner -tAc "select count(*) from ib_t1 where (doc ->> 'n')::int = 5" >> stats.txt
  psql -w -d learner -tA -F '|' -c "select attname, n_distinct, null_frac from pg_stats where tablename = 'ib_n'" >> stats.txt
  echo "the range it can answer:" >> stats.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where (doc ->> 'n')::int between 10 and 12" >> stats.txt
  echo "a btree and a hash index on the whole column:" >> others.txt
  psql -w -q -d learner -tA -F '|' -c "create index ib_btree on ib_t1 (doc)" -c "create index ib_hash on ib_t1 using hash (doc)" -c "select pg_relation_size('ib_btree') as btree_bytes, pg_relation_size('ib_hash') as hash_bytes, pg_relation_size('ib_gin') as gin_bytes" >> others.txt
  echo "which one serves equality on a whole document:" >> others.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where doc = '{\"n\": 7, \"name\": \"n7\", \"meta\": {\"ok\": false, \"level\": 2}, \"tags\": [\"blue\", \"green\"]}'" >> others.txt
  echo "which one serves an order by on it:" >> others.txt
  psql -w -d learner -c "explain (costs off) select id from ib_t1 order by doc limit 3" >> others.txt
  echo "and which one still serves containment:" >> others.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where doc @> '{\"name\": \"target\"}'" >> others.txt
  echo "a second column in a gin index:" >> others.txt
  psql -w -d learner -c "create index ib_two on ib_t1 using gin (doc, (doc ->> 'name'))" >> others.txt 2>&1
  echo "a gin index on one key only:" >> shape.txt
  psql -w -q -d learner -tA -F '|' -c "drop index ib_btree" -c "drop index ib_hash" -c "create index ib_tags on ib_t1 using gin ((doc -> 'tags') jsonb_path_ops)" -c "select pg_relation_size('ib_tags') as one_key_bytes, pg_relation_size('ib_gin') as whole_document_bytes" >> shape.txt
  echo "containment against that key:" >> shape.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where doc -> 'tags' @> '[\"rare\"]'" >> shape.txt
  echo "the existence operator against the same key:" >> shape.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where doc -> 'tags' ? 'rare'" >> shape.txt
  echo "and the same question against the whole document:" >> shape.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where doc @> '{\"tags\": [\"rare\"]}'" >> shape.txt
  echo "a partial index, and what it costs:" >> shape.txt
  psql -w -q -d learner -tA -F '|' -c "create index ib_part on ib_t1 using gin (doc jsonb_path_ops) where doc -> 'meta' ->> 'level' = '9'" -c "select pg_relation_size('ib_part') as partial_bytes" >> shape.txt
  psql -w -d learner -c "explain (costs off) select count(*) from ib_t1 where doc -> 'meta' ->> 'level' = '9' and doc @> '{\"name\": \"target\"}'" >> shape.txt
  psql -w -q -d learner -c "drop table ib_t1" > /dev/null
  echo "what is left:" >> shape.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ib#_%' escape '#'" >> shape.txt
checks:
  - name: "the arrow spellings"
    run: cd /home/learner/lab/jsonb-index-expressions && test -s arrows.txt && cat arrows.txt
    expect: |
      the arrow filter with a document index on the column:
                              QUERY PLAN                         
      -----------------------------------------------------------
       Aggregate
         ->  Seq Scan on ib_t1
               Filter: ((doc ->> 'name'::text) = 'target'::text)
      (3 rows)

      the same filter with an index on the expression:
                                   QUERY PLAN                              
      ---------------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ib_t1
               Recheck Cond: ((doc ->> 'name'::text) = 'target'::text)
               ->  Bitmap Index Scan on ib_name
                     Index Cond: ((doc ->> 'name'::text) = 'target'::text)
      (5 rows)

      the order it can also serve:
                     QUERY PLAN                
      -----------------------------------------
       Limit
         ->  Index Scan using ib_name on ib_t1
      (2 rows)

      and the other arrow, which is not the same expression:
                               QUERY PLAN                          
      -------------------------------------------------------------
       Aggregate
         ->  Seq Scan on ib_t1
               Filter: ((doc -> 'name'::text) = '"target"'::jsonb)
      (3 rows)
  - name: "the estimate and the statistics"
    run: cd /home/learner/lab/jsonb-index-expressions && test -s stats.txt && cat stats.txt
    expect: |
      the estimate with no index on the expression:
      rows=1
      rows=10
      the estimate once the index exists:
      rows=1
      rows=10
      and after an analyze:
      rows=1
      rows=20
      the truth, and where the statistics live:
      20
      int4|101|0
      the range it can answer:
                                                        QUERY PLAN                                                   
      ---------------------------------------------------------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ib_t1
               Recheck Cond: ((((doc ->> 'n'::text))::integer >= 10) AND (((doc ->> 'n'::text))::integer <= 12))
               ->  Bitmap Index Scan on ib_n
                     Index Cond: ((((doc ->> 'n'::text))::integer >= 10) AND (((doc ->> 'n'::text))::integer <= 12))
      (5 rows)
  - name: "the other two access methods"
    run: cd /home/learner/lab/jsonb-index-expressions && test -s others.txt && cat others.txt
    expect: |
      a btree and a hash index on the whole column:
      327680|81920|172032
      which one serves equality on a whole document:
                                                              QUERY PLAN                                                         
      ---------------------------------------------------------------------------------------------------------------------------
       Aggregate
         ->  Index Scan using ib_hash on ib_t1
               Index Cond: (doc = '{"n": 7, "meta": {"ok": false, "level": 2}, "name": "n7", "tags": ["blue", "green"]}'::jsonb)
      (3 rows)

      which one serves an order by on it:
                      QUERY PLAN                
      ------------------------------------------
       Limit
         ->  Index Scan using ib_btree on ib_t1
      (2 rows)

      and which one still serves containment:
                                 QUERY PLAN                           
      ----------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ib_t1
               Recheck Cond: (doc @> '{"name": "target"}'::jsonb)
               ->  Bitmap Index Scan on ib_gin
                     Index Cond: (doc @> '{"name": "target"}'::jsonb)
      (5 rows)

      a second column in a gin index:
      ERROR:  data type text has no default operator class for access method "gin"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
  - name: "one key and a partial index"
    run: cd /home/learner/lab/jsonb-index-expressions && test -s shape.txt && cat shape.txt
    expect: |
      a gin index on one key only:
      16384|172032
      containment against that key:
                                     QUERY PLAN                               
      ------------------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ib_t1
               Recheck Cond: ((doc -> 'tags'::text) @> '["rare"]'::jsonb)
               ->  Bitmap Index Scan on ib_tags
                     Index Cond: ((doc -> 'tags'::text) @> '["rare"]'::jsonb)
      (5 rows)

      the existence operator against the same key:
                             QUERY PLAN                       
      --------------------------------------------------------
       Aggregate
         ->  Seq Scan on ib_t1
               Filter: ((doc -> 'tags'::text) ? 'rare'::text)
      (3 rows)

      and the same question against the whole document:
                                 QUERY PLAN                           
      ----------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ib_t1
               Recheck Cond: (doc @> '{"tags": ["rare"]}'::jsonb)
               ->  Bitmap Index Scan on ib_gin
                     Index Cond: (doc @> '{"tags": ["rare"]}'::jsonb)
      (5 rows)

      a partial index, and what it costs:
      16384
                                                              QUERY PLAN                                                        
      --------------------------------------------------------------------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on ib_t1
               Recheck Cond: ((doc @> '{"name": "target"}'::jsonb) AND (((doc -> 'meta'::text) ->> 'level'::text) = '9'::text))
               ->  Bitmap Index Scan on ib_part
                     Index Cond: (doc @> '{"name": "target"}'::jsonb)
      (5 rows)

      what is left:
      0
```

```task
id: p-ij-cost
title: "What the indexes cost, and the same question in the other two engines"
folder: /home/learner/lab/jsonb-index-cost
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jsonb-index-cost
  cd /home/learner/lab/jsonb-index-cost
  rm -f cost.txt pending.txt mysql.txt sqlite.txt ic.db
  psql -w -q -d learner -c "drop table if exists ic_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table ic_t1 (id int primary key, doc jsonb)" -c "insert into ic_t1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tags', case when g % 3 = 0 then '[\"red\"]'::jsonb else '[\"blue\", \"green\"]'::jsonb end, 'meta', jsonb_build_object('ok', g % 2 = 0, 'level', g % 5)) from generate_series(1, 2000) g" -c "insert into ic_t1 values (2001, '{\"name\": \"target\", \"n\": 999, \"sale\": true, \"tags\": [\"rare\"], \"meta\": {\"ok\": true, \"level\": 9}}')" -c "analyze ic_t1" > /dev/null
  mysql learner -e "drop table if exists ic_m1" > /dev/null 2>&1
  mysql learner -e "set session cte_max_recursion_depth = 5000; create table ic_m1 (id int primary key, doc json); insert into ic_m1 (id, doc) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, json_object('name', concat('n', n), 'n', n mod 100, 'tags', if(n mod 3 = 0, json_array('red'), json_array('blue', 'green'))) from s; insert into ic_m1 values (2001, json_object('name', 'target', 'n', 999, 'tags', json_array('rare')))" > /dev/null 2>&1
goal: |
  The same documents are in the database and in MySQL. Build every index the
  lesson used and weigh them against the table, watch what two thousand inserts do
  to a GIN index, then ask the other two engines how they index a document.

  1. `cost.txt` -- six indexes on one document column with what each costs, and the
     table beside all of them
  2. `pending.txt` -- the storage options and the settings, the index before and
     after two thousand more documents, what moving the pending list does, and the
     same two thousand with the buffering off
  3. `mysql.txt` -- the refusal for an index on the document column, a generated
     column and the plan that uses it, a functional index and the spelling that
     misses it, a multi-valued index with the three operators that use it, and what
     the three indexes cost
  4. `sqlite.txt` -- the same documents with a scan, an index on the extraction
     function, the operator spelling with its own index, an index on the whole
     column, what each one costs, and nothing left behind in any of the three
hints:
  - 'A document column with two or three indexes on it is ordinary, and the ratio to the table is the thing to notice.'
  - 'New GIN entries are buffered in a pending list, so the index grows faster than its contents.'
  - 'MySQL offers three routes and all of them mean declaring the path in advance.'
  - 'SQLite can index an expression because the document functions are deterministic.'
solution: |
  cd /home/learner/lab/jsonb-index-cost
  rm -f cost.txt pending.txt mysql.txt sqlite.txt ic.db
  echo "six indexes on one document column:" >> cost.txt
  psql -w -q -d learner -tA -F '|' -c "create index ic_gin on ic_t1 using gin (doc)" -c "create index ic_path on ic_t1 using gin (doc jsonb_path_ops)" -c "create index ic_btree on ic_t1 (doc)" -c "create index ic_hash on ic_t1 using hash (doc)" -c "create index ic_name on ic_t1 ((doc ->> 'name'))" -c "create index ic_tags on ic_t1 using gin ((doc -> 'tags') jsonb_path_ops)" -c "select c.relname, a.amname, pg_relation_size(c.oid) as bytes from pg_class c join pg_am a on a.oid = c.relam where c.relname like 'ic#_%' escape '#' and c.relkind = 'i' order by pg_relation_size(c.oid) desc, c.relname" >> cost.txt
  echo "the table beside all of them:" >> cost.txt
  psql -w -d learner -tA -F '|' -c "select pg_relation_size('ic_t1') as table_bytes, pg_indexes_size('ic_t1') as all_index_bytes, count(*) as indexes from pg_index where indrelid = 'ic_t1'::regclass" >> cost.txt
  echo "the options and the settings:" >> pending.txt
  psql -w -q -d learner -tA -F '|' -c "drop index ic_path, ic_btree, ic_hash, ic_name, ic_tags" -c "select reloptions is null as no_options_set from pg_class where relname = 'ic_gin'" >> pending.txt
  psql -w -d learner -tA -F '|' -c "select name, setting, unit from pg_settings where name like 'gin%' order by name" >> pending.txt
  echo "the index before and after two thousand more documents:" >> pending.txt
  psql -w -d learner -tAc "select pg_relation_size('ic_gin')" >> pending.txt
  psql -w -q -d learner -tAc "insert into ic_t1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tags', '[\"red\"]'::jsonb, 'meta', jsonb_build_object('ok', true, 'level', 1)) from generate_series(2002, 4001) g" -c "select pg_relation_size('ic_gin')" >> pending.txt
  echo "moving the pending list into the tree:" >> pending.txt
  psql -w -q -d learner -tA -F '|' -c "select gin_clean_pending_list('ic_gin') as pages_moved" -c "select pg_relation_size('ic_gin') as after_the_move" >> pending.txt
  echo "the same two thousand with the buffering off:" >> pending.txt
  psql -w -q -d learner -tA -F '|' -c "alter index ic_gin set (fastupdate = off)" -c "select reloptions from pg_class where relname = 'ic_gin'" >> pending.txt
  psql -w -q -d learner -tA -F '|' -c "insert into ic_t1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tags', '[\"red\"]'::jsonb, 'meta', jsonb_build_object('ok', true, 'level', 1)) from generate_series(4002, 6001) g" -c "select pg_relation_size('ic_gin') as with_fastupdate_off" -c "select gin_clean_pending_list('ic_gin') as pages_moved" >> pending.txt
  echo "an index on the document column:" >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "create index ic_m_doc on ic_m1 (doc)" >> mysql.txt 2>&1
  echo "a generated column instead:" >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "alter table ic_m1 add column nm varchar(30) generated always as (doc ->> '$.name') stored, add index ic_m_nm (nm); select count(*) as rows_with_a_name from ic_m1 where nm is not null" >> mysql.txt
  mysql --default-character-set=utf8mb4 --raw learner -e "select column_name, generation_expression from information_schema.columns where table_schema = 'learner' and table_name = 'ic_m1' and column_name = 'nm'" >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ic_m1 where doc ->> '$.name' = 'target'" | cut -f5,7,12 >> mysql.txt
  echo "a functional index, and the spelling that misses it:" >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "create index ic_m_n on ic_m1 ((cast(doc -> '$.n' as unsigned))); analyze table ic_m1" | tail -1 >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ic_m1 where cast(doc -> '$.n' as unsigned) = 7" | cut -f5,7,12 >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ic_m1 where doc ->> '$.n' = 7" | cut -f5,7,12 >> mysql.txt
  echo "a multi-valued index over the array:" >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "create index ic_m_tags on ic_m1 ((cast(doc -> '$.tags' as char(10) array))); analyze table ic_m1" | tail -1 >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ic_m1 where 'rare' member of (doc -> '$.tags')" | cut -f5,7,12 >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ic_m1 where json_contains(doc -> '$.tags', '[\"rare\"]')" | cut -f5,7,12 >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select count(*) from ic_m1 where json_overlaps(doc -> '$.tags', '[\"rare\"]')" | cut -f5,7,12 >> mysql.txt
  echo "what the three of them are, and what they cost:" >> mysql.txt
  mysql --default-character-set=utf8mb4 --raw learner -e "select index_name, column_name, expression from information_schema.statistics where table_schema = 'learner' and table_name = 'ic_m1' order by index_name" >> mysql.txt
  mysql --default-character-set=utf8mb4 learner -e "select data_length as table_bytes, index_length as index_bytes from information_schema.tables where table_schema = 'learner' and table_name = 'ic_m1'" >> mysql.txt
  echo "the same documents in SQLite:" >> sqlite.txt
  sqlite3 ic.db "create table ic_s1 (id integer primary key, doc text)" "insert into ic_s1 (id, doc) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, json_object('name', 'n' || n, 'n', n % 100, 'tags', case when n % 3 = 0 then json_array('red') else json_array('blue', 'green') end) from s" "insert into ic_s1 values (2001, json_object('name', 'target', 'n', 999, 'tags', json_array('rare')))" "select count(*) as documents from ic_s1" >> sqlite.txt
  echo "before and after an index on the expression:" >> sqlite.txt
  sqlite3 ic.db "explain query plan select count(*) from ic_s1 where json_extract(doc, '$.name') = 'target'" >> sqlite.txt
  sqlite3 ic.db "create index ic_s_name on ic_s1 (json_extract(doc, '$.name'))" "analyze" "explain query plan select count(*) from ic_s1 where json_extract(doc, '$.name') = 'target'" >> sqlite.txt
  echo "the operator spelling needs its own:" >> sqlite.txt
  sqlite3 ic.db "explain query plan select count(*) from ic_s1 where doc ->> '$.name' = 'target'" >> sqlite.txt
  sqlite3 ic.db "create index ic_s_arrow on ic_s1 (doc ->> '$.name')" "explain query plan select count(*) from ic_s1 where doc ->> '$.name' = 'target'" >> sqlite.txt
  echo "and an index on the whole column answers nothing about the contents:" >> sqlite.txt
  sqlite3 ic.db "create index ic_s_doc on ic_s1 (doc)" "explain query plan select count(*) from ic_s1 where doc like '%rare%'" >> sqlite.txt
  sqlite3 ic.db -table "select name, sum(pgsize) as bytes from dbstat where name like 'ic#_s%' escape '#' group by name order by name" >> sqlite.txt
  psql -w -q -d learner -c "drop table ic_t1" > /dev/null
  mysql --default-character-set=utf8mb4 learner -e "drop table ic_m1"
  rm -f ic.db
  echo "what is left:" >> sqlite.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ic#_%' escape '#'" >> sqlite.txt
  mysql --default-character-set=utf8mb4 learner -N -e "select count(*) from information_schema.tables where table_schema = 'learner' and table_name like 'ic#_%' escape '#'" >> sqlite.txt
  find /home/learner/lab/jsonb-index-cost -maxdepth 1 -name 'ic.db' | wc -l >> sqlite.txt
checks:
  - name: "what the whole set costs"
    run: cd /home/learner/lab/jsonb-index-cost && test -s cost.txt && cat cost.txt
    expect: |
      six indexes on one document column:
      ic_btree|btree|327680
      ic_gin|gin|172032
      ic_path|gin|155648
      ic_hash|hash|81920
      ic_name|btree|65536
      ic_t1_pkey|btree|65536
      ic_tags|gin|16384
      the table beside all of them:
      319488|884736|7
  - name: "the pending list"
    run: cd /home/learner/lab/jsonb-index-cost && test -s pending.txt && cat pending.txt
    expect: |
      the options and the settings:
      t
      gin_fuzzy_search_limit|0|
      gin_pending_list_limit|4096|kB
      the index before and after two thousand more documents:
      172032
      622592
      moving the pending list into the tree:
      55
      794624
      the same two thousand with the buffering off:
      {fastupdate=off}
      794624
      0
  - name: "the three routes in MySQL"
    run: cd /home/learner/lab/jsonb-index-cost && test -s mysql.txt && cat mysql.txt
    expect: |
      an index on the document column:
      ERROR 3152 (42000) at line 1: JSON column 'doc' supports indexing only via generated columns on a specified JSON path.
      a generated column instead:
      rows_with_a_name
      2001
      COLUMN_NAME	GENERATION_EXPRESSION
      nm	json_unquote(json_extract(`doc`,_utf8mb4\'$.name\'))
      type	key	Extra
      ref	ic_m_nm	NULL
      a functional index, and the spelling that misses it:
      learner.ic_m1	analyze	status	OK
      type	key	Extra
      ref	ic_m_n	NULL
      type	key	Extra
      ALL	NULL	Using where
      a multi-valued index over the array:
      learner.ic_m1	analyze	status	OK
      type	key	Extra
      ref	ic_m_tags	Using where
      type	key	Extra
      range	ic_m_tags	Using where
      type	key	Extra
      range	ic_m_tags	Using where
      what the three of them are, and what they cost:
      INDEX_NAME	COLUMN_NAME	EXPRESSION
      ic_m_n	NULL	cast(json_extract(`doc`,_utf8mb4\'$.n\') as unsigned)
      ic_m_nm	nm	NULL
      ic_m_tags	NULL	cast(json_extract(`doc`,_utf8mb4\'$.tags\') as char(10) array)
      PRIMARY	id	NULL
      table_bytes	index_bytes
      229376	212992
  - name: "an index on an expression in SQLite"
    run: cd /home/learner/lab/jsonb-index-cost && test -s sqlite.txt && cat sqlite.txt
    expect: |
      the same documents in SQLite:
      2001
      before and after an index on the expression:
      QUERY PLAN
      `--SCAN ic_s1
      QUERY PLAN
      `--SEARCH ic_s1 USING INDEX ic_s_name (<expr>=?)
      the operator spelling needs its own:
      QUERY PLAN
      `--SCAN ic_s1
      QUERY PLAN
      `--SEARCH ic_s1 USING INDEX ic_s_arrow (<expr>=?)
      and an index on the whole column answers nothing about the contents:
      QUERY PLAN
      `--SCAN ic_s1
      +------------+--------+
      |    name    | bytes  |
      +------------+--------+
      | ic_s1      | 110592 |
      | ic_s_arrow | 32768  |
      | ic_s_doc   | 106496 |
      | ic_s_name  | 32768  |
      +------------+--------+
      what is left:
      0
      0
      0
```
