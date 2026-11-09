---
id: gin-indexes
title: "GIN indexes"
summary: "A B-tree indexes a value. GIN indexes the parts of a value, one entry per distinct part with the list of rows holding it behind the entry, which is what makes it the index for arrays, for jsonb documents and for full text. This lesson puts a GIN index on a tag array and on a document, measures it against the B-tree that cannot answer the same question, works through the two jsonb operator classes and what the smaller one gives up, finds the three query shapes GIN will not serve, opens the pending list that makes writes cheap and reads occasionally slow, and ends on MySQL's multi-valued index and SQLite's one B-tree."
minutes: 55
objectives:
  - Build a GIN index on an array column and read the containment plan
  - Compare it with the B-tree on the same column, in size and in what it answers
  - Measure what the reversed containment condition costs
  - Choose between the two jsonb operator classes from the operators each serves
  - Name the query shapes a GIN index on a document will not serve
  - Read the pending list out of the metapage and clean it
sources:
  - title: "PostgreSQL GIN indexes"
    url: https://www.postgresql.org/docs/18/gin.html
  - title: "PostgreSQL jsonb indexing"
    url: https://www.postgresql.org/docs/18/datatype-json.html#JSON-INDEXING
resources:
  - kind: reference
    title: "PostgreSQL btree_gin"
    url: https://www.postgresql.org/docs/18/btree-gin.html
  - kind: reference
    title: "PostgreSQL pageinspect GIN functions"
    url: https://www.postgresql.org/docs/18/pageinspect.html#PAGEINSPECT-GIN-FUNCS
  - kind: reference
    title: "MySQL multi-valued indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-index.html#create-index-multi-valued
---

A B-tree indexes a value. Ask it for the rows where the column equals this, or is between these two, and it descends to the right place and walks. That model falls apart the moment the column holds a collection, because the question is no longer what does this column equal but what does this column contain, and a collection has no useful position in an ordering of collections.

GIN is the answer to that question, and the name says how. The G is generalised and the IN is inverted index: for every distinct element that appears anywhere in the column, the index keeps one entry, and behind that entry it keeps the list of rows the element appears in. Looking up one tag is one descent to that tag's entry and then a read of the list behind it. The list is called a posting list, and it is the reason a GIN index on a column of three-element arrays is not three times the size of a B-tree on the same column but a quarter of it.

Three types in core PostgreSQL have a default GIN operator class: arrays of any type, `jsonb`, and `tsvector`. The first two are this lesson. The third is the full-text search index and belongs with [[text-search]]. The trigram lesson later in this module adds a fourth.

## The table

Three hundred thousand rows, each with a tag array and a document.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists gn_t" -c "drop extension if exists btree_gin" -c "create table gn_t (id bigserial primary key, tags text[] not null, doc jsonb not null, status text not null) with (parallel_workers = 0)" -c "insert into gn_t (tags, doc, status) select array['t' || (g % 500), 't' || ((g / 7) % 500), 't' || ((g / 13) % 500)], jsonb_build_object('color', 'c' || (g % 200), 'size', (g % 5) + 1, 'labels', to_jsonb(array['t' || (g % 500), 't' || ((g / 7) % 500)])) || case when g % 1000 = 0 then '{\"rare\": true}'::jsonb else '{}'::jsonb end, case when g % 100 = 0 then 'archived' else 'active' end from generate_series(1, 300000) g" -c "analyze gn_t" -c "select count(*) || ' rows in ' || pg_size_pretty(pg_relation_size('gn_t')) from gn_t" -c "select tags::text as tags from gn_t where id = 42" -c "select doc::text as doc from gn_t where id = 42"
300000 rows in 49 MB
{t42,t6,t3}
{"size": 3, "color": "c42", "labels": ["t42", "t6"]}
```

Row 42 holds three tags and a document with a colour, a size and a copy of two of the tags. Every thousandth row also carries a key named `rare`, which the lesson uses later.

## Without an index

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from gn_t where tags @> array['t7']"; psql -tA -c "select count(*) || ' rows contain the tag' from gn_t where tags @> array['t7']"
Aggregate
  ->  Seq Scan on gn_t
        Filter: (tags @> '{t7}'::text[])
1813 rows contain the tag
```

A sequential scan and a filter, for eighteen hundred rows out of three hundred thousand. The containment operator is the one that asks whether the left array contains every element of the right one, and nothing in a plain table layout helps answer it.

## The B-tree that cannot help, and the GIN index that can

Arrays do have a B-tree operator class, so the obvious index builds without complaint. Build both and compare.

```console runnable
$ psql -q -c "create index gn_tb on gn_t (tags)" -c "create index gn_tg on gn_t using gin (tags)" -c "analyze gn_t"; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('gn_tb')) as btree, pg_size_pretty(pg_relation_size('gn_tg')) as gin"; psql -tAq -c "explain (costs off) select count(*) from gn_t where tags @> array['t7']"; psql -q -c "drop index gn_tb"
19 MB|4032 kB
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (tags @> '{t7}'::text[])
        ->  Bitmap Index Scan on gn_tg
              Index Cond: (tags @> '{t7}'::text[])
```

Nineteen megabytes against four. More to the point, the plan is the GIN index: the B-tree on an array column is sorted by whole arrays, which answers equality and ordering on the whole array and has nothing to say about containment. It was built, it is large, and this query walks past it.

The GIN index is smaller than the B-tree for the reason the introduction gave. Five hundred distinct tags appear across nine hundred thousand array elements, so the index has five hundred entries, each with a posting list naming the rows. The B-tree has three hundred thousand entries, each holding a whole array.

## The four array operators

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from gn_t where tags @> array['t7', 't13']" -c "explain (costs off) select count(*) from gn_t where tags && array['t7', 't13']" -c "explain (costs off) select count(*) from gn_t where tags <@ array['t7', 't13', 't21']" -c "explain (costs off) select count(*) from gn_t where tags = array['t7', 't13', 't21']"
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (tags @> '{t7,t13}'::text[])
        ->  Bitmap Index Scan on gn_tg
              Index Cond: (tags @> '{t7,t13}'::text[])
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (tags && '{t7,t13}'::text[])
        ->  Bitmap Index Scan on gn_tg
              Index Cond: (tags && '{t7,t13}'::text[])
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (tags <@ '{t7,t13,t21}'::text[])
        ->  Bitmap Index Scan on gn_tg
              Index Cond: (tags <@ '{t7,t13,t21}'::text[])
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (tags = '{t7,t13,t21}'::text[])
        ->  Bitmap Index Scan on gn_tg
              Index Cond: (tags = '{t7,t13,t21}'::text[])
```

Containment with two elements, overlap, containment in the other direction, and equality of whole arrays. All four are index conditions. The GIN array operator class implements exactly these four and nothing else, which the catalog confirms later in the lesson.

## What the reversed one costs

The four plans look alike. They are not alike, and the statistics view will say so. Reset the counters for the table, run a query, force the statistics to be written, and read how many index entries the scan returned.

```console runnable
$ psql -q -c "select pg_stat_reset_single_table_counters('gn_t'::regclass)" -c "select count(*) from gn_t where tags @> array['t7']" -c "select pg_stat_force_next_flush()" > /dev/null; psql -tAc "select idx_tup_read || ' index entries read for the containment' from pg_stat_user_indexes where indexrelname = 'gn_tg'"; psql -q -c "select pg_stat_reset_single_table_counters('gn_t'::regclass)" -c "select count(*) from gn_t where tags <@ array['t7', 't13', 't21']" -c "select pg_stat_force_next_flush()" > /dev/null; psql -tAc "select idx_tup_read || ' index entries read for the same condition reversed' from pg_stat_user_indexes where indexrelname = 'gn_tg'"
1813 index entries read for the containment
7203 index entries read for the same condition reversed
```

Eighteen hundred for the containment, seven thousand two hundred for the reverse. The containment asks which rows hold the tag `t7`, which is one entry and the posting list behind it. The reversed condition asks which rows hold nothing but tags drawn from a list of three, and there is no single entry that answers that, so the scan reads the posting lists of all three tags, assembles every row that holds any of them, and rechecks each one against the whole list. The work grows with the size of the list on the right, not with the number of rows that match.

That is worth knowing because the two operators look symmetrical in the query and are not symmetrical in the index.

## Three things it will not serve

```console runnable
$ psql -tAq -c "explain (costs off) select id from gn_t order by tags limit 5" -c "explain (costs off) select count(*) from gn_t where array_length(tags, 1) = 3" -c "explain (costs off) select count(*) from gn_t where tags[1] = 't7'"
Limit
  ->  Sort
        Sort Key: tags
        ->  Seq Scan on gn_t
Aggregate
  ->  Seq Scan on gn_t
        Filter: (array_length(tags, 1) = 3)
Aggregate
  ->  Seq Scan on gn_t
        Filter: (tags[1] = 't7'::text)
```

An ordering, a function of the array, and a subscript. The first is structural: there is no order in a posting list to walk. The second and third are the rule from [[indexes]], that a condition which applies anything to the indexed column is not a condition on the indexed value, and it applies here exactly as it applied to a B-tree.

## A document index

The same index type on the `jsonb` column, with the default operator class.

```console runnable
$ psql -q -c "create index gn_jb on gn_t using gin (doc)" -c "analyze gn_t"; psql -tAc "select pg_size_pretty(pg_relation_size('gn_jb')) as jsonb_ops"; psql -tAq -c "explain (costs off) select count(*) from gn_t where doc @> '{\"color\": \"c7\"}'" -c "explain (costs off) select count(*) from gn_t where doc ? 'rare'"; psql -tA -F'|' -c "select (select count(*) from gn_t where doc @> '{\"color\": \"c7\"}') as containment, (select count(*) from gn_t where doc ? 'rare') as key_exists"
4560 kB
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (doc @> '{"color": "c7"}'::jsonb)
        ->  Bitmap Index Scan on gn_jb
              Index Cond: (doc @> '{"color": "c7"}'::jsonb)
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (doc ? 'rare'::text)
        ->  Bitmap Index Scan on gn_jb
              Index Cond: (doc ? 'rare'::text)
1500|300
```

Four and a half megabytes, and two operators served. The containment operator asks whether the document on the left contains the one on the right, and the question mark operator asks whether a top-level key by that name exists. Fifteen hundred rows have the colour and three hundred have the rare key.

The default class is called `jsonb_ops`, and what it indexes is every key and every value in the document, separately. That is why it can answer a question about a key alone.

## The other operator class

```console runnable
$ psql -q -c "create index gn_jp on gn_t using gin (doc jsonb_path_ops)" -c "analyze gn_t"; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('gn_jb')) as jsonb_ops, pg_size_pretty(pg_relation_size('gn_jp')) as jsonb_path_ops"; psql -q -c "drop index gn_jb"; psql -tAq -c "explain (costs off) select count(*) from gn_t where doc @> '{\"color\": \"c7\"}'" -c "explain (costs off) select count(*) from gn_t where doc ? 'rare'"
4560 kB|3600 kB
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (doc @> '{"color": "c7"}'::jsonb)
        ->  Bitmap Index Scan on gn_jp
              Index Cond: (doc @> '{"color": "c7"}'::jsonb)
Aggregate
  ->  Seq Scan on gn_t
        Filter: (doc ? 'rare'::text)
```

Three and a half megabytes against four and a half, and then the cost of the difference: with only `jsonb_path_ops` on the table, the containment query still uses the index and the key-existence query falls back to a scan.

`jsonb_path_ops` stores one entry per path-and-value pair rather than one per key and one per value. There are fewer of them and they are more selective, so the index is smaller and a containment query over a deep path narrows faster. What it has no entry for is a key on its own, so the three operators that ask about keys cannot use it.

Choose by the queries: if everything is containment, `jsonb_path_ops`. If anything asks whether a key is present, the default. The operators themselves, and what each of them means, are [[json-and-documents]].

## The jsonpath operators

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from gn_t where doc @? '$.labels[*] ? (@ == \"t7\")'" -c "explain (costs off) select count(*) from gn_t where doc @@ '$.size == 5'"; psql -tA -F'|' -c "select (select count(*) from gn_t where doc @? '$.labels[*] ? (@ == \"t7\")') as jsonpath_exists, (select count(*) from gn_t where doc @@ '$.size == 5') as jsonpath_predicate"
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (doc @? '$."labels"[*]?(@ == "t7")'::jsonpath)
        ->  Bitmap Index Scan on gn_jp
              Index Cond: (doc @? '$."labels"[*]?(@ == "t7")'::jsonpath)
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: (doc @@ '($."size" == 5)'::jsonpath)
        ->  Bitmap Index Scan on gn_jp
              Index Cond: (doc @@ '($."size" == 5)'::jsonpath)
1202|60000
```

Both of the jsonpath operators are served by `jsonb_path_ops` as well. The first asks whether any value matched by the path exists, the second evaluates a path expression as a predicate. Twelve hundred rows have `t7` somewhere in their labels array, and sixty thousand have size five.

Notice what the plan printed back: the server parsed the path and printed its own normalised form with the keys quoted. That is the parsed form the index condition is matched against, exactly as it was for an expression index.

## The one shape it does not serve

Here is the query almost everybody writes against a document column, and it is the one a GIN index does not help with.

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from gn_t where doc->>'color' = 'c7'"; psql -q -c "create index gn_jc on gn_t ((doc->>'color'))" -c "analyze gn_t"; psql -tAq -c "explain (costs off) select count(*) from gn_t where doc->>'color' = 'c7'"; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('gn_jp')) as gin_on_the_document, pg_size_pretty(pg_relation_size('gn_jc')) as btree_on_one_key"
Aggregate
  ->  Seq Scan on gn_t
        Filter: ((doc ->> 'color'::text) = 'c7'::text)
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: ((doc ->> 'color'::text) = 'c7'::text)
        ->  Bitmap Index Scan on gn_jc
              Index Cond: ((doc ->> 'color'::text) = 'c7'::text)
3600 kB|2168 kB
```

An arrow is not a containment operator. It extracts a value, and the condition is then an equality between that extracted value and a constant, which is a condition on a function of the column. No GIN operator class has anything to say about it, and the answer is the expression index from [[indexes]]: a B-tree on the extracted value, which is smaller than the GIN index and answers this one question.

The general rule for a document column is that a GIN index serves the questions written with the containment and existence operators, and an arrow comparison needs a B-tree of its own.

## A second column

```console runnable
$ psql -c "create index gn_ts on gn_t using gin (tags, status)" 2>&1 | grep -E "^(ERROR|HINT)"; psql -q -c "create extension btree_gin" -c "create index gn_ts on gn_t using gin (tags, status)" -c "analyze gn_t"; psql -tAq -c "explain (costs off) select count(*) from gn_t where tags @> array['t7'] and status = 'archived'"; psql -tA -c "select count(*) || ' rows match both' from gn_t where tags @> array['t7'] and status = 'archived'"
ERROR:  data type text has no default operator class for access method "gin"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
Aggregate
  ->  Bitmap Heap Scan on gn_t
        Recheck Cond: ((tags @> '{t7}'::text[]) AND (status = 'archived'::text))
        ->  Bitmap Index Scan on gn_ts
              Index Cond: ((tags @> '{t7}'::text[]) AND (status = 'archived'::text))
47 rows match both
```

The first statement fails because `text` has no GIN operator class, which is the whole reason the `btree_gin` extension exists: it supplies GIN operator classes for the ordinary scalar types, so that a scalar column can sit in a GIN index beside an array or a document. With it installed the two-column index builds and both conditions become index conditions in one scan.

This is the way to combine a containment condition with an ordinary equality. The alternative, two separate indexes, leaves the server to build two bitmaps and intersect them, which works and costs more.

## The pending list

GIN has a problem a B-tree does not: inserting one row means touching one entry per distinct element in the new value, and each of those is somewhere else in the index. For a document with twenty keys that is twenty scattered page updates for one insert.

The answer is a list of pending entries at the front of the index, written sequentially and merged into the index later. The metapage counts it.

```console runnable
$ psql -tA -F'|' -c "select n_pending_pages, n_pending_tuples, n_entries, n_total_pages from gin_metapage_info(get_raw_page('gn_tg', 0))"; psql -q -c "insert into gn_t (tags, doc, status) select array['t' || (g % 500)], '{\"color\": \"c0\"}'::jsonb, 'active' from generate_series(1, 20000) g"; psql -tA -F'|' -c "select n_pending_pages > 0 as the_list_is_not_empty, n_pending_tuples from gin_metapage_info(get_raw_page('gn_tg', 0))"
0|0|500|504
t|20000
```

Zero pending pages and five hundred entries before, and twenty thousand pending tuples after. Those twenty thousand entries are in the index in the sense that a query will find them, but they are in a list that has to be read linearly on every scan, which is why a GIN index can be measurably slower to read immediately after a bulk load and faster an hour later after autovacuum has merged the list.

## Cleaning it, and what an entry is

```console runnable
$ psql -tAc "select gin_clean_pending_list('gn_tg') || ' pages were moved out of the pending list'"; psql -tA -F'|' -c "select n_pending_pages, n_pending_tuples, n_entries from gin_metapage_info(get_raw_page('gn_tg', 0))"; psql -tAc "select count(distinct t) || ' distinct tags in the table' from gn_t, unnest(tags) t"
50 pages were moved out of the pending list
0|0|500
500 distinct tags in the table
```

Fifty pages moved out of the list, the counters back to zero, and the entry count unchanged at five hundred, which is the number of distinct tags in the table. That equality is the structure of the index in one line: one entry per distinct key, however many rows are behind it.

The merge happens on its own when the list passes `gin_pending_list_limit`, which is four megabytes by default, and during a vacuum. The function is there for the case where a bulk load has just finished and you would rather pay the merge now than on the next query. Setting `fastupdate = off` on the index turns the list off altogether, which makes writes slower and reads steady.

## The operators, from the catalog

```console runnable
$ psql -tA -F'|' -c "select opf.opfname, ao.amopstrategy, ao.amopopr::regoperator as operator from pg_amop ao join pg_opfamily opf on opf.oid = ao.amopfamily join pg_am am on am.oid = ao.amopmethod where am.amname = 'gin' and opf.opfname in ('array_ops', 'jsonb_ops', 'jsonb_path_ops') order by opf.opfname, ao.amopstrategy"
array_ops|1|&&(anyarray,anyarray)
array_ops|2|@>(anyarray,anyarray)
array_ops|3|<@(anyarray,anyarray)
array_ops|4|=(anyarray,anyarray)
jsonb_ops|7|@>(jsonb,jsonb)
jsonb_ops|9|?(jsonb,text)
jsonb_ops|10|?|(jsonb,text[])
jsonb_ops|11|?&(jsonb,text[])
jsonb_ops|15|@?(jsonb,jsonpath)
jsonb_ops|16|@@(jsonb,jsonpath)
jsonb_path_ops|7|@>(jsonb,jsonb)
jsonb_path_ops|15|@?(jsonb,jsonpath)
jsonb_path_ops|16|@@(jsonb,jsonpath)
```

Four strategies for arrays, six for the default jsonb class and three for the path one. The three the path class gives up are the three that ask about keys, and the two it keeps alongside containment are the jsonpath pair.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select indexrelid::regclass as index, am.amname as type, pg_size_pretty(pg_relation_size(indexrelid)) as size from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am am on am.oid = c.relam where i.indrelid = 'gn_t'::regclass order by i.indexrelid::regclass::text"; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('gn_t')) as table, pg_size_pretty(pg_indexes_size('gn_t')) as indexes"
gn_jc|btree|2304 kB
gn_jp|gin|4000 kB
gn_t_pkey|btree|7040 kB
gn_tg|gin|4432 kB
gn_ts|gin|5312 kB
51 MB|23 MB
```

Twenty-three megabytes of indexes over a fifty-one megabyte table, three of them GIN. The B-tree on one extracted key is the smallest thing on the table and answers the narrowest question, which is the trade in one line.

## MySQL

MySQL has no inverted index for JSON. What it has is the multi-valued index, which is an index on an expression that produces an array, with one index entry per element of that array.

```console runnable
$ mysql learner -N -B -e "drop table if exists gn_m; create table gn_m (id int primary key, doc json, key gn_m_mv ((cast(doc->'$.labels' as char(8) array)))) engine=InnoDB; set session cte_max_recursion_depth = 200000; insert into gn_m with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select n, json_object('color', concat('c', n % 200), 'labels', json_array(concat('t', n % 500), concat('t', (n div 7) % 500))) from s; select concat(count(*), ' rows') from gn_m"; mysql learner -N -B -e "select concat(index_name, ' is a ', index_type) from information_schema.statistics where table_name = 'gn_m'"
100000 rows
gn_m_mv is a BTREE
PRIMARY is a BTREE
```

A hundred thousand rows and an index the catalog calls a B-tree, because that is what it is: a B-tree whose entries are the individual elements, with several entries pointing at the same row. The effect is the same as a posting list read from the other end.

```console runnable
$ mysql learner -N -B -e "explain select count(*) from gn_m where 't7' member of (doc->'\$.labels')" | cut -f4,5,6,7; mysql learner -N -B -e "explain select count(*) from gn_m where json_contains(doc->'\$.labels', '[\"t7\"]')" | cut -f4,5,6,7; mysql learner -N -B -e "explain select count(*) from gn_m where json_overlaps(doc->'\$.labels', '[\"t7\", \"t13\"]')" | cut -f4,5,6,7; mysql learner -N -B -e "explain select count(*) from gn_m where doc->>'\$.color' = 'c7'" | cut -f4,5,6,7
NULL	ref	gn_m_mv	gn_m_mv
NULL	range	gn_m_mv	gn_m_mv
NULL	range	gn_m_mv	gn_m_mv
NULL	ALL	NULL	NULL
```

Three of the four queries use it. Membership is a `ref` lookup, and the two JSON functions come out as a range over the same index because the optimiser rewrites them into a list of values. The fourth is the arrow comparison, and it gets the same answer PostgreSQL gave: nothing, because the multi-valued index is on the labels array and not on the colour. The fix is the same too, an index on the extracted expression, which in MySQL is a functional index or a generated column.

The restrictions are worth knowing: one multi-valued index per table may be used per query, the cast has to name a type and a length, and the index cannot be a primary key or unique.

## SQLite

```console runnable
$ rm -f gn.db; sqlite3 gn.db "create table t (id integer primary key, doc text)"; sqlite3 gn.db "with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) insert into t select n, json_object('color', 'c' || (n % 200), 'labels', json_array('t' || (n % 500), 't' || ((n / 7) % 500))) from s"; sqlite3 gn.db "select count(*) || ' rows' from t"; sqlite3 gn.db "create index t_color on t (json_extract(doc, '\$.color'))"; sqlite3 gn.db "explain query plan select count(*) from t where json_extract(doc, '\$.color') = 'c7'" | tail -1; sqlite3 gn.db "explain query plan select count(*) from t where exists (select 1 from json_each(t.doc, '\$.labels') where value = 't7')"; sqlite3 gn.db "select count(*) || ' rows have the label' from t where exists (select 1 from json_each(t.doc, '\$.labels') where value = 't7')"; sqlite3 gn.db "select count(*) as a_module_called_gin from pragma_module_list where name = 'gin'"
100000 rows
`--SEARCH t USING INDEX t_color (<expr>=?)
QUERY PLAN
|--SCAN t
`--CORRELATED SCALAR SUBQUERY 1
   `--SCAN json_each VIRTUAL TABLE INDEX 3:
403 rows have the label
0
```

An expression index over the extracted colour works and is used, exactly as a PostgreSQL B-tree on the same expression would be. The array question has no index behind it at all: `json_each` turns the array into rows, the correlated subquery runs once per row of the table, and the plan says `SCAN t`, which is a scan of a hundred thousand rows with a JSON parse on each one.

There is no inverted index in SQLite other than FTS5, which is a full-text engine with its own virtual table rather than an index you add to a column. For a document column the practical answer in SQLite is to extract what you search on into a real column, or a generated one, and index that.

## What to take from this

GIN keeps one entry per distinct element with a posting list of rows behind it, which is why it is the index type for a column whose values have parts.

On an array column it is several times smaller than a B-tree on the same column, and it is the only one of the two that answers containment.

It serves four array operators and nothing else. An ordering, a function of the array and a subscript all fall back to a sequential scan.

The reversed containment operator reads the posting lists of every element on the right, so its cost grows with the condition rather than with the result.

For `jsonb` the default class indexes keys and values separately and serves six operators; `jsonb_path_ops` indexes path-and-value pairs, is smaller, and gives up the three that ask about keys.

An arrow comparison is not a containment query and no GIN index serves it. That one needs a B-tree on the expression.

A scalar column can join a GIN index only with `btree_gin` installed, which is what that extension is for.

Writes go to a pending list first, which makes them cheap and makes reads linear over that list until it is merged, by the limit, by a vacuum, or by hand.

MySQL's multi-valued index is a B-tree with one entry per array element and serves membership and the two JSON predicates; SQLite has no inverted index and needs the searched value extracted into a column of its own.

```quiz
id: gn-what-it-keeps
question: What does a GIN index keep for each distinct element it finds?
options:
  - text: "One entry, with a list of the rows that element appears in behind it"
    correct: true
    explain: "The list is a posting list, and it is why the index is smaller than the data it indexes."
  - text: "One entry per row the element appears in"
    explain: "That would be a B-tree over the elements. GIN groups them."
  - text: "A hash of the element and a row pointer"
    explain: "That is a hash index, which cannot answer anything about a collection."
  - text: "A bitmap over the pages the element appears on"
    explain: "The bitmap in a GIN plan is built at query time from the posting lists."
```

```quiz
id: gn-the-btree-on-an-array
question: A text array column has a B-tree index on it. Why does a containment query not use it?
options:
  - text: "The B-tree is ordered by whole arrays, which says nothing about what an array contains"
    correct: true
    explain: "It answers equality and ordering of whole arrays, and that is all it can offer."
  - text: "Arrays have no B-tree operator class"
    explain: "They do, which is why the index builds without complaint."
  - text: "The planner always prefers a sequential scan on an array column"
    explain: "It prefers the GIN index when there is one."
  - text: "The array is stored out of line and the index holds only a pointer"
    explain: "The index holds the array value; the problem is the ordering it imposes."
```

```quiz
id: gn-reversed
question: Why does the contained-by operator read more index entries than containment for the same array column?
options:
  - text: "It must read the posting list of every element on the right and recheck each candidate row"
    correct: true
    explain: "Its cost grows with the length of the list in the condition rather than with the result."
  - text: "It scans the whole index because it cannot use any entry"
    explain: "It does use entries, one per element of the condition."
  - text: "It is not an index condition at all"
    explain: "The plan shows it as one; it is simply more work."
  - text: "It rebuilds the posting lists in memory first"
    explain: "Nothing is rebuilt; the lists are read as they are."
```

```quiz
id: gn-jsonb-classes
question: What does jsonb_path_ops give up compared with the default jsonb operator class?
options:
  - text: "The three operators that ask whether a key is present"
    correct: true
    explain: "It has no entry for a key on its own, only for a path together with its value."
  - text: "The containment operator"
    explain: "Containment is the operator it is built for."
  - text: "The two jsonpath operators"
    explain: "It serves both of those."
  - text: "Nothing; it is the same index with a different name"
    explain: "It is smaller and serves three operators instead of six."
```

```quiz
id: gn-the-arrow
question: Which index serves a condition comparing an extracted JSON value with a constant?
options:
  - text: "A B-tree on the extraction expression"
    correct: true
    explain: "The condition is on a function of the column, so it needs an index on that function."
  - text: "A GIN index with the default operator class"
    explain: "No GIN operator class covers the extraction operators."
  - text: "A GIN index with jsonb_path_ops"
    explain: "That one serves even fewer operators than the default."
  - text: "Any GIN index, after an ANALYZE"
    explain: "Statistics change estimates, not which operators an access method implements."
```

```quiz
id: gn-btree-gin
question: What does the btree_gin extension provide?
options:
  - text: "GIN operator classes for ordinary scalar types, so a scalar column can join a GIN index"
    correct: true
    explain: "Without it a GIN index on a text or integer column is refused for want of an operator class."
  - text: "A B-tree that can answer containment queries"
    explain: "It works the other way round: it teaches GIN about scalars."
  - text: "Faster GIN builds"
    explain: "It adds operator classes and changes nothing about the build."
  - text: "A combined index structure that is part B-tree and part GIN"
    explain: "The index is an ordinary GIN index throughout."
```

```quiz
id: gn-pending
question: What is the pending list in a GIN index for?
options:
  - text: "Collecting new entries sequentially so that an insert does not touch one page per element"
    correct: true
    explain: "It trades scattered write work for a linear read until the list is merged."
  - text: "Holding entries for rows that are not yet visible"
    explain: "Visibility is a property of the row and lives in the table."
  - text: "Queueing index builds that could not take a lock"
    explain: "Nothing about locking is involved."
  - text: "Storing the entries that did not fit in a posting list"
    explain: "A posting list has no size at which it stops accepting entries."
```

```quiz
id: gn-pending-cost
question: A bulk load has just finished and queries against the GIN index are slower than they were. What is the most likely reason?
options:
  - text: "The new entries are still in the pending list, which every scan reads linearly"
    correct: true
    explain: "A vacuum, the size limit, or the cleaning function merges them and the reads recover."
  - text: "The index has become invalid"
    explain: "An invalid index would not be used at all."
  - text: "The statistics are out of date"
    explain: "That changes the plan rather than the speed of the same plan."
  - text: "The posting lists have to be rebuilt after every insert"
    explain: "They are updated in place, and the pending list exists so that they are not updated at once."
```

```quiz
id: gn-mysql
question: What is a MySQL multi-valued index?
options:
  - text: "A B-tree with one entry per element of an array produced by an expression"
    correct: true
    explain: "Several entries point at the same row, which gets the same effect from the other direction."
  - text: "An inverted index equivalent to GIN"
    explain: "MySQL has no inverted index for JSON; the catalog reports this one as a B-tree."
  - text: "An index that may hold several columns of different types"
    explain: "That is an ordinary multicolumn index."
  - text: "A full-text index over the JSON document"
    explain: "Full text is a separate index type with its own syntax."
```

```mistakes
- mistake: "Putting a B-tree on an array column and expecting containment to use it"
  why: "The statement succeeds, the index is large, and nothing says it will never be used."
  fix: "The B-tree orders whole arrays. Build a GIN index for containment and overlap, and check the plan."
- mistake: "Writing the containment condition the wrong way round"
  why: "The two operators are mirror images in the syntax and read the same in English."
  fix: "The left side is the column and the right side is what it must contain. The reversed form asks a different question and costs more."
- mistake: "Choosing jsonb_path_ops because it is smaller, then querying for a key"
  why: "The size saving is real and the restriction is one line in the documentation."
  fix: "Check which operators the queries use. Anything asking whether a key exists needs the default class."
- mistake: "Indexing a document column and then filtering with an arrow comparison"
  why: "The GIN index is on the column the condition mentions, so it looks like it should apply."
  fix: "An arrow extracts a value and the condition is on that function. Add a B-tree on the expression, which is smaller than the GIN index anyway."
- mistake: "Expecting a GIN index to supply an ordering"
  why: "Every B-tree in the course has done so."
  fix: "A posting list has no order to walk. An ORDER BY over a GIN-indexed column is a sort, and the plan will say so."
- mistake: "Adding a scalar column to a GIN index without btree_gin"
  why: "The statement looks like any other multicolumn index."
  fix: "The error names the type and the access method. Install btree_gin, which exists for exactly this."
- mistake: "Measuring GIN read performance straight after a bulk load"
  why: "The load has just finished and the index is there, so the measurement looks fair."
  fix: "The pending list is still full and every scan reads it linearly. Vacuum the table or call the cleaning function first."
- mistake: "Turning fastupdate off to make reads predictable without measuring the writes"
  why: "Steady read times are easy to want and the setting is one word."
  fix: "Every insert then touches one page per distinct element. Measure the write side on the real document shape before changing it."
- mistake: "Assuming a GIN index is useless because the query returns most of the table"
  why: "The selectivity rules from the B-tree module are fresh."
  fix: "They apply here too, but a GIN scan returns a bitmap, and the planner costs it as such. Read the plan rather than guessing from the fraction."
- mistake: "Indexing a jsonb column and leaving it at that"
  why: "One index covering the whole document feels complete."
  fix: "One GIN index covers containment and existence. Everything else, including sorting and range conditions on extracted values, needs its own index."
```

## Practice

```task
id: gn-containment-and-the-alternative
title: "The index that answers containment and the one that does not"
goal: |
  Put both index types on an array column and establish what each of them is worth.

  Work in `/home/learner/lab/gn-lab/one`. Create a table `xg_a` with a `bigserial` primary key `id` and a `text[]` column `tags`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where the tags are the two-element array of the letter `g` followed by `g % 300` and the letter `g` followed by `g / 7` modulo 300, then `analyze` the table. Create a B-tree `xg_a_b` on `(tags)` and a GIN index `xg_a_g` on `(tags)`.

  Write these four files in that folder:

  - `size.txt`, the word `smaller` if the GIN index is less than half the size of the B-tree and `not smaller` otherwise, decided by `pg_relation_size` in SQL.
  - `plans.txt`, three lines, the first line of the plan for the tags containing the single element `g9`, then for the tags overlapping the two elements `g9` and `g13`, then for the five rows with the lowest tags ordered by the tags, with leading spaces stripped.
  - `cond.txt`, the line of the first of those plans that begins with the words Index Cond, with leading spaces stripped.
  - `read.txt`, the word `more` if the reversed containment condition over the three elements `g9`, `g13` and `g21` read more index entries than the containment of `g9` alone, and `fewer` otherwise, decided from `idx_tup_read` in `pg_stat_user_indexes` after resetting the counters for the table and forcing the statistics to flush.

  Take every plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/gn-lab/one
setup: |
  mkdir -p /home/learner/lab/gn-lab/one
  rm -f /home/learner/lab/gn-lab/one/size.txt /home/learner/lab/gn-lab/one/plans.txt /home/learner/lab/gn-lab/one/cond.txt /home/learner/lab/gn-lab/one/read.txt
  psql -q -c "drop table if exists xg_a" 2>/dev/null
  true
hints:
  - "`pg_stat_reset_single_table_counters` takes the table as a regclass, and `pg_stat_force_next_flush` writes the counters out so another session can read them."
  - "A shell loop over the three conditions keeps the three plans in one command."
  - "Keep the two entry counts in shell variables and compare them with a `[` test."
checks:
  - name: "the GIN index is less than half the size"
    run: cat /home/learner/lab/gn-lab/one/size.txt
    expect: "smaller"
  - name: "containment and overlap use the index and the ordering does not"
    run: cat /home/learner/lab/gn-lab/one/plans.txt
    expect: |
      Bitmap Heap Scan on xg_a
      Bitmap Heap Scan on xg_a
      Limit
  - name: "the containment is an index condition"
    run: cat /home/learner/lab/gn-lab/one/cond.txt
    expect: "Index Cond: (tags @> '{g9}'::text[])"
  - name: "the reversed condition reads more entries"
    run: cat /home/learner/lab/gn-lab/one/read.txt
    expect: "more"
solution: |
  mkdir -p /home/learner/lab/gn-lab/one
  cd /home/learner/lab/gn-lab/one
  psql -q -c "create table xg_a (id bigserial primary key, tags text[] not null) with (parallel_workers = 0)" -c "insert into xg_a (tags) select array['g' || (g % 300), 'g' || ((g / 7) % 300)] from generate_series(1, 200000) g" -c "analyze xg_a" -c "create index xg_a_b on xg_a (tags)" -c "create index xg_a_g on xg_a using gin (tags)" -c "analyze xg_a"
  psql -tA -c "select case when pg_relation_size('xg_a_g') * 2 < pg_relation_size('xg_a_b') then 'smaller' else 'not smaller' end" > size.txt
  psql -q -c "drop index xg_a_b"
  for p in "tags @> array['g9']" "tags && array['g9', 'g13']" "true order by tags limit 5"; do psql -tAq -c "explain (costs off) select id from xg_a where $p" | sed -n '1p' | sed 's/^ *//'; done > plans.txt
  psql -tAq -c "explain (costs off) select id from xg_a where tags @> array['g9']" | grep "Index Cond" | head -1 | sed 's/^ *//' > cond.txt
  psql -q -c "select pg_stat_reset_single_table_counters('xg_a'::regclass)" -c "select count(*) from xg_a where tags @> array['g9']" -c "select pg_stat_force_next_flush()" > /dev/null
  A=$(psql -tAc "select idx_tup_read from pg_stat_user_indexes where indexrelname = 'xg_a_g'")
  psql -q -c "select pg_stat_reset_single_table_counters('xg_a'::regclass)" -c "select count(*) from xg_a where tags <@ array['g9', 'g13', 'g21']" -c "select pg_stat_force_next_flush()" > /dev/null
  B=$(psql -tAc "select idx_tup_read from pg_stat_user_indexes where indexrelname = 'xg_a_g'")
  if [ "$B" -gt "$A" ]; then echo more; else echo fewer; fi > read.txt
  cat size.txt plans.txt cond.txt read.txt
```

```task
id: gn-two-operator-classes
title: "Which document index to build"
goal: |
  Build both jsonb operator classes, measure them, and find the query each of them cannot serve.

  Work in `/home/learner/lab/gn-lab/two`. Create a table `xg_b` with a `bigserial` primary key `id` and a `jsonb` column `doc`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where the document has a key `color` holding the letter `k` followed by `g % 500` and a key `n` holding `g % 7`, with every five hundredth row also carrying a key `flag` holding true, then `analyze` the table. Create `xg_b_o` as a GIN index on `(doc)` and `xg_b_p` as a GIN index on `(doc jsonb_path_ops)`.

  Write these four files:

  - `size.txt`, the word `smaller` if the path-operator index is smaller than the default one and `not smaller` otherwise, decided by `pg_relation_size` in SQL.
  - `exists.txt`, two lines, the first line of the plan for the document having a key named `flag`, taken once with both indexes present and once after dropping `xg_b_o`, with leading spaces stripped.
  - `contain.txt`, the line naming the index in the plan for the document containing the colour `k9`, taken after that drop, with leading spaces and the arrow stripped.
  - `arrow.txt`, two lines, the number of plan lines containing the words Seq Scan for a condition comparing the extracted colour with `k9`, taken before and after creating a B-tree `xg_b_c` on that expression.

  Take every plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/gn-lab/two
setup: |
  mkdir -p /home/learner/lab/gn-lab/two
  rm -f /home/learner/lab/gn-lab/two/size.txt /home/learner/lab/gn-lab/two/exists.txt /home/learner/lab/gn-lab/two/contain.txt /home/learner/lab/gn-lab/two/arrow.txt
  psql -q -c "drop table if exists xg_b" 2>/dev/null
  true
hints:
  - "Two objects joined with the concatenation operator build the document, with an empty object for the rows that have no flag."
  - "`grep -c` exits non-zero when it counts nothing, so finish those commands with `|| true`."
  - "The line naming the index is the one containing the word Scan under the recheck, which `grep` on the index name will find."
checks:
  - name: "the path operator class is the smaller index"
    run: cat /home/learner/lab/gn-lab/two/size.txt
    expect: "smaller"
  - name: "key existence is served by one class and not the other"
    run: cat /home/learner/lab/gn-lab/two/exists.txt
    expect: |
      Bitmap Heap Scan on xg_b
      Seq Scan on xg_b
  - name: "containment is served by the path operator class"
    run: cat /home/learner/lab/gn-lab/two/contain.txt
    expect: "Bitmap Index Scan on xg_b_p"
  - name: "the arrow comparison needs an index of its own"
    run: cat /home/learner/lab/gn-lab/two/arrow.txt
    expect: |
      1
      0
solution: |
  mkdir -p /home/learner/lab/gn-lab/two
  cd /home/learner/lab/gn-lab/two
  psql -q -c "create table xg_b (id bigserial primary key, doc jsonb not null) with (parallel_workers = 0)" -c "insert into xg_b (doc) select jsonb_build_object('color', 'k' || (g % 500), 'n', g % 7) || case when g % 500 = 0 then '{\"flag\": true}'::jsonb else '{}'::jsonb end from generate_series(1, 200000) g" -c "analyze xg_b" -c "create index xg_b_o on xg_b using gin (doc)" -c "create index xg_b_p on xg_b using gin (doc jsonb_path_ops)" -c "analyze xg_b"
  psql -tA -c "select case when pg_relation_size('xg_b_p') < pg_relation_size('xg_b_o') then 'smaller' else 'not smaller' end" > size.txt
  psql -tAq -c "explain (costs off) select id from xg_b where doc ? 'flag'" | sed -n '1p' | sed 's/^ *//' > exists.txt
  psql -q -c "drop index xg_b_o"
  psql -tAq -c "explain (costs off) select id from xg_b where doc ? 'flag'" | sed -n '1p' | sed 's/^ *//' >> exists.txt
  psql -tAq -c "explain (costs off) select id from xg_b where doc @> '{\"color\": \"k9\"}'" | grep "xg_b_p" | head -1 | sed 's/^ *//; s/^-> *//' > contain.txt
  psql -tAq -c "explain (costs off) select id from xg_b where doc->>'color' = 'k9'" | grep -c "Seq Scan" > arrow.txt || true
  psql -q -c "create index xg_b_c on xg_b ((doc->>'color'))" -c "analyze xg_b"
  psql -tAq -c "explain (costs off) select id from xg_b where doc->>'color' = 'k9'" | grep -c "Seq Scan" >> arrow.txt || true
  cat size.txt exists.txt contain.txt arrow.txt
```

```task
id: gn-refusals-and-the-pending-list
title: "What it will not build, and the list in front of it"
goal: |
  Collect the two refusals, put a scalar column into a GIN index, and watch the pending list fill and empty.

  Work in `/home/learner/lab/gn-lab/three`. Create a table `xg_c` with a `bigserial` primary key `id`, a `text[]` column `tags` and a `text` column `status`, created `with (parallel_workers = 0)`. Fill it with 150,000 rows where the tags are the two-element array of the letter `h` followed by `g % 200` and the letter `h` followed by `g / 5` modulo 200, and the status is `archived` for every fiftieth row and `active` otherwise, then `analyze` the table. Create a GIN index `xg_c_g` on `(tags)`.

  Write these four files:

  - `refused.txt`, two lines, the error line from attempting a unique GIN index `xg_c_u` on `(tags)` and then a GIN index `xg_c_i` on `(tags) include (status)`. Keep only lines beginning with the word `ERROR`.
  - `both.txt`, the line beginning with the words Index Cond in the plan for the tags containing `h9` and the status being `archived`, after installing `btree_gin` and creating a GIN index `xg_c_ts` on `(tags, status)`, with leading spaces stripped.
  - `pending.txt`, two lines, whether the pending tuple count of `xg_c_g` is above zero after inserting 20,000 more rows, and then the pending tuple count after calling `gin_clean_pending_list` on that index.
  - `entries.txt`, the word `equal` if the entry count in the metapage of `xg_c_g` is the same as the number of distinct tags in the table and `not equal` otherwise.

  Read the metapage with `gin_metapage_info` over `get_raw_page`, and take the plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/gn-lab/three
setup: |
  mkdir -p /home/learner/lab/gn-lab/three
  rm -f /home/learner/lab/gn-lab/three/refused.txt /home/learner/lab/gn-lab/three/both.txt /home/learner/lab/gn-lab/three/pending.txt /home/learner/lab/gn-lab/three/entries.txt
  psql -q -c "drop table if exists xg_c" 2>/dev/null
  true
hints:
  - "psql writes the error to standard error, so redirect it with `2>&1` before the grep."
  - "`unnest` in the from list turns the arrays into rows that `count(distinct ...)` can work on."
  - "The metapage is page zero of the index."
checks:
  - name: "a unique GIN index and an included column are both refused"
    run: sed 's/.*does not support //' /home/learner/lab/gn-lab/three/refused.txt
    expect: |
      unique indexes
      included columns
  - name: "both conditions become one index condition"
    run: cat /home/learner/lab/gn-lab/three/both.txt
    expect: "Index Cond: ((tags @> '{h9}'::text[]) AND (status = 'archived'::text))"
  - name: "the pending list fills and empties"
    run: cat /home/learner/lab/gn-lab/three/pending.txt
    expect: |
      t
      0
  - name: "one entry per distinct tag"
    run: cat /home/learner/lab/gn-lab/three/entries.txt
    expect: "equal"
solution: |
  mkdir -p /home/learner/lab/gn-lab/three
  cd /home/learner/lab/gn-lab/three
  psql -q -c "create table xg_c (id bigserial primary key, tags text[] not null, status text not null) with (parallel_workers = 0)" -c "insert into xg_c (tags, status) select array['h' || (g % 200), 'h' || ((g / 5) % 200)], case when g % 50 = 0 then 'archived' else 'active' end from generate_series(1, 150000) g" -c "analyze xg_c" -c "create index xg_c_g on xg_c using gin (tags)"
  { psql -c "create unique index xg_c_u on xg_c using gin (tags)" 2>&1 | grep -E "^ERROR"
    psql -c "create index xg_c_i on xg_c using gin (tags) include (status)" 2>&1 | grep -E "^ERROR"
  } > refused.txt
  psql -q -c "create extension if not exists btree_gin" -c "create index xg_c_ts on xg_c using gin (tags, status)" -c "analyze xg_c"
  psql -tAq -c "explain (costs off) select id from xg_c where tags @> array['h9'] and status = 'archived'" | grep "Index Cond" | head -1 | sed 's/^ *//' > both.txt
  psql -q -c "insert into xg_c (tags, status) select array['h' || (g % 200)], 'active' from generate_series(1, 20000) g"
  psql -tAc "select n_pending_tuples > 0 from gin_metapage_info(get_raw_page('xg_c_g', 0))" > pending.txt
  psql -q -c "select gin_clean_pending_list('xg_c_g')" > /dev/null
  psql -tAc "select n_pending_tuples from gin_metapage_info(get_raw_page('xg_c_g', 0))" >> pending.txt
  psql -tAc "select case when (select n_entries from gin_metapage_info(get_raw_page('xg_c_g', 0))) = (select count(distinct t) from xg_c, unnest(tags) t) then 'equal' else 'not equal' end" > entries.txt
  cat refused.txt both.txt pending.txt entries.txt
```
