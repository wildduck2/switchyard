---
id: indexing-full-text
title: "Indexing full text"
summary: "The two index kinds for a vector, an expression against a stored column, and which questions each kind of index can answer on its own."
minutes: 45
objectives:
  - "Index a tsvector with GIN and measure the same search before and after"
  - "Choose between an index on an expression and a stored generated column"
  - "Name the queries a text index cannot answer on its own"
  - "Read what a text index costs to keep"
---

Every search in the three lessons before this one read the whole table. That was
fine for a handful of sentences written out in the query, and it is the reason a
search over a real table is slow enough to notice. A document type the server can
index is the whole point of the two types, and this lesson is about the index.

The lab is two thousand documents in one table. One word is in two of them, one
word is in five hundred, and one word is in all two thousand, so a plan that finds
two rows and a plan that reads two thousand are easy to tell apart, and the three
words together are enough to show that an index is not always the right answer.
The course MySQL server and a SQLite file come at the end.

## The two kinds of index

The vector type has three operator classes, one for each of three access methods.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select am.amname, o.opcname, o.opcdefault from pg_opclass o join pg_am am on am.oid = o.opcmethod where o.opcintype = 'tsvector'::regtype order by am.amname, o.opcname"
btree|tsvector_ops|t
gin|tsvector_ops|t
gist|tsvector_ops|t
```

The btree class exists because the type has a total order, not because it can
search inside a document. The two that matter are the inverted index and the
generalised search tree, and the difference between them starts with how many
operators each one can serve.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select amopstrategy, amopopr::regoperator from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'tsvector_ops' and opcmethod = (select oid from pg_am where amname = 'gin')) order by amopstrategy"
1|@@(tsvector,tsquery)
2|@@@(tsvector,tsquery)
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select amopstrategy, amopopr::regoperator from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'tsvector_ops' and opcmethod = (select oid from pg_am where amname = 'gist')) order by amopstrategy"
1|@@(tsvector,tsquery)
```

Both serve the matching operator. The inverted class also serves the older
spelling of it, which is the same test. One operator is the whole of the
interface, which is why the rest of this lesson is about which queries written
with that operator reach the index rather than about choosing between operators.

Four other things that get mentioned whenever text search is discussed are
extensions rather than parts of the server, and one of them is not even available
here.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, default_version, coalesce(installed_version, 'not installed') as installed from pg_available_extensions where name in ('btree_gin', 'btree_gist', 'rum', 'pg_trgm', 'unaccent') order by name"
btree_gin|1.3|not installed
btree_gist|1.8|not installed
pg_trgm|1.6|not installed
unaccent|1.1|not installed
```

The four that are available are not installed. The fifth name, which is the
extension that can return text matches in rank order from the index, is not in the
list at all, so nothing in this lesson can use it. Installing extensions is the
subject of the module on [[extensions]].

## The table, and the search with no index

```console runnable
$ psql -w -d learner -q -c "create table ft_t1 (id int primary key, tag int, title text, body text)"
```

```console runnable
$ psql -w -d learner -q -c "insert into ft_t1 (id, tag, title, body) select g, g % 7, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and ' || (array['alpha', 'beta', 'gamma', 'delta'])[1 + g % 4] || case when g % 1000 = 0 then ' and one pangolin' else '' end from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) ft_t1"
```

The three words to search for are in two documents, five hundred documents and
all two thousand.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from ft_t1) as rows_loaded, (select count(*) from ft_t1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')) as pangolin, (select count(*) from ft_t1 where to_tsvector('english', body) @@ to_tsquery('english', 'alpha')) as alpha, (select count(*) from ft_t1 where to_tsvector('english', body) @@ to_tsquery('english', 'common')) as common"
2000|2|500|2000
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_t1') as table_bytes, pg_size_pretty(pg_relation_size('ft_t1')) as readable"
237568|232 kB
```

With no index, a search for the rare word reads the table.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:"
                                   QUERY PLAN                                   
--------------------------------------------------------------------------------
 Seq Scan on ft_t1 (actual rows=2.00 loops=1)
   Filter: (to_tsvector('english'::regconfig, body) @@ '''pangolin'''::tsquery)
   Rows Removed by Filter: 1998
(5 rows)
```

Two rows out of two thousand, and the function ran on every row to find out. The
same plan with the buffer counting turned on says how many pages that was.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers) select id from ft_t1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep "shared hit" | head -1
   Buffers: shared hit=33
```

Thirty three pages for two rows. That number is the baseline for the rest of the
lesson.

## An index on the expression

The first of the two ways to index the text is to index the expression the query
uses.

```console runnable
$ psql -w -d learner -q -c "create index ft_e1 on ft_t1 using gin (to_tsvector('english', body))"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:"
                                        QUERY PLAN                                        
------------------------------------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (to_tsvector('english'::regconfig, body) @@ '''pangolin'''::tsquery)
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on ft_e1 (actual rows=2.00 loops=1)
         Index Cond: (to_tsvector('english'::regconfig, body) @@ '''pangolin'''::tsquery)
         Index Searches: 1
(8 rows)
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers) select id from ft_t1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep "shared hit" | head -1
   Buffers: shared hit=5
```

Two rows from the index, two heap pages, five buffers instead of thirty three.
The recheck line is there because the bitmap can be lossy, and the reading to
remember from this plan is that the index returned exactly the two rows that
matched rather than a superset of them.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_t1') as table_bytes, pg_relation_size('ft_e1') as index_bytes"
237568|147456
```

The index is a hundred and forty seven thousand bytes against two hundred and
thirty seven thousand for the table, which is the ordinary price of an inverted
index over text.

An index on an expression is only used when the query contains that same
expression. The one argument spelling of the conversion function is a different
expression, and it is not immutable either, so it cannot be indexed at all.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where to_tsvector(body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:"
                        QUERY PLAN                        
----------------------------------------------------------
 Seq Scan on ft_t1 (actual rows=2.00 loops=1)
   Filter: (to_tsvector(body) @@ '''pangolin'''::tsquery)
   Rows Removed by Filter: 1998
(5 rows)
```

That is a sequential scan with the index sitting right there, and nothing in the
plan says why. The module on [[explain-and-the-planner]] has the general version
of this reading. The practical rule for text search is that every query has to
name the configuration and has to write the expression the same way the index
does.

## A column instead of an expression

The second way is to store the vector in a column of its own and index the column.
A generated column computes itself from the row, which means it cannot drift away
from the text it came from.

```console runnable
$ psql -w -d learner -q -c "alter table ft_t1 add column doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored"
```

The expression in a generated column has the same immutability requirement as an
index expression, for the same reason, so the one argument spelling is refused
here too.

```console runnable
$ psql -w -d learner -q -c "alter table ft_t1 add column bad tsvector generated always as (to_tsvector(body)) stored" 2>&1
ERROR:  generation expression is not immutable
```

```console runnable
$ psql -w -d learner -q -c "create index ft_g1 on ft_t1 using gin (doc)"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) ft_t1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_t1') as table_bytes, pg_relation_size('ft_e1') as expression_index, pg_relation_size('ft_g1') as column_index"
524288|147456|155648
```

The table went from two hundred and thirty seven thousand bytes to five hundred
and twenty four thousand, because a stored vector of the title and the body is
roughly the size of the title and the body. That is the cost of this arrangement
and the reason the expression index exists: an index on the expression stores the
lexemes once, in the index, while a stored column stores them twice, once in the
column and once in the index.

What the column buys is that the weights are in it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select doc from ft_t1 where id = 1000"
'1000':2A,12 'alpha':14 'bodi':4 'common':6 'document':1A 'filler':7 'hold':5 'number':11 'one':16 'pangolin':17 'word':8
```

The title is weighted A and the body D, which no index on a bare conversion of one
column can give you. The plan for a search against the column is the same shape as
the plan against the expression.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (doc @@ '''pangolin'''::tsquery)
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on ft_g1 (actual rows=2.00 loops=1)
         Index Cond: (doc @@ '''pangolin'''::tsquery)
         Index Searches: 1
(8 rows)
```

## What the index serves, and what it does not

A prefix query is answered from the index, because an inverted index is a sorted
list of lexemes and a prefix is a range of it.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'pangol:*')" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (doc @@ '''pangol'':*'::tsquery)
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on ft_g1 (actual rows=2.00 loops=1)
         Index Cond: (doc @@ '''pangol'':*'::tsquery)
         Index Searches: 1
(8 rows)
```

Two entries from the index, no rows rechecked away. A phrase query is answered
from the index too, but only halfway.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ phraseto_tsquery('english', 'one pangolin')" 2>&1 | grep -v "Time:"
                            QUERY PLAN                            
------------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (doc @@ '''one'' <-> ''pangolin'''::tsquery)
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on ft_g1 (actual rows=2.00 loops=1)
         Index Cond: (doc @@ '''one'' <-> ''pangolin'''::tsquery)
         Index Searches: 1
(8 rows)
```

The index found the two documents that hold both words, and the positions are not
in the index, so the adjacency test happened in the recheck. Here both rows pass
it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from ft_t1 where doc @@ phraseto_tsquery('english', 'one pangolin')) as the_phrase, (select count(*) from ft_t1 where doc @@ to_tsquery('english', 'one & pangolin')) as the_two_words"
2|2
```

A query that insists on a weight is the same story, and this time the recheck is
visible, because the weights are not in the index either.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from ft_t1 where doc @@ to_tsquery('english', 'pangolin:D')) as in_the_body, (select count(*) from ft_t1 where doc @@ to_tsquery('english', 'pangolin:A')) as in_the_title"
2|0
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'pangolin:A')" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=0.00 loops=1)
   Recheck Cond: (doc @@ '''pangolin'':A'::tsquery)
   Rows Removed by Index Recheck: 2
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on ft_g1 (actual rows=2.00 loops=1)
         Index Cond: (doc @@ '''pangolin'':A'::tsquery)
         Index Searches: 1
(9 rows)
```

The index returned two entries and the recheck threw both of them away, which is
exactly what a lossy index looks like when the lossy part is the part that
decides the answer.

A negation has nothing for the index to look up.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', '!(pangolin)')" 2>&1 | grep -v "Time:"
                   QUERY PLAN                    
-------------------------------------------------
 Seq Scan on ft_t1 (actual rows=1998.00 loops=1)
   Filter: (doc @@ '!''pangolin'''::tsquery)
   Rows Removed by Filter: 2
(5 rows)
```

That is correct rather than a failure. A query that asks for the documents without
a word is a query that matches almost every row, and reading the table is the
cheapest way to answer it.

Ordering by rank is not an index operation either.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'common') order by ts_rank(doc, to_tsquery('english', 'common')) desc limit 5" 2>&1 | grep -v "Time:"
                          QUERY PLAN                          
--------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Sort (actual rows=5.00 loops=1)
         Sort Key: (ts_rank(doc, '''common'''::tsquery)) DESC
         Sort Method: top-N heapsort  Memory: 25kB
         ->  Seq Scan on ft_t1 (actual rows=2000.00 loops=1)
               Filter: (doc @@ '''common'''::tsquery)
(8 rows)
```

The index is not even in the plan, because the filter matches every row. The top-N
sort is the only part the limit helps with. There is no access method in a stock
server that can return text matches in rank order, which is what the missing
extension in the first section would have added.

The last thing the index will not do is serve a filter that is not selective.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'alpha') limit 5" 2>&1 | grep -v "Time:"
                     QUERY PLAN                     
----------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Seq Scan on ft_t1 (actual rows=5.00 loops=1)
         Filter: (doc @@ '''alpha'''::tsquery)
         Rows Removed by Filter: 15
(6 rows)
```

Five hundred rows out of two thousand with a limit of five is cheaper to read off
the table than to look up, and the plan stops after twenty rows.

The two properties behind all of this are readable from the catalogue.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select i.indexrelid::regclass as index_name, pg_index_column_has_property(i.indexrelid, 1, 'returnable') as returnable, pg_index_column_has_property(i.indexrelid, 1, 'orderable') as orderable from pg_index i where i.indrelid = 'ft_t1'::regclass order by 1"
ft_t1_pkey|t|t
ft_e1|f|f
ft_g1|f|f
```

Neither text index can return a value and neither can produce an order, so every
plan that uses one is a bitmap heap scan with a recheck, and every ordering is a
sort.

## GiST beside GIN

The other access method builds a tree of signatures. A signature is a fixed number
of bits with one bit set per lexeme, so a document of any length becomes the same
small value, and a search can only ask whether the bits it wants are present.

```console runnable
$ psql -w -d learner -q -c "create index ft_x1 on ft_t1 using gist (doc)"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_g1') as gin_bytes, pg_relation_size('ft_x1') as gist_bytes"
155648|147456
```

At this size the two indexes are within six per cent of each other, which is not
the interesting difference. For a single word the signature test is enough.

```console runnable
$ psql -w -d learner -q -c "begin" -c "drop index ft_g1" -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'pangolin')" -c "rollback" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (doc @@ '''pangolin'''::tsquery)
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on ft_x1 (actual rows=2.00 loops=1)
         Index Cond: (doc @@ '''pangolin'''::tsquery)
         Index Searches: 1
(8 rows)
```

Two entries, no rechecks, the same answer the inverted index gave. For a prefix
query the two methods are not comparable at all. First the inverted one.

```console runnable
$ psql -w -d learner -q -c "begin" -c "drop index ft_x1" -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'pangol:*')" -c "rollback" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (doc @@ '''pangol'':*'::tsquery)
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on ft_g1 (actual rows=2.00 loops=1)
         Index Cond: (doc @@ '''pangol'':*'::tsquery)
         Index Searches: 1
(8 rows)
```

Now the same query with only the tree.

```console runnable
$ psql -w -d learner -q -c "begin" -c "drop index ft_g1" -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'pangol:*')" -c "rollback" 2>&1 | grep -v "Time:"
                           QUERY PLAN                           
----------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (doc @@ '''pangol'':*'::tsquery)
   Rows Removed by Index Recheck: 1998
   Heap Blocks: exact=61
   ->  Bitmap Index Scan on ft_x1 (actual rows=2000.00 loops=1)
         Index Cond: (doc @@ '''pangol'':*'::tsquery)
         Index Searches: 1
(9 rows)
```

Two thousand entries out of two thousand, a thousand nine hundred and ninety eight
of them thrown away by the recheck, and sixty one heap pages read to do it. A
signature cannot answer a question about a prefix, so the tree matched everything
and the recheck did the whole job. That is the reading that decides between the
two methods for a search box, because a search box sends prefix queries.

The signature length is an operator class parameter rather than an index option,
and it can be made longer.

```console runnable
$ psql -w -d learner -q -c "create index ft_x2 on ft_t1 using gist (doc tsvector_ops(siglen = 256))"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_x1') as default_signature, pg_relation_size('ft_x2') as longer_signature"
147456|147456
```

```console runnable
$ psql -w -d learner -q -c "begin" -c "drop index ft_g1" -c "drop index ft_x1" -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'pangol:*')" -c "rollback" 2>&1 | grep -v "Time:"
                           QUERY PLAN                           
----------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (doc @@ '''pangol'':*'::tsquery)
   Rows Removed by Index Recheck: 1998
   Heap Blocks: exact=61
   ->  Bitmap Index Scan on ft_x2 (actual rows=2000.00 loops=1)
         Index Cond: (doc @@ '''pangol'':*'::tsquery)
         Index Searches: 1
(9 rows)
```

The same two thousand entries and the same thousand nine hundred and ninety eight
rechecks. A longer signature reduces false positives for whole words, and it does
nothing at all for a prefix, which is a property of the question rather than of
the signature.

```console runnable
$ psql -w -d learner -q -c "drop index ft_x1"
```

```console runnable
$ psql -w -d learner -q -c "drop index ft_x2"
```

## The pending list

An inverted index is expensive to insert into, because one document adds one entry
per distinct lexeme. The default is not to pay that on every insert but to append
the new entries to a pending list and let a later read or a vacuum merge them.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select coalesce(array_to_string(reloptions, ','), 'no options') as options, pg_relation_size('ft_g1') as before_inserts from pg_class where relname = 'ft_g1'"
no options|155648
```

```console runnable
$ psql -w -d learner -q -c "insert into ft_t1 (id, tag, title, body) select g, g % 7, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and gamma' from generate_series(2001, 4000) g"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_g1') as after_inserts"
540672
```

The index grew from a hundred and fifty five thousand bytes to five hundred and
forty thousand for two thousand new documents, and most of that is the pending
list rather than the tree. The function that empties it says how many pages it
moved.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select gin_clean_pending_list('ft_g1') as pages_moved"
47
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_g1') as after_the_cleaner"
696320
```

The index is larger after the cleaner than before it, because the entries are now
in the tree where they belong and the pending list pages are free space inside the
index rather than space given back. Only a rebuild returns it.

```console runnable
$ psql -w -d learner -q -c "delete from ft_t1 where id > 2000"
```

```console runnable
$ psql -w -d learner -q -c "reindex index ft_g1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_g1') as after_the_reindex"
155648
```

The option that turns the pending list off makes every insert pay its own cost as
it goes.

```console runnable
$ psql -w -d learner -q -c "alter index ft_g1 set (fastupdate = off)"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select coalesce(array_to_string(reloptions, ','), 'no options') as options from pg_class where relname = 'ft_g1'"
fastupdate=off
```

```console runnable
$ psql -w -d learner -q -c "insert into ft_t1 (id, tag, title, body) select g, g % 7, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and gamma' from generate_series(2001, 4000) g"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_g1') as after_inserts, gin_clean_pending_list('ft_g1') as pages_moved"
311296|0
```

Three hundred and eleven thousand bytes for the same two thousand documents, and
nothing left for the cleaner to do. That is the setting for an index that is read
far more often than it is written, and the wrong setting for a table that takes
bulk loads. The module on [[mvcc-and-vacuum]] has the rest of the story about who
runs the cleaner.

```console runnable
$ psql -w -d learner -q -c "delete from ft_t1 where id > 2000"
```

```console runnable
$ psql -w -d learner -q -c "alter index ft_g1 reset (fastupdate)"
```

```console runnable
$ psql -w -d learner -q -c "reindex table ft_t1"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) ft_t1"
```

## Two columns in one index

A search is usually not the whole question. The documents have a tag, and the
question is the word and the tag together.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from ft_t1 where doc @@ to_tsquery('english', 'alpha')) as alpha_rows, (select count(*) from ft_t1 where tag = 2) as tag_rows, (select count(*) from ft_t1 where doc @@ to_tsquery('english', 'alpha') and tag = 2) as both"
500|286|71
```

Five hundred documents hold the word, two hundred and eighty six have the tag, and
seventy one have both. An inverted index over the vector and the integer together
is refused, because the integer has no class for this access method.

```console runnable
$ psql -w -d learner -q -c "create index ft_m2 on ft_t1 using gin (doc, tag)" 2>&1
ERROR:  data type integer has no default operator class for access method "gin"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

```console runnable
$ psql -w -d learner -q -c "create extension btree_gin"
```

```console runnable
$ psql -w -d learner -q -c "create index ft_m2 on ft_t1 using gin (doc, tag)"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_g1') as one_column, pg_relation_size('ft_m2') as two_columns"
155648|155648
```

The two column index is the same size as the one column index, and with both of
them present the planner chooses the one column one.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'alpha') and tag = 2" 2>&1 | grep -v "Time:"
                          QUERY PLAN                           
---------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=71.00 loops=1)
   Recheck Cond: (doc @@ '''alpha'''::tsquery)
   Filter: (tag = 2)
   Rows Removed by Filter: 429
   Heap Blocks: exact=61
   ->  Bitmap Index Scan on ft_g1 (actual rows=500.00 loops=1)
         Index Cond: (doc @@ '''alpha'''::tsquery)
         Index Searches: 1
(10 rows)
```

Five hundred entries from the index and four hundred and twenty nine rows thrown
away by a filter. Here is the same query with the one column index taken out of
the picture.

```console runnable
$ psql -w -d learner -q -c "begin" -c "drop index ft_g1" -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'alpha') and tag = 2" -c "rollback" 2>&1 | grep -v "Time:"
                            QUERY PLAN                             
-------------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=71.00 loops=1)
   Recheck Cond: ((doc @@ '''alpha'''::tsquery) AND (tag = 2))
   Heap Blocks: exact=60
   ->  Bitmap Index Scan on ft_m2 (actual rows=71.00 loops=1)
         Index Cond: ((doc @@ '''alpha'''::tsquery) AND (tag = 2))
         Index Searches: 1
(8 rows)
```

Seventy one entries from the index and no filter, which is what the second column
buys when it is the only index available. Whether that is worth a second index the
size of the first is a question about how often the tag is in the query, and the
plan above is the honest answer for this table: it was not worth it.

The extension cannot be dropped while an index depends on its class.

```console runnable
$ psql -w -d learner -q -c "drop extension btree_gin" 2>&1
ERROR:  cannot drop extension btree_gin because other objects depend on it
DETAIL:  index ft_m2 depends on operator class int4_ops for access method gin
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

```console runnable
$ psql -w -d learner -q -c "drop index ft_m2"
```

```console runnable
$ psql -w -d learner -q -c "drop extension btree_gin"
```

## An index over part of the table

The other way to put a scalar in the picture is an index over the rows that have
it.

```console runnable
$ psql -w -d learner -q -c "create index ft_p1 on ft_t1 using gin (doc) where tag = 2"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_g1') as whole_table, pg_relation_size('ft_p1') as one_tag"
155648|32768
```

Thirty two thousand bytes against a hundred and fifty five thousand, because the
index holds the documents of one tag rather than all of them.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'alpha') and tag = 2" 2>&1 | grep -v "Time:"
                          QUERY PLAN                           
---------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=71.00 loops=1)
   Recheck Cond: ((doc @@ '''alpha'''::tsquery) AND (tag = 2))
   Heap Blocks: exact=60
   ->  Bitmap Index Scan on ft_p1 (actual rows=71.00 loops=1)
         Index Cond: (doc @@ '''alpha'''::tsquery)
         Index Searches: 1
(8 rows)
```

Seventy one entries and no filter, from an index a fifth of the size. The rule for
a partial index is that the query has to repeat its predicate, and a query about
another tag cannot use it.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_t1 where doc @@ to_tsquery('english', 'alpha') and tag = 3" 2>&1 | grep -v "Time:"
                          QUERY PLAN                           
---------------------------------------------------------------
 Bitmap Heap Scan on ft_t1 (actual rows=71.00 loops=1)
   Recheck Cond: (doc @@ '''alpha'''::tsquery)
   Filter: (tag = 3)
   Rows Removed by Filter: 429
   Heap Blocks: exact=61
   ->  Bitmap Index Scan on ft_g1 (actual rows=500.00 loops=1)
         Index Cond: (doc @@ '''alpha'''::tsquery)
         Index Searches: 1
(10 rows)
```

## What the whole set costs

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select indexrelname, pg_relation_size(indexrelid) as bytes, idx_scan from pg_stat_user_indexes where relname = 'ft_t1' order by indexrelname"
ft_e1|147456|2
ft_g1|155648|13
ft_p1|32768|1
ft_t1_pkey|65536|5
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_size_pretty(pg_relation_size('ft_t1')) as table_size, pg_size_pretty(sum(pg_relation_size(indexrelid))) as every_index from pg_stat_user_indexes where relname = 'ft_t1'"
488 kB|392 kB
```

Three text indexes and a primary key over two thousand documents, three hundred
and ninety two kilobytes of index against four hundred and eighty eight of table,
and the scan counts say which of them earned their place. A real schema has one of
the first two text indexes and possibly the partial one, not all three at once.

## The same index in MySQL

```console runnable
$ mysql learner -e "create table ft_m1 (id int primary key, title varchar(100), body text) engine = innodb"
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 5000; insert into ft_m1 (id, title, body) with recursive s(n) as (select 1 union all select n + 1 from s where n < 2000) select n, concat('document ', n), concat('this body holds common filler words and the number ', n, ' and ', elt(1 + n % 4, 'alpha', 'beta', 'gamma', 'delta'), if(n % 1000 = 0, ' and one pangolin', '')) from s"
```

```console runnable
$ mysql learner -e "analyze table ft_m1" 2>&1 | cut -f3,4
Msg_type	Msg_text
status	OK
```

```console runnable
$ mysql learner -e "select count(*) as rows_loaded from ft_m1; select data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'ft_m1'"
rows_loaded
2000
DATA_LENGTH	INDEX_LENGTH
245760	0
```

The analyze is there so that the sizes which follow are what the server measures
now rather than what it last recorded. The index length is zero because the
primary key is the table in this engine and there are no other indexes yet. Now
the search, with no index in place.

```console runnable
$ mysql learner -e "select id from ft_m1 where match (body) against ('pangolin')" 2>&1
ERROR 1191 (HY000) at line 1: Can't find FULLTEXT index matching the column list
```

That is the first real difference from Postgres. There the search without an index
works and reads the table; here the search is an error, because the match operator
is not a function over the column but a request to use a full text index, and
there is not one. The only search that works without an index is a pattern match,
and it reads the table.

```console runnable
$ mysql learner -e "explain select id from ft_m1 where body like '%pangolin%'" 2>&1 | cut -f5,6,7
type	possible_keys	key
ALL	NULL	NULL
```

```console runnable
$ mysql learner -e "alter table ft_m1 add fulltext ft_b (body)"
```

```console runnable
$ mysql learner -e "analyze table ft_m1" > /dev/null 2>&1; mysql learner -e "select data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'ft_m1'"
DATA_LENGTH	INDEX_LENGTH
262144	65536
```

Both numbers moved, and neither of them is the full text index. The table grew by
one page because adding a full text index rebuilds it with a hidden document id
column, and the sixty five thousand bytes of index length are the unique index on
that hidden column. The full text index itself is somewhere else entirely: a set
of ordinary tables of its own.

```console runnable
$ mysql learner -e "select count(*) as auxiliary_tables, sum(name like '%_index_%') as index_tables from information_schema.innodb_tables where name like 'learner/fts_%'"
auxiliary_tables	index_tables
11	6
```

```console runnable
$ mysql learner -e "select sum(file_size) as auxiliary_bytes from information_schema.innodb_tablespaces where name like 'learner/fts_%'"
auxiliary_bytes
1425408
```

Eleven tables, six of which are the term index split by the first character of the
word, and more than five times the size of the table between them. None of that
shows up where the size of an index is normally read.

```console runnable
$ mysql learner -e "select id from ft_m1 where match (body) against ('pangolin')"
id
1000
2000
```

```console runnable
$ mysql learner -e "explain select id from ft_m1 where match (body) against ('pangolin')" 2>&1 | cut -f5,6,7
type	possible_keys	key
fulltext	ft_b	ft_b
```

```console runnable
$ mysql learner -e "show index from ft_m1" 2>&1 | cut -f3,5,11
Key_name	Column_name	Index_type
PRIMARY	id	BTREE
ft_b	body	FULLTEXT
```

The plan says the access type is the full text index and names it. The pattern
match is still a table scan, with the full text index present.

```console runnable
$ mysql learner -e "explain select id from ft_m1 where body like '%pangolin%'" 2>&1 | cut -f5,6,7
type	possible_keys	key
ALL	NULL	NULL
```

The query language of the index is the subject of the first lesson of this module.
What matters here is which spellings the index can serve.

```console runnable
$ mysql learner -e "select count(*) as prefix_matches from ft_m1 where match (body) against ('pangol*' in boolean mode); select count(*) as a_substring_of_a_word from ft_m1 where match (body) against ('ommon')"
prefix_matches
2
a_substring_of_a_word
0
```

A prefix in boolean mode is two rows, and a substring of a word is nothing, because
the index holds words. The parser that holds every run of two characters instead
is chosen per index, and it is the only way to search inside a word.

```console runnable
$ mysql learner -e "alter table ft_m1 add fulltext ft_t (title) with parser ngram"
```

```console runnable
$ mysql learner -e "select count(*) as ngram_matches from ft_m1 where match (title) against ('ocum' in boolean mode)"
ngram_matches
2000
```

Four characters out of the middle of every title, found by an index that does not
know what a word is.

```console runnable
$ mysql learner -e "show index from ft_m1" 2>&1 | cut -f3,5,11
Key_name	Column_name	Index_type
PRIMARY	id	BTREE
ft_b	body	FULLTEXT
ft_t	title	FULLTEXT
```

```console runnable
$ mysql learner -e "select count(*) as auxiliary_tables from information_schema.innodb_tables where name like 'learner/fts_%'; select sum(file_size) as auxiliary_bytes from information_schema.innodb_tablespaces where name like 'learner/fts_%'"
auxiliary_tables
17
auxiliary_bytes
2195456
```

Two full text indexes on one table are seventeen auxiliary tables and two million
bytes, which is the price of searching a column two ways in this server.

## The same index in SQLite

There is no document type and no index kind. What there is is a whole table
implementation, so the index is a table and the choice is how it relates to the
one holding the text.

```console runnable
$ sqlite3 ft.db "create table ft_s1(id integer primary key, title text, body text)"
```

```console runnable
$ sqlite3 ft.db "insert into ft_s1 with recursive s(n) as (select 1 union all select n + 1 from s where n < 2000) select n, 'document ' || n, 'this body holds common filler words and the number ' || n || ' and ' || (case n % 4 when 1 then 'alpha' when 2 then 'beta' when 3 then 'gamma' else 'delta' end) || (case when n % 1000 = 0 then ' and one pangolin' else '' end) from s"
```

```console runnable
$ sqlite3 ft.db "select count(*) as rows_loaded from ft_s1"
2000
```

```console runnable
$ wc -c < ft.db
184320
```

```console runnable
$ sqlite3 ft.db "explain query plan select id from ft_s1 where body like '%pangolin%'"
QUERY PLAN
`--SCAN ft_s1
```

A pattern search reads the table here too. The first of the two arrangements keeps
the text in the ordinary table and tells the index where to find it.

```console runnable
$ sqlite3 ft.db "create virtual table ft_i1 using fts5(title, body, content='ft_s1', content_rowid='id')"
```

```console runnable
$ sqlite3 ft.db "insert into ft_i1(ft_i1) values('rebuild')"
```

```console runnable
$ wc -c < ft.db
360448
```

```console runnable
$ sqlite3 ft.db "select name from sqlite_master where name like 'ft_i1%' order by name"
ft_i1
ft_i1_config
ft_i1_data
ft_i1_docsize
ft_i1_idx
```

A hundred and seventy six thousand bytes of index for a hundred and eighty four
thousand byte table, in four shadow tables beside the virtual table itself, which
is the name queries use. The search takes that name on the left.

```console runnable
$ sqlite3 -table ft.db "select rowid, title from ft_i1 where ft_i1 match 'pangolin'"
+-------+---------------+
| rowid |     title     |
+-------+---------------+
| 1000  | document 1000 |
| 2000  | document 2000 |
+-------+---------------+
```

```console runnable
$ sqlite3 ft.db "explain query plan select rowid from ft_i1 where ft_i1 match 'pangolin'"
QUERY PLAN
`--SCAN ft_i1 VIRTUAL TABLE INDEX 0:M2
```

The plan says the virtual table was given the search, which is this engine's way
of saying the index was used.

An external content index is not maintained by the engine. A row inserted into the
table it points at is simply not in it.

```console runnable
$ sqlite3 ft.db "insert into ft_s1 values (2001, 'document 2001', 'a body with one pangolin in it')"
```

```console runnable
$ sqlite3 ft.db "select count(*) as found_without_a_trigger from ft_i1 where ft_i1 match 'pangolin'"
2
```

Two, not three. The index has no idea the row arrived. Keeping it current is three
triggers you write yourself, one per statement kind.

```console runnable
$ sqlite3 ft.db "create trigger ft_ai after insert on ft_s1 begin insert into ft_i1(rowid, title, body) values (new.id, new.title, new.body); end"
```

```console runnable
$ sqlite3 ft.db "insert into ft_s1 values (2002, 'document 2002', 'another body with one pangolin in it')"
```

```console runnable
$ sqlite3 ft.db "select count(*) as found_with_a_trigger from ft_i1 where ft_i1 match 'pangolin'"
3
```

That is the whole of the maintenance story: a GIN index is maintained by the
server and this one is maintained by whoever wrote the triggers, and a missing
trigger is a search that quietly misses rows.

The index can be asked to merge its segments.

```console runnable
$ sqlite3 ft.db "insert into ft_i1(ft_i1) values('optimize')"
```

```console runnable
$ wc -c < ft.db
495616
```

```console runnable
$ sqlite3 ft.db "vacuum"
```

```console runnable
$ wc -c < ft.db
360448
```

The file grew by a hundred and thirty five thousand bytes while the index was
merged and gave all of it back to a vacuum, which is the same free space story the
inverted index told, with the file size standing in for the index size.

The second arrangement stores no copy of the text at all.

```console runnable
$ sqlite3 ft.db "create virtual table ft_i2 using fts5(title, body, content='')"
```

```console runnable
$ sqlite3 ft.db "insert into ft_i2(rowid, title, body) select id, title, body from ft_s1"
```

```console runnable
$ sqlite3 -table ft.db "select rowid, coalesce(title, 'nothing stored') as title_column from ft_i2 where ft_i2 match 'pangolin'"
+-------+----------------+
| rowid |  title_column  |
+-------+----------------+
| 1000  | nothing stored |
| 2000  | nothing stored |
| 2001  | nothing stored |
| 2002  | nothing stored |
+-------+----------------+
```

The search works and the column comes back as a null, which the coalesce in the
query turns into a label, because there is nothing to come back from. Such a table
also cannot be deleted from.

```console runnable
$ sqlite3 ft.db "delete from ft_i2 where rowid = 1000" 2>&1
Error: stepping, cannot DELETE from contentless fts5 table: ft_i2
```

```console runnable
$ sqlite3 ft.db "vacuum"
```

```console runnable
$ wc -c < ft.db
536576
```

A hundred and seventy six thousand bytes, the same as the external content index,
because neither of them stores the text. The difference between them is that the
external content one can read the column out of the table it points at, and this
one cannot give you anything but the row id.

## Clearing up

```console runnable
$ psql -w -d learner -q -c "drop table ft_t1"
```

```console runnable
$ mysql learner -e "drop table ft_m1"
```

```console runnable
$ rm -f ft.db
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_class where relname like 'ft%' and relnamespace = 'public'::regnamespace) as pg_objects_left, (select count(*) from pg_extension where extname = 'btree_gin') as extensions_left"
0|0
```

```console runnable
$ mysql learner -e "select count(*) as mysql_tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'ft%'; select count(*) as auxiliary_tables_left from information_schema.innodb_tables where name like 'learner/fts_%'"
mysql_tables_left
0
auxiliary_tables_left
0
```

```console runnable
$ ls ft.db 2>&1 | sed 's/.*: //'
No such file or directory
```

## What to remember

A vector column can be indexed two ways, and the choice is where the lexemes live.
An index on the expression stores them once and requires every query to write the
expression the same way; a stored generated column stores them twice and carries
the weights, which no index on a bare conversion can.

An inverted index serves one operator. Everything else about which queries it can
answer follows from what it stores, which is lexemes and nothing else: a prefix is
a range of them and is answered from the index, while positions and weights are
not in it, so a phrase query and a weighted query are answered by rechecking the
rows the index returned.

A generalised search tree index stores a signature per document instead of the
lexemes. For one word it answers as precisely as the inverted index; for a prefix
it matches every document and leaves the whole job to the recheck. A longer
signature does not change that.

A negation, an unselective word and an order by rank are not index work, and a
sequential scan for any of them is the planner being right rather than the index
failing.

The pending list makes inserts into an inverted index cheap and leaves the index
larger than it needs to be. Turning it off is right for an index read far more
often than written; a rebuild is the only thing that gives the space back.

In MySQL a search with no full text index is an error rather than a slow query,
and the index lives in a set of auxiliary tables that the usual index size does
not count. In SQLite the index is a table of its own, and an external content
index is only as current as the triggers somebody wrote for it.
```quiz
id: ft-q1
question: A column holds a tsvector and three access methods will accept it. Which of them can answer a search for a word inside a document?
options:
  - text: The inverted index and the generalised search tree, since the btree class exists for ordering and equality on the whole value
    correct: true
    explain: All three have a default class for the type, and the catalogue shows it. The inverted and the tree classes serve the matching operator, and the inverted one also serves the older spelling of the same test. A btree over a vector can compare one whole vector with another, which is not a search.
  - text: All three, since all three have a default operator class for the type
    why: Having a class is not the same as serving the matching operator. The strategy lists show one operator for the tree and two spellings of one operator for the inverted index.
  - text: Only the inverted index, which is why the other two classes are never used for text
    why: The tree class serves the matching operator too, and the lesson measures a search that uses it.
  - text: Any of them, because the operator is resolved by the type rather than by the access method
    why: An operator reaches an index only through the operator class of that access method, which is what the strategy rows are.
```
```quiz
id: ft-q2
question: There is a GIN index on the two argument conversion of the body column, and a query written with the one argument spelling of that function reads the whole table. Why?
options:
  - text: The expression in the query is not the expression in the index, and the one argument form is not immutable either, so it cannot be indexed at all
    correct: true
    explain: An index on an expression is used only when the query contains the same expression. The one argument form also reads a setting, which is why the same spelling is refused in a generated column with the message that the generation expression is not immutable. Naming the configuration in every query is the whole fix.
  - text: The index is not usable until the table is analyzed again
    why: The index worked for the two argument spelling in the plan immediately before, on the same table with the same statistics.
  - text: A GIN index cannot serve a filter written as a function call, only one written against a column
    why: The expression index in this lesson serves exactly such a filter, and the plan names it.
  - text: The one argument form returns a different type, so the operator does not match
    why: Both forms return a vector. The difference is the configuration argument and the volatility that comes with reading it from a setting.
```
```quiz
id: ft-q3
question: You can index the text by indexing the expression or by storing the vector in a generated column and indexing that. What does the stored column cost and what does it buy?
options:
  - text: It stores the lexemes twice, in the column and in the index, and it buys the weights, which no index on a bare conversion of one column can carry
    correct: true
    explain: Adding the stored column took the table from two hundred and thirty seven thousand bytes to five hundred and twenty four thousand, roughly the size of the text it was computed from, while the index on it is the same size as the index on the expression. The column holds the title labelled A and the body labelled D, which is what makes a weighted query possible.
  - text: It costs nothing extra, since the column is computed when it is read
    why: A stored generated column is written to the table. The table doubled in size when it was added.
  - text: It buys a smaller index, because the lexemes are already computed
    why: The two indexes are a hundred and forty seven thousand and a hundred and fifty five thousand bytes. The index is the same size either way.
  - text: It buys the ability to order by rank from the index
    why: No stock access method can return text matches in rank order. The plan for an order by rank is a sort either way.
```
```quiz
id: ft-q4
question: A query asks for a word with the label A. The plan shows two entries coming out of the index and two rows removed by the index recheck, leaving nothing. What does that prove?
options:
  - text: The weights are not in the index, so the index found the lexeme and the recheck tested the label against the row
    correct: true
    explain: An inverted index over a vector stores lexemes and nothing else. The same is true of positions, which is why a phrase query also comes back through a recheck. In this table the word is in the body, labelled D, so a question about the title label returns nothing after the recheck.
  - text: The index is corrupt, since an index should not return rows that do not match
    why: A lossy index is allowed to return a superset. That is what the recheck line exists for.
  - text: The query should have been written without the label to use the index
    why: The query did use the index. The label is simply tested after the index rather than inside it.
  - text: The two rows were removed because they were not visible to the transaction
    why: Visibility removal is not a recheck. The recheck re-evaluates the condition on the row.
```
```quiz
id: ft-q5
question: The same prefix query is run twice, once with only a GIN index and once with only a GiST index. The first returns two entries from the index and the second returns two thousand of which a thousand nine hundred and ninety eight are rechecked away. Why?
options:
  - text: A GiST index stores a signature per document, which cannot answer a question about a prefix, so the tree matched everything and the recheck did the whole job
    correct: true
    explain: An inverted index is a sorted list of lexemes, so a prefix is a range of it. A signature is a fixed number of bits with one set per lexeme, and no bit pattern answers whether some lexeme starts with a given string. Making the signature longer does not change it, which the index built with a signature length of two hundred and fifty six proves by giving the same two thousand entries.
  - text: The GiST index was out of date and had to recheck every row
    why: Both indexes were built on the same static table in the same probe. The difference is what each one stores.
  - text: The GiST index is lossy only for prefixes because of its size, so a bigger index would be exact
    why: The index with the longer signature is the same size and gives the same result.
  - text: The prefix query was rewritten into a different query for the tree
    why: The index condition printed in both plans is the same prefix query.
```
```quiz
id: ft-q6
question: Two thousand documents are inserted into a table with a GIN index. The index goes from a hundred and fifty five thousand bytes to five hundred and forty thousand, the cleaning function moves forty seven pages, and the index is then larger still. What is going on?
options:
  - text: New entries go to a pending list rather than into the tree, and emptying it moves them into the tree while leaving the pending pages as free space inside the index
    correct: true
    explain: The pending list is what makes inserts into an inverted index cheap, since one document otherwise adds one entry per distinct lexeme. The space it used is reusable inside the index and is not given back, so only a rebuild returns it, which takes the index back to a hundred and fifty five thousand bytes. With the list turned off the same inserts leave the index at three hundred and eleven thousand bytes and the cleaner with nothing to move.
  - text: The cleaning function rebuilt the index and a rebuild always grows it
    why: A rebuild of the same index shrinks it back to its original size in the next reading.
  - text: The index grew because the deleted rows are still in it
    why: Nothing had been deleted at that point. The growth is the two thousand new documents and the pending list holding their entries.
  - text: The index doubled because the pending list is a copy of the tree
    why: The pending list holds the entries that have not been merged yet, not a copy of anything.
```
```quiz
id: ft-q7
question: A GIN index over the vector and an integer column together is exactly the size of the index over the vector alone, and with both present the planner chooses the one column index. Is the two column index useless?
options:
  - text: Not useless, but unearned here, since with the one column index gone it returns seventy one entries instead of five hundred and needs no filter
    correct: true
    explain: The integer needs a class from an extension before the index can be built at all, and the refusal names the data type and the access method. Whether the second column is worth a second index the size of the first depends on how often the scalar is in the query. For this table the planner's answer was that it was not.
  - text: It is useless, because a GIN index can only ever use its first column
    why: The plan with the one column index removed shows an index condition over both columns and seventy one entries out of the index.
  - text: It is useless, because the planner can never use a multicolumn index for a text search
    why: It did use it, as soon as it was the only index that could serve the query.
  - text: It would be used if the table were analyzed again
    why: The table was analyzed in the same sequence. The two paths simply cost about the same, and one of them was chosen.
```
```quiz
id: ft-q8
question: A GIN index built with a where clause on one tag is a fifth of the size of the full index and serves a query about that tag with no filter. What happens to a query about a different tag?
options:
  - text: It cannot use the partial index at all and falls back to the full index with a filter on the tag
    correct: true
    explain: A partial index is usable only when the query implies its predicate. The query about the other tag gets five hundred entries from the full index and four hundred and twenty nine rows removed by a filter, which is the same plan the table had before the partial index existed.
  - text: It uses the partial index and returns nothing, since the index holds only the one tag
    why: An index that does not cover the rows a query asks about is not a usable index for it. The server knows that from the predicate.
  - text: It raises an error, because the predicate does not match
    why: A partial index never makes a query fail. It is either usable or ignored.
  - text: It uses the partial index after rechecking every row
    why: The plan names the full index, not the partial one.
```
```quiz
id: ft-q9
question: In MySQL a match search against a column with no full text index on it is an error rather than a slow query. What else about that engine follows from the same design?
options:
  - text: The index is a set of auxiliary tables whose size the table's index length does not report, and the search spelling is tied to an index that must exist first
    correct: true
    explain: Eleven auxiliary tables appear for one full text index, six of them the term index split by the first character of the word, and they are more than five times the size of the table while the reported index length holds only the unique index on the hidden document id column. A second full text index on the same table makes seventeen such tables. In Postgres the same search works without any index and reads the table.
  - text: A pattern match with wildcards at both ends uses the full text index once it exists
    why: The plan for that pattern match is a full table scan before and after the index is created.
  - text: The index length column grows by the size of the full text index
    why: It grew by sixty five thousand bytes, which is the unique index on the hidden document id column that a full text index requires.
  - text: A substring of a word is found by the index, since it holds every run of characters
    why: The default parser holds words. A substring of a word returns nothing, and finding one needs an index built with the parser that holds runs of two characters.
```

```task
id: p-ft-build
title: "The two kinds of index, an expression and a stored column"
folder: /home/learner/lab/text-index-build
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-index-build
  cd /home/learner/lab/text-index-build
  rm -f classes.txt before.txt expression.txt column.txt
  psql -w -d learner -q -c "drop table if exists ft_q1" 2>/dev/null
  psql -w -d learner -q -c "create table ft_q1 (id int primary key, tag int, title text, body text)"
  psql -w -d learner -q -c "insert into ft_q1 (id, tag, title, body) select g, g % 7, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and ' || (array['alpha', 'beta', 'gamma', 'delta'])[1 + g % 4] || case when g % 1000 = 0 then ' and one pangolin' else '' end from generate_series(1, 2000) g"
  psql -w -d learner -q -c "vacuum (analyze) ft_q1"
goal: |
  Two thousand documents are already in a table called ft_q1, with one word in
  two of them, one in a quarter of them and one in all of them. Search them with no
  index, then build the two ways of indexing the same text.

  1. `classes.txt` -- the operator classes a vector has, the operators the inverted
     and the tree classes serve, and whether the extensions people reach for are
     installed
  2. `before.txt` -- how many rows each of the three words matches, what the table
     costs, and the plan and the pages read for the rare word with no index
  3. `expression.txt` -- the plan and the pages read once an index on the expression
     exists, what the index costs, and the plan for the one argument spelling of the
     same conversion
  4. `column.txt` -- the refusal for a generated column built with the one argument
     form, what the table and the two indexes cost, one stored vector, the plan
     against the column, and the table dropped
hints:
  - 'The explain options that make a plan readable are analyze with timing and costs turned off.'
  - 'A buffers reading is one line of the plan, so take the first line that mentions a shared hit.'
  - 'An index on an expression is only used when the query repeats that expression exactly.'
  - 'A generated column has to be built from an immutable expression, which means naming the configuration.'
solution: |
  cd /home/learner/lab/text-index-build
  rm -f classes.txt before.txt expression.txt column.txt
  echo "the operator classes for a vector:" >> classes.txt
  psql -w -d learner -q -tA -F '|' -c "select am.amname, o.opcname, o.opcdefault from pg_opclass o join pg_am am on am.oid = o.opcmethod where o.opcintype = 'tsvector'::regtype order by am.amname, o.opcname" >> classes.txt
  echo "what the inverted class serves:" >> classes.txt
  psql -w -d learner -q -tA -F '|' -c "select amopstrategy, amopopr::regoperator from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'tsvector_ops' and opcmethod = (select oid from pg_am where amname = 'gin')) order by amopstrategy" >> classes.txt
  echo "what the tree class serves:" >> classes.txt
  psql -w -d learner -q -tA -F '|' -c "select amopstrategy, amopopr::regoperator from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'tsvector_ops' and opcmethod = (select oid from pg_am where amname = 'gist')) order by amopstrategy" >> classes.txt
  echo "the extensions people reach for:" >> classes.txt
  psql -w -d learner -q -tA -F '|' -c "select name, default_version, coalesce(installed_version, 'not installed') as installed from pg_available_extensions where name in ('btree_gin', 'btree_gist', 'rum', 'pg_trgm', 'unaccent') order by name" >> classes.txt
  echo "the three words:" >> before.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from ft_q1) as rows_loaded, (select count(*) from ft_q1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')) as pangolin, (select count(*) from ft_q1 where to_tsvector('english', body) @@ to_tsquery('english', 'alpha')) as alpha, (select count(*) from ft_q1 where to_tsvector('english', body) @@ to_tsquery('english', 'common')) as common" >> before.txt
  echo "the table:" >> before.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_q1') as table_bytes, pg_size_pretty(pg_relation_size('ft_q1')) as readable" >> before.txt
  echo "the plan with no index:" >> before.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:" >> before.txt
  echo "the pages it read:" >> before.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers) select id from ft_q1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep "shared hit" | head -1 >> before.txt
  psql -w -d learner -q -c "create index ft_qe1 on ft_q1 using gin (to_tsvector('english', body))"
  echo "the plan with the index:" >> expression.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:" >> expression.txt
  echo "the pages it read:" >> expression.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers) select id from ft_q1 where to_tsvector('english', body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep "shared hit" | head -1 >> expression.txt
  echo "what the index costs:" >> expression.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_q1') as table_bytes, pg_relation_size('ft_qe1') as index_bytes" >> expression.txt
  echo "the one argument spelling:" >> expression.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q1 where to_tsvector(body) @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:" >> expression.txt
  psql -w -d learner -q -c "alter table ft_q1 add column doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored"
  echo "the refusal for the one argument form:" >> column.txt
  psql -w -d learner -q -c "alter table ft_q1 add column bad tsvector generated always as (to_tsvector(body)) stored" >> column.txt 2>&1
  psql -w -d learner -q -c "create index ft_qg1 on ft_q1 using gin (doc)"
  psql -w -d learner -q -c "vacuum (analyze) ft_q1"
  echo "the table and the two indexes:" >> column.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_q1') as table_bytes, pg_relation_size('ft_qe1') as expression_index, pg_relation_size('ft_qg1') as column_index" >> column.txt
  echo "one stored vector:" >> column.txt
  psql -w -d learner -q -tA -c "select doc from ft_q1 where id = 1000" >> column.txt
  echo "the plan against the column:" >> column.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q1 where doc @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:" >> column.txt
  psql -w -d learner -q -c "drop table ft_q1"
  echo "nothing left:" >> column.txt
  psql -w -d learner -q -tA -c "select count(*) from pg_class where relname like 'ft_q1%' and relnamespace = 'public'::regnamespace" >> column.txt
checks:
  - name: "the two kinds of index"
    run: cd /home/learner/lab/text-index-build && test -s classes.txt && cat classes.txt
    expect: |
      the operator classes for a vector:
      btree|tsvector_ops|t
      gin|tsvector_ops|t
      gist|tsvector_ops|t
      what the inverted class serves:
      1|@@(tsvector,tsquery)
      2|@@@(tsvector,tsquery)
      what the tree class serves:
      1|@@(tsvector,tsquery)
      the extensions people reach for:
      btree_gin|1.3|not installed
      btree_gist|1.8|not installed
      pg_trgm|1.6|not installed
      unaccent|1.1|not installed
  - name: "the search with no index"
    run: cd /home/learner/lab/text-index-build && test -s before.txt && cat before.txt
    expect: |
      the three words:
      2000|2|500|2000
      the table:
      237568|232 kB
      the plan with no index:
                                         QUERY PLAN                                   
      --------------------------------------------------------------------------------
       Seq Scan on ft_q1 (actual rows=2.00 loops=1)
         Filter: (to_tsvector('english'::regconfig, body) @@ '''pangolin'''::tsquery)
         Rows Removed by Filter: 1998
      (5 rows)

      the pages it read:
         Buffers: shared hit=33
  - name: "an index on the expression"
    run: cd /home/learner/lab/text-index-build && test -s expression.txt && cat expression.txt
    expect: |
      the plan with the index:
                                              QUERY PLAN                                        
      ------------------------------------------------------------------------------------------
       Bitmap Heap Scan on ft_q1 (actual rows=2.00 loops=1)
         Recheck Cond: (to_tsvector('english'::regconfig, body) @@ '''pangolin'''::tsquery)
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on ft_qe1 (actual rows=2.00 loops=1)
               Index Cond: (to_tsvector('english'::regconfig, body) @@ '''pangolin'''::tsquery)
               Index Searches: 1
      (8 rows)

      the pages it read:
         Buffers: shared hit=5
      what the index costs:
      237568|147456
      the one argument spelling:
                              QUERY PLAN                        
      ----------------------------------------------------------
       Seq Scan on ft_q1 (actual rows=2.00 loops=1)
         Filter: (to_tsvector(body) @@ '''pangolin'''::tsquery)
         Rows Removed by Filter: 1998
      (5 rows)
  - name: "a column instead of an expression"
    run: cd /home/learner/lab/text-index-build && test -s column.txt && cat column.txt
    expect: |
      the refusal for the one argument form:
      ERROR:  generation expression is not immutable
      the table and the two indexes:
      524288|147456|155648
      one stored vector:
      '1000':2A,12 'alpha':14 'bodi':4 'common':6 'document':1A 'filler':7 'hold':5 'number':11 'one':16 'pangolin':17 'word':8
      the plan against the column:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Bitmap Heap Scan on ft_q1 (actual rows=2.00 loops=1)
         Recheck Cond: (doc @@ '''pangolin'''::tsquery)
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on ft_qg1 (actual rows=2.00 loops=1)
               Index Cond: (doc @@ '''pangolin'''::tsquery)
               Index Searches: 1
      (8 rows)

      nothing left:
      0
```

```task
id: p-ft-queries
title: "What the index serves, what it does not, and the pending list"
folder: /home/learner/lab/text-index-queries
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-index-queries
  cd /home/learner/lab/text-index-queries
  rm -f serves.txt refuses.txt gist.txt pending.txt
  psql -w -d learner -q -c "drop table if exists ft_q2" 2>/dev/null
  psql -w -d learner -q -c "create table ft_q2 (id int primary key, title text, body text)"
  psql -w -d learner -q -c "insert into ft_q2 (id, title, body) select g, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and ' || (array['alpha', 'beta', 'gamma', 'delta'])[1 + g % 4] || case when g % 1000 = 0 then ' and one pangolin' else '' end from generate_series(1, 2000) g"
  psql -w -d learner -q -c "alter table ft_q2 add column doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored"
  psql -w -d learner -q -c "create index ft_qg2 on ft_q2 using gin (doc)"
  psql -w -d learner -q -c "vacuum (analyze) ft_q2"
goal: |
  Two thousand documents are already in a table called ft_q2, with a generated
  column holding the title labelled A and the body labelled D and an inverted index
  on it. Find out which questions the index answers, which it does not, and what the
  upkeep costs.

  1. `serves.txt` -- the plan for a prefix and for a phrase, the phrase beside the
     two words on their own, the same word under two weights, and the plan whose
     recheck empties the result
  2. `refuses.txt` -- the plan for a negation, for the best five by rank and for
     five rows of a word a quarter of the table holds, and what the two indexes can
     return and order by
  3. `gist.txt` -- what each kind of index costs, one word through the tree index,
     the same prefix through each of the two kinds, and a tree index with a longer
     signature
  4. `pending.txt` -- the index before and after two thousand inserts, the pages the
     cleaner moved and the size after it, the size after a rebuild, then the same
     inserts with the pending list turned off, and the table dropped
hints:
  - 'An index scan that returns more rows than the query does is a lossy index being rechecked.'
  - 'To read a plan through one index while another exists, drop it inside a transaction and roll back.'
  - 'The signature length of a tree index is an operator class parameter rather than an index option.'
  - 'The pending list is the fastupdate option, and gin_clean_pending_list empties it by hand.'
solution: |
  cd /home/learner/lab/text-index-queries
  rm -f serves.txt refuses.txt gist.txt pending.txt
  echo "a prefix:" >> serves.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ to_tsquery('english', 'pangol:*')" 2>&1 | grep -v "Time:" >> serves.txt
  echo "a phrase:" >> serves.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ phraseto_tsquery('english', 'one pangolin')" 2>&1 | grep -v "Time:" >> serves.txt
  echo "the phrase against the two words:" >> serves.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from ft_q2 where doc @@ phraseto_tsquery('english', 'one pangolin')) as the_phrase, (select count(*) from ft_q2 where doc @@ to_tsquery('english', 'one & pangolin')) as the_two_words" >> serves.txt
  echo "the same word under two weights:" >> serves.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from ft_q2 where doc @@ to_tsquery('english', 'pangolin:D')) as in_the_body, (select count(*) from ft_q2 where doc @@ to_tsquery('english', 'pangolin:A')) as in_the_title" >> serves.txt
  echo "the weight the index cannot check:" >> serves.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ to_tsquery('english', 'pangolin:A')" 2>&1 | grep -v "Time:" >> serves.txt
  echo "a negation:" >> refuses.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ to_tsquery('english', '!(pangolin)')" 2>&1 | grep -v "Time:" >> refuses.txt
  echo "the best five by rank:" >> refuses.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ to_tsquery('english', 'common') order by ts_rank(doc, to_tsquery('english', 'common')) desc limit 5" 2>&1 | grep -v "Time:" >> refuses.txt
  echo "five rows of a quarter of the table:" >> refuses.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ to_tsquery('english', 'alpha') limit 5" 2>&1 | grep -v "Time:" >> refuses.txt
  echo "what the two indexes can return:" >> refuses.txt
  psql -w -d learner -q -tA -F '|' -c "select c.relname, pg_index_column_has_property(i.indexrelid, 1, 'returnable') as returnable, pg_index_column_has_property(i.indexrelid, 1, 'orderable') as orderable from pg_index i join pg_class c on c.oid = i.indexrelid where i.indrelid = 'ft_q2'::regclass order by c.relname" >> refuses.txt
  psql -w -d learner -q -c "create index ft_qx2 on ft_q2 using gist (doc)"
  echo "what each kind costs:" >> gist.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_qg2') as gin_bytes, pg_relation_size('ft_qx2') as gist_bytes" >> gist.txt
  echo "one word through the tree index:" >> gist.txt
  psql -w -d learner -q -c "begin" -c "drop index ft_qg2" -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ to_tsquery('english', 'pangolin')" -c "rollback" 2>&1 | grep -v "Time:" >> gist.txt
  echo "a prefix through the inverted index:" >> gist.txt
  psql -w -d learner -q -c "begin" -c "drop index ft_qx2" -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ to_tsquery('english', 'pangol:*')" -c "rollback" 2>&1 | grep -v "Time:" >> gist.txt
  echo "the same prefix through the tree index:" >> gist.txt
  psql -w -d learner -q -c "begin" -c "drop index ft_qg2" -c "explain (analyze, timing off, costs off, buffers off) select id from ft_q2 where doc @@ to_tsquery('english', 'pangol:*')" -c "rollback" 2>&1 | grep -v "Time:" >> gist.txt
  psql -w -d learner -q -c "create index ft_qx3 on ft_q2 using gist (doc tsvector_ops(siglen = 256))"
  echo "a longer signature:" >> gist.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_qx2') as default_signature, pg_relation_size('ft_qx3') as longer_signature" >> gist.txt
  psql -w -d learner -q -c "drop index ft_qx3"
  psql -w -d learner -q -c "drop index ft_qx2"
  echo "the index before the inserts:" >> pending.txt
  psql -w -d learner -q -tA -F '|' -c "select coalesce(array_to_string(reloptions, ','), 'no options') as options, pg_relation_size('ft_qg2') as bytes from pg_class where relname = 'ft_qg2'" >> pending.txt
  psql -w -d learner -q -c "insert into ft_q2 (id, title, body) select g, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and gamma' from generate_series(2001, 4000) g"
  echo "the index after them:" >> pending.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_qg2') as after_the_inserts" >> pending.txt
  echo "the pages the cleaner moved, and the size after it:" >> pending.txt
  psql -w -d learner -q -tA -F '|' -c "select gin_clean_pending_list('ft_qg2') as pages_moved, pg_relation_size('ft_qg2') as after_the_cleaner" >> pending.txt
  psql -w -d learner -q -c "delete from ft_q2 where id > 2000"
  psql -w -d learner -q -c "reindex index ft_qg2"
  echo "after a rebuild:" >> pending.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ft_qg2') as after_the_rebuild" >> pending.txt
  psql -w -d learner -q -c "alter index ft_qg2 set (fastupdate = off)"
  psql -w -d learner -q -c "insert into ft_q2 (id, title, body) select g, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and gamma' from generate_series(2001, 4000) g"
  echo "the same inserts with no pending list:" >> pending.txt
  psql -w -d learner -q -tA -F '|' -c "select coalesce(array_to_string(reloptions, ','), 'no options') as options, pg_relation_size('ft_qg2') as bytes, gin_clean_pending_list('ft_qg2') as pages_moved from pg_class where relname = 'ft_qg2'" >> pending.txt
  psql -w -d learner -q -c "drop table ft_q2"
  echo "nothing left:" >> pending.txt
  psql -w -d learner -q -tA -c "select count(*) from pg_class where relname like 'ft_q2%' and relnamespace = 'public'::regnamespace" >> pending.txt
checks:
  - name: "what the index serves"
    run: cd /home/learner/lab/text-index-queries && test -s serves.txt && cat serves.txt
    expect: |
      a prefix:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Bitmap Heap Scan on ft_q2 (actual rows=2.00 loops=1)
         Recheck Cond: (doc @@ '''pangol'':*'::tsquery)
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on ft_qg2 (actual rows=2.00 loops=1)
               Index Cond: (doc @@ '''pangol'':*'::tsquery)
               Index Searches: 1
      (8 rows)

      a phrase:
                                  QUERY PLAN                            
      ------------------------------------------------------------------
       Bitmap Heap Scan on ft_q2 (actual rows=2.00 loops=1)
         Recheck Cond: (doc @@ '''one'' <-> ''pangolin'''::tsquery)
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on ft_qg2 (actual rows=2.00 loops=1)
               Index Cond: (doc @@ '''one'' <-> ''pangolin'''::tsquery)
               Index Searches: 1
      (8 rows)

      the phrase against the two words:
      2|2
      the same word under two weights:
      2|0
      the weight the index cannot check:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Bitmap Heap Scan on ft_q2 (actual rows=0.00 loops=1)
         Recheck Cond: (doc @@ '''pangolin'':A'::tsquery)
         Rows Removed by Index Recheck: 2
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on ft_qg2 (actual rows=2.00 loops=1)
               Index Cond: (doc @@ '''pangolin'':A'::tsquery)
               Index Searches: 1
      (9 rows)
  - name: "what it does not serve"
    run: cd /home/learner/lab/text-index-queries && test -s refuses.txt && cat refuses.txt
    expect: |
      a negation:
                         QUERY PLAN                    
      -------------------------------------------------
       Seq Scan on ft_q2 (actual rows=1998.00 loops=1)
         Filter: (doc @@ '!''pangolin'''::tsquery)
         Rows Removed by Filter: 2
      (5 rows)

      the best five by rank:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Limit (actual rows=5.00 loops=1)
         ->  Sort (actual rows=5.00 loops=1)
               Sort Key: (ts_rank(doc, '''common'''::tsquery)) DESC
               Sort Method: top-N heapsort  Memory: 25kB
               ->  Seq Scan on ft_q2 (actual rows=2000.00 loops=1)
                     Filter: (doc @@ '''common'''::tsquery)
      (8 rows)

      five rows of a quarter of the table:
                           QUERY PLAN                     
      ----------------------------------------------------
       Limit (actual rows=5.00 loops=1)
         ->  Seq Scan on ft_q2 (actual rows=5.00 loops=1)
               Filter: (doc @@ '''alpha'''::tsquery)
               Rows Removed by Filter: 15
      (6 rows)

      what the two indexes can return:
      ft_q2_pkey|t|t
      ft_qg2|f|f
  - name: "gist beside gin"
    run: cd /home/learner/lab/text-index-queries && test -s gist.txt && cat gist.txt
    expect: |
      what each kind costs:
      155648|147456
      one word through the tree index:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Bitmap Heap Scan on ft_q2 (actual rows=2.00 loops=1)
         Recheck Cond: (doc @@ '''pangolin'''::tsquery)
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on ft_qx2 (actual rows=2.00 loops=1)
               Index Cond: (doc @@ '''pangolin'''::tsquery)
               Index Searches: 1
      (8 rows)

      a prefix through the inverted index:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Bitmap Heap Scan on ft_q2 (actual rows=2.00 loops=1)
         Recheck Cond: (doc @@ '''pangol'':*'::tsquery)
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on ft_qg2 (actual rows=2.00 loops=1)
               Index Cond: (doc @@ '''pangol'':*'::tsquery)
               Index Searches: 1
      (8 rows)

      the same prefix through the tree index:
                                 QUERY PLAN                            
      -----------------------------------------------------------------
       Bitmap Heap Scan on ft_q2 (actual rows=2.00 loops=1)
         Recheck Cond: (doc @@ '''pangol'':*'::tsquery)
         Rows Removed by Index Recheck: 1998
         Heap Blocks: exact=61
         ->  Bitmap Index Scan on ft_qx2 (actual rows=2000.00 loops=1)
               Index Cond: (doc @@ '''pangol'':*'::tsquery)
               Index Searches: 1
      (9 rows)

      a longer signature:
      147456|147456
  - name: "the pending list"
    run: cd /home/learner/lab/text-index-queries && test -s pending.txt && cat pending.txt
    expect: |
      the index before the inserts:
      no options|155648
      the index after them:
      540672
      the pages the cleaner moved, and the size after it:
      47|696320
      after a rebuild:
      155648
      the same inserts with no pending list:
      fastupdate=off|311296|0
      nothing left:
      0
```

```task
id: p-ft-engines
title: "The same index in MySQL and in SQLite"
folder: /home/learner/lab/text-index-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-index-engines
  cd /home/learner/lab/text-index-engines
  rm -f mysql.txt parsers.txt sqlite.txt upkeep.txt ftq.db
  mysql learner -e "drop table if exists ft_q3"
goal: |
  Load the same two thousand documents into the other two engines and find out
  where each of them keeps the index and what it costs to keep it current.

  1. `mysql.txt` -- the table and its two lengths, the refusal for a search with no
     index, the plan for the pattern that does work, the two lengths after the index
     exists, where the index really is, and the search with its plan
  2. `parsers.txt` -- a prefix and a substring of a word, the same substring under
     the other parser, the two indexes, what the pair costs, and nothing left behind
  3. `sqlite.txt` -- the base table and the file it lives in, the plan for the
     pattern, the file once an index table exists, the tables one declaration made,
     and the search with its plan
  4. `upkeep.txt` -- a row inserted with no trigger and one inserted with a trigger,
     the file after an optimize and after a vacuum, a table that stores no text,
     what it refuses, and the file removed
hints:
  - 'A full text search in MySQL needs an index whose columns are exactly the ones named in the match.'
  - 'The auxiliary tables of a full text index are in the innodb tables and tablespaces catalogues.'
  - 'An external content table in SQLite holds no text of its own, so it has to be rebuilt or kept by triggers.'
  - 'A contentless table gives back no column values at all, and it refuses a delete.'
solution: |
  cd /home/learner/lab/text-index-engines
  rm -f mysql.txt parsers.txt sqlite.txt upkeep.txt ftq.db
  mysql learner -e "create table ft_q3 (id int primary key, title varchar(100), body text) engine = innodb"
  mysql learner -e "set session cte_max_recursion_depth = 5000; insert into ft_q3 with recursive s(n) as (select 1 union all select n + 1 from s where n < 2000) select n, concat('document ', n), concat('this body holds common filler words and the number ', n, ' and ', elt(1 + n % 4, 'alpha', 'beta', 'gamma', 'delta'), if(n % 1000 = 0, ' and one pangolin', '')) from s"
  mysql learner -e "analyze table ft_q3" > /dev/null 2>&1
  echo "the table:" >> mysql.txt
  mysql learner -e "select count(*) as rows_loaded from ft_q3; select data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'ft_q3'" >> mysql.txt
  echo "the search with no index:" >> mysql.txt
  mysql learner -e "select id from ft_q3 where match (body) against ('pangolin')" >> mysql.txt 2>&1
  echo "the plan for the pattern that works:" >> mysql.txt
  mysql learner -e "explain select id from ft_q3 where body like '%pangolin%'" 2>&1 | cut -f5,6,7 >> mysql.txt
  mysql learner -e "alter table ft_q3 add fulltext ft_qb (body)"
  mysql learner -e "analyze table ft_q3" > /dev/null 2>&1
  echo "the two lengths after the index:" >> mysql.txt
  mysql learner -e "select data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'ft_q3'" >> mysql.txt
  echo "where the index really is:" >> mysql.txt
  mysql learner -e "select count(*) as auxiliary_tables, sum(name like '%_index_%') as index_tables from information_schema.innodb_tables where name like 'learner/fts_%'; select sum(file_size) as auxiliary_bytes from information_schema.innodb_tablespaces where name like 'learner/fts_%'" >> mysql.txt
  echo "the search and its plan:" >> mysql.txt
  mysql learner -e "select id from ft_q3 where match (body) against ('pangolin')" >> mysql.txt
  mysql learner -e "explain select id from ft_q3 where match (body) against ('pangolin')" 2>&1 | cut -f5,6,7 >> mysql.txt
  echo "a prefix and a substring:" >> parsers.txt
  mysql learner -e "select count(*) as prefix_matches from ft_q3 where match (body) against ('pangol*' in boolean mode); select count(*) as a_substring_of_a_word from ft_q3 where match (body) against ('ommon')" >> parsers.txt
  mysql learner -e "alter table ft_q3 add fulltext ft_qt (title) with parser ngram"
  echo "the same substring under the other parser:" >> parsers.txt
  mysql learner -e "select count(*) as ngram_matches from ft_q3 where match (title) against ('ocum' in boolean mode)" >> parsers.txt
  echo "the two indexes:" >> parsers.txt
  mysql learner -e "show index from ft_q3" 2>&1 | cut -f3,5,11 >> parsers.txt
  echo "what the pair costs:" >> parsers.txt
  mysql learner -e "select count(*) as auxiliary_tables from information_schema.innodb_tables where name like 'learner/fts_%'; select sum(file_size) as auxiliary_bytes from information_schema.innodb_tablespaces where name like 'learner/fts_%'" >> parsers.txt
  mysql learner -e "drop table ft_q3"
  echo "nothing left there:" >> parsers.txt
  mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'ft_q3%'; select count(*) as auxiliary_tables_left from information_schema.innodb_tables where name like 'learner/fts_%'" >> parsers.txt
  sqlite3 ftq.db "create table ft_q4(id integer primary key, title text, body text)"
  sqlite3 ftq.db "insert into ft_q4 with recursive s(n) as (select 1 union all select n + 1 from s where n < 2000) select n, 'document ' || n, 'this body holds common filler words and the number ' || n || ' and ' || (case n % 4 when 1 then 'alpha' when 2 then 'beta' when 3 then 'gamma' else 'delta' end) || (case when n % 1000 = 0 then ' and one pangolin' else '' end) from s"
  echo "the base table:" >> sqlite.txt
  sqlite3 ftq.db "select count(*) as rows_loaded from ft_q4" >> sqlite.txt
  wc -c < ftq.db >> sqlite.txt
  echo "the plan for the pattern:" >> sqlite.txt
  sqlite3 ftq.db "explain query plan select id from ft_q4 where body like '%pangolin%'" >> sqlite.txt
  sqlite3 ftq.db "create virtual table ft_q5 using fts5(title, body, content='ft_q4', content_rowid='id')"
  sqlite3 ftq.db "insert into ft_q5(ft_q5) values('rebuild')"
  echo "the file with the index in it:" >> sqlite.txt
  wc -c < ftq.db >> sqlite.txt
  echo "the tables the one declaration made:" >> sqlite.txt
  sqlite3 ftq.db "select name from sqlite_master where name like 'ft_q5%' order by name" >> sqlite.txt
  echo "the search and its plan:" >> sqlite.txt
  sqlite3 -table ftq.db "select rowid, title from ft_q5 where ft_q5 match 'pangolin'" >> sqlite.txt
  sqlite3 ftq.db "explain query plan select rowid from ft_q5 where ft_q5 match 'pangolin'" >> sqlite.txt
  sqlite3 ftq.db "insert into ft_q4 values (2001, 'document 2001', 'a body with one pangolin in it')"
  echo "a row inserted with no trigger:" >> upkeep.txt
  sqlite3 ftq.db "select count(*) as found_without_a_trigger from ft_q5 where ft_q5 match 'pangolin'" >> upkeep.txt
  sqlite3 ftq.db "create trigger ft_qai after insert on ft_q4 begin insert into ft_q5(rowid, title, body) values (new.id, new.title, new.body); end"
  sqlite3 ftq.db "insert into ft_q4 values (2002, 'document 2002', 'another body with one pangolin in it')"
  echo "and one inserted with a trigger:" >> upkeep.txt
  sqlite3 ftq.db "select count(*) as found_with_a_trigger from ft_q5 where ft_q5 match 'pangolin'" >> upkeep.txt
  sqlite3 ftq.db "insert into ft_q5(ft_q5) values('optimize')"
  echo "after the optimize, and after a vacuum:" >> upkeep.txt
  wc -c < ftq.db >> upkeep.txt
  sqlite3 ftq.db "vacuum"
  wc -c < ftq.db >> upkeep.txt
  sqlite3 ftq.db "create virtual table ft_q6 using fts5(title, body, content='')"
  sqlite3 ftq.db "insert into ft_q6(rowid, title, body) select id, title, body from ft_q4"
  echo "a table that stores no text:" >> upkeep.txt
  sqlite3 -table ftq.db "select rowid, coalesce(title, 'nothing stored') as title_column from ft_q6 where ft_q6 match 'pangolin'" >> upkeep.txt
  echo "what it refuses:" >> upkeep.txt
  sqlite3 ftq.db "delete from ft_q6 where rowid = 1000" >> upkeep.txt 2>&1
  rm -f ftq.db
  echo "the file:" >> upkeep.txt
  ls ftq.db 2>&1 | sed 's/.*: //' >> upkeep.txt
checks:
  - name: "the index in MySQL"
    run: cd /home/learner/lab/text-index-engines && test -s mysql.txt && cat mysql.txt
    expect: |
      the table:
      rows_loaded
      2000
      DATA_LENGTH	INDEX_LENGTH
      245760	0
      the search with no index:
      ERROR 1191 (HY000) at line 1: Can't find FULLTEXT index matching the column list
      the plan for the pattern that works:
      type	possible_keys	key
      ALL	NULL	NULL
      the two lengths after the index:
      DATA_LENGTH	INDEX_LENGTH
      262144	65536
      where the index really is:
      auxiliary_tables	index_tables
      11	6
      auxiliary_bytes
      1425408
      the search and its plan:
      id
      1000
      2000
      type	possible_keys	key
      fulltext	ft_qb	ft_qb
  - name: "the two parsers"
    run: cd /home/learner/lab/text-index-engines && test -s parsers.txt && cat parsers.txt
    expect: |
      a prefix and a substring:
      prefix_matches
      2
      a_substring_of_a_word
      0
      the same substring under the other parser:
      ngram_matches
      2000
      the two indexes:
      Key_name	Column_name	Index_type
      PRIMARY	id	BTREE
      ft_qb	body	FULLTEXT
      ft_qt	title	FULLTEXT
      what the pair costs:
      auxiliary_tables
      17
      auxiliary_bytes
      2195456
      nothing left there:
      tables_left
      0
      auxiliary_tables_left
      0
  - name: "the index in SQLite"
    run: cd /home/learner/lab/text-index-engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      the base table:
      2000
      184320
      the plan for the pattern:
      QUERY PLAN
      `--SCAN ft_q4
      the file with the index in it:
      360448
      the tables the one declaration made:
      ft_q5
      ft_q5_config
      ft_q5_data
      ft_q5_docsize
      ft_q5_idx
      the search and its plan:
      +-------+---------------+
      | rowid |     title     |
      +-------+---------------+
      | 1000  | document 1000 |
      | 2000  | document 2000 |
      +-------+---------------+
      QUERY PLAN
      `--SCAN ft_q5 VIRTUAL TABLE INDEX 0:M2
  - name: "keeping it current"
    run: cd /home/learner/lab/text-index-engines && test -s upkeep.txt && cat upkeep.txt
    expect: |
      a row inserted with no trigger:
      2
      and one inserted with a trigger:
      3
      after the optimize, and after a vacuum:
      495616
      360448
      a table that stores no text:
      +-------+----------------+
      | rowid |  title_column  |
      +-------+----------------+
      | 1000  | nothing stored |
      | 2000  | nothing stored |
      | 2001  | nothing stored |
      | 2002  | nothing stored |
      +-------+----------------+
      what it refuses:
      Error: stepping, cannot DELETE from contentless fts5 table: ft_q6
      the file:
      No such file or directory
```
