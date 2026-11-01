---
id: the-inspection-modules
title: "Looking inside"
summary: "Four supplied modules that read a page, a tuple, an index, the free space map and the buffer cache, and what each of them answers that no ordinary query can."
minutes: 48
objectives:
  - "Install pageinspect, pgstattuple, pg_freespacemap and pg_buffercache and say who is allowed to run each"
  - "Read a heap page's header, line pointer array and tuples, and follow an update from one version to the next"
  - "Measure dead space and index density with pgstattuple and pgstatindex, and say what a vacuum and a reindex each reclaimed"
  - "Read the free space map and the buffer cache and tell what is cached, what is dirty, and what a checkpoint changed"
---

The module on [[mvcc-and-vacuum]] described how a row is stored and what a vacuum does to it. The module on [[indexes]] described what a B-tree looks like. Both of those lessons asked you to take the description on trust, because nothing in SQL will show you a page.

This lesson is the four supplied modules that will. They are the group whose comments say examine or inspect or statistics, and between them they answer four questions nothing else can: what is actually in this page, how much of this table is dead space, which pages have room, and what is in memory right now. None of them is installed by default and none of them is trusted, so each needs a superuser, and that is correct for what they do, since reading a raw page means reading data no privilege check was consulted about.

The lab is the course database with two tables built and dropped on the way through, beside the course MySQL and a SQLite file. Two of the readings here are the first time in this course that a number printed by the server can be checked against a number you worked out from the page layout, which is the point of the exercise: after this lesson the storage chapter is something you can measure rather than something you were told.

## The four modules

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select a.name, a.default_version, v.trusted, a.installed_version is not null as installed, left(a.comment, 42) from pg_available_extensions a join pg_available_extension_versions v using (name) where v.version = a.default_version and a.name in ('pageinspect','pg_buffercache','pgstattuple','pg_freespacemap') order by a.name"
pageinspect|1.13|f|f|inspect the contents of database pages at 
pg_buffercache|1.6|f|f|examine the shared buffer cache
pg_freespacemap|1.3|f|f|examine the free space map (FSM)
pgstattuple|1.5|f|f|show tuple-level statistics
```

Four rows, four versions, none trusted and none installed. The comments are the ones the previous lesson read off the shelf, and the module on [[extensions]] is where the install statement itself was taken apart. All four need a superuser because all four are a way to read bytes the privilege system knows nothing about: a page holds every version of every row on it including ones your snapshot cannot see and ones a transaction is in the middle of writing.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_extension"
1
```

One extension before, which is the `plpgsql` every database starts with.

```console runnable
$ psql -w -X -q -d learner -c "create extension pageinspect" -c "create extension pg_buffercache" -c "create extension pgstattuple" -c "create extension pg_freespacemap"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select extname, extversion from pg_extension order by extname"
pageinspect|1.13
pg_buffercache|1.6
pg_freespacemap|1.3
pgstattuple|1.5
plpgsql|1.0
```

Four statements, four rows, and the versions are the default versions the control files named.

## What four statements added

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname in ('pageinspect','pg_buffercache','pgstattuple','pg_freespacemap') group by 1 order by 1"
pageinspect|31
pg_buffercache|7
pg_freespacemap|2
pgstattuple|9
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, c.relname, c.relkind from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_class c on c.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_class'::regclass order by 1, 2"
pg_buffercache|pg_buffercache|v
pg_buffercache|pg_buffercache_numa|v
```

Forty nine functions and two views. Nearly two thirds of the functions belong to `pageinspect`, which is the module with the widest surface because there is a page format per access method and a function per page format.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select proname from pg_proc where probin like '%pageinspect%' order by proname" | tr '\n' ' '; echo
brin_metapage_info brin_page_items brin_page_type brin_revmap_data bt_metap bt_multi_page_stats bt_page_items bt_page_items bt_page_stats fsm_page_contents get_raw_page get_raw_page gin_leafpage_items gin_metapage_info gin_page_opaque_info gist_page_items gist_page_items_bytea gist_page_opaque_info hash_bitmap_info hash_metapage_info hash_page_items hash_page_stats hash_page_type heap_page_items heap_tuple_infomask_flags page_checksum page_header tuple_data_split tuple_data_split 
```

Read the names and the shape of the module appears. There is a `get_raw_page` which reads one block off disk as a `bytea`, and then everything else takes that `bytea` and interprets it: `page_header` for the part every page has, `heap_page_items` for a table page, `bt_page_items` and `bt_metap` and `bt_page_stats` for a B-tree, and the same three shapes again for GIN, GiST, hash and BRIN. Two names appear twice because they have two signatures, which is the usual way a module adds an argument without breaking the old calls.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select proname from pg_proc where probin like '%pg_buffercache%' or probin like '%pgstattuple%' or probin like '%pg_freespacemap%' order by proname" | tr '\n' ' '; echo
pg_buffercache_evict pg_buffercache_evict_all pg_buffercache_evict_relation pg_buffercache_numa_pages pg_buffercache_pages pg_buffercache_summary pg_buffercache_usage_counts pg_freespace pg_relpages pg_relpages pgstatginindex pgstathashindex pgstatindex pgstatindex pgstattuple pgstattuple pgstattuple_approx 
```

The other three modules are small. `pg_freespacemap` is one function and a page reader. `pgstattuple` is five functions with an overload each, one per access method plus the approximate version and a page counter. `pg_buffercache` is seven, of which three are new in this major version and evict a buffer on purpose, which is a testing tool rather than a maintenance one.

## Who is allowed to run them

Three of these four modules restrict themselves and one does not, and the difference is worth a minute because it is the only place in this module where the answer is not in the documentation.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) as functions, count(*) filter (where has_function_privilege('public', p.oid, 'execute')) as public_may_run, count(*) filter (where has_function_privilege('pg_stat_scan_tables', p.oid, 'execute')) as that_role_may_run from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass group by 1 order by 1"
pageinspect|31|31|31
pg_buffercache|7|3|3
pg_freespacemap|2|0|2
pgstattuple|9|0|9
plpgsql|3|3|3
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) filter (where p.proacl is null) as no_acl_row, count(*) filter (where p.proacl is not null) as has_acl_row from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname <> 'plpgsql' group by 1 order by 1"
pageinspect|31|0
pg_buffercache|3|4
pg_freespacemap|0|2
pgstattuple|0|9
```

Read the two together. `pgstattuple` and `pg_freespacemap` have an access control list on every function, nothing is executable by the public, and everything is executable by a predefined role named `pg_stat_scan_tables`. That is the recommended arrangement: the install script revokes from the public and grants to a role whose whole purpose is to be granted to monitoring accounts, so an operator can be given these functions without being given a superuser.

`pageinspect` has no access control list on any of its thirty one functions, which means the default applies and the default is executable by the public. That is not a hole, and the reason is the second half of the answer: every one of those functions begins with a check in its C code that the caller is a superuser, and the error it raises says so. The restriction is real and it is in the code rather than in the catalogue, which matters because the catalogue is where everybody looks. A module can enforce a rule either way and this module uses the way that cannot be granted away.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select p.proname, has_function_privilege('public', p.oid, 'execute') as public_may_run from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname = 'pg_buffercache' order by 1"
pg_buffercache_evict|t
pg_buffercache_evict_all|t
pg_buffercache_evict_relation|t
pg_buffercache_numa_pages|f
pg_buffercache_pages|f
pg_buffercache_summary|f
pg_buffercache_usage_counts|f
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select relname, array_to_string(relacl, ' ') from pg_class where relname like 'pg_buffercache%' and relkind = 'v' order by relname"
pg_buffercache|learner=arwdDxtm/learner pg_monitor=r/learner
pg_buffercache_numa|learner=arwdDxtm/learner pg_monitor=r/learner
```

`pg_buffercache` splits the difference. The three evicting functions carry the default privileges and check for a superuser in their code, the same as `pageinspect`. The four reading functions are revoked, and the two views over them are granted to `pg_monitor`, which is the predefined role for exactly this.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select rolname, rolsuper, rolcanlogin from pg_roles where rolname in ('pg_monitor','pg_stat_scan_tables','pg_read_all_stats') order by rolname"
pg_monitor|f|f
pg_read_all_stats|f|f
pg_stat_scan_tables|f|f
```

Three predefined roles, none of them a superuser and none of them able to log in, which is what a role meant only to be granted to other roles looks like. The module on [[roles-and-security]] is where they were introduced; this is the first module in the course whose install script uses one.

## A table to look at

Everything from here needs something on disk with a known shape.

```console runnable
$ psql -w -X -d learner -q -c "create table ip_t (id int primary key, pad char(60) not null)"
```

```console runnable
$ psql -w -X -d learner -q -c "insert into ip_t select i, 'row' || i from generate_series(1, 3000) i"
```

A fixed width padding column is deliberate: a `char(60)` is padded to sixty characters whatever you put in it, so every row in this table is the same number of bytes and the arithmetic later comes out even.

```console runnable
$ psql -w -X -d learner -q -c "vacuum analyze ip_t"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select relpages, reltuples::int, relallvisible, relkind from pg_class where relname = 'ip_t'"
38|3000|38|r
```

Thirty eight pages, three thousand rows, and all thirty eight pages marked all visible because the vacuum has just run. A lesson later in this module is about that last column and the module that stores it.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select pg_relation_size('ip_t'), pg_relation_size('ip_t_pkey'), pg_total_relation_size('ip_t')"
311296|90112|434176
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select pg_relation_size('ip_t', 'main') / 8192 as main, pg_relation_size('ip_t', 'fsm') / 8192 as fsm, pg_relation_size('ip_t', 'vm') / 8192 as vm"
38|3|1
```

Three hundred and eleven thousand two hundred and ninety six bytes of table, ninety thousand one hundred and twelve of index, four hundred and thirty four thousand one hundred and seventy six in total, which is the two of them plus the two small files on the end. Divided by the page size those are thirty eight pages of table, three of free space map and one of visibility map. Every relation can have those three forks and the first one is the only one holding rows.

## A page

```console runnable
$ psql -w -X -d learner -tAc "select length(get_raw_page('ip_t', 0))"
8192
```

Eight thousand one hundred and ninety two bytes, which is the block size this server was compiled with. That function is where every other `pageinspect` call starts: it reads one block and hands it over as bytes, and nothing it returns is interpreted yet.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lower, upper, special, pagesize, version, prune_xid from page_header(get_raw_page('ip_t', 0))"
348|416|8192|8192|4|0
```

Six fields of the twenty four byte header that every kind of page has. `pagesize` and `version` are a sanity check, since a page from a different build would not have those values. `special` is where the access method specific part begins, and for a heap page there is none, so it points at the end. `prune_xid` is a hint about whether a prune would be worth doing. The two that matter are `lower` and `upper`, and they are the page's shape: everything below `lower` is the line pointer array growing forwards from the header, everything at and above `upper` is tuple data growing backwards from the end, and the gap between them is the free space.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select upper - lower as free_in_the_middle, (lower - 24) / 4 as line_pointers from page_header(get_raw_page('ip_t', 0))"
68|81
```

Sixty eight bytes of free space in the middle, and eighty one line pointers, which comes out of the arithmetic rather than out of a count: the header is twenty four bytes, each line pointer is four, so the number of them is the distance from the end of the header to `lower` divided by four.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from heap_page_items(get_raw_page('ip_t', 0))"
81
```

Eighty one, agreeing with the arithmetic. That is the first measurement in this course that can be checked two ways.

## The line pointer array and the tuples

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_hoff, t_ctid from heap_page_items(get_raw_page('ip_t', 0)) order by lp limit 3"
1|8096|89|1|24|(0,1)
2|8000|89|1|24|(0,2)
3|7904|89|1|24|(0,3)
```

Six columns per item. `lp` is the index into the line pointer array, which is the second half of a tuple identifier, so the row whose `ctid` is `(0,1)` is this one. `lp_off` is where in the page the tuple starts and `lp_len` is how long it is. `lp_flags` of one means the pointer is in use and points at a real tuple. `t_hoff` is the length of the tuple header before the user data begins, twenty four here because there is no null bitmap. And `t_ctid` on a live tuple points at itself.

The offsets go down as the line pointers go up, which is the two ends of the page meeting in the middle: the first tuple inserted is at the highest address.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(distinct lp_len), count(distinct t_hoff), count(distinct t_xmin::text), count(distinct t_xmax::text) from heap_page_items(get_raw_page('ip_t', 0))"
1|1|1|1
```

Four counts and all four are one. Every tuple on this page is the same length because the padding column is fixed width, every header is the same size, every row was inserted by the same transaction, and no row has been deleted. The transaction identifiers themselves are not printed here because they are different every time this runs, which is the first rule of reading pages: the layout is stable and the identifiers in it are not.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from heap_page_items(get_raw_page('ip_t', (pg_relation_size('ip_t') / 8192 - 1)::int))"
3
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select upper - lower as free_in_the_middle from page_header(get_raw_page('ip_t', (pg_relation_size('ip_t') / 8192 - 1)::int))"
7868
```

The last page holds three rows and has seven thousand eight hundred and sixty eight bytes free, because three thousand divided by eighty one leaves three over. A table is not a neat grid and the last page of one is always the odd one.

## A tuple you can read

Eighty nine bytes of fixed width padding is not very educational. Three short rows are.

```console runnable
$ psql -w -X -d learner -q -c "create table ip_small (id int, name text)"
```

```console runnable
$ psql -w -X -d learner -q -c "insert into ip_small values (1, 'alpha'), (2, 'bravo'), (3, 'charlie')"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_hoff, t_ctid from heap_page_items(get_raw_page('ip_small', 0)) order by lp"
1|8152|34|1|24|(0,1)
2|8112|34|1|24|(0,2)
3|8072|36|1|24|(0,3)
```

Thirty four, thirty four and thirty six bytes. The third is two bytes longer because its name is two characters longer, which is what a variable width column does to a row.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, t_data from heap_page_items(get_raw_page('ip_small', 0)) order by lp"
1|\x010000000d616c706861
2|\x020000000d627261766f
3|\x0300000011636861726c6965
```

That is the user data of each tuple as bytes, and it can be read by hand. The first four bytes are the integer in little endian order, so `01000000` is one. The next byte is `0d`, which is thirteen, and a short variable length value in Postgres carries its total length in one byte shifted left by one, so thirteen means six bytes of which one is the header and five are the string. Then come the five bytes of alpha. The third row has `11`, which is seventeen, so eight bytes of which seven are charlie.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, tuple_data_split('ip_small'::regclass, t_data, t_infomask, t_infomask2, t_bits) from heap_page_items(get_raw_page('ip_small', 0)) order by lp"
1|{"\\x01000000","\\x0d616c706861"}
2|{"\\x02000000","\\x0d627261766f"}
3|{"\\x03000000","\\x11636861726c6965"}
```

The module will do that split for you, given the table so it knows the column types and the two info masks and the null bitmap so it knows which columns are present. It returns one array element per column, still as bytes, which is as far as a page inspector can go without knowing how to print every type in the database.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from ip_small"
3
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, array_to_string(f.raw_flags, ' '), array_to_string(f.combined_flags, ' ') from heap_page_items(get_raw_page('ip_small', 0)) h, heap_tuple_infomask_flags(h.t_infomask, h.t_infomask2) f where h.lp = 1"
1|HEAP_HASVARWIDTH HEAP_XMIN_COMMITTED HEAP_XMAX_INVALID|
```

The info mask is sixteen flag bits and this function names the ones that are set. `HEAP_HASVARWIDTH` says the row has a variable width column in it, which is how the deforming code knows it cannot just add up fixed offsets. The other two are hint bits: the first says the inserting transaction is known to have committed and the second says there is no valid deleting transaction. Those two are the cached answer to a visibility question, written into the tuple by the first reader that bothered to look it up, which is why the count in the previous block was run before this one.

## What an update does

```console runnable
$ psql -w -X -d learner -q -c "update ip_small set name = 'delta' where id = 1"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from ip_small"
3
```

Three rows still, from the user's point of view.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_ctid from heap_page_items(get_raw_page('ip_small', 0)) order by lp"
1|8152|34|1|(0,4)
2|8112|34|1|(0,2)
3|8072|36|1|(0,3)
4|8032|34|1|(0,4)
```

Four line pointers. The old version is still in line pointer one, the new one is in four, and the old version's `t_ctid` now points at `(0,4)` instead of at itself. That is the forward pointer that makes an update chain: a reader that lands on the old version and finds it deleted follows the pointer to the next one.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, ('HEAP_HOT_UPDATED' = any(f.raw_flags)) as hot_updated, ('HEAP_ONLY_TUPLE' = any(f.raw_flags)) as heap_only, ('HEAP_XMAX_INVALID' = any(f.raw_flags)) as xmax_invalid from heap_page_items(get_raw_page('ip_small', 0)) h, heap_tuple_infomask_flags(h.t_infomask, h.t_infomask2) f order by h.lp"
1|t|f|f
2|f|f|t
3|f|f|t
4|f|t|t
```

Three flag readings for four line pointers. The old version is marked `HEAP_HOT_UPDATED` and the new one is marked `HEAP_ONLY_TUPLE`, which together are the whole definition of a heap only tuple update: the new version went on the same page as the old one and no index entry was created for it, because any index pointing at the old line pointer will find the new version by following the chain. The third column is the hint bit from the previous section, and it is false on the old version alone, because that is the one tuple on the page that really does have a deleting transaction. Line pointers two and three are untouched rows and line pointer four is the new version, which has both an invalid deleting transaction and the heap only flag.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pgstattuple('ip_small')"
8192|3|104|1.27|1|34|0.42|7992|97.56
```

The nine columns of `pgstattuple` on a one page table: the table is eight thousand one hundred and ninety two bytes, three tuples are live and take a hundred and four bytes between them which is one point two seven per cent of the file, one tuple is dead and takes thirty four bytes which is nought point four two per cent, and seven thousand nine hundred and ninety two bytes or ninety seven point five six per cent are free. The dead one is the version the update replaced and it is exactly what a vacuum is for.

## What a vacuum does to a page

```console runnable
$ psql -w -X -d learner -q -c "vacuum ip_small"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_ctid from heap_page_items(get_raw_page('ip_small', 0)) order by lp"
1|4|0|2|
2|8152|34|1|(0,2)
3|8112|36|1|(0,3)
4|8072|34|1|(0,4)
```

Three changes in four rows. Line pointer one now has `lp_flags` of two and `lp_len` of zero and an `lp_off` of four, which is a redirect: the pointer is still there because an index might point at it, it no longer points at a tuple, and its offset field has been reused to hold the line pointer number it redirects to. Line pointers two, three and four have all moved to higher addresses, because the vacuum compacted the page by sliding the surviving tuples up against the end and the forty bytes the dead one occupied are now part of the gap in the middle.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select tuple_count, dead_tuple_count, free_space from pgstattuple('ip_small')"
3|0|8032
```

Three live, none dead, and eight thousand and thirty two bytes free, which is forty more than before.

## An update that cannot stay on the page

The heap only tuple above worked because there was room on the page. The bigger table shows what happens when there is not.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from heap_page_items(get_raw_page('ip_t', 0))"
81
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select upper - lower as free_in_the_middle from page_header(get_raw_page('ip_t', 0))"
68
```

Eighty one items and sixty eight bytes free, and a row of this table is eighty nine bytes. There is no room, so the next update to a row on this page has nowhere to put the new version.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select tuple_count, dead_tuple_count from pgstattuple('ip_t')"
3000|0
```

```console runnable
$ psql -w -X -d learner -tAc "select tuple_count from pgstattuple('ip_t_pkey')"
3000
```

Three thousand live rows and none dead, and three thousand entries in the index.

```console runnable
$ psql -w -X -d learner -q -c "update ip_t set pad = 'changed' where id = 1"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from heap_page_items(get_raw_page('ip_t', 0))"
81
```

Still eighty one items, so the new version is not on this page.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_flags, t_ctid from heap_page_items(get_raw_page('ip_t', 0)) where lp in (1, 2) order by lp"
1|8096|1|(37,4)
2|8000|1|(0,2)
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, ('HEAP_HOT_UPDATED' = any(f.raw_flags)) as hot_updated, ('HEAP_ONLY_TUPLE' = any(f.raw_flags)) as heap_only from heap_page_items(get_raw_page('ip_t', 0)) h, heap_tuple_infomask_flags(h.t_infomask, h.t_infomask2) f where h.lp = 1"
1|f|f
```

The old version's forward pointer says `(37,4)`, which is page thirty seven, and neither flag is set. This was not a heap only tuple update, because the new version is on another page and nothing on page zero can chain to it. So the index had to be told.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, lp_len, lp_flags, t_ctid from heap_page_items(get_raw_page('ip_t', 37)) where lp in (3, 4) order by lp"
3|89|1|(37,3)
4|89|1|(37,4)
```

There it is, at the fourth line pointer of page thirty seven, eighty nine bytes like every other row, pointing at itself because it is the newest version.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select tuple_count, dead_tuple_count from pgstattuple('ip_t')"
3000|1
```

```console runnable
$ psql -w -X -d learner -tAc "select tuple_count from pgstattuple('ip_t_pkey')"
3001
```

The heap has three thousand live rows and one dead one, and the index now has three thousand and one entries. Nothing about the key changed: the row's `id` is still one. The index grew because the row moved, and that is the cost a full page imposes on every update to it, which is the entire argument for the fill factor setting the module on [[indexes]] described.

```console runnable
$ psql -w -X -d learner -q -c "vacuum ip_t"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_flags, t_ctid from heap_page_items(get_raw_page('ip_t', 0)) where lp in (1, 2) order by lp"
1|0|0|
2|8096|1|(0,2)
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select tuple_count, dead_tuple_count from pgstattuple('ip_t')"
3000|0
```

```console runnable
$ psql -w -X -d learner -tAc "select tuple_count from pgstattuple('ip_t_pkey')"
3000
```

After the vacuum the old line pointer is unused rather than redirected, because this time there was no chain to preserve, and line pointer two has slid up the page. The dead row is gone from the heap and the extra entry is gone from the index.

## Dead space in a real table

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pgstattuple('ip_t')"
311296|3000|267000|85.77|0|0|0|10380|3.33
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select * from pgstattuple('ip_t_pkey')"
90112|3000|48000|53.27|0|0|0|13208|14.66
```

The same nine columns for the table and for its index. Eighty five point seven seven per cent of the table file is live tuple data and three point three three per cent is free, with the rest being the page headers and line pointers and the alignment padding, which is the overhead you pay for a page format. The index is fifty three point two seven per cent data and fourteen point six six per cent free, with no dead tuples at all, which is a freshly built B-tree at its default fill factor of ninety.

```console runnable
$ psql -w -X -d learner -q -c "delete from ip_t where id % 3 = 0"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select table_len, tuple_count, tuple_percent, dead_tuple_count, dead_tuple_percent, free_percent from pgstattuple('ip_t')"
311296|2000|57.18|1000|28.59|3.33
```

A third of the rows deleted and nothing else done. Two thousand live, a thousand dead, the dead ones taking twenty eight point five nine per cent of the file, and the free space unchanged at three point three three per cent because a delete frees nothing. That line is the one worth remembering about dead space: a deleted row occupies exactly as much of the file as it did before, and `pgstattuple` is how you find out how much of a table is in that state.

```console runnable
$ psql -w -X -d learner -q -c "vacuum ip_t"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select table_len, tuple_count, tuple_percent, dead_tuple_count, dead_tuple_percent, free_space, free_percent from pgstattuple('ip_t')"
311296|2000|57.18|0|0|106528|34.22
```

The table is the same length, the dead count is zero, and the free space has gone from ten thousand three hundred and eighty bytes to a hundred and six thousand five hundred and twenty eight, a third of the file. That is what a plain vacuum does: it makes the space reusable by this table and does not give it back to the operating system. The length did not change because the dead rows were spread over every page and a vacuum can only truncate pages that are empty at the end of the file.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select table_len, scanned_percent, approx_tuple_count, approx_free_percent, dead_tuple_count from pgstattuple_approx('ip_t')"
311296|0|2000|34.118009868421055|0
```

The approximate version answers the same question without reading every page. Its `scanned_percent` of zero says it read no pages at all, because the visibility map told it every page was all visible and it could take the count from the statistics instead. Its free space estimate agrees with the exact one to two decimal places. On a table of thirty eight pages this is pointless and on one of thirty eight gigabytes it is the difference between a question you can ask on a busy server and one you cannot.

## A B-tree, measured

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select version, tree_level, index_size, root_block_no, internal_pages, leaf_pages, empty_pages, deleted_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('ip_t_pkey')"
4|1|90112|3|1|9|0|0|54.74|0
```

Ten numbers about the index. Version four is the on disk format. A tree level of one means the root is one level above the leaves, so a lookup reads two pages. The root is block three rather than block zero because block zero of a B-tree is the metapage. There are nine leaf pages and one internal page, no empty or deleted ones, and the average leaf density is fifty four point seven four per cent, which is the interesting number: the leaves are a little over half full.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select magic, version, root, level, fastroot, fastlevel from bt_metap('ip_t_pkey')"
340322|4|3|1|3|1
```

The metapage holds the magic number that identifies the file as a B-tree, the version, the root block and its level, and the fast root, which is where a search really starts and differs from the root only after enough deletions to leave a chain of one child pages at the top.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select blkno, type, live_items, dead_items, avg_item_size, page_size, free_size, btpo_level from bt_page_stats('ip_t_pkey', 1)"
1|l|245|0|16|8192|3248|0
```

One page's worth of statistics. Type `l` is a leaf. Two hundred and forty five live items, no dead ones, sixteen bytes each, and three thousand two hundred and forty eight bytes free, which is the forty five per cent the density number was talking about.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select itemoffset, ctid, itemlen, nulls, vars, data from bt_page_items('ip_t_pkey', 1) order by itemoffset limit 3"
1|(4,1)|16|f|f|6f 01 00 00 00 00 00 00
2|(37,4)|16|f|f|01 00 00 00 00 00 00 00
3|(0,2)|16|f|f|02 00 00 00 00 00 00 00
```

The items themselves. Each is a `ctid` pointing into the heap and a key, with the key printed as bytes in index column order. The first item on a leaf that is not the rightmost is the high key, which is an upper bound for the page rather than a pointer to a row, and its `ctid` is the next page rather than a heap location. Read the data column of the first row as a little endian integer and it is three hundred and sixty seven, so every key on this page is below that. The second item is the entry for the row we moved: key one, pointing at page thirty seven.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from bt_page_items('ip_t_pkey', 1)"
245
```

Two hundred and forty five items, agreeing with the page statistics, which is the same two way check the heap page gave.

## What a reindex bought

```console runnable
$ psql -w -X -d learner -q -c "reindex table ip_t"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select tree_level, index_size, leaf_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('ip_t_pkey')"
1|65536|6|81.98|0
```

The index went from ninety thousand one hundred and twelve bytes to sixty five thousand five hundred and thirty six, from nine leaf pages to six, and from fifty four point seven four per cent full to eighty one point nine eight. Nothing about the data changed. The thousand deleted rows had left their leaf pages half empty, and a vacuum removes the entries but does not merge the pages, so the only way to get the space back is to build the index again. That is the measurement to take before and after any reindex anybody proposes, and `pgstatindex` is the only thing that will give it to you.

## Which pages have room

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*), min(avail), max(avail) from pg_freespace('ip_t')"
38|2656|7840
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select blkno, avail from pg_freespace('ip_t') order by blkno limit 3"
0|2752
1|2656
2|2656
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) filter (where avail = 0) as full_pages, count(*) filter (where avail > 0) as pages_with_room from pg_freespace('ip_t')"
0|38
```

Thirty eight rows, one per page, each saying how many bytes that page has available, with the first three printed to show the shape of it. The smallest is two thousand six hundred and fifty six and the largest seven thousand eight hundred and forty, and not one of the thirty eight is full, because the vacuum freed a third of every page in the table. Every number is a multiple of thirty two, because the map stores each page's free space in a single byte.

This is the structure the server consults when it needs somewhere to put a new row, and reading it is how you find out whether an insert will extend the file or reuse a page. A table with a large file and plenty of free space in the map is not a table that needs a rewrite; it is a table that will stop growing.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from regexp_split_to_table(fsm_page_contents(get_raw_page('ip_t', 'fsm', 0)), E'\n') where length(trim(both from regexp_split_to_table)) > 0"
14
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select line from regexp_split_to_table(fsm_page_contents(get_raw_page('ip_t', 'fsm', 0)), E'\n') line limit 3"
0: 245
1: 245
3: 245
```

The map itself is a tree inside its own page, and this is the module printing it. Fourteen non empty lines for a thirty eight page table, with the first three shown, each a node number and a value where the value is the free space divided by thirty two. Two hundred and forty five times thirty two is seven thousand eight hundred and forty, which is the largest number the previous reading gave, so the upper nodes carry the maximum of their children and the search for a page with room starts at the top and walks down without reading any of them.

## What is in memory

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select current_setting('shared_buffers'), pg_size_bytes(current_setting('shared_buffers')) / 8192 as buffers"
128MB|16384
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_buffercache"
16384
```

A hundred and twenty eight megabytes of shared buffers is sixteen thousand three hundred and eighty four pages, and the view has exactly that many rows. It is one row per buffer whether the buffer holds anything or not, which is what makes it a view of memory rather than a view of the database.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) = (select count(*) from pg_buffercache) as same, count(*) filter (where relfilenode is null) > 0 as some_unused from pg_buffercache"
t|t
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from ip_t" > /dev/null
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select relforknumber, count(*) from pg_buffercache where relfilenode = pg_relation_filenode('ip_t') group by 1 order by 1"
0|38
1|3
2|1
```

Thirty eight buffers for the main fork, three for the free space map and one for the visibility map, which is every page of all three forks. A sequential scan of a table this size reads it into shared buffers normally; a scan of a table larger than a quarter of the cache would use a small ring of buffers instead and most of it would never be cached at all, which is the behaviour that keeps one big query from evicting everything.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_buffercache where relfilenode = pg_relation_filenode('ip_t') and relforknumber = 0) = (select relpages from pg_class where relname = 'ip_t') as every_page_cached"
t
```

The count and the page count agree, stated as a boolean so the reading does not depend on either number.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) from pg_buffercache where relfilenode = pg_relation_filenode('ip_t_pkey')"
8
```

The index is eight buffers, which is its six leaf pages plus the metapage and the root.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select isdirty, count(*) from pg_buffercache where relfilenode = pg_relation_filenode('ip_t') group by 1 order by 1"
t|42
```

Forty two buffers and every one of them dirty, because the vacuum and the reindex wrote to all of them and nothing has written them out yet. A dirty buffer is one whose contents differ from the file on disk, and the only things that clean it are the background writer, a checkpoint, or a backend that needs the buffer for something else.

```console runnable
$ psql -w -X -d learner -q -c "checkpoint"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select count(*) filter (where isdirty) as dirty_pages_of_our_table from pg_buffercache where relfilenode = pg_relation_filenode('ip_t')"
0
```

After a checkpoint, none. That is the one line in this lesson that shows a checkpoint doing its job, and the module on [[durability-and-recovery]] is where the rest of that story is.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select relname, count(*) from pg_buffercache b join pg_class c on c.relfilenode = b.relfilenode where c.relname in ('ip_t','ip_t_pkey','ip_small') group by 1 order by 1"
ip_small|5
ip_t|42
ip_t_pkey|8
```

Joining the view to the catalogue by file node is how the question gets asked in practice, because a buffer knows which file it came from and not which table that file belongs to. Forty two pages of the table, eight of the index, five of the small one. Be careful with that join on a busy server: the view takes a lock on the buffer manager for as long as it takes to copy sixteen thousand rows, so it is not something to put in a loop.

## The same question in MySQL

There is no extension to install here, because the equivalent views are built into the information schema and have been for years.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select count(*) as buffer_page_rows from information_schema.innodb_buffer_page" 2>&1 | tail -2
buffer_page_rows
4096
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select count(*) as pool_stat_rows from information_schema.innodb_buffer_pool_stats" 2>&1 | tail -2
pool_stat_rows
1
```

Four thousand and ninety six rows, one per page of the buffer pool, which is the same shape as the Postgres view and needs no module at all. The difference is that it is a privileged table rather than an extension: reading it needs the process privilege, which this account has.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "show variables like 'innodb_page_size'; show variables like 'innodb_buffer_pool_size'"
Variable_name	Value
innodb_page_size	16384
Variable_name	Value
innodb_buffer_pool_size	67108864
```

Sixty four megabytes of pool and a sixteen kilobyte page, so four thousand and ninety six pages, which is where the row count came from. The page size is a server wide compile time and configuration time choice rather than a per build constant, and sixteen kilobytes is twice the Postgres default.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "create table ip_m (id int primary key, pad char(60) not null)"
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "set session cte_max_recursion_depth = 5000; insert into ip_m select seq, concat('row', seq) from (with recursive s(seq) as (select 1 union all select seq + 1 from s where seq < 3000) select seq from s) t"
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "analyze table ip_m" | tail -1
learner.ip_m	analyze	status	OK
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select table_rows, avg_row_length, data_length, index_length, data_free from information_schema.tables where table_schema = 'learner' and table_name = 'ip_m'"
TABLE_ROWS	AVG_ROW_LENGTH	DATA_LENGTH	INDEX_LENGTH	DATA_FREE
3000	98	294912	0	0
```

Three thousand rows, ninety eight bytes each on average, two hundred and ninety four thousand nine hundred and twelve bytes of data and no secondary index, with `data_free` at zero. Those four numbers are the closest thing here to `pgstattuple`, and the important caveat is the one the module on [[monitoring]] made: they come from the table statistics and are stale until something refreshes them, which is why the analyze above is not optional.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select count(*) as innodb_tables_rows, sum(n_cols) as cols, group_concat(row_format) as fmt from information_schema.innodb_tables where name = 'learner/ip_m'"
innodb_tables_rows	cols	fmt
1	5	Dynamic
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select page_size, zip_page_size, space_type, fs_block_size > 0 as has_fs_block from information_schema.innodb_tablespaces where name = 'learner/ip_m'"
page_size	zip_page_size	space_type	has_fs_block
16384	0	Single	1
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select count(*) as index_rows, group_concat(distinct type) as types from information_schema.innodb_indexes i join information_schema.innodb_tables t on t.table_id = i.table_id where t.name = 'learner/ip_m'"
index_rows	types
1	3
```

The InnoDB specific tables answer the structural questions. Five columns rather than the two the table was declared with, because InnoDB adds its own transaction identifier and roll pointer and, since this table has a primary key, no row identifier. A dynamic row format, a single file tablespace, a sixteen kilobyte page, and one index of type three, which is the clustered primary key. There is no equivalent of `heap_page_items` anywhere in SQL, and that is the real difference: InnoDB will tell you a page's size and a table's shape and will not show you a page.

```console runnable
$ for P in innochecksum ibd2sdi mysqldump; do printf '%s %s\n' "$P" "$(command -v $P > /dev/null && echo present || echo absent)"; done
innochecksum present
ibd2sdi present
mysqldump present
```

```console runnable
$ innochecksum --help 2>&1 | head -2
innochecksum  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
Copyright (c) 2000, 2026, Oracle and/or its affiliates.
```

What it has instead is two programs. `innochecksum` reads a tablespace file and verifies every page's checksum, and will print a page type summary while it is at it. `ibd2sdi` extracts the serialised dictionary information that every tablespace file carries, which is how a table definition can be recovered from the file alone. Both work on a file rather than through the server, and both are happiest when the server is not running, which is the shape of page inspection in MySQL: an operation on a file, by a program, offline.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "drop table ip_m"
```

## SQLite

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "create table t (id integer primary key, name text not null); insert into t select value, 'row' || value from generate_series(1, 500); select count(*) from t"
500
```

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "pragma page_size; pragma page_count; pragma freelist_count"
4096
4
0
```

Four pages of four kilobytes, with nothing on the free list. The page size is a property of the file and is fixed when it is created.

```console runnable
$ sqlite3 -table /home/learner/disc/ip1/ip1.db "select name, path, pagetype, ncell, payload, unused, mx_payload, pgsize from dbstat order by pageno limit 4"
+---------------+-------+----------+-------+---------+--------+------------+--------+
|     name      | path  | pagetype | ncell | payload | unused | mx_payload | pgsize |
+---------------+-------+----------+-------+---------+--------+------------+--------+
| sqlite_schema | /     | leaf     | 1     | 74      | 3910   | 74         | 4096   |
| t             | /     | internal | 1     | 0       | 4076   | 0          | 4096   |
| t             | /000/ | leaf     | 308   | 2664    | 11     | 9          | 4096   |
| t             | /001/ | leaf     | 192   | 1728    | 1400   | 9          | 4096   |
+---------------+-------+----------+-------+---------+--------+------------+--------+
```

This is the whole of page inspection in SQLite and it is compiled in, which is what the compile options the module on [[other-engines]] read were saying. One row per page, naming the table it belongs to, the path through the B-tree to reach it, whether it is a leaf or an internal node, how many cells are on it, how many bytes of those cells are payload, how many bytes are unused, and the page size. The schema page is almost empty because there is one table in this file. The table has one internal page with a single cell, which is a root that has only just split, and two leaves holding three hundred and eight and a hundred and ninety two rows.

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "select count(*) as pages, sum(payload) as payload, sum(unused) as unused, sum(pgsize) as total from dbstat"
4|4466|9397|16384
```

Four pages, sixteen kilobytes in total, four thousand four hundred and sixty six bytes of payload and nine thousand three hundred and ninety seven unused. That is `pgstattuple` in one row, from a virtual table rather than an extension.

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "select pagetype, count(*), sum(ncell) from dbstat group by pagetype order by pagetype"
internal|1|1
leaf|3|501
```

Grouped by type it is one internal page holding one cell and three leaves holding five hundred and one between them, which is the five hundred rows plus the one row of the schema.

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "select pgno, length(data) from sqlite_dbpage order by pgno limit 3"
1|4096
2|4096
3|4096
```

And the raw page reader, which is the `get_raw_page` of this engine: one row per page with the bytes in a blob column. It is writable with the right pragma set, which makes it a repair tool as well as an inspection one.

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "delete from t where id % 2 = 0; pragma page_count; pragma freelist_count"
4
2
```

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "select count(*) as pages, sum(unused) as unused from dbstat"
2|4617
```

Half the rows deleted. The page count is unchanged at four and the free list now has two pages on it, so the file is the same size and two of its pages are available for reuse, which is the same behaviour the Postgres vacuum had with the free list playing the part of the free space map. The inspector agrees from the other direction: it can only see pages that are part of something, so it now reports two pages rather than four, and the two on the free list are invisible to it.

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "vacuum; pragma page_count; pragma freelist_count"
2
0
```

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "select count(*) as pages, sum(unused) as unused from dbstat"
2|4617
```

A vacuum here is not the Postgres vacuum. It rewrites the whole file, so the page count drops from four to two and the free list is empty, which is what `VACUUM FULL` does in Postgres rather than what `VACUUM` does. The inspector's reading does not change at all, because the two pages it could already see are the two the file now consists of, and that is the clearest way to say what the vacuum did: it gave the two unused pages back to the operating system and touched nothing else.

```console runnable
$ sqlite3 /home/learner/disc/ip1/ip1.db "pragma integrity_check"
ok
```

And the integrity check, which walks every page and every index and reports a single word when it finds nothing wrong. The structural verification a later lesson in this module covers is the Postgres answer to that one command, and it takes two modules and a good deal more typing.

## Clearing up

```console runnable
$ psql -w -X -d learner -q -c "drop table ip_t" -c "drop table ip_small"
```

```console runnable
$ psql -w -X -q -d learner -c "drop extension pageinspect" -c "drop extension pg_buffercache" -c "drop extension pgstattuple" -c "drop extension pg_freespacemap"
```

```console runnable
$ rm -f /home/learner/disc/ip1/ip1.db
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension), (select count(*) from pg_class where relnamespace = 'public'::regnamespace)"
1|0
```

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'ip\_%'"
tables_left
0
```

```console runnable
$ test -f /home/learner/disc/ip1/ip1.db && echo present || echo gone
gone
```

One extension, nothing in `public`, no table in the other engine and no file.

## What to remember

The four inspection modules are `pageinspect`, `pgstattuple`, `pg_freespacemap` and `pg_buffercache`, none installed by default, none trusted, and all four needing a superuser because reading a raw page reads versions of rows no privilege check was consulted about.

Three of the four revoke their functions from the public and grant them to a predefined role, which is how an operator gets these functions without getting a superuser; `pageinspect` instead leaves the default privileges in place and checks for a superuser inside each C function, so the catalogue shows no restriction and the restriction is real.

`get_raw_page` reads one block as bytes and every other `pageinspect` function interprets those bytes, with a set of three or four functions per access method because each one has its own page format.

A page header's `lower` and `upper` are its shape: line pointers grow forwards from the twenty four byte header, tuple data grows backwards from the end, and the gap between them is the free space, so the line pointer count can be worked out as the distance to `lower` divided by four and checked against the item count.

A live tuple's `t_ctid` points at itself; after an update the old version's points at the new one, which is the forward pointer a reader follows.

An update whose new version fits on the same page is a heap only tuple update, marked `HEAP_HOT_UPDATED` on the old version and `HEAP_ONLY_TUPLE` on the new one, and it creates no index entry at all.

An update whose page has no room puts the new version on another page, so the index gains an entry even when the key did not change, which is the cost a full page imposes and the reason the fill factor setting exists.

A vacuum turns a dead line pointer into a redirect when a chain has to be preserved and into an unused one when it does not, and it compacts the page by sliding the surviving tuples against the end.

A deleted row takes up exactly as much of the file as it did before, so `pgstattuple` reporting a large `dead_tuple_percent` and an unchanged `free_percent` is a table that needs a vacuum, and after one the file is the same length with the space reusable rather than returned.

`pgstattuple_approx` answers the same question with a `scanned_percent` of zero when the visibility map lets it skip every page, which is what makes it usable on a table too large to read.

`pgstatindex` gives the tree level, the leaf page count and the average leaf density, and the density is the number to take before and after a reindex: a third of the rows deleted left the leaves fifty four per cent full, and rebuilding took nine leaf pages to six and the density to eighty two.

`pg_freespace` is one row per page saying how many bytes it has free, rounded down to a multiple of thirty two, and it is what the server consults when an insert needs somewhere to go.

`pg_buffercache` is one row per buffer whether it holds anything or not, so it has as many rows as the shared buffer setting divided by the page size, and a relation's pages show up under three fork numbers for the main file, the free space map and the visibility map.

A dirty buffer differs from the file on disk and is cleaned by the background writer, a checkpoint, or a backend that needs it, and the view is the only way to see how many of one relation's pages are in that state.

MySQL has the buffer pool view in its information schema with no module to install, and InnoDB will tell you a page's size and a table's shape but will not show you a page: that work is done by `innochecksum` and `ibd2sdi`, which read a file rather than ask the server.

SQLite has `dbstat` and `sqlite_dbpage` compiled in, giving a row per page with its payload and unused bytes and a row per page with its raw bytes, and its vacuum rewrites the whole file so the page count really drops, which is the Postgres `VACUUM FULL` rather than the ordinary one.
```quiz
id: ip-q1
question: A census of the four modules shows that pgstattuple and pg_freespacemap have an access control list on every function and pageinspect has one on none of its thirty one. Which module is the less restricted?
options:
  - text: Neither, because pageinspect checks for a superuser inside each C function instead
    correct: true
    explain: The catalogue is where everybody looks, and for pageinspect it shows nothing because the default privileges apply and the default is executable by the public. The restriction is in the code, and the error you get from calling one of these functions as an ordinary role says so. The practical difference is that a code check cannot be granted away, where the revoke on pgstattuple can be undone by anybody who can grant on those functions.
  - text: pageinspect, since an empty access control list means anybody may read a raw page
    why: An empty list means the default applies, and in this module the default is overridden by a check in the C function. Try it as an ordinary role and the error names the requirement.
  - text: pgstattuple, because granting to a predefined role is weaker than no grant at all
    why: It is the opposite. Revoking from the public and granting to pg_stat_scan_tables is the recommended arrangement, because it lets an operator be given the functions without being given a superuser.
  - text: pg_freespacemap, because it is the only one that reads a fork rather than a page
    why: Which fork it reads has nothing to do with who may call it, and its functions carry the same revoke and grant pgstattuple's do.
```
```quiz
id: ip-q2
question: A heap page header reports a lower of three hundred and forty eight and an upper of four hundred and sixteen. How many line pointers does the page have, and how do you know without counting them?
options:
  - text: Eighty one, because the array starts after the twenty four byte header and each pointer is four bytes, so it is lower minus twenty four divided by four
    correct: true
    explain: A page is a fixed header, then a line pointer array growing forwards, then free space, then tuple data growing backwards from the end. The lower pointer is the end of the array and the upper pointer is the start of the data, so the gap between them is the free space and the distance from the header to lower is the array. Counting the items with heap_page_items gives the same eighty one, which is the point of doing it both ways.
  - text: Seventeen, because the free space between lower and upper is sixty eight bytes and each pointer is four
    why: The gap between lower and upper is free space, not pointers. Pointers live below lower.
  - text: There is no way to tell from the header, since the count is only in the items themselves
    why: The arithmetic above gives it exactly, and agreeing with the item count is a useful check that you have read the header correctly.
  - text: Two thousand and forty eight, which is the most a page can hold
    why: That is a limit rather than a count, and it is not this page's.
```
```quiz
id: ip-q3
question: After an update, line pointer one of a page holds a tuple whose t_ctid is the pair zero and four. What is that, and what does a reader do with it?
options:
  - text: A forward pointer to the next version of the row, which a reader follows after finding this version deleted
    correct: true
    explain: A live tuple's t_ctid points at itself. An updated one points at the version that replaced it, which is what makes an update chain, and following it is how an index entry that still points at the old line pointer finds the current row. The chain is why a heap only tuple update can skip the index altogether.
  - text: The location of the row in the index
    why: An index entry points into the heap, not the other way round. Nothing in a heap tuple names an index.
  - text: A checksum of the tuple data
    why: The page checksum is in the header and is not a tuple identifier. This field is a block number and an item number.
  - text: The identifier of the transaction that updated the row
    why: Those are the t_xmin and t_xmax fields. This one is a location.
```
```quiz
id: ip-q4
question: An update to a row whose id stays the same adds an entry to the primary key index, taking it from three thousand to three thousand and one. Why?
options:
  - text: The page had sixty eight bytes free and the row needs eighty nine, so the new version went to another page and could not be reached by a chain
    correct: true
    explain: A heap only tuple update needs the new version on the same page as the old one, because the only thing that finds it is the old line pointer's forward pointer. With no room on the page, the new version goes somewhere else, and then every index on the table has to be given an entry pointing at its new location even though not one indexed value changed. That cost is what the fill factor setting exists to avoid, by leaving room on each page at build time.
  - text: An update always writes an index entry, and the earlier heap only tuple update was the special case
    why: It is the other way round for a table whose pages have room. A heap only tuple update is the ordinary case and is why most updates cost nothing in the indexes.
  - text: The index was rebuilt by the update and happened to end up one entry larger
    why: An update does not rebuild an index, and a rebuild would not invent an entry. The extra entry points at a real new location.
  - text: The old entry is counted twice until a vacuum runs
    why: The old entry still points at the old line pointer and the new one at the new location. They are two entries for two locations, not one counted twice.
```
```quiz
id: ip-q5
question: After a vacuum, line pointer one of a page has lp_flags of two, lp_len of zero and lp_off of four. What is it?
options:
  - text: A redirect, kept because an index may still point at this line pointer, whose offset field now holds the number of the pointer it redirects to
    correct: true
    explain: The dead version at the head of a heap only tuple chain cannot simply be removed, because index entries point at its line pointer. The vacuum turns the pointer into a redirect instead, which costs four bytes and keeps every index entry valid. Where there was no chain to preserve, the same vacuum marks the pointer unused with a flag of zero and an offset of zero, and that is the difference between the two readings in this lesson.
  - text: A tuple of length zero, which is how a deleted row is represented
    why: A deleted row is a tuple with a deleting transaction set, and it is removed outright by the vacuum. Nothing stores a zero length tuple.
  - text: Corruption, since a line pointer in use must have a length
    why: It is a documented state and the flag value says which state. The verification tools would report nothing here.
  - text: A pointer into the free space map, numbered four
    why: The free space map is another fork and nothing in the page refers to it. The number is a line pointer in this same page.
```
```quiz
id: ip-q6
question: A third of a table's rows are deleted and pgstattuple then reports a dead tuple percentage of twenty eight and a free percentage of three, unchanged from before. What has the delete actually done to the file?
options:
  - text: Nothing to its length or its free space, because a deleted row occupies exactly as much of the file as it did before until a vacuum runs
    correct: true
    explain: A delete marks the row with a deleting transaction and leaves it where it is, which is what makes the dead percentage the thing to watch. After a vacuum of the same table the length is still the same and the free space has gone from three per cent to thirty four, because a plain vacuum makes the space reusable by this table rather than giving it back to the operating system, and it can only shorten the file by truncating empty pages at the end.
  - text: Freed twenty eight per cent of the file, which the free percentage will catch up with at the next statistics refresh
    why: The free percentage is measured from the pages, not estimated, and it is correct. Nothing has been freed yet.
  - text: Shortened the file by a third, since the rows are gone
    why: The table length is identical in both readings. A delete never shortens a file.
  - text: Moved the dead rows to the end of the file so a later vacuum can truncate it
    why: Rows are not moved by a delete. They stay on the pages they were on, which is why a vacuum of a table with rows deleted all over it cannot truncate anything.
```
```quiz
id: ip-q7
question: After a third of the rows were deleted and vacuumed away, pgstatindex reports nine leaf pages at fifty four per cent density, and after a reindex six leaf pages at eighty two. What did the reindex do that the vacuum could not?
options:
  - text: Merge the half empty leaf pages, which a vacuum never does because it removes entries from pages without rearranging the tree
    correct: true
    explain: A vacuum takes the index entries for the dead rows out, and that is all it does. The pages are left half full and stay half full for as long as nothing fills them, so the only way to get the space back is to build the index again, which is what reindex does. The two pgstatindex readings on either side of it are the measurement to take before anybody proposes a reindex, because they say what it would buy.
  - text: Remove the entries for the deleted rows, which the vacuum had not got to yet
    why: The vacuum had already removed them, which is why the tuple count is three thousand in one reading and two thousand in the other. The entries were gone and the space was not.
  - text: Change the fill factor, which is what moved the density
    why: The fill factor was not changed and is the default in both readings. A fresh build simply packs the leaves to it.
  - text: Nothing measurable, since the index size is a property of the number of rows
    why: The size went from ninety thousand bytes to sixty five thousand with the same rows in it, so it is a property of the history as well.
```
```quiz
id: ip-q8
question: Forty two buffers of a table are dirty, a checkpoint runs, and the count is zero. What was a dirty buffer and what else could have cleaned it?
options:
  - text: A buffer whose contents differ from the file on disk, which the background writer or a backend needing the buffer would also have written out
    correct: true
    explain: Writes in Postgres go to a shared buffer and the write ahead log, not to the table file, so the file catches up later. The three things that write a dirty buffer out are the background writer working steadily, a checkpoint writing everything, and a backend that wants the buffer for another page and has to clean it first. pg_buffercache is the only way to see how many of one relation's pages are in that state.
  - text: A buffer holding a row no transaction can see, which the checkpoint removed
    why: That is a dead tuple and a vacuum's business. Dirtiness is about the file being behind, not about visibility.
  - text: A buffer locked by a writing transaction, released at the checkpoint
    why: Buffer locks are held for the duration of an operation and have nothing to do with the dirty flag, which survives the lock being released.
  - text: A buffer that has not been read from disk yet
    why: An unread buffer is empty and has a null relation. A dirty one has been read and then written to.
```
```quiz
id: ip-q9
question: Half the rows are deleted from a SQLite table. The page count pragma still says four and the free list says two, while dbstat now reports two pages. Why do the two disagree?
options:
  - text: They do not, because dbstat only lists pages that belong to something and the two on the free list belong to nothing
    correct: true
    explain: The file is still four pages long and two of them are available for reuse, which is the same arrangement the Postgres free space map describes. The inspector walks the schema and the B-trees, so a page nothing points at does not appear, and the two readings together say the same thing from either end. After a vacuum, which rewrites the whole file, the page count is two and the free list is empty and dbstat's reading does not change at all.
  - text: dbstat is stale and needs a refresh before it agrees
    why: It is a virtual table computed when queried, so there is nothing to refresh. Both numbers are current.
  - text: The free list pages were given back to the operating system by the delete
    why: The page count would have dropped if they had been. The file is the same size, which is what the page count is saying.
  - text: dbstat cannot see pages that hold deleted rows
    why: A deleted row leaves nothing on a page to see. These two pages are empty and unreferenced, which is a different thing.
```

```task
id: p-ip-modules
title: "The four modules and a page"
folder: /home/learner/lab/inspect-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/inspect-1
  cd /home/learner/lab/inspect-1
  rm -f modules.txt page.txt items.txt small.txt
  psql -w -X -q -d learner -c "drop table if exists ip1_t" -c "drop table if exists ip1_small" > /dev/null 2>&1
  for E in pageinspect pg_buffercache pgstattuple pg_freespacemap; do psql -w -X -q -d learner -c "drop extension if exists $E" > /dev/null 2>&1; done
  psql -w -X -q -d learner -c "create table ip1_t (id int primary key, pad char(60) not null)" -c "insert into ip1_t select i, 'row' || i from generate_series(1, 3000) i" -c "vacuum analyze ip1_t" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table ip1_small (id int, name text)" -c "insert into ip1_small values (1, 'alpha'), (2, 'bravo'), (3, 'charlie')" > /dev/null 2>&1
goal: |
  Install the four inspection modules, record who is allowed to run them, and read one page of a table, writing four files in /home/learner/lab/inspect-1. The tables ip1_t of three thousand rows and ip1_small of three are already in the database. Clear out anything left from an earlier run first, and leave the tables dropped at the end.

  1. `modules.txt` -- the four modules with their default version, their trusted flag and whether they are installed, then the four installed with their versions, then each one with its function count and how many of those functions the public and the pg_stat_scan_tables role may run, then each one with the number of its functions that have no access control list row and the number that have one, then every relation the four installed with its kind.
  2. `page.txt` -- the table relpages, reltuples and relallvisible, then its main, free space map and visibility map forks in pages, then the length of one raw page, then the lower, upper, special, page size, version and prune identifier of page zero, then the free space in the middle and the line pointer count worked out from the header, then the line pointer count counted from the items.
  3. `items.txt` -- the first three items of page zero with their line pointer, offset, length, flags, header size and tuple identifier, then the number of distinct lengths, header sizes, inserting transactions and deleting transactions on the page, then the item count of the last page and the free space in the middle of it.
  4. `small.txt` -- the row count of the small table, its items in the same six columns, the raw user data of each tuple, the same data split by column, the flag names on the first tuple, and the number of tables left in public once both tables are dropped.
hints:
  - 'get_raw_page takes a table name and a block number, and page_header and heap_page_items take what it returns'
  - 'The line pointer array starts after a twenty four byte header and each pointer is four bytes, so lower minus twenty four over four is the count'
  - 'The last block number is pg_relation_size over eight thousand one hundred and ninety two minus one, cast to int'
  - 'tuple_data_split needs the table as a regclass plus t_data, both info masks and t_bits, and heap_tuple_infomask_flags needs the two masks'
solution: |
  cd /home/learner/lab/inspect-1
  rm -f modules.txt page.txt items.txt small.txt
  echo "the four modules on the shelf:" > modules.txt
  psql -w -X -d learner -tA -F '|' -c "select a.name, a.default_version, v.trusted, a.installed_version is not null as installed from pg_available_extensions a join pg_available_extension_versions v using (name) where v.version = a.default_version and a.name in ('pageinspect','pg_buffercache','pgstattuple','pg_freespacemap') order by a.name" >> modules.txt
  psql -w -X -q -d learner -c "create extension pageinspect" -c "create extension pg_buffercache" -c "create extension pgstattuple" -c "create extension pg_freespacemap"
  echo "installed now:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select extname, extversion from pg_extension where extname <> 'plpgsql' order by extname" >> modules.txt
  echo "functions and who may run them:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) as functions, count(*) filter (where has_function_privilege('public', p.oid, 'execute')) as public_may_run, count(*) filter (where has_function_privilege('pg_stat_scan_tables', p.oid, 'execute')) as that_role_may_run from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname <> 'plpgsql' group by 1 order by 1" >> modules.txt
  echo "access control list rows:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, count(*) filter (where p.proacl is null) as no_acl_row, count(*) filter (where p.proacl is not null) as has_acl_row from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_proc'::regclass and e.extname <> 'plpgsql' group by 1 order by 1" >> modules.txt
  echo "the relations they installed:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, c.relname, c.relkind from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_class c on c.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_class'::regclass order by 1, 2" >> modules.txt
  echo "the table in the catalogue:" > page.txt
  psql -w -X -d learner -tA -F '|' -c "select relpages, reltuples::int, relallvisible from pg_class where relname = 'ip1_t'" >> page.txt
  echo "its three forks in pages:" >> page.txt
  psql -w -X -d learner -tA -F '|' -c "select pg_relation_size('ip1_t', 'main') / 8192 as main, pg_relation_size('ip1_t', 'fsm') / 8192 as fsm, pg_relation_size('ip1_t', 'vm') / 8192 as vm" >> page.txt
  echo "the length of one raw page:" >> page.txt
  psql -w -X -d learner -tAc "select length(get_raw_page('ip1_t', 0))" >> page.txt
  echo "the header of page zero:" >> page.txt
  psql -w -X -d learner -tA -F '|' -c "select lower, upper, special, pagesize, version, prune_xid from page_header(get_raw_page('ip1_t', 0))" >> page.txt
  echo "free space and line pointers worked out from it:" >> page.txt
  psql -w -X -d learner -tA -F '|' -c "select upper - lower as free_in_the_middle, (lower - 24) / 4 as line_pointers from page_header(get_raw_page('ip1_t', 0))" >> page.txt
  echo "line pointers counted instead:" >> page.txt
  psql -w -X -d learner -tAc "select count(*) from heap_page_items(get_raw_page('ip1_t', 0))" >> page.txt
  echo "the first three items of page zero:" > items.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_hoff, t_ctid from heap_page_items(get_raw_page('ip1_t', 0)) order by lp limit 3" >> items.txt
  echo "distinct lengths, header sizes, inserters and deleters:" >> items.txt
  psql -w -X -d learner -tA -F '|' -c "select count(distinct lp_len), count(distinct t_hoff), count(distinct t_xmin::text), count(distinct t_xmax::text) from heap_page_items(get_raw_page('ip1_t', 0))" >> items.txt
  echo "the last page holds this many items:" >> items.txt
  psql -w -X -d learner -tAc "select count(*) from heap_page_items(get_raw_page('ip1_t', (pg_relation_size('ip1_t') / 8192 - 1)::int))" >> items.txt
  echo "and has this much free in the middle:" >> items.txt
  psql -w -X -d learner -tAc "select upper - lower from page_header(get_raw_page('ip1_t', (pg_relation_size('ip1_t') / 8192 - 1)::int))" >> items.txt
  echo "rows in the small table:" > small.txt
  psql -w -X -d learner -tAc "select count(*) from ip1_small" >> small.txt
  echo "its items:" >> small.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_hoff, t_ctid from heap_page_items(get_raw_page('ip1_small', 0)) order by lp" >> small.txt
  echo "the user data of each one:" >> small.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, t_data from heap_page_items(get_raw_page('ip1_small', 0)) order by lp" >> small.txt
  echo "the same data split by column:" >> small.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, tuple_data_split('ip1_small'::regclass, t_data, t_infomask, t_infomask2, t_bits) from heap_page_items(get_raw_page('ip1_small', 0)) order by lp" >> small.txt
  echo "the flags on the first tuple:" >> small.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, array_to_string(f.raw_flags, ' '), array_to_string(f.combined_flags, ' ') from heap_page_items(get_raw_page('ip1_small', 0)) h, heap_tuple_infomask_flags(h.t_infomask, h.t_infomask2) f where h.lp = 1" >> small.txt
  psql -w -X -q -d learner -c "drop table ip1_t" -c "drop table ip1_small"
  echo "tables left in public:" >> small.txt
  psql -w -X -d learner -tAc "select count(*) from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r'" >> small.txt
checks:
  - name: "the four modules and who may run them"
    run: cd /home/learner/lab/inspect-1 && test -s modules.txt && cat modules.txt
    expect: |
      the four modules on the shelf:
      pageinspect|1.13|f|f
      pg_buffercache|1.6|f|f
      pg_freespacemap|1.3|f|f
      pgstattuple|1.5|f|f
      installed now:
      pageinspect|1.13
      pg_buffercache|1.6
      pg_freespacemap|1.3
      pgstattuple|1.5
      functions and who may run them:
      pageinspect|31|31|31
      pg_buffercache|7|3|3
      pg_freespacemap|2|0|2
      pgstattuple|9|0|9
      access control list rows:
      pageinspect|31|0
      pg_buffercache|3|4
      pg_freespacemap|0|2
      pgstattuple|0|9
      the relations they installed:
      pg_buffercache|pg_buffercache|v
      pg_buffercache|pg_buffercache_numa|v
  - name: "the shape of one page"
    run: cd /home/learner/lab/inspect-1 && test -s page.txt && cat page.txt
    expect: |
      the table in the catalogue:
      38|3000|38
      its three forks in pages:
      38|3|1
      the length of one raw page:
      8192
      the header of page zero:
      348|416|8192|8192|4|0
      free space and line pointers worked out from it:
      68|81
      line pointers counted instead:
      81
  - name: "the line pointers and the tuples"
    run: cd /home/learner/lab/inspect-1 && test -s items.txt && cat items.txt
    expect: |
      the first three items of page zero:
      1|8096|89|1|24|(0,1)
      2|8000|89|1|24|(0,2)
      3|7904|89|1|24|(0,3)
      distinct lengths, header sizes, inserters and deleters:
      1|1|1|1
      the last page holds this many items:
      3
      and has this much free in the middle:
      7868
  - name: "three rows read by hand"
    run: cd /home/learner/lab/inspect-1 && test -s small.txt && cat small.txt
    expect: |
      rows in the small table:
      3
      its items:
      1|8152|34|1|24|(0,1)
      2|8112|34|1|24|(0,2)
      3|8072|36|1|24|(0,3)
      the user data of each one:
      1|\x010000000d616c706861
      2|\x020000000d627261766f
      3|\x0300000011636861726c6965
      the same data split by column:
      1|{"\\x01000000","\\x0d616c706861"}
      2|{"\\x02000000","\\x0d627261766f"}
      3|{"\\x03000000","\\x11636861726c6965"}
      the flags on the first tuple:
      1|HEAP_HASVARWIDTH HEAP_XMIN_COMMITTED HEAP_XMAX_INVALID|
      tables left in public:
      0
```

```task
id: p-ip-updates
title: "Following an update through the pages"
folder: /home/learner/lab/inspect-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/inspect-2
  cd /home/learner/lab/inspect-2
  rm -f hot.txt moved.txt dead.txt index.txt
  psql -w -X -q -d learner -c "drop table if exists ip2_t" -c "drop table if exists ip2_small" > /dev/null 2>&1
  for E in pageinspect pgstattuple; do psql -w -X -q -d learner -c "create extension if not exists $E" > /dev/null 2>&1; done
  psql -w -X -q -d learner -c "create table ip2_t (id int primary key, pad char(60) not null)" -c "insert into ip2_t select i, 'row' || i from generate_series(1, 3000) i" -c "vacuum analyze ip2_t" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table ip2_small (id int, name text)" -c "insert into ip2_small values (1, 'alpha'), (2, 'bravo'), (3, 'charlie')" -c "vacuum ip2_small" > /dev/null 2>&1
goal: |
  Follow two updates through the heap and the index, then measure the dead space a delete leaves and what a vacuum and a reindex each reclaim, writing four files in /home/learner/lab/inspect-2. The tables ip2_t of three thousand rows and ip2_small of three are already in the database. Clear out anything left from an earlier run first, and leave the tables dropped at the end.

  1. `hot.txt` -- the small table row count, its items before and after updating the row whose id is one, the two heap only tuple flags for every item, all nine columns of the tuple level statistics, then the items after a vacuum and the live, dead and free figures after it.
  2. `moved.txt` -- the free space in the middle of page zero of the big table beside its item count, then the live rows, dead rows and index entries, then after updating the row whose id is one the item count of page zero, the first two line pointers, the two flags on the first one, the new version on the page it went to, and the three counts again, then the same three and the first two line pointers after a vacuum.
  3. `dead.txt` -- all nine columns for the table and for its index, then after deleting every third row the length, live count, live percentage, dead count, dead percentage and free percentage, then the same with the free space after a vacuum, then the approximate version with its scanned percentage.
  4. `index.txt` -- the index version, tree level, size, root block, internal and leaf page counts, empty and deleted page counts, average leaf density and fragmentation, then its metapage, then one leaf page with its live and dead item counts and free space, then the first three items on that page, then the item count of it, then the tree level, size, leaf pages, density and fragmentation after a reindex, and the number of tables left in public once both tables are dropped.
hints:
  - 'HEAP_HOT_UPDATED and HEAP_ONLY_TUPLE come out of heap_tuple_infomask_flags, and = any of its raw_flags array gives a boolean per item'
  - 'A row of the big table needs eighty nine bytes and page zero has sixty eight free, so the new version goes to page thirty seven'
  - 'pgstattuple takes an index as well as a table, and pgstatindex takes only an index'
  - 'Three counts in one line come from three subselects in one select with no from clause'
solution: |
  cd /home/learner/lab/inspect-2
  rm -f hot.txt moved.txt dead.txt index.txt
  echo "rows in the small table:" > hot.txt
  psql -w -X -d learner -tAc "select count(*) from ip2_small" >> hot.txt
  echo "its items before the update:" >> hot.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_ctid from heap_page_items(get_raw_page('ip2_small', 0)) order by lp" >> hot.txt
  psql -w -X -q -d learner -c "update ip2_small set name = 'delta' where id = 1"
  echo "and after it:" >> hot.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_ctid from heap_page_items(get_raw_page('ip2_small', 0)) order by lp" >> hot.txt
  echo "the two flags that say what kind of update it was:" >> hot.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, ('HEAP_HOT_UPDATED' = any(f.raw_flags)) as hot_updated, ('HEAP_ONLY_TUPLE' = any(f.raw_flags)) as heap_only from heap_page_items(get_raw_page('ip2_small', 0)) h, heap_tuple_infomask_flags(h.t_infomask, h.t_infomask2) f order by h.lp" >> hot.txt
  echo "the nine columns on a one page table:" >> hot.txt
  psql -w -X -d learner -tA -F '|' -c "select * from pgstattuple('ip2_small')" >> hot.txt
  psql -w -X -q -d learner -c "vacuum ip2_small"
  echo "the items after a vacuum:" >> hot.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_len, lp_flags, t_ctid from heap_page_items(get_raw_page('ip2_small', 0)) order by lp" >> hot.txt
  echo "live, dead and free after it:" >> hot.txt
  psql -w -X -d learner -tA -F '|' -c "select tuple_count, dead_tuple_count, free_space from pgstattuple('ip2_small')" >> hot.txt
  echo "free in the middle of page zero and items on it:" > moved.txt
  psql -w -X -d learner -tA -F '|' -c "select upper - lower as free_in_the_middle, (select count(*) from heap_page_items(get_raw_page('ip2_t', 0))) as items from page_header(get_raw_page('ip2_t', 0))" >> moved.txt
  echo "live and dead rows, and index entries:" >> moved.txt
  psql -w -X -d learner -tA -F '|' -c "select (select tuple_count from pgstattuple('ip2_t')), (select dead_tuple_count from pgstattuple('ip2_t')), (select tuple_count from pgstattuple('ip2_t_pkey'))" >> moved.txt
  psql -w -X -q -d learner -c "update ip2_t set pad = 'changed' where id = 1"
  echo "items on page zero after the update:" >> moved.txt
  psql -w -X -d learner -tAc "select count(*) from heap_page_items(get_raw_page('ip2_t', 0))" >> moved.txt
  echo "where the first line pointer points now:" >> moved.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_flags, t_ctid from heap_page_items(get_raw_page('ip2_t', 0)) where lp in (1, 2) order by lp" >> moved.txt
  echo "and the two flags on it:" >> moved.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, ('HEAP_HOT_UPDATED' = any(f.raw_flags)) as hot_updated, ('HEAP_ONLY_TUPLE' = any(f.raw_flags)) as heap_only from heap_page_items(get_raw_page('ip2_t', 0)) h, heap_tuple_infomask_flags(h.t_infomask, h.t_infomask2) f where h.lp = 1" >> moved.txt
  echo "the new version on the page it went to:" >> moved.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, lp_len, lp_flags, t_ctid from heap_page_items(get_raw_page('ip2_t', 37)) where lp in (3, 4) order by lp" >> moved.txt
  echo "live and dead rows, and index entries, now:" >> moved.txt
  psql -w -X -d learner -tA -F '|' -c "select (select tuple_count from pgstattuple('ip2_t')), (select dead_tuple_count from pgstattuple('ip2_t')), (select tuple_count from pgstattuple('ip2_t_pkey'))" >> moved.txt
  psql -w -X -q -d learner -c "vacuum ip2_t"
  echo "the same three after a vacuum:" >> moved.txt
  psql -w -X -d learner -tA -F '|' -c "select (select tuple_count from pgstattuple('ip2_t')), (select dead_tuple_count from pgstattuple('ip2_t')), (select tuple_count from pgstattuple('ip2_t_pkey'))" >> moved.txt
  echo "and the first two line pointers:" >> moved.txt
  psql -w -X -d learner -tA -F '|' -c "select lp, lp_off, lp_flags, t_ctid from heap_page_items(get_raw_page('ip2_t', 0)) where lp in (1, 2) order by lp" >> moved.txt
  echo "the whole table:" > dead.txt
  psql -w -X -d learner -tA -F '|' -c "select * from pgstattuple('ip2_t')" >> dead.txt
  echo "and its index:" >> dead.txt
  psql -w -X -d learner -tA -F '|' -c "select * from pgstattuple('ip2_t_pkey')" >> dead.txt
  psql -w -X -q -d learner -c "delete from ip2_t where id % 3 = 0"
  echo "after deleting a third of the rows:" >> dead.txt
  psql -w -X -d learner -tA -F '|' -c "select table_len, tuple_count, tuple_percent, dead_tuple_count, dead_tuple_percent, free_percent from pgstattuple('ip2_t')" >> dead.txt
  psql -w -X -q -d learner -c "vacuum ip2_t"
  echo "and after a vacuum:" >> dead.txt
  psql -w -X -d learner -tA -F '|' -c "select table_len, tuple_count, tuple_percent, dead_tuple_count, dead_tuple_percent, free_space, free_percent from pgstattuple('ip2_t')" >> dead.txt
  echo "the approximate answer to the same question:" >> dead.txt
  psql -w -X -d learner -tA -F '|' -c "select table_len, scanned_percent, approx_tuple_count, approx_free_percent, dead_tuple_count from pgstattuple_approx('ip2_t')" >> dead.txt
  echo "the index as a tree:" > index.txt
  psql -w -X -d learner -tA -F '|' -c "select version, tree_level, index_size, root_block_no, internal_pages, leaf_pages, empty_pages, deleted_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('ip2_t_pkey')" >> index.txt
  echo "its metapage:" >> index.txt
  psql -w -X -d learner -tA -F '|' -c "select magic, version, root, level, fastroot, fastlevel from bt_metap('ip2_t_pkey')" >> index.txt
  echo "one leaf page:" >> index.txt
  psql -w -X -d learner -tA -F '|' -c "select blkno, type, live_items, dead_items, avg_item_size, page_size, free_size, btpo_level from bt_page_stats('ip2_t_pkey', 1)" >> index.txt
  echo "the first three items on it:" >> index.txt
  psql -w -X -d learner -tA -F '|' -c "select itemoffset, ctid, itemlen, nulls, vars, data from bt_page_items('ip2_t_pkey', 1) order by itemoffset limit 3" >> index.txt
  echo "items on that page counted:" >> index.txt
  psql -w -X -d learner -tAc "select count(*) from bt_page_items('ip2_t_pkey', 1)" >> index.txt
  psql -w -X -q -d learner -c "reindex table ip2_t"
  echo "the tree after a reindex:" >> index.txt
  psql -w -X -d learner -tA -F '|' -c "select tree_level, index_size, leaf_pages, avg_leaf_density, leaf_fragmentation from pgstatindex('ip2_t_pkey')" >> index.txt
  psql -w -X -q -d learner -c "drop table ip2_t" -c "drop table ip2_small"
  echo "tables left in public:" >> index.txt
  psql -w -X -d learner -tAc "select count(*) from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r'" >> index.txt
checks:
  - name: "an update that stays on the page"
    run: cd /home/learner/lab/inspect-2 && test -s hot.txt && cat hot.txt
    expect: |
      rows in the small table:
      3
      its items before the update:
      1|8152|34|1|(0,1)
      2|8112|34|1|(0,2)
      3|8072|36|1|(0,3)
      and after it:
      1|8152|34|1|(0,4)
      2|8112|34|1|(0,2)
      3|8072|36|1|(0,3)
      4|8032|34|1|(0,4)
      the two flags that say what kind of update it was:
      1|t|f
      2|f|f
      3|f|f
      4|f|t
      the nine columns on a one page table:
      8192|3|104|1.27|1|34|0.42|7992|97.56
      the items after a vacuum:
      1|4|0|2|
      2|8152|34|1|(0,2)
      3|8112|36|1|(0,3)
      4|8072|34|1|(0,4)
      live, dead and free after it:
      3|0|8032
  - name: "an update that cannot"
    run: cd /home/learner/lab/inspect-2 && test -s moved.txt && cat moved.txt
    expect: |
      free in the middle of page zero and items on it:
      68|81
      live and dead rows, and index entries:
      3000|0|3000
      items on page zero after the update:
      81
      where the first line pointer points now:
      1|8096|1|(37,4)
      2|8000|1|(0,2)
      and the two flags on it:
      1|f|f
      the new version on the page it went to:
      3|89|1|(37,3)
      4|89|1|(37,4)
      live and dead rows, and index entries, now:
      3000|1|3001
      the same three after a vacuum:
      3000|0|3000
      and the first two line pointers:
      1|0|0|
      2|8096|1|(0,2)
  - name: "the dead space a delete leaves"
    run: cd /home/learner/lab/inspect-2 && test -s dead.txt && cat dead.txt
    expect: |
      the whole table:
      311296|3000|267000|85.77|0|0|0|10380|3.33
      and its index:
      90112|3000|48000|53.27|0|0|0|13208|14.66
      after deleting a third of the rows:
      311296|2000|57.18|1000|28.59|3.33
      and after a vacuum:
      311296|2000|57.18|0|0|106528|34.22
      the approximate answer to the same question:
      311296|0|2000|34.118009868421055|0
  - name: "what a reindex bought"
    run: cd /home/learner/lab/inspect-2 && test -s index.txt && cat index.txt
    expect: |
      the index as a tree:
      4|1|90112|3|1|9|0|0|54.74|0
      its metapage:
      340322|4|3|1|3|1
      one leaf page:
      1|l|245|0|16|8192|3248|0
      the first three items on it:
      1|(4,1)|16|f|f|6f 01 00 00 00 00 00 00
      2|(37,4)|16|f|f|01 00 00 00 00 00 00 00
      3|(0,2)|16|f|f|02 00 00 00 00 00 00 00
      items on that page counted:
      245
      the tree after a reindex:
      1|65536|6|81.98|0
      tables left in public:
      0
```

```task
id: p-ip-memory
title: "The free space map, the cache and the other engines"
folder: /home/learner/lab/inspect-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/inspect-3
  cd /home/learner/lab/inspect-3
  rm -f fsm.txt cache.txt mysql.txt sqlite.txt ip3.db
  psql -w -X -q -d learner -c "drop table if exists ip3_t" -c "drop table if exists ip3_small" > /dev/null 2>&1
  for E in pageinspect pg_buffercache pgstattuple pg_freespacemap; do psql -w -X -q -d learner -c "create extension if not exists $E" > /dev/null 2>&1; done
  psql -w -X -q -d learner -c "create table ip3_t (id int primary key, pad char(60) not null)" -c "insert into ip3_t select i, 'row' || i from generate_series(1, 3000) i" -c "vacuum analyze ip3_t" > /dev/null 2>&1
  psql -w -X -q -d learner -c "delete from ip3_t where id % 3 = 0" -c "vacuum ip3_t" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table ip3_small (id int, name text)" -c "insert into ip3_small values (1, 'alpha'), (2, 'bravo'), (3, 'charlie')" -c "vacuum ip3_small" > /dev/null 2>&1
  mysql learner --default-character-set=utf8mb4 -e "drop table if exists ip3_m" > /dev/null 2>&1
  mysql learner --default-character-set=utf8mb4 -e "create table ip3_m (id int primary key, pad char(60) not null)" > /dev/null 2>&1
  mysql learner --default-character-set=utf8mb4 -e "set session cte_max_recursion_depth = 5000; insert into ip3_m select seq, concat('row', seq) from (with recursive s(seq) as (select 1 union all select seq + 1 from s where seq < 3000) select seq from s) t" > /dev/null 2>&1
goal: |
  Read the free space map and the buffer cache, then ask the same questions of the other two engines, writing four files in /home/learner/lab/inspect-3. The tables ip3_t of three thousand rows with every third one deleted and vacuumed away, ip3_small of three rows and the MySQL table ip3_m of three thousand are already there. Use a SQLite file named ip3.db in the same folder. Clear out anything left from an earlier run first, and leave nothing in any of the three engines at the end.

  1. `fsm.txt` -- the number of pages in the map with the smallest and largest free space, the first three pages with their figures, the number of pages that are full and the number with room, the number of non empty lines in the map page itself, and the first three of those lines.
  2. `cache.txt` -- the shared buffer setting and what it is in pages, the row count of the cache view beside whether that is the same number, the table buffers grouped by fork, whether every page of the main fork is cached, the buffers holding the index, whether any buffer of the small table is dirty after an update to it, the dirty count after a checkpoint, and the buffers per relation for the three relations by name.
  3. `mysql.txt` -- the row counts of the buffer page and pool statistics tables, the page size and pool size with the pages they work out to, the table rows, average row length, data length, index length and free space, the InnoDB row count, column count and row format, the tablespace page size, compressed page size and type, the index count and type, and the two programs that read a tablespace file marked present or absent.
  4. `sqlite.txt` -- five hundred rows in the file, its page size, page count and free list, every page in a table with its name, path, type, cell count, payload and unused bytes and size, the same added up and grouped by type, the length of the first three raw pages, the page count and free list after deleting half the rows with the pages the inspector can see, the same after a vacuum, the integrity check, and then the extension and public table counts, the tables left in the other engine and whether the file is still there once everything is cleared up.
hints:
  - 'pg_freespace takes a table and gives a row per page, and fsm_page_contents takes get_raw_page with fsm as the fork name'
  - 'pg_relation_filenode turns a relation name into the number the cache view carries, and relforknumber zero is the main fork'
  - 'The dbstat virtual table is one row per page in use and sqlite_dbpage is one row per page with its bytes'
  - 'sqlite3 -table prints a box, and generate_series in SQLite takes a start and a stop'
solution: |
  cd /home/learner/lab/inspect-3
  rm -f fsm.txt cache.txt mysql.txt sqlite.txt
  echo "the free space map of the table:" > fsm.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*), min(avail), max(avail) from pg_freespace('ip3_t')" >> fsm.txt
  echo "the first three pages:" >> fsm.txt
  psql -w -X -d learner -tA -F '|' -c "select blkno, avail from pg_freespace('ip3_t') order by blkno limit 3" >> fsm.txt
  echo "full pages and pages with room:" >> fsm.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) filter (where avail = 0) as full_pages, count(*) filter (where avail > 0) as pages_with_room from pg_freespace('ip3_t')" >> fsm.txt
  echo "non empty lines in the map page:" >> fsm.txt
  psql -w -X -d learner -tAc "select count(*) from regexp_split_to_table(fsm_page_contents(get_raw_page('ip3_t', 'fsm', 0)), E'\n') where length(trim(both from regexp_split_to_table)) > 0" >> fsm.txt
  echo "the first three of them:" >> fsm.txt
  psql -w -X -d learner -tAc "select line from regexp_split_to_table(fsm_page_contents(get_raw_page('ip3_t', 'fsm', 0)), E'\n') line limit 3" >> fsm.txt
  echo "the buffer setting and what it is in pages:" > cache.txt
  psql -w -X -d learner -tA -F '|' -c "select current_setting('shared_buffers'), pg_size_bytes(current_setting('shared_buffers')) / 8192 as buffers" >> cache.txt
  echo "rows in the view, and whether that is the same number:" >> cache.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*), count(*) = pg_size_bytes(current_setting('shared_buffers')) / 8192 as same from pg_buffercache" >> cache.txt
  psql -w -X -d learner -tAc "select count(*) from ip3_t" > /dev/null
  echo "the table's buffers by fork:" >> cache.txt
  psql -w -X -d learner -tA -F '|' -c "select relforknumber, count(*) from pg_buffercache where relfilenode = pg_relation_filenode('ip3_t') group by 1 order by 1" >> cache.txt
  echo "whether every page of the main fork is cached:" >> cache.txt
  psql -w -X -d learner -tAc "select (select count(*) from pg_buffercache where relfilenode = pg_relation_filenode('ip3_t') and relforknumber = 0) = (select relpages from pg_class where relname = 'ip3_t') as every_page_cached" >> cache.txt
  echo "buffers holding the index:" >> cache.txt
  psql -w -X -d learner -tAc "select count(*) from pg_buffercache where relfilenode = pg_relation_filenode('ip3_t_pkey')" >> cache.txt
  psql -w -X -q -d learner -c "update ip3_small set name = 'delta' where id = 1"
  echo "whether any buffer of the small table is dirty:" >> cache.txt
  psql -w -X -d learner -tAc "select count(*) filter (where isdirty) > 0 as some_dirty from pg_buffercache where relfilenode = pg_relation_filenode('ip3_small')" >> cache.txt
  psql -w -X -q -d learner -c "checkpoint"
  echo "and after a checkpoint:" >> cache.txt
  psql -w -X -d learner -tAc "select count(*) filter (where isdirty) as dirty from pg_buffercache where relfilenode = pg_relation_filenode('ip3_small')" >> cache.txt
  echo "buffers per relation by name:" >> cache.txt
  psql -w -X -d learner -tA -F '|' -c "select relname, count(*) from pg_buffercache b join pg_class c on c.relfilenode = b.relfilenode where c.relname in ('ip3_t','ip3_t_pkey','ip3_small') group by 1 order by 1" >> cache.txt
  echo "rows in the two buffer pool tables:" > mysql.txt
  mysql learner --default-character-set=utf8mb4 -e "select (select count(*) from information_schema.innodb_buffer_page) as buffer_page_rows, (select count(*) from information_schema.innodb_buffer_pool_stats) as pool_stat_rows" >> mysql.txt 2>&1
  echo "the page size and the pool size:" >> mysql.txt
  mysql learner --default-character-set=utf8mb4 -e "select @@innodb_page_size as page_size, @@innodb_buffer_pool_size as pool_size, @@innodb_buffer_pool_size / @@innodb_page_size as pages" >> mysql.txt
  echo "what the information schema says about the table:" >> mysql.txt
  mysql learner --default-character-set=utf8mb4 -e "analyze table ip3_m" > /dev/null
  mysql learner --default-character-set=utf8mb4 -e "select table_rows, avg_row_length, data_length, index_length, data_free from information_schema.tables where table_schema = 'learner' and table_name = 'ip3_m'" >> mysql.txt
  echo "and what InnoDB says:" >> mysql.txt
  mysql learner --default-character-set=utf8mb4 -e "select count(*) as innodb_tables_rows, sum(n_cols) as cols, group_concat(row_format) as fmt from information_schema.innodb_tables where name = 'learner/ip3_m'" >> mysql.txt
  mysql learner --default-character-set=utf8mb4 -e "select page_size, zip_page_size, space_type from information_schema.innodb_tablespaces where name = 'learner/ip3_m'" >> mysql.txt
  mysql learner --default-character-set=utf8mb4 -e "select count(*) as index_rows, group_concat(distinct type) as types from information_schema.innodb_indexes i join information_schema.innodb_tables t on t.table_id = i.table_id where t.name = 'learner/ip3_m'" >> mysql.txt
  echo "the two programs that read a tablespace file:" >> mysql.txt
  for P in innochecksum ibd2sdi; do printf '%s %s\n' "$P" "$(command -v $P > /dev/null && echo present || echo absent)" >> mysql.txt; done
  echo "five hundred rows in a file:" > sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "create table t (id integer primary key, name text not null); insert into t select value, 'row' || value from generate_series(1, 500); select count(*) from t" >> sqlite.txt
  echo "page size, page count and free list:" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "pragma page_size; pragma page_count; pragma freelist_count" >> sqlite.txt
  echo "every page in the file:" >> sqlite.txt
  sqlite3 -table /home/learner/lab/inspect-3/ip3.db "select name, path, pagetype, ncell, payload, unused, pgsize from dbstat order by pageno" >> sqlite.txt
  echo "the same thing added up, and by type:" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "select count(*) as pages, sum(payload) as payload, sum(unused) as unused, sum(pgsize) as total from dbstat" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "select pagetype, count(*), sum(ncell) from dbstat group by pagetype order by pagetype" >> sqlite.txt
  echo "the raw pages:" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "select pgno, length(data) from sqlite_dbpage order by pgno limit 3" >> sqlite.txt
  echo "page count and free list after deleting half the rows:" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "delete from t where id % 2 = 0; pragma page_count; pragma freelist_count" >> sqlite.txt
  echo "and the pages the inspector can see:" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "select count(*) as pages, sum(unused) as unused from dbstat" >> sqlite.txt
  echo "page count and free list after a vacuum:" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "vacuum; pragma page_count; pragma freelist_count" >> sqlite.txt
  echo "the inspector again, and the integrity check:" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "select count(*) as pages, sum(unused) as unused from dbstat" >> sqlite.txt
  sqlite3 /home/learner/lab/inspect-3/ip3.db "pragma integrity_check" >> sqlite.txt
  psql -w -X -q -d learner -c "drop table ip3_t" -c "drop table ip3_small"
  psql -w -X -q -d learner -c "drop extension pageinspect" -c "drop extension pg_buffercache" -c "drop extension pgstattuple" -c "drop extension pg_freespacemap"
  mysql learner --default-character-set=utf8mb4 -e "drop table ip3_m"
  rm -f /home/learner/lab/inspect-3/ip3.db
  echo "extensions and public tables left:" >> sqlite.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension), (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r')" >> sqlite.txt
  echo "tables left in the other engine, and the file:" >> sqlite.txt
  mysql learner --default-character-set=utf8mb4 -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'ip3\_%'" >> sqlite.txt
  test -f /home/learner/lab/inspect-3/ip3.db && echo present >> sqlite.txt || echo gone >> sqlite.txt
checks:
  - name: "which pages have room"
    run: cd /home/learner/lab/inspect-3 && test -s fsm.txt && cat fsm.txt
    expect: |
      the free space map of the table:
      38|2656|7936
      the first three pages:
      0|2656
      1|2656
      2|2656
      full pages and pages with room:
      0|38
      non empty lines in the map page:
      14
      the first three of them:
      0: 248
      1: 248
      3: 248
  - name: "what is in memory"
    run: cd /home/learner/lab/inspect-3 && test -s cache.txt && cat cache.txt
    expect: |
      the buffer setting and what it is in pages:
      128MB|16384
      rows in the view, and whether that is the same number:
      16384|t
      the table's buffers by fork:
      0|38
      1|3
      2|1
      whether every page of the main fork is cached:
      t
      buffers holding the index:
      11
      whether any buffer of the small table is dirty:
      t
      and after a checkpoint:
      0
      buffers per relation by name:
      ip3_small|5
      ip3_t|42
      ip3_t_pkey|11
  - name: "the same question in MySQL"
    run: cd /home/learner/lab/inspect-3 && test -s mysql.txt && cat mysql.txt
    expect: |
      rows in the two buffer pool tables:
      buffer_page_rows	pool_stat_rows
      4096	1
      the page size and the pool size:
      page_size	pool_size	pages
      16384	67108864	4096.0000
      what the information schema says about the table:
      TABLE_ROWS	AVG_ROW_LENGTH	DATA_LENGTH	INDEX_LENGTH	DATA_FREE
      3000	98	294912	0	0
      and what InnoDB says:
      innodb_tables_rows	cols	fmt
      1	5	Dynamic
      page_size	zip_page_size	space_type
      16384	0	Single
      index_rows	types
      1	3
      the two programs that read a tablespace file:
      innochecksum present
      ibd2sdi present
  - name: "the same question in SQLite"
    run: cd /home/learner/lab/inspect-3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      five hundred rows in a file:
      500
      page size, page count and free list:
      4096
      4
      0
      every page in the file:
      +---------------+-------+----------+-------+---------+--------+--------+
      |     name      | path  | pagetype | ncell | payload | unused | pgsize |
      +---------------+-------+----------+-------+---------+--------+--------+
      | sqlite_schema | /     | leaf     | 1     | 74      | 3910   | 4096   |
      | t             | /     | internal | 1     | 0       | 4076   | 4096   |
      | t             | /000/ | leaf     | 308   | 2664    | 11     | 4096   |
      | t             | /001/ | leaf     | 192   | 1728    | 1400   | 4096   |
      +---------------+-------+----------+-------+---------+--------+--------+
      the same thing added up, and by type:
      4|4466|9397|16384
      internal|1|1
      leaf|3|501
      the raw pages:
      1|4096
      2|4096
      3|4096
      page count and free list after deleting half the rows:
      4
      2
      and the pages the inspector can see:
      2|4617
      page count and free list after a vacuum:
      2
      0
      the inspector again, and the integrity check:
      2|4617
      ok
      extensions and public tables left:
      1|0
      tables left in the other engine, and the file:
      tables_left
      0
      gone
```
