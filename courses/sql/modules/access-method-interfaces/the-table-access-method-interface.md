---
id: the-table-access-method-interface
title: "The table access method interface"
objective: "Name what a table access method is responsible for, and say what a non heap one would change."
objectives:
  - "Read the access method catalogue and say which kind each method is and what its handler returns."
  - "Register a method of your own and watch the dependency a table creates on it."
  - "Say which behaviour belongs to the method: addressing, visibility, size, updates, sampling and vacuum."
  - "Compare pluggable storage in the other two engines with this interface."
---
Every table in this server is a heap, and the heap is one implementation of an interface. That interface is the table access method: the set of callbacks the rest of the server uses when it wants rows out of a relation, or wants rows put into one. The planner asks it for a scan, the executor asks that scan for its next row, an index scan asks it to fetch the row a tid points at, vacuum asks it to remove dead rows and freeze old ones, analyze asks it for a sample, and `COPY` asks it for a bulk insert path. None of those callers know what a heap is.

Reading the interface matters for two reasons. The first is that it tells you which behaviour belongs to the storage and which belongs to the server, and that line is not where people guess it is: visibility, row addressing, update semantics and the shape of a vacuum are all the method's business, while the plan above it is not. The second is that the catalogue is honest about it. One row names the method, one function is its handler, and a relation points at the method it was created with, so every claim in this lesson is a reading rather than a story.

## The lab

A cluster of its own, with one table of five thousand rows.

```console runnable
$ cd /home/learner/lab && rm -rf tam && mkdir -p tam && cd tam && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5601" "unix_socket_directories = '/home/learner/lab/tam'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/tam -p 5601 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select current_setting('port') as the_port, version() like 'PostgreSQL 18%' as eighteen"
5601|t
```

## One table method, six index methods

The methods this build has are all in one catalogue, with a letter saying which kind each one is and a function that is its handler.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -c "select amname, amtype, amhandler::regproc as handler from pg_am order by amtype, amname"
 amname | amtype |       handler        
--------+--------+----------------------
 brin   | i      | brinhandler
 btree  | i      | bthandler
 gin    | i      | ginhandler
 gist   | i      | gisthandler
 hash   | i      | hashhandler
 spgist | i      | spghandler
 heap   | t      | heap_tableam_handler
(7 rows)
```

Six index methods and one table method, which is the state of the world in a stock build.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select count(*) filter (where amtype = 't') as table_methods, count(*) filter (where amtype = 'i') as index_methods from pg_am"
1|6
```

That asymmetry is the lesson in one reading. The index interface has had six implementations in the tree for years, and the table interface, which arrived later, has exactly one. Other table methods exist outside the tree, and the interface exists so that they can, but nothing here ships a second one.

One setting says which method a table gets when the statement does not say.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select name, setting, context from pg_settings where name like '%table_access%'"
default_table_access_method|heap|user
```

Its context is `user`, so any session can change it, and a table created afterwards gets the new default. It is a name, so setting it to a method that does not exist fails rather than falling back.

## The method a table is created with

A table names its method at creation, and the catalogue keeps the choice.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -q -c "create table t (id int primary key, v int, pad text) using heap" -c "insert into t select i, i % 100, repeat('x', 40) from generate_series(1, 5000) as i" -c "analyze t"
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -c "select c.relname, c.relkind, coalesce(a.amname, 'none') as access_method from pg_class c left join pg_am a on a.oid = c.relam where c.relname in ('t', 't_pkey') order by c.relname"
 relname | relkind | access_method 
---------+---------+---------------
 t       | r       | heap
 t_pkey  | i       | btree
(2 rows)
```

The table points at `heap` and its index points at `btree`, which is the same column in the same catalogue pointing into the two halves of the previous reading. A method that does not exist is a name that does not resolve.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "create table nope (id int) using nosuchthing"
ERROR:  access method "nosuchthing" does not exist
```

## Registering a method of your own

Creating an access method takes a handler function, and the handler has to exist and take the right argument.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "create access method myheap type table handler nosuchfunc"
ERROR:  function nosuchfunc(internal) does not exist
```

The handler is not something you can write in SQL. It is a C function that returns a structure full of function pointers, so the only handlers available here are the ones compiled into the server. That is enough to register a second name for one of them.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "create access method myheap type table handler heap_tableam_handler"
CREATE ACCESS METHOD
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select amname, amhandler::regproc as handler from pg_am where amtype = 't' order by amname"
heap|heap_tableam_handler
myheap|heap_tableam_handler
```

Two table methods now, with the same handler. The second one is not a new storage format, it is a second name for the heap, which is exactly what the catalogue says it is, and a table can be created with it.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -q -c "create table u (id int) using myheap" -c "insert into u values (1), (2)"
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select c.relname, a.amname, (select count(*) from u) as rows_in_u from pg_class c join pg_am a on a.oid = c.relam where c.relname = 'u'"
u|myheap|2
```

The table is a heap under another name, with two rows in it. What the registration bought is the dependency.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "drop access method myheap"
ERROR:  cannot drop access method myheap because other objects depend on it
DETAIL:  table u depends on access method myheap
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

A relation depends on the method it was created with, so the method cannot be dropped while a table still uses it. That is what makes an access method safe to install and remove: the catalogue knows which relations would be left without an implementation.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -q -c "drop table u" -c "drop access method myheap"
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select count(*) as table_methods_left from pg_am where amtype = 't'"
1
```

## Addressing a row

The method decides how a row is identified, and the heap identifies a row by its physical position.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -c "select ctid, id, v from t where id <= 3 order by id"
 ctid  | id | v 
-------+----+---
 (0,1) |  1 | 1
 (0,2) |  2 | 2
 (0,3) |  3 | 3
(3 rows)
```

A tid is a page number and a line pointer inside that page, which is why every index entry in this server is an index key and a tid, and why an index scan is two steps rather than one. It is also a value you can put in a condition, and the planner has a node for that.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tc "explain (costs off) select id from t where ctid = '(0,1)'" | grep -vE "^$" | sed -E "s/^ //"
Tid Scan on t
  TID Cond: (ctid = '(0,1)'::tid)
```

A method whose rows are not addressed by position would have nothing to put in that node, which is one of the things a non heap method changes. The row header is the method's too.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -c "select xmin::text = '0' as xmin_is_zero, xmax::text as xmax, cmin::text as cmin from t where id = 1"
 xmin_is_zero | xmax | cmin 
--------------+------+------
 f            | 0    | 0
(1 row)
```

The inserting transaction is in the row, the deleting one is zero because the row is live, and the command id is zero because it was the first command of its transaction. Visibility is computed from those fields by the method, not by the executor, which is why a different method can have a different answer to the same question.

## Size, and who answers for it

The planner asks the method how big the relation is, and the method answers in pages.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select pg_relation_size('t') as bytes, (pg_relation_size('t') / current_setting('block_size')::int) as pages, relpages, reltuples::bigint from pg_class where oid = 't'::regclass"
425984|52|52|5000
```

Fifty two pages of eight kilobytes, with the catalogue agreeing because analyze had just run. The planner takes the current file size and scales the catalogue row count by it, which it can only do because the method promises that a relation is a sequence of fixed size pages. A method that stored rows some other way would have to answer the same question differently.

## An update is a new row

The heap never changes a row in place.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -q -c "update t set v = v + 1 where id = 1"
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -c "select ctid, id, v from t where id = 1"
  ctid   | id | v 
---------+----+---
 (51,54) |  1 | 2
(1 row)
```

The row moved from the first page to the last one, because an update is an insert of the new version and a mark on the old one, and there was no room on page zero. The statistics view counts the two kinds.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select n_tup_upd, n_tup_hot_upd, n_tup_newpage_upd from pg_stat_user_tables where relname = 't'"
1|0|1
```

One update, none of it the optimisation that keeps the new version on the same page, and one that had to start a new page. All three of those counters are the method reporting on its own work, and a method that did update rows in place would leave them at zero.

## Sampling is a method too

`TABLESAMPLE` has its own small interface, with its own node.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tc "explain (costs off) select * from t tablesample system (10)" | grep -vE "^$" | sed -E "s/^ //"
Sample Scan on t
  Sampling: system ('10'::real)
```

The two methods that ship read the table in two different ways, and asking each for a tenth of the same table gives two different answers.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select count(*) as system_ten_percent from t tablesample system (10) repeatable (42)"
485
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select count(*) as bernoulli_ten_percent from t tablesample bernoulli (10) repeatable (42)"
538
```

The first reads whole pages at random, so its answer is a multiple of the rows that happen to be on the pages it took. The second decides per row, so its answer is closer to the fraction asked for and costs a full scan. Both of them are functions in the catalogue, and the type they return is what makes them sampling methods.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select proname, prorettype::regtype as returns from pg_proc where proname in ('system', 'bernoulli') and pronamespace = 'pg_catalog'::regnamespace order by proname"
bernoulli|tsm_handler
system|tsm_handler
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select * from t tablesample nosuchmethod (10)"
ERROR:  tablesample method nosuchmethod does not exist
LINE 1: select * from t tablesample nosuchmethod (10)
                                    ^
```

A sampling method is therefore the same pattern as an access method one size down: a handler function whose return type declares what it implements, looked up by name when a statement mentions it.

## Vacuum, freezing and the visibility map

Vacuum is a method callback, and what it reports is the method talking about its own pages.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -q -c "vacuum (verbose) t" 2>&1 | grep -E "^INFO|removable|frozen" | head -4
INFO:  vacuuming "postgres.public.t"
INFO:  finished vacuuming "postgres.public.t": index scans: 1
tuples: 0 removed, 5000 remain, 0 are dead but not yet removable
removable cutoff: 762, which was 0 XIDs old when operation ended
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select relallvisible, relpages, relfrozenxid::text = '0' as frozen_is_zero from pg_class where oid = 't'::regclass"
52|52|f
```

Every page is now known to hold only rows visible to everybody, which is what buys index only scans, and the frozen horizon of the table is no longer zero. None of those three things are properties of a plan. They are the heap keeping two maps beside the table and telling the server what is in them, and a method that kept no such maps would simply not offer the scans that depend on them.

## Rewrites

Changing the method of a table means rewriting every row through the new one, so the server treats it as a rewrite. Unless there is nothing to change.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select relfilenode as before_rewrite from pg_class where oid = 't'::regclass"
16384
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -q -c "alter table t set access method heap"
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select relfilenode as after_setting_the_same_method from pg_class where oid = 't'::regclass"
16384
```

The file node is the same number, so no rewrite happened: setting the method a table already has is a no operation in this version. A real rewrite does change it.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -q -c "vacuum full t"
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select relfilenode as after_a_rewrite, (select count(*) from t) as rows_after from pg_class where oid = 't'::regclass"
16396|5000
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select amname from pg_am a join pg_class c on c.relam = a.oid where c.oid = 't'::regclass"
heap
```

The rows are all there and the method is still the heap. That is the shape of a conversion between methods: a new file written through the target method, the catalogue pointed at it, and the old file dropped at commit, which is also why it needs an exclusive lock and twice the space.

## What else carries a method

Not every relation has one.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select count(*) as toast_tables, (select count(*) from pg_class where relkind = 'S' and relam <> 0) as sequences_with_a_method from pg_class where relkind = 't'"
40|0
```

Forty toast tables, each of them a heap with a method of its own, and no sequence with a method at all. A partitioned table is the other case.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -q -c "create table p (id int, part int) partition by range (part)" -c "create table p1 partition of p for values from (0) to (10)"
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select relname, relkind, relam from pg_class where relname in ('p', 'p1') order by relname"
p|p|0
p1|r|2
```

The partition is an ordinary relation with the heap method, and the partitioned table has none, because it holds no rows. The method of a partition is per partition, which is what makes a mixed hierarchy possible at all. For an ordinary scan the plan says nothing about the method.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tc "explain (costs off) select count(*) from t" | grep -vE "^$" | sed -E "s/^ //"
Aggregate
  ->  Seq Scan on t
```

That is the point of the interface. The node is named for what it does rather than for how the rows are stored, and the same node would drive a different method without the planner knowing.

## The handler, and the two kinds

There is exactly one function in this build whose name says it is a table method handler.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select count(*) as functions_named_after_the_handler from pg_proc where proname like '%tableam%' or proname = 'heap_tableam_handler'"
1
```

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select amname, amhandler::regproc::text as handler, (select prorettype::regtype::text from pg_proc where oid = amhandler) as handler_returns from pg_am where amtype = 't'"
heap|heap_tableam_handler|table_am_handler
```

The return type is the whole declaration. A function returning that type is a table method handler, a function returning the index one is an index method handler, and the catalogue checks the type when the method is created, which is why the attempt with an ordinary function failed earlier.

```console runnable
$ psql -w -X -h /home/learner/lab/tam -p 5601 -d postgres -tAc "select count(*) as index_handlers_returning_the_index_type from pg_am a join pg_proc p on p.oid = a.amhandler where p.prorettype = 'index_am_handler'::regtype"
6
```

Six of them, one per index method, which is the same census as the first reading of the lesson arrived at from the other side. The two interfaces are separate, they have different callbacks and different numbers of implementations, and the next lesson walks the index one callback by callback. For how the methods themselves are built, [[physical-storage]] has the heap page layout, and [[mvcc-and-vacuum]] has what vacuum does with it.

## MySQL

Pluggable storage is the oldest idea in that engine, and the catalogue lists the engines with what each one supports.

```console runnable
$ mysql learner -N -e "select concat(engine, ' ', support, ' ', coalesce(transactions, 'null'), ' ', coalesce(xa, 'null'), ' ', coalesce(savepoints, 'null')) from information_schema.engines order by engine"
ARCHIVE YES NO NO NO
BLACKHOLE YES NO NO NO
CSV YES NO NO NO
FEDERATED NO null null null
InnoDB DEFAULT YES YES YES
MEMORY YES NO NO NO
MRG_MYISAM YES NO NO NO
MyISAM YES NO NO NO
ndbcluster NO null null null
ndbinfo NO null null null
PERFORMANCE_SCHEMA YES NO NO NO
```

Eleven engines, three of them compiled in and switched off, and the capability columns are the interface described in data: whether an engine has transactions, whether it joins a distributed transaction, whether it has savepoints. The engine is chosen per table.

```console runnable
$ mysql learner -e "create table eng_m (id int primary key, v int) engine = MyISAM" 2>&1; mysql learner -N -e "select concat(table_name, ' ', engine, ' ', row_format) from information_schema.tables where table_schema = 'learner' and table_name = 'eng_m'"
eng_m MyISAM Fixed
```

A fixed row format, no transactions, and a table that works. Some engines refuse definitions the default one accepts.

```console runnable
$ mysql learner -e "create table eng_c (id int, v int) engine = CSV" 2>&1 | head -1
ERROR 1178 (42000) at line 1: The storage engine for the table doesn't support nullable columns
```

```console runnable
$ mysql learner -N -e "create table eng_c (id int not null, v int not null) engine = CSV; select concat(table_name, ' ', engine) from information_schema.tables where table_schema = 'learner' and table_name = 'eng_c'"
eng_c CSV
```

That refusal is the interface being honest: a CSV file has no way to represent a null, so the engine declines the column rather than pretending. An engine that is not there is a name that does not resolve, exactly as in this server.

```console runnable
$ mysql learner -e "create table eng_x (id int) engine = NoSuchEngine" 2>&1 | head -2
ERROR 1286 (42000) at line 1: Unknown storage engine 'NoSuchEngine'
```

```console runnable
$ mysql learner -N -e "select concat('default engine ', @@default_storage_engine); select concat('engines off ', count(*)) from information_schema.engines where support = 'NO'"
default engine InnoDB
engines off 3
```

```console runnable
$ mysql learner -e "drop table if exists eng_m, eng_c" 2>&1; mysql learner -N -e "select concat('learner tables left ', count(*)) from information_schema.tables where table_schema = 'learner'"
learner tables left 0
```

So the engine is the unit of storage there, the server asks it for rows through a handler with a fixed set of methods, and the optimiser reads its statistics. What that engine does not have is the other half of what this lesson has been reading: there is no catalogue of handlers to inspect, no way to register a second name for an existing engine, and no dependency recorded from a table to its engine that would stop you unloading it.

## SQLite

One file and one writer mean there is nothing to pluck out and replace. The storage is the file format, and the only pluggable thing is the virtual table.

```console runnable
$ cd /home/learner/lab/tam && rm -f tam.db && stdbuf -oL sqlite3 tam.db "create table t (id integer primary key, v int)" "insert into t select value, value % 10 from generate_series(1, 100)" "select count(*) as the_rows from t" "select name, type from sqlite_master order by name"
100
t|table
```

A virtual table module is the nearest thing to an access method there: a structure of callbacks that answers the same questions a scan asks, with its own storage or none at all.

```console runnable
$ cd /home/learner/lab/tam && stdbuf -oL sqlite3 tam.db "create virtual table ser using fts5(a)" "select count(*) as objects_the_module_made from sqlite_master where name like 'ser%'" "select name, type, sql from sqlite_master where name = 'ser'"
6
ser|table|CREATE VIRTUAL TABLE ser using fts5(a)
```

Six objects, five of which are the module keeping its data in ordinary tables, and the row in the schema holds the create statement rather than a column list, because the module decides what the columns are. Some modules need no table at all.

```console runnable
$ cd /home/learner/lab/tam && stdbuf -oL sqlite3 tam.db "select count(*) as rows_in_an_eponymous_module from dbstat" "select count(*) as rows_from_the_series_module from generate_series(1, 5)"
7
5
```

An eponymous module is one that can be queried by its own name without being created, which is how the statistics table and the page table and the series generator work, and it is the clearest sign that the interface is about answering a scan rather than about owning bytes.

```console runnable
$ cd /home/learner/lab/tam && stdbuf -oL sqlite3 tam.db "select count(*) as modules_compiled_in from pragma_module_list" "select group_concat(name, ' ') as named_modules from (select name from pragma_module_list where name not like 'fts%' and name not like 'rtree%' order by name)"
18
completion dbstat fsdir generate_series json_each json_tree pragma_module_list sqlite_dbpage sqlite_stmt zipfile
```

Eighteen modules compiled in. A module that is not compiled in and has not been loaded is a name that does not resolve.

```console runnable
$ cd /home/learner/lab/tam && stdbuf -oL sqlite3 tam.db "create virtual table nope using nosuchmodule" 2>&1 | head -1
Error: stepping, no such module: nosuchmodule
```

```console runnable
$ cd /home/learner/lab/tam && stdbuf -oL sqlite3 tam.db "pragma page_size" "pragma page_count" "select count(*) as compile_options_about_vtab from pragma_compile_options where compile_options like '%VTAB%' or compile_options like '%VIRTUAL%'"
4096
7
3
```

The page size and the page count are properties of the file format rather than of any module, which is the difference: the three compile options are about the virtual table interface, and none of them change how an ordinary table is stored.

## The three engines side by side

All three let somebody else answer a scan, and they draw the line in three different places. This server has a table access method, which owns the pages and the row header and visibility and vacuum and sampling, with one implementation in the tree and the whole interface visible in the catalogue, where a handler is a function whose return type declares which interface it implements and a relation depends on the method it was created with. The other server engine has the storage engine, which owns the same things plus the transaction semantics, with eleven implementations and the choice made per table, but no catalogue of handlers and no dependency. The file based engine has one storage format that is not pluggable at all, and a virtual table module that answers scans without owning the file.

What is the same in all three is which half of the system the method is. In none of them does the method choose the plan: it offers a scan and answers for rows, and everything above it, the costs and the join order and the executor, is the server's. That is why the interface can have one implementation here and eleven there without the planner differing in kind.

## Clearing up

```console runnable
$ cd /home/learner/lab/tam && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; rm -f tam.db; cd /home/learner/lab && rm -rf tam; ls /home/learner/lab; pgrep -c postgres
interview
9
[exit 0]
```

```quiz
id: q-tam-counts
question: How many table access methods and how many index access methods does a stock build have?
options:
  - text: One table method and six index methods
    correct: true
    explain: The table interface arrived later than the index one and has exactly one implementation in the tree, while the index one has six.
  - text: One of each, the heap and the B-tree
    why: There are six index methods in the catalogue, not one.
  - text: Six of each
    why: Only the index interface has six implementations.
  - text: None until an extension adds them
    why: Both interfaces have implementations compiled in.
```

```quiz
id: q-tam-default-setting
question: What does the default table access method setting do?
options:
  - text: Names the method a table gets when the statement does not say, and any session can change it
    correct: true
    explain: Its context is user, so a session can set it, and a table created afterwards gets the new default.
  - text: Changes the method of every existing table
    why: It applies to relations created afterwards and rewrites nothing.
  - text: Lists the methods the build has
    why: That is the access method catalogue, not a setting.
  - text: Can only be set at startup
    why: Its context is user rather than postmaster.
```

```quiz
id: q-tam-handler-type
question: What makes a function a table access method handler?
options:
  - text: Its return type, which the catalogue checks when the method is created
    correct: true
    explain: A function returning the table handler type implements that interface, and one returning the index handler type implements the other.
  - text: Its name, which has to end in a known suffix
    why: The name is a convention, and the check is on the type.
  - text: A flag on the function in the catalogue
    why: There is no such flag, the return type carries the declaration.
  - text: Being written in SQL rather than C
    why: A handler returns a structure of function pointers, which SQL cannot do.
```

```quiz
id: q-tam-dependency
question: Why can an access method not be dropped while a table uses it?
options:
  - text: The relation depends on the method, and the catalogue records the dependency
    correct: true
    explain: That is what makes a method safe to install and remove, because nothing can be left without an implementation.
  - text: The method is still loaded into the server process
    why: The refusal comes from the catalogue rather than from the library.
  - text: The table would have to be rewritten first
    why: The refusal happens before any rewrite is considered.
  - text: Only the heap may be dropped
    why: The heap cannot be dropped either, and the reason given is the dependency.
```

```quiz
id: q-tam-tid
question: What is a tid, and what depends on it?
options:
  - text: A page number and a line pointer, which is what every index entry stores beside its key
    correct: true
    explain: It is why an index scan is two steps, and why a condition on it gets a node of its own.
  - text: A row identifier the method assigns in insertion order
    why: It is a physical address rather than a counter.
  - text: The transaction id that inserted the row
    why: That is in the row header, and it is a different field.
  - text: A hash of the primary key
    why: A table with no primary key still has tids.
```

```quiz
id: q-tam-update
question: An update moved a row from the first page to the last. What does that tell you?
options:
  - text: An update is an insert of the new version and a mark on the old one, and there was no room on the original page
    correct: true
    explain: The statistics view counts the updates that stayed on the page separately from the ones that had to start a new one.
  - text: The table was rewritten by the update
    why: A rewrite changes the file node, and an update does not.
  - text: The row was moved by vacuum
    why: Vacuum does not move live rows, and the new address was visible immediately.
  - text: The index was updated in place
    why: The question is about the heap row rather than the index entry.
```

```quiz
id: q-tam-sampling
question: Why do the two sampling methods give different counts for a tenth of the same table?
options:
  - text: One takes whole pages at random and the other decides per row
    correct: true
    explain: The page based one is cheap and its answer is a multiple of what is on the pages it took, the row based one is closer to the fraction and costs a full scan.
  - text: One of them ignores the repeatable seed
    why: Both are repeatable, and the counts are stable per seed.
  - text: One samples the index and the other the table
    why: Neither of them reads an index.
  - text: One rounds up and the other rounds down
    why: The difference is the unit they sample, not rounding.
```

```quiz
id: q-tam-set-same-method
question: What happened when a table was set to the access method it already had?
options:
  - text: Nothing, the file node stayed the same because there was nothing to convert
    correct: true
    explain: A real conversion writes a new file through the target method and points the catalogue at it, which is visible as a new file node.
  - text: The table was rewritten anyway
    why: The file node was unchanged, so no new file was written.
  - text: The statement was refused
    why: It succeeded, it simply had no work to do.
  - text: The rows were frozen as a side effect
    why: Freezing is a vacuum operation and was not involved.
```

```quiz
id: q-tam-sqlite-eponymous
question: What is an eponymous virtual table module?
options:
  - text: One that can be queried by its own name without any table being created
    correct: true
    explain: It is how the statistics table and the page table and the series generator work, and it shows the interface is about answering a scan rather than owning bytes.
  - text: One whose name matches the file it reads
    why: The name refers to the module being its own table, not to a file.
  - text: One that creates shadow tables for its storage
    why: That is a module with storage, which is the other case.
  - text: One compiled in rather than loaded from a file
    why: Both compiled in and loaded modules can be eponymous or not.
```

## What to remember

A table access method is the interface the rest of the server uses to get rows out of a relation and put rows into one, and the heap is one implementation of it.

A stock build has one table method and six index methods, which is the asymmetry to expect: the index interface is older and has six implementations in the tree.

One setting names the method a table gets when the statement does not say, and any session can change it for the relations it creates afterwards.

A relation records the method it was created with, and the catalogue records a dependency, so the method cannot be dropped while the relation exists.

A handler is a C function whose return type declares which interface it implements, which is why an ordinary function cannot be used as one.

Registering a method takes a name and a handler, so a second name for an existing handler is a legal and completely useless access method.

The method owns row addressing, and in the heap a row is addressed by page and line pointer, which is why an index entry is a key and a tid.

The method owns visibility: the inserting and deleting transaction ids are in the row header, and the method decides what they mean.

The method answers for size in pages, which is what lets the planner scale a catalogue row count by the current file size.

An update in the heap is an insert of the new version and a mark on the old one, and the statistics view counts separately the ones that stayed on their page.

Sampling is a smaller interface of the same shape, where a method is a function whose return type says so, looked up by name when a statement mentions it.

Vacuum and freezing and the visibility map are the method keeping maps beside the table, which is why a never vacuumed table loses index only scans.

Converting a table to another method is a rewrite, visible as a new file node, and setting the method a table already has does nothing at all.

A partitioned table has no method because it holds no rows, while each partition has its own, which is what makes a mixed hierarchy possible.

In MySQL the engine is the unit of storage and is chosen per table, with capabilities listed in the catalogue, but there is no handler catalogue and no dependency from a table to its engine.

In SQLite the file format is not pluggable and the virtual table module is the nearest thing to an access method, with its own storage, or none at all when it is eponymous.

In all three the method answers for rows and never chooses the plan, which is why the number of implementations differs without the planner differing in kind.

## Practical tasks

```task
id: p-tam-the-methods-a-build-has
title: "The methods a build has, and the one a table was created with"
folder: /home/learner/lab/tam-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tam-t1
  cd /home/learner/lab/tam-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f methods.txt created.txt registered.txt addressing.txt initdb.log lab.log tam3.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5602 with its socket in this folder, no log line prefix and autovacuum off, start it, make `t` of five thousand rows with a primary key and an integer column of a hundred values and a text column of forty characters using the heap method, analyze it, and stop the cluster and remove the directory at the end.
  2. Record in `methods.txt` the port and the rows, then how many table and index methods the build has, then every method with its kind and handler, and the setting that names the default.
  3. Record in `created.txt` the method of the table and of its index, then the refusal a method that does not exist gets, then the table method with its handler and what that handler returns, and how many handlers return the index type.
  4. Record in `registered.txt` the refusal a missing handler function gets, then a method of your own registered with the heap handler with the table methods afterwards, then a table created with it and its method and rows, then the refusal dropping the method gets while that table exists, and how many table methods are left once both are dropped. Record in `addressing.txt` the tid of the first three rows, then the plan a condition on a tid gets, then whether the inserting id is zero beside the deleting id and the command id of one row, and the size in bytes and pages with the catalogue page count and row count.
hints:
  - 'A method of your own needs a handler that exists, and the only handlers here are the ones compiled into the server'
  - 'The handler of the heap is a function in the catalogue, so its name can be written in the statement that registers a second method'
  - 'Dropping a method while a table uses it is refused, so read the refusal before dropping the table'
  - 'A tid is printed as a page and a line pointer, and it has to be quoted when it goes into a condition'
solution: |
  cd /home/learner/lab/tam-t1
  W=/home/learner/lab/tam-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5602" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5602 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5602 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, pad text) using heap"
  $Q -q -c "insert into t select i, i % 100, repeat('x', 40) from generate_series(1, 5000) as i"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> methods.txt
  $Q -tAc "select count(*) filter (where amtype = 't') as table_methods, count(*) filter (where amtype = 'i') as index_methods from pg_am" >> methods.txt
  $Q -tAc "select amname, amtype, amhandler::regproc as handler from pg_am order by amtype, amname" >> methods.txt
  $Q -tAc "select name, setting, context from pg_settings where name like '%table_access%'" >> methods.txt
  $Q -tAc "select c.relname, c.relkind, coalesce(a.amname, 'none') as access_method from pg_class c left join pg_am a on a.oid = c.relam where c.relname in ('t', 't_pkey') order by c.relname" >> created.txt
  $Q -tAc "create table nope (id int) using nosuchthing" >> created.txt 2>&1
  $Q -tAc "select amname, amhandler::regproc::text as handler, (select prorettype::regtype::text from pg_proc where oid = amhandler) as handler_returns from pg_am where amtype = 't'" >> created.txt
  $Q -tAc "select count(*) as index_handlers from pg_am a join pg_proc p on p.oid = a.amhandler where p.prorettype = 'index_am_handler'::regtype" >> created.txt
  $Q -tAc "create access method myheap type table handler nosuchfunc" >> registered.txt 2>&1
  $Q -tAc "create access method myheap type table handler heap_tableam_handler" >> registered.txt 2>&1
  $Q -tAc "select amname from pg_am where amtype = 't' order by amname" >> registered.txt
  $Q -q -c "create table u (id int) using myheap" -c "insert into u values (1), (2)"
  $Q -tAc "select c.relname, a.amname, (select count(*) from u) as rows_in_u from pg_class c join pg_am a on a.oid = c.relam where c.relname = 'u'" >> registered.txt
  $Q -tAc "drop access method myheap" >> registered.txt 2>&1
  $Q -q -c "drop table u" -c "drop access method myheap"
  $Q -tAc "select count(*) as table_methods_left from pg_am where amtype = 't'" >> registered.txt
  $Q -tAc "select ctid::text, id, v from t where id <= 3 order by id" >> addressing.txt
  $Q -tc "explain (costs off) select id from t where ctid = '(0,1)'" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> addressing.txt
  $Q -tAc "select xmin::text = '0' as xmin_is_zero, xmax::text as xmax, cmin::text as cmin from t where id = 1" >> addressing.txt
  $Q -tAc "select pg_relation_size('t') as bytes, (pg_relation_size('t') / current_setting('block_size')::int) as pages, relpages, reltuples::bigint from pg_class where oid = 't'::regclass" >> addressing.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the methods the build has"
    run: cd /home/learner/lab/tam-t1 && test -s methods.txt && cat methods.txt
    expect: |
      5602|5000
      1|6
      brin|i|brinhandler
      btree|i|bthandler
      gin|i|ginhandler
      gist|i|gisthandler
      hash|i|hashhandler
      spgist|i|spghandler
      heap|t|heap_tableam_handler
      default_table_access_method|heap|user
  - name: "the method a table was created with"
    run: cd /home/learner/lab/tam-t1 && test -s created.txt && cat created.txt
    expect: |
      t|r|heap
      t_pkey|i|btree
      ERROR:  access method "nosuchthing" does not exist
      heap|heap_tableam_handler|table_am_handler
      6
  - name: "a method of your own and the dependency on it"
    run: cd /home/learner/lab/tam-t1 && test -s registered.txt && cat registered.txt
    expect: |
      ERROR:  function nosuchfunc(internal) does not exist
      CREATE ACCESS METHOD
      heap
      myheap
      u|myheap|2
      ERROR:  cannot drop access method myheap because other objects depend on it
      DETAIL:  table u depends on access method myheap
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      1
  - name: "how a row is addressed"
    run: cd /home/learner/lab/tam-t1 && test -s addressing.txt && cat addressing.txt
    expect: |
      (0,1)|1|1
      (0,2)|2|2
      (0,3)|3|3
      Tid Scan on t
        TID Cond: (ctid = '(0,1)'::tid)
      f|0|0
      425984|52|52|5000
```
```task
id: p-tam-what-the-method-answers-for
title: "What the method answers for"
folder: /home/learner/lab/tam-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tam-t2
  cd /home/learner/lab/tam-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f rows.txt update.txt sampling.txt vacuum.txt initdb.log lab.log tam3.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5603 the same way, with the same table, and stop it and remove the directory at the end.
  2. Record in `rows.txt` the port and the rows, then the tid of the first three rows, then the plan a condition on a tid gets, and the size in bytes and pages with the catalogue page count.
  3. Record in `update.txt` where the row with the first key is after one update of it with its value, then the three update counters the statistics view keeps, and whether the deleting id of the new version is zero.
  4. Record in `sampling.txt` the plan a system sample gets, then the rows a tenth of the table gives with each of the two methods at a fixed seed, then the two methods with what their functions return, and the refusal a sampling method that does not exist gets. Record in `vacuum.txt` the informational lines of a verbose vacuum with the cutoff and usage lines removed, then the all visible and total pages with whether the frozen horizon is zero, then the plan a count gets, and the plan a range over the key gets.
hints:
  - 'One update of one row is enough, and the counters are in the statistics view rather than in the plan'
  - 'The sampling counts are only stable with the repeatable clause, so give the same seed both times'
  - 'A verbose vacuum writes several kinds of line, so keep the informational ones and drop the ones that carry timings and cutoffs'
  - 'The range over the key is there to show which scan the visibility map makes possible after the vacuum'
solution: |
  cd /home/learner/lab/tam-t2
  W=/home/learner/lab/tam-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5603" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5603 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5603 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, pad text) using heap"
  $Q -q -c "insert into t select i, i % 100, repeat('x', 40) from generate_series(1, 5000) as i"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> rows.txt
  $Q -tAc "select ctid::text, id, v from t where id <= 3 order by id" >> rows.txt
  $Q -tc "explain (costs off) select id from t where ctid = '(0,1)'" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> rows.txt
  $Q -tAc "select pg_relation_size('t') as bytes, (pg_relation_size('t') / current_setting('block_size')::int) as pages, relpages from pg_class where oid = 't'::regclass" >> rows.txt
  $Q -q -c "update t set v = v + 1 where id = 1"
  $Q -tAc "select ctid::text as where_the_row_is_now, id, v from t where id = 1" >> update.txt
  $Q -tAc "select n_tup_upd, n_tup_hot_upd, n_tup_newpage_upd from pg_stat_user_tables where relname = 't'" >> update.txt
  $Q -tAc "select xmax::text = '0' as xmax_is_zero from t where id = 1" >> update.txt
  $Q -tc "explain (costs off) select * from t tablesample system (10)" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> sampling.txt
  $Q -tAc "select count(*) as system_ten_percent from t tablesample system (10) repeatable (42)" >> sampling.txt
  $Q -tAc "select count(*) as bernoulli_ten_percent from t tablesample bernoulli (10) repeatable (42)" >> sampling.txt
  $Q -tAc "select proname, prorettype::regtype as returns from pg_proc where proname in ('system', 'bernoulli') and pronamespace = 'pg_catalog'::regnamespace order by proname" >> sampling.txt
  $Q -tAc "select * from t tablesample nosuchmethod (10)" >> sampling.txt 2>&1
  $Q -q -c "vacuum (verbose) t" 2>&1 | grep -E "^INFO" >> vacuum.txt
  $Q -tAc "select relallvisible, relpages, relfrozenxid::text = '0' as frozen_is_zero from pg_class where oid = 't'::regclass" >> vacuum.txt
  $Q -tc "explain (costs off) select count(*) from t" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> vacuum.txt
  $Q -tc "explain (costs off) select id from t where id between 1 and 100" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> vacuum.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "rows and their addresses"
    run: cd /home/learner/lab/tam-t2 && test -s rows.txt && cat rows.txt
    expect: |
      5603|5000
      (0,1)|1|1
      (0,2)|2|2
      (0,3)|3|3
      Tid Scan on t
        TID Cond: (ctid = '(0,1)'::tid)
      425984|52|52
  - name: "what an update did"
    run: cd /home/learner/lab/tam-t2 && test -s update.txt && cat update.txt
    expect: |
      (51,54)|1|2
      1|0|1
      t
  - name: "the two sampling methods"
    run: cd /home/learner/lab/tam-t2 && test -s sampling.txt && cat sampling.txt
    expect: |
      Sample Scan on t
        Sampling: system ('10'::real)
      485
      538
      bernoulli|tsm_handler
      system|tsm_handler
      ERROR:  tablesample method nosuchmethod does not exist
      LINE 1: select * from t tablesample nosuchmethod (10)
                                          ^
  - name: "what vacuum left behind"
    run: cd /home/learner/lab/tam-t2 && test -s vacuum.txt && cat vacuum.txt
    expect: |
      INFO:  vacuuming "postgres.public.t"
      INFO:  finished vacuuming "postgres.public.t": index scans: 1
      INFO:  vacuuming "postgres.pg_toast.pg_toast_16384"
      INFO:  finished vacuuming "postgres.pg_toast.pg_toast_16384": index scans: 0
      52|52|f
      Aggregate
        ->  Seq Scan on t
      Index Only Scan using t_pkey on t
        Index Cond: ((id >= 1) AND (id <= 100))
```
```task
id: p-tam-rewrites-and-the-other-engines
title: "Rewrites, and storage in the other engines"
folder: /home/learner/lab/tam-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/tam-t3
  cd /home/learner/lab/tam-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f rewrite.txt relations.txt mysql.txt sqlite.txt initdb.log lab.log tam3.db
goal: |
  1. Build a cluster of your own in `pgd` on port 5604 the same way, with the same table, and stop it and remove the directory at the end.
  2. Record in `rewrite.txt` the port and the rows, then the file node before any change, then the file node after setting the method the table already has, then the file node and the rows after a full vacuum, and the method the table has at the end.
  3. Record in `relations.txt` how many toast tables there are and how many sequences have a method, then a partitioned table and one partition with their kinds and method numbers, then how many of the table and the partition have the heap method, and how many functions are named after the heap handler.
  4. Record in `mysql.txt` every engine of the other server engine with its support and its transaction and distributed transaction and savepoint columns, then a table created with the oldest engine with its engine and row format, then the refusal a nullable column gets from the file based engine and the table the same definition without nulls creates, then the refusal an engine that does not exist gets, then the default engine and how many engines are off, and the tables left once yours are dropped. Record in `sqlite.txt` a table of a hundred rows with its rows and schema, then what one full text virtual table created with the row the schema holds for it, then the rows an eponymous module and a series module return, then how many modules are compiled in, then the refusal a module that does not exist gets, and the page size and page count with how many compile options are about the virtual table interface.
hints:
  - 'The file node is a number in the catalogue, so read it before and after each operation rather than comparing files'
  - 'Setting the method a table already has is allowed and does nothing, which is the reading rather than a mistake'
  - 'The file based engine of the other server cannot store a null, so the first definition has to be refused before the second one works'
  - 'Drop the tables you create in the other engine, and remove the SQLite file, so that running the task twice gives the same files'
solution: |
  cd /home/learner/lab/tam-t3
  W=/home/learner/lab/tam-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5604" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5604 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5604 -d postgres"
  $Q -q -c "create table t (id int primary key, v int, pad text) using heap"
  $Q -q -c "insert into t select i, i % 100, repeat('x', 40) from generate_series(1, 5000) as i"
  $Q -q -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as rows_in_t" >> rewrite.txt
  $Q -tAc "select relfilenode as before_any_change from pg_class where oid = 't'::regclass" >> rewrite.txt
  $Q -q -c "alter table t set access method heap"
  $Q -tAc "select relfilenode as after_setting_the_same_method from pg_class where oid = 't'::regclass" >> rewrite.txt
  $Q -q -c "vacuum full t"
  $Q -tAc "select relfilenode as after_a_rewrite, (select count(*) from t) as rows_after from pg_class where oid = 't'::regclass" >> rewrite.txt
  $Q -tAc "select amname from pg_am a join pg_class c on c.relam = a.oid where c.oid = 't'::regclass" >> rewrite.txt
  $Q -tAc "select count(*) as toast_tables, (select count(*) from pg_class where relkind = 'S' and relam <> 0) as sequences_with_a_method from pg_class where relkind = 't'" >> relations.txt
  $Q -q -c "create table p (id int, part int) partition by range (part)" -c "create table p1 partition of p for values from (0) to (10)"
  $Q -tAc "select relname, relkind, relam from pg_class where relname in ('p', 'p1') order by relname" >> relations.txt
  $Q -tAc "select count(*) as relations_with_the_heap_method from pg_class c join pg_am a on a.oid = c.relam where a.amname = 'heap' and c.relname in ('t', 'p1')" >> relations.txt
  $Q -tAc "select count(*) as functions_named_after_the_handler from pg_proc where proname = 'heap_tableam_handler'" >> relations.txt
  mysql learner -N -e "select concat(engine, ' ', support, ' ', coalesce(transactions, 'null'), ' ', coalesce(xa, 'null'), ' ', coalesce(savepoints, 'null')) from information_schema.engines order by engine" >> mysql.txt
  mysql learner -N -e "create table eng_m (id int primary key, v int) engine = MyISAM; select concat(table_name, ' ', engine, ' ', row_format) from information_schema.tables where table_schema = 'learner' and table_name = 'eng_m'" >> mysql.txt
  mysql learner -e "create table eng_c (id int, v int) engine = CSV" >> mysql.txt 2>&1
  mysql learner -N -e "create table eng_c (id int not null, v int not null) engine = CSV; select concat(table_name, ' ', engine) from information_schema.tables where table_schema = 'learner' and table_name = 'eng_c'" >> mysql.txt
  mysql learner -e "create table eng_x (id int) engine = NoSuchEngine" >> mysql.txt 2>&1
  mysql learner -N -e "select concat('default engine ', @@default_storage_engine); select concat('engines off ', count(*)) from information_schema.engines where support = 'NO'" >> mysql.txt
  mysql learner -e "drop table if exists eng_m, eng_c"
  mysql learner -N -e "select concat('learner tables left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f tam3.db
  stdbuf -oL sqlite3 tam3.db "create table t (id integer primary key, v int)" "insert into t select value, value % 10 from generate_series(1, 100)" "select count(*) as the_rows from t" "select name, type from sqlite_master order by name" >> sqlite.txt
  stdbuf -oL sqlite3 tam3.db "create virtual table ser using fts5(a)" "select count(*) as objects_the_module_made from sqlite_master where name like 'ser%'" "select name, type, sql from sqlite_master where name = 'ser'" >> sqlite.txt
  stdbuf -oL sqlite3 tam3.db "select count(*) as rows_in_an_eponymous_module from dbstat" "select count(*) as rows_from_the_series_module from generate_series(1, 5)" >> sqlite.txt
  stdbuf -oL sqlite3 tam3.db "select count(*) as modules_compiled_in from pragma_module_list" >> sqlite.txt
  stdbuf -oL sqlite3 tam3.db "create virtual table nope using nosuchmodule" >> sqlite.txt 2>&1
  stdbuf -oL sqlite3 tam3.db "pragma page_size" "pragma page_count" "select count(*) as compile_options_about_vtab from pragma_compile_options where compile_options like '%VTAB%' or compile_options like '%VIRTUAL%'" >> sqlite.txt
  rm -f tam3.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "a rewrite and a no operation"
    run: cd /home/learner/lab/tam-t3 && test -s rewrite.txt && cat rewrite.txt
    expect: |
      5604|5000
      16384
      16384
      16392|5000
      heap
  - name: "what else carries a method"
    run: cd /home/learner/lab/tam-t3 && test -s relations.txt && cat relations.txt
    expect: |
      40|0
      p|p|0
      p1|r|2
      2
      1
  - name: "the engines of the other server"
    run: cd /home/learner/lab/tam-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      ARCHIVE YES NO NO NO
      BLACKHOLE YES NO NO NO
      CSV YES NO NO NO
      FEDERATED NO null null null
      InnoDB DEFAULT YES YES YES
      MEMORY YES NO NO NO
      MRG_MYISAM YES NO NO NO
      MyISAM YES NO NO NO
      ndbcluster NO null null null
      ndbinfo NO null null null
      PERFORMANCE_SCHEMA YES NO NO NO
      eng_m MyISAM Fixed
      ERROR 1178 (42000) at line 1: The storage engine for the table doesn't support nullable columns
      eng_c CSV
      ERROR 1286 (42000) at line 1: Unknown storage engine 'NoSuchEngine'
      default engine InnoDB
      engines off 3
      learner tables left 0
  - name: "the virtual table modules"
    run: cd /home/learner/lab/tam-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      100
      t|table
      6
      ser|table|CREATE VIRTUAL TABLE ser using fts5(a)
      7
      5
      18
      Error: stepping, no such module: nosuchmodule
      4096
      7
      3
```