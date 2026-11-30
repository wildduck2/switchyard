---
id: developer-and-preset-options
title: "Preset and developer options"
summary: "The twenty values the build fixed and nobody can change, and the twenty five options that exist for the people who write the server rather than the people who run it."
minutes: 45
objectives:
  - "Read the preset options and say which of them are decided by the build and which by the running server."
  - "Work out the segment size, the version number and three hard limits from the presets alone."
  - "Say what a developer option is for, and use the three that are genuinely useful for diagnosis."
  - "Recognise the two options that permit something the server otherwise refuses, and the four nobody should ever set."
  - "Read the equivalent read only values and diagnostic switches in MySQL and SQLite."
---

This is the last lesson of the module and it covers the two categories that are not settings in the ordinary sense. One of them holds values that cannot be set at all, and the other holds options that exist so that somebody debugging the server can make it behave strangely on purpose. Between them they are forty five of the four hundred odd parameters, and almost everything in both groups is something to read rather than something to change.

They are worth a lesson anyway, for two reasons. The preset options are where several numbers live that a person has to know to reason about anything else in this module, and the developer options include three that are the right tool for a real diagnosis and about six that will destroy a database if used carelessly. Knowing which is which is the point.

The cluster is its own, on port 5469.

```console runnable
$ initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; echo "autovacuum = off" >> pg/postgresql.conf; echo initdb ok
initdb ok
```

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5469 -k /home/learner/lab/dv" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/dv PGPORT=5469 PGDATABASE=postgres
```

## Twenty values nobody can change

```console runnable
$ psql -c "select category, count(*) from pg_settings where category in ('Preset Options', 'Developer Options') group by 1 order by 1"
     category      | count 
-------------------+-------
 Developer Options |    25
 Preset Options    |    20
(2 rows)
```

```console runnable
$ psql -c "select name, setting, unit from pg_settings where category = 'Preset Options' order by name"
               name               |               setting               | unit 
----------------------------------+-------------------------------------+------
 block_size                       | 8192                                | 
 data_checksums                   | on                                  | 
 data_directory_mode              | 0700                                | 
 debug_assertions                 | off                                 | 
 huge_pages_status                | off                                 | 
 in_hot_standby                   | off                                 | 
 integer_datetimes                | on                                  | 
 max_function_args                | 100                                 | 
 max_identifier_length            | 63                                  | 
 max_index_keys                   | 32                                  | 
 num_os_semaphores                | 174                                 | 
 segment_size                     | 131072                              | 8kB
 server_encoding                  | UTF8                                | 
 server_version                   | 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) | 
 server_version_num               | 180006                              | 
 shared_memory_size               | 150                                 | MB
 shared_memory_size_in_huge_pages | 75                                  | 
 ssl_library                      | OpenSSL                             | 
 wal_block_size                   | 8192                                | 
 wal_segment_size                 | 16777216                            | B
(20 rows)
```

Read down that list and there are really three kinds of value in it. Some are decided when the server is compiled, such as the block size and the two maximum key counts. Some are decided when the cluster is created and then fixed forever, such as the encoding and whether data checksums are on. And a few are worked out by the running server at startup from other settings, such as the shared memory size and the semaphore count, which is why they look like measurements rather than choices.

What they have in common is the context column.

```console runnable
$ psql -c "select context, count(*) from pg_settings where category = 'Preset Options' group by 1"
 context  | count 
----------+-------
 internal |    20
(1 row)
```

Internal, all twenty, and that word appears nowhere else in the whole parameter list. It means there is no mechanism for changing the value, not that changing it needs a restart or a privilege.

```console runnable
$ psql -c "set block_size = 16384"
ERROR:  parameter "block_size" cannot be changed
```

```console runnable
$ psql -c "alter system set block_size = 16384"
ERROR:  parameter "block_size" cannot be changed
```

Both forms are refused with the same sentence, which is the useful part. A parameter that cannot be changed says so in the same way whether the attempt was a session asking or a superuser writing to the file, and the message does not mention permissions because permission is not the problem.

Three of those twenty are a piece of arithmetic worth doing by hand once, because the result is a number that turns up in every discussion of large tables.

```console runnable
$ psql -c "select (select setting::bigint from pg_settings where name = 'block_size') as block, (select setting::bigint from pg_settings where name = 'segment_size') as blocks_per_segment, (select setting::bigint from pg_settings where name = 'block_size') * (select setting::bigint from pg_settings where name = 'segment_size') / 1024 / 1024 / 1024 as segment_gb"
 block | blocks_per_segment | segment_gb 
-------+--------------------+------------
  8192 |             131072 |          1
(1 row)
```

A block is eight kilobytes and a segment is a hundred and thirty one thousand of them, which is exactly one gigabyte, and that is the reason a table of ten gigabytes is eleven files on disk rather than one. The separate write ahead log numbers say the same thing about the log, where the block is the same eight kilobytes and the segment is sixteen megabytes.

```console runnable
$ psql -c "select name, setting, unit from pg_settings where name in ('segment_size', 'wal_segment_size', 'shared_memory_size') order by name"
        name        | setting  | unit 
--------------------+----------+------
 segment_size       | 131072   | 8kB
 shared_memory_size | 150      | MB
 wal_segment_size   | 16777216 | B
(3 rows)
```

Note the unit column, because it is the one place this view is awkward. Three size settings, three different units, and the number alone means nothing without it.

```console runnable
$ psql -c "select current_setting('segment_size') as what_the_function_says"
 what_the_function_says 
------------------------
 1GB
(1 row)
```

That is worth knowing before it costs you an afternoon. The function returns the value with its unit applied and formatted as text, so it gives a human readable string rather than a number, and anything arithmetic has to read the raw column from the view instead. [[physical-storage]] is where the segment size earns its keep.

## The version, as a number

```console runnable
$ psql -c "select current_setting('server_version') as text_form, current_setting('server_version_num')::int as number_form, current_setting('server_version_num')::int / 10000 as major"
              text_form              | number_form | major 
-------------------------------------+-------------+-------
 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) |      180006 |    18
(1 row)
```

Two forms of the same fact and the second is the one to use. The text form is whatever the packager wrote and on this machine it carries the distribution's own version string inside it, so matching on it is guesswork. The numeric form is the major version times ten thousand plus the minor, which makes a version test an integer comparison, and dividing by ten thousand gives the major version directly. Any script that needs to know whether a feature exists should read the number.

## Three limits that bite

Three of the presets are hard limits that an ordinary piece of work can reach. The first is the length of a name.

```console runnable
$ psql -c "create table aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa (x int)"
NOTICE:  identifier "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" will be truncated to "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
CREATE TABLE
```

```console runnable
$ psql -c "select length(relname) as stored_length, relname from pg_class where relname like 'aaaa%'"
 stored_length |                             relname                             
---------------+-----------------------------------------------------------------
            63 | aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
(1 row)
```

The name was not rejected. It was silently shortened to sixty three bytes and a notice was issued, which means a schema with two generated names differing only after the sixty third character has two objects that are now the same object, and the second statement is the one that fails with a duplicate name error for reasons that look nothing like the cause. This is a byte count rather than a character count, so a name in a language that needs more than one byte per character gets fewer characters.

The second limit is the number of columns in an index.

```console runnable
$ psql -q -c "create table k (a int, b int)" && echo "two columns"
two columns
```

```console runnable
$ psql -c "create index on k (a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a, b, a)"
ERROR:  cannot use more than 32 columns in an index
```

Thirty two, and the error says so plainly. The third is the number of arguments to a function, which is a hundred, and is the one of the three that nobody reaches by accident.

```console runnable
$ psql -c "select name, setting from pg_settings where name in ('max_identifier_length', 'max_index_keys', 'max_function_args') order by name"
         name          | setting 
-----------------------+---------
 max_function_args     | 100
 max_identifier_length | 63
 max_index_keys        | 32
(3 rows)
```

The remaining presets divide into what the cluster was created with and what the server worked out when it started.

```console runnable
$ psql -c "select name, setting from pg_settings where name in ('data_checksums', 'integer_datetimes', 'debug_assertions', 'in_hot_standby', 'ssl_library', 'server_encoding') order by name"
       name        | setting 
-------------------+---------
 data_checksums    | on
 debug_assertions  | off
 in_hot_standby    | off
 integer_datetimes | on
 server_encoding   | UTF8
 ssl_library       | OpenSSL
(6 rows)
```

Checksums are on, which is the version 18 default and was not the default before, and [[durability-and-recovery]] is where that matters. The integer timestamp value is a leftover from a time when the alternative existed. The assertions value tells you whether this build has the server's own internal checks compiled in, which a packaged build never does because they are slow.

```console runnable
$ psql -c "select name, setting, unit from pg_settings where name in ('num_os_semaphores', 'shared_memory_size_in_huge_pages', 'huge_pages_status', 'data_directory_mode') order by name"
               name               | setting | unit 
----------------------------------+---------+------
 data_directory_mode              | 0700    | 
 huge_pages_status                | off     | 
 num_os_semaphores                | 174     | 
 shared_memory_size_in_huge_pages | 75      | 
(4 rows)
```

Those four are measurements rather than choices. The semaphore count and the two shared memory numbers are computed at startup from the connection and buffer settings, which is why the lesson on connections and memory had to read them from the view rather than work them out, and the data directory mode is the permission mask the directory was created with.

## What the build itself reports

The server reports the presets. A separate program reports what the build was told.

```console runnable
$ pg_config --version
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ pg_config --configure | tr ' ' '\n' | grep -E "with|enable" | head -6
'--with-tcl'
'--with-perl'
'--with-python'
'--with-pam'
'--with-openssl'
'--with-libxml'
```

That is the same version string with the configure arguments behind it, and the two sources answer different questions. The presets say what the running server does. The build report says how it was compiled, which is how to find out whether a feature was included at all, and on a packaged build the list is long because distributions enable everything.

One preset deserves checking from outside the server rather than inside it, because the value in the view is only the server's claim.

```console runnable
$ pg_ctl -D pg -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_checksums --check -D pg | tail -2
Bad checksums:  0
Data checksum version: 1
```

```console runnable
$ pg_controldata -D pg | grep -i checksum
Data page checksum version:           1
```

Two independent confirmations that the cluster has checksums, one from the tool that verifies every page and one from the control file. That is the right way to answer the question for a cluster somebody else built, and it needs the server stopped, which is itself a reminder that these are properties of the files rather than of the process.

```console runnable
$ pg_ctl -D pg -l pg.log -o "-p 5469 -k /home/learner/lab/dv" start | tail -1
server started
```

## Twenty five options for the people who write the server

The other category is the opposite in every way. Every one of them can be set, almost none of them should be, and the group exists so that somebody working on the server can make it behave in a way nobody would want in production.

```console runnable
$ psql -c "select name, setting, context, vartype from pg_settings where category = 'Developer Options' order by name"
                name                 | setting  |      context      | vartype 
-------------------------------------+----------+-------------------+---------
 allow_in_place_tablespaces          | off      | superuser         | bool
 allow_system_table_mods             | off      | superuser         | bool
 backtrace_functions                 |          | superuser         | string
 debug_discard_caches                | 0        | superuser         | integer
 debug_io_direct                     |          | postmaster        | string
 debug_logical_replication_streaming | buffered | user              | enum
 debug_parallel_query                | off      | user              | enum
 ignore_checksum_failure             | off      | superuser         | bool
 ignore_invalid_pages                | off      | postmaster        | bool
 ignore_system_indexes               | off      | backend           | bool
 jit_debugging_support               | off      | superuser-backend | bool
 jit_dump_bitcode                    | off      | superuser         | bool
 jit_expressions                     | on       | user              | bool
 jit_profiling_support               | off      | superuser-backend | bool
 jit_tuple_deforming                 | on       | user              | bool
 post_auth_delay                     | 0        | backend           | integer
 pre_auth_delay                      | 0        | sighup            | integer
 remove_temp_files_after_crash       | on       | sighup            | bool
 send_abort_for_crash                | off      | sighup            | bool
 send_abort_for_kill                 | off      | sighup            | bool
 trace_connection_negotiation        | off      | postmaster        | bool
 trace_notify                        | off      | user              | bool
 trace_sort                          | off      | user              | bool
 wal_consistency_checking            |          | superuser         | string
 zero_damaged_pages                  | off      | superuser         | bool
(25 rows)
```

The names are honest about it. Four begin with debug, three with trace, three with ignore, two with allow, and two with send abort. Reading that list as a list of verbs tells you most of what the group is for: watch something, pretend something is fine, permit something normally forbidden, or crash on purpose.

```console runnable
$ psql -c "select context, count(*) from pg_settings where category = 'Developer Options' group by 1 order by 2 desc"
      context      | count 
-------------------+-------
 superuser         |     8
 user              |     6
 sighup            |     4
 postmaster        |     3
 backend           |     2
 superuser-backend |     2
(6 rows)
```

Six different contexts in twenty five settings, which is more variety than any other category in the module, and two of those contexts are ones this module has not met before.

```console runnable
$ psql -c "select name, category from pg_settings where context in ('backend', 'superuser-backend') order by name"
         name          |              category               
-----------------------+-------------------------------------
 ignore_system_indexes | Developer Options
 jit_debugging_support | Developer Options
 jit_profiling_support | Developer Options
 log_connections       | Reporting and Logging / What to Log
 log_disconnections    | Reporting and Logging / What to Log
 post_auth_delay       | Developer Options
(6 rows)
```

Six settings in the entire server have those two contexts and four of them are here. A backend context setting can be set when a connection starts and not afterwards, which is a genuinely different thing from the five contexts seen so far, and the reason it exists is that these settings take effect during connection startup, so there would be nothing left to affect by the time a session could issue a statement.

```console runnable
$ psql -c "set post_auth_delay = 1"
ERROR:  parameter "post_auth_delay" cannot be set after connection start
```

```console runnable
$ psql "options='-c post_auth_delay=0'" -c "select setting, source from pg_settings where name = 'post_auth_delay'"
 setting | source 
---------+--------
 0       | client
(1 row)
```

The error names the restriction exactly. The second command is the only way to set it, as part of connecting, and the source comes back as client because that is the rung the connection string occupies, which was the subject of the previous lesson. The two settings with this context that are not developer options are the connection logging pair, for the same reason: a connection cannot ask to have its own beginning logged after it has already begun.

## The three that are genuinely useful

Three of the twenty five are tools a person running a server will reach for one day. The first forces a parallel plan whatever the costing says.

```console runnable
$ psql -q -c "create table k2 as select g i from generate_series(1, 1000) g" && echo "a thousand rows"
a thousand rows
```

```console runnable
$ psql -c "explain (costs off) select count(*) from k2"
      QUERY PLAN      
----------------------
 Aggregate
   ->  Seq Scan on k2
(2 rows)
```

```console runnable
$ psql -c "set debug_parallel_query = on" -c "explain (costs off) select count(*) from k2"
SET
         QUERY PLAN         
----------------------------
 Gather
   Workers Planned: 1
   Single Copy: true
   ->  Aggregate
         ->  Seq Scan on k2
(5 rows)
```

A thousand rows is far too few to be worth parallelising and the planner said so. With the option on it is parallelised anyway, with one worker and a note saying the plan is a single copy, which means the worker does all the work and the leader only collects. That is how to find out whether a parallel plan would even be correct for a query, separately from whether it would be chosen, and [[parallel-query-and-jit]] covers why the two questions are different.

The third value of the same option is the one worth knowing about.

```console runnable
$ psql -c "set debug_parallel_query = regress" -c "explain (costs off) select count(*) from k2"
SET
      QUERY PLAN      
----------------------
 Aggregate
   ->  Seq Scan on k2
(2 rows)
```

Identical to the plan with no parallelism at all, and it is a parallel plan. The value exists so that the server's own regression tests can run every query in parallel without every expected output file needing a Gather node added to it, so it forces parallelism and then hides the evidence from EXPLAIN. If you are ever handed a plan that makes no sense next to a slow query, this setting is one of the few things that can make a plan lie.

The second useful one writes a running commentary into the log.

```console runnable
$ psql -c "set client_min_messages = debug1" -c "set trace_notify = on" -c "listen c1" -c "notify c1" 2>&1 | grep "^DEBUG" | sed -E 's/\(c1,[0-9]+\)/(c1,PID)/; s/Exec_ListenPreCommit\([0-9]+\)/Exec_ListenPreCommit(PID)/'
DEBUG:  Async_Listen(c1,PID)
DEBUG:  PreCommit_Notify
DEBUG:  Exec_ListenPreCommit(PID)
DEBUG:  AtCommit_Notify
DEBUG:  Async_Notify(c1)
DEBUG:  PreCommit_Notify
DEBUG:  AtCommit_Notify
DEBUG:  ProcessIncomingNotify
DEBUG:  ProcessIncomingNotify: done
```

Those are the names of C functions inside the server, in the order they ran, for one LISTEN and one NOTIFY. That is what a developer option produces: not a measurement, but a trace of the code path. It goes out at debug level, which is why the client has to ask for debug messages to see it, and the related `trace_sort` does the same thing for a sort, reporting each run and merge as it happens.

The third is not one setting but a family, and it is here rather than with the planner settings because it is about the compiler rather than about plans.

```console runnable
$ psql -c "select name, setting, context from pg_settings where name like 'jit%' order by name"
          name           | setting |      context      
-------------------------+---------+-------------------
 jit                     | on      | user
 jit_above_cost          | 100000  | user
 jit_debugging_support   | off     | superuser-backend
 jit_dump_bitcode        | off     | superuser
 jit_expressions         | on      | user
 jit_inline_above_cost   | 500000  | user
 jit_optimize_above_cost | 500000  | user
 jit_profiling_support   | off     | superuser-backend
 jit_provider            | llvmjit | postmaster
 jit_tuple_deforming     | on      | user
(10 rows)
```

Five of those ten are developer options and the pattern in the context column is the interesting part. The two that need the connection to start with them set are the ones that hook into an external debugger or profiler, which has to be attached before anything is compiled, while the two that switch off a part of the compilation are ordinary session settings and are the two to reach for when a query is slower with compilation than without it. The fifth writes the compiled bitcode to disk for inspection.

```console runnable
$ psql -c "select name, enumvals from pg_settings where name in ('debug_parallel_query', 'debug_logical_replication_streaming', 'debug_discard_caches') order by name"
                name                 |       enumvals       
-------------------------------------+----------------------
 debug_discard_caches                | 
 debug_logical_replication_streaming | {buffered,immediate}
 debug_parallel_query                | {off,on,regress}
(3 rows)
```

Two of those three are enumerations with a fixed set of values, which the view will tell you, and the third is an integer whose documented values are zero, one, two and three, where anything above zero makes the server throw away its caches constantly and is slow enough to be unusable for anything except finding a cache invalidation bug.

## The ones that permit the impossible

Two of the twenty five let a session do something the server otherwise refuses. The first makes the write ahead log carry enough to check itself.

```console runnable
$ psql -c "set wal_consistency_checking = 'heap,btree'" -c "select current_setting('wal_consistency_checking') as checking"
SET
  checking  
------------
 heap,btree
(1 row)
```

```console runnable
$ psql -c "set wal_consistency_checking = 'notamanager'"
ERROR:  invalid value for parameter "wal_consistency_checking": "notamanager"
DETAIL:  Unrecognized key word: "notamanager".
```

It takes a list of resource manager names rather than a boolean, and a name it does not know is refused with a detail line naming the word. With it set, every log record for those managers carries a full copy of the page it describes, and recovery compares its own result against that copy, which is how a bug in a replay routine gets caught. The cost is enormous, which is why the list exists at all rather than a single switch.

The second creates a tablespace with no path.

```console runnable
$ psql -q -c "set allow_in_place_tablespaces = on" -c "create tablespace tsp location ''" && echo "a tablespace with no path"
a tablespace with no path
```

```console runnable
$ find pg/pg_tblspc -mindepth 1 -maxdepth 1 | wc -l
1
```

```console runnable
$ for F in pg/pg_tblspc/*; do if [ -L "$F" ]; then echo "a symbolic link"; elif [ -d "$F" ]; then echo "a real directory"; fi; done
a real directory
```

A tablespace is normally a symbolic link in that directory pointing at a path somewhere else on the machine. With this option on, it is an ordinary directory inside the data directory instead, which is useless in production because the entire point of a tablespace is to put data on different storage, and is exactly what the server's own tests want because a test cannot know an absolute path that exists.

```console runnable
$ psql -c "drop tablespace tsp"
DROP TABLESPACE
```

The third is the one with real teeth, and it is worth seeing refused first.

```console runnable
$ psql -c "create index ix_test on pg_class (relname)"
ERROR:  permission denied: "pg_class" is a system catalog
```

```console runnable
$ psql -c "set allow_system_table_mods = on" -c "create index ix_test on pg_class (relname)"
SET
CREATE INDEX
```

```console runnable
$ psql -q -c "set allow_system_table_mods = on" -c "drop index pg_catalog.ix_test" && echo "and taken away again"
and taken away again
```

The refusal is a permission error and the role is a superuser, which is the clue that this is not about privileges at all. Changing the structure of a catalogue is forbidden to everybody until the option is set, and then it is permitted with no further check. Note what this does and does not cover: a superuser can already update rows in a catalogue table without any option at all, which is itself alarming and is simply how the server works. What the option permits is changing the shape of the catalogue, and [[the-catalogs]] is where the shape is described.

```console runnable
$ psql -c "select name, short_desc from pg_settings where name in ('allow_system_table_mods', 'zero_damaged_pages', 'ignore_checksum_failure', 'ignore_invalid_pages') order by name" -P expanded=on
-[ RECORD 1 ]-------------------------------------------------------
name       | allow_system_table_mods
short_desc | Allows modifications of the structure of system tables.
-[ RECORD 2 ]-------------------------------------------------------
name       | ignore_checksum_failure
short_desc | Continues processing after a checksum failure.
-[ RECORD 3 ]-------------------------------------------------------
name       | ignore_invalid_pages
short_desc | Continues recovery after an invalid pages failure.
-[ RECORD 4 ]-------------------------------------------------------
name       | zero_damaged_pages
short_desc | Continues processing past damaged page headers.
```

Those four are the ones to recognise and never set. Each of them tells the server to continue past something it has correctly identified as damage. Zeroing a damaged page replaces unreadable data with nothing and loses whatever was there. Ignoring a checksum failure reads a page the server knows is corrupt and lets its contents into your query results and, from there, into other tables. Ignoring invalid pages does the same during recovery. They exist because a complete loss is sometimes worse than a partial one, which makes each of them a tool for one specific afternoon with a backup already taken, under instruction, on a copy.

```console runnable
$ psql -c "select name, setting, context from pg_settings where name in ('send_abort_for_crash', 'send_abort_for_kill', 'remove_temp_files_after_crash', 'backtrace_functions') order by name"
             name              | setting |  context  
-------------------------------+---------+-----------
 backtrace_functions           |         | superuser
 remove_temp_files_after_crash | on      | sighup
 send_abort_for_crash          | off     | sighup
 send_abort_for_kill           | off     | sighup
(4 rows)
```

The last four are about what happens when things end badly rather than about data. Two of them make the server dump core instead of exiting cleanly, which is for somebody who intends to read the core file, and the one that is on by default is a sensible piece of housekeeping after a crash.

## The same job in MySQL

MySQL has no categories, so there is no list to read. What it has instead is a flag on each variable saying whether it can be set, and the way to find the equivalent of the presets is to know the names.

```console runnable
$ mysql -e "show variables where variable_name in ('version', 'version_comment', 'version_compile_machine', 'version_compile_os', 'innodb_version', 'protocol_version', 'license', 'innodb_page_size', 'lower_case_file_system')"
Variable_name	Value
innodb_page_size	16384
innodb_version	8.4.11
license	GPL
lower_case_file_system	OFF
protocol_version	10
version	8.4.11-0ubuntu0.26.04.1
version_comment	(Ubuntu)
version_compile_machine	aarch64
version_compile_os	Linux
```

Nine values that describe the build and the cluster, and the shape of the group is the same as the Postgres one. The version, the machine and the operating system are from the build. The page size was fixed when the data files were created. The protocol number and the licence are facts about the program.

```console runnable
$ mysql -e "set global innodb_page_size = 8192"
ERROR 1238 (HY000) at line 1: Variable 'innodb_page_size' is a read only variable
```

```console runnable
$ mysql -e "set global version = '99'"
ERROR 1238 (HY000) at line 1: Variable 'version' is a read only variable
```

One error number for both, and the wording is the difference worth noting. Postgres says the parameter cannot be changed. MySQL says the variable is read only, which is the same fact described from the other side, and in both cases no permission would help.

```console runnable
$ mysql -NB -e "select count(*) as variables from performance_schema.global_variables"
624
```

Six hundred and twenty four variables in one flat namespace with no grouping, which is the structural difference from Postgres that this module has returned to in every lesson. There is no way to ask for the read only ones as a set. You have to know which they are.

The diagnostic half has no real equivalent either, because MySQL splits the job between two mechanisms that Postgres does not have.

```console runnable
$ mysql -e "show variables like 'optimizer_trace%'"
Variable_name	Value
optimizer_trace	enabled=off,one_line=off
optimizer_trace_features	greedy_search=on,range_optimizer=on,dynamic_range=on,repeated_subselect=on
optimizer_trace_limit	1
optimizer_trace_max_mem_size	1048576
optimizer_trace_offset	-1
```

The first is a trace of the optimizer's own decisions, which is a genuinely different thing from the Postgres developer options, since those trace the code path while this one records the reasoning and hands it back as a JSON document a query can read.

```console runnable
$ mysql -e "show variables like 'debug%'; select 'no rows above this line' as note"
note
no rows above this line
```

The second mechanism is the one that is missing, and it is missing in a specific way. There is no debug variable on this server at all, not set to off but absent, because the whole debugging subsystem is compiled out of a release build. The Postgres equivalent is the assertions preset, which reports off rather than disappearing, so Postgres tells you the checks are absent while MySQL does not admit they could exist.

```console runnable
$ mysql -NB -e "select count(*) as counters, sum(status = 'enabled') as enabled from information_schema.innodb_metrics"
314	74
```

```console runnable
$ mysql -e "show variables like 'performance_schema'"
Variable_name	Value
performance_schema	OFF
```

Those two numbers are where MySQL keeps the instrumentation Postgres puts in its statistics settings. Three hundred and fourteen counters of which seventy four are on, and a whole second mechanism switched off entirely, which costs nothing while off and is the first thing to turn on when a real diagnosis is needed.

```console runnable
$ mysql learner -e "set session optimizer_trace = 'enabled=on'; select count(*) from dv_t where i < 3; select length(trace) > 500 as has_a_trace, json_contains_path(trace, 'one', '$.steps') as has_steps from information_schema.optimizer_trace"
count(*)
2
has_a_trace	has_steps
1	1
```

One statement with the trace enabled and the reasoning is available as a document, which is the single most useful diagnostic MySQL has and has no Postgres counterpart at all.

## And in SQLite

SQLite has no server, so the presets become facts about the library, and the developer options become flags on a connection that mostly have no SQL syntax at all.

```console runnable
$ sqlite3 --version | awk '{ print $1, $2 }'
3.46.1 2024-08-13
```

```console runnable
$ sqlite3 d.db "select count(*) as pragmas from pragma_pragma_list; select count(*) as functions from pragma_function_list; select count(*) as modules from pragma_module_list;"
66
211
20
```

That is the preset idea in its purest form. The library will tell you how many pragmas it supports, how many functions it has and how many virtual table modules are compiled in, by answering a query against itself, and the three numbers are properties of the build exactly as the Postgres block size is.

```console runnable
$ sqlite3 d.db "select sqlite_version() as version, sqlite_source_id() is not null as has_a_source_id;"
3.46.1|1
```

The version as a string and a source identifier that names the exact commit the library was built from, which is a stronger claim than anything either server makes about itself.

```console runnable
$ sqlite3 d.db ".dbconfig" | head -18
          defensive on
            dqs_ddl on
            dqs_dml on
        enable_fkey off
        enable_qpsg off
     enable_trigger on
        enable_view on
     fts3_tokenizer off
 legacy_alter_table off
 legacy_file_format off
     load_extension on
   no_ckpt_on_close off
     reset_database off
  reverse_scanorder off
    stmt_scanstatus off
        trigger_eqp off
     trusted_schema off
    writable_schema off
```

Eighteen flags, and this is the SQLite equivalent of the developer options list. Note what is missing: there is no SQL statement for most of these. They are set through the C interface, and the only reason this list can be read at all is that the command line shell has a command of its own for it, which means a program using the library has flags its own SQL cannot see or change.

That matters immediately, because of the one that is on.

```console runnable
$ sqlite3 d.db "create table t (x int); select name from sqlite_master;"
t
```

```console runnable
$ sqlite3 d.db "update sqlite_master set name = 'u' where name = 't';"
Error: in prepare, table sqlite_master may not be modified
```

The schema table is read only to SQL. That is the SQLite equivalent of the catalogue refusal and it is stricter, since no pragma available to SQL will lift it.

```console runnable
$ printf ".dbconfig defensive off\npragma writable_schema = on;\nupdate sqlite_master set name = 'u' where name = 't';\nselect name from sqlite_master;\n" | sqlite3 d.db
          defensive off
u
```

Two things happened there. The shell command turned off the defensive flag, which is the thing that was actually refusing, and then the pragma permitted the write, and the update succeeded and renamed the table in the schema table without renaming anything else. The pragma alone was not enough, which is the point: the guard was a connection flag reachable only through the shell, not through SQL.

```console runnable
$ sqlite3 d.db "select name from sqlite_master;"
Error: in prepare, malformed database schema (u) (11)
```

```console runnable
$ sqlite3 d.db "pragma integrity_check;"
Error: in prepare, malformed database schema (u) (11)
```

The file is now broken and every connection says so, including the integrity check, which cannot run because it cannot read the schema it would check. That is the honest end of the demonstration and the reason the flag defaults to on. A throwaway file, deleted and made again, gives the check something valid to say.

```console runnable
$ rm -f d.db; sqlite3 d.db "create table t (x int); pragma integrity_check; pragma quick_check; pragma cell_size_check;"
ok
ok
0
```

Both checks pass on a sound file, the quick one skipping the parts that cost the most, and the cell size check is the nearest thing SQLite has to a page level assertion, off by default for the same reason the Postgres assertions are compiled out.

## What to remember

The twenty preset options all have context internal, which means there is no mechanism to change them, and both a session SET and an ALTER SYSTEM are refused with the same sentence.

A block is eight kilobytes and a segment is a hundred and thirty one thousand blocks, which is exactly one gigabyte, and that is why a large table is many files.

Reading a size preset for arithmetic means reading the raw setting column, because the function applies the unit and returns text such as 1GB.

`server_version_num` is the major version times ten thousand plus the minor, so a version test is an integer comparison.

An identifier longer than sixty three bytes is truncated with a notice rather than refused, and the failure that follows is a duplicate name error that looks nothing like the cause.

An index takes at most thirty two columns and a function at most a hundred arguments.

The semaphore count and the two shared memory sizes are computed at startup rather than chosen, which is why they read like measurements.

Checking whether a cluster has checksums is better done from outside the server, with the verification tool or the control file, because the view only reports the server's claim.

A developer option is for tracing the server's own code path or for permitting something it normally refuses, and almost all of them should never be set on a cluster holding data anybody wants.

The backend context means a setting can be asked for as the connection starts and never afterwards, and six settings in the whole server have it or its superuser variant.

`debug_parallel_query` set to on forces a parallel plan, and set to regress forces one and then hides the Gather node from EXPLAIN, which is the one setting that can make a plan lie.

`allow_system_table_mods` permits changing the structure of a catalogue, while updating a catalogue row needs no option at all and is simply allowed to a superuser.

The four options that continue past damage are tools for one specific afternoon with a backup already taken, on a copy, under instruction.

MySQL marks each variable read only individually with no grouping, and its debugging subsystem is absent from a release build rather than switched off.

The MySQL optimizer trace records the planner's reasoning as a readable document, which Postgres has no equivalent of.

SQLite answers questions about its own build with queries, and most of its connection flags have no SQL syntax at all, so a program can hold flags its own SQL cannot see.

```quiz
id: dv-q1
question: What does a context of internal mean in pg_settings?
options:
  - text: There is no mechanism for changing the value at all
    correct: true
  - text: The value can be changed but only by the server itself
    why: Nothing changes it, including the server, except building or creating the cluster differently.
  - text: The value needs a restart, like a postmaster setting
    why: A restart changes nothing. A postmaster context setting is a different thing entirely.
  - text: The value is internal to an extension and not documented
    why: These are core values and all documented. The word is about how they can be set, not about who uses them.
explain: Both a session SET and an ALTER SYSTEM are refused for an internal setting, with a message that says the parameter cannot be changed and does not mention permissions.
```

```quiz
id: dv-q2
question: You need the segment size in bytes to do some arithmetic. Why is current_setting the wrong function to use?
options:
  - text: It applies the unit and returns formatted text, so it gives 1GB rather than a number
    correct: true
  - text: It requires superuser privileges for a preset option
    why: Any role may read any preset option. Privilege is not the issue.
  - text: It returns the boot value rather than the current one
    why: It returns the current value. For an internal setting the two are the same anyway.
  - text: It returns the value in blocks, which cannot be converted without the block size
    why: The raw column is in blocks and is exactly what you want. The function is the one that reformats.
explain: Read setting from pg_settings and cast it, and remember the unit column, because three size presets on this server use three different units.
```

```quiz
id: dv-q3
question: A generated name is seventy characters long. What happens when a table is created with it?
options:
  - text: It is truncated to sixty three bytes and a notice is issued
    correct: true
  - text: The statement is refused with an error naming the limit
    why: Nothing is refused. The truncation is silent apart from a notice, which a program may not be showing.
  - text: The full name is stored and only displays shortened
    why: The stored name is sixty three bytes. There is nowhere for the rest of it to live.
  - text: The limit applies to columns but not to tables
    why: It applies to every identifier, including columns, constraints and indexes.
explain: The danger is two generated names that differ only after the sixty third byte, which collide and produce a duplicate name error that gives no hint of the real cause.
```

```quiz
id: dv-q4
question: A plan for a slow query shows no Gather node, yet the query is running in parallel. Which setting could explain it?
options:
  - text: debug_parallel_query set to regress, which forces parallelism and hides the node
    correct: true
  - text: debug_parallel_query set to on, which parallelises without changing the plan output
    why: Set to on it shows the Gather, with the worker count and a single copy note.
  - text: jit_expressions, which replaces the plan nodes with compiled code
    why: Compilation changes how expressions are evaluated, not which nodes appear in the plan.
  - text: max_parallel_workers set to zero, which removes the node but keeps the workers
    why: With no workers available there is no parallelism to hide. That setting produces a serial plan.
explain: The value exists so the server's own tests can run everything in parallel without editing every expected plan, which makes it the one setting in the server that can make EXPLAIN misrepresent what ran.
```

```quiz
id: dv-q5
question: What does a context of backend allow that a user context setting does not?
options:
  - text: Nothing extra. It is narrower, since the value may be asked for only as the connection starts
    correct: true
  - text: It allows a setting to be changed for another session as well as your own
    why: No context allows that. Changing another session's setting is not something the parameter mechanism does.
  - text: It allows the setting to be changed without a privilege a user context setting needs
    why: A user context setting already needs no privilege. The difference is when, not who.
  - text: It allows the value to persist across connections
    why: It does the opposite. The value lives for exactly one connection and is asked for at its start.
explain: These settings take effect during connection startup, so a session issuing a statement has already missed the moment, which is why the error says the parameter cannot be set after connection start.
```

```quiz
id: dv-q6
question: A superuser runs ALTER TABLE against a catalogue table and is refused with a permission error. What is going on?
options:
  - text: Changing the structure of a catalogue needs allow_system_table_mods, whatever the role
    correct: true
  - text: The role is not really a superuser, since a superuser is refused nothing
    why: The role is a superuser. The refusal is not a privilege check despite its wording.
  - text: Catalogues are immutable and the option only affects new clusters
    why: With the option set, the same statement succeeds immediately on the same cluster.
  - text: The catalogue must be unlogged before it can be altered
    why: There is no such requirement, and nothing in the server offers it.
explain: The wording is misleading in both directions, since a superuser can already update catalogue rows with no option at all, while changing the shape of a catalogue is forbidden to everybody until this option is on.
```

```quiz
id: dv-q7
question: Which description fits ignore_checksum_failure?
options:
  - text: It lets a page the server knows is corrupt into query results, and from there into other tables
    correct: true
  - text: It repairs the checksum after reading the page, so the error does not recur
    why: Nothing is repaired. The failure is reported and then disregarded.
  - text: It only suppresses the log message while still refusing the read
    why: The read succeeds. That is the whole effect, and the reason it is dangerous.
  - text: It applies during recovery only, so a running server is unaffected
    why: It applies to ordinary reads. The recovery equivalent is a different setting.
explain: It exists because a partial loss is sometimes better than a total one, which makes it a tool for one afternoon on a copy with a backup already taken, never a cluster setting.
```

```quiz
id: dv-q8
question: How does MySQL present its read only variables compared with Postgres?
options:
  - text: Individually, with no grouping, so finding them means knowing the names
    correct: true
  - text: In a category of its own, as Postgres does with preset options
    why: MySQL has no categories at all. Every variable sits in one flat namespace.
  - text: In a separate table that lists only the read only ones
    why: No such table exists. The variables tables hold everything together.
  - text: It has none, since every MySQL variable can be set by a privileged account
    why: Several refuse every attempt with a read only variable error, whatever the privilege.
explain: This is the structural difference the module has returned to in every lesson, and it is why reading by category is a Postgres skill with no MySQL counterpart.
```

```quiz
id: dv-q9
question: A SQLite connection sets writable_schema on and still cannot update the schema table. Why?
options:
  - text: A separate connection flag is refusing, and it has no SQL syntax to turn it off
    correct: true
  - text: The pragma needs the database to be reopened before it takes effect
    why: Reopening resets the pragma instead. The refusal comes from something else entirely.
  - text: The schema table can never be written, and the pragma affects only temporary schemas
    why: With the other flag off, the update succeeds and changes the stored schema.
  - text: The pragma requires the journal mode to be write ahead logging first
    why: The journal mode is unrelated to whether the schema table may be written.
explain: Most SQLite connection flags are set through the C interface, so a program using the library holds flags its own SQL can neither read nor change, and the command line shell is the only tool here that can.
```

```task
id: dv-presets
title: "What the build fixed"
goal: |
  Build a cluster of your own on port 5470 and write four files, each holding one line.

  1. `sizes.txt` -- the block size, the number of blocks in a segment, and the segment size in gigabytes, separated by vertical bars.
  2. `version.txt` -- the numeric server version and the major version worked out from it, separated by a vertical bar.
  3. `ident.txt` -- the length of the name actually stored after creating a table whose name is seventy characters long.
  4. `refused.txt` -- the error the server gives when a session tries to set the block size.
folder: /home/learner/lab/dv-lab/presets
setup: |
  mkdir -p /home/learner/lab/dv-lab/presets
  rm -f /home/learner/lab/dv-lab/presets/sizes.txt /home/learner/lab/dv-lab/presets/version.txt /home/learner/lab/dv-lab/presets/ident.txt /home/learner/lab/dv-lab/presets/refused.txt
hints:
  - 'Read the raw setting column from pg_settings and cast it, because the current_setting function returns formatted text with the unit applied.'
  - 'The numeric version is the major times ten thousand plus the minor, so integer division by ten thousand gives the major.'
  - 'A seventy character name can be produced with repeat, and the stored name is found in pg_class.'
  - 'Redirect stderr into stdout and keep the last line to capture the error.'
checks:
  - name: the arithmetic of a segment
    run: cd /home/learner/lab/dv-lab/presets && test -s sizes.txt && cat sizes.txt
    expect: |
      8192|131072|1
  - name: the version as a number
    run: cd /home/learner/lab/dv-lab/presets && test -s version.txt && cat version.txt
    expect: |
      180006|18
  - name: what was actually stored
    run: cd /home/learner/lab/dv-lab/presets && test -s ident.txt && cat ident.txt
    expect: |
      63
  - name: a parameter that cannot be changed
    run: cd /home/learner/lab/dv-lab/presets && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  parameter "block_size" cannot be changed
solution: |
  cd /home/learner/lab/dv-lab/presets
  rm -f sizes.txt version.txt ident.txt refused.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/dv-lab/presets
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5470 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5470 PGDATABASE=postgres
  psql -tAq -c "select b || '|' || s || '|' || (b * s / 1024 / 1024 / 1024) from (select (select setting::bigint from pg_settings where name = 'block_size') as b, (select setting::bigint from pg_settings where name = 'segment_size') as s) x" > sizes.txt
  psql -tAq -c "select current_setting('server_version_num') || '|' || (current_setting('server_version_num')::int / 10000)" > version.txt
  psql -q -c "create table $(psql -tAq -c "select repeat('b', 70)") (x int)" > /dev/null 2>&1
  psql -tAq -c "select length(relname) from pg_class where relname like 'bbbb%'" > ident.txt
  psql -c "set block_size = 16384" 2>&1 | tail -1 > refused.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: dv-devopts
title: "Options for the people who write the server"
goal: |
  Build a cluster of your own on port 5471 with a table of a thousand rows, and write four files.

  1. `plans.txt` -- two lines, the first line of the plan for a count over that table with `debug_parallel_query` set to on, and then the same with it set to regress.
  2. `backend.txt` -- one line, the error a session gets when it tries to set `post_auth_delay`.
  3. `tblspc.txt` -- two lines, the number of entries in the data directory's tablespace directory after creating a tablespace with an empty location, and then whether that entry is a real directory.
  4. `catalog.txt` -- two lines, the error from creating an index on a catalogue table, and then what the same statement says once the option that permits it is set.
folder: /home/learner/lab/dv-lab/devopts
setup: |
  mkdir -p /home/learner/lab/dv-lab/devopts
  rm -f /home/learner/lab/dv-lab/devopts/plans.txt /home/learner/lab/dv-lab/devopts/backend.txt /home/learner/lab/dv-lab/devopts/tblspc.txt /home/learner/lab/dv-lab/devopts/catalog.txt
hints:
  - 'Print the plan with psql in unaligned tuples only mode and keep the first line, so the node name arrives with no padding.'
  - 'An empty tablespace location needs allow_in_place_tablespaces set on in the same session as the create statement.'
  - 'Write the words a real directory yourself after testing the entry with the shell.'
  - 'The catalogue index can be dropped again in the same session that was allowed to create it.'
checks:
  - name: forced, then forced and hidden
    run: cd /home/learner/lab/dv-lab/devopts && test -s plans.txt && cat plans.txt
    expect: |
      Gather
      Aggregate
  - name: too late to ask
    run: cd /home/learner/lab/dv-lab/devopts && test -s backend.txt && cat backend.txt
    expect: |
      ERROR:  parameter "post_auth_delay" cannot be set after connection start
  - name: a tablespace with no path
    run: cd /home/learner/lab/dv-lab/devopts && test -s tblspc.txt && cat tblspc.txt
    expect: |
      1
      a real directory
  - name: refused, then permitted
    run: cd /home/learner/lab/dv-lab/devopts && test -s catalog.txt && cat catalog.txt
    expect: |
      ERROR:  permission denied: "pg_class" is a system catalog
      CREATE INDEX
solution: |
  cd /home/learner/lab/dv-lab/devopts
  rm -f plans.txt backend.txt tblspc.txt catalog.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/dv-lab/devopts
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  echo "autovacuum = off" >> pg/postgresql.conf
  pg_ctl -D pg -l pg.log -o "-p 5471 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5471 PGDATABASE=postgres
  psql -q -c "create table t as select g i from generate_series(1, 1000) g" > /dev/null
  psql -tAq -c "set debug_parallel_query = on" -c "explain (costs off) select count(*) from t" | head -1 > plans.txt
  psql -tAq -c "set debug_parallel_query = regress" -c "explain (costs off) select count(*) from t" | head -1 >> plans.txt
  psql -c "set post_auth_delay = 1" 2>&1 | tail -1 > backend.txt
  psql -q -c "set allow_in_place_tablespaces = on" -c "create tablespace tsp location ''" > /dev/null
  find pg/pg_tblspc -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ' > tblspc.txt
  for F in pg/pg_tblspc/*; do if [ -L "$F" ]; then echo "a symbolic link" >> tblspc.txt; elif [ -d "$F" ]; then echo "a real directory" >> tblspc.txt; fi; done
  psql -q -c "drop tablespace tsp" > /dev/null
  psql -c "create index ix_t on pg_class (relname)" 2>&1 | tail -1 > catalog.txt
  psql -c "set allow_system_table_mods = on" -c "create index ix_t on pg_class (relname)" 2>&1 | tail -1 >> catalog.txt
  psql -q -c "set allow_system_table_mods = on" -c "drop index pg_catalog.ix_t" > /dev/null
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: dv-engines
title: "The same questions of the other two engines"
goal: |
  Write four files about what MySQL and SQLite say about themselves. No Postgres cluster is needed.

  1. `mysql.txt` -- two lines, the error from trying to set the InnoDB page size, and then the value it actually has.
  2. `trace.txt` -- one line, whether an optimizer trace longer than five hundred characters was captured for one statement.
  3. `sqlite.txt` -- two lines, the error from updating the schema table of a database of your own, and then the result of an integrity check on that database.
  4. `counts.txt` -- one line, the number of pragmas the library lists for itself.
folder: /home/learner/lab/dv-lab/engines
setup: |
  mkdir -p /home/learner/lab/dv-lab/engines
  rm -f /home/learner/lab/dv-lab/engines/mysql.txt /home/learner/lab/dv-lab/engines/trace.txt /home/learner/lab/dv-lab/engines/sqlite.txt /home/learner/lab/dv-lab/engines/counts.txt
hints:
  - 'Use mysql with the flags that print no table borders and no column names when a bare value is wanted.'
  - 'An optimizer trace is captured only for a statement run while the session variable is enabled, and the trace is read back from information_schema in the same session.'
  - 'Make a table in the SQLite database first, so there is a row in the schema table to try to update.'
  - 'The pragma list is a table valued function named after the pragma.'
checks:
  - name: read only, and what it reads
    run: cd /home/learner/lab/dv-lab/engines && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1238 (HY000) at line 1: Variable 'innodb_page_size' is a read only variable
      16384
  - name: the reasoning, captured
    run: cd /home/learner/lab/dv-lab/engines && test -s trace.txt && cat trace.txt
    expect: |
      1
  - name: the schema table says no
    run: cd /home/learner/lab/dv-lab/engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      Error: in prepare, table sqlite_master may not be modified
      ok
  - name: what the library lists
    run: cd /home/learner/lab/dv-lab/engines && test -s counts.txt && cat counts.txt
    expect: |
      66
solution: |
  cd /home/learner/lab/dv-lab/engines
  rm -f mysql.txt trace.txt sqlite.txt counts.txt g.db
  mysql -e "set global innodb_page_size = 8192" 2>&1 | tail -1 > mysql.txt
  mysql -NB -e "select @@global.innodb_page_size" >> mysql.txt
  mysql learner -e "drop table if exists dv_task; create table dv_task (i int primary key, s varchar(8)); insert into dv_task values (1, 'one'), (2, 'two')" > /dev/null 2>&1
  mysql learner -NB -e "set session optimizer_trace = 'enabled=on'; select count(*) from dv_task where i < 2; select length(trace) > 500 from information_schema.optimizer_trace" | tail -1 > trace.txt
  mysql learner -e "drop table if exists dv_task" > /dev/null 2>&1
  sqlite3 g.db "create table t (x int);" > /dev/null
  sqlite3 g.db "update sqlite_master set name = 'u' where name = 't';" 2>&1 | tail -1 > sqlite.txt
  sqlite3 g.db "pragma integrity_check;" >> sqlite.txt
  sqlite3 g.db "select count(*) from pragma_pragma_list;" > counts.txt
  rm -f g.db
```
