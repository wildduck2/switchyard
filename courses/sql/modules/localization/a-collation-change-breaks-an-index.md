---
id: a-collation-change-breaks-an-index
title: "When a collation change breaks an index"
summary: "A btree index over a text column is a sorted structure, and the order it is sorted in came from a library outside the server. Upgrade that library and the order it hands out can change, which leaves the index sorted by rules that no longer exist while the server keeps believing it is current. This lesson reads the two version strings the server keeps for exactly this reason, fakes a mismatch to see the warning and find the affected indexes, and then builds the failure itself - an index in one order wearing another order's label, answering a range query with half the rows it should and agreeing with nothing. amcheck catches it, a reindex repairs it, and the database has a version of its own that warns at connection time."
minutes: 55
objectives:
  - Say which part of a text index depends on a library the server does not ship
  - Read the recorded collation version and the one the provider reports now
  - Install amcheck, and run its three btree checks on a healthy index
  - Recognise the version mismatch warning, and find every index it affects
  - Explain how an index in the wrong order returns too few rows rather than an error
  - Repair an index with REINDEX, and clear the warning with REFRESH VERSION
  - Read the database-level collation version, and say which databases are immune
sources:
  - title: "PostgreSQL collation support"
    url: https://www.postgresql.org/docs/18/collation.html
  - title: "PostgreSQL amcheck"
    url: https://www.postgresql.org/docs/18/amcheck.html
resources:
  - kind: reference
    title: "PostgreSQL REINDEX"
    url: https://www.postgresql.org/docs/18/sql-reindex.html
  - kind: reference
    title: "PostgreSQL ALTER COLLATION"
    url: https://www.postgresql.org/docs/18/sql-altercollation.html
  - kind: reference
    title: "MySQL CHECK TABLE"
    url: https://dev.mysql.com/doc/refman/8.4/en/check-table.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A btree index on a text column is a sorted structure. The server built it by comparing strings to each other, and every later use of it - a range scan, an ordered read, a uniqueness test - assumes the entries are still in the order those comparisons produced.

The comparisons did not come from the server. They came from a collation, and a collation is a name for a set of rules held in a library outside PostgreSQL - the C library for the libc provider, ICU for the ICU provider. The server asked the library which of two strings sorts first, wrote the answer into the tree, and moved on.

That library gets upgraded. A distribution upgrade replaces glibc, a container base image moves forward a release, a package update brings a new ICU. The rules can change when it happens: Unicode adds characters, a locale's tailoring is corrected, a sorting bug is fixed. The index on disk does not change. It is now sorted by rules that no longer exist on the machine, while the server has no reason to suspect anything and keeps using it as though it were current.

This is the one PostgreSQL failure mode where a correct query against uncorrupted data returns the wrong answer and nothing raises an error. The server records a version string for every collation so that it can at least notice, and this lesson is about that string, the extension that inspects the index itself, and the repair.

[[indexes]] covers what a btree is and how a range scan walks it. This lesson only needs the one property: the entries are in sorted order, and a range scan trusts that order.

## Two versions of the same rules

The check tool is an extension, which [[the-supplied-modules]] covers in full. Create it and read its version back out of the catalog, then list what it offers.

```console runnable
$ psql -c "CREATE EXTENSION IF NOT EXISTS amcheck" && psql -tA -F '|' -c "select extname, extversion from pg_extension where extname = 'amcheck'"
CREATE EXTENSION
amcheck|1.5
$ psql -tA -c "select p.proname || '(' || pg_get_function_arguments(p.oid) || ')' from pg_proc p where p.proname like '%index_check' order by 1"
bt_index_check(index regclass)
bt_index_check(index regclass, heapallindexed boolean)
bt_index_check(index regclass, heapallindexed boolean, checkunique boolean)
gin_index_check(index regclass)
```
Four functions. The three starting with `bt_` are for btree indexes and take an index name, which the `regclass` type means the server resolves to an actual index and rejects at parse time if it does not exist. The flags are optional and additive. The fourth, for GIN indexes, arrived more recently and is the beginning of coverage for the other access methods.

The parent check does not appear in that list because its name ends differently. There are three btree functions in all, and they do progressively more work: `bt_index_check` reads the leaf level and tests that consecutive entries are in order, `bt_index_parent_check` additionally walks down from the root and tests that every parent key really bounds its children, and the `heapallindexed` flag on either one adds a pass over the table to confirm that every live row has an index entry.

The index access methods the server has are worth seeing at the same time, because only one of them is a sorted structure built out of collation comparisons.

```console runnable
$ psql -q -tA -c "select string_agg(amname, ',' order by amname) from pg_am where amtype = 'i'"
brin,btree,gin,gist,hash,spgist
```
Six access methods, and the collation question is almost entirely about `btree`. A hash index hashes the value, and the hash of a string does not depend on a sort order. A GIN index over `tsvector` stores lexemes, which are produced by a text search configuration rather than a collation. The sorted one is the btree, and that is the one an upgrade can invalidate.

Now a table to work on. The collation is ICU German, the column is declared in it, and the data is fifty thousand md5 hex digests with every second one upper-cased, which matters later - lower-case hex sorts the same way under German rules and under byte order, so a mixed-case sample is needed before the two orders disagree at all. The `vacuum analyze` at the end sets the visibility map, which is what makes an index-only scan possible and the plans below reproducible.

```console runnable
$ psql -q -c "CREATE COLLATION cv_de (provider = icu, locale = 'de-DE')" -c "create table cv_t (w text collate cv_de)" -c "insert into cv_t select case when g % 2 = 0 then upper(md5(g::text)) else md5(g::text) end from generate_series(1, 50000) g" -c "create index cv_t_w on cv_t (w)" -c "vacuum analyze cv_t" && psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('cv_t_w')) from cv_t"
50000|2912 kB
$ psql -tA -F '|' -c "select collname, collversion, pg_collation_actual_version(oid) from pg_collation where collname = 'cv_de'"
cv_de|153.136|153.136
```
Fifty thousand rows and a 2912 kB index. The second query is the whole subject of the lesson in one row: `collversion` is the version string the server wrote down when the collation was created, and `pg_collation_actual_version` asks the provider, right now, what version it is. They agree, so the rules that built the index are the rules in force today.

The number is ICU's, because this collation is ICU's. A libc collation on the same machine would carry the C library's own version - the previous lessons found `2.43` against `de_DE.utf8` - and the two numbering schemes have nothing to do with each other. All the server does is store a string and compare it to the string the provider hands back.

## What a healthy index looks like

Run the cheapest check on the index that was just built.

```console runnable
$ psql -c "select bt_index_check('cv_t_w')"
 bt_index_check
----------------

(1 row)
```
That is a function returning `void`, so the result is one row with one empty column. amcheck reports by raising an error, which means success looks like nothing at all. The table border and the `(1 row)` count are psql drawing a result that has no content.

An empty column is a poor thing to read in a script, so the rest of this lesson checks the exit status instead. Sending the output to `/dev/null` and chaining with `&&` runs the `echo` only when psql exited zero, and psql exits non-zero when a statement raises.

```console runnable
$ psql -q -o /dev/null -c "select bt_index_check('cv_t_w', true)" && echo "no error: every heap row was found in the index"
no error: every heap row was found in the index
$ psql -q -o /dev/null -c "select bt_index_parent_check('cv_t_w', true, true)" && echo "no error: parent links and uniqueness checked too"
no error: parent links and uniqueness checked too
```
Both pass. The first added `heapallindexed`, which reads the table and confirms every live row is present in the index - that is the check for the opposite failure, an index missing entries rather than holding them in the wrong order. The second ran the parent check with both flags, so it walked the tree from the root, verified that each internal page's keys really bound the pages below it, and tested the uniqueness invariant as well.

Three facts about these functions are worth knowing before anyone runs them on a real server. They take locks: `bt_index_check` takes a share lock on the index and its table, which blocks writes but not reads, while `bt_index_parent_check` takes a stronger lock that blocks writes and concurrent index builds. They read the whole index, so the cost scales with its size. And they require either superuser or membership in one of the predefined monitoring roles, which [[roles-and-security]] covers.

## The tripwire

Nothing on this machine is going to upgrade its C library mid-lesson, so the mismatch has to be arranged. Write a wrong version into the catalog row by hand.

```console runnable
$ psql -c "update pg_collation set collversion = '0.1' where collname = 'cv_de'"
UPDATE 1
$ psql -tA -F '|' -c "select collname, collversion, pg_collation_actual_version(oid) from pg_collation where collname = 'cv_de'"
cv_de|0.1|153.136
```
A direct `UPDATE` against a system catalog, which is not something to do to a database anyone depends on - it is done here because the only honest alternative is to upgrade the operating system's libraries underneath a running cluster, and a lesson cannot stage that. What it produces is exactly the state a real upgrade produces: a recorded version of `0.1` against a provider now reporting `153.136`.

Now ask the collation to do something.

```console runnable
$ psql -tA -c "select count(*) from cv_t where w between 'a' and 'b'" 2>&1 | head -4
WARNING:  collation "cv_de" has version mismatch
DETAIL:  The collation in the database was created using version 0.1, but the operating system provides version 153.136.
HINT:  Rebuild all objects affected by this collation and run ALTER COLLATION public.cv_de REFRESH VERSION, or build PostgreSQL with the right library version.
3079
```
A warning, a detail naming both versions, a hint naming the repair - and then the right answer anyway, 3079 rows. That last part is the most important line in the lesson. The warning does not mean the query was wrong. It means the server cannot promise it was right. In this case the index happens to be in the correct order, because nothing actually changed but a string in a catalog, and the count is correct.

The hint names two commands and does so in the right order. Rebuild the affected objects first, then refresh the version. Running `ALTER COLLATION ... REFRESH VERSION` on its own silences the warning while leaving every index exactly as mis-sorted as it was, which converts a database that complains into a database that does not.

So the first question is which objects are affected. The server tracks that in `pg_depend`, the dependency catalog that [[the-catalogs]] covers, where every object that mentions a collation has a row pointing at it.

```console runnable
$ psql -q -tA -F '|' -c "select c.relname, c.relkind from pg_depend d join pg_class c on c.oid = d.objid where d.refclassid = 'pg_collation'::regclass and d.refobjid = (select oid from pg_collation where collname = 'cv_de') order by 2"
cv_t_w|i
cv_t|r
```
Two dependents, and `relkind` says what each one is: `i` is an index and `r` is an ordinary table. The table is there because its column is declared in the collation, and the index because it was built with it. The table needs nothing done to it - a column declaration is just a label, and the rows in a heap are in no particular order. The index is the one that has to be rebuilt.

That gives the query worth keeping. Join the dependency rows to the collations, keep the ones whose recorded version differs from what the provider reports, and filter to indexes.

```console runnable
$ psql -q -tA -F '|' -c "select c.relname, co.collname, co.collversion, pg_collation_actual_version(co.oid) from pg_depend d join pg_class c on c.oid = d.objid join pg_collation co on co.oid = d.refobjid where d.refclassid = 'pg_collation'::regclass and co.collversion is distinct from pg_collation_actual_version(co.oid) and c.relkind = 'i'"
cv_t_w|cv_de|0.1|153.136
```
One row: the index, the collation it depends on, the version it was built under, and the version in force now. On a real cluster after a real upgrade this query is the work list, and it is worth running it in every database rather than just the one, because `pg_depend` is per-database while the libraries are per-machine.

`is distinct from` rather than `<>` is deliberate. A collation created by `initdb` for a provider that reports no version at all has `collversion` set to the empty string or null depending on the provider, and `null <> '153.136'` is null rather than true, which would drop exactly the rows worth seeing.

Rebuild the index the work list named.

```console runnable
$ psql -c "reindex index cv_t_w" 2>&1 | tail -2
HINT:  Rebuild all objects affected by this collation and run ALTER COLLATION public.cv_de REFRESH VERSION, or build PostgreSQL with the right library version.
REINDEX
```
The warning fired again, because `REINDEX` has to compare strings to sort the new copy and so it uses the collation like anything else. The last two lines are the tail of the output - the hint, and then `REINDEX` saying it finished. The index has now been rebuilt under the current rules, which is the real repair regardless of what the catalog says about versions.

With the objects rebuilt, the version string can be corrected.

```console runnable
$ psql -c "ALTER COLLATION cv_de REFRESH VERSION"
NOTICE:  changing version from 0.1 to 153.136
ALTER COLLATION
$ psql -q -tA -F '|' -c "select collversion = pg_collation_actual_version(oid) as matches from pg_collation where collname = 'cv_de'"
t
```
A notice naming both versions and the statement's own name. The collation row now records what the provider reports, so the warning stops and the work-list query comes up empty.

```console runnable
$ psql -q -tA -c "select count(*) from pg_depend d join pg_class c on c.oid = d.objid join pg_collation co on co.oid = d.refobjid where d.refclassid = 'pg_collation'::regclass and co.collversion is distinct from pg_collation_actual_version(co.oid) and c.relkind = 'i'"
0
```
Zero indexes needing attention. That is the state a cluster should be in, and the pair of commands - rebuild, then refresh - is the whole procedure after a library upgrade.

## What the tripwire is for

Everything so far has been bookkeeping. The question it exists to answer is what actually goes wrong when an index is sorted by rules that are no longer in force, and that needs two orders that genuinely disagree.

```console runnable
$ psql -q -tA -c "select string_agg(w, ',' order by w collate cv_de) from (values ('ab'), ('AC'), ('ad')) v(w)"
ab,AC,ad
$ psql -q -tA -c "select string_agg(w, ',' order by w collate \"C\") from (values ('ab'), ('AC'), ('ad')) v(w)"
AC,ab,ad
```
Three strings, two collations, two different answers. German ICU rules compare the base letters first and treat case as a lesser difference, so `ab` sorts before `AC` because `b` precedes `c`. Byte order compares the first byte, and `A` is 65 while `a` is 97, so every capitalised string sorts before every lower-case one and `AC` comes first.

That is the disagreement to exploit. Build the index in byte order while leaving the column declared in German.

```console runnable
$ psql -q -c "drop index cv_t_w" -c "create index cv_t_w on cv_t (w collate \"C\")" -c "vacuum analyze cv_t" && psql -q -tA -c "select indcollation from pg_index where indexrelid = 'cv_t_w'::regclass" && psql -q -tA -c "select oid from pg_collation where collname = 'C'"
950
950
```
The `collate` clause in the index definition overrides the column's collation for the index's own sort order, so this index is in byte order. The catalog agrees: `indcollation` holds `950`, and that is the oid of the collation named `C`. The column, meanwhile, is still German.

So the index and the column now disagree, and the server knows it. Ask for a range.

```console runnable
$ psql -q -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from cv_t where w between 'a' and 'b'"
                       QUERY PLAN
---------------------------------------------------------
 Aggregate
   ->  Index Only Scan using cv_t_w on cv_t
         Filter: ((w >= 'a'::text) AND (w <= 'b'::text))
(3 rows)
```
An index-only scan, and a `Filter` rather than an `Index Cond`. The distinction is the whole mechanism. An `Index Cond` is a bound handed to the index to position itself and stop - it reads a range of the tree and nothing else. A `Filter` is a test applied to every row the scan returns. The planner knew the query's comparison is German and the index's order is byte order, so it refused to turn the predicate into a range, read every entry in the index, and tested each one. Slow, and correct.

Now break it. Rewrite the index's recorded collation in the catalog so that it claims to be in German order while its pages are still in byte order.

```console runnable
$ psql -q -c "update pg_index set indcollation = (select oid from pg_collation where collname = 'cv_de')::text::oidvector where indexrelid = 'cv_t_w'::regclass" && psql -q -tA -c "select indcollation = (select oid::text::oidvector from pg_collation where collname = 'cv_de') as claims_german from pg_index where indexrelid = 'cv_t_w'::regclass"
t
```
Another hand-edit of a catalog, and this one is the lesson's whole point, so it is worth being plain about what it is and is not. It is not what a glibc upgrade does. A glibc upgrade leaves the catalog alone and changes the rules the name refers to. The result in both cases is the same single condition - an index whose pages are in one order while the server believes they are in another - and this is the only way to produce that condition in a lab, where the installed libraries are what they are. Never run this against a database.

The cast chain is a quirk worth a sentence. `indcollation` is an `oidvector`, one entry per indexed column, and there is no cast from `oid` to `oidvector`, so the value goes through `text` on the way. [[the-catalogs]] has more on the vector columns, including that they are indexed from zero.

Ask for the same range again.

```console runnable
$ psql -q -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from cv_t where w between 'a' and 'b'" -c "select count(*) from cv_t where w between 'a' and 'b'"
                         QUERY PLAN
-------------------------------------------------------------
 Aggregate
   ->  Index Only Scan using cv_t_w on cv_t
         Index Cond: ((w >= 'a'::text) AND (w <= 'b'::text))
(3 rows)

 count
-------
  1541
(1 row)
```
`Index Cond` this time, and 1541 rows. The planner is now told that the index's order matches the comparison in the query, so it did what it is supposed to do: positioned itself at `a`, read forward, and stopped at `b`.

The index is in byte order, so everything from `A` to `Z` sits below `a` in the tree, and the scan that started at `a` never saw any of it. The upper-cased half of the data was skipped. 1541 is roughly half of what the predicate actually matches.

Ask the same question again with the index taken away.

```console runnable
$ psql -q -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "explain (costs off) select count(*) from cv_t where w between 'a' and 'b'" -c "select count(*) from cv_t where w between 'a' and 'b'"
                       QUERY PLAN
---------------------------------------------------------
 Aggregate
   ->  Seq Scan on cv_t
         Filter: ((w >= 'a'::text) AND (w <= 'b'::text))
(3 rows)

 count
-------
  3079
(1 row)
```
3079 rows from a sequential scan. Same table, same predicate, same transaction, no error, no warning - and a number twice the size of the one the index produced. The two plans disagree, and the only way to find out is to force both and compare.

This is what the version string is a tripwire for. The failure is a query that returns too few rows: a report that undercounts, a uniqueness check that misses a duplicate and lets it in, a `NOT EXISTS` that finds nothing because the row it was looking for sits in a part of the tree the scan never reached. Nothing crashes. [[query-tuning]] is about plans being slow, and this is the other thing a plan can be.

## amcheck finds it, and a reindex repairs it

The index on disk is now genuinely out of order with respect to its declared collation, which is a thing that can be detected without knowing the right answer to any query.

```console runnable
$ psql -tA -c "select bt_index_check('cv_t_w')" 2>&1 | head -1
ERROR:  item order invariant violated for index "cv_t_w"
$ psql -tA -c "select bt_index_parent_check('cv_t_w')" 2>&1 | head -1
ERROR:  down-link lower bound invariant violated for index "cv_t_w"
```
Two errors, each naming a different invariant. The leaf check found that consecutive entries are not in ascending order under the collation the index claims - that is `item order invariant violated`. The parent check found that a key in an internal page does not bound the page below it - `down-link lower bound invariant violated`. Both outputs are trimmed to the first line, because the detail lines carry page numbers, item pointers and a page LSN that differ between runs.

This is why amcheck exists. It compares the index against itself. There is no reference copy and no need for one: a sorted structure that is not sorted is detectable on its own terms, and the collation the index declares is the only thing it needs to be told.

The repair is the same command as before.

```console runnable
$ psql -c "reindex index cv_t_w"
REINDEX
$ psql -q -o /dev/null -c "select bt_index_check('cv_t_w')" && echo "no error: the entries are in order again"
no error: the entries are in order again
```
`REINDEX` read the table and built a new index, comparing strings with the collation the index declares - German, as the catalog now says. The new index really is in German order, so the check that failed twice passes.

Worth noting what this means for the mis-sorted index: it was never repaired in place and could not be. An index in the wrong order has to be rebuilt from the table, because the table is the only place the true values are. `REINDEX` takes a lock that blocks writes to the table; `REINDEX INDEX CONCURRENTLY` builds a replacement alongside and swaps it, which costs two builds and more disk but lets writes continue. On a cluster coming up after a library upgrade with a work list of indexes to rebuild, which one to use is the question that decides the maintenance window.

And the query that disagreed with itself.

```console runnable
$ psql -q -c "set enable_seqscan = off" -c "select count(*) from cv_t where w between 'a' and 'b'" -c "explain (costs off) select count(*) from cv_t where w between 'a' and 'b'"
 count
-------
  3079
(1 row)

                         QUERY PLAN
-------------------------------------------------------------
 Aggregate
   ->  Index Only Scan using cv_t_w on cv_t
         Index Cond: ((w >= 'a'::text) AND (w <= 'b'::text))
(3 rows)
```
3079 from the index-driven plan, which is what the sequential scan said all along. The `Index Cond` is still there, so the index is still being used as a range - it is simply a range of a correctly sorted tree now.

## The database has a version too

A collation named on a column is one way text gets compared. The other is the database's own default collation, which applies to every text column that did not name one, and it has the same problem and its own version string. Build a database with a libc German default.

```console runnable
$ psql -c "CREATE DATABASE cv_db TEMPLATE template0 LC_COLLATE 'de_DE.utf8' LC_CTYPE 'de_DE.utf8' ENCODING 'UTF8'"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, datcollate, datcollversion, pg_database_collation_actual_version(oid) from pg_database where datname in ('learner', 'cv_db') order by datname"
cv_db|de_DE.utf8|2.43|2.43
learner|C.UTF-8||
```
`template0` rather than `template1` because the template has to be one nobody has connected to with a different encoding, and `LC_COLLATE` as a clause because the database's collation is a property fixed at creation rather than a setting - the locales lesson covers why. The catalog columns are the database-level pair of the ones read earlier: `datcollversion` recorded at creation, `pg_database_collation_actual_version` asking the library now. For the new database both say `2.43`, which is the C library's version on this machine.

The second row is the interesting one. The `learner` database has an empty version and an empty actual version, because its collation is `C.UTF-8` - byte order, which is defined by the bytes and not by any library. There is nothing to version and nothing that can change, which makes a database in `C` or `C.UTF-8` immune to this entire lesson. That is a real argument for byte order as a database default, to be weighed against the previous lessons' argument that byte order sorts nobody's language correctly.

Fake a mismatch here too.

```console runnable
$ psql -c "update pg_database set datcollversion = '0.1' where datname = 'cv_db'"
UPDATE 1
$ psql -d cv_db -tA -c "select 'connected'" 2>&1 | head -4
WARNING:  database "cv_db" has a collation version mismatch
DETAIL:  The database was created using collation version 0.1, but the operating system provides version 2.43.
HINT:  Rebuild all objects in this database that use the default collation and run ALTER DATABASE cv_db REFRESH COLLATION VERSION, or build PostgreSQL with the right library version.
connected
```
The warning arrives at connection time, before any statement runs, which is the difference between the database-level version and the collation-level one. A collation warns when something uses it. A database's default collation is used by so much that the server checks it once when the session starts and says so immediately. The hint names the matching statement, and `connected` is the query that ran afterwards perfectly normally.

```console runnable
$ psql -d cv_db -c "ALTER DATABASE cv_db REFRESH COLLATION VERSION" 2>&1 | tail -1
ALTER DATABASE
$ psql -tA -F '|' -c "select datname, datcollversion from pg_database where datname = 'cv_db'"
cv_db|2.43
```
The same two-step as before and the same order of operations: rebuild everything that depends on the default collation first, then refresh. The output is trimmed to the last line because the `ALTER DATABASE` itself triggers the connection warning on the way in.

Finding what to rebuild is harder at this level than at the collation level, because a column that did not name a collation has no `pg_depend` row pointing at one - the dependency is implicit in the database. The blunt answer is `REINDEX DATABASE`, which rebuilds every index in it. The less blunt answer is to reindex the btree indexes that have a text column in them, which the catalogs can be asked for. Either way the version string is only the signal; it is not a list.

## Other engines

MySQL's answer to this problem is to not have it. Read the columns of its collation catalog.

```console runnable
$ mysql learner -N -B -e "select column_name from information_schema.columns where table_schema = 'information_schema' and table_name = 'COLLATIONS' order by ordinal_position"
COLLATION_NAME
CHARACTER_SET_NAME
ID
IS_DEFAULT
IS_COMPILED
SORTLEN
PAD_ATTRIBUTE
```
Seven columns, and none of them is a version. There is nothing to record, because MySQL compiles its collation data into the server binary rather than asking the operating system. Upgrading the C library under a running MySQL does not change how it sorts anything.

The versioning lives in the collation names instead.

```console runnable
$ mysql learner -N -B -e "select @@collation_server; select collation_name from information_schema.collations where collation_name in ('utf8mb4_0900_ai_ci', 'utf8mb4_unicode_520_ci', 'utf8mb4_unicode_ci', 'utf8mb4_general_ci') order by collation_name"
utf8mb4_0900_ai_ci
utf8mb4_0900_ai_ci
utf8mb4_general_ci
utf8mb4_unicode_520_ci
utf8mb4_unicode_ci
```
The server default is `utf8mb4_0900_ai_ci`, and the `0900` in the middle is Unicode 9.0.0 - the version of the Unicode collation data those rules implement. `utf8mb4_unicode_520_ci` is the same idea at Unicode 5.2.0, and `utf8mb4_unicode_ci` and `utf8mb4_general_ci` are older still, from before the convention existed.

This is a genuinely different design with a genuinely different trade-off. A MySQL index built in `utf8mb4_0900_ai_ci` is in those rules' order forever, because a server upgrade that brings newer Unicode data adds collations under new names rather than changing the ones in use. Nothing can shift under an index. The cost is that moving to the newer rules is a deliberate migration - alter the column to the new collation, which rewrites the table - and that the server ships a long list of collations in order to keep the old ones working.

The equivalent of amcheck is a statement rather than an extension.

```console runnable
$ mysql learner -N -B -e "set session cte_max_recursion_depth = 5000; create table cv_m (w varchar(40) charset utf8mb4, key (w)); insert into cv_m select md5(seq) from (with recursive s(seq) as (select 1 union all select seq+1 from s where seq < 2000) select seq from s) t; check table cv_m"
learner.cv_m	check	status	OK
```
`CHECK TABLE` verifies the table and its indexes together and reports one row per table with a status. It is the integrity check, not a collation check, because MySQL has no collation drift for it to find. The session variable in front of it raises the recursion limit, which the generator needs because the default stops a recursive query at a thousand iterations.

SQLite is simpler again.

```console runnable
$ cd /home/learner/lab && sqlite3 cv.db "create table t (w text collate nocase); insert into t values ('Ab'), ('aC'), ('AD'); create index ti on t (w); pragma integrity_check; select group_concat(w) from (select w from t order by w)"
ok
Ab,aC,AD
$ cd /home/learner/lab && sqlite3 cv.db "reindex; pragma quick_check"
ok
```
`pragma integrity_check` walks the database file and verifies that every index entry matches a row and appears in the right order, and `ok` is the whole of a successful report. `pragma quick_check` does the same without the per-row table checks, and `reindex` with no argument rebuilds every index in the file.

The collations it is checking against cannot move either. `BINARY` is a byte comparison, `NOCASE` folds the twenty-six ASCII letters and nothing else, and `RTRIM` ignores trailing spaces - all three are a few lines of C inside SQLite. The hazard SQLite does have is the opposite one: an application can register a collation of its own with `sqlite3_create_collation`, build an index on a column declared in it, and then open the same file later with a version of the application whose function compares differently. The file is then in exactly the state this lesson built by hand, and `pragma integrity_check` will find it, because it sorts with whatever function is registered now.

Clean up.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS cv_t" -c "DROP COLLATION IF EXISTS cv_de" -c "DROP DATABASE IF EXISTS cv_db" && mysql learner -N -B -e "drop table if exists cv_m" && rm -f /home/learner/lab/cv.db && echo tidy
tidy
```

```quiz
id: cv-what-the-index-borrowed
question: "A btree index on a text column was built last year. Which part of it depends on software the PostgreSQL server does not ship?"
options:
  - text: The order its entries are in, which came from the collation provider's library
    correct: true
  - text: The page format it stores the entries in
    correct: false
  - text: The row pointers that connect its entries to the table
    correct: false
  - text: Nothing; a btree is self-contained
    correct: false
explain: "The pages, the pointers and the tree structure are all the server's own. What the server had to ask for was the answer to every comparison it made while sorting, and those came from glibc or from ICU depending on the provider. Replace that library with a version whose rules differ and the entries are in an order the library no longer produces."
```

```quiz
id: cv-two-version-columns
question: "What is the difference between pg_collation.collversion and pg_collation_actual_version for the same collation?"
options:
  - text: The column is what the provider reported when the collation was created; the function asks the provider now
    correct: true
  - text: The column is the ICU version and the function is the C library version
    correct: false
  - text: The column is the collation's own revision number, incremented by ALTER COLLATION
    correct: false
  - text: The column is the server version the collation was created on
    correct: false
explain: "Both are strings supplied by whichever provider the collation names, so for an ICU collation both are ICU versions and for a libc one both are C library versions. The server stores one at creation time and compares it against what the provider hands back on each use. They are two readings of the same thing taken at different times, which is the entire mechanism - the server has no idea what either string means, only whether they still match."
```

```quiz
id: cv-amcheck-success
question: "bt_index_check is run on a healthy index. What does the result look like?"
options:
  - text: One row with one empty column, because the function returns void and reports problems by raising
    correct: true
  - text: A row per index page with a pass or fail verdict
    correct: false
  - text: The boolean true
    correct: false
  - text: A count of the entries it verified
    correct: false
explain: "There is no success report to read. The function raises an error when it finds a violated invariant and returns void otherwise, which is why checking the exit status of psql is a more useful way to run it from a script than reading its output."
```

```quiz
id: cv-what-the-warning-claims
question: "A query against a column with a version mismatch emits the warning and then returns a result. What does the warning say about that result?"
options:
  - text: Nothing; it says the server cannot promise the indexes were built under the current rules
    correct: true
  - text: That the result is wrong and must be discarded
    correct: false
  - text: That the query fell back to a sequential scan to stay safe
    correct: false
  - text: That the rows were returned in the wrong order
    correct: false
explain: "The version string is a tripwire, not a damage detector. It fires on a difference between two recorded strings, which is all the server can see. The rules may not have changed in any way that matters to the data actually stored, and the answer is then correct - as it was in the lesson, where nothing had changed but a catalog row."
```

```quiz
id: cv-refresh-alone
question: "Why is running ALTER COLLATION ... REFRESH VERSION on its own the wrong response to the warning?"
options:
  - text: It updates the recorded string without touching any index, so a genuinely mis-sorted index stops being reported
    correct: true
  - text: It rebuilds every index in the database, which is too expensive
    correct: false
  - text: It fails unless every dependent index has already been reindexed
    correct: false
  - text: It changes the collation's rules to the old version
    correct: false
explain: "The statement only writes the current provider version into the catalog row. The hint prints the two steps in the order they have to happen for a reason - rebuild the affected objects, then refresh. Refreshing first converts a database that warns into a database that is quietly wrong."
```

```quiz
id: cv-filter-or-cond
question: "An index is in byte order while the column it indexes is declared in a German collation. The plan shows an Index Only Scan with a Filter and no Index Cond. Why?"
options:
  - text: The planner will not turn the predicate into a range because the index's order is not the comparison's order
    correct: true
  - text: The index is corrupt and the planner detected it
    correct: false
  - text: An index-only scan cannot use an index condition
    correct: false
  - text: The predicate uses between, which is never an index condition
    correct: false
explain: "An index condition is a pair of bounds the scan uses to position itself and stop early, and it is only valid if the tree's order matches the comparison being made. Here the two disagree, so the planner reads every entry in the index and applies the predicate as a filter instead. Slower, and right."
```

```quiz
id: cv-what-goes-wrong
question: "An index whose pages are in one order while the server believes they are in another is used for a range query. What is the symptom?"
options:
  - text: Fewer rows than the predicate matches, with no error and no warning
    correct: true
  - text: An error naming the index
    correct: false
  - text: Rows returned in the wrong order, but all of them
    correct: false
  - text: A crash when the scan reaches a page it cannot interpret
    correct: false
explain: "The scan positions itself at the lower bound and stops at the upper bound, both correctly for the order it was told the tree is in. Entries that belong in that range but sit elsewhere in the actual tree are never visited. The result is a short answer that looks like a legitimate one, which is why a report can undercount and a uniqueness check can let a duplicate through."
```

```quiz
id: cv-which-databases-are-immune
question: "Which database is unaffected by a C library upgrade changing sort order?"
options:
  - text: One whose collation is C or C.UTF-8, because byte order is defined by the bytes rather than by a library
    correct: true
  - text: One created from template0 rather than template1
    correct: false
  - text: One whose encoding is UTF8, because Unicode fixes the order
    correct: false
  - text: One with no text columns in any index, which is rare enough to ignore
    correct: false
explain: "The lesson read an empty version string against a database collated C.UTF-8, and an empty one from the function that asks the library. There is nothing to version because there is nothing a library could change - the comparison is over the stored bytes. That immunity is a real argument for byte order as a default, against the equally real argument that it sorts nobody's language the way they expect."
```

```quiz
id: cv-mysql-design
question: "MySQL's collation catalog has no version column. What does it do instead?"
options:
  - text: It compiles its collation data into the server and puts the Unicode version in the collation's name
    correct: true
  - text: It records the version in the table definition rather than the catalog
    correct: false
  - text: It checks the collation version when CHECK TABLE is run
    correct: false
  - text: It refuses to start if the C library has changed
    correct: false
explain: "The 0900 in utf8mb4_0900_ai_ci is Unicode 9.0.0, and utf8mb4_unicode_520_ci is Unicode 5.2.0. A server upgrade adds collations under new names instead of changing existing ones, so nothing can shift under an index. The price is that adopting newer rules means altering the column, which rewrites the table, and that the server carries a long list of collations to keep the old ones working."
```

```mistakes
- mistake: Running ALTER COLLATION ... REFRESH VERSION to make the warning go away.
  fix: That writes the new version string into the catalog and changes nothing else. Rebuild the dependent indexes first - the hint names the two steps in the order they have to happen - or the database stops reporting a problem it still has.
- mistake: Treating the version mismatch warning as proof that stored data or query results are wrong.
  fix: It is a comparison of two strings, and it fires whether or not the rules changed in a way that affects the data. Use it as the signal to rebuild text indexes, and use amcheck if you need to know whether an index is actually out of order.
- mistake: Assuming an index built under the old rules will produce an error once the rules change.
  fix: It produces fewer rows than the predicate matches, silently. A range scan positions itself and stops according to the order it is told the tree is in, and entries that belong in the range but sit elsewhere are never visited.
- mistake: Expecting pg_depend to list what a database-level collation change affects.
  fix: A column that did not name a collation has no dependency row pointing at one, because the dependency is on the database. REINDEX DATABASE is the blunt answer; the catalogs can narrow it to btree indexes over text if the blunt answer is too expensive.
- mistake: Running the version check query in one database and treating the result as the cluster's answer.
  fix: pg_depend is per-database while the library is per-machine. Every database in the cluster has to be asked, and a database that nobody connects to still holds indexes that will be read eventually.
- mistake: Reading an empty result from bt_index_check as a failure to run.
  fix: The function returns void, so a healthy index produces one row with one empty column. It reports by raising an error, which makes the exit status of psql the thing to test in a script.
- mistake: Reaching for bt_index_parent_check on a busy production table because it checks more.
  fix: It takes a lock that blocks writes and concurrent index builds, where bt_index_check blocks writes only. Start with the cheap one across every index, and spend the stronger check on the indexes that matter or the ones that already look wrong.
- mistake: Reindexing with plain REINDEX during business hours.
  fix: It locks the table against writes for the length of the build. REINDEX INDEX CONCURRENTLY builds a replacement alongside and swaps it, which costs two copies on disk and a longer total run but lets writes continue.
- mistake: Believing a database collated C or C.UTF-8 needs this procedure after an upgrade.
  fix: It has no collation version at all, because byte order depends on nothing a library provides. Columns inside it that named a real collation explicitly still do, so check those - but the default collation is immune.
- mistake: Assuming an application-defined SQLite collation is as stable as its built-in ones.
  fix: BINARY, NOCASE and RTRIM are fixed inside SQLite, but a collation registered by the application is whatever that build of the application implements. Ship a version whose comparison function differs and every index declared in it is in the wrong order, in exactly the way this lesson built by hand.
```

## Practice

```task
id: xv-the-version-and-the-check
title: A healthy index, and the two strings that say so
goal: |
  Work in `/home/learner/lab/cv-lab/healthy`.

  Install the `amcheck` extension if it is not already there. Create an ICU collation named `xv_de` on the locale `de-DE`, a table `xv_t` with one text column `w` declared in it, and thirty thousand rows of md5 hex digests with every second one upper-cased - a lower-case-only sample sorts identically under German rules and under byte order, so the mixed case is what makes the collation matter at all. Index the column and run a `vacuum analyze`.

  Then establish that the index is sound, two ways. Ask whether the version string recorded against the collation still equals what the provider reports now, and run the leaf check with the heap pass enabled, writing a word of your own only if psql exits zero.

  Finally read out of the dependency catalog every object that depends on the collation, with the single letter that says what kind of object each one is, ordered by that letter.

  Write four files:

  - `match.txt`: one line, the recorded version compared with the current one.
  - `rows.txt`: one line, how many rows went in.
  - `clean.txt`: one line, exactly `clean`, written only if the check raised nothing.
  - `deps.txt`: two lines of `name|kind`, ordered by kind.
folder: /home/learner/lab/cv-lab/healthy
setup: |
  mkdir -p /home/learner/lab/cv-lab/healthy
  rm -f /home/learner/lab/cv-lab/healthy/*.txt
  psql -q -c "DROP TABLE IF EXISTS xv_t" -c "DROP TABLE IF EXISTS xv_b" >/dev/null 2>&1
  psql -q -c "DROP COLLATION IF EXISTS xv_de" >/dev/null 2>&1
hints:
  - 'The heap pass is the second argument to bt_index_check, a boolean, and it is named heapallindexed.'
  - 'Sending psql output to /dev/null with -o and chaining the echo with && runs the echo only when psql exited zero, and psql exits non-zero when a statement raises.'
  - 'The dependency rows live in pg_depend; join pg_class on objid for the name and relkind, and filter refclassid to the pg_collation catalog with a regclass cast.'
checks:
  - name: The recorded version still matches
    run: cd /home/learner/lab/cv-lab/healthy && test -s match.txt && cat match.txt
    expect: |
      t
  - name: The rows went in
    run: cd /home/learner/lab/cv-lab/healthy && test -s rows.txt && cat rows.txt
    expect: |
      30000
  - name: amcheck raised nothing
    run: cd /home/learner/lab/cv-lab/healthy && test -s clean.txt && cat clean.txt
    expect: |
      clean
  - name: What depends on the collation
    run: cd /home/learner/lab/cv-lab/healthy && test -s deps.txt && cat deps.txt
    expect: |
      xv_t_w|i
      xv_t|r
solution: |
  mkdir -p /home/learner/lab/cv-lab/healthy
  cd /home/learner/lab/cv-lab/healthy
  psql -q -c "CREATE EXTENSION IF NOT EXISTS amcheck"
  psql -q -c "CREATE COLLATION xv_de (provider = icu, locale = 'de-DE')"
  psql -q -c "create table xv_t (w text collate xv_de)"
  psql -q -c "insert into xv_t select case when g % 2 = 0 then upper(md5(g::text)) else md5(g::text) end from generate_series(1, 30000) g"
  psql -q -c "create index xv_t_w on xv_t (w)"
  psql -q -c "vacuum analyze xv_t"
  psql -q -tA -c "select collversion = pg_collation_actual_version(oid) from pg_collation where collname = 'xv_de'" > match.txt
  psql -q -tA -c "select count(*) from xv_t" > rows.txt
  psql -q -o /dev/null -c "select bt_index_check('xv_t_w', true)" && echo clean > clean.txt
  psql -q -tA -F '|' -c "select c.relname, c.relkind from pg_depend d join pg_class c on c.oid = d.objid where d.refclassid = 'pg_collation'::regclass and d.refobjid = (select oid from pg_collation where collname = 'xv_de') order by 2" > deps.txt
```

```task
id: xv-the-work-list
title: The warning, the work list, and the two-step repair
goal: |
  Work in `/home/learner/lab/cv-lab/worklist`.

  Create an ICU collation `xv_de` on `de-DE`, a table `xv_t` with a text column `w` declared in it, five thousand md5 digests, an index on the column and a `vacuum analyze`. Then write the string `0.1` into the collation's recorded version by hand, which puts the database in the state a library upgrade leaves it in.

  Now work the incident. Run an ordinary range query over the column and keep only the first line of what comes back, merging the error stream into the output so you get the line the server wrote rather than the answer.

  Then produce the work list - every index that depends on a collation whose recorded version differs from the one its provider reports now - as the index name, the collation name, the recorded version, and a boolean for whether it is stale rather than the current version string, so the file does not depend on which ICU this machine has.

  Then repair it in the order the hint prints: rebuild the index first, discarding its output, then refresh the collation's version and keep the last line, and append the recorded-against-current comparison. Finish by counting the work list again.

  Write four files:

  - `warn.txt`: one line, the first line the range query produced.
  - `list.txt`: one line, `index|collation|recorded|stale`.
  - `done.txt`: two lines, the tag the refresh printed and then the comparison.
  - `quiet.txt`: one line, how many indexes are left on the work list.
folder: /home/learner/lab/cv-lab/worklist
setup: |
  mkdir -p /home/learner/lab/cv-lab/worklist
  rm -f /home/learner/lab/cv-lab/worklist/*.txt
  psql -q -c "DROP TABLE IF EXISTS xv_t" -c "DROP TABLE IF EXISTS xv_b" >/dev/null 2>&1
  psql -q -c "DROP COLLATION IF EXISTS xv_de" >/dev/null 2>&1
hints:
  - 'A warning goes to the error stream, so 2>&1 before the pipe is what puts it where head can see it, and it arrives before the result row because the error stream is not buffered.'
  - 'Compare with is distinct from rather than <> so that a collation whose provider reports no version at all is not silently dropped from the list.'
  - 'ALTER COLLATION ... REFRESH VERSION prints a notice naming both versions and then its own tag, so the tag is the last line.'
checks:
  - name: What the range query said first
    run: cd /home/learner/lab/cv-lab/worklist && test -s warn.txt && cat warn.txt
    expect: |
      WARNING:  collation "xv_de" has version mismatch
  - name: The work list
    run: cd /home/learner/lab/cv-lab/worklist && test -s list.txt && cat list.txt
    expect: |
      xv_t_w|xv_de|0.1|t
  - name: The refresh, and the comparison after it
    run: cd /home/learner/lab/cv-lab/worklist && test -s done.txt && cat done.txt
    expect: |
      ALTER COLLATION
      t
  - name: The work list is empty
    run: cd /home/learner/lab/cv-lab/worklist && test -s quiet.txt && cat quiet.txt
    expect: |
      0
solution: |
  mkdir -p /home/learner/lab/cv-lab/worklist
  cd /home/learner/lab/cv-lab/worklist
  psql -q -c "CREATE COLLATION xv_de (provider = icu, locale = 'de-DE')"
  psql -q -c "create table xv_t (w text collate xv_de)"
  psql -q -c "insert into xv_t select md5(g::text) from generate_series(1, 5000) g"
  psql -q -c "create index xv_t_w on xv_t (w)"
  psql -q -c "vacuum analyze xv_t"
  psql -q -c "update pg_collation set collversion = '0.1' where collname = 'xv_de'"
  psql -tA -c "select count(*) from xv_t where w between 'a' and 'b'" 2>&1 | head -1 > warn.txt
  psql -q -tA -F '|' -c "select c.relname, co.collname, co.collversion, (co.collversion is distinct from pg_collation_actual_version(co.oid)) as stale from pg_depend d join pg_class c on c.oid = d.objid join pg_collation co on co.oid = d.refobjid where d.refclassid = 'pg_collation'::regclass and co.collversion is distinct from pg_collation_actual_version(co.oid) and c.relkind = 'i'" > list.txt
  psql -q -c "reindex index xv_t_w" >/dev/null 2>&1
  psql -c "ALTER COLLATION xv_de REFRESH VERSION" 2>&1 | tail -1 > done.txt
  psql -q -tA -c "select collversion = pg_collation_actual_version(oid) from pg_collation where collname = 'xv_de'" >> done.txt
  psql -q -tA -c "select count(*) from pg_depend d join pg_class c on c.oid = d.objid join pg_collation co on co.oid = d.refobjid where d.refclassid = 'pg_collation'::regclass and co.collversion is distinct from pg_collation_actual_version(co.oid) and c.relkind = 'i'" > quiet.txt
```

```task
id: xv-a-wrong-order-and-the-repair
title: Two plans that disagree about the same rows
goal: |
  Work in `/home/learner/lab/cv-lab/wrong`.

  Install `amcheck` if needed and create an ICU collation `xv_de` on `de-DE`. First show that it and byte order really disagree - sort the three strings `ab`, `AC` and `ad` under each and write both answers, comma-separated, German first.

  Then build the failure. Make a table `xv_b` whose column `w` is declared in `xv_de`, fill it with thirty thousand md5 digests with every second one upper-cased, and build the index `xv_b_w` with a `collate` clause that puts it in byte order instead. Run a `vacuum analyze`. Then rewrite the index's recorded collation in `pg_index` so that it claims to be in `xv_de` order while its pages are in byte order - and note that this is a hand-made lab injury, never something to do to a database you care about.

  Now catch it. Count the rows where `w` is between `a` and `b` twice, once with sequential scans turned off and once with index and bitmap scans turned off, and write a line saying the two plans disagree only if the two counts actually differ. Then run the leaf check and keep its first line.

  Finally repair it with a reindex, take the two counts again, write a line saying they agree only if they do, and append `clean` only if the leaf check now exits zero.

  Write four files:

  - `orders.txt`: two lines, the German order then the byte order.
  - `disagree.txt`: one line, exactly `the two plans disagree`.
  - `caught.txt`: one line, the first line the leaf check produced.
  - `agree.txt`: two lines, exactly `the two plans agree` and then `clean`.
folder: /home/learner/lab/cv-lab/wrong
setup: |
  mkdir -p /home/learner/lab/cv-lab/wrong
  rm -f /home/learner/lab/cv-lab/wrong/*.txt
  psql -q -c "DROP TABLE IF EXISTS xv_t" -c "DROP TABLE IF EXISTS xv_b" >/dev/null 2>&1
  psql -q -c "DROP COLLATION IF EXISTS xv_de" >/dev/null 2>&1
hints:
  - 'indcollation is an oidvector and there is no cast to it from oid, so the value has to go through text on the way.'
  - 'Capture a count into a shell variable with $(...) and compare the two with a test, so the file records the invariant rather than a number that depends on how much data you loaded.'
  - 'Turning off enable_seqscan forces the index plan and turning off both enable_indexscan and enable_bitmapscan forces the sequential one; the setting lasts for the rest of the psql session, so it can go in a -c before the query.'
checks:
  - name: The two orders really differ
    run: cd /home/learner/lab/cv-lab/wrong && test -s orders.txt && cat orders.txt
    expect: |
      ab,AC,ad
      AC,ab,ad
  - name: The index and the table disagree
    run: cd /home/learner/lab/cv-lab/wrong && test -s disagree.txt && cat disagree.txt
    expect: |
      the two plans disagree
  - name: What amcheck found
    run: cd /home/learner/lab/cv-lab/wrong && test -s caught.txt && cat caught.txt
    expect: |
      ERROR:  item order invariant violated for index "xv_b_w"
  - name: Repaired, and checked again
    run: cd /home/learner/lab/cv-lab/wrong && test -s agree.txt && cat agree.txt
    expect: |
      the two plans agree
      clean
solution: |
  mkdir -p /home/learner/lab/cv-lab/wrong
  cd /home/learner/lab/cv-lab/wrong
  psql -q -c "CREATE EXTENSION IF NOT EXISTS amcheck"
  psql -q -c "CREATE COLLATION xv_de (provider = icu, locale = 'de-DE')"
  psql -q -tA -c "select string_agg(w, ',' order by w collate xv_de) from (values ('ab'), ('AC'), ('ad')) v(w)" > orders.txt
  psql -q -tA -c "select string_agg(w, ',' order by w collate \"C\") from (values ('ab'), ('AC'), ('ad')) v(w)" >> orders.txt
  psql -q -c "create table xv_b (w text collate xv_de)"
  psql -q -c "insert into xv_b select case when g % 2 = 0 then upper(md5(g::text)) else md5(g::text) end from generate_series(1, 30000) g"
  psql -q -c "create index xv_b_w on xv_b (w collate \"C\")"
  psql -q -c "vacuum analyze xv_b"
  psql -q -c "update pg_index set indcollation = (select oid from pg_collation where collname = 'xv_de')::text::oidvector where indexrelid = 'xv_b_w'::regclass"
  IDX=$(psql -q -tA -c "set enable_seqscan = off" -c "select count(*) from xv_b where w between 'a' and 'b'")
  SEQ=$(psql -q -tA -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "select count(*) from xv_b where w between 'a' and 'b'")
  [ "$IDX" != "$SEQ" ] && echo "the two plans disagree" > disagree.txt
  psql -tA -c "select bt_index_check('xv_b_w')" 2>&1 | head -1 > caught.txt
  psql -q -c "reindex index xv_b_w"
  IDX=$(psql -q -tA -c "set enable_seqscan = off" -c "select count(*) from xv_b where w between 'a' and 'b'")
  SEQ=$(psql -q -tA -c "set enable_indexscan = off" -c "set enable_bitmapscan = off" -c "select count(*) from xv_b where w between 'a' and 'b'")
  [ "$IDX" = "$SEQ" ] && echo "the two plans agree" > agree.txt
  psql -q -o /dev/null -c "select bt_index_check('xv_b_w')" && echo clean >> agree.txt
```
