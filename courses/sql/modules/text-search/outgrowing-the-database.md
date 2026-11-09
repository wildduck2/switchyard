---
id: outgrowing-the-database
title: "Outgrowing the database"
summary: "What a dedicated search engine adds over a tsvector and a GIN index, measured against one, and what the second copy costs to keep in step."
minutes: 45
objectives:
  - "Name the four things the database does that no separate engine can"
  - "Measure the three things the rank and the index cannot do"
  - "Feed a search engine from a queue table and a trigger"
  - "Read a BM25 score and say where the number the rank lacks comes from"
  - "Put a number on the second copy, the stale window and the field you cannot add"
---

Five lessons have built a search inside the database. A generated column holds
the vector, a GIN index makes the search a bitmap scan over two index entries
instead of a sequential scan over the whole table, a configuration decides what
counts as the same word, a rank puts the best rows first, and trigram similarity
catches the misspellings. For a great many applications that is the end of the
subject, and the right answer to the question of which search engine to use is
that the database is the search engine.

This lesson is about the other case. It is the last lesson of the module and it
exists to answer one question honestly, which is when the thing you have built
is not enough, and what the alternative really costs. The alternative is a
dedicated search engine standing beside the database with its own copy of the
documents, and everything in this lesson is a measurement of either what that
buys or what it costs.

The lab is two thousand documents in one table with a stored vector and a GIN
index, which is the arrangement the lesson on indexing full text ended with, and
beside it a search engine fed from a queue table and a trigger. The engine here
is a SQLite full text index in a file, because that is the one engine that can
be stood up in a sandbox with no network and no service to run, and because its
scoring is the real BM25 the big engines use. Everything the lesson says about
feeding it, about what it returns and about what it costs applies to a server
process reached over a socket in exactly the same way. The only difference is
that a file cannot go down, which flatters it.

## What the database already does

Two thousand documents, a title and a body, a tag to filter on, and the stored
vector with the title weighted A and the body weighted D.

```console runnable
$ psql -w -d learner -q -c "create table og_t1 (id int primary key, tag int, title text, body text, doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored)"
```

```console runnable
$ psql -w -d learner -q -c "insert into og_t1 (id, tag, title, body) select g, g % 4, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and ' || (array['alpha', 'beta', 'gamma', 'delta'])[1 + g % 4] || case when g = 1000 then ' and one small pangolin' when g = 1999 then ' and one very small pangolin' else '' end from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -d learner -q -c "create index og_g1 on og_t1 using gin (doc)"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) og_t1"
```

The sizes are worth writing down, because the whole cost argument at the end of
the lesson is against this pair of numbers.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as documents, pg_relation_size('og_t1') as table_bytes, pg_relation_size('og_g1') as index_bytes from og_t1"
2000|499712|155648
```

Three words were planted on purpose so that every plan in the lesson is a plan
over a selectivity chosen rather than stumbled on. One word is in every
document, one is in a quarter of them, and one is in two.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from og_t1 where doc @@ to_tsquery('english', 'common')) as in_every_document, (select count(*) from og_t1 where doc @@ to_tsquery('english', 'alpha')) as in_a_quarter, (select count(*) from og_t1 where doc @@ to_tsquery('english', 'pangolin')) as in_two"
2000|500|2
```

The two documents that hold the rare word are not identical. They have different
tags and one of them has an extra word in it, and both of those facts are used
later.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select id, tag, body from og_t1 where doc @@ to_tsquery('english', 'pangolin') order by id"
1000|0|this body holds common filler words and the number 1000 and alpha and one small pangolin
1999|3|this body holds common filler words and the number 1999 and delta and one very small pangolin
```

The search is the operator in a where clause and the plan is the bitmap scan the
previous lessons measured.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from og_t1 where doc @@ to_tsquery('english', 'pangolin')" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on og_t1 (actual rows=2.00 loops=1)
   Recheck Cond: (doc @@ '''pangolin'''::tsquery)
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on og_g1 (actual rows=2.00 loops=1)
         Index Cond: (doc @@ '''pangolin'''::tsquery)
         Index Searches: 1
(8 rows)
```

Now the first of the four things the database does that a separate engine cannot.
A question about a word and a question about a column are one question. The
index narrows two rows and the filter removes one of them, in one plan, with no
second system in the sentence and nothing to join afterwards.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from og_t1 where doc @@ to_tsquery('english', 'pangolin') and tag = 0" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on og_t1 (actual rows=1.00 loops=1)
   Recheck Cond: (doc @@ '''pangolin'''::tsquery)
   Filter: (tag = 0)
   Rows Removed by Filter: 1
   Heap Blocks: exact=2
   ->  Bitmap Index Scan on og_g1 (actual rows=2.00 loops=1)
         Index Cond: (doc @@ '''pangolin'''::tsquery)
         Index Searches: 1
(10 rows)
```

The second. A count per group over the matching set is a group by. The planner
reads the whole table here rather than the index, which is correct, because the
word is in every row and there is nothing to narrow.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select tag, count(*) as n from og_t1 where doc @@ to_tsquery('english', 'common') group by tag order by tag"
0|500
1|500
2|500
3|500
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select tag, count(*) from og_t1 where doc @@ to_tsquery('english', 'common') group by tag" 2>&1 | grep -v "Time:"
                      QUERY PLAN                       
-------------------------------------------------------
 HashAggregate (actual rows=4.00 loops=1)
   Group Key: tag
   Batches: 1  Memory Usage: 32kB
   ->  Seq Scan on og_t1 (actual rows=2000.00 loops=1)
         Filter: (doc @@ '''common'''::tsquery)
(7 rows)
```

The third. The matching set joins to another table like any other set of rows.

```console runnable
$ psql -w -d learner -q -c "create table og_t2 (tag int primary key, label text)"
```

```console runnable
$ psql -w -d learner -q -c "insert into og_t2 values (0, 'first'), (1, 'second'), (2, 'third'), (3, 'fourth')"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select t2.label, count(*) as n from og_t1 t1 join og_t2 t2 on t2.tag = t1.tag where t1.doc @@ to_tsquery('english', 'common') group by t2.label order by t2.label"
first|500
fourth|500
second|500
third|500
```

The fourth, and the one that is hardest to replace. A search inside a
transaction sees that transaction's own uncommitted rows. The insert below is
rolled back, and while it is in flight the search finds three documents rather
than two. No engine outside the database can do this, because the row it would
have to find does not exist anywhere outside the database yet. The module on
[[transactions]] is where that visibility rule comes from.

```console runnable
$ psql -w -d learner -q -c "begin" -c "insert into og_t1 (id, tag, title, body) values (3001, 1, 'document 3001', 'another pangolin arrives')" -c "select count(*) as inside_the_transaction from og_t1 where doc @@ to_tsquery('english', 'pangolin')" -c "rollback"
 inside_the_transaction 
------------------------
                      3
(1 row)
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as after_the_rollback from og_t1 where doc @@ to_tsquery('english', 'pangolin')"
2
```

## What it does not do

Those four are real and they are the reason most applications should stop here.
This section is the other side, and it is three measurements rather than three
opinions.

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) og_t1"
```

The first is the one that matters most. The rank knows nothing about how rare a
word is in the corpus. Below are the number of distinct ranks for a word in all
two thousand documents and for a word in two of them.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(distinct round(ts_rank(doc, to_tsquery('english', 'common'))::numeric, 8)) from og_t1 where doc @@ to_tsquery('english', 'common')) as ranks_for_the_common_word, (select count(distinct round(ts_rank(doc, to_tsquery('english', 'pangolin'))::numeric, 8)) from og_t1 where doc @@ to_tsquery('english', 'pangolin')) as ranks_for_the_rare_word"
1|1
```

One distinct rank each. That is not the interesting part. The interesting part is
that the two numbers are the same number.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select distinct round(ts_rank(doc, to_tsquery('english', 'common'))::numeric, 8) as the_common_word from og_t1 where doc @@ to_tsquery('english', 'common')"
0.06079270
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select distinct round(ts_rank(doc, to_tsquery('english', 'pangolin'))::numeric, 8) as the_rare_word from og_t1 where doc @@ to_tsquery('english', 'pangolin')"
0.06079270
```

The word that two documents in two thousand hold scores exactly what the word
every document holds scores, because both appear once, in the body, in a
document of about the same length, and that is all the rank function is given to
work with. There is no inverse document frequency anywhere in the server. A
search box ranked this way puts a document that happens to be long at the bottom
and has no idea that one of the words the user typed was the informative one.

The second is matching. A misspelling finds nothing, a prefix works, and the
other end of a word is not expressible in the query language at all, so the only
way to ask for it is a pattern with a wildcard in front.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from og_t1 where doc @@ to_tsquery('english', 'pangolim')) as a_misspelling, (select count(*) from og_t1 where doc @@ to_tsquery('english', 'pangol:*')) as a_prefix, (select count(*) from og_t1 where body like '%olin') as a_suffix_by_pattern"
0|2|2
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from og_t1 where body like '%olin'" 2>&1 | grep -v "Time:"
                  QUERY PLAN                  
----------------------------------------------
 Seq Scan on og_t1 (actual rows=2.00 loops=1)
   Filter: (body ~~ '%olin'::text)
   Rows Removed by Filter: 1998
(5 rows)
```

Trigram similarity from the previous lesson fixes the first of those and the
third, at the cost of a second index of its own.

The third is proximity. The distance operator in a tsquery is an exact distance
between two positions rather than a window, so a query for two words two apart
does not find the pair three apart, and a window has to be spelled out as an or
of every distance in it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from og_t1 where doc @@ to_tsquery('english', 'one <2> pangolin')) as at_two, (select count(*) from og_t1 where doc @@ to_tsquery('english', 'one <3> pangolin')) as at_three, (select count(*) from og_t1 where doc @@ to_tsquery('english', 'one <1> pangolin | one <2> pangolin | one <3> pangolin')) as within_three"
1|1|2
```

And underneath all of it, the index itself. GIN cannot be scanned on its own,
cannot return a value and cannot produce an order.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_index_has_property('og_g1'::regclass, 'index_scan') as a_plain_index_scan, pg_index_has_property('og_g1'::regclass, 'bitmap_scan') as a_bitmap_scan, pg_index_column_has_property('og_g1'::regclass, 1, 'returnable') as can_return_the_value, pg_index_column_has_property('og_g1'::regclass, 1, 'orderable') as can_order"
f|t|f|f
```

Which is why the best five by rank is a sort over a sequential scan. The index
has no idea what the rank is, so the rank is computed for every matching row and
then the best five are kept. For a word a quarter of the table holds that is
fine. For a word every row holds it is two thousand rank computations to return
five rows, and it does not get better with more rows, it gets worse.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from og_t1 where doc @@ to_tsquery('english', 'common') order by ts_rank(doc, to_tsquery('english', 'common')) desc limit 5" 2>&1 | grep -v "Time:"
                          QUERY PLAN                          
--------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Sort (actual rows=5.00 loops=1)
         Sort Key: (ts_rank(doc, '''common'''::tsquery)) DESC
         Sort Method: top-N heapsort  Memory: 25kB
         ->  Seq Scan on og_t1 (actual rows=2000.00 loops=1)
               Filter: (doc @@ '''common'''::tsquery)
(8 rows)
```

One configuration per index, too. A query written against a different
configuration is a different expression, and the index for the first one cannot
help it.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from og_t1 where to_tsvector('simple', title || ' ' || body) @@ to_tsquery('simple', 'pangolin')" 2>&1 | grep -v "Time:"
                                               QUERY PLAN                                                
---------------------------------------------------------------------------------------------------------
 Seq Scan on og_t1 (actual rows=2.00 loops=1)
   Filter: (to_tsvector('simple'::regconfig, ((title || ' '::text) || body)) @@ '''pangolin'''::tsquery)
   Rows Removed by Filter: 1998
(5 rows)
```

That is the list. No corpus statistics in the rank, no fuzzy or suffix matching
without another index, an exact proximity rather than a window, no ordering
inside the index, and one configuration per index. Nothing on that list is a bug.
They are the consequences of a general purpose index in a general purpose
database, and a dedicated engine exists because it is allowed to be none of
those things.

## Standing one beside it

An engine is a second store of the same documents in a form built for searching
them. Here it is one file with one virtual table in it, declared with the
document id unindexed, which means the engine keeps the column but does not
index it, and the text indexed.

```console runnable
$ sqlite3 og.db "create virtual table og_x1 using fts5(id unindexed, text)"
```

Loading it is a select out of one engine piped into an import in the other. This
is the whole of the initial load, and it is worth noticing that nothing about it
is clever. The engine has no idea where the rows came from.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select id, title || ' ' || body from og_t1 order by id" | sqlite3 og.db -cmd ".mode list" -cmd ".separator |" ".import /dev/stdin og_x1"
```

```console runnable
$ sqlite3 og.db "select count(*) as documents from og_x1"
2000
```

```console runnable
$ ls -l og.db | awk '{print "the file is " $5 " bytes"}'
the file is 372736 bytes
```

One declaration made six tables. One is the virtual table the queries go
through, and the five beginning with the same name are its shadow tables, which
hold the index, the stored copy of the text, the document sizes the scoring needs
and the configuration.

```console runnable
$ sqlite3 og.db ".tables"
og_x1          og_x1_content  og_x1_docsize
og_x1_config   og_x1_data     og_x1_idx    
```

The search uses the match operator with the table name on the left, and it finds
the same two documents the database found.

```console runnable
$ sqlite3 og.db -table "select id from og_x1 where og_x1 match 'pangolin' order by id"
+------+
|  id  |
+------+
| 1000 |
| 1999 |
+------+
```

And the engine holds the text itself, because the column was declared unindexed
rather than left out. Note the quotes around the number. Every column of a full
text table is text, so the id that came in as an integer compares as a string and
a query written with a bare number silently matches nothing.

```console runnable
$ sqlite3 og.db "select text from og_x1 where id = '1000'"
document 1000 this body holds common filler words and the number 1000 and alpha and one small pangolin
```

## What the engine gives back

Now the four things that were missing, in the same order.

First, the score. This is BM25, and the sign convention is that a more negative
number is a better match. The two documents that hold the rare word score close
to six, and they score differently from each other because one of them is a word
longer than the other.

```console runnable
$ sqlite3 og.db -table "select id, printf('%.6f', bm25(og_x1)) as score from og_x1 where og_x1 match 'pangolin' order by id"
+------+-----------+
|  id  |   score   |
+------+-----------+
| 1000 | -5.985293 |
| 1999 | -5.832719 |
+------+-----------+
```

The word every document holds scores a millionth.

```console runnable
$ sqlite3 og.db -table "select id, printf('%.6f', bm25(og_x1)) as score from og_x1 where og_x1 match 'common' order by id limit 2"
+----+-----------+
| id |   score   |
+----+-----------+
| 1  | -0.000001 |
| 10 | -0.000001 |
+----+-----------+
```

```console runnable
$ sqlite3 og.db "select printf('%.6f', bm25(og_x1)) from og_x1 where og_x1 match 'common'" | sort -u | wc -l
1
```

That pair of readings is the whole difference between a rank and a score. A word
in every document carries no information, so BM25 gives it a score of nearly
nothing, and a word in two documents out of two thousand is worth six. The
database gave both of them the same number. That factor of six million is the
inverse document frequency the server does not have.

The engine can also order by it in one statement, which the GIN index could not.

```console runnable
$ sqlite3 og.db -table "select id from og_x1 where og_x1 match 'pangolin' order by bm25(og_x1) limit 1"
+------+
|  id  |
+------+
| 1000 |
+------+
```

Second, proximity as a window rather than a distance. The near operator takes a
number of tokens and matches any pair inside it, so a window of two finds both
documents and a window of one finds only the pair that is actually adjacent to
within one word. A quoted run of words is an exact phrase.

```console runnable
$ sqlite3 og.db "select (select count(*) from og_x1 where og_x1 match 'NEAR(one pangolin, 1)') as a_window_of_one, (select count(*) from og_x1 where og_x1 match 'NEAR(one pangolin, 2)') as a_window_of_two, (select count(*) from og_x1 where og_x1 match '\"one small pangolin\"') as a_phrase"
1|2|1
```

Third, the matching that the query language could not express. The suffix is not
free here either, and asking for one is an error rather than an empty result.

```console runnable
$ sqlite3 og.db "select count(*) as a_suffix from og_x1 where og_x1 match '*olin'" 2>&1
Error: stepping, unknown special query: olin
```

What makes it possible is the tokenizer. A second virtual table over the same
text, declared with the trigram tokenizer, indexes every run of three characters
rather than every word.

```console runnable
$ sqlite3 og.db "create virtual table og_x2 using fts5(id unindexed, text, tokenize = 'trigram')"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select id, title || ' ' || body from og_t1 order by id" | sqlite3 og.db -cmd ".mode list" -cmd ".separator |" ".import /dev/stdin og_x2"
```

```console runnable
$ sqlite3 og.db "select (select count(*) from og_x2 where text like '%olin%') as a_suffix, (select count(*) from og_x2 where text like '%ngoli%') as both_ends"
2|2
```

And a pattern with a wildcard at both ends uses that index. The plan says the
virtual table was handed the pattern, with an L1 on the end meaning it was given
a like constraint, and the same plan against the word based table has nothing
after the colon because it was not.

```console runnable
$ sqlite3 og.db "explain query plan select id from og_x2 where text like '%ngoli%'"
QUERY PLAN
`--SCAN og_x2 VIRTUAL TABLE INDEX 0:L1
```

```console runnable
$ sqlite3 og.db "explain query plan select id from og_x1 where text like '%ngoli%'"
QUERY PLAN
`--SCAN og_x1 VIRTUAL TABLE INDEX 0:
```

This is the only arrangement in any of the three engines where a pattern with a
wildcard in front of it is answered by an index. It is also the first cost in the
lesson. The trigram copy of two thousand short documents very nearly quadrupled
the file.

```console runnable
$ ls -l og.db | awk '{print "with both indexes the file is " $5 " bytes"}'
with both indexes the file is 1302528 bytes
```

```console runnable
$ sqlite3 og.db "drop table og_x2"
```

```console runnable
$ sqlite3 og.db "vacuum"
```

```console runnable
$ ls -l og.db | awk '{print "with one index the file is " $5 " bytes"}'
with one index the file is 372736 bytes
```

Fourth, and not measured here because it needs a cluster rather than a file, is
the thing the big engines are really bought for, which is that the index can be
split across machines and searched in parallel. A single Postgres table cannot
be, and the module on [[large-tables]] is about how far partitioning gets you
instead.

## Keeping it in step

Everything above assumed the engine holds the current documents. Nothing makes
that true. The database does not know the engine exists, so the application has
to carry every change across, and the shape that works is a queue table written
by a trigger and drained by something outside.

The queue is an ordinary table with a sequence on it.

```console runnable
$ psql -w -d learner -q -c "create table og_q1 (seq bigserial primary key, id int, op text)"
```

The trigger function writes one row per changed row and nothing else. It does
not talk to the engine, which is the point. A trigger that reached outside the
database would be inside the transaction, and the module on [[triggers]] has the
rest of the argument for keeping them this small.

```console runnable
$ psql -w -d learner -q -c "create function og_feed() returns trigger language plpgsql as 'begin insert into og_q1 (id, op) values (coalesce(new.id, old.id), lower(tg_op)); return coalesce(new, old); end'"
```

```console runnable
$ psql -w -d learner -q -c "create trigger og_tr1 after insert or update or delete on og_t1 for each row execute function og_feed()"
```

An insert, and the queue row that came with it.

```console runnable
$ psql -w -d learner -q -c "insert into og_t1 (id, tag, title, body) values (2001, 1, 'document 2001', 'this body holds common filler words and the number 2001 and beta')"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select seq, id, op from og_q1 order by seq"
1|2001|insert
```

The queue row is written by the transaction that changed the data, so it is
subject to the same rules. Inside the transaction below there are two rows in the
queue. The transaction is rolled back, and the queue row goes with it.

```console runnable
$ psql -w -d learner -q -c "begin" -c "insert into og_t1 (id, tag, title, body) values (2002, 2, 'document 2002', 'this body holds common filler words and the number 2002 and gamma')" -c "select count(*) as queued_inside_the_transaction from og_q1" -c "rollback"
 queued_inside_the_transaction 
-------------------------------
                             2
(1 row)
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as queued_after_the_rollback, max(seq) as highest_seq from og_q1"
1|1
```

That is the whole reason to use a table rather than a message sent from the
application. A rolled-back change leaves nothing to be drained, with no
reconciliation needed and nothing to compensate. What it does leave is a hole in
the sequence, because a sequence hands out numbers outside the transaction and
does not give them back.

```console runnable
$ psql -w -d learner -q -c "insert into og_t1 (id, tag, title, body) values (2003, 3, 'document 2003', 'this body holds common filler words and the number 2003 and delta')"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select seq, id, op from og_q1 order by seq"
1|2001|insert
3|2003|insert
```

The hole matters for the drain. A reader that remembers the highest number it has
seen and asks for everything above it is correct here. A reader that expects
consecutive numbers, or that waits for the missing one, waits forever.

Fifty more documents, so there is something to drain.

```console runnable
$ psql -w -d learner -q -c "insert into og_t1 (id, tag, title, body) select g, g % 4, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and alpha' from generate_series(2004, 2053) g"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as queued, max(seq) as highest_seq from og_q1"
52|53
```

And here is the stale window, written as two numbers. The database has the new
documents and the engine does not.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as in_the_database from og_t1 where doc @@ to_tsquery('english', 'common')"
2052
```

```console runnable
$ sqlite3 og.db "select count(*) as in_the_engine from og_x1 where og_x1 match 'common'"
2000
```

The drain reads the queue up to a fixed point and applies each row to the engine.
Taking the watermark first and then reading up to it, rather than reading to the
end, is what makes it safe to delete the rows afterwards. Anything that arrives
while the loop is running has a higher number and is still there next time.

```console runnable
$ S1=$(psql -w -d learner -q -tA -c "select coalesce(max(seq), 0) from og_q1")
```

```console runnable
$ echo "the watermark is $S1"
the watermark is 53
```

The loop itself deletes the document from the engine by id and puts it back
unless the operation was a delete, which handles all three cases without needing
to know which one it was.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select q.seq, q.id, q.op, coalesce(t.title || ' ' || t.body, '') from og_q1 q left join og_t1 t on t.id = q.id where q.seq <= $S1 order by q.seq" | while IFS='|' read -r A B C D; do sqlite3 og.db "delete from og_x1 where id = '$B'"; [ "$C" = delete ] || sqlite3 og.db "insert into og_x1 (id, text) values ('$B', '$D')"; done
```

```console runnable
$ psql -w -d learner -q -c "delete from og_q1 where seq <= $S1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as queued from og_q1"
0
```

```console runnable
$ sqlite3 og.db "select (select count(*) from og_x1 where og_x1 match 'common') as matching, (select count(*) from og_x1) as documents"
2052|2052
```

## What it costs

The drain above ran in the same second as the inserts because it was typed next.
In a real system it runs on a timer, and the gap is the first real cost. Here is
a delete that has not been drained yet.

```console runnable
$ psql -w -d learner -q -c "delete from og_t1 where id = 2053"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from og_t1 where id = 2053) as in_the_database, (select count(*) from og_q1) as queued"
0|1
```

```console runnable
$ sqlite3 og.db "select count(*) as still_in_the_engine from og_x1 where id = '2053'"
1
```

The row is gone from the database, the queue holds the one row that says so, and
until that row is drained a search of the engine returns a document that does not
exist. Every search result from a separate engine has to be read back from the
database before it is shown, which means the result set is a list of ids and the
documents come from a second query, and the engine is not allowed to be the
source of any field the user sees.

It goes the other way too. The engine will hold whatever is put into it, and
nothing checks that the database agrees.

```console runnable
$ sqlite3 og.db "insert into og_x1 (id, text) values ('9999', 'a document the database never had')"
```

```console runnable
$ sqlite3 og.db "select count(*) as in_the_engine from og_x1 where og_x1 match 'never'"
1
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as in_the_database from og_t1 where id = 9999"
0
```

Two systems with no constraint between them drift, and the only thing that
detects it is a reconciliation job that compares them. That job is the part
nobody writes.

The second cost is the shape of the engine's copy. The database table has five
columns and the index has two, because the engine is a search index with the
text attached, not a table.

```console runnable
$ sqlite3 og.db "alter table og_x1 add column tag" 2>&1
Error: in prepare, virtual tables may not be altered
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as columns_in_the_table from information_schema.columns where table_name = 'og_t1'"
5
```

```console runnable
$ sqlite3 og.db "select count(*) as columns_in_the_index from pragma_table_info('og_x1')"
2
```

Adding a field to filter on is refused outright. A full text table cannot be
altered, so the field that was not thought of has to be added by creating a new
virtual table with the extra column and loading every document into it again.
In a file that is a minute. In a cluster holding a hundred million documents it
is a project.

The third cost is the result set itself. The engine returns ids, and the ids have
to come back as a list in the next query. For the word every document holds that
list is this many bytes before anything is sent anywhere.

```console runnable
$ psql -w -d learner -q -tA -c "select sum(length(id::text) + 1) as bytes_of_ids from og_t1 where doc @@ to_tsquery('english', 'common')"
9148
```

Nine kilobytes of ids to ask for two thousand documents the database already has
in a single bitmap scan. This is why a search over a common word is paged in the
engine and the page is small, and why a facet count like the one in the first
section is either a second engine feature or a query the engine cannot answer.

And the fourth cost, the one on the invoice.

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) og_t1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('og_t1') as table_bytes, pg_relation_size('og_g1') as index_bytes, pg_relation_size('og_t1') + pg_relation_size('og_g1') as together"
516096|172032|688128
```

```console runnable
$ ls -l og.db | awk '{print "the engine file is " $5 " bytes"}'
the engine file is 516096 bytes
```

The table and its index are six hundred and eighty eight kilobytes. The engine
file holding the same two thousand and fifty two documents is five hundred and
sixteen, which is three quarters as much again, and that is with the trigram
index dropped. This is for two thousand short documents on one machine. A
dedicated engine in production is also a process to run, a version to upgrade, a
backup that is not the database backup and a restore that has to be ordered after
it, and a monitoring dashboard with its own idea of healthy. The module on
[[monitoring]] covers the half of that which the database already does for you.

## The same question in MySQL

MySQL is the useful middle of this argument, because the thing Postgres lacks is
the thing MySQL has. Its full text index scores with rarity in it.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "create table og_m1 (id int primary key, title varchar(80), body text, tag int, fulltext key og_f1 (title, body))"
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "set session cte_max_recursion_depth = 5000; insert into og_m1 (id, title, body, tag) with recursive s(n) as (select 1 union all select n + 1 from s where n < 2000) select n, concat('document ', n), concat('this body holds common filler words and the number ', n, ' and ', elt(1 + n % 4, 'alpha', 'beta', 'gamma', 'delta'), if(n = 1000, ' and one small pangolin', if(n = 1999, ' and one very small pangolin', ''))), n % 4 from s"
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "analyze table og_m1" > /dev/null
```

First the thing it does not have, which is any stemming at all. The singular
finds the two documents and the plural finds nothing.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -t -e "select (select count(*) from og_m1 where match(title, body) against ('pangolin')) as the_singular, (select count(*) from og_m1 where match(title, body) against ('pangolins')) as the_plural"
+--------------+------------+
| the_singular | the_plural |
+--------------+------------+
|            2 |          0 |
+--------------+------------+
```

Now the score. The relevance value itself moves with the index statistics and is
not worth printing, so what is printed is how many of the matching rows score
above one.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -t -e "select count(*) as matches, sum(s > 1) as above_one, count(distinct s) as distinct_scores from (select match(title, body) against ('common') as s from og_m1 where match(title, body) against ('common')) x"
+---------+-----------+-----------------+
| matches | above_one | distinct_scores |
+---------+-----------+-----------------+
|    2000 |         0 |               1 |
+---------+-----------+-----------------+
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -t -e "select count(*) as matches, sum(s > 1) as above_one, count(distinct s) as distinct_scores from (select match(title, body) against ('pangolin') as s from og_m1 where match(title, body) against ('pangolin')) x"
+---------+-----------+-----------------+
| matches | above_one | distinct_scores |
+---------+-----------+-----------------+
|       2 |         2 |               1 |
+---------+-----------+-----------------+
```

A word in all two thousand rows scores below one for every row. A word in two of
them scores above one for both. That is inverse document frequency, in the
database, with no second system, and it is the single reason to prefer MySQL's
full text search to Postgres for a plain relevance ranking.

What it costs is the thing the lesson on configurations measured. The choices are
server variables rather than per index objects, and the two that matter most
cannot be set at all without a restart.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -t -e "select count(*) as a_two_letter_word from og_m1 where match(title, body) against ('of')"
+-------------------+
| a_two_letter_word |
+-------------------+
|                 0 |
+-------------------+
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -t -e "show global variables like 'innodb_ft_min_token_size'"
+--------------------------+-------+
| Variable_name            | Value |
+--------------------------+-------+
| innodb_ft_min_token_size | 3     |
+--------------------------+-------+
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "set session innodb_ft_min_token_size = 2" 2>&1
ERROR 1238 (HY000) at line 1: Variable 'innodb_ft_min_token_size' is a read only variable
```

A two letter word is not in the index, the minimum is three, the variable is read
only, and changing it means restarting the server and rebuilding every full text
index in the instance. Compare that with naming a configuration in a function
call. The module on [[other-engines]] has the rest of the differences.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -t -e "select count(*) as index_columns from information_schema.statistics where table_schema = 'learner' and table_name = 'og_m1' and index_type = 'FULLTEXT'"
+---------------+
| index_columns |
+---------------+
|             2 |
+---------------+
```

```console runnable
$ mysql learner -e "drop table og_m1"
```

## Clearing up

Everything in both engines, and the file.

```console runnable
$ psql -w -d learner -q -c "drop trigger og_tr1 on og_t1"
```

```console runnable
$ psql -w -d learner -q -c "drop function og_feed()"
```

```console runnable
$ psql -w -d learner -q -c "drop table og_q1"
```

```console runnable
$ psql -w -d learner -q -c "drop table og_t2"
```

```console runnable
$ psql -w -d learner -q -c "drop table og_t1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as tables_left from pg_tables where schemaname = 'public' and tablename like 'og%'"
0
```

```console runnable
$ mysql learner -t -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'og%'"
+-------------+
| tables_left |
+-------------+
|           0 |
+-------------+
```

```console runnable
$ rm -f og.db
```

```console runnable
$ ls og.db 2>&1 | sed 's/.*: //'
No such file or directory
```

## What to remember

A search inside the database sees the transaction's own uncommitted rows, filters
and groups and joins in one statement, and needs nothing kept in step. Those four
are what you give up first, and they are worth more than most of what you gain.

The server has no inverse document frequency. A word in two documents out of two
thousand and a word in all two thousand got the same rank from ts_rank, because
the function is given a vector and a query and not a corpus. BM25 scored them a
millionth and nearly six.

GIN cannot be scanned on its own, cannot return a value and cannot order, which
is why a best five by rank is a sort over a sequential scan and why it gets worse
as the table grows rather than better.

A tsquery distance is an exact distance between positions, not a window, so a
window has to be written out as an or of every distance in it. The engine's near
operator takes the window as a number.

A suffix is not expressible in either engine's query language. What makes it
possible in the engine is the trigram tokenizer, which is a second index of
every three character run and very nearly quadrupled the file.

Feed the engine from a queue table written by a trigger, not from the
application. The queue row is written by the transaction that changed the data,
so a rolled-back change leaves nothing to drain. Sequences leave holes, so the
drain has to read above a watermark rather than expect consecutive numbers.

Take the watermark before reading the queue and delete only up to it. Rows that
arrive during the drain have higher numbers and are still there next time.

Between a change and the next drain the engine returns documents that do not
exist and misses documents that do. Treat every result as a list of ids and read
the documents from the database, and never show a field the engine stored.

Nothing constrains the two stores to agree. A document inserted straight into the
engine stayed there with no error, and the only thing that would have found it is
a reconciliation job.

A full text table cannot be altered. The field you did not think of means
building a new index and loading every document again.

Put the second copy on the invoice. Two thousand short documents cost six hundred
and eighty eight kilobytes of table and index, and five hundred and sixteen more
in the engine, before the process, the upgrade, the backup and the dashboard.

MySQL's score has rarity in it and Postgres's rank does not, and MySQL has no
stemming and no per index configuration. Neither of those is a small thing, which
is the shape of the whole subject.
```quiz
id: og-q1
question: Which of these is the one thing in the lesson that no search engine standing outside the database can do, no matter how it is fed?
options:
  - text: Return rows that the current transaction has inserted but not yet committed
    correct: true
    explain: The lesson inserts a third matching document inside a transaction, searches, and gets three rows back, then rolls back and gets two. The row the engine would have to return does not exist anywhere outside the database at that moment, and the queue row that will tell the engine about it is itself uncommitted. Filtering, grouping and joining are all things an engine can be made to do; reading an uncommitted row is not.
  - text: Count the matching documents per group in one statement
    why: The lesson does this with a group by, but faceting is a feature most dedicated engines have, and a count per group is one of the things they are good at.
  - text: Join the matching set to another table
    why: An engine cannot join, but the application can read the ids back and do the join in the database, which is what the lesson says every result set has to do anyway.
  - text: Filter the matching set by a column that is not part of the text
    why: The lesson shows this as one plan in the database, but an engine can hold the field and filter on it. The cost is that the field has to be in the index before the documents are loaded.
```
```quiz
id: og-q2
question: In the lab, ts_rank gives a word held by two documents out of two thousand exactly the same score as a word held by all two thousand. Why?
options:
  - text: The function is given one vector and one query, so it has no way to know how many other documents hold the word
    correct: true
    explain: A rank in Postgres is computed per row from the positions and weights in that row's vector and the lexemes in the query. The corpus is not an argument and there is no statistic the function could read, so the number cannot contain an inverse document frequency. Both words appear once, in the body, in documents of about the same length, which is all the function is looking at, so both get 0.06079270.
  - text: Both words are stemmed to the same lexeme, so the two queries are the same query
    why: The two words are different lexemes entirely. The lesson counts two matching documents for one and two thousand for the other in the same reading.
  - text: The default normalization flag divides by the document length, which cancels the difference out
    why: The default flag applies no normalization at all, and no divisor would turn two different frequencies into the same number. The lesson's two documents have the same frequency to begin with.
  - text: The statistics for the column are stale, so the planner's estimate of how rare the word is was wrong
    why: Planner statistics decide which plan to use. The rank is computed from the vector itself and is not affected by them, and the lesson vacuums and analyzes before the reading anyway.
```
```quiz
id: og-q3
question: The best five documents by rank over a word every row holds is a sort over a sequential scan, and it stays that shape however large the table gets. Which property of the index is the reason?
options:
  - text: The index cannot produce an order, so the rank has to be computed for every matching row before the best five can be chosen
    correct: true
    explain: The lesson reads four properties of the GIN index and all of them say no except bitmap scan. Because the index cannot order, there is no way to walk it in rank order and stop after five, so the plan computes ts_rank for every row the filter keeps and then runs a top-N heapsort. Two thousand matching rows means two thousand rank computations to return five.
  - text: The index cannot return a value, so the vector has to be fetched from the heap
    why: This is true and it is why every plan over the index is a bitmap heap scan, but fetching the vector is not what makes the plan a sort. An index that could order would still fetch, and would still stop after five rows.
  - text: The rank function is only stable, so it cannot be used in an order by with an index
    why: ts_rank is immutable. The volatility rule in this module applies to the one argument form of to_tsvector, which is a different problem in a different place.
  - text: The planner has no statistics for the expression in the order by
    why: Expression statistics would change the estimate, not the shape. There is no access method in the server that can return tsvector rows in ts_rank order, whatever the planner believes.
```
```quiz
id: og-q4
question: A tsquery written with a distance of two does not match a document where the two words are three apart, and the lesson has to write an or of three queries to ask the question. What does the engine's near operator do differently?
options:
  - text: It takes the window as a number and matches any pair inside it, so one query covers every distance up to the number
    correct: true
    explain: The lesson reads a window of one and a window of two over the same two documents and gets one row and then two. The tsquery distance operator is an exact distance between two positions, so each distance is a separate question, and a window is the or of all of them. A query box that offers proximity at all needs the second shape.
  - text: It ignores the order of the two words, which the tsquery distance operator insists on
    why: The near operator does ignore order, but that is not what the lesson measures and not why the or was needed. An or of distances in a tsquery still fails on a pair three apart.
  - text: It compares stems rather than positions, so the distance is approximate
    why: Both sides work on tokens and positions. The default tokenizer in the engine does not even stem, which an earlier lesson in this module measured.
  - text: It uses the trigram tokenizer, which indexes runs of characters rather than words
    why: The near readings are against the word based table. The trigram table is a separate index built later in the lesson for patterns with a wildcard at both ends.
```
```quiz
id: og-q5
question: Why does the lesson feed the engine from a table written by a trigger rather than from a message the application sends after it commits?
options:
  - text: The queue row is written by the same transaction as the change, so a rolled-back change leaves nothing to drain
    correct: true
    explain: The lesson inserts a document inside a transaction, sees two rows in the queue, rolls back, and sees one. There is nothing to undo in the engine and nothing to reconcile, because the instruction to update it never became visible. A message sent from the application either goes out before the commit, and may describe a change that never happened, or after it, and may be lost between the two.
  - text: A trigger is faster than a message, so the queue never falls behind
    why: The trigger adds work to every write. The lesson's point is correctness, and the engine still falls behind by however long the drain interval is.
  - text: The trigger can call out to the engine directly, which removes the queue entirely
    why: The lesson is explicit that the trigger does not talk to the engine and that this is the point. A call outside the database from inside a transaction cannot be rolled back.
  - text: The queue table enforces that the engine and the database agree
    why: Nothing enforces that. The lesson inserts a document straight into the engine that the database never had, with no error, and says a reconciliation job is the only thing that would find it.
```
```quiz
id: og-q6
question: After the rolled-back insert, the queue holds two rows numbered one and three. What does that tell you about how the drain has to read it?
options:
  - text: It has to read everything above the number it last saw, because the sequence leaves holes and the missing number will never arrive
    correct: true
    explain: A sequence hands out numbers outside the transaction and does not give them back, so a rolled-back change consumes a number and leaves no row. The lesson's reading shows seq one and seq three with nothing in between. A reader that waits for two waits forever, and a reader that counts rows to decide whether it has caught up is wrong every time a transaction rolls back.
  - text: It has to sort the rows, because the sequence does not hand out numbers in order
    why: The numbers are handed out in increasing order and the lesson reads them ordered. The hole is a missing number, not an out of order one.
  - text: It has to use the id column rather than the sequence, because the sequence is unreliable
    why: The id column says which document changed and repeats as a document changes again. The sequence is exactly what orders the changes, holes and all.
  - text: It has to lock the queue table while it reads, so that no hole can appear
    why: The hole is already there before the drain starts, and locking the table would block every write to the documents for the length of the drain.
```
```quiz
id: og-q7
question: Between a delete in the database and the next drain, the lesson shows the engine still returning the deleted document. What does that force on anything built over the engine?
options:
  - text: A result is a list of ids, and the documents have to be read back from the database before anything is shown
    correct: true
    explain: The engine returned a row for a document the database no longer had, and in the other direction it held a document the database never had at all. Both mean the engine is a candidate generator, not a source of truth. Read the ids back, let rows that have gone fall out of the result, and never show a field that was stored in the engine, because it is as old as the last drain.
  - text: The drain has to run inside the same transaction as the delete
    why: That is the thing a queue is there to avoid. A drain inside the transaction makes every write wait for the engine and makes the engine's failures into the database's failures.
  - text: The engine needs a delete trigger of its own
    why: The delete is already queued. The lesson's reading is of the window before the queue is drained, which exists however the drain is driven.
  - text: The ids in the engine have to be strings, since a bare number matched nothing
    why: That is a real detail of the engine's typing from an earlier reading, but it is about writing the query correctly, not about the staleness window.
```
```quiz
id: og-q8
question: The lesson tries to add a tag column to the engine's index and is refused. What does that mean in practice?
options:
  - text: A field you want to filter on has to be in the index before the documents are loaded, and adding one later means building a new index and loading everything again
    correct: true
    explain: A full text table cannot be altered, so there is no way to widen it in place. In the lab that is one import of two thousand rows. On a large corpus it is a second index built beside the first, a backfill, and a cutover, which is the cost the lesson asks you to put next to the database, where adding a column and an index is two statements.
  - text: The engine cannot filter on anything but text, so filtering always has to happen in the database
    why: Engines do filter on stored fields. The refusal is about changing the shape of an existing index, not about whether the field could have been there.
  - text: The column has to be declared unindexed, which the lesson's id column already is
    why: The refusal names altering a virtual table and says nothing about the kind of column. Neither spelling is accepted.
  - text: The index has to be vacuumed before its shape can change
    why: The lesson does vacuum the file, to give back the space the dropped trigram index was using. It has no effect on what can be altered.
```
```quiz
id: og-q9
question: What does the MySQL section add to the argument of the lesson?
options:
  - text: Its relevance score has rarity in it, which is the thing Postgres lacks, and it has no stemming and no per index configuration, which is what that costs
    correct: true
    explain: A word in all two thousand rows scores below one for every row and a word in two of them scores above one for both, so the score carries an inverse document frequency with no second system anywhere. In exchange, the singular finds nothing for the plural, the minimum token length is a read only server variable, and changing it means a restart and a rebuild of every full text index in the instance.
  - text: It shows that both engines are missing the same things, so a dedicated engine is the only answer
    why: The section measures the opposite. The thing Postgres lacks is present in MySQL, which is why MySQL is the useful middle of the argument.
  - text: It shows that MySQL has the richer query language of the two
    why: It has fewer query shapes, not more. There is no stemming, no weight in a query and no configuration object at all.
  - text: It shows that the minimum token length can be set per session when a rebuild is not wanted
    why: The lesson sets it for a session and the server answers that the variable is read only. Only the stop word table can be changed without a restart.
```

```task
id: p-og-limits
title: "What the database does, and what it does not"
folder: /home/learner/lab/engine-limits
timeout: 300
setup: |
  mkdir -p /home/learner/lab/engine-limits
  cd /home/learner/lab/engine-limits
  rm -f inside.txt ranks.txt missing.txt index.txt
  psql -w -d learner -q -c "drop table if exists oy_t1" 2>/dev/null
  psql -w -d learner -q -c "create table oy_t1 (id int primary key, tag int, title text, body text, doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored)"
  psql -w -d learner -q -c "insert into oy_t1 (id, tag, title, body) select g, g % 4, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and ' || (array['alpha', 'beta', 'gamma', 'delta'])[1 + g % 4] || case when g = 1000 then ' and one small pangolin' when g = 1999 then ' and one very small pangolin' else '' end from generate_series(1, 2000) g"
  psql -w -d learner -q -c "create index oy_g1 on oy_t1 using gin (doc)"
  psql -w -d learner -q -c "vacuum (analyze) oy_t1"
goal: |
  Two thousand documents are already in a table called oy_t1 with a stored vector
  and a GIN index on it. One word is in every document, one is in a quarter of them and
  one is in two. Measure the four things a separate engine could not do, then the three
  it would do better.

  1. `inside.txt` -- how many documents hold each of the three words, the plan for a
     word and a column in one question, a count per group over the matching set, and
     the count the search gives inside a transaction that is rolled back and after it
  2. `ranks.txt` -- how many distinct ranks the common word and the rare word each
     have over their matching sets, and the rank itself for each of them
  3. `missing.txt` -- a misspelling, a prefix and the other end of the word, the plan
     for asking by pattern, and the counts for two words at a distance of two, at
     three, and anywhere within three
  4. `index.txt` -- what the index can and cannot do, the plan for the best five by
     rank, and nothing left behind
hints:
  - 'A rank over a matching set has one value per row, so count the distinct ones.'
  - 'The other end of a word has to be asked for with a pattern rather than a tsquery.'
  - 'A distance in a tsquery is exact, so a window is an or of every distance in it.'
  - 'Four properties of an index are readable with the two property functions.'
solution: |
  cd /home/learner/lab/engine-limits
  rm -f inside.txt ranks.txt missing.txt index.txt
  echo "how many documents hold each of three words:" >> inside.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from oy_t1 where doc @@ to_tsquery('english', 'common')) as in_every_document, (select count(*) from oy_t1 where doc @@ to_tsquery('english', 'alpha')) as in_a_quarter, (select count(*) from oy_t1 where doc @@ to_tsquery('english', 'pangolin')) as in_two" >> inside.txt
  echo "a word and a column in one plan:" >> inside.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from oy_t1 where doc @@ to_tsquery('english', 'pangolin') and tag = 0" 2>&1 | grep -v "Time:" >> inside.txt
  echo "a count per group over the matching set:" >> inside.txt
  psql -w -d learner -q -tA -F '|' -c "select tag, count(*) as n from oy_t1 where doc @@ to_tsquery('english', 'common') group by tag order by tag" >> inside.txt
  echo "the search inside its own transaction:" >> inside.txt
  psql -w -d learner -q -tA -c "begin" -c "insert into oy_t1 (id, tag, title, body) values (3001, 1, 'document 3001', 'another pangolin arrives')" -c "select count(*) as inside_the_transaction from oy_t1 where doc @@ to_tsquery('english', 'pangolin')" -c "rollback" >> inside.txt
  echo "and after the rollback:" >> inside.txt
  psql -w -d learner -q -tA -c "select count(*) as after_the_rollback from oy_t1 where doc @@ to_tsquery('english', 'pangolin')" >> inside.txt
  echo "how many distinct ranks each word has:" >> ranks.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(distinct round(ts_rank(doc, to_tsquery('english', 'common'))::numeric, 8)) from oy_t1 where doc @@ to_tsquery('english', 'common')) as ranks_for_the_common_word, (select count(distinct round(ts_rank(doc, to_tsquery('english', 'pangolin'))::numeric, 8)) from oy_t1 where doc @@ to_tsquery('english', 'pangolin')) as ranks_for_the_rare_word" >> ranks.txt
  echo "the rank of the word every document holds:" >> ranks.txt
  psql -w -d learner -q -tA -c "select distinct round(ts_rank(doc, to_tsquery('english', 'common'))::numeric, 8) as the_common_word from oy_t1 where doc @@ to_tsquery('english', 'common')" >> ranks.txt
  echo "the rank of the word two documents hold:" >> ranks.txt
  psql -w -d learner -q -tA -c "select distinct round(ts_rank(doc, to_tsquery('english', 'pangolin'))::numeric, 8) as the_rare_word from oy_t1 where doc @@ to_tsquery('english', 'pangolin')" >> ranks.txt
  echo "a misspelling, a prefix, and the other end of the word:" >> missing.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from oy_t1 where doc @@ to_tsquery('english', 'pangolim')) as a_misspelling, (select count(*) from oy_t1 where doc @@ to_tsquery('english', 'pangol:*')) as a_prefix, (select count(*) from oy_t1 where body like '%olin') as a_suffix_by_pattern" >> missing.txt
  echo "what the pattern costs:" >> missing.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from oy_t1 where body like '%olin'" 2>&1 | grep -v "Time:" >> missing.txt
  echo "two words at two, at three, and within three:" >> missing.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from oy_t1 where doc @@ to_tsquery('english', 'one <2> pangolin')) as at_two, (select count(*) from oy_t1 where doc @@ to_tsquery('english', 'one <3> pangolin')) as at_three, (select count(*) from oy_t1 where doc @@ to_tsquery('english', 'one <1> pangolin | one <2> pangolin | one <3> pangolin')) as within_three" >> missing.txt
  echo "what the index can and cannot do:" >> index.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_index_has_property('oy_g1'::regclass, 'index_scan') as a_plain_index_scan, pg_index_has_property('oy_g1'::regclass, 'bitmap_scan') as a_bitmap_scan, pg_index_column_has_property('oy_g1'::regclass, 1, 'returnable') as can_return_the_value, pg_index_column_has_property('oy_g1'::regclass, 1, 'orderable') as can_order" >> index.txt
  echo "the best five by rank:" >> index.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from oy_t1 where doc @@ to_tsquery('english', 'common') order by ts_rank(doc, to_tsquery('english', 'common')) desc limit 5" 2>&1 | grep -v "Time:" >> index.txt
  psql -w -d learner -q -c "drop table oy_t1"
  echo "nothing left:" >> index.txt
  psql -w -d learner -q -tA -c "select count(*) as tables_left from pg_tables where schemaname = 'public' and tablename like 'oy%'" >> index.txt
checks:
  - name: "what only the database can do"
    run: cd /home/learner/lab/engine-limits && test -s inside.txt && cat inside.txt
    expect: |
      how many documents hold each of three words:
      2000|500|2
      a word and a column in one plan:
                               QUERY PLAN                          
      -------------------------------------------------------------
       Bitmap Heap Scan on oy_t1 (actual rows=1.00 loops=1)
         Recheck Cond: (doc @@ '''pangolin'''::tsquery)
         Filter: (tag = 0)
         Rows Removed by Filter: 1
         Heap Blocks: exact=2
         ->  Bitmap Index Scan on oy_g1 (actual rows=2.00 loops=1)
               Index Cond: (doc @@ '''pangolin'''::tsquery)
               Index Searches: 1
      (10 rows)

      a count per group over the matching set:
      0|500
      1|500
      2|500
      3|500
      the search inside its own transaction:
      3
      and after the rollback:
      2
  - name: "the two ranks"
    run: cd /home/learner/lab/engine-limits && test -s ranks.txt && cat ranks.txt
    expect: |
      how many distinct ranks each word has:
      1|1
      the rank of the word every document holds:
      0.06079270
      the rank of the word two documents hold:
      0.06079270
  - name: "what the query language cannot ask"
    run: cd /home/learner/lab/engine-limits && test -s missing.txt && cat missing.txt
    expect: |
      a misspelling, a prefix, and the other end of the word:
      0|2|2
      what the pattern costs:
                        QUERY PLAN                  
      ----------------------------------------------
       Seq Scan on oy_t1 (actual rows=2.00 loops=1)
         Filter: (body ~~ '%olin'::text)
         Rows Removed by Filter: 1998
      (5 rows)

      two words at two, at three, and within three:
      1|1|2
  - name: "what the index cannot do"
    run: cd /home/learner/lab/engine-limits && test -s index.txt && cat index.txt
    expect: |
      what the index can and cannot do:
      f|t|f|f
      the best five by rank:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Limit (actual rows=5.00 loops=1)
         ->  Sort (actual rows=5.00 loops=1)
               Sort Key: (ts_rank(doc, '''common'''::tsquery)) DESC
               Sort Method: top-N heapsort  Memory: 25kB
               ->  Seq Scan on oy_t1 (actual rows=2000.00 loops=1)
                     Filter: (doc @@ '''common'''::tsquery)
      (8 rows)

      nothing left:
      0
```

```task
id: p-og-beside
title: "Standing a search engine beside the database"
folder: /home/learner/lab/engine-beside
timeout: 300
setup: |
  mkdir -p /home/learner/lab/engine-beside
  cd /home/learner/lab/engine-beside
  rm -f load.txt scores.txt window.txt trigram.txt oz.db
  psql -w -d learner -q -c "drop table if exists oz_t1" 2>/dev/null
  psql -w -d learner -q -c "create table oz_t1 (id int primary key, tag int, title text, body text, doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored)"
  psql -w -d learner -q -c "insert into oz_t1 (id, tag, title, body) select g, g % 4, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and ' || (array['alpha', 'beta', 'gamma', 'delta'])[1 + g % 4] || case when g = 1000 then ' and one small pangolin' when g = 1999 then ' and one very small pangolin' else '' end from generate_series(1, 2000) g"
  psql -w -d learner -q -c "create index oz_g1 on oz_t1 using gin (doc)"
  psql -w -d learner -q -c "vacuum (analyze) oz_t1"
goal: |
  The same two thousand documents are in a table called oz_t1 with its vector and
  its index. Load them into a full text index of their own in a file called oz.db, and
  find out what the engine answers that the database could not.

  1. `load.txt` -- how many documents the engine holds, what the one declaration made,
     and whether the engine file is smaller or larger than the table and its index
     together
  2. `scores.txt` -- the score for each of the two documents holding the rare word, the
     score for the word every document holds, how many distinct scores that word has,
     and the best match for the rare word on its own
  3. `window.txt` -- the counts for a window of one, a window of two and an exact
     phrase, what asking for the other end of a word does, and the stored copy of one
     document
  4. `trigram.txt` -- the counts for a pattern with a wildcard at each end, the plan for
     it through a trigram index and through the word index, what the second index did
     to the size of the file, and nothing left behind
hints:
  - 'A full text table is declared with the id column unindexed and the text indexed.'
  - 'Loading it is a select out of one engine piped into an import in the other.'
  - 'Every column of a full text table is text, so an id compares as a string.'
  - 'The tokenizer is named in the declaration and cannot be changed afterwards.'
solution: |
  cd /home/learner/lab/engine-beside
  rm -f load.txt scores.txt window.txt trigram.txt oz.db
  sqlite3 oz.db "create virtual table oz_x1 using fts5(id unindexed, text)"
  psql -w -d learner -q -tA -F '|' -c "select id, title || ' ' || body from oz_t1 order by id" | sqlite3 oz.db -cmd ".mode list" -cmd ".separator |" ".import /dev/stdin oz_x1"
  echo "how many documents the engine holds:" >> load.txt
  sqlite3 oz.db "select count(*) as documents from oz_x1" >> load.txt
  echo "what one declaration made:" >> load.txt
  sqlite3 oz.db ".tables" >> load.txt
  P1=$(psql -w -d learner -q -tA -c "select pg_relation_size('oz_t1') + pg_relation_size('oz_g1')")
  E1=$(stat -c %s oz.db)
  echo "the engine file against the table and its index:" >> load.txt
  [ $E1 -lt $P1 ] && echo "the engine file is smaller" >> load.txt || echo "the engine file is larger" >> load.txt
  echo "the two documents and their scores:" >> scores.txt
  sqlite3 oz.db -table "select id, printf('%.6f', bm25(oz_x1)) as score from oz_x1 where oz_x1 match 'pangolin' order by id" >> scores.txt
  echo "the word every document holds:" >> scores.txt
  sqlite3 oz.db -table "select id, printf('%.6f', bm25(oz_x1)) as score from oz_x1 where oz_x1 match 'common' order by id limit 2" >> scores.txt
  echo "how many distinct scores that word has:" >> scores.txt
  sqlite3 oz.db "select printf('%.6f', bm25(oz_x1)) from oz_x1 where oz_x1 match 'common'" | sort -u | wc -l >> scores.txt
  echo "the best match first:" >> scores.txt
  sqlite3 oz.db -table "select id from oz_x1 where oz_x1 match 'pangolin' order by bm25(oz_x1) limit 1" >> scores.txt
  echo "a window of one, a window of two, and a phrase:" >> window.txt
  sqlite3 oz.db "select (select count(*) from oz_x1 where oz_x1 match 'NEAR(one pangolin, 1)') as a_window_of_one, (select count(*) from oz_x1 where oz_x1 match 'NEAR(one pangolin, 2)') as a_window_of_two, (select count(*) from oz_x1 where oz_x1 match '\"one small pangolin\"') as a_phrase" >> window.txt
  echo "the other end of a word:" >> window.txt
  sqlite3 oz.db "select count(*) as a_suffix from oz_x1 where oz_x1 match '*olin'" >> window.txt 2>&1
  echo "the stored copy of one document:" >> window.txt
  sqlite3 oz.db "select text from oz_x1 where id = '1000'" >> window.txt
  B1=$(stat -c %s oz.db)
  sqlite3 oz.db "create virtual table oz_x2 using fts5(id unindexed, text, tokenize = 'trigram')"
  psql -w -d learner -q -tA -F '|' -c "select id, title || ' ' || body from oz_t1 order by id" | sqlite3 oz.db -cmd ".mode list" -cmd ".separator |" ".import /dev/stdin oz_x2"
  echo "a pattern with a wildcard at each end:" >> trigram.txt
  sqlite3 oz.db "select (select count(*) from oz_x2 where text like '%olin%') as a_suffix, (select count(*) from oz_x2 where text like '%ngoli%') as both_ends" >> trigram.txt
  echo "the plan through the trigram index:" >> trigram.txt
  sqlite3 oz.db "explain query plan select id from oz_x2 where text like '%ngoli%'" >> trigram.txt
  echo "the plan through the word index:" >> trigram.txt
  sqlite3 oz.db "explain query plan select id from oz_x1 where text like '%ngoli%'" >> trigram.txt
  A1=$(stat -c %s oz.db)
  echo "what the second index did to the file:" >> trigram.txt
  [ $A1 -gt $((B1 * 2)) ] && echo "more than twice as large" >> trigram.txt || echo "less than twice as large" >> trigram.txt
  psql -w -d learner -q -c "drop table oz_t1"
  rm -f oz.db
  echo "nothing left:" >> trigram.txt
  psql -w -d learner -q -tA -c "select count(*) as tables_left from pg_tables where schemaname = 'public' and tablename like 'oz%'" >> trigram.txt
  ls oz.db 2>&1 | sed 's/.*: //' >> trigram.txt
checks:
  - name: "the load"
    run: cd /home/learner/lab/engine-beside && test -s load.txt && cat load.txt
    expect: |
      how many documents the engine holds:
      2000
      what one declaration made:
      oz_x1          oz_x1_content  oz_x1_docsize
      oz_x1_config   oz_x1_data     oz_x1_idx    
      the engine file against the table and its index:
      the engine file is smaller
  - name: "the score the rank did not have"
    run: cd /home/learner/lab/engine-beside && test -s scores.txt && cat scores.txt
    expect: |
      the two documents and their scores:
      +------+-----------+
      |  id  |   score   |
      +------+-----------+
      | 1000 | -5.985293 |
      | 1999 | -5.832719 |
      +------+-----------+
      the word every document holds:
      +----+-----------+
      | id |   score   |
      +----+-----------+
      | 1  | -0.000001 |
      | 10 | -0.000001 |
      +----+-----------+
      how many distinct scores that word has:
      1
      the best match first:
      +------+
      |  id  |
      +------+
      | 1000 |
      +------+
  - name: "a window rather than a distance"
    run: cd /home/learner/lab/engine-beside && test -s window.txt && cat window.txt
    expect: |
      a window of one, a window of two, and a phrase:
      1|2|1
      the other end of a word:
      Error: stepping, unknown special query: olin
      the stored copy of one document:
      document 1000 this body holds common filler words and the number 1000 and alpha and one small pangolin
  - name: "the trigram tokenizer"
    run: cd /home/learner/lab/engine-beside && test -s trigram.txt && cat trigram.txt
    expect: |
      a pattern with a wildcard at each end:
      2|2
      the plan through the trigram index:
      QUERY PLAN
      `--SCAN oz_x2 VIRTUAL TABLE INDEX 0:L1
      the plan through the word index:
      QUERY PLAN
      `--SCAN oz_x1 VIRTUAL TABLE INDEX 0:
      what the second index did to the file:
      more than twice as large
      nothing left:
      0
      No such file or directory
```

```task
id: p-og-feed
title: "Feeding it, and what the second copy costs"
folder: /home/learner/lab/engine-feed
timeout: 300
setup: |
  mkdir -p /home/learner/lab/engine-feed
  cd /home/learner/lab/engine-feed
  rm -f queue.txt drain.txt stale.txt cost.txt ox.db
  psql -w -d learner -q -c "drop table if exists ox_t1" 2>/dev/null
  psql -w -d learner -q -c "drop function if exists ox_feed()" 2>/dev/null
  psql -w -d learner -q -c "drop table if exists ox_q1" 2>/dev/null
  psql -w -d learner -q -c "create table ox_t1 (id int primary key, tag int, title text, body text, doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored)"
  psql -w -d learner -q -c "insert into ox_t1 (id, tag, title, body) select g, g % 4, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and alpha' from generate_series(1, 2000) g"
  psql -w -d learner -q -c "create index ox_g1 on ox_t1 using gin (doc)"
  psql -w -d learner -q -c "vacuum (analyze) ox_t1"
  sqlite3 ox.db "create virtual table ox_x1 using fts5(id unindexed, text)"
  psql -w -d learner -q -tA -F '|' -c "select id, title || ' ' || body from ox_t1 order by id" | sqlite3 ox.db -cmd ".mode list" -cmd ".separator |" ".import /dev/stdin ox_x1"
goal: |
  Two thousand documents are in a table called ox_t1, and a full text index of the
  same documents is already loaded in a file called ox.db. Nothing keeps the two in
  step. Build the feed, drain it, and then measure what having two stores costs.

  1. `queue.txt` -- the queue row that came with one insert, how many rows are queued
     inside a transaction that is rolled back, the count and the highest number after
     it, and the queue after the next insert
  2. `drain.txt` -- how deep the queue is after fifty more documents, what each of the
     two systems says before the drain, the watermark the drain took, and what both
     say after it
  3. `stale.txt` -- a document deleted from the database with the row still waiting in
     the queue and the engine still holding it, a document put into the engine that the
     database never had, and what happens when a field to filter on is added
  4. `cost.txt` -- how many columns each side has, the bytes of ids one search over the
     common word would hand back, whether the second copy is smaller than the first,
     and nothing left behind
hints:
  - 'The trigger writes one row per changed row and does not talk to the engine.'
  - 'A sequence does not give back the number a rolled-back transaction used.'
  - 'Take the highest number first, then read up to it, then delete up to it.'
  - 'One delete and one insert per queue row handles all three operations.'
solution: |
  cd /home/learner/lab/engine-feed
  rm -f queue.txt drain.txt stale.txt cost.txt
  psql -w -d learner -q -c "create table ox_q1 (seq bigserial primary key, id int, op text)"
  psql -w -d learner -q -c "create function ox_feed() returns trigger language plpgsql as 'begin insert into ox_q1 (id, op) values (coalesce(new.id, old.id), lower(tg_op)); return coalesce(new, old); end'"
  psql -w -d learner -q -c "create trigger ox_tr1 after insert or update or delete on ox_t1 for each row execute function ox_feed()"
  psql -w -d learner -q -c "insert into ox_t1 (id, tag, title, body) values (2001, 1, 'document 2001', 'this body holds common filler words and the number 2001 and beta')"
  echo "the queue row that came with one insert:" >> queue.txt
  psql -w -d learner -q -tA -F '|' -c "select seq, id, op from ox_q1 order by seq" >> queue.txt
  echo "queued inside a transaction that is rolled back:" >> queue.txt
  psql -w -d learner -q -tA -c "begin" -c "insert into ox_t1 (id, tag, title, body) values (2002, 2, 'document 2002', 'this body holds common filler words and the number 2002 and gamma')" -c "select count(*) as queued_inside_the_transaction from ox_q1" -c "rollback" >> queue.txt
  echo "and after it:" >> queue.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as queued, max(seq) as highest_seq from ox_q1" >> queue.txt
  psql -w -d learner -q -c "insert into ox_t1 (id, tag, title, body) values (2003, 3, 'document 2003', 'this body holds common filler words and the number 2003 and delta')"
  echo "the queue after the next insert:" >> queue.txt
  psql -w -d learner -q -tA -F '|' -c "select seq, id, op from ox_q1 order by seq" >> queue.txt
  psql -w -d learner -q -c "insert into ox_t1 (id, tag, title, body) select g, g % 4, 'document ' || g, 'this body holds common filler words and the number ' || g || ' and alpha' from generate_series(2004, 2053) g"
  echo "how deep the queue is:" >> drain.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as queued, max(seq) as highest_seq from ox_q1" >> drain.txt
  echo "the two systems before the drain:" >> drain.txt
  psql -w -d learner -q -tA -c "select count(*) as in_the_database from ox_t1 where doc @@ to_tsquery('english', 'common')" >> drain.txt
  sqlite3 ox.db "select count(*) as in_the_engine from ox_x1 where ox_x1 match 'common'" >> drain.txt
  S1=$(psql -w -d learner -q -tA -c "select coalesce(max(seq), 0) from ox_q1")
  echo "the watermark is $S1" >> drain.txt
  psql -w -d learner -q -tA -F '|' -c "select q.seq, q.id, q.op, coalesce(t.title || ' ' || t.body, '') from ox_q1 q left join ox_t1 t on t.id = q.id where q.seq <= $S1 order by q.seq" | while IFS='|' read -r A B C D; do sqlite3 ox.db "delete from ox_x1 where id = '$B'"; [ "$C" = delete ] || sqlite3 ox.db "insert into ox_x1 (id, text) values ('$B', '$D')"; done
  psql -w -d learner -q -c "delete from ox_q1 where seq <= $S1"
  echo "the two systems after it:" >> drain.txt
  psql -w -d learner -q -tA -c "select count(*) as queued from ox_q1" >> drain.txt
  sqlite3 ox.db "select (select count(*) from ox_x1 where ox_x1 match 'common') as matching, (select count(*) from ox_x1) as documents" >> drain.txt
  psql -w -d learner -q -c "delete from ox_t1 where id = 2053"
  echo "a deleted document, and what is waiting to say so:" >> stale.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from ox_t1 where id = 2053) as in_the_database, (select count(*) from ox_q1) as queued" >> stale.txt
  sqlite3 ox.db "select count(*) as still_in_the_engine from ox_x1 where id = '2053'" >> stale.txt
  sqlite3 ox.db "insert into ox_x1 (id, text) values ('9999', 'a document the database never had')"
  echo "a document the other way round:" >> stale.txt
  sqlite3 ox.db "select count(*) as in_the_engine from ox_x1 where ox_x1 match 'never'" >> stale.txt
  psql -w -d learner -q -tA -c "select count(*) as in_the_database from ox_t1 where id = 9999" >> stale.txt
  echo "adding a field to filter on:" >> stale.txt
  sqlite3 ox.db "alter table ox_x1 add column tag" >> stale.txt 2>&1
  echo "the columns each side has:" >> cost.txt
  psql -w -d learner -q -tA -c "select count(*) as columns_in_the_table from information_schema.columns where table_name = 'ox_t1'" >> cost.txt
  sqlite3 ox.db "select count(*) as columns_in_the_index from pragma_table_info('ox_x1')" >> cost.txt
  echo "the bytes of ids one search would hand back:" >> cost.txt
  psql -w -d learner -q -tA -c "select sum(length(id::text) + 1) as bytes_of_ids from ox_t1 where doc @@ to_tsquery('english', 'common')" >> cost.txt
  psql -w -d learner -q -c "vacuum (analyze) ox_t1"
  P1=$(psql -w -d learner -q -tA -c "select pg_relation_size('ox_t1') + pg_relation_size('ox_g1')")
  E1=$(stat -c %s ox.db)
  echo "the second copy against the first:" >> cost.txt
  [ $E1 -lt $P1 ] && echo "the engine file is smaller" >> cost.txt || echo "the engine file is larger" >> cost.txt
  psql -w -d learner -q -c "drop trigger ox_tr1 on ox_t1"
  psql -w -d learner -q -c "drop function ox_feed()"
  psql -w -d learner -q -c "drop table ox_q1"
  psql -w -d learner -q -c "drop table ox_t1"
  rm -f ox.db
  echo "nothing left:" >> cost.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_tables where schemaname = 'public' and tablename like 'ox%') as tables_left, (select count(*) from pg_proc where proname = 'ox_feed' and pronamespace = 'public'::regnamespace) as functions_left" >> cost.txt
  ls ox.db 2>&1 | sed 's/.*: //' >> cost.txt
checks:
  - name: "the queue and the rollback"
    run: cd /home/learner/lab/engine-feed && test -s queue.txt && cat queue.txt
    expect: |
      the queue row that came with one insert:
      1|2001|insert
      queued inside a transaction that is rolled back:
      2
      and after it:
      1|1
      the queue after the next insert:
      1|2001|insert
      3|2003|insert
  - name: "the drain"
    run: cd /home/learner/lab/engine-feed && test -s drain.txt && cat drain.txt
    expect: |
      how deep the queue is:
      52|53
      the two systems before the drain:
      2052
      2000
      the watermark is 53
      the two systems after it:
      0
      2052|2052
  - name: "the stale window"
    run: cd /home/learner/lab/engine-feed && test -s stale.txt && cat stale.txt
    expect: |
      a deleted document, and what is waiting to say so:
      0|1
      1
      a document the other way round:
      1
      0
      adding a field to filter on:
      Error: in prepare, virtual tables may not be altered
  - name: "what the second copy costs"
    run: cd /home/learner/lab/engine-feed && test -s cost.txt && cat cost.txt
    expect: |
      the columns each side has:
      5
      2
      the bytes of ids one search would hand back:
      9148
      the second copy against the first:
      the engine file is smaller
      nothing left:
      0|0
      No such file or directory
```
