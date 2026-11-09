---
id: hash-indexes
title: "Hash indexes"
summary: "A hash index does one thing. It answers equality, and it does so out of a structure a quarter the size of the B-tree on the same column. Everything else it refuses: no range, no ordering, no uniqueness, no second column, no included column, no index-only scan. This lesson builds one beside a B-tree on a ninety-six character token, measures both, collects the four refusals, finds the two cases where the hash index is the only one that will work, and ends on MySQL storing the words USING HASH and ignoring them while SQLite will not parse them at all."
minutes: 45
objectives:
  - Build a hash index and compare its size with a B-tree on the same column
  - Show that it serves equality and that a range and an ordering fall back to a scan
  - Collect the four things CREATE INDEX refuses for a hash index
  - Use a hash index for a key too long for a B-tree
  - Read the access method capability table out of the catalog
  - Name the two engines that have no usable hash index at all
sources:
  - title: "PostgreSQL hash indexes"
    url: https://www.postgresql.org/docs/18/hash-index.html
  - title: "PostgreSQL index types"
    url: https://www.postgresql.org/docs/18/indexes-types.html
resources:
  - kind: reference
    title: "PostgreSQL index access method functions"
    url: https://www.postgresql.org/docs/18/functions-info.html#FUNCTIONS-INFO-INDEX-COLUMN-PROPS
  - kind: reference
    title: "PostgreSQL pageinspect hash functions"
    url: https://www.postgresql.org/docs/18/pageinspect.html#PAGEINSPECT-HASH-FUNCS
  - kind: reference
    title: "MySQL comparison of B-tree and hash indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/index-btree-hash.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every index in [[indexes]] was a B-tree, because the B-tree is the default and because it is the only access method that serves all five of the comparison operators and supplies an ordering as well. PostgreSQL ships five more. This module takes them one at a time, and it starts with the simplest of them, which is also the one most people have heard of and fewest people have used.

A hash index stores a hash of the value and a pointer to the row. That is all it stores. It cannot tell you which of two values is larger, because the hashes of two values say nothing about the order of the values they came from, so a hash index cannot serve a range, cannot supply an ordering, and cannot be walked to produce sorted output. What it can do is answer the question is there a row whose column equals this value, and it can do that out of a structure that holds a four byte hash per entry no matter how wide the column is.

That last clause is the whole case for the feature. On a narrow integer column a hash index is a worse B-tree. On a wide text column it is a quarter of the size, and the size is what the lesson measures first.

## The table

A table of tokens, which is the shape the feature was built for: a long value that is only ever looked up by equality.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists hx_t" -c "create table hx_t (id bigserial primary key, token text not null, cust int not null, note text not null) with (parallel_workers = 0)" -c "insert into hx_t (token, cust, note) select md5(g::text) || md5((g + 1)::text) || md5((g + 2)::text), (g % 1000) + 1, 'n' || g from generate_series(1, 500000) g" -c "analyze hx_t" -c "select count(*) || ' rows of a ' || max(length(token)) || ' character token' from hx_t" -c "select pg_size_pretty(pg_relation_size('hx_t')) as table_size"
500000 rows of a 96 character token
71 MB
```

Ninety-six characters per token, half a million of them, seventy-one megabytes of table.

## The B-tree, for comparison

```console runnable
$ T=$(psql -tAc "select token from hx_t where id = 42"); echo "the token of row 42 is $T"; psql -q -c "create index hx_bt on hx_t (token)"; psql -tAc "select pg_size_pretty(pg_relation_size('hx_bt')) as btree_size"; psql -tAq -c "explain (costs off) select note from hx_t where token = '$T'"
the token of row 42 is a1d0c6e83f027327d8461063f4ac58a617e62166fc8586dfa4d1bc0e1742c08bf7177163c833dff4b38fc8d2872f1ec6
63 MB
Index Scan using hx_bt on hx_t
  Index Cond: (token = 'a1d0c6e83f027327d8461063f4ac58a617e62166fc8586dfa4d1bc0e1742c08bf7177163c833dff4b38fc8d2872f1ec6'::text)
```

Sixty-three megabytes. The index is almost the size of the table, which is what happens when the indexed column is most of the row. The plan is the ordinary index scan from the last module.

## The hash index

```console runnable
$ psql -q -c "create index hx_ha on hx_t using hash (token)"; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('hx_bt')) as btree, pg_size_pretty(pg_relation_size('hx_ha')) as hash"; T=$(psql -tAc "select token from hx_t where id = 42"); psql -tAq -c "explain (costs off) select note from hx_t where token = '$T'"
63 MB|16 MB
Index Scan using hx_ha on hx_t
  Index Cond: (token = 'a1d0c6e83f027327d8461063f4ac58a617e62166fc8586dfa4d1bc0e1742c08bf7177163c833dff4b38fc8d2872f1ec6'::text)
```

Sixteen megabytes against sixty-three. The B-tree stores the token, because it has to compare tokens with each other to keep itself ordered; the hash index stores a thirty-two bit hash of the token and never looks at the token again. The planner picks the hash index for the equality without being asked, because it costs less to read.

## What happens to everything else

Drop the B-tree, so the hash index is the only one on the column, and ask three questions.

```console runnable
$ psql -q -c "drop index hx_bt"; T=$(psql -tAc "select token from hx_t where id = 42"); psql -tAq -c "explain (costs off) select note from hx_t where token = '$T'"; psql -tAq -c "explain (costs off) select note from hx_t where token > 'f'"; psql -tAq -c "explain (costs off) select token from hx_t order by token limit 5"
Index Scan using hx_ha on hx_t
  Index Cond: (token = 'a1d0c6e83f027327d8461063f4ac58a617e62166fc8586dfa4d1bc0e1742c08bf7177163c833dff4b38fc8d2872f1ec6'::text)
Seq Scan on hx_t
  Filter: (token > 'f'::text)
Limit
  ->  Sort
        Sort Key: token
        ->  Seq Scan on hx_t
```

The equality still goes through the index. The range does not, and neither does the ordering. There is nothing subtle here: the index holds hashes, the hashes are in no useful order, and a server that wanted to answer either of those questions from this index would have to read every entry and then look up every row, which is more work than reading the table. So it reads the table.

This is the trade. A B-tree on this column costs four times the space and answers every question. A hash index costs a quarter of the space and answers one.

## Four refusals

The restrictions are not hints the planner weighs. They are refusals from `create index`.

```console runnable
$ psql -c "create index hx_m on hx_t using hash (token, cust)" 2>&1 | grep -E "^ERROR"; psql -c "create unique index hx_u on hx_t using hash (token)" 2>&1 | grep -E "^ERROR"; psql -c "create index hx_i on hx_t using hash (token) include (cust)" 2>&1 | grep -E "^ERROR"; psql -c "create index hx_d on hx_t using hash (token desc)" 2>&1 | grep -E "^ERROR"
ERROR:  access method "hash" does not support multicolumn indexes
ERROR:  access method "hash" does not support unique indexes
ERROR:  access method "hash" does not support included columns
ERROR:  access method "hash" does not support ASC/DESC options
```

Multiple columns, uniqueness, included columns and a declared direction. A direction is refused for the reason the range was refused: there is no order to declare. Uniqueness is refused because enforcing it would mean comparing the values behind two equal hashes, and the index does not keep the values. Included columns are refused because the leaf entries have nowhere to put them.

## What it will take

Two things that look like they would be refused and are not.

```console runnable
$ psql -q -c "create index hx_p on hx_t using hash (cust) where cust = 7" -c "create index hx_e on hx_t using hash (lower(note))"; psql -tA -F'|' -c "select indexrelid::regclass as index, (select count(*) from hx_t where cust = 7) as rows_it_covers, pg_size_pretty(pg_relation_size(indexrelid)) as size from pg_index where indexrelid = 'hx_p'::regclass"; psql -tAq -c "explain (costs off) select note from hx_t where cust = 7"
hx_p|500|14 MB
Bitmap Heap Scan on hx_t
  Recheck Cond: (cust = 7)
  ->  Bitmap Index Scan on hx_p
        Index Cond: (cust = 7)
```

A predicate is fine, because a predicate is evaluated against the row before the entry is made and has nothing to do with the access method. An expression is fine for the same reason: the expression is evaluated and the result is hashed.

One number in that output is worth stopping on. The partial index covers five hundred rows and takes fourteen megabytes. A hash index allocates its bucket array from the estimated row count of the *table*, not of the predicate, so a partial hash index over a small slice of a large table is nearly as large as a full one. The B-tree equivalent would have been a few tens of kilobytes. This is the one place where the partial index advice from the last module does not carry over.

## The capability table

The catalog will tell you all of this without your having to try it.

```console runnable
$ psql -tA -F'|' -c "select a.amname, p.name, pg_indexam_has_property(a.oid, p.name) as yes from pg_am a, unnest(array['can_order', 'can_unique', 'can_multi_col', 'can_include']) p(name) where a.amname in ('btree', 'hash') order by a.amname, p.name"
btree|can_include|t
btree|can_multi_col|t
btree|can_order|t
btree|can_unique|t
hash|can_include|f
hash|can_multi_col|f
hash|can_order|f
hash|can_unique|f
```

Four properties, four answers each. `pg_indexam_has_property` is how a tool discovers what an access method can do, and it is worth knowing because the same four questions get different answers for the four index types still to come in this module.

## The key that is too long

Here is the first case where a hash index is not a smaller alternative but the only one available.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists hx_l" -c "create table hx_l (v text)" -c "insert into hx_l select string_agg(md5(g::text), '') from generate_series(1, 400) g" -c "select length(v) || ' characters' from hx_l"; psql -c "create index hx_l_b on hx_l (v)" 2>&1 | grep -E "^ERROR"; psql -q -c "create index hx_l_h on hx_l using hash (v)" && echo "the hash index was accepted"; psql -tAc "select pg_size_pretty(pg_relation_size('hx_l_h')) as hash_size"
12800 characters
ERROR:  index row requires 12816 bytes, maximum size is 8191
the hash index was accepted
48 kB
```

A B-tree entry has to fit in a page with at least two others, which caps a key at about a third of a page, and the server says so with the exact byte count. The hash index takes the value without complaint, because what it stores is four bytes wide whatever arrives. The hash index on one row of twelve thousand eight hundred characters is forty-eight kilobytes, which is the minimum size of a hash index rather than anything to do with the data.

Note the value had to be incompressible to provoke this. A row of twelve thousand `x` characters compresses to nothing and indexes fine; the error appears when the value is twelve thousand characters of actual entropy.

## No index-only scan

The second thing a hash index cannot do is give you the value back.

```console runnable
$ T=$(psql -tAc "select token from hx_t where id = 42"); psql -tAq -c "explain (costs off) select token from hx_t where token = '$T'"; psql -tA -F'|' -c "select i.indexrelid::regclass as index, a.amname as type, pg_index_column_has_property(i.indexrelid, 1, 'returnable') as can_return from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am a on a.oid = c.relam where i.indrelid = 'hx_t'::regclass and i.indexrelid::regclass::text in ('hx_t_pkey', 'hx_ha') order by 1"
Index Scan using hx_ha on hx_t
  Index Cond: (token = 'a1d0c6e83f027327d8461063f4ac58a617e62166fc8586dfa4d1bc0e1742c08bf7177163c833dff4b38fc8d2872f1ec6'::text)
hx_t_pkey|btree|t
hx_ha|hash|f
```

The query asks only for the token, the token is indexed, and the plan still opens the table. The last two lines say why: `returnable` is the property that decides whether an access method can hand the indexed value back to the executor, and for a hash index it is false, because the index does not hold the value. It holds a hash, and a hash cannot be turned back into what it came from.

So the covering index technique from the last module is unavailable here in both directions. There is no `include` clause, and the key column itself is not returnable.

## Inside it

`pageinspect` reads the metapage.

```console runnable
$ psql -tA -F'|' -c "select version, ffactor, bsize, maxbucket from hash_metapage_info(get_raw_page('hx_ha', 0))"; psql -tA -F'|' -c "select ntuples > 0 as the_meta_page_counts_entries from hash_metapage_info(get_raw_page('hx_ha', 0))"
4|307|8152|1791
t
```

Four numbers describing the structure: the version of the on-disk format, the fill factor in entries per page, the usable bytes in a page, and the highest bucket number allocated. Seventeen hundred and ninety-two buckets for half a million rows, which is the array the lesson mentioned above, sized when the index was built from the row count the planner had.

## Where the B-tree wins

Two hundred thousand copies of the same value.

```console runnable
$ psql -tAq -c "set client_min_messages = warning" -c "drop table if exists hx_dup" -c "create table hx_dup (v int)" -c "insert into hx_dup select 1 from generate_series(1, 200000)" -c "create index hx_dup_b on hx_dup (v)" -c "create index hx_dup_h on hx_dup using hash (v)" -c "analyze hx_dup"; psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('hx_dup_b')) as btree, pg_size_pretty(pg_relation_size('hx_dup_h')) as hash"
1368 kB|10088 kB
```

The B-tree is seven times smaller than the hash index on identical data. B-trees deduplicate: a run of equal keys is stored once with a list of row pointers behind it, which is a feature added for exactly this case. The hash index has no such thing, so two hundred thousand identical values are two hundred thousand entries in the same bucket.

A column with few distinct values is therefore the worst possible case for a hash index, and a column with a distinct value per row is the best.

## One operator

A count of the strategies each access method implements says the same thing in one line.

```console runnable
$ psql -tA -F'|' -c "select am.amname, count(distinct ao.amopstrategy) as strategies from pg_amop ao join pg_am am on am.oid = ao.amopmethod group by am.amname order by am.amname"
brin|21
btree|5
gin|10
gist|29
hash|1
spgist|28
```

Five for the B-tree, which are the four inequalities and equality. One for the hash index. The other four numbers belong to the access methods the rest of this module covers, and the size of them is a fair preview: a GiST operator class answers twenty-nine different kinds of question about a value.

## A list of values, and a type with no hash

```console runnable
$ psql -tAq -c "explain (costs off) select note from hx_t where lower(note) in ('n42', 'n43')"; psql -c "create index hx_g on hx_t using hash ((point(cust, cust)))" 2>&1 | grep -E "^(ERROR|HINT)"
Bitmap Heap Scan on hx_t
  Recheck Cond: (lower(note) = ANY ('{n42,n43}'::text[]))
  ->  Bitmap Index Scan on hx_e
        Index Cond: (lower(note) = ANY ('{n42,n43}'::text[]))
ERROR:  data type point has no default operator class for access method "hash"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

A list of values is still equality, so the hash index on the expression serves it with one bucket lookup per value. The second statement is the other way a hash index can be refused: an operator class has to exist for the type, saying how to hash it, and for a geometric point there is none, because two points that are close are not equal and nothing in this access method cares about close.

## What is on the table

```console runnable
$ psql -tA -F'|' -c "select indexrelid::regclass as index, am.amname as type, pg_size_pretty(pg_relation_size(indexrelid)) as size from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am am on am.oid = c.relam where i.indrelid = 'hx_t'::regclass order by 1"; psql -tAc "select pg_size_pretty(pg_indexes_size('hx_t')) as all_of_them"
hx_t_pkey|btree|11 MB
hx_ha|hash|16 MB
hx_p|hash|14 MB
hx_e|hash|16 MB
57 MB
```

Fifty-seven megabytes of indexes, three of them hash indexes over the same half a million rows, each sixteen megabytes or near it because each sized its bucket array from the same row count. The B-tree primary key on a `bigint` is eleven.

## MySQL

MySQL has the syntax and, in the engine everybody uses, does not have the feature.

```console runnable
$ mysql learner -N -B -e "drop table if exists hx_m; create table hx_m (id int, token varchar(96), cust int) engine=InnoDB; set session cte_max_recursion_depth = 200000; insert into hx_m with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select n, md5(n), (n % 1000) + 1 from s; create index hx_m_h on hx_m (token) using hash; select concat(count(*), ' rows') from hx_m"; mysql learner -N -B -e "select index_name, index_type from information_schema.statistics where table_name = 'hx_m'"; mysql learner -N -B -e "select @@innodb_adaptive_hash_index as adaptive_hash_index_on"
100000 rows
hx_m_h	BTREE
0
```

The index was created with `using hash` and the catalog reports `BTREE`. InnoDB has no hash index; the clause is parsed, accepted and ignored. This is documented behaviour rather than a bug, and it is the single most misleading thing in this part of MySQL, because the statement succeeds and the catalog is the only place that tells you what you got.

What InnoDB has instead is the adaptive hash index, which is a hash table the engine builds in memory over the parts of a B-tree it sees being looked up by equality, with no index you declare and nothing in a plan to show it. It is off in this installation, which is increasingly the default advice, because on busy systems the latch protecting it costs more than it saves.

The one engine that does have a hash index is MEMORY.

```console runnable
$ mysql learner -N -B -e "drop table if exists hx_mm; create table hx_mm (id int, token varchar(96), index (token) using hash) engine=MEMORY; insert into hx_mm values (1, md5('1')), (2, md5('2')), (3, md5('3')); select index_name, index_type from information_schema.statistics where table_name = 'hx_mm'"; mysql learner -N -B -e "explain select id from hx_mm where token = md5('2')" | cut -f5,6,7; mysql learner -N -B -e "explain select id from hx_mm where token > md5('2')" | cut -f5,6,7
token	HASH
ref	token	token
ALL	token	NULL
```

`HASH` in the catalog this time, `ref` on the equality, and `ALL` with no key on the range: the same loss of the range that PostgreSQL showed, in an engine whose tables do not survive a restart.

## SQLite

```console runnable
$ rm -f hx.db; sqlite3 hx.db "create table t (id integer primary key, token text, cust int)"; sqlite3 hx.db "with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) insert into t select n, hex(n * 2654435761), n % 1000 from s"; sqlite3 hx.db "select count(*) || ' rows' from t"; sqlite3 hx.db "create index t_h on t (token) using hash" 2>&1 | head -1; sqlite3 hx.db "create index t_t on t (token)"; sqlite3 hx.db "select type || ' ' || name from sqlite_master where type = 'index'"
100000 rows
Error: in prepare, near "using": syntax error
index t_t
```

SQLite does not parse the clause at all. There is one index type, it is a B-tree, and `using` is not a word the `create index` grammar knows.

```console runnable
$ sqlite3 hx.db "explain query plan select cust from t where token = 'ZZ'" | tail -1; sqlite3 hx.db "explain query plan select cust from t where token > 'ZZ'" | tail -1; sqlite3 hx.db "pragma index_list(t)"; sqlite3 hx.db "select count(*) as a_module_called_hash from pragma_module_list where name = 'hash'"
`--SEARCH t USING INDEX t_t (token=?)
`--SEARCH t USING INDEX t_t (token>?)
0|t_t|0|c|0
0
```

Both the equality and the range are served by the one B-tree, and the module list confirms there is nothing called hash to be had. For a library reading a local file this is the right design: the whole point of a hash index is to be smaller than a B-tree in memory, and SQLite is not holding the index in memory in the first place.

## What to take from this

A hash index stores a hash of the value and a pointer, which makes it about a quarter of the size of a B-tree on a wide column and the same size whatever the column width is.

It answers equality and nothing else. A range, an ordering and a sort all fall back to a sequential scan, and no setting changes that.

`create index` refuses four things outright: more than one column, a unique index, an `include` clause and an `asc` or `desc` declaration. A predicate and an expression are both allowed.

A partial hash index sizes its bucket array from the table, not from the predicate, so it saves far less space than a partial B-tree would.

It is not returnable, so there is no index-only scan from a hash index in either direction.

It is the only index type that will take a key too large for a B-tree page, which is the one case where it is not an alternative but the only option.

B-trees deduplicate equal keys and hash indexes do not, so on a column with few distinct values the hash index is the larger of the two by a wide margin.

MySQL accepts `using hash` on an InnoDB table, stores a B-tree and reports `BTREE`; only the MEMORY engine has a real one. SQLite rejects the words with a syntax error and has one index type.

```quiz
id: hx-what-it-holds
question: What does a hash index store for each row?
options:
  - text: "A hash of the indexed value and a pointer to the row"
    correct: true
    explain: "Fixed width whatever the column holds, which is where the space saving comes from."
  - text: "The indexed value and a pointer to the row"
    explain: "That is a B-tree leaf entry. A hash index never keeps the value."
  - text: "A hash of the whole row"
    explain: "Only the indexed expression is hashed, and the rest of the row is not involved."
  - text: "A bitmap of the pages the value appears on"
    explain: "No access method in PostgreSQL stores that; a bitmap is built at query time."
```

```quiz
id: hx-the-range
question: A hash index is the only index on a text column. What plan does a condition using the greater-than operator get?
options:
  - text: "A sequential scan, because the hashes are in no useful order"
    correct: true
    explain: "The index cannot narrow the search at all, so reading the table is the cheaper of the two."
  - text: "An index scan that reads every entry and filters"
    explain: "That would cost the index read plus a scattered fetch per row, which is strictly worse than the scan."
  - text: "An error saying the operator is not supported"
    explain: "The query is perfectly legal; it simply does not use the index."
  - text: "An index scan, because the hash preserves the ordering of the input"
    explain: "No useful hash function does that. If it did it would leak the values."
```

```quiz
id: hx-refusals
question: Which of these does CREATE INDEX accept for a hash index?
options:
  - text: "A WHERE clause making it partial"
    correct: true
    explain: "The predicate is applied before the entry is made and has nothing to do with the access method."
  - text: "Two columns in the key"
    explain: "Refused: the access method does not support multicolumn indexes."
  - text: "An INCLUDE clause"
    explain: "Refused: there is nowhere in a hash leaf entry to carry a passenger."
  - text: "The word UNIQUE"
    explain: "Refused: deciding uniqueness needs the values, and the index does not keep them."
```

```quiz
id: hx-the-size
question: Why is a hash index much smaller than a B-tree on a ninety-six character token?
options:
  - text: "The entry holds a fixed-width hash rather than the token itself"
    correct: true
    explain: "Entry width is what index size is made of, and the hash is the same width for any input."
  - text: "It indexes only a sample of the rows"
    explain: "Every row gets an entry, exactly as in a B-tree."
  - text: "It compresses the tokens"
    explain: "There is no compression involved; the value is simply not stored."
  - text: "It has fewer levels in the tree"
    explain: "A hash index is not a tree, but the saving comes from entry width rather than from structure."
```

```quiz
id: hx-duplicates
question: A column holds two hundred thousand copies of one value. Which index on it is smaller?
options:
  - text: "The B-tree, because it stores the key once with a list of pointers"
    correct: true
    explain: "Deduplication makes the B-tree several times smaller than the hash index on this data."
  - text: "The hash index, because its entries are narrower"
    explain: "Narrower entries lose to two hundred thousand of them in one bucket against one deduplicated key."
  - text: "They are the same size"
    explain: "The measurement in the lesson is about seven to one in favour of the B-tree."
  - text: "Neither index can be built on a column with duplicates"
    explain: "Both are fine with duplicates; only a unique index would object."
```

```quiz
id: hx-returnable
question: Why can a query asking only for the indexed column not be answered out of a hash index?
options:
  - text: "The index holds a hash, and a hash cannot be turned back into the value"
    correct: true
    explain: "The returnable property is false for a hash index column, so the table is always opened."
  - text: "The visibility map is not maintained for hash indexes"
    explain: "The visibility map belongs to the table and applies to any access method."
  - text: "Index-only scans require a multicolumn index"
    explain: "A single column B-tree can produce one perfectly well."
  - text: "The INCLUDE clause was not used"
    explain: "The column in question is the key column, and adding it twice would change nothing."
```

```quiz
id: hx-long-key
question: What happens when the indexed value is twelve thousand characters of incompressible text?
options:
  - text: "The B-tree refuses it with a maximum size error and the hash index takes it"
    correct: true
    explain: "A B-tree key has to fit in a page with room to spare; a hash entry is four bytes whatever arrives."
  - text: "Both refuse it"
    explain: "Only the B-tree has a key size limit."
  - text: "Both take it, with a warning"
    explain: "The B-tree raises an error, not a warning, and nothing is created."
  - text: "The B-tree truncates the key to the maximum length"
    explain: "PostgreSQL has no prefix index; the statement fails instead."
```

```quiz
id: hx-partial-size
question: Why is a partial hash index over five hundred rows of a half-million row table still megabytes in size?
options:
  - text: "The bucket array is sized from the table row count, not from the predicate"
    correct: true
    explain: "Which is why the partial index advice from the B-tree module does not carry over here."
  - text: "The predicate is stored with every entry"
    explain: "The predicate is stored once in the catalog."
  - text: "A partial hash index indexes every row and marks the rest"
    explain: "Only matching rows get entries, as with any partial index."
  - text: "The minimum size of any PostgreSQL index is several megabytes"
    explain: "The lesson builds a forty-eight kilobyte hash index on one row."
```

```quiz
id: hx-mysql
question: You write USING HASH on an index of an InnoDB table. What do you get?
options:
  - text: "A B-tree, with the catalog reporting BTREE"
    correct: true
    explain: "The clause is parsed and ignored, which is why the catalog is the only place that tells you."
  - text: "A hash index"
    explain: "InnoDB has no hash index. Only the MEMORY engine does."
  - text: "A syntax error"
    explain: "That is SQLite, which does not know the word at all."
  - text: "A warning saying the clause was ignored"
    explain: "There is no warning; the statement succeeds silently."
```

```mistakes
- mistake: "Reaching for a hash index on an integer or short text column"
  why: "The feature is remembered as the fast one for equality, with nothing attached about when."
  fix: "The saving is entry width. On a narrow column the hash index is a B-tree that has given up ranges and ordering for nothing. Measure both sizes before choosing."
- mistake: "Expecting the index to serve ORDER BY on the indexed column"
  why: "Every other index the course has built supplies an ordering for free."
  fix: "The entries are ordered by hash, which is no order at all. An ordering needs a B-tree, and the plan will show a sort if there is not one."
- mistake: "Declaring a hash index unique to enforce a constraint"
  why: "A unique index is the usual way to enforce uniqueness and the access method looks like a detail."
  fix: "The statement is refused outright. Uniqueness needs a B-tree, and the constraint should be declared rather than built."
- mistake: "Treating a partial hash index as a small index"
  why: "A partial B-tree over the same rows would be tiny, and the two read the same in the statement."
  fix: "The bucket array comes from the table size. Check pg_relation_size after building it rather than assuming."
- mistake: "Adding INCLUDE to a hash index to make a query covered"
  why: "The clause worked on the B-tree in the previous module."
  fix: "It is refused, and the key column is not returnable either, so a covered plan from a hash index is not available at all."
- mistake: "Believing USING HASH on an InnoDB table produced a hash index"
  why: "The statement succeeds, so there is nothing to suggest otherwise."
  fix: "Read index_type from information_schema.statistics. It will say BTREE."
- mistake: "Enabling the adaptive hash index because the name sounds relevant"
  why: "It is the only thing in InnoDB with the word hash in it."
  fix: "It is a cache the engine manages, not an index you declare, and on write-heavy workloads the latch on it costs more than the lookups save."
- mistake: "Putting a hash index on a low cardinality column such as a status"
  why: "The lookups are equalities, which is the one thing a hash index does."
  fix: "Equal keys deduplicate in a B-tree and do not in a hash index, so this is the case where the hash index is several times the larger. Use a B-tree, or a partial index on the rare value."
- mistake: "Assuming a hash index is unlogged or unsafe after a crash"
  why: "Hash indexes were not written to the log before PostgreSQL 10 and the advice outlived the version."
  fix: "They have been crash safe and replicated since 10. The reasons not to use one are the capabilities, not durability."
- mistake: "Trying a hash index on a type that has no hash operator class"
  why: "Most common types have one, so the failure arrives unexpectedly on a geometric or range type."
  fix: "The error names the type and the access method. Check pg_opclass for the method before planning around an index that cannot exist."
```

## Practice

```task
id: hx-equality-and-everything-else
title: "One question answered, three refused"
goal: |
  Build a hash index beside a B-tree on the same wide column and establish what each of them serves.

  Work in `/home/learner/lab/hx-lab/one`. Create a table `xh_a` with a `bigserial` primary key `id`, a `text` column `token` and an `int` column `cust`, created `with (parallel_workers = 0)`. Fill it with 300,000 rows where the token is the `md5` of `g` concatenated with the `md5` of `g` plus one and the customer is `g % 500` plus one, then `analyze` the table. Create a B-tree `xh_a_b` on `(token)` and a hash index `xh_a_h` on `(token)`.

  Write these four files in that folder:

  - `size.txt`, the word `smaller` if the hash index is less than half the size of the B-tree and `not smaller` otherwise, decided by `pg_relation_size` in SQL.
  - `eq.txt`, the first line of the plan for a query selecting `cust` where the token equals the token of the row whose `id` is 42, taken after dropping `xh_a_b`, with leading spaces stripped.
  - `range.txt`, the first line of the plan for the same query with the condition changed to the token being greater than the single character `f`, with leading spaces stripped.
  - `sort.txt`, the count of lines containing `Sort Key` in the plan for the five lowest tokens ordered by the token.

  Take every plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/hx-lab/one
setup: |
  mkdir -p /home/learner/lab/hx-lab/one
  rm -f /home/learner/lab/hx-lab/one/size.txt /home/learner/lab/hx-lab/one/eq.txt /home/learner/lab/hx-lab/one/range.txt /home/learner/lab/hx-lab/one/sort.txt
  psql -q -c "drop table if exists xh_a" 2>/dev/null
  true
hints:
  - "Keep the token of row 42 in a shell variable, because the condition needs the exact value."
  - "`grep -c` exits non-zero when it counts nothing, so finish that command with `|| true`."
  - "A `case` expression in SQL turns the size comparison into the word the check is looking for."
checks:
  - name: "the hash index is less than half the size"
    run: cat /home/learner/lab/hx-lab/one/size.txt
    expect: "smaller"
  - name: "the equality goes through the hash index"
    run: cat /home/learner/lab/hx-lab/one/eq.txt
    expect: "Index Scan using xh_a_h on xh_a"
  - name: "the range does not"
    run: cat /home/learner/lab/hx-lab/one/range.txt
    expect: "Seq Scan on xh_a"
  - name: "the ordering costs a sort"
    run: cat /home/learner/lab/hx-lab/one/sort.txt
    expect: "1"
solution: |
  mkdir -p /home/learner/lab/hx-lab/one
  cd /home/learner/lab/hx-lab/one
  psql -q -c "create table xh_a (id bigserial primary key, token text not null, cust int not null) with (parallel_workers = 0)" -c "insert into xh_a (token, cust) select md5(g::text) || md5((g + 1)::text), (g % 500) + 1 from generate_series(1, 300000) g" -c "analyze xh_a" -c "create index xh_a_b on xh_a (token)" -c "create index xh_a_h on xh_a using hash (token)"
  psql -tA -c "select case when pg_relation_size('xh_a_h') * 2 < pg_relation_size('xh_a_b') then 'smaller' else 'not smaller' end" > size.txt
  psql -q -c "drop index xh_a_b"
  T=$(psql -tAc "select token from xh_a where id = 42")
  psql -tAq -c "explain (costs off) select cust from xh_a where token = '$T'" | sed -n '1p' | sed 's/^ *//' > eq.txt
  psql -tAq -c "explain (costs off) select cust from xh_a where token > 'f'" | sed -n '1p' | sed 's/^ *//' > range.txt
  psql -tAq -c "explain (costs off) select token from xh_a order by token limit 5" | grep -c "Sort Key" > sort.txt || true
  cat size.txt eq.txt range.txt sort.txt
```

```task
id: hx-what-it-will-not-take
title: "Four refusals and two acceptances"
goal: |
  Collect what `create index` will not do with a hash index, and the two things it will.

  Work in `/home/learner/lab/hx-lab/two`. Create a table `xh_b` with a `bigserial` primary key `id`, a `text` column `token`, an `int` column `cust` and a `text` column `note`, created `with (parallel_workers = 0)`. Fill it with 100,000 rows where the token is the `md5` of `g`, the customer is `g % 400` plus one and the note is the letter `n` followed by `g`, then `analyze` the table.

  Write these four files:

  - `refused.txt`, four lines, each the error line from attempting a hash index on `(token, cust)`, a unique hash index on `(token)`, a hash index on `(token) include (cust)` and a hash index on `(token desc)`, in that order. Keep only lines beginning with the word `ERROR`.
  - `kinds.txt`, four lines, the part of each of those messages that follows the words does not support, in the same order.
  - `built.txt`, the word `built` if both a partial hash index `xh_b_p` on `(cust) where cust = 7` and an expression hash index `xh_b_e` on `(lower(note))` were created, decided by counting the two names in `pg_index`, and `not built` otherwise.
  - `plan.txt`, the last line containing the word `Index` in the plan for a query selecting `id` where the lowercase note equals the letter `n` followed by 99, with leading spaces stripped.

  Take the plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/hx-lab/two
setup: |
  mkdir -p /home/learner/lab/hx-lab/two
  rm -f /home/learner/lab/hx-lab/two/refused.txt /home/learner/lab/hx-lab/two/kinds.txt /home/learner/lab/hx-lab/two/built.txt /home/learner/lab/hx-lab/two/plan.txt
  psql -q -c "drop table if exists xh_b" 2>/dev/null
  true
hints:
  - "psql writes the error to standard error, so redirect it with `2>&1` before the grep."
  - "Grouping the four attempts in braces lets one redirection collect all four error lines."
  - "`tail -1` picks the last matching line of the plan, which is the index condition."
checks:
  - name: "four statements were refused"
    run: wc -l < /home/learner/lab/hx-lab/two/refused.txt
    expect: "4"
  - name: "each refusal names something the access method does not support"
    run: cat /home/learner/lab/hx-lab/two/kinds.txt
    expect: |
      multicolumn indexes
      unique indexes
      included columns
      ASC/DESC options
  - name: "a predicate and an expression are both accepted"
    run: cat /home/learner/lab/hx-lab/two/built.txt
    expect: "built"
  - name: "the expression index serves the equality"
    run: cat /home/learner/lab/hx-lab/two/plan.txt
    expect: "Index Cond: (lower(note) = 'n99'::text)"
solution: |
  mkdir -p /home/learner/lab/hx-lab/two
  cd /home/learner/lab/hx-lab/two
  psql -q -c "create table xh_b (id bigserial primary key, token text not null, cust int not null, note text not null) with (parallel_workers = 0)" -c "insert into xh_b (token, cust, note) select md5(g::text), (g % 400) + 1, 'n' || g from generate_series(1, 100000) g" -c "analyze xh_b"
  { psql -c "create index xh_b_m on xh_b using hash (token, cust)" 2>&1 | grep -E "^ERROR"
    psql -c "create unique index xh_b_u on xh_b using hash (token)" 2>&1 | grep -E "^ERROR"
    psql -c "create index xh_b_i on xh_b using hash (token) include (cust)" 2>&1 | grep -E "^ERROR"
    psql -c "create index xh_b_d on xh_b using hash (token desc)" 2>&1 | grep -E "^ERROR"
  } > refused.txt
  sed 's/.*does not support //' refused.txt > kinds.txt
  psql -q -c "create index xh_b_p on xh_b using hash (cust) where cust = 7" -c "create index xh_b_e on xh_b using hash (lower(note))"
  psql -tA -c "select case when count(*) = 2 then 'built' else 'not built' end from pg_index where indexrelid::regclass::text in ('xh_b_p', 'xh_b_e')" > built.txt
  psql -tAq -c "explain (costs off) select id from xh_b where lower(note) = 'n99'" | grep "Index" | tail -1 | sed 's/^ *//' > plan.txt
  cat refused.txt kinds.txt built.txt plan.txt
```

```task
id: hx-the-key-and-the-value
title: "A key no B-tree will take, and a value no hash index will give back"
goal: |
  Establish the one case where only a hash index works and the one thing it can never do, then check what the other two engines make of the clause.

  Work in `/home/learner/lab/hx-lab/three`. Create a table `xh_c` with a `bigserial` primary key `id` and a `text` column `v`, and insert one row whose value is the concatenation of the `md5` of every integer from 1 to 400, which is twelve thousand eight hundred characters of incompressible text.

  Write these four files:

  - `long.txt`, two lines: the error line from attempting a B-tree `xh_c_b` on `(v)`, keeping only the line beginning with the word `ERROR`, then the word `accepted` once a hash index `xh_c_h` on `(v)` has succeeded.
  - `prop.txt`, one line per index on `xh_c`, each the index name, the access method name and whether the first column is returnable, separated by the vertical bar, ordered by the index name.
  - `mysql.txt`, the index type MySQL reports for an index created with USING HASH on an InnoDB table `xh_m` holding a `varchar(96)` column `token` and three rows.
  - `sqlite.txt`, the first line SQLite prints when asked to create an index with USING HASH on a table `t` with a `text` column `token`, in a database file `xh.db` in that folder.
folder: /home/learner/lab/hx-lab/three
setup: |
  mkdir -p /home/learner/lab/hx-lab/three
  rm -f /home/learner/lab/hx-lab/three/long.txt /home/learner/lab/hx-lab/three/prop.txt /home/learner/lab/hx-lab/three/mysql.txt /home/learner/lab/hx-lab/three/sqlite.txt /home/learner/lab/hx-lab/three/xh.db
  psql -q -c "drop table if exists xh_c" 2>/dev/null
  mysql learner -N -B -e "drop table if exists xh_m" 2>/dev/null
  true
hints:
  - "`string_agg` over `generate_series` builds the long value in one statement."
  - "`pg_index_column_has_property` takes the index, the column number and the name of the property."
  - "The index type MySQL reports lives in the `index_type` column of `information_schema.statistics`."
checks:
  - name: "the B-tree refuses the key and the hash index takes it"
    run: sed 's/requires [0-9]* bytes/requires N bytes/' /home/learner/lab/hx-lab/three/long.txt
    expect: |
      ERROR:  index row requires N bytes, maximum size is 8191
      accepted
  - name: "the hash index cannot return its column"
    run: cat /home/learner/lab/hx-lab/three/prop.txt
    expect: |
      xh_c_h|hash|f
      xh_c_pkey|btree|t
  - name: "MySQL stored a B-tree"
    run: cat /home/learner/lab/hx-lab/three/mysql.txt
    expect: "BTREE"
  - name: "SQLite will not parse the clause"
    run: cat /home/learner/lab/hx-lab/three/sqlite.txt
    expect: 'Error: in prepare, near "using": syntax error'
solution: |
  mkdir -p /home/learner/lab/hx-lab/three
  cd /home/learner/lab/hx-lab/three
  psql -q -c "create table xh_c (id bigserial primary key, v text)" -c "insert into xh_c (v) select string_agg(md5(g::text), '') from generate_series(1, 400) g"
  psql -c "create index xh_c_b on xh_c (v)" 2>&1 | grep -E "^ERROR" > long.txt
  psql -q -c "create index xh_c_h on xh_c using hash (v)" && echo "accepted" >> long.txt
  psql -tA -F'|' -c "select i.indexrelid::regclass as index, a.amname, pg_index_column_has_property(i.indexrelid, 1, 'returnable') from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am a on a.oid = c.relam where i.indrelid = 'xh_c'::regclass order by i.indexrelid::regclass::text" > prop.txt
  mysql learner -N -B -e "create table xh_m (id int, token varchar(96)) engine=InnoDB; insert into xh_m values (1, md5('1')), (2, md5('2')), (3, md5('3')); create index xh_m_h on xh_m (token) using hash"
  mysql learner -N -B -e "select index_type from information_schema.statistics where table_name = 'xh_m'" > mysql.txt
  sqlite3 xh.db "create table t (id integer primary key, token text)"
  sqlite3 xh.db "create index t_h on t (token) using hash" 2>&1 | head -1 > sqlite.txt
  cat long.txt prop.txt mysql.txt sqlite.txt
```
