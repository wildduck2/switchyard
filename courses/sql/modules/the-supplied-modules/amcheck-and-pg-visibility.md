---
id: amcheck-and-pg-visibility
title: "amcheck and pg_visibility"
summary: "Two supplied modules that check an index and a heap against what their own structure requires, and read the visibility map the planner trusts when it answers a query without touching the table."
minutes: 46
objectives:
  - "Install amcheck and pg_visibility and say which of their functions a monitoring role may run"
  - "Verify a B-tree and a heap, and read what each function refuses to check and why"
  - "Read the visibility map page by page and say what a delete, a vacuum, a freeze and a truncation each did to it"
  - "Run pg_amcheck over a table and its indexes and read its exit status"
---

The module on [[indexes]] described a B-tree as a tree of pages with a sorted array of items on every leaf and a high key bounding each page. The module on [[mvcc-and-vacuum]] described the visibility map as a bit per page saying every row on that page is visible to every transaction. Both are claims about bytes on disk, and the server makes both of them to itself: it uses an index because the catalogue says the index is valid, and it answers a query from an index alone because the map says it may.

This lesson is the two supplied modules that check those claims rather than assume them. `amcheck` walks an index and a heap and compares what is there against what the structure requires. `pg_visibility` reads the visibility map and compares it against the pages it describes. Neither of them prints anything when all is well, which is the most important single fact about both and the reason this lesson is largely about reading silence correctly.

The lab is the course database with three tables built and dropped on the way through, beside the course MySQL and a SQLite file. Nothing here is corrupted on purpose: a damaged page is easy to make and a poor thing to leave behind on a machine, and the useful half of these modules is the half a healthy table teaches, which is where every reading below comes from.

## The two modules

Both are on the shelf the module on [[extensions]] read, both at the version the distribution shipped, and neither is installed or trusted.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select a.name, a.default_version, v.trusted, a.installed_version is not null as installed, a.comment from pg_available_extensions a join pg_available_extension_versions v using (name) where v.version = a.default_version and a.name in ('amcheck','pg_visibility') order by a.name"
amcheck|1.5|f|f|functions for verifying relation integrity
pg_visibility|1.2|f|f|examine the visibility map (VM) and page-level visibility info
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_extension"
1
```

One extension, which is the procedural language the template database carried. Two statements add the two modules.

```console runnable
$ psql -w -X -q -d learner -c "create extension amcheck" -c "create extension pg_visibility"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select extname, extversion from pg_extension where extname <> 'plpgsql' order by extname"
amcheck|1.5
pg_visibility|1.2
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) as functions, count(distinct p.proname) as names from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname in ('amcheck','pg_visibility') group by 1 order by 1"
amcheck|9|4
pg_visibility|8|6
```

Nine functions under four names and eight under six. The gap in each row is the overloads, and `amcheck` has most of them because its two B-tree functions each take three or four different argument lists.

## What the functions take

The four names are a B-tree check, a B-tree check that also walks the parent pages, a GIN check and a heap check. The three B-tree forms are where the arguments live.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select p.proname, pg_get_function_arguments(p.oid) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('bt_index_check','bt_index_parent_check','gin_index_check') order by 1, 2"
bt_index_check|index regclass
bt_index_check|index regclass, heapallindexed boolean
bt_index_check|index regclass, heapallindexed boolean, checkunique boolean
bt_index_parent_check|index regclass
bt_index_parent_check|index regclass, heapallindexed boolean
bt_index_parent_check|index regclass, heapallindexed boolean, rootdescend boolean
bt_index_parent_check|index regclass, heapallindexed boolean, rootdescend boolean, checkunique boolean
gin_index_check|index regclass
```

The bare form checks that every page of the index is internally consistent and that the items on each page are in order and within the page's high key. Adding `heapallindexed` turns on the second half of the job, which is to read the whole table and confirm that every row in it has an entry in this index, and that is the expensive form because it reads the heap. Adding `checkunique` confirms that a unique index really has no duplicate live rows under one key. The parent check adds the relationships between levels, so that every page's high key agrees with the entry for it in its parent, and its `rootdescend` argument makes the check re-find every leaf item by searching from the root, which is the strictest thing either module will do.

The two functions differ in more than thoroughness. The bare check takes the same lock a reader takes, so writes to the table carry on while it runs. The parent check takes a stronger one that blocks writes for the duration, which makes it the right thing to run on a replica or in a maintenance window and the wrong thing to run casually against a busy table.

```console runnable
$ psql -w -X -d learner -tAc "select pg_get_function_arguments(oid) from pg_proc where proname = 'verify_heapam'"
relation regclass, on_error_stop boolean DEFAULT false, check_toast boolean DEFAULT false, skip text DEFAULT 'none'::text, startblock bigint DEFAULT NULL::bigint, endblock bigint DEFAULT NULL::bigint, OUT blkno bigint, OUT offnum integer, OUT attnum integer, OUT msg text
```

The heap check is a different shape. It is a set returning function with four output columns, and a row in its result is a complaint: the block, the item within the block, the column if the problem is in one, and a sentence saying what is wrong. `on_error_stop` makes it give up on the first bad block instead of carrying on, `check_toast` extends the check to the out of line values a wide row points at, `skip` lets it leave out pages the visibility map says are settled, and the two block arguments narrow it to a range.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select p.proname, pg_get_function_arguments(p.oid) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'pg_visibility%' or p.proname like 'pg_check_%' or p.proname = 'pg_truncate_visibility_map' order by 1, 2"
pg_check_frozen|regclass, OUT t_ctid tid
pg_check_visible|regclass, OUT t_ctid tid
pg_truncate_visibility_map|regclass
pg_visibility|regclass, OUT blkno bigint, OUT all_visible boolean, OUT all_frozen boolean, OUT pd_all_visible boolean
pg_visibility|regclass, blkno bigint, OUT all_visible boolean, OUT all_frozen boolean, OUT pd_all_visible boolean
pg_visibility_map|regclass, OUT blkno bigint, OUT all_visible boolean, OUT all_frozen boolean
pg_visibility_map|regclass, blkno bigint, OUT all_visible boolean, OUT all_frozen boolean
pg_visibility_map_summary|regclass, OUT all_visible bigint, OUT all_frozen bigint
```

`pg_visibility` is three shapes of the same reading plus two checks and one destructive function. The first shape is a row per page of the table with three booleans: the two bits from the map and the one bit stored in the page header itself. The second shape takes a block number and gives that one page. The third gives only the two map bits, leaving out the page header, which is the difference that matters because those two sources can disagree. The summary function reduces the whole map to two counts. The two check functions return the identifiers of rows that contradict the map, and the last one deletes the map.

## Who may run them

The previous lesson's answer to this question had to be read out of the C code, because one of its four modules restricts itself in a place the catalogue does not show. Neither of these two does that, so this time the catalogue is the whole answer.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) filter (where proacl is null) as no_acl, count(*) filter (where proacl is not null) as has_acl, count(*) filter (where has_function_privilege('public', oid, 'execute')) as public_may_run from pg_proc where pronamespace = 'public'::regnamespace"
0|17|0
```

Seventeen functions in `public` and every one of them has an access control list, where `pageinspect` in the previous lesson had one on none of its thirty one. Not one of the seventeen is executable by the public.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select proname, array_to_string(proacl, ' ') from pg_proc where proname in ('verify_heapam','pg_check_frozen') order by 1"
pg_check_frozen|learner=X/learner pg_stat_scan_tables=X/learner
verify_heapam|learner=X/learner
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) filter (where has_function_privilege('pg_stat_scan_tables', p.oid, 'execute')) as monitoring_role_may_run, count(*) as functions from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname in ('amcheck','pg_visibility') group by 1 order by 1"
amcheck|0|9
pg_visibility|7|8
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select p.proname, has_function_privilege('pg_stat_scan_tables', p.oid, 'execute') as monitoring_may_run from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname = 'pg_visibility' order by 1, 2"
pg_check_frozen|t
pg_check_visible|t
pg_truncate_visibility_map|f
pg_visibility|t
pg_visibility|t
pg_visibility_map|t
pg_visibility_map|t
pg_visibility_map_summary|t
```

Those three readings are the whole privilege story. Both install scripts revoke from the public, which is why nothing is left executable by everybody. `pg_visibility` then grants seven of its eight functions to `pg_stat_scan_tables`, the predefined role whose purpose is to be granted to a monitoring account, so an operator can be given every reading in this module without being given a superuser. The one function it holds back is `pg_truncate_visibility_map`, which is the only one of the eight that changes anything. `amcheck` grants nothing to anybody: zero of its nine functions are available to the monitoring role, so every check in it is available only to the role that installed the extension, which in practice means a superuser. The reason is the work itself, since the heap check reads every byte of every row and the index check with `heapallindexed` does the same.

## Something to check

Two thousand rows, a key, a text column and a JSON column, which between them give a B-tree, a GIN index, a hash index and a BRIN index to point the checks at.

```console runnable
$ psql -w -X -d learner -q -c "create table am_t (id int primary key, tag text not null, doc jsonb not null)"
```

```console runnable
$ psql -w -X -d learner -q -c "insert into am_t select i, 'tag' || (i % 50), jsonb_build_object('n', i) from generate_series(1, 2000) i"
```

Before anything has vacuumed the table, the map is worth a look, because it is the state every one of these readings is measured against.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am_t')), (select all_frozen from pg_visibility_map_summary('am_t')), pg_relation_size('am_t', 'vm')"
0|0|0
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) as blocks, count(*) filter (where pd_all_visible) as page_bit_set from pg_visibility('am_t')"
17|0
```

The map does not exist. Its file has length zero, both summary counts are zero, and the seventeen pages the table occupies all have their own header bit clear as well. A map is not created when a table is created; it is created the first time something sets a bit in it, and the thing that sets bits is a vacuum.

```console runnable
$ psql -w -X -d learner -q -c "create index am_t_tag on am_t (tag)" -c "create index am_t_gin on am_t using gin (doc)" -c "create index am_t_hash on am_t using hash (tag)" -c "create index am_t_brin on am_t using brin (id)"
```

```console runnable
$ psql -w -X -d learner -q -c "vacuum analyze am_t"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select relpages, reltuples::int, relallvisible from pg_class where relname = 'am_t'"
17|2000|17
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select indexrelid::regclass, am.amname, pg_relation_size(indexrelid) from pg_index i join pg_class c on c.oid = i.indexrelid join pg_am am on am.oid = c.relam where i.indrelid = 'am_t'::regclass order by 1"
am_t_pkey|btree|65536
am_t_tag|btree|32768
am_t_gin|gin|131072
am_t_hash|hash|81920
am_t_brin|brin|24576
```

Seventeen pages, two thousand rows, and `relallvisible` seventeen, which is the planner's own copy of the map's count and the number it reads when it decides whether an index only scan is worth planning. Five indexes in four access methods, which is what the refusals later in this lesson need.

## Checking a B-tree

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_t_pkey')"
```

Nothing. That is the whole output of a successful check, and it is the output you will see every time you run one of these on a healthy index, so it is worth being clear about what it is.

```console runnable
$ psql -w -X -d learner -c "select bt_index_check('am_t_pkey') is null as returned_nothing"
 returned_nothing 
------------------
 f
(1 row)
```

The function returns void. It is not returning a null that `-tA` printed as an empty line; there is no value at all, which is why the comparison against null is false rather than true. A check that finds a problem does not return anything either: it raises an error. So the success condition for every function in `amcheck` is that the statement completed and said nothing.

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check(index => 'am_t_pkey', heapallindexed => true)"
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check(index => 'am_t_pkey', heapallindexed => true, checkunique => true)"
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_parent_check('am_t_pkey')"
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_parent_check(index => 'am_t_pkey', heapallindexed => true, rootdescend => true, checkunique => true)"
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_t_tag')"
```

Five more checks and five more silences, in increasing order of how much work each one did. The second read the whole table to confirm every row is in the index. The third also confirmed the key is unique. The fourth walked the parent pages. The fifth did all of it and re-found every leaf item from the root. The last is the same bare check against the other B-tree, which is not unique and has no primary key behind it.

## The lock it takes

The bare check takes the lock a reader takes, and it releases it when the function returns rather than holding it to the end of the transaction, which is unusual enough to be worth seeing.

```console runnable
$ psql -w -X -d learner -c "begin" -c "select bt_index_check('am_t_pkey')" -c "select count(*) as locks_left from pg_locks where relation = 'am_t_pkey'::regclass" -c "rollback" 2>&1 | tail -8
(1 row)

 locks_left 
------------
          0
(1 row)

ROLLBACK
```

The check ran inside an open transaction and left no lock on the index behind it. That is deliberate: a check of a large index can run for a long time, and holding a lock for the length of the surrounding transaction would make it impossible to run several checks in one session without blocking everything else. It also means you cannot use the check to pin an index against a concurrent change, which is not something anybody should want.

## What it refuses

Every function here names the access method it understands in its own error message.

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_t_gin')" 2>&1 | head -2
ERROR:  expected "btree" index as targets for verification
DETAIL:  Relation "am_t_gin" is a gin index.
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_t_hash')" 2>&1 | head -2
ERROR:  expected "btree" index as targets for verification
DETAIL:  Relation "am_t_hash" is a hash index.
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_t_brin')" 2>&1 | head -2
ERROR:  expected "btree" index as targets for verification
DETAIL:  Relation "am_t_brin" is a brin index.
```

The detail line is the useful half. The error does not say the index is broken, it says the index is not the kind of thing this function knows how to read, and it names the kind it is. That is the same arrangement the module on [[the-other-index-types]] described from the other side: a page format per access method, and therefore a verification routine per access method. GIN has one here. Hash, BRIN, GiST and SP-GiST do not, so there is no way in this module to check them at all, and the only thing that will read them is a full table scan that uses them and a comparison against one that does not.

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_t')" 2>&1 | head -2
ERROR:  "am_t" is not an index
```

```console runnable
$ psql -w -X -d learner -tAc "select gin_index_check('am_t_gin')"
```

```console runnable
$ psql -w -X -d learner -tAc "select gin_index_check('am_t_pkey')" 2>&1 | head -2
ERROR:  expected "gin" index as targets for verification
DETAIL:  Relation "am_t_pkey" is a btree index.
```

A table is not an index and the message says exactly that with no detail line, because there is nothing to explain. The GIN check is the mirror image of the B-tree one, including the symmetrical refusal when it is handed a B-tree.

## An index that is not valid

There is one more thing the B-tree check will refuse, and it is the one worth remembering, because it is a state a real database can be left in by an ordinary accident.

```console runnable
$ psql -w -X -q -d learner -c "create table am_dup (id int, tag text)" -c "insert into am_dup values (1, 'a'), (1, 'b')"
```

```console runnable
$ psql -w -X -d learner -c "create unique index concurrently am_dup_i on am_dup (id)" 2>&1 | head -2
ERROR:  could not create unique index "am_dup_i"
DETAIL:  Key (id)=(1) is duplicated.
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select indexrelid::regclass, indisvalid, indisready from pg_index where indrelid = 'am_dup'::regclass"
am_dup_i|f|f
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_dup_i')" 2>&1 | head -2
ERROR:  cannot check index "am_dup_i"
DETAIL:  Index is not valid.
```

```console runnable
$ psql -w -X -q -d learner -c "drop table am_dup"
```

A concurrent index build does its work in several passes with the transaction committed between them, so when the last pass fails there is already a catalogue row for the index and it cannot be rolled back. What is left is an index marked neither valid nor ready: the planner will not use it, inserts still maintain it, and nothing in a normal day's output mentions it. The check refuses it, and the refusal is the reading, because an invalid index is not a corrupt index and a check that happily passed it would be telling you nothing. The fix is to drop it and build it again.

## A partitioned index

```console runnable
$ psql -w -X -q -d learner -c "create table am_p (id int, tag text) partition by range (id)" -c "create table am_p1 partition of am_p for values from (1) to (1000)" -c "create index am_p_i on am_p (id)"
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_p_i')" 2>&1 | head -2
ERROR:  expected "btree" index as targets for verification
DETAIL:  Relation "am_p_i" is a btree index.
```

```console runnable
$ psql -w -X -d learner -tAc "select bt_index_check('am_p1_id_idx')"
```

```console runnable
$ psql -w -X -q -d learner -c "drop table am_p"
```

This refusal is the one that misleads. The detail line says the relation is a B-tree index, which it is, and yet the error says a B-tree index was expected. What the message does not say is that a partitioned index is a catalogue entry with no pages of its own: the data is in one index per partition, and those are what a check has to be pointed at. So checking a partitioned table means iterating over the partitions, which the program at the end of this lesson will do for you.

## Checking the heap

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from verify_heapam('am_t')"
0
```

Zero rows, which is the heap check's version of silence. It does not raise an error on a healthy table and it does not raise one on a damaged table either: a problem is a row in the result, and the reason for that difference is that one bad tuple in a large table should not stop the scan.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from verify_heapam(relation => 'am_t', on_error_stop => false, check_toast => true, skip => 'none')"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from verify_heapam(relation => 'am_t', startblock => 0, endblock => 0)"
0
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from verify_heapam(relation => 'am_t', skip => 'all-frozen')"
0
```

The full argument form returns nothing at all, so the four output columns never appear. The block range form restricted the check to page zero, and the skip form left out every page the map calls frozen, which on this table is none of them yet. Both of those exist for the same reason the approximate statistics function in the previous lesson exists: on a table of any size, the question is not whether you can check it but whether you can check the part that changed.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from verify_heapam(relation => 'am_t', skip => 'nosuch')" 2>&1 | head -2
ERROR:  invalid skip option
HINT:  Valid skip options are "all-visible", "all-frozen", and "none".
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from verify_heapam(relation => 'am_t', startblock => 9999)" 2>&1 | head -2
ERROR:  starting block number must be between 0 and 16
```

Two refusals that are worth typing once so the messages are familiar. The skip option is spelled out in the hint, and the block number is checked against the table's real length, so the upper bound in that message is one less than the page count.

## What the heap check will and will not look at

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from verify_heapam('am_t_pkey')" 2>&1 | head -2
ERROR:  cannot check relation "am_t_pkey"
DETAIL:  This operation is not supported for indexes.
```

```console runnable
$ psql -w -X -q -d learner -c "create view am_v as select 1 as one"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from verify_heapam('am_v')" 2>&1 | head -2
ERROR:  cannot check relation "am_v"
DETAIL:  This operation is not supported for views.
```

```console runnable
$ psql -w -X -q -d learner -c "drop view am_v"
```

```console runnable
$ psql -w -X -q -d learner -c "create sequence am_s"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from verify_heapam('am_s')" 2>&1 | head -2
0
```

```console runnable
$ psql -w -X -q -d learner -c "drop sequence am_s"
```

An index is refused with a detail line saying so, and a view is refused the same way, and both of those are what anybody would expect. The sequence is the surprise: it is accepted and it passes. A sequence is stored as a one page heap with a single row in it, so it is exactly the kind of thing this function knows how to read, and the fact that it reads one is a better description of what the function does than any sentence about tables.

## The visibility map page by page

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pg_visibility('am_t') order by blkno limit 3"
0|t|f|t
1|t|f|t
2|t|f|t
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pg_visibility('am_t', 0)"
t|f|t
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pg_visibility_map('am_t', 0)"
t|f
```

Three columns per page: the map says all visible, the map says all frozen, and the page's own header says all visible. The two argument form gives one page, and the map only function gives the same page without the header bit. The distinction between the two sources is the whole reason that third column is there, and the lesson learns what it is for two sections from now.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_visibility('am_t_pkey')" 2>&1 | head -2
ERROR:  relation "am_t_pkey" is of wrong relation kind
DETAIL:  This operation is not supported for indexes.
```

An index has no visibility map, and the message is the one `pg_visibility` uses throughout rather than the one `amcheck` uses, so the wording is different for the same kind of mistake.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) as blocks, count(*) filter (where all_visible) as visible, count(*) filter (where all_frozen) as frozen, count(*) filter (where pd_all_visible) as page_bit_set from pg_visibility('am_t')"
17|17|0|17
```

Seventeen pages, all seventeen all visible, none frozen, and all seventeen carrying the bit in their own header too. The vacuum at the start of the lesson set every one of those, because every row in the table was inserted by a single transaction that has long since committed.

## The summary and the planner's copy

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pg_visibility_map_summary('am_t')"
17|0
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am_t')), (select relallvisible from pg_class where relname = 'am_t')"
17|17
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_visibility('am_t') where all_frozen and not all_visible"
0
```

The summary is the same two counts in one row, and the second reading is the one to take in practice: the map says seventeen pages are all visible and `pg_class` says seventeen, so the planner's copy agrees with the map. That copy is updated by a vacuum or an analyze and by nothing else, which means it can be stale, and the only way to find out is to compare the two numbers as above.

The third reading checks something the map's definition forbids. A frozen page is by definition also all visible, so a page marked frozen and not visible is a contradiction in the map itself, and the count of them should always be zero.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_check_visible('am_t')"
0
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_check_frozen('am_t')"
0
```

The two check functions do the comparison the other way around. Rather than reading the map, each one scans the pages the map makes a claim about and returns the identifier of any row that contradicts it: a row that is not yet visible to everybody on a page marked all visible, or a row that is not frozen on a page marked all frozen. Zero rows from both is the map agreeing with the table. These are the two functions to reach for when a query returns a row that should not exist or misses one that should, because a wrong bit in the visibility map produces exactly that symptom and nothing else in the server will notice.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select pg_relation_size('am_t', 'vm'), pg_relation_size('am_t', 'main') / 8192 as main_pages"
8192|17
```

The map is two bits per page, so one byte of it describes four pages and seventeen pages need five bytes, and it is stored as a single page of file because a page is the smallest unit the server reads or writes.

## What the map buys

```console runnable
$ psql -w -X -d learner -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from am_t where id between 1 and 100"
                                 QUERY PLAN                                 
----------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Index Only Scan using am_t_pkey on am_t (actual rows=100.00 loops=1)
         Index Cond: ((id >= 1) AND (id <= 100))
         Heap Fetches: 0
         Index Searches: 1
(5 rows)
```

An index only scan, and the line to read is `Heap Fetches`. The query was answered out of the index alone: a hundred index entries matched, and for every one of them the executor checked the map, found the page marked all visible, and trusted the index entry without going to the table. Zero heap fetches on a scan of a hundred rows is a hundred page visits that did not happen.

## A delete clears it

```console runnable
$ psql -w -X -q -d learner -c "delete from am_t where id % 5 = 0"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) as blocks, count(*) filter (where all_visible) as visible, count(*) filter (where pd_all_visible) as page_bit_set from pg_visibility('am_t')"
17|0|0
```

Four hundred rows deleted and the map is empty. Not stale, not partly right: every page that lost a row had its bit cleared, and since the deleted keys were spread over the whole table, that is every page. The page header bits went with them.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am_t')), (select relallvisible from pg_class where relname = 'am_t')"
0|17
```

The planner's copy did not move. `pg_class` still says seventeen pages are all visible and the map says none are, which is the disagreement the comparison exists to find, and it will stay until something vacuums or analyses the table. That is not a bug; it is a cached number that is allowed to be wrong, and the cost of it being wrong is a plan chosen on an estimate that is too optimistic.

```console runnable
$ psql -w -X -d learner -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from am_t where id between 1 and 100"
                                QUERY PLAN                                 
---------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Index Only Scan using am_t_pkey on am_t (actual rows=80.00 loops=1)
         Index Cond: ((id >= 1) AND (id <= 100))
         Heap Fetches: 100
         Index Searches: 1
(5 rows)
```

The same query, the same plan, and a hundred heap fetches instead of zero. The planner still chose an index only scan, because it was reading `relallvisible` and `relallvisible` still said the pages were all visible, and then the executor had to visit the table for every single matching entry anyway. An index only scan with a heap fetch per row is just an index scan with extra bookkeeping, and this is what it looks like. The two numbers on that line are worth comparing as well: a hundred fetches for eighty rows, because the index still holds an entry for each of the twenty deleted rows and the executor has to visit the table to find out that is what they are.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_check_visible('am_t')), (select count(*) from pg_check_frozen('am_t')), (select count(*) from verify_heapam('am_t')), (select bt_index_check('am_t_pkey', true) is null)"
0|0|0|f
```

Nothing is wrong, though. Both check functions return nothing, the heap check returns nothing, and the B-tree check with `heapallindexed` still returns void rather than a value. A cleared map is correct: the bits were cleared because the pages really do contain rows whose fate is not settled for every transaction. The map lost no information it was entitled to keep.

## A vacuum puts it back

```console runnable
$ psql -w -X -q -d learner -c "vacuum am_t"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pg_visibility_map_summary('am_t')"
17|0
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am_t')), (select relallvisible from pg_class where relname = 'am_t')"
17|17
```

```console runnable
$ psql -w -X -d learner -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from am_t where id between 1 and 100"
                                QUERY PLAN                                 
---------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Index Only Scan using am_t_pkey on am_t (actual rows=80.00 loops=1)
         Index Cond: ((id >= 1) AND (id <= 100))
         Heap Fetches: 0
         Index Searches: 1
(5 rows)
```

A plain vacuum set all seventeen bits again and brought the planner's copy back into agreement, and the heap fetches are back to zero. This is the half of a vacuum's job that is not about space: it marks pages all visible so that index only scans work, and on a table that is read far more often than it is written, that is the part worth having an autovacuum for.

## Freezing

```console runnable
$ psql -w -X -q -d learner -c "vacuum freeze am_t"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pg_visibility_map_summary('am_t')"
17|17
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) from pg_visibility('am_t') where all_frozen and not all_visible"
0
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_check_frozen('am_t')"
0
```

A freeze sets the second bit as well. Both counts are now seventeen, which says every page of this table is not only visible to everybody but will never need a visibility check again, and that is what lets a later vacuum skip those pages entirely rather than reading them to find out there is nothing to do. The contradiction count is still zero and the frozen check still finds nothing, so the two bits agree with each other and with the rows.

## Throwing the map away

The last `pg_visibility` function is the only one that writes, and seeing what it does is the clearest way to understand what the map is and is not.

```console runnable
$ psql -w -X -d learner -tAc "select pg_truncate_visibility_map('am_t') is null as returned_nothing"
f
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am_t')), (select all_frozen from pg_visibility_map_summary('am_t')), pg_relation_size('am_t', 'vm')"
0|0|0
```

It returns void like the amcheck functions, and after it the map is gone: both counts zero and a file of length zero, exactly as the table looked before its first vacuum.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) filter (where pd_all_visible) as page_bit_still_set, count(*) filter (where all_visible) as map_bit_set from pg_visibility('am_t')"
17|0
```

But the pages themselves still say all visible. Seventeen page headers carry the bit and the map carries none, which is the one asymmetry in this whole arrangement: the bit in the page header is the authority and the map is a cache of it, a cache that exists so a scan can consult one small file instead of reading every page of a large table. Throwing away the cache loses no information that cannot be rebuilt by reading the pages.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_check_visible('am_t')"
0
```

Nothing is broken, and nothing can be, because a missing bit in the map is always safe. The map is allowed to say no when the answer is yes, which costs a page visit, and it is never allowed to say yes when the answer is no, which would return a row that should not be visible. That asymmetry is why this function is safe to offer at all, and why it is the function the module does not grant to a monitoring role.

```console runnable
$ psql -w -X -d learner -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from am_t where id between 1 and 100"
                                QUERY PLAN                                 
---------------------------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Index Only Scan using am_t_pkey on am_t (actual rows=80.00 loops=1)
         Index Cond: ((id >= 1) AND (id <= 100))
         Heap Fetches: 80
         Index Searches: 1
(5 rows)
```

The query pays for it. Eighty heap fetches for the eighty rows that are left, because the executor consulted the map, found no bit set, and visited the table every time. That is the whole argument for the map stated as a measurement rather than a description: the same plan over the same rows, with the map and without it.

```console runnable
$ psql -w -X -q -d learner -c "vacuum am_t"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am_t')), (select all_frozen from pg_visibility_map_summary('am_t')), pg_relation_size('am_t', 'vm')"
17|17|8192
```

A vacuum rebuilt it from the page headers, back to seventeen and seventeen with its one page of file, and the only thing it had to do to work that out was read the pages.

## The program

Everything above is a function call against one relation at a time. The module on [[the-command-line-programs]] described the programs the distribution ships; one of them is a front end for `amcheck` that works out what to check for you.

```console runnable
$ pg_amcheck --version
pg_amcheck (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ pg_amcheck --help | head -4
pg_amcheck checks objects in a PostgreSQL database for corruption.

Usage:
  pg_amcheck [OPTION]... [DBNAME]
```

```console runnable
$ pg_amcheck -d learner -t am_t; echo "exit status $?"
exit status 0
```

```console runnable
$ pg_amcheck -d learner -t am_t --heapallindexed --parent-check; echo "exit status $?"
exit status 0
```

A version line, the first lines of a long help, and then two runs that printed nothing, which by now reads correctly: the program says nothing when every check passed, and the exit status is the thing a script tests. The second run turned on the two expensive options, so it read the whole table for each index and walked the parent pages.

```console runnable
$ pg_amcheck -d learner -t am_t --verbose 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the table oid>/' | head -6
pg_amcheck: including database "learner"
pg_amcheck: in database "learner": using amcheck version "1.5" in schema "public"
pg_amcheck: checking heap table "learner.public.am_t"
pg_amcheck: checking btree index "learner.public.am_t_pkey"
pg_amcheck: checking btree index "learner.public.am_t_tag"
pg_amcheck: checking btree index "learner.pg_toast.pg_toast_<the table oid>_index"
```

The verbose output is where the program earns its place. One table was named on the command line and four checks ran: the heap, both of the table's B-tree indexes, and the index of the out of line storage table behind the JSON column, which nothing in the command line mentioned and which is exactly the thing a person doing this by hand would forget. It also prints the version of the extension it found and the schema it is installed in, since it has to go looking for both in every database it visits.

```console runnable
$ pg_amcheck -d learner -t nosuch_table; echo "exit status $?"
pg_amcheck: error: no heap tables to check matching "nosuch_table"
exit status 1
```

```console runnable
$ pg_amcheck -d learner -t am_t -i am_t_gin; echo "exit status $?"
pg_amcheck: error: no btree indexes to check matching "am_t_gin"
exit status 1
```

Two refusals, both with exit status one. The first is a table pattern that matched nothing, and the second is the interesting one: the GIN index exists and the program will not check it, because it only drives the B-tree checks. So the program is the right tool for a table, a schema or a whole database of B-trees and heaps, and the GIN check is still a function call you make yourself.

```console runnable
$ pg_amcheck -d learner -t am_t --no-dependent-indexes; echo "exit status $?"
exit status 0
```

The last option is the one to know about on a wide table: without it, naming a table checks every index on it, and with it the table is checked alone.

## The same question in MySQL

```console runnable
$ mysql learner -e "drop table if exists am_m" > /dev/null 2>&1
```

```console runnable
$ mysql learner -e "create table am_m (id int primary key, tag varchar(20) not null, key (tag))"
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 5000; insert into am_m select seq, concat('tag', seq % 50) from (with recursive s(seq) as (select 1 union all select seq + 1 from s where seq < 2000) select seq from s) t"
```

```console runnable
$ mysql learner -e "check table am_m"
Table	Op	Msg_type	Msg_text
learner.am_m	check	status	OK
```

```console runnable
$ mysql learner -e "check table am_m quick"
Table	Op	Msg_type	Msg_text
learner.am_m	check	status	OK
```

```console runnable
$ mysql learner -e "check table am_m extended"
Table	Op	Msg_type	Msg_text
learner.am_m	check	status	OK
```

```console runnable
$ mysql learner -e "check table am_m for upgrade"
Table	Op	Msg_type	Msg_text
learner.am_m	check	status	OK
```

The equivalent is one statement with four forms, and on InnoDB all four of them do the same thing. There is no module to install and nothing to grant, because the statement is part of the server. What it checks is roughly what the heap check and the B-tree check do together: it walks the index pages, confirms the rows are in order, and counts them against the index's own count. What it will not do is tell you where the problem is: the result is a status line, and the detail goes to the server's error log.

```console runnable
$ mysql learner -e "checksum table am_m"
Table	Checksum
learner.am_m	4119821626
```

```console runnable
$ mysql learner -e "create or replace view am_mv as select id from am_m"
```

```console runnable
$ mysql learner -e "check table am_mv"
Table	Op	Msg_type	Msg_text
learner.am_mv	check	status	OK
```

```console runnable
$ mysql learner -e "drop view am_mv"
```

```console runnable
$ mysql learner -e "analyze table am_m"
Table	Op	Msg_type	Msg_text
learner.am_m	analyze	status	OK
```

The checksum statement is the other half of the toolbox and has no Postgres equivalent at all. It reads every row of the table and returns one number, which is useless by itself and exactly what you want when the question is whether two copies of a table on two servers hold the same rows. A view can be checked too, and all it does is confirm the view's definition still resolves, which is worth knowing because a view over a dropped column reports an error here rather than at query time. The analyze statement is in the group only because its result has the same shape: a status line that looks identical and means something entirely different, since all it did was refresh the statistics the planner reads.

```console runnable
$ mysql learner -e "show variables like 'innodb_validate_tablespace_paths'"
Variable_name	Value
innodb_validate_tablespace_paths	ON
```

One variable worth seeing, because it is the closest thing in this engine to the readings above. The server validates the path of every tablespace file at startup, and turning it off makes a server with many tables start faster at the cost of noticing a missing or misplaced file later rather than sooner. Beyond that, the engine's structural checks are in two programs that read a file instead of asking the server, which the previous lesson met.

There is no visibility map here, and nothing to read if there were. The equivalent of an index only scan in InnoDB is a covering index, and it needs no map because the secondary index stores the primary key and the engine's undo log answers the visibility question from the row itself rather than from a per page bit.

## SQLite

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "create table t (id integer primary key, name text not null); create index t_name on t (name); insert into t select value, 'row' || value from generate_series(1, 500); select count(*) from t"
500
```

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "pragma integrity_check"
ok
```

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "pragma quick_check"
ok
```

One pragma for each of the two jobs. The full one walks every page of every table and index, checks that the tree is well formed, that each index has exactly as many entries as its table has rows, and that every index entry matches the row it points at. The quick one does the same without the index to row comparison. Both answer with a single word on a healthy file, and on a damaged one they return a row per problem, which makes `ok` a result you have to compare rather than a status code.

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "pragma index_list(t)"
0|t_name|0|c|0
```

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "pragma index_info(t_name)"
0|1|name
```

The two index pragmas are the schema side of the same question: what indexes does this table have and which columns are in them. They are not checks, but they are what you read first when a check reports an index by name.

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "create table child (id integer primary key, parent int references t(id)); pragma foreign_keys = off; insert into child values (1, 9999); select count(*) from child"
1
```

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "pragma foreign_key_check"
child|1|t|0
```

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "pragma integrity_check"
ok
```

Then the one check in this lesson that finds something. Foreign keys in SQLite are only enforced when the connection asks for them, and the row above was inserted with enforcement off, which is a thing a real import script does. The foreign key pragma returns a row per violation: the child table, the row identifier, the parent table, and which of the table's foreign keys is the one being violated. The integrity check in the same file still says `ok`, and it is right to, because the pages are perfectly well formed and nothing about the B-trees is wrong. A reference to a row that does not exist is not corruption; it is data that disagrees with a constraint nobody was enforcing.

```console runnable
$ sqlite3 /home/learner/disc/am1/am1.db "delete from child; pragma foreign_key_check; select count(*) from child"
0
```

Deleting the bad row leaves the check with nothing to report, and that is as close to a repair as any of this gets.

## Clearing up

```console runnable
$ psql -w -X -q -d learner -c "drop table am_t"
```

```console runnable
$ psql -w -X -q -d learner -c "drop extension amcheck" -c "drop extension pg_visibility"
```

```console runnable
$ mysql learner -e "drop table am_m"
```

```console runnable
$ rm -f /home/learner/disc/am1/am1.db
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)"
1|0
```

```console runnable
$ mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'am\_%'"
tables_left
0
```

```console runnable
$ test -f /home/learner/disc/am1/am1.db && echo present || echo gone
gone
```

One extension, nothing in `public`, no table in the other engine and no file.

## What to remember

`amcheck` and `pg_visibility` both arrive on the contrib shelf, neither installed by default and neither trusted, and the module on [[other-engines]] has no equivalent of either because both are specific to how this server stores rows.

A successful check from either module prints nothing: the B-tree and GIN functions return void and raise an error when they find a problem, and the heap function returns zero rows and reports a problem as a row.

`bt_index_check` takes a reader's lock and releases it when it returns, while `bt_index_parent_check` takes a lock that blocks writes, which is why the first is safe on a busy table and the second belongs in a window or on a replica.

`heapallindexed` turns the index check into a table scan that confirms every row has an entry, and `checkunique` confirms a unique index has no duplicate live keys; both cost the price of reading the heap.

Every check names the access method it understands, so a GIN, hash or BRIN index handed to the B-tree check is refused with a detail line naming what it really is, and hash, BRIN, GiST and SP-GiST have no check in this module at all.

An index left behind by a failed concurrent build is marked neither valid nor ready, and the check refuses it rather than passing it, which is the only routine way most people ever hear about such an index.

A partitioned index has no pages of its own, so the check refuses it and the partitions have to be checked one at a time, which is what `pg_amcheck` does for you.

`verify_heapam` reads a sequence happily, because a sequence is a one page heap with one row in it.

`pg_visibility` gives three booleans per page: the map's all visible bit, the map's all frozen bit, and the bit in the page's own header, and the header bit is the authority while the map is a cache of it.

`relallvisible` in `pg_class` is the planner's copy of the map's count, it is refreshed only by a vacuum or an analyze, and comparing it against the summary function is how you find out it is stale.

A delete clears the bits for every page it touches, so an index only scan on that table keeps its plan and starts fetching from the heap once per matching row, and a plain vacuum is what sets them again.

A vacuum freeze sets the second bit as well, which is what lets a later vacuum skip the page entirely instead of reading it to find out there is nothing to do.

`pg_truncate_visibility_map` deletes the map and breaks nothing, because a map that says no when the answer is yes only costs a page visit, while the reverse would return a row that should not be visible; that asymmetry is why the function is safe and why it is the one function the module does not grant to `pg_stat_scan_tables`.

`pg_check_visible` and `pg_check_frozen` do the comparison in the other direction and return the identifier of any row that contradicts the map, which is what to run when a query returns a row that should not exist.

`pg_amcheck` drives the same functions over a table, a schema or a database, checks the out of line storage table's index as well, and reports success by saying nothing and exiting zero.

MySQL's check statement is part of the server and has four forms that do the same thing on InnoDB, reporting a status line rather than a location, and its checksum statement is the one tool here with no Postgres equivalent.

SQLite's integrity check walks every page and every index entry, its quick check skips the index to row comparison, and its foreign key check is a separate question entirely: a reference to a row that does not exist is data that disagrees with a constraint, not a damaged file, and the integrity check calls such a file `ok`.
```quiz
id: am-q1
question: A call to bt_index_check printed nothing at all, and a second call comparing its result against null printed f rather than t. What has the function told you?
options:
  - text: That the index passed, because the function returns void and reports a problem by raising an error
    correct: true
    explain: Silence is the success condition for every amcheck function that returns void. There is no value to inspect, which is why the comparison against null is false rather than true, and a check that does find something does not return a value either; it raises an error and the statement fails. In a script that means you test for the absence of an error, not for a result.
  - text: That the index is empty, since a check with nothing to report returns no rows
    why: It is not a set returning function at all, so rows do not come into it. The heap check is the one that returns rows, and a void return says nothing about how much data the index holds.
  - text: That the result was null and the comparison was spoiled by the tA flag
    why: Those flags decide how psql prints a value, and the comparison was evaluated by the server before any printing happened. It said false because there is no value, not because of how one was displayed.
  - text: That the index was skipped because the call did not name the table
    why: The one argument form is complete and the index already knows which table it belongs to. The heapallindexed argument adds a second phase to the check rather than enabling it.
```
```quiz
id: am-q2
question: You want to check the primary key of a busy table on the primary server during the working day. Which of the two B-tree functions, and why?
options:
  - text: bt_index_check, because it takes the lock a reader takes and writes carry on while it runs
    correct: true
    explain: The bare check is designed to be run on a live table. The parent check takes a lock that blocks writes for as long as it runs, which on a large index is an outage you inflicted on yourself, so it belongs on a replica or in a maintenance window. Both release their lock when the function returns rather than holding it until the transaction commits, which is why several checks can be run in one session without blocking everything else.
  - text: bt_index_parent_check with rootdescend, since the stricter check is always the better one
    why: It is stricter and it blocks writes while it runs. Strictness is worth having where the cost does not land on users, which is a replica or a window rather than a busy primary in the middle of the day.
  - text: Either one, since amcheck holds its lock until the surrounding transaction commits anyway
    why: A check inside an open transaction left no lock on the index behind it, so both release early. The difference between them is the strength of the lock while they run.
  - text: Neither, because a check cannot run at all while anything is writing to the table
    why: The bare check runs alongside writes by design. That is the whole reason there are two functions rather than one.
```
```quiz
id: am-q3
question: bt_index_check on a GIN index fails with a detail line saying the relation is a gin index. What does that tell you about checking the other index types?
options:
  - text: Only B-tree and GIN have a check here, so hash, BRIN, GiST and SP-GiST cannot be verified by this module at all
    correct: true
    explain: Every access method has its own page format, so verification has to be written once per access method. This module ships three B-tree functions and one GIN function and nothing else, which means four of the server's index types have no check available. For those, the nearest thing is a query planned to use the index compared against the same query planned without it.
  - text: The GIN index needs gin_index_check, and every other type has a function named after it in the same way
    why: There are four function names in the whole module and three of them are for B-trees. Nothing in it reads a hash, BRIN, GiST or SP-GiST page.
  - text: The index is corrupt, and the detail line names the access method that wrote the bad page
    why: The message is a refusal rather than a finding. The function did not read a single page before giving up.
  - text: The check works on any index once heapallindexed is turned on
    why: That argument adds a scan of the table to a B-tree check. It does not teach the function a second page format.
```
```quiz
id: am-q4
question: A failed create unique index concurrently left a row in pg_index with both the valid and the ready flags false, and bt_index_check refuses that index with a detail line saying it is not valid. Why is a refusal the right answer rather than a pass or a failure?
options:
  - text: Because an unfinished index is allowed to be missing entries, so a check could only refuse it or report corruption that is not there
    correct: true
    explain: A concurrent build commits between its passes, so a failure in the last one leaves a catalogue row that cannot be rolled back. The planner will not use such an index, inserts still maintain it, and nothing in a normal day's output mentions it. The refusal is therefore the reading you want, and the fix is to drop the index and build it again.
  - text: Because the index has no pages yet and there is nothing to read
    why: The build wrote pages and left a catalogue row behind. Not finishing is a different state from being empty.
  - text: Because a check needs a valid index in order to take its lock
    why: The lock is not involved. The refusal is about what the contents of an unfinished index are entitled to look like.
  - text: Because the duplicate key is still in the table and would be reported as corruption
    why: The duplicate is ordinary data in an ordinary table, and the check refused the index before reading any of it.
```
```quiz
id: am-q5
question: bt_index_check on a partitioned table's index fails saying a btree index was expected, while the detail line says the relation is a btree index. What is actually wrong?
options:
  - text: A partitioned index has no pages of its own, so the per partition indexes are what a check has to be given
    correct: true
    explain: The partitioned index is a catalogue entry that ties together one real index per partition, and the real indexes are where the data is. Checking a partitioned table therefore means iterating over its partitions, which is one of the things pg_amcheck will do for you. The message is confusing because both halves of it are true at once.
  - text: The function needs the partition key passed as a second argument
    why: There is no such argument. The function takes one relation and expects that relation to have pages.
  - text: The detail line is wrong and the real problem is the lock level
    why: The detail line is accurate about what the relation is, which is exactly what makes the pair of lines read oddly. No lock was taken.
  - text: The partition has to be attached before anything on it can be checked
    why: The partition was attached, and the check of its own index passed in the very next statement.
```
```quiz
id: am-q6
question: verify_heapam refuses an index and refuses a view, and accepts a sequence and returns zero rows for it. What does accepting the sequence tell you about the function?
options:
  - text: That it reads anything stored as a heap, and a sequence is a one page heap holding a single row
    correct: true
    explain: The function's subject is the heap format rather than the idea of a table. A sequence is stored as one page with one row on it, so it is exactly the kind of thing the function knows how to read, and reading one is a better description of what it does than any sentence about tables. An index and a view are refused because neither is stored that way.
  - text: That a sequence has no pages, so there is nothing for the function to object to
    why: It has one page with a row in it. That is why the function can read it rather than why it declines to.
  - text: That sequences take a separate code path which always returns zero rows
    why: There is one code path, and the sequence went through it as the heap it is.
  - text: That the refusals for the index and the view are about privileges rather than storage
    why: Both detail lines say the operation is not supported for that kind of relation, which is a statement about storage.
```
```quiz
id: am-q7
question: pg_visibility_map_summary reports zero all visible pages while pg_class reports seventeen for the same table. Which of the two numbers is stale, and what will refresh it?
options:
  - text: The pg_class number, and only a vacuum or an analyze writes it
    correct: true
    explain: relallvisible is a cached copy of the map's count, maintained by vacuum and analyze and by nothing else, so it is allowed to be wrong between them. The planner reads the cached copy rather than the map when it decides whether an index only scan is worth planning, which means a stale copy produces a plan chosen on an estimate that is too optimistic. Comparing the two numbers is the only way to find out.
  - text: The summary, which reads the map lazily and catches up at the next checkpoint
    why: The summary reads the map file as it stands now. Nothing about it is lazy, and a checkpoint does not touch either count.
  - text: Neither, because the two columns count different things
    why: They count the same thing, which is what makes the comparison worth making.
  - text: The pg_class number, and the next query against the table will correct it
    why: Queries do not maintain that column. Only a vacuum or an analyze writes it.
```
```quiz
id: am-q8
question: After a delete had cleared the visibility map, the same query kept its index only scan and reported a hundred heap fetches for eighty rows. Why did the plan not change, and why are there more fetches than rows?
options:
  - text: The planner was reading the stale cached count, and the index still holds an entry for each deleted row
    correct: true
    explain: Nothing told the planner the map was empty, because relallvisible had not been updated and still claimed every page was all visible. So it planned an index only scan and the executor then had to visit the table for every matching entry, including the twenty whose rows are dead, which is where the extra fetches come from. An index only scan with a fetch per entry is an index scan with extra bookkeeping.
  - text: The planner knew the map was empty and chose the index only scan anyway because it is still cheaper
    why: With a fetch per entry it is not cheaper. The plan was chosen on a number that was out of date.
  - text: The twenty extra fetches are the executor rechecking the eighty rows it returned
    why: Nothing is rechecked. The twenty are the entries for the deleted rows, which have to be visited to discover that is what they are.
  - text: The plan was cached from the earlier run and would change on the next statement
    why: Each of those statements was planned fresh. What persisted across them was the catalogue's count, not a plan.
```
```quiz
id: am-q9
question: pg_truncate_visibility_map deleted a table's map, and every check run afterwards still reported nothing wrong. Why is deleting the map safe when deleting an index would not be?
options:
  - text: Because the bit in each page header is the real authority and is still there, so a missing map bit costs only a page visit
    correct: true
    explain: The map is a cache of the page level bits, kept so that a scan can read one small file instead of every page of a large table. It is allowed to say no when the answer is yes, which costs a heap fetch, and it is never allowed to say yes when the answer is no, which would return a row that should not be visible. That asymmetry is what makes the function safe to offer, and the next vacuum rebuilds the map by reading the pages.
  - text: Because a vacuum rebuilds it from the write ahead log
    why: It is rebuilt by reading the pages and the bits they already carry. The log is not consulted.
  - text: Because the map is only an optimisation and nothing actually reads it
    why: An index only scan reads it for every matching entry, which is why the same query went from zero heap fetches to eighty.
  - text: Because the function clears the page header bits as well, leaving the two sources consistent
    why: All seventeen page headers still carried the bit afterwards, which is exactly what makes the rebuild cheap.
```

```task
id: p-am-checks
title: "Installing the two modules and checking a table"
folder: /home/learner/lab/amcheck-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/amcheck-1
  cd /home/learner/lab/amcheck-1
  rm -f modules.txt checks.txt refusals.txt heap.txt
  psql -w -X -q -d learner -c "drop table if exists am1_t" -c "drop table if exists am1_dup" > /dev/null 2>&1
  for E in amcheck pg_visibility; do psql -w -X -q -d learner -c "drop extension if exists $E" > /dev/null 2>&1; done
  psql -w -X -q -d learner -c "create table am1_t (id int primary key, tag text not null, doc jsonb not null)" -c "insert into am1_t select i, 'tag' || (i % 50), jsonb_build_object('n', i) from generate_series(1, 2000) i" -c "create index am1_t_tag on am1_t (tag)" -c "create index am1_t_gin on am1_t using gin (doc)" -c "create index am1_t_hash on am1_t using hash (tag)" -c "vacuum analyze am1_t" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table am1_dup (id int, tag text)" -c "insert into am1_dup values (1, 'a'), (1, 'b')" > /dev/null 2>&1
goal: |
  Install amcheck and pg_visibility, record who is allowed to run what, then check an index and a heap and collect every refusal, writing four files in /home/learner/lab/amcheck-1. The table am1_t of two thousand rows with a primary key, a btree index on its tag column, a GIN index on its doc column and a hash index on its tag column, and the table am1_dup holding two rows with the same id, are already in the database. Clear out anything left from an earlier run first, and leave both tables dropped at the end.

  1. `modules.txt` -- the two modules with their default version, trusted flag and whether they are installed, then the two installed with their versions, then each one with its function count and the number of distinct names those functions have, then each one with how many of its functions the public and the pg_stat_scan_tables role may run beside its total, and then the name of the one pg_visibility function that role may not run.
  2. `checks.txt` -- whether the bare check on the primary key returned a value, the same for the check with heapallindexed and checkunique turned on, the same for the parent check with heapallindexed, rootdescend and checkunique turned on, the same two answers for the other btree index and the GIN index on one line, and then the answer and the number of locks left on the index when the check is run inside an open transaction that is rolled back.
  3. `refusals.txt` -- the error from the btree check against the GIN index, against the hash index and against the table itself, the error from the GIN check against a btree index, the error from a concurrent unique index build on the table with the duplicate, the catalogue row that build left behind with its valid and ready flags, and the error from the btree check against that index.
  4. `heap.txt` -- the rows the heap check returns in four forms on one line, the error for a skip option that is not one, the error for a starting block the table does not have, the error for the heap check against an index, the rows it returns for a sequence, and the number of relations of your own left in public once the tables are dropped.
hints:
  - 'bt_index_check returns void, so compare the call against null to get something printable'
  - 'The three btree forms take named arguments, and gin_index_check takes only the index'
  - 'A failed create unique index concurrently leaves a row in pg_index with indisvalid and indisready false'
  - 'verify_heapam is a set returning function, so count its rows rather than looking for a value'
solution: |
  cd /home/learner/lab/amcheck-1
  rm -f modules.txt checks.txt refusals.txt heap.txt
  echo "available and installed before anything:" > modules.txt
  psql -w -X -d learner -tA -F '|' -c "select a.name, a.default_version, v.trusted, a.installed_version is not null as installed from pg_available_extensions a join pg_available_extension_versions v using (name) where v.version = a.default_version and a.name in ('amcheck','pg_visibility') order by a.name" >> modules.txt
  psql -w -X -q -d learner -c "create extension amcheck" -c "create extension pg_visibility"
  echo "installed now:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select extname, extversion from pg_extension where extname <> 'plpgsql' order by extname" >> modules.txt
  echo "functions and distinct names:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) as functions, count(distinct p.proname) as names from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname in ('amcheck','pg_visibility') group by 1 order by 1" >> modules.txt
  echo "who may run them:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) filter (where has_function_privilege('public', p.oid, 'execute')) as public_may_run, count(*) filter (where has_function_privilege('pg_stat_scan_tables', p.oid, 'execute')) as that_role_may_run, count(*) as functions from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname in ('amcheck','pg_visibility') group by 1 order by 1" >> modules.txt
  echo "the one pg_visibility function that role may not run:" >> modules.txt
  psql -w -X -d learner -tAc "select p.proname from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname = 'pg_visibility' and not has_function_privilege('pg_stat_scan_tables', p.oid, 'execute') order by 1" >> modules.txt
  echo "the bare check on the primary key:" > checks.txt
  psql -w -X -d learner -tAc "select bt_index_check('am1_t_pkey') is null as returned_a_value" >> checks.txt
  echo "with heapallindexed and checkunique:" >> checks.txt
  psql -w -X -d learner -tAc "select bt_index_check(index => 'am1_t_pkey', heapallindexed => true, checkunique => true) is null as returned_a_value" >> checks.txt
  echo "the parent check with everything on:" >> checks.txt
  psql -w -X -d learner -tAc "select bt_index_parent_check(index => 'am1_t_pkey', heapallindexed => true, rootdescend => true, checkunique => true) is null as returned_a_value" >> checks.txt
  echo "the other btree and the gin index:" >> checks.txt
  psql -w -X -d learner -tA -F '|' -c "select bt_index_check('am1_t_tag') is null, gin_index_check('am1_t_gin') is null" >> checks.txt
  echo "the check and the locks left, inside one transaction:" >> checks.txt
  psql -w -X -q -d learner -tA -c "begin" -c "select bt_index_check('am1_t_pkey') is null as returned_a_value" -c "select count(*) as locks_left from pg_locks where relation = 'am1_t_pkey'::regclass" -c "rollback" >> checks.txt
  echo "the btree check on a gin index:" > refusals.txt
  psql -w -X -d learner -tAc "select bt_index_check('am1_t_gin')" >> refusals.txt 2>&1
  echo "on a hash index:" >> refusals.txt
  psql -w -X -d learner -tAc "select bt_index_check('am1_t_hash')" >> refusals.txt 2>&1
  echo "on the table itself:" >> refusals.txt
  psql -w -X -d learner -tAc "select bt_index_check('am1_t')" >> refusals.txt 2>&1
  echo "the gin check on a btree index:" >> refusals.txt
  psql -w -X -d learner -tAc "select gin_index_check('am1_t_pkey')" >> refusals.txt 2>&1
  echo "a concurrent unique build that cannot succeed:" >> refusals.txt
  psql -w -X -d learner -c "create unique index concurrently am1_dup_i on am1_dup (id)" >> refusals.txt 2>&1
  echo "what it left in the catalogue:" >> refusals.txt
  psql -w -X -d learner -tA -F '|' -c "select indexrelid::regclass, indisvalid, indisready from pg_index where indrelid = 'am1_dup'::regclass" >> refusals.txt
  echo "and the check on that index:" >> refusals.txt
  psql -w -X -d learner -tAc "select bt_index_check('am1_dup_i')" >> refusals.txt 2>&1
  psql -w -X -q -d learner -c "drop table am1_dup"
  echo "rows from the heap check in four forms:" > heap.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from verify_heapam('am1_t')), (select count(*) from verify_heapam(relation => 'am1_t', check_toast => true)), (select count(*) from verify_heapam(relation => 'am1_t', startblock => 0, endblock => 0)), (select count(*) from verify_heapam(relation => 'am1_t', skip => 'all-visible'))" >> heap.txt
  echo "a skip option that is not one:" >> heap.txt
  psql -w -X -d learner -tAc "select count(*) from verify_heapam(relation => 'am1_t', skip => 'nosuch')" >> heap.txt 2>&1
  echo "a block that is not there:" >> heap.txt
  psql -w -X -d learner -tAc "select count(*) from verify_heapam(relation => 'am1_t', startblock => 9999)" >> heap.txt 2>&1
  echo "the heap check on an index:" >> heap.txt
  psql -w -X -d learner -tAc "select count(*) from verify_heapam('am1_t_pkey')" >> heap.txt 2>&1
  echo "and on a sequence:" >> heap.txt
  psql -w -X -q -d learner -c "create sequence am1_s"
  psql -w -X -d learner -tAc "select count(*) from verify_heapam('am1_s')" >> heap.txt 2>&1
  psql -w -X -q -d learner -c "drop sequence am1_s" -c "drop table am1_t"
  echo "relations of my own left in public:" >> heap.txt
  psql -w -X -d learner -tAc "select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'am1%'" >> heap.txt
checks:
  - name: "the two modules and who may run them"
    run: cd /home/learner/lab/amcheck-1 && test -s modules.txt && cat modules.txt
    expect: |
      available and installed before anything:
      amcheck|1.5|f|f
      pg_visibility|1.2|f|f
      installed now:
      amcheck|1.5
      pg_visibility|1.2
      functions and distinct names:
      amcheck|9|4
      pg_visibility|8|6
      who may run them:
      amcheck|0|0|9
      pg_visibility|0|7|8
      the one pg_visibility function that role may not run:
      pg_truncate_visibility_map
  - name: "five checks and the lock they leave"
    run: cd /home/learner/lab/amcheck-1 && test -s checks.txt && cat checks.txt
    expect: |
      the bare check on the primary key:
      f
      with heapallindexed and checkunique:
      f
      the parent check with everything on:
      f
      the other btree and the gin index:
      f|f
      the check and the locks left, inside one transaction:
      f
      0
  - name: "every refusal"
    run: cd /home/learner/lab/amcheck-1 && test -s refusals.txt && cat refusals.txt
    expect: |
      the btree check on a gin index:
      ERROR:  expected "btree" index as targets for verification
      DETAIL:  Relation "am1_t_gin" is a gin index.
      on a hash index:
      ERROR:  expected "btree" index as targets for verification
      DETAIL:  Relation "am1_t_hash" is a hash index.
      on the table itself:
      ERROR:  "am1_t" is not an index
      the gin check on a btree index:
      ERROR:  expected "gin" index as targets for verification
      DETAIL:  Relation "am1_t_pkey" is a btree index.
      a concurrent unique build that cannot succeed:
      ERROR:  could not create unique index "am1_dup_i"
      DETAIL:  Key (id)=(1) is duplicated.
      what it left in the catalogue:
      am1_dup_i|f|f
      and the check on that index:
      ERROR:  cannot check index "am1_dup_i"
      DETAIL:  Index is not valid.
  - name: "the heap check"
    run: cd /home/learner/lab/amcheck-1 && test -s heap.txt && cat heap.txt
    expect: |
      rows from the heap check in four forms:
      0|0|0|0
      a skip option that is not one:
      ERROR:  invalid skip option
      HINT:  Valid skip options are "all-visible", "all-frozen", and "none".
      a block that is not there:
      ERROR:  starting block number must be between 0 and 16
      the heap check on an index:
      ERROR:  cannot check relation "am1_t_pkey"
      DETAIL:  This operation is not supported for indexes.
      and on a sequence:
      0
      relations of my own left in public:
      0
```

```task
id: p-am-visibility
title: "Following the visibility map through four statements"
folder: /home/learner/lab/amcheck-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/amcheck-2
  cd /home/learner/lab/amcheck-2
  rm -f before.txt after.txt deleted.txt restored.txt
  psql -w -X -q -d learner -c "drop table if exists am2_t" > /dev/null 2>&1
  for E in amcheck pg_visibility; do psql -w -X -q -d learner -c "create extension if not exists $E" > /dev/null 2>&1; done
  psql -w -X -q -d learner -c "create table am2_t (id int primary key, tag text not null)" -c "insert into am2_t select i, 'tag' || (i % 50) from generate_series(1, 2000) i" > /dev/null 2>&1
goal: |
  Follow one table's visibility map from the moment it has none through a vacuum, a delete, a freeze and a truncation, writing four files in /home/learner/lab/amcheck-2. The table am2_t of two thousand rows with a primary key is already in the database and has never been vacuumed. Clear out anything left from an earlier run first, and leave the table dropped at the end.

  1. `before.txt` -- the two summary counts and the size of the map file before anything has vacuumed the table, then the number of pages beside how many carry the bit in their own header and how many carry it in the map, then the relpages, reltuples and relallvisible the catalogue holds for the table.
  2. `after.txt` -- after a vacuum analyze, the two summary counts and the map file size, then the page count with the all visible, all frozen and page header counts, then the summary count beside relallvisible, then both check functions and the number of pages that claim to be frozen without being visible, and then the heap fetches line from an analysed plan of a count over the first hundred ids.
  3. `deleted.txt` -- after deleting every fifth row, the page count with the all visible and page header counts, the summary count beside relallvisible, the heap fetches line from the same plan, and then both check functions, the heap check row count and whether the index check with heapallindexed returned a value, all on one line.
  4. `restored.txt` -- the summary count beside relallvisible after a plain vacuum and the heap fetches line again, the two summary counts after a vacuum freeze, whether the truncation returned a value, the two summary counts and the map file size after it, the page header count beside the map count, the heap fetches line with no map, the two counts and the map file size after one more vacuum, and the number of relations of your own left in public once the table is dropped.
hints:
  - 'pg_visibility_map_summary gives both counts in one row, and pg_relation_size takes vm as its fork name'
  - 'relallvisible in pg_class is the planner copy and only a vacuum or an analyze writes it'
  - 'The plan line you want comes from explain with analyze on and costs, timing, summary and buffers off'
  - 'pg_truncate_visibility_map returns void, so compare it against null the way the index checks are compared'
solution: |
  cd /home/learner/lab/amcheck-2
  rm -f before.txt after.txt deleted.txt restored.txt
  echo "the summary and the map file before any vacuum:" > before.txt
  psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am2_t')), (select all_frozen from pg_visibility_map_summary('am2_t')), pg_relation_size('am2_t', 'vm')" >> before.txt
  echo "pages, page header bits and map bits:" >> before.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) as blocks, count(*) filter (where pd_all_visible) as page_bit_set, count(*) filter (where all_visible) as map_bit_set from pg_visibility('am2_t')" >> before.txt
  echo "what the catalogue says about the table:" >> before.txt
  psql -w -X -d learner -tA -F '|' -c "select relpages, reltuples::int, relallvisible from pg_class where relname = 'am2_t'" >> before.txt
  psql -w -X -q -d learner -c "vacuum analyze am2_t"
  echo "the summary and the map file after a vacuum analyze:" > after.txt
  psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am2_t')), (select all_frozen from pg_visibility_map_summary('am2_t')), pg_relation_size('am2_t', 'vm')" >> after.txt
  echo "the four counts page by page:" >> after.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) as blocks, count(*) filter (where all_visible) as visible, count(*) filter (where all_frozen) as frozen, count(*) filter (where pd_all_visible) as page_bit_set from pg_visibility('am2_t')" >> after.txt
  echo "the summary against the planner's copy:" >> after.txt
  psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am2_t')), (select relallvisible from pg_class where relname = 'am2_t')" >> after.txt
  echo "both check functions and the contradiction count:" >> after.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_check_visible('am2_t')), (select count(*) from pg_check_frozen('am2_t')), (select count(*) from pg_visibility('am2_t') where all_frozen and not all_visible)" >> after.txt
  echo "heap fetches for a hundred rows:" >> after.txt
  psql -w -X -d learner -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from am2_t where id between 1 and 100" | grep "Heap Fetches" >> after.txt
  psql -w -X -q -d learner -c "delete from am2_t where id % 5 = 0"
  echo "the three counts after deleting a fifth of the rows:" > deleted.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) as blocks, count(*) filter (where all_visible) as visible, count(*) filter (where pd_all_visible) as page_bit_set from pg_visibility('am2_t')" >> deleted.txt
  echo "the summary against the planner's copy:" >> deleted.txt
  psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am2_t')), (select relallvisible from pg_class where relname = 'am2_t')" >> deleted.txt
  echo "heap fetches now:" >> deleted.txt
  psql -w -X -d learner -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from am2_t where id between 1 and 100" | grep "Heap Fetches" >> deleted.txt
  echo "and nothing is wrong:" >> deleted.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_check_visible('am2_t')), (select count(*) from pg_check_frozen('am2_t')), (select count(*) from verify_heapam('am2_t')), (select bt_index_check('am2_t_pkey', true) is null)" >> deleted.txt
  psql -w -X -q -d learner -c "vacuum am2_t"
  echo "the summary and the planner's copy after a plain vacuum:" > restored.txt
  psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am2_t')), (select relallvisible from pg_class where relname = 'am2_t')" >> restored.txt
  echo "heap fetches again:" >> restored.txt
  psql -w -X -d learner -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from am2_t where id between 1 and 100" | grep "Heap Fetches" >> restored.txt
  psql -w -X -q -d learner -c "vacuum freeze am2_t"
  echo "the summary after a freeze:" >> restored.txt
  psql -w -X -d learner -tA -F '|' -c "select * from pg_visibility_map_summary('am2_t')" >> restored.txt
  echo "what the truncation returned:" >> restored.txt
  psql -w -X -d learner -tAc "select pg_truncate_visibility_map('am2_t') is null as returned_a_value" >> restored.txt
  echo "the summary and the map file after it:" >> restored.txt
  psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am2_t')), (select all_frozen from pg_visibility_map_summary('am2_t')), pg_relation_size('am2_t', 'vm')" >> restored.txt
  echo "page header bits against map bits:" >> restored.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) filter (where pd_all_visible) as page_bit_set, count(*) filter (where all_visible) as map_bit_set from pg_visibility('am2_t')" >> restored.txt
  echo "heap fetches with no map:" >> restored.txt
  psql -w -X -d learner -c "explain (analyze, costs off, timing off, summary off, buffers off) select count(*) from am2_t where id between 1 and 100" | grep "Heap Fetches" >> restored.txt
  psql -w -X -q -d learner -c "vacuum am2_t"
  echo "the two counts and the map file after one more vacuum:" >> restored.txt
  psql -w -X -d learner -tA -F '|' -c "select (select all_visible from pg_visibility_map_summary('am2_t')), (select all_frozen from pg_visibility_map_summary('am2_t')), pg_relation_size('am2_t', 'vm')" >> restored.txt
  psql -w -X -q -d learner -c "drop table am2_t"
  echo "relations of my own left in public:" >> restored.txt
  psql -w -X -d learner -tAc "select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'am2%'" >> restored.txt
checks:
  - name: "a table with no map"
    run: cd /home/learner/lab/amcheck-2 && test -s before.txt && cat before.txt
    expect: |
      the summary and the map file before any vacuum:
      0|0|0
      pages, page header bits and map bits:
      11|0|0
      what the catalogue says about the table:
      0|-1|0
  - name: "what a vacuum set"
    run: cd /home/learner/lab/amcheck-2 && test -s after.txt && cat after.txt
    expect: |
      the summary and the map file after a vacuum analyze:
      11|0|8192
      the four counts page by page:
      11|11|0|11
      the summary against the planner's copy:
      11|11
      both check functions and the contradiction count:
      0|0|0
      heap fetches for a hundred rows:
               Heap Fetches: 0
  - name: "what a delete cleared"
    run: cd /home/learner/lab/amcheck-2 && test -s deleted.txt && cat deleted.txt
    expect: |
      the three counts after deleting a fifth of the rows:
      11|0|0
      the summary against the planner's copy:
      0|11
      heap fetches now:
               Heap Fetches: 100
      and nothing is wrong:
      0|0|0|f
  - name: "a freeze and a truncation"
    run: cd /home/learner/lab/amcheck-2 && test -s restored.txt && cat restored.txt
    expect: |
      the summary and the planner's copy after a plain vacuum:
      11|11
      heap fetches again:
               Heap Fetches: 0
      the summary after a freeze:
      11|11
      what the truncation returned:
      f
      the summary and the map file after it:
      0|0|0
      page header bits against map bits:
      11|0
      heap fetches with no map:
               Heap Fetches: 80
      the two counts and the map file after one more vacuum:
      11|11|8192
      relations of my own left in public:
      0
```

```task
id: p-am-program
title: "The program and the same question elsewhere"
folder: /home/learner/lab/amcheck-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/amcheck-3
  cd /home/learner/lab/amcheck-3
  rm -f program.txt mysql.txt sqlite.txt clean.txt am3.db
  psql -w -X -q -d learner -c "drop table if exists am3_t" > /dev/null 2>&1
  for E in amcheck pg_visibility; do psql -w -X -q -d learner -c "create extension if not exists $E" > /dev/null 2>&1; done
  psql -w -X -q -d learner -c "create table am3_t (id int primary key, tag text not null, doc jsonb not null)" -c "insert into am3_t select i, 'tag' || (i % 50), jsonb_build_object('n', i) from generate_series(1, 2000) i" -c "create index am3_t_tag on am3_t (tag)" -c "create index am3_t_gin on am3_t using gin (doc)" -c "vacuum analyze am3_t" > /dev/null 2>&1
  mysql learner -e "drop table if exists am3_m" > /dev/null 2>&1
  mysql learner -e "create table am3_m (id int primary key, tag varchar(20) not null, key (tag))" > /dev/null 2>&1
  mysql learner -e "set session cte_max_recursion_depth = 5000; insert into am3_m select seq, concat('tag', seq % 50) from (with recursive s(seq) as (select 1 union all select seq + 1 from s where seq < 2000) select seq from s) t" > /dev/null 2>&1
goal: |
  Drive the same checks from the command line, then ask the two other engines the same question, writing four files in /home/learner/lab/amcheck-3. The table am3_t of two thousand rows with a primary key, a btree index on tag and a GIN index on doc, and the MySQL table am3_m of two thousand rows, are already there. Use a SQLite file named am3.db in the same folder. Clear out anything left from an earlier run first, and leave nothing behind in any of the three engines.

  1. `program.txt` -- the version of the amcheck front end, its exit status for the table, its exit status with heapallindexed and the parent check turned on, the six verbose lines naming what one table name made it check with the toast index number replaced, and then its message and exit status for a table that does not exist and for the GIN index.
  2. `mysql.txt` -- the four forms of the check statement on the table, the checksum of the table, the check of a view over it, and the value of the variable that decides whether tablespace paths are validated at startup.
  3. `sqlite.txt` -- five hundred rows in the file, the full and the quick check, the index with its column, then a child table holding one row that references a row which does not exist with the foreign key check that finds it, what the integrity check says about the same file, and the foreign key check and row count after the bad row is deleted.
  4. `clean.txt` -- the extension count beside the number of relations of your own left in public, the tables left in the other engine, and whether the SQLite file is still there, once everything is cleared up.
hints:
  - 'pg_amcheck takes a database with -d and a table pattern with -t, and reports success by saying nothing'
  - 'A per run number in the toast index name has to be replaced before the output can be compared'
  - 'check table takes quick, extended and for upgrade as alternatives to the plain form'
  - 'pragma foreign_key_check gives a row per violation, and pragma foreign_keys off is what let one in'
solution: |
  cd /home/learner/lab/amcheck-3
  rm -f program.txt mysql.txt sqlite.txt clean.txt am3.db
  echo "the program version:" > program.txt
  pg_amcheck --version >> program.txt
  echo "the exit status for the table:" >> program.txt
  pg_amcheck -d learner -t am3_t; echo "exit status $?" >> program.txt
  echo "with the two expensive options:" >> program.txt
  pg_amcheck -d learner -t am3_t --heapallindexed --parent-check; echo "exit status $?" >> program.txt
  echo "what one table name made it check:" >> program.txt
  pg_amcheck -d learner -t am3_t --verbose 2>&1 | sed -E 's/pg_toast_[0-9]+/pg_toast_<the table oid>/' | head -6 >> program.txt
  echo "a table that is not there:" >> program.txt
  pg_amcheck -d learner -t nosuch_table >> program.txt 2>&1; echo "exit status $?" >> program.txt
  echo "an index it will not check:" >> program.txt
  pg_amcheck -d learner -t am3_t -i am3_t_gin >> program.txt 2>&1; echo "exit status $?" >> program.txt
  echo "the four forms of the check:" > mysql.txt
  mysql learner -e "check table am3_m" >> mysql.txt
  mysql learner -e "check table am3_m quick" >> mysql.txt
  mysql learner -e "check table am3_m extended" >> mysql.txt
  mysql learner -e "check table am3_m for upgrade" >> mysql.txt
  echo "the checksum:" >> mysql.txt
  mysql learner -e "checksum table am3_m" >> mysql.txt
  echo "a view:" >> mysql.txt
  mysql learner -e "create or replace view am3_mv as select id from am3_m"
  mysql learner -e "check table am3_mv" >> mysql.txt
  mysql learner -e "drop view am3_mv"
  echo "the tablespace path variable:" >> mysql.txt
  mysql learner -e "show variables like 'innodb_validate_tablespace_paths'" >> mysql.txt
  echo "the rows in the file:" > sqlite.txt
  sqlite3 am3.db "create table t (id integer primary key, name text not null); create index t_name on t (name); insert into t select value, 'row' || value from generate_series(1, 500); select count(*) from t" >> sqlite.txt
  echo "the two checks:" >> sqlite.txt
  sqlite3 am3.db "pragma integrity_check" >> sqlite.txt
  sqlite3 am3.db "pragma quick_check" >> sqlite.txt
  echo "the index and its column:" >> sqlite.txt
  sqlite3 am3.db "pragma index_list(t)" >> sqlite.txt
  sqlite3 am3.db "pragma index_info(t_name)" >> sqlite.txt
  echo "a reference to a row that is not there:" >> sqlite.txt
  sqlite3 am3.db "create table child (id integer primary key, parent int references t(id)); pragma foreign_keys = off; insert into child values (1, 9999); select count(*) from child" >> sqlite.txt
  sqlite3 am3.db "pragma foreign_key_check" >> sqlite.txt
  echo "what the integrity check says about it:" >> sqlite.txt
  sqlite3 am3.db "pragma integrity_check" >> sqlite.txt
  echo "after deleting the row:" >> sqlite.txt
  sqlite3 am3.db "delete from child; pragma foreign_key_check; select count(*) from child" >> sqlite.txt
  psql -w -X -q -d learner -c "drop table am3_t"
  psql -w -X -q -d learner -c "drop extension amcheck" -c "drop extension pg_visibility"
  mysql learner -e "drop table am3_m"
  rm -f am3.db
  echo "extensions and relations of my own left:" > clean.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension), (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'am3%')" >> clean.txt
  echo "tables left in the other engine:" >> clean.txt
  mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'am3%'" >> clean.txt
  echo "and the file:" >> clean.txt
  test -f am3.db && echo present >> clean.txt || echo gone >> clean.txt
checks:
  - name: "the program"
    run: cd /home/learner/lab/amcheck-3 && test -s program.txt && cat program.txt
    expect: |
      the program version:
      pg_amcheck (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
      the exit status for the table:
      exit status 0
      with the two expensive options:
      exit status 0
      what one table name made it check:
      pg_amcheck: including database "learner"
      pg_amcheck: in database "learner": using amcheck version "1.5" in schema "public"
      pg_amcheck: checking heap table "learner.public.am3_t"
      pg_amcheck: checking btree index "learner.public.am3_t_pkey"
      pg_amcheck: checking btree index "learner.public.am3_t_tag"
      pg_amcheck: checking btree index "learner.pg_toast.pg_toast_<the table oid>_index"
      a table that is not there:
      pg_amcheck: error: no heap tables to check matching "nosuch_table"
      exit status 1
      an index it will not check:
      pg_amcheck: error: no btree indexes to check matching "am3_t_gin"
      exit status 1
  - name: "the same question in MySQL"
    run: cd /home/learner/lab/amcheck-3 && test -s mysql.txt && cat mysql.txt
    expect: |
      the four forms of the check:
      Table	Op	Msg_type	Msg_text
      learner.am3_m	check	status	OK
      Table	Op	Msg_type	Msg_text
      learner.am3_m	check	status	OK
      Table	Op	Msg_type	Msg_text
      learner.am3_m	check	status	OK
      Table	Op	Msg_type	Msg_text
      learner.am3_m	check	status	OK
      the checksum:
      Table	Checksum
      learner.am3_m	4119821626
      a view:
      Table	Op	Msg_type	Msg_text
      learner.am3_mv	check	status	OK
      the tablespace path variable:
      Variable_name	Value
      innodb_validate_tablespace_paths	ON
  - name: "the same question in SQLite"
    run: cd /home/learner/lab/amcheck-3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      the rows in the file:
      500
      the two checks:
      ok
      ok
      the index and its column:
      0|t_name|0|c|0
      0|1|name
      a reference to a row that is not there:
      1
      child|1|t|0
      what the integrity check says about it:
      ok
      after deleting the row:
      0
  - name: "nothing left behind"
    run: cd /home/learner/lab/amcheck-3 && test -s clean.txt && cat clean.txt
    expect: |
      extensions and relations of my own left:
      1|0
      tables left in the other engine:
      tables_left
      0
      and the file:
      gone
```
