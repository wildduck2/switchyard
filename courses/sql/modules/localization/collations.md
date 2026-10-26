---
id: collations
title: "Collations"
summary: "The previous lesson set a sort order for a whole database and could not change it afterwards. A collation is the same rule applied at a scale you can change - to a column, to an index, to one comparison in one query. This lesson imports the operating system's locales into the catalog, puts two different sort orders on two columns of one table, collects the refusal a comparison between them earns, creates a collation of its own, and then shows the thing that matters in production: an index is built in one collation and is no use at all to a query asking for another."
minutes: 50
objectives:
  - Read the collations a cluster has, and which provider each one comes from
  - Import the operating system's locales into the catalog as collations
  - Apply a collation to a column, to an index and to a single comparison
  - Explain the refusal a comparison between two explicitly collated columns earns
  - Create a collation, and read what the catalog recorded for it
  - Say why an index in one collation cannot answer a query in another
  - Say what equality means under a libc collation, and why a unique constraint is case sensitive
sources:
  - title: "PostgreSQL collation support"
    url: https://www.postgresql.org/docs/18/collation.html
  - title: "PostgreSQL CREATE COLLATION"
    url: https://www.postgresql.org/docs/18/sql-createcollation.html
resources:
  - kind: reference
    title: "PostgreSQL operator classes and operator families"
    url: https://www.postgresql.org/docs/18/indexes-opclass.html
  - kind: reference
    title: "MySQL character sets, collations and unicode"
    url: https://dev.mysql.com/doc/refman/8.4/en/charset.html
  - kind: reference
    title: "SQLite collating sequences"
    url: https://www.sqlite.org/datatype3.html#collating_sequences
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The last lesson ended on a wall. A database's `LC_COLLATE` is fixed when the database is created, and the only way to a different one is a new database and a dump and restore. If that were the whole story, a cluster would be stuck with one sort order for everything in it.

It is not the whole story. A collation is the same kind of rule - a named sort order and a set of case and classification tables - but it is a catalog object, and it can be attached to things much smaller than a database. A column can have one. An index can have one. A single comparison in a single query can have one, written inline, overriding everything underneath it.

The database's `LC_COLLATE` is just the default that applies when nothing nearer says otherwise. This lesson is about saying otherwise, and about the one place where doing so costs real money.

## What a cluster starts with

Count them.
```console runnable
$ psql -tA -c "select count(*) from pg_collation"
915
```
Nine hundred and fifteen, which is a lot of rules for a sandbox that has three locales. Group them by where they come from.
```console runnable
$ psql -tA -F '|' -c "select collprovider, count(*) from pg_collation group by collprovider order by 1"
b|3
c|3
d|1
i|908
```
Four providers, named by one letter each. `i` is ICU, the Unicode consortium's library, and it accounts for nine hundred and eight of them - a locale for almost every written language, compiled into the library rather than installed on the machine. The next lesson is about those. `c` is the C library, which here has only three because the machine has only three locales. `b` is PostgreSQL's own built-in provider, new enough that a lot of documentation does not mention it. And `d` is the one row that means default.

Look at everything that is not ICU.
```console runnable
$ psql -tA -F '|' -c "select collname, collprovider, collencoding, collisdeterministic from pg_collation where collprovider <> 'i' order by oid"
default|d|-1|t
pg_c_utf8|b|6|t
C|c|-1|t
POSIX|c|-1|t
ucs_basic|b|6|t
pg_unicode_fast|b|6|t
C.utf8|c|6|t
```
Seven rows, and every one of them is worth knowing.

`default` is not a collation. It is a marker meaning *whatever the database was created with*, and it is what a column gets when you do not say. `C` and `POSIX` are the C library's minimal locale under both its names, and they sort by byte value. `C.utf8` is the same sort order with a declared encoding. `pg_c_utf8`, `ucs_basic` and `pg_unicode_fast` come from the built-in provider: `ucs_basic` sorts by Unicode code point, which for UTF-8 is the same order as by byte, and the other two are PostgreSQL's own fast implementations of C-like and Unicode-ish behaviour that do not depend on any external library.

The `collencoding` column is `-1` for the ones that work in any encoding and `6` - the number for UTF8, from the previous lesson's table - for the ones that are encoding specific. And `collisdeterministic` is `t` for all seven, which will matter two lessons from now.

Here is what this database's `default` resolves to.
```console runnable
$ psql -tA -F '|' -c "select datcollate, datctype, datlocprovider from pg_database where datname = current_database()"
C.UTF-8|C.UTF-8|c
```
`C.UTF-8` for both categories, from the `c` provider. So every text column in this database that does not say otherwise sorts by byte value.

## Importing the locales the machine has

The German locale was generated in the previous lesson and the server can see it. Try to use it as a collation.
```console runnable
$ psql -c "create table co_z (a text collate \"de_DE.utf8\")" 2>&1 | head -3
ERROR:  collation "de_DE.utf8" for encoding "UTF8" does not exist
LINE 1: create table co_z (a text collate "de_DE.utf8")
                                  ^
```
`collation "de_DE.utf8" for encoding "UTF8" does not exist`. The locale exists, the server can use it for `lc_time`, and there is still no collation of that name - because collations are catalog rows, and nobody created one.

The rows are created in bulk, by a function that reads `locale -a` and makes a collation for every locale that matches the database's encoding.
```console runnable
$ psql -tA -c "select pg_import_system_collations('pg_catalog')"
4
```
Four. Two locales were generated in the previous lesson and each one produced two rows.
```console runnable
$ psql -tA -F '|' -c "select collname, collprovider, collencoding, collcollate, collversion from pg_collation where collname like 'de_DE%' or collname like 'es_ES%' order by collname"
de-DE-x-icu|i|-1||153.136
de_DE|c|6|de_DE.utf8|2.43
de_DE.utf8|c|6|de_DE.utf8|2.43
es-ES-x-icu|i|-1||153.136.48
es_ES|c|6|es_ES.utf8|2.43
es_ES.utf8|c|6|es_ES.utf8|2.43
```
Six rows, and two things to notice.

The two libc rows per locale are the full name and a stripped alias - `de_DE.utf8` and `de_DE` - both with the same `collcollate`, so either spelling works and they are the same rule. Their `collversion` is `2.43`, the C library's version, recorded so the server can tell if it changes.

The ICU rows for the same languages were there all along, under names like `de-DE-x-icu`, with versions from ICU rather than from glibc. And `es-ES-x-icu` has a three part version where `de-DE-x-icu` has two, because Spanish has tailoring data of its own that German does not. [[the-catalogs]] has the rest of `pg_collation`.
```console runnable
$ psql -tA -c "select count(*) from pg_collation"
919
```
Nine hundred and nineteen. `pg_import_system_collations` is what `initdb` runs when it builds a cluster, which is why a cluster built on a machine with fifty locales starts with fifty times two libc collations and this one started with three.

## Two columns, two orders

Now put two different rules in one table.
```console runnable
$ psql -q -c "create table co_x (a text collate \"de_DE.utf8\", b text collate \"C\")" -c "insert into co_x values ('a','a'), ('B','B'), ('c','c'), ('D','D')" && psql -tA -c "select count(*) from co_x"
4
$ psql -tA -F '|' -c "select attname, collname from pg_attribute a join pg_collation c on c.oid = a.attcollation where attrelid = 'co_x'::regclass and attnum > 0 order by attnum"
a|de_DE.utf8
b|C
```
Two columns holding the same four strings, and the catalog records a different collation for each. `pg_attribute.attcollation` is the column's collation and joins straight to `pg_collation`.

Sort by each one.
```console runnable
$ psql -tA -c "select string_agg(a, ',' order by a) from co_x"
a,B,c,D
$ psql -tA -c "select string_agg(b, ',' order by b) from co_x"
B,D,a,c
```
`a,B,c,D` from the German column and `B,D,a,c` from the C column, from one table in one query each. This is the thing a database-wide setting cannot do.

The collation is a property of the column, not of the statement, so `order by a` did not have to mention it. But a statement can override it.
```console runnable
$ psql -tA -c "select string_agg(a, ',' order by a collate \"C\") from co_x"
B,D,a,c
```
`B,D,a,c`, from the German column, because the `COLLATE` clause attached to the expression beat the column's own collation. That is the smallest scale this works at, and it is the one to reach for when a query wants a different order than the column was designed for.

Now compare the two columns with each other.
```console runnable
$ psql -tA -c "select a < b from co_x limit 1" 2>&1 | head -3
ERROR:  could not determine which collation to use for string comparison
HINT:  Use the COLLATE clause to set the collation explicitly.
```
`could not determine which collation to use for string comparison`, with a hint naming the fix. This is the collation conflict, and the rule behind it is worth stating exactly: when an operator that needs a collation gets two inputs whose collations were both set explicitly and they disagree, PostgreSQL refuses. It does not pick one, it does not prefer the left, and it does not fall back to the database default.

A column's collation counts as explicit. A literal's does not - a literal is collatable but takes its collation from whatever it is compared against, which is why every comparison in this lesson between a column and a string has worked without complaint.

Say which one you mean and it goes through.
```console runnable
$ psql -tA -c "select a < b collate \"C\" from co_x limit 1" 2>&1 | head -2
f
```
`f`, because under `C` the lowercase `a` is above the uppercase `B`. The same comparison with `collate "de_DE.utf8"` would be `t`. Both are correct answers to different questions, which is exactly why the server refuses to guess.

Not every operator needs a collation.
```console runnable
$ psql -tA -c "select a || b from co_x limit 1" 2>&1 | head -2
aa
```
`aa`, no refusal. Concatenation does not compare anything, so it does not need a sort order, so a conflict between its inputs is harmless. The refusal happens only where the collation actually changes the result - comparison, ordering, pattern matching, and the aggregates and index entries built on them.

## A collation of your own

`CREATE COLLATION` makes a catalog row pointing at a locale.
```console runnable
$ psql -c "CREATE COLLATION co_de (provider = libc, locale = 'de_DE.utf8')"
CREATE COLLATION
$ psql -tA -F '|' -c "select collname, collprovider, collcollate, collctype, collversion from pg_collation where collname = 'co_de'"
co_de|c|de_DE.utf8|de_DE.utf8|2.43
```
`co_de`, provider `c`, both categories `de_DE.utf8`, version `2.43`. Functionally identical to the imported `de_DE.utf8` - the point of making one is the name. A collation called `co_de` in your schema is a layer of indirection: if the underlying locale name changes, or you move to ICU, the columns that reference `co_de` do not have to be found and edited. They do have to be reindexed, which the sixth lesson in this module is about.

It works the moment it exists.
```console runnable
$ psql -tA -F '|' -c "select 'a' < 'B' collate co_de, 'a' < 'B' collate \"C\""
t|f
```
`t` and `f` - the German rule says lowercase `a` sorts before uppercase `B`, the C rule says it does not.

There is a shorter form that copies an existing collation.
```console runnable
$ psql -c "CREATE COLLATION co_de2 FROM \"de_DE.utf8\"" 2>&1 | head -2
CREATE COLLATION
```
`CREATE COLLATION ... FROM` takes everything from the named collation, which is the right way to make an alias and the wrong way to make something you intend to differ later.

A locale that is not installed is refused at creation time, not at use time.
```console runnable
$ psql -c "CREATE COLLATION co_bad (provider = libc, locale = 'xx_YY.utf8')" 2>&1 | head -3
ERROR:  could not create locale "xx_YY.utf8": No such file or directory
DETAIL:  The operating system could not find any locale data for the locale name "xx_YY.utf8".
```
`could not create locale`, with a detail line saying the operating system has no data for that name. The server asked the C library to build the locale right there in the `CREATE COLLATION`, so a typo is caught immediately rather than at the first comparison - which is better than the behaviour of the settings in the previous lesson in exactly one way, and the same in every other.

## The index remembers which collation it was built in

This is the section that costs money. Build a table of two hundred thousand strings in the German collation, with an index.
```console runnable
$ psql -q -c "create table co_big (w text collate \"de_DE.utf8\")" -c "insert into co_big select md5(g::text) from generate_series(1, 200000) g" -c "create index co_big_w on co_big (w)" -c "vacuum analyze co_big" && psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('co_big_w')) from co_big"
200000|11 MB
$ psql -tA -F '|' -c "select i.relname, c.collname, x.indisunique from pg_index x join pg_class i on i.oid = x.indexrelid join pg_collation c on c.oid = x.indcollation[0] where x.indrelid = 'co_big'::regclass order by i.relname"
co_big_w|de_DE.utf8|f
```
The `vacuum analyze` at the end is not decoration. An index only scan is allowed only for table pages the visibility map says are entirely visible, and that map is set by vacuum rather than by analyze - so without it the plans below flip between an index only scan and a bitmap scan depending on what ran before. Two hundred thousand rows and an eleven megabyte index, which the catalog records as being in `de_DE.utf8`. `pg_index.indcollation` is an array with one entry per indexed column, and it is zero based, which is a detail that will waste your afternoon if you do not know it.

That recorded collation is not documentation. It is the order the entries are physically in.
```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from co_big order by w limit 5"
                   QUERY PLAN
------------------------------------------------
 Limit
   ->  Index Only Scan using co_big_w on co_big
(2 rows)
```
`Index Only Scan`, no sort node. The query asked for rows in `w` order, `w` is in the German collation, the index is in the German collation, so the first five index entries are the answer and the server reads five of them.

Ask for the same rows in a different order.
```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from co_big order by w collate \"C\" limit 5"
           QUERY PLAN
---------------------------------
 Limit
   ->  Sort
         Sort Key: w COLLATE "C"
         ->  Seq Scan on co_big
(4 rows)
```
`Sort`, with `Sort Key: w COLLATE "C"`, over a sequential scan of the whole table. The index is still there, still eleven megabytes, still perfectly valid - and completely useless, because the order its entries are in is not the order the query wants. Two hundred thousand rows get read and sorted to return five.

That is the whole lesson in one plan. An index is a sorted structure, a collation is what sorted it, and an index in the wrong collation is not a partially useful index. It is no index at all. [[explain-and-the-planner]] has how to read these plans in general.

The same mechanism causes the single most common surprise in this subject. Ask for a prefix.
```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from co_big where w like 'ab%'"
          QUERY PLAN
------------------------------
 Seq Scan on co_big
   Filter: (w ~~ 'ab%'::text)
(2 rows)
```
`Seq Scan`, with the pattern as a filter. There is an index on exactly that column and the planner did not use it. This is the behaviour that generates the bug reports.

The reason is that `LIKE 'ab%'` is only answerable by an index if the index's order agrees that everything starting with `ab` sits together in one contiguous range. Under `C` that is true, because the comparison is byte by byte. Under any real language collation it is false - a collation that sorts an accented letter next to its unaccented form, or ignores a hyphen, does not keep prefixes contiguous. So the planner cannot turn the pattern into a range.

Force it to use the index anyway and the plan says what is actually possible.
```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "set enable_seqscan = off" -c "explain (costs off) select w from co_big where w like 'ab%'"
                QUERY PLAN
------------------------------------------
 Index Only Scan using co_big_w on co_big
   Filter: (w ~~ 'ab%'::text)
(2 rows)
```
Now it uses the index, and look at what is missing: there is no `Index Cond`. Only a `Filter`. The server is reading every one of the two hundred thousand index entries and testing each against the pattern, because it cannot narrow the range to a prefix. That is strictly worse than the sequential scan it chose by itself, which is why it chose the other one when left alone.

The fix is an index whose order does keep prefixes together.
```console runnable
$ psql -q -c "create index co_big_wp on co_big (w collate \"C\" text_pattern_ops)" -c "vacuum analyze co_big" && psql -q -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from co_big where w like 'ab%'"
                         QUERY PLAN
------------------------------------------------------------
 Index Only Scan using co_big_wp on co_big
   Index Cond: ((w ~>=~ 'ab'::text) AND (w ~<~ 'ac'::text))
   Filter: (w ~~ 'ab%'::text)
(3 rows)
```
`Index Only Scan`, and now there is an `Index Cond` - `w ~>=~ 'ab'` and `w ~<~ 'ac'`, a range. Those operators with the tildes are the pattern operator class's own comparisons, which is what `text_pattern_ops` supplies: a btree ordering that is byte-wise regardless of the column's collation. The `COLLATE "C"` and the `text_pattern_ops` are both saying the same thing in different places, and either alone would do; written together they are explicit. [[the-other-index-types]] covers operator classes properly.

The `Filter` line is still there, because `~>=~` and `~<~` get the range and the real `LIKE` still has to be rechecked on each row. That is normal and cheap.

So now the table has two indexes.
```console runnable
$ psql -tA -F '|' -c "select i.relname, c.collname, pg_size_pretty(pg_relation_size(i.oid)) from pg_index x join pg_class i on i.oid = x.indexrelid join pg_collation c on c.oid = x.indcollation[0] where x.indrelid = 'co_big'::regclass order by i.relname"
co_big_w|de_DE.utf8|11 MB
co_big_wp|C|11 MB
```
Eleven megabytes each, the same column twice, in two different orders, for two different questions. That is the real price of a language collation on a column you also want to prefix-search: two indexes instead of one, and twenty-two megabytes instead of eleven. [[indexes]] has the general version of this trade.

A query can also reach for the second index explicitly.
```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from co_big where w collate \"C\" like 'ab%'" 2>&1 | head -6
                         QUERY PLAN
------------------------------------------------------------
 Index Only Scan using co_big_wp on co_big
   Index Cond: ((w ~>=~ 'ab'::text) AND (w ~<~ 'ac'::text))
   Filter: ((w)::text ~~ 'ab%'::text)
(3 rows)
```
The same plan, from a query that collated the column rather than relying on the index's own collation. Note the `Filter` is now on `(w)::text` - the collate clause made it an expression - and the `Index Cond` is identical. Either spelling finds the index.

## What equality means

Sorting is the obvious half of a collation. Equality is the half that bites.
```console runnable
$ psql -tA -F '|' -c "select 'ana' = 'Ana' collate \"de_DE.utf8\", 'ana' = 'Ana' collate \"C\", 'ana' < 'Ana' collate \"de_DE.utf8\""
f|f|t
```
`f`, `f`, `t`. Under the German locale, `ana` does not equal `Ana` - and it sorts before it. Under `C` it does not equal it either. Every libc collation PostgreSQL can import is case sensitive and accent sensitive for equality, because that is what the C library's `strcoll` does.

Which means this.
```console runnable
$ psql -q -c "create table co_u (n text collate \"de_DE.utf8\" unique)" -c "insert into co_u values ('Ana')" && psql -c "insert into co_u values ('ana')" 2>&1 | head -2
INSERT 0 1
$ psql -tA -c "select string_agg(n, ',' order by n) from co_u"
ana,Ana
```
`INSERT 0 1`. A unique constraint on a German-collated column accepted both `Ana` and `ana`, and the table now holds two rows that most people would call the same name. Both are there, and the German collation puts the lowercase one first.

This is correct behaviour and it is almost never what the application wanted. The usual fix is to fold the case in an index.
```console runnable
$ psql -c "create unique index co_u_fold on co_u (lower(n))" 2>&1 | head -3
ERROR:  could not create unique index "co_u_fold"
DETAIL:  Key (lower(n))=(ana) is duplicated.
```
`could not create unique index`, with a detail naming the duplicated key - `lower(n)` is `ana` for both rows. The index refuses to be built because the data already violates it, which is the right time to find out. A unique index on `lower(n)` is the standard way to make a name column case-insensitively unique, and [[constraints]] has the rest of that pattern.

There is another way, and it is the reason the `collisdeterministic` column exists.
```console runnable
$ psql -tA -F '|' -c "select collname, collisdeterministic from pg_collation where collname in ('de_DE.utf8', 'pg_c_utf8', 'unicode') order by collname"
de_DE.utf8|t
pg_c_utf8|t
unicode|t
```
All three `t`. A deterministic collation is one where two strings that compare equal really are byte-identical; a nondeterministic one can call two different byte strings equal, which is how a collation can be case-insensitive or accent-insensitive all by itself. Every collation this cluster has is deterministic. Making one that is not, and the things that stop working when you do, is two lessons from here.

## Other engines

MySQL puts the collation on the column too, and has done since long before PostgreSQL.
```console runnable
$ mysql learner -N -B -e "select @@character_set_server, @@collation_server, @@collation_database"
utf8mb4	utf8mb4_0900_ai_ci	utf8mb4_0900_ai_ci
```
`utf8mb4` and `utf8mb4_0900_ai_ci` - and that name is the whole difference between the two engines in this subject. `0900` is the Unicode version, `ai` is accent insensitive and `ci` is case insensitive. MySQL's default collation ignores case and accents.

The family has four members.
```console runnable
$ mysql learner -N -B -e "select collation_name, is_default, pad_attribute from information_schema.collations where character_set_name = 'utf8mb4' and collation_name like 'utf8mb4_0900%' order by collation_name limit 4"
utf8mb4_0900_ai_ci	Yes	NO PAD
utf8mb4_0900_as_ci		NO PAD
utf8mb4_0900_as_cs		NO PAD
utf8mb4_0900_bin		NO PAD
```
`ai_ci` is the default, `as_ci` is accent sensitive and case insensitive, `as_cs` is sensitive to both, and `bin` compares bytes. The `pad_attribute` of `NO PAD` means trailing spaces count, which was not true of MySQL's older collations and is a real migration hazard.

The column syntax is almost identical to PostgreSQL's.
```console runnable
$ mysql learner -N -B -e "create table co_m (a varchar(10) collate utf8mb4_0900_ai_ci, b varchar(10) collate utf8mb4_bin); insert into co_m values ('a','a'),('B','B'),('c','c'),('D','D'); select group_concat(a order by a) from co_m; select group_concat(b order by b) from co_m"
a,B,c,D
B,D,a,c
$ mysql learner -N -B -e "select column_name, collation_name from information_schema.columns where table_name = 'co_m' order by ordinal_position"
a	utf8mb4_0900_ai_ci
b	utf8mb4_bin
```
The same two orders from the same four strings, and `information_schema.columns` reporting a collation per column. So far this is PostgreSQL with different names.

Then compare the two columns.
```console runnable
$ mysql learner -N -B -e "select a = b from co_m limit 1" 2>&1 | head -3
1
```
`1`. No refusal. Where PostgreSQL stops and makes you say which collation you meant, MySQL applies coercibility rules, picks one, and answers. That is more convenient and it is how a query quietly gets a case sensitivity you did not ask for.

The equality differences are the point.
```console runnable
$ mysql learner -N -B -e "set names utf8mb4; select 'ana' = 'Ana' collate utf8mb4_0900_ai_ci, 'ana' = 'Ana' collate utf8mb4_bin, 'ana' = 'Ana' collate utf8mb4_0900_as_cs"
1	0	0
```
`1`, `0`, `0`. Under the default collation `ana` equals `Ana`. Under `bin` and under `as_cs` it does not. The `set names utf8mb4` at the front is needed because this client's character set is `latin1`, from the previous lesson, and a `latin1` literal cannot be compared under a `utf8mb4` collation.

And so the constraint behaves the other way round from PostgreSQL's.
```console runnable
$ mysql learner -N -B -e "create table co_u (n varchar(10) collate utf8mb4_0900_ai_ci unique); insert into co_u values ('Ana')" && mysql learner -N -B -e "insert into co_u values ('ana')" 2>&1 | head -2
ERROR 1062 (23000) at line 1: Duplicate entry 'ana' for key 'co_u.n'
```
`ERROR 1062 (23000): Duplicate entry 'ana' for key 'co_u.n'`. The same two inserts that PostgreSQL accepted are refused here, by a unique key on a column nobody collated explicitly, because the server's default collation is case insensitive.

That one difference accounts for an enormous number of bugs found while porting between the two. An application built on MySQL gets case-insensitive names, logins and lookups for free and does not know it; moved to PostgreSQL it gets duplicates it never had, and every one of them looks like a data problem rather than a collation problem.

SQLite has three collations and they are exactly as described in the previous lesson, but it does put them on columns.
```console runnable
$ cd /home/learner/lab && sqlite3 co.db "create table t (a text collate nocase, b text); insert into t values ('a','a'),('B','B'),('c','c'),('D','D'); select group_concat(a) from (select a from t order by a); select group_concat(b) from (select b from t order by b)"
a,B,c,D
B,D,a,c
$ cd /home/learner/lab && sqlite3 co.db "select 'ana' = 'Ana', 'ana' = 'Ana' collate nocase"
0|1
```
The same two orders, and `0|1` for the two equality tests - `NOCASE` makes `ana` equal `Ana`, which is MySQL's behaviour reached with a different spelling. The reach is narrower: `NOCASE` folds the twenty-six ASCII letters and nothing else.

Indexes carry a collation here too.
```console runnable
$ cd /home/learner/lab && sqlite3 co.db "create index ti on t (a collate binary); select name, sql from sqlite_master where type = 'index'"
ti|CREATE INDEX ti on t (a collate binary)
$ cd /home/learner/lab && sqlite3 co.db "select sql from sqlite_master where name = 't'"
CREATE TABLE t (a text collate nocase, b text)
```
The index and the table both store their definition as the text you typed, which is how SQLite records everything, and the `collate` clauses are in there. The rules are the same as PostgreSQL's - an index in `BINARY` does not serve a query in `NOCASE` - with three collations to get wrong instead of nine hundred.
```console runnable
$ psql -q -c "DROP TABLE IF EXISTS co_x" -c "DROP TABLE IF EXISTS co_big" -c "DROP TABLE IF EXISTS co_u" -c "DROP TABLE IF EXISTS co_z" -c "DROP COLLATION IF EXISTS co_de" -c "DROP COLLATION IF EXISTS co_de2" && mysql learner -N -B -e "drop table if exists co_m; drop table if exists co_u" && rm -f /home/learner/lab/co.db && echo tidy
tidy
```
Tidied up. The four imported collations are still in the catalog, which is where a real cluster would want them.

```quiz
id: co-column-vs-database
question: "A database was created with LC_COLLATE C.UTF-8. What sort order does a text column in it have?"
options:
  - text: The database's, unless the column names a collation of its own
    correct: true
  - text: The database's always, because the database setting cannot be overridden
    correct: false
  - text: Whatever the session's lc_collate parameter says
    correct: false
  - text: None until an index is built on it
    correct: false
explain: "The database's collate value is the default that applies when nothing nearer says otherwise. A column may name a collation, an index may name one, and an expression in a query may name one, each overriding the level above it. There is no lc_collate parameter at all."
```

```quiz
id: co-does-not-exist
question: "A locale is installed, the server accepts it for lc_time, and CREATE TABLE with COLLATE on that name reports that the collation does not exist. Why?"
options:
  - text: Collations are catalog rows and nobody has created one for that locale yet
    correct: true
  - text: The locale was generated after the server started
    correct: false
  - text: The name has to be spelled with a hyphen in a COLLATE clause
    correct: false
  - text: The database encoding does not match the locale
    correct: false
explain: "A parameter takes a locale name and hands it to the C library. A COLLATE clause takes the name of a row in pg_collation. initdb creates those rows from the locales present at the time, and pg_import_system_collations creates the ones for locales added since."
```

```quiz
id: co-conflict
question: "Two columns in one table have explicit collations that differ. What does comparing them with the less-than operator do?"
options:
  - text: It is refused, with a hint to use a COLLATE clause
    correct: true
  - text: It uses the left operand's collation
    correct: false
  - text: It falls back to the database's collation
    correct: false
  - text: It compares the raw bytes
    correct: false
explain: "Two explicit collations that disagree are a conflict, and PostgreSQL will not guess. The error is could not determine which collation to use for string comparison. A column's collation counts as explicit; a string literal's does not, which is why comparing a column to a literal always works."
```

```quiz
id: co-concat
question: "The same two conflicting columns are passed to the concatenation operator instead. What happens?"
options:
  - text: It works, because concatenation does not need a sort order
    correct: true
  - text: It is refused, because the conflict is a property of the pair of columns
    correct: false
  - text: It works and the result takes the left operand's collation
    correct: false
  - text: It is refused unless both columns are cast to text
    correct: false
explain: "The conflict is reported only where a collation would change the answer. Comparison, ordering, pattern matching and the index entries built on them need one; concatenation does not compare anything, so an undetermined collation for its result is harmless until something tries to sort that result."
```

```quiz
id: co-index-other-collation
question: "A column is in a language collation and has a btree index. A query asks for ORDER BY on that column COLLATE C. What does the planner do?"
options:
  - text: Sorts the whole table, because the index entries are in the wrong order
    correct: true
  - text: Uses the index and reverses it
    correct: false
  - text: Uses the index and re-sorts only the rows it returns
    correct: false
  - text: Refuses the query as a collation conflict
    correct: false
explain: "An index is a sorted structure and the collation is what sorted it. An index in the wrong collation is not partially useful - it cannot answer an ordering question in a different order at all, so the planner reads the table and sorts, even when the answer is five rows."
```

```quiz
id: co-like-prefix
question: "Why can a btree index on a text column in a language collation not answer LIKE 'ab%' with an index condition?"
options:
  - text: A language collation does not keep strings with a common prefix in one contiguous range
    correct: true
  - text: LIKE is never indexable without a trigram index
    correct: false
  - text: The planner needs statistics on the pattern before it can use an index
    correct: false
  - text: The index would have to be unique
    correct: false
explain: "A prefix search becomes an index range scan only if everything starting with ab sits together. Byte order guarantees that; a collation that sorts an accented letter beside its plain form, or ignores punctuation, does not. The fix is an index in C with text_pattern_ops, which is a byte-wise ordering regardless of the column's collation."
```

```quiz
id: co-two-indexes
question: "A column needs language-correct ORDER BY and indexed prefix search. What does that cost?"
options:
  - text: Two indexes on the same column, one per ordering
    correct: true
  - text: One index, since text_pattern_ops supports both
    correct: false
  - text: Nothing, if the queries use a COLLATE clause
    correct: false
  - text: A second column holding a folded copy of the value
    correct: false
explain: "Each index is in exactly one order. The language collation serves the sort, the C collation with text_pattern_ops serves the prefix, and both have to exist. Two eleven megabyte indexes where you expected one is the honest price, and it is worth knowing before the disk fills."
```

```quiz
id: co-libc-equality
question: "A unique constraint sits on a text column in the de_DE.utf8 collation. Are Ana and ana both allowed?"
options:
  - text: Yes - every libc collation is case sensitive for equality
    correct: true
  - text: No, because the German collation folds case when sorting
    correct: false
  - text: No, because unique constraints always compare case insensitively
    correct: false
  - text: It depends on whether the column is text or varchar
    correct: false
explain: "The German collation sorts a and A next to each other, which makes it look case insensitive, but it does not call them equal. Only a nondeterministic collation can do that. For case-insensitive uniqueness the usual tool is a unique index on lower of the column."
```

```quiz
id: co-mysql-default
question: "The same two inserts, Ana then ana, into a unique column on a stock MySQL 8.4 server. What happens?"
options:
  - text: The second is refused, because utf8mb4_0900_ai_ci ignores case
    correct: true
  - text: Both succeed, exactly as in PostgreSQL
    correct: false
  - text: The second is refused only if the column names a collation explicitly
    correct: false
  - text: Both succeed but the two rows compare equal afterwards
    correct: false
explain: "The ai and ci in utf8mb4_0900_ai_ci mean accent insensitive and case insensitive, and it is the default collation. So MySQL gives an application case-insensitive keys without being asked, and porting that application to PostgreSQL produces duplicates that look like a data problem rather than a collation problem."
```

```mistakes
- mistake: Assuming a database's collation is the end of the matter.
  fix: It is only the default. A column, an index and a single expression can each name a collation, so a cluster with one database collation can still sort any given column any way you like.
- mistake: Expecting a COLLATE clause to work for a locale that is merely installed.
  fix: COLLATE names a row in pg_collation, not a locale. Run pg_import_system_collations after generating a locale, or create the collation explicitly, and remember initdb only imported the locales that existed when the cluster was built.
- mistake: Reading could not determine which collation to use as a bug.
  fix: It means two inputs carry explicit collations that disagree, and the server will not pick for you. Add a COLLATE clause to the comparison - which one depends on what the query means, and that is the decision the error is asking you to make.
- mistake: Building one index and expecting it to serve both a language sort and a prefix search.
  fix: An index holds one order. The language collation serves ORDER BY and equality; a C collation index with text_pattern_ops serves LIKE with a prefix. Both are needed, and the second one doubles the index footprint of that column.
- mistake: Concluding the planner is broken when it sequentially scans past an index for LIKE.
  fix: Check the column's collation first. Under any collation but C a prefix is not a contiguous range, so there is no index condition to generate. The plan with enable_seqscan off shows this plainly - a full index scan with a filter and no index condition.
- mistake: Assuming a collation that sorts a beside A treats them as equal.
  fix: Sorting adjacent and comparing equal are different questions. Every collation a stock PostgreSQL can import is deterministic, which means equal implies byte identical. Case-insensitive equality needs lower in an index, or a nondeterministic collation.
- mistake: Porting a MySQL schema and keeping its uniqueness assumptions.
  fix: MySQL's default collation is case and accent insensitive, so its unique keys quietly fold case. The same schema on PostgreSQL accepts the variants. Audit every unique constraint on a name, a login or a code before the data arrives.
- mistake: Creating a collation and assuming existing indexes pick it up.
  fix: An index is built in the collation that was in force when it was built. Changing a column's collation or redefining what a named collation points at requires REINDEX, and until then the index is in the old order and the planner believes it.
- mistake: Using indcollation as a one-based array.
  fix: pg_index.indcollation is an oidvector and is zero based, like the other vector columns in the catalogs. Subscript zero is the first indexed column, and asking for subscript one on a single-column index returns nothing at all with no error.
- mistake: Forgetting that a CREATE COLLATION with a bad locale name fails immediately.
  fix: This one is a mercy rather than a hazard - the server builds the locale during the statement, so a typo is an error at creation rather than a mystery at the first comparison. It also means CREATE COLLATION fails on a locale generated since the server started, for the same reason the settings do.
```

## Practice

```task
id: xk-two-orders-in-one-table
title: Two orders in one table, and the comparison between them
goal: |
  Work in `/home/learner/lab/co-lab/orders`. The setup has rebuilt the locale archive with `C.UTF-8`, `de_DE.UTF-8` and `es_ES.UTF-8` in it, restarted the cluster, and removed the four libc collations those two locales produce.

  Ask for a string collated `de_DE.utf8` and keep the first line of the refusal. Then import the system collations, and record the names of the libc collations that now point at that locale. Then build a table `xk_t` with a column `a` in `de_DE.utf8` and a column `b` in `C`, and put four rows in it - `('a','B')`, `('B','a')`, `('c','D')`, `('D','c')`.

  Sort the table by each column in turn, as one comma separated value each. Then compare the two columns against each other with the less-than operator and keep the first two lines of what comes back. Finally make the same comparison twice in one row, once under each collation, for the row that sorts first by `a`.

  Write four files:

  - `imported.txt`: two lines, the refusal before the import, then the comma separated names of the libc collations whose locale is `de_DE.utf8` after it.
  - `orders.txt`: two lines, the table sorted by `a` then sorted by `b`.
  - `conflict.txt`: two lines, the refusal and its hint.
  - `forced.txt`: one line, `under_C|under_German`.
folder: /home/learner/lab/co-lab/orders
setup: |
  mkdir -p /home/learner/lab/co-lab/orders
  rm -f /home/learner/lab/co-lab/orders/*.txt
  sudo rm -f /usr/lib/locale/locale-archive
  sudo locale-gen --purge C.UTF-8 de_DE.UTF-8 es_ES.UTF-8 >/dev/null 2>&1
  sudo pg_ctlcluster 18 main restart >/dev/null 2>&1
  for i in 1 2 3 4 5; do psql -tA -c "select 1" >/dev/null 2>&1 && break; sleep 1; done
  psql -q -c "DROP TABLE IF EXISTS xk_t" -c "DROP TABLE IF EXISTS xk_big" -c "DROP TABLE IF EXISTS xk_u" >/dev/null 2>&1
  psql -q -c 'DROP COLLATION IF EXISTS "de_DE"' -c 'DROP COLLATION IF EXISTS "de_DE.utf8"' >/dev/null 2>&1
  psql -q -c 'DROP COLLATION IF EXISTS "es_ES"' -c 'DROP COLLATION IF EXISTS "es_ES.utf8"' >/dev/null 2>&1
hints:
  - 'pg_import_system_collations takes the name of the schema to put the rows in, which is pg_catalog. Its return value counts what it created, which depends on how many locales the machine has, so the check asks for the names instead.'
  - 'Two psql -c flags in one call write their results one after the other, which is a two line file.'
  - 'The last file wants two expressions in one select, each with its own COLLATE clause, and an order by to make which row it reads deterministic.'
checks:
  - name: Absent before the import, and named after it
    run: cd /home/learner/lab/co-lab/orders && test -s imported.txt && cat imported.txt
    expect: |
      ERROR:  collation "de_DE.utf8" for encoding "UTF8" does not exist
      de_DE,de_DE.utf8
  - name: Both sort orders out of one table
    run: cd /home/learner/lab/co-lab/orders && test -s orders.txt && cat orders.txt
    expect: |
      a,B,c,D
      B,D,a,c
  - name: The collation conflict and its hint
    run: cd /home/learner/lab/co-lab/orders && test -s conflict.txt && cat conflict.txt
    expect: |
      ERROR:  could not determine which collation to use for string comparison
      HINT:  Use the COLLATE clause to set the collation explicitly.
  - name: The same comparison, two answers
    run: cd /home/learner/lab/co-lab/orders && test -s forced.txt && cat forced.txt
    expect: |
      f|t
solution: |
  cd /home/learner/lab/co-lab/orders
  psql -tA -c "select 'x' collate \"de_DE.utf8\"" 2>&1 | head -1 > imported.txt
  psql -q -tA -c "select pg_import_system_collations('pg_catalog')" > /dev/null
  psql -q -tA -c "select string_agg(collname, ',' order by collname) from pg_collation where collprovider = 'c' and collcollate = 'de_DE.utf8'" >> imported.txt
  psql -q -c "create table xk_t (a text collate \"de_DE.utf8\", b text collate \"C\")" -c "insert into xk_t values ('a','B'), ('B','a'), ('c','D'), ('D','c')"
  psql -q -tA -c "select string_agg(a, ',' order by a) from xk_t" -c "select string_agg(b, ',' order by b) from xk_t" > orders.txt
  psql -tA -c "select a < b from xk_t order by a limit 1" 2>&1 | head -2 > conflict.txt
  psql -q -tA -F '|' -c "select a < b collate \"C\", a < b collate \"de_DE.utf8\" from xk_t order by a limit 1" > forced.txt
  cat imported.txt orders.txt conflict.txt forced.txt
```

```task
id: xk-an-index-in-the-wrong-order
title: An index in the wrong order is not an index
goal: |
  Work in `/home/learner/lab/co-lab/wrongorder`. The setup has made sure the `de_DE.utf8` collation exists and has removed any table called `xk_big`.

  Build `xk_big` with one column `w` in the `de_DE.utf8` collation, fill it with the md5 of the numbers one to one hundred thousand, index `w`, and analyze it.

  Then capture three plans, each with `max_parallel_workers_per_gather` set to zero and with costs off, and each stripped of its leading and trailing spaces so the files are easy to compare:

  - the first five rows ordered by `w`
  - the first five rows ordered by `w` collated `C`
  - the index condition line only, out of the plan for the rows matching `w like 'ab%'`, after you have added a second index on `w` collated `C` with the `text_pattern_ops` operator class and vacuum analyzed again - the line alone, because which access method the planner picks for it depends on the table size while the condition does not

  Finally read both indexes out of the catalog with the collation each one was built in.

  Write four files: `plan1.txt`, `plan2.txt`, `plan3.txt` and `colls.txt`.
folder: /home/learner/lab/co-lab/wrongorder
setup: |
  mkdir -p /home/learner/lab/co-lab/wrongorder
  rm -f /home/learner/lab/co-lab/wrongorder/*.txt
  sudo locale-gen de_DE.UTF-8 >/dev/null 2>&1
  sudo pg_ctlcluster 18 main restart >/dev/null 2>&1
  for i in 1 2 3 4 5; do psql -tA -c "select 1" >/dev/null 2>&1 && break; sleep 1; done
  psql -q -tA -c "select pg_import_system_collations('pg_catalog')" >/dev/null 2>&1
  psql -q -c "DROP TABLE IF EXISTS xk_big" >/dev/null 2>&1
hints:
  - 'psql -tA on an EXPLAIN gives the plan lines with no header and no row count, and a sed with two substitutions strips the indentation off both ends.'
  - 'The pattern index wants both a COLLATE clause and an operator class, in that order, inside the parentheses of CREATE INDEX.'
  - 'Grepping the stripped plan for lines beginning with the words Index Cond leaves exactly the one line the third file wants.'
  - 'pg_index.indcollation is an oidvector and is zero based, so the first indexed column is subscript zero.'
checks:
  - name: The index answers its own collation without sorting
    run: cd /home/learner/lab/co-lab/wrongorder && test -s plan1.txt && cat plan1.txt
    expect: |
      Limit
      ->  Index Only Scan using xk_big_w on xk_big
  - name: The other collation sorts the whole table
    run: cd /home/learner/lab/co-lab/wrongorder && test -s plan2.txt && cat plan2.txt
    expect: |
      Limit
      ->  Sort
      Sort Key: w COLLATE "C"
      ->  Seq Scan on xk_big
  - name: The pattern index turns the prefix into a range
    run: cd /home/learner/lab/co-lab/wrongorder && test -s plan3.txt && cat plan3.txt
    expect: |
      Index Cond: ((w ~>=~ 'ab'::text) AND (w ~<~ 'ac'::text))
  - name: Each index records its own collation
    run: cd /home/learner/lab/co-lab/wrongorder && test -s colls.txt && cat colls.txt
    expect: |
      xk_big_w|de_DE.utf8
      xk_big_wp|C
solution: |
  cd /home/learner/lab/co-lab/wrongorder
  psql -q -c "create table xk_big (w text collate \"de_DE.utf8\")" -c "insert into xk_big select md5(g::text) from generate_series(1, 100000) g" -c "create index xk_big_w on xk_big (w)" -c "vacuum analyze xk_big"
  psql -q -tA -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from xk_big order by w limit 5" | sed -e 's/^ *//' -e 's/ *$//' > plan1.txt
  psql -q -tA -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from xk_big order by w collate \"C\" limit 5" | sed -e 's/^ *//' -e 's/ *$//' > plan2.txt
  psql -q -c "create index xk_big_wp on xk_big (w collate \"C\" text_pattern_ops)" -c "vacuum analyze xk_big"
  psql -q -tA -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from xk_big where w like 'ab%'" | sed -e 's/^ *//' -e 's/ *$//' | grep '^Index Cond' > plan3.txt
  psql -q -tA -F '|' -c "select i.relname, c.collname from pg_index x join pg_class i on i.oid = x.indexrelid join pg_collation c on c.oid = x.indcollation[0] where x.indrelid = 'xk_big'::regclass order by i.relname" > colls.txt
  cat plan1.txt plan2.txt plan3.txt colls.txt
```

```task
id: xk-case-and-the-constraint
title: A unique name that is unique twice
goal: |
  Work in `/home/learner/lab/co-lab/case`. The setup has made sure the `de_DE.utf8` collation exists and has removed any table called `xk_u`.

  Build `xk_u` with one column `n` in the `de_DE.utf8` collation and a unique constraint on it, and insert both `Ana` and `ana`. Read the table back as one comma separated value ordered by `n`, which is the evidence that the constraint let both through.

  Then try to add a unique index called `xk_u_fold` on `lower(n)` and keep the first two lines of the refusal. Delete the lowercase row, add the index again, and keep what the server said. Finally insert `ANA` and keep the first two lines of that.

  Write four files:

  - `both.txt`: one line, the two names in collation order.
  - `refused.txt`: two lines, the error and its detail.
  - `built.txt`: one line, what the successful CREATE INDEX printed.
  - `dup.txt`: two lines, the error and its detail.
folder: /home/learner/lab/co-lab/case
setup: |
  mkdir -p /home/learner/lab/co-lab/case
  rm -f /home/learner/lab/co-lab/case/*.txt
  sudo locale-gen de_DE.UTF-8 >/dev/null 2>&1
  sudo pg_ctlcluster 18 main restart >/dev/null 2>&1
  for i in 1 2 3 4 5; do psql -tA -c "select 1" >/dev/null 2>&1 && break; sleep 1; done
  psql -q -tA -c "select pg_import_system_collations('pg_catalog')" >/dev/null 2>&1
  psql -q -c "DROP TABLE IF EXISTS xk_u" >/dev/null 2>&1
hints:
  - 'A unique constraint written inline on the column is enough; the collation goes before the word unique.'
  - 'The German collation sorts the lowercase spelling before the capitalised one, which decides the order of the first file.'
  - 'The third file wants the command tag rather than an error, so send both streams of the successful CREATE INDEX to it.'
checks:
  - name: Both spellings got in
    run: cd /home/learner/lab/co-lab/case && test -s both.txt && cat both.txt
    expect: |
      ana,Ana
  - name: The folded index refuses to be built
    run: cd /home/learner/lab/co-lab/case && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  could not create unique index "xk_u_fold"
      DETAIL:  Key (lower(n))=(ana) is duplicated.
  - name: It builds once the data allows it
    run: cd /home/learner/lab/co-lab/case && test -s built.txt && cat built.txt
    expect: |
      CREATE INDEX
  - name: And then it does the job the constraint could not
    run: cd /home/learner/lab/co-lab/case && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xk_u_fold"
      DETAIL:  Key (lower(n))=(ana) already exists.
solution: |
  cd /home/learner/lab/co-lab/case
  psql -q -c "create table xk_u (n text collate \"de_DE.utf8\" unique)" -c "insert into xk_u values ('Ana'), ('ana')"
  psql -q -tA -c "select string_agg(n, ',' order by n) from xk_u" > both.txt
  psql -c "create unique index xk_u_fold on xk_u (lower(n))" 2>&1 | head -2 > refused.txt
  psql -q -c "delete from xk_u where n = 'ana'"
  psql -c "create unique index xk_u_fold on xk_u (lower(n))" > built.txt 2>&1
  psql -c "insert into xk_u values ('ANA')" 2>&1 | head -2 > dup.txt
  cat both.txt refused.txt built.txt dup.txt
```
