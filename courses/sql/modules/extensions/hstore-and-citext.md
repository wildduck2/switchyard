---
id: hstore-and-citext
title: "hstore and citext"
summary: "Use hstore for key-value columns and citext for case-insensitive text, and compare each with the alternatives."
minutes: 28
objectives:
  - Install hstore and read what the one statement added to the catalogue
  - Write, read and take apart an hstore value, and index a column of them three ways
  - Say where hstore ends and jsonb begins, and which one a new column should be
  - Install citext and find the two traps where a comparison silently stops folding
  - Build the same case-insensitive column out of a nondeterministic collation instead
  - Answer the same two questions in MySQL and in SQLite
---

Two of the modules the server ships are old enough and small enough that most people meet them before they meet anything else in the extension directory. One gives you a column that holds a set of keys and values. The other gives you a text column where comparison ignores case. Both are a single statement to install, both are one data type and the operators around it, and both have an alternative in the modern server that did not exist when they were written.

So this lesson is two lessons that share a shape. For each one: what the statement adds, what the type does, where it is indexed, where it stops working, and what you would use instead today. The answer at the end is not the same for both, which is the reason to do them together.

## The two extensions

Both are available on this machine and neither is installed, and both are trusted, which the module on [[the-supplied-modules]] takes further.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, default_version, a.comment, trusted from pg_available_extensions a join pg_available_extension_versions v using (name) where name in ('citext', 'hstore') and v.version = a.default_version order by name"
citext|1.8|data type for case-insensitive character strings|t
hstore|1.8|data type for storing sets of (key, value) pairs|t
```

Same version, same trusted flag, two very different jobs: one is a type for storing sets of keys and values, the other is a type for case-insensitive strings.

## What hstore installs

The statement runs a script and records the ownership, which is the whole arrangement.

```console runnable
$ psql -w -d learner -q -c "create extension hstore"
```

Sixty functions, twenty operators and four types for one statement.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select classid::regclass as catalogue, count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') group by 1 order by 2 desc"
pg_proc|60
pg_operator|20
pg_type|4
pg_opclass|4
pg_opfamily|4
pg_cast|3
```

The four types are the type, its array, and the pair the GiST index support needs. The four operator classes are where the interesting part is, because they say which index this type can go in.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select opcname, amname, opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_opclass'::regclass) order by 1"
btree_hstore_ops|btree|t
gin_hstore_ops|gin|t
gist_hstore_ops|gist|t
hash_hstore_ops|hash|t
```

Four access methods: a btree class for ordering and equality of whole maps, a hash class, a GIN class for asking what is inside, and a GiST class for the same question by a different route. Compare that with a type nobody indexes, which has none.

Three casts, and the direction matters.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select format_type(castsource, null) as from_type, format_type(casttarget, null) as to_type, castcontext from pg_cast where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_cast'::regclass) order by 1, 2"
hstore|json|e
hstore|jsonb|e
text[]|hstore|e
```

Two casts out, to the two JSON types, and one cast in, from an array of text. There is no cast from jsonb to hstore. That is not an oversight, and it is the first thing that will inconvenience you.

## What a value is

The literal is a comma separated list of pairs with a fat arrow between the key and the value.

```console runnable
$ psql -w -d learner -q -tA -c "select 'a=>1, b=>2'::hstore as written_by_hand"
"a"=>"1", "b"=>"2"
```

Both sides come back quoted, because both sides are text. Reading one key out uses the arrow operator.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'a=>1, b=>2'::hstore -> 'a' as one_value, pg_typeof('a=>1'::hstore -> 'a')::text as value_type, ('a=>1'::hstore -> 'nosuch') is null as missing_key"
1|text|t
```

The value type is text. Not int, not jsonb, text. Every value in an hstore is text, and that single fact is behind half of the limits later in this lesson. A key that is not there gives a null rather than an error.

The order you wrote the pairs in is not the order they are stored in.

```console runnable
$ psql -w -d learner -q -tA -c "select 'b=>2, a=>1, cc=>3'::hstore as order_as_stored"
"a"=>"1", "b"=>"2", "cc"=>"3"
```

They came back sorted, and sorted by length before value, which is why a three letter key follows two one letter ones. An hstore is a set of pairs, so there is no order to preserve and the implementation picks the one that makes lookup cheapest.

Two things a literal can say that look like mistakes and are not.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'a=>1, a=>2'::hstore as duplicate_key, 'a=>NULL'::hstore as null_value, ('a=>NULL'::hstore -> 'a') is null as value_is_null, 'a=>NULL'::hstore ? 'a' as key_still_there"
"a"=>"1"|"a"=>NULL|t|t
```

A duplicate key keeps the first one and does not complain. A value of NULL written without quotes is a real null value, and the key is still there, so asking whether the key exists says yes while reading it gives nothing. Those are two different questions and this type can tell them apart, which a column of nullable text cannot.

## Taking it apart

Two functions give you the keys and the values as arrays.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select akeys('a=>1, b=>2'::hstore)::text as keys, avals('a=>1, b=>2'::hstore)::text as values, pg_typeof(avals('a=>1'::hstore))::text as values_type"
{a,b}|{1,2}|text[]
```

Both are text arrays, again. For a row per pair there is a set returning function.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select key, value from each('a=>1, b=>2'::hstore) order by key"
a|1
b|2
```

Three more spellings of the same job.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select ('a=>1, b=>2'::hstore)['a'] as subscripted, (%%'a=>1, b=>2'::hstore)::text as as_flat_array, (%#'a=>1, b=>2'::hstore)::text as as_matrix"
1|{a,1,b,2}|{{a,1},{b,2}}
```

Subscripting is the modern one and reads best. The two operators with the percent signs give the whole map as a flat array of alternating keys and values, and as a two dimensional array of pairs, which is occasionally what a client library wants.

Going the other way, three ways to build one.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select slice('a=>1, b=>2, c=>3'::hstore, array['a', 'c'])::text as sliced, hstore(array['a', 'b'], array['1', '2'])::text as from_two_arrays, hstore('a', '1')::text as from_one_pair"
"a"=>"1", "c"=>"3"|"a"=>"1", "b"=>"2"|"a"=>"1"
```

A slice keeps only the keys you name, which is how you store a subset. The two argument form takes parallel arrays and is what you use when the keys come from a query. The two argument text form builds a single pair.

## Asking questions of it

Five operators ask about keys and containment.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'a=>1, b=>2'::hstore ? 'a' as has_a, 'a=>1, b=>2'::hstore ?& array['a', 'b'] as has_both, 'a=>1, b=>2'::hstore ?| array['a', 'z'] as has_either, 'a=>1, b=>2'::hstore @> 'a=>1' as contains, 'a=>1'::hstore <@ 'a=>1, b=>2'::hstore as contained_by"
t|t|t|t|t
```

The question mark asks whether a key exists; with an array and an ampersand it asks whether all of them do; with a pipe it asks whether any of them does. The arrow pair asks whether this map contains those pairs, which is the one a real query uses, and it has a reversed spelling for the same question from the other side.

Three operators change a map rather than ask about it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select ('a=>1, b=>2'::hstore - 'a'::text)::text as minus_key, ('a=>1, b=>2'::hstore - array['a', 'b'])::text as minus_keys, ('a=>1, b=>2'::hstore - 'a=>1'::hstore)::text as minus_pairs, ('a=>1'::hstore || 'b=>2'::hstore)::text as concatenated, ('a=>1'::hstore || 'a=>9'::hstore)::text as right_wins"
"b"=>"2"||"b"=>"2"|"a"=>"1", "b"=>"2"|"a"=>"9"
```

Minus a key removes it. Minus an array removes several. Minus another hstore removes the pairs that match in both key and value, which is why the first one came back empty: everything in the left side was in the right side too. The double pipe merges, and when both sides have the same key the right side wins. All of those return a new value; none of them change anything in place.

## A table of two thousand

Now a column of them.

```console runnable
$ psql -w -d learner -q -c "create table hc_t1 (id int primary key, props hstore)"
```

```console runnable
$ psql -w -d learner -q -c "insert into hc_t1 select g, ('colour=>' || (array['red', 'green', 'blue', 'grey'])[1 + g % 4] || ', size=>' || (g % 10) || ', tag=>t' || (g % 50))::hstore from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) hc_t1"
```

Three keys per row, a colour from four, a size from ten and a tag from fifty, which gives us selectivities to plan against later.

```console runnable
$ psql -w -d learner -q -tA -c "select props::text from hc_t1 where id = 7"
"tag"=>"t7", "size"=>"7", "colour"=>"grey"
```

Stored in that sorted order, not the order the literal was built in.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t1 where props -> 'colour' = 'red') as by_value, (select count(*) from hc_t1 where props @> 'colour=>red') as by_contains, (select count(*) from hc_t1 where props ? 'colour') as has_key, (select count(*) from hc_t1 where props ? 'nosuch') as has_missing_key"
500|500|2000|0
```

The first two counts are the same five hundred by two different routes, and that is the choice you make on every query: read one value out and compare it, or ask whether the map contains the pair. They mean the same thing here and they index very differently, which is the next section. The key exists in all two thousand rows and a key that was never written exists in none.

A set returning function over the whole table answers what keys are in use.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select key, count(*) as how_many from (select skeys(props) as key from hc_t1) z group by 1 order by 1"
colour|2000
size|2000
tag|2000
```

Which is the question you cannot ask of a table with fixed columns, and the reason somebody reaches for this type in the first place.

Writing one key without rewriting the row is a subscripted assignment.

```console runnable
$ psql -w -d learner -q -c "update hc_t1 set props['note'] = 'written by subscript' where id = 7"
```

```console runnable
$ psql -w -d learner -q -tA -c "select props::text from hc_t1 where id = 7"
"tag"=>"t7", "note"=>"written by subscript", "size"=>"7", "colour"=>"grey"
```

The new key went in at the position the sort order wants, not at the end.

```console runnable
$ psql -w -d learner -q -c "update hc_t1 set props = props - 'note'::text where id = 7"
```

And taking it back out is the minus operator. Both of those rewrite the whole value in the row, because an hstore is one datum; the subscript is a convenience in the statement, not an update in place.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select avg(length(props::text))::int as average_text_length, max(array_length(akeys(props), 1)) as most_keys, count(distinct props) as distinct_maps from hc_t1"
43|3|100
```

Forty three bytes of text on average, three keys at most, and a hundred distinct maps over two thousand rows.

## The same data as jsonb

The cast out is one of the three the extension installed, so the comparison costs one statement.

```console runnable
$ psql -w -d learner -q -c "create table hc_t2 as select id, hstore_to_jsonb(props) as props from hc_t1"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) hc_t2"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('hc_t1') as hstore_bytes, pg_relation_size('hc_t2') as jsonb_bytes, pg_relation_size('hc_t2') > pg_relation_size('hc_t1') as jsonb_larger"
172032|172032|f
```

Exactly the same size. Not close, the same number, because both types store a flat map of short text keys and short text values in about the same way, and for this shape of data there is nothing to choose between them on disk. If you were told hstore is the compact one, this is the measurement that says it is not, at least not here. The module on [[json-and-documents]] has the rest of the jsonb story.

## Indexing it

Without an index, a containment query reads the table.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props @> 'colour=>red'" 2>&1 | grep -v "Time:"
                   QUERY PLAN                   
------------------------------------------------
 Seq Scan on hc_t1 (actual rows=500.00 loops=1)
   Filter: (props @> '"colour"=>"red"'::hstore)
   Rows Removed by Filter: 1500
(5 rows)
```

The default operator class for a GIN index on an hstore is the one the extension installed, so the statement needs nothing extra.

```console runnable
$ psql -w -d learner -q -c "create index hc_i1 on hc_t1 using gin (props)"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props @> 'colour=>red'" 2>&1 | grep -v "Time:"
                          QUERY PLAN                           
---------------------------------------------------------------
 Bitmap Heap Scan on hc_t1 (actual rows=500.00 loops=1)
   Recheck Cond: (props @> '"colour"=>"red"'::hstore)
   Heap Blocks: exact=21
   ->  Bitmap Index Scan on hc_i1 (actual rows=500.00 loops=1)
         Index Cond: (props @> '"colour"=>"red"'::hstore)
         Index Searches: 1
(8 rows)
```

A bitmap scan over twenty one heap blocks instead of two thousand rows. A GIN index on an hstore column holds an entry per key and an entry per key and value pair, so it answers the containment question and the key question from the same structure.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props ? 'nosuch'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on hc_t1 (actual rows=0.00 loops=1)
   Recheck Cond: (props ? 'nosuch'::text)
   ->  Bitmap Index Scan on hc_i1 (actual rows=0.00 loops=1)
         Index Cond: (props ? 'nosuch'::text)
         Index Searches: 1
(7 rows)
```

A key that is in no row at all is answered by the index with no heap access worth mentioning, which is the shape that makes a sparse key cheap to ask about.

The other spelling of the same question is not indexed by it.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props -> 'colour' = 'red'" 2>&1 | grep -v "Time:"
                     QUERY PLAN                      
-----------------------------------------------------
 Seq Scan on hc_t1 (actual rows=500.00 loops=1)
   Filter: ((props -> 'colour'::text) = 'red'::text)
   Rows Removed by Filter: 1500
(5 rows)
```

Reading a value out with the arrow is a function call on the column, so the GIN index over the whole map cannot help. What helps is an index on that expression.

```console runnable
$ psql -w -d learner -q -c "create index hc_i2 on hc_t1 ((props -> 'colour'))"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props -> 'colour' = 'red'" 2>&1 | grep -v "Time:"
                          QUERY PLAN                           
---------------------------------------------------------------
 Bitmap Heap Scan on hc_t1 (actual rows=500.00 loops=1)
   Recheck Cond: ((props -> 'colour'::text) = 'red'::text)
   Heap Blocks: exact=21
   ->  Bitmap Index Scan on hc_i2 (actual rows=500.00 loops=1)
         Index Cond: ((props -> 'colour'::text) = 'red'::text)
         Index Searches: 1
(8 rows)
```

Which is the trade you keep meeting with this type: one GIN index answers questions about any key, and an expression index answers questions about one key and nothing else. If one key is in every query, the expression index is smaller and gives a tighter plan. If the keys vary, the GIN index is the only thing that can serve them all.

The other access method the extension installed is GiST.

```console runnable
$ psql -w -d learner -q -c "create index hc_i3 on hc_t1 using gist (props)"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props @> 'tag=>t7'" 2>&1 | grep -v "Time:"
                          QUERY PLAN                           
---------------------------------------------------------------
 Bitmap Heap Scan on hc_t1 (actual rows=40.00 loops=1)
   Recheck Cond: (props @> '"tag"=>"t7"'::hstore)
   Rows Removed by Index Recheck: 200
   Heap Blocks: exact=21
   ->  Bitmap Index Scan on hc_i3 (actual rows=240.00 loops=1)
         Index Cond: (props @> '"tag"=>"t7"'::hstore)
         Index Searches: 1
(9 rows)
```

It works, and look at what it does. The index returned two hundred and forty rows, the recheck threw away two hundred of them, and forty are the answer. A GiST index on an hstore stores a lossy signature of the map, so every match is a candidate that has to be checked against the row. GIN stores the keys themselves and is exact. For this type GIN is the one you want, and the GiST class exists for the cases GIN cannot serve, which the module on [[the-other-index-types]] goes through.

```console runnable
$ psql -w -d learner -q -c "drop index hc_i3"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select indexrelname, pg_relation_size(indexrelid) as bytes, idx_scan from pg_stat_user_indexes where relname = 'hc_t1' order by indexrelname"
hc_i1|40960|2
hc_i2|32768|1
hc_t1_pkey|65536|4
```

The GIN index over every key in every row is forty kilobytes; the expression index over one key is thirty two.

## What hstore cannot do

Everything is text, so arithmetic needs a cast and comparison does not mean what you want.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select ('a=>1'::hstore -> 'a')::int + 1 as cast_to_add, 'a=>1'::hstore = 'a=>1.0'::hstore as text_not_number, ('a=>10'::hstore -> 'a') < ('a=>9'::hstore -> 'a') as compares_as_text"
2|f|t
```

A cast lets you add. Two maps that differ only in how the number was written are not equal, because they are text. And ten sorts before nine, for the same reason. A column of hstore has no types in it at all, and every typed question is a cast you wrote.

A cast that cannot work is a run time error on the row that breaks it.

```console runnable
$ psql -w -d learner -q -tA -c "select ('a=>x'::hstore -> 'a')::int" 2>&1
ERROR:  invalid input syntax for type integer: "x"
```

Which is the error a nightly job finds for you at three in the morning, on the one row where somebody put a word where you expected a number.

There is no nesting.

```console runnable
$ psql -w -d learner -q -tA -c "select 'a=>1, b=>{\"c\": 2}'::hstore" 2>&1
ERROR:  syntax error in hstore, near "2" at position 15
LINE 1: select 'a=>1, b=>{"c": 2}'::hstore
               ^
```

An hstore is flat. One level, text to text, and the syntax error tells you so at the first brace. You can store JSON text in a value, but it is text.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select hstore('b', '{\"c\": 2}')::text as a_json_value, pg_typeof(hstore('b', '{\"c\": 2}') -> 'b')::text as still_text, (hstore('b', '{\"c\": 2}') -> 'b')::jsonb -> 'c' as parsed_back"
"b"=>"{\"c\": 2}"|text|2
```

The value went in, came back out as text, and parsing it is a cast you write every time. Which works and is a bad idea, because the server will not look inside it, index it or validate it.

Converting out has two forms and the difference is worth knowing.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select hstore_to_json('a=>1, b=>x'::hstore)::text as as_json, hstore_to_json_loose('a=>1, b=>x'::hstore)::text as loose"
{"a": "1", "b": "x"}|{"a": 1, "b": "x"}
```

The plain one quotes every value, because every value is text and that is the truth. The loose one looks at each value and makes it a number or a boolean if it parses as one, which is what you want when you are migrating a column to jsonb and the numbers were always numbers.

Converting in is the direction with no cast.

```console runnable
$ psql -w -d learner -q -tA -c "select ('{\"a\": 1}'::jsonb)::hstore" 2>&1
ERROR:  cannot cast type jsonb to hstore
LINE 1: select ('{"a": 1}'::jsonb)::hstore
                                  ^
```

The hint does not help because there is no path. The way across is to take the object apart and build the arrays.

```console runnable
$ psql -w -d learner -q -tA -c "select hstore(array(select key from jsonb_each_text('{\"a\": 1, \"b\": \"x\"}')), array(select value from jsonb_each_text('{\"a\": 1, \"b\": \"x\"}')))::text as from_jsonb"
"a"=>"1", "b"=>"x"
```

Which works for a flat object of scalars and loses anything nested, which is the honest summary of the difference between the two types.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_operator where format_type(oprleft, null) = 'hstore') as hstore_operators, (select count(*) from pg_operator where format_type(oprleft, null) = 'jsonb') as jsonb_operators, (select count(*) from pg_proc where proname like 'jsonb%' and pronamespace = 'pg_catalog'::regnamespace) as jsonb_functions"
17|24|81
```

Seventeen operators against twenty four, and eighty one functions on the JSON side without counting the extension at all. For a new column, jsonb is the type: nested, typed, same size here, more operators, in the server with nothing to install, and a path language. hstore earns a new column in one case, which is a flat set of text labels where you want the key operators and the GIN index and nothing else, and it earns its keep in every case where it is already there and working.

```console runnable
$ psql -w -d learner -q -c "drop table hc_t1, hc_t2"
```

```console runnable
$ psql -w -d learner -q -c "drop extension hstore"
```

## What citext installs

Different job, same arrangement.

```console runnable
$ psql -w -d learner -q -c "create extension citext"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select classid::regclass as catalogue, count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'citext') group by 1 order by 2 desc"
pg_proc|47
pg_operator|26
pg_cast|8
pg_opclass|3
pg_opfamily|3
pg_type|2
```

Forty seven functions and twenty six operators, and eight casts rather than three, because a type that wants to be usable everywhere text is needs a cast to and from every string type.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select opcname, amname, opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'citext') and classid = 'pg_opclass'::regclass) order by 1"
citext_ops|btree|t
citext_ops|hash|t
citext_pattern_ops|btree|f
```

Three operator classes rather than four: a default btree class, a hash class, and a pattern class for the prefix searches the module on [[indexes]] covers. No GIN and no GiST, because there is nothing inside a string to ask about.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select typname, typlen, typstorage, typcategory from pg_type where typname = 'citext'"
citext|-1|x|S
```

Length minus one means variable length, the storage letter means it can be compressed and moved out of line like any long string, and the category letter says the planner treats it as a string type. It is text with different comparison operators, and that is the whole idea.

## What folds

Equality is the point.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'Pangolin'::citext = 'pangolin' as equal, 'Pangolin'::citext = 'PANGOLIN' as also_equal, 'Pangolin'::text = 'pangolin' as text_not_equal, 'Pangolin'::citext <> 'pangolin' as not_equal"
t|t|f|f
```

Two citext values that differ only in case are equal, the same two as text are not, and the negation agrees. Nothing in the query says anything about case; the type does it.

It is not only equality.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'Pangolin'::citext like 'pangolin' as like_folds, 'Pangolin'::citext like 'pango%' as like_prefix, 'Pangolin'::text like 'pango%' as text_like, 'Pangolin'::citext similar to 'pango%' as similar_to"
t|t|f|t
```

The pattern operator folds, and so does the standard one. Which is more than a case-insensitive comparison: it is a case-insensitive type, and every string operator that resolves to the citext version of itself folds.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'Pangolin'::citext ~ 'pangolin' as regex_folds, 'Pangolin'::citext ~ '^pan' as regex_anchored, 'Pangolin'::text ~ 'pangolin' as text_regex, 'Pangolin'::text ~* 'pangolin' as explicit_ci"
t|t|f|t
```

The regular expression operator folds too. On text the plain operator does not and the one with the star does, which is what you would write without the extension and which is also why people install it: with citext the query is plain and the behaviour comes from the column.

## What it gives back

The value itself is unchanged.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'Pangolin'::citext as printed_as_written, length('Pangolin'::citext) as length, pg_typeof(lower('Pangolin'::citext))::text as lower_returns, pg_typeof('Pangolin'::citext || 'x')::text as concat_returns"
Pangolin|8|text|text
```

It prints as it was written and keeps its length, because folding happens in the comparison and not in the storage. But note the two return types. A function or an operator that takes a citext and produces a string gives you text, so the moment you write a concatenation or a lower call you are out of the type and back in text, and the next comparison in that expression is case sensitive again.

Ordering folds too.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'a'::citext < 'B'::citext as a_before_big_b, 'a'::text < 'B'::text as text_order, count(distinct x) as distinct_of_three from (values ('A'::citext), ('a'), ('b')) v(x)"
t|f|2
```

Lower case a sorts before upper case B as citext and after it as text, because the text comparison here is by code point and the citext one is not. And three values of which two differ only in case count as two distinct values, which is the behaviour that makes a group by on a citext column do what a person would expect.

```console runnable
$ psql -w -d learner -q -tA -c "select x from (values ('b'::citext), ('A'), ('a'), ('B')) v(x) order by x, x::text"
A
a
B
b
```

Four values, two pairs, and each pair is together. The second ordering column is there because the two members of a pair are equal as far as the type is concerned, so their order between themselves is not defined.

One thing it does not do.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'cafe'::citext = U&'caf\00E9'::citext as accent_folded, length(U&'caf\00E9'::citext) as accented_length"
f|4
```

Accents are not folded. citext folds case and nothing else, so the accented spelling and the plain one are different values, and if your problem is accents you want the extension the lesson on similarity in the module on [[text-search]] covers, or the collation at the end of this lesson.

## In a table

```console runnable
$ psql -w -d learner -q -c "create table hc_t3 (id int primary key, name citext, plain text)"
```

```console runnable
$ psql -w -d learner -q -c "insert into hc_t3 select g, 'Name' || g, 'NAME' || g from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) hc_t3"
```

Two columns holding the same names in different cases, one citext and one text.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t3 where name = 'name7') as citext_match, (select count(*) from hc_t3 where plain = 'name7') as text_match, (select count(*) from hc_t3 where lower(plain) = 'name7') as text_lowered"
1|0|1
```

The citext column finds it, the text column does not, and the text column with a lower call around it does. That third one is the arrangement everybody writes before they hear about this extension, and it is the one to compare against for the rest of the section.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where name = 'name7'" 2>&1 | grep -v "Time:"
                  QUERY PLAN                  
----------------------------------------------
 Seq Scan on hc_t3 (actual rows=1.00 loops=1)
   Filter: (name = 'name7'::citext)
   Rows Removed by Filter: 1999
(5 rows)
```

```console runnable
$ psql -w -d learner -q -c "create index hc_i4 on hc_t3 (name)"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where name = 'name7'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                         
------------------------------------------------------------
 Index Scan using hc_i4 on hc_t3 (actual rows=1.00 loops=1)
   Index Cond: (name = 'name7'::citext)
   Index Searches: 1
(5 rows)
```

An index scan, not a bitmap scan. A btree index on a citext column is a btree index like any other, with the citext comparison function in it, so equality is an exact index lookup and there is no recheck. That is the strongest thing in this lesson in favour of the type.

Now the same job with the lower call.

```console runnable
$ psql -w -d learner -q -c "create index hc_i5 on hc_t3 (plain)"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where lower(plain) = 'name7'" 2>&1 | grep -v "Time:"
                  QUERY PLAN                  
----------------------------------------------
 Seq Scan on hc_t3 (actual rows=1.00 loops=1)
   Filter: (lower(plain) = 'name7'::text)
   Rows Removed by Filter: 1999
(5 rows)
```

A plain index on the text column does not serve a query that wraps the column in a function, which is the whole point of the module on [[explain-and-the-planner]]: the index is on the column, the query asks about an expression, and they are different things.

```console runnable
$ psql -w -d learner -q -c "create index hc_i6 on hc_t3 (lower(plain))"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where lower(plain) = 'name7'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on hc_t3 (actual rows=1.00 loops=1)
   Recheck Cond: (lower(plain) = 'name7'::text)
   Heap Blocks: exact=1
   ->  Bitmap Index Scan on hc_i6 (actual rows=1.00 loops=1)
         Index Cond: (lower(plain) = 'name7'::text)
         Index Searches: 1
(8 rows)
```

A bitmap scan on the expression index. It works, it is the right answer for a text column, and it has two costs over citext. The query has to write the expression exactly, every time, in every place; and the plan is a bitmap heap scan with a recheck rather than an index scan.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select indexrelname, pg_relation_size(indexrelid) as bytes, idx_scan from pg_stat_user_indexes where relname = 'hc_t3' order by indexrelname"
hc_i4|73728|1
hc_i5|73728|0
hc_i6|73728|1
hc_t3_pkey|65536|0
```

The same size, all three of them, since all three index two thousand short strings.

## The two traps

Here is the one that will cost you an afternoon.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t3 where name = plain) as column_against_column, (select count(*) from hc_t3 where name = plain::citext) as cast_to_citext, (select count(*) from hc_t3 where name::text = plain) as cast_to_text"
0|2000|0
```

Zero. Two thousand rows where the citext column and the text column hold the same letters in different cases, and comparing the two columns finds none of them. Cast either side to citext and it finds all two thousand; cast to text and it finds none again.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'Name7'::citext = 'name7'::text as against_a_text_value, 'Name7'::citext = 'name7'::citext as against_a_citext_value, 'Name7'::citext = 'name7' as against_a_literal"
f|t|t
```

A citext value against an explicitly typed text value does not fold. Against a citext value it does, and against a bare literal it does, because an untyped literal takes the type of the other side. So the trap only appears when the other side is really text, which is to say when it is a text column, or a function result, or a parameter your driver sent as text.

The reason is one row of the catalogue.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select oprname, format_type(oprleft, null) as left_type, format_type(oprright, null) as right_type from pg_operator where oprname = '=' and (format_type(oprleft, null) = 'citext' or format_type(oprright, null) = 'citext') order by 2, 3"
=|citext|citext
```

There is exactly one equality operator involving citext and both its sides are citext. So when you write a citext column against a text column, there is no citext equality to use and the parser resolves the whole comparison in text, using the implicit cast, and silently gives you a case sensitive answer. No error, no warning, no notice. Just the wrong number.

The second trap is patterns.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t3 where name like 'Name7%') as citext_like, (select count(*) from hc_t3 where plain like 'Name7%') as text_like, (select count(*) from hc_t3 where plain ilike 'Name7%') as text_ilike"
111|0|111
```

The counts are what you would hope: the citext column folds, the text column does not, and the explicit case-insensitive operator on text does. Now try to index that.

```console runnable
$ psql -w -d learner -q -c "create index hc_i7 on hc_t3 (name citext_pattern_ops)"
```

```console runnable
$ psql -w -d learner -q -c "set enable_seqscan = off" -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where name like 'Name7%'" 2>&1 | grep -v "Time:"
                   QUERY PLAN                   
------------------------------------------------
 Seq Scan on hc_t3 (actual rows=111.00 loops=1)
   Disabled: true
   Filter: (name ~~ 'Name7%'::citext)
   Rows Removed by Filter: 1889
(6 rows)
```

Sequential, with the line that says the planner was not allowed to use a sequential scan and did anyway because it had nothing else. The pattern operator class is installed, the index built, and a pattern query on a citext column cannot use it at all. The reason is that a prefix search needs the index ordered by the same comparison the pattern uses, and the folding comparison does not give the pattern operator bounds it can turn into a range.

Equality and ordering are fine.

```console runnable
$ psql -w -d learner -q -c "set enable_seqscan = off" -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where name > 'Name7'" 2>&1 | grep -v "Time:"
                          QUERY PLAN                           
---------------------------------------------------------------
 Bitmap Heap Scan on hc_t3 (actual rows=332.00 loops=1)
   Recheck Cond: (name > 'Name7'::citext)
   Heap Blocks: exact=4
   ->  Bitmap Index Scan on hc_i4 (actual rows=332.00 loops=1)
         Index Cond: (name > 'Name7'::citext)
         Index Searches: 1
(8 rows)
```

A greater than on the same column does use the index. It is patterns specifically that cannot.

The text column with a lower expression can do it.

```console runnable
$ psql -w -d learner -q -c "create index hc_i9 on hc_t3 (lower(plain) text_pattern_ops)"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where lower(plain) like 'name7%'" 2>&1 | grep -v "Time:"
                                          QUERY PLAN                                          
----------------------------------------------------------------------------------------------
 Bitmap Heap Scan on hc_t3 (actual rows=111.00 loops=1)
   Filter: (lower(plain) ~~ 'name7%'::text)
   Heap Blocks: exact=3
   ->  Bitmap Index Scan on hc_i9 (actual rows=111.00 loops=1)
         Index Cond: ((lower(plain) ~>=~ 'name7'::text) AND (lower(plain) ~<~ 'name8'::text))
         Index Searches: 1
(8 rows)
```

Real bounds, from the lowered value to the next one, which is a range of the index rather than a scan of the table. So on patterns the arrangement citext was meant to replace wins outright, and a table that needs both case-insensitive equality and case-insensitive prefix search needs a citext column for the first and an expression index for the second.

## Uniqueness

The one place the type earns back everything.

```console runnable
$ psql -w -d learner -q -c "insert into hc_t3 values (3000, 'nAmE7', 'nAmE7')"
```

```console runnable
$ psql -w -d learner -q -c "create unique index hc_i8 on hc_t3 (name)" 2>&1
ERROR:  could not create unique index "hc_i8"
DETAIL:  Key (name)=(Name7) is duplicated.
```

```console runnable
$ psql -w -d learner -q -c "create unique index hc_i8 on hc_t3 (plain)" 2>&1
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as unique_indexes_built from pg_indexes where indexname = 'hc_i8'"
1
```

A unique index on the citext column refuses, because the two spellings are one value, and the same index on the text column succeeds, because they are not. That is a constraint you cannot write on a text column at all without indexing an expression, and it is the reason a column of user names or email addresses is the textbook use of this type.

```console runnable
$ psql -w -d learner -q -c "drop index hc_i8"
```

```console runnable
$ psql -w -d learner -q -c "delete from hc_t3 where id = 3000"
```

```console runnable
$ psql -w -d learner -q -c "drop table hc_t3"
```

```console runnable
$ psql -w -d learner -q -c "drop extension citext"
```

## The other way

Everything citext does, a nondeterministic collation also does, and that arrived in the server long after the extension did. The module on [[localization]] is where collations live.

```console runnable
$ psql -w -d learner -q -c "create collation hc_ci (provider = icu, locale = 'und-u-ks-level2', deterministic = false)"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select collname, collprovider, collisdeterministic, colllocale from pg_collation where collname = 'hc_ci'"
hc_ci|i|f|und-u-ks-level2
```

The provider letter says ICU, the deterministic flag is false, and the locale string is the interesting part: und means no particular language, ks means strength, and level two means compare base letters and accents but not case.

Nondeterministic means the server is allowed to call two different strings equal. A deterministic collation may only order strings; this one may say they are the same, which is what makes case folding possible and also what makes it slower, because an equality test can no longer stop at the bytes.

```console runnable
$ psql -w -d learner -q -c "create table hc_t4 (id int primary key, name text collate hc_ci)"
```

```console runnable
$ psql -w -d learner -q -c "insert into hc_t4 select g, 'Name' || g from generate_series(1, 2000) g"
```

```console runnable
$ psql -w -d learner -q -c "create index hc_ia on hc_t4 (name)"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) hc_t4"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t4 where name = 'name7') as folded, (select count(*) from hc_t4 where name = 'NAME7') as also_folded, (select count(*) from hc_t4 where name like 'name7%') as like_folded"
1|1|111
```

Equality folds both ways, and so does the pattern, which is already more than citext managed.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t4 where name = 'name7'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                         
------------------------------------------------------------
 Index Scan using hc_ia on hc_t4 (actual rows=1.00 loops=1)
   Index Cond: (name = 'name7'::text)
   Index Searches: 1
(5 rows)
```

An index scan, exactly like the citext column.

```console runnable
$ psql -w -d learner -q -c "set enable_seqscan = off" -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t4 where name like 'name7%'" 2>&1 | grep -v "Time:"
                   QUERY PLAN                   
------------------------------------------------
 Seq Scan on hc_t4 (actual rows=111.00 loops=1)
   Disabled: true
   Filter: (name ~~ 'name7%'::text)
   Rows Removed by Filter: 1889
(6 rows)
```

And exactly like citext, the pattern cannot use that index. The folding comparison gives no range bounds, whichever of the two routes produced it.

But here the fix is nicer, because a collation can be overridden in one expression.

```console runnable
$ psql -w -d learner -q -c "create index hc_ic on hc_t4 ((name collate \"C\") text_pattern_ops)"
```

```console runnable
$ psql -w -d learner -q -tA -c "select indexdef from pg_indexes where indexname = 'hc_ic'"
CREATE INDEX hc_ic ON public.hc_t4 USING btree (name COLLATE "C" text_pattern_ops)
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t4 where (name collate \"C\") like 'Name7%'" 2>&1 | grep -v "Time:"
                                          QUERY PLAN                                          
----------------------------------------------------------------------------------------------
 Bitmap Heap Scan on hc_t4 (actual rows=111.00 loops=1)
   Filter: ((name)::text ~~ 'Name7%'::text)
   Heap Blocks: exact=3
   ->  Bitmap Index Scan on hc_ic (actual rows=111.00 loops=1)
         Index Cond: (((name)::text ~>=~ 'Name7'::text) AND ((name)::text ~<~ 'Name8'::text))
         Index Searches: 1
(8 rows)
```

Real bounds again, from an index that spells out the collation it wants rather than from a lower call. Which is the same arrangement as before in different words, and it does not need the value lowered in the query.

The unique constraint works too.

```console runnable
$ psql -w -d learner -q -c "create unique index hc_ib on hc_t4 (name)"
```

```console runnable
$ psql -w -d learner -q -c "insert into hc_t4 values (3000, 'NAME7')" 2>&1
ERROR:  duplicate key value violates unique constraint "hc_ib"
DETAIL:  Key (name)=(NAME7) already exists.
```

So the modern answer is: a nondeterministic ICU collation on a text column does everything citext does, including the unique constraint and the index scan on equality, needs no extension, and takes a strength argument so you can decide what else to ignore.

```console runnable
$ psql -w -d learner -q -c "create collation hc_ai (provider = icu, locale = 'und-u-ks-level1', deterministic = false)"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 'cafe' = U&'caf\00E9' collate hc_ci as level2_keeps_accents, 'cafe' = U&'caf\00E9' collate hc_ai as level1_folds_them, 'Cafe' = 'cafe' collate hc_ai as and_case"
f|t|t
```

Level two keeps accents and ignores case; level one ignores both. One character in a locale string, and the thing citext cannot do at all is done. For a new column that is the route, and citext remains the right answer in a database that already uses it, where changing the type of a column is a rewrite and the behaviour is already correct.

```console runnable
$ psql -w -d learner -q -c "drop collation hc_ai"
```

```console runnable
$ psql -w -d learner -q -c "drop table hc_t4"
```

```console runnable
$ psql -w -d learner -q -c "drop collation hc_ci"
```

## The same question in MySQL

Case-insensitive text is not an extension there and never was, because it is the default.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select @@character_set_connection as connection_charset, @@collation_connection as connection_collation, @@collation_database as database_collation"
+--------------------+----------------------+--------------------+
| connection_charset | connection_collation | database_collation |
+--------------------+----------------------+--------------------+
| utf8mb4            | utf8mb4_0900_ai_ci   | utf8mb4_0900_ai_ci |
+--------------------+----------------------+--------------------+
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select 'Pangolin' = 'pangolin' as folds_by_default, 'Pangolin' like 'pango%' as like_folds, 'Pangolin' = 'pangolin' collate utf8mb4_0900_as_cs as as_cs, 'Pangolin' = 'pangolin' collate utf8mb4_bin as binary_collation"
+------------------+------------+-------+------------------+
| folds_by_default | like_folds | as_cs | binary_collation |
+------------------+------------+-------+------------------+
|                1 |          1 |     0 |                0 |
+------------------+------------+-------+------------------+
```

The default collation ignores accents and case, which is what the two letters before the ci stand for, so equality folds with nothing asked for. The two spellings of strict comparison are the ones you have to remember to ask for.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select count(*) as collations, sum(collation_name like '%\_ci') as case_insensitive, sum(collation_name like '%\_cs') as case_sensitive, sum(collation_name like '%\_bin') as binary_ones from information_schema.collations where character_set_name = 'utf8mb4'"
+------------+------------------+----------------+-------------+
| collations | case_insensitive | case_sensitive | binary_ones |
+------------+------------------+----------------+-------------+
|         89 |               55 |             31 |           2 |
+------------+------------------+----------------+-------------+
```

Eighty nine collations for one character set, fifty five of them case insensitive. A column, a table, a database and a connection each have one, so the question there is never whether to install something; it is which of eighty nine you have, and whether anybody chose it.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select convert(unhex('636166c3a9') using utf8mb4) = 'cafe' collate utf8mb4_0900_ai_ci as default_folds_accents, convert(unhex('636166c3a9') using utf8mb4) = 'cafe' collate utf8mb4_0900_as_cs as as_cs_does_not"
+-----------------------+----------------+
| default_folds_accents | as_cs_does_not |
+-----------------------+----------------+
|                     1 |              0 |
+-----------------------+----------------+
```

Accents too, by default, which is one more thing than either Postgres route gave us without asking.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "create table hc_t1 (id int primary key, name varchar(40), strict_name varchar(40) collate utf8mb4_0900_as_cs)"
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "set session cte_max_recursion_depth = 5000; insert into hc_t1 select g, concat('Name', g), concat('Name', g) from (with recursive s(g) as (select 1 union all select g + 1 from s where g < 2000) select g from s) z"
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select column_name, collation_name from information_schema.columns where table_schema = 'learner' and table_name = 'hc_t1' and data_type = 'varchar' order by column_name"
+-------------+--------------------+
| COLUMN_NAME | COLLATION_NAME     |
+-------------+--------------------+
| name        | utf8mb4_0900_ai_ci |
| strict_name | utf8mb4_0900_as_cs |
+-------------+--------------------+
```

Two columns of the same type with different collations, which is the arrangement the whole feature is built around.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select (select count(*) from hc_t1 where name = 'name7') as default_column, (select count(*) from hc_t1 where strict_name = 'name7') as strict_column, (select count(*) from hc_t1 where binary name = 'Name7') as binary_operator, (select count(*) from hc_t1 where name like 'name7%') as like_folded"
+----------------+---------------+-----------------+-------------+
| default_column | strict_column | binary_operator | like_folded |
+----------------+---------------+-----------------+-------------+
|              1 |             0 |               1 |         111 |
+----------------+---------------+-----------------+-------------+
```

Folds, does not fold, folds, folds. The third one is a case sensitive comparison written as an operator rather than as a collation, and it is the one to avoid, for the reason the plans show.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "create index hc_i1 on hc_t1 (name)"
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "analyze table hc_t1" > /dev/null
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t1 where name = 'name7'" | cut -f5,6,7,12
type	possible_keys	key	Extra
ref	hc_i1	hc_i1	Using index
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t1 where name like 'name7%'" | cut -f5,6,7,12
type	possible_keys	key	Extra
range	hc_i1	hc_i1	Using where; Using index
```

Equality is a ref lookup on the index and the pattern is a range, both covered by the index. Which is the thing Postgres could not do: a case-insensitive prefix search served by an ordinary index, because the collation is in the index and the pattern comparison uses the same collation.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t1 where lower(name) = 'name7'" | cut -f5,6,7,12
type	possible_keys	key	Extra
index	NULL	hc_i1	Using where; Using index
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t1 where binary name = 'Name7'" | cut -f5,6,7,12
type	possible_keys	key	Extra
index	NULL	hc_i1	Using where; Using index
```

Both of those read the whole index instead. Wrapping the column in a function, or writing the case sensitive operator, each cost the lookup and leave you scanning. So the rule there is to put the collation on the column and never mention case in a query.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "drop table hc_t1"
```

For key and value, there is no hstore and no equivalent. There is JSON.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "create table hc_t2 (id int primary key, props json)"
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "set session cte_max_recursion_depth = 5000; insert into hc_t2 select g, json_object('colour', 'red', 'size', g % 10) from (with recursive s(g) as (select 1 union all select g + 1 from s where g < 2000) select g from s) z"
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select json_extract(props, '$.colour') as colour, json_unquote(json_extract(props, '$.colour')) as unquoted, json_type(json_extract(props, '$.size')) as size_type from hc_t2 where id = 7"
+--------+----------+-----------+
| colour | unquoted | size_type |
+--------+----------+-----------+
| "red"  | red      | INTEGER   |
+--------+----------+-----------+
```

Extraction gives a JSON value, which prints with its quotes, and the unquoting function gives the string. The numbers keep their type, which hstore could not.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select count(*) as n from hc_t2 where json_unquote(json_extract(props, '$.colour')) = 'red'"
+------+
| n    |
+------+
| 2000 |
+------+
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t2 where json_unquote(json_extract(props, '$.colour')) = 'red'" | cut -f5,6,7,12
type	possible_keys	key	Extra
ALL	NULL	NULL	Using where
```

Reading every row, because an expression over a JSON column has no index to use, and MySQL will not let you index a JSON column directly at all.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table hc_t2 add column colour varchar(20) generated always as (json_unquote(json_extract(props, '$.colour'))) stored, add index (colour)"
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "analyze table hc_t2" > /dev/null
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t2 where colour = 'red'" | cut -f5,6,7,12
type	possible_keys	key	Extra
ref	colour	colour	Using index
```

A stored generated column holding the extracted value, with an index on it, which is the standard arrangement there and is the same expression index Postgres built, written as a column.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -t -e "select count(*) as still_folds from hc_t2 where colour = 'RED'"
+-------------+
| still_folds |
+-------------+
|        2000 |
+-------------+
```

And the generated column inherited the database collation, so it folds case, which is either what you want or a surprise depending on what the JSON held. The module on [[other-engines]] has the wider comparison.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "drop table hc_t2"
```

## And in SQLite

One of the three built in collations does this job.

```console runnable
$ sqlite3 hc.db "create table hc_t1 (id integer primary key, name text, ci_name text collate nocase)"
```

```console runnable
$ sqlite3 hc.db "insert into hc_t1 select value, 'Name' || value, 'Name' || value from generate_series(1, 2000)"
```

```console runnable
$ sqlite3 hc.db "select (select count(*) from hc_t1 where name = 'name7') as plain_column, (select count(*) from hc_t1 where ci_name = 'name7') as nocase_column, (select count(*) from hc_t1 where name = 'name7' collate nocase) as per_comparison"
0|1|1
```

The plain column does not fold, the column declared with the folding collation does, and a per-comparison override on the plain column does too. Three ways to ask, and the middle one is the one that behaves like a type.

```console runnable
$ sqlite3 hc.db "select (select count(*) from hc_t1 where name like 'name7%') as like_plain, (select count(*) from hc_t1 where name glob 'Name7*') as glob_plain, (select count(*) from hc_t1 where name glob 'name7*') as glob_lowered"
111|111|0
```

Two surprises in one row. The pattern operator folds ASCII case by default on any column, which is a property of the operator and not of the collation, and the glob operator never does. So a case-insensitive prefix search needs no collation at all there, and a case sensitive one needs glob.

```console runnable
$ sqlite3 hc.db "select 'cafe' = char(99, 97, 102, 233) collate nocase as nocase_folds_accents"
0
```

And the folding collation is ASCII only, so accents are untouched. Which is the same limit citext has, for the same reason.

```console runnable
$ sqlite3 hc.db "create index hc_i1 on hc_t1 (ci_name)"
```

```console runnable
$ sqlite3 hc.db "explain query plan select id from hc_t1 where ci_name = 'name7'"
QUERY PLAN
`--SEARCH hc_t1 USING COVERING INDEX hc_i1 (ci_name=?)
```

```console runnable
$ sqlite3 hc.db "explain query plan select id from hc_t1 where ci_name like 'name7%'"
QUERY PLAN
`--SEARCH hc_t1 USING COVERING INDEX hc_i1 (ci_name>? AND ci_name<?)
```

An index on the column declared with the collation serves both equality and the pattern, with real bounds on the pattern, which is more than either Postgres route managed.

```console runnable
$ sqlite3 hc.db "explain query plan select id from hc_t1 where name = 'name7' collate nocase"
QUERY PLAN
`--SCAN hc_t1
```

```console runnable
$ sqlite3 hc.db "create index hc_i2 on hc_t1 (name collate nocase)"
```

```console runnable
$ sqlite3 hc.db "explain query plan select id from hc_t1 where name = 'name7' collate nocase"
QUERY PLAN
`--SEARCH hc_t1 USING COVERING INDEX hc_i2 (name=?)
```

And a per-comparison override needs an index that spells out the same collation, which is exactly the Postgres arrangement with the collation written into the index.

For key and value there is JSON and nothing else.

```console runnable
$ sqlite3 hc.db "select json_extract('{\"a\": 1, \"b\": \"x\"}', '$.a') as a, json_type('{\"a\": 1}', '$.a') as a_type, (select count(*) from pragma_function_list() where name like 'json%') as json_functions"
1|integer|32
```

Thirty two functions, a path language, and types read back out of the value, with no extension to install because it is compiled in.

```console runnable
$ sqlite3 hc.db "drop table hc_t1"
```

```console runnable
$ rm -f hc.db
```

## Clearing up

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_extension where extname in ('hstore', 'citext')) as extensions_left, (select count(*) from pg_tables where schemaname = 'public' and tablename like 'hc#_%' escape '#') as tables_left, (select count(*) from pg_collation where collname like 'hc#_%' escape '#') as collations_left"
0|0|0
```

```console runnable
$ ls hc.db 2>&1 | sed 's/.*: //'
No such file or directory
```

Nothing installed, no tables, no collations, no file.

## What to remember

hstore is a flat map of text to text, and both halves of that matter: flat means no nesting and text means every typed question is a cast you wrote. For a new column jsonb is the answer, since it is nested, keeps types, has a path language, needs nothing installed, and measured the same size as hstore for the same flat data.

A GIN index on an hstore column answers questions about any key, and an expression index on one extracted key answers questions about that key and is smaller. The GiST class is lossy, so every match is rechecked against the row; the measurement here returned two hundred and forty candidates to produce forty rows.

citext is a type whose comparison folds case, so equality, patterns, regular expressions and ordering all fold without the query saying anything, and a unique index on it treats two spellings as one value. That last one is the thing you cannot get from a plain text column without indexing an expression.

Two things silently stop folding. A citext value compared against something that is really text resolves to the text operator, because the only equality operator involving citext has citext on both sides, so a citext column against a text column finds nothing and says nothing. And any function or operator that returns a string from a citext returns text, so the rest of that expression is case sensitive.

A pattern on a citext column can never use an index, even with a pattern operator class built for it, because a folding comparison gives the pattern no range bounds. The lower call with an expression index that the extension was meant to replace does serve a prefix search, so a table needing both wants citext for equality and an expression index for patterns.

For a new column the modern route is a nondeterministic ICU collation on a text column: it folds case for equality and for patterns, gives an index scan on equality, enforces a unique constraint, needs no extension, and takes a strength level so you can fold accents too. citext stays the right answer where it is already in use.

In MySQL the default collation already ignores case and accents, and the index serves a case-insensitive prefix search because the collation is in the index, which is the one thing neither Postgres route did. In SQLite the folding collation is ASCII only, the pattern operator folds case on any column while glob never does, and key-value work in both engines means JSON with a generated column or an expression index over it.
```quiz
id: hc-q1
question: An hstore column holds a size written as a number. A query reads that key out and compares it with a number. What happens?
options:
  - text: The comparison is a text comparison unless you cast, so ten sorts before nine
    correct: true
    explain: Every value in an hstore is text. The lesson prints the type of the arrow operator result and it is text, so a value of ten compared with a value of nine says ten is smaller, and the only way to get arithmetic is a cast, which then fails at run time on any row where the value is not a number. That is the single fact behind most of what the type cannot do, and it is the main reason a new column should be jsonb, which keeps the number a number.
  - text: The server stores the number as a number and the comparison is numeric
    why: The type has no types in it. The lesson reads the type of an extracted value and the answer is text, for every key in every row.
  - text: The comparison raises an error because the types do not match
    why: There is no error. A text value against an untyped literal resolves as text and gives an answer, which is worse than an error because it looks right.
  - text: The server casts the text to a number when the other side is a number
    why: An untyped literal takes the type of the other side, and the other side here is text, so the literal becomes text too.
```
```quiz
id: hc-q2
question: A literal is written with the same key twice and with one value as a bare NULL. What comes back?
options:
  - text: The first of the two duplicates, and a key that exists with a null value
    correct: true
    explain: Both are quiet. A duplicate key keeps the first and raises nothing, so a map built by string concatenation can silently lose a pair. A value written as a bare NULL is a real null, and the key is still present, so asking whether the key exists says yes while reading it gives nothing. Those are two distinct questions and this type answers them separately, which a nullable text column cannot.
  - text: An error for the duplicate, and the key dropped for the null
    why: Neither happens. The lesson writes both in one literal and gets a value back with no message at all.
  - text: The last of the two duplicates, and a key that does not exist
    why: The first one wins, and the key with a null value is still there, which the key existence operator confirms in the same row of output.
  - text: Both duplicates, since an hstore is a list of pairs rather than a map
    why: It is a set of pairs with unique keys, and the lesson shows the stored value holding one.
```
```quiz
id: hc-q3
question: The same two thousand flat maps are stored once as hstore and once as jsonb. What did the measurement say about size?
options:
  - text: Exactly the same number of bytes, so size is not a reason to choose either one
    correct: true
    explain: Both tables came to 172032 bytes. For a flat map of short text keys and short text values there is nothing to choose between the two on disk, which removes the argument people usually make for keeping hstore. What is left is that jsonb nests, keeps types, has a path language and needs nothing installed, against seventeen operators for hstore and twenty four for jsonb with eighty one jsonb functions in the server beside them.
  - text: hstore was substantially smaller, which is the reason to prefer it for flat data
    why: The two numbers printed in the lesson are identical. That claim is the common one and the measurement does not support it.
  - text: jsonb was smaller because it stores keys once per table
    why: Neither type does that. Every row holds its own keys in both.
  - text: The comparison cannot be made because the cast loses information
    why: The cast from hstore to jsonb is one of the three the extension installs and it is exact for flat text maps.
```
```quiz
id: hc-q4
question: One query asks whether the map contains a colour pair and another reads the colour key out and compares it. Which index serves which?
options:
  - text: The GIN index over the whole column serves the containment question, and only an index on the extracted expression serves the comparison
    correct: true
    explain: Reading a value out with the arrow is a function call on the column, so the GIN index over every key and pair cannot help and the plan is a sequential scan until an index on that one expression exists. The trade is the point. One GIN index answers questions about any key in any row, and an expression index answers questions about one key and nothing else, and in the lesson the GIN index was forty kilobytes against thirty two for the expression index.
  - text: The GIN index serves both, since it holds every key and every value
    why: The lesson measures it. With the GIN index in place the extraction query is still a sequential scan removing fifteen hundred rows.
  - text: The expression index serves both, since containment is the same question
    why: Containment can ask about any key, and an index on one extracted key has nothing to offer for a different key.
  - text: Neither can be indexed, because the keys are not known in advance
    why: Both are indexed in the lesson, and the two plans that result are printed side by side.
```
```quiz
id: hc-q5
question: A GiST index on the hstore column answers a containment query by returning two hundred and forty index rows, of which two hundred are thrown away. Why?
options:
  - text: GiST stores a lossy signature of the map, so every index match is a candidate the server has to check against the row
    correct: true
    explain: Forty rows were the answer. The recheck line in the plan is the index telling you it cannot be sure, which is what a signature means, and it is why the GIN class is the one to use for this type since GIN stores the keys and the pairs themselves and is exact. The GiST class exists for the cases GIN cannot serve rather than as an alternative for this one.
  - text: The index was built before the table was analyzed, so its statistics are stale
    why: Statistics change which plan is chosen, not whether an index match is exact. The recheck is a property of the access method.
  - text: Two hundred rows were deleted and the index still held their entries
    why: Nothing was deleted. The table holds two thousand live rows and forty of them match.
  - text: The containment operator is not supported by that operator class, so the server filtered afterwards
    why: It is supported, and the plan shows it as the index condition rather than as a filter.
```
```quiz
id: hc-q6
question: A migration needs to turn a jsonb column into an hstore column. What does the cast do?
options:
  - text: There is no cast in that direction at all, so the object has to be taken apart into two arrays
    correct: true
    explain: The extension installs three casts and two of them go out, to json and to jsonb, with one coming in from an array of text. Asking for the jsonb to hstore cast is an error whose hint does not help, because there is no path. The way across is to build parallel arrays of keys and values from the object, which works for a flat object of scalars and loses anything nested, and that loss is the honest summary of the difference between the two types.
  - text: The cast works and nested objects are stored as text
    why: There is no such cast. Storing a JSON document as the text of a value is something you can do by hand, and the lesson does it to show why it is a bad idea.
  - text: The cast works but silently drops keys whose values are not strings
    why: Nothing silent happens because nothing happens. The statement is an error about the types.
  - text: The cast requires the loose conversion function to be applied first
    why: That function converts in the other direction, from hstore to json, and makes values that parse as numbers into numbers.
```
```quiz
id: hc-q7
question: A table has a citext column and a text column holding the same names in different cases. A query compares the two columns and finds none of the two thousand rows. Why?
options:
  - text: The only equality operator involving citext has citext on both sides, so the comparison resolves in text through an implicit cast
    correct: true
    explain: The catalogue has exactly one row for it. With a real text value on the other side there is no citext equality to choose, so the parser resolves the whole comparison as text and gives a case sensitive answer with no error, no warning and no notice. Casting either side to citext finds all two thousand. The trap only appears when the other side is really text, which is to say a text column, a function result, or a parameter a driver sent as text, and a bare literal is fine because it takes the type of the other side.
  - text: The citext column stores a folded copy and the text column does not, so the bytes differ
    why: citext stores the value as written. The lesson prints it unchanged with its original length, since folding happens in the comparison.
  - text: Comparing two columns never uses the type's own operators, only the default ones
    why: Two citext columns compared with each other fold normally. It is the mixed pair that resolves in text.
  - text: The query needs an index on both columns before the citext comparison is used
    why: An index changes the plan, not which operator the parser chose.
```
```quiz
id: hc-q8
question: A prefix pattern on a citext column is a sequential scan even with a pattern operator class index built for it and sequential scans disabled. What does that mean for a table that needs case-insensitive equality and case-insensitive prefix search?
options:
  - text: It needs the citext column for equality and an expression index on a lowered text column for the patterns
    correct: true
    explain: A folding comparison gives a pattern no range bounds, so there is nothing for the index to turn into a range and the plan says it was not allowed a sequential scan and used one anyway. Equality and ordering on the same column do use the index, so it is patterns specifically. The lowered expression index with the pattern operator class gives real bounds, from the lowered prefix to the next value, so the arrangement citext was meant to replace wins outright on this one question.
  - text: It needs a GIN index, since that is what serves pattern queries
    why: The citext extension installs no GIN class, and a GIN index on a plain string serves patterns only with the trigram extension, which is a different kind of index for a different question.
  - text: It needs the pattern written with the explicit case-insensitive operator instead
    why: That operator on a citext column has the same problem, and on a text column it is what the lowered expression index exists to replace.
  - text: It needs the table clustered on the citext index
    why: Clustering changes the physical order of rows, not whether the pattern comparison can produce index bounds.
```
```quiz
id: hc-q9
question: A new column needs case-insensitive equality, a unique constraint and an index scan rather than a bitmap scan. Which route gives all three with nothing to install?
options:
  - text: A text column with a nondeterministic ICU collation at strength level two
    correct: true
    explain: The lesson measures all three. Equality folds, the plan is an index scan on the ordinary btree index, and a unique index refuses the second spelling with a duplicate key error. Nondeterministic means the server may call two different strings equal, which is what makes the folding possible. The strength is the extra thing citext cannot offer, since level two keeps accents and level one folds them as well, and the collation can also be overridden in one expression so a pattern index can spell out a different one.
  - text: A citext column, which is the only way to get a unique constraint across cases
    why: citext does give all three, and it is an extension to install, and it has no strength setting at all. In a database that already uses it there is no reason to change, but it is not the answer for a new column.
  - text: A text column with a unique index on the lowered value
    why: That gives the constraint and a bitmap scan on the expression, and every query has to write the lower call. Equality on the column itself still does not fold.
  - text: A text column with the database created in a case-insensitive locale
    why: A database collation can be nondeterministic only in the same way, and setting it for the whole database applies it to every comparison everywhere rather than to the one column that needs it.
```

```task
id: p-hc-hstore
title: "A column of keys and values, and the three ways to index it"
folder: /home/learner/lab/hc-hstore
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hc-hstore
  rm -f /home/learner/lab/hc-hstore/one.txt /home/learner/lab/hc-hstore/two.txt /home/learner/lab/hc-hstore/three.txt /home/learner/lab/hc-hstore/four.txt
  psql -w -d learner -q -c "drop table if exists hc_t1, hc_t2" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists hstore cascade" > /dev/null 2>&1
goal: |
  Install hstore, account for what the one statement added, learn the type on single
  values, and then put two thousand maps in a table and measure what each of the three
  access methods does with them. Drop everything at the end, including anything left from
  an earlier run.

  1. `one.txt` -- the two extensions with their default version and their trusted flag and
     whether each is installed, the objects the install added grouped by catalogue, the four
     operator classes with their access method and whether each is the default, and the
     three casts with their direction and context
  2. `two.txt` -- a map written by hand, one value read out with its type and a missing key,
     the order a three key literal is stored in, a duplicate key and a bare null value with
     the two readings that tell them apart, the keys and values as arrays with their type,
     the three other spellings of reading one value, a slice and a build from two arrays,
     the five operators that ask about keys and containment, and three that change a map
  3. `three.txt` -- one row of a table of two thousand, the four counts that compare reading
     a value against asking for containment, every key in use with how many rows hold it,
     the same row after a key is written by subscript, the average text length and the most
     keys and the distinct map count, and the size of the table beside the same data as jsonb
  4. `four.txt` -- five plans, which are the containment query with no index and with the GIN
     index, the extraction query with the GIN index and then with an expression index, and
     the containment query through a GiST index, then the size of the two indexes left and
     the counts that prove nothing is left behind
hints:
  - 'Every value in an hstore is text, so the type of an extracted value is worth printing.'
  - 'The objects an extension owns are the dependency rows that point at the extension.'
  - 'Vacuum and analyze the table before reading any plan or any size out of it.'
  - 'A plan file has to start with a line of your own, since a plan header is indented.'
solution: |
  cd /home/learner/lab/hc-hstore
  rm -f one.txt two.txt three.txt four.txt
  psql -w -d learner -q -tA -F '|' -c "select name, default_version, trusted, a.installed_version is null as not_installed from pg_available_extensions a join pg_available_extension_versions v using (name) where name in ('citext', 'hstore') and v.version = a.default_version order by name" > one.txt
  psql -w -d learner -q -c "create extension hstore"
  psql -w -d learner -q -tA -F '|' -c "select classid::regclass as catalogue, count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') group by 1 order by 2 desc" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select opcname, amname, opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_opclass'::regclass) order by 1" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select format_type(castsource, null) as from_type, format_type(casttarget, null) as to_type, castcontext from pg_cast where oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'hstore') and classid = 'pg_cast'::regclass) order by 1, 2" >> one.txt
  psql -w -d learner -q -tA -c "select 'a=>1, b=>2'::hstore as written_by_hand" > two.txt
  psql -w -d learner -q -tA -F '|' -c "select 'a=>1, b=>2'::hstore -> 'a' as one_value, pg_typeof('a=>1'::hstore -> 'a')::text as value_type, ('a=>1'::hstore -> 'nosuch') is null as missing_key" >> two.txt
  psql -w -d learner -q -tA -c "select 'b=>2, a=>1, cc=>3'::hstore as order_as_stored" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select 'a=>1, a=>2'::hstore as duplicate_key, 'a=>NULL'::hstore as null_value, ('a=>NULL'::hstore -> 'a') is null as value_is_null, 'a=>NULL'::hstore ? 'a' as key_still_there" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select akeys('a=>1, b=>2'::hstore)::text as keys, avals('a=>1, b=>2'::hstore)::text as values, pg_typeof(avals('a=>1'::hstore))::text as values_type" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select ('a=>1, b=>2'::hstore)['a'] as subscripted, (%%'a=>1, b=>2'::hstore)::text as as_flat_array, (%#'a=>1, b=>2'::hstore)::text as as_matrix" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select slice('a=>1, b=>2, c=>3'::hstore, array['a', 'c'])::text as sliced, hstore(array['a', 'b'], array['1', '2'])::text as from_two_arrays" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select 'a=>1, b=>2'::hstore ? 'a' as has_a, 'a=>1, b=>2'::hstore ?& array['a', 'b'] as has_both, 'a=>1, b=>2'::hstore ?| array['a', 'z'] as has_either, 'a=>1, b=>2'::hstore @> 'a=>1' as contains, 'a=>1'::hstore <@ 'a=>1, b=>2'::hstore as contained_by" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select ('a=>1, b=>2'::hstore - 'a'::text)::text as minus_key, ('a=>1, b=>2'::hstore - 'a=>1'::hstore)::text as minus_pairs, ('a=>1'::hstore || 'a=>9'::hstore)::text as right_wins" >> two.txt
  psql -w -d learner -q -c "create table hc_t1 (id int primary key, props hstore)"
  psql -w -d learner -q -c "insert into hc_t1 select g, ('colour=>' || (array['red', 'green', 'blue', 'grey'])[1 + g % 4] || ', size=>' || (g % 10) || ', tag=>t' || (g % 50))::hstore from generate_series(1, 2000) g"
  psql -w -d learner -q -c "vacuum (analyze) hc_t1"
  psql -w -d learner -q -tA -c "select props::text from hc_t1 where id = 7" > three.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t1 where props -> 'colour' = 'red') as by_value, (select count(*) from hc_t1 where props @> 'colour=>red') as by_contains, (select count(*) from hc_t1 where props ? 'colour') as has_key, (select count(*) from hc_t1 where props ? 'nosuch') as has_missing_key" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select key, count(*) as how_many from (select skeys(props) as key from hc_t1) z group by 1 order by 1" >> three.txt
  psql -w -d learner -q -c "update hc_t1 set props['note'] = 'written by subscript' where id = 7"
  psql -w -d learner -q -tA -c "select props::text from hc_t1 where id = 7" >> three.txt
  psql -w -d learner -q -c "update hc_t1 set props = props - 'note'::text where id = 7"
  psql -w -d learner -q -tA -F '|' -c "select avg(length(props::text))::int as average_text_length, max(array_length(akeys(props), 1)) as most_keys, count(distinct props) as distinct_maps from hc_t1" >> three.txt
  psql -w -d learner -q -c "create table hc_t2 as select id, hstore_to_jsonb(props) as props from hc_t1"
  psql -w -d learner -q -c "vacuum (analyze) hc_t2"
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('hc_t1') as hstore_bytes, pg_relation_size('hc_t2') as jsonb_bytes, pg_relation_size('hc_t2') > pg_relation_size('hc_t1') as jsonb_larger" >> three.txt
  echo "== contains with no index" > four.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props @> 'colour=>red'" 2>&1 | grep -v "Time:" >> four.txt
  psql -w -d learner -q -c "create index hc_i1 on hc_t1 using gin (props)"
  echo "== contains with the gin index" >> four.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props @> 'colour=>red'" 2>&1 | grep -v "Time:" >> four.txt
  echo "== extraction with the gin index" >> four.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props -> 'colour' = 'red'" 2>&1 | grep -v "Time:" >> four.txt
  psql -w -d learner -q -c "create index hc_i2 on hc_t1 ((props -> 'colour'))"
  echo "== extraction with the expression index" >> four.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props -> 'colour' = 'red'" 2>&1 | grep -v "Time:" >> four.txt
  psql -w -d learner -q -c "create index hc_i3 on hc_t1 using gist (props)"
  echo "== contains through the gist index" >> four.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t1 where props @> 'tag=>t7'" 2>&1 | grep -v "Time:" >> four.txt
  psql -w -d learner -q -c "drop index hc_i3"
  psql -w -d learner -q -tA -F '|' -c "select indexrelname, pg_relation_size(indexrelid) as bytes from pg_stat_user_indexes where relname = 'hc_t1' order by indexrelname" >> four.txt
  psql -w -d learner -q -c "drop table hc_t1, hc_t2"
  psql -w -d learner -q -c "drop extension hstore"
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_tables where schemaname = 'public' and tablename like 'hc#_%' escape '#') as tables_left, (select count(*) from pg_extension where extname = 'hstore') as extensions_left" >> four.txt
checks:
  - name: "what the statement added"
    run: cd /home/learner/lab/hc-hstore && test -s one.txt && cat one.txt
    expect: |
      citext|1.8|t|t
      hstore|1.8|t|t
      pg_proc|60
      pg_operator|20
      pg_type|4
      pg_opclass|4
      pg_opfamily|4
      pg_cast|3
      btree_hstore_ops|btree|t
      gin_hstore_ops|gin|t
      gist_hstore_ops|gist|t
      hash_hstore_ops|hash|t
      hstore|json|e
      hstore|jsonb|e
      text[]|hstore|e
  - name: "what a value is, and taking it apart"
    run: cd /home/learner/lab/hc-hstore && test -s two.txt && cat two.txt
    expect: |
      "a"=>"1", "b"=>"2"
      1|text|t
      "a"=>"1", "b"=>"2", "cc"=>"3"
      "a"=>"1"|"a"=>NULL|t|t
      {a,b}|{1,2}|text[]
      1|{a,1,b,2}|{{a,1},{b,2}}
      "a"=>"1", "c"=>"3"|"a"=>"1", "b"=>"2"
      t|t|t|t|t
      "b"=>"2"|"b"=>"2"|"a"=>"9"
  - name: "a table of two thousand"
    run: cd /home/learner/lab/hc-hstore && test -s three.txt && cat three.txt
    expect: |
      "tag"=>"t7", "size"=>"7", "colour"=>"grey"
      500|500|2000|0
      colour|2000
      size|2000
      tag|2000
      "tag"=>"t7", "note"=>"written by subscript", "size"=>"7", "colour"=>"grey"
      43|3|100
      172032|172032|f
  - name: "three ways to index it"
    run: cd /home/learner/lab/hc-hstore && test -s four.txt && cat four.txt
    expect: |
      == contains with no index
                         QUERY PLAN                   
      ------------------------------------------------
       Seq Scan on hc_t1 (actual rows=500.00 loops=1)
         Filter: (props @> '"colour"=>"red"'::hstore)
         Rows Removed by Filter: 1500
      (5 rows)

      == contains with the gin index
                                QUERY PLAN                           
      ---------------------------------------------------------------
       Bitmap Heap Scan on hc_t1 (actual rows=500.00 loops=1)
         Recheck Cond: (props @> '"colour"=>"red"'::hstore)
         Heap Blocks: exact=21
         ->  Bitmap Index Scan on hc_i1 (actual rows=500.00 loops=1)
               Index Cond: (props @> '"colour"=>"red"'::hstore)
               Index Searches: 1
      (8 rows)

      == extraction with the gin index
                           QUERY PLAN                      
      -----------------------------------------------------
       Seq Scan on hc_t1 (actual rows=500.00 loops=1)
         Filter: ((props -> 'colour'::text) = 'red'::text)
         Rows Removed by Filter: 1500
      (5 rows)

      == extraction with the expression index
                                QUERY PLAN                           
      ---------------------------------------------------------------
       Bitmap Heap Scan on hc_t1 (actual rows=500.00 loops=1)
         Recheck Cond: ((props -> 'colour'::text) = 'red'::text)
         Heap Blocks: exact=21
         ->  Bitmap Index Scan on hc_i2 (actual rows=500.00 loops=1)
               Index Cond: ((props -> 'colour'::text) = 'red'::text)
               Index Searches: 1
      (8 rows)

      == contains through the gist index
                                QUERY PLAN                           
      ---------------------------------------------------------------
       Bitmap Heap Scan on hc_t1 (actual rows=40.00 loops=1)
         Recheck Cond: (props @> '"tag"=>"t7"'::hstore)
         Rows Removed by Index Recheck: 200
         Heap Blocks: exact=21
         ->  Bitmap Index Scan on hc_i3 (actual rows=240.00 loops=1)
               Index Cond: (props @> '"tag"=>"t7"'::hstore)
               Index Searches: 1
      (9 rows)

      hc_i1|40960
      hc_i2|32768
      hc_t1_pkey|65536
      0|0
```

```task
id: p-hc-citext
title: "A text column that ignores case, and the two places it stops"
folder: /home/learner/lab/hc-citext
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hc-citext
  rm -f /home/learner/lab/hc-citext/one.txt /home/learner/lab/hc-citext/two.txt /home/learner/lab/hc-citext/three.txt /home/learner/lab/hc-citext/four.txt
  psql -w -d learner -q -c "drop table if exists hc_t3" > /dev/null 2>&1
  psql -w -d learner -q -c "drop extension if exists citext cascade" > /dev/null 2>&1
goal: |
  Install citext and find out exactly how much of the string machinery folds case.
  Then put it in a table beside a text column holding the same names, and find the two
  places where the folding silently stops. Drop everything at the end, including anything
  left from an earlier run.

  1. `one.txt` -- the objects the install added grouped by catalogue, the three operator
     classes, the catalogue row for the type, five comparison readings that separate the type
     from text, the value as printed with its length and the type two expressions return,
     the ordering reading against text with a distinct count, four values ordered, and the
     two accent readings
  2. `two.txt` -- the three counts that compare the citext column, the text column and the
     text column with a lower call, then four plans, which are the citext equality with no
     index and with one, and the lowered text query with a plain index on the column and then
     with an expression index, and the size of every index on the table
  3. `three.txt` -- the three counts that compare the two columns against each other, the
     three readings that show when a citext value stops folding, the catalogue row for the
     only equality operator involving the type, the three pattern counts, and three plans,
     which are the pattern on the citext column with sequential scans disabled, a greater
     than on the same column, and the same pattern through a lowered expression index
  4. `four.txt` -- what a unique index on the citext column says once two spellings of one
     name are in the table, what the same index on the text column does, the count that
     proves which of them was built, and the counts after clearing up
hints:
  - 'A citext value against something that is really text does not fold, which is one catalogue row.'
  - 'Disable sequential scans before concluding that an index cannot serve a query.'
  - 'The pattern operator class for the type is installed in the lesson and still cannot be used.'
  - 'Insert a third spelling of one name so the two unique indexes disagree about it.'
solution: |
  cd /home/learner/lab/hc-citext
  rm -f one.txt two.txt three.txt four.txt
  psql -w -d learner -q -c "create extension citext"
  psql -w -d learner -q -tA -F '|' -c "select classid::regclass as catalogue, count(*) as objects from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'citext') group by 1 order by 2 desc" > one.txt
  psql -w -d learner -q -tA -F '|' -c "select opcname, amname, opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.oid in (select objid from pg_depend where refclassid = 'pg_extension'::regclass and refobjid = (select oid from pg_extension where extname = 'citext') and classid = 'pg_opclass'::regclass) order by 1" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select typname, typlen, typstorage, typcategory from pg_type where typname = 'citext'" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select 'Pangolin'::citext = 'pangolin' as equal, 'Pangolin'::text = 'pangolin' as text_not_equal, 'Pangolin'::citext like 'pango%' as like_prefix, 'Pangolin'::text like 'pango%' as text_like, 'Pangolin'::citext ~ '^pan' as regex_anchored" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select 'Pangolin'::citext as printed_as_written, length('Pangolin'::citext) as length, pg_typeof(lower('Pangolin'::citext))::text as lower_returns, pg_typeof('Pangolin'::citext || 'x')::text as concat_returns" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select 'a'::citext < 'B'::citext as a_before_big_b, 'a'::text < 'B'::text as text_order, count(distinct x) as distinct_of_three from (values ('A'::citext), ('a'), ('b')) v(x)" >> one.txt
  psql -w -d learner -q -tA -c "select x from (values ('b'::citext), ('A'), ('a'), ('B')) v(x) order by x, x::text" >> one.txt
  psql -w -d learner -q -tA -F '|' -c "select 'cafe'::citext = U&'caf\00E9'::citext as accent_folded, length(U&'caf\00E9'::citext) as accented_length" >> one.txt
  psql -w -d learner -q -c "create table hc_t3 (id int primary key, name citext, plain text)"
  psql -w -d learner -q -c "insert into hc_t3 select g, 'Name' || g, 'NAME' || g from generate_series(1, 2000) g"
  psql -w -d learner -q -c "vacuum (analyze) hc_t3"
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t3 where name = 'name7') as citext_match, (select count(*) from hc_t3 where plain = 'name7') as text_match, (select count(*) from hc_t3 where lower(plain) = 'name7') as text_lowered" > two.txt
  echo "== citext equality with no index" >> two.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where name = 'name7'" 2>&1 | grep -v "Time:" >> two.txt
  psql -w -d learner -q -c "create index hc_i4 on hc_t3 (name)"
  echo "== citext equality with the index" >> two.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where name = 'name7'" 2>&1 | grep -v "Time:" >> two.txt
  psql -w -d learner -q -c "create index hc_i5 on hc_t3 (plain)"
  echo "== the lowered text column with a plain index on it" >> two.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where lower(plain) = 'name7'" 2>&1 | grep -v "Time:" >> two.txt
  psql -w -d learner -q -c "create index hc_i6 on hc_t3 (lower(plain))"
  echo "== the same query with the expression index" >> two.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where lower(plain) = 'name7'" 2>&1 | grep -v "Time:" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select indexrelname, pg_relation_size(indexrelid) as bytes from pg_stat_user_indexes where relname = 'hc_t3' order by indexrelname" >> two.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t3 where name = plain) as column_against_column, (select count(*) from hc_t3 where name = plain::citext) as cast_to_citext, (select count(*) from hc_t3 where name::text = plain) as cast_to_text" > three.txt
  psql -w -d learner -q -tA -F '|' -c "select 'Name7'::citext = 'name7'::text as against_a_text_value, 'Name7'::citext = 'name7'::citext as against_a_citext_value, 'Name7'::citext = 'name7' as against_a_literal" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select oprname, format_type(oprleft, null) as left_type, format_type(oprright, null) as right_type from pg_operator where oprname = '=' and (format_type(oprleft, null) = 'citext' or format_type(oprright, null) = 'citext') order by 2, 3" >> three.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t3 where name like 'Name7%') as citext_like, (select count(*) from hc_t3 where plain like 'Name7%') as text_like, (select count(*) from hc_t3 where plain ilike 'Name7%') as text_ilike" >> three.txt
  psql -w -d learner -q -c "create index hc_i7 on hc_t3 (name citext_pattern_ops)"
  echo "== the pattern on the citext column with sequential scans disabled" >> three.txt
  psql -w -d learner -q -c "set enable_seqscan = off" -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where name like 'Name7%'" 2>&1 | grep -v "Time:" >> three.txt
  echo "== greater than on the same column" >> three.txt
  psql -w -d learner -q -c "set enable_seqscan = off" -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where name > 'Name7'" 2>&1 | grep -v "Time:" >> three.txt
  psql -w -d learner -q -c "create index hc_i9 on hc_t3 (lower(plain) text_pattern_ops)"
  echo "== the same pattern through the lowered expression index" >> three.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t3 where lower(plain) like 'name7%'" 2>&1 | grep -v "Time:" >> three.txt
  echo "== a unique index on the citext column" > four.txt
  psql -w -d learner -q -c "insert into hc_t3 values (3000, 'nAmE7', 'nAmE7')"
  psql -w -d learner -q -c "create unique index hc_i8 on hc_t3 (name)" >> four.txt 2>&1
  echo "== the same index on the text column" >> four.txt
  psql -w -d learner -q -c "create unique index hc_i8 on hc_t3 (plain)" >> four.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(*) as unique_indexes_built from pg_indexes where indexname = 'hc_i8'" >> four.txt
  psql -w -d learner -q -c "drop index hc_i8"
  psql -w -d learner -q -c "delete from hc_t3 where id = 3000"
  psql -w -d learner -q -c "drop table hc_t3"
  psql -w -d learner -q -c "drop extension citext"
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_tables where schemaname = 'public' and tablename like 'hc#_%' escape '#') as tables_left, (select count(*) from pg_extension where extname = 'citext') as extensions_left" >> four.txt
checks:
  - name: "what the type does"
    run: cd /home/learner/lab/hc-citext && test -s one.txt && cat one.txt
    expect: |
      pg_proc|47
      pg_operator|26
      pg_cast|8
      pg_opclass|3
      pg_opfamily|3
      pg_type|2
      citext_ops|btree|t
      citext_ops|hash|t
      citext_pattern_ops|btree|f
      citext|-1|x|S
      t|f|t|f|t
      Pangolin|8|text|text
      t|f|2
      A
      a
      B
      b
      f|4
  - name: "in a table, against the alternative"
    run: cd /home/learner/lab/hc-citext && test -s two.txt && cat two.txt
    expect: |
      1|0|1
      == citext equality with no index
                        QUERY PLAN                  
      ----------------------------------------------
       Seq Scan on hc_t3 (actual rows=1.00 loops=1)
         Filter: (name = 'name7'::citext)
         Rows Removed by Filter: 1999
      (5 rows)

      == citext equality with the index
                               QUERY PLAN                         
      ------------------------------------------------------------
       Index Scan using hc_i4 on hc_t3 (actual rows=1.00 loops=1)
         Index Cond: (name = 'name7'::citext)
         Index Searches: 1
      (5 rows)

      == the lowered text column with a plain index on it
                        QUERY PLAN                  
      ----------------------------------------------
       Seq Scan on hc_t3 (actual rows=1.00 loops=1)
         Filter: (lower(plain) = 'name7'::text)
         Rows Removed by Filter: 1999
      (5 rows)

      == the same query with the expression index
                               QUERY PLAN                          
      -------------------------------------------------------------
       Bitmap Heap Scan on hc_t3 (actual rows=1.00 loops=1)
         Recheck Cond: (lower(plain) = 'name7'::text)
         Heap Blocks: exact=1
         ->  Bitmap Index Scan on hc_i6 (actual rows=1.00 loops=1)
               Index Cond: (lower(plain) = 'name7'::text)
               Index Searches: 1
      (8 rows)

      hc_i4|73728
      hc_i5|73728
      hc_i6|73728
      hc_t3_pkey|65536
  - name: "the two traps"
    run: cd /home/learner/lab/hc-citext && test -s three.txt && cat three.txt
    expect: |
      0|2000|0
      f|t|t
      =|citext|citext
      111|0|111
      == the pattern on the citext column with sequential scans disabled
                         QUERY PLAN                   
      ------------------------------------------------
       Seq Scan on hc_t3 (actual rows=111.00 loops=1)
         Disabled: true
         Filter: (name ~~ 'Name7%'::citext)
         Rows Removed by Filter: 1889
      (6 rows)

      == greater than on the same column
                                QUERY PLAN                           
      ---------------------------------------------------------------
       Bitmap Heap Scan on hc_t3 (actual rows=332.00 loops=1)
         Recheck Cond: (name > 'Name7'::citext)
         Heap Blocks: exact=4
         ->  Bitmap Index Scan on hc_i4 (actual rows=332.00 loops=1)
               Index Cond: (name > 'Name7'::citext)
               Index Searches: 1
      (8 rows)

      == the same pattern through the lowered expression index
                                                QUERY PLAN                                          
      ----------------------------------------------------------------------------------------------
       Bitmap Heap Scan on hc_t3 (actual rows=111.00 loops=1)
         Filter: (lower(plain) ~~ 'name7%'::text)
         Heap Blocks: exact=3
         ->  Bitmap Index Scan on hc_i9 (actual rows=111.00 loops=1)
               Index Cond: ((lower(plain) ~>=~ 'name7'::text) AND (lower(plain) ~<~ 'name8'::text))
               Index Searches: 1
      (8 rows)
  - name: "uniqueness"
    run: cd /home/learner/lab/hc-citext && test -s four.txt && cat four.txt
    expect: |
      == a unique index on the citext column
      ERROR:  could not create unique index "hc_i8"
      DETAIL:  Key (name)=(Name7) is duplicated.
      == the same index on the text column
      1
      0|0
```

```task
id: p-hc-engines
title: "The modern route, and the same two questions in the other engines"
folder: /home/learner/lab/hc-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hc-engines
  rm -f /home/learner/lab/hc-engines/one.txt /home/learner/lab/hc-engines/two.txt /home/learner/lab/hc-engines/three.txt /home/learner/lab/hc-engines/four.txt
  rm -f /home/learner/lab/hc-engines/hc.db
  psql -w -d learner -q -c "drop table if exists hc_t4" > /dev/null 2>&1
  psql -w -d learner -q -c "drop collation if exists hc_ci" > /dev/null 2>&1
  psql -w -d learner -q -c "drop collation if exists hc_ai" > /dev/null 2>&1
  mysql --default-character-set=utf8mb4 learner -e "drop table if exists hc_t1, hc_t2" > /dev/null 2>&1
goal: |
  Everything citext does can be had from a nondeterministic collation with nothing
  installed. Build that, then ask both of this lesson questions of MySQL and of SQLite,
  where the answers are a default and a built in collation rather than an extension. Drop
  everything at the end, including anything left from an earlier run.

  1. `one.txt` -- the catalogue row for a nondeterministic ICU collation, the three counts
     that show equality and the pattern folding, the plan for equality, the plan for the
     pattern with sequential scans disabled, the definition of an index that spells out a
     different collation with the plan that uses it, what a unique index says about a second
     spelling, and the three readings that separate the two strength levels
  2. `two.txt` -- in MySQL, the connection and database collation, four comparison readings,
     the collation count for one character set split three ways, the two accent readings, the
     collation of two columns of the same type, the four counts over two thousand rows, and
     four plans which are equality, a pattern, a lowered column and the case sensitive operator
  3. `three.txt` -- in MySQL, one JSON value extracted and unquoted with the type of a number,
     the count that matches every row, the plan that reads all of them, the plan once a stored
     generated column and an index exist, and the count that shows the generated column folds
     case as well
  4. `four.txt` -- in SQLite, the three counts that compare a plain column, a column declared
     with the folding collation and a per-comparison override, the three readings that separate
     the pattern operator from glob, the accent reading, four query plans, one JSON reading
     with the function count, and then the counts and the listing that prove nothing is left in
     any of the three engines
hints:
  - 'Nondeterministic means the server may call two different strings equal, which is what makes folding possible.'
  - 'A collation can be overridden in one expression, which is how a pattern index gets usable bounds.'
  - 'Pin the character set on every MySQL statement or a collation clause on a literal is refused.'
  - 'Raise the recursion depth in the same statement list as the insert that needs it.'
solution: |
  cd /home/learner/lab/hc-engines
  rm -f one.txt two.txt three.txt four.txt hc.db
  psql -w -d learner -q -c "create collation hc_ci (provider = icu, locale = 'und-u-ks-level2', deterministic = false)"
  psql -w -d learner -q -tA -F '|' -c "select collname, collprovider, collisdeterministic, colllocale from pg_collation where collname = 'hc_ci'" > one.txt
  psql -w -d learner -q -c "create table hc_t4 (id int primary key, name text collate hc_ci)"
  psql -w -d learner -q -c "insert into hc_t4 select g, 'Name' || g from generate_series(1, 2000) g"
  psql -w -d learner -q -c "create index hc_ia on hc_t4 (name)"
  psql -w -d learner -q -c "vacuum (analyze) hc_t4"
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from hc_t4 where name = 'name7') as folded, (select count(*) from hc_t4 where name = 'NAME7') as also_folded, (select count(*) from hc_t4 where name like 'name7%') as like_folded" >> one.txt
  echo "== equality on the folding column" >> one.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t4 where name = 'name7'" 2>&1 | grep -v "Time:" >> one.txt
  echo "== the pattern with sequential scans disabled" >> one.txt
  psql -w -d learner -q -c "set enable_seqscan = off" -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t4 where name like 'name7%'" 2>&1 | grep -v "Time:" >> one.txt
  psql -w -d learner -q -c "create index hc_ic on hc_t4 ((name collate \"C\") text_pattern_ops)"
  psql -w -d learner -q -tA -c "select indexdef from pg_indexes where indexname = 'hc_ic'" >> one.txt
  echo "== the pattern with the collation spelled out" >> one.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from hc_t4 where (name collate \"C\") like 'Name7%'" 2>&1 | grep -v "Time:" >> one.txt
  psql -w -d learner -q -c "create unique index hc_ib on hc_t4 (name)"
  psql -w -d learner -q -c "insert into hc_t4 values (3000, 'NAME7')" >> one.txt 2>&1
  psql -w -d learner -q -c "create collation hc_ai (provider = icu, locale = 'und-u-ks-level1', deterministic = false)"
  psql -w -d learner -q -tA -F '|' -c "select 'cafe' = U&'caf\00E9' collate hc_ci as level2_keeps_accents, 'cafe' = U&'caf\00E9' collate hc_ai as level1_folds_them, 'Cafe' = 'cafe' collate hc_ai as and_case" >> one.txt
  psql -w -d learner -q -c "drop collation hc_ai"
  psql -w -d learner -q -c "drop table hc_t4"
  psql -w -d learner -q -c "drop collation hc_ci"
  mysql --default-character-set=utf8mb4 learner -t -e "select @@collation_connection as connection_collation, @@collation_database as database_collation" > two.txt
  mysql --default-character-set=utf8mb4 learner -t -e "select 'Pangolin' = 'pangolin' as folds_by_default, 'Pangolin' like 'pango%' as like_folds, 'Pangolin' = 'pangolin' collate utf8mb4_0900_as_cs as as_cs, 'Pangolin' = 'pangolin' collate utf8mb4_bin as binary_collation" >> two.txt
  mysql --default-character-set=utf8mb4 learner -t -e "select count(*) as collations, sum(collation_name like '%\_ci') as case_insensitive, sum(collation_name like '%\_cs') as case_sensitive, sum(collation_name like '%\_bin') as binary_ones from information_schema.collations where character_set_name = 'utf8mb4'" >> two.txt
  mysql --default-character-set=utf8mb4 learner -t -e "select convert(unhex('636166c3a9') using utf8mb4) = 'cafe' collate utf8mb4_0900_ai_ci as default_folds_accents, convert(unhex('636166c3a9') using utf8mb4) = 'cafe' collate utf8mb4_0900_as_cs as as_cs_does_not" >> two.txt
  mysql --default-character-set=utf8mb4 learner -e "create table hc_t1 (id int primary key, name varchar(40), strict_name varchar(40) collate utf8mb4_0900_as_cs)"
  mysql --default-character-set=utf8mb4 learner -e "set session cte_max_recursion_depth = 5000; insert into hc_t1 select g, concat('Name', g), concat('Name', g) from (with recursive s(g) as (select 1 union all select g + 1 from s where g < 2000) select g from s) z"
  mysql --default-character-set=utf8mb4 learner -t -e "select column_name, collation_name from information_schema.columns where table_schema = 'learner' and table_name = 'hc_t1' and data_type = 'varchar' order by column_name" >> two.txt
  mysql --default-character-set=utf8mb4 learner -t -e "select (select count(*) from hc_t1 where name = 'name7') as default_column, (select count(*) from hc_t1 where strict_name = 'name7') as strict_column, (select count(*) from hc_t1 where binary name = 'Name7') as binary_operator, (select count(*) from hc_t1 where name like 'name7%') as like_folded" >> two.txt
  mysql --default-character-set=utf8mb4 learner -e "create index hc_i1 on hc_t1 (name)"
  mysql --default-character-set=utf8mb4 learner -e "analyze table hc_t1" > /dev/null
  mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t1 where name = 'name7'" | cut -f5,6,7,12 >> two.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t1 where name like 'name7%'" | cut -f5,6,7,12 >> two.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t1 where lower(name) = 'name7'" | cut -f5,6,7,12 >> two.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t1 where binary name = 'Name7'" | cut -f5,6,7,12 >> two.txt
  mysql --default-character-set=utf8mb4 learner -e "drop table hc_t1"
  mysql --default-character-set=utf8mb4 learner -e "create table hc_t2 (id int primary key, props json)"
  mysql --default-character-set=utf8mb4 learner -e "set session cte_max_recursion_depth = 5000; insert into hc_t2 select g, json_object('colour', 'red', 'size', g % 10) from (with recursive s(g) as (select 1 union all select g + 1 from s where g < 2000) select g from s) z"
  mysql --default-character-set=utf8mb4 learner -t -e "select json_extract(props, '$.colour') as colour, json_unquote(json_extract(props, '$.colour')) as unquoted, json_type(json_extract(props, '$.size')) as size_type from hc_t2 where id = 7" > three.txt
  mysql --default-character-set=utf8mb4 learner -t -e "select count(*) as n from hc_t2 where json_unquote(json_extract(props, '$.colour')) = 'red'" >> three.txt
  mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t2 where json_unquote(json_extract(props, '$.colour')) = 'red'" | cut -f5,6,7,12 >> three.txt
  mysql --default-character-set=utf8mb4 learner -e "alter table hc_t2 add column colour varchar(20) generated always as (json_unquote(json_extract(props, '$.colour'))) stored, add index (colour)"
  mysql --default-character-set=utf8mb4 learner -e "analyze table hc_t2" > /dev/null
  mysql --default-character-set=utf8mb4 learner -e "explain select id from hc_t2 where colour = 'red'" | cut -f5,6,7,12 >> three.txt
  mysql --default-character-set=utf8mb4 learner -t -e "select count(*) as still_folds from hc_t2 where colour = 'RED'" >> three.txt
  mysql --default-character-set=utf8mb4 learner -e "drop table hc_t2"
  sqlite3 hc.db "create table hc_t1 (id integer primary key, name text, ci_name text collate nocase)"
  sqlite3 hc.db "insert into hc_t1 select value, 'Name' || value, 'Name' || value from generate_series(1, 2000)"
  sqlite3 hc.db "select (select count(*) from hc_t1 where name = 'name7') as plain_column, (select count(*) from hc_t1 where ci_name = 'name7') as nocase_column, (select count(*) from hc_t1 where name = 'name7' collate nocase) as per_comparison" > four.txt
  sqlite3 hc.db "select (select count(*) from hc_t1 where name like 'name7%') as like_plain, (select count(*) from hc_t1 where name glob 'Name7*') as glob_plain, (select count(*) from hc_t1 where name glob 'name7*') as glob_lowered" >> four.txt
  sqlite3 hc.db "select 'cafe' = char(99, 97, 102, 233) collate nocase as nocase_folds_accents" >> four.txt
  sqlite3 hc.db "create index hc_i1 on hc_t1 (ci_name)"
  sqlite3 hc.db "explain query plan select id from hc_t1 where ci_name = 'name7'" >> four.txt
  sqlite3 hc.db "explain query plan select id from hc_t1 where ci_name like 'name7%'" >> four.txt
  sqlite3 hc.db "explain query plan select id from hc_t1 where name = 'name7' collate nocase" >> four.txt
  sqlite3 hc.db "create index hc_i2 on hc_t1 (name collate nocase)"
  sqlite3 hc.db "explain query plan select id from hc_t1 where name = 'name7' collate nocase" >> four.txt
  sqlite3 hc.db "select json_extract('{\"a\": 1, \"b\": \"x\"}', '$.a') as a, json_type('{\"a\": 1}', '$.a') as a_type, (select count(*) from pragma_function_list() where name like 'json%') as json_functions" >> four.txt
  sqlite3 hc.db "drop table hc_t1"
  rm -f /home/learner/lab/hc-engines/hc.db
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_tables where schemaname = 'public' and tablename like 'hc#_%' escape '#') as tables_left, (select count(*) from pg_collation where collname like 'hc#_%' escape '#') as collations_left" >> four.txt
  mysql --default-character-set=utf8mb4 learner -tN -e "select count(*) as mysql_tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'hc\_%'" >> four.txt
  ls /home/learner/lab/hc-engines/hc.db 2>&1 | sed 's/.*: //' >> four.txt
checks:
  - name: "a collation instead of a type"
    run: cd /home/learner/lab/hc-engines && test -s one.txt && cat one.txt
    expect: |
      hc_ci|i|f|und-u-ks-level2
      1|1|111
      == equality on the folding column
                               QUERY PLAN                         
      ------------------------------------------------------------
       Index Scan using hc_ia on hc_t4 (actual rows=1.00 loops=1)
         Index Cond: (name = 'name7'::text)
         Index Searches: 1
      (5 rows)

      == the pattern with sequential scans disabled
                         QUERY PLAN                   
      ------------------------------------------------
       Seq Scan on hc_t4 (actual rows=111.00 loops=1)
         Disabled: true
         Filter: (name ~~ 'name7%'::text)
         Rows Removed by Filter: 1889
      (6 rows)

      CREATE INDEX hc_ic ON public.hc_t4 USING btree (name COLLATE "C" text_pattern_ops)
      == the pattern with the collation spelled out
                                                QUERY PLAN                                          
      ----------------------------------------------------------------------------------------------
       Bitmap Heap Scan on hc_t4 (actual rows=111.00 loops=1)
         Filter: ((name)::text ~~ 'Name7%'::text)
         Heap Blocks: exact=3
         ->  Bitmap Index Scan on hc_ic (actual rows=111.00 loops=1)
               Index Cond: (((name)::text ~>=~ 'Name7'::text) AND ((name)::text ~<~ 'Name8'::text))
               Index Searches: 1
      (8 rows)

      ERROR:  duplicate key value violates unique constraint "hc_ib"
      DETAIL:  Key (name)=(NAME7) already exists.
      f|t|t
  - name: "the same question in MySQL"
    run: cd /home/learner/lab/hc-engines && test -s two.txt && cat two.txt
    expect: |
      +----------------------+--------------------+
      | connection_collation | database_collation |
      +----------------------+--------------------+
      | utf8mb4_0900_ai_ci   | utf8mb4_0900_ai_ci |
      +----------------------+--------------------+
      +------------------+------------+-------+------------------+
      | folds_by_default | like_folds | as_cs | binary_collation |
      +------------------+------------+-------+------------------+
      |                1 |          1 |     0 |                0 |
      +------------------+------------+-------+------------------+
      +------------+------------------+----------------+-------------+
      | collations | case_insensitive | case_sensitive | binary_ones |
      +------------+------------------+----------------+-------------+
      |         89 |               55 |             31 |           2 |
      +------------+------------------+----------------+-------------+
      +-----------------------+----------------+
      | default_folds_accents | as_cs_does_not |
      +-----------------------+----------------+
      |                     1 |              0 |
      +-----------------------+----------------+
      +-------------+--------------------+
      | COLUMN_NAME | COLLATION_NAME     |
      +-------------+--------------------+
      | name        | utf8mb4_0900_ai_ci |
      | strict_name | utf8mb4_0900_as_cs |
      +-------------+--------------------+
      +----------------+---------------+-----------------+-------------+
      | default_column | strict_column | binary_operator | like_folded |
      +----------------+---------------+-----------------+-------------+
      |              1 |             0 |               1 |         111 |
      +----------------+---------------+-----------------+-------------+
      type	possible_keys	key	Extra
      ref	hc_i1	hc_i1	Using index
      type	possible_keys	key	Extra
      range	hc_i1	hc_i1	Using where; Using index
      type	possible_keys	key	Extra
      index	NULL	hc_i1	Using where; Using index
      type	possible_keys	key	Extra
      index	NULL	hc_i1	Using where; Using index
  - name: "key and value in MySQL"
    run: cd /home/learner/lab/hc-engines && test -s three.txt && cat three.txt
    expect: |
      +--------+----------+-----------+
      | colour | unquoted | size_type |
      +--------+----------+-----------+
      | "red"  | red      | INTEGER   |
      +--------+----------+-----------+
      +------+
      | n    |
      +------+
      | 2000 |
      +------+
      type	possible_keys	key	Extra
      ALL	NULL	NULL	Using where
      type	possible_keys	key	Extra
      ref	colour	colour	Using index
      +-------------+
      | still_folds |
      +-------------+
      |        2000 |
      +-------------+
  - name: "and in SQLite"
    run: cd /home/learner/lab/hc-engines && test -s four.txt && cat four.txt
    expect: |
      0|1|1
      111|111|0
      0
      QUERY PLAN
      `--SEARCH hc_t1 USING COVERING INDEX hc_i1 (ci_name=?)
      QUERY PLAN
      `--SEARCH hc_t1 USING COVERING INDEX hc_i1 (ci_name>? AND ci_name<?)
      QUERY PLAN
      `--SCAN hc_t1
      QUERY PLAN
      `--SEARCH hc_t1 USING COVERING INDEX hc_i2 (name=?)
      1|integer|32
      0|0
      +---+
      | 0 |
      +---+
      No such file or directory
```
