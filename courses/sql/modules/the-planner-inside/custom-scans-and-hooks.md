---
id: custom-scans-and-hooks
title: "Custom scans and planner hooks"
objective: "Name what a custom scan provider and a planner hook can replace, and when an extension should."
objectives:
  - "Say what a hook is, where a module is loaded from, and which of the three preload settings to use."
  - "Watch a module add settings, EXPLAIN options and a plan node to a running server."
  - "Read a Foreign Scan node and the remote statement a wrapper pushed down."
  - "Say which extension points the other two engines offer instead."
---

Everything in the previous five lessons was the server's own code. This lesson is about the places where that code calls out to somebody else's.

There are two kinds of extension point, and they are easy to confuse. A hook is a function pointer in the server that a loaded module can overwrite, keeping the old value and calling it in turn, so that several modules chain. The planner hook, the executor hooks, the password check, the client authentication and about forty others work this way. They are not catalogued anywhere; the only authoritative list is the source, and a module that uses one has to be loaded into the server process rather than created with a statement.

A custom scan provider is the other kind: a registered implementation of a plan node, which the planner considers as a path like any other and the executor drives through the same protocol as a sequential scan. Foreign data wrappers are the version of this that ships with the server, and reading one is the practical way to see what the interface can do.

What makes the difference matter is that the first kind can change behaviour you did not ask to change, and the second kind cannot. A hook sees every statement. A custom scan sees only the relations it was asked about.

## The lab

A cluster of our own, and a table to plan against.

```console runnable
$ cd /home/learner/lab && rm -rf cs && mkdir -p cs && cd /home/learner/lab/cs && W=/home/learner/lab/cs && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5592" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5592 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5592 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('server_version_num') as the_version"
5592|180006
```

```console runnable
$ $Q -q -c "create table big (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into big select i, i % 100, 'row ' || i from generate_series(1, 20000) as i" -c "create index big_v on big (v)" -c "analyze big" && $Q -tAc "select count(*) as rows_in_big from big"
20000
```

## Where a module comes from

Three settings load a library, and they differ in who may set them and when.

```console runnable
$ $Q -tAc "select name, setting, context from pg_settings where name like '%preload%' order by name"
local_preload_libraries||user
session_preload_libraries||superuser
shared_preload_libraries||postmaster
```

All three are empty by default. The first is read once by the postmaster at startup, which is why its context is postmaster and why it cannot be changed in a session. The second is read when a session starts, which means a new connection picks it up without a restart. The third is the only one an ordinary user may set, and it is restricted to a small list of libraries for exactly that reason.

```console runnable
$ ls /usr/lib/postgresql/18/lib/*.so | wc -l | tr -d ' '; ls /usr/share/postgresql/18/extension/*.control | wc -l | tr -d ' '
91
60
```

Ninety one loadable libraries ship with this build, and sixty of them have a control file. A control file is what makes a library an extension, which is to say something you create with a statement and that owns catalogue objects, as [[extensions]] described from the outside.

```console runnable
$ for M in auto_explain passwordcheck pg_overexplain pg_stat_statements file_fdw postgres_fdw bloom; do printf '%s module %s control %s\n' "$M" "$([ -f /usr/lib/postgresql/18/lib/$M.so ] && echo yes || echo no)" "$([ -f /usr/share/postgresql/18/extension/$M.control ] && echo yes || echo no)"; done
auto_explain module yes control no
passwordcheck module yes control no
pg_overexplain module yes control no
pg_stat_statements module yes control yes
file_fdw module yes control yes
postgres_fdw module yes control yes
bloom module yes control yes
```

That is the distinction in one reading. The first three have no control file at all, because there is nothing to create: they are hooks, and loading the library is the whole of the installation. The last four are extensions, and the library is loaded as a side effect of creating them.

## Loading a module into one session

```console runnable
$ $Q -tAc "select count(*) as auto_explain_settings_before_any_load from pg_settings where name like 'auto_explain%'"
0
```

No settings. The module is not loaded, so the settings it defines do not exist.

```console runnable
$ $Q -tA -c "load 'auto_explain'" -c "select count(*) as auto_explain_settings_once_it_is_loaded from pg_settings where name like 'auto_explain%'" -c "select name, setting from pg_settings where name like 'auto_explain%' order by name limit 4"
LOAD
13
auto_explain.log_analyze|off
auto_explain.log_buffers|off
auto_explain.log_format|text
auto_explain.log_level|log
```

Thirteen settings appeared in the middle of a session, because a module's loader registers them when the library is loaded. Nothing was created, nothing was written to the catalogue, and the statement that did it is not DDL.

```console runnable
$ $Q -tAc "select count(*) as auto_explain_settings_in_the_next_session from pg_settings where name like 'auto_explain%'"
0
```

And they are gone in the next session, because the library was loaded into one backend process. That is the whole of what LOAD does, and it is why a hook that has to see every statement in the cluster cannot be installed this way.

```console runnable
$ $Q -tAc "select name, context, short_desc from pg_settings where name = 'shared_preload_libraries'"
shared_preload_libraries|postmaster|Lists shared libraries to preload into server.
```

```console runnable
$ $Q -tAc "set shared_preload_libraries = 'passwordcheck'" 2>&1 | head -2
ERROR:  parameter "shared_preload_libraries" cannot be changed without restarting the server
```

The setting that loads libraries into the postmaster refuses to be set at all without a restart, which is the server telling you that the thing you are asking for happens before your session existed.

## A hook that changes EXPLAIN

```console runnable
$ $Q -tc "explain (debug, costs off) select count(*) from big" 2>&1 | head -2
ERROR:  unrecognized EXPLAIN option "debug"
LINE 1: explain (debug, costs off) select count(*) from big
```

An unknown option is an error, as it should be.

```console runnable
$ $Q -tA -c "load 'pg_overexplain'" -c "explain (debug, costs off) select count(*) from big" 2>&1 | grep -vE "^$" | sed -E "s/^ //" | sed -E "s/Relation OIDs: [0-9]+/Relation OIDs: N/" | head -18
LOAD
Aggregate
 Disabled Nodes: 0
 Parallel Safe: true
 Plan Node ID: 0
 ->  Seq Scan on big
       Disabled Nodes: 0
       Parallel Safe: true
       Plan Node ID: 1
PlannedStmt:
 Command Type: select
 Flags: canSetTag
 Subplans Needing Rewind: none
 Relation OIDs: N
 Executor Parameter Types: none
 Parse Location: 0 to end
```

The same statement after loading a module, and EXPLAIN has grown an option. The extra lines per node are the fields of the plan node that the normal output does not print, and the block at the bottom is the planned statement itself: the command type, the flags, the relations it touched.

```console runnable
$ $Q -tA -c "load 'pg_overexplain'" -c "explain (range_table, costs off) select id from big where id = 7" 2>&1 | grep -vE "^$" | sed -E "s/^ //" | sed -E "s/RelationOids: [0-9]+/RelationOids: N/" | head -18
LOAD
Index Only Scan using big_pkey on big
 Index Cond: (id = 7)
 Scan RTI: 1
RTI 1 (relation, in-from-clause):
 Eref: big (id, v, pad)
 Relation: big
 Relation Kind: relation
 Relation Lock Mode: AccessShareLock
 Permission Info Index: 1
Unprunable RTIs: 1
```

Another option from the same module prints the range table, which is the list of relations the plan refers to by index. This is the thing the lesson on the stages described and could only show through a log dump; a module turned it into an EXPLAIN option.

Two things are worth taking from this. The server has an EXPLAIN hook, so output can be extended without patching anything. And the option is unknown again as soon as the module is not loaded, which means a tool that depends on it has to load it first.

## A custom scan that reads a file

The wrapper interface is the sanctioned way to add a scan.

```console runnable
$ $Q -q -c "create extension file_fdw" && printf '%s\n' "1,one" "2,two" "3,three" > /home/learner/lab/cs/rows.csv && $Q -q -c "create server files foreign data wrapper file_fdw" -c "create foreign table csv_rows (n int, label text) server files options (filename '/home/learner/lab/cs/rows.csv', format 'csv')" && $Q -tAc "select * from csv_rows order by n"
1|one
2|two
3|three
```

Three rows out of a text file, through a table that has no storage of its own.

```console runnable
$ $Q -tc "explain (verbose, costs off) select label from csv_rows where n = 2" 2>&1 | grep -vE "^$" | sed -E "s/^ //"
Foreign Scan on public.csv_rows
  Output: label
  Filter: (csv_rows.n = 2)
  Foreign File: /home/learner/lab/cs/rows.csv
```

The plan node is a Foreign Scan rather than a Seq Scan, and the line naming the file is the wrapper's own contribution to the output. The condition stayed in the server as a Filter, because a CSV file cannot evaluate anything.

```console runnable
$ $Q -tAc "select fdwname, fdwhandler::regproc as handler, fdwvalidator::regproc as validator from pg_foreign_data_wrapper order by fdwname"
file_fdw|file_fdw_handler|file_fdw_validator
```

A wrapper is two functions in the catalogue. The handler returns a structure full of function pointers, one per callback the planner and executor will use; the validator checks the options you wrote when you created the server and the table.

## A custom scan that pushes work down

The other wrapper that ships here talks to another server, which is the interesting case because the other end can do work.

```console runnable
$ $Q -q -c "create extension postgres_fdw" -c "create server loopback foreign data wrapper postgres_fdw options (host '127.0.0.1', port '5592', dbname 'postgres')" -c "create user mapping for current_user server loopback options (user 'learner')" -c "create foreign table remote_big (id int, v int, pad text) server loopback options (schema_name 'public', table_name 'big')" && $Q -tAc "select count(*) as rows_through_the_wrapper from remote_big"
20000
```

```console runnable
$ $Q -tc "explain (verbose, costs off) select v from remote_big where id = 7" 2>&1 | grep -vE "^$" | sed -E "s/^ //"
Foreign Scan on public.remote_big
  Output: v
  Remote SQL: SELECT v FROM public.big WHERE ((id = 7))
```

The condition is gone from the plan and has appeared in the statement the wrapper will send. That is the part of the interface the planner participates in: the wrapper is asked which qualifications it can evaluate itself, and the ones it claims are removed from the local plan.

```console runnable
$ $Q -tc "explain (verbose, costs off) select count(*) from remote_big where v = 7" 2>&1 | grep -vE "^$" | sed -E "s/^ //"
Foreign Scan
  Output: (count(*))
  Relations: Aggregate on (public.remote_big)
  Remote SQL: SELECT count(*) FROM public.big WHERE ((v = 7))
```

And the aggregate went too. The whole statement is now one remote statement, with the local plan reduced to a single node that receives the answer. Nothing in the local executor counts rows, because the count happened at the other end.

```console runnable
$ $Q -tc "explain (analyze, timing off, buffers off, costs off) select v from remote_big where id = 7" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //"
Foreign Scan on remote_big (actual rows=1.00 loops=1)
```

Under EXPLAIN ANALYZE a Foreign Scan reports rows and loops like any other node, which is the point of the design: once the path is chosen the executor does not care what is behind it.

```console runnable
$ $Q -tAc "select count(*) as foreign_tables from information_schema.foreign_tables" && $Q -tAc "select extname, extversion from pg_extension order by extname"
2
file_fdw|1.0
plpgsql|1.0
postgres_fdw|1.2
```

## An index method from an extension

A scan is not the only thing an extension can add.

```console runnable
$ $Q -q -c "create extension bloom" && $Q -tAc "select amname, amtype, amhandler::regproc as handler from pg_am where amname in ('btree', 'bloom') order by amname"
bloom|i|blhandler
btree|i|bthandler
```

Two index access methods, each with a handler function, and one of them arrived with an extension a moment ago. The handler is the same idea as the wrapper's: a function that returns a structure of callbacks.

```console runnable
$ $Q -q -c "create table bl (a int, b int, c int) with (autovacuum_enabled = false, parallel_workers = 0)" -c "insert into bl select i % 50, i % 7, i % 13 from generate_series(1, 5000) as i" -c "create index bl_bloom on bl using bloom (a, b, c)" -c "analyze bl" && PGOPTIONS='-c enable_seqscan=off' $Q -tc "explain (costs off) select count(*) from bl where a = 1 and c = 3" 2>&1 | grep -vE "^$" | sed -E "s/^ //"
Aggregate
  ->  Bitmap Heap Scan on bl
        Recheck Cond: ((a = 1) AND (c = 3))
        ->  Bitmap Index Scan on bl_bloom
              Index Cond: ((a = 1) AND (c = 3))
```

A plan using it. The index is a Bloom filter over three columns, which can answer an equality on any combination of them and cannot answer a range at all, so it is useless for most queries and exactly right for a wide table with unpredictable equality conditions. The point here is not the method, which [[access-method-interfaces]] takes apart, but that the planner costed a path provided by an extension and chose it.

```console runnable
$ $Q -q -c "drop table bl" -c "drop extension bloom" && $Q -tAc "select count(*) as index_methods_left_that_are_not_built_in from pg_am where amname = 'bloom'"
0
```

Dropping the extension takes the method out of the catalogue, and a plan that wanted it can no longer be built.

## Hooks that need the postmaster

Two of the three modules without a control file have to be loaded before any session exists.

```console runnable
$ cd /home/learner/lab/cs && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; printf '%s\n' "shared_preload_libraries = 'passwordcheck,pg_stat_statements'" "compute_query_id = on" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h /home/learner/lab/cs -p 5592 -q && break; sleep 1; done; psql -w -X -h /home/learner/lab/cs -p 5592 -d postgres -tAc "select current_setting('shared_preload_libraries') as loaded_at_startup"
passwordcheck,pg_stat_statements
```

```console runnable
$ $Q -tAc "create role weak1 login password 'ab'" 2>&1 | head -2
ERROR:  password is too short
DETAIL:  password must be at least "passwordcheck.min_password_length" (8) bytes long
```

```console runnable
$ $Q -tAc "create role labpass1 login password 'labpass1'" 2>&1 | head -2
ERROR:  password must not contain user name
```

```console runnable
$ $Q -tAc "create role weak3 login password 'abcdefghijk'" 2>&1 | head -2
ERROR:  password must contain both letters and nonletters
```

Three refusals from a hook that is nine lines of logic. The password check hook is called with the role name and the password, in the clear if the statement sent it in the clear, and it either returns or raises. Nothing in the catalogue records that this check exists, which is the price of the mechanism: the behaviour of CREATE ROLE now depends on a setting in a file.

```console runnable
$ $Q -q -c "create role lab1 login password 'labpass1!'" && $Q -tAc "select rolname, rolcanlogin from pg_roles where rolname = 'lab1'" && $Q -q -c "drop role lab1" && $Q -tAc "select count(*) as roles_of_mine_left from pg_roles where rolname like 'lab%' or rolname like 'weak%'"
lab1|t
0
```

A password that satisfies it is accepted, and the role is an ordinary role.

## A hook that counts statements

```console runnable
$ $Q -q -c "create extension pg_stat_statements" && $Q -tAc "select count(*) as pg_stat_statements_settings from pg_settings where name like 'pg_stat_statements%'"
5
```

```console runnable
$ $Q -q -c "select pg_stat_statements_reset()" -c "select count(*) from big where v = 1" -c "select count(*) from big where v = 2" -c "select count(*) from big where v = 3" > /dev/null 2>&1; $Q -tAc "select calls, query from pg_stat_statements where query like 'select count(*) from big where v =%'"
3|select count(*) from big where v = $1
```

Three statements that differ only in a constant are one row with three calls, because the module walks the analysed tree and replaces the constants with parameter markers. The hook it uses for that runs after parse analysis, which is the earliest point at which two statements like these are recognisably the same.

```console runnable
$ $Q -tAc "select count(distinct queryid) as distinct_query_ids, count(*) as entries from pg_stat_statements where query like 'select count(*) from big where v =%'"
1|1
```

One identifier for the three, which is the hash of that normalised tree.

## A hook that logs every plan

The module from the start of the lesson does its work in the executor.

```console runnable
$ cd /home/learner/lab/cs && printf '%s\n' "session_preload_libraries = 'auto_explain'" "auto_explain.log_min_duration = 0" "auto_explain.log_analyze = on" "auto_explain.log_timing = off" "auto_explain.log_buffers = off" >> pgd/postgresql.conf && pg_ctl -D pgd reload > /dev/null 2>&1 && sleep 1 && wc -l < lab.log | tr -d ' '
38
```

```console runnable
$ $Q -tAc "select count(*) from big where v = 7" > /dev/null 2>&1; grep -A 6 "duration:" /home/learner/lab/cs/lab.log | tail -8 | sed -E "s/duration: [0-9.]+ ms/duration: N ms/; s/rows=[0-9.]+ loops/rows=N loops/g" | sed -E "s/^\t//"
LOG:  duration: N ms  plan:
Query Text: select count(*) from big where v = 7
Aggregate  (cost=141.30..141.31 rows=1 width=8) (actual rows=N loops=1)
  ->  Bitmap Heap Scan on big  (cost=5.84..140.80 rows=200 width=0) (actual rows=N loops=1)
        Recheck Cond: (v = 7)
        Heap Blocks: exact=126
        ->  Bitmap Index Scan on big_v  (cost=0.00..5.79 rows=200 width=0) (actual rows=N loops=1)
```

Nobody asked for that. A statement ran, and because the module is loaded into every session and told to report anything slower than zero milliseconds, the executor's end hook wrote the plan to the log with the actual row counts in it.

```console runnable
$ cd /home/learner/lab/cs && grep -c "plan:" lab.log | tr -d ' '
1
```

```console runnable
$ $Q -tAc "select count(*) as settings_auto_explain_added from pg_settings where name like 'auto_explain%'"
13
```

This is the most useful module of the three in practice, the one [[monitoring]] reaches for, and the clearest example of what a hook is for. There is no way to get this behaviour out of SQL: by the time you know a statement was slow, it has finished. A hook at the end of execution is the only place the plan and the duration exist at the same time.

## MySQL

The engine on port 3306 has no hook pointers for the public. What it has instead is a plugin API with a fixed set of types.

```console runnable
$ mysql learner -N -e "select concat(plugin_type, ' ', count(*)) from information_schema.plugins group by plugin_type order by plugin_type"
AUDIT 2
AUTHENTICATION 4
DAEMON 2
FTPARSER 1
INFORMATION SCHEMA 27
STORAGE ENGINE 13
```

Six types, and the list is the extension surface. A storage engine is a plugin, an authentication method is a plugin, a full text parser is a plugin, and the information schema tables are themselves plugins.

```console runnable
$ mysql learner -N -e "select concat(plugin_name, ' ', plugin_type, ' ', plugin_status, ' ', ifnull(plugin_library, 'built in')) from information_schema.plugins where plugin_type in ('AUDIT', 'FTPARSER', 'DAEMON') order by plugin_name"
daemon_keyring_proxy_plugin DAEMON ACTIVE built in
mysqlx DAEMON ACTIVE built in
mysqlx_cache_cleaner AUDIT ACTIVE built in
ngram FTPARSER ACTIVE built in
sha2_cache_cleaner AUDIT ACTIVE built in
```

The ones that are not storage engines or information schema tables, with their libraries. Built in means compiled into the server rather than loaded from a file, which is most of them here.

```console runnable
$ mysql learner -e "show engines" | awk -F'\t' 'NR == 1 || $2 == "DEFAULT" || $1 == "CSV" || $1 == "BLACKHOLE" {print $1 " " $2}'
Engine Support
InnoDB DEFAULT
BLACKHOLE YES
CSV YES
```

```console runnable
$ mysql learner -N -e "select concat('components installed ', count(*)) from mysql.component" && mysql learner -N -e "select concat('plugin dir ', @@plugin_dir)" && mysql learner -N -e "select concat('files in it ', count(*)) from information_schema.plugins where plugin_library is not null"
components installed 0
plugin dir /usr/lib/mysql/plugin/
files in it 1
```

No components installed, one plugin loaded from a file, and a directory the server will load from. The newer of the two mechanisms, components, is the one that supplies things like password validation and query attributes; the older plugin API is what storage engines use.

```console runnable
$ mysql learner -e "install plugin nosuchthing soname 'nosuchthing.so'" 2>&1 | head -2
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/nosuchthing.so' (errno: 11 /usr/lib/mysql/plugin/nosuchthing.so: cannot open shared object file: No such file or directory)
```

A missing library is this error, and it is worth knowing because it is the error you get for a plugin that is not built for this server as well.

```console runnable
$ mysql learner -N -e "select concat('engines that can store a table ', count(*)) from information_schema.engines where support in ('YES', 'DEFAULT')" && mysql learner -N -e "select concat('and ', count(*)) from information_schema.engines where support = 'NO'"
engines that can store a table 8
and 3
```

Eight engines that can store a table and three that are compiled in but disabled. The storage engine API is the closest thing that engine has to a custom scan: an engine implements a handler with a fixed set of methods, and the optimiser asks it for rows.

## SQLite

One file, one writer, and one extension mechanism that covers everything.

```console runnable
$ rm -f cs1.db && stdbuf -oL sqlite3 cs1.db "select count(*) as modules_of_interest from pragma_module_list where name in ('fts5','fts4','rtree','dbstat','sqlite_dbpage','generate_series','json_each','json_tree')" "select group_concat(name, ' ') as the_modules from (select name from pragma_module_list where name in ('fts5','fts4','rtree','dbstat','sqlite_dbpage','generate_series','json_each','json_tree') order by name)"
8
dbstat fts4 fts5 generate_series json_each json_tree rtree sqlite_dbpage
```

A virtual table module is a C structure of callbacks, and the eight named here are all compiled into this build. Two of them are tables you have been reading all along: the statistics table and the page table are virtual tables, as are the series generator and the two JSON walkers.

```console runnable
$ stdbuf -oL sqlite3 cs1.db "create virtual table docs using fts5(title, body)" "insert into docs values ('one', 'the first document'), ('two', 'the second document'), ('three', 'a third one')" "select count(*) as rows_in_the_virtual_table from docs" "select title from docs where docs match 'second'"
3
two
```

A full text index as a virtual table, created with a statement, queried with an operator the module defines.

```console runnable
$ stdbuf -oL sqlite3 cs1.db "select group_concat(name, ' ') as what_one_virtual_table_created from (select name from sqlite_master where name like 'docs%' order by name)" "select count(*) as objects_in_the_schema from sqlite_master"
docs docs_config docs_content docs_data docs_docsize docs_idx
6
```

One create statement made six objects. The five extra ones are the module's storage, which it keeps in ordinary tables; the virtual table itself has no storage at all, exactly like a foreign table.

```console runnable
$ stdbuf -oL sqlite3 cs1.db "explain query plan select title from docs where docs match 'second'" "explain query plan select value from generate_series(1, 5)"
QUERY PLAN
`--SCAN docs VIRTUAL TABLE INDEX 0:M2
QUERY PLAN
`--SCAN generate_series VIRTUAL TABLE INDEX 3:
```

The plan names the module and the index number it chose, which is the virtual table interface in one line: the module is asked what it can do with the conditions available, it answers with a number of its own choosing, and the plan records the answer. There is no cost in the plan because the module supplies its own estimate.

```console runnable
$ stdbuf -oL sqlite3 cs1.db "create virtual table boxes using rtree(id, x0, x1)" "insert into boxes values (1, 0.0, 1.0), (2, 5.0, 6.0)" "select count(*) as rows_in_the_rtree from boxes" "select group_concat(name, ' ') as what_the_rtree_created from (select name from sqlite_master where name like 'boxes%' order by name)"
2
boxes boxes_node boxes_parent boxes_rowid
```

A different module, four objects, same mechanism.

```console runnable
$ stdbuf -oL sqlite3 cs1.db "select count(*) as functions_that_load_a_library from pragma_function_list where name like 'load_extension'" "select count(*) as compile_options_about_loading from pragma_compile_options where compile_options like '%LOAD_EXTENSION%'" "select count(*) as fts_and_rtree_compile_options from pragma_compile_options where compile_options like '%FTS%' or compile_options like '%RTREE%'"
2
1
5
```

And loading a module from a file is possible too, through one function and one compile option, which is how a build of that engine acquires the modules it was not compiled with.

## The three engines

All three let somebody else supply rows. This server has two mechanisms, a chain of function pointers that a loaded library can take over and a registered path provider that the planner costs like any other, with foreign data wrappers and index access methods as the worked examples. The other server engine has one mechanism with a fixed menu of plugin types, of which the storage engine is the one that produces rows. The file based engine has one mechanism, the virtual table, and uses it for its own introspection as well.

What is the same is the cost of the first kind. A hook sees every statement in the server, so a module that uses one changes behaviour nobody asked it to change, and the only record that it is installed is a line in a configuration file.

## Clearing up

```console runnable
$ rm -f cs1.db && cd /home/learner/lab/cs && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf cs && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" && pgrep -c postgres
tables of mine left 0
9
[exit 0]
```

The course cluster is the only thing still running.

```quiz
id: q-cs-hook-vs-scan
question: "What is the difference between a hook and a custom scan provider?"
options:
  - text: "A hook is a function pointer a loaded module overwrites and sees every statement; a custom scan provider is a path the planner costs for the relations it was asked about"
    correct: true
    explain: "That asymmetry is the whole reason to prefer the second when both would work."
  - text: "A hook is written in SQL and a custom scan in C"
    why: "Both are C. Neither can be written in SQL."
  - text: "A hook is catalogued and a custom scan is not"
    why: "The other way round. A wrapper has catalogue rows; a hook has none."
  - text: "A custom scan replaces the executor and a hook replaces the planner"
    why: "Both kinds can touch either stage. The difference is in scope, not in which stage."
```

```quiz
id: q-cs-preload
question: "Which setting loads a library into every session without restarting the server?"
options:
  - text: "session_preload_libraries, which is read when a session starts"
    correct: true
    explain: "Its context is superuser, so it can be set and reloaded, and the next connection picks it up."
  - text: "shared_preload_libraries, which is read by the postmaster"
    why: "That one needs a restart, which the server says in so many words when you try to set it."
  - text: "local_preload_libraries, which any user may set"
    why: "Any user may set it, but only for their own session and only from a restricted list."
  - text: "There is no such setting; a library always needs a restart"
    why: "Two of the three need no restart at all."
```

```quiz
id: q-cs-control-file
question: "Three of the shipped libraries have no control file. What does that tell you?"
options:
  - text: "They are not extensions, so there is nothing to create; loading the library is the whole installation"
    correct: true
    explain: "A control file is what CREATE EXTENSION reads. No control file means no catalogue objects and no statement to run."
  - text: "They are broken installs"
    why: "They work, and the lesson loads all three."
  - text: "They are deprecated"
    why: "One of them is new in this version."
  - text: "They can only be used by superusers"
    why: "Permissions are a separate matter; the control file is about whether there is anything to create."
```

```quiz
id: q-cs-load
question: "LOAD added thirteen settings mid-session and the next session had none. Why?"
options:
  - text: "The library was loaded into that one backend process, and its settings are registered by its loader"
    correct: true
    explain: "A backend is a process. Loading a library into one of them changes nothing anywhere else."
  - text: "The settings were temporary because they were not written to the configuration file"
    why: "Writing them to a file would not load the library, and loading the library is what registers them."
  - text: "The next session needed a reload to see them"
    why: "No amount of reloading registers settings for a library that session has not loaded."
  - text: "They were rolled back because the statement was not committed"
    why: "LOAD is not transactional and nothing was written to roll back."
```

```quiz
id: q-cs-explain-option
question: "An EXPLAIN option that was an error became valid after a LOAD. What does that imply about EXPLAIN?"
options:
  - text: "The server has a hook for it, so a module can add options and extra output without the core knowing"
    correct: true
    explain: "Which also means a tool depending on such an option has to load the module first, in every session."
  - text: "The option existed all along and was hidden"
    why: "It was rejected as unrecognised, which is what an unregistered option gets."
  - text: "EXPLAIN re-reads its grammar from the catalogue"
    why: "Nothing about this went through the catalogue."
  - text: "The module patched the server binary"
    why: "It registered itself with a hook. The binary is untouched."
```

```quiz
id: q-cs-pushdown
question: "A condition disappeared from the local plan and showed up in the wrapper's remote statement. Who decided that?"
options:
  - text: "The planner asked the wrapper which qualifications it could evaluate itself, and removed the ones it claimed"
    correct: true
    explain: "That negotiation is the part of the custom scan interface the planner participates in, and it is why an aggregate can go too."
  - text: "The wrapper rewrote the statement after planning"
    why: "The plan already shows the condition gone, so the decision was made during planning."
  - text: "The executor sent the condition because it could not evaluate it"
    why: "It could evaluate it. The point is that it did not have to."
  - text: "The remote server asked for it"
    why: "The remote server knows nothing until it receives a statement."
```

```quiz
id: q-cs-password-hook
question: "Nothing in the catalogue records that the password check exists. What follows?"
options:
  - text: "The behaviour of CREATE ROLE now depends on a line in a configuration file, which is the price of the mechanism"
    correct: true
    explain: "A hook is invisible from SQL. That is exactly why a custom scan is preferable whenever it would do."
  - text: "The check can be bypassed by any user"
    why: "It is called for every password change. Invisible is not optional."
  - text: "The check only applies to new sessions"
    why: "It applies wherever a password is set, because the hook is in the postmaster's loaded code."
  - text: "The catalogue is out of date and needs a vacuum"
    why: "There is no catalogue row to be out of date."
```

```quiz
id: q-cs-auto-explain
question: "Why can a module log a plan with its real row counts when SQL cannot?"
options:
  - text: "A hook at the end of execution is the one place where the plan and the duration both exist"
    correct: true
    explain: "By the time a statement is known to be slow it has finished, so nothing you could have written in advance would have asked for its plan."
  - text: "The module runs EXPLAIN ANALYZE on the statement a second time"
    why: "Running it again would be a different execution with different numbers."
  - text: "The server keeps every plan in shared memory"
    why: "It does not, and the logged plan came from the executor that just finished."
  - text: "It reads the plan from the statistics extension"
    why: "That extension stores no plans."
```

```quiz
id: q-cs-virtual-table
question: "What does SQLite's plan line naming a module and an index number tell you?"
options:
  - text: "The module was asked what it could do with the available conditions and answered with a number of its own choosing"
    correct: true
    explain: "The number is meaningful only to the module, which is why the plan prints it raw and gives no cost."
  - text: "The number is the index the module used from the schema"
    why: "A virtual table has no indexes in the schema; its shadow tables are its own business."
  - text: "The number is the module's position in the module list"
    why: "It is per statement, chosen by the module for that set of conditions."
  - text: "The number is the estimated row count"
    why: "There is no row estimate in that output at all."
```

## What to remember

A hook is a function pointer in the server that a loaded library overwrites and chains; there is no catalogue of them.

A custom scan provider is a plan node the planner costs as a path, which is why it can only affect the relations it was asked about.

Three settings load libraries: one read by the postmaster, one read at session start, one an ordinary user may set from a restricted list.

A control file is what makes a library an extension; a library without one is loaded, not created.

LOAD loads a library into one backend process, and its settings vanish with that session.

The server has an EXPLAIN hook, so a module can add options and per-node output without the core knowing.

A foreign data wrapper is two catalogue functions, a handler that returns callbacks and a validator that checks options.

The planner asks a wrapper which qualifications it can evaluate, and a wrapper that claims them gets them removed from the local plan.

A whole aggregate can be pushed down, leaving one local node that receives the answer.

An extension can add an index access method, and the planner costs its paths like any other.

A password check hook changes CREATE ROLE with no record of itself anywhere in the catalogue.

The statement statistics module normalises through a hook that runs after parse analysis, which is the earliest point two statements differing in a constant look alike.

The automatic plan logger works at the end of execution, the one place where a plan and a duration exist together.

The other server engine offers a fixed menu of plugin types instead of hooks, with the storage engine as the thing that produces rows.

The file based engine has one mechanism, the virtual table, and implements its own introspection with it.

## Practical tasks
```task
id: p-cs-where-a-module-comes-from
title: "Where a module comes from"
folder: /home/learner/lab/cs-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cs-t1
  cd /home/learner/lab/cs-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt libraries.txt load.txt explain.txt initdb.log lab.log
goal: |
  1. In facts.txt put the port, the rows in the table, and the three settings
     whose name mentions preloading with their values and their contexts.
  2. In libraries.txt put how many loadable libraries the build ships and how
     many control files, then one line per module for auto_explain,
     passwordcheck, pg_overexplain, pg_stat_statements, file_fdw, postgres_fdw
     and bloom saying whether each has a library and whether it has a control
     file.
  3. In load.txt put the auto_explain settings a fresh session sees, then the
     count and the first four of them in a session that has loaded the module,
     then the count the next session sees, then what setting the library list
     the postmaster reads gets.
  4. In explain.txt put the error an unknown explain option gets, then the same
     statement in a session that has loaded the module that defines it, then the
     range table option of the same module on a lookup by primary key. Mask the
     relation oids.
hints:
  - 'initdb a cluster of your own on port 5593 with autovacuum off, and stop it when you are done'
  - 'a list of -c arguments is one session, so the load and the statement that needs it belong to one psql call'
  - 'the two counts are one ls of the library directory and one of the extension directory'
  - 'the module that adds explain options is pg_overexplain and the two options are debug and range_table'
solution: |
  cd /home/learner/lab/cs-t1
  W=/home/learner/lab/cs-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5593" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5593 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5593 -d postgres"
  $Q -q -c "create table big (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into big select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "create index big_v on big (v)"
  $Q -q -c "analyze big"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from big) as rows_in_big" >> facts.txt
  $Q -tAc "select name, setting, context from pg_settings where name like '%preload%' order by name" >> facts.txt
  printf '%s' "loadable libraries " >> libraries.txt
  ls /usr/lib/postgresql/18/lib/*.so | wc -l | tr -d ' ' >> libraries.txt
  printf '%s' "control files " >> libraries.txt
  ls /usr/share/postgresql/18/extension/*.control | wc -l | tr -d ' ' >> libraries.txt
  for M in auto_explain passwordcheck pg_overexplain pg_stat_statements file_fdw postgres_fdw bloom; do printf '%s module %s control %s\n' "$M" "$([ -f /usr/lib/postgresql/18/lib/$M.so ] && echo yes || echo no)" "$([ -f /usr/share/postgresql/18/extension/$M.control ] && echo yes || echo no)" >> libraries.txt; done
  $Q -tAc "select count(*) as auto_explain_settings_before_any_load from pg_settings where name like 'auto_explain%'" >> load.txt
  $Q -tA -c "load 'auto_explain'" -c "select count(*) as auto_explain_settings_once_it_is_loaded from pg_settings where name like 'auto_explain%'" -c "select name, setting from pg_settings where name like 'auto_explain%' order by name limit 4" >> load.txt
  $Q -tAc "select count(*) as auto_explain_settings_in_the_next_session from pg_settings where name like 'auto_explain%'" >> load.txt
  $Q -tAc "set shared_preload_libraries = 'passwordcheck'" >> load.txt 2>&1
  $Q -tc "explain (debug, costs off) select count(*) from big" >> explain.txt 2>&1
  $Q -tA -c "load 'pg_overexplain'" -c "explain (debug, costs off) select count(*) from big" 2>&1 | grep -vE "^$" | sed -E "s/^ //" | sed -E "s/Relation OIDs: [0-9]+/Relation OIDs: N/" >> explain.txt
  $Q -tA -c "load 'pg_overexplain'" -c "explain (range_table, costs off) select id from big where id = 7" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> explain.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "the port, the rows and the three preload settings"
    run: cd /home/learner/lab/cs-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5593|20000
      local_preload_libraries||user
      session_preload_libraries||superuser
      shared_preload_libraries||postmaster
  - name: "the libraries, and which of them are extensions"
    run: cd /home/learner/lab/cs-t1 && test -s libraries.txt && cat libraries.txt
    expect: |
      loadable libraries 91
      control files 60
      auto_explain module yes control no
      passwordcheck module yes control no
      pg_overexplain module yes control no
      pg_stat_statements module yes control yes
      file_fdw module yes control yes
      postgres_fdw module yes control yes
      bloom module yes control yes
  - name: "what a load does, and how long it lasts"
    run: cd /home/learner/lab/cs-t1 && test -s load.txt && cat load.txt
    expect: |
      0
      LOAD
      13
      auto_explain.log_analyze|off
      auto_explain.log_buffers|off
      auto_explain.log_format|text
      auto_explain.log_level|log
      0
      ERROR:  parameter "shared_preload_libraries" cannot be changed without restarting the server
  - name: "an explain option a module added"
    run: cd /home/learner/lab/cs-t1 && test -s explain.txt && cat explain.txt
    expect: |
      ERROR:  unrecognized EXPLAIN option "debug"
      LINE 1: explain (debug, costs off) select count(*) from big
                       ^
      LOAD
      Aggregate
       Disabled Nodes: 0
       Parallel Safe: true
       Plan Node ID: 0
       ->  Seq Scan on big
             Disabled Nodes: 0
             Parallel Safe: true
             Plan Node ID: 1
      PlannedStmt:
       Command Type: select
       Flags: canSetTag
       Subplans Needing Rewind: none
       Relation OIDs: N
       Executor Parameter Types: none
       Parse Location: 0 to end
      LOAD
      Index Only Scan using big_pkey on big
       Index Cond: (id = 7)
       Scan RTI: 1
      RTI 1 (relation, in-from-clause):
       Eref: big (id, v, pad)
       Relation: big
       Relation Kind: relation
       Relation Lock Mode: AccessShareLock
       Permission Info Index: 1
      Unprunable RTIs: 1
```
```task
id: p-cs-scans-somebody-else-provides
title: "Scans somebody else provides"
folder: /home/learner/lab/cs-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cs-t2
  cd /home/learner/lab/cs-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt files.txt remote.txt methods.txt initdb.log lab.log
  rm -f rows.csv
goal: |
  1. In facts.txt put the port and the rows in the table.
  2. In files.txt put three rows out of a file read through a wrapper, the plan
     a condition on that table gets with the folder masked, and the handler and
     validator of the wrapper.
  3. In remote.txt put the rows a wrapper pointed at your own cluster returns,
     the plan a condition on it gets, the plan a count on it gets, the same plan
     under explain analyze, the foreign tables you have and the extensions.
  4. In methods.txt put the two index methods with their handlers, the plan a
     condition on two columns gets with only the extension index available, the
     rows it really returns, and the methods left once you drop the extension.
hints:
  - 'initdb a cluster of your own on port 5594 with autovacuum off, and stop it when you are done'
  - 'file_fdw needs a server and a foreign table with a filename and a format option'
  - 'postgres_fdw needs a server and a user mapping and a foreign table naming the schema and the table'
  - 'the bloom index wins only when no other index can answer and sequential scans are off'
solution: |
  cd /home/learner/lab/cs-t2
  W=/home/learner/lab/cs-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5594" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5594 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5594 -d postgres"
  $Q -q -c "create table big (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into big select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "create index big_v on big (v)"
  $Q -q -c "analyze big"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from big) as rows_in_big" >> facts.txt
  printf '%s\n' "1,one" "2,two" "3,three" > rows.csv
  $Q -q -c "create extension file_fdw"
  $Q -q -c "create server files foreign data wrapper file_fdw"
  $Q -q -c "create foreign table csv_rows (n int, label text) server files options (filename '$W/rows.csv', format 'csv')"
  $Q -tAc "select * from csv_rows order by n" >> files.txt
  $Q -tc "explain (verbose, costs off) select label from csv_rows where n = 2" 2>&1 | grep -vE "^$" | sed -E "s/^ //" | sed -E "s#$W#<folder>#" >> files.txt
  $Q -tAc "select fdwname, fdwhandler::regproc as handler, fdwvalidator::regproc as validator from pg_foreign_data_wrapper order by fdwname" >> files.txt
  $Q -q -c "create extension postgres_fdw"
  $Q -q -c "create server loopback foreign data wrapper postgres_fdw options (host '127.0.0.1', port '5594', dbname 'postgres')"
  $Q -q -c "create user mapping for current_user server loopback options (user 'learner')"
  $Q -q -c "create foreign table remote_big (id int, v int, pad text) server loopback options (schema_name 'public', table_name 'big')"
  $Q -tAc "select count(*) as rows_through_the_wrapper from remote_big" >> remote.txt
  $Q -tc "explain (verbose, costs off) select v from remote_big where id = 7" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> remote.txt
  $Q -tc "explain (verbose, costs off) select count(*) from remote_big where v = 7" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> remote.txt
  $Q -tc "explain (analyze, timing off, buffers off, costs off) select v from remote_big where id = 7" 2>&1 | grep -vE "^$|Planning|Execution" | sed -E "s/^ //" >> remote.txt
  $Q -tAc "select count(*) as foreign_tables from information_schema.foreign_tables" >> remote.txt
  $Q -tAc "select extname, extversion from pg_extension order by extname" >> remote.txt
  $Q -q -c "create extension bloom"
  $Q -tAc "select amname, amtype, amhandler::regproc as handler from pg_am where amname in ('btree', 'bloom') order by amname" >> methods.txt
  $Q -q -c "create table bl (a int, b int, c int) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into bl select i % 50, i % 7, i % 13 from generate_series(1, 5000) as i"
  $Q -q -c "create index bl_bloom on bl using bloom (a, b, c)"
  $Q -q -c "analyze bl"
  PGOPTIONS='-c enable_seqscan=off' $Q -tc "explain (costs off) select count(*) from bl where a = 1 and c = 3" 2>&1 | grep -vE "^$" | sed -E "s/^ //" >> methods.txt
  $Q -tAc "select count(*) as rows_really from bl where a = 1 and c = 3" >> methods.txt
  $Q -q -c "drop table bl" -c "drop extension bloom"
  $Q -tAc "select count(*) as index_methods_left_that_are_not_built_in from pg_am where amname = 'bloom'" >> methods.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
  rm -f rows.csv
checks:
  - name: "the port and the rows"
    run: cd /home/learner/lab/cs-t2 && test -s facts.txt && cat facts.txt
    expect: |
      5594|20000
  - name: "a scan over a file"
    run: cd /home/learner/lab/cs-t2 && test -s files.txt && cat files.txt
    expect: |
      1|one
      2|two
      3|three
      Foreign Scan on public.csv_rows
        Output: label
        Filter: (csv_rows.n = 2)
        Foreign File: <folder>/rows.csv
      file_fdw|file_fdw_handler|file_fdw_validator
  - name: "a scan that pushes the work down"
    run: cd /home/learner/lab/cs-t2 && test -s remote.txt && cat remote.txt
    expect: |
      20000
      Foreign Scan on public.remote_big
        Output: v
        Remote SQL: SELECT v FROM public.big WHERE ((id = 7))
      Foreign Scan
        Output: (count(*))
        Relations: Aggregate on (public.remote_big)
        Remote SQL: SELECT count(*) FROM public.big WHERE ((v = 7))
      Foreign Scan on remote_big (actual rows=1.00 loops=1)
      2
      file_fdw|1.0
      plpgsql|1.0
      postgres_fdw|1.2
  - name: "an index method from an extension"
    run: cd /home/learner/lab/cs-t2 && test -s methods.txt && cat methods.txt
    expect: |
      bloom|i|blhandler
      btree|i|bthandler
      Aggregate
        ->  Bitmap Heap Scan on bl
              Recheck Cond: ((a = 1) AND (c = 3))
              ->  Bitmap Index Scan on bl_bloom
                    Index Cond: ((a = 1) AND (c = 3))
      7
      0
```
```task
id: p-cs-hooks-and-the-other-engines
title: "Hooks, and the other engines"
folder: /home/learner/lab/cs-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/cs-t3
  cd /home/learner/lab/cs-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt hooks.txt mysql.txt sqlite.txt initdb.log lab.log
  rm -f cs3.db
goal: |
  1. In facts.txt put the port, the rows in the table, and the libraries the
     postmaster loaded at startup.
  2. In hooks.txt put the three refusals a password check gives, the role a good
     password creates and the roles left after you drop it, the settings the
     statement statistics module adds, the calls and the normalized text of three
     statements that differ only in a constant, their distinct identifiers, the
     plan the automatic logger wrote for one statement with the duration and the
     row counts masked, and how many plans the log holds.
  3. In mysql.txt put the plugin types of the other server engine with a count
     each, the plugins that are not storage engines or information schema tables,
     the components installed, the plugins loaded from a file, the error a
     missing library gets, and how many engines can store a table against how
     many are compiled in but off.
  4. In sqlite.txt put the virtual table modules of interest with their names, a
     full text table with its rows and a match, what one create statement made,
     the plans a match and a series generator get, an rtree table with what it
     made, and the function and the compile option about loading a library.
hints:
  - 'initdb a cluster of your own on port 5595 with the two hook libraries in shared_preload_libraries before you start it'
  - 'the three refusals are a short password, a password equal to the role name, and one with no nonletters'
  - 'auto_explain goes in session_preload_libraries with a minimum duration of zero, and a reload is enough'
  - 'strip one leading tab from the logged plan so the first line starts at column zero'
solution: |
  cd /home/learner/lab/cs-t3
  W=/home/learner/lab/cs-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5595" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  printf '%s\n' "shared_preload_libraries = 'passwordcheck,pg_stat_statements'" "compute_query_id = on" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5595 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5595 -d postgres"
  $Q -q -c "create table big (id int primary key, v int, pad text) with (autovacuum_enabled = false, parallel_workers = 0)"
  $Q -q -c "insert into big select i, i % 100, 'row ' || i from generate_series(1, 20000) as i"
  $Q -q -c "create index big_v on big (v)"
  $Q -q -c "analyze big"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from big) as rows_in_big" >> facts.txt
  $Q -tAc "select current_setting('shared_preload_libraries') as loaded_at_startup" >> facts.txt
  $Q -tAc "create role weak1 login password 'ab'" >> hooks.txt 2>&1
  $Q -tAc "create role labpass1 login password 'labpass1'" >> hooks.txt 2>&1
  $Q -tAc "create role weak3 login password 'abcdefghijk'" >> hooks.txt 2>&1
  $Q -q -c "create role lab1 login password 'labpass1!'"
  $Q -tAc "select rolname, rolcanlogin from pg_roles where rolname = 'lab1'" >> hooks.txt
  $Q -q -c "drop role lab1"
  $Q -tAc "select count(*) as roles_of_mine_left from pg_roles where rolname like 'lab%' or rolname like 'weak%'" >> hooks.txt
  $Q -q -c "create extension pg_stat_statements"
  $Q -tAc "select count(*) as pg_stat_statements_settings from pg_settings where name like 'pg_stat_statements%'" >> hooks.txt
  $Q -q -c "select pg_stat_statements_reset()" -c "select count(*) from big where v = 1" -c "select count(*) from big where v = 2" -c "select count(*) from big where v = 3" > /dev/null 2>&1
  $Q -tAc "select calls, query from pg_stat_statements where query like 'select count(*) from big where v =%'" >> hooks.txt
  $Q -tAc "select count(distinct queryid) as distinct_query_ids, count(*) as entries from pg_stat_statements where query like 'select count(*) from big where v =%'" >> hooks.txt
  printf '%s\n' "session_preload_libraries = 'auto_explain'" "auto_explain.log_min_duration = 0" "auto_explain.log_analyze = on" "auto_explain.log_timing = off" "auto_explain.log_buffers = off" >> pgd/postgresql.conf
  pg_ctl -D pgd reload > /dev/null 2>&1
  sleep 1
  $Q -tAc "select count(*) from big where v = 7" > /dev/null 2>&1
  grep -A 6 "duration:" lab.log | tail -8 | sed -E "s/duration: [0-9.]+ ms/duration: N ms/; s/rows=[0-9.]+ loops/rows=N loops/g" | sed -E "s/^\t//" >> hooks.txt
  printf '%s' "plans the log holds " >> hooks.txt
  grep -c "plan:" lab.log | tr -d ' ' >> hooks.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
  mysql learner -N -e "select concat(plugin_type, ' ', count(*)) from information_schema.plugins group by plugin_type order by plugin_type" >> mysql.txt
  mysql learner -N -e "select concat(plugin_name, ' ', plugin_type, ' ', plugin_status, ' ', ifnull(plugin_library, 'built in')) from information_schema.plugins where plugin_type in ('AUDIT', 'FTPARSER', 'DAEMON') order by plugin_name" >> mysql.txt
  mysql learner -N -e "select concat('components installed ', count(*)) from mysql.component" >> mysql.txt
  mysql learner -N -e "select concat('plugins loaded from a file ', count(*)) from information_schema.plugins where plugin_library is not null" >> mysql.txt
  mysql learner -e "install plugin nosuchthing soname 'nosuchthing.so'" >> mysql.txt 2>&1
  mysql learner -N -e "select concat('engines that can store a table ', count(*)) from information_schema.engines where support in ('YES', 'DEFAULT')" >> mysql.txt
  mysql learner -N -e "select concat('and compiled in but off ', count(*)) from information_schema.engines where support = 'NO'" >> mysql.txt
  rm -f cs3.db
  stdbuf -oL sqlite3 cs3.db "select count(*) as modules_of_interest from pragma_module_list where name in ('fts5','fts4','rtree','dbstat','sqlite_dbpage','generate_series','json_each','json_tree')" "select group_concat(name, ' ') as the_modules from (select name from pragma_module_list where name in ('fts5','fts4','rtree','dbstat','sqlite_dbpage','generate_series','json_each','json_tree') order by name)" >> sqlite.txt
  stdbuf -oL sqlite3 cs3.db "create virtual table docs using fts5(title, body)" "insert into docs values ('one', 'the first document'), ('two', 'the second document'), ('three', 'a third one')" "select count(*) as rows_in_the_virtual_table from docs" "select title from docs where docs match 'second'" >> sqlite.txt
  stdbuf -oL sqlite3 cs3.db "select group_concat(name, ' ') as what_one_virtual_table_created from (select name from sqlite_master where name like 'docs%' order by name)" "select count(*) as objects_in_the_schema from sqlite_master" >> sqlite.txt
  stdbuf -oL sqlite3 cs3.db "explain query plan select title from docs where docs match 'second'" "explain query plan select value from generate_series(1, 5)" >> sqlite.txt
  stdbuf -oL sqlite3 cs3.db "create virtual table boxes using rtree(id, x0, x1)" "insert into boxes values (1, 0.0, 1.0), (2, 5.0, 6.0)" "select count(*) as rows_in_the_rtree from boxes" "select group_concat(name, ' ') as what_the_rtree_created from (select name from sqlite_master where name like 'boxes%' order by name)" >> sqlite.txt
  stdbuf -oL sqlite3 cs3.db "select count(*) as functions_that_load_a_library from pragma_function_list where name like 'load_extension'" "select count(*) as compile_options_about_loading from pragma_compile_options where compile_options like '%LOAD_EXTENSION%'" >> sqlite.txt
  rm -f cs3.db
checks:
  - name: "the port, the rows and the libraries loaded at startup"
    run: cd /home/learner/lab/cs-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5595|20000
      passwordcheck,pg_stat_statements
  - name: "a hook that refuses, one that counts and one that logs"
    run: cd /home/learner/lab/cs-t3 && test -s hooks.txt && cat hooks.txt
    expect: |
      ERROR:  password is too short
      DETAIL:  password must be at least "passwordcheck.min_password_length" (8) bytes long
      ERROR:  password must not contain user name
      ERROR:  password must contain both letters and nonletters
      lab1|t
      0
      5
      3|select count(*) from big where v = $1
      1|1
      LOG:  duration: N ms  plan:
      Query Text: select count(*) from big where v = 7
      Aggregate  (cost=141.30..141.31 rows=1 width=8) (actual rows=N loops=1)
        ->  Bitmap Heap Scan on big  (cost=5.84..140.80 rows=200 width=0) (actual rows=N loops=1)
              Recheck Cond: (v = 7)
              Heap Blocks: exact=126
              ->  Bitmap Index Scan on big_v  (cost=0.00..5.79 rows=200 width=0) (actual rows=N loops=1)
      plans the log holds 1
  - name: "plugins, components and engines"
    run: cd /home/learner/lab/cs-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      AUDIT 2
      AUTHENTICATION 4
      DAEMON 2
      FTPARSER 1
      INFORMATION SCHEMA 27
      STORAGE ENGINE 13
      daemon_keyring_proxy_plugin DAEMON ACTIVE built in
      mysqlx DAEMON ACTIVE built in
      mysqlx_cache_cleaner AUDIT ACTIVE built in
      ngram FTPARSER ACTIVE built in
      sha2_cache_cleaner AUDIT ACTIVE built in
      components installed 0
      plugins loaded from a file 1
      ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/nosuchthing.so' (errno: 11 /usr/lib/mysql/plugin/nosuchthing.so: cannot open shared object file: No such file or directory)
      engines that can store a table 8
      and compiled in but off 3
  - name: "virtual tables, and what they are made of"
    run: cd /home/learner/lab/cs-t3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      8
      dbstat fts4 fts5 generate_series json_each json_tree rtree sqlite_dbpage
      3
      two
      docs docs_config docs_content docs_data docs_docsize docs_idx
      6
      QUERY PLAN
      `--SCAN docs VIRTUAL TABLE INDEX 0:M2
      QUERY PLAN
      `--SCAN generate_series VIRTUAL TABLE INDEX 3:
      2
      boxes boxes_node boxes_parent boxes_rowid
      2
      1
```