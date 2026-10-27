---
id: trigram-indexes
title: "Trigram indexes"
summary: "A pattern with a wildcard at the front fixes no prefix of the stored values, so no B-tree can narrow it. The pg_trgm extension answers it by indexing something else entirely: every three-character run of every value, so that a pattern can be broken into the same runs and looked up. The same index answers case-insensitive patterns, regular expressions, and how alike are these two strings, which is a question no other index type in this course can be asked at all."
minutes: 55
objectives:
  - Install pg_trgm and read the trigrams of a string
  - Index a text column with gin_trgm_ops and serve a pattern with a leading wildcard
  - Serve a case-insensitive pattern and a regular expression from the same index
  - Explain why a two-character pattern falls back to a scan
  - Use the similarity operator and the distance operator with a GiST trigram index
  - Compare what MySQL and SQLite offer for the same query
sources:
  - title: "PostgreSQL pg_trgm"
    url: https://www.postgresql.org/docs/18/pgtrgm.html
  - title: "PostgreSQL operator classes for pattern matching"
    url: https://www.postgresql.org/docs/18/indexes-opclass.html
resources:
  - kind: reference
    title: "MySQL full-text ngram parser"
    url: https://dev.mysql.com/doc/refman/8.4/en/fulltext-search-ngram.html
  - kind: reference
    title: "SQLite FTS5 trigram tokenizer"
    url: https://www.sqlite.org/fts5.html#the_trigram_tokenizer
---

The first module on indexes ended with a rule: a pattern that begins with a wildcard fixes no prefix of the stored values, so a B-tree has nowhere to descend to. It is the most common slow query in any application with a search box, and the usual response is to accept it, cache it, or move the whole column into a search engine.

There is a third answer, and it ships with PostgreSQL. A trigram is a run of three characters. The string `sprocket` contains `spr`, `pro`, `roc`, `ock`, `cke` and `ket`, plus a few padded ones at the ends. The pattern `%rocke%` contains `roc`, `ock` and `cke`. Any row whose value matches that pattern must contain all three of those trigrams, so an index that knows which rows contain which trigrams can narrow the search to a handful of candidates, and the server checks the real pattern against those.

That is the whole idea, and it has three consequences worth knowing before the measurements. The index is on the trigrams rather than on the value, so it can serve a wildcard anywhere. The match is approximate, so every plan rechecks. And because the same decomposition answers how many trigrams do these two strings share, the extension also gives you a similarity score and an index that can order by it.

## The table

Two hundred thousand part names. Every five hundredth one carries a word that appears nowhere else.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists tg_t" -c "create table tg_t (id bigint generated always as identity primary key, name text not null)" -c "insert into tg_t (name) select (array['alpha', 'bravo', 'charlie', 'delta', 'echo', 'foxtrot', 'golf', 'hotel', 'india', 'juliet', 'kilo', 'lima', 'mike', 'november', 'oscar', 'papa', 'quebec', 'romeo', 'sierra', 'tango'])[1 + g % 20] || '-' || (array['widget', 'gadget', 'sprocket', 'flange', 'bracket', 'gasket', 'bearing', 'coupler', 'valve', 'sensor'])[1 + (g / 20) % 10] || '-' || g || case when g % 500 = 0 then '-zyzzyva' else '' end from generate_series(1, 200000) g" -c "vacuum (analyze) tg_t" && psql -tAq -c "select count(*) || ' rows in ' || pg_size_pretty(pg_table_size('tg_t')) from tg_t" -c "select 'row 500 is ' || name from tg_t where id = 500" -c "select 'the database collation is ' || datcollate from pg_database where datname = current_database()"
200000 rows in 12 MB
row 500 is alpha-gasket-500-zyzzyva
the database collation is C.UTF-8
```

## What a trigram is

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_trgm" && psql -tAq -c "select 'the trigrams of sprocket are ' || show_trgm('sprocket')::text" -c "select 'sprocket against sprockets scores ' || similarity('sprocket', 'sprockets')" -c "select 'the similarity threshold is ' || current_setting('pg_trgm.similarity_threshold')"
the trigrams of sprocket are {"  s"," sp",cke,"et ",ket,ock,pro,roc,spr}
sprocket against sprockets scores 0.72727275
the similarity threshold is 0.3
```

The extension's own function shows the decomposition. The two padded entries at the start and one at the end are how it marks word boundaries, which is what makes the word similarity operators at the end of this lesson possible. Two strings that differ by one letter share eight of their eleven trigrams, and the score is the count of shared trigrams over the count of distinct trigrams in both.

The threshold is the setting that decides what the similarity operator considers a match, and it is a session setting like any other.

## What a B-tree can and cannot do with a pattern

```console runnable
$ psql -q -c "create index tg_b on tg_t (name)" && psql -tAq -c "select 'btree is ' || pg_size_pretty(pg_relation_size('tg_b'))" -c "explain (costs off) select count(*) from tg_t where name like '%zyzzyva%'" -c "explain (costs off) select count(*) from tg_t where name like 'alpha-widget%'" | sed 's/^ *//; s/^-> *//'; psql -q -c "create index tg_bp on tg_t (name text_pattern_ops)" && psql -tAq -c "explain (costs off) select count(*) from tg_t where name like 'alpha-widget%'" | sed 's/^ *//; s/^-> *//'
btree is 7960 kB
Aggregate
Seq Scan on tg_t
Filter: (name ~~ '%zyzzyva%'::text)
Aggregate
Seq Scan on tg_t
Filter: (name ~~ 'alpha-widget%'::text)
Aggregate
Index Only Scan using tg_bp on tg_t
Index Cond: ((name ~>=~ 'alpha-widget'::text) AND (name ~<~ 'alpha-widgeu'::text))
Filter: (name ~~ 'alpha-widget%'::text)
```

Three plans. The first is the rule from the earlier module: the pattern begins with a wildcard, nothing is fixed, the server reads the table.

The second is the surprise. The pattern `alpha-widget%` does fix a prefix, and there is a B-tree on the column, and the server still reads the table. The reason is in the first block: this database's collation is `C.UTF-8`, and under any collation except plain `C` the ordering of text is not the ordering of its bytes, so a prefix of the pattern does not correspond to a contiguous stretch of the index.

The third plan is the fix for that one case. An index declared with `text_pattern_ops` compares values byte by byte whatever the collation, and the planner rewrites the pattern into the pair of bounds you can see in the index condition: everything from `alpha-widget` up to `alpha-widgeu`, which is the same prefix with the last character stepped on by one.

So a prefix pattern has an answer that is not trigrams. Everything else does not.

## The GIN trigram index

```console runnable
$ psql -q -c "drop index tg_b" -c "drop index tg_bp" -c "create index tg_g on tg_t using gin (name gin_trgm_ops)" && psql -tAq -c "select 'gin trigram index is ' || pg_size_pretty(pg_relation_size('tg_g'))" -c "set max_parallel_workers_per_gather = 0" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from tg_t where name like '%zyzzyva%'" | sed 's/^ *//; s/^-> *//'
gin trigram index is 8152 kB
Aggregate (actual rows=1.00 loops=1)
Bitmap Heap Scan on tg_t (actual rows=400.00 loops=1)
Recheck Cond: (name ~~ '%zyzzyva%'::text)
Heap Blocks: exact=400
Bitmap Index Scan on tg_g (actual rows=400.00 loops=1)
Index Cond: (name ~~ '%zyzzyva%'::text)
Index Searches: 1
```

Four hundred rows out of two hundred thousand, four hundred heap blocks, and an index the same size as the B-tree that could not answer the question.

The recheck condition is the pattern itself, and it is not optional. The index found the rows containing the trigrams `zyz`, `yzz`, `zzy` and `zyv`; whether those trigrams appear in that order, in one run, is something only the pattern can decide. In this data every candidate was a real match, which is why there is no rows removed line.

## Case, and regular expressions

```console runnable
$ psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from tg_t where name ilike '%ZYZZYVA%'" -c "explain (costs off) select count(*) from tg_t where name ~ 'zyz+yva'" -c "select count(*) || ' rows match the pattern and ' || (select count(*) from tg_t where name ~ 'zyz+yva') || ' match the regular expression' from tg_t where name ilike '%ZYZZYVA%'" | sed 's/^ *//; s/^-> *//'
Aggregate
Bitmap Heap Scan on tg_t
Recheck Cond: (name ~~* '%ZYZZYVA%'::text)
Bitmap Index Scan on tg_g
Index Cond: (name ~~* '%ZYZZYVA%'::text)
Aggregate
Bitmap Heap Scan on tg_t
Recheck Cond: (name ~ 'zyz+yva'::text)
Bitmap Index Scan on tg_g
Index Cond: (name ~ 'zyz+yva'::text)
400 rows match the pattern and 400 match the regular expression
```

The same index serves a case-insensitive pattern, because the trigrams stored in the index are lowercased and the pattern's are too.

It also serves a regular expression. The server works out which trigrams any string matching the expression must contain, which for `zyz+yva` is enough to narrow the search. That derivation is not always possible: an expression beginning with an alternation of short branches, or one made of character classes, may yield nothing to look up, and then the plan is a sequential scan again. The way to find out is to read the plan.

## The pattern that is too short

```console runnable
$ psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from tg_t where name like '%yz%'" -c "select 'the trigrams of yz are ' || show_trgm('yz')::text" | sed 's/^ *//; s/^-> *//'
Aggregate
Seq Scan on tg_t
Filter: (name ~~ '%yz%'::text)
the trigrams of yz are {"  y"," yz","yz "}
```

Two characters contain no trigram. The decomposition of such a string is three padded entries, and padding marks the start and end of a word, which a pattern with wildcards on both sides cannot promise. There is nothing to look up, so the index cannot be used, and no amount of indexing will change that.

This is worth knowing because it is invisible until it happens: a search box that is fast for every word a user has ever typed becomes a full table scan the first time somebody types two letters.

## The GiST trigram index

```console runnable
$ psql -q -c "create index tg_s on tg_t using gist (name gist_trgm_ops)" && psql -tAq -c "select 'the gin index is ' || pg_size_pretty(pg_relation_size('tg_g')) || ' and the gist index is ' || round(pg_relation_size('tg_s')::numeric / pg_relation_size('tg_g')) || ' times that'" -c "set max_parallel_workers_per_gather = 0" -c "set enable_bitmapscan = off" -c "set enable_seqscan = off" -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from tg_t where name like '%zyzzyva%'" | sed 's/^ *//; s/^-> *//'
the gin index is 8152 kB and the gist index is 3 times that
Aggregate (actual rows=1.00 loops=1)
Index Scan using tg_s on tg_t (actual rows=400.00 loops=1)
Index Cond: (name ~~ '%zyzzyva%'::text)
Index Searches: 1
```

The same column, the same query, a different operator class and a different access method. Three times the size, and a plan that reads the index directly rather than building a bitmap.

A GiST trigram entry is a signature: a fixed-size bit array with the value's trigrams hashed into it. That is why it is larger per row than the GIN index's posting lists, and why it can do something GIN cannot, which is the next two sections.

For a plain pattern search, GIN is the right choice: smaller, and faster to read. GiST earns its size when the query is about similarity.

## Similarity

```console runnable
$ psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select count(*) from tg_t where name % 'alpha-widget'" -c "select count(*) || ' names are similar enough to alpha-widget' from tg_t where name % 'alpha-widget'" -c "select name || ' scores ' || round(similarity(name, 'alpha-widget')::numeric, 3) from tg_t where name % 'alpha-widget' order by similarity(name, 'alpha-widget') desc, name limit 3" | sed 's/^ *//; s/^-> *//'
Aggregate
Bitmap Heap Scan on tg_t
Recheck Cond: (name % 'alpha-widget'::text)
Bitmap Index Scan on tg_s
Index Cond: (name % 'alpha-widget'::text)
2354 names are similar enough to alpha-widget
alpha-widget-200 scores 0.765
alpha-widget-400 scores 0.765
alpha-widget-600 scores 0.765
```

The operator asks whether two strings score above the threshold, and the GiST index serves it. Two thousand three hundred and fifty-four names out of two hundred thousand are similar enough to `alpha-widget`, and the best of them score 0.765 because they are the name plus a number.

This is not a pattern match. None of these rows would be found by a `LIKE` of any shape, because the question is not does this string contain that one but how much do they overlap.

## The nearest names

```console runnable
$ psql -tAq -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select name from tg_t order by name <-> 'alpha-widget' limit 5" -c "select name from tg_t order by name <-> 'alpha-widget', name limit 5" | sed 's/^ *//; s/^-> *//'
Limit
Index Scan using tg_s on tg_t
Order By: (name <-> 'alpha-widget'::text)
alpha-widget-200
alpha-widget-400
alpha-widget-600
alpha-widget-800
alpha-widget-1200
```

The distance operator is one minus the similarity, and the plan is the one from the GiST lesson: an `Order By` line under an index scan, no sort node, and a cost proportional to the limit rather than to the table.

This is the query behind every did you mean and every fuzzy lookup, and it is three lines of SQL against an ordinary table.

## Word similarity

```console runnable
$ psql -tAq -c "select 'word_similarity of sprocket to alpha-sprocket-7 is ' || round(word_similarity('sprocket', 'alpha-sprocket-7')::numeric, 3)" -c "select 'similarity of the same pair is ' || round(similarity('sprocket', 'alpha-sprocket-7')::numeric, 3)" -c "select count(*) || ' rows satisfy the word similarity operator' from tg_t where 'sprocket' <% name"
word_similarity of sprocket to alpha-sprocket-7 is 1.000
similarity of the same pair is 0.529
20000 rows satisfy the word similarity operator
```

Similarity compares two whole strings, so a short word inside a long name scores badly: `sprocket` against `alpha-sprocket-7` is 0.529 because most of the second string is not in the first. Word similarity asks the other question, which is whether the first string matches some run of words inside the second, and scores a perfect one.

The operator for it is served by both operator classes, and it is usually what a search box wants.

## The two operator classes

```console runnable
$ psql -tAq -F'|' -c "select o.opcname, (select amname from pg_am where oid = o.opcmethod) as method, count(*) as operators from pg_opclass o join pg_amop a on a.amopfamily = o.opcfamily where o.opcname in ('gin_trgm_ops', 'gist_trgm_ops') group by o.opcname, o.opcmethod order by o.opcname" 2>&1 | head -4
gin_trgm_ops|gin|8
gist_trgm_ops|gist|11
```

```console runnable
$ psql -tAq -F'|' -c "select amopopr::regoperator::text from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'gin_trgm_ops') order by amopstrategy"
%(text,text)
~~(text,text)
~~*(text,text)
~(text,text)
~*(text,text)
%>(text,text)
%>>(text,text)
=(text,text)
```

Eight operators for the GIN class and eleven for the GiST one. The list is the GIN class: the similarity operator, the two pattern operators, the two regular expression operators, two word similarity operators, and equality.

What is not in the list is the distance operator, which is why the ordering query above used the GiST index and could not have used the GIN one. That is the whole difference between the two in practice: GIN is smaller and serves every question except ordering by distance.

## What is on the table now

```console runnable
$ psql -tAq -F'|' -c "select c.relname, am.amname, pg_size_pretty(pg_relation_size(c.oid)) from pg_class c join pg_am am on am.oid = c.relam where c.relname in ('tg_g', 'tg_t_pkey') order by pg_relation_size(c.oid)" -c "select 'tg_s|gist|' || round(pg_relation_size('tg_s')::numeric / pg_relation_size('tg_g')) || ' times tg_g'" -c "select pg_size_pretty(pg_table_size('tg_t')) || ' of table under three indexes'"
tg_t_pkey|btree|4408 kB
tg_g|gin|8152 kB
tg_s|gist|3 times tg_g
12 MB of table under three indexes
```

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists tg_m; create table tg_m (id bigint auto_increment primary key, name varchar(64) not null, key tg_m_n (name)); set session cte_max_recursion_depth = 200000; insert into tg_m (name) with recursive g(n) as (select 1 union all select n + 1 from g where n < 200000) select concat(elt(1 + n % 20, 'alpha', 'bravo', 'charlie', 'delta', 'echo', 'foxtrot', 'golf', 'hotel', 'india', 'juliet', 'kilo', 'lima', 'mike', 'november', 'oscar', 'papa', 'quebec', 'romeo', 'sierra', 'tango'), '-', elt(1 + (n div 20) % 10, 'widget', 'gadget', 'sprocket', 'flange', 'bracket', 'gasket', 'bearing', 'coupler', 'valve', 'sensor'), '-', n, if(n % 500 = 0, '-zyzzyva', '')) from g; select concat(count(*), ' rows') from tg_m"; mysql learner -N -B -e "explain select count(*) from tg_m where name like '%zyzzyva%'" | awk -F'\t' '{print "type " $5 ", possible keys " $6 ", key " $7 ", extra " $12}'; mysql learner -N -B -e "explain select count(*) from tg_m where name like 'alpha-widget%'" | awk -F'\t' '{print "type " $5 ", possible keys " $6 ", key " $7 ", extra " $12}'
200000 rows
type index, possible keys NULL, key tg_m_n, extra Using where; Using index
type range, possible keys tg_m_n, key tg_m_n, extra Using where; Using index
```

The pattern with the leading wildcard gets an access type of `index`, which is not a range lookup but a scan of the whole index: the index happens to contain the column, so the server reads it instead of the table, and still examines every row. The prefix pattern gets a real range scan, the same answer PostgreSQL gave with `text_pattern_ops` and for the same reason, since the collation used here orders bytes.

```console runnable
$ mysql learner -N -B -e "create fulltext index tg_m_f on tg_m (name) with parser ngram" 2>&1 | sed 's/;.*//' | head -1; mysql learner -N -B -e "select concat(index_name, ' is a ', index_type) from information_schema.statistics where table_schema = database() and table_name = 'tg_m' group by index_name, index_type order by index_name"; mysql learner -N -B -e "explain select id from tg_m where match(name) against ('zyzzyva' in boolean mode)" | awk -F'\t' '{print "type " $5 ", possible keys " $6 ", key " $7 ", extra " $12}'; mysql learner -N -B -e "select concat(count(*), ' rows match against and ', (select count(*) from tg_m where name like '%zyzzyva%'), ' match the pattern') from tg_m where match(name) against ('zyzzyva' in boolean mode)"
PRIMARY is a BTREE
tg_m_f is a FULLTEXT
tg_m_n is a BTREE
type fulltext, possible keys tg_m_f, key tg_m_f, extra Using where; Ft_hints: no_ranking
400 rows match against and 400 match the pattern
```

What MySQL has for substring search is a full-text index built with the ngram parser, which cuts the text into runs of a fixed length, two by default. It works, and the match is a real index lookup, but it answers a different operator: `MATCH ... AGAINST` rather than `LIKE`. Rewriting the query is the price of the feature, and the full-text index does nothing for the `LIKE` form, which is still the scan above.

There is no similarity score and no ordering by distance.

## SQLite

```console runnable
$ cd /home/learner/lab/tg-probe && rm -f tg.db && sqlite3 tg.db "create table t (id integer primary key, name text not null); insert into t (name) with recursive g(n) as (select 1 union all select n + 1 from g where n < 200000) select 'item-' || n || case when n % 500 = 0 then '-zyzzyva' else '' end from g; create index t_n on t (name);" && sqlite3 tg.db "select count(*) || ' rows' from t;" "explain query plan select count(*) from t where name like '%zyzzyva%';"
200000 rows
QUERY PLAN
`--SCAN t
```

```console runnable
$ cd /home/learner/lab/tg-probe && sqlite3 tg.db "create virtual table t_fts using fts5(name, content='t', content_rowid='id', tokenize='trigram'); insert into t_fts(t_fts) values('rebuild');" && sqlite3 tg.db "select count(*) || ' rows in the index' from t_fts;" "explain query plan select count(*) from t_fts where name like '%zyzzyva%';" "select count(*) || ' rows found through the virtual table' from t_fts where name like '%zyzzyva%';"
200000 rows in the index
QUERY PLAN
`--SCAN t_fts VIRTUAL TABLE INDEX 0:L0
400 rows found through the virtual table
```

SQLite's answer is the FTS5 trigram tokenizer, and it is the closest of the three to pg_trgm: the virtual table understands `LIKE` and `GLOB` directly, so the query is written the way it always was and the module answers it. The plan names the virtual table and the constraint it was given.

The price is the one from the GiST lesson: it is a separate table with its own storage that you keep in step with the real one yourself, here by rebuilding it.

```console runnable
$ cd /home/learner/lab/tg-probe && sqlite3 tg.db "create index t_g on t using gin (name);" 2>&1 | head -1; sqlite3 tg.db "select count(*) || ' modules called trgm' from pragma_module_list where name like '%trgm%';" "select group_concat(name, ', ') || ' are the fts5 shadow tables' from (select name from sqlite_master where name like 't_fts_%' order by name);"
Error: in prepare, near "using": syntax error
0 modules called trgm
t_fts_config, t_fts_data, t_fts_docsize, t_fts_idx are the fts5 shadow tables
```

No operator class syntax, no extension by that name, and four shadow tables holding the index.

## What to take from this

A trigram is a run of three characters, and an index over the trigrams of a column can answer a pattern with a wildcard at either end, which no B-tree can.

The match is approximate, so every plan has a recheck condition. That is the access method being honest, not a problem.

`gin_trgm_ops` serves `LIKE`, `ILIKE`, both regular expression operators, the similarity operator, both word similarity operators and equality. `gist_trgm_ops` serves those and the distance operator as well, at about three times the size.

A pattern whose constant part is shorter than three characters contains no trigram, so the index cannot be used.

A prefix pattern does not need trigrams: under a non-C collation it needs a B-tree declared with `text_pattern_ops`, which compares bytes and lets the planner rewrite the pattern into a pair of bounds.

Similarity scores how many trigrams two strings share; word similarity scores the best run of words inside the second, which is usually what a search box wants.

Ordering by the distance operator is served from a GiST index with no sort node, which is how a did you mean query is written.

MySQL offers a full-text index with an ngram parser, which requires rewriting the query and does nothing for `LIKE`; SQLite's FTS5 trigram tokenizer does understand `LIKE`, in a virtual table you maintain yourself.

```quiz
id: tg-q1
question: Why can an index over trigrams answer a pattern with a wildcard at the front?
options:
  - text: "Any value matching the pattern must contain every trigram of the pattern's constant parts, and the index knows which rows contain which trigrams"
    correct: true
    explain: "The index narrows the search to candidates and the server checks the real pattern against those."
  - text: "It stores the value reversed as well as forwards"
    explain: "A reversed index is a real technique for a trailing wildcard only, and it is not what pg_trgm does."
  - text: "It sorts the values by their last character"
    explain: "No ordering of whole values helps a pattern that can match anywhere."
  - text: "It stores the value in lowercase"
    explain: "It does, which is why ILIKE works, but that is not what makes a leading wildcard possible."
```

```quiz
id: tg-q2
question: Why does every trigram index plan have a recheck condition?
options:
  - text: "The index proves only that a row contains the right trigrams, not that they appear in the right order or in one run, so the real pattern has to be applied to each candidate"
    correct: true
    explain: "Approximate filter, exact recheck. The same shape as a GiST index over bounding boxes."
  - text: "The bitmap went lossy"
    explain: "A different thing, reported as lossy heap blocks rather than as a recheck condition."
  - text: "The statistics were out of date"
    explain: "Statistics affect the plan choice, not whether the index condition is exact."
  - text: "The index is case-insensitive"
    explain: "It is, but a case-sensitive trigram index would still need the recheck."
```

```quiz
id: tg-q3
question: A search box sends `LIKE '%qx%'` and the plan is a sequential scan although the trigram index exists. Why?
options:
  - text: "Two characters contain no trigram, so there is nothing in the index to look up"
    correct: true
    explain: "The decomposition of a two-character string is three padded entries, and padding marks word boundaries, which a pattern with wildcards at both ends cannot promise."
  - text: "The index needs rebuilding"
    explain: "The index is fine; the pattern is too short to use it."
  - text: "The planner estimated too many rows"
    explain: "The index cannot be used at all here, whatever the estimate."
  - text: "Short patterns are case-sensitive"
    explain: "Case has nothing to do with it."
```

```quiz
id: tg-q4
question: What can a GiST trigram index do that a GIN one cannot?
options:
  - text: "Serve an order by on the distance operator, which produces the nearest matches with no sort node"
    correct: true
    explain: "The GIN operator class has eight operators and the distance one is not among them."
  - text: "Serve a case-insensitive pattern"
    explain: "Both serve ILIKE."
  - text: "Serve a regular expression"
    explain: "Both serve both regular expression operators."
  - text: "Be smaller"
    explain: "The GiST index in this lesson is three times the size of the GIN one."
```

```quiz
id: tg-q5
question: A prefix pattern gets a sequential scan although there is a B-tree on the column. What is the fix?
options:
  - text: "A second B-tree declared with text_pattern_ops, which compares bytes rather than following the collation"
    correct: true
    explain: "The planner then rewrites the pattern into a pair of bounds, which is the index condition you can read in the plan."
  - text: "A trigram index"
    explain: "It would work, but it is much the heavier answer for a question a B-tree can be made to serve."
  - text: "An expression index on the lowercased column"
    explain: "That is the fix for a case-insensitive equality, not for a prefix under a non-C collation."
  - text: "Nothing: prefix patterns can never use an index"
    explain: "They can, under the C collation or with the pattern operator class."
```

```quiz
id: tg-q6
question: What does the similarity score between two strings measure?
options:
  - text: "The number of trigrams they share, over the number of distinct trigrams in the two of them together"
    correct: true
    explain: "Which is why two strings differing by one letter score around 0.7 and a short word inside a long name scores badly."
  - text: "The number of characters you would have to change to turn one into the other"
    explain: "That is edit distance, a different measure that pg_trgm does not implement."
  - text: "The length of the longest shared substring"
    explain: "Trigrams are counted as a set; their positions do not enter the score."
  - text: "Whether one contains the other"
    explain: "That is what LIKE asks."
```

```quiz
id: tg-q7
question: The word sprocket scores 0.529 against `alpha-sprocket-7` by similarity and 1.000 by word similarity. Why?
options:
  - text: "Similarity compares the two strings whole, so the rest of the longer one counts against the score, while word similarity looks for the best run of words inside it"
    correct: true
    explain: "Word similarity is usually what a search box wants, and both operator classes serve its operator."
  - text: "Word similarity ignores case and similarity does not"
    explain: "Both are case-insensitive, because the stored trigrams are lowercased."
  - text: "Word similarity uses a different threshold setting"
    explain: "It does have its own threshold, but that is not why the scores differ."
  - text: "The hyphen is treated as a letter by one and not the other"
    explain: "Both treat it as a separator; the difference is whole string against best run."
```

```quiz
id: tg-q8
question: What does MySQL offer for a substring search over a large text column?
options:
  - text: "A full-text index built with the ngram parser, which requires the query to be rewritten as a match against expression and does nothing for a LIKE pattern"
    correct: true
    explain: "The LIKE form still scans; only the rewritten query uses the index, and there is no similarity score."
  - text: "A trigram index, with the same operators as PostgreSQL"
    explain: "There is no trigram index and no similarity operator."
  - text: "Nothing at all"
    explain: "The ngram full-text parser is a real answer, for a different operator."
  - text: "An expression index on the reversed string"
    explain: "That would serve a trailing wildcard only, and is not what the engine offers."
```

```quiz
id: tg-q9
question: How does SQLite's FTS5 trigram tokenizer differ from a PostgreSQL trigram index?
options:
  - text: "It is a virtual table with its own storage that you keep in step with the real table yourself, although it does understand LIKE directly"
    correct: true
    explain: "Understanding LIKE is what makes it the closest of the three to pg_trgm; the maintenance is the price."
  - text: "It requires the query to be rewritten, like MySQL's"
    explain: "No: a LIKE against the virtual table is answered by the module."
  - text: "It is an index you attach to a column"
    explain: "There is no syntax for that; it is a virtual table."
  - text: "It also provides a similarity score"
    explain: "There is no similarity operator; FTS5 ranks matches, which is a different thing."
```

```mistakes
- mistake: "Accepting a leading-wildcard pattern as unindexable"
  fix: "That is true of a B-tree and not of a trigram index. Install pg_trgm and build an index with gin_trgm_ops."
- mistake: "Reading the recheck condition in a trigram plan as a sign the index is not working"
  fix: "It is how the index works. The index narrows to candidates on shared trigrams and the server applies the real pattern."
- mistake: "Building a trigram index to serve a prefix pattern"
  fix: "A prefix needs a B-tree with text_pattern_ops, which is smaller and answers the question exactly. Trigrams are for patterns a prefix cannot express."
- mistake: "Choosing gist_trgm_ops because it sounds more capable"
  fix: "For pattern searches GIN is smaller and faster. Reach for GiST when the query orders by the distance operator, which GIN cannot serve."
- mistake: "Assuming every regular expression will use the index"
  fix: "The server has to be able to derive required trigrams from the expression. An alternation of short branches or a run of character classes may yield none, and the plan will say so."
- mistake: "Letting a search box send patterns of one or two characters"
  fix: "They contain no trigram and always scan. Require three characters before the query runs, or answer short input from a prefix index instead."
- mistake: "Using similarity when word similarity is meant"
  fix: "Similarity compares whole strings, so a short query against long values scores low and the threshold filters out the rows you wanted."
- mistake: "Changing the similarity threshold in a migration"
  fix: "It is a session setting. Set it in the session or write the comparison out as similarity(a, b) > 0.5, which is explicit and survives a different connection."
- mistake: "Expecting MySQL's ngram full-text index to speed up a LIKE"
  fix: "It serves match against only. The LIKE form still scans, which is easy to miss because both return the right answer."
- mistake: "Treating the SQLite FTS5 table as an index that maintains itself"
  fix: "It is a virtual table with four shadow tables of its own. Every change to the real table has to reach it, by trigger or by rebuild."
```

## Practice

```task
id: tg-the-pattern-a-btree-cannot-serve
title: "The pattern a B-tree cannot serve"
goal: |
  Build a B-tree on a text column, record what it does with a pattern that has a wildcard at the front, then build a GIN trigram index and record the difference.

  Work in `/home/learner/lab/tg-lab/one`. Write the first scan node of the plan for `name like '%zyzzyva%'` with only the B-tree present to `btree.txt`, the same line with the trigram index present instead to `gin.txt`, the index condition from that second plan to `cond.txt`, and the number of matching rows to `count.txt`.

  Strip leading spaces and any arrow prefix from every plan line you write.
folder: /home/learner/lab/tg-lab/one
setup: |
  mkdir -p /home/learner/lab/tg-lab/one
  cd /home/learner/lab/tg-lab/one
  rm -f btree.txt gin.txt cond.txt count.txt
  psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_trgm" -c "drop table if exists xt_a" -c "create table xt_a (id bigint generated always as identity primary key, name text not null)" -c "insert into xt_a (name) select 'part-' || g || case when g % 250 = 0 then '-zyzzyva' else '' end from generate_series(1, 100000) g" -c "vacuum (analyze) xt_a"
hints:
  - "`create index xt_a_b on xt_a (name)` is the B-tree; drop it before building the other one so only one index is available at a time."
  - "`create index xt_a_g on xt_a using gin (name gin_trgm_ops)` is the trigram index."
  - 'Run the plan with `psql -tAq -c` and the explain statement in costs off form, which prints no header; the scan node is the second line because the count puts an aggregate above it.'
  - "The index condition is the line matching `Index Cond`, which sits under the bitmap index scan."
checks:
  - name: "The B-tree cannot help"
    run: cd /home/learner/lab/tg-lab/one && test -s btree.txt && cat btree.txt
    expect: |
      Seq Scan on xt_a
  - name: "The trigram index can"
    run: cd /home/learner/lab/tg-lab/one && test -s gin.txt && cat gin.txt
    expect: |
      Bitmap Heap Scan on xt_a
  - name: "And the pattern is the index condition"
    run: cd /home/learner/lab/tg-lab/one && test -s cond.txt && cat cond.txt
    expect: |
      Index Cond: (name ~~ '%zyzzyva%'::text)
  - name: "Four hundred rows"
    run: cd /home/learner/lab/tg-lab/one && test -s count.txt && cat count.txt
    expect: |
      400
solution: |
  cd /home/learner/lab/tg-lab/one
  psql -q -c "create index xt_a_b on xt_a (name)"
  psql -tAq -c "explain (costs off) select count(*) from xt_a where name like '%zyzzyva%'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > btree.txt
  psql -q -c "drop index xt_a_b" -c "create index xt_a_g on xt_a using gin (name gin_trgm_ops)"
  psql -tAq -c "explain (costs off) select count(*) from xt_a where name like '%zyzzyva%'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' > gin.txt
  psql -tAq -c "explain (costs off) select count(*) from xt_a where name like '%zyzzyva%'" | grep "Index Cond" | sed 's/^ *//; s/^-> *//' > cond.txt
  psql -tAq -c "select count(*) from xt_a where name like '%zyzzyva%'" > count.txt
```

```task
id: tg-what-else-the-index-serves
title: "What else the index serves, and what it does not"
goal: |
  The same trigram index answers more than one operator, and refuses one shape of pattern. Record which.

  Work in `/home/learner/lab/tg-lab/two`. Write the first scan node of the plan for each of three conditions to `three.txt` in order: `name ilike '%ZYZZYVA%'`, `name ~ 'zyz+yva'`, and `name like '%qx%'`. Write the trigrams of the string `qx` as the extension's own function prints them to `trgm.txt`, the operators the GIN trigram operator class serves to `ops.txt` in strategy order one per line, and the number of rows matching the first condition and then the second to `counts.txt`.

  Strip leading spaces and any arrow prefix from every plan line.
folder: /home/learner/lab/tg-lab/two
setup: |
  mkdir -p /home/learner/lab/tg-lab/two
  cd /home/learner/lab/tg-lab/two
  rm -f three.txt trgm.txt ops.txt counts.txt
  psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_trgm" -c "drop table if exists xt_b" -c "create table xt_b (id bigint generated always as identity primary key, name text not null)" -c "insert into xt_b (name) select 'part-' || g || case when g % 250 = 0 then '-zyzzyva' else '' end from generate_series(1, 100000) g" -c "vacuum (analyze) xt_b" -c "create index xt_b_g on xt_b using gin (name gin_trgm_ops)"
hints:
  - "The scan node is the second line of each plan, since counting puts an aggregate above it."
  - "`show_trgm('qx')` returns an array; casting it to text with `::text` prints it as one value."
  - "The operators come from `pg_amop` for the operator family of the operator class: `select amopopr::regoperator::text from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'gin_trgm_ops') order by amopstrategy`."
  - "Two of the three conditions use the index and one does not; do not force anything, the plans are what the planner chooses."
checks:
  - name: "Two served, one not"
    run: cd /home/learner/lab/tg-lab/two && test -s three.txt && cat three.txt
    expect: |
      Bitmap Heap Scan on xt_b
      Bitmap Heap Scan on xt_b
      Seq Scan on xt_b
  - name: "Nothing but padding"
    run: cd /home/learner/lab/tg-lab/two && test -s trgm.txt && cat trgm.txt
    expect: |
      {"  q"," qx","qx "}
  - name: "Eight operators"
    run: cd /home/learner/lab/tg-lab/two && test -s ops.txt && cat ops.txt
    expect: |
      %(text,text)
      ~~(text,text)
      ~~*(text,text)
      ~(text,text)
      ~*(text,text)
      %>(text,text)
      %>>(text,text)
      =(text,text)
  - name: "The same four hundred rows either way"
    run: cd /home/learner/lab/tg-lab/two && test -s counts.txt && cat counts.txt
    expect: |
      400
      400
solution: |
  cd /home/learner/lab/tg-lab/two
  : > three.txt
  psql -tAq -c "explain (costs off) select count(*) from xt_b where name ilike '%ZYZZYVA%'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' >> three.txt
  psql -tAq -c "explain (costs off) select count(*) from xt_b where name ~ 'zyz+yva'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' >> three.txt
  psql -tAq -c "explain (costs off) select count(*) from xt_b where name like '%qx%'" | sed -n '2p' | sed 's/^ *//; s/^-> *//' >> three.txt
  psql -tAq -c "select show_trgm('qx')::text" > trgm.txt
  psql -tAq -c "select amopopr::regoperator::text from pg_amop where amopfamily = (select opcfamily from pg_opclass where opcname = 'gin_trgm_ops') order by amopstrategy" > ops.txt
  : > counts.txt
  psql -tAq -c "select count(*) from xt_b where name ilike '%ZYZZYVA%'" >> counts.txt
  psql -tAq -c "select count(*) from xt_b where name ~ 'zyz+yva'" >> counts.txt
```

```task
id: tg-similarity-and-the-nearest
title: "Similarity, and the nearest five"
goal: |
  Build a GiST trigram index and ask the two questions only it can answer.

  Work in `/home/learner/lab/tg-lab/three`. Write the similarity of `sprocket` to `sprockets` rounded to three decimal places to `score.txt`, the similarity threshold after setting it to `0.5` in the same session as a query to `thr.txt`, the first three lines of the plan for the five names nearest `sierra-valve` to `knn.txt`, and the nearest name itself to `near.txt`.

  Order the plan query by the distance operator alone. For the nearest name, add the name itself as a second ordering so that ties come out in one order. Strip leading spaces and any arrow prefix from every plan line.
folder: /home/learner/lab/tg-lab/three
setup: |
  mkdir -p /home/learner/lab/tg-lab/three
  cd /home/learner/lab/tg-lab/three
  rm -f score.txt thr.txt knn.txt near.txt
  psql -q -c "set client_min_messages = warning" -c "create extension if not exists pg_trgm" -c "drop table if exists xt_c" -c "create table xt_c (id bigint generated always as identity primary key, name text not null)" -c "insert into xt_c (name) select (array['alpha', 'bravo', 'charlie', 'delta', 'echo', 'foxtrot', 'golf', 'hotel', 'india', 'juliet', 'kilo', 'lima', 'mike', 'november', 'oscar', 'papa', 'quebec', 'romeo', 'sierra', 'tango'])[1 + g % 20] || '-' || (array['widget', 'gadget', 'sprocket', 'flange', 'bracket', 'gasket', 'bearing', 'coupler', 'valve', 'sensor'])[1 + (g / 20) % 10] || '-' || g from generate_series(1, 100000) g" -c "vacuum (analyze) xt_c"
hints:
  - "`create index xt_c_g on xt_c using gist (name gist_trgm_ops)` is the index."
  - "`round(similarity('sprocket', 'sprockets')::numeric, 3)` gives the score to three places."
  - "`set pg_trgm.similarity_threshold = 0.5` and `show pg_trgm.similarity_threshold` are two options of the same psql invocation, which share one session."
  - "The distance operator is `<->`, so the plan query is `select name from xt_c order by name <-> 'sierra-valve' limit 5`. A second ordering column would put a sort above the index scan, so leave it out of this one."
checks:
  - name: "One letter apart"
    run: cd /home/learner/lab/tg-lab/three && test -s score.txt && cat score.txt
    expect: |
      0.727
  - name: "The threshold is a session setting"
    run: cd /home/learner/lab/tg-lab/three && test -s thr.txt && cat thr.txt
    expect: |
      0.5
  - name: "Ordered by the index"
    run: cd /home/learner/lab/tg-lab/three && test -s knn.txt && cat knn.txt
    expect: |
      Limit
      Index Scan using xt_c_g on xt_c
      Order By: (name <-> 'sierra-valve'::text)
  - name: "The nearest name"
    run: cd /home/learner/lab/tg-lab/three && test -s near.txt && cat near.txt
    expect: |
      sierra-valve-178
solution: |
  cd /home/learner/lab/tg-lab/three
  psql -q -c "create index xt_c_g on xt_c using gist (name gist_trgm_ops)"
  psql -tAq -c "select round(similarity('sprocket', 'sprockets')::numeric, 3)" > score.txt
  psql -tAq -c "set pg_trgm.similarity_threshold = 0.5" -c "show pg_trgm.similarity_threshold" > thr.txt
  psql -tAq -c "explain (costs off) select name from xt_c order by name <-> 'sierra-valve' limit 5" | head -3 | sed 's/^ *//; s/^-> *//' > knn.txt
  psql -tAq -c "select name from xt_c order by name <-> 'sierra-valve', name limit 1" > near.txt
```
