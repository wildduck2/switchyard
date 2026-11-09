---
id: shared-libraries-and-hooks
title: "Shared libraries and hooks"
summary: "A module is a shared library the server opens, whose one entry point runs in the process that opened it and whose whole job is to put its own function pointers into the server's hook variables. Plus the three settings that decide when it is opened."
minutes: 45
objectives:
  - "Build a shared library against the server headers and load it three different ways."
  - "Name the hooks a module can install, and read their declarations in the headers."
  - "Install a hook that chains to the previous one, and say what happens when it does not."
  - "Say what shared_preload_libraries buys that a load statement cannot."
  - "Start a cluster whose preloaded library is missing, and read why it would not start."
---

The module before this one wrote rows into catalogues: a type, an operator, a class, an aggregate, an extension to hold them. Every one of those rows said that at this point in your query, call this function of mine. The server decided when; your code answered a question.

This module is about the other half, where your code gets control and the server is the one answering. A module here is a shared library the server opens, with one entry point that runs the moment it is opened, and the whole of that entry point's job is to write its own function pointers into variables the server already reads: the planner's, the executor's, the utility processor's. After that your code is on the path of every statement in that process, whether or not any query mentions it.

That is what [[the-supplied-modules]] like the statement counter are, under the surface. It is also what an audit extension is, and a connection pooler's shadow, and anything that measures the server from inside it.

This lesson is the loading and the hooking. The seven after it are what you may do once you are inside: run SQL, allocate memory, raise errors, start a process of your own, replace the archiver, define a setting, implement a language, and the one about what a bug in any of it costs.

The lab is two small modules of our own, around a hundred and forty lines of C between them, and a PostgreSQL cluster of our own to load them into, because everything here is read out of the server log and the course cluster's log belongs to another account. The course MySQL server and a SQLite file come in at the end.

## Where the code runs

```console runnable
$ cd /home/learner/lab/hooks
```

The one fact everything else in this lesson depends on is that a connection is a process. The postmaster's command line is the whole of what is running as a parent:

```console runnable
$ ps -o args -C postgres --no-headers | sed -n '1p' | sed -E 's/ -c config_file.*//'
/usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/main
```

and around it are the processes that are not connections at all, a checkpointer and a background writer and a walwriter and two launchers and three of these:

```console runnable
$ ps -o args -C postgres --no-headers | grep -c "io worker"
3
```

Two connections are two processes:

```console runnable
$ A=$(psql -w -X -d learner -tAc "select pg_backend_pid()"); B=$(psql -w -X -d learner -tAc "select pg_backend_pid()"); [ "$A" = "$B" ] && echo "the same process" || echo "two different processes"
two different processes
```

and two statements in one connection are one process:

```console runnable
$ psql -w -X -d learner -tAc "select count(distinct p) as processes_in_one_session from (select pg_backend_pid() as p union all select pg_backend_pid()) s"
1
```

So a library loaded into a connection is loaded into that connection's process and nowhere else. Its global variables are that process's. Its counters count what that connection did. Nothing it does is visible to the next connection unless it went out of its way to put it in shared memory, which is a later section and a different setting.

## The three ways in

There are three settings that name libraries to load, and the difference between them is who may set them and when they are read:

```console runnable
$ psql -w -X -d learner -c "select name, setting, context from pg_settings where name like '%preload%' order by context desc"
           name            | setting |  context   
---------------------------+---------+------------
 local_preload_libraries   |         | user
 session_preload_libraries |         | superuser
 shared_preload_libraries  |         | postmaster
(3 rows)
```

The last column is the whole story. A setting whose context is `postmaster` can only be changed by restarting the server, and a library named there is loaded into the postmaster before any connection exists. A `superuser` one is read when each connection starts. A `user` one is read then too, but anybody may set it, which is why it is the one with a restriction of its own later on. And there is a fourth way with no setting at all, a `load` statement, which is this lesson's starting point because it is the one you can run and undo in a terminal.

## The module

```console runnable
$ ls -1
Makefile
obh.c
obh2.c
```

```console runnable
$ grep -c '' obh.c obh2.c Makefile
obh.c:84
obh2.c:58
Makefile:4
```

Eighty four lines, and the first twenty one are the shape every module has:

```console runnable
$ sed -n '1,21p' obh.c
/* obh -- a module that counts what the server does, by installing three hooks. */
#include "postgres.h"

#include "executor/executor.h"
#include "fmgr.h"
#include "miscadmin.h"
#include "optimizer/planner.h"
#include "tcop/utility.h"
#include "utils/builtins.h"

PG_MODULE_MAGIC;

/* the hook pointers as we found them, so the next module in the chain still runs */
static ExecutorEnd_hook_type prev_ExecutorEnd = NULL;
static planner_hook_type prev_planner = NULL;
static ProcessUtility_hook_type prev_ProcessUtility = NULL;

/* three counters, private to this backend */
static int64 obh_executed = 0;
static int64 obh_planned = 0;
static int64 obh_utility = 0;
```

The include of `postgres.h` first and the magic block are the same two lines any C in [[extending-sql]] needed. What is new is three variables holding the previous value of a hook, and three counters. Both kinds are plain static C variables, which means one copy per process.

A hook function is the server's own signature with your code around the call:

```console runnable
$ sed -n '23,32p' obh.c
static void
obh_ExecutorEnd(QueryDesc *queryDesc)
{
	obh_executed++;
	if (prev_ExecutorEnd)
		prev_ExecutorEnd(queryDesc);
	else
		standard_ExecutorEnd(queryDesc);
}
```

Three lines of work and one line of courtesy. The counter is the work. The call to whatever was in the hook before us, or to the server's own implementation if the hook was empty, is the courtesy, and the next section is about what happens when a module leaves it out.

The entry point is where the pointers are swapped:

```console runnable
$ sed -n '58,72p' obh.c
void
_PG_init(void)
{
	ereport(LOG, (errmsg("obh: loaded into process %d", MyProcPid)));

	prev_ExecutorEnd = ExecutorEnd_hook;
	ExecutorEnd_hook = obh_ExecutorEnd;

	prev_planner = planner_hook;
	planner_hook = obh_planner;

	prev_ProcessUtility = ProcessUtility_hook;
	ProcessUtility_hook = obh_ProcessUtility;
}
```

The server calls this function, by that exact name, as soon as the library is opened. There is no registration call and no manifest: the name is the interface. It writes a line to the log so that we can see when it ran, saves each hook as it found it, and puts its own function in.

And one ordinary C function, so that a query can read the counters back:

```console runnable
$ sed -n '73,84p' obh.c
PG_FUNCTION_INFO_V1(obh_counts);

Datum
obh_counts(PG_FUNCTION_ARGS)
{
	char		buf[64];

	snprintf(buf, sizeof(buf), "%lld %lld %lld",
			 (long long) obh_executed, (long long) obh_planned,
			 (long long) obh_utility);
	PG_RETURN_TEXT_P(cstring_to_text(buf));
}
```

That is a function in the C language exactly as [[extending-sql]] created them. It is in this file for convenience rather than for any deeper reason: a module that installs hooks needs no SQL-callable function at all, and most of the interesting ones have one anyway, because a counter nobody can read is not much use.

The makefile is the one from the extension lesson with the extension parts taken out:

```console runnable
$ cat Makefile
MODULES = obh obh2
PG_CONFIG = pg_config
PGXS := $(shell $(PG_CONFIG) --pgxs)
include $(PGXS)
```

`MODULES` rather than `MODULE_big` is the plural form for independent single-file libraries, and there is no `EXTENSION` line and no script, because a module is not an extension. Nothing here will create a `pg_extension` row. There is nothing to create one of.

## Building it

```console runnable
$ make > make.log 2>&1; grep -c '' make.log
6
```

Six lines of commands for two libraries, which are a compile and a link each plus a bitcode file each:

```console runnable
$ grep -o -E "\-o obh2?\.(o|so|bc)" make.log | sort | tr '\n' ' '; echo
-o obh.bc -o obh.o -o obh.so -o obh2.bc -o obh2.o -o obh2.so 
```

```console runnable
$ ls -1 obh.so obh2.so
obh.so
obh2.so
```

```console runnable
$ make 2>&1 | tail -1
make: Nothing to be done for 'all'.
```

## A cluster of your own

Everything from here on is read out of the server log, and the course cluster's log is written by the account the server runs as and is not readable by ours. A cluster of our own solves that, and it is also the honest setting for the rest of the lesson: a module in `shared_preload_libraries` is a decision about a whole server, and practising it on one you can restart is the difference between a lesson and an outage.

```console runnable
$ initdb -D pgd -U learner --auth=trust -E UTF8 2>&1 | tail -4
Success. You can now start the database server using:

    pg_ctl -D pgd -l logfile start
```

```console runnable
$ printf 'port = 5440\nunix_socket_directories = %s\nshared_buffers = 16MB\nmax_connections = 20\nlog_line_prefix = %s\n' "'/home/learner/lab/hooks'" "''" >> pgd/postgresql.conf
```

```console runnable
$ tail -5 pgd/postgresql.conf
port = 5440
unix_socket_directories = '/home/learner/lab/hooks'
shared_buffers = 16MB
max_connections = 20
log_line_prefix = ''
```

Five lines: a port of its own so that it does not collide with the course cluster on 5432, a socket directory we can write to, a deliberately small buffer pool because this cluster is here to be restarted rather than to hold anything, a connection limit to match, and an empty log line prefix so that the readings below are the message and nothing else.

```console runnable
$ pg_ctl -D pgd -l pg.log start
waiting for server to start.... done
server started
```

```console runnable
$ grep -c '' pg.log
6
```

```console runnable
$ sed -n '1,3p' pg.log | sed -E 's/, compiled by.*//'
LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu
LOG:  listening on IPv6 address "::1", port 5440
LOG:  listening on IPv4 address "127.0.0.1", port 5440
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select current_setting('port') as port, current_user as role, current_setting('data_directory') as data"
5440|learner|/home/learner/lab/hooks/pgd
```

The data directory is under our home, the role is ours, and the port is the one we asked for. This cluster trusts anybody who can reach it, which is nobody but us, because it listens on the loopback address only and the sandbox is one machine.

## Loading it

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -c "load '/home/learner/lab/hooks/obh.so'"
LOAD
```

```console runnable
$ grep -a "obh:" pg.log | sed -E 's/process [0-9]+/process <the backend pid>/'
LOG:  obh: loaded into process <the backend pid>
```

The statement returned `LOAD` and the log line from `_PG_init` arrived, which together say that the library was opened and its entry point ran. The line after it in the log is there because of how the server reports a message raised while a statement is running:

```console runnable
$ grep -a -A1 "obh:" pg.log | tail -1
STATEMENT:  load '/home/learner/lab/hooks/obh.so'
```

That is the statement that caused the message, attached to it by the error reporting machinery rather than by us. It is worth noticing now because it is how most of the server's own log lines get their context, and it is the subject of the lesson on memory contexts and errors.

## What the counters say

The counters are the point of the module, so the next few readings are arithmetic. A session loads the library, creates the function that reads the counters, and reads them:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load '/home/learner/lab/hooks/obh.so'" -c "create function obh_counts() returns text as '/home/learner/lab/hooks/obh.so' language c strict" -tAc "select obh_counts() as executed_planned_utility"
0 1 1
```

Nothing has executed, one thing has been planned, one thing was a utility statement. The planned one is the very statement doing the reading, because the planner runs before the executor; the utility one is the `create function`. The `load` itself is not counted, because the hooks were installed during it.

Two queries, then the reading:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load '/home/learner/lab/hooks/obh.so'" -c "select 1" -c "select 2" -tAc "select obh_counts() as executed_planned_utility"
1
2
2 3 0
```

Two executed, three planned, and nothing utility: the third plan is again the reading's own. Now the same thing with two statements that plan but do not run:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load '/home/learner/lab/hooks/obh.so'" -c "explain select 1" -c "explain select 2" -tAc "select obh_counts() as executed_planned_utility"
Result  (cost=0.00..0.01 rows=1 width=4)
Result  (cost=0.00..0.01 rows=1 width=4)
2 3 2
```

An `explain` is a utility statement, so the utility count is two. It planned both queries, so with the reading's own plan that is three. And the executor count is two, which surprises people: an `explain` without `analyze` does start and end the executor, with a flag that says do not actually run it, which is how it gets the row estimates and the plan shape it prints.

Three statements that the executor mostly does not see:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load '/home/learner/lab/hooks/obh.so'" -c "create table obt (a int)" -c "create table obt2 as select 1 as a" -c "drop table obt, obt2" -tAc "select obh_counts() as executed_planned_utility"
1 2 3
```

Three utility statements, one execution, two plans. The execution and one of the plans are the `create table as`, which is a utility statement that contains a query; the other plan is the reading's own. A plain `create table` is parsed and executed entirely inside the utility processor, and the planner and the executor never hear about it, which is why a module that only hooks the executor sees nothing of your schema changes and a module that hooks the utility processor sees all of them.

A connection that never loaded the library:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select obh_counts() as a_session_that_never_loaded_it" 2>&1 | tail -1
0 0 0
```

Zero, zero, zero, which is not a refusal: the function row names the library, so calling the function opened it, which installed the hooks in this process too, a moment too late to count anything. The counters are per process, and this process is new.

## Once per process

```console runnable
$ grep -a -c "obh: loaded" pg.log
6
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load '/home/learner/lab/hooks/obh.so'" -c "load '/home/learner/lab/hooks/obh.so'" -c "load '/home/learner/lab/hooks/obh.so'" > /dev/null; grep -a -c "obh: loaded" pg.log
7
```

The count went up by one for a session that issued three `load` statements for the same file. A library already open in a process is not opened again, and `_PG_init` is not called again. That is why a `load` of something already preloaded is harmless, and why a module cannot tell how many times somebody asked for it.

## The hooks there are

A hook is a global function pointer declared in a header, which the server reads at the point it has reached and calls if it is not null. There is no list of them anywhere in the documentation, because there is no list anywhere in the server either: they are declared where the code that calls them lives. Twenty header files have one:

```console runnable
$ S=$(pg_config --includedir-server); grep -rl "_hook;" $S --include=*.h | sed "s|$S/||" | sort | tr '\n' ' '; echo
catalog/objectaccess.h commands/explain.h commands/explain_state.h commands/user.h executor/executor.h fmgr.h libpq/auth.h libpq/libpq-be.h miscadmin.h optimizer/paths.h optimizer/plancat.h optimizer/planner.h parser/analyze.h parser/parse_node.h storage/ipc.h tcop/utility.h utils/elog.h utils/guc_tables.h utils/lsyscache.h utils/selfuncs.h 
```

```console runnable
$ S=$(pg_config --includedir-server); grep -rh -o "[A-Za-z_]*_hook;" $S --include=*.h | sort -u | grep -c ""
38
```

Thirty eight of them, and the names say what each one is for:

```console runnable
$ S=$(pg_config --includedir-server); grep -rh -o "[A-Za-z_]*_hook;" $S --include=*.h | sed 's/;$//' | sort -u | tr '\n' ' '; echo
ClientAuthentication_hook ExecutorCheckPerms_hook ExecutorEnd_hook ExecutorFinish_hook ExecutorRun_hook ExecutorStart_hook ExplainOneQuery_hook ProcessUtility_hook assign_hook check_hook check_password_hook create_upper_paths_hook emit_log_hook explain_get_index_name_hook explain_per_node_hook explain_per_plan_hook explain_validate_options_hook fmgr_hook get_attavgwidth_hook get_index_stats_hook get_relation_info_hook get_relation_stats_hook join_search_hook ldap_password_hook needs_fmgr_hook object_access_hook openssl_tls_init_hook p_coerce_param_hook p_paramref_hook p_post_columnref_hook p_pre_columnref_hook planner_hook post_parse_analyze_hook set_join_pathlist_hook set_rel_pathlist_hook shmem_request_hook shmem_startup_hook show_hook 
```

The ones in the parser, planner, executor and utility directories are the path a statement takes:

```console runnable
$ S=$(pg_config --includedir-server); grep -rh -o "[A-Za-z_]*_hook;" $S/executor $S/optimizer $S/tcop $S/parser --include=*.h | sed 's/;$//' | sort -u | tr '\n' ' '; echo
ExecutorCheckPerms_hook ExecutorEnd_hook ExecutorFinish_hook ExecutorRun_hook ExecutorStart_hook ProcessUtility_hook create_upper_paths_hook get_relation_info_hook join_search_hook p_coerce_param_hook p_paramref_hook p_post_columnref_hook p_pre_columnref_hook planner_hook post_parse_analyze_hook set_join_pathlist_hook set_rel_pathlist_hook 
```

Reading them in order is reading the life of a statement. `post_parse_analyze_hook` fires when the parse tree has become a query tree, which is where a module that rewrites or records statements gets its chance. `planner_hook` wraps the whole of planning. `set_rel_pathlist_hook` and `set_join_pathlist_hook` and `create_upper_paths_hook` and `join_search_hook` are inside it, and are how an extension adds a scan type or a join type or replaces the join order search altogether. `ExecutorStart_hook` and `ExecutorRun_hook` and `ExecutorFinish_hook` and `ExecutorEnd_hook` are the four stages of running it, `ExecutorCheckPerms_hook` is the permission check, and `ProcessUtility_hook` is the branch for everything that is not a query. The four `p_` ones are a different kind: they are not globals but fields in the parser's state, which is how an extension gives meaning to a column reference or a parameter the server would otherwise refuse.

The rest are everywhere else:

```console runnable
$ S=$(pg_config --includedir-server); grep -rh -o "[A-Za-z_]*_hook;" $S/libpq $S/utils $S/catalog $S/commands $S/storage --include=*.h | sed 's/;$//' | sort -u | tr '\n' ' '; echo
ClientAuthentication_hook ExplainOneQuery_hook assign_hook check_hook check_password_hook emit_log_hook explain_get_index_name_hook explain_per_node_hook explain_per_plan_hook explain_validate_options_hook get_attavgwidth_hook get_index_stats_hook get_relation_stats_hook ldap_password_hook object_access_hook openssl_tls_init_hook shmem_startup_hook show_hook 
```

`ClientAuthentication_hook` and `check_password_hook` and `ldap_password_hook` and `openssl_tls_init_hook` are the four an authentication module uses, and they are the reason a module is a security decision as much as a performance one. `object_access_hook` fires when an object is created, altered, dropped or looked at, which is what an audit module and a label-based access control module both hook. `emit_log_hook` is every log message. `shmem_request_hook` and `shmem_startup_hook` are how a module asks for shared memory and initialises it, and both only work from a library loaded into the postmaster. `assign_hook` and `check_hook` and `show_hook` are per-setting rather than global, and belong to the lesson on settings. The `get_relation_stats_hook` family is how an extension supplies statistics the collector never gathered. `explain_per_node_hook` and the three beside it are new enough that the extensions using them are still being written.

A declaration is three lines, and this is the one our module used:

```console runnable
$ S=$(pg_config --includedir-server); grep -n -A3 "typedef void (\*ExecutorEnd_hook_type)" $S/executor/executor.h
89:typedef void (*ExecutorEnd_hook_type) (QueryDesc *queryDesc);
90-extern PGDLLIMPORT ExecutorEnd_hook_type ExecutorEnd_hook;
91-
92-/* Hook for plugins to get control in ExecCheckPermissions() */
```

The type, the variable, and in the comment the place in the server it is called from. And for every hook that replaces something the server would have done, there is a function with the server's own implementation under a name that says so:

```console runnable
$ S=$(pg_config --includedir-server); grep -n "standard_ExecutorEnd\|standard_planner\|standard_ProcessUtility" $S/executor/executor.h $S/optimizer/planner.h $S/tcop/utility.h | sed -E 's/^.*server\///'
executor/executor.h:240:extern void standard_ExecutorEnd(QueryDesc *queryDesc);
optimizer/planner.h:41:extern PlannedStmt *standard_planner(Query *parse, const char *query_string,
tcop/utility.h:85:extern void standard_ProcessUtility(PlannedStmt *pstmt, const char *queryString,
```

That function is what makes the chain possible, and it is the subject of the next section.

## The chain

A hook is one pointer and there may be two modules that want it. The convention that makes that work is three lines long, and our module keeps it:

```console runnable
$ sed -n '13,16p' obh.c
/* the hook pointers as we found them, so the next module in the chain still runs */
static ExecutorEnd_hook_type prev_ExecutorEnd = NULL;
static planner_hook_type prev_planner = NULL;
static ProcessUtility_hook_type prev_ProcessUtility = NULL;
```

Save what was there, install yours, and call what was there from inside yours. If every module does that, the hooks form a chain in reverse order of loading, and every link runs. If one module does not, the chain stops there, and the modules loaded before it stop seeing anything. Our second module breaks it deliberately, in one hook out of two:

```console runnable
$ sed -n '29,40p' obh2.c
obh2_planner(Query *parse, const char *query_string, int cursorOptions,
			 ParamListInfo boundParams)
{
	obh2_planned++;
	/* and here, deliberately, the convention broken: the chain ends here */
	return standard_planner(parse, query_string, cursorOptions, boundParams);
}

void
_PG_init(void)
{
	ereport(LOG, (errmsg("obh2: loaded into process %d", MyProcPid)));
```

It chains the executor hook and does not chain the planner hook. Load both modules into one session and the two of them disagree:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load '/home/learner/lab/hooks/obh.so'" -c "load '/home/learner/lab/hooks/obh2.so'" -c "create function obh2_counts() returns text as '/home/learner/lab/hooks/obh2.so' language c strict" -c "select 1" -c "select 2" -c "select 3" -tAc "select obh_counts() as obh_executed_planned_utility" -tAc "select obh2_counts() as obh2_executed_planned"
1
2
3
3 0 2
4 5
```

The first reading is the first module: three executions, no plans, two utility statements. The second is the second module: four executions, five plans. Both counted the executor correctly, because both are in that chain, and the difference of one is only which statement each was reading its own counter during. But the first module's plan count is zero, after five statements that were all planned, because the second module took the planner hook and never passed the call on. Nothing refused that and nothing warned: the statements all worked, the second module's numbers are all right, and a counter in another module silently stopped.

That is the kind of bug a module can have, and the reason to read the source of anything you preload. It is also why the order in the setting matters: a chain-breaking module loaded last breaks everything, and loaded first breaks nothing.

```console runnable
$ grep -a "obh2:" pg.log | sed -E 's/process [0-9]+/process <the backend pid>/' | tail -1
LOG:  obh2: loaded into process <the backend pid>
```

## Putting it where the server looks

A `load` with a full path is how you try a module. A module people install is copied into the server's library directory, which makes it nameable without a path, and that is what the makefile's install target does:

```console runnable
$ sudo make install 2>&1 | grep -E "install -c" | sed -E "s/ -c -m ([0-9]+) / mode \1 /"
/usr/bin/install mode 755  obh.so obh2.so '/usr/lib/postgresql/18/lib/'
/usr/bin/install mode 644 obh.bc '/usr/lib/postgresql/18/lib/bitcode'/obh/./
/usr/bin/install mode 644 obh2.bc '/usr/lib/postgresql/18/lib/bitcode'/obh2/./
```

```console runnable
$ stat -c "%a %U:%G %n" /usr/lib/postgresql/18/lib/obh.so /usr/lib/postgresql/18/lib/obh2.so
755 root:root /usr/lib/postgresql/18/lib/obh.so
755 root:root /usr/lib/postgresql/18/lib/obh2.so
```

```console runnable
$ ls -1 /usr/lib/postgresql/18/lib/bitcode/obh /usr/lib/postgresql/18/lib/bitcode/obh2
/usr/lib/postgresql/18/lib/bitcode/obh:
obh.bc

/usr/lib/postgresql/18/lib/bitcode/obh2:
obh2.bc
```

Two libraries and two bitcode files, owned by root in a directory owned by root, which is the same arrangement the extension in [[extending-sql]] needed and for the same reason: the server reads these files as the account it runs as, and nothing in your home directory is any of its business.

Now there are two copies of the same code on this machine, and the server will cheerfully open both:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load 'obh'" -c "select 1" -c "select 2" -tAc "select obh_counts() as the_copy_from_the_lab_directory"
1
2
0 0 0
```

The `load 'obh'` opened the installed copy, whose hooks counted the two queries. The function row, though, still names the file in the lab directory, so calling it opened that file as well, as a second library with its own set of static variables, and read its counters, which are zero. The log proves there were two:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load 'obh'" -c "load '/home/learner/lab/hooks/obh.so'" > /dev/null; grep -a -c "obh: loaded" pg.log
12
```

A library is identified by the path it was opened from, not by what is in it. Two names for one file are two modules in one process, each with its own globals, each with its own link in every chain. It is a mistake you make once.

The fix is to name the installed one in the function row too, which is the `probin` column:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "drop function obh_counts" -c "create function obh_counts() returns text as 'obh', 'obh_counts' language c strict" -c "select prosrc, probin from pg_proc where proname = 'obh_counts'" -tAc "select 1"
obh_counts|obh
1
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "load 'obh'" -c "select 1" -c "select 2" -tAc "select obh_counts() as executed_planned_utility"
1
2
2 3 0
```

## Preloading into every session

A `load` statement means every session that wants the module has to say so. The next setting up does it for all of them:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "alter system set session_preload_libraries = 'obh'" -c "select pg_reload_conf()" > /dev/null; grep -n "session_preload" pgd/postgresql.auto.conf
3:session_preload_libraries = 'obh'
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select setting, pending_restart from pg_settings where name = 'session_preload_libraries'"
obh|f
```

That is written into `postgresql.auto.conf` by the `alter system` statement and read by the reload, and because its context is `superuser` rather than `postmaster` there is nothing pending: the next connection to arrive will have the module in it, with no statement of its own:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "select 1" -c "select 2" -tAc "select obh_counts() as with_no_load_statement"
1
2
2 3 0
```

Two executions and three plans, in a session that never said `load`. And when the setting is taken away again, a new session is back to a module that is only opened when its function is called:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "alter system reset session_preload_libraries" -c "select pg_reload_conf()" > /dev/null; psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select obh_counts() as and_now" 2>&1 | tail -1
0 0 0
```

So `session_preload_libraries` is the setting for a module that has to be in every session and does not need to be in the server: an instrumentation module, a module that installs a parser hook, a module that logs what a connection did. It costs one library open per connection, and it can be changed without a restart.

## What a session cannot preload

Some modules need more than a session. The statement counter from [[the-supplied-modules]] is the example, and the error says so exactly:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -c "create extension pg_stat_statements" 2>&1 | tail -1
CREATE EXTENSION
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -c "select count(*) from pg_stat_statements" 2>&1 | tail -1
ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
```

The extension was created, which is a schema change and nothing more: a view and some functions pointing at a library. The query failed because the thing those functions read is a block of shared memory that has to be reserved before any connection exists, and the only place to ask for it is the postmaster. A module that needs shared memory, or a background worker, or to be inside the server before recovery finishes, has exactly one way in.

## Preloading into the server

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "alter system set shared_preload_libraries = 'obh', 'pg_stat_statements'" -c "select pg_reload_conf()" > /dev/null; grep -n "shared_preload" pgd/postgresql.auto.conf
3:shared_preload_libraries = 'obh, pg_stat_statements'
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select setting, pending_restart from pg_settings where name = 'shared_preload_libraries'"
|t
```

The setting is written and the running server still reports its old value, which is empty, with `pending_restart` true. That column is the server telling you that the file and the process disagree. A restart is the only way to make them agree, and in a cluster of our own that is a sentence:

```console runnable
$ N=$(grep -a -c "obh: loaded" pg.log); pg_ctl -D pgd -l pg.log -m fast restart > /dev/null; echo "lines before the restart: $N"; grep -a -c "obh: loaded" pg.log
lines before the restart: 18
19
```

One new log line, which is the postmaster opening the library before it forked anything. And now the value the server reports is the one in the file:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select current_setting('shared_preload_libraries')"
obh, pg_stat_statements
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "select 1" -c "select 2" -tAc "select obh_counts() as executed_planned_utility"
1
2
2 3 0
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select obh_counts() as a_second_connection"
0 1 0
```

```console runnable
$ grep -a -c "obh: loaded" pg.log
19
```

Two sessions, both with the module in them, and no new log lines for either. That is the difference the setting buys: `_PG_init` ran once, in the postmaster, and every backend inherits the result through the fork rather than opening the library again. The counters are still per process, because the fork copies them, which is why the second session sees its own small numbers rather than the first session's.

And the statement counter works, because it was there when the postmaster asked its modules how much shared memory they wanted:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "select count(*) from pg_class" > /dev/null; psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select count(*) > 0 as it_has_rows_now from pg_stat_statements"
t
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select (select count(*) from pg_shmem_allocations where name like 'pg_stat_statements%') as from_the_one_that_asked, (select count(*) from pg_shmem_allocations where name like 'obh%') as from_ours"
2|0
```

Two allocations under its name and none under ours, which is the reading that says what our module did not do. Asking for shared memory is `shmem_request_hook` and `shmem_startup_hook`, two of the thirty eight, and both of them are only called in a process that is in `shared_preload_libraries`. That is the whole of why the setting exists.

## A library that is not there

The cost of that setting is in the next four readings. A module named there is loaded by the postmaster, before there is any way to tell you about a problem except the log, and a postmaster that cannot load one of its libraries does not start:

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -q -c "alter system set shared_preload_libraries = 'obh_misspelled'" > /dev/null; grep -n "shared_preload" pgd/postgresql.auto.conf
3:shared_preload_libraries = 'obh_misspelled'
```

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null; pg_ctl -D pgd -l pg.log start 2>&1 | tail -3
waiting for server to start.... stopped waiting
pg_ctl: could not start server
Examine the log output.
```

```console runnable
$ grep -a "FATAL" pg.log | tail -1
FATAL:  could not access file "obh_misspelled": No such file or directory
```

No server, no connection, and a message that is only in the log file. This is the one real risk of server side code as an operational matter: a module installed on a machine, named in a setting, and then renamed or upgraded or packaged away, and the server will not come back up. There is no statement that fixes it, because there is no server to run a statement on. The fix is a text editor:

```console runnable
$ sed -i "s/^shared_preload_libraries = .*/shared_preload_libraries = 'obh'/" pgd/postgresql.auto.conf; grep -n "shared_preload" pgd/postgresql.auto.conf
3:shared_preload_libraries = 'obh'
```

```console runnable
$ pg_ctl -D pgd -l pg.log start 2>&1 | tail -1
server started
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select current_setting('shared_preload_libraries')"
obh
```

## The one a user may ask for

The third setting is the one anybody may set, and it has a restriction instead of a privilege:

```console runnable
$ PGOPTIONS='-c local_preload_libraries=obh' psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select 1" 2>&1 | tail -1
psql: error: connection to server at "127.0.0.1", port 5440 failed: FATAL:  could not access file "$libdir/plugins/obh": No such file or directory
```

The path it looked in is not the library directory but a subdirectory of it, and that directory does not exist:

```console runnable
$ ls -d /usr/lib/postgresql/18/lib/plugins 2>&1 | tail -1
ls: cannot access '/usr/lib/postgresql/18/lib/plugins': No such file or directory
```

```console runnable
$ sudo install -d -m 755 /usr/lib/postgresql/18/lib/plugins; sudo install -m 755 obh.so /usr/lib/postgresql/18/lib/plugins/obh.so; ls -1 /usr/lib/postgresql/18/lib/plugins
obh.so
```

```console runnable
$ PGOPTIONS='-c local_preload_libraries=obh' psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select 1 as it_connected"
1
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select context, vartype, short_desc from pg_settings where name = 'local_preload_libraries'"
user|string|Lists unprivileged shared libraries to preload into each backend.
```

So `local_preload_libraries` is for a module that an ordinary user may choose, and the control is not who may set the setting but who may put a file in that directory, which is whoever administers the machine. A module placed there is a module the administrator has decided is safe for anybody: the usual example is a client-side debugging aid that hooks the parser or the planner and nothing else. Notice also that the failure is at connection time and fatal, which means a user who sets it to something that is not there cannot connect at all until they unset it.

## No way back out

There is no way to unload a library. There used to be a counterpart to the entry point for that, and it is not in the headers any more:

```console runnable
$ S=$(pg_config --includedir-server); grep -r -c "_PG_fini" $S/fmgr.h; grep -n -A6 "Declare _PG_init centrally" $S/fmgr.h | tail -5
0
430- * declarations avoids each extension having to add that.  Any existing
431- * declarations in extensions will continue to work if fmgr.h is included
432- * before them, otherwise compilation for Windows will fail.
433- */
434-extern PGDLLEXPORT void _PG_init(void);
```

A hook, once installed, stays installed for the life of the process, which for a preloaded module is the life of the server. A module can be taken off a machine, and a setting can stop naming it, and both only affect processes that start afterwards. Every running connection keeps the code it has.

That is the asymmetry worth carrying into the rest of the module. A row in a catalogue can be dropped. A library in a process cannot be.

## What MySQL has

MySQL loads compiled code too, and the shape of what it loads is a fixed set of interfaces rather than a set of pointers you may take:

```console runnable
$ mysql learner -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by plugin_type"
plugin_type	n
AUDIT	2
AUTHENTICATION	4
DAEMON	2
FTPARSER	1
INFORMATION SCHEMA	27
STORAGE ENGINE	13
```

Six kinds, and that list is the whole of what a compiled extension there may be. An audit plugin gets called for events the server defines, an authentication plugin implements a handshake, a full text parser tokenises, a storage engine stores, an information schema plugin adds a table, a daemon just runs. There is nothing corresponding to taking over the planner, because the planner has no pointer for you to take.

What there is, and Postgres has no equivalent of, is a table that says which plugins to load at startup:

```console runnable
$ mysql learner -e "select * from mysql.plugin"
name	dl
auth_socket	auth_socket.so
```

One row, which is why this server has the socket authentication plugin loaded. That table is the nearest thing in the engine to `shared_preload_libraries`, and the difference is that it is a table in a database rather than a line in a configuration file, so a plugin can be added for the next startup with a statement.

The two kinds that are closest to a hook are these:

```console runnable
$ mysql learner -e "select plugin_name, plugin_type, plugin_status, load_option from information_schema.plugins where plugin_type in ('AUDIT', 'DAEMON') order by plugin_name"
plugin_name	plugin_type	plugin_status	load_option
daemon_keyring_proxy_plugin	DAEMON	ACTIVE	FORCE
mysqlx	DAEMON	ACTIVE	ON
mysqlx_cache_cleaner	AUDIT	ACTIVE	ON
sha2_cache_cleaner	AUDIT	ACTIVE	FORCE
```

Both of those audit plugins are the server's own, and both are there to clean a cache when something happens, which is exactly what a hook is for. And the statement that would add one of ours fails the same way every compiled thing in [[extending-sql]] failed:

```console runnable
$ mysql learner -e "install plugin obh soname 'obh.so'" 2>&1 | tail -1
ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/obh.so' (errno: 11 /usr/lib/mysql/plugin/obh.so: cannot open shared object file: No such file or directory)
```

```console runnable
$ mysql learner -e "show variables like 'plugin_dir'"
Variable_name	Value
plugin_dir	/usr/lib/mysql/plugin/
```

The loader is looking in one directory, with no path allowed and no signature checked, which is the arrangement the type lesson met. There is no equivalent of a `load` statement for a session, no equivalent of a session preload, and no equivalent of the user one: a plugin is a server-wide fact, installed by a statement or by a row, and that is the only granularity there is.

## What SQLite has

SQLite has hooks and nothing else: no process to load a library into, because the library is your program. Every one of them is a function you call against one connection, passing a pointer to your own function, and the two the command line tool exposes are enough to see what that looks like from outside. One is the statement trace:

```console runnable
$ sqlite3 /var/tmp/hk.db "create table t (a int)" "insert into t values (1)" ".trace stdout" "select count(*) from t"
select count(*) from t;
1
```

```console runnable
$ sqlite3 /var/tmp/hk.db ".trace --stmt stdout" "insert into t values (2)" "select count(*) from t"
insert into t values (2);
select count(*) from t;
2
```

That is the tool registering a tracer against its connection and printing what the tracer is handed, which is the statement about to run. The other is the authorizer:

```console runnable
$ sqlite3 /var/tmp/hk.db ".auth ON" "select count(*) from t"
authorizer: SELECT NULL NULL NULL NULL
authorizer: FUNCTION NULL "count" NULL NULL
authorizer: READ "t" "" NULL NULL
2
```

Three callbacks for one query: the statement kind, the function it resolved, and the column it is about to read, each one a chance for the program to say no. That is the same idea as `object_access_hook` and `ExecutorCheckPerms_hook` together, in a form that is checked at prepare time, and it is what safe mode is built on:

```console runnable
$ sqlite3 --help 2>&1 | grep -E "safe|nonce"
   -nonce STRING        set the safe-mode escape nonce
   -safe                enable safe-mode
   -unsafe-testing      allow unsafe commands and modes for testing
```

The others have no command line form because they have no meaning outside a program: a commit hook and a rollback hook that fire at the end of a transaction, an update hook that fires per row changed, a preupdate hook that can see the old row, a progress handler that fires every so many instructions, and a busy handler for a locked database. Registered from C, against one connection, with no catalogue and no setting, which is the same answer this engine has given to every question in this module and the one before it.

## Clearing up

```console runnable
$ pg_ctl -D pgd -m fast stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ psql -w -X -h 127.0.0.1 -p 5440 -d postgres -tAc "select 1" 2>&1 | head -1
psql: error: connection to server at "127.0.0.1", port 5440 failed: Connection refused
```

```console runnable
$ sudo /bin/rm -rf /usr/lib/postgresql/18/lib/plugins; sudo make uninstall 2>&1 | grep -c ""
5
```

```console runnable
$ ls /usr/lib/postgresql/18/lib/obh.so /usr/lib/postgresql/18/lib/plugins 2>&1 | tail -2
ls: cannot access '/usr/lib/postgresql/18/lib/obh.so': No such file or directory
ls: cannot access '/usr/lib/postgresql/18/lib/plugins': No such file or directory
```

```console runnable
$ make clean 2>&1 | tr '\n' ' ' | tr -s ' '; echo
rm -f obh.so obh2.so obh.o obh2.o \ obh.bc obh2.bc 
```

```console runnable
$ /bin/rm -rf pgd pg.log make.log; ls -1 | tr '\n' ' '; echo
Makefile obh.c obh2.c 
```

The library is gone from the directory the server reads, the plugins directory with it, the objects and the bitcode are gone from the lab directory, and the cluster's data directory and log are gone too. What is left is the three files we started with, which are the source of two modules and four lines of makefile.

And the course cluster, which this lesson never touched:

```console runnable
$ ps -o args -C postgres --no-headers | grep -c "18/main"
9
```

```console runnable
$ ls /dev/shm | grep -c "PostgreSQL"
2
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) as extensions_in_the_course_database from pg_extension"
1
```

Nine processes, two shared memory segments and one extension, all of them the course cluster's own. The lesson ran a server of its own on another port, restarted it four times, failed to start it once, and left the one that matters alone.

## What to remember

A module is a shared library with one entry point. The server opens the file, calls a function called `_PG_init` by that exact name, and that function's whole job is to put pointers to your functions into the server's hook variables. There is no registration, no manifest and no catalogue row.

A connection is a process, so a library loaded into a connection is loaded into that process. Static variables in your module are per connection, which makes counters easy and shared state a different problem with a different setting.

Thirty eight hooks are declared across twenty header files, and the set is not documented anywhere as a list because the server has no list: each one is declared beside the code that calls it. The ones on the statement path are the parser, the planner, the four executor stages and the utility processor.

Every hook you install should save the previous value and call it. A module that does not is a module that silently switches off every module loaded before it, and nothing in the server will tell you.

A `load` statement is one session. `session_preload_libraries` is every session and needs a reload. `shared_preload_libraries` is the postmaster and needs a restart, and it is the only one that gets shared memory, background workers and the chance to be there before recovery.

`pending_restart` in the settings view is the server telling you that the file and the running process disagree.

A missing library named in `shared_preload_libraries` means a server that will not start, and the only evidence is in the log. Nothing in SQL can fix it, because nothing in SQL is running.

`local_preload_libraries` may be set by anybody, and the control is the directory it is restricted to, which is a subdirectory of the library directory that does not exist until somebody with root makes it.

There is no way to unload a library. A hook installed in a process stays for the life of that process.

MySQL has six fixed plugin interfaces and a table that says which to load at startup, and no way to take a pointer the server did not offer. SQLite has hooks only, every one of them a C call against one connection, with the trace and the authorizer being the two the command line tool exposes.
```quiz
id: q-hk-module
question: "What makes a shared library a server module?"
options:
  - text: "The server opens the file and calls a function in it called _PG_init, by that exact name, and that function installs whatever it wants to install"
    correct: true
    explain: "The name is the whole interface. There is no registration call, no manifest and no catalogue row: the server looks up that one symbol, calls it, and whatever the function did to the server's hook variables is now in effect for that process."
  - text: "A row in a catalogue that lists the module and the hooks it wants"
    why: "There is no catalogue of modules and no catalogue of hooks. A module leaves no row behind anywhere, which is part of why a missing one is only visible in the log."
  - text: "A create module statement, which validates the library before registering it"
    why: "No such statement exists. The ways in are a load statement and three settings, and none of them validates anything beyond the file being openable."
  - text: "An extension script that declares the library and its entry point"
    why: "An extension is a set of catalogue rows and a version. A module is a library in a process. Many extensions ship one, but neither needs the other."
```
```quiz
id: q-hk-process
question: "A module counts the statements it sees in a static C variable. What is that counter counting?"
options:
  - text: "The statements of one connection, because a connection is a process and the library was loaded into that process"
    correct: true
    explain: "Every backend is a separate process with its own copy of the library's globals. Two connections with the same module loaded have two independent counters, and neither can see the other's."
  - text: "Every statement the server has run since it started"
    why: "That would need shared memory, which a module has to ask for explicitly, and may only ask for when it is loaded by the postmaster."
  - text: "Every statement of every connection that loaded the module"
    why: "There is nothing shared between those connections. Each one has its own process and its own copy of the variable."
  - text: "The statements of one transaction, since the counter is reset at commit"
    why: "Nothing resets it. It is an ordinary C variable and it lives as long as the process does."
```
```quiz
id: q-hk-where
question: "Where are the hooks a module can install declared?"
options:
  - text: "In the server header files, each one beside the code that calls it, which is how twenty headers come to have one"
    correct: true
    explain: "There is no central list, in the headers or in the documentation, because the server has no central list either. A hook is a global function pointer declared where the call site lives, which is why finding them means reading the headers."
  - text: "In one header listing every hook the server offers"
    why: "No such header exists. The declarations are spread across the executor, planner, parser, utility, authentication, logging and catalogue headers."
  - text: "In a system view, so that a module can ask which hooks are available"
    why: "Nothing in SQL knows about hooks at all. They are C variables in the server binary."
  - text: "In the extension control file, which lists the hooks the extension will install"
    why: "A control file holds a version, a comment and a few flags. It says nothing about what the library does when it is opened."
```
```quiz
id: q-hk-chain
question: "Why should a hook function save the previous value of the hook and call it?"
options:
  - text: "So that two modules can both install the same hook, with every link in the chain still running"
    correct: true
    explain: "The hook is one pointer. A module that overwrites it without keeping the old value switches off every module loaded before it, and nothing refuses that or warns about it: the statements keep working and somebody else's counter silently stops."
  - text: "Because the server refuses to install a hook that does not chain"
    why: "The server has no way to tell. Installing a hook is an assignment to a variable, and there is no check of any kind."
  - text: "So that the module can be unloaded later and the previous hook restored"
    why: "There is no way to unload a library. The saved pointer is for the chain, not for unwinding."
  - text: "Because the hook will not be called at all unless the previous value is saved first"
    why: "A hook that overwrites the pointer is called perfectly well. It is the modules before it that stop being called."
```
```quiz
id: q-hk-shared
question: "What does shared_preload_libraries make possible that session_preload_libraries does not?"
options:
  - text: "Asking for shared memory, starting background workers, and being in the server before any connection exists"
    correct: true
    explain: "The two shared memory hooks are only called in a process that was loaded by the postmaster, and shared memory has to be reserved before the postmaster forks anything. That is why the statement counter refuses to work any other way."
  - text: "Nothing: it is the same loading with a different privilege requirement"
    why: "Both load the library, but only one of them loads it into the postmaster, and the things that need the postmaster are exactly what the setting is for."
  - text: "Loading the library without a restart"
    why: "The opposite. Its context is postmaster, so a change to it needs a restart, while the session setting takes effect at the next connection."
  - text: "Installing hooks, which a session preloaded library may not do"
    why: "A session preloaded library installs hooks perfectly well, and so does a plain load statement."
```
```quiz
id: q-hk-pending
question: "The settings view reports an empty value with pending_restart true. What does that mean?"
options:
  - text: "The configuration file now says something the running process cannot adopt without restarting, so the two disagree"
    correct: true
    explain: "The value column is what this process is actually using and the flag is the server telling you the file has moved on. Until the restart, nothing has changed about how the server behaves."
  - text: "The restart has been scheduled and will happen at the next checkpoint"
    why: "Nothing is scheduled. The server will carry on with the old value indefinitely until somebody restarts it."
  - text: "The setting was written with a value the server rejected"
    why: "A rejected value is an error at the time of the statement. This flag is about a value that was accepted and cannot take effect yet."
  - text: "The library has been loaded but its hooks are not installed yet"
    why: "The flag is about configuration, not about libraries. It appears for every postmaster context setting that has been changed and not yet restarted into."
```
```quiz
id: q-hk-missing
question: "A cluster has a library named in shared_preload_libraries and the file is not there. What happens?"
options:
  - text: "The server does not start, and the reason is in the log file and nowhere else"
    correct: true
    explain: "The postmaster opens its preloaded libraries before there is any connection to report to, so a failure there is fatal and silent except for the log. Nothing in SQL can fix it, because nothing in SQL is running."
  - text: "The server starts and the module is simply absent"
    why: "That is what happens for a missing library in the user setting on one connection. For the postmaster setting it is fatal to the whole server."
  - text: "The server starts in single user mode so the setting can be corrected"
    why: "There is no such fallback. The only way back is to edit the configuration file by hand."
  - text: "The server starts and warns on every connection"
    why: "The failure is in the postmaster, before any connection exists, and it is an error rather than a warning."
```
```quiz
id: q-hk-local
question: "local_preload_libraries may be set by any user. What stops that from being a way to run anything?"
options:
  - text: "It will only load from a plugins subdirectory of the library directory, which somebody with root has to create and fill"
    correct: true
    explain: "The control is not who may set the setting but who may put a file in that directory. A module placed there is one the machine's administrator has decided is safe for anybody, and a user who names anything else cannot connect at all."
  - text: "The server checks the library for a signature before loading it"
    why: "There is no signing of any kind. The only check is that the file is openable and has the magic block."
  - text: "The setting is ignored unless the user is a superuser"
    why: "Then it would be the same as the session setting. Its context is user precisely so that it is not ignored."
  - text: "The library is loaded with the privileges of the connecting user rather than the server"
    why: "There is only one set of privileges: the account the server runs as. That is exactly why the directory restriction has to do the work."
```
```quiz
id: q-hk-unload
question: "A module has been taken off the machine and the setting that named it has been reset. What happens to the connections that are running?"
options:
  - text: "They keep the code they have, because there is no way to unload a library from a running process"
    correct: true
    explain: "A hook installed in a process stays for the life of that process. The entry point has no counterpart for unloading, and the one that used to exist was removed from the headers. Only processes that start afterwards are affected."
  - text: "The hooks are uninstalled at the end of the current transaction"
    why: "Nothing walks back through the hook variables. The server does not even know which module installed which pointer."
  - text: "They fail with an error the next time a hooked function is reached"
    why: "The code is already in memory and the file on disk is no longer needed. Removing the file changes nothing for a process that has it open."
  - text: "The server reloads the configuration and the library is closed"
    why: "A reload changes settings. It does not close libraries, and there is no statement or signal that does."
```

```task
id: p-hk-build
title: "A module built and loaded"
folder: /home/learner/lab/hooks-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hooks-t1
  cd /home/learner/lab/hooks-t1
  rm -f source.txt build.txt cluster.txt counts.txt
  rm -f obh.c obh2.c Makefile make.log obh.so obh2.so obh.o obh2.o obh.bc obh2.bc
  rm -rf pgd pg.log
  cat > obh.c <<'OBHC'
  /* obh -- a module that counts what the server does, by installing three hooks. */
  #include "postgres.h"

  #include "executor/executor.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "optimizer/planner.h"
  #include "tcop/utility.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  /* the hook pointers as we found them, so the next module in the chain still runs */
  static ExecutorEnd_hook_type prev_ExecutorEnd = NULL;
  static planner_hook_type prev_planner = NULL;
  static ProcessUtility_hook_type prev_ProcessUtility = NULL;

  /* three counters, private to this backend */
  static int64 obh_executed = 0;
  static int64 obh_planned = 0;
  static int64 obh_utility = 0;

  static void
  obh_ExecutorEnd(QueryDesc *queryDesc)
  {
  	obh_executed++;
  	if (prev_ExecutorEnd)
  		prev_ExecutorEnd(queryDesc);
  	else
  		standard_ExecutorEnd(queryDesc);
  }

  static PlannedStmt *
  obh_planner(Query *parse, const char *query_string, int cursorOptions,
  			ParamListInfo boundParams)
  {
  	obh_planned++;
  	if (prev_planner)
  		return prev_planner(parse, query_string, cursorOptions, boundParams);
  	return standard_planner(parse, query_string, cursorOptions, boundParams);
  }

  static void
  obh_ProcessUtility(PlannedStmt *pstmt, const char *queryString,
  				   bool readOnlyTree, ProcessUtilityContext context,
  				   ParamListInfo params, QueryEnvironment *queryEnv,
  				   DestReceiver *dest, QueryCompletion *qc)
  {
  	obh_utility++;
  	if (prev_ProcessUtility)
  		prev_ProcessUtility(pstmt, queryString, readOnlyTree, context,
  							params, queryEnv, dest, qc);
  	else
  		standard_ProcessUtility(pstmt, queryString, readOnlyTree, context,
  								params, queryEnv, dest, qc);
  }

  void
  _PG_init(void)
  {
  	ereport(LOG, (errmsg("obh: loaded into process %d", MyProcPid)));

  	prev_ExecutorEnd = ExecutorEnd_hook;
  	ExecutorEnd_hook = obh_ExecutorEnd;

  	prev_planner = planner_hook;
  	planner_hook = obh_planner;

  	prev_ProcessUtility = ProcessUtility_hook;
  	ProcessUtility_hook = obh_ProcessUtility;
  }

  PG_FUNCTION_INFO_V1(obh_counts);

  Datum
  obh_counts(PG_FUNCTION_ARGS)
  {
  	char		buf[64];

  	snprintf(buf, sizeof(buf), "%lld %lld %lld",
  			 (long long) obh_executed, (long long) obh_planned,
  			 (long long) obh_utility);
  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }
  OBHC
  cat > Makefile <<'OBHMK'
  MODULES = obh
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBHMK
goal: |
  The lab folder holds the module from the lesson, `obh.c`, and a makefile that builds it. Build it, start a cluster of your own on port 5441, load the module into a session and read what its three counters say about four different kinds of statement.

  1. `source.txt` -- the line count of the source and of the makefile, the lines that declare the magic block and the entry point, how many hooks the entry point installs, and the entry point itself
  2. `build.txt` -- how many commands make ran, the output files those commands named, the library, and what make says the second time
  3. `cluster.txt` -- the port and role and buffer pool of your own cluster, the socket directory it was told to use, how many lines its log has after it started, the log line the module wrote with the process id masked, and how many such lines there are
  4. `counts.txt` -- the three counters after a session that ran two queries, after one that ran two explains, after one that ran three utility statements, and in a session that never loaded the module
hints:
  - 'The makefile is a MODULES line, the path to pg_config, and the include that pulls in the server makefile fragment.'
  - 'initdb needs a data directory and a role; the port and the socket directory go in postgresql.conf afterwards.'
  - 'The default socket directory belongs to another account, so set unix_socket_directories to the lab folder and connect over the loopback address.'
  - 'An explain is a utility statement that plans its query and starts the executor without running it.'
solution: |
  cd /home/learner/lab/hooks-t1
  rm -f source.txt build.txt cluster.txt counts.txt
  grep -c '' obh.c Makefile > source.txt
  grep -n "PG_MODULE_MAGIC\|^_PG_init\|^void" obh.c >> source.txt
  grep -c "_hook = obh_" obh.c >> source.txt
  sed -n '58,71p' obh.c >> source.txt
  make > make.log 2>&1
  grep -c '' make.log > build.txt
  grep -o -E "\-o obh\.(o|so|bc)" make.log | sort | tr '\n' ' ' >> build.txt
  echo >> build.txt
  ls -1 obh.so >> build.txt
  make 2>&1 | tail -1 >> build.txt
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf 'port = 5441\nunix_socket_directories = %s\nshared_buffers = 16MB\nmax_connections = 20\nlog_line_prefix = %s\n' "'/home/learner/lab/hooks-t1'" "''" >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  psql -w -X -h 127.0.0.1 -p 5441 -d postgres -tAc "select current_setting('port') as port, current_user as role, current_setting('shared_buffers') as buffers" > cluster.txt
  psql -w -X -h 127.0.0.1 -p 5441 -d postgres -tAc "select setting from pg_settings where name = 'unix_socket_directories'" >> cluster.txt
  grep -c '' pg.log >> cluster.txt
  psql -w -X -h 127.0.0.1 -p 5441 -d postgres -q -c "load '/home/learner/lab/hooks-t1/obh.so'" -c "create function obh_counts() returns text as '/home/learner/lab/hooks-t1/obh.so', 'obh_counts' language c strict" > /dev/null
  grep -a "obh: loaded" pg.log | sed -E 's/process [0-9]+/process <the backend pid>/' >> cluster.txt
  grep -a -c "obh: loaded" pg.log >> cluster.txt
  psql -w -X -h 127.0.0.1 -p 5441 -d postgres -q -c "load '/home/learner/lab/hooks-t1/obh.so'" -c "select 1" -c "select 2" -tAc "select obh_counts() as two_queries" | tail -1 > counts.txt
  psql -w -X -h 127.0.0.1 -p 5441 -d postgres -q -c "load '/home/learner/lab/hooks-t1/obh.so'" -c "explain select 1" -c "explain select 2" -tAc "select obh_counts() as two_explains" | tail -1 >> counts.txt
  psql -w -X -h 127.0.0.1 -p 5441 -d postgres -q -c "load '/home/learner/lab/hooks-t1/obh.so'" -c "create table obt (a int)" -c "create table obt2 as select 1 as a" -c "drop table obt, obt2" -tAc "select obh_counts() as three_utility_statements" >> counts.txt
  psql -w -X -h 127.0.0.1 -p 5441 -d postgres -tAc "select obh_counts() as a_session_that_never_loaded_it" >> counts.txt
  pg_ctl -D pgd -m fast stop > /dev/null
checks:
  - name: "the source"
    run: cd /home/learner/lab/hooks-t1 && test -s source.txt && cat source.txt
    expect: |
      obh.c:84
      Makefile:4
      11:PG_MODULE_MAGIC;
      58:void
      59:_PG_init(void)
      3
      void
      _PG_init(void)
      {
      	ereport(LOG, (errmsg("obh: loaded into process %d", MyProcPid)));

      	prev_ExecutorEnd = ExecutorEnd_hook;
      	ExecutorEnd_hook = obh_ExecutorEnd;

      	prev_planner = planner_hook;
      	planner_hook = obh_planner;

      	prev_ProcessUtility = ProcessUtility_hook;
      	ProcessUtility_hook = obh_ProcessUtility;
      }
  - name: "the build"
    run: cd /home/learner/lab/hooks-t1 && test -s build.txt && cat build.txt
    expect: |
      3
      -o obh.bc -o obh.o -o obh.so 
      obh.so
      make: Nothing to be done for 'all'.
  - name: "the cluster"
    run: cd /home/learner/lab/hooks-t1 && test -s cluster.txt && cat cluster.txt
    expect: |
      5441|learner|16MB
      /home/learner/lab/hooks-t1
      6
      LOG:  obh: loaded into process <the backend pid>
      1
  - name: "the counters"
    run: cd /home/learner/lab/hooks-t1 && test -s counts.txt && cat counts.txt
    expect: |
      2 3 0
      2 3 2
      1 2 3
      0 0 0
```

```task
id: p-hk-chain
title: "A broken chain and the three settings"
folder: /home/learner/lab/hooks-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hooks-t2
  cd /home/learner/lab/hooks-t2
  rm -f chain.txt install.txt session.txt shared.txt
  rm -f obh.c obh2.c Makefile make.log obh.so obh2.so obh.o obh2.o obh.bc obh2.bc
  rm -rf pgd pg.log
  sudo rm -f /usr/lib/postgresql/18/lib/plugins/obh.so
  cat > obh.c <<'OBHC'
  /* obh -- a module that counts what the server does, by installing three hooks. */
  #include "postgres.h"

  #include "executor/executor.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "optimizer/planner.h"
  #include "tcop/utility.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  /* the hook pointers as we found them, so the next module in the chain still runs */
  static ExecutorEnd_hook_type prev_ExecutorEnd = NULL;
  static planner_hook_type prev_planner = NULL;
  static ProcessUtility_hook_type prev_ProcessUtility = NULL;

  /* three counters, private to this backend */
  static int64 obh_executed = 0;
  static int64 obh_planned = 0;
  static int64 obh_utility = 0;

  static void
  obh_ExecutorEnd(QueryDesc *queryDesc)
  {
  	obh_executed++;
  	if (prev_ExecutorEnd)
  		prev_ExecutorEnd(queryDesc);
  	else
  		standard_ExecutorEnd(queryDesc);
  }

  static PlannedStmt *
  obh_planner(Query *parse, const char *query_string, int cursorOptions,
  			ParamListInfo boundParams)
  {
  	obh_planned++;
  	if (prev_planner)
  		return prev_planner(parse, query_string, cursorOptions, boundParams);
  	return standard_planner(parse, query_string, cursorOptions, boundParams);
  }

  static void
  obh_ProcessUtility(PlannedStmt *pstmt, const char *queryString,
  				   bool readOnlyTree, ProcessUtilityContext context,
  				   ParamListInfo params, QueryEnvironment *queryEnv,
  				   DestReceiver *dest, QueryCompletion *qc)
  {
  	obh_utility++;
  	if (prev_ProcessUtility)
  		prev_ProcessUtility(pstmt, queryString, readOnlyTree, context,
  							params, queryEnv, dest, qc);
  	else
  		standard_ProcessUtility(pstmt, queryString, readOnlyTree, context,
  								params, queryEnv, dest, qc);
  }

  void
  _PG_init(void)
  {
  	ereport(LOG, (errmsg("obh: loaded into process %d", MyProcPid)));

  	prev_ExecutorEnd = ExecutorEnd_hook;
  	ExecutorEnd_hook = obh_ExecutorEnd;

  	prev_planner = planner_hook;
  	planner_hook = obh_planner;

  	prev_ProcessUtility = ProcessUtility_hook;
  	ProcessUtility_hook = obh_ProcessUtility;
  }

  PG_FUNCTION_INFO_V1(obh_counts);

  Datum
  obh_counts(PG_FUNCTION_ARGS)
  {
  	char		buf[64];

  	snprintf(buf, sizeof(buf), "%lld %lld %lld",
  			 (long long) obh_executed, (long long) obh_planned,
  			 (long long) obh_utility);
  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }
  OBHC
  cat > obh2.c <<'OBH2C'
  /* obh2 -- a second module, which chains one hook and does not chain the other. */
  #include "postgres.h"

  #include "executor/executor.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "optimizer/planner.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  static ExecutorEnd_hook_type prev_ExecutorEnd = NULL;

  static int64 obh2_executed = 0;
  static int64 obh2_planned = 0;

  static void
  obh2_ExecutorEnd(QueryDesc *queryDesc)
  {
  	obh2_executed++;
  	/* the convention: pass the call on */
  	if (prev_ExecutorEnd)
  		prev_ExecutorEnd(queryDesc);
  	else
  		standard_ExecutorEnd(queryDesc);
  }

  static PlannedStmt *
  obh2_planner(Query *parse, const char *query_string, int cursorOptions,
  			 ParamListInfo boundParams)
  {
  	obh2_planned++;
  	/* and here, deliberately, the convention broken: the chain ends here */
  	return standard_planner(parse, query_string, cursorOptions, boundParams);
  }

  void
  _PG_init(void)
  {
  	ereport(LOG, (errmsg("obh2: loaded into process %d", MyProcPid)));

  	prev_ExecutorEnd = ExecutorEnd_hook;
  	ExecutorEnd_hook = obh2_ExecutorEnd;

  	planner_hook = obh2_planner;
  }

  PG_FUNCTION_INFO_V1(obh2_counts);

  Datum
  obh2_counts(PG_FUNCTION_ARGS)
  {
  	char		buf[64];

  	snprintf(buf, sizeof(buf), "%lld %lld",
  			 (long long) obh2_executed, (long long) obh2_planned);
  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }
  OBH2C
  cat > Makefile <<'OBHMK'
  MODULES = obh obh2
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBHMK
goal: |
  The lab folder holds both modules from the lesson and a makefile that builds the two of them. The second one chains one of its two hooks and not the other. Load both into one session and find the counter that stopped, then install them where the server looks and work up through the two preload settings.

  1. `chain.txt` -- how many load lines the log has once both functions exist, the two modules' counters after the same five statements, how many times each source saves the previous planner hook, and the line in each source that installs it
  2. `install.txt` -- the install commands one line each, the mode and owner of the two installed libraries, the counters a session gets when it loads the installed copy while the function still names the one in the lab folder, how many load lines there are before and after a session that loads both of those paths, and the function row once it names the installed one
  3. `session.txt` -- the line the alter system statement wrote, the setting and its pending restart flag, and the counters a session gets with no load statement in it
  4. `shared.txt` -- the refusal the statement counter gives first, the setting and flag before the restart, the value afterwards, the counters of two sessions, and how many shared memory allocations each of the two modules asked for
hints:
  - 'A hook function that does not save the previous pointer ends the chain for every module loaded before it.'
  - 'A library is identified by the path it was opened from, so two names for one file are two modules in one process.'
  - 'The probin column of the function row is the library the function names; recreate the function to change it.'
  - 'Setting shared_preload_libraries takes a list of names rather than one string, and the change needs a restart.'
solution: |
  cd /home/learner/lab/hooks-t2
  rm -f chain.txt install.txt session.txt shared.txt
  make > make.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf 'port = 5442\nunix_socket_directories = %s\nshared_buffers = 16MB\nmax_connections = 20\nlog_line_prefix = %s\n' "'/home/learner/lab/hooks-t2'" "''" >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start > /dev/null
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "load '/home/learner/lab/hooks-t2/obh.so'" -c "create function obh_counts() returns text as '/home/learner/lab/hooks-t2/obh.so', 'obh_counts' language c strict" -c "create function obh2_counts() returns text as '/home/learner/lab/hooks-t2/obh2.so', 'obh2_counts' language c strict" > /dev/null
  grep -a -c "obh2\?: loaded" pg.log > chain.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "load '/home/learner/lab/hooks-t2/obh.so'" -c "load '/home/learner/lab/hooks-t2/obh2.so'" -c "select 1" -c "select 2" -tAc "select obh_counts() as the_first_module, obh2_counts() as the_second" | tail -1 >> chain.txt
  grep -c "prev_planner" obh.c >> chain.txt
  grep -c "prev_planner" obh2.c >> chain.txt
  grep -n "planner_hook = " obh.c obh2.c >> chain.txt
  sudo make install 2>&1 | grep -E "install -c" | sed -E "s/ -c -m ([0-9]+) / mode \1 /" > install.txt
  stat -c "%a %U:%G %n" /usr/lib/postgresql/18/lib/obh.so /usr/lib/postgresql/18/lib/obh2.so >> install.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "load 'obh'" -c "select 1" -c "select 2" -tAc "select obh_counts() as the_copy_the_function_names" | tail -1 >> install.txt
  grep -a -c "obh: loaded" pg.log >> install.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "load 'obh'" -c "load '/home/learner/lab/hooks-t2/obh.so'" > /dev/null
  grep -a -c "obh: loaded" pg.log >> install.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "drop function obh_counts" -c "create function obh_counts() returns text as 'obh', 'obh_counts' language c strict" > /dev/null
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -tAc "select prosrc, probin from pg_proc where proname = 'obh_counts'" >> install.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "alter system set session_preload_libraries = 'obh'" -c "select pg_reload_conf()" > /dev/null
  grep -n "session_preload" pgd/postgresql.auto.conf > session.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -tAc "select setting, pending_restart from pg_settings where name = 'session_preload_libraries'" >> session.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "select 1" -c "select 2" -tAc "select obh_counts() as with_no_load_statement" | tail -1 >> session.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "alter system reset session_preload_libraries" -c "select pg_reload_conf()" > /dev/null
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "create extension pg_stat_statements" > /dev/null
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -c "select count(*) from pg_stat_statements" 2>&1 | tail -1 > shared.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "alter system set shared_preload_libraries = 'obh', 'pg_stat_statements'" -c "select pg_reload_conf()" > /dev/null
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -tAc "select setting, pending_restart from pg_settings where name = 'shared_preload_libraries'" >> shared.txt
  pg_ctl -D pgd -l pg.log -m fast restart > /dev/null
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -tAc "select current_setting('shared_preload_libraries')" >> shared.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -q -c "select 1" -c "select 2" -tAc "select obh_counts() as one_session" | tail -1 >> shared.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -tAc "select obh_counts() as another_one" >> shared.txt
  psql -w -X -h 127.0.0.1 -p 5442 -d postgres -tAc "select (select count(*) from pg_shmem_allocations where name like 'pg_stat_statements%') as from_the_one_that_asked, (select count(*) from pg_shmem_allocations where name like 'obh%') as from_ours" >> shared.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  sudo make uninstall > /dev/null 2>&1
checks:
  - name: "the chain"
    run: cd /home/learner/lab/hooks-t2 && test -s chain.txt && cat chain.txt
    expect: |
      2
      2 0 1|2 3
      4
      0
      obh.c:67:	planner_hook = obh_planner;
      obh2.c:45:	planner_hook = obh2_planner;
  - name: "the install"
    run: cd /home/learner/lab/hooks-t2 && test -s install.txt && cat install.txt
    expect: |
      /usr/bin/install mode 755  obh.so obh2.so '/usr/lib/postgresql/18/lib/'
      /usr/bin/install mode 644 obh.bc '/usr/lib/postgresql/18/lib/bitcode'/obh/./
      /usr/bin/install mode 644 obh2.bc '/usr/lib/postgresql/18/lib/bitcode'/obh2/./
      755 root:root /usr/lib/postgresql/18/lib/obh.so
      755 root:root /usr/lib/postgresql/18/lib/obh2.so
      0 0 0
      4
      6
      obh_counts|obh
  - name: "the session setting"
    run: cd /home/learner/lab/hooks-t2 && test -s session.txt && cat session.txt
    expect: |
      3:session_preload_libraries = 'obh'
      obh|f
      2 3 0
  - name: "the server setting"
    run: cd /home/learner/lab/hooks-t2 && test -s shared.txt && cat shared.txt
    expect: |
      ERROR:  pg_stat_statements must be loaded via "shared_preload_libraries"
      |t
      obh, pg_stat_statements
      2 3 0
      0 1 0
      2|0
```

```task
id: p-hk-missing
title: "A library that is not there"
folder: /home/learner/lab/hooks-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/hooks-t3
  cd /home/learner/lab/hooks-t3
  rm -f missing.txt local.txt others.txt clean.txt
  rm -f obh.c obh2.c Makefile make.log obh.so obh2.so obh.o obh2.o obh.bc obh2.bc
  rm -rf pgd pg.log
  sudo rm -f /usr/lib/postgresql/18/lib/plugins/obh.so
  cat > obh.c <<'OBHC'
  /* obh -- a module that counts what the server does, by installing three hooks. */
  #include "postgres.h"

  #include "executor/executor.h"
  #include "fmgr.h"
  #include "miscadmin.h"
  #include "optimizer/planner.h"
  #include "tcop/utility.h"
  #include "utils/builtins.h"

  PG_MODULE_MAGIC;

  /* the hook pointers as we found them, so the next module in the chain still runs */
  static ExecutorEnd_hook_type prev_ExecutorEnd = NULL;
  static planner_hook_type prev_planner = NULL;
  static ProcessUtility_hook_type prev_ProcessUtility = NULL;

  /* three counters, private to this backend */
  static int64 obh_executed = 0;
  static int64 obh_planned = 0;
  static int64 obh_utility = 0;

  static void
  obh_ExecutorEnd(QueryDesc *queryDesc)
  {
  	obh_executed++;
  	if (prev_ExecutorEnd)
  		prev_ExecutorEnd(queryDesc);
  	else
  		standard_ExecutorEnd(queryDesc);
  }

  static PlannedStmt *
  obh_planner(Query *parse, const char *query_string, int cursorOptions,
  			ParamListInfo boundParams)
  {
  	obh_planned++;
  	if (prev_planner)
  		return prev_planner(parse, query_string, cursorOptions, boundParams);
  	return standard_planner(parse, query_string, cursorOptions, boundParams);
  }

  static void
  obh_ProcessUtility(PlannedStmt *pstmt, const char *queryString,
  				   bool readOnlyTree, ProcessUtilityContext context,
  				   ParamListInfo params, QueryEnvironment *queryEnv,
  				   DestReceiver *dest, QueryCompletion *qc)
  {
  	obh_utility++;
  	if (prev_ProcessUtility)
  		prev_ProcessUtility(pstmt, queryString, readOnlyTree, context,
  							params, queryEnv, dest, qc);
  	else
  		standard_ProcessUtility(pstmt, queryString, readOnlyTree, context,
  								params, queryEnv, dest, qc);
  }

  void
  _PG_init(void)
  {
  	ereport(LOG, (errmsg("obh: loaded into process %d", MyProcPid)));

  	prev_ExecutorEnd = ExecutorEnd_hook;
  	ExecutorEnd_hook = obh_ExecutorEnd;

  	prev_planner = planner_hook;
  	planner_hook = obh_planner;

  	prev_ProcessUtility = ProcessUtility_hook;
  	ProcessUtility_hook = obh_ProcessUtility;
  }

  PG_FUNCTION_INFO_V1(obh_counts);

  Datum
  obh_counts(PG_FUNCTION_ARGS)
  {
  	char		buf[64];

  	snprintf(buf, sizeof(buf), "%lld %lld %lld",
  			 (long long) obh_executed, (long long) obh_planned,
  			 (long long) obh_utility);
  	PG_RETURN_TEXT_P(cstring_to_text(buf));
  }
  OBHC
  cat > Makefile <<'OBHMK'
  MODULES = obh
  PG_CONFIG = pg_config
  PGXS := $(shell $(PG_CONFIG) --pgxs)
  include $(PGXS)
  OBHMK
goal: |
  The lab folder holds the module from the lesson again. Install it, then name something that is not there in the one setting the postmaster reads, and find out what a cluster does about it. Then the setting an ordinary user may set, and what the other two engines load instead.

  1. `missing.txt` -- what pg_ctl says when the preloaded library is missing, the line in the log that explains it, the setting after you fix it by hand, the start that works, and the value the server reports
  2. `local.txt` -- the refusal a connection gets when it preloads the module itself, the directory listing after you put the library where that setting looks, the connection that now works, and the context of all three preload settings
  3. `others.txt` -- the MySQL plugin kinds with a count each, the table that says what to load at startup, the refusal installing one of ours gets, the directory it looked in, then the SQLite statement trace and the three authorizer callbacks one query makes
  4. `clean.txt` -- how many lines the uninstall printed, the proof that the library and the plugins directory are gone, and the process and extension counts of the course cluster, which this task never touched
hints:
  - 'A postmaster that cannot open a preloaded library does not start, and the only evidence is in the log file.'
  - 'Nothing in SQL can fix a cluster that will not start; edit the setting in postgresql.conf with sed.'
  - 'The setting an ordinary user may set is restricted to a subdirectory of the library directory, which nobody created yet.'
  - 'The uninstall target removes exactly the files the install put there, and the plugins directory is yours to remove.'
solution: |
  cd /home/learner/lab/hooks-t3
  rm -f missing.txt local.txt others.txt clean.txt
  make > make.log 2>&1
  sudo make install > install.log 2>&1
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf 'port = 5443\nunix_socket_directories = %s\nshared_buffers = 16MB\nmax_connections = 20\nlog_line_prefix = %s\n' "'/home/learner/lab/hooks-t3'" "''" >> pgd/postgresql.conf
  echo "shared_preload_libraries = 'obh_misspelled'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l pg.log start 2>&1 | tail -3 > missing.txt
  grep -a "FATAL" pg.log | tail -1 >> missing.txt
  sed -i "s/^shared_preload_libraries = .*/shared_preload_libraries = 'obh'/" pgd/postgresql.conf
  grep -n "shared_preload" pgd/postgresql.conf >> missing.txt
  pg_ctl -D pgd -l pg.log start 2>&1 | tail -1 >> missing.txt
  psql -w -X -h 127.0.0.1 -p 5443 -d postgres -tAc "select current_setting('shared_preload_libraries')" >> missing.txt
  PGOPTIONS='-c local_preload_libraries=obh' psql -w -X -h 127.0.0.1 -p 5443 -d postgres -tAc "select 1" 2>&1 | tail -1 > local.txt
  sudo install -d -m 755 /usr/lib/postgresql/18/lib/plugins
  sudo install -m 755 obh.so /usr/lib/postgresql/18/lib/plugins/obh.so
  ls -1 /usr/lib/postgresql/18/lib/plugins >> local.txt
  PGOPTIONS='-c local_preload_libraries=obh' psql -w -X -h 127.0.0.1 -p 5443 -d postgres -tAc "select 1 as it_connected" >> local.txt
  psql -w -X -h 127.0.0.1 -p 5443 -d postgres -tAc "select name, context from pg_settings where name like '%preload%' order by name" >> local.txt
  mysql learner -e "select plugin_type, count(*) as n from information_schema.plugins group by plugin_type order by plugin_type" > others.txt
  mysql learner -e "select * from mysql.plugin" >> others.txt
  mysql learner -e "install plugin obh soname 'obh.so'" 2>&1 | tail -1 >> others.txt
  mysql learner -e "show variables like 'plugin_dir'" >> others.txt
  sqlite3 /var/tmp/hk3.db "create table t (a int)" "insert into t values (1)" ".trace stdout" "select count(*) from t" >> others.txt
  sqlite3 /var/tmp/hk3.db ".auth ON" "select count(*) from t" >> others.txt
  pg_ctl -D pgd -m fast stop > /dev/null
  sudo /bin/rm -rf /usr/lib/postgresql/18/lib/plugins
  sudo make uninstall 2>&1 | grep -c "" > clean.txt
  ls /usr/lib/postgresql/18/lib/obh.so /usr/lib/postgresql/18/lib/plugins 2>&1 | tail -2 >> clean.txt
  rm -f /var/tmp/hk3.db
  ps -o args -C postgres --no-headers | grep -c "18/main" >> clean.txt
  psql -w -X -d learner -tAc "select count(*) as extensions_in_the_course_database from pg_extension" >> clean.txt
checks:
  - name: "the missing library"
    run: cd /home/learner/lab/hooks-t3 && test -s missing.txt && cat missing.txt
    expect: |
      waiting for server to start.... stopped waiting
      pg_ctl: could not start server
      Examine the log output.
      FATAL:  could not access file "obh_misspelled": No such file or directory
      813:#shared_preload_libraries = ''		# (change requires restart)
      895:shared_preload_libraries = 'obh'
      server started
      obh
  - name: "the user setting"
    run: cd /home/learner/lab/hooks-t3 && test -s local.txt && cat local.txt
    expect: |
      psql: error: connection to server at "127.0.0.1", port 5443 failed: FATAL:  could not access file "$libdir/plugins/obh": No such file or directory
      obh.so
      1
      local_preload_libraries|user
      session_preload_libraries|superuser
      shared_preload_libraries|postmaster
  - name: "the other engines"
    run: cd /home/learner/lab/hooks-t3 && test -s others.txt && cat others.txt
    expect: |
      plugin_type	n
      AUDIT	2
      AUTHENTICATION	4
      DAEMON	2
      FTPARSER	1
      INFORMATION SCHEMA	27
      STORAGE ENGINE	13
      name	dl
      auth_socket	auth_socket.so
      ERROR 1126 (HY000) at line 1: Can't open shared library '/usr/lib/mysql/plugin/obh.so' (errno: 11 /usr/lib/mysql/plugin/obh.so: cannot open shared object file: No such file or directory)
      Variable_name	Value
      plugin_dir	/usr/lib/mysql/plugin/
      select count(*) from t;
      1
      authorizer: SELECT NULL NULL NULL NULL
      authorizer: FUNCTION NULL "count" NULL NULL
      authorizer: READ "t" "" NULL NULL
      1
  - name: "nothing left"
    run: cd /home/learner/lab/hooks-t3 && test -s clean.txt && cat clean.txt
    expect: |
      3
      ls: cannot access '/usr/lib/postgresql/18/lib/obh.so': No such file or directory
      ls: cannot access '/usr/lib/postgresql/18/lib/plugins': No such file or directory
      9
      1
```
